import UIKit

// Детские профили (server/API.md, раздел «Детские профили»; правила — docs/spec-additions-kids-2026-12.md).
// Профиль ребёнка создаёт и ведёт взрослый: выдаёт коды для входа, отключает телефоны, меняет имя и аватар, удаляет.

/// Профиль ребёнка, каким его видит взрослый.
struct Kid: Decodable, Equatable, Identifiable {
    struct Group: Decodable, Equatable, Identifiable {
        let id: String
        let name: String
        /// Участник группы: по нему у ребёнка тот же цвет, что в рейтинге и на карте.
        let member: String?
    }

    struct Device: Decodable, Equatable, Identifiable {
        let id: String
        let name: String?
        /// Секунды с 1970.
        let createdAt: Double?
        let lastUsedAt: Double?
    }

    let id: String
    var name: String
    var avatar: Int?
    /// До какого времени ждёт выданный код, секунды с 1970; nil — кода нет.
    var codeExpiresAt: Double?
    var devices: [Device]
    var groups: [Group]

    var person: Person { Person(id: id, name: name, isAdmin: false, avatar: avatar, kid: true) }
}

/// Код для телефона ребёнка. Показать его второй раз нельзя: сервер хранит только отпечаток.
struct KidCode: Equatable {
    let kidID: String
    let name: String
    let code: String
    let hours: Int

    /// «K7PM 4XRD»: по четыре знака легче продиктовать.
    var spaced: String {
        code.count == 8 ? "\(code.prefix(4)) \(code.suffix(4))" : code
    }
}

private struct KidsReply: Decodable {
    let kids: [Kid]
    let max: Int?
}

private struct KidReply: Decodable {
    let kid: Kid
}

private struct NewKidReply: Decodable {
    let kid: Kid
    let code: String
    let hours: Int
}

private struct KidCodeReply: Decodable {
    let code: String
    let hours: Int
}

extension Session {
    /// Это профиль ребёнка: группы, вход, имя и аватар меняет взрослый.
    var isKid: Bool { profile?.isKid == true }

    /// Ничего о скорости этого человека не показываем: он ребёнок.
    func hidesSpeed(of id: String) -> Bool {
        (isKid && isMe(id)) || people.first { $0.id == id }?.isKid == true || group?.member(id)?.isKid == true
    }

    func kid(_ id: String) -> Kid? {
        kids?.first { $0.id == id }
    }

    /// Мои дети. Сервер, который о детских профилях не знает, отвечает 404: раздела «Дети» тогда нет.
    func loadKids() async {
        if let demo = KidsDemo.kids {
            kids = demo
            return
        }
        guard let api, profile != nil, !isKid else { return }
        do {
            let reply: KidsReply = try await api.send("GET", "/v1/profile/kids")
            kids = reply.kids
            maxKids = reply.max ?? maxKids
        } catch let failure as ApiFailure where failure.code == "not_found" || failure.code == "http_404" {
            kids = nil
        } catch {
            // Нет связи: остаёмся с тем, что знали.
        }
    }

    /// Создать профиль ребёнка. Он сразу в выбранной группе; в ответе код для его телефона.
    func createKid(name: String, avatar: UIImage?) async -> KidCode? {
        var issued: KidCode?
        await attempt { api in
            let reply: NewKidReply = try await api.send("POST", "/v1/profile/kids", body: ["name": name, "consent": true])
            keep(reply.kid)
            issued = KidCode(kidID: reply.kid.id, name: reply.kid.name, code: reply.code, hours: reply.hours)
        }
        guard let issued else { return nil }
        if let avatar, let kid = kid(issued.kidID) { await setAvatar(avatar, of: kid) }
        await refresh()
        return issued
    }

    /// Новый код: прежний гаснет, подключённые телефоны работают дальше.
    func newCode(for kid: Kid) async -> KidCode? {
        var issued: KidCode?
        await attempt { api in
            let reply: KidCodeReply = try await api.send("POST", "/v1/profile/kids/\(kid.id)/code")
            issued = KidCode(kidID: kid.id, name: kid.name, code: reply.code, hours: reply.hours)
        }
        return issued
    }

