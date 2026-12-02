/// 流式 PDF 1.4 写入器
///
/// 打包几百张图时，内存只跟「单张图」有关：读一张、写一张、丢一张，
/// 整本 PDF 不会进内存。生成过程跑在后台 isolate 里，主线程只收进度。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// PDF 生成失败
class PdfWriterException implements Exception {
  const PdfWriterException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 把一批本地图片按顺序写成一个 PDF 文件。
///
/// [imagePaths] 只传路径，图片字节在后台 isolate 里逐张读取。
/// 返回实际写入的页数（坏图会跳过）。
class PdfWriter {
  PdfWriter._();

  static const double _pageWidth = 595.28;
  static const double _minPageHeight = 100.0;
  static const double _maxPageHeight = 14000.0;

  // 非 JPEG 图片重编码时的上限，避免一张超长图把内存打满。
  static const int _maxWidth = 1400;
  static const int _maxHeight = 14000;
  static const int _maxPixels = 24000000;

  static Future<int> buildToFile({
    required List<String> imagePaths,
    required String outputPath,
    required String title,
    required String author,
    required String creator,
    void Function(int done, int total)? onProgress,
  }) async {
    if (imagePaths.isEmpty) {
      throw const PdfWriterException('没有可以写入 PDF 的图片');
    }

    final port = ReceivePort();
    Isolate? isolate;
    StreamSubscription<Object?>? subscription;
    final completer = Completer<int>();

    void finishError(Object error) {
      if (!completer.isCompleted) completer.completeError(error);
    }

    subscription = port.listen((message) {
      if (message is Map) {
        switch (message['t']) {
          case 'p':
            final done = message['done'];
            final all = message['total'];
            if (done is int && all is int) {
              try {
                onProgress?.call(done, all);
              } on Object {
                // 进度回调不能影响打包
              }
            }
          case 'd':
            final pages = message['pages'];
            if (pages is int && pages > 0) {
              if (!completer.isCompleted) completer.complete(pages);
            } else {
              finishError(const PdfWriterException('PDF 生成失败：没有有效页面'));
            }
          case 'e':
            finishError(PdfWriterException('${message['msg'] ?? 'PDF 生成失败'}'));
        }
      } else if (message is List) {
        finishError(
          PdfWriterException(
            'PDF 生成失败：${message.isEmpty ? '未知错误' : message.first}',
          ),
        );
      } else if (message == null) {
        finishError(const PdfWriterException('PDF 生成进程意外退出'));
      }
    });

    try {
      isolate = await Isolate.spawn(
        _buildPdfInIsolate,
        _BuildRequest(
          imagePaths: List<String>.of(imagePaths, growable: false),
          outputPath: outputPath,
          title: title,
          author: author,
          creator: creator,
          sendPort: port.sendPort,
        ),
        onError: port.sendPort,
        onExit: port.sendPort,
      );
      final pages = await completer.future;
      final file = File(outputPath);
      if (!await file.exists() || await file.length() == 0) {
        await _deleteQuietly(file);
        throw const PdfWriterException('PDF 生成失败：输出文件为空');
      }
      return pages;
    } on Object {
      await _deleteQuietly(File(outputPath));
      rethrow;
    } finally {
      await subscription.cancel();
      port.close();
      isolate?.kill(priority: Isolate.immediate);
    }
  }
}

class _BuildRequest {
  const _BuildRequest({
    required this.imagePaths,
    required this.outputPath,
    required this.title,
    required this.author,
    required this.creator,
    required this.sendPort,
  });

