#!/usr/bin/env python3
"""Configure an ephemerally generated Flutter ios/ project for iOS 17 IPA builds.

This script runs strictly on the GitHub Actions macOS runner after
`flutter create --platforms=ios ...` so upstream teikengstudio/XMPlus files
remain untouched and conflict-free.
"""

from __future__ import annotations

import argparse
import json
import plistlib
import re
import shutil
import subprocess
from pathlib import Path


def run(cmd: list[str], cwd: Path | None = None) -> None:
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, cwd=cwd, check=True)


def configure_info_plist(ios_dir: Path, deployment_target: str) -> None:
    plist_path = ios_dir / "Runner" / "Info.plist"
    with plist_path.open("rb") as f:
        data = plistlib.load(f)

    data["CFBundleDisplayName"] = "XMPlus"
    data["CFBundleName"] = "XMPlus"
    data["MinimumOSVersion"] = deployment_target
    data["ITSAppUsesNonExemptEncryption"] = False

    # Enable background audio playback and Control Center / Lock Screen controls
    bg_modes = list(data.get("UIBackgroundModes", []))
    if "audio" not in bg_modes:
        bg_modes.append("audio")
    data["UIBackgroundModes"] = bg_modes

    # Required for AudioCache loopback proxy (http://127.0.0.1:<port>) -> media_kit
    ats = dict(data.get("NSAppTransportSecurity", {}))
    ats["NSAllowsLocalNetworking"] = True
    data["NSAppTransportSecurity"] = ats

    # Expose Documents/XMPlus in iOS Files app
    data["UIFileSharingEnabled"] = True
    data["LSSupportsOpeningDocumentsInPlace"] = True

    # URL schemes for url_launcher_ios
    schemes = list(data.get("LSApplicationQueriesSchemes", []))
    for scheme in ("https", "http"):
        if scheme not in schemes:
            schemes.append(scheme)
    data["LSApplicationQueriesSchemes"] = schemes

    # Privacy descriptions to prevent iOS 17 TCC crashes when using file_picker / WebKit
    data.setdefault(
        "NSPhotoLibraryUsageDescription",
        "XMPlus 需要访问相册以选择文件或导入备份配置。",
    )
    data.setdefault(
        "NSMicrophoneUsageDescription",
        "XMPlus 不主动录音；部分系统音频或网页组件可能需要声明音频权限。",
    )

    with plist_path.open("wb") as f:
        plistlib.dump(data, f, sort_keys=True)
    print(f"Configured {plist_path}")


def configure_app_framework_plist(ios_dir: Path, deployment_target: str) -> None:
    plist_path = ios_dir / "Flutter" / "AppFrameworkInfo.plist"
    if not plist_path.exists():
        print(f"Warning: {plist_path} not found; skipping.")
        return
    with plist_path.open("rb") as f:
        data = plistlib.load(f)
    data["MinimumOSVersion"] = deployment_target
    with plist_path.open("wb") as f:
        plistlib.dump(data, f, sort_keys=True)
    print(f"Configured {plist_path} (MinimumOSVersion={deployment_target})")


def _upsert_build_setting(block: str, key: str, value: str) -> str:
    """Replace or insert a key = value; line inside a PBXBuildConfiguration buildSettings block."""
    pattern = re.compile(rf"([ \t]*){re.escape(key)}\s*=\s*[^;]+;")
    if pattern.search(block):
        return pattern.sub(rf"\g<1>{key} = {value};", block, count=1)
    # Insert immediately before closing brace of buildSettings
    return re.sub(
        r"(\n[ \t]*\};)$",
        f"\n\t\t\t\t{key} = {value};\\1",
        block,
        count=1,
    )


