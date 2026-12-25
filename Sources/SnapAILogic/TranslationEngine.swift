import Foundation
import NaturalLanguage

public enum TranslationEngine: String, Codable, CaseIterable, Sendable {
    case ai, apple, microsoft, google

    package var title: String {
        switch self {
        case .ai: return "AI 翻译"
        case .apple: return "Apple 翻译"
        case .microsoft: return "微软翻译"
        case .google: return "谷歌翻译"
        }
    }

    package var isCloud: Bool { self == .microsoft || self == .google }
}

extension TargetLanguage {
    package func resolved(for text: String) -> Self {
        guard self == .auto else { return self }
        switch NLLanguageRecognizer.dominantLanguage(for: text) {
        case .simplifiedChinese, .traditionalChinese: return .english
        case .japanese, .korean: return .chinese
        default:
            // Short selections often have too little context for the recognizer.
            let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
            let han = letters.filter { (0x3400...0x9fff).contains($0.value) }
            return han.count * 2 > letters.count ? .english : .chinese
        }
    }

    package func code(for engine: TranslationEngine) -> String? {
        switch self {
        case .auto: return nil
        case .chinese: return engine == .google ? "zh-CN" : "zh-Hans"
        case .english: return "en"
        case .japanese: return "ja"
        case .korean: return "ko"
        case .french: return "fr"
        case .german: return "de"
        case .spanish: return "es"
        }
    }
}

package struct TranslationCredentials: Codable {
    package var key: String
    package var region: String

    package init(key: String = "", region: String = "") {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.region = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    package static func read(_ engine: TranslationEngine) -> Self {
        let value = LocalSecretStore.translationStore.apiKey(for: engine.rawValue)
        return (try? JSONDecoder().decode(Self.self, from: Data(value.utf8))) ?? Self()
    }

    package func save(for engine: TranslationEngine) -> Bool {
        guard engine.isCloud, let data = try? JSONEncoder().encode(self) else { return false }
        return LocalSecretStore.translationStore.setAPIKey(key.isEmpty ? "" : String(decoding: data, as: UTF8.self),
                                                          for: engine.rawValue)
    }
}

package enum CloudTranslation {
    // A redirect must not forward the text or vendor-specific key headers.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    package static func translate(_ text: String, target: TargetLanguage, engine: TranslationEngine,
                                  session: URLSession) async throws -> String {
        try Task.checkCancellation()
        guard let code = target.code(for: engine), engine.isCloud else { throw ConversationFailure("请选择翻译语言和引擎。") }
        let credentials = TranslationCredentials.read(engine)
        guard !credentials.key.isEmpty, credentials.key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ConversationFailure("请在「动作与快捷键」中展开翻译动作，保存有效的\(engine.title)密钥。")
        }
        let microsoft = engine == .microsoft
        let endpoint = microsoft ? "https://api.cognitive.microsofttranslator.com/translate?api-version=3.0&to=\(code)"
                                 : "https://translation.googleapis.com/language/translate/v2"
        guard let url = URL(string: endpoint) else { throw ConversationFailure("翻译地址无效。") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        if microsoft {
            request.setValue(credentials.key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
            if !credentials.region.isEmpty {
                guard credentials.region.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
                    throw ConversationFailure("请检查 Azure 资源区域，例如 eastasia。")
                }
                request.setValue(credentials.region, forHTTPHeaderField: "Ocp-Apim-Subscription-Region")
            }
            request.httpBody = try JSONEncoder().encode([["Text": text]])
        } else {
            request.setValue(credentials.key, forHTTPHeaderField: "X-Goog-Api-Key")
            request.httpBody = try JSONEncoder().encode(["q": text, "target": code, "format": "text"])
        }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let reason: String
            switch status {
            case 401, 403: reason = microsoft ? "请检查密钥、Azure 区域和额度。" : "请检查密钥、API 启用状态和额度。"
            case 429: reason = "请求过多或额度不足，请稍后重试。"
            case 400, 413: reason = "请检查目标语言或缩短原文。"
            default: reason = "请稍后重试。"
            }
            throw ConversationFailure("\(engine.title)请求失败（HTTP \(status)）。\(reason)")
        }
        struct MicrosoftResult: Decodable {
            struct Item: Decodable { let text: String }
            let translations: [Item]
        }
        struct GoogleResult: Decodable {
            struct Payload: Decodable {
                struct Item: Decodable { let translatedText: String }
                let translations: [Item]
            }
            let data: Payload
        }
        let decoder = JSONDecoder()
        let translated = microsoft
            ? try? decoder.decode([MicrosoftResult].self, from: data).first?.translations.first?.text
            : try? decoder.decode(GoogleResult.self, from: data).data.translations.first?.translatedText
        guard let translated, !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConversationFailure("\(engine.title)未返回有效译文，请重试。")
        }
        return translated
    }
}
