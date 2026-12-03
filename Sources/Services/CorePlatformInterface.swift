import Foundation
import Libbox
import Network

/// libbox 的 PlatformInterface + CommandServerHandler（最小版）。
///
/// 做法来自 SagerNet/sing-box-for-apple 的 ExtensionPlatformInterface
/// （同一个 libbox，我们是按它精简的）——但那个是给 PacketTunnelProvider
/// 扩展用的（开 TUN、配系统网络），我们只在 App 主进程里跑内核，
/// 没有隧道，所以：
///
/// - 开 TUN（openTun）直接报错：我们的配置里没有 TUN 入站，
///   永远不会走到这里；真走到了，宁可失败也不要悄悄直连。
/// - 网络变化监听（NWPathMonitor）是照抄的：sing-box 启动时一定会调
///   startDefaultInterfaceMonitor，不实现它，服务起不来。
/// - 接口列表（getInterfaces）也是照抄的：从 NWPathMonitor 的当前路径
///   里拿正在用的接口（名字、序号、类型）。
/// - 别的都按“没有”回答：不在系统扩展里跑（underNetworkExtension = false）、
///   不用平台壳（usePlatformShell = false）、不用平台桥（usePlatformBridge = false）、
///   Wi-Fi 状态不知道（readWIFIState = nil）、通知不发、SSH 不接。
///
/// 这个类由 CoreManager 一个 CommandServer 配一个，同时当 handler
/// 和 platformInterface 传进去（SFI 也是这么传的）。
///
/// @unchecked Sendable：libbox 回调（NWPathMonitor 的 pathUpdateHandler
/// 是 @Sendable）要从别的线程调它；内部状态只在主线程和监听回调里动，
/// 监听回调里读写的是 NWPathMonitor 自己的队列——按 SFI 的做法，
/// 这里用 unchecked，不额外加锁。
final class CorePlatformInterface: NSObject, @unchecked Sendable, LibboxPlatformInterfaceProtocol, LibboxCommandServerHandlerProtocol {

