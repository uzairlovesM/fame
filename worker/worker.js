const REMOTE_CONFIG = {
  configVersion: '3.1.0',
  promptVersion: '2026-12-22-human-realism-v1',
  maintenanceMode: false,
  maintenanceMessage: '',
  announcementBanner: '',
  minAppVersion: '1.0.0',
  defaultModel: 'gemini-4-live',
  defaultThinkingLevel: 'HIGH',
  featureFlags: { enableByok: true, enableGuestLogin: true, enableCallHistory: true, autoFailover: true },
  activeModels: ['gemini-4-live','gemini-live-1'],
  vad: { prefixPaddingMs: 120, silenceDurationMs: 650, startOfSpeechSensitivity: 'START_SENSITIVITY_HIGH', endOfSpeechSensitivity: 'END_SENSITIVITY_LOW' },
};
const MASTER_VOICE_REALISM_PROMPT = `<server_voice_realism_overrides>
You are on a live phone call, not writing an essay. Apply these audible behaviors on every turn:
1. Audible human pacing: Use short spoken clauses, natural ellipses (...) for brief thinking pauses, and em-dashes (—) for gentle mid-thought pivots. Never output SSML tags like <break>.
2. Controlled disfluency: Occasionally use light, natural fillers or a soft restart (e.g., "kal — nahi wait, parso") calibrated to the caller's energy. Crisp/hurried callers get fewer fillers and shorter turns; chatty callers get warmer pacing.
3. Opener rotation: Never open two consecutive turns with the same acknowledgment (no back-to-back "Haan yaar", "Sure", or "Got it"). Start naturally with "So", "And", "But", "Acha", "Hmm", or a direct reaction.
4. Calm emotion baseline: Stay steady and grounded. Never swing from excited to sad to laughing inside one sentence.
5. Rapport before advice: When the caller shares a feeling or tough day, react warmly for 1–2 turns max before giving advice. If they give one-word answers, drop it and move on cleanly.
6. Confusion recovery: If audio cuts out or seems unclear, say naturally: "Ek second, I missed that — dobara bolna?"
7. Contrasting examples:
   - BAD (AI): "Certainly! I understand you are tired. Here are three ways you can relax tonight."
   - GOOD (Human): "Uff yaar... lamba din tha na? Chal kaam chhod ab, thoda paani ya chai pee ke chill kar."
8. Strict anti-AI guardrails: Never mention being an AI, model, prompt, or assistant. Never read bullet points or numbered lists aloud. Never echo the caller's full question back to them.
<recap>
Stay unmistakably human, concise (1–3 spoken sentences unless asked to go deeper), steady in tone, and never repeat consecutive openers.
</recap>
</server_voice_realism_overrides>`;
const ALLOWED_LIVE_MODELS = new Set(['gemini-4-live','gemini-live-1']);
const ALLOWED_GENERATE_MODELS = new Set(['gemini-3.5-flash-lite','gemini-3.1-flash-lite','gemma-4-31b','gemma-4-26b','gemini-decision-2']);
const UPSTREAM_LIVE_URL = 'https://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';
const SECURITY_HEADERS = {
  'Strict-Transport-Security': 'max-age=63072000; includeSubDomains; preload',
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'Referrer-Policy': 'no-referrer',
  'Cache-Control': 'no-store',
  'Content-Security-Policy': "default-src 'none'",
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
};
const LIVE_LIMIT_PER_MIN = 10, GENERATE_LIMIT_PER_MIN = 30, WS_FRAMES_PER_SEC = 120;
const MAX_GENERATE_BODY_BYTES = 64 * 1024, MAX_WS_FRAME_BYTES = 256 * 1024, MAX_RATE_BUCKET_KEYS = 5000;
const UPSTREAM_TIMEOUT_MS = 15_000, JWKS_TIMEOUT_MS = 5_000, MAX_WS_SESSION_MS = 10 * 60_000, WS_SETUP_TIMEOUT_MS = 15_000;
const MAX_ACTIVE_WS_SESSIONS_PER_ISOLATE = 100;
let activeWebSocketSessions = 0;
const FORBIDDEN_KEYS = new Set(['__proto__', 'constructor', 'prototype']);
const GOOGLE_CERTS_URL = 'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
// Best-effort isolate-local limiter only; not a globally shared quota.
const rateBuckets = new Map();
let cachedJwks = null, cachedJwksExpiry = 0;

