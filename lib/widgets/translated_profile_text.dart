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
  /// l'original en attendant), et « voir l'original » juste après la phrase.
  /// Seul ce lien prend le toucher.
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

  /// Le texte puis, quelques pixels plus loin, le lien. Un texte trop long est
  /// coupé par « … » pour que le lien tienne dans les [maxLines] lignes. La
  /// place du lien est réservée dans le paragraphe et le lien posé par-dessus :
  /// le paragraphe laisse ainsi passer le toucher à la carte.
  Widget _withLink(BuildContext context, double maxWidth, Color base) {
    const gap = 7.0;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final defaults = DefaultTextStyle.of(context).style;
    final style = defaults.merge(widget.style);
    final label =
        AppStrings.t(_original ? 'msg_see_translation' : 'msg_see_original');
    final linkStyle = defaults.merge(TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w800,
      color: base.withValues(alpha: 0.72),
      shadows: widget.style?.shadows,
    ));

    final linkPainter = TextPainter(
      text: TextSpan(text: label, style: linkStyle),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout(maxWidth: maxWidth);
    final hole = Size(
      (linkPainter.width + gap).clamp(0, maxWidth).toDouble(),
      linkPainter.height,
    );
    linkPainter.dispose();

    // Le paragraphe agrandit lui-même la place réservée avec le texte.
    final fontSize = style.fontSize ?? 14;
    final factor = scaler.scale(fontSize) / fontSize;
    final spot = SizedBox(width: hole.width / factor, height: hole.height / factor);

    final full = (_original ? widget.text : _shown).characters;
    InlineSpan span(String t) => TextSpan(
          style: style,
          children: [
            TextSpan(text: t),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: spot,
            ),
          ],
        );
    final painter = TextPainter(
      textDirection: direction,
      textScaler: scaler,
      maxLines: widget.maxLines,
    );
    bool fits(String t) {
      painter
        ..text = span(t)
        ..setPlaceholderDimensions([
          PlaceholderDimensions(
            size: hole,
            alignment: PlaceholderAlignment.middle,
          ),
        ])
        ..layout(maxWidth: maxWidth);
      return !painter.didExceedMaxLines;
    }

    var shown = full.toString();
    if (!fits(shown)) {
      var low = 0;
      var high = full.length;
      while (low < high) {
        final mid = (low + high + 1) ~/ 2;
        if (fits('${full.take(mid).toString().trimRight()}…')) {
          low = mid;
        } else {
          high = mid - 1;
        }
      }
      shown = '${full.take(low).toString().trimRight()}…';
      fits(shown);
    }
    final at = painter.inlinePlaceholderBoxes!.first;
    painter.dispose();
    final rtl = direction == TextDirection.rtl;

    return SizedBox(
      width: maxWidth,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          IgnorePointer(
            child: Text.rich(
              span(shown),
              textAlign: widget.textAlign,
              maxLines: widget.maxLines,
              overflow: widget.overflow,
            ),
          ),
          Positioned(
            left: at.left,
            top: at.top - 4,
            width: hole.width,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _original = !_original),
              child: Padding(
                padding: EdgeInsets.only(
                  top: 4,
                  bottom: 4,
                  left: rtl ? 0 : gap,
                  right: rtl ? gap : 0,
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: linkStyle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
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
      // Le lien collé après le dernier mot, comme « Lire la suite ».
      return LayoutBuilder(
        builder: (context, box) => _withLink(context, box.maxWidth, base),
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
