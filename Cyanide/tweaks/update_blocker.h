//
//  update_blocker.h
//  Cyanide
//
//  Blocks iOS updates by giving MobileAsset invalid update addresses. The
//  update services keep running, so it doesn't matter that iOS 27 refuses to
//  turn them off (daemon_catalog_ota_disable_supported()).
//
//  Settings and paths from Stasis by forcequitOS (MIT License, Copyright (c)
//  2025 Taj • forcequitOS, https://github.com/forcequitOS/Stasis), a tvOS app
//  based on OTADisabler by ichitaso. Unlike Stasis, other settings in the
//  files are kept, replaced values are put back by Off, no placeholder
//  profiles are written, and a restart applies the change.
//

#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, CYUpdateBlock) {
    CYUpdateBlockOff = 0,
    CYUpdateBlockAddresses = 1,    // only the update addresses: iOS 27.2.1 still finds updates
    CYUpdateBlockAudience = 2,     // also the asset audience, which other Apple downloads may use
    CYUpdateBlockUnreadable = -1,  // only from cy_update_block_read_file()
};

// Both preference files: the user's and the managed one, which wins.
NSArray<NSString *> *cy_update_block_files(void);
// Pure: `plist` with the block set to `level`. Values the block replaced come
// from `originals`; anything else in the file stays as it is.
NSDictionary *cy_update_block_plist(NSDictionary *plist, NSDictionary *originals, CYUpdateBlock level);
CYUpdateBlock cy_update_block_level_of(NSDictionary *plist);

CYUpdateBlock cy_update_block_read_file(NSString *path);
// Update settings in the file that Cyanide didn't write: from a beta profile,
// or a block by another tool such as OTADisabler. Empty if there are none.
NSDictionary<NSString *, id> *cy_update_block_other_settings(NSString *path);
// Needs live kernel access. Blocking: off the main thread. Undoes both files
// if one of them can't be written. Takes effect after a restart.
BOOL cy_update_block_set(CYUpdateBlock level, NSString **error);

// New "update available" messages in Settings and badges on its icon. They are
// follow-ups by softwareupdateservicesd, which has a setting not to post them.
// One that is already shown stays: iOS 27.2.1 refuses even root any access to
// ~/Library/CoreFollowUp (stat and rename fail with EPERM).
// Same requirements as cy_update_block_set().
BOOL cy_update_notices_set_hidden(BOOL hidden, NSString **error);
BOOL cy_update_notices_hidden(void);
