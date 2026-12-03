> **版本说明（v0.3.17）：** 本文包含早期界面和兼容性设计记录。当前产品原则以 `docs/PRODUCT_PRINCIPLES.md` 为准：iOS 26+、主页面只保留空间头像、原生 Liquid Glass；不要按本文旧版地址栏/多功能菜单描述恢复 UI。

# 架构 — Muse Spaces iOS（v0.1 框架）

## 目标
浏览器，不是群聊。一个空间 = 一个人 = 一个 AI 的完整浏览器。
最轻 + 最安全，切换要快，iOS 26 + 液态玻璃。
不只 Muse：Muse、ChatGPT、Claude、Grok，或者用户自己填的网址，
哪个 AI 都是一个网页，登录官网就能聊。

## 界面语言和浏览器语言是两回事
- **App 界面是中文**：按钮、设置、致谢、报错提示全是中文。
- **浏览器是英文**：每个空间的指纹固定为 en-US（语言、时区 America/New_York、
  UA），这是防指纹关联需要的；界面改成中文不影响浏览器，
  浏览器改成中文反而会让指纹和节点国家对不上。

## 主界面：所有功能都在右上角
- 一进来就是当前空间的完整浏览器，没有底部栏，没有标签栏。
- 排版思路来自 Helium（只留地址栏和内容，别的都收进菜单）、
  Zen Browser（紧凑的浏览器栏、工作区切换）、Floorp（工作区切换的
  布局）：主界面上除了悬浮地址栏和右上角头像，什么都不留。
- 顶部：悬浮玻璃地址栏（可输入网址、进度条）+ 右上角一个圆形
  液态玻璃头像按钮（当前空间的头像）。
- **长按头像**（点按也行）弹出玻璃菜单：一块浮在网页内容之上的
  液态玻璃面板，里面是：浏览器（后退 / 前进 / 刷新）→ 空间
  （切换、新建）→ 代理（切换节点）→ 分割线 → 设置。
  点菜单外面任意处关掉。
- **代理默认是关的**：菜单里代理区顶部有个开关，关了这个空间就离线，
  不会直连；开了但没配过节点，还是离线，等用户挑一个节点。
  节点一直列着，关了也能长按：测速、展开全部。
  只列前 8 个，点“展开全部”看所有节点。长按一个订阅，测它下面
  所有节点。协议节点的测速是走内核的完整路径（共用一个测速服务，
  重载配置 + HTTP 请求穿过去），一个一个测，不并行；
  绿 <300ms、黄 <800ms、红是慢或超时；失败要写原因，不能只写“超时”。
  HTTP / SOCKS5 节点是 TCP 直连节点服务器测，可以并行。
- **一键清除**（DuckDuckGo 的 Fire Button）：菜单浏览器区里
  “清除这个空间的浏览数据”——点一下，清掉这个空间的全部浏览数据
  （登录、缓存、localStorage），再打开这个空间的首页。
  空间本身留着，账号要重登。
- **新用户不能没有入口**：没账号、没联网、没空间时，浏览器还没起来，
  右上角头像也不在——左上角一定有一个设置按钮（液态玻璃齿轮），
  离线页中间还有一个“打开设置”按钮。点进去就能新建空间、导入订阅，
  不会卡在空白页上。
- 菜单里切空间 = 换一个人：旧 WebView 销毁，新空间从自己的
  WKWebsiteDataStore 建一个新 WebView。

## 设置：全部主功能，但不全堆在一页上
设置是弹窗，不占主界面位置。点一行，进一个独立页面：
- **空间**（→ SpacesView）：新建 / 编辑空间。新建时：选笑脸头像
  （或导入自己的照片，自动裁成圆形）、改名字、选 AI
  （Muse / ChatGPT / Claude / Grok / 自定义网址）、选地区、
  点“随机生成指纹”、从订阅里挑一个代理（订阅默认收起，点开才看节点，
  节点也能长按测速），点“创建并进入”，
  直接进新空间的浏览器，登录这个 AI 的账号后自动保存到这个空间。
  主界面上多出这个头像和名字，随时切换。
  编辑时只能改头像、名字、AI、代理——指纹不能改。颜色那一项删了，没必要。
  换 AI 要先问一句：换了就清空这个空间的登录（旧 AI 的账号就退出了），
  再打开新 AI 的首页。
- **代理订阅**（→ SubscriptionsView）：订阅链接只在这里导入（HTTPS），
  新建空间时直接从里面挑节点，不用每个空间自己再导一次。
  导入失败不清空旧节点。点一个订阅进节点列表，点节点就换代理。
- **安全**：面容 ID 锁定、无代理时断网（安全模式）。
- **关于**：致谢蜂窝。

## 一个空间一个 AI（死规矩）
- 一个空间只能登录一个账号、一个 AI。新建时选 AI，首页就是它的官网；
  用户自己能换网址，不用我们内置一堆 AI。
- 导航守卫（WKNavigationDelegate）：主框架导航到别的 AI 的登录页
  （比如 Muse 空间里点开 chatgpt.com），直接拦下并提示
  “这个空间是 Muse 的，要用它请新建一个空间”。
  子资源、登录跳转不动，别把正常登录拦了。
- 打开链接前先去掉追踪参数（Brave 的做法）：utm_*、fbclid、gclid
  这些是用来认出“这个人从哪来”的，去掉再打开。
- 隐私脚本（WebViewFactory 里注入，DuckDuckGo / Brave / Psylo 的做法）：
  GPC（`navigator.globalPrivacyControl = true`）；删 dns-prefetch
  （`<link rel="dns-prefetch">` 会绕过代理直接解析域名，加载前就删掉，
  动态加的也盯着删）。WebTransport / WebAuthn 那两个绕过项，
  公开 API 关不掉，等 v0.2。
