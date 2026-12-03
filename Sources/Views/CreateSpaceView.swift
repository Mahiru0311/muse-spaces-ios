import SwiftUI
import PhotosUI

/// 新建 / 编辑空间。
///
/// 创建流程（按 Ling 的要求）：
/// 1. 选头像、改名字；
/// 2. 选地区，点“随机生成指纹”——指纹只生成一次，创建后不能改；
/// 3. 从设置里导好的订阅里挑一个代理（也可以先不联网）；
/// 4. 点“创建并进入”，先校验环境（指纹一致性、节点连通、
///    AI 首页可达），通过了直接进新空间的浏览器，在里面登录账号；
///    指纹过了但节点 / 首页不通，可以点“仍要进入浏览器”直接进——
///    测速本身也会误判（节点慢、抖动），不能让一次校验锁死浏览器；
///    节点真死了里面会显示离线，不会悄悄直连。指纹没过没有这个口：
///    那是安全问题，必须修好才能进。
/// 5. 创建后直接进入 AI 网页，在该空间自己的数据仓库中登录。
///    没点保存之前，空间列表里它一直是“未完成设置”。
///
/// 编辑时只能改头像、名字、代理——指纹是定死的，
/// 改了等于换了一个人，会被关联。
struct CreateSpaceView: View {
    @EnvironmentObject private var store: SpaceStore
    @EnvironmentObject private var subscriptionStore: SubscriptionStore
    @EnvironmentObject private var speedTestStore: SpeedTestStore
    @Environment(\.dismiss) private var dismiss

    /// nil = 新建；有值 = 编辑这个空间。
    let existing: Space?

    @State private var name = ""
    @State private var emoji = "😀"
    @State private var region: ProxyRegion = .us
    @State private var fingerprint: FingerprintProfile?
    @State private var selectedSubscriptionID: UUID?
    @State private var selectedNodeID: UUID?
    /// 每个订阅默认是收起的，点开才看节点——订阅多的时候不用一直往下滑。
    @State private var expandedSubscriptionIDs: Set<UUID> = []
    @State private var avatarImageData: Data?
    @State private var photoItem: PhotosPickerItem?
    /// 这个空间属于哪个 AI：Muse / ChatGPT / Claude / Grok / 自定义网址。
    /// 一个空间只能登录一个 AI，首页就是这个 AI 的官网。
    @State private var ai: AIProvider = .muse
    /// AI 那一栏默认收起，只显示当前选的那个（默认 Muse），点开再换。
    @State private var aiExpanded = false
    @State private var customURL = ""
    /// 编辑时改了 AI，要先问一句：换 AI 会清空这个空间的登录。
    @State private var showChangeAIConfirm = false
    /// 校验状态：点“创建并进入”先校验，通过了才进浏览器。
    @State private var validating = false
    @State private var validationChecks: [SpaceValidator.Check]? = nil
    @State private var lockdownMode = false
    @State private var canvasFarbling = false
    @State private var onboardingSpace: Space?

    // 头像就用苹果自带的笑脸 emoji，简单好认；想用自己的照片就点导入。
    private let emojis = ["😀", "😄", "😁", "😊", "🙂", "😎", "🥳", "😍", "🤩", "😜", "😇", "🥰"]

