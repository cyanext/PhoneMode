#import "Localize.h"
#import "AppDelegate.h"
#import "DisplayControl.h"
#import "OtherApps.h"
#import "PhoneModels.h"
#import "Rows.h"
#import "ScrollSpeed.h"
#import "Theme.h"
#import "UUWatch.h"
#import "Updater.h"

// 坐标原点在左上角的容器，从上往下排版方便
@interface FlipView : NSView
@end
@implementation FlipView
- (BOOL)isFlipped {
    return YES;
}
@end

@interface AppDelegate ()
@property(strong) NSStatusItem *statusItem;
@property(strong) NSPopover *popover;
@property(strong) FlipView *root, *presetBox;
@property(strong) NSSwitch *power, *followUU;
@property(strong) NSTextField *stateLabel, *sizeLabel, *heightLabel;
@property(strong) NSPopUpButton *modelBtn;
@property(strong) NSTextField *scrollField;
@property(strong) NSSegmentedControl *scrollSeg;
@property(strong) NSSlider *slider;
@property(strong) NSSegmentedControl *heightSeg;
@property(strong) id<NSObject> activity;
@property(strong) id outsideClick; // 面板打开期间监听别的程序里的鼠标按下，用来收起面板
@property(strong) id localWatch, localWatchIn; // UU 断开后等本机有人操作，见 waitForLocalUse
@property(strong) NSArray<PresetRow *> *presetRows;
@property(strong) ClickRow *addRow, *quitRow, *updateRow;
@end

@implementation AppDelegate {
    int _model, _w, _h, _rebuilds;
    // 宽高比（高 ÷ 宽）。拖显示大小时保持不变；选机型、选预设、调画面高度时重算
    double _ratio;
    BOOL _terminating;
    CFAbsoluteTime _rebuildT0, _localWatchFrom;
}

#define PANEL_W 320
#define PAD 16
#define ROW_H 44
#define TITLE_X 52 // 行标题的左边距，图标在它左边
#define SIZE_H 90  // 显示大小这一块：标题行、滑块、两端说明
#define PRESET_H 32

#pragma mark 设置存取

- (int)currentW {
    return _w;
}

- (int)currentH {
    return _h;
}

// 预览模式（截图、改界面时用）读写一份单独的设置，不改正式版的；命令行传的设置照样生效
- (NSUserDefaults *)ud {
    static NSUserDefaults *u;
    if (!u) {
        u = displayIsPreview() ? [[NSUserDefaults alloc] initWithSuiteName:@"local.remotemode.preview"]
                               : NSUserDefaults.standardUserDefaults;
    }
    return u;
}

// 读预设时顺手清洗：设置文件被外部改坏（不是字典、缺名称、尺寸不是数字）的条目直接丢掉，尺寸夹到允许范围
- (NSArray *)presets {
    NSMutableArray *out = [NSMutableArray array];
    for (id d in [self.ud arrayForKey:@"presets"] ?: @[]) {
        if (![d isKindOfClass:NSDictionary.class]) {
            continue;
        }
        id name = d[@"name"], model = d[@"model"], w = d[@"w"], h = d[@"h"];
        if (![name isKindOfClass:NSString.class] || ![name length]) {
            continue;
        }
        if (![w respondsToSelector:@selector(intValue)] || ![h respondsToSelector:@selector(intValue)]) {
            continue;
        }
        model = [model isKindOfClass:NSString.class] ? model : @"";
        SizeRange r = sizeRange(modelIndexByName(model));
        [out addObject:@{
            @"name" : name,
            @"model" : model,
            @"w" : @(clampW(r, [w intValue])),
            @"h" : @(clampH(r, [h intValue]))
        }];
    }
    return out;
}

- (void)setPresets:(NSArray *)a {
    [self.ud setObject:a forKey:@"presets"];
    [self buildPresets];
}

// 设置的格式版本。1.8.1 及以前的设置（尺寸按旧基准、可能是半屏）不再换算，升级后整套用默认值重来；
// 恢复显示器用的标记、菜单栏图标位置这类系统状态不动
#define SETTINGS_VERSION 2

- (void)load {
    if ([self.ud integerForKey:@"settingsVersion"] < SETTINGS_VERSION) {
        for (NSString *k in @[ @"model", @"w", @"h", @"presets", @"full", @"halfRemoved", @"scrollPct", @"followUU", @"lastPhone", @"portrait" ]) {
            [self.ud removeObjectForKey:k];
        }
        [self.ud setInteger:SETTINGS_VERSION forKey:@"settingsVersion"];
    }
    _model = modelIndexByName([self.ud stringForKey:@"model"] ?: @"");
    if (_model < 0) {
        _model = DEFAULT_MODEL;
    }
    _w = (int)[self.ud integerForKey:@"w"] ?: baseW(_model);
    _h = (int)[self.ud integerForKey:@"h"] ?: [self defaultH:_model w:_w];
    _w = clampW(sizeRange(_model), _w);
    _h = clampH(sizeRange(_model), _h);
    _ratio = (double)_h / _w;
}

// 设备宽度为 w 时的推荐高度：手机铺满整块屏，电脑按推荐尺寸等比
- (int)defaultH:(int)m w:(int)w {
    if (!modelIsDesktop(m)) {
        return portraitH(m, w);
    }
    return roundStep((double)w * kModels[m].h / kModels[m].w);
}

- (void)save {
    [self.ud setObject:@(kModels[_model].name) forKey:@"model"];
    [self.ud setInteger:_w forKey:@"w"];
    [self.ud setInteger:_h forKey:@"h"];
}

// 当前尺寸和哪个预设完全一样，没有返回 -1
- (NSInteger)matchingPreset {
    NSArray *ps = self.presets;
    for (NSInteger i = 0; i < (NSInteger)ps.count; i++) {
        NSDictionary *d = ps[i];
        if (modelIndexByName(d[@"model"]) == _model && [d[@"w"] intValue] == _w && [d[@"h"] intValue] == _h) {
            return i;
        }
    }
    return -1;
}

