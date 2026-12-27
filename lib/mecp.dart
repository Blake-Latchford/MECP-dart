/// MECP (Mesh Emergency Communication Protocol) encoder and decoder.
///
/// Follows MECP v1.6.0 §6.1. The regexes come from the upstream pack in `src/patterns.dart`.
library mecp;

import 'dart:convert' show utf8;
import 'dart:math' show max, min;

import 'src/patterns.dart' as patterns;

export 'src/patterns.dart' show mecpVersion;

const String _prefix = 'MECP/';

typedef Gps = ({double lat, double lon});
typedef HourMinute = ({int hour, int minute});

/// An MECP message: severity, codes and the freetext conventions of MECP v1.6.0 §6.1.
class Message {
  final int severity;
  final List<String> codes;

  final String? appDesignator;
  final Gps? gps;
  final HourMinute? timestamp;
  final String? language;
  final String? callsign;
  final String? reference;
  final int? pax;
  final Duration? duration;

  /// The freetext no convention claimed, with runs of spaces collapsed and the
  /// ends trimmed. Boundary characters next to a claimed token stay
  /// (MECP v1.6.0 §6.1 rule 7).
  final String? freetextTail;

  /// The most UTF-8 bytes a conforming message may have (MECP v1.6.0 §6.1 Wire).
  static const int _maxBytes = 200;

  const Message({
    required this.severity,
    required this.codes,
    this.appDesignator,
    this.gps,
    this.timestamp,
    this.language,
    this.callsign,
    this.reference,
    this.pax,
    this.duration,
    this.freetextTail,
  });

  /// Null when [message] isn't an MECP message.
  static Message? tryParse(String message) {
    final trimmed = _stripLineEnding(message).replaceFirst(_trailingWhitespace, '');
    final messageMatch = _message.firstMatch(trimmed);
    if (messageMatch == null) return null;
    final severity = int.parse(messageMatch[1]!);
    final codes = List<String>.unmodifiable(messageMatch[2]!.split(_whitespaceRun));
    final freetext = messageMatch[3];
    if (freetext == null) return Message(severity: severity, codes: codes);
    return _decodeFreetext(severity, codes, freetext);
  }

  static Message _decodeFreetext(int severity, List<String> codes, String freetext) {
    // MECP v1.6.0 §6.1 rule 5: conventions decode in this order, and each claims its token
    // before the next one searches.
    final decoder = _FreetextDecoder(freetext);
    final appDesignator = codes.any(_isPrivateUse)
        ? decoder.decode(_appDesignator, null, (match) => match[1]!)
        : null;
    final gps = decoder.decode(
        _gps, _isGpsValid, (match) => (lat: double.parse(match[1]!), lon: double.parse(match[2]!)));
    final timestamp = decoder.decode(
        _timestamp, null, (match) => (hour: int.parse(match[1]!), minute: int.parse(match[2]!)));
    final language =
        decoder.decode(_language, null, (match) => _asciiLower(match[1]!).replaceAll('_', '-'));
    final callsign = decoder.decode(
        _callsign, (match) => match[1]!.length <= 12, (match) => _asciiUpper(match[1]!));
    final reference = decoder.decode(
        _reference,
        (match) => _referenceEncode.hasMatch('#${_normaliseReference(match[1]!)}'),
        (match) => _normaliseReference(match[1]!));
    final pax = decoder.decode(
        _pax, (match) => _isPaxValid(decoder.unclaimed, match), (match) => _clampInt(match[1]!));
    final duration = codes.contains(patterns.durationScope) ? _decodeDuration(decoder) : null;

    return Message(
      severity: severity,
      codes: codes,
      appDesignator: appDesignator,
      gps: gps,
      timestamp: timestamp,
      language: language,
      callsign: callsign,
      reference: reference,
      pax: pax,
      duration: duration,
      freetextTail: decoder.tail,
    );
  }

  bool get isDrill => codes.contains('D01') || codes.contains('D02');
  bool get isBeacon => codes.contains('B01');
  bool get isBeaconAck => codes.contains('B02');
  bool get isBeaconCancel => codes.contains('B03');

