import 'package:flutter/foundation.dart';
import 'media_kind.dart';

/// One playlist entry. Carries the playback essentials the engines consume
/// (url/title/headers/subtitles) plus the protocol metadata the server echoes
/// back to the phone in `playlist_status` (season/episode/imdbId/bingeGroup)
/// and the resume point ([startPositionMs]).
class QueueItem {
  QueueItem({
    required this.url,
    required this.title,
    this.headers,
    this.progressIdentity,
    this.subtitles,
    this.subtitleResources,
    this.startPositionMs,
    this.bingeGroup,
    this.season,
    this.episode,
    this.imdbId,
    this.tmdbId,
    this.backdropUrl,
    this.posterUrl,
    this.logoUrl,
    this.overview,
    this.year,
    this.rating,
    this.runtime,
    this.episodeTitle,
    this.originalUrl,
    this.originalHeaders,
    this.contentType,
    this.declaredMediaKind,
    this.displayDurationMs,
    this.artist,
    this.album,
    this.artworkUrl,
    this.playlistBody,
    this.audioUrl,
    this.preplay = false,
    this.skipPreplay = false,
    this.skipHistory = false,
    this.enforcePageNetworkPolicy = false,
    this.allowedPrivateOrigins = const [],
    this.localUserInitiated = false,
    this.senderItemId,
  });

  /// Public title/episode identifiers only; no webhook URL or credentials.
  final Map<String, Object?>? progressIdentity;
  final String url;
  final String title;
  final Map<String, String>? headers;
  final List<String>? subtitles;
  final List<SubtitleRequest>? subtitleResources;

  /// The pre-proxy URL and headers, set by [PlaybackRequestPreparer] when
  /// routing through the loopback proxy so the toggle can reverse the rewrite.
  final String? originalUrl;
  final Map<String, String>? originalHeaders;
  final String? contentType;
  final String? declaredMediaKind;
  final int? displayDurationMs;
  final String? artist;
  final String? album;
  final String? artworkUrl;

  MediaKind get mediaKind => resolveMediaKind(
        declared: declaredMediaKind,
        url: originalUrl ?? url,
        contentType: contentType,
      );

  /// Synthetic multivariant playlist text from the extension (absolute child
  /// URIs). Materialized to a temp `.m3u8` before mpv open — not a data: URL.
  final String? playlistBody;

  /// Companion demuxed audio media playlist URL (same live session), if any.
  final String? audioUrl;

  /// Sender opted in to the pre-play screen. Artwork alone never shows it.
  final bool preplay;

  /// Suppress the initial presentation screen without discarding visual metadata.
  /// Wins over [preplay] when both are set.
  final bool skipPreplay;

  /// Sender requests no receiver history for this item, including after rerouting.
  final bool skipHistory;

  /// Untrusted webpage media must remain behind the receiver-side proxy so
  /// every manifest, segment, subtitle, and redirect uses its network policy.
  final bool enforcePageNetworkPolicy;
  final List<String> allowedPrivateOrigins;

  /// True only for playback the user started on this device (file/URL open,
  /// history, favorites). Never derive it from a network payload field: it is
  /// the only signal that may unlock DNS-derived LAN trust in the proxy.
  final bool localUserInitiated;

  /// The queue item id the sender gave this entry (`item_id`); kept as its id in the queue so
  /// the sender can refer to it later. Null: the receiver makes one up.
  final String? senderItemId;

  /// Origins to hand to the proxy when registering this item (page grants only).
  List<String>? get proxyAllowedPrivateOrigins =>
      enforcePageNetworkPolicy ? allowedPrivateOrigins : null;

  /// True for non-page items that did not originate locally. The proxy must not
  /// derive DNS-based LAN trust for them.
  bool get proxyRemoteOrigin =>
      !enforcePageNetworkPolicy && !localUserInitiated;

  /// Resume point (ms) seeded from the phone's resume store. Mutable because
  /// it is consumed (nulled) after the first seek, so re-playing this item
  /// from the playlist overlay starts from the beginning.
  int? startPositionMs;

  /// Stremio bingeGroup — echoed in `playlist_status` so the phone can
  /// re-attach its lazy episode queue after a restart.
  final String? bingeGroup;
  final int? season;
  final int? episode;
  final String? imdbId;
  final String? tmdbId;

  // Visual metadata for the pre-play screen (from the payload's VisualMetadata).
  final String? backdropUrl;
  final String? posterUrl;
  final String? logoUrl;
  final String? overview;
  final String? year;
  final String? rating;
  final String? runtime;
  final String? episodeTitle;

  /// True when there's enough metadata to render a pre-play screen.
  bool get hasPrePlayMetadata => backdropUrl != null || posterUrl != null;
}

/// An independently authenticated subtitle resource supplied by a sender.
class SubtitleRequest {
  const SubtitleRequest({
    required this.url,
    this.headers = const <String, String>{},
    this.label,
    this.language,
  });

