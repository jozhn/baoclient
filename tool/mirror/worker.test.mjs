import assert from 'node:assert/strict';
import test from 'node:test';
import worker from './worker.mjs';

const origin = 'https://mirror.example';
const tag = 'v1.2.3';
const hash = 'ab'.repeat(32);
const name = 'BaoClient-1.2.3-windows-x64-setup.exe';
const path = `/releases/${tag}/${name}`;
const hashed = `${path}?sha256=${hash}`;
const immutable = 'public, max-age=31536000, immutable';

function setup(t) {
  const asset = { name, path: path.slice(1), digest: `sha256:${hash}`, size: 4 };
  const release = { tag_name: tag, assets: [asset] };
  const gets = [], matches = [], puts = [], pending = [], manifests = [];
  const entries = new Map();
  const cache = {
    async match(key) {
      matches.push(key);
      const hit = entries.get(key.url);
      if (hit) return new Response(hit.body, { headers: hit.headers });
    },
    async put(key, response) {
      puts.push({ key, response });
      entries.set(key.url, { headers: response.headers, body: await response.arrayBuffer() });
    },
  };
  const previous = globalThis.caches;
  globalThis.caches = { default: cache };
  t.after(() => {
    if (previous === undefined) delete globalThis.caches;
    else globalThis.caches = previous;
  });
  const mock = {
    asset, release, gets, matches, puts, manifests, cache,
    manifest: () => Response.json({ payload: JSON.stringify([release]), signature: 'YWJj' }),
    object: () => ({ body: new Response('data').body, size: 4 }),
    fetch(url, init) {
      return worker.fetch(new Request(origin + url, init), {
        ASSETS: { async fetch(url) { manifests.push(url.href); return mock.manifest(); } },
        BUCKET: { async get(key) { gets.push(key); return mock.object(); } },
      }, { waitUntil(promise) { pending.push(promise); } });
    },
    flush: () => Promise.all(pending),
  };
  return mock;
}

test('only listed paths, exact lowercase digests and GET/HEAD reach cache or R2', async t => {
  const m = setup(t);
  for (const url of [
    '/', '/latest.json', '/private/file', `${path}/other`, path.replace(tag, 'v1.2.2'),
    path.replace(name, 'other.exe'), path.replace(name, '%42aoClient.exe'),
    `${path}?x=1`, `${path}?sha256=`, `${hashed}0`, hashed.slice(0, -1),
    `${hashed}&sha256=${hash}`, `${hashed}&x=1`, `${path}?sha256=${hash.toUpperCase()}`,
    `${path}?sha256=${'0'.repeat(64)}`,
  ]) {
    const response = await m.fetch(url);
    assert.equal(response.status, 404, url);
    assert.equal(response.headers.get('cache-control'), 'no-store');
  }
  const post = await m.fetch(hashed, { method: 'POST' });
  assert.equal(post.status, 405);
  assert.equal(post.headers.get('allow'), 'GET, HEAD');
  assert.deepEqual(m.matches, []);
  assert.deepEqual(m.gets, []);
});

test('plain and hashed GET share one immutable full response, even with Range', async t => {
  const m = setup(t);
  for (const url of [path, hashed, path]) {
    const response = await m.fetch(url, { headers: { Range: 'bytes=0-1' } });
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('cache-control'), url === path ? 'no-store' : immutable);
    assert.equal(response.headers.get('content-length'), '4');
    assert.equal(response.headers.get('content-disposition'), `attachment; filename="${name}"`);
    assert.equal(await response.text(), 'data');
    await m.flush();
  }
  assert.deepEqual(m.manifests, Array(3).fill(`${origin}/latest.json`));
  assert.deepEqual(m.gets, [m.asset.path]);
  assert.equal(m.puts.length, 1);
  assert.equal(m.puts[0].response.status, 200);
  assert.equal(m.puts[0].response.headers.get('cache-control'), immutable);
  assert.equal(m.matches.length, 3);
  for (const key of [...m.matches, m.puts[0].key]) {
    assert.equal(key.url, origin + hashed);
    assert.equal(key.method, 'GET');
    assert.equal(key.headers.has('range'), false);
  }
});

test('latest links follow the current manifest and reuse the versioned cache', async t => {
  const m = setup(t);
  const latest = '/latest/BaoClient-windows-x64-setup.exe';
  const response = await m.fetch(latest);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.equal(response.headers.get('content-disposition'), `attachment; filename="${name}"`);
  assert.equal(await response.text(), 'data');
  await m.flush();
  assert.equal(await (await m.fetch(hashed)).text(), 'data');
  assert.deepEqual(m.gets, [m.asset.path]);
  assert.equal(m.puts[0].key.url, origin + hashed);

  m.release.tag_name = '2.0.0';
  m.asset.name = 'BaoClient-2.0.0-windows-x64-setup.exe';
  m.asset.path = `releases/2.0.0/${m.asset.name}`;
  m.asset.digest = `sha256:${'cd'.repeat(32)}`;
  m.object = () => ({ body: new Response('next').body, size: 4 });
  const next = await m.fetch(latest);
  assert.equal(await next.text(), 'next');
  assert.equal(next.headers.get('content-disposition'), `attachment; filename="${m.asset.name}"`);
  assert.equal(next.headers.get('cache-control'), 'no-store');
  assert.equal((await m.fetch(path)).status, 404);
  assert.equal(m.gets.at(-1), m.asset.path);
  await m.flush();
});

