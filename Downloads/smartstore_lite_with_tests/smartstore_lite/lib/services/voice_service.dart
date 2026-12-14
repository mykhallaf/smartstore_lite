import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

class VoiceCommandResult {
  final String rawText;
  final String action;
  final String query;

  const VoiceCommandResult({
    required this.rawText,
    required this.action,
    required this.query,
  });
}

class VoiceService extends ChangeNotifier {
  final FlutterTts _tts = FlutterTts();
  final SpeechToText _stt = SpeechToText();

  bool _isListening = false;
  bool _isSpeaking = false;
  String _lastTranscript = '';
  String _statusMessage = 'Ready';

  bool get isListening => _isListening;
  bool get isSpeaking => _isSpeaking;
  String get lastTranscript => _lastTranscript;
  String get statusMessage => _statusMessage;

  Future<void> initTts({String languageCode = 'en-US'}) async {
    await _tts.setLanguage(languageCode);
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);

    _tts.setStartHandler(() {
      _isSpeaking = true;
      notifyListeners();
    });

    _tts.setCompletionHandler(() {
      _isSpeaking = false;
      notifyListeners();
    });

    _tts.setErrorHandler((msg) {
      _isSpeaking = false;
      _statusMessage = 'TTS error: $msg';
      notifyListeners();
    });
  }

  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    await initTts();
    await _tts.stop();
    await _tts.speak(text);
  }

  Future<void> stopSpeaking() async {
    await _tts.stop();
    _isSpeaking = false;
    notifyListeners();
  }

  Future<void> startListening({
    required void Function(VoiceCommandResult result) onCommandParsed,
  }) async {
    final available = await _stt.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          _isListening = false;
          notifyListeners();
        }
      },
      onError: (error) {
        _isListening = false;
        _statusMessage = 'Mic error: ${error.errorMsg}';
        notifyListeners();
      },
    );

    if (!available) {
      _statusMessage = 'Speech recognition unavailable on this device.';
      notifyListeners();
      return;
    }

    _isListening = true;
    _statusMessage = 'Listening...';
    notifyListeners();

    await _stt.listen(
      listenOptions: SpeechListenOptions(
        listenFor: const Duration(seconds: 8),
        pauseFor: const Duration(seconds: 3),
      ),
      onResult: (result) {
        _lastTranscript = result.recognizedWords;
        notifyListeners();

        if (result.finalResult) {
          _isListening = false;
          _statusMessage = 'Heard: "$_lastTranscript"';
          notifyListeners();
          onCommandParsed(parseCommand(_lastTranscript));
        }
      },
    );
  }

  Future<void> stopListening() async {
    await _stt.stop();
    _isListening = false;
    _statusMessage = 'Stopped';
    notifyListeners();
  }

  VoiceCommandResult parseCommand(String transcript) {
    final lower = transcript.trim().toLowerCase();

    if (lower.startsWith('find ')) {
      return VoiceCommandResult(
        rawText: transcript,
        action: 'search',
        query: transcript.substring(5).trim(),
      );
    }

    if (lower.startsWith('search ')) {
      return VoiceCommandResult(
        rawText: transcript,
        action: 'search',
        query: transcript.substring(7).trim(),
      );
    }

    if (lower.startsWith('how many ')) {
      final cleaned = lower
          .replaceFirst('how many ', '')
          .replaceAll(' in the warehouse', '')
          .replaceAll(' in stock', '')
          .trim();
      return VoiceCommandResult(
        rawText: transcript,
        action: 'count',
        query: cleaned,
      );
    }

    return VoiceCommandResult(
      rawText: transcript,
      action: 'search',
      query: transcript.trim(),
    );
  }
}
