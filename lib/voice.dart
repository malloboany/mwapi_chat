import 'dart:async';

import 'package:flutter/services.dart';

import 'localization.dart';

/// Native speech recognition and text-to-speech, independent of model support.
class VoiceService {
  VoiceService({required this.onText, required this.onError}) {
    _channel.setMethodCallHandler(_event);
  }

  final void Function(String text, bool complete) onText;
  final void Function(String message) onError;
  static const _channel = MethodChannel('mwapi/voice');

  /// Resolve message identifiers from Android and Apple speech services.
  static String errorMessage(String? message) => switch (message) {
    'voice.allowMicrophoneAccess' => appSource.allowMicrophoneAccess,
    'voice.allowTheAppToUseSpeechRecognition' =>
      appSource.allowTheAppToUseSpeechRecognition,
    'voice.allowTheAppToUseTheMicrophone' =>
      appSource.allowTheAppToUseTheMicrophone,
    'voice.couldNotConnectToSpeechRecognition' =>
      appSource.couldNotConnectToSpeechRecognition,
    'voice.couldNotPlayAudio' => appSource.couldNotPlayAudio,
    'voice.couldNotReadTheReplyAloud' => appSource.couldNotReadTheReplyAloud,
    'voice.couldNotRecogniseSpeechCheckConnectionAnd' =>
      appSource.couldNotRecogniseSpeechCheckConnectionAnd,
    'voice.couldNotRecogniseSpeechCheckLanguageAnd' =>
      appSource.couldNotRecogniseSpeechCheckLanguageAnd,
    'voice.couldNotStartTheMicrophone' => appSource.couldNotStartTheMicrophone,
    'voice.invalidVoiceRequest' => appSource.invalidVoiceRequest,
    'voice.microphoneUnavailable' => appSource.microphoneUnavailable,
    'voice.noClearSpeechDetectedTryAgain' =>
      appSource.noClearSpeechDetectedTryAgain,
    'voice.speechRecognitionIsUnavailableForThisLanguage' =>
      appSource.speechRecognitionIsUnavailableForThisLanguage,
    'voice.speechRecognitionIsUnavailableOnThisDevice' =>
      appSource.speechRecognitionIsUnavailableOnThisDevice,
    'voice.textToSpeechIsUnavailableOnThis' =>
      appSource.textToSpeechIsUnavailableOnThis,
    'voice.theCurrentSpeechEngineDoesNotSupport' =>
      appSource.theCurrentSpeechEngineDoesNotSupport,
    'voice.voiceDataForThisLanguageIsNot' =>
      appSource.voiceDataForThisLanguageIsNot,
    'voice.voiceIsUnavailableForThisLanguage' =>
      appSource.voiceIsUnavailableForThisLanguage,
    null => appSource.couldNotRecogniseSpeech,
    final value => value,
  };

  static Future<bool> openTtsSettings() async =>
      await _channel.invokeMethod<bool>('openTtsSettings') ?? false;

  static Future<bool> installTtsData() async =>
      await _channel.invokeMethod<bool>('installTtsData') ?? false;

  int _listenId = 0;
  int _speechId = 0;
  bool _disposed = false;

  Future<void> _event(MethodCall call) async {
    final args = call.arguments;
    if (_disposed || args is! Map || args['id'] != _listenId) return;
    switch (call.method) {
      case 'partial':
        onText(args['text'] as String? ?? '', false);
      case 'final':
        onText(args['text'] as String? ?? '', true);
      case 'speechError':
        onError(errorMessage(args['message'] as String?));
    }
  }

  Future<bool> listen(String language) async {
    final id = ++_listenId;
    return await _channel.invokeMethod<bool>('listen', {
          'id': id,
          'language': language,
        }) ??
        false;
  }

  Future<void> stopListening() => _channel.invokeMethod<void>('stopListening');

  Future<void> cancelListening() async {
    ++_listenId;
    try {
      await _channel.invokeMethod<void>('cancelListening');
    } catch (_) {
      /* The native service may be unavailable. */
    }
  }