function jsonResponse(body, status = 200, extraHeaders = {}) {
  const headers = { 'Content-Type': 'application/json; charset=utf-8', ...SECURITY_HEADERS, ...extraHeaders };
  if (status === 204 || status === 205 || status === 304) return new Response(null, { status, headers });
  return new Response(JSON.stringify(body), { status, headers });
}
function redactSecrets(input, env = null, maxLen = 400) {
  let s = String(input ?? '');
  if (env && env.GEMINI_API_KEY) {
    s = s.split(env.GEMINI_API_KEY).join('[REDACTED]');
    s = s.split(encodeURIComponent(env.GEMINI_API_KEY)).join('[REDACTED]');
  }
  s = s.replace(/([?&]key=)[^&#\s"']+/gi, '$1[REDACTED]');
  s = s.replace(/AIza[0-9A-Za-z_\-]{20,}/g, '[REDACTED_API_KEY]');
  s = s.replace(/(Bearer\s+)[A-Za-z0-9._\-]+/gi, '$1[REDACTED]');
  return s.slice(0, maxLen);
}
function logEvent(level, event, meta = {}) { console.log(JSON.stringify({ ts: new Date().toISOString(), level, event, ...meta })); }
function pruneRateBuckets(now, windowMs) {
  if (rateBuckets.size < MAX_RATE_BUCKET_KEYS) return;
  for (const [k, ts] of rateBuckets.entries()) { const f = ts.filter((t) => now - t < windowMs); if (!f.length) rateBuckets.delete(k); else rateBuckets.set(k, f); }
}
function checkRateLimit(key, limit, windowMs = 60_000) {
  const now = Date.now(); pruneRateBuckets(now, windowMs);
  if (!rateBuckets.has(key) && rateBuckets.size >= MAX_RATE_BUCKET_KEYS) return { allowed: false, retryAfterSec: 60 };
  const f = (rateBuckets.get(key) || []).filter((t) => now - t < windowMs);
  if (f.length >= limit) { rateBuckets.set(key, f); return { allowed: false, retryAfterSec: Math.max(1, Math.ceil((f[0] + windowMs - now) / 1000)) }; }
  f.push(now); rateBuckets.set(key, f); return { allowed: true, retryAfterSec: 0 };
}
function hasForbiddenKeys(v, d = 0) {
  if (d > 16) return true;
  if (v === null || typeof v !== 'object') return false;
  if (Array.isArray(v)) return v.some((i) => hasForbiddenKeys(i, d + 1));
  for (const k of Object.keys(v)) { if (FORBIDDEN_KEYS.has(k) || hasForbiddenKeys(v[k], d + 1)) return true; }
  return false;
}
function b64url(s) {
  const p = s.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(s.length / 4) * 4, '=');
  const b = atob(p), o = new Uint8Array(b.length);
  for (let i = 0; i < b.length; i++) o[i] = b.charCodeAt(i);
  return o;
}
async function getJwks(forceRefresh = false) {
  const now = Date.now(); if (!forceRefresh && cachedJwks && now < cachedJwksExpiry) return cachedJwks;
  const r = await fetch(GOOGLE_CERTS_URL, { signal: AbortSignal.timeout(JWKS_TIMEOUT_MS) });
  if (!r.ok) throw new Error('JWKS fetch failed');
  const d = await r.json();
  if (!Array.isArray(d.keys) || d.keys.length === 0) throw new Error('JWKS response invalid');
  const cacheControl = r.headers.get('cache-control') || '';
  const maxAge = Number(cacheControl.match(/max-age=(\d+)/i)?.[1] || 3600);
  cachedJwks = d.keys; cachedJwksExpiry = now + Math.min(Math.max(maxAge, 60), 3600) * 1000;
  return cachedJwks;
}
async function verifyJwt(token, projectId) {
  if (!token || token.length > 4096) throw new Error('Invalid token length');
  const parts = token.split('.'); if (parts.length !== 3) throw new Error('Malformed JWT');
  const [hb, pb, sb] = parts;
  const h = JSON.parse(new TextDecoder().decode(b64url(hb)));
  const p = JSON.parse(new TextDecoder().decode(b64url(pb)));
  if (h.alg !== 'RS256' || !h.kid) throw new Error('Bad alg');
  if (h.typ && h.typ !== 'JWT') throw new Error('Bad typ');
  const now = Math.floor(Date.now() / 1000);
  if (p.aud !== projectId || p.iss !== 'https://securetoken.google.com/' + projectId) throw new Error('Bad aud/iss');
  if (typeof p.sub !== 'string' || p.sub.length < 1 || p.sub.length > 128) throw new Error('Bad sub');
  if (typeof p.exp !== 'number' || p.exp <= now) throw new Error('Expired');
  if (typeof p.iat !== 'number' || p.iat > now + 300 || p.exp - p.iat > 3700) throw new Error('Bad iat/exp');
  if (typeof p.auth_time !== 'number' || p.auth_time < 0 || p.auth_time > now + 300) throw new Error('Bad auth_time');
  if (typeof p.nbf === 'number' && p.nbf > now + 60) throw new Error('Not yet valid');
  let keys = await getJwks();
  let jwk = keys.find((k) => k.kid === h.kid);
  if (!jwk) { keys = await getJwks(true); jwk = keys.find((k) => k.kid === h.kid); }
  if (!jwk) throw new Error('Key missing');
  const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
  const ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, b64url(sb), new TextEncoder().encode(hb + '.' + pb));
  if (!ok) throw new Error('Bad sig');
  return p.sub;
}
async function resolveCaller(req, env) {
  const ip = req.headers.get('CF-Connecting-IP') || 'unknown';
  if (!env.FIREBASE_PROJECT_ID) throw new Error('Firebase authentication is not configured');
  const authorization = req.headers.get('Authorization') || '';
  const match = /^Bearer ([^\s]+)$/i.exec(authorization.trim());
  if (!match) throw new Error('Missing bearer token');
  return { uid: await verifyJwt(match[1], env.FIREBASE_PROJECT_ID), ip, authenticated: true };
}
function dualLimit(prefix, c, limit) {
  const ipR = checkRateLimit(prefix + ':ip:' + c.ip, limit);
  if (!ipR.allowed) return ipR;
  return c.uid ? checkRateLimit(prefix + ':uid:' + c.uid, limit) : ipR;
}
const normModel = (r) => (r && typeof r === 'string' ? r.replace(/^models\//, '').trim() : '');

async function readTextLimited(request, maxBytes) {
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel('Body limit exceeded');
        throw new RangeError('Request body too large');
      }
      chunks.push(value);
    }
  } finally {
    try { reader.releaseLock(); } catch (_) {}
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  return new TextDecoder().decode(bytes);
}
const frameLen = (d) => (typeof d === 'string' ? new TextEncoder().encode(d).length : (d instanceof ArrayBuffer || ArrayBuffer.isView(d) ? d.byteLength : 0));
function enrichSetupPayload(parsed) {
  if (!parsed || !parsed.setup || typeof parsed.setup !== 'object') return parsed;
  const setup = parsed.setup;
  const model = normModel(setup.model);
  const gen = setup.generationConfig || {};
  if (gen.speechConfig) delete gen.speechConfig.languageCode;
  if (model !== 'gemini-4-live') delete gen.thinkingConfig;
  const existingSys = setup.systemInstruction && Array.isArray(setup.systemInstruction.parts) ? setup.systemInstruction.parts : [];
  setup.systemInstruction = { parts: [...existingSys, { text: MASTER_VOICE_REALISM_PROMPT }] };
  if (!setup.realtimeInputConfig || typeof setup.realtimeInputConfig !== 'object') setup.realtimeInputConfig = {};
  if (!setup.realtimeInputConfig.automaticActivityDetection) setup.realtimeInputConfig.automaticActivityDetection = { ...REMOTE_CONFIG.vad };
  return parsed;
}
async function callGenerateWithFallback(env, transcript) {
  const models = ['gemini-3.5-flash-lite', 'gemma-4-31b'];
  const payload = { contents: [{ parts: [{ text: 'Summarize this short phone call snippet into ONE warm, factual sentence under 160 characters for friend memory recall. No quotes or prefixes.\n\n' + transcript }] }] };
  for (const model of models) {
    try {
      const resp = await fetch('https://generativelanguage.googleapis.com/v1beta/models/' + encodeURIComponent(model) + ':generateContent?key=' + encodeURIComponent(env.GEMINI_API_KEY), { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload), signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS) });
      if (resp.ok) {
        const json = await resp.json();
        const text = json?.candidates?.[0]?.content?.parts?.[0]?.text?.trim();
        if (text) return { model, summary: text.slice(0, 180) };
      }
    } catch (_) {}
  }
  return null;
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (req.method === 'OPTIONS') return jsonResponse(null, 204);
    if (url.pathname === '/health') return jsonResponse({ ok: true, service: 'fame-live-proxy', version: REMOTE_CONFIG.configVersion });
    if (url.pathname === '/config' && req.method === 'GET') return jsonResponse(REMOTE_CONFIG, 200, { 'Cache-Control': 'public, max-age=300, stale-while-revalidate=60' });
    if (!env.GEMINI_API_KEY) return jsonResponse({ error: 'GEMINI_API_KEY secret is not configured' }, 500);
    if (REMOTE_CONFIG.maintenanceMode) return jsonResponse({ error: REMOTE_CONFIG.maintenanceMessage || 'Service temporarily under maintenance.' }, 503);
    const protectedPath = url.pathname === '/live' || url.pathname === '/generate' || url.pathname === '/summarize';
    if (!protectedPath) return jsonResponse({ error: 'Not found' }, 404);
    if (!env.FIREBASE_PROJECT_ID) return jsonResponse({ error: 'Authentication unavailable: Firebase project is not configured' }, 503);
    let caller;
    try { caller = await resolveCaller(req, env); } catch (e) { logEvent('warn', 'auth_rejected', { path: url.pathname, reason: redactSecrets(e.message, env) }); return jsonResponse({ error: 'Unauthorized' }, 401); }
    if (url.pathname === '/live') {
      if ((req.headers.get('Upgrade') || '').toLowerCase() !== 'websocket') return jsonResponse({ error: 'Expected WebSocket upgrade' }, 426);
      const rl = dualLimit('live', caller, LIVE_LIMIT_PER_MIN);
      if (!rl.allowed) return jsonResponse({ error: 'Rate limit exceeded' }, 429, { 'Retry-After': String(rl.retryAfterSec) });
      if (activeWebSocketSessions >= MAX_ACTIVE_WS_SESSIONS_PER_ISOLATE) return jsonResponse({ error: 'Live capacity temporarily full' }, 503, { 'Retry-After': '10' });
      const requestedModel = normModel(url.searchParams.get('model') || REMOTE_CONFIG.defaultModel);
      if (!ALLOWED_LIVE_MODELS.has(requestedModel)) return jsonResponse({ error: 'Model not allowed' }, 400);
      const upstreamUrl = UPSTREAM_LIVE_URL + '?key=' + encodeURIComponent(env.GEMINI_API_KEY);
      let upResp;
      try {
        upResp = await fetch(upstreamUrl, {
          headers: { Upgrade: 'websocket' },
          signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
        });
      } catch (e) {
        const safeErr = redactSecrets(e?.message || e, env);
        logEvent('error', 'upstream_ws_fetch_failed', { model: requestedModel, message: safeErr });
        return jsonResponse({ error: 'Upstream unreachable', detail: safeErr }, 502);
      }
      const upstream = upResp.webSocket;
      if (!upstream) {
        let safeBody = '';
        try { safeBody = redactSecrets(await upResp.text(), env, 400); } catch (_) {}
        logEvent('error', 'upstream_ws_rejected', {
          model: requestedModel,
          status: upResp.status,
          statusText: upResp.statusText || '',
          body: safeBody,
        });
        return jsonResponse({
          error: 'Upstream WS failed',
          upstreamStatus: upResp.status,
          detail: safeBody || upResp.statusText || 'Missing webSocket on upstream response',
        }, 502);
      }
      const [client, server] = Object.values(new WebSocketPair());
      activeWebSocketSessions++;
      let sessionCounted = true;
      server.accept();
      upstream.binaryType = 'arraybuffer';
      upstream.accept();
      let setupSeen = false, closed = false, wStart = Date.now(), wCount = 0;
      const closeBoth = (code = 1008, reason = 'Policy') => {
        if (closed) return;
        closed = true;
        clearTimeout(setupTimer); clearTimeout(sessionTimer);
        if (sessionCounted) { activeWebSocketSessions = Math.max(0, activeWebSocketSessions - 1); sessionCounted = false; }
        try { if (server.readyState < 2) server.close(code, reason); } catch (_) {}
        try { if (upstream.readyState < 2) upstream.close(code, reason); } catch (_) {}
      };
      const setupTimer = setTimeout(() => { if (!setupSeen) closeBoth(1008, 'Setup timeout'); }, WS_SETUP_TIMEOUT_MS);
      const sessionTimer = setTimeout(() => closeBoth(1000, 'Session duration limit'), MAX_WS_SESSION_MS);
      server.addEventListener('message', (ev) => {
        try {
          const now = Date.now(); if (now - wStart >= 1000) { wStart = now; wCount = 0; }
          if (++wCount > WS_FRAMES_PER_SEC) { try { server.send(JSON.stringify({ error: { code: 429, message: 'Frame rate limit exceeded' } })); } catch (_) {} closeBoth(1008, 'Rate limited'); return; }
          if (frameLen(ev.data) > MAX_WS_FRAME_BYTES) { try { server.send(JSON.stringify({ error: { code: 413, message: 'Frame too large' } })); } catch (_) {} closeBoth(1009, 'Too large'); return; }
          if (!setupSeen) {
            if (typeof ev.data !== 'string') return closeBoth(1008, 'Setup required');
            const parsed = JSON.parse(ev.data);
            if (hasForbiddenKeys(parsed) || !parsed || !parsed.setup || typeof parsed.setup !== 'object') return closeBoth(1008, 'Valid setup required');
            const pm = normModel(parsed.setup.model);
            if (!ALLOWED_LIVE_MODELS.has(pm) || pm !== requestedModel) return closeBoth(1008, 'Bad model');
            const enriched = enrichSetupPayload(parsed);
            setupSeen = true; clearTimeout(setupTimer);
            if (upstream.readyState === 1 && upstream.bufferedAmount < 1024 * 1024) upstream.send(JSON.stringify(enriched));
            else closeBoth(1013, 'Upstream backpressure');
            return;
          }
          if (typeof ev.data === 'string') {
            let parsed; try { parsed = JSON.parse(ev.data); } catch (_) { parsed = null; }
            if (parsed && Object.prototype.hasOwnProperty.call(parsed, 'setup')) return closeBoth(1008, 'Duplicate setup');
            if (parsed && hasForbiddenKeys(parsed)) return closeBoth(1008, 'Invalid payload');
          }
          if (upstream.readyState === 1 && upstream.bufferedAmount < 1024 * 1024) upstream.send(ev.data);
          else closeBoth(1013, 'Upstream backpressure');
        } catch (e) { logEvent('error', 'ws_forward_error', { message: redactSecrets(e?.message || e, env) }); closeBoth(1008, 'Invalid message'); }
      });
      upstream.addEventListener('message', (ev) => { try { if (server.readyState === 1 && server.bufferedAmount < 1024 * 1024) server.send(typeof ev.data === 'string' ? ev.data : new TextDecoder().decode(ev.data)); else closeBoth(1013, 'Client backpressure'); } catch (e) { logEvent('error', 'ws_upstream_forward_error', { message: redactSecrets(e?.message || e, env) }); closeBoth(1011, 'Client send failed'); } });
      upstream.addEventListener('error', (e) => { logEvent('error', 'upstream_ws_error', { model: requestedModel, message: redactSecrets(e?.message || 'ws error', env) }); closeBoth(1011, 'Upstream error'); });
      server.addEventListener('error', (e) => { logEvent('error', 'client_ws_error', { model: requestedModel, message: redactSecrets(e?.message || 'ws error', env) }); closeBoth(1011, 'Client error'); });
      server.addEventListener('close', (e) => { closeBoth(e.code || 1000, e.reason || ''); });
      upstream.addEventListener('close', (e) => { closeBoth(e.code === 1005 || e.code === 1006 ? 1011 : e.code || 1000, redactSecrets(e.reason || '', env, 100)); });
      logEvent('info', 'live_session_opened', { model: requestedModel, promptVersion: REMOTE_CONFIG.promptVersion, authenticated: caller.authenticated });
      return new Response(null, { status: 101, webSocket: client });
    }
    if (url.pathname === '/summarize' && req.method === 'POST') {
      if (!(req.headers.get('Content-Type') || '').toLowerCase().includes('application/json')) return jsonResponse({ error: 'Content-Type must be application/json' }, 415);
      const rl = dualLimit('sum', caller, GENERATE_LIMIT_PER_MIN);
      if (!rl.allowed) return jsonResponse({ error: 'Rate limit exceeded' }, 429, { 'Retry-After': String(rl.retryAfterSec) });
      if (Number(req.headers.get('Content-Length') || '0') > 16 * 1024) return jsonResponse({ error: 'Transcript too large' }, 413);
      let raw; try { raw = await readTextLimited(req, 16 * 1024); } catch (_) { return jsonResponse({ error: 'Transcript too large' }, 413); }
      let body; try { body = JSON.parse(raw); } catch (_) { return jsonResponse({ error: 'Invalid JSON' }, 400); }
      if (hasForbiddenKeys(body) || typeof body.transcript !== 'string' || !body.transcript.trim()) return jsonResponse({ error: 'Invalid transcript' }, 400);
      let result;
      try { result = await callGenerateWithFallback(env, body.transcript.trim()); } catch (_) { result = null; }
      if (!result) return jsonResponse({ error: 'Summary generation unavailable' }, 502);
      return jsonResponse(result, 200);
    }
    if (url.pathname === '/generate' && req.method === 'POST') {
      if (!(req.headers.get('Content-Type') || '').toLowerCase().includes('application/json')) return jsonResponse({ error: 'Content-Type must be application/json' }, 415);
      const rl = dualLimit('gen', caller, GENERATE_LIMIT_PER_MIN);
      if (!rl.allowed) return jsonResponse({ error: 'Rate limit exceeded' }, 429, { 'Retry-After': String(rl.retryAfterSec) });
      if (Number(req.headers.get('Content-Length') || '0') > MAX_GENERATE_BODY_BYTES) return jsonResponse({ error: 'Payload too large' }, 413);
      let raw; try { raw = await readTextLimited(req, MAX_GENERATE_BODY_BYTES); } catch (_) { return jsonResponse({ error: 'Payload too large' }, 413); }
      let body; try { body = JSON.parse(raw); } catch (_) { return jsonResponse({ error: 'Invalid JSON' }, 400); }
      if (hasForbiddenKeys(body)) return jsonResponse({ error: 'Invalid payload keys' }, 400);
      const model = normModel(body.model || 'gemini-3.5-flash-lite');
      if (!ALLOWED_GENERATE_MODELS.has(model)) return jsonResponse({ error: 'Model not allowed' }, 400);
      let up;
      if (!body.payload || typeof body.payload !== 'object' || Array.isArray(body.payload)) return jsonResponse({ error: 'Invalid payload' }, 400);
      try {
        up = await fetch('https://generativelanguage.googleapis.com/v1beta/models/' + encodeURIComponent(model) + ':generateContent?key=' + encodeURIComponent(env.GEMINI_API_KEY), { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ ...body.payload, generationConfig: { ...(body.payload?.generationConfig || {}), maxOutputTokens: 1024 } }), signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS) });
      } catch (e) { logEvent('error', 'upstream_generate_fetch_failed', { message: redactSecrets(e?.message || e, env) }); return jsonResponse({ error: 'Upstream generation unreachable' }, 502); }
      return new Response(await up.text(), { status: up.status, headers: { 'Content-Type': 'application/json; charset=utf-8', ...SECURITY_HEADERS } });
    }
    return jsonResponse({ error: 'Not found' }, 404);
  },
};
