import 'package:flutter/widgets.dart';

import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'app_model.dart';

/// Asks for a name. Return takes it, Esc gives up.
class NameDialog extends StatefulWidget {
  const NameDialog(this.app, this.prompt, {super.key});
  final AppModel app;
  final NamePrompt prompt;

  @override
  State<NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<NameDialog> {
  late String _name = widget.prompt.initial;

  void _done([String? name]) => widget.app.answerPrompt(name ?? _name);

  @override
  Widget build(BuildContext context) {
    final app = widget.app, p = Palette.of(context);
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.answerPrompt(null),
        child: ColoredBox(
          color: p.veil,
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Appear(
                child: Floating(
                  width: 360,
                  padding: Sizes.sheet,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.prompt.title,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 12),
                      Field(
                        hint: 'Name',
                        initial: widget.prompt.initial,
                        autofocus: true,
                        onTyping: app.setTyping,
                        onChanged: (to) => _name = to,
                        onSubmitted: _done,
                        onEscape: () => app.answerPrompt(null),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton('Cancel', onTap: () => app.answerPrompt(null)),
                          const SizedBox(width: 6),
                          TextButton(widget.prompt.action, isMain: true, onTap: _done),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
