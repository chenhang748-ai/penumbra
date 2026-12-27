#import "transport.h"

#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <objc/message.h>
#import <stdio.h>
#import <sys/sysctl.h>
#import <unistd.h>

static NSString *const KRWTransportErrorDomain = @"com.0xjohnny.krw.transport";
// lara-f2 v1.0.11: aned enforces a per-connection model-load budget (~125
// loads). Rotate the daemon connection after 72 successful loads; on refusal
// back off 350/900/1700 ms and rotate before retrying.
static const NSUInteger KRWModelPaceLoads = 72;
static const useconds_t KRWModelRotateAcquireUS = 50 * 1000;
static const useconds_t KRWModelRotateDelayUS = 100 * 1000;
// File-scope array length must be an integer constant expression, so the
// table is sized from its initializer and the attempt limit follows it.
static const useconds_t KRWLoadBackoffUS[] = {
    0, 350 * 1000, 900 * 1000, 1700 * 1000
};
static const NSUInteger KRWLoadAttemptLimit =
    sizeof(KRWLoadBackoffUS) / sizeof(KRWLoadBackoffUS[0]);
// A refused load replies immediately; 10 s bounds a hung XPC reply without
// pushing one kread past the RemoteCall budget alongside the backoffs.
static const NSTimeInterval KRWDaemonLoadTimeout = 10.0;
static const NSTimeInterval KRWDaemonUnloadTimeout = 30.0;
// Stop hammering aned when every attempt is refused (observed: error 54
// "no ANE resources" on the daemon-connection path, 63 refusals/rotations).
static const NSUInteger KRWMaxConsecutiveRefusals = 8;
static const NSUInteger KRWPendingUnloadHighWater = 4;
static const int64_t KRWUnloadDelayNS = 1500 * NSEC_PER_MSEC;
static const NSTimeInterval KRWLoadAdmissionTimeout = 30.0;
static const NSTimeInterval KRWCloneLoadTimeout = 60.0;
static BOOL gKRWLoadJournalBuffered = NO;
// The socket bootstrap keeps load records in order and syncs them after each
// completed kernel read. Both fields are protected by KRWLoadJournalLock().
static BOOL gKRWLoadJournalBatched = NO;
static NSMutableData *gKRWLoadJournalBatch;
/*
 * This is the tiny compiler-service envelope used by the proven H14 clone
 * transport.  The only architecture-bearing payload is the single "h14g"
 * token; KRWH12CloneMLIR retargets it to "h12g" before giving the package to
 * ANECompilerService.  The compiler output is not used.  Compilation exists
 * only to make the service copy the sibling carrier into aned's trusted clone
 * directory, from which the carrier is loaded without a client sandbox token.
 */
static NSString *const KRWCloneMLIRBase64 =
    @"TUzvUg1NTElSMjIuMC4wZ2l0AAEfBQMHBwMHHQUJAQkLDxMXA7OVEwOVDw8PDwsLCwsLjwuPCw/zCwsPCwsPCw8LCwsLCwsL"
    @"GwsLEwsLCwsLCwsLCwsTCwsLDwsLHwsPCwcTCxsLEzMLMwsLDzMLCwsLFwsDEw8jCw8HEw8PGwLGBREFABEBBR2PkREBAQUN"
    @"DQkFDwURBRMlC0EBAAAAAAAAAEAAAAAAAAAAAQAAAAAAAAABAAAAAAAAAAUVJQtBABAAAAAAAABAAAAAAAAAAEAAAAAAAAAA"
    @"AgAAAAAAAAAFFxEFAQM7HwEhIyUZJykrLS8BMQEzNTc5Oz0/GUFDRQdHAUkbSwFNAU8bUQFTAVUDV1lbA10HX2FjB2VnaWtt"
    @"AQUZBRsRAR0FHQUfEQ0BBSERAQ0FIwUlBScFKQUrAQEFLREB6PE5BgUvBTERB4ICBTMFNQU3BTkFOwU9BT8FQQVDBUURASID"
    @"BUcFSQVLEQEJBU0FTxEBEIDABkAFUREPAQVTHwMDc3UFVQMFd3mDhQVXAQV7fwMLCQsNAw99ERMVFwVZAwsJCw0DD4ERExUX"
    @"BVsFXQEDhwMLCQsNAw+JERMVFwVfDREFYQVjF5OqAwEFZQEKBBsJBQICBQUJAQkBBgQJGwMRBwEKAgECBAUFAwMDAwRVBQFR"
    @"bx0BBwRDAwEFA1EFcQMHBC0DBwsFBwUHBQAFBgUDAwUBAwcEBQMFBgMBBQEAKhVn8gMFKTcPNTUNER8vGTspMS1PVys3MzVL"
    @"Qz0fLy8pHQoCJS81QTMZNT8LEQ0LFxkPCQsPEQltcHMAYnVpbHRpbgBtb2R1bGUAZnVuYwBhZGQAcmV0dXJuAGVsZW1lbnRU"
    @"eXBlAGludGVybGVhdmUAbmFtZQBzaGFwZQBzdHJpZGVzAGgxNGcAbXBzLmFkZFVuaXF1ZUlkVG9NTElSTG9jYXRpb25zAG1w"
    @"cy5hbGxvd2VkQ29tcHV0ZURldmljZXMAbXBzLmFuZUFyY2gAbXBzLmFuZUJvbmRlZENvbXBpbGVNb2RlAG1wcy5hbmVDb21w"
    @"aWxlclNwYXRpYWxTcGxpdHRpbmcAbXBzLmFuZUVuYWJsZUZXVG9GV1NpZ25hbABtcHMuYW5lRW5hYmxlTGF0ZUxhdGNoAG1w"
    @"cy5hbmVSZWdpb25zU0hBADdERjY4ODIyMjk5Q0NFRTRBNDgxOUMyNDc0Njc3OEFBMUZENDA2MENBMUNBQkEwNkQ1M0I0MzAw"
    @"NzQyMjNCQTJfRTNCMEM0NDI5OEZDMUMxNDlBRkJGNEM4OTk2RkI5MjQyN0FFNDFFNDY0OUI5MzRDQTQ5NTk5MUI3ODUyQjg1"
    @"NQBtcHMuY2FsbGFibGVzAG1wcy5jb21waWxlck9wdGlvbnMAbXBzLmRldmljZUFyY2hpdGVjdHVyZQBtcHMuZGV2aWNlR1BV"
    @"Q29yZUNvdW50AG1wcy5kZXZpY2VUeXBlAG1wcy5lbmFibGVBTkVDSFdSYW5rUHJvbW90aW9uAG1wcy5lbmFibGVBTkVDVmFs"
    @"aWRhdGlvbldvcmtmbG93AG1wcy5lbmFibGVDb21waWxlUmVzb3VyY2VzRm9yUGFja2FnZQBtcHMuZW5hYmxlTUxJUkRpYWdu"
    @"b3N0aWNzAG1wcy5lbmFibGVQYXJhbGxlbEVuY29kZQBtcHMuZW5hYmxlU2hhcGVFcXVpdmFsZW5jZQBtcHMuaW5jbHVkZURl"
    @"YnVnSW5mbwBtcHMubWF4aW11bU51bWJlck9mUGFyYWxsZWxFbmNvZGluZ1JlZ2lvbnMAbXBzLm1pbmltdW1OdW1iZXJPZk9w"
    @"c0luUGFyYWxsZWxSZWdpb24AbXBzLm9wdGltaXphdGlvbkxldmVsAG1wcy5vcHRpbWl6YXRpb25Qcm9maWxlAG1wcy5wcmVm"
    @"ZXJyZWREZXZpY2UAbXBzLnJlZHVjZWRQcmVjaXNpb25GYXN0TWF0aABtcHMuc2RrSW5mbwBtcHMuc2hhcGVGdW5jdGlvbkNv"
    @"dW50AG1wcy51c2VBTkVMTElSAGlvX2luZm8AaW5wdXQAbWFpbl9BTkVfcmVnaW9uXzBfMF9fYXJnMABtYWluX0FORV9yZWdp"
    @"b25fMF8wX19hcmcxAG91dHB1dABtYWluX0FORV9yZWdpb25fMF8wX19vdXQ6MABtYWluX0FORV9yZWdpb25fMF8wAHoAKG1w"
    @"c0ZpbGVMb2MpOiAvQXBwbGVJbnRlcm5hbC9MaWJyYXJ5L0J1aWxkUm9vdHMvNH5DYXg0dWdDckhmMWtCODVGS2hvMXRZbDhh"
    @"UURiVmJHZ2pudmNUMmcvTGlicmFyeS9DYWNoZXMvY29tLmFwcGxlLnhicy9UZW1wb3JhcnlEaXJlY3RvcnkuSDZKN2cwL1Nv"
    @"dXJjZXMvTWV0YWxQZXJmb3JtYW5jZVNoYWRlcnNHcmFwaC9tcHNncmFwaC9NZXRhbFBlcmZvcm1hbmNlU2hhZGVyc0dyYXBo"
    @"L0NvcmUvRmlsZXMvTVBTR3JhcGhVdGlsaXRpZXMubW0ACBUFBQEBCwGLAY0B";

static BOOL KRWNeedsLegacyMPSDialectVersion(void);

