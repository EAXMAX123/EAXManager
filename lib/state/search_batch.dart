import '../source/comic_source.dart';

/// Only append to the visible preview while other sites are outstanding, so
/// a late response never shifts a tile already under the user's pointer.
Future<({List<ComicSearchPage> pages, List<ComicItem> items})> searchBatch(
  List<ComicSource> sources,
  Future<ComicSearchPage> Function(ComicSource source) fetch, {
  void Function(List<ComicItem>)? onPreview,
}) async {
  final progressive =
      onPreview != null &&
      sources.length > 1 &&
      sources.any((s) => mangaSourceNames.containsKey(s.key));
  final preview = <ComicItem>[];
  final consumed = List.filled(sources.length, 0);
  var remaining = sources.length;
  final pages = await Future.wait([
    for (final (index, source) in sources.indexed)
      () async {
        final result = await fetch(source);
        remaining--;
        if (progressive &&
            remaining > 0 &&
            result.error == null &&
            result.items.isNotEmpty) {
          // Keep room near the top for slower sites.
          final first = result.items.take(3);
          consumed[index] = first.length;
          preview.addAll(first);
          onPreview(List.unmodifiable(preview));
        }
        return result;
      }(),
  ]);
  // Fill the rest in round-robin order, including the last source to finish.
  final items = [...preview];
  while (true) {
    final start = items.length;
    for (final (i, p) in pages.indexed) {
      if (p.error == null && consumed[i] < p.items.length) {
        items.add(p.items[consumed[i]++]);
      }
    }
    if (items.length == start) break;
  }
  return (pages: pages, items: items);
}
