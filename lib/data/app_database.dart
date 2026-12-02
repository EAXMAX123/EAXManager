/// 本地数据库：书架、下载任务、追更订阅、书架分类
///
/// v2 起支持多源：三张表都加了 `source` 列，主键改成 (source, album_id)，
/// 避免 JM 和 EH 这种纯数字 ID 互相撞车。
///
/// v3 起：下载任务记录实际落盘目录（`dir_path`），并加入书架分类表。
/// v5 起：记录本地打包好的 PDF，详情页和书架都能直接复用。
/// v6 起：PDF 记录附带密码配置，密码改过就不会误发旧文件。
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../source/comic_source.dart';

class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  Database? _db;

  Future<Database> get database async => _db ??= await _open();

  Future<Database> _open() async {
    _useDesktopDriverIfNeeded();
    final dir = await _databaseDirectory();
    final path = p.join(dir, 'jm_reader.db');
    return openDatabase(
      path,
      version: 6,
      // 电脑上主窗口和阅读窗口是两个进程，共用这一份数据库文件。
      // 撞上对方正在写的时候多等一会儿，别直接报「数据库被锁」。
      // PRAGMA 会返回结果行，Android 上的 sqflite 不允许用 execute 执行，
      // 必须走 rawQuery，否则数据库打不开，启动会直接卡在首帧之前。
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA busy_timeout = 3000');
      },
      onCreate: (db, version) => _createTables(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _migrateV1ToV2(db);
        if (oldVersion < 3) await _migrateV2ToV3(db);
        if (oldVersion < 4) await _migrateV3ToV4(db);
        if (oldVersion < 5) await _migrateV4ToV5(db);
        if (oldVersion < 6) await _migrateV5ToV6(db);
      },
    );
  }

  /// 桌面端（Windows / Linux）没有 sqflite 的原生插件，改用 FFI 版驱动。
  ///
  /// 两边共用同一份建表与迁移语句，数据库文件本身也是同一种格式，
  /// 所以手机和电脑上的书架数据结构完全一致。
  static void _useDesktopDriverIfNeeded() {
    if (!Platform.isWindows && !Platform.isLinux) return;
    ffi.sqfliteFfiInit();
    databaseFactory = ffi.databaseFactoryFfi;
  }

  /// 数据库放哪：手机沿用系统给应用的数据目录，电脑放进应用支持目录
  static Future<String> _databaseDirectory() async {
    if (Platform.isAndroid || Platform.isIOS) return getDatabasesPath();

    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}db');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  static Future<void> _createTables(Database db) async {
    await db.execute('''
      CREATE TABLE bookshelf (
        source          TEXT NOT NULL DEFAULT 'jm',
        album_id        TEXT NOT NULL,
        title           TEXT NOT NULL DEFAULT '',
        author          TEXT NOT NULL DEFAULT '',
        cover_url       TEXT NOT NULL DEFAULT '',
        tags            TEXT NOT NULL DEFAULT '',
        chapter_count   INTEGER NOT NULL DEFAULT 0,
        downloaded      INTEGER NOT NULL DEFAULT 0,
        root_path       TEXT NOT NULL DEFAULT '',
        last_chapter    INTEGER NOT NULL DEFAULT 1,
        last_page       INTEGER NOT NULL DEFAULT 1,
        last_read_at    INTEGER NOT NULL DEFAULT 0,
        created_at      INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (source, album_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE download_task (
        id              INTEGER PRIMARY KEY AUTOINCREMENT,
        source          TEXT NOT NULL DEFAULT 'jm',
        album_id        TEXT NOT NULL,
        album_title     TEXT NOT NULL DEFAULT '',
        chapter_id      TEXT NOT NULL,
        chapter_index   INTEGER NOT NULL DEFAULT 1,
        chapter_title   TEXT NOT NULL DEFAULT '',
        status          TEXT NOT NULL DEFAULT 'pending',
        done            INTEGER NOT NULL DEFAULT 0,
        total           INTEGER NOT NULL DEFAULT 0,
        failed          INTEGER NOT NULL DEFAULT 0,
        error           TEXT NOT NULL DEFAULT '',
        dir_path        TEXT NOT NULL DEFAULT '',
        hidden          INTEGER NOT NULL DEFAULT 0,
        created_at      INTEGER NOT NULL DEFAULT 0,
        updated_at      INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE UNIQUE INDEX idx_task_chapter '
      'ON download_task(source, album_id, chapter_id)',
    );

    await db.execute('''
      CREATE TABLE subscription (
        source          TEXT NOT NULL DEFAULT 'jm',
        album_id        TEXT NOT NULL,
        title           TEXT NOT NULL DEFAULT '',
        author          TEXT NOT NULL DEFAULT '',
        known_chapters  INTEGER NOT NULL DEFAULT 0,
        last_check_at   INTEGER NOT NULL DEFAULT 0,
        created_at      INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (source, album_id)
      )
    ''');

    await _createCategoryTables(db);
    await _createPdfPackageTable(db);
  }

  /// 书架分类：分类表 + 本子与分类的关联表
  static Future<void> _createCategoryTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS category (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        name        TEXT NOT NULL UNIQUE,
        sort        INTEGER NOT NULL DEFAULT 0,
        created_at  INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS album_category (
        source      TEXT NOT NULL,
        album_id    TEXT NOT NULL,
        category_id INTEGER NOT NULL,
        PRIMARY KEY (source, album_id, category_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_album_category_cat '
      'ON album_category(category_id)',
    );
  }

  /// v2 -> v3：下载任务补上落盘目录，并建分类表。老数据原样保留。
  static Future<void> _migrateV2ToV3(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(download_task)');
    final hasDirPath = columns.any((c) => c['name'] == 'dir_path');
    if (!hasDirPath) {
      await db.execute(
        "ALTER TABLE download_task ADD COLUMN dir_path TEXT NOT NULL DEFAULT ''",
      );
    }
    await _createCategoryTables(db);
  }

  /// v3 -> v4：下载任务加「隐藏」标记
  ///
  /// 「清除已完成」以前是直接删任务记录，删完就再也记不住哪些章节下过了，
  /// 重新下全篇时会把已经躺在磁盘上的章节重排一遍。改成打标记后，
  /// 记录还留着（详情页照常显示「已下载」），只是不在下载列表里露面。
  static Future<void> _migrateV3ToV4(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(download_task)');
    final hasHidden = columns.any((c) => c['name'] == 'hidden');
    if (!hasHidden) {
      await db.execute(
        'ALTER TABLE download_task ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  /// v4 -> v5：记录打包好的本地 PDF
  static Future<void> _migrateV4ToV5(Database db) async {
    await _createPdfPackageTable(db);
  }

  /// v5 -> v6：记下这份 PDF 当初有没有加密码
  ///
  /// 老记录不知道当时加没加，统一标成 unknown；第一次分享会重新生成一次，
  /// 之后就能正常复用了。
  static Future<void> _migrateV5ToV6(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(pdf_package)');
    final hasPasswordSig = columns.any((c) => c['name'] == 'password_sig');
    if (!hasPasswordSig) {
      await db.execute(
        "ALTER TABLE pdf_package ADD COLUMN password_sig TEXT NOT NULL DEFAULT 'unknown'",
      );
    }
  }

  static Future<void> _createPdfPackageTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pdf_package (
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        source       TEXT NOT NULL DEFAULT 'jm',
        album_id     TEXT NOT NULL,
        title        TEXT NOT NULL DEFAULT '',
        chapter_key  TEXT NOT NULL,
        file_path    TEXT NOT NULL,
        page_count   INTEGER NOT NULL DEFAULT 0,
        size_bytes   INTEGER NOT NULL DEFAULT 0,
        password_sig TEXT NOT NULL DEFAULT '',
        created_at   INTEGER NOT NULL DEFAULT 0,
        UNIQUE(source, album_id, chapter_key)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pdf_package_album '
      'ON pdf_package(source, album_id)',
    );
  }

  /// v1 -> v2：加 source 列、主键改复合。老数据全部归到 jm 源，不丢书。
  static Future<void> _migrateV1ToV2(Database db) async {
    await db.execute('ALTER TABLE bookshelf RENAME TO bookshelf_v1');
    await db.execute('ALTER TABLE download_task RENAME TO download_task_v1');
    await db.execute('ALTER TABLE subscription RENAME TO subscription_v1');
    await db.execute('DROP INDEX IF EXISTS idx_task_chapter');

    await _createTables(db);

    await db.execute('''
      INSERT INTO bookshelf (source, album_id, title, author, cover_url, tags,
                             chapter_count, downloaded, root_path, last_chapter,
                             last_page, last_read_at, created_at)
      SELECT 'jm', album_id, title, author, cover_url, tags, chapter_count,
             downloaded, root_path, last_chapter, last_page, last_read_at,
             created_at
      FROM bookshelf_v1
    ''');
    await db.execute('''
      INSERT INTO download_task (id, source, album_id, album_title, chapter_id,
                                 chapter_index, chapter_title, status, done,
                                 total, failed, error, created_at, updated_at)
      SELECT id, 'jm', album_id, album_title, chapter_id, chapter_index,
             chapter_title, status, done, total, failed, error, created_at,
             updated_at
      FROM download_task_v1
    ''');
    await db.execute('''
      INSERT INTO subscription (source, album_id, title, author, known_chapters,
                                last_check_at, created_at)
      SELECT 'jm', album_id, title, author, known_chapters, last_check_at,
             created_at
      FROM subscription_v1
    ''');

    await db.execute('DROP TABLE bookshelf_v1');
    await db.execute('DROP TABLE download_task_v1');
    await db.execute('DROP TABLE subscription_v1');
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

/// 书架条目
class BookshelfItem {
  const BookshelfItem({
    required this.source,
    required this.albumId,
    required this.title,
    required this.author,
    required this.coverUrl,
    required this.tags,
    required this.chapterCount,
    required this.downloaded,
    required this.rootPath,
    required this.lastChapter,
    required this.lastPage,
    required this.lastReadAt,
    required this.createdAt,
  });

  final String source;
  final String albumId;
  final String title;
  final String author;
  final String coverUrl;
  final String tags;
  final int chapterCount;
  final int downloaded;
  final String rootPath;
  final int lastChapter;
  final int lastPage;
  final int lastReadAt;
  final int createdAt;

  SourceId get sid => SourceId(source, albumId);

  double get progress =>
      chapterCount == 0 ? 0 : (downloaded / chapterCount).clamp(0, 1);

  factory BookshelfItem.fromRow(Map<String, Object?> row) => BookshelfItem(
    source: row['source'] as String? ?? 'jm',
    albumId: row['album_id'] as String,
    title: row['title'] as String? ?? '',
    author: row['author'] as String? ?? '',
    coverUrl: row['cover_url'] as String? ?? '',
    tags: row['tags'] as String? ?? '',
    chapterCount: row['chapter_count'] as int? ?? 0,
    downloaded: row['downloaded'] as int? ?? 0,
    rootPath: row['root_path'] as String? ?? '',
    lastChapter: row['last_chapter'] as int? ?? 1,
    lastPage: row['last_page'] as int? ?? 1,
    lastReadAt: row['last_read_at'] as int? ?? 0,
    createdAt: row['created_at'] as int? ?? 0,
  );
}

/// 一份已经生成好的本地 PDF
class PdfPackageItem {
  const PdfPackageItem({
    required this.id,
    required this.source,
    required this.albumId,
    required this.title,
    required this.chapters,
    required this.filePath,
    required this.pageCount,
    required this.sizeBytes,
    required this.passwordSig,
    required this.createdAt,
  });

  final int id;
  final String source;
  final String albumId;
  final String title;

  /// 这份 PDF 包含的章节序号，升序
  final List<int> chapters;
  final String filePath;
  final int pageCount;
  final int sizeBytes;

  /// 生成时密码配置的指纹，空字符串表示没加密码
  final String passwordSig;
  final int createdAt;

  SourceId get sid => SourceId(source, albumId);

  /// 章节组合的唯一键，用来判断同一次选择是不是已经打包过
  String get chapterKey => ([...chapters]..sort()).join(',');

  factory PdfPackageItem.fromRow(Map<String, Object?> row) {
    final chapters =
        (row['chapter_key'] as String? ?? '')
            .split(',')
            .where((value) => value.trim().isNotEmpty)
            .map(int.tryParse)
            .whereType<int>()
            .toList()
          ..sort();
    return PdfPackageItem(
      id: row['id'] as int,
      source: row['source'] as String? ?? 'jm',
      albumId: row['album_id'] as String,
      title: row['title'] as String? ?? '',
      chapters: chapters,
      filePath: row['file_path'] as String? ?? '',
      pageCount: row['page_count'] as int? ?? 0,
      sizeBytes: row['size_bytes'] as int? ?? 0,
      passwordSig: row['password_sig'] as String? ?? '',
      createdAt: row['created_at'] as int? ?? 0,
    );
  }
}

/// 下载任务状态
enum DownloadStatus { pending, running, paused, done, failed }

extension DownloadStatusX on DownloadStatus {
  static DownloadStatus parse(String value) => DownloadStatus.values.firstWhere(
    (e) => e.name == value,
    orElse: () => DownloadStatus.pending,
  );
}

/// 下载任务
class DownloadTask {
  const DownloadTask({
    required this.id,
    this.source = 'jm',
    required this.albumId,
    required this.albumTitle,
    required this.chapterId,
    required this.chapterIndex,
    required this.chapterTitle,
    required this.status,
    required this.done,
    required this.total,
    required this.failed,
    required this.error,
    this.dirPath = '',
    this.hidden = false,
  });

  final int id;
  final String source;
  final String albumId;
  final String albumTitle;
  final String chapterId;
  final int chapterIndex;
  final String chapterTitle;
  final DownloadStatus status;
  final int done;
  final int total;
  final int failed;
  final String error;

  /// 这一章实际落盘的目录
  ///
  /// 有了它，「已下载」就不用靠猜路径——重装应用、换下载目录、权限变化之后
  /// 都还能把书认回来。
  final String dirPath;

  /// 已经从下载列表里清掉、但记录仍然保留（用来记住这一章已经下过）
  final bool hidden;

  SourceId get sid => SourceId(source, albumId);

  double get progress => total == 0 ? 0 : (done / total).clamp(0, 1);

  DownloadTask copyWith({
    DownloadStatus? status,
    int? done,
    int? total,
    int? failed,
    String? error,
    String? dirPath,
    bool? hidden,
  }) => DownloadTask(
    id: id,
    source: source,
    albumId: albumId,
    albumTitle: albumTitle,
    chapterId: chapterId,
    chapterIndex: chapterIndex,
    chapterTitle: chapterTitle,
    status: status ?? this.status,
    done: done ?? this.done,
    total: total ?? this.total,
    failed: failed ?? this.failed,
    error: error ?? this.error,
    dirPath: dirPath ?? this.dirPath,
    hidden: hidden ?? this.hidden,
  );

  factory DownloadTask.fromRow(Map<String, Object?> row) => DownloadTask(
    id: row['id'] as int,
    source: row['source'] as String? ?? 'jm',
    albumId: row['album_id'] as String,
    albumTitle: row['album_title'] as String? ?? '',
    chapterId: row['chapter_id'] as String,
    chapterIndex: row['chapter_index'] as int? ?? 1,
    chapterTitle: row['chapter_title'] as String? ?? '',
    status: DownloadStatusX.parse(row['status'] as String? ?? 'pending'),
    done: row['done'] as int? ?? 0,
    total: row['total'] as int? ?? 0,
    failed: row['failed'] as int? ?? 0,
    error: row['error'] as String? ?? '',
    dirPath: row['dir_path'] as String? ?? '',
    hidden: (row['hidden'] as int? ?? 0) != 0,
  );
}

/// 书架分类
class ShelfCategory {
  const ShelfCategory({
    required this.id,
    required this.name,
    required this.sort,
  });

  final int id;
  final String name;
  final int sort;

  factory ShelfCategory.fromRow(Map<String, Object?> row) => ShelfCategory(
    id: row['id'] as int,
    name: row['name'] as String? ?? '',
    sort: row['sort'] as int? ?? 0,
  );
}

/// 追更订阅
class SubscriptionItem {
  const SubscriptionItem({
    this.source = 'jm',
    required this.albumId,
    required this.title,
    required this.author,
    required this.knownChapters,
    required this.lastCheckAt,
  });

  final String source;
  final String albumId;
  final String title;
  final String author;
  final int knownChapters;
  final int lastCheckAt;

  SourceId get sid => SourceId(source, albumId);

  factory SubscriptionItem.fromRow(Map<String, Object?> row) =>
      SubscriptionItem(
        source: row['source'] as String? ?? 'jm',
        albumId: row['album_id'] as String,
        title: row['title'] as String? ?? '',
        author: row['author'] as String? ?? '',
        knownChapters: row['known_chapters'] as int? ?? 0,
        lastCheckAt: row['last_check_at'] as int? ?? 0,
      );
}

/// 数据访问
class AppDao {
  AppDao(this._db);

  final AppDatabase _db;

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  // ==================== 书架 ====================

  Future<void> upsertBookshelf({
    required SourceId sid,
    required String title,
    required String author,
    required String coverUrl,
    required String tags,
    required int chapterCount,
    required int downloaded,
    required String rootPath,
  }) async {
    final db = await _db.database;
    final existing = await db.query(
      'bookshelf',
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
      limit: 1,
    );

    // 已存在时只更新元信息，避免覆盖阅读进度（last_chapter / last_page）
    if (existing.isNotEmpty) {
      await db.update(
        'bookshelf',
        {
          'title': title,
          'author': author,
          'cover_url': coverUrl,
          'tags': tags,
          'chapter_count': chapterCount,
          'root_path': rootPath,
        },
        where: 'source = ? AND album_id = ?',
        whereArgs: [sid.source, sid.id],
      );
      return;
    }

    await db.insert('bookshelf', {
      'source': sid.source,
      'album_id': sid.id,
      'title': title,
      'author': author,
      'cover_url': coverUrl,
      'tags': tags,
      'chapter_count': chapterCount,
      'downloaded': downloaded,
      'root_path': rootPath,
      'created_at': _now(),
    });
  }

  Future<List<BookshelfItem>> listBookshelf() async {
    final db = await _db.database;
    final rows = await db.query(
      'bookshelf',
      orderBy: 'last_read_at DESC, created_at DESC',
    );
    return rows.map(BookshelfItem.fromRow).toList();
  }

  Future<BookshelfItem?> getBookshelf(SourceId sid) async {
    final db = await _db.database;
    final rows = await db.query(
      'bookshelf',
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
      limit: 1,
    );
    return rows.isEmpty ? null : BookshelfItem.fromRow(rows.first);
  }

  Future<void> updateDownloaded(SourceId sid, int downloaded) async {
    final db = await _db.database;
    await db.update(
      'bookshelf',
      {'downloaded': downloaded},
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
    );
  }

  Future<void> updateReadProgress(
    SourceId sid,
    int chapterIndex,
    int page,
  ) async {
    final db = await _db.database;
    await db.update(
      'bookshelf',
      {'last_chapter': chapterIndex, 'last_page': page, 'last_read_at': _now()},
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
    );
  }

  Future<void> removeBookshelf(SourceId sid) async {
    final db = await _db.database;
    await db.delete(
      'bookshelf',
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
    );
  }

  // ==================== 下载任务 ====================

  Future<int> upsertTask(DownloadTask task) async {
    final db = await _db.database;
    final existing = await db.query(
      'download_task',
      where: 'source = ? AND album_id = ? AND chapter_id = ?',
      whereArgs: [task.source, task.albumId, task.chapterId],
      limit: 1,
    );
    final now = _now();
    if (existing.isNotEmpty) {
      final id = existing.first['id'] as int;
      await db.update(
        'download_task',
        _taskProgress(task, now),
        where: 'id = ?',
        whereArgs: [id],
      );
      return id;
    }
    return db.insert('download_task', {
      'source': task.source,
      'album_id': task.albumId,
      'album_title': task.albumTitle,
      'chapter_id': task.chapterId,
      'chapter_index': task.chapterIndex,
      'chapter_title': task.chapterTitle,
      'status': task.status.name,
      'done': task.done,
      'total': task.total,
      'failed': task.failed,
      'error': task.error,
      'dir_path': task.dirPath,
      'hidden': task.hidden ? 1 : 0,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// 重扫只补没有任务记录的章节，进度、预期页数和失败原因以原记录为准。
  Future<void> addScannedTaskIfMissing(DownloadTask task) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final existing = await txn.query(
        'download_task',
        columns: ['id'],
        where: 'source = ? AND album_id = ? AND chapter_index = ?',
        whereArgs: [task.source, task.albumId, task.chapterIndex],
        limit: 1,
      );
      if (existing.isNotEmpty) return;
      final now = _now();
      await txn.insert('download_task', {
        'source': task.source,
        'album_id': task.albumId,
        'album_title': task.albumTitle,
        'chapter_id': task.chapterId,
        'chapter_index': task.chapterIndex,
        'chapter_title': task.chapterTitle,
        'status': task.status.name,
        'done': task.done,
        'total': task.total,
        'dir_path': task.dirPath,
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
  }

  Future<void> saveTaskProgress(DownloadTask task) async {
    final db = await _db.database;
    await db.update(
      'download_task',
      _taskProgress(task, _now()),
      where: 'id = ?',
      whereArgs: [task.id],
    );
  }

  Map<String, Object?> _taskProgress(DownloadTask task, int now) => {
    'status': task.status.name,
    'done': task.done,
    'total': task.total,
    'failed': task.failed,
    'error': task.error,
    'dir_path': task.dirPath,
    'updated_at': now,
  };

  /// 旧版把有缺页的任务标成了已完成，恢复仍有失败数据的任务。
  Future<void> recoverIncompleteTasks() async {
    final db = await _db.database;
    const incomplete = "status = 'done' AND (failed > 0 OR done < total)";
    await db.transaction((txn) async {
      await txn.execute('''
        UPDATE bookshelf
        SET downloaded = (
          SELECT COUNT(DISTINCT chapter_index)
          FROM download_task AS d
          WHERE d.source = bookshelf.source AND d.album_id = bookshelf.album_id
          AND d.status = 'done' AND d.failed = 0 AND d.done >= d.total
        )
        WHERE EXISTS (
          SELECT 1 FROM download_task AS d
          WHERE d.source = bookshelf.source AND d.album_id = bookshelf.album_id
          AND $incomplete
        )
      ''');
      await txn.rawUpdate('''
        UPDATE download_task
        SET status = 'failed', hidden = 0,
            error = '缺少 ' || MAX(1, total - done + failed) || ' 张图片，可以重试补齐'
        WHERE $incomplete
      ''');
    });
  }

  Future<List<DownloadTask>> listTasks() async {
    final db = await _db.database;
    final rows = await db.query('download_task', orderBy: 'created_at DESC');
    return rows.map(DownloadTask.fromRow).toList();
  }

  Future<void> deleteTask(int id) async {
    final db = await _db.database;
    await db.delete('download_task', where: 'id = ?', whereArgs: [id]);
  }

  /// 把「已完成」的任务从下载列表里藏起来（记录保留，文件不动）
  Future<int> hideFinishedTasks() async {
    final db = await _db.database;
    return db.update(
      'download_task',
      {'hidden': 1},
      where: 'status = ? AND hidden = 0',
      whereArgs: [DownloadStatus.done.name],
    );
  }

  /// 重新下载时把任务重新摆回下载列表
  Future<void> setTaskHidden(int id, bool hidden) async {
    final db = await _db.database;
    await db.update(
      'download_task',
      {'hidden': hidden ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteTasksByAlbum(SourceId sid) async {
    final db = await _db.database;
    await db.delete(
      'download_task',
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
    );
  }

  /// 记下这一章实际落盘的目录
  Future<void> updateTaskDir(int id, String dirPath) async {
    final db = await _db.database;
    await db.update(
      'download_task',
      {'dir_path': dirPath},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 某本书里所有「已下载」章节的落盘目录（用于界面判断本地有没有内容）
  Future<List<String>> downloadedDirsOf(SourceId sid) async {
    final db = await _db.database;
    final rows = await db.query(
      'download_task',
      columns: ['dir_path'],
      where: 'source = ? AND album_id = ? AND status = ? AND dir_path != ?',
      whereArgs: [sid.source, sid.id, DownloadStatus.done.name, ''],
    );
    return rows.map((e) => e['dir_path'] as String).toList();
  }

  /// 数据库里记过的「章节序号 -> 实际落盘目录」
  ///
  /// 下载目录被改过（换目录、后来才授存储权限）之后，按当前目录拼出来的
  /// 路径会指向空地方，靠这份记录才能把以前下好的书找回来。
  Future<Map<int, String>> recordedChapterDirs(SourceId sid) async {
    final db = await _db.database;
    final rows = await db.query(
      'download_task',
      columns: ['chapter_index', 'dir_path'],
      where: 'source = ? AND album_id = ? AND dir_path != ?',
      whereArgs: [sid.source, sid.id, ''],
    );
    final out = <int, String>{};
    for (final row in rows) {
      final index = row['chapter_index'] as int? ?? 0;
      final dir = (row['dir_path'] as String? ?? '').trim();
      if (index <= 0 || dir.isEmpty) continue;
      out[index] = dir;
    }
    return out;
  }

  /// 应用启动时把残留的 running 状态重置，避免界面卡在「下载中」
  Future<void> resetRunningTasks() async {
    final db = await _db.database;
    await db.update(
      'download_task',
      {'status': DownloadStatus.paused.name},
      where: 'status = ?',
      whereArgs: [DownloadStatus.running.name],
    );
  }

  // ==================== 订阅 ====================

  Future<void> upsertSubscription({
    required SourceId sid,
    required String title,
    required String author,
    required int knownChapters,
  }) async {
    final db = await _db.database;
    final existing = await db.query(
      'subscription',
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      await db.update(
        'subscription',
        {
          'title': title,
          'author': author,
          'known_chapters': knownChapters,
          'last_check_at': _now(),
        },
        where: 'source = ? AND album_id = ?',
        whereArgs: [sid.source, sid.id],
      );
      return;
    }
    await db.insert('subscription', {
      'source': sid.source,
      'album_id': sid.id,
      'title': title,
      'author': author,
      'known_chapters': knownChapters,
      'last_check_at': _now(),
      'created_at': _now(),
    });
  }

  Future<List<SubscriptionItem>> listSubscriptions() async {
    final db = await _db.database;
    final rows = await db.query('subscription', orderBy: 'created_at DESC');
    return rows.map(SubscriptionItem.fromRow).toList();
  }

  Future<void> updateSubscriptionCheck(SourceId sid, int knownChapters) async {
    final db = await _db.database;
    await db.update(
      'subscription',
      {'known_chapters': knownChapters, 'last_check_at': _now()},
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
    );
  }

  Future<void> removeSubscription(SourceId sid) async {
    final db = await _db.database;
    await db.delete(
      'subscription',
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
    );
  }

  // ==================== 本地 PDF ====================

  Future<PdfPackageItem?> findPdfPackage(
    SourceId sid,
    List<int> chapters, {
    String? passwordSig,
  }) async {
    final key = ([...chapters]..sort()).join(',');
    if (key.isEmpty) return null;
    final db = await _db.database;
    final rows = await db.query(
      'pdf_package',
      where: 'source = ? AND album_id = ? AND chapter_key = ?',
      whereArgs: [sid.source, sid.id, key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final item = PdfPackageItem.fromRow(rows.first);
    if (passwordSig != null && item.passwordSig != passwordSig) return null;
    return item;
  }

  Future<PdfPackageItem> upsertPdfPackage({
    required SourceId sid,
    required String title,
    required List<int> chapters,
    required String filePath,
    required int pageCount,
    required int sizeBytes,
    required String passwordSig,
  }) async {
    final sorted = [...chapters]..sort();
    final key = sorted.join(',');
    final db = await _db.database;
    final values = {
      'source': sid.source,
      'album_id': sid.id,
      'title': title,
      'chapter_key': key,
      'file_path': filePath,
      'page_count': pageCount,
      'size_bytes': sizeBytes,
      'password_sig': passwordSig,
      'created_at': _now(),
    };
    final existing = await db.query(
      'pdf_package',
      columns: ['id'],
      where: 'source = ? AND album_id = ? AND chapter_key = ?',
      whereArgs: [sid.source, sid.id, key],
      limit: 1,
    );

    if (existing.isNotEmpty) {
      final id = existing.first['id'] as int;
      await db.update('pdf_package', values, where: 'id = ?', whereArgs: [id]);
      return PdfPackageItem(
        id: id,
        source: sid.source,
        albumId: sid.id,
        title: title,
        chapters: sorted,
        filePath: filePath,
        pageCount: pageCount,
        sizeBytes: sizeBytes,
        passwordSig: passwordSig,
        createdAt: values['created_at'] as int,
      );
    }

    final id = await db.insert('pdf_package', values);
    return PdfPackageItem(
      id: id,
      source: sid.source,
      albumId: sid.id,
      title: title,
      chapters: sorted,
      filePath: filePath,
      pageCount: pageCount,
      sizeBytes: sizeBytes,
      passwordSig: passwordSig,
      createdAt: values['created_at'] as int,
    );
  }

  Future<List<PdfPackageItem>> listPdfPackages() async {
    final db = await _db.database;
    final rows = await db.query('pdf_package', orderBy: 'created_at DESC');
    return rows.map(PdfPackageItem.fromRow).toList();
  }

  Future<List<PdfPackageItem>> listPdfPackagesByAlbum(SourceId sid) async {
    final db = await _db.database;
    final rows = await db.query(
      'pdf_package',
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
      orderBy: 'created_at DESC',
    );
    return rows.map(PdfPackageItem.fromRow).toList();
  }

  /// 旧版可能让多个章节组合指向同一个文件。内容无法确认时保留文件，
  /// 清空所有冲突记录的路径，后续重新生成时再填上各自的路径。
  Future<int> invalidateSharedPdfPaths() async {
    final db = await _db.database;
    return db.rawUpdate('''
      UPDATE pdf_package SET file_path = ''
      WHERE file_path IN (
        SELECT file_path FROM pdf_package WHERE file_path != ''
        GROUP BY file_path HAVING COUNT(*) > 1
      )
    ''');
  }

  Future<void> deletePdfPackage(int id) async {
    final db = await _db.database;
    await db.delete('pdf_package', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== 书架分类 ====================

  Future<List<ShelfCategory>> listCategories() async {
    final db = await _db.database;
    final rows = await db.query('category', orderBy: 'sort ASC, id ASC');
    return rows.map(ShelfCategory.fromRow).toList();
  }

  /// 新建分类；重名时直接返回已有分类的 id，不报错
  Future<int> createCategory(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 0;
    final db = await _db.database;
    final existing = await db.query(
      'category',
      columns: ['id'],
      where: 'name = ?',
      whereArgs: [trimmed],
      limit: 1,
    );
    if (existing.isNotEmpty) return existing.first['id'] as int;
    return db.insert('category', {
      'name': trimmed,
      'sort': _now(),
      'created_at': _now(),
    });
  }

  Future<void> renameCategory(int id, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final db = await _db.database;
    await db.update(
      'category',
      {'name': trimmed},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 删分类只删分类本身，书还在书架上，不会跟着没
  Future<void> deleteCategory(int id) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.delete(
        'album_category',
        where: 'category_id = ?',
        whereArgs: [id],
      );
      await txn.delete('category', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<List<int>> categoryIdsOf(SourceId sid) async {
    final db = await _db.database;
    final rows = await db.query(
      'album_category',
      columns: ['category_id'],
      where: 'source = ? AND album_id = ?',
      whereArgs: [sid.source, sid.id],
    );
    return rows.map((e) => e['category_id'] as int).toList();
  }

  /// 覆盖式设置某个本子的分类
  Future<void> setCategoriesOf(SourceId sid, List<int> categoryIds) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.delete(
        'album_category',
        where: 'source = ? AND album_id = ?',
        whereArgs: [sid.source, sid.id],
      );
      for (final id in categoryIds) {
        await txn.insert('album_category', {
          'source': sid.source,
          'album_id': sid.id,
          'category_id': id,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
  }

  /// 每个分类下的本子数量
  Future<Map<int, int>> categoryCounts() async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      'SELECT category_id, COUNT(*) AS n FROM album_category '
      'GROUP BY category_id',
    );
    return {
      for (final row in rows)
        row['category_id'] as int: (row['n'] as int?) ?? 0,
    };
  }

  /// 分类 id -> 该分类下所有本子的 key（形如 `jm:1474516`）
  ///
  /// 一次取全表，书架页按分类筛选时就不用反复查库了。
  Future<Map<int, Set<String>>> albumKeysByCategory() async {
    final db = await _db.database;
    final rows = await db.query('album_category');
    final out = <int, Set<String>>{};
    for (final row in rows) {
      final id = row['category_id'] as int;
      final key = '${row['source']}:${row['album_id']}';
      (out[id] ??= <String>{}).add(key);
    }
    return out;
  }

  /// 按分类筛选书架；[categoryId] 为 null 表示全部
  Future<List<BookshelfItem>> listBookshelfByCategory(int? categoryId) async {
    if (categoryId == null) return listBookshelf();
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      SELECT b.* FROM bookshelf b
      INNER JOIN album_category ac
        ON ac.source = b.source AND ac.album_id = b.album_id
      WHERE ac.category_id = ?
      ORDER BY b.last_read_at DESC, b.created_at DESC
    ''',
      [categoryId],
    );
    return rows.map(BookshelfItem.fromRow).toList();
  }
}