- 内核里追踪 / 广告域名直接拒掉（路由层，EasyList / AdGuard / hagezi
  的清单），请求不出手机。见 `docs/CORE.md`。

## 指纹：随机一次，之后定死
- 新建空间时按地区点“随机生成指纹”：做法来自 fingerprint-suite /
  Camoufox / Persona Studio——先选一个真实机型原型，再从这个原型里
  取出一整套互相吻合的参数：9 个真实 iPhone 机型（15 / 15 Pro /
  15 Pro Max / 16 / 16 Pro / 16 Pro Max / 16e / 17 / 17 Pro Max），
  每个原型自带真实屏幕点数、核心数、内存；iOS 版本、Safari 版本、
  触控点（5）、色深（24）、WebGL（Apple GPU）一起取，不混搭。
  时区按代理国家来，浏览器语言固定 en-US。
  绝不逐项随机拼，拼出来的指纹各部分对不上，比真机型更可疑。
  完整说明见 `docs/FINGERPRINT.md`。
- 指纹只生成一次，创建后不能修改。改指纹等于换了一个人，会被关联。
- 注入（WKUserScript）：v0.2，对照表是 puppeteer-extra 的 stealth
  插件 + Kuri + Spider。v0.1 靠固定 UA + 时区/语言。

## 代理：订阅在 App 这一层，节点按空间分
- 订阅链接是一份秘密，只存在 App 这一层（`subscriptions.json`），
  每个空间只记自己挑的节点名字和订阅 ID。
- 解析支持 Clash YAML、sing-box JSON、base64 节点列表
  （vmess / vless / trojan / ss / socks5 链接），
  格式做法参考 subconverter 和 Sub-Store。
- HTTP / SOCKS5 节点直接指过去，不需要内核；
  VMess / VLESS / Trojan / SS 节点指到这个空间的本地监听
  （127.0.0.1:18001 起），由 v0.3 的进程内内核（sing-box libbox）
  提供，绝不悄悄直连。`docs/PROXY.md` 有完整设计，
  `docs/CORE.md` 是内核的说明。

## 结构
```
ContentView（主界面：浏览器 + 右上角头像 + 玻璃菜单）
  ├─ BrowserView（一次只开一个 WKWebView，顶部玻璃地址栏 + 头像按钮）
  │    └─ WebViewFactory: WKWebsiteDataStore(forIdentifier: space.dataStoreID)
  ├─ SpaceMenuView（玻璃菜单：浏览器 / 空间 / 代理 / 设置）
  └─ SettingsView（弹窗：空间 / 代理订阅 / 安全 / 关于）
       ├─ CreateSpaceView（新建 / 编辑空间）
       └─ CreditsView（手表式蜂窝头像）
SpaceStore（spaces.json，activeSpaceID；首次启动自动建一个默认空间）
  ├─ FingerprintProfile（创建时随机一次，之后定死）
  └─ ProxyConfig（安全模式：没代理 = 离线）
SubscriptionStore（subscriptions.json，App 级订阅）
ProxyManager.apply(space:to:) — 给空间自己的数据仓库配代理
（proxyConfigurations，iOS 17+），测通了才建 WebView。
任何一步失败 = 离线，绝不直连。
```

## 是不是壳？
不是壳，但 v0.1 是框架：里面是真的 WKWebView，打开就是 muse.ai 的
完整网页，登录、对话都在网页里。第一次打开自动建一个默认空间，
直接进浏览器，不会停在空白页。
浏览器该有的东西都有：地址栏（可输入网址）、加载进度条、
后退 / 前进 / 刷新、当前空间和联网状态。
还没做的在下面“v0.2 待做”里，不是不存在，是排期。

## v0.3 已做完（这一版）
- **进程内代理内核**：sing-box libbox（v1.14.7，gomobile 编成
  XCFramework），每个空间一个 CommandServer，监听自己的本地端口。
  VMess / VLESS / Trojan / SS 节点现在能直接用，点一下就起，
  起不来就离线。见 `docs/CORE.md`。
- **测速升级**：协议节点测的是走内核的完整路径（临时内核 + HTTP
  请求穿过去），一次最多 3 个并行；HTTP / SOCKS5 还是 TCP 直连测。
- **新建空间的代理默认收起**：每个订阅是一行，点开才看节点——
  订阅多的时候不用一直往下滑。
- **致谢蜂窝的立体感**：图标有了阴影（外层容器 + 写死的圆形
  shadowPath + shouldRasterize，不卡）、往里挪（越小越往视口中心靠，
  像贴在球面上）、纯黑底 + 中心亮光、边缘缩得更小（最小 0.45）。

## v0.3.1 修复（这一版，2026-12-03）
- **测速全部超时，根因找到了**：sing-box 1.14 删了老格式的 DNS
  服务器写法，我们配置里的 `{"address": "https://1.1.1.1/dns-query"}`
  在 1.14 里直接报 "legacy DNS server formats are removed"，
  内核根本起不来——健康检查失败、浏览器离线、测速全部超时，
  全是它一个原因。改成新格式
  （`{"type": "https", "server": "1.1.1.1"}`、
  `{"type": "udp", "server": "223.5.5.5"}`），
  DNS 规则里的 `outbound: any` 也换成 `route.default_domain_resolver`
  （1.12+ 的新做法）。三个样本配置用 `sing-box check` 本地验过，
  退出 0、零警告，见 `docs/CORE.md`。
- **内核一个进程最多两个服务**：libbox 的 Setup 是进程全局的，
  所有服务共用一个 `command.sock` 和一份配置快照，服务起多了
  自己踩自己。改成一个给当前空间、一个给测速（共用，换配置就行），
  测速一个一个来，不并行。
- **失败要说得出在哪一步**：内核初始化 / 创建 / 启动 / 加载配置，
  每步都包一层错误带上底层原话；健康检查超时、拒连、找不到节点
  各有各的说法；测速失败直接显示原因。界面上不再只写“超时”。
