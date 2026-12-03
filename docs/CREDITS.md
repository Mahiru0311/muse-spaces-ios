# 致谢

App 内：设置 → 关于 → 致谢与参考项目（Apple Watch 式蜂窝，点头像放大）。

## 收录规则：只放真正用到的

只有代码或设计被这个 App 实际采用的项目才进蜂窝。只看过、只对比过、
只拿来当反例的项目不进这里——它们在 `docs/PROXY.md` 的对比表里
以调研资料的形式出现，不算致谢。
例外：后面 2 个标着“以后”的项目（Presidio、Guardrails）是接下来要做的方向，
见 `docs/FUTURE.md`——Ling 说“想着我们没有的，给它加上去”。
本地模型（Ollama、MLC LLM）和多模型工作台（Cherry Studio、Open WebUI）
在 2026-12-03 拿掉了：Ling 说没必要——以后就是浏览器，别的 AI 直接换网址
登录官网就行，不用内置一堆 AI、不用本地跑模型。

| 项目 | 作者 | 许可证 | 我们用了它什么 |
|---|---|---|---|
| 多账号管理器（叠号） | ldjx7 | Apache-2.0 | 整体架构：每账号独立 WKWebsiteDataStore、iOS 未签名 IPA 打包、数据仓库绑定校验 |
| FlClash | chen08209 | GPL-3.0 | 每账号一个本地代理监听、订阅导入、按监听端口分流 |
| mihomo | MetaCubeX | MIT | 规则分流、代理组；延迟测速的做法（url-test：HEAD 测一个来回，unified-delay 第二次才计时）和 Reality 选项的对照；内核最后选了 sing-box libbox（mihomo 没有 iOS 库） |
| sing-box | SagerNet | GPL-3.0 | v0.3 的代理内核（libbox）和订阅格式；移动端生命周期处理。uTLS 指纹归一化表来自它依赖的 refraction-networking/utls 的 ClientHelloID 枚举（传递依赖，不单独致谢） |
| WebSpace | theoden8 | MIT | 每站点容器：iOS 17+ 的 WKWebsiteDataStore 隔离做法 |
| AiBrowserKit | NerdSnipe-Inc | MIT | SwiftUI + WKWebView 浏览器组件、页面加载时注入隐身脚本 |
| Spider | spider-rs | MIT | 指纹与隐身脚本的生成方法：显卡、视口、分级隐身 |
| Kuri | justrach | — | 隐身补丁：隐藏 webdriver、WebGL / Canvas / 音频指纹处理 |
| Hiddify | hiddify | GPL-3.0 | 订阅导入：sing-box / V2Ray / Clash 三种格式、自动更新、按延迟选节点 |
| Xray-core | XTLS | MPL-2.0 | VLESS / VMess / Reality 协议：订阅里的 V2Ray 类节点就靠它解析，Reality 节点现在真的按 Reality 握手（utls 指纹 + reality 公钥），不是普通 TLS |
| v2rayNG | 2dust | GPL-3.0 | 订阅导入与节点列表格式，V2Ray JSON 的对齐标准；测速先 TCP 探活（1 秒，连不上直接标死、不启动内核），再测完整路径——我们测速就是这个顺序 |
| Onion Browser | OnionBrowser | — | 每个会话单独走 WKWebView 代理，这就是每空间代理的原型 |
| Hexacon | gautier-gdx | MIT | Apple Watch 式蜂窝布局：UIScrollView + 位置只算一次 + 滚动时只改 transform，卡顿就是这么修好的 |
| WatchSpringboard 原型 | lmmenge | — | 蜂窝主屏的原始原型：图标按环形排布、中心放大、拖动平移，transform 不触发布局 |
| Persona Studio | TechQaiser | MIT | 随机指纹：先选真实机型原型，再取一整套互相吻合的参数，绝不逐项随机拼 |
| Donut Browser | zhom | AGPL-3.0 | 每个浏览器档案独立：头像、名字、指纹、代理在创建档案时一次定好 |
| Sub-Store | sub-store-org | AGPL-3.0 | 订阅管理：只在 HTTPS 下拉取、失败不清空旧节点、订阅存在 App 这一层 |
| subconverter | tindy2013 | GPL-3.0 | 订阅格式转换：先按内容猜格式，再按格式解析 Clash YAML / sing-box JSON / 节点列表 |
| Fingerprint Suite | apify | Apache-2.0 | 指纹生成器：用真实浏览器指纹数据集，一次取一整套互相吻合的属性，不逐项随机拼；注入引擎（utils.js）：原型 getter 用 Proxy 包装、toString 伪装成原生、错误栈清理——我们注入脚本就是按它写的 |
| Camoufox | daijro | MPL-2.0 | 反检测浏览器：指纹来自真实浏览器数据，机型、屏幕、UA、内存成套出现；一致性规则（identity_seed 固定、屏幕取真机、不改 innerWidth / devicePixelRatio）——我们指纹生成和注入都按它来 |
| camoucore | CamouBrowser | — | Camoufox 的新版启动器：指纹预设和一致性规则（fpgen）的出处，机型、屏幕、核心数成套取的算法就是它 |
| puppeteer-extra | berstend | MIT | 隐身补丁清单（stealth 插件）：隐藏 webdriver、修补 chrome 运行时；_utils 的手法（getter 用 Proxy、原生 toString、错误栈清理）——我们注入脚本的手法就是它，只是不抄它的值（没有 chrome.*、没有假 Chrome 插件） |
| arkenfox user.js | arkenfox | MIT | Firefox 隐私加固清单：屏蔽 WebRTC、DNS 走代理、抗指纹追踪——我们安全清单的对照表。另：清掉 window.name 防跨站泄漏（Chameleon 的做法，折进这一条） |
| Floorp | Floorp-Projects | MPL-2.0 | 工作区（Workspaces）：一个浏览器里多个互相隔离的工作区，界面排版的参考 |
| Zen Browser | zen-browser | MPL-2.0 | 简洁界面排版：紧凑的浏览器栏、工作区切换、竖排标签的布局做法 |
| Helium | JadenGeller | MIT | 悬浮的极简浏览器：只留地址栏和内容，别的都收进菜单——我们主界面的排版思路 |
| Mullvad Browser | mullvad | — | 统一指纹思路（Tor 式：所有人一个指纹）：我们对比过，最后选了“真实机型整套取指纹”的做法 |
| sing-box for Apple | SagerNet | — | 进程内内核的接法：CommandServer + PlatformInterface 在主进程里跑（不用隧道扩展），我们的 CoreManager 和 CorePlatformInterface 就是按它精简的；测速也是它的做法：不自己在 Swift 里发请求，读内核 urltest 的结果（Clash API /delay） |
| Presidio | microsoft | MIT | 以后：发给 AI 之前先脱敏——名字、电话、地址这些隐私先检测、打码再发 |
| Guardrails AI | guardrails-ai | Apache-2.0 | 以后：给 AI 的回答加护栏——校验、拦截不合规的内容再显示 |
| Brave iOS | brave | MPL-2.0 | 指纹保护 + 追踪拦截：打开链接前去掉 utm_*/fbclid/gclid 这些追踪参数，就是按 Brave 的做法做的 |
| Brave Core | brave | MPL-2.0 | 扰动（farbling）模型：Canvas 只动一个颜色通道的一位、音频只乘 0.99-1.00、屏幕只垫 0-8 像素，同一个身份每次都一样；iOS 上就是 WKUserScript 注入——我们注入脚本的投递方式就是它 |
| uBlock Origin | gorhill | GPL-3.0 | 拦截规则清单：内核里追踪域名黑名单的思路和清单来源 |
| DuckDuckGo 浏览器 | duckduckgo | Apache-2.0 | 一键清除（Fire Button）：菜单里“清除这个空间的浏览数据”就是它；还有 GPC 信号和追踪拦截 |
| Firefox | mozilla-firefox | — | Tor Uplift 的反指纹做法：letterboxing（窗口尺寸取整，不暴露真实屏幕尺寸）、resistFingerprinting——我们指纹一致性设计的对照 |
| Firefox iOS | mozilla-mobile | MPL-2.0 | Total Cookie Protection（按站点隔离 Cookie）：一个空间里不同网站的 Cookie 也不该互通，我们的空间隔离就是这个思路 |
| Vanadium | GrapheneOS | — | 硬化清单：JIT 默认关、按站点隔离、WebView 加固——我们安全清单的对照表 |
| Bromite | bromite | GPL-3.0 | Chromium 分叉的指纹缓解 + 广告拦截：哪些指纹项最容易暴露，是按它整理的 |
| Privacy Badger | EFForg | — | 追踪器拦截：看谁在跨站跟踪你，跨站的就拦——我们内核黑名单的思路 |
| AdGuard Filters | AdguardTeam | GPL-3.0 | 拦截规则清单：内核里追踪域名黑名单的主要来源 |
| EasyList | EasyList | — | EasyList / EasyPrivacy：拦截规则清单，内核黑名单的另一个来源 |
| hagezi DNS 黑名单 | hagezi | GPL-3.0 | DNS 黑名单：内核 DNS 拦截的来源，哪些域名根本不该解析 |
| ungoogled-chromium | ungoogled-software | BSD-3-Clause | 去 Google 化对照：我们的浏览器不连 Google 服务（DNS 用 1.1.1.1，测速用 Firefox 的检测地址） |
| AnyTLS | anytls | — | AnyTLS 协议本身（参考实现）：TLS 代理协议，防 TLS-in-TLS 指纹；订阅里的 AnyTLS 节点就靠它，sing-box 1.11+ 原生出站 |
| Tunl | dbelokursky | Apache-2.0 | Reality 补丁（patches/reality-xray.patch）的思路：客户端版本号改报 26.3.27、认证密钥用混合 share 里的 MlkemEcdhe 兜底；我们按 sing-box 1.14.7 重写了这两处，版本号取了 Hiddify 的 26.10.17 |
| Hiddify 核心 | hiddify | GPL-3.0 | Reality 客户端自报版本号 26.10.17：新版 Xray 服务器的 minClientVer 会拒掉旧版本号的客户端；混合 key_share 的做法和文档 |
| LxBox | Leadaxe | GPL-3.0 | 缓存文件锁重试（CacheDbLockRetry）：启动失败报 initialize cache-file 超时时，删掉这台服务自己的 cache.db 再重试一次（CoreManager.reloadService） |
| sing-box for Android | SagerNet | GPL-3.0 | libbox 的正确生命周期：一个 CommandServer 只建一次、切换只换配置；关要排队，等关完再开新服务（CoreManager 的 awaitable close） |
| Tangram | sonnyp | GPL-3.0 | “保存并进入”的做法：没有主页浏览器，新建空间保存完直接进这个空间自己的浏览器，主页只用来切换空间 |
| CreepJS | abrahamjuliot | MIT | 反指纹检测的 21 项清单（Canvas、WebGL、音频、字体、时区……），拿来验收指纹注入有没有破绽（docs/ANTIDETECT.md）；只用它官方的 GitHub Pages 测试页 |
| FingerprintJS | fingerprintjs | MIT | 浏览器指纹信号全清单，逐项核对指纹注入覆盖了哪些、漏了哪些（docs/ANTIDETECT.md） |

