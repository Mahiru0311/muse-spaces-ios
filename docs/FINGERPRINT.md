# 指纹：怎么做才安全

## 一句话

指纹安全不靠“随机”，靠“像真的一样”。
一个和真实设备处处吻合的指纹，比一个随机拼出来的指纹安全得多——
检测方看的不是“这个指纹见没见过”，而是“这个指纹内部自不自洽”。

## 危险的做法（不要做）

- **逐项随机拼**：屏幕取 iPhone 15 的，内存取 iPhone 17 的，
  UA 取 iOS 26 的，时区取东京的——各部分对不上，检测方一眼看出来。
- **每次启动换一个**：同一个账号今天是 iPhone 16、明天是 iPhone 15，
  等于主动告诉对方“这是假的”。
- **只改 UA**：UA 说是 iPhone，屏幕、触控点、WebGL、Canvas
  全是另一台设备，改了等于没改。

## 我们的做法

1. **先选真实机型原型，再整套取参数**（fingerprint-suite /
   Camoufox / Persona Studio 的做法）：
   9 个真实 iPhone 机型（15 / 15 Pro / 15 Pro Max / 16 / 16 Pro /
   16 Pro Max / 16e / 17 / 17 Pro Max），每个原型自带真实屏幕点数、
   核心数、内存；iOS 版本、Safari 版本、触控点（5）、色深（24）、
   WebGL（Apple GPU）和这个原型一起取，不混搭。
2. **只生成一次，创建后不能改**：一个空间一个指纹，终身不变。
   改指纹等于换了一个人，会被关联。
3. **语言、时区、IP 三者一致**：浏览器语言固定 en-US，
   时区按代理国家生成（美国→美东、日本→东京、新加坡、英国、德国），
   每次切空间都做一致性检查，不一致就离线，不直连。
4. **WebRTC 已屏蔽**：不泄露本地 IP。
5. **DNS 走代理**：不泄露真实解析记录。
6. **注入在 v0.2**：WKUserScript 在页面加载时注入隐身脚本
   （隐藏 webdriver、修补 navigator / WebGL / Canvas / 音频指纹），
   对照表是 puppeteer-extra 的 stealth 插件 + Kuri + Spider。
   v0.1 只靠固定 UA + 时区/语言，注入还没写。
7. **不记录、不上传指纹**：指纹只存在本地 spaces.json，
   不同空间的指纹互相不共享。

## 参考项目（都在 App 内致谢）

- **apify/fingerprint-suite**（Apache-2.0）：指纹生成器 + 注入器，
  用真实浏览器指纹数据集，一次取一整套互相吻合的属性。
- **daijro/camoufox**（MPL-2.0）：反检测浏览器，
  指纹来自真实浏览器数据。
- **berstend/puppeteer-extra**（MIT）：stealth 插件，
  隐身补丁的对照表。
- **spider-rs/spider**（MIT）：指纹与隐身脚本的生成方法。
- **justrach/kuri**（—）：隐身补丁。
- **TechQaiser/persona-studio**（MIT）：原型优先的指纹生成。
- **mullvad/mullvad-browser**（—）：统一指纹的思路（Tor 式：
  所有人用同一个指纹，谁也认不出谁）。我们对比过：统一指纹在
  iOS 上做不出来——WKWebView 拿不到改 Canvas / 音频指纹的口子，
  而且一个“所有人一样”的指纹本身就很显眼；所以我们选了
  “真实机型整套取指纹”的做法。
- **arkenfox/user.js**（MIT）：Firefox 隐私加固清单，
  我们安全清单的对照表：屏蔽 WebRTC、DNS 走代理、抗指纹追踪。

## 订阅节点怎么用起来的（v0.3 内核，已做完）

Ling 的订阅里全是 VMess / VLESS / Trojan / SS 节点，
这些协议 WKWebView 的代理接口不直接支持，需要一个进程内代理内核
把协议翻译成 HTTP CONNECT，再交给每空间的本地监听
（127.0.0.1:18001 起）。v0.3 就是这个内核，已做完：

- **内核选 sing-box 的 libbox**：`SagerNet/sing-box` 仓库里
  `experimental/libbox` 就是给 iOS 用的库（Hiddify 也用它），
  用 gomobile 编成 XCFramework，Swift 直接调。
  mihomo 那边没有现成的 iOS 库（FlClash 用的 libclash 仓库不存在了），
  所以选 libbox，不选 Libclash。
- **构建**：CI 里装 Go + gomobile，编出 XCFramework 再编 App；
  每个空间一个 libbox 实例，监听自己的本地端口，节点固定不跳。
- **安全不变**：内核只跑在 App 进程里，只给这个空间的浏览器用，
  不走系统 TUN，不碰别的 App；失败照样断网，不直连。
- 完整说明见 `docs/CORE.md`。