static NSData *KRWH12CloneMLIR(void) {
    static NSData *mlir;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSData *decoded = [[NSData alloc]
            initWithBase64EncodedString:KRWCloneMLIRBase64 options:0];
        NSMutableData *retargeted = [decoded mutableCopy];
        NSData *oldArchitecture = [@"h14g"
            dataUsingEncoding:NSASCIIStringEncoding];
        NSRange range = [retargeted rangeOfData:oldArchitecture options:0
                                          range:NSMakeRange(0,
                                              retargeted.length)];
        if (decoded.length == 1917 && range.location != NSNotFound) {
            const char replacement[] = "h12g";
            [retargeted replaceBytesInRange:range
                                  withBytes:replacement
                                     length:sizeof(replacement) - 1];
            if (KRWNeedsLegacyMPSDialectVersion() &&
                retargeted.length > 0x1b) {
                uint8_t *bytes = retargeted.mutableBytes;
                if (bytes[0x1b] == 0x1d) {
                    // MPS dialect 1.3.14 (patch varint 0x1d) -> 1.3.13
                    // (0x1b). The 24A446 compiler rejects newer versions.
                    bytes[0x1b] = 0x1b;
                }
            }
            mlir = [retargeted copy];
        }
    });
    return mlir;
}

static NSString *KRWSysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0) {
        return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (sysctlbyname(name, data.mutableBytes, &size, NULL, 0) != 0) {
        return nil;
    }
    const char *bytes = data.bytes;
    if (!bytes || bytes[0] == '\0') return nil;
    return [NSString stringWithUTF8String:bytes];
}

static BOOL KRWNeedsH12CloneTransport(void) {
    NSString *machine = KRWSysctlString("hw.machine");
    NSString *build = KRWSysctlString("kern.osversion");
    // A13 H12 targets need the compiler-clone route: the direct precompiled
    // loader rejects their carrier at program create.
    return ([machine isEqualToString:@"iPhone12,1"] &&
            [build isEqualToString:@"24B156"]) ||
        ([machine isEqualToString:@"iPhone12,3"] &&
         [build isEqualToString:@"24B156"]) ||
        ([machine isEqualToString:@"iPhone12,8"] &&
         ([build isEqualToString:@"24A446"] ||
          [build isEqualToString:@"24B156"]));
}

static BOOL KRWNeedsLegacyMPSDialectVersion(void) {
    // 24A446's ANE compiler ships the MPS dialect at 1.3.13; the pinned
    // envelope was emitted against 1.3.14 and is rejected as too new.
    return [KRWSysctlString("hw.machine") isEqualToString:@"iPhone12,8"] &&
        [KRWSysctlString("kern.osversion") isEqualToString:@"24A446"];
}

static NSLock *KRWLoadJournalLock(void) {
    static NSLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [NSLock new];
        lock.name = @"com.0xjohnny.krw.load-journal";
    });
    return lock;
}

static NSURL *KRWLoadJournalURL(void) {
    NSURL *documents = [[[NSFileManager defaultManager]
        URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask]
        firstObject];
    return [documents URLByAppendingPathComponent:@"krw-load-journal.txt"];
}

static void KRWFullSync(int fd) {
    if (fd < 0) return;
    fsync(fd);
    fcntl(fd, F_FULLFSYNC, 0);
}

static void KRWSyncJournalDirectory(NSURL *url) {
    int fd = open(url.URLByDeletingLastPathComponent.fileSystemRepresentation,
                  O_RDONLY);
    if (fd >= 0) {
        KRWFullSync(fd);
        close(fd);
    }
}

static void KRWResetLoadJournal(void) {
    NSLock *lock = KRWLoadJournalLock();
    [lock lock];
    NSURL *url = KRWLoadJournalURL();
    int fd = open(url.fileSystemRepresentation,
                  O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd >= 0) {
        KRWFullSync(fd);
        close(fd);
        KRWSyncJournalDirectory(url);
    }
    [lock unlock];
}

static BOOL KRWWriteLoadJournalDataLocked(NSData *data, BOOL durable) {
    if (!data.length) return YES;
    NSURL *url = KRWLoadJournalURL();
    int fd = open(url.fileSystemRepresentation,
                  O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) return NO;
    const uint8_t *cursor = data.bytes;
    size_t remaining = data.length;
    while (remaining != 0) {
        ssize_t written = write(fd, cursor, remaining);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) break;
        cursor += written;
        remaining -= (size_t)written;
    }
    if (remaining == 0 && durable) KRWFullSync(fd);
    close(fd);
    if (remaining == 0 && durable) KRWSyncJournalDirectory(url);
    return remaining == 0;
}

static void KRWAppendLoadJournal(NSString *line) {
    NSLock *lock = KRWLoadJournalLock();
    [lock lock];
    NSString *record = [NSString stringWithFormat:@"%.6f %@\n",
        NSDate.date.timeIntervalSince1970, line ?: @""];
    NSData *data = [record dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) {
        [lock unlock];
        return;
    }
    if (gKRWLoadJournalBatched) {
        [gKRWLoadJournalBatch appendData:data];
    } else {
        KRWWriteLoadJournalDataLocked(data, !gKRWLoadJournalBuffered);
    }
    [lock unlock];
}


static NSError *KRWTransportError(NSInteger code, NSString *description);

// _ANEDaemonConnection load path is opt-in: on iOS 27.2 (24B5089g) it
// returned error 54 "Program load failed - no ANE resources" for every load
// while the _ANEClient synchronous path loads fine. Enable with launch arg
// --krw-daemon-connection or KRW_DAEMON_CONNECTION=1.
static BOOL KRWDaemonConnectionOptIn(void) {
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--krw-daemon-connection"]) return YES;
    NSString *value = NSProcessInfo.processInfo.environment[
        @"KRW_DAEMON_CONNECTION"];
    return [value isEqualToString:@"1"] ||
        [value.lowercaseString isEqualToString:@"yes"] ||
        [value.lowercaseString isEqualToString:@"true"];
}

static id KRWAcquireANEDaemonConnection(void) {
    Class connectionClass = NSClassFromString(@"_ANEDaemonConnection");
    if (!connectionClass) return nil;
    SEL selectors[2] = {
        NSSelectorFromString(@"daemonConnection"),
        NSSelectorFromString(@"userDaemonConnection"),
    };
    for (NSUInteger index = 0; index < 2; ++index) {
        SEL selector = selectors[index];
        if (![(id)connectionClass respondsToSelector:selector]) continue;
        @try {
            id connection = ((id (*)(id, SEL))objc_msgSend)(
                (id)connectionClass, selector);
            if (connection) return connection;
        } @catch (__unused NSException *exception) {
        }
    }
    return nil;
}

static id KRWIssueSandboxExtension(id helper, id model, NSString *path) {
    if (!helper) return nil;
    NSError *extensionError = nil;
    SEL modelSelector =
        NSSelectorFromString(@"issueSandboxExtensionForModel:error:");
    if (model && [helper respondsToSelector:modelSelector]) {
        @try {
            id extension = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(
                helper, modelSelector, model, &extensionError);
            if ([extension isKindOfClass:NSString.class]) return extension;
        } @catch (__unused NSException *exception) {
        }
    }
    SEL pathSelector =
        NSSelectorFromString(@"issueSandboxExtensionForPath:error:");
    if (path.length && [helper respondsToSelector:pathSelector]) {
        @try {
            id extension = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(
                helper, pathSelector, path, &extensionError);
            if ([extension isKindOfClass:NSString.class]) return extension;
        } @catch (__unused NSException *exception) {
        }
    }
    return nil;
}

// IOKit is not linked into the Cyanide target. Resolve the ANEDriver user
// client symbols through dlopen/dlsym, matching tweaks/statbar.m and
// SettingsViewController.m. The driver client only mirrors lara-f2's
// rotation, so any failure simply leaves driver=0 in KRW_TRANSPORT CONN.
typedef uint32_t (*KRWIOServiceGetMatchingServiceFn)(uint32_t options,
                                                     void *dictionary);
typedef void *(*KRWIOServiceMatchingFn)(const char *name);
typedef int (*KRWIOServiceOpenFn)(uint32_t service, uint32_t owningTask,
                                  uint32_t type, uint32_t *connection);
typedef int (*KRWIOServiceCloseFn)(uint32_t connection);
typedef void (*KRWIOObjectReleaseFn)(uint32_t object);

static void *KRWIOKitHandle(void) {
    static dispatch_once_t onceToken;
    static void *handle;
    dispatch_once(&onceToken, ^{
        handle = dlopen(
            "/System/Library/Frameworks/IOKit.framework/IOKit",
            RTLD_LAZY | RTLD_GLOBAL);
    });
    return handle;
}

static uint32_t KRWOpenANEDriverClient(void) {
    void *handle = KRWIOKitHandle();
    if (!handle) return MACH_PORT_NULL;
    KRWIOServiceGetMatchingServiceFn getService =
        (KRWIOServiceGetMatchingServiceFn)dlsym(
            handle, "IOServiceGetMatchingService");
    KRWIOServiceMatchingFn matching =
        (KRWIOServiceMatchingFn)dlsym(handle, "IOServiceMatching");
    KRWIOServiceOpenFn openService =
        (KRWIOServiceOpenFn)dlsym(handle, "IOServiceOpen");
    KRWIOObjectReleaseFn releaseObject =
        (KRWIOObjectReleaseFn)dlsym(handle, "IOObjectRelease");
    if (!getService || !matching || !openService || !releaseObject) {
        return MACH_PORT_NULL;
    }
    void *dictionary = matching("ANEDriver");
    if (!dictionary) return MACH_PORT_NULL;
    /* kIOMainPortDefault is MACH_PORT_NULL (0). */
    uint32_t service = getService(0, dictionary);
    if (service == MACH_PORT_NULL) return MACH_PORT_NULL;
    uint32_t client = MACH_PORT_NULL;
    int opened = openService(service, (uint32_t)mach_task_self(), 1, &client);
    releaseObject(service);
    return opened == KERN_SUCCESS ? client : MACH_PORT_NULL;
}

static void KRWCloseANEDriverClient(uint32_t client) {
    if (client == MACH_PORT_NULL) return;
    void *handle = KRWIOKitHandle();
    if (!handle) return;
    KRWIOServiceCloseFn closeService =
        (KRWIOServiceCloseFn)dlsym(handle, "IOServiceClose");
    if (closeService) closeService(client);
}

