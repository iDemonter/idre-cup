import Foundation

// Запросы групп и кубков (server/API.md, раздел «Группы и кубки»). Все подписаны ключом профиля.
// Сервер, который о группах ещё не знает, отвечает на них 404: тогда приложение работает как раньше,
// группа — это кубок (`usesGroups == false`), и сюда запросы не уходят.

/// Что сервер ответил о моих группах.
enum GroupsState {
    /// Сервер без групп: прежние запросы кубка.
    case unsupported
    /// Нет связи или ответ не разобран: остаёмся с тем, что знали.
    case unknown
    /// Групп нет или ни одна не выбрана.
    case noGroup
    case active(GroupDetail)
}

/// Что с кубком выбранной группы прямо сейчас: от этого зависят вкладки «Рейтинг», «Дуэли» и «Вечер».
enum CupMoment: Equatable {
    /// Кубок идёт, я в составе. Так же ведёт себя сервер без групп: экраны кубка как раньше.
    case playing
    /// Кубок идёт, но я не в составе: вижу таблицу и события, сам не участвую.
    case watching
    /// Кубка сейчас нет: идёт зачёт сезона. Внутри — ближайший кубок, если он уже назначен.
    case none(GroupCup?)
}

/// Чем закончился вход в группу по коду.
enum GroupJoin: Equatable {
    case joined
    /// Имя профиля в этой группе занято: название группы и занятое имя.
    case nameTaken(group: String?, name: String?)
    case failed
}

/// Чем закончилось удаление кубка или группы.
enum RemovalOutcome: Equatable {
    case done
    /// Сервер просит ввести название: пропали бы чужие результаты.
    case needsName
    case failed
}

/// Последняя известная группа: с ней вкладки сразу после запуска знают, идёт ли кубок, не дожидаясь сервера.
enum GroupsCache {
    private static let key = "groupCache"
    /// Снимки экрана (ключ из параметра запуска, демо-группа) на телефоне ничего не запоминают.
    private static let isOff = ProcessInfo.processInfo.arguments.contains("-token") || GroupsDemo.mode != nil

    static func load() -> GroupDetail? {
        guard !isOff, let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(GroupDetail.self, from: data)
    }

