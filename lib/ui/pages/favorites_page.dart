/// 收藏夹：JM 和哔咔各一栏，两边能同时登录，都会自己重登
///
/// 两个源的收藏接口完全不一样（JM 有收藏夹分组，哔咔只有一个总列表），
/// 所以没硬凑成一套，各自一个子页面，外面只负责切换。
library;

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;

import '../widgets/surfaces.dart';

import '../widgets/press_row.dart';

import '../../jm/jm_exception.dart';
import '../../jm/jm_models.dart';
import '../../source/comic_source.dart';
import '../../state/app_services.dart';
import '../widgets/album_cover.dart';
import 'detail_page.dart';

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  String _source = 'jm';

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _sourceBar(),
        Expanded(
          child: _source == 'jm'
              ? const _JmFavorites()
              : const _PicaFavorites(),
        ),
      ],
    );
  }

  Widget _sourceBar() {
    return Row(
      children: [
        const SizedBox(width: 8),
        for (final source in const {'jm': 'JM', 'pica': '哔咔'}.entries)
          Semantics(
            selected: _source == source.key,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: _source == source.key
                    ? Theme.of(context).colorScheme.tertiary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              onPressed: () => setState(() => _source = source.key),
              child: Text(
                source.value,
                style: TextStyle(
                  fontWeight: _source == source.key
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LoginPanel extends StatelessWidget {
  const _LoginPanel({
    required this.user,
    required this.password,
    required this.busy,
    required this.onLogin,
    required this.error,
    required this.isPica,
  });
  final TextEditingController user, password;
  final bool busy, isPica;
  final VoidCallback onLogin;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final service = isPica ? '哔咔' : 'JM';
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('登录 $service', style: t.textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                '登录后即可查看和管理收藏。',
                style: t.textTheme.bodyMedium?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              ContentGroup(
                inset: 50,
                children: [
                  TextField(
                    controller: user,
                    enabled: !busy,
                    keyboardType: isPica
                        ? TextInputType.emailAddress
                        : TextInputType.text,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 18,
                      ),
                      prefixIcon: Icon(
                        isPica
                            ? CupertinoIcons.envelope
                            : CupertinoIcons.person,
                        size: 20,
                      ),
                      hintText: isPica ? '注册邮箱' : '用户名',
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                  TextField(
                    controller: password,
                    obscureText: true,
                    enabled: !busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (!busy) onLogin();
                    },
                    decoration: const InputDecoration(
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 18,
                      ),
                      prefixIcon: Icon(CupertinoIcons.lock, size: 20),
                      hintText: '密码',
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: busy ? null : onLogin,
                child: Text(busy ? '登录中…' : '登录'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error!,
                    style: t.textTheme.bodyMedium?.copyWith(color: c.error),
                  ),
                ),
              const SizedBox(height: 14),
              Text('登录信息保存在本机，登录过期后会自动重新登录。', style: t.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== JM ====================

class _JmFavorites extends StatefulWidget {
  const _JmFavorites();

  @override
  State<_JmFavorites> createState() => _JmFavoritesState();
}

class _JmFavoritesState extends State<_JmFavorites> {
  final TextEditingController _user = TextEditingController();
  final TextEditingController _pass = TextEditingController();

  bool _loggingIn = false;
  String? _loginError;

  List<JmSearchItem> _items = const [];
  List<JmFavoriteFolder> _folders = const [];
  String _folderId = '0';
  int _page = 1;
  int _total = 0;
  bool _loading = false;
  String? _error;
  bool _sessionExpired = false;

  @override
  void initState() {
    super.initState();
    AppServices.I.account.addListener(_onAccountChanged);
    if (AppServices.I.account.value.isNotEmpty) _load();
  }

  @override
  void dispose() {
    AppServices.I.account.removeListener(_onAccountChanged);
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    setState(() {
      _items = const [];
      _folders = const [];
      _error = null;
      _sessionExpired = false;
    });
    if (AppServices.I.account.value.isNotEmpty) _load();
  }

  Future<void> _doLogin() async {
    setState(() {
      _loggingIn = true;
      _loginError = null;
    });
    try {
      await AppServices.I.login(_user.text, _pass.text);
      if (!mounted) return;
      _pass.clear();
      setState(() => _loggingIn = false);
      await _load();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loginError = e is JmException ? e.message : e.toString();
        _loggingIn = false;
      });
    }
  }

  Future<void> _logout() async {
    await AppServices.I.logout();
    if (!mounted) return;
    setState(() {
      _items = const [];
      _folders = const [];
      _sessionExpired = false;
    });
  }

  Future<void> _load({int page = 1, String? folderId}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final targetFolder = folderId ?? _folderId;
    try {
      final result = await AppServices.I.client.favoriteFolder(
        page: page,
        folderId: targetFolder,
      );
      if (!mounted) return;
      setState(() {
        _items = page == 1 ? result.items : [..._items, ...result.items];
        _folders = result.folders;
        _folderId = targetFolder;
        _total = result.total;
        _page = page;
        _loading = false;
        _sessionExpired = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (e is JmException && e.kind == JmErrorKind.unauthorized) {
          _sessionExpired = true;
          _error = '登录已失效，请重新登录';
        } else {
          _error = e is JmException ? e.friendlyMessage : e.toString();
        }
      });
    }
  }

  Future<void> _removeFavorite(JmSearchItem item) async {
    final confirmed = await _confirmRemove(context, item.name);
    if (confirmed != true || !mounted) return;

    try {
      await AppServices.I.client.setFavorite(item.id, want: false);
      if (!mounted) return;
      setState(() {
        _items = _items.where((e) => e.id != item.id).toList();
        _total = (_total - 1).clamp(0, _total);
      });
      _toast('已取消收藏');
    } on Exception catch (e) {
      if (!mounted) return;
      _toast(e is JmException ? e.message : '$e');
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppServices.I.account,
      builder: (context, account, _) {
        if (account.isEmpty) return _buildLogin();
        return _buildFavorites(account);
      },
    );
  }

  Widget _buildLogin() => _LoginPanel(
    user: _user,
    password: _pass,
    busy: _loggingIn,
    error: _loginError,
    onLogin: _doLogin,
    isPica: false,
  );

  Widget _buildFavorites(String account) {
    return Column(
      children: [
        _buildAccountBar(account),
        if (_folders.isNotEmpty) _buildFolderBar(),
        Expanded(child: _buildList()),
      ],
    );
  }

  Widget _buildAccountBar(String account) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        children: [
          Icon(
            Icons.account_circle,
            size: 20,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              account,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          if (_total > 0)
            Text(
              '共 $_total 本',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          TextButton(onPressed: _logout, child: const Text('退出')),
        ],
      ),
    );
  }

  Widget _buildFolderBar() {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: _folders
            .map(
              (f) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: Text(f.name.isEmpty ? '收藏夹 ${f.id}' : f.name),
                  selected: _folderId == f.id,
                  onSelected: (_) => _load(page: 1, folderId: f.id),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _buildList() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return _ErrorView(
        message: _error!,
        onRetry: _sessionExpired ? null : () => _load(),
        onLogout: _sessionExpired ? _logout : null,
      );
    }
    if (_items.isEmpty) {
      return const _EmptyView(text: '这个收藏夹还是空的');
    }

    return RefreshIndicator(
      onRefresh: () => _load(page: 1),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels >= n.metrics.maxScrollExtent - 400 &&
              !_loading &&
              _items.length < _total) {
            _load(page: _page + 1);
          }
          return false;
        },
        child: ListView.builder(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: _items.length + (_loading ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= _items.length) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final item = _items[index];
            return PressRow(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DetailPage(
                      sid: SourceId('jm', item.id),
                      title: item.name,
                    ),
                  ),
                ),
                onLongPress: () => _removeFavorite(item),
                leading: AlbumCover(
                  albumId: item.id,
                  coverUrl: AppServices.I.client.coverUrl(item.id),
                  show: AppServices.I.settings.value.showCoverInList,
                ),
                title: Text(
                  item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: item.author.isEmpty
                    ? null
                    : Text(
                        item.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: IconButton(
                  icon: Icon(
                    Icons.favorite_outline,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  tooltip: '取消收藏',
                  onPressed: () => _removeFavorite(item),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ==================== 哔咔 ====================

class _PicaFavorites extends StatefulWidget {
  const _PicaFavorites();

  @override
  State<_PicaFavorites> createState() => _PicaFavoritesState();
}

class _PicaFavoritesState extends State<_PicaFavorites> {
  final TextEditingController _mail = TextEditingController();
  final TextEditingController _pass = TextEditingController();

  bool _loggingIn = false;
  String? _loginError;

  List<ComicItem> _items = const [];
  int _page = 1;
  int _total = 0;
  bool _loading = false;
  String? _error;
  bool _sessionExpired = false;

  @override
  void initState() {
    super.initState();
    AppServices.I.picaAccount.addListener(_onAccountChanged);
    if (AppServices.I.picaAccount.value.isNotEmpty) _load();
  }

  @override
  void dispose() {
    AppServices.I.picaAccount.removeListener(_onAccountChanged);
    _mail.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    setState(() {
      _items = const [];
      _error = null;
      _sessionExpired = false;
    });
    if (AppServices.I.picaAccount.value.isNotEmpty) _load();
  }

  Future<void> _doLogin() async {
    setState(() {
      _loggingIn = true;
      _loginError = null;
    });
    try {
      await AppServices.I.picaLogin(_mail.text, _pass.text);
      if (!mounted) return;
      _pass.clear();
      setState(() => _loggingIn = false);
      await _load();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loginError = e is SourceException ? e.message : e.toString();
        _loggingIn = false;
      });
    }
  }

  Future<void> _logout() async {
    await AppServices.I.picaLogout();
    if (!mounted) return;
    setState(() {
      _items = const [];
      _sessionExpired = false;
    });
  }

  Future<void> _load({int page = 1}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await AppServices.I.pica.favorites(page: page);
      if (!mounted) return;
      setState(() {
        _items = page == 1 ? result.items : [..._items, ...result.items];
        _total = result.total;
        _page = page;
        _loading = false;
        _sessionExpired = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _sessionExpired = e is SourceException && e.needsLogin;
        _error = e is SourceException ? e.message : e.toString();
      });
    }
  }

  Future<void> _removeFavorite(ComicItem item) async {
    final confirmed = await _confirmRemove(context, item.title);
    if (confirmed != true || !mounted) return;

    try {
      await AppServices.I.pica.setFavorite(item.sid.id, want: false);
      if (!mounted) return;
      setState(() {
        _items = _items.where((e) => e.sid.id != item.sid.id).toList();
        _total = (_total - 1).clamp(0, _total);
      });
      _toast('已取消收藏');
    } on Exception catch (e) {
      if (!mounted) return;
      _toast(e is SourceException ? e.message : '$e');
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppServices.I.picaAccount,
      builder: (context, account, _) {
        if (account.isEmpty) return _buildLogin();
        return _buildFavorites(account);
      },
    );
  }

  Widget _buildLogin() => _LoginPanel(
    user: _mail,
    password: _pass,
    busy: _loggingIn,
    error: _loginError,
    onLogin: _doLogin,
    isPica: true,
  );

  Widget _buildFavorites(String account) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Icon(
                Icons.account_circle,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  account,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              if (_total > 0)
                Text(
                  '共 $_total 本',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              TextButton(onPressed: _logout, child: const Text('退出')),
            ],
          ),
        ),
        Expanded(child: _buildList()),
      ],
    );
  }

  Widget _buildList() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return _ErrorView(
        message: _error!,
        onRetry: _sessionExpired ? null : () => _load(),
        onLogout: _sessionExpired ? _logout : null,
      );
    }
    if (_items.isEmpty) {
      return const _EmptyView(text: '还没有收藏任何本子');
    }

    return RefreshIndicator(
      onRefresh: () => _load(page: 1),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels >= n.metrics.maxScrollExtent - 400 &&
              !_loading &&
              _items.length < _total) {
            _load(page: _page + 1);
          }
          return false;
        },
        child: ListView.builder(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: _items.length + (_loading ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= _items.length) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final item = _items[index];
            return PressRow(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        DetailPage(sid: item.sid, title: item.title),
                  ),
                ),
                onLongPress: () => _removeFavorite(item),
                leading: AlbumCover(
                  albumId: item.sid.id,
                  coverUrl: item.coverUrl,
                  httpHeaders: item.coverHeaders,
                  show: AppServices.I.settings.value.showCoverInList,
                ),
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: item.subtitle.isEmpty
                    ? null
                    : Text(
                        item.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: IconButton(
                  icon: Icon(
                    Icons.favorite_outline,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  tooltip: '取消收藏',
                  onPressed: () => _removeFavorite(item),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ==================== 公用小组件 ====================

/// 取消收藏前的确认框
Future<bool?> _confirmRemove(BuildContext context, String title) =>
    showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消收藏'),
        content: Text('把《$title》从收藏夹中移除？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );

class _EmptyView extends StatelessWidget {
  const _EmptyView({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.outline),
    ),
  );
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, this.onRetry, this.onLogout});

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onLogout;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            if (onRetry != null)
              FilledButton(onPressed: onRetry, child: const Text('重试')),
            if (onLogout != null)
              TextButton(onPressed: onLogout, child: const Text('退出当前账号')),
          ],
        ),
      ),
    );
  }
}
