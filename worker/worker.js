/**
 * Fame Live Proxy — Cloudflare Worker v2.2.1 (Security Hardened)
 *
 * Defenses:
 * - GEMINI_API_KEY & FIREBASE_PROJECT_ID kept strictly server-side in Cloudflare Secrets.
 * - Strict RS256 Firebase ID token verification (alg=RS256, typ=JWT when set, aud/iss/sub/exp/iat/auth_time).
 * - Dual rate limits (per-UID AND per-IP rolling 60s buckets) with stale key eviction.
 * - Per-socket WebSocket frame rate cap (120 frames/sec) & 256 KB frame size cap.
 * - Strict model allowlist + query-vs-setup model match enforcement.
 * - JSON Content-Type check (415) + recursive prototype-pollution key rejection.
 * - Upstream try/catch on BOTH /live and /generate.
 * - Strict security headers (HSTS, nosniff, DENY, no-referrer, no-store, CSP none).
 * - Safe structured logging (never logs API keys, tokens, emails, or audio payloads).
 */

const ALLOWED_LIVE_MODELS = new Set([
  'gemini-4-live',
  'gemini-3.8-live-extended-thinking',
  'gemini-3.8-live',
  'gemini-2.5-flash-native-audio-dialog',
  'gemini-transcribe-live-1',
  'gemini-4-live-translate',
]);

const ALLOWED_GENERATE_MODELS = new Set([
  'gemini-3.5-flash-lite',
  'gemini-3.1-flash-lite',
  'gemma-4-31b',
  'gemma-4-26b',
  'gemini-decision-2',
]);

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

const LIVE_LIMIT_PER_MIN = 10;
const GENERATE_LIMIT_PER_MIN = 30;
const WS_FRAMES_PER_SEC = 120;
const MAX_GENERATE_BODY_BYTES = 64 * 1024;
const MAX_WS_FRAME_BYTES = 256 * 1024;
const MAX_RATE_BUCKET_KEYS = 5000;
const FORBIDDEN_KEYS = new Set(['__proto__', 'constructor', 'prototype']);
const GOOGLE_CERTS_URL =
  'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';

const rateBuckets = new Map();
let cachedJwks = null;
let cachedJwksExpiry = 0;

function jsonResponse(body, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...SECURITY_HEADERS,
      ...extraHeaders,
    },
  });
}

function logEvent(level, event, meta = {}) {
  console.log(JSON.stringify({ ts: new Date().toISOString(), level, event, ...meta }));
}

function pruneRateBuckets(now, windowMs) {
  if (rateBuckets.size < MAX_RATE_BUCKET_KEYS) return;
  for (const [k, timestamps] of rateBuckets.entries()) {
    const fresh = timestamps.filter((ts) => now - ts < windowMs);
    if (fresh.length === 0) rateBuckets.delete(k);
    else rateBuckets.set(k, fresh);
  }
}

function checkRateLimit(key, limit, windowMs = 60_000) {
  const now = Date.now();
  pruneRateBuckets(now, windowMs);
  const bucket = rateBuckets.get(key) || [];
  const fresh = bucket.filter((ts) => now - ts < windowMs);
  if (fresh.length >= limit) {
    const retryAfterSec = Math.max(1, Math.ceil((fresh[0] + windowMs - now) / 1000));
    rateBuckets.set(key, fresh);
    return { allowed: false, retryAfterSec };
  }
  fresh.push(now);
  rateBuckets.set(key, fresh);
  return { allowed: true, retryAfterSec: 0 };
}

function hasForbiddenKeys(value, depth = 0) {
  if (depth > 16) return true;
  if (value === null || typeof value !== 'object') return false;
  if (Array.isArray(value)) {
    return value.some((item) => hasForbiddenKeys(item, depth + 1));
  }
  for (const key of Object.keys(value)) {
    if (FORBIDDEN_KEYS.has(key)) return true;
    if (hasForbiddenKeys(value[key], depth + 1)) return true;
  }
  return false;
}

function base64UrlToUint8Array(str) {
  const padded = str.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(str.length / 4) * 4, '=');
  const bin = atob(padded);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function getGoogleJwks() {
  const now = Date.now();
  if (cachedJwks && now < cachedJwksExpiry) return cachedJwks;
  const resp = await fetch(GOOGLE_CERTS_URL);
  if (!resp.ok) throw new Error('Failed to fetch Firebase JWKS');
  const data = await resp.json();
  cachedJwks = data.keys || [];
  cachedJwksExpiry = now + 3600 * 1000;
  return cachedJwks;
}

