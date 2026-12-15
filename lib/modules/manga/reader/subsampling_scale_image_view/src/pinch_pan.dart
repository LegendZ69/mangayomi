import 'dart:ui';

/// Where the image goes as two fingers pinch it: the point that was under
/// the fingers when they came down stays under them, so the image follows
/// them as they slide and zooms about them.
///
/// [translateStart] and [focalStart] are the image's translation and the
/// fingers' focal point when the gesture began, [focal] the focal point now
/// and [scaleRatio] the scale now over the scale then.
Offset pinchTranslation({
  required Offset translateStart,
  required Offset focalStart,
  required Offset focal,
  required double scaleRatio,
}) => focal - (focalStart - translateStart) * scaleRatio;
