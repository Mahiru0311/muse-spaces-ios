# v0.3 进程内内核：libbox（sing-box）

> 订阅里的 VMess / VLESS / Trojan / SS 节点现在能用了。
> 内核是 sing-box 的 libbox，跑在 App 进程里——不是系统 VPN，
> 不是隧道扩展，别的 App 完全碰不到。

## 怎么做到的

- **库**：`SagerNet/sing-box` v1.14.7 的 `experimental/libbox`，
  CI 里用 gomobile 编成 `Libbox.xcframework`
  （`scripts/build-libbox.sh`，只编真机 arm64 片，tags 瘦身后只剩
  `with_utls,with_clash_api`，再加 `-ldflags "-s -w"` 去符号表），
  按版本缓存，第一次编要几分钟，之后直接用缓存。
  瘦身原因：上一版编全了，IPA 18.7 MB、装完 55 MB；其实只用
  VMess / VLESS / Trojan / SS（TCP/WS/gRPC），gVisor（TUN）、
  QUIC（Hysteria/TUIC 才用）、WireGuard、ACME 都用不上。
  以后加协议时把对应的 tag 加回来（见“还没做的事”）。
- **接法**：照抄官方 iOS 客户端 **SagerNet/sing-box-for-apple**（SFI）
  的做法，但只取它主进程里跑内核的那部分——SFI 是给
  PacketTunnelProvider 扩展用的（开 TUN、配系统网络），
  我们不要隧道，所以 `CorePlatformInterface` 是它的精简版：
  只留网络变化监听（NWPathMonitor）和接口列表，
  别的都按“没有”回答（不在系统扩展里、不开 TUN、不用平台壳）。
- **启动**：`CoreManager`（`Sources/Services/CoreManager.swift`）——
  `LibboxSetup` 一次（路径都在 App 沙盒里）→ `LibboxNewCommandServer`
  （handler 和 platformInterface 是同一个 CorePlatformInterface）
  → 直接 `startOrReloadService(配置 JSON)`。
  **注意：这里故意不调 `start()`**——见下面 command.sock 那条。
  **注意：`startOrReloadService` 必须在后台串行队列上调，绝对不能
  在主线程调**——见下面“主线程上等网络监听”那条（v0.3.3 的闪退
  就是它）。换节点、换空间不用重建服务，重载配置就行。
  一个进程里最多两个服务：一个给当前空间，一个给测速——
  因为 libbox 的 Setup 是进程全局的，所有服务共用一个 basePath
  和一份配置快照。
- **配置**：`SingBoxConfig`（`Sources/Services/SingBoxConfig.swift`）按
  订阅节点现场生成：mixed 入站（127.0.0.1:本地端口）+ 一个出站
  （节点）+ direct 出站 + DNS + 追踪拦截规则。
  DNS 走代理（DoH 1.1.1.1），出站服务器自己的域名用本地 DNS
  （223.5.5.5）解析，避免死循环——做法是 `route.default_domain_resolver`
 （sing-box 1.12+ 的新做法，老的 dns rules 里 `outbound: any` 已废弃）。
  追踪 / 广告域名在路由层直接拒掉（`domain_suffix` + `action: reject`），
  清单是 EasyList / AdGuard / hagezi 里最常见的几十个。
  支持的出站：vmess（security / alter_id / ws / grpc / TLS SNI / ALPN）、
  vless（flow / ws / grpc / TLS）、trojan（TLS / ws）、ss、
  **anytls**（TLS / SNI / insecure）。AnyTLS 是 TLS 代理协议
  （anytls/anytls-go），防 TLS-in-TLS 指纹；sing-box 1.11+ 原生出站，
  不用额外编译参数。订阅里写了 `skip-cert-verify` 的节点，
  TLS 里要带上 `insecure: true`，不然证书和 SNI 对不上，握手直接失败。
  **不支持 Reality**：节点带 reality 会起不来，健康检查会让它离线，
  不会悄悄直连。
- **配置格式的坑（2026-12-03，测速全部超时那次）**：
  sing-box 1.14 删了老格式的 DNS 服务器写法。
  `{"address": "https://1.1.1.1/dns-query"}` 这种不带 `type` 的写法，
  在 1.14 里直接报 "legacy DNS server formats are removed"，
  `startOrReloadService` 一调就错——内核根本起不来，
  健康检查失败、浏览器离线、测速全部超时，全是它一个原因。
  必须用新格式：`{"type": "https", "server": "1.1.1.1"}`、
  `{"type": "udp", "server": "223.5.5.5"}`。
  **新配置每次改完，都要在本地验两遍再发版**：`sing-box check`
  只能验格式，验不出启动时才报的错——2026-12-03 的教训：
  local-dns 写了 `"detour": "direct"`，check 全过，但 `run`
  一起就死，`FATAL start service: start dns-transport:
  start dns/udp[local-dns]: detour to an empty direct outbound
  makes no sense`。direct 出站是空的（`{"type": "direct"}`，
  没任何字段），sing-box 不接受拿它当 DNS 的 detour；
  不写 detour，本地 DNS 就走默认直连，本来就是我们要的
  （proxy-dns 的 detour 指向 proxy——有真实节点的出站——
  没问题，留着）。所以规矩改了：check 过了还要跑一次
  `sing-box run`（起起来、curl 穿一次代理、确认不退出）。
  本地工具链在 `~/go1.26`（Go 1.26.11）、`~/sing-box-check`
  （sing-box v1.14.7）、测试配置在 `~/sbcheck2/`；
  Go 构建要设 `GOCACHE=/home/hatch/.cache/go-build`、
  `GOTMPDIR=/home/hatch/.cache/go-tmp`（/tmp 是 512 MB 的
  tmpfs，放不下构建缓存）。2026-12-03 晚上按新规矩验的
  v0.3.4 配置（AnyTLS + TLS + insecure + 34 个拦截域名，
  local-dns 不带 detour）：check 退出 0，run 起来 15 秒不退出，
  curl 穿代理被接住（dummy 服务器 DNS 失败是沙盒的限制，
  不是内核的问题），才敢发版。
