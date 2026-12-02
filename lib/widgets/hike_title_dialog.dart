import 'package:flutter/material.dart';

Future<String?> showHikeTitleDialog(
  BuildContext context, {
  required String initialTitle,
  bool starting = false,
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _HikeTitleDialog(initialTitle: initialTitle, starting: starting),
);

class _HikeTitleDialog extends StatefulWidget {
  const _HikeTitleDialog({required this.initialTitle, required this.starting});
  final String initialTitle;
  final bool starting;
  @override
  State<_HikeTitleDialog> createState() => _HikeTitleDialogState();
}

class _HikeTitleDialogState extends State<_HikeTitleDialog> {
  late final TextEditingController _input;
  String? _error;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.initialTitle)
      ..selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.initialTitle.length,
      );
  }

  void _submit() {
    final title = _input.text.trim();
    if (title.isEmpty) {
      setState(() => _error = '请给这次徒步起个名字');
      return;
    }
    if (title.characters.length > 60) {
      setState(() => _error = '名称最多 60 个字');
      return;
    }
    Navigator.pop(context, title);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.starting ? '这次徒步叫什么？' : '修改徒步名称'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('用一个名字记住这段路，之后也可以修改。'),
        const SizedBox(height: 16),
        TextField(
          controller: _input,
          autofocus: true,
          maxLength: 60,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: '徒步名称',
            hintText: '例如：周末龙山环线',
            errorText: _error,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(widget.starting ? '开始记录' : '保存名称'),
      ),
    ],
  );

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }
}
