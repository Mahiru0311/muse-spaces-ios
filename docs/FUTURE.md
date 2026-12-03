# 以后：不只 Muse，AI 安全为主

> 这是方向，不是已做的功能。标着“以后”的项目已经进了设置里的致谢，
> 是我们接下来要做的事的参考，不是现在就用上的代码。
> 本地模型和多模型工作台不在里面了——2026-12-03 Ling 定了：
> 没必要，以后就是浏览器，别的 AI 直接换网址登录官网就行。

## 不只 Muse：一个空间一个 AI，网址自己换

每个空间是一个 AI 的账号：Muse、ChatGPT、Claude、Grok，
或者用户自己填的网址（Gemini、豆包、Kimi……）。
做法不变——一个空间一个独立的数据仓库、一个独立的指纹、
一个独立的代理，换 AI 只换网址和登录，隔离的规矩一个不少。
不用我们内置一堆 AI：新建空间时选一个 AI，首页就是它的官网，
想换就自己改网址。

死规矩（Ling 定的）：**一个空间只能登录一个账号、一个 AI**。
在 Muse 空间里点开 ChatGPT 的登录页，导航守卫直接拦下并提示；
换 AI 就新建一个空间，或者在编辑里换——换了就清空旧 AI 的登录，
一个空间里永远攒不下两个 AI 的账号。

## AI 安全为主：发之前脱敏，回来加护栏

AI 再方便，也不能把隐私直接发过去。以后每个空间默认开两道：

- **发之前脱敏**：**Presidio**（microsoft/presidio，MIT）——
  发给 AI 之前，先把名字、电话、地址、身份证号这些隐私
  检测出来、打码或换成假名再发；AI 回来的答案里再换回来。
- **回来加护栏**：**Guardrails AI**（guardrails-ai/guardrails，Apache-2.0）——
  AI 的回答先校验一遍：格式不对、内容不合规的，拦下来再显示。

已经做上的拦截（不用等以后）：

- **去追踪参数**：**Brave iOS**（brave/brave-ios，MPL-2.0）的做法——
  打开链接前去掉 utm_*/fbclid/gclid 这些追踪参数。
- **内核黑名单**：**uBlock Origin**（gorhill/uBlock，GPL-3.0）、
  **AdGuard Filters**、**EasyList**、**hagezi DNS 黑名单**的清单——
  追踪 / 广告域名在内核路由层直接拒掉，请求不出手机。
- **一键清除**：**DuckDuckGo**（duckduckgo/apple-browsers，Apache-2.0）的
  Fire Button——菜单里“清除这个空间的浏览数据”，点一下就干净。
- **GPC**：同样来自 DuckDuckGo / Brave / Firefox——
  `navigator.globalPrivacyControl = true`，告诉网站不要卖我的数据。
- **删 dns-prefetch**：**Psylo**（Mysk，2026 年 8 月）的做法——
  网页里的 dns-prefetch 会绕过代理直接解析域名，加载前就删掉。
- **AnyTLS 节点能用了**：**AnyTLS**（anytls/anytls-go）——
  订阅里的 AnyTLS 节点走 sing-box 原生出站，不用额外编译参数。
- **导入数得清**：订阅有多少节点，界面上就要有多少交代——
  跳过的节点列出名字和原因，不能悄悄少了。
- **新建空间先校验**：**ldjx7** 加账号前检查会话的做法 +
  小火箭 / Stash 先测速的做法——指纹、节点、AI 首页全通过了
  才进浏览器；登录完点右上角的“保存”，空间才算真正建好。

## 别人想到了，我们还没做的

安全这件事，抄作业要抄全。这是 2026-12-03 这一轮从别的项目里
对出来的、我们还没有的（按优先级）：

1. **Total Cookie Protection**（Firefox iOS，mozilla-mobile/firefox-ios）：
   一个空间里，不同网站的 Cookie 也要按站点隔离。
   现在是按空间隔离（一个空间一个数据仓库），空间里不同网站之间
   还能串——以后空间里再按站点分。
2. **letterboxing**（Firefox，mozilla-firefox/firefox，Tor Uplift 的做法）：
   窗口尺寸取整，不暴露真实屏幕尺寸。我们的指纹用真实机型尺寸，
   分屏 / 横竖屏切换时尺寸会变，取整能少暴露一点。
3. **Vanadium 硬化清单**（GrapheneOS/Vanadium）：JIT 默认关、
   按站点隔离、WebView 加固——逐项对照，看哪些能在 WKWebView 上做。
4. **WebTransport / WebAuthn 的绕过**（Psylo / Mysk）：
   这两个绕过项公开 API 关不掉，要等别的办法（内容拦截规则
   或等苹果在 WebKit 里给开关）。
5. **拦截规则订阅更新**（AdGuard / EasyList / hagezi）：
   现在内核黑名单是写死的几十个域名，以后跟着订阅更新，
   像代理订阅一样能拉取、能更新。
6. **隐私测试页**：每次改完安全项，在 `leaks.psylo.app` 和
   `coveryourtracks.eff.org` 上跑一遍，看还漏什么。

## 最独立，特别安全：不变的三条

1. **一个空间就是一个人**：数据仓库、指纹、代理、内核，
   全部按空间分，空间之间不串；一个空间一个 AI，绝不混登。
2. **失败就离线**：代理没配好、内核没起来、节点不通，
   都是离线，永远不会悄悄直连。
3. **能本地就不上云**：拦截、脱敏、去追踪都在手机上做——
   数据不出手机的，就不出手机。
