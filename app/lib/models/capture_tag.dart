/// A tag that can be attached to one or more captures.
///
/// Built-in tags use stable keys so AI suggestions and migrations never depend
/// on localised display names. Custom tags also receive a stable key.
class CaptureTag {
  const CaptureTag({
    this.id,
    required this.key,
    required this.name,
    required this.colorArgb,
    required this.sortOrder,
    this.isBuiltin = false,
    required this.createdAt,
  });

  final int? id;
  final String key;
  final String name;
  final int colorArgb;
  final int sortOrder;
  final bool isBuiltin;
  final DateTime createdAt;

  static final work = CaptureTag(
    key: 'work',
    name: '工作',
    colorArgb: 0xFF4E6EF2,
    sortOrder: 10,
    isBuiltin: true,
    createdAt: _epoch,
  );

  static final business = CaptureTag(
    key: 'business',
    name: '生意',
    colorArgb: 0xFFC4761A,
    sortOrder: 20,
    isBuiltin: true,
    createdAt: _epoch,
  );

  static final longTerm = CaptureTag(
    key: 'long_term',
    name: '长期规划',
    colorArgb: 0xFF7357D9,
    sortOrder: 30,
    isBuiltin: true,
    createdAt: _epoch,
  );

  static final other = CaptureTag(
    key: 'other',
    name: '其他',
    colorArgb: 0xFF64748B,
    sortOrder: 40,
    isBuiltin: true,
    createdAt: _epoch,
  );

  static final builtIns = [work, business, longTerm, other];

  static const List<int> customPalette = [
    0xFF2E8B8B,
    0xFFB24C63,
    0xFF5B7C3B,
    0xFF8A5A2B,
    0xFF3D6B9A,
    0xFF7B4C9A,
    0xFF9A6B00,
    0xFF52606D,
  ];

  static final DateTime _epoch = DateTime.utc(2026, 1, 1);

  CaptureTag copyWith({
    int? id,
    String? key,
    String? name,
    int? colorArgb,
    int? sortOrder,
    bool? isBuiltin,
    DateTime? createdAt,
  }) {
    return CaptureTag(
      id: id ?? this.id,
      key: key ?? this.key,
      name: name ?? this.name,
      colorArgb: colorArgb ?? this.colorArgb,
      sortOrder: sortOrder ?? this.sortOrder,
      isBuiltin: isBuiltin ?? this.isBuiltin,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'key': key,
      'name': name,
      'color_argb': colorArgb,
      'sort_order': sortOrder,
      'is_builtin': isBuiltin ? 1 : 0,
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

  factory CaptureTag.fromMap(Map<String, Object?> map) {
    return CaptureTag(
      id: map['id'] as int?,
      key: map['key'] as String,
      name: map['name'] as String,
      colorArgb: (map['color_argb'] as int?) ?? 0xFF64748B,
      sortOrder: (map['sort_order'] as int?) ?? 100,
      isBuiltin: ((map['is_builtin'] as int?) ?? 0) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as int?) ?? 0,
      ),
    );
  }
}
