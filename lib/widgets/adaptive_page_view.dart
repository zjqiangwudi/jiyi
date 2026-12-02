import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// The surrounding page owns vertical scrolling; cards use their natural height.
class AdaptivePageView extends StatefulWidget {
  const AdaptivePageView({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.itemBuilder,
    required this.onPageChanged,
    this.padEnds = true,
  });
  final PageController controller;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ValueChanged<int> onPageChanged;
  final bool padEnds;
  @override
  State<AdaptivePageView> createState() => _AdaptivePageViewState();
}

class _AdaptivePageViewState extends State<AdaptivePageView> {
  final _heights = <int, double>{};
  int _index = 0;
  double? _width;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.controller.hasClients ||
          !widget.controller.position.hasContentDimensions ||
          widget.itemCount == 0) {
        return;
      }
      final restored = (widget.controller.page ?? 0).round().clamp(
        0,
        widget.itemCount - 1,
      );
      if (restored != _index) {
        setState(() => _index = restored);
        widget.onPageChanged(restored);
      }
    });
  }

  @override
  void didUpdateWidget(covariant AdaptivePageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= widget.itemCount) _index = 0;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (_width != constraints.maxWidth) {
        _width = constraints.maxWidth;
        _heights.clear();
      }
      return AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: _heights[_index] ?? 240,
          child: PageView.builder(
            controller: widget.controller,
            padEnds: widget.padEnds,
            itemCount: widget.itemCount,
            onPageChanged: (index) {
              setState(() => _index = index);
              widget.onPageChanged(index);
            },
            itemBuilder: (context, index) => OverflowBox(
              minHeight: 0,
              maxHeight: double.infinity,
              alignment: Alignment.topCenter,
              child: _MeasuredCard(
                onSize: (size) {
                  if (!mounted ||
                      !size.height.isFinite ||
                      size.height <= 0 ||
                      _heights[index] == size.height) {
                    return;
                  }
                  setState(() => _heights[index] = size.height);
                },
                child: widget.itemBuilder(context, index),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MeasuredCard extends SingleChildRenderObjectWidget {
  const _MeasuredCard({required this.onSize, required super.child});
  final ValueChanged<Size> onSize;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _CardSizeReporter(onSize);
  @override
  void updateRenderObject(
    BuildContext context,
    covariant _CardSizeReporter renderObject,
  ) => renderObject.onSize = onSize;
}

class _CardSizeReporter extends RenderProxyBox {
  _CardSizeReporter(this.onSize);
  ValueChanged<Size> onSize;
  Size? _lastSize;
  @override
  void performLayout() {
    super.performLayout();
    if (_lastSize == size) return;
    _lastSize = size;
    final measured = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(measured);
    });
  }
}
