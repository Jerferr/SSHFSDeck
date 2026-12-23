import Foundation

/// Pure lexical path normalization that NEVER touches the filesystem (`stat`/`lstat`).
/// Crucial for macOS NFS/FUSE-T mountpoints: calling `URL(fileURLWithPath:)` or
/// `standardizedFileURL` on a disconnected mountpoint blocks the thread in kernel `U` state!
enum MountPath {
    static func normalize(_ rawPath: String) -> String {
        let expanded = (rawPath as NSString).expandingTildeInPath
        let isAbsolute = expanded.hasPrefix("/")
        var parts: [String] = []

        for component in expanded.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." {
                continue
            } else if component == ".." {
                if !parts.isEmpty {
                    parts.removeLast()
                }
            } else {
                parts.append(String(component))
            }
        }

        if isAbsolute {
            return parts.isEmpty ? "/" : "/" + parts.joined(separator: "/")
        } else {
            return parts.joined(separator: "/")
        }
    }

    static func compact(_ rawPath: String) -> String {
        let home = normalize(NSHomeDirectory())
        let path = normalize(rawPath)
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
