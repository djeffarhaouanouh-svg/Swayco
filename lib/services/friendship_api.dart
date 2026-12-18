import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_strings.dart';
import 'attribution.dart';
import 'account_guard.dart';
import 'profile_api.dart';
import 'push_dispatcher.dart';
import 'supabase_service.dart';

class IncomingFriendRequest {
  const IncomingFriendRequest({required this.friendship, this.requester});
  final Friendship friendship;
  final RemoteProfile? requester;
}

enum FriendshipStatus { none, pendingOutgoing, pendingIncoming, accepted, rejected }

enum FriendDirection { followers, following }

class Friendship {
  const Friendship({
    required this.id,
    required this.requester,
    required this.addressee,
    required this.status,
    this.matchedAt,
    this.createdAt,
    this.kind = 'like',
  });

  /// Quand la demande a été envoyée.
  final DateTime? createdAt;

  /// 'like' (le cœur) ou 'friend' (le bouton ami), migration 0102.
  final String kind;

  bool get isFriendRequest => kind == 'friend';

  final String id;
  final String requester;
  final String addressee;
  final String status;

  /// When the two sides became a match (`responded_at`), falling back to when
  /// the like was sent. Drives the "newest match first" order of the bubbles.
  final DateTime? matchedAt;

  factory Friendship.fromMap(Map<String, dynamic> m) => Friendship(
        id: m['id']?.toString() ?? '',
        requester: m['requester']?.toString() ?? '',
        addressee: m['addressee']?.toString() ?? '',
        status: m['status']?.toString() ?? 'pending',
        createdAt: DateTime.tryParse(m['created_at']?.toString() ?? '')?.toUtc(),
        kind: m['kind']?.toString() == 'friend' ? 'friend' : 'like',
        matchedAt:
            DateTime.tryParse(
              (m['responded_at'] ?? m['created_at'] ?? '').toString(),
            )?.toUtc(),
      );

  /// The "other side" of the relation from [meId]'s perspective.
  String peerOf(String meId) => requester == meId ? addressee : requester;
}

/// Ce que la page Activité remonte dans le temps.
const Duration kActivityWindow = Duration(days: 7);

abstract final class FriendshipApi {
  static SupabaseClient get _c => Supabase.instance.client;

  /// Realtime listener for friendship rows that involve [userId] (either
  /// as requester or addressee). Fires on every INSERT/UPDATE so the
  /// caller can refresh their friend list / incoming-requests inbox
  /// without waiting for a tab open or app resume. Returns the channel
  /// so callers can `removeChannel` it on dispose.
  static RealtimeChannel subscribeMine({
    required String userId,
    required void Function() onChange,
  }) {
    final channel = _c
        .channel('friendships:$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'friendships',
          callback: (payload) {
            // The filter is server-side via the .or below would only
            // accept one column per filter. Easier to re-fetch on every
            // friendship change and let RLS filter what we can see.
            onChange();
          },
        );
    channel.subscribe();
    return channel;
  }

