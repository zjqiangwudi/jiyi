import 'dart:io';
import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../services/computer_service.dart';
import '../widgets/story_gallery.dart';
import 'route_detail.dart';

class BackupPreview extends StatefulWidget {
  const BackupPreview({
    super.key,
    required this.controller,
    required this.connection,
    required this.record,
  });
  final AppController controller;
  final ComputerService connection;
  final OwnedRecord record;
  @override
  State<BackupPreview> createState() => _BackupPreviewState();
}

class _BackupPreviewState extends State<BackupPreview> {
  late Future<RestoredRecord> _preview = _load();
  Future<RestoredRecord> _load() async {
    final root = widget.controller.repository.directoryPath;
    if (root == null) throw StateError('本机存储尚未就绪。');
    return widget.connection.previewRecord(
      widget.record.id,
      Directory('$root/backup-preview'),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<RestoredRecord>(
    future: _preview,
    builder: (context, snapshot) {
      if (!identical(widget.connection, widget.controller.computer)) {
        return Scaffold(
          appBar: AppBar(title: const Text('备份预览')),
          body: const Center(child: Text('连接已改变，请返回重新选择。')),
        );
      }
      final data = snapshot.data;
      if (data?.route != null) {
        return RouteDetail(
          route: data!.route!,
          controller: widget.controller,
          externalStops: data.stops,
          readOnly: true,
          sourceLabel: '我的 NAS 备份 · 仅预览，尚未恢复',
        );
      }
      return Scaffold(
        appBar: AppBar(title: Text(widget.record.title)),
        body: data != null
            ? ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  const Text('仅预览备份，不会写入“我的”记录。照片先加载缩略图。'),
                  const SizedBox(height: 16),
                  StoryGallery(stops: data.stops),
                  if (data.stops.isEmpty) const Text('这份备份没有打卡内容。'),
                ],
              )
            : Center(
                child: snapshot.hasError
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('预览暂时无法加载，请检查 NAS 连接。'),
                          TextButton(
                            onPressed: () => setState(() => _preview = _load()),
                            child: const Text('重试'),
                          ),
                        ],
                      )
                    : const CircularProgressIndicator(),
              ),
      );
    },
  );
}
