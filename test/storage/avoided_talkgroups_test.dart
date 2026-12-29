import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/talkgroups.dart';
import 'package:trp_quick_edit/storage/avoided_talkgroups.dart';
import 'package:trp_quick_edit/storage/preferences.dart';

class _BlockingStorage implements PreferenceStorage {
  final Completer<void> gate = Completer<void>();
  final List<String> values = <String>[];
  String? stored;

  @override
  String? readString(String key) => stored;

  @override
  Future<void> writeString(String key, String value) async {
    await gate.future;
    stored = value;
    values.add(value);
  }
}

void main() {
  group('avoided talkgroups serialization', () {
    test('round-trips unique keys in a versioned value', () {
      final encoded = encodeAvoidedTalkgroups(<TalkgroupKey>[
        const TalkgroupKey(8, 102),
        const TalkgroupKey(7, 101),
        const TalkgroupKey(7, 101),
      ]);
      final json = jsonDecode(encoded) as Map<String, dynamic>;
      expect(json['version'], avoidedTalkgroupsPreferencesVersion);
      expect(json['talkgroups'], <Map<String, int>>[
        <String, int>{'systemId': 7, 'talkgroupId': 101},
        <String, int>{'systemId': 8, 'talkgroupId': 102},
      ]);
      expect(decodeAvoidedTalkgroups(encoded), <TalkgroupKey>{
        const TalkgroupKey(7, 101),
        const TalkgroupKey(8, 102),
      });
    });

    test('malformed, wrong-version and missing values yield an empty set', () {
      for (final raw in <String?>[
        null,
        '',
        '   ',
        'not json',
        '[]',
        '"text"',
        '{"version":2,"talkgroups":[{"systemId":7,"talkgroupId":101}]}',
        '{"version":1,"talkgroups":"bad"}',
      ]) {
        expect(decodeAvoidedTalkgroups(raw), isEmpty, reason: '$raw');
      }
    });

    test('invalid entries are skipped and valid duplicates collapse', () {
      final decoded = decodeAvoidedTalkgroups(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'talkgroups': <Object?>[
            <String, dynamic>{'systemId': 7, 'talkgroupId': 101},
            <String, dynamic>{'systemId': 7, 'talkgroupId': 101},
            <String, dynamic>{'systemId': '8', 'talkgroupId': '102'},
            <String, dynamic>{'systemId': -1, 'talkgroupId': 101},
            <String, dynamic>{'systemId': 7, 'talkgroupId': 'bad'},
            <String, dynamic>{'systemId': 7},
            'bad',
            null,
          ],
        }),
      );
      expect(decoded, <TalkgroupKey>{
        const TalkgroupKey(7, 101),
        const TalkgroupKey(8, 102),
      });
    });
  });

  group('avoided talkgroups store', () {
    test('loads stored keys and queues writes in order', () async {
      final storage = _BlockingStorage();
      final store = AvoidedTalkgroupsStore(storage);
      final first = store.save(<TalkgroupKey>{const TalkgroupKey(7, 101)});
      final second = store.save(<TalkgroupKey>{
        const TalkgroupKey(7, 101),
        const TalkgroupKey(7, 102),
      });
      expect(storage.values, isEmpty);
      storage.gate.complete();
      await Future.wait<void>(<Future<void>>[first, second]);
      await store.whenIdle;
      expect(storage.values, hasLength(2));
      expect(decodeAvoidedTalkgroups(storage.values.last), <TalkgroupKey>{
        const TalkgroupKey(7, 101),
        const TalkgroupKey(7, 102),
      });
      expect(store.load(), decodeAvoidedTalkgroups(storage.values.last));
    });

    test('storage write failures do not break the store', () async {
      final store = AvoidedTalkgroupsStore(_ThrowingStorage());
      await store.save(<TalkgroupKey>{const TalkgroupKey(7, 101)});
      await store.whenIdle;
      expect(store.load(), isEmpty);
    });
  });
}

class _ThrowingStorage implements PreferenceStorage {
  @override
  String? readString(String key) => null;

  @override
  Future<void> writeString(String key, String value) async {
    throw StateError('storage unavailable');
  }
}
