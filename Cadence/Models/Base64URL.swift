import Foundation

/// URL-safe base64 without padding — the history backup's sealed archive and `cadence://workout/…` links use it.
enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}

/// How the history backup combines this iPhone's rows with the stored archive's
/// (`CadenceBackupService.writeBackup`). Pure.
enum BackupMerge {
    /// Local rows, plus stored rows this iPhone never had. A row this iPhone wrote and has since deleted stays deleted.
    static func rows<Row>(local: [Row], stored: [Row], written: Set<UUID>, id: (Row) -> UUID) -> [Row] {
        let storedByID = Dictionary(stored.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let keep = Set(storedByID.keys).subtracting(local.map(id)).subtracting(written)
        return local + keep.compactMap { storedByID[$0] }
    }
}
