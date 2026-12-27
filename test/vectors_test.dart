import 'dart:convert';
import 'dart:io';

import 'package:mecp/mecp.dart' as mecp;
import 'package:test/test.dart';

dynamic readJson(String path) => jsonDecode(File('test/data/$path').readAsStringSync());

const fields = [
  'appDesignator',
  'pax',
  'gps',
  'timestamp',
  'language',
  'callsign',
  'reference',
  'duration',
];

String twoDigits(int value) => value.toString().padLeft(2, '0');
String hourMinute(mecp.HourMinute time) => '${twoDigits(time.hour)}:${twoDigits(time.minute)}';

Map<String, Object?> conventionsJson(mecp.Message message) => {
      'appDesignator': message.appDesignator,
      'pax': message.pax,
      'gps': message.gps == null ? null : {'lat': message.gps!.lat, 'lon': message.gps!.lon},
      'timestamp': message.timestamp == null ? null : hourMinute(message.timestamp!),
      'language': message.language,
      'callsign': message.callsign,
      'reference': message.reference,
      'duration': message.duration?.inMinutes,
    };

/// The message an encoder is given for a case: its `message` and `expect`.
mecp.Message encoderInput(Map<String, dynamic> rest, Map<String, dynamic> expected) {
  final gps = expected['gps'] as Map<String, dynamic>?;
  final timestamp = (expected['timestamp'] as String?)?.split(':').map(int.parse).toList();
  final freetext = rest['freetext'] as String;
  return mecp.Message(
    severity: rest['severity'] as int,
    codes: (rest['codes'] as List).cast<String>(),
    appDesignator: expected['appDesignator'] as String?,
    gps: gps == null
        ? null
        : (lat: (gps['lat'] as num).toDouble(), lon: (gps['lon'] as num).toDouble()),
    timestamp: timestamp == null ? null : (hour: timestamp[0], minute: timestamp[1]),
    language: expected['language'] as String?,
    callsign: expected['callsign'] as String?,
    reference: expected['reference'] as String?,
    pax: expected['pax'] as int?,
    duration: expected['duration'] == null ? null : Duration(minutes: expected['duration'] as int),
    freetextTail: freetext.isEmpty ? null : freetext,
  );
}

/// §6.1 Encoders: an encoder refuses more than 200 bytes or a byte-order mark.
bool isTransmittable(String message) =>
    utf8.encode(message).length <= 200 && !message.contains('\uFEFF');

// The JSON number 48.856612499999999999 and 48.8566125 are the same double, but
// §6.6 rounds coordinates as written, so a double can't carry this case's input.
const coordinateBeyondDoublePrecision =
    'GPS: round from the capture digit string, not the IEEE double';

String? tailOf(String message) => mecp.Message.tryParse(message)!.freetextTail;

