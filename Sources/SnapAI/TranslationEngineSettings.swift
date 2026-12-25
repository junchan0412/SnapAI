import SnapAILogic
import SwiftUI

struct TranslationEngineSettings: View {
    let engine: TranslationEngine
    @State private var key = ""
    @State private var region = ""
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if engine == .apple {
                if #available(macOS 15.0, *) {
                    Text("在本机翻译。首次使用新语言时，系统可能提示下载语言包。")
                } else {
                    Text("Apple 翻译需要 macOS 15 或更高版本。")
                }
            } else if engine.isCloud {
                Text(engine == .microsoft ? "使用 Azure Translator 的密钥。区域资源还需填写区域，例如 eastasia。"
                                          : "使用已启用 Cloud Translation Basic 的 Google Cloud API 密钥。")
                HStack(spacing: 8) {
                    SecureField("API 密钥", text: $key)
                        .accessibilityLabel(engine.title + " API 密钥")
                    if engine == .microsoft {
                        TextField("Azure 区域", text: $region)
                            .accessibilityLabel("Azure 区域")
                            .frame(width: 126)
                    }
                    Button("保存凭据") {
                        let credentials = TranslationCredentials(key: key, region: region)
                        status = credentials.save(for: engine) ? (credentials.key.isEmpty ? "已移除密钥" : "已保存") : "保存失败"
                    }
                }
                .textFieldStyle(.roundedBorder)
                Text("密钥加密保存在本机。翻译时，待译文字会发送给所选服务。")
                if !status.isEmpty { Text(status).accessibilityAddTraits(.updatesFrequently) }
            }
        }
        .font(SnapAIUI.Typography.metaText)
        .foregroundStyle(.secondary)
        .onChange(of: key) { status = "" }
        .onChange(of: region) { status = "" }
        .onAppear {
            guard engine.isCloud else { return }
            let credentials = TranslationCredentials.read(engine)
            key = credentials.key
            region = credentials.region
        }
    }
}
