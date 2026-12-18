import SnapAILogic
import SwiftUI

struct ProviderPresetStoreSheet: View {
    @ObservedObject var settings: AppSettings
    let onSelect: (AIProvider.Preset) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var selectedCategory: ProviderPresetCategory? = nil
    @FocusState private var searchFocused: Bool

    private var filtered: [ProviderPresetDescriptor] {
        ProviderCatalog.filteredDescriptors(category: selectedCategory, query: searchText)
    }

    private let columns = [
        GridItem(.flexible(minimum: 250), spacing: 12),
        GridItem(.flexible(minimum: 250), spacing: 12)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            SnapAIFormDivider(inset: 0)
            filterBar
            SnapAIFormDivider(inset: 0)

            ScrollView {
                if filtered.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("未找到匹配的服务商预设")
                            .font(SnapAIUI.Typography.sectionTitle)
                        Text("可以直接添加「自定义兼容服务」，接入任意 OpenAI / Anthropic / Gemini 兼容端点。")
                            .font(SnapAIUI.Typography.metaText)
                            .foregroundStyle(.secondary)
                        Button("添加自定义服务商") {
                            onSelect(.blank)
                            dismiss()
                        }
                        .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(filtered) { descriptor in
                            presetCard(descriptor)
                        }
                    }
                    .padding(18)
                }
            }
            .snapAIScrollEdge()
        }
        .frame(width: 680, height: 540)
        .background(SnapAIVisualEffect(material: .underWindowBackground).allowsHitTesting(false).ignoresSafeArea())
        .onAppear { searchFocused = true }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("添加 AI 服务商")
                    .font(SnapAIUI.Typography.windowTitle)
                Text("选择主流预设快速配置，或添加自定义 OpenAI / Anthropic / Gemini 兼容服务")
                    .font(SnapAIUI.Typography.metaText)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("关闭") { dismiss() }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                TextField("搜索 OpenAI、Claude、Gemini、DeepSeek、OpenRouter、硅基流动、Ollama…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(SnapAIUI.Typography.bodyText)
                    .focused($searchFocused)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .snapAIGlassField(radius: 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryChip(title: "全部", isActive: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(ProviderPresetCategory.allCases) { category in
                        categoryChip(title: category.rawValue, isActive: selectedCategory == category) {
                            selectedCategory = category
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func categoryChip(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(SnapAIChipButtonStyle(active: isActive))
    }

    private func presetCard(_ descriptor: ProviderPresetDescriptor) -> some View {
        let existingCount = settings.providers.filter { existing in
            ProviderCatalog.descriptor(for: existing)?.preset == descriptor.preset
        }.count
        return PresetStoreCardButton(descriptor: descriptor, existingCount: existingCount) {
            onSelect(descriptor.preset)
            dismiss()
        }
    }
}

private struct PresetStoreCardButton: View {
    let descriptor: ProviderPresetDescriptor
    let existingCount: Int
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ProviderBrandBadgeView(descriptor: descriptor, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(descriptor.title)
                                .font(SnapAIUI.Typography.bodyText.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if existingCount > 0 {
                                Text(existingCount > 1 ? "已添加 \(existingCount)" : "已添加")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(SnapAIUI.StatusColor.success)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(SnapAIUI.StatusColor.success.opacity(0.12), in: Capsule())
                            }
                        }
                        HStack(spacing: 5) {
                            Text(descriptor.preset == .apple ? "本机端侧" : descriptor.apiProtocol.shortLabel)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(SnapAIUI.Surface.control, in: Capsule())
                            if let host = URL(string: descriptor.baseURL)?.host, descriptor.preset != .apple {
                                Text(host)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(isHovered ? Color.accentColor : Color.secondary.opacity(0.45))
                }
                Text(descriptor.subtitle)
                    .font(SnapAIUI.Typography.metaText)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .snapAIGlassCard(radius: 10)
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isHovered ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1.2)
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("添加服务商 \(descriptor.title)")
        .accessibilityHint(descriptor.subtitle)
    }
}
