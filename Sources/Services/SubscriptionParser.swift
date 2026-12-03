import Foundation

/// 订阅解析：Clash YAML / sing-box JSON / base64 节点列表。
///
/// 格式做法参考 subconverter（tindy2013/subconverter，GPL-3.0）和
/// Sub-Store（sub-store-org/Sub-Store，AGPL-3.0）：
/// 先按内容猜格式，再按格式解析，最后统一成 ProxyNode。
/// 只解析订阅里最常用的字段（名字、协议、地址、端口、账号、密码、
/// TLS、传输方式 ws/grpc、SNI、flow、skip-cert-verify），不做规则、分组——
/// 那些是以后（订阅分组）才做的事。
///
/// 安全：解析结果只进内存和本地 subscriptions.json，不上传；
/// 解析出 0 个节点算解析失败，不会悄悄给一个空代理。
///
/// 教训（2026-12-03）：Ling 的订阅 49 个节点只导进来 14 个，
/// 剩下的 35 个 AnyTLS 被悄悄丢掉了，界面上一点痕迹没有。
/// 原因有两个：解析器不认 anytls 协议；订阅整份是 Clash 流式写法
/// （`- { name: ..., type: ..., ... }` 一行一个），解析器只认块式。
/// 所以现在：新协议要接进来，流式写法要会解析，
/// 认出来但用不上的节点要记下来、显示出来，不能再悄悄丢。
enum SubscriptionParser {
    enum ParseError: Error { case empty, unknownFormat }

    struct ParseResult {
        var nodes: [ProxyNode]
        var skipped: [SkippedNode]
    }

    /// 支持的协议（链接写法）。不在里面的，解析时记为“暂不支持”，
    /// 不会悄悄丢掉——订阅详情里能看到它和原因。
    private static let supportedSchemes: Set<String> = [
        "vmess", "vless", "trojan", "ss", "socks5", "socks", "anytls",
    ]

    /// sing-box 1.14 能跑的传输（option/v2ray_transport.go 的枚举
    /// 本来是 http、ws、quic、grpc、httpupgrade 这 5 种）：
    /// tcp（默认，不写 transport）、ws、grpc、http（h2）、httpupgrade。
    /// **XHTTP（xhttp / splithttp）sing-box 1.14 根本没有**，kcp
    /// 也没有；**quic 有枚举、但内核编译时没开 with_quic**
    /// （本地验过，带 quic 传输的配置 check 直接失败）——
    /// 这几种节点建了配置也握不上手，只会显示超时，
    /// 不如在导入时就记为跳过、写明原因。
    /// ss / anytls / socks 不走传输层，network 恒为 tcp，不受影响。
    private static let supportedNetworks: Set<String> = [
        "tcp", "", "ws", "grpc", "http", "h2", "httpupgrade",
    ]

    /// 传输不在上面那个集合里时，返回跳过原因；能跑的返回 nil。
    private static func unsupportedNetworkReason(_ network: String) -> String? {
        let n = network.lowercased()
        if supportedNetworks.contains(n) { return nil }
        if n == "xhttp" || n == "splithttp" {
            return "传输 XHTTP 暂不支持（sing-box 1.14 没有这个传输）"
        }
        if n == "quic" {
            return "传输 QUIC 暂不支持（内核编译时没开 with_quic）"
        }
        return "传输 \(network) 暂不支持"
    }

    /// 订阅信息不是节点：有些机场把“剩余流量 / 距离下次重置 /
    /// 套餐到期 / 官网”也写成一条条“节点”，指向同一个服务器——
    /// 它们不是代理，测速会白占一次串行内核测速（重载 + 最长
    /// 10 秒 /delay），还会冒充可用节点、跑出互相矛盾的结果
    /// （2026-12-03 真机截图：kaixinwang 订阅最上面 4 条全指向
    /// yx6nb6o9f8.psqw93266.space:443，同一个服务器测出超时 /
    /// 678ms / 269ms 三个结果——测的不是节点，是运气）。
    /// 标签原文只来自那张截图，别过度泛化——只按前缀丢，
    /// 不猜别的写法。丢了的记进 skipped，订阅详情里能看到
    /// “订阅信息，不是节点”，不是悄悄丢。
    private static let infoLabelPrefixes = [
        "剩余流量", "距离下次重置", "套餐到期", "官网",
        "到期时间", "有效期", "流量剩余",
    ]

