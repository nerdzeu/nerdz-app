import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/util.dart';
import 'package:provider/provider.dart';

/// A file to upload: its name, its size and how to read it (again, if the token is renewed).
typedef MediaSource = ({String name, int length, Stream<List<int>> Function() open});

/// The limits of the media host (its configuration): the app refuses a larger file before
/// sending it.
const int maxImageBytes = 20 * 1024 * 1024;
const int maxVideoBytes = 100 * 1024 * 1024;

/// The extensions of the videos the media host converts; anything else is sent as an image.
const _videoExtensions = {'mp4', 'm4v', 'mov', 'webm', 'mkv', 'avi', '3gp'};

/// The images it reads.
const _imageExtensions = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'heif', 'avif', 'bmp'};

String _extension(String name) => name.substring(name.lastIndexOf('.') + 1).toLowerCase();

bool isVideoName(String name) => _videoExtensions.contains(_extension(name));
bool isImageName(String name) => _imageExtensions.contains(_extension(name));

/// The text of a page where files can be uploaded. An upload can end when the field is not there
/// anymore (the text is kept, for another one), but not after the text is.
class DraftController extends TextEditingController {
  new({super.text});
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The text that holds the place of a file while it uploads, as on the website:
/// ![Uploading name… (n)](), the name without what would break the Markdown.
String uploadPlaceholder(String name, int n) {
  var clean = name.replaceAll(RegExp(r'[\[\]()\r\n]'), '');
  if (clean.length > 60) clean = clean.substring(0, 60);
  if (clean.isEmpty) clean = 'file';
  return '![Uploading $clean… ($n)]()';
}

/// The placeholder [mark] once its file is sent, while the media host converts it (a video).
String convertingPlaceholder(String mark) => mark.replaceFirst('![Uploading ', '![Converting ');

/// [value] with [text] at its selection, as a paragraph of its own (a video's link must be
/// alone on its line to be a player), the caret after it.
TextEditingValue insertParagraph(TextEditingValue value, String text) {
  final v = value.text;
  final sel = value.selection;
  final start = sel.isValid ? sel.start : v.length;
  final end = sel.isValid ? sel.end : v.length;
  final before = v.substring(0, start).replaceFirst(RegExp(r'[ \t]+$'), '');
  final after = v.substring(end).replaceFirst(RegExp(r'^[ \t]+'), '');
  final pre = before.isEmpty || before.endsWith('\n\n') ? '' : (before.endsWith('\n') ? '\n' : '\n\n');
  final post = after.isEmpty || after.startsWith('\n\n') ? '' : (after.startsWith('\n') ? '\n' : '\n\n');
  final caret = (before + pre + text).length;
  return TextEditingValue(
    text: before + pre + text + post + after,
    selection: TextSelection.collapsed(offset: caret),
  );
}

/// [value] with [mark] replaced by [text]; an empty [text] takes the paragraph of [mark] away
/// too. The caret stays where the user is. Null when [mark] is not there (the user deleted it).
TextEditingValue? replacePlaceholder(TextEditingValue value, String mark, String text) {
  final v = value.text;
  var at = v.indexOf(mark);
  if (at < 0) return null;
  var end = at + mark.length;
  if (text.isEmpty) {
    if (v.startsWith('\n\n', end)) {
      end += 2;
    } else if (at >= 2 && v.substring(at - 2, at) == '\n\n') {
      at -= 2;
    }
  }
  final sel = value.selection;
  int move(int o) => o <= at ? o : (o >= end ? o + text.length - (end - at) : at + text.length);
  return TextEditingValue(
    text: v.replaceRange(at, end, text),
    selection: sel.isValid
        ? TextSelection(baseOffset: move(sel.baseOffset), extentOffset: move(sel.extentOffset))
        : TextSelection.collapsed(offset: at + text.length),
  );
}

final _placeholder = RegExp(r'!\[(?:Uploading|Converting) [^\]\n]*… \(\d+\)\]\(\)');

/// Whether [text] still holds the placeholder of a file being uploaded ([uploadPlaceholder]) or
/// converted ([convertingPlaceholder]).
bool hasUploadPlaceholder(String text) => _placeholder.hasMatch(text);

/// Says to wait when [text] still has uploads in progress: what is sent then would hold their
/// placeholders. True when it does (the caller does not send).
bool uploadsPending(BuildContext context, String text) {
  if (!hasUploadPlaceholder(text)) return false;
  showInfo(context, 'Wait for the uploads to finish');
  return true;
}

/// How many answers in a row can be missing before [waitConverted] gives up: about two minutes,
/// more when the connection hangs. They are counted, not timed: the time the app spends suspended
/// must not end the wait.
const int maxMissedAnswers = 40;

/// Whether [e] says nothing about the file: no connection, no answer in time, or a server that is
/// restarting. Android closes the connections of an app left in the background.
bool _isPassing(Object e) => e is! ApiException || e.status >= 500 || e.status == 429;

/// Waits for [video] to be converted, which the media host does after the upload (about two
/// seconds for each second of it), asking [fetch] every [every]. An answer that does not arrive is
/// asked again: the video is already there. Null when [stop] says that nobody waits anymore.
Future<MediaFile?> waitConverted(
  MediaFile video,
  Future<MediaFile> Function(String id) fetch, {
  required bool Function() stop,
  Duration every = const Duration(seconds: 3),
}) async {
  var m = video;
  var missed = 0;
  while (m.processing) {
    await Future<void>.delayed(every);
    if (stop()) return null;
    try {
      m = await fetch(m.id);
      missed = 0;
    } on Exception catch (e) {
      if (!_isPassing(e)) rethrow;
      if (++missed >= maxMissedAnswers) {
        throw ApiException(0, 'No connection: the video is uploaded, find it later in the media of your profile');
      }
    }
  }
  return m;
}

int _placeholders = 0;

/// Uploads [files] into [controller], one after the other: a placeholder goes at the caret for
/// every file at once and becomes its Markdown when the file is ready (a video once converted),
/// or goes away when the upload fails, the error shown. The user can keep writing meanwhile.
Future<void> uploadInto(BuildContext context, TextEditingController controller, List<MediaSource> files) async {
  final api = context.read<NerdzApi>();
  bool gone() => controller is DraftController ? controller._disposed : !context.mounted;
  final marks = <String>[];
  for (final f in files) {
    final mark = uploadPlaceholder(f.name, ++_placeholders);
    marks.add(mark);
    controller.value = insertParagraph(controller.value, mark);
  }
  for (var i = 0; i < files.length; i++) {
    final f = files[i];
    var text = '';
    try {
      final limit = isVideoName(f.name) ? maxVideoBytes : maxImageBytes;
      if (f.length > limit) {
        throw ApiException(413, '${f.name}: too large (max ${limit ~/ (1024 * 1024)} MB)');
      }
      final sent = await api.uploadMedia(f.name, f.length, f.open);
      if (gone()) return;
      if (sent.processing) {
        final mark = convertingPlaceholder(marks[i]);
        final next = replacePlaceholder(controller.value, marks[i], mark);
        if (next != null) controller.value = next;
        marks[i] = mark;
      }
      final m = await waitConverted(sent, api.mediaFile, stop: gone);
      if (m == null) return;
      if (!m.ready) throw ApiException(0, '${f.name}: ${m.error.isEmpty ? 'the upload failed' : m.error}');
      text = m.markup(markdown: MessageFormat.markdown);
    } on Object catch (e) {
      if (context.mounted) showError(context, e);
    }
    if (gone()) return;
    final next = replacePlaceholder(controller.value, marks[i], text);
    if (next != null) controller.value = next;
  }
}

/// Lets the user pick images and videos, and uploads them into [controller].
Future<void> pickAndUpload(BuildContext context, TextEditingController controller) async {
  final picked = await FilePicker.pickFiles(type: FileType.media);
  if (picked.isEmpty || !context.mounted) return;
  final files = <MediaSource>[];
  for (final p in picked) {
    files.add((name: p.name, length: await p.length() ?? 0, open: p.readAsByteStream));
  }
  if (context.mounted) await uploadInto(context, controller, files);
}

/// The images the keyboard inserts in a text field (on Android: the ones of Gboard, its
/// clipboard's too, the stickers and the GIFs), uploaded into [controller].
ContentInsertionConfiguration mediaInsertion(BuildContext context, TextEditingController controller) =>
    ContentInsertionConfiguration(
      allowedMimeTypes: const ['image/png', 'image/jpeg', 'image/gif', 'image/webp', 'image/heic', 'image/heif'],
      onContentInserted: (content) {
        final data = content.data;
        if (data == null || data.isEmpty) return;
        final ext = content.mimeType.split('/').last;
        final name = Uri.tryParse(content.uri)?.pathSegments.lastOrNull ?? 'image.$ext';
        unawaited(uploadInto(context, controller, [(name: name, length: data.length, open: () => Stream.value(data))]));
      },
    );

/// The button that uploads images and videos into [controller].
class MediaUploadButton extends StatelessWidget {
  const new({super.key, required this.controller, this.compact = false});