  Future<bool> speak(String markdown, String language) async {
    final id = ++_speechId;
    final text = spokenText(markdown);
    if (text.isEmpty) return false;
    // Android TTS services impose a maximum utterance length. Split at words
    // when possible while retaining the entire reply.
    for (final part in speechChunks(text)) {
      if (_disposed || id != _speechId) return false;
      final finished = await _channel.invokeMethod<bool>('speak', {
        'text': part,
        'language': language,
      });
      if (finished != true) return false;
    }
    return !_disposed && id == _speechId;
  }

  Future<void> stopSpeaking() async {
    ++_speechId;
    try {
      await _channel.invokeMethod<void>('stopSpeaking');
    } catch (_) {
      /* No active native engine. */
    }
  }

  void dispose() {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(cancelListening());
    unawaited(stopSpeaking());
  }
}

String spokenText(String markdown) => markdown
    .replaceAll(RegExp(r'```[\s\S]*?```|~~~[\s\S]*?~~~'), ' ')
    .replaceAllMapped(
      RegExp(r'!?\[([^\]]*)\]\([^)]*\)'),
      (match) => match.group(1) ?? '',
    )
    .replaceAll(RegExp(r'https?://\S+'), ' ')
    .replaceAll(RegExp(r'[`*_#>|]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

List<String> speechChunks(String text) {
  const max = 3000;
  final chunks = <String>[];
  var remaining = text;
  while (remaining.length > max) {
    var end = remaining.lastIndexOf(' ', max);
    if (end <= 0) end = max;
    if (remaining.codeUnitAt(end - 1) >= 0xd800 &&
        remaining.codeUnitAt(end - 1) <= 0xdbff) {
      end--;
    }
    chunks.add(remaining.substring(0, end));
    remaining = remaining.substring(end).trimLeft();
  }
  if (remaining.isNotEmpty) chunks.add(remaining);
  return chunks;
}

/// Receives cumulative streaming text and releases complete sentences only.
class SpeechStreamBuffer {
  int _offset = 0;
  String _previous = '';
  bool _inCode = false;

  List<String> update(String text, {bool complete = false}) {
    if (complete &&
        text.trimRight() == _previous.trimRight() &&
        text.length < _previous.length) {
      text = _previous;
    }
    if (!text.startsWith(_previous)) {
      _offset = 0;
      _inCode = false;
    }
    _previous = text;
    final result = <String>[];
    var start = _offset;
    var cursor = _offset;
    while (cursor < text.length) {
      if (text.startsWith('```', cursor) || text.startsWith('~~~', cursor)) {
        if (!_inCode) {
          final prose = spokenText(text.substring(start, cursor));
          if (prose.isNotEmpty) result.add(prose);
        }
        _inCode = !_inCode;
        cursor += 3;
        if (!_inCode) {
          // Skip the remainder of the closing fence's line.
          final newline = text.indexOf('\n', cursor);
          if (newline < 0 && !complete) {
            _inCode = true;
            break;
          }
          cursor = newline < 0 ? text.length : newline + 1;
        }
        start = cursor;
        _offset = cursor;
        continue;
      }
      final character = text[cursor];
      final boundary =
          character == '\n' ||
          (cursor - start >= 200 && character == ' ') ||
          ('.!?؟؛'.contains(character) &&
              (cursor + 1 < text.length
                  ? RegExp(r'\s').hasMatch(text[cursor + 1])
                  : complete));
      cursor++;
      if (!_inCode && boundary) {
        final prose = spokenText(text.substring(start, cursor));
        if (prose.isNotEmpty) result.add(prose);
        start = cursor;
        _offset = cursor;
      }
    }
    if (complete && !_inCode && start < text.length) {
      final prose = spokenText(text.substring(start));
      if (prose.isNotEmpty) result.add(prose);
      _offset = text.length;
    }
    return result;
  }
}
