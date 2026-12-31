// Mutates the conformance suite's inputs at random and sends each through
// Message.tryParse and Message.encode. Dart has no coverage-guided fuzzer, so
// the mutations are blind.
//
// dart run tool/fuzz.dart [seconds]
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:mecp/mecp.dart';

const defaultSeconds = 60;

// Longer than any conforming message, so oversize input is exercised too.
const maxLength = 1024;

// What the decoder splits and validates on, line endings and characters MECP
// forbids on the wire, a lone surrogate and a character outside the BMP.
const alphabet = [
  ' ',
  '\t',
  '\r',
  '\n',
  '\u000B',
  '\u00A0',
  '\u2028',
  '\u3000',
  '\uFEFF',
  '0',
  '1',
  '5',
  '9',
  '.',
  ',',
  ':',
  '-',
  '+',
  '/',
  '_',
  '[',
  ']',
  'M',
  'R',
  'S',
  'X',
  'Z',
  'h',
  'm',
  'd',
  'pax',
  'MECP/',
  '\uD800',
  '\u{1F198}',
];

void main(List<String> arguments) {
  final seconds = arguments.isEmpty ? defaultSeconds : int.parse(arguments.single);
  final tests = jsonDecode(File('test/data/upstream/freetext/tests.json').readAsStringSync());
  final seeds = [for (final test in tests as List) test['input'] as String];
  final random = Random();
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  var runs = 0;
  while (DateTime.now().isBefore(deadline)) {
    final input = mutate(seeds[random.nextInt(seeds.length)], seeds, random);
    final failure = check(input);
    if (failure != null) {
      stderr.writeln('Failing input: ${jsonEncode(input)}\n$failure');
      exit(1);
    }
    runs++;
  }
  print('$runs inputs in $seconds s, no failures');
}

/// Null when [input] decodes and encodes without error, and a canonical form
/// encodes to itself.
String? check(String input) {
  try {
    final encoded = Message.tryParse(input)?.tryEncode();
    if (encoded == null) return null;
    final reencoded = Message.tryParse(encoded)?.tryEncode();
    if (reencoded != encoded) {
      return 'Canonical form ${jsonEncode(encoded)} encodes to ${jsonEncode(reencoded)}';
    }
    return null;
  } catch (error, stackTrace) {
    return '$error\n$stackTrace';
  }
}

String mutate(String input, List<String> seeds, Random random) {
  var result = input;
  for (var count = 1 + random.nextInt(8); count > 0; count--) {
    final start = random.nextInt(result.length + 1);
    final end = start + random.nextInt(result.length - start + 1);
    final insert = switch (random.nextInt(4)) {
      0 => alphabet[random.nextInt(alphabet.length)] * (1 << random.nextInt(6)),
      1 => String.fromCharCode(random.nextInt(0x10000)),
      2 => result.substring(start, end),
      _ => seeds[random.nextInt(seeds.length)],
    };
    result = random.nextBool()
        ? result.replaceRange(start, end, insert)
        : result.replaceRange(start, start, insert);
  }
  return result.length > maxLength ? result.substring(0, maxLength) : result;
}
