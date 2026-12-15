import AppKit
import Foundation
import Security

/// An optional second opinion. When a watched window goes still, Tandem can
/// send one picture of it to a hosted decision model (Jev, by TypeSafe) and ask
/// whether it shows what the agent said "finished" looks like. The answer is a
/// probability from 0 to 1.
struct Judge {
    /// Where to send the question. Decision services share one request shape
    /// (`model`, `state`, `questions`, `assets`), so any compatible endpoint works.
    enum Provider: String, CaseIterable, Identifiable {
        case openRouter
        case aimlapi
        case custom

        var id: String { rawValue }

        var name: String {
            switch self {
            case .openRouter: "OpenRouter"
            case .aimlapi: "AI/ML API"
            case .custom: "Custom"
            }
        }

        /// The preset address, or nil for a custom service the owner types in.
        var endpoint: String? {
            switch self {
            case .openRouter: "https://openrouter.ai/api/v1/decisions"
            case .aimlapi: "https://api.aimlapi.com/v1/decisions"
            case .custom: nil
            }
        }
    }

    /// Check a typed address. The key and pictures travel to it, so it must be
    /// HTTPS unless it is a service running on this Mac.
    static func endpoint(from text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), let host = url.host,
            !host.isEmpty
        else {
            throw TandemError(
                "Enter the full address of the decision service, such as https://example.com/v1/decisions.")
        }
        let local = ["localhost", "127.0.0.1", "::1"].contains(host.lowercased())
        guard scheme == "https" || (scheme == "http" && local) else {
            throw TandemError("The decision service address must start with https://.")
        }
        return url
    }

    enum Verdict: Equatable {
        case finished(Double)
        case notFinished(Double)
        case unsure(Double)

        /// A confident yes or no decides. Anything between wakes Skydive to look.
        init(probability: Double) {
            if probability >= 0.7 {
                self = .finished(probability)
            } else if probability <= 0.3 {
                self = .notFinished(probability)
            } else {
                self = .unsure(probability)
            }
        }
    }

    /// The Jev version that accepts pictures.
    static let defaultModel = "typesafe/jev-1.14"
    /// The provider accepts pictures from 256 to 1568 pixels on each side.
    static let sides = 256...1568

    /// Shown in messages, for example "OpenRouter" or the custom service’s host.
    let name: String
    let endpoint: URL
    let model: String
    let key: String

    /// What Tandem knows about the wait, sent alongside the pictures.
    struct Context {
        var app: String
        var title: String
        var note: String
        var watchedSeconds: Int
        var stillSeconds: Int
        /// The window when the wait began, for comparison. Nil if it couldn’t be made.
        var before: Data?
        /// The window now that it has stopped changing.
        var now: Data
    }

    /// Build the request. With no context it is a text-only check that the key works.
    func request(question: String, context: Context?) throws -> URLRequest {
        var body: [String: Any] = [
            "model": model,
            "state": "A check that this key works.",
            "questions": ["finished": ["type": "noul", "instructions": question]],
        ]
        if let context {
            func picture(_ jpeg: Data) -> [String: String] {
                ["type": "image", "format": "jpg", "data_base64": jpeg.base64EncodedString()]
            }
            var assets = ["now": picture(context.now)]
            if let before = context.before { assets["before"] = picture(before) }
            body["assets"] = assets
            body["state"] =
                [
                    "situation":
                        "An agent is waiting for something to finish in one app window. The picture `now` shows the window after it stopped changing."
                        + (context.before == nil ? "" : " The picture `before` shows it when the wait began."),
                    "app": context.app,
                    "window_title": context.title,
                    "agent_note": context.note,
                    "seconds_watched": context.watchedSeconds,
                    "seconds_unchanged": context.stillSeconds,
                ] as [String: Any]
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Read the probability of "yes" from a response body.
    static func probability(from data: Data) throws -> Double {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let answers = root["answers"] as? [String: Any],
            let answer = answers["finished"] as? [String: Any]
        else { throw TandemError("The decision service sent an answer Tandem couldn’t read.") }
        if answer["type"] as? String == "refusal" {
            throw TandemError("The decision service declined to answer.")
        }
        guard let value = (answer["noul"] as? NSNumber)?.doubleValue, (0...1).contains(value) else {
            throw TandemError("The decision service sent an answer Tandem couldn’t read.")
        }
        return value
    }

    func ask(_ question: String, context: Context?) async throws -> Double {
        let (data, response) = try await URLSession.shared.data(
            for: request(question: question, context: context))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let detail = String(decoding: data.prefix(200), as: UTF8.self)
            throw TandemError("\(name) answered \(status). \(detail)")
        }
        return try Self.probability(from: data)
    }

    /// The question put to the model about the window picture.
    static func question(for criterion: String) -> String {
        "Does `now` show that this is true: \(criterion)"
    }

    /// A JPEG of the window that fits the provider’s size limits, or nil when the
    /// window’s shape can’t be made to fit.
    @MainActor
    static func jpeg(of image: CGImage) -> Data? {
        let longest = max(image.width, image.height)
        let scale = min(1, Double(sides.upperBound) / Double(longest))
        let width = Int(Double(image.width) * scale)
        let height = Int(Double(image.height) * scale)
        guard width >= sides.lowerBound, height >= sides.lowerBound,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }
}

/// Keeps the decision-service key in the login keychain, never in a file.
enum KeyStore {
    private static let service = "local.tandem.mac.judge"

    private static func query(_ provider: Judge.Provider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
    }

    static func save(_ key: String, for provider: Judge.Provider) throws {
        SecItemDelete(query(provider) as CFDictionary)
        var item = query(provider)
        item[kSecValueData as String] = Data(key.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw TandemError("The keychain refused to save the key (error \(status)).")
        }
    }

    static func load(_ provider: Judge.Provider) -> String? {
        var item = query(provider)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(_ provider: Judge.Provider) {
        SecItemDelete(query(provider) as CFDictionary)
    }
}
