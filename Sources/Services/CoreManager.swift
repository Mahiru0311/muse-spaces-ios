import Foundation
import Libbox
import Network

/// v0.3 进程内内核：sing-box 的 libbox 跑在 App 进程里。
///
/// 一个空间一个 CommandServer，监听自己的本地端口
/// （127.0.0.1:18001 起，ProxyConfig.localPort），
/// 浏览器的代理就指到这个本地端口。没有系统 TUN，
/// 没有 Packet Tunnel 扩展，别的 App 完全碰不到。
///
/// 用法（SagerNet/sing-box-for-apple 的接法，SFI 同款）：
/// 1. `LibboxSetup` 一次（路径都在 App 自己的沙盒里）；
/// 2. `LibboxNewCommandServer(handler, platformInterface)`，
///    handler 和 platformInterface 是同一个 CorePlatformInterface；
/// 3. `startOrReloadService(配置 JSON, nil)` 启动或换配置——
///    换节点不用重建服务，重载配置就行；
/// 4. 不调 `start()`：Start() 只给外部控制用的 gRPC 服务绑
///    command.sock，我们从不用它（见教训 3）；
/// 5. 第 3 步必须在后台线程跑，绝对不能在主线程调（见教训 4）。
///
/// 失败就是失败：起不来、配错了、节点连不上，调用方直接让空间离线，
/// 永远不会悄悄直连。停用代理或删空间时把服务关掉（stopCore）。
///
/// 四个教训（2026-12-03 查出来的）：
/// 1. libbox 的 Setup 是进程全局的：所有 CommandServer 共用一个
///    basePath，也就共用一份配置快照。所以一个进程里最多两个服务：
///    一个给当前空间，一个给测速——再多就是自己踩自己。
///    测速也不再每个节点起一个服务，共用一个测速服务，
///    换配置就行；测速一个一个来，不并行。
/// 2. 失败必须说得出在哪一步：以前错误全吞掉，只剩一个“超时”，
///    查了一晚上才知道是配置格式问题。所以每个步骤都包一层
///    CoreError，写明是初始化、创建、启动还是加载配置失败，
///    再把底层那句话原样带上，界面上直接显示给用户看。
/// 3. command.sock 根本不该绑——2026-12-03 真机连报两次：
///    先是路径 125 字节超 104 字节上限，bind 报 invalid argument；
///    改到沙盒根目录（89 字节）之后又报 operation not permitted——
///    iOS 沙盒不让主进程在容器根目录 bind Unix socket。
///    根因不是路径长短：CommandServer.Start() 绑的那个 socket，
///    只给外部控制用的 gRPC 服务（CommandClient，SFI 的 App 拿它
///    控制扩展里的内核）。我们内核跑在主进程里，从来不用
///    CommandClient——读过 command_server.go 才确认：
///    StartOrReloadService 根本不碰 listener / grpcServer，
///    它只调 StartedService.StartOrReloadService（真正的数据通路）
///    再加一个配置快照写文件；Close() 对没起过的 listener 也是
///    nil 安全的（common.Close 会跳过 nil，grpcServer 有判空）。
///    所以 Start() 一次都不调：没有 socket，就没有路径上限，
///    没有沙盒拒绝，两个服务也不用抢同一个 command.sock。
///    这才是全力修好的办法，不是再换一个目录赌一把。
/// 4. startOrReloadService 绝对不能在主线程调——2026-12-03
///    v0.3.3 真机上一按测速就闪退：内核启动时会调平台接口的
///    startDefaultInterfaceMonitor，那里面有个信号量，要等网络
///    监听的首个回调才放行；CoreManager 是 @MainActor，调用就
///    在主线程上，主线程一卡住，20 秒就被系统看门狗杀掉。
///    SFI 是在扩展里跑的，启动本来就不在主线程，所以它没事。
///    修法：所有阻塞的 libbox 调用都走 coreQueue 这条后台串行
///    队列（见 reloadService），主线程只等结果；监听那边也加了
///    5 秒超时，超时就当启动失败报错，不让 App 卡死。
///    另外，local-dns 的 "detour": "direct" 也是个错（见
///    SingBoxConfig.swift）：direct 出站是空的，sing-box 启动
///    DNS 时直接报 "detour to an empty direct outbound makes no
///    sense"，服务根本起不来——而且 `sing-box check` 验不出这个错，
///    必须再跑一次 `sing-box run` 才看得见（2026-12-03 验证过）。
///    所以改配置的规矩改了：check + run 两遍都过才发版。
@MainActor
final class CoreManager: ObservableObject {
    static let shared = CoreManager()

