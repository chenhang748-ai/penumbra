// BorrowedRoot.h — borrowed-root helpers on top of Cyanide's Duo RemoteCall.
// Requires patch 0001-duo-target-process-name.patch (target-name support).
// Drop into Cyanide/borrowroot/ and add the .m to the Cyanide target.
#import <Foundation/Foundation.h>
#import "../terminus/sources/krw/duo_milestone.h"

NS_ASSUME_NONNULL_BEGIN

/// Starts a Duo general session against targetPID (expected p_comm = targetName),
/// calls getuid() there, stops the session. uidOut receives the low 32 bits.
/// Pass targetPID <= 1 to resolve the target by name only (by-name allproc walk).
FOUNDATION_EXPORT BOOL BRRemoteGetUID(pid_t targetPID, const char *targetName,
                                      uint32_t * _Nullable uidOut,
                                      NSError ** _Nullable error);

/// Starts a Duo general session against targetPID (expected p_comm = targetName),
/// allocates buffers in the target with malloc(), writes path/argv/envp, calls
/// posix_spawn(3), reads back the child pid, frees the buffers and stops the
/// session. argv must be NULL-terminated. Child keeps running after the call.
FOUNDATION_EXPORT BOOL BRRemoteSpawn(pid_t targetPID, const char *targetName,
                                     const char *path,
                                     const char *const argv[],
                                     pid_t * _Nullable childPID,
                                     NSError ** _Nullable error);

NS_ASSUME_NONNULL_END
