import 'package:flutter/services.dart';

const MethodChannel _hapticChannel = MethodChannel('shiroikuma.jisho/haptic');

/// One short vibration when a held pill, chip, heading or row becomes
/// ready to move. It drives the vibrator directly: Flutter's own
/// [HapticFeedback] goes through the decor view's performHapticFeedback,
/// which EMUI on the Mate XT drops without a word.
void holdTick() {
  _hapticChannel.invokeMethod<void>('tick').catchError((Object _) {
    HapticFeedback.vibrate();
  });
}
