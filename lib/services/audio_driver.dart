import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:media_kit/media_kit.dart';

import 'app_log.dart';
import 'close_sequence.dart';

/// Device observations, not requested commands. Epoch rejects old-source events.
class AudioSnapshot {
  const AudioSnapshot({
    required this.epoch,
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.position = 0,
    this.duration = 0,
    this.error,
    this.failure,
    this.stackTrace,
    this.failureRecorded = false,
  });
  final int epoch;
  final bool playing, buffering, completed;
  final double position, duration;
  final String? error;
  final Object? failure;
  final StackTrace? stackTrace;
  final bool failureRecorded;
}

enum AudioPlayResult { started, focusDenied, cancelled }

/// The only sound-device boundary. Tests implement this with recorded commands.
abstract class AudioDriver {
  Stream<AudioSnapshot> get snapshots;
  Future<void> open(
    Uri localUri, {
    required int epoch,
    bool retainFocus = false,
    double startPosition = 0,
  });
  Future<AudioPlayResult> play();
  Future<void> pause({bool retainFocus = false});
  Future<void> stop({bool retainFocus = false});
  Future<void> seek(double seconds);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);
  Future<void> close();
}

void requireLocalAudio(Uri uri) {
  AppLog.instance.trace("lib/services/audio_driver.dart::requireLocalAudio");

  if (uri.scheme == 'file' &&
      (uri.host.isEmpty || Platform.isWindows) &&
      uri.userInfo.isEmpty &&
      !uri.hasPort &&
      uri.hasAbsolutePath &&
      !uri.hasQuery &&
      !uri.hasFragment) {
    try {
      // Windows file hosts are UNC shares already supported by downloads.
      uri.toFilePath(windows: Platform.isWindows);
      return;
    } on UnsupportedError {
      // Malformed file URIs must not become a different native media resource.
    }
  }
  if (uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.hasPort &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment)
    return;
  throw ArgumentError('播放器仅接受本机缓存或已下载文件');
}

