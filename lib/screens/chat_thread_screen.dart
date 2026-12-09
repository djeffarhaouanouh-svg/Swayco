import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../widgets/tap_pad.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/analytics.dart';
import '../services/app_strings.dart';
import '../services/notif_enable_flow.dart';
import '../services/activity_signal.dart';
import '../services/auth_service.dart';
import '../services/perf_trace.dart';
import '../services/profile_cache.dart';
import '../services/thread_cache.dart';
import '../services/swayco_sounds.dart';
import '../services/block_api.dart';
import '../services/cached_image.dart';
import '../services/call_launcher.dart';
import '../services/chat_api.dart';
import '../services/chat_reads.dart';
import '../services/chat_unread.dart';
import '../services/friendship_api.dart';
import '../services/special_request.dart';
import '../widgets/new_contact_gate.dart';
import '../services/message_reactions.dart';
import '../widgets/thread_lock_veil.dart';
import '../widgets/message_unlock.dart';
import '../services/message_lock.dart';
import '../services/device_id.dart';
import '../services/languages.dart';
import '../services/open_thread.dart';
import '../services/peer_local_time.dart';
import '../services/profile_api.dart';
import '../services/presence_service.dart';
import '../services/screen_time.dart';
import '../services/supabase_service.dart';
import '../services/translation_api.dart';
import '../services/translation_cache.dart';
import '../services/typing_signal.dart';
import '../services/user_prefs.dart';
import '../services/voice_heard.dart';
import '../services/voice_recorder.dart';
import '../services/voice_wave.dart';
import '../services/web_poll.dart';
import '../theme/swayco_theme.dart';
import '../swayco/realtime_translation_port.dart';
import '../widgets/chat_reply_widgets.dart';
import '../widgets/chat_video.dart';
import '../widgets/chat_quiz.dart';
import '../widgets/group_avatar.dart';
import '../services/quiz_api.dart';
import '../services/group_api.dart';
import '../services/locations.dart' show countryFlagFor;
import 'group_screens.dart' show GroupInfoScreen, showAddMembersSheet;
import '../widgets/gif_picker_sheet.dart';
import '../widgets/glass_panel.dart';
import '../widgets/liquid_glass_button.dart';
import '../widgets/popup_kit.dart';
import '../widgets/pressable.dart';
import '../widgets/profile_avatar.dart';
import '../widgets/swayco_seal.dart';
import '../widgets/voice_note_player.dart';
import '../widgets/report_dialog.dart';
import '../widgets/swayco_animations.dart';
import '../widgets/swayco_dialog.dart';
import 'profile_screen.dart';
import '../services/friendly_error.dart';

/// One-to-one chat thread for [conversationId]. Title is the human-friendly
/// name shown in the header. The header phone icon dials the peer directly
/// via CallLauncher.
/// Fond de la conversation 1b (handoff) — un cran au-dessus du noir pur.
/// Suit le thème : #0A0F1C en sombre, blanc en clair.
Color get _kThreadBg => SC.bg;

/// Opacité du fond DERRIÈRE le header et le composer. Constante sur toute
/// leur hauteur : un dégradé qui baissait déjà derrière le prénom laissait
/// une bulle cyan transparaître en vert sale sous le texte.
const double _kChromeSolid = 0.92;

/// Hauteur du fondu qui prolonge le header (vers le bas) et le composer
/// (vers le haut) : c'est LÀ que les messages transparaissent.
const double _kChromeFade = 40;

/// Hauteur du fondu derrière la barre d'écriture (maquette 1b / 1c).
const double _kFooterFade = 190;

/// Le fond du header / du footer : [solid] px à [_kChromeSolid] (là où il y a
/// du contenu), puis [_kChromeFade] px de fondu jusqu'à transparent, en
/// courbe douce — un fondu linéaire court faisait une marche visible.
LinearGradient _chromeGradient({required double solid, required bool top}) {
  final f = solid / (solid + _kChromeFade);
  final tail = 1 - f;
  final c = _kThreadBg;
  return LinearGradient(
    begin: top ? Alignment.topCenter : Alignment.bottomCenter,
    end: top ? Alignment.bottomCenter : Alignment.topCenter,
    stops: [0, f, f + tail * 0.25, f + tail * 0.5, f + tail * 0.75, 1],
    colors: [
      c.withValues(alpha: _kChromeSolid),
      c.withValues(alpha: _kChromeSolid),
      c.withValues(alpha: _kChromeSolid * 0.78),
      c.withValues(alpha: _kChromeSolid * 0.45),
      c.withValues(alpha: _kChromeSolid * 0.15),
      c.withValues(alpha: 0),
    ],
  );
}


/// « traduit · voir l'original » (1b : text-muted).
const Color _kMetaMuted = Color(0xFF77777D);

/// Route for a conversation: slides in from the LEFT (toward the right) and,
/// on close, goes back out to the left — the way the closing swipe goes.
Route<void> chatThreadRoute({required WidgetBuilder builder}) {
  return _ChatThreadRoute(
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, animation, _, child) => AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        // Pendant (et juste apres) un geste du doigt la page suit le doigt
        // 1:1 : courbe lineaire. Hors geste, l'entree garde son easing.
        if (_threadLinear &&
            !_threadDragging &&
            (animation.isCompleted || animation.isDismissed)) {
          _threadLinear = false;
        }
        final v = _threadLinear
            ? animation.value
            : Curves.easeOutCubic.transform(animation.value);
        return FractionalTranslation(
          translation: Offset(v - 1, 0),
          child: child,
        );
      },
    ),
  );
}

/// PageRouteBuilder qui expose son controleur : la fermeture au doigt le pilote.
/// Les fils de discussion ouverts en ce moment, du plus ancien au plus récent.
List<Route<void>> openChatThreadRoutes() =>
    List.unmodifiable(_ChatThreadRoute._open);

class _ChatThreadRoute extends PageRouteBuilder<void> {
  _ChatThreadRoute({
    required super.pageBuilder,
    required super.transitionsBuilder,
    super.transitionDuration,
    super.reverseTransitionDuration,
  });

  static final List<_ChatThreadRoute> _open = [];

  AnimationController? get dragController => controller;

  @override
  void install() {
    super.install();
    _open.add(this);
  }

  @override
  void dispose() {
    _open.remove(this);
    super.dispose();
  }
}

/// Vrai tant que la fermeture suit le doigt (ou finit de se poser).
bool _threadLinear = false;
bool _threadDragging = false;

class ChatThreadScreen extends StatefulWidget {
  const ChatThreadScreen({
    super.key,
    required this.conversationId,
    required this.title,
    required this.peerDeviceId,
    this.translation = const NoOpRealtimeTranslation(),
    this.group,
    this.peer,
  });

  /// Le profil du pair, quand l'écran qui ouvre le fil l'a déjà (la liste des
  /// conversations) : l'en-tête se peint avec, dès la première image, puis le
  /// fil le relit comme avant. Null : on prend ce que [ProfileCache] connaît.
  final RemoteProfile? peer;

  /// Non nul = la conversation d'un GROUPE : la même page qu'un chat (GIF,
  /// photos, vocaux, réponses, réactions, traduction), sans appel, sans ville
  /// ni quiz, avec le nom de l'auteur au-dessus de chaque bulle reçue.
  final ChatGroup? group;

  final String conversationId;
  final String title;

  /// The other party's device id — sent with every message as `recipient`
  /// so the deployed messages schema (DM-style, NOT-NULL recipient column)
  /// accepts inserts. Also used as the peer for the call shortcut.
  final String peerDeviceId;

  final RealtimeTranslationPort translation;

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

/// Ce que la personne veut joindre à son message (la feuille « photo / vidéo »).
enum _MediaChoice { photoCamera, photoGallery, videoCamera, gif }

class _ChatThreadScreenState extends State<ChatThreadScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _inputCtrl = TextEditingController();

  /// Chaque incrément donne la main au champ d'écriture.
  final _focusComposer = ValueNotifier<int>(0);
  final _scrollCtrl = ScrollController();

