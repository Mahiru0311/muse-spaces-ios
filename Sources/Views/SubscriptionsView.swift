import SwiftUI

/// 代理订阅：设置里的一个独立页面。
/// 点设置 → 代理订阅，进来就是这一页：导入链接、订阅列表、节点列表，
/// 不用全堆在设置的主列表里。订阅存在 App 这一层，
/// 新建空间时直接从里面挑节点。
struct SubscriptionsView: View {
    @EnvironmentObject private var subscriptionStore: SubscriptionStore
    @EnvironmentObject private var speedTestStore: SpeedTestStore

    @State private var subscriptionURL = ""
    @State private var importing = false
    @State private var refreshing = false
    @State private var importMessage: String?

    var body: some View {
        List {
            Section {
                TextField("粘贴订阅链接（https://…）", text: $subscriptionURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button {
                    Task { await importSubscription() }
                } label: {
                    if importing {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Text("导入订阅")
                    }
                }
                .disabled(subscriptionURL.trimmingCharacters(in: .whitespaces).isEmpty || importing)
                if let importMessage {
                    Text(importMessage).font(.footnote).foregroundStyle(.secondary)
                }
                Text("订阅链接只在 HTTPS 下拉取，失败不清空旧节点。支持 Clash YAML、sing-box JSON、base64 节点列表。")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("已导入的订阅") {
                if subscriptionStore.subscriptions.isEmpty {
                    Text("还没有导入订阅。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(subscriptionStore.subscriptions) { sub in
                        NavigationLink {
                            SubscriptionDetailView(subscription: sub)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sub.name).font(.body)
                                Text("\(sub.nodes.count) 个节点 · \(sub.lastUpdated.formatted(date: .abbreviated, time: .omitted))更新")
                                    .font(.caption).foregroundStyle(.secondary)
                                // 跳过的节点要写出来：订阅里有、我们没用上的，
                                // 不能让用户以为订阅只有这几个节点。
                                if !sub.skipped.isEmpty {
                                    Text("跳过 \(sub.skipped.count) 个节点")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                subscriptionStore.deleteSubscription(sub)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        // 长按订阅，测它下面所有节点。
                        .contextMenu {
                            Button("测速") {
                                Task { await speedTestStore.testAll(nodes: sub.nodes) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("代理订阅")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await refreshAll() }
                } label: {
                    if refreshing {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Label("全部刷新", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(subscriptionStore.subscriptions.isEmpty || refreshing || importing)
            }
        }
    }

    private func refreshAll() async {
        refreshing = true
        defer { refreshing = false }
        let ok = await subscriptionStore.refreshAll()
        let total = subscriptionStore.subscriptions.count
        if ok == total {
            importMessage = "已刷新 \(ok) 个订阅，节点都是最新的。"
        } else {
            importMessage = "刷新了 \(ok)/\(total) 个订阅，没刷新的保留了旧节点。"
        }
    }

    private func importSubscription() async {
        importing = true
        importMessage = nil
        defer { importing = false }
        do {
            let sub = try await subscriptionStore.importSubscription(
                urlString: subscriptionURL, name: nil)
            // 跳过的节点也写清楚，比如“跳过 35 个”——不能悄悄少了。
            if sub.skipped.isEmpty {
                importMessage = "导入成功，\(sub.nodes.count) 个节点。"
            } else {
                importMessage = "导入成功，\(sub.nodes.count) 个节点，跳过 \(sub.skipped.count) 个（点进订阅看原因）。"
            }
            subscriptionURL = ""
        } catch {
            importMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

/// 一个订阅的节点列表：点一个节点就换成当前空间的代理，立刻生效。
private struct SubscriptionDetailView: View {
    @EnvironmentObject private var store: SpaceStore
    @EnvironmentObject private var browserState: BrowserState
    @EnvironmentObject private var speedTestStore: SpeedTestStore

    let subscription: Subscription
    @State private var switchingNodeID: UUID?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
            }
            Section {
                Button("测速全部节点") {
                    Task { await speedTestStore.testAll(nodes: subscription.nodes) }
                }
                Text("测速只发一个轻量请求，不发浏览流量。协议节点测的是走内核的完整路径；HTTP / SOCKS5 节点测的是直连节点服务器的延迟。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(subscription.nodes) { node in
                let isCurrent = store.activeSpace?.proxy.nodeLabel == node.label
                let isSwitching = switchingNodeID == node.id
                let regionSupported = AIRegionPolicy.isSupported(countryCode: node.country)
                Button {
                    Task { await switchTo(node) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(node.label)
                                .font(.body)
                                .lineLimit(1)
                                .foregroundStyle(regionSupported ? .primary : .secondary)
                            Text("\(node.proto.uppercased()) · \(node.host):\(node.port)")
                                .font(.caption).foregroundStyle(.secondary)
                            if !regionSupported {
                                Text("AI 不支持该地区（\(node.country ?? "受限")）")
                                    .font(.caption).foregroundStyle(.red)
                            }
                        }
                        Spacer()
                        if regionSupported {
                            latencyView(for: node)
                        }
                        if isSwitching {
                            ProgressView().scaleEffect(0.8)
                        } else if isCurrent {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(isSwitching || !regionSupported)
                // 长按一个节点，单独测它。
                .contextMenu {
                    Button("测速") {
                        Task { await speedTestStore.test(node: node) }
                    }
                }
            }
            // 跳过的节点：名字 + 为什么，列出来。
            // 订阅里有、我们没用上的，不能悄悄丢掉。
            if !subscription.skipped.isEmpty {
                Section("跳过的节点（\(subscription.skipped.count) 个）") {
                    ForEach(subscription.skipped) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label).font(.body).lineLimit(1)
                            Text(item.reason).font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Text("这些节点订阅里有，但这个版本还用不上（比如协议暂不支持）。已经记下来了，以后支持了再导一次就能用。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text("点一个节点就换成当前空间的代理，立刻生效。VMess / VLESS / Trojan / SS / AnyTLS 节点走进程内内核（v0.3，libbox），点一下就起，起不来这个空间就离线，不会直连。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle(subscription.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func switchTo(_ node: ProxyNode) async {
        guard let space = store.activeSpace else { return }
        switchingNodeID = node.id
        defer { switchingNodeID = nil }
        do {
            try await store.applyProxy(node: node, subscriptionID: subscription.id, to: space)
            browserState.reload()
        } catch {
            errorMessage = "切换失败，空间保持离线：\(error.localizedDescription)"
        }
    }

    /// 节点旁边的延迟：绿 <300ms，黄 <800ms，红是慢或超时。
    @ViewBuilder
    private func latencyView(for node: ProxyNode) -> some View {
        switch speedTestStore.result(for: node.id) {
        case .testing:
            ProgressView().scaleEffect(0.7)
        case .ms(let ms):
            Text("\(ms) ms").font(.caption)
                .foregroundStyle(ms < 300 ? .green : ms < 800 ? .orange : .red)
        case .failed(let reason):
            // 失败要写原因，不能只写“超时”。
            Text(reason).font(.caption).foregroundStyle(.red).lineLimit(1)
        case nil:
            EmptyView()
        }
    }
}
