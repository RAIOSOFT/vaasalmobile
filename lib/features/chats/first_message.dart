import 'package:material_ui/material_ui.dart';

import '../../core/widgets.dart';

/// Asks for the message that starts a conversation. [ideas] are ready-made questions to tap.
class FirstMessage extends StatefulWidget {
  const FirstMessage(this.to, this.onSend, {super.key, required this.hint, this.about, this.ideas = const []});
  final String to, hint;
  final Widget? about;
  final List<String> ideas;
  final Future<void> Function(String text) onSend;
  @override
  State<FirstMessage> createState() => _FirstMessageState();
}

class _FirstMessageState extends State<FirstMessage> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Message ${widget.to}',
        saveLabel: 'Send',
        onSave: () => widget.onSend(_text.text.trim()),
        children: [
          ?widget.about,
          if (widget.ideas.isNotEmpty)
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final idea in widget.ideas) ActionChip(label: Text(idea), onPressed: () => _text.text = idea),
            ]),
          AppField('Message', _text, required: true, lines: 5, hint: widget.hint),
        ],
      );
}
