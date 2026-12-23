import Foundation

public enum AppVersion {
    /// The version and build number from the bundle's Info.plist, such as "0.1.0 (57)".
    public static let text: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let version = info["CFBundleShortVersionString"] as? String,
            let build = info["CFBundleVersion"] as? String
        else {
            return "development build"
        }
        return "\(version) (\(build))"
    }()
}
