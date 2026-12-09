import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Les traductions déjà obtenues, gardées sur l'appareil.
///
/// Elles ne vivaient que dans l'état de l'écran : rouvrir un fil jetait tout et
/// redemandait au moteur la traduction de chaque message étranger encore à
/// l'écran. Une conversation de trente messages, ça fait trente requêtes payées
/// à chaque ouverture — pour un texte qui ne change jamais. Et ça se voyait :
/// les bulles s'affichaient dans la langue de l'autre, puis basculaient une à
/// une.
///
/// Rien à invalider : un message ne se réécrit pas. La seule chose qui peut
/// périmer une traduction, c'est la langue vers laquelle elle a été faite — et
/// elle est dans la clé, donc changer la langue de son compte repart d'un cache
/// vide au lieu de resservir l'ancienne.
abstract final class TranslationCache {
  /// Le nombre de traductions gardées par fil et par langue.
  ///
  /// Au-delà, les plus anciennes tombent. Autant que le fil en charge (1000) :
  /// avec 300, un long fil redemandait les mêmes traductions à chaque ouverture.
  static const int _kMax = 1000;

  /// Le nombre de fils dont on garde les traductions : les [_kMaxThreads]
  /// ouverts le plus récemment. Les autres tombent.
  ///
  /// Sans cette borne, le cache ne faisait que grossir : une entrée par
  /// conversation, pour toujours, dans des préférences que l'app relit EN
  /// ENTIER à chaque démarrage. Chez quelqu'un qui a des centaines de fils,
  /// ça finissait par peser sur le lancement.
  ///
  /// On borne par FIL et non par ancienneté des messages : la traduction est
  /// automatique à l'ouverture, donc jeter celles d'un fil qu'on rouvre tous
  /// les jours, c'est les repayer tous les jours et revoir les bulles
  /// basculer. Un fil qu'on n'ouvre plus, lui, ne coûte rien à oublier — et
  /// s'il est rouvert un jour, seul ce qui est à l'écran est retraduit.
  static const int _kMaxThreads = 40;

  /// Préfixe de toutes les entrées de traduction.
  static const String _prefix = 'xl8:';

  /// L'ordre d'usage des entrées (la plus récemment ouverte en dernier).
  static const String _indexKey = 'xl8_index_v1';

  /// Une entrée par (conversation, langue). Les deux doivent être dans la clé :
  /// un même message peut être lu dans deux langues si le compte change.
  static String _key(String convId, String lang) => '$_prefix$lang:$convId';

  /// [_indexKey], en mémoire une fois lu.
  static List<String>? _index;

  /// [k] est-elle déjà l'entrée la plus récemment ouverte ?
  static bool _isMostRecent(String k) {
    final index = _index;
    return index != null && index.isNotEmpty && index.last == k;
  }

  /// Note que l'entrée [k] vient de servir, et fait tomber les plus anciennes
  /// au-delà de [_kMaxThreads]. Ne coûte rien quand [k] était déjà la dernière
  /// (le cas de toutes les traductions d'un même fil, écrites à la suite).
  static Future<void> _touch(SharedPreferences p, String k) async {
    var index = _index;
    var dirty = false;
    if (index == null) {
      final stored = p.getStringList(_indexKey);
      // Première fois avec la borne : les entrées déjà là (écrites avant
      // qu'elle existe) sont adoptées, sinon elles ne tomberaient jamais.
      index = stored != null
          ? List<String>.of(stored)
          : [
              for (final key in p.getKeys())
                if (key.startsWith(_prefix)) key,
            ];
      dirty = stored == null;
      _index = index;
    }
    if (index.isEmpty || index.last != k) {
      index
        ..remove(k)
        ..add(k);
      dirty = true;
    }
    while (index.length > _kMaxThreads) {
      final old = index.removeAt(0);
      _mem.remove(old);
      await p.remove(old);
      dirty = true;
    }
    if (dirty) await p.setStringList(_indexKey, index);
  }

  /// Repart de zéro en mémoire (tests).
  @visibleForTesting
  static void debugReset() {
    _mem.clear();
    _unchanged.clear();
    _index = null;
  }

