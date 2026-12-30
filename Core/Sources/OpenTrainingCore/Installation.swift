import Foundation

/// With a free Apple ID an installed app opens for 7 days. The end date is in the profile inside the app.
public enum Installation {
    public static func end(profile: Data) -> Date? {
        guard let from = profile.range(of: Data("<?xml".utf8)), let to = profile.range(of: Data("</plist>".utf8), in: from.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: profile[from.lowerBound..<to.upperBound], format: nil) as? [String: Any] else { return nil }
        return plist["ExpirationDate"] as? Date
    }
}
