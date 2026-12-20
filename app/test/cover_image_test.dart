import 'package:flutter_test/flutter_test.dart';
import 'package:grimoire/core/cover_image.dart';
import 'package:image/image.dart' as img;

void main() {
  test('large images are shrunk to 600 px wide JPEG', () {
    final png = img.encodePng(img.Image(width: 1200, height: 1800));
    final out = img.decodeJpg(shrinkCover(png)!)!;
    expect(out.width, 600);
    expect(out.height, 900);
  });

  test('small images keep their size', () {
    final out = img.decodeJpg(shrinkCover(img.encodePng(img.Image(width: 300, height: 450)))!)!;
    expect(out.width, 300);
  });

  test('not an image gives null', () {
    expect(shrinkCover([1, 2, 3, 4]), isNull);
  });

  test('transparent areas become white, not black', () {
    final clear = img.Image(width: 10, height: 10, numChannels: 4);
    final out = img.decodeJpg(shrinkCover(img.encodePng(clear))!)!;
    expect(out.getPixel(5, 5).r, greaterThan(240));
  });
}
