import CoreLocation
import Foundation
import UIKit

/// Связь с сервером: мой профиль, мои группы и активный кубок с участниками. Здесь же отправка треков и аватары.
/// Профиль живёт отдельно от кубка (docs/spec-additions-profiles-2026-12.md): без группы работает всё личное.
/// Пока «группа» — это кубок: создание и вход по коду идут через запросы кубка с ключом профиля.
@MainActor
final class Session: ObservableObject {
    enum Phase {
        case loading
        /// Адрес сервера неизвестен. Или ключ есть, но сервер не ответил, а на телефоне ничего не запомнено.
        case noServer
        /// Ключа нет: первый запуск, вход через Apple.
        case signedOut
        /// Профиль есть, группы нет: работают запись трека, карта, условия на курортах и «Главная».
        case profileOnly
        /// Профиль и выбранный кубок.
        case signedIn
    }

    /// Чем закончилась попытка войти в группу по коду.
    enum JoinOutcome {
        case joined
        /// Имя профиля в этой группе занято: нужно уточнить имя для неё.
        case nameTaken
        case failed
    }

    @Published private(set) var phase: Phase = .loading
    /// Есть ли на телефоне ключ профиля. Известно сразу при запуске: без ключа показывается экран входа.
    @Published private(set) var hasKey = false
    /// Связка ключей не ответила (телефон ещё не разблокирован после включения): есть ли ключ, неизвестно.
    /// Экран входа в это время не показываем: новый вход затёр бы прежний ключ.
    @Published private(set) var isKeychainLocked = false
    /// Мой профиль. На сервере, который ещё не знает о профилях, его нет: тогда всё работает как раньше, через кубок.
    @Published private(set) var profile: Profile? {
        didSet { KidMode.hidesSpeed = profile?.isKid == true }
    }
    /// Мои дети (Kids.swift): загружаются, когда открыт профиль. nil — ещё не знаем или сервер о них не знает.
    @Published var kids: [Kid]?
    /// Сколько детских профилей можно завести: число присылает сервер.
    var maxKids = 6
    /// Мои группы (пока это кубки). Выбранная отмечена `active`.
    @Published private(set) var groups: [CupEntry] = []
    /// Телефоны профиля и способы входа: загружаются, когда открыт профиль.
    @Published private(set) var devices: DevicesReply?
    /// Привязан ли к профилю Apple ID; nil, пока неизвестно.
    @Published private(set) var hasAppleLogin: Bool?
    /// Apple подтвердил человека, но профиля с этим Apple ID ещё нет: ждём имя (шаг 2 входа).
    @Published private(set) var awaitsName = false
    @Published private(set) var cup: CupInfo?
    @Published private(set) var me: Person?
    /// Личный план: свой домик и лыжная школа детей. Принадлежит профилю (GET /v1/profile) и не зависит от группы.
    @Published private(set) var plan: FamilyPlan?
    @Published private(set) var people: [Person] = []
    /// Где сейчас остальные участники (без меня).
    @Published private(set) var friends: [LivePosition] = []
    /// Сколько вызовов на дуэль ждут моего ответа.
    @Published private(set) var duelCalls = 0
    /// Моё место и очки за сегодня и идущая дуэль (соперник, конец по часам телефона): для Live Activity.
    private(set) var todayPlace: Int?
    private(set) var todayPoints: Int?
    private(set) var duelWith: String?
    private(set) var duelEnds: Date?
    /// Идущее событие дня: название и конец по часам телефона.
    private(set) var eventTitle: String?
    private(set) var eventEnds: Date?
    private let seenEventsKey = "announcedEvents"
    private var askedNotifications = false
    private let seenKey = "announcedDuels"
    /// Текст последней ошибки для показа человеку.
    @Published var problem: String?
    @Published private(set) var isBusy = false
    /// Группы и кубки как события (GroupsSession.swift). На сервере без групп обе пусты: там группа — это кубок.
    @Published var groupList: [GroupSummary]?
    @Published var group: GroupDetail? = GroupsCache.load()
    /// Зачёт сезона выбранной группы: приходит вместе с ней.
    @Published var groupSeason: SeasonReply?

    /// Запуск для снимков экрана без входа (-guest YES): экран входа не показывается, работает то, чему сервер не нужен.
    let isGuest = UserDefaults.standard.bool(forKey: "guest")

    private var server: URL?
    private var token: String?
    /// Токен задан параметром запуска (снимки экрана): в связку ключей его не кладём.
    private var isTokenTemporary = false
    private var uploadedUntil: Double?
    /// Когда спросить сервер, на месте ли отправленное.
    private var nextTrackCheck = Date.distantPast
    private var isSyncing = false
    private var avatars = NSCache<NSString, UIImage>()
    private let apple = AppleSignIn()
    /// Ответ Apple, с которым сервер попросил имя: тот же запрос повторяется с именем.
    private var pendingApple: (identityToken: String, nonce: String)?

    private let defaults = UserDefaults.standard
    private let serverKey = "serverURL"
    private let cacheKey = "sessionCache"
    private let profileCacheKey = "profileCache"
    private let appleKey = "hasAppleLogin"
    private static let configURL = URL(string: "https://raw.githubusercontent.com/iDemonter/idre-cup/main/config/app.json")!

    var api: API? {
        server.map { API(base: $0, token: token) }
    }

    var isAdmin: Bool { me?.isAdmin ?? false }

    /// Вошёл ли человек: есть профиль (с группой или без). Для всего личного — условия, курорты, отправка трека.
    var hasProfile: Bool { phase == .signedIn || phase == .profileOnly }

    /// Показывать экран входа: ключа на телефоне нет.
    var needsSignIn: Bool { !hasKey && !isKeychainLocked && !isGuest }

    /// Я для аватара и заголовков: участник выбранного кубка, а без группы — сам профиль.
    var myself: Person? {
        me ?? profile.map { Person(id: $0.id, name: $0.name, isAdmin: false, avatar: $0.avatar, kid: $0.isKid) }
    }

    /// Это я: участник выбранного кубка или мой профиль.
    func isMe(_ id: String?) -> Bool {
        guard let id else { return false }
        return id == me?.id || id == profile?.id
    }