// _ANEDaemonConnection -loadModel:sandboxExtension:options:qos:withReply:
// replies with (ok, attributes, programHandle, intermediateHandle, queueDepth,
// inputs, outputs, cacheIdentifier, error). The error is the same NSError the
// _ANEClient synchronous wrapper returns, so post-store-reject codes and
// _ANEErrorUnderlyingStatus/_ANEErrorLoadStage stay available.
static BOOL KRWDaemonLoadModel(id connection, id model, id extension,
                               NSDictionary *options, unsigned int qos,
                               NSError **resultError,
                               NSException **resultException,
                               uint64_t *resultHandle,
                               uint32_t *resultInputs,
                               uint32_t *resultOutputs) {
    SEL selector = NSSelectorFromString(
        @"loadModel:sandboxExtension:options:qos:withReply:");
    if (!connection || !model || ![connection respondsToSelector:selector]) {
        if (resultError) *resultError = KRWTransportError(
            30, @"ANEDaemonConnection lacks the direct-load selector");
        return NO;
    }
    __block BOOL replied = NO;
    __block BOOL success = NO;
    __block uint64_t programHandle = 0;
    __block uint32_t numInputs = 0;
    __block uint32_t numOutputs = 0;
    __block NSError *replyError = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    void (^reply)(BOOL, NSDictionary *, uint64_t, uint64_t, char,
                  unsigned int, unsigned int, NSString *, NSError *) =
        ^(BOOL ok, NSDictionary *attributes, uint64_t handle,
          uint64_t intermediateHandle, char queueDepth,
          unsigned int inputs, unsigned int outputs,
          NSString *cacheIdentifier, NSError *error) {
            (void)attributes;
            (void)intermediateHandle;
            (void)queueDepth;
            (void)cacheIdentifier;
            replied = YES;
            success = ok;
            programHandle = handle;
            numInputs = inputs;
            numOutputs = outputs;
            replyError = error;
            dispatch_semaphore_signal(done);
        };
    NSException *caught = nil;
    @try {
        ((void (*)(id, SEL, id, id, NSDictionary *, unsigned int, id))
            objc_msgSend)(connection, selector, model, extension, options,
                          qos, reply);
    } @catch (NSException *exception) {
        caught = exception;
    }
    long waited = caught ? 0 : dispatch_semaphore_wait(done,
        dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(KRWDaemonLoadTimeout * NSEC_PER_SEC)));
    if (caught) {
        if (resultException) *resultException = caught;
        return NO;
    }
    if (waited != 0) {
        if (resultError) *resultError = KRWTransportError(22,
            @"timed out waiting for the ANE daemon load reply");
        return NO;
    }
    if (!replied) {
        if (resultError) *resultError = KRWTransportError(31,
            @"ANE daemon load produced no reply");
        return NO;
    }
    if (resultHandle) *resultHandle = programHandle;
    if (resultInputs) *resultInputs = numInputs;
    if (resultOutputs) *resultOutputs = numOutputs;
    if (!success) {
        if (replyError) {
            if (resultError) *resultError = replyError;
        } else if (resultError) {
            // A refusal without an error object is the transient daemon
            // budget rejection lara-f2 reports as replied=1 suc=0.
            *resultError = [NSError errorWithDomain:
                @"com.apple.appleneuralengine" code:6
                userInfo:@{NSLocalizedDescriptionKey:
                    @"ANEDaemonConnection refused the model load"}];
        }
        return NO;
    }
    return YES;
}

static BOOL KRWDaemonUnloadModel(id connection, id model,
                                 NSDictionary *options, unsigned int qos,
                                 NSError **resultError) {
    SEL selector = NSSelectorFromString(
        @"unloadModel:options:qos:withReply:");
    if (!connection || !model || ![connection respondsToSelector:selector]) {
        if (resultError) *resultError = KRWTransportError(
            33, @"ANEDaemonConnection lacks the unload selector");
        return NO;
    }
    __block BOOL replied = NO;
    __block BOOL success = NO;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    void (^reply)(BOOL, id) = ^(BOOL ok, id error) {
        (void)error;
        replied = YES;
        success = ok;
        dispatch_semaphore_signal(done);
    };
    NSException *caught = nil;
    @try {
        ((void (*)(id, SEL, id, id, unsigned int, id))objc_msgSend)(
            connection, selector, model, options, qos, reply);
    } @catch (NSException *exception) {
        caught = exception;
    }
    long waited = caught ? 0 : dispatch_semaphore_wait(done,
        dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(KRWDaemonUnloadTimeout * NSEC_PER_SEC)));
    if (caught) {
        if (resultError) *resultError = KRWTransportError(34,
            [NSString stringWithFormat:@"ANE daemon unload raised %@",
                caught.description ?: @"unknown exception"]);
        return NO;
    }
    if (waited != 0 || !replied) {
        if (resultError) *resultError = KRWTransportError(35,
            @"timed out waiting for the ANE daemon unload reply");
        return NO;
    }
    if (!success) {
        if (resultError) *resultError = KRWTransportError(36,
            @"ANEDaemonConnection refused the model unload");
        return NO;
    }
    return YES;
}

@interface KRWModelUnloadTicket : NSObject
@property(nonatomic, strong) id model;
@property(nonatomic, strong) NSDictionary *options;
@property(nonatomic, strong) NSData *data;
@property(nonatomic, strong) NSURL *url;
@property(nonatomic) NSUInteger sequence;
@property(nonatomic, copy) NSString *tag;
@property(nonatomic) BOOL claimed;
@property(nonatomic, strong, nullable) id connection;
@property(nonatomic) BOOL usesDaemonConnection;
@end

@implementation KRWModelUnloadTicket
@end

@interface KRWModelLoadResult ()
@property(nonatomic, strong, nullable) KRWModelUnloadTicket *unloadTicket;
@end

@implementation KRWModelLoadResult
@end

static NSString *KRWErrorChain(NSError *error) {
    if (!error) return @"none";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSMutableSet<NSValue *> *seen = [NSMutableSet set];
    NSError *cursor = error;
    while (cursor &&
           ![seen containsObject:[NSValue valueWithNonretainedObject:cursor]]) {
        [seen addObject:[NSValue valueWithNonretainedObject:cursor]];
        [parts addObject:[NSString stringWithFormat:@"%@:%ld %@",
            cursor.domain, (long)cursor.code,
            cursor.localizedDescription ?: @"no-description"]];
        id next = cursor.userInfo[NSUnderlyingErrorKey];
        cursor = [next isKindOfClass:NSError.class] ? next : nil;
    }
    return [parts componentsJoinedByString:@" -> "];
}

static BOOL KRWIsTransientResourceError(NSError *error) {
    NSMutableSet<NSValue *> *seen = [NSMutableSet set];
    NSError *cursor = error;
    while (cursor &&
           ![seen containsObject:[NSValue valueWithNonretainedObject:cursor]]) {
        [seen addObject:[NSValue valueWithNonretainedObject:cursor]];
        if ([cursor.domain isEqualToString:@"com.apple.appleneuralengine"] &&
            (cursor.code == 54 || cursor.code == 6)) {
            // 54 is the pinned transient resource error. 6 is the
            // createProgramInstance refusal observed on 24B156 when the
            // larger H12 read carrier arrives while zero-carrier programs
            // are still inside their post-load unload window.
            return YES;
        }
        id next = cursor.userInfo[NSUnderlyingErrorKey];
        cursor = [next isKindOfClass:NSError.class] ? next : nil;
    }
    return NO;
}

static BOOL KRWIsReadPostStoreReject(NSError *error) {
    // This exact ANE response follows a completed malformed read store on
    // 24B156. The caller still checks the copied value and relay change,
    // then restores the relay before accepting the kernel read.
    return [error.domain isEqualToString:@"com.apple.appleneuralengine"] &&
        error.code == 6 &&
        [error.userInfo[@"_ANEErrorUnderlyingStatus"] isKindOfClass:NSNumber.class] &&
        [error.userInfo[@"_ANEErrorUnderlyingStatus"] unsignedIntValue] == 2 &&
        [error.userInfo[@"_ANEErrorLoadStage"] isKindOfClass:NSNumber.class] &&
        [error.userInfo[@"_ANEErrorLoadStage"] unsignedIntValue] == 4;
}

static void KRWRemoveHeldObject(NSMutableArray *objects, id object) {
    NSUInteger index = [objects indexOfObjectIdenticalTo:object];
    if (index != NSNotFound) [objects removeObjectAtIndex:index];
}

static NSError *KRWTransportError(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:KRWTransportErrorDomain code:code
        userInfo:@{NSLocalizedDescriptionKey: description ?: @"ANE transport error"}];
}

