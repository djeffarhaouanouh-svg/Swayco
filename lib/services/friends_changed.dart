import 'package:flutter/foundation.dart';

/// Avancé quand la liste de mes amis change (une demande acceptée de l'autre
/// côté) : Discover relit alors ses cartes.
final ValueNotifier<int> friendsChanged = ValueNotifier<int>(0);
