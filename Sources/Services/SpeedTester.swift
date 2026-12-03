import Foundation
import Network

/// 节点测速：测节点通不通、延迟多少。
///
/// 做法是抄 Clash / SFI / v2rayNG 那一套
/// （2026-12-03 四个项目对照过），v0.3.9 改了一版口径：
/// 1. 先 TCP 探活（v2rayNG）：3 秒直连节点服务器，
///    连不上就直接标死，不启动内核。
///    量出的 TCP 延迟就是显示的数字：和小火箭同一个口径
///    （约 1 个 RTT），跨 App 比快慢终于能直接比了。
/// 2. 活的节点走内核自己的 urltest（Clash API /delay）：
///    HEAD 请求穿节点出去——和 Clash / mihomo 默认的 url-test
///    是一套算法。这一步只判断节点能不能用，不计入数字：
///    【实话】它算代理握手（约 3–4 个 RTT），以前拿它当显示
///    的数字，慢节点直接超时——v0.3.8 真机上大批节点超时
///    就是这么来的（见 CoreManager.testNode 的注释）。
/// 3. 兜底才是 URLSession 穿 mixed 入站的 HTTP 探针
///    （httpLatency，下面那个）：Clash API 连不上时才用。
/// 测速只发轻量请求，不发浏览流量。
enum SpeedTester {
    /// HTTP 请求走代理配置，返回毫秒数；超时或不通返回 nil。
    /// 兜底探针：只有 Clash API 连不上时才用（见 CoreManager）。
    /// 用 Firefox 的连通性检测地址（detectportal.firefox.com/success.txt）：
    /// 只返回一行 "success"，轻量，不发浏览流量。
    /// 不用 Google 的 generate_204——我们的浏览器不连 Google 服务，
    /// 测速也不例外（ungoogled-chromium 的思路）。
    /// 注意用 http:// 而不是 https://：测速要测的是节点本身快不快，
    /// 不是到检测站点的 TLS 握手有多快；TLS 握手又要多走 1-2 个
    /// 来回，还会被检测站点的证书、DoH 解析拖慢——2026-12-03
    /// 小火箭很快的节点到我们这儿全是 500ms+，一半原因就是它。
    /// 浏览器本身还是全程 HTTPS，这里只是测速的探针。
    /// （plain HTTP 要过 ATS，工程里已经开了
    /// NSAllowsArbitraryLoadsInWebContent，见 project.yml。）
    static func httpLatency(proxyConfigs: [ProxyConfiguration], timeout: TimeInterval = 10) async -> Int? {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.proxyConfigurations = proxyConfigs
        sessionConfig.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: sessionConfig)
        guard let url = URL(string: "http://detectportal.firefox.com/success.txt") else { return nil }
        let start = Date()
        do {
            let (_, response) = try await session.data(from: url)
            guard let code = (response as? HTTPURLResponse)?.statusCode, code == 204 || code == 200 else {
                return nil
            }
            return Int(Date().timeIntervalSince(start) * 1000)
        } catch {
            return nil
        }
    }

    /// TCP 直连节点服务器 host:port，返回毫秒数；超时或不通返回 nil。
    static func tcpLatency(host: String, port: Int, timeout: TimeInterval = 5) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return nil }
        return await withCheckedContinuation { cont in
            TCPProbe().start(host: host, port: nwPort, timeout: timeout, continuation: cont)
        }
    }
}