    /// 每一步失败都带上“哪一步 + 底层原话”，界面直接显示。
    enum CoreError: Error, LocalizedError {
        case setupFailed(String)
        case createFailed(String)
        case reloadFailed(String)

        var errorDescription: String? {
            switch self {
            case .setupFailed(let m): return "内核初始化失败：\(m)"
            case .createFailed(let m): return "内核创建失败：\(m)"
            case .reloadFailed(let m): return "节点配置加载失败：\(m)"
            }
        }
    }

    /// 当前空间的服务（同一时间只有一个空间在线）。
    private var spaceServer: ServerBox?
    /// 正在用 spaceServer 的空间 id。
    private var spaceServerOwner: UUID?
    /// 测速专用服务：所有协议节点共用，固定 18100 端口，
    /// 测哪个节点就重载哪个节点的配置。测速一个一个来，不并行。
    private var testServer: ServerBox?

    /// 阻塞的 libbox 调用（启动、重载、关闭）走的串行队列。
    /// startOrReloadService 会在调用线程上等网络监听的首个回调，
    /// 绝对不能在主线程调（教训 4）；串行队列也保证两个服务
    /// 不会同时起、起一半不会被关——配置快照是共用的，串行才安全。
    /// 必须是 nonisolated static：整个类是 @MainActor，普通 static
    /// 属性会被隔离，后台的 Task.detached 拿不到（和 testPort
    /// 一个道理）；队列本身是线程安全的，不可变，nonisolated 没问题。
    nonisolated private static let coreQueue = DispatchQueue(label: "com.ling.musespaces.core", qos: .userInitiated)

    /// 在后台串行队列上给一个服务加载（或重载）配置。
    /// 主线程只等结果：调用方是 @MainActor，await 回来再动状态。
    ///
    /// 注意：options 千万别传 nil！2026-12-03 的闪退就是它——
    /// Go 那边 `StartOrReloadService` 一上来就读
    /// `options.AutoRedirect`，连个判空都没有；gomobile 把 Swift
    /// 的 nil 原样传成 Go 的 nil 指针，直接空指针 panic，
    /// 进程当场死（SIGSEGV），Swift 的 try/catch 根本拦不住，
    /// 界面上也不会有任何报错。传一个空的 LibboxOverrideOptions()
    /// 就没事（本地拿真 libbox 跑过：nil 必崩，空实例稳稳起来）。
    /// 所有调用（空间服务 + 测速服务）都走这里，改一行就全修了。
    ///
    /// 缓存文件锁重试（LxBox 的 CacheDbLockRetry，v0.3.11）：
    /// 启动失败且报错里有 "initialize cache-file" + "timeout"，
    /// 说明这台服务的 cache.db 被锁死了（一般是上一台同名服务
    /// 还没关完、新服务又来抢同一把锁；也可能是上次崩了没释放）。
    /// 这时删掉这台服务自己的缓存文件再重试一次——删之前旧服务
    /// 要么已经关了，要么正在关（第一次失败已经等了约 10 秒），
    /// 删了只丢 DNS 缓存 / 分组展开这些，不丢配置和订阅。
    /// 只重试一次；再失败就原样报错。
    /// cacheFile 是这台服务自己的缓存文件名（空间 cache-space.db，
    /// 测速 cache-test.db）——两个服务各写各的文件（见 SingBoxConfig），
    /// 所以删的是自己的，不会动到另一台服务的。
    private func reloadService(_ box: ServerBox, config: String, cacheFile: String) async throws {
        do {
            try await reloadOnce(box, config: config)
        } catch {
            let msg = error.localizedDescription
            guard msg.contains("initialize cache-file"), msg.contains("timeout"),
                  let working = workingPath else { throw error }
            try? FileManager.default.removeItem(at: working.appendingPathComponent(cacheFile))
            try await reloadOnce(box, config: config)
        }
    }

    private func reloadOnce(_ box: ServerBox, config: String) async throws {
        try await Task.detached {
            try Self.coreQueue.sync {
                try box.server.startOrReloadService(config, options: LibboxOverrideOptions())
            }
        }.value
    }