static id KRWSafeValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL KRWHydrateClonedModel(
    id model, NSDictionary *attributes, uint64_t programHandle,
    uint64_t intermediateHandle, char queueDepth, uint32_t numInputs,
    uint32_t numOutputs, NSString *cacheIdentifier) {
    Class controllerClass = NSClassFromString(@"_ANEDeviceController");
    Class programClass = NSClassFromString(@"_ANEProgramForEvaluation");
    Class mapperClass = NSClassFromString(@"_ANEProgramIOSurfacesMapper");
    SEL updateSelector = NSSelectorFromString(
        @"updateModelAttributes:state:programHandle:intermediateBufferHandle:queueDepth:numInputs:numOutputs:");
    SEL controllerSelector =
        NSSelectorFromString(@"controllerWithProgramHandle:");
    SEL programSelector = NSSelectorFromString(
        @"programWithController:intermediateBufferHandle:queueDepth:");
    SEL mapperSelector = NSSelectorFromString(@"mapperWithController:");
    SEL setProgramSelector = NSSelectorFromString(@"setProgram:");
    SEL setMapperSelector = NSSelectorFromString(@"setMapper:");
    SEL setCacheSelector =
        NSSelectorFromString(@"setCacheURLIdentifier:");
    if (!controllerClass || !programClass || !mapperClass ||
        ![model respondsToSelector:updateSelector] ||
        ![model respondsToSelector:setProgramSelector] ||
        ![model respondsToSelector:setMapperSelector]) {
        return NO;
    }

    void (*update)(id, SEL, id, uint64_t, uint64_t, uint64_t, char,
                   uint32_t, uint32_t) =
        (void (*)(id, SEL, id, uint64_t, uint64_t, uint64_t, char,
                  uint32_t, uint32_t))objc_msgSend;
    update(model, updateSelector, attributes ?: @{}, 3, programHandle,
           intermediateHandle, queueDepth, numInputs, numOutputs);
    if ([model respondsToSelector:setCacheSelector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(
            model, setCacheSelector, cacheIdentifier);
    }

    id controller = ((id (*)(id, SEL, uint64_t))objc_msgSend)(
        controllerClass, controllerSelector, programHandle);
    id program = ((id (*)(id, SEL, id, uint64_t, char))objc_msgSend)(
        programClass, programSelector, controller, intermediateHandle,
        queueDepth);
    id mapper = ((id (*)(id, SEL, id))objc_msgSend)(
        mapperClass, mapperSelector, controller);
    if (!controller || !program || !mapper) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(
        model, setProgramSelector, program);
    ((void (*)(id, SEL, id))objc_msgSend)(
        model, setMapperSelector, mapper);
    return YES;
}

static BOOL KRWDirectLoadClonedModel(
    id connection, id model, NSDictionary *options, unsigned int qos,
    NSError **resultError, NSException **resultException,
    uint64_t *resultHandle, uint32_t *resultNumInputs,
    uint32_t *resultNumOutputs) {
    SEL selector = NSSelectorFromString(
        @"loadModel:sandboxExtension:options:qos:withReply:");
    if (!connection || ![connection respondsToSelector:selector]) {
        if (resultError) {
            *resultError = KRWTransportError(
                21, @"aned clone connection lacks direct-load selector");
        }
        return NO;
    }

    __block BOOL success = NO;
    __block BOOL hydrated = NO;
    __block NSError *replyError = nil;
    __block uint64_t programHandle = 0;
    __block uint32_t numInputs = 0;
    __block uint32_t numOutputs = 0;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    void (^reply)(BOOL, NSDictionary *, uint64_t, uint64_t, char,
                  unsigned int, unsigned int, NSString *, NSError *) =
        ^(BOOL ok, NSDictionary *attributes, uint64_t handle,
          uint64_t intermediateHandle, char queueDepth,
          unsigned int inputs, unsigned int outputs,
          NSString *cacheIdentifier, NSError *error) {
            success = ok;
            replyError = error;
            programHandle = handle;
            numInputs = inputs;
            numOutputs = outputs;
            if (ok) {
                hydrated = KRWHydrateClonedModel(
                    model, attributes, handle, intermediateHandle,
                    queueDepth, inputs, outputs, cacheIdentifier);
            }
            KRWAppendLoadJournal([NSString stringWithFormat:
                @"CLONE_REPLY ok=%d hydrated=%d handle=%llu inputs=%u outputs=%u error=%@",
                ok, hydrated, handle, inputs, outputs,
                KRWErrorChain(error)]);
            dispatch_semaphore_signal(done);
        };

    NSException *caught = nil;
    @try {
        ((void (*)(id, SEL, id, id, NSDictionary *, unsigned int, id))
            objc_msgSend)(connection, selector, model, nil, options, qos,
                          reply);
    } @catch (NSException *exception) {
        caught = exception;
    }
    long waitResult = caught ? 0 : dispatch_semaphore_wait(
        done, dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(KRWCloneLoadTimeout * NSEC_PER_SEC)));
    if (caught) {
        if (resultException) *resultException = caught;
        return NO;
    }
    if (waitResult != 0) {
        replyError = KRWTransportError(22,
            @"timed out waiting for direct clone load reply");
        success = NO;
    } else if (success && !hydrated) {
        replyError = KRWTransportError(23,
            @"cloned ANE model loaded but runtime hydration failed");
        success = NO;
    }
    if (resultError) *resultError = replyError;
    if (resultHandle) *resultHandle = programHandle;
    if (resultNumInputs) *resultNumInputs = numInputs;
    if (resultNumOutputs) *resultNumOutputs = numOutputs;
    return success;
}

@interface KRWTransport () {
    void *_framework;
    id _client;
    Class _modelClass;
    SEL _modelSelector;
    SEL _loadSelector;
    SEL _unloadSelector;
    SEL _handleSelector;
    SEL _inputsSelector;
    SEL _outputsSelector;
    NSMutableArray *_heldObjects;
    dispatch_queue_t _cleanupQueue;
    NSLock *_loadAdmissionLock;
    NSCondition *_unloadCondition;
    NSUInteger _pendingUnloads;
    NSUInteger _unloadFailureCount;
    NSString *_lastUnloadFailure;
    NSURL *_modelDirectory;
    unsigned int _qos;
    NSUInteger _sequence;
    BOOL _useH12CloneTransport;
    BOOL _stopReadRetriesAfterObservedStore;
    BOOL _started;
    Class _daemonConnectionClass;
    Class _sandboxHelperClass;
    SEL _daemonLoadSelector;
    SEL _daemonUnloadSelector;
    id _daemonConnection;
    id _sandboxHelper;
    // Mirrors lara-f2 krw_rotate_daemon_conn: reopen the ANEDriver user
    // client alongside the XPC daemon connection on every rotation and log
    // the outcome in KRW_TRANSPORT CONN (driver=0 is tolerated).
    uint32_t _driverClient;
    NSUInteger _successfulLoadsSinceRotate;
    NSUInteger _totalSuccessfulLoads;
    NSUInteger _loadRotationCount;
    NSUInteger _consecutiveRefusals;
}
@end

@implementation KRWTransport

- (unsigned int)qos {
    return _qos;
}

- (void)logTransport:(NSString *)line {
    void (^logLine)(NSString *) = self.logLine;
    if (logLine && line.length) logLine(line);
}

- (void)rotateConnectionWithReason:(NSString *)reason
                         backoffMs:(unsigned)backoffMs
                             drain:(BOOL)drain {
    if (drain) {
        NSError *drainError = nil;
        if (![self drainPendingUnloadsWithTimeout:KRWLoadAdmissionTimeout
                                             error:&drainError]) {
            [self logTransport:[NSString stringWithFormat:
                @"KRW_TRANSPORT ROTATE reason=%@ drain=0 error=%@",
                reason ?: @"unknown",
                drainError.localizedDescription ?: @"unknown"]];
        }
    }
    NSUInteger rotation = 0;
    NSUInteger loadsAtRotation = 0;
    NSUInteger totalLoads = 0;
    BOOL useDaemon = NO;
    @synchronized (self) {
        loadsAtRotation = _successfulLoadsSinceRotate;
        _successfulLoadsSinceRotate = 0;
        totalLoads = _totalSuccessfulLoads;
        rotation = ++_loadRotationCount;
        useDaemon = _daemonConnection != nil;
        // A failed unload on the previous connection must not latch the
        // session closed; the rotation replaces that connection anyway.
        [_unloadCondition lock];
        _unloadFailureCount = 0;
        _lastUnloadFailure = nil;
        [_unloadCondition broadcast];
        [_unloadCondition unlock];
    }
    [self logTransport:[NSString stringWithFormat:
        @"KRW_TRANSPORT ROTATE seq=%lu reason=%@ loads=%lu total=%lu rotation=%lu backoff_ms=%u mode=%@",
        (unsigned long)_sequence, reason ?: @"unknown",
        (unsigned long)loadsAtRotation, (unsigned long)totalLoads,
        (unsigned long)rotation, backoffMs,
        useDaemon ? @"daemon-connection" : @"aneclient"]];
    usleep(KRWModelRotateAcquireUS);
    id newConnection = nil;
    uint32_t newDriver = MACH_PORT_NULL;
    if (useDaemon) {
        newConnection = KRWAcquireANEDaemonConnection();
        if (newConnection &&
            (![newConnection respondsToSelector:_daemonLoadSelector] ||
             ![newConnection respondsToSelector:_daemonUnloadSelector])) {
            newConnection = nil;
        }
        if (newConnection) newDriver = KRWOpenANEDriverClient();
    }
    uint32_t oldDriver = MACH_PORT_NULL;
    @synchronized (self) {
        _daemonConnection = newConnection;
        oldDriver = _driverClient;
        _driverClient = newDriver;
    }
    KRWCloseANEDriverClient(oldDriver);
    [self logTransport:[NSString stringWithFormat:
        @"KRW_TRANSPORT CONN rotation=%lu daemon=%d driver=%d",
        (unsigned long)rotation, newConnection != nil,
        newDriver != MACH_PORT_NULL]];
    usleep(KRWModelRotateDelayUS);
}

- (void)rotateForBudgetIfNeeded {
    BOOL needed = NO;
    @synchronized (self) {
        needed = _successfulLoadsSinceRotate >= KRWModelPaceLoads;
    }
    if (needed) {
        [self rotateConnectionWithReason:@"budget" backoffMs:0 drain:YES];
    }
}

- (void)dealloc {
    KRWCloseANEDriverClient(_driverClient);
    _driverClient = MACH_PORT_NULL;
}

- (void)beginBufferedJournal {
    NSLock *lock = KRWLoadJournalLock();
    [lock lock];
    gKRWLoadJournalBuffered = YES;
    [lock unlock];
}

