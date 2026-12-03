import Foundation

/// AI 厂商地区合规与防关联策略：
/// 明确拦截 OpenAI (ChatGPT)、Anthropic (Claude)、xAI (Grok) 等主流 AI 厂商
/// 不支持或高风险封号的地区（如中国大陆、香港、澳门、俄罗斯、白俄罗斯、伊朗、朝鲜、叙利亚、古巴），
/// 确保代理节点、出口 IP、时区与浏览器语言均不落入受限地区。
enum AIRegionPolicy {
    /// 主流 AI 厂商明确不支持的国家/地区代码（ISO 3166-1 alpha-2）。
    static let unsupportedCountryCodes: Set<String> = [
        "CN", "HK", "MO", "RU", "BY", "IR", "KP", "SY", "CU"
    ]

    /// 绝不允许出现在浏览器指纹中的受限地区时区。
    static let unsupportedTimeZones: Set<String> = [
        "Asia/Shanghai", "Asia/Chongqing", "Asia/Harbin", "Asia/Urumqi", "Asia/Kashgar",
        "Asia/Hong_Kong", "Asia/Macau",
        "Europe/Moscow", "Europe/Minsk",
        "Asia/Tehran", "Asia/Pyongyang", "Asia/Damascus", "America/Havana"
    ]

    /// 绝不允许出现在浏览器语言指纹中的受限地区语言前缀。
    static let unsupportedLocalePrefixes: [String] = [
        "zh-cn", "zh-hans", "zh-hk", "zh-mo", "ru", "be", "fa"
    ]

    static func isSupported(countryCode: String?) -> Bool {
        guard let code = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !code.isEmpty else { return true }
        return !unsupportedCountryCodes.contains(code)
    }

    static func blockedReason(for countryCode: String?) -> String? {
        guard let code = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !code.isEmpty,
              unsupportedCountryCodes.contains(code) else { return nil }
        return "地区 \(code)（\(displayName(for: code))）不被主流 AI 厂商支持，禁止用于 AI 空间"
    }

    static func isSupportedFingerprint(timeZoneID: String, locale: String, language: String) -> Bool {
        if unsupportedTimeZones.contains(timeZoneID) { return false }
        let loc = locale.lowercased()
        let lang = language.lowercased()
        if unsupportedLocalePrefixes.contains(where: { loc.hasPrefix($0) || lang.hasPrefix($0) }) {
            return false
        }
        return true
    }

    static func displayName(for code: String) -> String {
        switch code.uppercased() {
        case "CN": return "中国大陆"
        case "HK": return "中国香港"
        case "MO": return "中国澳门"
        case "RU": return "俄罗斯"
        case "BY": return "白俄罗斯"
        case "IR": return "伊朗"
        case "KP": return "朝鲜"
        case "SY": return "叙利亚"
        case "CU": return "古巴"
        case "US": return "美国"
        case "JP": return "日本"
        case "SG": return "新加坡"
        case "GB": return "英国"
        case "DE": return "德国"
        case "TW": return "中国台湾"
        case "KR": return "韩国"
        case "CA": return "加拿大"
        case "AU": return "澳大利亚"
        case "FR": return "法国"
        case "NL": return "荷兰"
        default: return code.uppercased()
        }
    }

