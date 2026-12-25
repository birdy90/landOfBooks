import 'package:flutter/widgets.dart';

import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'app_model.dart';

/// Asks for the password of a book. It goes to the reader and is forgotten here.
class PasswordSheet extends StatefulWidget {
  const PasswordSheet(this.app, this.tab, {super.key});
  final AppModel app;
  final BookTab tab;

  @override
  State<PasswordSheet> createState() => _PasswordSheetState();
}

class _PasswordSheetState extends State<PasswordSheet> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.app.setTyping(this, true);
      _focus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(PasswordSheet old) {
    super.didUpdateWidget(old);
    if (!widget.tab.isOpening && widget.tab.isRefused) _focus.requestFocus();
  }

  void _send() {
    final password = _text.text;
    if (password.isEmpty || widget.tab.isOpening) return;
    _text.clear();
    widget.app.unlock(widget.tab, password);
  }

  @override
  void dispose() {
    final app = widget.app;
    WidgetsBinding.instance.addPostFrameCallback((_) => app.setTyping(this, false));
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context), tab = widget.tab;
    return Center(
      child: Appear(
        child: Floating(
          width: 400,
          padding: Sizes.sheet,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '“${tab.entry.book.title}” is protected',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                tab.isRefused
                    ? 'This password is not right. Try again.'
                    : 'Enter its password. It is not saved.',
                style: TextStyle(color: tab.isRefused ? p.warning : p.quiet, height: 1.35),
              ),
              const SizedBox(height: 14),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _focus.requestFocus,
                child: ListenableBuilder(
                  listenable: _focus,
                  builder: (context, child) => Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      color: p.hover,
                      border: Border.all(color: _focus.hasFocus ? p.accent : p.line),
                      borderRadius: BorderRadius.circular(Sizes.radius),
                    ),
                    child: child,
                  ),
                  child: EditableText(
                    controller: _text,
                    focusNode: _focus,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: TextStyle(fontFamily: uiFont, fontSize: 13, color: p.ink),
                    cursorColor: p.accent,
                    backgroundCursorColor: p.faint,
                    selectionColor: p.selection,
                    onSubmitted: (_) => _send(),
                    // Keeps the focus after Return.
                    onEditingComplete: () {},
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton('Cancel', onTap: () => widget.app.close(tab)),
                  const SizedBox(width: 6),
                  TextButton('Open', isMain: true, onTap: _send),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