  final List<String> imagePaths;
  final String outputPath;
  final String title;
  final String author;
  final String creator;
  final SendPort sendPort;
}

class _PageImage {
  const _PageImage({
    required this.bytes,
    required this.width,
    required this.height,
    required this.colorSpace,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final String colorSpace;
}

class _JpegFrame {
  const _JpegFrame(this.width, this.height, this.components);

  final int width;
  final int height;
  final int components;
}

void _buildPdfInIsolate(_BuildRequest request) {
  final sendPort = request.sendPort;
  RandomAccessFile? output;
  try {
    final target = File(request.outputPath);
    final parent = target.parent;
    if (!parent.existsSync()) parent.createSync(recursive: true);

    output = target.openSync(mode: FileMode.write);
    final writer = _PdfFileWriter(output);
    writer.writeHeader();

    final total = request.imagePaths.length;
    var done = 0;
    var pages = 0;
    var lastProgressAt = 0;
    var nextObject = 4;
    final pageObjects = <int>[];

    for (final path in request.imagePaths) {
      _PageImage? image;
      try {
        image = _prepareImage(path);
      } on Object {
        image = null;
      }

      if (image != null) {
        final pageObject = nextObject++;
        final imageObject = nextObject++;
        final contentObject = nextObject++;
        writer.writePage(
          pageObject: pageObject,
          imageObject: imageObject,
          contentObject: contentObject,
          imageWidth: image.width,
          imageHeight: image.height,
        );
        writer.writeImage(imageObject, image);
        writer.writeContent(
          contentObject,
          _contentStream(imageWidth: image.width, imageHeight: image.height),
        );
        pageObjects.add(pageObject);
        pages++;
      }
      image = null;

      done++;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (done == total || now - lastProgressAt >= 120) {
        lastProgressAt = now;
        sendPort.send({'t': 'p', 'done': done, 'total': total});
      }
    }

    if (pages == 0) {
      throw const PdfWriterException('没有可以写入 PDF 的图片');
    }

    writer.writeCatalog();
    writer.writePages(pageObjects);
    writer.writeInfo(
      title: request.title,
      author: request.author,
      creator: request.creator,
    );
    writer.finish(objectCount: nextObject);
    output.flushSync();
    output.closeSync();
    output = null;

    sendPort.send({'t': 'd', 'pages': pages});
  } on Object catch (error) {
    try {
      output?.closeSync();
    } on Object {
      // 关闭失败不影响清理
    }
    try {
      final file = File(request.outputPath);
      if (file.existsSync()) file.deleteSync();
    } on Object {
      // 清理失败留给主 isolate 再删一次
    }
    sendPort.send({'t': 'e', 'msg': '$error'});
  }
}

_PageImage? _prepareImage(String path) {
  final file = File(path);
  if (!file.existsSync()) return null;
  final bytes = file.readAsBytesSync();
  if (bytes.isEmpty) return null;

  if (_looksLikeJpeg(bytes)) {
    final frame = _parseJpegFrame(bytes);
    if (frame != null &&
        (frame.components == 1 || frame.components == 3) &&
        _jpegExifOrientation(bytes) == 1) {
      return _PageImage(
        bytes: bytes,
        width: frame.width,
        height: frame.height,
        colorSpace: frame.components == 1 ? '/DeviceGray' : '/DeviceRGB',
      );
    }
  }

  return _reencodeImage(bytes);
}

_PageImage? _reencodeImage(Uint8List bytes) {
  var picture = img.decodeImage(bytes);
  if (picture == null) return null;
  if (picture.width <= 0 || picture.height <= 0) return null;

  final orientation = picture.exif.imageIfd.hasOrientation
      ? picture.exif.imageIfd.orientation
      : 1;
  if (orientation != 1) {
    picture = img.bakeOrientation(picture);
  }

  final width = picture.width;
  final height = picture.height;
  final scale = math.min(
    1.0,
    math.min(
      PdfWriter._maxWidth / width,
      math.min(
        PdfWriter._maxHeight / height,
        math.sqrt(PdfWriter._maxPixels / (width * height)),
      ),
    ),
  );

  if (scale < 1.0) {
    final targetWidth = math.max(1, (width * scale).round());
    final targetHeight = math.max(1, (height * scale).round());
    picture = img.copyResize(
      picture,
      width: targetWidth,
      height: targetHeight,
      interpolation: img.Interpolation.average,
    );
  }

  if (picture.hasAlpha) {
    final canvas = img.Image(
      width: picture.width,
      height: picture.height,
      numChannels: 3,
    );
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(canvas, picture);
    picture = canvas;
  } else if (picture.numChannels != 3) {
    picture = picture.convert(numChannels: 3);
  }

  final jpeg = img.encodeJpg(picture, quality: 88);
  if (jpeg.isEmpty) return null;
  return _PageImage(
    bytes: jpeg,
    width: picture.width,
    height: picture.height,
    colorSpace: '/DeviceRGB',
  );
}

bool _looksLikeJpeg(Uint8List bytes) {
  return bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;
}

_JpegFrame? _parseJpegFrame(Uint8List bytes) {
  final length = bytes.length;
  var pos = 2;

  while (pos + 4 <= length) {
    if (bytes[pos] != 0xFF) {
      pos++;
      continue;
    }
    final marker = bytes[pos + 1];
    if (marker == 0xFF) {
      pos++;
      continue;
    }
    if (marker == 0xD8 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      pos += 2;
      continue;
    }
    if (marker == 0xD9 || marker == 0xDA) break;

    final segmentLength = (bytes[pos + 2] << 8) | bytes[pos + 3];
    if (segmentLength < 2 || pos + 2 + segmentLength > length) break;

    final isStartOfFrame =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isStartOfFrame) {
      if (segmentLength < 8) return null;
      final payload = pos + 4;
      final height = (bytes[payload + 1] << 8) | bytes[payload + 2];
      final width = (bytes[payload + 3] << 8) | bytes[payload + 4];
      final components = bytes[payload + 5];
      if (width <= 0 || height <= 0) return null;
      return _JpegFrame(width, height, components);
    }

    pos += 2 + segmentLength;
  }

  return null;
}

/// 读 EXIF 方向；读不出来按 1 处理。
int _jpegExifOrientation(Uint8List bytes) {
  final length = bytes.length;
  var pos = 2;

  while (pos + 4 <= length) {
    if (bytes[pos] != 0xFF) {
      pos++;
      continue;
    }
    final marker = bytes[pos + 1];
    if (marker == 0xFF) {
      pos++;
      continue;
    }
    if (marker == 0xD8 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      pos += 2;
      continue;
    }
    if (marker == 0xD9 || marker == 0xDA) break;

    final segmentLength = (bytes[pos + 2] << 8) | bytes[pos + 3];
    if (segmentLength < 2 || pos + 2 + segmentLength > length) break;

    if (marker == 0xE1 && segmentLength >= 8) {
      final payload = pos + 4;
      if (bytes[payload] == 0x45 &&
          bytes[payload + 1] == 0x78 &&
          bytes[payload + 2] == 0x69 &&
          bytes[payload + 3] == 0x66 &&
          bytes[payload + 4] == 0x00 &&
          bytes[payload + 5] == 0x00) {
        final orientation = _tiffOrientation(
          bytes,
          payload + 6,
          pos + 2 + segmentLength,
        );
        if (orientation != null) return orientation;
      }
    }

    pos += 2 + segmentLength;
  }

  return 1;
}

int? _tiffOrientation(Uint8List bytes, int start, int end) {
  final availableEnd = math.min(end, bytes.length);
  if (start + 8 > availableEnd) return null;

  final littleEndian = bytes[start] == 0x49 && bytes[start + 1] == 0x49;
  final bigEndian = bytes[start] == 0x4D && bytes[start + 1] == 0x4D;
  if (!littleEndian && !bigEndian) return null;

  int readUint16(int offset) {
    if (offset + 2 > availableEnd) {
      throw const FormatException('TIFF 越界');
    }
    return littleEndian
        ? bytes[offset] | (bytes[offset + 1] << 8)
        : (bytes[offset] << 8) | bytes[offset + 1];
  }

  int readUint32(int offset) {
    if (offset + 4 > availableEnd) {
      throw const FormatException('TIFF 越界');
    }
    return littleEndian
        ? bytes[offset] |
              (bytes[offset + 1] << 8) |
              (bytes[offset + 2] << 16) |
              (bytes[offset + 3] << 24)
        : (bytes[offset] << 24) |
              (bytes[offset + 1] << 16) |
              (bytes[offset + 2] << 8) |
              bytes[offset + 3];
  }

  try {
    if (readUint16(start + 2) != 42) return null;
    final ifdOffset = readUint32(start + 4);
    if (ifdOffset < 8) return null;
    final ifdStart = start + ifdOffset;
    if (ifdStart + 2 > availableEnd) return null;

    final count = readUint16(ifdStart);
    if (count > 512) return null;
    for (var index = 0; index < count; index++) {
      final entry = ifdStart + 2 + index * 12;
      if (entry + 12 > availableEnd) return null;
      if (readUint16(entry) == 0x0112) {
        if (readUint16(entry + 2) != 3) return 1;
        return readUint16(entry + 8);
      }
    }
  } on FormatException {
    return null;
  }
  return 1;
}

String _contentStream({required int imageWidth, required int imageHeight}) {
  final pageHeight = (PdfWriter._pageWidth * imageHeight / imageWidth).clamp(
    PdfWriter._minPageHeight,
    PdfWriter._maxPageHeight,
  );
  final scale = math.min(
    PdfWriter._pageWidth / imageWidth,
    pageHeight / imageHeight,
  );
  final drawWidth = imageWidth * scale;
  final drawHeight = imageHeight * scale;
  final offsetX = (PdfWriter._pageWidth - drawWidth) / 2;
  final offsetY = (pageHeight - drawHeight) / 2;

  return 'q\n'
      '${_formatNumber(drawWidth)} 0 0 ${_formatNumber(drawHeight)} '
      '${_formatNumber(offsetX)} ${_formatNumber(offsetY)} cm\n'
      '/Im0 Do\n'
      'Q\n';
}

double _pageHeightFor({required int imageWidth, required int imageHeight}) {
  return (PdfWriter._pageWidth * imageHeight / imageWidth).clamp(
    PdfWriter._minPageHeight,
    PdfWriter._maxPageHeight,
  );
}

String _formatNumber(double value) {
  if (value.isNaN || value.isInfinite) return '0.00';
  return value.toStringAsFixed(2);
}

String _pdfText(String value) {
  final buffer = StringBuffer('<FEFF');
  for (final unit in value.codeUnits) {
    buffer
      ..write((unit >> 8).toRadixString(16).padLeft(2, '0'))
      ..write((unit & 0xFF).toRadixString(16).padLeft(2, '0'));
  }
  buffer.write('>');
  return buffer.toString().toUpperCase();
}

String _pdfDate(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '(D:${time.year}${two(time.month)}${two(time.day)}'
      '${two(time.hour)}${two(time.minute)}${two(time.second)})';
}

class _PdfFileWriter {
  _PdfFileWriter(this._file);

