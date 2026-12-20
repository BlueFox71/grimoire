# Synchro par le cloud — conception

## Intention

Jules utilise seul Grimoire, sur le PC (Windows) et sur le téléphone (Android). Il n'a pas de réseau local
commun aux deux : la synchro par QR code (même Wi-Fi) ne marche pas chez lui, et la synchro par fichier de la
1.1.0 demande trop de manipulations. On la remplace par une synchro par le cloud, sur le modèle de Disney Music
(`D:\Documents\Logiciels persos\disney-music` : Worker Cloudflare devant un bucket R2 privé, clé partagée
intégrée à l'appli).

Ce que Jules attend, dans ses mots : « quand on ouvre le portable, le code demande le cloud pour être synchro ».
Il retrouve, en ouvrant Grimoire sur un appareil, ce qu'il a fait sur l'autre, **sans rien toucher et sans rien
voir** (synchro invisible, décision de Jules).

## Objectifs

- À l'ouverture de l'appli (et au retour au premier plan), récupérer la bibliothèque du cloud et la fusionner
  avec la bibliothèque locale.
- Après chaque modification locale, envoyer la bibliothèque au cloud automatiquement (avec un court délai), et
  au passage en arrière-plan / à la fermeture.
- Ne jamais perdre une modification faite sur l'un des deux appareils, même si les deux ont changé depuis la
  dernière synchro.
- Fonctionner hors ligne : l'appli marche avec ses données locales et rattrape le cloud plus tard.

## Non-objectifs

- Pas de comptes, pas de connexion, pas de profils (un seul utilisateur).
- Aucune interface de synchro : ni bouton, ni indicateur, ni message d'erreur (décision de Jules : invisible).
- Pas de synchro en temps réel entre deux appareils ouverts en même temps.
- Pas de synchro des réglages propres à l'appareil (thème, thèmes épinglés, tri) : ils restent locaux.

## Anti-objectifs

- Un appareil qui écrase en silence les changements de l'autre.
- Une bibliothèque vidée ou abîmée sans moyen de revenir en arrière.
- Un démarrage ralenti ou bloqué par le réseau.

## Ce qu'on retire

Tout le système de synchro actuel :

- la synchro par QR code : `app/lib/core/sync.dart`, `test/sync_test.dart` ;
- la synchro par fichier : `app/lib/core/file_sync.dart`, `test/file_sync_test.dart`, `test/sync_screen_file_test.dart` ;
- l'écran `app/lib/ui/sync_screen.dart` et l'entrée « Synchro » de la barre flottante (`home_screen.dart`) ;
- les paquets devenus inutiles (`mobile_scanner`, `qr_flutter`, `share_plus`) et la permission caméra Android
  s'il n'en reste plus d'usage ;
- les textes qui renvoient à la synchro (ex. l'accueil vide : « sur le téléphone, lance une synchro ») : à
  réécrire (sur le téléphone vide, la bibliothèque arrive du cloud toute seule).

`merge.dart` (fusion champ par champ) **reste** : c'est le cœur de la nouvelle synchro.

## Décisions prises

### Serveur (comme Disney Music, décision de Jules)

- Un Worker Cloudflare **dédié** `grimoire` et un bucket R2 **privé** `grimoire`, sur le compte Cloudflare de
  Jules (le même que Disney Music), dans un dossier `worker/` du dépôt (JavaScript sans dépendance, `wrangler`
  en dev, tests comme `disney-music/worker/test`).
- Accès par une clé partagée dans l'en-tête `X-Grimoire-Key`, comparée en temps constant ; 401 sinon. Secret
  Wrangler `APP_KEY`.
- **La clé est intégrée à l'appli** (`--dart-define-from-file=secrets.json`, fichier `app/secrets.json` ignoré
  par git, modèle `app/secrets.example.json`), décision de Jules **en connaissant le risque** : le dépôt et les
  releases sont publics, quelqu'un pourrait extraire la clé et lire ou effacer la bibliothèque. Parade : les
  sauvegardes côté serveur (ci-dessous).
- Le Worker ne sert qu'un seul objet, la bibliothèque, et ses sauvegardes. Il le traite comme un blob opaque (il
  ne lit pas le JSON).

### Format et transport

- La bibliothèque fait environ 2 Mo de JSON (≈ 900 livres) : elle est envoyée et stockée **compressée en gzip**
  (`dart:io` `GZipCodec`), pour ménager les données mobiles.
