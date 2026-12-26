import 'package:flutter/material.dart';

import '../services/sync_service.dart';
import '../theme/app_theme.dart';

/// 手机端跨设备同步设置：连接参数、冲突策略、状态与手动同步。
class SyncSettingsPage extends StatefulWidget {
  const SyncSettingsPage({super.key});

  @override
  State<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends State<SyncSettingsPage> {
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _syncing = false;
  bool _enabled = false;
  bool _obscureToken = true;
  String _policy = 'ask';
  Map<String, dynamic>? _state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final result = await SyncService.instance.status();
      if (!mounted) return;
      _applyStatus(result);
    } catch (e) {
      if (mounted) _showSnack('读取同步设置失败：$e');
    }
    if (mounted) setState(() => _loading = false);
  }

  void _applyStatus(Map<String, dynamic> result) {
    final config =
        (result['config'] as Map?)?.cast<String, dynamic>() ?? const {};
    final state = (result['state'] as Map?)?.cast<String, dynamic>();
    _urlCtrl.text = (config['url'] as String?) ?? '';
    _tokenCtrl.text = (config['token'] as String?) ?? '';
    _enabled = config['enabled'] == true;
    final policy = config['policy'] as String?;
    _policy = kSyncPolicies.contains(policy) ? policy! : 'ask';
    _state = state == null ? null : Map<String, dynamic>.from(state);
  }

  Future<void> _refreshStatus() async {
    try {
      final result = await SyncService.instance.status();
      if (!mounted) return;
      setState(
          () => _state = (result['state'] as Map?)?.cast<String, dynamic>());
    } catch (_) {}
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  Future<bool> _storeConfig() async {
    try {
      final result = await SyncService.instance.setConfig(
        enabled: _enabled,
        url: _urlCtrl.text,
        token: _tokenCtrl.text,
        policy: _policy,
      );
      if (mounted) {
        setState(() {
          final config =
              (result['config'] as Map?)?.cast<String, dynamic>() ?? const {};
          final state = (result['state'] as Map?)?.cast<String, dynamic>();
          _urlCtrl.text = (config['url'] as String?) ?? '';
          _tokenCtrl.text = (config['token'] as String?) ?? '';
          _enabled = config['enabled'] == true;
          _state = state == null ? null : Map<String, dynamic>.from(state);
        });
      }
      return true;
    } catch (e) {
      _showSnack('$e');
      return false;
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final ok = await _storeConfig();
    if (mounted) setState(() => _saving = false);
    if (ok) {
      _showSnack(_enabled ? '同步配置已保存，正在自动同步' : '同步配置已保存');
    }
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      if (!await _storeConfig()) return;
      if (!mounted) return;
      final result = await SyncService.instance.performSync(manual: true);
      if (!mounted) return;
      final status = result['status'];
      if (status == 'conflict') {
        await _resolveConflict();
        return;
      }
      if (status == 'busy') {
        _showSnack('同步正在进行，请稍候再试');
      } else if (status == 'ok') {
        final action = result['action'];
        if (action == 'pull') {
          _showSnack('已采用云端数据并更新本机');
        } else if (action == 'push') {
          _showSnack('本机数据已上传到云端');
        } else {
          _showSnack('已是最新，无需同步');
        }
      } else if (status == 'retry') {
        _showSnack('同步期间本机有新修改，稍后会自动重试');
      } else {
        _showSnack('同步未完成：${result['error'] ?? status}');
      }
      await _refreshStatus();
    } catch (e) {
      _showSnack('$e');
      await _refreshStatus();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _resolveConflict() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('同步冲突'),
        content: const Text(
          '手机和云端都有尚未同步的修改。请选择要保留的一边：\n\n'
          '· 采用云端：先备份手机当前数据，再替换为云端数据。\n'
          '· 保留本机：上传手机数据覆盖云端，服务器会保留上一版本历史。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'local'),
            child: const Text('保留本机'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'remote'),
            child: const Text('采用云端'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'cancel') return;
    try {
      final result = await SyncService.instance.performSync(
        manual: true,
        policyOverride: choice,
      );
      if (!mounted) return;
      if (result['status'] == 'ok') {
        _showSnack(
          result['action'] == 'pull' ? '已采用云端数据并更新本机' : '已保留本机数据并上传云端',
        );
      } else if (result['status'] == 'conflict') {
        _showSnack('同步仍然冲突，请稍后重试');
      } else {
        _showSnack('同步未完成：${result['error'] ?? result['status']}');
      }
    } catch (e) {
      _showSnack('$e');
    }
    await _refreshStatus();
  }

  String _fmtTime(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.month}月${d.day}日 ${two(d.hour)}:${two(d.minute)}';
  }

  String _statusText() {
    if (_state == null) return '正在读取同步状态…';
    final state = _state!;
    final status = (state['status'] as String?) ?? 'idle';
    final last = (state['lastSyncAt'] as num?)?.toInt() ?? 0;
    switch (status) {
      case 'conflict':
        return '存在同步冲突，点击「立即同步」选择保留哪一边';
      case 'error':
        return '上次同步失败：${state['error'] ?? '未知错误'}';
      case 'ok':
        return last > 0 ? '已同步 · ${_fmtTime(last)}' : '已同步';
      default:
        return _enabled ? '等待同步' : '同步未启用';
    }
  }

  Color _statusColor(ThemeData theme) {
    final status = _state?['status'];
    if (status == 'conflict') return Colors.orange.shade700;
    if (status == 'error') return theme.colorScheme.error;
    return theme.colorScheme.outline;
  }

  IconData _statusIcon() {
    final status = _state?['status'];
    if (status == 'conflict') return Icons.warning_amber_rounded;
    if (status == 'error') return Icons.error_outline;
    return Icons.sync;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _saving || _syncing;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.white,
        title: const Text('跨设备同步'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.cycleAccent.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.devices_outlined, color: AppTheme.cycleAccent),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '让手机和电脑共用同一份 Float 数据。两端需连接同一个同步服务器，'
                          '并填写相同的令牌（服务器环境变量 FLOAT_SYNC_TOKEN）。\n\n'
                          '同一 Wi‑Fi 可填电脑的局域网地址，例如 '
                          'http://192.168.1.100:8787；异地使用请配置 HTTPS 或私有隧道。',
                          style: TextStyle(fontSize: 13, height: 1.45),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                _sectionTitle('连接'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    '启用同步',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text('自动上传本机修改，并定时拉取电脑上的改动'),
                  value: _enabled,
                  activeThumbColor: AppTheme.cycleAccent,
                  onChanged:
                      busy ? null : (value) => setState(() => _enabled = value),
                ),
                TextField(
                  controller: _urlCtrl,
                  enabled: !busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: _inputDecoration(
                    label: '服务器地址',
                    hint: '例如 http://192.168.1.100:8787',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tokenCtrl,
                  enabled: !busy,
                  obscureText: _obscureToken,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: _inputDecoration(
                    label: '同步令牌',
                    hint: '与服务器 FLOAT_SYNC_TOKEN 相同',
                  ).copyWith(
                    suffixIcon: IconButton(
                      icon: Icon(_obscureToken
                          ? Icons.visibility_off
                          : Icons.visibility),
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '发生同步冲突时',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('询问我'),
                      selected: _policy == 'ask',
                      onSelected:
                          busy ? null : (_) => setState(() => _policy = 'ask'),
                    ),
                    ChoiceChip(
                      label: const Text('本机优先'),
                      selected: _policy == 'local',
                      onSelected: busy
                          ? null
                          : (_) => setState(() => _policy = 'local'),
                    ),
                    ChoiceChip(
                      label: const Text('云端优先'),
                      selected: _policy == 'remote',
                      onSelected: busy
                          ? null
                          : (_) => setState(() => _policy = 'remote'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Icon(_statusIcon(), size: 18, color: _statusColor(theme)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusText(),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: busy ? null : _save,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        child: Text(_saving ? '保存中…' : '保存'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy || !_enabled ? null : _syncNow,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.cycleAccent,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        icon: _syncing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.sync, size: 18),
                        label: Text(_syncing ? '同步中…' : '立即同步'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _sectionTitle('同步说明'),
                Text(
                  '· 同步范围：想法、收藏星标与连线、标签、追加、AI 对话（含标题、高亮与改写分支）、'
                  '经期记录、按天记录和周期设置。'
                  'API Key、同步令牌等本机偏好不会上传。\n'
                  '· 本地修改后约 2.5 秒自动上传；App 运行期间每 20 秒检查一次电脑上的改动，'
                  '回到前台时也会立即检查。\n'
                  '· 冲突按整库快照处理，不是逐条合并。默认「询问我」；'
                  '覆盖手机数据前会在应用文档目录的 sync-backups 中保留手机快照。\n'
                  '· Android 系统可能会在 App 被彻底关闭后暂停后台同步，'
                  '重新打开 Float 即会继续同步。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: AppTheme.cycleTextNavy,
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    required String hint,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide:
            BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    );
  }
}