    static func save(_ group: GroupDetail?) {
        guard !isOff else { return }
        if let group, let data = try? JSONEncoder().encode(group) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

extension Session {
    /// Сервер знает о группах: группа живёт годами, кубок — событие в ней.
    var usesGroups: Bool { groupList != nil || group != nil }

    var cupMoment: CupMoment {
        guard let group else { return .playing }
        guard let open = group.cup else {
            // Старый кубок без дат идёт, пока ему не задали даты или не удалили: сервер засчитывает ему любой день,
            // в составе вся группа. Пустая заготовка сюда не попадает: для неё `undatedCup` — nil.
            if group.undatedCup != nil { return .playing }
            // Сервер без `undatedCup`: `/v1/me` отдаёт строку кубка без дат и у группы без кубка. Отличить можно
            // только пробную группу прежней сборки (`geofence == false`): её кубок идёт всегда.
            if let legacy = cup, legacy.startsOn == nil, !legacy.geofence { return .playing }
            return .none(nil)
        }
        guard open.state == .running else { return .none(open) }
        return open.members.contains(group.me.id) ? .playing : .watching
    }

    /// Идёт ли кубок: работают рейтинг дня и недели, дуэли, события и вечер.
    var cupIsOn: Bool {
        if case .none = cupMoment { return false }
        return true
    }

    /// Участник для аватара и строки рейтинга: из группы, а если он уже вышел — по имени из ответа.
    func person(_ id: String, _ name: String) -> Person {
        people.first { $0.id == id } ?? group?.member(id) ?? Person(id: id, name: name, isAdmin: false, avatar: nil)
    }

    private static func isMissingRoute(_ failure: ApiFailure) -> Bool {
        failure.code == "not_found" || failure.code == "http_404"
    }

    private func adopt(_ reply: GroupReply) {
        // Зачёт не пришёл или не разобран: у той же группы остаётся прежний.
        let isSame = group?.id == reply.group.id
        if group != reply.group { group = reply.group }
        if let season = reply.season {
            groupSeason = season
        } else if !isSame {
            groupSeason = nil
        }
        GroupsCache.save(reply.group)
    }

    /// Группы больше нет под рукой: вышел, убрали или вышел из профиля.
    func dropGroup() {
        if group != nil { group = nil }
        groupSeason = nil
        GroupsCache.save(nil)
    }

    // MARK: - Загрузка

    /// Мои группы и выбранная целиком. Вызывается из `refresh()`.
    func loadGroups(_ api: API) async -> GroupsState {
        let listed: GroupsReply
        do {
            listed = try await api.send("GET", "/v1/groups")
        } catch let failure as ApiFailure where Self.isMissingRoute(failure) {
            groupList = nil
            dropGroup()
            return .unsupported
        } catch {
            return .unknown
        }
        if groupList != listed.groups { groupList = listed.groups }
        guard let id = listed.activeGroup ?? listed.groups.first(where: \.active)?.id else {
            return .noGroup
        }
        do {
            let reply: GroupReply = try await api.send("GET", "/v1/groups/\(id)")
            adopt(reply)
            return .active(reply.group)
        } catch let failure as ApiFailure where failure.code == "no_group" {
            return .noGroup
        } catch {
            if let known = group, known.id == id { return .active(known) }
            return .unknown
        }
    }

    /// Свежая группа для экрана «Группа». Ошибку отдаёт экрану: ему нужно отличать «нет связи» от пустой группы.
    func reloadGroup() async throws {
        if let demo = GroupsDemo.mode {
            try await demo.gate()
            return
        }
        guard let api, hasProfile, let id = group?.id ?? groupList?.first(where: \.active)?.id else { throw ApiFailure.offline }
        let reply: GroupReply = try await api.send("GET", "/v1/groups/\(id)")
        adopt(reply)
    }

    /// Зачёт сезона группы: идёт весь сезон, в кубке участники или нет.
    func seasonOfGroup() async -> SeasonReply? {
        if GroupsDemo.mode == nil, usesGroups { try? await reloadGroup() }
        if let groupSeason { return groupSeason }
        return await season()
    }

    /// Прошедший кубок с сохранённым итогом.
    func pastCup(_ id: String) async throws -> PastCupReply {
        if let demo = GroupsDemo.mode { return try await demo.pastCup(id) }
        guard let api, hasProfile, let group else { throw ApiFailure.offline }
        return try await api.send("GET", "/v1/groups/\(group.id)/cups/\(id)")
    }

    // MARK: - Группа

    /// Создать группу: профиль становится её админом, группа — выбранной. Кубка в ней пока нет.
    /// На сервере без групп создаётся кубок, как раньше.
    func startGroup(name: String) async -> Bool {
        guard usesGroups else { return await createGroup(name: name, anywhere: false) }
        return await attempt { api in
            let _: GroupReply = try await api.send("POST", "/v1/groups", body: ["name": name])
            await refresh()
        }
    }

    /// Войти в группу по коду приглашения. `name` — имя для этой группы, если имя профиля в ней занято.
    func enterGroup(code: String, name: String? = nil) async -> GroupJoin {
        if let demo = GroupsDemo.mode {
            // Снимок состояния «имя занято».
            return .nameTaken(group: demo.detail.name, name: demo.detail.me.name)
        }
        var body: [String: Any] = ["code": code]
        if let name { body["name"] = name }
        let payload = body
        let path = usesGroups ? "/v1/groups/join" : "/v1/profile/cups/join"
        var outcome = GroupJoin.failed
        var taken: ApiFailure?
        let done = await attempt { api in
            do {
                // Ответ у прежнего и нового запроса разный, а нужен только сам успех.
                let _: JoinedReply = try await api.send("POST", path, body: payload)
            } catch let failure as ApiFailure where failure.code == "name_taken" {
                taken = failure
                return
            }
            await refresh()
        }
        if let taken {
            outcome = .nameTaken(group: taken.groupName, name: taken.takenName)
        } else if done {
            outcome = .joined
        }
        return outcome
    }

    private struct JoinedReply: Decodable {}

    /// Выбрать группу на этом телефоне: рейтинг, дуэли и вечер дальше показывают её.
    func pick(_ summary: GroupSummary) async {
        guard summary.id != group?.id else { return }
        await attempt { api in
            let _: GroupsReply = try await api.send("PUT", "/v1/groups/active", body: ["group": summary.id])
            await refresh()
        }
    }

    /// Выйти из группы. Профиль, треки, дни и спуски остаются у человека.
    func leaveGroup() async -> Bool {
        guard let group else { return false }
        return await attempt { api in
            let _: GroupLeaveReply = try await api.send("POST", "/v1/groups/\(group.id)/leave")
            await refresh()
        }
    }

    /// Новое название группы (админ).
    func renameGroup(to name: String) async {
        guard let group, !name.isEmpty, name != group.name else { return }
        await attempt { api in
            let _: GroupReply = try await api.send("PATCH", "/v1/groups/\(group.id)", body: ["name": name])
            await refresh()
        }
    }

    /// Удалить группу со всеми кубками (админ). Профили, треки, дни и спуски остаются у людей.
    func deleteGroup(_ group: GroupDetail, confirm name: String?) async -> RemovalOutcome {
        await remove("/v1/groups/\(group.id)", confirm: name)
    }

    /// Удалить кубок (админ): его таблицу, итог, дуэли, события и игры. Группа и треки остаются.
    func deleteCup(_ cup: GroupCup, of group: GroupDetail, confirm name: String?) async -> RemovalOutcome {
        await remove("/v1/groups/\(group.id)/cups/\(cup.id)", confirm: name)
    }

    private func remove(_ path: String, confirm name: String?) async -> RemovalOutcome {
        let payload: [String: Any]? = name.map { ["confirm": $0] }
        var needsName = false
        let done = await attempt { api in
            do {
                let _: OkReply = try await api.send("DELETE", path, body: payload)
            } catch let failure as ApiFailure where failure.code == "confirm_name" {
                needsName = true
                return
            }
            await refresh()
        }
        if needsName { return .needsName }
        return done ? .done : .failed
    }

    /// Убрать участника из группы (админ). Его профиль и треки остаются у него.
    func removeMember(_ person: Person) async {
        guard let group else { return }
        await attempt { api in
            let _: OkReply = try await api.send("DELETE", "/v1/groups/\(group.id)/members/\(person.id)")
            await refresh()
        }
    }

    /// Передать права админа.
    func passAdmin(to person: Person) async {
        guard let group else { return }
        await attempt { api in
            let _: OkReply = try await api.send("POST", "/v1/groups/\(group.id)/members/\(person.id)/admin")
            await refresh()
        }
    }

    /// Имя участника в этой группе: своё может поменять каждый, чужое — админ.
    func renameMember(_ person: Person, to name: String) async {
        guard let group else { return }
        await attempt { api in
            let _: MemberReply = try await api.send("PATCH", "/v1/groups/\(group.id)/members/\(person.id)", body: ["name": name])
            await refresh()
        }
    }

    private struct MemberReply: Decodable {}

    // MARK: - Кубок

    /// Создать кубок или сохранить правки (админ). Состав идущего кубка можно только дополнять.
    func saveCup(_ draft: CupDraft, editing cup: GroupCup?) async -> Bool {
        guard let group else { return false }
        let base = "/v1/groups/\(group.id)/cups"
        // Состав — в порядке входа в группу, только те, кто в ней сейчас.
        let members = group.members.map(\.id).filter { draft.members.contains($0) }
        let startsOn = GroupFormat.iso(draft.startsOn)
        let endsOn = GroupFormat.iso(draft.endsOn)
        let prize: Any = draft.cleanPrize.isEmpty ? NSNull() : draft.cleanPrize

        guard let cup else {
            var body: [String: Any] = ["name": draft.cleanName, "startsOn": startsOn, "endsOn": endsOn, "members": members]
            if !draft.cleanPrize.isEmpty { body["prize"] = draft.cleanPrize }
            if let resort = draft.resort { body["resort"] = resort }
            let payload = body
            return await attempt { api in
                let _: GroupCupReply = try await api.send("POST", base, body: payload)
                await refresh()
            }
        }

        // Правка: уходит только то, что изменилось.
        var changes: [String: Any] = [:]
        if draft.cleanName != cup.name { changes["name"] = draft.cleanName }
        if draft.hasDates {
            if startsOn != cup.startsOn { changes["startsOn"] = startsOn }
            if endsOn != cup.endsOn { changes["endsOn"] = endsOn }
            // Кубок без дат получает даты и состав одним запросом: до этого в нём была вся группа.
            if cup.isUndated { changes["members"] = members }
        }
        if draft.cleanPrize != (cup.prize ?? "") { changes["prize"] = prize }
        if let resort = draft.resort, resort != cup.resort?.id { changes["resort"] = resort }
        let payload = changes
        let lineupChanged = !cup.isUndated && Set(members) != Set(cup.members)
        return await attempt { api in
            if !payload.isEmpty {
                let _: GroupCupReply = try await api.send("PATCH", "\(base)/\(cup.id)", body: payload)
            }
            if lineupChanged {
                let _: GroupCupReply = try await api.send("PUT", "\(base)/\(cup.id)/members", body: ["members": members])
            }
            await refresh()
        }
    }
}
