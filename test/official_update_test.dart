import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/services/official_update.dart';
import 'package:jm_reader/services/update_service.dart';

const _windowsOffer = AppUpdate(
  version: '1.3.0',
  url:
      'https://github.com/EAXMAX123/eam-update/releases/download/'
      'win-v1.3.0/EAXManager-Windows-v1.3.0.zip',
);
const _androidOffer = AppUpdate(
  version: '1.8.1',
  url:
      'https://github.com/EAXMAX123/eam-update/releases/download/'
      'v1.8.1/EAXManager-v1.8.1.apk',
);

void main() {
  final windows = OfficialAppUpdate.forOffer(_windowsOffer, windows: true)!;
  final android = OfficialAppUpdate.forOffer(_androidOffer, windows: false)!;
  final correct = utf8.encode('verified artifact');
  final wrong = utf8.encode('modified artifact');
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('eax-update-test-');
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test('官方更新只接受对应平台、版本和仓库的固定资产', () {
    expect(windows.releaseApiUrl.path, endsWith('/tags/win-v1.3.0'));
    expect(android.releaseApiUrl.path, endsWith('/tags/v1.8.1'));
    expect(OfficialAppUpdate.forOffer(_windowsOffer, windows: false), isNull);
    expect(OfficialAppUpdate.forOffer(_androidOffer, windows: true), isNull);
    expect(
      OfficialAppUpdate.forOffer(
        AppUpdate(version: '1.3.1', url: _windowsOffer.url),
        windows: true,
      ),
      isNull,
    );
    expect(
      OfficialAppUpdate.forOffer(
        AppUpdate(
          version: '1.3.0',
          url: _windowsOffer.url.replaceFirst('github.com', 'example.invalid'),
        ),
        windows: true,
      ),
      isNull,
    );
  });

  test('只信稳定发布中已上传的附件与 SHA-256', () {
    final metadata = _release(windows, correct);
    expect(windows.releaseAsset(metadata), (
      size: correct.length,
      sha256: sha256.convert(correct).toString(),
    ));
    expect(windows.releaseAsset({...metadata, 'prerelease': true}), isNull);
    expect(
      windows.releaseAsset({...metadata, 'tag_name': 'win-v1.2.1'}),
      isNull,
    );
    expect(
      windows.releaseAsset(_release(windows, correct, digest: 'md5:123')),
      isNull,
    );
  });

  test('主线内容不符时只交付通过校验的备用线路文件', () async {
    final client = _Client((url) {
      if (url == windows.releaseApiUrl) return _metadata(windows, correct);
      if (url == windows.url) return _Response(wrong);
      return _Response(correct);
    });

    final package = await windows.download(client: client, tempRoot: temp);
    expect(await package.file.readAsBytes(), correct);
    expect(client.urls, [
      windows.releaseApiUrl,
      windows.url,
      Uri.parse('${UpdateService.downloadMirrors.first}${windows.url}'),
    ]);
    await package.dispose();
    expect(await temp.list().isEmpty, isTrue);
  });

  test('拒绝本机重定向，并清理内容不完整的所有下载', () async {
    final private = Uri.parse('https://127.0.0.1/private');
    final client = _Client((url) {
      if (url == windows.releaseApiUrl) return _metadata(windows, correct);
      if (url == windows.url) {
        return _Response(const [], status: HttpStatus.found, redirect: private);
      }
      return _Response(correct.take(5).toList(), length: correct.length);
    });

    await expectLater(
      windows.download(client: client, tempRoot: temp),
      throwsA(isA<UpdateDownloadException>()),
    );
    expect(client.urls, isNot(contains(private)));
    expect(await temp.list().isEmpty, isTrue);
  });

  test('缺少可信摘要时不会请求任何下载线路', () async {
    final client = _Client(
      (_) => _Response(
        utf8.encode(jsonEncode(_release(windows, correct, digest: ''))),
      ),
    );
    await expectLater(
      windows.download(client: client, tempRoot: temp),
      throwsA(isA<UpdateDownloadException>()),
    );
    expect(client.urls, [windows.releaseApiUrl]);
    expect(await temp.list().isEmpty, isTrue);
  });

  test('APK 即使通过 SHA-256，也需要原生平台校验通过', () async {
    final client = _Client((url) {
      if (url == android.releaseApiUrl) return _metadata(android, correct);
      return _Response(correct);
    });
    await expectLater(
      android.download(client: client, tempRoot: temp),
      throwsA(isA<UpdateDownloadException>()),
    );
    expect(client.urls, isEmpty);

    var calls = 0;
    await expectLater(
      android.download(
        client: client,
        tempRoot: temp,
        verifyAndroidApk: (file, version) async {
          calls++;
          expect(version, '1.8.1');
          expect(await file.readAsBytes(), correct);
          return false;
        },
      ),
      throwsA(isA<UpdateDownloadException>()),
    );
    expect(calls, 1);
    expect(client.urls, [android.releaseApiUrl, android.url]);
    expect(await temp.list().isEmpty, isTrue);
  });
}

Map<String, Object> _release(
  OfficialAppUpdate update,
  List<int> bytes, {
  String? digest,
}) => {
  'tag_name': update.tag,
  'draft': false,
  'prerelease': false,
  'assets': [
    {
      'name': update.fileName,
      'size': bytes.length,
      'browser_download_url': update.url.toString(),
      'state': 'uploaded',
      'digest': digest ?? 'sha256:${sha256.convert(bytes)}',
    },
  ],
};

_Response _metadata(OfficialAppUpdate update, List<int> bytes) =>
    _Response(utf8.encode(jsonEncode(_release(update, bytes))));

class _Client implements HttpClient {
  _Client(this.respond);

  final _Response Function(Uri) respond;
  final urls = <Uri>[];

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    urls.add(url);
    return _Request(respond(url));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.response);

  final _Response response;

  @override
  bool followRedirects = true;

  @override
  final HttpHeaders headers = _Headers();

  @override
  Future<HttpClientResponse> close() async => response;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.body, {int status = HttpStatus.ok, int? length, Uri? redirect})
    : statusCode = status,
      contentLength = length ?? body.length,
      headers = _Headers(redirect),
      isRedirect = redirect != null;

  final List<int> body;

  @override
  final int statusCode;
  @override
  final int contentLength;
  @override
  final HttpHeaders headers;
  @override
  final bool isRedirect;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(body).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  _Headers([this.redirect]);

  final Uri? redirect;

  @override
  String? value(String name) =>
      name == HttpHeaders.locationHeader ? redirect?.toString() : null;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
