import '../services/app_strings.dart';
import 'package:flutter/material.dart';

import '../services/profile_text_i18n.dart';

/// Shows [text] immediately, then swaps in a translation when the viewer's
/// language differs from [fromLang] (with [toggle], waits for the translation
/// instead). Failures keep the original.
class TranslatedProfileText extends StatefulWidget {
  const TranslatedProfileText({
    super.key,
    required this.text,
    required this.profileId,
    required this.field,
    this.fromLang = '',
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.showNote = false,
    this.toggle = false,
  });

  final String text;
  final String profileId;
  final String field;
  final String fromLang;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  /// Une petite ligne « Traduit automatiquement » sous le texte, seulement
  /// quand il a VRAIMENT été traduit (le texte affiché diffère de l'original).
  final bool showNote;

  /// Comme sur les réseaux sociaux : la traduction directement (jamais
  /// l'original en attendant), et « voir l'original » à droite, au bout de la
  /// phrase. Seul ce lien prend le toucher.
  final bool toggle;

  @override
  State<TranslatedProfileText> createState() => _TranslatedProfileTextState();
}

class _TranslatedProfileTextState extends State<TranslatedProfileText> {
  late String _shown;
  bool _pending = false;
  bool _original = false;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  void _reset() {
    final ready = peekProfileText(
      text: widget.text,
      profileId: widget.profileId,
      field: widget.field,
      fromLang: widget.fromLang,
    );
    _shown = ready ?? widget.text;
    _pending = ready == null;
    _original = false;
    _load();
  }

  @override
  void didUpdateWidget(covariant TranslatedProfileText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.profileId != widget.profileId ||
        oldWidget.field != widget.field ||
        oldWidget.fromLang != widget.fromLang) {
      _reset();
    }
  }

  Future<void> _load() async {
    final translated = await translateProfileText(
      text: widget.text,
      profileId: widget.profileId,
      field: widget.field,
      fromLang: widget.fromLang,
    );
    if (!mounted || (!_pending && translated == _shown)) return;
    setState(() {
      _shown = translated;
      _pending = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(
      _original ? widget.text : _shown,
      style: widget.style,
      textAlign: widget.textAlign,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
    final base = widget.style?.color ?? Colors.white;
    if (widget.toggle) {
      // En attente : la place est gardée, le texte reste invisible.
      final body = IgnorePointer(
        child: Opacity(opacity: _pending ? 0 : 1, child: text),
      );
      if (_shown == widget.text) return body;
      // Le lien à droite, sur la dernière ligne de la phrase.
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: body),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _original = !_original),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 0, 1),
              child: Text(
                AppStrings.t(
                  _original ? 'msg_see_translation' : 'msg_see_original',
                ),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: base.withValues(alpha: 0.72),
                  shadows: widget.style?.shadows,
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (!widget.showNote || _shown == widget.text) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        text,
        const SizedBox(height: 4),
        Text(
          AppStrings.t('bio_auto_translated'),
          style: TextStyle(
            fontSize: 11,
            fontStyle: FontStyle.italic,
            color: base.withValues(alpha: 0.55),
          ),
        ),
      ],
    );
  }
}
