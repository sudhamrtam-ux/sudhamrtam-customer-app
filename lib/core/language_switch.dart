import 'package:flutter/material.dart';

import 'lang.dart';

/// "English | తెలుగు", for the sign-in screen.
class LanguageSwitch extends StatelessWidget {
  const LanguageSwitch({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appLanguage,
    builder: (context, _) => SegmentedButton<AppLanguage>(
      key: const Key('language-switch'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: AppLanguage.english, label: Text('English')),
        ButtonSegment(value: AppLanguage.telugu, label: Text('తెలుగు')),
      ],
      selected: {appLanguage.value},
      onSelectionChanged: (s) => appLanguage.set(s.first),
    ),
  );
}

/// Rebuilds everything below it, pages already open included, when the
/// language changes; what was typed and the open pages stay.
class LanguageRebuild extends StatefulWidget {
  const LanguageRebuild({super.key, required this.child});

  final Widget child;

  @override
  State<LanguageRebuild> createState() => _LanguageRebuildState();
}

class _LanguageRebuildState extends State<LanguageRebuild> {
  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_changed);
  }

  @override
  void dispose() {
    appLanguage.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    if (mounted) (context as Element).visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
