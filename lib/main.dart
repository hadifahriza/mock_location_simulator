import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/storage/hive_storage.dart';
import 'presentation/providers.dart';

/// Opens local storage, then starts the app.
///
/// On Android this runs inside the engine created by
/// `MockLocationApplication`, not by the activity, so it starts once per
/// process. See docs/ARCHITECTURE.md.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final storage = await HiveStorage.open();
  runApp(
    ProviderScope(
      overrides: [hiveStorageProvider.overrideWithValue(storage)],
      child: const MockLocationApp(),
    ),
  );
}
