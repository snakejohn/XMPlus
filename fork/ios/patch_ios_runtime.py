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


def enable_ios_ipa_update_check(repo_root: Path, github_repo: str) -> None:
    """Enable in-app iOS IPA update detection against the user's GitHub fork Releases."""
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", github_repo):
        raise SystemExit(f"::error::Invalid --github-repo value: {github_repo!r}")
    owner, repo = github_repo.split("/", 1)
    owner_lower = owner.lower()
    repo_lower = repo.lower()

    update_service = repo_root / "lib" / "services" / "update_service.dart"

    # 1. Parse ios-v / ios17-v / v release tags (e.g. ios-v1.2.7 -> 1.2.7)
    patch_once(
        update_service,
        "    final text = value.startsWith('v') ? value.substring(1) : value;",
        "    final text = value.replaceFirst(RegExp(r'^(?:ios(?:17)?-)?v'), '');",
        required=True,
    )

    # 2. Allow fork release download URLs on iOS (case-insensitive owner/repo match)
    patch_once(
        update_service,
        """      if (path.length == 6 &&
          path[0] == 'teikengstudio' &&
          path[1].toLowerCase() == 'xmplus' &&
          path[2] == 'releases' &&
          path[3] == 'download' &&
          path[4] == tag &&
          path[5] == name) {""",
        f"""      final expectedOwner = Platform.isIOS ? '{owner_lower}' : 'teikengstudio';
      final expectedRepo = Platform.isIOS ? '{repo_lower}' : 'xmplus';
      if (path.length == 6 &&
          path[0].toLowerCase() == expectedOwner &&
          path[1].toLowerCase() == expectedRepo &&
          path[2] == 'releases' &&
          path[3] == 'download' &&
          path[4] == tag &&
          path[5] == name) {{""",
        required=True,
    )

    # 3. Point UpdateRelease.page to fork Release page on iOS
    patch_once(
        update_service,
        "    return Uri.https('github.com', '/teikengstudio/XMPlus/releases/tag/$tag');",
        f"""    final repo = Platform.isIOS ? '{github_repo}' : 'teikengstudio/XMPlus';
    return Uri.https('github.com', '/$repo/releases/tag/$tag');""",
        required=True,
    )

    # 4. Select *.ipa asset for platform == 'ios' (signed > unsigned > any .ipa > page)
    patch_once(
        update_service,
        """    final suffixes = switch (platform) {
      'android' => [""",
        """    if (platform == 'ios') {
      for (final suffix in ['ios17-signed.ipa', 'ios17-unsigned.ipa']) {
        final name = 'XMPlus-$version-$suffix';
        for (final asset in _assets) {
          if (asset.name == name) return asset.uri;
        }
      }
      for (final asset in _assets) {
        if (asset.name.toLowerCase().endsWith('.ipa')) return asset.uri;
      }
      return page;
    }
    final suffixes = switch (platform) {
      'android' => [""",
        required=True,
    )

    # 5. Query fork GitHub Releases API on iOS
    patch_once(
        update_service,
        """    final suffix = tag == null ? 'latest' : 'tags/${Uri.encodeComponent(tag)}';
    try {
      final response = await _http.get<String>(
        'https://api.github.com/repos/teikengstudio/XMPlus/releases/$suffix',""",
        f"""    final repo = Platform.isIOS ? '{github_repo}' : 'teikengstudio/XMPlus';
    final suffix = tag == null ? 'latest' : 'tags/${{Uri.encodeComponent(tag)}}';
    try {{
      final response = await _http.get<String>(
        'https://api.github.com/repos/$repo/releases/$suffix',""",
        required=True,
    )

    # 6. On iOS, always check GitHub fork /releases/latest (with /releases?per_page=10 .ipa fallback)
    #    and never fall back to Android/Windows-only Xin AppStore.
    patch_once(
        update_service,
        """  Future<UpdateRelease?> _latest() async {
    AppLog.instance.trace(
      'lib/services/update_service.dart::UpdateService._latest',
    );
    final selected = source;""",
        f"""  Future<UpdateRelease?> _iosLatest() async {{
    final latestData = await _githubRelease();
    if (latestData != null) {{
      try {{
        final release = UpdateRelease.fromJson(latestData);
        if (release._assets.any((a) => a.name.toLowerCase().endsWith('.ipa'))) {{
          return release;
        }}
      }} on FormatException {{
        // Fall through to scanning recent releases for the newest iOS IPA release.
      }}
    }}
    final response = await _http.get<String>(
      'https://api.github.com/repos/{github_repo}/releases?per_page=10',
      options: Options(responseType: ResponseType.plain),
      cancelToken: _cancel,
    );
    final decoded = jsonDecode(response.data ?? '');
    if (decoded is! List) return null;
    for (final item in decoded) {{
      if (item is! Map) continue;
      try {{
        final candidate = UpdateRelease.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (candidate._assets.any(
          (a) => a.name.toLowerCase().endsWith('.ipa'),
        )) {{
          return candidate;
        }}
      }} on FormatException {{
        continue;
      }}
    }}
    return null;
  }}

  Future<UpdateRelease?> _latest() async {{
    AppLog.instance.trace(
      'lib/services/update_service.dart::UpdateService._latest',
    );
    if (Platform.isIOS) return _iosLatest();
    final selected = source;""",
        required=True,
    )

    # 7. On iOS, tapping "下载更新" opens the .ipa download URL (or Release page) in Safari
    #    for one-tap sideloading via AltStore / SideStore / Sideloadly / Feather / ESign / TrollStore.
    patch_once(
        update_service,
        """        } else if (action == _UpdateAction.download && context.mounted) {
          await showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (dialogContext) {
              AppLog.instance.trace(
                'lib/services/update_service.dart::UpdateService.check.closure#1.closure#2',
              );
              return _UpdateDownloadDialog(service: this, release: release);
            },
          );
        }""",
        """        } else if (action == _UpdateAction.download && context.mounted) {
          if (Platform.isIOS) {
            final uri = release.downloadUri(platform: 'ios');
            if (!await launchUrl(
              uri,
              mode: LaunchMode.externalApplication,
            )) {
              throw const FormatException('无法打开更新下载链接');
            }
          } else {
            await showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (dialogContext) {
                AppLog.instance.trace(
                  'lib/services/update_service.dart::UpdateService.check.closure#1.closure#2',
                );
                return _UpdateDownloadDialog(service: this, release: release);
              },
            );
          }
        }""",
        required=True,
    )

    # 8. Also point Settings -> About -> Release page tile to fork Releases on iOS
    settings_page = repo_root / "lib" / "pages" / "settings_page.dart"
    patch_once(
        settings_page,
        """                    subtitle: const SelectableText(
                      'https://github.com/teikengstudio/XMPlus/releases/latest',
                    ),
                    trailing: IconButton(
                      tooltip: '打开官方发布页',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () {
                        AppLog.instance.trace(
                          "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#3",
                        );
                        _openContact(
                          context,
                          'https://github.com/teikengstudio/XMPlus/releases/latest',
                        );
                      },
                    ),""",
        f"""                    subtitle: SelectableText(
                      Platform.isIOS
                          ? 'https://github.com/{github_repo}/releases/latest'
                          : 'https://github.com/teikengstudio/XMPlus/releases/latest',
                    ),
                    trailing: IconButton(
                      tooltip: '打开官方发布页',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () {{
                        AppLog.instance.trace(
                          "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#3",
                        );
                        _openContact(
                          context,
                          Platform.isIOS
                              ? 'https://github.com/{github_repo}/releases/latest'
                              : 'https://github.com/teikengstudio/XMPlus/releases/latest',
                        );
                      }},
                    ),""",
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
    parser.add_argument("--ios-update", action="store_true")
    parser.add_argument("--github-repo", default="snakejohn/XMPlus")
    parser.add_argument("--strip-desktop-plugins", action="store_true")
    args = parser.parse_args()

    repo_root = args.repo_root.resolve()
    if args.ios_audio:
        enable_ios_background_audio_and_controls(repo_root)
    if args.ios_update:
        enable_ios_ipa_update_check(repo_root, args.github_repo)
    if args.strip_desktop_plugins:
        strip_desktop_plugins(repo_root)


if __name__ == "__main__":
    main()