- **包瘦了**：libbox 的 tags 只留 `with_utls,with_clash_api`，
  再加 `-ldflags "-s -w"` 去符号表（上一版编全了，IPA 18.7 MB、
  装完 55 MB）。gVisor / QUIC / WireGuard / ACME 都用不上，
  以后加协议时再加回来。
- **一个空间一个 AI**：新建时选 Muse / ChatGPT / Claude / Grok /
  自定义网址，首页就是它的官网；导航守卫拦别的 AI 的登录页；
  编辑里换 AI 要先问一句，换了就清空旧 AI 的登录。
- **新建空间的代理里也能长按测速**：和菜单、订阅列表里一样，
  失败写原因。
- **新安全项**：去追踪参数（Brave）、内核追踪域名黑名单
  （EasyList / AdGuard / hagezi）、一键清除（DuckDuckGo 的 Fire Button）、
  GPC、删 dns-prefetch（Psylo）。见“一个空间一个 AI”一节和 `docs/FUTURE.md`。
- **本地模型拿掉了**：Ollama、MLC LLM、Cherry Studio、Open WebUI
  从致谢里删了——Ling 说没必要，以后就是浏览器，别的 AI 换网址就行。

## v0.3.2 修复（这一版，2026-12-03）
- **内核启动失败，根因找到了**：`Start()` 里 `net.ListenUnix`
  绑 `command.sock` 报 `bind: invalid argument`——Unix socket
  路径不能超过 104 字节，真机沙盒路径本身就很长，basePath 再挂一层
  `Library/Application Support/Libbox`，整个路径 125 字节，超了。
  内核根本起不来，测速全是“内核启动失败”，浏览器也离线。
  修法：basePath 改到 App 沙盒根目录（SFI 也是把 basePath 放在
  很短的共享容器根目录），`command.sock` 一共不到 95 字节。
  见 `docs/CORE.md`。
- **订阅 49 个节点只导进来 14 个，根因找到了**：剩下的 35 个是
  AnyTLS 节点——解析器不认这个协议；而且订阅整份是 Clash 流式写法
  （`- { name: ..., type: ..., ... }` 一行一个），解析器只认块式。
  两边一叠加，35 个节点悄悄没了。现在：解析器会流式写法，
  也认 AnyTLS（Clash、sing-box JSON、`anytls://` 链接），
  订阅里写了 `skip-cert-verify` 的节点，TLS 里带上 `insecure`。
  AnyTLS 出站是 sing-box 1.11+ 原生的，不用额外编译参数，包没变大。
  四个样本配置（VLESS、VMess、SS、AnyTLS）用 `sing-box check`
  本地验过，退出 0、零警告。
- **导入再也不悄悄丢节点**：认出来但用不上的节点（比如协议暂不支持）
  记在订阅的 `skipped` 里，导入时写“导入 N 个节点，跳过 M 个”，
  订阅详情里列出名字和原因。订阅有多少节点，界面上就要有多少交代。
- **新建空间先校验，再进浏览器**：点“创建并进入”之前，
  `SpaceValidator` 先跑三步——指纹一致性、节点连通
  （走内核的完整路径）、AI 首页可达（这个空间自己的 AI 首页，
  走这个节点能不能打开）。全通过才创建并进浏览器；哪一步不过，
  写清原因，停在表单里。做法参考 ldjx7 原来那套（加账号前先检查会话）
  和小火箭 / Stash（先测速，不通的标出来）。
- **保存的流程改了**：以前是创建时直接保存，用户自己去主页登录；
  现在是新建的空间默认“未完成设置”——校验通过、进浏览器登了账号、
  再点浏览器右上角的“保存”，才算真正建好。点保存之前，
  先看这个空间的数据仓库里有没有这个 AI 的登录 Cookie
  （ldjx7 加账号后检查会话的做法），有就直接确认，没有就提醒
  先登录，也可以直接保存（Cookie 检查只是提示，不是关卡）。
  换了 AI 的空间回到“未完成设置”，要重新走一遍。
- **空间里的服务默认也是收起的**：右上角菜单的代理区，
  每个订阅默认收起，点开才看节点；节点列表默认看前 8 个，
  点“展开全部”再看完。新建空间那页本来就是收起的，没变。

## v0.3.3 修复（这一版，2026-12-03）
- **内核启动失败，第二次，根因找到了**：v0.3.2 把 basePath 改到
  沙盒根目录之后，真机又报 `bind: operation not permitted`——
  iOS 沙盒不让主进程在容器根目录 bind Unix socket。
  这次不是再换一个目录赌一把：读了 sing-box 的
  `command_server.go` 才确认，`Start()` 绑的那个 command.sock
  只给外部控制用的 gRPC 服务（CommandClient），我们内核跑在
  主进程里，从来不用它；`StartOrReloadService` 根本不碰那个
  listener，直接就能起服务；`Close()` 对没起过的 listener 也是
  nil 安全的。所以 **Start() 一次都不调**：没有 socket，
  就没有路径上限、没有沙盒拒绝、两个服务也不用抢同一个 sock。
  basePath 回到 Application Support/Libbox，只放配置快照。
  见 `docs/CORE.md`。
- **AI 默认收起，默认 Muse**：新建 / 编辑空间里，AI 那一栏默认
  收起，只显示当前选的那个（默认 Muse），点开再换，选完自动收起。
- **长按订阅测全部节点**：新建 / 编辑空间的代理区、右上角菜单
  的代理区，订阅默认收起，长按订阅直接测它下面所有节点，
  不用一个一个点——测速结果就显示在节点旁边。
