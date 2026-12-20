import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'config.dart';
import 'core/app_update.dart';
import 'core/cloud_api.dart';
import 'core/cloud_sync.dart';
import 'core/library_controller.dart';
import 'core/library_store.dart';
import 'ui/cover.dart';
import 'ui/cover_picker.dart';
import 'ui/home_screen.dart';
import 'ui/pinned_tags.dart';
import 'ui/theme.dart';
import 'ui/theme_controller.dart';
import 'ui/update_prompt.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // GRIMOIRE_DATA permet d'ouvrir une autre bibliothèque (aperçu, essais) sans toucher à la vraie.
  final override = Platform.environment['GRIMOIRE_DATA'];
  final dir = override != null && override.isNotEmpty ? Directory(override) : await getApplicationSupportDirectory();
  final library = LibraryController(LibraryStore(dir));
  final theme = ThemeController();
  final pins = PinnedTags();
  await Future.wait([library.load(), theme.load(), pins.load()]);
  // Synchro cloud invisible, seulement si l'appli a été construite avec secrets.json.
  final api = grimoireKey.isEmpty || grimoireUrl.isEmpty ? null : CloudApi(grimoireUrl, grimoireKey);
  final cloud = api == null ? null : CloudSync(library, api, File('${dir.path}${Platform.pathSeparator}cloud_state.json'));
  if (api != null) coverHeaders = api.headersFor;
  library.onUserChange = cloud?.markChanged;
  // Sur le téléphone, l'appli se met à jour elle-même (sous Windows, c'est le Grenier).
  final update = Platform.isAndroid
      ? AppUpdateService(
          client: http.Client(),
          installedVersion: (await PackageInfo.fromPlatform()).version,
          cacheDir: await getTemporaryDirectory(),
          installer: AndroidApkInstaller(),
        )
      : null;
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: library),
        ChangeNotifierProvider.value(value: theme),
        ChangeNotifierProvider.value(value: pins),
        Provider.value(value: CoverSource.platform(api)),
      ],
      child: GrimoireApp(cloud: cloud, update: update),
    ),
  );
}

class GrimoireApp extends StatefulWidget {
  final CloudSync? cloud;
  final AppUpdateService? update;
  const GrimoireApp({super.key, this.cloud, this.update});

  @override
  State<GrimoireApp> createState() => _GrimoireAppState();
}

class _GrimoireAppState extends State<GrimoireApp> {
  // Enregistre tout de suite quand l'appli passe en arrière-plan ou se ferme
  // (sinon une modification de moins de 500 ms pourrait être perdue).
  // Au retour au premier plan, on va chercher ce qui a changé sur l'autre appareil.
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onHide: _flush,
    onPause: _flush,
    onDetach: _flush,
    onShow: _pull,
    onResume: _pull,
    onExitRequested: () async {
      await _flush().timeout(const Duration(seconds: 3), onTimeout: () {});
      return AppExitResponse.exit;
    },
  );

  DateTime _lastPull = DateTime.now();

  void _pull() {
    // onShow et onResume arrivent ensemble : une seule récupération.
    if (DateTime.now().difference(_lastPull) < const Duration(seconds: 2)) return;
    _lastPull = DateTime.now();
    widget.cloud?.pull();
  }

  Future<void> _flush() async {
    await context.read<LibraryController>().flush();
    await widget.cloud?.flush();
  }

  @override
  void initState() {
    super.initState();
    _lifecycle;
    widget.cloud?.pull();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Grimoire',
        debugShowCheckedModeBanner: false,
        theme: grimoireLight(),
        darkTheme: grimoireDark(),
        themeMode: context.watch<ThemeController>().mode,
        home: widget.update == null ? const HomeScreen() : UpdatePrompt(service: widget.update!, child: const HomeScreen()),
      );
}