#pragma mark 界面

static NSTextField *label(NSString *s, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:size weight:weight];
    t.textColor = color;
    [t sizeToFit];
    return t;
}

static NSTextField *numLabel(CGFloat width) {
    NSTextField *t = label(@"", 13, NSFontWeightRegular, NSColor.secondaryLabelColor);
    t.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    t.alignment = NSTextAlignmentRight;
    t.frame = NSMakeRect(0, 0, width, 17);
    return t;
}

static void separator(NSView *v, CGFloat y) {
    NSBox *s = [[NSBox alloc] initWithFrame:NSMakeRect(PAD, y, PANEL_W - PAD * 2, 1)];
    s.boxType = NSBoxSeparator;
    [v addSubview:s];
}

// 圆形底上一枚图标，行顶在 y。filled：强调色实心底白图标；否则灰底、和文字同色的图标
static void chip(NSView *v, CGFloat y, NSString *sym, BOOL filled) {
    NSBox *b = [[NSBox alloc] initWithFrame:NSMakeRect(PAD, y + 8, 28, 28)];
    b.boxType = NSBoxCustom;
    b.titlePosition = NSNoTitle;
    b.borderWidth = 0;
    b.cornerRadius = 14;
    b.fillColor = filled ? NSColor.controlAccentColor : ChipFill();
    [v addSubview:b];
    NSImageView *iv = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:sym
                                                                accessibilityDescription:nil]];
    iv.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
    iv.contentTintColor = filled ? NSColor.whiteColor : NSColor.labelColor;
    iv.frame = NSMakeRect(PAD + 3, y + 11, 22, 22);
    [v addSubview:iv];
}

// 一行（行顶在 y、高 ROW_H）的左半边：圆形图标加标题
static NSTextField *rowTitle(NSView *v, CGFloat y, NSString *sym, BOOL filled, NSString *title) {
    chip(v, y, sym, filled);
    NSTextField *t = label(title, 13, NSFontWeightRegular, NSColor.labelColor);
    [t setFrameOrigin:NSMakePoint(TITLE_X, y + floor((ROW_H - t.frame.size.height) / 2))];
    [v addSubview:t];
    return t;
}

// 把控件放到行顶为 y 的那一行右侧，右边留 right 的空
static void placeRight(NSView *v, CGFloat y, NSView *c, CGFloat right) {
    NSSize s = c.frame.size;
    c.frame = NSMakeRect(PANEL_W - PAD - right - s.width, y + floor((ROW_H - s.height) / 2), s.width, s.height);
    [v addSubview:c];
}

