import 'package:flutter_test/flutter_test.dart';
import '../lib/connection_diagnostics.dart';
void main(){
 test('closed vocabulary, bounded memory, monotonic relative times and safe copy snapshot',(){
   final log=ConnectionDiagnostics();
   log.record(ConnectionStage.vaultUnavailable);
   for(var i=0;i<200;i++)log.record(ConnectionStage.discoveryRetry);
   expect(log.length,ConnectionDiagnostics.capacity);
   final snapshot=log.snapshot(current:DiagnosticConnectionState.listening,platform:DiagnosticPlatform.windows,version:'0.1.7+8');
   expect(snapshot,contains('Version: 0.1.7+8 (windows)'));
   expect(snapshot,contains('Current: Ready for remembered device'));
   expect(snapshot, isNot(contains('vaultUnavailable')));
   final events=snapshot.split('\n').skip(4).toList();
   expect(events.length,ConnectionDiagnostics.capacity);
   final pattern=RegExp(r'^\+(\d+) ms ([a-zA-Z]+)$');var prev=0;
   for(final event in events){final match=pattern.firstMatch(event);expect(match,isNotNull);final ms=int.parse(match!.group(1)!);expect(ms,greaterThanOrEqualTo(prev));prev=ms;expect(match.group(2),'discoveryRetry');}
   final bad=log.snapshot(current:DiagnosticConnectionState.manualDisconnected,platform:DiagnosticPlatform.android,version:'peer-name 192.168.1.2 QR-token secret');
   expect(bad,contains('Version: unknown'));expect(bad,isNot(contains('peer-name')));expect(bad,isNot(contains('192.168.1.2')));expect(bad,isNot(contains('QR-token')));
 });
}
