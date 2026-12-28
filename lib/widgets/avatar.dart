import 'package:material_ui/material_ui.dart';

import 'package:nerdz/api/models.dart';
import 'package:nerdz/widgets/user_image.dart';

/// Round avatar of a user or a project (photo, or its initial).
class Avatar extends StatelessWidget {
  const new({super.key, this.info, this.url, this.label = '', this.size = 40, this.onTap});

  final Info? info;
  final String? url;
  final String label;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final src = url ?? info?.avatar((size * 2).round()) ?? '';
    final text = (info?.handle ?? label).trim();
    final initial = text.isEmpty ? '?' : text.characters.first.toUpperCase();
    final scheme = Theme.of(context).colorScheme;
    final square = info?.isProject ?? false;
    final radius = square ? BorderRadius.circular(size * .22) : BorderRadius.circular(size / 2);
    final Widget fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .18), borderRadius: radius),
      child: Text(
        initial,
        style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: size * .42),
      ),
    );
    var child = src.isEmpty
        ? fallback
        : ClipRRect(
            borderRadius: radius,
            child: UserImage(
              src,
              width: size,
              height: size,
              fit: BoxFit.cover,
              placeholder: (_) => fallback,
              error: (_) => fallback,
            ),
          );
    if (onTap != null) {
      child = InkWell(
        onTap: onTap,
        customBorder: RoundedRectangleBorder(borderRadius: radius),
        child: child,
      );
    }
    return Semantics(label: text, image: true, child: child);
  }
}