- (void)endBufferedJournal {
    NSLock *lock = KRWLoadJournalLock();
    [lock lock];
    BOOL wasBuffered = gKRWLoadJournalBuffered;
    gKRWLoadJournalBuffered = NO;
    if (wasBuffered) {
        NSURL *url = KRWLoadJournalURL();
        int fd = open(url.fileSystemRepresentation, O_WRONLY | O_APPEND);
        if (fd >= 0) {
            KRWFullSync(fd);
            close(fd);
        }
        KRWSyncJournalDirectory(url);
    }
    [lock unlock];
}

- (void)beginBatchedJournal {
    NSLock *lock = KRWLoadJournalLock();
    [lock lock];
    if (!gKRWLoadJournalBatched) {
        gKRWLoadJournalBatch = [NSMutableData data];
        gKRWLoadJournalBatched = gKRWLoadJournalBatch != nil;
    }
    [lock unlock];
}

- (void)checkpointBatchedJournal {
    NSLock *lock = KRWLoadJournalLock();
    [lock lock];
    if (gKRWLoadJournalBatched && gKRWLoadJournalBatch.length &&
        KRWWriteLoadJournalDataLocked(gKRWLoadJournalBatch, YES)) {
        [gKRWLoadJournalBatch setLength:0];
    }
    [lock unlock];
}

- (void)endBatchedJournal {
    NSLock *lock = KRWLoadJournalLock();
    [lock lock];
    if (gKRWLoadJournalBatched) {
        if (gKRWLoadJournalBatch.length) {
            KRWWriteLoadJournalDataLocked(gKRWLoadJournalBatch, YES);
        }
        gKRWLoadJournalBatch = nil;
        gKRWLoadJournalBatched = NO;
    }
    [lock unlock];
}

- (void)setStopReadRetriesAfterObservedStore:(BOOL)enabled {
    @synchronized (self) {
        _stopReadRetriesAfterObservedStore = enabled;
    }
}

- (BOOL)stopReadRetriesAfterObservedStore {
    @synchronized (self) {
        return _stopReadRetriesAfterObservedStore;
    }
}

- (BOOL)startWithError:(NSError **)error {
    @synchronized (self) {
        if (_started) return YES;

        if (!_framework) {
            _framework = dlopen(
                "/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/AppleNeuralEngine",
                RTLD_NOW | RTLD_LOCAL);
        }
        Class clientClass = NSClassFromString(@"_ANEClient");
        Class qosClass = NSClassFromString(@"_ANEQoSMapper");
        _modelClass = NSClassFromString(@"_ANEModel");
        if (!_framework || !clientClass || !qosClass || !_modelClass) {
            if (error) *error = KRWTransportError(1, @"private ANE framework/classes unavailable");
            return NO;
        }

        SEL qosSelector = NSSelectorFromString(@"aneDefaultTaskQoS");
        SEL sharedSelector = NSSelectorFromString(@"sharedConnection");
        _modelSelector = NSSelectorFromString(@"modelAtURL:key:");
        _loadSelector = NSSelectorFromString(@"loadModel:options:qos:error:");
        _unloadSelector =
            NSSelectorFromString(@"unloadModel:options:qos:error:");
        _daemonConnectionClass = NSClassFromString(@"_ANEDaemonConnection");
        _sandboxHelperClass = NSClassFromString(@"_ANESandboxingHelper");
        _daemonLoadSelector = NSSelectorFromString(
            @"loadModel:sandboxExtension:options:qos:withReply:");
        _daemonUnloadSelector = NSSelectorFromString(
            @"unloadModel:options:qos:withReply:");
        _handleSelector = NSSelectorFromString(@"programHandle");
        _inputsSelector = NSSelectorFromString(@"numInputs");
        _outputsSelector = NSSelectorFromString(@"numOutputs");
        if (![(id)qosClass respondsToSelector:qosSelector] ||
            ![(id)clientClass respondsToSelector:sharedSelector] ||
            ![(id)_modelClass respondsToSelector:_modelSelector]) {
            if (error) *error = KRWTransportError(2, @"private ANE selectors unavailable");
            return NO;
        }

        _qos = ((unsigned int (*)(id, SEL))objc_msgSend)((id)qosClass,
                                                         qosSelector);
        _client = ((id (*)(id, SEL))objc_msgSend)((id)clientClass,
                                                  sharedSelector);
        if (!_client || _qos != 0x15U ||
            ![_client respondsToSelector:_loadSelector] ||
            ![_client respondsToSelector:_unloadSelector]) {
            if (error) *error = KRWTransportError(3,
                [NSString stringWithFormat:@"ANE client/qos mismatch (%u)", _qos]);
            return NO;
        }

        _useH12CloneTransport = KRWNeedsH12CloneTransport();
        if (_useH12CloneTransport) {
            SEL modelWithConstants =
                NSSelectorFromString(@"modelAtURL:key:mpsConstants:");
            SEL compileSelector =
                NSSelectorFromString(@"compileModel:options:qos:error:");
            SEL connectionSelector = NSSelectorFromString(
                @"connectionForLoadingModel:options:");
            if (![(id)_modelClass respondsToSelector:modelWithConstants] ||
                ![_client respondsToSelector:compileSelector] ||
                ![_client respondsToSelector:connectionSelector] ||
                !KRWH12CloneMLIR()) {
                if (error) *error = KRWTransportError(
                    20, @"H12 compiler-clone transport unavailable");
                return NO;
            }
        }

        NSURL *support = [[[NSFileManager defaultManager]
            URLsForDirectory:NSApplicationSupportDirectory
                   inDomains:NSUserDomainMask] firstObject];
        _modelDirectory = [support URLByAppendingPathComponent:@"krw-models"
                                                   isDirectory:YES];
        NSError *directoryError = nil;
        if (![[NSFileManager defaultManager]
                createDirectoryAtURL:_modelDirectory
          withIntermediateDirectories:YES attributes:nil
                               error:&directoryError]) {
            if (error) *error = directoryError;
            return NO;
        }
        _heldObjects = [NSMutableArray array];
        [_heldObjects addObject:_client];
        _cleanupQueue = dispatch_queue_create(
            "com.0xjohnny.krw.ane-cleanup", DISPATCH_QUEUE_SERIAL);
        _loadAdmissionLock = [NSLock new];
        _loadAdmissionLock.name = @"com.0xjohnny.krw.ane-load-admission";
        _unloadCondition = [NSCondition new];
        _unloadCondition.name = @"com.0xjohnny.krw.ane-unloads";
        _pendingUnloads = 0;
        _unloadFailureCount = 0;
        _lastUnloadFailure = nil;
        BOOL daemonAvailable = NO;
        BOOL daemonOptIn = KRWDaemonConnectionOptIn();
        if (daemonOptIn && !_useH12CloneTransport && _daemonConnectionClass &&
            _sandboxHelperClass) {
            id connection = KRWAcquireANEDaemonConnection();
            id helper = (id)_sandboxHelperClass;
            BOOL helperReady =
                [helper respondsToSelector:NSSelectorFromString(
                    @"issueSandboxExtensionForModel:error:")] ||
                [helper respondsToSelector:NSSelectorFromString(
                    @"issueSandboxExtensionForPath:error:")];
            if (connection && helperReady &&
                [connection respondsToSelector:_daemonLoadSelector] &&
                [connection respondsToSelector:_daemonUnloadSelector]) {
                _daemonConnection = connection;
                _sandboxHelper = helper;
                daemonAvailable = YES;
            }
        }
        if (daemonAvailable) _driverClient = KRWOpenANEDriverClient();
        _consecutiveRefusals = 0;
        [self logTransport:[NSString stringWithFormat:
            @"KRW_TRANSPORT PROBE daemon_conn=%d sandbox_helper=%d driver=%d mode=%@ opt_in=%d",
            daemonAvailable, _sandboxHelper != nil,
            _driverClient != MACH_PORT_NULL,
            daemonAvailable ? @"daemon-connection" : @"aneclient",
            daemonOptIn ? 1 : 0]];
        KRWResetLoadJournal();
        KRWAppendLoadJournal([NSString stringWithFormat:
            @"TRANSPORT_START qos=%u mode=%@", _qos,
            _useH12CloneTransport ? @"h12-compiler-clone" : @"direct"]);
        _started = YES;
        return YES;
    }
}

- (void)performUnloadTicket:(KRWModelUnloadTicket *)ticket
                     reason:(NSString *)reason {
    @synchronized (ticket) {
        if (ticket.claimed) return;
        ticket.claimed = YES;
    }

    NSCondition *condition = _unloadCondition;
    @autoreleasepool {
        NSError *unloadError = nil;
        BOOL unloaded = NO;
        uint64_t handleAfter = UINT64_MAX;
        NSString *failure = nil;
        NSString *journalLine = nil;
        @try {
            @synchronized (self) {
                if (ticket.usesDaemonConnection && ticket.connection &&
                    [ticket.connection respondsToSelector:
                        _daemonUnloadSelector]) {
                    unloaded = KRWDaemonUnloadModel(ticket.connection,
                        ticket.model, ticket.options, _qos, &unloadError);
                } else {
                    unloaded = ((BOOL (*)(id, SEL, id, id, unsigned int,
                                          NSError **))objc_msgSend)(
                        _client, _unloadSelector, ticket.model,
                        ticket.options, _qos, &unloadError);
                }
                handleAfter = ((uint64_t (*)(id, SEL))objc_msgSend)(
                    ticket.model, _handleSelector);
                journalLine = [NSString stringWithFormat:
                    @"UNLOAD seq=%lu tag=%@ reason=%@ success=%d handle_after=%llu error=%@",
                    (unsigned long)ticket.sequence, ticket.tag, reason,
                    unloaded, handleAfter, KRWErrorChain(unloadError)];
                if (handleAfter == 0) {
                    KRWRemoveHeldObject(_heldObjects, ticket.url);
                    KRWRemoveHeldObject(_heldObjects, ticket.model);
                    KRWRemoveHeldObject(_heldObjects, ticket.options);
                    KRWRemoveHeldObject(_heldObjects, ticket.data);
                    [[NSFileManager defaultManager] removeItemAtURL:ticket.url
                                                              error:nil];
                } else {
                    failure = [NSString stringWithFormat:
                        @"unload seq=%lu tag=%@ left handle %llu (%@)",
                        (unsigned long)ticket.sequence, ticket.tag, handleAfter,
                        KRWErrorChain(unloadError)];
                }
            }
        } @catch (NSException *exception) {
            failure = [NSString stringWithFormat:
                @"unload seq=%lu tag=%@ raised %@",
                (unsigned long)ticket.sequence, ticket.tag,
                exception.description ?: @"unknown exception"];
            journalLine = failure;
        } @finally {
            [condition lock];
            if (failure.length) {
                ++_unloadFailureCount;
                _lastUnloadFailure = [failure copy];
            }
            if (_pendingUnloads != 0) --_pendingUnloads;
            [condition broadcast];
            [condition unlock];
        }
        if (journalLine) KRWAppendLoadJournal(journalLine);
    }
}