- **订阅自动更新**：订阅超过 12 小时没更新，打开 App 就悄悄拉一次
  新的（一个一个来，失败的不影响别的，旧节点继续用）；
  设置 → 代理订阅里也有“全部刷新”按钮。做法按 Hiddify /
  Sub-Store 的订阅自动更新（已经在致谢里）。
  订阅列表里本来就有“几号更新的”，这次是真的会自己更新了。
- **这次没新加致谢项目**：socket 的修法是读 sing-box 自己的源码
  得出来的（已经在致谢里），自动更新按 Hiddify / Sub-Store
  （也已经在致谢里）。

## v0.3.4 修复（这一版，2026-12-03）
- **一按测速就闪退，根因找到了，两个 bug**：v0.3.3 是第一个内核
  真正启动的版本（之前全死在更早的步骤），一按测速（单个节点和
  全部节点都闪）、新建空间点保存也闪（保存前校验也要起内核）。
  查出来的第一根因是主线程被卡住：内核启动时会调平台接口的
  网络监听，那里面有个信号量，要等首个网络回调才放行；
  CoreManager 是 @MainActor，调用就在主线程上，主线程一卡住，
  20 秒就被系统看门狗杀掉。SFI 用同样写法没事，是因为它在扩展里
  跑、启动本来就不在主线程。修法：`startOrReloadService` 和关服务
  都走 `coreQueue` 这条后台串行队列，主线程只等结果；平台对象
  和服务一起装进 ServerBox 留着，监听回调不会提前没信号；
  监听改串行队列 + 信号量等 5 秒超时，超时就当启动失败报错。
  第二根因是配置本身：local-dns 写了 `"detour": "direct"`，
  direct 出站是空的，sing-box 启动 DNS 时直接报
  "detour to an empty direct outbound makes no sense"，服务根本
  起不来——就算闪退修好了，配置也起不来。修法：local-dns 不写
  detour（本来就是默认直连）。还有个教训：`sing-box check`
  验不出这个错（check 全过、run 一起就死），所以改配置的规矩
  改了：check + run 两遍都过才发版，本地工具链在 `~/go1.26`、
  `~/sing-box-check`，测试配置在 `~/sbcheck2/`。
- **这次也没新加致谢项目**：修法是读 sing-box 自己的源码 +
  对照 SFI 的做法得出来的（都在致谢里），监听串行队列的坑
  是社区项目 fluttercommunity/plus_plugins 的 #3752
  （同款写法闪退的例子，写进文档了，没放进致谢——只是参考，
  不是借代码）。

## v0.3.5 修复（这一版，2026-12-03）
- **一按测速就闪退，真正的根因找到了（全代码审计 + 真机复现）**：
  v0.3.4 没修好，因为之前那个“主线程被看门狗杀掉”的推断是错的——
  闪退是立刻发生的，不是卡 20 秒。这次把代码从头审计了一遍，
  用真 libbox 在本地搭了个架子复现，抓到了：`startOrReloadService`
  传了 `options: nil`，Go 那边一上来就读 `options.AutoRedirect`，
  连个判空都没有，空指针 panic，进程当场死，Swift 的 try/catch
  根本拦不住。复现结果：nil 必崩（exit 2），空实例稳稳起来、
  能重载、能关、能走代理。修法就一行：options 传
  `LibboxOverrideOptions()`。三个闪退的地方（单个测速、全部测速、
  新建空间保存校验）最后都走到这同一个调用，所以一起修好了。
  v0.3.4 那些修法（后台队列、DNS detour、监听超时）都是真 bug，
  只是排在这个 panic 后面——调用还没走到那儿就死了，所以看起来
  “一点没修好”。它们都留着。
- **顺手修的两个审计出来的隐患**：端口 `UInt16(port))!` 会 trap
  （订阅里的端口没验过范围，小于 0、大于 65535、等于 0 都会崩，
  只影响 HTTP / SOCKS5 直连节点）——改成范围检查 + 抛错；
  `triggerNativeCrash()` 里是个 fatalError（调试用的自杀接口，
  我们从来不用）——直接删了。
- **这次也没新加致谢项目**：修法是读 sing-box 自己的源码 +
  本地复现得出来的（都在致谢里）。审计架子在 `~/audit/`。

## v0.3.6 修复（这一版，2026-12-03）
- **不闪退了，但是测速不准**：v0.3.5 之后不闪退了，能测了，
  但小火箭很快的节点，到我们这儿不是超时就是 500ms+。
  原因：测速和浏览用的是同一套 DNS——域名解析走 DoH 过代理
  （proxy-dns 到 1.1.1.1），DoH 本身要过节点：有的节点到
  1.1.1.1 很慢甚至不通，解析一次就拖垮整个测速；测速的 URL
  还是 https://，TLS 握手又要多走 1-2 个来回。修法：
  测速配置（只给测速服务用）把 DNS 的 final 改成 local-dns，
  解析走本地 UDP，测的是节点本身快不快；测速的探针 URL 改成
  plain HTTP，不测 TLS。浏览器用的空间配置还是 final:
  proxy-dns——浏览的域名解析不能泄露，这是隐私底线。
  本地验过：改完的测速配置 check 退出 0，run 起来 15 秒不退出，
  plain HTTP 请求穿代理被接住。
- **这次也没新加致谢项目**：修法是改 DNS 策略 + 探针 URL，
  没有新借的项目。

## v0.3.7 修复（这一版，2026-12-03）
- **测速全军覆没：全部节点不通**：v0.3.6 把测速探针改成
  plain HTTP 后，所有节点全显示不通——不是节点的问题，
  是 iOS 的 ATS 默认拦掉一切明文 http 请求，包括 URLSession
  发的探针（报错 -1022）。本地 curl 测不出来：ATS 只管苹果
  自己的网络 API，curl 和 Go 的网络栈都不受它管。修法：
  `project.yml` 里加 `NSAppTransportSecurity:
  NSAllowsArbitraryLoads: true`——浏览器本来就要能打开用户
  输入的 http:// 网址，这不是关掉安全，只是允许明文；
  测速探针和浏览都优先走 HTTPS，明文只是兜底。发版前验了
  成品 IPA 的 Info.plist，确认这个键在里面。
