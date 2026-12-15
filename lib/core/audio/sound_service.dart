import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Game sound effects. Every file in assets/sounds/ is synthesized from
/// scratch by tools/make_sounds.py (no samples, no third-party audio), so
/// they are ours to ship; rerun that script to change them.
enum Sfx {
  tap('tap'),
  select('select'),
  cardFlip('card_flip'),
  catchMiss('catch_miss'),
  matchStart('match_start'),
  huntStart('hunt_start'),
  reveal('reveal'),
  catchMade('catch'),
  caught('caught'),
  taskStart('task_start'),
  taskDone('task_done'),
  teammateTask('teammate_task'),
  redAlert('red_alert'),
  win('win'),
  lose('lose');

  const Sfx(this.file);
  final String file;
}

/// Plays [Sfx] through the media stream, never on top of a muted phone.
class SoundService {
  SoundService._();
  static final instance = SoundService._();

  static const _prefsKey = 'sound_enabled';

  // iOS "ambient" obeys the silent switch and mixes with the player's own
  // music; Android "game" usage follows media volume and takes no focus,
  // so podcasts/music keep playing.
  static final _context = AudioContext(
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.game,
      audioFocus: AndroidAudioFocus.none,
    ),
    iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
  );

  final enabled = ValueNotifier<bool>(true);
  final _players = <Sfx, AudioPlayer>{};
  AudioPlayer? _music;
  bool _musicWanted = false;
  bool _appVisible = true;
  SharedPreferences? _prefs;
  bool _ready = false;

  /// Called once from main(). Until then (and in tests) [play] is silent.
  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      enabled.value = _prefs!.getBool(_prefsKey) ?? true;
    } catch (_) {
      // No storage: sound stays on for this run without being saved.
    }
    _ready = true;
    _syncMusic(); // a screen may have asked for music before init finished
    // Never leave the music running in a pocket after the app is put away.
    AppLifecycleListener(
      onHide: () => _setAppVisible(false),
      onShow: () => _setAppVisible(true),
    );
  }

  void _setAppVisible(bool visible) {
    _appVisible = visible;
    _syncMusic();
  }

  /// Soft looping tune for match setup; idempotent, so every route change
  /// can just say whether it wants it.
  void setMusic(bool on) {
    if (on == _musicWanted) {
      return;
    }
    _musicWanted = on;
    _syncMusic();
  }

  void _syncMusic() {
    if (!_ready) {
      return;
    }
    unawaited(_applyMusic(_musicWanted && _appVisible && enabled.value));
  }

  Future<void> _applyMusic(bool play) async {
    try {
      if (!play) {
        await _music?.pause();
        return;
      }
      var music = _music;
      if (music == null) {
        music = AudioPlayer();
        _music = music;
        await music.setAudioContext(_context);
        await music.setReleaseMode(ReleaseMode.loop);
        await music.setVolume(0.25);
        await music.setSource(AssetSource('sounds/setup_music.wav'));
      }
      await music.resume();
    } catch (error) {
      debugPrint('Setup music failed: $error');
    }
  }

  void setEnabled(bool on) {
    enabled.value = on;
    unawaited(_prefs?.setBool(_prefsKey, on));
    _syncMusic();
  }

  void play(Sfx sfx) {
    if (!_ready || !enabled.value) {
      return;
    }
    unawaited(_play(sfx));
  }

  Future<void> _play(Sfx sfx) async {
    try {
      var player = _players[sfx];
      if (player == null) {
        player = AudioPlayer();
        _players[sfx] = player;
        await player.setAudioContext(_context);
        await player.setPlayerMode(PlayerMode.lowLatency);
        await player.setReleaseMode(ReleaseMode.stop);
        await player.setSource(AssetSource('sounds/${sfx.file}.wav'));
      } else {
        await player.stop();
      }
      await player.resume();
    } catch (error) {
      // A missing sound is never worth interrupting the game for.
      debugPrint('Sound ${sfx.file} failed: $error');
    }
  }
}
