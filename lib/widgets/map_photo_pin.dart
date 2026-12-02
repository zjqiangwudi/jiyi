import 'package:flutter/material.dart';
import '../models.dart';
import 'memory_map.dart' show memoryPhoto;

class MapPhotoPin extends StatelessWidget {
  const MapPhotoPin({
    super.key,
    required this.stop,
    required this.number,
    required this.expanded,
    required this.selected,
    this.onTap,
    this.onScrubStart,
    this.onScrubMove,
    this.onScrubEnd,
  });
  final CheckIn stop;
  final int number;
  final bool expanded, selected;
  final VoidCallback? onTap, onScrubStart, onScrubEnd;
  final ValueChanged<double>? onScrubMove;
  @override
  Widget build(BuildContext context) {
    const forest = Color(0xFF406647);
    final paper = Theme.of(context).colorScheme.surface;
    return Semantics(
      label: '打卡$number：${stop.title}',
      button: true,
      hint: expanded ? '点击查看完整图片，长按后上下滑动浏览沿途瞬间' : '点击展开照片，长按后上下滑动浏览沿途瞬间',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPressStart: onScrubStart == null ? null : (_) => onScrubStart!(),
        onLongPressMoveUpdate: onScrubMove == null
            ? null
            : (event) => onScrubMove!(event.offsetFromOrigin.dy),
        onLongPressEnd: onScrubEnd == null ? null : (_) => onScrubEnd!(),
        child: !expanded
            ? Center(
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: forest,
                    shape: BoxShape.circle,
                    border: Border.all(color: paper, width: 3),
                    boxShadow: const [
                      BoxShadow(color: Color(0x3321362A), blurRadius: 5),
                    ],
                  ),
                  child: Text(
                    '$number',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              )
            : Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 4,
                    right: 4,
                    top: 3,
                    bottom: 14,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: paper,
                        borderRadius: BorderRadius.circular(15),
                        border: selected
                            ? Border.all(color: forest, width: 2)
                            : null,
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x3321362A),
                            blurRadius: 10,
                            offset: Offset(0, 3),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: memoryPhoto(stop.allPhotoPaths.firstOrNull),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: CircleAvatar(
                      radius: 10,
                      backgroundColor: forest,
                      child: Text(
                        '$number',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 4,
                    left: 27,
                    child: Icon(Icons.arrow_drop_down, size: 22, color: paper),
                  ),
                ],
              ),
      ),
    );
  }
}

int photoScrubIndex(int start, double deltaY, int count) =>
    count <= 0 ? -1 : (start + (deltaY / 48).truncate()).clamp(0, count - 1);