  /// Pending invitations addressed TO me, hydrated with the requester's
  /// profile so the UI can render avatar + name without a second query.
  static Future<List<IncomingFriendRequest>> fetchIncomingPendingWithProfiles(
    String meId,
  ) async {
    if (!isSupabaseReady || meId.isEmpty) return const [];
    final rows = await _c
        .from('friendships')
        .select()
        .eq('addressee', meId)
        .eq('status', 'pending');
    final friendships = (rows as List)
        .map((r) => Friendship.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList(growable: false);
    if (friendships.isEmpty) return const [];

    final requesterIds = friendships
        .map((f) => f.requester)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final profiles = await ProfileApi.fetchByIds(requesterIds);
    final byId = {for (final p in profiles) p.id: p};
    return [
      for (final f in friendships)
        IncomingFriendRequest(friendship: f, requester: byId[f.requester]),
    ];
  }

  /// La page Activité : ce qu'on m'a envoyé, en attente ou accepté, du plus
  /// récent au plus ancien, avec le profil de la personne.
  static Future<List<IncomingFriendRequest>> fetchActivity(String meId) async {
    if (!isSupabaseReady || meId.isEmpty) return const [];
    final rows = await _c
        .from('friendships')
        .select()
        .eq('addressee', meId)
        .inFilter('status', ['pending', 'accepted'])
        // Au-delà de sept jours, la page ne les montre plus.
        .gte('created_at',
            DateTime.now().toUtc().subtract(kActivityWindow).toIso8601String())
        .order('created_at', ascending: false)
        .limit(100);
    final friendships = (rows as List)
        .map((r) => Friendship.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList(growable: false);
    if (friendships.isEmpty) return const [];
    final profiles = await ProfileApi.fetchByIds(
        {for (final f in friendships) f.requester}.toList());
    final byId = {for (final p in profiles) p.id: p};
    return [
      for (final f in friendships)
        if (byId[f.requester] != null)
          IncomingFriendRequest(friendship: f, requester: byId[f.requester]),
    ];
  }

  /// Accepted friends, hydrated with profile rows. Direction picks which
  /// side of the relation [meId] is on:
  /// - followers  → people who sent ME a request that I accepted.
  /// - following  → people I sent a request to and they accepted.
  ///
  /// Uses the `friendship_accepted_peers` SECURITY DEFINER RPC to get the
  /// peer ids (so the result is correct even under restrictive RLS on
  /// `friendships`), then hydrates them via `profiles`.
  static Future<List<RemoteProfile>> fetchAcceptedPeers({
    required String meId,
    required FriendDirection direction,
  }) async {
    if (!isSupabaseReady || meId.isEmpty) return const [];
    try {
      final result = await _c.rpc(
        'friendship_accepted_peers',
        params: {
          'p_user_id': meId,
          'p_direction':
              direction == FriendDirection.followers ? 'followers' : 'following',
        },
      );
      if (result is! List) return const [];
      final peerIds = result
          .map((r) => Map<String, dynamic>.from(r as Map)['peer_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList(growable: false);
      if (peerIds.isEmpty) return const [];
      // `await` obligatoire : sans lui un échec réseau dans fetchByIds
      // échappe au catch ci-dessous (la Future est rendue avant d'être
      // résolue) et casse l'écran au lieu de rendre une liste vide.
      return await ProfileApi.fetchByIds(peerIds);
    } catch (e) {
      debugPrint('FriendshipApi.fetchAcceptedPeers failed: $e');
      return const [];
    }
  }

  /// Fetch every friendship row involving [meId] in either direction.
  /// Les lectures de [fetchMine] en cours, par compte : ouvrir un fil la
  /// demandait deux fois au même instant (l'état d'amitié, puis le cadenas).
  /// Une lecture en vol sert aux deux ; rien n'est gardé après la réponse.
  static final Map<String, Future<List<Friendship>>> _mineInFlight = {};

  static Future<List<Friendship>> fetchMine(String meId) {
    if (!isSupabaseReady || meId.isEmpty) return Future.value(const []);
    final pending = _mineInFlight[meId];
    if (pending != null) return pending;
    final f = _fetchMine(meId);
    _mineInFlight[meId] = f;
    f.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_mineInFlight[meId], f)) _mineInFlight.remove(meId);
    });
    return f;
  }

