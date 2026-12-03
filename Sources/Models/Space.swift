import Foundation

/// 一个空间只属于一个 AI：Muse、ChatGPT、Claude、Grok，
/// 或者用户自己填的网址。不只是 Muse——以后就是浏览器，
/// 哪个 AI 都是一个网页，登录官网就能聊。
/// 这是 Ling 定死的规矩：一个空间只能登录一个账号、一个 AI，
/// 绝不允许一个空间里既登 Muse 又登 ChatGPT。
/// 网址是用户自己换的（“直接让用户自己可以更换网址”）——
/// 换 AI 就是换这个空间的身份，旧 AI 的登录数据要清掉
/// （见 SpaceStore.changeAI），不然一个空间里会攒下两个 AI 的登录。
enum AIProvider: String, CaseIterable, Codable {
    case muse, chatgpt, claude, grok, custom

    var label: String {
        switch self {
        case .muse: return "Muse"
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .grok: return "Grok"
        case .custom: return "自定义"
        }
    }

    /// 这个 AI 默认打开的首页。
    var homepageURL: String {
        switch self {
        case .muse: return "https://muse.ai/"
        case .chatgpt: return "https://chatgpt.com/"
        case .claude: return "https://claude.ai/"
        case .grok: return "https://grok.com/"
        case .custom: return ""
        }
    }

    /// 这个 AI 登录 / 聊天用的域名（导航守卫用）。
    /// 别的 AI 的这些域名，在这个空间里打不开。
    var chatHosts: [String] {
        switch self {
        case .muse: return ["muse.ai"]
        case .chatgpt: return ["chatgpt.com", "chat.openai.com"]
        case .claude: return ["claude.ai"]
        case .grok: return ["grok.com"]
        case .custom: return []
        }
    }

    /// 登录时跳过去的认证域名（同样守卫）。
    var authHosts: [String] {
        switch self {
        case .muse: return []
        case .chatgpt: return ["auth.openai.com", "platform.openai.com"]
        case .claude: return ["console.anthropic.com"]
        case .grok: return []
        case .custom: return []
        }
    }

    /// 这个空间允许打开的 AI 域名（自己的聊天 + 认证域名）。
    var allowedHosts: [String] { chatHosts + authHosts }

    /// 所有 AI 的域名合集（导航守卫的黑名单底本）。
    static var allAIHosts: [(host: String, provider: AIProvider)] {
        AIProvider.allCases.flatMap { p in
            (p.chatHosts + p.authHosts).map { (host: $0, provider: p) }
        }
    }

    /// 这个网址是不是别的 AI 的登录页？是的话返回那个 AI，
    /// 导航守卫用它来拦。自己的 AI、不是 AI 的站，都返回 nil。
    /// x.com 不在黑名单里：它是社交站，不是 AI 聊天页，
    /// Grok 登录要走 x.com 时，Grok 空间里放行，别的空间也不拦。
    static func otherAI(for url: URL, current: AIProvider, customHost: String?) -> AIProvider? {
        guard let host = url.host?.lowercased() else { return nil }
        // 自定义空间自己的域名放行。
        if current == .custom, let customHost, !customHost.isEmpty,
           host == customHost || host.hasSuffix("." + customHost) { return nil }
        for (aiHost, provider) in allAIHosts where provider != current {
            if host == aiHost || host.hasSuffix("." + aiHost) { return provider }
        }
        return nil
    }
}

/// A Space is one person, one Muse account, one complete browser.
/// Everything that can leak identity is owned by the Space, never shared.
struct Space: Identifiable, Codable, Equatable {
    var id: UUID
    /// WKWebsiteDataStore identifier. One UUID = one persistent store.
    /// iOS 17+: `WKWebsiteDataStore(forIdentifier: id)`
    var dataStoreID: UUID
    var name: String          // e.g. "Dad"
    var colorHex: String      // e.g. "#5B8DEF"
    var emoji: String         // Space avatar fallback, e.g. "👨"
    /// 用户自己导入的头像（256×256 JPEG），有它就用它，没它用 emoji。
    var avatarImageData: Data? = nil
    var note: String
    var createdAt: Date
    var lastUsedAt: Date?
    var lastURL: String       // restore point, default = homepageURL
    /// 这个空间属于哪个 AI（默认 Muse）。一个空间一个 AI，绝不混登。
    var ai: AIProvider = .muse
    /// 这个空间的首页：AI 的官网，用户自己能换。
    var homepageURL: String = "https://muse.ai/"
    var fingerprint: FingerprintProfile
    var proxy: ProxyConfig
    /// 代理开关，默认关闭：新建空间时没选节点就是关的，
    /// 打开后这个空间才能联网；关了就离线，不会直连。
    var proxyEnabled: Bool = false
    /// Legacy compatibility field from the old setup-confirmation UI.
    /// Account identity is not inferred from cookie presence; all new Spaces set this to true.
    var setupConfirmed: Bool = true
    /// 锚定的出口 IP（用于检测机场节点后台悄悄换 IP 导致的跨区/跳变风险）。
    var pinnedExitIP: String? = nil
    /// 是否启用 WebKit 锁定模式（关闭 JIT 与高危 Web 特性，极致防漏洞）。
    var lockdownMode: Bool = false
    /// 是否启用 Canvas/Audio 1-bit 微扰（默认关闭以兼容 Cloudflare Turnstile；同机多空间隔离靠独立数据仓库与独立 IP）。
    var canvasFarbling: Bool = false

