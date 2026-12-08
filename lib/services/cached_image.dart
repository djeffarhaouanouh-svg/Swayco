import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import 'cached_image_web.dart'
    if (dart.library.io) 'cached_image_io.dart' as impl;

/// L'image de [url], gardée sur l'appareil après son premier téléchargement
/// (voir ImageDiskCache) — à passer à `Image(image: …)` à la place de
/// `Image.network(url)`.
///
/// [decodeWidth] : la largeur, en pixels PHYSIQUES, à laquelle décoder. Une
/// photo de 1600 px peinte dans un rond de 44 points n'a pas à occuper
/// 10 Mo de mémoire décodée ; donner la largeur utile la ramène à quelques
/// dizaines de Ko et accélère d'autant son affichage. Sans effet sur le web.
ImageProvider<Object> cachedImage(String url, {int? decodeWidth}) {
  final p = impl.providerFor(url);
  if (decodeWidth == null || decodeWidth <= 0 || kIsWeb) return p;
  return ResizeImage(p, width: decodeWidth);
}

/// La largeur de décodage d'une image peinte en `cover` dans un carré de
/// [logicalSize] points. La marge (×1,5) laisse de quoi couvrir le carré avec
/// une photo en paysage sans l'agrandir.
int decodeWidthFor(BuildContext context, double logicalSize) {
  final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
  return (logicalSize * dpr * 1.5).ceil();
}