## 蜂窝布局算法与性能

Apple Watch 主屏的蜂窝不是普通网格，是六边形坐标系布局：

- 坐标系：axial / cube 坐标（q, r, s，q + r + s = 0），方法见
  Amit Patel 的《六边形网格指南》（redblobgames.com/grids/hexagons），
  Kodeco《SwiftUI Animations》第 10 章也是按这个方法复刻手表蜂窝的。
- 排布：图标按环一圈圈往外排——中心 1 个，第一环 6 个，第二环 12 个……；
  屏幕坐标 x = spacing × (q + r/2)，y = spacing × (√3/2 × r)。
- 交互：整个蜂窝可拖动平移、可双指缩放；离屏幕中心越近的图标越大，
  和手表上转表冠缩放的手感一样。点头像放大看详情。
- 实现参考：Hexacon（gautier-gdx/Hexacon，MIT）、WatchSpringboard 原型
  （lmmenge/WatchSpringboard-Prototype），以及 stepinto.vision Lab 067 的
  SwiftUI 自定义 HoneycombLayout。

## 为什么上一版蜂窝非常卡

上一版是纯 SwiftUI：拖动、缩放时每一帧都改 @State，整棵视图树重新布局——
14 个 AsyncImage 按钮重新算位置、重新画阴影，每帧都来一遍。
阴影 + 每帧布局是已知的卡顿组合。