- (void)buildPanel {
    FlipView *r = [[FlipView alloc] initWithFrame:NSMakeRect(0, 0, PANEL_W, 100)];
    self.root = r;

    // 标题、状态和总开关
    NSTextField *t = label(L(@"远程模式"), 15, NSFontWeightSemibold, NSColor.labelColor);
    [t setFrameOrigin:NSMakePoint(PAD, 14)];
    [r addSubview:t];
    self.stateLabel = label(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    self.stateLabel.frame = NSMakeRect(PAD, 36, 220, 16);
    [r addSubview:self.stateLabel];
    self.power = [NSSwitch new];
    [self.power sizeToFit];
    [self.power setFrameOrigin:NSMakePoint(PANEL_W - PAD - self.power.frame.size.width,
                                           floor((66 - self.power.frame.size.height) / 2))];
    self.power.target = self;
    self.power.action = @selector(powerClicked:);
    [r addSubview:self.power];
    separator(r, 66);

    // 跟随 UU 远程：UU 连上自动开，断开自动关
    CGFloat y = 72;
    rowTitle(r, y, @"antenna.radiowaves.left.and.right", NO, L(@"跟随 UU 远程"));
    self.followUU = [NSSwitch new];
    self.followUU.controlSize = NSControlSizeSmall;
    [self.followUU sizeToFit];
    self.followUU.state = [self.ud objectForKey:@"followUU"] && ![self.ud boolForKey:@"followUU"] ? NSControlStateValueOff
                                                                                                   : NSControlStateValueOn;
    self.followUU.target = self;
    self.followUU.action = @selector(followClicked:);
    self.followUU.toolTip = L(@"网易 UU 远程连上时自动开启远程画面，断开时自动关闭");
    placeRight(r, y, self.followUU, 0);

    // 设备：手机按品牌、系列分层，电脑排在后面
    y += ROW_H;
    rowTitle(r, y, @"laptopcomputer.and.iphone", NO, L(@"设备"));
    self.modelBtn = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 180, 24) pullsDown:YES];
    self.modelBtn.bordered = NO;
    self.modelBtn.alignment = NSTextAlignmentRight;
    self.modelBtn.menu.delegate = self;
    placeRight(r, y, self.modelBtn, -4);

    FlipView *v = r;
    y += ROW_H;

    // 显示大小：标题行右侧是分辨率和相对机型推荐宽度的比例，下面一整条滑块，两端写方向
    rowTitle(v, y, @"textformat.size", NO, L(@"显示大小"));
    self.sizeLabel = numLabel(150);
    placeRight(v, y, self.sizeLabel, 0);
    self.slider = [NSSlider sliderWithValue:WMIN minValue:WMIN maxValue:WMAX target:self action:@selector(slid:)];
    self.slider.frame = NSMakeRect(PAD - 2, y + 40, PANEL_W - PAD * 2 + 4, 24);
    [v addSubview:self.slider];
    NSTextField *l = label(L(@"更大文本"), 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    [l setFrameOrigin:NSMakePoint(PAD, y + 66)];
    [v addSubview:l];
    NSTextField *m = label(L(@"更多空间"), 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    [m setFrameOrigin:NSMakePoint(PANEL_W - PAD - m.frame.size.width, y + 66)];
    [v addSubview:m];

    // 画面高度：数字加「− | +」，每点一下 ±10
    y += SIZE_H;
    rowTitle(v, y, @"arrow.up.and.down", NO, L(@"画面高度"));
    self.heightSeg = [NSSegmentedControl
        segmentedControlWithImages:@[
            [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:L(@"调矮")],
            [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:L(@"调高")]
        ]
                      trackingMode:NSSegmentSwitchTrackingMomentary
                            target:self
                            action:@selector(stepped:)];
    [self.heightSeg setWidth:30 forSegment:0];
    [self.heightSeg setWidth:30 forSegment:1];
    [self.heightSeg sizeToFit];
    self.heightSeg.toolTip = L(@"只改高度。手机上画面底部被挡住、电脑上远程窗口没全屏时调矮");
    placeRight(v, y, self.heightSeg, -2);
    self.heightLabel = numLabel(60);
    placeRight(v, y, self.heightLabel, self.heightSeg.frame.size.width + 6);

    // 滚动速度：只调 UU 远程发来的滚动，100% 是原速。装了 Mos 这类平滑滚动工具的会被放大，要往低调；没装的嫌慢可以调快
    y += ROW_H;
    rowTitle(v, y, @"scroll", NO, L(@"滚动速度"));
    // 和「画面高度」一样：数字加「− | +」。数字可以直接点进去输入，回车确认；− + 按档位走
    self.scrollSeg = [NSSegmentedControl
        segmentedControlWithImages:@[
            [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:L(@"调慢")],
            [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:L(@"调快")]
        ]
                      trackingMode:NSSegmentSwitchTrackingMomentary
                            target:self
                            action:@selector(scrollStepped:)];
    [self.scrollSeg setWidth:30 forSegment:0];
    [self.scrollSeg setWidth:30 forSegment:1];
    [self.scrollSeg sizeToFit];
    placeRight(v, y, self.scrollSeg, -2);
    NSTextField *pct = label(@"%", 13, NSFontWeightRegular, NSColor.secondaryLabelColor);
    placeRight(v, y, pct, self.scrollSeg.frame.size.width + 6);
    self.scrollField = [NSTextField textFieldWithString:@""];
    self.scrollField.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    self.scrollField.textColor = NSColor.secondaryLabelColor;
    self.scrollField.alignment = NSTextAlignmentRight;
    self.scrollField.bezeled = NO;
    self.scrollField.drawsBackground = NO;
    self.scrollField.focusRingType = NSFocusRingTypeNone;
    self.scrollField.frame = NSMakeRect(0, 0, 44, 17);
    self.scrollField.target = self;
    self.scrollField.action = @selector(scrollTyped:);
    self.scrollField.delegate = self;
    placeRight(v, y, self.scrollField, self.scrollSeg.frame.size.width + 6 + pct.frame.size.width - 3);
    NSString *tip = L(@"调整手机上滑动的滚动速度，100% 是 UU 原速，可以直接输入。只影响 UU 远程，不影响本机鼠标和触控板。第一次调整要在系统设置里允许辅助功能");
    self.scrollField.toolTip = self.scrollSeg.toolTip = tip;

    y += ROW_H + 6;
    separator(v, y);

    // 预设区：标题、各条预设、新建预设、退出。条数会变，放进单独的容器里重排
    self.presetBox = [[FlipView alloc] initWithFrame:NSMakeRect(0, y + 1, PANEL_W, 10)];
    [v addSubview:self.presetBox];

    NSViewController *vc = [NSViewController new];
    vc.view = r;
    self.popover = [NSPopover new];
    self.popover.contentViewController = vc;
    self.popover.behavior = NSPopoverBehaviorTransient;
    self.popover.delegate = self;
    [self buildPresets];
}

// 面板最下面的一行（高 36）：左边小图标和标题，右边灰字
static ClickRow *footRow(NSView *v, CGFloat y, NSString *sym, CGFloat symSize, NSString *title, NSString *detail) {
    ClickRow *row = [[ClickRow alloc] initWithFrame:NSMakeRect(0, y, PANEL_W, 36)];
    NSImageView *iv = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:sym accessibilityDescription:nil]];
    iv.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:symSize weight:NSFontWeightRegular];
    iv.contentTintColor = NSColor.labelColor;
    iv.frame = NSMakeRect(PAD, floor((36 - 18) / 2), 18, 18);
    [row addSubview:iv];
    NSTextField *t = label(title, 13, NSFontWeightRegular, NSColor.labelColor);
    [t setFrameOrigin:NSMakePoint(PAD + 26, floor((36 - t.frame.size.height) / 2))];
    [row addSubview:t];
    NSTextField *d = label(detail, 13, NSFontWeightRegular, NSColor.secondaryLabelColor);
    [d setFrameOrigin:NSMakePoint(PANEL_W - PAD - d.frame.size.width, floor((36 - d.frame.size.height) / 2))];
    [row addSubview:d];
    [v addSubview:row];
    return row;
}