  final RandomAccessFile _file;
  final Map<int, int> _offsets = <int, int>{};
  int _offset = 0;

  void writeHeader() {
    _writeAscii('%PDF-1.4\n');
    _write(const <int>[0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
  }

  void writePage({
    required int pageObject,
    required int imageObject,
    required int contentObject,
    required int imageWidth,
    required int imageHeight,
  }) {
    final pageHeight = _pageHeightFor(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
    _beginObject(pageObject);
    _writeAscii(
      '<< /Type /Page /Parent 2 0 R '
      '/MediaBox [0 0 ${_formatNumber(PdfWriter._pageWidth)} '
      '${_formatNumber(pageHeight)}] '
      '/Resources << /ProcSet [/PDF /ImageC] '
      '/XObject << /Im0 $imageObject 0 R >> >> '
      '/Contents $contentObject 0 R >>',
    );
    _endObject();
  }

  void writeImage(int objectNumber, _PageImage image) {
    _beginObject(objectNumber);
    _writeAscii(
      '<< /Type /XObject /Subtype /Image '
      '/Width ${image.width} /Height ${image.height} '
      '/ColorSpace ${image.colorSpace} /BitsPerComponent 8 '
      '/Filter /DCTDecode /Length ${image.bytes.length} >>\n'
      'stream\n',
    );
    _write(image.bytes);
    _writeAscii('\nendstream');
    _endObject();
  }

  void writeContent(int objectNumber, String content) {
    final bytes = ascii.encode(content);
    _beginObject(objectNumber);
    _writeAscii('<< /Length ${bytes.length} >>\nstream\n');
    _write(bytes);
    _writeAscii('\nendstream');
    _endObject();
  }

  void writeCatalog() {
    _beginObject(1);
    _writeAscii('<< /Type /Catalog /Pages 2 0 R >>');
    _endObject();
  }

  void writePages(List<int> pageObjects) {
    _beginObject(2);
    final kids = pageObjects.map((number) => '$number 0 R').join(' ');
    _writeAscii(
      '<< /Type /Pages /Count ${pageObjects.length} /Kids [$kids] >>',
    );
    _endObject();
  }

  void writeInfo({
    required String title,
    required String author,
    required String creator,
  }) {
    _beginObject(3);
    _writeAscii(
      '<< /Title ${_pdfText(title)} '
      '/Author ${_pdfText(author)} '
      '/Creator ${_pdfText(creator)} '
      '/Producer ${_pdfText(creator)} '
      '/CreationDate ${_pdfDate(DateTime.now())} >>',
    );
    _endObject();
  }

  void finish({required int objectCount}) {
    final xrefOffset = _offset;
    _writeAscii('xref\n0 $objectCount\n');
    _writeAscii('0000000000 65535 f\r\n');
    for (var object = 1; object < objectCount; object++) {
      final offset = _offsets[object];
      if (offset == null) {
        throw PdfWriterException('PDF 结构不完整：缺少对象 $object');
      }
      _writeAscii('${offset.toString().padLeft(10, '0')} 00000 n\r\n');
    }
    _writeAscii(
      'trailer\n'
      '<< /Size $objectCount /Root 1 0 R /Info 3 0 R >>\n'
      'startxref\n'
      '$xrefOffset\n'
      '%%EOF\n',
    );
  }

  void _beginObject(int objectNumber) {
    _offsets[objectNumber] = _offset;
    _writeAscii('$objectNumber 0 obj\n');
  }

  void _endObject() {
    _writeAscii('\nendobj\n');
  }

  void _writeAscii(String value) {
    _write(ascii.encode(value));
  }

  void _write(List<int> bytes) {
    _file.writeFromSync(bytes);
    _offset += bytes.length;
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on Object {
    // 删不掉就算了，不能盖住真正的错误
  }
}
