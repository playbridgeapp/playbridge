import SwiftUI

/// Pre-play screen shown over the player while it loads the video.
///
/// The title is the whole interface. While the player loads, it pulses. Once the video is ready
/// it fills from left to right over the countdown, and playback starts when it is full. Select
/// starts at once. With a saved place the video resumes there, and Down starts from 0:00 instead,
/// with a one-line hint saying so. Menu leaves.
struct PrePlayView: View {
    let metadata: Playbridge_VisualMetadata
    let savedPositionMs: Int64?
    let durationMs: Int64?
    /// True once the player underneath has loaded the video and could play it.
    let itemLoaded: Bool
    let onStart: (Int64?) -> Void
    let onBack: () -> Void

    private let colors = TvColors.dark
    private let totalCountdown: Double = 5.0
    /// If the player never reports ready, hand over anyway so its own loading and error screens show.
    private let maxConnectWait: UInt64 = 20_000_000_000
    /// How long a title logo may take before the title is shown as text instead.
    private let maxLogoWait: UInt64 = 3_000_000_000
    private let unfilledOpacity = 0.38

    private enum LogoState { case loading, loaded, failed }

    @State private var backdropLoaded = false
    @State private var logoState: LogoState = .loading
    /// When the countdown began. Nil while connecting.
    @State private var countdownStart: Date?
    @State private var started = false
    @State private var countdownTask: Task<Void, Never>?
    @State private var connectTask: Task<Void, Never>?
    @State private var logoTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var resumeInfo: (fraction: Double, stoppedText: String, buttonTitle: String)? {
        HomeFormatting.prePlayResumeInfo(positionMs: savedPositionMs, durationMs: durationMs)
    }

