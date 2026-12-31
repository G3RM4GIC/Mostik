import Foundation

/// Optional translation with DeepL. Off by default and only used after the person agreed.
///
/// WHERE TO CONFIGURE THE KEY
/// • For yourself or for testing: enter a DeepL key in the app under Settings > Translation > Cloud.
///   It is stored in the iOS keychain. Free keys end with ":fx" and work as well.
/// • For all users of a published app: do not put a key into the app, because anybody can extract it.
///   Set `CLOUD_PROXY_URL` in Config/Project.xcconfig to a small server of yours that adds the key.
///   It must accept and return the same JSON as DeepL's /v2/translate.
/// • For another provider: change `makeRequest` and `Answer` below. Nothing else depends on DeepL.
struct CloudTranslator {
    static let keychainAccount = "deepl-api-key"

    static var proxyURL: URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "CloudProxyURL") as? String,
              !text.trimmed.isEmpty else { return nil }
        return URL(string: text.trimmed)
    }

    static var isConfigured: Bool {
        proxyURL != nil || KeychainStore.read(keychainAccount) != nil
    }

    private struct Body: Encodable {
        let text: [String]
        let source_lang: String
        let target_lang: String
        let formality: String?
    }

    private struct Answer: Decodable {
        struct Item: Decodable { let text: String }
        let translations: [Item]
    }

    private static let session: URLSession = {
        // No cache and no cookies: nothing about the texts stays on the device.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    func translate(_ text: String, from source: Language, to target: Language, formality: Formality) async throws -> String {
        let request = try Self.makeRequest(text, from: source, to: target, formality: formality)
        let (data, response) = try await Self.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TranslationFailure.cloud(Self.message(for: status)) }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        guard let result = answer.translations.first?.text, !result.isEmpty else {
            throw TranslationFailure.cloud(Self.message(for: 0))
        }
        return result
    }

    private static func makeRequest(
        _ text: String, from source: Language, to target: Language, formality: Formality
    ) throws -> URLRequest {
        let key = KeychainStore.read(keychainAccount)
        let url: URL
        if let proxyURL {
            url = proxyURL
        } else if let key {
            let host = key.hasSuffix(":fx") ? "api-free.deepl.com" : "api.deepl.com"
            url = URL(string: "https://\(host)/v2/translate")!
        } else {
            throw TranslationFailure.cloud(String(localized: "Enter an API key first."))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if proxyURL == nil, let key {
            request.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        }
        let politeness: String? = switch formality {
        case .automatic: nil
        case .formal: "prefer_more"
        case .informal: "prefer_less"
        }
        request.httpBody = try JSONEncoder().encode(Body(
            text: [text],
            source_lang: source.code.uppercased(),
            target_lang: targetCode(target),
            formality: politeness
        ))
        return request
    }

    private static func targetCode(_ language: Language) -> String {
        switch language.id {
        case "en": "EN-US"
        case "pt": "PT-BR"
        default: language.id.uppercased()       // for example DE, RU, ZH-HANS
        }
    }

    private static func message(for status: Int) -> String {
        switch status {
        case 401, 403: String(localized: "The API key was not accepted.")
        case 429: String(localized: "Too many requests at once. Translating offline for now.")
        case 456: String(localized: "The monthly limit of the API key is used up.")
        default: String(localized: "The translation server did not answer.")
        }
    }
}
