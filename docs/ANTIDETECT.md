# 代理防检测：怎么做、做到哪、做不到哪

Ling 2026-12-03 问：代理在浏览器里安不安全，怎么不被发现、
更安全。这篇是那次研究的 condensed 版（完整报告在对话里，
两个研究员分别翻了测速和防检测的项目源码）。

## 结论先说

代理在浏览器里**相对安全，当且仅当所有东西都对得上**：
出口 IP 像住宅/手机、浏览器是真 iPhone 的 WebKit、
指纹（时区、语言、屏幕、显卡）和 IP 的国家、和真机硬件
都互相吻合。最危险的不是“用了代理”，而是**对不上**——
一个互相矛盾的值（比如德国 IP + UTC 时区，或者一个
真机造不出来的 iPhone 型号）比 plain 的真机更可疑。
我们的架构（每空间独立代理 + 固定一致的指纹 + DNS 走代理 +
失败就离线）是对的；v0.3.8 之前缺的是页面里的注入，
现在补上了（`FingerprintScript.swift`）。

## 对方怎么发现代理（按威胁从大到小）

分两个对手：**目标网站 / 反机器人**（看到出口 IP +
浏览器的 TLS + JS 指纹，看不到代理协议本身）和
**网络观察者 / 墙**（看到外层握手，只有这里 AnyTLS
和 VLESS+Reality 的区别才重要）。

1. **IP 声誉 + 滥用历史 + 共享**（ASN、MaxMind 的
   `is_hosting_provider` / `is_anonymous_vpn` /
   `is_residential_proxy`、已知黑名单、反向解析、共享历史）。
   机房 IP 一眼就被标出来；真住宅“家宽”很难标；
   手机/CGNAT 最难封（封了会误伤真用户）。Ling 订阅里
   的“家宽”+ 移动优化节点是当前设计里最大的一张牌。
   注意：多个空间共用一个节点 IP、或者这个 IP 以前有过
   滥用记录，照样会被标——和协议没关系。
2. **TLS JA4 + HTTP/2 和声称的浏览器对不上**（还没跑 JS，
   在边缘就被看到）。用 CONNECT / SOCKS 隧道时，目标网站
   看到的是 WebKit 自己的 ClientHello（真 Safari 家族的
   JA4，和 Safari UA 一致），不是代理协议的 TLS。这是
   WKWebView 天生的优势——改 JS 里的 UA 改不了它；
   反过来，Chrome 的 UA 配 Safari 的 JA4 就是矛盾。
3. **Canvas / WebGL / 音频硬件指纹**（包括同一台手机上
   跨空间的关联）。真硬件，改字符串、留真像素是自相矛盾；
   Cloudflare Turnstile 从 2026 年 5 月起会直接拒绝隐藏/
   随机化 WebGL 渲染器的浏览器。做法：指纹 = 真机，
   轻扰动、按空间固定，别乱改。
4. **跨信号一致性**（时区/语言 vs IP、平台 vs 触控/GPU、
   屏幕 vs 机型）。固定一致的指纹 + 注入解决软值（时区、
   语言、核心数）。语言必须跟 IP 国家/指纹走，不是设备
   语言——App 界面是中文，浏览器指纹必须按指纹走英文。
5. **DNS / WebRTC / IPv6 泄漏**（二元：漏一次就暴露真 IP）。
   DNS 走代理 + 失败就离线 + prefetch 剥离 + GPC，基本堵住了；
   WebRTC / WebTransport / WebAuthn 靠注入堵（部分），要在
   真机上验。IPv6：如果代理只走 IPv4、手机有 IPv6，
   直连 v6 的流量可能漏——每个空间要验。
6. **行为 / 自动化**（webdriver、无头、时序、鼠标/打字）。
   真人用真机本来就是安全的（`navigator.webdriver` 不存在，
   没有 CDP，免费）。如果以后上自动化，行为特征单独就能
   认出来（2026 年一项研究：行为特征 F1 0.9993，
   指纹单独只有 0.7969）。不要伪造鼠标移动——人工合成的
   轨迹本身就能被认出来。
7. **外层代理协议 vs 墙**（单独的模型：TLS-in-TLS、SNI/IP
   不匹配、主动探测）。AnyTLS（填充 + 流复用，防 TLS-in-TLS）
   和 VLESS+Reality+Vision 是对的工具，但填充是有上限的
   （Xue 等，USENIX Security 2024：随机填充和多层封装
   防不住 TLS-in-TLS；复用有帮助但“本质上有限”）。Reality
   借真网站的握手、把探测者转发给真诱饵站；残留的信号
   还有 SNI/IP 不匹配、`NewSessionTicket` 指纹。**原则上
   做不到完全不可检测**。

## 我们抄了谁（只列真正用到的）

