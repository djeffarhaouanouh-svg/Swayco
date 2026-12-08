import 'package:flutter/painting.dart';

/// Sur le web, le navigateur tient déjà son propre cache HTTP : rien à ajouter.
ImageProvider<Object> providerFor(String url) => NetworkImage(url);
