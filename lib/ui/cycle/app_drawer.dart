import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../sync_settings_page.dart';
import 'app_section.dart';

/// 左侧抽屉：头部 + 模块列表（Float / 月经周期）。
class AppDrawer extends StatelessWidget {
  const AppDrawer({
    super.key,
    required this.selected,
    required this.onSelect,
    this.onOpenChatHistory,
  });

  final AppSection selected;
  final ValueChanged<AppSection> onSelect;
  final VoidCallback? onOpenChatHistory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Float',
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '灵感捕获 · 周期记录',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.outline),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            for (final section in AppSection.values)
              ListTile(
                leading: Icon(
                  section.icon,
                  color: section == selected
                      ? AppTheme.cycleAccent
                      : theme.colorScheme.outline,
                ),
                title: Text(
                  section.label,
                  style: TextStyle(
                    fontWeight:
                        section == selected ? FontWeight.w600 : FontWeight.w400,
                    color: section == selected ? AppTheme.cycleAccent : null,
                  ),
                ),
                selected: section == selected,
                onTap: () {
                  Navigator.of(context).pop();
                  onSelect(section);
                },
              ),
            if (onOpenChatHistory != null) ...[
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: Icon(
                  Icons.forum_outlined,
                  color: theme.colorScheme.outline,
                ),
                title: const Text('AI 对话历史'),
                subtitle: const Text('跨灵感继续追问'),
                onTap: () {
                  Navigator.of(context).pop();
                  onOpenChatHistory!();
                },
              ),
            ],
            const Spacer(),
            const Divider(height: 1),
            ListTile(
              leading: Icon(Icons.sync, color: theme.colorScheme.outline),
              title: const Text('跨设备同步'),
              subtitle: const Text('手机 ↔ 电脑'),
              onTap: () {
                final navigator = Navigator.of(context);
                navigator.pop();
                navigator.push(
                  MaterialPageRoute(
                    builder: (_) => const SyncSettingsPage(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
