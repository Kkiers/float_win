import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/ai_settings.dart';
import '../services/sync_service.dart';
import '../theme/app_theme.dart';

/// 设置页：配置 DeepSeek API Key、模型，以及跨设备同步服务器。
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  final TextEditingController _keyCtrl = TextEditingController();
  final TextEditingController _baseCtrl = TextEditingController();
  final TextEditingController _syncUrlCtrl = TextEditingController();
  final TextEditingController _syncTokenCtrl = TextEditingController();
  bool _obscure = true;
  bool _obscureToken = true;
  String _model = 'deepseek-chat';
  bool _loading = true;

  bool _syncEnabled = false;
  String _syncPolicy = 'ask';
  Map<String, dynamic>? _syncState;
  bool _syncBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _baseCtrl.dispose();
    _syncUrlCtrl.dispose();
    _syncTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final key = await AiSettings.instance.apiKey();
    final model = await AiSettings.instance.model();
    final base = await AiSettings.instance.baseUrl();
    Map<String, dynamic>? sync;
    try {
      sync = await SyncService.status();
    } catch (_) {
      sync = null;
    }
    if (mounted) {
      setState(() {
        _keyCtrl.text = key ?? '';
        _baseCtrl.text = base;
        _model = model;
        if (sync != null) {
          final cfg = (sync['config'] as Map?)?.cast<String, dynamic>() ?? {};
          _syncUrlCtrl.text = (cfg['url'] as String?) ?? '';
          _syncTokenCtrl.text = (cfg['token'] as String?) ?? '';
          _syncEnabled = cfg['enabled'] == true;
          final p = cfg['policy'] as String?;
          _syncPolicy = (p == 'local' || p == 'remote') ? p! : 'ask';
          _syncState = (sync['state'] as Map?)?.cast<String, dynamic>();
        }
        _loading = false;
      });
    }
  }

  Future<Map<String, dynamic>> _storeSyncConfig() async {
    final r = await SyncService.setConfig(
      enabled: _syncEnabled,
      url: _syncUrlCtrl.text,
      token: _syncTokenCtrl.text,
      policy: _syncPolicy,
    );
    if (mounted) {
      setState(() {
        _syncState = (r['state'] as Map?)?.cast<String, dynamic>();
        final cfg = (r['config'] as Map?)?.cast<String, dynamic>() ?? {};
        _syncEnabled = cfg['enabled'] == true;
      });
    }
    return r;
  }

  Future<void> _refreshSyncStatus() async {
    try {
      final s = await SyncService.status();
      if (!mounted) return;
      setState(() {
        _syncState = (s['state'] as Map?)?.cast<String, dynamic>();
        _syncEnabled = (s['config'] as Map?)?['enabled'] == true;
      });
    } catch (_) {}
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  Future<void> _save() async {
    await AiSettings.instance.setApiKey(_keyCtrl.text);
    await AiSettings.instance.setModel(_model);
    await AiSettings.instance.setBaseUrl(_baseCtrl.text);
    try {
      await _storeSyncConfig();
    } catch (e) {
      _showSnack('设置已保存，但同步配置保存失败：$e');
      return;
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _onSyncNow() async {
    if (_syncBusy) return;
    setState(() => _syncBusy = true);
    try {
      await _storeSyncConfig();
      final res = await SyncService.syncNow();
      if (!mounted) return;
      final status = res['status'];
      if (status == 'conflict') {
        setState(() => _syncBusy = false);
        await _resolveConflict();
        return;
      }
      if (status == 'ok') {
        final action = res['action'];
        if (action == 'pull') {
          _showSnack('已采用云端数据，正在刷新…');
          await Future.delayed(const Duration(milliseconds: 700));
          await SyncService.reloadMain();
        } else {
          _showSnack(action == 'push' ? '本机数据已上传到云端' : '已是最新，无需同步');
          await _refreshSyncStatus();
        }
      } else if (status == 'busy') {
        _showSnack('同步正在进行，请稍候再试');
      } else {
        _showSnack('同步未完成：${res['error'] ?? status}');
        await _refreshSyncStatus();
      }
    } catch (e) {
      _showSnack('$e');
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  Future<void> _resolveConflict() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('同步冲突'),
        content: const Text(
          '本机和云端都有尚未同步的修改。请选择要保留的一边：\n\n'
          '· 采用云端：电脑当前数据会先备份到 sync-backups 文件夹，再替换为云端数据。\n'
          '· 保留本机：本机数据会上传覆盖云端，服务器会保留上一版本历史。',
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
    setState(() => _syncBusy = true);
    try {
      final res = await SyncService.syncNow(policy: choice);
      if (!mounted) return;
      if (res['status'] == 'ok' && res['action'] == 'pull') {
        _showSnack('已采用云端数据，正在刷新…');
        await Future.delayed(const Duration(milliseconds: 500));
        await SyncService.reloadMain();
      } else if (res['status'] == 'ok') {
        _showSnack('已保留本机数据并上传云端');
        await _refreshSyncStatus();
      } else if (res['status'] == 'conflict') {
        _showSnack('同步仍然冲突，请稍后重试');
      } else {
        _showSnack('同步未完成：${res['error'] ?? res['status']}');
        await _refreshSyncStatus();
      }
    } catch (e) {
      _showSnack('$e');
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  String _fmtTime(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.month}月${d.day}日 ${two(d.hour)}:${two(d.minute)}';
  }

  String _syncStatusText() {
    if (_syncState == null) return '正在读取同步状态…';
    final st = _syncState!;
    final status = (st['status'] as String?) ?? 'idle';
    final last = (st['lastSyncAt'] as num?)?.toInt() ?? 0;
    switch (status) {
      case 'conflict':
        return '存在同步冲突，点击「立即同步」选择保留哪一边';
      case 'error':
        return '上次同步失败：${st['error'] ?? '未知错误'}';
      case 'ok':
        return last > 0 ? '已同步 · ${_fmtTime(last)}' : '已同步';
      default:
        return _syncEnabled ? '尚未同步' : '同步未启用';
    }
  }

  Future<void> _copyUrl() async {
    await Clipboard.setData(
      const ClipboardData(text: 'https://platform.deepseek.com'),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已复制申请网址'), duration: Duration(seconds: 1)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.white,
        title: const Text('设置'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _sectionTitle('DeepSeek API Key'),
                TextField(
                  controller: _keyCtrl,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    hintText: '粘贴你的 API Key（sk-…）',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                    ),
                    suffixIcon: IconButton(
                      icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '还没有 Key？到 DeepSeek 开放平台申请',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.outline),
                      ),
                    ),
                    TextButton(onPressed: _copyUrl, child: const Text('复制网址')),
                  ],
                ),
                const SizedBox(height: 20),
                _sectionTitle('API 地址（可选）'),
                TextField(
                  controller: _baseCtrl,
                  decoration: InputDecoration(
                    hintText: '留空 = https://api.deepseek.com',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '支持任何 OpenAI 兼容服务：DeepSeek 官方、自建网关、'
                  '局域网或本机的 Ollama / LM Studio / vLLM 等。',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline),
                ),
                const SizedBox(height: 20),
                _sectionTitle('模型'),
                _modelTile(
                  value: 'deepseek-chat',
                  title: 'DeepSeek 快模型',
                  subtitle: '响应快，适合日常对话与快速拓展',
                ),
                _modelTile(
                  value: 'deepseek-reasoner',
                  title: 'DeepSeek 深度推理',
                  subtitle: '推理更强、更慢，适合复杂问题',
                ),
                const SizedBox(height: 28),
                _sectionTitle('跨设备同步'),
                Text(
                  '需要先在可访问的服务器上运行仓库里的 server/sync-server.mjs'
                  '（Docker 亦可）。另一台设备需使用本协议的同步客户端；目前 Windows 端已实现，'
                  'Android 端改造见仓库 README。同步按整机数据快照进行，未同步时数据只保存在本机。',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('启用同步',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  value: _syncEnabled,
                  activeColor: AppTheme.cycleAccent,
                  onChanged: (v) => setState(() => _syncEnabled = v),
                ),
                TextField(
                  controller: _syncUrlCtrl,
                  decoration: InputDecoration(
                    labelText: '服务器地址',
                    hintText: '例如 https://float-sync.example.com',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _syncTokenCtrl,
                  obscureText: _obscureToken,
                  decoration: InputDecoration(
                    labelText: '同步令牌',
                    hintText: '与服务器 FLOAT_SYNC_TOKEN 相同',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                    ),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureToken
                          ? Icons.visibility_off
                          : Icons.visibility),
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text('发生同步冲突时',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.outline)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('询问我'),
                      selected: _syncPolicy == 'ask',
                      onSelected: (_) => setState(() => _syncPolicy = 'ask'),
                    ),
                    ChoiceChip(
                      label: const Text('本机优先'),
                      selected: _syncPolicy == 'local',
                      onSelected: (_) => setState(() => _syncPolicy = 'local'),
                    ),
                    ChoiceChip(
                      label: const Text('云端优先'),
                      selected: _syncPolicy == 'remote',
                      onSelected: (_) => setState(() => _syncPolicy = 'remote'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      _syncState?['status'] == 'conflict'
                          ? Icons.warning_amber_rounded
                          : (_syncState?['status'] == 'error'
                              ? Icons.error_outline
                              : Icons.sync),
                      size: 18,
                      color: _syncState?['status'] == 'conflict'
                          ? Colors.orange.shade700
                          : (_syncState?['status'] == 'error'
                              ? theme.colorScheme.error
                              : theme.colorScheme.outline),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _syncStatusText(),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _syncBusy || !_syncEnabled ? null : _onSyncNow,
                  icon: _syncBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync, size: 18),
                  label: Text(_syncBusy ? '同步中…' : '立即同步'),
                ),
                const SizedBox(height: 8),
                Text(
                  '电脑端数据目录下的 sync-backups 会自动保留覆盖前的本机快照；'
                  '服务器也会保留最近几个云端版本。',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline),
                ),
                const SizedBox(height: 28),
                FilledButton(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.cycleAccent,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('保存'),
                ),
              ],
            ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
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

  Widget _modelTile({
    required String value,
    required String title,
    required String subtitle,
  }) {
    final selected = _model == value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => setState(() => _model = value),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? AppTheme.cycleAccent
                  : Theme.of(context).colorScheme.outlineVariant,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                size: 20,
                color: selected
                    ? AppTheme.cycleAccent
                    : Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.outline)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
