import SwiftUI
import UIKit

/// Right-side action panel opened by long-pressing (or pressing Play/Pause on) a bookmark tile.
struct BookmarkActionsOverlay: View {
    let item: PlaybackHistoryItem
    let thumbnailURL: URL?
    let onPlay: (Bool) -> Void
    let onRemove: () -> Void
    let onDismiss: () -> Void

    @Environment(\.tvColors) private var colors
    @Environment(\.appRemoteDriver) private var appRemoteDriver
    @State private var resumeFocusID = AppFocusID()

    private var hasResume: Bool { item.resumePositionMs != nil }

    private var resumeTitle: String {
        if let resumeMs = item.resumePositionMs {
            return "Resume from \(HomeFormatting.formatShortTime(resumeMs))"
        }
        return "Play"
    }

    private var subtitleText: String? {
        HomeFormatting.bookmarkSubtitle(
            positionMs: item.positionMs,
            durationMs: item.durationMs,
            resumePositionMs: item.resumePositionMs
        )
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            // No header: like Android TV, the panel opens with a large thumbnail, then the title.
            TvSidePanel(title: "", tone: .app) {
                Group {
                    if let thumbnailURL, let uiImage = UIImage(contentsOfFile: thumbnailURL.path) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        colors.tileBlue
                            .overlay(
                                Image(systemName: "film")
                                    .font(.system(size: TvScale.pt(36)))
                                    .foregroundColor(colors.onTileBlue.opacity(0.75))
                            )
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: TvRadius.thumbSmall))

                VStack(alignment: .leading, spacing: TvScale.pt(4)) {
                    Text(item.title ?? "Untitled Video")
                        .font(TvText.panelTitle)
                        .foregroundColor(colors.onSurface)
                        .lineLimit(2)
                    if let subtitleText {
                        Text(subtitleText)
                            .font(TvText.small)
                            .foregroundColor(colors.onSurfaceMuted)
                            .lineLimit(1)
                    }
                }
                .padding(.bottom, TvScale.pt(8))

                TvListRow(
                    title: resumeTitle,
                    selected: true,
                    activeFill: true,
                    tone: .app,
                    focusID: resumeFocusID,
                    action: { onPlay(false) }
                )

                if hasResume {
                    TvListRow(
                        title: "Start over",
                        tone: .app,
                        action: { onPlay(true) }
                    )
                }

                TvListRow(
                    title: "Remove bookmark",
                    tone: .app,
                    action: onRemove
                )
            }
        }
        .appRemoteScope(back: onDismiss, home: onDismiss, initialFocus: resumeFocusID)
        .onExitCommand(perform: onDismiss)
        .onAppear {
            // The tile that opened this panel holds focus until it is disabled; move it to the first action.
            DispatchQueue.main.async { appRemoteDriver?.focus(resumeFocusID) }
        }
    }
}
