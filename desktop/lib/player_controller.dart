import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'media_kind.dart';
import 'playback_speed.dart';
import 'player_engine.dart';
import 'mpv_failure_category.dart';
import 'skip_segment.dart';
import 'subtitle_delay.dart';
import 'subtitle_delay.dart' as subtitle_delay;
import 'video_scaling.dart';
import 'playback_stall_detector.dart';
import 'engines/mpv_engine.dart';
import 'pairing_store.dart';
import 'engines/playback_request_preparer.dart';
import 'stream_proxy_server.dart';
import 'extension_request_debug_log.dart';

/// Coordinator that delegates playback to the active [PlayerEngine].
class PlaybackBoundary {
  const PlaybackBoundary(this.event, this.sessionEnded);
  final String event;
  final bool sessionEnded;
}

class PlaybackFailure {
  const PlaybackFailure({
    required this.error,
    required this.playbackId,
    required this.currentItemId,
    required this.mediaKind,
    this.title,
    this.positionMs = 0,
    this.durationMs = 0,
  });

  final String error;
  final String? playbackId;
  final String? currentItemId;
  final MediaKind? mediaKind;
  final String? title;
  final int positionMs;
  final int durationMs;
}

/// Extracts a 3-digit HTTP status code (100..599) from a structured statusCode
/// field or the exact ffmpeg/mpv 'HTTP error NNN' wording, or null if no
/// reliable status code is present.
@visibleForTesting
int? extractHttpStatus(Object? error) {
  if (error == null) return null;
  if (error is int) {
    return (error >= 100 && error <= 599) ? error : null;
  }
  if (error is num) {
    final code = error.toInt();
    return (code >= 100 && code <= 599) ? code : null;
  }
  try {
    final dynamic dyn = error;
    final dynamic code = dyn.statusCode;
    if (code is int && code >= 100 && code <= 599) {
      return code;
    }
  } catch (_) {}

  final text = error.toString();
  final httpMatch = RegExp(r'\bHTTP error ([1-5][0-9]{2})\b').firstMatch(text);
  if (httpMatch != null) {
    return int.tryParse(httpMatch.group(1)!);
  }

  return null;
}

/// Only fixed sentences leave the player. Exception text, URLs and host names are never interpolated.
@visibleForTesting
String formatPlaybackErrorMessage(Object? rawError, {int? httpStatus}) {
  final category = rawError is String
      ? (mpvFailureCategory('cplayer', rawError) ?? rawError)
      : null;
  final code = category == null
      ? null
      : RegExp(r'^mpv_http_([1-5][0-9]{2})$').firstMatch(category);
  final status = httpStatus ??
      (code == null ? null : int.tryParse(code.group(1)!)) ??
      extractHttpStatus(rawError);
  if (status == 401 || status == 403) {
    return "The link was refused (HTTP $status)";
  }
  if (status == 404 || status == 410) {
    return "The video wasn't found (HTTP $status)";
  }
  if (status != null && status >= 100 && status <= 599) {
    return "The media couldn't be loaded (HTTP $status)";
  }
  if (category == 'mpv_unsupported_format') {
    return "This video format isn't supported";
  }
  if (category == 'mpv_decoder_failure') {
    return "The TV couldn't decode this video";
  }
  if (category == 'mpv_network_failed' ||
      rawError is SocketException ||
      rawError is HandshakeException ||
      rawError is TimeoutException) {
    return "The TV couldn't reach the video server";
  }
  if (category == 'playback_stalled' ||
      category == 'The video stopped loading') {
    return 'The video stopped loading';
  }
  return "The media couldn't be loaded";
}

/// Watch Together's hold on the player: while [active], play, pause and seek from
/// anywhere (keys, controls, media keys, the extension, a phone remote) go to the
/// whole party, which drives the player back through [PlayerController.partyResume]
/// and friends. Each returns false when the party didn't take the action.
abstract interface class PartyControls {
  bool get active;
  bool play();
  bool pause();
  bool seek(int positionMs);
  void videoEnded();
}

class PlayerController extends ChangeNotifier {
  final playbackBoundaries =
      StreamController<PlaybackBoundary>.broadcast(sync: true);
  void _playbackBoundary(String event, {bool sessionEnded = false}) {
    if (_playbackId != null && !playbackBoundaries.isClosed) {
      playbackBoundaries.add(PlaybackBoundary(event, sessionEnded));
    }
  }

  static const int maxQueueItems = 200;
  static const int maxQueueBatchItems = 50;

  /// A linked page may resolve the next episode after the last item completes.
  bool Function()? onLinkedQueueEnd;
  bool _waitingForLinkedItems = false;

  void Function(PlaybackFailure failure)? onTerminalError;
  bool _hasTerminalError = false;
  bool get hasTerminalError => _hasTerminalError;
  String? _terminalError;
  String? get terminalError => _terminalError;

  @visibleForTesting
  Future<void> notifyErrorForTest(String errorMsg, {int? httpStatus}) =>
      _handleTerminalError(errorMsg, httpStatus: httpStatus);

  /// [engineForTest] injects a fake engine (unit tests); production leaves it null.
  PlayerController({
    EngineType initialEngine = EngineType.mpvInternal,
    PlayerEngine? engineForTest,
    bool preselectHlsQuality = false,
    this.store,
    int Function()? monotonicMilliseconds,
  }) : _preselectHlsQuality = preselectHlsQuality {
    _stallClock.start();
    _monotonicMilliseconds =
        monotonicMilliseconds ?? (() => _stallClock.elapsedMilliseconds);
    if (engineForTest != null) {
      _currentType = initialEngine;
      _engine = engineForTest;
      _engine.onCompleted = _onCompleted;
      _engine.onError = _onError;
      _engine.addListener(notifyListeners);
      _hasInited = true;
    } else {
      _setEngine(initialEngine);
    }
  }

  final PairingStore? store;
  final _stallDetector = PlaybackStallDetector();
  final _stallClock = Stopwatch();
  late final int Function() _monotonicMilliseconds;
  Timer? _stallTimer;
  bool _stallPlaybackRequested = false;
  bool _stallHasFirstFrame = false;

