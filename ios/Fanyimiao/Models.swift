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

enum TtsVoice: String, CaseIterable, Identifiable, Codable {
    case female = "Serena"
    case male = "Ethan"

    var id: String { rawValue }
    var voiceId: String { rawValue }
    var displayName: String {
        switch self {
        case .female: return "女声 · 沉稳 (Serena)"
        case .male: return "男声 · 沉稳 (Ethan)"
        }
    }
}

struct TranslatorConfig: Codable, Equatable {
    var region: AliyunRegion = .cnBeijing
    var modelProfile: TranslatorModelProfile = .funAsrTurbo
    var apiKey: String = ""
    var workspaceId: String = ""
    var customBaseUrl: String = ""
    var targetLang: TargetLang = .de
    var ttsVoice: TtsVoice = .female
    var inboundThreshold: Double = 0.06
    var enhancedDenoise: Bool = true

    enum CodingKeys: String, CodingKey {
        case region, modelProfile, apiKey, workspaceId, customBaseUrl, targetLang, ttsVoice, inboundThreshold, enhancedDenoise
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        region = try c.decodeIfPresent(AliyunRegion.self, forKey: .region) ?? .cnBeijing
        modelProfile = try c.decodeIfPresent(TranslatorModelProfile.self, forKey: .modelProfile) ?? .funAsrTurbo
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        workspaceId = try c.decodeIfPresent(String.self, forKey: .workspaceId) ?? ""
        customBaseUrl = try c.decodeIfPresent(String.self, forKey: .customBaseUrl) ?? ""
        targetLang = try c.decodeIfPresent(TargetLang.self, forKey: .targetLang) ?? .de
        ttsVoice = try c.decodeIfPresent(TtsVoice.self, forKey: .ttsVoice) ?? .female
        inboundThreshold = try c.decodeIfPresent(Double.self, forKey: .inboundThreshold) ?? 0.06
        enhancedDenoise = try c.decodeIfPresent(Bool.self, forKey: .enhancedDenoise) ?? true
    }

    var isConfigured: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