    /// 自定义空间的域名（homepageURL 的 host），导航守卫用。
    var customHost: String? {
        guard ai == .custom else { return nil }
        return URL(string: homepageURL)?.host?.lowercased()
    }

    /// 空间专属防检测扰动种子（由空间 UUID 确定性派生，每次加载保持一致，不随重启变化）。
    var identitySeed: UInt32 {
        var hash: UInt32 = 2166136261
        for b in id.uuidString.utf8 {
            hash ^= UInt32(b)
            hash = hash &* 16777619
        }
        return hash == 0 ? 0x9e3779b9 : hash
    }

    init(name: String, colorHex: String = "#5B8DEF", emoji: String = "👤") {
        self.init(name: name, colorHex: colorHex, emoji: emoji,
                  fingerprint: FingerprintProfile.defaultEnglish(), proxy: .none)
    }

    /// 完整创建：空间数据仓库和网络配置在创建时确定。
    init(name: String, colorHex: String = "#5B8DEF", emoji: String, fingerprint: FingerprintProfile, proxy: ProxyConfig, avatarImageData: Data? = nil, ai: AIProvider = .muse, homepageURL: String? = nil, setupConfirmed: Bool = true, lockdownMode: Bool = false, canvasFarbling: Bool = false) {
        let id = UUID()
        self.id = id
        self.dataStoreID = id
        self.name = name
        self.colorHex = colorHex
        self.emoji = emoji
        self.avatarImageData = avatarImageData
        self.note = ""
        self.createdAt = Date()
        self.lastUsedAt = nil
        self.ai = ai
        let home = (homepageURL?.isEmpty == false ? homepageURL! : ai.homepageURL)
        self.homepageURL = home
        self.lastURL = home
        self.fingerprint = fingerprint
        self.proxy = proxy
        // 建空间时选了节点，代理就是开的；没选就是关的。
        self.proxyEnabled = proxy.kind != .none
        self.setupConfirmed = setupConfirmed
        self.lockdownMode = lockdownMode
        self.canvasFarbling = canvasFarbling
    }
}

/// Pinned, coherent fingerprint. Generated once, never randomised per launch.
/// A fingerprint whose parts disagree (US IP + Shanghai timezone + zh-CN)
/// is more suspicious than a plain real one.
struct FingerprintProfile: Codable, Equatable {
    var locale: String        // "en-US"
    var language: String      // "en-US"
    var timeZoneID: String    // "America/New_York"
    var userAgent: String     // full UA, must match platform + WebGL vendor
    var platform: String      // "iPhone"
    var screenWidth: Int
    var screenHeight: Int
    var devicePixelRatio: Double
    var webGLVendor: String
    var webGLRenderer: String
    var hardwareConcurrency: Int
    var deviceMemoryGB: Int
    var webRTCBlocked: Bool   // true: never leak a local IP
    var maxTouchPoints: Int = 5   // iPhone 一律 5 点触控
    var colorDepth: Int = 24      // iPhone 屏幕色深一律 24

    static func defaultEnglish() -> FingerprintProfile {
        FingerprintProfile(
            locale: "en-US",
            language: "en-US",
            timeZoneID: "America/New_York",
            userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1",
            platform: "iPhone",
            screenWidth: 393,
            screenHeight: 852,
            devicePixelRatio: 3.0,
            webGLVendor: "Apple Inc.",
            webGLRenderer: "Apple GPU",
            hardwareConcurrency: 6,
            deviceMemoryGB: 8,
            webRTCBlocked: true
        )
    }