  final String url;
  final Map<String, String> headers;
  final String? label;
  final String? language;
}

enum EngineType {
  mpvInternal,
}

/// Live playback statistics sampled from the player (currently only the internal
/// MPV engine). All fields are nullable because a property may be unavailable
/// until the stream is fully open.
class PlaybackStats {
  const PlaybackStats({
    this.droppedVo = 0,
    this.droppedDecoder = 0,
    this.fps,
    this.containerFps,
    this.displayFps,
    this.videoBitrate,
    this.audioBitrate,
    this.hwdec,
    this.avsync,
    this.width,
    this.height,
    this.videoCodec,
    this.cacheDuration,
  });

  final int
      droppedVo; // frames dropped by the video output (display can't keep up)
  final int
      droppedDecoder; // frames dropped during decoding (CPU/GPU can't keep up)
  final double? fps; // estimated output fps
  final double? containerFps; // source/container fps
  final double? displayFps; // monitor refresh estimate
  final double? videoBitrate; // bits/sec
  final double? audioBitrate; // bits/sec
  final String? hwdec; // active hardware decoder, or "no"
  final double? avsync; // A/V desync in seconds
  final int? width;
  final int? height;
  final String? videoCodec;
  final double? cacheDuration; // seconds of demuxer cache ahead
}

/// Engine-agnostic description of a selectable track, in the shape the phone
/// remote expects (`tracks` message: id/name/selected).
class TrackInfo {
  const TrackInfo(
      {required this.id, required this.name, this.selected = false});
  final String id;
  final String name;
  final bool selected;
}

/// One chapter marker of the open media file (`chapter-list` on mpv).
class ChapterInfo {
  const ChapterInfo({required this.startMs, this.title});
  final int startMs;
  final String? title;

  @override
  bool operator ==(Object other) =>
      other is ChapterInfo && other.startMs == startMs && other.title == title;

  @override
  int get hashCode => Object.hash(startMs, title);
}

abstract class PlayerEngine extends ChangeNotifier {
  VoidCallback? onCompleted;
  void Function(String)? onError;

  /// Native pause intent, independent of buffering. Null lets test/alternate engines use the controller intent.
  bool? get playbackRequested => null;

  /// A bounded failure category seen since playback was last healthy (such as
  /// `mpv_http_403`), never raw engine text. Null when nothing was recorded.
  String? get failureCategory => null;

  /// The current video frame as encoded image bytes, or null when the engine
  /// cannot capture one (no video, or an engine without frame access).
  Future<Uint8List?> captureFrame() async => null;

  String get state; // idle | buffering | playing | paused | ended
  int get positionMs;
  int get durationMs;
  double get volume => 1.0;
  bool get isLive => false;
  bool get isSeekable => durationMs > 0;
  int get currentVideoHeight => 0;

  /// Chapter markers of the currently open file, empty until it has loaded.
  List<ChapterInfo> get chapters => const [];

  /// Absolute media position (ms) up to which data is buffered; null if unknown.
  int? get bufferedMs => null;

  /// Repeat the current file, never the queue.
  Future<void> setLooping(bool enabled) async {}

  // Track management (optional, implementations can return empty/no-op)
  dynamic get tracks;
  dynamic get track;
  Future<void> setAudioTrack(dynamic t);
  Future<void> setSubtitleTrack(dynamic t);

  /// Current playback rate. 1.0 is normal speed.
  double get playbackRate => 1.0;

  /// Apply [rate]. Engines that cannot change speed ignore this.
  Future<void> setPlaybackRate(double rate) async {}

  /// Fit / Zoom / Fill. Engines that cannot scale ignore this.
  Future<void> setVideoScaling(String mode) async {}

  /// Subtitle cue offset in milliseconds. Engines that cannot delay ignore this.
  Future<void> setSubtitleDelayMs(int delayMs) async {}

  /// Engine-agnostic track lists for the phone remote. Default: none.
  List<TrackInfo> get audioTrackInfos => const [];
  List<TrackInfo> get subtitleTrackInfos => const [];

  /// Select a track by the id previously reported in [audioTrackInfos] /
  /// [subtitleTrackInfos] ("auto"/"no" allowed). Default: no-op.
  Future<void> selectAudioTrackById(String id) async {}
  Future<void> selectSubtitleTrackById(String id) async {}

  /// Attach an already downloaded sidecar to the currently playing item.
  Future<bool> addExternalSubtitleFile(String path, String label) async =>
      false;

  Future<void> open(QueueItem item);
  Future<void> openPlaylist(
    List<QueueItem> items,
    int startIndex, {
    bool play = true,
  }) async {
    await open(items[startIndex]);
    if (!play) await pause();
  }

  Future<void> resume();
  Future<void> pause();
  Future<void> seek(Duration position);

  /// A live stream: jump to the live point. Engines without live support do nothing.
  Future<void> seekToLive() async {}
  Future<void> setVolume(double volume) async {}
  Future<void> stop();
  @override
  Future<void> dispose();
}
