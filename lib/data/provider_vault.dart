import 'package:flutter/foundation.dart';

import '../core/llm/provider_catalog.dart';
import '../core/llm/provider_models.dart';
import 'store.dart';

/// 服务商配置仓库：把 store 的持久化与内置预设缝在一起。
///
/// 首次打开时把目录里的 22 家预设落成配置（API Key 留空），之后用户新增的
/// 自定义渠道与预设走同一张表；[providers] 只暴露启用的那些给调度器。
class ProviderVault extends ChangeNotifier {
  ProviderVault(this._store);

  final FotextStore _store;
  List<ProviderConfig> _providers = const [];
  bool _loaded = false;

  List<ProviderConfig> get providers => _providers;

  List<ProviderConfig> get enabled =>
      _providers.where((p) => p.enabled).toList(growable: false);

  bool get isLoaded => _loaded;

  List<ProviderConfig> ofGroup(ProviderGroup group) =>
      _providers.where((p) => p.group == group).toList(growable: false);

  ProviderConfig? byId(String id) {
    for (final provider in _providers) {
      if (provider.id == id) return provider;
    }
    return null;
  }

  /// 所有「providerId::model」候选，模型路由的选择器用它。
  ///
  /// 只列真的能用的：没填 Key 的云端服务商、被关掉的那家都不进列表——
  /// 否则写作现场切过去只会换来一句「还没有填 Key」。
  List<({String route, String provider, String model})> get routeOptions {
    final list = <({String route, String provider, String model})>[];
    for (final provider in _providers) {
      if (!provider.enabled || !provider.isConfigured) continue;
      final models = provider.models.isEmpty
          ? const ['（未填模型）']
          : provider.models;
      for (final model in models) {
        list.add((
          route: '${provider.id}::$model',
          provider: provider.name,
          model: model,
        ));
      }
    }
    return list;
  }

  Future<void> load() async {
    final existing = await _store.providers();
    final seeded = seedProviders(existing);
    final known = {for (final provider in existing) provider.id};
    for (final provider in seeded) {
      if (known.contains(provider.id)) continue;
      await _store.saveProvider(provider);
    }
    _providers = seeded;
    _loaded = true;
    notifyListeners();
  }

  Future<void> save(ProviderConfig provider) async {
    await _store.saveProvider(provider);
    final next = [..._providers];
    final index = next.indexWhere((p) => p.id == provider.id);
    if (index >= 0) {
      next[index] = provider;
    } else {
      next.add(provider);
    }
    next.sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    _providers = next;
    notifyListeners();
  }

  Future<void> remove(String id) async {
    await _store.deleteProvider(id);
    _providers = _providers.where((p) => p.id != id).toList(growable: false);
    notifyListeners();
  }

  /// 刷新某家的模型清单（`/models` 拉取后回写）。
  Future<void> setModels(String id, List<String> models) async {
    final provider = byId(id);
    if (provider == null) return;
    await save(
      provider.copyWith(
        models: models,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}
