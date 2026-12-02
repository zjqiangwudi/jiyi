import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../screens/discovery_discussion.dart';

class CommentPreview extends StatefulWidget {
  const CommentPreview({
    super.key,
    required this.controller,
    required this.discoveryId,
  });
  final AppController controller;
  final String discoveryId;
  @override
  State<CommentPreview> createState() => _CommentPreviewState();
}

class _CommentPreviewState extends State<CommentPreview> {
  bool _loading = false;
  String? _error;
  int _total = 0;
  List<Map<String, dynamic>> _comments = [];
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CommentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.discoveryId != widget.discoveryId ||
        oldWidget.controller.computer != widget.controller.computer) {
      _load();
    }
  }

  Future<void> _load() async {
    final connection = widget.controller.computer, id = widget.discoveryId;
    if (connection == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data =
          await connection.request(
                '/discover/${Uri.encodeComponent(id)}/discussion?limit=3',
              )
              as Map;
      if (!mounted ||
          id != widget.discoveryId ||
          !identical(connection, widget.controller.computer)) {
        return;
      }
      setState(() {
        _comments = (data['comments'] as List)
            .take(3)
            .map((v) => Map<String, dynamic>.from(v as Map))
            .toList();
        _total = (data['total'] as num?)?.toInt() ?? _comments.length;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '评论暂未加载，点击重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open([String? id]) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DiscoveryDiscussion(
          controller: widget.controller,
          discoveryId: widget.discoveryId,
          initialCommentId: id,
        ),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '路线评论 · $_total',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ),
                TextButton(onPressed: _open, child: const Text('查看全部')),
              ],
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (_error != null)
              TextButton(onPressed: _load, child: Text(_error!)),
            if (!_loading && _error == null && _comments.isEmpty)
              TextButton(onPressed: _open, child: const Text('聊聊这条路线，留下第一条评论')),
            for (final row in _comments)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: InkWell(
                  onTap: () => _open(row['id'] as String),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        row['author'] as String? ?? '圈内成员',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF406647),
                        ),
                      ),
                      if (row['replyTo'] is Map)
                        Text(
                          '回复 ${(row['replyTo'] as Map)['author']}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF69776D),
                          ),
                        ),
                      const SizedBox(height: 5),
                      CommentExcerpt(
                        text: row['body'] as String? ?? '',
                        onMore: () => _open(row['id'] as String),
                      ),
                    ],
                  ),
                ),
              ),
            if (_comments.isNotEmpty)
              TextButton.icon(
                onPressed: _open,
                icon: const Icon(Icons.chat_bubble_outline, size: 16),
                label: const Text('评论／回复 · 查看更新记录'),
              ),
          ],
        ),
      ),
    ),
  );
}

class CommentExcerpt extends StatelessWidget {
  const CommentExcerpt({super.key, required this.text, required this.onMore});
  final String text;
  final VoidCallback onMore;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = DefaultTextStyle.of(
        context,
      ).style.copyWith(fontSize: 13, height: 1.6);
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: 2,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final truncated = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
          if (truncated)
            TextButton(onPressed: onMore, child: const Text('…查看更多')),
        ],
      );
    },
  );
}