def configure_pbxproj(
    ios_dir: Path,
    deployment_target: str,
    bundle_id: str,
    *,
    signed: bool = False,
    entitlements_rel_path: str | None = None,
    team_id: str | None = None,
    profile_name: str | None = None,
    code_sign_identity: str | None = None,
) -> None:
    pbxproj_path = ios_dir / "Runner.xcodeproj" / "project.pbxproj"
    text = pbxproj_path.read_text(encoding="utf-8")

    # Align IPHONEOS_DEPLOYMENT_TARGET everywhere in Runner.xcodeproj
    text = re.sub(
        r"IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;",
        f"IPHONEOS_DEPLOYMENT_TARGET = {deployment_target};",
        text,
    )

    # Update Runner bundle identifier (preserve RunnerTests suffix if present)
    text = re.sub(
        r"(PRODUCT_BUNDLE_IDENTIFIER = )([^;]+?)(RunnerTests)(\s*;)",
        rf"\g<1>{bundle_id}.RunnerTests\g<4>",
        text,
    )
    text = re.sub(
        r"(PRODUCT_BUNDLE_IDENTIFIER = )(?!.*RunnerTests)([^;]+)(\s*;)",
        rf"\g<1>{bundle_id}\g<3>",
        text,
    )

    # Ensure iPhone + iPad support
    if "TARGETED_DEVICE_FAMILY =" in text:
        text = re.sub(
            r"TARGETED_DEVICE_FAMILY = [^;]+;",
            'TARGETED_DEVICE_FAMILY = "1,2";',
            text,
        )

    # Patch Runner target buildSettings blocks (matches quoted or unquoted Runner/Info.plist)
    runner_block_re = re.compile(
        r'buildSettings = \{[^}]*INFOPLIST_FILE = "?Runner/Info\.plist"?;[^}]*\};',
        flags=re.S,
    )

    def patch_runner_block(match: re.Match[str]) -> str:
        block = match.group(0)
        block = _upsert_build_setting(block, "ENABLE_BITCODE", "NO")
        block = _upsert_build_setting(block, "IPHONEOS_DEPLOYMENT_TARGET", deployment_target)
        if signed:
            if entitlements_rel_path:
                block = _upsert_build_setting(
                    block, "CODE_SIGN_ENTITLEMENTS", entitlements_rel_path
                )
            block = _upsert_build_setting(block, "CODE_SIGN_STYLE", "Manual")
            if team_id:
                block = _upsert_build_setting(block, "DEVELOPMENT_TEAM", team_id)
            if profile_name:
                block = _upsert_build_setting(
                    block, "PROVISIONING_PROFILE_SPECIFIER", f'"{profile_name}"'
                )
            if code_sign_identity:
                block = _upsert_build_setting(
                    block, "CODE_SIGN_IDENTITY", f'"{code_sign_identity}"'
                )
                block = _upsert_build_setting(
                    block,
                    '"CODE_SIGN_IDENTITY[sdk=iphoneos*]"',
                    f'"{code_sign_identity}"',
                )
        return block

    new_text, count = runner_block_re.subn(patch_runner_block, text)
    if count == 0:
        raise SystemExit(
            f"::error::No Runner buildSettings blocks matching INFOPLIST_FILE = Runner/Info.plist found in {pbxproj_path}"
        )
    text = new_text

    if signed:
        text = re.sub(
            r"ProvisioningStyle = Automatic;",
            "ProvisioningStyle = Manual;",
            text,
        )
        if team_id:
            if "DevelopmentTeam =" in text:
                text = re.sub(
                    r"DevelopmentTeam = [^;]+;",
                    f"DevelopmentTeam = {team_id};",
                    text,
                )
            else:
                text = re.sub(
                    r"(ProvisioningStyle = Manual;)",
                    rf"\g<1>\n\t\t\t\t\t\tDevelopmentTeam = {team_id};",
                    text,
                    count=1,
                )

    pbxproj_path.write_text(text, encoding="utf-8")
    print(
        f"Configured {pbxproj_path} (blocks={count}, deployment_target={deployment_target}, bundle_id={bundle_id}, signed={signed})"
    )


