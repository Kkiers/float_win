import 'package:flutter/material.dart';

import '../services/analytics_service.dart';
import '../services/overlay_manager.dart';
import '../theme/app_theme.dart';
import 'ai_settings_page.dart';
import 'capture_wall.dart';
import 'chat_history_page.dart';
import 'cycle/app_drawer.dart';
import 'cycle/app_section.dart';
import 'cycle/cycle_page.dart';
import 'log_viewer.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  static const _tag = 'HomePage';

  bool _overlayGranted = false;
  bool _overlayActive = false;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  AppSection _section = AppSection.float;
  bool _cycleLoaded = false; // 首次切到周期页签时才构建 CyclePage，避免启动即读库

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AnalyticsService.instance.trackEvent('app_home_opened');
    // 首帧后再检测权限 / 自动启动，避免在 build 前弹层。
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureReady());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // 回到前台时重新检测并自动启动浮球。
      _ensureReady();
    }
  }

  /// 检测浮球状态 → 没有悬浮窗则在 Windows 上自动显示悬浮球。
  Future<void> _ensureReady() async {
    bool overlayGranted = false;
    bool overlayActive = false;

    try {
      overlayGranted = await OverlayManager.hasOverlayPermission()
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      AnalyticsService.instance.warning(_tag, '检查悬浮窗权限失败',
          properties: {'error': e.toString()});
    }
    try {
      overlayActive = await OverlayManager.isOverlayActive()
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      AnalyticsService.instance.warning(_tag, '检查悬浮窗状态失败',
          properties: {'error': e.toString()});
    }

    if (!mounted) return;
    setState(() {
      _overlayGranted = overlayGranted;
      _overlayActive = overlayActive;
    });

    // 有悬浮窗权限则自动浮起捕球（幂等）。
    if (overlayGranted && !overlayActive) {
      try {
        await OverlayManager.showOrb();
        if (mounted) setState(() => _overlayActive = true);
      } catch (e) {
        AnalyticsService.instance.warning(_tag, '自动启动浮球失败',
            properties: {'error': e.toString()});
      }
    }
  }

  /// 手动切换浮球开关（AppBar 图标）。
  Future<void> _toggleOrb() async {
    if (_overlayActive) {
      try {
        await OverlayManager.closeOverlay().timeout(const Duration(seconds: 5));
      } catch (e) {
        AnalyticsService.instance.warning(_tag, '关闭浮球失败',
            properties: {'error': e.toString()});
      }
      if (mounted) setState(() => _overlayActive = false);
    } else {
      if (!_overlayGranted) {
        await _ensureReady();
        return;
      }
      try {
        await OverlayManager.showOrb().timeout(const Duration(seconds: 5));
        if (mounted) setState(() => _overlayActive = true);
      } catch (e) {
        AnalyticsService.instance.warning(_tag, '启动浮球失败',
            properties: {'error': e.toString()});
      }
    }
  }

  void _openDrawer() {
    _scaffoldKey.currentState?.openDrawer();
  }

  void _openChatHistory() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ChatHistoryPage()),
    );
  }

  void _selectSection(AppSection section) {
    if (_section == section) return;
    setState(() {
      _section = section;
      if (section == AppSection.cycle) _cycleLoaded = true;
    });
    AnalyticsService.instance.trackEvent('app_section_switched',
        properties: {'section': section.name});
    if (section == AppSection.cycle) {
      AnalyticsService.instance.trackEvent('cycle_module_opened');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      key: _scaffoldKey,
      drawer: AppDrawer(
        selected: _section,
        onSelect: _selectSection,
        onOpenChatHistory: _openChatHistory,
      ),
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu),
          onPressed: _openDrawer,
          tooltip: '菜单',
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Float',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            Text(
              '灵感出现 → 一捞 → 继续思考',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.outline,
                fontSize: 10,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.forum_outlined),
            onPressed: _openChatHistory,
            tooltip: 'AI 对话历史',
          ),
          IconButton(
            icon: Icon(
              _overlayActive ? Icons.brightness_1 : Icons.brightness_1_outlined,
              size: 18,
              color: _overlayActive
                  ? AppTheme.orbCore
                  : theme.colorScheme.outline,
            ),
            onPressed: _toggleOrb,
            tooltip: _overlayActive ? '关闭捕球' : '启动捕球',
          ),
          GestureDetector(
            onLongPress: () => LogViewer.show(context),
            child: IconButton(
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AiSettingsPage()),
              ),
              tooltip: '设置',
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: _section.index,
        children: [
          const CaptureWallPage(),
          _cycleLoaded ? const CyclePage() : const SizedBox.shrink(),
        ],
      ),
    );
  }
}
