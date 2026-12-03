import Foundation

/// 新建 / 编辑空间时，点“保存并进入”之前先校验环境——
/// 保证这个空间进去的时候，代理是通的、指纹和节点不打架、AI 首页能打开。
/// 校验不过就不进浏览器，界面上写清哪一步不过、为什么。
///
/// 做法参考 ldjx7 原来那套：加账号之前先检查会话（cookie → check_session），
/// 不通就不建——不能先建好再让用户自己发现上不了网。
/// 还有小火箭 / Stash 的做法：订阅导入后先测速，节点不通的直接标出来，
/// 而不是等用户打开网页才发现。
///
/// 三步（按顺序，前一步不过就不往下走）：
/// 1. 指纹一致性：指纹的时区和代理国家对不上，账号容易被关联，直接拦下。
/// 2. 节点连通：走一遍内核 + 完整链路（就是测速那条路），拿到延迟才算通。
/// 3. AI 首页可达：这个空间自己的 AI 首页，走这个节点能不能打开——
///    节点通了不代表 muse.ai / chatgpt.com 通了，分开查。
enum SpaceValidator {
    struct Check: Identifiable {
        var id: String { title }
        var title: String
        var state: State

        enum State {
            case ok(String?)      // 通过，可带一句说明（比如 "123 ms"）
            case failed(String)   // 没过，原因直接显示
        }

        var passed: Bool {
            if case .ok = state { return true }
            return false
        }
    }

    @MainActor
    static func validate(proxy: ProxyConfig, node: ProxyNode?,
                         homepageURL: String,
                         fingerprint: FingerprintProfile) async -> [Check] {
        var checks: [Check] = []

        // 1. AI 厂商地区合规 & 指纹一致性（硬拦截中国/香港/澳门/俄罗斯等不支持地区）。
        if let blocked = AIRegionPolicy.blockedReason(for: proxy.country) {
            checks.append(Check(title: "地区合规", state: .failed(blocked)))
            return checks
        }
        if !AIRegionPolicy.isSupportedFingerprint(
            timeZoneID: fingerprint.timeZoneID,
            locale: fingerprint.locale,
            language: fingerprint.language
        ) {
            checks.append(Check(title: "地区合规", state: .failed("指纹时区或语言落在 AI 不支持地区")))
            return checks
        }
        if fingerprint.isCoherent(with: proxy.country) {
            checks.append(Check(title: "指纹一致性", state: .ok(nil)))
        } else {
            checks.append(Check(title: "指纹一致性",
                                state: .failed("指纹时区和代理国家对不上")))
            return checks
        }

        // 空间必须绑定一个明确的代理节点；不允许无代理创建或跳过验证。
        guard let node, proxy.kind != .none else {
            checks.append(Check(title: "代理", state: .failed("必须选择代理节点")))
            return checks
        }

        // 2+3 必须作为一个整体串行（见 CoreManager.withTestService）：
        // 测速服务只有一个，testAll 和校验并发时会互相换配置，首页检查
        // 可能撞上正在重载的监听口或走了别的节点（v0.3.12）。
        // 注意：这里调的是 runTestNode（不加锁的本体），别调 testNode，
        // testNode 自己也会加锁，锁里再锁会死锁。
        let (connectResult, exitCountry, homepageFailure): ((ms: Int?, error: String?), String?, String?) =
            await CoreManager.shared.withTestService {
                // 2. 节点连通：协议节点走内核 + 完整链路（测速那条路）；
                //    直连节点只测 TCP 能不能连上。
                let connect: (ms: Int?, error: String?)
                if node.needsCore {
                    connect = await CoreManager.shared.runTestNode(node)
                } else {
                    let ms = await SpeedTester.tcpLatency(host: node.host, port: node.port)
                    connect = (ms, ms == nil ? "节点不通或请求超时" : nil)
                }
                guard connect.ms != nil else { return (connect, nil, nil) }
                var checkProxy = proxy
                if proxy.kind == .local { checkProxy.localPort = CoreManager.testPort }
                // 3. 真实出口 IP 地区核验：防止机场标错地区或实际出口落在 CN/HK/MO/RU 等受限地区。
                let exitLoc = await ProxyManager.verifyExitInfo(proxy: checkProxy).country
                if let exitLoc, !AIRegionPolicy.isSupported(countryCode: exitLoc) {
                    return (connect, exitLoc, nil)
                }
                // 4. AI 首页可达：走这个节点。
                let failure = await ProxyManager.healthCheckFailure(proxy: checkProxy,
                                                                    urlString: homepageURL)
                return (connect, exitLoc, failure)
            }
        guard let ms = connectResult.ms else {
            checks.append(Check(title: "节点连通",
                                state: .failed(connectResult.error ?? "节点不通")))
            return checks
        }
        checks.append(Check(title: "节点连通", state: .ok("\(ms) ms")))
        if let exitCountry {
            if let blocked = AIRegionPolicy.blockedReason(for: exitCountry) {
                checks.append(Check(title: "出口地区核验", state: .failed(blocked)))
                return checks
            }
            if !fingerprint.isCoherent(with: exitCountry) {
                checks.append(Check(title: "出口地区核验",
                                    state: .failed("实际出口地区为 \(exitCountry)，与指纹时区 \(fingerprint.timeZoneID) 不一致")))
                return checks
            }
            checks.append(Check(title: "出口地区核验", state: .ok(exitCountry)))
        }
        if let failure = homepageFailure {
            checks.append(Check(title: "AI 首页可达", state: .failed(failure)))
        } else {
            checks.append(Check(title: "AI 首页可达", state: .ok(nil)))
        }
        return checks
    }
}
