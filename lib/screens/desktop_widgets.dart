import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../services/desktop_widget_bridge.dart';
import '../widgets/memory_map.dart';

class DesktopWidgetsPage extends StatefulWidget {
  const DesktopWidgetsPage({
    super.key,
    required this.controller,
    this.initialKind,
  });
  final AppController controller;
  final String? initialKind;
  @override
  State<DesktopWidgetsPage> createState() => _DesktopWidgetsPageState();
}

class _DesktopWidgetsPageState extends State<DesktopWidgetsPage> {
  @override
  void initState() {
    super.initState();
    if (widget.initialKind != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _add(widget.initialKind!);
      });
    }
  }

  String? _message;
  bool _busy = false;
  Future<void> _add(String kind) async {
    setState(() => _busy = true);
    await DesktopWidgetBridge.prepare(widget.controller.computer);
    if (widget.controller.discoveries.isNotEmpty) {
      await DesktopWidgetBridge.update(
        widget.controller.computer,
        widget.controller.discoveries,
      );
    }
    if (!mounted) return;
    final requested = await DesktopWidgetBridge.pin(kind);
    if (mounted) {
      setState(() {
        _busy = false;
        _message = requested
            ? '已向桌面请求添加，请在系统弹窗中确认。'
            : '这个桌面不支持直接添加，请长按桌面空白处 → 小组件 → 找到“迹忆”。';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('桌面小组件')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '把出发和灵感，放在桌面',
          style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        const Text(
          '三种组件可以单独添加、重复添加或一起使用。不需要上架应用商店；长按桌面空白处，在小组件列表找到迹忆。',
          style: TextStyle(fontSize: 13, height: 1.7),
        ),
        const SizedBox(height: 20),
        _quick('start', Icons.hiking, '开始徒步', '点一下打开 App 并开始记录；已有徒步时回到当前记录。'),
        const SizedBox(height: 14),
        _quick(
          'moment',
          Icons.add_a_photo_outlined,
          '记一刻',
          '直接进入拍照、选图和文字打卡，保存由你确认。',
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '发现与快捷操作',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox(
                    height: 155,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        memoryPhoto(
                          widget.controller.discoveries.firstOrNull?.stops
                              .where((s) => s.photoPath != null)
                              .firstOrNull
                              ?.photoPath,
                        ),
                        Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Color(0xDD183C2B)],
                            ),
                          ),
                        ),
                        const Positioned(
                          left: 16,
                          bottom: 16,
                          right: 16,
                          child: Text(
                            '下一次，去这里\n圈内路线照片轮播',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  '同时包含“开始徒步”和“记一刻”。点路线进入详情，点“换一条”手动切换。',
                  style: TextStyle(fontSize: 12, height: 1.6),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: _busy ? null : () => _add('discovery'),
                  child: const Text('添加发现组件'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          '照片来自最近一次加载的圈内发现，最多 12 条；打开 App 刷新发现后同步。自动轮播由桌面控制，部分桌面可能需要手动“换一条”。退出登录或切换账号会清空对应的桌面内容。',
          style: TextStyle(fontSize: 12, height: 1.7),
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              _message!,
              style: const TextStyle(color: Color(0xFF406647), height: 1.6),
            ),
          ),
      ],
    ),
  );
  Widget _quick(String kind, IconData icon, String title, String description) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, color: const Color(0xFF406647), size: 30),
                  const SizedBox(width: 12),
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                description,
                style: const TextStyle(fontSize: 12, height: 1.6),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: _busy ? null : () => _add(kind),
                child: Text('添加$title组件'),
              ),
            ],
          ),
        ),
      );
}