- **options 传 nil，会直接 panic 闪退（2026-12-03，v0.3.3/v0.3.4
  真机连报两次，审计出来的真根因）**：
  `startOrReloadService(config, options: nil)`——Go 那边一上来就读
  `options.AutoRedirect`，连个判空都没有；gomobile 把 Swift 的 nil
  原样传成 Go 的 nil 指针，直接空指针 panic（`panic: runtime error:
  invalid memory address or nil pointer dereference`，
  `command_server.go:208`），进程当场死（SIGSEGV），Swift 的
  try/catch 根本拦不住，界面上也不会有任何报错。本地拿真 libbox
  跑过（`~/audit/libbox-harness/`）：nil 必崩（exit 2），空实例
  `&OverrideOptions{}` 稳稳起来、能重载、能关、能走代理。
  所以 **options 永远传 `LibboxOverrideOptions()`，绝不传 nil**。
  这也解释了之前全部的现象：v0.3.2 没走到这一行（先死在绑 socket
  上），v0.3.3 第一次走到就崩，v0.3.4 改队列、改 DNS 都没碰这个
  参数，所以一模一样地崩；三个闪退的地方（单个测速、全部测速、
  新建空间保存校验）最后都走到这同一个调用，所以一起崩。
  教训：Go panic 穿过 gomobile 就是进程直接死，Swift 侧拦不住——
  所有调 Go 的地方，nil 参数都要先想清楚 Go 那边会不会直接读它。
  另外，本地验 libbox 有个坑：直接 `go build` / `go test` 任何
  import libbox 的东西，链接时会失败（`invalid reference to
  runtime/pprof.parseProcSelfMaps`），Go 1.26.11 和 1.26.7 都一样；
  gomobile 能过是因为它链接时带了 `-checklinkname=0`——以后本地
  验 libbox 要用这个 flag，或者用 `~/audit/libbox-harness/` 那个
  现成的架子。
- **主线程上等网络监听，会闪退（2026-12-03，v0.3.3 真机上报）**：
  一按测速（或新建空间点保存——保存前校验也要起内核）就闪退，
  单个节点和全部节点都闪退。查出来的根因：内核启动时会调
  平台接口的 `startDefaultInterfaceMonitor`，那里面有个信号量，
  要等 NWPathMonitor 的首个网络回调才放行；CoreManager 是
  @MainActor，调用就在主线程上，主线程一卡住，20 秒就被系统
  看门狗杀掉（0x8badf00d）。SFI 是在扩展里跑的，启动本来就不在
  主线程，所以它用同样写法没事；我们跑在主进程里，必须自己避开。
  另外，读 sing-box 源码确认过：启动时没人拿着锁调这个监听
  （`route/network.go` 里 `interfaceMonitor.Start()` 周围没锁），
  所以不是死锁，就是主线程等太久被杀。修法三件套：
  （1）`startOrReloadService` 和关服务都走 `coreQueue` 这条
  后台串行队列，主线程只等结果；（2）平台对象和服务一起装进
  ServerBox 留着，监听回调的 `[weak self]` 不会提前没信号；
  （3）监听改串行队列 + 信号量等 5 秒超时，超时就当启动失败
  报错，不让 App 卡死。还有一个独立的 bug 顺手修了：上面那条
  local-dns 的 detour——就算闪退修好了，配置本身也起不来。
- **command.sock 根本不该绑（2026-12-03，真机连报两次）**：
  `CommandServer.Start()` 会在 basePath 下面绑一个 `command.sock`
  （Unix socket），只给外部控制用的 gRPC 服务（CommandClient，
  SFI 的 App 拿它控制扩展里的内核）。我们内核跑在主进程里，
  从来不用 CommandClient——但 v0.3.1 之前每次都调了 Start()，
  真机上两次栽在这个 bind 上：
  第一次路径 125 字节超 104 字节上限，
  `listen command server: listen unix .../command.sock: bind: invalid argument`；
  改到沙盒根目录（89 字节）之后第二次报
  `bind: operation not permitted`——iOS 沙盒不让主进程
  在容器根目录 bind Unix socket。
  根因不是路径长短：读过 `command_server.go` 才确认，
  `StartOrReloadService` 根本不碰 listener / grpcServer，
  它只调 `StartedService.StartOrReloadService`（真正的数据通路）
  再加一个配置快照写文件；`Close()` 对没起过的 listener 也是
  nil 安全的（`common.Close` 会跳过 nil，grpcServer 有判空——
  在模块缓存里的 sagernet/sing v0.9.7 `common/cond.go` 验过）；
  `Setup()` 也只建 working / temp 两个目录，不建 basePath。
  所以 **Start() 一次都不调**：没有 socket，就没有路径上限，
  没有沙盒拒绝，两个服务也不用抢同一个 command.sock。
  basePath 回到原来最常规的位置（Application Support/Libbox），
  只放配置快照。以后谁再想加 Start()，先想清楚要 CommandClient 干什么——
  我们现在用不上它。
