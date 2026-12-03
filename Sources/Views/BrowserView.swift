import SwiftUI
import WebKit

/// 一个空间的完整浏览器。
/// 这不是壳：里面是真的 WKWebView，跑的是 muse.ai 的完整网页，
/// 登录、对话、设置都在网页里完成，和 Safari 里打开一样。
/// 打开顺序：先给这个空间的数据仓库配好它自己的代理并测通，
/// 再创建 WebView；代理没配好就不建 WebView，直接显示离线。
///
/// 界面语言和浏览器语言是两回事：
/// App 界面是中文；浏览器里（指纹、时区、语言）是英文 en-US，
/// 这是指纹一致性需要的，改成中文反而会让账号被关联。
@MainActor
final class BrowserState: ObservableObject {
    weak var webView: WKWebView?
    @Published var urlString: String = "https://muse.ai/"
    @Published var progress: Double = 0
    @Published var isLoading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    /// 导航守卫拦下的那个 AI（比如在 Muse 空间里点了 ChatGPT 的链接，
    /// 这里就是 "ChatGPT"），界面弹提示用。
    @Published var blockedAI: String?

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }

    func load(urlString raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let webView else { return }
        urlString = text
        webView.load(URLRequest(url: url))
    }
}

struct BrowserView: View {
    let space: Space
    @ObservedObject var browserState: BrowserState
    /// 左上角设置按钮：没账号 / 离线时唯一的入口，新用户靠它进设置。
    let onSettings: () -> Void
    /// 协议节点要先起内核，才能找到节点配置。
    @EnvironmentObject private var subscriptionStore: SubscriptionStore
    @EnvironmentObject private var store: SpaceStore
    @State private var proxyReady = false
    @State private var loadError: String?

    var body: some View {
        ZStack {
            if let loadError {
                ContentUnavailableView {
                    Label("空间离线", systemImage: "wifi.slash")
                } description: {
                    Text(loadError)
                } actions: {
                    if space.proxy.kind != .none {
                        Button("重新打开代理") {
                            store.setProxyEnabled(true, for: space)
                        }
                        .buttonStyle(.glassProminent)
                    }
                    Button("打开设置") { onSettings() }
                        .buttonStyle(.glass)
                }
                .padding(24)
                .liquidGlassBar()
                .padding(.horizontal, 20)
            } else if proxyReady {
                MuseWebView(space: space, state: browserState)
                    .id(proxySignature)
                    .ignoresSafeArea()
            } else {
                ProgressView("正在接通这个空间的代理…")
            }


        }
        // 代理签名：空间、开关、节点、首页任一变了，都要重新配代理、重建 WebView。
        // 之前 .task 没有 id，换空间 / 开关代理时不重新跑，代理配不上——
        // 这是个真 bug，这次一起修了。
        .task(id: proxySignature) {
            proxyReady = false
            loadError = nil
            do {
                // 协议节点：先起这个空间的进程内内核（本地监听），
                // 再把代理配到数据仓库上。内核起不来就离线。
                if space.proxy.kind == .local,
                   let subID = UUID(uuidString: space.proxy.subscriptionID ?? ""),
                   let label = space.proxy.nodeLabel,
                   let node = subscriptionStore.node(subscriptionID: subID, label: label) {
                    try await CoreManager.shared.startCore(for: space, node: node)
                }
                let store = WKWebsiteDataStore(forIdentifier: space.dataStoreID)
                try await ProxyManager.apply(space: space, to: store)
                proxyReady = true
            } catch {
                // 失败要写原因：内核哪一步失败、节点为什么不通，
                // 都在 error 里，别只写一句“代理没准备好”。
                loadError = space.proxyEnabled
                    ? error.localizedDescription + "这个空间保持离线，不会直连。"
                    : "代理是关闭的，打开代理后才能联网。"
            }
        }
        .alert("这个空间是\(space.ai.label)的", isPresented: Binding(
            get: { browserState.blockedAI != nil },
            set: { if !$0 { browserState.blockedAI = nil } }
        )) {
            Button("知道了", role: .cancel) { browserState.blockedAI = nil }
        } message: {
            Text("刚才那个链接是\(browserState.blockedAI ?? "另一个 AI")的登录页。一个空间只能登录一个 AI，要用它请新建一个空间。")
        }
    }

