import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'abr.dart';
import 'audio_cache.dart';
import 'data_usage.dart';
import 'net_client.dart';

/// YouTube/Spotify-style "chunked streaming": instead of fetching the whole song at once, it
/// fetches small pieces (range requests). While one piece is being read, the next one is
/// already requested (pipelined), so playback keeps going even if YouTube throttles or the network stalls.
class ChunkedHttpSource extends StreamAudioSource {
  ChunkedHttpSource({
    required this.url,
    required this.headers,
    required this.mime,
    super.tag,
    this.onForbidden,
    this.refresh,
    this.chunkSize = 1 << 20, // 1 MiB
    this.cacheId,
    this.head,
  });

  String url;
  Map<String, String> headers;
  final String mime;
  final int chunkSize;

  /// When set, a song streamed from start to end is also saved to the disk cache under this id.
  final String? cacheId;

  /// First bytes of the song, prepared in advance: playback starts without waiting for the first download.
  final Uint8List? head;

  /// Called when a chunk request finally fails with 403 (this song's link won't work with chunked streaming).
  final VoidCallback? onForbidden;

  /// Provides a fresh link (same quality) after an expiry/403, so playback
  /// continues without stopping, like YouTube/Spotify.
  final Future<({String url, Map<String, String> headers})?> Function()? refresh;
  Future<void>? _refreshing;
  var _refreshes = 0;

  Future<void> _doRefresh() {
    final f = _refreshing;
    if (f != null) return f;
    if (refresh == null || _refreshes >= 3) return Future.value();
    _refreshes++;
    return _refreshing = (() async {
      try {
        final n = await refresh!();
        if (n != null) {
          url = n.url;
          headers = n.headers;
          debugPrint('[Mashify] chunked: link refreshed ($_refreshes)');
        }
      } catch (e) {
        debugPrint('[Mashify] chunked: refresh failed: ${e.toString().split('\n').first}');
      } finally {
        _refreshing = null;
      }
    })();
  }

  int? _len;

  /// Total file size: from `clen=` in the URL, otherwise from a small probe request.
  Future<int> _length() async {
    final cached = _len;
    if (cached != null) return cached;
    final m = RegExp(r'[?&]clen=(\d+)').firstMatch(url);
    if (m != null) return _len = int.parse(m.group(1)!);
    final res = await Net.get(url, headers, range: 'bytes=0-1');
    final cr = res.contentRange; // bytes 0-1/12345
    final cl = res.contentLength;
    await res.body.drain<void>();
    final total = cr != null ? int.tryParse(cr.split('/').last) : (cl > 0 ? cl : null);
    if (total == null || total <= 0) throw const HttpException('content length unknown');
    return _len = total;
  }

  /// Fetches bytes [from]..[toIncl] (both inclusive). Retries up to 4 times on failure.
  Future<Uint8List> _fetch(int from, int toIncl) async {
    Object? err;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final sw = Stopwatch()..start();
        // first 2 tries use the Range header, then YouTube's own `range=` query param
        final useQuery = attempt >= 2;
        final uri = Uri.parse(useQuery ? '$url&range=$from-$toIncl' : url);
        final res = await Net.get(
          uri.toString(),
          headers,
          range: useQuery ? null : 'bytes=$from-$toIncl',
        );
        if (res.status != 200 && res.status != 206) {
          await res.body.drain<void>();
          throw HttpException('HTTP ${res.status}');
        }
        final b = BytesBuilder(copy: false);
        await for (final c in res.body.timeout(const Duration(seconds: 20))) {
          b.add(c);
        }
        var data = b.takeBytes();
        DataUsage.I.add(data.length);
        // if the server ignores Range (200 + whole file), slice it ourselves
        if (res.status == 200 && (from > 0 || data.length > toIncl - from + 1)) {
          final end = math.min(toIncl + 1, data.length);
          if (from >= end) throw const HttpException('range out of file');
          data = Uint8List.sublistView(data, from, end);
        }
        if (data.isEmpty) throw const HttpException('empty chunk');
        // speed sample for adaptive bitrate (only large chunks: small ones are dominated by latency)
        if (data.length >= 512 * 1024) NetSpeed.add(data.length, sw.elapsedMilliseconds);
        return data;
      } catch (e) {
        err = e;
        debugPrint('[Mashify] chunk $from-$toIncl try ${attempt + 1} failed: ${e.toString().split('\n').first}');
        if (e.toString().contains('HTTP 403') || e.toString().contains('HTTP 410')) await _doRefresh();
        await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
      }
    }
    if (err.toString().contains('HTTP 403')) onForbidden?.call();
    throw err ?? const HttpException('chunk failed');
  }

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final total = await _length();
    final from = (start ?? 0).clamp(0, total).toInt();
    final to = (end ?? total).clamp(from, total).toInt();
    return StreamAudioResponse(
      sourceLength: total,
      contentLength: to - from,
      offset: from,
      stream: _stream(from, to, total),
      contentType: mime,
    );
  }

  Stream<List<int>> _stream(int from, int to, int total) async* {
    // A request for the whole file is saved to the disk cache while it streams
    final writer = (from == 0 && to >= total && cacheId != null)
        ? await AudioCache.begin(cacheId!, mime, to - from)
        : null;
    var complete = false;
    try {
      // First piece 256 KiB (~15 s of audio) so playback starts sooner, the rest 1 MiB
      Future<Uint8List> kick(int p) =>
          _fetch(p, math.min(p + (p == from ? 256 * 1024 : chunkSize), to) - 1);
      var pos = from;
      final h = head;
      Future<Uint8List>? next;
      if (pos < to) {
        // prepared first bytes: no download needed for the first piece
        next = (from == 0 && h != null && h.isNotEmpty)
            ? Future<Uint8List>.value(h.length > to ? Uint8List.sublistView(h, 0, to) : h)
            : kick(pos);
      }
      next?.then<void>((_) {}, onError: (_) {}); // so a cancelled request on seek doesn't raise an unhandled error
      while (pos < to) {
        final data = await next!;
        final got = pos + data.length;
        // the next chunk is requested ahead of time, so it downloads while the song plays
        next = got < to ? kick(got) : null;
        next?.then<void>((_) {}, onError: (_) {});
        writer?.add(data);
        yield data;
        pos = got;
      }
      complete = true;
    } finally {
      await writer?.finish(complete: complete);
    }
  }
}
