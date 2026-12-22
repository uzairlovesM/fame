import test from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import worker from '../worker.js';

const env = { GEMINI_API_KEY: 'test-api-key', FIREBASE_PROJECT_ID: 'test-project' };

async function call(path, init = {}, bindings = env) {
  return worker.fetch(new Request(`https://fame.test${path}`, init), bindings, {});
}

let sharedSigningMaterial;
async function getSharedSigningMaterial() {
  if (sharedSigningMaterial) return sharedSigningMaterial;
  const pair = await webcrypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  );
  const publicJwk = await webcrypto.subtle.exportKey('jwk', pair.publicKey);
  publicJwk.kid = Buffer.from(publicJwk.n).toString('base64url').slice(0, 16);
  publicJwk.alg = 'RS256';
  publicJwk.use = 'sig';
  sharedSigningMaterial = { pair, jwks: { keys: [publicJwk] } };
  return sharedSigningMaterial;
}

async function makeFirebaseToken({ projectId = 'test-project', uid = 'anonymous-firebase-uid', expired = false } = {}) {
  const { pair, jwks } = await getSharedSigningMaterial();
  const publicJwk = jwks.keys[0];
  const now = Math.floor(Date.now() / 1000);
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const header = encode({ alg: 'RS256', typ: 'JWT', kid: publicJwk.kid });
  const payload = encode({
    aud: projectId,
    iss: `https://securetoken.google.com/${projectId}`,
    sub: uid,
    iat: expired ? now - 7200 : now,
    exp: expired ? now - 3600 : now + 3600,
    auth_time: expired ? now - 7200 : now,
    firebase: { sign_in_provider: 'anonymous' },
  });
  const signingInput = `${header}.${payload}`;
  const signature = await webcrypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    pair.privateKey,
    new TextEncoder().encode(signingInput),
  );
  return { token: `${signingInput}.${Buffer.from(signature).toString('base64url')}`, jwks };
}

test('CORS preflight returns a body-less 204', async () => {
  const response = await call('/', { method: 'OPTIONS' });
  assert.equal(response.status, 204);
  assert.equal(await response.text(), '');
  assert.equal(response.headers.get('access-control-allow-headers'), 'Content-Type, Authorization');
});

test('public health response does not disclose configuration or model inventory', async () => {
  const response = await call('/health');
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(Object.keys(body).sort(), ['ok', 'service', 'version']);
});

test('public config advertises only verified conversational Live models', async () => {
  const response = await call('/config');
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(body.activeModels, ['gemini-4-live', 'gemini-live-1']);
});

test('protected generation route fails closed when Firebase project binding is absent', async () => {
  const response = await call('/generate', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ model: 'gemini-3.5-flash-lite', payload: { contents: [] } }),
  }, { GEMINI_API_KEY: 'test-api-key' });
  assert.equal(response.status, 503);
  assert.match((await response.json()).error, /authentication unavailable/i);
});

test('a valid anonymous Firebase ID token is accepted from Authorization header', async () => {
  const { token, jwks } = await makeFirebaseToken();
  const originalFetch = globalThis.fetch;
  let upstreamCalled = false;
  globalThis.fetch = async (input) => {
    const url = String(input);
    if (url.includes('securetoken@system.gserviceaccount.com')) {
      return new Response(JSON.stringify(jwks), { status: 200, headers: { 'Cache-Control': 'public, max-age=60' } });
    }
    if (url.includes(':generateContent')) {
      upstreamCalled = true;
      return new Response(JSON.stringify({ candidates: [] }), { status: 200 });
    }
    throw new Error('Unexpected fetch');
  };
  try {
    const response = await call('/generate', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ model: 'gemini-3.5-flash-lite', payload: { contents: [] } }),
    });
    assert.equal(response.status, 200);
    assert.equal(upstreamCalled, true);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('Firebase ID token with a different audience is rejected', async () => {
  const { token, jwks } = await makeFirebaseToken({ projectId: 'other-project' });
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify(jwks), { status: 200 });
  try {
    const response = await call('/summarize', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ transcript: 'hello' }),
    });
    assert.equal(response.status, 401);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('query-string token is never accepted as a credential, even if valid', async () => {
  const { token, jwks } = await makeFirebaseToken();
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify(jwks), { status: 200 });
  try {
    const response = await call(`/generate?token=${encodeURIComponent(token)}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ model: 'gemini-3.5-flash-lite', payload: { contents: [] } }),
    });
    assert.equal(response.status, 401);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('protected route rejects missing Authorization header', async () => {
  const response = await call('/summarize', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ transcript: 'hello' }),
  });
  assert.equal(response.status, 401);
});

test('generate rejects oversized streamed request bodies after valid authentication', async () => {
  const { token, jwks } = await makeFirebaseToken();
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify(jwks), { status: 200 });
  try {
    const body = JSON.stringify({ model: 'gemini-3.5-flash-lite', payload: { text: 'x'.repeat(70 * 1024) } });
    const response = await call('/generate', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body,
    });
    assert.equal(response.status, 413);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('WebSocket rejects malformed first setup and closes both sockets', async () => {
  const { token, jwks } = await makeFirebaseToken();
  const originalFetch = globalThis.fetch;
  const originalPair = globalThis.WebSocketPair;
  const originalResponse = globalThis.Response;
  class FakeSocket {
    readyState = 1;
    bufferedAmount = 0;
    listeners = new Map();
    sent = [];
    closed = false;
    accept() {}
    addEventListener(type, callback) {
      const list = this.listeners.get(type) ?? [];
      list.push(callback);
      this.listeners.set(type, list);
    }
    emit(type, event) {
      for (const callback of this.listeners.get(type) ?? []) callback(event);
    }
    send(value) { this.sent.push(value); }
    close(code = 1000, reason = '') {
      this.closed = true;
      this.readyState = 3;
      this.emit('close', { code, reason });
    }
  }
  let pair;
  let upstream;
  globalThis.WebSocketPair = class {
    constructor() {
      pair = { client: new FakeSocket(), server: new FakeSocket() };
      return { 0: pair.client, 1: pair.server };
    }
  };
  globalThis.Response = class {
    constructor(body, init = {}) {
      if (init.status === 101) {
        this.status = 101;
        this.webSocket = init.webSocket;
      } else {
        return new originalResponse(body, init);
      }
    }
  };
  globalThis.fetch = async (input) => {
    if (String(input).includes('securetoken@system.gserviceaccount.com')) {
      return new originalResponse(JSON.stringify(jwks), { status: 200, headers: { 'Cache-Control': 'max-age=60' } });
    }
    upstream = new FakeSocket();
    return { webSocket: upstream, status: 101 };
  };
  try {
    const response = await call('/live?model=gemini-4-live', {
      headers: { Upgrade: 'websocket', Authorization: `Bearer ${token}` },
    });
    assert.equal(response.status, 101);
    pair.server.emit('message', { data: '{not-json' });
    assert.equal(pair.server.closed, true);
    assert.equal(upstream.closed, true);
  } finally {
    globalThis.fetch = originalFetch;
    globalThis.WebSocketPair = originalPair;
    globalThis.Response = originalResponse;
  }
});
