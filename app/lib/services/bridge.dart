import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

/// Calls into the Electron host: `window.dfloat.call(method, payload)`.
@JS('dfloat.call')
external JSPromise<JSString> _jsCall(JSString method, JSString payload);

class BridgeException implements Exception {
  const BridgeException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// JSON based bridge between the Flutter UI and the Electron main process.
///
/// Every call returns a JSON envelope from the host:
///   {"ok": true, "data": ...} or {"ok": false, "error": "..."}
class Bridge {
  Bridge._();

  static Future<dynamic> call(String method, [Object? arg]) async {
    final payload = arg == null ? '' : jsonEncode(arg);
    final raw = await _jsCall(method.toJS, payload.toJS).toDart;
    final text = raw.toDart;
    if (text.isEmpty) return null;
    final decoded = jsonDecode(text);
    if (decoded is Map && decoded['ok'] != true) {
      throw BridgeException('${decoded['error'] ?? '操作失败'}');
    }
    return decoded is Map ? decoded['data'] : decoded;
  }

  static Future<Map<String, dynamic>> callMap(String method,
      [Object? arg]) async {
    final r = await call(method, arg);
    return (r as Map).cast<String, dynamic>();
  }

  static Future<List<Map<String, dynamic>>> dbQuery(
      String sql, List<Object?> params) async {
    final r = await call('dbQuery', {'sql': sql, 'params': params});
    return (r as List)
        .map((e) => (e as Map).cast<String, dynamic>())
        .toList();
  }

  static Future<Map<String, dynamic>> dbRun(
      String sql, List<Object?> params) async {
    return callMap('dbRun', {'sql': sql, 'params': params});
  }
}