  /// Plays a one-shot white shimmer sweep across the whole chat whenever the
  /// translate toggle is flipped from off → on. Idle the rest of the time so
  /// the overlay paints nothing.
  late final AnimationController _activationWave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
  );

  StreamSubscription<List<ChatMessage>>? _sub;
  StreamSubscription<QuizState?>? _quizSub;

  /// Le quiz de la conversation (null = jamais lancé ici).
  QuizState? _quiz;
  bool _quizBusy = false;
  StreamSubscription<List<MessageReaction>>? _reactionSub;
  Timer? _pollTimer;
  Timer? _catchUpTimer;
  Timer? _nativePollTimer;

  /// Reactions in this thread, keyed by message id. Rebuilt from the
  /// realtime stream (and the web poll) so both sides see a 👍 land live.
  Map<String, List<MessageReaction>> _reactionsByMessage = const {};

  /// La présence du pair n'a pas de canal Realtime : sans ce battement, la
  /// pastille verte de l'en-tête reste celle de l'ouverture du fil.
  Timer? _presenceTimer;

  /// Ticks every minute so the peer's local-time bubble stays current
  /// without the user reopening the thread.
  Timer? _clockTimer;
  List<ChatMessage> _messages = const [];

  /// Réponse de [MessageLock.isLocked] ; null tant qu'on ne sait pas.
  bool? _lockAnswer;

  /// On ne m'a que des messages reçus (un fil à moi n'est jamais sous cadenas).
  bool get _receivedOnly =>
      !_isGroup &&
      _messages.isNotEmpty &&
      _messages.every((m) => m.senderId != _myId);

  /// Le voile est posé : tant qu'on ne sait pas (flou seul), ou sous cadenas.
  /// Pro, femmes et conversations déjà ouvertes : jamais.
  bool get _threadLocked =>
      _receivedOnly &&
      _lockAnswer != false &&
      !MessageLock.knownOpen(_myId, widget.peerDeviceId);

  /// Je peux dire « lu » : rien n'est caché.
  bool get _mayMarkRead =>
      _isGroup ||
      _lockAnswer == false ||
      MessageLock.knownOpen(_myId, widget.peerDeviceId) ||
      _messages.any((m) => m.senderId == _myId);

  /// Le point de lecture, le mien et celui que le pair voit.
  void _markSeen() {
    if (!_mayMarkRead) return;
    unawaited(ChatUnread.markConversationSeen(widget.conversationId));
    _publishRead();
  }

  Future<void> _checkLock() async {
    if (_isGroup) return;
    final locked = await MessageLock.isLocked(_myId, widget.peerDeviceId);
    if (!mounted) return;
    setState(() => _lockAnswer = locked);
    if (!locked) _markSeen();
  }

  void _unlockThread() => unawaited(showMessageUnlockSheet(
        context,
        myId: _myId,
        peerId: widget.peerDeviceId,
        senders: [_peer],
        onUnlocked: () {
          if (!mounted) return;
          setState(() => _lockAnswer = false);
          _markSeen();
        },
      ));

  /// First snapshot received: only then does an empty list mean "you've never
  /// written to each other" (the empty-thread screen), not "still loading".
  bool _messagesLoaded = false;

  /// Une lecture RÉSEAU des messages est arrivée. Avant elle, ce qui est à
  /// l'écran peut venir du cache ([ThreadCache]) : on affiche, mais on ne
  /// vibre pas et on n'anime pas ce qui « arrive » — ce n'est pas nouveau,
  /// c'est seulement ce qu'on n'avait pas encore relu.
  bool _serverSynced = false;

  /// La liste à l'écran est la fenêtre ENTIÈRE du fil (le flux temps réel, ou
  /// une lecture complète), pas seulement sa fin. Ce qui se décide sur « ai-je
  /// déjà écrit ici ? » attend ce moment.
  bool _windowComplete = false;

  /// Blocage, amitié, demandes traitées : connus. Avant, la demande
  /// « Accepter / Refuser » ne se montre pas (elle clignoterait le temps de
  /// savoir qu'on est déjà amis).
  bool _stateReady = false;

  /// Ma langue de lecture est confirmée et les traductions déjà obtenues sont
  /// relues : seulement alors on en demande de nouvelles au moteur.
  bool _identityReady = false;

  /// Mes messages texte partis mais pas encore confirmés par le serveur : leur
  /// bulle est posée dès l'envoi (atténuée), au lieu d'attendre l'aller-retour.
  /// [_applyRows] les retire quand le vrai message arrive ; [_send] quand
  /// l'envoi échoue. Jamais mélangés à [_messages], qui reste ce que le
  /// serveur a dit.
  final List<ChatMessage> _outbox = [];

  /// Pour chaque bulle de [_outbox], les ids que le fil connaissait à l'envoi :
  /// le message qui la confirme n'en fait pas partie.
  final Map<String, Set<String>> _outboxKnown = {};

  /// Les messages du serveur qui ont déjà confirmé une bulle.
  final Set<String> _outboxClaimed = {};
  int _outboxSeq = 0;

  /// Retire de [_outbox] les bulles que [rows] confirme. Vrai si une au moins
  /// est partie. Le vrai message prend la place de la bulle sans rejouer son
  /// entrée : c'est le même, il était déjà là.
  bool _reconcileOutbox(List<ChatMessage> rows) {
    if (_outbox.isEmpty) return false;
    var removed = false;
    for (final p in List<ChatMessage>.of(_outbox)) {
      final sent = findSentMessage(
        rows,
        pending: p,
        knownIds: _outboxKnown[p.id] ?? const {},
        claimed: _outboxClaimed,
      );
      if (sent == null) continue;
      _outboxClaimed.add(sent.id);
      _entrance.absorb([sent.id]);
      _outbox.remove(p);
      _outboxKnown.remove(p.id);
      removed = true;
    }
    return removed;
  }

  /// D'où vient ce qui a été peint en premier : `memory`, `disk` ou `network`.
  String _firstPaintSource = '';
  final PerfTrace _perf = PerfTrace('thread_open');
  final EntranceTracker _entrance = EntranceTracker();

  /// Typing indicator: I announce when my composer is open; the peer's
  /// "writing…" bubble shows while [_peerTyping].
  TypingSignal? _typing;
  bool _peerTyping = false;

  /// Relie la bulle « écrit… » au haut de la barre d'écriture.
  final LayerLink _composerLink = LayerLink();
  String _myId = '';
  String _myName = '';
  String _myLang = '';
  String _myGender = '';

  RemoteProfile? _peer;

  // ── Mode groupe ──────────────────────────────────────────────────────────
  bool get _isGroup =>
      widget.group != null || widget.conversationId.startsWith(kGroupConvPrefix);

  /// L'id du groupe (`grp-<uuid>` → `<uuid>`).
  String get _groupId =>
      widget.group?.id ?? widget.conversationId.substring(kGroupConvPrefix.length);

  /// Le groupe connu à cet instant (relu, sinon celui reçu à l'ouverture).
  ChatGroup? get _g => _group ?? widget.group;
  ChatGroup? _group;

  /// Les profils des membres (nom, drapeau, langue de chaque auteur).
  Map<String, RemoteProfile> _members = const {};
  Timer? _groupTimer;
  bool _leftGroup = false;

  /// Prénom d'un membre (« Aiko »), ou celui écrit sur le message.
  String _memberFirst(String id, {String fallback = ''}) {
    final n = (_members[id]?.displayName ?? fallback).trim();
    return n.isEmpty ? '' : n.split(RegExp(r'\s+')).first;
  }

  /// Relit le groupe et ses membres. Si je n'en fais plus partie (retiré), la
  /// page se referme.
  Future<void> _refreshGroup() async {
    if (!_isGroup || _myId.isEmpty || !isSupabaseReady) return;
    final gid = _groupId;
    final all = await GroupApi.fetchMine(_myId);
    if (!mounted || _leftGroup) return;
    ChatGroup? g;
    for (final x in all) {
      if (x.id == gid) g = x;
    }
    // Une liste vide peut être une panne : on ne ferme que si la lecture a
    // répondu SANS ce groupe alors qu'elle en rend d'autres.
    if (g == null) {
      if (all.isNotEmpty) {
        _leftGroup = true;
        Navigator.of(context).maybePop();
      }
      return;
    }
    final ps = await ProfileApi.fetchByIds([for (final m in g.members) m.userId]);
    if (!mounted) return;
    setState(() {
      _group = g;
      _members = {for (final p in ps) p.id: p};
    });
  }

  /// Notifie les autres membres (au mieux), chacun dans sa langue.
  void _notifyGroup(String preview) {
    final g = _group ?? widget.group;
    if (g == null) return;
    unawaited(GroupApi.notifyMembers(
      group: g,
      meId: _myId,
      senderName: _myName,
      preview: preview,
    ));
  }

  /// « Tu as créé le groupe » / « Aiko a créé le groupe ».
  String _groupCreatedLine() {
    final g = _group ?? widget.group;
    if (g == null) return '';
    if (g.createdBy == _myId) return AppStrings.t('group_created_me');
    final name = _memberFirst(g.createdBy);
    return AppStrings.t(
      'group_created_by',
      args: {'name': name.isEmpty ? AppStrings.t('incoming_someone') : name},
    );
  }

  /// « 5 membres · 🇧🇷 🇪🇸 🇯🇵 » sous le nom du groupe (drapeaux des pays
  /// présents).
  String _groupSubtitle() {
    final g = _group ?? widget.group;
    if (g == null) return '';
    final flags = <String>[];
    for (final m in g.members) {
      final f = countryFlagFor(_members[m.userId]?.country ?? '');
      if (f != null && !flags.contains(f)) flags.add(f);
      if (flags.length >= 5) break;
    }
    final count =
        AppStrings.t('group_members_count', args: {'n': '${g.members.length}'});
    return flags.isEmpty ? count : '$count · ${flags.join(' ')}';
  }

  /// Le bouton « ajouter une personne » de l'en-tête : le sélecteur d'amis qui
  /// ne sont pas encore dans le groupe.
  Future<void> _addGroupMembers() async {
    final g = _group ?? widget.group;
    if (g == null || _myId.isEmpty) return;
    List<RemoteProfile> friends;
    try {
      final rows = await FriendshipApi.fetchMatchesNewestFirst(_myId);
      friends = [for (final r in rows) r.profile];
    } catch (_) {
      friends = const [];
    }
    final already = {for (final m in g.members) m.userId};
    final candidates = [
      for (final p in friends)
        if (!already.contains(p.id)) p,
    ];
    if (!mounted) return;
    final ids = await showAddMembersSheet(context, candidates: candidates);
    if (ids == null || ids.isEmpty) return;
    try {
      await GroupApi.addMembers(g.id, ids);
      unawaited(GroupApi.notifyAdded(
        groupId: g.id,
        groupName: g.name,
        addedIds: ids,
      ));
      await _refreshGroup();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }

  /// La couleur du prénom d'un auteur (maquette : cyan, jaune, orange…),
  /// stable pour une même personne.
  Color _authorColor(String userId) {
    const palette = [
      Color(0xFF18DDEA),
      Color(0xFFF4FF1F),
      Color(0xFFFF9F43),
      Color(0xFFFF7EB6),
      Color(0xFF7CFFB2),
    ];
    final g = _group ?? widget.group;
    final idx = g == null
        ? userId.hashCode
        : g.members.indexWhere((m) => m.userId == userId);
    final i = (idx < 0 ? userId.hashCode : idx).abs();
    if (i < palette.length) return palette[i];
    // Au-delà des 5 couleurs de la maquette : une teinte nouvelle par membre
    // (angle d'or, 137,5°), claire et vive pour rester lisible sur le fond
    // sombre. Chaque membre garde sa couleur, jusqu'à de grands groupes.
    final hue = ((i - palette.length) * 137.508 + 20) % 360;
    return HSLColor.fromAHSL(1, hue, 0.85, 0.68).toColor();
  }

  /// Ouvre les infos du groupe (nom, membres, photo, ajouter, quitter).
  Future<void> _openGroupInfo() async {
    final g = _group ?? widget.group;
    if (g == null) return;
    final left = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => GroupInfoScreen(
          group: g,
          profiles: _members,
          myId: _myId,
        ),
      ),
    );
    if (!mounted) return;
    if (left == true) {
      _leftGroup = true;
      Navigator.of(context).pop();
      return;
    }
    await _refreshGroup();
  }

  bool _sending = false;

  /// Photo choisie, pas encore envoyée : elle s'affiche dans le champ (avec une
  /// croix pour l'enlever) et part avec la flèche d'envoi.
  Uint8List? _pendingPhoto;
  bool _pendingPhotoPng = false;
  String? _error;

  // ── Répondre à un message ────────────────────────────────────────────────
  /// Le message auquel je réponds (bandeau au-dessus du champ), ou null.
  ChatMessage? _replyTo;

  /// Une clé par bulle, pour remonter à l'original quand on touche une citation.
  final Map<String, GlobalKey> _msgKeys = {};

  /// Messages cités hors de la fenêtre chargée (null = supprimé depuis).
  final Map<String, ChatMessage?> _quoteCache = {};
  final Set<String> _quoteLoading = {};

  /// Bulle surlignée 900 ms après un saut vers l'original.
  String? _flashId;
  Timer? _flashTimer;

  String _typeOf(ChatMessage m) =>
      m.isVoice ? 'voice' : (m.isImage ? 'image' : 'text');

  String get _peerFirstName =>
      (_peer?.displayName.isNotEmpty == true ? _peer!.displayName : widget.title)
          .trim()
          .split(RegExp(r'\s+'))
          .first;

  /// Prénom + drapeau de la langue du pair (« AIKO 🇯🇵 »), ou « MOI » pour
  /// mes propres messages.
  String _quoteAuthor(ChatMessage q) {
    if (q.senderId == _myId) return AppStrings.t('chat_reply_me').toUpperCase();
    if (_isGroup) {
      return _memberFirst(q.senderId, fallback: q.senderName).toUpperCase();
    }
    // Le prénom seul : le drapeau est déjà sur l'avatar de l'en-tête.
    return _peerFirstName.toUpperCase();
  }

  /// Ce que JE lis du message cité (traduit s'il est étranger).
  String _quoteText(ChatMessage q) => _displayBodyFor(q).trim();

  // ── Modifier un message ──────────────────────────────────────────────────
  /// Le message que je modifie (bandeau + champ pré-rempli), ou null.
  ChatMessage? _editing;

  /// Combien de temps après l'envoi un message reste modifiable. Une seule
  /// constante : à changer ici (ou à retirer de [_canEdit] pour « illimité »).
  static const Duration kMessageEditWindow = Duration(minutes: 15);

  /// Seuls MES messages TEXTE, récents, se modifient : pas un vocal (son
  /// `body` est la transcription), ni une image / un GIF, ni un message
  /// spécial, ni une photo Discover.
  bool _canEdit(ChatMessage m) =>
      m.senderId == _myId &&
      !m.isDeleted &&
      !m.isQuiz &&
      !m.isVoice &&
      !m.isImage &&
      !m.isSpecial &&
      !m.hasDiscoverPhoto &&
      m.body.trim().isNotEmpty &&
      DateTime.now().difference(m.createdAt) < kMessageEditWindow;

  void _startEdit(ChatMessage m) {
    if (!_canEdit(m)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _editing = m;
      _replyTo = null;
    });
    // Ce que J'AI écrit, jamais la version traduite.
    _inputCtrl.value = TextEditingValue(
      text: m.body,
      selection: TextSelection.collapsed(offset: m.body.length),
    );
    Analytics.track('message_edit_start');
  }

  void _cancelEdit() {
    if (_editing == null) return;
    setState(() => _editing = null);
    _inputCtrl.clear();
  }

  /// Valide la modification : jamais de suppression par un champ vide, rien ne
  /// part si le texte n'a pas changé. En cas d'échec le mode « modifier »
  /// reste actif.
  Future<void> _submitEdit() async {
    final m = _editing;
    if (m == null) return;
    final body = _inputCtrl.text.trim();
    if (body.isEmpty || _sending) return;
    if (body == m.body.trim()) {
      _cancelEdit();
      return;
    }
    setState(() => _sending = true);
    try {
      await ChatApi.editMessage(m.id, body);
      if (!mounted) return;
      setState(() {
        _messages = [
          for (final x in _messages)
            x.id == m.id ? x.copyWith(body: body, editedAt: DateTime.now()) : x,
        ];
        _editing = null;
      });
      _inputCtrl.clear();
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.msgSent);
      Analytics.track('message_edited');
      // Le corps a changé : l'ancienne traduction est fausse.
      if (_autoTranslate) {
        for (final x in _messages) {
          if (x.id == m.id) _maybeFetchTranslation(x);
        }
      }
    } catch (e) {
      HapticFeedback.vibrate();
      SwaycoSounds.play(SwSound.error);
      if (mounted) setState(() => _error = AppStrings.t('chat_send_failed'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Le pair vient de supprimer le message auquel je réponds ou que je
  /// modifie : le bandeau se ferme.
  void _dropDeadTargets(List<ChatMessage> rows) {
    final r = _replyTo;
    final e = _editing;
    if (r == null && e == null) return;
    bool dead(ChatMessage? t) =>
        t != null && rows.any((x) => x.id == t.id && x.isDeleted);
    final dropReply = dead(r);
    final dropEdit = dead(e);
    if (!dropReply && !dropEdit) return;
    setState(() {
      if (dropReply) _replyTo = null;
      if (dropEdit) _editing = null;
    });
    if (dropEdit) _inputCtrl.clear();
  }

  void _startReply(ChatMessage m, {required String via}) {
    if (m.isDeleted) return;
    if (m.isSpecial && m.senderId != _myId) return;
    HapticFeedback.selectionClick();
    final wasEditing = _editing != null;
    setState(() {
      _replyTo = m;
      _editing = null;
    });
    // Le champ contenait le texte à modifier : on le vide.
    if (wasEditing) _inputCtrl.clear();
    Analytics.track(
      'message_reply',
      props: {'via': via, 'type': _typeOf(m)},
    );
  }

  void _cancelReply() {
    if (_replyTo != null) setState(() => _replyTo = null);
  }

  ChatMessage? _messageById(String id) {
    for (final m in _messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Lit UNE fois un message cité plus ancien que la fenêtre chargée.
  void _loadQuote(String id) {
    if (!_quoteLoading.add(id)) return;
    ChatApi.fetchMessage(id).then((q) {
      if (!mounted) return;
      setState(() => _quoteCache[id] = q);
    }).catchError((Object e) {
      // Réseau : on ne conclut pas « supprimé » ; la citation reste en attente.
      debugPrint('quote load failed: $e');
    });
  }

  /// Toucher une citation : remonte au message d'origine, puis le surligne.
  Future<void> _scrollToMessage(String id) async {
    if (!_messages.any((m) => m.id == id)) return;
    BuildContext? ctx = _msgKeys[id]?.currentContext;
    // Hors de la zone construite : on remonte par pas jusqu'à ce que la bulle
    // existe (liste inversée : un offset plus grand = plus ancien).
    var tries = 0;
    while (ctx == null && tries < 40 && mounted && _scrollCtrl.hasClients) {
      final pos = _scrollCtrl.position;
      if (pos.pixels >= pos.maxScrollExtent) break;
      _scrollCtrl.jumpTo(math.min(pos.pixels + 700, pos.maxScrollExtent));
      await Future<void>.delayed(const Duration(milliseconds: 16));
      ctx = _msgKeys[id]?.currentContext;
      tries++;
    }
    if (!mounted || ctx == null || !ctx.mounted) return;
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: 0.35,
    );
    if (!mounted) return;
    _flashTimer?.cancel();
    setState(() => _flashId = id);
    _flashTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _flashId = null);
    });
  }

  /// Jusqu'où le pair a lu. Null tant qu'il n'a jamais ouvert le fil — ou tant
  /// que la migration 0054 n'est pas passée, auquel cas aucun « Lu » ne
  /// s'affiche et rien d'autre ne change.
  DateTime? _peerLastRead;
  StreamSubscription<DateTime?>? _peerReadSub;

  /// Publie MA lecture pour que le pair voie son « Lu ». Séparé de
  /// [ChatUnread.markConversationSeen], qui ne sort jamais du téléphone.
  void _publishRead() {
    // Sous cadenas : rien n'a été lu.
    if (!_mayMarkRead) return;
    if (_myId.isEmpty) return;
    unawaited(ChatReads.markRead(
      conversationId: widget.conversationId,
      meId: _myId,
    ));
  }

  /// When true, replace each foreign-language message body with its
  /// translation into [_myLang]. Translations are cached by message id so we
  /// only hit the live engine once per message.
  // Auto-translate is ON by default for every conversation — foreign messages
  // get translated into the reader's language without them flipping a switch.
  bool _autoTranslate = true;
  final Map<String, String> _translations = {};
  final Set<String> _translatingIds = {};

  /// Cached "have I blocked this peer" flag — refreshed on bootstrap and
  /// after every block / unblock toggle. Drives the menu label.
  bool _peerBlocked = false;

  /// Cached "has this peer blocked ME" flag. When true the composer and the
  /// call button are disabled — messages / calls would go into a black hole.
  bool _peerBlockedMe = false;

  /// Message special recu : la demande « Accepter / Refuser » remplace le
  /// champ de saisie tant qu'elle n'est pas traitee.
  Set<String> _specialHandled = {};
  bool _matchedWithPeer = false;
  bool _specialBusy = false;

  bool get _showSpecialRequest =>
      _stateReady &&
      _windowComplete &&
      !_peerBlockedMe &&
      !_matchedWithPeer &&
      !_specialHandled.contains(widget.peerDeviceId) &&
      _messages.any((m) => m.isSpecial && !m.isDeleted && m.senderId != _myId) &&
      !_messages.any((m) => m.senderId == _myId);

  /// Accepter : on ecrit a l'expediteur (le champ revient) et une demande
  /// d'ami lui est envoyee.
  Future<void> _acceptSpecial() async {
    if (_specialBusy || _myId.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _specialBusy = true;
      _replyTo = null;
      _editing = null;
      _specialHandled = {..._specialHandled, widget.peerDeviceId};
    });
    await SpecialRequest.markHandled(_myId, widget.peerDeviceId);
    try {
      await FriendshipApi.like(meId: _myId, peerId: widget.peerDeviceId);
    } catch (e) {
      debugPrint('special accept: friend request failed: $e');
    }
    if (mounted) setState(() => _specialBusy = false);
  }

  /// Refuser : la demande disparait du fil (et de la liste « Message special »).
  Future<void> _refuseSpecial() async {
    if (_specialBusy || _myId.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _specialHandled = {..._specialHandled, widget.peerDeviceId};
    });
    await SpecialRequest.markHandled(_myId, widget.peerDeviceId);
  }

  Future<void> _reportPeer() async {
    if (_myId.isEmpty || widget.peerDeviceId.isEmpty) return;
    final peerName = _peer?.displayName.isNotEmpty == true
        ? _peer!.displayName
        : widget.title;
    await showReportDialog(
      context,
      reporterId: _myId,
      reportedId: widget.peerDeviceId,
      peerName: peerName,
    );
  }

  /// Efface la conversation de MA liste et me ramène en arrière — le même
  /// geste que l'appui long sur la ligne dans les messages, offert ici parce
  /// que c'est de cet écran qu'on ne peut plus rien faire d'autre.
  Future<void> _deleteConversation() async {
    final ok = await showSwaycoConfirm(
      context: context,
      title: AppStrings.t('delete_conversation'),
      body: AppStrings.t('delete_conversation_body'),
      confirmLabel: AppStrings.t('delete'),
      destructive: true,
    );
    if (ok != true) return;
    await ChatUnread.markConversationCleared(widget.conversationId);
    unawaited(ThreadCache.drop(_myId, widget.conversationId));
    HapticFeedback.lightImpact();
    SwaycoSounds.play(SwSound.deleted);
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  Future<void> _toggleBlockPeer() async {
    if (_myId.isEmpty || widget.peerDeviceId.isEmpty) return;
    final wasBlocked = _peerBlocked;
    final peerName = _peer?.displayName.isNotEmpty == true
        ? _peer!.displayName
        : widget.title;
    final ok = await showSwaycoConfirm(
      context: context,
      title: AppStrings.t(
        wasBlocked ? 'unblock_peer_q' : 'block_peer_q',
        args: {'name': peerName},
      ),
      body: AppStrings.t(wasBlocked ? 'unblock_peer_body' : 'block_peer_body'),
      confirmLabel: AppStrings.t(wasBlocked ? 'unblock' : 'block'),
      destructive: !wasBlocked,
    );
    if (ok != true) return;
    try {
      if (wasBlocked) {
        await BlockApi.unblock(
          blockerId: _myId,
          blockedId: widget.peerDeviceId,
        );
      } else {
        await BlockApi.block(blockerId: _myId, blockedId: widget.peerDeviceId);
        HapticFeedback.mediumImpact();
        SwaycoSounds.play(SwSound.block);
      }
      if (!mounted) return;
      setState(() => _peerBlocked = !wasBlocked);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(
          content: Text(friendlyError(e))));
    }
  }

  @override
  void initState() {
    super.initState();
    // Le temps passé DANS une conversation, à part de la liste des messages.
    ScreenTime.push('thread');
    // So the in-app "new message" banner (MessageBanner) can suppress
    // itself for this exact conversation — a message that's already
    // appearing live in the list below doesn't need a banner on top of it.
    OpenThread.conversationId.value = widget.conversationId;
    WidgetsBinding.instance.addObserver(this);
    _seedFromMemory();
    _bootstrap();
    _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    // A picker pinned to a bubble would float in the wrong place once the
    // list moves — drop it the moment the user scrolls.
    _scrollCtrl.addListener(_MessageBubble.dismissActivePicker);
  }

  /// Local time at the peer's place, derived from the free-text city they
  /// filled into their profile (country as a fallback). Null when neither is
  /// set or the place isn't in our timezone table — the header line then hides.
  PeerLocalTime? get _peerClock {
    final p = _peer;
    // Ville OU pays suffit : sans ville, on prend l'heure du pays (le fuseau
    // principal) et la ligne affiche le nom du pays.
    if (p == null || (p.city.trim().isEmpty && p.country.trim().isEmpty)) {
      return null;
    }
    return resolvePeerLocalTime(city: p.city, country: p.country);
  }

  /// Toggle the auto-translate state. On turn-on, kick translation for all
  /// visible foreign-language messages.
  void _toggleAutoTranslate() {
    setState(() => _autoTranslate = !_autoTranslate);
    if (_autoTranslate) {
      _activationWave.forward(from: 0);
      _ensureTranslationsForCurrent();
    }
  }

  /// For the recent messages of [_messages] whose language differs from mine
  /// and is not yet cached or in flight, fetch the translation and rebuild.
  void _ensureTranslationsForCurrent() {
    if (_myLang.isEmpty) return;
    _translateRecent(_messages);
  }

  /// Seulement les [_kTranslateAhead] derniers messages, du PLUS RÉCENT au plus
  /// ancien. Tout le fil d'un coup (jusqu'à 1000 messages, anciens d'abord)
  /// dépassait la limite du serveur et le nouveau message passait en dernier :
  /// sa traduction arrivait une minute plus tard, ou jamais. Les plus anciens
  /// sont demandés quand leur bulle s'affiche (voir l'`itemBuilder`).
  static const int _kTranslateAhead = 30;

  void _translateRecent(List<ChatMessage> rows) {
    for (final m in rows.reversed.take(_kTranslateAhead)) {
      _maybeFetchTranslation(m);
    }
  }

  /// Build the conversation history that gets shipped alongside the
  /// message being translated. Limited to the 10 messages immediately
  /// *before* the one we're translating so the model can resolve
  /// pronouns / references / in-conversation glossary without seeing
  /// the answer it's about to produce.
  List<TranslationHistoryItem> _historyBefore(String messageId) {
    final idx = _messages.indexWhere((x) => x.id == messageId);
    if (idx <= 0) return const [];
    final start = idx - 10 < 0 ? 0 : idx - 10;
    final slice = _messages.sublist(start, idx);
    return [
      for (final h in slice)
        TranslationHistoryItem(
          author: h.senderId == _myId ? 'peer' : 'me',
          text: h.body,
        ),
    ];
    // Note on the author labels: from the *backend's* point of view the
    // "sender" is whoever wrote the message being translated (the peer,
    // since we only translate foreign messages) and the "reader" is the
    // local user. So a history message from `_myId` is from the reader's
    // perspective — labelled "me" — and a peer message is "peer".
  }

  TranslationContext _buildContext() {
    // From the translator's point of view the *sender* is the peer (we
    // only translate foreign messages) and the *reader* is the local
    // user. So author* fields = peer profile, peer* fields = me.
    final peerGender = (_peer?.gender ?? '').isEmpty ? null : _peer!.gender;
    return TranslationContext(
      authorName: _peer?.displayName,
      authorGender: peerGender,
      authorLang: (_peer?.language ?? '').isEmpty ? null : _peer!.language,
      peerName: _myName.isEmpty ? null : _myName,
      peerGender: _myGender.isEmpty ? null : _myGender,
      peerLang: _myLang.isEmpty ? null : _myLang,
    );
  }

  /// Un vocal arrive SANS texte : le serveur le transcrit quelques secondes plus
  /// tard et écrit `body`. Tant qu'il en attend un (moins de 3 min), on relit le
  /// fil toutes les 4 s : sur mobile le temps réel est la seule voie, et il peut
  /// rater cette mise à jour d'une ligne déjà là.
  Timer? _voiceTextTimer;

  bool get _awaitingVoiceText => _messages.any(
        (m) =>
            m.isVoice &&
            m.body.trim().isEmpty &&
            DateTime.now().difference(m.createdAt) < const Duration(minutes: 3),
      );

  void _armVoiceTextRefresh() {
    if (_voiceTextTimer != null || !_awaitingVoiceText) return;
    _voiceTextTimer = Timer.periodic(const Duration(seconds: 4), (t) async {
      if (!mounted || !_awaitingVoiceText) {
        t.cancel();
        _voiceTextTimer = null;
        return;
      }
      // La fin du fil suffit (un vocal en attente a moins de 3 minutes) ; elle
      // ne repeint que si un texte est arrivé. Silencieux en cas d'échec : le
      // temps réel peut encore le livrer.
      await _syncMessages();
    });
  }

  /// Clé du cache de traduction d'un message : son id, et la date de sa
  /// dernière modification quand il a été modifié. Le corps change, donc la
  /// traduction d'avant (en mémoire comme sur le disque) n'est plus la bonne :
  /// une nouvelle clé en force une nouvelle.
  String _tKey(ChatMessage m) => m.editedAt == null
      ? m.id
      : '${m.id}:${m.editedAt!.millisecondsSinceEpoch}';

  /// Combien de fois on a déjà redemandé la traduction d'un message qui nous est
  /// revenue inchangée (voir [_maybeFetchTranslation]).
  final Map<String, int> _translationTries = {};

  void _maybeFetchTranslation(ChatMessage m) {
    if (!_autoTranslate || _myLang.isEmpty) return;
    // Ma langue pas encore confirmée, ou les traductions gardées pas encore
    // relues : demander maintenant, ce serait payer une phrase déjà traduite —
    // ou la traduire vers la mauvaise langue. [_bootstrap] relance dès que
    // c'est prêt.
    if (!_identityReady) return;
    if (m.isDeleted || m.isQuiz || m.isGroupLeft) return;
    final id = _tKey(m);
    if (m.id.isEmpty) return;
    // Pas de texte (un vocal pas encore transcrit, une image) : rien à traduire.
    // Sans ça, « traduire du vide » était mémorisé et le texte, une fois arrivé,
    // n'était plus jamais traduit.
    if (m.body.trim().isEmpty) return;
    final lang = _messageLang(m);
    if (lang == _myLang) return; // already in my language
    if (_translations.containsKey(id) || _translatingIds.contains(id)) return;
    // Déjà demandé pendant cette session, et le moteur l'a rendu tel quel (un
    // émoji, « ok », un prénom) : c'est sa traduction, on ne la redemande pas.
    if (TranslationCache.isUnchanged(widget.conversationId, _myLang, id)) {
      _translations[id] = m.body;
      return;
    }
    _translatingIds.add(id);
    final history = _historyBefore(m.id);
    final ctx = _buildContext();
    final toLang = _myLang;
    () async {
      try {
        final answer = await tryFetchTextTranslation(
          text: m.body,
          to: toLang,
          from: lang.isEmpty ? null : lang,
          history: history,
          context: ctx,
        );
        if (!mounted) return;
        // ÉCHEC (réseau, délai dépassé, limite de débit, réponse vide) : rien à
        // graver — ce serait figer le message en langue d'origine pour toute
        // la session. On réessaie deux fois, un peu plus tard ; au-delà, on le
        // laisse tel quel jusqu'à la prochaine ouverture.
        if (answer == null) {
          final tries = (_translationTries[id] ?? 0) + 1;
          _translationTries[id] = tries;
          if (tries <= 2) {
            setState(() => _translatingIds.remove(id));
            Future<void>.delayed(Duration(seconds: 3 * tries), () {
              if (mounted) _maybeFetchTranslation(m);
            });
            return;
          }
        }
        final out = answer ?? m.body;
        // Le moteur a RÉPONDU, par le même texte : rien à réessayer (ces
        // messages-là repartaient pour deux essais de plus, à chaque ouverture
        // du fil), et rouvrir le fil ne le redemandera pas.
        if (answer != null && out == m.body) {
          TranslationCache.noteUnchanged(widget.conversationId, toLang, id);
        }
        setState(() {
          _translations[id] = out;
          _translatingIds.remove(id);
        });
        // Gardée sur l'appareil : un message ne se réécrit pas, donc le
        // retraduire à chaque ouverture du fil ne fait que repayer la même
        // phrase et la faire clignoter le temps qu'elle revienne.
        //
        // Seulement si le moteur a VRAIMENT traduit : en cas d'échec,
        // fetchTextTranslation rend le texte d'entrée tel quel, et graver ça
        // figerait un message non traduit pour toujours.
        if (out.isNotEmpty &&
            out != m.body &&
            _messages.isNotEmpty &&
            _messages.last.id == m.id) {
          SwaycoSounds.play(SwSound.translation);
        }
        if (out.isNotEmpty && out != m.body) {
          unawaited(TranslationCache.put(
            convId: widget.conversationId,
            lang: _myLang,
            messageId: id,
            translated: out,
          ));
        }
      } catch (_) {
        if (mounted) {
          setState(() => _translatingIds.remove(id));
        }
      }
    }();
  }

  /// Best-effort message language: prefer the explicit `language` column
  /// (set by ChatApi.sendMessage and by the voice-message STT pipeline),
  /// then fall back to the sender's profile language.
  String _messageLang(ChatMessage m) {
    if (m.language.isNotEmpty) return m.language;
    if (m.senderId == _myId) return _myLang;
    if (_isGroup) return _members[m.senderId]?.language.trim() ?? '';
    return _peer?.language.trim() ?? '';
  }

  String _displayBodyFor(ChatMessage m) {
    if (!_autoTranslate) return m.body;
    final translated = _translations[_tKey(m)];
    if (translated != null && translated.isNotEmpty) return translated;
    return m.body;
  }

  /// Ce qu'on sait SANS attendre, posé avant la première image : qui je suis,
  /// le profil du pair s'il a déjà été lu, et le fil tel qu'on l'a vu la
  /// dernière fois. [_bootstrap] relit ensuite tout comme avant, et remplace.
  ///
  /// C'est ce qui manquait : l'écran s'ouvrait vide, puis la photo, puis le
  /// prénom, puis les messages arrivaient un par un au rythme du réseau —
  /// alors que la liste d'où l'on vient affichait déjà ce même profil.
  void _seedFromMemory() {
    if (AuthService.isAuthenticated) _myId = AuthService.currentUserId;
    if (_isGroup) {
      _group = widget.group;
      _members = {
        for (final m in widget.group?.members ?? const <GroupMember>[])
          if (ProfileCache.get(m.userId) != null)
            m.userId: ProfileCache.get(m.userId)!,
      };
    } else {
      _peer = widget.peer ?? ProfileCache.get(widget.peerDeviceId);
      if (_peer != null) _perf.mark('header');
    }
    _perf.set('header_cached', _isGroup || _peer != null);
    // Ma langue de lecture, telle qu'on la connaît déjà : elle est confirmée
    // par mon profil distant dans [_bootstrap]. La connaître tout de suite
    // évite aussi à la pastille Traduction d'apparaître puis de disparaître.
    final mineLang = ProfileCache.get(_myId)?.language.trim() ?? '';
    _myLang = mineLang.isNotEmpty
        ? mineLang
        : AppStrings.currentBcp47.value.trim();
    final cached = ThreadCache.peek(_myId, widget.conversationId);
    if (cached != null && _mayPaintPartial(cached)) {
      _messages = cached;
      _messagesLoaded = true;
      _firstPaintSource = 'memory';
      _perf.mark('first_messages');
      _translations.addAll(
        TranslationCache.peek(widget.conversationId, _myLang),
      );
    }
  }

  /// Une liste qui n'est pas (encore) la fenêtre entière du fil, relue sur le
  /// réseau, peut-elle être montrée ? Oui si rien ne peut y être sous cadenas :
  /// un groupe, un fil où j'ai écrit, un compte pour qui tout est ouvert.
  /// Sinon on attend la lecture complète — peindre maintenant, ce serait soit
  /// flouter à tort un fil ouvert, soit montrer en clair un fil sous cadenas.
  bool _mayPaintPartial(List<ChatMessage> rows) =>
      rows.isNotEmpty &&
      (_isGroup ||
          rows.any((m) => m.senderId == _myId) ||
          MessageLock.knownOpen(_myId, widget.peerDeviceId));

  /// Une lecture dont l'échec rend [fallback] au lieu de lever.
  static Future<T> _soft<T>(Future<T> f, T fallback) =>
      f.catchError((Object _) => fallback);

  Future<void> _bootstrap() async {
    final id = await DeviceId.getOrCreate();
    if (!mounted) return;
    if (id != _myId) setState(() => _myId = id);
    final ready = isSupabaseReady;
    final dm = ready && id.isNotEmpty && !_isGroup;

    // ── 1. Tout ce qui vient du réseau part MAINTENANT, en même temps. ──────
    // Ces lectures s'attendaient l'une l'autre (le profil du pair, puis le
    // mien, puis le blocage, puis qui m'a bloqué, puis l'amitié) et les
    // messages n'étaient demandés qu'après la dernière : six allers-retours
    // avant la première bulle. Aucune ne dépend d'une autre.
    //
    // Chacune a son repli : une lecture ratée ne doit pas empêcher le fil de
    // s'ouvrir (le profil du pair, sans repli, laissait l'écran vide pour de
    // bon quand il dépassait son délai).
    final peerF = ready && !_isGroup
        ? _soft<RemoteProfile?>(ProfileApi.fetchById(widget.peerDeviceId), null)
        : Future<RemoteProfile?>.value();
    // Mon profil distant : ma langue de compte et mon genre. UserPrefs ne
    // porte que ce qui a été saisi sur cet appareil.
    final mineF = ready && id.isNotEmpty
        ? _soft<RemoteProfile?>(ProfileApi.fetchById(id), null)
        : Future<RemoteProfile?>.value();
    final blockedF = dm
        ? BlockApi.isBlocked(blockerId: id, otherId: widget.peerDeviceId)
        : Future<bool>.value(false);
    // Has the peer blocked ME? Disables the composer + call button below.
    final blockedMeF = dm
        ? BlockApi.fetchMyBlockerIds()
            .then((ids) => ids.contains(widget.peerDeviceId))
        : Future<bool>.value(false);
    final matchedF = ready && id.isNotEmpty && widget.peerDeviceId.isNotEmpty
        ? FriendshipApi.matchStateWith(meId: id, peerId: widget.peerDeviceId)
            .then((s) => s.matched)
        : Future<bool>.value(false);
    // Les messages aussi, sans attendre personne : leur lecture ne dépend que
    // de l'identifiant de la conversation.
    if (ready) _startLive();
    // « … en train d'écrire » dans les deux sens, tant que le fil est ouvert.
    _typing = TypingSignal(
      conversationId: widget.conversationId,
      myId: id,
      onPeerTyping: (typing) {
        if (mounted) setState(() => _peerTyping = typing);
      },
    )..start();

    // ── 2. Ce qui est sur l'appareil (quelques millisecondes). ─────────────
    final profile = await UserPrefs.loadProfile();
    // Mon prénom signe chaque message envoyé : connu tout de suite, pas
    // seulement quand le réseau aura répondu.
    _myName = profile?.firstName.trim() ?? '';
    final specialHandled = await SpecialRequest.handled(id);
    // Les traductions déjà obtenues, relues AVANT que les messages n'arrivent
    // du réseau : sans ça, le fil s'affiche dans la langue de l'autre puis
    // bascule bulle après bulle.
    final kept = _myLang.isEmpty
        ? const <String, String>{}
        : await TranslationCache.load(widget.conversationId, _myLang);
    // Le fil tel qu'on l'a vu la dernière fois, relu de l'appareil — si la
    // mémoire ne l'avait pas et que le réseau n'a pas déjà répondu.
    final cached = _messagesLoaded
        ? null
        : await ThreadCache.load(id, widget.conversationId);
    if (!mounted) return;
    final paintCached =
        cached != null && !_messagesLoaded && _mayPaintPartial(cached);
    if (kept.isNotEmpty || paintCached) {
      // Une seule image : les bulles arrivent déjà traduites.
      setState(() {
        _translations.addAll(kept);
        if (paintCached) {
          _messages = cached;
          _messagesLoaded = true;
        }
      });
      if (paintCached) {
        _firstPaintSource = 'disk';
        _perf.mark('first_messages');
      }
    }
    // Ouvrir le fil vaut lecture, sauf sous cadenas : [_markSeen] s'en charge
    // dès que le cadenas a répondu et à chaque arrivée de messages. Un groupe
    // n'a pas de cadenas : tout de suite.
    if (_isGroup) {
      unawaited(ChatUnread.markConversationSeen(widget.conversationId));
      unawaited(ChatReads.markRead(
        conversationId: widget.conversationId,
        meId: id,
      ));
    }
    // Groupe : les profils des membres (noms, drapeaux, langues des auteurs).
    if (_isGroup && ready) {
      _group ??= widget.group;
      // Ouvert sans le groupe (notification, ou création trop rapide) : on le
      // relit, au lieu de tomber sur une page de chat à une personne.
      try {
        _group ??= await GroupApi.fetchOne(id, _groupId);
      } catch (_) {}
      try {
        final ps = await ProfileApi.fetchByIds(
          [for (final m in (_group?.members ?? const <GroupMember>[])) m.userId],
        );
        if (!mounted) return;
        _members = {for (final p in ps) p.id: p};
      } catch (_) {}
      if (!mounted) return;
      _groupTimer = AppPoll.every(const Duration(seconds: 20), _refreshGroup);
    }

    // ── 3. Les réponses du réseau, parties à l'étape 1. ────────────────────
    final peer = await peerF;
    final mine = await mineF;
    final blocked = await blockedF;
    final blockedMe = await blockedMeF;
    final matchedWithPeer = await matchedF;
    if (!mounted) return;
    final guessedLang = _myLang;
    setState(() {
      _myId = id;
      _myName = profile?.firstName.trim() ?? '';
      // La langue du COMPTE — celle de l'interface — et pas la langue parlée
      // des préférences locales.
      //
      // Les deux se confondent le plus souvent, mais pas toujours : la langue
      // parlée est celle qu'on a choisie pour être TRANSCRIT en appel, et rien
      // n'oblige quelqu'un dont l'app est en français à parler français. Cette
      // personne-là recevait ses messages traduits vers sa langue parlée, dans
      // une app entièrement en français. Ce qu'on lit doit arriver dans la
      // langue où on lit tout le reste.
      //
      // Le profil DISTANT d'abord : c'est lui qui fait foi pour la langue de
      // compte, un compte étant partagé entre appareils. [AppStrings] ensuite,
      // qui porte la même valeur une fois synchronisée et couvre la lecture
      // distante ratée. La préférence locale en tout dernier, pour ne jamais
      // rendre une chaîne vide — vide, la traduction se tait sans rien dire.
      _myLang = (mine?.language.trim().isNotEmpty ?? false)
          ? mine!.language.trim()
          : (AppStrings.currentBcp47.value.trim().isNotEmpty
              ? AppStrings.currentBcp47.value.trim()
              : (profile?.sourceLang.trim() ?? ''));
      _myGender = (profile?.gender.trim().isNotEmpty ?? false)
          ? profile!.gender.trim()
          : (mine?.gender.trim() ?? '');
      // Lecture ratée (ou compte supprimé) : on garde ce que le cache a déjà
      // peint, plutôt que de vider l'en-tête.
      if (peer != null) _peer = peer;
      _peerBlocked = blocked;
      _peerBlockedMe = blockedMe;
      _specialHandled = specialHandled;
      _matchedWithPeer = matchedWithPeer;
      _stateReady = true;
      // Ma langue n'était pas celle qu'on supposait : les traductions relues
      // tout à l'heure ne sont pas dans la bonne.
      if (_myLang != guessedLang) _translations.clear();
    });
    _perf.mark('header');

    // Les traductions déjà obtenues dans MA langue confirmée, relues du disque
    // (déjà en mémoire si elle est celle qu'on supposait) AVANT d'en demander
    // de nouvelles : chaque demande est une requête payée, et une phrase déjà
    // traduite n'a pas à l'être deux fois.
    if (_myLang.isNotEmpty) {
      final cached =
          await TranslationCache.load(widget.conversationId, _myLang);
      if (!mounted) return;
      if (cached.isNotEmpty) {
        setState(() => _translations.addAll(cached));
      }
    }
    // Les messages ont pu arriver avant ma langue : leurs traductions suivent
    // (celles de la fin du fil ici ; celles des bulles plus anciennes à leur
    // affichage, d'où la reconstruction).
    setState(() => _identityReady = true);
    if (_autoTranslate) _ensureTranslationsForCurrent();

    if (!ready) {
      setState(
        () => _error =
            AppStrings.t('chat_unavailable'),
      );
    }
  }

  /// Tout ce qui vit pendant que le fil est ouvert : les messages (lecture
  /// directe + flux temps réel + filets de secours), les réactions, le quiz,
  /// le cadenas, le « Lu », la présence. Ne dépend que de l'identifiant de la
  /// conversation et du mien : lancé dès l'ouverture, en même temps que la
  /// lecture des profils, et non plus après elle.
  void _startLive() {
    _reactionSub = MessageReactions.subscribeForConversation(
      widget.conversationId,
    ).listen((rows) {
      if (!mounted) return;
      setState(() => _reactionsByMessage = reactionsByMessage(rows));
    });
    // First paint shouldn't wait on the realtime hello — same snapshot the
    // stream will confirm a moment later.
    unawaited(MessageReactions.fetchForConversation(widget.conversationId)
        .then((rows) {
      if (!mounted || rows.isEmpty) return;
      setState(() => _reactionsByMessage = reactionsByMessage(rows));
    }));

    // Le quiz de ce fil : état lu une fois, puis suivi en direct (l'autre peut
    // l'avancer ou l'arrêter).
    // (Pas de quiz dans un groupe.)
    if (!_isGroup) {
      unawaited(QuizApi.fetch(widget.conversationId).then((q) {
        if (mounted && q != null) setState(() => _quiz = q);
      }));
      try {
        _quizSub = QuizApi.watch(widget.conversationId).listen(
          (q) {
            if (mounted && q != null) setState(() => _quiz = q);
          },
          onError: (Object e) => debugPrint('quiz stream error: $e'),
        );
      } catch (e) {
        debugPrint('quiz watch failed: $e');
      }
    }

    unawaited(_checkLock());

    _sub = ChatApi.subscribeMessages(widget.conversationId).listen(
      (rows) {
        if (!mounted) return;
        // Seulement une fois le fil relu sur le réseau : ce qui s'ajoute à une
        // liste venue du cache n'est pas « un message qui arrive ».
        if (_serverSynced) {
          final known = _messages.map((x) => x.id).toSet();
          // Un membre vient de partir : le compteur et la mosaïque se
          // recalculent tout de suite.
          if (_isGroup &&
              rows.any((x) => x.isGroupLeft && !known.contains(x.id))) {
            unawaited(_refreshGroup());
          }
          final incoming = rows.any(
            (x) => x.id.isNotEmpty && x.senderId != _myId && !known.contains(x.id),
          );
          if (incoming) {
            HapticFeedback.selectionClick();
          }
        }
        // The realtime channel retries with its own backoff — a delivery
        // reaching here means it recovered, so the "connexion perdue"
        // banner (never cleared before) would otherwise sit there forever.
        if (_error != null) setState(() => _error = null);
        // Lu, puisque le fil est SOUS LES YEUX. Le point de lecture n'était
        // posé qu'à l'ouverture : un message reçu pendant qu'on lisait
        // rallumait le badge de la barre de nav derrière l'écran ouvert, et il
        // fallait ressortir puis revenir pour l'éteindre. ([_applyRows] le
        // pose, comme il écarte une réponse / modification devenue orpheline
        // et demande les traductions des nouveaux arrivants.)
        _applyRows(rows, complete: true);
      },
      onError: (e) {
        if (!mounted) return;
        // Not the raw exception: a Supabase RealtimeSubscribeException's
        // toString() is meaningless to a user ("channelError, details:
        // null") and untranslated. The channel retries on its own.
        // Plus aucun bandeau : un canal qui rate sa souscription se
        // reconnecte seul, et un fil vide n'émet rien qui l'efface ensuite.
        // On relit simplement les messages pour que le fil reste à jour
        // (silencieux en cas d'échec : l'envoi signale ses propres erreurs).
        unawaited(_syncMessages(full: true));
      },
    );

    // Filet de sécurité sur le natif (le sondage de 5 s plus bas ne tourne que sur
    // le web) : si le canal temps réel meurt en cours de conversation, le fil
    // ne se mettait plus à jour du tout — il fallait sortir et revenir. Une
    // relecture toutes les 4 s ; elle ne repeint que si quelque chose a changé.
    //
    // Elle ne relit que la FIN du fil (30 messages) : relire la fenêtre
    // entière — jusqu'à 1000 messages, toutes colonnes — toutes les 4 s
    // pendant qu'on lit, c'était des centaines de Ko par minute pour ne presque
    // jamais rien apprendre. Une relecture complète passe toutes les 32 s, pour
    // ce que la fin ne voit pas (un vieux message modifié ou supprimé).
    if (!kIsWeb) {
      var tick = 0;
      _nativePollTimer = AppPoll.every(
        const Duration(seconds: 4),
        () => _syncMessages(full: ++tick % 8 == 0),
      );
    }

    // Première lecture directe, sans attendre le « hello » du canal temps réel :
    // d'abord la fin du fil — quelques Ko, de quoi remplir l'écran tout de
    // suite —, puis la fenêtre entière si le flux ne l'a pas déjà livrée.
    // Ensuite jusqu'à 4 rattrapages (toutes les 2,5 s) tant que rien n'est
    // arrivé du réseau : cas du fil ouvert depuis une notification, connexion
    // encore morte.
    unawaited(() async {
      await _syncMessages();
      if (mounted && !_windowComplete) await _syncMessages(full: true);
    }());
    var tries = 0;
    _catchUpTimer = Timer.periodic(const Duration(milliseconds: 2500), (t) {
      if (!mounted || _serverSynced || ++tries > 4) {
        t.cancel();
        return;
      }
      unawaited(_syncMessages());
    });

    // Jusqu'où le pair a lu, en direct : le « Lu » doit apparaître au moment
    // où il ouvre le fil, pas au prochain rechargement.
    // (Un groupe n'a pas de « Lu » : il n'y a pas UN pair.)
    if (!_isGroup) {
    _peerReadSub = ChatReads.watchPeerLastRead(
      conversationId: widget.conversationId,
      peerId: widget.peerDeviceId,
    ).listen((at) {
      if (!mounted || at == null) return;
      // Jamais en arrière : un flux peut rejouer une ligne plus ancienne, et
      // un accusé qui recule ferait sauter le « Lu » d'un message à l'autre.
      final cur = _peerLastRead;
      if (cur != null && !at.isAfter(cur)) return;
      setState(() => _peerLastRead = at);
    });
    }

    // La présence du pair, rafraîchie sur toutes les plateformes (sur le web
    // aussi : le poll ci-dessous ne relit que les messages).
    _presenceTimer = AppPoll.every(const Duration(seconds: 30), () async {
      if (!mounted || !isSupabaseReady || widget.peerDeviceId.isEmpty) return;
      try {
        final fresh = await ProfileApi.fetchById(widget.peerDeviceId);
        if (!mounted || fresh == null) return;
        setState(() => _peer = fresh);
      } catch (_) {
        // Confort d'affichage : un échec réseau ne casse rien.
      }
    });

    // Web build: even with the realtime subscription above, websockets
    // sometimes drop. Poll the last 200 messages every 5s as a safety
    // net so new arrivals always surface quickly.
    _pollTimer = WebPoll.every(const Duration(seconds: 5), () async {
      try {
        final rows = await ChatApi.fetchMessages(widget.conversationId);
        final reacts = await MessageReactions.fetchForConversation(
          widget.conversationId,
        );
        if (!mounted) return;
        setState(() => _reactionsByMessage = reactionsByMessage(reacts));
        // Only repaints when something actually changed (a new message, a
        // text that arrived late, an edit, a deletion) — keeps the chat from
        // rebuilding constantly while the user is typing.
        _applyRows(rows, complete: true);
      } catch (_) {
        // Swallow — the realtime sub is the primary path; polling errors
        // shouldn't surface to the user.
      }
    });
  }

  /// Relit les messages directement, sans attendre le canal temps réel.
  ///
  /// Ouvert depuis une notification, le fil s'ouvre au sortir de l'arrière-plan :
  /// la connexion temps réel est encore morte ou en train de se rétablir, et le
  /// flux n'émet rien (ou rien de récent) pendant ce temps. Sur le natif aucun
  /// autre filet n'existait (le sondage ne tourne que sur le web) : le message
  /// n'apparaissait qu'en sortant puis en rouvrant le fil, qui recréait la
  /// souscription. On ne remplace la liste que si elle a vraiment changé.
  ///
  /// Par défaut, seule la FIN du fil est relue ([_kTail] messages) et recollée
  /// sur la liste affichée ([mergeMessageTail]) ; [full] relit la fenêtre
  /// entière. Quand la fin ne se recolle pas (rien d'affiché, ou plus de
  /// [_kTail] nouveaux messages), la fenêtre entière est relue d'office.
  ///
  /// Rend vrai si une lecture a abouti (et a été posée), faux si elle a échoué.
  Future<bool> _syncMessages({bool full = false}) async {
    if (!mounted || !isSupabaseReady) return false;
    try {
      if (!full) {
        final tail = await ChatApi.fetchMessages(
          widget.conversationId,
          limit: _kTail,
        );
        if (!mounted) return false;
        final merged = mergeMessageTail(_messages, tail, window: _kTail);
        if (merged != null) {
          // Plus courte que demandé : c'est la conversation entière.
          _applyRows(merged, complete: tail.length < _kTail);
          return true;
        }
        // Rien à l'écran : la fin du fil le remplit tout de suite, la suite
        // arrive avec la lecture complète juste après.
        if (!_messagesLoaded && _mayPaintPartial(tail)) {
          _applyRows(tail, complete: false);
        }
      }
      final rows = await ChatApi.fetchMessages(widget.conversationId);
      if (!mounted) return false;
      _applyRows(rows, complete: true);
      return true;
    } catch (_) {
      // Silencieux : le flux temps réel reste le chemin principal.
      return false;
    }
  }

  /// Combien de messages relit le sondage de secours.
  static const int _kTail = 30;

  /// Pose [rows] — une lecture RÉSEAU des messages — à l'écran, si elle change
  /// quelque chose. Le seul endroit où la liste est remplacée : le flux temps
  /// réel, la lecture directe et les sondages de secours passent tous par ici.
  ///
  /// [complete] : [rows] est la fenêtre entière du fil, pas seulement sa fin.
  void _applyRows(List<ChatMessage> rows, {required bool complete}) {
    final first = !_serverSynced;
    if (first) {
      _serverSynced = true;
      // Ce qui s'est écrit depuis la dernière visite est déjà là : ça ne
      // « arrive » pas, donc pas d'animation d'entrée bulle par bulle.
      _entrance.absorb([for (final m in rows) m.id]);
      if (_firstPaintSource.isEmpty) _firstPaintSource = 'network';
      _perf
        ..mark('first_messages')
        ..mark('network_messages')
        ..set('source', _firstPaintSource)
        ..set('count', rows.length)
        ..set('group', _isGroup);
    }
    final becomesComplete = complete && !_windowComplete;
    final changed = !_messagesLoaded || !sameMessages(rows, _messages);
    // Mes bulles posées à l'envoi que cette lecture confirme : elles cèdent
    // la place au vrai message, dans la même image.
    final confirmed = _reconcileOutbox(rows);
    if (!changed) {
      // Rien de neuf à peindre. Le fil vient d'être ouvert sur son cache : il
      // est lu quand même.
      if (becomesComplete || confirmed) {
        setState(() {
          if (complete) _windowComplete = true;
        });
      }
      if (first) _markSeen();
    } else {
      setState(() {
        _messages = rows;
        _messagesLoaded = true;
        if (complete) _windowComplete = true;
      });
      // Le pair a supprimé le message auquel je réponds / que je modifie.
      _dropDeadTargets(rows);
      _markSeen();
      // If auto-translate is on, kick translations for the new arrivals.
      if (_autoTranslate) {
        _translateRecent(rows);
      }
      _armVoiceTextRefresh();
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }
    // Gardé pour la prochaine ouverture — sauf un fil sous cadenas, dont le
    // contenu n'a pas à être repeint avant que le cadenas ait répondu. Écrit
    // seulement quand la liste a bougé : le sondage passe ici toutes les 4 s.
    if (changed && !_threadLocked) {
      unawaited(ThreadCache.save(_myId, widget.conversationId, rows));
    }
    // La mesure part une fois la fenêtre entière arrivée (ou tout de suite si
    // la première lecture l'était déjà).
    if (_windowComplete) {
      _perf
        ..mark('complete')
        ..send(latencyStep: 'first_messages');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_syncMessages(full: true));
    }
  }

  // reverse: true means offset 0 IS the newest message — exact, never an
  // estimate, so there's nothing to guess at on first layout.
  void _scrollToBottom() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    // Only clear if it's still pointing at THIS thread — a second thread
    // opened on top (push another conversation while this one is still in
    // the stack underneath) would otherwise have its own value wiped out
    // by this screen's dispose running after it.
    if (OpenThread.conversationId.value == widget.conversationId) {
      OpenThread.conversationId.value = '';
    }
    ScreenTime.pop('thread');
    _scrollCtrl.removeListener(_MessageBubble.dismissActivePicker);
    _MessageBubble.dismissActivePicker();
    _sub?.cancel();
    _quizSub?.cancel();
    _reactionSub?.cancel();
    _peerReadSub?.cancel();
    _typing?.dispose();
    if (!_isGroup) ActivitySignal.setTyping(false);
    WidgetsBinding.instance.removeObserver(this);
    _catchUpTimer?.cancel();
    _nativePollTimer?.cancel();
    _pollTimer?.cancel();
    _voiceTextTimer?.cancel();
    _presenceTimer?.cancel();
    _groupTimer?.cancel();
    _clockTimer?.cancel();
    _flashTimer?.cancel();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    _activationWave.dispose();
    super.dispose();
  }

  AnimationController? _closeCtrl;

  void _closeDragStart(DragStartDetails _) {
    final route = ModalRoute.of(context);
    final c = route is _ChatThreadRoute ? route.dragController : null;
    if (route == null || c == null || !route.isCurrent || c.isAnimating) return;
    _closeCtrl = c;
    _threadLinear = true;
    _threadDragging = true;
    Navigator.of(context).didStartUserGesture();
  }

  void _closeDragUpdate(DragUpdateDetails d) {
    final c = _closeCtrl;
    if (c == null) return;
    final w = MediaQuery.sizeOf(context).width;
    c.value = (c.value + (d.primaryDelta ?? 0) / w).clamp(0.0, 1.0);
  }

  void _closeDragEnd(double velocity) {
    final c = _closeCtrl;
    if (c == null) return;
    _closeCtrl = null;
    final nav = Navigator.of(context);
    final close = velocity < -700 || (velocity <= 300 && c.value < 0.5);
    _threadDragging = false;
    final ms = (260 * (close ? c.value : 1 - c.value)).round().clamp(80, 260);
    if (close) {
      nav.pop();
      if (c.isAnimating) {
        c.animateBack(0.0, duration: Duration(milliseconds: ms), curve: Curves.linear);
      }
    } else {
      c.animateTo(1.0, duration: Duration(milliseconds: ms), curve: Curves.linear);
    }
    if (c.isAnimating) {
      void done(AnimationStatus s) {
        if (s == AnimationStatus.completed || s == AnimationStatus.dismissed) {
          c.removeStatusListener(done);
          nav.didStopUserGesture();
        }
      }
      c.addStatusListener(done);
    } else {
      nav.didStopUserGesture();
    }
  }

  bool _gating = false;

  /// Première fois qu'on écrit à cette personne : la limite du jour des comptes
  /// gratuits s'applique (voir NewContacts). Répondre est toujours permis.
  Future<bool> _mayWrite() async {
    if (_isGroup || _messages.isNotEmpty) return true;
    if (_gating) return false;
    _gating = true;
    try {
      return await allowNewContact(
        context,
        meId: _myId,
        peerId: widget.peerDeviceId,
        source: 'chat',
        peerName: _peer?.displayName ?? '',
      );
    } finally {
      _gating = false;
    }
  }

  Future<void> _send() async {
    // Mode « modifier » : le rond d'envoi valide la modification.
    if (_editing != null) {
      await _submitEdit();
      return;
    }
    // Un texte encore en route : celui-ci part juste après, dans l'ordre (le
    // champ reste libre pendant ce temps, on peut continuer d'écrire).
    while (_textInFlight != null) {
      await _textInFlight;
      if (!mounted) return;
    }
    final body = _inputCtrl.text.trim();
    final photo = _pendingPhoto;
    if ((body.isEmpty && photo == null) || _sending) return;
    if (_myId.isEmpty) return;
    if (!isSupabaseReady) {
      setState(() => _error = AppStrings.t('chat_send_failed'));
      return;
    }
    if (!await _mayWrite() || !mounted) return;
    // Un message texte seul prend le chemin rapide : sa bulle se pose tout de
    // suite. (Avec une photo, l'ordre final — la photo, puis le texte — n'est
    // connu qu'après l'envoi de la photo : on attend, comme avant.)
    if (photo == null) {
      // Pendant la vérification ci-dessus, un autre envoi a pu partir, ou le
      // champ changer : on repart de ce qu'il contient maintenant.
      if (_textInFlight != null || _sending) return;
      final text = _inputCtrl.text.trim();
      if (text.isEmpty) return;
      final delivery = _sendTextNow(text);
      _textInFlight = delivery;
      try {
        await delivery;
      } finally {
        if (identical(_textInFlight, delivery)) _textInFlight = null;
      }
      return;
    }
    final replyTarget = _replyTo;
    setState(() => _sending = true);
    try {
      // La photo d'abord (elle porte la citation), puis le texte s'il y en a.
      var replyId = replyTarget?.id ?? '';
      await ChatApi.sendImage(
        conversationId: widget.conversationId,
        senderId: _myId,
        senderName: _myName.isEmpty ? 'Moi' : _myName,
        recipientId: widget.peerDeviceId,
        bytes: photo,
        contentType: _pendingPhotoPng ? 'image/png' : 'image/jpeg',
        recipientLang: _peer?.language ?? '',
        replyToId: replyId,
      );
      Analytics.track(
        'message_sent',
        props: {'source': 'chat', 'type': 'image'},
      );
      // Partie : on ne la renverra pas si le texte, lui, échoue.
      if (mounted) setState(() => _pendingPhoto = null);
      replyId = '';
      if (body.isNotEmpty) {
        await ChatApi.sendMessage(
          conversationId: widget.conversationId,
          senderId: _myId,
          senderName: _myName.isEmpty ? 'Moi' : _myName,
          recipientId: widget.peerDeviceId,
          body: body,
          language: _myLang,
          recipientLang: _peer?.language ?? '',
          replyToId: replyId,
        );
        Analytics.track(
          'message_sent',
          props: {'source': 'chat', 'type': 'text'},
        );
      }
      if (_isGroup) _notifyGroup(body);
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.msgSent);
      _inputCtrl.clear();
      // Envoyé : le bandeau se vide (en cas d'échec il reste).
      if (mounted) setState(() => _replyTo = null);
      // Mon message doit apparaître tout de suite, même si le canal temps réel
      // est mort : on relit le fil au lieu d'attendre que le flux le renvoie.
      unawaited(_syncMessages());
      // Premier message envoyé : « on te prévient quand on te répond ? ».
      if (!_isGroup && mounted) {
        unawaited(NotifEnableFlow.askAfterFirstMessage(context));
      }
    } catch (e) {
      HapticFeedback.vibrate();
      SwaycoSounds.play(SwSound.error);
      if (mounted) setState(() => _error = AppStrings.t('chat_send_failed'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// L'envoi de texte en route, s'il y en a un (un seul à la fois, pour que
  /// deux messages n'arrivent jamais dans le désordre).
  Future<void>? _textInFlight;

  /// Envoie [body] — un message texte seul — en posant sa bulle TOUT DE SUITE.
  ///
  /// Avant, rien ne bougeait le temps de l'aller-retour : le texte restait
  /// dans un champ grisé, puis la bulle apparaissait. Ici le champ se vide et
  /// la bulle est là à l'image suivante, atténuée tant que le serveur n'a pas
  /// confirmé ; [_applyRows] la remplace alors par le vrai message. Si l'envoi
  /// échoue, elle se retire et le texte revient dans le champ avec sa
  /// citation : rien n'est perdu, et rien ne reste affiché comme envoyé.
  Future<void> _sendTextNow(String body) async {
    final replyTarget = _replyTo;
    final pending = ChatMessage(
      id: '$kLocalMessagePrefix${++_outboxSeq}',
      conversationId: widget.conversationId,
      senderId: _myId,
      recipientId: widget.peerDeviceId,
      senderName: _myName.isEmpty ? 'Moi' : _myName,
      body: body,
      createdAt: DateTime.now(),
      language: _myLang,
      replyToId: replyTarget?.id ?? '',
    );
    _outboxKnown[pending.id] = {for (final m in _messages) m.id};
    _inputCtrl.clear();
    setState(() {
      _outbox.add(pending);
      _replyTo = null;
      _error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    try {
      await ChatApi.sendMessage(
        conversationId: widget.conversationId,
        senderId: _myId,
        senderName: pending.senderName,
        recipientId: widget.peerDeviceId,
        body: body,
        language: _myLang,
        recipientLang: _peer?.language ?? '',
        replyToId: pending.replyToId,
      );
      Analytics.track(
        'message_sent',
        props: {'source': 'chat', 'type': 'text'},
      );
      if (_isGroup) _notifyGroup(body);
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.msgSent);
      // Le vrai message : relu tout de suite (la fin du fil suffit), sans
      // attendre que le flux temps réel le renvoie.
      final read = await _syncMessages();
      // Filet : le fil vient d'être relu APRÈS l'envoi, donc le vrai message
      // y est. Si la bulle n'a pas été reconnue (texte retouché en base), elle
      // ne doit pas rester à côté de lui en double.
      if (read && mounted && _outbox.contains(pending)) {
        setState(() {
          _outbox.remove(pending);
          _outboxKnown.remove(pending.id);
        });
      }
      // Premier message envoyé : « on te prévient quand on te répond ? ».
      if (!_isGroup && mounted) {
        unawaited(NotifEnableFlow.askAfterFirstMessage(context));
      }
    } catch (e) {
      HapticFeedback.vibrate();
      SwaycoSounds.play(SwSound.error);
      if (!mounted) return;
      setState(() {
        _error = AppStrings.t('chat_send_failed');
        _outbox.remove(pending);
        _outboxKnown.remove(pending.id);
        _replyTo ??= replyTarget;
        // Le texte revient dans le champ, devant ce qu'on a pu y taper depuis.
        final typed = _inputCtrl.text;
        final restored = typed.trim().isEmpty ? body : '$body\n$typed';
        _inputCtrl.value = TextEditingValue(
          text: restored,
          selection: TextSelection.collapsed(offset: restored.length),
        );
      });
    }
  }

  /// Pick an image from the gallery and send it as an image message.
  /// La petite feuille « Prendre une photo / Choisir dans la galerie ».
  /// Null = fermée sans choisir.
  Future<_MediaChoice?> _askPhotoSource() {
    Widget row(IconData icon, String label, _MediaChoice choice) => ListTile(
          leading: Icon(icon, color: SC.accentFg),
          title: Text(
            label,
            style: TextStyle(
              color: SC.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          onTap: () => Navigator.of(context).pop(choice),
        );
    return showModalBottomSheet<_MediaChoice>(
      context: context,
      backgroundColor: SC.menu,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              row(Icons.photo_camera_rounded, AppStrings.t('chat_photo_take'),
                  _MediaChoice.photoCamera),
              row(Icons.photo_library_rounded,
                  AppStrings.t('chat_photo_gallery'), _MediaChoice.photoGallery),
              row(Icons.videocam_rounded, AppStrings.t('chat_video_take'),
                  _MediaChoice.videoCamera),
              // Les GIF se choisissent ici, avec le « + » (plus de pastille
              // GIF à côté du champ).
              row(Icons.gif_box_rounded, 'GIF', _MediaChoice.gif),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sendImage() async {
    if (_myId.isEmpty || _sending) return;
    if (!isSupabaseReady) {
      setState(() => _error = AppStrings.t('chat_send_failed'));
      return;
    }
    // Appareil photo ou galerie, photo ou vidéo : on propose.
    final choice = await _askPhotoSource();
    if (choice == null || !mounted) return;
    if (choice == _MediaChoice.videoCamera) {
      await _filmAndSendVideo();
      return;
    }
    if (choice == _MediaChoice.gif) {
      await _sendGif();
      return;
    }
    final source = choice == _MediaChoice.photoCamera
        ? ImageSource.camera
        : ImageSource.gallery;
    final XFile? file;
    final Uint8List bytes;
    try {
      if (source == ImageSource.camera && !kIsWeb) {
        // Le web demande lui-même la permission à l'ouverture de la caméra.
        final cam = await Permission.camera.request();
        if (!cam.isGranted) {
          if (mounted) {
            setState(() => _error = AppStrings.t('verif_camera_denied'));
          }
          return;
        }
      }
      final picker = ImagePicker();
      if (source == ImageSource.gallery) {
        // La galerie ouvre TOUT : photos et vidéos ensemble. Une vidéo choisie
        // part comme telle, une photo attend dans le champ.
        file = await picker.pickMedia(
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 85,
        );
        if (file == null) return;
        final isVideo = (file.mimeType ?? '').startsWith('video/') ||
            isVideoUrl(file.name);
        if (isVideo) {
          await _sendVideoFile(file);
          return;
        }
      } else {
        file = await picker.pickImage(
          source: source,
          // Le selfie : caméra frontale d'abord.
          preferredCameraDevice: CameraDevice.front,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 85,
        );
        if (file == null) return;
      }
      bytes = await file.readAsBytes();
    } catch (e) {
      if (mounted) setState(() => _error = AppStrings.t('chat_gallery_denied'));
      return;
    }
    if (!mounted) return;
    // Rien ne part ici : la photo apparaît dans le champ, et c'est la flèche
    // d'envoi qui l'envoie (la croix l'enlève).
    setState(() {
      _pendingPhoto = bytes;
      _pendingPhotoPng = file!.name.toLowerCase().endsWith('.png');
      _error = null;
    });
  }

  /// Filme une vidéo avec la caméra (60 secondes au plus : l'appareil coupe) et
  /// l'envoie tout de suite.
  Future<void> _filmAndSendVideo() async {
    final XFile? file;
    try {
      if (!kIsWeb) {
        final cam = await Permission.camera.request();
        if (!cam.isGranted) {
          if (mounted) {
            setState(() => _error = AppStrings.t('verif_camera_denied'));
          }
          return;
        }
      }
      file = await ImagePicker().pickVideo(
        source: ImageSource.camera,
        maxDuration: const Duration(seconds: 60),
        preferredCameraDevice: CameraDevice.rear,
      );
      if (file == null) return;
    } catch (e) {
      if (mounted) setState(() => _error = AppStrings.t('chat_gallery_denied'));
      return;
    }
    await _sendVideoFile(file);
  }

  /// Envoie la vidéo [file] (filmée ou choisie dans la galerie). Contrairement à
  /// une photo, elle ne passe pas par le champ de texte : elle part tout de
  /// suite. 80 Mo au plus (au-delà, l'envoi pourrait planter l'appli : on le
  /// dit).
  Future<void> _sendVideoFile(XFile file) async {
    if (!mounted) return;
    final size = await file.length();
    if (size > ChatApi.maxVideoBytes) {
      if (mounted) setState(() => _error = AppStrings.t('chat_video_too_big'));
      return;
    }
    if (!mounted || !await _mayWrite() || !mounted) return;
    final lowerName = file.name.toLowerCase();
    final ext = lowerName.endsWith('.mov') ? 'mov' : 'mp4';
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final bytes = await file.readAsBytes();
      await ChatApi.sendVideo(
        conversationId: widget.conversationId,
        senderId: _myId,
        senderName: _myName.isEmpty ? 'Moi' : _myName,
        recipientId: widget.peerDeviceId,
        bytes: bytes,
        extension: ext,
        recipientLang: _peer?.language ?? '',
        replyToId: _replyTo?.id ?? '',
      );
      Analytics.track(
        'message_sent',
        props: {'source': 'chat', 'type': 'video'},
      );
      if (_isGroup) _notifyGroup(AppStrings.t('push_video'));
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.msgSent);
      if (mounted) setState(() => _replyTo = null);
      unawaited(_syncMessages());
    } catch (e) {
      HapticFeedback.vibrate();
      SwaycoSounds.play(SwSound.error);
      if (mounted) {
        setState(() => _error = AppStrings.t('chat_send_failed'));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Lance l'appel. Tous les appels démarrent caméra allumée, des deux côtés.
  void _startCall() {
    if (_peerBlockedMe) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('chat_blocked_by_peer'))),
      );
      return;
    }
    CallLauncher.startCall(
      context,
      peerDeviceId: widget.peerDeviceId,
      translation: widget.translation,
      startWithCamera: true,
      // Après la fermeture du pop-up, sinon le champ ne prend pas la main.
      onWriteInstead: () => WidgetsBinding.instance
          .addPostFrameCallback((_) => _focusComposer.value++),
    );
  }

  /// Choisit un GIF dans le catalogue Giphy et l'envoie. Rien n'est uploadé :
  /// le message porte l'URL Giphy, comme une image distante.
  Future<void> _sendGif() async {
    if (_myId.isEmpty || _sending) return;
    if (!isSupabaseReady) {
      setState(() => _error = AppStrings.t('chat_send_failed'));
      return;
    }
    final gif = await showGifPicker(context);
    if (gif == null || !mounted) return;
    if (!await _mayWrite() || !mounted) return;
    setState(() => _sending = true);
    try {
      await ChatApi.sendGif(
        conversationId: widget.conversationId,
        senderId: _myId,
        senderName: _myName.isEmpty ? 'Moi' : _myName,
        recipientId: widget.peerDeviceId,
        gifUrl: gif.sendUrl,
        recipientLang: _peer?.language ?? '',
        replyToId: _replyTo?.id ?? '',
      );
      Analytics.track(
        'message_sent',
        props: {'source': 'chat', 'type': 'gif'},
      );
      if (_isGroup) _notifyGroup(kGifLabel);
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.msgSent);
      if (mounted) setState(() => _replyTo = null);
    } catch (e) {
      HapticFeedback.vibrate();
      SwaycoSounds.play(SwSound.error);
      if (mounted) setState(() => _error = AppStrings.t('chat_send_failed'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Envoie le vocal que le composer vient d'enregistrer.
  Future<void> _sendVoice(VoiceRecording rec) async {
    if (_myId.isEmpty || _sending) return;
    if (!isSupabaseReady) {
      setState(() => _error = AppStrings.t('chat_send_failed'));
      return;
    }
    if (!await _mayWrite() || !mounted) return;
    setState(() => _sending = true);
    try {
      await ChatApi.sendVoice(
        conversationId: widget.conversationId,
        senderId: _myId,
        senderName: _myName.isEmpty ? 'Moi' : _myName,
        recipientId: widget.peerDeviceId,
        bytes: rec.bytes,
        durationMs: rec.durationMs,
        ext: rec.ext,
        contentType: rec.contentType,
        senderLang: _myLang,
        recipientLang: _peer?.language ?? '',
        replyToId: _replyTo?.id ?? '',
      );
      Analytics.track(
        'message_sent',
        props: {'source': 'chat', 'type': 'voice'},
      );
      if (_isGroup) _notifyGroup(AppStrings.t('voice_message'));
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.msgSent);
      if (mounted) setState(() => _replyTo = null);
    } catch (e) {
      HapticFeedback.vibrate();
      SwaycoSounds.play(SwSound.error);
      if (mounted) setState(() => _error = AppStrings.t('chat_send_failed'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // ── Quiz ─────────────────────────────────────────────────────────────────

  bool get _quizActive => _quiz?.active ?? false;

  /// La carte de la question en cours : la dernière carte du fil, tant que le
  /// quiz est actif. Null sinon.
  ChatMessage? get _activeQuizCard {
    final q = _quiz;
    if (q == null || !q.active) return null;
    for (final m in _messages.reversed) {
      if (m.isQuizQuestion && m.quizTheme == q.theme && m.quizIndex == q.index) {
        return m;
      }
    }
    return null;
  }

  /// Le bouton quiz : choisir un thème, puis la première question part.
  Future<void> _openQuiz() async {
    if (_sending || _quizBusy || _quizActive) return;
    final theme = await showQuizThemeSheet(context, _peerFirstName);
    if (theme == null || !mounted) return;
    await _startQuiz(theme);
  }

  Future<void> _startQuiz(String theme) async {
    if (_quizBusy) return;
    setState(() => _quizBusy = true);
    try {
      final q = await QuizApi.start(
        conversationId: widget.conversationId,
        theme: theme == 'surprise' ? '' : theme,
        peerId: widget.peerDeviceId,
        myName: _myName,
      );
      Analytics.track('quiz_started', props: {
        'theme': theme,
        'source': 'chat',
      });
      if (mounted && q != null) setState(() => _quiz = q);
      HapticFeedback.lightImpact();
      await _syncMessages();
    } catch (e) {
      debugPrint('quiz start failed: $e');
      if (mounted) setState(() => _error = AppStrings.t('chat_send_failed'));
    } finally {
      if (mounted) setState(() => _quizBusy = false);
    }
  }

  /// « Question suivante » : le SERVEUR choisit la question (ou clôt le quiz).
  Future<void> _quizNext() async {
    final q = _quiz;
    if (q == null || !q.active || _quizBusy) return;
    setState(() => _quizBusy = true);
    try {
      final next = await QuizApi.next(
        conversationId: widget.conversationId,
        from: q.index,
        peerId: widget.peerDeviceId,
        myName: _myName,
      );
      Analytics.track('quiz_next', props: {'theme': q.theme, 'from': q.index});
      if (mounted && next != null) setState(() => _quiz = next);
      HapticFeedback.lightImpact();
      await _syncMessages();
    } catch (e) {
      debugPrint('quiz next failed: $e');
      if (mounted) setState(() => _error = AppStrings.t('chat_send_failed'));
    } finally {
      if (mounted) setState(() => _quizBusy = false);
    }
  }

  /// Le « ⋯ » du bandeau : arrêter (avec confirmation) ou changer de thème.
  Future<void> _quizMenu() async {
    final choice = await showQuizMenu(context);
    if (choice == null || !mounted) return;
    if (choice == 'stop') {
      final stop = await showQuizStopDialog(context);
      if (!stop || !mounted) return;
      try {
        final s = await QuizApi.stop(
          conversationId: widget.conversationId,
          peerId: widget.peerDeviceId,
          myName: _myName,
        );
        Analytics.track('quiz_stopped', props: {'theme': _quiz?.theme ?? ''});
        if (mounted && s != null) setState(() => _quiz = s);
        await _syncMessages();
      } catch (e) {
        debugPrint('quiz stop failed: $e');
      }
    } else if (choice == 'change') {
      final theme = await showQuizThemeSheet(context, _peerFirstName);
      if (theme == null || !mounted) return;
      await _startQuiz(theme);
    }
  }

  /// Ce qui se pose sous le dernier message pendant un quiz : la pastille
  /// d'attente, ou le bouton « Question suivante » quand les deux ont répondu.
  Widget? _quizTail() {
    final q = _quiz;
    final card = _activeQuizCard;
    if (q == null || card == null) return null;
    var mine = false;
    var peer = false;
    for (final m in _messages) {
      if (!m.createdAt.isAfter(card.createdAt)) continue;
      if (m.isQuiz || m.isDeleted) continue;
      if (m.senderId == _myId) {
        mine = true;
      } else {
        peer = true;
      }
    }
    if (mine && peer) {
      return QuizNextButton(
        key: ValueKey('quiz-next-${q.index}'),
        label: AppStrings.t(q.isLast ? 'quiz_finish' : 'quiz_next'),
        busy: _quizBusy,
        onTap: _quizNext,
      );
    }
    if (mine) {
      return QuizWaitingPill(
        key: ValueKey('quiz-wait-${q.index}'),
        text: AppStrings.t('quiz_waiting', args: {'name': _peerFirstName}),
      );
    }
    if (!peer) {
      return QuizWaitingPill(
        key: ValueKey('quiz-nobody-${q.index}'),
        text: AppStrings.t('quiz_nobody'),
      );
    }
    // L'autre a répondu, pas moi : c'est à moi (il voit « En attente de … »).
    return QuizWaitingPill(
      key: ValueKey('quiz-turn-${q.index}'),
      text: AppStrings.t('quiz_your_turn'),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Le voile du cadenas couvre tout, champ de saisie compris.
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildThread(context),
        if (_threadLocked)
          ThreadLockVeil(
            // Tant qu'on ne sait pas : le flou seul, sans bouton.
            onOpen: _lockAnswer == true ? _unlockThread : null,
          ),
      ],
    );
  }

  Widget _buildThread(BuildContext context) {
    final peerClock = _peerClock;
    final safeTop = MediaQuery.paddingOf(context).top;
    // Conversation 1b : la liste occupe TOUT l'écran ; header et footer sont
    // des calques posés dessus, fondus dans le fond (façon Insta / Telegram).
    // La liste leur réserve juste la place de ne pas cacher un message au
    // repos — au défilement, les messages passent dessous et s'y dissolvent.
    // (La pastille « ES → FR » de la maquette a été retirée à la demande.)
    // Même langue des deux côtés : rien à traduire, donc pas d'îlot Traduction
    // (et la liste ne lui réserve plus sa hauteur). Langue du pair inconnue :
    // on le garde, comme avant.
    final peerPrimary =
        (_peer?.language ?? '').trim().split(RegExp(r'[-_]')).first.toLowerCase();
    final myPrimary = _myLang.trim().split(RegExp(r'[-_]')).first.toLowerCase();
    // Un groupe parle plusieurs langues : la pastille y est toujours posée.
    final showPill = _isGroup ||
        peerPrimary.isEmpty ||
        myPrimary.isEmpty ||
        peerPrimary != myPrimary;
    final pillH = showPill ? _TranslatePill.blockHeight : 0.0;
    final headerH = safeTop +
        _ThreadHeader.height +
        pillH +
        (_quizActive ? QuizBanner.height : 0) +
        (_error != null ? 40 : 0);
    return Scaffold(
      backgroundColor: _kThreadBg,
      // canPop:false coupe le glissement retour d'iOS (bord gauche → droite) :
      // ici on ne quitte qu'en balayant vers la gauche. Flèche, maybePop et
      // retour Android passent par onPopInvokedWithResult, qui ferme la page.
      body: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop();
        },
        child: GestureDetector(
          // Fermeture au doigt : la page suit le doigt vers la GAUCHE, n'importe
          // où ; au relacher elle part (assez loin ou lance) ou revient.
          onHorizontalDragStart: _closeDragStart,
          onHorizontalDragUpdate: _closeDragUpdate,
          onHorizontalDragEnd: (d) => _closeDragEnd(d.primaryVelocity ?? 0),
          onHorizontalDragCancel: () => _closeDragEnd(0),
          child: Stack(
            children: [
              // ── La liste, plein écran ─────────────────────────────────────
              // Un tap n'importe où ferme le clavier ; translucide pour que la
              // liste défile et que les bulles reçoivent leurs taps.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    _MessageBubble.dismissActivePicker();
                  },
                  child: _buildMessageList(topInset: headerH + 8),
                ),
              ),
              // ── Header : fond constant derrière le prénom et les boutons, puis
              //    un fondu doux de 40 px sous lui. Les boutons sont en verre. ──
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                // Le fond (et son fondu) garde la hauteur d'avant la 8c : la
                // pastille Traduction se pose DANS le fondu, elle n'allonge pas
                // la zone opaque.
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: headerH - pillH + _kChromeFade,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: _chromeGradient(
                            solid: headerH - pillH,
                            top: true,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                    padding: EdgeInsets.only(top: safeTop, bottom: _kChromeFade),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ThreadHeader(
                          title: _isGroup
                              ? (_g?.name ?? widget.title)
                              : widget.title,
                          // Groupe : photo du groupe + « 5 membres · 🇧🇷 🇪🇸 »,
                          // et ni appel ni ville.
                          groupAvatar: _isGroup
                              ? GroupAvatar(
                                  members: [
                                    for (final m in (_g?.members ?? const <GroupMember>[]))
                                      if (_members[m.userId] != null)
                                        _members[m.userId]!,
                                  ],
                                  photoUrl: _g?.photoUrl ?? '',
                                  size: 44,
                                )
                              : null,
                          subtitle: _isGroup ? _groupSubtitle() : null,
                          trailing: _isGroup
                              ? LiquidGlassButton(
                                  icon: Icons.person_add_alt_1_rounded,
                                  sfSymbol: 'person.badge.plus',
                                  size: 44,
                                  iconSize: 21,
                                  semanticLabel: AppStrings.t('group_add'),
                                  onTap: _addGroupMembers,
                                )
                              : null,
                          peer: _peer,
                          clock: _isGroup ? null : peerClock,
                          place: (_peer?.city.trim().isNotEmpty ?? false)
                              ? _peer!.city
                              : (_peer?.country ?? ''),
                          blockedByPeer: _peerBlockedMe,
                          onCall: _isGroup ? null : _startCall,
                          onViewProfile: _isGroup
                              ? _openGroupInfo
                              : () => Navigator.of(context).push<void>(
                                    MaterialPageRoute<void>(
                                      builder: (_) => ProfileScreen(
                                          userId: widget.peerDeviceId),
                                    ),
                                  ),
                          peerBlocked: _peerBlocked,
                          onToggleBlock: _toggleBlockPeer,
                          onReport: _reportPeer,
                        ),
                        // Quiz en cours : « Quiz Voyage · Question 2 sur 5 » et
                        // son ⋯ (arrêter / changer de thème).
                        if (_quizActive)
                          QuizBanner(state: _quiz!, onMenu: _quizMenu),
                        // Le réglage de traduction : sous l'en-tête, plus dans
                        // la barre d'écriture (maquette 8c).
                        if (showPill)
                          _TranslatePill(
                            active: _autoTranslate,
                            fromLang: _peer?.language ?? '',
                            toLang: _myLang,
                            onTap: _toggleAutoTranslate,
                          ),
                        if (_error != null) _ErrorBanner(message: _error!),
                      ],
                    ),
                  ),
                  ],
                ),
              ),
              // ── Footer : fondu haut derrière la barre. Transparent en haut, fond
              //    PLEIN à 66 % de la hauteur : les bulles s'effacent avant
              //    d'arriver au champ, rien ne transparaît derrière lui. ──────
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Container(
                    height: _kFooterFade +
                        MediaQuery.paddingOf(context).bottom * 0.4,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [_kThreadBg.withValues(alpha: 0), _kThreadBg],
                        stops: const [0, 0.66],
                      ),
                    ),
                  ),
                ),
              ),
              // Composer en verre posé SUR la conversation.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _peerBlockedMe
                    ? _BlockedComposerNotice(
                        name: _peer?.displayName.isNotEmpty == true
                            ? _peer!.displayName
                            : widget.title,
                        onReport: _reportPeer,
                        onDelete: _deleteConversation,
                      )
                    : _showSpecialRequest
                    ? _SpecialRequestBlock(
                        name: (_peer?.displayName.isNotEmpty == true
                                ? _peer!.displayName
                                : widget.title)
                            .trim()
                            .split(RegExp(r'\s+'))
                            .first,
                        busy: _specialBusy,
                        onAccept: _acceptSpecial,
                        onRefuse: _refuseSpecial,
                      )
                    // Sa hauteur réelle porte la bulle « écrit… ».
                    : CompositedTransformTarget(
                        link: _composerLink,
                        child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Composer(
                            focusSignal: _focusComposer,
                            controller: _inputCtrl,
                            sending: _sending,
                            onSend: _send,
                            onSendImage: _sendImage,
                            photo: _pendingPhoto,
                            onClearPhoto: () =>
                                setState(() => _pendingPhoto = null),
                            onSendGif: _sendGif,
                            onQuiz: _isGroup ? null : _openQuiz,
                            hintOverride:
                                _isGroup ? AppStrings.t('group_write_hint') : '',
                            quizActive: _quizActive || _quizBusy,
                            onSendVoice: _sendVoice,
                            autoTranslate: _autoTranslate,
                            onTypingChanged: (t) {
                              _typing?.setTyping(t);
                              if (!_isGroup) {
                                ActivitySignal.setTyping(t);
                              }
                            },
                            myLang: _myLang,
                            peerLang: _peer?.language ?? '',
                            peerFirstName: _isGroup ? '' : _peerFirstName,
                            replyTo: _replyTo,
                            replyLabel: _replyTo == null
                                ? ''
                                : (_replyTo!.senderId == _myId
                                    ? AppStrings.t('chat_reply_self')
                                        .toUpperCase()
                                    : AppStrings.t(
                                        'chat_reply_to',
                                        args: {
                                          'name': (_isGroup
                                                  ? _memberFirst(
                                                      _replyTo!.senderId,
                                                      fallback:
                                                          _replyTo!.senderName,
                                                    )
                                                  : _peerFirstName)
                                              .toUpperCase(),
                                        },
                                      ).toUpperCase()),
                            replyPreview:
                                _replyTo == null ? '' : _quoteText(_replyTo!),
                            onCancelReply: _cancelReply,
                            editing: _editing,
                            onCancelEdit: _cancelEdit,
                          ),
                        ],
                      ),
                      ),
              ),
              // L'autre écrit : juste au-dessus du champ, à gauche.
              Positioned(
                left: 0,
                top: 0,
                child: CompositedTransformFollower(
                  link: _composerLink,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.topLeft,
                  followerAnchor: Alignment.bottomLeft,
                  offset: const Offset(14, -8),
                  child: IgnorePointer(
                    child: AnimatedSwitcher(
                      duration: Duration.zero,
                      reverseDuration: const Duration(milliseconds: 160),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.bottomLeft,
                        children: [...previous, ?current],
                      ),
                      child: _peerTyping
                          ? const _TypingBubble()
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: _ActivationWaveOverlay(animation: _activationWave),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Long-press one of my own messages → confirm, then delete it (an
  /// "unsend" — the row is removed for both sides). Removed optimistically;
  /// the realtime stream confirms it.
  Future<void> _deleteMessage(ChatMessage m) async {
    final ok = await showSwaycoConfirm(
      context: context,
      title: AppStrings.t('delete_message'),
      body: AppStrings.t('delete_message_body'),
      confirmLabel: AppStrings.t('delete'),
    );
    if (ok != true) return;
    _MessageBubble.dismissActivePicker();
    try {
      await ChatApi.deleteMessage(m.id);
      if (!mounted) return;
      // Le message ne disparaît plus : il devient une trace « supprimé », pour
      // moi et pour le pair (le contenu, lui, est vraiment effacé en base).
      setState(() {
        _messages = [
          for (final x in _messages)
            x.id == m.id
                ? x.copyWith(deletedAt: DateTime.now(), clearMedia: true)
                : x,
        ];
        final next = Map<String, List<MessageReaction>>.from(
          _reactionsByMessage,
        );
        next.remove(m.id);
        _reactionsByMessage = next;
        if (_replyTo?.id == m.id) _replyTo = null;
        if (_editing?.id == m.id) {
          _editing = null;
          _inputCtrl.clear();
        }
      });
      HapticFeedback.lightImpact();
      SwaycoSounds.play(SwSound.deleted);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  /// Apply [emoji] to [m]. Same emoji again removes it. Optimistic so the
  /// chip lands before the round-trip; the realtime stream is the source
  /// of truth afterwards.
  Future<void> _react(ChatMessage m, String emoji) async {
    if (_myId.isEmpty || m.id.isEmpty) return;
    String? current;
    final existing = _reactionsByMessage[m.id];
    if (existing != null) {
      for (final r in existing) {
        if (r.userId == _myId) {
          current = r.emoji;
          break;
        }
      }
    }
    final next = nextReactionEmoji(current: current, tapped: emoji);
    if (next != null) SwaycoSounds.play(SwSound.reaction);
    setState(() {
      final list = [
        ...?_reactionsByMessage[m.id]?.where((r) => r.userId != _myId),
      ];
      if (next != null) {
        list.add(MessageReaction(
          id: 'local-${m.id}-$_myId',
          messageId: m.id,
          conversationId: m.conversationId,
          userId: _myId,
          userName: _myName,
          messageAuthorId: m.senderId,
          emoji: next,
          createdAt: DateTime.now(),
        ));
      }
      _reactionsByMessage = {
        ..._reactionsByMessage,
        m.id: list,
      };
    });
    try {
      await MessageReactions.set(
        messageId: m.id,
        conversationId: m.conversationId.isNotEmpty
            ? m.conversationId
            : widget.conversationId,
        userId: _myId,
        userName: _myName.isEmpty ? 'Moi' : _myName,
        messageAuthorId: m.senderId,
        emoji: emoji,
        currentEmoji: current,
        authorLang: m.senderId == _myId ? _myLang : (_peer?.language ?? ''),
      );
    } catch (e) {
      debugPrint('react failed: $e');
      final rows = await MessageReactions.fetchForConversation(
        widget.conversationId,
      );
      if (!mounted) return;
      setState(() => _reactionsByMessage = reactionsByMessage(rows));
    }
  }

  Widget _buildMessageList({required double topInset}) {
    // (Une bulle posée à l'envoi compte : le tout premier message d'un fil
    // s'affiche dans la liste, pas derrière l'écran « dites bonjour ».)
    if (_messages.isEmpty && _outbox.isEmpty) {
      // Still loading: nothing rather than a "no messages" flash.
      if (!_messagesLoaded) return const SizedBox.shrink();
      // Groupe vide : juste « Tu as créé le groupe », pas l'écran d'accueil d'un
      // premier échange à deux.
      if (_isGroup) {
        return Padding(
          padding: EdgeInsets.only(top: topInset + 12),
          child: Align(
            alignment: Alignment.topCenter,
            child: _GroupSystemLine(text: _groupCreatedLine()),
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.only(
          top: topInset,
          bottom: 96 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Stack(
          children: [
            Align(
              // Remonté : photo et phrase au tiers haut, plus au centre.
              alignment: const Alignment(0, -0.55),
              child: SingleChildScrollView(
                child: _EmptyThread(
                  peerName: widget.title,
                  photoUrl: (_peer?.avatarUrl.isNotEmpty ?? false)
                      ? _peer!.avatarUrl
                      : (_peer?.fallbackPhotoUrl ?? ''),
                  peerLang: _peer?.language ?? '',
                  myLang: _myLang,
                  verified: _peer?.isVerified ?? false,
                ),
              ),
            ),
          ],
        ),
      );
    }
    // Flat list of day separators + bubbles. A separator opens every calendar
    // day so a long thread reads as "MERCREDI / JEUDI / …" instead of one
    // unbroken scroll of timestamps.
    final items = <_ThreadListItem>[];
    if (_isGroup) items.add(_ThreadListItem.system(_groupCreatedLine()));
    DateTime? lastDay;
    // Ce que le serveur a dit, puis mes messages partis mais pas encore
    // confirmés (toujours les derniers : ils viennent d'être écrits).
    for (final m in [..._messages, ..._outbox]) {
      final day = DateTime(m.createdAt.year, m.createdAt.month, m.createdAt.day);
      if (lastDay == null || day != lastDay) {
        items.add(_ThreadListItem.day(day));
        lastDay = day;
      }
      if (m.isGroupLeft) {
        // « Lucas a quitté le groupe » : une ligne système, pas une bulle.
        final first = m.senderName.trim().split(RegExp(r'\s+')).first;
        items.add(_ThreadListItem.system(
          AppStrings.t('group_member_left', args: {'name': first}),
          left: true,
        ));
        continue;
      }
      items.add(_ThreadListItem.message(m));
    }
    // Les messages déjà là à l'ouverture ne s'animent pas (une seule fois).
    if (_messagesLoaded) {
      _entrance.prime([for (final m in _messages) m.id]);
    }

    // Le DERNIER de mes messages que le pair a ouvert : c'est sous celui-là,
    // et lui seul, que « Lu » se pose. Un accusé par bulle ferait une colonne
    // de « Lu » qui ne dit rien de plus — ce qu'on veut savoir, c'est jusqu'où
    // il est allé.
    final readAt = _peerLastRead;
    String? lastReadMineId;
    if (readAt != null) {
      for (final m in _messages) {
        if (m.senderId != _myId) continue;
        if (m.createdAt.isAfter(readAt)) continue;
        lastReadMineId = m.id;
      }
    }

    // La barre de réactions rapides (😂 ❤️ 🔥 👍 +) ne se pose que sous le
    // DERNIER message du pair, et seulement s'il est le dernier du fil et que
    // je n'y ai pas encore réagi : c'est une invitation à répondre, pas un
    // décor à répéter sous chaque bulle.
    String? quickReactId;
    // (Pas dans un groupe : la rangée de réactions rapides y est trop envahissante.
    // On réagit toujours par un appui long sur la bulle.)
    if (!_isGroup &&
        _outbox.isEmpty &&
        _messages.isNotEmpty &&
        _messages.last.senderId != _myId) {
      final last = _messages.last;
      final reacted = (_reactionsByMessage[last.id] ?? const [])
          .any((r) => r.userId == _myId);
      if (!reacted && !last.isDeleted && !last.isQuiz && last.id.isNotEmpty) {
        quickReactId = last.id;
      }
    }

    // Le quiz en cours : la carte active (contour qui tourne) et ce qui se pose
    // sous le dernier message.
    final activeQuizCardId = _activeQuizCard?.id;
    final quizTail = _quizTail();

    // Local TTS is local — no cloud cost, available to all tiers.
    //
    // reverse: true — the list's resting position (scroll offset 0) IS the
    // newest message, by construction, with no estimation or post-layout
    // scroll needed. A non-reversed list had to guess maxScrollExtent to
    // jump there instead, and that guess is an *extrapolation* from
    // whichever few items a lazy sliver has actually built (bubbles vary a
    // lot in height — text vs. image) — wrong on a long history, and no
    // more accurate on a later frame since nothing between has actually
    // been measured. `items` stays built oldest→newest exactly as before;
    // only the read direction is inverted here, at the last possible step.
    return ListView.builder(
      controller: _scrollCtrl,
      reverse: true,
      // Haut : la place du header en calque. Bas : celle du composer.
      padding: EdgeInsets.fromLTRB(
        12,
        topInset,
        12,
        // Quand l'autre écrit, la place de la bulle flottante reste libre.
        96 +
            (_peerTyping ? 50 : 0) +
            MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: items.length + (quizTail != null ? 1 : 0),
      itemBuilder: (ctx, index) {
        var i = index;
        // Sous le dernier message : la pastille d'attente / « Question suivante ».
        if (quizTail != null) {
          if (i == 0) return quizTail;
          i -= 1;
        }
        final item = items[items.length - 1 - i];
        if (item.system != null) {
          return _GroupSystemLine(text: item.system!, left: item.left);
        }
        if (item.isDay) {
          return _DaySeparator(day: item.day!);
        }
        final m = item.message!;
        final mine = m.senderId == _myId;
        // Un ancien message qu'on remonte lire : traduit à son affichage.
        if (_autoTranslate && !_translations.containsKey(_tKey(m))) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _maybeFetchTranslation(m);
          });
        }
        // Le quiz : une carte question, ou une ligne « arrêté / terminé ».
        if (m.isQuizQuestion) {
          return QuizQuestionCard(
            key: ValueKey('quiz-card-${m.id}'),
            theme: m.quizTheme,
            index: m.quizIndex,
            questionId: m.quizQuestionId,
            active: m.id == activeQuizCardId,
          );
        }
        if (m.isQuizSystem) {
          if (m.body == 'quiz_done') {
            return QuizSystemLine(
              key: ValueKey('quiz-sys-${m.id}'),
              text: AppStrings.t('quiz_done'),
              icon: Icons.flag_rounded,
            );
          }
          return QuizSystemLine(
            key: ValueKey('quiz-sys-${m.id}'),
            text: m.quizStoppedBy == _myId
                ? AppStrings.t('quiz_stopped_me')
                : AppStrings.t(
                    'quiz_stopped_peer',
                    args: {'name': _peerFirstName},
                  ),
          );
        }
        final display = _displayBodyFor(m);
        // Une carte spéciale reçue a ses propres boutons : on n'y répond pas.
        // Un message supprimé n'est plus une cible : ni réponse, ni menu.
        final replyable = !(m.isSpecial && !mine) && !m.isDeleted;
        // Groupe : le prénom + drapeau de l'auteur au-dessus de la première
        // bulle d'une série du même auteur.
        final authorFirst = _isGroup
            ? _memberFirst(m.senderId, fallback: m.senderName)
            : _peerFirstName;
        var showAuthor = false;
        if (_isGroup && !mine && !m.isDeleted) {
          final at = _messages.indexWhere((x) => x.id == m.id);
          showAuthor = at <= 0 || _messages[at - 1].senderId != m.senderId;
        }
        final authorFlag = showAuthor
            ? (countryFlagFor(_members[m.senderId]?.country ?? '') ?? '')
            : '';
        // Le message cité : dans la fenêtre chargée, sinon lu une fois.
        ChatMessage? quoted;
        var quotedMissing = false;
        if (m.replyToId.isNotEmpty) {
          quoted = _messageById(m.replyToId);
          if (quoted == null) {
            if (_quoteCache.containsKey(m.replyToId)) {
              quoted = _quoteCache[m.replyToId];
              quotedMissing = quoted == null;
            } else {
              _loadQuote(m.replyToId);
            }
          }
          // Le message cité a été supprimé depuis : « Message supprimé », et
          // toucher la citation ne mène plus nulle part.
          if (quoted?.isDeleted == true) quotedMissing = true;
        }
        final bubble = _MessageBubble(
          onReply: replyable ? () => _startReply(m, via: 'menu') : null,
          onEdit: _canEdit(m) ? () => _startEdit(m) : null,
          onReport: mine || _isGroup ? null : _reportPeer,
          quoted: quoted,
          quotedMissing: quotedMissing,
          quotedName: quoted == null ? '' : _quoteAuthor(quoted),
          quotedText: quoted == null ? '' : _quoteText(quoted),
          onTapQuote: quoted == null || quotedMissing
              ? null
              : () => _scrollToMessage(quoted!.id),
          flash: m.id == _flashId,
          message: m,
          mine: mine,
          displayBody: display,
          // Reçu ET réellement réécrit par la traduction : la bulle le dit
          // (« traduit · voir l'original ») et peut montrer l'original.
          translated: !mine &&
              display.trim().isNotEmpty &&
              display.trim() != m.body.trim(),
          showQuickReactions: m.id == quickReactId,
          translating: _translatingIds.contains(_tKey(m)),
          reactions: _reactionsByMessage[m.id] ?? const [],
          myId: _myId,
          onReact: (emoji) => _react(m, emoji),
          onLongPressDelete: mine ? () => _deleteMessage(m) : null,
          // « 14:35 · lu » sous le dernier de mes messages que le pair a lus.
          read: m.id == lastReadMineId,
        );
        // Pas encore confirmé par le serveur : la bulle est là, atténuée, et ne
        // répond à aucun geste — on ne réagit pas à (ni ne modifie, ni ne
        // supprime) un message qui n'a pas encore d'identifiant en base.
        if (m.id.startsWith(kLocalMessagePrefix)) {
          return IgnorePointer(
            key: ValueKey(m.id),
            child: Opacity(
              opacity: 0.6,
              child: MessageEntrance(
                mine: true,
                animate: _entrance.take(m.id),
                child: bubble,
              ),
            ),
          );
        }
        return KeyedSubtree(
          key: _msgKeys.putIfAbsent(m.id, GlobalKey.new),
          child: MessageEntrance(
            key: ValueKey(m.id),
            mine: mine,
            animate: _entrance.take(m.id),
            // Normal → supprimé : un fondu de 220 ms plutôt qu'un changement sec
            // (le premier affichage d'une trace déjà là ne s'anime pas).
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SizeTransition(
                  sizeFactor: anim,
                  axisAlignment: -1,
                  child: child,
                ),
              ),
              child: m.isDeleted
                  ? DeletedBubble(
                      key: const ValueKey('deleted'),
                      mine: mine,
                      text: mine
                          ? AppStrings.t('msg_deleted_mine')
                          : (authorFirst.isEmpty
                              ? AppStrings.t('msg_deleted_peer_anon')
                              : AppStrings.t(
                                  'msg_deleted_peer',
                                  args: {'name': authorFirst},
                                )),
                      time: '${m.createdAt.hour.toString().padLeft(2, '0')}:'
                          '${m.createdAt.minute.toString().padLeft(2, '0')}',
                    )
                  : SwipeToReply(
                      key: const ValueKey('live'),
                      enabled: replyable,
                      onReply: () => _startReply(m, via: 'swipe'),
                      child: showAuthor || (_isGroup && !mine)
                          ? Row(
                              // En haut : sous la bulle il y a l'heure, « traduit »
                              // et les réactions rapides — la photo reste à côté
                              // de la bulle, pas tout en bas de la colonne.
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // La photo de l'auteur, à gauche de sa bulle.
                                Padding(
                                  padding: EdgeInsets.only(
                                    right: 8,
                                    top: showAuthor ? 26 : 2,
                                  ),
                                  child: GroupAvatar(
                                    members: [
                                      if (_members[m.senderId] != null)
                                        _members[m.senderId]!,
                                    ],
                                    size: 32,
                                  ),
                                ),
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (showAuthor)
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              6, 8, 14, 3),
                                          child: Text(
                                            '$authorFirst $authorFlag'.trim(),
                                            style: TextStyle(
                                              color: _authorColor(m.senderId),
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      bubble,
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : bubble,
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// Copier une PARTIE d'un message, sans viser avec le doigt : le texte est
/// découpé en mots que l'on touche — un premier toucher pose le début, un
/// second le bout, et tout ce qui est entre les deux est sélectionné. Le bouton
/// copie la sélection (ou tout le message si rien n'est choisi).
class _SelectTextSheet extends StatefulWidget {
  const _SelectTextSheet({required this.text});

  final String text;

  @override
  State<_SelectTextSheet> createState() => _SelectTextSheetState();
}

class _SelectTextSheetState extends State<_SelectTextSheet> {
  late final List<String> _words =
      widget.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  int? _anchor;
  int? _from;
  int? _to;

  void _tap(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_anchor == null || (_from != null && _to != null && _anchor == null)) {
        _anchor = i;
        _from = i;
        _to = i;
      } else {
        _from = i < _anchor! ? i : _anchor;
        _to = i > _anchor! ? i : _anchor;
        _anchor = null; // le suivant repart d'un nouveau début
      }
    });
  }

  bool _inRange(int i) => _from != null && _to != null && i >= _from! && i <= _to!;

  Future<void> _copy() async {
    final picked = (_from != null && _to != null)
        ? _words.sublist(_from!, _to! + 1).join(' ')
        : widget.text;
    await Clipboard.setData(ClipboardData(text: picked));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(AppStrings.t('chat_copied')),
        duration: const Duration(milliseconds: 1400),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.t('chat_select_hint'),
                style: TextStyle(color: SC.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < _words.length; i++)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _tap(i),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: _inRange(i)
                                  ? const Color(0xFFF4FF1F)
                                  : SC.fg.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Text(
                              _words[i],
                              style: TextStyle(
                                color: _inRange(i)
                                    ? const Color(0xFF04123A)
                                    : SC.textPrimary,
                                fontSize: 17,
                                height: 1.25,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              GestureDetector(
                onTap: _copy,
                child: Container(
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF4FF1F),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    AppStrings.t('chat_copy'),
                    style: const TextStyle(
                      color: Color(0xFF04123A),
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// « Tu as créé le groupe » : une ligne mono centrée, au tout début du fil.
class _GroupSystemLine extends StatelessWidget {
  const _GroupSystemLine({required this.text, this.left = false});

  final String text;

  /// Vrai pour « X a quitté le groupe » : pastille avec l'icône de sortie.
  final bool left;

  @override
  Widget build(BuildContext context) {
    if (left) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.logout_rounded,
                    size: 16, color: SC.fg.withValues(alpha: 0.65)),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    text,
                    style: TextStyle(
                      color: SC.fg.withValues(alpha: 0.65),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Text(
          text,
          style: GoogleFonts.ibmPlexMono(
            color: SC.fg.withValues(alpha: 0.5),
            fontSize: 11.5,
          ),
        ),
      ),
    );
  }
}

/// One row of the thread list: either a day label or a message bubble.
class _ThreadListItem {
  const _ThreadListItem._({this.day, this.message, this.system, this.left = false});

  factory _ThreadListItem.day(DateTime day) => _ThreadListItem._(day: day);
  factory _ThreadListItem.message(ChatMessage m) =>
      _ThreadListItem._(message: m);

  /// Une ligne système centrée (« Tu as créé le groupe »).
  factory _ThreadListItem.system(String text, {bool left = false}) =>
      _ThreadListItem._(system: text, left: left);

  final bool left;
  final DateTime? day;
  final ChatMessage? message;
  final String? system;

  bool get isDay => day != null;
}

/// Hairline — JOUR — hairline. Marks the start of a calendar day in the
/// thread, matching the Messages list's mono section-label feel.
class _DaySeparator extends StatelessWidget {
  const _DaySeparator({required this.day});

  final DateTime day;

  static const _hairline = Color(0x1AFFFFFF);
  static const _label = TextStyle(
    fontFamily: 'monospace',
    fontSize: 11,
    fontWeight: FontWeight.w500,
    letterSpacing: 1,
    color: Color(0x73F5F7FF),
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
      child: Row(
        children: [
          const Expanded(child: Divider(height: 1, thickness: 1, color: _hairline)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(_labelFor(day).toUpperCase(), style: _label),
          ),
          const Expanded(child: Divider(height: 1, thickness: 1, color: _hairline)),
        ],
      ),
    );
  }

  /// Today / yesterday when recent; full weekday within the last week;
  /// otherwise a short numeric date so old threads stay scannable.
  static String _labelFor(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    if (day == today) return AppStrings.t('chat_day_today');
    if (day == yesterday) return AppStrings.t('chat_day_yesterday');
    final daysAgo = today.difference(day).inDays;
    if (daysAgo >= 0 && daysAgo < 7) {
      const keys = [
        'weekday_mon',
        'weekday_tue',
        'weekday_wed',
        'weekday_thu',
        'weekday_fri',
        'weekday_sat',
        'weekday_sun',
      ];
      return AppStrings.t(keys[(day.weekday - 1).clamp(0, 6)]);
    }
    final d = day.day.toString().padLeft(2, '0');
    final mo = day.month.toString().padLeft(2, '0');
    return '$d/$mo/${day.year}';
  }
}

class _ThreadHeader extends StatelessWidget {
  const _ThreadHeader({
    required this.title,
    required this.peer,
    required this.onCall,
    required this.onViewProfile,
    this.clock,
    this.place = '',
    this.peerBlocked = false,
    this.blockedByPeer = false,
    this.onToggleBlock,
    this.onReport,
    this.groupAvatar,
    this.subtitle,
    this.trailing,
  });

  /// Bouton à droite quand il n'y a pas d'appel (groupe : « ajouter »).
  final Widget? trailing;
  final String title;
  final RemoteProfile? peer;

  /// Page d'un groupe : sa photo à la place de celle du pair, et une ligne
  /// « 5 membres · 🇧🇷 🇪🇸 » à la place de l'heure locale. Pas de bouton d'appel.
  final Widget? groupAvatar;
  final String? subtitle;

  /// Local time at the peer's place — rendered as an orange line under the
  /// first name (not a floating pill over the messages).
  final PeerLocalTime? clock;

  /// City label shown next to the clock (empty = time alone).
  final String place;

  /// True when the peer has blocked ME — greys out the call button.
  final bool blockedByPeer;

  /// Téléphone : lance l'appel, caméra allumée des deux côtés. Null (groupe) :
  /// pas de bouton.
  final VoidCallback? onCall;

  final VoidCallback onViewProfile;

  // Block / report are no longer surfaced in the header (the ⋮ menu was
  // removed in favour of the phone + camera buttons) — they remain reachable
  // from the peer's profile. Kept as optional params so the wiring survives.
  final bool peerBlocked;
  final VoidCallback? onToggleBlock;
  final VoidCallback? onReport;

  /// True when the peer was active in the last 2 minutes, hasn't
  /// hidden their online state, AND the local user hasn't opted out
  /// of presence (reciprocal rule).
  bool get _peerOnline {
    final p = peer;
    return p != null && isPeerOnline(p);
  }

  /// Hauteur du header sous la safe area (boutons 44 + 8 dessus/dessous).
  static const double height = 60;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Padding(
        // Header transparent (1b) : seuls les boutons ronds portent le verre.
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            // Apple Liquid Glass (natif iOS 26+, verre flouté ailleurs) sur
            // les trois boutons de l'en-tête.
            LiquidGlassButton(
              icon: Icons.arrow_back_rounded,
              sfSymbol: 'arrow.left',
              size: 44,
              iconSize: 20,
              semanticLabel: MaterialLocalizations.of(context).backButtonTooltip,
              onTap: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 10),
            // PDP (sans contour) + point en ligne — tap = profil du pair.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onViewProfile,
              child: groupAvatar ?? Stack(
                clipBehavior: Clip.none,
                children: [
                  ProfileAvatar(
                    displayName: title,
                    avatarUrl: peer?.avatarUrl,
                    fallbackUrl: peer?.fallbackPhotoUrl,
                    size: 44,
                    popular: (peer?.isPro ?? false) || (peer?.isPlus ?? false),
                    // Le drapeau du pays, à la place de la pastille certifiée.
                    flagIso: profileFlagIso(
                      country: peer?.country ?? '',
                      language: peer?.language ?? '',
                    ),
                  ),
                  // En haut à droite : le coin du bas est à la pastille.
                  if (_peerOnline)
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: SC.online,
                          shape: BoxShape.circle,
                          border: Border.all(color: SC.bgDeep, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            // Middle zone: peer name + local-time, left-aligned. Le swaycø
            // centré a été retiré — la bande d'en-tête ne porte plus que le
            // pair. Plus de logo à contourner, donc plus de largeur bornée :
            // le nom et la ville disposent de toute la bande jusqu'aux boutons
            // d'appel et n'ellipsent que s'ils la remplissent vraiment.
            Expanded(
              child: Builder(
                builder: (context) {
                  // Ombre de texte : le prénom reste lisible quand les
                  // messages passent sous le header transparent.
                  final nameStyle = popupDisplay(
                    fontSize: 16,
                    letterSpacing: -0.3,
                    color: SC.fg,
                  ).copyWith(
                    shadows: const [
                      Shadow(color: Color(0x99000000), blurRadius: 8),
                    ],
                  );
                  // Local copy so the null check promotes (field `clock` cannot).
                  final peerClock = clock;
                  // Le drapeau n'est plus à côté du nom : il est sur la photo.
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onViewProfile,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: nameStyle,
                              ),
                            ),
                          ],
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty)
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: SC.fg.withValues(alpha: 0.65),
                              fontSize: 12.5,
                            ),
                          ),
                        if (peerClock != null)
                          _PeerClockLine(
                            clock: peerClock,
                            place: place,
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            // Un seul bouton d'appel (le téléphone), caméra allumée des deux
            // côtés.
            //
            // Bloqué par le pair, il cesse d'être un bouton : plus de verre,
            // plus de rebond, plus rien à toucher — il ne reste que l'icône en
            // creux. Un bouton grisé se presse quand même ; une icône nue, non.
            // Ce qu'on peut encore faire est en bas.
            if (onCall == null)
              trailing ?? const SizedBox.shrink()
            else if (blockedByPeer)
              const _DeadCallIcon(icon: Icons.phone_rounded)
            else
              LiquidGlassButton(
                icon: Icons.phone_rounded,
                sfSymbol: 'phone.fill',
                size: 44,
                iconSize: 19,
                semanticLabel: 'Call',
                onTap: onCall!,
              ),
          ],
        ),
      ),
    );
  }
}

/// L'icône d'appel quand elle n'appelle plus : même gabarit que le bouton en
/// verre qu'elle remplace, pour que l'en-tête ne bouge pas d'un pixel — mais
/// sans fond, sans bord et sans geste. Elle dit ce qui existait ici, pas ce
/// qu'on peut faire.
class _DeadCallIcon extends StatelessWidget {
  const _DeadCallIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Icon(icon, size: 21, color: SC.fg.withValues(alpha: 0.32)),
    );
  }
}

/// Orange subtitle under the peer's first name: local time, sun/moon, city.
/// Plain text — no pill / glass island over the conversation.
class _PeerClockLine extends StatelessWidget {
  const _PeerClockLine({required this.clock, required this.place});

  final PeerLocalTime clock;

  /// The peer's city (their country when no city is set); empty = time alone.
  final String place;

  static const _orange = Color(0xFFFF9F43);

  @override
  Widget build(BuildContext context) {
    const textStyle = TextStyle(
      color: _orange,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      height: 1.15,
    );
    final city = place.trim();

    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Row(
        // Fill the constrained parent so [Expanded] can ellipsize the city
        // instead of painting past swaycø in the header Stack.
        children: [
          Text(
            clock.hhmm,
            style: textStyle.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            clock.isDay ? Icons.wb_sunny_rounded : Icons.nightlight_round,
            size: 12,
            color: _orange,
          ),
          if (city.isNotEmpty) ...[
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                city.toUpperCase(),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: textStyle.copyWith(letterSpacing: 0.3),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MessageBubble extends StatefulWidget {
  const _MessageBubble({
    required this.message,
    required this.mine,
    required this.displayBody,
    required this.translating,
    required this.reactions,
    required this.myId,
    required this.onReact,
    this.onLongPressDelete,
    this.translated = false,
    this.showQuickReactions = false,
    this.read = false,
    this.onReply,
    this.onEdit,
    this.onReport,
    this.quoted,
    this.quotedMissing = false,
    this.quotedName = '',
    this.quotedText = '',
    this.onTapQuote,
    this.flash = false,
  });
  final ChatMessage message;
  final bool mine;

  /// « Répondre » du menu de l'appui long (null = pas de réponse possible, ex.
  /// une carte spéciale reçue).
  final VoidCallback? onReply;

  /// « Modifier » du menu : mes messages texte récents seulement.
  final VoidCallback? onEdit;

  /// « Signaler » du menu — messages REÇUS seulement.
  final VoidCallback? onReport;

  /// Le message que celui-ci cite, déjà résolu. Null + [quotedMissing] faux =
  /// encore en chargement ; [quotedMissing] vrai = « Message supprimé ».
  final ChatMessage? quoted;
  final bool quotedMissing;
  final String quotedName;
  final String quotedText;

  /// Toucher la citation : remonter à l'original.
  final VoidCallback? onTapQuote;

  /// Halo de 900 ms après un saut vers cette bulle.
  final bool flash;

  /// Mine and the last one the peer has read: « 14:35 · lu » under it.
  final bool read;

  /// Reçu et réécrit par la traduction auto : la bulle affiche « traduit ·
  /// voir l'original » et peut basculer sur le texte d'origine.
  final bool translated;

  /// La barre 😂 ❤️ 🔥 👍 + sous la bulle (dernier message du pair seulement).
  final bool showQuickReactions;

  /// Long-press handler — non-null only for the user's own messages.
  final VoidCallback? onLongPressDelete;

  /// Body text actually rendered — may be the translated version when the
  /// thread-level auto-translate toggle is on.
  final String displayBody;

  /// Show a subtle indicator while the translation is being fetched.
  final bool translating;

  final List<MessageReaction> reactions;
  final String myId;
  final ValueChanged<String> onReact;

  /// The picker currently on screen — at most one, dismissed on scroll /
  /// tap-away / leaving the thread.
  static OverlayEntry? _activePicker;

  static void dismissActivePicker() {
    _activePicker?.remove();
    _activePicker = null;
  }

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  String? _burstEmoji;

  /// La bulle elle-même (sans la ligne d'heure) : le menu de l'appui long s'y
  /// ancre et la laisse nette au-dessus du flou.
  final GlobalKey _bubbleKey = GlobalKey();

  /// « voir l'original » touché : cette bulle montre le texte tel qu'écrit.
  bool _showOriginal = false;

  /// Vocal reçu déjà écouté ? Vrai par défaut (le temps de lire le stockage
  /// local) : une bulle ne passe pas du gris au blanc pour rien.
  bool _voiceHeard = true;

  void _syncVoiceHeard() {
    final h = VoiceHeard.cached(message.id);
    if (h != null && h != _voiceHeard && mounted) {
      setState(() => _voiceHeard = h);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.message.isVoice && !widget.mine) {
      _voiceHeard = VoiceHeard.cached(widget.message.id) ?? true;
      VoiceHeard.changed.addListener(_syncVoiceHeard);
      unawaited(VoiceHeard.isHeard(widget.message.id));
    }
  }

  @override
  void dispose() {
    VoiceHeard.changed.removeListener(_syncVoiceHeard);
    super.dispose();
  }

  ChatMessage get message => widget.message;
  bool get mine => widget.mine;
  String get displayBody => widget.translated && _showOriginal
      ? widget.message.body
      : widget.displayBody;
  bool get translating => widget.translating;
  VoidCallback? get onLongPressDelete => widget.onLongPressDelete;

  String? get _myEmoji {
    for (final r in widget.reactions) {
      if (r.userId == widget.myId) return r.emoji;
    }
    return null;
  }

  void _thumbsUp() {
    HapticFeedback.lightImpact();
    setState(() => _burstEmoji = kThumbsUpEmoji);
    widget.onReact(kThumbsUpEmoji);
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// Les lignes du menu de l'appui long (voir `ChatActionMenu`).
  List<ChatMenuItem> _menuItems() {
    void close() => _MessageBubble.dismissActivePicker();
    return [
      // « Modifier » en tête, et c'est lui qui prend le style mis en avant ;
      // « Répondre » repasse alors en ligne neutre.
      if (widget.onEdit != null)
        ChatMenuItem(
          label: AppStrings.t('chat_edit'),
          icon: Icons.edit_rounded,
          kind: ChatMenuKind.reply,
          onTap: () {
            close();
            widget.onEdit!();
          },
        ),
      if (widget.onReply != null)
        ChatMenuItem(
          label: AppStrings.t('chat_reply'),
          icon: Icons.reply_rounded,
          kind: widget.onEdit != null ? ChatMenuKind.normal : ChatMenuKind.reply,
          onTap: () {
            close();
            widget.onReply!();
          },
        ),
      if (widget.translated)
        ChatMenuItem(
          label: _cap(AppStrings.t(
            _showOriginal ? 'msg_see_translation' : 'msg_see_original',
          )),
          icon: Icons.translate_rounded,
          onTap: () {
            close();
            if (mounted) setState(() => _showOriginal = !_showOriginal);
          },
        ),
      if (displayBody.trim().isNotEmpty)
        ChatMenuItem(
          label: AppStrings.t('chat_copy'),
          icon: Icons.content_copy_rounded,
          onTap: () {
            close();
            Clipboard.setData(ClipboardData(text: displayBody));
            if (!mounted) return;
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(AppStrings.t('chat_copied')),
                duration: const Duration(milliseconds: 1400),
              ),
            );
          },
        ),
      // Copier une PARTIE du texte : une feuille avec le texte sélectionnable
      // (la bulle elle-même réserve le toucher aux réactions et au menu).
      if (displayBody.trim().isNotEmpty)
        ChatMenuItem(
          label: AppStrings.t('chat_select_text'),
          icon: Icons.text_fields_rounded,
          onTap: () {
            close();
            if (!mounted) return;
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: SC.menu,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              builder: (ctx) => _SelectTextSheet(text: displayBody),
            );
          },
        ),
      if (onLongPressDelete != null)
        ChatMenuItem(
          label: AppStrings.t('delete'),
          icon: Icons.delete_outline_rounded,
          kind: ChatMenuKind.danger,
          onTap: () {
            close();
            onLongPressDelete!();
          },
        ),
      if (widget.onReport != null && !mine)
        ChatMenuItem(
          label: AppStrings.t('report'),
          icon: Icons.flag_outlined,
          kind: ChatMenuKind.danger,
          onTap: () {
            close();
            widget.onReport!();
          },
        ),
    ];
  }

  /// Affiche, sur un voile flouté, les emojis ([emojis]) et/ou le menu d'actions
  /// ([menu]). Le tap rapide sur une bulle ne montre que les emojis ; l'appui
  /// long ne montre que le menu (Modifier, Répondre, Copier, Supprimer…). Sans
  /// argument : les deux (les photos, dont le tap ouvre déjà le plein écran).
  void _openPicker({bool emojis = true, bool menu = true}) {
    if (emojis) {
      HapticFeedback.selectionClick();
    } else {
      HapticFeedback.mediumImpact();
    }
    _MessageBubble.dismissActivePicker();
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final size = box.size;
    // La bulle seule (sans la ligne d'heure) : le menu s'y ancre, et le voile
    // flouté la laisse nette.
    var bubble = origin & size;
    final bubbleBox = _bubbleKey.currentContext?.findRenderObject();
    if (bubbleBox is RenderBox && bubbleBox.hasSize) {
      bubble = bubbleBox.localToGlobal(Offset.zero) & bubbleBox.size;
    }
    const pickerWidth = 236.0;
    final screen = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    var left = origin.dx + size.width / 2 - pickerWidth / 2;
    left = left.clamp(12.0, screen.width - pickerWidth - 12);
    var top = origin.dy - 58;
    final pickerAbove = top >= pad.top + 8;
    if (!pickerAbove) top = origin.dy + size.height + 8;

    // Le menu : sous la bulle ; s'il déborde au-dessus du clavier / du champ,
    // au-dessus de la pastille d'emojis.
    final items = menu ? _menuItems() : const <ChatMenuItem>[];
    final menuH = ChatActionMenu.heightFor(items.length);
    // Sans la pastille d'emojis, le menu se pose directement sous la bulle.
    var menuTop = !emojis
        ? origin.dy + size.height + 12
        : (pickerAbove ? origin.dy + size.height + 12 : top + 50 + 8);
    final bottomLimit = screen.height -
        MediaQuery.viewInsetsOf(context).bottom -
        pad.bottom -
        96;
    if (menuTop + menuH > bottomLimit) {
      menuTop = (emojis && pickerAbove ? top : origin.dy) - menuH - 8;
    }
    menuTop = menuTop.clamp(pad.top + 8, math.max(pad.top + 8, screen.height - menuH - 8));
    final menuLeft = (mine ? bubble.right - ChatActionMenu.width : bubble.left)
        .clamp(12.0, screen.width - ChatActionMenu.width - 12);

    final selected = _myEmoji;
    final entry = OverlayEntry(
      builder: (ctx) {
        return Stack(
          children: [
            MenuVeil(
              hole: bubble,
              onTap: _MessageBubble.dismissActivePicker,
            ),
            if (emojis)
              Positioned(
                top: top,
                left: left,
                // La corbeille de la pastille est partie : Supprimer est dans le menu.
                child: _ReactionPicker(
                  selected: selected,
                  onPick: (emoji) {
                    _MessageBubble.dismissActivePicker();
                    HapticFeedback.lightImpact();
                    if (mounted) setState(() => _burstEmoji = emoji);
                    widget.onReact(emoji);
                  },
                ),
              ),
            if (menu && items.isNotEmpty)
              Positioned(
                top: menuTop,
                left: menuLeft,
                child: ChatActionMenu(items: items),
              ),
          ],
        );
      },
    );
    _MessageBubble._activePicker = entry;
    Overlay.of(context).insert(entry);
  }

  /// Carte du message special recu : dégradé de marque, etiquette « Message
  /// special » a cheval sur le bord haut, texte blanc, pied « envoye depuis
  /// Discover ».
  Widget _specialCard(String time) {
    final card = Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 34, 20, 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment(-0.6, -1),
          end: Alignment(0.6, 1),
          colors: [SC.brandBlueDeep, SC.brandBlue, SC.brandCyan],
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0xBF2B7FFF),
            blurRadius: 50,
            spreadRadius: -18,
            offset: Offset(0, 24),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message.hasDiscoverPhoto)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onTap: () => _openFullImage(context, message.discoverPhoto),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(maxHeight: 150, maxWidth: 120),
                    child: Image(
                      image: cachedImage(message.discoverPhoto, decodeWidth: 480),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          Text(
            displayBody,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              height: 1.45,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 14),
          DefaultTextStyle.merge(
            style: GoogleFonts.ibmPlexMono(
              fontSize: 11,
              color: Colors.white.withValues(alpha: 0.9),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.style_rounded,
                        size: 15,
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          AppStrings.t('special_from_discover'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(time),
              ],
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openPicker(menu: false),
        onDoubleTap: _thumbsUp,
        onLongPress: () => _openPicker(emojis: false),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            card,
            Positioned(
              top: -16,
              left: 20,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: SC.accent,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                      color: SC.accent.withValues(alpha: 0.55),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.auto_awesome_rounded,
                      size: 17,
                      color: SC.onAccent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      AppStrings.t('special_label'),
                      style: popupDisplay(fontSize: 12, color: SC.onAccent),
                    ),
                  ],
                ),
              ),
            ),
            if (_burstEmoji != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _EmojiBurst(
                    key: ValueKey(_burstEmoji),
                    emoji: _burstEmoji!,
                    onDone: () {
                      if (mounted) setState(() => _burstEmoji = null);
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (message.isSpecial && !mine) {
      final t =
          '${message.createdAt.hour.toString().padLeft(2, '0')}:${message.createdAt.minute.toString().padLeft(2, '0')}';
      return _specialCard(t);
    }
    final align = mine ? Alignment.centerRight : Alignment.centerLeft;
    // Envoyé = cyan plein, texte encre ; reçu = gris ardoise liseré, texte
    // blanc. Le petit coin (6) pointe vers l'auteur (maquette 8c).
    // Un vocal reçu pas encore écouté : bulle BLANCHE, texte foncé. Dès qu'on
    // l'écoute elle passe au gris habituel (en thème clair, le gris de réception
    // est déjà blanc : rien ne change).
    final unheardVoice = message.isVoice && !mine && !_voiceHeard;
    final bubbleText = unheardVoice
        ? SC.onAccent
        : (mine ? SC.outBubbleText : SC.msgInText);
    final radius = mine
        ? const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(6),
          )
        : const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
            bottomRight: Radius.circular(20),
          );

    final time =
        '${message.createdAt.hour.toString().padLeft(2, '0')}:${message.createdAt.minute.toString().padLeft(2, '0')}';

    // Text-only bubbles hug their content so a short "👋" or "Coucou !" no
    // longer stretches the full width; media bubbles keep their own width.
    var hugContent =
        !message.isImage && !message.hasDiscoverPhoto && !message.isVoice;

    // Un vocal a sa largeur (maquette 1e) : min(262, 70 %) reçu, min(240, 66 %)
    // envoyé, bulle comprise ; le padding de 15 de chaque côté s'en retranche.
    // Transcription en route : deux lignes grises sous l'onde d'un vocal reçu,
    // pendant 90 s au plus (au-delà, elle ne viendra plus : on n'attend pas
    // indéfiniment).
    final voiceSkeleton = message.isVoice &&
        !mine &&
        message.body.trim().isEmpty &&
        DateTime.now().difference(message.createdAt) <
            const Duration(seconds: 90);
    final screenW = MediaQuery.of(context).size.width;
    final voiceInnerW =
        (mine ? math.min(240.0, screenW * 0.66) : math.min(262.0, screenW * 0.7)) -
            30;

    // Une image ou un GIF envoyé seul se montre NU : pas de bulle, pas de
    // cadre, pas de fond. L'image est déjà un objet à elle seule — l'enfermer
    // dans un rectangle coloré ne fait que l'entourer de bord perdu. Il ne
    // reste que l'heure, posée dessous.
    // Une réponse a toujours sa bulle (la citation s'y pose).
    final hasQuote = message.isReply;
    final bareMedia =
        message.isImage && displayBody.trim().isEmpty && !hasQuote;
    // Sans bulle, la colonne doit épouser l'image. Sinon l'heure, qui est un
    // Align, s'étire sur toute la largeur offerte (78 % de l'écran) et emporte
    // la colonne avec elle : l'image se retrouvait calée à gauche d'un bloc
    // trois fois plus large qu'elle, donc « au milieu » de l'écran.
    if (bareMedia) hugContent = true;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Le prénom de l'autre n'est plus affiché dans les bulles : il est
        // déjà dans l'en-tête de la conversation.
        // Discover reaction / intro: a small Snapchat-style thumbnail
        // of the photo it was about, with the message stuck below it.
        if (message.hasDiscoverPhoto)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: GestureDetector(
              onTap: () => _openFullImage(context, message.discoverPhoto),
              onDoubleTap: _thumbsUp,
              onLongPress: _openPicker,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxHeight: 150,
                    maxWidth: 120,
                  ),
                  child: Image(
                    image: cachedImage(message.discoverPhoto, decodeWidth: 480),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => SizedBox(
                      height: 100,
                      width: 100,
                      child: Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: SC.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // Vidéo : la vignette avec son bouton lecture ; un toucher la lit en
        // plein écran. Rangée dans `image_url`, elle se reconnaît à son extension.
        if (message.isVideo)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: GestureDetector(
              onTap: () => showChatVideo(context, message.imageUrl),
              onDoubleTap: _thumbsUp,
              onLongPress: _openPicker,
              child: ChatVideoTile(
                key: ValueKey(message.imageUrl),
                url: message.imageUrl,
              ),
            ),
          ),
        // Image messages: show the photo (tap to view full-screen).
        if (message.isImage && !message.isVideo)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: GestureDetector(
              onTap: () => _openFullImage(context, message.imageUrl),
              onDoubleTap: _thumbsUp,
              onLongPress: _openPicker,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: Image(
                    image: cachedImage(message.imageUrl),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    // Tant que l'image n'est pas là : un bloc à sa place, de la
                    // couleur du fond des menus, au lieu d'un indicateur qui
                    // tourne. Déjà en mémoire, elle s'affiche à la première
                    // image, sans passer par le bloc.
                    frameBuilder: (ctx, child, frame, sync) =>
                        sync || frame != null
                            ? child
                            : SizedBox(
                                height: 160,
                                width: 200,
                                child: ColoredBox(color: SC.menu),
                              ),
                    errorBuilder: (_, _, _) => SizedBox(
                      height: 120,
                      width: 200,
                      child: Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: SC.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // Message vocal : le lecteur, puis sous lui ce qui y est dit (traduit
        // comme n'importe quel texte) — sur un vocal REÇU seulement.
        if (message.isVoice)
          VoiceNotePlayer(
            // Nouvelle bulle, nouveau lecteur : l'id suffit à le distinguer.
            key: ValueKey('voice_${message.id}'),
            url: message.audioUrl,
            color: bubbleText,
            messageId: message.id,
            mine: mine,
            durationMs: message.audioDurationMs,
          ),
        if (message.isVoice && !mine && displayBody.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.only(top: 9),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: bubbleText.withValues(alpha: 0.12)),
              ),
            ),
            child: _LinkifiedText(
              text: displayBody,
              style: TextStyle(
                color: bubbleText.withValues(alpha: translating ? 0.55 : 0.88),
                fontSize: 14,
                height: 1.4,
                fontStyle: translating ? FontStyle.italic : FontStyle.normal,
              ),
            ),
          ),
        if (voiceSkeleton)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.only(top: 9),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: bubbleText.withValues(alpha: 0.12)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final f in const [1.0, 0.6])
                  Padding(
                    padding: EdgeInsets.only(top: f == 1.0 ? 0 : 6),
                    child: FractionallySizedBox(
                      widthFactor: f,
                      child: Container(
                        height: 10,
                        decoration: BoxDecoration(
                          color: bubbleText.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        // When [displayBody] is empty, drop the Text node entirely so
        // the bubble shows no phantom line.
        if (displayBody.isNotEmpty && !message.isVoice)
          _LinkifiedText(
            text: displayBody,
            style: TextStyle(
              color: translating
                  ? bubbleText.withValues(alpha: 0.55)
                  : bubbleText,
              fontSize: 15,
              height: 1.4,
              fontStyle: translating ? FontStyle.italic : FontStyle.normal,
            ),
          ),
      ],
    );

    // Sous la bulle (8c) : « traduit · voir l'original · 14:32 » pour un
    // message reçu traduit, « 14:35 · lu » pour le dernier des miens lu,
    // l'heure seule sinon. Le lien bascule la bulle entre la traduction et
    // le texte tel qu'il a été écrit.
    final metaColor = SC.textPrimary.withValues(alpha: 0.5);
    // « ✎ modifié · » en tête de la ligne d'heure d'un message modifié.
    final editedMark = message.isEdited
        ? <Widget>[
            Icon(Icons.edit_rounded, size: 13, color: metaColor),
            const SizedBox(width: 4),
            Text('${AppStrings.t('msg_edited')} · '),
          ]
        : const <Widget>[];
    final meta = Padding(
      padding: EdgeInsets.only(
        top: 4,
        left: mine ? 0 : 6,
        right: mine ? 6 : 0,
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: metaColor, fontSize: 11.5),
        child: widget.translated
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...editedMark,
                  Text('${AppStrings.t('msg_translated')} · '),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () =>
                        setState(() => _showOriginal = !_showOriginal),
                    child: Text(
                      AppStrings.t(
                        _showOriginal
                            ? 'msg_see_translation'
                            : 'msg_see_original',
                      ),
                      style: TextStyle(
                        decoration: TextDecoration.underline,
                        decorationColor: metaColor,
                      ),
                    ),
                  ),
                  Text(' · $time'),
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...editedMark,
                  Text(
                    widget.read
                        ? '$time · ${AppStrings.t('chat_read').toLowerCase()}'
                        : time,
                  ),
                ],
              ),
      ),
    );

    final chips = reactionChipEmojis(widget.reactions);

    // Citation en tête de bulle, puis le contenu habituel (avec 7 px de plus de
    // chaque côté : le bloc de citation affleure la bulle, le texte non).
    final Widget inner = hasQuote
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: QuoteBlock(
                        mine: mine,
                        name: widget.quotedName,
                        quoted: widget.quoted,
                        missing: widget.quotedMissing,
                        text: widget.quotedText,
                        onTap: widget.onTapQuote,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7),
                child: content,
              ),
            ],
          )
        : content;

    final bubbleStack = Padding(
        // La puce de réaction déborde SOUS la bulle (1b) : on lui garde la
        // place en bas, plus en haut.
        padding: EdgeInsets.only(top: 4, bottom: chips.isNotEmpty ? 16 : 4),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Tap rapide : les emojis. Appui long : le panneau d'actions.
              onTap: () => _openPicker(menu: false),
              onDoubleTap: _thumbsUp,
              onLongPress: () => _openPicker(emojis: false),
              child: AnimatedContainer(
                key: _bubbleKey,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOut,
                padding: bareMedia
                    ? EdgeInsets.zero
                    : hasQuote
                    ? EdgeInsets.fromLTRB(
                        8,
                        8,
                        8,
                        message.isVoice &&
                                !mine &&
                                (displayBody.isNotEmpty || voiceSkeleton)
                            ? 11
                            : 9,
                      )
                    : message.isVoice
                        // La ligne du lecteur fait 44 (zone tactile) pour 36
                        // dessinés : 4 px de moins en haut et en bas.
                        ? EdgeInsets.fromLTRB(
                            15,
                            7,
                            15,
                            !mine && (displayBody.isNotEmpty || voiceSkeleton)
                                ? 11
                                : 7,
                          )
                        : const EdgeInsets.fromLTRB(15, 11, 15, 11),
                constraints: BoxConstraints(
                  // Floor so a tiny "👋" / "Coucou !" / "hello" still reads as a
                  // proper bubble instead of a cramped little square. Une image nue
                  // n'a pas de plancher : elle fait sa taille.
                  minWidth: bareMedia ? 0 : 110,
                  maxWidth: MediaQuery.of(context).size.width * 0.78,
                ),
                decoration: bareMedia
                    ? null
                    : BoxDecoration(
                        // Envoyé : dégradé de marque ; reçu : blanc (clair) /
                        // gris ardoise (sombre).
                        color: mine
                            ? null
                            : (unheardVoice ? Colors.white : SC.msgInBg),
                        gradient: mine ? SC.outBubbleGradient : null,
                        borderRadius: radius,
                        border: mine
                            ? null
                            : Border.all(
                                color: unheardVoice
                                    ? Colors.white
                                    : SC.msgInBorder,
                              ),
                        boxShadow: mine ? SC.msgOutShadow : SC.msgInShadow,
                      ),
                child: message.isVoice
                    // Avec citation : 8 de chaque côté + 7 de marge interne =
                    // les 15 d'avant, le lecteur garde sa largeur [voiceInnerW].
                    ? SizedBox(
                        width: voiceInnerW + (hasQuote ? 14 : 0),
                        child: inner,
                      )
                    : hugContent
                        ? IntrinsicWidth(child: inner)
                        : inner,
              ),
            ),
            // Après un saut vers l'original : un halo jaune de 900 ms qui
            // s'efface.
            if (widget.flash)
              Positioned.fill(
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1, end: 0),
                    duration: const Duration(milliseconds: 900),
                    curve: Curves.easeOut,
                    builder: (_, v, _) => DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(
                          color: SC.accent.withValues(alpha: 0.35 * v),
                          width: 2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: SC.accent.withValues(alpha: 0.35 * v),
                            blurRadius: 16,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (chips.isNotEmpty)
              Positioned(
                // À cheval sur le bord BAS de la bulle, côté début (1b).
                bottom: -14,
                left: 10,
                child: _ReactionChip(
                  // New key each time the reaction set changes → the pop
                  // animation replays on every add/change, not just once.
                  key: ValueKey(chips.join()),
                  emojis: chips,
                  count: widget.reactions.length,
                  onTap: () {
                    final mineEmoji = _myEmoji;
                    widget.onReact(mineEmoji ?? chips.first);
                  },
                ),
              ),
            if (_burstEmoji != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _EmojiBurst(
                    key: ValueKey(_burstEmoji),
                    emoji: _burstEmoji!,
                    onDone: () {
                      if (mounted) setState(() => _burstEmoji = null);
                    },
                  ),
                ),
              ),
          ],
        ),
      );

    return Align(
      alignment: align,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          bubbleStack,
          meta,
          if (widget.showQuickReactions)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 6),
              child: _QuickReactionBar(
                onPick: (emoji) {
                  HapticFeedback.lightImpact();
                  setState(() => _burstEmoji = emoji);
                  widget.onReact(emoji);
                },
                onMore: _openPicker,
              ),
            ),
        ],
      ),
    );
  }

  /// Full-screen image viewer — tap anywhere or pinch to zoom; tap to close.
  void _openFullImage(BuildContext context, String url) {
    // Reuse the profile photo overlay (rounded corners, ✕, pinch-zoom, fade,
    // tap-to-dismiss). viewerMode hides the "set as Discover" button and a
    // single-photo list means no side arrows.
    showPhotoViewer(
      context,
      photos: [url],
      index: 0,
      viewerMode: true,
      wholePhoto: true, // la photo reçue en entier, pas recadrée en carte Discover
    );
  }
}

