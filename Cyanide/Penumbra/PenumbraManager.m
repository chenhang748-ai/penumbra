//
//  PenumbraManager.m
//  Penumbra — iOS 27 半越狱工具
//

#import "PenumbraManager.h"
#import "../kexploit/kexploit_opa334.h"
#import "../kexploit/terminus_backend.h"
#import "../SettingsViewController.h"
#import <UIKit/UIKit.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>

extern uint64_t g_kernel_base;
extern uint64_t g_kernel_slide;


static NSString *PenumbraT(NSString *en, NSString *zh)
{
    static BOOL chinese = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *lang = NSLocale.preferredLanguages.firstObject.lowercaseString ?: @"en";
        chinese = [lang hasPrefix:@"zh"];
    });
    return chinese ? zh : en;
}

static NSString * const kPenumbraAutoActivateKey = @"AutoRunKexploit";
// Main-thread guard: one activation attempt at a time (launch auto-activate
// and the home Activate button share this).
static BOOL sPenumbraActivating = NO;
NSNotificationName const PenumbraManagerAutoActivateDidFinishNotification = @"PenumbraManagerAutoActivateDidFinish";

@implementation PenumbraManager

+ (NSString *)machineIdentifier {
    struct utsname u = {0};
    if (uname(&u) == 0 && u.machine[0]) {
        return [NSString stringWithUTF8String:u.machine];
    }
    return @"unknown";
}

+ (NSString *)osBuild {
    char buf[64] = {0};
    size_t len = sizeof(buf);
    if (sysctlbyname("kern.osversion", buf, &len, NULL, 0) == 0 && buf[0]) {
        return [NSString stringWithUTF8String:buf];
    }
    return @"unknown";
}

+ (BOOL)isVulnerableIOS {
    NSString *v = UIDevice.currentDevice.systemVersion ?: @"0";
    return [v compare:@"27.0" options:NSNumericSearch] != NSOrderedAscending &&
           [v compare:@"27.2.1" options:NSNumericSearch] != NSOrderedDescending;
}

+ (NSArray<NSDictionary *> *)availableProfiles {
    NSDictionary *profile = [self matchedProfile];
    return profile ? @[profile] : @[];
}

+ (nullable NSDictionary *)matchedProfile {
    if (!terminus_backend_target_supported()) return nil;
    const char *name = terminus_backend_profile_name();
    NSString *machine = [self machineIdentifier];
    NSString *build = [self osBuild];
    return @{
        @"machine": machine,
        @"build": build,
        @"profile": name ? [NSString stringWithUTF8String:name]
                         : [NSString stringWithFormat:@"%@-%@", machine, build],
    };
}

+ (BOOL)isActivated {
    return terminus_backend_is_active() || kexploit_krw_peek_live();
}

+ (NSString *)statusReport {
    NSString *ios = [UIDevice currentDevice].systemVersion ?: @"?";
    NSString *machine = [self machineIdentifier];
    NSString *build = [self osBuild];
    NSDictionary *profile = [self matchedProfile];
    BOOL active = [self isActivated];

    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"%@: %@ (%@)\n", PenumbraT(@"Device", @"设备"), machine, build];
    [s appendFormat:@"%@: iOS %@\n", PenumbraT(@"System", @"系统"), ios];
    [s appendFormat:@"%@: %@\n", PenumbraT(@"Supported range", @"漏洞窗口"),
        [self isVulnerableIOS] ? PenumbraT(@"yes (27.0-27.2.1)", @"支持 (27.0–27.2.1)")
                               : PenumbraT(@"no (fixed in 27.3+)", @"不支持（27.3+ 已修复）")];
    [s appendFormat:@"%@: %@\n", PenumbraT(@"Profile", @"精确 profile"), profile ?
        [NSString stringWithFormat:@"%@ / %@", profile[@"machine"], profile[@"build"]] :
        PenumbraT(@"none for this device/build", @"未命中（该机型/build 暂不可用）")];
    [s appendFormat:@"%@: %@\n", PenumbraT(@"Kernel R/W", @"内核 R/W"),
        active ? PenumbraT(@"active", @"已激活") : PenumbraT(@"inactive", @"未激活")];
    if (active) {
        [s appendFormat:@"kernel_base: 0x%llx\n", (unsigned long long)g_kernel_base];
        [s appendFormat:@"kernel_slide: 0x%llx\n", (unsigned long long)g_kernel_slide];
        const char *pn = terminus_backend_profile_name();
        [s appendFormat:@"%@: Terminus (%s)\n", PenumbraT(@"Backend", @"后端"), pn ?: "?"];
    }
    [s appendFormat:@"%@: %@\n", PenumbraT(@"Auto-activate", @"自动激活"),
        [self autoActivate] ? PenumbraT(@"on", @"开") : PenumbraT(@"off", @"关")];
    [s appendString:@"\n"];
    [s appendString:PenumbraT(@"Semi-jailbreak: no SPTM bypass. A restart ends the session and you need to activate again.\n",
                              @"说明：半越狱不绕过 SPTM，重启后失效，需重新激活。\n")];
    return s;
}

