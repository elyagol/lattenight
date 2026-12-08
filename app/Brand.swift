// The product name lives here and only here. build.sh reads `name`, `bundleID`, `version` and `build`
// from this file for Info.plist and the .app folder name, and every user-facing string that says the
// name uses Brand.name. To rename: change these lines, rebuild.
enum Brand {
    static let name = "Latte Night"
    static let bundleID = "com.elyagol.lattenight"
    /// The bundle id before the rename; settings are carried over from it once.
    static let legacyBundleID = "com.elyagol.claude-awake"
    static let version = "3.1.0"
    static let build = "4"
}