// 重排预设区，面板高度跟着变。预设增删、覆盖时调；改名只改那一行，不重排
- (void)buildPresets {
    FlipView *b = self.presetBox;
    for (NSView *v in [b.subviews copy]) {
        [v removeFromSuperview];
    }
    NSTextField *h = label(L(@"预设"), 12, NSFontWeightMedium, NSColor.secondaryLabelColor);
    [h setFrameOrigin:NSMakePoint(PAD, 10)];
    [b addSubview:h];
    CGFloat y = 30;
    NSArray *ps = self.presets;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)ps.count; i++) {
        PresetRow *r = [[PresetRow alloc] initWithFrame:NSMakeRect(0, y, PANEL_W, PRESET_H)
                                                   name:ps[i][@"name"]
                                                 detail:[NSString stringWithFormat:@"%@ × %@", ps[i][@"w"], ps[i][@"h"]]];
        __weak AppDelegate *me = self;
        r.onPick = ^{
            [me applyPreset:i];
        };
        r.onRename = ^(NSString *name) {
            [me savePreset:i name:name];
        };
        NSMenu *m = [NSMenu new];
        for (NSArray *it in @[ @[ L(@"重命名"), @"renamePreset:" ], @[ L(@"用当前尺寸覆盖"), @"overwritePreset:" ],
                               @[ L(@"删除"), @"deletePreset:" ] ]) {
            NSMenuItem *mi = [m addItemWithTitle:it[0] action:NSSelectorFromString(it[1]) keyEquivalent:@""];
            mi.target = self;
            mi.tag = i;
        }
        r.menu = m;
        r.toolTip = L(@"点一下切换，双击改名，右键可覆盖或删除");
        [b addSubview:r];
        [rows addObject:r];
        y += PRESET_H;
    }
    self.presetRows = rows;

    // 新建预设：当前尺寸已经存过时变淡、点不了
    y -= 4;
    self.addRow = [[ClickRow alloc] initWithFrame:NSMakeRect(0, y, PANEL_W, ROW_H)];
    rowTitle(self.addRow, 0, @"plus", YES, L(@"新建预设"));
    __weak AppDelegate *me = self;
    self.addRow.onClick = ^{
        [me addPreset];
    };
    [b addSubview:self.addRow];
    y += ROW_H + 2;
    separator(b, y);
    // 检查更新：右边写当前版本
    NSString *ver = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
    self.updateRow = footRow(b, y + 2, @"arrow.triangle.2.circlepath", 12, L(@"检查更新"), [@"v" stringByAppendingString:ver]);
    self.updateRow.onClick = ^{
        [me.popover performClose:nil];
        [[Updater shared] checkNow];
    };
    y += 36;
    // 退出：和菜单里的退出一样，左边方框叉图标，右边写快捷键 ⌘Q
    self.quitRow = footRow(b, y + 2, @"xmark.square", 13, L(@"退出"), @"⌘Q");
    self.quitRow.onClick = ^{
        [NSApp terminate:nil];
    };
    y += 42;

    b.frame = NSMakeRect(0, b.frame.origin.y, PANEL_W, y);
    NSRect f = self.root.frame;
    f.size.height = NSMaxY(b.frame);
    self.root.frame = f;
    self.popover.contentSize = f.size;
    [self refresh];
}

// 显示大小能拖到的宽度：比例不变时高度也要在允许范围内
- (void)sliderRange:(double *)lo hi:(double *)hi {
    SizeRange r = sizeRange(_model);
    *lo = MAX(r.wmin, ceil(r.hmin / _ratio));
    *hi = MIN(r.wmax, floor(r.hmax / _ratio));
}

- (void)refresh {
    // 等 Crisp 这类工具退出的那几秒也算「正在开启」
    BOOL waiting = otherAppsQuitting();
    BOOL on = displayIsOn() || waiting, closing = displayIsClosing(), mirrored = displayIsMirrored();
    BOOL ready = on && mirrored && !closing;
    self.power.state = on && !closing ? NSControlStateValueOn : NSControlStateValueOff;
    self.power.enabled = !closing && !waiting && !_terminating;
    NSString *st = closing ? L(@"正在关闭") : !on ? L(@"已关闭") : ready ? L(@"已开启") : L(@"正在开启");
    self.stateLabel.stringValue = ready ? [NSString stringWithFormat:@"%@ · %d × %d", st, _w, _h] : st;
    self.stateLabel.textColor = ready ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    self.statusItem.button.image = statusImage(on);

    [self.modelBtn.menu removeAllItems];
    [self.modelBtn addItemWithTitle:shownText(kModels[_model].name)];
    [self.modelBtn sizeToFit];
    NSRect f = self.modelBtn.frame;
    CGFloat w = MIN(f.size.width, PANEL_W - TITLE_X - 70);
    self.modelBtn.frame = NSMakeRect(PANEL_W - PAD + 4 - w, f.origin.y, w, f.size.height);

    // 比例：相对机型推荐宽度，越大一屏放的内容越多
    self.sizeLabel.stringValue =
        [NSString stringWithFormat:@"%d × %d · %ld%%", _w, _h, lround(_w * 100.0 / baseW(_model))];
    double lo, hi;
    [self sliderRange:&lo hi:&hi];
    self.slider.minValue = lo;
    self.slider.maxValue = hi;
    // 刻度每 10% 一格，能看出 100% 在哪
    self.slider.numberOfTickMarks = (int)lround((hi - lo) / (baseW(_model) * 0.1)) + 1;
    self.slider.doubleValue = _w;
    self.heightLabel.stringValue = [NSString stringWithFormat:@"%d", _h];
    if (self.scrollField.currentEditor == nil) {
        self.scrollField.stringValue = [NSString stringWithFormat:@"%ld", (long)[self scrollPct]];
    }

    NSInteger match = [self matchingPreset];
    for (NSUInteger i = 0; i < self.presetRows.count; i++) {
        self.presetRows[i].checked = (NSInteger)i == match;
    }
    self.addRow.enabled = match < 0;
}

// 滚动速度百分比，没设过是 100
#define SCROLL_MIN 5
#define SCROLL_MAX 300
- (NSInteger)scrollPct {
    NSInteger p = [self.ud integerForKey:@"scrollPct"];
    return p >= SCROLL_MIN && p <= SCROLL_MAX ? p : 100;
}

- (void)setScrollPct:(NSInteger)p {
    p = MAX(SCROLL_MIN, MIN(SCROLL_MAX, p));
    [self.ud setInteger:p forKey:@"scrollPct"];
    self.scrollField.stringValue = [NSString stringWithFormat:@"%ld", (long)p];
    if (!scrollSpeedSet(p / 100.0)) {
        // 还没授权：收起面板，让系统的授权提示露出来。授权后自动生效
        [self.popover performClose:nil];
    }
}

