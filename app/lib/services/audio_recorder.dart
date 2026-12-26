import 'bridge.dart';

/// Microphone capture is implemented in the Electron preload script using
/// WebAudio (16 kHz mono WAV). The file is written by the main process.
class AudioRecorder {
  Future<String> start() async {
    await Bridge.call('audioStart');
    return 'pending';
  }

  /// Stop recording. Returns the saved WAV file path.
  Future<String?> stop() async {
    final r = await Bridge.callMap('audioStop');
    final p = r['path'] as String?;
    return (p == null || p.isEmpty) ? null : p;
  }

  Future<bool> isRecording() async {
    final r = await Bridge.call('audioIsRecording');
    return r == true;
  }

  void dispose() {
    Bridge.call('audioCancel').catchError((_) => null);
  }
}