  /// The message in MECP v1.6.0 §6.6 canonical form: the codes in ascending
  /// order, the conventions in §6.1 rule 5 order with each GPS coordinate
  /// rounded to 6 fractional digits, then [freetextTail].
  ///
  /// Null when it would take more than [bufferSize] UTF-8 bytes (never more
  /// than 200, the default), when it would contain a U+FEFF (§6.1 Encoders), or
  /// when a field can't be encoded: a value outside its encoding pattern, or
  /// one that wouldn't decode back to this message.
  String? encode([int bufferSize = _maxBytes]) {
    if (duration != null && duration!.inMicroseconds % Duration.microsecondsPerMinute != 0)
      return null;
    final sortedCodes = [...codes]..sort();
    ({String lat, String lon})? gpsText;
    if (gps case final value?) {
      final lat = _canonicalCoordinate(value.lat), lon = _canonicalCoordinate(value.lon);
      if (lat == null || lon == null) return null;
      gpsText = (lat: lat, lon: lon);
    }
    final conventions = <({String token, RegExp pattern})>[
      if (appDesignator case final value?) (token: value, pattern: _appDesignatorEncode),
      if (gpsText case final value?) (token: '${value.lat},${value.lon}', pattern: _gpsEncode),
      if (timestamp case final value?)
        (token: '@${_twoDigits(value.hour)}${_twoDigits(value.minute)}', pattern: _timestampEncode),
      if (language case final value?) (token: '@$value', pattern: _languageEncode),
      if (callsign case final value?) (token: '~$value', pattern: _callsignEncode),
      if (reference case final value?) (token: '#$value', pattern: _referenceEncode),
      if (pax case final value?) (token: '${value}pax', pattern: _paxEncode),
      if (duration case final value?)
        (token: _durationToken(value.inMinutes), pattern: _durationEncode),
    ];
    if (conventions.any((convention) => !convention.pattern.hasMatch(convention.token))) {
      return null;
    }
    final freetext = [
      for (final convention in conventions) convention.token,
      if (freetextTail case final tail?) tail,
    ].join(' ');
    final message =
        '$_prefix$severity/${sortedCodes.join(' ')}${freetext.isEmpty ? '' : ' $freetext'}';
    if (message.runes.any(_isForbidden)) return null;
    if (utf8.encode(message).length > min(bufferSize, _maxBytes)) return null;
    final canonical = Message(
      severity: severity,
      codes: sortedCodes,
      appDesignator: appDesignator,
      gps:
          gpsText == null ? null : (lat: double.parse(gpsText.lat), lon: double.parse(gpsText.lon)),
      timestamp: timestamp,
      language: language,
      callsign: callsign,
      reference: reference,
      pax: pax,
      duration: duration,
      freetextTail: freetextTail,
    );
    return tryParse(message) == canonical ? message : null;
  }

  @override
  bool operator ==(Object other) =>
      other is Message &&
      other.severity == severity &&
      other.codes.length == codes.length &&
      Iterable.generate(codes.length).every((index) => other.codes[index] == codes[index]) &&
      other.appDesignator == appDesignator &&
      other.gps == gps &&
      other.timestamp == timestamp &&
      other.language == language &&
      other.callsign == callsign &&
      other.reference == reference &&
      other.pax == pax &&
      other.duration == duration &&
      other.freetextTail == freetextTail;

  @override
  int get hashCode => Object.hash(severity, Object.hashAll(codes), appDesignator, gps, timestamp,
      language, callsign, reference, pax, duration, freetextTail);
}

const int _intMax = 2147483647;
const int _minutesPerDay = 1440;

/// Never on the wire: line breaks (MECP v1.6.0 §6.1 Wire), BOM and Unicode whitespace
/// (MECP v1.6.0 §6.1 rule 8).
bool _isForbidden(int codePoint) =>
    codePoint == 0x0A ||
    codePoint == 0x0C ||
    codePoint == 0x0D ||
    codePoint == 0x85 ||
    codePoint == 0x2028 ||
    codePoint == 0x2029 ||
    codePoint == 0xFEFF ||
    codePoint == 0xA0 ||
    codePoint == 0x1680 ||
    (codePoint >= 0x2000 && codePoint <= 0x200A) ||
    codePoint == 0x202F ||
    codePoint == 0x205F ||
    codePoint == 0x3000;

