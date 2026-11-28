#import "UUWatch.h"

#define POLL 0.5      // 检查间隔（秒）
#define GONE_POLLS 8 // 读不到推流日志时的兜底：提示框连续消失这么多次才算断开（开启远程画面、调尺寸时屏幕重新配置，提示框可能一闪而过）
// 推流日志也说没在推时，断开只等这么久（秒）。屏幕重新配置时 UU 会停流再开，中间约 0.8 秒（实测）
#define GONE_FAST 1.5
// 屏幕刚重新配置过的这几秒里不走快速判断
#define RECONFIG_GRACE 3.0

static BOOL overlayShown(void) {
    NSArray *ws = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *w in ws) {
        NSString *owner = w[(id)kCGWindowOwnerName];
        if ([owner hasPrefix:@"UURemote"] && [w[(id)kCGWindowLayer] intValue] >= CGShieldingWindowLevel() - 1) {
            return YES;
        }
    }
    return NO;
}

#pragma mark 推流日志

// UURemoteServer 用系统的屏幕录制推画面，开始、停止、释放每一路流都会写一行日志（带这路流的地址）。
// 起一个 log stream 子进程实时读这几行，记下正在推的流。这些日志不落盘，只能实时读：
// 程序中途打开时不知道之前开着哪些流，所以这里只用来加快「断开」的判断，「连上」照旧看提示框
static NSMutableSet<NSString *> *streams; // 正在推的流的地址
static BOOL streamsKnown;                 // 读日志的子进程在跑，而且见过至少一次开始推流
static CFAbsoluteTime lastStreamAt;       // 最近一次还有流在推的时刻
static CFAbsoluteTime lastReconfigAt;     // 最近一次屏幕重新配置的时刻
static NSTask *logTask;

static void handleLine(NSString *line) {
    NSRange r = [line rangeOfString:@" 0x"];
    if (r.location == NSNotFound) {
        return;
    }
    NSScanner *sc = [NSScanner scannerWithString:[line substringFromIndex:r.location + 1]];
    NSString *addr = nil;
    [sc scanUpToCharactersFromSet:NSCharacterSet.whitespaceCharacterSet intoString:&addr];
    if (!addr.length) {
        return;
    }
    if ([line containsString:@"startCaptureWithCompletionHandler:]"]) {
        [streams addObject:addr];
        streamsKnown = YES;
    } else if ([line containsString:@"stopCaptureWithCompletionHandler:]"] || [line containsString:@"SCStream dealloc]"]) {
        [streams removeObject:addr];
    }
    if (streams.count) {
        lastStreamAt = CFAbsoluteTimeGetCurrent();
    }
}

static void startLogStream(void) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/log"];
    NSString *predicate = @"process == \"UURemoteServer\" AND (eventMessage CONTAINS \"startCaptureWithCompletionHandler:]\" OR "
                          @"eventMessage CONTAINS \"stopCaptureWithCompletionHandler:]\" OR eventMessage CONTAINS \"SCStream dealloc]\")";
    t.arguments = @[ @"stream", @"--style", @"compact", @"--predicate", predicate ];
    NSPipe *out = [NSPipe pipe];
    t.standardOutput = out;
    t.standardError = [NSFileHandle fileHandleWithNullDevice];
    __block NSMutableString *buf = [NSMutableString string];
    out.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *d = h.availableData;
        if (!d.length) {
            h.readabilityHandler = nil;
            return;
        }
        NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            [buf appendString:s];
            NSArray *lines = [buf componentsSeparatedByString:@"\n"];
            [buf setString:lines.lastObject];
            for (NSUInteger i = 0; i + 1 < lines.count; i++) {
                handleLine(lines[i]);
            }
        });
    };
    // 子进程退出（被系统杀掉等）：作废推流状态，10 秒后重开
    t.terminationHandler = ^(NSTask *task) {
        dispatch_async(dispatch_get_main_queue(), ^{
            streamsKnown = NO;
            [streams removeAllObjects];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                startLogStream();
            });
        });
    };
    if ([t launchAndReturnError:nil]) {
        logTask = t;
    }
}

static void reconfigured(CGDirectDisplayID d, CGDisplayChangeSummaryFlags f, void *u) {
    lastReconfigAt = CFAbsoluteTimeGetCurrent();
}

#pragma mark 判断

void uuWatchStart(void (^changed)(BOOL connected)) {
    static NSTimer *timer;
    static BOOL connected;
    static int gone;
    if (!streams) {
        streams = [NSMutableSet set];
        CGDisplayRegisterReconfigurationCallback(reconfigured, NULL);
        startLogStream();
        // 退出时把读日志的子进程一起关掉
        [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillTerminateNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *n) {
                                                          logTask.terminationHandler = nil;
                                                          [logTask terminate];
                                                      }];
    }
    [timer invalidate];
    void (^cb)(BOOL) = [changed copy];
    timer = [NSTimer scheduledTimerWithTimeInterval:POLL
                                            repeats:YES
                                              block:^(NSTimer *t) {
                                                  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
                                                  BOOL shown = overlayShown();
                                                  gone = shown ? 0 : gone + 1;
                                                  // 提示框不在、推流也停了 GONE_FAST 秒，而且不是屏幕刚重新配置：马上算断开
                                                  BOOL fastGone = streamsKnown && !streams.count && gone * POLL >= GONE_FAST &&
                                                                  now - lastStreamAt >= GONE_FAST &&
                                                                  now - lastReconfigAt >= RECONFIG_GRACE;
                                                  BOOL on = shown || (connected && gone < GONE_POLLS && !fastGone);
                                                  if (on != connected) {
                                                      connected = on;
                                                      cb(on);
                                                  }
                                              }];
    timer.tolerance = 0.3;
}