// − + 每次 5%。自己输入的不是 5 的倍数时，先走到相邻的 5 的倍数
#define SCROLL_STEP 5
- (void)scrollStepped:(NSSegmentedControl *)s {
    NSInteger cur = [self scrollPct];
    NSInteger next = s.selectedSegment == 1 ? (cur / SCROLL_STEP + 1) * SCROLL_STEP
                                            : ((cur + SCROLL_STEP - 1) / SCROLL_STEP - 1) * SCROLL_STEP;
    [self.root.window makeFirstResponder:nil];
    [self setScrollPct:next];
}

// 输入完回车，或点到别处结束输入：认数字，夹到 SCROLL_MIN～SCROLL_MAX；不是数字就还原
- (void)scrollTyped:(NSTextField *)f {
    NSInteger p = f.integerValue;
    if (p <= 0) {
        f.stringValue = [NSString stringWithFormat:@"%ld", (long)[self scrollPct]];
        return;
    }
    if (p != [self scrollPct]) {
        [self setScrollPct:p];
    } else {
        f.stringValue = [NSString stringWithFormat:@"%ld", (long)p];
    }
}

- (void)controlTextDidEndEditing:(NSNotification *)n {
    if (n.object == self.scrollField) {
        [self scrollTyped:self.scrollField];
    }
}

#pragma mark 机型菜单

// 机型项右侧带推荐尺寸
- (void)addModel:(int)i to:(NSMenu *)m {
    NSMenuItem *it = [m addItemWithTitle:shownText(kModels[i].name) action:@selector(pickModel:) keyEquivalent:@""];
    it.target = self;
    it.tag = i;
    it.state = i == _model ? NSControlStateValueOn : NSControlStateValueOff;
    NSFont *f = [NSFont menuFontOfSize:0];
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.tabStops = @[ [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight location:220 options:@{}] ];
    NSMutableAttributedString *as =
        [[NSMutableAttributedString alloc] initWithString:it.title
                                               attributes:@{NSFontAttributeName : f, NSParagraphStyleAttributeName : ps}];
    [as appendAttributedString:[[NSAttributedString alloc]
                                   initWithString:[NSString stringWithFormat:@"\t%d × %d", baseW(i), [self defaultH:i w:baseW(i)]]
                                       attributes:@{
                                           NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:f.pointSize - 1
                                                                                                 weight:NSFontWeightRegular],
                                           NSForegroundColorAttributeName : NSColor.secondaryLabelColor,
                                           NSParagraphStyleAttributeName : ps
                                       }]];
    it.attributedTitle = as;
}

// 点开设备菜单时现搭：第一项是按钮标题，然后每个品牌一个子菜单，有系列的（iPhone 按代）再分一层。手机和电脑之间加分隔线
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    [menu addItemWithTitle:shownText(kModels[_model].name) action:nil keyEquivalent:@""];
    BOOL sawDesktop = NO;
    for (NSString *g in groupNames()) {
        int first = firstModelOfGroup((int)[groupNames() indexOfObject:g]);
        if (modelIsDesktop(first) && !sawDesktop) {
            sawDesktop = YES;
            [menu addItem:[NSMenuItem separatorItem]];
        }
        NSMenu *gm = [NSMenu new];
        NSMenu *sub = nil;
        for (int i = 0; i < NMODEL; i++) {
            if (![g isEqualToString:@(kModels[i].group)]) {
                continue;
            }
            if (!kModels[i].series) {
                [self addModel:i to:gm];
                continue;
            }
            if (i == 0 || !kModels[i - 1].series || strcmp(kModels[i - 1].series, kModels[i].series) != 0) {
                sub = [NSMenu new];
                NSMenuItem *si = [gm addItemWithTitle:shownText(kModels[i].series) action:nil keyEquivalent:@""];
                si.submenu = sub;
                BOOL cur = kModels[_model].series && strcmp(kModels[_model].series, kModels[i].series) == 0;
                si.state = cur ? NSControlStateValueOn : NSControlStateValueOff;
            }
            [self addModel:i to:sub];
        }
        NSMenuItem *gi = [menu addItemWithTitle:NSLocalizedString(g, nil) action:nil keyEquivalent:@""];
        gi.submenu = gm;
        gi.state = [g isEqualToString:@(kModels[_model].group)] ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (void)menuDidClose:(NSMenu *)menu {
    [self refresh];
}

#pragma mark 操作

- (void)setW:(int)w h:(int)h {
    [self showW:w h:h];
    [self scheduleApply:0.25];
}

// 只改数值和界面，不碰虚拟屏（拖滑块的过程中用）
- (void)showW:(int)w h:(int)h {
    _w = clampW(sizeRange(_model), w);
    _h = clampH(sizeRange(_model), h);
    [self refresh];
}

// 每换一次分辨率，系统要重新配置虚拟屏和镜像它的物理屏，连着换会排队，
// 所以两次之间至少隔 APPLY_GAP 秒；期间再有改动只记最后一次
#define APPLY_GAP 1.5
static CFAbsoluteTime lastApply;

- (void)scheduleApply:(double)delay {
    double wait = MAX(delay, lastApply + APPLY_GAP - CFAbsoluteTimeGetCurrent());
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyNow) object:nil];
    [self performSelector:@selector(applyNow) withObject:nil afterDelay:wait];
}

- (void)applyNow {
    if (displayIsOn() && !displayIsClosing()) {
        lastApply = CFAbsoluteTimeGetCurrent();
    }
    displayResize(_w, _h, sizeRange(_model));
    [self save];
}

// 换一整套尺寸（设备、预设）：比例跟着换。手机和电脑之间切换也只是换档位，虚拟屏不重建
- (void)useModel:(int)m w:(int)w h:(int)h {
    _model = m;
    SizeRange r = sizeRange(m);
    _ratio = (double)clampH(r, h) / clampW(r, w);
    [self setW:w h:h];
}

// 显示大小：宽度按 10 取整，高度按比例算。拖动中只更新数字，松手才应用
- (void)slid:(NSSlider *)s {
    int w = roundStep(s.doubleValue);
    double lo, hi;
    [self sliderRange:&lo hi:&hi];
    w = (int)MAX(lo, MIN(hi, w));
    // 鼠标键还按着就是在拖。不看事件类型：新系统的滑块拖动时事件类型不一定是拖动
    BOOL dragging = (NSEvent.pressedMouseButtons & 1) != 0;
    if (w != _w) {
        [self showW:w h:(int)lround(w * _ratio)];
    }
    if (!dragging) {
        [self scheduleApply:0];
    }
}

