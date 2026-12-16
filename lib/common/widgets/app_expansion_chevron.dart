import 'package:flutter/material.dart';

import '../../services/app_log.dart';
import 'app_icon.dart';

/// Follows the containing tile's expansion state without owning another copy.
class AppExpansionChevron extends StatelessWidget {
  const AppExpansionChevron({super.key});

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/app_expansion_chevron.dart::AppExpansionChevron.build',
    );
    final controller = ExpansibleController.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        AppLog.instance.trace(
          'lib/common/widgets/app_expansion_chevron.dart::AppExpansionChevron.build.closure#1',
        );
        return AnimatedRotation(
          turns: controller.isExpanded ? .5 : 0,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: child,
        );
      },
      child: const AppIcon(Icons.expand_more),
    );
  }
}
