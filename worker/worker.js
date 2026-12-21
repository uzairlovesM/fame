/**
 * Fame Live Proxy — Cloudflare Worker v2.1.0
 *
 * Security & Reliability:
 * - Keeps GEMINI_API_KEY strictly server-side in Cloudflare Secrets.
 * - Optional RS256 Firebase ID token verification (enforced when env.FIREBASE_PROJECT_ID is set).
 * - Per-user (or per-IP fallback) rolling 60s rate limits (10 /live, 30 /generate) with stale eviction.
 * - Strict server-side model allowlist enforced on BOTH query string AND WebSocket setup.model.
 * - 64 KB payload limit on /generate and 256 KB per-frame cap on /live WebSocket messages.
 * - Try/catch around upstream WebSocket handshake + readyState checks.
 * - Safe structured JSON logging (never logs API keys, tokens, or audio payloads).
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

const LIVE_LIMIT_PER_MIN = 10;
const GENERATE_LIMIT_PER_MIN = 30;
const MAX_GENERATE_BODY_BYTES = 64 * 1024;
const MAX_WS_FRAME_BYTES = 256 * 1024;
const MAX_RATE_BUCKET_KEYS = 5000;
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
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, Authorization',
      ...extraHeaders,
    },
  });
}

function logEvent(level, event, meta = {}) {
  console.log(
    JSON.stringify({
      ts: new Date().toISOString(),
      level,
      event,
      ...meta,
    }),
  );
}

function pruneRateBuckets(now, windowMs) {
  if (rateBuckets.size < MAX_RATE_BUCKET_KEYS) return;
  for (const [k, timestamps] of rateBuckets.entries()) {
    const fresh = timestamps.filter((ts) => now - ts < windowMs);
    if (fresh.length === 0) {
      rateBuckets.delete(k);
    } else {
      rateBuckets.set(k, fresh);
    }
  }
}

function checkRateLimit(key, limit, windowMs = 60_000) {
  const now = Date.now();
  pruneRateBuckets(now, windowMs);
  const bucket = rateBuckets.get(key) || [];
  const fresh = bucket.filter((ts) => now - ts < windowMs);
  if (fresh.length >= limit) {
    const oldest = fresh[0];
    const retryAfterSec = Math.max(1, Math.ceil((oldest + windowMs - now) / 1000));
    rateBuckets.set(key, fresh);
    return { allowed: false, retryAfterSec };
  }
  fresh.push(now);
  rateBuckets.set(key, fresh);
  return { allowed: true, retryAfterSec: 0 };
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
  if (!token) throw new Error('Missing Firebase ID token');
  const parts = token.split('.');
  if (parts.length !== 3) throw new Error('Malformed JWT');
  const [headerB64, payloadB64, sigB64] = parts;
  const header = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(headerB64)));
  const payload = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(payloadB64)));

  if (header.alg !== 'RS256' || !header.kid) {
    throw new Error('Unsupported JWT algorithm');
  }
  const nowSec = Math.floor(Date.now() / 1000);
  if (payload.aud !== projectId) throw new Error('Invalid token audience');
  if (payload.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new Error('Invalid token issuer');
  }
  if (!payload.sub || typeof payload.sub !== 'string') throw new Error('Missing subject');
  if (typeof payload.exp !== 'number' || payload.exp <= nowSec) throw new Error('Token expired');
  if (typeof payload.iat !== 'number' || payload.iat > nowSec + 300) {
    throw new Error('Invalid issued-at');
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

async function resolveCallerId(request, url, env) {
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const authHeader = request.headers.get('Authorization') || '';
  const bearer = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';
  const token = bearer || url.searchParams.get('token') || '';

  if (env.FIREBASE_PROJECT_ID) {
    const uid = await verifyFirebaseIdToken(token, env.FIREBASE_PROJECT_ID);
    return { id: `uid:${uid}`, authenticated: true };
  }
  return { id: `ip:${ip}`, authenticated: false };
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
        version: '2.1.0',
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
      caller = await resolveCallerId(request, url, env);
    } catch (err) {
      logEvent('warn', 'auth_rejected', { path: url.pathname, reason: err.message });
      return jsonResponse({ error: `Unauthorized: ${err.message}` }, 401);
    }

    if (url.pathname === '/live') {
      const upgrade = request.headers.get('Upgrade');
      if (!upgrade || upgrade.toLowerCase() !== 'websocket') {
        return jsonResponse({ error: 'Expected WebSocket upgrade' }, 426);
      }

      const rl = checkRateLimit(`live:${caller.id}`, LIVE_LIMIT_PER_MIN);
      if (!rl.allowed) {
        logEvent('warn', 'rate_limited', { path: '/live', caller: caller.id });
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
        upstreamResp = await fetch(upstreamUrl, {
          headers: { Upgrade: 'websocket' },
        });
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

      server.addEventListener('message', (event) => {
        try {
          if (frameByteLength(event.data) > MAX_WS_FRAME_BYTES) {
            server.send(
              JSON.stringify({
                error: { code: 413, message: 'WebSocket frame exceeds 256 KB cap' },
              }),
            );
            server.close(1009, 'Frame too large');
            upstream.close(1000, 'Policy violation');
            return;
          }
          if (!setupSeen && typeof event.data === 'string') {
            const parsed = JSON.parse(event.data);
            if (parsed && parsed.setup) {
              const payloadModel = normalizeModelName(parsed.setup.model);
              if (!ALLOWED_LIVE_MODELS.has(payloadModel)) {
                server.send(
                  JSON.stringify({
                    error: {
                      code: 400,
                      message: `Disallowed setup model: ${payloadModel}`,
                    },
                  }),
                );
                server.close(1008, 'Disallowed model');
                upstream.close(1000, 'Policy violation');
                return;
              }
              setupSeen = true;
            }
          }
          if (upstream.readyState === 1) {
            upstream.send(event.data);
          }
        } catch (err) {
          logEvent('error', 'ws_client_forward_error', { message: err.message });
        }
      });

      upstream.addEventListener('message', (event) => {
        try {
          if (server.readyState === 1) {
            server.send(event.data);
          }
        } catch (_) {}
      });

      server.addEventListener('close', (e) => {
        try {
          upstream.close(e.code || 1000, e.reason || '');
        } catch (_) {}
      });

      upstream.addEventListener('close', (e) => {
        try {
          server.close(e.code || 1000, e.reason || '');
        } catch (_) {}
      });

      logEvent('info', 'live_session_opened', {
        model: requestedModel,
        authenticated: caller.authenticated,
      });

      return new Response(null, { status: 101, webSocket: client });
    }

    if (url.pathname === '/generate' && request.method === 'POST') {
      const rl = checkRateLimit(`gen:${caller.id}`, GENERATE_LIMIT_PER_MIN);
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

      const model = normalizeModelName(body.model || 'gemini-3.5-flash-lite');
      if (!ALLOWED_GENERATE_MODELS.has(model)) {
        return jsonResponse({ error: `Model not allowed: ${model}` }, 400);
      }

      const upstreamResp = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(env.GEMINI_API_KEY)}`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(body.payload || {}),
        },
      );
      const text = await upstreamResp.text();
      return new Response(text, {
        status: upstreamResp.status,
        headers: {
          'Content-Type': 'application/json; charset=utf-8',
          'Access-Control-Allow-Origin': '*',
        },
      });
    }

    return jsonResponse({ error: 'Not found' }, 404);
  },
};
