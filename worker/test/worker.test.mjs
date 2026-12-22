import test from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
if (!globalThis.crypto) globalThis.crypto = webcrypto;
import worker from '../worker.js';

const env = { GEMINI_API_KEY: 'test-api-key', FIREBASE_PROJECT_ID: 'test-project' };

function makeFakeD1() {
  const memory = new Map();
  const buckets = new Map();
  const chunks = [];
  let nextId = 1;
  return {
    prepare(sql) {
      return {
        bind(...args) {
          return {
            async first() {
              if (sql.includes('SELECT memory_text FROM caller_memory')) {
                const text = memory.get(args[0]);
                return text ? { memory_text: text } : null;
              }
              if (sql.includes('SELECT COUNT(*) AS cnt FROM memory_chunks')) {
                return { cnt: chunks.filter((c) => c.uid === args[0]).length };
              }
              if (sql.includes('INSERT INTO rate_limits')) {
                const [key, win] = args;
                const prev = buckets.get(key);
                const nextCount = prev && prev.win === win ? prev.count + 1 : 1;
                buckets.set(key, { win, count: nextCount });
                return { request_count: nextCount };
              }
              return null;
            },
            async all() {
              if (sql.includes('FROM memory_chunks WHERE uid = ?')) {
                const uid = args[0];
                const limit = args[1] ?? 100;
                return {
                  results: chunks.filter((c) => c.uid === uid).slice(-limit).reverse(),
                };
              }
              return { results: [] };
            },
            async run() {
              if (sql.includes('INSERT INTO caller_memory')) {
                memory.set(args[0], args[1]);
              }
              if (sql.includes('DELETE FROM caller_memory')) {
                memory.delete(args[0]);
              }
              if (sql.includes('DELETE FROM memory_chunks WHERE uid = ?')) {
                for (let i = chunks.length - 1; i >= 0; i--) {
                  if (chunks[i].uid === args[0]) chunks.splice(i, 1);
                }
              }
              if (sql.includes('INSERT INTO memory_chunks')) {
                const row = {
                  id: nextId++,
                  uid: args[0],
                  character_id: args[1],
                  fact_text: args[2],
                  embedding_json: args[3],
                  importance: args[4],
                  created_at: args[5],
                  updated_at: args[6],
                };
                chunks.push(row);
                return { success: true, meta: { last_row_id: row.id } };
              }
              if (sql.includes('UPDATE memory_chunks')) {
                const [fact, emb, updated, importance, id, uid] = args;
                const target = chunks.find((c) => c.id === id && c.uid === uid);
                if (target) {
                  target.fact_text = fact;
                  target.embedding_json = emb;
                  target.updated_at = updated;
                  target.importance = Math.max(target.importance, importance);
                }
                return { success: true };
              }
              if (sql.includes('DELETE FROM rate_limits')) {
                for (const [k, v] of buckets.entries()) {
                  if (v.win < args[0]) buckets.delete(k);
                }
              }
              return { success: true };
            },
          };
        },
      };
    },
    _memory: memory,
    _buckets: buckets,
    _chunks: chunks,
  };
}

