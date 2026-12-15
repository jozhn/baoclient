"""Stage verified release assets, then prune old BaoClient packages after cutover."""

import hashlib
import json
import os
from pathlib import Path
import re
import sys
import time
from urllib.request import Request, urlopen


BUCKET = 'baoclient-downloads'
STATIC = Path('.build/mirror/static/latest.json')
FEED = 'https://dl.bytegame.net/latest.json'
RELEASE_KEY = re.compile(r'releases/v?\d+\.\d+\.\d+/(?:BaoClient-[\w.-]+|SHA256SUMS\.txt)')


def r2(path, method='GET', data=None):
    account = os.environ['CLOUDFLARE_ACCOUNT_ID']
    url = f'https://api.cloudflare.com/client/v4/accounts/{account}/r2/buckets/{BUCKET}/objects'
    request = Request(url + path, method=method, data=data, headers={
        'Authorization': 'Bearer ' + os.environ['CLOUDFLARE_API_TOKEN'],
        'Content-Type': 'application/octet-stream',
    })
    return urlopen(request, timeout=120)


def inventory():
    with r2('?per_page=1000') as response:
        page = json.load(response)
    if page.get('result_info', {}).get('is_truncated') or len(page['result']) >= 1000:
        raise ValueError('Unexpected bucket size, check storage before syncing')
    return {item['key']: int(item['size']) for item in page['result']}


def stage(assets, directory):
    objects = inventory()
    # Allow both releases during the switch, including retries of a failed run.
    if sum(objects.values()) + sum(a['size'] for a in assets) > 8_000_000_000:
        raise ValueError('R2 staging would exceed the 8 GB bucket budget')
    for asset in assets:
        key = '/' + asset['path']
        file = directory / asset['name']
        print('Uploading', asset['path'], flush=True)
        with r2(key, 'PUT', file.read_bytes()) as response:
            if not json.load(response)['success']:
                raise ValueError('Upload failed: ' + key)
        with r2(key) as response:
            digest = hashlib.file_digest(response, 'sha256').hexdigest()
        if 'sha256:' + digest != asset['digest']:
            raise ValueError('R2 readback failed: ' + key)


def prune(assets):
    # Never derive deletion targets from a response supplied by the public CDN.
    expected = STATIC.read_bytes()
    request = Request(FEED, headers={'User-Agent': 'BaoClient-Mirror/1.0'})
    for attempt in range(12):
        try:
            with urlopen(request, timeout=15) as response:
                if response.read(len(expected) + 1) == expected:
                    break
        except OSError as error:
            print(f'Feed check {attempt + 1} failed: {error}', flush=True)
        time.sleep(10)
    else:
        raise ValueError('Signed feed not live, retaining previous release')
    objects = inventory()
    keep = {a['path']: a['size'] for a in assets}
    if not keep or any(objects.get(key) != size for key, size in keep.items()):
        raise ValueError('Incomplete release, retaining previous release')
    for key in objects.keys() - keep.keys():
        if RELEASE_KEY.fullmatch(key):
            print('Removing superseded asset', key, flush=True)
            with r2('/' + key, 'DELETE') as response:
                if response.status != 204 and not json.load(response)['success']:
                    raise ValueError('Removal failed: ' + key)


if __name__ == '__main__':
    release, = json.loads(json.loads(STATIC.read_bytes())['payload'])
    if sys.argv[1] == 'stage':
        stage(release['assets'], Path('dist'))
    elif sys.argv[1] == 'prune':
        prune(release['assets'])
    else:
        raise ValueError('Expected stage or prune')