- (KRWModelUnloadTicket *)scheduleUnloadModel:(id)model
                                      options:(NSDictionary *)options
                                         data:(NSData *)data
                                          url:(NSURL *)url
                                     sequence:(NSUInteger)sequence
                                          tag:(NSString *)tag {
    KRWModelUnloadTicket *ticket = [KRWModelUnloadTicket new];
    ticket.model = model;
    ticket.options = options;
    ticket.data = data;
    ticket.url = url;
    ticket.sequence = sequence;
    ticket.tag = tag;

    NSCondition *condition = _unloadCondition;
    [condition lock];
    ++_pendingUnloads;
    [condition unlock];

    // Unobserved callers keep the conservative, device-bounded fallback.
    // A caller that has synchronously observed its exact mapped store may ask
    // for immediate teardown through acknowledgeObservedLoadResult:error:.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, KRWUnloadDelayNS),
                   _cleanupQueue, ^{
        [self performUnloadTicket:ticket reason:@"visibility-timeout"];
    });
    return ticket;
}

- (BOOL)acknowledgeObservedLoadResult:(KRWModelLoadResult *)result
                                error:(NSError **)error {
    if (!result) {
        if (error) *error = KRWTransportError(13,
            @"cannot acknowledge a missing ANE load result");
        return NO;
    }
    if (result.programHandle == 0) return YES;
    KRWModelUnloadTicket *ticket = result.unloadTicket;
    if (!ticket) {
        if (error) *error = KRWTransportError(13,
            @"loaded ANE result has no unload ticket");
        return NO;
    }
    KRWAppendLoadJournal([NSString stringWithFormat:
        @"UNLOAD_REQUEST seq=%lu tag=%@ reason=observed-store",
        (unsigned long)ticket.sequence, ticket.tag]);
    dispatch_async(_cleanupQueue, ^{
        [self performUnloadTicket:ticket reason:@"observed-store"];
    });
    return YES;
}

- (BOOL)drainPendingUnloadsWithTimeout:(NSTimeInterval)timeout
                                 error:(NSError **)error {
    if (!(timeout > 0)) {
        if (error) *error = KRWTransportError(7,
            @"ANE unload drain timeout must be positive");
        return NO;
    }

    NSCondition *condition = nil;
    @synchronized (self) {
        if (!_started) {
            fprintf(stderr,
                "KRW TRANSPORT QUIESCE state=done started=0 pending=0 failures=0 drained=0\n");
            return YES;
        }
        condition = _unloadCondition;
    }
    if (!condition) {
        if (error) *error = KRWTransportError(7,
            @"ANE transport started without unload tracking");
        return NO;
    }

    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    [condition lock];
    NSUInteger initialPending = _pendingUnloads;
    NSUInteger initialFailures = _unloadFailureCount;
    fprintf(stderr,
        "KRW TRANSPORT QUIESCE state=begin pending=%lu failures=%lu timeout_ms=%llu\n",
        (unsigned long)initialPending, (unsigned long)initialFailures,
        (unsigned long long)(timeout * 1000.0));
    while (_pendingUnloads != 0) {
        if (![condition waitUntilDate:deadline] && _pendingUnloads != 0) {
            NSUInteger pending = _pendingUnloads;
            NSUInteger failures = _unloadFailureCount;
            [condition unlock];
            NSString *message = [NSString stringWithFormat:
                @"ANE unload drain timed out with %lu pending and %lu failures",
                (unsigned long)pending, (unsigned long)failures];
            fprintf(stderr,
                "KRW TRANSPORT QUIESCE state=timeout pending=%lu failures=%lu\n",
                (unsigned long)pending, (unsigned long)failures);
            if (error) *error = KRWTransportError(8, message);
            return NO;
        }
    }
    NSUInteger failures = _unloadFailureCount;
    NSString *lastFailure = [_lastUnloadFailure copy];
    [condition unlock];

    if (failures != 0) {
        NSString *message = [NSString stringWithFormat:
            @"ANE unload drain found %lu failed unloads%@%@",
            (unsigned long)failures,
            lastFailure.length ? @": " : @"",
            lastFailure ?: @""];
        fprintf(stderr,
            "KRW TRANSPORT QUIESCE state=failed pending=0 failures=%lu error=%s\n",
            (unsigned long)failures, message.UTF8String ?: "unknown");
        if (error) *error = KRWTransportError(9, message);
        return NO;
    }
    fprintf(stderr,
        "KRW TRANSPORT QUIESCE state=done pending=0 failures=0 drained=%lu\n",
        (unsigned long)initialPending);
    return YES;
}

- (BOOL)waitForLoadCapacityWithTimeout:(NSTimeInterval)timeout
                                  error:(NSError **)error {
    NSCondition *condition = nil;
    @synchronized (self) {
        if (!_started) return YES;
        condition = _unloadCondition;
    }
    if (!condition || !(timeout > 0)) {
        if (error) *error = KRWTransportError(10,
            @"ANE load admission is unavailable");
        return NO;
    }

    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    [condition lock];
    NSUInteger initialPending = _pendingUnloads;
    BOOL waited = initialPending >= KRWPendingUnloadHighWater;
    if (waited) {
        fprintf(stderr,
            "KRW TRANSPORT THROTTLE state=begin pending=%lu limit=%lu timeout_ms=%llu\n",
            (unsigned long)initialPending,
            (unsigned long)KRWPendingUnloadHighWater,
            (unsigned long long)(timeout * 1000.0));
    }
    while (_pendingUnloads >= KRWPendingUnloadHighWater &&
           _unloadFailureCount == 0) {
        if (![condition waitUntilDate:deadline] &&
            _pendingUnloads >= KRWPendingUnloadHighWater) {
            NSUInteger pending = _pendingUnloads;
            [condition unlock];
            if (error) *error = KRWTransportError(11,
                [NSString stringWithFormat:
                    @"ANE load admission timed out with %lu pending unloads",
                    (unsigned long)pending]);
            fprintf(stderr,
                "KRW TRANSPORT THROTTLE state=timeout pending=%lu limit=%lu\n",
                (unsigned long)pending,
                (unsigned long)KRWPendingUnloadHighWater);
            return NO;
        }
    }
    NSUInteger pending = _pendingUnloads;
    NSUInteger failures = _unloadFailureCount;
    NSString *lastFailure = [_lastUnloadFailure copy];
    [condition unlock];
    if (failures != 0) {
        if (error) *error = KRWTransportError(12,
            [NSString stringWithFormat:
                @"ANE load admission found %lu failed unloads%@%@",
                (unsigned long)failures,
                lastFailure.length ? @": " : @"", lastFailure ?: @""]);
        return NO;
    }
    if (waited) {
        fprintf(stderr,
            "KRW TRANSPORT THROTTLE state=done pending=%lu limit=%lu\n",
            (unsigned long)pending,
            (unsigned long)KRWPendingUnloadHighWater);
    }
    return YES;
}

