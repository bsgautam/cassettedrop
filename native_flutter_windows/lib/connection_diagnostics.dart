import 'dart:collection';

/// Intentionally closed vocabulary: callers cannot append strings, hostnames,
/// identifiers, exception messages, file metadata, or opaque protocol values.
enum ConnectionStage {
  startup, vaultReady, vaultUnavailable, rememberedRecordPresent, rememberedRecordAbsent,
  adapterEligible, adapterUnavailable, discoveryStarting, discoveryHostReady,
  discoveryLooking, discoveryRetry, discoveryFailed, discoveryPaused,
  rememberedLeaseRequested, rememberedLeaseCreated, rememberedLeaseReceived,
  explicitPairRequested, explicitPairEnded, explicitDisconnected, reconnectRequested, localRouteReady, invitationReady,
  invitationAuthenticated, invitationFailed, lanAcknowledged, dtlsChannelOpen,
  peerHelloValidated, securePeerConnected, proofRejected, linkLost,
  pairingTimeout, resetRequested, rememberedCleanup,
  preAnswerRetryScheduled, normalRetryScheduled,
  peerPrepareStarted, peerPrepared, peerPrepareFailed, remoteDescriptionStarted, remoteDescriptionApplied, remoteDescriptionFailed,
  answerCreateStarted, answerCreated, answerCreateFailed, iceGatherStarted, iceGathered, iceGatherFailed, routeFilterStarted, routeFilterReady, routeFilterRejected,
  peerConnectionFailed, peerConnectionDisconnected, peerConnectionClosed, dataChannelClosed,
  hostListenerFailed, hostExpired, hostAttemptLimit, hostPreAnswerTransport, hostRejectedAnswer, hostApplyFailed, hostAckFailed, hostAnswerValidated, hostAnswerApplied, hostAckSent,
  clientTransportConnected, clientChallengeAuthenticated, clientOfferValidated, clientAnswerValidated, clientAnswerSending, clientAnswerSent, clientAckReceived,
}
enum DiagnosticConnectionState {
  idle, rememberedAvailable, manualDisconnected, discovering, listening, waitingForScan, pairing, connected, closing, background,
}
enum DiagnosticPlatform { android, windows }

String diagnosticStateLabel(DiagnosticConnectionState state)=>switch(state){
  DiagnosticConnectionState.idle=>'Not connected',
  DiagnosticConnectionState.rememberedAvailable=>'Remembered device available',
  DiagnosticConnectionState.manualDisconnected=>'Disconnected by you',
  DiagnosticConnectionState.discovering=>'Looking for remembered device',
  DiagnosticConnectionState.listening=>'Ready for remembered device',
  DiagnosticConnectionState.waitingForScan=>'Waiting for Quick Pair scan',
  DiagnosticConnectionState.pairing=>'Finishing secure pairing',
  DiagnosticConnectionState.connected=>'Securely connected',
  DiagnosticConnectionState.closing=>'Closing previous connection',
  DiagnosticConnectionState.background=>'Foreground reconnect paused',
};

class _LogEntry{
  final int elapsedMs;
  final ConnectionStage stage;
  const _LogEntry(this.elapsedMs,this.stage);
}
class ConnectionDiagnostics {
  static const int capacity=96;
  final Stopwatch _clock=Stopwatch()..start();
  final Queue<_LogEntry> _entries=Queue();
  int get length=>_entries.length;
  void record(ConnectionStage stage){
    if(_entries.length==capacity)_entries.removeFirst();
    _entries.addLast(_LogEntry(_clock.elapsedMilliseconds,stage));
  }
  /// Only this safe snapshot is exposed. No structured data from the peer or
  /// operating-system errors enters the log. The user alone copies it.
  String snapshot({required DiagnosticConnectionState current,required DiagnosticPlatform platform,required String version}){
    final safeVersion=RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}(?:\+\d{1,5})?$').hasMatch(version)?version:'unknown';
    return <String>[
      'CassetteDrop connection diagnostics',
      'Version: $safeVersion (${platform.name})',
      'Current: ${diagnosticStateLabel(current)}',
      'Local in-memory events; milliseconds since app start:',
      for(final entry in _entries)'+${entry.elapsedMs} ms ${entry.stage.name}',
    ].join('\n');
  }
}
