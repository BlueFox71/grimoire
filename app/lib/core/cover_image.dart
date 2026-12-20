import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Prépare une image choisie par Jules pour servir de couverture : 600 px de large au plus, en JPEG.
/// null si ce n'est pas une image lisible.
Uint8List? shrinkCover(List<int> bytes) {
  final decoded = img.decodeImage(Uint8List.fromList(bytes));
  if (decoded == null) return null;
  final image = img.bakeOrientation(decoded);
  final small = image.width > 600 ? img.copyResize(image, width: 600, interpolation: img.Interpolation.average) : image;
  return img.encodeJpg(small, quality: 85);
}
