# Per-Space proxy: subscription import, no system TUN

> 本文件里的“别的项目是怎么做的”对比表是调研资料，不是致谢。
> 致谢只收录真正用到的项目，见 `docs/CREDITS.md`。
>
> 订阅导入的位置：只在设置 → 代理订阅里导入（`SubscriptionStore`，
> App 这一层）。新建空间时直接从订阅里挑节点，
> 不用每个空间自己再导一次。解析在 `SubscriptionParser.swift`：
> Clash YAML 子集、sing-box JSON、base64 节点列表。

## Short answer

Yes. Importing a subscription and giving each Space its own
browser-independent proxy works on iOS, and it does **not** need a system
VPN / TUN. The mechanism is public, per-Space, and already used by every
proxy browser on iOS.

## The mechanism (verified, not assumed)

- **iOS 17+:** `WKWebsiteDataStore.proxyConfigurations` is a public API
  (`[Network.ProxyConfiguration]`, Apple docs). Each Space already owns
  its own `WKWebsiteDataStore(forIdentifier:)` — so each Space gets its
  own proxy configuration on its own store. HTTP CONNECT via
  `ProxyConfiguration(httpCONNECTProxy:tlsOptions:)`, SOCKS5 via
  `ProxyConfiguration(socksv5Proxy:)`, credentials via `applyCredential`.
- **The ldjx7 original does exactly this on macOS:** `platform.rs`
  calls `setProxyConfigurations:` on the account's data store with an
  `nw_proxy_config_create_http_connect` config and
  `failover_allowed = false`. iOS has the same API; the Swift code in
  `Sources/Services/ProxyManager.swift` is the direct port.
- **Per-account local bridge (ldjx7 `proxy_bridge.rs`):** each account
  gets a local listener on `127.0.0.1:0` (random port). HTTP proxies with
  auth and SOCKS5 upstreams are bridged through it; plain HTTP CONNECT
  nodes are used directly. One node is pinned per account by hashing the
  account UUID; failover only after 2 failures, then a 60s cooldown.
  We copy that pinning rule — a node that hops on every failure changes
  the egress IP mid-session.

## How the other projects do it

| Project | What it does |
|---|---|
| Hiddify | sing-box core; imports sing-box / V2Ray / Clash / Clash Meta subscriptions, auto-update, latency-based node pick, TUN mode |
| Streisand | Free iOS V2Ray-class client; subscription URL / QR / clipboard import, VLESS / VMess / Trojan / SS / Hysteria2 |
| sing-box (SFI) | Official iOS client; `sing-box://import-remote-profile?url=` deep link, libbox core, NetworkExtension tunnel |
| Clash / ClashHelen / NeoClash / Swihomo | mihomo core; subscription (Clash YAML) import, proxy groups (url-test / fallback / load-balance), PacketTunnelProvider |
| Shadowrocket / Stash / V2Box | Closed-source iOS clients; same subscription-import flow (paste URL → node list → pick node → connect). Behaviour reference only, not credited code |
| Onion Browser | iOS Tor browser; WKWebView proxy per session, the pattern Psylo's leak research was tested against |
| WireGuard (iOS) | Per-server WireGuard tunnel via NetworkExtension; the system-TUN alternative when a whole-device tunnel is wanted |
| Outline | Shadowsocks per-server VPN; one server = one tunnel profile |
| Mullvad (iOS) | WireGuard client, kill switch, no-logging; the safety bar for a tunnel client |
| WebSpace | Per-site containers; proxy fan-out across container sessions on Linux, `WKWebsiteDataStore` per container on iOS |
| Psylo (research) | Per-tab isolated sessions, each silo routed through its own proxy; found the three WebKit proxy-bypass leaks below |

## Subscription import (v0.2)

1. Paste a subscription URL (Clash YAML, sing-box JSON, or base64 node
   list) or scan its QR code. HTTPS only — an `http://` subscription
   is refused, because the URL carries a token.