    /// 代理签名：空间、开关、节点、首页、端口任一变了，都要重新配代理、重建 WebView。
    private var proxySignature: String {
        // localPort 也要进签名：端口变了（比如编辑保存算错了端口）也要重跑 .task，
        // 不然错位的端口一直留着，浏览器一直黑屏，还没法自愈（v0.3.12）。
        "\(space.id.uuidString)|\(space.proxyEnabled)|\(space.proxy.kind)|\(space.proxy.nodeLabel ?? "")|\(space.proxy.localPort ?? -1)|\(space.homepageURL)"
    }
}

/// 去追踪参数（Brave / DuckDuckGo 的做法）：链接里跟的 utm_*、fbclid、
/// gclid 这些参数是用来认出“这个人从哪来”的，打开之前就去掉。
/// 只处理主框架导航；页面里的图片、脚本不动。
enum TrackingParams {
    /// 这些参数名直接去掉；utm_ 开头的全部去掉。
    private static let stripped: Set<String> = [
        "fbclid", "gclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid",
        "_ga", "_gl", "yclid", "dclid", "vero_id", "vero_conv", "igshid",
        "ttclid", "li_fat_id", "srsltid", "gad_source", "utm_id",
    ]

    /// 去掉追踪参数后的网址；没东西可去返回 nil（原样放行）。
    static func cleaned(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = parts.queryItems, !items.isEmpty else { return nil }
        let kept = items.filter { item in
            !stripped.contains(item.name.lowercased())
                && !item.name.lowercased().hasPrefix("utm_")
        }
        guard kept.count != items.count else { return nil }
        parts.queryItems = kept.isEmpty ? nil : kept
        return parts.url
    }
}

struct MuseWebView: UIViewRepresentable {
    let space: Space
    let state: BrowserState

    func makeCoordinator() -> Coordinator { Coordinator(state: state, space: space) }

