/// Single owner of explicit pairing setup versus remembered callbacks.
class PairingArbitration {
  int _rememberedGeneration=0,_nextTicket=0;
  int? _explicitTicket;
  bool get explicitBusy=>_explicitTicket!=null;
  int get rememberedGeneration=>_rememberedGeneration;
  bool rememberedAllowed(int generation)=>!explicitBusy&&generation==_rememberedGeneration;
  int? beginExplicit(){
    if(explicitBusy)return null;
    invalidateRemembered();
    return _explicitTicket=++_nextTicket;
  }
  bool explicitCurrent(int ticket)=>_explicitTicket==ticket;
  void finishExplicit(int ticket){if(explicitCurrent(ticket))_explicitTicket=null;}
  void invalidateRemembered(){_rememberedGeneration++;}
}
bool pairingSlotIdle({required bool connected,required bool pairing,required String? role,required String? token,required bool starting,required bool transferring,required bool explicitBusy})=>
  !connected&&!pairing&&role==null&&token==null&&!starting&&!transferring&&!explicitBusy;

enum QuickInviteViewState {waiting,connecting,connected,expired,canceled}
QuickInviteViewState quickInviteView({required String token,required DateTime expiry,required DateTime now,required String? activeToken,required String? consumedToken,required bool authenticated,bool claimed=false}){
  if(consumedToken==token)return authenticated?QuickInviteViewState.connected:QuickInviteViewState.connecting;
  if(!now.isBefore(expiry))return QuickInviteViewState.expired;
  return activeToken==token?(claimed?QuickInviteViewState.connecting:QuickInviteViewState.waiting):QuickInviteViewState.canceled;
}
