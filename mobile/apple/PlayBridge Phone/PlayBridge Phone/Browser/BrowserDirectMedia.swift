// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A link that opens straight onto a media file. Some hosts (GitHub release assets, for one) send
/// such a file as an attachment with a generic type, so WebKit offers a download and never loads a
/// page that could show a player. The file can still be cast.
enum BrowserDirectMedia {
    private static let extensions: Set<String> = [
        "mp4", "m4v", "mov", "webm", "mkv", "avi", "ts", "m3u8", "mpd",
        "mp3", "m4a", "aac", "ogg", "oga", "opus", "flac", "wav",
    ]
    private static let mimeTypes: Set<String> = [
        "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl",
        "application/dash+xml", "application/ogg",
    ]

    /// True when the response is a media file, by its type, its suggested file name or its address.
    static func isMedia(mimeType: String?, suggestedFilename: String?, url: URL?) -> Bool {
        let mime = (mimeType ?? "").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        if mime.hasPrefix("video/") || mime.hasPrefix("audio/") || mimeTypes.contains(mime) { return true }
        for name in [suggestedFilename, url?.lastPathComponent] {
            guard let name, let dot = name.lastIndex(of: "."), dot != name.startIndex else { continue }
            if extensions.contains(String(name[name.index(after: dot)...]).lowercased()) { return true }
        }
        return false
    }

    /// The `detectedBy` value to report the file with: a media type is stronger evidence than a name.
    static func detectedBy(mimeType: String?) -> String {
        let mime = (mimeType ?? "").lowercased()
        return mime.hasPrefix("video/") || mime.hasPrefix("audio/") || mimeTypes.contains(mime.split(separator: ";").first.map(String.init) ?? "")
            ? "content_type" : "url_extension"
    }
}
