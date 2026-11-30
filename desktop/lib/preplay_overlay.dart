import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'player_engine.dart';
import 'ui/pb_theme.dart';

/// Pre-play screen shown over the (muted) video when a cast with visual
/// metadata arrives. Same design as the Android TV and Apple TV screens.
///
/// The title is the whole interface: the sender's logo, or the title as text.
/// While the video opens it pulses. Once [ready] it fills from left to right
/// over [countdownSeconds], and playback starts when it is full. Enter, Space
/// or a click starts at once. With a saved place the video resumes there, and
/// Down starts from 0:00 instead, with a one-line hint saying so.
///
/// The video is not held back: it keeps loading and playing muted underneath,
/// and [onStart] only lifts this screen and restores the volume.
class PrePlayOverlay extends StatefulWidget {
  const PrePlayOverlay({
    super.key,
    required this.item,
    required this.ready,
    required this.onStart,
    this.onStartOver,
    this.countdownSeconds = 5,
  });

  final QueueItem item;

  /// True once the video is open and playing underneath.
  final bool ready;

  /// Lifts the screen and keeps playing where the video already is (the saved
  /// place, when there is one).
  final VoidCallback onStart;

  /// Starts from the beginning. Down does this only when set and the item has
  /// a saved place.
  final VoidCallback? onStartOver;
  final int countdownSeconds;

  @override
  State<PrePlayOverlay> createState() => _PrePlayOverlayState();
}

class _PrePlayOverlayState extends State<PrePlayOverlay>
    with SingleTickerProviderStateMixin {
  /// If the video never reports ready, hand over anyway so the player's own
  /// loading and error screens show.
  static const _maxConnectWait = Duration(seconds: 20);

  /// How long a title logo may take before the title shows as text instead.
  static const _maxLogoWait = Duration(seconds: 3);
  static const _unfilledOpacity = 0.38;

  late final Ticker _ticker;
  final _focus = FocusNode();
  Duration _elapsed = Duration.zero;
  Duration? _readyAt;
  bool _started = false;
  bool _logoFailed = false;
  bool _logoLoaded = false;
  Timer? _connectTimer;
  Timer? _logoTimer;

  /// Saved place, read once: the player clears it from the item after seeking.
  int? _resumeMs;

  bool get _hasLogo => widget.item.logoUrl != null && !_logoFailed;

  @override
  void initState() {
    super.initState();
    final saved = widget.item.startPositionMs;
    _resumeMs = saved != null && saved > 0 ? saved : null;
    _ticker = createTicker(_onTick)..start();
    if (widget.ready) {
      _markReady();
    } else {
      _connectTimer = Timer(_maxConnectWait, _markReady);
    }
    if (widget.item.logoUrl != null) {
      _logoTimer = Timer(_maxLogoWait, () {
        if (mounted && !_logoLoaded) setState(() => _logoFailed = true);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(PrePlayOverlay old) {
    super.didUpdateWidget(old);
    if (widget.ready && !old.ready) _markReady();
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    setState(() => _elapsed = elapsed);
    final readyAt = _readyAt;
    if (readyAt != null &&
        elapsed - readyAt >= Duration(seconds: widget.countdownSeconds)) {
      _start();
    }
  }

  void _markReady() {
    if (_readyAt != null || _started) return;
    _connectTimer?.cancel();
    _readyAt = _elapsed;
  }

  /// Select does nothing until the video is ready, then starts at once.
  void _start() {
    if (_started || _readyAt == null) return;
    _started = true;
    _ticker.stop();
    widget.onStart();
  }

  void _startOver() {
    if (_started || _readyAt == null) return;
    if (_resumeMs == null || widget.onStartOver == null) return;
    _started = true;
    _ticker.stop();
    widget.onStartOver!();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _focus.dispose();
    _connectTimer?.cancel();
    _logoTimer?.cancel();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _start();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && _resumeMs != null) {
      _startOver();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static String _clock(int ms) {
    final total = ms ~/ 1000;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  double get _fill {
    final readyAt = _readyAt;
    if (readyAt == null) return 0;
    final total = widget.countdownSeconds * 1000;
    return ((_elapsed - readyAt).inMilliseconds / total).clamp(0.0, 1.0);
  }

  /// While connecting the title pulses between dim and bright.
  double get _pulse {
    const periodMs = 2200;
    final phase = (_elapsed.inMilliseconds % periodMs) / periodMs;
    final wave = 0.5 - 0.5 * math.cos(phase * 2 * math.pi);
    return 0.3 + (0.95 - 0.3) * wave;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final backdrop = item.backdropUrl;
    final connecting = _readyAt == null;
    final dim = connecting ? _pulse : _unfilledOpacity;
    final hasEpisode = item.season != null && item.episode != null;
    final resume = _resumeMs;

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _start,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            if (backdrop != null)
              Image.network(
                backdrop,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                frameBuilder: (_, child, frame, sync) => AnimatedOpacity(
                  opacity: sync || frame != null ? 1 : 0,
                  duration: const Duration(milliseconds: 400),
                  child: child,
                ),
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            // Only a black fade along the bottom, for the title, and a light
            // one at the top sit on the artwork, so the picture stays visible.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.22, 0.44, 0.74, 1.0],
                  colors: [
                    Color(0x66000000),
                    Color(0x00000000),
                    Color(0x00000000),
                    Color(0x9E000000),
                    Color(0xE6000000),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 56,
              right: 56,
              bottom: 84,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasEpisode)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Season ${item.season} · Episode ${item.episode}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: PbColors.playerText,
                            ),
                          ),
                        ),
                      _title(item, dim),
                      if (hasEpisode && item.episodeTitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            item.episodeTitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFE4E2EE),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (resume != null && !connecting)
              Positioned(
                left: 56,
                bottom: 52,
                child: Text(
                  'Resuming at ${_clock(resume)}. Press Down to start over',
                  style: const TextStyle(
                    fontSize: 15,
                    color: PbColors.playerText,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The title as the logo the sender passed, or as text. The text takes over
  /// when there is no logo, when it fails to load, or when it is still loading
  /// after [_maxLogoWait]. While it loads the slot stays empty, so the title
  /// does not show as text and then swap for the logo.
  Widget _title(QueueItem item, double dim) {
    final Widget content;
    var hideBright = false;
    var dimOpacity = dim;
    if (_hasLogo) {
      content = SizedBox(
        height: 80,
        child: Image.network(
          item.logoUrl!,
          height: 80,
          fit: BoxFit.contain,
          alignment: Alignment.centerLeft,
          frameBuilder: (_, child, frame, sync) {
            if (frame != null || sync) _logoLoaded = true;
            return child;
          },
          errorBuilder: (_, __, ___) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() => _logoFailed = true);
            });
            return const SizedBox(width: 1, height: 80);
          },
        ),
      );
      if (!_logoLoaded) {
        hideBright = true;
        dimOpacity = 0;
      }
    } else {
      content = Text(
        item.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 48,
          fontWeight: FontWeight.w500,
          color: Color(0xFFFFFFFF),
          height: 1.15,
        ),
      );
    }
    final fill = _fill;
    return Stack(
      children: [
        Opacity(opacity: dimOpacity, child: content),
        if (!hideBright)
          ClipRect(
            clipper: _FillClipper(fill),
            child: content,
          ),
      ],
    );
  }
}

/// Clips to the left `fill` of the child's width.
class _FillClipper extends CustomClipper<Rect> {
  _FillClipper(this.fill);
  final double fill;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fill, size.height);

  @override
  bool shouldReclip(_FillClipper old) => old.fill != fill;
}
