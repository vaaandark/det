import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Returns `true` when the app should follow desktop UI idioms (anchored
/// context menus, compact centered dialogs, hover actions) instead of mobile
/// bottom sheets.
bool isDesktopUi(BuildContext context) {
  final isDesktopPlatform =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);
  if (isDesktopPlatform) return true;
  return MediaQuery.sizeOf(context).width >= 720;
}

/// Presents a compact centered [Dialog] on desktop / wide viewports and a
/// native modal bottom sheet on narrow touch screens.
Future<T?> showAdaptiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double desktopMaxWidth = 440,
  bool showDragHandle = true,
  bool isScrollControlled = true,
  Color? backgroundColor,
}) {
  final bg = backgroundColor ?? context.det.surface;
  if (isDesktopUi(context)) {
    return showDialog<T>(
      context: context,
      builder: (dialogContext) {
        final size = MediaQuery.sizeOf(dialogContext);
        return Dialog(
          backgroundColor: bg,
          surfaceTintColor: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 28,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: dialogContext.det.line),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: desktopMaxWidth,
              maxHeight: size.height * 0.84,
            ),
            child: builder(dialogContext),
          ),
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: bg,
    showDragHandle: showDragHandle,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetContext) {
      final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
      return AnimatedPadding(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: bottomInset),
        child: builder(sheetContext),
      );
    },
  );
}

/// Computes a [RelativeRect] positioned slightly away from a global pointer
/// offset (for desktop right-click menus) so the pointer never lands directly
/// on the first menu item by accident.
RelativeRect menuPositionAt(
  BuildContext context,
  Offset globalPosition, {
  Offset offset = const Offset(10, 8),
  double estimatedMenuWidth = 220,
}) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final size = overlay?.size ?? MediaQuery.sizeOf(context);
  final maxX = (size.width - 8.0).clamp(8.0, double.infinity);
  final maxY = (size.height - 8.0).clamp(8.0, double.infinity);
  final fitsRight =
      globalPosition.dx + offset.dx + estimatedMenuWidth <= size.width - 8.0;
  final left = fitsRight
      ? (globalPosition.dx + offset.dx).clamp(8.0, maxX)
      : (globalPosition.dx - offset.dx - estimatedMenuWidth).clamp(8.0, maxX);
  final top = (globalPosition.dy + offset.dy).clamp(8.0, maxY);
  return RelativeRect.fromRect(
    Rect.fromLTWH(left, top, 1, 1),
    Offset.zero & size,
  );
}

/// Computes a [RelativeRect] anchored to the render box of [anchorContext]
/// (typically a button's `BuildContext`).
RelativeRect menuPositionFromContext(
  BuildContext anchorContext, {
  Offset offset = Offset.zero,
}) {
  final overlayRo = Overlay.of(anchorContext).context.findRenderObject();
  final overlay = overlayRo is RenderBox ? overlayRo : null;
  final anchorRo = anchorContext.findRenderObject();
  final box = anchorRo is RenderBox ? anchorRo : null;
  final overlaySize = overlay?.size ?? MediaQuery.sizeOf(anchorContext);
  if (box == null || overlay == null) {
    return RelativeRect.fromLTRB(
      overlaySize.width / 2,
      overlaySize.height / 2,
      overlaySize.width / 2,
      overlaySize.height / 2,
    );
  }
  final topLeft = box.localToGlobal(offset, ancestor: overlay);
  final bottomRight = box.localToGlobal(
    box.size.bottomRight(offset),
    ancestor: overlay,
  );
  return RelativeRect.fromRect(
    Rect.fromPoints(topLeft, bottomRight),
    Offset.zero & overlaySize,
  );
}
