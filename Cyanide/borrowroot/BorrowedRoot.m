// BorrowedRoot.m — borrowed-root helpers on top of Cyanide's Duo RemoteCall.
// See docs/05 and docs/06. No SPTM bypass involved: this only runs code inside
// an existing unsandboxed root daemon (e.g. dtdeviceinfod).
#import "BorrowedRoot.h"
#include <stdint.h>
#include <stddef.h>
#import <string.h>
#import <stdlib.h>
#import <unistd.h>

static NSError *BRError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"BorrowedRoot" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static size_t BRAlign8(size_t value) {
    return (value + 7u) & ~(size_t)7u;
}

static BOOL BRBegin(pid_t targetPID, const char *targetName,
                    NSError **error) {
    if (targetPID < 0) {
        if (error) *error = BRError(1, @"invalid target pid");
        return NO;
    }
    if (!targetName || !targetName[0]) {
        if (error) *error = BRError(2, @"target process name is empty");
        return NO;
    }
    if (krw_duo_general_session_active()) {
        if (error) *error = BRError(3, @"a Duo session is already active");
        return NO;
    }
    krw_duo_set_target_process_name(targetName);
    // targetPID <= 1 (e.g. 0) means: resolve the target by name only.
    krw_duo_set_target_pid_hint(targetPID > 1 ? targetPID : 0);
    return krw_duo_general_session_start(nil, error);
}

BOOL BRRemoteGetUID(pid_t targetPID, const char *targetName,
                    uint32_t *uidOut, NSError **error) {
    if (!BRBegin(targetPID, targetName, error)) return NO;
    uint64_t result = 0;
    NSError *callError = nil;
    BOOL ok = krw_duo_general_call_name("getuid", NULL, &result, &callError);
    krw_duo_general_session_stop();
    if (!ok) {
        if (error) *error = callError ?: BRError(4, @"remote getuid failed");
        return NO;
    }
    if (uidOut) *uidOut = (uint32_t)(result & 0xffffffffu);
    return YES;
}

BOOL BRRemoteSpawn(pid_t targetPID, const char *targetName,
                   const char *path, const char *const argv[],
                   pid_t *childPID, NSError **error) {
    if (!path || !path[0] || !argv) {
        if (error) *error = BRError(5, @"path/argv missing");
        return NO;
    }
    size_t argc = 0;
    while (argv[argc]) argc++;
    const char *envp[] = {
        "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME=/var/root",
        NULL,
    };
    size_t envc = 0;
    while (envp[envc]) envc++;

    // Layout of the remote image:
    //   [0]                path string (NUL-terminated)
    //   ...                argv strings (NUL-terminated)
    //   ...                envp strings (NUL-terminated)
    //   argvArrOff         (argc + 1) x uint64 target pointers
    //   envArrOff          (envc + 1) x uint64 target pointers
    //   pidOff             pid_t (8 bytes reserved)
    size_t total = 0;
    size_t pathOff = total; total += strlen(path) + 1;
    size_t *argvOff = (size_t *)calloc(argc, sizeof(size_t));
    size_t *envOff = (size_t *)calloc(envc, sizeof(size_t));
    if (!argvOff || !envOff) {
        free(argvOff); free(envOff);
        if (error) *error = BRError(6, @"host allocation failed");
        return NO;
    }
    for (size_t i = 0; i < argc; i++) {
        argvOff[i] = total; total += strlen(argv[i]) + 1;
    }
    for (size_t i = 0; i < envc; i++) {
        envOff[i] = total; total += strlen(envp[i]) + 1;
    }
    size_t argvArrOff = BRAlign8(total); total = argvArrOff + (argc + 1) * 8;
    size_t envArrOff = BRAlign8(total);  total = envArrOff + (envc + 1) * 8;
    size_t pidOff = BRAlign8(total);     total = pidOff + 8;
    total = BRAlign8(total);

    uint8_t *image = (uint8_t *)calloc(1, total);
    if (!image) {
        free(argvOff); free(envOff);
        if (error) *error = BRError(6, @"host image allocation failed");
        return NO;
    }

    BOOL ok = YES;
    NSError *localError = nil;
    uint64_t remoteBase = 0;
    uint64_t mallocArgs[8] = {(uint64_t)total, 0, 0, 0, 0, 0, 0, 0};
    if (!krw_duo_general_call_name("malloc", mallocArgs, &remoteBase,
                                   &localError) || !remoteBase) {
        ok = NO;
    }

    if (ok) {
        memcpy(image + pathOff, path, strlen(path) + 1);
        for (size_t i = 0; i < argc; i++) {
            memcpy(image + argvOff[i], argv[i], strlen(argv[i]) + 1);
            uint64_t ptr = remoteBase + argvOff[i];
            memcpy(image + argvArrOff + i * 8, &ptr, 8);
        }
        for (size_t i = 0; i < envc; i++) {
            memcpy(image + envOff[i], envp[i], strlen(envp[i]) + 1);
            uint64_t ptr = remoteBase + envOff[i];
            memcpy(image + envArrOff + i * 8, &ptr, 8);
        }
        // The (argc+1)th and (envc+1)th slots stay zero (NULL terminators).
        ok = krw_duo_general_write(remoteBase, image, total, &localError);
    }

    uint64_t spawnResult = (uint64_t)-1;
    if (ok) {
        uint64_t args[8] = {
            remoteBase + pidOff,        // x0: pid_t *pid
            remoteBase + pathOff,       // x1: const char *path
            0,                          // x2: file_actions
            0,                          // x3: attrp
            remoteBase + argvArrOff,    // x4: argv
            remoteBase + envArrOff,     // x5: envp
            0, 0,
        };
        ok = krw_duo_general_call_name("posix_spawn", args, &spawnResult,
                                       &localError);
    }
    pid_t child = 0;
    if (ok && (int)(spawnResult & 0xffffffffu) == 0) {
        ok = krw_duo_general_read(remoteBase + pidOff, &child, sizeof(child),
                                  &localError);
    } else if (ok) {
        localError = BRError(7, [NSString stringWithFormat:
            @"posix_spawn returned %d", (int)(spawnResult & 0xffffffffu)]);
        ok = NO;
    }
    if (remoteBase) {
        uint64_t freeArgs[8] = {remoteBase, 0, 0, 0, 0, 0, 0, 0};
        uint64_t ignored = 0;
        (void)krw_duo_general_call_name("free", freeArgs, &ignored, NULL);
    }
    krw_duo_general_session_stop();
    free(image); free(argvOff); free(envOff);
    if (!ok) {
        if (error) *error = localError ?: BRError(8, @"remote posix_spawn failed");
        return NO;
    }
    if (childPID) *childPID = child;
    return YES;
}
