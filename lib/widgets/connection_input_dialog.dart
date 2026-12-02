import 'package:flutter/material.dart';

class ConnectionInputDialog extends StatefulWidget {
  const ConnectionInputDialog({
    super.key,
    required this.title,
    required this.message,
    required this.label,
    required this.confirm,
    this.initialValue = '',
    this.password = false,
  });
  final String title, message, label, confirm, initialValue;
  final bool password;
  @override
  State<ConnectionInputDialog> createState() => _ConnectionInputDialogState();
}

class _ConnectionInputDialogState extends State<ConnectionInputDialog> {
  late final _input = TextEditingController(text: widget.initialValue);
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message),
          const SizedBox(height: 16),
          TextField(
            controller: _input,
            obscureText: widget.password,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: widget.password
                ? TextInputType.visiblePassword
                : TextInputType.url,
            decoration: InputDecoration(labelText: widget.label),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _input.text),
        child: Text(widget.confirm),
      ),
    ],
  );
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }
}