// 画面高度：点 − 或 + 每次 ±10，宽度不动
- (void)stepped:(NSSegmentedControl *)s {
    int d = s.selectedSegment == 0 ? -1 : 1;
    int h = clampH(sizeRange(_model), _h + d * STEP);
    _ratio = (double)h / _w;
    [self setW:_w h:h];
}

- (void)pickModel:(NSMenuItem *)it {
    if (it.tag < 0 || it.tag >= NMODEL) {
        return;
    }
    int m = (int)it.tag;
    [self useModel:m w:baseW(m) h:[self defaultH:m w:baseW(m)]];
}

- (void)applyPreset:(NSInteger)i {
    NSArray *ps = self.presets;
    if (i >= (NSInteger)ps.count) {
        return;
    }
    NSDictionary *d = ps[i];
    int mi = modelIndexByName(d[@"model"]);
    [self useModel:mi >= 0 ? mi : _model w:[d[@"w"] intValue] h:[d[@"h"] intValue]];
}

// 新建预设：名字先填机型加尺寸，随即进入改名，直接打字替换，回车确认
- (void)addPreset {
    if ([self matchingPreset] >= 0) {
        return;
    }
    NSMutableArray *ps = [self.presets mutableCopy];
    [ps addObject:@{
        @"name" : [NSString stringWithFormat:@"%@ %d×%d", shownText(kModels[_model].name), _w, _h],
        @"model" : @(kModels[_model].name),
        @"w" : @(_w),
        @"h" : @(_h)
    }];
    [self setPresets:ps];
    [self.presetRows.lastObject beginRename];
}

// 改第 i 条预设：change 返回 NO 表示不用存。rebuild：要不要重排预设区（改名时那一行已经自己显示新名字，不重排）
- (void)editPreset:(NSInteger)i rebuild:(BOOL)rebuild change:(BOOL (^)(NSMutableArray *ps))change {
    NSMutableArray *ps = [self.presets mutableCopy];
    if (i < 0 || i >= (NSInteger)ps.count || !change(ps)) {
        return;
    }
    if (rebuild) {
        [self setPresets:ps];
    } else {
        [self.ud setObject:ps forKey:@"presets"];
    }
}

- (void)savePreset:(NSInteger)i name:(NSString *)name {
    [self editPreset:i
             rebuild:NO
              change:^BOOL(NSMutableArray *ps) {
                  NSMutableDictionary *d = [ps[i] mutableCopy];
                  d[@"name"] = name;
                  ps[i] = d;
                  return YES;
              }];
}

- (void)renamePreset:(NSMenuItem *)it {
    if (it.tag < (NSInteger)self.presetRows.count) {
        [self.presetRows[it.tag] beginRename];
    }
}

// 面板收起前结束正在进行的改名，名字才存得下来
- (void)popoverWillClose:(NSNotification *)n {
    // 鼠标停在某一行上就收起面板时，系统不会再发移出事件，下次打开还是高亮的：这里统一清掉
    for (PresetRow *r in self.presetRows) {
        [r clearHover];
    }
    [self.addRow clearHover];
    [self.updateRow clearHover];
    [self.quitRow clearHover];
    [self.root.window makeFirstResponder:nil];
}

- (void)overwritePreset:(NSMenuItem *)it {
    [self editPreset:it.tag
             rebuild:YES
              change:^BOOL(NSMutableArray *ps) {
                  NSMutableDictionary *d = [ps[it.tag] mutableCopy];
                  d[@"model"] = @(kModels[self->_model].name);
                  d[@"w"] = @(self->_w);
                  d[@"h"] = @(self->_h);
                  ps[it.tag] = d;
                  return YES;
              }];
}

- (void)deletePreset:(NSMenuItem *)it {
    [self editPreset:it.tag
             rebuild:YES
              change:^BOOL(NSMutableArray *ps) {
                  [ps removeObjectAtIndex:it.tag];
                  return YES;
              }];
}

#pragma mark 开关

// 开或关远程画面。关闭是异步的，期间开关不可用
- (void)setRemoteOn:(BOOL)on {
    if (displayIsClosing() || otherAppsQuitting() || _terminating) {
        return;
    }
    if (on) {
        otherAppsQuitThen(^{
            [self turnOn];
        });
    } else {
        displayOff(^{
            otherAppsRelaunch();
            [self refresh];
            [[Updater shared] installPendingIfReady]; // 远程画面开着时下好的更新，关掉后装
        });
    }
    [self refresh];
}

// 其他虚拟屏工具让开之后才建虚拟屏。等的期间用户要退出程序，就不建了，把它们打开后放行退出
- (void)turnOn {
    if (_terminating) {
        otherAppsRelaunch();
        [NSApp replyToApplicationShouldTerminate:YES];
        return;
    }
    if (!displayOn(_w, _h, sizeRange(_model))) {
        otherAppsRelaunch();
        NSAlert *a = [NSAlert new];
        a.messageText = L(@"虚拟屏创建失败");
        a.informativeText = L(@"需要 macOS 12 或更新的版本。");
        [a runModal];
    }
    [self refresh];
}

- (void)powerClicked:(NSSwitch *)s {
    [self stopWaitingForLocalUse];
    [self setRemoteOn:s.state == NSControlStateValueOn];
}

- (void)followClicked:(NSSwitch *)s {
    [self.ud setBool:s.state == NSControlStateValueOn forKey:@"followUU"];
}

