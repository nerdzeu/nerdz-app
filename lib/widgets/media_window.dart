import 'package:material_ui/material_ui.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/user_image.dart';

/// Shows [child] (the image or the video at [url]) in a window over the wide layout, which fades
/// behind it. The window is as large as [child], if there is room.
Future<void> showMediaWindow(BuildContext context, String url, Widget child, {VoidCallback? onBrowser}) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .75),
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(40),
        // the default is wider than many images
        constraints: const BoxConstraints(),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: _MediaWindow(url: url, onBrowser: onBrowser, child: child),
      ),
    );

Future<void> showImageWindow(BuildContext context, String url) => showMediaWindow(
  context,
  url,
  InteractiveViewer(
    maxScale: 6,
    child: Center(
      widthFactor: 1,
      heightFactor: 1,
      child: UserImage(
        url,
        placeholder: (_) => const Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()),
        error: (_) => const SizedBox(
          width: 320,
          height: 200,
          child: EmptyState(icon: Icons.broken_image_outlined, message: 'The image does not load'),
        ),
      ),
    ),
  ),
);

class _MediaWindow extends StatelessWidget {
  const new({required this.url, required this.onBrowser, required this.child});
  final String url;
  final VoidCallback? onBrowser;
  final Widget child;

  static const _barHeight = 48.0;

  /// The same on the sides and at the bottom.
  static const _frame = 12.0;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(_frame, _barHeight, _frame, _frame),
        child: ConstrainedBox(
          // room for the buttons
          constraints: const BoxConstraints(minWidth: 88, minHeight: 64),
          child: child,
        ),
      ),
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: _barHeight,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Open in browser',
              icon: const Icon(Icons.open_in_browser),
              onPressed: () {
                onBrowser?.call();
                openUrl(context, url, inBrowser: true);
              },
            ),
            IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()),
            const SizedBox(width: 4),
          ],
        ),
      ),
    ],
  );
}