2. Fetch once, parse nodes, store encrypted (Keychain + AES-GCM).
   The subscription URL is a secret: never logged, never synced in a
   bundle with cookies, never pasted into a chat.
3. Auto-update on a schedule (default 12h). A failed update keeps the
   cached nodes — one failed pull never cuts the connection.
4. Latency-test nodes before assigning one; assign the
   pinned node per Space and keep it pinned.
   现在的做法（`SpeedTester.swift` + `CoreManager.testNode`）：
   协议节点测的是走内核的完整路径——共用一个测速服务（固定 18100 端口），
   测哪个节点就重载哪个节点的配置，发一个 HTTP 请求穿过去，
   看整条路通不通、延迟多少；HTTP / SOCKS5 节点是 TCP 直连节点服务器
   host:port 测。长按订阅测全部节点（协议节点一个一个测，不并行；
   HTTP / SOCKS5 可以并行），长按节点单独测它。
   失败要写得出原因（内核哪一步失败 / 节点不通 / 超时），
   直接显示在节点旁边。
5. **导入要数得清，不能悄悄丢节点（2026-12-03 的教训）**：
   Ling 的订阅 49 个节点只导进来 14 个——剩下的 35 个 AnyTLS，
   解析器不认这个协议，整份订阅又是 Clash 流式写法
   （`- { name: ..., type: ..., ... }` 一行一个），解析器只认块式，
   两边一叠加，35 个节点悄悄没了，界面上一点痕迹没有。
   现在：解析器会 Clash 流式写法，也认 AnyTLS
   （Clash `type: anytls`、sing-box JSON `type: "anytls"`、
   `anytls://password@host:port/?sni=...&insecure=1#name` 链接），
   订阅里写了 `skip-cert-verify` 的节点，TLS 里带上 `insecure`。
   认出来但用不上的节点（比如协议暂不支持）不丢掉，
   记在订阅的 `skipped` 里：导入时写“导入 N 个节点，跳过 M 个”，
   订阅详情里列出名字和原因。**订阅有多少节点，界面上就要有多少交代。**
6. **新建空间先校验（v0.3.2）**：点“创建并进入”之前，
   `SpaceValidator` 先跑三步——指纹一致性、节点连通
   （走内核的完整路径，就是测速那条路）、AI 首页可达
   （这个空间自己的 AI 首页，走这个节点能不能打开）。
   全通过才创建并进浏览器；哪一步不过，写清原因，停在表单里。
   做法参考 ldjx7 原来那套：加账号之前先检查会话，不通就不建。

## What needs a core, and what does not

- **No core:** plain HTTP CONNECT and SOCKS5 nodes. The data
  store points straight at the node.
- **In-process core (v0.3, done):** VMess / VLESS / Trojan /
  Shadowsocks / **AnyTLS**. The core is sing-box's libbox, running
  **in-process** and listening on a per-Space local port
  (127.0.0.1:18001, 18002, …). iOS cannot launch a mihomo sidecar as a
  child process — NeoClash and Swihomo document the same limit.
  Such nodes are never silently downgraded to a direct connection.
  Full write-up: `docs/CORE.md`.
  AnyTLS（anytls/anytls-go）是 TLS 代理协议，防 TLS-in-TLS 指纹；
  sing-box 1.11+ 原生出站，不用额外编译参数，所以包没变大。
- **Still needs work:** Hysteria / TUIC, and VLESS Reality.
  Those nodes are parsed but will fail the health check and stay
  offline — never direct.

## TUN vs per-Space proxy

| | Per-Space proxy (this app) | System TUN / Packet Tunnel |
|---|---|---|
| Scope | Only this app's WebViews, per Space | Whole device, all apps |
| iOS entitlement | None — public `proxyConfigurations` API | `packet-tunnel-provider`, explicit App ID + provisioning profile |
| Simultaneous Spaces | One active Space at a time; each store keeps its own config | One tunnel at a time (Queqiao documents this iOS limit) |
| Other apps leak? | No — they never touch the proxy | They all go through the tunnel |
| Signing | Works with any self-sign | Needs a certificate that carries the entitlement |

