import 'dart:js_interop';

@JS('gympulsePlayErrorBeep')
external void _gympulsePlayErrorBeep();

void playWebErrorBeep() {
  try {
    _gympulsePlayErrorBeep();
  } catch (_) {}
}
