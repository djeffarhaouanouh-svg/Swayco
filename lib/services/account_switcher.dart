import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import 'auth_service.dart';
import 'ios_callkit.dart';
import 'notification_client.dart';
import 'profile_api.dart';
import 'revenue_cat.dart';
import 'supabase_service.dart';

/// Un compte gardé sur ce téléphone pour pouvoir y revenir en un tap.
class SavedAccount {
  const SavedAccount({
    required this.id,
    required this.email,
    required this.name,
    required this.avatarUrl,
    required this.refreshToken,
    this.country = '',
    this.isPro = false,
  });

  final String id;
  final String email;
  final String name;
  final String avatarUrl;
  final String refreshToken;

  /// Pays du profil, tel qu'il est enregistré (« Brésil »).
  final String country;

  /// Pro ou Plus la dernière fois que ce compte était actif sur ce téléphone.
  final bool isPro;

  SavedAccount withToken(String token) => SavedAccount(
        id: id,
        email: email,
        name: name,
        avatarUrl: avatarUrl,
        refreshToken: token,
        country: country,
        isPro: isPro,
      );

  Map<String, String> toJson() => {
        'id': id,
        'email': email,
        'name': name,
        'avatar': avatarUrl,
        'token': refreshToken,
        'country': country,
        'pro': isPro ? '1' : '0',
      };

  static SavedAccount? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String s(String k) => raw[k]?.toString() ?? '';
    if (s('id').isEmpty || s('token').isEmpty) return null;
    return SavedAccount(
      id: s('id'),
      email: s('email'),
      name: s('name'),
      avatarUrl: s('avatar'),
      refreshToken: s('token'),
      country: s('country'),
      isPro: s('pro') == '1',
    );
  }
}

enum SwitchResult { ok, expired, failed }

/// « Changer de compte » (handoff `changer_compte`) : bascule en un tap entre
/// des comptes enregistrés sur l'appareil. Seul le compte actif reçoit les
/// notifications et les appels.
///
/// RÉSERVÉ à Iasmim : la fonction se débloque sur un téléphone où son compte
/// est connecté, et le reste ensuite (sinon, passée sur un autre compte, elle ne
/// pourrait plus revenir). Pour tous les autres utilisateurs, rien n'est
/// enregistré et rien ne change. Pas de limite au nombre de comptes.
abstract final class AccountSwitcher {
  static const String ownerId = '2b5383a3-9afa-4369-add9-87fe3f6298e6';

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _kList = 'saved_accounts_v1';
  static const _kUnlocked = 'account_switcher_unlocked';

  /// Vrai pendant une bascule / un ajout : l'application ignore alors les
  /// changements de session intermédiaires.
  static bool busy = false;

  /// Bumpé à la fin d'une bascule : l'application relit qui est connecté.
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  static GoTrueClient get _auth => Supabase.instance.client.auth;

  static Future<bool> available() async {
    if (!isSupabaseReady) return false;
    if (AuthService.currentUserId == ownerId) return true;
    try {
      return await _storage.read(key: _kUnlocked) == '1';
    } catch (e) {
      debugPrint('AccountSwitcher.available failed: $e');
      return false;
    }
  }

  static Future<List<SavedAccount>> list() async {
    try {
      final raw = await _storage.read(key: _kList);
      if (raw == null || raw.isEmpty) return [];
      return [
        for (final e in jsonDecode(raw) as List) ?SavedAccount.fromJson(e),
      ];
    } catch (e) {
      debugPrint('AccountSwitcher.list failed: $e');
      return [];
    }
  }

  static Future<void> _save(List<SavedAccount> all) => _storage.write(
        key: _kList,
        value: jsonEncode([for (final a in all) a.toJson()]),
      );

  /// Les écritures de la liste passent une par une : les jetons tournent, et
  /// une écriture en retard qui remettrait un ancien jeton ferait révoquer la
  /// session de ce compte.
  static Future<void> _queue = Future<void>.value();

