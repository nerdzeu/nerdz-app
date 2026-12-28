import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:provider/provider.dart';

/// The image at an address that a user wrote. Its host must not see who looks at it: the image comes
/// from where [NerdzApi.imageUrl] says, never from [url] itself, and without an answer it is an error.
class UserImage extends StatefulWidget {
  const new(
    this.url, {
    required this.placeholder,
    required this.error,
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;
  final WidgetBuilder placeholder;
  final WidgetBuilder error;

  @override
  State<UserImage> createState() => _UserImageState();
}

class _UserImageState extends State<UserImage> {
  String? _address;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(UserImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _find();
  }

  void _find() {
    final api = context.read<NerdzApi?>();
    _address = api?.knownImageUrl(widget.url);
    _failed = api == null;
    if (api != null && _address == null) unawaited(_ask(api, widget.url));
  }

  Future<void> _ask(NerdzApi api, String url) async {
    String? address;
    try {
      address = await api.imageUrl(url);
    } on Object catch (_) {
      // offline, or not an address that the server accepts
    }
    if (!mounted || widget.url != url) return;
    setState(() {
      _address = address;
      _failed = address == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.error(context);
    final address = _address;
    if (address == null) return widget.placeholder(context);
    return CachedNetworkImage(
      imageUrl: address,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      alignment: widget.alignment,
      placeholder: (context, _) => widget.placeholder(context),
      errorWidget: (context, _, _) => widget.error(context),
    );
  }
}
