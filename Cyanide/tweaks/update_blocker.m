//
//  update_blocker.m
//  Cyanide
//

#import "update_blocker.h"
#import "file_protection.h"
#import "../LogTextView.h"
#import "../kexploit/terminus_sbx.h"
#import "../kexploit/vnode.h"
#import <sys/clonefile.h>
#import <sys/stat.h>

static NSString * const kUBInvalid = @"null";
static NSString * const kUBAudience = @"MobileAssetAssetAudience";
static NSString * const kUBBackupKey = @"UpdateBlockerBackup";
static NSString * const kUBFolderKey = @"UpdateBlockerPendingFolder";
static const int kUBClassD = 4;   // readable before the first unlock

static NSArray<NSString *> *ub_address_keys(void)
{
    return @[ @"MobileAssetServerURL-com.apple.MobileAsset.SoftwareUpdate",
              @"MobileAssetServerURL-com.apple.MobileAsset.MobileSoftwareUpdate.UpdateBrain",
              @"MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdate",
              @"MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdateBrain" ];
}

static NSArray<NSString *> *ub_all_keys(void)
{
    return [ub_address_keys() arrayByAddingObject:kUBAudience];
}

NSArray<NSString *> *cy_update_block_files(void)
{
    return @[ @"/private/var/mobile/Library/Preferences/com.apple.MobileAsset.plist",
              @"/private/var/Managed Preferences/mobile/com.apple.MobileAsset.plist" ];
}

NSDictionary *cy_update_block_plist(NSDictionary *plist, NSDictionary *originals, CYUpdateBlock level)
{
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:plist ?: @{}];
    for (NSString *key in ub_all_keys()) {
        // Only the block's own value is taken back: iOS or a profile may have
        // set another one since.
        if ([result[key] isEqual:kUBInvalid]) result[key] = originals[key];
    }
    if (level >= CYUpdateBlockAddresses)
        for (NSString *key in ub_address_keys()) result[key] = kUBInvalid;
    if (level >= CYUpdateBlockAudience) result[kUBAudience] = kUBInvalid;
    return result;
}

CYUpdateBlock cy_update_block_level_of(NSDictionary *plist)
{
    for (NSString *key in ub_address_keys())
        if (![plist[key] isEqual:kUBInvalid]) return CYUpdateBlockOff;
    return [plist[kUBAudience] isEqual:kUBInvalid] ? CYUpdateBlockAudience : CYUpdateBlockAddresses;
}

// The file's contents, @{} if there is no file, nil if it can't be read.
static NSDictionary *ub_read(NSString *path, BOOL *existed)
{
    if (existed) *existed = NO;
    struct stat st = {0};
    if (lstat(path.fileSystemRepresentation, &st) != 0) return errno == ENOENT ? @{} : nil;
    if (!S_ISREG(st.st_mode)) return nil;
    if (existed) *existed = YES;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}

CYUpdateBlock cy_update_block_read_file(NSString *path)
{
    NSDictionary *plist = ub_read(path, NULL);
    return plist ? cy_update_block_level_of(plist) : CYUpdateBlockUnreadable;
}

NSDictionary<NSString *, id> *cy_update_block_other_settings(NSString *path)
{
    NSMutableDictionary *others = [NSMutableDictionary dictionary];
    NSDictionary *plist = ub_read(path, NULL);
    // Without a backup of this file, Cyanide hasn't changed it.
    BOOL ours = [NSUserDefaults.standardUserDefaults dictionaryForKey:kUBBackupKey][path] != nil;
    for (NSString *key in plist) {
        if (![key hasPrefix:@"MobileAssetServerURL"] && ![key hasPrefix:kUBAudience] &&
            ![key hasPrefix:@"MobileAssetSUAllow"]) continue;
        if (ours && [plist[key] isEqual:kUBInvalid]) continue;
        others[key] = plist[key];
    }
    return others;
}

#pragma mark - Folder access

// Puts back a folder's mode, also after a crash in between.
static BOOL ub_restore_folder(void)
{
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSDictionary *saved = [d dictionaryForKey:kUBFolderKey];
    if (!saved) return YES;
    const char *folder = [saved[@"path"] fileSystemRepresentation];
    mode_t mode = (mode_t)[saved[@"mode"] unsignedIntValue];
    struct stat st = {0};
    BOOL ok = lstat(folder, &st) == 0 && S_ISDIR(st.st_mode) && st.st_ino == [saved[@"inode"] unsignedLongLongValue];
    if (ok && st.st_mode != mode) {
        (void)vnode_apfs_chmod(folder, mode);
        ok = lstat(folder, &st) == 0 && st.st_mode == mode;
    }
    if (!ok) {
        log_user("[UPDATES] could not put back the permissions of %s; retried next time\n", folder);
        return NO;
    }
    [d removeObjectForKey:kUBFolderKey];
    [d synchronize];
    return YES;
}