这一版直接按 Hexacon 和 WatchSpringboard 原型的做法写（UIScrollView 包装）：
位置只算一次写死成 view.center；滚动、缩放只改每个图标的
CGAffineTransform（transform 不触发布局）；缩放用 UIScrollView 自带的
双指缩放（硬件加速）；头像只下载一次缓存在内存里；图标上没有任何阴影，
只有描边。Hexacon 的 `transformView` 是关键：离屏幕边缘越近图标越小，
缩放曲线是 1 - (1 - t)²（缓出），边缘最小 0.55。

## 调研资料（不进蜂窝，只记在这里）

- **Psylo / Mysk（mysk.blog，2026 年 8 月）：** 三个 WebKit 功能会绕过
  `WKWebsiteDataStore.proxyConfigurations`——DNS 预取（iOS 26）、
  WebAuthn 关联源请求（iOS 18）、WebTransport（iOS 26.4）。
  Psylo 1.3.1 的修法是拦截 dns-prefetch、默认关掉 WebTransport 和 WebAuthn。
  在 `leaks.psylo.app` 测试。苹果在 iOS 26.6.1 的 Safari 里修了，
  但修法不覆盖用同一接口的其他浏览器，所以 App 自己也要做。
  dns-prefetch 这一项我们已经做了（WebViewFactory 里的注入脚本，
  页面加载前删 `<link rel="dns-prefetch">`，动态加的也盯着删）；
  WebTransport / WebAuthn 在 v0.3.8 也堵上了（注入脚本里删掉 +
  拒绝，见 `docs/ANTIDETECT.md`）。