| 项目 | 许可证 | 我们用了它什么 |
|---|---|---|
| apify/fingerprint-suite | Apache-2.0 | 注入引擎（utils.js）：原型 getter 用 Proxy 包装、`toString` 伪装成原生、错误栈清理；生成器：真实数据集一次取一整套。 |
| daijro/camoufox | MPL-2.0 | 一致性规则：字段互相推导（oscpu 从 platform 来、GPU 和屏幕/核心数成套）、`identity_seed` 固定、不改 innerWidth / devicePixelRatio。 |
| CamouBrowser/camoucore | — | Camoufox 新版启动器：指纹预设和 fpgen 一致性规则的出处。 |
| brave/brave-core | MPL-2.0 | 扰动（farbling）模型：Canvas 只动一个颜色通道的一位、音频只乘 0.99-1.00、屏幕只垫 0-8 像素，同一个身份每次都一样；iOS 上就是 WKUserScript 注入。 |
| berstend/puppeteer-extra | MIT | _utils 的手法（getter 用 Proxy、原生 toString、错误栈清理）——只抄手法，不抄它的值（没有 `chrome.*`、没有假 Chrome 插件、没有 `Google Inc.`、没有 `hardwareConcurrency: 4`）。 |
| Psylo | 闭源（只借策略） | WebTransport + WebAuthn + WebRTC 默认关，按空间开；每个空间的指纹和代理位置匹配。 |
| OnionBrowser/OnionBrowser | — | Lockdown 模式的思路（`WKWebpagePreferences.setLockdownModeEnabled:`，强选项，以后做）；App 内不走代理的请求都要过空间自己的代理、不做搜索建议。 |
| Tor / Mullvad Browser | 策略 | DNS 只走代理；禁预取/预连接/ping；不做 Safe Browsing / Google 查询；浏览器层不发遥测。 |
| XTLS/Xray-core、SagerNet/sing-box | MPL-2.0 / GPL-3.0 | VLESS+Reality+Vision（外层最强的选项）、AnyTLS。 |

## 指纹不匹配的强度排序（最强在前）

1. WebGL 渲染器 vs 声称的操作系统/GPU，Canvas 哈希 vs 渲染器。
2. TLS JA4 vs UA/平台。
3. UA/平台/maxTouchPoints/Client Hints 互相之间。
4. 时区 vs IP 地理位置。
5. 语言（请求头 + JS）vs IP 国家。
6. 屏幕/视口/DPR/核心数/内存 vs 声称的机型（联合分布）。
7. 音频/字体 vs 声称的操作系统。

**铁律：从真机出发取指纹，固定到每个空间，绝不凭空编一个
硬件造不出来的型号。逐项随机拼的指纹，每一项都有可能落在
真机集群之外。**

## 注入的边界（诚实地记）

- **Workers / Worklets 里注不进去**（WKWebView 公开 API
  的硬限制）——这是结构性的缺口，不假装修好了。
- **同一台手机上，所有空间的硬件指纹是一样的**
  （Canvas / WebGL / 音频）。空间之间隔离的是 Cookie /
  存储 / IP，不是硬件身份。只有换手机才能去掉这一项。
- **IP 历史/共享是机场的**：被标过的住宅 IP 还是被标，
  一个节点跨空间共用会把空间连起来。
- **TLS-in-TLS / 外层协议指纹**是有上限、不是能彻底
  解决的（见上面第 7 条）。
- **账号层面的关联**（同一个 Muse 账号、同样的登录行为、
  同样的 Cookie）会压过一切网络技巧。
- **JS 注入本身就是一个信号**——被改过的 getter、
  不原生的 `toString`、Worker 和主线程不一致。
  所以姿态是“像一个普通用户”，不是“像一个拼命想
  不被看见的硬化浏览器”。最强的姿态是：真 iPhone、
  真 Safari 家族的协议栈、一致的固定指纹、靠谱的
  住宅/手机 IP。

## 三个 WebKit 代理绕过漏洞（Mysk，2026-08-04）

都绕过 `WKWebsiteDataStore.proxyConfigurations`。
系统级 VPN（TUN）不受影响。

| 漏洞 | 从哪版起 | 漏什么 |
|---|---|---|
| DNS 预取（`<link rel="dns-prefetch">`） | iOS 26.0 | 域名用设备 DNS 解析；页面嵌一个每个访客唯一的域名，看查询从真网来。 |
| WebAuthn 相关源请求 | iOS 18.0 | 系统凭证服务直接请求 `https://<rpId>/.well-known/webauthn`；`mediation: "conditional"` 时不用用户点就触发；攻击者控制 rpId。 |
| WebTransport | iOS 26.4 | 直接走 HTTP/3 over QUIC，从不走会话代理。 |

Psylo 1.3.1 的做法：拦 dns-prefetch、默认关 WebTransport
和 WebAuthn，按空间可开。Onion Browser 3.4.1：修了 DNS
预取泄漏；Lockdown 模式是按主机设置的（默认开），能关
WebTransport。我们的做法：dns-prefetch 靠注入脚本剥离
（尽力而为——WebKit 在脚本跑起来之前解析 `<head>` 时
可能已经触发了预取，公开 API 里没有真开关）；
WebTransport / WebAuthn 靠 JS 垫片（删掉 + 拒绝），
Muse 登录用不上；Lockdown 模式是以后做的强选项
（`WKWebpagePreferences.setLockdownModeEnabled:`）。

