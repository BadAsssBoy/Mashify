import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class UpdateInfo {
  const UpdateInfo({required this.version, required this.notes, required this.url, required this.size});

  final String version; // e.g. 1.3.1
  final String notes;
  final String url; // APK download link
  final int size; // bytes
}

/// Finds a new version on GitHub Releases and downloads/installs it inside the app.
class UpdateService {
  static const repo = 'BadAsssBoy/Mashify';
  static const _ch = MethodChannel('sur/newpipe');

  static Future<String>? _version;
  static Future<String> currentVersion() => _version ??= () async {
        try {
          return (await _ch.invokeMethod<String>('appVersion')) ?? '0.0.0';
        } catch (_) {
          return '0.0.0';
        }
      }();

  static List<int> _parts(String v) {
    final m = RegExp(r'(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(v);
    if (m == null) return const [0, 0, 0];
    return [for (var i = 1; i <= 3; i++) int.tryParse(m.group(i) ?? '0') ?? 0];
  }

  static bool isNewer(String candidate, String current) {
    final a = _parts(candidate);
    final b = _parts(current);
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }

  /// The new version's info, or null if there is none. Throws on a network/GitHub problem.
  static Future<UpdateInfo?> check() async {
    if (!Platform.isAndroid) return null;
    final cur = await currentVersion();
    try {
      return await _viaApi(cur);
    } catch (e) {
      // If the GitHub API is rate-limited (shared IP) or blocked, try without the API
      debugPrint('[Mashify] update: API failed (${e.toString().split('\n').first}), trying redirect');
      try {
        return await _viaRedirect(cur);
      } catch (e2) {
        debugPrint('[Mashify] update: redirect failed too: ${e2.toString().split('\n').first}');
        rethrow;
      }
    }
  }

  /// Without the API: github.com/<repo>/releases/latest redirects to the latest tag, with no rate limit.
  static Future<UpdateInfo?> _viaRedirect(String cur) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client
          .getUrl(Uri.https('github.com', '/$repo/releases/latest'))
          .timeout(const Duration(seconds: 10));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'Mashify-updater');
      final res = await req.close().timeout(const Duration(seconds: 12));
      final loc = res.headers.value(HttpHeaders.locationHeader);
      await res.drain<void>();
      if (loc == null || !loc.contains('/tag/')) return null; // no release exists
      final tag = Uri.decodeComponent(loc.split('/tag/').last.split('?').first);
      if (!isNewer(tag, cur)) return null;
      final ver = tag.replaceFirst(RegExp(r'^[vV]'), '');
      var notes = '';
      try {
        final r2 = await client
            .getUrl(Uri.https('raw.githubusercontent.com', '/$repo/main/notes.md'))
            .timeout(const Duration(seconds: 8));
        final res2 = await r2.close().timeout(const Duration(seconds: 8));
        if (res2.statusCode == 200) {
          notes = (await res2.transform(utf8.decoder).join()).trim();
        } else {
          await res2.drain<void>();
        }
      } catch (_) {}
      return UpdateInfo(
        version: ver,
        notes: notes,
        url: 'https://github.com/$repo/releases/download/$tag/Mashify-$ver.apk',
        size: 0,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<UpdateInfo?> _viaApi(String cur) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client
          .getUrl(Uri.https('api.github.com', '/repos/$repo/releases/latest'))
          .timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'Mashify-updater');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode == 404) {
        await res.drain<void>();
        return null; // no release exists
      }
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw HttpException('GitHub ${res.statusCode}');
      }
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 12));
      final j = jsonDecode(body) as Map<String, dynamic>;
      final tag = (j['tag_name'] as String?) ?? '';
      if (!isNewer(tag, cur)) return null;
      final assets = (j['assets'] as List?) ?? const [];
      for (final a in assets) {
        final m = a as Map<String, dynamic>;
        final name = (m['name'] as String?) ?? '';
        if (name.toLowerCase().endsWith('.apk')) {
          return UpdateInfo(
            version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
            notes: ((j['body'] as String?) ?? '').trim(),
            url: m['browser_download_url'] as String,
            size: (m['size'] as num?)?.toInt() ?? 0,
          );
        }
      }
      return null; // there is a release but no APK
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> canInstall() async {
    try {
      return (await _ch.invokeMethod<bool>('canInstall')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openInstallSettings() => _ch.invokeMethod('openInstallSettings');

  /// Downloads the APK and returns its path. [onProgress] is 0..1
  static Future<String> download(UpdateInfo u, void Function(double) onProgress) async {
    final dir = await _ch.invokeMethod<String>('cacheDir');
    final file = File('$dir/Mashify-update.apk');
    if (await file.exists()) await file.delete();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(u.url));
      req.headers.set(HttpHeaders.userAgentHeader, 'Mashify-updater');
      final res = await req.close();
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw HttpException('Download failed (${res.statusCode})');
      }
      final total = u.size > 0 ? u.size : res.contentLength;
      final sink = file.openWrite();
      var got = 0;
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress((got / total).clamp(0.0, 1.0));
        }
      } finally {
        await sink.close();
      }
      if (u.size > 0 && await file.length() != u.size) {
        throw const HttpException('Download incomplete');
      }
      return file.path;
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> install(String path) => _ch.invokeMethod('installApk', {'path': path});
}