void main() {
  group('upstream freetext', () {
    test('schemaVersion', () {
      expect(readJson('upstream/freetext/manifest.json')['schemaVersion'], 3);
    });
    for (final upstreamTest in readJson('upstream/freetext/tests.json') as List) {
      test(upstreamTest['title'], () {
        final message = mecp.Message.tryParse(upstreamTest['input'] as String);
        final expected = upstreamTest['expect'] as Map<String, dynamic>?;
        if (expected == null) return expect(message, isNull);
        expect(message, isNotNull);
        expect(conventionsJson(message!), {for (final field in fields) field: expected[field]});
        final rest = upstreamTest['message'] as Map<String, dynamic>;
        expect([message.severity, message.codes, message.freetextTail ?? ''],
            [rest['severity'], rest['codes'], rest['freetext']]);
      });
      if (upstreamTest['canonical'] case final String canonical) {
        test('encode: ${upstreamTest['title']}',
            skip: upstreamTest['title'] == coordinateBeyondDoublePrecision, () {
          final encoded =
              encoderInput(upstreamTest['message'], upstreamTest['expect']).encode(1 << 20);
          expect(encoded, isTransmittable(canonical) ? canonical : isNull);
        });
      }
    }
  });

  group('freetextTail', () {
    test('drops claimed tokens and collapses spaces', () {
      expect(tailOf('MECP/0/M01 need help 2pax at 48.65,20.13 now'), 'need help at now');
    });
    test('keeps the boundaries around a claimed token', () {
      expect(tailOf('MECP/1/S01 (4pax) ok'), '() ok');
    });
    test('is null when every token is claimed', () {
      expect(tailOf('MECP/0/M01 2pax 48.65,20.13'), isNull);
    });
    test('is null without freetext', () {
      expect(tailOf('MECP/0/M01'), isNull);
    });
  });

  group('encode', () {
    test('writes conventions in decode order, then the tail', () {
      const message = mecp.Message(
        severity: 2,
        codes: ['C01', 'R03'],
        gps: (lat: 48.652, lon: 20.1305),
        timestamp: (hour: 6, minute: 30),
        pax: 2,
        duration: Duration(minutes: 90),
        freetextTail: 'at hut',
      );
      expect(message.encode(200), 'MECP/2/C01 R03 48.652,20.1305 @0630 2pax 1h30min at hut');
    });
    test('puts the app designator first', () {
      const message = mecp.Message(severity: 3, codes: ['U04'], appDesignator: 'rem', pax: 3);
      expect(message.encode(200), 'MECP/3/U04 rem 3pax');
    });
    test('writes durations in days, hours or minutes', () {
      String? withDuration(int minutes) =>
          mecp.Message(severity: 3, codes: const ['R03'], duration: Duration(minutes: minutes))
              .encode(200);
      expect(withDuration(2880), 'MECP/3/R03 2d');
      expect(withDuration(120), 'MECP/3/R03 2h');
      expect(withDuration(45), 'MECP/3/R03 45min');
    });
    test('re-encodes a decoded message to the same message', () {
      final decoded = mecp.Message.tryParse('MECP/0/M01 M07 need help 2pax 48.6520,20.1305')!;
      expect(mecp.Message.tryParse(decoded.encode(200)!), decoded);
    });
    test('is null over the buffer size', () {
      const message = mecp.Message(severity: 3, codes: ['T05']);
      expect(message.encode(10), 'MECP/3/T05');
      expect(message.encode(9), isNull);
    });
    test('defaults the buffer size to 200 bytes', () {
      mecp.Message withTail(int length) =>
          mecp.Message(severity: 3, codes: const ['T05'], freetextTail: 'x' * length);
      expect(withTail(189).encode(), hasLength(200));
      expect(withTail(190).encode(), isNull);
    });
    test('is null over 200 bytes, whatever the buffer size', () {
      final message = mecp.Message(severity: 3, codes: const ['T05'], freetextTail: 'x' * 200);
      expect(message.encode(1000), isNull);
    });
    test('is null for a tail that would decode as a convention', () {
      const message = mecp.Message(severity: 1, codes: ['S01'], freetextTail: 'bring 5pax');
      expect(message.encode(200), isNull);
    });
    test('is null for a value outside its encoding pattern', () {
      expect(const mecp.Message(severity: 3, codes: ['T05'], language: 'EN').encode(200), isNull);
      expect(
          const mecp.Message(severity: 3, codes: ['T05'], gps: (lat: 95.0, lon: 0.0)).encode(200),
          isNull);
    });
    test('is null for a duration without R03', () {
      const message = mecp.Message(severity: 2, codes: ['C01'], duration: Duration(minutes: 45));
      expect(message.encode(200), isNull);
    });
  });

  test('beacon helpers', () {
    final message = mecp.Message.tryParse('MECP/0/B01 B02 B03')!;
    expect(message.isBeacon, isTrue);
    expect(message.isBeaconAck, isTrue);
    expect(message.isBeaconCancel, isTrue);
    expect(mecp.Message.tryParse('MECP/0/M01')!.isBeacon, isFalse);
    expect(mecp.mecpVersion, '1.6.0');
  });
}
