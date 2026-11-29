// 物理尺寸（毫米）由官方分辨率和 ppi 换算；top/bottom 是状态栏和底部手势条高度
// 同尺寸的机型各占一行，方便按自己的型号找
// 推荐尺寸以 Pura X View 实测 980x820 为基准推算：宽度让字在各手机上一样大，
// 高度 = 屏幕高 - 状态栏 - 手势条 - 输入法和远程工具栏（约 57mm）
#import <Cocoa/Cocoa.h>

enum { CUT_HOLE, CUT_ISLAND, CUT_NOTCH };

typedef struct {
    const char *group, *name;
    double wmm, hmm, top, bottom;
    int cut, w, h;
    const char *series; // iPhone 按代分组，型号菜单里每代一个子菜单；NULL 表示直接列出
} Model;

extern const Model kModels[];
extern const int kModelCount;
#define NMODEL kModelCount
#define DEFAULT_MODEL 3

// 虚拟屏宽高的总范围和步进（点）。每个设备的范围见 sizeRange
#define WMIN 530
#define WMAX 2560
#define HMIN 500
#define HMAX 2400
#define STEP 10

typedef struct {
    int wmin, wmax, hmin, hmax;
} SizeRange;

static inline int clampInt(int v, int lo, int hi) {
    return v < lo ? lo : v > hi ? hi : v;
}
static inline int clampW(SizeRange r, int w) {
    return clampInt(w, r.wmin, r.wmax);
}
static inline int clampH(SizeRange r, int h) {
    return clampInt(h, r.hmin, r.hmax);
}
// 四舍五入到 STEP 的整数倍
static inline int roundStep(double v) {
    return (int)lround(v / STEP) * STEP;
}

// 电脑模式：用 MacBook 或外接显示器远程控制，画面按那块屏的比例来
BOOL modelIsDesktop(int m);
// 这个设备能调到的宽高范围；m 小于 0 时返回总范围。宽度是推荐宽度的 SIZE_MIN_PCT（电脑 DESK_MIN_PCT）～SIZE_MAX_PCT，
// 但不窄于 WMIN（macOS 要短边至少 525 点才开 2 倍高清，实测见 Snug），不宽于 WMAX；电脑的高是短边，也不低于 WMIN
#define SIZE_MIN_PCT 0.8
// 电脑默认分辨率的字偏小，远程软件不全屏时更小，下限放得更低
#define DESK_MIN_PCT 0.6
#define SIZE_MAX_PCT 1.6
SizeRange sizeRange(int m);
// 手机的推荐宽度（显示大小的 100%）是表里 w 乘这个数（表里的 w、h 是早先给输入法留位置时定的）：
// 画面铺满时字要更大一些。Pura X View 实测 740 合适：980 × 0.755 ≈ 740
#define FULL_SCALE 0.755
// 手机画面在状态栏、手势条之外再让出的高度（毫米）：Pura X View 实测 780 宽时 1170 刚好，按物理尺寸算是 1190，差约 2.1mm
#define FULL_EXTRA_MM 2.1
// 推荐宽度，显示大小的 100%：电脑取表里的 w，手机再乘 FULL_SCALE
int baseW(int m);
// 手机：宽度为 w 时，画面占满状态栏以下、手势条以上整块屏幕的高度
int portraitH(int m, int w);

// 按名称找型号，找不到返回 -1
int modelIndexByName(NSString *n);
// 品牌按 kModels 里出现的顺序排
NSArray<NSString *> *groupNames(void);
int groupOfModel(int m);
int firstModelOfGroup(int g);

// 给人看的名字：表里存的是中文原名（也是设置里存的键），英文界面按 en.lproj 翻译。没有中文的（iPhone 型号）原样显示
NSString *shownText(const char *s);
