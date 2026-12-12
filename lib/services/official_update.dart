import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'update_service.dart';

class UpdateDownloadException implements Exception {
  const UpdateDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

class VerifiedUpdatePackage {
  const VerifiedUpdatePackage._(this.file);

  final File file;

  Future<void> dispose() => _removeTemporaryDirectory(file.parent);
}

/// The manifest advertises an update. Only the official GitHub release
/// establishes the asset's identity, size and digest.
class OfficialAppUpdate {
  const OfficialAppUpdate._({
    required this.version,
    required this.tag,
    required this.fileName,
    required this.url,
  });

  static const _repository = 'EAXMAX123/eam-update';
  static const _maxAssetSize = 2 * 1024 * 1024 * 1024;
  static const _maxReleaseMetadataSize = 512 * 1024;
  static final _stableVersion = RegExp(
    r'^[vV]?([0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9]+)?$',
  );
  static final _assetDigest = RegExp(r'^sha256:([a-fA-F0-9]{64})$');

  final String version;
  final String tag;
  final String fileName;
  final Uri url;

  static OfficialAppUpdate? forOffer(AppUpdate offer, {required bool windows}) {
    final version = _stableVersion.firstMatch(offer.version)?.group(1);
    if (version == null) return null;

    final tag = windows ? 'win-v$version' : 'v$version';
    final fileName = windows
        ? 'EAXManager-Windows-v$version.zip'
        : 'EAXManager-v$version.apk';
    final url = Uri.https(
      'github.com',
      '/$_repository/releases/download/$tag/$fileName',
    );
    if (offer.url != url.toString()) return null;
    return OfficialAppUpdate._(
      version: version,
      tag: tag,
      fileName: fileName,
      url: url,
    );
  }

  Uri get releaseApiUrl =>
      Uri.https('api.github.com', '/repos/$_repository/releases/tags/$tag');

  ({int size, String sha256})? releaseAsset(Object? metadata) {
    if (metadata is! Map ||
        metadata['tag_name'] != tag ||
        metadata['draft'] != false ||
        metadata['prerelease'] != false ||
        metadata['assets'] is! List) {
      return null;
    }

    for (final asset in metadata['assets'] as List) {
      if (asset is! Map || asset['name'] != fileName) continue;
      if (asset['state'] != 'uploaded' ||
          asset['browser_download_url'] != url.toString()) {
        return null;
      }
      final size = asset['size'];
      final digest = asset['digest'];
      if (size is! int ||
          size <= 0 ||
          size >= _maxAssetSize ||
          digest is! String) {
        return null;
      }
      final hex = _assetDigest.firstMatch(digest)?.group(1);
      return hex == null ? null : (size: size, sha256: hex.toLowerCase());
    }
    return null;
  }

  Future<VerifiedUpdatePackage> download({
    required HttpClient client,
    required Directory tempRoot,
    Future<bool> Function(File apk, String version)? verifyAndroidApk,
    void Function(int bytes, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (fileName.endsWith('.apk') && verifyAndroidApk == null) {
      throw const UpdateDownloadException('无法验证 Android 安装包签名，请重试。');
    }

    client.autoUncompress = false;
    final asset = await _loadReleaseAsset(client);
    final scratch = await tempRoot.createTemp('eax-update-');
    final file = File(p.join(scratch.path, fileName));
    var keep = false;
    try {
      final urls = {
        url.toString(),
        ...UpdateService.downloadCandidates(url.toString()),
      };
      for (final address in urls) {
        if (isCancelled?.call() == true) break;
        try {
          onProgress?.call(0, asset.size);
          await _writeAsset(
            client,
            Uri.parse(address),
            file,
            asset.size,
            onProgress,
          );
          if ((await sha256.bind(file.openRead()).single).toString() !=
              asset.sha256) {
            continue;
          }
        } on Exception {
          continue;
        }
        if (isCancelled?.call() == true) break;
        if (verifyAndroidApk != null &&
            !await verifyAndroidApk(file, version)) {
          throw const UpdateDownloadException('安装包的包名、版本或签名校验未通过。');
        }
        keep = true;
        return VerifiedUpdatePackage._(file);
      }
      throw const UpdateDownloadException('更新包未通过下载校验，请稍后重试。');
    } finally {
      if (!keep) await _removeTemporaryDirectory(scratch);
    }
  }

  Future<({int size, String sha256})> _loadReleaseAsset(
    HttpClient client,
  ) async {
    try {
      final response = await _get(client, releaseApiUrl, const {
        'api.github.com',
      }, 'application/vnd.github+json');
      if (response.statusCode == HttpStatus.ok) {
        final bytes = <int>[];
        await for (final chunk in response.timeout(
          const Duration(seconds: 15),
        )) {
          if (bytes.length + chunk.length > _maxReleaseMetadataSize) {
            throw const UpdateDownloadException('官方发布记录过大。');
          }
          bytes.addAll(chunk);
        }
        final asset = releaseAsset(jsonDecode(utf8.decode(bytes)));
        if (asset != null) return asset;
      } else {
        await response.listen(null).cancel();
      }
    } on Exception {
      // The update manifest or a mirror cannot replace this trust source.
    }
    throw const UpdateDownloadException('无法取得 GitHub 官方发布记录，请检查网络后重试。');
  }

  static Future<void> _writeAsset(
    HttpClient client,
    Uri source,
    File file,
    int size,
    void Function(int bytes, int total)? onProgress,
  ) async {
    final response = await _get(client, source, {
      source.host,
      'github.com',
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
    }, 'application/octet-stream');
    if (response.statusCode != HttpStatus.ok ||
        (response.contentLength >= 0 && response.contentLength != size)) {
      await response.listen(null).cancel();
      throw const UpdateDownloadException('下载线路返回了异常响应。');
    }

    final output = await file.open(mode: FileMode.write);
    var bytes = 0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        bytes += chunk.length;
        if (bytes > size) {
          throw const UpdateDownloadException('下载内容的大小与发布记录不符。');
        }
        await output.writeFrom(chunk);
        onProgress?.call(bytes, size);
      }
    } finally {
      await output.close();
    }
    if (bytes != size) {
      throw const UpdateDownloadException('下载内容不完整。');
    }
  }

  static Future<HttpClientResponse> _get(
    HttpClient client,
    Uri uri,
    Set<String> allowedHosts,
    String accept,
  ) async {
    for (var redirects = 0; redirects <= 5; redirects++) {
      if (uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty ||
          !allowedHosts.contains(uri.host)) {
        break;
      }
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.acceptHeader, accept)
        ..set(HttpHeaders.acceptEncodingHeader, 'identity')
        ..set(
          HttpHeaders.userAgentHeader,
          UpdateService.requestHeaders()[HttpHeaders.userAgentHeader]!,
        );
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (!response.isRedirect) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.listen(null).cancel();
      if (location == null || location.isEmpty) break;
      uri = uri.resolve(location);
    }
    throw const UpdateDownloadException('下载线路发生了无效跳转。');
  }
}

Future<void> _removeTemporaryDirectory(Directory directory) async {
  try {
    await directory.delete(recursive: true);
  } on FileSystemException {
    // 操作系统可能已清理缓存。
  }
}
