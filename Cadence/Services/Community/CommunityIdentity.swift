import Foundation

/// Pure helpers for friend codes and people labels. CloudKit ids, emails, and
/// UUID-looking strings must never appear as a teammate’s name or @handle.
enum CommunityIdentity {
    static func normalizedInviteCode(_ raw: String) -> String {
        let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let compact = upper.filter { $0.isLetter || $0.isNumber }
        if (4...12).contains(compact.count) {
            return compact
        }
        let tokens = upper.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if let match = tokens.last(where: { (6...12).contains($0.count) }) {
            return match
        }
        return compact
    }

    static func isCloudKitRecordName(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("_"), t.count >= 16 { return true }
        let hex = t.filter { $0.isHexDigit || $0 == "-" || $0 == "_" }
        return t.hasPrefix("_") && hex.count == t.count && t.count >= 16
    }

    static func isOpaqueIdentity(_ raw: String?) -> Bool {
        let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if t.isEmpty { return true }
        if isCloudKitRecordName(t) { return true }
        if t.hasPrefix("__") { return true }
        if t.contains("@") { return true }
        if UUID(uuidString: t) != nil { return true }
        let hexish = t.filter { $0.isHexDigit || $0 == "-" || $0 == "_" }
        if hexish.count == t.count && t.count >= 16 { return true }
        return false
    }

    static func humanDisplayName(_ raw: String?) -> String {
        let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if isOpaqueIdentity(t) { return "Friend" }
        return t
    }

    static func humanUsername(_ raw: String?, displayName: String) -> String {
        let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if isOpaqueIdentity(t) {
            if displayName != "Friend" {
                let slug = displayName.lowercased().replacingOccurrences(of: " ", with: "_")
                let cleaned = slug.filter { $0.isLetter || $0.isNumber || $0 == "_" }
                return cleaned.isEmpty ? "accepted" : String(cleaned.prefix(32))
            }
            return "accepted"
        }
        return t
    }
}