def write_signed_entitlements(ios_dir: Path) -> str:
    entitlements_path = ios_dir / "Runner" / "Runner.entitlements"
    payload = {
        "keychain-access-groups": [
            "$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)"
        ]
    }
    with entitlements_path.open("wb") as f:
        plistlib.dump(payload, f, sort_keys=True)
    print(f"Wrote {entitlements_path}")
    return "Runner/Runner.entitlements"


def configure_podfile(ios_dir: Path, deployment_target: str, unsigned: bool) -> None:
    podfile_path = ios_dir / "Podfile"
    if not podfile_path.exists():
        print("Podfile not present (pure SwiftPM mode); skipping Podfile patching.")
        return

    text = podfile_path.read_text(encoding="utf-8")

    # Set platform :ios explicitly at the top
    if re.search(r"^\s*#?\s*platform\s+:ios\s*,", text, flags=re.M):
        text = re.sub(
            r"^\s*#?\s*platform\s+:ios\s*,.*$",
            f"platform :ios, '{deployment_target}'",
            text,
            count=1,
            flags=re.M,
        )
    else:
        text = f"platform :ios, '{deployment_target}'\n" + text

    extra_lines = [
        f"      if config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'].to_f < {deployment_target}",
        f"        config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '{deployment_target}'",
        "      end",
        "      config.build_settings['ENABLE_BITCODE'] = 'NO'",
    ]
    if unsigned:
        extra_lines.extend(
            [
                "      config.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'",
                "      config.build_settings['CODE_SIGNING_REQUIRED'] = 'NO'",
            ]
        )

    injection = (
        "    target.build_configurations.each do |config|\n"
        + "\n".join(extra_lines)
        + "\n    end\n"
    )

    if "XMPLUS_IOS17_POD_PATCH" not in text:
        marker = "    flutter_additional_ios_build_settings(target)"
        if marker in text:
            text = text.replace(
                marker,
                f"{marker}\n    # XMPLUS_IOS17_POD_PATCH\n{injection}",
                1,
            )
        else:
            text += (
                "\npost_install do |installer|\n"
                "  installer.pods_project.targets.each do |target|\n"
                "    # XMPLUS_IOS17_POD_PATCH\n"
                f"{injection}"
                "  end\n"
                "end\n"
            )

    podfile_path.write_text(text, encoding="utf-8")
    print(f"Configured {podfile_path} (platform :ios, '{deployment_target}', unsigned={unsigned})")


