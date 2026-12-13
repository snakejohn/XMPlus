#!/usr/bin/env python3
"""Apply minimal, idempotent CI-time Dart runtime patches for iOS 17.

Never committed to upstream-tracked files; executed solely inside the ephemeral
GitHub Actions build workspace so upstream merges remain 100% conflict-free.
"""

from __future__ import annotations

import argparse
import re
from pathlib import Path


def patch_once(path: Path, old: str, new: str, *, required: bool = True) -> bool:
    text = path.read_text(encoding="utf-8")
    if new in text:
        print(f"[skip] Already patched: {path}")
        return True
    if old not in text:
        msg = f"Pattern not found in {path}: {old!r}"
        if required:
            raise SystemExit(f"::error::{msg}")
        print(f"::warning::{msg}")
        return False
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    print(f"[patched] {path}")
    return True


def enable_ios_background_audio_and_controls(repo_root: Path) -> None:
    """Enable AVAudioSession activation and SystemMediaService on iOS 17."""
    # 1. lib/services/app_runtime.dart: start SystemMediaService on iOS too
    patch_once(
        repo_root / "lib" / "services" / "app_runtime.dart",
        "if (Platform.isAndroid || Platform.isWindows) {",
        "if (Platform.isAndroid || Platform.isWindows || Platform.isIOS) {",
        required=False,
    )

    # 2. lib/services/system_media_service.dart: permit iOS in SystemMediaService.start
    patch_once(
        repo_root / "lib" / "services" / "system_media_service.dart",
        "if (!Platform.isAndroid && !Platform.isWindows) {",
        "if (!Platform.isAndroid && !Platform.isWindows && !Platform.isIOS) {",
        required=False,
    )

    # 3. lib/services/audio_driver.dart: serialize audio ops & activate AVAudioSession on iOS
    audio_driver = repo_root / "lib" / "services" / "audio_driver.dart"
    patch_once(
        audio_driver,
        "if (!Platform.isAndroid) return _perform(operation, action, arguments);",
        "if (!Platform.isAndroid && !Platform.isIOS) return _perform(operation, action, arguments);",
        required=False,
    )
    patch_once(
        audio_driver,
        "    if (Platform.isAndroid) {\n      final session = await _audioSession();",
        "    if (Platform.isAndroid || Platform.isIOS) {\n      final session = await _audioSession();",
        required=False,
    )
    patch_once(
        audio_driver,
        "    if (Platform.isAndroid && !_canPlay(intent)) {",
        "    if ((Platform.isAndroid || Platform.isIOS) && !_canPlay(intent)) {",
        required=False,
    )


def strip_desktop_plugins(repo_root: Path) -> None:
    """Ephemerally stub desktop_tray.dart and drop tray_manager if cnativeapi 0.5.10 fails iOS AOT.

    NOTE (F-1): Only tray_manager pulls in nativeapi_flutter/cnativeapi (Dart Native Build Hooks)
    and is imported solely by lib/services/desktop_tray.dart. Keep window_manager and
    desktop_playback_window.dart intact because lib/app.dart and lib/common/widgets/app_header.dart
    mix in WindowListener and call DesktopPlaybackWindow.restore().
    """
    # 1. Stub lib/services/desktop_tray.dart (exact public API used by lib/app.dart)
    tray_file = repo_root / "lib" / "services" / "desktop_tray.dart"
    tray_file.write_text(
        """class DesktopTray {
  DesktopTray({
    required this.onRestore,
    required this.onMini,
    required this.onPlayPause,
    required this.onNext,
    required this.onExit,
  });

  final Future<void> Function() onRestore, onMini, onPlayPause, onNext, onExit;

  bool ensureReady() => false;

  void update({
    required String title,
    required bool playing,
    required bool loading,
    required bool playPauseEnabled,
    required bool nextEnabled,
  }) {}

  void dispose() {}
}
""",
        encoding="utf-8",
    )
    print(f"[stubbed] {tray_file}")

    # 2. Remove ONLY tray_manager from ephemeral pubspec.yaml (drops cnativeapi build hook)
    pubspec = repo_root / "pubspec.yaml"
    pub_text = pubspec.read_text(encoding="utf-8")
    new_pub_text, removed = re.subn(
        r"^[ \t]*tray_manager:[^\n]*\n?", "", pub_text, flags=re.M
    )
    pubspec.write_text(new_pub_text, encoding="utf-8")
    print(f"[patched] {pubspec} (removed tray_manager entries: {removed})")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", type=Path, default=Path("."))
    parser.add_argument("--ios-audio", action="store_true")
    parser.add_argument("--strip-desktop-plugins", action="store_true")
    args = parser.parse_args()

    repo_root = args.repo_root.resolve()
    if args.ios_audio:
        enable_ios_background_audio_and_controls(repo_root)
    if args.strip_desktop_plugins:
        strip_desktop_plugins(repo_root)


if __name__ == "__main__":
    main()