    func makeUIView(context: Context) -> WKWebView {
        if #available(iOS 17.0, *) {
            let webView = WebViewFactory.makeWebView(for: space)
            // 绑定检查必须是运行时 guard，不能是 assert（v0.3.14）：
            // assert 在 Release 里会被编译掉，正式版等于没有检查。
            // 绑定错了意味着这个 WebView 拿到的不是这个空间自己的
            // 数据仓库——cookie 会串空间、代理也可能不对，
            // 悄悄加载等于悄悄直连 / 悄悄串号。所以绑定一错就
            // 拒绝加载首页，改成显示一张本地错误页，让用户回设置
            // 重新进入这个空间。绝不加载真正的网页。
            guard WebViewFactory.verifyBinding(webView, expected: space.dataStoreID) else {
                webView.loadHTMLString(
                    "<html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"></head><body style=\"font-family:-apple-system, sans-serif; padding:40px 24px; color:#111;\"><h2>空间数据绑定失败</h2><p>浏览器没有拿到这个空间自己的数据仓库，为了安全没有加载网页。请回设置里重新进入这个空间。</p></body></html>",
                    baseURL: nil)
                return webView
            }
            // 代理真的配上了吗（v0.3.15，第二道防线）：
            // 读回这个 WebView 用的数据仓库上的 proxyConfigurations，
            // 空的就说明代理没配上——这时候加载首页会直接走真实 IP
            // （2026-12-03 真机：代理开关开着、日本节点，IP 还是
            // 中国移动，就是这么漏的）。宁可显示错误页，也绝不直连。
            // 注意：读回来的只是“配没配上”，配上了也不保证 WebKit
            // 一定走它（连接池复用那个 bug），所以还要靠上面那个
            // 新 processPool（WebViewFactory）逼它用新连接池。
            // v0.3.16 修正：上面那句是错的——新 processPool 反而让
            // WebKit 换了一个数据仓库实例，apply() 配的代理配不到
            // 这个 WebView 用的实例上，读回来是空的，浏览器直接
            // 显示“代理没有配上”（2026-12-03 真机，v0.3.15 翻车）。
            // 所以 processPool 改回默认（见 WebViewFactory），
            // 这里直接对这个 WebView 真正用的数据仓库再配一次代理：
            // forIdentifier: 拿到的实例和 WebView 用的实例可能不是
            // 同一个，只在 apply() 里配可能配不到；直接配到
            // webView.configuration.websiteDataStore 上，
            // 保证这个 WebView 一定有代理。apply() 还是负责健康检查
            // （先测通再建 WebView），这里只补配，不重复做检查。
            if let configs = try? ProxyManager.proxyConfigurations(for: space.proxy) {
                webView.configuration.websiteDataStore.proxyConfigurations = configs
            }
            // 再读回确认；还是空的就拒绝加载（绝不直连）。
            guard !webView.configuration.websiteDataStore.proxyConfigurations.isEmpty else {
                webView.loadHTMLString(
                    "<html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"></head><body style=\"font-family:-apple-system, sans-serif; padding:40px 24px; color:#111;\"><h2>代理没有配上</h2><p>这个空间的代理没有配到浏览器上，为了安全没有加载网页。请回设置里重新进入这个空间，或者换一个节点再试。</p></body></html>",
                    baseURL: nil)
                return webView
            }
            webView.navigationDelegate = context.coordinator
            webView.uiDelegate = context.coordinator
            context.coordinator.attach(to: webView)
            // BrowserState 是 @MainActor，makeUIView 不是，用 Task 包一下。
            Task { @MainActor in state.webView = webView }
            // 新 WebView 从这个空间自己的 AI 首页打开（Muse 就是 muse.ai，
            // ChatGPT 就是 chatgpt.com，自定义就是用户填的网址）。
            var initialReq = URLRequest(url: URL(string: space.homepageURL) ?? URL(string: "https://muse.ai/")!)
            initialReq.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
            webView.load(initialReq)
            return webView
        } else {
            return WKWebView()
        }
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // 网页内容要从悬浮顶栏下面开始（v0.3.16）：
        // 仅有头像悬浮在网页上；页面内容从系统状态栏下方开始，WebView 又是
        // ignoresSafeArea 全屏的，页面顶部就从屏幕最顶上开始算，
        // Muse 的头像、标题会被状态栏和地址栏盖住（2026-12-03 真机：
        // 登录成功之后头像跑到状态栏里去了）。
        // 修法：给 scrollView 一个顶部内边距，让页面内容从顶栏下面
        // 开始；内容往上滚的时候还是会滑到玻璃条下面，
        // 玻璃浮在内容上这个效果不变。
        // 页面顶部只预留状态栏和头像的安全空间，不额外占用地址栏高度。
        let topInset = uiView.safeAreaInsets.top + 12
        if uiView.scrollView.contentInset.top != topInset {
            uiView.scrollView.contentInset.top = topInset
            uiView.scrollView.verticalScrollIndicatorInsets.top = topInset
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// 支持 OAuth / 第三方登录弹窗（window.open / target="_blank"），在当前空间内加载并受导航守卫约束。
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                if let other = AIProvider.otherAI(for: url, current: space.ai, customHost: space.customHost) {
                    Task { @MainActor in state.blockedAI = other.label }
                } else {
                    webView.load(navigationAction.request)
                }
            }
            return nil
        }
        private let state: BrowserState
        private let space: Space
        private var progressObservation: NSKeyValueObservation?
        private var lastAlignedURL: URL?

        init(state: BrowserState, space: Space) {
            self.state = state
            self.space = space
        }

        /// 主框架导航的守门员，只拦两件事，别的都放行：
        /// 1. 链接里带的追踪参数（utm_*、fbclid、gclid……）先去掉，
        ///    再打开干净的网址；
        /// 2. 别的 AI 的登录页：一个空间只能登录一个 AI，
        ///    在 Muse 空间里点开 chatgpt.com 这种，直接拦下并提示。
        /// 子资源（图片、脚本、登录跳转）不动，别把正常登录拦了。
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url,
                  navigationAction.targetFrame?.isMainFrame == true else {
                decisionHandler(.allow)
                return
            }
            if let cleaned = TrackingParams.cleaned(url), cleaned != url {
                decisionHandler(.cancel)
                webView.load(URLRequest(url: cleaned))
                return
            }
            if let other = AIProvider.otherAI(for: url, current: space.ai, customHost: space.customHost) {
                decisionHandler(.cancel)
                Task { @MainActor in state.blockedAI = other.label }
                return
            }
            if navigationAction.request.value(forHTTPHeaderField: "Accept-Language") != "en-US,en;q=0.9",
               lastAlignedURL != url,
               navigationAction.navigationType == .linkActivated || navigationAction.navigationType == .other,
               navigationAction.request.httpMethod == "GET" {
                lastAlignedURL = url
                var aligned = navigationAction.request
                aligned.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
                decisionHandler(.cancel)
                webView.load(aligned)
                return
            }
            decisionHandler(.allow)
        }

        func attach(to webView: WKWebView) {
            progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in
                    self?.state.progress = webView.estimatedProgress
                    self?.state.isLoading = webView.estimatedProgress < 1
                }
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in state.isLoading = true }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                state.isLoading = false
                state.progress = 1
                if let url = webView.url { state.urlString = url.absoluteString }
                state.canGoBack = webView.canGoBack
                state.canGoForward = webView.canGoForward
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in state.isLoading = false }
        }
    }
}
