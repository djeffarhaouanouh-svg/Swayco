import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service.dart';
import 'profile_api.dart';
import 'supabase_service.dart';

/// Read/write helpers for the `blocked_users` table:
///
/// ```sql
/// create table blocked_users (
///   blocker uuid not null references auth.users(id) on delete cascade,
///   blocked uuid not null references auth.users(id) on delete cascade,
///   created_at timestamptz not null default now(),
///   primary key (blocker, blocked)
/// );
/// alter table blocked_users enable row level security;
/// create policy "blocker can manage their own blocks"
///   on blocked_users for all using (auth.uid() = blocker)
///   with check (auth.uid() = blocker);
/// ```
///
/// Read-side queries elsewhere (search results, chat threads, friend requests)
/// should join against this table so the blocking is enforced server-side.
abstract final class BlockApi {
  static SupabaseClient get _c => Supabase.instance.client;

  /// Insert a block row. Idempotent — uses upsert on the composite PK.
  static Future<void> block({
    required String blockerId,
    required String blockedId,
  }) async {
    if (!isSupabaseReady) return;
    if (blockerId.isEmpty || blockedId.isEmpty || blockerId == blockedId) {
      return;
    }
    try {
      await _c.from('blocked_users').upsert(
        {
          'blocker': blockerId,
          'blocked': blockedId,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        },
        onConflict: 'blocker,blocked',
      );
    } catch (e) {
      debugPrint('BlockApi.block failed: $e');
      rethrow;
    }
  }

  /// Remove a block row. Safe to call when no row exists.
  static Future<void> unblock({
    required String blockerId,
    required String blockedId,
  }) async {
    if (!isSupabaseReady) return;
    if (blockerId.isEmpty || blockedId.isEmpty) return;
    try {
      await _c
          .from('blocked_users')
          .delete()
          .eq('blocker', blockerId)
          .eq('blocked', blockedId);
    } catch (e) {
      debugPrint('BlockApi.unblock failed: $e');
      rethrow;
    }
  }

  /// True when [blockerId] currently has a block row pointing at [otherId].
  /// Useful for the "Bloquer / Débloquer" toggle in profile / chat headers.
  static Future<bool> isBlocked({
    required String blockerId,
    required String otherId,
  }) async {
    if (!isSupabaseReady || blockerId.isEmpty || otherId.isEmpty) return false;
    try {
      final row = await _c
          .from('blocked_users')
          .select('blocker')
          .eq('blocker', blockerId)
          .eq('blocked', otherId)
          .maybeSingle();
      return row != null;
    } catch (e) {
      debugPrint('BlockApi.isBlocked failed: $e');
      return false;
    }
  }

  /// Set of user ids who have *blocked me*, derived from the
  /// `my_blockers` SECURITY DEFINER RPC because the table-level RLS
  /// only authorises reading rows where the caller is the blocker. The
  /// chat list uses this to hide conversations where the peer has
  /// blocked me — sending into a black hole is worse UX than just
  /// not showing the thread.
  static Future<Set<String>> fetchMyBlockerIds() {
    if (!isSupabaseReady) return Future.value(const <String>{});
    // Plusieurs écrans la demandent au même instant (liste des messages,
    // compteur de non-lus, fil ouvert) : tant qu'une lecture est en vol, les
    // suivants attendent la même. Rien n'est gardé une fois la réponse arrivée
    // — un blocage se décide toujours sur une lecture réseau. La lecture en vol
    // n'est partagée qu'avec le MÊME compte : la réponse d'un compte ne doit
    // jamais servir à celui qui vient de le remplacer.
    final me = AuthService.currentUserId;
    final pending = _blockersInFlight;
    if (pending != null && pending.me == me) return pending.ids;
    late final Future<Set<String>> ids;
    ids = _fetchMyBlockerIds().whenComplete(() {
      if (identical(_blockersInFlight?.ids, ids)) _blockersInFlight = null;
    });
    _blockersInFlight = (me: me, ids: ids);
    return ids;
  }

  static ({String me, Future<Set<String>> ids})? _blockersInFlight;

  static Future<Set<String>> _fetchMyBlockerIds() async {
    try {
      final result = await _c.rpc('my_blockers');
      if (result is! List) return const <String>{};
      return result
          .map((r) => Map<String, dynamic>.from(r as Map)['blocker_id']
                  ?.toString() ??
              '')
          .where((id) => id.isNotEmpty)
          .toSet();
    } catch (e) {
      debugPrint('BlockApi.fetchMyBlockerIds failed: $e');
      return const <String>{};
    }
  }

  /// Les ids des personnes que J'AI bloquées — une seule requête.
  ///
  /// La liste des messages, le compteur de non-lus, les vues de profil et les
  /// profils enregistrés n'ont besoin que de ces ids pour cacher quelqu'un.
  /// Ils passaient par [fetchMyBlockedProfiles], qui lit ensuite le profil
  /// ENTIER de chaque personne bloquée : un aller-retour de plus à chaque
  /// fois, pour des profils que personne n'affichait. Vide en cas d'échec,
  /// comme [fetchMyBlockedProfiles].
  static Future<Set<String>> fetchMyBlockedIds(String blockerId) {
    if (!isSupabaseReady || blockerId.isEmpty) {
      return Future.value(const <String>{});
    }
    return _blockedIdsInFlight[blockerId] ??=
        _fetchMyBlockedIds(blockerId).whenComplete(() {
      _blockedIdsInFlight.remove(blockerId);
    });
  }

  static final Map<String, Future<Set<String>>> _blockedIdsInFlight = {};

  static Future<Set<String>> _fetchMyBlockedIds(String blockerId) async {
    try {
      final rows = await _c
          .from('blocked_users')
          .select('blocked')
          .eq('blocker', blockerId);
      final out = <String>{};
      for (final r in rows as List) {
        final id =
            Map<String, dynamic>.from(r as Map)['blocked']?.toString() ?? '';
        if (id.isNotEmpty) out.add(id);
      }
      return out;
    } catch (e) {
      debugPrint('BlockApi.fetchMyBlockedIds failed: $e');
      return const <String>{};
    }
  }

  /// Tous ceux qui doivent m'être cachés : ceux que j'ai bloqués ET ceux qui
  /// m'ont bloqué. Les deux lectures partent ensemble.
  static Future<Set<String>> fetchHiddenPeerIds(String myId) async {
    final both = await Future.wait([
      fetchMyBlockedIds(myId),
      fetchMyBlockerIds(),
    ]);
    return {...both[0], ...both[1]};
  }

  /// Hydrated list of profiles I've blocked, newest first. Used by the
  /// Settings → "Liste des bloqués" screen so each row can show the
  /// avatar + name and offer an Unblock action.
  static Future<List<RemoteProfile>> fetchMyBlockedProfiles(
    String blockerId,
  ) async {
    if (!isSupabaseReady || blockerId.isEmpty) return const [];
    try {
      final rows = await _c
          .from('blocked_users')
          .select('blocked, created_at')
          .eq('blocker', blockerId)
          .order('created_at', ascending: false);
      final ids = (rows as List)
          .map((r) => Map<String, dynamic>.from(r as Map)['blocked']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(growable: false);
      if (ids.isEmpty) return const [];
      // `await` obligatoire : sans lui la Future est rendue AVANT d'être
      // résolue, donc un échec réseau dans fetchByIds échappe au catch
      // ci-dessous et remonte à l'appelant au lieu de rendre une liste vide.
      return await ProfileApi.fetchByIds(ids);
    } catch (e) {
      debugPrint('BlockApi.fetchMyBlockedProfiles failed: $e');
      return const [];
    }
  }
}
