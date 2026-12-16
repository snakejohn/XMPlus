#!/usr/bin/env python3
"""Generate the website release index from GitHub's published releases."""
import argparse
from datetime import datetime
import json
from pathlib import Path
import subprocess


def github(path, *flags):
    return json.loads(subprocess.check_output(['gh', 'api', 'repos/{owner}/{repo}/' + path, *flags]))


def entries(path):
    pages = github(path + '?per_page=100', '--paginate', '--slurp')
    for page in pages:
        yield from page


def published_at(release):
    return datetime.fromisoformat(release['published_at'].replace('Z', '+00:00'))


def release_info(release):
    fields = ('tag_name', 'prerelease', 'draft', 'published_at', 'body')
    result = {key: release[key] for key in fields}
    assets = []
    for asset in entries(f"releases/{release['id']}/assets"):
        if asset['state'] != 'uploaded':
            continue
        if not asset['name'] or not asset['browser_download_url'].startswith('https://') or asset['size'] < 0:
            raise ValueError('Invalid GitHub release asset')
        assets.append({
            'name': asset['name'],
            'browser_download_url': asset['browser_download_url'],
            'size': asset['size'],
            'digest': asset.get('digest'),
        })
    if not assets:
        raise ValueError(f"No uploaded assets for {release['tag_name']}")
    result['assets'] = assets
    return result


def release_index(published_tag):
    stable = github('releases/latest')
    if stable['draft'] is not False or stable['prerelease'] is not False or not stable['tag_name']:
        raise ValueError('Expected a published stable release from releases/latest')
    published_at(stable)
    expected = {stable['tag_name']}
    if published_tag:
        expected.add(published_tag)
    preview = None
    for release in entries('releases'):
        if release['draft']:
            continue
        expected.discard(release['tag_name'])
        if release['prerelease'] and (preview is None or published_at(release) > published_at(preview)):
            preview = release
    if expected:
        raise ValueError(f'Missing published releases in GitHub listing: {sorted(expected)}')
    if preview is not None:
        published_at(preview)
    return {'stable': release_info(stable), 'preview': release_info(preview) if preview else None}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--published-tag')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    data = json.dumps(release_index(args.published_tag), ensure_ascii=False, indent=2)
    args.output.write_bytes((data + '\n').encode('utf-8'))


if __name__ == '__main__':
    main()