    private var isEdit: Bool { existing != nil }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (isEdit || fingerprint != nil)
            && selectedNode() != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                // 头像 + 名字
                Section("空间") {
                    TextField("名字，比如：爸爸、妈妈、我", text: $name)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("头像").font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            // 当前头像预览：导入的图片优先，没有就用笑脸。
                            Group {
                                if let data = avatarImageData, let uiImage = UIImage(data: data) {
                                    Image(uiImage: uiImage).resizable().scaledToFill()
                                } else {
                                    Text(emoji).font(.system(size: 36))
                                }
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 8) {
                                PhotosPicker(selection: $photoItem, matching: .images) {
                                    Label("导入自己的头像", systemImage: "photo")
                                }
                                .buttonStyle(.bordered)
                                if avatarImageData != nil {
                                    Button("用回笑脸头像", role: .destructive) {
                                        avatarImageData = nil
                                    }
                                    .font(.footnote)
                                }
                            }
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                            ForEach(emojis, id: \.self) { e in
                                Button {
                                    emoji = e
                                    avatarImageData = nil
                                } label: {
                                    Text(e).font(.title2)
                                        .frame(width: 36, height: 36)
                                        .background(e == emoji && avatarImageData == nil ? Color.accentColor.opacity(0.25) : .clear, in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Text("点一个笑脸就行，不用挑花眼；想用自己的照片就点导入，自动裁成圆形头像。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .onChange(of: photoItem) { _, item in
                        Task { await importAvatar(from: item) }
                    }
                }

                // AI：默认收起，只显示当前选的那个（默认 Muse），点开再换。
                // 一个空间只能登录一个 AI。首页就是这个 AI 的官网，
                // 用户自己能换网址——不用我们内置一堆 AI，改网址就行。
                Section {
                    DisclosureGroup(isExpanded: $aiExpanded) {
                        ForEach(AIProvider.allCases, id: \.self) { provider in
                            Button {
                                ai = provider
                                aiExpanded = false
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(provider.label)
                                        Text(provider == .custom ? "自己填网址" : provider.homepageURL)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if ai == provider { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        if ai == .custom {
                            TextField("网址，比如 https://gemini.google.com/", text: $customURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }
                        Text("这个空间打开就是这个 AI 的首页，在里面登录。别的 AI 的登录页在这个空间里打不开——一个空间一个 AI，要用别的 AI 就再建一个空间。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } label: {
                        HStack {
                            Text("AI")
                            Spacer()
                            Text(ai.label).foregroundStyle(.secondary)
                        }
                    }
                }

                // 指纹：自动按所选地区生成，创建后固定不可更改
                Section("指纹（仅限 AI 支持地区）") {
                    Picker("地区（决定时区）", selection: $region) {
                        ForEach(ProxyRegion.allCases, id: \.self) { r in
                            Text(r.label).tag(r)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(isEdit)
                    .onChange(of: region) { _, newRegion in
                        if !isEdit {
                            generateFingerprint(for: newRegion)
                        }
                    }

                    if let fingerprint {
                        fingerprintSummary(fingerprint)
                        if !isEdit {
                            Button("重新随机一组指纹") {
                                generateFingerprint(for: region)
                            }
                            .font(.footnote)
                        }
                        Text(isEdit ? "指纹已固定，创建后不能修改。" : "已自动按真实机型与所选地区生成完整指纹（语言固定 en-US），创建后不可修改。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("高级安全") {
                        Toggle("WebKit 锁定模式（禁用 JIT 与高危特性）", isOn: $lockdownMode)
                        Toggle("Canvas / Audio 轻度微扰", isOn: $canvasFarbling)
                        Text("锁定模式适合极高安全需求；Canvas 微扰默认关闭以保持真机一致性，避免触发 Cloudflare 反复人机验证。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                // 代理：从订阅里挑
                Section("代理") {
                    if subscriptionStore.subscriptions.isEmpty {
                        Text("先去设置 → 代理订阅导入可用订阅，再回来选择节点。每个空间都必须绑定独立代理。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(subscriptionStore.subscriptions) { sub in
                            DisclosureGroup(isExpanded: Binding(
                                get: { expandedSubscriptionIDs.contains(sub.id) },
                                set: { isOpen in
                                    if isOpen { expandedSubscriptionIDs.insert(sub.id) }
                                    else { expandedSubscriptionIDs.remove(sub.id) }
                                }
                            )) {
                                ForEach(sub.nodes) { node in
                                    let regionSupported = AIRegionPolicy.isSupported(countryCode: node.country)
                                    Button {
                                        guard regionSupported else { return }
                                        selectedSubscriptionID = sub.id
                                        selectedNodeID = node.id
                                        if !isEdit, let matched = ProxyRegion.from(countryCode: node.country) {
                                            region = matched
                                        }
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(node.label)
                                                    .lineLimit(1)
                                                    .foregroundStyle(regionSupported ? .primary : .secondary)
                                                Text("\(node.proto.uppercased()) · \(node.host):\(node.port)")
                                                    .font(.caption).foregroundStyle(.secondary)
                                                if !regionSupported {
                                                    Text("AI 不支持该地区（\(node.country ?? "受限")），已禁用")
                                                        .font(.caption).foregroundStyle(.red)
                                                } else {
                                                    if let sharedOwner = store.spaces.first(where: {
                                                        $0.id != existing?.id && $0.proxy.nodeLabel == node.label
                                                    }) {
                                                        Text("已被「\(sharedOwner.name)」使用，建议一空间一节点")
                                                            .font(.caption).foregroundStyle(.orange)
                                                    }
                                                    // 测速结果：失败要写原因，不能只写“超时”。
                                                    nodeLatencyView(for: node)
                                                }
                                            }
                                            Spacer()
                                            if selectedNodeID == node.id {
                                                Image(systemName: "checkmark").foregroundStyle(.tint)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!regionSupported)
                                    // 长按测速：和菜单、订阅列表里一样。
                                    .contextMenu {
                                        Button("测速") {
                                            Task { await speedTestStore.test(node: node) }
                                        }
                                    }
                                }
                            } label: {
                                Text("\(sub.name)（\(sub.nodes.count) 个节点）")
                                    .font(.caption).fontWeight(.semibold)
                                    .foregroundStyle(.secondary)
                                    // 长按订阅测全部节点，不用一个一个点。
                                    .contextMenu {
                                        Button("测速全部节点") {
                                            Task { await speedTestStore.testAll(nodes: sub.nodes) }
                                        }
                                    }
                            }
                        }
                    }
                }

                // 校验结果：点“创建并进入”先跑一遍，哪一步不过写清原因，
                // 不通过就不进浏览器。
                if validating || validationChecks != nil {
                    Section("校验") {
                        if validating {
                            HStack {
                                ProgressView().scaleEffect(0.8)
                                Text("正在校验环境…").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if let checks = validationChecks {
                            ForEach(checks) { check in
                                HStack {
                                    Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(check.passed ? .green : .red)
                                    Text(check.title)
                                    Spacer()
                                    switch check.state {
                                    case .ok(let detail):
                                        if let detail {
                                            Text(detail).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    case .failed(let reason):
                                        Text(reason).font(.footnote).foregroundStyle(.red)
                                    }
                                }
                            }
                            if checks.contains(where: { !$0.passed }) {
                                Text("校验没过，这个空间还进不了浏览器。换个节点或检查订阅，再点一次。")
                                    .font(.footnote).foregroundStyle(.secondary)
                                // 代理是空间的基础条件：任何校验失败都不能绕过。
                            }
                        }
                    }
                }

                Section {
                    Button(validating ? "正在校验…" : (isEdit ? "保存" : "保存并进入")) { save() }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                        .disabled(!canSave || validating)
                    if !isEdit {
                        Text("校验通过后将从底部弹出独立浏览器，完成多源 IP 纯净度检测后即可登录 \(ai.label)；点右上角「保存」后才会显示在主页。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(isEdit ? "编辑空间" : "新建空间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear(perform: prefill)
            .alert("换一个 AI？", isPresented: $showChangeAIConfirm) {
                Button("清空并换成\(ai.label)", role: .destructive) { runValidationThenSave() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("这个空间现在是\(existing?.ai.label ?? "")。换成\(ai.label)，会清空这个空间的登录数据（旧账号就退出了），再打开新 AI 的首页。指纹不变。")
            }
            .sheet(item: $onboardingSpace) { draft in
                OnboardingLoginView(
                    draftSpace: draft,
                    onSave: { finalized in
                        store.commitSpace(finalized)
                        onboardingSpace = nil
                        dismiss()
                    },
                    onCancel: {
                        onboardingSpace = nil
                    }
                )
                .environmentObject(subscriptionStore)
            }
        }
    }

    /// 节点旁边的延迟（和菜单、订阅列表里同一份结果）。
    @ViewBuilder
    private func nodeLatencyView(for node: ProxyNode) -> some View {
        switch speedTestStore.result(for: node.id) {
        case .testing:
            ProgressView().scaleEffect(0.7)
        case .ms(let ms):
            Text("\(ms) ms").font(.caption)
                .foregroundStyle(ms < 300 ? .green : ms < 800 ? .orange : .red)
        case .failed(let reason):
            Text(reason).font(.caption).foregroundStyle(.red).lineLimit(1)
        case nil:
            EmptyView()
        }
    }

    private func fingerprintSummary(_ fp: FingerprintProfile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("机型：\(fp.deviceName)").font(.body)
            Text("语言：\(fp.language) · 时区：\(fp.timeZoneID)").font(.footnote).foregroundStyle(.secondary)
            Text("屏幕：\(fp.screenWidth)×\(fp.screenHeight) @\(fp.devicePixelRatio)x · 核心：\(fp.hardwareConcurrency) · 内存：\(fp.deviceMemoryGB) GB").font(.footnote).foregroundStyle(.secondary)
            Text("WebGL：Apple GPU · WebRTC：已屏蔽").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    /// 导入用户自己的头像：裁成 256×256 圆形 JPEG，存在空间里。
    private func importAvatar(from item: PhotosPickerItem?) async {
        guard let item,
              let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data),
              image.size.width > 0, image.size.height > 0 else { return }
        let target = CGSize(width: 256, height: 256)
        let scale = max(target.width / image.size.width, target.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (target.width - size.width) / 2, y: (target.height - size.height) / 2)
        let resized = UIGraphicsImageRenderer(size: target).image { _ in
            image.draw(in: CGRect(origin: origin, size: size))
        }
        avatarImageData = resized.jpegData(compressionQuality: 0.85)
    }

    private func generateFingerprint(for targetRegion: ProxyRegion) {
        let size = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen.bounds.size) ?? CGSize(width: 393, height: 852)
        fingerprint = FingerprintProfile.random(
            region: targetRegion,
            screenSize: (width: Int(size.width), height: Int(size.height)))
    }

    private func prefill() {
        guard let existing else {
            if fingerprint == nil {
                generateFingerprint(for: region)
            }
            return
        }
        name = existing.name
        emoji = existing.emoji
        avatarImageData = existing.avatarImageData
        ai = existing.ai
        if existing.ai == .custom { customURL = existing.homepageURL }
        fingerprint = existing.fingerprint
        lockdownMode = existing.lockdownMode
        canvasFarbling = existing.canvasFarbling
        if let subID = UUID(uuidString: existing.proxy.subscriptionID ?? ""),
           let label = existing.proxy.nodeLabel,
           let matchedNode = subscriptionStore.node(subscriptionID: subID, label: label) {
            selectedSubscriptionID = subID
            selectedNodeID = matchedNode.id
        }
    }

    private func selectedProxy() -> ProxyConfig {
        guard let subID = selectedSubscriptionID,
              let nodeID = selectedNodeID,
              let node = subscriptionStore.subscription(id: subID)?.nodes.first(where: { $0.id == nodeID }) else {
            return .none
        }
        // 编辑：用这个空间的真实下标算端口；新建：新空间落的位置就是 spaces.count。
        // 两个地方算端口必须用同一个“下标”定义——以前编辑用 spaces.count、
        // applyProxy 用真实下标，差 1，保存时两个任务各配一个端口，
        // 数据仓库可能指向一个没人监听的端口，浏览器就一直黑屏（v0.3.12 真机）。
        let index: Int
        if let existing {
            index = store.spaces.firstIndex(where: { $0.id == existing.id }) ?? store.spaces.count
        } else {
            index = store.spaces.count
        }
        var cfg = SpaceStore.proxyConfig(for: node, subscriptionID: subID, spaceIndex: index)
        if cfg.kind == .local {
            cfg.localPort = existing?.proxy.localPort ?? store.nextLocalPort(excluding: existing?.id)
        }
        return cfg
    }

    /// 换了 AI 要先问一句：换 AI 会清空这个空间的登录（旧 AI 的账号就退出了），
    /// 不问直接换，用户会以为账号丢了。
    private var aiChanged: Bool {
        guard let existing else { return false }
        if ai != existing.ai { return true }
        if ai == .custom { return customURL != existing.homepageURL }
        return false
    }

    private func save() {
        if isEdit, aiChanged {
            showChangeAIConfirm = true
            return
        }
        runValidationThenSave()
    }

    /// 先校验再保存。没有代理节点或任一检查失败，都不允许创建空间。
    private func runValidationThenSave() {
        guard let fingerprint, let node = selectedNode() else { return }
        validating = true
        validationChecks = nil
        Task {
            let checks = await SpaceValidator.validate(
                proxy: selectedProxy(), node: node,
                homepageURL: ai == .custom ? customURL : ai.homepageURL,
                fingerprint: fingerprint)
            validating = false
            validationChecks = checks
            if checks.allSatisfy({ $0.passed }) {
                performSave()
            }
        }
    }

    private func performSave() {
        let proxy = selectedProxy()
        if var existing {
            existing.name = name.trimmingCharacters(in: .whitespaces)
            existing.emoji = emoji
            existing.avatarImageData = avatarImageData
            existing.proxy = proxy
            // 选了节点就是开了代理，没选就是关的（和新建空间一个规矩，
            // 见 Space.init）。不写这行，编辑时 proxyEnabled 会留在旧值，
            // 刚配好节点的空间进浏览器还显示“代理已关闭”。
            existing.proxyEnabled = proxy.kind != .none
            existing.lockdownMode = lockdownMode
            existing.canvasFarbling = canvasFarbling
            store.updateSpace(existing)
            // 保存完直接进这个空间的浏览器，不是回主页——
            // 主页那个浏览器只用来连上之后切换账号（2026-12-03 Ling 明确说了）。
            // 以前编辑保存不切空间，改完还停在旧空间的浏览器上，
            // 看着就像“保存了但没进去”。
            store.switchTo(existing)
            if aiChanged {
                // 换 AI：旧 AI 的登录数据清掉，首页换成新 AI 的官网。
                Task { await store.changeAI(ai, homepageURL: ai == .custom ? customURL : nil, for: existing) }
            }
            // 代理换了不用再单独调 applyProxy：上面 switchTo 之后，
            // BrowserView.task 会起内核 + 配代理（同一条路）。
            // 以前这里还并行跑一个 applyProxy，它用真实下标算端口
            // （18001），而保存用的是 spaces.count（18002），两条路
            // 各配一个端口，数据仓库可能指向死端口，浏览器一直黑屏、
            // 还不报错（v0.3.12 真机）。一条路就够了。
        } else {
            guard let fingerprint else { return }
            CrashTrace.log("CreateSpace.performSave open onboarding sheet")
            let draft = Space(
                name: name.trimmingCharacters(in: .whitespaces),
                colorHex: "#5B8DEF",
                emoji: emoji,
                fingerprint: fingerprint,
                proxy: proxy,
                avatarImageData: avatarImageData,
                ai: ai,
                homepageURL: ai == .custom ? customURL : nil,
                setupConfirmed: false,
                lockdownMode: lockdownMode,
                canvasFarbling: canvasFarbling
            )
            onboardingSpace = draft
            return
        }
        dismiss()
    }

    private func selectedNode() -> ProxyNode? {
        guard let subID = selectedSubscriptionID, let nodeID = selectedNodeID else { return nil }
        return subscriptionStore.subscription(id: subID)?.nodes.first { $0.id == nodeID }
    }
}


