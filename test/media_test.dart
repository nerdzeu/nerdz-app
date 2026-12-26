import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/widgets/media_upload.dart';
import 'package:provider/provider.dart';

TextEditingValue _at(String text, int caret) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: caret),
);

/// The media host, with a video: the first question about it finds no connection.
class _VideoApi extends NerdzApi {
  final sent = Completer<void>();
  int asked = 0;

  MediaFile _video(String status) => MediaFile.fromJson({
    'id': 'cWd87Kb',
    'type': 'video',
    'status': status,
    'url': 'https://i.nerdz.eu/cWd87Kb.webm',
  });

  @override
  Future<MediaFile> uploadMedia(String name, int length, Stream<List<int>> Function() open) async {
    await sent.future;
    return _video('processing');
  }

  @override
  Future<MediaFile> mediaFile(String id) async {
    if (++asked == 1) throw http.ClientException('Software caused connection abort');
    return _video('ready');
  }
}

void main() {
  group('MediaFile', () {
    test('from the media host and from the public list', () {
      final mine = MediaFile.fromJson({
        'id': 'PtY2MXU',
        'type': 'image',
        'status': 'ready',
        'url': 'https://i.nerdz.eu/PtY2MXU.webp',
        'thumbnail': 'https://i.nerdz.eu/PtY2MXU.thumb.webp',
        'width': 800,
        'height': 600,
        'size': 51234,
        'created_at': '2026-12-22T10:00:00Z',
      });
      expect(mine.ready, isTrue);
      expect(mine.isVideo, isFalse);
      expect(mine.postPid, 0);
      expect(mine.markup(markdown: true), '![](https://i.nerdz.eu/PtY2MXU.webp)');
      expect(mine.markup(markdown: false), '[img]https://i.nerdz.eu/PtY2MXU.webp[/img]');

      final public = MediaFile.fromJson({
        'id': 'h5VNsYU',
        'type': 'video',
        'url': 'https://i.nerdz.eu/h5VNsYU.webm',
        'thumbnail': 'https://i.nerdz.eu/h5VNsYU.thumb.webp',
        'poster': 'https://i.nerdz.eu/h5VNsYU.poster.webp',
        'duration': 12.4,
        'created_at': '2026-12-22T10:00:00Z',
        'post': {'project': false, 'board_id': 1, 'board': 'nessuno', 'pid': 7448},
      });
      // the public list has no status: only ready files are in it
      expect(public.ready, isTrue);
      expect(public.isVideo, isTrue);
      expect(public.postBoard, 'nessuno');
      expect(public.postPid, 7448);
      expect(public.markup(markdown: true), 'https://i.nerdz.eu/h5VNsYU.webm');
      expect(videoDuration(public.duration), '0:12');
    });
  });

  group('upload placeholders', () {
    test('the name without what breaks the Markdown', () {
      expect(uploadPlaceholder('a [b] (c).png', 3), '![Uploading a b c.png… (3)]()');
      expect(uploadPlaceholder('[]', 1), '![Uploading file… (1)]()');
    });

    test('inserted as a paragraph of its own', () {
      expect(insertParagraph(_at('', 0), 'X').text, 'X');
      final v = insertParagraph(_at('hello world', 5), 'X');
      expect(v.text, 'hello\n\nX\n\nworld');
      expect(v.selection.baseOffset, 'hello\n\nX'.length);
      expect(insertParagraph(_at('hello\n', 6), 'X').text, 'hello\n\nX');
    });

    test('found while the upload is in progress', () {
      final mark = uploadPlaceholder('clip [1].mp4', 7);
      expect(hasUploadPlaceholder('hello\n\n$mark\n\nworld'), isTrue);
      expect(hasUploadPlaceholder('hello ![](https://i.nerdz.eu/PtY2MXU.webp)'), isFalse);
      expect(hasUploadPlaceholder('![Uploading by hand]()'), isFalse);
    });

    test('replaced by the file, or taken away with its paragraph', () {
      const mark = '![Uploading a.png… (1)]()';
      final v = _at('hello\n\n$mark\n\nworld', 2);
      final done = replacePlaceholder(v, mark, '![](u)')!;
      expect(done.text, 'hello\n\n![](u)\n\nworld');
      expect(done.selection.baseOffset, 2);
      expect(replacePlaceholder(v, mark, '')!.text, 'hello\n\nworld');
      expect(replacePlaceholder(_at('hello', 0), mark, 'x'), isNull);
    });
  });

  group('waitConverted', () {
    MediaFile video(String status) => MediaFile.fromJson({'id': 'cWd87Kb', 'type': 'video', 'status': status});
    // the answers, in order: a status, or an error to throw; the last one repeats
    var asked = 0;
    Future<MediaFile?> wait(List<Object> answers, {bool Function()? stop}) {
      asked = 0;
      return waitConverted(
        video('processing'),
        (id) async {
          final a = answers[asked < answers.length ? asked : answers.length - 1];
          asked++;
          if (a is String) return video(a);
          throw a as Exception;
        },
        stop: stop ?? () => false,
        every: Duration.zero,
      );
    }

    test('a lost connection does not lose the video', () async {
      final m = await wait([
        'processing',
        http.ClientException('Software caused connection abort'),
        TimeoutException('no answer'),
        ApiException(502, 'Bad Gateway'),
        'processing',
        'ready',
      ]);
      expect(m!.ready, isTrue);
      expect(asked, 6);
    });

    test('an answer about the file ends it', () async {
      await expectLater(wait([ApiException(404, 'not found')]), throwsA(isA<ApiException>()));
      expect(asked, 1);
      expect((await wait(['failed']))!.ready, isFalse);
    });

    test('gives up without a connection, or when nobody waits', () async {
      await expectLater(wait([http.ClientException('offline')]), throwsA(isA<ApiException>()));
      expect(asked, maxMissedAnswers);
      expect(await wait(['processing'], stop: () => asked == 2), isNull);
    });
  });

  testWidgets('a video is uploading, then converting, then there', (tester) async {
    final api = _VideoApi();
    final text = DraftController();
    addTearDown(text.dispose);
    await tester.pumpWidget(
      Provider<NerdzApi>.value(
        value: api,
        child: MaterialApp(
          home: Scaffold(body: TextField(controller: text)),
        ),
      ),
    );
    final done = uploadInto(tester.element(find.byType(TextField)), text, [
      (name: 'clip.mp4', length: 3, open: () => Stream.value([1, 2, 3])),
    ]);
    expect(text.text, startsWith('![Uploading clip.mp4…'));
    api.sent.complete();
    await tester.pump();
    expect(text.text, startsWith('![Converting clip.mp4…'));
    expect(hasUploadPlaceholder(text.text), isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(api.asked, 1);
    expect(text.text, startsWith('![Converting clip.mp4…'));
    expect(find.byType(SnackBar), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await done;
    expect(text.text, contains('https://i.nerdz.eu/cWd87Kb.webm'));
    expect(hasUploadPlaceholder(text.text), isFalse);
  });

  test('video names and sizes', () {
    expect(isVideoName('clip.MP4'), isTrue);
    expect(isVideoName('photo.jpg'), isFalse);
    expect(fileSize(2 * 1024 * 1024), '2.0 MB');
    expect(fileSize(1500), '2 KB');
  });
}
