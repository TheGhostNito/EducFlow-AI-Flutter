import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Aplica el área segura y la política de foco a todas las rutas.
class AppViewport extends StatefulWidget {
  const AppViewport({super.key, required this.child});

  final Widget child;

  @override
  State<AppViewport> createState() => _AppViewportState();
}

class _AppViewportState extends State<AppViewport> {
  final _outsideTaps = <int, (PointerDownEvent, FocusNode)>{};

  void _trackTap(EditableTextTapOutsideIntent intent) {
    final event = intent.pointerDownEvent;
    if (event.buttons == kPrimaryButton) {
      _outsideTaps[event.pointer] = (event, intent.focusNode);
    }
  }

  void _trackMovement(PointerMoveEvent event) {
    final tap = _outsideTaps[event.pointer];
    if (tap != null && _movedBeyondSlop(event, tap.$1)) {
      _outsideTaps.remove(event.pointer);
    }
  }

  bool _movedBeyondSlop(PointerEvent event, PointerDownEvent down) {
    final slop = computeHitSlop(
      down.kind,
      MediaQuery.gestureSettingsOf(context),
    );
    return (event.position - down.position).distance > slop;
  }

  void _finishTap(EditableTextTapUpOutsideIntent intent) {
    final event = intent.pointerUpEvent;
    final tap = _outsideTaps.remove(event.pointer);
    if (tap == null) return;
    final (down, focus) = tap;
    if (focus != intent.focusNode ||
        _movedBeyondSlop(event, down) ||
        event.timeStamp - down.timeStamp >= kLongPressTimeout) {
      return;
    }

    // Deja que el botón, la selección o la navegación procesen el gesto.
    scheduleMicrotask(() {
      if (mounted && focus.hasPrimaryFocus) focus.unfocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      // El Navigator comparte el inset con sus rutas. SafeArea también lo
      // consume en MediaQuery para los SafeArea internos y conserva viewInsets.
      child: SafeArea(
        top: false,
        child: Listener(
          onPointerMove: _trackMovement,
          onPointerCancel: (event) => _outsideTaps.remove(event.pointer),
          // TapRegionSurface entrega el intent después de este Listener.
          onPointerUp: (event) => scheduleMicrotask(() {
            _outsideTaps.remove(event.pointer);
          }),
          child: Actions(
            actions: {
              EditableTextTapOutsideIntent:
                  CallbackAction<EditableTextTapOutsideIntent>(
                    onInvoke: _trackTap,
                  ),
              EditableTextTapUpOutsideIntent:
                  CallbackAction<EditableTextTapUpOutsideIntent>(
                    onInvoke: _finishTap,
                  ),
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