/// Constructing this adapter never initializes media_kit or a sound device.
class MediaKitAudioDriver implements AudioDriver {
  Player? _player;
  final _events = StreamController<AudioSnapshot>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  int _epoch = 0;
  bool _opening = false;
  bool _closed = false;
  AudioSession? _session;
  bool _retainFocusOnPause = false;
  bool _focusInterrupted = false;
  Future<void> _commands = Future<void>.value();
  late final _closeSteps = CloseSequence([
    () async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver._closeSteps.closure#1",
      );

      _closed = true;
      _cancelResume();
      await _commands;
    },
    () async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver._closeSteps.closure#2",
      );

      while (_subscriptions.isNotEmpty) {
        await _subscriptions.last.cancel();
        _subscriptions.removeLast();
      }
    },
    _releaseFocus,
    () async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver._closeSteps.closure#3",
      );

      await _player?.dispose();
      _player = null;
    },
    () async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver._closeSteps.closure#4",
      );

      await _events.close();
    },
  ]);
  int _intent = 0;
  int? _resumeIntent;
  // Native state can still be playing while a pause/open command is queued.
  // Focus callbacks must respect the requested state from command admission.
  bool _playRequested = false;
  @override
  Stream<AudioSnapshot> get snapshots {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.snapshots.get",
    );
    return _events.stream;
  }

  void _emit({
    String? error,
    Object? failure,
    StackTrace? stackTrace,
    bool failureRecorded = false,
  }) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._emit",
    );

    final player = _player;
    if (player == null || _opening || _closed) return;
    final state = player.state;
    _events.add(
      AudioSnapshot(
        epoch: _epoch,
        playing: state.playing,
        buffering: state.buffering,
        completed: state.completed,
        position: state.position.inMicroseconds / 1000000,
        duration: state.duration.inMicroseconds / 1000000,
        error: error,
        failure: failure,
        stackTrace: stackTrace,
        failureRecorded: failureRecorded,
      ),
    );
  }

  Player _create() {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._create",
    );

    if (_closed) throw StateError('播放器已关闭');
    MediaKit.ensureInitialized();
    // Independent pitch remains 1.0 while scaletempo changes playback rate.
    final player = Player(
      configuration: const PlayerConfiguration(pitch: true, title: 'XMPlus'),
    );
    _player = player;
    _subscriptions.addAll([
      player.stream.playing.listen((_) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._create.closure#1",
        );
        _emit();
      }),
      player.stream.buffering.listen((_) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._create.closure#2",
        );
        _emit();
      }),
      player.stream.position.listen((_) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._create.closure#3",
        );
        _emit();
      }),
      player.stream.duration.listen((_) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._create.closure#4",
        );
        _emit();
      }),
      player.stream.completed.listen((_) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._create.closure#5",
        );
        _emit();
      }),
      player.stream.error.listen(_streamError, onError: _streamError),
    ]);
    return player;
  }

  void _streamError(Object error, [StackTrace? stack]) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._streamError",
    );

    AppLog.instance.write(
      AppLogLevel.error,
      'audio',
      'Audio stream failed',
      data: {'epoch': _epoch},
      error: error,
      stackTrace: stack,
      promptUser: true,
    );
    _emit(
      error: '音频播放失败，请重试',
      failure: error,
      stackTrace: stack,
      failureRecorded: true,
    );
  }

  Future<void> _perform(
    String operation,
    Future<void> Function() action, [
    Map<String, Object?>? arguments,
  ]) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._perform",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver._perform.closure#1",
      );

      if (AppLog.instance.level == AppLogLevel.debug) {
        AppLog.instance.write(
          AppLogLevel.debug,
          'audio',
          'Audio operation',
          data: {
            'operation': operation,
            'epoch': _epoch,
            'arguments': arguments,
          },
        );
      }
      try {
        await action();
        if (AppLog.instance.level == AppLogLevel.debug) {
          AppLog.instance.write(
            AppLogLevel.debug,
            'audio',
            'Audio operation result',
            data: {'operation': operation, 'epoch': _epoch, 'result': null},
          );
        }
      } catch (error, stack) {
        AppLog.instance.requestUploadPrompt();
        if (AppLog.instance.errorWasRecorded(error)) rethrow;
        AppLog.instance.write(
          AppLogLevel.error,
          'audio',
          'Audio operation failed',
          data: {
            'operation': operation,
            'epoch': _epoch,
            'arguments': arguments,
          },
          error: error,
          stackTrace: stack,
          promptUser: true,
        );
        rethrow;
      }
    });
  }

  // Serialize Android device/session operations, including disposal. The returned
  // future still reports command failures; only the queue tail handles its copy.
  Future<void> _run(
    Future<void> Function() action, {
    required String operation,
    Map<String, Object?>? arguments,
  }) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._run",
    );

    if (!Platform.isAndroid) return _perform(operation, action, arguments);
    final result = _commands.then((_) async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver._run.closure#1",
      );

      if (!_closed) await _perform(operation, action, arguments);
    });
    _commands = result.then<void>(
      (_) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._run.closure#2",
        );
      },
      onError: (Object _, StackTrace __) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._run.closure#3",
        );
      },
    );
    return result;
  }

  int _cancelResume({bool playRequested = false}) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._cancelResume",
    );

    _playRequested = playRequested;
    _resumeIntent = null;
    return ++_intent;
  }

  bool _canPlay(int intent) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._canPlay",
    );
    return !_closed && _playRequested && intent == _intent;
  }

  void _event(String operation, Future<void> Function() action) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._event",
    );

    if (_closed) return;
    unawaited(
      _run(action, operation: operation).catchError((
        Object error,
        StackTrace stack,
      ) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._event.closure#1",
        );

        // _perform recorded the original failure before this friendly callback.
        _emit(
          error: '音频播放失败，请重试',
          failure: error,
          stackTrace: stack,
          failureRecorded: true,
        );
      }),
    );
  }

  Future<AudioSession> _audioSession() async {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._audioSession",
    );

    if (_session case final session?) return session;
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());
    // Android 15+ can reject a new focus request while the app is in the
    // background. A user pause may keep an existing grant until playback ends.
    _retainFocusOnPause =
        (await DeviceInfoPlugin().androidInfo).version.sdkInt >= 35;
    if (_closed) return session;
    _session = session;
    _subscriptions.addAll([
      session.interruptionEventStream.listen(_interrupt, onError: _streamError),
      session.becomingNoisyEventStream.listen((_) {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._audioSession.closure#1",
        );

        final intent = _cancelResume();
        _event('pause', () async {
          AppLog.instance.trace(
            "lib/services/audio_driver.dart::MediaKitAudioDriver._audioSession.closure#1.closure#1",
          );

          if (intent == _intent) await _pause();
        });
      }, onError: _streamError),
    ]);
    return session;
  }

  void _interrupt(AudioInterruptionEvent event) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._interrupt",
    );

    if (_closed) return;
    _focusInterrupted =
        event.begin && event.type != AudioInterruptionType.unknown;
    if (event.type == AudioInterruptionType.unknown) _playRequested = false;
    if (event.begin) {
      final resume =
          _playRequested &&
          event.type != AudioInterruptionType.unknown &&
          (_player?.state.playing == true || _resumeIntent != null);
      final intent = ++_intent;
      _resumeIntent = resume ? intent : null;
      _event('pause', () async {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver._interrupt.closure#1",
        );

        if (intent != _intent) return;
        await _player?.pause();
        _emit();
        // Keep transient focus requests registered so Android can send gain.
        if (event.type == AudioInterruptionType.unknown) await _releaseFocus();
      });
    } else {
      final intent = _resumeIntent;
      _resumeIntent = null;
      if (event.type != AudioInterruptionType.unknown && intent != null) {
        _event('play', () {
          AppLog.instance.trace(
            "lib/services/audio_driver.dart::MediaKitAudioDriver._interrupt.closure#2",
          );
          return _play(intent);
        });
      }
    }
  }

  Future<void> _releaseFocus({bool retainFocus = false}) async {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._releaseFocus",
    );

    if (retainFocus && _retainFocusOnPause) return;
    _focusInterrupted = false;
    await _session?.setActive(false);
  }

  Future<AudioPlayResult> _play(int intent) async {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._play",
    );

    final player = _player;
    if (player == null || !_canPlay(intent)) return AudioPlayResult.cancelled;
    if (Platform.isAndroid) {
      final session = await _audioSession();
      if (!_canPlay(intent)) return AudioPlayResult.cancelled;
      // audio_session reuses an existing native request, including while a
      // call has temporarily taken its focus. Wait for gain in that case.
      final interrupted = _focusInterrupted;
      if (interrupted || !await session.setActive(true)) {
        // audio_session caches even a denied request until it is abandoned.
        final current = _canPlay(intent);
        if (current) _cancelResume();
        await _pause(retainFocus: interrupted);
        if (!current) return AudioPlayResult.cancelled;
        AppLog.instance.write(
          AppLogLevel.warning,
          'audio',
          interrupted ? 'Audio focus interrupted' : 'Audio focus denied',
          data: {'epoch': _epoch},
        );
        return AudioPlayResult.focusDenied;
      }
      if (!_canPlay(intent)) return AudioPlayResult.cancelled;
    }
    await player.play();
    if (Platform.isAndroid && !_canPlay(intent)) {
      await player.pause();
      return AudioPlayResult.cancelled;
    }
    return AudioPlayResult.started;
  }

  Future<void> _pause({bool retainFocus = false}) async {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver._pause",
    );

    var paused = false;
    try {
      await _player?.pause();
      _emit();
      paused = true;
    } finally {
      await _releaseFocus(retainFocus: paused && retainFocus);
    }
  }

  @override
  Future<void> open(
    Uri localUri, {
    required int epoch,
    bool retainFocus = false,
    double startPosition = 0,
  }) async {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.open",
    );

    requireLocalAudio(localUri);
    // media_kit's file URI sanitizer can turn a named UNC host into a local
    // directory. Give it the native file path to preserve the share and escapes.
    final resource = localUri.scheme == 'file'
        ? localUri.toFilePath(windows: Platform.isWindows)
        : localUri.toString();
    _cancelResume();
    await _run(
      () async {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver.open.closure#1",
        );

        _opening = true;
        try {
          final player = _player ?? _create();
          await player.stop();
          await _releaseFocus(retainFocus: retainFocus);
          _epoch = epoch;
          if (localUri.scheme == 'http') {
            // The local cache owns upstream timeouts/retries. mpv's default
            // five-second timeout must not abort buffering before it finishes.
            await (player.platform as NativePlayer).setProperty(
              'network-timeout',
              '0',
            );
          }
          // open completes before mpv finishes loading. Media.start is applied
          // by its load hook; an immediate standalone seek can be lost.
          await player.open(
            Media(
              resource,
              start: Duration(microseconds: (startPosition * 1000000).round()),
            ),
            play: false,
          );
          await player.setPitch(1.0);
        } finally {
          _opening = false;
        }
        _emit();
      },
      operation: 'open',
      arguments: AppLog.instance.level == AppLogLevel.debug
          ? {
              'uri': localUri.toString(),
              'epoch': epoch,
              'startPosition': startPosition,
            }
          : null,
    );
  }

  @override
  Future<AudioPlayResult> play() async {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.play",
    );

    final intent = _cancelResume(playRequested: true);
    var result = AudioPlayResult.cancelled;
    await _run(() async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver.play.closure#1",
      );
      result = await _play(intent);
    }, operation: 'play');
    return result;
  }

  @override
  Future<void> pause({bool retainFocus = false}) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.pause",
    );

    _cancelResume();
    return _run(() {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver.pause.closure#1",
      );
      return _pause(retainFocus: retainFocus);
    }, operation: 'pause');
  }

  @override
  Future<void> stop({bool retainFocus = false}) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.stop",
    );

    _cancelResume();
    return _run(() async {
      AppLog.instance.trace(
        "lib/services/audio_driver.dart::MediaKitAudioDriver.stop.closure#1",
      );

      var stopped = false;
      try {
        await _player?.stop();
        _emit();
        stopped = true;
      } finally {
        await _releaseFocus(retainFocus: stopped && retainFocus);
      }
    }, operation: 'stop');
  }

  @override
  Future<void> seek(double seconds) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.seek",
    );
    return _run(
      () async {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver.seek.closure#1",
        );

        await _player?.seek(
          Duration(microseconds: (seconds * 1000000).round()),
        );
      },
      operation: 'seek',
      arguments: AppLog.instance.level == AppLogLevel.debug
          ? {'seconds': seconds}
          : null,
    );
  }

  @override
  Future<void> setRate(double rate) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.setRate",
    );
    return _run(
      () async {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver.setRate.closure#1",
        );

        await _player?.setRate(rate);
      },
      operation: 'setRate',
      arguments: AppLog.instance.level == AppLogLevel.debug
          ? {'rate': rate}
          : null,
    );
  }

  @override
  Future<void> setVolume(double volume) {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.setVolume",
    );
    return _run(
      () async {
        AppLog.instance.trace(
          "lib/services/audio_driver.dart::MediaKitAudioDriver.setVolume.closure#1",
        );

        await _player?.setVolume(volume);
      },
      operation: 'setVolume',
      arguments: AppLog.instance.level == AppLogLevel.debug
          ? {'volume': volume}
          : null,
    );
  }

  @override
  Future<void> close() {
    AppLog.instance.trace(
      "lib/services/audio_driver.dart::MediaKitAudioDriver.close",
    );
    return _perform('close', _closeSteps.run);
  }
}