  static Future<T> _serial<T>(Future<T> Function() task) {
    final run = _queue.then((_) => task());
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Enregistre (ou met à jour) le compte connecté avec son jeton le plus
  /// récent. Les jetons tournent : à rappeler à chaque rafraîchissement.
  static Future<void> rememberCurrent({bool fetchProfile = true}) async {
    if (!isSupabaseReady) return;
    final session = _auth.currentSession;
    final token = session?.refreshToken ?? '';
    final uid = session?.user.id ?? '';
    if (uid.isEmpty || token.isEmpty) return;
    try {
      if (uid == ownerId) await _storage.write(key: _kUnlocked, value: '1');
      if (!await available()) return;
      var name = '';
      var avatar = '';
      String? country;
      bool? pro;
      if (fetchProfile) {
        try {
          final p = await ProfileApi.fetchById(uid);
          name = p?.displayName.trim() ?? '';
          avatar = p?.bestAvatarUrl ?? '';
          country = p?.country.trim();
          if (p != null) pro = p.isPro || p.isPlus || RevenueCat.proActive.value;
        } catch (_) {}
      }
      await _serial(() async {
        final all = await list();
        final i = all.indexWhere((a) => a.id == uid);
        final old = i < 0 ? null : all[i];
        final entry = SavedAccount(
          id: uid,
          email: session?.user.email ?? old?.email ?? '',
          name: name.isNotEmpty ? name : (old?.name ?? ''),
          avatarUrl: avatar.isNotEmpty ? avatar : (old?.avatarUrl ?? ''),
          // Le jeton a pu tourner pendant la lecture du profil : on relit.
          refreshToken: _auth.currentSession?.user.id == uid
              ? (_auth.currentSession?.refreshToken ?? token)
              : token,
          country: country ?? old?.country ?? '',
          isPro: pro ?? old?.isPro ?? false,
        );
        if (i < 0) {
          all.add(entry);
        } else {
          all[i] = entry;
        }
        await _save(all);
      });
    } catch (e) {
      debugPrint('AccountSwitcher.rememberCurrent failed: $e');
    }
  }

  /// Oublie la connexion gardée sur ce téléphone (le compte, lui, reste).
  static Future<void> remove(String id) async {
    try {
      await _serial(
          () async => _save([for (final a in await list()) if (a.id != id) a]));
    } catch (e) {
      debugPrint('AccountSwitcher.remove failed: $e');
    }
  }

  /// Détache l'appareil du compte [uid] (notifications, appels, achats), comme
  /// une déconnexion mais SANS fermer sa session.
  static Future<void> _unlink(String uid) async {
    if (uid.isEmpty) return;
    Future<void> step(Future<void> Function() f) async {
      try {
        await f().timeout(const Duration(seconds: 8));
      } catch (e) {
        debugPrint('AccountSwitcher.unlink step failed: $e');
      }
    }

    await step(() => NotificationClient.unregister(uid));
    await step(() => IosCallKit.unregisterToken(uid));
    await step(RevenueCat.logOut);
  }

  static Future<void> _relink(String uid) async {
    if (uid.isEmpty) return;
    unawaited(NotificationClient.registerIfAuthorized(uid));
    unawaited(IosCallKit.registerToken(uid));
    unawaited(RevenueCat.identify(uid));
  }

  static Future<SwitchResult> switchTo(SavedAccount target) async {
    if (busy || !isSupabaseReady) return SwitchResult.failed;
    final previous = AuthService.currentUserId;
    if (target.id == previous) return SwitchResult.ok;
    busy = true;
    var result = SwitchResult.failed;
    String previousToken = '';
    try {
      await rememberCurrent();
      previousToken = _auth.currentSession?.refreshToken ?? '';
      await _unlink(previous);
      // Le jeton le plus récent connu pour ce compte.
      final fresh = await _serial(
          () async => (await list()).where((a) => a.id == target.id).toList());
      await _auth.setSession(
        fresh.isEmpty ? target.refreshToken : fresh.first.refreshToken,
      );
      AuthService.lastSignInMethod = '';
      await rememberCurrent();
      result = SwitchResult.ok;
    } on AuthException catch (e) {
      debugPrint('AccountSwitcher.switchTo auth: $e');
      if (e is! AuthRetryableFetchException) {
        // Jeton expiré ou révoqué : il ne servira plus.
        await remove(target.id);
        result = SwitchResult.expired;
      }
    } catch (e) {
      debugPrint('AccountSwitcher.switchTo failed: $e');
    }
    if (result != SwitchResult.ok) {
      // Un échec a pu fermer la session en cours : on la rouvre.
      try {
        if (AuthService.currentUserId != previous && previousToken.isNotEmpty) {
          await _auth.setSession(previousToken);
          await rememberCurrent(fetchProfile: false);
        }
        await _relink(AuthService.currentUserId);
      } catch (e) {
        debugPrint('AccountSwitcher.restore failed: $e');
      }
    }
    busy = false;
    changed.value++;
    return result;
  }

  /// Messages non lus de chaque compte enregistré INACTIF (id → nombre). Un
  /// seul compte est connecté : on ouvre pour chacun un jeton d'accès court à
  /// partir de son jeton gardé (aussitôt réenregistré, il a tourné), puis on
  /// compte avec SES droits. Un compte en échec est absent du résultat : la
  /// ligne n'affiche alors rien, jamais « 0 ».
  static Future<Map<String, int>> unreadForInactive() async {
    if (!isSupabaseReady || busy) return const {};
    final me = AuthService.currentUserId;
    final out = <String, int>{};
    for (final a in await list()) {
      if (a.id == me) continue;
      try {
        final access = await _accessTokenFor(a.id);
        if (access == null) continue;
        final n = await _countUnread(a.id, access);
        if (n != null) out[a.id] = n;
      } catch (e) {
        debugPrint('AccountSwitcher.unread failed: $e');
      }
    }
    return out;
  }

  static Future<String?> _accessTokenFor(String id) => _serial(() async {
        if (busy || AuthService.currentUserId == id) return null;
        final all = await list();
        final i = all.indexWhere((a) => a.id == id);
        if (i < 0) return null;
        final res = await http
            .post(
              Uri.parse(
                '${resolvedSupabaseUrl()}/auth/v1/token?grant_type=refresh_token',
              ),
              headers: {
                'apikey': resolvedSupabasePublishableKey(),
                'Content-Type': 'application/json',
              },
              body: jsonEncode({'refresh_token': all[i].refreshToken}),
            )
            .timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) return null;
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final access = body['access_token']?.toString() ?? '';
        final next = body['refresh_token']?.toString() ?? '';
        if (access.isEmpty || next.isEmpty) return null;
        // L'ancien jeton ne vaut plus : le nouveau est gardé tout de suite.
        all[i] = all[i].withToken(next);
        await _save(all);
        return access;
      });

