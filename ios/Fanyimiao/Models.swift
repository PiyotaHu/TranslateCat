import Foundation

enum AliyunRegion: String, CaseIterable, Identifiable, Codable {
    case cnBeijing = "cn-beijing"
    case euCentral1 = "eu-central-1"
    case apSoutheast1 = "ap-southeast-1"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cnBeijing: return "华北2（北京）· cn-beijing"
        case .euCentral1: return "德国（法兰克福）· eu-central-1"
        case .apSoutheast1: return "新加坡 · ap-southeast-1"
        }
    }

    var host: String {
        switch self {
        case .cnBeijing: return "dashscope.aliyuncs.com"
        case .euCentral1: return "dashscope-eu.aliyuncs.com"
        case .apSoutheast1: return "dashscope-intl.aliyuncs.com"
        }
    }

    var defaultHttpBaseUrl: String {
        "https://\(host)/compatible-mode/v1"
    }

    func inferenceWsUrl() -> URL {
        URL(string: "wss://\(host)/api-ws/v1/inference/")!
    }

    func realtimeWsUrl(model: String, workspaceId: String) -> URL {
        let ws = workspaceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let enc = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model
        if ws.isEmpty {
            return URL(string: "wss://\(host)/api-ws/v1/realtime?model=\(enc)")!
        }
        return URL(string: "wss://\(ws).\(rawValue).maas.aliyuncs.com/api-ws/v1/realtime?model=\(enc)")!
    }

    func chatCompletionsUrl(customBase: String, workspaceId: String) -> URL {
        let cleanCustom = customBase.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !cleanCustom.isEmpty, let url = URL(string: "\(cleanCustom)/chat/completions") {
            return url
        }
        return URL(string: "\(defaultHttpBaseUrl)/chat/completions")!
    }
}

enum TranslatorModelProfile: String, CaseIterable, Identifiable, Codable {
    case funAsrTurbo = "fun_asr_turbo"
    case qwen38LiveTranslate = "qwen3_8_livetranslate"
    case omni38 = "omni_3_8"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .funAsrTurbo: return "超速流式：fun-asr + qwen-mt-flash + TTS（最快推荐）"
        case .qwen38LiveTranslate: return "qwen3.8-livetranslate-flash-realtime"
        case .omni38: return "qwen3.8-omni-flash-realtime"
        }
    }
}

enum TargetLang: String, CaseIterable, Identifiable, Codable {
    case de = "de"
    case en = "en"

    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var zhName: String { self == .de ? "德语" : "英语" }
    var mtName: String { self == .de ? "German" : "English" }
}

enum OpenEyeTargetLang: String, CaseIterable, Identifiable {
    case zh = "zh"
    case en = "en"

    var id: String { rawValue }
    var label: String { self == .zh ? "中" : "EN" }
    var mtName: String { self == .zh ? "Chinese" : "English" }
}

enum Direction {
    case themToMe
    case meToThem
}

struct TranslatorConfig: Codable, Equatable {
    var region: AliyunRegion = .cnBeijing
    var modelProfile: TranslatorModelProfile = .funAsrTurbo
    var apiKey: String = ""
    var workspaceId: String = ""
    var customBaseUrl: String = ""
    var targetLang: TargetLang = .de
    var enhancedDenoise: Bool = true

    var isConfigured: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