- **测速和浏览的 DNS 要分开（2026-12-03，v0.3.5 真机上报）**：
  小火箭很快的节点，到我们这儿测出来不是超时就是 500ms+。
  原因：测速配置和浏览配置用的是同一套 DNS——域名解析走 DoH
  过代理（proxy-dns 到 1.1.1.1）。DoH 本身要过节点：有的节点
  到 1.1.1.1 很慢甚至不通，解析一次就拖垮整个测速；而且测速
  的 URL 还是 https://，TLS 握手又要多走 1-2 个来回。
  小火箭是本地解析 + 轻量请求，所以显得快。修法：
  测速配置（`SingBoxConfig.build(forSpeedTest: true)`，只给测速
  服务用）把 DNS 的 final 改成 local-dns，解析走本地 UDP，
  测的是节点本身快不快；测速的探针 URL 改成 plain HTTP
  （`http://detectportal.firefox.com/success.txt`），不测 TLS。
  浏览器用的空间配置还是 final: proxy-dns——浏览的域名解析
  不能泄露给本地网络，这是隐私底线，测速的探针不算浏览。
  本地验过：改完的测速配置 check 退出 0，run 起来 15 秒不退出，
  plain HTTP 请求穿代理被接住（dummy 节点连不上，502 是预期的）。
- **plain HTTP 的测速探针会被 ATS 全拦掉（2026-12-03，v0.3.6
  真机上报：全部节点不通）**：
  v0.3.6 把测速探针改成 plain HTTP 后，所有节点全显示不通——
  不是节点的问题，是 iOS 的 ATS（App Transport Security）默认
  拦掉一切明文 http 请求，包括 URLSession 发的探针（没有例外
  的话直接报错 -1022）。本地 curl 测不出来这个坑：ATS 只管
  苹果自己的网络 API（URLSession / NSURLConnection），curl 和
  Go 的网络栈都不受它管，所以本地验的时候一切正常。修法：
  `project.yml` 的 `info.properties` 里加
  `NSAppTransportSecurity: { NSAllowsArbitraryLoadsInWebContent: true, NSAllowsLocalNetworking: true }`——
  浏览器本来就要能打开用户输入的 http:// 网址（Safari 也一样），
  这不是关掉安全，只是允许明文；测速探针和浏览都优先走 HTTPS，
  明文只是兜底。教训：以后凡是 URLSession 要发 http:// 的请求，
  先确认 ATS 例外在不在；发版前要验成品 IPA 的 Info.plist 里
  有没有这个键，光看源码不够。
- **浏览器怎么连上**：空间的代理还是指到自己的本地端口
  （`ProxyConfig.local`，127.0.0.1:18001 起），
  `ProxyManager.apply` 先起内核、再配代理、再做健康检查——
  内核起不来、节点不通，都是离线。
- **关**：代理关了、空间删了，`CoreManager.stopCore` 把服务关掉。
  切到不联网的空间，旧空间的内核也关掉，不留着。

## 测速也升级了

协议节点现在测的是**内核自己的 urltest**（v0.3.8，抄小火箭 /
Clash / SFI / Hiddify / v2rayNG 那一套）：
1. 先 TCP 探活 1 秒（v2rayNG 的做法）：连不上直接标死，
   不启动内核——死的节点不用等 5 秒。
2. 活的节点重载测速服务（固定 18100 端口），走 Clash API：
   `GET /proxies/proxy/delay?url=...&timeout=5000`
   （测速配置里加 `experimental.clash_api`，本机回环 18101 口，
   不设密码，只有本 App 能连到）。内核发一个 HEAD 请求
   （`https://detectportal.firefox.com/success.txt`，Firefox 的
   连通性检测地址，HEAD 能返回 200，本地验过；不是 Google 的
   generate_204）穿节点出去，和 Clash / mihomo 默认的 url-test
   是一套算法。
   【实话，2026-12-03 纠正】这个数字**算代理握手**，以前写
   “不算代理握手、数字能对上”是错的。证据（对照 sing-box 1.14
   源码）：`common/urltest/urltest.go` 里 `start := time.Now()`
   在 `DialContext`（TCP 连节点 + VLESS/VMess/AnyTLS 完整握手）
   **之前**，只有 `NeedHandshakeForWrite` 为真才重置计时，而它
   只对 EarlyWriter / EarlyConn 为真——我们的协议里只有 Trojan
   满足。所以测到的是：TCP + 完整代理握手 + 到检测站点的 TLS
   握手 + HEAD 一个来回，约 3–4 个 RTT。小火箭接近 TCP 级别
   （约 1 个 RTT），所以我们的数字会是小火箭的约 2–4 倍——
   跨节点比快慢是对的，绝对值别直接对。
   测速地址必须是 https://：Clash API 会把 http:// 地址换成
   默认的 `https://www.gstatic.com/generate_204`
   （`experimental/clashapi/proxies.go`），改成 http:// 等于白改，
   还会偷偷测 Google 的地址。两次 /delay 也不会变暖：每次调用
   都重新 Dial（没开 multiplex 就没有 warm-up、没有连接复用），
   测两遍只是两遍冷启动。mihomo 的 unified-delay 是在一次
   urlTest 里同连接发两次，我们调两次 API 做不到这一点。
