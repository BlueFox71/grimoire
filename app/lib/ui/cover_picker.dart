import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/cloud_api.dart';
import '../core/cover_image.dart';

/// D'où viennent les images de couverture (remplaçable dans les tests).
class CoverSource {
  /// Octets de l'image choisie (galerie / fichier, ou appareil photo), null si annulé.
  final Future<List<int>?> Function({required bool camera}) pickImage;

  /// Envoie un JPEG au cloud et renvoie son adresse ; null quand l'appli n'a pas de cloud.
  final Future<String> Function(List<int> jpeg)? upload;

  /// Photo possible (téléphone seulement).
  final bool canUseCamera;

  const CoverSource({required this.pickImage, this.upload, this.canUseCamera = false});

  factory CoverSource.platform(CloudApi? api) => CoverSource(
        pickImage: ({required camera}) async {
          // Le téléphone réduit déjà la photo : moins de travail ensuite pour la ramener à 600 px.
          final f = await ImagePicker().pickImage(
            source: camera ? ImageSource.camera : ImageSource.gallery,
            maxWidth: 1200,
            maxHeight: 1800,
          );
          return f?.readAsBytes();
        },
        upload: api?.uploadCover,
        canUseCamera: Platform.isAndroid,
      );
}

/// Choix fait par Jules : [url] null = revenir à la couverture d'origine.
class CoverChoice {
  final String? url;
  const CoverChoice(this.url);
}

enum _Action { image, camera, link, reset }

/// Propose les façons de choisir une couverture. null si Jules annule ou si l'image n'a pas pu être envoyée
/// (un message le dit alors).
Future<CoverChoice?> chooseCover(BuildContext context, {required bool hasCustom, required bool hasOriginal}) async {
  final source = context.read<CoverSource>();
  final action = await showModalBottomSheet<_Action>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (source.upload != null)
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('Choisir une image'),
              onTap: () => Navigator.pop(sheet, _Action.image),
            ),
          if (source.upload != null && source.canUseCamera)
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.pop(sheet, _Action.camera),
            ),
          ListTile(
            leading: const Icon(Icons.link),
            title: const Text("Coller l'adresse d'une image"),
            onTap: () => Navigator.pop(sheet, _Action.link),
          ),
          if (hasCustom)
            ListTile(
              leading: const Icon(Icons.undo),
              title: Text(hasOriginal ? "Revenir à la couverture d'origine" : 'Retirer la couverture'),
              onTap: () => Navigator.pop(sheet, _Action.reset),
            ),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return null;
  switch (action) {
    case _Action.reset:
      return const CoverChoice(null);
    case _Action.link:
      final url = await _askLink(context);
      return url == null ? null : CoverChoice(url);
    case _Action.image:
    case _Action.camera:
      final bytes = await source.pickImage(camera: action == _Action.camera);
      if (bytes == null || !context.mounted) return null;
      return _uploadPicked(context, source, bytes);
  }
}

Future<CoverChoice?> _uploadPicked(BuildContext context, CoverSource source, List<int> bytes) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  // Ni un appui à côté ni le bouton retour ne ferment l'attente : sinon la fin de l'envoi fermerait l'écran dessous.
  final progress = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(canPop: false, child: Center(child: CircularProgressIndicator())),
  );
  navigator.push(progress);
  try {
    final jpeg = await compute(shrinkCover, bytes);
    if (jpeg == null) {
      messenger.showSnackBar(const SnackBar(content: Text("Ce fichier n'est pas une image.")));
      return null;
    }
    return CoverChoice(await source.upload!(jpeg));
  } on CloudUnavailable {
    messenger.showSnackBar(const SnackBar(content: Text('Il faut Internet pour ajouter une image. Réessaie une fois connecté.')));
    return null;
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text("Cette image n'a pas pu être utilisée.")));
    return null;
  } finally {
    if (progress.isActive) navigator.removeRoute(progress);
  }
}

Future<String?> _askLink(BuildContext context) => showDialog<String>(context: context, builder: (_) => const _LinkDialog());

class _LinkDialog extends StatefulWidget {
  const _LinkDialog();

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _field.text.trim();
    final uri = Uri.tryParse(t);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty) Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text("Adresse de l'image"),
        content: TextField(
          key: const Key('cover-link'),
          controller: _field,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://…'),
          onSubmitted: (_) => _submit(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          FilledButton(onPressed: _submit, child: const Text('Utiliser')),
        ],
      );
}
