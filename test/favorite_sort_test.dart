import 'package:flutter_test/flutter_test.dart';
import 'package:float/models/capture_item.dart';
import 'package:float/services/favorite_sort.dart';

void main() {
  test('收藏清单可以按生成时间或收藏时间倒序排列', () {
    final capturedLater = CaptureItem(
      id: 1,
      content: '后来生成、先收藏',
      capturedAt: DateTime(2026, 10, 26),
      favoriteAt: DateTime(2026, 10, 20),
    );
    final capturedEarlier = CaptureItem(
      id: 2,
      content: '先生成、后收藏',
      capturedAt: DateTime(2026, 10, 1),
      favoriteAt: DateTime(2026, 10, 25),
    );

    final byCapture = sortFavoriteItems(
      [capturedEarlier, capturedLater],
      FavoriteListSort.capturedAt,
    );
    final byFavorite = sortFavoriteItems(
      [capturedLater, capturedEarlier],
      FavoriteListSort.favoritedAt,
    );

    expect(byCapture.map((item) => item.id), [1, 2]);
    expect(byFavorite.map((item) => item.id), [2, 1]);
  });

  test('缺少收藏时间时按生成时间回退，旧数据仍可排序', () {
    final withFavorite = CaptureItem(
      id: 1,
      content: '有收藏时间',
      capturedAt: DateTime(2026, 10, 1),
      favoriteAt: DateTime(2026, 10, 3),
    );
    final withoutFavorite = CaptureItem(
      id: 2,
      content: '旧收藏',
      capturedAt: DateTime(2026, 10, 2),
    );

    final sorted = sortFavoriteItems(
      [withFavorite, withoutFavorite],
      FavoriteListSort.favoritedAt,
    );

    expect(sorted.map((item) => item.id), [1, 2]);
  });
}
