// Grimoire — synchro de la bibliothèque par le cloud.
// La bibliothèque, library.json.gz (gzip opaque, jamais lu ici), et les couvertures choisies (covers/),
// protégées par l'en-tête X-Grimoire-Key.
// Écriture conditionnelle (If-Match / If-None-Match: *) pour qu'un appareil n'écrase jamais
// une version qu'il n'a pas vue ; l'état de début de journée est gardé dans backups/, 30 jours.

const LIBRARY = "library.json.gz";
const MAX_BYTES = 16 * 1024 * 1024;
const KEEP_DAYS = 30;
// Couvertures choisies par Jules : nom aléatoire jamais réutilisé, donc mises en cache sans fin.
const COVER = /^\/covers\/(c-[0-9a-f]{12}\.jpg)$/;
const MAX_COVER = 2 * 1024 * 1024;

const HEADERS = { "Cache-Control": "no-store" };
const fail = (status, msg) => new Response(msg, { status, headers: HEADERS });

function sameKey(a, b) {
  const x = new TextEncoder().encode(a ?? "");
  const y = new TextEncoder().encode(b ?? "");
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0 && y.length > 0;
}

// « "abc" » ou « W/"abc" » → « abc »
const bare = (etag) => etag.trim().replace(/^W\//, "").replace(/^"(.*)"$/, "$1");

const day = (ms) => new Date(ms).toISOString().slice(0, 10);

// Avant le premier envoi du jour, garde l'état d'avant dans backups/<jour>.json.gz (30 jours).
// Une panne de sauvegarde n'empêche jamais l'envoi.
async function keepBackup(env) {
  try {
    const key = `backups/${day(Date.now())}.json.gz`;
    if (!(await env.BUCKET.head(key))) {
      const current = await env.BUCKET.get(LIBRARY);
      if (current) await env.BUCKET.put(key, await current.arrayBuffer());
    }
    const oldest = day(Date.now() - KEEP_DAYS * 86400000);
    const listed = await env.BUCKET.list({ prefix: "backups/" });
    const old = listed.objects.map((o) => o.key).filter((k) => k.slice(8, 18) < oldest);
    if (old.length) await env.BUCKET.delete(old);
  } catch {
    // On réessaiera au prochain envoi.
  }
}

async function get(request, env) {
  const obj = await env.BUCKET.get(LIBRARY);
  if (!obj) return fail(404, "Bibliothèque absente");
  const inm = request.headers.get("If-None-Match");
  if (inm && bare(inm) === obj.etag) return new Response(null, { status: 304, headers: { ...HEADERS, ETag: obj.httpEtag } });
  return new Response(await obj.arrayBuffer(), {
    headers: { ...HEADERS, ETag: obj.httpEtag, "Content-Type": "application/gzip" },
  });
}

async function put(request, env) {
  const ifMatch = request.headers.get("If-Match");
  const ifNone = request.headers.get("If-None-Match");
  let onlyIf;
  if (ifMatch) onlyIf = { etagMatches: bare(ifMatch) };
  else if (ifNone?.trim() === "*") onlyIf = { etagDoesNotMatch: "*" };
  else return fail(428, "If-Match ou If-None-Match: * requis");
  const length = Number(request.headers.get("Content-Length") ?? 0);
  if (length > MAX_BYTES) return fail(413, "Trop gros");
  const body = await request.arrayBuffer();
  if (body.byteLength > MAX_BYTES) return fail(413, "Trop gros");
  await keepBackup(env);
  const written = await env.BUCKET.put(LIBRARY, body, { onlyIf });
  if (!written) return fail(412, "Version périmée");
  return new Response(JSON.stringify({ etag: written.httpEtag }), {
    headers: { ...HEADERS, "Content-Type": "application/json" },
  });
}

async function cover(request, env, name) {
  const key = `covers/${name}`;
  if (request.method === "GET") {
    const obj = await env.BUCKET.get(key);
    if (!obj) return fail(404, "Couverture absente");
    return new Response(await obj.arrayBuffer(), {
      headers: { "Content-Type": "image/jpeg", "Cache-Control": "private, max-age=31536000, immutable" },
    });
  }
  if (request.method === "PUT") {
    if (Number(request.headers.get("Content-Length") ?? 0) > MAX_COVER) return fail(413, "Image trop grosse");
    const body = await request.arrayBuffer();
    if (body.byteLength > MAX_COVER) return fail(413, "Image trop grosse");
    await env.BUCKET.put(key, body, { httpMetadata: { contentType: "image/jpeg" } });
    return new Response(null, { status: 200, headers: HEADERS });
  }
  return fail(405, "Méthode non permise");
}

export default {
  async fetch(request, env) {
    if (!sameKey(request.headers.get("X-Grimoire-Key"), env.APP_KEY)) return fail(401, "Clé invalide");
    const path = new URL(request.url).pathname;
    const c = COVER.exec(path);
    if (c) return cover(request, env, c[1]);
    if (path !== "/library") return fail(404, "Introuvable");
    if (request.method === "GET") return get(request, env);
    if (request.method === "PUT") return put(request, env);
    return fail(405, "Méthode non permise");
  },
};