    private static func notSupported(_ what: String) -> NSError {
        NSError(domain: "CorePlatformInterface", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "\(what) 不支持：内核只在 App 里做本地监听，不开隧道、不碰系统网络。",
        ])
    }

    // MARK: - PlatformInterface：网络

    func usePlatformAutoDetectControl() -> Bool { false }

    func autoDetectControl(_: Int32) throws {}

    func openTun(_ options: LibboxTunOptionsProtocol?, ret0_: UnsafeMutablePointer<Int32>?) throws {
        throw Self.notSupported("TUN")
    }

    func findConnectionOwner(_ ipProtocol: Int32, sourceAddress: String?, sourcePort: Int32, destinationAddress: String?, destinationPort: Int32) throws -> LibboxConnectionOwner {
        throw Self.notSupported("按进程找连接归属")
    }

    // MARK: 默认接口监听（照抄 SFI 的做法）

    private var nwMonitor: NWPathMonitor?
    private var lastNetworkPath: String?
    /// libbox 传进来的监听回调。存成属性，不直接塞进 @Sendable 的
    /// pathUpdateHandler 闭包——那个协议类型不是 Sendable，
    /// 直接抓会报 Swift 6 错误；闭包只抓 self（@unchecked Sendable），
    /// 每次从属性里拿监听。
    private var interfaceListener: LibboxInterfaceUpdateListenerProtocol?

    /// 监听回调跑的队列：必须是串行的。以前用 DispatchQueue.global()
    /// （并发队列），监听回调里又要重设 pathUpdateHandler，
    /// 并发 + 自改回调有竞态，社区里有过因此闪退的例子
    /// （fluttercommunity/plus_plugins #3752，同款写法）。
    /// 串行队列就没这个问题。
    private let monitorQueue = DispatchQueue(label: "com.ling.musespaces.ifmonitor")

    func startDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
        guard let listener else { return }
        interfaceListener = listener
        let monitor = NWPathMonitor()
        nwMonitor = monitor
        let semaphore = DispatchSemaphore(value: 0)
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, let listener = self.interfaceListener else { return }
            self.onUpdateDefaultInterface(listener, path)
            semaphore.signal()
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self, let listener = self.interfaceListener else { return }
                self.onUpdateDefaultInterface(listener, path)
            }
        }
        monitor.start(queue: monitorQueue)
        // 等首个网络回调，但最多 5 秒——不等死。以前这里是
        // semaphore.wait()（无限等）：首个回调要是没来（监听对象
        // 提前没了、网络回调没到），调用线程就永远卡住；
        // v0.3.3 里这个调用在主线程上，卡住 20 秒就被系统看门狗
        // 杀掉，表现就是“一按测速就闪退”。超时就当启动失败，
        // 报错给用户，不让 App 卡死。
        switch semaphore.wait(timeout: .now() + 5) {
        case .success:
            break
        case .timedOut:
            monitor.cancel()
            nwMonitor = nil
            interfaceListener = nil
            throw NSError(domain: "CorePlatformInterface", code: 0, userInfo: [
                NSLocalizedDescriptionKey: "等网络接口超时（5 秒），内核启动失败",
            ])
        }
    }

    private func onUpdateDefaultInterface(_ listener: LibboxInterfaceUpdateListenerProtocol, _ path: NWPath) {
        let networkPath = describeNetworkPath(path)
        listener.updateNetworkPath(networkPath)
        if networkPath == lastNetworkPath { return }
        lastNetworkPath = networkPath
        guard path.status != .unsatisfied,
              let defaultInterface = path.availableInterfaces.first
        else {
            listener.updateDefaultInterface("", interfaceIndex: -1, isExpensive: false, isConstrained: false)
            return
        }
        listener.updateDefaultInterface(defaultInterface.name, interfaceIndex: Int32(defaultInterface.index), isExpensive: path.isExpensive, isConstrained: path.isConstrained)
    }

    private func describeNetworkPath(_ path: NWPath) -> String {
        var components: [String] = []
        switch path.status {
        case .satisfied:
            components.append("satisfied")
        case .unsatisfied:
            components.append("unsatisfied(\(path.unsatisfiedReason))")
        case .requiresConnection:
            components.append("requiresConnection")
        @unknown default:
            components.append("unknown")
        }
        if !path.availableInterfaces.isEmpty {
            components.append("interfaces=" + path.availableInterfaces.map { "\($0.name)#\($0.index)/\($0.type)" }.joined(separator: ","))
        }
        if !path.gateways.isEmpty {
            components.append("gateways=" + path.gateways.map { "\($0)" }.sorted().joined(separator: ","))
        }
        if path.supportsIPv4 { components.append("ipv4") }
        if path.supportsIPv6 { components.append("ipv6") }
        if path.supportsDNS { components.append("dns") }
        if path.isExpensive { components.append("expensive") }
        if path.isConstrained { components.append("constrained") }
        return components.joined(separator: " ")
    }

    func closeDefaultInterfaceMonitor(_: LibboxInterfaceUpdateListenerProtocol?) throws {
        nwMonitor?.cancel()
        nwMonitor = nil
        lastNetworkPath = nil
        interfaceListener = nil
    }

    func getInterfaces() throws -> LibboxNetworkInterfaceIteratorProtocol {
        guard let nwMonitor else {
            throw NSError(domain: "CorePlatformInterface", code: 0, userInfo: [
                NSLocalizedDescriptionKey: "NWMonitor 还没启动",
            ])
        }
        let path = nwMonitor.currentPath
        if path.status == .unsatisfied {
            return NetworkInterfaceArray([])
        }
        var interfaces: [LibboxNetworkInterface] = []
        for it in path.availableInterfaces {
            let interface = LibboxNetworkInterface()
            interface.name = it.name
            interface.index = Int32(it.index)
            switch it.type {
            case .wifi:
                interface.type = LibboxInterfaceTypeWIFI
            case .cellular:
                interface.type = LibboxInterfaceTypeCellular
            case .wiredEthernet:
                interface.type = LibboxInterfaceTypeEthernet
            default:
                interface.type = LibboxInterfaceTypeOther
            }
            interfaces.append(interface)
        }
        return NetworkInterfaceArray(interfaces)
    }

    /// 迭代器：gomobile 的接口 Swift 侧自己实现一个就行（SFI 同款）。
    private final class NetworkInterfaceArray: NSObject, LibboxNetworkInterfaceIteratorProtocol {
        private var iterator: IndexingIterator<[LibboxNetworkInterface]>
        private var nextValue: LibboxNetworkInterface?

        init(_ array: [LibboxNetworkInterface]) {
            iterator = array.makeIterator()
        }

        func hasNext() -> Bool {
            nextValue = iterator.next()
            return nextValue != nil
        }

        func next() -> LibboxNetworkInterface? {
            nextValue
        }
    }

    // MARK: - PlatformInterface：别的都按“没有”回答

    func underNetworkExtension() -> Bool { false }

    func includeAllNetworks() -> Bool { false }

    func readWIFIState() -> LibboxWIFIState? { nil }

    func readWIFISSID() -> String? { nil }

    func clearDNSCache() {}

    func writeLog(_ message: String?) {
        guard let message else { return }
        print("[libbox] \(message)")
    }

    func send(_ notification: LibboxNotification?) throws {}

    func cancelNotification(_ identifier: String?, typeID _: Int32) throws {}

    func startNeighborMonitor(_ listener: LibboxNeighborUpdateListenerProtocol?) throws {}

    func closeNeighborMonitor(_: LibboxNeighborUpdateListenerProtocol?) throws {}

    func registerMyInterface(_ name: String?) {}

    func localDNSTransport() -> (any LibboxLocalDNSTransportProtocol)? { nil }

    func systemCertificates() -> (any LibboxStringIteratorProtocol)? { nil }

    func usePlatformShell() -> Bool { false }

    func checkPlatformShell() throws {
        throw Self.notSupported("平台壳")
    }

    func openShellSession(_ user: LibboxPlatformUser?, command: String?, environ: (any LibboxStringIteratorProtocol)?, term: String?, rows: Int32, cols: Int32) throws -> any LibboxShellSessionProtocol {
        throw Self.notSupported("平台壳")
    }

    func lookupUser(_ username: String?) throws -> LibboxPlatformUser {
        throw Self.notSupported("查用户")
    }

    func lookupSFTPServer(_ error: NSErrorPointer) -> String { "" }

    func readSystemSSHHostKey(_ error: NSErrorPointer) -> String { "" }

    func tailscaleHostname() -> String { "" }

    func usePlatformBridge() -> Bool { false }

    func createBridge(_ options: LibboxBridgeOptions?) throws -> any LibboxBridgeSessionProtocol {
        throw Self.notSupported("桥接")
    }

    // MARK: - CommandServerHandler：生命周期由 App 管，内核不反过来管 App

    func serviceStop() throws {}

    func serviceReload() throws {}

    func getSystemProxyStatus() throws -> LibboxSystemProxyStatus {
        // 我们不是系统代理：available / enabled 都是默认 false。
        LibboxSystemProxyStatus()
    }

    func setSystemProxyEnabled(_ isEnabled: Bool) throws {}

    // 注意：triggerNativeCrash() 是协议强制要求的方法，删了就编不过
    // （2026-12-03 删了一次，CI 直接报不满足协议），只能留着。
    // 但它里面以前是 fatalError——sing-box 调试用的自杀接口，
    // 只有 gRPC 命令能调到它，还要开 debug 才生效，我们从来不用；
    // 留个 fatalError 在那儿就是留一把上了膛的枪。
    // 所以这里改成空实现：协议满足了，什么也不会发生。
    func triggerNativeCrash() throws {}

    func writeDebugMessage(_ message: String?) {
        guard let message else { return }
        print("[libbox] \(message)")
    }

    func connectSSHAgent(_ ret0_: UnsafeMutablePointer<Int32>?) throws {
        throw Self.notSupported("SSH agent 转发")
    }
}