3. Clash API 本身连不上（刚重载，监听口还没起来）才退回
   旧的 URLSession 探针（httpLatency）——兜底，不是主路。
   API 通了但节点测速失败（非 200 / delay 为 0），是节点的
   错，直接报，不走兜底（再测一次只是白等 10 秒）。
测全部节点时，先并行 TCP 探活筛死节点，再串行走内核测活的
（mihomo 的 urltest 组就是并行测的）；共用一个测速服务，
内核测必须串行——并行会互相换配置，测出来的延迟就不是
这个节点的了。HTTP / SOCKS5 节点还是 TCP 直连节点服务器测，
可以并行。失败要写得出原因（内核哪一步失败 / 节点不通 / 超时），
直接显示在节点旁边，不能只写“超时”。

## 测速口径又改了：显示 TCP 延迟（v0.3.9）

v0.3.8 真机反馈（Ling 2026-12-03 09:45 三张截图）：小火箭
里大多节点都有数字（日本 50ms、新加坡 62ms、美国 94–291ms，
最慢的台湾 2084ms、香港 1041ms），到我们这儿还是大批超时；
更糟的是同一个节点（`yx6nb6o9f8.psqw93266.space:443`）一会儿
超时、一会儿 678ms、一会儿 269ms——测的不是节点，是运气。
而且校验“节点连通”一不过，空间就进不了浏览器，Ling 连
浏览器都打不开。三个根因，都在上面那节写的 v0.3.8 做法里：

1. **拿 /delay 的数字当显示的数字，慢节点必超时**。/delay
   测的是完整链路（约 3–4 个 RTT），小火箭里 1041–2084ms
   的节点光这条链路就要 3–8 秒，5 秒的超时直接判超时——
   节点活着，测速说它死了。修法：/delay 只判断能不能用，
   超时放宽到 10 秒（URLSession 那边 12 秒，要比它长一点）；
   **显示的数字改成 TCP 直连延迟**（约 1 个 RTT），和小火箭
   同一个口径，跨 App 比快慢终于能直接比了。这是业界通行的
   “节点延迟”口径（mihomo 的 unified-delay 测第二次暖连接
   也是约 1 个 RTT），不是为了数字好看作弊——完整握手照样
   测，只是不计入数字。
2. **TCP 探活 1 秒太凶**。小火箭里最慢的活节点 2084ms 一个
   来回，1 秒的门直接判死。放宽到 3 秒：3 秒以上的节点浏览
   也用不了，判死没问题。测全部节点的并行探活也改成 3 秒。
3. **重载后 Clash API 口起来要一点时间，只等 0.3 秒重试
   一次不够**。监听口还没起来就打 /delay，连不上就退回
   URLSession 兜底——兜底走的 mixed 入站也在同一次重载里，
   一样没起来，于是“节点不通或请求超时”。重载快慢每次不
   一样，同一个节点就一会儿通一会儿超时。修法：只在“连不上
   API”时重试，每 0.3 秒一次，最多 12 次（约 3.6 秒）；拿到
   任何 HTTP 响应（200 或 503）都立刻返回——那说明 API 已经
   起来了，剩下的就是节点本身的问题。

还有一个产品决定：**校验不再能锁死浏览器**。指纹过了、只是
节点 / 首页不通时，校验区里多一个“仍要进入浏览器”——测速
本身也会误判（节点慢、抖动），不能让一次校验就把浏览器锁死；
点了就直接进浏览器，节点真死了里面会显示离线，不会悄悄直连。
指纹没过没有这个口：那是安全问题，必须修好才能进。
（`CreateSpaceView.swift` 的校验区。）

诚实地记：VLESS 节点如果还超时，下一个怀疑对象是 ML-KEM
（`support-x25519mlkem768`，sing-box 的 Reality 没有这个字段，
服务器强制要求时握手会失败）——那是换内核 / 换订阅才能解决
的事，不是调超时能修的。

## 订阅信息不是节点（v0.3.10）