  void _startStallMonitor() {
    _stallTimer?.cancel();
    _stallDetector.reset();
    _stallHasFirstFrame = false;
    _stallPlaybackRequested = true;
    _stallTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_currentIndex < 0 ||
          currentMediaKind == MediaKind.image ||
          _hasTerminalError) {
        return;
      }
      if (_engine.state == 'playing') _stallHasFirstFrame = true;
      if (_stallDetector.sample(
        nowMs: _monotonicMilliseconds(),
        buffering: _engine.state == 'buffering',
        playbackRequested:
            _stallPlaybackRequested && _engine.playbackRequested != false,
        hasFirstFrame: _stallHasFirstFrame,
        positionMs: _engine.positionMs,
        bufferedAheadMs:
            math.max(0, (_engine.bufferedMs ?? 0) - _engine.positionMs),
      )) {
        _stallTimer?.cancel();
        unawaited(_handleTerminalError(PlaybackStallDetector.message));
      }
    });
  }

  late PlayerEngine _engine;
  EngineType _currentType = EngineType.mpvInternal;

  void _setEngine(EngineType type) {
    if (type == _currentType && _hasInited) return;

    if (_hasInited) {
      _engine.removeListener(notifyListeners);
      _engine.dispose();
    }

    _currentType = type;
    switch (type) {
      case EngineType.mpvInternal:
        _engine = MpvEngine(preselectHlsQuality: _preselectHlsQuality);
        _engine.onCompleted = _onCompleted;
        _engine.onError = _onError;
    }

    if (_engine is MpvEngine) {
      (_engine as MpvEngine).seedTrackPrefs(
        audioLang: store?.preferredAudioLanguage,
        subLang: store?.preferredSubtitleLanguage,
        subsOff: store?.subtitlesDisabled ?? false,
      );
    }
    _engine.addListener(notifyListeners);
    _hasInited = true;
    notifyListeners();
  }

  /// Test hook: simulate engine end-of-file.
  @visibleForTesting
  void notifyCompletedForTest() => _onCompleted();

  bool _hasInited = false;
  bool _preselectHlsQuality;
  EngineType get engineType => _currentType;
  PlayerEngine get engine => _engine;

  bool get preselectHlsQuality => _preselectHlsQuality;

  /// Applies to the next item opened; current playback is left untouched.
  void setPreselectHlsQuality(bool value) {
    if (_preselectHlsQuality == value) return;
    _preselectHlsQuality = value;
    final engine = _engine;
    if (engine is MpvEngine) engine.preselectHlsQuality = value;
    notifyListeners();
  }

  Future<void> switchEngine(EngineType type) async {
    if (type == _currentType) return;
    await _waitForProxyToggle();

    // 1. Capture current state
    final wasPlaying = state == 'playing';
    final currentPos = Duration(milliseconds: _engine.positionMs);
    final currentItem = _currentIndex >= 0 && _currentIndex < _queue.length
        ? _queue[_currentIndex]
        : null;

    debugPrint(
        '[player] switching engine: $_currentType -> $type at ${currentPos.inSeconds}s');

    // 2. Tear down and swap
    _setEngine(type);

    // 3. Restore state in the new engine
    if (currentItem != null) {
      await _engine.open(currentItem);

      // Give the new engine a moment to initialize before seeking.
      // Some engines need a valid duration before they can seek.
      int retries = 0;
      while (_engine.durationMs <= 0 && retries < 20) {
        await Future.delayed(const Duration(milliseconds: 100));
        retries++;
      }

      if (currentPos > Duration.zero) {
        await _engine.seek(currentPos);
      }
      await _engine.setPlaybackRate(_playbackRate);
      await _applyItemSettings();

      if (!wasPlaying) {
        await _engine.pause();
      }
    }
  }

  /// Fires whenever a new play session is explicitly requested (via playUrl or
  /// playPlaylist). The UI uses this to force focus/fullscreen.
  final ValueNotifier<int> playRequests = ValueNotifier<int>(0);

  /// Fires whenever the active playlist index changes (jump, next, prev,
  /// auto-advance). The server listens to this to broadcast playlist_status.
  final ValueNotifier<int> indexChanges = ValueNotifier<int>(-1);

  /// Bumped whenever the queue *contents* change without the index moving
  /// (queue_add, stop). The server also listens to this for playlist_status.
  final ValueNotifier<int> queueChanges = ValueNotifier<int>(0);

  final List<QueueItem> _queue = [];
  final List<String> _queueItemIds = [];
  int _currentIndex = -1;
  String? _playbackId;
  int _queueRevision = 0;

  /// True while a new item is opening — [PlaybackSurface] paints black over the
  /// VO so a frozen last-frame of the previous item cannot flash (esp. after
  /// the window was unfocused). Lifted only after the engine has real media.
  bool _opening = false;
  bool get isOpening => _opening;
  bool _proxyToggleInProgress = false;
  bool get proxyToggleInProgress => _proxyToggleInProgress;
  bool _videoOutputChanging = false;
  bool get videoOutputChanging => _videoOutputChanging;
  Future<void>? _proxyToggleFuture;
  int _proxyToggleGeneration = 0;

  String? get currentTitle =>
      _currentIndex >= 0 && _currentIndex < _queue.length
          ? _queue[_currentIndex].title
          : null;

  int get currentIndex => _currentIndex;
  List<QueueItem> get queue => List.unmodifiable(_queue);
  List<String> get queueItemIds => List.unmodifiable(_queueItemIds);
  String? get playbackId => _playbackId;
  int get queueRevision => _queueRevision;
  String? get currentItemId =>
      _currentIndex >= 0 && _currentIndex < _queueItemIds.length
          ? _queueItemIds[_currentIndex]
          : null;

  bool get hasPrevious => _currentIndex > 0;
  bool get hasNext => _currentIndex >= 0 && _currentIndex < _queue.length - 1;

  String get state {
    if (_currentIndex < 0) return 'idle';
    if (_hasTerminalError) return 'error';
    if (_waitingForLinkedItems) return 'ended';
    if (currentMediaKind == MediaKind.image) {
      return _imagePlaying ? 'playing' : 'paused';
    }
    return _engine.state;
  }

  MediaKind? get currentMediaKind =>
      _currentIndex >= 0 && _currentIndex < _queue.length
          ? _queue[_currentIndex].mediaKind
          : null;

  Timer? _imageTimer;
  int _imagePositionMs = 0;
  int _imageDurationMs = 0;
  bool _imagePlaying = false;
  double _imageScale = 1;
  double _imageOffsetX = 0;
  double _imageOffsetY = 0;
  double _imageRotationDegrees = 0;
  double _imageTransformAnchorX = 0.5;
  double _imageTransformAnchorY = 0.5;
  bool _imageTransformAnchorActive = false;
  double _imageViewportWidth = 0;
  double _imageViewportHeight = 0;

  double get imageScale => _imageScale;
  double get imageOffsetX => _imageOffsetX;
  double get imageOffsetY => _imageOffsetY;
  double get imageRotationDegrees => _imageRotationDegrees;

  int get positionMs => currentMediaKind == MediaKind.image
      ? _imagePositionMs
      : _engine.positionMs;
  int get durationMs => currentMediaKind == MediaKind.image
      ? _imageDurationMs
      : _engine.durationMs;
  double get volume => _engine.volume;
  bool get isLive =>
      currentMediaKind != null &&
      currentMediaKind != MediaKind.image &&
      !isOpening &&
      _engine.isLive;
  bool get isSeekable =>
      currentMediaKind != null &&
      currentMediaKind != MediaKind.image &&
      !isOpening &&
      _engine.isSeekable;
  int get currentVideoHeight =>
      currentMediaKind == MediaKind.video && !isOpening
          ? _engine.currentVideoHeight
          : 0;

  bool get _timedMediaReady =>
      currentMediaKind != null &&
      currentMediaKind != MediaKind.image &&
      !isOpening;

  /// Chapter markers of the current item. Empty while it opens, when the
  /// engine may still hold the previous file's list, and for images.
  List<ChapterInfo> get chapters =>
      _timedMediaReady ? _engine.chapters : const [];

  /// Absolute position (ms) buffered up to, within [positionMs, durationMs].
  /// Null when unknown, live, or for images.
  int? get bufferedMs {
    if (!_timedMediaReady || isLive) return null;
    final duration = durationMs;
    final buffered = _engine.bufferedMs;
    if (duration <= 0 || buffered == null || buffered <= 0) return null;
    return buffered.clamp(math.min(positionMs, duration), duration).toInt();
  }

  List<SkipSegment> _skipSegments = const [];
  (String?, String?)? _skipSegmentsItem;

  /// Skip segments the UI resolved for the current item. They are bound to the
  /// item that was current when published, so they never describe its successor.
  List<SkipSegment> get skipSegments => currentMediaKind != null &&
          currentMediaKind != MediaKind.image &&
          _skipSegmentsItem == (_playbackId, currentItemId)
      ? _skipSegments
      : const [];

  /// Publish [segments] for the item that is current now.
  void publishSkipSegments(List<SkipSegment> segments) {
    final item = (_playbackId, currentItemId);
    if (_skipSegmentsItem == item && listEquals(_skipSegments, segments)) {
      return;
    }
    _skipSegmentsItem = item;
    _skipSegments = List.unmodifiable(segments);
    notifyListeners();
  }

  bool get hardwareVideoOutput => store?.hardwareVideoOutput ?? true;

  double _playbackRate = 1.0;

  /// Offered-ladder rate currently applied (1.0 after every new item).
  double get playbackRate => _playbackRate;

  /// Snap [rate] onto the TV speed list and apply it to the engine.
  Future<void> setPlaybackRate(double rate) async {
    final snapped = nearestPlaybackSpeed(rate);
    final changed = snapped != _playbackRate;
    _playbackRate = snapped;
    if (changed) notifyListeners();
    await _engine.setPlaybackRate(snapped);
  }

  /// One step slower (`direction < 0`) or faster. No-op at the ends.
  Future<void> stepPlaybackRate(int direction) =>
      setPlaybackRate(stepPlaybackSpeed(_playbackRate, direction));

  /// New items always start at 1x. Reloads of the same item keep [playbackRate].
  Future<void> _resetPlaybackRateForNewMedia() => setPlaybackRate(1.0);

  bool _looping = false;
  bool get looping => _looping;

  Future<void> setLooping(bool enabled) async {
    final changed = enabled != _looping;
    _looping = enabled;
    if (changed) notifyListeners();
    await _engine.setLooping(enabled);
  }

  VideoScalingMode _videoScaling = VideoScalingMode.fit;
  int _subtitleDelayMs = 0;

  VideoScalingMode get videoScaling => _videoScaling;
  int get subtitleDelayMs => _subtitleDelayMs;

  /// True when a real subtitle track (not Off) is selected.
  bool get subtitleActive {
    try {
      final id = track.subtitle.id;
      return id is String && id.isNotEmpty && id != 'no' && id != 'auto';
    } catch (_) {
      return false;
    }
  }

  Future<void> setVideoScaling(VideoScalingMode mode) async {
    final changed = mode != _videoScaling;
    _videoScaling = mode;
    if (changed) notifyListeners();
    await _engine.setVideoScaling(videoScalingId(mode));
  }

  Future<void> cycleVideoScaling() =>
      setVideoScaling(nextVideoScalingMode(_videoScaling));

  Future<void> _resetVideoScalingForNewMedia() =>
      setVideoScaling(VideoScalingMode.fit);

  Future<void> _applyItemSettings() async {
    await _engine.setVideoScaling(videoScalingId(_videoScaling));
    await _engine.setSubtitleDelayMs(_subtitleDelayMs);
    await _engine.setLooping(_looping);
  }

  Future<void> setSubtitleDelayMs(int delayMs) async {
    final clamped = clampSubtitleDelayMs(delayMs);
    final changed = clamped != _subtitleDelayMs;
    _subtitleDelayMs = clamped;
    if (changed) notifyListeners();
    await _engine.setSubtitleDelayMs(clamped);
  }

  Future<void> adjustSubtitleDelayMs(int deltaMs) => setSubtitleDelayMs(
      subtitle_delay.adjustSubtitleDelayMs(_subtitleDelayMs, deltaMs));

  Future<void> resetSubtitleDelay() => setSubtitleDelayMs(0);

  dynamic get tracks => _engine.tracks;
  dynamic get track => _engine.track;
  Future<void> setAudioTrack(dynamic t) async {
    await _engine.setAudioTrack(t);
    try {
      final id = t.id as String?;
      final lang = t.language as String?;
      if (id == 'auto') {
        await store?.setPreferredAudioLanguage(null);
      } else if (lang != null && lang.isNotEmpty) {
        await store?.setPreferredAudioLanguage(lang);
      }
    } catch (_) {}
  }

  Future<void> setSubtitleTrack(dynamic t) async {
    await _engine.setSubtitleTrack(t);
    try {
      final id = t.id as String?;
      final lang = t.language as String?;
      if (id == 'no') {
        await store?.setSubtitlesDisabled(true);
        await store?.setPreferredSubtitleLanguage(null);
      } else {
        await store?.setSubtitlesDisabled(false);
        if (id == 'auto') {
          await store?.setPreferredSubtitleLanguage(null);
        } else if (lang != null && lang.isNotEmpty) {
          await store?.setPreferredSubtitleLanguage(lang);
        }
      }
    } catch (_) {}
  }

  // Engine-agnostic track surface for the phone remote (`tracks` message +
  // `audio_track:`/`sub_track:` control commands).
  List<TrackInfo> get audioTrackInfos => _engine.audioTrackInfos;
  List<TrackInfo> get subtitleTrackInfos => _engine.subtitleTrackInfos;
  Future<void> selectAudioTrackById(String id) =>
      _engine.selectAudioTrackById(id);
  Future<void> selectSubtitleTrackById(String id) =>
      _engine.selectSubtitleTrackById(id);
  Future<bool> addExternalSubtitleFile(String path, String label) =>
      _engine.addExternalSubtitleFile(path, label);

  Future<void> playUrl(
    String url, {
    String? title,
    Map<String, String>? headers,
    List<String>? subtitles,
    String? contentType,
    String? declaredMediaKind,
    int? displayDurationMs,
    String? playlistBody,
    String? audioUrl,
    bool isRemote = false,
    bool localUserInitiated = false,
  }) async {
    await playPlaylist(
      [
        QueueItem(
          url: url,
          title: title ?? url,
          headers: headers,
          subtitles: subtitles,
          contentType: contentType,
          declaredMediaKind: declaredMediaKind,
          displayDurationMs: displayDurationMs,
          playlistBody: playlistBody,
          audioUrl: audioUrl,
          localUserInitiated: localUserInitiated,
        ),
      ],
      0,
      isRemote: isRemote,
    );
  }

  /// Play a single [QueueItem] as a one-item playlist (replaces the queue).
  Future<void> playItem(QueueItem item, {bool isRemote = false}) =>
      playPlaylist([item], 0, isRemote: isRemote);

  /// [startPaused] opens the first item without playing it (Watch Together loads
  /// paused and starts everyone together).
  Future<void> playPlaylist(
    List<QueueItem> items,
    int startIndex, {
    bool isRemote = false,
    bool Function()? canCommit,
    bool startPaused = false,
  }) async {
    await _waitForProxyToggle();
    if (canCommit != null && !canCommit()) return;
    if (items.isEmpty) return;
    if (items.length > maxQueueItems) {
      throw ArgumentError.value(
          items.length, 'items', 'maximum queue size is $maxQueueItems');
    }
    for (var index = 0; index < items.length; index++) {
      if (items[index].enforcePageNetworkPolicy) continue;
      debugLogNetworkRequest(
        source: 'player',
        url: items[index].url,
        headers: items[index].headers,
      );
    }
    final mode = store?.streamProxyMode ?? StreamProxyMode.off;
    final prepared = await Future.wait(
      items.map((item) => PlaybackRequestPreparer.prepare(item, mode)),
    );

    if (canCommit != null && !canCommit()) return;
    _playbackBoundary('stopped', sessionEnded: true);
    // Mask before queue/reveal so a new open never flashes the prior video.
    _opening = true;
    _waitingForLinkedItems = false;
    _hasTerminalError = false;
    _terminalError = null;
    notifyListeners();

    _queue
      ..clear()
      ..addAll(prepared);
    _queueItemIds
      ..clear()
      ..addAll(_itemIdsFor(items, const {}));
    _playbackId = const Uuid().v4();
    _queueRevision++;
    _setIndex(startIndex.clamp(0, prepared.length - 1));
    if (isRemote) {
      playRequests.value++;
    }
    notifyListeners();
    try {
      await _resetVideoScalingForNewMedia();
      await _openCurrentItem(paused: startPaused);
    } finally {
      _opening = false;
      notifyListeners();
    }
  }

  /// Append an item to the live queue (`queue_add`). If nothing is playing,
  /// starts the item directly (preserves the previous desktop behavior;
  /// Android instead buffers idle queue_adds until the next session).
  Future<void> queueAdd(QueueItem item, {bool isRemote = false}) async {
    await queueAddAll([item], isRemote: isRemote);
  }

  Future<bool> queueAddAll(
    List<QueueItem> items, {
    bool isRemote = false,
    String? ifPlaybackId,
    bool Function()? canCommit,
  }) async {
    if (items.isEmpty) return true;
    if (items.length > maxQueueBatchItems) return false;
    await _waitForProxyToggle();
    if (canCommit != null && !canCommit()) return false;
    if (ifPlaybackId != null && ifPlaybackId != _playbackId) return false;
    if (_currentIndex < 0 || _queue.isEmpty) {
      await playPlaylist(items, 0, isRemote: isRemote, canCommit: canCommit);
      return canCommit == null || canCommit();
    }
    if (_queue.length + items.length > maxQueueItems) return false;
    final targetPlaybackId = _playbackId;
    final mode = store?.streamProxyMode ?? StreamProxyMode.off;
    final prepared = await Future.wait(
      items.map((item) => PlaybackRequestPreparer.prepare(item, mode)),
    );
    if (canCommit != null && !canCommit()) return false;
    if (_playbackId != targetPlaybackId ||
        (ifPlaybackId != null && ifPlaybackId != _playbackId)) {
      return false;
    }
    if (_queue.length + prepared.length > maxQueueItems) return false;
    final nextIndex = _queue.length;
    _queue.addAll(prepared);
    _queueItemIds.addAll(_itemIdsFor(items, _queueItemIds.toSet()));
    _queueRevision++;
    queueChanges.value++;
    notifyListeners();
    if (_waitingForLinkedItems) {
      _waitingForLinkedItems = false;
      await _jumpToReady(nextIndex);
    }
    return true;
  }

  /// Queue ids for [items]: the sender's id when it gave one that isn't taken, so the sender
  /// can address the item later; otherwise a new one.
  static List<String> _itemIdsFor(List<QueueItem> items, Set<String> taken) {
    final used = {...taken};
    final ids = <String>[];
    for (final item in items) {
      final id = item.senderItemId;
      final chosen = id != null && id.length <= 128 && !used.contains(id)
          ? id
          : const Uuid().v4();
      used.add(chosen);
      ids.add(chosen);
    }
    return ids;
  }

  Future<bool> jumpToItem(String itemId, {String? ifPlaybackId}) async {
    await _waitForProxyToggle();
    if (ifPlaybackId != null && ifPlaybackId != _playbackId) return false;
    final index = _queueItemIds.indexOf(itemId);
    if (index < 0) return false;
    await _jumpToReady(index);
    return true;
  }

  Future<bool> jumpToGuarded(int index,
      {String? ifPlaybackId, bool Function()? canCommit}) async {
    await _waitForProxyToggle();
    if (canCommit != null && !canCommit()) return false;
    if (ifPlaybackId != null && ifPlaybackId != _playbackId) return false;
    if (index < 0 || index >= _queue.length) return false;
    await _jumpToReady(index);
    return true;
  }

  Future<bool> removeQueueItems(Set<String> itemIds,
      {String? ifPlaybackId}) async {
    await _waitForProxyToggle();
    if (ifPlaybackId != null && ifPlaybackId != _playbackId) return false;
    if (itemIds.isEmpty || !_queueItemIds.any(itemIds.contains)) return false;
    if (_queueItemIds.every(itemIds.contains)) {
      await stop();
      return true;
    }
    final activeId = currentItemId;
    final oldIndex = _currentIndex;
    final retained = List.generate(_queue.length, (index) => index)
        .where((index) => !itemIds.contains(_queueItemIds[index]))
        .toList(growable: false);
    final retainedQueue = retained.map((index) => _queue[index]).toList();
    final retainedIds = retained.map((index) => _queueItemIds[index]).toList();
    final removedCurrent = activeId != null && itemIds.contains(activeId);
    if (removedCurrent) {
      _playbackBoundary('stopped');
      _opening = true;
    }
    _queue
      ..clear()
      ..addAll(retainedQueue);
    _queueItemIds
      ..clear()
      ..addAll(retainedIds);
    _queueRevision++;
    if (!removedCurrent && activeId != null) {
      _setIndex(_queueItemIds.indexOf(activeId));
    } else {
      try {
        _setIndex(oldIndex.clamp(0, _queue.length - 1));
        await _openCurrentItem();
      } finally {
        _opening = false;
        notifyListeners();
      }
    }
    queueChanges.value++;
    notifyListeners();
    return true;
  }

  Future<bool> moveQueueItem(String itemId, String? beforeItemId,
      {String? ifPlaybackId}) async {
    await _waitForProxyToggle();
    if (ifPlaybackId != null && ifPlaybackId != _playbackId) return false;
    final fromIndex = _queueItemIds.indexOf(itemId);
    if (fromIndex < 0 || beforeItemId == itemId) return false;
    if (beforeItemId != null && !_queueItemIds.contains(beforeItemId)) {
      return false;
    }
    final activeId = currentItemId;
    final item = _queue.removeAt(fromIndex);
    final id = _queueItemIds.removeAt(fromIndex);
    final toIndex = beforeItemId == null
        ? _queueItemIds.length
        : _queueItemIds.indexOf(beforeItemId);
    _queue.insert(toIndex, item);
    _queueItemIds.insert(toIndex, id);
    _currentIndex = activeId == null ? -1 : _queueItemIds.indexOf(activeId);
    _queueRevision++;
    indexChanges.value = _currentIndex;
    queueChanges.value++;
    notifyListeners();
    return true;
  }

  Future<void> jumpTo(int index) async {
    await _waitForProxyToggle();
    await _jumpToReady(index);
  }

  Future<void> _jumpToReady(int index) async {
    if (index < 0 || index >= _queue.length) return;
    if (index == _currentIndex && !_waitingForLinkedItems) return;
    _playbackBoundary('stopped');
    _waitingForLinkedItems = false;
    _opening = true;
    try {
      _setIndex(index);
      _queueRevision++;
      await _openCurrentItem();
    } finally {
      _opening = false;
      notifyListeners();
    }
  }

  Future<void> next() async {
    if (!hasNext) return;
    await jumpTo(_currentIndex + 1);
  }

  Future<void> previous() async {
    if (!hasPrevious) return;
    await jumpTo(_currentIndex - 1);
  }

  Future<void> _openCurrentItem({bool paused = false}) async {
    _resetEarlyEndRecovery();
    _hasTerminalError = false;
    _terminalError = null;
    _stallTimer?.cancel();
    _imageTimer?.cancel();
    _imageTimer = null;
    final item = _queue[_currentIndex];
    resetImageTransform(notify: false);
    // Repeat-one never carries into a manually selected/auto-advanced item.
    await setLooping(false);
    if (item.mediaKind == MediaKind.image) {
      await _engine.stop();
      await _resetPlaybackRateForNewMedia();
      _imagePositionMs = 0;
      _imageDurationMs = (item.displayDurationMs ?? 0).clamp(0, 86400000);
      _imagePlaying = _imageDurationMs > 0;
      if (_imagePlaying) _startImageTimer();
      notifyListeners();
      return;
    }

    _imagePositionMs = 0;
    _imageDurationMs = 0;
    _imagePlaying = false;
    _startStallMonitor();
    if (paused) _stallPlaybackRequested = false;
    try {
      if (paused) {
        await _engine.openPlaylist([item], 0, play: false);
      } else {
        await _engine.open(item);
      }
    } catch (e) {
      await _handleTerminalError(e);
      return;
    }
    await _resetPlaybackRateForNewMedia();
    // Scaling and subtitle timing intentionally keep the desktop's existing
    // lifetime: scaling resets for a new playlist; delay persists until reset.
    await _applyItemSettings();
    unawaited(_applyStartPosition());
    var retries = 0;
    while (_engine.durationMs <= 0 && retries < 40 && !_hasTerminalError) {
      await Future.delayed(const Duration(milliseconds: 50));
      retries++;
    }
  }

  void panImage(double dx, double dy) {
    if (currentMediaKind != MediaKind.image || _imageScale <= 1) return;
    if (!dx.isFinite || !dy.isFinite) return;
    final nextX = (_imageOffsetX + dx).clamp(-10000.0, 10000.0).toDouble();
    final nextY = (_imageOffsetY + dy).clamp(-10000.0, 10000.0).toDouble();
    if (nextX == _imageOffsetX && nextY == _imageOffsetY) return;
    _imageOffsetX = nextX;
    _imageOffsetY = nextY;
    notifyListeners();
  }

  void setImageViewportSize(double width, double height) {
    if (width.isFinite && height.isFinite && width > 0 && height > 0) {
      _imageViewportWidth = width;
      _imageViewportHeight = height;
    }
  }

  void setImageTransformAnchor(double x, double y) {
    if (currentMediaKind != MediaKind.image || !x.isFinite || !y.isFinite) {
      return;
    }
    if (x < 0 || y < 0) {
      _imageTransformAnchorActive = false;
      return;
    }
    _imageTransformAnchorX = x.clamp(0.0, 1.0).toDouble();
    _imageTransformAnchorY = y.clamp(0.0, 1.0).toDouble();
    _imageTransformAnchorActive = true;
  }

  void zoomImage(double factor) {
    if (currentMediaKind != MediaKind.image ||
        !factor.isFinite ||
        factor <= 0) {
      return;
    }
    final oldScale = _imageScale;
    _imageScale =
        (_imageScale * factor.clamp(0.5, 2.0)).clamp(1.0, 8.0).toDouble();
    if (_imageScale == 1) {
      _imageOffsetX = 0;
      _imageOffsetY = 0;
    } else {
      final ratio = _imageScale / oldScale;
      final anchorX = _imageTransformAnchorActive
          ? (_imageTransformAnchorX - 0.5) * _imageViewportWidth
          : _imageOffsetX;
      final anchorY = _imageTransformAnchorActive
          ? (_imageTransformAnchorY - 0.5) * _imageViewportHeight
          : _imageOffsetY;
      _imageOffsetX = (anchorX + (_imageOffsetX - anchorX) * ratio)
          .clamp(-10000.0, 10000.0)
          .toDouble();
      _imageOffsetY = (anchorY + (_imageOffsetY - anchorY) * ratio)
          .clamp(-10000.0, 10000.0)
          .toDouble();
    }
    notifyListeners();
  }

  void rotateImage(double degrees) {
    if (currentMediaKind != MediaKind.image || !degrees.isFinite) return;
    final appliedDegrees = degrees.clamp(-90.0, 90.0).toDouble();
    final radians = appliedDegrees * math.pi / 180;
    final anchorX = _imageTransformAnchorActive
        ? (_imageTransformAnchorX - 0.5) * _imageViewportWidth
        : _imageOffsetX;
    final anchorY = _imageTransformAnchorActive
        ? (_imageTransformAnchorY - 0.5) * _imageViewportHeight
        : _imageOffsetY;
    final relativeX = _imageOffsetX - anchorX;
    final relativeY = _imageOffsetY - anchorY;
    _imageOffsetX =
        anchorX + relativeX * math.cos(radians) - relativeY * math.sin(radians);
    _imageOffsetY =
        anchorY + relativeX * math.sin(radians) + relativeY * math.cos(radians);
    _imageRotationDegrees += appliedDegrees;
    notifyListeners();
  }

  void resetImageTransform({bool notify = true}) {
    _imageScale = 1;
    _imageOffsetX = 0;
    _imageOffsetY = 0;
    _imageRotationDegrees = 0;
    _imageTransformAnchorX = 0.5;
    _imageTransformAnchorY = 0.5;
    _imageTransformAnchorActive = false;
    if (notify) notifyListeners();
  }

  void _startImageTimer() {
    _imageTimer?.cancel();
    if (!_imagePlaying || _imageDurationMs <= 0) return;
    _imageTimer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      if (currentMediaKind != MediaKind.image || !_imagePlaying) {
        timer.cancel();
        return;
      }
      _imagePositionMs = (_imagePositionMs + 200).clamp(0, _imageDurationMs);
      notifyListeners();
      if (_imagePositionMs >= _imageDurationMs) {
        timer.cancel();
        _playbackBoundary('ended', sessionEnded: !hasNext);
        _imagePlaying = false;
        if (hasNext) {
          unawaited(next());
        } else {
          if (onLinkedQueueEnd?.call() == true) {
            _waitingForLinkedItems = true;
            notifyListeners();
            return;
          }
          unawaited(stop());
        }
      }
    });
  }

  // Early-end recovery: mpv reports end of file when a read fails or a server
  // closes the connection early (often right after a seek). Reload at that
  // position instead of ending, but never forever.
  static const _earlyEndMarginMs = 15000;
  static const _earlyEndMaxWithoutProgress = 2;
  static const _earlyEndMaxPerItem = 6;
  int _earlyEndReloadsWithoutProgress = 0;
  int _earlyEndReloads = 0;
  int _earlyEndLastPositionMs = -1;

  void _resetEarlyEndRecovery() {
    _earlyEndReloadsWithoutProgress = 0;
    _earlyEndReloads = 0;
    _earlyEndLastPositionMs = -1;
  }

  /// True when an end of file at [pos] is too far before the known length to
  /// be the real end. Live streams and unknown lengths never count.
  @visibleForTesting
  static bool isEarlyEnd(
          {required int pos, required int dur, required bool live}) =>
      !live && dur > 0 && pos < dur - _earlyEndMarginMs && pos < dur * 0.98;

  /// Handles an early end of file. Returns true when it took over (reload or
  /// failure), false when the end should be treated normally.
  bool _recoverEarlyEnd(int pos, int dur) {
    if (currentMediaKind == MediaKind.image) return false;
    if (!isEarlyEnd(pos: pos, dur: dur, live: isLive)) return false;
    if (_currentIndex < 0 || _currentIndex >= _queue.length) return false;
    final item = _queue[_currentIndex];
    if (pos > _earlyEndLastPositionMs + 5000) {
      _earlyEndReloadsWithoutProgress = 0;
    }
    final category = _engine.failureCategory ?? 'no_error_reported';
    if (_earlyEndReloadsWithoutProgress >= _earlyEndMaxWithoutProgress ||
        _earlyEndReloads >= _earlyEndMaxPerItem) {
      debugPrint('[player] stream ended early at ${pos}ms of ${dur}ms '
          '($category); giving up after $_earlyEndReloads reloads');
      unawaited(_handleTerminalError(PlaybackStallDetector.message));
      return true;
    }
    _earlyEndReloadsWithoutProgress++;
    _earlyEndReloads++;
    _earlyEndLastPositionMs = pos;
    debugPrint('[player] stream ended early at ${pos}ms of ${dur}ms '
        '($category); reloading there ($_earlyEndReloads)');
    final future = _reloadAt(item, pos);
    earlyEndReloadFutureForTest = future;
    unawaited(future);
    return true;
  }

  @visibleForTesting
  Future<void>? earlyEndReloadFutureForTest;

  /// Reopens [item] at [positionMs], keeping speed, loop and the playback id.
  Future<void> _reloadAt(QueueItem item, int positionMs) async {
    try {
      item.startPositionMs = positionMs;
      _startStallMonitor();
      await _engine.open(item);
      if (_currentIndex < 0 ||
          _currentIndex >= _queue.length ||
          !identical(_queue[_currentIndex], item)) {
        return;
      }
      await _engine.setPlaybackRate(_playbackRate);
      await _applyItemSettings();
      unawaited(_applyStartPosition());
    } catch (e) {
      await _handleTerminalError(e);
    }
  }

  void _onCompleted() {
    if (_looping && currentMediaKind != MediaKind.image) return;
    // media_kit can emit completed=true on demuxer EOF while still opening /
    // buffering a progressive HTTP URL (token CDNs that stall). Tearing down
    // immediately looks like "never waits for buffer". Only stop after real
    // playback progressed; true end-of-file is always past that threshold.
    final pos = positionMs;
    final dur = durationMs;
    final meaningfullyPlayed = pos >= 1500 || (dur > 0 && pos >= 500);
    if (!meaningfullyPlayed) {
      debugPrint(
          '[player] ignoring early completed (pos=${pos}ms dur=${dur}ms) — still buffering?');
      return;
    }
    if (_recoverEarlyEnd(pos, dur)) return;
    _playbackBoundary('ended', sessionEnded: !hasNext);
    if (inParty) {
      partyControls!.videoEnded();
      debugPrint('[player] party video finished — stopping');
      unawaited(stop());
      return;
    }
    if (hasNext) {
      unawaited(next());
      return;
    }
    if (onLinkedQueueEnd?.call() == true) {
      _waitingForLinkedItems = true;
      notifyListeners();
      return;
    }
    // Last item finished — clear the session. Leaving the queue loaded left
    // mpv sitting on the final frame ("paused at end") and the UI never left
    // the video view (main.dart only hides it when the queue empties).
    debugPrint('[player] playlist finished — stopping');
    unawaited(stop());
  }

  /// Honour the current item's `start_position_ms` (phone resume store).
  /// Consumes the value so replaying the same item starts from zero. Waits for
  /// the engine to report a duration first — mpv can't seek before that — and
  /// skips the seek when the resume point is past the end (stale store entry).
  Future<void> _applyStartPosition() async {
    final item = _currentIndex >= 0 && _currentIndex < _queue.length
        ? _queue[_currentIndex]
        : null;
    final startMs = item?.startPositionMs;
    if (item == null || startMs == null || startMs <= 0) return;
    item.startPositionMs = null; // consume

    var retries = 0;
    while (_engine.durationMs <= 0 && retries < 20 && !_hasTerminalError) {
      await Future.delayed(const Duration(milliseconds: 100));
      retries++;
    }
    if (_hasTerminalError) return;
    // Only resume if the item is still the active one and the position is sane.
    if (_currentIndex < 0 ||
        _currentIndex >= _queue.length ||
        !identical(_queue[_currentIndex], item)) {
      return;
    }
    final durMs = _engine.durationMs;
    if (durMs > 0 && startMs >= durMs) return;
    debugPrint('[player] resuming at ${startMs}ms');
    await _engine.seek(Duration(milliseconds: startMs));
  }

  void _setIndex(int i) {
    _currentIndex = i;
    indexChanges.value = i;
  }

  /// Set while this computer plays a Watch Together video.
  PartyControls? partyControls;

  /// Whether a Watch Together party is driving the player.
  bool get inParty => partyControls?.active ?? false;

  Future<void> resume() async {
    if (inParty && partyControls!.play()) return;
    await partyResume();
  }

  Future<void> pause() async {
    if (inParty && partyControls!.pause()) return;
    await partyPause();
  }

  Future<void> seek(Duration position) async {
    if (inParty && partyControls!.seek(position.inMilliseconds)) return;
    await partySeek(position);
  }

  /// Watch Together on a live stream: jump to the live point and play.
  Future<void> partyGoLive() async {
    await _engine.seekToLive();
    await partyResume();
  }

  /// Exact speed for Watch Together's drift correction, off the user speed ladder.
  Future<void> partyRate(double rate) => _engine.setPlaybackRate(rate);

  /// Play, pause and seek straight on the player, for the party's own commands.
  Future<void> partyResume() async {
    _stallPlaybackRequested = true;
    _stallDetector.reset();
    if (_waitingForLinkedItems) {
      _waitingForLinkedItems = false;
      await _openCurrentItem();
      return;
    }
    if (currentMediaKind == MediaKind.image) {
      if (_imageDurationMs > 0) {
        _imagePlaying = true;
        _startImageTimer();
        notifyListeners();
      }
      return;
    }
    await _engine.resume();
  }

  Future<void> partyPause() async {
    _stallPlaybackRequested = false;
    _stallDetector.reset();
    if (currentMediaKind == MediaKind.image) {
      _imagePlaying = false;
      _imageTimer?.cancel();
      notifyListeners();
      return;
    }
    await _engine.pause();
  }

  Future<void> partySeek(Duration position) async {
    _stallDetector.reset();
    if (currentMediaKind == MediaKind.image) return;
    await _engine.seek(position);
  }

  Future<void> setVolume(double volume) => _engine.setVolume(volume);

  /// Recreates libmpv so media_kit can construct a new video output using the
  /// selected software or hardware renderer. The renderer choice is immutable
  /// after [VideoController] creation, so changing a property on the live
  /// player is not sufficient.
  Future<void> setHardwareVideoOutput(bool enabled) async {
    if (_videoOutputChanging || hardwareVideoOutput == enabled) return;
    await _waitForProxyToggle();
    await store?.setHardwareVideoOutput(enabled);

    final oldEngine = _engine;
    if (oldEngine is! MpvEngine) {
      notifyListeners();
      return;
    }

    _videoOutputChanging = true;
    _opening = true;
    notifyListeners();

    final itemIndex = _currentIndex;
    final currentPosition = oldEngine.positionMs;
    final currentVolume = oldEngine.volume;
    final wasPlaying = state == 'playing' || state == 'buffering';

    try {
      oldEngine.removeListener(notifyListeners);
      await oldEngine.dispose();

      _hasInited = false;
      _setEngine(_currentType);

      if (itemIndex >= 0 && itemIndex < _queue.length) {
        await _engine.openPlaylist(
          [_queue[itemIndex]],
          0,
          play: wasPlaying,
        );
        await _engine.setVolume(currentVolume);
        await _engine.setPlaybackRate(_playbackRate);
        await _applyItemSettings();

        var retries = 0;
        while (_engine.durationMs <= 0 && retries < 40) {
          await Future.delayed(const Duration(milliseconds: 50));
          retries++;
        }
        if (currentPosition > 0 && _engine.durationMs > currentPosition) {
          await _engine.seek(Duration(milliseconds: currentPosition));
        }
        if (!wasPlaying) await _engine.pause();
      }
    } catch (error) {
      debugPrint('[player] video output switch failed (${error.runtimeType})');
    } finally {
      _opening = false;
      _videoOutputChanging = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    _stallPlaybackRequested = false;
    _stallTimer?.cancel();
    _stallDetector.reset();
    await _waitForProxyToggle();
    _playbackBoundary('stopped', sessionEnded: true);
    _waitingForLinkedItems = false;
    _imageTimer?.cancel();
    _imageTimer = null;
    _imagePlaying = false;
    _imagePositionMs = 0;
    _imageDurationMs = 0;
    await _engine.stop();
    _queue.clear();
    _queueItemIds.clear();
    _playbackId = null;
    _queueRevision++;
    _setIndex(-1);
    _opening = false;
    _hasTerminalError = false;
    _terminalError = null;
    queueChanges.value++;
    notifyListeners();
  }

  @visibleForTesting
  Future<void>? terminalErrorFutureForTest;

  @visibleForTesting
  Future<void>? retryThroughProxyFutureForTest;

  Future<void> _handleTerminalError(Object? rawError, {int? httpStatus}) async {
    final future = _doHandleTerminalError(rawError, httpStatus: httpStatus);
    terminalErrorFutureForTest = future;
    await future;
  }

  Future<void> _doHandleTerminalError(Object? rawError,
      {int? httpStatus}) async {
    if (_hasTerminalError) return;
    _hasTerminalError = true;
    final safeMsg = rawError == PlaybackStallDetector.message
        ? PlaybackStallDetector.message
        : formatPlaybackErrorMessage(rawError, httpStatus: httpStatus);
    _terminalError = safeMsg;
    debugPrint('[player] error: $safeMsg');

    final failure = PlaybackFailure(
      error: safeMsg,
      playbackId: _playbackId,
      currentItemId: currentItemId,
      mediaKind: currentMediaKind,
      title: currentTitle,
      positionMs: positionMs,
      durationMs: durationMs,
    );

    try {
      onTerminalError?.call(failure);
    } catch (e) {
      debugPrint('[player] onTerminalError callback threw: $e');
    }

    await stop();
  }

  void _onError(String errorMsg) {
    if (_proxyToggleInProgress) return;
    if (_currentIndex < 0 || _queue.isEmpty) return;
    if (store?.streamProxyMode == StreamProxyMode.auto) {
      final currentItem = _currentIndex >= 0 && _currentIndex < _queue.length
          ? _queue[_currentIndex]
          : null;
      if (currentItem != null) {
        final url = currentItem.url;
        final isAlreadyProxied = url.startsWith('http://127.0.0.1') ||
            url.startsWith('http://localhost');
        final isDataOrFile = url.startsWith('data:') ||
            url.startsWith('file:') ||
            (url.startsWith('/') && url.toLowerCase().endsWith('.m3u8'));
        if (!isAlreadyProxied &&
            !isDataOrFile &&
            url.toLowerCase().contains('.m3u8')) {
          // Direct HLS playback failed. Mark the host to route through local proxy on retry.
          PlaybackRequestPreparer.markHostFailed(url);
          debugPrint(
              '[player-controller] Direct HLS playback failed. Retrying via stream proxy...');

          // Re-prepare the item forcing proxy mode
          final future = _retryThroughProxy(currentItem);
          retryThroughProxyFutureForTest = future;
          unawaited(future);
          return;
        }
      }
    }
    final future = _handleTerminalError(errorMsg);
    terminalErrorFutureForTest = future;
    unawaited(future);
  }

  /// True when the current item's URL is being routed through the loopback
  /// stream proxy rather than played directly.
  bool get isCurrentItemProxied {
    if (_currentIndex < 0 || _currentIndex >= _queue.length) return false;
    final url = _queue[_currentIndex].url;
    return url.contains('127.0.0.1') && url.contains('/s/');
  }

  Future<void> _retryThroughProxy(QueueItem item) async {
    try {
      final preparedItem = await PlaybackRequestPreparer.prepare(
        item,
        StreamProxyMode.always,
      );
      if (_currentIndex < 0 || _currentIndex >= _queue.length) return;
      _queue[_currentIndex] = preparedItem;
      await _engine.open(preparedItem);
      await _engine.setPlaybackRate(_playbackRate);
      await _applyItemSettings();
    } catch (e) {
      await _handleTerminalError(e);
    }
  }

  /// Seamlessly switches the current item between direct ↔ proxied playback.
  /// Saves the current position and re-opens the stream so the transition is
  /// invisible to the user.
  Future<bool> toggleProxy() {
    if (_proxyToggleInProgress ||
        _currentIndex < 0 ||
        _currentIndex >= _queue.length) {
      return Future.value(false);
    }

    final generation = ++_proxyToggleGeneration;
    final operation = _runProxyToggle();
    _proxyToggleFuture = operation.then<void>(
      (_) {
        if (_proxyToggleGeneration == generation) _proxyToggleFuture = null;
      },
      onError: (Object error, StackTrace stack) {
        if (_proxyToggleGeneration == generation) _proxyToggleFuture = null;
      },
    );
    return operation;
  }

  Future<void> _waitForProxyToggle() async {
    final pending = _proxyToggleFuture;
    if (pending != null) await pending;
  }

  Future<bool> _runProxyToggle() async {
    _proxyToggleInProgress = true;
    notifyListeners();

    try {
      return await _toggleProxyInternal();
    } finally {
      _proxyToggleInProgress = false;
      notifyListeners();
    }
  }

  Future<bool> _toggleProxyInternal() async {
    final item = _queue[_currentIndex];
    if (item.enforcePageNetworkPolicy) {
      debugPrint(
          '[player] proxy cannot be disabled for webpage-controlled media');
      return false;
    }
    final itemIndex = _currentIndex;
    final currentPos = _engine.positionMs;
    final wasPlaying = state == 'playing' || state == 'buffering';

    QueueItem replacement;

    if (isCurrentItemProxied) {
      // ── Proxied → Direct ──
      final directUrl = item.originalUrl;
      if (directUrl == null) {
        debugPrint('[player] cannot toggle to direct: originalUrl is null');
        return false;
      }
      replacement = QueueItem(
        url: directUrl,
        title: item.title,
        progressIdentity: item.progressIdentity,
        headers: item.originalHeaders,
        subtitles: item.subtitles,
        subtitleResources: item.subtitleResources,
        startPositionMs: currentPos > 0 ? currentPos : null,
        bingeGroup: item.bingeGroup,
        season: item.season,
        episode: item.episode,
        imdbId: item.imdbId,
        tmdbId: item.tmdbId,
        backdropUrl: item.backdropUrl,
        posterUrl: item.posterUrl,
        logoUrl: item.logoUrl,
        overview: item.overview,
        year: item.year,
        rating: item.rating,
        runtime: item.runtime,
        episodeTitle: item.episodeTitle,
        contentType: item.contentType,
        declaredMediaKind: item.declaredMediaKind,
        displayDurationMs: item.displayDurationMs,
        artist: item.artist,
        album: item.album,
        artworkUrl: item.artworkUrl,
        preplay: item.preplay,
        skipPreplay: item.skipPreplay,
        skipHistory: item.skipHistory,
        // Keep demuxed LL-HLS handoff across proxy toggles.
        playlistBody: item.playlistBody,
        audioUrl: item.audioUrl,
        enforcePageNetworkPolicy: item.enforcePageNetworkPolicy,
        allowedPrivateOrigins: item.allowedPrivateOrigins,
        localUserInitiated: item.localUserInitiated,
      );
      debugPrint('[player] toggling to direct playback at ${currentPos}ms');
    } else {
      // ── Direct → Proxied ──
      final headers = item.headers ?? {};
      late final String loopbackUrl;
      try {
        loopbackUrl = await StreamProxyServer.instance.registerSession(
          item.url,
          headers,
          allowedPrivateOrigins: item.proxyAllowedPrivateOrigins,
          remoteOrigin: item.proxyRemoteOrigin,
        );
      } catch (error) {
        debugPrint(
            '[player] proxy toggle unavailable (${error.runtimeType}); keeping direct playback');
        return false;
      }
      // Proxy the video media playlist. Companion audio (if any) still hits the
      // CDN with session= auth — playlistBody stays for re-open strategy.
      String? proxiedAudio = item.audioUrl;
      if (proxiedAudio != null && proxiedAudio.isNotEmpty) {
        try {
          proxiedAudio = await StreamProxyServer.instance.registerSession(
            proxiedAudio,
            headers,
            allowedPrivateOrigins: item.proxyAllowedPrivateOrigins,
            remoteOrigin: item.proxyRemoteOrigin,
          );
        } catch (_) {
          // Keep direct audio URL; session= often works without proxy.
        }
      }
      replacement = QueueItem(
        url: loopbackUrl,
        title: item.title,
        progressIdentity: item.progressIdentity,
        headers: null,
        subtitles: item.subtitles,
        subtitleResources: item.subtitleResources,
        startPositionMs: currentPos > 0 ? currentPos : null,
        originalUrl: item.url,
        originalHeaders: headers,
        bingeGroup: item.bingeGroup,
        season: item.season,
        episode: item.episode,
        imdbId: item.imdbId,
        tmdbId: item.tmdbId,
        backdropUrl: item.backdropUrl,
        posterUrl: item.posterUrl,
        logoUrl: item.logoUrl,
        overview: item.overview,
        year: item.year,
        rating: item.rating,
        runtime: item.runtime,
        episodeTitle: item.episodeTitle,
        contentType: item.contentType,
        declaredMediaKind: item.declaredMediaKind,
        displayDurationMs: item.displayDurationMs,
        artist: item.artist,
        album: item.album,
        artworkUrl: item.artworkUrl,
        preplay: item.preplay,
        skipPreplay: item.skipPreplay,
        skipHistory: item.skipHistory,
        playlistBody: item.playlistBody,
        audioUrl: proxiedAudio,
        enforcePageNetworkPolicy: item.enforcePageNetworkPolicy,
        allowedPrivateOrigins: item.allowedPrivateOrigins,
        localUserInitiated: item.localUserInitiated,
      );
      debugPrint('[player] toggling to proxied playback at ${currentPos}ms');
    }

    _queue[_currentIndex] = replacement;
    notifyListeners();

    try {
      await _engine.openPlaylist(
        [replacement],
        0,
        play: wasPlaying,
      );
      await _engine.setPlaybackRate(_playbackRate);
      await _applyItemSettings();
    } catch (error) {
      if (_currentIndex == itemIndex &&
          identical(_queue[itemIndex], replacement)) {
        _queue[itemIndex] = item;
        notifyListeners();
        try {
          await _engine.openPlaylist(
            [item],
            0,
            play: wasPlaying,
          );
          await _engine.setPlaybackRate(_playbackRate);
          await _applyItemSettings();
          if (currentPos > 0) {
            await _engine.seek(Duration(milliseconds: currentPos));
          }
        } catch (restoreError) {
          debugPrint(
              '[player] proxy toggle rollback failed (${restoreError.runtimeType})');
        }
      }
      debugPrint(
          '[player] proxy toggle failed (${error.runtimeType}); restored previous route where possible');
      return false;
    }
    unawaited(_applyStartPosition());

    // Wait for the engine to initialise before completing the route switch.
    var retries = 0;
    while (_engine.durationMs <= 0 && retries < 40) {
      await Future.delayed(const Duration(milliseconds: 50));
      retries++;
    }

    return true;
  }

  @override
  Future<void> dispose() async {
    _stallTimer?.cancel();
    _stallClock.stop();
    _playbackBoundary('stopped', sessionEnded: true);
    await playbackBoundaries.close();
    indexChanges.dispose();
    queueChanges.dispose();
    playRequests.dispose();
    _imageTimer?.cancel();
    await _engine.dispose();
    super.dispose();
  }
}
