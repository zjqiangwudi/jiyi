import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A single short tap never stops a recording. Pointer interruption and leaving
/// the button both discard the current hold, rather than preserving progress.
class HoldToFinishButton extends StatefulWidget {
  const HoldToFinishButton({super.key, required this.onComplete});

  final Future<void> Function() onComplete;
  static const holdDuration = Duration(milliseconds: 1500);

  @override
  State<HoldToFinishButton> createState() => _HoldToFinishButtonState();
}

class _HoldToFinishButtonState extends State<HoldToFinishButton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _progress;
  int? _pointer;
  bool _busy = false;
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _progress =
        AnimationController(
          vsync: this,
          duration: HoldToFinishButton.holdDuration,
          // Reduced-motion preferences must never shorten a safety gesture.
          animationBehavior: AnimationBehavior.preserve,
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed &&
              _pointer != null &&
              !_busy) {
            unawaited(_complete());
          }
        });
  }

  void _cancel() {
    if (!mounted) return;
    _progress.reset();
    if (_pointer != null) setState(() => _pointer = null);
  }

  void _down(PointerDownEvent event) {
    if (!mounted ||
        _busy ||
        _confirming ||
        _pointer != null ||
        (event.buttons & kPrimaryButton) == 0) {
      return;
    }
    setState(() => _pointer = event.pointer);
    _progress.forward(from: 0);
  }

  void _move(PointerMoveEvent event) {
    if (!mounted || event.pointer != _pointer || _busy) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.size.contains(box.globalToLocal(event.position))) {
      _cancel();
    }
  }

  void _up(PointerEvent event) {
    if (event.pointer == _pointer) _cancel();
  }

  Future<void> _complete() async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    unawaited(HapticFeedback.mediumImpact());
    try {
      await widget.onComplete();
    } finally {
      if (mounted) {
        _progress.reset();
        setState(() {
          _busy = false;
          _pointer = null;
        });
      }
    }
  }

  // Assistive technology and keyboard users get the same protection through an
  // explicit confirmation, without needing to perform a timed pointer gesture.
  Future<void> _accessibleFinish() async {
    if (!mounted || _busy || _confirming) return;
    _cancel();
    _confirming = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('结束这次徒步？'),
        content: const Text('已走过的轨迹和打卡会保留，结束后将停止记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('继续徒步'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('结束并保存'),
          ),
        ],
      ),
    );
    _confirming = false;
    if (mounted && confirmed == true) await _complete();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _cancel();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: !_busy,
    label: '结束徒步',
    hint: '持续按住 1.5 秒，松手取消；辅助操作会先询问确认',
    onTap: _busy ? null : _accessibleFinish,
    child: FocusableActionDetector(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            unawaited(_accessibleFinish());
            return null;
          },
        ),
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: ExcludeSemantics(
          child: AnimatedBuilder(
            animation: _progress,
            builder: (context, _) => ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 48,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Color(0xFFF5EAE3)),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: _progress.value,
                        heightFactor: 1,
                        child: const ColoredBox(color: Color(0xFFC7774D)),
                      ),
                    ),
                    Center(
                      child: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF8F4D2F),
                              ),
                            )
                          : Text(
                              _pointer == null ? '长按结束' : '松手取消',
                              style: const TextStyle(
                                color: Color(0xFF6A3D28),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    _pointer = null;
    WidgetsBinding.instance.removeObserver(this);
    _progress.dispose();
    super.dispose();
  }
}
