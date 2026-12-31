import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/source/manga/manga_source.dart';

void main() {
  group('allowedMangaImage', () {
    const hosts = <String>{'example.test'};

    test('accepts https and protocol-relative on allowed hosts', () {
      expect(
        allowedMangaImage('https://img.example.test/a.png?x=1&y=2', hosts),
        'https://img.example.test/a.png?x=1&y=2',
      );
      expect(
        allowedMangaImage('//img.example.test/a.png?x=1&y=2', hosts),
        'https://img.example.test/a.png?x=1&y=2',
      );
      expect(
        allowedMangaImage('https://example.test/a.png', hosts),
        'https://example.test/a.png',
      );
      expect(
        allowedMangaImage('https://a.b.example.test/a.png', hosts),
        'https://a.b.example.test/a.png',
      );
      expect(
        allowedMangaImage('https://img.example.test:443/a.png', hosts),
        isNotNull,
      );
    });

    test('rejects unsafe or invalid values', () {
      for (final url in <String?>[
        null,
        '',
        '   ',
        'http://img.example.test/a.png',
        'ftp://img.example.test/a.png',
        'javascript:alert(1)',
        'file:///tmp/a.png',
        '/a.png',
        'a.png',
        '../a.png',
        r'https://img.example.test\evil/a.png',
        'https://user:pass@img.example.test/a.png',
        'https://img.example.test/a.png#frag',
        'https://img.example.test:8443/a.png',
        'https://evil-example.test/a.png',
        'https://notexample.test/a.png',
        'https://example.test.evil.test/a.png',
        'https://img..example.test/a.png',
        'https:///a.png',
      ]) {
        expect(allowedMangaImage(url, hosts), isNull, reason: '$url');
      }
    });
  });

  group('mangaWorkId', () {
    test('accepts pure 1..12 digit positive ids', () {
      for (final v in <String>['1', '12', '123456789012']) {
        expect(mangaWorkId(v), v, reason: v);
      }
    });

    test('rejects null, empty, spaces, zero-prefix, signs, non-digits', () {
      for (final v in <String?>[
        null,
        '',
        ' ',
        ' 1',
        '1 ',
        '1 2',
        '0',
        '01',
        '0001',
        '-1',
        '+1',
        '1.0',
        '12a',
        '一二',
        '１２３',
        '1234567890123',
      ]) {
        expect(mangaWorkId(v), isNull, reason: '$v');
      }
    });
  });
}