// UU 连上、断开的那一刻才动作：连着时手动关掉远程画面，不会被打开回来。
// 断开时不马上关：下一次多半还是 UU 连进来，留着远程画面就不用再切一次。等本机有人动鼠标、按键盘才关
- (void)uuChanged:(BOOL)connected {
    if (self.followUU.state != NSControlStateValueOn || displayIsPreview()) {
        return;
    }
    BOOL on = displayIsOn() || otherAppsQuitting();
    if (connected) {
        [self stopWaitingForLocalUse];
        if (!on) {
            [self setRemoteOn:YES];
        }
    } else if (on) {
        [self waitForLocalUse];
    }
}

// 本机的操作：鼠标、触控板、键盘发出的事件。UU 远程发来的事件来源进程是 UURemoteServer，不算；
// 屏幕重新配置时系统挪指针产生的移动没有位移，也不算
static BOOL fromLocalUser(NSEvent *e) {
    if (e.type == NSEventTypeMouseMoved && e.deltaX == 0 && e.deltaY == 0) {
        return NO;
    }
    pid_t pid = (pid_t)CGEventGetIntegerValueField(e.CGEvent, kCGEventSourceUnixProcessID);
    NSRunningApplication *a = pid > 0 ? [NSRunningApplication runningApplicationWithProcessIdentifier:pid] : nil;
    NSString *name = a.executableURL.lastPathComponent ?: @"";
    return ![name hasPrefix:@"UURemote"];
}

// 等本机有人操作，有就关掉远程画面、恢复分辨率。按键要有辅助功能权限才收得到，没有时只看鼠标
- (void)waitForLocalUse {
    if (self.localWatch) {
        return;
    }
    // 刚断开的一小会儿不算：UU 断开时会把它临时改过的分辨率改回来，屏幕重新配置会带出一些事件
    _localWatchFrom = CFAbsoluteTimeGetCurrent() + 2;
    NSEventMask mask = NSEventMaskMouseMoved | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                       NSEventMaskScrollWheel | NSEventMaskKeyDown;
    __weak AppDelegate *me = self;
    void (^seen)(NSEvent *) = ^(NSEvent *e) {
        if (fromLocalUser(e)) {
            [me localUseSeen];
        }
    };
    self.localWatch = [NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:seen];
    // 锁屏时收不到鼠标键盘事件：本机解锁也算有人来了（UU 远程解锁时它已经连着，不在等待中）
    [NSDistributedNotificationCenter.defaultCenter addObserver:self
                                                      selector:@selector(screenUnlocked:)
                                                          name:@"com.apple.screenIsUnlocked"
                                                        object:nil];
    self.localWatchIn = [NSEvent addLocalMonitorForEventsMatchingMask:mask
                                                              handler:^NSEvent *(NSEvent *e) {
                                                                  seen(e);
                                                                  return e;
                                                              }];
}

- (void)screenUnlocked:(NSNotification *)n {
    [self localUseSeen];
}

- (void)stopWaitingForLocalUse {
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self name:@"com.apple.screenIsUnlocked" object:nil];
    if (self.localWatch) {
        [NSEvent removeMonitor:self.localWatch];
        self.localWatch = nil;
    }
    if (self.localWatchIn) {
        [NSEvent removeMonitor:self.localWatchIn];
        self.localWatchIn = nil;
    }
}

- (void)localUseSeen {
    if (!self.localWatch || CFAbsoluteTimeGetCurrent() < _localWatchFrom) {
        return;
    }
    [self stopWaitingForLocalUse];
    if (displayIsOn() && !displayIsClosing()) {
        [self setRemoteOn:NO];
    }
}

// 显示器那边有变化：镜像设好了，或者虚拟屏被系统回收了。回收后按当前尺寸自动重建，一分钟内最多三次，免得反复失败时闪个不停
- (void)displayEvent:(BOOL)lost {
    if (lost && !_terminating) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - _rebuildT0 > 60) {
            _rebuildT0 = now;
            _rebuilds = 0;
        }
        if (++_rebuilds > 3 || !displayOn(_w, _h, sizeRange(_model))) {
            displayAbandon();
        }
    }
    // 虚拟屏放弃重建，或者排列一直被改掉而自动关闭了：远程画面已经关掉，把让出来的工具打开
    if (!displayIsOn() && !displayIsClosing() && !otherAppsQuitting() && !_terminating) {
        otherAppsRelaunch();
        [[Updater shared] installPendingIfReady];
    }
    [self refresh];
}

- (void)didWake:(NSNotification *)n {
    displayScheduleVerify();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        displayScheduleVerify();
    });
}

#pragma mark 应用生命周期

// 菜单栏图标：圆角方块里一道折线，模板图跟随菜单栏深浅色。关闭时方块是空心的，开启时是实心的、折线镂空
static NSImage *statusImage(BOOL on) {
    NSImage *im = [NSImage imageWithSize:NSMakeSize(18, 18)
                                 flipped:NO
                          drawingHandler:^BOOL(NSRect r) {
                              NSBezierPath *p = [NSBezierPath bezierPath];
                              // 整体比画布中线低 0.75：和 PicBox 菜单栏图标的视觉重心对齐
                              [p moveToPoint:NSMakePoint(4.5, 7)];
                              [p lineToPoint:NSMakePoint(8, 10.5)];
                              [p lineToPoint:NSMakePoint(10, 6.5)];
                              [p lineToPoint:NSMakePoint(13.5, 10)];
                              p.lineWidth = 1.8;
                              p.lineCapStyle = NSLineCapStyleRound;
                              p.lineJoinStyle = NSLineJoinStyleRound;
                              [NSColor.blackColor set];
                              if (on) {
                                  [RR(NSMakeRect(1, 1.25, 16, 14), 4) fill];
                                  [NSGraphicsContext.currentContext setCompositingOperation:NSCompositingOperationClear];
                              } else {
                                  // 方框线宽 1.5，和 PicBox 菜单栏图标的线条轻重对齐
                                  NSBezierPath *box = RR(NSMakeRect(1.5, 1.75, 15, 13), 3.5);
                                  box.lineWidth = 1.5;
                                  [box stroke];
                              }
                              [p stroke];
                              return YES;
                          }];
    im.template = YES;
    return im;
}