/// MECP v1.6.0 §6.1 rule 4: `(?:^|B)(?:pattern)(B|$)`. The right boundary is the last
/// group so the token's end is known (MECP v1.6.0 §6.1 rules 6 and 7).
RegExp _wrap(String pattern) =>
    RegExp('(?:^|${patterns.boundaryPattern})(?:$pattern)(${patterns.boundaryPattern}|\$)');

RegExp _anchor(String pattern) => RegExp('^(?:$pattern)\$');

final _message = RegExp(patterns.messagePattern);
final _whitespaceRun = RegExp('${patterns.whitespacePattern}+');
final _trailingWhitespace = RegExp('${patterns.whitespacePattern}+\$');
final _boundary = _anchor(patterns.boundaryPattern);
final _appDesignator = _wrap(patterns.appDesignatorDecodePattern);
final _gps = _wrap(patterns.gpsDecodePattern);
final _timestamp = _wrap(patterns.timestampDecodePattern);
final _language = _wrap(patterns.languageDecodePattern);
final _callsign = _wrap(patterns.callsignDecodePattern);
final _reference = _wrap(patterns.referenceDecodePattern);
final _pax = _wrap(patterns.paxDecodePattern);
final _durations = [for (final pattern in patterns.durationDecodePatterns) _wrap(pattern)];

final _appDesignatorEncode = _anchor(patterns.appDesignatorEncodePattern);
final _gpsEncode = _anchor(patterns.gpsEncodePattern);
final _timestampEncode = _anchor(patterns.timestampEncodePattern);
final _languageEncode = _anchor(patterns.languageEncodePattern);
final _callsignEncode = _anchor(patterns.callsignEncodePattern);
final _referenceEncode = _anchor(patterns.referenceEncodePattern);
final _paxEncode = _anchor(patterns.paxEncodePattern);
final _durationEncode = _anchor(patterns.durationEncodePatterns.join('|'));

/// The match minus the one-code-point boundary on each side (MECP v1.6.0 §6.1 rule 7).
int _tokenStart(RegExpMatch match) =>
    match[0]!.isNotEmpty && _boundary.hasMatch(match[0]![0]) ? match.start + 1 : match.start;
int _tokenEnd(RegExpMatch match) => match.end - match[match.groupCount]!.length;

// Dart has no capture-group offsets. In the pax and duration patterns only
// letters (ETA) or zeros come before group 1, and group 1 can't start with a
// zero where zeros come before it, so its first occurrence in the token is it.
int _group1Start(String text, RegExpMatch match) => text.indexOf(match[1]!, _tokenStart(match));

/// The freetext and the characters claimed so far (MECP v1.6.0 §6.1 rule 5).
class _FreetextDecoder {
  final String text;
  final List<bool> _claimed;

  _FreetextDecoder(this.text) : _claimed = List.filled(text.length, false);

  T? decode<T>(RegExp pattern, bool Function(RegExpMatch)? isValid, T Function(RegExpMatch) value) {
    final match = firstValid(pattern, isValid);
    if (match == null) return null;
    claim(match);
    return value(match);
  }

  /// MECP v1.6.0 §6.1 rules 5 and 6: the first match by position whose token is unclaimed and
  /// passes [isValid]. A failed match resumes the search at its token's end.
  RegExpMatch? firstValid(RegExp pattern, bool Function(RegExpMatch)? isValid) {
    var position = 0;
    while (position <= text.length) {
      // Searching from position keeps ^ anchored at the start of the freetext.
      final match = pattern.allMatches(text, position).firstOrNull;
      if (match == null) return null;
      if (!_overlapsClaim(match) && (isValid == null || isValid(match))) return match;
      position = max(_tokenEnd(match), match.start + 1);
    }
    return null;
  }