    /// Сезон в личной статистике: зима с 1 июля по 30 июня, «2026/27».
    static func seasonName(for date: Date = Date()) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        let year = parts.year ?? 2026
        let first = (parts.month ?? 1) >= 7 ? year : year - 1
        return "\(first)/\(String(format: "%02d", (first + 1) % 100))"
    }

    init() {
        // Ключ из параметра запуска читаем сам по месту в списке: он может начинаться с «-»,
        // а такое значение UserDefaults принимает за имя следующего параметра и теряет.
        let arguments = ProcessInfo.processInfo.arguments
        if let place = arguments.firstIndex(of: "-token"), arguments.indices.contains(place + 1), !arguments[place + 1].isEmpty {
            let given = arguments[place + 1]
            token = given
            isTokenTemporary = true
            hasKey = true
        } else {
            readKey()
            if defaults.object(forKey: appleKey) != nil {
                hasAppleLogin = defaults.bool(forKey: appleKey)
            }
        }
    }

    /// Ключ из связки ключей. Тот же, с которым человек вошёл в прежней сборке: обновление никого не выкидывает.
    private func readKey() {
        switch Keychain.read() {
        case .token(let saved):
            token = saved
            isKeychainLocked = false
        case .none:
            isKeychainLocked = false
        case .unavailable:
            isKeychainLocked = true
        }
        hasKey = token != nil
    }

    // MARK: - Запуск

    func start() async {
        if let demo = GroupsDemo.mode {
            // Снимки экранов группы и кубка: выдуманная группа, сервер не нужен (GroupsDemo.swift).
            show(demo)
            return
        }
        if HomeDemo.isSolo {
            // Снимки «Главной» без группы (HomeDemo.swift): сервер тоже не нужен.
            profile = HomeDemo.profile
            phase = .profileOnly
            return
        }
        // Адрес: сначала тот, что знали раньше (или из параметра запуска), затем свежий из настроек в репозитории.
        if let known = defaults.string(forKey: serverKey), let url = URL(string: known) {
            server = url
        }
        // Запомненное показываем до запросов: при слабой связи одного адреса можно ждать секунд десять.
        showRemembered()
        if defaults.volatileDomain(forName: UserDefaults.argumentDomain)[serverKey] == nil {
            await loadServerAddress()
        }
        guard server != nil else {
            phase = .noServer
            return
        }

        if token == nil, !isTokenTemporary {
            readKey()
        }
        guard token != nil else {
            // Пока связка ключей молчит, остаёмся в ожидании: при возвращении в приложение спросим её снова.
            phase = isKeychainLocked ? .loading : .signedOut
            return
        }

        // Связка ключей ответила только сейчас.
        if phase == .loading { showRemembered() }
        await refresh()
        if phase == .loading {
            // Ключ есть, но сервер не ответил и запомненного нет. Экран входа не показываем: ключ ещё пригодится.
            phase = .noServer
        }
    }

    /// То, что знали в прошлый раз, — пока сервер не ответил. У того, кто вошёл в прежней сборке,
    /// запомнен только кубок: он сразу остаётся в нём, профиль придёт с сервера.
    private func showRemembered() {
        guard server != nil, token != nil, !isTokenTemporary else { return }
        if let data = defaults.data(forKey: profileCacheKey), let cached = try? JSONDecoder().decode(ProfileReply.self, from: data) {
            apply(cached)
        }
        if let data = defaults.data(forKey: cacheKey), let cached = try? JSONDecoder().decode(MeReply.self, from: data) {
            apply(cached)
        }
        if cup != nil {
            phase = .signedIn
        } else if profile != nil {
            phase = .profileOnly
        }
    }

    private struct AppConfig: Decodable {
        let server: String?
    }

    private func loadServerAddress() async {
        var request = URLRequest(url: Self.configURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        guard
            let (data, _) = try? await URLSession.shared.data(for: request),
            let config = try? JSONDecoder().decode(AppConfig.self, from: data)
        else { return }
        if let address = config.server, let url = URL(string: address) {
            server = url
            defaults.set(address, forKey: serverKey)
        }
    }

    func retry() async {
        phase = .loading
        await start()
    }

    /// Приложение снова на экране. Если при запуске связка ключей молчала или сервер не ответил, пробуем ещё раз.
    func wake() async {
        if token == nil, !isTokenTemporary {
            readKey()
            if token != nil { await start() }
        } else if phase == .noServer {
            await start()
        }
    }

    // MARK: - Профиль и кубок

    private func apply(_ reply: MeReply) {
        if cup?.id != reply.cup.id {
            // Другой кубок: то, что относилось к прежнему, больше не показываем.
            clearCupState()
        }
        cup = reply.cup
        me = reply.me
        people = reply.participants
    }

    private func remember(_ reply: MeReply) {
        apply(reply)
        if !isTokenTemporary, let data = try? JSONEncoder().encode(reply) {
            defaults.set(data, forKey: cacheKey)
        }
    }

    /// Здесь ставится всё, что приходит с профилем: и из ответа сервера, и запомненное при запуске без связи.
    private func apply(_ reply: ProfileReply) {
        profile = reply.profile
        groups = reply.cups
        plan = reply.plan
    }

    private func remember(_ reply: ProfileReply) {
        apply(reply)
        if !isTokenTemporary, let data = try? JSONEncoder().encode(reply) {
            defaults.set(data, forKey: profileCacheKey)
        }
    }

    private func setAppleLogin(_ value: Bool) {
        hasAppleLogin = value
        if !isTokenTemporary { defaults.set(value, forKey: appleKey) }
    }

    private func clearCupState() {
        friends = []
        duelCalls = 0
        todayPlace = nil
        todayPoints = nil
        duelWith = nil
        duelEnds = nil
        eventTitle = nil
        eventEnds = nil
    }

    /// Группы больше нет (вышел, убрали, удалён кубок): профиль и треки остаются.
    private func leaveCup() {
        dropGroup()
        defaults.removeObject(forKey: cacheKey)
        MissionMemory(defaults: defaults).clear()
        cup = nil
        me = nil
        people = []
        clearCupState()
    }

    /// Выполняет действие с сервером: показывает занятость и превращает ошибку в текст.
    @discardableResult
    func attempt(_ work: (API) async throws -> Void) async -> Bool {
        guard let api else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            try await work(api)
            problem = nil
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    /// Обновить профиль, группы и выбранный кубок с участниками.
    /// Ключ теряется только когда сервер прямо говорит, что он больше не действует; без связи остаёмся с тем, что знали.
    func refresh() async {
        guard let api, token != nil else { return }
        let reply: ProfileReply
        do {
            reply = try await api.send("GET", "/v1/profile")
        } catch let failure as ApiFailure where failure.code == "bad_token" || failure.code == "no_token" {
            forget()
            problem = "Этот телефон отключён от профиля. Войдите заново."
            return
        } catch let failure as ApiFailure where failure.code == "not_found" || failure.code == "http_404" {
            // Сервер ещё не знает о профилях: работаем как прежняя сборка, через кубок.
            await refreshCupOnly(api)
            return
        } catch {
            // Нет связи: остаёмся с тем, что знали.
            return
        }
        remember(reply)

        // Сервер с группами: группа с кубками приходит своим запросом, и быть в ней можно без кубка.
        switch await loadGroups(api) {
        case .active(let group):
            await settle(in: group, api: api)
            return
        case .noGroup:
            leaveCup()
            phase = .profileOnly
            return
        case .unknown:
            // Список групп не ответил, а группа известна: остаёмся в ней. «Главная» обновляется раз в минуту,
            // и один потерянный запрос не должен превращать участника в человека без группы.
            if let group {
                await settle(in: group, api: api)
                return
            }
        case .unsupported:
            break
        }

        guard let active = reply.cups.first(where: { $0.cup.id == reply.activeCup }) ?? reply.cups.first(where: \.active) else {
            leaveCup()
            phase = .profileOnly
            return
        }
        do {
            let inCup: MeReply = try await api.send("GET", "/v1/me")
            remember(inCup)
        } catch let failure as ApiFailure where failure.code == "bad_token" || failure.code == "no_active_cup" {
            // Из кубка убрали между двумя запросами. Профиль при этом на месте: ключ не трогаем.
            leaveCup()
            phase = .profileOnly
            return
        } catch {
            // Участников узнать не удалось: показываем кубок из списка групп, остальное придёт позже.
            if cup?.id != active.cup.id {
                apply(MeReply(cup: active.cup, me: active.me, participants: [active.me]))
            }
        }
        phase = .signedIn
    }

    /// Прежний сервер: только кубок. «Плохой ключ» там значит, что участника удалили.
    private func refreshCupOnly(_ api: API) async {
        do {
            let reply: MeReply = try await api.send("GET", "/v1/me")
            remember(reply)
            plan = reply.plan
            phase = .signedIn
        } catch let failure as ApiFailure where failure.code == "bad_token" || failure.code == "no_token" {
            forget()
            problem = "Этого телефона больше нет в кубке"
        } catch {
            // Нет связи: остаёмся с тем, что знали.
        }
    }

    private func forget() {
        if !isTokenTemporary { Keychain.deleteToken() }
        defaults.removeObject(forKey: profileCacheKey)
        defaults.removeObject(forKey: appleKey)
        token = nil
        hasKey = false
        profile = nil
        plan = nil
        groups = []
        kids = nil
        devices = nil
        hasAppleLogin = nil
        pendingApple = nil
        awaitsName = false
        leaveCup()
        uploadedUntil = nil
        phase = .signedOut
    }

    /// Выйти на этом телефоне. Профиль, треки и группы остаются на сервере: вернуться можно тем же Apple ID.
    func signOut() {
        forget()
        problem = nil
    }

    // MARK: - Вход

    /// Как телефон называет себя: подпись в списке устройств профиля.
    private var deviceName: String { UIDevice.current.name }

    private func appleBody(identityToken: String, nonce: String, name: String? = nil) -> [String: Any] {
        var body: [String: Any] = ["identityToken": identityToken, "nonce": nonce, "device": deviceName]
        if let name { body["name"] = name }
        return body
    }

    /// Новый ключ профиля: с него начинается работа на этом телефоне.
    private func enter(_ entry: ProfileEntryReply) async {
        token = entry.token
        isTokenTemporary = false
        Keychain.saveToken(entry.token)
        hasKey = true
        isKeychainLocked = false
        uploadedUntil = nil
        pendingApple = nil
        awaitsName = false
        remember(ProfileReply(profile: entry.profile, cups: entry.cups, activeCup: entry.activeCup, plan: entry.plan))
        if let active = entry.cups.first(where: { $0.cup.id == entry.activeCup }) {
            apply(MeReply(cup: active.cup, me: active.me, participants: [active.me]))
            phase = .signedIn
        } else {
            leaveCup()
            phase = .profileOnly
        }
        await refresh()
    }

    /// «Войти через Apple»: первый запуск и новый телефон. Этот Apple ID уже привязан к профилю — человек возвращается
    /// в него со всей историей; иначе сервер просит имя (`awaitsName`), и профиль создаёт `finishSignUp`.
    func signInWithApple() async {
        // Ключ мог найтись, пока открыт экран входа (связка ключей ответила позже). Тогда входить заново нельзя:
        // новый ключ затёр бы прежний, и человек потерял бы свой кубок.
        if token == nil, !isTokenTemporary {
            readKey()
            if token != nil {
                await start()
                return
            }
        }
        if server == nil { await start() }
        guard let api else {
            problem = ApiFailure.offline.message
            return
        }
        guard token == nil else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let issued: AppleNonce = try await api.send("POST", "/v1/auth/apple/nonce")
            switch await apple.authorize(requestNonce: issued.requestNonce) {
            case .cancelled:
                problem = nil
            case .failed(let text):
                problem = text
            case .token(let identityToken):
                do {
                    let entry: ProfileEntryReply = try await api.send("POST", "/v1/auth/apple", body: appleBody(identityToken: identityToken, nonce: issued.nonce))
                    problem = nil
                    await enter(entry)
                } catch let failure as ApiFailure where failure.code == "name_required" {
                    // Профиля с этим Apple ID ещё нет. Одноразовое значение не потрачено: повторим запрос с именем.
                    pendingApple = (identityToken, issued.nonce)
                    awaitsName = true
                    problem = nil
                }
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Шаг 2 входа: имя и, по желанию, аватар. Создаёт профиль с привязанным Apple ID.
    func finishSignUp(name: String, avatar: UIImage?) async {
        guard let api, let pending = pendingApple else { return }
        isBusy = true
        do {
            let entry: ProfileEntryReply = try await api.send(
                "POST", "/v1/auth/apple",
                body: appleBody(identityToken: pending.identityToken, nonce: pending.nonce, name: name)
            )
            problem = nil
            setAppleLogin(true)
            await enter(entry)
            isBusy = false
            if let avatar { await setAvatar(avatar) }
        } catch let failure as ApiFailure where failure.code == "bad_nonce" || failure.code == "bad_apple_token" {
            // Одноразовое значение живёт 10 минут: вход начинается заново.
            isBusy = false
            pendingApple = nil
            awaitsName = false
            problem = "Вход через Apple устарел. Нажмите «Войти через Apple» ещё раз."
        } catch {
            isBusy = false
            problem = error.localizedDescription
        }
    }

    /// Вернуться с шага «имя» к кнопке входа.
    func cancelSignUp() {
        pendingApple = nil
        awaitsName = false
        problem = nil
    }

    private struct LinkReply: Decodable {
        let result: String?
    }

    /// Привязать Apple ID к профилю, в который человек вошёл раньше (нынешние участники).
    /// Ключ остаётся прежним, история сохраняется; на новом телефоне тот же Apple ID вернёт этот профиль.
    @discardableResult
    func linkApple() async -> Bool {
        guard let api, token != nil else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            let issued: AppleNonce = try await api.send("POST", "/v1/auth/apple/nonce")
            switch await apple.authorize(requestNonce: issued.requestNonce) {
            case .cancelled:
                return false
            case .failed(let text):
                problem = text
                return false
            case .token(let identityToken):
                let _: LinkReply = try await api.send("POST", "/v1/auth/apple", body: appleBody(identityToken: identityToken, nonce: issued.nonce))
                setAppleLogin(true)
                problem = nil
                await loadDevices()
                return true
            }
        } catch let failure as ApiFailure where failure.code == "apple_other_profile" {
            // Профиль не подменяем: человек остаётся в своём.
            problem = "Этот Apple ID уже привязан к другому профилю. Если тот профиль создан по ошибке, удалите его на том телефоне и привяжите Apple ID здесь."
            return false
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    /// Запасной путь без Apple ID: вход по коду возврата.
    /// Код, который владелец выдал себе сам, добавляет этот телефон: прежние продолжают работать.
    /// Код от админа кубка сервер принимает только прежним запросом: он заменяет телефон, прежние отключаются.
    func restore(code: String) async {
        guard token == nil else { return }
        await attempt { api in
            do {
                let entry: ProfileEntryReply = try await api.send("POST", "/v1/profile/restore", body: ["code": code, "device": deviceName])
                await enter(entry)
            } catch let failure as ApiFailure where ["no_restore", "not_found", "http_404"].contains(failure.code) {
                // Код от админа или сервер, который ещё не знает о профилях. Неудачная попытка код не тратит.
                let entry: EntryReply = try await api.send("POST", "/v1/restore", body: ["code": code])
                await enter(cup: entry)
            }
        }
    }

    /// Ключ, выданный прежним запросом кубка: профиль и группы придут следом с сервера.
    private func enter(cup entry: EntryReply) async {
        token = entry.token
        isTokenTemporary = false
        Keychain.saveToken(entry.token)
        hasKey = true
        isKeychainLocked = false
        uploadedUntil = nil
        pendingApple = nil
        awaitsName = false
        apply(MeReply(cup: entry.cup, me: entry.me, participants: [entry.me]))
        phase = .signedIn
        await refresh()
    }

    /// Одноразовый код возврата для участника (свой может получить каждый, чужой только админ).
    func restoreCode(for person: Person) async -> RestoreCode? {
        var result: RestoreCode?
        await attempt { api in
            result = try await api.send("POST", "/v1/participants/\(person.id)/restore")
        }
        return result
    }

    private struct OwnCode: Decodable {
        let code: String
        let hours: Int
    }

    /// Код возврата самому себе: работает и без группы.
    func ownRestoreCode() async -> RestoreCode? {
        var result: RestoreCode?
        await attempt { api in
            let issued: OwnCode = try await api.send("POST", "/v1/profile/restore-code")
            result = RestoreCode(code: issued.code, name: profile?.name ?? me?.name ?? "", hours: issued.hours)
        }
        return result
    }

    // MARK: - Профиль: имя, устройства, удаление

    /// Имя профиля. В группах, где человек назван так же и новое имя свободно, оно меняется следом.
    func renameProfile(to name: String) async {
        await attempt { api in
            let reply: ProfileReply = try await api.send("PATCH", "/v1/profile", body: ["name": name])
            remember(reply)
            await refresh()
        }
    }

    /// Телефоны профиля и способы входа.
    func loadDevices() async {
        guard let api, token != nil, profile != nil else { return }
        if let reply: DevicesReply = try? await api.send("GET", "/v1/profile/devices") {
            devices = reply
            setAppleLogin(reply.logins.contains { $0.provider == "apple" })
        }
    }

    /// Отключить другой свой телефон (потерянный). Уже отправленные с него треки остаются.
    func disconnect(_ device: DevicesReply.Device) async {
        await attempt { api in
            let _: OkReply = try await api.send("DELETE", "/v1/profile/devices/\(device.id)")
            await loadDevices()
        }
    }

    /// Удалить профиль вместе с треками. Вернуть нельзя. Админ группы, где есть другие люди, сначала передаёт права.
    func deleteProfile() async -> Bool {
        let done = await attempt { api in
            let _: OkReply = try await api.send("DELETE", "/v1/profile")
        }
        if done {
            forget()
            problem = nil
        }
        return done
    }

    // MARK: - Группы

    /// Создать группу этим же профилем: он становится её админом, группа — выбранной.
    func createGroup(name: String, anywhere: Bool) async -> Bool {
        await attempt { api in
            let _: GroupEntryReply = try await api.send("POST", "/v1/profile/cups", body: ["cupName": name, "geofence": !anywhere])
            await refresh()
        }
    }

    /// Войти в группу по коду приглашения этим же профилем. `name` — имя для этой группы, если имя профиля в ней занято.
    func joinGroup(code: String, name: String? = nil) async -> JoinOutcome {
        guard let api, token != nil else { return .failed }
        isBusy = true
        defer { isBusy = false }
        var body: [String: Any] = ["code": code]
        if let name { body["name"] = name }
        do {
            let _: GroupEntryReply = try await api.send("POST", "/v1/profile/cups/join", body: body)
            problem = nil
            await refresh()
            return .joined
        } catch let failure as ApiFailure where failure.code == "name_taken" {
            problem = nil
            return .nameTaken
        } catch {
            problem = error.localizedDescription
            return .failed
        }
    }

    /// Выбрать группу на этом телефоне: рейтинг, дуэли и вечер дальше показывают её.
    func switchGroup(to group: CupEntry) async {
        guard group.cup.id != cup?.id else { return }
        await attempt { api in
            let _: CupsReply = try await api.send("PUT", "/v1/profile/active-cup", body: ["cup": group.cup.id])
            await refresh()
        }
    }

    /// Где сейчас друзья. Вызывается раз в 15 секунд, пока открыта карта.
    func loadFriends() async {
        guard let api, phase == .signedIn else {
            if !friends.isEmpty { friends = [] }
            return
        }
        if let reply: LiveReply = try? await api.send("GET", "/v1/live") {
            let others = reply.positions.filter { $0.id != me?.id }
            if others != friends { friends = others }
        }
    }

    // MARK: - Кубок и участники

    func rename(_ person: Person, to name: String) async {
        await attempt { api in
            let _: OkReply = try await api.send("PATCH", "/v1/participants/\(person.id)", body: ["name": name])
            await refresh()
        }
    }

    func remove(_ person: Person) async {
        await attempt { api in
            let _: OkReply = try await api.send("DELETE", "/v1/participants/\(person.id)")
            await refresh()
        }
    }

    func makeAdmin(_ person: Person) async {
        await attempt { api in
            let _: OkReply = try await api.send("POST", "/v1/participants/\(person.id)/admin")
            await refresh()
        }
    }

    func newCode() async {
        await attempt { api in
            let reply: CupReply = try await api.send("POST", "/v1/cup/code")
            cup = reply.cup
        }
    }

    func updateCup(_ changes: [String: Any]) async {
        await attempt { api in
            let reply: CupReply = try await api.send("PATCH", "/v1/cup", body: changes)
            cup = reply.cup
        }
    }

    /// Кубок с сервера прямо сейчас; nil — нет связи или кубок уже другой.
    func freshCup() async -> CupInfo? {
        guard let api, phase == .signedIn, let id = cup?.id,
              let now: MeReply = try? await api.send("GET", "/v1/me"), now.cup.id == id, cup?.id == id
        else { return nil }
        remember(now)
        return now.cup
    }

    /// Жильё группы: поставить или убрать (nil). Что и когда отправлять, решает HomeStore; true — сервер принял.
    func shareHome(_ home: HomePoint?) async -> Bool {
        guard let api, phase == .signedIn, let id = cup?.id else { return false }
        let value: Any = home.map { ["lat": $0.lat, "lon": $0.lon] } ?? NSNull()
        guard let reply: CupReply = try? await api.send("PATCH", "/v1/cup", body: ["home": value]) else { return false }
        if cup?.id == id { cup = reply.cup }
        return true
    }

    // MARK: - Рейтинг

    func day() async -> DayReply? {
        guard let api, phase == .signedIn else { return nil }
        return try? await api.send("GET", "/v1/day")
    }

    func standings() async -> StandingsReply? {
        if let demo = GroupsDemo.mode { return demo.standings }
        guard let api, phase == .signedIn else { return nil }
        return try? await api.send("GET", "/v1/standings")
    }

    func crowns() async -> CrownsReply? {
        if GroupsDemo.mode != nil { return CrownsDemo.mode.reply }
        guard let api, phase == .signedIn else { return nil }
        return try? await api.send("GET", "/v1/crowns")
    }

    /// Условия на курорте: где сейчас телефон, иначе Idre Fjäll. Группа для этого не нужна, только профиль.
    func conditions(near place: CLLocationCoordinate2D?) async -> ConditionsReply? {
        guard let api, hasProfile else { return nil }
        let query = place.map { String(format: "?lat=%.4f&lon=%.4f", $0.latitude, $0.longitude) } ?? ""
        return try? await api.send("GET", "/v1/conditions" + query)
    }

    /// Условия курорта по id каталога («are», «vemdalsskalet», «idre-fjall»…).
    func conditions(resort id: String) async -> ConditionsReply? {
        guard let api, hasProfile else { return nil }
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id
        return try? await api.send("GET", "/v1/conditions?resort=" + escaped)
    }

    func season() async -> SeasonReply? {
        guard let api, phase == .signedIn else { return nil }
        return try? await api.send("GET", "/v1/season")
    }

    // Курорты для карты (OtherResorts.swift). Группа не нужна.
    func resorts() async -> [ResortSummary] {
        guard let api, hasProfile else { return [] }
        let reply: ResortList? = try? await api.send("GET", "/v1/resorts")
        return reply?.resorts ?? []
    }

    func resort(_ id: String) async -> ResortDetail? {
        guard let api, hasProfile else { return nil }
        let path = "/v1/resorts/" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)
        return try? await api.send("GET", path)
    }

    /// Программа, часы и меню курорта по дням (ResortGuide.swift). `from` — «2027-01-19».
    func resortDays(_ id: String, from day: String, count: Int) async -> ResortDaysReply? {
        guard let api, hasProfile else { return nil }
        return try? await api.send("GET", "/v1/resorts/\(id)/days?from=\(day)&days=\(count)")
    }

    // MARK: - Мои сезоны

    /// Личный запрос профиля (архив дней, Archive.swift): группа не нужна. Ошибку отдаёт вызвавшему:
    /// экрану нужно отличать «нет связи» от «пусто».
    func personal<Reply: Decodable>(_ path: String) async throws -> Reply {
        // Экран мог открыться раньше, чем сервер ответил на запуск: ждём входа, а не сообщаем «нет связи».
        var waits = 0
        while phase == .loading, waits < 150, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waits += 1
        }
        guard let api else { throw ApiFailure.offline }
        // Профиля нет — это не «нет связи»: интернет тут ни при чём.
        guard hasProfile else {
            throw ApiFailure(code: "no_profile", message: "Профиль ещё не открыт на этом телефоне. Войдите в приложение и попробуйте ещё раз.")
        }
        return try await api.send("GET", path)
    }

    // MARK: - Вечер

    func ceremony() async -> Ceremony? {
        guard let api, phase == .signedIn else { return nil }
        return try? await api.send("GET", "/v1/ceremony")
    }

    func replay() async -> ReplayReply? {
        guard let api, phase == .signedIn else { return nil }
        return try? await api.send("GET", "/v1/replay")
    }

    func games() async -> GamesReply? {
        guard let api, phase == .signedIn else { return nil }
        return try? await api.send("GET", "/v1/games")
    }

    /// Начать викторину (только админ).
    func startQuiz() async -> Bool {
        await attempt { api in
            let _: GameReply = try await api.send("POST", "/v1/games", body: ["kind": "quiz"])
        }
    }

    /// «Блеф»: собрать игроков (пустой путь), прочитать партию («/<id>») или сделать шаг («/<id>/lie»).
    /// Ошибку отдаёт вызвавшему: она стоит под полем, которого касается.
    func bluff(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> BluffState {
        guard let api else { throw ApiFailure.offline }
        let reply: BluffReply = try await api.send(method, "/v1/bluff\(path)", body: body)
        return reply.bluff
    }

    /// «Тайные задания»: моё задание на сегодня, замена или «Выполнено».
    func mission(_ step: MissionDay.Step? = nil) async throws -> MissionReply {
        guard let api else { throw ApiFailure.offline }
        guard let step else { return try await api.send("GET", "/v1/missions") }
        return try await api.send("POST", "/v1/missions/\(step.rawValue)", body: [:])
    }

    /// Вечерняя игра: собрать игроков (пустой путь), прочитать («/<id>») или сделать шаг («/<id>/pick»).
    func missions(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> MissionsState {
        guard let api else { throw ApiFailure.offline }
        let reply: MissionsReply = try await api.send(method, "/v1/missions/games\(path)", body: body)
        return reply.missions
    }

    /// Ответ на вопрос викторины.
    func answerQuiz(_ game: ReactionGame, question: Int, choice: Int) async -> Bool {
        await attempt { api in
            let _: [String: Bool] = try await api.send("POST", "/v1/games/\(game.id)/answer", body: ["question": question, "choice": choice])
        }
    }

    /// Полный адрес страницы для телевизора или гостя.
    func tvLink(_ path: String) -> URL? {
        guard let server = api?.base else { return nil }
        return URL(string: path, relativeTo: server)?.absoluteURL
    }

    // MARK: - Дуэли

    /// Дуэли кубка. Заодно обновляет число вызовов, ждущих моего ответа (точка на вкладке).
    func duels() async -> DuelsReply? {
        guard let api, phase == .signedIn else { return nil }
        guard let reply: DuelsReply = try? await api.send("GET", "/v1/duels") else { return nil }
        let waiting = reply.duels.filter { $0.status == "pending" && $0.opponent.id == me?.id }.count
        if waiting != duelCalls { duelCalls = waiting }

        // Идущая дуэль со мной: время сервера переводим в часы телефона.
        let offset = reply.now - Date().timeIntervalSince1970
        if let mine = reply.duels.first(where: { $0.status == "active" && $0.involves(me?.id) }), let end = mine.endsAt {
            duelWith = mine.challenger.id == me?.id ? mine.opponent.name : mine.challenger.name
            duelEnds = Date(timeIntervalSince1970: end - offset)
        } else {
            duelWith = nil
            duelEnds = nil
        }

        if !isTokenTemporary {
            if !askedNotifications {
                askedNotifications = true
                Notifier.askPermission()
            }
            announce(reply)
        }
        return reply
    }

    /// Уведомления о дуэлях: вызов мне, ответ на мой вызов, итог. Каждое показывается один раз,
    /// старые новости (после переустановки или долгого перерыва) пропускаются.
    private func announce(_ reply: DuelsReply) {
        guard let myID = me?.id else { return }
        var seen = Set(defaults.stringArray(forKey: seenKey) ?? [])
        for duel in reply.duels where duel.involves(myID) {
            let key = "\(duel.id):\(duel.status)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let iChallenged = duel.challenger.id == myID
            let other = iChallenged ? duel.opponent.name : duel.challenger.name
            let mine = iChallenged ? duel.challenger.value : duel.opponent.value
            let theirs = iChallenged ? duel.opponent.value : duel.challenger.value
            switch duel.status {
            case "pending" where !iChallenged:
                Notifier.post(id: key, title: "\(other) вызывает вас на дуэль", body: "\(duel.title). \(duel.rule). Ответить можно в разделе «Дуэли».")
            case "active" where iChallenged && reply.now - (duel.startsAt ?? 0) < 600:
                Notifier.post(id: key, title: "Вызов принят: \(other)", body: "\(duel.title). Время пошло: \(duel.rule.lowercased()).")
            case "declined" where iChallenged && reply.now - duel.createdAt < 2_400:
                Notifier.post(id: key, title: "Дуэли не будет: \(other)", body: "\(duel.title): вызов отклонён, очки на месте.")
            case "finished" where reply.now - (duel.endsAt ?? 0) < 2_400:
                let score = "\(duel.title): \(duel.text(mine)) против \(duel.text(theirs))."
                if duel.winner == nil {
                    Notifier.post(id: key, title: "Дуэль с \(other): ничья", body: "\(score) Очки на месте.")
                } else if duel.winner == myID {
                    Notifier.post(id: key, title: "Дуэль с \(other): победа, +\(duel.stake)", body: score)
                } else {
                    Notifier.post(id: key, title: "Дуэль с \(other): поражение, −\(duel.stake)", body: score)
                }
            default:
                break
            }
        }
        // Чужие дуэли: приглашение поставить и итог своей ставки.
        for duel in reply.duels where !duel.involves(myID) {
            guard let bets = duel.bets else { continue }
            let pair = "\(duel.challenger.name) — \(duel.opponent.name)"
            let openKey = "\(duel.id):bet"
            if bets.open, bets.mine == nil, !seen.contains(openKey), reply.now - duel.createdAt < 2_400 {
                seen.insert(openKey)
                Notifier.post(id: openKey, title: "\(pair): на кого ставите?", body: "\(duel.title). Ставка \(bets.stake) очко: угадаете победителя — плюс, не угадаете — минус. Раздел «Дуэли».")
            }
            let doneKey = "\(duel.id):betResult"
            if duel.status == "finished", !seen.contains(doneKey), reply.now - (duel.endsAt ?? 0) < 2_400,
               let mine = bets.list.first(where: { $0.id == myID }), let points = mine.points {
                seen.insert(doneKey)
                let title = points > 0 ? "Ставка сыграла: +\(points)" : (points < 0 ? "Ставка не сыграла: −\(-points)" : "Ничья: ставка вернулась")
                Notifier.post(id: doneKey, title: title, body: "Дуэль \(pair), \(duel.title.lowercased()).")
            }
        }
        // Помним только дуэли из свежего списка: он ограничен, список отметок тоже.
        let listed = Set(reply.duels.map(\.id))
        let kept = seen.filter { key in listed.contains(String(key.prefix { $0 != ":" })) }
        defaults.set(Array(kept), forKey: seenKey)
    }

    // MARK: - События дня

    /// События сегодня. Заодно запоминает идущее (для Live Activity) и показывает уведомления о начале и итоге.
    func events() async -> EventsReply? {
        guard let api, phase == .signedIn else { return nil }
        guard var reply: EventsReply = try? await api.send("GET", "/v1/events") else { return nil }
        if isKid { reply = reply.withoutSpeed }
        let offset = reply.now - Date().timeIntervalSince1970
        if let running = reply.events.first(where: { $0.status == "active" }) {
            eventTitle = running.title
            eventEnds = Date(timeIntervalSince1970: running.endsAt - offset)
        } else {
            eventTitle = nil
            eventEnds = nil
        }
        if !isTokenTemporary {
            announce(reply)
        }
        return reply
    }

    private func announce(_ reply: EventsReply) {
        var seen = Set(defaults.stringArray(forKey: seenEventsKey) ?? [])
        for event in reply.events {
            let key = "\(event.id):\(event.status == "finished" ? "finished" : "started")"
            if seen.contains(key) { continue }
            seen.insert(key)
            if event.status == "finished" {
                guard reply.now - event.endsAt < 2_400 else { continue }
                let mine = event.awards.first { $0.id == me?.id }
                let body = mine.map { "Вам +\($0.points). Итог: \(event.outcome)." } ?? "Итог: \(event.outcome)."
                Notifier.post(id: key, title: "Событие окончено: \(event.title)", body: body)
            } else if event.status == "active" {
                let leaderName = event.entries.first { $0.leader == true }?.name
                Notifier.post(id: key, title: "Событие: \(event.title)", body: "\(event.rule(leaderName: leaderName)) Время: \(Duel.span(event.minutes)).")
            }
        }
        let listed = Set(reply.events.map(\.id))
        let kept = seen.filter { key in listed.contains(String(key.prefix { $0 != ":" })) }
        defaults.set(Array(kept), forKey: seenEventsKey)
    }

    /// Запустить событие прямо сейчас (только админ). kind: double, best, explore, hunt или nil для случайного.
    func startEvent(kind: String?) async {
        let body: [String: Any] = kind.map { ["kind": $0] } ?? [:]
        await attempt { api in
            let _: EventReply = try await api.send("POST", "/v1/events", body: body)
        }
    }

    /// Моё место и очки за сегодня: их показывает Live Activity. Вызывается раз в полминуты во время записи.
    func refreshToday() async {
        guard let reply = await day(), let index = reply.rows.firstIndex(where: { $0.id == me?.id }) else { return }
        let row = reply.rows[index]
        todayPoints = row.points
        todayPlace = row.points > 0 ? index + 1 : nil
        publishToWidget(reply)
    }

    /// Место и очки за сегодня для виджета «Место в кубке» (WidgetShare).
    func publishToWidget(_ reply: DayReply) {
        guard let index = reply.rows.firstIndex(where: { $0.id == me?.id }) else { return }
        let row = reply.rows[index]
        let behind: String?
        if row.points <= 0 {
            behind = nil
        } else if index == 0 {
            behind = "лидер дня"
        } else {
            let ahead = reply.rows[index - 1]
            let gap = ahead.points - row.points
            behind = gap > 0 ? "за \(ahead.name) \(gap) \(Format.plural(gap, "очко", "очка", "очков"))" : "вровень с \(ahead.name)"
        }
        WidgetShare.update { snapshot in
            snapshot.cupName = cup?.name ?? "Idre Cup"
            snapshot.dayNumber = reply.dayNumber
            snapshot.points = row.points
            snapshot.place = row.points > 0 ? index + 1 : nil
            snapshot.behind = behind
            snapshot.topSpeed = row.topSpeed
            snapshot.hidesSpeed = isKid
            snapshot.vertical = row.vertical
            snapshot.runs = row.runs
        }
    }

    /// Вызвать на дуэль. Причина отказа сервера (соперник занят, предел на день) попадает в problem.
    func challenge(_ opponent: Person, kind: String, trail: Int?, minutes: Int) async -> Bool {
        var body: [String: Any] = ["opponent": opponent.id, "kind": kind, "minutes": minutes]
        if let trail { body["trail"] = trail }
        let payload = body
        return await attempt { api in
            let _: DuelReply = try await api.send("POST", "/v1/duels", body: payload)
        }
    }

    /// Ставка зрителя на чужую дуэль: pick — id одного из двоих. Пока приём открыт, ставку можно поменять.
    func bet(_ duel: Duel, on pick: String) async -> Bool {
        await attempt { api in
            let _: DuelReply = try await api.send("POST", "/v1/duels/\(duel.id)/bet", body: ["pick": pick])
        }
    }

    /// Ответ на вызов: accept, decline или cancel.
    func answer(_ duel: Duel, _ action: String) async -> Bool {
        await attempt { api in
            let _: DuelReply = try await api.send("POST", "/v1/duels/\(duel.id)/\(action)")
        }
    }

    // MARK: - Аватары

    func setAvatar(_ image: UIImage) async {
        guard let jpeg = Self.avatarData(from: image) else {
            problem = "Не получилось подготовить картинку"
            return
        }
        await attempt { api in
            _ = try await api.uploadAvatar(jpeg)
            await refresh()
        }
    }

    func removeAvatar() async {
        await attempt { api in
            let _: AvatarReply = try await api.send("DELETE", "/v1/me/avatar")
            await refresh()
        }
    }

    func avatarImage(for person: Person) async -> UIImage? {
        guard let version = person.avatar, let api else { return nil }
        let key = "\(person.id)-\(version)" as NSString
        if let ready = avatars.object(forKey: key) { return ready }
        // Свою картинку профиль получает и без группы; чужие — только у участников своего кубка.
        let loaded: Data?
        if person.id == profile?.id {
            loaded = try? await api.ownAvatar(version: version)
        } else if kid(person.id) != nil {
            loaded = try? await api.kidAvatar(of: person.id, version: version)
        } else {
            loaded = try? await api.avatar(of: person.id, version: version)
        }
        guard let data = loaded, let image = UIImage(data: data) else { return nil }
        avatars.setObject(image, forKey: key)
        return image
    }

    /// Квадрат 256×256 из середины картинки, JPEG около 20–40 КБ.
    static func avatarData(from image: UIImage) -> Data? {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let target = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let scale = target.width / side
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (target.width - drawn.width) / 2, y: (target.height - drawn.height) / 2)
        let square = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: drawn))
        }
        return square.jpegData(compressionQuality: 0.82)
    }

    // MARK: - Отправка трека

    /// Отправляет на сервер точки, которых там ещё нет. Вызывается раз в полминуты, в кармане — раз в минуту.
    /// Трек принадлежит профилю: уходит и без группы, один раз для всех групп.
    func sync(_ tracker: Tracker) async {
        guard let api, hasProfile, !isSyncing, let owner = profile?.id ?? me?.id else { return }
        isSyncing = true
        defer { isSyncing = false }

        let mark = UploadMark(defaults: defaults)
        // До сети: если весь первый день не будет связи, утром он всё равно уйдёт на сервер.
        if let rider = profile?.id, mark.claim(rider) { uploadedUntil = nil }
        if uploadedUntil == nil {
            // Запуск или вход: сверяемся сразу, дальше раз в час.
            nextTrackCheck = .distantPast
            if let sent = mark.sent(for: owner) {
                uploadedUntil = mark.start(for: owner, known: sent)
            } else if let reply: TracksReply = try? await api.send("GET", "/v1/tracks/last") {
                uploadedUntil = mark.start(for: owner, known: reply.last)
            } else {
                return
            }
        }

        // Не больше пяти пачек за раз, чтобы не держать связь слишком долго.
        for _ in 0..<5 {
            let batch = tracker.points(after: uploadedUntil ?? 0, limit: 2_000)
            guard let until = batch.last?.time.timeIntervalSince1970 else { break }
            let rows = batch.map { [$0.time.timeIntervalSince1970, $0.latitude, $0.longitude, $0.altitude, $0.speed, $0.accuracy] }
            guard let reply: TracksReply = try? await api.send("POST", "/v1/tracks", body: ["points": rows]) else { return }
            uploadedUntil = until
            mark.accept(until: until, count: batch.count, saved: reply.saved, last: reply.last, for: owner)
            if batch.count < 2_000 { break }
        }

        // Базу сервера могли вернуть из копии: принятого после неё там уже нет, хотя телефон считает его отправленным.
        let known = mark.known(for: owner)
        guard !known.isEmpty, Date() >= nextTrackCheck else { return }
        let times = known.map { String(format: "%.3f", $0) }.joined(separator: ",")
        if let reply: TracksReply = try? await api.send("GET", "/v1/tracks/last?known=\(times)") {
            nextTrackCheck = Date().addingTimeInterval(3_600)
            // Отметка отодвинута: следующий обмен начнёт с неё.
            if mark.rewind(last: reply.last, for: owner) { uploadedUntil = nil }
        } else {
            nextTrackCheck = Date().addingTimeInterval(300)
        }
    }
}

