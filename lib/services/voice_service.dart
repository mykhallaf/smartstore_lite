import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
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

  /// Set up once; the engines are reused for every request.
  Future<void>? _ttsReady;
  bool? _sttAvailable;

  /// Called when the current listening session fails or hears nothing.
  void Function(String message)? _onMessage;

  /// True once the current session has ended, so it reports only once.
  bool _sessionDone = true;

  bool get isListening => _isListening;
  bool get isSpeaking => _isSpeaking;
  String get lastTranscript => _lastTranscript;
  String get statusMessage => _statusMessage;

  Future<void> initTts({String languageCode = 'en-US'}) =>
      _ttsReady ??= _setUpTts(languageCode);

  Future<void> _setUpTts(String languageCode) async {
    await _tts.setLanguage(languageCode);
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    // speak() then returns when the sentence ends, not when it starts.
    await _tts.awaitSpeakCompletion(true);

    _tts.setStartHandler(() => _setSpeaking(true));
    _tts.setCompletionHandler(() => _setSpeaking(false));
    _tts.setCancelHandler(() => _setSpeaking(false));
    _tts.setErrorHandler((msg) {
      _statusMessage = 'Could not speak: $msg';
      _setSpeaking(false);
    });
  }

  void _setSpeaking(bool value) {
    _isSpeaking = value;
    notifyListeners();
  }

  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    // The microphone and the speaker would compete: stop listening first.
    if (_isListening) await stopListening();
    try {
      await initTts();
      await _tts.stop();
      _setSpeaking(true);
      await _tts.speak(text);
    } catch (e) {
      _statusMessage = 'Could not speak: $e';
      _setSpeaking(false);
    }
  }

  Future<void> stopSpeaking() async {
    await _tts.stop();
    _setSpeaking(false);
  }

  /// Listens for one command. [onCommandParsed] gets what was said;
  /// [onMessage] gets a sentence for the user when nothing usable was heard,
  /// the microphone failed, or speech recognition is unavailable.
  Future<void> startListening({
    required void Function(VoiceCommandResult result) onCommandParsed,
    void Function(String message)? onMessage,
  }) async {
    if (_isListening) return;
    if (_isSpeaking) await stopSpeaking();

    _onMessage = onMessage;
    try {
      _sttAvailable ??= await _stt.initialize(
        onStatus: _handleStatus,
        onError: _handleError,
      );
    } catch (_) {
      _sttAvailable = false;
    }

    if (_sttAvailable != true) {
      // Try again next time: the user may grant the permission later.
      _sttAvailable = null;
      _fail('Speech recognition is unavailable. '
          'Check the microphone permission.');
      return;
    }

    _sessionDone = false;
    _lastTranscript = '';
    _isListening = true;
    _statusMessage = 'Listening...';
    notifyListeners();

    try {
      await _stt.listen(
        listenOptions: SpeechListenOptions(
          listenFor: const Duration(seconds: 10),
          pauseFor: const Duration(seconds: 3),
          partialResults: true,
          cancelOnError: true,
        ),
        onResult: (result) {
          if (_sessionDone) return;
          _lastTranscript = result.recognizedWords;
          notifyListeners();
          if (!result.finalResult) return;

          final words = _lastTranscript.trim();
          if (words.isEmpty) {
            _fail("Didn't catch that. Tap the mic and try again.");
            return;
          }
          _sessionDone = true;
          _isListening = false;
          _statusMessage = 'Heard: "$words"';
          notifyListeners();
          onCommandParsed(parseCommand(words));
        },
      );
    } catch (e) {
      _fail('Could not start the microphone: $e');
    }
  }

  void _handleStatus(String status) {
    if (status != 'done' && status != 'notListening') return;
    if (!_isListening) return;
    _isListening = false;
    notifyListeners();
    // Ended without a final result and without an error: nothing was heard.
    Future.delayed(const Duration(milliseconds: 500), () {
      if (!_sessionDone && !_isListening) {
        _fail("Didn't catch that. Tap the mic and try again.");
      }
    });
  }

  void _handleError(SpeechRecognitionError error) {
    if (_sessionDone) return;
    _fail(_describe(error.errorMsg));
  }

  static String _describe(String code) {
    switch (code) {
      case 'error_no_match':
      case 'error_speech_timeout':
        return "Didn't catch that. Tap the mic and try again.";
      case 'error_permission':
      case 'error_insufficient_permissions':
        return 'Microphone permission is needed for voice commands.';
      case 'error_network':
      case 'error_network_timeout':
      case 'error_server':
      case 'error_server_disconnected':
        return 'Speech recognition needs a network connection.';
      case 'error_busy':
      case 'error_recognizer_busy':
        return 'The microphone is busy. Try again in a moment.';
      case 'error_audio_error':
        return 'Could not record audio from the microphone.';
      case 'error_language_not_supported':
      case 'error_language_unavailable':
        return 'Speech recognition does not support this language here.';
      default:
        return 'Voice command failed ($code).';
    }
  }

  /// Ends the session and tells the user why, once.
  void _fail(String message) {
    _sessionDone = true;
    _isListening = false;
    _statusMessage = message;
    notifyListeners();
    _onMessage?.call(message);
    _onMessage = null;
  }

  Future<void> stopListening() async {
    // A result may still arrive after stop(): let it through.
    await _stt.stop();
    _isListening = false;
    if (!_sessionDone) _statusMessage = 'Stopped';
    notifyListeners();
  }

  VoiceCommandResult parseCommand(String transcript) {
    final lower = transcript.trim().toLowerCase();

    if (lower.startsWith('find ')) {
      return VoiceCommandResult(
        rawText: transcript,
        action: 'search',
        query: transcript.trim().substring(5).trim(),
      );
    }

    if (lower.startsWith('search ')) {
      return VoiceCommandResult(
        rawText: transcript,
        action: 'search',
        query: transcript.trim().substring(7).trim(),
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
