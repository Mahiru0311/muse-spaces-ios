import Foundation

/// 致谢 — 只放我们真正用到的项目。
/// 规则：只有代码或设计被这个 App 实际采用的项目才进蜂窝。
/// 只看过、只对比过、只拿来当反例的项目不进这里，
/// 它们在 docs/PROXY.md 的对比表里以调研资料的形式出现。
/// 界面是中文（App 界面语言），浏览器指纹语言仍是英文，两者分开。
/// 蜂窝是 Apple Watch 式的：圆形头像，按六边形环形布局算法排列，
/// 可拖动、可双指缩放，离屏幕中心越近图标越大。
/// 性能做法（Hexacon / WatchSpringboard-Prototype）：
/// UIScrollView + 图标位置只算一次 + 滚动/缩放只改 transform，
/// 不重新布局，不用阴影，头像只下载一次——所以不卡。
/// 布局算法来源：Hexacon / WatchSpringboard-Prototype，
/// 坐标系方法见 Amit Patel 的六边形网格指南（redblobgames）。
/// License 是每个项目在 GitHub 上登记的许可证；全文见 docs/CREDITS.md。
struct CreditedProject: Identifiable {
    var id: String { repo }
    let repo: String            // 例如 "ldjx7/multi-agent-account-manager"
    let author: String          // GitHub 用户名
    let title: String
    let whatWeBorrowed: String  // 一句话，诚实地写我们用了它什么
    let license: String

    var authorAvatarURL: URL? { URL(string: "https://github.com/\(author).png") }
    var repoURL: URL? { URL(string: "https://github.com/\(repo)") }
}

