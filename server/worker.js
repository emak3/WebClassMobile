// アプリに、WebClass を確認するきっかけの合図を送る。Cloudflare Workers で動く。
// 持つのは端末への宛先だけで、WebClass の ID、パスワード、内容は受け取らない。
const HOSTS = ['https://api.push.apple.com', 'https://api.sandbox.push.apple.com'];

const encode = data => btoa(typeof data === 'string' ? data : String.fromCharCode(...new Uint8Array(data)))
  .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** Apple に見せる署名。1時間まで使える */
export async function sign(env, now = Date.now()) {
  const pem = env.APNS_KEY.replace(/-----[^-]+-----/g, '').replace(/\\n|\s/g, '');
  const key = await crypto.subtle.importKey('pkcs8', Uint8Array.from(atob(pem), c => c.charCodeAt(0)),
    { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const body = encode(JSON.stringify({ alg: 'ES256', kid: env.APNS_KEY_ID })) + '.' +
    encode(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: Math.floor(now / 1000) }));
  return body + '.' + encode(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(body)));
}

const push = (env, jwt, host, device) => fetch(`${host}/3/device/${device}`, {
  method: 'POST',
  headers: {
    authorization: `bearer ${jwt}`, 'apns-topic': env.APNS_TOPIC, 'apns-push-type': 'background', 'apns-priority': '5',
    // 届けられなかった合図は次のものだけあればよい
    'apns-expiration': String(Math.floor(Date.now() / 1000) + 1200), 'apns-collapse-id': 'check',
  },
  body: JSON.stringify({ aps: { 'content-available': 1 } }),
});

/** すべての端末に送る。宛先がどちらの環境のものかは、最初に届いたほうを覚える */
export async function sendAll(env) {
  const { keys } = await env.DEVICES.list();
  if (!keys.length) return [];
  const jwt = await sign(env), hosts = env.APNS_HOSTS ? env.APNS_HOSTS.split(',') : HOSTS;
  return Promise.all(keys.map(async ({ name }) => {
    const known = hosts.indexOf(await env.DEVICES.get(name));
    let status = 0, reason = '';
    for (const host of known >= 0 ? [hosts[known]] : hosts) {
      const response = await push(env, jwt, host, name);
      status = response.status;
      reason = status === 200 ? '' : (await response.json().catch(() => ({}))).reason || '';
      if (status === 200 && known < 0) await env.DEVICES.put(name, host);
      if (reason !== 'BadDeviceToken') break;
    }
    // アプリを消した端末や、使えなくなった宛先は忘れる
    if (status === 410 || reason === 'BadDeviceToken') await env.DEVICES.delete(name);
    if (status !== 200) console.log('push failed', status, reason);
    return { status, reason };
  }));
}

async function same(a, b) {
  const hash = async s => new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)));
  const [x, y] = await Promise.all([hash(a), hash(b)]);
  return x.reduce((d, v, i) => d | (v ^ y[i]), 0) === 0;
}

export default {
  async fetch(request, env) {
    if (!env.DEVICE_KEY || !await same(request.headers.get('authorization') || '', `Bearer ${env.DEVICE_KEY}`)) return new Response(null, { status: 401 });
    const path = new URL(request.url).pathname;
    if (path === '/device' && ['PUT', 'DELETE'].includes(request.method)) {
      const device = (await request.text()).trim();
      if (!/^[0-9a-f]{64,200}$/.test(device)) return new Response(null, { status: 400 });
      if (request.method === 'DELETE') await env.DEVICES.delete(device);
      else if (await env.DEVICES.get(device) === null) {
        if ((await env.DEVICES.list()).keys.length >= 10) return new Response(null, { status: 409 });
        await env.DEVICES.put(device, 'new');
      }
      return new Response(null, { status: 204 });
    }
    // 動作の確認用に、今すぐ合図を送る
    if (path === '/send' && request.method === 'POST') return Response.json(await sendAll(env));
    return new Response(null, { status: 404 });
  },
  async scheduled(event, env, context) { context.waitUntil(sendAll(env)); },
};
