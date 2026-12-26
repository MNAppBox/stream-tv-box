import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class Update {
  const Update(this.build, this.size, this.digest);
  static const repo = 'MNAppBox/stream-tv-box';
  final int build, size;
  final String digest;
  Uri get url => Uri.https(
    'github.com',
    '/$repo/releases/download/v1.0.$build/app-release.apk',
  );

  static Update? parse(String body, int current) {
    final data = jsonDecode(body) as Map<String, dynamic>;
    final match = RegExp(r'^v1\.0\.([1-9][0-9]{0,9})$')
        .firstMatch('${data['tag_name']}');
    final build = int.tryParse(match?.group(1) ?? '');
    if (build == null ||
        build > 2100000000 ||
        data['draft'] != false ||
        data['prerelease'] != false) {
      throw const FormatException('Release');
    }
    if (build <= current) return null;
    final asset = (data['assets'] as List).whereType<Map>().singleWhere(
      (a) => a['name'] == 'app-release.apk',
    );
    final size = asset['size'];
    final hash = RegExp(r'^sha256:([a-f0-9]{64})$')
        .firstMatch('${asset['digest']}');
    if (size is! int ||
        size <= 0 ||
        size > 512 * 1024 * 1024 ||
        hash == null ||
        asset['state'] != 'uploaded') {
      throw const FormatException('APK');
    }
    final result = Update(build, size, hash.group(1)!);
    if (asset['browser_download_url'] != result.url.toString()) {
      throw const FormatException('Download-URL');
    }
    return result;
  }
}

class UpdateService {
  static const _bridge = MethodChannel('stream_box_tv/update');
  HttpClient? _active;
  bool _closed = false;
  void close() {
    _closed = true;
    _active?.close(force: true);
  }

  Future<T> _run<T>(Duration limit, Future<T> Function(HttpClient) work) async {
    if (_closed || _active != null) throw StateError('Update');
    final client = HttpClient()..userAgent = 'StreamBoxTV-Update';
    _active = client;
    try {
      return await work(client).timeout(limit);
    } finally {
      client.close(force: true);
      _active = null;
    }
  }

  Future<Update?> check() async {
    final current = await _bridge.invokeMethod<int>('version');
    if (current == null) throw StateError('Version');
    return _run<Update?>(const Duration(seconds: 12), (client) async {
      final req = await client.getUrl(
        Uri.https('api.github.com', '/repos/${Update.repo}/releases/latest'),
      );
      req.followRedirects = false;
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final bytes = <int>[];
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 1048576)
          throw const FormatException();
        bytes.addAll(chunk);
      }
      return Update.parse(utf8.decode(bytes), current);
    });
  }

  Future<bool> install(
    Update update,
    void Function(int) progress,
    bool Function() visible,
  ) async {
    final dir = await _bridge.invokeMethod<String>('directory');
    if (dir == null || !visible() || _closed) throw StateError('Abbruch');
    final file = File('$dir/update-${update.build}.apk');
    await file.parent.create(recursive: true);
    if (!await file.exists() || await file.length() != update.size) {
      final part = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.part',
      );
      try {
        await _run<void>(const Duration(minutes: 15), (client) async {
          var url = update.url;
          for (var n = 0; n < 4; n++) {
            final req = await client.getUrl(url);
            req.followRedirects = false;
            final res = await req.close();
            if (res.isRedirect) {
              final next = url.resolve(res.headers.value('location') ?? '');
              if (next.scheme != 'https' ||
                  next.userInfo.isNotEmpty ||
                  next.port != 443 ||
                  !const {
                    'github.com',
                    'release-assets.githubusercontent.com',
                    'objects.githubusercontent.com',
                  }.contains(next.host)) {
                throw const FormatException('Weiterleitung');
              }
              await res.drain<void>();
              url = next;
              continue;
            }
            if (res.statusCode != 200 ||
                (res.contentLength >= 0 && res.contentLength != update.size)) {
              throw HttpException('HTTP ${res.statusCode}');
            }
            var count = 0;
            final sink = part.openWrite();
            try {
              await sink.addStream(
                res.timeout(const Duration(seconds: 30)).map((chunk) {
                  count += chunk.length;
                  if (count > update.size || _closed)
                    throw const FormatException();
                  progress(count * 100 ~/ update.size);
                  return chunk;
                }),
              );
            } finally {
              await sink.close();
            }
            if (count != update.size) throw const FormatException('Größe');
            return;
          }
          throw const FormatException('Weiterleitung');
        });
        if (_closed) throw StateError('Abbruch');
        await part.rename(file.path);
      } finally {
        if (await part.exists()) await part.delete();
      }
    }
    if (!visible() || _closed) throw StateError('Abbruch');
    try {
      return await _bridge.invokeMethod<bool>('install', {
            'build': update.build,
            'digest': update.digest,
          }) ??
          false;
    } on PlatformException catch (e) {
      if (e.code == 'INVALID_APK' && await file.exists()) await file.delete();
      rethrow;
    }
  }
}