/// White pill of quick-react emojis, matching the iOS reaction strip.
class _ReactionPicker extends StatelessWidget {
  const _ReactionPicker({
    required this.selected,
    required this.onPick,
  });

  final String? selected;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xF2FFFFFF),
      elevation: 10,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final emoji in kQuickReactionEmojis)
              Pressable(
                onTap: () => onPick(emoji),
                scale: 0.88,
                child: Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: selected == emoji
                      ? BoxDecoration(
                          color: const Color(0x22000000),
                          borderRadius: BorderRadius.circular(21),
                        )
                      : null,
                  child: Text(emoji, style: const TextStyle(fontSize: 26)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Instagram/WhatsApp-style tapback sitting astride the bubble's top-right
/// corner. Pops in with a small overshoot — [key] should change whenever the
/// reaction set changes so the animation replays instead of only playing once.
class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    super.key,
    required this.emojis,
    required this.count,
    required this.onTap,
  });

  final List<String> emojis;

  /// Nombre de réactions — « 🔥 1 » (1b).
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 340),
      curve: Curves.elasticOut,
      builder: (context, t, child) =>
          Transform.scale(scale: t, alignment: Alignment.center, child: child),
      child: Material(
        // Clair : une pastille blanche, pas un bloc noir sur la conversation.
        color: SC.light ? Colors.white : const Color(0xFF1C1C1E),
        elevation: 3,
        shadowColor: Colors.black54,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.fromLTRB(7, 3, 7, 3),
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: SC.light
                    ? const Color(0x1F000000)
                    : const Color(0x33FFFFFF),
              ),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: emojis.join()),
                  if (count > 0)
                    TextSpan(
                      text: ' $count',
                      style: TextStyle(
                        color: SC.fg,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
              style: const TextStyle(fontSize: 14, height: 1.15),
            ),
          ),
        ),
      ),
    );
  }
}