static BOOL ub_open_folder(NSString *folder)
{
    const char *path = folder.fileSystemRepresentation;
    if (access(path, R_OK | W_OK | X_OK) == 0) return YES;
    struct stat st = {0};
    if (lstat(path, &st) != 0 || !S_ISDIR(st.st_mode)) return NO;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:@{ @"path": folder, @"mode": @((unsigned)st.st_mode), @"inode": @(st.st_ino) } forKey:kUBFolderKey];
    [d synchronize];
    (void)vnode_apfs_chmod(path, (st.st_mode | 0777) & ~S_ISVTX);
    return access(path, R_OK | W_OK | X_OK) == 0;
}

#pragma mark - Writing

// An empty file at `temp` that iOS can read before the first unlock. The kernel
// may give a new file of an app a stricter class; a clone keeps its source's.
static int ub_create_temp(NSString *temp, NSString *target, BOOL existed)
{
    const char *path = temp.fileSystemRepresentation;
    unlink(path);
    NSString *folder = target.stringByDeletingLastPathComponent;
    int wanted = existed ? cy_protection_class_of(target.fileSystemRepresentation) : kUBClassD;
    NSMutableArray<NSString *> *sources = [NSMutableArray array];
    if (existed) {
        [sources addObject:target];
    } else {
        int fd = open_dprotected_np(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, wanted, 0, 0644);
        if (fd >= 0 && fcntl(fd, F_GETPROTECTIONCLASS) == wanted) return fd;
        if (fd >= 0) { close(fd); unlink(path); }
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil])
            if ([name.pathExtension isEqualToString:@"plist"]) [sources addObject:[folder stringByAppendingPathComponent:name]];
    }
    for (NSString *source in sources) {
        if (cy_protection_class_of(source.fileSystemRepresentation) != wanted) continue;
        if (clonefile(source.fileSystemRepresentation, path, CLONE_NOFOLLOW) != 0) continue;
        (void)chmod(path, 0600);
        int fd = open(path, O_RDWR | O_CLOEXEC | O_NOFOLLOW);
        if (fd >= 0 && ftruncate(fd, 0) == 0) return fd;
        if (fd >= 0) close(fd);
        unlink(path);
    }
    if (existed) return -1;   // never swap in a copy iOS could read less often
    int fd = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
    if (fd >= 0) log_user("[UPDATES] note: %s is only readable after the first unlock (class %d)\n",
                          target.fileSystemRepresentation, fcntl(fd, F_GETPROTECTIONCLASS));
    return fd;
}

static BOOL ub_write(NSString *path, NSDictionary *plist, BOOL existed)
{
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0
                                                            options:0 error:nil];
    if (!data.length) return NO;
    struct stat old = {0};
    if (existed && lstat(path.fileSystemRepresentation, &old) != 0) return NO;
    NSString *temp = [path stringByAppendingString:@".cyanide.tmp"];
    int fd = ub_create_temp(temp, path, existed);
    if (fd < 0) {
        log_user("[UPDATES] could not create a file next to %s (errno %d)\n", path.fileSystemRepresentation, errno);
        return NO;
    }
    const char *tmp = temp.fileSystemRepresentation;
    BOOL ok = write(fd, data.bytes, data.length) == (ssize_t)data.length &&
              fchmod(fd, existed ? (old.st_mode & 07777) : 0644) == 0 && fsync(fd) == 0;
    close(fd);
    struct stat now = {0};
    if (ok && existed && lstat(tmp, &now) == 0 && (now.st_uid != old.st_uid || now.st_gid != old.st_gid)) {
        (void)vnode_apfs_chown(tmp, old.st_uid, old.st_gid);
        ok = lstat(tmp, &now) == 0 && now.st_uid == old.st_uid && now.st_gid == old.st_gid;
    }
    ok = ok && rename(tmp, path.fileSystemRepresentation) == 0;
    if (!ok) {
        log_user("[UPDATES] writing %s failed (errno %d)\n", path.fileSystemRepresentation, errno);
        unlink(tmp);
        return NO;
    }
    return [ub_read(path, NULL) isEqualToDictionary:plist];
}

typedef NSDictionary *(^UBChange)(NSDictionary *plist, NSDictionary *originals);