The app is a browser, not a system VPN, so per-Space proxy is the
right scope: only Muse traffic leaves through the Space's node, and
the user's other apps are untouched.

## Safety checklist (must hold before v0.2 ships)

对照表：arkenfox/user.js（Firefox 隐私加固清单）——屏蔽 WebRTC、
DNS 走代理、抗指纹追踪，我们这一条条对着它检查。

- 代理默认是关的：`Space.proxyEnabled` 默认 false，没选节点就是关的，
  开关在菜单里；关了这个空间就离线，不会直连。
  换空间、开关代理时，浏览器按代理签名重新配代理、重建 WebView
  （之前 `.task` 没有 id，换空间时不重新配代理，是个真 bug，已修）。
- Fail-closed: no proxy, or a failed health check, means offline.
  The WebView is never created with `proxyConfigurations = []`.
  `failover_allowed = false`, like the original.
- DNS through the proxy: HTTP CONNECT tunnels DNS to the proxy;
  SOCKS5 uses remote DNS (`socks5h` behaviour). Never resolve
  `muse.ai` on the device DNS and then connect via the proxy.
- WebRTC blocked, always — a local-IP leak defeats the proxy.
- Leak mitigations from Psylo 1.3.1 (Mysk, Aug 2026): three WebKit
  features bypass `proxyConfigurations` — DNS prefetching (iOS 26),
  WebAuthn Related Origin Requests (iOS 18), WebTransport (iOS 26.4).
  已做：`dns-prefetch` 在加载前删、动态加的也盯着删
  （`WebViewFactory.addPrivacyScripts`，WKUserScript 注入，
  2026-12-03 v0.3.1）。
  还没法做：WebTransport / WebAuthn 公开 API 关不掉，留到 v0.2。
  Test every Space at `leaks.psylo.app` before calling it safe.
  Apple fixed the leaks in Safari in iOS 26.6.1, but the fix does not
  extend to other browsers using the same API — so the app must
  mitigate them itself.
- Fail visibly, not silently: health check and speed test return a
  reason, not just a Bool. A silent "超时" cost a whole evening of
  debugging in v0.3 (the DNS config bug, see `docs/CORE.md`).
- Fingerprint coherence: node country, timezone, language and UA must
  agree per Space. A US node + Shanghai timezone is worse than no
  proxy at all.
- No telemetry, no proxy logs, no node credentials in logs or crash
  reports. Subscription tokens are rotated (reissue link) if leaked.
- One Space active at a time. Switching Spaces rebuilds the WebView
  on the new store; existing connections keep their old route, so the
  old WebView is destroyed before the new one loads.

## v0.3.12：编辑保存端口错位 + DNS 两条路（2026-12-03 真机）

v0.3.11 之后 Ling 还是进不去：编辑保存后浏览器一直黑屏，muse.ai 从来
没加载出来；校验“AI 首页可达”报“连不上节点服务器”，节点连通却是 ✓ 269ms。
三路研究（代码路径 / 网络 / 配置审计）找到四个原因：

1. **端口错位（App 的真 bug，头号原因）**。`SpaceStore.proxyConfig` 用
   `18001 + spaceIndex` 算本地监听口。编辑表单传的是 `store.spaces.count`
   （空间总数），`applyProxy` 传的是真实下标——一个空间时，保存下来是
   18002，apply 是 18001。保存时两个任务并发各做一次“起内核 + 配代理”，
   数据仓库可能指向一个没人监听的端口，WebView 一直黑着，还不报错。
   修法：编辑用真实下标；删掉 performSave 里那个多余的 applyProxy 任务
   （switchTo → BrowserView.task 已经会做同一件事）；proxySignature 加上
   localPort（自愈）；apply 健康检查失败时恢复旧的 proxyConfigurations。
