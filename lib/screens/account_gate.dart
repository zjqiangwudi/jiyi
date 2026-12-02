import 'package:flutter/material.dart';
import '../app_controller.dart';
import 'computer_settings.dart';

bool allowAccountAction(BuildContext context, AppController controller) {
  if (controller.signedIn) return true;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('请先登录，再开始徒步、记一刻或收藏路线。')));
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => ComputerSettings(controller: controller)),
  );
  return false;
}
