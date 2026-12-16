const types = {
  exe: 'application/vnd.microsoft.portable-executable',
  zip: 'application/zip',
  deb: 'application/vnd.debian.binary-package',
  gz: 'application/gzip',
  dmg: 'application/x-apple-diskimage',
  txt: 'text/plain; charset=utf-8',
};

function error(status) {
  const headers = new Headers({ 'Cache-Control': 'no-store' });
  if (status === 405) headers.set('Allow', 'GET, HEAD');
  return new Response(null, { status, headers });
}

async function latestAsset(env, url, tag, name) {
  // This static asset ships with the Worker. Clients verify its signature.
  const manifest = await env.ASSETS.fetch(new URL('/latest.json', url));
  if (!manifest.ok) throw new Error('Missing release manifest');
  const { payload } = await manifest.json();
  const releases = JSON.parse(payload);
  if (!Array.isArray(releases) || releases.length !== 1) {
    throw new Error('Invalid release manifest');
  }
  const [release] = releases;
  if (!tag) {
    tag = release.tag_name;
    if (!/^v?\d+\.\d+\.\d+$/.test(tag)) throw new Error('Invalid release tag');
    if (name !== 'SHA256SUMS.txt') {
      if (!name.startsWith('BaoClient-')) return;
      name = name.replace('BaoClient-', `BaoClient-${tag.replace(/^v/, '')}-`);
    }
  }
  if (release.tag_name !== tag) return;
  return release.assets.find(asset =>
    asset.path === `releases/${tag}/${name}` && asset.name === name &&
    /^sha256:[0-9a-f]{64}$/.test(asset.digest) &&
    Number.isSafeInteger(asset.size) && asset.size >= 0);
}

export default {
  async fetch(request, env, ctx) {
    const head = request.method === 'HEAD';
    if (!head && request.method !== 'GET') return error(405);
    const url = new URL(request.url);
    const match = /^\/(?:releases\/(v?\d+\.\d+\.\d+)|latest)\/([A-Za-z0-9._-]+)$/.exec(url.pathname);
    if (!match || (url.search && (!match[1] || !/^\?sha256=[0-9a-f]{64}$/.test(url.search)))) {
      return error(404);
    }

    let asset;
    try {
      asset = await latestAsset(env, url, match[1], match[2]);
    } catch {
      return error(503);
    }
    if (!asset) return error(404);
    const query = `?sha256=${asset.digest.slice(7)}`;
    if (url.search && url.search !== query) return error(404);

    // Always look up a full GET, without forwarding Range or conditional headers.
    const key = new Request(`${url.origin}/${asset.path}${query}`);
    const cache = caches.default;
    let response = await cache.match(key).catch(() => undefined);
    if (response?.status !== 200) {
      let object;
      try {
        object = await env.BUCKET.get(asset.path);
      } catch {
        return error(502);
      }
      if (!object) return error(404);
      if (object.size !== asset.size) {
        await object.body.cancel();
        return error(502);
      }
      response = new Response(object.body, { headers: {
        'Content-Type': types[asset.name.split('.').pop()] ?? 'application/octet-stream',
        'Content-Length': String(asset.size),
        'Content-Disposition': `attachment; filename="${asset.name}"`,
        'Cache-Control': 'public, max-age=31536000, immutable',
      } });
      if (!head) {
        ctx.waitUntil(cache.put(key, response.clone()).catch(() => {
          // An oversized object can still be downloaded even if the cache rejects it.
        }));
      }
    }

    if (head) await response.body?.cancel();
    const headers = new Headers(response.headers);
    if (!url.search) headers.set('Cache-Control', 'no-store');
    return new Response(head ? null : response.body, { headers });
  },
};