- **这次也没新加致谢项目**：修法是加一个系统配置项，
  没有新借的项目。

## v0.3.8 修复（这一版，2026-12-03）
- **问题**：Ling 对比了小火箭（dorocloud 订阅，大多 47-141ms）
  和我们（kaixinwang 订阅，大多超时，只有两个 AnyTLS 是
  1225ms / 1786ms），让多参考几个开源项目修测速，并问
  代理在浏览器里安不安全、怎么不被发现。
- **根因 1：VLESS Reality 不支持**。所有 VLESS 全超时，
  AnyTLS 偶尔能测出来——订阅里的 VLESS 节点大多是 Reality
  （握手看起来和正常网站一样），我们解析和配置里根本没有
  Reality，内核按普通 TLS 去握手，服务器直接拒绝。修法：
  解析加上 `pbk` / `sid` / `fp`（vless:// 链接）、
  `reality-opts` + `client-fingerprint`（Clash）、
  `tls.reality` / `tls.utls`（sing-box JSON）；配置里
  Reality 节点带 `utls`（指纹默认 chrome）+
  `reality`（公钥 + 短 ID）。`with_utls` 本来就在编译
  参数里，不用加。注意 sing-box 的 Reality 没有
  `support-x25519mlkem768` 这个字段（mihomo / Xray 的东西），
  服务器强制要求 ML-KEM 时可能会失败，届时再看。
- **根因 2：测速的算法和人家不一样**。我们以前是冷启动
  全路径（每次重载配置 → 解析 → 握手 → URLSession 穿
  mixed 入站 → HTTP），DNS、握手、TLS 全算进去。小火箭、
  Clash、SFI、Hiddify、v2rayNG 测的都是热的、轻的：
  sing-box 自己的 urltest（Clash API /delay）、mihomo 的
  unified-delay（同连接测第二次）、v2rayNG 先 TCP 探活再测。
  【实话】urltest 其实也算握手——`start` 在 Dial 之前，
  只有 Trojan 那种 deferred 握手才重置计时（见 CORE.md），
  所以我们的数字仍会是小火箭的约 2–4 倍；修法只是让算法和
  Clash / SFI 一致、DNS 走本地、死节点先筛掉，数字会大幅
  下降，但别指望和小火箭逐个对上。修法（全抄他们的）：
  先 TCP 探活 1 秒（连不上直接标死，不启动内核，v2rayNG
  的做法）；活的走内核自己的 urltest——测速配置里加
  Clash API（`experimental.clash_api`，本机回环 18101 口），
  调 `GET /proxies/proxy/delay?url=...&timeout=5000`；
  测速地址还是 Firefox 的 detectportal（HEAD 能返回 200，
  本地验过），不是 Google 的 generate_204；Clash API
  连不上（刚重载，监听口还没起来）才退回旧的 URLSession
  探针。测全部节点时，先并行 TCP 探活筛死节点，再串行
  走内核测活的（mihomo 的 urltest 组就是并行测的）。
- **根因 3：DNS 用写死的 223.5.5.5**。小火箭、Clash 都是
  用手机自己的系统解析器。修法：local-dns 改成
  `type: local`（sing-box 内置的系统解析器，Darwin 上走
  系统 DNS 配置），浏览和测速都受益（节点域名本来就必须
  用本地 DNS 解析，没连上代理之前解析它不能过代理）。
- **两个残留风险，构建前查了**：(1) uTLS 指纹是封闭枚举
  （15 个值），订阅里写了枚举外的值，整个配置会被拒——本地
  验过（`unknown uTLS fingerprint`，check 退出 1），修法：
  `tlsObject` 里归一化，未知值回落 chrome。(2) 传输只支持
  ws / grpc，sing-box 1.14 的枚举其实是 http、ws、quic、grpc、
  httpupgrade——没有 XHTTP。修法：h2（http 传输）/ httpupgrade
  补上（本地 check 退出 0），grpc 的服务名从 serviceName 取；
  xhttp / splithttp / kcp / quic（quic 要编译参数 with_quic，
  我们的 libbox 没开，本地 check 直接失败）在导入时就记为
  跳过、写明原因；以前版本已导入的这种节点，`transportObject`
  直接抛错，不再悄悄走 TCP 兜底再超时。
- **安全：指纹注入终于做了**（以前是 v0.2 的 stub，
  只改 UA，页面里读到的时区、语言、屏幕还是真机的，
  和空间身份对不上）。新文件 `FingerprintScript.swift`：
  一个 WKUserScript（document start，全帧），值只取自
  空间的固定指纹，每次加载同一份。做法抄 fingerprint-suite
  （原型 getter 用 Proxy 包装，toString 还是原生的）和
  Camoufox（一致性规则：屏幕取真机——机型只从屏幕吻合的
  原型里挑，`random(region:screenSize:)`；不改 innerWidth /
  devicePixelRatio；不加 deviceMemory / userAgentData；
  不声称非 Apple 显卡；不定义 `window.chrome`）。
  改的东西：navigator（UA / 平台 / 语言 / 核心数 / 触控 /
  厂商）、screen（尺寸 / 色深）、WebGL（只改厂商和渲染器
  两个字符串，数值上限留真实的）、Intl + Date（时区按日期
  现算，夏令时自动对上）、WebRTC / WebTransport / WebAuthn
  三个泄漏口默认堵死（删掉或换成抛错的桩，Muse 登录用不上）。
  本地用 node 验过 32 项全过（时区夏令时、DST、getter 的
  toString、泄漏口拒绝）。菜单里加了“安全检测”一行，
  在这个空间自己的浏览器里打开 leaks.psylo.app 自查。
  诚实地记：Workers / Worklets 里注不进去（WKWebView 公开
  API 的硬限制），同机多空间的硬件指纹（Canvas / WebGL /
  音频）本来就是一样的，跨空间隔离的是 Cookie / 存储 / IP，
  不是硬件身份。
