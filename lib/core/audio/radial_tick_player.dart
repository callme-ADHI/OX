import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';

/// Plays a low-latency mechanical detent tick sound when switching
/// radial nav destinations, matching the native audio channel in Android/iOS.
class RadialTickPlayer {
  RadialTickPlayer._();

  static const MethodChannel channel = MethodChannel('com.ox.ox/radial_audio');

  static Future<void> warmUp() async {
    try {
      await channel.invokeMethod<void>('warmUp');
    } on MissingPluginException {
      // Headless / test target without native runner audio channel.
    } on PlatformException {
      // Never block UI gesture handling.
    }
  }

  static Future<void> playTick() async {
    try {
      await channel.invokeMethod<void>('playTick');
    } on MissingPluginException {
      await SystemSound.play(
        defaultTargetPlatform == TargetPlatform.iOS
            ? SystemSoundType.tick
            : SystemSoundType.click,
      );
    } on PlatformException {
      // Never block UI gesture handling.
    }
  }

  static Future<void> coolDown() async {
    try {
      await channel.invokeMethod<void>('coolDown');
    } on MissingPluginException {
      // Headless / test target.
    } on PlatformException {
      // Never block UI gesture handling.
    }
  }
}
