import 'dart:async';
import 'dart:io';

import 'package:cronet_http/cronet_http.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// A response whose body is still streaming. Status codes are never thrown as errors.
class NetResponse {
  NetResponse(this.status, this.contentRange, this.contentLength, this.body);

  final int status;
  final String? contentRange;
  final int contentLength;
  final Stream<List<int>> body;
}

/// Transport used for audio downloads.
///
/// On Android this is Cronet (Chrome's network stack): HTTP/2 and QUIC (HTTP/3), fast connection
/// setup, multiplexed requests, and connections that survive a Wi-Fi <-> mobile data switch.
/// If Cronet is unavailable or broken (no Play Services, ...), it silently falls back to dart:io.
class Net {
  static http.Client? _cronet;
  static http.Client? _io;
  static bool _cronetOff = false;
  static var _cronetOk = 0;
  static var _cronetFails = 0;

  static http.Client _ioClient() => _io ??= IOClient(
        HttpClient()
          ..connectionTimeout = const Duration(seconds: 10)
          ..idleTimeout = const Duration(seconds: 30)
          ..autoUncompress = false,
      );

  static http.Client? _cronetClient() {
    if (_cronetOff || !Platform.isAndroid) return null;
    final c = _cronet;
    if (c != null) return c;
    try {
      final engine = CronetEngine.build(
        cacheMode: CacheMode.disabled, // media is cached by our own disk cache
        enableHttp2: true,
        enableQuic: true,
        enableBrotli: false,
      );
      debugPrint('[Mashify] net: Cronet ready (HTTP/2 + QUIC enabled)');
      return _cronet = CronetClient.fromCronetEngine(engine, closeEngine: true);
    } catch (e) {
      _cronetOff = true;
      debugPrint('[Mashify] net: Cronet unavailable, using dart:io (${e.toString().split('\n').first})');
      return null;
    }
  }

  static Future<NetResponse> _send(
    http.Client c,
    String url,
    Map<String, String> headers,
    String? range,
    Duration timeout, {
    required bool cronet,
  }) async {
    final req = http.Request('GET', Uri.parse(url))..followRedirects = true;
    req.headers.addAll(headers);
    if (!cronet) req.headers['accept-encoding'] = 'identity';
    if (range != null) req.headers['range'] = range;
    final res = await c.send(req).timeout(timeout);
    return NetResponse(res.statusCode, res.headers['content-range'], res.contentLength ?? -1, res.stream);
  }

  /// GET [url] with [headers] and an optional Range header value such as `bytes=0-1023`.
  static Future<NetResponse> get(
    String url,
    Map<String, String> headers, {
    String? range,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final c = _cronetClient();
    if (c == null) return _send(_ioClient(), url, headers, range, timeout, cronet: false);
    try {
      final r = await _send(c, url, headers, range, timeout, cronet: true);
      _cronetOk++;
      return r;
    } catch (e) {
      // Retry once on dart:io. If that works too, the problem was Cronet, not the network.
      final r = await _send(_ioClient(), url, headers, range, timeout, cronet: false);
      _cronetFails++;
      debugPrint('[Mashify] net: Cronet request failed, dart:io worked (${e.toString().split('\n').first})');
      if (_cronetOk == 0 && _cronetFails >= 2) {
        _cronetOff = true;
        debugPrint('[Mashify] net: Cronet disabled for this session');
      }
      return r;
    }
  }
}