- **本地验证（这次验得最全）**：`sing-box check` 对
  Reality + Clash API + 本地 DNS 的测速配置退出 0；
  `sing-box run` 起来不退出，Clash API 能列出代理，
  `/delay` 对假节点返回 503 + 错误信息（接口通了，节点
  死了——Swift 里就是按这个区分“API 不通”和“节点不通”）；
  本地 DNS 解析 2ms 出结果。构建前又补验了三组：h2 和
  httpupgrade 传输的配置 check 退出 0；指纹写错
  （`notachrome`）check 退出 1（`unknown uTLS fingerprint`），
  归一化成 chrome 后退出 0；quic 传输 check 退出 1
  （`QUIC is not included in this build`——证实编译参数里
  没 with_quic）。还对照源码纠正了一个错误认识：urltest
  的计时从 Dial 之前开始，代理握手是算进去的（见 CORE.md），
  所以我们的数字会是小火箭的约 2–4 倍——这点在交付时要
  跟 Ling 说实话。没验出来的：沙箱的网关会
  拦截盒子自己的 HTTP 客户端（Go 的默认请求头被网关
  当成非浏览器流量，返回的不是 HTTP），所以“穿真节点
  测出一个真实毫秒数”在本地验不了——机制是对的
  （SFI / Hiddify / mihomo 天天用的就是同一套 urltest），
  最终数字要在真机上用真节点确认。
- **这次新加致谢项目 2 个，总数 42 → 44**：
  `CamouBrowser/camoucore`（Camoufox 新版启动器，
  指纹预设和一致性规则的出处）、`brave/brave-core`
  （扰动 farbling 模型 + iOS 上 WKUserScript 的投递方式）。
  另外更新了 7 个已有条目：`MetaCubeX/mihomo` 的许可证
  订正为 MIT（GitHub API 核实过，我们之前写错成 GPL-3.0），
  并加上 url-test / Reality 的对照；`2dust/v2rayNG` 加上
  TCP 探活的做法；`apify/fingerprint-suite` 加上注入引擎；
  `daijro/camoufox` 加上一致性规则；`berstend/puppeteer-extra`
  加上 _utils 的手法；`SagerNet/sing-box-for-apple` 加上
  Clash API 测速的做法；`XTLS/Xray-core` 加上 Reality
  现在真的按 Reality 握手。

## v0.3.9 修复（这一版，2026-12-03）

- **问题**：Ling 测了 v0.3.8（09:45 三张截图）：“还是这样，
  能不能完美解决这个问题啊，告诉我们还弄浏览器呢。”小火箭
  里大多节点都有数字（日本 50ms、新加坡 62ms、美国 94–291ms，
  最慢的台湾 2084ms），到我们这儿还是大批超时；同一个节点
  （`yx6nb6o9f8.psqw93266.space:443`）一会儿超时、一会儿
  678ms、一会儿 269ms；校验“节点连通”一不过，空间就进不了
  浏览器。
- **根因 1：拿 /delay 的数字当显示的数字，慢节点必超时**。
  /delay 测的是完整链路（约 3–4 个 RTT），小火箭里
  1041–2084ms 的节点光这条链路就要 3–8 秒，5 秒的超时直接
  判超时——节点活着，测速说它死了。修法：显示的数字改成
  **TCP 直连延迟**（约 1 个 RTT，和小火箭同一个口径），
  /delay 只判断节点能不能用，超时放宽到 10 秒（URLSession
  那边 12 秒）。这是业界通行的“节点延迟”口径，不是作弊——
  完整握手照样测，只是不计入数字。
- **根因 2：TCP 探活 1 秒太凶**。最慢的活节点 2084ms 一个来回，
  1 秒的门直接判死。放宽到 3 秒（测全部节点的并行探活也一样）。
- **根因 3：重载后 Clash API 口起来要一点时间，只等 0.3 秒
  重试一次不够**。监听口还没起来就打 /delay，连不上就退回
  URLSession 兜底——兜底走的 mixed 入站也在同一次重载里，
  一样没起来，于是“节点不通或请求超时”。重载快慢每次不一样，
  同一个节点就一会儿通一会儿超时。修法：只在“连不上 API”时
  重试，每 0.3 秒一次，最多 12 次（约 3.6 秒）；拿到任何 HTTP
  响应都立刻返回。
- **校验不再能锁死浏览器**：指纹过了、只是节点 / 首页不通时，
  校验区里多一个“仍要进入浏览器”——测速本身也会误判，不能让
  一次校验就把浏览器锁死；点了就直接进浏览器，节点真死了里面
  会显示离线，不会悄悄直连。指纹没过没有这个口。
- **先说清楚什么叫“完美”**：和小火箭数字完全对上做不到——
  两家测的东西本来就不一样（我们多一道完整握手的判断），
  而且 VLESS Reality 的 ML-KEM（`support-x25519mlkem768`）
  sing-box 没有，服务器强制要求时只能换内核 / 换订阅。
  但“同一个节点一会儿超时一会儿 269ms”这种不稳定，和“慢
  但活着的节点被判死”，这一版是能修掉的。
- **没有新加致谢项目**：TCP 探活（v2rayNG）、urltest
  （sing-box / mihomo）本来就致谢过，这一版只是改口径和超时，
  总数还是 44 个。
- 本地验证：配置没变（只改了 Swift 里的超时和显示口径），
  沿用 v0.3.8 验过的同一套测试配置；真机数字要 Ling 拿
  同一个订阅和小火箭逐个对。

## v0.3.10 修复（这一版，2026-12-03）

