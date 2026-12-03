import Foundation
import WebKit

/// 指纹注入脚本：让页面里看到的，和空间的固定身份完全一致。
///
/// 为什么需要它：只改 UA（customUserAgent）是不够的——页面里
/// `navigator.platform`、`navigator.language`、`screen.width`、
/// `new Date().getTimezoneOffset()`、`WebGL` 这些读出来的还是
/// 真机的值，和空间里那个“假身份”（比如 iPhone 16 Pro、纽约时区）
/// 对不上，懂行的检测一眼就能看出来。注入脚本就是把页面能读到的
/// 这些值，全改成空间指纹里的值。
///
/// 做法是抄 fingerprint-suite（apify）和 Camoufox 那一套
/// （都是公开项目，致谢里有）：
/// - 值只取自 profile（创建空间时生成一次，之后不变），每次加载
///   注入的都是同一份——一致性就是安全。同一个身份每次都呈现
///   同样的值；变了反而像伪造（Camoufox 的 identity_seed 就是这个意思）。
/// - 不直接替换属性，包一层 Proxy 转发给原来的 getter
///   （fingerprint-suite 的 overrideGetterWithProxy）：`toString()`
///   还是原生的，属性描述符（可写/可枚举/可配置）也原样保留，
///   检测方看不出这个 getter 被动过。
/// - 不伪造的东西（Camoufox 的规矩）：`innerWidth` / `innerHeight` /
///   `devicePixelRatio` 不改（页面按真实尺寸布局，改了就对不上）；
///   `deviceMemory` / `userAgentData` 在 Safari 里根本不存在，不加；
///   不声称一个非 Apple 的显卡；不定义 `window.chrome`；
///   不伪造 Chrome 插件列表；不每次加载随机变。
/// - 时区是最难的一块（入口最多）：`getTimezoneOffset`、
///   `Date.toString`、`Intl.DateTimeFormat` 都要改成固定时区，
///   还要算对夏令时（偏移按日期现算，不写死）。
/// - 泄漏口默认堵死：WebRTC（会泄真实 IP）、WebTransport、
///   WebAuthn（会绕过代理直接请求），还有 dns-prefetch
///   （WebViewFactory 里已有的剥离脚本）。Muse 登录用不上
///   这些，堵了不影响聊天。
/// - 注意 Workers / Worklets 里注不进去（WKWebView 公开 API
///   的硬限制），这是结构性的缺口，诚实地记在这里，不假装修好了。
enum FingerprintScript {
    /// 从空间的固定指纹生成一个 WKUserScript（document start，全帧）。
    /// 调用方在 makeWebView 里把它加进 userContentController。
    static func userScript(for profile: FingerprintProfile, seed: UInt32 = 0) -> WKUserScript {
        WKUserScript(source: source(for: profile, seed: seed),
                     injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    /// 指纹 JSON（只含页面需要的值，不含敏感信息），嵌进脚本里。
    private static func profileJSON(for profile: FingerprintProfile, seed: UInt32) -> String {
        let appVersion = profile.userAgent.hasPrefix("Mozilla/")
            ? String(profile.userAgent.dropFirst("Mozilla/".count))
            : profile.userAgent
        let dict: [String: Any] = [
            "userAgent": profile.userAgent,
            "appVersion": appVersion,
            "platform": profile.platform,
            "language": profile.language,
            "languages": [profile.language, "en"],
            "hardwareConcurrency": profile.hardwareConcurrency,
            "maxTouchPoints": profile.maxTouchPoints,
            "vendor": "Apple Computer, Inc.",
            "screenWidth": profile.screenWidth,
            "screenHeight": profile.screenHeight,
            "colorDepth": profile.colorDepth,
            "webglVendor": profile.webGLVendor,
            "webglRenderer": profile.webGLRenderer,
            "timeZone": profile.timeZoneID,
            "seed": seed,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    /// 注入脚本正文。每个改动都独立 try/catch——一个失败不影响
    /// 其他的，更不能把页面搞崩（脚本跑在页面里，崩了就是用户崩了）。
    static func source(for profile: FingerprintProfile, seed: UInt32 = 0) -> String {
        let json = profileJSON(for: profile, seed: seed)
        return """
        (function(){
        "use strict";
        var P = \(json);
        // ---- 工具：包一层 Proxy 转发给原来的 getter ----
        // 直接替换属性，toString() 会暴露（"function () { return value; }"）；
        // 包 Proxy 转发给原生的 getter，toString 还是原生的，
        // 属性描述符也原样保留。fingerprint-suite 的做法。
        // 沿原型链找属性在哪一层（比如 getUserMedia 在
        // MediaDevices.prototype 上，不在 mediaDevices 实例自己身上）。
        function findDescriptor(obj, prop) {
          var target = obj;
          while (target) {
            var desc = Object.getOwnPropertyDescriptor(target, prop);
            if (desc) { return desc; }
            target = Object.getPrototypeOf(target);
          }
          return null;
        }
        function spoofGet(obj, prop, value) {
          try {
            var desc = findDescriptor(obj, prop);
            if (!desc || typeof desc.get !== "function") { return; }
            var origGet = desc.get;
            var proxied = new Proxy(origGet, {
              apply: function(target, thisArg, args) { return value; }
            });
            // 定义在传进来的对象自己身上：原型上的属性就改原型，
            // 实例上的属性就遮住原型——两种都对。
            Object.defineProperty(obj, prop, {
              get: proxied,
              configurable: desc.configurable !== false,
              enumerable: desc.enumerable === true
            });
          } catch (e) {}
        }
        function spoofMethod(obj, prop, fn) {
          try {
            var desc = findDescriptor(obj, prop);
            if (!desc || typeof desc.value !== "function") { return; }
            var orig = desc.value;
            var proxied = new Proxy(orig, {
              apply: function(target, thisArg, args) { return fn.call(thisArg, orig, args); }
            });
            Object.defineProperty(obj, prop, {
              value: proxied,
              writable: desc.writable !== false,
              configurable: desc.configurable !== false,
              enumerable: desc.enumerable === true
            });
          } catch (e) {}
        }
        // ---- navigator：平台、语言、核心数、触控、厂商 ----
        // 注意：webdriver 在 Safari 里本来就不存在（undefined），
        // 不把它设成 false——多出一个属性本身就是破绽。
        // 只在它万一出现时删掉。
        try {
          spoofGet(Navigator.prototype, "userAgent", P.userAgent);
          spoofGet(Navigator.prototype, "appVersion", P.appVersion);
          spoofGet(Navigator.prototype, "platform", P.platform);
          spoofGet(Navigator.prototype, "language", P.language);
          spoofGet(Navigator.prototype, "languages", P.languages);
          spoofGet(Navigator.prototype, "hardwareConcurrency", P.hardwareConcurrency);
          spoofGet(Navigator.prototype, "maxTouchPoints", P.maxTouchPoints);
          spoofGet(Navigator.prototype, "vendor", P.vendor);
          if ("webdriver" in Navigator.prototype) {
            try { delete Navigator.prototype.webdriver; } catch (e2) {}
          }
        } catch (e) {}
        // ---- screen：尺寸、色深（取自固定指纹，和机型一致） ----
        // innerWidth / innerHeight / devicePixelRatio 故意不改：
        // 页面按真实尺寸布局，改了就和 CSS 媒体查询对不上，
        // 反而暴露（Camoufox 的规矩）。
        try {
          spoofGet(Screen.prototype, "width", P.screenWidth);
          spoofGet(Screen.prototype, "height", P.screenHeight);
          spoofGet(Screen.prototype, "availWidth", P.screenWidth);
          spoofGet(Screen.prototype, "availHeight", P.screenHeight);
          spoofGet(Screen.prototype, "colorDepth", P.colorDepth);
          spoofGet(Screen.prototype, "pixelDepth", P.colorDepth);
        } catch (e) {}
        // ---- WebGL：只改厂商和渲染器两个字符串（固定值）， ----
        // 数值上限（MAX_TEXTURE_SIZE 等）留真实的——真机就是 Apple GPU，
        // 数值和字符串本来就是一致的，改了反而对不上。
        // 调原方法时万一抛错（非法枚举），重抛一个干净的错，
        // 不让 Proxy 的帧出现在调用栈里。
        function spoofWebGL(proto) {
          if (!proto) { return; }
          spoofMethod(proto, "getParameter", function(orig, args) {
            var p = args[0];
            if (p === 37445) { return P.webglVendor; }
            if (p === 37446) { return P.webglRenderer; }
            try { return orig.apply(this, args); }
            catch (err) { throw new Error(err && err.message ? err.message : String(err)); }
          });
        }
        try {
          spoofWebGL(typeof WebGLRenderingContext !== "undefined" ? WebGLRenderingContext.prototype : null);
          spoofWebGL(typeof WebGL2RenderingContext !== "undefined" ? WebGL2RenderingContext.prototype : null);
        } catch (e) {}
        // ---- 时区：最难的一块，入口最多 ----
        // 固定时区在某个日期的偏移（分钟，东区为正），按日期现算，
        // 夏令时自动对上。用 Intl 反推：把日期按固定时区格式化，
        // 再当 UTC 解析，和真实 UTC 时间一比就是偏移。
        function tzOffsetMinutes(date, timeZone) {
          try {
            var dtf = new Intl.DateTimeFormat("en-US", {
              timeZone: timeZone, hour12: false, hourCycle: "h23",
              year: "numeric", month: "2-digit", day: "2-digit",
              hour: "2-digit", minute: "2-digit", second: "2-digit"
            });
            var parts = {};
            dtf.formatToParts(date).forEach(function(p) { parts[p.type] = p.value; });
            var hh = parts.hour === "24" ? 0 : +parts.hour;
            var asUTC = Date.UTC(+parts.year, +parts.month - 1, +parts.day, hh, +parts.minute, +parts.second);
            return (asUTC - date.getTime()) / 60000;
          } catch (e) { return 0; }
        }
        function gmtString(date) {
          var off = tzOffsetMinutes(date, P.timeZone);
          var sign = off >= 0 ? "+" : "-";
          var a = Math.abs(off);
          var hh = String(Math.floor(a / 60)).padStart(2, "0");
          var mm = String(a % 60).padStart(2, "0");
          return "GMT" + sign + hh + mm;
        }
        var DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        function datePartsInZone(date) {
          var dtf = new Intl.DateTimeFormat("en-US", {
            timeZone: P.timeZone, hour12: false,
            weekday: "short", month: "short", day: "2-digit",
            year: "numeric", hour: "2-digit", minute: "2-digit", second: "2-digit"
          });
          var parts = {};
          dtf.formatToParts(date).forEach(function(p) { parts[p.type] = p.value; });
          return parts;
        }
        try {
          // getTimezoneOffset：JS 的符号和直觉反着（东八区返回 -480）。
          spoofMethod(Date.prototype, "getTimezoneOffset", function(orig, args) {
            return -tzOffsetMinutes(this, P.timeZone);
          });
          spoofMethod(Date.prototype, "toString", function(orig, args) {
            try {
              var parts = datePartsInZone(this);
              var hh = parts.hour === "24" ? "00" : parts.hour;
              return parts.weekday + " " + parts.month + " " + parts.day + " " + parts.year + " " + hh + ":" + parts.minute + ":" + parts.second + " " + gmtString(this);
            } catch (e) { return orig.apply(this, args); }
          });
          spoofMethod(Date.prototype, "toLocaleString", function(orig, args) {
            try {
              var locales = args[0] || P.language;
              var opts = args[1] ? Object.assign({}, args[1]) : {};
              if (opts.timeZone === undefined) { opts.timeZone = P.timeZone; }
              return new Intl.DateTimeFormat(locales, opts).format(this);
            } catch (e) { return orig.apply(this, args); }
          });
          spoofMethod(Date.prototype, "toTimeString", function(orig, args) {
            try {
              var parts2 = datePartsInZone(this);
              var hh2 = parts2.hour === "24" ? "00" : parts2.hour;
              return hh2 + ":" + parts2.minute + ":" + parts2.second + " " + gmtString(this);
            } catch (e) { return orig.apply(this, args); }
          });
        } catch (e) {}
        // ---- Intl：默认语言和时区都按固定指纹走 ----
        // 没指定时区就按固定时区格式化；resolvedOptions 报出来的
        // timeZone / locale 也改成固定值。
        try {
          var OrigDTF = Intl.DateTimeFormat;
          Intl.DateTimeFormat = new Proxy(OrigDTF, {
            construct: function(target, args) {
              var locales = args[0] === undefined ? P.language : args[0];
              var options = args[1] ? Object.assign({}, args[1]) : {};
              if (options.timeZone === undefined) { options.timeZone = P.timeZone; }
              return new target(locales, options);
            },
            apply: function(target, thisArg, args) {
              var locales2 = args[0] === undefined ? P.language : args[0];
              var options2 = args[1] ? Object.assign({}, args[1]) : {};
              if (options2.timeZone === undefined) { options2.timeZone = P.timeZone; }
              return Reflect.apply(target, thisArg, [locales2, options2]);
            }
          });
          spoofMethod(OrigDTF.prototype, "resolvedOptions", function(orig, args) {
            try {
              var o = orig.apply(this, args);
              o.timeZone = P.timeZone;
              o.locale = P.language;
              return o;
            } catch (err) { throw new Error(err && err.message ? err.message : String(err)); }
          });
        } catch (e) {}
        // ---- 泄漏口默认堵死（Muse 登录用不上这些） ----
        // WebRTC：会泄真实 IP。删掉；删不掉就换成一调用就抛错的桩，
        // 页面会认为本机不支持 WebRTC（合理的信号），绝不真的连。
        try {
          try { delete window.RTCPeerConnection; } catch (e) {}
          if (window.RTCPeerConnection) {
            Object.defineProperty(window, "RTCPeerConnection", {
              value: function() { throw new Error("WebRTC is disabled"); },
              configurable: true, writable: true
            });
          }
          try { delete window.webkitRTCPeerConnection; } catch (e) {}
          if (navigator.mediaDevices && navigator.mediaDevices.getUserMedia) {
            spoofMethod(navigator.mediaDevices, "getUserMedia", function(orig, args) {
              return Promise.reject(new DOMException("Permission denied", "NotAllowedError"));
            });
          }
        } catch (e) {}
        // WebTransport：会绕过代理直接连（Mysk 三件套之一），删掉；
        // 删不掉就换成抛错的桩，绝不真的连。
        try {
          try { delete window.WebTransport; } catch (e) {}
          if (window.WebTransport) {
            Object.defineProperty(window, "WebTransport", {
              value: function() { throw new Error("WebTransport is disabled"); },
              configurable: true, writable: true
            });
          }
        } catch (e) {}
        // WebAuthn：系统凭证服务会绕过代理直接请求
        // https://<rpId>/.well-known/webauthn（Mysk 三件套之一），
        // 而且不用用户点就会触发。不开始认证，系统就不会去请求：
        // 把 PublicKeyCredential 删掉，credentials.get/create
        // 一律拒绝。Muse 登录用密码，不用通行密钥，不影响。
        try {
          try { delete window.PublicKeyCredential; } catch (e) {}
          if (navigator.credentials) {
            if (navigator.credentials.get) {
              spoofMethod(navigator.credentials, "get", function(orig, args) {
                return Promise.reject(new DOMException("NotAllowedError", "NotAllowedError"));
              });
            }
            if (navigator.credentials.create) {
              spoofMethod(navigator.credentials, "create", function(orig, args) {
                return Promise.reject(new DOMException("NotAllowedError", "NotAllowedError"));
              });
            }
          }
        } catch (e) {}
        // window.name：跨站泄漏口——一个站能读到上一个站设的名字
        // （arkenfox 的清单里有这一项，Chameleon 的做法）。
        // 先清掉，再把读写锁成空串：以后谁写都写不进去，读永远是 ""。
        // Muse 登录用不上 window.name，不影响。
        try {
          window.name = "";
          Object.defineProperty(window, "name", {
            get: function() { return ""; },
            set: function(v) {},
            configurable: true
          });
        } catch (e) {}
        // ---- Canvas & Audio 确定性微扰（Brave Farbling 模型） ----
        // 同设备不同空间产生稳定且互异的 Canvas / Audio 哈希，同一空间重载保持一致，
        // 仅在读回像素/音频样本时做 1-bit 级微扰，不破坏正常渲染。
        try {
          var S = (P.seed >>> 0);
          if (S !== 0) {
            function nextRand(state) {
              state = (state ^ (state << 13)) >>> 0;
              state = (state ^ (state >>> 17)) >>> 0;
              state = (state ^ (state << 5)) >>> 0;
              return state;
            }
            var chOffset = S % 3;
            var bitDelta = (S & 1) ? 1 : -1;
            function farbleImageData(imgData) {
              try {
                var d = imgData && imgData.data;
                if (!d || d.length < 4) { return; }
                var idx = ((S % Math.max(1, Math.floor(d.length / 4))) * 4) + chOffset;
                if (idx >= 0 && idx < d.length) {
                  d[idx] = Math.max(0, Math.min(255, d[idx] ^ 1));
                }
              } catch (_) {}
            }
            if (typeof CanvasRenderingContext2D !== "undefined") {
              spoofMethod(CanvasRenderingContext2D.prototype, "getImageData", function(orig, args) {
                var res = orig.apply(this, args);
                farbleImageData(res);
                return res;
              });
            }
            if (typeof HTMLCanvasElement !== "undefined") {
              spoofMethod(HTMLCanvasElement.prototype, "toDataURL", function(orig, args) {
                try {
                  var ctx = this.getContext && this.getContext("2d");
                  if (ctx && this.width > 0 && this.height > 0) {
                    var px = ctx.getImageData(0, 0, 1, 1);
                    var origVal = px.data[chOffset];
                    px.data[chOffset] = Math.max(0, Math.min(255, origVal + (origVal === 255 ? -1 : (origVal === 0 ? 1 : bitDelta))));
                    ctx.putImageData(px, 0, 0);
                    var out = orig.apply(this, args);
                    px.data[chOffset] = origVal;
                    ctx.putImageData(px, 0, 0);
                    return out;
                  }
                } catch (_) {}
                return orig.apply(this, args);
              });
            }
            if (typeof AudioBuffer !== "undefined" && AudioBuffer.prototype.getChannelData) {
              var farbledBuffers = typeof WeakSet !== "undefined" ? new WeakSet() : null;
              spoofMethod(AudioBuffer.prototype, "getChannelData", function(orig, args) {
                var buf = orig.apply(this, args);
                try {
                  if (buf && buf.length > 0 && (!farbledBuffers || !farbledBuffers.has(buf))) {
                    if (farbledBuffers) { farbledBuffers.add(buf); }
                    var r = nextRand(S);
                    var step = ((r % 100) + 1) * 1e-7;
                    var pos = r % buf.length;
                    buf[pos] = buf[pos] + step;
                  }
                } catch (_) {}
                return buf;
              });
            }
          }
        } catch (e) {}
        })();
        """
    }
}