// Changes one file with `change`. Unless `undo`, the values it has for `keys` are
// saved before the first change; those equal to `ours` are Cyanide's own.
static BOOL ub_change_file(NSString *path, BOOL undo, NSArray<NSString *> *keys, id ours, UBChange change)
{
    NSString *folder = path.stringByDeletingLastPathComponent;
    if (!ub_open_folder(folder)) {
        log_user("[UPDATES] no write access to %s (errno %d)\n", folder.fileSystemRepresentation, errno);
        (void)ub_restore_folder();
        return NO;
    }
    BOOL existed = NO, ok = NO;
    NSDictionary *plist = ub_read(path, &existed);
    if (!plist) {
        log_user("[UPDATES] %s can't be read; left alone\n", path.fileSystemRepresentation);
    } else {
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        NSMutableDictionary *backups = [[d dictionaryForKey:kUBBackupKey] ?: @{} mutableCopy];
        if (!undo && !backups[path]) {
            // Saved before the first change, and kept until Off.
            NSMutableDictionary *values = [NSMutableDictionary dictionary];
            for (NSString *key in keys)
                if (plist[key] && ![plist[key] isEqual:ours]) values[key] = plist[key];
            backups[path] = @{ @"existed": @(existed), @"values": values };
            [d setObject:backups forKey:kUBBackupKey];
            [d synchronize];
        }
        NSDictionary *backup = backups[path];
        NSDictionary *result = change(plist, backup[@"values"]);
        if ([result isEqualToDictionary:plist]) ok = YES;
        else if (!result.count && backup && ![backup[@"existed"] boolValue])
            ok = unlink(path.fileSystemRepresentation) == 0;
        else ok = ub_write(path, result, existed);
        if (ok && undo && backup) {
            [backups removeObjectForKey:path];
            [d setObject:backups forKey:kUBBackupKey];
            [d synchronize];
        }
        log_user("[UPDATES] %s: %s, %s\n", path.fileSystemRepresentation, undo ? "undo" : "set", ok ? "ok" : "failed");
    }
    return ub_restore_folder() && ok;
}

static BOOL ub_set_file(NSString *path, CYUpdateBlock level)
{
    return ub_change_file(path, level == CYUpdateBlockOff, ub_all_keys(), kUBInvalid,
                          ^NSDictionary *(NSDictionary *plist, NSDictionary *originals) {
        return cy_update_block_plist(plist, originals, level);
    });
}

BOOL cy_update_block_set(CYUpdateBlock level, NSString **error)
{
    NSString *reason = nil;
    if (!terminus_sbx_escape(&reason)) {
        if (error) *error = reason ?: @"Root file access isn't available.";
        return NO;
    }
    if (!ub_restore_folder()) {
        if (error) *error = @"An earlier change isn't cleaned up yet. Restart, then try again.";
        return NO;
    }
    BOOL ok = YES;
    for (NSString *path in cy_update_block_files()) {
        if (ub_set_file(path, level)) continue;
        ok = NO;
        if (level != CYUpdateBlockOff) break;   // Off still tries the other file
    }
    if (ok) return YES;
    if (level != CYUpdateBlockOff)
        for (NSString *path in cy_update_block_files()) (void)ub_set_file(path, CYUpdateBlockOff);
    if (error) *error = level == CYUpdateBlockOff ? @"Not everything could be put back. Check the log."
                                                  : @"The settings could not be written, so the change was undone. Check the log.";
    return NO;
}

#pragma mark - Update message and badge

static NSString * const kUBServicePlist = @"/private/var/mobile/Library/Preferences/com.apple.softwareupdateservicesd.plist";
static NSString * const kUBNoFollowUps = @"SUDisableFollowUps";

BOOL cy_update_notices_hidden(void)
{
    return [ub_read(kUBServicePlist, NULL)[kUBNoFollowUps] isEqual:@YES];
}

BOOL cy_update_notices_set_hidden(BOOL hidden, NSString **error)
{
    if (!terminus_sbx_escape(error) || !ub_restore_folder()) return NO;
    BOOL ok = ub_change_file(kUBServicePlist, !hidden, @[ kUBNoFollowUps ], @YES,
                             ^NSDictionary *(NSDictionary *plist, NSDictionary *originals) {
        NSMutableDictionary *result = [plist mutableCopy];
        if (hidden) result[kUBNoFollowUps] = @YES;
        // Only take back what Cyanide set: `originals` is nil without a backup.
        else if (originals && [result[kUBNoFollowUps] isEqual:@YES]) result[kUBNoFollowUps] = originals[kUBNoFollowUps];
        return result;
    });
    if (!ok && error) *error = hidden ? @"New update messages could not be turned off. The block itself is not affected."
                                      : @"New update messages could not be allowed again.";
    return ok;
}