有些机场把订阅信息也写成一条条“节点”：`剩余流量：217.95 GB`、
`距离下次重置剩余：7 天`、`套餐到期：2027-02-09`、`官网：fffaaa.cc`——
2026-12-03 真机截图里 kaixinwang 订阅最上面 4 条全指向同一个
服务器 `yx6nb6o9f8.psqw93266.space:443`，却以独立节点出现。
解析器以前没有针对性过滤，去重也去不掉它们（去重键含 label，
4 条 label 各不相同）。危害是实的：每个假节点在“测速全部节点”
里占一次串行内核测速（重载 + 最长 10 秒 /delay），还会冒充可用
节点、跑出互相矛盾的结果——同一个服务器测出超时 / 678ms /
269ms 三个结果，就是这么来的。
修法（`SubscriptionParser.swift`，三个解析路径都加）：按 label
前缀丢弃（剩余流量 / 距离下次重置 / 套餐到期 / 官网 / 到期时间 /
有效期 / 流量剩余），记进 skipped，原因“订阅信息，不是节点”，
订阅详情里能看到，不是悄悄丢。标签原文只来自那张截图，别过度
泛化——只按前缀丢，不猜别的写法。
注意：假节点是导入时过滤的，已导入的旧订阅要手动“全部刷新”
（或等 12 小时自动更新）才会消失；刷新后它们进 skipped，
不再出现在节点列表里。

## 两个服务抢一个缓存文件（v0.3.11）

2026-12-03 真机：进了空间的浏览器，显示“节点配置加载失败：
start or reload service: initialize cache-file: timeout”，空间离线。
测速（测速服务）同一时间是好的——先测速、再进空间，就进不去。

根因（sing-box 1.14.7 源码 + 本地复现都确认了）：
cache-file 是 sing-box 的 bbolt 数据库，默认叫 `cache.db`，
放在共用的 workingPath 下（`<base>/Working/cache.db`）；
打开要拿文件锁（flock），1 秒拿不到就报 timeout，最多重试
10 次。两个 CommandServer 共用一个 workingPath（Setup 是进程
全局的，改不了），默认就抢同一个 `cache.db`——测速服务先起了
锁，空间服务再起就超时。顺序反过来也一样：先进空间，测速就超时。
而且 cache-file 是无条件建的：libbox 的 newInstance 总传
PlatformLogWriter，`box.go` 一看它非空就要建 cache-file，
配置里不开也建——关是关不掉的，只能各写各的文件。
（SFI / Hiddify 都只跑一个内核，从来碰不上这个；我们一个进程
两个服务，才是异类。）

修法（`SingBoxConfig.build`）：空间配置和测速配置各写各的
cache_file.path（`cache-space.db` / `cache-test.db`，`enabled: true`
写明）。两个文件，两把锁，就不抢了。cache-file 只存 DNS 缓存 /
Clash 分组展开这些，各存各的本来就更对。

本地验证（2026-12-03，`~/sbcheck2/cachetest/`，sing-box-utls）：
两个 `sing-box run` 同一个目录、默认 `cache.db`——第二个起
`FATAL start service: initialize cache-file: timeout`，和真机
上一模一样；改成各写各的文件，两个都起来，各建各的 32KB 文件。
v0.3.11 的两个真实配置（空间 / 测速）`sing-box check` 都是
退出 0，同时 `run` 6 秒都活着，`cache-space.db` 和
`cache-test.db` 都建出来了。
教训：一个进程里两个服务，共用的东西不止配置快照——
CoreManager 注释里“最多两个服务”的那条，也要把 cache.db 算进去。

## 还是进不去：编辑保存时两个任务抢端口 + DNS 两条路（v0.3.12）

2026-12-03 真机（v0.3.11）：Ling 编辑空间保存后，浏览器一直黑屏，
muse.ai 从来没加载出来过；校验第三项“AI 首页可达”报“连不上节点服务器”，
但节点连通是 ✓ 269ms。三路并行研究（代码路径 / 网络 / 配置审计）的结论：

**1. 编辑保存时端口算错了，两个任务各配一个端口（App 的真 bug，头号原因）。**
`SpaceStore.proxyConfig` 用 `18001 + spaceIndex` 算本地监听口。
编辑表单 `CreateSpaceView.selectedProxy()` 传的是 `store.spaces.count`
（空间总数），`SpaceStore.applyProxy` 传的是真实下标。Ling 只有一个空间：
保存下来的端口是 18002，applyProxy 算出来的是 18001。
保存时两个任务并发各做一次“起内核 + 配代理”：`switchTo` 触发的
`BrowserView.task`（18002）和一个 detached 的 `applyProxy` 任务（18001）。
空间服务只有一个实例，数据仓库的 proxyConfigurations 也只有一个；
交错起来，数据仓库可能指向一个没人监听的端口，WebView 就一直黑着，
而且没有任何报错（`try?` 把错吞了，`proxyReady` 早置了 true）。
新建没事（spaces.count 恰好等于新空间的下标），只有编辑会错。
错位之后没有任何自愈：`proxySignature` 里没有 localPort，端口变了
也不会重跑 .task。
修法：编辑用真实下标（`selectedProxy` 里 `firstIndex`）；删掉
performSave 里那个 detached 的 applyProxy 任务（switchTo → BrowserView.task
已经会做同一件事，一条路就够了）；`proxySignature` 加上 localPort；
`ProxyManager.apply` 健康检查失败时把 proxyConfigurations 恢复成旧值，
别留一个死端口。

