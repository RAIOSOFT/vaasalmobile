import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

/// "2:05 PM" today, with the date before that.
String sentTime(int at) {
  final date = DateTime.fromMillisecondsSinceEpoch(at);
  return isoDate(date) == isoDate(today()) ? clock(at) : '${day(date)}, ${clock(at)}';
}

/// One message, on the right when it is this person's own. [children] take their colours from a
/// context inside the bubble.
class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.mine, required this.time, required this.children, this.onLongPress, this.sentAt});
  final bool mine;
  final String time;
  final List<Widget> children;
  final VoidCallback? onLongPress;

  /// A message sent this moment slides in.
  final int? sentAt;

  @override
  Widget build(BuildContext context) {
    final bubble = Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .8),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 9),
          decoration: BoxDecoration(
              color: mine ? context.colors.primary : context.colors.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(20).copyWith(
                  bottomRight: mine ? const Radius.circular(6) : null, bottomLeft: mine ? null : const Radius.circular(6))),
          child: Theme(
            data: mine ? _onPrimary(Theme.of(context)) : Theme.of(context),
            child: Builder(
              builder: (context) => DefaultTextStyle(
                style: context.text.bodyMedium!,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                  ...children,
                  Text(time, style: context.text.labelSmall?.copyWith(color: context.tones.muted)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    return sentAt != null && now - sentAt! < 1500 ? Appear(child: bubble) : bubble;
  }

  static ThemeData _onPrimary(ThemeData theme) {
    final on = theme.colorScheme.onPrimary, soft = on.withValues(alpha: .82);
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(primary: on, onSurface: on, onSurfaceVariant: soft),
      textTheme: theme.textTheme.apply(bodyColor: on, displayColor: on),
      extensions: [Tones(success: on, warning: on, danger: on, muted: soft)],
    );
  }
}

/// Something that happened, said by the app in the middle of a chat.
class ChatNote extends StatelessWidget {
  const ChatNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 16),
      child: Text(text, style: context.text.labelSmall?.copyWith(color: context.tones.muted), textAlign: TextAlign.center));
}

class MessageBar extends StatelessWidget {
  const MessageBar({super.key, required this.controller, required this.onSend, this.leading, this.hint = 'Write a message'});
  final TextEditingController controller;
  final VoidCallback onSend;
  final String hint;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Material(
        color: context.colors.surfaceContainerLowest,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(leading == null ? 12 : 4, 8, 6, 8),
            child: Row(children: [
              ?leading,
              Expanded(
                child: TextField(
                    controller: controller,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: pillInput(context, hint)),
              ),
              IconButton(tooltip: 'Send', icon: Icon(Icons.arrow_circle_up, size: 34, color: context.colors.primary), onPressed: onSend),
            ]),
          ),
        ),
      );
}
