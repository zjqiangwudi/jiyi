import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../services/backup_entry.dart';

/// Keeps full-backup access separate from selected, published circle content.
class RecordVisibilityBadge extends StatelessWidget {
  const RecordVisibilityBadge({
    super.key,
    required this.controller,
    required this.routeId,
    this.compact = false,
  });
  final AppController controller;
  final String routeId;
  final bool compact;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final c = controller;
      final status = c.recordStatuses[routeId];
      final route = c.routeById(routeId);
      final changed =
          status?.published == true &&
          (status!.changed ||
              (route != null &&
                  status.sourceMarker != null &&
                  status.sourceMarker !=
                      publicationFingerprint(route, c.stopsFor(routeId))));
      final labels = <String>[
        if (status != null)
          '完整备份 · ${status.visibility == 'circle' ? '圈内可见' : '仅自己'}'
        else if (c.computer == null)
          '本机保存'
        else if (c.recordStatusesLoaded && c.recordStatusError == null)
          '尚未备份'
        else
          '电脑状态 · 待同步',
        if (status != null)
          '发现 · ${status.published
              ? changed
                    ? '有更新未发布'
                    : '已发布 · 第 ${status.revision} 版'
              : '未发布'}'
        else if (c.computer == null)
          '圈内状态 · 未连接',
        if (c.recordStatusError != null && status != null) '上次同步',
        if (status?.published == true && status?.sourceKnown == false)
          '旧版发布 · 请核对更新',
      ];
      return Semantics(
        button: true,
        label: '${labels.join('，')}，查看可见范围说明',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _explain(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final label in labels)
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 7 : 9,
                      vertical: compact ? 3 : 5,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(fontSize: compact ? 10 : 11),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Future<void> _explain(BuildContext context) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('谁可以看到这条记录'),
      content: const Text(
        '手机记录保存在本机。\n\n'
        '完整备份：仅自己时，只有本人能在电脑端查看；圈内可见时，圈内成员能查看整条备份及其中的内容。\n\n'
        '发现副本：只包含发布时勾选的内容。即使完整备份是仅自己，已发布的副本仍可被圈内成员看到；需要单独撤下。\n\n'
        '本机修改不会自动同步到发现。确认更新后记录新的公开版本，评论会保留。旧版发布没有变化基准，核对并更新一次后开始追踪。\n\n'
        '分享链接：独立生效，持有链接的人可以查看其中的内容；在电脑端关闭链接即可收回。',
        style: TextStyle(fontSize: 13, height: 1.6),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            Navigator.pop(ctx);
            await controller.loadRecordStatuses();
          },
          child: const Text('刷新状态'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}
