// BRTestHook.h — hidden on-device probe for the borrowed-root path.
// Exposed to Swift through Penumbra-Bridging-Header.h; triggered by a long
// press on the "Penumbra" title in PenumbraHomeView.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Resolves targetName through allproc (inside the Duo session) and calls
/// getuid() there. Returns a human-readable result line for the home log.
FOUNDATION_EXPORT NSString *BRProbeDaemonUID(NSString *targetName);

/// Like BRProbeDaemonUID but calls posix_spawn(path, arguments) in the target.
/// Arguments must not contain NUL; limited to 64 entries.
FOUNDATION_EXPORT NSString *BRProbeDaemonSpawn(NSString *targetName,
                                               NSString *path,
                                               NSArray<NSString *> *arguments);

NS_ASSUME_NONNULL_END