    /// 在后台串行队列上关一个服务。发出去就不用管，不抛错。
    /// 关的 Task 记下来：建新服务之前要先等它们关完（见下面）。
    /// （SFA 的做法：关要排队，等关完再开——不然新服务一起就撞上
    /// 旧服务还没放开的 cache.db 锁，又是 initialize cache-file 超时。）
    private func closeService(_ box: ServerBox) {
        // 注意：`try?` 会把结果包成 Optional，coreQueue.sync 的闭包
        // 就返回 `()?`，Task 会被推成 Task<()?, Never>，塞不进
        // [Task<Void, Never>]——用 `_ =` 把值丢掉，闭包才返回 Void。
        let task: Task<Void, Never> = Task.detached {
            Self.coreQueue.sync {
                _ = try? box.server.closeService()
            }
        }
        pendingCloses.append(task)
    }

    /// 正在关的服务（见上面）。建新服务之前先等它们都关完。
    /// 只在建新服务时等；重载同一台服务不用等——
    /// StartOrReloadService 自己会先关旧配置再起新的。
    private var pendingCloses: [Task<Void, Never>] = []

    private func awaitPendingCloses() async {
        for task in pendingCloses { await task.value }
        pendingCloses.removeAll()
    }
    /// 测速服务的固定端口。SpaceValidator 校验“AI 首页可达”时也走这个端口
    /// （测速时服务里已经是待校验节点的配置）。
    /// 必须是 nonisolated static：CoreManager 整个类是 @MainActor，
    /// 普通 static 属性也被隔离，SpaceValidator（非 MainActor）拿不到；
    /// 它是不可变的常量，nonisolated 是安全的。
    nonisolated static let testPort = 18100
    private var setupDone = false
    /// libbox 的 working 目录（<base>/Working）：两个服务的缓存文件
    /// （cache-space.db / cache-test.db）都在这里。LxBox 重试删文件
    /// 时要这个路径。
    private var workingPath: URL?

    private init() {}

    /// libbox 只初始化一次。路径都在 App 自己的沙盒里：
    /// base 在 Application Support，working 在下面，temp 在系统临时目录。
    /// 注意：basePath 现在只是放配置快照（configuration.json）的地方，
    /// 不再放 command.sock——我们不调 Start()，从来不绑 socket，
    /// 所以路径长短无所谓，回到原来最常规的位置就行。
    func ensureSetup() async throws {
        guard !setupDone else { return }
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CoreError.setupFailed("找不到 Application Support 目录")
        }
        let base = appSupport.appendingPathComponent("Libbox", isDirectory: true)
        let working = base.appendingPathComponent("Working", isDirectory: true)
        let temp = fm.temporaryDirectory.appendingPathComponent("Libbox", isDirectory: true)
        do {
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            try fm.createDirectory(at: working, withIntermediateDirectories: true)
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        } catch {
            throw CoreError.setupFailed(error.localizedDescription)
        }

