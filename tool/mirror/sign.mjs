import { createPrivateKey, createPublicKey, sign } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const [input, output] = process.argv.slice(2);
const key = createPrivateKey({
  key: Buffer.from(process.env.BAOCLIENT_SIGNING_KEY, 'base64'),
  type: 'pkcs8', format: 'der',
});
const publicKey = createPublicKey(key).export({ format: 'jwk' });
const expected = readFileSync(new URL('../../lib/updates.dart', import.meta.url), 'utf8')
  .match(/const mirrorPublicKey\s*=\s*'([^']+)'/)[1];
if (publicKey.crv !== 'Ed25519' || Buffer.from(publicKey.x, 'base64url').toString('base64') !== expected) {
  throw new Error('Signing key does not match the BaoClient public key');
}
const payload = JSON.stringify(JSON.parse(readFileSync(input, 'utf8')));
const signature = sign(null, Buffer.from(payload), key).toString('base64');
mkdirSync(output, { recursive: true });
writeFileSync(join(output, 'latest.json'), JSON.stringify({ payload, signature }));
writeFileSync(join(output, '_headers'), '/latest.json\n  Cache-Control: public, max-age=300, must-revalidate\n');
