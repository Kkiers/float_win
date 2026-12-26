import 'capture_tag.dart';

class CaptureItem {
  const CaptureItem({
    this.id,
    required this.content,
    this.reaction,
    this.sourceHint,
    required this.capturedAt,
    this.tags = const [],
    this.favoriteAt,
    this.favoriteNote,
    this.tagStatus,
    this.tagGeneratedAt,
  });

  final int? id;
  final String content;
  final String? reaction;
  final String? sourceHint;
  final DateTime capturedAt;
  final List<CaptureTag> tags;
  final DateTime? favoriteAt;
  final String? favoriteNote;
  final String? tagStatus;
  final DateTime? tagGeneratedAt;

  bool get isFavorite => favoriteAt != null;

  CaptureItem copyWith({
    int? id,
    String? content,
    String? reaction,
    String? sourceHint,
    DateTime? capturedAt,
    List<CaptureTag>? tags,
    DateTime? favoriteAt,
    String? favoriteNote,
    String? tagStatus,
    DateTime? tagGeneratedAt,
  }) {
    return CaptureItem(
      id: id ?? this.id,
      content: content ?? this.content,
      reaction: reaction ?? this.reaction,
      sourceHint: sourceHint ?? this.sourceHint,
      capturedAt: capturedAt ?? this.capturedAt,
      tags: tags ?? this.tags,
      favoriteAt: favoriteAt ?? this.favoriteAt,
      favoriteNote: favoriteNote ?? this.favoriteNote,
      tagStatus: tagStatus ?? this.tagStatus,
      tagGeneratedAt: tagGeneratedAt ?? this.tagGeneratedAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'content': content,
      'reaction': reaction,
      'source_hint': sourceHint,
      'captured_at': capturedAt.millisecondsSinceEpoch,
      'favorite_at': favoriteAt?.millisecondsSinceEpoch,
      'favorite_note': favoriteNote,
      'tag_status': tagStatus,
      'tag_generated_at': tagGeneratedAt?.millisecondsSinceEpoch,
    };
  }

  factory CaptureItem.fromMap(Map<String, Object?> map) {
    return CaptureItem(
      id: map['id'] as int?,
      content: map['content'] as String,
      reaction: map['reaction'] as String?,
      sourceHint: map['source_hint'] as String?,
      capturedAt:
          DateTime.fromMillisecondsSinceEpoch(map['captured_at'] as int),
      favoriteAt: map['favorite_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(map['favorite_at'] as int),
      favoriteNote: map['favorite_note'] as String?,
      tagStatus: map['tag_status'] as String?,
      tagGeneratedAt: map['tag_generated_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(map['tag_generated_at'] as int),
    );
  }
}
