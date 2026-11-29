import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';

/// Tiny client for the backend's notification routes. Used by every
/// event site that should wake up another party: incoming call, new
/// chat message, new friend request, new like, "someone is live".
///
/// Always fire-and-forget — the underlying user action (insert the
/// message / friendship / etc.) must never depend on the notification
/// going through. Failures are logged and swallowed.
abstract final class PushDispatcher {
  /// Build a backend API URI for [path]. On web with no explicit
  /// TOKEN_API_BASE we hit our own origin (the Docker-deployed backend
  /// sits in front of the Flutter web bundle on the same host);
  /// otherwise fall back to the configured base. Mirrors the resolver
  /// in `token_api.dart`.
  /// Public : les autres appels au backend (transcription des vocaux) passent
  /// par le même résolveur d'adresse.
  static Uri apiUri(String path) => _apiUri(path);

  static Uri _apiUri(String path) {
    const fromEnv = String.fromEnvironment('TOKEN_API_BASE');
    if (fromEnv.isNotEmpty) {
      final b = fromEnv.replaceAll(RegExp(r'/$'), '');
      return Uri.parse('$b$path');
    }
    if (kIsWeb) {
      final o = Uri.base.removeFragment();
      return Uri(
        scheme: o.scheme,
        host: o.host,
        port: o.hasPort ? o.port : null,
        path: path,
      );
    }
    final b = resolvedTokenApiBase().replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$b$path');
  }

  /// Headers for a notify call, carrying the signed-in user's JWT when there
  /// is one.
  ///
  /// `POST /api/notify` delivers a push that shows up under the Swayco name
  /// and icon, so the backend has to know who asked for it — otherwise anyone
  /// can address any account (see docs/SECURITY.md). Guests and a not-yet
  /// restored session still send no token; the backend decides whether to
  /// accept that (`NOTIFY_REQUIRE_AUTH`), so an already-installed app keeps
  /// notifying until the flag is turned on.
  static Map<String, String> _authHeaders() {
    final headers = <String, String>{'Content-Type': 'application/json'};
    try {
      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    } catch (_) {
      // Supabase not initialised yet — send the call unauthenticated.
    }
    return headers;
  }

  /// With [delaySeconds] AND [pendingFriendshipId] the backend holds the push
  /// and sends it only if that friendship (a like) is still pending by then —
  /// so a like taken back in the meantime never notifies. The wait is on the
  /// server, not here: the app may well be suspended before it elapses.
  static Future<void> notify({
    required String recipientUid,
    required String title,
    String? body,
    String? type,
    Map<String, dynamic>? data,
    String? imageUrl,
    int delaySeconds = 0,
    String? pendingFriendshipId,
  }) async {
    if (recipientUid.isEmpty || title.isEmpty) return;
    final pic = (imageUrl ?? '').trim();
    try {
      await http
          .post(
            _apiUri('/api/notify'),
            headers: _authHeaders(),
            body: jsonEncode({
              'recipientUid': recipientUid,
              'title': title,
              'body': ?body,
              'type': ?type,
              'data': ?data,
              if (pic.isNotEmpty) 'image': pic,
              if (delaySeconds > 0 && (pendingFriendshipId ?? '').isNotEmpty) ...{
                'delaySeconds': delaySeconds,
                'pendingFriendshipId': pendingFriendshipId,
              },
            }),
          )
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('PushDispatcher.notify failed: $e');
    }
  }

}