**2. 校验和浏览器走的不是同一条 DNS。**
校验（第 3 步）走测速服务 18100 + 本地系统 DNS（local-dns）；
浏览器走空间服务 + DoH（1.1.1.1 过代理）。muse.ai 在 Meta 自己的网络
（AS32934，57.144.x.x），不在 Cloudflare 后面——“Cloudflare 封 AWS 出口”
可以排除了。-1004（连不上节点服务器）的意思是：域名解析出了结果，
但 TCP 连不上——只剩两种可能：解析到的 IP 是死的（DNS 污染的典型样子），
或到 Meta 的 TCP 路径被机场出口拦了。而“269ms”只证明手机到节点服务器通，
根本不测“节点到 muse.ai”这一段。
修法（`SingBoxConfig.build`，本地 `sing-box check` + `run` 都验过）：
两个配置的 dns 块都加一条 rules——AI 首页域名（muse.ai、chatgpt.com、
chat.openai.com、claude.ai、grok.com，从 `AIProvider.chatHosts` 派生）
强制走代理里的 DoH（proxy-dns），绕开运营商 DNS；空间配置的 dns.final
由 proxy-dns 改成 local-dns——有的节点到 1.1.1.1 很慢甚至不通，DoH 一死
浏览器一个域名都解析不了，整页空白。代价说清楚：普通域名的 DNS 查询
运营商能看到（只看得到域名，流量本身还走代理、内容是加密的）；
AI 首页域名还走代理 DoH。能打开的浏览器，好过一个隐私但全黑的浏览器。

**3. 测速（testAll）和校验共用一个测速服务，没有加锁。**
testAll 会在校验中途把服务重载成别的节点，首页检查就撞上正在重载的
监听口或走了别人的节点，报 -1004。修法：`CoreManager.withTestService`
（MainActor 等待队列互斥锁），testNode 自己包一层，校验把“testNode +
首页检查”整段包进来；testNode 的本体拆成 `runTestNode`（不加锁），
锁里别再调 testNode，会死锁。

**4. 报错文案误导人。**
“连不上节点服务器”对应 -1004，经进程内内核时本地监听口是通的，
真正连不上的是“节点 → muse.ai”那一段。修法：`healthCheckFailure`
里 .local + -1004 时报“代理连不上 muse.ai”；直连代理不改。
另外：就算网络层完全修通，登录那一步还可能撞上 Meta 的地区限制
（中国不在上线国家，日本是已上线的）——“能打开页面 ≠ 能登录使用”。

本地验证（2026-12-03，`~/sbcheck2/audit0312/`，sing-box-utls）：
按新 build() 逻辑手写的空间 / 测速配置（AI 域名 rules + final local-dns），
`sing-box check` 都是退出 0，同时 `run`：18001、18100、18101 三个口
都起来了。34 个追踪域名黑名单没有拦 muse.ai（日志里请求正常走到
代理出站），`auto_detect_interface`、`ipv4_only`、mixed 入站都没问题——
配置层面除了 DNS，没有别的分歧点。

## Reality 握手：VLESS 全超时，ANYTLS 全通（v0.3.11）

2026-12-03 真机：同一批订阅，AnyTLS 节点测速出数字（日本 62ms），
VLESS 节点全是“节点不通或请求超时”，同一个 host 上 AnyTLS 通、
VLESS 不通——DNS、TCP、内核都没问题，问题在 VLESS 握手那一层。

先排掉的猜想：ML-KEM 密钥没发。本地抓了一个 Reality 握手的
ClientHello（`~/sbcheck2/v039-reality-hello.json` + `/tmp/cap_hello.py`，
1791 字节）：supported_groups 里有 `0x11ec`（X25519MLKEM768），
key_share 里它排第一、1216 字节。sing-box 1.14.5 已经删掉了
1.14.4 里那个把混合 share 过滤掉的代码——密钥发了，服务器照样拒。

真凶：Reality 会话 ID 里客户端报的版本号。sing-box 1.14.7 的
`common/tls/reality_client.go` 把 SessionId 前三字节写死成
`1, 8, 2`（版本 1.8.2）。新版 Xray 服务器有 `minClientVer`
（26.7.11–26.7.28 默认 26.3.27；26.9.8+ 取消了默认值但运营者
仍可显式设置），低于下限的客户端直接被当成普通访客转发到
伪装站——握手失败，界面上只显示超时。机场面板（3x-ui 配
Xray 26.9.8–26.11.x 是当前主流）一旦设了最低版本，所有
sing-box 客户端全灭；之前那个 386ms 成功的 VLESS 节点，
只是那台服务器版本旧、没设这道关。
验证过的两个修复都改这一处：Tunl 的 `reality-xray.patch`
改成 26.3.27；Hiddify 的 fork 直接报 26.10.17（文档原话：
“旧版本 sing-box 发送的 1.8.1 会被设置了最低版本的服务器拒绝”）。

