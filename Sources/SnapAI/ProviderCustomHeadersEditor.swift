import SnapAILogic
import SwiftUI

struct ProviderCustomHeadersEditor: View {
    let providerID: String
    @ObservedObject var settings: AppSettings
    let commit: () -> Void
    let applyCommit: (SettingsCommitPolicy) -> Void

    @State private var revealedHeaderIDs: Set<String> = []

    private var headers: [ProviderCustomHeader] {
        SettingsPageBinding.providerValue(settings, providerID: providerID, keyPath: \.customHeaders)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("自定义 HTTP 请求头")
                    .font(SnapAIUI.Typography.metaText.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !headers.isEmpty {
                    Text("\(headers.filter(\.isUsableForRequest).count) 条生效")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("添加空白请求头") {
                        addHeader(name: "", value: "")
                    }
                    Divider()
                    Button("OpenRouter 来源标识 (HTTP-Referer + X-Title)") {
                        addHeader(name: "HTTP-Referer", value: "https://github.com/junchan0412/SnapAI")
                        addHeader(name: "X-Title", value: "SnapAI")
                    }
                    Button("OpenAI 组织 ID (OpenAI-Organization)") {
                        addHeader(name: "OpenAI-Organization", value: "")
                    }
                    Button("自定义网关密钥 (X-Gateway-Token)") {
                        addHeader(name: "X-Gateway-Token", value: "")
                    }
                } label: {
                    Label("添加请求头", systemImage: "plus")
                }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                .fixedSize()
                .disabled(headers.count >= AppSettings.importedCustomHeaderLimit)
            }

            if headers.isEmpty {
                Text("可选：为 OpenRouter、企业网关或自建代理附加额外请求头。包含 Key / Token / Auth 的敏感值将自动加密保存在本机。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 6) {
                    ForEach(headers) { header in
                        headerRow(header)
                    }
                }
                Text("包含 Key / Token / Auth 的敏感请求头使用本机 AES-GCM 加密保存，不写入配置导出与 iCloud 同步。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func headerRow(_ header: ProviderCustomHeader) -> some View {
        let isRevealed = revealedHeaderIDs.contains(header.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Toggle("", isOn: headerBinding(header.id, \.isEnabled, policy: .fullReload))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .accessibilityLabel("启用请求头 \(header.trimmedName)")

                TextField("Header Name", text: headerBinding(header.id, \.name, policy: .deferredSave), onCommit: commit)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 165)

                Group {
                    if header.isSensitive && !isRevealed {
                        SecureField("敏感值（加密保存）", text: headerBinding(header.id, \.value, policy: .deferredSave), onCommit: commit)
                    } else {
                        TextField("Header Value", text: headerBinding(header.id, \.value, policy: .deferredSave), onCommit: commit)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(.system(size: 11.5, design: .monospaced))

                if header.isSensitive {
                    Button {
                        if isRevealed { revealedHeaderIDs.remove(header.id) }
                        else { revealedHeaderIDs.insert(header.id) }
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isRevealed ? "隐藏敏感请求头值" : "显示敏感请求头值")
                    .accessibilityLabel(isRevealed ? "隐藏敏感请求头值" : "显示敏感请求头值")

                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(SnapAIUI.StatusColor.success)
                        .help("本机加密保存，不进入导出或 iCloud")
                }

                Button {
                    removeHeader(header.id)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("删除请求头")
                .accessibilityLabel("删除请求头 \(header.trimmedName)")
            }

            if let issue = header.validationIssue, !header.trimmedName.isEmpty || !header.trimmedValue.isEmpty {
                Text(issue)
                    .font(.caption2)
                    .foregroundStyle(SnapAIUI.StatusColor.warning)
                    .padding(.leading, 22)
            }
        }
    }

    private func headerBinding<V>(_ headerID: String,
                                  _ keyPath: WritableKeyPath<ProviderCustomHeader, V>,
                                  policy: SettingsCommitPolicy) -> Binding<V> {
        Binding(
            get: {
                headers.first(where: { $0.id == headerID })?[keyPath: keyPath] ?? ProviderCustomHeader()[keyPath: keyPath]
            },
            set: { newValue in
                guard let providerIdx = settings.providers.firstIndex(where: { $0.id == providerID }),
                      let headerIdx = settings.providers[providerIdx].customHeaders.firstIndex(where: { $0.id == headerID }) else { return }
                settings.providers[providerIdx].customHeaders[headerIdx][keyPath: keyPath] = newValue
                applyCommit(policy)
            }
        )
    }

    private func addHeader(name: String, value: String) {
        guard let providerIdx = settings.providers.firstIndex(where: { $0.id == providerID }) else { return }
        guard settings.providers[providerIdx].customHeaders.count < AppSettings.importedCustomHeaderLimit else { return }
        settings.providers[providerIdx].customHeaders.append(ProviderCustomHeader(name: name, value: value))
        commit()
    }

    private func removeHeader(_ headerID: String) {
        guard let providerIdx = settings.providers.firstIndex(where: { $0.id == providerID }) else { return }
        settings.providers[providerIdx].customHeaders.removeAll { $0.id == headerID }
        LocalSecretStore.setHeaderValue("", providerID: providerID, headerID: headerID)
        commit()
    }
}