/// 👍 😂 👌 🎉 ❤️ 🔥 + sous le dernier message du pair (1b) : un tap réagit, le +
/// ouvre le sélecteur complet (le même qu'un appui long sur la bulle).
class _QuickReactionBar extends StatelessWidget {
  const _QuickReactionBar({required this.onPick, required this.onMore});

  final ValueChanged<String> onPick;
  final VoidCallback onMore;

  // La MÊME liste que la barre qui s'ouvre en touchant un message : deux listes
  // différentes (😂 ❤️ 🔥 👍 ici, 👍 👌 🎉 ❤️ 🔥 là) se contredisaient.
  static const _emojis = kQuickReactionEmojis;

  /// One glass pill, 36×30 (8c).
  static Widget _pill(Widget child) => Container(
        width: 36,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: SC.fill.withValues(alpha: 0.08), boxShadow: SC.lift,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: SC.stroke.withValues(alpha: 0.14)),
        ),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in _emojis) ...[
            Pressable(
              onTap: () => onPick(e),
              scale: 0.85,
              child: _pill(Text(e, style: const TextStyle(fontSize: 15))),
            ),
            const SizedBox(width: 6),
          ],
          Pressable(
            onTap: onMore,
            scale: 0.85,
            child: _pill(
              const Icon(
                Icons.add_reaction_outlined,
                size: 16,
                color: _kMetaMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A handful of the chosen emoji rising and fading — the double-tap burst.
class _EmojiBurst extends StatefulWidget {
  const _EmojiBurst({super.key, required this.emoji, required this.onDone});

  final String emoji;
  final VoidCallback onDone;

  @override
  State<_EmojiBurst> createState() => _EmojiBurstState();
}

class _EmojiBurstState extends State<_EmojiBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  )..forward().whenComplete(widget.onDone);

  static const _dx = <double>[-18, 4, 16, -8, 22];
  static const _delay = <double>[0.0, 0.08, 0.04, 0.14, 0.1];

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        return Stack(
          children: [
            for (var i = 0; i < _dx.length; i++)
              Positioned.fill(
                child: Align(
                  alignment: Alignment.center,
                  child: Opacity(
                    opacity: (1 - _c.value).clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(
                        _dx[i] * _c.value,
                        -86 *
                            Curves.easeOut.transform(
                              (((_c.value - _delay[i]) /
                                          (1 - _delay[i]))
                                      .clamp(0.0, 1.0))
                                  .toDouble(),
                            ),
                      ),
                      child: Text(
                        widget.emoji,
                        style: TextStyle(fontSize: 18 + i.toDouble()),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Renders [text] in [style], with any http(s)/www URL substring underlined
/// and tappable (opens externally via url_launcher). A StatefulWidget rather
/// than an inline TextSpan builder because each link needs its own
/// TapGestureRecognizer, and those must be disposed explicitly — a bare
/// `TapGestureRecognizer()` created straight in a build method leaks.
class _LinkifiedText extends StatefulWidget {
  const _LinkifiedText({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<_LinkifiedText> {
  static final _urlRegex = RegExp(
    r'(https?://[^\s]+|www\.[^\s]+)',
    caseSensitive: false,
  );

  final List<TapGestureRecognizer> _recognizers = [];

  void _clearRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  Future<void> _open(String rawUrl) async {
    final withScheme = rawUrl.startsWith('http') ? rawUrl : 'https://$rawUrl';
    final uri = Uri.tryParse(withScheme);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Un emoji (avec sa variante, son teint, ses liaisons ZWJ) ou un drapeau.
  static final _emojiRegex = RegExp(
    r'(?:\p{Regional_Indicator}{2}|\p{Extended_Pictographic}'
    r'(?:\uFE0F|[\u{1F3FB}-\u{1F3FF}])*'
    r'(?:\u200D\p{Extended_Pictographic}(?:\uFE0F|[\u{1F3FB}-\u{1F3FF}])*)*)',
    unicode: true,
  );

  /// Les emojis d'une bulle sont affichés à 18 px (le texte reste à 15).
  List<InlineSpan> _withBigEmoji(String s) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _emojiRegex.allMatches(s)) {
      if (m.start > at) out.add(TextSpan(text: s.substring(at, m.start)));
      out.add(TextSpan(text: m.group(0), style: const TextStyle(fontSize: 18)));
      at = m.end;
    }
    if (at < s.length) out.add(TextSpan(text: s.substring(at)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    _clearRecognizers();
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _urlRegex.allMatches(widget.text)) {
      if (m.start > last) {
        spans.addAll(_withBigEmoji(widget.text.substring(last, m.start)));
      }
      // Trailing punctuation ('.', ',', ')', '!', '?') usually closes the
      // sentence rather than belonging to the URL — keep it out of the link.
      var url = m.group(0)!;
      var trail = '';
      while (url.isNotEmpty && '.,!?)'.contains(url[url.length - 1])) {
        trail = url[url.length - 1] + trail;
        url = url.substring(0, url.length - 1);
      }
      final recognizer = TapGestureRecognizer()..onTap = () => _open(url);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: url,
          recognizer: recognizer,
          style: widget.style.copyWith(
            decoration: TextDecoration.underline,
            decorationColor: widget.style.color,
          ),
        ),
      );
      if (trail.isNotEmpty) spans.addAll(_withBigEmoji(trail));
      last = m.end;
    }
    if (last < widget.text.length) {
      spans.addAll(_withBigEmoji(widget.text.substring(last)));
    }
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}

/// Le panneau qui prend la place du composer quand le pair m'a bloqué.
///
/// Il ne se contente plus d'annoncer la mauvaise nouvelle : puisque écrire et
/// appeler sont devenus impossibles, il porte les deux seules choses qui
/// restent — signaler la personne, ou supprimer la conversation. C'est là que
/// le pouce arrive, à la place exacte où il allait écrire.
class _BlockedComposerNotice extends StatelessWidget {
  const _BlockedComposerNotice({
    required this.name,
    required this.onReport,
    required this.onDelete,
  });

  /// Prénom du pair — le titre le nomme, sinon on ne sait pas qui a bloqué qui.
  final String name;
  final VoidCallback onReport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final firstName = name.trim().split(RegExp(r'\s+')).first;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        4,
        12,
        12 + MediaQuery.paddingOf(context).bottom * 0.4,
      ),
      child: GlassPanel(
        borderRadius: 22,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppStrings.t('chat_blocked_title', args: {'name': firstName}),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: SC.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.t('chat_blocked_body'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: SC.textMuted,
                fontSize: 13,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _BlockedAction(
                  label: AppStrings.t('report'),
                  onTap: onReport,
                ),
                const SizedBox(width: 10),
                _BlockedAction(
                  label: AppStrings.t('delete'),
                  onTap: onDelete,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Une des deux touches du panneau de blocage : une pilule sobre, bordée, sans
/// couleur d'alerte — ni l'une ni l'autre n'est le geste qu'on attend de
/// quelqu'un, et rien ne doit pousser à en choisir une.
class _BlockedAction extends StatelessWidget {
  const _BlockedAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      bounce: true,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: SC.fill.withValues(alpha: 0.08), boxShadow: SC.lift,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: SC.stroke.withValues(alpha: 0.16)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: SC.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _Composer extends StatefulWidget {
  const _Composer({
    required this.focusSignal,
    required this.controller,
    required this.sending,
    required this.onSend,
    required this.onSendImage,
    required this.onSendGif,
    required this.onSendVoice,
    required this.autoTranslate,
    required this.myLang,
    this.onQuiz,
    this.quizActive = false,
    this.hintOverride = '',
    this.onTypingChanged,
    this.peerLang = '',
    this.peerFirstName = '',
    this.replyTo,
    this.replyLabel = '',
    this.replyPreview = '',
    this.onCancelReply,
    this.editing,
    this.onCancelEdit,
    this.photo,
    this.onClearPhoto,
  });

  /// La photo choisie et pas encore envoyée : vignette dans le champ, croix en
  /// haut à droite pour l'enlever, la flèche d'envoi la fait partir.
  final Uint8List? photo;
  final VoidCallback? onClearPhoto;

  /// Le message que je modifie : un bandeau « MODIFIER LE MESSAGE » remplace
  /// celui de la citation, le rond d'envoi devient une coche, et la pastille
  /// GIF / le bouton photo se masquent (un texte ne se remplace pas par une
  /// image).
  final ChatMessage? editing;
  final VoidCallback? onCancelEdit;

  /// Le message auquel je réponds : un bandeau « RÉPONDRE À… » se pose
  /// au-dessus du champ (et y reste pendant un enregistrement vocal).
  final ChatMessage? replyTo;
  final String replyLabel;
  final String replyPreview;
  final VoidCallback? onCancelReply;

  /// The field just opened (`true`) or closed (`false`) — drives the
  /// "writing…" bubble on the peer's side.
  final ValueChanged<bool>? onTypingChanged;

  /// Langue et prénom du pair — pour « Écris en français, Lucía lit en
  /// espagnol » quand la traduction auto relie deux langues différentes.
  final String peerLang;
  final String peerFirstName;

  final Listenable focusSignal;
  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  /// The local user's spoken-language code (e.g. `fr`). Drives the composer
  /// placeholder — "Écrivez en Français" instead of a generic "Message".
  final String myLang;

  /// Pick + send an image. Wired to the image button on the left.
  final Future<void> Function() onSendImage;

  /// Ouvre le catalogue Giphy et envoie le GIF choisi.
  final Future<void> Function() onSendGif;

  /// Le bouton quiz, à côté du champ : choisir un thème. Grisé tant qu'un quiz
  /// est en cours (il redevient actif à l'arrêt ou à la fin).
  final Future<void> Function()? onQuiz;
  final bool quizActive;

  /// Texte d'aide imposé (groupe : « Écris au groupe »).
  final String hintOverride;

  /// Envoie le vocal enregistré (octets, durée, format).
  final Future<void> Function(VoiceRecording recording) onSendVoice;

  /// Drives the placeholder only — the switch itself is [_TranslatePill].
  final bool autoTranslate;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// Opacité du texte d'aide : 1 = visible, 0 = effacé. S'efface vite quand
  /// on touche le champ, revient en fondu quand on le quitte — plus d'aller-
  /// retour brutal.
  late final AnimationController _hintFade = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 150),
  )..addListener(() => setState(() {}));

  /// True while the input field has any text — in that case we render
  /// the send button (instead of the mic) so the gesture matches the
  /// user's clear intent.
  bool _hasText = false;

  /// Typewriter reveal of the placeholder when the chat opens — the hint
  /// fills in one character at a time ("W", "Wr", "Wri"…).
  String _typedHint = '';
  Timer? _hintTimer;

  /// Gate: only type the placeholder once the page-open transition has
  /// finished, so the animation plays on a settled (visible) screen instead
  /// of during the slide-in + initial message load (where it isn't seen).
  bool _hintReady = false;

  /// Focus du champ : dès qu'on tape dessus, le texte d'aide s'efface.
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  void _onFocusChanged() {
    if (_focus.hasFocus == _focused) return;
    _focused = _focus.hasFocus;
    widget.onTypingChanged?.call(_focused);
    if (_focused) {
      _hintFade.reverse();
    } else {
      _hintFade.forward();
    }
  }

  // ── Vocal (maquettes 1b / 1c / 1d) ───────────────────────────────────────
  final VoiceRecorder _voice = VoiceRecorder();

  /// Où le doigt a glissé depuis le point d'appui (pendant l'appui long).
  final ValueNotifier<Offset> _drag = ValueNotifier(Offset.zero);

  /// Point rouge qui bat, texte « glisse pour annuler » qui oscille, ondes du
  /// micro : trois horloges, lancées seulement pendant un enregistrement.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
  );
  late final AnimationController _sway = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
  );
  late final AnimationController _rings = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  VoiceRecState _lastVoiceState = VoiceRecState.idle;

  /// Verrouillé ou annulé pendant CET appui : le relâcher n'envoie rien.
  bool _gestureDone = false;
  bool _finishing = false;

  /// Le rond jaune montre le micro : champ vide, et pas en train de modifier un
  /// message (là, c'est la coche, jamais le micro).
  bool get _micMode =>
      !_hasText && widget.photo == null && widget.editing == null;

  void _onVoiceChanged() {
    final s = _voice.state;
    if (s == _lastVoiceState) return;
    _lastVoiceState = s;
    if (s == VoiceRecState.idle) {
      _pulse.stop();
      _sway.stop();
      _rings.stop();
      _drag.value = Offset.zero;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
      _sway.repeat(reverse: true);
      _rings.repeat();
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // L'app quitte le premier plan : on jette l'enregistrement.
    if (state != AppLifecycleState.resumed && _voice.active) {
      unawaited(_voice.cancel());
    }
  }

  void _toast(String key) {
    final m = ScaffoldMessenger.maybeOf(context);
    m
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(AppStrings.t(key)),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _micDenied() {
    final m = ScaffoldMessenger.maybeOf(context);
    m
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(AppStrings.t('voice_mic_denied')),
          action: SnackBarAction(
            label: AppStrings.t('verif_open_settings'),
            onPressed: openAppSettings,
          ),
        ),
      );
  }

  /// Appui court : un rappel, rien d'enregistré.
  void _onMicTap() {
    if (widget.sending) return;
    if (SwaycoSounds.callActive) {
      _toast('voice_unavailable_in_call');
      return;
    }
    HapticFeedback.selectionClick();
    _toast('voice_hold_hint');
  }

  Future<void> _onMicStart(LongPressStartDetails d) async {
    if (widget.sending || _voice.active) return;
    if (SwaycoSounds.callActive) {
      _toast('voice_unavailable_in_call');
      return;
    }
    _gestureDone = false;
    _drag.value = Offset.zero;
    HapticFeedback.mediumImpact();
    final r = await _voice.start();
    if (r == VoiceStart.denied && mounted) _micDenied();
  }

  void _onMicMove(LongPressMoveUpdateDetails d) {
    if (_gestureDone || _voice.state != VoiceRecState.holding) return;
    final o = d.offsetFromOrigin;
    _drag.value = o;
    if (o.dx < -90) {
      _gestureDone = true;
      unawaited(_discard());
    } else if (o.dy < -70) {
      _gestureDone = true;
      _voice.lock();
      HapticFeedback.lightImpact();
    }
  }

  /// Le doigt se lève : l'enregistrement part, sauf s'il a été verrouillé ou
  /// annulé en route.
  Future<void> _onMicEnd(LongPressEndDetails d) async {
    if (_gestureDone || !_voice.active) return;
    _gestureDone = true;
    await _finishAndSend();
  }

  /// Le système a repris la main (fenêtre de permission, geste système) : on
  /// jette ce qui a été enregistré plutôt que d'envoyer à moitié.
  void _onMicCancel() {
    if (_gestureDone || !_voice.active) return;
    _gestureDone = true;
    unawaited(_discard());
  }

  Future<void> _discard() async {
    HapticFeedback.heavyImpact();
    SwaycoSounds.play(SwSound.deleted);
    await _voice.cancel();
  }

  Future<void> _finishAndSend() async {
    if (_finishing) return;
    _finishing = true;
    try {
      final rec = await _voice.finish();
      if (!mounted) return;
      if (rec == null) {
        // Moins d'une seconde : rien ne part.
        HapticFeedback.lightImpact();
        _toast('voice_hold_hint');
        return;
      }
      await widget.onSendVoice(rec);
    } finally {
      _finishing = false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _voice
      ..addListener(_onVoiceChanged)
      ..onLimit = () => unawaited(_finishAndSend());
    widget.controller.addListener(_onTextChanged);
    _focus.addListener(_onFocusChanged);
    widget.focusSignal.addListener(_takeFocus);
    _hasText = widget.controller.text.trim().isNotEmpty;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _startHintWhenSettled(),
    );
  }

  void _takeFocus() {
    if (mounted) _focus.requestFocus();
  }

  @override
  void dispose() {
    widget.focusSignal.removeListener(_takeFocus);
    WidgetsBinding.instance.removeObserver(this);
    _voice
      ..removeListener(_onVoiceChanged)
      ..dispose();
    _drag.dispose();
    _pulse.dispose();
    _sway.dispose();
    _rings.dispose();
    widget.controller.removeListener(_onTextChanged);
    _focus
      ..removeListener(_onFocusChanged)
      ..dispose();
    _hintFade.dispose();
    _hintTimer?.cancel();
    super.dispose();
  }

  void _onTextChanged() {
    final has = widget.controller.text.trim().isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
  }

  @override
  void didUpdateWidget(_Composer old) {
    super.didUpdateWidget(old);
    // The spoken language loads a beat after the screen opens; retype the
    // placeholder once it resolves ("Message" → "Write in English") — but
    // only after the open transition, so the retype stays visible. Same when
    // the peer's language lands or the translate toggle flips.
    // Retaper seulement si le TEXTE à taper change vraiment (langue du pair
    // arrivée, toggle basculé) — pas à chaque reconstruction du parent.
    if (_hintReady && !_waitingForLangs && _composerHint != _typingFor) {
      _animateHint();
    }
    // Une réponse vient d'être lancée : le clavier s'ouvre (pas pendant un
    // enregistrement vocal, où le champ n'est pas à l'écran).
    if (((old.replyTo == null && widget.replyTo != null) ||
            (old.editing == null && widget.editing != null)) &&
        _voice.state == VoiceRecState.idle) {
      _focus.requestFocus();
    }
  }

  /// Ce que la machine à écrire tape (ou a fini de taper).
  String? _typingFor;

  /// Vrai tant qu'on attend que les langues arrivent avant de taper.
  bool _waitingForLangs = false;

  /// Tape le texte d'aide une fois qu'il est DÉFINITIF : ma langue et celle
  /// du pair arrivent un instant après l'ouverture, et taper « Écrivez en
  /// Français » pour le remplacer aussitôt par « Écris en français, Lucía
  /// lit en espagnol » cassait l'animation. On patiente 1,2 s au plus.
  void _typeWhenLangsKnown([int waitedMs = 0]) {
    if (!mounted) return;
    final known = widget.myLang.isNotEmpty && widget.peerLang.isNotEmpty;
    if (!known && waitedMs < 1200) {
      _waitingForLangs = true;
      Timer(const Duration(milliseconds: 150),
          () => _typeWhenLangsKnown(waitedMs + 150));
      return;
    }
    _waitingForLangs = false;
    _animateHint();
  }

  /// Wait for the route's open transition to finish, then start typing.
  /// Runs immediately when there's no transition still in flight.
  void _startHintWhenSettled() {
    if (!mounted) return;
    final anim = ModalRoute.of(context)?.animation;
    if (anim != null && anim.status != AnimationStatus.completed) {
      void onStatus(AnimationStatus s) {
        if (s == AnimationStatus.completed || s == AnimationStatus.dismissed) {
          anim.removeStatusListener(onStatus);
          if (!mounted) return;
          _hintReady = true;
          _typeWhenLangsKnown();
        }
      }

      anim.addStatusListener(onStatus);
    } else {
      _hintReady = true;
      _typeWhenLangsKnown();
    }
  }

  /// Reveal [_composerHint] one character at a time. Cheap setState loop on a
  /// ~75 ms tick — quick enough to feel snappy, slow enough to read.
  void _animateHint() {
    _hintTimer?.cancel();
    final full = _composerHint;
    if (!mounted) return;
    _typingFor = full;
    setState(() => _typedHint = '');
    var shown = 0;
    // Même durée que l'animation d'origine (~1,5 s pour « Écrivez en
    // Français ») quelle que soit la longueur : la phrase longue ne traîne
    // pas 3 s, une courte garde son rythme de 75 ms.
    final tick = (1500 / full.length.clamp(1, 1000)).round().clamp(28, 75);
    _hintTimer = Timer.periodic(Duration(milliseconds: tick), (t) {
      if (!mounted || shown >= full.length) {
        t.cancel();
        return;
      }
      shown++;
      setState(() => _typedHint = full.substring(0, shown));
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = _voice.state;
    final bar = (s == VoiceRecState.locked || s == VoiceRecState.paused)
        ? _buildLockedPanel()
        : _buildIdleBar();
    final reply = widget.replyTo;
    final editing = widget.editing;
    // Le bandeau de citation, au-dessus de la barre (champ, enregistrement ou
    // verrouillé : il reste affiché, on peut répondre PAR un vocal). L'AnimatedSize
    // est toujours là : la barre garde sa place dans l'arbre, donc son geste
    // d'enregistrement en cours n'est pas coupé quand le bandeau apparaît.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          // Jamais les deux : modifier prime (il vide la citation).
          child: editing != null
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: EditBar(
                    originalText: editing.body,
                    onCancel: widget.onCancelEdit ?? () {},
                  ),
                )
              : reply == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                      child: ReplyBar(
                        message: reply,
                        label: widget.replyLabel,
                        text: widget.replyPreview,
                        onCancel: widget.onCancelReply ?? () {},
                      ),
                    ),
        ),
        bar,
      ],
    );
  }

  /// Placeholder shown in the empty input. Adapts to the user's spoken
  /// language — "Écrivez en Français" for a French user — falling back to the
  /// plain "Message" when their language is unknown.
  String get _composerHint {
    // Groupe : « Écris au groupe », sans langue du pair.
    if (widget.hintOverride.isNotEmpty) {
      // « Écris en français, chacun te lit dans sa langue » quand la traduction
      // est active ; sinon « Écris au groupe ».
      final mine = widget.myLang.trim().split('-').first;
      if (widget.autoTranslate && mine.isNotEmpty) {
        return AppStrings.t('group_hint_cross', args: {'me': _langName(mine)});
      }
      return widget.hintOverride;
    }
    final me = widget.myLang.trim().split('-').first;
    final peer = widget.peerLang.trim().split('-').first;
    if (widget.autoTranslate &&
        me.isNotEmpty &&
        peer.isNotEmpty &&
        me != peer &&
        widget.peerFirstName.isNotEmpty) {
      return AppStrings.t(
        'composer_hint_cross',
        args: {
          'me': _langName(me),
          'peer': _langName(peer),
          'name': widget.peerFirstName,
        },
      );
    }
    final lang = findLanguageByCode(widget.myLang);
    if (lang == null) return AppStrings.t('composer_message_hint');
    return AppStrings.t(
      'composer_message_hint_lang',
      args: {'lang': lang.label},
    );
  }

  /// Nom de la langue [code] dans la langue de l'interface (« espagnol »).
  /// En minuscule là où les noms de langue en prennent une (fr, es, it, pt,
  /// nl) — « Écris en français », pas « en Français ».
  static String _langName(String code) {
    final name = AppStrings.t('lang_name_$code');
    if (name == 'lang_name_$code') {
      return findLanguageByCode(code)?.label ?? code.toUpperCase();
    }
    const lower = {'fr', 'es', 'it', 'pt', 'nl'};
    return lower.contains(AppStrings.currentBcp47.value)
        ? name.toLowerCase()
        : name;
  }

  /// Surface pleine du champ (maquette 1b sombre / 1c clair). Le contour est
  /// dessiné en foregroundDecoration : il ne change PAS la taille (54 px).
  Widget _fieldSurface({
    required double radius,
    EdgeInsetsGeometry? padding,
    required Widget child,
  }) {
    final light = SC.light;
    return Container(
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: light ? const Color(0xFFF7F7F8) : const Color(0xFF1F1F24),
        borderRadius: BorderRadius.circular(radius),
        boxShadow: light
            ? const [
                BoxShadow(
                  color: Color(0x2904123A), // rgba(4,18,58,.16)
                  blurRadius: 28,
                  offset: Offset(0, 6),
                ),
                BoxShadow(
                  color: Color(0x1A04123A), // rgba(4,18,58,.10)
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x99000000), // noir 60 %
                  blurRadius: 28,
                  offset: Offset(0, 6),
                ),
                BoxShadow(
                  color: Color(0x66000000), // noir 40 %
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        // SC.stroke : blanc 18 % en sombre, bleu de marque 15 % en clair.
        border: Border.all(color: SC.stroke, width: 1),
      ),
      child: child,
    );
  }

  Widget _buildIdleBar() {
    final holding = _voice.state == VoiceRecState.holding;
    // Lowered: use only part of the bottom safe-area inset so the bar sits a
    // bit closer to the screen edge.
    return Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        4,
        12,
        // Nudged up very slightly (was 6) so the floating bar + photo button
        // sit a touch higher off the bottom edge.
        12 + MediaQuery.paddingOf(context).bottom * 0.4,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Row(
          // Le rond GIF / envoi reste collé en bas quand le champ grandit.
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              // Appui long sur le micro (1c) : toute la ligne devient la barre
              // d'enregistrement, de la même hauteur (54) pour ne pas faire
              // sauter la liste.
              child: holding ? _buildRecordingBar() : _fieldSurface(
                radius: 27,
                padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // La photo choisie, dans le champ : croix en haut à droite
                    // pour l'enlever ; c'est la flèche d'envoi qui l'envoie.
                    if (widget.photo != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 4),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.memory(
                                widget.photo!,
                                height: 120,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                            Positioned(
                              top: -8,
                              right: -8,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: widget.sending ? null : widget.onClearPhoto,
                                child: Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.75),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.6),
                                      width: 1.2,
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Row(
                  // En bas quand le champ grandit : la photo reste à l'aise.
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      // Comme Instagram : le champ grandit avec le texte (de 50
                      // jusqu'à 5 lignes), puis défile au-delà. Il ne coupe
                      // plus un long message.
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 50),
                        child: TextField(
                          controller: widget.controller,
                          focusNode: _focus,
                          enabled: !widget.sending,
                          keyboardType: TextInputType.multiline,
                          minLines: 1,
                          maxLines: 5,
                          textAlignVertical: TextAlignVertical.center,
                          textCapitalization: TextCapitalization.sentences,
                          // Pas de champ « vide » fait d'espaces ou de retours à la
                          // ligne : il grandissait à deux lignes sans rien montrer.
                          inputFormatters: const [_NoBlankFormatter()],
                          cursorColor: SC.accentFg,
                          style: TextStyle(color: SC.textPrimary),
                          decoration: InputDecoration(
                            // Effacé dès que le champ a le focus.
                            // S'efface / revient en fondu avec le focus.
                            hintText: _hintFade.value == 0 ? null : _typedHint,
                            hintStyle: TextStyle(
                              color: SC.fg.withValues(
                                alpha: 0.55 *
                                    Curves.easeOut.transform(_hintFade.value),
                              ),
                              fontSize: 14,
                              height: 1.25,
                            ),
                            // Deux lignes au plus : « Écris en français, Lucía
                            // lit en espagnol » tient sur deux (maquette 1b).
                            hintMaxLines: 2,
                            filled: false,
                            contentPadding: const EdgeInsets.fromLTRB(
                              4,
                              6,
                              8,
                              6,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                          onSubmitted: (_) => widget.onSend(),
                        ),
                      ),
                    ),
                    // À droite, DANS le champ : le « + » (rond gris : photo,
                    // galerie, vidéo ou GIF) puis le quiz (rond jaune). Masqués
                    // pendant une modification : un texte ne se remplace pas.
                    if (widget.editing == null)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.sending ? null : widget.onSendImage,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 6, bottom: 5),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: SC.fg.withValues(alpha: 0.14),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.add_rounded,
                              size: 24,
                              color: SC.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    if (widget.editing == null && widget.onQuiz != null)
                      GestureDetector(
                        key: const ValueKey('quizButton'),
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.sending || widget.quizActive
                            ? null
                            : widget.onQuiz,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 6, bottom: 5),
                          child: Opacity(
                            opacity: widget.quizActive ? 0.4 : 1,
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: const BoxDecoration(
                                color: Color(0xFFF4FF1F),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.quiz_rounded,
                                size: 22,
                                color: Color(0xFF04123A),
                              ),
                            ),
                          ),
                        ),
                      ),                  ],
                ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            // Le rond jaune (1b) : le micro quand le champ est vide (appui
            // long = enregistrer), l'envoi dès qu'il y a du texte. Sur le web,
            // pas de micro : le rond GIF d'avant.
            if (_micMode)
              _MicButton(
                voice: _voice,
                rings: _rings,
                busy: widget.sending,
                recording: holding,
                onTap: _onMicTap,
                onStart: _onMicStart,
                onMove: _onMicMove,
                onEnd: _onMicEnd,
                onCancel: _onMicCancel,
              )
            else
              _CircleActionButton(
                send: _hasText || widget.photo != null,
                check: widget.editing != null,
                busy: widget.sending,
                // Modifier : coche, jamais le GIF ; champ vide = rien ne part.
                onTap: widget.sending
                    ? null
                    : (_hasText || widget.photo != null
                        ? widget.onSend
                        : (widget.editing != null ? null : widget.onSendGif)),
              ),
          ],
        ),
          // La capsule de verrouillage, au-dessus du rond (1c).
          if (holding)
            Positioned(
              right: 5,
              bottom: 92,
              child: _buildLockCapsule(),
            ),
        ],
      ),
    );
  }

  Widget _recDot({required bool paused}) {
    final opacity = paused ? 1.0 : 0.35 + 0.65 * _pulse.value;
    final color = paused ? SC.fg.withValues(alpha: 0.4) : const Color(0xFFFF4D4D);
    return Opacity(
      opacity: opacity,
      child: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: paused
              ? null
              : const [
                  BoxShadow(
                    color: Color(0xCCFF4D4D),
                    blurRadius: 10,
                  ),
                ],
        ),
      ),
    );
  }

  Widget _recTimer() => ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 38),
        child: Text(
          voiceTimer(_voice.elapsed),
          style: GoogleFonts.ibmPlexMono(
            color: SC.fg,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  /// 1c — la barre d'enregistrement : point rouge, minuteur, « Glisse pour
  /// annuler » qui suit le doigt.
  Widget _buildRecordingBar() {
    return _fieldSurface(
      radius: 27,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        height: 54,
        child: ListenableBuilder(
          listenable: Listenable.merge([_voice, _pulse, _sway, _drag]),
          builder: (context, _) {
            final dx = _drag.value.dx.clamp(-90.0, 0.0);
            // Au repos il oscille de 8 px vers la gauche ; sous le doigt il le
            // suit.
            final x = dx < -1 ? dx : -8 * _sway.value;
            return Row(
              children: [
                _recDot(paused: false),
                const SizedBox(width: 10),
                _recTimer(),
                Expanded(
                  child: Center(
                    child: Transform.translate(
                      offset: Offset(x, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chevron_left_rounded,
                            size: 20,
                            color: SC.fg.withValues(alpha: 0.62),
                          ),
                          Flexible(
                            child: Text(
                              AppStrings.t('voice_slide_cancel'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: SC.fg.withValues(alpha: 0.62),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// La capsule « glisse vers le haut pour verrouiller » (1c) : se remplit à
  /// mesure que le doigt monte.
  Widget _buildLockCapsule() {
    return IgnorePointer(
      child: SizedBox(
        width: 44,
        height: 98,
        child: GlassPanel(
          borderRadius: 22,
          child: ListenableBuilder(
            listenable: Listenable.merge([_drag, _sway]),
            builder: (context, _) {
              final p = (-_drag.value.dy / 70).clamp(0.0, 1.0);
              return Stack(
                children: [
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: FractionallySizedBox(
                      heightFactor: p,
                      widthFactor: 1,
                      child: ColoredBox(
                        color: SC.accent.withValues(alpha: 0.28),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Icon(
                          Icons.lock_rounded,
                          size: 20,
                          color: p >= 1
                              ? SC.accentFg
                              : SC.fg.withValues(alpha: 0.85),
                        ),
                        Transform.translate(
                          offset: Offset(0, -3 * _sway.value),
                          child: Icon(
                            Icons.keyboard_arrow_up_rounded,
                            size: 26,
                            color: SC.fg.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 1d — verrouillé : un panneau de verre. Minuteur et onde en direct, la
  /// ligne de traduction (si elle s'applique), puis poubelle / pause / envoi.
  Widget _buildLockedPanel() {
    final me = widget.myLang.trim().split('-').first;
    final peer = widget.peerLang.trim().split('-').first;
    final cross = widget.autoTranslate &&
        me.isNotEmpty &&
        peer.isNotEmpty &&
        me != peer &&
        widget.peerFirstName.isNotEmpty;
    final paused = _voice.state == VoiceRecState.paused;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        4,
        12,
        12 + MediaQuery.paddingOf(context).bottom * 0.4,
      ),
      child: _fieldSurface(
        radius: 32,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: ListenableBuilder(
          listenable: Listenable.merge([_voice, _pulse]),
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _recDot(paused: paused),
                  const SizedBox(width: 10),
                  _recTimer(),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: CustomPaint(
                        size: const Size(40 * 3 + 39 * 2, 30),
                        painter: _LiveWavePainter(
                          levels: _voice.levels,
                          color: SC.fg,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (cross)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Icon(Icons.translate_rounded, size: 16, color: SC.accentFg),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppStrings.t(
                            'voice_peer_reads',
                            args: {
                              'name': widget.peerFirstName,
                              'lang': _langName(peer),
                            },
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: SC.fg.withValues(alpha: 0.7),
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _lockedAction(
                      icon: Icons.delete_rounded,
                      iconColor: const Color(0xFFFF6B6B),
                      fill: const Color(0xFFFF4D4D).withValues(alpha: 0.16),
                      border: const Color(0xFFFF4D4D).withValues(alpha: 0.5),
                      onTap: () => unawaited(_discard()),
                    ),
                    _lockedAction(
                      icon: paused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                      iconColor: SC.fg,
                      fill: SC.fg.withValues(alpha: 0.10),
                      border: SC.fg.withValues(alpha: 0.18),
                      onTap: () => unawaited(
                        paused ? _voice.resume() : _voice.pause(),
                      ),
                    ),
                    _lockedAction(
                      icon: Icons.arrow_upward_rounded,
                      iconColor: SC.onAccent,
                      fill: SC.accent,
                      iconSize: 28,
                      busy: widget.sending,
                      onTap: widget.sending
                          ? null
                          : () => unawaited(_finishAndSend()),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lockedAction({
    required IconData icon,
    required Color iconColor,
    required Color fill,
    required VoidCallback? onTap,
    Color? border,
    double iconSize = 24,
    bool busy = false,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: fill,
          shape: BoxShape.circle,
          border: border == null ? null : Border.all(color: border, width: 1.2),
        ),
        child: Center(
          child: busy
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: iconColor,
                  ),
                )
              : Icon(icon, size: iconSize, color: iconColor),
        ),
      ),
    );
  }
}

/// L'onde en direct du panneau verrouillé : 40 barres de 3 px (2 px d'écart),
/// de 4 à 30 px selon le niveau, la plus récente à droite ; l'opacité monte de
/// 0,3 (gauche) à 1 (droite).
class _LiveWavePainter extends CustomPainter {
  _LiveWavePainter({required this.levels, required this.color});

  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const n = kVoiceLevelCount;
    const barW = 3.0;
    const gap = 2.0;
    final paint = Paint()..isAntiAlias = true;
    for (var i = 0; i < n; i++) {
      // Les niveaux arrivent un à un : tant qu'il en manque, la gauche reste plate.
      final k = i - (n - levels.length);
      final level = k >= 0 ? levels[k] : 0.0;
      final h = 4 + 26 * level;
      final x = size.width - n * barW - (n - 1) * gap + i * (barW + gap);
      paint.color = color.withValues(alpha: 0.3 + 0.7 * (i / (n - 1)));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, (size.height - h) / 2, barW, h),
          const Radius.circular(1.5),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LiveWavePainter old) =>
      old.levels.length != levels.length ||
      (levels.isNotEmpty && old.levels.isNotEmpty && old.levels.last != levels.last) ||
      old.color != color;
}

/// Le rond jaune quand le champ est vide (1b) : un micro. Appui long = on
/// enregistre (1c), tap = un rappel. Pendant l'enregistrement il grossit, passe
/// au dégradé de marque et trois ondes en sortent, au rythme de la voix.
class _MicButton extends StatelessWidget {
  const _MicButton({
    required this.voice,
    required this.rings,
    required this.busy,
    required this.recording,
    required this.onTap,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
  });

  final VoiceRecorder voice;
  final Animation<double> rings;
  final bool busy;
  final bool recording;
  final VoidCallback onTap;
  final GestureLongPressStartCallback onStart;
  final GestureLongPressMoveUpdateCallback onMove;
  final GestureLongPressEndCallback onEnd;
  final GestureLongPressCancelCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
            duration: const Duration(milliseconds: 250),
          ),
          (r) => r
            ..onLongPressStart = onStart
            ..onLongPressMoveUpdate = onMove
            ..onLongPressEnd = onEnd
            ..onLongPressCancel = onCancel,
        ),
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          () => TapGestureRecognizer(),
          (r) => r.onTap = onTap,
        ),
      },
      child: SizedBox(
        width: 46,
        height: 46,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (recording)
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: Listenable.merge([rings, voice]),
                  builder: (context, _) => Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      for (var k = 0; k < 3; k++) _ring(k / 3, voice.level),
                    ],
                  ),
                ),
              ),
            AnimatedScale(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutBack,
              scale: recording ? 54 / 46 : 1,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: recording ? null : SC.accent,
                  gradient: recording ? SC.outBubbleGradient : null,
                  boxShadow: recording
                      ? [
                          BoxShadow(
                            color: SC.brandBlue.withValues(alpha: 0.6),
                            blurRadius: 28,
                          ),
                        ]
                      : null,
                ),
                child: Center(
                  child: busy
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: SC.onAccent,
                          ),
                        )
                      : Icon(
                          Icons.mic_rounded,
                          size: recording ? 30 : 24,
                          color: recording ? Colors.white : SC.onAccent,
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Une onde : bordure de 1,5 px bleu de marque, déphasée d'un tiers, qui
  /// grandit de 1,2 à (1,8 + niveau × 0,9) en s'effaçant.
  Widget _ring(double phase, double level) {
    final t = (rings.value + phase) % 1.0;
    final eased = Curves.easeOut.transform(t);
    final scale = 1.2 + (1.8 + level * 0.9 - 1.2) * eased;
    return Opacity(
      opacity: (0.75 * (1 - eased)).clamp(0.0, 1.0),
      child: Transform.scale(
        scale: scale,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: SC.brandBlue, width: 1.5),
          ),
        ),
      ),
    );
  }
}

/// Refuse un texte fait uniquement d'espaces / de retours à la ligne : la
/// touche Entrée (multiligne) sur un champ vide ajoutait une 2e ligne invisible,
/// et la barre restait agrandie alors que « GIF » indiquait un champ vide.
class _NoBlankFormatter extends TextInputFormatter {
  const _NoBlankFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isNotEmpty && newValue.text.trim().isEmpty) {
      return const TextEditingValue();
    }
    return newValue;
  }
}

class _CircleActionButton extends StatelessWidget {
  const _CircleActionButton({
    required this.send,
    required this.busy,
    required this.onTap,
    this.check = false,
  });

  /// Text typed → the send arrow; empty field → « GIF ».
  final bool send;
  final bool busy;
  final VoidCallback? onTap;

  /// Mode « modifier » : la coche (taille 30) remplace la flèche, et le rond
  /// s'éteint (40 %) tant que le champ est vide.
  final bool check;

  @override
  Widget build(BuildContext context) {
    // Le rond d'origine : jaune plein 46, icône GIF (flèche d'envoi dès
    // qu'il y a du texte).
    return Opacity(
      opacity: check && !send ? 0.4 : 1,
      child: _circle(),
    );
  }

  Widget _circle() {
    return Material(
      color: SC.accent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 46,
          height: 46,
          child: Center(
            child: busy
                ? SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: SC.onAccent,
                    ),
                  )
                // Champ vide : le mot « GIF » ; dès qu'il y a du texte : la flèche
                // d'envoi (fondu entre les deux).
                : AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutBack,
                    transitionBuilder: (child, anim) => ScaleTransition(
                      scale: anim,
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                    child: check
                        ? Icon(
                            Icons.check_rounded,
                            key: const ValueKey('check'),
                            color: SC.onAccent,
                            size: 30,
                          )
                        : send
                        ? Icon(
                            Icons.send_rounded,
                            key: const ValueKey('send'),
                            color: SC.onAccent,
                            size: 22,
                          )
                        : Text(
                            'GIF',
                            key: const ValueKey('gif'),
                            style: popupDisplay(
                              fontSize: 14,
                              letterSpacing: 0.2,
                              color: SC.onAccent,
                            ),
                          ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The translation switch, under the header (8c): « 文A Traduction JA → FR ⬤ ».
/// On = brand gradient, yellow icon and track; off = faint glass.
/// À l'ouverture : posée d'emblée, SANS animation, avec « JA → FR » ; puis
/// « JA → FR » se referme (seule animation) et le toggle se colle à « Traduction ».
class _TranslatePill extends StatefulWidget {
  const _TranslatePill({
    required this.active,
    required this.fromLang,
    required this.toLang,
    required this.onTap,
  });

  final bool active;

  /// Peer's language → mine: what the switch translates (« JA → FR »).
  final String fromLang;
  final String toLang;
  final VoidCallback onTap;

  /// 6 above + 36: the room the header reserves for it.
  static const double blockHeight = 42;

  @override
  State<_TranslatePill> createState() => _TranslatePillState();
}

class _TranslatePillState extends State<_TranslatePill>
    with TickerProviderStateMixin {
  // Aucune animation à l'arrivée sur la page : la pastille est posée d'emblée
  // (value 1 = fin de la chute). Seule animation : « JA → FR » qui se referme.
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 1.0,
  );
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );
  bool _showPair = true;
  double _turns = 0;
  Timer? _pairTimer;

  @override
  void initState() {
    super.initState();
    _pairTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) setState(() => _showPair = false);
    });
  }

  @override
  void didUpdateWidget(covariant _TranslatePill old) {
    super.didUpdateWidget(old);
    if (!old.active && widget.active) {
      _pop.forward(from: 0);
      setState(() => _turns += 1);
    }
  }

  @override
  void dispose() {
    _pairTimer?.cancel();
    _in.dispose();
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final from = widget.fromLang.trim().split('-').first.toUpperCase();
    final to = widget.toLang.trim().split('-').first.toUpperCase();
    final pair = from.isNotEmpty && to.isNotEmpty && from != to
        ? '$from → $to'
        : '';
    // Actif : texte blanc sur le dégradé bleu ; inactif : encre (clair) ou blanc 60 %.
    final fg = active ? Colors.white : SC.fgA(0.6);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Center(
        child: AnimatedBuilder(
          animation: Listenable.merge([_in, _pop]),
          builder: (context, _) {
            final drop = Curves.easeOutBack
                .transform(const Interval(0, 0.7).transform(_in.value));
            final fade = const Interval(0, 0.3).transform(_in.value);
            final reveal = Curves.easeOutCubic
                .transform(const Interval(0.4, 1).transform(_in.value));
            final bump = 1 + 0.08 * math.sin(math.pi * _pop.value);
            final ring = _pop.value;

            return Opacity(
              opacity: fade,
              child: Transform.translate(
                offset: Offset(0, (1 - drop) * -44),
                child: Transform.scale(
                  scale: (0.5 + 0.5 * drop) * bump,
                  child: Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      if (ring > 0 && ring < 1)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Transform.scale(
                              scaleX: 1 + 0.9 * ring,
                              scaleY: 1 + 1.6 * ring,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: SC.brandCyan.withValues(
                                      alpha: 0.8 * (1 - ring),
                                    ),
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      PadTap(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onTap,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          height: 36,
                          padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
                          decoration: BoxDecoration(
                            gradient: active ? SC.brandGradient : null,
                            color: active ? null : SC.fg.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: SC.stroke
                                  .withValues(alpha: active ? 0.3 : 0.2),
                            ),
                            boxShadow: active
                                ? [
                                    BoxShadow(
                                      color: SC.brandBlue
                                          .withValues(alpha: 0.55),
                                      blurRadius: 22,
                                      spreadRadius: -6,
                                    ),
                                  ]
                                : const [],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AnimatedRotation(
                                turns: _turns,
                                duration: const Duration(milliseconds: 700),
                                curve: Curves.easeOutBack,
                                child: Icon(
                                  Icons.translate_rounded,
                                  size: 18,
                                  color: active
                                      ? SC.accent
                                      : SC.fg.withValues(alpha: 0.6),
                                ),
                              ),
                              // « Traduction » : se déploie à l'arrivée, reste.
                              ClipRect(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: reveal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(width: 9),
                                      Text(
                                        AppStrings.t('call_lang_translation'),
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          color: fg,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              // « JA → FR » : disparaît après ~2,4 s.
                              if (pair.isNotEmpty)
                                TweenAnimationBuilder<double>(
                                  tween: Tween(end: _showPair ? 1.0 : 0.0),
                                  duration: const Duration(milliseconds: 600),
                                  curve: Curves.easeOutCubic,
                                  builder: (_, v, child) => ClipRect(
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: reveal * v,
                                      child: Opacity(opacity: v, child: child),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(width: 9),
                                      Text(
                                        pair,
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          color: fg,
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              // The switch: 38×24 track, 18 knob — toujours là.
                              ClipRect(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: reveal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(width: 9),
                                      AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 200),
                                        width: 38,
                                        height: 24,
                                        padding: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(
                                          color: active
                                              ? SC.accent
                                              : SC.fg.withValues(alpha: 0.22),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: AnimatedAlign(
                                          duration:
                                              const Duration(milliseconds: 500),
                                          curve: Curves.easeOutBack,
                                          alignment: active
                                              ? Alignment.centerRight
                                              : Alignment.centerLeft,
                                          child: Container(
                                            width: 18,
                                            height: 18,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: active
                                                  ? SC.onAccent
                                                  : SC.fg,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// « Hello » in each language — the two floating pills of the empty thread.
const Map<String, String> _kHello = {
  'fr': 'Salut',
  'en': 'Hello',
  'es': 'Hola',
  'de': 'Hallo',
  'it': 'Ciao',
  'pt': 'Olá',
  'nl': 'Hoi',
  'ar': 'مرحبا',
  'ru': 'Привет',
  'zh': '你好',
  'ja': 'こんにちは',
  'ko': '안녕하세요',
  'pl': 'Cześć',
  'tr': 'Merhaba',
  'uk': 'Привіт',
  'hi': 'नमस्ते',
};

/// A second way to say hello, for when both sides speak the same language.
const Map<String, String> _kHi = {
  'fr': 'Bonjour',
  'en': 'Hi',
  'es': 'Buenas',
  'de': 'Guten Tag',
  'it': 'Buongiorno',
  'pt': 'Oi',
  'nl': 'Goedendag',
  'ar': 'أهلاً',
  'ru': 'Здравствуй',
  'zh': '您好',
  'ja': 'どうも',
  'ko': '안녕',
  'pl': 'Dzień dobry',
  'tr': 'Selam',
  'uk': 'Вітаю',
  'hi': 'नमस्कार',
};

String _hi(String lang) =>
    _kHi[lang.trim().split('-').first.toLowerCase()] ?? 'Hi';

/// Never written to each other yet (8c, 3b): the peer's photo with three
/// blue waves rippling out, « hello » in their language (yellow) and in
/// mine (glass), and an invitation to write first.
class _EmptyThread extends StatefulWidget {
  const _EmptyThread({
    required this.peerName,
    required this.photoUrl,
    required this.peerLang,
    required this.myLang,
    required this.verified,
  });

  /// Le profil porte la pastille : la capsule se pose sous sa photo.
  final bool verified;

  final String peerName;
  final String photoUrl;
  final String peerLang;
  final String myLang;

  @override
  State<_EmptyThread> createState() => _EmptyThreadState();
}

class _EmptyThreadState extends State<_EmptyThread>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waves = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();

  @override
  void dispose() {
    _waves.dispose();
    super.dispose();
  }

  static String _hello(String lang) =>
      _kHello[lang.trim().split('-').first.toLowerCase()] ?? '';

  @override
  Widget build(BuildContext context) {
    final theirs = _hello(widget.peerLang);
    var mine = _hello(widget.myLang);
    // Même langue des deux côtés : la 2e pastille dit « bonjour » autrement.
    if (mine == theirs) mine = _hi(widget.myLang);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 300,
          height: 300,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Three waves, a third of a cycle apart.
              AnimatedBuilder(
                animation: _waves,
                builder: (_, _) => Stack(
                  alignment: Alignment.center,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Builder(
                        builder: (_) {
                          final p = (_waves.value + i / 3) % 1;
                          final eased = Curves.easeOut.transform(p);
                          return Opacity(
                            opacity: (1 - eased) * 0.8,
                            child: Transform.scale(
                              scale: 0.6 + eased,
                              child: Container(
                                width: 150,
                                height: 150,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: SC.brandBlue,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
              // La photo, et sous elle la pastille en capsule (grande photo) :
              // elle déborde de l'anneau, donc une pile qui ne rogne pas.
              Stack(
                clipBehavior: Clip.none,
                children: [
              Container(
                width: 132,
                height: 132,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF222222),
                  border: Border.all(color: SC.brandBlue, width: 3),
                ),
                // La photo est découpée en CERCLE à l'intérieur de l'anneau
                // (126 = 132 − 2×3). Découpée par le cercle extérieur, son
                // carré recouvrait l'anneau en diagonale et le bleu ne restait
                // visible que par morceaux.
                child: ClipOval(
                  child: widget.photoUrl.isNotEmpty
                      ? Image(
                          image: cachedImage(
                            widget.photoUrl,
                            decodeWidth: decodeWidthFor(context, 126),
                          ),
                          gaplessPlayback: true,
                          width: 126,
                          height: 126,
                          fit: BoxFit.cover,
                          alignment: const Alignment(0, -0.44),
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        )
                      : Center(
                          child: ProfileAvatar(
                            displayName: widget.peerName,
                            avatarUrl: null,
                            size: 126,
                            fontSize: 48,
                          ),
                        ),
                ),
              ),
                  // La pastille « Vérifié » à sa place, comme sur les autres
                  // photos : en bas à droite, posée sur le bord du rond (le point
                  // à 45° d'un cercle de 132 est à ~19 px du coin du carré ; la
                  // pastille fait ~24).
                  if (widget.verified)
                    Positioned(
                      right: 7,
                      bottom: 7,
                      child: SwaycoSealCorner(ringColor: SC.bg),
                    ),
                ],
              ),
              if (theirs.isNotEmpty)
                Positioned(
                  left: 32,
                  top: 76,
                  child: Transform.rotate(
                    angle: -8 * math.pi / 180,
                    child: _HelloPill(text: theirs, yellow: true),
                  ),
                ),
              if (mine.isNotEmpty)
                // Sous le coin de la photo : ni sur le rond, ni sur la pastille.
                Positioned(
                  right: 30,
                  bottom: 50,
                  child: Transform.rotate(
                    angle: 6 * math.pi / 180,
                    child: _HelloPill(text: mine, yellow: false),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Text(
            AppStrings.t('no_messages'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: SC.textPrimary.withValues(alpha: 0.7),
              fontSize: 15,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

/// L'autre écrit : une bulle de message reçu avec trois points qui ondulent.
/// En boucle sur 4 s : elle apparaît, reste, s'efface, laisse la place vide
/// une demi-seconde, puis revient.
class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with TickerProviderStateMixin {
  late final AnimationController _cycle = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat();

  /// Les points ne suivent pas le cycle : ils ondulent en continu.
  late final AnimationController _dots = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _cycle.dispose();
    _dots.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = SC.light ? const Color(0x9904123A) : SC.fg;
    return AnimatedBuilder(
      animation: _cycle,
      builder: (context, child) {
        final t = _cycle.value;
        // Entrée (avec dépassement), pause, sortie, puis rien.
        final double shown;
        if (t < .07) {
          shown = Curves.easeOutBack.transform(t / .07);
        } else if (t < .80) {
          shown = 1;
        } else if (t < .88) {
          shown = 1 - Curves.easeIn.transform((t - .80) / .08);
        } else {
          shown = 0;
        }
        final entering = t < .07;
        final from = entering ? .6 : .9;
        return Transform.translate(
          offset: Offset(0, entering ? 8 * (1 - shown) : 0),
          child: Transform.scale(
            scale: from + (1 - from) * shown,
            alignment: Alignment.bottomLeft,
            child: Opacity(opacity: shown.clamp(0.0, 1.0), child: child),
          ),
        );
      },
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 17),
        decoration: BoxDecoration(
          color: SC.msgInBg,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
            bottomRight: Radius.circular(20),
          ),
          border: Border.all(color: SC.msgInBorder),
          boxShadow: SC.msgInShadow,
        ),
        child: AnimatedBuilder(
          animation: _dots,
          builder: (_, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 5),
                Builder(
                  builder: (_) {
                    // 0,15 s de décalage ; la montée tient sur 60 % du temps.
                    final p = (_dots.value - i * 0.125) % 1;
                    final wave = p < 0.6 ? math.sin(p / 0.6 * math.pi) : 0.0;
                    return Transform.translate(
                      offset: Offset(0, -5 * wave),
                      child: Opacity(
                        opacity: (0.4 + 0.6 * wave).clamp(0.0, 1.0),
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: ink,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _HelloPill extends StatelessWidget {
  const _HelloPill({required this.text, required this.yellow});

  final String text;
  final bool yellow;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: yellow ? SC.accent : SC.fg.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: yellow
            ? null
            : Border.all(color: SC.stroke.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: yellow ? SC.onAccent : SC.fg,
          fontSize: 13,
          fontWeight: yellow ? FontWeight.w800 : FontWeight.w700,
        ),
      ),
    );
  }
}

/// Full-screen white shimmer that sweeps from left to right when the
/// translate toggle is activated. Driven by a one-shot AnimationController
/// kept on [_ChatThreadScreenState]; idle the rest of the time so it paints
/// nothing and stays free.
class _ActivationWaveOverlay extends StatelessWidget {
  const _ActivationWaveOverlay({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (_, child) {
        final t = animation.value;
        if (t == 0 || t == 1) return const SizedBox.shrink();
        // Slide a soft white gradient from off-screen-bottom (+1.2) to
        // off-screen-top (-1.2), expressed as a fractional offset of the
        // overlay's own height.
        final dy = 1.2 - 2.4 * t;
        // Quick fade-in / fade-out so the band never appears or disappears
        // abruptly at the edges of the sweep.
        final fade = (t < 0.15) ? t / 0.15 : (t > 0.85 ? (1 - t) / 0.15 : 1.0);
        final wave = SC.light ? SC.brandBlue : Colors.white;
        return ClipRect(
          child: FractionalTranslation(
            translation: Offset(0, dy),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.35, 0.5, 0.65, 1.0],
                  // La vague : reflet blanc en sombre (comme avant) ; en clair le blanc
                  // ne se verrait pas sur le fond, elle est bleue.
                  colors: [
                    wave.withValues(alpha: 0),
                    wave.withValues(alpha: (SC.light ? 0.14 : 0.10) * fade),
                    wave.withValues(alpha: (SC.light ? 0.34 : 0.28) * fade),
                    wave.withValues(alpha: (SC.light ? 0.14 : 0.10) * fade),
                    wave.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      color: Color(0xFFE53935).withValues(alpha: 0.18),
      child: Text(
        message,
        style: const TextStyle(
          color: Color(0xFFFFAB91),
          fontSize: 12,
          height: 1.35,
        ),
      ),
    );
  }
}


/// Demande « {name} veut t'ecrire. Tu acceptes ? » : remplace le champ de
/// saisie sous un message special recu. Refuser la fait simplement disparaitre ;
/// Accepter rend le champ et envoie une demande d'ami a l'expediteur.
class _SpecialRequestBlock extends StatelessWidget {
  const _SpecialRequestBlock({
    required this.name,
    required this.busy,
    required this.onAccept,
    required this.onRefuse,
  });

  final String name;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onRefuse;

  @override
  Widget build(BuildContext context) {
    final light = SC.light;
    final ink = light ? SC.textPrimary : Colors.white;
    final bottom = MediaQuery.paddingOf(context).bottom;
    Widget button({
      required String label,
      required VoidCallback? onTap,
      required Color fill,
      required Color border,
      required Color fg,
      List<BoxShadow>? shadow,
    }) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 50,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(999),
            border: border == Colors.transparent
                ? null
                : Border.all(color: border),
            boxShadow: shadow,
          ),
          child: Text(label, style: popupDisplay(fontSize: 14, color: fg)),
        ),
      );
    }

    final body = Container(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      decoration: BoxDecoration(
        color: light ? Colors.white : Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: light
              ? const Color(0x381F5EFF)
              : Colors.white.withValues(alpha: 0.22),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: light
                ? const Color(0x801F5EFF)
                : Colors.black.withValues(alpha: 0.7),
            blurRadius: 40,
            spreadRadius: -16,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppStrings.t('special_req_title', args: {'name': name}),
            style: popupDisplay(fontSize: 16, color: ink),
          ),
          const SizedBox(height: 6),
          Text(
            AppStrings.t('special_req_body'),
            style: TextStyle(
              color: ink.withValues(alpha: light ? 0.7 : 0.75),
              fontSize: 13.5,
              height: 1.45,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: button(
                  label: AppStrings.t('special_req_refuse'),
                  onTap: busy ? null : onRefuse,
                  fill: light
                      ? const Color(0x141F5EFF)
                      : Colors.white.withValues(alpha: 0.12),
                  border: light
                      ? const Color(0x401F5EFF)
                      : Colors.white.withValues(alpha: 0.30),
                  fg: ink,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 12,
                child: button(
                  label: AppStrings.t('special_req_accept'),
                  onTap: busy ? null : onAccept,
                  fill: SC.accent,
                  border: Colors.transparent,
                  fg: SC.onAccent,
                  shadow: [
                    BoxShadow(
                      color: SC.accent.withValues(alpha: 0.6),
                      blurRadius: 24,
                      spreadRadius: -10,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, 26 + bottom * 0.4),
      child: light
          ? body
          : ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: body,
              ),
            ),
    );
  }
}
