import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var vm: TranslatorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft: TranslatorConfig = TranslatorConfig()

    var body: some View {
        NavigationStack {
            Form {
                Section("模型") {
                    Picker("翻译引擎", selection: $draft.modelProfile) {
                        ForEach(TranslatorModelProfile.allCases) { profile in
                            Text(profile.displayName).tag(profile)
                        }
                    }
                }

                Section("区域端点") {
                    Picker("区域", selection: $draft.region) {
                        ForEach(AliyunRegion.allCases) { region in
                            Text(region.displayName).tag(region)
                        }
                    }
                }

                Section("播报音色（沉稳语气）") {
                    Picker("音色", selection: $draft.ttsVoice) {
                        ForEach(TtsVoice.allCases) { voice in
                            Text(voice.displayName).tag(voice)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("音频处理") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("上方收音门槛（防误触）")
                            Spacer()
                            Text(String(format: "%.2f", draft.inboundThreshold))
                                .foregroundStyle(Color(hex: 0x2B7DE9))
                                .fontWeight(.semibold)
                        }
                        Slider(value: $draft.inboundThreshold, in: 0.02...0.18, step: 0.01)
                        HStack {
                            Text("更灵敏").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("防误触更强").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Toggle("增强降噪 + 回声消除 (AEC)", isOn: $draft.enhancedDenoise)
                }

                Section("阿里云百炼凭证（仅存 Keychain）") {
                    SecureField("API Key (sk-...)", text: $draft.apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Workspace ID（可选，留空直连）", text: $draft.workspaceId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("自定义 HTTP Base URL（可选）", text: $draft.customBaseUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        vm.saveConfig(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { draft = vm.config }
        }
    }
}