    private var logoURLs: [URL] {
        metadata.hasLogoURL ? ArtworkURL.candidates(metadata.logoURL, kind: .logo) : []
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.ignoresSafeArea()

            backdrop

            fade

            VStack(alignment: .leading, spacing: TvScale.pt(8)) {
                if metadata.hasSeason && metadata.hasEpisode {
                    Text("Season \(metadata.season) · Episode \(metadata.episode)")
                        .font(.system(size: TvScale.pt(20), weight: .medium))
                        .foregroundColor(colors.accent)
                }
                titleArt
                if metadata.hasSeason && metadata.hasEpisode && metadata.hasEpisodeTitle {
                    Text(metadata.episodeTitle)
                        .font(.system(size: TvScale.pt(26), weight: .semibold))
                        .foregroundColor(colors.onSurface)
                        .lineLimit(2)
                }
            }
            .padding(.leading, TvSpacing.screenGutter)
            .padding(.bottom, TvScale.pt(84))

            if resumeInfo != nil, countdownStart != nil {
                let position = savedPositionMs.map(HomeFormatting.formatShortTime) ?? ""
                Text("Resuming at \(position). Press Down to start over")
                    .font(TvText.caption)
                    .foregroundColor(colors.onSurfaceMuted)
                    .padding(.leading, TvSpacing.screenGutter)
                    .padding(.bottom, TvScale.pt(52))
            }

            // Select and Down arrive here: the whole screen is one focusable control.
            Button(action: { start(nil) }) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(TvNoChromeButtonStyle())
            .focusEffectDisabled()
            .focused($focused)
            .onMoveCommand { direction in
                if direction == .down { startOver() }
            }
            .appRemoteAction({ start(nil) }, direction: { direction in
                guard direction == .down, countdownStart != nil, resumeInfo != nil else { return false }
                startOver()
                return true
            })
        }
        .ignoresSafeArea()
        .onAppear {
            focused = true
            if itemLoaded { markReady() } else { startConnectWait() }
            startLogoWait()
        }
        .onChange(of: itemLoaded) { _, loaded in
            if loaded { markReady() }
        }
        .onDisappear {
            countdownTask?.cancel()
            connectTask?.cancel()
            logoTask?.cancel()
        }
        .onExitCommand(perform: onBack)
    }

    // MARK: Artwork

    /// Full-bleed artwork. Only a black fade along the bottom, for the title, and a light one at
    /// the top sit on it, so the picture stays visible.
    @ViewBuilder
    private var backdrop: some View {
        GeometryReader { proxy in
            let urls = metadata.hasBackdropURL ? ArtworkURL.candidates(metadata.backdropURL, kind: .backdrop) : []
            ArtworkImage(urls: urls, onResult: { ok in
                withAnimation(.easeIn(duration: 0.4)) { backdropLoaded = ok }
            }) { image in
                image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .opacity(backdropLoaded ? 1 : 0)
            } placeholder: {
                Color.clear
            }
        }
        .ignoresSafeArea()
    }

    private var fade: some View {
        LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.4), location: 0.0),
                .init(color: .clear, location: 0.22),
                .init(color: .clear, location: 0.44),
                .init(color: Color.black.opacity(0.62), location: 0.74),
                .init(color: Color.black.opacity(0.9), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    // MARK: Title

    /// The title as the logo image the sender passed, or as text. The text takes over when there
    /// is no logo, when it fails to load, or when it is still loading after `maxLogoWait`. While
    /// it loads the slot stays empty, so the title does not show as text and then swap for the logo.
    private var titleArt: some View {
        TimelineView(.animation(paused: false)) { context in
            let connecting = countdownStart == nil
            let fill = connecting ? 0 : min(1, max(0, context.date.timeIntervalSince(countdownStart!) / totalCountdown))
            let dim = connecting ? pulse(at: context.date) : unfilledOpacity
            if logoURLs.isEmpty || logoState == .failed {
                filled(titleText, fill: fill, dim: dim)
            } else {
                filled(titleLogo, fill: fill, dim: logoState == .loaded ? dim : 0, hideBright: logoState != .loaded)
            }
        }
    }

    private var titleText: some View {
        Text(metadata.title)
            .font(.system(size: TvScale.pt(72), weight: .medium))
            .foregroundColor(colors.onSurface)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var titleLogo: some View {
        ArtworkImage(urls: logoURLs, onResult: { ok in
            logoState = ok ? .loaded : .failed
        }) { image in
            // The height is fixed, so the slot never changes the title's vertical position, and the
            // width follows the logo, so the fill runs across the logo and not an empty slot.
            image
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: TvScale.pt(120))
        } placeholder: {
            Color.clear.frame(width: 1, height: TvScale.pt(120))
        }
    }

    /// `content` drawn twice: dimmed underneath, and at full strength on top, shown from the left
    /// edge to `fill` of its width.
    private func filled<Content: View>(_ content: Content, fill: Double, dim: Double, hideBright: Bool = false) -> some View {
        ZStack(alignment: .leading) {
            content.opacity(dim)
            content
                .mask(alignment: .leading) {
                    Rectangle().scaleEffect(x: fill, y: 1, anchor: .leading)
                }
                .opacity(hideBright ? 0 : 1)
        }
    }

    /// While connecting the title pulses between dim and bright.
    private func pulse(at date: Date) -> Double {
        let period = 2.2
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
        let wave = 0.5 - 0.5 * cos(phase * 2 * Double.pi)
        return 0.3 + (0.95 - 0.3) * wave
    }

    // MARK: Flow

    /// The video is ready: the title starts to fill, and playback follows when it is full.
    private func markReady() {
        guard countdownStart == nil, !started else { return }
        connectTask?.cancel()
        countdownStart = Date()
        let total = UInt64(totalCountdown * 1_000_000_000)
        countdownTask = Task {
            try? await Task.sleep(nanoseconds: total)
            if !Task.isCancelled {
                await MainActor.run { start(nil) }
            }
        }
    }

    private func startConnectWait() {
        connectTask = Task {
            try? await Task.sleep(nanoseconds: maxConnectWait)
            if !Task.isCancelled {
                await MainActor.run { markReady() }
            }
        }
    }

    private func startLogoWait() {
        guard !logoURLs.isEmpty else { return }
        logoTask = Task {
            try? await Task.sleep(nanoseconds: maxLogoWait)
            if !Task.isCancelled {
                await MainActor.run {
                    if logoState == .loading { logoState = .failed }
                }
            }
        }
    }

    /// Select does nothing until the video is ready, then starts at once. The saved place applies
    /// when `position` is nil, as it did before.
    private func start(_ position: Int64?) {
        guard !started, countdownStart != nil else { return }
        started = true
        countdownTask?.cancel()
        onStart(position)
    }

    private func startOver() {
        guard countdownStart != nil, resumeInfo != nil else { return }
        start(0)
    }
}