- **问题**：v0.3.9 刚发出去，还没等 Ling 装，复查截图发现
  一个遗留问题：kaixinwang 订阅最上面 4 条（剩余流量 /
  距离下次重置 / 套餐到期 / 官网）根本不是节点，是机场的
  订阅信息，全指向同一个服务器
  `yx6nb6o9f8.psqw93266.space:443`，却以独立节点出现——
  同一个服务器测出超时 / 678ms / 269ms 三个结果，就是它们。
  不修就发，Ling 测速时还会看到互相矛盾的结果，再浪费一轮。
- **修法**：`SubscriptionParser.swift` 三个解析路径（节点列表 /
  Clash YAML / sing-box JSON）都按 label 前缀过滤（剩余流量 /
  距离下次重置 / 套餐到期 / 官网 / 到期时间 / 有效期 /
  流量剩余），记进 skipped，原因“订阅信息，不是节点”，
  订阅详情里能看到，不是悄悄丢。标签原文只来自那张截图，
  不过度泛化。已导入的旧订阅要手动“全部刷新”（或等 12 小时
  自动更新）才会消失。
- **顺带核实的两个事**：(a) v0.3.9 的 run 47015824411 在
  GitHub 上是 completed / success，确认编好了才发；
  (b) 校验标题“指纹一致性 / 节点连通 / AI 首页可达”——
  GitHub 上的 SpaceValidator.swift 里就是这三个，Ling 自己的
  截图里也显示着这两个；本地 IPA 二进制里搜不到“节点连通” /
  “AI 首页可达”是 Swift 短字符串的存储方式（≤15 字节的字面量
  不以独立 cstring 形式出现，同文件的长字面量“指纹时区和代理
  国家对不上”在包里是找得到的），不是功能缺失。
- **没有新加致谢项目**：过滤是解析器自己的逻辑，没借新项目，
  总数还是 44 个。
- v0.3.9 的改动这个包里都有（TCP 显示口径、10 秒 /delay、
  3 秒探活、Clash API 轮询、“仍要进入浏览器”）。

## v0.3.11 修复（这一版，2026-12-03）

Ling 测了 v0.3.10：大部分节点还是连不上，但有部分可以；
还是进不去浏览器。她的原话：唯一的目的就是完全修复好代理，
多看几个开源项目，一定要多找几个相关的开源项目和安全链接项目。

- **问题 1——进不去浏览器**：空间离线页“节点配置加载失败：
  start or reload service: initialize cache-file: timeout”。
  根因见 `docs/CORE.md`“两个服务抢一个缓存文件”：libbox 的
  cache-file（bbolt 数据库 `cache.db`）无条件建，两个
  CommandServer 共用一个 workingPath 就抢同一把文件锁，
  先测速、后进空间，空间服务等满 10 秒超时。
  **修法**：`SingBoxConfig.build` 里空间和测速各写各的
  `experimental.cache_file.path`（`cache-space.db` /
  `cache-test.db`）。本地用 sing-box 原样复现了报错，
  改完两个服务同时起来，各建各的 32KB 文件。
- **问题 1 的安全网（LxBox + SFA）**：只分文件还不够——
  同一台服务重启时，旧服务还没关完、新服务又来抢同一把锁，
  照样会撞上。两道保险：(a) LxBox 的 CacheDbLockRetry——
  `CoreManager.reloadService` 启动失败且报错含
  “initialize cache-file”+“timeout”时，删掉这台服务自己的
  缓存文件再重试一次；(b) SFA 的做法——关改成可等待的，
  `startCore` / `testNode` 建新服务前先等前面发出去的关都关完。
  重载同一台服务不用等（StartOrReloadService 自己先关旧配置）。
- **问题 2——保存并进入**：编辑空间保存完不切空间，改完还停在
  旧空间的浏览器上，看着就像没进去。修法：
  `CreateSpaceView.performSave` 编辑分支在 `updateSpace` 之后
  调 `store.switchTo(existing)`，直接进这个空间的浏览器；
  主页浏览器只用来真正连接上后切换账号（Tangram 的做法）。
- **问题 3——VLESS 全失败**：根因见 `docs/CORE.md`“Reality 握手”：
  不是 ML-KEM 密钥没发（本地抓包证实发了，0x11ec 排第一），
  是 sing-box 上游把 Reality 客户端版本号写死 1.8.2，新版
  Xray 服务器（minClientVer）直接拒掉。修法：
  `patches/reality-xray.patch`（版本改报 26.10.17 + MlkemEcdhe
  兜底），`scripts/build-libbox.sh` 克隆后 `git apply`，
  libbox 缓存 key 升到 slim2-reality1 强制重编。
  顺带：Clash 解析器 Reality 参数认 snake_case；
  测速失败时报错里标是不是 Reality，好区分解析问题和握手问题。
- **新加致谢项目（7 个，总数 44 → 51）**：Tunl（Reality 补丁思路）、
  Hiddify 核心（版本号 26.10.17）、LxBox（缓存锁重试）、
  sing-box for Android（libbox 生命周期）、Tangram（保存并进入）、
  CreepJS（21 项反指纹验收清单）、FingerprintJS（指纹熵源清单）。
  另：sing-box 条补了 uTLS 归一化表来自 refraction-networking/utls；
  arkenfox 条补了清 window.name（已实现，FingerprintScript 里锁成空串）。
  测速改一次测全部（Karing / Clash Verge Rev / Clash Party 的
  urltest-group 做法）和 JShelter 的“小谎言”加扰、dnscrypt-proxy 的
  DNS 加固清单，留给下一轮——这一轮先把代理彻底修通。
- **诚实边界**：Reality 补丁本地没法百分百验（版本号在会话 ID 里
  是加密的，抓包看不到；我这边没有新版 Xray 服务器），抄的是
  已经验证能通的 Hiddify / Tunl 的做法。Ling 拿同一批 VLESS
  节点重测；如果还不行，下一步是双核心（VLESS 走 Xray）或先用
  能通的 ANYTLS 节点顶着。

