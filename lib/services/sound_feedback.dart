import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import 'sound_feedback_stub.dart'
    if (dart.library.js_interop) 'sound_feedback_web.dart'
    as web_sound;

/// Plays a short audible error beep + haptic feedback on invalid/expired check-in.
Future<void> playCheckInErrorBeep() async {
  try {
    await HapticFeedback.heavyImpact();
  } catch (_) {}
  try {
    await SystemSound.play(SystemSoundType.alert);
  } catch (_) {}
  if (kIsWeb) {
    web_sound.playWebErrorBeep();
    return;
  }
  try {
    await const MethodChannel(
      'gympulse/dialer',
    ).invokeMethod<void>('playErrorBeep');
  } catch (_) {}
}
