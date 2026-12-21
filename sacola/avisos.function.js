import { createClient } from 'npm:@supabase/supabase-js@2';
const db = createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'));
const cors = { 'Access-Control-Allow-Origin': 'https://omisael-crypto.github.io', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const reply = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
const b64 = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const text = (value) => b64(new TextEncoder().encode(JSON.stringify(value)));
const allowed = (host) => host === 'fcm.googleapis.com' || host.endsWith('.push.apple.com') || host.endsWith('.push.services.mozilla.com') || host.endsWith('.notify.windows.com');
async function config() {
  const found = await db.from('push_config').select('*').eq('id', 1).maybeSingle();
  if (found.data) return found.data;
  const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign']);
  const public_key = b64(await crypto.subtle.exportKey('raw', pair.publicKey));
  const private_jwk = await crypto.subtle.exportKey('jwk', pair.privateKey);
  await db.from('push_config').insert({ id: 1, public_key, private_jwk });
  return (await db.from('push_config').select('*').eq('id', 1).single()).data;
}
async function send(endpoint, cfg) {
  const url = new URL(endpoint);
  if (url.protocol !== 'https:' || !allowed(url.hostname)) return 0;
  const key = await crypto.subtle.importKey('jwk', cfg.private_jwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const unsigned = text({ typ: 'JWT', alg: 'ES256' }) + '.' + text({ aud: url.origin, exp: Math.floor(Date.now() / 1000) + 43200, sub: 'https://omisael-crypto.github.io/resolve-aqui-demo/sacola/' });
  const signature = b64(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(unsigned)));
  const response = await fetch(endpoint, { method: 'POST', headers: { Authorization: 'vapid t=' + unsigned + '.' + signature + ', k=' + cfg.public_key, TTL: '3600', Urgency: 'high' } });
  if (response.status === 404 || response.status === 410) await db.from('push_subs').delete().eq('endpoint', endpoint);
  return response.ok ? 1 : 0;
}
Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: cors });
  const token = (request.headers.get('Authorization') || '').replace('Bearer ', '');
  const user = (await db.auth.getUser(token)).data.user;
  if (!user) return reply({ error: 'login' }, 401);
  const body = await request.json().catch(() => ({}));
  const cfg = await config();
  if (body.action === 'key') return reply({ key: cfg.public_key });
  if (body.action !== 'notify') return reply({ error: 'action' }, 400);
  const claimed = await db.from('sacola_orders').update({ push_sent_at: new Date().toISOString() }).eq('id', body.order_id).eq('customer_id', user.id).eq('status', 'open').is('push_sent_at', null).select('id');
  if (!claimed.data || !claimed.data.length) return reply({ sent: 0 });
  const approved = await db.from('providers').select('id').eq('status', 'approved').neq('id', user.id);
  const ids = (approved.data || []).map((p) => p.id);
  const subs = await db.from('push_subs').select('endpoint').in('user_id', ids);
  const results = await Promise.all((subs.data || []).map((s) => send(s.endpoint, cfg).catch(() => 0)));
  return reply({ sent: results.reduce((a, b) => a + b, 0) });
});