    /// 从节点名称与服务器域名自动推断国家/地区代码。
    /// 优先匹配国旗 Emoji 与明确地区词，避免把受限地区节点当作“未知地区”放行。
    static func inferCountry(from label: String, host: String) -> String? {
        let flagMap: [(String, String)] = [
            ("🇨🇳", "CN"), ("🇭🇰", "HK"), ("🇲🇴", "MO"), ("🇷🇺", "RU"),
            ("🇧🇾", "BY"), ("🇮🇷", "IR"), ("🇰🇵", "KP"), ("🇸🇾", "SY"), ("🇨🇺", "CU"),
            ("🇺🇸", "US"), ("🇯🇵", "JP"), ("🇸🇬", "SG"), ("🇬🇧", "GB"),
            ("🇩🇪", "DE"), ("🇹🇼", "TW"), ("🇰🇷", "KR"), ("🇨🇦", "CA"),
            ("🇦🇺", "AU"), ("🇫🇷", "FR"), ("🇳🇱", "NL")
        ]
        for (flag, code) in flagMap where label.contains(flag) {
            return code
        }

        let lower = label.lowercased()
        let keywordMap: [(keywords: [String], code: String)] = [
            (["中国", "大陆", "回国", "直连", "北京", "上海", "广州", "深圳", "杭州", "china", "mainland"], "CN"),
            (["香港", "hong kong", "hongkong"], "HK"),
            (["澳门", "macau", "macao"], "MO"),
            (["俄罗斯", "莫斯科", "russia", "moscow"], "RU"),
            (["白俄罗斯", "belarus"], "BY"),
            (["伊朗", "iran"], "IR"),
            (["朝鲜", "north korea"], "KP"),
            (["叙利亚", "syria"], "SY"),
            (["古巴", "cuba"], "CU"),
            (["美国", "洛杉矶", "圣何塞", "纽约", "西雅图", "芝加哥", "达拉斯", "united states", "america"], "US"),
            (["日本", "东京", "大阪", "japan", "tokyo", "osaka"], "JP"),
            (["新加坡", "狮城", "singapore"], "SG"),
            (["英国", "伦敦", "united kingdom", "britain", "london"], "GB"),
            (["德国", "法兰克福", "germany", "frankfurt", "berlin"], "DE"),
            (["台湾", "台北", "taiwan", "taipei"], "TW"),
            (["韩国", "首尔", "korea", "seoul"], "KR"),
            (["加拿大", "多伦多", "温哥华", "canada"], "CA"),
            (["澳大利亚", "澳洲", "悉尼", "australia", "sydney"], "AU"),
            (["法国", "巴黎", "france", "paris"], "FR"),
            (["荷兰", "阿姆斯特丹", "netherlands", "amsterdam"], "NL")
        ]
        for entry in keywordMap {
            if entry.keywords.contains(where: { lower.contains($0) }) {
                return entry.code
            }
        }

        // 按边界匹配独立国家代码 token（如 "US-01" / "[HK]" / "JP 02" / "CN_BGP"）
        let tokens = lower
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let codeTokens: [(String, String)] = [
            ("cn", "CN"), ("chn", "CN"), ("hk", "HK"), ("hkg", "HK"),
            ("mo", "MO"), ("ru", "RU"), ("rus", "RU"), ("by", "BY"),
            ("ir", "IR"), ("kp", "KP"), ("sy", "SY"), ("cu", "CU"),
            ("us", "US"), ("usa", "US"), ("jp", "JP"), ("jpn", "JP"),
            ("sg", "SG"), ("sgp", "SG"), ("gb", "GB"), ("uk", "GB"),
            ("de", "DE"), ("deu", "DE"), ("tw", "TW"), ("twn", "TW"),
            ("kr", "KR"), ("kor", "KR"), ("ca", "CA"), ("can", "CA"),
            ("au", "AU"), ("aus", "AU"), ("fr", "FR"), ("nl", "NL")
        ]
        for token in tokens {
            if let match = codeTokens.first(where: { $0.0 == token }) {
                return match.1
            }
        }

        // 域名后缀兜底
        let lowerHost = host.lowercased()
        if lowerHost.hasSuffix(".cn") { return "CN" }
        if lowerHost.hasSuffix(".hk") { return "HK" }
        if lowerHost.hasSuffix(".mo") { return "MO" }
        if lowerHost.hasSuffix(".ru") { return "RU" }
        if lowerHost.hasSuffix(".ir") { return "IR" }
        if lowerHost.hasSuffix(".by") { return "BY" }
        return nil
    }
}
