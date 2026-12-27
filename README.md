# mecp

[![CI](https://github.com/Blake-Latchford/MECP-dart/actions/workflows/ci.yml/badge.svg)](https://github.com/Blake-Latchford/MECP-dart/actions/workflows/ci.yml)
[![MECP release](https://github.com/Blake-Latchford/MECP-dart/actions/workflows/mecp-release.yml/badge.svg)](https://github.com/Blake-Latchford/MECP-dart/actions/workflows/mecp-release.yml)

Encoder and decoder for [MECP](https://github.com/mecp-org/MECP) (Mesh Emergency Communication Protocol) v1.6.0 in pure Dart, with no dependencies.

An MECP message is one line of at most 200 UTF-8 bytes: a severity, one or more codes, and optional freetext.

```text
MECP/0/M01 M06 need help 2pax 48.6520,20.1305
```

The decoder reads the §6.1 freetext conventions: app designator, GPS position, timestamp, language, callsign, reference, person count and duration (with `R03`).

## Install

The package is not on pub.dev yet. Depend on it from git, pinned to a commit:

```yaml
dependencies:
  mecp:
    git:
      url: https://github.com/Blake-Latchford/MECP-dart
      ref: <commit>
```

## Use

```dart
import 'package:mecp/mecp.dart';

final message = Message.tryParse('MECP/0/M01 M06 need help 2pax 48.6520,20.1305');
message?.pax; // 2
message?.gps; // 48.652,20.1305
message?.freetextTail; // need help

final reply = Message(severity: 3, codes: ['R03'], duration: Duration(minutes: 45));
reply.encode(); // MECP/3/R03 45min
```

`tryParse` returns null for text that is not an MECP message. `encode` writes the §6.6 canonical form: codes in ascending order, then the conventions, with GPS rounded to 6 fractional digits. A decoded position re-encodes from the digits it was received with. `encode` throws an `EncodeException`, whose `failure` says why, when the message can't be encoded or would exceed the buffer size (`Message.maxBytes`, 200, by default). `tryEncode` returns null instead. A buffer size over 200 throws a `RangeError`. See [example/mecp_example.dart](example/mecp_example.dart).

## Conformance

`dart test` runs the MECP v1.6.0 freetext conformance suite, vendored in `test/data/upstream/freetext/`: decoding, and encoding to each case's canonical form.

## License

MIT. The vendored conformance files are from [mecp-org/MECP](https://github.com/mecp-org/MECP), under CC0 1.0.