test('latest checksums support HEAD and unlisted aliases never reach storage', async t => {
  const m = setup(t);
  for (const url of ['/latest/unlisted.exe', `/latest/${name}`, '/latest/BaoClient-other.zip',
    '/latest/BaoClient-windows-x64-setup.exe?sha256=' + hash, '/latest/extra/file']) {
    assert.equal((await m.fetch(url)).status, 404);
  }
  m.asset.name = 'SHA256SUMS.txt';
  assert.equal((await m.fetch('/latest/SHA256SUMS.txt')).status, 404);
  assert.deepEqual(m.gets, []);
  m.asset.path = `releases/${tag}/SHA256SUMS.txt`;
  const response = await m.fetch('/latest/SHA256SUMS.txt', { method: 'HEAD' });
  assert.equal(response.status, 200);
  assert.equal(response.body, null);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.deepEqual(m.gets, [m.asset.path]);
});

test('a new manifest invalidates the previous digest before cache lookup', async t => {
  const m = setup(t);
  assert.equal(await (await m.fetch(hashed)).text(), 'data');
  await m.flush();
  const next = 'cd'.repeat(32);
  m.asset.digest = `sha256:${next}`;
  m.object = () => ({ body: new Response('next').body, size: 4 });
  assert.equal((await m.fetch(hashed)).status, 404);
  assert.equal(await (await m.fetch(path)).text(), 'next');
  await m.flush();
  assert.deepEqual(m.matches.map(key => key.url), [origin + hashed, `${origin}${path}?sha256=${next}`]);
  assert.equal(m.gets.length, 2);
});

test('HEAD on miss cancels the body and never populates an empty entry', async t => {
  const m = setup(t);
  let canceled = false;
  const get = m.object;
  m.object = () => ({ size: 4, body: new ReadableStream({ cancel() { canceled = true; } }) });
  const cold = await m.fetch(path, { method: 'HEAD' });
  assert.equal(cold.status, 200);
  assert.equal(cold.body, null);
  assert.equal(cold.headers.get('content-length'), '4');
  assert.equal(cold.headers.get('cache-control'), 'no-store');
  assert.equal(canceled, true);
  assert.equal(m.puts.length, 0);
  m.object = get;
  assert.equal(await (await m.fetch(path)).text(), 'data');
  await m.flush();
  const hit = await m.fetch(hashed, { method: 'HEAD' });
  assert.equal(hit.body, null);
  assert.equal(hit.headers.get('cache-control'), immutable);
  assert.equal(hit.headers.get('content-length'), '4');
  assert.equal(m.gets.length, 2);
});

test('invalid manifests fail closed before cache or R2', async t => {
  const m = setup(t);
  for (const manifest of [
    () => new Response(null, { status: 404 }), () => Response.json([m.release]),
    () => Response.json({ payload: 'invalid' }),
    () => Response.json({ payload: JSON.stringify([m.release, m.release]) }),
  ]) {
    m.manifest = manifest;
    assert.equal((await m.fetch(path)).status, 503);
  }
  assert.equal(m.matches.length, 0);
  assert.equal(m.gets.length, 0);
});

test('missing, unavailable and wrong-sized objects never enter cache', async t => {
  const m = setup(t);
  for (const [object, status] of [
    [() => null, 404], [() => { throw new Error('offline'); }, 502],
    [() => ({ size: 1, body: new Response('x').body }), 502],
  ]) {
    m.object = object;
    const response = await m.fetch(hashed);
    assert.equal(response.status, status);
    assert.equal(response.headers.get('cache-control'), 'no-store');
  }
  assert.equal(m.gets.length, 3);
  assert.equal(m.puts.length, 0);
});

test('GET streams before the object ends and tolerates cache failures', { timeout: 3000 }, async t => {
  const m = setup(t);
  let stream;
  m.object = () => ({ size: 4, body: new ReadableStream({ start(c) { stream = c; } }) });
  m.cache.match = async () => { throw new Error('unavailable'); };
  m.cache.put = async (_, response) => {
    await response.arrayBuffer();
    throw new Error('too large');
  };
  const response = await m.fetch(hashed);
  const reader = response.body.getReader();
  stream.enqueue(new Uint8Array([1, 2]));
  assert.deepEqual((await reader.read()).value, new Uint8Array([1, 2]));
  stream.enqueue(new Uint8Array([3, 4]));
  stream.close();
  assert.deepEqual((await reader.read()).value, new Uint8Array([3, 4]));
  assert.equal((await reader.read()).done, true);
  await m.flush();
  assert.equal(m.gets.length, 1);
});

test('platform packages and checksums have appropriate content types', async t => {
  const m = setup(t);
  for (const [file, type] of [
    [name, 'application/vnd.microsoft.portable-executable'], ['portable.zip', 'application/zip'],
    ['linux.deb', 'application/vnd.debian.binary-package'], ['linux.tar.gz', 'application/gzip'],
    ['macos.dmg', 'application/x-apple-diskimage'], ['SHA256SUMS.txt', 'text/plain; charset=utf-8'],
  ]) {
    m.asset.name = file;
    m.asset.path = `releases/${tag}/${file}`;
    const response = await m.fetch(`/${m.asset.path}`, { method: 'HEAD' });
    assert.equal(response.headers.get('content-type'), type);
  }
});
