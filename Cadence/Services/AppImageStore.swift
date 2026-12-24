import SwiftUI
import UIKit

/// Stores user-provided insignia and styling images in the app Documents directory.
/// Bundled artwork should live in `Assets.xcassets`; this store is for runtime/custom uploads.
enum AppImageStore {
    static let insigniaFolderName = "CustomInsignia"

    static var insigniaDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent(insigniaFolderName, isDirectory: true)
    }

    @discardableResult
    static func ensureDirectoryExists() -> URL {
        let directory = insigniaDirectory
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    static func saveInsignia(_ image: UIImage, named filename: String) throws -> URL {
        let directory = ensureDirectoryExists()
        let url = directory.appendingPathComponent(filename)
        guard let data = image.pngData() else {
            throw AppImageStoreError.encodingFailed
        }
        try data.write(to: url, options: .atomic)
        return url
    }

    static func insigniaURL(named filename: String) -> URL? {
        let url = insigniaDirectory.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func loadInsignia(named filename: String) -> UIImage? {
        guard let url = insigniaURL(named: filename) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    static func listInsigniaFiles() -> [URL] {
        ensureDirectoryExists()
        return (try? FileManager.default.contentsOfDirectory(at: insigniaDirectory, includingPropertiesForKeys: nil)) ?? []
    }
}

enum AppImageStoreError: LocalizedError {
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .encodingFailed: "Could not encode image data."
        }
    }
}