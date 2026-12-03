import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'friendship_api.dart' show kActivityWindow;
import 'nav_tab.dart';
import 'supabase_service.dart';

/// Tracks the pending friend requests / likes addressed TO the local user that
/// they have NOT SEEN yet, so the Activité tab can show a badge. A "request" is
/// a row in `friendships` where `addressee = meId` and `status = 'pending'`.
///
/// "Seen" = arrived before the last time the Activité tab was opened
/// ([markSeen]). Before 2026-12-03 the badge counted every pending row, so a
/// like left unanswered (Rose, 4 days old) kept the dot lit forever even with
/// everything already looked at.
abstract final class FriendRequestUnread {
  static final ValueNotifier<int> count = ValueNotifier<int>(0);

  static StreamSubscription<List<Map<String, dynamic>>>? _sub;
  static String _meId = '';
  static List<Map<String, dynamic>> _rows = const [];

  /// Never stored yet = everything counts (a new account sees its first likes).
  static DateTime _seenAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  static String _seenKey(String meId) => 'activity_requests_seen_iso_$meId';

  /// Start watching `friendships` for [meId]. Safe to call repeatedly;
  /// re-subscribes if the id changed.
  static Future<void> start(String meId) async {
    if (meId.isEmpty || !isSupabaseReady) return;
    if (meId == _meId && _sub != null) return;
    _meId = meId;

    try {
      final prefs = await SharedPreferences.getInstance();
      final iso = prefs.getString(_seenKey(meId));
      _seenAt = (iso == null ? null : DateTime.tryParse(iso)?.toUtc()) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    } catch (_) {}

    // Whatever opens the tab (nav bar, notification, code): it is seen.
    NavTab.index.removeListener(_onTab);
    NavTab.index.addListener(_onTab);

    await _sub?.cancel();
    _sub = Supabase.instance.client
        .from('friendships')
        .stream(primaryKey: ['id'])
        .eq('addressee', meId)
        .listen(
          _onRows,
          onError: (e) =>
              debugPrint('FriendRequestUnread stream error: $e'),
        );
  }

  static void _onTab() {
    if (NavTab.index.value == NavTab.demandes) unawaited(markSeen());
  }

  static void _onRows(List<Map<String, dynamic>> rows) {
    _rows = rows;
    // Arrived while the Activité page is on screen: seen as it lands.
    if (NavTab.index.value == NavTab.demandes) {
      unawaited(markSeen());
      return;
    }
    recount();
  }

  /// Re-count from the last snapshot of rows.
  static void recount() {
    var n = 0;
    // La pastille ne compte que ce que la page Activité montre, et pas encore vu.
    final since = DateTime.now().toUtc().subtract(kActivityWindow);
    for (final r in _rows) {
      if ((r['status']?.toString() ?? '') != 'pending') continue;
      final at = DateTime.tryParse(r['created_at']?.toString() ?? '')?.toUtc();
      if (at != null && (at.isBefore(since) || !at.isAfter(_seenAt))) continue;
      n++;
    }
    if (n != count.value) count.value = n;
  }

  /// The Activité tab was opened: everything received so far is seen.
  static Future<void> markSeen() async {
    _seenAt = DateTime.now().toUtc();
    recount();
    if (_meId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_seenKey(_meId), _seenAt.toIso8601String());
    } catch (_) {}
  }

  /// Tear-down on logout / device-id swap.
  static Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    NavTab.index.removeListener(_onTab);
    _meId = '';
    _rows = const [];
    count.value = 0;
  }
}
