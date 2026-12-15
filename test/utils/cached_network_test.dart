import 'package:extended_image/extended_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/utils/cached_network.dart';

/// The network provider behind the image [widget] shows.
CustomExtendedNetworkImageProvider _providerOf(Widget widget) {
  var image = (widget as ExtendedImage).image;
  if (image is ExtendedResizeImage) image = image.imageProvider;
  return image as CustomExtendedNetworkImageProvider;
}

void main() {
  // Without a limit a failed thumbnail is not remembered either: every
  // remount of a history row or a search card asked the dead host again.
  test('thumbnails give up on a host that does not answer', () {
    const url = 'https://covers.example/a.jpg';

    expect(
      _providerOf(
        cachedNetworkImage(
          imageUrl: url,
          width: 40,
          height: 60,
          fit: BoxFit.cover,
        ),
      ).timeLimit,
      isNotNull,
    );
    expect(
      _providerOf(
        cachedCompressedNetworkImage(
          imageUrl: url,
          width: 40,
          height: 60,
          fit: BoxFit.cover,
        ),
      ).timeLimit,
      isNotNull,
    );
  });
}
