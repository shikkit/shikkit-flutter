import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shikkit_core/file_conversation_store.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

/// The ready-made file store (CR-0025): one JSON file per key, named by the
/// SHA-256 hex of the UTF-8 key, written through a temporary file that is
/// renamed into place, damaged files discarded, other I/O errors surfaced.
void main() {
  late Directory folder;
  late FileConversationStore store;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('file_conversation_store');
    store = FileConversationStore(folder.path);
  });

  tearDown(() async {
    if (folder.existsSync()) {
      await folder.delete(recursive: true);
    }
  });

  StoredConversation record([DateTime? at]) {
    final time = (at ?? DateTime.utc(2026, 12, 20, 9, 30)).toIso8601String();
    return StoredConversation.fromJson({
      'schemaVersion': 1,
      'savedAt': time,
      'lastActivityAt': time,
      'rows': [
        {'kind': 'user', 'text': 'Where is my order?', 'at': time},
        {
          'kind': 'action',
          'name': 'lookup_status',
          'label': 'Lookup status',
          'arguments': {'id': 'a'},
          'status': 'succeeded',
          'at': time,
          'result': {'id': 'a'},
        },
      ],
      'history': [
        {'role': 'user', 'content': 'Where is my order?'},
        {'role': 'assistant', 'content': 'It is on its way.'},
      ],
    });
  }

  String fileName(String key) => '${sha256.convert(utf8.encode(key))}.json';

  File fileFor(String key) => File('${folder.path}/${fileName(key)}');

  test('save then load round trips the record', () async {
    await store.save('u1', record());
    final loaded = await store.load('u1');
    expect(loaded, isNotNull);
    expect(loaded!.schemaVersion, 1);
    expect(loaded.savedAt, DateTime.utc(2026, 12, 20, 9, 30));
    expect(loaded.lastActivityAt, DateTime.utc(2026, 12, 20, 9, 30));
    expect(loaded.rows, record().rows);
    expect(loaded.history.map((message) => message.content), [
      'Where is my order?',
      'It is on its way.',
    ]);
  });

  test(
    'the file name is the SHA-256 hex of the UTF-8 key plus .json',
    () async {
      await store.save('user one', record());
      expect(fileFor('user one').existsSync(), isTrue);
      expect(
        folder.listSync().map((entry) => entry.uri.pathSegments.last),
        unorderedEquals(<String>[fileName('user one')]),
      );
    },
  );

  test('no temporary file is left after a save', () async {
    await store.save('u1', record());
    expect(folder.listSync().whereType<File>(), hasLength(1));
    expect(folder.listSync().single.path, fileFor('u1').path);
  });

  test('clear removes the stored record', () async {
    await store.save('u1', record());
    await store.clear('u1');
    expect(await store.load('u1'), isNull);
    expect(fileFor('u1').existsSync(), isFalse);
    // Clearing a key with no file is a no-op.
    await expectLater(store.clear('u1'), completes);
  });

  test('a missing file loads as null', () async {
    expect(await store.load('nobody'), isNull);
  });

  test('a file that is not valid UTF-8 is deleted and loads as null', () async {
    final file = fileFor('u1');
    await file.writeAsBytes([0xff, 0xfe, 0xfd, 0x00]);
    expect(await store.load('u1'), isNull);
    expect(file.existsSync(), isFalse);
  });

  test('a file that is not valid JSON is deleted and loads as null', () async {
    final file = fileFor('u1');
    await file.writeAsString('not json at all');
    expect(await store.load('u1'), isNull);
    expect(file.existsSync(), isFalse);
  });

  test(
    'a file that is not a valid record is deleted and loads as null',
    () async {
      final file = fileFor('u1');
      await file.writeAsString('{"schemaVersion":1}');
      expect(await store.load('u1'), isNull);
      expect(file.existsSync(), isFalse);
    },
  );

  test('other I/O errors throw', () async {
    // An unreadable directory is a real I/O problem, not a missing or
    // damaged record. (Skipped when the test runs as root, which ignores
    // file permissions.)
    final locked = Directory.systemTemp.createTempSync('locked_store');
    void chmod(String mode) => Process.runSync('chmod', [mode, locked.path]);
    addTearDown(() {
      chmod('700');
      locked.deleteSync(recursive: true);
    });
    final target = FileConversationStore(locked.path);
    await target.save('u1', record());
    chmod('000');
    final process = Process.runSync('id', ['-u']);
    final isRoot = process.stdout.toString().trim() == '0';
    if (!isRoot) {
      await expectLater(target.load('u1'), throwsA(isA<FileSystemException>()));
    }
  });

  test('concurrent saves on one instance run in order', () async {
    final first = store.save('u1', record(DateTime.utc(2026, 12, 1)));
    final second = store.save('u1', record(DateTime.utc(2026, 12, 2)));
    await Future.wait([first, second]);
    expect((await store.load('u1'))!.lastActivityAt, DateTime.utc(2026, 12, 2));
    expect(folder.listSync().whereType<File>(), hasLength(1));
  });

  test('two keys never cross', () async {
    await store.save('a', record(DateTime.utc(2026, 12, 1)));
    await store.save('b', record(DateTime.utc(2026, 12, 2)));
    expect((await store.load('a'))!.lastActivityAt, DateTime.utc(2026, 12, 1));
    expect((await store.load('b'))!.lastActivityAt, DateTime.utc(2026, 12, 2));
    await store.clear('a');
    expect(await store.load('a'), isNull);
    expect(await store.load('b'), isNotNull);
  });

  test('the directory is created when missing', () async {
    final nested = FileConversationStore('${folder.path}/made/up/dirs');
    await nested.save('u1', record());
    expect(await nested.load('u1'), isNotNull);
  });
}
