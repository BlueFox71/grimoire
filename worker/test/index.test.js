import { test } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";

const KEY = "cle-de-test";

// Faux bucket R2 : get / put (avec onlyIf) / list / delete.
function fakeBucket(initial = {}) {
  const objects = new Map(Object.entries(initial).map(([k, v]) => [k, { bytes: v, etag: `e-${k}-0` }]));
  let n = 0;
  return {
    objects,
    async get(key) {
      const o = objects.get(key);
      if (!o) return null;
      return { etag: o.etag, httpEtag: `"${o.etag}"`, async arrayBuffer() { return o.bytes.buffer.slice(0); } };
    },
    async head(key) {
      const o = objects.get(key);
      return o ? { etag: o.etag, httpEtag: `"${o.etag}"` } : null;
    },
    async put(key, value, opts = {}) {
      const cur = objects.get(key);
      const c = opts.onlyIf;
      if (c?.etagMatches !== undefined && (!cur || cur.etag !== c.etagMatches)) return null;
      if (c?.etagDoesNotMatch === "*" && cur) return null;
      const bytes = new Uint8Array(value instanceof ArrayBuffer ? value : value.buffer ?? value);
      const etag = `e-${key}-${++n}`;
      objects.set(key, { bytes, etag });
      return { etag, httpEtag: `"${etag}"` };
    },
    async list({ prefix = "" } = {}) {
      return { objects: [...objects.keys()].filter((k) => k.startsWith(prefix)).map((key) => ({ key })), truncated: false };
    },
    async delete(keys) {
      for (const k of [].concat(keys)) objects.delete(k);
    },
  };
}

const bytes = (s) => new TextEncoder().encode(s);

function req(method, { key = KEY, headers = {}, body } = {}) {
  const h = { ...headers };
  if (key) h["X-Grimoire-Key"] = key;
  return new Request("https://g.example/library", { method, headers: h, body });
}

const today = () => new Date().toISOString().slice(0, 10);
const daysAgo = (d) => new Date(Date.now() - d * 86400000).toISOString().slice(0, 10);

test("sans clé → 401", async () => {
  assert.equal((await worker.fetch(req("GET", { key: null }), { APP_KEY: KEY, BUCKET: fakeBucket() })).status, 401);
});

test("mauvaise clé → 401", async () => {
  assert.equal((await worker.fetch(req("GET", { key: "faux" }), { APP_KEY: KEY, BUCKET: fakeBucket() })).status, 401);
});

test("autre route → 404", async () => {
  const r = new Request("https://g.example/autre", { headers: { "X-Grimoire-Key": KEY } });
  assert.equal((await worker.fetch(r, { APP_KEY: KEY, BUCKET: fakeBucket() })).status, 404);
});

test("GET vide → 404", async () => {
  assert.equal((await worker.fetch(req("GET"), { APP_KEY: KEY, BUCKET: fakeBucket() })).status, 404);
});

test("PUT If-None-Match:* sur vide → 200 puis GET rend les mêmes octets et l'ETag renvoyé", async () => {
  const env = { APP_KEY: KEY, BUCKET: fakeBucket() };
  const put = await worker.fetch(req("PUT", { headers: { "If-None-Match": "*" }, body: bytes("ABC") }), env);
  assert.equal(put.status, 200);
  const { etag } = await put.json();
  const get = await worker.fetch(req("GET"), env);
  assert.equal(get.status, 200);
  assert.equal(get.headers.get("ETag"), etag);
  assert.equal(get.headers.get("Cache-Control"), "no-store");
  assert.deepEqual(new Uint8Array(await get.arrayBuffer()), bytes("ABC"));
});

test("PUT If-None-Match:* quand l'objet existe → 412", async () => {
  const env = { APP_KEY: KEY, BUCKET: fakeBucket({ "library.json.gz": bytes("X") }) };
  assert.equal((await worker.fetch(req("PUT", { headers: { "If-None-Match": "*" }, body: bytes("Y") }), env)).status, 412);
});

test("PUT If-Match périmé → 412 ; If-Match courant → 200", async () => {
  const env = { APP_KEY: KEY, BUCKET: fakeBucket({ "library.json.gz": bytes("X") }) };
  assert.equal((await worker.fetch(req("PUT", { headers: { "If-Match": '"vieux"' }, body: bytes("Y") }), env)).status, 412);
  const cur = (await worker.fetch(req("GET"), env)).headers.get("ETag");
  assert.equal((await worker.fetch(req("PUT", { headers: { "If-Match": cur }, body: bytes("Y") }), env)).status, 200);
});

