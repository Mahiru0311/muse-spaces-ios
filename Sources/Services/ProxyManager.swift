import Foundation
import Network
import WebKit

/// Per-Space network, fail-closed.
///
/// Yes, this works on iOS — no system TUN, no Packet Tunnel entitlement.
/// iOS 17+ has a public, per-data-store proxy API:
/// `WKWebsiteDataStore.proxyConfigurations` (`[Network.ProxyConfiguration]`).
/// Every Space already owns its own `WKWebsiteDataStore(forIdentifier:)`,
/// so every Space gets its own proxy configuration on its own store.
/// That is the same API every proxy browser on iOS is built on
/// (Psylo, Onion Browser, and the ldjx7 original on macOS, which calls
/// `setProxyConfigurations:` with an HTTP CONNECT config and
/// `failover_allowed = false`).
///
/// How a Space goes online (v0.2):
/// 1. The user imports a subscription (Clash YAML, sing-box JSON, or a
///    base64 node list) over HTTPS only. Nodes are stored encrypted;
///    the subscription URL itself is a secret — never logged, never
///    synced in a bundle with cookies.
/// 2. One node is pinned per Space (hash of the Space id, like the
///    ldjx7 proxy pool). Failover only after 2 failures, then a 60s
///    cooldown — never silently hop nodes, or the egress IP changes
///    mid-session and the account looks shared.
/// 3. If the node is a plain HTTP CONNECT or SOCKS5 proxy, the Space's
///    data store points straight at it — no local listener, no core.
/// 4. If the node is VMess / VLESS / Trojan / Shadowsocks / Hysteria,
///    it needs an in-process core (v0.3: Libclash / libbox) listening on
///    a per-Space local port (127.0.0.1:18001, 18002, …). The store then
///    points at that local listener. iOS cannot launch a mihomo sidecar
///    as a child process — the core must run in-process, not as a TUN.
/// 5. The WebView is created only after the proxy is set and a health
///    check passes. Any failure leaves the Space OFFLINE. Never direct.
///
/// What this is NOT: a system VPN. It does not tunnel other apps.
/// That is deliberate — only Muse traffic leaves through the Space's
/// node, and only one Space is active at a time, so iOS's
/// one-tunnel-at-a-time limit never bites. A system TUN is the
/// alternative, and it needs the `packet-tunnel-provider` entitlement;
/// per-Space proxy does not.
/// Subscription tokens must never be forwarded to a different host or
/// downgraded to HTTP during an automatic redirect.
private final class SubscriptionRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let allowedHost: String
    private let lock = NSLock()
    private var rejected = false

    init(allowedHost: String) {
        self.allowedHost = allowedHost.lowercased()
    }

    var didRejectRedirect: Bool {
        lock.lock()
        defer { lock.unlock() }
        return rejected
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let destination = request.url,
              destination.scheme?.lowercased() == "https",
              destination.host?.lowercased() == allowedHost else {
            lock.lock()
            rejected = true
            lock.unlock()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

@MainActor
enum ProxyManager {
    /// 失败要说得出原因：以前健康检查只返回 true/false，
    /// 浏览器离线只显示一句“代理没准备好”，测速只显示“超时”，
    /// 根本不知道是内核没起来、节点不通还是网站本身的问题。
    enum ProxyError: Error, LocalizedError {
        case noProxyConfigured
        case unsupportedRegion(String)
        case coherenceFailed
        case proxyUnreachable(String)
        case insecureSubscriptionURL
        case subscriptionFetchFailed
        case subscriptionHTTPStatus(Int)
        case subscriptionTooLarge
        case subscriptionRedirectedInsecurely
        case subscriptionParseFailed
        case nodeNeedsCore

        var errorDescription: String? {
            switch self {
            case .noProxyConfigured: return "代理是关闭的，打开代理后才能联网。"
            case .unsupportedRegion(let reason): return reason
            case .coherenceFailed: return "指纹和代理国家对不上，这个空间保持离线。"
            case .proxyUnreachable(let detail): return "代理没准备好：\(detail)"
            case .insecureSubscriptionURL: return "订阅链接必须是 https。"
            case .subscriptionFetchFailed: return "订阅拉取失败，检查链接和网络。"
            case .subscriptionHTTPStatus(let status): return "订阅服务器返回 HTTP \(status)。"
            case .subscriptionTooLarge: return "订阅内容超过 10 MB，已停止导入。"
            case .subscriptionRedirectedInsecurely: return "订阅重定向到了非 HTTPS 地址，已阻止导入。"
            case .subscriptionParseFailed: return "订阅解析失败：里面没有能认出来的节点。"
            case .nodeNeedsCore: return "这个节点需要内核。"
            }
        }
    }

    // MARK: - Applying a Space's proxy to its data store

    /// Set the Space's proxy on its own WKWebsiteDataStore, then verify it.
    /// Throws on any failure; the caller must show the offline view.
    static func apply(space: Space, to dataStore: WKWebsiteDataStore) async throws {
        // 代理开关是关的，或者没配节点——这个空间保持离线，不会直连。
        guard space.proxyEnabled, space.proxy.kind != .none else { throw ProxyError.noProxyConfigured }
        if let reason = AIRegionPolicy.blockedReason(for: space.proxy.country) {
            throw ProxyError.unsupportedRegion(reason)
        }
        guard AIRegionPolicy.isSupportedFingerprint(
            timeZoneID: space.fingerprint.timeZoneID,
            locale: space.fingerprint.locale,
            language: space.fingerprint.language
        ) else {
            throw ProxyError.unsupportedRegion("指纹时区或语言属于 AI 不支持地区，已拦截")
        }
        guard space.fingerprint.isCoherent(with: space.proxy.country) else {
            throw ProxyError.coherenceFailed
        }
        // 先记下旧配置：健康检查不过就恢复，别留一个死端口在数据仓库里。
        // 以前检查失败也抛错，但端口已经配上去了，浏览器照常建出来，
        // 指着一个没人监听的端口一直黑屏，还不报错（v0.3.12 真机）。
        let previous = dataStore.proxyConfigurations
        dataStore.proxyConfigurations = try proxyConfigurations(for: space.proxy)
        // 健康检查走这个空间自己的 AI 首页：Muse 空间查 muse.ai，
        // ChatGPT 空间查 chatgpt.com，各查各的。
        if let failure = await healthCheckFailure(proxy: space.proxy, urlString: space.homepageURL) {
            dataStore.proxyConfigurations = previous
            throw ProxyError.proxyUnreachable(failure)
        }
    }

    static func proxyConfigurations(for config: ProxyConfig) throws -> [ProxyConfiguration] {
        switch config.kind {
        case .none:
            throw ProxyError.noProxyConfigured
        case .local:
            // In-process core / bridge listener for this Space.
            guard let port = config.localPort, let nwPort = Self.nwPort(port) else {
                throw ProxyError.noProxyConfigured
            }
            return [ProxyConfiguration(
                httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: nwPort),
                tlsOptions: nil
            )]
        case .http:
            guard let host = config.host, let port = config.port, let nwPort = Self.nwPort(port) else {
                throw ProxyError.noProxyConfigured
            }
            var proxy = ProxyConfiguration(
                httpCONNECTProxy: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
                tlsOptions: nil
            )
            if let user = config.username, let pass = config.password {
                proxy.applyCredential(username: user, password: pass)
            }
            return [proxy]
        case .socks5:
            guard let host = config.host, let port = config.port, let nwPort = Self.nwPort(port) else {
                throw ProxyError.noProxyConfigured
            }
            var proxy = ProxyConfiguration(
                socksv5Proxy: .hostPort(host: NWEndpoint.Host(host), port: nwPort)
            )
            if let user = config.username, let pass = config.password {
                proxy.applyCredential(username: user, password: pass)
            }
            return [proxy]
        }
    }

    /// 端口转 NWEndpoint.Port：超范围就返回 nil，调用方当“没配好”处理。
    /// 以前这里是 `NWEndpoint.Port(rawValue: UInt16(port))!`——
    /// 端口是订阅里来的，没验过范围；port 小于 0、大于 65535
    /// 会让 UInt16(port) 直接 trap，port 是 0 会让 `!` 崩掉
    /// （2026-12-03 审计出来的真 bug，只影响 HTTP / SOCKS5 直连节点，
    /// 协议节点走本地端口，本来就是安全的）。
    private static func nwPort(_ port: Int) -> NWEndpoint.Port? {
        guard port > 0, port <= 65535 else { return nil }
        return NWEndpoint.Port(rawValue: UInt16(port))
    }

    // MARK: - Health check (fail-closed)

    /// GET 这个空间自己的 AI 首页 through the Space's own proxy.
    /// No proxy, no load. A failed check means offline —
    /// the WebView is never created direct.
    /// 成功返回 nil；失败返回原因（节点不通 / 超时 / 状态码），
    /// 调用方直接显示给用户，别只写一句“没准备好”。
    static func healthCheckFailure(proxy: ProxyConfig, urlString: String) async -> String? {
        guard let configs = try? proxyConfigurations(for: proxy) else { return "代理没有配好" }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.proxyConfigurations = configs
        sessionConfig.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: sessionConfig)
        guard let url = URL(string: urlString) else { return "检查地址写错了" }
        var request = URLRequest(url: url)
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        do {
            let (_, response) = try await session.data(for: request)
            guard let code = (response as? HTTPURLResponse)?.statusCode else { return "没有拿到响应" }
            // ChatGPT / Claude 等受 Cloudflare 保护的站点对裸 URLSession 常返回 403 或 302 跳转，
            // 只要收到 2xx–4xx（非 407 代理认证失败）即证明代理隧道与目标站点 TLS 通路正常。
            if code == 407 { return "代理认证失败（407）" }
            return (200...499).contains(code) ? nil : "网站或网关返回异常（\(code)）"
        } catch {
            // 经进程内内核（.local）时，本地监听口是通的（测速刚走过它），
            // -1004 的意思就是“节点连不上这个网站”，不是“连不上节点服务器”——
            // 以前那个文案把责任推给了节点服务器，节点明明是通的，误导人
            // （v0.3.12 真机）。直连代理（.http / .socks5）不改，-1004
            // 在那儿可能是代理服务器本身不通，旧文案是对的。
            if proxy.kind == .local,
               let urlError = error as? URLError,
               urlError.code == .cannotConnectToHost,
               let host = url.host {
                return "代理连不上 \(host)"
            }
            return describeURLError(error)
        }
    }

    /// 把 URLSession 的错误翻译成人话：超时就是超时，拒连就是拒连。

    struct IPSourceFinding: Identifiable, Sendable {
        let sourceName: String
        let ip: String?
        let countryCode: String?
        let city: String?
        let asnOrg: String?
        let isProxyOrHosting: Bool
        let isTor: Bool
        var id: String { sourceName }
    }

    struct IPPurityReport: Sendable {
        let exitIP: String?
        let countryCode: String?
        let city: String?
        let asnOrg: String?
        let findings: [IPSourceFinding]
        let blockedReason: String?
        let riskWarnings: [String]

        var isAllowed: Bool { blockedReason == nil && exitIP != nil }

        var summaryText: String {
            let cc = countryCode ?? "??"
            let ipText = exitIP ?? "未知IP"
            if let blockedReason {
                return "\(cc) · \(ipText) · 已拦截（\(blockedReason)）"
            }
            if riskWarnings.isEmpty {
                return "\(cc) · \(ipText) · 多源纯净"
            }
            return "\(cc) · \(ipText) · \(riskWarnings.joined(separator: " / "))"
        }
    }

    private static let datacenterKeywords: [String] = [
        "amazon", "aws", "google cloud", "digitalocean", "vultr", "linode",
        "akamai", "oracle", "microsoft", "azure", "hetzner", "ovh",
        "alibaba", "aliyun", "tencent", "m247", "datacamp", "choopa",
        "leaseweb", "contabo", "scaleway", "zenlayer", "psychz", "cogent",
        "cloudflare", "hosting", "server", "vps", "cloud"
    ]

    /// 多源聚合 IP 纯净度与归属地核验（严格走空间代理，绝不直连）。
    /// 并行查询 Cloudflare Trace / ipwho.is / ipinfo.io / FreeIPAPI，
    /// 任意来源命中受限地区（CN/HK/MO/RU等）、Tor 或多源归属地冲突即硬拦截断开。
    static func checkIPPurity(proxy: ProxyConfig) async -> IPPurityReport {
        guard let configs = try? proxyConfigurations(for: proxy) else {
            return IPPurityReport(
                exitIP: nil, countryCode: nil, city: nil, asnOrg: nil,
                findings: [], blockedReason: "代理未配置，已保持离线不直连", riskWarnings: []
            )
        }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.proxyConfigurations = configs
        sessionConfig.timeoutIntervalForRequest = 6
        sessionConfig.timeoutIntervalForResource = 8
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }

        let findings: [IPSourceFinding] = await withTaskGroup(of: IPSourceFinding?.self) { group in
            group.addTask { await fetchCloudflareTrace(session: session) }
            group.addTask { await fetchIPWhoIs(session: session) }
            group.addTask { await fetchIPInfo(session: session) }
            group.addTask { await fetchFreeIPAPI(session: session) }
            var collected: [IPSourceFinding] = []
            for await item in group {
                if let item { collected.append(item) }
            }
            return collected
        }

        let valid = findings.filter { $0.ip != nil || $0.countryCode != nil }
        guard !valid.isEmpty else {
            return IPPurityReport(
                exitIP: nil, countryCode: nil, city: nil, asnOrg: nil,
                findings: findings,
                blockedReason: "多源 IP 检测均不可达或超时，已断开不直连",
                riskWarnings: []
            )
        }

        // 1. 任意来源命中 Tor 节点 -> 立即断开
        if valid.contains(where: { $0.isTor }) {
            let primaryIP = valid.compactMap(\.ip).first
            return IPPurityReport(
                exitIP: primaryIP,
                countryCode: valid.compactMap(\.countryCode).first,
                city: valid.compactMap(\.city).first,
                asnOrg: valid.compactMap(\.asnOrg).first,
                findings: valid,
                blockedReason: "检测到 Tor 匿名出口，AI 厂商高危拦截，已断开不直连",
                riskWarnings: ["Tor 节点"]
            )
        }

        // 2. 任意来源命中 AI 不支持地区（中国大陆/香港/澳门/俄罗斯等）-> 立即断开
        for f in valid {
            if let cc = f.countryCode, let reason = AIRegionPolicy.blockedReason(for: cc) {
                return IPPurityReport(
                    exitIP: f.ip ?? valid.compactMap(\.ip).first,
                    countryCode: cc,
                    city: f.city ?? valid.compactMap(\.city).first,
                    asnOrg: f.asnOrg ?? valid.compactMap(\.asnOrg).first,
                    findings: valid,
                    blockedReason: "\(f.sourceName) 检测到\(reason)，已断开不直连",
                    riskWarnings: []
                )
            }
        }

        // 3. 多源归属地一致性检查
        let distinctCountries = Array(Set(valid.compactMap { $0.countryCode?.uppercased() })).sorted()
        if distinctCountries.count > 1 {
            return IPPurityReport(
                exitIP: valid.compactMap(\.ip).first,
                countryCode: distinctCountries.first,
                city: valid.compactMap(\.city).first,
                asnOrg: valid.compactMap(\.asnOrg).first,
                findings: valid,
                blockedReason: "多源 IP 归属地不一致（\(distinctCountries.joined(separator: " / "))），存在定位漂移风控风险，已断开",
                riskWarnings: ["多源地区冲突"]
            )
        }

        let primaryIP = valid.compactMap(\.ip).first
        let primaryCC = distinctCountries.first
        let primaryCity = valid.compactMap(\.city).first
        let primaryOrg = valid.compactMap(\.asnOrg).first

        var warnings: [String] = []
        if valid.contains(where: { $0.isProxyOrHosting }) {
            warnings.append("代理/机房标记")
        }
        if let org = primaryOrg?.lowercased(),
           datacenterKeywords.contains(where: { org.contains($0) }) {
            if !warnings.contains("代理/机房标记") {
                warnings.append("机房 ASN")
            }
        }

        return IPPurityReport(
            exitIP: primaryIP,
            countryCode: primaryCC,
            city: primaryCity,
            asnOrg: primaryOrg,
            findings: valid,
            blockedReason: nil,
            riskWarnings: warnings
        )
    }

    nonisolated private static func fetchCloudflareTrace(session: URLSession) async -> IPSourceFinding? {
        guard let url = URL(string: "https://1.1.1.1/cdn-cgi/trace"),
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else { return nil }
        var ip: String?
        var loc: String?
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("ip=") {
                ip = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if line.hasPrefix("loc=") {
                loc = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            }
        }
        return IPSourceFinding(sourceName: "Cloudflare", ip: ip, countryCode: loc,
                               city: nil, asnOrg: nil, isProxyOrHosting: false, isTor: false)
    }

    nonisolated private static func fetchIPWhoIs(session: URLSession) async -> IPSourceFinding? {
        guard let url = URL(string: "https://ipwho.is/"),
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["success"] as? Bool) != false else { return nil }
        let ip = json["ip"] as? String
        let cc = (json["country_code"] as? String)?.uppercased()
        let city = json["city"] as? String
        let conn = json["connection"] as? [String: Any]
        let org = (conn?["org"] as? String) ?? (conn?["isp"] as? String)
        let sec = json["security"] as? [String: Any]
        let isTor = (sec?["tor"] as? Bool) == true
        let isProxy = (sec?["proxy"] as? Bool) == true
            || (sec?["vpn"] as? Bool) == true
            || (sec?["hosting"] as? Bool) == true
        return IPSourceFinding(sourceName: "ipwho.is", ip: ip, countryCode: cc,
                               city: city, asnOrg: org, isProxyOrHosting: isProxy, isTor: isTor)
    }

    nonisolated private static func fetchIPInfo(session: URLSession) async -> IPSourceFinding? {
        guard let url = URL(string: "https://ipinfo.io/json"),
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let ip = json["ip"] as? String
        let cc = (json["country"] as? String)?.uppercased()
        let city = json["city"] as? String
        let org = json["org"] as? String
        return IPSourceFinding(sourceName: "ipinfo.io", ip: ip, countryCode: cc,
                               city: city, asnOrg: org, isProxyOrHosting: false, isTor: false)
    }

    nonisolated private static func fetchFreeIPAPI(session: URLSession) async -> IPSourceFinding? {
        guard let url = URL(string: "https://freeipapi.com/api/json"),
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let ip = json["ipAddress"] as? String
        let cc = (json["countryCode"] as? String)?.uppercased()
        let city = json["cityName"] as? String
        let isProxy = (json["isProxy"] as? Bool) == true
        return IPSourceFinding(sourceName: "FreeIPAPI", ip: ip, countryCode: cc,
                               city: city, asnOrg: nil, isProxyOrHosting: isProxy, isTor: false)
    }

    /// 通过空间代理查询实际出口 IP 与国家代码（用于拦截受限地区与检测出口 IP 跳变）。
    static func verifyExitInfo(proxy: ProxyConfig) async -> (country: String?, ip: String?) {
        guard let configs = try? proxyConfigurations(for: proxy),
              let url = URL(string: "https://1.1.1.1/cdn-cgi/trace") else { return (nil, nil) }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.proxyConfigurations = configs
        sessionConfig.timeoutIntervalForRequest = 6
        let session = URLSession(configuration: sessionConfig)
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else { return (nil, nil) }
        var loc: String?
        var ip: String?
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("loc=") {
                let v = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if !v.isEmpty { loc = v }
            } else if line.hasPrefix("ip=") {
                let v = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { ip = v }
            }
        }
        return (loc, ip)
    }

    static func describeURLError(_ error: Error) -> String {
        guard let urlError = error as? URLError else { return error.localizedDescription }
        switch urlError.code {
        case .timedOut: return "请求超时（10 秒没回）"
        case .cannotFindHost: return "找不到节点服务器"
        case .cannotConnectToHost: return "连不上节点服务器"
        case .networkConnectionLost: return "连接中途断了"
        case .notConnectedToInternet: return "手机没网"
        case .cancelled: return "请求被取消了"
        default: return urlError.localizedDescription
        }
    }

    // MARK: - Pinned node per Space (ldjx7 pool logic, simplified)

    /// Pin one node per Space by hashing the Space id. The pin only moves
    /// after 2 consecutive failures, then the failed node cools down 60s.
    /// A node that hops on every failure changes the egress IP mid-session.
    static func pinnedNode(for space: Space, from nodes: [ProxyNode]) -> ProxyNode? {
        guard !nodes.isEmpty else { return nil }
        var hash: UInt64 = 14695981039346656037
        for byte in space.id.uuidString.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return nodes[Int(hash % UInt64(nodes.count))]
    }

    // MARK: - Subscription import

    /// Fetch a subscription over HTTPS only. The URL carries a token and
    /// is a secret: it is never logged and never leaves the device except
    /// in this one HTTPS fetch. On failure the cached nodes stay in use.
    static func importSubscription(url: URL, name: String) async throws -> Subscription {
        guard url.scheme?.lowercased() == "https",
              url.host != nil,
              url.user == nil, url.password == nil else {
            throw ProxyError.insecureSubscriptionURL
        }

        // 订阅 URL 本身就是访问凭证。使用无 Cookie、无缓存的临时会话，
        // 不继承 Safari 登录态，也不把订阅响应写入 URLCache。
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 35
        configuration.httpAdditionalHeaders = [
            "Accept": "text/plain, application/json, application/yaml, text/yaml, */*",
            "User-Agent": "MuseSpaces/0.3"
        ]
        let redirectGuard = SubscriptionRedirectGuard(allowedHost: url.host ?? "")
        let session = URLSession(configuration: configuration,
                                 delegate: redirectGuard,
                                 delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let temporaryFile: URL
        let response: URLResponse
        do {
            (temporaryFile, response) = try await session.download(for: request)
        } catch {
            if redirectGuard.didRejectRedirect {
                throw ProxyError.subscriptionRedirectedInsecurely
            }
            throw ProxyError.subscriptionFetchFailed
        }
        defer { try? FileManager.default.removeItem(at: temporaryFile) }

        // 只允许同一 HTTPS 主机内重定向，避免订阅 token 被转发给第三方。
        guard !redirectGuard.didRejectRedirect,
              let finalURL = response.url,
              finalURL.scheme?.lowercased() == "https",
              finalURL.host?.lowercased() == url.host?.lowercased() else {
            throw ProxyError.subscriptionRedirectedInsecurely
        }
        guard let http = response as? HTTPURLResponse else {
            throw ProxyError.subscriptionFetchFailed
        }
        guard (200...299).contains(http.statusCode) else {
            throw ProxyError.subscriptionHTTPStatus(http.statusCode)
        }
        // 先检查临时文件大小，再读入内存，避免异常订阅一次性占满内存。
        let attributes = try FileManager.default.attributesOfItem(atPath: temporaryFile.path)
        let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard fileSize > 0, fileSize <= 10 * 1024 * 1024 else {
            throw fileSize == 0 ? ProxyError.subscriptionFetchFailed : ProxyError.subscriptionTooLarge
        }
        let data = try Data(contentsOf: temporaryFile, options: .mappedIfSafe)

        let result = try parseSubscription(data, url: finalURL)
        return Subscription(id: UUID(), name: name, url: url, nodes: result.nodes,
                            lastUpdated: Date(), skipped: result.skipped)
    }

    /// Parse Clash YAML / sing-box JSON / base64 node lists.
    /// vmess / vless / trojan / ss / anytls 走 v0.3 内核（needsCore = true），
    /// http / socks5 直接连。认出来但用不上的节点（协议暂不支持、
    /// 缺字段）不丢掉，放进 result.skipped，界面上显示原因——
    /// 2026-12-03 的订阅 49 个节点只导进来 14 个，就是悄悄丢掉的教训。
    static func parseSubscription(_ data: Data, url: URL) throws -> SubscriptionParser.ParseResult {
        do {
            let result = try SubscriptionParser.parse(data)
            // 全部节点暂不支持时也保留订阅和 skipped 原因，不能把
            // “识别到了但当前内核不能运行”伪装成“订阅内容为空”。
            guard !result.nodes.isEmpty || !result.skipped.isEmpty else {
                throw ProxyError.subscriptionParseFailed
            }
            return result
        } catch is ProxyError {
            throw ProxyError.subscriptionParseFailed
        } catch {
            throw ProxyError.subscriptionParseFailed
        }
    }
}