- (void)togglePanel:(id)sender {
    if (self.popover.shown) {
        [self.popover performClose:nil];
        return;
    }
    [self refresh];
    [NSApp activateIgnoringOtherApps:YES];
    [self.popover showRelativeToRect:self.statusItem.button.bounds
                              ofView:self.statusItem.button
                       preferredEdge:NSRectEdgeMinY];
    // 面板设的是点外面自动收起，但系统只在本程序处于激活状态时才管；新版 macOS 不一定让菜单栏程序激活，
    // 点桌面、别的窗口、别的菜单栏图标时面板就不收。自己监听：别的程序里一有鼠标按下就收起
    if (!self.outsideClick) {
        __weak AppDelegate *me = self;
        self.outsideClick = [NSEvent
            addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown
                                          handler:^(NSEvent *e) {
                                              [me.popover performClose:nil];
                                          }];
    }
}

// 分辨率变了，面板还按旧屏幕的位置摆着，会被截掉一截。屏幕连着变几次，停下来后贴着菜单栏图标重新摆一次
- (void)screensChanged:(NSNotification *)n {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(repositionPanel) object:nil];
    [self performSelector:@selector(repositionPanel) withObject:nil afterDelay:0.3];
}

- (void)repositionPanel {
    if (self.popover.shown) {
        [self.popover showRelativeToRect:self.statusItem.button.bounds
                                  ofView:self.statusItem.button
                           preferredEdge:NSRectEdgeMinY];
    }
}

- (void)savePanelShot:(NSString *)path {
    [self refresh];
    NSView *v = self.popover.contentViewController.view;
    // 不在屏幕上的视图要放进一个窗口里才按外观画背景和控件
    NSWindow *w = [[NSWindow alloc] initWithContentRect:v.bounds styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    w.appearance = NSApp.appearance;
    w.backgroundColor = NSColor.windowBackgroundColor;
    w.contentView = v;
    [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [w.contentView cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

- (void)popoverDidClose:(NSNotification *)n {
    if (self.outsideClick) {
        [NSEvent removeMonitor:self.outsideClick];
        self.outsideClick = nil;
    }
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    // 隐藏的主菜单，只放一个退出：面板打开时按 ⌘Q 能退出（面板上的退出行写着 ⌘Q）
    NSMenu *mainMenu = [NSMenu new];
    NSMenu *appMenu = [NSMenu new];
    [appMenu addItemWithTitle:L(@"退出") action:@selector(terminate:) keyEquivalent:@"q"];
    [mainMenu addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = appMenu;
    NSApp.mainMenu = mainMenu;
    [self load];
    scrollSpeedSet([self scrollPct] / 100.0);
    // 菜单栏图标默认放在控制中心左边紧挨着：远程画面窄，排在后面的图标会被挤掉看不见。
    // 数值是离屏幕右边的距离，越小越靠右；用户按住 ⌘ 拖过之后系统会改写它，这里只在没有时写
    NSString *pos = @"NSStatusItem Preferred Position Item-0";
    if (![self.ud objectForKey:pos]) {
        [self.ud setDouble:200 forKey:pos];
    }
    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.statusItem.button.toolTip = L(@"远程模式");
    self.statusItem.button.target = self;
    self.statusItem.button.action = @selector(togglePanel:);
    [self buildPanel];
    // 不让系统对本程序做 App Nap：被降频的话定时器会晚很多，关闭时等虚拟屏下线靠定时器
    self.activity = [[NSProcessInfo processInfo] beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                                   reason:@"控制虚拟显示器"];
    __weak AppDelegate *me = self;
    displaySetEventHandler(^(BOOL lost) {
        [me displayEvent:lost];
    });
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(screensChanged:)
                                               name:NSApplicationDidChangeScreenParametersNotification
                                             object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(didWake:)
                                                               name:NSWorkspaceDidWakeNotification
                                                             object:nil];
    // 检查更新：远程画面开着、正在关闭、等别的工具退出时都先不装
    [Updater shared].canInstallNow = ^BOOL {
        return !displayIsOn() && !displayIsClosing() && !otherAppsQuitting() && !displayIsPreview();
    };
    if (!displayIsPreview()) {
        [[Updater shared] startWithRepo:@"cyanext/PhoneMode"];
    }
    // 打开时不自动开远程画面。上次被强杀或崩溃时物理屏没恢复、让出来的工具也没打开：这里补上
    displayRecoverFromCrash();
    otherAppsRelaunch();
    endEditingOnOutsideClick();
    uuWatchStart(^(BOOL connected) {
        [me uuChanged:connected];
    });
    [self refresh];
    // 打开时弹出面板，让人知道它在菜单栏
    dispatch_async(dispatch_get_main_queue(), ^{
        [self togglePanel:nil];
    });
}

// 退出前先把显示器恢复好：恢复是异步的，这里先答复「稍后」，恢复完成再放行
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)s {
    [self save];
    if (_terminating) {
        return NSTerminateLater;
    }
    // 正在等其他工具退出：等它们退完，由 turnOn 把它们打开后放行
    if (otherAppsQuitting()) {
        _terminating = YES;
        [self refresh];
        return NSTerminateLater;
    }
    if (!displayIsOn() && !displayIsClosing()) {
        otherAppsRelaunch();
        return NSTerminateNow;
    }
    _terminating = YES;
    displayOff(^{
        otherAppsRelaunch();
        [NSApp replyToApplicationShouldTerminate:YES];
    });
    [self refresh];
    return NSTerminateLater;
}

// 已经在运行时再次打开（比如在访达里双击）：弹出面板
- (BOOL)applicationShouldHandleReopen:(NSApplication *)s hasVisibleWindows:(BOOL)f {
    if (!self.popover.shown) {
        [self togglePanel:nil];
    }
    return NO;
}

- (void)applicationWillTerminate:(NSNotification *)n {
    [self save];
    displayOffSync();
    otherAppsRelaunch();
}

@end
