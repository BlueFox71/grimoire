# Guide — Le cloud de Grimoire (Cloudflare)

Grimoire synchronise la bibliothèque entre le PC et le téléphone par un petit service Cloudflare (le
« Worker » du dossier `worker\`) qui range un seul fichier, `library.json.gz`, dans un stockage R2 privé
nommé `grimoire`. C'est le même compte Cloudflare que Disney Music. Tout est gratuit.

## Mise en place (une seule fois)

Dans un terminal ouvert sur `grimoire\worker` :

1. `npm install`
2. `npx wrangler login` — une page web s'ouvre : clique sur **Allow**.
3. Crée le stockage privé : `npx wrangler r2 bucket create grimoire` (ne jamais le rendre public).
4. Génère la clé secrète et garde-la :
   `python -c "import secrets;print(secrets.token_urlsafe(32))"`
5. Donne-la au service (colle-la quand c'est demandé) : `npx wrangler secret put APP_KEY`
6. Mets le service en ligne : `npx wrangler deploy`. Note l'adresse affichée
   (`https://grimoire.TON-NOM.workers.dev`).
7. Copie `app\secrets.example.json` en `app\secrets.json` et remplis `GRIMOIRE_KEY` (la clé) et
   `GRIMOIRE_URL` (l'adresse). Ce fichier n'est jamais commité ; sans lui, les scripts de fabrication refusent
   de fabriquer.

Vérification : `curl -H "X-Grimoire-Key: LA-CLE" https://grimoire.TON-NOM.workers.dev/library` répond 404
tant qu'aucun appareil n'a envoyé sa bibliothèque, puis renvoie le fichier compressé.

Après une modification du Worker : `npx wrangler deploy` (la clé et l'adresse ne changent pas).

## Sauvegardes et restauration

Au premier envoi de chaque jour, le service garde la bibliothèque telle qu'elle était **avant** ce premier
changement (donc l'état du début de la journée) dans `backups/AAAA-MM-JJ.json.gz`, pendant 30 jours. Pour revenir
à l'état du début d'un jour donné :

```
npx wrangler r2 object get grimoire/backups/2026-12-20.json.gz --file sauvegarde.json.gz --remote
npx wrangler r2 object put grimoire/library.json.gz --file sauvegarde.json.gz --content-type application/gzip --remote
```

Puis, **sur chaque appareil**, il faut que l'appli reparte de cette version : la fusion garde les informations
les plus récentes, donc une restauration ne « recule » que ce que les appareils n'ont pas en plus récent. Pour
un vrai retour arrière, remplacer aussi `grimoire.json` dans le dossier de données de l'appli (PC :
`%APPDATA%\fr.jules\grimoire`) par le contenu décompressé, et supprimer `cloud_state.json` à côté.

## Si la clé fuit

1. Génère une nouvelle clé (étape 4), puis `npx wrangler secret put APP_KEY`.
2. Mets-la dans `app\secrets.json`, refabrique et publie une nouvelle version. Les anciennes versions de
   l'appli ne se synchronisent plus jusqu'à la mise à jour.
