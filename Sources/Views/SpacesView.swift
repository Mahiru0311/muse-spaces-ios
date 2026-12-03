import SwiftUI

/// 空间：设置里的一个独立页面。
/// 点设置 → 空间，进来就是这一页：空间列表、新建、编辑，
/// 不用全堆在设置的主列表里。
struct SpacesView: View {
    @EnvironmentObject private var store: SpaceStore

    @State private var createSpace = false
    @State private var editingSpace: Space?

    var body: some View {
        List {
            ForEach(store.spaces) { space in
                Button { editingSpace = space } label: {
                    HStack(spacing: 12) {
                        SpaceAvatarView(space: space, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(space.name).font(.body)
                            Text(space.proxy.nodeLabel ?? "未联网")
                                .font(.caption).foregroundStyle(.secondary)
                            // 没设置好的空间（新建、换了 AI）：还没走完
                            // “校验 → 登录 → 保存”，点进去继续设置。
                            if !space.setupConfirmed {
                                Text("未完成设置")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        if space.id == store.activeSpaceID {
                            Text("当前").font(.caption).foregroundStyle(.tint)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            Button { createSpace = true } label: {
                Label("新建空间", systemImage: "plus.circle")
            }
            Text("点一个空间可以改头像、名字、代理。指纹创建时定死，不能改。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("空间")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $createSpace) {
            CreateSpaceView(existing: nil)
        }
        .sheet(item: $editingSpace) { space in
            CreateSpaceView(existing: space)
        }
    }
}
