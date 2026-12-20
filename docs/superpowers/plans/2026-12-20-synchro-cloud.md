# Synchro cloud — plan de réalisation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** remplacer la synchro QR code / fichier par une synchro cloud invisible (Worker Cloudflare + R2), avec fusion champ par champ.

**Architecture:** un Worker `grimoire` sert un unique blob `library.json.gz` (opaque, gzip) avec contrôle de version par etag (`If-Match` / `If-None-Match: *`) et une copie par jour dans `backups/`. Côté Flutter, `CloudApi` parle HTTP, `CloudSync` orchestre (ouverture, retour au premier plan, envoi différé, conflit → récupérer-fusionner-renvoyer) en s'appuyant sur `mergeLibraries`.

**Tech Stack:** Flutter 3.47 (Windows, Android), `http`, `dart:io` `GZipCodec` ; Cloudflare Worker JS sans dépendance, R2, `wrangler`, `node --test`.

**Spec:** `docs/superpowers/specs/2026-12-20-synchro-cloud-design.md`

## Global Constraints

- En-tête d'accès : `X-Grimoire-Key`, comparé en temps constant, 401 sinon ; secret Wrangler `APP_KEY`.
- Clé et URL compilées : `app/secrets.json` (gitignoré) → `GRIMOIRE_KEY`, `GRIMOIRE_URL` via `--dart-define-from-file=secrets.json`. Clé ou URL vide → synchro désactivée, sans erreur.
- Synchro invisible : aucun bouton, indicateur ni message ; toute erreur réseau est avalée.
- Corps envoyé et stocké en gzip ; contenu = `Library.toJson()`.
- Sauvegardes serveur : `backups/YYYY-MM-DD.json.gz` (UTC), une par jour (la dernière du jour), 30 jours gardés.
- Thème, épingles et tri restent locaux (non synchronisés).
- Version **1.2.0** ; `RELEASE_NOTES.md` validé par Jules avant publication (CLAUDE.md).
- Textes visibles en français, tutoiement.

## Review Focus

- Modification faite pendant un téléchargement en cours → ne doit pas être perdue (Task 3 : test « edit during download survives »).
- Deux appareils envoient presque en même temps → le second reçoit 412, récupère, fusionne, renvoie (Task 1 : test 412 ; Task 3 : test « conflict refetches and merges »).
- Appli fermée hors ligne avec des changements en attente → envoyés au lancement suivant (Task 3 : test « pending survives restart »).
- Cloud vide (premier lancement) → l'appareil y envoie sa bibliothèque avec `If-None-Match: *` (Task 1 et Task 3 : test « empty cloud gets local library »).
- Le `replace` dû à la synchro ne doit pas redéclencher un envoi en boucle (Task 3 : test « applying cloud does not mark dirty when nothing new locally »).

---

### Task 1: Worker Cloudflare

**Files:**
- Create: `worker/src/index.js`, `worker/wrangler.toml`, `worker/package.json`, `worker/test/index.test.js`, `worker/.gitignore` (`node_modules/`, `.wrangler/`)

**Interfaces:**
- Produces (HTTP) :
  - `GET /library` → 200, corps = octets gzip, en-tête `ETag` (etag R2 entre guillemets) ; 404 si absent ; avec `If-None-Match: <etag>` égal → 304.
  - `PUT /library` corps octets gzip (≤ 16 Mo, sinon 413), avec soit `If-Match: <etag>` soit `If-None-Match: *` (sinon 428) → 200 `{"etag": "..."}` ; 412 si la condition échoue. Après succès : écrit aussi `backups/<YYYY-MM-DD>.json.gz` (écrase celle du jour) et supprime les `backups/` de plus de 30 jours.
  - Toute autre route → 404 ; clé absente/fausse → 401. `Cache-Control: no-store` partout.
- `wrangler.toml` : `name = "grimoire"`, `[[r2_buckets]] binding = "BUCKET"`, `bucket_name = "grimoire"`.

- [ ] **Step 1: tests (`node --test`) avec un faux bucket** (get/put avec `onlyIf.etagMatches` / `etagDoesNotMatch: "*"`, list, delete), noms et assertions :
  - `sans clé → 401`, `mauvaise clé → 401`
  - `GET vide → 404`
  - `PUT If-None-Match:* sur vide → 200 puis GET rend les mêmes octets et l'ETag renvoyé`
  - `PUT If-None-Match:* quand l'objet existe → 412`
  - `PUT If-Match périmé → 412 ; If-Match courant → 200`
  - `PUT sans condition → 428`
  - `GET If-None-Match égal → 304`
  - `PUT écrit backups/<date du jour>.json.gz et supprime une sauvegarde de 31 jours, garde celle de 29 jours`
  - `PUT de plus de 16 Mo → 413`
- [ ] **Step 2:** `cd worker && npm install && npm test` → échecs.
- [ ] **Step 3:** écrire `worker/src/index.js` (reprendre `sameKey` de `disney-music/worker/src/index.js`).
- [ ] **Step 4:** `npm test` → tout passe.
- [ ] **Step 5:** commit « Worker cloud de Grimoire ».

