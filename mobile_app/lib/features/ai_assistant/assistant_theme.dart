import 'package:flutter/material.dart';

/// Keep existing typography and light theme; scope dark surfaces to AI screens.
class AssistantTheme extends StatelessWidget {
  const AssistantTheme({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.platformBrightnessOf(context) != Brightness.dark) return child;
    final scheme = ColorScheme.fromSeed(seedColor: Theme.of(context).colorScheme.primary, brightness: Brightness.dark);
    return Theme(data: ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: 'PlusJakartaSans'), child: child);
  }
}
