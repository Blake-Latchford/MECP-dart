// From mecp-org/MECP freetext/patterns.json at v1.6.0, the boundary class B from
// MECP v1.6.0 §6.1 rule 4, and the whitespace set from MECP v1.6.0 §6.6.

const String mecpVersion = '1.6.0';
const String durationScope = 'R03';
const String appDesignatorScopeCategory = 'U';

const String whitespacePattern = "[\t \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]";
const String messagePattern =
    "^MECP/([0-3])/([A-Z][0-9]{2}(?:[\t \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]+[A-Z][0-9]{2})*)(?:[\t \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]+([^\t \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000\\n\\f\\r\u0085\u2028\u2029](?:[^\\n\\f\\r\u0085\u2028\u2029]*[^\t \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000\\n\\f\\r\u0085\u2028\u2029])?))?\$";
const String boundaryPattern =
    "[\\t\\n\\f\\r ,.;:!?'\"()\\[\\]{}\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000\u060c\u061b\u061f\u06d4\u00ab\u00bb\u2013\u2014\u2018-\u201d\u2026\u3001\u3002\u300c-\u300f\u3010\u3011\uff01\uff08\uff09\uff0c\uff0e\uff1a\uff1b\uff1f]";

const String appDesignatorDecodePattern = "^([a-z][a-z0-9-]{0,31})";
const String paxDecodePattern = "0*([1-9][0-9]*) ?[Pp][Aa][Xx]";
const String gpsDecodePattern = "([+-]?[0-9]+\\.[0-9]+), ?([+-]?[0-9]+\\.[0-9]+)";
const String timestampDecodePattern = "@([01]?[0-9]|2[0-3]):?([0-5][0-9])";
const String languageDecodePattern = "@([A-Za-z]{2,3}(?:[-_][A-Za-z0-9]{2,8})*)";
const String callsignDecodePattern = "~([A-Za-z0-9]+(?:/[A-Za-z0-9]+)*)";
const String referenceDecodePattern = "#([A-Za-z0-9_-]+)";

/// In MECP v1.6.0 §6.1 Duration order: hours and minutes, hours, minutes, days, bare number.
const List<String> durationDecodePatterns = [
  "(?:[Ee][Tt][Aa] ?)?([0-9]+) ?[Hh] ?([0-9]+) ?[Mm][Ii][Nn]",
  "(?:[Ee][Tt][Aa] ?)?([0-9]+) ?[Hh]",
  "(?:[Ee][Tt][Aa] ?)?([0-9]+) ?[Mm][Ii][Nn]",
  "(?:[Ee][Tt][Aa] ?)?([0-9]+) ?[Dd]",
  "^(?:[Ee][Tt][Aa] ?)?([0-9]+)([.,][0-9]+)?",
];

const String appDesignatorEncodePattern = "([a-z][a-z0-9-]{0,31})";
const String paxEncodePattern = "([1-9][0-9]*)pax";
const String gpsEncodePattern =
    "(-?(?:0|[1-9][0-9]{0,2})\\.[0-9]{1,6}),(-?(?:0|[1-9][0-9]{0,2})\\.[0-9]{1,6})";
const String timestampEncodePattern = "@((?:[01][0-9]|2[0-3])[0-5][0-9])";
const String languageEncodePattern = "@([a-z]{2,3}(?:-[a-z0-9]{2,8})*)";
const String callsignEncodePattern = "~([A-Z0-9]+(?:/[A-Z0-9]+)*)";
const String referenceEncodePattern = "#([a-z0-9]+(?:-[a-z0-9]+)*)";

/// In MECP v1.6.0 §6.1 Duration order: minutes, hours with optional minutes, days.
const List<String> durationEncodePatterns = [
  "([1-9][0-9]*)min",
  "([1-9][0-9]*)h(?:([0-5]?[0-9])min)?",
  "([1-9][0-9]*)d",
];