### Task 2: Client HTTP `CloudApi`

**Files:**
- Create: `app/lib/core/cloud_api.dart`, `app/lib/config.dart`, `app/test/cloud_api_test.dart`, `app/secrets.example.json`
- Modify: `.gitignore` (ajouter `app/secrets.json`)

**Interfaces:**
- `config.dart` : `const grimoireKey = String.fromEnvironment('GRIMOIRE_KEY'); const grimoireUrl = String.fromEnvironment('GRIMOIRE_URL');`
- `cloud_api.dart` :
  - `class CloudCopy { final Library library; final String etag; }`
  - `class CloudConflict implements Exception {}` (412), `class CloudUnavailable implements Exception {}` (réseau, délai de 30 s, autre statut)
  - `class CloudApi { CloudApi(String baseUrl, String key, {http.Client? client}); Future<CloudCopy?> download(); Future<String> upload(Library lib, {String? ifMatch}); }`
  - `download` : null si 404. `upload` : `ifMatch == null` → envoie `If-None-Match: *` ; renvoie le nouvel etag.

- [ ] **Step 1: tests avec `MockClient`** (`package:http/testing.dart`) :
  - `download sends key and gunzips library` (vérifie l'en-tête `X-Grimoire-Key`, livre `a` relu, etag lu depuis `ETag`)
  - `download returns null on 404`
  - `upload gzips body and uses If-None-Match when no etag` / `uses If-Match when etag given` ; renvoie l'etag du JSON
  - `upload throws CloudConflict on 412`
  - `network error throws CloudUnavailable`
- [ ] **Step 2:** `flutter test test/cloud_api_test.dart` → échec.
- [ ] **Step 3:** implémenter.
- [ ] **Step 4:** tests au vert.
- [ ] **Step 5:** commit.

### Task 3: Moteur `CloudSync` et branchement du contrôleur

**Files:**
- Create: `app/lib/core/cloud_sync.dart`, `app/test/cloud_sync_test.dart`
- Modify: `app/lib/core/library_controller.dart`

**Interfaces:**
- Consumes: `CloudApi`, `CloudCopy`, `CloudConflict`, `CloudUnavailable` (Task 2) ; `mergeLibraries(a, b)` (`a` = local, gagne les égalités).
- `LibraryController` :
  - nouveau `VoidCallback? onUserChange`, appelé par `edit`, `addBook` et `replace(lib)` ;
  - nouveau `Future<void> applySynced(Library lib)` : comme `replace` mais **sans** appeler `onUserChange`.
  - Les écrans d'import Booknode continuent d'appeler `replace` (donc marquent « changé »).
- `cloud_sync.dart` :
  - `class CloudSync { CloudSync(LibraryController c, CloudApi api, File stateFile, {Duration debounce = const Duration(seconds: 5)}); Future<void> pull(); void markChanged(); Future<void> flush(); void dispose(); }`
  - État persistant `stateFile` (JSON `{"etag": String?, "dirty": bool}`), écrit à chaque changement d'état (tmp + rename).
  - `pull()` : `download` ; si copie : **de façon synchrone après l'await**, `m = mergeLibraries(c.library, cloud.library)`, puis `applySynced(m.merged)` si `m.changedOnA > 0`, `etag = cloud.etag` ; si `m.changedOnB > 0` ou `dirty` → `flush()`. Si cloud vide → `flush()` avec `ifMatch: null`. `CloudUnavailable` avalée.
  - `markChanged()` : `dirty = true`, persiste, relance le minuteur `debounce` → `flush()`.
  - `flush()` : si `dirty` (ou cloud à compléter) : `upload(c.library, ifMatch: etag)` ; succès → `etag` = nouveau, `dirty = false` seulement si aucun `markChanged` n'a eu lieu pendant l'envoi ; `CloudConflict` → `pull()` (au plus 3 fois d'affilée) ; `CloudUnavailable` → garde `dirty`.
  - Un seul `pull`/`flush` à la fois (file d'attente / verrou simple).

- [ ] **Step 1: tests avec un faux `CloudApi`** (sous-classe en mémoire tenant `Library? stored`, `String etag`, compteurs, option « hors ligne ») :
  - `empty cloud gets local library` (après `pull`, `stored` contient le livre local ; `ifMatch` était null)
  - `cloud changes are merged in` (cloud a un livre `b` en plus → local l'a, aucun envoi si le local n'apporte rien)
  - `applying cloud does not mark dirty when nothing new locally` (aucun `upload` après `pull`, état `dirty == false`)
  - `local edit is uploaded after debounce` (`fakeAsync` ou `debounce: Duration.zero` + `pump`)
  - `edit during download survives` (le faux `download` attend un `Completer` ; on édite le livre `a` pendant l'attente ; après `pull`, l'édition est présente localement et envoyée)
  - `conflict refetches and merges` (le faux renvoie 412 une fois après qu'un « autre appareil » a ajouté `c` → à la fin `stored` contient `a` et `c`)
  - `offline keeps pending and pending survives restart` (hors ligne : `markChanged` + `flush` → `dirty` dans le fichier ; nouveau `CloudSync` sur le même fichier, en ligne, `pull` → envoi effectué)
- [ ] **Step 2:** `flutter test test/cloud_sync_test.dart` → échec.
- [ ] **Step 3:** implémenter `cloud_sync.dart` et les changements du contrôleur.
- [ ] **Step 4:** tests au vert, puis `flutter test` complet.
- [ ] **Step 5:** commit.

### Task 4: Branchement dans l'appli et retrait de l'ancienne synchro

**Files:**
- Modify: `app/lib/main.dart`, `app/lib/ui/home_screen.dart`, `app/pubspec.yaml`, `app/android/app/src/main/AndroidManifest.xml`, `app/test/home_screen_test.dart`
- Delete: `app/lib/core/sync.dart`, `app/lib/core/file_sync.dart`, `app/lib/ui/sync_screen.dart`, `app/test/sync_test.dart`, `app/test/file_sync_test.dart`, `app/test/sync_screen_file_test.dart`

**Interfaces:**
- Consumes: `CloudSync`, `CloudApi`, `grimoireKey`, `grimoireUrl`.
- `main.dart` : si clé et URL non vides, crée `CloudSync(library, CloudApi(grimoireUrl, grimoireKey), File('<support>/cloud_state.json'))`, `library.onUserChange = sync.markChanged`, lance `sync.pull()` sans l'attendre après `runApp`. Cycle de vie : `onResume`/`onShow` → `pull()` ; `onHide`/`onPause`/`onDetach` → `flush()` local puis `sync.flush()` ; `onExitRequested` → idem avec `sync.flush().timeout(3 s)`.

- [ ] **Step 1:** retirer l'entrée « Synchro » de la barre flottante et le paramètre `onSync` ; texte de l'accueil vide : `Ta bibliothèque est vide. Sur le PC, importe ton export Booknode depuis les réglages ; sur le téléphone, elle arrivera toute seule depuis le cloud.` ; adapter `home_screen_test.dart` (la liste des libellés devient `['Pile', 'En cours', 'Lus']`).
- [ ] **Step 2:** supprimer les fichiers listés ; `flutter pub remove mobile_scanner qr_flutter share_plus` ; retirer la permission `CAMERA` du manifeste (vérifier par `grep -rn "mobile_scanner\|camera" app/lib` qu'il n'en reste aucun usage).
- [ ] **Step 3:** brancher `main.dart`.
- [ ] **Step 4:** `flutter analyze` → aucun problème ; `flutter test` → tout passe ; `flutter build windows` et `flutter build apk --debug` → réussis.
- [ ] **Step 5:** commit.

### Task 5: Fabrication, guide, mise en place Cloudflare, vérification réelle, version 1.2.0

**Files:**
- Modify: `scripts/build-android.ps1`, `scripts/build-windows.ps1`, `CLAUDE.md` (section Publier : mentionner `app/secrets.json`), `app/pubspec.yaml` (`version: 1.2.0+3`), `RELEASE_NOTES.md`
- Create: `docs/guide-cloudflare.md`

- [ ] **Step 1:** les deux scripts refusent de fabriquer sans `app\secrets.json` (message : `app\secrets.json manquant (voir docs\guide-cloudflare.md).`) et ajoutent `--dart-define-from-file=secrets.json`.
- [ ] **Step 2:** `docs/guide-cloudflare.md` : bucket privé `grimoire`, `npm install`, `npx wrangler login`, clé (`python -c "import secrets;print(secrets.token_urlsafe(32))"`), `npx wrangler secret put APP_KEY`, `npx wrangler deploy`, remplir `app/secrets.json` ; restaurer une sauvegarde (`npx wrangler r2 object get grimoire/backups/<date>.json.gz --file x.gz --remote` puis `put grimoire/library.json.gz --file x.gz --remote`) ; « si la clé fuit » (nouvelle clé, `secret put`, refabriquer et publier).
- [ ] **Step 3 (avec Jules) :** Jules tape `! npx wrangler login` ; puis Claude : `npx wrangler r2 bucket create grimoire`, génère la clé, `secret put`, `deploy`, écrit `app/secrets.json`.
- [ ] **Step 4: vérification réelle :** `curl` sans clé → 401 ; avec clé `GET /library` → 404 ; lancer l'appli Windows fabriquée avec les secrets sur une **copie** de la bibliothèque (`GRIMOIRE_DATA` vers un dossier de test) → l'objet `library.json.gz` apparaît (`npx wrangler r2 object get … --remote`, gunzip, même nombre de livres) et `backups/<date>.json.gz` existe. Puis effacer l'objet de test si la copie différait de la vraie bibliothèque (le premier vrai lancement le recréera).
- [ ] **Step 5:** version 1.2.0 + `RELEASE_NOTES.md` (Nouveautés : synchro automatique par le cloud ; la synchro par QR code et par fichier disparaît) → **faire valider par Jules**.
- [ ] **Step 6 (après validation) :** commit, push, `scripts\build-android.ps1`, `scripts\publier-windows.ps1` ; vérifier les fichiers de la release `v1.2.0`.