test("PUT sans condition → 428", async () => {
  assert.equal((await worker.fetch(req("PUT", { body: bytes("Y") }), { APP_KEY: KEY, BUCKET: fakeBucket() })).status, 428);
});

test("GET If-None-Match égal → 304", async () => {
  const env = { APP_KEY: KEY, BUCKET: fakeBucket({ "library.json.gz": bytes("X") }) };
  const cur = (await worker.fetch(req("GET"), env)).headers.get("ETag");
  assert.equal((await worker.fetch(req("GET", { headers: { "If-None-Match": cur } }), env)).status, 304);
});

test("la sauvegarde du jour garde l'état d'avant le premier envoi du jour, et 30 jours seulement", async () => {
  const bucket = fakeBucket({
    "library.json.gz": bytes("HIER"),
    [`backups/${daysAgo(31)}.json.gz`]: bytes("old"),
    [`backups/${daysAgo(29)}.json.gz`]: bytes("recent"),
  });
  const env = { APP_KEY: KEY, BUCKET: bucket };
  let etag = (await worker.fetch(req("GET"), env)).headers.get("ETag");
  const put1 = await worker.fetch(req("PUT", { headers: { "If-Match": etag }, body: bytes("MATIN") }), env);
  assert.equal(put1.status, 200);
  etag = (await put1.json()).etag;
  assert.equal((await worker.fetch(req("PUT", { headers: { "If-Match": etag }, body: bytes("SOIR") }), env)).status, 200);
  assert.deepEqual(bucket.objects.get(`backups/${today()}.json.gz`).bytes, bytes("HIER"));
  assert.ok(!bucket.objects.has(`backups/${daysAgo(31)}.json.gz`));
  assert.ok(bucket.objects.has(`backups/${daysAgo(29)}.json.gz`));
});

test("une sauvegarde qui échoue n'empêche pas l'envoi", async () => {
  const bucket = fakeBucket({ "library.json.gz": bytes("X") });
  bucket.list = async () => { throw new Error("panne"); };
  const env = { APP_KEY: KEY, BUCKET: bucket };
  const etag = (await worker.fetch(req("GET"), env)).headers.get("ETag");
  assert.equal((await worker.fetch(req("PUT", { headers: { "If-Match": etag }, body: bytes("Y") }), env)).status, 200);
});

test("PUT de plus de 16 Mo → 413", async () => {
  const big = new Uint8Array(16 * 1024 * 1024 + 1);
  assert.equal(
    (await worker.fetch(req("PUT", { headers: { "If-None-Match": "*" }, body: big }), { APP_KEY: KEY, BUCKET: fakeBucket() })).status,
    413,
  );
});

const coverReq = (method, path, { key = KEY, body } = {}) =>
  new Request(`https://g.example${path}`, { method, headers: key ? { "X-Grimoire-Key": key } : {}, body });

test("couverture : PUT puis GET rend la même image, en cache long", async () => {
  const env = { APP_KEY: KEY, BUCKET: fakeBucket() };
  const path = "/covers/c-0123456789ab.jpg";
  assert.equal((await worker.fetch(coverReq("PUT", path, { body: bytes("JPEG") }), env)).status, 200);
  const res = await worker.fetch(coverReq("GET", path), env);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("Content-Type"), "image/jpeg");
  assert.match(res.headers.get("Cache-Control"), /immutable/);
  assert.deepEqual(new Uint8Array(await res.arrayBuffer()), bytes("JPEG"));
});

test("couverture : clé requise, nom contrôlé, 2 Mo max, absente → 404", async () => {
  const env = { APP_KEY: KEY, BUCKET: fakeBucket() };
  assert.equal((await worker.fetch(coverReq("GET", "/covers/c-0123456789ab.jpg", { key: null }), env)).status, 401);
  assert.equal((await worker.fetch(coverReq("PUT", "/covers/../library.json.gz", { body: bytes("x") }), env)).status, 404);
  assert.equal((await worker.fetch(coverReq("PUT", "/covers/c-xyz.jpg", { body: bytes("x") }), env)).status, 404);
  const big = new Uint8Array(2 * 1024 * 1024 + 1);
  assert.equal((await worker.fetch(coverReq("PUT", "/covers/c-0123456789ab.jpg", { body: big }), env)).status, 413);
  assert.equal((await worker.fetch(coverReq("GET", "/covers/c-ffffffffffff.jpg"), env)).status, 404);
});