  static Future<List<Friendship>> _fetchMine(String meId) async {
    final rows = await _c
        .from('friendships')
        .select()
        .or('requester.eq.$meId,addressee.eq.$meId');
    return (rows as List)
        .map((r) => Friendship.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList(growable: false);
  }

  /// Sommes-nous amis (demande acceptée, dans un sens ou dans l'autre) ?
  /// `null` : lecture ratée, on ne sait pas.
  static Future<bool?> areFriends(String meId, String peerId) async {
    if (!isSupabaseReady) return null;
    try {
      final rows = await _c
          .from('friendships')
          .select('id')
          .eq('status', 'accepted')
          .or('and(requester.eq.$meId,addressee.eq.$peerId),'
              'and(requester.eq.$peerId,addressee.eq.$meId)')
          .limit(1);
      return (rows as List).isNotEmpty;
    } catch (e) {
      debugPrint('FriendshipApi.areFriends failed: $e');
      return null;
    }
  }

  /// Like [peerId] — the Tinder move. Two outcomes:
  ///   * they had already liked me (a `pending` row the other way) → the two
  ///     likes meet, the row flips to `accepted` and it's a MATCH on the spot;
  ///   * nobody liked me yet → a `pending` row lands and they decide from the
  ///     Demandes page.
  ///
  /// There is no instant one-way follow any more: an accepted row always means
  /// both sides said yes. Idempotent — re-liking someone returns the existing
  /// state instead of duplicating a row.
  ///
  /// [created] is true only when THIS call wrote the pending row: that row is
  /// the one [retractLike] may take back. A like that already existed, or one
  /// that became a match, is not the caller's to withdraw.
  ///
  /// [notifyDelay] holds the "veut te matcher" push of a NEW like back (the
  /// backend sends it only if the like is still pending then). Discover uses it
  /// so that "retour" can take a like back before anyone is notified; a match
  /// push is never held.
  static Future<({Friendship? friendship, bool matched, bool created})> like({
    required String meId,
    required String peerId,
    Duration notifyDelay = Duration.zero,
    String kind = 'like',
  }) async {
    if (!isSupabaseReady) {
      return (friendship: null, matched: false, created: false);
    }
    if (meId.isEmpty || peerId.isEmpty || meId == peerId) {
      return (friendship: null, matched: false, created: false);
    }

    // Guarantee my own `profiles` row exists first — the insert below FK-
    // references it (friendships_requester_fkey), and a boot-time sync
    // skipped on a flaky launch would otherwise crash with 23503.
    await ProfileApi.ensureMyProfileRow();
    if (AccountGuard.isGone(meId)) {
      return (friendship: null, matched: false, created: false);
    }

    // 1. They already liked me → accepting their row IS the match.
    final reverse = await _c
        .from('friendships')
        .select()
        .eq('requester', peerId)
        .eq('addressee', meId)
        .limit(1)
        .maybeSingle();
    if (reverse != null) {
      final theirs = Friendship.fromMap(Map<String, dynamic>.from(reverse));
      if (theirs.status == 'accepted') {
        return (friendship: theirs, matched: true, created: false);
      }
      final matched = await _promoteToMatch(theirs.id);
      unawaited(_notifyMatch(meId, peerId));
      return (friendship: matched ?? theirs, matched: true, created: false);
    }

    // 2. I already liked them → idempotent, still waiting on their answer.
    final sameDir = await _c
        .from('friendships')
        .select()
        .eq('requester', meId)
        .eq('addressee', peerId)
        .limit(1)
        .maybeSingle();
    if (sameDir != null) {
      final mine = Friendship.fromMap(Map<String, dynamic>.from(sameDir));
      // Un like devient une demande d'ami : la ligne le dit, et la personne en
      // est prévenue.
      if (kind == 'friend' &&
          mine.status == 'pending' &&
          !mine.isFriendRequest) {
        try {
          await _c.from('friendships').update({
            'kind': kind,
            // La page Activité classe et filtre par cette date.
            'created_at': DateTime.now().toUtc().toIso8601String(),
          }).eq('id', mine.id);
          unawaited(_notifyNewFollower(meId, peerId,
              friendshipId: mine.id, kind: kind));
        } catch (e) {
          debugPrint('friend request upgrade failed: $e');
        }
      }
      return (
        friendship: mine,
        matched: mine.status == 'accepted',
        created: false,
      );
    }

    Future<Map<String, dynamic>> insertPending() async {
      Future<Map<String, dynamic>> insert(Map<String, dynamic> extra) async {
        final r = await _c
            .from('friendships')
            .insert({
              'requester': meId,
              'addressee': peerId,
              'status': 'pending',
              ...extra,
            })
            .select()
            .single();
        return Map<String, dynamic>.from(r);
      }

      if (kind == 'like') return insert(const {});
      try {
        return await insert({'kind': kind});
      } on PostgrestException catch (e) {
        // Colonne `kind` (migration 0102) absente : la demande part quand même.
        if (e.code != 'PGRST204' && e.code != '42703') rethrow;
        return insert(const {});
      }
    }

    Map<String, dynamic> inserted;
    try {
      inserted = await insertPending();
    } on PostgrestException catch (e) {
      // 23503 sur requester : ma ligne `profiles` manque malgré la garantie
      // ci-dessus (écriture ratée en silence plus tôt). On la recrée de force,
      // une seule fois, puis on rejoue — plutôt que de laisser la personne
      // coincée sur un « Match » qui ne marche jamais.
      if (e.code != '23503') rethrow;
      ProfileApi.forgetEnsuredProfileRow();
      await ProfileApi.ensureMyProfileRow();
      if (AccountGuard.isGone(meId)) {
        return (friendship: null, matched: false, created: false);
      }
      inserted = await insertPending();
    }
    // Fire-and-forget push: peer gets a "X veut te matcher" notif. Best
    // effort — never block the insert on the dispatch call.
    final row = Friendship.fromMap(Map<String, dynamic>.from(inserted));
    unawaited(
      _notifyNewFollower(meId, peerId,
          friendshipId: row.id, delay: notifyDelay, kind: kind),
    );
    return (friendship: row, matched: false, created: true);
  }

  /// Take back a like I just sent — Discover's "retour". Deletes the row only
  /// while it is still mine AND `pending`: if the other side said yes in the
  /// meantime it is a match by now, and a match is never cancelled from here
  /// (that is [unmatchWith], on purpose). Returns `true` when the like was
  /// withdrawn. The "veut te matcher" push already left and can't be recalled,
  /// but the request vanishes from the other side's Demandes (realtime).
  static Future<bool> retractLike({
    required String meId,
    required String friendshipId,
  }) async {
    if (!isSupabaseReady || meId.isEmpty || friendshipId.isEmpty) return false;
    final rows = await _c
        .from('friendships')
        .delete()
        .eq('id', friendshipId)
        .eq('requester', meId)
        .eq('status', 'pending')
        .select();
    return (rows as List).isNotEmpty;
  }

  /// Flip a row to `accepted` (= matched) and return it.
  static Future<Friendship?> _promoteToMatch(String friendshipId) async {
    final row = await _c
        .from('friendships')
        .update({
          'status': 'accepted',
          'responded_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', friendshipId)
        .select()
        .maybeSingle();
    if (row == null) return null;
    // A confirmed friendship may complete the `engaged_user` conditions.
    Attribution.checkEngaged();
    return Friendship.fromMap(Map<String, dynamic>.from(row));
  }

  /// Les deux dates dont la page Likes a besoin pour distinguer « jamais reçu de
  /// demande », « tout traité aujourd'hui » et « rien aujourd'hui » :
  /// la dernière amitié me concernant (reçue ou envoyée, tous statuts) et la
  /// dernière réponse donnée ou reçue.
  ///
  /// [ok] est FAUX quand la lecture a échoué : l'appelant garde alors ce qu'il
  /// affichait. Rendre `null` sur une erreur réseau, comme « jamais rien reçu »,
  /// aurait montré l'écran « bienvenue » à quelqu'un qui a des demandes.
  static Future<
          ({
            bool ok,
            DateTime? lastReceived,
            DateTime? lastIncoming,
            DateTime? lastAnswered
          })>
      fetchIncomingStamps(String meId) async {
    if (!isSupabaseReady || meId.isEmpty) {
      return (ok: false, lastReceived: null, lastIncoming: null, lastAnswered: null);
    }
    try {
      // Toute amitié où JE figure compte (demande reçue OU envoyée par moi) :
      // un compte avec 8 amis qu'il a lui-même ajoutés n'est pas un « nouvel
      // arrivant » (ça lui montrait l'écran « Poster ma photo »).
      final mine = 'requester.eq.$meId,addressee.eq.$meId';
      final received = await _c
          .from('friendships')
          .select('created_at')
          .or(mine)
          .order('created_at', ascending: false)
          .limit(1);
      // Les demandes que d'autres m'ont envoyées, et mes réponses à celles-là
      // seulement (une IA qui accepte MON like n'est pas une réponse de ma part).
      final incoming = await _c
          .from('friendships')
          .select('created_at')
          .eq('addressee', meId)
          .order('created_at', ascending: false)
          .limit(1);
      final answered = await _c
          .from('friendships')
          .select('responded_at')
          .eq('addressee', meId)
          .not('responded_at', 'is', null)
          .order('responded_at', ascending: false)
          .limit(1);
      DateTime? at(Object rows, String col) {
        if ((rows as List).isEmpty) return null;
        return DateTime.tryParse(
          (rows.first as Map)[col]?.toString() ?? '',
        )?.toLocal();
      }

      return (
        ok: true,
        lastReceived: at(received, 'created_at'),
        lastIncoming: at(incoming, 'created_at'),
        lastAnswered: at(answered, 'responded_at'),
      );
    } catch (e) {
      debugPrint('FriendshipApi.fetchIncomingStamps failed: $e');
      return (ok: false, lastReceived: null, lastIncoming: null, lastAnswered: null);
    }
  }

  /// My matches, newest first — the order the Messages page shows the match
  /// bubbles in. Reads my own rows (so the timestamps come along) instead of
  /// the peers RPC, then hydrates the profiles in that order.
  ///
  /// [matchedAt] rides along because the bubble rail keeps a match for a fixed
  /// window after it happened, not until the first message.
  static Future<List<({RemoteProfile profile, DateTime? matchedAt})>>
      fetchMatchesNewestFirst(String meId) async {
    if (!isSupabaseReady || meId.isEmpty) return const [];
    try {
      final mine = await fetchMine(meId);
      final accepted = mine.where((f) => f.status == 'accepted').toList()
        ..sort((a, b) {
          final ta = a.matchedAt;
          final tb = b.matchedAt;
          if (ta == null && tb == null) return 0;
          if (ta == null) return 1;
          if (tb == null) return -1;
          return tb.compareTo(ta);
        });
      final ids = <String>[];
      final timeById = <String, DateTime?>{};
      for (final f in accepted) {
        final peer = f.peerOf(meId);
        if (peer.isNotEmpty && peer != meId && !ids.contains(peer)) {
          ids.add(peer);
          timeById[peer] = f.matchedAt;
        }
      }
      if (ids.isEmpty) return const [];
      final profiles = await ProfileApi.fetchByIds(ids);
      final byId = {for (final p in profiles) p.id: p};
      return [
        for (final id in ids)
          if (byId[id] != null)
            (profile: byId[id]!, matchedAt: timeById[id]),
      ];
    } catch (e) {
      debugPrint('FriendshipApi.fetchMatchesNewestFirst failed: $e');
      return const [];
    }
  }

  /// Everyone I'm matched with — an `accepted` row in either direction, since
  /// a match is symmetric (who liked first no longer means anything).
  static Future<List<RemoteProfile>> fetchMatches(String meId) async {
    if (!isSupabaseReady || meId.isEmpty) return const [];
    final lists = await Future.wait([
      fetchAcceptedPeers(meId: meId, direction: FriendDirection.followers),
      fetchAcceptedPeers(meId: meId, direction: FriendDirection.following),
    ]);
    final byId = <String, RemoteProfile>{};
    for (final list in lists) {
      for (final p in list) {
        byId[p.id] = p;
      }
    }
    return byId.values.toList(growable: false);
  }

  /// The ids of everyone I'm matched with, or NULL when the read failed.
  ///
  /// This is what the match celebrations are decided from, and it must never
  /// lie: [fetchMatches] swallows errors and hands back `[]` — or HALF the list
  /// when only one of its two reads fails, or when a profile lookup misses —
  /// which looks exactly like "you have fewer matches". The caller then forgets
  /// the missing people, and at the next poll they come back as brand-new
  /// matches: a burst of "added" animations for people you already talked to.
  /// Here any failure (either direction, any malformed answer) is reported as
  /// null, and no profile hydration is involved, so a non-null set is complete.
  static Future<Set<String>?> fetchMatchIds(String meId) async {
    if (!isSupabaseReady || meId.isEmpty) return null;
    try {
      final lists = await Future.wait([
        for (final d in FriendDirection.values)
          _c.rpc(
            'friendship_accepted_peers',
            params: {
              'p_user_id': meId,
              'p_direction':
                  d == FriendDirection.followers ? 'followers' : 'following',
            },
          ),
      ]);
      final ids = <String>{};
      for (final result in lists) {
        if (result is! List) return null;
        for (final r in result) {
          final id =
              Map<String, dynamic>.from(r as Map)['peer_id']?.toString() ?? '';
          if (id.isNotEmpty && id != meId) ids.add(id);
        }
      }
      return ids;
    } catch (e) {
      debugPrint('FriendshipApi.fetchMatchIds failed: $e');
      return null;
    }
  }

  static Future<void> _notifyNewFollower(
    String meId,
    String peerId, {
    String? friendshipId,
    Duration delay = Duration.zero,
    String kind = 'like',
  }) async {
    if (!isSupabaseReady) return;
    try {
      final myProfile = await ProfileApi.fetchById(meId);
      final myName = myProfile?.displayName.trim() ?? '';
      final peer = await ProfileApi.fetchById(peerId);
      final lang = peer?.language ?? '';
      await PushDispatcher.notify(
        recipientUid: peerId,
        title: myName.isEmpty
            ? AppStrings.tIn(
                lang,
                kind == 'friend'
                    ? 'push_friend_request_title'
                    : 'push_like_title')
            : myName,
        // Les mêmes mots que sur la page Activité.
        body: AppStrings.tIn(lang,
            kind == 'friend' ? 'push_friend_request_body' : 'push_like_body'),
        type: 'friend_request',
        data: {'requesterId': meId, 'kind': kind},
        imageUrl: myProfile?.bestAvatarUrl,
        delaySeconds: delay.inSeconds,
        pendingFriendshipId: friendshipId,
      );
    } catch (e) {
      debugPrint('friendship notify failed: $e');
    }
  }

  /// "C'est un match" push to [peerId] once both sides have liked each other.
  static Future<void> _notifyMatch(String meId, String peerId) async {
    if (!isSupabaseReady) return;
    try {
      final myProfile = await ProfileApi.fetchById(meId);
      final myName = myProfile?.displayName.trim() ?? '';
      final peer = await ProfileApi.fetchById(peerId);
      final lang = peer?.language ?? '';
      await PushDispatcher.notify(
        recipientUid: peerId,
        title: AppStrings.tIn(lang, 'push_match_title'),
        body: myName.isEmpty
            ? AppStrings.tIn(lang, 'push_match_body_anon')
            : AppStrings.tIn(lang, 'push_match_body', args: {'name': myName}),
        type: 'match',
        data: {'peerId': meId},
        imageUrl: myProfile?.bestAvatarUrl,
      );
    } catch (e) {
      debugPrint('match notify failed: $e');
    }
  }

  /// Accept an incoming like → the two sides are matched. The requester gets
  /// a "c'est un match" push (best effort — never blocks the write).
  static Future<void> accept(String friendshipId) async {
    if (!isSupabaseReady) return;
    final row = await _promoteToMatch(friendshipId);
    if (row == null) return;
    unawaited(_notifyMatch(row.addressee, row.requester));
  }

  static Future<void> reject(String friendshipId) async {
    if (!isSupabaseReady) return;
    await _c.from('friendships').update({
      'status': 'rejected',
      'responded_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', friendshipId);
  }

  static Future<void> remove(String friendshipId) async {
    if (!isSupabaseReady) return;
    await _c.from('friendships').delete().eq('id', friendshipId);
  }

  /// Drop the accepted match between [meId] and [peerId] (hard delete so
  /// either side can like again later — this is not a block).
  /// Returns `true` when at least one accepted row was removed.
  static Future<bool> unmatchWith({
    required String meId,
    required String peerId,
  }) async {
    if (!isSupabaseReady || meId.isEmpty || peerId.isEmpty || meId == peerId) {
      return false;
    }
    final mine = await fetchMine(meId);
    var removed = false;
    for (final f in mine) {
      final involves =
          (f.requester == meId && f.addressee == peerId) ||
          (f.requester == peerId && f.addressee == meId);
      if (!involves || f.status != 'accepted') continue;
      await remove(f.id);
      removed = true;
    }
    return removed;
  }

  /// Viewer-mode helper for the profile screen: where do [meId] and [peerId]
  /// stand?
  ///   * `matched`     → an accepted row either way: both said yes.
  ///   * `iLiked`      → my like is still pending their answer.
  ///   * `peerLikedMe` → their like is waiting for MY answer (one tap = match).
  static Future<({bool matched, bool iLiked, bool peerLikedMe})> matchStateWith({
    required String meId,
    required String peerId,
  }) async {
    if (!isSupabaseReady || meId.isEmpty || peerId.isEmpty || meId == peerId) {
      return (matched: false, iLiked: false, peerLikedMe: false);
    }
    try {
      final mine = await fetchMine(meId);
      var matched = false;
      var iLiked = false;
      var peerLikedMe = false;
      for (final f in mine) {
        final iSentToPeer = f.requester == meId && f.addressee == peerId;
        final peerSentToMe = f.requester == peerId && f.addressee == meId;
        if (!iSentToPeer && !peerSentToMe) continue;
        if (f.status == 'accepted') {
          matched = true;
        } else if (f.status == 'pending') {
          // Un simple like ne grise pas le bouton ami.
          if (iSentToPeer && f.isFriendRequest) iLiked = true;
          if (peerSentToMe) peerLikedMe = true;
        }
      }
      return (matched: matched, iLiked: iLiked, peerLikedMe: peerLikedMe);
    } catch (e) {
      debugPrint('FriendshipApi.matchStateWith failed: $e');
      return (matched: false, iLiked: false, peerLikedMe: false);
    }
  }

  /// The pending row where [peerId] liked ME — the one to accept to match back.
  static Future<Friendship?> incomingPendingFrom({
    required String meId,
    required String peerId,
  }) async {
    if (!isSupabaseReady || meId.isEmpty || peerId.isEmpty) return null;
    final row = await _c
        .from('friendships')
        .select()
        .eq('requester', peerId)
        .eq('addressee', meId)
        .eq('status', 'pending')
        .limit(1)
        .maybeSingle();
    if (row == null) return null;
    return Friendship.fromMap(Map<String, dynamic>.from(row));
  }

  /// Derive how I (`meId`) currently stand with [peerId] given a list of my
  /// friendships. Useful for tagging each search result with a status pill.
  static (FriendshipStatus, Friendship?) statusWith(
    String meId,
    String peerId,
    List<Friendship> mine,
  ) {
    for (final f in mine) {
      final involvesPeer =
          (f.requester == meId && f.addressee == peerId) ||
              (f.requester == peerId && f.addressee == meId);
      if (!involvesPeer) continue;
      switch (f.status) {
        case 'accepted':
          return (FriendshipStatus.accepted, f);
        case 'rejected':
          return (FriendshipStatus.rejected, f);
        case 'pending':
          if (f.requester == meId) {
            return (FriendshipStatus.pendingOutgoing, f);
          }
          return (FriendshipStatus.pendingIncoming, f);
      }
    }
    return (FriendshipStatus.none, null);
  }
}