修法（`patches/reality-xray.patch`，v0.3.11）：
1. 会话 ID 版本 `1, 8, 2 → 26, 10, 17`（取 Hiddify 的值，
   比 Tunl 的 26.3.27 更经得起服务器把下限设得更高）。
2. 认证密钥兜底：`keyShareKeys.Ecdhe` 为空时用
   `keyShareKeys.MlkemEcdhe`（指纹只发混合 share 时普通
   Ecdhe 是空的；Xray 自己的客户端就是这么做的，Tunl 同款）。
补丁在 `scripts/build-libbox.sh` 里克隆 sing-box v1.14.7 后
`git apply`，贴不上就直接失败；`.github/workflows/ios.yml`
里的 libbox 缓存 key 升了一位（slim2-reality1），强制重编。
注意 Tunl 的原补丁**不能直接套**：它是针对带 ML-KEM 过滤的
老版本写的（过滤那段 + 版本 1.8.1 + `PutUint64` 的会话 ID
布局），1.14.7 里过滤已经没了、版本是 1.8.2、布局是
`PutUint32`——我们的补丁是按 1.14.7 的文件重写的。

本地验证（2026-12-03）：补丁干净贴上 1.14.7；
`go build -tags with_utls ./common/tls/` 过；
整包 `go build -tags with_utls,with_clash_api` 编出 53.7MB
二进制；重抓 ClientHello——MLKEM share 还在第一位（1216 字节），
握手构造没坏。版本号在会话 ID 里是加密的，抓包看不到，
只能靠代码核对 + 真机验证。
顺带修的两处：Clash 解析器 Reality 参数认 snake_case
（`public_key` / `short_id` / `client_fingerprint`，kebab-case
优先）——只认 kebab-case 时，那种订阅的 Reality 参数全丢，
节点被当成普通 TLS 去握 Reality 服务器，症状和版本号关
一模一样；测速失败时报错里标是不是 Reality
（“节点不通或请求超时（Reality）”），下次再失败一眼就能
区分是解析问题还是握手问题。

诚实边界：我这边没有机场那种新版 Xray 服务器，本地没法
百分百验出来；补丁抄的是已经验证能通的 Hiddify / Tunl 的做法。
如果这一版 VLESS 还是不行，下一步就是 Throne 那种双核心
（VLESS 走 Xray）或先用能通的 ANYTLS 节点顶着——那个工程
大了，不现在启动。升级 sing-box 也没用：1.14.7 就是最新稳定版，
上游 issue #4520 至今 open。

## 本地 DNS：用手机自己的系统解析器（v0.3.8）

local-dns 从写死的 `{"type": "udp", "server": "223.5.5.5"}`
改成 `{"type": "local"}`——sing-box 内置的系统解析器
（Darwin 上走系统 DNS 配置）。小火箭、Clash 都是这么做的：
写死的公共 DNS 在有的网络上很慢，节点域名和测速地址每次
都要重新解析，慢一次就拖垮整个测速。系统解析器是手机配好
的 DNS，又快又稳。出站服务器自己的域名本来就必须用本地
DNS 解析（没连上代理之前，解析它不能过代理），所以这个
改动浏览和测速都受益。浏览的域名解析还是走 proxy-dns
（DoH 过代理），不泄露，这是隐私底线。

## VLESS Reality（v0.3.8）

订阅里的 VLESS 节点很多是 Reality（握手看起来和正常网站
一样）。解析和配置以前根本没有 Reality，内核按普通 TLS
去握手，服务器直接拒绝——2026-12-03 之前所有 VLESS 全
超时就是这个原因。现在三处都认 Reality：
vless:// 链接的 `pbk` / `sid` / `fp`（`security=reality`
也算 TLS），Clash 的 `reality-opts`（public-key / short-id，
块式和流式都认）+ `client-fingerprint`，sing-box JSON 的
`tls.reality` / `tls.utls`。配置里 Reality 节点带 `utls`
（指纹默认 chrome）+ `reality`（公钥 + 短 ID）；
Reality 强制要求 uTLS（sing-box 的 reality_client 没它
直接报错），好在编译参数里本来就有 `with_utls`，不用加。
注意 sing-box 的 Reality 没有 `support-x25519mlkem768`
这个字段（那是 mihomo / Xray 的东西）：服务器强制要求
ML-KEM 时可能会失败，届时再看。
**指纹要归一化**：uTLS 指纹是封闭枚举（option/tls.go，15 个值），
订阅里写了枚举外的值，整个配置会被拒，reload 失败——本地验过，
`unknown uTLS fingerprint: notachrome`，check 退出 1。
`tlsObject` 里先归一化，未知值一律回落 chrome。

## 传输：sing-box 1.14 只有 5 种，没有 XHTTP（v0.3.8）

`option/v2ray_transport.go` 的枚举：http、ws、quic、grpc、
httpupgrade——**没有 XHTTP**。所以：
- ws / grpc / http（h2）/ httpupgrade 支持，配置里按订阅的
  path / host 写；grpc 的服务名在 `serviceName`（链接）/
  `grpc-service-name`（Clash）/ `service_name`（sing-box JSON）
  里，不在 path 里。h2 / httpupgrade / quic 的形状本地用
  `sing-box check` 验过（h2、httpupgrade 退出 0）。
