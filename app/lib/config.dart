/// Clé et adresse du cloud, compilées depuis `secrets.json` (`--dart-define-from-file`).
/// Vides : la synchro cloud est désactivée.
const grimoireKey = String.fromEnvironment('GRIMOIRE_KEY');
const grimoireUrl = String.fromEnvironment('GRIMOIRE_URL');