/// One node from a subscription.
/// - `kind` is the WKWebsiteDataStore kind: `.http` / `.socks5` go
///   straight to the node (v0.2, no core); protocol nodes (vmess /
///   vless / trojan / ss) are `.local` + `needsCore = true` — the
///   data store points at the per-Space local listener the v0.3 core
///   will serve. They are never silently downgraded to direct.
/// - `proto` is the subscription protocol ("http", "socks5", "vmess",
///   "vless", "trojan", "ss"); `uuid` / `password` carry the node
///   credentials. v0.1 stores them in subscriptions.json (same
///   posture as spaces.json); v0.2 moves them to the Keychain and
///   leaves only `credentialRef` here.
struct ProxyNode: Identifiable, Codable, Equatable {
    var id: UUID
    var label: String
    var kind: ProxyConfig.Kind
    var proto: String = ""
    var host: String
    var port: Int
    var username: String? = nil
    var password: String? = nil
    var uuid: String? = nil
    var tls: Bool = false
    var country: String?
    var credentialRef: String?
    var needsCore: Bool
    var latencyMs: Int?
    // v0.3：内核出站要用的传输细节。旧订阅数据里没有这些字段，
    // 解码时按默认值走（tcp、无 TLS SNI、无 flow），重新导入订阅会补全。
    var network: String = "tcp"    // tcp / ws / grpc
    var wsPath: String? = nil      // ws 路径 / grpc 服务名
    var wsHost: String? = nil      // ws Host 头
    var sni: String? = nil         // TLS SNI，默认用节点域名
    var alpn: [String]? = nil      // TLS ALPN
    var flow: String? = nil        // vless xtls-rprx-vision
    var cipher: String? = nil      // vmess security / ss 加密方式
    var alterId: Int = 0           // vmess alterId，默认 0
    // 订阅里写的 skip-cert-verify / insecure：节点要求跳过证书校验
    // （服务器证书和 SNI 对不上，或自签）。不按它写，TLS 握手就失败。
    // 这是订阅自己的要求，不是我们放宽——小火箭也是这么做的。
    var skipCertVerify: Bool = false
    // VLESS Reality（2026-12-03 加的，修“所有 VLESS 全超时”）：
    // 很多 VLESS 节点用 Reality——握手看起来和正常网站一模一样，
    // 服务器拿公钥验客户端。没有这三个字段，内核就按普通 TLS
    // 去握手，Reality 服务器直接拒绝，测速和浏览器都超时。
    // vless:// 链接里是 pbk / sid / fp，Clash 里是 reality-opts
    // （public-key / short-id）+ client-fingerprint，
    // sing-box JSON 里是 tls.reality / tls.utls。
    // 没有公钥就不算 Reality（普通 TLS 节点不受影响）。
    var realityPublicKey: String? = nil   // pbk / public-key
    var realityShortID: String? = nil     // sid / short-id（hex，最长 16 字符）
    var utlsFingerprint: String? = nil    // fp / client-fingerprint（chrome 等）
    /// 是不是 Reality 节点：有公钥就算。Reality 必须配 uTLS 指纹
    /// （sing-box 的 reality_client 强制要求 utls，没它直接报错），
    /// 没写 fp 就默认 chrome（sing-box 空指纹也默认 chrome）。
    var isReality: Bool {
        guard let k = realityPublicKey, !k.isEmpty else { return false }
        return true
    }
}

/// One imported subscription. The URL is a secret.
/// 导入时认出来但用不上的节点（比如协议暂不支持），存在这里，
/// 界面上要显示出来——不能悄悄丢掉，用户会以为订阅只有这几个节点。
struct Subscription: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var url: URL
    var nodes: [ProxyNode]
    var lastUpdated: Date
    var autoUpdateHours: Int = 12
    var skipped: [SkippedNode] = []
}

/// 导入时跳过的节点：名字 + 为什么跳过，界面上直接显示。
struct SkippedNode: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var label: String
    var reason: String
}
