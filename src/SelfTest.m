#import "SelfTest.h"
#import "DisplayControl.h"
#import "PhoneModels.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s  %s\n", ok ? "通过" : "失败", what.UTF8String);
    fflush(stdout);
    if (!ok) {
        failures++;
    }
}

static CFAbsoluteTime now(void) {
    return CFAbsoluteTimeGetCurrent();
}

// 每 0.1 秒看一次 cond，成立了（或等满 timeout 秒）就调 then，参数是成没成立
static void waitFor(double timeout, BOOL (^cond)(void), void (^then)(BOOL ok)) {
    CFAbsoluteTime deadline = now() + timeout;
    if (cond() || now() > deadline) {
        then(cond());
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        waitFor(deadline - now(), cond, then);
    });
}

static BOOL mainDisplayIs(size_t w, size_t h) {
    CGDirectDisplayID d = CGMainDisplayID();
    return CGDisplayPixelsWide(d) == w && CGDisplayPixelsHigh(d) == h;
}

static BOOL hasRestoreRecord(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"restorePending"];
}

// 另一个远程模式（比如装好的正式版）开着时，两边会抢同一块虚拟屏，自测结果不可信
static BOOL otherInstanceRunning(void) {
    pid_t me = getpid();
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) {
        if (a.processIdentifier != me && [a.executableURL.lastPathComponent isEqualToString:@"remotemode"]) {
            return YES;
        }
    }
    return NO;
}

static void finish(void) {
    printf("%s\n", failures ? [NSString stringWithFormat:@"自测结果：%d 项失败", failures].UTF8String
                            : "自测结果：全部通过（退出后请确认显示器已恢复）");
    fflush(stdout);
    [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0 inModes:@[ NSRunLoopCommonModes ]];
}

static BOOL ready(void) {
    return displayIsOn() && displayIsMirrored() && !displayIsClosing();
}

static BOOL off(void) {
    return !displayIsOn() && !displayIsClosing();
}

// 每一步等到状态到位再查，不按固定秒数：开启时要等 Crisp 这类工具退出，快慢不定
void selfTestSchedule(AppDelegate *app) {
    if (otherInstanceRunning()) {
        printf("失败  另一个远程模式正在运行，先退出它再自测（make selftest 会自动退出并在测完后重新打开）\n");
        exit(1);
    }
    // 启动前主屏的尺寸，关闭后应该回到这里
    size_t w0 = CGDisplayPixelsWide(CGMainDisplayID());
    size_t h0 = CGDisplayPixelsHigh(CGMainDisplayID());
    __block CFAbsoluteTime t;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{
        int w = app.currentW, h = app.currentH;
        int w2 = w < WMAX ? w + STEP : w - STEP;
        t = now();
        [app setRemoteOn:YES];
        waitFor(15, ^BOOL { return ready(); }, ^(BOOL ok) {
            check(ok, [NSString stringWithFormat:@"点开启后虚拟屏已开启并设好镜像（%.1f 秒）", now() - t]);
            check(mainDisplayIs(w, h), [NSString stringWithFormat:@"主屏是 %d×%d", w, h]);
            check(hasRestoreRecord(), @"恢复标记已写入");
            [app setW:w2 h:h];
            waitFor(6, ^BOOL { return mainDisplayIs(w2, h); }, ^(BOOL ok2) {
                check(ok2, [NSString stringWithFormat:@"调整后主屏是 %d×%d", w2, h]);
                [app setW:w h:h];
                waitFor(6, ^BOOL { return mainDisplayIs(w, h); }, ^(BOOL ok3) {
                    check(ok3, [NSString stringWithFormat:@"调回后主屏是 %d×%d", w, h]);
                    // 比例变了、档位里没有：换一块虚拟屏
                    int h2 = h + 400 <= HMAX ? h + 400 : h - 400;
                    t = now();
                    [app setW:w h:h2];
                    waitFor(10, ^BOOL { return ready() && mainDisplayIs(w, h2); }, ^(BOOL ok6) {
                        check(ok6, [NSString stringWithFormat:@"换比例后主屏是 %d×%d、设好镜像（%.1f 秒）", w, h2, now() - t]);
                        [app setW:w h:h];
                        waitFor(10, ^BOOL { return ready() && mainDisplayIs(w, h); }, ^(BOOL ok7) {
                            check(ok7, [NSString stringWithFormat:@"换回比例后主屏是 %d×%d", w, h]);
                            t = now();
                            [app setRemoteOn:NO];
                            check(displayIsClosing() || off(), @"点关闭后进入正在关闭");
                            waitFor(10, ^BOOL { return off(); }, ^(BOOL ok4) {
                                check(ok4, [NSString stringWithFormat:@"关闭完成（%.1f 秒）", now() - t]);
                                check(mainDisplayIs(w0, h0), [NSString stringWithFormat:@"主屏回到 %zu×%zu", w0, h0]);
                                check(!hasRestoreRecord(), @"恢复标记已清除");
                                t = now();
                                [app setRemoteOn:YES];
                                waitFor(15, ^BOOL { return ready() && mainDisplayIs(w, h); }, ^(BOOL ok5) {
                                    check(ok5, [NSString stringWithFormat:@"再次开启成功（%.1f 秒）", now() - t]);
                                    finish();
                                });
                            });
                        });
                    });
                });
            });
        });
    });
}
