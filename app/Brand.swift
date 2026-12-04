// The product name lives here and only here. build.sh reads `name`, `bundleID`, `version` and `build`
// from this file for Info.plist and the .app folder name, and every user-facing string that says the
// name uses Brand.name. To rename: change these lines, rebuild.
// (The name is a placeholder until the final name is chosen.)
enum Brand {
    static let name = "Claude Awake"
    static let bundleID = "com.elyagol.claude-awake"
    static let version = "3.0.0"
    static let build = "3"
}
