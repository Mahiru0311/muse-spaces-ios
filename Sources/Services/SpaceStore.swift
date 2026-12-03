import Foundation
import Combine
import WebKit

/// Owns all Spaces. Single source of truth.
/// Only ONE Space is active at a time on iOS — that is the lightweight rule.
/// Switching destroys the old WKWebView and builds a new one from the new
/// Space's data store. Data stores persist; WebViews do not.
@MainActor
final class SpaceStore: ObservableObject {
    @Published private(set) var spaces: [Space] = []
    @Published private(set) var activeSpaceID: UUID?
    @Published private(set) var persistenceError: String?
    private var persistenceLocked = false

    var activeSpace: Space? { spaces.first { $0.id == activeSpaceID } }

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("spaces.json")
    }()

    init() {
        load()
        // 第一次打开就直接进浏览器，不要停在空白页。
        // 默认空间打开就是 muse.ai，用户不用先建空间才能看到浏览器。
        if spaces.isEmpty && !persistenceLocked {
            createSpace(name: "我的空间")
        }
    }

    func createSpace(name: String) {
        let space = Space(name: name)
        spaces.append(space)
        activeSpaceID = space.id
        save()
    }

    /// 完整创建（新建空间表单用）：头像、名字、随机指纹、代理、AI 一次定好。
    /// 指纹在创建时生成，创建后不再变；代理从订阅里挑一个节点；
    /// AI 决定这个空间的首页（Muse / ChatGPT / Claude / Grok / 自定义网址）。
    func createSpace(name: String, colorHex: String = "#5B8DEF", emoji: String,
                     fingerprint: FingerprintProfile, proxy: ProxyConfig,
                     avatarImageData: Data? = nil,
                     ai: AIProvider = .muse, homepageURL: String? = nil,
                     setupConfirmed: Bool = true,
                     lockdownMode: Bool = false,
                     canvasFarbling: Bool = false) {
        let space = Space(name: name, colorHex: colorHex, emoji: emoji,
                          fingerprint: fingerprint, proxy: proxy,
                          avatarImageData: avatarImageData,
                          ai: ai, homepageURL: homepageURL,
                          setupConfirmed: setupConfirmed,
                          lockdownMode: lockdownMode,
                          canvasFarbling: canvasFarbling)
        spaces.append(space)
        activeSpaceID = space.id
        save()
    }


    /// 提交引导登录完成后确认保存的新空间（已包含登录 Cookie 的独立数据仓库）。
    func commitSpace(_ space: Space) {
        var finalized = space
        finalized.setupConfirmed = true
        finalized.lastUsedAt = Date()
        if let i = spaces.firstIndex(where: { $0.id == finalized.id }) {
            spaces[i] = finalized
        } else {
            spaces.append(finalized)
        }
        activeSpaceID = finalized.id
        save()
    }

    static func discardDraftDataStore(id: UUID) async {
        let store = WKWebsiteDataStore(forIdentifier: id)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                             modifiedSince: Date.distantPast) { cont.resume() }
        }
    }

    /// 编辑空间：改名字、头像、代理。指纹不参与编辑——
    /// 指纹创建时定死，改了等于换了一个人，会被关联。
    func updateSpace(_ space: Space) {
        guard let i = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        spaces[i] = space
        save()
    }

    /// 把订阅里的一个节点配成一个空间的代理。
    /// HTTP / SOCKS5 直接指过去；VMess / VLESS / Trojan / SS
    /// 指到这个空间的本地监听（127.0.0.1:18001 起），由 v0.3 的
    /// 进程内内核（libbox）提供。
    static func proxyConfig(for node: ProxyNode, subscriptionID: UUID, spaceIndex: Int) -> ProxyConfig {
        switch node.kind {
        case .http, .socks5:
            return ProxyConfig(kind: node.kind, host: node.host, port: node.port,
                               username: node.username, password: node.password,
                               localPort: nil, nodeLabel: node.label,
                               country: node.country, subscriptionID: subscriptionID.uuidString)
        case .local:
            return ProxyConfig(kind: .local, host: nil, port: nil,
                               username: nil, password: nil,
                               localPort: 18001 + spaceIndex,
                               nodeLabel: node.label,
                               country: node.country, subscriptionID: subscriptionID.uuidString)
        case .none:
            return .none
        }
    }

    /// 给一个空间换代理：改配置、保存、立刻用到它自己的数据仓库上。
    /// 换代理就是打开代理：选了节点，开关就是开的。
    /// 换完调用方刷新网页即可；失败（比如节点不通）时空间保持离线，
    /// 不会悄悄直连。
    /// 为空间分配不冲突的本地监听端口（避免删除前面空间后下标前移导致端口撞车）。
    func nextLocalPort(excluding spaceID: UUID? = nil) -> Int {
        let used = Set(spaces.filter { $0.id != spaceID }.compactMap { $0.proxy.localPort })
        var port = 18001
        while used.contains(port) { port += 1 }
        return port
    }

    func updateLastURL(_ urlString: String, for spaceID: UUID) {
        guard let i = spaces.firstIndex(where: { $0.id == spaceID }),
              spaces[i].lastURL != urlString else { return }
        spaces[i].lastURL = urlString
        save()
    }

    func applyProxy(node: ProxyNode, subscriptionID: UUID, to space: Space) async throws {
        guard let index = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        var updated = space
        var cfg = Self.proxyConfig(for: node, subscriptionID: subscriptionID, spaceIndex: index)
        if cfg.kind == .local {
            cfg.localPort = space.proxy.localPort ?? nextLocalPort(excluding: space.id)
        }
        updated.proxy = cfg
        updated.proxyEnabled = true
        spaces[index] = updated
        save()
        // 协议节点先起内核（本地监听），再把代理配到数据仓库上；
        // 内核起不来，ProxyManager.apply 的健康检查会让它离线。
        if updated.proxy.kind == .local {
            try await CoreManager.shared.startCore(for: updated, node: node)
        }
        let dataStore = WKWebsiteDataStore(forIdentifier: space.dataStoreID)
        try await ProxyManager.apply(space: updated, to: dataStore)
    }

    /// 代理开关：关了这个空间就离线，不会直连；开了就用它配好的节点。
    /// 开关本身不换节点——开了但没配过节点，还是离线，等用户挑一个。
    func setProxyEnabled(_ enabled: Bool, for space: Space) {
        guard let index = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        var updated = space
        updated.proxyEnabled = enabled
        spaces[index] = updated
        save()
        // 关了代理，内核也不用跑了，顺手关掉。
        if !enabled {
            CoreManager.shared.stopCore(for: space)
        }
    }

    func deleteSpace(_ space: Space) {
        spaces.removeAll { $0.id == space.id }
        if activeSpaceID == space.id { activeSpaceID = spaces.first?.id }
        // 删空间就把它的登录、缓存、本地存储一起清掉，
        // 不然数据还留在手机里，等于没删。
        Task { await wipeSpaceData(space) }
        CoreManager.shared.stopCore(for: space)
        save()
    }

    func switchTo(_ space: Space) {
        // Fail-closed: caller verifies fingerprint coherence + proxy health
        // BEFORE calling this. If verification fails, do not switch.
        activeSpaceID = space.id
        var updated = space
        updated.lastUsedAt = Date()
        if let i = spaces.firstIndex(where: { $0.id == space.id }) { spaces[i] = updated }
        save()
        // 切到一个不联网的空间，旧空间的内核不用再跑了。
        if !space.proxyEnabled || space.proxy.kind == .none {
            CoreManager.shared.stopSpaceCore()
        }
    }

    /// 清掉一个空间的全部浏览数据（Cookie、缓存、localStorage……），
    /// 空间本身留着。DuckDuckGo 的“一键清除”（Fire Button）就是这个：
    /// 点一下，这个空间就跟刚登录前一样干净。
    func wipeSpaceData(_ space: Space) async {
        let store = WKWebsiteDataStore(forIdentifier: space.dataStoreID)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                             modifiedSince: Date.distantPast) { cont.resume() }
        }
    }

    /// 换这个空间的 AI（比如 Muse 换成 ChatGPT）：
    /// 一个空间只能登录一个 AI，换了就把旧 AI 的登录数据清掉，
    /// 再把首页换成新 AI 的官网。指纹不动——换 AI 不是换人，
    /// 指纹是空间的身份，改了等于换了一个人。
    func changeAI(_ ai: AIProvider, homepageURL: String?, for space: Space) async {
        guard let index = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        var updated = space
        updated.ai = ai
        let home = (homepageURL?.isEmpty == false ? homepageURL! : ai.homepageURL)
        updated.homepageURL = home
        updated.lastURL = home
        // 换 AI 会清除旧网站数据；新的登录由用户在网页中完成。
        updated.setupConfirmed = true
        spaces[index] = updated
        save()
        await wipeSpaceData(updated)
    }

    private func load() {
        do {
            guard let data = try SecureFileStore.read(from: fileURL) else { return }
            let decoded = try JSONDecoder().decode([Space].self, from: data)
            // Legacy setupConfirmed only reflected a UI checkbox, not verified account identity.
            // Normalize it away: the Space boundary is the data store, not a cookie-presence guess.
            spaces = decoded.map { item in
                var normalized = item
                normalized.setupConfirmed = true
                return normalized
            }
            activeSpaceID = spaces.first?.id
            // Transparent one-time migration from the previous plaintext JSON.
            if !SecureFileStore.isEncrypted(fileURL) || decoded.contains(where: { !$0.setupConfirmed }) { save() }
        } catch {
            // Never interpret corrupt/undecryptable data as an empty account list.
            // In particular, do not create a new default Space over the old file.
            persistenceLocked = true
            persistenceError = error.localizedDescription
        }
    }

    private func save() {
        guard !persistenceLocked else { return }
        do {
            let data = try JSONEncoder().encode(spaces)
            try SecureFileStore.write(data, to: fileURL)
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
        }
    }
}
