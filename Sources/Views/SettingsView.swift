import SwiftUI

/// 设置：App 的全部主功能都在这里，但不全堆在一页上。
/// 点一行，进一个独立页面，更简便：
/// - 空间 → SpacesView（列表、新建、编辑）；
/// - 代理订阅 → SubscriptionsView（导入链接、订阅列表、节点列表）。
/// - 安全：面容 ID、断网保护。
/// - 关于：致谢蜂窝。
/// 设置是弹窗，不占主界面位置。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SpaceStore
    @EnvironmentObject private var subscriptionStore: SubscriptionStore

    @AppStorage("faceIDLock") private var faceIDLock = false
    @AppStorage("failClosed") private var failClosed = true
    @State private var showCredits = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SpacesView()
                    } label: {
                        Label("空间", systemImage: "person.2")
                    }
                    NavigationLink {
                        SubscriptionsView()
                    } label: {
                        Label("代理订阅", systemImage: "globe")
                    }
                }

                // 安全
                Section("安全") {
                    Toggle("面容 ID 锁定", isOn: $faceIDLock)
                    Toggle("无代理时断网（安全模式）", isOn: $failClosed)
                    Text("浏览器语言固定英文 en-US，时区按代理国家生成；界面是中文。每个空间有自己独立的数据仓库和代理，互相不串。")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                // 只有本地安全存储出现问题时才显示，不增加日常界面负担。
                if let error = store.persistenceError ?? subscriptionStore.persistenceError {
                    Section("本地数据保护") {
                        Label("加密存储暂不可用", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                        Text("为了避免覆盖原有空间或订阅数据，应用已停止写入受影响的本地文件。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                // 关于
                Section("关于") {
                    Button("致谢与参考项目") { showCredits = true }
                    Text("Muse Spaces v0.4.0")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showCredits) {
                CreditsView()
            }
        }
    }
}
