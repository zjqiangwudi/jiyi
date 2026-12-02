import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../screens/account_gate.dart';

Future<void> toggleFavoriteWithFeedback(
  BuildContext context,
  AppController c,
  String id, {
  String? title,
  String? author,
}) async {
  if (!allowAccountAction(context, c)) return;
  try {
    final change = await c.toggleFavorite(id, title: title, author: author);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(change.message)));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('收藏暂未保存，请重试。')));
    }
  }
}
