import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_api.dart';

/// Les derniers messages de chaque fil, gardés pour le rouvrir sans attendre.
///
/// Un fil s'ouvrait vide, puis se remplissait à l'arrivée de la première
/// lecture réseau. Ici, ce qu'on a vu la dernière fois est repeint TOUT DE
/// SUITE ; le fil relit ensuite ses messages exactement comme avant et
/// remplace cette liste dès que la réponse arrive (afficher-puis-revalider).
///
/// Deux étages :
///  * la mémoire — la liste entière des fils ouverts pendant la session, lue
///    de façon synchrone : un fil déjà ouvert se repeint à la première image ;
///  * l'appareil — les [_kDiskMessages] derniers messages des
///    [_kDiskConvs] derniers fils, pour le premier lancement à froid.
///
/// Jamais une source de vérité. Tout ce qui se DÉCIDE sur les messages (le
/// cadenas, le « lu », les notifications) continue de se décider sur la
/// lecture réseau : ce cache ne fait que remplir l'écran en attendant.
///
/// La clé porte le compte : deux comptes sur le même appareil ne se voient
/// jamais.
abstract final class ThreadCache {
  static const int _kMemConvs = 24;
  static const int _kDiskConvs = 20;
  static const int _kDiskMessages = 40;

  static final Map<String, List<ChatMessage>> _mem = {};

  static String _memKey(String uid, String conv) => '$uid|$conv';
  static String _key(String uid, String conv) => 'thread_cache_v1:$uid:$conv';
  static String _indexKey(String uid) => 'thread_cache_v1_index:$uid';

  /// Ce qui est en mémoire pour ce fil, sans attendre — `null` si rien.
  static List<ChatMessage>? peek(String uid, String conv) {
    if (uid.isEmpty || conv.isEmpty) return null;
    return _mem[_memKey(uid, conv)];
  }

  /// La mémoire, sinon l'appareil. `null` sur toute absence ou corruption,
  /// jamais d'exception.
  static Future<List<ChatMessage>?> load(String uid, String conv) async {
    if (uid.isEmpty || conv.isEmpty) return null;
    final mem = peek(uid, conv);
    if (mem != null) return mem;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(uid, conv));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final out = <ChatMessage>[];
      for (final row in decoded) {
        if (row is! Map) continue;
        final m = ChatMessage.fromMap(Map<String, dynamic>.from(row));
        if (m.id.isEmpty || m.conversationId != conv) continue;
        out.add(m);
      }
      if (out.isEmpty) return null;
      out.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return List<ChatMessage>.unmodifiable(out);
    } catch (e) {
      debugPrint('ThreadCache.load failed: $e');
      return null;
    }
  }

  /// Garde [messages] (du plus ancien au plus récent) pour ce fil. La mémoire
  /// est à jour tout de suite ; l'écriture sur l'appareil est best-effort.
  static Future<void> save(
    String uid,
    String conv,
    List<ChatMessage> messages,
  ) async {
    if (uid.isEmpty || conv.isEmpty) return;
    if (messages.isEmpty) return drop(uid, conv);
    final k = _memKey(uid, conv);
    _mem.remove(k);
    _mem[k] = messages;
    while (_mem.length > _kMemConvs) {
      _mem.remove(_mem.keys.first);
    }
    try {
      final tail = messages.length > _kDiskMessages
          ? messages.sublist(messages.length - _kDiskMessages)
          : messages;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key(uid, conv),
        jsonEncode([for (final m in tail) m.toMap()]),
      );
      // Les fils les plus récemment ouverts en dernier ; les plus anciens
      // tombent, pour que les préférences ne grossissent pas sans fin.
      final index = (prefs.getStringList(_indexKey(uid)) ?? const <String>[])
          .where((c) => c != conv)
          .toList()
        ..add(conv);
      while (index.length > _kDiskConvs) {
        await prefs.remove(_key(uid, index.removeAt(0)));
      }
      await prefs.setStringList(_indexKey(uid), index);
    } catch (e) {
      // Écriture ratée : le fil se rouvrira vide puis se remplira, comme avant.
      debugPrint('ThreadCache.save failed: $e');
    }
  }

  /// Oublie ce fil (conversation supprimée, ou vidée).
  static Future<void> drop(String uid, String conv) async {
    if (uid.isEmpty || conv.isEmpty) return;
    _mem.remove(_memKey(uid, conv));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(uid, conv));
      final index = prefs.getStringList(_indexKey(uid));
      if (index != null && index.contains(conv)) {
        await prefs.setStringList(
          _indexKey(uid),
          index.where((c) => c != conv).toList(),
        );
      }
    } catch (e) {
      debugPrint('ThreadCache.drop failed: $e');
    }
  }

  /// À la déconnexion : la mémoire ne garde rien du compte qui part. (Ce qui
  /// est sur l'appareil est rangé par compte et ne se lit que par lui.)
  static void clearMemory() => _mem.clear();
}
