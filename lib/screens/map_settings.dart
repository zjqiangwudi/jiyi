import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/platform_bridge.dart';

class MapSettings extends StatefulWidget {
  const MapSettings({super.key});
  @override
  State<MapSettings> createState() => _MapSettingsState();
}

class _MapSettingsState extends State<MapSettings> {
  final _input = TextEditingController();
  Map<String, dynamic>? _status;
  bool _editing = false, _busy = false;
  String? _message;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final status = await PlatformBridge.amapStatus();
      if (mounted) setState(() => _status = status);
    } catch (_) {
      if (mounted) setState(() => _message = '配置暂时无法读取，请重试。');
    }
  }

  Future<void> _save() async {
    final key = _input.text.trim();
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(key)) {
      setState(() => _message = '请填写 32 位 Android 地图 Key。');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await PlatformBridge.saveAmapKey(key);
      _input.clear();
      await _load();
      if (mounted) {
        setState(() {
          _editing = false;
          _message = '已保存。重新打开 App 后使用新地图配置，无需退出账号；正在进行的徒步请先完成。';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = '配置未保存，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('地图配置')),
    body: ListView(
      padding: const EdgeInsets.all(22),
      children: [
        const Text(
          'Android 高德地图',
          style: TextStyle(fontSize: 23, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        const Text(
          '这里只填写 Android 平台 Key，保存在这台手机。网页地图和 DeepSeek 在电脑后台的「服务配置」中填写。',
        ),
        const SizedBox(height: 20),
        if (_status == null) ...[
          if (_message == null) const LinearProgressIndicator(),
          TextButton(onPressed: _load, child: const Text('重新读取配置')),
        ] else ...[
          Text(
            _status!['configured'] == true
                ? '已保存 · ${_status!['maskedKey'] ?? '***'}'
                : '尚未填写',
          ),
          if (!_editing)
            TextButton.icon(
              onPressed: () => setState(() {
                _editing = true;
                _message = null;
              }),
              icon: const Icon(Icons.edit_outlined),
              label: Text(_status!['configured'] == true ? '修改' : '填写 Key'),
            ),
          if (_editing) ...[
            TextField(
              controller: _input,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Android 地图 Key',
                helperText: '修改时重新填写；不会显示已保存的完整 Key。',
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: Text(_busy ? '正在保存…' : '保存'),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _editing = false;
                          _input.clear();
                        }),
                  child: const Text('取消'),
                ),
              ],
            ),
          ],
          const Divider(height: 38),
          const Text('申请 Key 时需要以下信息：'),
          const SizedBox(height: 10),
          SelectableText(
            'PackageName：${_status!['packageName'] ?? ''}\nSHA1：${_status!['sha1'] ?? ''}',
          ),
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(
                  text:
                      'PackageName：${_status!['packageName'] ?? ''}\nSHA1：${_status!['sha1'] ?? ''}',
                ),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('包名和 SHA1 已复制')));
              }
            },
            icon: const Icon(Icons.copy_outlined),
            label: const Text('复制申请信息'),
          ),
        ],
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(_message!),
          ),
      ],
    ),
  );
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }
}
