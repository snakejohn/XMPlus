#!/usr/bin/env python3
"""Apply the release tag's version to the CI build on either platform."""
import os
from pathlib import Path
import re


def main():
    pubspec = Path('pubspec.yaml')
    text = pubspec.read_text(encoding='utf-8')
    match = re.search(r'^version:[ \t]*(\d+\.\d+\.\d+)\+(\d+)[ \t]*$', text, re.M)
    if not match:
        raise SystemExit('pubspec.yaml must contain a stable base version: X.Y.Z+N')
    version, build = match.groups()
    ref = os.environ['GITHUB_REF']
    if ref.startswith('refs/tags/'):
        identifier = r'(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)'
        tag = re.fullmatch(
            rf'refs/tags/v({re.escape(version)}(?:-{identifier}(?:\.{identifier})*)?)', ref
        )
        if not tag:
            raise SystemExit(f'Tag must be v{version} or a valid prerelease of it')
        version = tag[1]
        pubspec.write_text(
            text[:match.start()] + f'version: {version}+{build}' + text[match.end():],
            encoding='utf-8',
        )
    with open(os.environ['GITHUB_OUTPUT'], 'a', encoding='utf-8') as output:
        output.write(f'version={version}\nrelease=xmplus@{version}+{build}\ndist={build}\n')


if __name__ == '__main__':
    main()