    private static func isSubscriptionInfo(label: String) -> Bool {
        infoLabelPrefixes.contains { label.hasPrefix($0) }
    }

    static func parse(_ data: Data) throws -> ParseResult {
        guard !data.isEmpty else { throw ParseError.empty }
        let text = String(data: data, encoding: .utf8) ?? ""
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ParseError.empty }

        // 1. sing-box JSON：以 { 开头，且有 outbounds。
        if trimmed.hasPrefix("{") {
            if let result = try? parseSingBox(data) { return dedupe(result) }
        }
        // 2. base64 节点列表：整段 base64 解开后里面是 vmess:// 之类的行。
        if let decoded = decodeBase64(trimmed),
           let decodedText = String(data: decoded, encoding: .utf8),
           decodedText.contains("://") {
            return dedupe(parseNodeList(decodedText))
        }
        // 3. Clash YAML：有 proxies: 段。
        if trimmed.contains("proxies:") {
            return dedupe(parseClashYAML(trimmed))
        }
        // 4. 明文节点列表：一行一个 vmess:// / vless:// / trojan:// / ss://。
        if trimmed.contains("://") {
            return dedupe(parseNodeList(trimmed))
        }
        throw ParseError.unknownFormat
    }

    // MARK: - 节点列表（一行一个链接）

    static func parseNodeList(_ text: String) -> ParseResult {
        var nodes: [ProxyNode] = []
        var skipped: [SkippedNode] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard line.contains("://") else { continue }
            let scheme = line.components(separatedBy: "://").first?.lowercased() ?? ""
            if let node = parseNodeLink(line) {
                // 订阅信息不是节点（见上面）：先丢，别占测速。
                if isSubscriptionInfo(label: node.label) {
                    skipped.append(SkippedNode(label: node.label, reason: "订阅信息，不是节点"))
                } else if let reason = unsupportedNetworkReason(node.network) {
                    // 传输跑不了的（比如 XHTTP），别放进节点列表——
                    // 放进去也只会测速超时，不如在导入时就写明原因。
                    skipped.append(SkippedNode(label: node.label, reason: reason))
                } else {
                    nodes.append(node)
                }
            } else if supportedSchemes.contains(scheme) {
                // 名字在链接里（vmess 是 base64），直接显示链接会漏凭证，
                // 只写协议名 + 原因。
                skipped.append(SkippedNode(label: "\(scheme) 链接",
                                           reason: "链接缺字段，解析失败"))
            } else {
                skipped.append(SkippedNode(label: "\(scheme) 链接",
                                           reason: "暂不支持 \(scheme) 协议"))
            }
        }
        return ParseResult(nodes: nodes, skipped: skipped)
    }

    /// 解析一条节点链接。支持 vmess / vless / trojan / ss / socks5 / anytls。
    static func parseNodeLink(_ link: String) -> ProxyNode? {
        if link.hasPrefix("vmess://") { return parseVMess(link) }
        if link.hasPrefix("vless://") { return parseVLESS(link) }
        if link.hasPrefix("trojan://") { return parseTrojan(link) }
        if link.hasPrefix("ss://") { return parseShadowsocks(link) }
        if link.hasPrefix("anytls://") { return parseAnyTLS(link) }
        if link.hasPrefix("socks5://") || link.hasPrefix("socks://") {
            return parseSOCKS(link)
        }
        return nil
    }

    private static func parseVMess(_ link: String) -> ProxyNode? {
        let payload = String(link.dropFirst("vmess://".count))
        guard let data = decodeBase64(payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let host = json["add"] as? String,
              let port = intValue(json["port"]) else { return nil }
        var node = baseNode(label: json["ps"] as? String ?? host, host: host, port: port)
        node.proto = "vmess"
        node.kind = .local
        node.needsCore = true
        node.uuid = json["id"] as? String
        node.tls = (json["tls"] as? String) == "tls"
        node.network = (json["net"] as? String ?? "tcp").lowercased()
        node.wsPath = json["path"] as? String
        node.wsHost = json["host"] as? String
        node.sni = json["sni"] as? String
        if let alpn = json["alpn"] as? String, !alpn.isEmpty {
            node.alpn = alpn.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        node.cipher = json["scy"] as? String ?? json["security"] as? String
        node.alterId = intValue(json["aid"]) ?? 0
        return node
    }

    private static func parseVLESS(_ link: String) -> ProxyNode? {
        guard let c = URLComponents(string: link),
              let uuid = c.user, let host = c.host, let port = c.port else { return nil }
        var node = baseNode(label: c.fragment?.removingPercentEncoding ?? host, host: host, port: port)
        node.proto = "vless"
        node.kind = .local
        node.needsCore = true
        node.uuid = uuid
        let query = queryDict(c.queryItems)
        // security=reality 也是 TLS（Reality 是 TLS 之上的握手），
        // 没它 tlsObject 不会生成 TLS 对象，Reality 起不来。
        node.tls = query["security"] == "tls" || query["security"] == "reality"
        node.network = (query["type"] ?? "tcp").lowercased()
        // grpc 的服务名在 serviceName 参数里，不在 path 里；
        // 没它 service_name 就是空串，握手起不来。
        if node.network == "grpc" {
            node.wsPath = (query["serviceName"] ?? query["path"])?.removingPercentEncoding
        } else {
            node.wsPath = query["path"]?.removingPercentEncoding
        }
        node.wsHost = query["host"]?.removingPercentEncoding
        node.sni = query["sni"]?.removingPercentEncoding
        if let alpn = query["alpn"], !alpn.isEmpty {
            node.alpn = alpn.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        node.flow = query["flow"]
        node.skipCertVerify = isTruthy(query["insecure"]) || isTruthy(query["allowInsecure"])
        // Reality：pbk 公钥、sid 短 ID、fp 指纹。
        // spx（SpiderX）是 Xray 的东西，sing-box 没有，不管它。
        node.realityPublicKey = query["pbk"]?.removingPercentEncoding
        node.realityShortID = query["sid"]?.removingPercentEncoding
        node.utlsFingerprint = query["fp"]?.removingPercentEncoding
        return node
    }

    private static func parseTrojan(_ link: String) -> ProxyNode? {
        guard let c = URLComponents(string: link),
              let password = c.user, let host = c.host, let port = c.port else { return nil }
        var node = baseNode(label: c.fragment?.removingPercentEncoding ?? host, host: host, port: port)
        node.proto = "trojan"
        node.kind = .local
        node.needsCore = true
        node.password = password.removingPercentEncoding
        node.tls = true
        let query = queryDict(c.queryItems)
        node.network = (query["type"] ?? "tcp").lowercased()
        // grpc 的服务名在 serviceName 参数里，不在 path 里。
        if node.network == "grpc" {
            node.wsPath = (query["serviceName"] ?? query["path"])?.removingPercentEncoding
        } else {
            node.wsPath = query["path"]?.removingPercentEncoding
        }
        node.wsHost = query["host"]?.removingPercentEncoding
        node.sni = query["sni"]?.removingPercentEncoding
        if let alpn = query["alpn"], !alpn.isEmpty {
            node.alpn = alpn.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        node.skipCertVerify = isTruthy(query["insecure"]) || isTruthy(query["allowInsecure"])
        return node
    }

    /// AnyTLS 链接（de-facto 格式，见 subconverter / LxBox）：
    /// `anytls://password@host:port/?sni=...&insecure=1&fp=chrome&alpn=h2#name`，
    /// 端口默认 443。密码里可能有 `/`、`@`，URLComponents 会切错，
    /// 所以这里手写解析：按最后一个 `@` 切密码和地址。
    private static func parseAnyTLS(_ link: String) -> ProxyNode? {
        var rest = String(link.dropFirst("anytls://".count))
        let label = rest.components(separatedBy: "#").dropFirst().first?.removingPercentEncoding
        rest = rest.components(separatedBy: "#").first ?? ""
        let queryString = rest.components(separatedBy: "?").dropFirst().joined(separator: "?")
        rest = rest.components(separatedBy: "?").first ?? ""
        guard let at = rest.lastIndex(of: "@") else { return nil }
        let password = String(rest[..<at]).removingPercentEncoding ?? String(rest[..<at])
        let hostPort = String(rest[rest.index(after: at)...])
        let (host, port) = splitHostPort(hostPort) ?? (hostPort, 443)
        guard !host.isEmpty else { return nil }
        var node = baseNode(label: label ?? host, host: host, port: port)
        node.proto = "anytls"
        node.kind = .local
        node.needsCore = true
        node.password = password
        node.tls = true
        let query = queryDict(URLComponents(string: "http://x/?" + queryString)?.queryItems)
        node.sni = query["sni"]?.removingPercentEncoding ?? query["peer"]?.removingPercentEncoding
        node.skipCertVerify = isTruthy(query["insecure"]) || isTruthy(query["allowInsecure"])
        if let alpn = query["alpn"], !alpn.isEmpty {
            node.alpn = alpn.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        return node
    }

    /// 链接 ?a=1&b=2 转成字典（值先不解码，调用方按需解）。
    private static func queryDict(_ items: [URLQueryItem]?) -> [String: String] {
        var dict: [String: String] = [:]
        for item in items ?? [] {
            if let value = item.value { dict[item.name] = value }
        }
        return dict
    }

    /// "1" / "true" / "yes" 算真，其他算假。
    private static func isTruthy(_ value: String?) -> Bool {
        guard let v = value?.lowercased() else { return false }
        return v == "1" || v == "true" || v == "yes"
    }

    private static func parseShadowsocks(_ link: String) -> ProxyNode? {
        let rest = String(link.dropFirst("ss://".count))
        let name = rest.components(separatedBy: "#").dropFirst().first?.removingPercentEncoding
        let main = rest.components(separatedBy: "#").first ?? ""
        // 两种写法：ss://BASE64(method:password@host:port) 或
        // ss://BASE64(method:password)@host:port
        var method = "", password = "", host = "", port = 0
        if let at = main.firstIndex(of: "@") {
            let b64 = String(main[..<at])
            let hostPort = String(main[main.index(after: at)...])
            guard let decoded = decodeBase64(b64)
                    .flatMap({ String(data: $0, encoding: .utf8) }),
                  let colon = decoded.firstIndex(of: ":") else { return nil }
            method = String(decoded[..<colon])
            password = String(decoded[decoded.index(after: colon)...])
            guard let (h, p) = splitHostPort(hostPort) else { return nil }
            host = h; port = p
        } else {
            guard let decoded = decodeBase64(main)
                    .flatMap({ String(data: $0, encoding: .utf8) }),
                  let at = decoded.lastIndex(of: "@"),
                  let colon = decoded[..<at].firstIndex(of: ":"),
                  let (h, p) = splitHostPort(String(decoded[decoded.index(after: at)...])) else { return nil }
            method = String(decoded[..<colon])
            password = String(decoded[decoded.index(after: colon)..<at])
            host = h; port = p
        }
        var node = baseNode(label: name ?? host, host: host, port: port)
        node.proto = "ss"
        node.kind = .local
        node.needsCore = true
        node.username = method
        node.cipher = method
        node.password = password
        return node
    }

    private static func parseSOCKS(_ link: String) -> ProxyNode? {
        guard let c = URLComponents(string: link),
              let host = c.host, let port = c.port else { return nil }
        var node = baseNode(label: c.fragment?.removingPercentEncoding ?? host, host: host, port: port)
        node.proto = "socks5"
        node.kind = .socks5
        node.needsCore = false
        node.username = c.user?.removingPercentEncoding
        node.password = c.password?.removingPercentEncoding
        return node
    }

    // MARK: - Clash YAML（块式 + 流式，子集：只解析 proxies: 段的常用字段）

    static func parseClashYAML(_ text: String) -> ParseResult {
        var nodes: [ProxyNode] = []
        var skipped: [SkippedNode] = []
        var inProxies = false
        var current: [String: String] = [:]
        func flush() {
            guard let name = current["name"],
                  let type = current["type"],
                  let host = current["server"],
                  let portStr = current["port"],
                  let port = Int(portStr) else {
                if current["name"] != nil || current["type"] != nil {
                    skipped.append(SkippedNode(label: current["name"] ?? "未知节点",
                                               reason: "缺少 server / port，解析失败"))
                }
                return
            }
            // 订阅信息不是节点（见上面）：先丢，别占测速。
            if isSubscriptionInfo(label: name) {
                skipped.append(SkippedNode(label: name, reason: "订阅信息，不是节点"))
                return
            }
            var node = baseNode(label: name, host: host, port: port)
            node.proto = type
            // 传输细节（v0.3 内核用）：network 是平铺键，ws-opts /
            // h2-opts 里的 path / Host 在这份子集解析里也是平铺键，
            // ws、h2、http、httpupgrade 都认；grpc 的服务名在
            // grpc-opts 的 grpc-service-name 里，也落成平铺键。
            node.network = (current["network"] ?? "tcp").lowercased()
            if node.network == "ws" || node.network == "h2"
                || node.network == "http" || node.network == "httpupgrade" {
                node.wsPath = current["path"]
                node.wsHost = current["Host"] ?? current["host"]
            } else if node.network == "grpc" {
                node.wsPath = current["grpc-service-name"]
            }
            // 传输跑不了的（比如 XHTTP）直接记为跳过、写明原因，
            // 别放进节点列表——放进去也只会测速超时。
            if let reason = unsupportedNetworkReason(node.network) {
                skipped.append(SkippedNode(label: name, reason: reason))
                return
            }
            node.sni = current["sni"] ?? current["servername"]
            node.flow = current["flow"]
            node.cipher = current["cipher"]
            node.alterId = Int(current["alterId"] ?? "") ?? 0
            // 订阅里写的 skip-cert-verify：节点要求跳过证书校验，
            // 不按它写 TLS 握手就失败（证书和 SNI 对不上）。
            node.skipCertVerify = current["skip-cert-verify"] == "true"
            if let alpn = current["alpn"], !alpn.isEmpty {
                node.alpn = alpn.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            }
            switch type {
            case "http":
                node.kind = .http; node.needsCore = false
                node.username = current["username"]; node.password = current["password"]
            case "socks5":
                node.kind = .socks5; node.needsCore = false
                node.username = current["username"]; node.password = current["password"]
            case "vmess":
                node.kind = .local; node.needsCore = true
                node.uuid = current["uuid"]
                node.tls = current["tls"] == "true"
            case "vless":
                node.kind = .local; node.needsCore = true
                node.uuid = current["uuid"]
                node.tls = current["tls"] == "true"
                // Reality：块式里 reality-opts: 的子键落成平铺的
                // current["public-key"] / current["short-id"]；
                // 流式里 parseFlowMap 已经把嵌套的抠出来了。
                // client-fingerprint 两种写法都是平铺键。
                // 没这几个字段就是普通 TLS，不影响。
                // 面板有的写 snake_case（public_key / short_id /
                // client_fingerprint），kebab-case 优先，snake_case 兜底——
                // 只认 kebab-case 时，那种订阅的 Reality 参数全丢，
                // 节点会被当成普通 TLS 去握 Reality 服务器，直接超时
                // （2026-12-03 诊断：和版本号关的症状一模一样）。
                node.realityPublicKey = current["public-key"] ?? current["public_key"]
                node.realityShortID = current["short-id"] ?? current["short_id"]
                node.utlsFingerprint = current["client-fingerprint"] ?? current["client_fingerprint"]
            case "trojan":
                node.kind = .local; node.needsCore = true
                node.password = current["password"]
                node.tls = true
            case "ss":
                node.kind = .local; node.needsCore = true
                node.username = current["cipher"]; node.password = current["password"]
            case "anytls":
                // AnyTLS：TLS 代理协议（anytls/anytls-go），
                // sing-box 1.11+ 原生出站，不用额外编译参数。
                node.kind = .local; node.needsCore = true
                node.password = current["password"]
                node.tls = true
            default:
                skipped.append(SkippedNode(label: name, reason: "暂不支持 \(type) 协议"))
                return
            }
            nodes.append(node)
        }
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("proxies:") { inProxies = true; continue }
            // 顶层键（不缩进）结束 proxies 段。
            if inProxies && !rawLine.hasPrefix(" ") && !rawLine.hasPrefix("\t") && line.contains(":") && !line.hasPrefix("-") {
                flush(); inProxies = false; current = [:]; continue
            }
            guard inProxies else { continue }
            if line.hasPrefix("- ") {
                flush()
                current = [:]
                let rest = String(line.dropFirst(2))
                // 流式写法：`- { name: 'A', type: anytls, ... }` 一行一个节点。
                // 很多机场订阅整份都是这种写法，之前只认块式，一行都解析不出来。
                if rest.hasPrefix("{") {
                    current = parseFlowMap(rest)
                    flush()
                    current = [:]
                } else if let kv = splitKeyValue(rest) {
                    current[kv.0] = kv.1
                }
            } else if let kv = splitKeyValue(line) {
                current[kv.0] = kv.1
            }
        }
        flush()
        return ParseResult(nodes: nodes, skipped: skipped)
    }

    /// 流式映射：`{ name: 'A', type: anytls, server: x, port: 1, ... }`。
    /// 按顶层逗号切（引号里、大括号里的逗号不切），再按第一个冒号切 key: value。
    /// 嵌套对象（比如 ws-opts: {path: /x}）只把 path / Host 抠出来。
    private static func parseFlowMap(_ text: String) -> [String: String] {
        var body = text.trimmingCharacters(in: .whitespaces)
        if body.hasPrefix("{") { body.removeFirst() }
        if body.hasSuffix("}") { body.removeLast() }
        var parts: [String] = []
        var current = ""
        var depth = 0
        var quote: Character? = nil
        for ch in body {
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
            } else if ch == "'" || ch == "\"" {
                quote = ch
                current.append(ch)
            } else if ch == "{" || ch == "[" {
                depth += 1
                current.append(ch)
            } else if ch == "}" || ch == "]" {
                depth -= 1
                current.append(ch)
            } else if ch == "," && depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(current) }
        var map: [String: String] = [:]
        for part in parts {
            guard let colon = part.firstIndex(of: ":") else { continue }
            let key = String(part[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(part[part.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               (value.hasPrefix("'") && value.hasSuffix("'")) || (value.hasPrefix("\"") && value.hasSuffix("\"")) {
                value = String(value.dropFirst().dropLast())
            }
            if value.hasPrefix("{") {
                let inner = parseFlowMap(value)
                if let p = inner["path"] { map["path"] = p }
                if let h = inner["Host"] ?? inner["host"] { map["Host"] = h }
                // reality-opts: {public-key: '...', short-id: '...'}——
                // 嵌套的只抠这两个出来，拼到顶层（和块式写法落到
                // current["public-key"] / current["short-id"] 一个样子）。
                // snake_case 也认（见上面 vless 那段的注释）。
                if let pk = inner["public-key"] ?? inner["public_key"] { map["public-key"] = pk }
                if let sid = inner["short-id"] ?? inner["short_id"] { map["short-id"] = sid }
                continue
            }
            if value.hasPrefix("[") { continue }
            if !key.isEmpty { map[key] = value }
        }
        return map
    }

    // MARK: - sing-box JSON（outbounds）

    static func parseSingBox(_ data: Data) throws -> ParseResult {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let outbounds = json["outbounds"] as? [[String: Any]] else {
            throw ParseError.unknownFormat
        }
        var nodes: [ProxyNode] = []
        var skipped: [SkippedNode] = []
        for out in outbounds {
            guard let type = out["type"] as? String,
                  let host = out["server"] as? String,
                  let port = intValue(out["server_port"]) else { continue }
            let label = out["tag"] as? String ?? host
            var node = baseNode(label: label, host: host, port: port)
            node.proto = type
            // 传输细节（v0.3 内核用）：transport / tls / flow / security。
            if let transport = out["transport"] as? [String: Any] {
                node.network = (transport["type"] as? String ?? "tcp").lowercased()
                // grpc 的服务名在 service_name 里，不在 path 里。
                node.wsPath = transport["service_name"] as? String
                    ?? transport["path"] as? String
                if let headers = transport["headers"] as? [String: Any] {
                    node.wsHost = headers["Host"] as? String
                }
                if let host = transport["host"] as? String {
                    node.wsHost = host
                } else if let hosts = transport["host"] as? [String] {
                    node.wsHost = hosts.first
                }
            }
            // 传输跑不了的（比如 XHTTP）直接记为跳过、写明原因。
            if let reason = unsupportedNetworkReason(node.network) {
                skipped.append(SkippedNode(label: label, reason: reason))
                continue
            }
            // 订阅信息不是节点（见上面）：先丢，别占测速。
            if isSubscriptionInfo(label: label) {
                skipped.append(SkippedNode(label: label, reason: "订阅信息，不是节点"))
                continue
            }
            if let tls = out["tls"] as? [String: Any] {
                node.sni = tls["server_name"] as? String
                node.alpn = tls["alpn"] as? [String]
                node.skipCertVerify = tls["insecure"] as? Bool ?? false
                // Reality：tls.reality（enabled / public_key / short_id）
                // + tls.utls（fingerprint）。没开就不算 Reality。
                if let reality = tls["reality"] as? [String: Any],
                   reality["enabled"] as? Bool == true {
                    node.realityPublicKey = reality["public_key"] as? String
                    node.realityShortID = reality["short_id"] as? String
                }
                if let utls = tls["utls"] as? [String: Any] {
                    node.utlsFingerprint = utls["fingerprint"] as? String
                }
            }
            node.flow = out["flow"] as? String
            node.cipher = out["security"] as? String
            node.alterId = intValue(out["alter_id"]) ?? 0
            switch type {
            case "http":
                node.kind = .http; node.needsCore = false
                node.username = out["username"] as? String
                node.password = out["password"] as? String
            case "socks":
                node.kind = .socks5; node.needsCore = false
                node.username = out["username"] as? String
                node.password = out["password"] as? String
            case "vmess":
                node.kind = .local; node.needsCore = true
                node.uuid = out["uuid"] as? String
                node.tls = (out["tls"] as? [String: Any])?["enabled"] as? Bool ?? false
            case "vless":
                node.kind = .local; node.needsCore = true
                node.uuid = out["uuid"] as? String
                node.tls = (out["tls"] as? [String: Any])?["enabled"] as? Bool ?? false
            case "trojan":
                node.kind = .local; node.needsCore = true
                node.password = out["password"] as? String
                node.tls = true
            case "shadowsocks":
                node.kind = .local; node.needsCore = true
                node.username = out["method"] as? String
                node.cipher = out["method"] as? String
                node.password = out["password"] as? String
            case "anytls":
                node.kind = .local; node.needsCore = true
                node.password = out["password"] as? String
                node.tls = true
            default:
                skipped.append(SkippedNode(label: label, reason: "暂不支持 \(type) 协议"))
                continue
            }
            nodes.append(node)
        }
        return ParseResult(nodes: nodes, skipped: skipped)
    }

    // MARK: - 小工具

    private static func baseNode(label: String, host: String, port: Int) -> ProxyNode {
        ProxyNode(id: UUID(), label: label, kind: .none, host: host, port: port,
                  country: AIRegionPolicy.inferCountry(from: label, host: host),
                  credentialRef: nil, needsCore: false, latencyMs: nil)
    }

    private static func dedupe(_ result: ParseResult) -> ParseResult {
        var seen = Set<String>()
        let nodes = result.nodes.filter { node in
            let key = "\(node.proto)|\(node.host)|\(node.port)|\(node.label)"
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
        return ParseResult(nodes: nodes, skipped: result.skipped)
    }

    /// 兼容常见机场使用的 Base64 / Base64URL、无 padding 编码。
    /// 不做宽松字符猜测以外的内容修复；解码失败仍交给格式识别报错。
    private static func decodeBase64(_ value: String) -> Data? {
        var normalized = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .filter { !$0.isWhitespace }
        let remainder = normalized.count % 4
        if remainder != 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: normalized, options: .ignoreUnknownCharacters)
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let s = value as? String { return Int(s) }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func splitKeyValue(_ line: String) -> (String, String)? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
        var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        // 去掉引号和行内注释。
        if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        if let range = value.range(of: " #") { value = String(value[..<range.lowerBound]) }
        guard !key.isEmpty else { return nil }
        return (key, value)
    }

    private static func splitHostPort(_ s: String) -> (String, Int)? {
        var host = s
        if host.hasPrefix("[") {
            // IPv6：[::1]:443
            guard let close = host.firstIndex(of: "]") else { return nil }
            let ip = String(host[host.index(after: host.startIndex)..<close])
            let rest = String(host[host.index(after: close)...])
            guard rest.hasPrefix(":"), let port = Int(rest.dropFirst()) else { return nil }
            return (ip, port)
        }
        guard let colon = host.lastIndex(of: ":"),
              let port = Int(host[host.index(after: colon)...]) else { return nil }
        host = String(host[..<colon])
        return (host, port)
    }
}
