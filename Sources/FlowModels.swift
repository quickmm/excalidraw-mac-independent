import Foundation

enum FlowEffort: String, Sendable, CaseIterable {
    case automatic
    case off = "none"
    case minimal, low, medium, high, xhigh, max

    var label: String {
        switch self {
        case .automatic: return "模型默认"
        case .off: return "关闭"
        case .minimal: return "极低"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        case .xhigh: return "极高"
        case .max: return "最高"
        }
    }

    var tokenBudget: Int {
        switch self {
        case .off, .automatic: return 4096
        case .minimal, .low: return 8192
        case .medium: return 12288
        case .high, .xhigh, .max: return 16384
        }
    }
}

extension FlowProvider {
    var modelURL: URL {
        switch self {
        case .openAI: return URL(string:"https://api.openai.com/v1/models")!
        case .deepSeek: return URL(string:"https://api.deepseek.com/models")!
        }
    }

    // These are offline suggestions, not assertions about a particular account's access.
    var suggestions: [String] {
        switch self {
        case .openAI: return [defaultModel, "gpt-5.4-nano", "gpt-5.4", "gpt-5.5",
                             "gpt-5.6-sol", "gpt-5.6-terra", "gpt-6-luna", "gpt-6.1-terra",
                             "gpt-6.2-sol", "gpt-6.3-astra"]
        case .deepSeek: return [defaultModel, "deepseek-v4-pro"]
        }
    }
}

struct FlowModel: Identifiable, Sendable, Equatable {
    let provider: FlowProvider
    let id: String
    let levels: [FlowEffort]
    let defaultEffort: FlowEffort

    init(_ provider: FlowProvider, _ name: String, advertised: [String]? = nil) {
        self.provider = provider
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        id = clean.isEmpty ? provider.defaultModel : clean
        let family = id.lowercased().replacingOccurrences(of:#"-\d{4}-\d{2}-\d{2}$"#,with:"",options:.regularExpression)
        switch provider {
        case .deepSeek:
            var options = [FlowEffort.off]
            if let advertised {
                for raw in advertised {
                    if let level=FlowEffort(rawValue:raw), level != .automatic, !options.contains(level) {
                        options.append(level)
                    }
                }
            } else if ["deepseek-flash","deepseek-v4-pro","deepseek-v4-flash","deepseek-v4-flash-vision-exp"].contains(family) {
                options += [.low,.high,.max]
            }
            levels = options.count>1 ? options : [.automatic]
            defaultEffort = levels.first ?? .automatic
        case .openAI:
            // GET /v1/models returns identifiers, not reasoning capabilities. Only enable
            // effort values known for this text-only Chat Completions integration.
            switch family {
            case "gpt-6.3-astra","gpt-6.2-astra","gpt-6.2-sol","gpt-6.1-sol","gpt-6-astra":
                levels = [.low,.medium,.high,.xhigh]
                defaultEffort = .medium
            case "gpt-6.1-terra","gpt-6-luna","gpt-5.6","gpt-5.6-sol","gpt-5.6-terra","gpt-5.5":
                levels = [.off,.low,.medium,.high,.xhigh]
                defaultEffort = .medium
            case "gpt-5.4","gpt-5.4-mini","gpt-5.4-nano","gpt-5.2":
                levels = [.off,.low,.medium,.high,.xhigh]
                defaultEffort = .off
            case "gpt-5.1":
                levels = [.off,.low,.medium,.high]
                defaultEffort = .off
            case "gpt-5","gpt-5-mini","gpt-5-nano":
                levels = [.minimal,.low,.medium,.high]
                defaultEffort = .medium
            case "o3","o3-mini","o4-mini","o1":
                levels = [.low,.medium,.high]
                defaultEffort = .medium
            default:
                levels = [.automatic]
                defaultEffort = .automatic
            }
        }
    }

    static func validID(_ value: String) -> Bool {
        !value.lowercased().hasPrefix("sk-") &&
        value.range(of:#"(?i)\bsk-[a-z0-9_-]{16,}"#,options:.regularExpression) == nil &&
        value.range(of:#"\A[a-zA-Z0-9._:-]{1,180}\z"#,options:.regularExpression) != nil
    }

    static func candidate(_ row: [String:Any], provider: FlowProvider, token: String) -> FlowModel? {
        guard let name=row["id"] as? String, validID(name), !name.contains(token) else { return nil }
        let key=name.lowercased()
        for field in ["input_modalities","output_modalities"] {
            if let types=row[field] as? [String], !types.contains("text") { return nil }
        }
        switch provider {
        case .openAI:
            guard key.hasPrefix("gpt-") || key.hasPrefix("chatgpt-") || key.hasPrefix("ft:") ||
                    key.range(of:#"^o[0-9]+(-|$)"#,options:.regularExpression) != nil else { return nil }
            let excluded = ["audio","tts","transcribe","realtime","image","embedding","moderation",
                            "search","live","codex","deep-research","instruct","-pro","computer-use"]
            guard !excluded.contains(where:key.contains) else { return nil }
        case .deepSeek:
            guard key.hasPrefix("deepseek-") else { return nil }
        }
        let effort=row["effort"] as? [String:Any]
        return FlowModel(provider,name,advertised:effort?["supported_levels"] as? [String])
    }
}