  /// Les messages que le moteur a rendus INCHANGÉS (un émoji, « ok », un
  /// prénom) pendant cette session, par fil et par langue.
  ///
  /// En mémoire seulement, exprès. Ils ne sont pas gardés sur l'appareil : si
  /// le moteur s'est trompé en laissant une phrase telle quelle, la graver la
  /// figerait pour toujours, alors qu'ici elle est redemandée au prochain
  /// lancement. Mais d'ici là, rouvrir le fil ne la redemande plus — c'était
  /// trois appels par message concerné, à chaque ouverture.
  static final Map<String, Set<String>> _unchanged = {};

  /// Le moteur a répondu que [messageId] se lit tel quel dans [lang].
  static void noteUnchanged(String convId, String lang, String messageId) {
    if (convId.isEmpty || lang.isEmpty || messageId.isEmpty) return;
    (_unchanged[_key(convId, lang)] ??= <String>{}).add(messageId);
  }

  /// [messageId] a-t-il déjà été rendu inchangé pendant cette session ?
  static bool isUnchanged(String convId, String lang, String messageId) =>
      _unchanged[_key(convId, lang)]?.contains(messageId) ?? false;

  /// Ce qui est déjà en mémoire pour ce fil — évite de relire le disque à
  /// chaque message traduit, puisque c'est nous qui l'écrivons.
  static final Map<String, Map<String, String>> _mem = {};

  /// Ce qui est déjà en mémoire pour ce fil, sans attendre (vide si rien) :
  /// un fil rouvert peint ses traductions dès la première image, au lieu
  /// d'afficher la langue de l'autre le temps de relire le disque.
  static Map<String, String> peek(String convId, String lang) {
    if (convId.isEmpty || lang.isEmpty) return {};
    final cached = _mem[_key(convId, lang)];
    return cached == null ? {} : Map<String, String>.from(cached);
  }

  static Future<Map<String, String>> load(String convId, String lang) async {
    if (convId.isEmpty || lang.isEmpty) return {};
    final k = _key(convId, lang);
    final cached = _mem[k];
    if (cached != null) {
      // Déjà en mémoire. Ce fil vient d'être rouvert : il redevient le plus
      // récent (sans rien écrire s'il l'était déjà).
      if (cached.isNotEmpty && !_isMostRecent(k)) {
        try {
          await _touch(await SharedPreferences.getInstance(), k);
        } catch (e) {
          debugPrint('TranslationCache.load touch failed: $e');
        }
      }
      return Map<String, String>.from(cached);
    }
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(k);
      // Rien de gardé pour ce fil (deux personnes de même langue, par
      // exemple) : il ne prend la place d'aucun autre.
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, String>{
        for (final e in decoded.entries)
          if (e.value is String) e.key.toString(): e.value as String,
      };
      _mem[k] = out;
      await _touch(p, k);
      return Map<String, String>.from(out);
    } catch (e) {
      // Un cache illisible n'est pas une panne : on retraduit, c'est tout.
      debugPrint('TranslationCache.load failed: $e');
      return {};
    }
  }

  static Future<void> put({
    required String convId,
    required String lang,
    required String messageId,
    required String translated,
  }) async {
    if (convId.isEmpty || lang.isEmpty || messageId.isEmpty) return;
    if (translated.isEmpty) return;
    final k = _key(convId, lang);
    var map = _mem[k];
    if (map == null) {
      final loaded = await load(convId, lang);
      // Plusieurs traductions d'un fil tout neuf arrivent ensemble : chacune
      // lisait le disque de son côté et repartait avec SA copie, puis écrivait
      // par-dessus les autres — une seule survivait. La première à revenir
      // pose la carte, les suivantes complètent la même.
      map = _mem[k] ??= loaded;
    }
    map[messageId] = translated;
    // Les entrées d'un Map Dart gardent leur ordre d'insertion, donc les
    // premières sont bien les plus anciennes.
    if (map.length > _kMax) {
      for (final old in map.keys.take(map.length - _kMax).toList()) {
        map.remove(old);
      }
    }
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(k, jsonEncode(map));
      await _touch(p, k);
    } catch (e) {
      // Écriture ratée : la traduction reste valable pour cette session, elle
      // sera simplement redemandée à la prochaine ouverture.
      debugPrint('TranslationCache.put failed: $e');
    }
  }
}