+ (NSString *)kernelBaseText {
    if (![self isActivated] || g_kernel_base == 0) return @"—";
    return [NSString stringWithFormat:@"0x%llx", (unsigned long long)g_kernel_base];
}

+ (NSString *)kernelSlideText {
    if (![self isActivated] || g_kernel_slide == 0) return @"—";
    return [NSString stringWithFormat:@"0x%llx", (unsigned long long)g_kernel_slide];
}

+ (void)activateWithProgress:(void (^_Nullable)(NSString *line))progress
                  completion:(void (^)(BOOL ok, NSString *message))completion {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self activateWithProgress:progress completion:completion];
        });
        return;
    }
    if (sPenumbraActivating) {
        if (completion) completion(NO, PenumbraT(@"Activation is already in progress.", @"内核访问正在激活中，请稍候。"));
        return;
    }
    sPenumbraActivating = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        // Completion (and the guard reset) always lands on the main queue.
        void (^finish)(BOOL, NSString *) = ^(BOOL ok, NSString *message) {
            dispatch_async(dispatch_get_main_queue(), ^{
                sPenumbraActivating = NO;
                if (completion) completion(ok, message);
            });
        };
        if (![self isVulnerableIOS]) {
            if (progress) progress([@"[-] " stringByAppendingString:PenumbraT(@"This iOS version is outside 27.0-27.2.1.", @"系统不在 27.0–27.2.1 漏洞窗口内，终止。")]);
            finish(NO, PenumbraT(@"iOS 27.3 and later are not supported.", @"iOS 27.3 及以上已修复 ANE 漏洞，无法激活半越狱。"));
            return;
        }
        if (![self matchedProfile]) {
            if (progress) progress([@"[-] " stringByAppendingString:PenumbraT(@"No profile matches this device and build.", @"未找到当前机型 + build 的精确 profile。")]);
            finish(NO, [NSString stringWithFormat:
                PenumbraT(@"No Terminus profile for %@ / %@.", @"缺少 %@ / %@ 的 Terminus profile，请先补充对应 kernelcache 适配。"),
                [self machineIdentifier], [self osBuild]]);
            return;
        }
        if ([self isActivated]) {
            if (progress) progress([@"[+] " stringByAppendingString:PenumbraT(@"Kernel access is already active.", @"内核 R/W 已处于激活状态。")]);
            finish(YES, [self statusReport]);
            return;
        }

        if (progress) progress([@"[*] " stringByAppendingString:PenumbraT(@"Starting Terminus kernel access...", @"初始化 Terminus ANE 内核读写原语...")]);
        int rc = kexploit_opa334();
        if (rc != 0) {
            if (progress) progress([@"[-] " stringByAppendingString:PenumbraT(@"Kernel initialization failed.", @"内核链初始化失败。")]);
            finish(NO, PenumbraT(@"Terminus initialization failed. Check the log or restart the device.", @"Terminus 初始化失败，请查看日志确认 KASLR / ANE 阶段。"));
            return;
        }
        if (!kexploit_krw_ready()) {
            if (progress) progress([@"[-] " stringByAppendingString:PenumbraT(@"Kernel read/write verification failed.", @"内核 R/W 验证失败。")]);
            finish(NO, PenumbraT(@"Kernel read/write session did not verify.", @"KRW 会话未通过校验。"));
            return;
        }
        if (progress) progress([@"[+] " stringByAppendingString:PenumbraT(@"Kernel access is ready.", @"内核 R/W 已就绪，半越狱激活成功。")]);
        finish(YES, [self statusReport]);
    });
}

+ (void)deactivate {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        kexploit_terminal_cleanup();
        terminus_backend_shutdown();
    });
}

+ (void)applyInjectionWithCompletion:(void (^)(NSString *message))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        if (![self isActivated]) {
            completion([@"[-] " stringByAppendingString:PenumbraT(@"Activate kernel access first.", @"请先激活内核 R/W 再应用注入。")]);
            return;
        }
        settings_run_actions();
        completion([@"[+] " stringByAppendingString:PenumbraT(@"Applied the enabled tweaks.", @"已触发已启用的用户空间注入动作。")]);
    });
}

+ (BOOL)autoActivate {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kPenumbraAutoActivateKey];
}

+ (void)setAutoActivate:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kPenumbraAutoActivateKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end
