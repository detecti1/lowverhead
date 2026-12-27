import Foundation
import Kit

// Configured only when a Lowverhead repository is available for releases.
enum Lowverhead {
    // Use only for strings describing this app. Keep original credits intact.
    static func appLabel(_ key: String) -> String {
        localizedString(key).replacingOccurrences(of: "Stats", with: "Lowverhead")
    }

    static let repository: URL? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "LowverheadRepositoryURL") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
    }()
}