async function verifyFirebaseIdToken(token, projectId) {
  if (!token || token.length > 4096) throw new Error('Missing or oversized token');
  const parts = token.split('.');
  if (parts.length !== 3) throw new Error('Malformed JWT');
  const [headerB64, payloadB64, sigB64] = parts;
  const header = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(headerB64)));
  const payload = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(payloadB64)));

  if (header.alg !== 'RS256' || !header.kid) {
    throw new Error('Unsupported JWT algorithm');
  }
  if (header.typ && header.typ !== 'JWT') {
    throw new Error('Invalid JWT typ');
  }

  const nowSec = Math.floor(Date.now() / 1000);
  if (payload.aud !== projectId) throw new Error('Invalid token audience');
  if (payload.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new Error('Invalid token issuer');
  }
  if (
    typeof payload.sub !== 'string' ||
    payload.sub.length < 1 ||
    payload.sub.length > 128
  ) {
    throw new Error('Invalid subject');
  }
  if (typeof payload.exp !== 'number' || payload.exp <= nowSec) {
    throw new Error('Token expired');
  }
  if (typeof payload.iat !== 'number' || payload.iat > nowSec + 300) {
    throw new Error('Invalid issued-at');
  }
  if (payload.exp - payload.iat > 3700) {
    throw new Error('Token lifetime exceeds limit');
  }
  if (typeof payload.auth_time === 'number' && payload.auth_time > nowSec + 300) {
    throw new Error('Invalid auth_time');
  }

  const jwks = await getGoogleJwks();
  const jwk = jwks.find((k) => k.kid === header.kid);
  if (!jwk) throw new Error('Signing key not found');

  const cryptoKey = await crypto.subtle.importKey(
    'jwk',
    jwk,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['verify'],
  );
  const data = new TextEncoder().encode(`${headerB64}.${payloadB64}`);
  const signature = base64UrlToUint8Array(sigB64);
  const valid = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', cryptoKey, signature, data);
  if (!valid) throw new Error('Invalid JWT signature');
  return payload.sub;
}

async function resolveCaller(request, url, env) {
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const authHeader = request.headers.get('Authorization') || '';
  const bearer = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';
  const token = bearer || url.searchParams.get('token') || '';

  if (env.FIREBASE_PROJECT_ID) {
    const uid = await verifyFirebaseIdToken(token, env.FIREBASE_PROJECT_ID);
    return { uid, ip, authenticated: true };
  }
  return { uid: null, ip, authenticated: false };
}

function checkDualRateLimit(prefix, caller, limit) {
  const ipLimit = checkRateLimit(`${prefix}:ip:${caller.ip}`, limit);
  if (!ipLimit.allowed) return ipLimit;
  if (caller.uid) {
    return checkRateLimit(`${prefix}:uid:${caller.uid}`, limit);
  }
  return ipLimit;
}