- Le cloud contient le même JSON que `grimoire.json` (`Library.toJson()`), compressé.

### Fusion plutôt qu'écrasement

Contrairement à Disney Music (dernier envoi gagnant sur tout le profil), on **fusionne** avec
`mergeLibraries` existant (horodatage par groupe de champs : statut, note, commentaire, étiquettes,
suppression, données Booknode). Rien n'est perdu si les deux appareils ont changé.

### Quand

- **Ouverture** : après le chargement local (l'appli s'affiche tout de suite avec les données locales), récupérer
  le cloud en arrière-plan, fusionner, remplacer la bibliothèque locale si la fusion change quelque chose, puis
  renvoyer au cloud si la fusion contient des choses que le cloud n'a pas.
- **Retour au premier plan** (téléphone qu'on rouvre sans que l'appli ait été tuée) : même chose. *Choix de
  Claude*, cohérent avec « quand on ouvre ».
- **Après une modification** (statut, note, commentaire, étiquettes, livre ajouté, import Booknode, suppression) :
  envoi après quelques secondes sans nouvelle modification.
- **Passage en arrière-plan / fermeture** : envoi immédiat de ce qui est en attente (sous Windows, la fermeture
  attend au plus quelques secondes).

### Écritures concurrentes

Le serveur doit refuser un envoi fondé sur une version périmée (les deux appareils peuvent envoyer à peu près en
même temps) : l'appli retient la version du cloud qu'elle a fusionnée en dernier et l'envoi échoue si le cloud
a changé entre-temps ; dans ce cas l'appli récupère, fusionne, renvoie.

### Hors ligne et erreurs

Toute erreur réseau est silencieuse. L'appli retient qu'il reste des changements à envoyer (même après un
redémarrage) et réessaie au prochain changement, au prochain retour au premier plan ou à la prochaine ouverture.

### Sauvegardes côté serveur

Le serveur garde une copie datée par jour de la bibliothèque (la dernière version de chaque jour), sur environ
30 jours, pour pouvoir restaurer après un effacement accidentel ou malveillant. La restauration se fait à la
main (console Cloudflare ou `wrangler r2 object`), documentée dans le guide. Les sauvegardes locales actuelles
(`LibraryStore.backup`) restent.

### Premier passage à la version cloud

Aucune étape de migration : le premier appareil qui s'ouvre trouve le cloud vide et y envoie sa bibliothèque ;
le second fusionne. L'ordre n'a pas d'importance.

### Sans clé (tests, développement)

Si l'appli est construite sans `secrets.json`, la synchro cloud est simplement désactivée (aucune erreur). Les
tests n'appellent jamais le vrai serveur.

### Publication

- `scripts/build-android.ps1` et la fabrication Windows de `publier-windows` ajoutent
  `--dart-define-from-file=secrets.json` et refusent de fabriquer si `app/secrets.json` manque.
- Guide de mise en place `docs/guide-cloudflare.md` (création du bucket, `wrangler login`, clé, `deploy`,
  restauration d'une sauvegarde), sur le modèle de celui de Disney Music.
- Mise en place Cloudflare pendant la session (*choix de Claude*) : Jules lance seulement `npx wrangler login`
  (connexion interactive) ; Claude crée le bucket, la clé, `secrets.json` et déploie le Worker, puis vérifie un
  aller-retour réel avec le serveur avant de publier.
- Version **1.2.0**, avec `RELEASE_NOTES.md` réécrit (à faire valider par Jules) : la synchro par QR code et par
  fichier disparaissent, la synchro est maintenant automatique.

## Ce qui est laissé au constructeur

- Les routes exactes du Worker et le mécanisme de version (etag R2 / `If-Match` ou équivalent).
- Le délai d'envoi après modification (Disney Music : 5 s) et le délai maximal à la fermeture.
- Où brancher le marquage « changé » (dans `LibraryController` : `edit`, `addBook`, `replace` après import, mais
  pas le `replace` provoqué par la synchro elle-même).
- Comment éviter qu'une fusion arrivant du cloud écrase une modification faite pendant le téléchargement (piste :
  fusionner avec la bibliothèque courante au moment de remplacer, de façon synchrone).
- Le nombre de tentatives en cas de conflit d'écriture.
- Le fichier d'état local de la synchro (version du cloud connue, changements en attente).
- La limite de taille acceptée par le Worker.
