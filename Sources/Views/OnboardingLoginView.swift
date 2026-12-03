import SwiftUI
import WebKit

/// 新建空间时的底部弹出引导登录浏览器：
/// 先启动内核并通过多源聚合 IP 纯净度与地区校验（命中 CN/HK/MO/RU 等受限地区直接断开不直连），
/// 再加载目标 AI 网站让用户完成登录；只有点击右上角「保存」后才写入 SpaceStore 并显示在主页。
struct OnboardingLoginView: View {
    let draftSpace: Space
    let onSave: (Space) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var subscriptionStore: SubscriptionStore
    @StateObject private var browserState = BrowserState()

    @State private var proxyReady = false
    @State private var loadError: String?
    @State private var purityReport: ProxyManager.IPPurityReport?
    @State private var showPurityDetail = false
    @State private var checkNonce = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let purityReport, purityReport.isAllowed {
                    HStack(spacing: 8) {
                        Image(systemName: purityReport.riskWarnings.isEmpty ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                            .foregroundStyle(purityReport.riskWarnings.isEmpty ? .green : .orange)
                        Text("已完成多源 IP 检测（\(purityReport.summaryText)），请在下方登录 \(draftSpace.ai.label)，完成后点右上角「保存」")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                        Button("详情") { showPurityDetail = true }
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }

                ZStack {
                    if let loadError {
                        ContentUnavailableView {
                            Label("已安全断开", systemImage: "shield.slash.fill")
                        } description: {
                            Text(loadError)
                        } actions: {
                            Button("重新检测") { checkNonce += 1 }
                                .buttonStyle(.glassProminent)
                            Button("返回更换节点", role: .cancel) { cancelAndCleanup() }
                                .buttonStyle(.glass)
                        }
                        .padding(24)
                        .liquidGlassBar()
                        .padding(.horizontal, 20)
                    } else if proxyReady {
                        MuseWebView(space: draftSpace, state: browserState)
                            .id("\(draftSpace.id.uuidString)-\(checkNonce)")
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在校验多源 IP 纯净度与地区合规…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("登录 \(draftSpace.ai.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { cancelAndCleanup() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commitAndSave() }
                        .buttonStyle(.glassProminent)
                        .disabled(!proxyReady || loadError != nil)
                }
            }
            .interactiveDismissDisabled(true)
            .task(id: checkNonce) {
                await verifyAndConnect()
            }
            .sheet(isPresented: $showPurityDetail) {
                purityDetailSheet
            }
        }
    }

    @ViewBuilder
    private var purityDetailSheet: some View {
        NavigationStack {
            List {
                if let report = purityReport {
                    Section("汇总结果") {
                        LabeledContent("出口 IP", value: report.exitIP ?? "未知")
                        LabeledContent("归属国家", value: report.countryCode ?? "未知")
                        if let city = report.city {
                            LabeledContent("城市", value: city)
                        }
                        if let org = report.asnOrg {
                            LabeledContent("运营商 / ASN", value: org)
                        }
                        LabeledContent("纯净度结论", value: report.riskWarnings.isEmpty ? "纯净 / 原生" : report.riskWarnings.joined(separator: "、"))
                    }
                    Section("多源聚合检测明细（均走空间代理）") {
                        ForEach(report.findings) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.sourceName).font(.headline)
                                    Spacer()
                                    Text(item.countryCode ?? "--")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(AIRegionPolicy.isSupported(countryCode: item.countryCode) ? Color.green.opacity(0.15) : Color.red.opacity(0.2), in: Capsule())
                                }
                                Text("IP: \(item.ip ?? "未知")\(item.city.map { " · \($0)" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let org = item.asnOrg {
                                    Text("ASN: \(org)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("多源 IP 安全报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showPurityDetail = false }
                }
            }
        }
    }

    private func verifyAndConnect() async {
        proxyReady = false
        loadError = nil
        purityReport = nil
        do {
            if draftSpace.proxy.kind == .local,
               let subID = UUID(uuidString: draftSpace.proxy.subscriptionID ?? ""),
               let label = draftSpace.proxy.nodeLabel,
               let node = subscriptionStore.node(subscriptionID: subID, label: label) {
                try await CoreManager.shared.startCore(for: draftSpace, node: node)
            }
            let report = await ProxyManager.checkIPPurity(proxy: draftSpace.proxy)
            purityReport = report
            guard report.isAllowed else {
                CoreManager.shared.stopCore(for: draftSpace)
                loadError = report.blockedReason ?? "出口 IP 未通过安全校验，已断开不直连。"
                return
            }
            if let cc = report.countryCode, !draftSpace.fingerprint.isCoherent(with: cc) {
                CoreManager.shared.stopCore(for: draftSpace)
                loadError = "实际出口地区为 \(cc)，与空间指纹时区 \(draftSpace.fingerprint.timeZoneID) 不一致，已断开不直连。"
                return
            }
            let dataStore = WKWebsiteDataStore(forIdentifier: draftSpace.dataStoreID)
            try await ProxyManager.apply(space: draftSpace, to: dataStore)
            proxyReady = true
        } catch {
            CoreManager.shared.stopCore(for: draftSpace)
            loadError = error.localizedDescription + " 已断开连接，不会直连。"
        }
    }

    private func commitAndSave() {
        var finalized = draftSpace
        finalized.setupConfirmed = true
        finalized.pinnedExitIP = purityReport?.exitIP
        let currentURL = browserState.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentURL.isEmpty {
            finalized.lastURL = currentURL
        }
        onSave(finalized)
    }

    private func cancelAndCleanup() {
        CoreManager.shared.stopCore(for: draftSpace)
        let storeID = draftSpace.dataStoreID
        Task {
            await SpaceStore.discardDraftDataStore(id: storeID)
        }
        onCancel()
    }
}