// MARK: - Группы: то, что меняет закрытое состояние сессии (остальное — GroupsSession.swift)

extension Session {
    /// Сервер с группами: я в выбранной группе. Кубок в ней может идти, ждать начала или отсутствовать.
    /// Прежний запрос `/v1/me` отдаёт текущий кубок группы; у группы без единого кубка ответить ему нечем.
    func settle(in group: GroupDetail, api: API) async {
        do {
            let inCup: MeReply = try await api.send("GET", "/v1/me")
            remember(inCup)
        } catch let failure as ApiFailure where failure.code != "network" {
            defaults.removeObject(forKey: cacheKey)
            if cup != nil { clearCupState() }
            cup = nil
            me = group.me
            people = group.members
        } catch {
            // Нет связи: остаёмся с тем, что знали; без запомненного — с участниками из группы.
            if me?.id != group.me.id {
                me = group.me
                people = group.members
            }
        }
        phase = .signedIn
    }

    /// Выдуманная группа для снимков экрана.
    func show(_ demo: GroupsDemo) {
        let shown = demo.detail
        // -kidPhone YES: тот же телефон, но профиль детский — без скорости и без управления.
        let isKidPhone = defaults.bool(forKey: "kidPhone")
        profile = Profile(id: "demo-profile", name: shown.me.name, avatar: nil, isKid: isKidPhone)
        groupList = demo.list
        group = demo.isReachable ? shown : nil
        groupSeason = demo.isReachable ? demo.season : nil
        me = shown.me
        people = shown.members
        phase = .signedIn
    }
}
