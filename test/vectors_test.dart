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
        : mecp.Gps(lat: (gps['lat'] as num).toDouble(), lon: (gps['lon'] as num).toDouble()),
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
          final encoded = encoderInput(upstreamTest['message'], upstreamTest['expect']).tryEncode();
          expect(encoded, isTransmittable(canonical) ? canonical : isNull);
        });
        test('re-encode: ${upstreamTest['title']}', () {
          final decoded = mecp.Message.tryParse(upstreamTest['input'] as String)!;
          expect(decoded.tryEncode(), isTransmittable(canonical) ? canonical : isNull);
        });
      }
    }
  });

  group('clamps a number too large for 32 bits', () {
    const int32Max = 2147483647;
    test('in a person count', () {
      expect(mecp.Message.tryParse('MECP/1/S01 99999999999999999999pax')!.pax, int32Max);
    });
    test('in a duration', () {
      expect(mecp.Message.tryParse('MECP/2/R03 99999999999999999999min')!.duration!.inMinutes,
          int32Max);
      expect(mecp.Message.tryParse('MECP/2/R03 2147483647h')!.duration!.inMinutes, int32Max);
    });
  });

  // Each input took about 20 seconds when every rejected match rescanned the freetext.
  // A test timeout can't interrupt a synchronous parse, so the parse is timed.
  group('decodes in linear time', () {
    mecp.Message parseQuickly(String codes, String token) {
      final stopwatch = Stopwatch()..start();
      final message = mecp.Message.tryParse('$codes ${List.filled(16000, token).join(' ')}')!;
      expect(stopwatch.elapsed, lessThan(Duration(seconds: 2)));
      return message;
    }

    test('past decimal fractions before pax', () {
      expect(parseQuickly('MECP/1/S01', '1.5pax').pax, isNull);
    });
    test('past clock minutes before pax', () {
      expect(parseQuickly('MECP/1/S01', '1:30pax').pax, isNull);
    });
    test('past decimal fractions before a duration', () {
      expect(parseQuickly('MECP/2/R03', '1.5h').duration, isNull);
    });
    test('past clock minutes before a duration', () {
      expect(parseQuickly('MECP/2/R03', '1:30h').duration, isNull);
    });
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

  Matcher throwsEncodeFailure(mecp.EncodeFailure failure) => throwsA(
      isA<mecp.EncodeException>().having((exception) => exception.failure, 'failure', failure));

  group('encode', () {
    test('writes conventions in decode order, then the tail', () {
      final message = mecp.Message(
        severity: 2,
        codes: ['C01', 'R03'],
        gps: mecp.Gps(lat: 48.652, lon: 20.1305),
        timestamp: (hour: 6, minute: 30),
        pax: 2,
        duration: Duration(minutes: 90),
        freetextTail: 'at hut',
      );
      expect(message.encode(), 'MECP/2/C01 R03 48.652,20.1305 @0630 2pax 1h30min at hut');
    });
    test('puts the app designator first', () {
      final message = mecp.Message(severity: 3, codes: ['U04'], appDesignator: 'rem', pax: 3);
      expect(message.encode(), 'MECP/3/U04 rem 3pax');
    });
    test('writes durations in days, hours or minutes', () {
      String withDuration(int minutes) =>
          mecp.Message(severity: 3, codes: const ['R03'], duration: Duration(minutes: minutes))
              .encode();
      expect(withDuration(2880), 'MECP/3/R03 2d');
      expect(withDuration(120), 'MECP/3/R03 2h');
      expect(withDuration(45), 'MECP/3/R03 45min');
    });
    test('re-encodes a decoded message to the same message', () {
      final decoded = mecp.Message.tryParse('MECP/0/M01 M07 need help 2pax 48.6520,20.1305')!;
      expect(mecp.Message.tryParse(decoded.encode()), decoded);
    });
    test('rounds a decoded coordinate from its digits', () {
      final decoded = mecp.Message.tryParse('MECP/0/M04 48.856612499999999999,1.0')!;
      expect(decoded.gps!.lat, 48.8566125);
      expect(decoded.encode(), 'MECP/0/M04 48.856612,1.0');
    });
    test('writes a position in canonical form', () {
      expect('${mecp.Gps(lat: 48.6520, lon: -20.13050049)}', '48.652,-20.1305');
      expect('${mecp.Message.tryParse('MECP/0/M04 +48.856612499999999999, 1.0')!.gps}',
          '48.856612,1.0');
    });
    test('writes an out-of-range position unrounded', () {
      expect('${mecp.Gps(lat: 95.1234567, lon: 0)}', '95.1234567,0.0');
    });
    test('throws over the buffer size', () {
      final message = mecp.Message(severity: 3, codes: ['T05']);
      expect(message.encode(10), 'MECP/3/T05');
      expect(() => message.encode(9), throwsEncodeFailure(mecp.EncodeFailure.tooLong));
    });
    test('defaults the buffer size to 200 bytes', () {
      mecp.Message withTail(int length) =>
          mecp.Message(severity: 3, codes: const ['T05'], freetextTail: 'x' * length);
      expect(withTail(189).encode(), hasLength(200));
      expect(() => withTail(190).encode(), throwsEncodeFailure(mecp.EncodeFailure.tooLong));
    });
    test('rejects a buffer size outside 1 to 200 bytes', () {
      final message = mecp.Message(severity: 3, codes: const ['T05']);
      expect(() => message.encode(201), throwsRangeError);
      expect(() => message.encode(0), throwsRangeError);
    });
    test('encodes a convention in the tail as that convention', () {
      final message = mecp.Message(severity: 1, codes: ['S01'], freetextTail: 'bring  5pax');
      expect(message.encode(), 'MECP/1/S01 5pax bring');
    });
    test('throws for a field that would not decode as given', () {
      expect(() => mecp.Message(severity: 3, codes: ['T05'], callsign: 'ABCDEFGHIJKLM').encode(),
          throwsEncodeFailure(mecp.EncodeFailure.invalidField));
      expect(() => mecp.Message(severity: 3, codes: ['T05'], appDesignator: 'rem').encode(),
          throwsEncodeFailure(mecp.EncodeFailure.invalidField));
    });
    test('throws for a value outside its encoding pattern', () {
      expect(() => mecp.Message(severity: 3, codes: ['T05'], language: 'EN').encode(),
          throwsEncodeFailure(mecp.EncodeFailure.invalidField));
      expect(
          () => mecp.Message(severity: 3, codes: ['T05'], gps: mecp.Gps(lat: 95.0, lon: 0.0))
              .encode(),
          throwsEncodeFailure(mecp.EncodeFailure.invalidField));
    });
    test('throws for an invalid severity or code', () {
      expect(() => mecp.Message(severity: 4, codes: ['T05']).encode(),
          throwsEncodeFailure(mecp.EncodeFailure.invalidField));
      expect(() => mecp.Message(severity: 3, codes: ['t05']).encode(),
          throwsEncodeFailure(mecp.EncodeFailure.invalidField));
    });
    test('throws for a forbidden character', () {
      final message = mecp.Message(severity: 3, codes: ['T05'], freetextTail: 'a\nb');
      expect(() => message.encode(), throwsEncodeFailure(mecp.EncodeFailure.forbiddenCharacter));
    });
    test('throws for a duration without R03', () {
      final message = mecp.Message(severity: 2, codes: ['C01'], duration: Duration(minutes: 45));
      expect(() => message.encode(), throwsEncodeFailure(mecp.EncodeFailure.invalidField));
    });
    test('tryEncode is null where encode throws', () {
      expect(mecp.Message(severity: 3, codes: ['T05']).tryEncode(9), isNull);
      expect(mecp.Message(severity: 3, codes: ['T05']).tryEncode(), 'MECP/3/T05');
    });
  });

  test('keeps its codes when the given list changes', () {
    final codes = ['M01'];
    final message = mecp.Message(severity: 0, codes: codes);
    final hashCode = message.hashCode;
    codes.add('M02');
    expect(message.codes, ['M01']);
    expect(message.hashCode, hashCode);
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
