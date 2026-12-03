import Foundation

/// 给 libbox 生成 sing-box 配置 JSON（一个空间一个配置）。
///
/// 结构：mixed 入站（127.0.0.1:本地端口，浏览器的代理就指到这里）
/// + 一个出站（订阅节点）+ direct 出站 + DNS。
///
/// DNS 走代理：浏览器的域名解析由内核做，不走本机 DNS；
/// 出站服务器自己的域名用本地 DNS（手机系统解析器，type: local）解析——
/// 不然“解析代理域名”本身要先过代理，死循环。
/// 做法是 `route.default_domain_resolver`（sing-box 1.12+ 的新做法，
/// 老的 dns rules 里 `outbound: any` 在 1.12 已废弃）。
///
/// 注意（2026-12-03 血的教训）：sing-box 1.14 删了老格式的 DNS
/// 服务器写法。`{"address": "https://1.1.1.1/dns-query"}` 这种
/// 不带 `type` 的写法，在 1.14 里直接报
/// "legacy DNS server formats are removed"，整个配置起不来——
/// 内核起不来，健康检查失败，浏览器离线，测速全部超时。
/// 所以这里必须用新格式：`{"type": "https", "server": "1.1.1.1"}`、
/// `{"type": "udp", "server": "223.5.5.5"}`。
/// 新配置每次改完，都要在本地验两遍再发版（见 docs/CORE.md）：
/// `sing-box check` 只能验格式，验不出启动时才报的错——
/// 2026-12-03 那个 "detour to an empty direct outbound" 就是
/// check 全过、run 一起就死的例子。所以还要跑一次
/// `sing-box run`（起起来、curl 穿一次代理、确认不退出）。
enum SingBoxConfig {
    enum ConfigError: Error, LocalizedError {
        case unsupportedProtocol(String)
        case missingField(String)
        case invalidConfig(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedProtocol(let what): return "暂不支持 \(what)"
            case .missingField(let what): return "缺少字段：\(what)"
            case .invalidConfig(let what): return "配置有问题：\(what)"
            }
        }
    }

    /// 追踪 / 广告域名黑名单：内核在路由层直接拒掉（action: reject），
    /// 请求根本不出手机。清单来源是 EasyList / EasyPrivacy、
    /// AdGuard Filters、hagezi DNS 黑名单里最常见的那几十个
    /// （完整清单太大，手机上只放最常见的；以后订阅更新时再扩）。
    /// 被拒的只是追踪器，网页本身照常打开——和 uBlock 干的是一回事。
    static let blockedSuffixes: [String] = [
        "doubleclick.net", "googlesyndication.com", "google-analytics.com",
        "googletagmanager.com", "googleadservices.com", "adservice.google.com",
        "facebook.net", "connect.facebook.net", "analytics.twitter.com",
        "ads.yahoo.com", "adsystem.com", "amazon-adsystem.com",
        "scorecardresearch.com", "hotjar.com", "mixpanel.com", "segment.io",
        "amplitude.com", "branch.io", "appsflyer.com", "adjust.com",
        "criteo.com", "taboola.com", "outbrain.com", "matomo.org",
        "plausible.io", "umami.is", "clarity.ms", "fullstory.com",
        "logrocket.com", "bugsnag.com", "sentry.io", "newrelic.com",
        "datadoghq.com", "telemetry.mozilla.org",
    ]

    /// Meta 登录 / 聊天要用的域名（v0.3.13 加的，见下面 dns.rules）：
    /// 登录不是 muse.ai 一个站的事——点“继续”之后，登录页在
    /// auth.muse.ai（muse.ai 的子域名，已覆盖），但聊天要连
    /// metaaivm.com（wss://hatch.metaaivm.com/v1/noise 和每个 VM 的
    /// wss://<vm_id>.metaaivm.com），账号验证可能用到 facebook.com /
    /// meta.com（accountscenter.meta.com）/ fbcdn.net / instagram.com。
    /// 这些全是 Meta 所有、全在 AS32934（Google DoH 实测 2026-12-03）。
    /// v0.3.12 把 final 改成本地 DNS 后，它们走系统 DNS——国内运营商
    /// 对 facebook.com / instagram.com / meta.com 的答案是污染的
    /// （graph.facebook.com 本地解析返回假的 198.18.211.230），
    /// 登录/聊天就会“无法连接”，而且换节点也没用（所有节点共用
    /// 同一份配置、同一条本地 DNS 规则）——正好是 Ling 说的
    /// “不分代理节点都无法连接”。所以它们和 AI 首页域名一样，
    /// 强制走代理里的 DoH（proxy-dns）。注意和上面黑名单的区别：
    /// 黑名单拒的是 facebook.net / connect.facebook.net（追踪 SDK），
    /// 这里放的是 facebook.com / fbcdn.net（登录和静态资源），不冲突。
    static let metaAuthSuffixes: [String] = [
        "metaaivm.com", "facebook.com", "meta.com", "fbcdn.net", "instagram.com",
    ]

    /// 测速服务上 Clash API 的监听端口（只给测速配置用，
    /// 127.0.0.1 本地回环，不设密码——只有本 App 能连到）。
    /// 测速不再用 URLSession 穿 mixed 入站去测，改走内核自己的
    /// urltest：`GET /proxies/proxy/delay?url=...&timeout=10000`。
    /// 这是 SFI 的做法——内核测 HEAD，和 Clash / mihomo 默认的
    /// url-test 是一套算法。
    /// 【实话】这个数字**算代理握手**：sing-box 的 urltest 在 Dial
    /// （TCP 连节点 + VLESS/VMess/AnyTLS 完整握手）之前就开始计时，
    /// 只有 NeedHandshakeForWrite 为真才重置，而我们的协议里只有
    /// Trojan 满足那个条件。所以测到的是：TCP + 完整代理握手 +
    /// 到检测站点的 TLS 握手 + HEAD 一个来回，约 3–4 个 RTT。
    /// 小火箭接近 TCP 级别（约 1 个 RTT），所以这个数字会是
    /// 小火箭的约 2–4 倍。
    /// v0.3.9 改了口径（见 CoreManager.testNode）：/delay 只判断
    /// 节点能不能用，不计入显示的数字——显示的是 TCP 直连延迟，
    /// 和小火箭同一个口径。以前拿 /delay 当显示的数字，慢节点
    /// （小火箭里 1000–2000ms 的那些）光这条链路就要 6–8 秒，
    /// 5 秒的超时直接判超时，真机上大批节点超时就是这么来的；
    /// 现在超时放宽到 10 秒，只做能不能用的判断。
    /// 以前注释里写“不算代理握手”是错的（2026-12-03 纠正）。
    /// 测速地址必须是 https://：Clash API 会把 http:// 地址换成
    /// 默认的 https://www.gstatic.com/generate_204（proxies.go），
    /// 改成 http:// 等于白改，还会偷偷测 Google 的地址——
    /// 我们不测 Google 服务。两次 /delay 也不会变暖：每次调用都
    /// 重新 Dial（没开 multiplex 就没有 warm-up、没有连接复用），
    /// 测两遍只是两遍冷启动。mihomo 的 unified-delay 是在一次
    /// urlTest 里同连接发两次，我们调两次 API 做不到这一点。
    static let clashAPIPort = 18101

    /// 节点 + 本地端口 → sing-box 配置 JSON 文本。
    /// v0.3.12 改了 DNS 策略（见下面 dns 块的注释）：
    /// final 两边都是本地 DNS；AI 首页域名（muse.ai 这些）单独有
    /// 一条 rules，强制走代理里的 DoH（proxy-dns），不走系统 DNS——
    /// 国内运营商 DNS 对这些域名会返回污染 IP，解析出来也连不上，
    /// 校验“AI 首页可达”报 -1004 就是它。
    /// 以前浏览器 final 走 proxy-dns（DoH 过代理，不泄露），但有的
    /// 节点到 1.1.1.1 很慢甚至不通，DoH 一死浏览器一个域名都解析不了，
    /// 整页空白——这是“从来没看到过 Muse 官网”的另一半原因。
    /// 2026-12-03 的教训：测速用 proxy-dns 时，小火箭很快的节点
    /// 到我们这儿全是超时或 500ms+——DoH 到 1.1.1.1 要过节点本身，
    /// 有的节点到 1.1.1.1 很慢甚至不通，解析一次就拖垮整个测速；
    /// 而小火箭是本地解析 + 轻量请求，所以显得快。测速和浏览
    /// 是两回事，DNS 策略得分开。
    /// 本地 DNS 用的是 `type: local`——手机自己的系统解析器
    /// （和 Shadowrocket、Clash 一样），不是写死的 223.5.5.5：
    /// 写死的公共 DNS 在有的网络上很慢，节点域名和测速地址
    /// 每次都要重新解析，慢一次就拖垮整个测速。系统解析器是
    /// 手机配好的 DNS，又快又稳。出站服务器自己的域名本来就
    /// 必须用本地 DNS 解析（没连上代理之前，解析它不能过代理），
    /// 所以这个改动浏览和测速都受益。
    static func build(node: ProxyNode, localPort: Int, forSpeedTest: Bool = false) throws -> String {
        let outbound = try outboundObject(for: node)
        var config: [String: Any] = [
            "log": ["level": "warn"],
            "dns": [
                "servers": [
                    // 新格式（1.12+）：必须带 type。老格式 address 在 1.14 已删，
                    // 写错了整个配置起不来——2026-12-03 的测速全部超时就是它。
                    ["tag": "proxy-dns", "type": "udp", "server": "1.1.1.1", "detour": "proxy"],
                    // type: local = 手机自己的系统解析器（sing-box 内置，
                    // Darwin 上走系统 DNS 配置）。千万别写
                    // "detour": "direct"——direct 出站是空的
                    // （{"type": "direct"}，没任何字段），sing-box 1.14
                    // 在启动 DNS 时会报 "detour to an empty direct outbound
                    // makes no sense"，整个服务起不来（2026-12-03 查出来的，
                    // v0.3.4）。不写 detour，本地 DNS 就走默认直连，
                    // 本来就是我们要的。proxy-dns 的 detour 指向 proxy
                    // （有真实节点的出站）没问题，留着。
                    ["tag": "local-dns", "type": "local"],
                ],
                // AI 首页域名强制走代理里的 DoH（proxy-dns），不走系统 DNS：
                // 国内运营商 DNS 对 Meta / OpenAI 这些域名会返回污染 IP，
                // 解析出来也连不上——校验“AI 首页可达”报 -1004 就是它
                // （v0.3.12 真机）。domain_suffix 连子域名一起覆盖。
                // 域名从 AIProvider.chatHosts 派生，加了新 AI 自动带上。
                // 第二条是 Meta 登录 / 聊天域名（metaaivm.com 这些，
                // v0.3.13）：登录页和同源 API 没缺口，但聊天用的
                // metaaivm.com 和账号验证用的 facebook.com / meta.com /
                // fbcdn.net 不在覆盖里，v0.3.12 之后它们走本地 DNS，
                // 在国内会被污染——登录/聊天就“无法连接”，换节点也没用。
                "rules": [
                    ["domain_suffix": AIProvider.allCases.flatMap(\.chatHosts),
                     "server": "proxy-dns"],
                    ["domain_suffix": metaAuthSuffixes,
                     "server": "proxy-dns"],
                ],
                // final 分两边（v0.3.14 改回，隐私优先）：
                // 浏览（forSpeedTest = false）→ proxy-dns：所有浏览域名
                // 都走代理里的 DoH，运营商看不到你访问了哪些域名。
                // v0.3.12 把 final 改成 local-dns 是为了“有的节点到不了
                // 1.1.1.1 会全黑屏”，但代价是 DNS 泄漏——真机上
                // leaks.psylo.app 直接显示 DNS 解析器是中国移动
                // （36.158.x.x），等于把访问记录交给了运营商，
                // 安全根本不过关（2026-12-03 Ling 反馈）。
                // 现在改回 proxy-dns：节点到不了 DoH，校验和健康检查
                // 会直接失败、空间显示离线（fail-closed，有明确报错），
                // 而不是悄悄泄漏。换个能到 DoH 的节点就能用，
                // 大部分日本/香港节点都行。
                // 测速（forSpeedTest = true）→ local-dns：测速只解析
                // 探测域名和节点服务器域名，不涉及浏览隐私，
                // 要的是快和稳（DoH 慢一次就拖垮整个测速）。
                // 上面两条 rules 还在：AI 首页和 Meta 登录域名
                // 永远走 proxy-dns（就算 final 以后又改了也一样）。
                "final": forSpeedTest ? "local-dns" : "proxy-dns",
                "strategy": "ipv4_only",
            ],
            "inbounds": [
                ["type": "mixed", "tag": "mixed-in",
                 "listen": "127.0.0.1", "listen_port": localPort],
            ],
            "outbounds": [
                outbound,
                ["type": "direct", "tag": "direct"],
            ],
            "route": [
                // 先拦追踪器，再走代理。
                "rules": [
                    ["domain_suffix": blockedSuffixes, "action": "reject"],
                ],
                "final": "proxy",
                "auto_detect_interface": true,
                // 出站服务器自己的域名用本地 DNS 解析（启动引导），
                // 浏览器和测速的域名解析走 final 的 local-dns，
                // 只有 AI 首页域名（dns.rules）走代理 DoH（v0.3.12）。
                "default_domain_resolver": "local-dns",
            ],
        ]
        // 两个服务各用各的缓存文件（v0.3.11 的教训）：
        // sing-box 的 cache-file 是 bbolt 数据库，默认都叫 cache.db，
        // 放在共用的 workingPath 下（<base>/Working/cache.db）；
        // 打开要拿文件锁，1 秒拿不到就报 timeout，最多重试 10 次。
        // 两个 CommandServer 共用一个 workingPath（Setup 是进程全局的，
        // 改不了），默认就抢同一个 cache.db——测速服务先起了锁，
        // 空间服务再起就 "initialize cache-file: timeout"，浏览器
        // 进不去（2026-12-03 真机，空间离线页上的原话）。
        // 而且 cache-file 是无条件建的：libbox 的 newInstance 总传
        // PlatformLogWriter，box.go 一看它非空就要建 cache-file，
        // 配置里不开也建——所以空间配置没写 experimental 也会建，
        // 关是关不掉的，只能各写各的文件。
        // 修法：空间和测速各写各的文件，锁就不抢了。
        // cache-file 只存 DNS 缓存 / Clash 分组展开这些，
        // 各存各的本来就更对；各用各的文件，测速的缓存也不会
        // 污染浏览的。
        var experimental: [String: Any] = [
            "cache_file": [
                "enabled": true,
                "path": forSpeedTest ? "cache-test.db" : "cache-space.db",
            ],
        ]
        // 测速配置才有的：Clash API（本机回环），测速走它。
        // 空间配置（浏览器用）不要——浏览器不需要这个接口，
        // 少开一个监听口，少一个面。
        if forSpeedTest {
            experimental["clash_api"] = [
                "external_controller": "127.0.0.1:\(clashAPIPort)",
            ]
        }
        config["experimental"] = experimental
        let data = try JSONSerialization.data(withJSONObject: config)
        guard let text = String(data: data, encoding: .utf8) else {
            throw ConfigError.invalidConfig("配置转 JSON 失败")
        }
        return text
    }

    // MARK: - 出站

    private static func outboundObject(for node: ProxyNode) throws -> [String: Any] {
        switch node.proto {
        case "vmess":
            guard let uuid = node.uuid, !uuid.isEmpty else {
                throw ConfigError.missingField("vmess uuid")
            }
            var o: [String: Any] = [
                "type": "vmess", "tag": "proxy",
                "server": node.host, "server_port": node.port,
                "uuid": uuid,
                "security": node.cipher ?? "auto",
                "alter_id": node.alterId,
            ]
            if let tls = tlsObject(for: node) { o["tls"] = tls }
            if let t = try transportObject(for: node) { o["transport"] = t }
            return o
        case "vless":
            guard let uuid = node.uuid, !uuid.isEmpty else {
                throw ConfigError.missingField("vless uuid")
            }
            var o: [String: Any] = [
                "type": "vless", "tag": "proxy",
                "server": node.host, "server_port": node.port,
                "uuid": uuid,
            ]
            if let flow = node.flow, !flow.isEmpty { o["flow"] = flow }
            if let tls = tlsObject(for: node) { o["tls"] = tls }
            if let t = try transportObject(for: node) { o["transport"] = t }
            return o
        case "trojan":
            guard let password = node.password, !password.isEmpty else {
                throw ConfigError.missingField("trojan password")
            }
            var o: [String: Any] = [
                "type": "trojan", "tag": "proxy",
                "server": node.host, "server_port": node.port,
                "password": password,
            ]
            // Trojan 一定是 TLS；没填 SNI 就用节点域名。
            var tls: [String: Any] = [
                "enabled": true,
                "server_name": node.sni ?? node.host,
            ]
            if let alpn = node.alpn, !alpn.isEmpty { tls["alpn"] = alpn }
            if node.skipCertVerify { tls["insecure"] = true }
            o["tls"] = tls
            if let t = try transportObject(for: node) { o["transport"] = t }
            return o
        case "anytls":
            // AnyTLS（anytls/anytls-go）：TLS 代理协议，防 TLS-in-TLS 指纹。
            // sing-box 1.11+ 原生出站，不用额外编译参数。
            // tls 是必填的；订阅里写了 skip-cert-verify 就要带上 insecure，
            // 不然证书和 SNI 对不上，握手直接失败。
            guard let password = node.password, !password.isEmpty else {
                throw ConfigError.missingField("anytls password")
            }
            var tls: [String: Any] = [
                "enabled": true,
                "server_name": node.sni ?? node.host,
            ]
            if let alpn = node.alpn, !alpn.isEmpty { tls["alpn"] = alpn }
            if node.skipCertVerify { tls["insecure"] = true }
            return [
                "type": "anytls", "tag": "proxy",
                "server": node.host, "server_port": node.port,
                "password": password,
                "tls": tls,
            ]
        case "ss", "shadowsocks":
            guard let password = node.password, !password.isEmpty else {
                throw ConfigError.missingField("ss password")
            }
            return [
                "type": "shadowsocks", "tag": "proxy",
                "server": node.host, "server_port": node.port,
                "method": node.cipher ?? node.username ?? "aes-128-gcm",
                "password": password,
            ]
        default:
            throw ConfigError.unsupportedProtocol(node.proto)
        }
    }

    /// TLS 对象：没开 TLS 就不带；开了就带 SNI（默认节点域名）+ ALPN。
    /// 订阅写了 skip-cert-verify / insecure 就带上 insecure：
    /// 服务器证书和 SNI 对不上时，不带这个握手直接失败。
    /// Reality（VLESS reality）：节点带公钥就是 Reality 节点，
    /// 必须带 utls（指纹，默认 chrome）+ reality（公钥 + 短 ID），
    /// 不然 Reality 服务器直接拒绝握手——2026-12-03 之前所有
    /// VLESS 全超时就是因为这里没写，内核按普通 TLS 去握手。
    /// Reality 强制要求 uTLS（sing-box 的 reality_client 没它直接
    /// 报错），好在我们的编译参数里本来就有 with_utls，不用加。
    /// 注意 sing-box 的 Reality 没有 support-x25519mlkem768 这个
    /// 字段（那是 mihomo / Xray 的东西）：如果节点的服务器强制
    /// 要求 ML-KEM，sing-box 可能会失败，届时再看。
    /// uTLS 指纹是封闭枚举（sing-box option/tls.go）：
    /// chrome_psk、chrome_psk_shuffle、chrome_padding_psk_shuffle、
    /// chrome_pq、chrome_pq_psk、chrome、firefox、edge、safari、360、
    /// qq、ios、android、random、randomized。订阅里写了枚举外的值
    /// （拼错、面板自定义），整个配置会被拒，reload 失败，界面只会
    /// 报“节点配置加载失败”。所以这里归一化：未知值一律回落 chrome。
    private static let utlsFingerprints: Set<String> = [
        "chrome_psk", "chrome_psk_shuffle", "chrome_padding_psk_shuffle",
        "chrome_pq", "chrome_pq_psk", "chrome", "firefox", "edge", "safari",
        "360", "qq", "ios", "android", "random", "randomized",
    ]

    private static func normalizedFingerprint(_ fp: String?) -> String {
        guard let fp, !fp.isEmpty, utlsFingerprints.contains(fp) else { return "chrome" }
        return fp
    }

    private static func tlsObject(for node: ProxyNode) -> [String: Any]? {
        guard node.tls else { return nil }
        var tls: [String: Any] = [
            "enabled": true,
            "server_name": node.sni ?? node.host,
        ]
        if let alpn = node.alpn, !alpn.isEmpty { tls["alpn"] = alpn }
        if node.skipCertVerify { tls["insecure"] = true }
        if node.isReality, let publicKey = node.realityPublicKey {
            tls["utls"] = [
                "enabled": true,
                "fingerprint": normalizedFingerprint(node.utlsFingerprint),
            ]
            tls["reality"] = [
                "enabled": true,
                "public_key": publicKey,
                "short_id": node.realityShortID ?? "",
            ]
        }
        return tls
    }

    /// 传输对象：tcp 不用写（默认）；ws / grpc / http（h2）/
    /// httpupgrade / quic 按订阅里的 path / host 写。
    /// sing-box 1.14 的传输枚举只有这 5 种（option/v2ray_transport.go）：
    /// http、ws、quic、grpc、httpupgrade——**没有 XHTTP**。
    /// 订阅里写了 xhttp / splithttp / kcp 的节点，解析器在导入时
    /// 就记为跳过（见 SubscriptionParser.supportedNetworks），
    /// 不会走到这里。但以前版本导入、已经存在 subscriptions.json
    /// 里的这种节点还会走到这里——这时**直接抛错**，不要悄悄
    /// 回 nil 走 TCP 兜底（那样只会测速超时，看不出原因）：
    /// 抛错后界面会显示“节点配置有问题：暂不支持 xhttp 传输”。
    private static func transportObject(for node: ProxyNode) throws -> [String: Any]? {
        // 订阅里的 network 大小写不一定规范（WS / XHTTP），先统一小写；
        // 解析器那边的 unsupportedNetworkReason 也是这么判的，两边一致。
        switch node.network.lowercased() {
        case "ws":
            var t: [String: Any] = ["type": "ws", "path": node.wsPath ?? "/"]
            if let host = node.wsHost, !host.isEmpty {
                t["headers"] = ["Host": host]
            }
            return t
        case "grpc":
            return ["type": "grpc", "service_name": node.wsPath ?? ""]
        case "http", "h2":
            // sing-box 的 http 传输就是 HTTP/2（V2RayHTTPOptions）：
            // Clash 的 network: h2、链接里的 type=h2 / type=http 都落到这。
            var t: [String: Any] = ["type": "http", "path": node.wsPath ?? "/"]
            if let host = node.wsHost, !host.isEmpty {
                t["host"] = [host]
            }
            return t
        case "httpupgrade":
            var t: [String: Any] = ["type": "httpupgrade", "path": node.wsPath ?? "/"]
            if let host = node.wsHost, !host.isEmpty {
                t["host"] = host
            }
            return t
        case "quic":
            // 注意：QUIC 传输要编译参数 with_quic，我们的 libbox
            // 编译时没开（tags 只有 with_utls,with_clash_api）——
            // 本地验过，带 quic 传输的配置 check 直接失败
            // （"QUIC is not included in this build"）。
            // 所以解析器在导入时就跳过 quic 节点；这里留着这个
            // case，是给以前版本已导入的 quic 节点一个明确的失败，
            // 而不是悄悄走 TCP 兜底再超时。
            return ["type": "quic"]
        case "tcp", "":
            return nil
        default:
            let network = node.network.lowercased()
            if network == "xhttp" || network == "splithttp" {
                throw ConfigError.unsupportedProtocol("xhttp 传输（sing-box 1.14 没有这个传输）")
            }
            throw ConfigError.unsupportedProtocol("\(network) 传输")
        }
    }
}
