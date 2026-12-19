import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';

import '../../../core/logging/app_logger.dart';
import '../domain/live_ports.dart';

/// The referee's voice, through the phone's text-to-speech.
///
/// On iOS the audio session is set to play while the camera records, so the calls are
/// heard and also end up on the recording's sound track: the VAR has the referee in it.
class TtsRefereeVoice implements RefereeVoice {
  TtsRefereeVoice({required AppLogger logger}) : _logger = logger;

  final AppLogger _logger;
  final FlutterTts _tts = FlutterTts();
  bool _ready = false;

  @override
  Future<void> initialize() async {
    if (_ready) {
      return;
    }
    try {
      await _tts.setLanguage('en-US');
      // Brisk, like a referee; the default rate drags "Double move!".
      await _tts.setSpeechRate(Platform.isIOS ? 0.55 : 0.6);
      await _tts.setVolume(1);
      await _tts.awaitSpeakCompletion(false);
      if (Platform.isIOS) {
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playAndRecord,
          <IosTextToSpeechAudioCategoryOptions>[
            IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
            IosTextToSpeechAudioCategoryOptions.mixWithOthers,
            IosTextToSpeechAudioCategoryOptions.allowBluetooth,
          ],
          IosTextToSpeechAudioMode.defaultMode,
        );
      }
      _ready = true;
    } on Object catch (error) {
      _logger.warning('Text to speech is unavailable: $error');
    }
  }

  @override
  Future<void> say(String text) async {
    try {
      // A new call replaces one still being said: the newest is the one that matters.
      await _tts.speak(text);
    } on Object catch (error) {
      _logger.warning('Could not speak "$text": $error');
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _tts.stop();
    } on Object catch (error) {
      _logger.warning('Could not stop speaking: $error');
    }
  }
}