let creditedProjects: [CreditedProject] = [
    CreditedProject(repo: "ldjx7/multi-agent-account-manager", author: "ldjx7", title: "多账号管理器（叠号）", whatWeBorrowed: "整体架构：每账号独立 WKWebsiteDataStore、iOS 未签名 IPA 打包、数据仓库绑定校验。", license: "Apache-2.0"),
    CreditedProject(repo: "chen08209/FlClash", author: "chen08209", title: "FlClash", whatWeBorrowed: "每账号一个本地代理监听、订阅导入、按监听端口分流。", license: "GPL-3.0"),
    CreditedProject(repo: "MetaCubeX/mihomo", author: "MetaCubeX", title: "mihomo", whatWeBorrowed: "规则分流、代理组；延迟测速的做法（url-test：HEAD 测一个来回，unified-delay 第二次才计时）和 Reality 选项的对照；内核最后选了 sing-box libbox（mihomo 没有 iOS 库）。", license: "MIT"),
    CreditedProject(repo: "SagerNet/sing-box", author: "SagerNet", title: "sing-box", whatWeBorrowed: "v0.3 的代理内核（libbox）和订阅格式；移动端生命周期处理。uTLS 指纹归一化表来自它依赖的 refraction-networking/utls 的 ClientHelloID 枚举（传递依赖，不单独致谢）。", license: "GPL-3.0"),
    CreditedProject(repo: "anytls/anytls-go", author: "anytls", title: "AnyTLS", whatWeBorrowed: "AnyTLS 协议本身（参考实现）：TLS 代理协议，防 TLS-in-TLS 指纹；订阅里的 AnyTLS 节点就靠它，sing-box 1.11+ 原生出站。", license: "—"),
    CreditedProject(repo: "theoden8/webspace_app", author: "theoden8", title: "WebSpace", whatWeBorrowed: "每站点容器：iOS 17+ 的 WKWebsiteDataStore 隔离做法。", license: "MIT"),
    CreditedProject(repo: "NerdSnipe-Inc/AiBrowserKit", author: "NerdSnipe-Inc", title: "AiBrowserKit", whatWeBorrowed: "SwiftUI + WKWebView 浏览器组件、页面加载时注入隐身脚本。", license: "MIT"),
    CreditedProject(repo: "spider-rs/spider", author: "spider-rs", title: "Spider", whatWeBorrowed: "指纹与隐身脚本的生成方法：显卡、视口、分级隐身。", license: "MIT"),
    CreditedProject(repo: "justrach/kuri", author: "justrach", title: "Kuri", whatWeBorrowed: "隐身补丁：隐藏 webdriver、WebGL / Canvas / 音频指纹处理。", license: "—"),
    CreditedProject(repo: "hiddify/hiddify-app", author: "hiddify", title: "Hiddify", whatWeBorrowed: "订阅导入：sing-box / V2Ray / Clash 三种格式、自动更新、按延迟选节点。", license: "GPL-3.0"),
    CreditedProject(repo: "XTLS/Xray-core", author: "XTLS", title: "Xray-core", whatWeBorrowed: "VLESS / VMess / Reality 协议：订阅里的 V2Ray 类节点就靠它解析，Reality 节点现在真的按 Reality 握手（utls 指纹 + reality 公钥），不是普通 TLS。", license: "MPL-2.0"),
    CreditedProject(repo: "2dust/v2rayNG", author: "2dust", title: "v2rayNG", whatWeBorrowed: "订阅导入与节点列表格式，V2Ray JSON 的对齐标准；测速先 TCP 探活（1 秒，连不上直接标死、不启动内核），再测完整路径——我们测速就是这个顺序。", license: "GPL-3.0"),
    CreditedProject(repo: "OnionBrowser/OnionBrowser", author: "OnionBrowser", title: "Onion Browser", whatWeBorrowed: "每个会话单独走 WKWebView 代理，这就是每空间代理的原型。", license: "—"),
    CreditedProject(repo: "gautier-gdx/Hexacon", author: "gautier-gdx", title: "Hexacon", whatWeBorrowed: "Apple Watch 式蜂窝布局：UIScrollView + 位置只算一次 + 滚动时只改 transform，卡顿就是这么修好的。", license: "MIT"),
    CreditedProject(repo: "lmmenge/WatchSpringboard-Prototype", author: "lmmenge", title: "WatchSpringboard 原型", whatWeBorrowed: "蜂窝主屏的原始原型：图标按环形排布、中心放大、拖动平移，transform 不触发布局。", license: "—"),
    CreditedProject(repo: "TechQaiser/persona-studio", author: "TechQaiser", title: "Persona Studio", whatWeBorrowed: "随机指纹的做法：先选真实机型原型，再取一整套互相吻合的参数，绝不逐项随机拼。", license: "MIT"),
    CreditedProject(repo: "zhom/donutbrowser", author: "zhom", title: "Donut Browser", whatWeBorrowed: "每个浏览器档案独立：头像、名字、指纹、代理在创建档案时一次定好。", license: "AGPL-3.0"),
    CreditedProject(repo: "sub-store-org/Sub-Store", author: "sub-store-org", title: "Sub-Store", whatWeBorrowed: "订阅管理：只在 HTTPS 下拉取、失败不清空旧节点、订阅存在 App 这一层。", license: "AGPL-3.0"),
    CreditedProject(repo: "tindy2013/subconverter", author: "tindy2013", title: "subconverter", whatWeBorrowed: "订阅格式转换：先按内容猜格式，再按格式解析 Clash YAML / sing-box JSON / 节点列表。", license: "GPL-3.0"),
    CreditedProject(repo: "apify/fingerprint-suite", author: "apify", title: "Fingerprint Suite", whatWeBorrowed: "指纹生成器：用真实浏览器指纹数据集，一次取一整套互相吻合的属性，不逐项随机拼；注入引擎（utils.js）：原型 getter 用 Proxy 包装、toString 伪装成原生、错误栈清理——我们注入脚本就是按它写的。", license: "Apache-2.0"),
    CreditedProject(repo: "daijro/camoufox", author: "daijro", title: "Camoufox", whatWeBorrowed: "反检测浏览器：指纹来自真实浏览器数据，机型、屏幕、UA、内存成套出现；一致性规则（identity_seed 固定、屏幕取真机、不改 innerWidth / devicePixelRatio）——我们指纹生成和注入都按它来。", license: "MPL-2.0"),
    CreditedProject(repo: "CamouBrowser/camoucore", author: "CamouBrowser", title: "camoucore", whatWeBorrowed: "Camoufox 的新版启动器：指纹预设和一致性规则（fpgen）的出处，机型、屏幕、核心数成套取的算法就是它。", license: "—"),
    CreditedProject(repo: "berstend/puppeteer-extra", author: "berstend", title: "puppeteer-extra", whatWeBorrowed: "隐身补丁清单（stealth 插件）：隐藏 webdriver、修补 chrome 运行时；_utils 的手法（getter 用 Proxy、原生 toString、错误栈清理）——我们注入脚本的手法就是它，只是不抄它的值（没有 chrome.*、没有假 Chrome 插件）。", license: "MIT"),
    CreditedProject(repo: "arkenfox/user.js", author: "arkenfox", title: "arkenfox user.js", whatWeBorrowed: "Firefox 隐私加固清单：屏蔽 WebRTC、DNS 走代理、抗指纹追踪——我们安全清单的对照表。另：清掉 window.name 防跨站泄漏（Chameleon 的做法，折进这一条）。", license: "MIT"),
    CreditedProject(repo: "Floorp-Projects/Floorp", author: "Floorp-Projects", title: "Floorp", whatWeBorrowed: "工作区（Workspaces）：一个浏览器里多个互相隔离的工作区，界面排版的参考。", license: "MPL-2.0"),
    CreditedProject(repo: "zen-browser/desktop", author: "zen-browser", title: "Zen Browser", whatWeBorrowed: "简洁界面排版：紧凑的浏览器栏、工作区切换、竖排标签的布局做法。", license: "MPL-2.0"),
    CreditedProject(repo: "JadenGeller/Helium", author: "JadenGeller", title: "Helium", whatWeBorrowed: "悬浮的极简浏览器：只留地址栏和内容，别的都收进菜单——我们主界面的排版思路。", license: "MIT"),
    CreditedProject(repo: "mullvad/mullvad-browser", author: "mullvad", title: "Mullvad Browser", whatWeBorrowed: "统一指纹思路（Tor 式：所有人一个指纹）：我们对比过，最后选了“真实机型整套取指纹”的做法。", license: "—"),
    CreditedProject(repo: "SagerNet/sing-box-for-apple", author: "SagerNet", title: "sing-box for Apple", whatWeBorrowed: "进程内内核的接法：CommandServer + PlatformInterface 在主进程里跑（不用隧道扩展），我们的 CoreManager 和 CorePlatformInterface 就是按它精简的；测速也是它的做法：不自己在 Swift 里发请求，读内核 urltest 的结果（Clash API /delay）。", license: "—"),
    CreditedProject(repo: "microsoft/presidio", author: "microsoft", title: "Presidio", whatWeBorrowed: "以后：发给 AI 之前先脱敏——名字、电话、地址这些隐私先检测、打码再发。", license: "MIT"),
    CreditedProject(repo: "guardrails-ai/guardrails", author: "guardrails-ai", title: "Guardrails AI", whatWeBorrowed: "以后：给 AI 的回答加护栏——校验、拦截不合规的内容再显示。", license: "Apache-2.0"),
    CreditedProject(repo: "brave/brave-ios", author: "brave", title: "Brave iOS", whatWeBorrowed: "指纹保护 + 追踪拦截：打开链接前去掉 utm_*/fbclid/gclid 这些追踪参数，就是按 Brave 的做法做的。", license: "MPL-2.0"),
    CreditedProject(repo: "brave/brave-core", author: "brave", title: "Brave Core", whatWeBorrowed: "扰动（farbling）模型：Canvas 只动一个颜色通道的一位、音频只乘 0.99-1.00、屏幕只垫 0-8 像素，同一个身份每次都一样；iOS 上就是 WKUserScript 注入——我们注入脚本的投递方式就是它。", license: "MPL-2.0"),
    CreditedProject(repo: "gorhill/uBlock", author: "gorhill", title: "uBlock Origin", whatWeBorrowed: "拦截规则清单：内核里追踪域名黑名单的思路和清单来源。", license: "GPL-3.0"),
    CreditedProject(repo: "duckduckgo/apple-browsers", author: "duckduckgo", title: "DuckDuckGo 浏览器", whatWeBorrowed: "一键清除（Fire Button）：菜单里“清除这个空间的浏览数据”就是它；还有 GPC 信号和追踪拦截。", license: "Apache-2.0"),
    CreditedProject(repo: "mozilla-firefox/firefox", author: "mozilla-firefox", title: "Firefox", whatWeBorrowed: "Tor Uplift 的反指纹做法：letterboxing（窗口尺寸取整，不暴露真实屏幕尺寸）、resistFingerprinting——我们指纹一致性设计的对照。", license: "—"),
    CreditedProject(repo: "mozilla-mobile/firefox-ios", author: "mozilla-mobile", title: "Firefox iOS", whatWeBorrowed: "Total Cookie Protection（按站点隔离 Cookie）：一个空间里不同网站的 Cookie 也不该互通，我们的空间隔离就是这个思路。", license: "MPL-2.0"),
    CreditedProject(repo: "GrapheneOS/Vanadium", author: "GrapheneOS", title: "Vanadium", whatWeBorrowed: "硬化清单：JIT 默认关、按站点隔离、WebView 加固——我们安全清单的对照表。", license: "—"),
    CreditedProject(repo: "bromite/bromite", author: "bromite", title: "Bromite", whatWeBorrowed: "Chromium 分叉的指纹缓解 + 广告拦截：哪些指纹项最容易暴露，是按它整理的。", license: "GPL-3.0"),
    CreditedProject(repo: "EFForg/privacybadger", author: "EFForg", title: "Privacy Badger", whatWeBorrowed: "追踪器拦截：看谁在跨站跟踪你，跨站的就拦——我们内核黑名单的思路。", license: "—"),
    CreditedProject(repo: "AdguardTeam/AdguardFilters", author: "AdguardTeam", title: "AdGuard Filters", whatWeBorrowed: "拦截规则清单：内核里追踪域名黑名单的主要来源。", license: "GPL-3.0"),
    CreditedProject(repo: "EasyList/easylist", author: "EasyList", title: "EasyList", whatWeBorrowed: "EasyList / EasyPrivacy：拦截规则清单，内核黑名单的另一个来源。", license: "—"),
    CreditedProject(repo: "hagezi/dns-blocklists", author: "hagezi", title: "hagezi DNS 黑名单", whatWeBorrowed: "DNS 黑名单：内核 DNS 拦截的来源，哪些域名根本不该解析。", license: "GPL-3.0"),
    CreditedProject(repo: "ungoogled-software/ungoogled-chromium", author: "ungoogled-software", title: "ungoogled-chromium", whatWeBorrowed: "去 Google 化对照：我们的浏览器不连 Google 服务（DNS 用 1.1.1.1，测速用 Firefox 的检测地址）。", license: "BSD-3-Clause"),
    // ---- v0.3.11 新增（2026-12-03）----
    CreditedProject(repo: "dbelokursky/tunl", author: "dbelokursky", title: "Tunl", whatWeBorrowed: "Reality 补丁（patches/reality-xray.patch）的思路：客户端版本号改报 26.3.27、认证密钥用混合 share 里的 MlkemEcdhe 兜底；我们按 sing-box 1.14.7 重写了这两处，版本号取了 Hiddify 的 26.10.17。", license: "Apache-2.0"),
    CreditedProject(repo: "hiddify/hiddify-core", author: "hiddify", title: "Hiddify 核心", whatWeBorrowed: "Reality 客户端自报版本号 26.10.17：新版 Xray 服务器的 minClientVer 会拒掉旧版本号的客户端；混合 key_share 的做法和文档。", license: "GPL-3.0"),
    CreditedProject(repo: "Leadaxe/LxBox", author: "Leadaxe", title: "LxBox", whatWeBorrowed: "缓存文件锁重试（CacheDbLockRetry）：启动失败报 initialize cache-file 超时时，删掉这台服务自己的 cache.db 再重试一次（CoreManager.reloadService）。", license: "GPL-3.0"),
    CreditedProject(repo: "SagerNet/sing-box-for-android", author: "SagerNet", title: "sing-box for Android", whatWeBorrowed: "libbox 的正确生命周期：一个 CommandServer 只建一次、切换只换配置；关要排队，等关完再开新服务（CoreManager 的 awaitable close）。", license: "GPL-3.0"),
    CreditedProject(repo: "sonnyp/Tangram", author: "sonnyp", title: "Tangram", whatWeBorrowed: "“保存并进入”的做法：没有主页浏览器，新建空间保存完直接进这个空间自己的浏览器，主页只用来切换空间。", license: "GPL-3.0"),
    CreditedProject(repo: "abrahamjuliot/creepjs", author: "abrahamjuliot", title: "CreepJS", whatWeBorrowed: "反指纹检测的 21 项清单（Canvas、WebGL、音频、字体、时区……），拿来验收指纹注入有没有破绽（docs/ANTIDETECT.md）；只用它官方的 GitHub Pages 测试页。", license: "MIT"),
    CreditedProject(repo: "fingerprintjs/fingerprintjs", author: "fingerprintjs", title: "FingerprintJS", whatWeBorrowed: "浏览器指纹信号全清单，逐项核对指纹注入覆盖了哪些、漏了哪些（docs/ANTIDETECT.md）。", license: "MIT"),
]
