// Receiver-side trust is scoped to one connected epoch, signaling session
// and verified DTLS fingerprint proof. Never persisted. No network I/O.
class SessionTrustTarget {
  final int epoch;
  final String sid,peer,proof;
  const SessionTrustTarget(this.epoch,this.sid,this.peer,this.proof);
}
class SessionTrustState {
  static const int maxAutoBytes=4*1024*1024*1024;
  static const int maxAutoFiles=64;
  int _epoch=0,_reservedBytes=0,_reservedFiles=0;
  String _sid='',_peer='',_proof='',_authSid='',_authProof='';
  bool _connected=false,_hello=false,_quickMode=false,_quickConsent=false,_quickAck=false,_manualGrant=false,_invalid=false;
  bool get quickMode=>_quickMode;
  bool get invalidated=>_invalid;
  bool get validIdentity=>!_invalid&&_connected&&_hello&&_sid.isNotEmpty&&_peer.isNotEmpty&&_validProof(_proof);
  bool get quickAuthenticated=>_quickMode&&_quickAck&&validIdentity&&_sid==_authSid&&_proof==_authProof;
  bool get enabled=>validIdentity&&(_quickMode?(quickAuthenticated&&_quickConsent):_manualGrant);
  bool get canAuthorizeManual=>!_quickMode&&validIdentity;
  bool get quotaAvailable=>_reservedBytes<maxAutoBytes&&_reservedFiles<maxAutoFiles;
  bool get quickProofMismatch=>_quickMode&&_quickAck&&((_sid.isNotEmpty&&_sid!=_authSid)||(_proof.isNotEmpty&&_proof!=_authProof));
  static bool _validProof(String proof)=>RegExp(r'^[0-9a-f]{64}$').hasMatch(proof);
  void reset(int epoch){
    _epoch=epoch;_reservedBytes=0;_reservedFiles=0;
    _sid='';_peer='';_proof='';_authSid='';_authProof='';
    _connected=false;_hello=false;_quickMode=false;_quickConsent=false;_quickAck=false;_manualGrant=false;_invalid=false;
  }
  void beginQuick(int epoch,{required bool autoSave}){
    if(epoch!=_epoch||_invalid||_quickMode)return;
    _quickMode=true;_quickConsent=autoSave;_manualGrant=false;
  }
  void completeQuick(int epoch,String sid,String proof){
    if(epoch!=_epoch||!_quickMode||_invalid||!RegExp(r'^[0-9a-f]{32}$').hasMatch(sid)||!_validProof(proof))return;
    if(_quickAck){if(_authSid!=sid||_authProof!=proof)invalidate(epoch);return;}
    _authSid=sid;_authProof=proof;_quickAck=true;
  }
  void updateIdentity(int epoch,{required String sid,required String peer,required String proof,required bool connected,required bool helloValidated}){
    if(epoch!=_epoch)return;
    if((_sid.isNotEmpty&&sid.isNotEmpty&&_sid!=sid)||(_peer.isNotEmpty&&peer.isNotEmpty&&_peer!=peer)||(_proof.isNotEmpty&&proof.isNotEmpty&&_proof!=proof))invalidate(epoch);
    _sid=sid;_peer=peer;_proof=proof;_connected=connected;_hello=helloValidated;
  }
  void invalidate(int epoch){
    if(epoch!=_epoch)return;
    _invalid=true;_quickConsent=false;_manualGrant=false;
  }
  void disable(){_quickConsent=false;_manualGrant=false;}
  SessionTrustTarget? get manualTarget=>canAuthorizeManual?SessionTrustTarget(_epoch,_sid,_peer,_proof):null;
  void grantManual(SessionTrustTarget? target,{required bool fingerprintMatched}){
    if(!fingerprintMatched||target==null||!canAuthorizeManual||target.epoch!=_epoch||target.sid!=_sid||target.peer!=_peer||target.proof!=_proof)throw StateError('Confirm the matching fingerprint for this exact active session.');
    _manualGrant=true;
  }
  bool reserveAutoReceive(int size){
    if(!enabled||size<0||size>2*1024*1024*1024||!quotaAvailable||size>maxAutoBytes-_reservedBytes)return false;
    _reservedBytes+=size;_reservedFiles++;return true;
  }
}
