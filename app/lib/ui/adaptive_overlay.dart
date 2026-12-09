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
    builder: builder,
  );
}

/// Computes a [RelativeRect] positioned at a global pointer offset (for desktop
/// right-click or anchored popup menus).
RelativeRect menuPositionAt(BuildContext context, Offset globalPosition) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final size = overlay?.size ?? MediaQuery.sizeOf(context);
  return RelativeRect.fromRect(
    Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
    Offset.zero & size,
  );
}

/// Computes a [RelativeRect] anchored to the render box of [anchorContext]
/// (typically a button's `BuildContext`).
RelativeRect menuPositionFromContext(
  BuildContext anchorContext, {
  Offset offset = Offset.zero,
}) {
  final overlay =
      Overlay.of(anchorContext).context.findRenderObject() as RenderBox?;
  final box = anchorContext.findRenderObject() as RenderBox?;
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
