import WebKit

/// Builds one WKWebView per Space — and only one at a time.
/// iOS 17+: `WKWebsiteDataStore(forIdentifier:)` gives a persistent,
/// isolated store per Space. A page in Space A cannot read Space B's
/// cookies, localStorage or cache, because it never gets B's store.
@MainActor
enum WebViewFactory {
    @available(iOS 17.0, *)
    static func makeWebView(for space: Space) -> WKWebView {
        CrashTrace.log("WebViewFactory.makeWebView store")
        let dataStore = WKWebsiteDataStore(forIdentifier: space.dataStoreID)
        if dataStore.proxyConfigurations.isEmpty,
           let configs = try? ProxyManager.proxyConfigurations(for: space.proxy) {
            CrashTrace.log("WebViewFactory.makeWebView proxyAssign")
            dataStore.proxyConfigurations = configs
        }
        CrashTrace.log("WebViewFactory.makeWebView config")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        if space.lockdownMode {
            CrashTrace.log("WebViewFactory.makeWebView lockdown")
            config.defaultWebpagePreferences.isLockdownModeEnabled = true
        }
        // 注意：不要在这里给每个 WebView 一个新的 WKProcessPool
        // （v0.3.15 试过，翻车了）：新 processPool 会让 WebKit
        // 换一个数据仓库实例，apply() 配的 proxyConfigurations
        // 配不到这个 WebView 真正用的实例上，读回来是空的，
        // 浏览器直接显示“代理没有配上”（2026-12-03 真机）。
        // 所以用默认 processPool（和 v0.3.13 一样），
        // 代理配到 WebView 真正用的实例上这件事，
        // 由 MuseWebView.makeUIView 里直接对
        // webView.configuration.websiteDataStore 再配一次来保证
        // （见 BrowserView，v0.3.16）。
        // No shared process pool across Spaces: default pool is per-config
        // when the data store differs; do not set a shared pool here.
        CrashTrace.log("WebViewFactory.makeWebView scripts")
        addPrivacyScripts(to: config, fingerprint: space.fingerprint, seed: space.canvasFarbling ? space.identitySeed : 0)
        CrashTrace.log("WebViewFactory.makeWebView initWKWebView")
        let webView = WKWebView(frame: .zero, configuration: config)
        CrashTrace.log("WebViewFactory.makeWebView userAgent")
        webView.customUserAgent = space.fingerprint.userAgent
        CrashTrace.log("WebViewFactory.makeWebView done")
        return webView
    }

    /// 隐私脚本（DuckDuckGo / Brave / Firefox / Psylo 的做法，
    /// 都是公开的注入脚本，不用私有 API）：
    /// 1. GPC（Global Privacy Control）：告诉网站“不要卖我的数据”，
    ///    `navigator.globalPrivacyControl = true`。请求头 Sec-GPC
    ///    公开 API 加不上（WKWebView 改不了所有请求的头），
    ///    JS 信号是现在能做的部分。
    /// 2. 删 dns-prefetch：网页里的 `<link rel="dns-prefetch">`
    ///    会绕过代理直接解析域名（Mysk / Psylo 2026 年 8 月发现的
    ///    WebKit 代理绕过三件套之一），页面加载前就删掉，
    ///    后面动态加的也用 MutationObserver 盯着删。
    ///    注意：这只是尽力而为——WebKit 在解析 <head> 时可能
    ///    在脚本跑起来之前就已经触发了预取，公开 API 里没有
    ///    真正的开关。只有系统级隧道能彻底堵住它。
    /// 3. 指纹注入（FingerprintScript）：页面里读到的时区、语言、
    ///    屏幕、WebGL，全改成这个空间固定指纹里的值；WebRTC /
    ///    WebTransport / WebAuthn 三个泄漏口默认堵死。
    ///    注入时机都是 document start，全帧（含子帧）。
    private static func addPrivacyScripts(to config: WKWebViewConfiguration, fingerprint: FingerprintProfile, seed: UInt32) {
        let controller = config.userContentController
        controller.addUserScript(WKUserScript(
            source: "Object.defineProperty(navigator,'globalPrivacyControl',{get:function(){return true},configurable:true});",
            injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.addUserScript(WKUserScript(
            source: """
                (function(){
                  function strip(){try{document.querySelectorAll('link[rel="dns-prefetch"]').forEach(function(e){e.remove();});}catch(_){}}
                  function watch(){var r=document.documentElement;if(!r){return;}new MutationObserver(function(){strip();}).observe(r,{childList:true,subtree:true});}
                  strip();
                  if(document.readyState==='loading'){document.addEventListener('DOMContentLoaded',function(){strip();watch();});}else{watch();}
                })();
                """,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // 再加一道：<meta http-equiv="x-dns-prefetch-control" content="off">
        // 告诉浏览器根本不要预取 DNS（Chrome / Firefox 的标准开关，
        // WebKit 也认）。只删 link 标签不够——WebKit 在解析 <head>
        // 时可能在脚本跑起来之前就已经触发了预取（真机上
        // leaks.psylo.app 的 <link> dns-prefetch 一栏直接显示
        // 中国移动的解析器，2026-12-03）。这个 meta 标签插在
        // head 最前面，越早越好；子帧也要（forMainFrameOnly: false）。
        // 注意：公开 API 里没有真正的预取总开关，这是能做的上限，
        // 只有系统级隧道能彻底堵住它。配合 final=proxy-dns（v0.3.14），
        // 正常浏览的 DNS 不再走系统解析器。
        controller.addUserScript(WKUserScript(
            source: """
                (function(){
                  try {
                    var m = document.createElement('meta');
                    m.setAttribute('http-equiv', 'x-dns-prefetch-control');
                    m.setAttribute('content', 'off');
                    var h = document.head || document.documentElement;
                    if (h) { h.insertBefore(m, h.firstChild); }
                  } catch (_) {}
                })();
                """,
            injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.addUserScript(FingerprintScript.userScript(for: fingerprint, seed: seed))
    }

    @available(iOS 17.0, *)
    static func verifyBinding(_ webView: WKWebView, expected: UUID) -> Bool {
        // Same check as ldjx7's verify_desktop_profile_binding, iOS side:
        // the live store's identifier must equal the Space's UUID.
        guard let actual = webView.configuration.websiteDataStore.identifier else { return false }
        return actual.uuidString.lowercased() == expected.uuidString.lowercased()
    }
}
