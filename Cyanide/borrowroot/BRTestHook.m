// BRTestHook.m — hidden on-device probe for the borrowed-root path.
#import "BRTestHook.h"
#import "BorrowedRoot.h"
#import "../terminus/sources/krw/krw.h"

NSString *BRProbeDaemonUID(NSString *targetName) {
    if (!krw_is_ready()) {
        return @"[-] KRW 还没就绪：先在首页点 Run Exploit。";
    }
    NSString *trimmed = [targetName stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0 || trimmed.length > 16) {
        return @"[-] 目标进程名要 1–16 个字符（p_comm）。";
    }
    uint32_t uid = 0xffffffffu;
    NSError *error = nil;
    // pid 0 => by-name allproc lookup inside RCRunDuoRemoteCall.
    if (!BRRemoteGetUID(0, trimmed.UTF8String, &uid, &error)) {
        return [NSString stringWithFormat:@"[-] 借根 getuid(%@) 失败：%@",
                trimmed, error.localizedDescription ?: @"unknown"];
    }
    return [NSString stringWithFormat:@"[+] 借根 getuid(%@) = %u", trimmed, uid];
}

NSString *BRProbeDaemonSpawn(NSString *targetName, NSString *path,
                             NSArray<NSString *> *arguments) {
    if (!krw_is_ready()) {
        return @"[-] KRW 还没就绪：先在首页点 Run Exploit。";
    }
    NSString *trimmed = [targetName stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0 || trimmed.length > 16 || path.length == 0) {
        return @"[-] 目标进程名/路径不合法。";
    }
    const char *argv[65] = {0};
    NSUInteger count = MIN(arguments.count, (NSUInteger)64);
    NSMutableArray<NSString *> *keepAlive = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        NSString *arg = arguments[i];
        [keepAlive addObject:arg];
        argv[i] = arg.UTF8String;
    }
    argv[count] = NULL;
    pid_t child = 0;
    NSError *error = nil;
    if (!BRRemoteSpawn(0, trimmed.UTF8String, path.UTF8String, argv, &child,
                       &error)) {
        return [NSString stringWithFormat:@"[-] 借根 spawn(%@) 失败：%@",
                path, error.localizedDescription ?: @"unknown"];
    }
    return [NSString stringWithFormat:@"[+] 借根 spawn %@ → child pid %d",
            path, (int)child];
}
