"""Build the stable feed from GitHub metadata and verify its release files."""

import hashlib
import json
from pathlib import Path
import re
import sys


def prepare(release):
    tag = release['tag_name']
    if release['draft'] or release['prerelease'] or not re.fullmatch(r'v?\d+\.\d+\.\d+', tag):
        raise ValueError('Only stable releases can be mirrored')
    prefix = 'BaoClient-' + tag.removeprefix('v') + '-'
    expected = {
        prefix + target + extension
        for target, extensions in [
            ('windows-x64', ('-setup.exe', '-portable.zip')),
            ('windows-arm64', ('-setup.exe', '-portable.zip')),
            ('linux-amd64', ('.deb', '.tar.gz')),
            ('linux-arm64', ('.deb', '.tar.gz')),
            ('macos-universal', ('.dmg', '.zip')),
        ]
        for extension in extensions
    }
    manifest = {key: release[key] for key in (
        'tag_name', 'name', 'body', 'draft', 'prerelease', 'published_at', 'html_url'
    )}
    assets = {a['name']: a for a in release['assets'] if a['state'] == 'uploaded'}
    required = expected | {'SHA256SUMS.txt'}
    if required - assets.keys():
        raise ValueError(f'Missing assets: {required - assets.keys()}')
    manifest['assets'] = []
    for name in sorted(required):
        asset = assets[name]
        if not re.fullmatch(r'sha256:[0-9a-f]{64}', asset.get('digest') or '') or asset['size'] <= 0:
            raise ValueError(f'Invalid asset metadata: {name}')
        manifest['assets'].append({
            'name': name, 'size': asset['size'], 'digest': asset['digest'],
            'state': 'uploaded', 'path': f'releases/{tag}/{name}',
        })
    return manifest


def verify(manifest, directory):
    sums = {}
    for line in (directory / 'SHA256SUMS.txt').read_text(encoding='utf-8-sig').splitlines():
        digest, name = line.split()
        sums[name] = digest
    if set(sums) != {a['name'] for a in manifest['assets']} - {'SHA256SUMS.txt'}:
        raise ValueError('Unexpected checksum manifest')
    for asset in manifest['assets']:
        name = asset['name']
        path = directory / name
        with path.open('rb') as stream:
            digest = hashlib.file_digest(stream, 'sha256').hexdigest()
        if (path.stat().st_size != asset['size'] or asset['digest'] != 'sha256:' + digest or
                (name in sums and sums[name] != digest)):
            raise ValueError(f'Invalid asset: {name}')


if __name__ == '__main__':
    manifest = prepare(json.loads(Path(sys.argv[1]).read_bytes()))
    if len(sys.argv) == 3:
        verify(manifest, Path(sys.argv[2]))
    else:
        Path('manifest.json').write_text(json.dumps([manifest], ensure_ascii=False), encoding='utf-8')
    print(manifest['tag_name'])