注意：苹果在 iOS 26.6.1 / macOS 26.6.2 里修了这些漏洞，
**但只修了 Safari / iCloud 专用代理**（CVE-2026-65352、
CVE-2026-65355）。按 Mysk 的说法，修复“不延伸到依赖
同一套代理配置 API 的其他浏览器”。**不要以为升了系统
就修好了 Muse Spaces。**

## 自查

每次改完防检测的东西、或者 iOS 大版本更新后，都在空间里
点菜单 → 安全检测（leaks.psylo.app），再看 browserleaks.com /
ipleak.net。HSTS / TLS 会话恢复在多个 `WKWebsiteDataStore`
之间是不是隔离的，还没验证过——在真机上测了再写结论。

## 验收清单：CreepJS 21 项（v0.3.11）

CreepJS（abrahamjuliot/creepjs）是评反指纹浏览器的尺子——
它测 puppeteer-extra、JShelter、Trace、Chameleon、Brave、Tor。
下面是它的 21 项检测，逐项写我们覆盖了没有。
注意：只用它官方的 GitHub Pages 测试页
（abrahamjuliot.github.io/creepjs），别的 .org/.com 域名
是冒充的蜜罐，会偷指纹数据，菜单里只链官方地址。

| # | 检测项 | 状态（v0.3.11） |
|---|---|---|
| 1 | Canvas | 未做——Brave 的 farbling 模型是下一步（Canvas 只动一个颜色通道的一位）；现在注入不碰 Canvas |
| 2 | WebGL | 已覆盖——厂商/渲染器两个字符串固定成指纹里的值（37445/37446） |
| 3 | GPU 参数/型号 | 已覆盖——同上，WebGL 参数只改这两个字符串 |
| 4 | Audio | 未做——AudioContext 指纹没处理，是已知缺口 |
| 5 | Fonts | 未做——字体枚举没处理 |
| 6 | Voices | 未做——speechSynthesis 声音列表没处理 |
| 7 | Screen | 已覆盖——尺寸、可用尺寸、色深、像素深度都取固定指纹 |
| 8 | Timezone | 已覆盖——Intl + Date 的时区都按代理国家，夏令时也对 |
| 9 | Device-of-Timezone | 已覆盖——时区和代理国家一致才放行（SpaceValidator 指纹一致性） |
| 10 | Math | 未做——Math 函数是引擎确定的，没动 |
| 11 | DomRect | 未做 |
| 12 | SVG | 未做 |
| 13 | Emoji | 未做 |
| 14 | MimeTypes | 已覆盖——Safari 本来就没有插件/MimeTypes，读出来是空的 |
| 15 | Resistance（已知套路） | 已知——删东西本身会被识破（JShelter 的经验）：WebRTC/WebTransport/WebAuthn 是删掉的，CreepJS 的 lie-detection 会标出来；下一步按 Brave/JShelter 的做法改成每空间种子的“小谎言”加扰 |
| 16 | Navigator（UA/平台/语言） | 已覆盖——UA、platform、language(s) 都按固定指纹 |
| 17 | hardwareConcurrency | 已覆盖——按机型固定值 |
| 18 | deviceMemory | 不适用——Safari 里根本不存在这个属性 |
| 19 | maxTouchPoints | 已覆盖——固定 5 |
| 20 | window.name | 已覆盖——清掉并锁成空串（v0.3.11） |
| 21 | WebRTC / WebTransport / WebAuthn | 已覆盖——默认堵死（删掉或换成抛错的桩） |

## 验收清单：FingerprintJS 熵源（v0.3.11）

FingerprintJS（fingerprintjs/fingerprintjs）是攻击者的视角——
它看什么，我们就得盖住什么。下面是它 `src/sources/` 下的
熵源，逐项写覆盖情况。两个已知缺口：`audio_base_latency` 和
`font_preferences`，注入目前都不处理。

| 熵源 | 状态（v0.3.11） |
|---|---|
| canvas | 未做（见上表第 1 项） |
| webgl | 已覆盖（厂商/渲染器） |
| audio | 未做 |
| audio_base_latency | 未做——已知缺口 |
| fonts | 未做 |
| font_preferences | 未做——已知缺口 |
| screen_resolution | 已覆盖 |
| screen_frame | 已覆盖（avail 尺寸同屏） |
| timezone | 已覆盖 |
| hardware_concurrency | 已覆盖 |
| device_memory | 不适用（Safari 没有） |
| touch_support | 已覆盖（maxTouchPoints 固定 5） |
| languages | 已覆盖（固定 en-US） |
| platform | 已覆盖 |
| vendor | 已覆盖（UA 里固定） |
| vendor_flavors | 不适用（Safari 没有） |
| math | 未做 |
| plugins | 不适用（Safari 没有插件） |
| dom_blockers | 未做——拦截器本身会被探测到（uBlock 那套在内核黑名单里，不在这里） |
| hdr | 未做 |
| color_gamut | 未做 |
| date_time_locale | 已覆盖（Intl locale 按语言） |
