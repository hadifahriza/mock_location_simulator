import 'package:material_ui/material_ui.dart';

import 'presentation/screens/map_home_screen.dart';

/// Root widget: theme and home screen. Must sit inside a `ProviderScope`.
class MockLocationApp extends StatelessWidget {
  /// Creates the app.
  const MockLocationApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF1A73E8);
    return MaterialApp(
      title: 'Mock Location Simulator',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: seed)),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
      ),
      home: const MapHomeScreen(),
    );
  }
}
