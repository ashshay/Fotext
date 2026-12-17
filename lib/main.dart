import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/llm/llm_client.dart';
import 'core/system_proxy.dart';
import 'data/book_repo.dart';
import 'data/manual_seeder.dart';
import 'data/provider_vault.dart';
import 'data/settings.dart';
import 'data/sqlite_store.dart';
import 'data/updater.dart';
import 'ui/app_root.dart';
import 'ui/studio_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FotextSystemProxy.initAndRefresh();
  final prefs = await SharedPreferences.getInstance();
  final settings = FotextSettings(prefs);
  final updater = FotextUpdater(prefs);
  unawaited(updater.loadCurrentVersion());
  final store = await SqliteStore.open();
  final repo = BookRepo(store: store);
  await ManualSeeder.ensureSeeded(repo: repo, settings: settings);
  final studio = StudioState();
  final vault = ProviderVault(store);
  unawaited(vault.load());
  final llm = LlmClient(providersLoader: () async => vault.enabled);
  runApp(
    FotextApp(
      settings: settings,
      store: store,
      repo: repo,
      studio: studio,
      llm: llm,
      vault: vault,
      updater: updater,
    ),
  );
}