/// 一次 TCP 探测：ready、失败、超时三条路都可能到，
/// 但 continuation 只恢复一次（锁 + finished 标志保证）。
/// Swift 6 要求 @Sendable 闭包里抓的东西是 Sendable 的，
/// 所以状态不放在局部闭包里，放进这个类里（@unchecked Sendable，
/// 内部用 NSLock 保护）；连接的状态回调强引用它，探测结束
/// 取消连接后引用环就断了。
private final class TCPProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var continuation: CheckedContinuation<Int?, Never>?
    private var connection: NWConnection?

    func start(host: String, port: NWEndpoint.Port, timeout: TimeInterval,
               continuation: CheckedContinuation<Int?, Never>) {
        self.continuation = continuation
        let start = Date()
        let conn = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        self.connection = conn
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                self.finish(Int(Date().timeIntervalSince(start) * 1000))
            case .failed, .cancelled:
                self.finish(nil)
            default:
                break
            }
        }
        conn.start(queue: .global())
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self?.finish(nil)
        }
    }

    private func finish(_ ms: Int?) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, let cont = continuation else { return }
        finished = true
        connection?.cancel()
        continuation = nil
        cont.resume(returning: ms)
    }
}

/// 测速结果存在 App 这一层：菜单、订阅列表、节点列表到处都显示同一份。
/// 失败要写得出原因（内核起不来 / 节点不通 / 超时），不能只写“失败”——
/// 2026-12-03 那次全部超时，原因就是界面上什么都没写，只能靠猜。
@MainActor
final class SpeedTestStore: ObservableObject {
    enum Result {
        case testing
        case ms(Int)
        case failed(String)
    }

    @Published private(set) var results: [UUID: Result] = [:]

    func result(for nodeID: UUID) -> Result? { results[nodeID] }

    func test(node: ProxyNode) async {
        results[node.id] = .testing
        if node.needsCore {
            // 协议节点：走内核的完整路径测（共用一个测速服务，重载配置）。
            let (ms, error) = await CoreManager.shared.testNode(node)
            if let ms {
                results[node.id] = .ms(ms)
            } else {
                results[node.id] = .failed(error ?? "节点不通")
            }
        } else {
            let ms = await SpeedTester.tcpLatency(host: node.host, port: node.port)
            results[node.id] = ms.map { .ms($0) } ?? .failed("节点不通或请求超时")
        }
    }

    /// 长按订阅测速：一次测它下面所有节点。
    /// 两阶段（mihomo 的 urltest 组就是并行测的，v2rayNG 也是
    /// 先 TCP 探活再测）：
    /// 1. 并行：HTTP / SOCKS5 节点直接 TCP 测；协议节点先 TCP
    ///    探活（3 秒），死的直接标“连不上节点服务器”，不占内核——
    ///    死节点以前要一个一个等 5-10 秒，现在并行 3 秒就筛完了。
    ///    3 秒不是随便定的：小火箭里最慢的活节点有 2084ms 一个
    ///    来回，1 秒的门会把这种慢但活着的节点直接判死。
    /// 2. 串行：探活通过的协议节点，一个一个走内核测
    ///    （共用一个测速服务，必须串行——并行会互相换配置，
    ///    测出来的延迟就不是这个节点的了）。
    /// 注意：test(node:) 里对协议节点还会再探活一次（很快，
    /// 活节点一次 TCP 只要零点几秒），不影响。
    func testAll(nodes: [ProxyNode]) async {
        let direct = nodes.filter { !$0.needsCore }
        let core = nodes.filter { $0.needsCore }
        let survivors: [ProxyNode] = await withTaskGroup(of: ProxyNode?.self) { group in
            for node in direct {
                group.addTask { await self.test(node: node); return nil }
            }
            for node in core {
                group.addTask {
                    let alive = await SpeedTester.tcpLatency(host: node.host, port: node.port, timeout: 3) != nil
                    if alive { return node }
                    await MainActor.run { self.results[node.id] = .failed("连不上节点服务器") }
                    return nil
                }
            }
            var out: [ProxyNode] = []
            for await node in group {
                if let node { out.append(node) }
            }
            return out
        }
        for node in survivors {
            await test(node: node)
        }
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var out: [[Element]] = []
        var i = 0
        while i < count {
            out.append(Array(self[i..<Swift.min(i + size, count)]))
            i += size
        }
        return out
    }
}