## v0.2 待做
- `SubscriptionParser`：已实现 Clash YAML 子集 / sing-box JSON /
  base64 节点列表；规则、分组是以后（v0.3 已做完测速）。
- 指纹注入（WKUserScript）：v0.3.8 已做完（见上）。
  剩下的：按空间开关的 WebRTC / WebTransport / WebAuthn
  （现在是默认全堵，以后给每个空间一个开关）；Lockdown
  模式开关（`WKWebpagePreferences.setLockdownModeEnabled:`，
  强选项，会打断一些网站）。
- `spaces.json` / `subscriptions.json` 加密（AES-GCM，密钥放 Keychain）：v0.2。
  v0.1 明文存，节点凭证（密码 / UUID）也在 subscriptions.json 里。
- 面容 ID 锁定：开关有了，强制执行在 v0.2。

## 以后（不只 Muse）
见 `docs/FUTURE.md`：别的 AI 一个空间一个账号（已经做了，网址自己换）、
发之前脱敏（Presidio）、回来加护栏（Guardrails）、
Total Cookie Protection、letterboxing、Vanadium 硬化清单、
拦截规则订阅更新。本地模型不在计划里了。

## iOS 26 / 液态玻璃（系统级）
液态玻璃不是半透明图片，是一层实时材质：系统对玻璃后面的内容
采样、折射（边缘透镜）、高光、动态着色，触摸时缩放、泛光。
所以玻璃必须浮在内容之上才看得见——盖在纯色背景上是什么都没有的。

做法（按苹果官方文章《Applying Liquid Glass to custom views》和
WWDC25 Session 323）：
- 标准组件（TabView、工具栏、导航栏、按钮）用 Xcode 26 SDK 编译
  就自动变成玻璃，不用手写。
- 自定义的悬浮条、胶囊、头像、菜单用 `glassEffect` + `GlassEffectContainer`，
  只有能点的东西才用 `.interactive()`。
- 一组挨着的玻璃用同一个 `GlassEffectContainer` 包起来，共享采样区；
  玻璃和玻璃不叠放；`.clear` 只用在明亮的媒体内容上。
- 地址栏、头像按钮、玻璃菜单都浮在网页内容之上，网页从玻璃后面透过来，
  折射和高光才出得来。
- iOS 26 以下没有这个材质，用超细磨砂（`.ultraThinMaterial`）回退。
  部署底线是 iOS 17.0，这样 `WKWebsiteDataStore(forIdentifier:)` 全都有。

## 致谢蜂窝：为什么上一版卡，这一版不卡
上一版卡的原因：拖动、缩放时每一帧都改 @State，SwiftUI 整棵视图树
重新布局——14 个 AsyncImage 按钮重新算位置、重新画阴影，每帧都来一遍。
阴影 + 每帧布局是已知的卡顿组合。

这一版按 Hexacon 和 WatchSpringboard 原型的做法写（UIScrollView 包装）：
- 一个 UIScrollView + 一个 contentView，图标位置只算一次，写死成
  view.center，滚动、缩放时再也不算位置；
- 滚动、缩放只改每个图标的 CGAffineTransform（缩放），transform
  不触发布局，系统在渲染层直接做；
- 缩放用 UIScrollView 自带的双指缩放（硬件加速），不用 SwiftUI 的
  .scaleEffect；头像图片只下载一次，缓存在内存里，不用 AsyncImage；
- 图标上没有任何阴影，只有描边。
布局还是六边形坐标系：axial 坐标（q, r），图标按环一圈圈往外排，
整个蜂窝可拖动、可双指缩放，离屏幕中心越近图标越大。
收录规则：只放真正用到的项目（42 个），只看过、只对比过的
不进蜂窝，在 `docs/PROXY.md` 里以调研资料出现。

## 参考项目（只列真正用到的 51 个，完整说明见 docs/CREDITS.md）
ldjx7/multi-agent-account-manager、chen08209/FlClash、MetaCubeX/mihomo、
SagerNet/sing-box、theoden8/webspace_app、NerdSnipe-Inc/AiBrowserKit、
spider-rs/spider、justrach/kuri、hiddify/hiddify-app、XTLS/Xray-core、
2dust/v2rayNG、OnionBrowser/OnionBrowser、gautier-gdx/Hexacon、
lmmenge/WatchSpringboard-Prototype、TechQaiser/persona-studio、
zhom/donutbrowser、sub-store-org/Sub-Store、tindy2013/subconverter、
apify/fingerprint-suite、daijro/camoufox、CamouBrowser/camoucore、
berstend/puppeteer-extra、
arkenfox/user.js、Floorp-Projects/Floorp、zen-browser/desktop、
JadenGeller/Helium、mullvad/mullvad-browser、
SagerNet/sing-box-for-apple、microsoft/presidio、
guardrails-ai/guardrails、brave/brave-ios、brave/brave-core、gorhill/uBlock、
duckduckgo/apple-browsers、mozilla-firefox/firefox、
mozilla-mobile/firefox-ios、GrapheneOS/Vanadium、bromite/bromite、
EFForg/privacybadger、AdguardTeam/AdguardFilters、EasyList/easylist、
hagezi/dns-blocklists、ungoogled-software/ungoogled-chromium、
anytls/anytls-go。
其中 2 个（Presidio、Guardrails）标着“以后”——
是以后 AI 安全的方向，见 `docs/FUTURE.md`。
本地模型（Ollama、MLC LLM）和多模型工作台（Cherry Studio、Open WebUI）
在 2026-12-03 拿掉了：Ling 说没必要，以后就是浏览器，换网址就行。
调研资料：Psylo / Mysk（WebKit 代理绕过漏洞）。
