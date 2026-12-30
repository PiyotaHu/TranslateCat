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

                Section("音频处理") {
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