- **Streisand / Shadowrocket / Stash / V2Box：** iOS 订阅导入客户端。
  Streisand 是开源的；Shadowrocket、Stash、V2Box 是闭源的，
  只拿来对照行为，不算引用代码。
- **其他只对比过的项目**（NeoClash、ClashHelen、ProjectClash/Clash、Swihomo、
  Queqiao、Nexus、WireGuard、Outline、Mullvad、MusK 分支、BotArk、Qwave、
  Browser3、Persona Studio、Donut Browser、muse-cli、muse-ai-api、Chatty）：
  在 `docs/PROXY.md` 的对比表里有记录，蜂窝里不放。

GPL/AGPL 组件（sing-box 等）以独立的 sidecar 或内嵌框架使用，
不直接链接进 App 二进制；许可证和源码链接在这里和 App 内都保留。
（mihomo 的许可证我们之前写错成 GPL-3.0，2026-12-03 经 GitHub API
核实是 MIT，已订正。）

## 打包说明

构建本身是未签名的，不上架：`scripts/build-ios-ipa.sh` 用
`CODE_SIGNING_ALLOWED=NO` 归档，把 `Payload/*.app` 打包成
`MuseSpaces-unsigned.ipa`；用户用自己的工具签名。
每空间 TUN / Packet Tunnel 需要 `packet-tunnel-provider` 权限，
免费自签名给不了，所以 v0.2 仍走每空间 HTTP/SOCKS 代理，
不走系统 TUN。