async function call(path, init = {}, bindings = env, ctx = { waitUntil() {} }) {
  return worker.fetch(new Request(`https://fame.test${path}`, init), bindings, ctx);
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

async function makeFirebaseToken({ projectId = 'test-project', uid = 'anonymous-firebase-uid' } = {}) {
  const { pair, jwks } = await getSharedSigningMaterial();
  const publicJwk = jwks.keys[0];
  const now = Math.floor(Date.now() / 1000);
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const header = encode({ alg: 'RS256', typ: 'JWT', kid: publicJwk.kid });
  const payload = encode({
    aud: projectId,
    iss: `https://securetoken.google.com/${projectId}`,
    sub: uid,
    iat: now,
    exp: now + 3600,
    auth_time: now,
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

test('CORS preflight returns body-less 204 with DELETE allowed', async () => {
  const response = await call('/', { method: 'OPTIONS' });
  assert.equal(response.status, 204);
  assert.equal(await response.text(), '');
  assert.match(response.headers.get('access-control-allow-methods'), /DELETE/);
});

test('public health returns minimal fields and X-Request-Id header', async () => {
  const response = await call('/health');
  assert.equal(response.status, 200);
  assert.ok(response.headers.get('x-request-id'));
  const body = await response.json();
  assert.deepEqual(Object.keys(body).sort(), ['ok', 'service', 'version']);
  assert.equal(body.version, '4.1.0');
});

test('public config exposes gemini-4-live default, snappy VAD, and gemini-embedding-2', async () => {
  const response = await call('/config');
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.defaultModel, 'gemini-4-live');
  assert.equal(body.defaultThinkingLevel, 'MINIMAL');
  assert.equal(body.embeddingModel, 'gemini-embedding-2');
  assert.equal(body.embeddingDimensions, 768);
  assert.equal(body.vad.startOfSpeechSensitivity, 'START_SENSITIVITY_LOW');
  assert.equal(body.vad.silenceDurationMs, 650);
  assert.equal(body.vad.activityHandling, 'NO_INTERRUPTION');
  assert.equal(body.featureFlags.semanticMemory, true);
  assert.deepEqual(body.activeModels, ['gemini-4-live', 'gemini-live-1']);
});

test('protected route fails closed when FIREBASE_PROJECT_ID is missing', async () => {
  const response = await call('/memory', { method: 'GET' }, { GEMINI_API_KEY: 'test-api-key' });
  assert.equal(response.status, 503);
  const body = await response.json();
  assert.equal(body.code, 'AUTH_UNCONFIGURED');
  assert.ok(body.requestId);
});

test('query-string token is rejected', async () => {
  const { token, jwks } = await makeFirebaseToken();
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify(jwks), { status: 200 });
  try {
    const response = await call(`/memory?token=${encodeURIComponent(token)}`, { method: 'GET' });
    assert.equal(response.status, 401);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('semantic memory add/dedup/search/stats/delete use gemini-embedding-2 without task_type', async () => {
  const d1 = makeFakeD1();
  const { token, jwks } = await makeFirebaseToken({ uid: 'emb-user' });
  const originalFetch = globalThis.fetch;
  const seenBodies = [];
  globalThis.fetch = async (input, init) => {
    const url = String(input);
    if (url.includes('securetoken@system.gserviceaccount.com')) {
      return new Response(JSON.stringify(jwks), { status: 200 });
    }
    if (url.includes('gemini-embedding-2:embedContent')) {
      const parsed = JSON.parse(init.body);
      seenBodies.push(parsed);
      assert.equal(parsed.taskType, undefined);
      assert.equal(parsed.outputDimensionality, 768);
      const text = parsed.content.parts[0].text;
      const vec = text.includes('Lahore') ? [1, 0, 0] : [0, 1, 0];
      return new Response(JSON.stringify({ embedding: { values: vec } }), { status: 200 });
    }
    throw new Error(`Unexpected fetch: ${url}`);
  };
  try {
    const add1 = await call('/memory/add', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ fact: 'User lives in Lahore and loves chai.', characterId: 'aiman' }),
    }, { ...env, FAME_MEMORY: d1 });
    assert.equal(add1.status, 200);
    assert.equal((await add1.json()).deduplicated, false);

    // Near-duplicate fact deduplicates cleanly
    const add2 = await call('/memory/add', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ fact: 'User lives in Lahore near Liberty.', characterId: 'aiman' }),
    }, { ...env, FAME_MEMORY: d1 });
    assert.equal((await add2.json()).deduplicated, true);
    assert.equal(d1._chunks.length, 1);

    // Search returns matching fact with cosine score ~1.0
    const search = await call('/memory/search', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ query: 'Where does the user live in Lahore?' }),
    }, { ...env, FAME_MEMORY: d1 });
    const searchBody = await search.json();
    assert.equal(searchBody.count, 1);
    assert.equal(searchBody.matches[0].score, 1);
    assert.match(seenBodies[0].content.parts[0].text, /^title: aiman \| text:/);
    assert.match(seenBodies[2].content.parts[0].text, /^task: search result \| query:/);

    // Stats & Delete
    const stats = await call('/memory/stats', {
      method: 'GET',
      headers: { Authorization: `Bearer ${token}` },
    }, { ...env, FAME_MEMORY: d1 });
    assert.equal((await stats.json()).chunkCount, 1);

    const del = await call('/memory', {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${token}` },
    }, { ...env, FAME_MEMORY: d1 });
    assert.equal((await del.json()).deleted, true);
    assert.equal(d1._chunks.length, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('WebSocket unlocks smoothly on partial inputTranscription and injects semantic chunks', async () => {
  const d1 = makeFakeD1();
  d1._memory.set('smooth-user', 'Likes fast replies.');
  d1._chunks.push({
    id: 1,
    uid: 'smooth-user',
    character_id: 'aiman',
    fact_text: 'Builds Flutter apps at night.',
    embedding_json: '[1,0]',
    importance: 2,
    created_at: Date.now(),
    updated_at: Date.now(),
  });
  const { token, jwks } = await makeFirebaseToken({ uid: 'smooth-user' });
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
    addEventListener(type, cb) {
      const list = this.listeners.get(type) ?? [];
      list.push(cb);
      this.listeners.set(type, list);
    }
    emit(type, ev) {
      for (const cb of this.listeners.get(type) ?? []) cb(ev);
    }
    send(v) { this.sent.push(v); }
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
      return new originalResponse(JSON.stringify(jwks), { status: 200 });
    }
    upstream = new FakeSocket();
    return { webSocket: upstream, status: 101 };
  };

  try {
    const resp = await call('/live?model=gemini-4-live', {
      headers: { Upgrade: 'websocket', Authorization: `Bearer ${token}` },
    }, { ...env, FAME_MEMORY: d1 });
    assert.equal(resp.status, 101);
    pair.server.emit('message', {
      data: JSON.stringify({ setup: { model: 'models/gemini-4-live' } }),
    });
    const enriched = JSON.parse(upstream.sent[0]);
    const sysText = enriched.setup.systemInstruction.parts.map((p) => p.text).join('\n');
    assert.match(sysText, /Builds Flutter apps at night\./);
    assert.equal(enriched.setup.realtimeInputConfig.automaticActivityDetection.silenceDurationMs, 650);
    assert.equal(enriched.setup.realtimeInputConfig.activityHandling, 'NO_INTERRUPTION');
    assert.equal(enriched.setup.realtimeInputConfig.automaticActivityDetection.startOfSpeechSensitivity, 'START_SENSITIVITY_LOW');

    // Partial inputTranscription (finished: false) IMMEDIATELY unlocks smooth audio!
    upstream.emit('message', {
      data: JSON.stringify({ serverContent: { modelTurn: { parts: [{ text: 'Main theek hoon!' }] } } }),
    });
    assert.equal(pair.server.sent.length, 0);
    upstream.emit('message', {
      data: JSON.stringify({ serverContent: { inputTranscription: { text: 'kya', finished: false } } }),
    });
    assert.equal(pair.server.sent.length, 2);

    pair.server.close(1000, 'done');
  } finally {
    globalThis.fetch = originalFetch;
    globalThis.WebSocketPair = originalPair;
    globalThis.Response = originalResponse;
  }
});