  final TextEditingController controller;

  /// In the bars of the comments and of the messages.
  final bool compact;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Upload images or videos',
    icon: Icon(Icons.add_photo_alternate_outlined, size: compact ? 22 : 20),
    visualDensity: VisualDensity.compact,
    onPressed: () => unawaited(pickAndUpload(context, controller)),
  );
}

/// The size of a file, for people.
String fileSize(int bytes) =>
    bytes >= 1024 * 1024 ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB' : '${(bytes / 1024).ceil()} KB';

/// The duration of a video, m:ss.
String videoDuration(double seconds) {
  final s = seconds.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// The thumbnail of a file of the media host (a video with its duration), for the lists.
class MediaThumbnail extends StatelessWidget {
  const new(this.file, {super.key});
  final MediaFile file;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!file.ready) {
      return Container(
        color: scheme.surfaceContainerHighest,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(8),
        child: file.processing
            ? const CircularProgressIndicator(strokeWidth: 2)
            : Text(
                file.error.isEmpty ? 'Failed' : file.error,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        CachedNetworkImage(
          imageUrl: file.thumbnail,
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => Container(color: scheme.surfaceContainerHighest),
        ),
        if (file.isVideo) ...[
          const Center(child: Icon(Icons.play_circle_fill, size: 40, color: Colors.white)),
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
              child: Text(videoDuration(file.duration), style: const TextStyle(color: Colors.white, fontSize: 11)),
            ),
          ),
        ],
      ],
    );
  }
}
