// SPDX-License-Identifier: MPL-2.0
import Foundation

@main struct BrowserDirectMediaTests {
    static func main() {
        let github = URL(string: "https://github.com/playbridgeapp/playbridge/releases/download/test-media/bbb-h264-aac-stereo.mp4")
        let signed = URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/1258661866/2c1a8542?sp=r")
        // The case from the bug: a generic type, the name only in the file name.
        precondition(BrowserDirectMedia.isMedia(mimeType: "application/octet-stream", suggestedFilename: "bbb-h264-aac-stereo.mp4", url: signed))
        precondition(BrowserDirectMedia.isMedia(mimeType: "application/octet-stream", suggestedFilename: nil, url: github))
        precondition(BrowserDirectMedia.isMedia(mimeType: "video/mp4", suggestedFilename: nil, url: signed))
        precondition(BrowserDirectMedia.isMedia(mimeType: "Audio/MPEG; charset=x", suggestedFilename: nil, url: nil))
        precondition(BrowserDirectMedia.isMedia(mimeType: "application/vnd.apple.mpegurl", suggestedFilename: nil, url: nil))
        precondition(BrowserDirectMedia.isMedia(mimeType: nil, suggestedFilename: "Movie.MKV", url: nil))
        // Other downloads stay downloads.
        precondition(!BrowserDirectMedia.isMedia(mimeType: "application/octet-stream", suggestedFilename: "app.zip", url: signed))
        precondition(!BrowserDirectMedia.isMedia(mimeType: "application/pdf", suggestedFilename: "doc.pdf", url: nil))
        precondition(!BrowserDirectMedia.isMedia(mimeType: nil, suggestedFilename: ".mp4", url: nil))
        precondition(!BrowserDirectMedia.isMedia(mimeType: nil, suggestedFilename: nil, url: nil))
        precondition(BrowserDirectMedia.detectedBy(mimeType: "video/mp4") == "content_type")
        precondition(BrowserDirectMedia.detectedBy(mimeType: "application/octet-stream") == "url_extension")
        print("PASS: direct media files are told apart from other downloads")
    }
}
