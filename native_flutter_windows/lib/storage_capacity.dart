// Pure receipt preflight. No filesystem I/O, permissions, paths or bridge calls.
// Integrators obtain snapshots from actual native APIs; no silent fallback.
// A preflight is advisory, not reservation: verify I/O and clean up on failure.
const int gib = 1024 * 1024 * 1024;
const int mib = 1024 * 1024;
const int autoPerFileLimit = 2*gib;
const int autoSessionLimit = 4*gib;
const int currentManualLimit = 2*gib;
const int futureManualCeiling = 10*gib;
const int fat32MaxFileBytes = 4*gib-1;

enum ReceiptMode { manual, automatic }
enum CapacityOutcome { ready, needsDestinationConfirmation, blocked }
enum CapacityReason {
  invalidSize, fileQuota, sessionQuota, missingPermission, unsupportedDestination,
  temporaryFileLimit, destinationFileLimit, temporarySpaceUnknown,
  insufficientTemporarySpace, insufficientDestinationSpace, insufficientSharedSpace,
  destinationCapacityUnknown,
}

/// All byte quantities must come from 64-bit OS values, not strings or double.
/// volumeId must identify the *actual* opened volume; null means unknown.
/// maxFileBytes null means the provider/filesystem maximum was not established.
/// A supported destination is a curated local provider/volume policy, not a URI guess.
/// On Android SAF the provider may withhold capacity, volume identity or max file size.
class VolumeCapacity {
  final String? volumeId;
  final int? freeBytes;
  final int? maxFileBytes;
  final bool writable, supportedLocal;
  const VolumeCapacity({this.volumeId,this.freeBytes,this.maxFileBytes,
      required this.writable,required this.supportedLocal});
  factory VolumeCapacity.windows({required String volumeId,required int freeBytes,
      required String fileSystem,required bool writable,required bool supportedLocal}){
    final fs=fileSystem.trim().toUpperCase();
    // Unknown filesystems must not be silently treated as large-file-capable.
    final int? max=fs=='FAT32'?fat32MaxFileBytes:
      (fs=='NTFS'||fs=='EXFAT'||fs=='REFS')?0x7fffffffffffffff:null;
    return VolumeCapacity(volumeId:volumeId,freeBytes:freeBytes,maxFileBytes:max,
      writable:writable,supportedLocal:supportedLocal);
  }
}
class ReceiptCapacityPlan {
  final CapacityOutcome outcome;
  final CapacityReason? reason;
  final int temporaryRequiredBytes, destinationRequiredBytes;
  final bool possiblySharedVolume, destinationCapacityUnverified;
  const ReceiptCapacityPlan(this.outcome,this.reason,this.temporaryRequiredBytes,
    this.destinationRequiredBytes,this.possiblySharedVolume,this.destinationCapacityUnverified);
}

/// Future manual cap is opt-in only in a dedicated integration after physical tests.
/// Unknown destination consent must be per exact file and destination revision; never a
/// global flag, never automatic acceptance. Temporary capacity/file-size must be known.
/// The caller must re-probe immediately before allocating a fresh temp file.
/// A copy requires both temp and destination bytes until commit; identity unknown is
/// conservatively assumed possibly shared. Use a safety margin of 64 MiB or 1%.
ReceiptCapacityPlan planReceipt({
 required int fileBytes,required ReceiptMode mode,
 required VolumeCapacity temporary,required VolumeCapacity destination,
 int autoSessionBytes=0,int verifiedManualLimit=currentManualLimit,
 bool confirmedUnknownDestination=false,
}) {
  ReceiptCapacityPlan deny(CapacityReason reason,[int t=0,int d=0,bool share=false]) =>
    ReceiptCapacityPlan(CapacityOutcome.blocked,reason,t,d,share,false);
  if(fileBytes<0||autoSessionBytes<0||verifiedManualLimit<currentManualLimit||
    verifiedManualLimit>futureManualCeiling) return deny(CapacityReason.invalidSize);
  final limit=mode==ReceiptMode.automatic?autoPerFileLimit:verifiedManualLimit;
  if(fileBytes>limit)return deny(CapacityReason.fileQuota);
  // Subtraction avoids overflow even when untrusted metadata is at int max.
  if(mode==ReceiptMode.automatic&&(autoSessionBytes>autoSessionLimit||
    fileBytes>autoSessionLimit-autoSessionBytes))return deny(CapacityReason.sessionQuota);
  if(!temporary.writable||!destination.writable)return deny(CapacityReason.missingPermission);
  if(!temporary.supportedLocal||!destination.supportedLocal)return deny(CapacityReason.unsupportedDestination);
  bool invalid(int? x)=>x!=null&&x<0;
  if(invalid(temporary.freeBytes)||invalid(temporary.maxFileBytes)||
      invalid(destination.freeBytes)||invalid(destination.maxFileBytes))return deny(CapacityReason.invalidSize);
  if(temporary.maxFileBytes==null||fileBytes>temporary.maxFileBytes!)return deny(CapacityReason.temporaryFileLimit);
  if(destination.maxFileBytes!=null&&fileBytes>destination.maxFileBytes!)return deny(CapacityReason.destinationFileLimit);
  final shared=temporary.volumeId==null||destination.volumeId==null||
     temporary.volumeId!.isEmpty||destination.volumeId!.isEmpty||
     temporary.volumeId==destination.volumeId;
  // FileBytes is bounded by futureManualCeiling before arithmetic.
  final margin=fileBytes~/100>64*mib?fileBytes~/100:64*mib;
  final each=fileBytes+margin;
  final together=2*fileBytes+margin;
  final need=shared?together:each;
  if(temporary.freeBytes==null)return deny(CapacityReason.temporarySpaceUnknown,need,need,shared);
  if(temporary.freeBytes!<need)return deny(shared?CapacityReason.insufficientSharedSpace:CapacityReason.insufficientTemporarySpace,need,need,shared);
  if(destination.freeBytes!=null&&destination.freeBytes!<need)return deny(shared?CapacityReason.insufficientSharedSpace:CapacityReason.insufficientDestinationSpace,need,need,shared);
  final unknown=destination.freeBytes==null||destination.maxFileBytes==null;
  if(unknown){
    if(mode==ReceiptMode.automatic)return deny(CapacityReason.destinationCapacityUnknown,need,need,shared);
    if(!confirmedUnknownDestination)return ReceiptCapacityPlan(CapacityOutcome.needsDestinationConfirmation,
      CapacityReason.destinationCapacityUnknown,need,need,shared,true);
  }
  return ReceiptCapacityPlan(CapacityOutcome.ready,null,need,need,shared,unknown);
}
