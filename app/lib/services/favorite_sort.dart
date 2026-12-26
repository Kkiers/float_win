import '../models/capture_item.dart';

/// The two timelines offered by the favourite list.
enum FavoriteListSort { capturedAt, favoritedAt }

/// Returns a new list ordered newest-first by the selected timestamp.
List<CaptureItem> sortFavoriteItems(
  Iterable<CaptureItem> items,
  FavoriteListSort sort,
) {
  final sorted = List<CaptureItem>.of(items);
  sorted.sort((a, b) {
    final aTime = sort == FavoriteListSort.capturedAt
        ? a.capturedAt
        : (a.favoriteAt ?? a.capturedAt);
    final bTime = sort == FavoriteListSort.capturedAt
        ? b.capturedAt
        : (b.favoriteAt ?? b.capturedAt);
    final byTime = bTime.compareTo(aTime);
    if (byTime != 0) return byTime;
    return (b.id ?? -1).compareTo(a.id ?? -1);
  });
  return sorted;
}
