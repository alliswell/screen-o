import Foundation

/// Google Drive for desktop tags every synced file with its Drive file ID in an
/// extended attribute. Reading it gives us a shareable link with no sign-in or API.
enum DriveLink {
    private static let attributePrefix = "com.google.drivefs.item-id"

    static func itemID(at url: URL) -> String? {
        let path = url.path
        let listSize = listxattr(path, nil, 0, 0)
        guard listSize > 0 else { return nil }
        var list = [CChar](repeating: 0, count: listSize)
        let listed = listxattr(path, &list, listSize, 0)
        guard listed > 0 else { return nil }

        let names = list[0..<listed].split(separator: 0).map {
            String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        guard let name = names.first(where: { $0.hasPrefix(attributePrefix) }) else { return nil }

        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var value = [UInt8](repeating: 0, count: size)
        let read = getxattr(path, name, &value, size, 0, 0)
        guard read > 0 else { return nil }

        let id = String(decoding: value[0..<read], as: UTF8.self)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return id.isEmpty ? nil : id
    }

    /// Drive assigns the real ID a few seconds after the file lands in the folder.
    static func waitForID(at url: URL, timeout: TimeInterval) async -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let id = itemID(at: url), !id.hasPrefix("local-") { return id }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return nil
    }

    static func link(forID id: String) -> String {
        "https://drive.google.com/file/d/\(id)/view"
    }
}