def generate_app_icons(repo_root: Path, ios_dir: Path) -> None:
    source_png = repo_root / "assets" / "branding" / "xmplus.png"
    if not source_png.exists():
        print(f"Warning: {source_png} not found; keeping default Flutter icons.")
        return

    iconset_dir = ios_dir / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    iconset_dir.mkdir(parents=True, exist_ok=True)
    for old in iconset_dir.glob("*.png"):
        old.unlink()

    # Flatten alpha onto opaque 1024x1024 base using macOS sips
    # (Apple forbids transparent alpha channels in iOS AppIcon assets).
    base_1024 = iconset_dir / "Icon-App-1024x1024@1x.png"
    tmp_jpg = iconset_dir / "_tmp_opaque.jpg"
    run(
        [
            "sips",
            "-s",
            "format",
            "jpeg",
            "-s",
            "formatOptions",
            "100",
            "-z",
            "1024",
            "1024",
            str(source_png),
            "--out",
            str(tmp_jpg),
        ]
    )
    run(["sips", "-s", "format", "png", str(tmp_jpg), "--out", str(base_1024)])
    tmp_jpg.unlink(missing_ok=True)

    specs = [
        ("iphone", "20x20", "2x", 40),
        ("iphone", "20x20", "3x", 60),
        ("iphone", "29x29", "2x", 58),
        ("iphone", "29x29", "3x", 87),
        ("iphone", "40x40", "2x", 80),
        ("iphone", "40x40", "3x", 120),
        ("iphone", "60x60", "2x", 120),
        ("iphone", "60x60", "3x", 180),
        ("ipad", "20x20", "1x", 20),
        ("ipad", "20x20", "2x", 40),
        ("ipad", "29x29", "1x", 29),
        ("ipad", "29x29", "2x", 58),
        ("ipad", "40x40", "1x", 40),
        ("ipad", "40x40", "2x", 80),
        ("ipad", "76x76", "1x", 76),
        ("ipad", "76x76", "2x", 152),
        ("ipad", "83.5x83.5", "2x", 167),
        ("ios-marketing", "1024x1024", "1x", 1024),
    ]

    images = []
    for idiom, size_str, scale, px in specs:
        filename = f"Icon-App-{size_str}@{scale}.png"
        out_path = iconset_dir / filename
        if px == 1024:
            if out_path != base_1024:
                shutil.copy2(base_1024, out_path)
        else:
            run(
                [
                    "sips",
                    "-z",
                    str(px),
                    str(px),
                    str(base_1024),
                    "--out",
                    str(out_path),
                ]
            )
        images.append(
            {
                "idiom": idiom,
                "size": size_str,
                "scale": scale,
                "filename": filename,
            }
        )

    contents = {
        "images": images,
        "info": {"author": "xcode", "version": 1},
    }
    (iconset_dir / "Contents.json").write_text(
        json.dumps(contents, indent=2) + "\n", encoding="utf-8"
    )
    print(f"Generated {len(images)} iOS AppIcon assets in {iconset_dir}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", type=Path, default=Path("."))
    parser.add_argument("--deployment-target", default="15.0")
    parser.add_argument("--bundle-id", default="com.snakejohn.xmplus")
    parser.add_argument(
        "--phase",
        choices=["pre-pod", "post-pod"],
        required=True,
        help="pre-pod configures Info.plist/pbxproj/icons; post-pod configures generated Podfile.",
    )
    parser.add_argument("--signed", action="store_true")
    parser.add_argument("--team-id", default="")
    parser.add_argument("--profile-name", default="")
    parser.add_argument("--code-sign-identity", default="Apple Distribution")
    parser.add_argument(
        "--skip-icons",
        action="store_true",
        help="Skip macOS sips icon generation (for non-macOS dry-run testing).",
    )
    args = parser.parse_args()

    # Validate deployment target <= 17.0 so iOS 17 devices are always supported
    major = float(args.deployment_target)
    if major > 17.0 or major < 12.0:
        raise SystemExit(
            f"Invalid --deployment-target={args.deployment_target}: must be between 12.0 and 17.0 for iOS 17 support."
        )

    repo_root = args.repo_root.resolve()
    ios_dir = repo_root / "ios"
    if not ios_dir.is_dir():
        raise SystemExit(f"Expected generated iOS directory at {ios_dir}")

    if args.phase == "pre-pod":
        if args.signed and (not args.team_id or not args.profile_name):
            raise SystemExit(
                "::error::--signed in pre-pod phase requires both --team-id and --profile-name."
            )
        entitlements_rel = write_signed_entitlements(ios_dir) if args.signed else None
        configure_info_plist(ios_dir, args.deployment_target)
        configure_app_framework_plist(ios_dir, args.deployment_target)
        configure_pbxproj(
            ios_dir,
            args.deployment_target,
            args.bundle_id,
            signed=args.signed,
            entitlements_rel_path=entitlements_rel,
            team_id=args.team_id or None,
            profile_name=args.profile_name or None,
            code_sign_identity=args.code_sign_identity or None,
        )
        if not args.skip_icons:
            generate_app_icons(repo_root, ios_dir)
    else:
        configure_podfile(ios_dir, args.deployment_target, unsigned=not args.signed)


if __name__ == "__main__":
    main()