    /// Coherence & AI region check: IP country / timezone / language must agree,
    /// and neither the proxy country nor the fingerprint may belong to an AI-unsupported region (e.g. CN/HK/MO/RU).
    func isCoherent(with proxyCountry: String?) -> Bool {
        guard AIRegionPolicy.isSupportedFingerprint(
            timeZoneID: timeZoneID, locale: locale, language: language
        ) else { return false }
        guard let proxyCountry, !proxyCountry.isEmpty else { return true }
        let code = proxyCountry.uppercased()
        guard AIRegionPolicy.isSupported(countryCode: code) else { return false }
        switch code {
        case "US": return timeZoneID.hasPrefix("America/")
        case "CA": return timeZoneID.hasPrefix("America/")
        case "JP": return timeZoneID == "Asia/Tokyo"
        case "SG": return timeZoneID == "Asia/Singapore"
        case "TW": return timeZoneID == "Asia/Taipei"
        case "KR": return timeZoneID == "Asia/Seoul"
        case "GB": return timeZoneID == "Europe/London"
        case "DE": return timeZoneID == "Europe/Berlin"
        case "FR": return timeZoneID == "Europe/Paris"
        case "NL": return timeZoneID == "Europe/Amsterdam"
        case "AU": return timeZoneID.hasPrefix("Australia/")
        default: return true
        }
    }

    /// 随机生成一个指纹——只在创建空间时生成一次，创建后不能改。
    ///
    /// 安全的做法（fingerprint-suite / Camoufox / Persona Studio）：
    /// 指纹不是逐项随机拼出来的，是从真实设备数据里整套取出来的——
    /// 先选一个真实机型原型（archetype），再从这个原型里取出一整套
    /// 互相吻合的参数（屏幕、UA、iOS 版本、核心数、内存、显卡、触控点、
    /// 色深），时区按代理国家来，浏览器语言固定 en-US。
    /// 逐项随机拼的指纹各部分对不上（比如 iPhone 15 的屏幕配着
    /// iPhone 17 的内存），比真机型更可疑，检测方一眼就能看出来。
    /// fingerprint-suite 的做法就是这样：用真实浏览器指纹数据集，
    /// 一次取一整套；Camoufox 也是：指纹来自真实浏览器数据。
    ///
    /// screenSize 是这台真机的屏幕点数（调用方从 UIScreen 读）：
    /// 机型只从屏幕尺寸吻合的原型里挑——Camoufox 的规矩，
    /// “让真实几何成为身份”。屏幕是页面能直接量出来的
    /// （innerWidth、CSS 媒体查询），指纹里的屏幕和真机不一样，
    /// 注入脚本改 screen.width 也救不回来（改了就和布局对不上）。
    /// 所以屏幕必须取真机的，只在内存、iOS 版本这些看不见的地方变。
    /// 屏幕尺寸对不上任何原型（新机型）时，退回全部原型里随机挑。
    static func random(region: ProxyRegion, screenSize: (width: Int, height: Int)? = nil) -> FingerprintProfile {
        struct Archetype {
            let device: String   // 显示给用户看的机型名
            let width: Int       // 屏幕点数（真实值）
            let height: Int
            let cores: Int
            let memoryGB: Int
        }
        // 9 个真实存在的 iPhone 机型 + 真实屏幕尺寸 + 真实内存。
        // iOS 版本和屏幕、核心数、内存一起取自同一个原型，不混搭。
        let archetypes = [
            Archetype(device: "iPhone 15", width: 393, height: 852, cores: 6, memoryGB: 6),
            Archetype(device: "iPhone 15 Pro", width: 393, height: 852, cores: 6, memoryGB: 8),
            Archetype(device: "iPhone 15 Pro Max", width: 430, height: 932, cores: 6, memoryGB: 8),
            Archetype(device: "iPhone 16", width: 393, height: 852, cores: 6, memoryGB: 8),
            Archetype(device: "iPhone 16 Pro", width: 402, height: 874, cores: 6, memoryGB: 8),
            Archetype(device: "iPhone 16 Pro Max", width: 440, height: 956, cores: 6, memoryGB: 8),
            Archetype(device: "iPhone 16e", width: 390, height: 844, cores: 6, memoryGB: 8),
            Archetype(device: "iPhone 17", width: 402, height: 874, cores: 6, memoryGB: 12),
            Archetype(device: "iPhone 17 Pro Max", width: 440, height: 956, cores: 6, memoryGB: 12),
        ]
        let pool: [Archetype]
        if let screenSize {
            let matching = archetypes.filter { $0.width == screenSize.width && $0.height == screenSize.height }
            pool = matching.isEmpty ? archetypes : matching
        } else {
            pool = archetypes
        }
        let arch = pool.randomElement()!
        let iosVersion = ["26_0", "26_1"].randomElement()!
        let safariVersion = iosVersion == "26_1" ? "26.1" : "26.0"
        return FingerprintProfile(
            locale: "en-US",
            language: "en-US",
            timeZoneID: region.timeZoneID,
            userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS \(iosVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safariVersion) Mobile/15E148 Safari/604.1",
            platform: "iPhone",
            screenWidth: arch.width,
            screenHeight: arch.height,
            devicePixelRatio: 3.0,
            webGLVendor: "Apple Inc.",
            webGLRenderer: "Apple GPU",
            hardwareConcurrency: arch.cores,
            deviceMemoryGB: arch.memoryGB,
            webRTCBlocked: true
        )
    }

