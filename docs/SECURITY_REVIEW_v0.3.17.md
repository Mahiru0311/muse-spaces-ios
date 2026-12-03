# Muse Spaces 安全审查记录 — v0.3.17

## 本轮已改

1. `spaces.json`、`subscriptions.json` 使用 AES-256-GCM（CryptoKit AES.GCM）加密。
2. 随机 256-bit 密钥存入 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` Keychain 项，不同步到 iCloud Keychain。
3. 旧版明文 JSON 在解码成功后迁移；加密失败、解密失败或 JSON 解码失败时，不把文件当空数据覆盖。
4. ATS 不再使用全局 `NSAllowsArbitraryLoads`，改为 `NSAllowsArbitraryLoadsInWebContent` 与 `NSAllowsLocalNetworking`。
5. 主页面只保留 Space 头像，菜单只负责 Space 切换、新建和进入设置。
6. 最低系统版本调整为 iOS 26，使用原生 Liquid Glass API。

## 当前仍未解决 / 不得对外宣称已解决

- WebKit 的独立 `WKWebsiteDataStore` 是网站数据隔离，不是独立硬件指纹，也不是独立 OS 进程。
- 当前 `FingerprintScript.swift` 会覆盖多个 Navigator、Screen、WebGL、时区字段；需要逐项对照真实设备值、WebKit 原生行为与 CreepJS 测试。不得承诺网站无法识别或完全防检测。
- 当前 `Space` 的代理凭证字段与订阅节点对象曾经保存在明文 JSON；本轮已加密 app-owned JSON，但旧版文件迁移必须在真机升级路径验证。
- WebKit 的 `proxyConfigurations` 必须在每个支持的 iOS 26.x 真机系统上重新验证，尤其 DNS、IPv6、WebRTC、WebTransport、WebAuthn、QUIC、预取与连接池行为。
- `setupConfirmed` / Cookie 检查不是账号身份验证。Cookie 存在不能证明具体登录账号；一个空间一个账号主要依赖独立数据仓库和用户不在同一空间切换账号的规则。
- AES-GCM 加密不等于 WebKit Cookie 数据库由应用自行加密；网站数据的静态保护仍由 iOS / WebKit 沙盒与系统数据保护机制负责。
- 当前无法在 Linux 环境完成 Xcode 26 / iOS 26 SDK 编译与真机验证。

## 发布前必须验收

- 从旧版本覆盖安装，确认两个旧 JSON 都成功迁移并且所有 Space / 订阅 / 节点凭证完整。
- 重新启动、强制退出、设备重启、首次解锁前后，确认 Keychain 和文件保护行为正常。
- 人为破坏加密文件，确认应用不会创建默认 Space 并覆盖原文件。
- 两个空间分别登录不同测试账号，反复切换，确认 Cookie、localStorage、IndexedDB、Cache Storage 不串。
- 代理故障、内核崩溃、节点切换、DNS 失败时，确认页面不回退直连。
- 真机运行 DNS / IPv4 / IPv6 / WebRTC / WebTransport 检测，并记录系统版本与结果。
- 对比原生 Safari UA、navigator、screen、WebGL、Canvas、Audio、字体和 TLS 行为；在审计完成前不要声称独立指纹。
- 检查 Liquid Glass 在浅色/深色模式、键盘弹出、动态字体和不同尺寸 iPhone 上的实际表现。
