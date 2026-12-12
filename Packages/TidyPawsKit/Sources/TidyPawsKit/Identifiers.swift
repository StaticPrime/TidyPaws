import Foundation

/// TidyPaws' programs, by the identifiers they're signed with, and the team that signs them.
public enum TidyIdentifiers {
    /// The team that signs this build, from the Info.plist of the program asking.
    public static let team = Bundle.main.object(forInfoDictionaryKey: "TidyTeamID") as? String ?? "PNQZ3UU9R9"
    public static let app = "com.pugglesoft.TidyPaws"
    public static let helper = "com.pugglesoft.TidyPaws.Helper"
    public static let tool = "com.pugglesoft.TidyPaws.cli"
    public static let admin = "com.pugglesoft.TidyPaws.admin"

    /// Where the Helper keeps its records (the activity ledger, its settings), which only the person can read.
    public static func supportFolder(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/TidyPaws", isDirectory: true)
    }
}