- (KRWModelLoadResult *)loadH12ClonedModelData:(NSData *)data
                                            tag:(NSString *)tag
                                          error:(NSError **)error {
    NSString *safeTag = [[tag componentsSeparatedByCharactersInSet:
        [NSCharacterSet alphanumericCharacterSet].invertedSet]
        componentsJoinedByString:@"-"];
    NSString *uuid = NSUUID.UUID.UUIDString;
    NSUInteger sequence = ++_sequence;
    NSString *packageName = [NSString stringWithFormat:
        @"%04lu-%@-%@.anepackage", (unsigned long)sequence, safeTag, uuid];
    NSURL *packageURL = [_modelDirectory
        URLByAppendingPathComponent:packageName isDirectory:YES];
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSError *setupError = nil;
    if (![fileManager createDirectoryAtURL:packageURL
                withIntermediateDirectories:NO attributes:nil
                                     error:&setupError]) {
        if (error) *error = setupError;
        return nil;
    }

    NSDictionary *architectureOptions = @{
        @"TargetArchitecture": @"h12",
        @"UseExtendedMachoFormat": @YES,
    };
    NSDictionary *compilerPlist = @{
        @"all": architectureOptions,
        @"h12": architectureOptions,
    };
    NSData *compilerData = [NSPropertyListSerialization
        dataWithPropertyList:compilerPlist
                      format:NSPropertyListXMLFormat_v1_0
                     options:0 error:&setupError];
    NSData *mlirData = KRWH12CloneMLIR();
    NSURL *compilerURL = [packageURL
        URLByAppendingPathComponent:@"compiler_options.plist"];
    NSURL *mlirURL = [packageURL
        URLByAppendingPathComponent:@"main_ANE_region_0_0.bc.mlir"];
    NSURL *carrierURL = [packageURL
        URLByAppendingPathComponent:@"carrier.H12.espresso.hwx"];
    BOOL packageReady = compilerData && mlirData &&
        [compilerData writeToURL:compilerURL
                         options:NSDataWritingAtomic error:&setupError] &&
        [mlirData writeToURL:mlirURL
                     options:NSDataWritingAtomic error:&setupError] &&
        [data writeToURL:carrierURL options:NSDataWritingAtomic
                   error:&setupError];
    if (!packageReady) {
        [fileManager removeItemAtURL:packageURL error:nil];
        if (error) *error = setupError ?: KRWTransportError(
            24, @"failed to construct H12 compiler-clone package");
        return nil;
    }

    SEL modelSelector =
        NSSelectorFromString(@"modelAtURL:key:mpsConstants:");
    NSString *compileKey = [NSString stringWithFormat:
        @"krw-h12-clone-compile-%@", uuid];
    id compileModel = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
        (id)_modelClass, modelSelector, packageURL, compileKey,
        @"krw-h12-clone-constants");
    if (!compileModel) {
        [fileManager removeItemAtURL:packageURL error:nil];
        if (error) *error = KRWTransportError(
            25, @"failed to create H12 compiler-clone model");
        return nil;
    }

    NSDictionary *compileOptions = @{
        @"kANEFModelType": @"kANEFModelANECIR",
        @"kANEFCompilerOptionsFilenameKey": @"compiler_options.plist",
        @"kANEFNetPlistFilenameKey": @"main_ANE_region_0_0.bc.mlir",
        @"kANEFTargetArchitectureKey": @"h12",
        @"kANEFRetainModelsWithoutSourceURLKey": @YES,
    };
    NSError *compileError = nil;
    SEL compileSelector =
        NSSelectorFromString(@"compileModel:options:qos:error:");
    BOOL compiled = ((BOOL (*)(id, SEL, id, NSDictionary *, unsigned int,
                               NSError **))objc_msgSend)(
        _client, compileSelector, compileModel, compileOptions, _qos,
        &compileError);
    NSDictionary *attributes = KRWSafeValue(compileModel, @"modelAttributes");
    id compiledInputObject = attributes[@"CompiledInputSourceFileName"];
    NSString *compiledInput =
        [compiledInputObject isKindOfClass:NSURL.class]
            ? [(NSURL *)compiledInputObject path]
            : ([compiledInputObject isKindOfClass:NSString.class]
                ? compiledInputObject : nil);
    KRWAppendLoadJournal([NSString stringWithFormat:
        @"CLONE_COMPILE seq=%lu tag=%@ ok=%d input=%@ error=%@",
        (unsigned long)sequence, tag, compiled,
        compiledInput ?: @"<nil>", KRWErrorChain(compileError)]);
    if (!compiled || compiledInput.length == 0) {
        [fileManager removeItemAtURL:packageURL error:nil];
        if (error) *error = compileError ?: KRWTransportError(
            26, @"H12 compiler service did not return a clone path");
        return nil;
    }

    NSString *cloneDirectory =
        [compiledInput stringByDeletingLastPathComponent];
    NSString *clonedCarrierPath = [cloneDirectory
        stringByAppendingPathComponent:@"carrier.H12.espresso.hwx"];
    NSURL *clonedCarrierURL =
        [NSURL fileURLWithPath:clonedCarrierPath isDirectory:NO];
    NSString *loadKey = [NSString stringWithFormat:
        @"krw-h12-clone-load-%@", uuid];
    id model = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
        (id)_modelClass, modelSelector, clonedCarrierURL, loadKey,
        @"krw-h12-clone-constants");
    if (!model || ![model respondsToSelector:_handleSelector]) {
        [fileManager removeItemAtURL:packageURL error:nil];
        if (error) *error = KRWTransportError(
            27, @"failed to construct cloned H12 carrier model");
        return nil;
    }

    NSDictionary *options = @{
        @"kANEFModelType": @"kANEFModelPreCompiled",
        @"kANEFPerformanceStatsMask": @2,
    };
    SEL connectionSelector = NSSelectorFromString(
        @"connectionForLoadingModel:options:");
    id loadConnection = ((id (*)(id, SEL, id, id))objc_msgSend)(
        _client, connectionSelector, model, options);
    if (!loadConnection) {
        [fileManager removeItemAtURL:packageURL error:nil];
        if (error) *error = KRWTransportError(
            28, @"failed to select aned connection for cloned H12 carrier");
        return nil;
    }

    [_heldObjects addObjectsFromArray:@[packageURL, model, options, data]];
    KRWAppendLoadJournal([NSString stringWithFormat:
        @"CLONE_BEGIN seq=%lu tag=%@ file=%@ clone=%@",
        (unsigned long)sequence, tag, packageName, clonedCarrierPath]);
    NSError *loadError = nil;
    NSException *caught = nil;
    uint64_t programHandle = 0;
    uint32_t numInputs = 0;
    uint32_t numOutputs = 0;
    uint64_t loadStarted = mach_continuous_time();
    BOOL loaded = NO;
    // The clone route used to load exactly once. The larger H12 read
    // carrier can be refused with an ANE createProgramInstance resource
    // error while zero-carrier programs are still inside their post-load
    // unload window, so retry the same clone after a short delay.
    for (NSUInteger attempt = 1;
         attempt <= KRWLoadAttemptLimit; ++attempt) {
        loadError = nil;
        caught = nil;
        programHandle = 0;
        numInputs = 0;
        numOutputs = 0;
        loaded = KRWDirectLoadClonedModel(
            loadConnection, model, options, _qos, &loadError, &caught,
            &programHandle, &numInputs, &numOutputs);
        if (loaded || caught ||
            !KRWIsTransientResourceError(loadError) ||
            attempt == KRWLoadAttemptLimit) {
            break;
        }
        useconds_t backoff = KRWLoadBackoffUS[
            attempt < KRWLoadAttemptLimit ? attempt :
                KRWLoadAttemptLimit - 1];
        KRWAppendLoadJournal([NSString stringWithFormat:
            @"CLONE_RETRY seq=%lu completed_attempt=%lu next_attempt=%lu delay_ms=%u tag=%@",
            (unsigned long)sequence, (unsigned long)attempt,
            (unsigned long)(attempt + 1),
            (unsigned int)(backoff / 1000), tag]);
        usleep(backoff);
    }
    uint64_t loadEnded = mach_continuous_time();
    static mach_timebase_info_data_t timebase;
    static dispatch_once_t timebaseOnce;
    dispatch_once(&timebaseOnce, ^{ mach_timebase_info(&timebase); });

    KRWModelLoadResult *result = [KRWModelLoadResult new];
    result.tag = tag;
    result.modelFilename = packageName;
    result.loaded = loaded;
    result.exceptionRaised = caught != nil;
    result.loadError = loadError;
    result.errorChain = caught ? caught.description :
        KRWErrorChain(loadError);
    result.loadDurationNS = (loadEnded - loadStarted) *
        timebase.numer / timebase.denom;
    result.programHandle = programHandle;
    result.numInputs = numInputs;
    result.numOutputs = numOutputs;
    KRWAppendLoadJournal([NSString stringWithFormat:
        @"CLONE_END seq=%lu tag=%@ loaded=%d handle=%llu inputs=%u outputs=%u exception=%d error=%@",
        (unsigned long)sequence, tag, loaded, programHandle, numInputs,
        numOutputs, caught != nil, result.errorChain]);

    NSArray *loadObjects = @[packageURL, model, options, data];
    if (programHandle != 0) {
        result.unloadTicket = [self scheduleUnloadModel:model
            options:options data:data url:packageURL sequence:sequence
            tag:tag];
    } else {
        for (id object in loadObjects) {
            KRWRemoveHeldObject(_heldObjects, object);
        }
        [fileManager removeItemAtURL:packageURL error:nil];
    }
    return result;
}

