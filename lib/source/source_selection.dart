enum SourceGroup { doujin, manga }

final class SourceOption {
  const SourceOption({
    required this.key,
    required this.name,
    required this.group,
  });

  final String key;
  final String name;
  final SourceGroup group;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SourceOption &&
            other.key == key &&
            other.name == name &&
            other.group == group;
  }

  @override
  int get hashCode => Object.hash(key, name, group);

  @override
  String toString() => 'SourceOption($key, $name, $group)';
}

List<SourceOption> _buildCatalog(
  Map<String, String> doujinSources,
  Map<String, String> mangaSources,
) {
  final seenKeys = <String>{};
  final catalog = <SourceOption>[];

  void addGroup(Map<String, String> sources, SourceGroup group) {
    for (final entry in sources.entries) {
      if (entry.key.isEmpty || !seenKeys.add(entry.key)) {
        continue;
      }
      catalog.add(
        SourceOption(key: entry.key, name: entry.value, group: group),
      );
    }
  }

  // 先本子后漫画；跨组重复 key 以先出现的本子来源为准。
  addGroup(doujinSources, SourceGroup.doujin);
  addGroup(mangaSources, SourceGroup.manga);

  return List<SourceOption>.unmodifiable(catalog);
}

/// The sheet edits an immutable snapshot. Only the Done action commits it.
final class SourceSelection {
  SourceSelection._(this.sources, Set<String> keys)
    : _keys = Set.unmodifiable(keys);

  factory SourceSelection.fromSaved({
    required Map<String, String> doujinSources,
    required Map<String, String> mangaSources,
    required Iterable<String> savedKeys,
  }) {
    final sources = _buildCatalog(doujinSources, mangaSources);
    final all = sources.map((s) => s.key).toSet();
    final current = all.intersection(savedKeys.toSet());
    return SourceSelection._(sources, current.isEmpty ? all : current);
  }

  final List<SourceOption> sources;
  final Set<String> _keys;
  bool isSelected(String key) => _keys.contains(key);
  List<String> get selectedKeys => [
    for (final item in sources)
      if (isSelected(item.key)) item.key,
  ];
  List<String> toSavedKeys() => selectedKeys;

  SourceSelection toggle(String key) => setSelected(key, !_keys.contains(key));
  SourceSelection setSelected(String key, bool enabled) {
    if (!sources.any((s) => s.key == key) ||
        _keys.contains(key) == enabled ||
        (!enabled && _keys.length == 1)) {
      return this;
    }
    final next = {..._keys};
    if (enabled) {
      next.add(key);
    } else {
      next.remove(key);
    }
    return SourceSelection._(sources, next);
  }

  SourceSelection selectGroup(SourceGroup? group) {
    final next = <String>{
      for (final s in sources)
        if (group == null || s.group == group) s.key,
    };
    return next.isEmpty ? this : SourceSelection._(sources, next);
  }

  int selectedCount(SourceGroup group) =>
      sources.where((s) => s.group == group && isSelected(s.key)).length;
}