    func rename(_ kid: Kid, to name: String) async {
        await change("PATCH", "/v1/profile/kids/\(kid.id)", body: ["name": name])
        await refresh()
    }

    func disconnect(_ device: Kid.Device, of kid: Kid) async {
        await change("DELETE", "/v1/profile/kids/\(kid.id)/devices/\(device.id)")
    }

    /// Добавить ребёнка в свою группу. `name` — если его имя там занято.
    func add(_ kid: Kid, to group: GroupSummary, name: String? = nil) async -> JoinOutcome {
        guard let api else { return .failed }
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        do {
            let reply: KidReply = try await api.send(
                "PUT", "/v1/profile/kids/\(kid.id)/groups/\(group.id)", body: body
            )
            keep(reply.kid)
            problem = nil
        } catch let failure as ApiFailure where failure.code == "name_taken" {
            problem = name == nil ? nil : failure.message
            return .nameTaken
        } catch {
            problem = error.localizedDescription
            return .failed
        }
        await refresh()
        return .joined
    }

    func remove(_ kid: Kid, from groupID: String) async {
        await change("DELETE", "/v1/profile/kids/\(kid.id)/groups/\(groupID)")
        await refresh()
    }

    /// Удалить профиль ребёнка вместе с треками. Вернуть нельзя.
    func delete(_ kid: Kid) async -> Bool {
        let done = await attempt { api in
            let _: OkReply = try await api.send("DELETE", "/v1/profile/kids/\(kid.id)")
            kids?.removeAll { $0.id == kid.id }
        }
        if done { await refresh() }
        return done
    }

    func setAvatar(_ image: UIImage, of kid: Kid) async {
        guard let data = Self.avatarData(from: image) else {
            problem = "Не получилось прочитать картинку"
            return
        }
        await attempt { api in
            let version = try await api.uploadAvatar(data, to: "/v1/profile/kids/\(kid.id)/avatar")
            setAvatarVersion(version, of: kid)
        }
        await refresh()
    }

    func removeAvatar(of kid: Kid) async {
        await attempt { api in
            let _: AvatarReply = try await api.send("DELETE", "/v1/profile/kids/\(kid.id)/avatar")
            setAvatarVersion(nil, of: kid)
        }
        await refresh()
    }

    private func change(_ method: String, _ path: String, body: [String: Any]? = nil) async {
        await attempt { api in
            let reply: KidReply = try await api.send(method, path, body: body)
            keep(reply.kid)
        }
    }

    private func keep(_ kid: Kid) {
        var list = kids ?? []
        if let index = list.firstIndex(where: { $0.id == kid.id }) {
            list[index] = kid
        } else {
            list.append(kid)
        }
        kids = list
    }

    private func setAvatarVersion(_ version: Int?, of kid: Kid) {
        guard let index = kids?.firstIndex(where: { $0.id == kid.id }) else { return }
        kids?[index].avatar = version
    }
}

/// Дети на выдуманных данных: `-kidsDemo YES` вместе с `-groupsDemo`. Только для снимков экрана.
enum KidsDemo {
    static let anna = Kid(
        id: "demo-kid-anna", name: "Анна", avatar: nil, codeExpiresAt: nil,
        devices: [Kid.Device(id: "demo-kid-phone", name: "iPhone", createdAt: 1_798_036_000, lastUsedAt: 1_798_036_000)],
        groups: [Kid.Group(id: "demo-snow", name: "Снежная компания", member: "demo-anna")]
    )
    static let code = KidCode(kidID: anna.id, name: anna.name, code: "K7PM4XRD", hours: 24)

    static var kids: [Kid]? {
        UserDefaults.standard.bool(forKey: "kidsDemo") ? [anna] : nil
    }
}
