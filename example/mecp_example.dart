import 'package:mecp/mecp.dart';

void main() {
  final received = Message.tryParse('MECP/0/M01 M06 need help 2pax 48.6520,20.1305');
  if (received != null) {
    print('severity ${received.severity}, codes ${received.codes}');
    print('${received.pax} people at ${received.gps?.lat}, ${received.gps?.lon}');
    print('freetext: ${received.freetextTail}');
  }

  print(Message.tryParse('hello MECP/0/M01')); // null: not an MECP message

  final outgoing = Message(
    severity: Severity.safety,
    codes: ['C01', 'R03'],
    gps: Gps(lat: 48.652, lon: 20.1305),
    duration: Duration(minutes: 90),
    freetextTail: 'at hut',
  );
  // Null when the message can't be encoded or doesn't fit the buffer.
  print(outgoing.encode());
}
