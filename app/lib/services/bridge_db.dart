import 'bridge.dart';

/// Minimal sqflite-compatible API backed by the Electron bridge.
///
/// The desktop UI can therefore share the same storage implementation as the
/// Android app while actual SQL execution stays in desktop/db.js.
enum ConflictAlgorithm { rollback, abort, fail, ignore, replace }

class Sqflite {
  static int? firstIntValue(List<Map<String, Object?>> result) {
    if (result.isEmpty || result.first.isEmpty) return null;
    final value = result.first.values.first;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}

class Database {
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    final sql = StringBuffer('SELECT ');
    if (distinct == true) sql.write('DISTINCT ');
    sql.write(
      columns == null || columns.isEmpty ? '*' : columns.join(', '),
    );
    sql.write(' FROM $table');
    if (where != null && where.trim().isNotEmpty) sql.write(' WHERE $where');
    if (groupBy != null && groupBy.trim().isNotEmpty) {
      sql.write(' GROUP BY $groupBy');
    }
    if (having != null && having.trim().isNotEmpty) {
      sql.write(' HAVING $having');
    }
    if (orderBy != null && orderBy.trim().isNotEmpty) {
      sql.write(' ORDER BY $orderBy');
    }
    if (limit != null) {
      sql.write(' LIMIT $limit');
      if (offset != null) sql.write(' OFFSET $offset');
    }
    return rawQuery(sql.toString(), whereArgs);
  }

  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? args,
  ]) async {
    final rows = await Bridge.dbQuery(sql, args ?? const []);
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final columns = values.keys.toList(growable: false);
    final suffix = switch (conflictAlgorithm) {
      ConflictAlgorithm.ignore => ' OR IGNORE',
      ConflictAlgorithm.replace => ' OR REPLACE',
      _ => '',
    };
    final sql = 'INSERT$suffix INTO $table (${columns.join(', ')}) '
        'VALUES (${List.filled(columns.length, '?').join(', ')})';
    final result = await Bridge.dbRun(sql, values.values.toList());
    return (result['lastId'] as num?)?.toInt() ?? 0;
  }

  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final entries = values.entries.toList(growable: false);
    final assignments = entries.map((e) => '${e.key} = ?').join(', ');
    final suffix = where == null || where.trim().isEmpty ? '' : ' WHERE $where';
    final result = await Bridge.dbRun(
      'UPDATE $table SET $assignments$suffix',
      [...entries.map((e) => e.value), ...?whereArgs],
    );
    return (result['changes'] as num?)?.toInt() ?? 0;
  }

  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final suffix = where == null || where.trim().isEmpty ? '' : ' WHERE $where';
    final result = await Bridge.dbRun(
      'DELETE FROM $table$suffix',
      whereArgs ?? const [],
    );
    return (result['changes'] as num?)?.toInt() ?? 0;
  }

  Future<int> rawInsert(String sql, [List<Object?>? args]) async {
    final result = await Bridge.dbRun(sql, args ?? const []);
    return (result['lastId'] as num?)?.toInt() ?? 0;
  }

  Future<int> rawUpdate(String sql, [List<Object?>? args]) async {
    final result = await Bridge.dbRun(sql, args ?? const []);
    return (result['changes'] as num?)?.toInt() ?? 0;
  }

  Future<int> rawDelete(String sql, [List<Object?>? args]) async {
    final result = await Bridge.dbRun(sql, args ?? const []);
    return (result['changes'] as num?)?.toInt() ?? 0;
  }

  Future<void> execute(String sql, [List<Object?>? args]) async {
    await Bridge.dbRun(sql, args ?? const []);
  }

  /// Electron executes each statement immediately. Keeping this helper lets the
  /// shared storage code keep its existing transaction-shaped structure.
  Future<T> transaction<T>(Future<T> Function(Database txn) action) {
    return action(this);
  }
}
