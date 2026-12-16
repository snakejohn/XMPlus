import 'package:flutter/material.dart';

import '../common/widgets/local_panel.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';

enum PlayerShortcut {
  speed('倍速'),
  sleep('定时'),
  queue('播放列表'),
  mode('播放模式'),
  volume('音量'),
  skip('跳过片头片尾'),
  like('点赞'),
  favorite('收藏'),
  bookmark('书签');

  const PlayerShortcut(this.label);
  final String label;
}

List<PlayerShortcut> playerShortcuts(AppRuntime runtime) {
  AppLog.instance.trace(
    'lib/pages/player_interface_settings.dart::playerShortcuts',
  );
  final appearance = (runtime.storage.state['settings'] as Map)['appearance'];
  final stored = appearance is Map ? appearance['playerShortcuts'] : null;
  if (stored is! List) {
    return const [
      PlayerShortcut.speed,
      PlayerShortcut.sleep,
      PlayerShortcut.mode,
      PlayerShortcut.queue,
    ];
  }
  final result = <PlayerShortcut>[];
  for (final name in stored) {
    for (final action in PlayerShortcut.values) {
      if (action.name == name && !result.contains(action)) result.add(action);
    }
    if (result.length == 4) break;
  }
  return result;
}

Future<void> showPlayerInterfaceSettings(
  BuildContext context,
  AppRuntime runtime,
) async {
  AppLog.instance.trace(
    'lib/pages/player_interface_settings.dart::showPlayerInterfaceSettings',
  );
  await showLocalPanel<void>(
    context: context,
    title: '播放器快捷操作',
    height: 680,
    builder: (_) {
      AppLog.instance.trace(
        'lib/pages/player_interface_settings.dart::showPlayerInterfaceSettings.closure#1',
      );
      return _PlayerInterfaceSettings(runtime: runtime);
    },
  );
}

class _PlayerInterfaceSettings extends StatefulWidget {
  const _PlayerInterfaceSettings({required this.runtime});
  final AppRuntime runtime;

  @override
  State<_PlayerInterfaceSettings> createState() {
    AppLog.instance.trace(
      'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettings.createState',
    );
    return _PlayerInterfaceSettingsState();
  }
}

class _PlayerInterfaceSettingsState extends State<_PlayerInterfaceSettings> {
  bool _saving = false;
  String? _error;

  Future<void> _select(PlayerShortcut action, bool selected) async {
    AppLog.instance.trace(
      'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState._select',
    );
    if (_saving) return;
    final next = playerShortcuts(widget.runtime).toList();
    if (selected) {
      if (next.length >= 4 || next.contains(action)) return;
      next.add(action);
    } else {
      next.remove(action);
    }
    setState(() {
      AppLog.instance.trace(
        'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState._select.closure#1',
      );
      _saving = true;
      _error = null;
    });
    try {
      await widget.runtime.storage.transaction((state) {
        AppLog.instance.trace(
          'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState._select.closure#2',
        );
        final settings = state['settings'] as Map;
        final appearance = Map<String, dynamic>.from(
          settings['appearance'] as Map? ?? const {},
        );
        appearance['playerShortcuts'] = [for (final item in next) item.name];
        settings['appearance'] = appearance;
      });
      widget.runtime.changed();
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.error,
          'settings',
          'Saving player shortcuts failed',
          error: error,
          stackTrace: stack,
          promptUser: true,
        );
      }
      if (mounted) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState._select.closure#3',
          );
          _error = '保存失败，原设置已保留，请重试';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState._select.closure#4',
          );
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState.build',
    );
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState.build.closure#1',
        );
        final selected = playerShortcuts(widget.runtime);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '已选 ${selected.length}/4',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text('可选 0–4 项，更多始终保留。'),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_saving)
              const LinearProgressIndicator(semanticsLabel: '正在保存快捷操作'),
            for (final action in PlayerShortcut.values)
              CheckboxListTile(
                key: ValueKey('playerShortcut:${action.name}'),
                contentPadding: EdgeInsets.zero,
                title: Text(action.label),
                value: selected.contains(action),
                onChanged:
                    _saving ||
                        (!selected.contains(action) && selected.length >= 4)
                    ? null
                    : (value) {
                        AppLog.instance.trace(
                          'lib/pages/player_interface_settings.dart::_PlayerInterfaceSettingsState.build.closure#1.closure#1',
                        );
                        _select(action, value == true);
                      },
              ),
          ],
        );
      },
    );
  }
}