    /// 随机指纹用的机型名（只给界面显示，不参与指纹计算）。
    /// 创建时把机型名也记下来，用户在空间详情里能看到。
    var deviceName: String {
        switch (screenWidth, screenHeight, deviceMemoryGB) {
        case (440, 956, 12): return "iPhone 17 Pro Max"
        case (440, 956, _): return "iPhone 16 Pro Max"
        case (430, 932, _): return "iPhone 15 Pro Max"
        case (402, 874, 12): return "iPhone 17"
        case (402, 874, _): return "iPhone 16 Pro"
        case (390, 844, _): return "iPhone 16e"
        case (393, 852, 8): return "iPhone 16"
        case (393, 852, 6): return "iPhone 15"
        default: return "iPhone"
        }
    }
}

/// 代理国家 / 地区：创建空间时选，决定随机指纹的时区。
/// 浏览器语言始终是 en-US（最安全、最一致），时区按这里选的地区生成。
enum ProxyRegion: String, CaseIterable, Codable {
    case us = "US"
    case jp = "JP"
    case sg = "SG"
    case gb = "GB"
    case de = "DE"
    case tw = "TW"
    case kr = "KR"
    case ca = "CA"
    case au = "AU"
    case fr = "FR"
    case nl = "NL"

    /// 常见精选地区（用于新建空间快速选择），全部为 AI 厂商支持地区。
    static var primaryCases: [ProxyRegion] { [.us, .jp, .sg, .gb, .de] }

    var label: String {
        switch self {
        case .us: return "美国"
        case .jp: return "日本"
        case .sg: return "新加坡"
        case .gb: return "英国"
        case .de: return "德国"
        case .tw: return "台湾"
        case .kr: return "韩国"
        case .ca: return "加拿大"
        case .au: return "澳大利亚"
        case .fr: return "法国"
        case .nl: return "荷兰"
        }
    }

    var timeZoneID: String {
        switch self {
        case .us: return "America/New_York"
        case .jp: return "Asia/Tokyo"
        case .sg: return "Asia/Singapore"
        case .gb: return "Europe/London"
        case .de: return "Europe/Berlin"
        case .tw: return "Asia/Taipei"
        case .kr: return "Asia/Seoul"
        case .ca: return "America/Toronto"
        case .au: return "Australia/Sydney"
        case .fr: return "Europe/Paris"
        case .nl: return "Europe/Amsterdam"
        }
    }

    static func from(countryCode: String?) -> ProxyRegion? {
        guard let code = countryCode?.uppercased() else { return nil }
        return ProxyRegion(rawValue: code)
    }
}

/// Per-Space network. `.none` means OFFLINE — never direct.
/// A Space only goes online through its own proxy, set on its own
/// WKWebsiteDataStore (`proxyConfigurations`, iOS 17+). No system TUN,
/// no Packet Tunnel entitlement needed for browser traffic.
///
/// - `.http` / `.socks5`: the Space's data store points straight at the
///   node from the subscription. Lightest path, no local core.
/// - `.local`: the data store points at a per-Space local listener
///   (127.0.0.1:18001, 18002, …) served by the in-process core (v0.3:
///   Libclash / libbox) for VMess / VLESS / Trojan / SS nodes.
/// - `.none`: offline. The WebView is never created direct.
struct ProxyConfig: Codable, Equatable {
    var kind: Kind
    var host: String?         // upstream node host (http / socks5)
    var port: Int?            // upstream node port
    var username: String?     // proxy auth; password lives in the Keychain
    var password: String?     // v0.1 placeholder — v0.2 moves this to the Keychain, never spaces.json
    var localPort: Int?       // e.g. 18001 — in-process core listener for this Space
    var nodeLabel: String?    // e.g. "US · Node 1"
    var country: String?      // e.g. "US", used for coherence check
    var subscriptionID: String?

    enum Kind: String, Codable { case none, http, socks5, local }

    static let none = ProxyConfig(kind: .none, host: nil, port: nil, username: nil, password: nil, localPort: nil, nodeLabel: nil, country: nil, subscriptionID: nil)
}