  void claim(RegExpMatch match) => _claimed.fillRange(_tokenStart(match), _tokenEnd(match), true);

  bool _overlapsClaim(RegExpMatch match) =>
      _claimed.sublist(_tokenStart(match), _tokenEnd(match)).contains(true);

  /// [text] with each claimed character read as a space, for the checks that look
  /// around a match (MECP v1.6.0 §6.1 rule 6).
  String get unclaimed => String.fromCharCodes([
        for (var index = 0; index < text.length; index++)
          _claimed[index] ? 0x20 : text.codeUnitAt(index),
      ]);

  /// MECP v1.6.0 §6.6 rule 3.
  String? get tail {
    final remaining = String.fromCharCodes([
      for (var index = 0; index < text.length; index++)
        if (!_claimed[index]) text.codeUnitAt(index),
    ]);
    final collapsed = remaining.split(_whitespaceRun).where((word) => word.isNotEmpty).join(' ');
    return collapsed.isEmpty ? null : collapsed;
  }
}

bool _isPrivateUse(String code) => code.startsWith(patterns.appDesignatorScopeCategory);

/// Parse an ASCII digit run, clamping huge values to the int32 maximum.
int _clampInt(String digits) {
  var value = 0;
  for (final codeUnit in digits.codeUnits) {
    value = value * 10 + (codeUnit - 0x30);
    if (value > _intMax) return _intMax;
  }
  return value;
}

int _clamp(int value) => value > _intMax ? _intMax : value;

String _twoDigits(int value) => value.toString().padLeft(2, '0');

// Duration kinds, in the order of patterns.durationDecodePatterns.
const _hoursMinutes = 0, _hours = 1, _days = 3, _bareNumber = 4;

int _minutes(int kind, RegExpMatch match) {
  final leading = _clampInt(match[1]!);
  switch (kind) {
    case _hoursMinutes:
      return _clamp(leading * 60 + _clampInt(match[2]!));
    case _hours:
      return _clamp(leading * 60);
    case _days:
      return _clamp(leading * _minutesPerDay);
    default:
      return leading; // minutes, bare number
  }
}

String _durationToken(int minutes) {
  if (minutes > 0 && minutes % _minutesPerDay == 0) return '${minutes ~/ _minutesPerDay}d';
  if (minutes < 60) return '${minutes}min';
  final remainder = minutes % 60;
  return remainder == 0 ? '${minutes ~/ 60}h' : '${minutes ~/ 60}h${remainder}min';
}

const int _gpsFractionDigits = 6;
const double _gpsMaxMagnitude = 180;
final _trailingZeros = RegExp(r'0+$');

/// MECP v1.6.0 §6.6: rounded half away from zero to 6 fractional digits, without
/// `+`, trailing fractional zeros (one kept) or `-` on zero. Null when [value] is
/// outside ±180 or not a number.
String? _canonicalCoordinate(double value) {
  final magnitude = value.abs();
  if (!(magnitude <= _gpsMaxMagnitude)) return null;
  final fixed = _roundHalfAwayFromZero(magnitude)
      .toStringAsFixed(_gpsFractionDigits)
      .replaceFirst(_trailingZeros, '');
  final canonical = fixed.endsWith('.') ? '${fixed}0' : fixed;
  return value.isNegative && canonical != '0.0' ? '-$canonical' : canonical;
}

/// Rounds the shortest decimal that reads back as [magnitude], as a decoder would
/// have received it. [double.toStringAsFixed] alone rounds the binary value, so
/// 48.8566125 would give 48.856612.
double _roundHalfAwayFromZero(double magnitude) {
  // Dart writes values below 1e-6 with an exponent.
  if (magnitude < 1e-6) return magnitude >= 5e-7 ? 1e-6 : 0;
  final text = magnitude.toString();
  final firstDroppedDigit = text.indexOf('.') + 1 + _gpsFractionDigits;
  if (firstDroppedDigit >= text.length) return magnitude;
  final truncated = double.parse(text.substring(0, firstDroppedDigit));
  return text.codeUnitAt(firstDroppedDigit) >= 0x35 ? truncated + 1e-6 : truncated;
}

bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

/// Whether group 1 is the fractional part of a decimal: `1.5`, `2,5`.
bool _isDecimalFraction(String text, int group1Start) =>
    group1Start >= 2 &&
    (text[group1Start - 1] == '.' || text[group1Start - 1] == ',') &&
    _isDigit(text.codeUnitAt(group1Start - 2));

final _minuteDigits = RegExp(r'^[0-5][0-9]$');
final _hourBeforeColon = RegExp(r'(?:^|[^0-9])(?:[01]?[0-9]|2[0-3])$');

/// Whether group 1 is the minute field of an `H:MM` clock, with or without `@`.
bool _isColonClockMinutes(String text, int group1Start, String digits) =>
    group1Start >= 1 &&
    text[group1Start - 1] == ':' &&
    _minuteDigits.hasMatch(digits) &&
    _hourBeforeColon.hasMatch(text.substring(0, group1Start - 1));

/// The guards read the number with its leading zeros, which start the pax token.
bool _isPaxValid(String text, RegExpMatch match) {
  final numberStart = _tokenStart(match);
  final number = text.substring(numberStart, _group1Start(text, match) + match[1]!.length);
  return !_isDecimalFraction(text, numberStart) && !_isColonClockMinutes(text, numberStart, number);
}

bool _isGpsValid(RegExpMatch match) {
  final lat = double.parse(match[1]!), lon = double.parse(match[2]!);
  return lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180;
}

final _decimalMarkThenDigit = RegExp('[.,][0-9]');
final _colonThenMinutes = RegExp(':[0-5][0-9]');

bool _isDurationValid(String text, int kind, RegExpMatch match) {
  if (_minutes(kind, match) <= 0) return false;
  final group1Start = _group1Start(text, match);
  if (_isColonClockMinutes(text, group1Start, match[1]!)) return false;
  if (kind != _bareNumber) return !_isDecimalFraction(text, group1Start);
  if (match[2] != null) return false;
  // `1.5h` is not 1 minute, and `14:30` is a clock, not an ETA.
  final afterGroup1 = text.substring(group1Start + match[1]!.length);
  return !afterGroup1.startsWith(_decimalMarkThenDigit) &&
      !afterGroup1.startsWith(_colonThenMinutes);
}

Duration? _decodeDuration(_FreetextDecoder decoder) {
  RegExpMatch? best;
  var bestKind = 0;
  for (var kind = 0; kind < _durations.length; kind++) {
    if (kind == _bareNumber && best != null) break; // the bare number is only a fallback
    final match = decoder.firstValid(
        _durations[kind], (match) => _isDurationValid(decoder.unclaimed, kind, match));
    // First by position; on a tie the earlier pattern (already in best) wins.
    if (match != null && (best == null || match.start < best.start)) {
      best = match;
      bestKind = kind;
    }
  }
  if (best == null) return null;
  decoder.claim(best);
  return Duration(minutes: _minutes(bestKind, best));
}

final _separatorRun = RegExp('[_-]+');

String _normaliseReference(String tag) => _asciiLower(tag).replaceAll(_separatorRun, '-');

// ASCII-only case folding (MECP v1.6.0 §6.1 rule 5): never locale-sensitive.
String _asciiLower(String text) => String.fromCharCodes(text.codeUnits
    .map((codeUnit) => codeUnit >= 0x41 && codeUnit <= 0x5A ? codeUnit + 32 : codeUnit));
String _asciiUpper(String text) => String.fromCharCodes(text.codeUnits
    .map((codeUnit) => codeUnit >= 0x61 && codeUnit <= 0x7A ? codeUnit - 32 : codeUnit));

String _stripLineEnding(String message) {
  if (message.endsWith('\r\n')) return message.substring(0, message.length - 2);
  if (message.endsWith('\n') || message.endsWith('\r')) {
    return message.substring(0, message.length - 1);
  }
  return message;
}