        workingPath = working
        let basePath = base.path
        let workPath = working.path
        let tempPath = temp.path
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
        CrashTrace.log("CoreManager.ensureSetup start")
        let setupErrMsg: String? = await Task.detached {
            Self.coreQueue.sync {
                let options = LibboxSetupOptions()
                options.basePath = basePath
                options.workingPath = workPath
                options.tempPath = tempPath
                options.appVersion = version
                options.appMarketingVersion = version
                var error: NSError?
                LibboxSetup(options, &error)
                return error?.localizedDescription
            }
        }.value
        if let setupErrMsg { throw CoreError.setupFailed(setupErrMsg) }
        setupDone = true
        CrashTrace.log("CoreManager.ensureSetup done")
    }

    /// 给一个空间启动（或重载）内核。已经启动的就重载配置——
    /// 换节点、换空间都不用重建服务。同一时间只有一个空间的服务在跑。
    func startCore(for space: Space, node: ProxyNode) async throws {
        try await startCore(id: space.id, localPort: space.proxy.localPort ?? 18001, node: node)
    }

    private func startCore(id: UUID, localPort: Int, node: ProxyNode) async throws {
        try await ensureSetup()
        if let testBox = testServer {
            testServer = nil
            closeService(testBox)
            await awaitPendingCloses()
        }
        let config: String
        do {
            config = try SingBoxConfig.build(node: node, localPort: localPort)
        } catch {
            throw CoreError.reloadFailed(error.localizedDescription)
        }
        if spaceServer == nil {
            // 建新服务之前，先等前面发出去的关都关完（见 closeService）——
            // 旧服务还拿着 cache-space.db 的锁时建新服务，新服务一起
            // 就撞上，10 秒后报 initialize cache-file 超时。
            await awaitPendingCloses()
            CrashTrace.log("CoreManager.startCore new spaceServer")
            let created: Result<ServerBox, CoreError> = await Task.detached {
                Self.coreQueue.sync {
                    let platform = CorePlatformInterface()
                    var error: NSError?
                    guard let server = LibboxNewCommandServer(platform, platform, &error) else {
                        return .failure(CoreError.createFailed(error?.localizedDescription ?? "LibboxNewCommandServer 返回空"))
                    }
                    return .success(ServerBox(server, platform: platform))
                }
            }.value
            spaceServer = try created.get()
        }
        do {
            try await reloadService(spaceServer!, config: config, cacheFile: "cache-space.db")
        } catch {
            throw CoreError.reloadFailed(error.localizedDescription)
        }
        spaceServerOwner = id
        // 等待本地 mixed 入站端口真正开始监听（最多 1.5 秒），避免紧接着的 healthCheck 抢跑报 -1004。
        for _ in 0..<15 {
            if await SpeedTester.tcpLatency(host: "127.0.0.1", port: localPort, timeout: 0.2) != nil {
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// 测速：给一个节点测延迟。做法是抄 Clash / SFI / v2rayNG 那一套
    /// （2026-12-03 四个项目对照过），v0.3.9 改了一版口径：
    /// 1. 先 TCP 探活（v2rayNG 的做法）：3 秒直连节点服务器，
    ///    连不上就直接标死，根本不启动内核——死的节点不用等。
    ///    顺手量出的 TCP 延迟就是显示的数字：和小火箭同一个口径
    ///    （约 1 个 RTT），跨 App 比快慢终于能直接比了。
    ///    3 秒不是随便定的：小火箭截图里最慢的活节点有 2084ms
    ///    一个来回，1 秒的门会把这种慢但活着的节点直接判死；
    ///    3 秒以上的节点浏览也用不了，判死没问题。
    /// 2. 重载测速服务（这个节点），走内核自己的 urltest：
    ///    `GET /proxies/proxy/delay`（Clash API，本机回环）。
    ///    这一步只判断“节点能不能用”，不计入显示的数字——
    ///    【实话】它算代理握手：sing-box 的 urltest 在 Dial
    ///    （TCP 连节点 + VLESS/VMess/AnyTLS 完整握手）之前就开始计时，
    ///    只有 NeedHandshakeForWrite 为真才重置，而我们的协议里只有
    ///    Trojan 满足那个条件。所以它测到的是：TCP + 完整代理握手 +
    ///    到检测站点的 TLS 握手 + HEAD 一个来回，约 3–4 个 RTT。
    ///    v0.3.8 拿它当显示的数字，慢节点（小火箭里 1000–2000ms
    ///    的那些）光这条链路就要 6–8 秒，5 秒的超时直接判超时——
    ///    这就是真机上大批节点超时的原因；现在超时放宽到 10 秒，
    ///    只做能不能用的判断，慢但活着的节点不再被判死。
    /// 3. Clash API 本身连不上（刚重载，监听口还没起来）才退回
    ///    旧的 URLSession 探针（httpLatency）——兜底，不是主路。
    ///    重载后监听口起来要一点时间，以前只等 0.3 秒重试一次，
    ///    同一个节点一会儿通一会儿超时就是这么来的；现在轮询
    ///    等它起来（最多约 3.6 秒），起来了再测。
    /// 返回毫秒数；失败返回 nil + 哪一步失败（界面上直接显示）。
    /// 测速服务只有一个，调用方必须一个一个测，不并行——
    /// 并行会互相换配置，测出来的延迟就不是这个节点的了。
    /// （并行只发生在 TCP 探活那一步，那个不走内核，可以并行。）
    ///
    /// 测速服务的互斥锁（v0.3.12）：testNode（重载配置 + /delay）和校验
    /// （testNode + 首页检查）必须作为一个整体串行。测速服务只有一个，
    /// 并发时 testAll 会在校验中途把服务重载成别的节点，首页检查就撞上
    /// 正在重载的监听口或走了别人的节点，报 -1004。MainActor 上用
    /// 等待队列实现，挂起不阻塞主线程；释放时直接把锁交给下一个等待者。
    private var testServiceBusy = false
    private var testServiceWaiters: [CheckedContinuation<Void, Never>] = []

    private func acquireTestService() async {
        if !testServiceBusy { testServiceBusy = true; return }
        await withCheckedContinuation { continuation in
            testServiceWaiters.append(continuation)
        }
    }

    private func releaseTestService() {
        if let next = testServiceWaiters.first {
            testServiceWaiters.removeFirst()
            next.resume()
        } else {
            testServiceBusy = false
        }
    }

    /// 在测速服务上串行跑一段工作（测速 / 校验），同一时间只跑一段。
    /// testNode 自己就是这么跑的；校验（testNode + 首页检查）也要整段
    /// 包进来，别只锁一半。
    func withTestService<T>(_ work: () async throws -> T) async rethrows -> T {
        await acquireTestService()
        defer { releaseTestService() }
        return try await work()
    }

    /// 测速：锁住测速服务再跑（见上面）。调用方直接调这个就行。
    func testNode(_ node: ProxyNode) async -> (ms: Int?, error: String?) {
        await withTestService { await runTestNode(node) }
    }

    /// testNode 的实际工作（不加锁）：在 withTestService 里调它，
    /// 或者直接调 testNode（自己加锁）。别在锁里再调 testNode，会死锁。
    func runTestNode(_ node: ProxyNode) async -> (ms: Int?, error: String?) {
        // 1. TCP 探活：3 秒。连不上就直接死，不启动内核。
        //    量出的 TCP 延迟就是显示的数字（见上面）。
        guard let tcpMs = await SpeedTester.tcpLatency(host: node.host, port: node.port, timeout: 3) else {
            return (nil, "连不上节点服务器")
        }
        do { try await ensureSetup() } catch {
            return (nil, (error as? CoreError)?.errorDescription ?? error.localizedDescription)
        }
        let config: String
        do {
            // 测速配置：域名解析走本地 DNS（见 SingBoxConfig.build 的注释）——
            // 测的是节点本身快不快，不是 DoH 过代理有多快。
            config = try SingBoxConfig.build(node: node, localPort: Self.testPort, forSpeedTest: true)
        } catch {
            return (nil, "节点配置有问题：\(error.localizedDescription)")
        }
        if testServer == nil {
            // 同 startCore：建新服务之前，先等前面发出去的关都关完。
            await awaitPendingCloses()
            CrashTrace.log("CoreManager.runTestNode new testServer")
            let created: Result<ServerBox, CoreError> = await Task.detached {
                Self.coreQueue.sync {
                    let platform = CorePlatformInterface()
                    var error: NSError?
                    guard let server = LibboxNewCommandServer(platform, platform, &error) else {
                        return .failure(CoreError.createFailed(error?.localizedDescription ?? ""))
                    }
                    return .success(ServerBox(server, platform: platform))
                }
            }.value
            switch created {
            case .success(let box):
                testServer = box
            case .failure(let err):
                return (nil, err.errorDescription ?? "内核创建失败")
            }
        }
        do {
            try await reloadService(testServer!, config: config, cacheFile: "cache-test.db")
        } catch {
            return (nil, "节点配置加载失败：\(error.localizedDescription)")
        }
        // 2. 内核自己的 urltest（Clash API）。测速地址还是 Firefox 的
        // detectportal（HEAD 能返回 200，本地验过），不是 Google 的
        // generate_204——我们的浏览器不连 Google 服务，测速也不例外。
        // 只判断能不能用：通了就返回 TCP 延迟（见上面第 1 步），
        // 不通就是节点的错，直接报，不走兜底。
        let (delay, apiUp) = await clashAPIDelay()
        if delay != nil {
            return (tcpMs, nil)
        }
        if apiUp {
            // API 通了，但节点测速失败（超时 / 握手失败）——
            // 这是节点的错，不是 API 的错，直接报，不走兜底
            // （兜底再测一次只是白等 10 秒，结果一样）。
            // 括号里标是不是 Reality：VLESS 全失败时，看一眼就知道
            // 这节点走没走 Reality 分支（2026-12-03 诊断用——
            // 解析器丢了 Reality 参数和服务器拒了握手，界面上
            // 看起来一模一样，得靠这一行区分）。
            return (nil, "节点不通或请求超时" + (node.isReality ? "（Reality）" : ""))
        }
        // 3. 兜底：Clash API 连不上（监听口还没起来），走旧的探针。
        //    探针通了也说明节点能用，照样返回 TCP 延迟。
        let configs = [
            ProxyConfiguration(
                httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(Self.testPort))!),
                tlsOptions: nil
            ),
        ]
        let ms = await SpeedTester.httpLatency(proxyConfigs: configs)
        if ms != nil {
            return (tcpMs, nil)
        }
        return (nil, "节点不通或请求超时" + (node.isReality ? "（Reality）" : ""))
    }

    /// Clash API 的测速：`GET /proxies/proxy/delay?url=...&timeout=10000`。
    /// 返回（毫秒，API 通没通）：成功是（N, true）；API 通了但节点
    /// 测速失败是（nil, true）；API 本身连不上是（nil, false）。
    /// 刚重载完监听口可能还没起来：只在“连不上”时重试，
    /// 每 0.3 秒一次，最多 12 次（约 3.6 秒）；拿到任何 HTTP 响应
    /// （200 或 503）都立刻返回——那说明 API 已经起来了，
    /// 剩下的就是节点本身的问题，别再重试。
    /// 超时 10 秒：/delay 测的是完整链路（约 3–4 个 RTT），
    /// 小火箭里 2084ms 的节点光这条链路就要 6–8 秒，5 秒必超时；
    /// 10 秒放得过 2.5 秒 RTT 的节点，再慢的浏览也用不了。
    /// URLSession 的超时 12 秒，要比 /delay 的 10 秒长一点，
    /// 不然是我们自己的请求先断，不是节点超时。
    /// 注意：这里是本机回环直连，不走代理，也没有 ATS 的问题
    /// （ATS 通过 NSAllowsLocalNetworking 放行本地回环请求）。
    /// 测速地址必须是 https://detectportal.firefox.com/success.txt：
    /// Clash API 会把 http:// 地址换成默认的
    /// https://www.gstatic.com/generate_204（proxies.go），
    /// 改成 http:// 等于白改，还会偷偷测 Google 的地址——
    /// 我们不测 Google 服务。也不用测两次取第二次：
    /// 每次 /delay 都重新 Dial（没开 multiplex 就没有 warm-up、
    /// 没有连接复用），测两遍只是两遍冷启动，数字不会变暖。
    private func clashAPIDelay() async -> (ms: Int?, apiUp: Bool) {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = SingBoxConfig.clashAPIPort
        components.path = "/proxies/proxy/delay"
        components.queryItems = [
            URLQueryItem(name: "url", value: "https://detectportal.firefox.com/success.txt"),
            URLQueryItem(name: "timeout", value: "10000"),
        ]
        guard let url = components.url else { return (nil, false) }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: sessionConfig)
        // 最多 12 次：每次连不上等 0.3 秒再试，约 3.6 秒。
        // 只有“连不上 API”才重试——拿到响应就立刻返回。
        // 注意：一次打到已起来的 API 会等满 /delay 的 10 秒
        // （节点慢），那不是“连不上”，循环里根本走不到下一次。
        for attempt in 0..<12 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse else { return (nil, false) }
                guard http.statusCode == 200 else { return (nil, true) }
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let delay = json["delay"] as? Int, delay > 0 else { return (nil, true) }
                return (delay, true)
            } catch {
                // 连不上 API：再试；12 次都连不上，报 API 不通。
                continue
            }
        }
        return (nil, false)
    }

    /// LibboxCommandServer 不是 Sendable，不能直接塞进 Task.detached
    /// 的闭包（Swift 6 会报 data race）。装进这个小盒子再传——
    /// 盒子本身不共享状态，只在 coreQueue 这条串行队列上动。
    /// 平台对象也一起装进来：服务活着，平台接口就不能提前释放，
    /// 不然网络监听的 [weak self] 回调会直接没信号（教训 4）。
    private final class ServerBox: @unchecked Sendable {
        let server: LibboxCommandServer
        let platform: CorePlatformInterface
        init(_ server: LibboxCommandServer, platform: CorePlatformInterface) {
            self.server = server
            self.platform = platform
        }
    }

    /// 关掉一个空间的内核（代理关了 / 空间删了 / 切走的时候调）。
    /// 不抛错：关不掉也别挡着用户。关服务也走 coreQueue，
    /// 不和正在进行的启动抢同一个服务。
    func stopCore(for space: Space) {
        guard spaceServerOwner == space.id, let box = spaceServer else { return }
        spaceServer = nil
        spaceServerOwner = nil
        closeService(box)
    }

    /// 切空间时旧空间的内核不用留着：下一个空间会重载配置。
    func stopSpaceCore() {
        guard let box = spaceServer else { return }
        spaceServer = nil
        spaceServerOwner = nil
        closeService(box)
    }

    func stopAll() {
        if let box = spaceServer {
            spaceServer = nil
            spaceServerOwner = nil
            closeService(box)
        }
        if let box = testServer {
            testServer = nil
            closeService(box)
        }
    }
}
