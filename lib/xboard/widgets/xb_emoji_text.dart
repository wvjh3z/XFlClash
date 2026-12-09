import 'package:emoji_regex/emoji_regex.dart';
import 'package:fl_clash/ui/fonts.dart' show FontFamily;
import 'package:material_ui/material_ui.dart';

/// Xboard-only aligned text. Keep Twemoji confined to emoji spans so ordinary
/// digits retain their text font. Upstream EmojiText remains unmodified.
class XbEmojiText extends StatelessWidget {
  const XbEmojiText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  /// Use the same emoji spans when measuring and painting a node name.
  static TextSpan span(String text, TextStyle effectiveStyle) {
    final spans = <TextSpan>[];
    var last = 0;
    for (final match in emojiRegex().allMatches(text)) {
      if (match.start > last) {
        spans.add(
          TextSpan(
            text: text.substring(last, match.start),
            style: effectiveStyle,
          ),
        );
      }
      spans.add(
        TextSpan(
          text: match.group(0),
          style: effectiveStyle.copyWith(fontFamily: FontFamily.twEmoji.value),
        ),
      );
      last = match.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: effectiveStyle));
    }
    return TextSpan(style: effectiveStyle, children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    return RichText(
      textScaler: MediaQuery.of(context).textScaler,
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.clip,
      textAlign: textAlign ?? TextAlign.start,
      text: span(text, effectiveStyle),
    );
  }
}