- (KRWModelLoadResult *)loadModelData:(NSData *)data
                                  tag:(NSString *)tag
                                error:(NSError **)error {
    NSLock *admissionLock = nil;
    @synchronized (self) {
        if (!_started && ![self startWithError:error]) return nil;
        admissionLock = _loadAdmissionLock;
    }
    if (!admissionLock) {
        if (error) *error = KRWTransportError(10,
            @"ANE load admission lock is unavailable");
        return nil;
    }
    [admissionLock lock];
    @try {
        /* During socket setup, the read carrier can exhaust its retries if
         * earlier setup stores are still unloading. Drain them before this
         * read. Other profiles keep their original admission policy. */
        if (_stopReadRetriesAfterObservedStore &&
            [tag hasPrefix:@"read-"]) {
            KRWAppendLoadJournal([NSString stringWithFormat:
                @"READ_ADMISSION_DRAIN state=begin tag=%@", tag]);
            BOOL drained = [self
                drainPendingUnloadsWithTimeout:KRWLoadAdmissionTimeout
                                         error:error];
            KRWAppendLoadJournal([NSString stringWithFormat:
                @"READ_ADMISSION_DRAIN state=done tag=%@ ok=%d error=%@",
                tag, drained,
                drained ? @"none" : KRWErrorChain(error ? *error : nil)]);
            if (!drained) return nil;
        }
        if (![self waitForLoadCapacityWithTimeout:KRWLoadAdmissionTimeout
                                             error:error]) return nil;
        [self rotateForBudgetIfNeeded];
        @synchronized (self) {
            if (!data.length || !tag.length) {
                if (error) *error = KRWTransportError(4,
                    @"empty model or tag");
                return nil;
            }

            if (_useH12CloneTransport) {
                return [self loadH12ClonedModelData:data tag:tag
                                             error:error];
            }

            NSString *safeTag = [[tag componentsSeparatedByCharactersInSet:
                [NSCharacterSet alphanumericCharacterSet].invertedSet]
                componentsJoinedByString:@"-"];
            NSString *uuid = NSUUID.UUID.UUIDString;
            NSString *filename = [NSString stringWithFormat:
                @"%04lu-%@-%@.hwx", (unsigned long)++_sequence,
                safeTag, uuid];
            NSURL *url = [_modelDirectory
                URLByAppendingPathComponent:filename];
            NSError *writeError = nil;
            if (![data writeToURL:url options:0 error:&writeError]) {
                if (error) *error = writeError;
                return nil;
            }

            NSDictionary *options = @{
                @"kANEFModelType": @"kANEFModelPreCompiled",
                @"kANEFPerformanceStatsMask": @2,
            };
            NSString *keyBase = [NSString stringWithFormat:@"krw-%@", uuid];

            BOOL daemonMode = NO;
            @synchronized (self) {
                daemonMode = _daemonConnection != nil && _sandboxHelper != nil;
            }

            NSError *loadError = nil;
            BOOL loaded = NO;
            NSException *caught = nil;
            NSUInteger attempts = 0;
            uint64_t programHandle = 0;
            uint32_t numInputs = 0;
            uint32_t numOutputs = 0;
            id lastModel = nil;
            id lastConnection = nil;
            BOOL modelCreationFailed = NO;
            uint64_t loadStarted = mach_continuous_time();
            for (NSUInteger attempt = 1;
                 attempt <= KRWLoadAttemptLimit; ++attempt) {
                attempts = attempt;
                loadError = nil;
                caught = nil;
                programHandle = 0;
                numInputs = 0;
                numOutputs = 0;
                NSString *key = [NSString stringWithFormat:@"%@-%lu",
                    keyBase, (unsigned long)attempt];
                id model = ((id (*)(id, SEL, id, id))objc_msgSend)(
                    (id)_modelClass, _modelSelector, url, key);
                if (!model || ![model respondsToSelector:_handleSelector]) {
                    modelCreationFailed = YES;
                    break;
                }
                uint64_t preHandle = ((uint64_t (*)(id, SEL))objc_msgSend)(
                    model, _handleSelector);
                if (preHandle != 0) {
                    modelCreationFailed = YES;
                    break;
                }
                id connection = nil;
                @synchronized (self) {
                    connection = daemonMode ? _daemonConnection : nil;
                }
                id extension = nil;
                if (connection) {
                    extension = KRWIssueSandboxExtension(_sandboxHelper,
                                                         model, url.path);
                }
                KRWAppendLoadJournal([NSString stringWithFormat:
                    @"BEGIN seq=%lu attempt=%lu/%lu tag=%@ file=%@ mode=%@",
                    (unsigned long)_sequence, (unsigned long)attempt,
                    (unsigned long)KRWLoadAttemptLimit, tag, filename,
                    connection ? @"daemon" : @"aneclient"]);
                @try {
                    if (connection) {
                        loaded = KRWDaemonLoadModel(connection, model,
                            extension, options, _qos, &loadError, &caught,
                            &programHandle, &numInputs, &numOutputs);
                        if (!loaded && !caught && !loadError) {
                            loadError = KRWTransportError(32,
                                @"ANE daemon load failed without an error");
                        }
                    } else {
                        loaded = ((BOOL (*)(id, SEL, id, id, unsigned int,
                                            NSError **))objc_msgSend)(
                            _client, _loadSelector, model, options, _qos,
                            &loadError);
                    }
                } @catch (NSException *exception) {
                    caught = exception;
                }
                if (!connection && !caught) {
                    programHandle = ((uint64_t (*)(id, SEL))objc_msgSend)(
                        model, _handleSelector);
                    if ([model respondsToSelector:_inputsSelector]) {
                        numInputs = ((uint32_t (*)(id, SEL))objc_msgSend)(
                            model, _inputsSelector);
                    }
                    if ([model respondsToSelector:_outputsSelector]) {
                        numOutputs = ((uint32_t (*)(id, SEL))objc_msgSend)(
                            model, _outputsSelector);
                    }
                }
                lastModel = model;
                lastConnection = connection;
                KRWAppendLoadJournal([NSString stringWithFormat:
                    @"RETURN seq=%lu attempt=%lu tag=%@ loaded=%d exception=%d handle=%llu error=%@",
                    (unsigned long)_sequence, (unsigned long)attempt, tag,
                    loaded, caught != nil, programHandle,
                    caught ? caught.description : KRWErrorChain(loadError)]);
                // Socket setup accepts this failure only after its own
                // copyout and exact relay-restore checks. A second ANE load
                // cannot improve a store that already reached the relay.
                if (_stopReadRetriesAfterObservedStore &&
                    [tag hasPrefix:@"read-"] &&
                    KRWIsReadPostStoreReject(loadError)) {
                    KRWAppendLoadJournal([NSString stringWithFormat:
                        @"READ_POST_STORE seq=%lu attempt=%lu tag=%@",
                        (unsigned long)_sequence, (unsigned long)attempt,
                        tag]);
                    break;
                }
                BOOL accepted = loaded ||
                    (!caught && loadError &&
                     !KRWIsTransientResourceError(loadError));
                if (accepted) {
                    _successfulLoadsSinceRotate += 1;
                    _totalSuccessfulLoads += 1;
                    _consecutiveRefusals = 0;
                }
                if (loaded || caught ||
                    !KRWIsTransientResourceError(loadError) ||
                    attempt == KRWLoadAttemptLimit) {
                    break;
                }
                useconds_t backoff = KRWLoadBackoffUS[
                    attempt < KRWLoadAttemptLimit ? attempt :
                        KRWLoadAttemptLimit - 1];
                _consecutiveRefusals += 1;
                BOOL refusedOnDaemon = (connection != nil);
                [self logTransport:[NSString stringWithFormat:
                    @"KRW_TRANSPORT LOAD_REFUSED tag=%@ attempt=%lu consecutive=%lu err=%@ backoff_ms=%u",
                    tag, (unsigned long)attempt,
                    (unsigned long)_consecutiveRefusals,
                    caught ? caught.description : KRWErrorChain(loadError),
                    (unsigned int)(backoff / 1000)]];
                KRWAppendLoadJournal([NSString stringWithFormat:
                    @"RETRY seq=%lu completed_attempt=%lu next_attempt=%lu delay_ms=%u reason=no-ane-resources",
                    (unsigned long)_sequence, (unsigned long)attempt,
                    (unsigned long)(attempt + 1),
                    (unsigned int)(backoff / 1000)]);
                if (refusedOnDaemon) {
                    // The opt-in daemon path refused a model the _ANEClient
                    // path can load; drop it for the rest of this session.
                    @synchronized (self) {
                        _daemonConnection = nil;
                    }
                    [self logTransport:[NSString stringWithFormat:
                        @"KRW_TRANSPORT DAEMON_FALLBACK tag=%@ consecutive=%lu mode=aneclient",
                        tag, (unsigned long)_consecutiveRefusals]];
                    @synchronized (self) {
                        daemonMode = NO;
                    }
                }
                if (_consecutiveRefusals >= KRWMaxConsecutiveRefusals) {
                    [self logTransport:[NSString stringWithFormat:
                        @"KRW_TRANSPORT REFUSAL_LIMIT consecutive=%lu tag=%@ mode=%@ — stopping retries",
                        (unsigned long)_consecutiveRefusals, tag,
                        refusedOnDaemon ? @"daemon-connection" : @"aneclient"]];
                    break;
                }
                usleep(backoff);
                if (!refusedOnDaemon) {
                    [self rotateConnectionWithReason:@"refusal"
                                           backoffMs:(unsigned)(backoff / 1000)
                                               drain:NO];
                    @synchronized (self) {
                        daemonMode = _daemonConnection != nil &&
                            _sandboxHelper != nil;
                    }
                }
            }
            if (modelCreationFailed && !caught) {
                loadError = KRWTransportError(5,
                    @"_ANEModel creation failed");
            }
            uint64_t loadEnded = mach_continuous_time();
            static mach_timebase_info_data_t timebase;
            static dispatch_once_t timebaseOnce;
            dispatch_once(&timebaseOnce,
                ^{ mach_timebase_info(&timebase); });

            KRWModelLoadResult *result = [KRWModelLoadResult new];
            result.tag = tag;
            result.modelFilename = filename;
            result.loaded = loaded;
            result.exceptionRaised = caught != nil;
            result.loadError = loadError;
            result.errorChain = caught ? caught.description :
                KRWErrorChain(loadError);
            result.loadDurationNS = (loadEnded - loadStarted) *
                timebase.numer / timebase.denom;
            if (!caught) {
                result.programHandle = programHandle;
                result.numInputs = numInputs;
                result.numOutputs = numOutputs;
            }
            KRWAppendLoadJournal([NSString stringWithFormat:
                @"END seq=%lu attempts=%lu tag=%@ handle=%llu inputs=%u outputs=%u loads_since_rotate=%lu",
                (unsigned long)_sequence, (unsigned long)attempts, tag,
                result.programHandle, result.numInputs, result.numOutputs,
                (unsigned long)_successfulLoadsSinceRotate]);
            if (result.programHandle != 0 && lastModel) {
                KRWModelUnloadTicket *ticket = [self
                    scheduleUnloadModel:lastModel
                    options:options data:data url:url sequence:_sequence
                    tag:tag];
                ticket.connection = lastConnection;
                ticket.usesDaemonConnection = lastConnection != nil;
                result.unloadTicket = ticket;
            } else {
                [[NSFileManager defaultManager] removeItemAtURL:url
                                                           error:nil];
            }
            return result;
        }
    } @finally {
        [admissionLock unlock];
    }
}

@end
