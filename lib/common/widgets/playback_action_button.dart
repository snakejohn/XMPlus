import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/app_log.dart';

class PlaybackActionButton extends StatelessWidget {
  const PlaybackActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tooltip,
    this.size = 64,
    this.emphasized = false,
    this.showLabel = true,
    this.failureKey,
    this.menuItem = false,
    this.menuValue,
    this.menuTrailing,
  });

  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final bool emphasized;
  final bool showLabel;

  /// An event token only: a new non-null value briefly shakes the icon.
  final Object? failureKey;

  final bool menuItem;
  final String? menuValue;
  final Widget? menuTrailing;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build',
    );

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (menuItem) {
      return Tooltip(
        message: tooltip ?? label,
        child: MenuItemButton(
          closeOnActivate: false,
          onPressed: onPressed,
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(0, 50)),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 12),
            ),
            visualDensity: VisualDensity.standard,
            textStyle: WidgetStatePropertyAll(theme.textTheme.bodyMedium),
          ),
          leadingIcon: IconTheme.merge(
            data: const IconThemeData(size: 20),
            child: _PlaybackFailureFeedback(
              failureKey: failureKey,
              child: icon,
            ),
          ),
          trailingIcon: menuValue == null && menuTrailing == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (menuValue != null)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 100),
                        child: Text(
                          menuValue!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (menuTrailing != null) menuTrailing!,
                  ],
                ),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
    }
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final textStyle =
        theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12);
    final fontSize = textStyle.fontSize ?? 12;
    final iconSize = 20 + (size - 48) / 4;
    final extent = math.max(
      48.0,
      showLabel
          ? size *
                math.max(
                  1.0,
                  MediaQuery.textScalerOf(context).scale(fontSize) / fontSize,
                )
          : size,
    );
    final iconWidget = IconTheme.merge(
      data: IconThemeData(size: iconSize),
      child: _PlaybackFailureFeedback(failureKey: failureKey, child: icon),
    );

    return Tooltip(
      message: tooltip ?? label,
      child: SizedBox.square(
        dimension: extent,
        child: TextButton(
          onPressed: onPressed,
          style:
              TextButton.styleFrom(
                foregroundColor: emphasized
                    ? colors.onPrimary
                    : colors.onSurfaceVariant,
                backgroundColor: emphasized ? colors.primary : null,
                disabledBackgroundColor: emphasized
                    ? colors.onSurface.withValues(alpha: 0.12)
                    : null,
                padding: const EdgeInsets.all(4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: textStyle,
                shape: showLabel
                    ? RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      )
                    : const CircleBorder(),
              ).copyWith(
                animationDuration: duration,
                shadowColor: WidgetStatePropertyAll(
                  colors.primary.withValues(alpha: .18),
                ),
                elevation: WidgetStateProperty.resolveWith((states) {
                  AppLog.instance.trace(
                    "lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build.closure#1",
                  );

                  if (!emphasized ||
                      states.contains(WidgetState.disabled) ||
                      states.contains(WidgetState.pressed)) {
                    return 0.0;
                  }
                  return states.contains(WidgetState.hovered) ? 2.5 : 1.0;
                }),
                overlayColor: WidgetStateProperty.resolveWith((states) {
                  AppLog.instance.trace(
                    "lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build.closure#2",
                  );

                  final color = emphasized ? colors.onPrimary : colors.primary;
                  if (states.contains(WidgetState.focused)) {
                    return color.withValues(alpha: .12);
                  }
                  if (states.contains(WidgetState.pressed)) {
                    return color.withValues(alpha: .1);
                  }
                  return color.withValues(
                    alpha: states.contains(WidgetState.hovered) ? .045 : 0,
                  );
                }),
                side: WidgetStateProperty.resolveWith((states) {
                  AppLog.instance.trace(
                    "lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build.closure#3",
                  );

                  return BorderSide(
                    color: states.contains(WidgetState.focused)
                        ? colors.primary.withValues(alpha: .6)
                        : Colors.transparent,
                  );
                }),
              ),
          child: showLabel
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    iconWidget,
                    const SizedBox(height: 2),
                    Flexible(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                )
              : Semantics(label: label, child: iconWidget),
        ),
      ),
    );
  }
}

class _PlaybackFailureFeedback extends StatefulWidget {
  const _PlaybackFailureFeedback({
    required this.failureKey,
    required this.child,
  });

  final Object? failureKey;
  final Widget child;

  @override
  State<_PlaybackFailureFeedback> createState() {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::_PlaybackFailureFeedback.createState',
    );
    return _PlaybackFailureFeedbackState();
  }
}

class _PlaybackFailureFeedbackState extends State<_PlaybackFailureFeedback>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shake;
  bool _reduceMotion = false;

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::_PlaybackFailureFeedbackState.initState',
    );
    super.initState();
    _shake = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: 1,
    );
  }

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::_PlaybackFailureFeedbackState.didChangeDependencies',
    );
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _shake.value = 1;
  }

  @override
  void didUpdateWidget(covariant _PlaybackFailureFeedback oldWidget) {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::_PlaybackFailureFeedbackState.didUpdateWidget',
    );
    super.didUpdateWidget(oldWidget);
    if (!_reduceMotion &&
        widget.failureKey != null &&
        widget.failureKey != oldWidget.failureKey) {
      _shake.forward(from: 0);
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::_PlaybackFailureFeedbackState.dispose',
    );
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::_PlaybackFailureFeedbackState.build',
    );
    return AnimatedBuilder(
      animation: _shake,
      child: widget.child,
      builder: (context, child) {
        AppLog.instance.trace(
          'lib/common/widgets/playback_action_button.dart::_PlaybackFailureFeedbackState.build.closure#1',
        );
        final t = _shake.value;
        return Transform.translate(
          offset: Offset(math.sin(t * math.pi * 6) * (1 - t) * 2.8, 0),
          child: child,
        );
      },
    );
  }
}
