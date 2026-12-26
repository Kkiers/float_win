import 'dart:async';

import 'bridge.dart';

/// The floating orb window is a separate, always-on-top Electron window that
/// loads the same Flutter app with `?overlay=1`.
class OverlayManager {
  OverlayManager._();

  static const idleWindowSize = 44;
  static const menuWindowSize = 240;

  static Future<bool> hasOverlayPermission() async => true;

  static Future<bool> requestOverlayPermission() async => true;

  static Future<bool> isOverlayActive() async {
    try {
      final r = await _call('overlayIsActive');
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> showOrb() async {
    await _call('overlayShow');
  }

  static Future<void> closeOverlay() async {
    await _call('overlayClose');
  }

  static Future<void> setOrbIdle() async {
    await _call('overlayResize', {
      'width': idleWindowSize,
      'height': idleWindowSize,
      'drag': true,
      'focus': false,
    });
  }

  static Future<void> setOrbMenuSize() async {
    await _call('overlayResize', {
      'width': menuWindowSize,
      'height': menuWindowSize,
      'drag': false,
      'focus': false,
    });
  }

  static Future<void> setOrbCaptureMode() async {
    await _call('overlayResize',
        {'width': 300, 'height': 200, 'drag': true, 'focus': true});
  }

  static Future<void> setOrbVoiceMode() async {
    await _call('overlayResize',
        {'width': 300, 'height': 250, 'drag': true, 'focus': true});
  }

  static Future<bool> openAppSettings() async {
    try {
      await _call('openAppSettings');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Start / stop moving the orb window with the mouse. The Electron main
  /// process follows the real cursor while the drag is active.
  static Future<void> dragOrbStart() async {
    await _call('overlayDragStart');
  }

  static Future<void> dragOrbEnd() async {
    await _call('overlayDragEnd');
  }

  static Future<dynamic> _call(String method, [Object? arg]) {
    return Bridge.call(method, arg);
  }
}