  /// Même règle que la pastille de l'app : un message reçu est non lu tant
  /// que son fil n'a pas été ouvert depuis. Fenêtre de 30 jours.
  static Future<int?> _countUnread(String id, String access) async {
    final base = '${resolvedSupabaseUrl()}/rest/v1';
    final headers = {
      'apikey': resolvedSupabasePublishableKey(),
      'Authorization': 'Bearer $access',
    };
    final since = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 30))
        .toIso8601String();
    final responses = await Future.wait([
      http.get(
        Uri.parse('$base/conversation_reads?select=conversation_id,last_read_at'
            '&user_id=eq.$id'),
        headers: headers,
      ),
      http.get(
        Uri.parse('$base/messages?select=conversation_id,created_at'
            '&recipient=eq.$id&created_at=gt.${Uri.encodeQueryComponent(since)}'
            '&order=created_at.desc&limit=500'),
        headers: headers,
      ),
    ]).timeout(const Duration(seconds: 8));
    if (responses.any((r) => r.statusCode != 200)) return null;
    final reads = <String, DateTime>{
      for (final r in jsonDecode(responses[0].body) as List)
        if (r is Map &&
            DateTime.tryParse(r['last_read_at']?.toString() ?? '') != null)
          r['conversation_id'].toString():
              DateTime.parse(r['last_read_at'].toString()),
    };
    var n = 0;
    for (final m in jsonDecode(responses[1].body) as List) {
      if (m is! Map) continue;
      final at = DateTime.tryParse(m['created_at']?.toString() ?? '');
      if (at == null) continue;
      final seen = reads[m['conversation_id']?.toString() ?? ''];
      if (seen == null || at.isAfter(seen)) n++;
    }
    return n;
  }

  /// Avant d'ouvrir l'écran de connexion pour « Ajouter un compte ».
  static Future<String> beginAdd() async {
    busy = true;
    final previous = AuthService.currentUserId;
    await rememberCurrent();
    await _unlink(previous);
    return previous;
  }

  /// Au retour de cet écran (compte ajouté, ou annulé).
  static Future<void> endAdd(String previous) async {
    if (AuthService.currentUserId == previous) {
      await _relink(previous);
    } else {
      await rememberCurrent();
    }
    busy = false;
    changed.value++;
  }

  /// Déconnexion / suppression du compte actif : s'il reste d'autres comptes
  /// enregistrés, on bascule sur le suivant et on rend `true` ; sinon on retire
  /// juste celui-ci de la liste (la déconnexion habituelle suit).
  static Future<bool> leaveCurrentForAnother() async {
    if (!isSupabaseReady) return false;
    final current = AuthService.currentUserId;
    final others = [for (final a in await list()) if (a.id != current) a];
    await remove(current);
    if (others.isEmpty) return false;
    busy = true;
    try {
      await AuthService.signOut();
    } catch (e) {
      debugPrint('AccountSwitcher.signOut failed: $e');
    }
    for (final a in others) {
      try {
        await _auth.setSession(a.refreshToken);
        AuthService.lastSignInMethod = '';
        await rememberCurrent();
        break;
      } catch (e) {
        debugPrint('AccountSwitcher.next failed: $e');
        if (e is AuthException && e is! AuthRetryableFetchException) {
          await remove(a.id);
        }
      }
    }
    busy = false;
    changed.value++;
    return true;
  }
}