2. **校验和浏览器走的不是同一条 DNS**。校验走测速服务 + 本地系统 DNS，
   浏览器走空间服务 + DoH。muse.ai 在 Meta 自己的网络（AS32934），不在
   Cloudflare 后面。修法：两个配置的 dns 块都加 rules——AI 首页域名强制
   走代理 DoH；空间配置 final 由 proxy-dns 改成 local-dns（有的节点到
   1.1.1.1 不通，DoH 一死浏览器全黑）。代价：普通域名 DNS 查询运营商
   能看到，AI 域名还走代理 DoH。
3. **测速和校验抢一个测速服务，没加锁**。修法：`CoreManager.withTestService`
   互斥锁，校验把 testNode + 首页检查整段包进来。
4. **报错文案误导**。“连不上节点服务器”（-1004）经内核时真正的意思是
   “节点连不上 muse.ai”。修法：.local + -1004 时报“代理连不上 muse.ai”。

另外：就算网络层完全修通，登录还可能撞上 Meta 的地区限制（中国不在
上线国家，日本是已上线的）——“能打开页面 ≠ 能登录使用”。

## v0.3.13：登录/聊天域名也要走代理 DoH

登录不是 muse.ai 一个站的事。首页能开、点“继续”却“无法连接”：
登录页在 auth.muse.ai（muse.ai 的子域名，已覆盖），但聊天要连
metaaivm.com（wss://hatch.metaaivm.com/v1/noise 和每个 VM 的
wss://<vm_id>.metaaivm.com），账号验证可能用到 facebook.com /
meta.com（accountscenter.meta.com）/ fbcdn.net / instagram.com。
这些全是 Meta 所有、全在 AS32934（Google DoH 实测 2026-12-03）。
v0.3.12 把 final 改成本地 DNS 后，它们走系统 DNS——国内运营商
对 facebook.com / instagram.com / meta.com 的答案是污染的
（graph.facebook.com 本地解析返回假的 198.18.211.230），
登录/聊天就会“无法连接”，而且换节点也没用（所有节点共用
同一份配置、同一条本地 DNS 规则）——正好是 Ling 说的
“不分代理节点都无法连接”。
修法：`SingBoxConfig.metaAuthSuffixes`，dns.rules 再加一条，
metaaivm.com / facebook.com / meta.com / fbcdn.net / instagram.com
强制走代理 DoH（proxy-dns）。和黑名单不冲突：黑名单拒的是
facebook.net / connect.facebook.net（追踪 SDK），这里放的是
facebook.com / fbcdn.net（登录和静态资源）。
本地验证：新 rules 的配置 `sing-box check` 过、`run` 起 18001 监听正常。
注意区分：“无法连接”是网络层错误；Meta 的政策拦截（等候名单
“Muse isn't available in your country”、账号断开“We disconnected Muse”）
都渲染成能读的页面，不是“无法连接”。

## v0.3.14：DNS 泄漏修复——浏览域名全部走代理 DoH

v0.3.13 只补了 Meta 域名，但漏了更大的口子：`final` 还是
local-dns，普通域名（比如 leaks.psylo.app）走手机自己的系统 DNS。
Ling 真机一测：DNS 解析器直接显示中国移动（36.158.x.x），
IP 也显示中国移动广东——安全根本不过关。
修法：空间配置（浏览）的 `final` 改回 proxy-dns，所有浏览域名
都走代理里的 DoH，运营商看不到访问了哪些域名；测速配置
保持 local-dns（只解析探测域名和节点域名，要快和稳）。
这是隐私优先的取舍：节点到不了 1.1.1.1，校验和健康检查会直接
失败、空间显示离线（fail-closed，有明确报错），而不是悄悄泄漏；
换个能到 DoH 的节点就能用。v0.3.12 当初改 final 是怕“全黑屏”，
但黑屏的主因其实是端口竞争（已修），DNS 泄漏的代价更大。
DNS 预取也补了一道：WebKit 的 `<link rel="dns-prefetch">`
会绕过代理直接解析（Mysk / Psylo 2026-08 的三件套之一），
光删 link 标签不够（解析 <head> 时可能已经预取了），
现在再注入 `<meta http-equiv="x-dns-prefetch-control" content="off">`
（document start，全帧），告诉浏览器根本不要预取。
公开 API 里没有真正的预取总开关，这是能做的上限；
只有系统级隧道能彻底堵住它。
本地验证：final=proxy-dns + 两条 rules 的配置 `sing-box check`
过、`run` 起 18001 监听正常。