- **quic 有枚举、但跑不起来**：QUIC 传输要编译参数
  `with_quic`，我们的 libbox 编译时没开（tags 只有
  `with_utls,with_clash_api`）——本地验过，带 quic 传输的
  配置 check 直接失败（"QUIC is not included in this build"）。
  所以 quic 节点也在导入时跳过；想支持它得把 with_quic
  加回编译参数（包会变大，见“还没做的事”）。
- 订阅里写了 xhttp / splithttp / kcp / quic 的节点，解析器在
  导入时就记为跳过、写明原因（`supportedNetworks`），不建
  一个握不上手的配置——放进去也只会测速超时。
  以前版本已导入、存在 subscriptions.json 里的这种节点，
  `transportObject` 会直接抛错（不再悄悄回 nil 走 TCP 兜底），
  界面显示“节点配置有问题：暂不支持 xhttp 传输”——
  下次订阅刷新（12 小时自动 / 手动“全部刷新”）会重新解析，
  变成跳过、写明原因。
- 如果 Ling 的 VLESS 节点真是 XHTTP，sing-box 这条路走不通，
  得换内核（mihomo / Xray 才有 XHTTP）或者换订阅——
  这是 v0.3.8 的已知边界，不是解析 bug。
- 指纹枚举是同一类坑（见上面“VLESS Reality”一节的归一化）。

## 指纹注入（v0.3.8，`FingerprintScript.swift`）

只改 UA 是不够的——页面里读到的时区、语言、屏幕、WebGL
还是真机的值，和空间身份对不上。现在一个 WKUserScript
（document start，全帧）把页面能读到的全改成空间固定
指纹里的值，做法抄 fingerprint-suite（原型 getter 用
Proxy 包装，toString 还是原生的）和 Camoufox（一致性规则）。
改的：navigator、screen、WebGL（只改厂商和渲染器两个
字符串）、Intl + Date（时区按日期现算，夏令时自动对上）。
堵死的：WebRTC（会泄真实 IP）、WebTransport、WebAuthn
（都会绕过代理直接请求）。不改的：innerWidth /
innerHeight / devicePixelRatio（页面按真实尺寸布局）、
deviceMemory / userAgentData（Safari 里不存在）、
不声称非 Apple 显卡、不定义 `window.chrome`。
机型只从屏幕吻合的原型里挑（`random(region:screenSize:)`，
屏幕必须取真机的）。本地用 node 验过 32 项全过。
菜单里有“安全检测”，在这个空间自己的浏览器里打开
leaks.psylo.app 自查。
诚实地记：Workers / Worklets 里注不进去（WKWebView 公开
API 的硬限制）；同机多空间的硬件指纹本来就是一样的，
跨空间隔离的是 Cookie / 存储 / IP，不是硬件身份。

## 失败要说得出在哪一步

以前错误全吞掉，只剩一个“超时”，查了一晚上才知道是配置格式问题。
现在每个步骤都包一层 `CoreError`（初始化 / 创建 / 启动 / 加载配置），
再把底层那句话原样带上；健康检查也一样，超时、拒连、找不到节点，
各有各的说法。界面上直接显示给用户看，别让用户靠猜。

## 安全清单（和以前一样，一条不能少）

- 失败就离线：内核起不来、配置错了、节点连不上，空间就是离线。
- DNS 走代理：浏览器的域名解析由内核做，不走本机 DNS。
  （出站服务器自己的域名必须用本地 DNS 解析，那是连代理
  之前的事，不算浏览泄露。）
- 一个空间一个内核、一个本地端口、一个数据仓库，空间之间不串。
- 节点密码、UUID 只存在本地 subscriptions.json（v0.2 进 Keychain），
  不上传、不记日志。
- 内核日志只打 warn 级，不记节点凭证。
- 指纹注入：页面里读到的时区、语言、屏幕、WebGL 全是空间
  固定指纹里的值（v0.3.8）；WebRTC / WebTransport / WebAuthn
  默认堵死；dns-prefetch 剥离（尽力而为，公开 API 没有真开关）。
- 本地验证的边界要诚实写下来：沙箱的网关会拦截盒子自己的
  HTTP 客户端（Go 默认请求头被当成非浏览器流量），所以
  “穿真节点测出一个真实毫秒数”在本地验不了，最终数字
  要在真机上用真节点确认。不要把本地没验过的说成验过了。

## 还没做的事（v0.3 之后）

- Hysteria2 / TUIC 出站（要 QUIC 传输的订阅字段，编内核时把
  `with_quic` 加回来；WireGuard 出站同理，把 `with_wireguard` 加回来）。
  顺带：`with_quic` 加回来之后，QUIC 传输的 VLESS 节点也能跑——
  现在解析器在导入时就跳过它们（"QUIC 传输暂不支持"），
  加回 tag 后要把 quic 放回 `supportedNetworks`。
- 内核的流量统计（每个空间用了多少，SFI 的 CommandClient 有现成的接口）。
- 拦截规则订阅更新：现在黑名单是写死的几十个域名，以后跟着
  AdGuard / EasyList / hagezi 的订阅更新。