function normalizeModelName(raw) {
  if (!raw || typeof raw !== 'string') return '';
  return raw.replace(/^models\//, '').trim();
}

function frameByteLength(data) {
  if (typeof data === 'string') return new TextEncoder().encode(data).length;
  if (data instanceof ArrayBuffer) return data.byteLength;
  if (ArrayBuffer.isView(data)) return data.byteLength;
  return 0;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (request.method === 'OPTIONS') {
      return jsonResponse({}, 204);
    }

    if (url.pathname === '/health') {
      return jsonResponse({
        ok: true,
        service: 'fame-live-proxy',
        version: '2.2.1',
        authEnforced: Boolean(env.FIREBASE_PROJECT_ID),
        hasApiKey: Boolean(env.GEMINI_API_KEY),
        allowedLiveModels: Array.from(ALLOWED_LIVE_MODELS),
      });
    }

    if (!env.GEMINI_API_KEY) {
      return jsonResponse({ error: 'GEMINI_API_KEY secret is not configured' }, 500);
    }

    let caller;
    try {
      caller = await resolveCaller(request, url, env);
    } catch (err) {
      logEvent('warn', 'auth_rejected', { path: url.pathname, reason: err.message });
      return jsonResponse({ error: 'Unauthorized' }, 401);
    }

    if (url.pathname === '/live') {
      const upgrade = request.headers.get('Upgrade');
      if (!upgrade || upgrade.toLowerCase() !== 'websocket') {
        return jsonResponse({ error: 'Expected WebSocket upgrade' }, 426);
      }

      const rl = checkDualRateLimit('live', caller, LIVE_LIMIT_PER_MIN);
      if (!rl.allowed) {
        logEvent('warn', 'rate_limited', { path: '/live', authenticated: caller.authenticated });
        return jsonResponse(
          { error: 'Rate limit exceeded for /live' },
          429,
          { 'Retry-After': String(rl.retryAfterSec) },
        );
      }

      const requestedModel = normalizeModelName(url.searchParams.get('model') || 'gemini-4-live');
      if (!ALLOWED_LIVE_MODELS.has(requestedModel)) {
        return jsonResponse({ error: `Model not allowed: ${requestedModel}` }, 400);
      }

      const upstreamUrl =
        `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent` +
        `?key=${encodeURIComponent(env.GEMINI_API_KEY)}`;

      let upstreamResp;
      try {
        upstreamResp = await fetch(upstreamUrl, { headers: { Upgrade: 'websocket' } });
      } catch (err) {
        logEvent('error', 'upstream_ws_fetch_failed', { message: err.message });
        return jsonResponse({ error: 'Upstream WebSocket unreachable' }, 502);
      }

      const upstream = upstreamResp.webSocket;
      if (!upstream) {
        return jsonResponse({ error: 'Upstream WebSocket connection failed' }, 502);
      }

      const pair = new WebSocketPair();
      const [client, server] = Object.values(pair);
      server.accept();
      upstream.accept();

      let setupSeen = false;
      let secWindowStart = Date.now();
      let secFrameCount = 0;

      server.addEventListener('message', (event) => {
        try {
          const now = Date.now();
          if (now - secWindowStart >= 1000) {
            secWindowStart = now;
            secFrameCount = 0;
          }
          secFrameCount++;
          if (secFrameCount > WS_FRAMES_PER_SEC) {
            server.send(JSON.stringify({ error: { code: 429, message: 'Frame rate limit exceeded' } }));
            server.close(1008, 'Rate limited');
            upstream.close(1000, 'Policy violation');
            return;
          }
          if (frameByteLength(event.data) > MAX_WS_FRAME_BYTES) {
            server.send(JSON.stringify({ error: { code: 413, message: 'WebSocket frame exceeds 256 KB cap' } }));
            server.close(1009, 'Frame too large');
            upstream.close(1000, 'Policy violation');
            return;
          }
          if (!setupSeen && typeof event.data === 'string') {
            const parsed = JSON.parse(event.data);
            if (hasForbiddenKeys(parsed)) {
              server.close(1008, 'Invalid payload');
              upstream.close(1000, 'Policy violation');
              return;
            }
            if (parsed && parsed.setup) {
              const payloadModel = normalizeModelName(parsed.setup.model);
              if (!ALLOWED_LIVE_MODELS.has(payloadModel) || payloadModel !== requestedModel) {
                server.send(
                  JSON.stringify({
                    error: { code: 400, message: `Disallowed or mismatched setup model: ${payloadModel}` },
                  }),
                );
                server.close(1008, 'Disallowed model');
                upstream.close(1000, 'Policy violation');
                return;
              }
              setupSeen = true;
            }
          }
          if (upstream.readyState === 1) upstream.send(event.data);
        } catch (err) {
          logEvent('error', 'ws_client_forward_error', { message: err.message });
        }
      });

      upstream.addEventListener('message', (event) => {
        try {
          if (server.readyState === 1) server.send(event.data);
        } catch (_) {}
      });
      server.addEventListener('close', (e) => {
        try { upstream.close(e.code || 1000, e.reason || ''); } catch (_) {}
      });
      upstream.addEventListener('close', (e) => {
        try { server.close(e.code || 1000, e.reason || ''); } catch (_) {}
      });

      logEvent('info', 'live_session_opened', {
        model: requestedModel,
        authenticated: caller.authenticated,
      });

      return new Response(null, { status: 101, webSocket: client });
    }

    if (url.pathname === '/generate' && request.method === 'POST') {
      const contentType = request.headers.get('Content-Type') || '';
      if (!contentType.toLowerCase().includes('application/json')) {
        return jsonResponse({ error: 'Content-Type must be application/json' }, 415);
      }

      const rl = checkDualRateLimit('gen', caller, GENERATE_LIMIT_PER_MIN);
      if (!rl.allowed) {
        return jsonResponse(
          { error: 'Rate limit exceeded for /generate' },
          429,
          { 'Retry-After': String(rl.retryAfterSec) },
        );
      }

      const contentLength = Number(request.headers.get('Content-Length') || '0');
      if (contentLength > MAX_GENERATE_BODY_BYTES) {
        return jsonResponse({ error: 'Payload too large (max 64 KB)' }, 413);
      }

      const rawBody = await request.text();
      if (new TextEncoder().encode(rawBody).length > MAX_GENERATE_BODY_BYTES) {
        return jsonResponse({ error: 'Payload too large (max 64 KB)' }, 413);
      }

      let body;
      try {
        body = JSON.parse(rawBody);
      } catch (_) {
        return jsonResponse({ error: 'Invalid JSON body' }, 400);
      }
      if (hasForbiddenKeys(body)) {
        return jsonResponse({ error: 'Invalid payload keys' }, 400);
      }

      const model = normalizeModelName(body.model || 'gemini-3.5-flash-lite');
      if (!ALLOWED_GENERATE_MODELS.has(model)) {
        return jsonResponse({ error: `Model not allowed: ${model}` }, 400);
      }

      let upstreamResp;
      try {
        upstreamResp = await fetch(
          `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(env.GEMINI_API_KEY)}`,
          {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(body.payload || {}),
          },
        );
      } catch (err) {
        logEvent('error', 'upstream_generate_fetch_failed', { message: err.message });
        return jsonResponse({ error: 'Upstream generation unreachable' }, 502);
      }
      const text = await upstreamResp.text();
      return new Response(text, {
        status: upstreamResp.status,
        headers: {
          'Content-Type': 'application/json; charset=utf-8',
          ...SECURITY_HEADERS,
        },
      });
    }

    return jsonResponse({ error: 'Not found' }, 404);
  },
};
