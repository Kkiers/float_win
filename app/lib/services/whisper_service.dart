import 'bridge.dart';

/// Offline speech recognition through whisper.cpp, executed by the Electron
/// main process (`whisper-cli.exe`, model bundled in `engine/models`).
class WhisperService {
  bool _loaded = false;

  bool get isLoaded => _loaded;

  Future<bool> loadModel({String? modelPath}) async {
    try {
      final r = await Bridge.callMap('whisperStatus');
      _loaded = r['ready'] == true;
      return _loaded;
    } catch (_) {
      _loaded = false;
      return false;
    }
  }

  /// Transcribe a 16 kHz mono WAV file. Returns the recognized text.
  Future<String> transcribeFile(String filePath,
      {String language = 'zh'}) async {
    if (!_loaded) return '';
    try {
      final r = await Bridge.callMap('whisperTranscribe', {
        'path': filePath,
        'language': language,
      });
      return (r['text'] as String?)?.trim() ?? '';
    } catch (e) {
      return '';
    }
  }

  Future<void> free() async {
    _loaded = false;
  }
}