## v0.3.15：代理开了还直连——WebKit 连接池复用 bug

v0.3.14 只修了 DNS，但 Ling 真机证明问题更大：代理开关开着、
日本 SoftBank 节点，leaks.psylo.app 上 IP 还是中国移动广东
（111.55.102.6，她手机的真实 IP）。DNS 泄漏是 final=local-dns，
IP 直连不是——这是 WebView 的流量根本没走代理。
根因是 WebKit 的一个已确认 bug（Safari Technology Preview 256
才修，正式版 iOS 还没有）："Fixed WKWebsiteDataStore reusing its
connection pool after proxyConfigurations changes, which caused
requests to bypass the new proxy." 也就是 proxyConfigurations 改了
之后，WebKit 复用旧的连接池，新请求绕过新代理走老路。
只重建 WebView 不够——同一个 data store、同一个 processPool，
连接池还是那个旧的。修法：`WebViewFactory.makeWebView` 每次建
WebView 都用一个新的 `WKProcessPool`，等于换了一个全新的网络进程，
连接池是空的，第一次建连接就读当前这份 proxyConfigurations。
Cookie、登录态存在 data store 里（没换 data store），所以登录不会丢。
另外加了一道防线：`MuseWebView.makeUIView` 里读回 WebView 用的
数据仓库上的 proxyConfigurations，空的就显示本地错误页、
拒绝加载首页，宁可报错也绝不直连（v0.3.14 那道绑定 guard 的延续）。
注意：v0.3.14 的 DNS 修复（final=proxy-dns）也在这一版里，
Ling 不用单独装 v0.3.14，直接装 v0.3.15 就行。
验证方法：装上之后切一个日本节点，跑安全检测——IP 应该变成
日本节点的出口 IP，DNS 解析器应该变成 1.1.1.1（Cloudflare），
不再是中国移动。

## v0.3.16：v0.3.15 翻车——新 processPool 配不上代理 + 页面顶到状态栏

v0.3.15 的修法翻车了：Ling 装上之后浏览器直接显示白页
“代理没有配上”，muse.ai 打不开——而旧版本是能登录的。
教训：新 `WKProcessPool` 会让 WebKit 换一个数据仓库实例，
apply() 配的 proxyConfigurations 配不到这个 WebView 真正用的
实例上，读回来是空的，guard 就拦下了（guard 本身是对的，
它正确地发现了代理没配上；错的是 processPool 这个修法）。
修法：processPool 改回默认；改成在 `MuseWebView.makeUIView` 里
直接对 `webView.configuration.websiteDataStore` 再配一次代理——
forIdentifier: 拿到的实例和 WebView 用的实例可能不是同一个，
只在 apply() 里配可能配不到；直接配到 WebView 真正用的实例上，
保证这个 WebView 一定有代理。apply() 还是负责健康检查
（先测通再建 WebView），这里只补配。guard 保留：配完读回来
还是空的，就显示错误页、拒绝加载，绝不直连。
另外修了页面位置：WebView 是 ignoresSafeArea 全屏的，
顶栏（地址栏 + 头像）又是浮在网页上的玻璃条，页面顶部就从
屏幕最顶上开始算，Muse 的头像、标题会被状态栏和地址栏盖住
（2026-12-03 真机：登录成功之后头像跑到状态栏里去了）。
修法：`updateUIView` 里给 scrollView 设 `contentInset.top` =
safeAreaInsets.top + 62（状态栏 + 顶部留白 8 + 地址栏 44 +
进度条 2 + 空隙 8），页面内容从顶栏下面开始；往上滚的时候
内容还是会滑到玻璃条下面，玻璃浮在内容上的效果不变。
