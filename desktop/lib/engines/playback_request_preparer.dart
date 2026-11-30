import 'dart:io';

import '../pairing_store.dart';
import '../player_engine.dart';
import '../stream_proxy_server.dart';

class PlaybackRequestPreparer {
  /// Hostnames that failed direct playback and require proxying in Auto mode.
  static final Set<String> _autoProxyHosts = {};

  static void markHostFailed(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host.isNotEmpty) {
      _autoProxyHosts.add(uri.host);
      stdout.writeln(
          '[request-preparer] Host ${uri.host} marked as requiring proxying in Auto mode');
    }
  }

  static void clearFailedHosts() {
    _autoProxyHosts.clear();
  }

  /// Prepares a queue item for playback, registering a proxy session if required.
  ///
  /// Modes:
  /// - **off**: Always direct, no proxy.
  /// - **always**: ALL requests go through the proxy (HLS, MP4, anything).
  /// - **auto**: Proxy only hosts that previously failed direct playback.
  static Future<QueueItem> prepare(QueueItem item, StreamProxyMode mode) async {
    final url = item.url;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      return item;
    }

    final isDash = _isDash(item);
    if (isDash) {
      final proxy = StreamProxyServer.instance;
      final headers = item.headers ?? const <String, String>{};
      final String manifestUrl;
      final path = uri.path.toLowerCase();
      if (proxy.ownsUrl(url) && path.startsWith('/s/')) {
        manifestUrl = url;
      } else {
        manifestUrl = await proxy.registerSession(
          url,
          headers,
          contentType: item.contentType,
          allowedPrivateOrigins: item.proxyAllowedPrivateOrigins,
          remoteOrigin: item.proxyRemoteOrigin,
        );
      }
      final edlUrl = proxy.mpvDashUrl(manifestUrl);
      stdout.writeln(
          '[request-preparer] Routing DASH through mpv-compatible proxy EDL');
      final subtitles = await _preparePageSubtitles(item, headers);
      return _proxiedCopy(item, edlUrl, url, headers, subtitles: subtitles);
    }

    if (mode == StreamProxyMode.off && !item.enforcePageNetworkPolicy) {
      return item;
    }

    // Skip only URLs already registered by this proxy. An untrusted page-supplied
    // loopback URL must still reach Rust policy validation and fail closed.
    if (proxyLocalHost(uri.host) && StreamProxyServer.instance.ownsUrl(url)) {
      return item;
    }

    final shouldProxy = item.enforcePageNetworkPolicy ||
        mode == StreamProxyMode.always ||
        (mode == StreamProxyMode.auto && _autoProxyHosts.contains(uri.host));

    if (shouldProxy) {
      final headers = item.headers ?? {};
      final loopbackUrl = await StreamProxyServer.instance.registerSession(
        url,
        headers,
        contentType: item.contentType,
        allowedPrivateOrigins: item.proxyAllowedPrivateOrigins,
        remoteOrigin: item.proxyRemoteOrigin,
      );
      final subtitles = await _preparePageSubtitles(item, headers);

      if (!item.enforcePageNetworkPolicy) {
        stdout.writeln(
            '[request-preparer] Routing stream through proxy: ${uri.host} -> loopback');
      }

      // Return a new QueueItem with the loopback URL and empty headers
      // so the media player doesn't forward browser headers to localhost.
      return _proxiedCopy(
        item,
        loopbackUrl,
        url,
        headers,
        subtitles: subtitles,
      );
    }

    return item;
  }

  static bool _isDash(QueueItem item) {
    final type = item.contentType?.toLowerCase() ?? '';
    final uri = Uri.tryParse(item.url);
    final path = uri?.path.toLowerCase() ?? item.url.toLowerCase();
    return type.contains('dash') ||
        path.endsWith('.mpd') ||
        path.contains('/manifest/dash') ||
        path.endsWith('/manifest.edl');
  }

  static bool proxyLocalHost(String host) =>
      host == '127.0.0.1' || host == 'localhost';

  static QueueItem _proxiedCopy(QueueItem item, String proxyUrl,
          String originalUrl, Map<String, String> originalHeaders,
          {List<String>? subtitles}) =>
      QueueItem(
        url: proxyUrl,
        title: item.title,
        progressIdentity: item.progressIdentity,
        headers: null,
        subtitles: subtitles ?? item.subtitles,
        subtitleResources: null,
        startPositionMs: item.startPositionMs,
        originalUrl: item.originalUrl ?? originalUrl,
        originalHeaders: item.originalHeaders ?? originalHeaders,
        contentType: item.contentType,
        declaredMediaKind: item.declaredMediaKind,
        displayDurationMs: item.displayDurationMs,
        artist: item.artist,
        album: item.album,
        artworkUrl: item.artworkUrl,
        playlistBody: item.playlistBody,
        audioUrl: item.audioUrl,
        preplay: item.preplay,
        skipPreplay: item.skipPreplay,
        skipHistory: item.skipHistory,
        enforcePageNetworkPolicy: item.enforcePageNetworkPolicy,
        allowedPrivateOrigins: item.allowedPrivateOrigins,
        localUserInitiated: item.localUserInitiated,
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
      );

  static Future<List<String>?> _preparePageSubtitles(
    QueueItem item,
    Map<String, String> headers,
  ) async {
    final subtitles = item.subtitles ?? const <String>[];
    final resources = item.subtitleResources ?? const <SubtitleRequest>[];
    if (!item.enforcePageNetworkPolicy) {
      return [...subtitles, ...resources.map((resource) => resource.url)];
    }
    final proxy = StreamProxyServer.instance;
    final result = <String>[];
    for (final subtitle in subtitles.take(16)) {
      result.add(await proxy.registerSession(
        subtitle,
        _sameOrigin(item.url, subtitle) ? headers : const <String, String>{},
        allowedPrivateOrigins: item.allowedPrivateOrigins,
      ));
    }
    for (final resource in resources.take(16 - result.length)) {
      result.add(await proxy.registerSession(
        resource.url,
        resource.headers,
        allowedPrivateOrigins: item.allowedPrivateOrigins,
      ));
    }
    return result;
  }

  static bool _sameOrigin(String first, String second) {
    final a = Uri.tryParse(first);
    final b = Uri.tryParse(second);
    if (a == null || b == null || !a.hasAuthority || !b.hasAuthority) {
      return false;
    }
    int port(Uri value) =>
        value.hasPort ? value.port : (value.scheme == 'https' ? 443 : 80);
    return a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
        a.host.toLowerCase() == b.host.toLowerCase() &&
        port(a) == port(b);
  }
}
