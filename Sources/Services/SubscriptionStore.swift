import Foundation
import WebKit

/// 代理订阅存在 App 这一层，不存在每个空间里。
///
/// 这样做的原因：订阅链接是一份账号密码一样的秘密，
/// 每个空间都存一份就是多一份泄露面；空间创建时只需要
/// 从订阅里挑一个节点（`ProxyConfig` 记下节点名字和订阅 ID），
/// 不需要自己再导一次链接。
///
/// - 导入只接受 HTTPS（订阅链接带 token，是秘密）。
/// - 导入失败不清空旧节点：旧节点继续用。
/// - 节点凭证（密码 / UUID）v0.1 存在 subscriptions.json，
///   v0.2 移到 Keychain。
@MainActor
final class SubscriptionStore: ObservableObject {
    @Published private(set) var subscriptions: [Subscription] = []
    @Published private(set) var persistenceError: String?
    private var persistenceLocked = false

    private let fileURL: URL = {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("subscriptions.json")
    }()

    init() { load() }

    /// 所有订阅里的全部节点（配上它属于哪个订阅）。
    var allNodes: [(subscription: Subscription, node: ProxyNode)] {
        subscriptions.flatMap { sub in sub.nodes.map { (sub, $0) } }
    }

    /// 不走内核的节点：HTTP / SOCKS5，直接指过去。
    var directNodes: [(subscription: Subscription, node: ProxyNode)] {
        allNodes.filter { !$0.node.needsCore }
    }

    /// 导入一个订阅链接。返回导进来的订阅（含跳过的节点，
    /// 界面上要把跳过的也写清楚，不能悄悄少了）。
    func importSubscription(urlString: String, name: String?) async throws -> Subscription {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" else {
            throw ProxyManager.ProxyError.insecureSubscriptionURL
        }
        var sub = try await ProxyManager.importSubscription(url: url, name: name ?? url.host ?? "订阅")
        // 同一个链接再导一次 = 更新，不重复建。
        if let index = subscriptions.firstIndex(where: { $0.url == url }) {
            sub.id = subscriptions[index].id
            subscriptions[index] = sub
        } else {
            subscriptions.append(sub)
        }
        save()
        return sub
    }

    func deleteSubscription(_ subscription: Subscription) {
        subscriptions.removeAll { $0.id == subscription.id }
        save()
    }

    func refresh(_ subscription: Subscription) async throws -> Int {
        let sub = try await importSubscription(urlString: subscription.url.absoluteString, name: subscription.name)
        return sub.nodes.count
    }

    /// 打开 App 时调一次：超过 autoUpdateHours（默认 12 小时）没更新的
    /// 订阅，悄悄拉一次新的——节点死了、换了、加了，不用用户手动重导。
    /// 一个一个来，单个失败不影响别的，也不清空旧节点。
    /// 做法按 Hiddify / Sub-Store 的订阅自动更新（已经在致谢里）。
    func refreshAllIfNeeded() async {
        for sub in subscriptions {
            guard sub.autoUpdateHours > 0 else { continue }
            let stale = Date().timeIntervalSince(sub.lastUpdated) > Double(sub.autoUpdateHours) * 3600
            guard stale else { continue }
            try? await refresh(sub)
        }
    }

    /// 手动刷新全部订阅（设置里的“全部刷新”按钮）。
    /// 返回成功刷新的订阅个数；失败的订阅保留旧节点。
    func refreshAll() async -> Int {
        var ok = 0
        for sub in subscriptions {
            do { _ = try await refresh(sub); ok += 1 } catch { continue }
        }
        return ok
    }

    func subscription(id: UUID?) -> Subscription? {
        guard let id else { return nil }
        return subscriptions.first { $0.id == id }
    }

    func node(subscriptionID: UUID?, label: String?) -> ProxyNode? {
        guard let subscriptionID, let label else { return nil }
        return subscription(id: subscriptionID)?.nodes.first { $0.label == label }
    }

    private func load() {
        do {
            guard let data = try SecureFileStore.read(from: fileURL) else { return }
            subscriptions = try JSONDecoder().decode([Subscription].self, from: data)
            if !SecureFileStore.isEncrypted(fileURL) { save() }
        } catch {
            // Do not replace an unreadable subscription vault with an empty list.
            persistenceLocked = true
            persistenceError = error.localizedDescription
        }
    }

    private func save() {
        guard !persistenceLocked else { return }
        do {
            let data = try JSONEncoder().encode(subscriptions)
            try SecureFileStore.write(data, to: fileURL)
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
        }
    }
}
