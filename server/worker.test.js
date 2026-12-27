import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { test } from 'node:test';
import worker, { sendAll } from './worker.js';

const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
const pem = `-----BEGIN PRIVATE KEY-----\n${Buffer.from(await crypto.subtle.exportKey('pkcs8', pair.privateKey)).toString('base64').replace(/.{64}/g, '$&\n')}\n-----END PRIVATE KEY-----\n`;
const A = 'a'.repeat(64), B = 'b'.repeat(64);

function store() {
  const map = new Map();
  return { map, list: async () => ({ keys: [...map.keys()].map(name => ({ name })) }), get: async k => map.get(k) ?? null,
    put: async (k, v) => void map.set(k, v), delete: async k => void map.delete(k) };
}
async function apple(reply) {
  const got = [];
  const server = createServer((req, res) => {
    let body = '';
    req.on('data', d => body += d).on('end', () => {
      got.push({ path: req.url, headers: req.headers, body: JSON.parse(body) });
      const [status, reason] = reply(req.url);
      res.writeHead(status).end(reason ? JSON.stringify({ reason }) : '');
    });
  });
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  return { got, url: `http://127.0.0.1:${server.address().port}`, stop: () => server.close() };
}
const base = DEVICES => ({ DEVICES, DEVICE_KEY: 'k', APNS_KEY: pem, APNS_KEY_ID: 'KID', APNS_TEAM_ID: 'TEAM', APNS_TOPIC: 'app' });
const call = (env, method, path, body, key = 'k') => worker.fetch(new Request('https://x' + path, { method, body, headers: { authorization: `Bearer ${key}` } }), env);

test('鍵が違うと受け付けない', async () => {
  const env = base(store());
  assert.equal((await call(env, 'PUT', '/device', A, 'bad')).status, 401);
  assert.equal((await call({ ...env, DEVICE_KEY: '' }, 'PUT', '/device', A, '')).status, 401);
  assert.equal(env.DEVICES.map.size, 0);
});

test('宛先を登録し、消す', async () => {
  const env = base(store());
  assert.equal((await call(env, 'PUT', '/device', 'これは宛先ではない')).status, 400);
  assert.equal((await call(env, 'PUT', '/device', A)).status, 204);
  assert.equal((await call(env, 'PUT', '/device', A)).status, 204);
  assert.deepEqual([...env.DEVICES.map.keys()], [A]);
  assert.equal((await call(env, 'DELETE', '/device', A)).status, 204);
  assert.equal(env.DEVICES.map.size, 0);
});

test('画面に出ない合図を、正しい署名で送る', async () => {
  const live = await apple(() => [200]), env = { ...base(store()), APNS_HOSTS: live.url };
  await env.DEVICES.put(A, 'new');
  assert.deepEqual(await sendAll(env), [{ status: 200, reason: '' }]);
  const [{ path, headers, body }] = live.got;
  assert.equal(path, '/3/device/' + A);
  assert.deepEqual(body, { aps: { 'content-available': 1 } });
  assert.deepEqual([headers['apns-push-type'], headers['apns-priority'], headers['apns-topic']], ['background', '5', 'app']);
  const [head, claims, signature] = headers.authorization.replace('bearer ', '').split('.');
  assert.deepEqual(JSON.parse(Buffer.from(head, 'base64url')), { alg: 'ES256', kid: 'KID' });
  assert.equal(JSON.parse(Buffer.from(claims, 'base64url')).iss, 'TEAM');
  assert.ok(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, pair.publicKey, Buffer.from(signature, 'base64url'), new TextEncoder().encode(`${head}.${claims}`)));
  live.stop();
});

test('開発用の宛先を見分けて覚え、使えない宛先は忘れる', async () => {
  const live = await apple(() => [400, 'BadDeviceToken']), dev = await apple(url => url.endsWith(A) ? [200] : [410, 'Unregistered']);
  const env = { ...base(store()), APNS_HOSTS: `${live.url},${dev.url}` };
  await env.DEVICES.put(A, 'new');
  await env.DEVICES.put(B, 'new');
  await sendAll(env);
  assert.deepEqual([...env.DEVICES.map], [[A, dev.url]]);
  await sendAll(env);
  assert.equal(live.got.length, 2);
  live.stop(); dev.stop();
});

test('鍵の設定が間違っていても宛先は消さない', async () => {
  const live = await apple(() => [403, 'InvalidProviderToken']), env = { ...base(store()), APNS_HOSTS: live.url };
  await env.DEVICES.put(A, live.url);
  assert.deepEqual(await sendAll(env), [{ status: 403, reason: 'InvalidProviderToken' }]);
  assert.equal(env.DEVICES.map.size, 1);
  live.stop();
});
