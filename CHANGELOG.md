## [Unreleased]

- Breaking: `Message.severity` is a `Severity` enum, `mayday` to `routine`, instead of an `int`. `Severity.digit` is the digit sent.

## 0.1.0

- `dart run tool/fuzz.dart` fuzzes decoding and encoding. The library is unchanged.

## 0.0.1

- README: install from pub.dev, and a badge with the implemented MECP version that turns red when MECP releases a newer one.

## 0.0.0

- Initial version: MECP v1.6.1 encoder and decoder.
