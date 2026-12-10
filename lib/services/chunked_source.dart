import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// YouTube/Spotify er moto "chunked streaming": gaan ta ekbare na niye chhoto chhoto
/// tukro (range request) kore ane. Ekta tukro ana cholar shomoy porer tukro-ta age theke
/// request kora thake (pipeline), tai throttle ba network er ekta atke gele-o gaan thame na.
class ChunkedHttpSource extends StreamAudioSource {
  ChunkedHttpSource({
    required this.url,
    required this.headers,
    required this.mime,
    super.tag,
    this.onForbidden,
    this.refresh,
    this.chunkSize = 1 << 20, // 1 MiB
  });

  String url;
  Map<String, String> headers;
  final String mime;
  final int chunkSize;

  /// Chunk request 403 diye shesh porjonto fail korle (ei gaan er link chunked e cholbe na) dake.
  final VoidCallback? onForbidden;

  /// Link expire/403 hole notun link (same quality) ene dey — YouTube/Spotify er moto
  /// gaan na thamiye chalu rakhar jonno.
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

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 30)
    ..autoUncompress = false;

  int? _len;

  /// Total file size: URL er `clen=` theke, na thakle ekta chhoto request kore.
  Future<int> _length() async {
    final cached = _len;
    if (cached != null) return cached;
    final m = RegExp(r'[?&]clen=(\d+)').firstMatch(url);
    if (m != null) return _len = int.parse(m.group(1)!);
    final req = await _http.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 15));
    headers.forEach(req.headers.set);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final res = await req.close().timeout(const Duration(seconds: 15));
    final cr = res.headers.value(HttpHeaders.contentRangeHeader); // bytes 0-1/12345
    final cl = res.contentLength;
    await res.drain<void>();
    final total = cr != null ? int.tryParse(cr.split('/').last) : (cl > 0 ? cl : null);
    if (total == null || total <= 0) throw const HttpException('content length unknown');
    return _len = total;
  }

  /// [from]..[toIncl] (dutoi included) bytes ane. Fail korle 4 bar chesta kore.
  Future<Uint8List> _fetch(int from, int toIncl) async {
    Object? err;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        // prothom 2 bar Range header, tarpor YouTube er nijer `range=` query param
        final useQuery = attempt >= 2;
        final uri = Uri.parse(useQuery ? '$url&range=$from-$toIncl' : url);
        final req = await _http.getUrl(uri).timeout(const Duration(seconds: 15));
        headers.forEach(req.headers.set);
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (!useQuery) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-$toIncl');
        final res = await req.close().timeout(const Duration(seconds: 15));
        if (res.statusCode != 200 && res.statusCode != 206) {
          await res.drain<void>();
          throw HttpException('HTTP ${res.statusCode}');
        }
        final b = BytesBuilder(copy: false);
        await for (final c in res.timeout(const Duration(seconds: 20))) {
          b.add(c);
        }
        var data = b.takeBytes();
        // Server Range manle na (200 + puro file) hole nijei kete nei
        if (res.statusCode == 200 && (from > 0 || data.length > toIncl - from + 1)) {
          final end = math.min(toIncl + 1, data.length);
          if (from >= end) throw const HttpException('range out of file');
          data = Uint8List.sublistView(data, from, end);
        }
        if (data.isEmpty) throw const HttpException('empty chunk');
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
      stream: _stream(from, to),
      contentType: mime,
    );
  }

  Stream<List<int>> _stream(int from, int to) async* {
    // prothom tukro chhoto (128 KiB) — gaan prai sathe sathe shuru hoy; porerguloy 1 MiB
    Future<Uint8List> kick(int p) =>
        _fetch(p, math.min(p + (p == from ? 128 * 1024 : chunkSize), to) - 1);
    var pos = from;
    Future<Uint8List>? next = pos < to ? kick(pos) : null;
    next?.then<void>((_) {}, onError: (_) {}); // seek e cancel hole unhandled error na ashe
    while (pos < to) {
      final data = await next!;
      final got = pos + data.length;
      // porer tukro age theke request — gaan chalar shomoy-i download hote thake
      next = got < to ? kick(got) : null;
      next?.then<void>((_) {}, onError: (_) {});
      yield data;
      pos = got;
    }
  }
}
