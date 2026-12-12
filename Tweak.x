#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <math.h>
#import <CoreText/CoreText.h>
#include <execinfo.h>
#include <signal.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <dlfcn.h>
#import <objc/message.h>
#include <notify.h>
#include <os/lock.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach/mach.h>
#include <mach-o/loader.h>
#include <CommonCrypto/CommonDigest.h>
#if defined(__arm64e__) && __has_include(<ptrauth.h>)
#include <ptrauth.h>
#endif
#if __has_include(<substrate.h>)
#import <substrate.h>
#endif

typedef NS_ENUM(int, AACCat) { AACFill = 0, AACText = 0, AACIcon = 0, AACCount = 1 };

static NSString *const kMasterKey  = @"AccentColorAll_Enabled";
static NSString *const kHexKey     = @"AccentColorAll_Hex";
static NSString *const kDefaultHex = @"B8A8FF";
static NSString *const kCrashKey   = @"AccentColorAll_LastCrash";
static NSString *const kKbBarKey   = @"AccentColorAll_KbShortcuts";
static NSString *const kKbTopKey   = @"AccentColorAll_KbTopMode";
static NSString *const kKeepAliveKey = @"AccentColorAll_KeepAlive";
static NSString *const kClipKey      = @"AccentColorAll_Clipboard";
static NSString *const kCopyLogKey   = @"AccentColorAll_CopyLog";
static NSString *const kClipAutoKey  = @"AccentColorAll_ClipAutoPaste";
static NSString *const kClipImgKey   = @"AccentColorAll_ClipImages";
static NSString *const kBgDeclareKey = @"AccentColorAll_BgDeclare";
static NSString *const kHideSBKey    = @"AccentColorAll_HideStatusBar";
static NSString *const kHideHomeKey  = @"AccentColorAll_HideHomeBar";
static NSString *const kFontOnKey    = @"AccentColorAll_FontEnabled";
static NSString *const kFontFileKey  = @"AccentColorAll_FontFile";
static NSString *const kFontScaleKey = @"AccentColorAll_FontScale";
static NSString *const kFontPSKey    = @"AccentColorAll_FontPS";
static NSString *const kTouchOnKey      = @"AccentColorAll_TouchOn";
static NSString *const kTouchRecKey     = @"AccentColorAll_TouchRecOnly";
static NSString *const kTouchSizeKey    = @"AccentColorAll_TouchSize";
static NSString *const kTouchBorderWKey = @"AccentColorAll_TouchBorderWidth";
static NSString *const kTouchCornerKey  = @"AccentColorAll_TouchCorner";
static NSString *const kTouchDurKey     = @"AccentColorAll_TouchFade";
static NSString *const kTouchMorphKey   = @"AccentColorAll_TouchMorph";
static NSString *const kTouchCometKey   = @"AccentColorAll_TouchComet";
static NSString *const kTouchFillKey    = @"AccentColorAll_TouchFill";
static NSString *const kTouchBorderKey  = @"AccentColorAll_TouchBorder";
static NSString *const kTouchUseImgKey  = @"AccentColorAll_TouchUseImage";
static NSString *const kFontFolderTipKey = @"AccentColorAll_FontFolderTip";
static NSString *const kFontFamKey   = @"AccentColorAll_FontFamily";       // tên họ khi dùng "tất cả kiểu"
static NSString *const kFontFacesKey = @"AccentColorAll_FontFamilyFaces";  // [{ps, file, rank}]

#define KEY(n) static const void *n = &n;
KEY(kFill) KEY(kOurGR) KEY(kGestureFlag) KEY(kTintVer) KEY(kIconShape) KEY(kMonoBlack)
KEY(kAccentSrc) KEY(kAccentStamp) KEY(kBlueState) KEY(kBlueOut) KEY(kBlueStamp) KEY(kBlueSrc)
KEY(kDualSrc) KEY(kDualState) KEY(kDualOut) KEY(kDualStamp)
KEY(kContentsSrc) KEY(kCtl) KEY(kImgView) KEY(kOwner) KEY(kNoShadow)
KEY(kStripSrc) KEY(kStripState) KEY(kStripOut)
KEY(kKbSrc) KEY(kKbImg) KEY(kKbBlue) KEY(kKbTried) KEY(kKbTries)
KEY(kInkTint) KEY(kInkImg) KEY(kArrowDone) KEY(kAttempts) KEY(kPendShape)
KEY(kTintWhite)
KEY(kOrigTint) KEY(kInkOrig) KEY(kInkBase) KEY(kInkMode)
KEY(kNoTouch) KEY(kKbBase) KEY(kKbStyle) KEY(kKbClipBtn) KEY(kKbLogBtn)

#define RATE_LIMIT(max) ({ static CFAbsoluteTime _ws; static int _wc; \
    CFAbsoluteTime _n = CFAbsoluteTimeGetCurrent(); \
    if (_n - _ws > 1.0) { _ws = _n; _wc = 0; } \
    ++_wc <= (max); })

@interface AACWeak : NSObject
@property (nonatomic, weak) id obj;
@end
@implementation AACWeak
@end

static BOOL        gMaster = YES;
static BOOL        gOn[AACCount];
static UIColor    *gColor[AACCount];
static CGColorRef  gCGLight[AACCount], gCGDark[AACCount], gCGSoftLight[AACCount], gCGSoftDark[AACCount];
static CGColorRef  gCGWhite;
static CGFloat     gRGBL[3], gRGBD[3];
static BOOL        gDark = NO;
static int         gFillCount = 0;
static int         gVersion = 0;
static NSMutableArray *gKeep;
static NSCache    *gKbCache;
static __thread BOOL gRaw;

#define AAC_MAXDEPTH 12
static __thread int gDepth;
static inline int  AACDepthEnter(void)      { gDepth++; return 0; }
static inline void AACDepthLeave(int *p)    { gDepth--; }
#define AAC_DEPTH_SCOPE int _aacScope __attribute__((cleanup(AACDepthLeave))) = AACDepthEnter()
static BOOL        gInTry;
static BOOL        gInTabFix;
static BOOL        gInContents;
static BOOL        gInKbFix;
static volatile int32_t gPending;
static BOOL        gSafe;
static BOOL        gKbBarOn;
static BOOL        gKbTopOn;
static BOOL        gClipOn, gCopyLogOn;
static BOOL        gClipAutoPaste, gClipSaveImg;
static BOOL        gBgDeclare, gHideSB, gHideHome;
static const BOOL  gClipOver = YES;
static const BOOL  gForceSug = YES;
static int         gOwnUI;
static __thread BOOL gTintBypass;

@interface CALayer (AACPrivate)
- (void)setContentsMultiplyColor:(CGColorRef)c;
@end

static inline BOOL OnMain(void) { return [NSThread isMainThread]; }
static inline const CGFloat *AccRGB(void) { return gDark ? gRGBD : gRGBL; }

// ---- Thanh trượt cỡ chữ: nhả tay = viên trắng nhỏ; chạm vào = viên kính tối to bung ra (lò xo).
// Có chấm nhỏ dưới thanh đánh dấu 100%, kéo gần mốc thì khựng lại kèm rung nhẹ.
static UIImage *AACPillImage(CGSize sz, CGFloat r, UIColor *c) {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        [c setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:r] fill];
    }];
}

@interface AACGradView : UIView
@end
@implementation AACGradView
+ (Class)layerClass { return CAGradientLayer.class; }
@end

#define AAC_THUMB_IDLE   CGSizeMake(38, 24)
#define AAC_THUMB_GLASS  CGSizeMake(60, 37)

@interface AACScaleSlider : UISlider
@property (nonatomic, strong) UIView *aacDot;
@property (nonatomic, strong) UIView *aacThumb;
@property (nonatomic, strong) AACGradView *aacShine;
@property (nonatomic, assign) BOOL aacInZone;
@property (nonatomic, assign) BOOL aacPressed;
@property (nonatomic, strong) UIImpactFeedbackGenerator *aacHaptic;
@property (nonatomic, assign) NSInteger aacStyle;
@property (nonatomic, weak) UIColor *aacAccent;
@end
@implementation AACScaleSlider
- (BOOL)aacNative {
    static BOOL n; static dispatch_once_t once;
    dispatch_once(&once, ^{ n = [NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){26, 0, 0}]; });
    return n;
}
- (BOOL)aacIsDark { return self.traitCollection.userInterfaceStyle != UIUserInterfaceStyleLight; }

- (void)aacApplyPressed:(BOOL)p animated:(BOOL)anim {
    if (!self.aacThumb) return;
    BOOL dark = [self aacIsDark];
    CGSize sz = p ? AAC_THUMB_GLASS : AAC_THUMB_IDLE;
    CGFloat r = p ? 17 : 12;
    UIColor *fill = p ? (dark ? [UIColor colorWithRed:0.14 green:0.14 blue:0.16 alpha:0.55] : [UIColor colorWithWhite:1 alpha:0.5])
                      : UIColor.whiteColor;
    UIView *th = self.aacThumb;
    AACGradView *sh = self.aacShine;
    void (^apply)(void) = ^{
        th.bounds = CGRectMake(0, 0, sz.width, sz.height);
        th.layer.cornerRadius = r;
        th.backgroundColor = fill;
        sh.layer.cornerRadius = r;
        sh.alpha = p ? 1.0 : 0.0;
    };
    if (!anim) { apply(); return; }
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.58 initialSpringVelocity:0.6
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:apply completion:nil];
}

- (void)aacPlaceThumb {
    if (!self.aacThumb) return;
    CGRect tr = [self trackRectForBounds:self.bounds];
    CGRect th = [self thumbRectForBounds:self.bounds trackRect:tr value:self.value];
    self.aacThumb.center = CGPointMake(CGRectGetMidX(th), CGRectGetMidY(tr));
}

- (void)aacRebuildLook {
    BOOL dark = [self aacIsDark];
    UIColor *acc = gColor[AACFill] ?: [UIColor colorWithRed:(CGFloat)(0xB8 / 255.0) green:(CGFloat)(0xA8 / 255.0) blue:1.0 alpha:1.0];
    UIColor *accR = [acc resolvedColorWithTraitCollection:self.traitCollection];
    if ([self aacNative]) {
        // iOS 26+: giữ nguyên viên kéo Liquid Glass có sẵn của UISlider (trắng khi nghỉ, kính khi chạm), chỉ đổi màu thanh.
        self.minimumTrackTintColor = accR;
        self.aacStyle = (NSInteger)self.traitCollection.userInterfaceStyle;
        self.aacAccent = gColor[AACFill];
        return;
    }
    UIColor *maxC = [UIColor colorWithWhite:dark ? 1 : 0 alpha:dark ? 0.17 : 0.12];
    const CGSize ts = CGSizeMake(7, 6);
    UIEdgeInsets caps = UIEdgeInsetsMake(0, 3, 0, 3);
    [self setMinimumTrackImage:[AACPillImage(ts, 3, accR) resizableImageWithCapInsets:caps] forState:UIControlStateNormal];
    [self setMaximumTrackImage:[AACPillImage(ts, 3, maxC) resizableImageWithCapInsets:caps] forState:UIControlStateNormal];
    // Viên kéo thật là aacThumb; viên mặc định của UISlider để trong suốt (chỉ giữ kích thước để căn vị trí).
    UIImage *clear = AACPillImage(AAC_THUMB_IDLE, 12, UIColor.clearColor);
    [self setThumbImage:clear forState:UIControlStateNormal];
    [self setThumbImage:clear forState:UIControlStateHighlighted];
    self.aacStyle = (NSInteger)self.traitCollection.userInterfaceStyle;
    self.aacAccent = gColor[AACFill];
    [self aacApplyPressed:self.aacPressed animated:NO];
}

- (void)layoutSubviews {
    if (!self.aacDot || self.aacStyle != (NSInteger)self.traitCollection.userInterfaceStyle || self.aacAccent != gColor[AACFill]) {
        [self aacRebuildLook];
    }
    [super layoutSubviews];
    if (!self.aacDot) {
        UIView *d = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 3, 3)];
        d.userInteractionEnabled = NO;
        d.layer.cornerRadius = 1.5;
        d.backgroundColor = [UIColor colorWithRed:(CGFloat)(0x6C / 255.0) green:(CGFloat)(0x6C / 255.0) blue:(CGFloat)(0x6C / 255.0) alpha:1.0];
        [self insertSubview:d atIndex:0];
        self.aacDot = d;

        if (![self aacNative]) {
        UIView *t = [[UIView alloc] initWithFrame:CGRectMake(0, 0, AAC_THUMB_IDLE.width, AAC_THUMB_IDLE.height)];
        t.userInteractionEnabled = NO;
        t.backgroundColor = UIColor.whiteColor;
        t.layer.cornerRadius = 12;
        t.layer.shadowColor = UIColor.blackColor.CGColor;
        t.layer.shadowOpacity = 0.22;
        t.layer.shadowRadius = 4;
        t.layer.shadowOffset = CGSizeMake(0, 2);
        AACGradView *sh = [[AACGradView alloc] initWithFrame:t.bounds];
        sh.userInteractionEnabled = NO;
        sh.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        sh.alpha = 0;
        CAGradientLayer *gl = (CAGradientLayer *)sh.layer;
        gl.colors = @[ (id)[UIColor colorWithWhite:1 alpha:0.28].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.04].CGColor ];
        gl.startPoint = CGPointMake(0.5, 0);
        gl.endPoint = CGPointMake(0.5, 1);
        gl.cornerRadius = 12;
        gl.borderWidth = 1.0;
        gl.borderColor = [UIColor colorWithWhite:1 alpha:0.30].CGColor;
        [t addSubview:sh];
        [self addSubview:t];
        self.aacThumb = t;
        self.aacShine = sh;
        [self aacApplyPressed:self.aacPressed animated:NO];
        }
    }
    CGRect tr = [self trackRectForBounds:self.bounds];
    CGRect th = [self thumbRectForBounds:self.bounds trackRect:tr value:1.0f];
    self.aacDot.center = CGPointMake(CGRectGetMidX(th), CGRectGetMidY(tr) + 7.5);
    [self aacPlaceThumb];
}

- (void)setValue:(float)v { [super setValue:v]; [self aacPlaceThumb]; }
- (void)setValue:(float)v animated:(BOOL)a { [super setValue:v animated:a]; [self aacPlaceThumb]; }

- (BOOL)beginTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e {
    BOOL r = [super beginTrackingWithTouch:t withEvent:e];
    if (r) { self.aacPressed = YES; [self aacApplyPressed:YES animated:YES]; }
    return r;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e {
    BOOL r = [super continueTrackingWithTouch:t withEvent:e];
    [self aacPlaceThumb];
    return r;
}
- (void)endTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e {
    [super endTrackingWithTouch:t withEvent:e];
    self.aacPressed = NO;
    [self aacApplyPressed:NO animated:YES];
    [self aacPlaceThumb];
}
- (void)cancelTrackingWithEvent:(UIEvent *)e {
    [super cancelTrackingWithEvent:e];
    self.aacPressed = NO;
    [self aacApplyPressed:NO animated:YES];
    [self aacPlaceThumb];
}
@end

// ---- Cache cờ theo Class: tránh NSStringFromClass + containsString lặp lại trong các đường nóng (layout/scroll).
enum { AACCN_KB = 1, AACCN_BAD = 2, AACCN_GLASS = 4, AACCN_SHADOW = 8, AACCN_BACKDROP = 16, AACCN_CONTROL = 32 };
#define AAC_CN_SLOTS 2048
typedef struct { __unsafe_unretained Class cls; uint8_t flags; } AACCNSlot;
static AACCNSlot gCNTable[AAC_CN_SLOTS];
static int gCNUsed;
static os_unfair_lock gCNLock = OS_UNFAIR_LOCK_INIT;

static uint8_t AACClassFlagsSlow(Class c) {
    NSString *cn = NSStringFromClass(c);
    if (!cn.length) return 0;
    uint8_t f = 0;
    if ([cn hasPrefix:@"UIKB"] || [cn containsString:@"Keyboard"] || [cn containsString:@"UIInputWindow"]) f |= AACCN_KB;
    if ([cn containsString:@"Candidate"] || [cn containsString:@"Prediction"] || [cn containsString:@"Suggestion"] ||
        [cn containsString:@"Autocorrect"] || [cn containsString:@"QuickType"]) f |= AACCN_BAD;
    if ([cn containsString:@"Glass"] || [cn containsString:@"Backdrop"] || [cn containsString:@"Material"] ||
        [cn containsString:@"VisualEffect"] || [cn containsString:@"UISwitch"]) f |= AACCN_GLASS;
    if ([cn containsString:@"Shadow"]) f |= AACCN_SHADOW;
    if ([cn containsString:@"Backdrop"] || [cn containsString:@"UISwitch"]) f |= AACCN_BACKDROP;
    if ([cn containsString:@"UISwitch"] || [cn containsString:@"Slider"]) f |= AACCN_CONTROL;
    return f;
}

static uint8_t AACClassFlags(Class c) {
    if (!c) return 0;
    uintptr_t h = (uintptr_t)(__bridge void *)c;
    uint32_t idx = (uint32_t)((h >> 4) * 2654435761u) & (AAC_CN_SLOTS - 1);
    os_unfair_lock_lock(&gCNLock);
    for (int i = 0; i < 16; i++) {
        AACCNSlot *sl = &gCNTable[(idx + (uint32_t)i) & (AAC_CN_SLOTS - 1)];
        if (sl->cls == c) { uint8_t f = sl->flags; os_unfair_lock_unlock(&gCNLock); return f; }
        if (!sl->cls) break;
    }
    os_unfair_lock_unlock(&gCNLock);
    uint8_t f = AACClassFlagsSlow(c);
    os_unfair_lock_lock(&gCNLock);
    if (gCNUsed < 1500) {
        for (int i = 0; i < 16; i++) {
            AACCNSlot *sl = &gCNTable[(idx + (uint32_t)i) & (AAC_CN_SLOTS - 1)];
            if (sl->cls == c) break;
            if (!sl->cls) { sl->cls = c; sl->flags = f; gCNUsed++; break; }
        }
    }
    os_unfair_lock_unlock(&gCNLock);
    return f;
}
#define AAC_CLS_KB(c)      ((AACClassFlags(c) & AACCN_KB) != 0)
#define AAC_CLS_BAD(c)     ((AACClassFlags(c) & AACCN_BAD) != 0)
#define AAC_CLS_GLASS(c)   ((AACClassFlags(c) & AACCN_GLASS) != 0)
#define AAC_CLS_SHADOW(c)  ((AACClassFlags(c) & AACCN_SHADOW) != 0)
#define AAC_CLS_BACKDROP(c)((AACClassFlags(c) & AACCN_BACKDROP) != 0)
#define AAC_CLS_CONTROL(c) ((AACClassFlags(c) & AACCN_CONTROL) != 0)

static char gSigPath[1024];
static char gCrumb[160];
static void Crumb(const char *s) { if (s) strlcpy(gCrumb, s, sizeof gCrumb); }

static void AACSignalHandler(int sig) {
    if (gSigPath[0]) {
        int fd = open(gSigPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd >= 0) {
            char head[320];
            int n = snprintf(head, sizeof head, "signal %d\nbuoc cuoi: %s\n", sig, gCrumb);
            if (n > 0) write(fd, head, (size_t)n);
            void *bt[40];
            int c = backtrace(bt, 40);
            backtrace_symbols_fd(bt, c, fd);
            close(fd);
        }
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void InstallSignals(void) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
    const char *path = [dir stringByAppendingPathComponent:@"aac_signal.txt"].fileSystemRepresentation;
    if (path) strlcpy(gSigPath, path, sizeof gSigPath);
    static stack_t ss;
    ss.ss_size = 64 * 1024;
    ss.ss_sp = malloc(ss.ss_size);
    ss.ss_flags = 0;
    if (ss.ss_sp) sigaltstack(&ss, NULL);
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = AACSignalHandler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_ONSTACK;
    int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGTRAP, SIGFPE };
    for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) sigaction(sigs[i], &sa, NULL);
}

static void ReinstallSignals(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = AACSignalHandler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_ONSTACK;
    int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGTRAP, SIGFPE };
    for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) {
        struct sigaction cur;
        if (sigaction(sigs[i], NULL, &cur) == 0 && cur.sa_handler != AACSignalHandler) sigaction(sigs[i], &sa, NULL);
    }
}

static void TabBarFix(UITabBar *bar);

static NSString *gFontName;

// Tỉ lệ cỡ chữ (1.0 = mặc định). Chỉ đọc một lần lúc nạp để toàn bộ giao diện nhất quán; đổi bằng thanh kéo trong Cài đặt, áp dụng sau khi mở lại.
static CGFloat gFontScale = 1.0;
static __thread BOOL gFontInner;
static inline CGFloat AACScaled(CGFloat sz) { return (gFontScale != 1.0 && sz > 0) ? (CGFloat)(round(sz * gFontScale * 2.0) / 2.0) : sz; }
static inline void AACFontInnerLeave(BOOL *prev) { gFontInner = *prev; }
#define AAC_FONT_INNER_SCOPE BOOL _aacFI __attribute__((cleanup(AACFontInnerLeave))) = gFontInner; gFontInner = YES

static void AACFontScaleInit(void) {
    float v = [NSUserDefaults.standardUserDefaults floatForKey:kFontScaleKey];
    if (v < 0.5f || v > 2.0f) v = 1.0f;
    v = roundf(v * 100.0f) / 100.0f;
    gFontScale = (fabsf(v - 1.0f) <= 0.04f) ? 1.0 : (CGFloat)v;
}

typedef CFArrayRef (*AACCTDescFn)(CFURLRef);
typedef bool (*AACCTRegFn)(CFURLRef, uint32_t, CFErrorRef *);

static NSString *AACFontsDir(void) {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *base = paths.firstObject;
    if (!base.length) base = NSTemporaryDirectory();
    NSString *dir = [[base stringByAppendingPathComponent:@"AccentColorAll"] stringByAppendingPathComponent:@"Fonts"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSArray<NSString *> *AACFontFiles(void) {
    NSArray *all = [NSFileManager.defaultManager contentsOfDirectoryAtPath:AACFontsDir() error:nil];
    NSMutableArray<NSString *> *r = [NSMutableArray array];
    for (NSString *f in all) {
        NSString *e = f.pathExtension.lowercaseString;
        if ([e isEqualToString:@"ttf"] || [e isEqualToString:@"otf"] || [e isEqualToString:@"ttc"] || [e isEqualToString:@"otc"] || [e isEqualToString:@"dfont"]) [r addObject:f];
    }
    return [r sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

static NSString *AACFontPSName(NSString *path) {
    AACCTDescFn fn = (AACCTDescFn)dlsym(RTLD_DEFAULT, "CTFontManagerCreateFontDescriptorsFromURL");
    if (!fn || !path.length) return nil;
    CFArrayRef arr = fn((__bridge CFURLRef)[NSURL fileURLWithPath:path]);
    if (!arr) return nil;
    NSString *name = nil;
    if (CFArrayGetCount(arr) > 0) {
        UIFontDescriptor *ud = (__bridge UIFontDescriptor *)CFArrayGetValueAtIndex(arr, 0);
        name = [ud postscriptName];
        if (!name.length) {
            id v = [ud objectForKey:UIFontDescriptorNameAttribute];
            if ([v isKindOfClass:NSString.class]) name = v;
        }
    }
    CFRelease(arr);
    return name;
}

static BOOL AACFontRegister(NSString *path) {
    AACCTRegFn fn = (AACCTRegFn)dlsym(RTLD_DEFAULT, "CTFontManagerRegisterFontsForURL");
    if (!fn || !path.length) return NO;
    CFErrorRef err = NULL;
    BOOL ok = fn((__bridge CFURLRef)[NSURL fileURLWithPath:path], 1, &err);
    if (err) CFRelease(err);
    return ok;
}

static BOOL AACIconFontName(NSString *n) {
    if (!n.length) return NO;
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 256; });
    NSNumber *hit = [cache objectForKey:n];
    if (hit) return hit.boolValue;
    BOOL r = NO;
    NSString *l = n.lowercaseString;
    for (NSString *k in @[@"icon", @"symbol", @"glyph", @"emoji", @"dingbat", @"fontawesome", @"awesome", @"materialicons", @"ionicons", @"feather"]) {
        if ([l containsString:k]) { r = YES; break; }
    }
    [cache setObject:@(r) forKey:n];
    return r;
}

// ---- Chế độ "tất cả kiểu": mỗi kiểu chữ gốc (Thin…Black, nghiêng) được thay bằng kiểu gần nhất trong họ đã chọn.
// rank = độ đậm CSS (100…900) × 2 + nghiêng (0/1).
static NSArray<NSString *> *gFamPSList;
static int *gFamRanks;
static NSUInteger gFamCount;
static NSSet<NSString *> *gFamPS;

static int AACRankFromName(NSString *name) {
    if (!name.length) return 800;
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 512; });
    NSNumber *hit = [cache objectForKey:name];
    if (hit) return hit.intValue;
    const char *l = name.lowercaseString.UTF8String ?: "";
    static const struct { const char *k; int w; } t[] = {
        {"hairline", 100}, {"ultralight", 100}, {"ultra light", 100}, {"extralight", 200}, {"extra light", 200}, {"thin", 200},
        {"semilight", 300}, {"light", 300}, {"semibold", 600}, {"semi bold", 600}, {"demibold", 600}, {"demi", 600},
        {"medium", 500}, {"extrabold", 800}, {"extra bold", 800}, {"ultrabold", 800}, {"ultra bold", 800}, {"heavy", 800},
        {"black", 900}, {"bold", 700}
    };
    int w = 400;
    for (size_t i = 0; i < sizeof t / sizeof t[0]; i++) {
        if (strstr(l, t[i].k)) { w = t[i].w; break; }
    }
    BOOL it = strstr(l, "italic") || strstr(l, "oblique");
    int r = w * 2 + (it ? 1 : 0);
    [cache setObject:@(r) forKey:name];
    return r;
}

static int AACCssFromWeight(CGFloat w) {
    static const CGFloat uw[] = { -0.8, -0.6, -0.4, 0.0, 0.23, 0.3, 0.4, 0.56, 0.62 };
    int best = 400; CGFloat bd = 9;
    for (int i = 0; i < 9; i++) { CGFloat d = fabs(w - uw[i]); if (d < bd) { bd = d; best = (i + 1) * 100; } }
    return best;
}

static NSString *AACFontPSFor(int rank) {
    if (!gFamCount) return gFontName;
    BOOL it = rank & 1;
    int w = rank / 2;
    NSUInteger bi = 0; int bd = INT_MAX;
    for (NSUInteger i = 0; i < gFamCount; i++) {
        int fr = gFamRanks[i];
        int d = abs(fr / 2 - w) + (((fr & 1) != (int)it) ? 1000 : 0);
        if (d < bd) { bd = d; bi = i; }
    }
    return gFamPSList[bi];
}

static BOOL AACOwnFontName(NSString *n) {
    if (!n.length) return NO;
    if (gFontName && [n isEqualToString:gFontName]) return YES;
    return gFamPS && [gFamPS containsObject:n];
}

static UIFont *AACFontMakeR(CGFloat size, int rank) {
    if (!gFontName || size <= 0) return nil;
    NSString *ps = AACFontPSFor(rank);
    UIFont *f = ps ? [UIFont fontWithName:ps size:size] : nil;
    return f ?: [UIFont fontWithName:gFontName size:size];
}

static UIFont *AACFontMake(CGFloat size) { return AACFontMakeR(size, 800); }

static UIFont *AACFontMakeW(CGFloat size, CGFloat weight) { return AACFontMakeR(size, AACCssFromWeight(weight) * 2); }

static int AACRankOfFont(UIFont *f) {
    int r = AACRankFromName(f.fontName);
    UIFontDescriptorSymbolicTraits tr = f.fontDescriptor.symbolicTraits;
    if (tr & UIFontDescriptorTraitItalic) r |= 1;
    if ((tr & UIFontDescriptorTraitBold) && r / 2 < 600) r = 700 * 2 + (r & 1);
    return r;
}

// Nạp họ đã lưu (lúc mở ứng dụng): đăng ký mọi tệp và dựng bảng chọn kiểu.
static void AACFontFamilyLoad(void) {
    NSArray *faces = [NSUserDefaults.standardUserDefaults arrayForKey:kFontFacesKey];
    if (![faces isKindOfClass:NSArray.class] || !faces.count) return;
    NSMutableArray<NSString *> *ps = [NSMutableArray array];
    NSMutableArray<NSNumber *> *rk = [NSMutableArray array];
    NSMutableSet *files = [NSMutableSet set];
    NSString *dir = AACFontsDir();
    for (NSDictionary *e in faces) {
        if (![e isKindOfClass:NSDictionary.class]) continue;
        NSString *p = e[@"ps"], *file = e[@"file"];
        if (![p isKindOfClass:NSString.class] || !p.length) continue;
        if ([file isKindOfClass:NSString.class] && file.length && ![files containsObject:file]) {
            [files addObject:file];
            NSString *path = [dir stringByAppendingPathComponent:file.lastPathComponent];
            if ([NSFileManager.defaultManager fileExistsAtPath:path]) AACFontRegister(path);
        }
        if (![UIFont fontWithName:p size:12]) continue;
        [ps addObject:p];
        [rk addObject:@([e[@"rank"] intValue])];
    }
    if (!ps.count) return;
    int *arr = (int *)calloc(ps.count, sizeof(int));
    if (!arr) return;
    for (NSUInteger i = 0; i < rk.count; i++) arr[i] = rk[i].intValue;
    gFamPSList = [ps copy];
    gFamPS = [NSSet setWithArray:ps];
    gFamRanks = arr;
    gFamCount = ps.count;
    gFontName = AACFontPSFor(800);
}

static void AACFontSetup(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (![d boolForKey:kFontOnKey]) return;
    if ([d stringForKey:kFontFamKey].length) { AACFontFamilyLoad(); if (gFontName) return; }
    NSString *file = [d stringForKey:kFontFileKey].lastPathComponent;
    NSString *ps = [d stringForKey:kFontPSKey];
    if (file.length) {
        NSString *path = [AACFontsDir() stringByAppendingPathComponent:file];
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
            if (!ps.length) ps = AACFontPSName(path);
            AACFontRegister(path);
        }
    }
    if (!ps.length) return;
    if ([UIFont fontWithName:ps size:12]) gFontName = ps;
}

static NSString *const kLangKey       = @"AccentColorAll_Language";
static NSString *const kLangCustomKey = @"AccentColorAll_CustomLanguages";
static NSString *const kLangTablePfx  = @"AccentColorAll_LangTable-";

static NSString *gLangCode;
static NSDictionary *gLangTable;

static NSDictionary *AACLangEnglish(void) {
    static NSDictionary *t;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        t = @{
        @"Phông chữ": @"Fonts",
        @"Cỡ chữ": @"Font size",
        @"Đặt lại": @"Reset",
        @"Cỡ chữ: kéo thanh để chỉnh, áp dụng sau khi mở lại ứng dụng.": @"Font size: drag the slider to change it; applies after fully closing and reopening the app.",
        @"Hành vi": @"Behavior",
        @"Bàn phím": @"Keyboard",
        @"Màu nhấn": @"Accent color",
        @"Phông riêng cho từng ứng dụng, áp dụng sau khi mở lại.": @"Fonts are saved per app and apply after relaunch.",
        @"Đổi màu nhấn của ứng dụng theo màu bạn chọn.": @"Changes the app's accent color to the one you pick.",
        @"Chế độ tối": @"Dark mode",
        @"Thư mục: vào thư mục chứa font rồi bấm Mở. Hoặc dùng Thêm từ Tệp… → Chọn → Chọn tất cả → Mở.\nVuốt trái để xoá phông chữ đã thêm. Áp dụng sau khi mở lại ứng dụng.": @"Folder: go into the font folder and tap Open. Or use Add from Files… → Select → Select All → Open.\nSwipe left to delete an added font. Applies after reopening the app.",
        @"Quản lý phông chữ": @"Manage fonts",
        @"Mặc định": @"Default",
        @"Từ tệp": @"From files",
        @"Thêm": @"Add",
        @"Đang dùng": @"In use",
        @"Chạm để dùng phông mặc định": @"Tap to use the default font",
        @"Đã thêm từ Tệp · %lu kiểu": @"Added from Files · %lu styles",
        @"Đang dùng · %lu kiểu": @"In use · %lu styles",
        @"Chọn từ phông chữ đã cài…": @"Choose from installed fonts…",
        @"Thêm từ Tệp…": @"Add from Files…",
        @"Thêm từ Thư mục…": @"Add from Folder…",
        @"Vuốt trái để xoá phông chữ đã thêm. Áp dụng sau khi đóng hẳn và mở lại ứng dụng.": @"Swipe left to delete an added font. Applies after fully closing and reopening the app.",
        @"Chạm một kiểu để dùng riêng kiểu đó. Chạm vùng trống để dùng tất cả kiểu. Áp dụng sau khi đóng hẳn và mở lại ứng dụng.": @"Tap a style to use only that style. Tap the empty area to use all styles. Applies after fully closing and reopening the app.",
        @"Tất cả kiểu": @"All styles",
        @"Đã chọn tất cả kiểu": @"All styles selected",
        @"Mỗi kiểu chữ sẽ dùng kiểu tương ứng trong họ này. Đóng hẳn và mở lại ứng dụng để áp dụng.": @"Each text style will use the matching style of this family. Fully close and reopen the app to apply.",
        @"Đang nhập phông chữ…": @"Importing fonts…",
        @"Mới": @"New",
        @"Chọn cả thư mục": @"Add a whole folder",
        @"Ứng dụng này được ký lại với mã khác nên iOS không trả về thư mục đã chọn. Cách thêm cả thư mục: mở thư mục font → bấm Chọn → Chọn tất cả → Mở. Mọi kiểu trong thư mục được gộp thành một họ.": @"This app was re-signed with a different ID, so iOS won't return the chosen folder. To add a whole folder: open the font folder → tap Select → Select All → Open. All styles in the folder are grouped into one family.",
        @"Tiếp tục": @"Continue",
        @"Không nhắc lại": @"Don't show again",
        @"Hiển thị chế độ ghi màn hình": @"Show in screen recording mode",
        @"Hiển thị báo cảm ứng trong quá trình ghi màn hình": @"Show touch indicators while recording the screen",
        @"Biến hình": @"Morph",
        @"Điểm chạm co giãn theo ngón tay và nảy trở lại": @"Touches stretch with your finger and bounce back",
        @"Để lại vệt mờ dần sau ngón tay như sao băng": @"Leaves a fading trail behind your finger like a shooting star",
        @"Màu cảm ứng": @"Touch color",
        @"Dùng hình ảnh": @"Use image",
        @"Hiển thị hình ảnh của bạn thay cho điểm chạm. Biến hình không áp dụng cho hình ảnh": @"Shows your image instead of the touch. Morph doesn't apply to images",
        @"Chọn hình ảnh": @"Choose image",
        @"Thời gian hoạt ảnh": @"Animation duration",
        @"Kích thước cảm ứng": @"Touch size",
        @"Bán kính góc": @"Corner radius",
        @"Độ rộng viền": @"Border width",
        @"Khôi phục cài đặt về mặc định": @"Restore default settings",
        @"Khôi phục": @"Restore",
        @"Không mở được bộ chọn": @"Couldn't open the picker",
        @"Thư mục \u201C%@\u201D: tìm thấy %lu tệp phông chữ, đọc được 0. Hãy dùng Thêm từ Tệp… → Chọn → Chọn tất cả → Mở.": @"Folder \u201C%@\u201D: found %lu font files, read 0. Use Add from Files… → Select → Select All → Open.",
        @"Hiển thị chạm": @"Show touches",
        @"Hiện điểm chạm của ngón tay trên màn hình.": @"Show your finger touches on screen.",
        @"Chỉ khi quay màn hình": @"Only while recording",
        @"Chỉ hiện điểm chạm khi đang quay hoặc chiếu màn hình.": @"Show touches only while recording or mirroring the screen.",
        @"Kích thước": @"Size",
        @"Độ dày viền": @"Border width",
        @"Bo góc": @"Corner radius",
        @"Thời gian mờ dần": @"Fade duration",
        @"Hiệu ứng": @"Effect",
        @"Màu chạm": @"Touch color",
        @"Màu viền": @"Border color",
        @"Ảnh chạm": @"Touch image",
        @"Chọn ảnh…": @"Choose image…",
        @"Chọn ảnh khác…": @"Choose another image…",
        @"Xoá ảnh": @"Remove image",
        @"Đặt lại mặc định": @"Reset to defaults",
        @"Sao chổi": @"Comet",
        @"Co giãn": @"Morph",
        @"Không": @"None",
        @"Sao chổi: để lại vệt mờ sau ngón tay. Co giãn: điểm chạm kéo dài theo hướng vuốt rồi bật lại (không áp dụng cho ảnh).": @"Comet: leaves a fading trail behind your finger. Morph: the touch stretches in the swipe direction and springs back (not for images).",
        @"Điểm chạm hiện trong ứng dụng này, kể cả khi quay màn hình. Ảnh thay cho điểm chạm (hiệu ứng Co giãn không áp dụng cho ảnh).": @"Touches show in this app, including in screen recordings. An image replaces the touch dot (Morph doesn't apply to images).",
        @"Khi quay": @"When recording",
        @"Luôn hiện": @"Always",
        @"Tuỳ chỉnh": @"Custom",
        @"Lớn": @"Large",
        @"Nhỏ": @"Small",
        @"Bật": @"On",
        @"Tắt": @"Off",
        @"Đã dịch": @"Translated",
        @"Gốc": @"Original",
        @"Hiện": @"Show",
        @"Ẩn": @"Hide",
        @"Phông của bạn": @"Your font",
        @"Không đọc được thư mục? Hãy dùng Thêm từ Tệp… để chọn nhiều tệp hoặc nén thành ZIP.": @"Can't read the folder? Use Add from Files… to pick several files, or compress them into a ZIP.",
        @"Đã thêm %lu tệp phông chữ.": @"Added %lu font files.",
        @"%lu tệp không hợp lệ hoặc bị lỗi.": @"%lu files were invalid or damaged.",
        @"%lu tệp WOFF2 chưa được hỗ trợ — hãy đổi sang TTF, OTF hoặc WOFF.": @"%lu WOFF2 files are not supported — convert them to TTF, OTF or WOFF.",
        @"Không tìm thấy phông chữ hợp lệ (TTF, OTF, TTC, OTC, WOFF, DFONT hoặc ZIP).": @"No valid fonts found (TTF, OTF, TTC, OTC, WOFF, DFONT or ZIP).",
        @"Không dùng được phông này": @"This font can't be used",
        @"Phông chữ này chưa sẵn sàng trên thiết bị.": @"This font is not available on the device yet.",
        @"Nút mờ: chưa dùng được. B/I/U sáng khi chữ chọn có định dạng. TrollPad: phím tắt ở hàng gợi ý.\nChỉ bật Kayoko hoặc CopyLog; nút ở góc phải dock.": @"Dimmed: no action available. B/I/U light up when the selection is formatted. TrollPad moves shortcuts to the suggestion bar.\nEnable either Kayoko or CopyLog; its button sits at the right of the dock.",
        @"Bật phông chữ tuỳ chỉnh": @"Enable custom font",
        @"Nhập phông chữ…": @"Import font…",
        @"Chọn tệp OTF, TTF hoặc TTC trong Tệp": @"Choose an OTF, TTF or TTC file from Files",
        @"Chạy nền (Keep-Alive)": @"Background running (Keep-Alive)",
        @"Giữ ứng dụng hoạt động khi chạy nền hoặc khoá màn hình.": @"Keeps the app active in the background or when the screen is locked.",
        @"Giữ ứng dụng hoạt động khi chạy nền (khai báo tự động).": @"Keeps the app active in the background (auto-declared).",
        @"Chưa khai báo nền âm thanh trong Info.plist.": @"No audio background mode declared in Info.plist.",
        @"Khai báo chạy nền": @"Declare background mode",
        @"Info.plist đã có sẵn chế độ nền.": @"Info.plist already has a background mode.",
        @"Tự thêm chế độ nền, không cần sửa Info.plist.": @"Adds the background mode automatically, no Info.plist edit needed.",
        @"Ẩn thanh trạng thái": @"Hide status bar",
        @"Ẩn giờ, pin, sóng.": @"Hides the clock, battery and signal at the top of the screen.",
        @"Ẩn thanh Home": @"Hide Home bar",
        @"Thanh Home tự ẩn khi không chạm.": @"Hides the Home bar when idle.",
        @"Xoá lịch sử bảng tạm…": @"Clear clipboard history…",
        @"Thanh phím tắt": @"Shortcut bar",
        @"Dạng TrollPad": @"TrollPad style",
        @"Kayoko — danh sách bảng tạm": @"Kayoko — clipboard list",
        @"CopyLog — thẻ bảng tạm": @"CopyLog — clipboard cards",
        @"Tự động dán khi chọn": @"Auto-paste on select",
        @"Lưu cả hình ảnh": @"Also save images",
        @"Bật màu nhấn": @"Enable accent color",
        @"Chọn màu…": @"Choose color…",
        @"Lỗi crash lần trước": @"Last crash error",
        @"Mở lại ứng dụng": @"Reopen the app",
        @"Đóng hẳn và mở lại ứng dụng để áp dụng phông chữ.": @"Fully close and reopen the app to apply the font.",
        @"Đã hiểu": @"Got it",
        @"Không nhập được": @"Could not import",
        @"Tệp không phải phông chữ hợp lệ (OTF, TTF, TTC).": @"The file is not a valid font (OTF, TTF, TTC).",
        @"Đóng": @"Close",
        @"Xoá lịch sử bảng tạm": @"Clear clipboard history",
        @"Lịch sử chỉ lưu trong ứng dụng này.": @"History is only stored in this app.",
        @"Xoá lịch sử (giữ yêu thích)": @"Clear history (keep favorites)",
        @"Xoá tất cả (kể cả yêu thích)": @"Clear all (including favorites)",
        @"Huỷ": @"Cancel",
        @"Sao chép": @"Copy",
        @"Xoá": @"Delete",
        @"Mã màu": @"Color code",
        @"Nhập #RRGGBB": @"Enter #RRGGBB",
        @"Lưu": @"Save",
        @"Hoàn tác": @"Undo",
        @"Làm lại": @"Redo",
        @"Cắt": @"Cut",
        @"Dán": @"Paste",
        @"Ẩn phím": @"Hide keyboard",
        @"Kayoko — lịch sử bảng tạm": @"Kayoko — clipboard history",
        @"(khoảng trắng)": @"(whitespace)",
        @"Vừa xong": @"Just now",
        @"%d phút trước": @"%d min ago",
        @"%d giờ trước": @"%d hr ago",
        @"%d ngày trước": @"%d days ago",
        @"Hôm qua": @"Yesterday",
        @"Hình ảnh": @"Image",
        @"Văn bản": @"Text",
        @"Bỏ yêu thích": @"Unfavorite",
        @"Yêu thích": @"Favorite",
        @"Xoá lịch sử": @"Clear history",
        @"Lịch sử ♡": @"History ♡",
        @"♥ Yêu thích": @"♥ Favorites",
        @"Chưa có mục yêu thích\nVuốt sang trái một mục trong Lịch sử để thêm": @"No favorites yet\nSwipe left on an item in History to add one",
        @"Chưa có nội dung nào được sao chép": @"Nothing has been copied yet",
        @"Xoá tất cả mục yêu thích?": @"Delete all favorites?",
        @"Xoá lịch sử bảng tạm? Mục yêu thích được giữ lại.": @"Clear clipboard history? Favorites are kept.",
        @"Xoá mục yêu thích": @"Delete favorites",
        @"Bỏ thích": @"Unlike",
        @"Chỉ hiện mục yêu thích": @"Show favorites only",
        @"mục yêu thích": @"favorites",
        @"mục đã chép": @"copied items",
        @"Chưa có mục yêu thích\nGiữ một thẻ rồi chọn Yêu thích để thêm": @"No favorites yet\nHold a card, then choose Favorite to add one",
        @"Lần chạy trước bị crash": @"The last run crashed",
        @"Nhật ký lỗi đã được sao chép. Hãy gửi cho tác giả để khắc phục. Xem lại tại Cài đặt → Lỗi crash lần trước.": @"The crash log has been copied. Send it to the developer for a fix. View it again in Settings → Last crash error.",
        @"Ngôn ngữ": @"Language",
        @"Thêm bản dịch": @"Add translation",
        @"Nhập mã ngôn ngữ…": @"Enter language code…",
        @"Mã ngôn ngữ": @"Language code",
        @"Ví dụ: ja, de, pt-BR": @"For example: ja, de, pt-BR",
        @"Mã ngôn ngữ không hợp lệ.": @"Invalid language code.",
        @"Dịch": @"Translate",
        @"Đang dịch…": @"Translating…",
        @"Đã thêm bản dịch": @"Translation added",
        @"Dịch thất bại: %@": @"Translation failed: %@",
        @"Bản dịch được tạo tự động bằng Google Translate và lưu trên thiết bị. Một số mục cần mở lại ứng dụng.": @"Translations are generated by Google Translate and stored on device. Some items require relaunching the app.",
        @"Dịch dylib ngoài": @"Translate external dylib",
        @"Dịch chữ ngoại ngữ của dylib khác.": @"Translates foreign text shown by other dylibs in the app.",
        @"Dylib cần dịch": @"Dylib to translate",
        @"Tất cả chữ ngoại ngữ": @"All foreign text",
        @"Dịch mọi chữ không phải Latin (Trung, Nhật, Hàn, Nga, Thái…)": @"Translates all non-Latin text (Chinese, Japanese, Korean, Russian, Thai…)",
        @"Chưa được nạp": @"Not loaded",
        @"Dịch trước toàn bộ chuỗi": @"Pre-translate all strings",
        @"Nhập bản dịch (.json / .strings)…": @"Import translations (.json / .strings)…",
        @"Dùng bản dịch riêng thay bản dịch tự động": @"Use your own translations instead of machine translation",
        @"Xoá bộ nhớ dịch…": @"Clear translation memory…",
        @"Xoá bộ nhớ dịch": @"Clear translation memory",
        @"Xoá bộ nhớ dịch tự động": @"Clear automatic translations",
        @"Xoá cả bản dịch nhập tay": @"Also clear imported translations",
        @"Bộ nhớ dịch: %lu chuỗi · nhập tay: %lu": @"Translation memory: %lu strings · imported: %lu",
        @"Đang dịch %lu chuỗi ở nền, văn bản sẽ tự cập nhật khi xong.": @"Translating %lu strings in the background; text updates automatically when done.",
        @"Ở chế độ “Tất cả chữ ngoại ngữ”, chuỗi được dịch khi hiện trên màn hình. Chọn dylib cụ thể để dịch trước.": @"In “All foreign text” mode, strings are translated as they appear. Select specific dylibs to pre-translate.",
        @"Chưa thấy dylib nào đang chạy trong ứng dụng": @"None of the selected dylibs is running in the app",
        @"Dylib đã nạp: %lu/%lu · chuỗi cần dịch: %lu · đã dịch: %lu": @"Loaded dylibs: %lu/%lu · strings to translate: %lu · translated: %lu",
        @"Không tìm thấy chuỗi ngoại ngữ trong dylib đã chọn. Kiểm tra dylib đã được tiêm hoặc chọn “Tất cả chữ ngoại ngữ”.": @"No foreign strings found in the selected dylibs. Check that they are injected, or choose “All foreign text”.",
        @"Có thể chọn nhiều dylib. Chỉ chữ của dylib đã chọn được dịch; bài viết và tin nhắn giữ nguyên. Không tìm thấy chữ của dylib thì chọn “Tất cả chữ ngoại ngữ”.": @"Multiple dylibs can be selected. Only their text is translated; posts and messages stay unchanged. If a dylib's text isn't found, choose “All foreign text”.",
        @"Đã nhập": @"Imported",
        @"Đã nhập %lu bản dịch.": @"Imported %lu translations.",
        @"Tệp không chứa bản dịch hợp lệ (.json hoặc .strings).": @"The file contains no valid translations (.json or .strings).",
        @"Xuất file dịch": @"Export translation file",
        @"Lưu bản dịch ra tệp .strings hoặc .json": @"Save translations as a .strings or .json file",
        @"Có %lu chuỗi đã dịch. Chọn định dạng tệp.": @"%lu strings translated. Choose a file format.",
        @"Tệp .strings": @".strings file",
        @"Tệp .json": @".json file",
        @"Chưa có bản dịch để xuất. Hãy chạy “Dịch trước toàn bộ chuỗi” hoặc dùng ứng dụng một lúc.": @"No translations to export yet. Run “Pre-translate all strings” or use the app for a while.",
        @"Không xuất được": @"Export failed",
        @"Không thể ghi tệp dịch.": @"The translation file could not be written.",
        @"Công cụ dịch": @"Translation engine",
        @"Công cụ lỗi sẽ tự chuyển sang công cụ khác. Bản dịch đã lưu được giữ nguyên; xoá bộ nhớ dịch để dịch lại bằng công cụ mới.": @"If an engine fails, another is used automatically. Saved translations are kept; clear the translation memory to retranslate with the new engine.",
        @"Tự dịch sang tiếng Việt (Google/Yandex/Bing). Chữ Latin chỉ dịch khi chọn dylib. Không dịch chữ dạng ảnh, SwiftUI/Metal. Tắt cần mở lại ứng dụng.": @"Auto-detects and translates into Vietnamese using Google, Yandex or Bing, switching engines on failure. Translations are stored on device and applied instantly. Latin text is translated only when a specific dylib is selected. Text rendered as images or by SwiftUI/Metal is not supported. Turning off requires relaunching the app.",
        };
    });
    return t;
}

static NSString *AACL(NSString *s) {
    NSDictionary *t = gLangTable;
    NSString *r = t ? t[s] : nil;
    return r.length ? r : s;
}

static NSDictionary *AACLangLoadTable(NSString *code) {
    if ([code isEqualToString:@"vi"]) return nil;
    if ([code isEqualToString:@"en"]) return AACLangEnglish();
    id t = [NSUserDefaults.standardUserDefaults objectForKey:[kLangTablePfx stringByAppendingString:code]];
    return [t isKindOfClass:NSDictionary.class] ? t : nil;
}

static void AACLangSelect(NSString *code) {
    [NSUserDefaults.standardUserDefaults setObject:code forKey:kLangKey];
    gLangCode = code;
    gLangTable = AACLangLoadTable(code);
}

static void AACLangInit(void) {
    NSString *c = [NSUserDefaults.standardUserDefaults stringForKey:kLangKey];
    gLangCode = c.length ? c : @"vi";
    gLangTable = AACLangLoadTable(gLangCode);
}

// ======================= Quản lý phông chữ =======================
// Hỗ trợ: TTF, OTF, TTC, OTC, DFONT (CoreText đọc trực tiếp), WOFF (tự đổi sang TTF/OTF), ZIP chứa phông. Nhận diện theo nội dung tệp, không chỉ theo đuôi.
typedef size_t (*AACDecodeFn)(uint8_t *, size_t, const uint8_t *, size_t, void *, int);

// Giải nén deflate thô bằng libcompression của hệ thống (COMPRESSION_ZLIB = 0x205), nạp lúc chạy nên không cần thêm thư viện khi build.
static size_t AACInflateRaw(const uint8_t *src, size_t sl, uint8_t *dst, size_t dl) {
    static AACDecodeFn fn;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/usr/lib/libcompression.dylib", RTLD_LAZY);
        fn = (AACDecodeFn)dlsym(h ? h : RTLD_DEFAULT, "compression_decode_buffer");
    });
    if (!fn || !src || !dst || !sl || !dl) return 0;
    return fn(dst, dl, src, sl, NULL, 0x205);
}

// AACCORE-BEGIN
#define AAC_MAX_FONT_BYTES (256u * 1024u * 1024u)

static inline uint32_t AACBE32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3]; }
static inline uint16_t AACBE16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]); }
static inline uint32_t AACLE32(const uint8_t *p) { return ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | (uint32_t)p[0]; }
static inline uint16_t AACLE16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[1] << 8) | (uint16_t)p[0]); }

// WOFF 1.0 -> SFNT (TTF/OTF). Trả về bộ đệm malloc hoặc NULL nếu tệp hỏng.
static uint8_t *AACWoffToSfnt(const uint8_t *w, size_t n, size_t *outLen) {
    if (!w || n < 44 || AACBE32(w) != 0x774F4646u) return NULL;
    uint32_t flavor = AACBE32(w + 4);
    uint32_t nt = AACBE16(w + 12);
    if (nt == 0 || nt > 512 || n < 44 + (size_t)nt * 20) return NULL;
    size_t hdr = 12 + (size_t)nt * 16;
    size_t total = hdr;
    for (uint32_t i = 0; i < nt; i++) {
        const uint8_t *e = w + 44 + (size_t)i * 20;
        uint32_t off = AACBE32(e + 4), cl = AACBE32(e + 8), ol = AACBE32(e + 12);
        if (cl > ol || ol > AAC_MAX_FONT_BYTES) return NULL;
        if ((uint64_t)off + (uint64_t)cl > (uint64_t)n) return NULL;
        total += ((size_t)ol + 3) & ~(size_t)3;
        if (total > AAC_MAX_FONT_BYTES) return NULL;
    }
    uint8_t *buf = (uint8_t *)calloc(1, total);
    if (!buf) return NULL;
    uint32_t sel = 0;
    while ((2u << sel) <= nt) sel++;
    uint32_t range = (1u << sel) * 16u;
    buf[0] = (uint8_t)(flavor >> 24); buf[1] = (uint8_t)(flavor >> 16); buf[2] = (uint8_t)(flavor >> 8); buf[3] = (uint8_t)flavor;
    buf[4] = (uint8_t)(nt >> 8); buf[5] = (uint8_t)nt;
    buf[6] = (uint8_t)(range >> 8); buf[7] = (uint8_t)range;
    buf[8] = (uint8_t)(sel >> 8); buf[9] = (uint8_t)sel;
    uint32_t shift = nt * 16u - range;
    buf[10] = (uint8_t)(shift >> 8); buf[11] = (uint8_t)shift;
    size_t cur = hdr;
    for (uint32_t i = 0; i < nt; i++) {
        const uint8_t *e = w + 44 + (size_t)i * 20;
        uint32_t off = AACBE32(e + 4), cl = AACBE32(e + 8), ol = AACBE32(e + 12);
        uint8_t *rec = buf + 12 + (size_t)i * 16;
        memcpy(rec, e, 4);
        memcpy(rec + 4, e + 16, 4);
        rec[8] = (uint8_t)(cur >> 24); rec[9] = (uint8_t)(cur >> 16); rec[10] = (uint8_t)(cur >> 8); rec[11] = (uint8_t)cur;
        rec[12] = (uint8_t)(ol >> 24); rec[13] = (uint8_t)(ol >> 16); rec[14] = (uint8_t)(ol >> 8); rec[15] = (uint8_t)ol;
        if (ol) {
            if (cl == ol) {
                memcpy(buf + cur, w + off, ol);
            } else {
                // zlib: 2 byte đầu + deflate + 4 byte adler32; AACInflateRaw chỉ nhận deflate thô.
                size_t got = 0;
                if (cl > 6) got = AACInflateRaw(w + off + 2, cl - 6, buf + cur, ol);
                if (got != ol && cl > 2) got = AACInflateRaw(w + off + 2, cl - 2, buf + cur, ol);
                if (got != ol) { free(buf); return NULL; }
            }
        }
        cur += ((size_t)ol + 3) & ~(size_t)3;
    }
    if (outLen) *outLen = total;
    return buf;
}

typedef struct { uint16_t method, flags; uint32_t csize, usize, lho; const uint8_t *name; uint16_t nlen; } AACZipEnt;

// Tìm danh mục trung tâm của ZIP. Trả về số mục (0 nếu không phải ZIP hợp lệ).
static size_t AACZipOpen(const uint8_t *z, size_t n, size_t *cdPos) {
    if (!z || n < 22) return 0;
    size_t lo = n > 22 + 65535 ? n - 22 - 65535 : 0;
    for (size_t i = n - 22 + 1; i-- > lo;) {
        if (AACLE32(z + i) == 0x06054B50u) {
            size_t cnt = AACLE16(z + i + 10);
            uint32_t cdSize = AACLE32(z + i + 12), cdOff = AACLE32(z + i + 16);
            if ((uint64_t)cdOff + cdSize > (uint64_t)n) return 0;
            if (cdPos) *cdPos = cdOff;
            return cnt;
        }
    }
    return 0;
}

static int AACZipNext(const uint8_t *z, size_t n, size_t *pos, AACZipEnt *e) {
    size_t p = *pos;
    if (p + 46 > n || AACLE32(z + p) != 0x02014B50u) return 0;
    e->flags = AACLE16(z + p + 8);
    e->method = AACLE16(z + p + 10);
    e->csize = AACLE32(z + p + 20);
    e->usize = AACLE32(z + p + 24);
    e->nlen = AACLE16(z + p + 28);
    uint16_t xl = AACLE16(z + p + 30), cl = AACLE16(z + p + 32);
    e->lho = AACLE32(z + p + 42);
    if (p + 46 + (size_t)e->nlen + xl + cl > n) return 0;
    e->name = z + p + 46;
    *pos = p + 46 + (size_t)e->nlen + xl + cl;
    return 1;
}

static uint8_t *AACZipExtract(const uint8_t *z, size_t n, const AACZipEnt *e, size_t *outLen) {
    if ((e->flags & 1) || e->usize == 0 || e->usize > AAC_MAX_FONT_BYTES) return NULL;
    if ((uint64_t)e->lho + 30 > (uint64_t)n || AACLE32(z + e->lho) != 0x04034B50u) return NULL;
    uint64_t ds = (uint64_t)e->lho + 30 + AACLE16(z + e->lho + 26) + AACLE16(z + e->lho + 28);
    if (ds + e->csize > (uint64_t)n) return NULL;
    uint8_t *buf = (uint8_t *)malloc(e->usize);
    if (!buf) return NULL;
    if (e->method == 0 && e->csize == e->usize) {
        memcpy(buf, z + ds, e->usize);
    } else if (e->method == 8) {
        if (AACInflateRaw(z + ds, e->csize, buf, e->usize) != e->usize) { free(buf); return NULL; }
    } else { free(buf); return NULL; }
    if (outLen) *outLen = e->usize;
    return buf;
}
// AACCORE-END

@interface AACFontFace : NSObject
@property (nonatomic, copy) NSString *file;
@property (nonatomic, copy) NSString *ps;
@property (nonatomic, copy) NSString *family;
@property (nonatomic, copy) NSString *style;
@property (nonatomic) int rank;
@end
@implementation AACFontFace
@end

@interface AACFontFamily : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableArray<AACFontFace *> *faces;
@end
@implementation AACFontFamily
@end

typedef struct { NSUInteger saved, bad, woff2, seen; } AACImpStat;

static BOOL AACFontExtOK(NSString *e) {
    static NSSet *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSSet setWithArray:@[@"ttf", @"otf", @"ttc", @"otc", @"woff", @"woff2", @"dfont", @"zip"]]; });
    return [s containsObject:e];
}

static NSString *AACCTDescStr(CTFontDescriptorRef d, CFStringRef attr) {
    CFTypeRef v = CTFontDescriptorCopyAttribute(d, attr);
    NSString *s = nil;
    if (v) {
        if (CFGetTypeID(v) == CFStringGetTypeID()) s = [(__bridge NSString *)v copy];
        CFRelease(v);
    }
    return s;
}

static int AACStyleRank(NSString *style) {
    NSString *l = style.lowercaseString;
    static const struct { const char *k; int w; } t[] = {
        {"hairline", 100}, {"thin", 100}, {"extralight", 200}, {"extra light", 200}, {"ultralight", 200}, {"ultra light", 200},
        {"semilight", 300}, {"light", 300}, {"semibold", 600}, {"semi bold", 600}, {"demibold", 600}, {"demi", 600},
        {"medium", 500}, {"extrabold", 800}, {"extra bold", 800}, {"ultrabold", 800}, {"ultra bold", 800},
        {"bold", 700}, {"heavy", 900}, {"black", 900}
    };
    int w = 400;
    for (size_t i = 0; i < sizeof t / sizeof t[0]; i++) {
        if ([l containsString:[NSString stringWithUTF8String:t[i].k]]) { w = t[i].w; break; }
    }
    BOOL it = [l containsString:@"italic"] || [l containsString:@"oblique"];
    return w * 2 + (it ? 1 : 0);
}

static NSMutableDictionary<NSString *, NSArray *> *gFaceCache;
static NSMutableDictionary<NSString *, NSString *> *gFaceStamp;

static void AACFacesInvalidate(NSString *path) {
    @synchronized ([NSFileManager class]) {
        [gFaceCache removeObjectForKey:path];
        [gFaceStamp removeObjectForKey:path];
    }
}

// Đọc danh sách kiểu (face) trong một tệp phông; có nhớ đệm theo kích thước và ngày sửa.
static NSArray<AACFontFace *> *AACFacesForPath(NSString *path) {
    if (!path.length) return @[];
    NSDictionary *at = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    NSString *stamp = [NSString stringWithFormat:@"%llu-%.3f", at.fileSize, at.fileModificationDate.timeIntervalSince1970];
    @synchronized ([NSFileManager class]) {
        if (!gFaceCache) { gFaceCache = [NSMutableDictionary new]; gFaceStamp = [NSMutableDictionary new]; }
        NSArray *hit = gFaceCache[path];
        if (hit && [gFaceStamp[path] isEqualToString:stamp]) return hit;
    }
    NSMutableArray<AACFontFace *> *r = [NSMutableArray array];
    AACCTDescFn fn = (AACCTDescFn)dlsym(RTLD_DEFAULT, "CTFontManagerCreateFontDescriptorsFromURL");
    CFArrayRef arr = fn ? fn((__bridge CFURLRef)[NSURL fileURLWithPath:path]) : NULL;
    if (arr) {
        for (CFIndex i = 0; i < CFArrayGetCount(arr); i++) {
            CTFontDescriptorRef d = (CTFontDescriptorRef)CFArrayGetValueAtIndex(arr, i);
            NSString *ps = AACCTDescStr(d, kCTFontNameAttribute);
            if (!ps.length) continue;
            AACFontFace *f = [AACFontFace new];
            f.file = path.lastPathComponent;
            f.ps = ps;
            NSString *fam = AACCTDescStr(d, kCTFontFamilyNameAttribute);
            f.family = fam.length ? fam : ps;
            NSString *st = AACCTDescStr(d, kCTFontStyleNameAttribute);
            f.style = st.length ? st : @"Regular";
            f.rank = AACStyleRank(f.style);
            [r addObject:f];
        }
        CFRelease(arr);
    }
    @synchronized ([NSFileManager class]) {
        gFaceCache[path] = r;
        gFaceStamp[path] = stamp;
    }
    return r;
}

static NSArray<AACFontFamily *> *AACFontFamilies(void) {
    NSMutableDictionary<NSString *, AACFontFamily *> *map = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *dir = AACFontsDir();
    for (NSString *file in AACFontFiles()) {
        for (AACFontFace *f in AACFacesForPath([dir stringByAppendingPathComponent:file])) {
            if ([seen containsObject:f.ps.lowercaseString]) continue;
            [seen addObject:f.ps.lowercaseString];
            NSString *k = f.family.lowercaseString;
            AACFontFamily *fam = map[k];
            if (!fam) { fam = [AACFontFamily new]; fam.name = f.family; fam.faces = [NSMutableArray array]; map[k] = fam; }
            [fam.faces addObject:f];
        }
    }
    NSArray *all = [map.allValues sortedArrayUsingComparator:^NSComparisonResult(AACFontFamily *a, AACFontFamily *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    for (AACFontFamily *fam in all) {
        [fam.faces sortUsingComparator:^NSComparisonResult(AACFontFace *a, AACFontFace *b) {
            if (a.rank != b.rank) return a.rank < b.rank ? NSOrderedAscending : NSOrderedDescending;
            return [a.style localizedCaseInsensitiveCompare:b.style];
        }];
    }
    return all;
}

static AACFontFace *AACFamilyRepFace(AACFontFamily *fam) {
    AACFontFace *best = nil;
    int bd = INT_MAX;
    for (AACFontFace *f in fam.faces) {
        int d = abs(f.rank - 800);
        if (d < bd) { bd = d; best = f; }
    }
    return best ? best : fam.faces.firstObject;
}

// Đăng ký mọi phông đã thêm để xem trước trong trình quản lý (chỉ trong tiến trình hiện tại, mỗi tệp một lần).
static void AACFontRegisterAll(void) {
    static NSMutableSet *done;
    NSString *dir = AACFontsDir();
    @synchronized ([NSFileManager class]) {
        if (!done) done = [NSMutableSet new];
        for (NSString *f in AACFontFiles()) {
            if ([done containsObject:f]) continue;
            [done addObject:f];
            AACFontRegister([dir stringByAppendingPathComponent:f]);
        }
    }
}

static UIFont *AACPreviewFont(NSString *ps, CGFloat size) {
    if (!ps.length) return nil;
    AAC_FONT_INNER_SCOPE;
    return [UIFont fontWithName:ps size:size];
}

static NSString *AACFontSelectedPS(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSString *ps = [d stringForKey:kFontPSKey];
    if (ps.length) return ps;
    NSString *file = [d stringForKey:kFontFileKey].lastPathComponent;
    if (file.length) return AACFacesForPath([AACFontsDir() stringByAppendingPathComponent:file]).firstObject.ps;
    return nil;
}

static void AACFontSelect(NSString *file, NSString *ps) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d removeObjectForKey:kFontFamKey];
    [d removeObjectForKey:kFontFacesKey];
    [d setObject:ps forKey:kFontPSKey];
    if (file.length) [d setObject:file forKey:kFontFileKey]; else [d removeObjectForKey:kFontFileKey];
    [d setBool:YES forKey:kFontOnKey];
}

// Dùng cả họ: mọi kiểu (Thin…Black, nghiêng) được dùng theo độ đậm của chữ gốc.
static void AACFontSelectFamily(AACFontFamily *fam) {
    if (!fam.faces.count) return;
    NSMutableArray *arr = [NSMutableArray array];
    for (AACFontFace *f in fam.faces) {
        if (!f.ps.length) continue;
        [arr addObject:@{ @"ps": f.ps, @"file": f.file ?: @"", @"rank": @(f.rank) }];
    }
    AACFontFace *rep = AACFamilyRepFace(fam);
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:fam.name forKey:kFontFamKey];
    [d setObject:arr forKey:kFontFacesKey];
    [d setObject:rep.ps forKey:kFontPSKey];
    if (rep.file.length) [d setObject:rep.file forKey:kFontFileKey];
    [d setBool:YES forKey:kFontOnKey];
}

static BOOL AACFontFamilyActive(NSString *famName) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSString *cur = [d stringForKey:kFontFamKey];
    return [d boolForKey:kFontOnKey] && cur.length && (!famName || [cur isEqualToString:famName]);
}

// Tên phông đang dùng để hiển thị; trả về nil khi chưa bật hoặc chưa chọn.
static NSString *AACFontCurrentTitle(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (![d boolForKey:kFontOnKey]) return nil;
    if (AACFontFamilyActive(nil)) return [NSString stringWithFormat:@"%@ · %@", [d stringForKey:kFontFamKey], AACL(@"Tất cả kiểu")];
    NSString *ps = AACFontSelectedPS();
    if (!ps.length) return nil;
    for (AACFontFamily *fam in AACFontFamilies()) {
        for (AACFontFace *f in fam.faces) if ([f.ps isEqualToString:ps]) return [NSString stringWithFormat:@"%@ %@", fam.name, f.style];
    }
    UIFont *f = AACPreviewFont(ps, 12);
    if (!f) return nil;
    return [NSString stringWithFormat:@"%@ · %@", f.familyName ?: ps, ps];
}

// ---- Nhập phông
static NSString *AACUniqueFontName(NSString *name, NSMutableSet *used) {
    NSString *base = name.stringByDeletingPathExtension;
    NSString *ext = name.pathExtension;
    NSString *n = name;
    int i = 2;
    while ([used containsObject:n.lowercaseString]) n = [NSString stringWithFormat:@"%@ %d.%@", base, i++, ext];
    [used addObject:n.lowercaseString];
    return n;
}

static void AACImportBytes(NSData *data, NSString *name, NSMutableSet *used, AACImpStat *st, int depth) {
    const uint8_t *b = (const uint8_t *)data.bytes;
    size_t n = data.length;
    if (n < 16) { st->bad++; return; }
    uint32_t tag = AACBE32(b);
    NSString *ext = name.pathExtension.lowercaseString;
    NSString *base = name.lastPathComponent.stringByDeletingPathExtension;
    if (!base.length) base = @"Font";

    if (tag == 0x504B0304u) {
        if (depth >= 2) return;
        size_t pos = 0;
        size_t cnt = AACZipOpen(b, n, &pos);
        AACZipEnt e;
        for (size_t i = 0; i < cnt && AACZipNext(b, n, &pos, &e); i++) {
            @autoreleasepool {
                NSString *en = [[NSString alloc] initWithBytes:e.name length:e.nlen encoding:NSUTF8StringEncoding];
                if (!en.length) en = [[NSString alloc] initWithBytes:e.name length:e.nlen encoding:NSISOLatin1StringEncoding];
                if (!en.length || [en hasSuffix:@"/"] || [en hasPrefix:@"__MACOSX"] || [en.lastPathComponent hasPrefix:@"."]) continue;
                if (!AACFontExtOK(en.pathExtension.lowercaseString)) continue;
                size_t len = 0;
                uint8_t *buf = AACZipExtract(b, n, &e, &len);
                if (!buf) { st->bad++; continue; }
                NSData *d = [NSData dataWithBytesNoCopy:buf length:len freeWhenDone:YES];
                AACImportBytes(d, en.lastPathComponent, used, st, depth + 1);
            }
        }
        return;
    }

    NSData *out = nil;
    NSString *oext = nil;
    if (tag == 0x774F4646u) {
        size_t ol = 0;
        uint8_t *buf = AACWoffToSfnt(b, n, &ol);
        if (!buf) { st->bad++; return; }
        out = [NSData dataWithBytesNoCopy:buf length:ol freeWhenDone:YES];
        oext = (AACBE32(b + 4) == 0x4F54544Fu) ? @"otf" : @"ttf";
    } else if (tag == 0x774F4632u) {
        st->woff2++;
        return;
    } else if (tag == 0x00010000u || tag == 0x74727565u || tag == 0x4F54544Fu || tag == 0x74746366u || tag == 0x74797031u) {
        out = data;
        if ([ext isEqualToString:@"ttf"] || [ext isEqualToString:@"otf"] || [ext isEqualToString:@"ttc"] || [ext isEqualToString:@"otc"]) oext = ext;
        else oext = (tag == 0x4F54544Fu) ? @"otf" : (tag == 0x74746366u ? @"ttc" : @"ttf");
    } else if ([ext isEqualToString:@"dfont"]) {
        out = data;
        oext = @"dfont";
    } else {
        st->bad++;
        return;
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *fn = AACUniqueFontName([base stringByAppendingPathExtension:oext], used);
    NSString *dest = [AACFontsDir() stringByAppendingPathComponent:fn];
    [fm removeItemAtPath:dest error:nil];
    AACFacesInvalidate(dest);
    if (![out writeToFile:dest atomically:YES]) { st->bad++; return; }
    if (AACFacesForPath(dest).count == 0) {
        [fm removeItemAtPath:dest error:nil];
        AACFacesInvalidate(dest);
        st->bad++;
        return;
    }
    AACFontRegister(dest);
    st->saved++;
}

// Duyệt cả thư mục (kể cả thư mục con). coord = YES: đọc từng tệp có điều phối (tải tệp iCloud về trước khi đọc).
// Không gọi coord = YES khi đang ở trong một lần điều phối thư mục khác (điều phối lồng nhau có thể treo).
static void AACImportFolder(NSURL *folder, NSMutableSet *used, AACImpStat *st, BOOL coord) {
    NSDirectoryEnumerator *en = [NSFileManager.defaultManager enumeratorAtURL:folder
        includingPropertiesForKeys:@[NSURLIsRegularFileKey]
        options:0
        errorHandler:^BOOL(NSURL *u, NSError *e) { return YES; }];
    for (NSURL *u in en) {
        @autoreleasepool {
            NSString *name = u.lastPathComponent;
            // Tệp iCloud chưa tải về có dạng ".Ten.ttf.icloud": yêu cầu tải và bỏ qua lần này.
            if ([name hasPrefix:@"."] && [name.pathExtension.lowercaseString isEqualToString:@"icloud"]) {
                NSString *real = [[name substringFromIndex:1] stringByDeletingPathExtension];
                if (AACFontExtOK(real.pathExtension.lowercaseString)) {
                    st->seen++;
                    NSURL *ru = [u.URLByDeletingLastPathComponent URLByAppendingPathComponent:real];
                    [NSFileManager.defaultManager startDownloadingUbiquitousItemAtURL:ru error:nil];
                    __block NSData *d = nil;
                    if (coord) {
                        NSFileCoordinator *fc = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                        [fc coordinateReadingItemAtURL:ru options:0 error:nil byAccessor:^(NSURL *nu) {
                            d = [NSData dataWithContentsOfURL:nu options:0 error:nil];
                        }];
                    }
                    if (d) AACImportBytes(d, real, used, st, 0); else st->bad++;
                }
                continue;
            }
            if ([name hasPrefix:@"."]) continue;
            NSNumber *reg = nil;
            [u getResourceValue:&reg forKey:NSURLIsRegularFileKey error:nil];
            if (!reg.boolValue || !AACFontExtOK(u.pathExtension.lowercaseString)) continue;
            st->seen++;
            __block NSData *d = [NSData dataWithContentsOfURL:u options:0 error:nil];
            if (!d && coord) {
                NSFileCoordinator *fc = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                [fc coordinateReadingItemAtURL:u options:0 error:nil byAccessor:^(NSURL *nu) {
                    d = [NSData dataWithContentsOfURL:nu options:0 error:nil];
                }];
            }
            if (!d) { st->bad++; continue; }
            AACImportBytes(d, name, used, st, 0);
        }
    }
}

// Ứng dụng có bị ký lại với mã khác bundle ID không (đọc application-identifier của chính tiến trình).
static BOOL AACSignedIDMismatch(void) {
    static int cached = -1;
    if (cached >= 0) return cached == 1;
    cached = 0;
    void *sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY);
    typedef CFTypeRef (*AACSecCreateFn)(CFAllocatorRef);
    typedef CFTypeRef (*AACSecCopyFn)(CFTypeRef, CFStringRef, CFErrorRef *);
    AACSecCreateFn cr = sec ? (AACSecCreateFn)dlsym(sec, "SecTaskCreateFromSelf") : NULL;
    AACSecCopyFn cp = sec ? (AACSecCopyFn)dlsym(sec, "SecTaskCopyValueForEntitlement") : NULL;
    if (!cr || !cp) return NO;
    CFTypeRef task = cr(NULL);
    if (!task) return NO;
    CFTypeRef v = cp(task, CFSTR("application-identifier"), NULL);
    CFRelease(task);
    id aid = CFBridgingRelease(v);
    if (![aid isKindOfClass:NSString.class]) return NO;
    NSString *str = aid;
    NSRange dot = [str rangeOfString:@"."];
    NSString *signedID = dot.location != NSNotFound ? [str substringFromIndex:dot.location + 1] : str;
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (!bid.length || !signedID.length || [signedID hasSuffix:@"*"]) return NO;
    cached = [signedID isEqualToString:bid] ? 0 : 1;
    return cached == 1;
}

static void AACFontNotice(UIViewController *vc) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Mở lại ứng dụng")
        message:AACL(@"Đóng hẳn và mở lại ứng dụng để áp dụng phông chữ.") preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đã hiểu") style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:ac animated:YES completion:nil];
}


static NSArray<NSDictionary *> *AACLangCustom(void) {
    id a = [NSUserDefaults.standardUserDefaults objectForKey:kLangCustomKey];
    return [a isKindOfClass:NSArray.class] ? a : @[];
}

static void AACLangAddCustom(NSString *code, NSString *name, NSDictionary *table) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:table forKey:[kLangTablePfx stringByAppendingString:code]];
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *e in AACLangCustom()) {
        if (![e[@"code"] isEqual:code]) [a addObject:e];
    }
    [a addObject:@{ @"code": code, @"name": name }];
    [d setObject:a forKey:kLangCustomKey];
}

static void AACLangRemove(NSString *code) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *e in AACLangCustom()) {
        if (![e[@"code"] isEqual:code]) [a addObject:e];
    }
    [d setObject:a forKey:kLangCustomKey];
    [d removeObjectForKey:[kLangTablePfx stringByAppendingString:code]];
    if ([gLangCode isEqualToString:code]) AACLangSelect(@"vi");
}

static NSString *AACLangName(NSString *code) {
    if ([code isEqualToString:@"vi"]) return @"Tiếng Việt";
    if ([code isEqualToString:@"en"]) return @"English";
    for (NSDictionary *e in AACLangCustom()) {
        if ([e[@"code"] isEqual:code] && [e[@"name"] isKindOfClass:NSString.class]) return e[@"name"];
    }
    return code;
}

static NSString *AACLangNativeName(NSString *code) {
    NSLocale *loc = [NSLocale localeWithLocaleIdentifier:[code stringByReplacingOccurrencesOfString:@"-" withString:@"_"]];
    NSString *n = [loc displayNameForKey:NSLocaleIdentifier value:loc.localeIdentifier];
    return n.length ? [n capitalizedStringWithLocale:loc] : code;
}

static NSArray<NSString *> *AACLangCodes(void) {
    return @[@"ar", @"bg", @"bn", @"ca", @"cs", @"da", @"de", @"el", @"es", @"et", @"fa", @"fi", @"fr", @"he", @"hi", @"hr",
             @"hu", @"id", @"it", @"ja", @"ko", @"lt", @"lv", @"ms", @"nl", @"no", @"pl", @"pt", @"ro", @"ru", @"sk", @"sl",
             @"sq", @"sr", @"sv", @"th", @"tl", @"tr", @"uk", @"ur", @"zh-CN", @"zh-TW"];
}

static NSString *AACLangEncode(NSString *s) {
    NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    return [s stringByAddingPercentEncodingWithAllowedCharacters:ok] ?: @"";
}

static NSString *AACLangProtect(NSString *s, NSMutableArray<NSString *> *ph) {
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"%l{0,2}[du@]" options:0 error:nil];
    NSArray<NSTextCheckingResult *> *ms = [re matchesInString:s options:0 range:NSMakeRange(0, s.length)];
    NSMutableString *out = [s mutableCopy];
    for (NSInteger i = (NSInteger)ms.count - 1; i >= 0; i--) {
        [out replaceCharactersInRange:ms[(NSUInteger)i].range withString:[NSString stringWithFormat:@"{%ld}", (long)i]];
    }
    for (NSTextCheckingResult *m in ms) [ph addObject:[s substringWithRange:m.range]];
    return out;
}

static NSString *AACLangRestore(NSString *t, NSArray<NSString *> *ph) {
    NSMutableString *out = [t mutableCopy];
    for (NSUInteger i = 0; i < ph.count; i++) {
        NSString *pat = [NSString stringWithFormat:@"\\{\\s*%lu\\s*\\}", (unsigned long)i];
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:0 error:nil];
        if ([re numberOfMatchesInString:out options:0 range:NSMakeRange(0, out.length)] == 0) return nil;
        [re replaceMatchesInString:out options:0 range:NSMakeRange(0, out.length)
                      withTemplate:[NSRegularExpression escapedTemplateForString:ph[i]]];
    }
    return out;
}

static NSUInteger AACLangPercentCount(NSString *s) {
    return [s componentsSeparatedByString:@"%"].count;
}

static void AACLangRun(NSArray<NSArray<NSString *> *> *chunks, NSUInteger idx, NSURL *url, NSMutableDictionary *out,
                       void (^done)(NSDictionary *table, NSString *err)) {
    if (idx >= chunks.count) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(out, nil); });
        return;
    }
    NSArray<NSString *> *chunk = chunks[idx];
    NSMutableArray<NSArray<NSString *> *> *phs = [NSMutableArray array];
    NSMutableString *body = [NSMutableString string];
    for (NSString *s in chunk) {
        NSMutableArray<NSString *> *ph = [NSMutableArray array];
        NSString *p = AACLangProtect(s, ph);
        [phs addObject:ph];
        if (body.length) [body appendString:@"&"];
        [body appendFormat:@"q=%@", AACLangEncode(p)];
    }
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:url];
    rq.HTTPMethod = @"POST";
    rq.timeoutInterval = 20;
    [rq setValue:@"application/x-www-form-urlencoded; charset=UTF-8" forHTTPHeaderField:@"Content-Type"];
    rq.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    [[NSURLSession.sharedSession dataTaskWithRequest:rq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSString *fail = nil;
        NSInteger st = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        id json = nil;
        if (err) fail = err.localizedDescription;
        else if (st != 200) fail = [NSString stringWithFormat:@"HTTP %ld", (long)st];
        else {
            json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if (chunk.count == 1 && [json isKindOfClass:NSArray.class] && [(NSArray *)json count] > 0 &&
                [[(NSArray *)json firstObject] isKindOfClass:NSString.class]) json = @[ [(NSArray *)json firstObject] ];
            if (![json isKindOfClass:NSArray.class] || [(NSArray *)json count] != chunk.count) fail = @"bad response";
        }
        if (fail) {
            dispatch_async(dispatch_get_main_queue(), ^{ done(nil, fail); });
            return;
        }
        for (NSUInteger i = 0; i < chunk.count; i++) {
            id item = ((NSArray *)json)[i];
            if ([item isKindOfClass:NSArray.class]) item = [(NSArray *)item firstObject];
            if (![item isKindOfClass:NSString.class] || ![(NSString *)item length]) continue;
            NSString *r = AACLangRestore(item, phs[i]);
            if (r.length && AACLangPercentCount(r) == AACLangPercentCount(chunk[i])) out[chunk[i]] = r;
        }
        AACLangRun(chunks, idx + 1, url, out, done);
    }] resume];
}

static void AACLangTranslate(NSString *code, void (^done)(NSDictionary *table, NSString *err)) {
    NSArray<NSString *> *src = [AACLangEnglish().allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray<NSArray<NSString *> *> *chunks = [NSMutableArray array];
    NSMutableArray<NSString *> *cur = [NSMutableArray array];
    NSUInteger bytes = 0;
    for (NSString *s in src) {
        NSUInteger b = s.length * 3 + 8;
        if (cur.count && (cur.count >= 20 || bytes + b > 6000)) {
            [chunks addObject:cur];
            cur = [NSMutableArray array];
            bytes = 0;
        }
        [cur addObject:s];
        bytes += b;
    }
    if (cur.count) [chunks addObject:cur];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://translate.googleapis.com/translate_a/t?client=gtx&sl=vi&tl=%@", AACLangEncode(code)]];
    if (!url) { done(nil, @"bad code"); return; }
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    AACLangRun(chunks, 0, url, out, ^(NSDictionary *table, NSString *err) {
        if (table && table.count < src.count / 2) { done(nil, @"bad response"); return; }
        done(table, err);
    });
}

static BOOL AACSugEligible(id t) {
    if (!gForceSug || !t) return NO;
    @try {
        SEL sSec = @selector(isSecureTextEntry), sKt = @selector(keyboardType), sCt = @selector(textContentType);
        if ([t respondsToSelector:sSec] && ((BOOL (*)(id, SEL))objc_msgSend)(t, sSec)) return NO;
        if ([t respondsToSelector:sKt]) {
            NSInteger kt = ((NSInteger (*)(id, SEL))objc_msgSend)(t, sKt);
            if (kt == UIKeyboardTypeASCIICapable || kt == UIKeyboardTypeURL || kt == UIKeyboardTypeNumberPad ||
                kt == UIKeyboardTypePhonePad || kt == UIKeyboardTypeNamePhonePad || kt == UIKeyboardTypeEmailAddress ||
                kt == UIKeyboardTypeDecimalPad || kt == UIKeyboardTypeASCIICapableNumberPad) return NO;
        }
        if ([t respondsToSelector:sCt]) {
            id ct = ((id (*)(id, SEL))objc_msgSend)(t, sCt);
            if ([ct isKindOfClass:NSString.class]) {
                NSString *l = [(NSString *)ct lowercaseString];
                if ([l containsString:@"user"] || [l containsString:@"pass"] || [l containsString:@"code"] ||
                    [l containsString:@"email"] || [l containsString:@"url"] || [l containsString:@"tel"] ||
                    [l containsString:@"card"]) return NO;
            }
        }
    } @catch (__unused id x) { return NO; }
    return YES;
}

static IMP gSugTrAC, gSugTrSC, gSugWkAC, gSugWkSC;

#define AAC_SUG_FN(NAME, ORIG) \
static NSInteger NAME(id self, SEL _cmd) { \
    NSInteger o = ORIG ? ((NSInteger (*)(id, SEL))ORIG)(self, _cmd) : 0; \
    return (o == 1 && AACSugEligible(self)) ? 2 : o; \
}
AAC_SUG_FN(new_sugTrAC, gSugTrAC)
AAC_SUG_FN(new_sugTrSC, gSugTrSC)
AAC_SUG_FN(new_sugWkAC, gSugWkAC)
AAC_SUG_FN(new_sugWkSC, gSugWkSC)

static void AACInstallForceSuggest(void) {
    static BOOL trDone, wkDone;
    if (!trDone) {
        Class c = NSClassFromString(@"UITextInputTraits");
        if (c && class_getInstanceMethod(c, @selector(autocorrectionType))) {
            trDone = YES;
            MSHookMessageEx(c, @selector(autocorrectionType), (IMP)new_sugTrAC, &gSugTrAC);
            MSHookMessageEx(c, @selector(spellCheckingType),  (IMP)new_sugTrSC, &gSugTrSC);
        }
    }
    if (!wkDone) {
        Class c = NSClassFromString(@"WKContentView");
        if (c && class_getInstanceMethod(c, @selector(autocorrectionType))) {
            wkDone = YES;
            MSHookMessageEx(c, @selector(autocorrectionType), (IMP)new_sugWkAC, &gSugWkAC);
            MSHookMessageEx(c, @selector(spellCheckingType),  (IMP)new_sugWkSC, &gSugWkSC);
        }
    }
}

// ============================================================================
// Dịch dylib ngoài (mọi ngôn ngữ → Việt)
// Hook các hàm đặt chữ của UIKit. Ngôn ngữ gốc được Google Translate tự nhận diện
// (Trung, Anh, Nhật, Hàn, Nga, Thái, Ả Rập, Pháp, Tây Ban Nha…). Chữ đầu mỗi câu
// của bản dịch tiếng Việt luôn được viết hoa.
// Chỉ dịch chuỗi của dylib đã chọn (quét __cstring/__ustring của dylib đó),
// hoặc mọi chữ không phải Latin nếu không chọn dylib. Bản dịch lấy từ Google Translate,
// lưu lại trên thiết bị; có thể nhập bản dịch riêng (.json / .strings).
// ============================================================================

static NSString *const kExtOnKey    = @"AccentColorAll_ExtTransOn";
static NSString *const kExtDylibKey = @"AccentColorAll_ExtTransDylib";
static NSString *const kExtDylibsKey = @"AccentColorAll_ExtTransDylibs";
static NSString *const kExtEngineKey = @"AccentColorAll_ExtEngine";

#if __LP64__
typedef struct mach_header_64 AACExtMH;
#else
typedef struct mach_header AACExtMH;
#endif

static BOOL gExtOn;
static NSInteger gExtEngine;                 // 0 = Google Translate, 1 = Yandex Translate, 2 = Bing (Microsoft) Translator
static BOOL gExtPatchSrc;                    // vá thẳng chuỗi hằng CFString (đi cùng công tắc “Dịch dylib ngoài”)
static BOOL gExtPatchTrail;
static NSMutableSet<NSNumber *> *gExtPatched;
static volatile int32_t gExtPatchPending;
static NSArray<NSString *> *gExtDylibs;
static NSSet<NSString *> *gExtDylibKeys;
static NSMutableSet<NSString *> *gExtFoundNames;
static NSMutableDictionary *gExtCache;
static NSMutableDictionary *gExtUser;
static NSMutableSet *gExtSet;
static NSMutableArray *gExtFmt;
static NSArray<NSString *> *gExtSub;
static NSMutableDictionary *gExtMemo;
static NSMutableSet *gExtMiss;
static NSMutableArray<NSString *> *gExtQueue;
static NSMutableSet *gExtQueued;
static NSMutableDictionary *gExtFailed;
static BOOL gExtFlushPending, gExtRefreshPending, gExtSavePending, gExtHooked;
static int gExtInFlight;                     // số yêu cầu dịch đang chạy song song
#define AAC_EXT_MAX_INFLIGHT 2
static NSMutableDictionary *gExtRetry;       // số lần thử lại khi lỗi mạng
static BOOL gExtAutoPending;
static BOOL gExtRefreshTrail;
static CFAbsoluteTime gExtRefreshLast;
static uint32_t gExtScanCount;
static NSMapTable *gExtClsMemo;
static __thread int gExtEditDepth;
static NSMutableSet *gExtLearn;
static BOOL gExtLearnPending;
static NSMutableArray *gExtPend;
static __thread int gExtLocDepth;

static id AACExtLock(void) {
    static NSObject *o;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ o = [NSObject new]; });
    return o;
}

static NSString *AACExtDir(void) {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *base = paths.firstObject;
    if (!base.length) base = NSTemporaryDirectory();
    NSString *dir = [base stringByAppendingPathComponent:@"AccentColorAll"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSMutableDictionary *AACExtLoadFile(NSString *name) {
    NSData *d = [NSData dataWithContentsOfFile:[AACExtDir() stringByAppendingPathComponent:name]];
    id j = d.length ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    if ([j isKindOfClass:NSDictionary.class]) {
        for (id k in (NSDictionary *)j) {
            id v = ((NSDictionary *)j)[k];
            if ([k isKindOfClass:NSString.class] && [v isKindOfClass:NSString.class]) m[k] = v;
        }
    }
    return m;
}

static void AACExtWriteFile(NSString *name, NSDictionary *d) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    if (data) [data writeToFile:[AACExtDir() stringByAppendingPathComponent:name] atomically:YES];
}

static void AACExtSaveSoon(void) {
    @synchronized (AACExtLock()) {
        if (gExtSavePending) return;
        gExtSavePending = YES;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        NSDictionary *c = nil, *u = nil;
        NSMutableDictionary *lr = [NSMutableDictionary dictionary];
        @synchronized (AACExtLock()) {
            gExtSavePending = NO;
            c = [gExtCache copy];
            u = [gExtUser copy];
            for (NSString *lk in gExtLearn) lr[lk] = @"1";
        }
        @try {
            AACExtWriteFile(@"ExtTrans.json", c ?: @{});
            AACExtWriteFile(@"ExtUser.json", u ?: @{});
            AACExtWriteFile(@"ExtLearn.json", lr);
        } @catch (__unused id x) {}
    });
}

// Chữ thuộc bảng chữ khác Latin (Hán, Nhật, Hàn, Nga, Thái, Ả Rập, Do Thái, Ấn Độ…)
static BOOL AACExtHasForeign(NSString *s) {
    NSUInteger n = s.length;
    if (!n || n > 4000) return NO;
    unichar buf[256];
    NSUInteger greek = 0;
    for (NSUInteger off = 0; off < n; off += 256) {
        NSUInteger len = MIN((NSUInteger)256, n - off);
        [s getCharacters:buf range:NSMakeRange(off, len)];
        for (NSUInteger i = 0; i < len; i++) {
            unichar c = buf[i];
            if (c < 0x0370) continue;
            if (c <= 0x03FF) { if (++greek >= 3) return YES; continue; }
            if (c <= 0x052F) return YES;                                   // Cyrillic
            if (c >= 0x0530 && c <= 0x10FF) return YES;                    // Armenian … Georgian (Hebrew, Arabic, Indic, Thai, Tibetan, Myanmar)
            if (c >= 0x1100 && c <= 0x139F) return YES;                    // Hangul Jamo, Ethiopic
            if (c >= 0x1780 && c <= 0x18AF) return YES;                    // Khmer, Mongolian
            if (c >= 0x2E80 && c <= 0x2FDF) return YES;                    // CJK radicals
            if (c >= 0x3040 && c <= 0x30FF) return YES;                    // Hiragana, Katakana
            if (c >= 0x3100 && c <= 0x31FF) return YES;                    // Bopomofo, Hangul compat, Kanbun
            if (c >= 0x3400 && c <= 0x4DBF) return YES;                    // CJK ext A
            if (c >= 0x4E00 && c <= 0x9FFF) return YES;                    // CJK
            if (c >= 0xAC00 && c <= 0xD7AF) return YES;                    // Hangul
            if (c >= 0xF900 && c <= 0xFAFF) return YES;                    // CJK compat
            if (c >= 0xFB50 && c <= 0xFDFF) return YES;                    // Arabic presentation A
            if (c >= 0xFE70 && c <= 0xFEFF) return YES;                    // Arabic presentation B
            if (c >= 0xFF66 && c <= 0xFF9F) return YES;                    // halfwidth Katakana
            if (c >= 0xFFA0 && c <= 0xFFDC) return YES;                    // halfwidth Hangul
        }
    }
    return NO;
}

// Câu/cụm chữ Latin (Anh, Pháp, Tây Ban Nha, Indonesia…) trông giống chữ hiển thị cho người dùng,
// không phải tên hàm / đường dẫn / mã. Chữ tiếng Việt (có đ, ă, ơ, ư, dấu mở rộng) bị loại.
static BOOL AACExtLatinPhrase(NSString *s) {
    NSUInteger n = s.length;
    if (n < 3 || n > 600) return NO;
    NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
    NSUInteger nl = 0, sp = 0, up0 = 0;
    BOOL singleOK = YES;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < 0x20 && c != '\n') return NO;
        if (c == '_' || c == '\\' || c == '/' || c == '<' || c == '>' || c == '{' || c == '}' ||
            c == '[' || c == ']' || c == '|' || c == '=' || c == ';' || c == '$' || (c == '@' && (i == 0 || [s characterAtIndex:i - 1] != '%')) || c == '#') return NO;
        if (c == ':' && i + 1 < n && [s characterAtIndex:i + 1] != ' ' && [s characterAtIndex:i + 1] != '\n') return NO;
        if (c == 0x0110 || c == 0x0111 || c == 0x0102 || c == 0x0103 || c == 0x01A0 || c == 0x01A1 ||
            c == 0x01AF || c == 0x01B0 || (c >= 0x1EA0 && c <= 0x1EF9)) return NO;
        if (c == ' ' || c == '\n') { sp++; singleOK = NO; continue; }
        if ([letters characterIsMember:c]) {
            nl++;
            if (i == 0 && c >= 'A' && c <= 'Z') up0 = 1;
            else if (i > 0 && c >= 'A' && c <= 'Z') singleOK = NO;
        }
    }
    if (nl < 2 || nl * 2 < n - sp) return NO;
    if (sp == 0) return up0 == 1 && singleOK && n <= 24;   // một từ: chỉ nhận dạng “Settings”, “Cancel”
    return YES;
}

static volatile BOOL gExtLatinOn;

static void AACExtEnsureScan(void);
static void AACExtAutoSoon(void);

// Chuỗi này có cần dịch không (chữ ngoại ngữ, hoặc chữ Latin của dylib đã chọn / bản dịch nhập tay)
static BOOL AACExtNeeds(NSString *s) {
    if (![s isKindOfClass:NSString.class] || !s.length) return NO;
    if (AACExtHasForeign(s)) return YES;
    if (!gExtLatinOn || s.length > 600) return NO;
    @synchronized (AACExtLock()) {
        if (gExtUser[s]) return YES;
        if (!gExtDylibs.count) return NO;
        AACExtEnsureScan();
        return [gExtSet containsObject:s] || [gExtLearn containsObject:s];
    }
}

// Làm sạch bản dịch: giải mã thực thể HTML (&#39; &quot; …), bỏ ký tự vô hình / khoảng trắng lạ,
// rồi đưa về dạng dựng sẵn (NFC) để mọi dấu tiếng Việt luôn hiển thị đúng, không bị rơi hoặc nhân đôi chữ.
static NSString *AACExtClean(NSString *t) {
    if (![t isKindOfClass:NSString.class] || !t.length || t.length > 3000) return t;
    NSString *r = t;
    if ([r rangeOfString:@"&"].location != NSNotFound) {
        NSMutableString *m = [r mutableCopy];
        NSArray<NSString *> *pairs = @[ @"&#39;", @"'", @"&#x27;", @"'", @"&apos;", @"'", @"&quot;", @"\"", @"&#34;", @"\"",
                                        @"&lt;", @"<", @"&gt;", @">", @"&nbsp;", @" ", @"&amp;", @"&" ];
        for (NSUInteger i = 0; i + 1 < pairs.count; i += 2) {
            [m replaceOccurrencesOfString:pairs[i] withString:pairs[i + 1] options:0 range:NSMakeRange(0, m.length)];
        }
        r = m;
    }
    NSUInteger n = r.length;
    BOOL dirty = NO;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [r characterAtIndex:i];
        if (c == 0x00AD || c == 0x00A0 || c == 0x202F || (c >= 0x200B && c <= 0x200F) || c == 0x2060 || c == 0xFEFF) { dirty = YES; break; }
    }
    if (dirty) {
        NSMutableString *m = [NSMutableString stringWithCapacity:n];
        for (NSUInteger i = 0; i < n; i++) {
            unichar c = [r characterAtIndex:i];
            if (c == 0x00A0 || c == 0x202F) { [m appendString:@" "]; continue; }
            if (c == 0x00AD || (c >= 0x200B && c <= 0x200F) || c == 0x2060 || c == 0xFEFF) continue;
            [m appendString:[NSString stringWithCharacters:&c length:1]];
        }
        r = m;
    }
    NSString *nfc = [r precomposedStringWithCanonicalMapping];
    return nfc.length ? nfc : r;
}

// Chữ liền kề có cần chèn khoảng trắng khi ghép cụm đã dịch vào giữa câu không (không áp dụng cho khoảng trắng / dấu câu)
static BOOL AACExtGlueNeeded(unichar c) {
    static NSCharacterSet *skip;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *m = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
        [m formUnionWithCharacterSet:NSCharacterSet.punctuationCharacterSet];
        [m formUnionWithCharacterSet:NSCharacterSet.symbolCharacterSet];
        skip = [m copy];
    });
    return ![skip characterIsMember:c];
}

// Cụm đã dịch nằm giữa câu thì chữ đầu viết thường (giữ nguyên từ viết tắt / tên riêng như URL, Wi-Fi)
static NSString *AACExtMidCase(NSString *p) {
    if (p.length < 2) return p;
    NSCharacterSet *up = NSCharacterSet.uppercaseLetterCharacterSet;
    NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    if (![up characterIsMember:[p characterAtIndex:0]]) return p;
    for (NSUInteger j = 1; j < p.length; j++) {
        unichar d = [p characterAtIndex:j];
        if ([ws characterIsMember:d]) break;
        if ([up characterIsMember:d]) return p;
    }
    NSString *lo = [[p substringToIndex:1] lowercaseString];
    if (lo.length != 1) return p;
    return [lo stringByAppendingString:[p substringFromIndex:1]];
}

// Viết hoa chữ cái đầu mỗi câu của bản dịch tiếng Việt.
static NSString *AACExtCap(NSString *t) {
    t = AACExtClean(t);
    NSUInteger n = t.length;
    if (!n || n > 1500) return t;
    NSCharacterSet *lower = NSCharacterSet.lowercaseLetterCharacterSet;
    NSCharacterSet *upper = NSCharacterSet.uppercaseLetterCharacterSet;
    NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
    NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSMutableString *m = nil;
    BOOL need = YES;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [t characterAtIndex:i];
        if (need) {
            if ([lower characterIsMember:c]) {
                BOOL skip = NO;
                for (NSUInteger j = i; j < n; j++) {
                    unichar d = [t characterAtIndex:j];
                    if ([ws characterIsMember:d]) break;
                    if (d == '/' || d == '@' || d == '_' || d == '\\' || d == '#') { skip = YES; break; }
                    if (j > i && [upper characterIsMember:d]) { skip = YES; break; }
                }
                if (!skip) {
                    NSString *up = [[NSString stringWithCharacters:&c length:1] uppercaseString];
                    if (up.length == 1) {
                        if (!m) m = [t mutableCopy];
                        [m replaceCharactersInRange:NSMakeRange(i, 1) withString:up];
                    }
                }
                need = NO;
            } else if ([letters characterIsMember:c] || (c >= '0' && c <= '9') || c == '%') {
                need = NO;
            }
        }
        if (c == '\n') {
            need = YES;
        } else if ((c == '.' || c == '!' || c == '?' || c == 0x2026 || c == 0x3002 || c == 0xFF01 || c == 0xFF1F) &&
                   i + 1 < n && [ws characterIsMember:[t characterAtIndex:i + 1]]) {
            need = YES;
        }
    }
    return m ? [m copy] : t;
}

// Chữ của tweak này ở ngôn ngữ giao diện khác (nhật, hàn…) không được dịch ngược.
static BOOL AACExtOwnText(NSString *s) {
    NSDictionary *tbl = gLangTable;
    if (!tbl.count) return NO;
    static NSDictionary *srcTbl;
    static NSSet *vals;
    @synchronized (AACExtLock()) {
        if (tbl != srcTbl) { srcTbl = tbl; vals = [NSSet setWithArray:tbl.allValues]; }
        return [vals containsObject:s];
    }
}

static NSRegularExpression *AACExtSpecRE(void) {
    static NSRegularExpression *re;
    static dispatch_once_t t;
    dispatch_once(&t, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"%%|%(?:\\d+\\$)?[-+ #0]*\\d*(?:\\.\\d+)?(?:hh|h|ll|l|z|q)?[@dDuUiIfFsScCxXoOeEgGp]"
                                                       options:0 error:nil];
    });
    return re;
}

static NSRegularExpression *AACExtMakeFmt(NSString *s, NSUInteger *outCount) {
    if ([s rangeOfString:@"%"].location == NSNotFound) return nil;
    NSMutableString *pat = [NSMutableString stringWithString:@"^"];
    NSUInteger last = 0, cnt = 0;
    for (NSTextCheckingResult *m in [AACExtSpecRE() matchesInString:s options:0 range:NSMakeRange(0, s.length)]) {
        NSString *lit = [s substringWithRange:NSMakeRange(last, m.range.location - last)];
        [pat appendString:[NSRegularExpression escapedPatternForString:lit]];
        if ([[s substringWithRange:m.range] isEqualToString:@"%%"]) [pat appendString:@"%"];
        else { [pat appendString:@"(.*?)"]; cnt++; }
        last = NSMaxRange(m.range);
    }
    if (!cnt) return nil;
    [pat appendString:[NSRegularExpression escapedPatternForString:[s substringFromIndex:last]]];
    [pat appendString:@"$"];
    if (outCount) *outCount = cnt;
    return [NSRegularExpression regularExpressionWithPattern:pat options:NSRegularExpressionDotMatchesLineSeparators error:nil];
}

static void AACExtRebuildSub(void) {
    NSMutableSet *all = [NSMutableSet set];
    if (gExtDylibs.count) {
        for (NSString *s in gExtSet) {
            if (s.length >= 2 && [s rangeOfString:@"%"].location == NSNotFound && AACExtHasForeign(s)) [all addObject:s];
        }
        for (NSString *ls in gExtLearn) {
            if (ls.length >= 2 && [ls rangeOfString:@"%"].location == NSNotFound && AACExtHasForeign(ls)) [all addObject:ls];
        }
    }
    for (NSString *k in gExtUser) {
        if (k.length >= 2 && AACExtHasForeign(k)) [all addObject:k];
    }
    gExtLatinOn = gExtDylibs.count > 0 || gExtUser.count > 0;
    gExtSub = [all.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        if (a.length != b.length) return a.length > b.length ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
}

static void AACExtAddString(NSString *s, NSMutableSet *out) {
    if (!s || s.length < 1 || s.length > 600 || out.count >= 9000) return;
    if (AACExtHasForeign(s)) [out addObject:s];
    else if (out.count < 6000 && AACExtLatinPhrase(s)) [out addObject:s];
}

static void AACExtScanImage(const AACExtMH *mh, NSMutableSet *out) {
    unsigned long sz = 0;
    const char *cs = (const char *)getsectiondata(mh, "__TEXT", "__cstring", &sz);
    if (cs && sz) {
        const char *p = cs, *end = cs + sz;
        while (p < end) {
            size_t l = strnlen(p, (size_t)(end - p));
            if (l >= 3 && l <= 1200) {
                NSString *s = [[NSString alloc] initWithBytes:p length:l encoding:NSUTF8StringEncoding];
                if (s) AACExtAddString(s, out);
            }
            p += l + 1;
        }
    }
    sz = 0;
    const char *cn = (const char *)getsectiondata(mh, "__TEXT", "__const", &sz);
    if (cn && sz) {
        const char *p = cn, *end = cn + sz;
        while (p < end) {
            size_t l = strnlen(p, (size_t)(end - p));
            if (l >= 6 && l <= 1200) {
                NSString *s = [[NSString alloc] initWithBytes:p length:l encoding:NSUTF8StringEncoding];
                if (s && AACExtHasForeign(s) && out.count < 9000) [out addObject:s];
            }
            p += l + 1;
        }
    }
    sz = 0;
    const uint16_t *us = (const uint16_t *)getsectiondata(mh, "__TEXT", "__ustring", &sz);
    if (us && sz >= 2) {
        size_t n = sz / 2, i = 0;
        while (i < n) {
            size_t j = i;
            while (j < n && us[j]) j++;
            if (j > i && j - i <= 600) {
                NSString *s = [[NSString alloc] initWithCharacters:(const unichar *)(us + i) length:(NSUInteger)(j - i)];
                if (s) AACExtAddString(s, out);
            }
            i = j + 1;
        }
    }
}

// gọi khi đang giữ khoá. Quét lần lượt mọi dylib đã chọn (kể cả dylib nạp muộn).
static void AACExtEnsureScan(void) {
    if (!gExtDylibKeys.count || gExtFoundNames.count >= gExtDylibKeys.count) return;
    uint32_t c = _dyld_image_count();
    if (c == gExtScanCount) return;
    gExtScanCount = c;
    BOOL added = NO;
    for (uint32_t i = 0; i < c; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        NSString *full = [NSString stringWithUTF8String:nm];
        NSString *key = full.lastPathComponent.lowercaseString;
        if (!key.length || ![gExtDylibKeys containsObject:key] || [gExtFoundNames containsObject:key]) continue;
        const void *hdr = _dyld_get_image_header(i);
        if (!hdr) continue;
        NSMutableSet *out = [NSMutableSet set];
        AACExtScanImage((const AACExtMH *)hdr, out);
        [gExtFoundNames addObject:key];
        for (NSString *str in out) {
            if ([gExtSet containsObject:str]) continue;
            [gExtSet addObject:str];
            NSUInteger n = 0;
            NSRegularExpression *re = AACExtMakeFmt(str, &n);
            if (re) [gExtFmt addObject:@{ @"src": str, @"re": re, @"n": @(n) }];
        }
        added = YES;
    }
    if (!added) return;
    [gExtFmt sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        NSUInteger la = [x[@"src"] length], lb = [y[@"src"] length];
        if (la != lb) return la > lb ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    AACExtRebuildSub();
    [gExtMemo removeAllObjects];
    [gExtMiss removeAllObjects];
    AACExtAutoSoon();
}

static void AACExtKick(void);
static void AACExtPatchAll(void);

// Chuỗi đang hiện trên màn hình: đưa lên đầu hàng đợi để dịch ngay (không phải chờ phần dịch trước ở nền).
static void AACExtEnqueue(NSString *s) {
    if (!s.length || s.length > 600) return;
    @synchronized (AACExtLock()) {
        if (gExtUser[s] || gExtCache[s]) return;
        NSNumber *f = gExtFailed[s];
        if (f && CFAbsoluteTimeGetCurrent() - f.doubleValue < 30) return;
        if ([gExtQueued containsObject:s]) {
            NSUInteger at = [gExtQueue indexOfObject:s];
            if (at != NSNotFound && at > 0) {
                [gExtQueue removeObjectAtIndex:at];
                [gExtQueue insertObject:s atIndex:0];
            }
        } else {
            if (gExtQueue.count >= 9000) {
                [gExtQueued removeObject:gExtQueue.lastObject];
                [gExtQueue removeLastObject];
            }
            [gExtQueued addObject:s];
            [gExtQueue insertObject:s atIndex:0];
        }
    }
    AACExtKick();
}

// Dịch trước ở nền: xếp cuối hàng đợi.
static void AACExtEnqueueLow(NSString *s) {
    if (!s.length || s.length > 600) return;
    @synchronized (AACExtLock()) {
        if (gExtUser[s] || gExtCache[s] || [gExtQueued containsObject:s] || gExtQueue.count >= 9000) return;
        NSNumber *f = gExtFailed[s];
        if (f && CFAbsoluteTimeGetCurrent() - f.doubleValue < 30) return;
        [gExtQueued addObject:s];
        [gExtQueue addObject:s];
    }
    AACExtKick();
}

static void AACExtFlush(void);

static void AACExtKick(void) {
    @synchronized (AACExtLock()) {
        if (gExtFlushPending || gExtInFlight >= AAC_EXT_MAX_INFLIGHT || !gExtQueue.count) return;
        gExtFlushPending = YES;
    }
    // gom các chuỗi xuất hiện cùng lúc vào một yêu cầu, rồi gửi gần như ngay lập tức
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AACExtFlush(); });
}

static void AACExtScheduleRefresh(void);

// ---------------------------------------------------------------- Yandex Translate (không cần khoá)
static NSString *AACExtUCID(void) {
    static NSString *u;
    static dispatch_once_t t;
    dispatch_once(&t, ^{
        u = [[NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString];
    });
    return u;
}

static void AACExtYandexRun(NSArray<NSString *> *chunk, void (^done)(NSDictionary *table, NSString *err)) {
    NSMutableArray<NSArray<NSString *> *> *phs = [NSMutableArray array];
    NSMutableString *body = [NSMutableString stringWithString:@"lang=vi&format=text"];
    for (NSString *s in chunk) {
        NSMutableArray<NSString *> *ph = [NSMutableArray array];
        NSString *p = AACLangProtect(s, ph);
        [phs addObject:ph];
        [body appendFormat:@"&text=%@", AACLangEncode(p)];
    }
    NSString *us = [NSString stringWithFormat:@"https://translate.yandex.net/api/v1/tr.json/translate?id=%@-0-0&srv=android", AACExtUCID()];
    NSURL *url = [NSURL URLWithString:us];
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(nil, @"bad url"); });
        return;
    }
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:url];
    rq.HTTPMethod = @"POST";
    rq.timeoutInterval = 20;
    [rq setValue:@"application/x-www-form-urlencoded; charset=UTF-8" forHTTPHeaderField:@"Content-Type"];
    rq.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    [[NSURLSession.sharedSession dataTaskWithRequest:rq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        NSString *fail = nil;
        NSInteger st = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        id json = nil;
        if (err) fail = err.localizedDescription;
        else if (st != 200) fail = [NSString stringWithFormat:@"HTTP %ld", (long)st];
        else json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSArray *texts = nil;
        if (!fail) {
            if ([json isKindOfClass:NSDictionary.class]) {
                id code = ((NSDictionary *)json)[@"code"];
                id tx = ((NSDictionary *)json)[@"text"];
                if ([code respondsToSelector:@selector(integerValue)] && [code integerValue] == 200 && [tx isKindOfClass:NSArray.class]) texts = tx;
            }
            if (!texts || texts.count != chunk.count) fail = @"bad response";
        }
        if (!fail) {
            for (NSUInteger i = 0; i < chunk.count; i++) {
                id item = texts[i];
                if (![item isKindOfClass:NSString.class] || ![(NSString *)item length]) continue;
                NSString *r = AACLangRestore(item, phs[i]);
                if (r.length && AACLangPercentCount(r) == AACLangPercentCount(chunk[i])) out[chunk[i]] = r;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(fail ? nil : out, fail); });
    }] resume];
}

// ---------------------------------------------------------------- Bing / Microsoft Translator (không cần khoá)
// Lấy mã truy cập miễn phí của trình dịch Microsoft Edge (dùng chung máy dịch với Bing Translator),
// mã có hạn khoảng 10 phút nên được lưu lại 8 phút rồi xin mã mới.
static NSString *gExtBingTok;
static CFAbsoluteTime gExtBingTokAt;

static NSString *AACExtBingUA(void) {
    return @"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1 EdgiOS/120.0.2210.150";
}

static void AACExtBingToken(BOOL force, void (^done)(NSString *tok)) {
    NSString *cur = nil;
    @synchronized (AACExtLock()) {
        if (!force && gExtBingTok.length && CFAbsoluteTimeGetCurrent() - gExtBingTokAt < 480) cur = gExtBingTok;
    }
    if (cur) { done(cur); return; }
    NSURL *url = [NSURL URLWithString:@"https://edge.microsoft.com/translate/auth"];
    if (!url) { done(nil); return; }
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:url];
    rq.timeoutInterval = 15;
    [rq setValue:AACExtBingUA() forHTTPHeaderField:@"User-Agent"];
    [[NSURLSession.sharedSession dataTaskWithRequest:rq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger st = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        NSString *tok = nil;
        if (!err && st == 200 && data.length && data.length < 8192) {
            tok = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            tok = [tok stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (tok.length < 20 || [tok rangeOfString:@" "].location != NSNotFound || [tok hasPrefix:@"<"] || [tok hasPrefix:@"{"]) tok = nil;
        }
        if (tok) {
            @synchronized (AACExtLock()) {
                gExtBingTok = tok;
                gExtBingTokAt = CFAbsoluteTimeGetCurrent();
            }
        }
        done(tok);
    }] resume];
}

static void AACExtBingRun(NSArray<NSString *> *chunk, BOOL retried, void (^done)(NSDictionary *table, NSString *err)) {
    AACExtBingToken(retried, ^(NSString *tok) {
        if (!tok.length) {
            dispatch_async(dispatch_get_main_queue(), ^{ done(nil, @"bing auth"); });
            return;
        }
        NSMutableArray<NSArray<NSString *> *> *phs = [NSMutableArray array];
        NSMutableArray *items = [NSMutableArray array];
        for (NSString *s in chunk) {
            NSMutableArray<NSString *> *ph = [NSMutableArray array];
            NSString *p = AACLangProtect(s, ph);
            [phs addObject:ph];
            [items addObject:@{ @"Text": p ?: @"" }];
        }
        NSData *body = [NSJSONSerialization dataWithJSONObject:items options:0 error:nil];
        NSURL *url = [NSURL URLWithString:@"https://api-edge.cognitive.microsofttranslator.com/translate?api-version=3.0&to=vi"];
        if (!body || !url) {
            dispatch_async(dispatch_get_main_queue(), ^{ done(nil, @"bad request"); });
            return;
        }
        NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:url];
        rq.HTTPMethod = @"POST";
        rq.timeoutInterval = 20;
        [rq setValue:@"application/json; charset=UTF-8" forHTTPHeaderField:@"Content-Type"];
        [rq setValue:[@"Bearer " stringByAppendingString:tok] forHTTPHeaderField:@"Authorization"];
        [rq setValue:AACExtBingUA() forHTTPHeaderField:@"User-Agent"];
        rq.HTTPBody = body;
        [[NSURLSession.sharedSession dataTaskWithRequest:rq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            NSInteger st = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
            if (!err && (st == 401 || st == 403) && !retried) {
                AACExtBingRun(chunk, YES, done);   // mã hết hạn: xin mã mới rồi gửi lại một lần
                return;
            }
            NSMutableDictionary *out = [NSMutableDictionary dictionary];
            NSString *fail = nil;
            id json = nil;
            if (err) fail = err.localizedDescription;
            else if (st != 200) fail = [NSString stringWithFormat:@"HTTP %ld", (long)st];
            else json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if (!fail && (![json isKindOfClass:NSArray.class] || [(NSArray *)json count] != chunk.count)) fail = @"bad response";
            if (!fail) {
                for (NSUInteger i = 0; i < chunk.count; i++) {
                    id it = ((NSArray *)json)[i];
                    if (![it isKindOfClass:NSDictionary.class]) continue;
                    id trs = ((NSDictionary *)it)[@"translations"];
                    if (![trs isKindOfClass:NSArray.class] || ![(NSArray *)trs count]) continue;
                    id first = [(NSArray *)trs firstObject];
                    if (![first isKindOfClass:NSDictionary.class]) continue;
                    id txt = ((NSDictionary *)first)[@"text"];
                    if (![txt isKindOfClass:NSString.class] || ![(NSString *)txt length]) continue;
                    NSString *r = AACLangRestore(txt, phs[i]);
                    if (r.length && AACLangPercentCount(r) == AACLangPercentCount(chunk[i])) out[chunk[i]] = r;
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{ done(fail ? nil : out, fail); });
        }] resume];
    });
}

// Gửi một nhóm chuỗi tới công cụ đã chọn. Chuỗi nào công cụ chính không dịch được thì tự dùng công cụ dự phòng
// (Yandex / Bing → Google; Google → Bing), nên hầu như luôn có bản dịch ngay trong lần đầu.
static void AACExtRunEngine(NSArray<NSString *> *chunk, void (^done)(NSDictionary *table, NSString *err)) {
    NSURL *gurl = [NSURL URLWithString:@"https://translate.googleapis.com/translate_a/t?client=gtx&sl=auto&tl=vi"];
    NSInteger engine = gExtEngine;
    void (^fallback)(NSDictionary *, NSString *) = ^(NSDictionary *pt, NSString *perr) {
        NSMutableArray<NSString *> *miss = [NSMutableArray array];
        for (NSString *s in chunk) {
            NSString *v = pt[s];
            if (![v isKindOfClass:NSString.class] || !v.length) [miss addObject:s];
        }
        if (!miss.count) { done(pt, nil); return; }
        NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:pt ?: @{}];
        if (engine == 0) {
            AACExtBingRun(miss, NO, ^(NSDictionary *bt, NSString *berr) {
                if (bt.count) [merged addEntriesFromDictionary:bt];
                done(merged.count ? merged : nil, merged.count ? nil : (perr ?: berr));
            });
        } else {
            AACLangRun(@[miss], 0, gurl, merged, ^(NSDictionary *gt, NSString *gerr) {
                NSDictionary *res = gt ?: merged;
                done(res.count ? res : nil, res.count ? nil : (gerr ?: perr));
            });
        }
    };
    if (engine == 1) {
        AACExtYandexRun(chunk, fallback);
    } else if (engine == 2) {
        AACExtBingRun(chunk, NO, fallback);
    } else {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        AACLangRun(@[chunk], 0, gurl, out, fallback);
    }
}

static void AACExtFlush(void) {
    NSMutableArray<NSString *> *chunk = [NSMutableArray array];
    @synchronized (AACExtLock()) {
        gExtFlushPending = NO;
        if (gExtInFlight >= AAC_EXT_MAX_INFLIGHT || !gExtQueue.count) return;
        NSUInteger bytes = 0;
        while (gExtQueue.count && chunk.count < 20) {
            NSString *s = gExtQueue.firstObject;
            NSUInteger b = s.length * 3 + 8;
            if (chunk.count && bytes + b > 6000) break;
            [chunk addObject:s];
            bytes += b;
            [gExtQueue removeObjectAtIndex:0];
        }
        if (!chunk.count) return;
        gExtInFlight++;
    }
    void (^finish)(NSDictionary *, NSString *) = ^(NSDictionary *table, NSString *err) {
        BOOL any = NO;
        NSMutableArray<NSString *> *retry = [NSMutableArray array];
        @synchronized (AACExtLock()) {
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            if (!gExtRetry) gExtRetry = [NSMutableDictionary dictionary];
            for (NSString *s in chunk) {
                [gExtQueued removeObject:s];
                NSString *t = table[s];
                if ([t isKindOfClass:NSString.class] && t.length) t = AACExtClean(t);
                if ([t isKindOfClass:NSString.class] && t.length && !([t isEqualToString:s] && AACExtHasForeign(s))) {
                    gExtCache[s] = t;
                    [gExtRetry removeObjectForKey:s];
                    any = YES;
                } else if (!table) {
                    // lỗi mạng / máy chủ: tự thử lại sau ít giây thay vì bắt người dùng mở lại màn hình
                    NSUInteger n = [gExtRetry[s] unsignedIntegerValue] + 1;
                    if (n <= 3) { gExtRetry[s] = @(n); [retry addObject:s]; }
                    else { [gExtRetry removeObjectForKey:s]; gExtFailed[s] = @(now); }
                } else {
                    gExtFailed[s] = @(now);
                }
            }
            if (gExtInFlight > 0) gExtInFlight--;
            if (any) {
                [gExtMemo removeAllObjects];
                [gExtMiss removeAllObjects];
            }
        }
        if (any) {
            AACExtSaveSoon();
            AACExtScheduleRefresh();
            AACExtPatchAll();
        }
        if (retry.count) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                for (NSString *rs in retry) AACExtEnqueue(rs);
            });
        }
        AACExtKick();
    };
    AACExtRunEngine(chunk, finish);
    AACExtKick();   // còn chuỗi trong hàng đợi thì gửi song song nhóm tiếp theo
}

// ---------------------------------------------------------------- vá chuỗi gốc của dylib (nguyên lý chính)
// Chữ Trung/Nhật/Hàn… trong một dylib là hằng NSString (CFString) nằm ở __DATA_CONST,__cfstring, mỗi mục 32 byte:
// { isa, flags, con trỏ tới UTF-16 trong __ustring, độ dài }. Dylib đưa thẳng hằng đó vào giao diện của ứng dụng
// (bộ cài đặt riêng, nhãn tự vẽ, CoreText…) nên chặn ở UILabel/UIButton… có thể bỏ sót. Ở đây ta đổi con trỏ + độ dài
// của chính hằng đó sang bản dịch, nên mọi nơi dùng hằng đều thấy tiếng Việt. Chỉ vá chuỗi đã có bản dịch.
// Chọn dylib cụ thể: vá chuỗi của các dylib đó. Chế độ “Tất cả”: vá cả ứng dụng (chỉ chuỗi đã có trong bộ nhớ dịch).

typedef struct { void *isa; uint64_t flags; const void *data; int64_t len; } AACCFStr;
typedef struct { AACCFStr *e; unichar *buf; int64_t n; } AACPatchItem;

#ifndef VM_PROT_COPY
#define VM_PROT_COPY ((vm_prot_t)0x10)
#endif

static BOOL AACExtSystemPath(NSString *p);

static BOOL AACExtSetProt(const void *base, unsigned long sz, vm_prot_t prot) {
    uintptr_t pg = (uintptr_t)getpagesize();
    uintptr_t s = (uintptr_t)base & ~(pg - 1);
    uintptr_t e = ((uintptr_t)base + sz + pg - 1) & ~(pg - 1);
    return vm_protect(mach_task_self(), (vm_address_t)s, (vm_size_t)(e - s), FALSE, prot) == KERN_SUCCESS;
}

static NSUInteger AACExtPatchSection(const AACExtMH *mh, const char *seg, BOOL lazy) {
    unsigned long sz = 0;
    uint8_t *base = getsectiondata(mh, seg, "__cfstring", &sz);
    if (!base || sz < sizeof(AACCFStr)) return 0;
    NSUInteger cnt = sz / sizeof(AACCFStr);
    if (cnt > 8192) cnt = 8192;
    AACPatchItem *items = (AACPatchItem *)calloc(cnt, sizeof(AACPatchItem));
    if (!items) return 0;
    NSUInteger np = 0;
    for (NSUInteger i = 0; i < cnt; i++) {
        AACCFStr *e = (AACCFStr *)base + i;
        if (!(e->flags & 0x10) || !e->data) continue;     // chỉ chuỗi UTF-16
        int64_t len = e->len;
        if (len < (lazy ? 1 : 5) || len > 600) continue;   // dylib riêng: cụm ngắn để nguyên (dịch qua hook theo cả câu); chế độ “Tất cả”: vá mọi chuỗi
        if (lazy) {   // chế độ “tất cả”: lọc nhanh bằng C trước khi tạo NSString
            const unichar *cp = (const unichar *)e->data;
            BOOL f = NO;
            for (int64_t k = 0; k < len; k++) { if (cp[k] >= 0x0400) { f = YES; break; } }
            if (!f) continue;
        }
        NSNumber *key = @((uintptr_t)e);
        @synchronized (AACExtLock()) { if ([gExtPatched containsObject:key]) continue; }
        NSString *s = [[NSString alloc] initWithCharacters:(const unichar *)e->data length:(NSUInteger)len];
        if (!s.length || !AACExtHasForeign(s)) continue;
        NSString *t = nil;
        @synchronized (AACExtLock()) { t = gExtUser[s] ?: gExtCache[s]; }
        if (!t.length) { if (!lazy) AACExtEnqueue(s); continue; }
        t = AACExtCap(t);
        if (!t.length || t.length > 1200 || [t isEqualToString:s]) continue;
        if (AACLangPercentCount(t) != AACLangPercentCount(s)) continue;
        NSUInteger n = t.length;
        unichar *buf = (unichar *)malloc((n + 1) * sizeof(unichar));
        if (!buf) continue;
        [t getCharacters:buf range:NSMakeRange(0, n)];
        buf[n] = 0;
        items[np].e = e;
        items[np].buf = buf;
        items[np].n = (int64_t)n;
        np++;
    }
    NSUInteger done = 0;
    if (np) {
        BOOL isConst = strcmp(seg, "__DATA_CONST") == 0;
        BOOL ok = isConst ? AACExtSetProt(base, sz, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) : YES;
        if (ok) {
            for (NSUInteger k = 0; k < np; k++) {
                AACCFStr *e = items[k].e;
                // luôn để (con trỏ, độ dài) hợp lệ ở mọi thời điểm cho luồng khác đang đọc
                if (items[k].n > e->len) {
                    e->data = items[k].buf;
                    __sync_synchronize();
                    e->len = items[k].n;
                } else {
                    e->len = items[k].n;
                    __sync_synchronize();
                    e->data = items[k].buf;
                }
                @synchronized (AACExtLock()) { [gExtPatched addObject:@((uintptr_t)e)]; }
                done++;
            }
            if (isConst) AACExtSetProt(base, sz, VM_PROT_READ);
        } else {
            for (NSUInteger k = 0; k < np; k++) free(items[k].buf);
        }
    }
    free(items);
    return done;
}

static NSUInteger AACExtPatchImage(const AACExtMH *mh, BOOL lazy) {
    NSUInteger c = AACExtPatchSection(mh, "__DATA_CONST", lazy);
    c += AACExtPatchSection(mh, "__DATA", lazy);
    return c;
}

static void AACExtPatchAll(void) {
    if (!gExtOn || !gExtPatchSrc || !gExtPatched) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ AACExtPatchAll(); });
        return;
    }
    BOOL all = gExtDylibKeys.count == 0;
    if (all) {   // “Tất cả chữ ngoại ngữ”: vá cả ứng dụng, giới hạn tần suất
        static CFAbsoluteTime last;
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - last < 2.0) {
            if (!gExtPatchTrail) {
                gExtPatchTrail = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    gExtPatchTrail = NO;
                    AACExtPatchAll();
                });
            }
            return;
        }
        last = now;
    }
    @try {
        NSString *me = nil;
        if (all) {
            Dl_info di;
            memset(&di, 0, sizeof di);
            if (dladdr((const void *)&AACExtHasForeign, &di) && di.dli_fname) me = [NSString stringWithUTF8String:di.dli_fname];
        }
        uint32_t c = _dyld_image_count();
        for (uint32_t i = 0; i < c; i++) {
            const char *nm = _dyld_get_image_name(i);
            if (!nm) continue;
            NSString *path = [NSString stringWithUTF8String:nm];
            if (!path.length) continue;
            if (all) {
                if (AACExtSystemPath(path) || (me && [path isEqualToString:me])) continue;
            } else {
                NSString *key = path.lastPathComponent.lowercaseString;
                if (!key.length || ![gExtDylibKeys containsObject:key]) continue;
            }
            const void *hdr = _dyld_get_image_header(i);
            if (hdr) AACExtPatchImage((const AACExtMH *)hdr, all);
        }
    } @catch (__unused id x) {}
}

static void AACExtPatchAllSoon(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ AACExtPatchAll(); });
}

static void AACExtImageAdded(const struct mach_header *mh, intptr_t slide) {
    if (!gExtOn || !gExtPatchSrc) return;
    if (!__sync_bool_compare_and_swap(&gExtPatchPending, 0, 1)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        gExtPatchPending = 0;
        AACExtPatchAll();
    });
}

// gọi khi đang giữ khoá
static NSString *AACExtApplyFmt(NSDictionary *f, NSString *d) {
    NSRegularExpression *re = f[@"re"];
    NSTextCheckingResult *m = [re firstMatchInString:d options:0 range:NSMakeRange(0, d.length)];
    if (!m) return nil;
    NSString *src = f[@"src"];
    NSString *t = gExtUser[src] ?: gExtCache[src];
    if (!t.length) { AACExtEnqueue(src); return nil; }
    t = AACExtCap(t);
    NSUInteger n = [f[@"n"] unsignedIntegerValue];
    if (m.numberOfRanges < n + 1) return nil;
    NSMutableString *out = [NSMutableString string];
    NSUInteger last = 0, gi = 1;
    for (NSTextCheckingResult *x in [AACExtSpecRE() matchesInString:t options:0 range:NSMakeRange(0, t.length)]) {
        [out appendString:[t substringWithRange:NSMakeRange(last, x.range.location - last)]];
        if ([[t substringWithRange:x.range] isEqualToString:@"%%"]) {
            [out appendString:@"%"];
        } else {
            if (gi > n) return nil;
            NSRange gr = [m rangeAtIndex:gi++];
            if (gr.location != NSNotFound) [out appendString:[d substringWithRange:gr]];
        }
        last = NSMaxRange(x.range);
    }
    [out appendString:[t substringFromIndex:last]];
    if (gi != n + 1) return nil;
    return out;
}

// gọi khi đang giữ khoá
// Thay từng cụm ngoại ngữ đã biết bằng bản dịch. Cụm được ghép vào câu có khoảng trắng đúng chỗ,
// chữ đầu in thường nếu nằm giữa câu; chữ đầu câu viết hoa ở bước cuối.
static NSString *AACExtSubst(NSString *d) {
    NSMutableString *r = nil;
    NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (NSString *k in gExtSub) {
        NSString *cur = r ?: d;
        if ([cur rangeOfString:k].location == NSNotFound) continue;
        NSString *t = gExtUser[k] ?: gExtCache[k];
        if (!t.length) { AACExtEnqueue(k); continue; }
        t = AACExtClean(t);
        if (!t.length) continue;
        if (!r) r = [d mutableCopy];
        NSUInteger from = 0;
        while (from < r.length) {
            NSRange f = [r rangeOfString:k options:0 range:NSMakeRange(from, r.length - from)];
            if (f.location == NSNotFound) break;
            NSString *ins = t;
            if (f.location > 0) {
                BOOL glueL = AACExtGlueNeeded([r characterAtIndex:f.location - 1]);
                NSUInteger q = f.location;
                while (q > 0 && [ws characterIsMember:[r characterAtIndex:q - 1]]) q--;
                if (q > 0) {
                    unichar pc = [r characterAtIndex:q - 1];
                    BOOL stop = (pc == '.' || pc == '!' || pc == '?' || pc == ':' || pc == 0x2026 ||
                                 pc == 0x3002 || pc == 0xFF01 || pc == 0xFF1F || pc == 0xFF1A);
                    if (!stop) ins = AACExtMidCase(ins);
                }
                if (glueL) ins = [@" " stringByAppendingString:ins];
            }
            NSUInteger endLoc = NSMaxRange(f);
            if (endLoc < r.length && AACExtGlueNeeded([r characterAtIndex:endLoc])) ins = [ins stringByAppendingString:@" "];
            [r replaceCharactersInRange:f withString:ins];
            from = f.location + ins.length;
        }
    }
    if (!r) return nil;
    return AACExtCap([r copy]);
}

static NSString *AACExtResolve(NSString *s) {
    @synchronized (AACExtLock()) {
        NSString *u = gExtUser[s];
        if (u.length) return AACExtCap(u);
        NSString *memo = gExtMemo[s];
        if (memo) return memo;
        if ([gExtMiss containsObject:s]) return nil;
        AACExtEnsureScan();
        BOOL dm = gExtDylibs.count > 0;
        NSString *r = nil;
        if (dm) {
            if ([gExtSet containsObject:s] || [gExtLearn containsObject:s]) {
                NSString *t = gExtCache[s];
                if (t.length) return AACExtCap(t);
                AACExtEnqueue(s);
                return nil;
            }
            for (NSDictionary *f in gExtFmt) {
                r = AACExtApplyFmt(f, s);
                if (r) break;
            }
        } else {
            NSString *t = gExtCache[s];
            if (t.length) return AACExtCap(t);
            AACExtEnqueue(s);
        }
        if (!r) {
            r = AACExtSubst(s);
        } else if (AACExtHasForeign(r)) {
            NSString *r2 = AACExtSubst(r);
            if (r2.length) r = r2;
        }
        if (r) {
            if (gExtMemo.count > 3000) [gExtMemo removeAllObjects];
            gExtMemo[s] = r;
        } else if (dm) {
            if (gExtMiss.count > 3000) [gExtMiss removeAllObjects];
            [gExtMiss addObject:s];
        }
        return r;
    }
}

static NSString *AACExtTr(NSString *s) {
    if (!gExtOn || ![s isKindOfClass:NSString.class] || s.length == 0 || s.length > 600) return s;
    if (!AACExtNeeds(s) || AACExtOwnText(s)) return s;
    @try {
        NSString *r = AACExtResolve(s);
        return r.length ? r : s;
    } @catch (__unused id x) {
        return s;
    }
}

static NSAttributedString *AACExtTrAttr(NSAttributedString *a) {
    if (!a.length) return a;
    NSString *s = a.string;
    if (!AACExtNeeds(s) || [s containsString:@"\uFFFC"]) return a;
    NSString *t = AACExtTr(s);
    if (!t || [t isEqualToString:s]) return a;
    NSDictionary *at = [a attributesAtIndex:0 effectiveRange:NULL];
    return [[NSAttributedString alloc] initWithString:t attributes:at];
}

// ---------------------------------------------------------------- cấu hình nội dung ô (UIListContentConfiguration)
// Hàng bảng / tiêu đề nhóm / chân nhóm dùng UIListContentConfiguration không đi qua UILabel nên cần dịch riêng.

static Class AACExtListCfgClass(void) {
    static Class c;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ c = NSClassFromString(@"UIListContentConfiguration"); });
    return c;
}

static id AACExtTrConfig(id cfg) {
    if (!gExtOn || !cfg) return cfg;
    Class lc = AACExtListCfgClass();
    if (!lc || ![cfg isKindOfClass:lc]) return cfg;
    @try {
        id cc = nil;
        for (NSString *k in @[@"text", @"secondaryText"]) {
            id t = [cfg valueForKey:k];
            if ([t isKindOfClass:NSString.class] && AACExtNeeds(t)) {
                NSString *r = AACExtTr(t);
                if (r.length && ![r isEqualToString:t]) {
                    if (!cc) cc = [cfg copy];
                    [cc setValue:r forKey:k];
                }
            }
        }
        for (NSString *k in @[@"attributedText", @"secondaryAttributedText"]) {
            id t = [cfg valueForKey:k];
            if ([t isKindOfClass:NSAttributedString.class]) {
                NSAttributedString *r = AACExtTrAttr((NSAttributedString *)t);
                if (r && r != t) {
                    if (!cc) cc = [cfg copy];
                    [cc setValue:r forKey:k];
                }
            }
        }
        return cc ?: cfg;
    } @catch (__unused id x) {
        return cfg;
    }
}

// ---------------------------------------------------------------- chữ thuộc giao diện của dylib đã chọn
// Chữ hiển thị trong màn hình do một dylib đã chọn tạo ra (nhận biết qua lớp view / view controller /
// dataSource thuộc ảnh Mach-O của dylib đó) được dịch kể cả khi chuỗi không nằm trong vùng chuỗi tĩnh
// của dylib (chuỗi ghép động, đọc từ tệp cấu hình, chuỗi mã hoá...).

static BOOL AACExtClassSelected(Class c) {
    if (!c) return NO;
    NSSet *keys = gExtDylibKeys;
    if (!keys.count) return NO;
    @synchronized (AACExtLock()) {
        if (!gExtClsMemo) {
            gExtClsMemo = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                                valueOptions:NSPointerFunctionsStrongMemory];
        }
        NSNumber *m = [gExtClsMemo objectForKey:(id)c];
        if (m) return m.boolValue;
        BOOL r = NO;
        const char *img = class_getImageName(c);
        if (img) {
            NSString *key = [NSString stringWithUTF8String:img].lastPathComponent.lowercaseString;
            r = key.length && [keys containsObject:key];
        }
        [gExtClsMemo setObject:@(r) forKey:(id)c];
        return r;
    }
}

static BOOL AACExtViewOwnedBySelected(UIView *v) {
    if (!gExtDylibKeys.count) return NO;
    UIResponder *r = v;
    int depth = 0;
    while (r && depth++ < 48) {
        if (AACExtClassSelected(object_getClass(r))) return YES;
        id ds = nil, dg = nil;
        if ([r isKindOfClass:UITableView.class]) {
            ds = ((UITableView *)r).dataSource;
            dg = ((UITableView *)r).delegate;
        } else if ([r isKindOfClass:UICollectionView.class]) {
            ds = ((UICollectionView *)r).dataSource;
            dg = ((UICollectionView *)r).delegate;
        }
        if (ds && AACExtClassSelected(object_getClass(ds))) return YES;
        if (dg && AACExtClassSelected(object_getClass(dg))) return YES;
        if ([r isKindOfClass:UIViewController.class]) return NO;
        r = r.nextResponder;
    }
    return NO;
}

// gọi khi đang giữ khoá: chuỗi này là bản dịch do chính tính năng này tạo ra
static BOOL AACExtIsOwnTranslation(NSString *s) {
    static NSSet *vals;
    static NSUInteger stamp = NSNotFound;
    NSUInteger now = gExtCache.count * 100003u + gExtUser.count;
    if (now != stamp) {
        NSMutableSet *m = [NSMutableSet setWithArray:gExtCache.allValues];
        [m addObjectsFromArray:gExtUser.allValues];
        vals = m;
        stamp = now;
    }
    return [vals containsObject:s];
}

// Ghi nhớ chuỗi do dylib đã chọn đặt lên giao diện lúc chạy (chuỗi mã hoá / ghép động / không nằm trong vùng chuỗi tĩnh).
// Lần sau chuỗi này được coi như chuỗi tĩnh của dylib (kể cả ở nơi không nhận ra được nguồn gốc).
static void AACExtLearnAdd(NSString *s) {
    BOOL kick = NO;
    @synchronized (AACExtLock()) {
        if (!gExtLearn || gExtLearn.count >= 4000) return;
        if ([gExtLearn containsObject:s] || [gExtSet containsObject:s]) return;
        [gExtLearn addObject:s];
        if (!gExtLearnPending) { gExtLearnPending = YES; kick = YES; }
    }
    AACExtSaveSoon();
    if (!kick) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @synchronized (AACExtLock()) {
            gExtLearnPending = NO;
            AACExtRebuildSub();
            [gExtMemo removeAllObjects];
            [gExtMiss removeAllObjects];
        }
    });
}

// Dịch bắt buộc (chuỗi thuộc giao diện của dylib đã chọn). Trả nil nếu chưa có bản dịch (đã xếp hàng dịch).
static NSString *AACExtResolveForced(NSString *s) {
    if (!s.length || s.length > 600) return nil;
    BOOL foreign = AACExtHasForeign(s);
    if (!foreign && !AACExtLatinPhrase(s)) return nil;
    if (AACExtOwnText(s)) return nil;
    @synchronized (AACExtLock()) {
        NSString *u = gExtUser[s];
        if (u.length) return AACExtCap(u);
        NSString *t = gExtCache[s];
        if (t.length) { AACExtLearnAdd(s); return AACExtCap(t); }
        if (!foreign && AACExtIsOwnTranslation(s)) return nil;
        AACExtLearnAdd(s);
        AACExtEnqueue(s);
    }
    return nil;
}

// Dự phòng cho UILabel mà đường đặt chữ không đi qua các hook (ô bảng, tiêu đề nhóm, nhãn của dylib...).
static void AACExtFixLabel(UILabel *lb) {
    if (!gExtOn || !lb) return;
    @try {
        NSString *s = lb.text;
        if (![s isKindOfClass:NSString.class] || !s.length || s.length > 600) return;
        NSString *t = nil;
        if (AACExtNeeds(s)) t = AACExtTr(s);
        if ((!t.length || [t isEqualToString:s] || AACExtHasForeign(t)) && gExtDylibKeys.count) {
            if ((AACExtHasForeign(s) || AACExtLatinPhrase(s)) && AACExtViewOwnedBySelected(lb)) {
                NSString *f = AACExtResolveForced(s);
                if (f.length) t = f;
                else if (t.length && AACExtHasForeign(t)) t = nil;
            }
        }
        if (!t.length || [t isEqualToString:s]) return;
        NSAttributedString *a = lb.attributedText;
        if (!a.length || [a.string containsString:@"\uFFFC"]) return;
        lb.attributedText = [[NSAttributedString alloc] initWithString:t attributes:[a attributesAtIndex:0 effectiveRange:NULL]];
    } @catch (__unused id x) {}
}

// ---------------------------------------------------------------- dịch sâu: nhận diện nguồn gốc lời gọi
// Chữ do dylib đã chọn đặt vào UIKit được nhận ra qua ảnh Mach-O của nơi gọi (địa chỉ trả về), nên dịch được
// cả chuỗi mã hoá / ghép động / chuỗi Swift nhỏ không nằm trong vùng chuỗi tĩnh của dylib.

static const void *gExtAddrBase[48];
static uint8_t gExtAddrVal[48];
static uint32_t gExtAddrCnt;
static uint32_t gExtAddrSeen;
static uint32_t gExtAddrGen;

static BOOL AACExtAddrSelected(const void *addr) {
    if (!addr || !gExtDylibKeys.count) return NO;
#if defined(__arm64e__) && __has_include(<ptrauth.h>)
    addr = ptrauth_strip(addr, ptrauth_key_return_address);
#endif
    Dl_info di;
    memset(&di, 0, sizeof di);
    if (!dladdr(addr, &di) || !di.dli_fbase) return NO;
    @synchronized (AACExtLock()) {
        if (gExtAddrSeen != gExtAddrGen) { gExtAddrSeen = gExtAddrGen; gExtAddrCnt = 0; }
        for (uint32_t i = 0; i < gExtAddrCnt; i++) {
            if (gExtAddrBase[i] == di.dli_fbase) return gExtAddrVal[i] != 0;
        }
    }
    BOOL r = NO;
    if (di.dli_fname) {
        NSString *path = [NSString stringWithUTF8String:di.dli_fname];
        NSString *key = path.lastPathComponent.lowercaseString;
        NSSet *keys = gExtDylibKeys;
        r = key.length && [keys containsObject:key];
    }
    @synchronized (AACExtLock()) {
        if (gExtAddrCnt < 48) {
            gExtAddrBase[gExtAddrCnt] = di.dli_fbase;
            gExtAddrVal[gExtAddrCnt] = r ? 1 : 0;
            gExtAddrCnt++;
        }
    }
    return r;
}

static BOOL AACExtOwnerSelected(id owner) {
    if (!owner) return NO;
    if ([owner isKindOfClass:UIView.class]) {
        UIView *v = (UIView *)owner;
        if (!v.superview) return NO;
        return AACExtViewOwnedBySelected(v);
    }
    if ([owner isKindOfClass:UIViewController.class]) return AACExtClassSelected(object_getClass(owner));
    return NO;
}

static BOOL AACExtOrigin(id owner, const void *ra) {
    if (!gExtDylibKeys.count) return NO;
    return AACExtAddrSelected(ra) || AACExtOwnerSelected(owner);
}


static id AACExtArg(id a) {
    if (!gExtOn || !a) return a;
    if ([a isKindOfClass:NSString.class]) return AACExtTr((NSString *)a);
    if ([a isKindOfClass:NSAttributedString.class]) return AACExtTrAttr((NSAttributedString *)a);
    return AACExtTrConfig(a);
}

// Ghi nhớ view đã nhận chuỗi của dylib nhưng chưa có bản dịch: sẽ được dịch lại khi bản dịch về.
static void AACExtPendAdd(id owner) {
    if (![owner isKindOfClass:UIView.class]) return;
    @synchronized (AACExtLock()) {
        if (!gExtPend) gExtPend = [NSMutableArray array];
        if (gExtPend.count >= 300) [gExtPend removeObjectAtIndex:0];
        AACWeak *w = [AACWeak new];
        w.obj = owner;
        [gExtPend addObject:w];
    }
}

static NSAttributedString *AACExtForcedAttr(NSAttributedString *a) {
    if (!a.length || a.length > 600) return a;
    NSString *s = a.string;
    if ([s containsString:@"\uFFFC"]) return a;
    NSString *t = AACExtResolveForced(s);
    if (!t.length || [t isEqualToString:s]) return a;
    return [[NSAttributedString alloc] initWithString:t attributes:[a attributesAtIndex:0 effectiveRange:NULL]];
}

static id AACExtForcedConfig(id cfg) {
    Class lc = AACExtListCfgClass();
    if (!lc || ![cfg isKindOfClass:lc]) return cfg;
    @try {
        id cc = nil;
        for (NSString *k in @[@"text", @"secondaryText"]) {
            id t = [cfg valueForKey:k];
            if ([t isKindOfClass:NSString.class] && [(NSString *)t length]) {
                NSString *r = AACExtResolveForced((NSString *)t);
                if (r.length && ![r isEqualToString:t]) {
                    if (!cc) cc = [cfg copy];
                    [cc setValue:r forKey:k];
                }
            }
        }
        for (NSString *k in @[@"attributedText", @"secondaryAttributedText"]) {
            id t = [cfg valueForKey:k];
            if ([t isKindOfClass:NSAttributedString.class]) {
                NSAttributedString *r = AACExtForcedAttr((NSAttributedString *)t);
                if (r != t) {
                    if (!cc) cc = [cfg copy];
                    [cc setValue:r forKey:k];
                }
            }
        }
        return cc ?: cfg;
    } @catch (__unused id x) {
        return cfg;
    }
}

// Như AACExtArg nhưng có thêm nhánh “dịch bắt buộc” khi chữ đến từ dylib đã chọn
// (nơi gọi thuộc dylib đó, hoặc view/controller thuộc giao diện của dylib đó).
static id AACExtArgX(id a, id owner, const void *ra) {
    id r = AACExtArg(a);
    if (!gExtOn || !a || !gExtDylibKeys.count) return r;
    if (r != a) {
        // Mới thay được một phần (còn sót chữ ngoại ngữ): với chữ của dylib đã chọn thì dịch trọn câu,
        // chưa có bản dịch thì giữ nguyên câu gốc, không hiện câu nửa Trung nửa Việt.
        @try {
            if ([a isKindOfClass:NSString.class] && [r isKindOfClass:NSString.class]) {
                NSString *s0 = (NSString *)a;
                if (s0.length && s0.length <= 600 && AACExtHasForeign((NSString *)r) && AACExtOrigin(owner, ra)) {
                    NSString *t0 = AACExtResolveForced(s0);
                    if (t0.length) return t0;
                    AACExtPendAdd(owner);
                    return a;
                }
            } else if ([a isKindOfClass:NSAttributedString.class] && [r isKindOfClass:NSAttributedString.class]) {
                NSAttributedString *at0 = (NSAttributedString *)a;
                if (at0.length && at0.length <= 600 && ![at0.string containsString:@"\uFFFC"] &&
                    AACExtHasForeign(((NSAttributedString *)r).string) && AACExtOrigin(owner, ra)) {
                    NSAttributedString *n0 = AACExtForcedAttr(at0);
                    if (n0 != at0) return n0;
                    AACExtPendAdd(owner);
                    return a;
                }
            }
        } @catch (__unused id x) {}
        return r;
    }
    @try {
        if ([a isKindOfClass:NSString.class]) {
            NSString *s = (NSString *)a;
            if (!s.length || s.length > 600) return a;
            if (!(AACExtHasForeign(s) || AACExtLatinPhrase(s))) return a;
            if (!AACExtOrigin(owner, ra)) return a;
            NSString *t = AACExtResolveForced(s);
            if (t.length) return t;
            AACExtPendAdd(owner);
            return a;
        }
        if ([a isKindOfClass:NSAttributedString.class]) {
            NSAttributedString *at = (NSAttributedString *)a;
            NSString *s = at.string;
            if (!s.length || s.length > 600 || [s containsString:@"\uFFFC"]) return a;
            if (!(AACExtHasForeign(s) || AACExtLatinPhrase(s))) return a;
            if (!AACExtOrigin(owner, ra)) return a;
            NSAttributedString *n = AACExtForcedAttr(at);
            if (n != at) return n;
            AACExtPendAdd(owner);
            return a;
        }
        Class lc = AACExtListCfgClass();
        if (lc && [a isKindOfClass:lc] && AACExtOrigin(owner, ra)) return AACExtForcedConfig(a);
    } @catch (__unused id x) {}
    return a;
}


// ---------------------------------------------------------------- hooks

#define AAC_EXT_H1(NAME) \
static IMP orig_ext_##NAME; \
static void new_ext_##NAME(id self, SEL _cmd, id a) { \
    id r = AACExtArgX(a, self, __builtin_return_address(0)); \
    if (orig_ext_##NAME) ((void (*)(id, SEL, id))orig_ext_##NAME)(self, _cmd, r); \
}

#define AAC_EXT_H2(NAME) \
static IMP orig_ext_##NAME; \
static void new_ext_##NAME(id self, SEL _cmd, id a, NSUInteger b) { \
    id r = AACExtArgX(a, self, __builtin_return_address(0)); \
    if (orig_ext_##NAME) ((void (*)(id, SEL, id, NSUInteger))orig_ext_##NAME)(self, _cmd, r, b); \
}

AAC_EXT_H1(lblText)
AAC_EXT_H1(lblAttr)
AAC_EXT_H2(btnTitle)
AAC_EXT_H2(btnAttr)
AAC_EXT_H1(tfPh)
AAC_EXT_H1(tfAttrPh)
AAC_EXT_H1(navTitle)
AAC_EXT_H1(barTitle)
AAC_EXT_H1(vcTitle)
AAC_EXT_H1(alertMsg)
AAC_EXT_H2(segTitle)
AAC_EXT_H1(lcText)
AAC_EXT_H1(lcSec)
AAC_EXT_H1(lcAttr)
AAC_EXT_H1(cfgTitle)
AAC_EXT_H1(cfgSub)
AAC_EXT_H1(cfgAttr)
AAC_EXT_H1(layerStr)

AAC_EXT_H1(alertTitle)
AAC_EXT_H1(actTitle)
AAC_EXT_H1(navPrompt)
AAC_EXT_H1(searchPh)
AAC_EXT_H1(tabItemTitle)
AAC_EXT_H1(barBtnTitle)

static IMP orig_ext_tvText;
static void new_ext_tvText(id self, SEL _cmd, id a) {
    BOOL ed = [self isKindOfClass:UITextView.class] && ((UITextView *)self).isEditable;
    id r = ed ? a : AACExtArgX(a, self, __builtin_return_address(0));
    if (ed) gExtEditDepth++;
    if (orig_ext_tvText) ((void (*)(id, SEL, id))orig_ext_tvText)(self, _cmd, r);
    if (ed) gExtEditDepth--;
}

static IMP orig_ext_tvAttr;
static void new_ext_tvAttr(id self, SEL _cmd, id a) {
    BOOL ed = [self isKindOfClass:UITextView.class] && ((UITextView *)self).isEditable;
    id r = ed ? a : AACExtArgX(a, self, __builtin_return_address(0));
    if (ed) gExtEditDepth++;
    if (orig_ext_tvAttr) ((void (*)(id, SEL, id))orig_ext_tvAttr)(self, _cmd, r);
    if (ed) gExtEditDepth--;
}

static IMP orig_ext_alertAct;
static id new_ext_alertAct(id self, SEL _cmd, id title, NSInteger style, id handler) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_alertAct ? ((id (*)(id, SEL, id, NSInteger, id))orig_ext_alertAct)(self, _cmd, r, style, handler) : nil;
}

static IMP orig_ext_alertCtl;
static id new_ext_alertCtl(id self, SEL _cmd, id title, id msg, NSInteger style) {
    id t = AACExtArgX(title, nil, __builtin_return_address(0));
    id m = AACExtArgX(msg, nil, __builtin_return_address(0));
    return orig_ext_alertCtl ? ((id (*)(id, SEL, id, id, NSInteger))orig_ext_alertCtl)(self, _cmd, t, m, style) : nil;
}

static IMP orig_ext_uiAction;
static id new_ext_uiAction(id self, SEL _cmd, id title, id image, id ident, id handler) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_uiAction ? ((id (*)(id, SEL, id, id, id, id))orig_ext_uiAction)(self, _cmd, r, image, ident, handler) : nil;
}

static IMP orig_ext_uiMenu;
static id new_ext_uiMenu(id self, SEL _cmd, id title, id image, id ident, NSUInteger opts, id children) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_uiMenu ? ((id (*)(id, SEL, id, id, id, NSUInteger, id))orig_ext_uiMenu)(self, _cmd, r, image, ident, opts, children) : nil;
}

static IMP orig_ext_uiMenu2;
static id new_ext_uiMenu2(id self, SEL _cmd, id title, id children) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_uiMenu2 ? ((id (*)(id, SEL, id, id))orig_ext_uiMenu2)(self, _cmd, r, children) : nil;
}

static IMP orig_ext_ctxAct;
static id new_ext_ctxAct(id self, SEL _cmd, NSInteger style, id title, id handler) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_ctxAct ? ((id (*)(id, SEL, NSInteger, id, id))orig_ext_ctxAct)(self, _cmd, style, r, handler) : nil;
}

static IMP orig_ext_barBtnInit;
static id new_ext_barBtnInit(id self, SEL _cmd, id title, NSInteger style, id target, SEL action) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_barBtnInit ? ((id (*)(id, SEL, id, NSInteger, id, SEL))orig_ext_barBtnInit)(self, _cmd, r, style, target, action) : self;
}

static IMP orig_ext_tabInit1;
static id new_ext_tabInit1(id self, SEL _cmd, id title, id image, NSInteger tag) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_tabInit1 ? ((id (*)(id, SEL, id, id, NSInteger))orig_ext_tabInit1)(self, _cmd, r, image, tag) : self;
}

static IMP orig_ext_tabInit2;
static id new_ext_tabInit2(id self, SEL _cmd, id title, id image, id selImage) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_tabInit2 ? ((id (*)(id, SEL, id, id, id))orig_ext_tabInit2)(self, _cmd, r, image, selImage) : self;
}

static IMP orig_ext_navInit;
static id new_ext_navInit(id self, SEL _cmd, id title) {
    id r = AACExtArgX(title, nil, __builtin_return_address(0));
    return orig_ext_navInit ? ((id (*)(id, SEL, id))orig_ext_navInit)(self, _cmd, r) : self;
}

AAC_EXT_H1(cellCfg)
AAC_EXT_H1(collCfg)
AAC_EXT_H1(hfCfg)
AAC_EXT_H1(lcvCfg)

// NSTextStorage (ComponentKit / Texture / TextKit tự vẽ) tạo kho chữ từ chuỗi gốc: dịch ngay lúc tạo
// nên bố cục luôn khớp với chuỗi đã dịch. Bỏ qua khi đang nạp chữ vào ô nhập liệu.
static IMP orig_ext_tsInitAttr;
static id new_ext_tsInitAttr(id self, SEL _cmd, id a) {
    id r = gExtEditDepth > 0 ? a : AACExtArgX(a, nil, __builtin_return_address(0));
    return orig_ext_tsInitAttr ? ((id (*)(id, SEL, id))orig_ext_tsInitAttr)(self, _cmd, r) : self;
}

static IMP orig_ext_tsInitStr;
static id new_ext_tsInitStr(id self, SEL _cmd, id a, id b) {
    id r = gExtEditDepth > 0 ? a : AACExtArgX(a, nil, __builtin_return_address(0));
    return orig_ext_tsInitStr ? ((id (*)(id, SEL, id, id))orig_ext_tsInitStr)(self, _cmd, r, b) : self;
}

// ---------------------------------------------------------------- chế độ “Tất cả chữ ngoại ngữ”: chữ tự vẽ
// Nhãn tự vẽ bằng drawInRect / drawAtPoint (không đi qua UILabel) cũng được dịch, và đo kích thước theo chữ đã dịch
// để không bị cắt chữ. Chỉ chạy khi không chọn dylib riêng nào.

static inline BOOL AACExtAllMode(void) { return gExtOn && gExtDylibKeys.count == 0; }

static inline NSString *AACExtDrawStr(id self) {
    if (!AACExtAllMode() || ![self isKindOfClass:NSString.class]) return self;
    NSString *r = AACExtTr((NSString *)self);
    return r.length ? r : self;
}

static inline NSAttributedString *AACExtDrawAttr(id self) {
    if (!AACExtAllMode() || ![self isKindOfClass:NSAttributedString.class]) return self;
    NSAttributedString *a = (NSAttributedString *)self;
    if (!a.length || a.length > 600) return a;
    NSAttributedString *r = AACExtTrAttr(a);
    return r ?: a;
}

static IMP orig_ext_nsDrawPt, orig_ext_nsDrawRect, orig_ext_nsDrawOpt, orig_ext_nsSize, orig_ext_nsBound;
static IMP orig_ext_asDrawPt, orig_ext_asDrawRect, orig_ext_asDrawOpt, orig_ext_asSize, orig_ext_asBound;

static void new_ext_nsDrawPt(id self, SEL _cmd, CGPoint p, id attrs) {
    if (orig_ext_nsDrawPt) ((void (*)(id, SEL, CGPoint, id))orig_ext_nsDrawPt)(AACExtDrawStr(self), _cmd, p, attrs);
}
static void new_ext_nsDrawRect(id self, SEL _cmd, CGRect rc, id attrs) {
    if (orig_ext_nsDrawRect) ((void (*)(id, SEL, CGRect, id))orig_ext_nsDrawRect)(AACExtDrawStr(self), _cmd, rc, attrs);
}
static void new_ext_nsDrawOpt(id self, SEL _cmd, CGRect rc, NSInteger opt, id attrs, id ctx) {
    if (orig_ext_nsDrawOpt) ((void (*)(id, SEL, CGRect, NSInteger, id, id))orig_ext_nsDrawOpt)(AACExtDrawStr(self), _cmd, rc, opt, attrs, ctx);
}
static CGSize new_ext_nsSize(id self, SEL _cmd, id attrs) {
    return orig_ext_nsSize ? ((CGSize (*)(id, SEL, id))orig_ext_nsSize)(AACExtDrawStr(self), _cmd, attrs) : CGSizeZero;
}
static CGRect new_ext_nsBound(id self, SEL _cmd, CGSize sz, NSInteger opt, id attrs, id ctx) {
    return orig_ext_nsBound ? ((CGRect (*)(id, SEL, CGSize, NSInteger, id, id))orig_ext_nsBound)(AACExtDrawStr(self), _cmd, sz, opt, attrs, ctx) : CGRectZero;
}

static void new_ext_asDrawPt(id self, SEL _cmd, CGPoint p) {
    if (orig_ext_asDrawPt) ((void (*)(id, SEL, CGPoint))orig_ext_asDrawPt)(AACExtDrawAttr(self), _cmd, p);
}
static void new_ext_asDrawRect(id self, SEL _cmd, CGRect rc) {
    if (orig_ext_asDrawRect) ((void (*)(id, SEL, CGRect))orig_ext_asDrawRect)(AACExtDrawAttr(self), _cmd, rc);
}
static void new_ext_asDrawOpt(id self, SEL _cmd, CGRect rc, NSInteger opt, id ctx) {
    if (orig_ext_asDrawOpt) ((void (*)(id, SEL, CGRect, NSInteger, id))orig_ext_asDrawOpt)(AACExtDrawAttr(self), _cmd, rc, opt, ctx);
}
static CGSize new_ext_asSize(id self, SEL _cmd) {
    return orig_ext_asSize ? ((CGSize (*)(id, SEL))orig_ext_asSize)(AACExtDrawAttr(self), _cmd) : CGSizeZero;
}
static CGRect new_ext_asBound(id self, SEL _cmd, CGSize sz, NSInteger opt, id ctx) {
    return orig_ext_asBound ? ((CGRect (*)(id, SEL, CGSize, NSInteger, id))orig_ext_asBound)(AACExtDrawAttr(self), _cmd, sz, opt, ctx) : CGRectZero;
}

static void AACExtHookI(const char *cls, SEL s, IMP n, IMP *o) {
    Class c = objc_getClass(cls);
    if (!c || !class_getInstanceMethod(c, s)) return;
    MSHookMessageEx(c, s, n, o);
}

static void AACExtHookOwn(const char *cls, SEL s, IMP n, IMP *o) {
    Class c = objc_getClass(cls);
    if (!c) return;
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    Class sc = class_getSuperclass(c);
    Method sm = sc ? class_getInstanceMethod(sc, s) : NULL;
    if (sm && method_getImplementation(sm) == method_getImplementation(m)) return;
    MSHookMessageEx(c, s, n, o);
}

static void AACExtHookC(const char *cls, SEL s, IMP n, IMP *o) {
    Class c = objc_getClass(cls);
    Class m = c ? object_getClass(c) : Nil;
    if (!m || !class_getInstanceMethod(m, s)) return;
    MSHookMessageEx(m, s, n, o);
}

static void AACExtInstallDeepHooks(void);

static void AACExtInstallHooks(void) {
    if (gExtHooked) return;
    gExtHooked = YES;
    AACExtHookI("UILabel", @selector(setText:), (IMP)new_ext_lblText, &orig_ext_lblText);
    AACExtHookI("UILabel", @selector(setAttributedText:), (IMP)new_ext_lblAttr, &orig_ext_lblAttr);
    AACExtHookI("UIButton", @selector(setTitle:forState:), (IMP)new_ext_btnTitle, &orig_ext_btnTitle);
    AACExtHookI("UIButton", @selector(setAttributedTitle:forState:), (IMP)new_ext_btnAttr, &orig_ext_btnAttr);
    AACExtHookI("UITextView", @selector(setText:), (IMP)new_ext_tvText, &orig_ext_tvText);
    AACExtHookI("UITextView", @selector(setAttributedText:), (IMP)new_ext_tvAttr, &orig_ext_tvAttr);
    AACExtHookI("UITextField", @selector(setPlaceholder:), (IMP)new_ext_tfPh, &orig_ext_tfPh);
    AACExtHookI("UITextField", @selector(setAttributedPlaceholder:), (IMP)new_ext_tfAttrPh, &orig_ext_tfAttrPh);
    AACExtHookI("UINavigationItem", @selector(setTitle:), (IMP)new_ext_navTitle, &orig_ext_navTitle);
    AACExtHookI("UIBarItem", @selector(setTitle:), (IMP)new_ext_barTitle, &orig_ext_barTitle);
    AACExtHookI("UIViewController", @selector(setTitle:), (IMP)new_ext_vcTitle, &orig_ext_vcTitle);
    AACExtHookI("UIAlertController", @selector(setMessage:), (IMP)new_ext_alertMsg, &orig_ext_alertMsg);
    AACExtHookI("UISegmentedControl", @selector(setTitle:forSegmentAtIndex:), (IMP)new_ext_segTitle, &orig_ext_segTitle);
    AACExtHookI("UIListContentConfiguration", @selector(setText:), (IMP)new_ext_lcText, &orig_ext_lcText);
    AACExtHookI("UIListContentConfiguration", @selector(setSecondaryText:), (IMP)new_ext_lcSec, &orig_ext_lcSec);
    AACExtHookI("UIListContentConfiguration", @selector(setAttributedText:), (IMP)new_ext_lcAttr, &orig_ext_lcAttr);
    AACExtHookI("UIButtonConfiguration", @selector(setTitle:), (IMP)new_ext_cfgTitle, &orig_ext_cfgTitle);
    AACExtHookI("UIButtonConfiguration", @selector(setSubtitle:), (IMP)new_ext_cfgSub, &orig_ext_cfgSub);
    AACExtHookI("UIButtonConfiguration", @selector(setAttributedTitle:), (IMP)new_ext_cfgAttr, &orig_ext_cfgAttr);
    AACExtHookI("CATextLayer", @selector(setString:), (IMP)new_ext_layerStr, &orig_ext_layerStr);
    AACExtHookC("UIAlertAction", @selector(actionWithTitle:style:handler:), (IMP)new_ext_alertAct, &orig_ext_alertAct);
    AACExtHookC("UIAlertController", @selector(alertControllerWithTitle:message:preferredStyle:), (IMP)new_ext_alertCtl, &orig_ext_alertCtl);
    AACExtHookC("UIAction", @selector(actionWithTitle:image:identifier:handler:), (IMP)new_ext_uiAction, &orig_ext_uiAction);
    AACExtHookC("UIMenu", @selector(menuWithTitle:image:identifier:options:children:), (IMP)new_ext_uiMenu, &orig_ext_uiMenu);
    AACExtHookC("UIMenu", @selector(menuWithTitle:children:), (IMP)new_ext_uiMenu2, &orig_ext_uiMenu2);
    AACExtHookC("UIContextualAction", @selector(contextualActionWithStyle:title:handler:), (IMP)new_ext_ctxAct, &orig_ext_ctxAct);
    AACExtHookI("UIAlertController", @selector(setTitle:), (IMP)new_ext_alertTitle, &orig_ext_alertTitle);
    AACExtHookOwn("UIAction", @selector(setTitle:), (IMP)new_ext_actTitle, &orig_ext_actTitle);
    AACExtHookI("UINavigationItem", @selector(setPrompt:), (IMP)new_ext_navPrompt, &orig_ext_navPrompt);
    AACExtHookI("UISearchBar", @selector(setPlaceholder:), (IMP)new_ext_searchPh, &orig_ext_searchPh);
    AACExtHookOwn("UITabBarItem", @selector(setTitle:), (IMP)new_ext_tabItemTitle, &orig_ext_tabItemTitle);
    AACExtHookOwn("UIBarButtonItem", @selector(setTitle:), (IMP)new_ext_barBtnTitle, &orig_ext_barBtnTitle);
    AACExtHookI("UIBarButtonItem", @selector(initWithTitle:style:target:action:), (IMP)new_ext_barBtnInit, &orig_ext_barBtnInit);
    AACExtHookI("UITabBarItem", @selector(initWithTitle:image:tag:), (IMP)new_ext_tabInit1, &orig_ext_tabInit1);
    AACExtHookI("UITabBarItem", @selector(initWithTitle:image:selectedImage:), (IMP)new_ext_tabInit2, &orig_ext_tabInit2);
    AACExtHookI("UINavigationItem", @selector(initWithTitle:), (IMP)new_ext_navInit, &orig_ext_navInit);
    AACExtHookI("UITableViewCell", @selector(setContentConfiguration:), (IMP)new_ext_cellCfg, &orig_ext_cellCfg);
    AACExtHookI("UICollectionViewCell", @selector(setContentConfiguration:), (IMP)new_ext_collCfg, &orig_ext_collCfg);
    AACExtHookI("UITableViewHeaderFooterView", @selector(setContentConfiguration:), (IMP)new_ext_hfCfg, &orig_ext_hfCfg);
    AACExtHookI("UIListContentView", @selector(setConfiguration:), (IMP)new_ext_lcvCfg, &orig_ext_lcvCfg);
    AACExtHookI("NSConcreteTextStorage", @selector(initWithAttributedString:), (IMP)new_ext_tsInitAttr, &orig_ext_tsInitAttr);
    AACExtHookI("NSConcreteTextStorage", @selector(initWithString:attributes:), (IMP)new_ext_tsInitStr, &orig_ext_tsInitStr);
    AACExtHookI("NSString", @selector(drawAtPoint:withAttributes:), (IMP)new_ext_nsDrawPt, &orig_ext_nsDrawPt);
    AACExtHookI("NSString", @selector(drawInRect:withAttributes:), (IMP)new_ext_nsDrawRect, &orig_ext_nsDrawRect);
    AACExtHookI("NSString", @selector(drawWithRect:options:attributes:context:), (IMP)new_ext_nsDrawOpt, &orig_ext_nsDrawOpt);
    AACExtHookI("NSString", @selector(sizeWithAttributes:), (IMP)new_ext_nsSize, &orig_ext_nsSize);
    AACExtHookI("NSString", @selector(boundingRectWithSize:options:attributes:context:), (IMP)new_ext_nsBound, &orig_ext_nsBound);
    AACExtHookI("NSAttributedString", @selector(drawAtPoint:), (IMP)new_ext_asDrawPt, &orig_ext_asDrawPt);
    AACExtHookI("NSAttributedString", @selector(drawInRect:), (IMP)new_ext_asDrawRect, &orig_ext_asDrawRect);
    AACExtHookI("NSAttributedString", @selector(drawWithRect:options:context:), (IMP)new_ext_asDrawOpt, &orig_ext_asDrawOpt);
    AACExtHookI("NSAttributedString", @selector(size), (IMP)new_ext_asSize, &orig_ext_asSize);
    AACExtHookI("NSAttributedString", @selector(boundingRectWithSize:options:context:), (IMP)new_ext_asBound, &orig_ext_asBound);
    AACExtInstallDeepHooks();
}

// ---------------------------------------------------------------- làm mới giao diện

static void AACExtRefreshButtonConfig(UIButton *b) {
    @try {
        if (![b respondsToSelector:NSSelectorFromString(@"configuration")]) return;
        id cfg = [b valueForKey:@"configuration"];
        if (!cfg) return;
        id cc = [cfg copy];
        BOOL ch = NO;
        for (NSString *k in @[@"title", @"subtitle"]) {
            id t = [cc valueForKey:k];
            if ([t isKindOfClass:NSString.class] && AACExtNeeds(t)) {
                NSString *r = AACExtTr(t);
                if (r && ![r isEqualToString:t]) { [cc setValue:r forKey:k]; ch = YES; }
            }
        }
        if (ch) [b setValue:cc forKey:@"configuration"];
    } @catch (__unused id x) {}
}

static void AACExtRefreshConfig(UIView *v) {
    @try {
        NSString *key = nil;
        if ([v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class] ||
            [v isKindOfClass:UITableViewHeaderFooterView.class]) key = @"contentConfiguration";
        else {
            static Class lcv;
            static dispatch_once_t t;
            dispatch_once(&t, ^{ lcv = NSClassFromString(@"UIListContentView"); });
            if (lcv && [v isKindOfClass:lcv]) key = @"configuration";
        }
        if (!key || ![v respondsToSelector:NSSelectorFromString(key)]) return;
        id cfg = [v valueForKey:key];
        if (!cfg) return;
        id n = AACExtTrConfig(cfg);
        if (n && n != cfg) [v setValue:n forKey:key];
    } @catch (__unused id x) {}
}

// View tự vẽ chữ (drawRect:, Texture/AsyncDisplayKit) không thuộc UIKit: cần vẽ lại để chữ đã dịch hiện ngay.
static BOOL AACExtDrawsSelf(UIView *v) {
    static NSMapTable *memo;
    static IMP base;
    static dispatch_once_t t;
    dispatch_once(&t, ^{
        memo = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                     valueOptions:NSPointerFunctionsStrongMemory];
        base = class_getMethodImplementation(UIView.class, @selector(drawRect:));
    });
    Class c = object_getClass(v);
    if (!c) return NO;
    NSNumber *m = [memo objectForKey:(id)c];
    if (m) return m.boolValue;
    BOOL r = NO;
    const char *img = class_getImageName(c);
    BOOL sys = img && (strncmp(img, "/System/", 8) == 0 || strncmp(img, "/usr/", 5) == 0);
    if (!sys) {
        IMP cur = class_getMethodImplementation(c, @selector(drawRect:));
        if (cur && cur != base) r = YES;
        if (!r) {
            NSString *ln = NSStringFromClass(object_getClass(v.layer));
            if ([ln containsString:@"ASDisplayLayer"] || [ln containsString:@"AsyncLayer"]) r = YES;
        }
    }
    [memo setObject:@(r) forKey:(id)c];
    return r;
}

static void AACExtRefreshView(UIView *v, int depth) {
    if (!v || depth > 60) return;
    AACExtRefreshConfig(v);
    if (AACExtAllMode() && ![v isKindOfClass:UILabel.class] && AACExtDrawsSelf(v)) [v setNeedsDisplay];
    if ([v isKindOfClass:UILabel.class]) {
        AACExtFixLabel((UILabel *)v);
    } else if ([v isKindOfClass:UIButton.class]) {
        UIButton *b = (UIButton *)v;
        UIControlState sts[4] = { UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected, UIControlStateDisabled };
        for (int i = 0; i < 4; i++) {
            NSAttributedString *at = [b attributedTitleForState:sts[i]];
            if (at.length && AACExtNeeds(at.string)) { [b setAttributedTitle:at forState:sts[i]]; continue; }
            NSString *t = [b titleForState:sts[i]];
            if (t.length && AACExtNeeds(t)) [b setTitle:t forState:sts[i]];
        }
        AACExtRefreshButtonConfig(b);
    } else if ([v isKindOfClass:UITextView.class]) {
        UITextView *tv = (UITextView *)v;
        if (!tv.isEditable && !tv.isFirstResponder) {
            NSAttributedString *a = tv.attributedText;
            if (a.length && AACExtNeeds(a.string)) tv.attributedText = a;
        }
    } else if ([v isKindOfClass:UITextField.class]) {
        UITextField *tf = (UITextField *)v;
        NSString *ph = tf.placeholder;
        if (ph.length && AACExtNeeds(ph) && !tf.isFirstResponder) tf.placeholder = ph;
    } else if ([v isKindOfClass:UISearchBar.class]) {
        UISearchBar *sb = (UISearchBar *)v;
        NSString *ph = sb.placeholder;
        if (ph.length && AACExtNeeds(ph) && !sb.isFirstResponder) sb.placeholder = ph;
    } else if ([v isKindOfClass:UISegmentedControl.class]) {
        UISegmentedControl *sc = (UISegmentedControl *)v;
        for (NSUInteger i = 0; i < sc.numberOfSegments; i++) {
            NSString *t = [sc titleForSegmentAtIndex:i];
            if (t.length && AACExtNeeds(t)) [sc setTitle:t forSegmentAtIndex:i];
        }
    }
    if ([v.layer isKindOfClass:CATextLayer.class]) {
        CATextLayer *tl = (CATextLayer *)v.layer;
        id str = tl.string;
        if ([str isKindOfClass:NSString.class] && AACExtNeeds(str)) tl.string = str;
    }
    for (UIView *s in [v.subviews copy]) AACExtRefreshView(s, depth + 1);
}

static void AACExtForceView(UIView *v, int depth);
static void AACExtForceTitles(UIViewController *vc);
static BOOL gExtSweeping;

// Hộp thoại đang mở: dịch lại nội dung và các nút ngay khi có bản dịch.
static void AACExtRefreshAlert(UIAlertController *ac) {
    @try {
        NSString *m = ac.message;
        if (m.length && AACExtNeeds(m)) ac.message = m;
        for (UIAlertAction *a in [ac.actions copy]) {
            NSString *at = a.title;
            if (!at.length || !AACExtNeeds(at)) continue;
            NSString *r = AACExtTr(at);
            if (r.length && ![r isEqualToString:at]) [a setValue:r forKey:@"title"];
        }
    } @catch (__unused id x) {}
}

static void AACExtRefreshVC(UIViewController *vc, int depth) {
    if (!vc || depth > 20) return;
    if ([vc isKindOfClass:UIAlertController.class]) AACExtRefreshAlert((UIAlertController *)vc);
    if (gExtDylibKeys.count && !gExtSweeping && vc.isViewLoaded && AACExtClassSelected(object_getClass(vc))) {
        gExtSweeping = YES;
        @try {
            AACExtForceTitles(vc);
            AACExtForceView(vc.view, 0);
        } @catch (__unused id x) {}
        gExtSweeping = NO;
    }
    NSString *t = vc.title;
    if (t.length && AACExtNeeds(t)) vc.title = t;
    UINavigationItem *ni = vc.navigationItem;
    NSString *nt = ni.title;
    if (nt.length && AACExtNeeds(nt)) ni.title = nt;
    if ([vc.parentViewController isKindOfClass:UITabBarController.class]) {
        UITabBarItem *ti = vc.tabBarItem;
        NSString *tt = ti.title;
        if (tt.length && AACExtNeeds(tt)) ti.title = tt;
    }
    NSMutableArray *items = [NSMutableArray array];
    [items addObjectsFromArray:ni.leftBarButtonItems ?: @[]];
    [items addObjectsFromArray:ni.rightBarButtonItems ?: @[]];
    for (UIBarButtonItem *bi in items) {
        NSString *x = bi.title;
        if (x.length && AACExtNeeds(x)) bi.title = x;
    }
    for (UIViewController *c in [vc.childViewControllers copy]) AACExtRefreshVC(c, depth + 1);
    if (vc.presentedViewController) AACExtRefreshVC(vc.presentedViewController, depth + 1);
}

// ---------------------------------------------------------------- dịch sâu: quét giao diện của dylib đã chọn

static NSString *AACExtForceStr(NSString *t) {
    if (![t isKindOfClass:NSString.class] || !t.length || t.length > 600) return nil;
    NSString *r = AACExtTr(t);
    if (!r.length || [r isEqualToString:t]) r = AACExtResolveForced(t);
    return (r.length && ![r isEqualToString:t]) ? r : nil;
}

static void AACExtForceLabel(UILabel *lb) {
    @try {
        NSString *s = lb.text;
        if (![s isKindOfClass:NSString.class] || !s.length || s.length > 600) return;
        if (!(AACExtHasForeign(s) || AACExtLatinPhrase(s))) return;
        NSString *t = AACExtForceStr(s);
        if (!t.length) return;
        NSAttributedString *a = lb.attributedText;
        if (!a.length || [a.string containsString:@"\uFFFC"]) return;
        lb.attributedText = [[NSAttributedString alloc] initWithString:t attributes:[a attributesAtIndex:0 effectiveRange:NULL]];
    } @catch (__unused id x) {}
}

static void AACExtForceConfig(UIView *v) {
    @try {
        NSString *key = nil;
        if ([v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class] ||
            [v isKindOfClass:UITableViewHeaderFooterView.class]) key = @"contentConfiguration";
        else {
            static Class lcv2;
            static dispatch_once_t t2;
            dispatch_once(&t2, ^{ lcv2 = NSClassFromString(@"UIListContentView"); });
            if (lcv2 && [v isKindOfClass:lcv2]) key = @"configuration";
        }
        if (!key || ![v respondsToSelector:NSSelectorFromString(key)]) return;
        id cfg = [v valueForKey:key];
        if (!cfg) return;
        id n = AACExtForcedConfig(AACExtTrConfig(cfg));
        if (n && n != cfg) [v setValue:n forKey:key];
    } @catch (__unused id x) {}
}

static void AACExtForceView(UIView *v, int depth) {
    if (!v || depth > 40) return;
    @try {
        AACExtForceConfig(v);
        if ([v isKindOfClass:UILabel.class]) {
            AACExtForceLabel((UILabel *)v);
        } else if ([v isKindOfClass:UIButton.class]) {
            UIButton *b = (UIButton *)v;
            UIControlState sts[4] = { UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected, UIControlStateDisabled };
            for (int i = 0; i < 4; i++) {
                NSString *t = [b titleForState:sts[i]];
                NSString *r = AACExtForceStr(t);
                if (r.length) [b setTitle:r forState:sts[i]];
            }
            AACExtRefreshButtonConfig(b);
        } else if ([v isKindOfClass:UISegmentedControl.class]) {
            UISegmentedControl *sc = (UISegmentedControl *)v;
            for (NSUInteger i = 0; i < sc.numberOfSegments; i++) {
                NSString *r = AACExtForceStr([sc titleForSegmentAtIndex:i]);
                if (r.length) [sc setTitle:r forSegmentAtIndex:i];
            }
        }
        if ([v.layer isKindOfClass:CATextLayer.class]) {
            CATextLayer *tl = (CATextLayer *)v.layer;
            id str = tl.string;
            if ([str isKindOfClass:NSString.class]) {
                NSString *r = AACExtForceStr((NSString *)str);
                if (r.length) tl.string = r;
            }
        }
    } @catch (__unused id x) {}
    for (UIView *s in [v.subviews copy]) AACExtForceView(s, depth + 1);
}

static const void *kAACExtSweepKey = &kAACExtSweepKey;
static const void *kAACExtTrailKey = &kAACExtTrailKey;

// Bảng / danh sách do dylib đã chọn cung cấp dữ liệu: dịch mọi ô, tiêu đề nhóm, chân nhóm đang hiển thị.
static void AACExtSweepScroll(UIScrollView *sv) {
    if (!gExtOn || !gExtDylibKeys.count || gExtSweeping || !NSThread.isMainThread) return;
    if (!AACExtViewOwnedBySelected(sv)) return;
    gExtSweeping = YES;
    @try {
        for (UIView *s in [sv.subviews copy]) AACExtForceView(s, 0);
    } @catch (__unused id x) {}
    gExtSweeping = NO;
}

static void AACExtForceTitles(UIViewController *vc) {
    @try {
        NSString *r = AACExtForceStr(vc.title);
        if (r.length) vc.title = r;
        UINavigationItem *ni = vc.navigationItem;
        r = AACExtForceStr(ni.title);
        if (r.length) ni.title = r;
        r = AACExtForceStr(ni.prompt);
        if (r.length) ni.prompt = r;
        NSMutableArray *items = [NSMutableArray array];
        [items addObjectsFromArray:ni.leftBarButtonItems ?: @[]];
        [items addObjectsFromArray:ni.rightBarButtonItems ?: @[]];
        for (UIBarButtonItem *bi in items) {
            r = AACExtForceStr(bi.title);
            if (r.length) bi.title = r;
        }
        if ([vc.parentViewController isKindOfClass:UITabBarController.class]) {
            r = AACExtForceStr(vc.tabBarItem.title);
            if (r.length) vc.tabBarItem.title = r;
        }
    } @catch (__unused id x) {}
}

// Màn hình (view controller) thuộc dylib đã chọn: dịch toàn bộ cây view, giới hạn tần suất.
static void AACExtSweepVC(UIViewController *vc) {
    if (!vc || !gExtOn || !gExtDylibKeys.count || !NSThread.isMainThread || !vc.isViewLoaded) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    NSNumber *last = objc_getAssociatedObject(vc, kAACExtSweepKey);
    if (last && now - last.doubleValue < 0.15) {
        if (!objc_getAssociatedObject(vc, kAACExtTrailKey)) {
            objc_setAssociatedObject(vc, kAACExtTrailKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UIViewController *wv = vc;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIViewController *sv = wv;
                if (!sv) return;
                objc_setAssociatedObject(sv, kAACExtTrailKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                AACExtSweepVC(sv);
            });
        }
        return;
    }
    objc_setAssociatedObject(vc, kAACExtSweepKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (gExtSweeping) return;
    gExtSweeping = YES;
    @try {
        AACExtForceTitles(vc);
        AACExtForceView(vc.view, 0);
    } @catch (__unused id x) {}
    gExtSweeping = NO;
}

static IMP orig_ext_tvLay, orig_ext_cvLay, orig_ext_vcLay;

static void new_ext_tvLay(id self, SEL _cmd) {
    if (orig_ext_tvLay) ((void (*)(id, SEL))orig_ext_tvLay)(self, _cmd);
    if (gExtOn && gExtDylibKeys.count) AACExtSweepScroll((UIScrollView *)self);
}

static void new_ext_cvLay(id self, SEL _cmd) {
    if (orig_ext_cvLay) ((void (*)(id, SEL))orig_ext_cvLay)(self, _cmd);
    if (gExtOn && gExtDylibKeys.count) AACExtSweepScroll((UIScrollView *)self);
}

static void new_ext_vcLay(id self, SEL _cmd) {
    if (orig_ext_vcLay) ((void (*)(id, SEL))orig_ext_vcLay)(self, _cmd);
    if (gExtOn && gExtDylibKeys.count && AACExtClassSelected(object_getClass(self))) AACExtSweepVC((UIViewController *)self);
}

// Khoá chuỗi của NSBundle (SwiftUI Text("...") và NSLocalizedString). Chỉ dịch chuỗi thuộc dylib đã chọn
// (nằm trong danh sách chuỗi của dylib / đã học / nhập tay) hoặc do chính dylib đó gọi; bỏ qua gói hệ thống.
static NSString *AACExtLocalized(NSString *res, NSBundle *bundle, const void *ra) {
    if (!gExtOn || gExtLocDepth > 0 || ![res isKindOfClass:NSString.class] || !res.length || res.length > 600) return res;
    BOOL foreign = AACExtHasForeign(res);
    if (!foreign && (!gExtDylibKeys.count || !AACExtLatinPhrase(res))) return res;
    NSString *out = res;
    gExtLocDepth++;
    @try {
        NSString *bp = bundle.bundlePath;
        if (!([bp hasPrefix:@"/System/"] || [bp hasPrefix:@"/usr/"] || [bp hasPrefix:@"/Library/"])) {
            NSString *t = AACExtTr(res);
            if ((!t.length || [t isEqualToString:res]) && gExtDylibKeys.count && AACExtAddrSelected(ra)) t = AACExtResolveForced(res);
            if (t.length) out = t;
        }
    } @catch (__unused id x) {}
    gExtLocDepth--;
    return out;
}

static void AACExtInstallDeepHooks(void) {
    AACExtHookI("UITableView", @selector(layoutSubviews), (IMP)new_ext_tvLay, &orig_ext_tvLay);
    AACExtHookI("UICollectionView", @selector(layoutSubviews), (IMP)new_ext_cvLay, &orig_ext_cvLay);
    AACExtHookI("UIViewController", @selector(viewDidLayoutSubviews), (IMP)new_ext_vcLay, &orig_ext_vcLay);
}


static void AACExtRefreshAll(void) {
    if (!gExtOn) return;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in [((UIWindowScene *)sc).windows copy]) {
            AACExtRefreshView(w, 0);
            AACExtRefreshVC(w.rootViewController, 0);
        }
    }
    NSArray *pend = nil;
    @synchronized (AACExtLock()) {
        pend = [gExtPend copy];
        [gExtPend removeAllObjects];
    }
    for (AACWeak *pw in pend) {
        UIView *pv = pw.obj;
        if ([pv isKindOfClass:UIView.class]) AACExtForceView(pv, 0);
    }
}

static void AACExtRefreshNow(void) {
    gExtRefreshLast = CFAbsoluteTimeGetCurrent();
    @try { AACExtRefreshAll(); } @catch (__unused id x) {}
}

// Làm mới ngay khi bản dịch về (không cần thoát ra vào lại), cộng một lần quét bù cho view dựng muộn.
static void AACExtScheduleRefresh(void) {
    @synchronized (AACExtLock()) {
        if (gExtRefreshPending) return;
        gExtRefreshPending = YES;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        CFAbsoluteTime wait = 0.1 - (CFAbsoluteTimeGetCurrent() - gExtRefreshLast);
        if (wait < 0) wait = 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @synchronized (AACExtLock()) { gExtRefreshPending = NO; }
            AACExtRefreshNow();
            if (!gExtRefreshTrail) {
                gExtRefreshTrail = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    gExtRefreshTrail = NO;
                    AACExtRefreshNow();
                });
            }
        });
    });
}

// ---------------------------------------------------------------- điều khiển từ bảng cài đặt

static void AACExtReload(void) {
    @synchronized (AACExtLock()) {
        [gExtFoundNames removeAllObjects];
        [gExtClsMemo removeAllObjects];
        gExtScanCount = 0;
        gExtAddrGen++;
        [gExtSet removeAllObjects];
        [gExtFmt removeAllObjects];
        [gExtMemo removeAllObjects];
        [gExtMiss removeAllObjects];
        AACExtRebuildSub();
    }
}

static void AACExtSetEnabled(BOOL on) {
    [NSUserDefaults.standardUserDefaults setBool:on forKey:kExtOnKey];
    gExtOn = on;
    gExtPatchSrc = on;
    if (on) {
        AACExtInstallHooks();
        AACExtReload();
        AACExtScheduleRefresh();
        AACExtPatchAllSoon();
        AACExtAutoSoon();
    }
}

static NSString *AACExtEngineName(NSInteger e) {
    if (e == 1) return @"Yandex Translate";
    if (e == 2) return @"Bing Translator";
    return @"Google Translate";
}

static void AACExtSetEngine(NSInteger e) {
    gExtEngine = (e >= 0 && e <= 2) ? e : 0;
    [NSUserDefaults.standardUserDefaults setInteger:gExtEngine forKey:kExtEngineKey];
    @synchronized (AACExtLock()) {
        [gExtFailed removeAllObjects];
        [gExtRetry removeAllObjects];
    }
    AACExtKick();
}


static void AACExtSetDylibs(NSArray<NSString *> *names) {
    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    NSMutableSet<NSString *> *keys = [NSMutableSet set];
    for (id n in names) {
        if (![n isKindOfClass:NSString.class] || ![(NSString *)n length]) continue;
        NSString *k = [(NSString *)n lowercaseString];
        if ([keys containsObject:k]) continue;
        [keys addObject:k];
        [clean addObject:[(NSString *)n copy]];
    }
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (clean.count) [d setObject:clean forKey:kExtDylibsKey];
    else [d removeObjectForKey:kExtDylibsKey];
    [d removeObjectForKey:kExtDylibKey];
    @synchronized (AACExtLock()) {
        gExtDylibs = clean.count ? [clean copy] : nil;
        gExtDylibKeys = clean.count ? [keys copy] : nil;
    }
    AACExtReload();
    if (gExtOn) AACExtScheduleRefresh();
    AACExtPatchAllSoon();
    AACExtAutoSoon();
}

static BOOL AACExtIsSelected(NSString *name) {
    if (!name.length) return NO;
    NSString *k = name.lowercaseString;
    @synchronized (AACExtLock()) { return [gExtDylibKeys containsObject:k]; }
}

static BOOL AACExtSystemPath(NSString *p) {
    for (NSString *pre in @[@"/System/", @"/usr/", @"/Library/Apple/", @"/Developer/", @"/private/preboot/"]) {
        if ([p hasPrefix:pre]) return YES;
    }
    NSString *l = p.lowercaseString;
    for (NSString *k in @[@"substrate", @"ellekit", @"substitute", @"libhooker", @"tweakinject"]) {
        if ([l containsString:k]) return YES;
    }
    return NO;
}

static NSArray<NSDictionary *> *AACExtImages(void) {
    NSString *me = nil;
    Dl_info di;
    memset(&di, 0, sizeof di);
    if (dladdr((const void *)&AACExtHasForeign, &di) && di.dli_fname) me = [NSString stringWithUTF8String:di.dli_fname];
    NSMutableDictionary *by = [NSMutableDictionary dictionary];
    uint32_t cnt = _dyld_image_count();
    for (uint32_t i = 1; i < cnt; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        NSString *p = [NSString stringWithUTF8String:nm];
        if (!p.length || AACExtSystemPath(p) || (me && [p isEqualToString:me])) continue;
        NSString *n = p.lastPathComponent;
        if (!n.length || by[n]) continue;
        by[n] = @{ @"name": n, @"path": p };
    }
    return [by.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL da = [a[@"name"] hasSuffix:@".dylib"], db = [b[@"name"] hasSuffix:@".dylib"];
        if (da != db) return da ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
}

static NSString *AACExtStatus(void) {
    @synchronized (AACExtLock()) {
        if (gExtDylibs.count) {
            AACExtEnsureScan();
            if (!gExtFoundNames.count) return AACL(@"Chưa thấy dylib nào đang chạy trong ứng dụng");
            NSUInteger done = 0;
            for (NSString *str in gExtSet) {
                if (gExtUser[str] || gExtCache[str]) done++;
            }
            return [NSString stringWithFormat:AACL(@"Dylib đã nạp: %lu/%lu · chuỗi cần dịch: %lu · đã dịch: %lu"),
                    (unsigned long)gExtFoundNames.count, (unsigned long)gExtDylibKeys.count,
                    (unsigned long)gExtSet.count, (unsigned long)done];
        }
        return [NSString stringWithFormat:AACL(@"Bộ nhớ dịch: %lu chuỗi · nhập tay: %lu"),
                (unsigned long)gExtCache.count, (unsigned long)gExtUser.count];
    }
}

static NSUInteger AACExtPretranslate(void) {
    NSArray *arr = nil;
    @synchronized (AACExtLock()) {
        AACExtEnsureScan();
        NSMutableSet *pre = [gExtSet mutableCopy];
        [pre unionSet:gExtLearn ?: [NSSet set]];
        arr = pre.allObjects;
    }
    for (NSString *s in arr) AACExtEnqueueLow(s);
    return arr.count;
}

// Tự dịch trước ở nền chuỗi chữ ngoại ngữ của dylib đã chọn (và chuỗi đã học) ngay khi dylib được nạp,
// để lúc mở màn hình là đã có sẵn tiếng Việt.
static void AACExtAutoPretranslate(void) {
    if (!gExtOn) return;
    NSMutableArray<NSString *> *arr = [NSMutableArray array];
    @synchronized (AACExtLock()) {
        if (!gExtDylibKeys.count) return;
        AACExtEnsureScan();
        for (NSString *s in gExtSet) {
            if (gExtCache[s] || gExtUser[s] || !AACExtHasForeign(s)) continue;
            [arr addObject:s];
        }
        for (NSString *s in gExtLearn) {
            if (gExtCache[s] || gExtUser[s]) continue;
            [arr addObject:s];
        }
    }
    for (NSString *s in arr) AACExtEnqueueLow(s);
}

static void AACExtAutoSoon(void) {
    @synchronized (AACExtLock()) {
        if (gExtAutoPending) return;
        gExtAutoPending = YES;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @synchronized (AACExtLock()) { gExtAutoPending = NO; }
        @try { AACExtAutoPretranslate(); } @catch (__unused id x) {}
    });
}

static NSUInteger AACExtImportFile(NSURL *u) {
    NSData *data = [NSData dataWithContentsOfURL:u];
    if (!data.length) return 0;
    NSString *txt = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!txt) txt = [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
    if (!txt.length) return 0;
    id obj = nil;
    NSString *tr = [txt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([tr hasPrefix:@"{"]) {
        NSData *jd = [txt dataUsingEncoding:NSUTF8StringEncoding];
        obj = jd ? [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil] : nil;
    }
    if (![obj isKindOfClass:NSDictionary.class]) obj = [txt propertyListFromStringsFileFormat];
    if (![obj isKindOfClass:NSDictionary.class]) return 0;
    NSUInteger n = 0;
    for (id k in (NSDictionary *)obj) {
        id v = ((NSDictionary *)obj)[k];
        if ([k isKindOfClass:NSString.class] && [v isKindOfClass:NSString.class] && [(NSString *)v length] && [(NSString *)k length] && [(NSString *)k length] <= 600) {
            @synchronized (AACExtLock()) { gExtUser[k] = v; }
            n++;
        }
    }
    if (n) {
        @synchronized (AACExtLock()) {
            [gExtMemo removeAllObjects];
            [gExtMiss removeAllObjects];
            AACExtRebuildSub();
        }
        AACExtSaveSoon();
        AACExtScheduleRefresh();
    }
    return n;
}

// ---------------------------------------------------------------- xuất file dịch

static NSDictionary<NSString *, NSString *> *AACExtExportDict(void) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    @synchronized (AACExtLock()) {
        AACExtEnsureScan();
        [all addEntriesFromDictionary:gExtCache];
        [all addEntriesFromDictionary:gExtUser];
        if (gExtDylibs.count && (gExtSet.count || gExtLearn.count)) {
            NSMutableDictionary *f = [NSMutableDictionary dictionary];
            for (NSString *k in all) {
                if ([gExtSet containsObject:k] || [gExtLearn containsObject:k]) f[k] = all[k];
            }
            if (f.count) return [f copy];
        }
    }
    return [all copy];
}

static NSString *AACExtStringsQuote(NSString *s) {
    NSMutableString *m = [NSMutableString stringWithString:s];
    [m replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\n" withString:@"\\n" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\r" withString:@"\\r" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\t" withString:@"\\t" options:0 range:NSMakeRange(0, m.length)];
    return m;
}

static NSURL *AACExtWriteExport(NSDictionary<NSString *, NSString *> *d, BOOL json) {
    NSString *base = @"AccentColorAll";
    if (gExtDylibs.count == 1) {
        NSString *b = [gExtDylibs.firstObject stringByDeletingPathExtension];
        if (b.length) base = b;
    }
    base = [base stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    NSString *file = [NSString stringWithFormat:@"%@_vi.%@", base, json ? @"json" : @"strings"];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:file];
    NSData *data = nil;
    if (json) {
        data = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
    } else {
        NSMutableString *out = [NSMutableString string];
        for (NSString *k in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [out appendFormat:@"\"%@\" = \"%@\";\n", AACExtStringsQuote(k), AACExtStringsQuote(d[k])];
        }
        data = [out dataUsingEncoding:NSUTF8StringEncoding];
    }
    if (!data.length) return nil;
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    if (![data writeToFile:path atomically:YES]) return nil;
    return [NSURL fileURLWithPath:path];
}

static void AACExtClear(BOOL includeUser) {
    @synchronized (AACExtLock()) {
        [gExtCache removeAllObjects];
        [gExtFailed removeAllObjects];
        [gExtMemo removeAllObjects];
        [gExtMiss removeAllObjects];
        [gExtQueue removeAllObjects];
        [gExtQueued removeAllObjects];
        if (includeUser) [gExtUser removeAllObjects];
        AACExtRebuildSub();
    }
    AACExtSaveSoon();
}

static void AACExtInit(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    gExtCache = AACExtLoadFile(@"ExtTrans.json");
    gExtUser = AACExtLoadFile(@"ExtUser.json");
    gExtSet = [NSMutableSet set];
    gExtLearn = [NSMutableSet setWithArray:AACExtLoadFile(@"ExtLearn.json").allKeys];
    gExtFmt = [NSMutableArray array];
    gExtMemo = [NSMutableDictionary dictionary];
    gExtMiss = [NSMutableSet set];
    gExtQueue = [NSMutableArray array];
    gExtQueued = [NSMutableSet set];
    gExtFailed = [NSMutableDictionary dictionary];
    gExtFoundNames = [NSMutableSet set];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    id saved = [d objectForKey:kExtDylibsKey];
    if ([saved isKindOfClass:NSArray.class]) {
        for (id n in (NSArray *)saved) {
            if ([n isKindOfClass:NSString.class] && [(NSString *)n length]) [names addObject:n];
        }
    }
    NSString *oldName = [d stringForKey:kExtDylibKey];
    if (!names.count && oldName.length) [names addObject:oldName];
    NSMutableSet<NSString *> *keySet = [NSMutableSet set];
    NSMutableArray<NSString *> *uniq = [NSMutableArray array];
    for (NSString *n in names) {
        NSString *k = n.lowercaseString;
        if ([keySet containsObject:k]) continue;
        [keySet addObject:k];
        [uniq addObject:n];
    }
    gExtDylibs = uniq.count ? [uniq copy] : nil;
    gExtDylibKeys = uniq.count ? [keySet copy] : nil;
    AACExtRebuildSub();
    gExtOn = [d boolForKey:kExtOnKey];
    if (gExtOn) AACExtInstallHooks();
    NSInteger eg = [d integerForKey:kExtEngineKey];
    gExtEngine = (eg >= 0 && eg <= 2) ? eg : 0;
    gExtRetry = [NSMutableDictionary dictionary];
    gExtPatchSrc = gExtOn;
    gExtPatched = [NSMutableSet set];
    static dispatch_once_t patchOnce;
    dispatch_once(&patchOnce, ^{ _dyld_register_func_for_add_image(AACExtImageAdded); });
    AACExtPatchAllSoon();
    if (gExtOn) AACExtAutoSoon();
}

static UIColor *ColorFromHex(NSString *s) {
    s = [[s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] uppercaseString];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length != 6) return nil;
    unsigned v = 0;
    NSScanner *sc = [NSScanner scannerWithString:s];
    if (![sc scanHexInt:&v] || !sc.isAtEnd) return nil;
    gRaw = YES;
    UIColor *c = [UIColor colorWithRed:((v >> 16) & 255) / 255.0
                                 green:((v >> 8) & 255) / 255.0
                                  blue:(v & 255) / 255.0
                                 alpha:1.0];
    gRaw = NO;
    return c;
}

static NSString *HexFromRGB(CGFloat r, CGFloat g, CGFloat b) {
    #define CH(x) ((int)lround(fmax(0, fmin(1, x)) * 255))
    return [NSString stringWithFormat:@"%02X%02X%02X", CH(r), CH(g), CH(b)];
    #undef CH
}

static NSString *HexFromColor(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return HexFromRGB(r, g, b);
}

static UIColor *DarkVariant(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [c getRed:&r green:&g blue:&b alpha:&a];
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const CGFloat target = 0.6;
    if (lum >= target) return c;
    CGFloat f = (target - lum) / (1.0 - lum);
    gRaw = YES;
    UIColor *o = [UIColor colorWithRed:r + (1 - r) * f green:g + (1 - g) * f blue:b + (1 - b) * f alpha:1.0];
    gRaw = NO;
    return o;
}

static inline int BlueClass(CGFloat r, CGFloat g, CGFloat b) {
    CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
    if (b < mx || mx - mn < 0.001) return 0;
    CGFloat h = 60.0 * (4.0 + (r - g) / (mx - mn));
    if (h < 195.0 || h > 230.0) return 0;
    CGFloat sat = (mx - mn) / mx;
    if (mx >= 0.75 && sat >= 0.55) return 1;
    if (mx >= 0.90 && sat >= 0.05 && sat <= 0.30) return 2;
    return 0;
}

static BOOL CGRGBA(CGColorRef c, CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    if (!c) return NO;
    CGColorSpaceRef cs = CGColorGetColorSpace(c);
    if (!cs) return NO;
    size_t n = CGColorGetNumberOfComponents(c);
    const CGFloat *k = CGColorGetComponents(c);
    if (!k) return NO;
    CGColorSpaceModel m = CGColorSpaceGetModel(cs);
    if (m == kCGColorSpaceModelMonochrome && n >= 2) {
        *r = *g = *b = k[0]; *a = k[1];
        return YES;
    }
    if (m == kCGColorSpaceModelRGB && n >= 4) {
        *r = k[0]; *g = k[1]; *b = k[2]; *a = k[3];
        return YES;
    }
    return NO;
}

static inline BOOL IsOurs(CGColorRef c) {
    return c == gCGLight[0] || c == gCGDark[0] || c == gCGSoftLight[0] || c == gCGSoftDark[0] || c == gCGWhite;
}

static inline CGColorRef CGFor(int cat, BOOL soft) {
    if (gDark) return soft ? gCGSoftDark[cat] : gCGDark[cat];
    return soft ? gCGSoftLight[cat] : gCGLight[cat];
}

static NSString *CurHex(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    return [d stringForKey:kHexKey] ?: [d stringForKey:@"AccentColorAll_Hex_0"] ?: kDefaultHex;
}

static void RefreshCache(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (!gKeep) gKeep = [NSMutableArray new];
    gMaster = [d boolForKey:kMasterKey];
    gKbBarOn = [d boolForKey:kKbBarKey];
    gKbTopOn = [d boolForKey:kKbTopKey];
    gClipOn = [d boolForKey:kClipKey];
    gCopyLogOn = [d boolForKey:kCopyLogKey];
    if (gClipOn && gCopyLogOn) { gCopyLogOn = NO; [d setBool:NO forKey:kCopyLogKey]; }
    gClipAutoPaste = [d boolForKey:kClipAutoKey];
    gClipSaveImg = [d boolForKey:kClipImgKey];
    gBgDeclare = [d boolForKey:kBgDeclareKey];
    gHideSB = [d boolForKey:kHideSBKey];
    gHideHome = [d boolForKey:kHideHomeKey];
    UIColor *light = ColorFromHex(CurHex()) ?: ColorFromHex(kDefaultHex);
    UIColor *dark = DarkVariant(light);
    UIColor *dyn = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
    [gKeep addObject:dyn];
    if (gKeep.count > 8) [gKeep removeObjectAtIndex:0];
    if (!gCGWhite) gCGWhite = CGColorCreateGenericRGB(1, 1, 1, 1);
    CGFloat a = 1;
    [light getRed:&gRGBL[0] green:&gRGBL[1] blue:&gRGBL[2] alpha:&a];
    [dark getRed:&gRGBD[0] green:&gRGBD[1] blue:&gRGBD[2] alpha:&a];
    gCGLight[0] = CGColorCreateCopy(light.CGColor);
    gCGDark[0] = CGColorCreateCopy(dark.CGColor);
    gCGSoftLight[0] = CGColorCreateCopyWithAlpha(light.CGColor, 0.2);
    gCGSoftDark[0] = CGColorCreateCopyWithAlpha(dark.CGColor, 0.2);
    gColor[0] = dyn;
    gOn[0] = gMaster;
    gVersion++;
}

static BOOL IsDarkRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a, CGFloat thr) {
    return a >= 0.99 && r < thr && g < thr && b < thr;
}

static BOOL IsBlackColor(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    return [c getRed:&r green:&g blue:&b alpha:&a] && IsDarkRGBA(r, g, b, a, 0.03);
}
static BOOL IsInkColor(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    return [c getRed:&r green:&g blue:&b alpha:&a] && IsDarkRGBA(r, g, b, a, 0.16);
}
static BOOL IsWhiteColor(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    return [c getRed:&r green:&g blue:&b alpha:&a] && a >= 0.99 && r > 0.97 && g > 0.97 && b > 0.97;
}

static BOOL IsBlackCG(CGColorRef c) {
    CGFloat r, g, b, a;
    return CGRGBA(c, &r, &g, &b, &a) && IsDarkRGBA(r, g, b, a, 0.03);
}
static BOOL IsInkCG(CGColorRef c) {
    CGFloat r, g, b, a;
    return CGRGBA(c, &r, &g, &b, &a) && IsDarkRGBA(r, g, b, a, 0.16);
}
static BOOL IsWhiteCG(CGColorRef c) {
    CGFloat r, g, b, a;
    return CGRGBA(c, &r, &g, &b, &a) && a >= 0.99 && r > 0.97 && g > 0.97 && b > 0.97;
}

static BOOL IsFillCandidateCG(CGColorRef c)    { return IsBlackCG(c) || (gDark && IsWhiteCG(c)); }
static BOOL IsFillCandidateColor(UIColor *c)   { return IsBlackColor(c) || (gDark && IsWhiteColor(c)); }

static BOOL IsAccentCG(CGColorRef c) {
    if (!c || !gColor[0]) return NO;
    CGFloat r, g, b, a;
    if (!CGRGBA(c, &r, &g, &b, &a) || a < 0.99) return NO;
    for (int d = 0; d < 2; d++) {
        const CGFloat *q = d ? gRGBD : gRGBL;
        if (fabs(r - q[0]) < 0.02 && fabs(g - q[1]) < 0.02 && fabs(b - q[2]) < 0.02) return YES;
    }
    return NO;
}

static BOOL FillValid(CALayer *a) {
    if (!a || !IsAccentCG(a.backgroundColor)) return NO;
    CGSize sz = a.bounds.size;
    if (sz.width < 1 || sz.height < 1) return NO;
    CALayer *p = a;
    for (int i = 0; i < 6 && p; i++, p = p.superlayer) {
        if (p.hidden || p.opacity < 0.5f) return NO;
    }
    return YES;
}

static BOOL LayerUnderFill(CALayer *l) {
    for (int i = 0; i < 4 && l; i++, l = l.superlayer)
        if (FillValid(l)) return YES;
    return NO;
}

static BOOL LayerInsideFill(CALayer *l) {
    CALayer *p = l.superlayer;
    for (int i = 0; i < 4 && p; i++, p = p.superlayer) {
        if (!FillValid(p)) continue;
        CGRect r = [l convertRect:l.bounds toLayer:p];
        if (CGRectContainsRect(CGRectInset(p.bounds, -6, -6), r)) return YES;
    }
    return NO;
}

static CGColorRef IconShapeColor(CALayer *l) {
    if (gCGWhite && LayerInsideFill(l)) return gCGWhite;
    return CGFor(AACIcon, NO);
}

static CGColorRef LayerRemap(CGColorRef c, int cat, int *clsOut) {
    if (!c || !gOn[cat] || IsOurs(c)) return NULL;
    CGColorSpaceRef cs = CGColorGetColorSpace(c);
    if (!cs || CGColorSpaceGetModel(cs) != kCGColorSpaceModelRGB) return NULL;
    CGFloat r, g, b, a;
    if (!CGRGBA(c, &r, &g, &b, &a)) return NULL;
    int cls = BlueClass(r, g, b);
    if (cls == 0) return NULL;
    if (clsOut) *clsOut = cls;
    return CGFor(cat, cls == 2);
}

static UIColor *ColorRemap(UIColor *c, int cat, int *clsOut) {
    if (!c || !gOn[cat] || gRaw) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return nil;
    int cls = BlueClass(r, g, b);
    if (cls == 0) return nil;
    if (clsOut) *clsOut = cls;
    return cls == 2 ? [gColor[cat] colorWithAlphaComponent:0.2] : gColor[cat];
}

static UIColor *RemapRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    if (gRaw || !gMaster || !gOn[AACFill] || !gColor[AACFill]) return nil;
    int cls = BlueClass(r, g, b);
    if (!cls) return nil;
    CGFloat al = (cls == 2 ? 0.2 : 1.0) * a;
    if (al >= 0.99) return gColor[AACFill];
    gRaw = YES;
    UIColor *res = [gColor[AACFill] colorWithAlphaComponent:al];
    gRaw = NO;
    return res;
}

static BOOL RemapComps(CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    if (gRaw || !gMaster || !gOn[AACFill]) return NO;
    int cls = BlueClass(*r, *g, *b);
    if (!cls) return NO;
    const CGFloat *q = AccRGB();
    *a = *a * (cls == 2 ? 0.2 : 1.0);
    *r = q[0]; *g = q[1]; *b = q[2];
    return YES;
}

static inline void Unpre(const uint8_t *px, CGFloat *r, CGFloat *g, CGFloat *b) {
    CGFloat a = px[3];
    *r = fmin(1, px[0] / a); *g = fmin(1, px[1] / a); *b = fmin(1, px[2] / a);
}

static uint8_t *FlatBuf(UIImage *img, size_t *pw, size_t *ph, CGContextRef *pctx) {
    CGSize sz = img.size;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = img.scale > 0 ? img.scale : 1;
    fmt.opaque = NO;
    UIImage *flat = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *rc) {
            [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
        }];
    CGImageRef cg = flat.CGImage;
    size_t w = cg ? CGImageGetWidth(cg) : 0, h = cg ? CGImageGetHeight(cg) : 0;
    if (!cg || w == 0 || h == 0 || w > 256 || h > 256) return NULL;
    uint8_t *buf = calloc(w * h, 4);
    if (!buf) return NULL;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return NULL; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    *pw = w; *ph = h; *pctx = ctx;
    return buf;
}

static UIImage *FlatFinish(CGContextRef ctx, uint8_t *buf, CGFloat scale) {
    CGImageRef o = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    free(buf);
    if (!o) return nil;
    UIImage *out = [UIImage imageWithCGImage:o scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(o);
    return out;
}

#define AAC_MONO_N 64
static struct { CGImageRef img; int res; } gMonoRing[AAC_MONO_N];
static int gMonoNext;
static os_unfair_lock gMonoLock = OS_UNFAIR_LOCK_INIT;

static int CGImageIsBlackMono(CGImageRef cg) {
    if (!cg) return 0;
    os_unfair_lock_lock(&gMonoLock);
    for (int i = 0; i < AAC_MONO_N; i++) {
        if (gMonoRing[i].img == cg) { int r = gMonoRing[i].res; os_unfair_lock_unlock(&gMonoLock); return r; }
    }
    os_unfair_lock_unlock(&gMonoLock);
    if (!RATE_LIMIT(120)) return -1;
    int res = 0;
    enum { N = 24 };
    uint8_t buf[N * N * 4];
    memset(buf, 0, sizeof buf);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, N, N, 8, N * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), cg);
        CGContextRelease(ctx);
        int solid = 0, clear = 0, bad = 0;
        for (int i = 0; i < N * N; i++) {
            const uint8_t *px = buf + i * 4;
            if (px[3] < 40) { clear++; continue; }
            solid++;
            int mxc = MAX(px[0], MAX(px[1], px[2]));
            if (mxc * 100 > 30 * px[3]) { bad++; break; }
        }
        res = (solid >= 6 && clear >= 1 && bad == 0 && solid * 100 <= N * N * 62) ? 1 : 0;
        if (CGImageGetWidth(cg) <= 256 && CGImageGetHeight(cg) <= 256) {
            CGImageRef keep = CGImageRetain(cg);
            os_unfair_lock_lock(&gMonoLock);
            CGImageRef old = gMonoRing[gMonoNext].img;
            gMonoRing[gMonoNext].img = keep;
            gMonoRing[gMonoNext].res = res;
            gMonoNext = (gMonoNext + 1) % AAC_MONO_N;
            os_unfair_lock_unlock(&gMonoLock);
            if (old) CGImageRelease(old);
        }
    }
    return res;
}

static BOOL ImageIsBlackMono(UIImage *img) {
    NSNumber *cached = objc_getAssociatedObject(img, kMonoBlack);
    if (cached) return cached.boolValue;
    if (!img.CGImage || img.images.count > 1) return NO;
    int r = CGImageIsBlackMono(img.CGImage);
    if (r < 0) return NO;
    objc_setAssociatedObject(img, kMonoBlack, @(r == 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return r == 1;
}

static CGImageRef CopyTintedCG(CGImageRef src, CGColorRef color) {
    if (!src || !color) return NULL;
    size_t w = CGImageGetWidth(src), h = CGImageGetHeight(src);
    if (w == 0 || h == 0 || w > 512 || h > 512) return NULL;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    CGRect r = CGRectMake(0, 0, w, h);
    CGContextDrawImage(ctx, r, src);
    CGContextSetBlendMode(ctx, kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(ctx, color);
    CGContextFillRect(ctx, r);
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

static BOOL KbName(NSString *cn) {
    return [cn hasPrefix:@"UIKB"] || [cn containsString:@"Keyboard"] || [cn containsString:@"UIInputWindow"];
}

static BOOL ViewInKeyboard(UIView *v) {
    if (!v) return NO;
    if (gOwnUI > 0) {
        UIView *p = v;
        for (int i = 0; i < 20 && p; i++, p = p.superview)
            if (objc_getAssociatedObject(p, kNoTouch)) return NO;
    }
    UIWindow *w = v.window;
    if (w && AAC_CLS_KB(w.class)) return YES;
    for (int i = 0; i < 10 && v; i++, v = v.superview)
        if (AAC_CLS_KB(v.class)) return YES;
    return NO;
}

static BOOL IsKeyboardLayer(CALayer *l) {
    BOOL checked = NO;
    for (int i = 0; i < 10 && l; i++, l = l.superlayer) {
        if (gOwnUI > 0 && objc_getAssociatedObject(l, kNoTouch)) return NO;
        if (AAC_CLS_KB(l.class)) return YES;
        id d = l.delegate;
        if (d) {
            if (AAC_CLS_KB([d class])) return YES;
            if (!checked && [d isKindOfClass:UIView.class]) {
                checked = YES;
                if (ViewInKeyboard((UIView *)d)) return YES;
            }
        }
    }
    return NO;
}

static BOOL OnAccentKey(CALayer *l) {
    CGSize s = l.bounds.size;
    CALayer *p = l.superlayer;
    for (int i = 0; i < 2 && p; i++, p = p.superlayer) {
        CGPoint c = [l convertPoint:CGPointMake(s.width / 2, s.height / 2) toLayer:p];
        int n = 0;
        for (CALayer *o in p.sublayers) {
            if (++n > 24) break;
            if (o != l && objc_getAssociatedObject(o, kKbBlue) && CGRectContainsPoint(o.frame, c)) return YES;
        }
    }
    return NO;
}

__attribute__((unused)) static BOOL KbBadName(NSString *cn) {
    return [cn containsString:@"Candidate"] || [cn containsString:@"Prediction"] ||
           [cn containsString:@"Suggestion"] || [cn containsString:@"Autocorrect"] ||
           [cn containsString:@"QuickType"];
}

static BOOL SpaceGeom(CGPoint c, CGFloat lw) {
    CGSize ss = UIScreen.mainScreen.bounds.size;
    if (ss.width <= 0 || lw < 24 || lw > ss.width * 0.8) return NO;
    return fabs(c.x - ss.width / 2) <= ss.width * 0.22 && c.y >= ss.height * 0.6;
}

static BOOL SpaceKeyLabel(UIView *lb) {
    UIWindow *w = lb.window;
    if (!w) return NO;
    UIView *p = lb;
    for (int i = 0; i < 8 && p; i++, p = p.superview)
        if (AAC_CLS_BAD(p.class)) return NO;
    CGSize b = lb.bounds.size;
    CGPoint c = [lb convertPoint:CGPointMake(b.width / 2, b.height / 2) toView:nil];
    c = [w convertPoint:c toCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
    return SpaceGeom(c, b.width);
}

static BOOL SpaceKeyLayer(CALayer *l) {
    CGSize b = l.bounds.size;
    CGPoint pt = CGPointMake(b.width / 2, b.height / 2);
    CALayer *p = l;
    for (int i = 0; i < 30 && p; i++) {
        if (AAC_CLS_BAD(p.class)) return NO;
        id d = p.delegate;
        if (d && AAC_CLS_BAD([d class])) return NO;
        CALayer *sup = p.superlayer;
        if (!sup) break;
        pt = [p convertPoint:pt toLayer:sup];
        p = sup;
    }
    return SpaceGeom(pt, b.width);
}

static CGImageRef KbRender(CGImageRef src, size_t w, size_t h, BOOL spaceOK, int *pmode) {
    uint8_t *buf = calloc(w * h, 4);
    if (!buf) return NULL;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return NULL; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), src);

    size_t total = w * h;
    int solid = 0, blue = 0, gray = 0, blk = 0, lt = 0, clear = 0, lo = 0, hi = 0;
    for (size_t i = 0; i < total; i++) {
        const uint8_t *px = buf + i * 4;
        if (px[3] < 24) { clear++; continue; }
        solid++;
        CGFloat r, g, b;
        Unpre(px, &r, &g, &b);
        if (BlueClass(r, g, b) == 1) { blue++; continue; }
        CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
        if (mx - mn > 0.12) continue;
        gray++;
        CGFloat lum = (r + g + b) / 3.0;
        if (lum < 0.3) blk++;
        else if (lum > 0.75) lt++;
        if (lum < 0.6) lo++;
        if (lum > 0.8) hi++;
    }

    BOOL glyph = (size_t)clear * 100 >= 30 * total;
    int mode = 0;
    if (solid >= 30 && blue * 100 >= 35 * solid) mode = 1;
    else if (solid >= 20 && gray * 100 >= 85 * solid && glyph && lt * 100 >= 55 * solid && blk * 100 <= 20 * solid) mode = 3;
    else if (solid >= 20 && gray * 100 >= 85 * solid && blk >= 6 &&
             (blk * 100 <= 45 * solid || (size_t)clear * 100 >= 40 * total) &&
             (lt * 100 >= 20 * solid || (size_t)clear * 100 >= 30 * total)) mode = 2;
    else if (spaceOK && solid >= 200 && gray * 100 >= 85 * solid && hi >= 8 && hi * 100 <= 30 * solid &&
             lo * 100 >= 60 * solid) mode = 4;
    *pmode = mode;
    if (!mode) { CGContextRelease(ctx); free(buf); return NULL; }

    const CGFloat *q = AccRGB();
    for (size_t i = 0; i < total; i++) {
        uint8_t *px = buf + i * 4;
        if (px[3] == 0) continue;
        CGFloat a = px[3], r, g, b, n[3];
        Unpre(px, &r, &g, &b);
        if (mode == 1) {
            if (BlueClass(r, g, b) != 1) continue;
            n[0] = q[0]; n[1] = q[1]; n[2] = q[2];
        } else if (mode == 4) {
            CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
            if (mx - mn > 0.12) continue;
            CGFloat lum = (r + g + b) / 3.0;
            if (lum < 0.55) continue;
            CGFloat t = fmin(1, (lum - 0.55) / 0.3);
            CGFloat o[3] = { r, g, b };
            for (int k = 0; k < 3; k++) n[k] = o[k] * (1 - t) + q[k] * t;
        } else {
            CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
            if (mx - mn > 0.12) continue;
            CGFloat t = fmax(0, fmin(1, (r + g + b) / 3.0));
            for (int k = 0; k < 3; k++) n[k] = mode == 2 ? q[k] * (1 - t) + t : q[k] * t;
        }
        for (int k = 0; k < 3; k++) px[k] = (uint8_t)lround(fmax(0, fmin(1, n[k])) * a);
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    free(buf);
    return out;
}

static CGImageRef KbRecolor(CGImageRef src, CALayer *l) {
    if (!src || !gMaster || !gOn[AACIcon]) return NULL;
    size_t w = CGImageGetWidth(src), h = CGImageGetHeight(src);
    if (w < 8 || h < 8 || w > 1600 || h > 500) return NULL;
    BOOL big = w > 400;
    BOOL spaceOK = big && l && SpaceKeyLayer(l);
    if (!gKbCache) { gKbCache = [NSCache new]; gKbCache.countLimit = 400; }
    NSString *key = [NSString stringWithFormat:@"%p:%d:%d", src, gVersion * 2 + (gDark ? 1 : 0), spaceOK ? 1 : 0];
    NSArray *e = [gKbCache objectForKey:key];
    if (!e) {
        if (big) { if (!RATE_LIMIT(30)) return NULL; }
        else     { if (!RATE_LIMIT(400)) return NULL; }
        int mode = 0;
        CGImageRef o = KbRender(src, w, h, spaceOK, &mode);
        e = @[(__bridge id)src, o ? (__bridge id)o : (id)NSNull.null, @(mode)];
        if (o) CGImageRelease(o);
        [gKbCache setObject:e forKey:key];
    }
    int mode = [e[2] intValue];
    if (!mode) return NULL;
    if (big && !(mode == 2 || (spaceOK && (mode == 3 || mode == 4)))) return NULL;
    if (mode == 3 && l && OnAccentKey(l)) return NULL;
    if (mode == 1 && l) objc_setAssociatedObject(l, kKbBlue, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return CGImageRetain((__bridge CGImageRef)e[1]);
}

static void FixDoubleTint(CALayer *l) {
    if (!l || !gCGWhite) return;
    @try {
        id m = [l valueForKey:@"contentsMultiplyColor"];
        if (m && CFGetTypeID((__bridge CFTypeRef)m) == CGColorGetTypeID() &&
            !IsWhiteCG((__bridge CGColorRef)m)) {
            [l setContentsMultiplyColor:gCGWhite];
        }
    } @catch (NSException *e) {}
}

static void SetKbContents(CALayer *l, CGImageRef k) {
    gInContents = YES;
    l.contents = (__bridge id)k;
    gInContents = NO;
    FixDoubleTint(l);
}

static void KbLate(CALayer *l) {
    if (!l || !gMaster || !gOn[AACIcon] || !OnMain() || !l.superlayer) return;
    if (objc_getAssociatedObject(l, kKbSrc) || objc_getAssociatedObject(l, kContentsSrc) || objc_getAssociatedObject(l, kImgView)) return;
    id c = l.contents;
    if (!c || CFGetTypeID((__bridge CFTypeRef)c) != CGImageGetTypeID() || [l isKindOfClass:CAShapeLayer.class]) return;
    CGSize s = l.bounds.size;
    if (s.width > 800 || s.height > 240) return;
    NSNumber *n = objc_getAssociatedObject(l, kKbTries);
    if (objc_getAssociatedObject(l, kKbTried) != c) {
        objc_setAssociatedObject(l, kKbTried, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        n = nil;
    }
    if (n.intValue >= 4) return;
    objc_setAssociatedObject(l, kKbTries, @(n.intValue + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!IsKeyboardLayer(l)) return;
    CGImageRef k = KbRecolor((__bridge CGImageRef)c, l);
    if (!k) return;
    objc_setAssociatedObject(l, kKbSrc, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SetKbContents(l, k);
    CGImageRelease(k);
}

static NSString *TextOf(id s) {
    if ([s isKindOfClass:NSAttributedString.class]) return [(NSAttributedString *)s string];
    return [s isKindOfClass:NSString.class] ? s : nil;
}

static BOOL KbCol(UIColor *c, BOOL one) { return c && (IsInkColor(c) || (one && IsWhiteColor(c))); }

static BOOL KbGrayLum(CGFloat r, CGFloat g, CGFloat b, CGFloat a, BOOL allowLight) {
    if (a < 0.3) return NO;
    CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
    if (mx - mn > 0.12) return NO;
    CGFloat lum = (r + g + b) / 3.0;
    return lum < 0.4 || (allowLight && lum > 0.7);
}

static BOOL KbColSpace(UIColor *c, UITraitCollection *tc, BOOL allowLight) {
    if (!c) return NO;
    UIColor *rc = tc ? [c resolvedColorWithTraitCollection:tc] : c;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![rc getRed:&r green:&g blue:&b alpha:&a]) return NO;
    return KbGrayLum(r, g, b, a, allowLight);
}

static BOOL KbCGSpaceCol(CGColorRef c, BOOL allowLight) {
    if (!c || IsOurs(c)) return NO;
    CGFloat r, g, b, a;
    if (!CGRGBA(c, &r, &g, &b, &a)) return NO;
    return KbGrayLum(r, g, b, a, allowLight);
}

static BOOL KbColAny(UIColor *c, BOOL space, BOOL one, UITraitCollection *tc) {
    if (!c || c == gColor[AACIcon]) return NO;
    if (space) return KbColSpace(c, tc, one);
    return KbCol(c, one);
}

static NSMutableAttributedString *KbAttrFix(NSAttributedString *as, BOOL space, BOOL one, UITraitCollection *tc) {
    if (!as || as.length == 0 || !gColor[AACIcon]) return nil;
    __block NSMutableAttributedString *m = nil;
    [as enumerateAttribute:NSForegroundColorAttributeName
                   inRange:NSMakeRange(0, as.length)
                   options:0
                usingBlock:^(id v, NSRange r, BOOL *stop) {
        if ([v isKindOfClass:UIColor.class] && KbColAny((UIColor *)v, space, one, tc)) {
            if (!m) m = [as mutableCopy];
            [m addAttribute:NSForegroundColorAttributeName value:gColor[AACIcon] range:r];
        }
    }];
    return m;
}

static CGColorRef KbTextColor(CGColorRef c, id str, CALayer *l) {
    NSString *t = TextOf(str);
    if (!c || t.length == 0 || t.length > 40) return NULL;
    BOOL space = NO;
    if (t.length > 3) {
        if (!l || !(IsInkCG(c) || (gDark && IsWhiteCG(c)) || KbCGSpaceCol(c, gDark)) || !SpaceKeyLayer(l)) return NULL;
        space = YES;
    }
    if (IsInkCG(c) || (gDark && (t.length == 1 || space) && IsWhiteCG(c)) || (space && KbCGSpaceCol(c, gDark)))
        return CGFor(AACIcon, NO);
    return NULL;
}

static void KbTextFix(CALayer *l) {
    if (!gOn[AACIcon] || ![l isKindOfClass:CATextLayer.class]) return;
    CATextLayer *t = (CATextLayer *)l;
    id str = t.string;
    NSString *s = TextOf(str);
    if (s.length == 0 || s.length > 40) return;
    CGColorRef fg = t.foregroundColor;
    BOOL isAttr = [str isKindOfClass:NSAttributedString.class];
    BOOL longTxt = s.length > 3;
    BOOL fgHit = fg && (IsInkCG(fg) || (gDark && IsWhiteCG(fg)) || (longTxt && KbCGSpaceCol(fg, gDark)));
    if (!fgHit && !isAttr) return;
    if (!IsKeyboardLayer(l)) return;
    BOOL space = NO;
    if (longTxt) {
        if (!SpaceKeyLayer(l)) return;
        space = YES;
    }
    BOOL one = gDark && (s.length == 1 || space);
    if (fg && (IsInkCG(fg) || (one && IsWhiteCG(fg)) || (space && KbCGSpaceCol(fg, gDark)))) t.foregroundColor = CGFor(AACIcon, NO);
    if (isAttr && gColor[AACIcon]) {
        NSMutableAttributedString *m = KbAttrFix((NSAttributedString *)str, space, one, nil);
        if (m) t.string = m;
    }
}

static void KbLabelFix(UILabel *lb) {
    if (!gMaster || !gOn[AACIcon] || !gColor[AACIcon] || !OnMain()) return;
    NSString *t = lb.text ?: lb.attributedText.string;
    if (t.length == 0 || t.length > 40 || !ViewInKeyboard(lb)) return;
    BOOL space = NO;
    if (t.length > 3) {
        if (!SpaceKeyLabel(lb)) return;
        space = YES;
    }
    UITraitCollection *tc = lb.traitCollection;
    BOOL dk = gDark || tc.userInterfaceStyle == UIUserInterfaceStyleDark;
    BOOL one = dk && (t.length == 1 || space);
    if (KbColAny(lb.textColor, space, one, tc)) lb.textColor = gColor[AACIcon];
    NSMutableAttributedString *m = KbAttrFix(lb.attributedText, space, one, tc);
    if (m) lb.attributedText = m;
}

static void KbImageFix(UIImageView *iv) {
    if (gInKbFix || !gMaster || !gOn[AACIcon] || !OnMain()) return;
    UIImage *im = iv.image;
    if (!im || !im.CGImage || objc_getAssociatedObject(im, kKbImg) || objc_getAssociatedObject(im, kNoTouch)) return;
    if (im.isSymbolImage || im.renderingMode == UIImageRenderingModeAlwaysTemplate || im.images.count > 1) return;
    if (im.size.width > 96 || im.size.height > 96) {
        if (im.size.width > 600 || im.size.height > 120 || !SpaceKeyLayer(iv.layer)) return;
    }
    if (!ViewInKeyboard(iv)) return;
    CGImageRef k = KbRecolor(im.CGImage, iv.layer);
    if (!k) return;
    UIImage *out = [UIImage imageWithCGImage:k scale:im.scale orientation:im.imageOrientation];
    CGImageRelease(k);
    if (!out) return;
    objc_setAssociatedObject(out, kKbImg, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gInKbFix = YES;
    iv.image = out;
    gInKbFix = NO;
}

static BOOL NearControl(CALayer *l) {
    for (int i = 0; i < 4 && l; i++, l = l.superlayer) {
        if (AAC_CLS_CONTROL(l.class)) return YES;
    }
    return NO;
}

static BOOL HasAccentMark(CALayer *l) {
    return objc_getAssociatedObject(l, kFill) || objc_getAssociatedObject(l, kIconShape) ||
           objc_getAssociatedObject(l, kContentsSrc) || objc_getAssociatedObject(l, kKbSrc) ||
           IsAccentCG(l.backgroundColor);
}

static void KillShadowDown(CALayer *l, int depth) {
    if (!l || depth > 4 || !OnMain() || IsKeyboardLayer(l)) return;
    for (CALayer *s in [l.sublayers copy]) {
        CGSize z = s.bounds.size;
        if (z.height > 120 || z.width > 200 || NearControl(s)) continue;
        objc_setAssociatedObject(s, kNoShadow, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (s.shadowOpacity > 0) s.shadowOpacity = 0;
        KillShadowDown(s, depth + 1);
    }
}

static void KillShadowUp(CALayer *l, int levels) {
    if (!l || !OnMain()) return;
    for (int i = 0; i < levels && l; i++, l = l.superlayer) {
        if (IsKeyboardLayer(l)) break;
        CGSize s = l.bounds.size;
        if (s.height > 120) break;
        if (i > 0 && s.width > 120) break;
        if (NearControl(l)) break;
        objc_setAssociatedObject(l, kNoShadow, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (l.shadowOpacity > 0) l.shadowOpacity = 0;
    }
}

static BOOL SubtreeAccent(CALayer *l, int depth, int *budget) {
    if (!l || depth > 5 || *budget <= 0) return NO;
    for (CALayer *sub in l.sublayers) {
        if ((*budget)-- <= 0) break;
        if (HasAccentMark(sub)) return YES;
        if (SubtreeAccent(sub, depth + 1, budget)) return YES;
    }
    return NO;
}

static BOOL ShadowNamed(CALayer *l) {
    if (AAC_CLS_SHADOW(l.class)) return YES;
    id d = l.delegate;
    return d && AAC_CLS_SHADOW([d class]);
}

static BOOL ShadowEligible(CALayer *l) {
    if (!gMaster || !OnMain()) return NO;
    if (IsKeyboardLayer(l)) return NO;
    if (objc_getAssociatedObject(l, kNoShadow)) return YES;
    if (ShadowNamed(l)) {
        CGSize z = l.bounds.size;
        if (z.height <= 160 && z.width <= 800) return YES;
    }
    CGSize s = l.bounds.size;
    if (s.height > 120 || s.width > 200) return NO;
    if (NearControl(l)) return NO;
    if (HasAccentMark(l)) return YES;
    CGColorRef sc = l.shadowColor;
    if (sc && (IsAccentCG(sc) || IsOurs(sc))) return YES;
    CALayer *p = l.superlayer;
    for (int i = 0; i < 6 && p; i++, p = p.superlayer) {
        CGSize ps = p.bounds.size;
        if (ps.height > 120 || ps.width > 200) break;
        if (HasAccentMark(p)) return YES;
    }
    int budget = 60;
    return SubtreeAccent(l, 0, &budget);
}

static BOOL HasTwinSibling(CALayer *l) {
    CALayer *p = l.superlayer;
    if (!p) return NO;
    CGSize s = l.bounds.size;
    if (s.width < 6 || s.height < 6 || s.width > 64 || s.height > 64) return NO;
    int n = 0;
    for (CALayer *o in p.sublayers) {
        if (++n > 12) break;
        if (o == l || o.hidden || objc_getAssociatedObject(o, kInkTint)) continue;
        CGSize t = o.bounds.size;
        if (fabs(t.width - s.width) > 10 || fabs(t.height - s.height) > 10) continue;
        if (o.contents || [o isKindOfClass:CAShapeLayer.class] || o.sublayers.count > 0) return YES;
    }
    return NO;
}

static void GlowCheck(CALayer *l) {
    if (!l || !gMaster || !OnMain() || l.hidden) return;
    if (!objc_getAssociatedObject(l, kInkTint) || IsKeyboardLayer(l)) return;
    if (HasTwinSibling(l)) l.hidden = YES;
}

static void MarkInk(CALayer *l) {
    if (!l || !OnMain()) return;
    objc_setAssociatedObject(l, kInkTint, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak CALayer *wl = l;
    double delays[3] = { 0.0, 0.3, 1.0 };
    for (int i = 0; i < 3; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            GlowCheck(wl);
        });
    }
}

static void NoteTint(CALayer *l, CGColorRef c) {
    objc_setAssociatedObject(l, kTintWhite, @(c == gCGWhite), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void ReapplyContents(CALayer *l) {
    if (!OnMain()) return;
    id src = objc_getAssociatedObject(l, kContentsSrc);
    if (src) {
        CGColorRef ic = IconShapeColor(l);
        CGImageRef t = CopyTintedCG((__bridge CGImageRef)src, ic);
        if (t) { NoteTint(l, ic); SetKbContents(l, t); CGImageRelease(t); }
        return;
    }
    id ks = objc_getAssociatedObject(l, kKbSrc);
    if (ks) {
        CGImageRef t = KbRecolor((__bridge CGImageRef)ks, l);
        if (t) { SetKbContents(l, t); CGImageRelease(t); }
    }
}

static void RecheckContents(CALayer *l) {
    NSNumber *w = objc_getAssociatedObject(l, kTintWhite);
    if (!w || !objc_getAssociatedObject(l, kContentsSrc)) return;
    BOOL want = (IconShapeColor(l) == gCGWhite);
    if (want != w.boolValue) ReapplyContents(l);
}

static void ApplyShapeColor(CALayer *l) {
    NSNumber *m = objc_getAssociatedObject(l, kIconShape);
    if (!m || ![l isKindOfClass:CAShapeLayer.class]) return;
    CAShapeLayer *sh = (CAShapeLayer *)l;
    CGColorRef c = IconShapeColor(l);
    gInTry = YES;
    if (m.intValue & 1) sh.fillColor   = c;
    if (m.intValue & 2) sh.strokeColor = c;
    gInTry = NO;
}

static void RefreshLayerTree(CALayer *l, int depth) {
    if (depth > 40) return;
    if (gOn[AACIcon]) ApplyShapeColor(l);
    ReapplyContents(l);
    for (CALayer *sub in [l.sublayers copy]) RefreshLayerTree(sub, depth + 1);
}

static void RefreshViewTree(UIView *v, int depth) {
    if (depth > 40) return;
    if (gOn[AACFill]) {
        if ([v isKindOfClass:UISwitch.class]) ((UISwitch *)v).onTintColor = gColor[AACFill];
        else if ([v isKindOfClass:UISlider.class]) ((UISlider *)v).minimumTrackTintColor = gColor[AACFill];
    }
    if ([v isKindOfClass:UITabBar.class]) TabBarFix((UITabBar *)v);
    [v tintColorDidChange];
    [v setNeedsDisplay];
    for (UIView *s in [v.subviews copy]) RefreshViewTree(s, depth + 1);
}

static void ApplyAll(void) {
    RefreshCache();
    if (gOn[AACFill]) {
        [UISwitch appearance].onTintColor = gColor[AACFill];
        [UISlider appearance].minimumTrackTintColor = gColor[AACFill];
    }
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in [((UIWindowScene *)s).windows copy]) {
            gDark = (w.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
            w.tintColor = gOn[AACIcon] ? gColor[AACIcon] : nil;
            objc_setAssociatedObject(w, kTintVer, @(gVersion), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            RefreshViewTree(w, 0);
            RefreshLayerTree(w.layer, 0);
        }
    }
}

static void FixUnderFill(CALayer *l, int depth) {
    if (!l || depth > 6) return;
    for (CALayer *s in [l.sublayers copy]) {
        ApplyShapeColor(s);
        ReapplyContents(s);
        FixUnderFill(s, depth + 1);
    }
}

static void FixUnderFillView(UIView *v, int depth) {
    if (!v || depth > 6) return;
    for (UIView *sv in [v.subviews copy]) {
        [sv tintColorDidChange];
        [sv setNeedsDisplay];
        FixUnderFillView(sv, depth + 1);
    }
}

static void MarkFill(CALayer *l, UIView *v) {
    if (!OnMain() || l.bounds.size.height > 120) return;
    if (objc_getAssociatedObject(l, kFill)) return;
    objc_setAssociatedObject(l, kFill, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gFillCount++;
    KillShadowUp(l, 5);
    KillShadowDown(l, 0);
    if (gSafe) {
        dispatch_async(dispatch_get_main_queue(), ^{ FixUnderFill(l, 0); });
        return;
    }
    if (!v) v = ((AACWeak *)objc_getAssociatedObject(l, kOwner)).obj;
    __weak UIView *wv = v;
    dispatch_async(dispatch_get_main_queue(), ^{
        FixUnderFill(l, 0);
        UIView *sv = wv;
        if (sv) FixUnderFillView(sv, 0);
    });
}

static BOOL UnderFill(UIView *v) {
    for (int i = 0; i < 4 && v; i++) {
        CALayer *l = v.layer;
        if (objc_getAssociatedObject(l, kFill) && FillValid(l)) return YES;
        v = v.superview;
    }
    return NO;
}

static BOOL TintOnFill(UIView *v) {
    UIView *p = v;
    for (int i = 0; i < 4 && p; i++, p = p.superview) {
        CALayer *pl = p.layer;
        if (!objc_getAssociatedObject(pl, kFill) || !FillValid(pl)) continue;
        if (p == v) return YES;
        CGRect r = [v convertRect:v.bounds toView:p];
        if (CGRectContainsRect(CGRectInset(p.bounds, -6, -6), r)) return YES;
    }
    return NO;
}

static BOOL InControlKnob(CALayer *l) {
    for (int i = 0; i < 8 && l; i++, l = l.superlayer)
        if (objc_getAssociatedObject(l, kCtl)) return YES;
    return NO;
}

__attribute__((unused)) static BOOL GlassName(NSString *cn) {
    return [cn containsString:@"Glass"] || [cn containsString:@"Backdrop"] ||
           [cn containsString:@"Material"] || [cn containsString:@"VisualEffect"] ||
           [cn containsString:@"UISwitch"];
}

static BOOL InGlassLayer(CALayer *l) {
    for (int i = 0; i < 8 && l; i++, l = l.superlayer) {
        if (objc_getAssociatedObject(l, kCtl)) return YES;
        if (AAC_CLS_GLASS(l.class)) return YES;
    }
    return NO;
}

static BOOL InBackdropLayer(CALayer *l) {
    for (int i = 0; i < 3 && l; i++, l = l.superlayer) {
        if (AAC_CLS_BACKDROP(l.class)) return YES;
    }
    return NO;
}

static BOOL InControlView(UIView *v) {
    for (int i = 0; i < 6 && v; i++, v = v.superview) {
        if ([v isKindOfClass:UISwitch.class] || [v isKindOfClass:UISlider.class] ||
            [v isKindOfClass:UIVisualEffectView.class]) return YES;
        if (AAC_CLS_GLASS(v.class)) return YES;
    }
    return NO;
}

static void TagControl(UIView *v) {
    if (v && !objc_getAssociatedObject(v.layer, kCtl))
        objc_setAssociatedObject(v.layer, kCtl, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void SetOwner(UIView *v) {
    if (gSafe) return;
    CALayer *l = v.layer;
    if (objc_getAssociatedObject(l, kOwner)) return;
    AACWeak *w = [AACWeak new];
    w.obj = v;
    objc_setAssociatedObject(l, kOwner, w, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL LooksLikeAvatarView(UIView *v) {
    if (!v) return NO;
    CALayer *l = v.layer;
    if (!l.masksToBounds || l.cornerRadius <= 0) return NO;
    CGSize s = v.bounds.size;
    if (s.width <= 0 || s.height <= 0) return YES;
    return l.cornerRadius >= fmin(s.width, s.height) * 0.25;
}

static void ArrowFixView(UIView *v, int depth) {
    if (!v || depth > 3) return;
    for (UIView *sv in [v.subviews copy]) {
        if ([sv isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)sv;
            UIImage *im = iv.image;
            if (im && im.renderingMode != UIImageRenderingModeAlwaysTemplate &&
                !objc_getAssociatedObject(im, kArrowDone)) {
                UIImage *t = [im imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                if (t) {
                    objc_setAssociatedObject(t, kArrowDone, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    iv.image = t;
                }
            }
            iv.tintColor = UIColor.whiteColor;
        }
        [sv tintColorDidChange];
        ArrowFixView(sv, depth + 1);
    }
}

static void ArrowFix(CALayer *l) {
    if (!OnMain() || !l) return;
    __weak CALayer *wl = l;
    void (^work)(void) = ^{
        CALayer *ly = wl;
        if (!ly) return;
        FixUnderFill(ly, 0);
        id d = ly.delegate;
        if ([d isKindOfClass:UIView.class]) ArrowFixView((UIView *)d, 0);
    };
    dispatch_async(dispatch_get_main_queue(), work);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

static void TryBlack(CALayer *l) {
    if (!gOn[AACFill] || !OnMain()) return;
    if (InGlassLayer(l)) return;
    CGSize sz = l.bounds.size;
    if (l.contents || objc_getAssociatedObject(l, kImgView)) return;
    BOOL round = sz.width > 0 && fabs(sz.width - sz.height) < 2 && l.cornerRadius >= sz.width * 0.45;
    BOOL arrowBtn = round && sz.width >= 10 && sz.width <= 56 && l.sublayers.count > 0 &&
                    IsBlackCG(l.backgroundColor) && !IsKeyboardLayer(l);
    if (round && sz.width >= 40 && !arrowBtn) return;
    BOOL nested = LayerUnderFill(l.superlayer);
    CGColorRef bg = l.backgroundColor;
    BOOL cand = IsFillCandidateCG(bg) && !(IsWhiteCG(bg) && InControlKnob(l));
    if (cand && ((sz.height >= 14 && sz.height <= 64 && sz.width >= 14 && (l.cornerRadius >= 6 || nested)) || arrowBtn)) {
        l.backgroundColor = CGFor(AACFill, NO);
        MarkFill(l, nil);
        if (arrowBtn) ArrowFix(l);
    }
    if (l.borderWidth > 0 && IsBlackCG(l.borderColor) && (nested || LayerUnderFill(l))) {
        l.borderColor = CGFor(AACFill, NO);
    }
}

static void FixLabelBG(UILabel *lb) {
    if (!gMaster || !gOn[AACFill] || !OnMain()) return;
    UIColor *bg = lb.backgroundColor;
    if (!bg || !IsFillCandidateColor(bg) || lb.bounds.size.height > 64) return;
    if (UnderFill(lb.superview) || LayerUnderFill(lb.layer.superlayer)) lb.backgroundColor = UIColor.clearColor;
}

static void TryBlackShape(CAShapeLayer *sh) {
    if (!gOn[AACFill] || !OnMain() || !IsBlackCG(sh.fillColor)) return;
    CGPathRef path = sh.path;
    if (!path || CGPathIsEmpty(path)) return;
    CGRect b = CGPathGetBoundingBox(path);
    if (CGRectIsNull(b) || CGRectIsInfinite(b) || isnan(b.size.width) || isnan(b.size.height)) return;
    if (b.size.height < 20 || b.size.height > 64 || b.size.width < b.size.height * 1.6) return;
    sh.fillColor = CGFor(AACFill, NO);
}

static void StripWhiteShapeOutline(CAShapeLayer *sh) {
    if (gInTry || !gMaster || !OnMain()) return;
    CGColorRef st = sh.strokeColor;
    if (!st || sh.lineWidth > 3) return;
    CGFloat r, g, b, a;
    if (!CGRGBA(sh.fillColor, &r, &g, &b, &a) || a < 0.99 || r <= 0.97 || g <= 0.97 || b <= 0.97) return;
    NSNumber *m = objc_getAssociatedObject(sh, kIconShape);
    BOOL ours = (m.intValue & 2) != 0;
    BOOL dark = CGRGBA(st, &r, &g, &b, &a) && r < 0.3 && g < 0.3 && b < 0.3;
    if (!dark && !ours) return;
    CGPathRef path = sh.path;
    if (path && !CGPathIsEmpty(path)) {
        CGRect bb = CGPathGetBoundingBox(path);
        if (!CGRectIsNull(bb) && !CGRectIsInfinite(bb) && fmax(bb.size.width, bb.size.height) > 64) return;
    }
    gInTry = YES;
    sh.strokeColor = NULL;
    gInTry = NO;
    if (m) objc_setAssociatedObject(sh, kIconShape, @(m.intValue & ~2), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void TryBlackIconShape(CAShapeLayer *sh) {
    if (!gOn[AACIcon] || gInTry || !OnMain() || InGlassLayer(sh)) return;
    StripWhiteShapeOutline(sh);
    BOOL fill = IsInkCG(sh.fillColor), stroke = IsInkCG(sh.strokeColor);
    if (!fill && !stroke) return;
    CGPathRef path = sh.path;
    if (!path || CGPathIsEmpty(path)) return;
    CGRect b = CGPathGetBoundingBox(path);
    if (CGRectIsNull(b) || CGRectIsInfinite(b) || isnan(b.size.width) || isnan(b.size.height)) return;
    CGFloat mx = fmax(b.size.width, b.size.height);
    if (mx < 6 || mx > 48) return;
    gInTry = YES;
    int bits = 0;
    CGColorRef c = IconShapeColor(sh);
    if (fill)   { sh.fillColor   = c; bits |= 1; }
    if (stroke) { sh.strokeColor = c; bits |= 2; }
    gInTry = NO;
    NSNumber *old = objc_getAssociatedObject(sh, kIconShape);
    objc_setAssociatedObject(sh, kIconShape, @(bits | old.intValue), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    KillShadowUp(sh, 2);
    MarkInk(sh);
}

static NSHashTable *gPend;
static volatile int32_t gHasPend;
static os_unfair_lock gPendLock = OS_UNFAIR_LOCK_INIT;

static void RunCheck(CALayer *l, BOOL shape) {
    if (shape && [l isKindOfClass:CAShapeLayer.class]) {
        TryBlackShape((CAShapeLayer *)l);
        TryBlackIconShape((CAShapeLayer *)l);
    } else {
        TryBlack(l);
    }
}

static BOOL CheckDone(CALayer *l, BOOL shape) {
    if (shape && [l isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *sh = (CAShapeLayer *)l;
        return !IsInkCG(sh.fillColor) && !IsInkCG(sh.strokeColor);
    }
    return !IsFillCandidateCG(l.backgroundColor) && !(l.borderWidth > 0 && IsBlackCG(l.borderColor));
}

static void AddPending(CALayer *l, BOOL shape) {
    os_unfair_lock_lock(&gPendLock);
    if (!gPend) gPend = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    if (gPend.count > 400) { os_unfair_lock_unlock(&gPendLock); return; }
    [gPend addObject:l];
    gHasPend = 1;
    os_unfair_lock_unlock(&gPendLock);
    objc_setAssociatedObject(l, kPendShape, @(shape), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void PendingRun(CALayer *l) {
    BOOL has;
    os_unfair_lock_lock(&gPendLock);
    has = [gPend containsObject:l];
    os_unfair_lock_unlock(&gPendLock);
    if (!has) return;
    BOOL shape = [objc_getAssociatedObject(l, kPendShape) boolValue];
    RunCheck(l, shape);
    int n = [objc_getAssociatedObject(l, kAttempts) intValue] + 1;
    objc_setAssociatedObject(l, kAttempts, @(n), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (n >= 8 || CheckDone(l, shape)) {
        os_unfair_lock_lock(&gPendLock);
        [gPend removeObject:l];
        if (!gPend.count) gHasPend = 0;
        os_unfair_lock_unlock(&gPendLock);
    }
}

static void ScheduleCheck(CALayer *l, BOOL shape) {
    if (!l) return;
    if (OnMain()) {
        RunCheck(l, shape);
        if (CheckDone(l, shape)) return;
    }
    if (gSafe) return;
    AddPending(l, shape);
    if (gPending > 96) return;
    __sync_fetch_and_add(&gPending, 1);
    dispatch_async(dispatch_get_main_queue(), ^{
        RunCheck(l, shape);
        __sync_fetch_and_sub(&gPending, 1);
    });
}

static UIImage *ShadowStripImage(UIImage *img) {
    if (!img || !gMaster || !gOn[AACIcon] || !OnMain()) return img;
    if (objc_getAssociatedObject(img, kStripSrc)) return img;
    if (img.isSymbolImage || img.renderingMode == UIImageRenderingModeAlwaysTemplate || img.images.count > 1) return img;
    if (!UIEdgeInsetsEqualToEdgeInsets(img.capInsets, UIEdgeInsetsZero)) return img;
    CGSize sz = img.size;
    if (sz.width < 14 || sz.height < 14 || sz.width > 64 || sz.height > 64) return img;
    NSNumber *state = objc_getAssociatedObject(img, kStripState);
    if (state) return state.boolValue ? (objc_getAssociatedObject(img, kStripOut) ?: img) : img;
    if (!RATE_LIMIT(50)) return img;

    size_t w = 0, h = 0; CGContextRef ctx = NULL;
    uint8_t *buf = FlatBuf(img, &w, &h, &ctx);
    if (!buf) {
        objc_setAssociatedObject(img, kStripState, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return img;
    }
    int solid = 0, light = 0, dark = 0, darkOpq = 0, colored = 0, clear = 0;
    for (size_t i = 0; i < w * h; i++) {
        const uint8_t *px = buf + i * 4;
        if (px[3] < 24) { clear++; continue; }
        solid++;
        CGFloat r, g, b;
        Unpre(px, &r, &g, &b);
        CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
        if (mx - mn > 0.15) { colored++; continue; }
        CGFloat lum = (r + g + b) / 3.0;
        if (lum < 0.35) { dark++; if (px[3] >= 200) darkOpq++; }
        else if (lum > 0.8 && px[3] >= 200) light++;
    }
    BOOL ok = solid >= 20 && colored * 10 <= solid && light * 100 >= 20 * solid &&
              dark * 100 >= 5 * solid && darkOpq <= light &&
              (size_t)clear * 100 >= 25 * w * h;
    if (!ok) {
        CGContextRelease(ctx);
        free(buf);
        objc_setAssociatedObject(img, kStripState, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return img;
    }
    for (size_t i = 0; i < w * h; i++) {
        uint8_t *px = buf + i * 4;
        if (px[3] == 0) continue;
        CGFloat r, g, b;
        Unpre(px, &r, &g, &b);
        CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
        if (mx - mn > 0.15) continue;
        if ((r + g + b) / 3.0 < 0.4) px[0] = px[1] = px[2] = px[3] = 0;
    }
    UIImage *out = FlatFinish(ctx, buf, img.scale > 0 ? img.scale : 1);
    if (!out) return img;
    objc_setAssociatedObject(out, kStripSrc, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kStripState, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kStripOut, out, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out;
}

static UIImage *IconRemapImage(UIImage *img) {
    if (!img || !gMaster || !gOn[AACIcon] || !OnMain()) return img;
    if (img.renderingMode == UIImageRenderingModeAlwaysTemplate || img.isSymbolImage) return img;
    CGSize sz = img.size;
    if (sz.width < 8 || sz.height < 8 || sz.width > 64 || sz.height > 64) return img;
    if (!ImageIsBlackMono(img)) return img;
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *BlueImageRemap(UIImage *img) {
    if (!img || !gMaster || !gOn[AACIcon] || !OnMain()) return img;
    if (objc_getAssociatedObject(img, kBlueSrc) || objc_getAssociatedObject(img, kAccentSrc)) return img;
    if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) return img;
    CGSize sz = img.size;
    if (sz.width < 8 || sz.height < 8 || sz.width > 64 || sz.height > 64 || img.images.count > 1) return img;

    NSNumber *state = objc_getAssociatedObject(img, kBlueState);
    if (state && !state.boolValue) return img;
    int want = gVersion * 2 + (gDark ? 1 : 0);
    if (state) {
        UIImage *cached = objc_getAssociatedObject(img, kBlueOut);
        if (cached && [objc_getAssociatedObject(img, kBlueStamp) intValue] == want) return cached;
    } else if (!RATE_LIMIT(60)) {
        return img;
    }

    size_t w = 0, h = 0; CGContextRef ctx = NULL;
    uint8_t *buf = FlatBuf(img, &w, &h, &ctx);
    if (!buf) {
        objc_setAssociatedObject(img, kBlueState, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return img;
    }
    int solid = 0, blue = 0, other = 0;
    for (size_t i = 0; i < w * h; i++) {
        const uint8_t *px = buf + i * 4;
        if (px[3] < 24) continue;
        solid++;
        CGFloat r, g, b;
        Unpre(px, &r, &g, &b);
        if (BlueClass(r, g, b)) blue++; else other++;
    }
    if (!(solid >= 6 && blue > 0 && other * 40 <= solid)) {
        CGContextRelease(ctx);
        free(buf);
        objc_setAssociatedObject(img, kBlueState, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return img;
    }
    const CGFloat *q = AccRGB();
    for (size_t i = 0; i < w * h; i++) {
        uint8_t *px = buf + i * 4;
        if (px[3] < 24) continue;
        CGFloat r, g, b;
        Unpre(px, &r, &g, &b);
        int cls = BlueClass(r, g, b);
        if (!cls) continue;
        CGFloat al = (px[3] / 255.0) * (cls == 2 ? 0.2 : 1.0);
        for (int k = 0; k < 3; k++) px[k] = (uint8_t)lround(fmax(0, fmin(1, q[k])) * al * 255);
        px[3] = (uint8_t)lround(al * 255);
    }
    UIImage *out = FlatFinish(ctx, buf, img.scale > 0 ? img.scale : 1);
    if (!out) return img;
    objc_setAssociatedObject(out, kBlueSrc, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kBlueState, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kBlueOut, out, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kBlueStamp, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out;
}

static UIImage *DualImageRemap(UIImage *img) {
    if (!img || !gMaster || !gOn[AACIcon] || !OnMain()) return img;
    if (objc_getAssociatedObject(img, kDualSrc) || objc_getAssociatedObject(img, kBlueSrc) || objc_getAssociatedObject(img, kAccentSrc)) return img;
    if (img.renderingMode == UIImageRenderingModeAlwaysTemplate || img.isSymbolImage) return img;
    CGSize sz = img.size;
    if (sz.width < 18 || sz.height < 18 || sz.width > 44 || sz.height > 44 || img.images.count > 1) return img;

    NSNumber *state = objc_getAssociatedObject(img, kDualState);
    if (state && !state.boolValue) return img;
    int want = gVersion * 2 + (gDark ? 1 : 0);
    if (state) {
        UIImage *cached = objc_getAssociatedObject(img, kDualOut);
        if (cached && [objc_getAssociatedObject(img, kDualStamp) intValue] == want) return cached;
    } else if (!RATE_LIMIT(40)) {
        return img;
    }

    size_t w = 0, h = 0; CGContextRef ctx = NULL;
    uint8_t *buf = FlatBuf(img, &w, &h, &ctx);
    if (!buf) {
        objc_setAssociatedObject(img, kDualState, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return img;
    }
    int solid = 0, blk = 0, mid = 0, other = 0, opq = 0, opqBlk = 0;
    for (size_t i = 0; i < w * h; i++) {
        const uint8_t *px = buf + i * 4;
        if (px[3] < 24) continue;
        solid++;
        CGFloat r, g, b;
        Unpre(px, &r, &g, &b);
        CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
        if (mx - mn > 0.12) { other++; continue; }
        CGFloat lum = (r + g + b) / 3.0;
        if (px[3] >= 200) { opq++; if (lum < 0.16) opqBlk++; }
        if (lum < 0.16) blk++;
        else if (lum > 0.25 && lum < 0.75) mid++;
    }
    BOOL ok = solid >= 30 && other * 30 <= solid && blk * 100 >= 30 * solid && mid * 100 <= 18 * solid &&
              opq > 0 && opqBlk * 100 >= 40 * opq;
    if (!ok) {
        CGContextRelease(ctx);
        free(buf);
        objc_setAssociatedObject(img, kDualState, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return img;
    }
    const CGFloat *q = AccRGB();
    for (size_t i = 0; i < w * h; i++) {
        uint8_t *px = buf + i * 4;
        if (px[3] == 0) continue;
        CGFloat a = px[3], r, g, b;
        Unpre(px, &r, &g, &b);
        CGFloat mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b));
        if (mx - mn > 0.12) continue;
        CGFloat t = fmax(0, fmin(1, (r + g + b) / 3.0));
        for (int k = 0; k < 3; k++) px[k] = (uint8_t)lround((q[k] * (1 - t) + t) * a);
    }
    UIImage *out = FlatFinish(ctx, buf, img.scale > 0 ? img.scale : 1);
    if (!out) return img;
    objc_setAssociatedObject(out, kDualSrc, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kDualState, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kDualOut, out, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(img, kDualStamp, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out;
}

static UIImage *IconFix(UIImage *img) {
    if (img && objc_getAssociatedObject(img, kNoTouch)) return img;
    return DualImageRemap(BlueImageRemap(IconRemapImage(ShadowStripImage(img))));
}

static UIColor *IconTintFix(UIColor *c) {
    if (gTintBypass) return c;
    if (gMaster && gOn[AACIcon] && c && OnMain()) {
        if (IsInkColor(c)) return gColor[AACIcon];
        UIColor *n = ColorRemap(c, AACIcon, NULL);
        if (n) return n;
    }
    return c;
}

static BOOL BigImageView(UIView *v) {
    if (![v isKindOfClass:UIImageView.class]) return NO;
    CGSize b = v.bounds.size;
    if (b.width > 0 && b.height > 0) return b.width > 120 && b.height > 120;
    UIImage *im = ((UIImageView *)v).image;
    return im && im.size.width > 120 && im.size.height > 120;
}

static void KeepInkOrig(UIImage *out, UIImage *base, UIColor *c, NSInteger mode) {
    if (!out || !base || !c || !IsInkColor(c)) return;
    objc_setAssociatedObject(out, kInkOrig, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(out, kInkBase, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(out, kInkMode, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void BigInkFix(UIImageView *iv) {
    if (!gDark || !gMaster || !OnMain()) return;
    CGSize b = iv.bounds.size;
    if (b.width <= 120 || b.height <= 120) return;
    UIImage *im = iv.image;
    if (!im) return;
    UIImage *base = objc_getAssociatedObject(im, kInkBase);
    UIColor *orig = objc_getAssociatedObject(im, kInkOrig);
    if (!base || !orig) return;
    NSInteger mode = [objc_getAssociatedObject(im, kInkMode) integerValue];
    gTintBypass = YES;
    UIImage *r = [base imageWithTintColor:orig renderingMode:(UIImageRenderingMode)mode];
    gTintBypass = NO;
    if (r) iv.image = r;
}

static BOOL gInLargeFix;
static void LargeAccentFix(CALayer *l) {
    if (!gSafe || !gDark || !gMaster || !OnMain() || gInLargeFix || !l) return;
    CGSize s = l.bounds.size;
    if (s.width < 200 || s.height < 200) return;
    gInLargeFix = YES;
    @try {
        if ([l isKindOfClass:CAGradientLayer.class]) {
            CAGradientLayer *g = (CAGradientLayer *)l;
            NSArray *cols = g.colors;
            if (cols.count) {
                BOOL hit = NO;
                NSMutableArray *m = [NSMutableArray arrayWithCapacity:cols.count];
                for (id c in cols) {
                    if (c && CFGetTypeID((__bridge CFTypeRef)c) == CGColorGetTypeID() && IsAccentCG((__bridge CGColorRef)c)) {
                        CGColorRef clr = CGColorCreateCopyWithAlpha((__bridge CGColorRef)c, 0);
                        if (clr) { [m addObject:(__bridge_transfer id)clr]; hit = YES; continue; }
                    }
                    [m addObject:c];
                }
                if (hit) g.colors = m;
            }
        }
        if (l.contents && gCGWhite) {
            id mc = [l valueForKey:@"contentsMultiplyColor"];
            if (mc && CFGetTypeID((__bridge CFTypeRef)mc) == CGColorGetTypeID() && IsAccentCG((__bridge CGColorRef)mc))
                [l setContentsMultiplyColor:gCGWhite];
        }
        if (l.mask && l.backgroundColor && IsAccentCG(l.backgroundColor)) l.backgroundColor = NULL;
    } @catch (NSException *e) {}
    gInLargeFix = NO;
}

static BOOL InTabBar(UIView *v) {
    for (int i = 0; i < 10 && v; i++, v = v.superview)
        if ([v isKindOfClass:UITabBar.class]) return YES;
    return NO;
}

static UIImage *TabColorize(UIImage *im) {
    if (!im || !gMaster || !gOn[AACIcon] || !OnMain()) return im;
    int want = gVersion * 2 + (gDark ? 1 : 0);
    UIImage *src = objc_getAssociatedObject(im, kAccentSrc);
    NSNumber *stamp = objc_getAssociatedObject(im, kAccentStamp);
    if (src && stamp.intValue == want) return im;
    UIImage *base = src ?: im;
    CGSize sz = base.size;
    if (sz.width > 80 || sz.height > 80) return im;
    BOOL ok = base.renderingMode == UIImageRenderingModeAlwaysTemplate || base.isSymbolImage || ImageIsBlackMono(base);
    if (!ok) return im;
    UIColor *c = [UIColor colorWithCGColor:CGFor(AACIcon, NO)];
    UIImage *out = [base imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (!out) return im;
    objc_setAssociatedObject(out, kAccentSrc, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(out, kAccentStamp, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out;
}

static void TabFixView(UIView *v, int depth) {
    if (depth > 10) return;
    if ([v isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)v;
        UIImage *im = iv.image;
        if (im && !LooksLikeAvatarView(iv)) {
            UIImage *n = TabColorize(IconRemapImage(im));
            if (n != im) iv.image = n;
        }
    }
    for (UIView *s in [v.subviews copy]) TabFixView(s, depth + 1);
}

static void TabBarFix(UITabBar *bar) {
    if (!bar || !gMaster || !gOn[AACIcon] || gInTabFix || !OnMain()) return;
    gInTabFix = YES;
    TabFixView(bar, 0);
    gInTabFix = NO;
}

static void TabBarFixLater(UITabBar *bar) {
    dispatch_async(dispatch_get_main_queue(), ^{ TabBarFix(bar); });
}

static void TabLabelFix(UILabel *lb) {
    if (!gMaster || !gOn[AACIcon] || !gColor[AACIcon] || !OnMain()) return;
    if (lb.textColor == gColor[AACIcon] || !InTabBar(lb)) return;
    lb.textColor = gColor[AACIcon];
}

static BOOL gPanelShown;
static BOOL gPanelPending;

static void ClosePanelWindow(void) {
    gPanelShown = NO;
    gPanelPending = NO;
}

static BOOL VCBusy(UIViewController *vc) {
    if (!vc || !vc.viewIfLoaded.window) return YES;
    if (vc.isBeingPresented || vc.isBeingDismissed || vc.isMovingToParentViewController || vc.isMovingFromParentViewController) return YES;
    if (vc.transitionCoordinator != nil) return YES;
    return [vc isKindOfClass:UIAlertController.class];
}

static UIViewController *TopVC(void) {
    UIWindow *best = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        if (sc.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in [((UIWindowScene *)sc).windows copy]) {
            if (w.hidden || w.windowLevel != UIWindowLevelNormal || !w.rootViewController) continue;
            if (w.isKeyWindow) { best = w; break; }
            if (!best) best = w;
        }
        if (best && best.isKeyWindow) break;
    }
    UIViewController *vc = best.rootViewController;
    for (int i = 0; i < 20 && vc; i++) {
        UIViewController *next = nil;
        UIViewController *pr = vc.presentedViewController;
        if (pr && !pr.isBeingDismissed) next = pr;
        else if ([vc isKindOfClass:UINavigationController.class]) {
            UIViewController *vis = ((UINavigationController *)vc).visibleViewController;
            if (vis && vis != vc) next = vis;
        } else if ([vc isKindOfClass:UITabBarController.class]) {
            UIViewController *sel = ((UITabBarController *)vc).selectedViewController;
            if (sel && sel != vc) next = sel;
        }
        if (!next) break;
        vc = next;
    }
    return vc;
}

static NSString *PeekCrash(void);
static void ClearCrash(void);
static void KbBarRefreshAll(void);
static void IPATweaksSetBackgroundKeepAliveEnabled(BOOL on);

static void ClipHide(BOOL restore, void (^done)(void));
static void ClipClear(int mode);
static void AACApplySystemBars(void);

static BOOL HostDeclaresAudioRaw(void) {
    static int cached = -1;
    if (cached < 0) {
        NSString *p = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:p] error:nil];
        id m = d[@"UIBackgroundModes"];
        cached = ([m isKindOfClass:NSArray.class] && [(NSArray *)m containsObject:@"audio"]) ? 1 : 0;
    }
    return cached == 1;
}

// ======================= Giao diện bảng cài đặt (Accent) =======================
static NSString *const kThemeKey = @"AccentColorAll_PanelTheme"; // 0 theo hệ thống · 1 sáng · 2 tối
static const void *kAACInfoText = &kAACInfoText;
static const void *kAACInfoPrev = &kAACInfoPrev;
static const void *kAACInfoCtl = &kAACInfoCtl;
static const void *kAACSlKey = &kAACSlKey;
static const void *kAACSlFmt = &kAACSlFmt;
static const void *kAACSlMul = &kAACSlMul;
static const void *kAACSlLabel = &kAACSlLabel;

static UIColor *AACDyn(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}
static UIColor *AACBgColor(void)   { return AACDyn([UIColor colorWithRed:0.949 green:0.949 blue:0.969 alpha:1], UIColor.blackColor); }
static UIColor *AACCardColor(void) { return AACDyn(UIColor.whiteColor, [UIColor colorWithRed:0.106 green:0.106 blue:0.114 alpha:1]); }
static UIColor *AACSepColor(void)  { return AACDyn([UIColor colorWithWhite:0 alpha:0.10], [UIColor colorWithWhite:1 alpha:0.10]); }
static UIColor *AACChipColor(void) { return AACDyn([UIColor colorWithWhite:0 alpha:0.06], [UIColor colorWithWhite:1 alpha:0.14]); }

static UIUserInterfaceStyle AACThemeStyle(void) {
    NSInteger t = [NSUserDefaults.standardUserDefaults integerForKey:kThemeKey];
    return t == 1 ? UIUserInterfaceStyleLight : (t == 2 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified);
}

static UIButton *AACCircleButton(NSString *symbol, id target, SEL action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(0, 0, 36, 36);
    b.backgroundColor = AACChipColor();
    b.layer.cornerRadius = 18;
    b.tintColor = UIColor.labelColor;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
    [b setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [b.widthAnchor constraintEqualToConstant:36].active = YES;
    [b.heightAnchor constraintEqualToConstant:36].active = YES;
    return b;
}

static UIColor *AACLavender(void) { return [UIColor colorWithRed:0.725 green:0.647 blue:0.969 alpha:1]; }

static UIFont *AACRoundedFont(CGFloat size, UIFontWeight w) {
    UIFont *f = [UIFont systemFontOfSize:size weight:w];
    UIFontDescriptor *d = [f.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return d ? [UIFont fontWithDescriptor:d size:size] : f;
}

static void AACStyleNavBar(UINavigationController *nav) {
    UINavigationBarAppearance *ap = [UINavigationBarAppearance new];
    [ap configureWithOpaqueBackground];
    ap.backgroundColor = AACBgColor();
    ap.shadowColor = UIColor.clearColor;
    ap.titleTextAttributes = @{ NSForegroundColorAttributeName: UIColor.labelColor,
                                NSFontAttributeName: AACRoundedFont(18, UIFontWeightBold) };
    nav.navigationBar.standardAppearance = ap;
    nav.navigationBar.scrollEdgeAppearance = ap;
    nav.navigationBar.compactAppearance = ap;
    nav.navigationBar.prefersLargeTitles = NO;
    nav.view.backgroundColor = AACBgColor();
}

// Nút (i): chạm để xem mô tả (và hình xem trước) trong bong bóng nhỏ. pv: 0 không · 1 màu nhấn · 2 phông chữ · 3 cỡ chữ.
static UIButton *AACInfoButton(NSString *info, NSInteger pv, id target) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular];
    [b setImage:[UIImage systemImageNamed:@"info.circle" withConfiguration:cfg] forState:UIControlStateNormal];
    b.tintColor = UIColor.secondaryLabelColor;
    objc_setAssociatedObject(b, kAACInfoText, info, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(b, kAACInfoPrev, @(pv), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [b addTarget:target action:@selector(aacShowInfo:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

static UILabel *AACMockLabel(NSString *t, UIFont *f, UIColor *c, CGRect fr) {
    UILabel *l = [[UILabel alloc] initWithFrame:fr];
    l.text = t;
    l.font = f;
    l.textColor = c;
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

@interface AACInfoVC : UIViewController
@property (nonatomic, copy) NSString *text;
@property (nonatomic) NSInteger preview;
@property (nonatomic) BOOL aacDark;
@property (nonatomic, weak) UIControl *control;                 // công tắc gắn với tooltip (đồng bộ hai chiều)
@property (nonatomic, copy) NSInteger (^current)(void);         // trạng thái hiện tại khi không có công tắc
@property (nonatomic, copy) void (^onPick)(NSInteger idx);      // chọn khi không có công tắc
@end

// Một ô xem trước 78x78 theo chế độ sáng/tối: st 0 = trước (tắt), 1 = sau (bật).
// kind: 1 màu nhấn · 2 phông · 3 cỡ chữ · 4 chạy nền · 5 thanh trạng thái · 6 thanh Home · 7 dịch · 8 hiển thị chạm · 9 chỉ khi quay.
static UIView *AACThumb(NSInteger kind, NSInteger st, BOOL dark) {
    UIView *t = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 78, 78)];
    t.backgroundColor = dark ? [UIColor colorWithWhite:0.17 alpha:1] : UIColor.whiteColor;
    t.layer.cornerRadius = 14;
    t.layer.borderWidth = dark ? 0 : 0.5;
    t.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.10].CGColor;
    t.clipsToBounds = YES;
    t.userInteractionEnabled = NO;
    UIColor *fg = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1];
    UIColor *dim = dark ? [UIColor colorWithWhite:0.45 alpha:1] : [UIColor colorWithWhite:0.70 alpha:1];
    UIColor *panel = dark ? [UIColor colorWithWhite:0.26 alpha:1] : [UIColor colorWithWhite:0.92 alpha:1];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold];
    UIColor *ac = ColorFromHex(CurHex()) ?: ColorFromHex(kDefaultHex);
    if (kind == 1) {
        UIColor *c = st ? ac : dim;
        UIView *track = [[UIView alloc] initWithFrame:CGRectMake(20, 14, 38, 22)];
        track.backgroundColor = c;
        track.layer.cornerRadius = 11;
        UIView *knob = [[UIView alloc] initWithFrame:CGRectMake(st ? 18 : 2, 2, 18, 18)];
        knob.backgroundColor = UIColor.whiteColor;
        knob.layer.cornerRadius = 9;
        [track addSubview:knob];
        [t addSubview:track];
        [t addSubview:AACMockLabel(@"Aa", AACRoundedFont(26, UIFontWeightBold), c, CGRectMake(0, 40, 78, 32))];
    } else if (kind == 2) {
        UIFont *f = st ? (AACPreviewFont(AACFontSelectedPS(), 34) ?: [UIFont systemFontOfSize:34 weight:UIFontWeightBold]) : [UIFont systemFontOfSize:34 weight:UIFontWeightSemibold];
        [t addSubview:AACMockLabel(@"Aa", f, fg, CGRectMake(0, 16, 78, 46))];
    } else if (kind == 3) {
        [t addSubview:AACMockLabel(@"Aa", AACRoundedFont(st ? 38 : 26, UIFontWeightBold), fg, CGRectMake(0, 14, 78, 50))];
    } else if (kind == 4) {
        UIColor *c = st ? AACLavender() : dim;
        if (st) {
            for (int i = 0; i < 2; i++) {
                UIView *r = [[UIView alloc] initWithFrame:CGRectMake(26, 26, 26, 26)];
                r.layer.cornerRadius = 13;
                r.layer.borderWidth = 1.5;
                r.layer.borderColor = c.CGColor;
                r.alpha = 0.9;
                [t addSubview:r];
                [UIView animateWithDuration:1.4 delay:0.7 * i options:(UIViewAnimationOptionRepeat | UIViewAnimationOptionCurveEaseOut) animations:^{
                    r.transform = CGAffineTransformMakeScale(2.3, 2.3);
                    r.alpha = 0.0;
                } completion:nil];
            }
        }
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(26, 26, 26, 26)];
        dot.backgroundColor = c;
        dot.layer.cornerRadius = 13;
        UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"music.note" withConfiguration:cfg]];
        iv.tintColor = UIColor.whiteColor;
        iv.frame = dot.bounds;
        iv.contentMode = UIViewContentModeCenter;
        [dot addSubview:iv];
        [t addSubview:dot];
    } else if (kind == 5 || kind == 6) {
        UIView *ph = [[UIView alloc] initWithFrame:CGRectMake(14, 8, 50, 74)];
        ph.layer.cornerRadius = 11;
        ph.layer.borderWidth = 2;
        ph.layer.borderColor = dim.CGColor;
        [t addSubview:ph];
        UIView *body = [[UIView alloc] initWithFrame:CGRectMake(5, 18, 40, 32)];
        body.backgroundColor = panel;
        body.layer.cornerRadius = 5;
        [ph addSubview:body];
        if (kind == 5 && !st) {
            [ph addSubview:AACMockLabel(@"9:41", AACRoundedFont(8, UIFontWeightBold), fg, CGRectMake(3, 5, 22, 10))];
            UIView *b = [[UIView alloc] initWithFrame:CGRectMake(30, 7, 14, 6)];
            b.backgroundColor = fg;
            b.layer.cornerRadius = 2;
            [ph addSubview:b];
        }
        if (kind == 6 && !st) {
            UIView *c = [[UIView alloc] initWithFrame:CGRectMake(12, 63, 26, 3)];
            c.backgroundColor = fg;
            c.layer.cornerRadius = 1.5;
            [ph addSubview:c];
        }
    } else if (kind == 8 || kind == 9) {
        UIView *ph = [[UIView alloc] initWithFrame:CGRectMake(14, 8, 50, 74)];
        ph.layer.cornerRadius = 11;
        ph.layer.borderWidth = 2;
        ph.layer.borderColor = dim.CGColor;
        [t addSubview:ph];
        BOOL show = (kind == 8) ? (st != 0) : YES;
        if (show) {
            UIView *c = [[UIView alloc] initWithFrame:CGRectMake(13, 24, 24, 24)];
            c.backgroundColor = [AACLavender() colorWithAlphaComponent:0.55];
            c.layer.cornerRadius = 12;
            c.layer.borderWidth = 1.5;
            c.layer.borderColor = UIColor.whiteColor.CGColor;
            [ph addSubview:c];
        }
        UIImageView *hand = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"hand.point.up.left.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightRegular]]];
        hand.tintColor = fg;
        hand.frame = CGRectMake(20, 34, 26, 26);
        hand.contentMode = UIViewContentModeScaleAspectFit;
        [ph addSubview:hand];
        if (kind == 9 && st) {
            UIView *rec = [[UIView alloc] initWithFrame:CGRectMake(36, 6, 8, 8)];
            rec.backgroundColor = UIColor.systemRedColor;
            rec.layer.cornerRadius = 4;
            [ph addSubview:rec];
        }
    } else {
        [t addSubview:AACMockLabel(st ? @"Cài đặt" : @"Settings", AACRoundedFont(16, UIFontWeightBold), st ? AACLavender() : fg, CGRectMake(0, 20, 78, 22))];
        UIImageView *g = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"globe" withConfiguration:cfg]];
        g.tintColor = dim;
        g.frame = CGRectMake(29, 46, 20, 20);
        g.contentMode = UIViewContentModeScaleAspectFit;
        [t addSubview:g];
    }
    return t;
}

static NSString *AACThumbLabel(NSInteger kind, NSInteger st) {
    switch (kind) {
        case 1: return st ? AACL(@"Màu nhấn") : AACL(@"Mặc định");
        case 2: return st ? AACL(@"Tuỳ chỉnh") : AACL(@"Mặc định");
        case 3: return st ? AACL(@"Lớn") : AACL(@"Mặc định");
        case 4: case 8: return st ? AACL(@"Bật") : AACL(@"Tắt");
        case 7: return st ? AACL(@"Đã dịch") : AACL(@"Gốc");
        case 9: return st ? AACL(@"Khi quay") : AACL(@"Luôn hiện");
        default: return st ? AACL(@"Ẩn") : AACL(@"Hiện");
    }
}

@implementation AACInfoVC {
    UIView *_wrap[2];
    UIView *_ring[2];
    UILabel *_lab[2];
    NSInteger _sel;
}

- (void)aacSelect:(NSInteger)i animated:(BOOL)anim {
    if (i < 0 || i > 1) return;
    _sel = i;
    void (^apply)(void) = ^{
        for (int k = 0; k < 2; k++) {
            BOOL on = (k == i);
            self->_ring[k].alpha = on ? 1 : 0;
            self->_wrap[k].alpha = on ? 1 : 0.5;
            self->_wrap[k].transform = on ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.94, 0.94);
            self->_lab[k].textColor = on ? UIColor.labelColor : UIColor.secondaryLabelColor;
        }
    };
    if (anim) [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0.5 options:UIViewAnimationOptionAllowUserInteraction animations:apply completion:nil];
    else apply();
}

- (NSInteger)aacCurrent {
    if ([self.control isKindOfClass:UISwitch.class]) return ((UISwitch *)self.control).isOn ? 1 : 0;
    return self.current ? self.current() : 0;
}

// Chỉ chuyển khi người dùng chạm: chạm ô nào thì bật/tắt công tắc theo ô đó.
- (void)aacTapItem:(UITapGestureRecognizer *)g {
    NSInteger k = g.view.tag;
    if (k == _sel) return;
    if ([self.control isKindOfClass:UISwitch.class]) {
        UISwitch *sw = (UISwitch *)self.control;
        [sw setOn:(k == 1) animated:YES];
        [sw sendActionsForControlEvents:UIControlEventValueChanged];
    } else if (self.onPick) {
        self.onPick(k);
    }
    [self aacSelect:k animated:YES];
}

// Ngược lại: bật/tắt công tắc ngoài bảng thì tooltip đổi theo.
- (void)aacControlChanged:(UIControl *)c {
    [self aacSelect:[self aacCurrent] animated:YES];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    UIView *content = nil;
    CGSize size;
    if (self.preview >= 1 && self.preview <= 9) {
        UIStackView *row = [UIStackView new];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.spacing = 14;
        row.alignment = UIStackViewAlignmentTop;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        for (int k = 0; k < 2; k++) {
            UIView *item = [UIView new];
            item.tag = k;
            item.translatesAutoresizingMaskIntoConstraints = NO;
            [item.widthAnchor constraintEqualToConstant:78].active = YES;
            [item.heightAnchor constraintEqualToConstant:102].active = YES;
            [item addSubview:AACThumb(self.preview, k, self.aacDark)];
            UIView *ring = [[UIView alloc] initWithFrame:CGRectMake(-3, -3, 84, 84)];
            ring.layer.cornerRadius = 17;
            ring.layer.borderWidth = 2.5;
            ring.layer.borderColor = AACLavender().CGColor;
            ring.userInteractionEnabled = NO;
            [item addSubview:ring];
            UILabel *lb = AACMockLabel(AACThumbLabel(self.preview, k), AACRoundedFont(12.5, UIFontWeightSemibold), UIColor.secondaryLabelColor, CGRectMake(-6, 84, 90, 16));
            [item addSubview:lb];
            [item addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(aacTapItem:)]];
            _wrap[k] = item; _ring[k] = ring; _lab[k] = lb;
            [row addArrangedSubview:item];
        }
        content = row;
        size = CGSizeMake(2 * 78 + 14 + 40, 102 + 36);
        [self aacSelect:[self aacCurrent] animated:NO];
    } else {
        UILabel *lb = [UILabel new];
        lb.text = self.text;
        lb.numberOfLines = 0;
        lb.font = AACRoundedFont(14, UIFontWeightSemibold);
        lb.textColor = UIColor.labelColor;
        lb.translatesAutoresizingMaskIntoConstraints = NO;
        content = lb;
        CGRect r = [self.text boundingRectWithSize:CGSizeMake(220, 1000) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{ NSFontAttributeName: lb.font } context:nil];
        size = CGSizeMake(220 + 36, ceil(r.size.height) + 32);
    }
    [self.view addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [content.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
    ]];
    self.preferredContentSize = size;
    if (self.control) [self.control addTarget:self action:@selector(aacControlChanged:) forControlEvents:UIControlEventValueChanged];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.control removeTarget:self action:@selector(aacControlChanged:) forControlEvents:UIControlEventValueChanged];
}

@end

// ---- Giao diện kiểu Chroma: biểu tượng ô vuông màu, huy hiệu, mũi tên đậm, thẻ xem trước

static UIImage *AACIconSquare(NSString *symbol, UIColor *color) {
    CGSize sz = CGSizeMake(30, 30);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [color setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 30, 30) cornerRadius:8] fill];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
        UIImage *g = [[UIImage systemImageNamed:symbol withConfiguration:cfg] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (g) {
            CGSize gs = g.size;
            [g drawInRect:CGRectMake((30 - gs.width) / 2, (30 - gs.height) / 2, gs.width, gs.height)];
        }
    }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *AACBadgeImage(NSString *text) {
    UIFont *f = AACRoundedFont(12, UIFontWeightBold);
    NSDictionary *at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: UIColor.blackColor };
    CGSize ts = [text sizeWithAttributes:at];
    CGSize sz = CGSizeMake(ceil(ts.width) + 14, 20);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [AACLavender() setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:10] fill];
        [text drawInRect:CGRectMake(7, (sz.height - ts.height) / 2, ts.width + 2, ts.height) withAttributes:at];
    }];
}

static NSAttributedString *AACTitleWithBadge(NSString *title, NSString *badge, UIFont *font) {
    NSMutableAttributedString *m = [[NSMutableAttributedString alloc] initWithString:title attributes:@{ NSFontAttributeName: font }];
    if (badge.length) {
        NSTextAttachment *ta = [NSTextAttachment new];
        UIImage *bi = AACBadgeImage(badge);
        ta.image = bi;
        ta.bounds = CGRectMake(0, -4, bi.size.width, bi.size.height);
        [m appendAttributedString:[[NSAttributedString alloc] initWithString:@"  " attributes:@{ NSFontAttributeName: font }]];
        [m appendAttributedString:[NSAttributedString attributedStringWithAttachment:ta]];
    }
    return m;
}

// Mũi tên đậm ở cuối dòng, có thể kèm giá trị bên trái ("Tiếng Việt >").
static UIView *AACChevronAccessory(NSString *value) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightHeavy];
    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:cfg]];
    iv.tintColor = UIColor.tertiaryLabelColor;
    iv.contentMode = UIViewContentModeCenter;
    CGFloat w = 14;
    UILabel *lb = nil;
    if (value.length) {
        lb = [UILabel new];
        lb.text = value;
        lb.font = AACRoundedFont(15, UIFontWeightSemibold);
        lb.textColor = UIColor.secondaryLabelColor;
        [lb sizeToFit];
        w += lb.bounds.size.width + 8;
    }
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 24)];
    if (lb) { lb.frame = CGRectMake(0, (24 - lb.bounds.size.height) / 2, lb.bounds.size.width, lb.bounds.size.height); [box addSubview:lb]; }
    iv.frame = CGRectMake(w - 14, 0, 14, 24);
    [box addSubview:iv];
    return box;
}

static void AACTintSwitches(UIView *v) {
    if ([v isKindOfClass:UISwitch.class]) { ((UISwitch *)v).onTintColor = AACLavender(); return; }
    for (UIView *s in v.subviews) AACTintSwitches(s);
}

static UIView *AACCardBG(UIColor *c, BOOL top, BOOL bot) {
    UIView *v = [UIView new];
    v.backgroundColor = c;
    CACornerMask m = 0;
    if (top) m |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    if (bot) m |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    v.layer.cornerRadius = m ? 22 : 0;
    v.layer.maskedCorners = m;
    return v;
}

@interface AACBaseTableVC : UITableViewController <UIGestureRecognizerDelegate, UIPopoverPresentationControllerDelegate>
- (UIView *)aacAccessoryInfo:(NSString *)info preview:(NSInteger)pv control:(UIView *)ctl;
- (void)aacShowInfo:(UIButton *)b;
@end

@implementation AACBaseTableVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = AACBgColor();
    self.tableView.backgroundColor = AACBgColor();
    self.tableView.separatorColor = AACSepColor();
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UINavigationController *nav = self.navigationController;
    if (nav && nav.viewControllers.firstObject != self && !self.navigationItem.leftBarButtonItem) {
        self.navigationItem.hidesBackButton = YES;
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:AACCircleButton(@"chevron.left", self, @selector(aacBack))];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.navigationController.interactivePopGestureRecognizer.delegate = self;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    return self.navigationController.viewControllers.count > 1;
}

- (void)aacBack { [self.navigationController popViewControllerAnimated:YES]; }

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    NSInteger n = [self tableView:tv numberOfRowsInSection:ip.section];
    BOOL top = ip.row == 0, bot = ip.row == n - 1;
    cell.backgroundColor = UIColor.clearColor;
    cell.backgroundView = AACCardBG(AACCardColor(), top, bot);
    cell.selectedBackgroundView = AACCardBG(AACChipColor(), top, bot);
    if (cell.tag == 9002) {
        cell.textLabel.font = AACRoundedFont(17, UIFontWeightBold);
        cell.detailTextLabel.font = AACRoundedFont(12.5, UIFontWeightMedium);
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        cell.detailTextLabel.numberOfLines = 0;
    } else if (cell.tag != 9001) {
        cell.textLabel.font = AACRoundedFont(17, UIFontWeightBold);
        cell.detailTextLabel.font = AACRoundedFont(15, UIFontWeightSemibold);
    }
    AACTintSwitches(cell.contentView);
    if (cell.accessoryView) AACTintSwitches(cell.accessoryView);
}

- (void)tableView:(UITableView *)tv willDisplayHeaderView:(UIView *)v forSection:(NSInteger)s {
    if (![v isKindOfClass:UITableViewHeaderFooterView.class]) return;
    UITableViewHeaderFooterView *h = (UITableViewHeaderFooterView *)v;
    h.textLabel.font = AACRoundedFont(13, UIFontWeightBold);
    h.textLabel.textColor = UIColor.secondaryLabelColor;
}

- (void)tableView:(UITableView *)tv willDisplayFooterView:(UIView *)v forSection:(NSInteger)s {
    if (![v isKindOfClass:UITableViewHeaderFooterView.class]) return;
    UITableViewHeaderFooterView *h = (UITableViewHeaderFooterView *)v;
    h.textLabel.font = [UIFont systemFontOfSize:12.5];
    h.textLabel.textColor = UIColor.secondaryLabelColor;
}

// Gắn nút (i) vào bên trái điều khiển (công tắc, mũi tên…) ở cuối dòng.
- (UIView *)aacAccessoryInfo:(NSString *)info preview:(NSInteger)pv control:(UIView *)ctl {
    if (!info.length) return ctl;
    UIButton *b = AACInfoButton(info, pv, self);
    if ([ctl isKindOfClass:UIControl.class]) objc_setAssociatedObject(b, kAACInfoCtl, ctl, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGSize cs = ctl ? ctl.bounds.size : CGSizeZero;
    CGFloat h = MAX(30, cs.height);
    CGFloat w = 30 + (ctl ? 8 + cs.width : 0);
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    b.frame = CGRectMake(0, (h - 30) / 2, 30, 30);
    [box addSubview:b];
    if (ctl) {
        ctl.frame = CGRectMake(38, (h - cs.height) / 2, cs.width, cs.height);
        [box addSubview:ctl];
    }
    return box;
}

- (void)aacShowInfo:(UIButton *)b {
    AACInfoVC *vc = [AACInfoVC new];
    vc.text = objc_getAssociatedObject(b, kAACInfoText);
    vc.preview = [objc_getAssociatedObject(b, kAACInfoPrev) integerValue];
    vc.control = objc_getAssociatedObject(b, kAACInfoCtl);
    vc.aacDark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (vc.preview == 3) {
        __weak AACBaseTableVC *ws = self;
        vc.current = ^NSInteger {
            float v = [NSUserDefaults.standardUserDefaults floatForKey:kFontScaleKey];
            return v > 1.02f ? 1 : 0;
        };
        vc.onPick = ^(NSInteger k) {
            [NSUserDefaults.standardUserDefaults setFloat:(k ? 1.2f : 1.0f) forKey:kFontScaleKey];
            [ws.tableView reloadData];
        };
    }
    vc.modalPresentationStyle = UIModalPresentationPopover;
    UIPopoverPresentationController *pp = vc.popoverPresentationController;
    pp.sourceView = b;
    pp.sourceRect = b.bounds;
    pp.permittedArrowDirections = UIPopoverArrowDirectionAny;
    pp.delegate = self;
    if (vc.control) pp.passthroughViews = @[vc.control];
    vc.overrideUserInterfaceStyle = AACThemeStyle();
    [self presentViewController:vc animated:YES completion:nil];
}

- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)c traitCollection:(UITraitCollection *)tc {
    return UIModalPresentationNone;
}

@end

@interface AACLangPickerVC : AACBaseTableVC
@property (nonatomic, copy) NSArray<NSString *> *codes;
@end

@implementation AACLangPickerVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AACL(@"Thêm bản dịch");
    self.codes = AACLangCodes();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 1 + (NSInteger)self.codes.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (ip.row == 0) {
        c.textLabel.text = AACL(@"Nhập mã ngôn ngữ…");
        c.textLabel.textColor = self.view.tintColor;
        return c;
    }
    NSString *code = self.codes[(NSUInteger)ip.row - 1];
    c.textLabel.text = AACLangNativeName(code);
    c.detailTextLabel.text = code;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 0) { [self askCode]; return; }
    NSString *code = self.codes[(NSUInteger)ip.row - 1];
    [self translateCode:code name:AACLangNativeName(code)];
}

- (void)notice:(NSString *)title message:(NSString *)msg then:(void (^)(void))then {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { if (then) then(); }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)askCode {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Mã ngôn ngữ") message:AACL(@"Ví dụ: ja, de, pt-BR")
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak UIAlertController *wac = ac;
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Dịch") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [ws handleCode:wac.textFields.firstObject.text];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)handleCode:(NSString *)raw {
    NSString *t = [[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
                   stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})?$" options:0 error:nil];
    if (!t.length || [re numberOfMatchesInString:t options:0 range:NSMakeRange(0, t.length)] == 0) {
        [self notice:AACL(@"Mã ngôn ngữ") message:AACL(@"Mã ngôn ngữ không hợp lệ.") then:nil];
        return;
    }
    NSArray<NSString *> *parts = [t componentsSeparatedByString:@"-"];
    NSString *code = parts[0].lowercaseString;
    if (parts.count > 1) {
        NSString *r = parts[1];
        code = [code stringByAppendingFormat:@"-%@", r.length == 2 ? r.uppercaseString : r];
    }
    if ([code isEqualToString:@"vi"] || [code isEqualToString:@"en"]) {
        AACLangSelect(code);
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    [self translateCode:code name:AACLangNativeName(code)];
}

- (void)translateCode:(NSString *)code name:(NSString *)name {
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:AACL(@"Đang dịch…") message:name preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:wait animated:YES completion:nil];
    __weak typeof(self) ws = self;
    AACLangTranslate(code, ^(NSDictionary *table, NSString *err) {
        [wait dismissViewControllerAnimated:YES completion:^{
            AACLangPickerVC *s = ws;
            if (!s) return;
            if (table) {
                AACLangAddCustom(code, name, table);
                AACLangSelect(code);
                [s notice:AACL(@"Đã thêm bản dịch") message:name then:^{ [s.navigationController popViewControllerAnimated:YES]; }];
            } else {
                [s notice:[NSString stringWithFormat:AACL(@"Dịch thất bại: %@"), err ?: @""] message:nil then:nil];
            }
        }];
    });
}

@end

@interface AACLanguageVC : AACBaseTableVC
@property (nonatomic, copy) NSArray<NSDictionary *> *langs;
@end

@implementation AACLanguageVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)reloadLangs {
    NSMutableArray<NSDictionary *> *a = [NSMutableArray arrayWithObjects:@{ @"code": @"vi", @"name": @"Tiếng Việt" },
                                                                           @{ @"code": @"en", @"name": @"English" }, nil];
    for (NSDictionary *e in AACLangCustom()) {
        if ([e[@"code"] isKindOfClass:NSString.class] && [e[@"name"] isKindOfClass:NSString.class]) [a addObject:e];
    }
    self.langs = a;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.title = AACL(@"Ngôn ngữ");
    [self reloadLangs];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? (NSInteger)self.langs.count : 1;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 1 ? AACL(@"Bản dịch được tạo tự động bằng Google Translate và lưu trên thiết bị. Một số mục cần mở lại ứng dụng.") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.section == 1) {
        c.textLabel.text = AACL(@"Thêm bản dịch");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    if ((NSUInteger)ip.row < self.langs.count) {
        NSDictionary *l = self.langs[(NSUInteger)ip.row];
        c.textLabel.text = l[@"name"];
        c.accessoryType = [l[@"code"] isEqual:gLangCode] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) {
        [self.navigationController pushViewController:[AACLangPickerVC new] animated:YES];
        return;
    }
    if ((NSUInteger)ip.row >= self.langs.count) return;
    AACLangSelect(self.langs[(NSUInteger)ip.row][@"code"]);
    self.title = AACL(@"Ngôn ngữ");
    [tv reloadData];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 && ip.row >= 2;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || ip.section != 0 || ip.row < 2 || (NSUInteger)ip.row >= self.langs.count) return;
    AACLangRemove(self.langs[(NSUInteger)ip.row][@"code"]);
    [self reloadLangs];
    self.title = AACL(@"Ngôn ngữ");
    [tv reloadData];
}

@end

@interface AACExtPickVC : AACBaseTableVC
@property (nonatomic, copy) NSArray<NSDictionary *> *imgs;
@end

@implementation AACExtPickVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.title = AACL(@"Dylib cần dịch");
    NSMutableArray<NSDictionary *> *a = [AACExtImages() mutableCopy];
    NSArray<NSString *> *sel = gExtDylibs;
    NSUInteger ins = 0;
    for (NSString *n in sel) {
        BOOL has = NO;
        for (NSDictionary *e in a) {
            if ([e[@"name"] caseInsensitiveCompare:n] == NSOrderedSame) { has = YES; break; }
        }
        if (!has) { [a insertObject:@{ @"name": n, @"path": @"" } atIndex:ins]; ins++; }
    }
    self.imgs = a;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 1 + (NSInteger)self.imgs.count; }

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return AACL(@"Có thể chọn nhiều dylib. Chỉ chữ của dylib đã chọn được dịch; bài viết và tin nhắn giữ nguyên. Không tìm thấy chữ của dylib thì chọn “Tất cả chữ ngoại ngữ”.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.row == 0) {
        c.textLabel.text = AACL(@"Tất cả chữ ngoại ngữ");
        c.detailTextLabel.text = AACL(@"Dịch mọi chữ không phải Latin (Trung, Nhật, Hàn, Nga, Thái…)");
        c.accessoryType = gExtDylibs.count ? UITableViewCellAccessoryNone : UITableViewCellAccessoryCheckmark;
        return c;
    }
    NSUInteger idx = (NSUInteger)(ip.row - 1);
    if (idx < self.imgs.count) {
        NSDictionary *e = self.imgs[idx];
        NSString *path = e[@"path"];
        c.textLabel.text = e[@"name"];
        c.detailTextLabel.text = path.length ? path.stringByDeletingLastPathComponent.lastPathComponent : AACL(@"Chưa được nạp");
        c.accessoryType = AACExtIsSelected(e[@"name"]) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 0) {
        AACExtSetDylibs(nil);
    } else {
        NSUInteger idx = (NSUInteger)(ip.row - 1);
        if (idx >= self.imgs.count) return;
        NSString *name = self.imgs[idx][@"name"];
        NSMutableArray<NSString *> *cur = [NSMutableArray array];
        NSString *hit = nil;
        for (NSString *n in gExtDylibs) {
            [cur addObject:n];
            if ([n caseInsensitiveCompare:name] == NSOrderedSame) hit = n;
        }
        if (hit) [cur removeObject:hit];
        else [cur addObject:name];
        AACExtSetDylibs(cur);
    }
    [tv reloadData];
}

@end

// ======================= Giao diện quản lý phông chữ =======================
@interface AACFontFamilyVC : AACBaseTableVC
@property (nonatomic, strong) AACFontFamily *family;
@end

@implementation AACFontFamilyVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.family.name;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    AACFontRegisterAll();
    // Chạm vào vùng đen (ngoài danh sách kiểu) = đặt lại: bỏ kiểu đang chọn, về phông gốc của Apple.
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(aacTapOutside:)];
    tap.cancelsTouchesInView = NO;
    [self.tableView addGestureRecognizer:tap];
}

- (void)aacTapOutside:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    UITableView *tv = self.tableView;
    CGPoint p = [g locationInView:tv];
    if ([tv indexPathForRowAtPoint:p]) return;
    if (AACFontFamilyActive(self.family.name)) return;
    // Chạm vùng trống = dùng tất cả kiểu của họ này (đậm, nhạt, nghiêng… tự khớp theo chữ gốc).
    AACFontSelectFamily(self.family);
    [tv reloadData];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Đã chọn tất cả kiểu")
        message:AACL(@"Mỗi kiểu chữ sẽ dùng kiểu tương ứng trong họ này. Đóng hẳn và mở lại ứng dụng để áp dụng.") preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đã hiểu") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.family.faces.count; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return AACL(@"Chạm một kiểu để dùng riêng kiểu đó. Chạm vùng trống để dùng tất cả kiểu. Áp dụng sau khi đóng hẳn và mở lại ứng dụng.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.tag = 9001;
    AACFontFace *f = self.family.faces[(NSUInteger)ip.row];
    c.textLabel.text = f.style;
    UIFont *pf = AACPreviewFont(f.ps, 19);
    if (pf) c.textLabel.font = pf;
    c.detailTextLabel.text = f.ps;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    BOOL on = [NSUserDefaults.standardUserDefaults boolForKey:kFontOnKey];
    BOOL all = AACFontFamilyActive(self.family.name);
    BOOL single = on && !AACFontFamilyActive(nil) && [AACFontSelectedPS() isEqualToString:f.ps];
    c.accessoryType = (all || single) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if ((NSUInteger)ip.row >= self.family.faces.count) return;
    AACFontFace *f = self.family.faces[(NSUInteger)ip.row];
    AACFontSelect(f.file, f.ps);
    [tv reloadData];
    AACFontNotice(self);
}

@end

@interface AACFontManagerVC : AACBaseTableVC <UIDocumentPickerDelegate, UIFontPickerViewControllerDelegate>
@property (nonatomic, copy) NSArray<AACFontFamily *> *families;
@property (nonatomic, copy) NSArray<NSNumber *> *kinds; // 0 = đang dùng, 1 = từ tệp, 2 = thêm
@property (nonatomic) NSInteger pickMode;               // 0 = tệp, 1 = thư mục
@end

@implementation AACFontManagerVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AACL(@"Quản lý phông chữ");
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64;
    AACFontRegisterAll();
    [self aacRebuild];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self aacRebuild];
    [self.tableView reloadData];
}

- (void)aacRebuild {
    self.families = AACFontFamilies();
    NSMutableArray<NSNumber *> *k = [NSMutableArray array];
    if (AACFontCurrentTitle().length) [k addObject:@0];
    if (self.families.count) [k addObject:@1];
    [k addObject:@2];
    self.kinds = k;
}

- (NSInteger)aacKind:(NSInteger)section {
    return (section >= 0 && (NSUInteger)section < self.kinds.count) ? self.kinds[(NSUInteger)section].integerValue : -1;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return (NSInteger)self.kinds.count; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    NSInteger k = [self aacKind:s];
    if (k == 1) return (NSInteger)self.families.count;
    if (k == 2) return 3;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    NSInteger k = [self aacKind:s];
    if (k == 0) return AACL(@"Đang dùng").localizedUppercaseString;
    if (k == 1) return AACL(@"Từ tệp").localizedUppercaseString;
    return AACL(@"Thêm").localizedUppercaseString;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if ([self aacKind:s] != 2) return nil;
    return AACL(@"Thư mục: vào thư mục chứa font rồi bấm Mở. Hoặc dùng Thêm từ Tệp… → Chọn → Chọn tất cả → Mở.\nVuốt trái để xoá phông chữ đã thêm. Áp dụng sau khi mở lại ứng dụng.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSInteger k = [self aacKind:ip.section];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (k == 1) c.tag = 9001;
    if (k == 0) {
        c.textLabel.text = AACFontCurrentTitle();
        c.detailTextLabel.text = AACL(@"Chạm để dùng phông mặc định");
        c.accessoryType = UITableViewCellAccessoryCheckmark;
        return c;
    }
    if (k == 1) {
        AACFontFamily *fam = ((NSUInteger)ip.row < self.families.count) ? self.families[(NSUInteger)ip.row] : nil;
        if (!fam) return c;
        c.textLabel.text = fam.name;
        UIFont *pf = AACPreviewFont(AACFamilyRepFace(fam).ps, 20);
        if (pf) c.textLabel.font = pf;
        NSString *cur = [NSUserDefaults.standardUserDefaults boolForKey:kFontOnKey] ? AACFontSelectedPS() : nil;
        BOOL active = NO;
        for (AACFontFace *f in fam.faces) if (cur.length && [f.ps isEqualToString:cur]) { active = YES; break; }
        NSString *fmt = active ? AACL(@"Đang dùng · %lu kiểu") : AACL(@"Đã thêm từ Tệp · %lu kiểu");
        c.detailTextLabel.text = [NSString stringWithFormat:fmt, (unsigned long)fam.faces.count];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    UITableViewCell *a = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSArray *t = @[AACL(@"Chọn từ phông chữ đã cài…"), AACL(@"Thêm từ Tệp…"), AACL(@"Thêm từ Thư mục…")];
    a.textLabel.text = (NSUInteger)ip.row < t.count ? t[(NSUInteger)ip.row] : nil;
    return a;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSInteger k = [self aacKind:ip.section];
    if (k == 0) {
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:kFontOnKey];
        [self aacRebuild];
        [tv reloadData];
        AACFontNotice(self);
    } else if (k == 1) {
        if ((NSUInteger)ip.row >= self.families.count) return;
        AACFontFamilyVC *vc = [AACFontFamilyVC new];
        vc.family = self.families[(NSUInteger)ip.row];
        [self.navigationController pushViewController:vc animated:YES];
    } else if (k == 2) {
        if (ip.row == 0) [self aacPickInstalled];
        else [self aacPickFiles:(ip.row == 2)];
    }
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return [self aacKind:ip.section] == 1; }

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || [self aacKind:ip.section] != 1 || (NSUInteger)ip.row >= self.families.count) return;
    AACFontFamily *fam = self.families[(NSUInteger)ip.row];
    NSString *dir = AACFontsDir();
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *cur = AACFontSelectedPS();
    NSMutableSet<NSString *> *mine = [NSMutableSet set];
    for (AACFontFace *f in fam.faces) [mine addObject:f.file];
    BOOL usedCur = NO;
    for (NSString *file in mine) {
        NSString *path = [dir stringByAppendingPathComponent:file];
        BOOL only = YES; // tệp TTC chứa nhiều họ phông khác thì giữ lại
        for (AACFontFace *f in AACFacesForPath(path)) {
            if (![f.family.lowercaseString isEqualToString:fam.name.lowercaseString]) only = NO;
            if (cur.length && [f.ps isEqualToString:cur]) usedCur = YES;
        }
        if (!only) continue;
        [fm removeItemAtPath:path error:nil];
        AACFacesInvalidate(path);
    }
    if (usedCur) {
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        [ud removeObjectForKey:kFontFileKey];
        [ud removeObjectForKey:kFontPSKey];
        [ud setBool:NO forKey:kFontOnKey];
    }
    [self aacRebuild];
    [tv reloadData];
}

// ---- Chọn từ phông chữ đã cài
- (void)aacPickInstalled {
    UIFontPickerViewControllerConfiguration *cfg = [UIFontPickerViewControllerConfiguration new];
    cfg.includeFaces = YES;
    UIFontPickerViewController *p = [[UIFontPickerViewController alloc] initWithConfiguration:cfg];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)fontPickerViewControllerDidPickFont:(UIFontPickerViewController *)vc {
    UIFontDescriptor *fd = vc.selectedFontDescriptor;
    [vc dismissViewControllerAnimated:YES completion:^{ [self aacApplyInstalled:fd]; }];
}

- (void)fontPickerViewControllerDidCancel:(UIFontPickerViewController *)vc {
    [vc dismissViewControllerAnimated:YES completion:nil];
}

- (void)aacApplyInstalled:(UIFontDescriptor *)fd {
    NSString *ps = fd.postscriptName;
    if (!ps.length) {
        id v = [fd objectForKey:UIFontDescriptorNameAttribute];
        if ([v isKindOfClass:NSString.class]) ps = v;
    }
    BOOL ok = ps.length && AACPreviewFont(ps, 12) != nil;
    if (!ok) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Không dùng được phông này")
            message:AACL(@"Phông chữ này chưa sẵn sàng trên thiết bị.") preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    AACFontSelect(nil, ps);
    [self aacRebuild];
    [self.tableView reloadData];
    AACFontNotice(self);
}

// ---- Thêm từ Tệp / Thư mục
- (void)aacPickFiles:(BOOL)folder {
    // App ký lại khác bundle ID: bộ chọn thư mục "mở tại chỗ" không bao giờ trả kết quả (nút Mở không phản hồi).
    // Khi đó chọn tất cả tệp trong thư mục — kết quả giống hệt chọn nguyên thư mục.
    if (folder && AACSignedIDMismatch()) {
        if ([NSUserDefaults.standardUserDefaults boolForKey:kFontFolderTipKey]) { [self aacPickAllInFolder]; return; }
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Chọn cả thư mục")
            message:AACL(@"Ứng dụng này được ký lại với mã khác nên iOS không trả về thư mục đã chọn. Cách thêm cả thư mục: mở thư mục font → bấm Chọn → Chọn tất cả → Mở. Mọi kiểu trong thư mục được gộp thành một họ.")
            preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) ws = self;
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Tiếp tục") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws aacPickAllInFolder]; }]];
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Không nhắc lại") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:kFontFolderTipKey];
            [ws aacPickAllInFolder];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    self.pickMode = folder ? 1 : 0;
    UIDocumentPickerViewController *p = nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        if (folder) {
            // Thư mục phải dùng chế độ MỞ TẠI CHỖ: iOS không cho sao chép (nhập) cả thư mục — chế độ Nhập với public.folder làm ứng dụng crash.
            // Chọn đơn: đi vào thư mục chứa font rồi bấm "Mở" (tệp bên trong hiện mờ là đúng).
            p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.folder"] inMode:UIDocumentPickerModeOpen];
            p.allowsMultipleSelection = NO;
        } else {
            // Tệp lẻ: nhập nhiều tệp một lần (mọi định dạng phông chữ và ZIP).
            p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.font", @"public.data"] inMode:UIDocumentPickerModeImport];
            p.allowsMultipleSelection = YES;
        }
#pragma clang diagnostic pop
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    } @catch (NSException *e) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Không mở được bộ chọn")
            message:e.reason ?: @"" preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    }
}

- (void)aacPickAllInFolder {
    self.pickMode = 2;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.font", @"public.data"] inMode:UIDocumentPickerModeImport];
#pragma clang diagnostic pop
    p.delegate = self;
    p.allowsMultipleSelection = YES;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)aacBusy:(BOOL)on {
    UIView *host = self.navigationController.view ?: self.view;
    [[host viewWithTag:7390] removeFromSuperview];
    if (!on) return;
    UIView *ov = [[UIView alloc] initWithFrame:host.bounds];
    ov.tag = 7390;
    ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    ov.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    sp.translatesAutoresizingMaskIntoConstraints = NO;
    [sp startAnimating];
    UILabel *lb = [UILabel new];
    lb.translatesAutoresizingMaskIntoConstraints = NO;
    lb.text = AACL(@"Đang nhập phông chữ…");
    lb.textColor = UIColor.labelColor;
    lb.font = [UIFont systemFontOfSize:15];
    UIView *box = [UIView new];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    box.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    box.layer.cornerRadius = 14;
    [box addSubview:sp];
    [box addSubview:lb];
    [ov addSubview:box];
    [NSLayoutConstraint activateConstraints:@[
        [box.centerXAnchor constraintEqualToAnchor:ov.centerXAnchor],
        [box.centerYAnchor constraintEqualToAnchor:ov.centerYAnchor],
        [sp.topAnchor constraintEqualToAnchor:box.topAnchor constant:20],
        [sp.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
        [lb.topAnchor constraintEqualToAnchor:sp.bottomAnchor constant:12],
        [lb.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:24],
        [lb.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-24],
        [lb.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-18],
    ]];
    [host addSubview:ov];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    // Mở quyền truy cập ngay trong lúc bộ chọn trả kết quả (trên luồng chính), giữ đến khi nhập xong.
    NSMutableArray<NSURL *> *scoped = [NSMutableArray array];
    for (NSURL *u in urls) if ([u startAccessingSecurityScopedResource]) [scoped addObject:u];
    NSString *folderName = urls.firstObject.lastPathComponent ?: @"";
    [self aacBusy:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __block AACImpStat st = {0, 0, 0, 0};
        NSMutableSet *used = [NSMutableSet set];
        for (NSURL *u in urls) {
            @autoreleasepool {
                @try {
                    NSNumber *isDir = nil;
                    [u getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
                    if (isDir.boolValue) {
                        AACImportFolder(u, used, &st, YES);
                        if (!st.seen) {
                            // Không liệt kê được: thử lại trong một lần điều phối đọc cả thư mục (không điều phối lồng bên trong).
                            NSFileCoordinator *co = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                            [co coordinateReadingItemAtURL:u options:NSFileCoordinatorReadingWithoutChanges error:nil byAccessor:^(NSURL *nu) {
                                AACImportFolder(nu, used, &st, NO);
                            }];
                        }
                    } else {
                        st.seen++;
                        __block NSData *d = [NSData dataWithContentsOfURL:u options:0 error:nil];
                        if (!d) {
                            NSFileCoordinator *co = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                            [co coordinateReadingItemAtURL:u options:0 error:nil byAccessor:^(NSURL *nu) {
                                d = [NSData dataWithContentsOfURL:nu options:0 error:nil];
                            }];
                        }
                        if (d) AACImportBytes(d, u.lastPathComponent, used, &st, 0); else st.bad++;
                        // Bản sao nhập vào thư mục tạm: xoá sau khi đã chép vào kho phông chữ.
                        if ([u.path hasPrefix:NSTemporaryDirectory()] || [u.path containsString:@"-Inbox"]) [NSFileManager.defaultManager removeItemAtURL:u error:nil];
                    }
                } @catch (__unused NSException *e) {
                    st.bad++;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSURL *u in scoped) [u stopAccessingSecurityScopedResource];
            [self aacBusy:NO];
            [self aacRebuild];
            [self.tableView reloadData];
            if (self.pickMode == 1 && !st.saved) {
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Không nhập được")
                    message:[NSString stringWithFormat:AACL(@"Thư mục “%@”: tìm thấy %lu tệp phông chữ, đọc được 0. Hãy dùng Thêm từ Tệp… → Chọn → Chọn tất cả → Mở."), folderName, (unsigned long)st.seen]
                    preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
                return;
            }
            [self aacShowResult:st];
        });
    });
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    if (url) [self documentPicker:controller didPickDocumentsAtURLs:@[url]];
}
#pragma clang diagnostic pop

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {}

- (void)aacShowResult:(AACImpStat)st {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (st.saved) [lines addObject:[NSString stringWithFormat:AACL(@"Đã thêm %lu tệp phông chữ."), (unsigned long)st.saved]];
    else [lines addObject:AACL(@"Không tìm thấy phông chữ hợp lệ (TTF, OTF, TTC, OTC, WOFF, DFONT hoặc ZIP).")];
    if (!st.saved && self.pickMode == 1) [lines addObject:AACL(@"Không đọc được thư mục? Hãy dùng Thêm từ Tệp… để chọn nhiều tệp hoặc nén thành ZIP.")];
    if (st.bad) [lines addObject:[NSString stringWithFormat:AACL(@"%lu tệp không hợp lệ hoặc bị lỗi."), (unsigned long)st.bad]];
    if (st.woff2) [lines addObject:[NSString stringWithFormat:AACL(@"%lu tệp WOFF2 chưa được hỗ trợ — hãy đổi sang TTF, OTF hoặc WOFF."), (unsigned long)st.woff2]];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:st.saved ? AACL(@"Đã nhập") : AACL(@"Không nhập được")
        message:[lines componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

// ==== Hiển thị chạm (viết lại theo ý tưởng ShowMyTouches): vẽ điểm chạm lên cửa sổ, hiệu ứng Sao chổi / Co giãn, ảnh tuỳ chọn.
static BOOL gTouchOn, gTouchRec;
static CGFloat gTouchSize = 40, gTouchBorderW = 3, gTouchCorner = 20, gTouchDur = 0.30;
static BOOL gTouchMorph, gTouchComet;
static UIColor *gTouchFill, *gTouchBorder;
static UIImage *gTouchImage;
static NSMapTable *gTouchViews;
static NSUInteger gTouchTrail;

static NSString *AACTouchImagePath(void) {
    return [[AACFontsDir() stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"TouchImage.png"];
}

static UIColor *AACTouchColorGet(NSString *key, UIColor *def) {
    NSArray *a = [NSUserDefaults.standardUserDefaults arrayForKey:key];
    if (![a isKindOfClass:NSArray.class] || a.count != 4) return def;
    return [UIColor colorWithRed:[a[0] doubleValue] green:[a[1] doubleValue] blue:[a[2] doubleValue] alpha:[a[3] doubleValue]];
}

static void AACTouchColorSet(NSString *key, UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if ([c getWhite:&w alpha:&a]) { r = g = b = w; }
    }
    [NSUserDefaults.standardUserDefaults setObject:@[@(r), @(g), @(b), @(a)] forKey:key];
}

static UIColor *AACTouchDefFill(void)   { return [UIColor colorWithRed:0.44 green:0.44 blue:0.46 alpha:0.9]; }
static UIColor *AACTouchDefBorder(void) { return [UIColor colorWithRed:0.38 green:0.38 blue:0.40 alpha:1]; }

static void AACTouchReload(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    gTouchOn = [d boolForKey:kTouchOnKey];
    gTouchRec = [d boolForKey:kTouchRecKey];
    CGFloat v = [d objectForKey:kTouchSizeKey] ? [d floatForKey:kTouchSizeKey] : 40;      gTouchSize = (v >= 20 && v <= 100) ? v : 40;
    v = [d objectForKey:kTouchBorderWKey] ? [d floatForKey:kTouchBorderWKey] : 3;           gTouchBorderW = (v >= 0 && v <= 10) ? v : 3;
    v = [d objectForKey:kTouchCornerKey] ? [d floatForKey:kTouchCornerKey] : 20;            gTouchCorner = (v >= 0 && v <= 50) ? v : 20;
    v = [d objectForKey:kTouchDurKey] ? [d floatForKey:kTouchDurKey] : 0.30;                gTouchDur = (v >= 0.1 && v <= 1.0) ? v : 0.30;
    gTouchMorph = [d boolForKey:kTouchMorphKey];
    gTouchComet = [d boolForKey:kTouchCometKey];
    gTouchFill = AACTouchColorGet(kTouchFillKey, AACTouchDefFill());
    gTouchBorder = AACTouchColorGet(kTouchBorderKey, AACTouchDefBorder());
    gTouchImage = [d boolForKey:kTouchUseImgKey] ? [UIImage imageWithContentsOfFile:AACTouchImagePath()] : nil;
}

@interface AACTouchDot : UIView
@property (nonatomic) CGPoint lastPt;
@property (nonatomic) CGPoint lastTrailPt;
@property (nonatomic) CFTimeInterval lastTime;
@end
@implementation AACTouchDot
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }
@end

static AACTouchDot *AACTouchMakeDot(void) {
    CGFloat s = gTouchSize;
    AACTouchDot *v = [[AACTouchDot alloc] initWithFrame:CGRectMake(0, 0, s, s)];
    v.userInteractionEnabled = NO;
    v.layer.zPosition = 100000;
    if (gTouchImage) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:v.bounds];
        iv.image = gTouchImage;
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [v addSubview:iv];
    } else {
        v.backgroundColor = gTouchFill;
        v.layer.cornerRadius = MIN(gTouchCorner, s / 2);
        v.layer.borderWidth = gTouchBorderW;
        v.layer.borderColor = gTouchBorder.CGColor;
    }
    return v;
}

static void AACTouchFadeOut(UIView *v) {
    [UIView animateWithDuration:gTouchDur delay:0 options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState) animations:^{
        v.alpha = 0;
        v.transform = CGAffineTransformMakeScale(1.5, 1.5);
    } completion:^(BOOL f) { [v removeFromSuperview]; }];
}

static void AACTouchClearAll(void) {
    if (!gTouchViews.count) return;
    for (UIView *v in gTouchViews.objectEnumerator.allObjects) AACTouchFadeOut(v);
    [gTouchViews removeAllObjects];
}

// Vệt sao chổi: các chấm nhỏ dần và mờ dần phía sau ngón tay.
static void AACTouchTrail(AACTouchDot *v, CGPoint p) {
    CGFloat s = gTouchSize;
    if (hypot(p.x - v.lastTrailPt.x, p.y - v.lastTrailPt.y) < MAX(4, s * 0.16) || gTouchTrail > 90) return;
    v.lastTrailPt = p;
    UIView *sup = v.superview;
    if (!sup) return;
    CGFloat ts = s * 0.62;
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, ts, ts)];
    dot.userInteractionEnabled = NO;
    dot.center = p;
    dot.layer.zPosition = 99999;
    dot.layer.cornerRadius = MIN(gTouchCorner * 0.62, ts / 2);
    dot.backgroundColor = gTouchImage ? [UIColor colorWithWhite:1 alpha:0.5] : gTouchFill;
    [sup insertSubview:dot belowSubview:v];
    gTouchTrail++;
    [UIView animateWithDuration:0.42 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        dot.alpha = 0;
        dot.transform = CGAffineTransformMakeScale(0.15, 0.15);
    } completion:^(BOOL f) { [dot removeFromSuperview]; if (gTouchTrail) gTouchTrail--; }];
}

// Co giãn: kéo dài theo hướng vuốt rồi bật lại.
static void AACTouchMorph(AACTouchDot *v, CGPoint p, CFTimeInterval now) {
    CGFloat dx = p.x - v.lastPt.x, dy = p.y - v.lastPt.y;
    CFTimeInterval dt = MAX(now - v.lastTime, 1.0 / 240.0);
    CGFloat speed = hypot(dx, dy) / dt;
    CGFloat st = MIN(speed / 1800.0, 0.9);
    if (st < 0.02) return;
    CGAffineTransform t = CGAffineTransformMakeRotation(atan2(dy, dx));
    t = CGAffineTransformScale(t, 1 + st, 1 / (1 + st * 0.6));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    v.transform = t;
    [CATransaction commit];
    [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.5 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        v.transform = CGAffineTransformIdentity;
    } completion:nil];
}

static void AACTouchHandle(UIWindow *win, UIEvent *ev) {
    if (!gTouchOn || ev.type != UIEventTypeTouches) return;
    BOOL captured = NO;
    if (gTouchRec) {
        @try { captured = [[win.screen valueForKey:@"captured"] boolValue]; } @catch (__unused id x) {}
        if (!captured) { AACTouchClearAll(); return; }
    }
    if (!gTouchViews) gTouchViews = [NSMapTable strongToStrongObjectsMapTable];
    CFTimeInterval now = CACurrentMediaTime();
    for (UITouch *t in ev.allTouches) {
        if (t.window != win) continue;
        NSValue *k = [NSValue valueWithNonretainedObject:t];
        AACTouchDot *v = [gTouchViews objectForKey:k];
        CGPoint p = [t locationInView:win];
        switch (t.phase) {
            case UITouchPhaseBegan: {
                if (v) { AACTouchFadeOut(v); [gTouchViews removeObjectForKey:k]; }
                if (gTouchViews.count > 12) AACTouchClearAll();
                v = AACTouchMakeDot();
                v.center = p;
                v.lastPt = p; v.lastTrailPt = p; v.lastTime = now;
                [win addSubview:v];
                [gTouchViews setObject:v forKey:k];
                v.alpha = 0;
                v.transform = CGAffineTransformMakeScale(0.6, 0.6);
                [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.6 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{
                    v.alpha = 1;
                    v.transform = CGAffineTransformIdentity;
                } completion:nil];
                break;
            }
            case UITouchPhaseMoved: {
                if (!v) break;
                if (v.superview != win) [win addSubview:v];
                else [win bringSubviewToFront:v];
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                v.center = p;
                [CATransaction commit];
                if (gTouchComet) AACTouchTrail(v, p);
                if (gTouchMorph && !gTouchImage) AACTouchMorph(v, p, now);
                v.lastPt = p; v.lastTime = now;
                break;
            }
            case UITouchPhaseEnded:
            case UITouchPhaseCancelled: {
                if (!v) break;
                AACTouchFadeOut(v);
                [gTouchViews removeObjectForKey:k];
                break;
            }
            default: break;
        }
    }
}

// ==== Trang "Hiển thị chạm" — bố cục theo ShowMyTouches (không có phần "Mở cài đặt": Accent đã có cách mở riêng).
// Vòng màu cầu vồng có chấm màu hiện tại ở giữa (giống ô chọn màu của hệ thống).
static UIView *AACColorWell(UIColor *c) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
    v.userInteractionEnabled = NO;
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = v.bounds;
    g.type = kCAGradientLayerConic;
    g.startPoint = CGPointMake(0.5, 0.5);
    g.endPoint = CGPointMake(0.5, 0);
    g.colors = @[(id)UIColor.systemRedColor.CGColor, (id)UIColor.systemOrangeColor.CGColor, (id)UIColor.systemYellowColor.CGColor,
                 (id)UIColor.systemGreenColor.CGColor, (id)UIColor.systemTealColor.CGColor, (id)UIColor.systemBlueColor.CGColor,
                 (id)UIColor.systemPurpleColor.CGColor, (id)UIColor.systemPinkColor.CGColor, (id)UIColor.systemRedColor.CGColor];
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(v.bounds, 1.5, 1.5)].CGPath;
    ring.fillColor = UIColor.clearColor.CGColor;
    ring.strokeColor = UIColor.blackColor.CGColor;
    ring.lineWidth = 3;
    g.mask = ring;
    [v.layer addSublayer:g];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectInset(v.bounds, 5, 5)];
    dot.backgroundColor = c;
    dot.layer.cornerRadius = 10;
    dot.userInteractionEnabled = NO;
    [v addSubview:dot];
    return v;
}

static UIImage *AACRowIcon(NSString *sym, UIColor *tint) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
    UIImage *img = [UIImage systemImageNamed:sym withConfiguration:cfg] ?: [UIImage systemImageNamed:@"circle" withConfiguration:cfg];
    img = [img imageWithTintColor:tint renderingMode:UIImageRenderingModeAlwaysOriginal];
    // Khung cố định 26pt để chữ các dòng thẳng hàng.
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(26, 26)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGSize s = img.size;
        [img drawInRect:CGRectMake((26 - s.width) / 2, (26 - s.height) / 2, s.width, s.height)];
    }];
}

@interface AACTouchVC : AACBaseTableVC <UIColorPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic) NSInteger aacColorTarget;   // 1 màu cảm ứng · 2 màu viền
@end

@implementation AACTouchVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AACL(@"Hiển thị chạm");
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
}

// 0 bật/ghi màn hình · 1 hiệu ứng · 2 màu · 3 hình ảnh · 4–7 thanh trượt · 8 khôi phục
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 9; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (s <= 3) ? 2 : 1; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    switch (s) {
        case 1: return AACL(@"Hiệu ứng");
        case 3: return AACL(@"Hình ảnh");
        case 4: return AACL(@"Thời gian hoạt ảnh");
        case 5: return AACL(@"Kích thước cảm ứng");
        case 6: return AACL(@"Bán kính góc");
        case 7: return AACL(@"Độ rộng viền");
        default: return nil;
    }
}

- (UITableViewCell *)aacSwitchCell:(NSString *)title sub:(NSString *)sub icon:(NSString *)icon key:(NSString *)key {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:(sub ? UITableViewCellStyleSubtitle : UITableViewCellStyleDefault) reuseIdentifier:nil];
    c.tag = sub ? 9002 : 0;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    c.imageView.image = AACRowIcon(icon, AACLavender());
    c.textLabel.text = title;
    c.detailTextLabel.text = sub;
    UISwitch *sw = [UISwitch new];
    sw.on = [NSUserDefaults.standardUserDefaults boolForKey:key];
    objc_setAssociatedObject(sw, kAACSlKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [sw addTarget:self action:@selector(aacSwitched:) forControlEvents:UIControlEventValueChanged];
    c.accessoryView = sw;
    return c;
}

- (UITableViewCell *)aacSliderCell:(NSString *)key min:(float)mn max:(float)mx def:(float)def fmt:(NSString *)fmt {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.tag = 9001;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    float cur = [d objectForKey:key] ? [d floatForKey:key] : def;
    if (cur < mn || cur > mx) cur = def;
    UISlider *sl = [UISlider new];
    sl.translatesAutoresizingMaskIntoConstraints = NO;
    sl.minimumValue = mn;
    sl.maximumValue = mx;
    sl.value = cur;
    sl.minimumTrackTintColor = AACLavender();
    UILabel *val = [UILabel new];
    val.translatesAutoresizingMaskIntoConstraints = NO;
    val.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
    val.textColor = UIColor.secondaryLabelColor;
    val.textAlignment = NSTextAlignmentRight;
    val.text = [NSString stringWithFormat:fmt, cur];
    objc_setAssociatedObject(sl, kAACSlKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(sl, kAACSlFmt, fmt, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(sl, kAACSlLabel, val, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [sl addTarget:self action:@selector(aacSlid:) forControlEvents:UIControlEventValueChanged];
    UIView *cv = c.contentView;
    [cv addSubview:sl];
    [cv addSubview:val];
    UILayoutGuide *g = cv.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sl.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sl.topAnchor constraintEqualToAnchor:cv.topAnchor constant:8],
        [sl.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-8],
        [sl.heightAnchor constraintEqualToConstant:36],
        [val.leadingAnchor constraintEqualToAnchor:sl.trailingAnchor constant:12],
        [val.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [val.centerYAnchor constraintEqualToAnchor:sl.centerYAnchor],
        [val.widthAnchor constraintEqualToConstant:44],
    ]];
    return c;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSInteger s = ip.section, r = ip.row;
    if (s == 0) {
        return r == 0 ? [self aacSwitchCell:AACL(@"Bật") sub:nil icon:@"power" key:kTouchOnKey]
                      : [self aacSwitchCell:AACL(@"Hiển thị chế độ ghi màn hình") sub:AACL(@"Hiển thị báo cảm ứng trong quá trình ghi màn hình") icon:@"record.circle" key:kTouchRecKey];
    }
    if (s == 1) {
        return r == 0 ? [self aacSwitchCell:AACL(@"Biến hình") sub:AACL(@"Điểm chạm co giãn theo ngón tay và nảy trở lại") icon:@"drop" key:kTouchMorphKey]
                      : [self aacSwitchCell:AACL(@"Sao chổi") sub:AACL(@"Để lại vệt mờ dần sau ngón tay như sao băng") icon:@"sparkles" key:kTouchCometKey];
    }
    if (s == 3 && r == 0) {
        return [self aacSwitchCell:AACL(@"Dùng hình ảnh") sub:AACL(@"Hiển thị hình ảnh của bạn thay cho điểm chạm. Biến hình không áp dụng cho hình ảnh") icon:@"photo" key:kTouchUseImgKey];
    }
    if (s == 4) return [self aacSliderCell:kTouchDurKey min:0.1 max:1.0 def:0.30 fmt:@"%.2f"];
    if (s == 5) return [self aacSliderCell:kTouchSizeKey min:20 max:100 def:40 fmt:@"%.0f"];
    if (s == 6) return [self aacSliderCell:kTouchCornerKey min:0 max:50 def:20 fmt:@"%.0f"];
    if (s == 7) return [self aacSliderCell:kTouchBorderWKey min:0 max:10 def:3 fmt:@"%.0f"];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (s == 2) {
        c.imageView.image = AACRowIcon(r == 0 ? @"hand.point.up.left" : @"circle", AACLavender());
        c.textLabel.text = r == 0 ? AACL(@"Màu cảm ứng") : AACL(@"Màu viền");
        c.accessoryView = AACColorWell(r == 0 ? AACTouchColorGet(kTouchFillKey, AACTouchDefFill()) : AACTouchColorGet(kTouchBorderKey, AACTouchDefBorder()));
    } else if (s == 3) {
        c.imageView.image = AACRowIcon(@"photo.on.rectangle", AACLavender());
        c.textLabel.text = AACL(@"Chọn hình ảnh");
        UIImage *cur = [NSFileManager.defaultManager fileExistsAtPath:AACTouchImagePath()] ? [UIImage imageWithContentsOfFile:AACTouchImagePath()] : nil;
        if (cur) {
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
            iv.image = cur;
            iv.contentMode = UIViewContentModeScaleAspectFit;
            c.accessoryView = iv;
        } else {
            UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"plus.circle"]];
            iv.tintColor = UIColor.tertiaryLabelColor;
            c.accessoryView = iv;
        }
    } else {
        c.imageView.image = AACRowIcon(@"trash", UIColor.systemRedColor);
        c.textLabel.text = AACL(@"Khôi phục cài đặt về mặc định");
        c.textLabel.textColor = UIColor.systemRedColor;
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSInteger s = ip.section, r = ip.row;
    if (s == 2) {
        self.aacColorTarget = r == 0 ? 1 : 2;
        UIColorPickerViewController *p = [UIColorPickerViewController new];
        p.delegate = self;
        p.supportsAlpha = YES;
        p.selectedColor = r == 0 ? AACTouchColorGet(kTouchFillKey, AACTouchDefFill()) : AACTouchColorGet(kTouchBorderKey, AACTouchDefBorder());
        [self presentViewController:p animated:YES completion:nil];
    } else if (s == 3 && r == 1) {
        if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
        UIImagePickerController *p = [UIImagePickerController new];
        p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    } else if (s == 8) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Khôi phục cài đặt về mặc định") message:nil preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) ws = self;
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Khôi phục") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
            for (NSString *k in @[kTouchRecKey, kTouchMorphKey, kTouchCometKey, kTouchUseImgKey, kTouchDurKey, kTouchSizeKey,
                                  kTouchCornerKey, kTouchBorderWKey, kTouchFillKey, kTouchBorderKey]) [d removeObjectForKey:k];
            [NSFileManager.defaultManager removeItemAtPath:AACTouchImagePath() error:nil];
            AACTouchReload();
            [ws.tableView reloadData];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }
}

- (void)aacSwitched:(UISwitch *)sw {
    NSString *key = objc_getAssociatedObject(sw, kAACSlKey);
    if (!key.length) return;
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:key];
    AACTouchReload();
    if ([key isEqualToString:kTouchOnKey] && !sw.isOn) AACTouchClearAll();
    // "Dùng hình ảnh" khi chưa có ảnh: mở thư viện ảnh luôn.
    if ([key isEqualToString:kTouchUseImgKey] && sw.isOn && ![NSFileManager.defaultManager fileExistsAtPath:AACTouchImagePath()]) {
        [self tableView:self.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:3]];
    }
}

- (void)aacSlid:(UISlider *)sl {
    NSString *key = objc_getAssociatedObject(sl, kAACSlKey);
    NSString *fmt = objc_getAssociatedObject(sl, kAACSlFmt);
    UILabel *val = objc_getAssociatedObject(sl, kAACSlLabel);
    if (!key.length) return;
    float v = sl.value;
    if (![key isEqualToString:kTouchDurKey]) v = roundf(v);
    else v = roundf(v * 100) / 100;
    [NSUserDefaults.standardUserDefaults setFloat:v forKey:key];
    val.text = [NSString stringWithFormat:fmt, v];
    AACTouchReload();
}

- (void)aacSaveColor:(UIColor *)c {
    if (!c || !self.aacColorTarget) return;
    AACTouchColorSet(self.aacColorTarget == 1 ? kTouchFillKey : kTouchBorderKey, c);
    AACTouchReload();
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc { [self aacSaveColor:vc.selectedColor]; }
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc { [self aacSaveColor:vc.selectedColor]; }

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *img = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    if (img) {
        CGFloat sc = MIN(1, 240 / MAX(img.size.width, img.size.height));
        CGSize sz = CGSizeMake(MAX(1, round(img.size.width * sc)), MAX(1, round(img.size.height * sc)));
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
        UIImage *small = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
        NSData *png = UIImagePNGRepresentation(small);
        if (png && [png writeToFile:AACTouchImagePath() atomically:YES]) {
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:kTouchUseImgKey];
            AACTouchReload();
        }
    }
    [picker dismissViewControllerAnimated:YES completion:nil];
    [self.tableView reloadData];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
    [self.tableView reloadData];
}

@end

@interface AACSettingsVC : AACBaseTableVC <UIColorPickerViewControllerDelegate, UIDocumentPickerDelegate>
@property (nonatomic) BOOL aacPickDict;
@property (nonatomic) NSInteger aacPage;   // 0 = danh sách mục · k>0 = trang của nhóm (k-1)
@end

@implementation AACSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (NSString *)aacPageTitle {
    switch (self.aacPage - 1) {
        case 0: return AACL(@"Màu nhấn");
        case 1: return AACL(@"Bàn phím");
        case 2: return AACL(@"Hành vi");
        case 3: return AACL(@"Phông chữ");
        case 5: return AACL(@"Dịch dylib ngoài");
        default: return @"Accent";
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    Crumb("settingsVC:viewDidLoad");
    self.title = [self aacPageTitle];
    [self aacRefreshNavItems];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
    if (self.aacPage == 0) [self buildAuthorFooter];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self aacRefreshNavItems];
    [self.tableView reloadData];
}

// Trang chính: trái = chế độ tối, phải = xong. Trang con: trái = quay lại.
- (void)aacRefreshNavItems {
    if (self.aacPage > 0) {
        self.navigationItem.hidesBackButton = YES;
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:AACCircleButton(@"chevron.left", self, @selector(aacBack))];
        self.navigationItem.rightBarButtonItem = nil;
        return;
    }
    BOOL dark = (self.navigationController ? self.navigationController.traitCollection : self.traitCollection).userInterfaceStyle == UIUserInterfaceStyleDark;
    UIButton *t = AACCircleButton(dark ? @"sun.max.fill" : @"moon.fill", self, @selector(aacToggleTheme));
    t.accessibilityLabel = AACL(@"Chế độ tối");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:t];
    UIButton *x = AACCircleButton(@"checkmark", self, @selector(close));
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:x];
}

- (void)aacToggleTheme {
    UINavigationController *nav = self.navigationController;
    BOOL dark = nav.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    [NSUserDefaults.standardUserDefaults setInteger:(dark ? 1 : 2) forKey:kThemeKey];
    nav.overrideUserInterfaceStyle = AACThemeStyle();
    dispatch_async(dispatch_get_main_queue(), ^{
        [self aacRefreshNavItems];
        [self.tableView reloadData];
    });
}

- (void)buildAuthorFooter {
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 64)];
    UILabel *a = [UILabel new];
    a.text = @"Created by ";
    a.font = [UIFont systemFontOfSize:13];
    a.textColor = UIColor.secondaryLabelColor;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:@"Tran Binh" forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [b addTarget:self action:@selector(openAuthor) forControlEvents:UIControlEventTouchUpInside];
    UILabel *c = [UILabel new];
    c.text = @" \u2661";
    c.font = [UIFont systemFontOfSize:13];
    c.textColor = UIColor.secondaryLabelColor;
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[a, b, c]];
    st.axis = UILayoutConstraintAxisHorizontal;
    st.alignment = UIStackViewAlignmentCenter;
    st.spacing = 0;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [st.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
        [st.centerYAnchor constraintEqualToAnchor:box.centerYAnchor]
    ]];
    self.tableView.tableFooterView = box;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *f = self.tableView.tableFooterView;
    CGFloat w = self.tableView.bounds.size.width;
    if (f && w > 0 && fabs(f.frame.size.width - w) > 0.5) {
        f.frame = CGRectMake(0, 0, w, 64);
        self.tableView.tableFooterView = f;
    }
}

- (void)openAuthor {
    NSURL *u = [NSURL URLWithString:@"https://www.facebook.com/profile.php?id=100091902503211"];
    if (u) [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:^{ ClosePanelWindow(); }]; }

// Trang chính: 2 nhóm (danh sách mục, ngôn ngữ) ứng với 6 và 7. Trang con: 1 nhóm duy nhất (k-1).
- (NSInteger)aacRealSec:(NSInteger)s { return self.aacPage == 0 ? 6 + s : self.aacPage - 1; }
static const NSInteger kAACHomeSecs[6] = {0, 1, 2, 3, 8, 5};

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return self.aacPage == 0 ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)sec {
    NSInteger s = [self aacRealSec:sec];
    if (s == 6) return 6;
    if (s == 7) return 1;
    if (s == 5) return 7;
    if (s == 1) return 7;
    if (s == 2) return 3;
    if (s == 4) return 1;
    if (s == 3) return 3;
    return PeekCrash().length ? 3 : 2;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)sec {
    NSInteger s = [self aacRealSec:sec];
    if (s == 5) return AACL(@"Tự dịch sang tiếng Việt (Google/Yandex/Bing). Chữ Latin chỉ dịch khi chọn dylib. Không dịch chữ dạng ảnh, SwiftUI/Metal. Tắt cần mở lại ứng dụng.");
    if (s == 3) return [NSString stringWithFormat:@"%@\n%@",
        AACL(@"Phông riêng cho từng ứng dụng, áp dụng sau khi mở lại."),
        AACL(@"Cỡ chữ: kéo thanh để chỉnh, áp dụng sau khi mở lại ứng dụng.")];
    if (s == 2) return nil;
    return s == 1 ? AACL(@"Nút mờ: chưa dùng được. B/I/U sáng khi chữ chọn có định dạng. TrollPad: phím tắt ở hàng gợi ý.\nChỉ bật Kayoko hoặc CopyLog; nút ở góc phải dock.") : nil;
}

- (UITableViewCell *)aacHomeCell:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIFont *tf = AACRoundedFont(17, UIFontWeightBold);
    NSString *title = nil, *sym = nil, *badge = nil, *val = nil;
    UIColor *col = nil;
    if ([self aacRealSec:ip.section] == 7) {
        title = AACL(@"Ngôn ngữ"); sym = @"globe"; col = [UIColor colorWithRed:0.20 green:0.67 blue:0.86 alpha:1];
        badge = AACL(@"Mới"); val = AACLangName(gLangCode);
    } else {
        switch (kAACHomeSecs[ip.row]) {
            case 0: title = AACL(@"Màu nhấn"); sym = @"paintpalette.fill"; col = [UIColor colorWithRed:0.93 green:0.30 blue:0.52 alpha:1]; break;
            case 1: title = AACL(@"Bàn phím"); sym = @"keyboard.fill"; col = [UIColor colorWithRed:0.25 green:0.52 blue:0.96 alpha:1]; break;
            case 2: title = AACL(@"Hành vi"); sym = @"bolt.fill"; col = [UIColor colorWithRed:0.98 green:0.60 blue:0.15 alpha:1]; break;
            case 3: {
                title = AACL(@"Phông chữ"); sym = @"textformat"; col = [UIColor colorWithRed:0.20 green:0.74 blue:0.45 alpha:1];
                NSString *cf = AACFontCurrentTitle();
                val = cf.length ? cf : nil;
                break;
            }
            case 8: title = AACL(@"Hiển thị chạm"); sym = @"hand.tap.fill"; col = [UIColor colorWithRed:0.16 green:0.70 blue:0.76 alpha:1]; val = [NSUserDefaults.standardUserDefaults boolForKey:kTouchOnKey] ? AACL(@"Bật") : nil; break;
            default: title = AACL(@"Dịch dylib ngoài"); sym = @"character.bubble.fill"; col = [UIColor colorWithRed:0.45 green:0.40 blue:0.92 alpha:1]; break;
        }
    }
    cell.imageView.image = AACIconSquare(sym, col);
    cell.textLabel.attributedText = AACTitleWithBadge(title, badge, tf);
    cell.accessoryView = AACChevronAccessory(val);
    return cell;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSInteger sec = [self aacRealSec:ip.section];
    if (sec >= 6) return [self aacHomeCell:ip];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (sec == 5) return [self extCellForRow:ip.row];
    if (sec == 4) {
        cell.textLabel.text = AACL(@"Ngôn ngữ");
        cell.detailTextLabel.text = AACLangName(gLangCode);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (sec == 3) {
        if (ip.row == 0) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.tag = 9002;
            cell.textLabel.text = AACL(@"Bật phông chữ tuỳ chỉnh");
            cell.detailTextLabel.text = AACL(@"Phông riêng cho từng ứng dụng, áp dụng sau khi mở lại.");
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISwitch *fs = [UISwitch new];
            fs.on = [d boolForKey:kFontOnKey];
            [fs addTarget:self action:@selector(fontOnChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = [self aacAccessoryInfo:AACL(@"Phông riêng cho từng ứng dụng, áp dụng sau khi mở lại.") preview:2 control:fs];
            return cell;
        }
        if (ip.row == 1) return [self aacFontScaleCell];
        cell.textLabel.text = AACL(@"Quản lý phông chữ");
        NSString *curFont = AACFontCurrentTitle();
        cell.detailTextLabel.text = curFont.length ? curFont : AACL(@"Mặc định");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (sec == 2) {
        UITableViewCell *kc = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        kc.tag = 9002;
        kc.selectionStyle = UITableViewCellSelectionStyleNone;
        NSString *kinfo = nil;
        UISwitch *ksw = [UISwitch new];
        NSString *key = kKeepAliveKey;
        SEL act = @selector(keepAliveChanged:);
        if (ip.row == 0) {
            kc.textLabel.text = AACL(@"Chạy nền (Keep-Alive)");
            if (HostDeclaresAudioRaw())
                kinfo = AACL(@"Giữ ứng dụng hoạt động khi chạy nền hoặc khoá màn hình.");
            else if (gBgDeclare)
                kinfo = AACL(@"Giữ ứng dụng hoạt động khi chạy nền (khai báo tự động).");
            else
                kinfo = AACL(@"Chưa khai báo nền âm thanh trong Info.plist.");
        } else if (ip.row == 1) {
            kc.textLabel.text = AACL(@"Ẩn thanh trạng thái");
            kinfo = AACL(@"Ẩn giờ, pin, sóng.");
            key = kHideSBKey; act = @selector(hideSBChanged:);
        } else {
            kc.textLabel.text = AACL(@"Ẩn thanh Home");
            kinfo = AACL(@"Thanh Home tự ẩn khi không chạm.");
            key = kHideHomeKey; act = @selector(hideHomeChanged:);
        }
        kc.detailTextLabel.text = kinfo;
        ksw.on = [d boolForKey:key];
        [ksw addTarget:self action:act forControlEvents:UIControlEventValueChanged];
        kc.accessoryView = [self aacAccessoryInfo:kinfo preview:(ip.row == 0 ? 4 : (ip.row == 1 ? 5 : 6)) control:ksw];
        return kc;
    }
    if (sec == 1) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (ip.row == 6) {
            cell.textLabel.text = AACL(@"Xoá lịch sử bảng tạm…");
            cell.textLabel.textColor = UIColor.systemRedColor;
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            return cell;
        }
        UISwitch *ks = [UISwitch new];
        NSString *key = kKbBarKey;
        SEL act = @selector(kbBarChanged:);
        switch (ip.row) {
            case 0: cell.textLabel.text = AACL(@"Thanh phím tắt"); break;
            case 1: cell.textLabel.text = AACL(@"Dạng TrollPad"); key = kKbTopKey; act = @selector(kbTopChanged:); break;
            case 2: cell.textLabel.text = AACL(@"Kayoko — danh sách bảng tạm"); key = kClipKey; act = @selector(clipChanged:); break;
            case 3: cell.textLabel.text = AACL(@"CopyLog — thẻ bảng tạm"); key = kCopyLogKey; act = @selector(copyLogChanged:); break;
            case 4: cell.textLabel.text = AACL(@"Tự động dán khi chọn"); key = kClipAutoKey; act = @selector(clipAutoChanged:); break;
            default: cell.textLabel.text = AACL(@"Lưu cả hình ảnh"); key = kClipImgKey; act = @selector(clipImgChanged:); break;
        }
        ks.on = [d boolForKey:key];
        [ks addTarget:self action:act forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = ks;
        return cell;
    }
    if (ip.row == 0) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.tag = 9002;
        cell.textLabel.text = AACL(@"Bật màu nhấn");
        cell.detailTextLabel.text = AACL(@"Đổi màu nhấn của ứng dụng theo màu bạn chọn.");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [UISwitch new];
        sw.on = [d boolForKey:kMasterKey];
        [sw addTarget:self action:@selector(masterChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = [self aacAccessoryInfo:AACL(@"Đổi màu nhấn của ứng dụng theo màu bạn chọn.") preview:1 control:sw];
    } else if (ip.row == 1) {
        cell.textLabel.text = AACL(@"Chọn màu…");
        UIView *sw = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 24, 24)];
        sw.layer.cornerRadius = 12;
        sw.backgroundColor = ColorFromHex(CurHex()) ?: ColorFromHex(kDefaultHex);
        sw.layer.borderWidth = 1;
        sw.layer.borderColor = UIColor.separatorColor.CGColor;
        cell.accessoryView = sw;
    } else {
        cell.textLabel.text = AACL(@"Lỗi crash lần trước");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSInteger sec = [self aacRealSec:ip.section];
    if (sec == 6 && kAACHomeSecs[ip.row] == 8) { [self.navigationController pushViewController:[AACTouchVC new] animated:YES]; return; }
    if (sec == 6) {
        AACSettingsVC *vc = [AACSettingsVC new];
        vc.aacPage = kAACHomeSecs[ip.row] + 1;
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (sec == 7) { [self.navigationController pushViewController:[AACLanguageVC new] animated:YES]; return; }
    if (sec == 5) { [self extSelectRow:ip.row]; return; }
    if (sec == 1 && ip.row == 6) { [self confirmClipClear]; return; }
    if (sec == 4) {
        [self.navigationController pushViewController:[AACLanguageVC new] animated:YES];
        return;
    }
    if (sec == 3) {
        if (ip.row == 2) [self.navigationController pushViewController:[AACFontManagerVC new] animated:YES];
        return;
    }
    if (sec != 0) return;
    if (ip.row == 1) [self pickColor];
    else if (ip.row == 2) [self showCrash];
}

- (UITableViewCell *)aacFontScaleCell {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    float cur = [NSUserDefaults.standardUserDefaults floatForKey:kFontScaleKey];
    if (cur < 0.6f || cur > 1.6f) cur = 1.0f;

    UILabel *title = [UILabel new];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = AACL(@"Cỡ chữ");
    UILabel *val = [UILabel new];
    val.translatesAutoresizingMaskIntoConstraints = NO;
    val.tag = 7312;
    val.textColor = UIColor.secondaryLabelColor;
    val.text = [NSString stringWithFormat:@"%d%%", (int)lroundf(cur * 100.0f)];
    UIButton *rb = [UIButton buttonWithType:UIButtonTypeSystem];
    rb.translatesAutoresizingMaskIntoConstraints = NO;
    [rb setTitle:AACL(@"Đặt lại") forState:UIControlStateNormal];
    [rb addTarget:self action:@selector(aacFontScaleReset:) forControlEvents:UIControlEventTouchUpInside];
    AACScaleSlider *sl = [AACScaleSlider new];
    sl.translatesAutoresizingMaskIntoConstraints = NO;
    sl.tag = 7311;
    sl.minimumValue = 0.6f;
    sl.maximumValue = 1.6f;
    sl.value = cur;
    [sl addTarget:self action:@selector(aacFontScaleChanging:) forControlEvents:UIControlEventValueChanged];
    [sl addTarget:self action:@selector(aacFontScaleCommit:)
 forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

    UIButton *ib = AACInfoButton(AACL(@"Cỡ chữ: kéo thanh để chỉnh, áp dụng sau khi mở lại ứng dụng."), 3, self);
    ib.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *cv = c.contentView;
    [cv addSubview:title];
    [cv addSubview:ib];
    [cv addSubview:val];
    [cv addSubview:rb];
    [cv addSubview:sl];
    UILayoutGuide *g = cv.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [ib.leadingAnchor constraintEqualToAnchor:title.trailingAnchor constant:6],
        [ib.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [ib.widthAnchor constraintEqualToConstant:28],
        [ib.heightAnchor constraintEqualToConstant:28],
        [title.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [title.topAnchor constraintEqualToAnchor:cv.topAnchor constant:10],
        [rb.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [rb.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [val.trailingAnchor constraintEqualToAnchor:rb.leadingAnchor constant:-8],
        [val.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [sl.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sl.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [sl.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:8],
        [sl.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-6],
        [sl.heightAnchor constraintEqualToConstant:44],
    ]];
    return c;
}

- (float)aacSnapScale:(float)v {
    v = roundf(v * 100.0f) / 100.0f;
    if (fabsf(v - 1.0f) <= 0.04f) v = 1.0f;
    if (v < 0.6f) v = 0.6f;
    if (v > 1.6f) v = 1.6f;
    return v;
}

- (void)aacFontScaleChanging:(UISlider *)sl {
    float v = [self aacSnapScale:sl.value];
    if ([sl isKindOfClass:AACScaleSlider.class]) {
        AACScaleSlider *as = (AACScaleSlider *)sl;
        BOOL zone = (v == 1.0f);
        if (zone != as.aacInZone) {
            as.aacInZone = zone;
            if (zone) {
                if (!as.aacHaptic) as.aacHaptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
                [as.aacHaptic impactOccurred];
            }
        }
        if (zone && sl.value != 1.0f) sl.value = 1.0f;
    }
    UIView *l = [sl.superview viewWithTag:7312];
    if ([l isKindOfClass:UILabel.class]) ((UILabel *)l).text = [NSString stringWithFormat:@"%d%%", (int)lroundf(v * 100.0f)];
}

- (void)aacFontScaleCommit:(UISlider *)sl {
    float v = [self aacSnapScale:sl.value];
    sl.value = v;
    [self aacFontScaleChanging:sl];
    [NSUserDefaults.standardUserDefaults setFloat:v forKey:kFontScaleKey];
}

- (void)aacFontScaleReset:(UIButton *)b {
    [NSUserDefaults.standardUserDefaults setFloat:1.0f forKey:kFontScaleKey];
    UIView *sv = [b.superview viewWithTag:7311];
    if ([sv isKindOfClass:UISlider.class]) {
        ((UISlider *)sv).value = 1.0f;
        [self aacFontScaleChanging:(UISlider *)sv];
    }
}

- (void)fontNotice {
    // Đang mở tooltip (i): không bật hộp thoại chồng lên; dòng mô tả đã ghi "áp dụng sau khi mở lại".
    if ([self.presentedViewController isKindOfClass:AACInfoVC.class]) return;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Mở lại ứng dụng")
        message:AACL(@"Đóng hẳn và mở lại ứng dụng để áp dụng phông chữ.") preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đã hiểu") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)fontOnChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kFontOnKey];
    [self fontNotice];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (self.aacPickDict) {
        self.aacPickDict = NO;
        NSUInteger total = 0;
        for (NSURL *u in urls) {
            BOOL sec = [u startAccessingSecurityScopedResource];
            total += AACExtImportFile(u);
            if (sec) [u stopAccessingSecurityScopedResource];
        }
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
        NSString *ttl = total ? AACL(@"Đã nhập") : AACL(@"Không nhập được");
        NSString *msg = total ? [NSString stringWithFormat:AACL(@"Đã nhập %lu bản dịch."), (unsigned long)total]
                              : AACL(@"Tệp không chứa bản dịch hợp lệ (.json hoặc .strings).");
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:ttl message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
}

- (UITableViewCell *)extCellForRow:(NSInteger)row {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (row == 0) {
        c.tag = 9002;
        c.textLabel.text = AACL(@"Dịch dylib ngoài");
        c.detailTextLabel.text = AACL(@"Dịch chữ ngoại ngữ của dylib khác.");
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [UISwitch new];
        sw.on = [d boolForKey:kExtOnKey];
        [sw addTarget:self action:@selector(extOnChanged:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = [self aacAccessoryInfo:AACL(@"Dịch chữ ngoại ngữ của dylib khác.") preview:7 control:sw];
    } else if (row == 1) {
        c.textLabel.text = AACL(@"Dylib cần dịch");
        c.detailTextLabel.text = gExtDylibs.count ? [gExtDylibs componentsJoinedByString:@", "] : AACL(@"Tất cả chữ ngoại ngữ");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (row == 2) {
        c.textLabel.text = AACL(@"Công cụ dịch");
        c.detailTextLabel.text = AACExtEngineName(gExtEngine);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (row == 3) {
        c.textLabel.text = AACL(@"Dịch trước toàn bộ chuỗi");
        c.textLabel.textColor = self.view.tintColor;
        c.detailTextLabel.text = AACExtStatus();
    } else if (row == 4) {
        c.textLabel.text = AACL(@"Nhập bản dịch (.json / .strings)…");
        c.textLabel.textColor = self.view.tintColor;
        c.accessoryView = [self aacAccessoryInfo:AACL(@"Dùng bản dịch riêng thay bản dịch tự động") preview:0 control:nil];
    } else if (row == 5) {
        c.textLabel.text = AACL(@"Xuất file dịch");
        c.textLabel.textColor = self.view.tintColor;
        c.accessoryView = [self aacAccessoryInfo:AACL(@"Lưu bản dịch ra tệp .strings hoặc .json") preview:0 control:nil];
    } else {
        c.textLabel.text = AACL(@"Xoá bộ nhớ dịch…");
        c.textLabel.textColor = UIColor.systemRedColor;
    }
    return c;
}

- (void)extSelectRow:(NSInteger)row {
    if (row == 1) {
        [self.navigationController pushViewController:[AACExtPickVC new] animated:YES];
    } else if (row == 2) {
        [self extPickEngine];
    } else if (row == 3) {
        NSUInteger n = AACExtPretranslate();
        NSString *msg;
        if (!gExtDylibs.count) msg = AACL(@"Ở chế độ “Tất cả chữ ngoại ngữ”, chuỗi được dịch khi hiện trên màn hình. Chọn dylib cụ thể để dịch trước.");
        else if (n == 0) msg = AACL(@"Không tìm thấy chuỗi ngoại ngữ trong dylib đã chọn. Kiểm tra dylib đã được tiêm hoặc chọn “Tất cả chữ ngoại ngữ”.");
        else msg = [NSString stringWithFormat:AACL(@"Đang dịch %lu chuỗi ở nền, văn bản sẽ tự cập nhật khi xong."), (unsigned long)n];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Dịch trước toàn bộ chuỗi") message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đã hiểu") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    } else if (row == 4) {
        [self pickDict];
    } else if (row == 5) {
        [self exportTranslations];
    } else if (row == 6) {
        [self confirmExtClear];
    }
}

- (void)exportTranslations {
    NSDictionary *d = AACExtExportDict();
    if (!d.count) {
        UIAlertController *no = [UIAlertController alertControllerWithTitle:AACL(@"Xuất file dịch")
            message:AACL(@"Chưa có bản dịch để xuất. Hãy chạy “Dịch trước toàn bộ chuỗi” hoặc dùng ứng dụng một lúc.")
            preferredStyle:UIAlertControllerStyleAlert];
        [no addAction:[UIAlertAction actionWithTitle:AACL(@"Đã hiểu") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:no animated:YES completion:nil];
        return;
    }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Xuất file dịch")
        message:[NSString stringWithFormat:AACL(@"Có %lu chuỗi đã dịch. Chọn định dạng tệp."), (unsigned long)d.count]
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Tệp .strings") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [ws shareExport:d json:NO];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Tệp .json") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [ws shareExport:d json:YES];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *pp = ac.popoverPresentationController;
    if (pp) {
        pp.sourceView = self.view;
        pp.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
        pp.permittedArrowDirections = 0;
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)shareExport:(NSDictionary *)d json:(BOOL)json {
    NSURL *u = AACExtWriteExport(d, json);
    if (!u) {
        UIAlertController *bad = [UIAlertController alertControllerWithTitle:AACL(@"Không xuất được")
            message:AACL(@"Không thể ghi tệp dịch.") preferredStyle:UIAlertControllerStyleAlert];
        [bad addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:bad animated:YES completion:nil];
        return;
    }
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
    UIPopoverPresentationController *pp = av.popoverPresentationController;
    if (pp) {
        pp.sourceView = self.view;
        pp.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
        pp.permittedArrowDirections = 0;
    }
    [self presentViewController:av animated:YES completion:nil];
}

- (void)extOnChanged:(UISwitch *)sw {
    AACExtSetEnabled(sw.isOn);
}

- (void)extPickEngine {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Công cụ dịch")
        message:AACL(@"Công cụ lỗi sẽ tự chuyển sang công cụ khác. Bản dịch đã lưu được giữ nguyên; xoá bộ nhớ dịch để dịch lại bằng công cụ mới.")
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    for (NSInteger i = 0; i < 3; i++) {
        NSString *t = AACExtEngineName(i);
        if (gExtEngine == i) t = [@"✓ " stringByAppendingString:t];
        [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            AACExtSetEngine(i);
            [ws.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *pp = ac.popoverPresentationController;
    if (pp) {
        pp.sourceView = self.view;
        pp.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
        pp.permittedArrowDirections = 0;
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickDict {
    self.aacPickDict = YES;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc]
        initWithDocumentTypes:@[@"public.json", @"public.plain-text", @"public.data"]
                       inMode:UIDocumentPickerModeImport];
#pragma clang diagnostic pop
    p.delegate = self;
    p.allowsMultipleSelection = YES;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)confirmExtClear {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Xoá bộ nhớ dịch") message:nil preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Xoá bộ nhớ dịch tự động") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        AACExtClear(NO);
        [ws.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Xoá cả bản dịch nhập tay") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        AACExtClear(YES);
        [ws.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)confirmClipClear {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Xoá lịch sử bảng tạm")
        message:AACL(@"Lịch sử chỉ lưu trong ứng dụng này.") preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Xoá lịch sử (giữ yêu thích)") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { ClipClear(0); }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Xoá tất cả (kể cả yêu thích)") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { ClipClear(1); }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)showCrash {
    NSString *t = PeekCrash();
    if (!t.length) return;
    NSString *shown = t.length > 1800 ? [t substringToIndex:1800] : t;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Lỗi crash lần trước")
        message:shown preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Sao chép") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIPasteboard.generalPasteboard.string = t;
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Xoá") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        ClearCrash();
        [ws.tableView reloadData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Đóng") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)masterChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kMasterKey];
    ApplyAll();
}

- (void)keepAliveChanged:(UISwitch *)sw {
    IPATweaksSetBackgroundKeepAliveEnabled(sw.isOn);
}

- (void)setClip:(BOOL)kayoko on:(BOOL)on {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setBool:on forKey:(kayoko ? kClipKey : kCopyLogKey)];
    if (kayoko) gClipOn = on; else gCopyLogOn = on;
    if (on) {
        [d setBool:NO forKey:(kayoko ? kCopyLogKey : kClipKey)];
        if (kayoko) gCopyLogOn = NO; else gClipOn = NO;
    }
    ClipHide(NO, nil);
    KbBarRefreshAll();
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:2 inSection:0], [NSIndexPath indexPathForRow:3 inSection:0]]
                          withRowAnimation:UITableViewRowAnimationNone];
}

- (void)clipChanged:(UISwitch *)sw { [self setClip:YES on:sw.isOn]; }

- (void)copyLogChanged:(UISwitch *)sw { [self setClip:NO on:sw.isOn]; }

- (void)clipAutoChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kClipAutoKey];
    gClipAutoPaste = sw.isOn;
}

- (void)clipImgChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kClipImgKey];
    gClipSaveImg = sw.isOn;
}

- (void)bgDeclareChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kBgDeclareKey];
    gBgDeclare = sw.isOn;
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)hideSBChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kHideSBKey];
    gHideSB = sw.isOn;
    AACApplySystemBars();
}

- (void)hideHomeChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kHideHomeKey];
    gHideHome = sw.isOn;
    AACApplySystemBars();
}

- (void)kbTopChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kKbTopKey];
    gKbTopOn = sw.isOn;
    KbBarRefreshAll();
}

- (void)kbBarChanged:(UISwitch *)sw {
    [NSUserDefaults.standardUserDefaults setBool:sw.isOn forKey:kKbBarKey];
    gKbBarOn = sw.isOn;
    KbBarRefreshAll();
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [UIApplication.sharedApplication sendAction:@selector(reloadInputViews) to:nil from:nil forEvent:nil];
        } @catch (__unused id x) {}
    });
}

- (void)editHex {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Mã màu") message:AACL(@"Nhập #RRGGBB")
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [@"#" stringByAppendingString:CurHex()];
        tf.placeholder = @"#RRGGBB";
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak UIAlertController *wac = ac;
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Lưu") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIColor *col = ColorFromHex(wac.textFields.firstObject.text);
        if (col) [ws saveColor:col];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:AACL(@"Huỷ") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickColor {
    UIColorPickerViewController *p = [UIColorPickerViewController new];
    p.delegate = self;
    p.supportsAlpha = NO;
    p.selectedColor = ColorFromHex(CurHex()) ?: ColorFromHex(kDefaultHex);
    [self presentViewController:p animated:YES completion:nil];
}

- (void)saveColor:(UIColor *)col {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:HexFromColor(col) forKey:kHexKey];
    [d setBool:YES forKey:kMasterKey];
    ApplyAll();
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc { [self saveColor:vc.selectedColor]; }
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc { [self saveColor:vc.selectedColor]; }
@end

static NSString *HexCG(CGColorRef c) {
    CGFloat r, g, b, a;
    if (!CGRGBA(c, &r, &g, &b, &a)) return c ? @"?" : @"nil";
    return [NSString stringWithFormat:@"%@@%.2f", HexFromRGB(r, g, b), a];
}

static void DumpLayer(CALayer *l, int depth, BOOL kb, NSMutableString *out, NSUInteger limit) {
    if (!l || depth > 16 || out.length > limit) return;
    CGSize s = l.bounds.size;
    BOOL shp = [l isKindOfClass:CAShapeLayer.class];
    BOOL txt = [l isKindOfClass:CATextLayer.class];
    BOOL small = s.width <= 64 && s.height <= 64;
    BOOL big = s.width >= 120 && s.height >= 120;
    BOOL grad = [l isKindOfClass:CAGradientLayer.class];
    BOOL show = kb ? (l.contents != nil || shp || txt)
                   : (l.shadowOpacity > 0 || shp || (l.contents && small) || grad ||
                      (big && (l.mask || l.contents || (l.backgroundColor && IsAccentCG(l.backgroundColor)))));
    if (show) {
        [out appendFormat:@"%d %@ %.0fx%.0f", depth, NSStringFromClass(l.class), s.width, s.height];
        id d = l.delegate;
        if (d) [out appendFormat:@" del=%@", NSStringFromClass([d class])];
        if ([d isKindOfClass:UIImageView.class]) {
            UIImage *dim = ((UIImageView *)d).image;
            if (dim) [out appendFormat:@" img=%.0fx%.0f rm=%ld", dim.size.width, dim.size.height, (long)dim.renderingMode];
        }
        if (l.mask) [out appendString:@" MASK"];
        if (grad) {
            for (id gc in ((CAGradientLayer *)l).colors) {
                if (gc && CFGetTypeID((__bridge CFTypeRef)gc) == CGColorGetTypeID())
                    [out appendFormat:@" g=%@", HexCG((__bridge CGColorRef)gc)];
            }
        }
        if (l.contents) [out appendString:@" contents"];
        if (l.hidden) [out appendString:@" HIDDEN"];
        if (l.opacity < 0.99) [out appendFormat:@" op=%.2f", l.opacity];
        if (l.shadowOpacity > 0)
            [out appendFormat:@" shadow(op=%.2f r=%.1f col=%@)", l.shadowOpacity, l.shadowRadius, HexCG(l.shadowColor)];
        if (l.backgroundColor) [out appendFormat:@" bg=%@", HexCG(l.backgroundColor)];
        if (shp) {
            CAShapeLayer *sh = (CAShapeLayer *)l;
            [out appendFormat:@" fill=%@ stroke=%@ lw=%.1f", HexCG(sh.fillColor), HexCG(sh.strokeColor), sh.lineWidth];
        }
        @try {
            id m = [l valueForKey:@"contentsMultiplyColor"];
            if (m) [out appendFormat:@" mult=%@", HexCG((__bridge CGColorRef)m)];
        } @catch (NSException *e) {}
        [out appendString:@"\n"];
    }
    for (CALayer *sub in [l.sublayers copy]) DumpLayer(sub, depth + 1, kb, out, limit);
}

static NSString *DumpAll(void) {
    NSMutableString *out = [NSMutableString new];
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in [((UIWindowScene *)sc).windows copy]) {
            NSString *cn = NSStringFromClass(w.class);
            BOOL kb = KbName(cn) || [cn containsString:@"TextEffects"];
            [out appendFormat:@"== %@ level=%.0f kb=%d\n", cn, w.windowLevel, kb];
            DumpLayer(w.layer, 0, kb, out, out.length + 7000);
        }
    }
    return out;
}

@interface AACHelper : NSObject <UIGestureRecognizerDelegate, UIAdaptivePresentationControllerDelegate>
+ (instancetype)shared;
@end

static void ShowPanel(int attempt) {
    if (gPanelShown) { gPanelPending = NO; return; }
    Crumb("ShowPanel:begin");
    UIViewController *top = TopVC();
    if (VCBusy(top)) {
        if (attempt < 8) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                ShowPanel(attempt + 1);
            });
        } else {
            gPanelPending = NO;
        }
        return;
    }
    @try {
        Crumb("ShowPanel:create");
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[AACSettingsVC new]];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        nav.overrideUserInterfaceStyle = AACThemeStyle();
        AACStyleNavBar(nav);
        nav.presentationController.delegate = [AACHelper shared];
        gPanelShown = YES;
        gPanelPending = NO;
        Crumb("ShowPanel:present");
        [top presentViewController:nav animated:YES completion:^{ Crumb("ShowPanel:presented"); }];
    } @catch (NSException *e) {
        ClosePanelWindow();
    }
}

@implementation AACHelper
+ (instancetype)shared {
    static AACHelper *h; static dispatch_once_t once;
    dispatch_once(&once, ^{ h = [AACHelper new]; });
    return h;
}

static BOOL AACIsThreeFingerGR(UIGestureRecognizer *o) {
    if (!o || objc_getAssociatedObject(o, kOurGR)) return NO;
    if ([o isKindOfClass:UILongPressGestureRecognizer.class]) return ((UILongPressGestureRecognizer *)o).numberOfTouchesRequired >= 3;
    if ([o isKindOfClass:UITapGestureRecognizer.class])       return ((UITapGestureRecognizer *)o).numberOfTouchesRequired >= 3;
    if ([o isKindOfClass:UISwipeGestureRecognizer.class])     return ((UISwipeGestureRecognizer *)o).numberOfTouchesRequired >= 3;
    if ([o isKindOfClass:UIPanGestureRecognizer.class])       return ((UIPanGestureRecognizer *)o).minimumNumberOfTouches >= 3;
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)b {
    if (!objc_getAssociatedObject(a, kOurGR)) return NO;
    return AACIsThreeFingerGR(b);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    if (objc_getAssociatedObject(a, kOurGR) && AACIsThreeFingerGR(b)) return NO;
    return YES;
}

- (void)onDump:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIPasteboard.generalPasteboard.string = DumpAll();
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

- (void)presentationControllerDidDismiss:(UIPresentationController *)pc {
    ClosePanelWindow();
}

- (void)onLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (gPanelShown || gPanelPending) return;
    Crumb("onLongPress");
    gPanelPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        ShowPanel(0);
    });
}
@end

static void Setup(UIWindow *w) {
    if (!OnMain()) return;
    if (!objc_getAssociatedObject(w, kGestureFlag)) {
        NSString *cn = NSStringFromClass(w.class);
        BOOL skip = [cn containsString:@"Keyboard"] || [cn containsString:@"TextEffects"] ||
            [cn containsString:@"Shim"] || [cn containsString:@"StatusBar"];
        objc_setAssociatedObject(w, kGestureFlag, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!skip) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc]
                    initWithTarget:[AACHelper shared] action:@selector(onLongPress:)];
                g.numberOfTouchesRequired = 3;
                g.minimumPressDuration = 1.0;
                g.cancelsTouchesInView = NO;
                g.delaysTouchesBegan = NO;
                g.delaysTouchesEnded = NO;
                g.delegate = [AACHelper shared];
                objc_setAssociatedObject(g, kOurGR, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [w addGestureRecognizer:g];
                UILongPressGestureRecognizer *g2 = [[UILongPressGestureRecognizer alloc]
                    initWithTarget:[AACHelper shared] action:@selector(onDump:)];
                g2.numberOfTouchesRequired = 4;
                g2.minimumPressDuration = 1.0;
                g2.cancelsTouchesInView = NO;
                g2.delegate = [AACHelper shared];
                objc_setAssociatedObject(g2, kOurGR, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [w addGestureRecognizer:g2];
            });
        }
    }
    gDark = (w.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    NSNumber *tv = objc_getAssociatedObject(w, kTintVer);
    if (!tv || tv.intValue != gVersion) {
        objc_setAssociatedObject(w, kTintVer, @(gVersion), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        w.tintColor = gOn[AACIcon] ? gColor[AACIcon] : nil;
    }
}

%hook UIWindow
- (void)makeKeyAndVisible { %orig; Setup(self); }
- (void)becomeKeyWindow { %orig; Setup(self); }
- (void)setRootViewController:(UIViewController *)vc { %orig; Setup(self); }
- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    BOOL d = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    if (d == gDark) return;
    gDark = d;
    static BOOL pending;
    if (pending) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ pending = NO; ApplyAll(); });
}
%end

%hook UIView
- (UIColor *)tintColor {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    if (!gMaster || !gOn[AACIcon] || !gColor[AACIcon]) return %orig;
    if (gDark && BigImageView(self)) {
        UIColor *keep = objc_getAssociatedObject(self, kOrigTint);
        if (keep) return keep;
        return %orig;
    }
    if (gFillCount > 0 && gOn[AACFill] && OnMain() && TintOnFill(self) && !InControlView(self)) return UIColor.whiteColor;
    return gColor[AACIcon];
}
- (void)setTintColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (gMaster && gOn[AACIcon] && c && OnMain() && IsInkColor(c)) {
        objc_setAssociatedObject(self, kOrigTint, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(gColor[AACIcon]);
        if ([self isKindOfClass:UIImageView.class]) MarkInk(self.layer);
        return;
    }
    if (objc_getAssociatedObject(self, kOrigTint)) objc_setAssociatedObject(self, kOrigTint, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}
- (void)setBackgroundColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (!gMaster || !c) { %orig; return; }
    if (!OnMain()) { UIColor *m = ColorRemap(c, AACFill, NULL); %orig(m ?: c); return; }
    int cls = 0;
    UIColor *n = ColorRemap(c, AACFill, &cls);
    if (n && cls == 2 && InGlassLayer(self.layer)) n = nil;
    %orig(n ?: c);
    if (n && cls == 1) MarkFill(self.layer, self);
    else if (!n && gOn[AACFill] && IsFillCandidateColor(c)) { SetOwner(self); ScheduleCheck(self.layer, NO); }
}
%end

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (!gMaster || !c) { %orig; return; }
    int cls = 0;
    CGColorRef n = LayerRemap(c, AACFill, &cls);
    if (n && cls == 2 && OnMain() && InGlassLayer(self)) n = NULL;
    if (n) { %orig(n); if (cls == 1 && OnMain()) MarkFill(self, nil); return; }
    %orig;
    if (gOn[AACFill] && IsFillCandidateCG(c)) ScheduleCheck(self, NO);
}
- (void)setBorderColor:(CGColorRef)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    CGColorRef n = gMaster ? LayerRemap(c, AACFill, NULL) : NULL;
    if (n) { %orig(n); return; }
    %orig;
    if (gMaster && gOn[AACFill] && IsBlackCG(c)) ScheduleCheck(self, NO);
}
- (void)setContentsMultiplyColor:(CGColorRef)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    CGColorRef n = NULL;
    BOOL inkSwap = NO;
    if (gMaster && c) {
        int mcls = 0;
        n = LayerRemap(c, AACIcon, &mcls);
        if (n && mcls == 2 && OnMain() && InGlassLayer(self)) n = NULL;
        if (!n && gOn[AACIcon] && OnMain() && IsInkCG(c) && !InGlassLayer(self)) {
            CGSize s = self.bounds.size;
            if (s.width <= 64 && s.height <= 64) { n = IconShapeColor(self); inkSwap = YES; }
        }
        if (gCGWhite && !IsWhiteCG(c) &&
            (objc_getAssociatedObject(self, kKbSrc) || objc_getAssociatedObject(self, kContentsSrc))) {
            n = gCGWhite;
        }
    }
    %orig(n ?: c);
    if (inkSwap) MarkInk(self);
}
- (void)setShadowOpacity:(float)v {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (v > 0 && ShadowEligible(self)) { %orig(0); return; }
    %orig;
}
- (void)setShadowColor:(CGColorRef)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.shadowOpacity > 0 && ShadowEligible(self)) self.shadowOpacity = 0;
}
- (void)setShadowRadius:(CGFloat)r {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.shadowOpacity > 0 && ShadowEligible(self)) self.shadowOpacity = 0;
}
- (void)setShadowOffset:(CGSize)o {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.shadowOpacity > 0 && ShadowEligible(self)) self.shadowOpacity = 0;
}
- (void)layoutSublayers {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (!gMaster || !OnMain()) return;
    LargeAccentFix(self);
    if (gHasPend) PendingRun(self);
    if (self.shadowOpacity > 0 && ShadowEligible(self)) self.shadowOpacity = 0;
    if (objc_getAssociatedObject(self, kContentsSrc)) RecheckContents(self);
    if (self.contents) KbLate(self);
    KbTextFix(self);
}
%end

%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    LargeAccentFix(self);
}
%end

%hook CATextLayer
- (void)setForegroundColor:(CGColorRef)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    CGColorRef n = (gMaster && c) ? LayerRemap(c, AACIcon, NULL) : NULL;
    if (!n && gMaster && gOn[AACIcon] && c && OnMain() && IsKeyboardLayer(self)) n = KbTextColor(c, self.string, self);
    %orig(n ?: c);
}
%end

%hook CAShapeLayer
- (void)setFillColor:(CGColorRef)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (!gMaster || !c) { %orig; return; }
    CGColorRef n = LayerRemap(c, AACIcon, NULL);
    if (n) { %orig(n); return; }
    %orig;
    StripWhiteShapeOutline(self);
    if (!gInTry && (gOn[AACFill] || gOn[AACIcon]) && (IsBlackCG(c) || (gOn[AACIcon] && IsInkCG(c)))) ScheduleCheck(self, YES);
}
- (void)setStrokeColor:(CGColorRef)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (!gMaster || !c) { %orig; return; }
    CGColorRef n = LayerRemap(c, AACIcon, NULL);
    if (n) { %orig(n); return; }
    %orig;
    StripWhiteShapeOutline(self);
    if (!gInTry && gOn[AACIcon] && IsInkCG(c)) ScheduleCheck(self, YES);
}
%end

%hook UISegmentedControl
- (void)setSelectedSegmentTintColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    UIColor *n = (gMaster && gOn[AACFill] && c && OnMain() && IsBlackColor(c)) ? gColor[AACFill] : nil;
    %orig(n ?: c);
}
- (void)didMoveToWindow {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (gMaster && gOn[AACFill] && OnMain()) {
        UIColor *cur = self.selectedSegmentTintColor;
        if (cur && IsBlackColor(cur)) self.selectedSegmentTintColor = gColor[AACFill];
    }
}
%end

%hook UILabel
- (void)setTextColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    UIColor *n = gMaster ? ColorRemap(c, AACText, NULL) : nil;
    %orig(n ?: c);
    if (self.window) KbLabelFix(self);
}
- (void)setText:(NSString *)t {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.window) KbLabelFix(self);
}
- (void)setAttributedText:(NSAttributedString *)t {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.window) KbLabelFix(self);
}
- (void)didMoveToWindow {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.window) { FixLabelBG(self); TabLabelFix(self); KbLabelFix(self); AACExtFixLabel(self); }
}
- (void)layoutSubviews {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    FixLabelBG(self);
    TabLabelFix(self);
    KbLabelFix(self);
    if (self.window) AACExtFixLabel(self);
}
%end

%hook UIButton
- (void)didMoveToWindow {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.window && gMaster && gOn[AACIcon] && OnMain() && ViewInKeyboard(self)) {
        UIColor *tc = [self titleColorForState:UIControlStateNormal];
        if (tc && IsInkColor(tc)) [self setTitleColor:gColor[AACIcon] forState:UIControlStateNormal];
    }
}
- (void)setTitleColor:(UIColor *)c forState:(UIControlState)st {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    UIColor *n = gMaster ? ColorRemap(c, AACText, NULL) : nil;
    %orig(n ?: c, st);
}
- (void)setImage:(UIImage *)img forState:(UIControlState)st {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig(IconFix(img), st);
}
%end

%hook UIBarButtonItem
- (void)setImage:(UIImage *)img {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig(IconFix(img));
}
%end

%hook UIImageView
- (void)layoutSubviews {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    BigInkFix(self);
}
- (void)didMoveToWindow {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    if (self.window) KbImageFix(self);
}
- (void)setImage:(UIImage *)img {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (OnMain() && !objc_getAssociatedObject(self.layer, kImgView))
        objc_setAssociatedObject(self.layer, kImgView, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (OnMain() && LooksLikeAvatarView(self)) { %orig(img); return; }
    UIImage *n = IconFix(img);
    if (n && gMaster && gOn[AACIcon] && OnMain()) {
        CGSize s = n.size;
        if (s.width <= 80 && s.height <= 80 && InTabBar(self)) n = TabColorize(n);
    }
    %orig(n);
    if (n && n != img && gMaster && gOn[AACIcon] && OnMain()) KillShadowUp(self.layer, 2);
    if (self.window) KbImageFix(self);
    if (n && objc_getAssociatedObject(n, kInkImg) && gMaster && OnMain()) MarkInk(self.layer);
}
%end

%hook UIImage
- (UIImage *)imageWithTintColor:(UIColor *)c renderingMode:(UIImageRenderingMode)m {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    UIColor *n = IconTintFix(c);
    UIImage *o = %orig(n, m);
    if (o && c && n != c && OnMain()) {
        objc_setAssociatedObject(o, kInkImg, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        KeepInkOrig(o, self, c, (NSInteger)m);
    }
    return o;
}
- (UIImage *)imageWithTintColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    UIColor *n = IconTintFix(c);
    UIImage *o = %orig(n);
    if (o && c && n != c && OnMain()) {
        objc_setAssociatedObject(o, kInkImg, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        KeepInkOrig(o, self, c, (NSInteger)UIImageRenderingModeAlwaysOriginal);
    }
    return o;
}
%end

%hook UITabBar
- (void)layoutSubviews { %orig; TabBarFix(self); }
- (void)didMoveToWindow { %orig; if (self.window) TabBarFixLater(self); }
- (void)setSelectedItem:(UITabBarItem *)item { %orig; TabBarFixLater(self); }
- (void)traitCollectionDidChange:(UITraitCollection *)prev { %orig; TabBarFixLater(self); }
- (void)setUnselectedItemTintColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig((gMaster && gOn[AACIcon] && c && OnMain() && IsInkColor(c)) ? gColor[AACIcon] : c);
}
%end

%hook UITabBarItemStateAppearance
- (void)setIconColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig((gMaster && gOn[AACIcon] && c && OnMain() && IsInkColor(c)) ? gColor[AACIcon] : c);
}
- (void)setTitleTextAttributes:(NSDictionary<NSAttributedStringKey, id> *)attrs {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (gMaster && gOn[AACIcon] && gColor[AACIcon] && OnMain()) {
        NSMutableDictionary *m = attrs ? [attrs mutableCopy] : [NSMutableDictionary new];
        m[NSForegroundColorAttributeName] = gColor[AACIcon];
        attrs = m;
    }
    %orig(attrs);
}
%end

%hook UIImageSymbolConfiguration
+ (UIImageSymbolConfiguration *)configurationWithHierarchicalColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    return %orig(IconTintFix(c));
}
+ (UIImageSymbolConfiguration *)configurationWithPaletteColors:(NSArray<UIColor *> *)colors {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    NSMutableArray *m = [NSMutableArray arrayWithCapacity:colors.count];
    for (UIColor *c in colors) [m addObject:(c ? IconTintFix(c) : c) ?: (id)NSNull.null];
    if ([m containsObject:NSNull.null]) return %orig(colors);
    return %orig(m);
}
%end

%hook UISlider
- (void)didMoveToWindow { %orig; TagControl(self); }
%end

%hook UIVisualEffectView
- (void)didMoveToWindow { %orig; TagControl(self); }
%end

%hook UISwitch
- (void)layoutSubviews { %orig; TagControl(self); }
- (void)setOnTintColor:(UIColor *)c {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig((gMaster && gOn[AACFill]) ? gColor[AACFill] : c);
}
- (UIColor *)onTintColor {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    if (gMaster && gOn[AACFill]) return gColor[AACFill];
    return %orig;
}
- (void)didMoveToWindow {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    %orig;
    TagControl(self);
    if (gMaster && gOn[AACFill] && OnMain()) self.onTintColor = gColor[AACFill];
}
%end

%hook UIColor
+ (UIColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    return RemapRGBA(r, g, b, a) ?: %orig;
}
+ (UIColor *)colorWithDisplayP3Red:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    return RemapRGBA(r, g, b, a) ?: %orig;
}
- (UIColor *)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    CGFloat nr = r, ng = g, nb = b, na = a;
    if (RemapComps(&nr, &ng, &nb, &na)) return %orig(nr, ng, nb, na);
    return %orig;
}
+ (UIColor *)systemBlueColor {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    if (gMaster && gOn[AACIcon] && gColor[AACIcon]) return gColor[AACIcon];
    return %orig;
}
+ (UIColor *)linkColor {
    if (gDepth > AAC_MAXDEPTH) return %orig;
    AAC_DEPTH_SCOPE;
    if (gMaster && gOn[AACText] && gColor[AACText]) return gColor[AACText];
    return %orig;
}
%end

%hook UIFont
+ (UIFont *)fontWithName:(NSString *)name size:(CGFloat)size {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    BOOL icon = name.length ? AACIconFontName(name) : YES;
    CGFloat ns = icon ? size : AACScaled(size);
    AAC_FONT_INNER_SCOPE;
    if (gFontName && name.length && !icon && !AACOwnFontName(name)) {
        UIFont *f = %orig(AACFontPSFor(AACRankFromName(name)), ns);
        if (f) return f;
    }
    return %orig(name, ns);
}
+ (UIFont *)systemFontOfSize:(CGFloat)size {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    AAC_FONT_INNER_SCOPE;
    CGFloat ns = AACScaled(size);
    UIFont *f = AACFontMake(ns);
    return f ?: %orig(ns);
}
+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    AAC_FONT_INNER_SCOPE;
    CGFloat ns = AACScaled(size);
    UIFont *f = AACFontMakeW(ns, weight);
    return f ?: %orig(ns, weight);
}
+ (UIFont *)boldSystemFontOfSize:(CGFloat)size {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    AAC_FONT_INNER_SCOPE;
    CGFloat ns = AACScaled(size);
    UIFont *f = AACFontMakeR(ns, 700 * 2);
    return f ?: %orig(ns);
}
+ (UIFont *)italicSystemFontOfSize:(CGFloat)size {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    AAC_FONT_INNER_SCOPE;
    CGFloat ns = AACScaled(size);
    UIFont *f = AACFontMakeR(ns, 400 * 2 + 1);
    return f ?: %orig(ns);
}
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    AAC_FONT_INNER_SCOPE;
    UIFont *o = %orig;
    if (!o) return o;
    CGFloat ns = AACScaled(o.pointSize);
    UIFont *f = AACFontMakeR(ns, AACRankOfFont(o));
    if (f) return f;
    return ns != o.pointSize ? [o fontWithSize:ns] : o;
}
%end

// ---- Facebook/Messenger tự dựng phông bằng CoreText và UIFontDescriptor nên các hook UIFont ở trên không đủ.
// Hook thêm các đường tạo phông còn lại (chỉ nạp trong nhóm Facebook để không ảnh hưởng ứng dụng khác).
static CTFontRef (*o_CTWithName)(CFStringRef, CGFloat, const CGAffineTransform *);
static CTFontRef (*o_CTWithDesc)(CTFontDescriptorRef, CGFloat, const CGAffineTransform *);
static CTFontRef (*o_CTUIFont)(CTFontUIFontType, CGFloat, CFStringRef);

static CTFontRef n_CTWithName(CFStringRef name, CGFloat size, const CGAffineTransform *m) {
    if (gFontInner || (!gFontName && gFontScale == 1.0) || size <= 0) return o_CTWithName(name, size, m);
    AAC_FONT_INNER_SCOPE;
    NSString *nm = (__bridge NSString *)name;
    BOOL icon = nm.length ? AACIconFontName(nm) : YES;
    CGFloat ns = icon ? size : AACScaled(size);
    if (gFontName && nm.length && !icon && !AACOwnFontName(nm)) {
        CTFontRef f = o_CTWithName((__bridge CFStringRef)AACFontPSFor(AACRankFromName(nm)), ns, m);
        if (f) return f;
    }
    return o_CTWithName(name, ns, m);
}

static CTFontRef n_CTWithDesc(CTFontDescriptorRef d, CGFloat size, const CGAffineTransform *m) {
    if (gFontInner || gFontScale == 1.0 || size <= 0) return o_CTWithDesc(d, size, m);
    AAC_FONT_INNER_SCOPE;
    return o_CTWithDesc(d, AACScaled(size), m);
}

static CTFontRef n_CTUIFont(CTFontUIFontType t, CGFloat size, CFStringRef lang) {
    if (gFontInner || (!gFontName && gFontScale == 1.0) || size <= 0) return o_CTUIFont(t, size, lang);
    AAC_FONT_INNER_SCOPE;
    CGFloat ns = AACScaled(size);
    if (gFontName && o_CTWithName) {
        BOOL emph = (t == kCTFontUIFontEmphasizedSystem || t == kCTFontUIFontEmphasizedSystemDetail);
        CTFontRef f = o_CTWithName((__bridge CFStringRef)AACFontPSFor(emph ? 700 * 2 : 800), ns, NULL);
        if (f) return f;
    }
    return o_CTUIFont(t, ns, lang);
}

static void AACInstallCTFontHooks(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    void *p1 = dlsym(RTLD_DEFAULT, "CTFontCreateWithName");
    void *p2 = dlsym(RTLD_DEFAULT, "CTFontCreateWithFontDescriptor");
    void *p3 = dlsym(RTLD_DEFAULT, "CTFontCreateUIFontForLanguage");
    if (p1) MSHookFunction(p1, (void *)n_CTWithName, (void **)&o_CTWithName);
    if (p2) MSHookFunction(p2, (void *)n_CTWithDesc, (void **)&o_CTWithDesc);
    if (p3) MSHookFunction(p3, (void *)n_CTUIFont, (void **)&o_CTUIFont);
}

%group AACFacebook
%hook UIFont
+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)d size:(CGFloat)size {
    if (gFontInner || gFontScale == 1.0 || size <= 0) return %orig;
    AAC_FONT_INNER_SCOPE;
    return %orig(d, AACScaled(size));
}
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    AAC_FONT_INNER_SCOPE;
    CGFloat ns = AACScaled(size);
    UIFont *f = AACFontMakeW(ns, weight);
    return f ?: %orig(ns, weight);
}
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style compatibleWithTraitCollection:(UITraitCollection *)tc {
    if (gFontInner || (!gFontName && gFontScale == 1.0)) return %orig;
    AAC_FONT_INNER_SCOPE;
    UIFont *o = %orig;
    if (!o) return o;
    CGFloat ns = AACScaled(o.pointSize);
    UIFont *f = AACFontMakeR(ns, AACRankOfFont(o));
    if (f) return f;
    return ns != o.pointSize ? [o fontWithSize:ns] : o;
}
%end
%end

%hook UITextField
- (UITextAutocorrectionType)autocorrectionType {
    UITextAutocorrectionType o = %orig;
    return (o == UITextAutocorrectionTypeNo && AACSugEligible(self)) ? UITextAutocorrectionTypeYes : o;
}
- (UITextSpellCheckingType)spellCheckingType {
    UITextSpellCheckingType o = %orig;
    return (o == UITextSpellCheckingTypeNo && AACSugEligible(self)) ? UITextSpellCheckingTypeYes : o;
}
%end

%hook UITextView
- (UITextAutocorrectionType)autocorrectionType {
    UITextAutocorrectionType o = %orig;
    return (o == UITextAutocorrectionTypeNo && AACSugEligible(self)) ? UITextAutocorrectionTypeYes : o;
}
- (UITextSpellCheckingType)spellCheckingType {
    UITextSpellCheckingType o = %orig;
    return (o == UITextSpellCheckingTypeNo && AACSugEligible(self)) ? UITextSpellCheckingTypeYes : o;
}
%end

%group AACContents
%hook CALayer
- (void)setContents:(id)contents {
    if (gDepth > AAC_MAXDEPTH) { %orig; return; }
    AAC_DEPTH_SCOPE;
    if (gInContents) { %orig; return; }
    if (objc_getAssociatedObject(self, kContentsSrc)) objc_setAssociatedObject(self, kContentsSrc, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (objc_getAssociatedObject(self, kKbSrc))       objc_setAssociatedObject(self, kKbSrc, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (objc_getAssociatedObject(self, kKbBlue))      objc_setAssociatedObject(self, kKbBlue, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!contents || !gMaster || !gOn[AACIcon] || !OnMain() ||
        CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) { %orig; return; }

    CGImageRef cg = (__bridge CGImageRef)contents;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    CGSize s = self.bounds.size;
    BOOL notShape = ![self isKindOfClass:CAShapeLayer.class];
    BOOL skip = objc_getAssociatedObject(self, kImgView) || !notShape ||
                (self.masksToBounds && self.cornerRadius > 0) ||
                w < 8 || h < 8 || w > 192 || h > 192 ||
                s.width > 48 || s.height > 48 ||
                (double)MIN(w, h) / (double)MAX(w, h) < 0.6;
    BOOL monoOK = !skip && !InBackdropLayer(self) && CGImageIsBlackMono(cg) == 1;
    if (!monoOK) {
        BOOL kbSize = notShape && w >= 8 && h >= 8 && w <= 1600 && h <= 500 && s.width <= 800 && s.height <= 240;
        if (kbSize && !objc_getAssociatedObject(self, kImgView) && IsKeyboardLayer(self)) {
            CGImageRef k = KbRecolor(cg, self);
            if (k) {
                objc_setAssociatedObject(self, kKbSrc, contents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                %orig((__bridge id)k);
                FixDoubleTint(self);
                CGImageRelease(k);
                return;
            }
        }
        %orig;
        if (kbSize && !self.superlayer) {
            __weak CALayer *wl = self;
            dispatch_async(dispatch_get_main_queue(), ^{ KbLate(wl); });
        }
        return;
    }

    CGColorRef ic = IconShapeColor(self);
    CGImageRef t = CopyTintedCG(cg, ic);
    if (!t) { %orig; return; }
    objc_setAssociatedObject(self, kContentsSrc, contents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NoteTint(self, ic);
    %orig((__bridge id)t);
    FixDoubleTint(self);
    CGImageRelease(t);
    KillShadowUp(self, 2);
}
%end
%end

KEY(kKbBarView)
static NSHashTable *gDocks;
static __weak UIResponder *gGrabbed;

@interface UIResponder (AACGrab)
- (void)aac_grab:(id)sender;
@end
@implementation UIResponder (AACGrab)
- (void)aac_grab:(id)sender { gGrabbed = self; }
@end

static UIResponder *KbFirstResponder(void) {
    gGrabbed = nil;
    [UIApplication.sharedApplication sendAction:@selector(aac_grab:) to:nil from:nil forEvent:nil];
    return gGrabbed;
}

@interface AACKbActions : NSObject
+ (instancetype)shared;
- (void)tap:(UIButton *)b;
- (void)clip:(UIControl *)b;
@end

static void KbBarUpdateStatesSoon(void);
static void ClipToggle(int kind, UIWindow *kbWin);
static void ClipOutsideTouch(UIWindow *w, UIEvent *e);

static id KbObjSend(id t, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    if (t && [t respondsToSelector:s]) return ((id (*)(id, SEL))objc_msgSend)(t, s);
    return nil;
}

static void KbMoveCursor(int off) {
    UIResponder *fr = KbFirstResponder();
    if (![fr conformsToProtocol:@protocol(UITextInput)]) return;
    id<UITextInput> ti = (id<UITextInput>)fr;
    UITextRange *r = ti.selectedTextRange;
    if (!r) return;
    UITextPosition *t = r.isEmpty ? [ti positionFromPosition:r.start offset:off] : (off < 0 ? r.start : r.end);
    if (!t) return;
    ti.selectedTextRange = [ti textRangeFromPosition:t toPosition:t];
}

static void KbHideKeyboard(void) {
    UIResponder *fr = KbFirstResponder();
    if ([fr isKindOfClass:UIView.class]) [((UIView *)fr).window endEditing:YES];
    [fr resignFirstResponder];
}

static NSString *KbTextToCopy(UIResponder *fr, BOOL *hadSel) {
    *hadSel = NO;
    if (![fr conformsToProtocol:@protocol(UITextInput)]) return nil;
    id<UITextInput> ti = (id<UITextInput>)fr;
    NSString *str = nil;
    UITextRange *sel = ti.selectedTextRange;
    if (sel && !sel.isEmpty) {
        *hadSel = YES;
        str = [ti textInRange:sel];
    }
    if (!str.length) {
        UITextPosition *b = ti.beginningOfDocument, *e = ti.endOfDocument;
        if (b && e) {
            UITextRange *all = [ti textRangeFromPosition:b toPosition:e];
            if (all && !all.isEmpty) str = [ti textInRange:all];
        }
    }
    return str;
}

static void KbCopyAll(void) {
    UIApplication *app = UIApplication.sharedApplication;
    UIResponder *fr = KbFirstResponder();
    BOOL hadSel = NO;
    NSString *str = KbTextToCopy(fr, &hadSel);
    if (hadSel) {
        NSInteger cc = UIPasteboard.generalPasteboard.changeCount;
        BOOL ok = [app sendAction:@selector(copy:) to:nil from:nil forEvent:nil];
        if (ok && UIPasteboard.generalPasteboard.changeCount != cc) return;
    }
    if (str.length) {
        UIPasteboard.generalPasteboard.string = str;
        return;
    }
    if (![app sendAction:@selector(copy:) to:nil from:nil forEvent:nil]) {
        [app sendAction:@selector(selectAll:) to:nil from:nil forEvent:nil];
        [app sendAction:@selector(copy:) to:nil from:nil forEvent:nil];
    }
}

static __weak UIResponder *gUndoFr;
static NSMutableArray<NSString *> *gUndoPast;
static NSMutableArray<NSString *> *gUndoFuture;
static NSString *gUndoCur;
static CFAbsoluteTime gUndoLastChange, gUndoLastPush;
static BOOL gUndoApplying;

static BOOL KbIsSecure(UIResponder *fr) {
    SEL s = @selector(isSecureTextEntry);
    if (!fr || ![fr respondsToSelector:s]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(fr, s);
}

static NSString *KbDocText(UIResponder *fr) {
    if (!fr || KbIsSecure(fr)) return nil;
    @try {
        if ([fr isKindOfClass:UITextField.class]) {
            NSString *t = ((UITextField *)fr).text ?: @"";
            return t.length > 60000 ? nil : t;
        }
        if ([fr isKindOfClass:UITextView.class]) {
            UITextView *tv = (UITextView *)fr;
            if (tv.textStorage.length > 60000) return nil;
            return tv.text ?: @"";
        }
        if (![fr conformsToProtocol:@protocol(UITextInput)]) return nil;
        if ([NSStringFromClass(fr.class) hasPrefix:@"WK"]) return nil;
        id<UITextInput> ti = (id<UITextInput>)fr;
        UITextPosition *b = ti.beginningOfDocument, *e = ti.endOfDocument;
        if (!b || !e || [ti offsetFromPosition:b toPosition:e] > 60000) return nil;
        UITextRange *r = [ti textRangeFromPosition:b toPosition:e];
        return r ? ([ti textInRange:r] ?: @"") : nil;
    } @catch (__unused id x) {}
    return nil;
}

static void KbUndoReset(UIResponder *fr) {
    if (!gUndoPast) { gUndoPast = [NSMutableArray new]; gUndoFuture = [NSMutableArray new]; }
    [gUndoPast removeAllObjects];
    [gUndoFuture removeAllObjects];
    gUndoFr = fr;
    gUndoCur = KbDocText(fr);
    gUndoLastChange = 0;
    gUndoLastPush = 0;
}

static void KbUndoTrack(UIResponder *fr) {
    if (gUndoApplying || !fr) return;
    if (fr != gUndoFr) { KbUndoReset(fr); return; }
    NSString *t = KbDocText(fr);
    if (!t) return;
    if (!gUndoCur) { gUndoCur = t; return; }
    if ([t isEqualToString:gUndoCur]) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!gUndoPast.count || now - gUndoLastChange > 1.0 || now - gUndoLastPush > 4.0) {
        [gUndoPast addObject:gUndoCur];
        if (gUndoPast.count > 100) [gUndoPast removeObjectAtIndex:0];
        gUndoLastPush = now;
    }
    gUndoLastChange = now;
    [gUndoFuture removeAllObjects];
    gUndoCur = t;
}

static NSUndoManager *KbPrimaryUndo(UIResponder *fr) {
    id um = nil;
    @try {
        if (fr) um = fr.undoManager;
        if (![um isKindOfClass:NSUndoManager.class]) {
            id impl = KbObjSend((id)NSClassFromString(@"UIKeyboardImpl"), @"activeInstance");
            um = KbObjSend(KbObjSend(impl, @"privateInputDelegate"), @"undoManager");
        }
    } @catch (__unused id x) { um = nil; }
    return [um isKindOfClass:NSUndoManager.class] ? (NSUndoManager *)um : nil;
}

static BOOL KbCanUndoRedo(UIResponder *fr, BOOL redo) {
    if (!fr) return NO;
    NSUndoManager *um = KbPrimaryUndo(fr);
    @try {
        if (um && (redo ? um.canRedo : um.canUndo)) return YES;
    } @catch (__unused id x) {}
    if (fr == gUndoFr) return redo ? gUndoFuture.count > 0 : gUndoPast.count > 0;
    return NO;
}

static BOOL KbUndoApplyText(UIResponder *fr, NSString *target, NSUndoManager *um) {
    if (!target || ![fr conformsToProtocol:@protocol(UITextInput)]) return NO;
    NSString *cur = KbDocText(fr);
    if (!cur) return NO;
    if ([cur isEqualToString:target]) return YES;
    NSUInteger cl = cur.length, tl = target.length, mn = MIN(cl, tl), p = 0, s = 0;
    while (p < mn && [cur characterAtIndex:p] == [target characterAtIndex:p]) p++;
    while (s < mn - p && [cur characterAtIndex:cl - 1 - s] == [target characterAtIndex:tl - 1 - s]) s++;
    if (p < cl) p = MIN(p, [cur rangeOfComposedCharacterSequenceAtIndex:p].location);
    if (p < tl) p = MIN(p, [target rangeOfComposedCharacterSequenceAtIndex:p].location);
    NSUInteger ce = cl - s, te = tl - s;
    for (int k = 0; k < 4; k++) {
        NSUInteger d = 0;
        if (ce < cl) { NSRange r = [cur rangeOfComposedCharacterSequenceAtIndex:ce]; if (r.location < ce) d = NSMaxRange(r) - ce; }
        if (te < tl) { NSRange r = [target rangeOfComposedCharacterSequenceAtIndex:te]; if (r.location < te) d = MAX(d, NSMaxRange(r) - te); }
        if (!d) break;
        ce += d; te += d;
    }
    if (ce > cl || te > tl || p > ce || p > te) return NO;
    NSString *rep = [target substringWithRange:NSMakeRange(p, te - p)];
    id<UITextInput> ti = (id<UITextInput>)fr;
    UITextPosition *b = ti.beginningOfDocument;
    UITextPosition *ps = b ? [ti positionFromPosition:b offset:(NSInteger)p] : nil;
    UITextPosition *pe = b ? [ti positionFromPosition:b offset:(NSInteger)ce] : nil;
    UITextRange *rg = (ps && pe) ? [ti textRangeFromPosition:ps toPosition:pe] : nil;
    if (!rg) return NO;
    BOOL ok = YES;
    gUndoApplying = YES;
    if (um) [um disableUndoRegistration];
    @try { [ti replaceRange:rg withText:rep]; } @catch (__unused id x) { ok = NO; }
    if (um) [um enableUndoRegistration];
    gUndoApplying = NO;
    if (!ok) return NO;
    @try {
        UITextPosition *c = [ti positionFromPosition:ti.beginningOfDocument offset:(NSInteger)(p + rep.length)];
        if (c) ti.selectedTextRange = [ti textRangeFromPosition:c toPosition:c];
    } @catch (__unused id x) {}
    return YES;
}

static void KbUndoRedo(BOOL redo) {
    UIResponder *fr = KbFirstResponder();
    if (![fr conformsToProtocol:@protocol(UIKeyInput)]) fr = nil;
    KbUndoTrack(fr);
    NSUndoManager *um = KbPrimaryUndo(fr);
    NSString *before = KbDocText(fr);
    BOOL verifiable = [fr isKindOfClass:UITextView.class] || [fr isKindOfClass:UITextField.class];
    BOOL canSys = NO;
    @try { canSys = um && (redo ? um.canRedo : um.canUndo); } @catch (__unused id x) {}
    if (canSys) {
        BOOL ok = YES;
        gUndoApplying = YES;
        @try {
            if (redo) {
                if (um.groupingLevel > 0) [um endUndoGrouping];
                [um redo];
            } else {
                [um undo];
            }
        } @catch (__unused id x) { ok = NO; }
        gUndoApplying = NO;
        NSString *after = KbDocText(fr);
        BOOL changed = !before || !after || ![before isEqualToString:after];
        if (ok && (changed || !verifiable)) {
            if (fr && fr == gUndoFr && after) { gUndoCur = after; gUndoLastChange = 0; }
            return;
        }
    }
    if (!fr || fr != gUndoFr || !gUndoCur) return;
    NSMutableArray<NSString *> *from = redo ? gUndoFuture : gUndoPast;
    NSMutableArray<NSString *> *to = redo ? gUndoPast : gUndoFuture;
    if (!from.count) return;
    NSString *target = from.lastObject;
    NSString *cur = gUndoCur;
    if (KbUndoApplyText(fr, target, um)) {
        [from removeLastObject];
        [to addObject:cur];
        gUndoCur = target;
        gUndoLastChange = 0;
    }
}

@implementation AACKbActions
+ (instancetype)shared {
    static AACKbActions *a; static dispatch_once_t once;
    dispatch_once(&once, ^{ a = [AACKbActions new]; });
    return a;
}
- (void)tap:(UIButton *)b {
    @try {
        NSNumber *sc = objc_getAssociatedObject(b, kKbStyle);
        BOOL dim = sc && (sc.intValue & 3) == 1;
        UIApplication *app = UIApplication.sharedApplication;
        switch (b.tag) {
            case 0: KbUndoRedo(NO); break;
            case 1: KbUndoRedo(YES); break;
            case 2: [app sendAction:@selector(selectAll:) to:nil from:nil forEvent:nil]; break;
            case 3: KbCopyAll(); break;
            case 4: [app sendAction:@selector(cut:)   to:nil from:nil forEvent:nil]; break;
            case 5: {
                BOOL ok = [app sendAction:@selector(paste:) to:nil from:nil forEvent:nil];
                if (!ok) {
                    NSString *str = UIPasteboard.generalPasteboard.string;
                    UIResponder *fr = KbFirstResponder();
                    if (str.length && [fr conformsToProtocol:@protocol(UIKeyInput)]) [(id<UIKeyInput>)fr insertText:str];
                }
                break;
            }
            case 6: KbMoveCursor(-1); break;
            case 7: KbMoveCursor(1); break;
            case 8: KbHideKeyboard(); break;
            case 9:  [app sendAction:NSSelectorFromString(@"toggleBoldface:")  to:nil from:nil forEvent:nil]; break;
            case 10: [app sendAction:NSSelectorFromString(@"toggleItalics:")   to:nil from:nil forEvent:nil]; break;
            case 11: [app sendAction:NSSelectorFromString(@"toggleUnderline:") to:nil from:nil forEvent:nil]; break;
        }
        if (!dim) [[UIImpactFeedbackGenerator new] impactOccurred];
    } @catch (__unused id x) {}
    KbBarUpdateStatesSoon();
}
- (void)clip:(UIControl *)b {
    @try {
        [[UIImpactFeedbackGenerator new] impactOccurred];
        ClipToggle(b.tag == 21 ? 2 : 1, b.window);
    } @catch (__unused id x) {}
}
@end

static UIColor *KbStateColor(int st, BOOL dk, UITraitCollection *tc) {
    if (st == 2) {
        UIColor *a = gColor[0] ? [gColor[0] resolvedColorWithTraitCollection:tc] : nil;
        return a ?: UIColor.systemOrangeColor;
    }
    if (st == 1) return [UIColor colorWithWhite:(dk ? 1.0 : 0.0) alpha:(dk ? 0.30 : 0.26)];
    if (st == 3) return [UIColor colorWithWhite:(dk ? 0.90 : 0.30) alpha:1.0];
    return [UIColor colorWithWhite:(dk ? 1.0 : 0.0) alpha:1.0];
}

static void KbStyleButton(UIButton *b, int st) {
    if (!b) return;
    UITraitCollection *tc = b.traitCollection;
    BOOL dk = tc.userInterfaceStyle == UIUserInterfaceStyleDark;
    int code = (st & 3) | (dk ? 4 : 0) | (gVersion << 3);
    NSNumber *old = objc_getAssociatedObject(b, kKbStyle);
    if (old && old.intValue == code) return;
    objc_setAssociatedObject(b, kKbStyle, @(code), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIColor *c = KbStateColor(st, dk, tc);
    UIImage *base = objc_getAssociatedObject(b, kKbBase);
    if (base) {
        gTintBypass = YES;
        UIImage *im = [base imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
        gTintBypass = NO;
        if (im) {
            objc_setAssociatedObject(im, kNoTouch, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(im, kKbImg, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [b setImage:im forState:UIControlStateNormal];
        }
    } else {
        [b setTitleColor:c forState:UIControlStateNormal];
    }
}

static UIButton *KbMakeButton(NSInteger tag, NSString *title, NSString *symbol) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.tag = tag;
    if (symbol) {
        UIImage *im = [UIImage systemImageNamed:symbol];
        if (im) {
            [b setImage:im forState:UIControlStateNormal];
            objc_setAssociatedObject(b, kKbBase, [im imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        else [b setTitle:title forState:UIControlStateNormal];
    } else {
        [b setTitle:title forState:UIControlStateNormal];
    }
    b.titleLabel.font = [UIFont systemFontOfSize:14];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.6;
    b.tintColor = UIColor.labelColor;
    [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    b.backgroundColor = UIColor.clearColor;
    [b addTarget:[AACKbActions shared] action:@selector(tap:) forControlEvents:UIControlEventTouchDown];
    KbStyleButton(b, 0);
    return b;
}

static UIStackView *KbMakeBar(void) {
    NSArray *items = @[ KbMakeButton(0, AACL(@"Hoàn tác"),  @"arrow.uturn.backward"),
                        KbMakeButton(1, AACL(@"Làm lại"),   @"arrow.uturn.forward"),
                        KbMakeButton(3, AACL(@"Sao chép"),  @"doc.on.doc"),
                        KbMakeButton(4, AACL(@"Cắt"),       @"scissors"),
                        KbMakeButton(5, AACL(@"Dán"),       @"doc.on.clipboard"),
                        KbMakeButton(8, AACL(@"Ẩn phím"),   @"keyboard.chevron.compact.down") ];
    UIStackView *sv = [[UIStackView alloc] initWithArrangedSubviews:items];
    sv.axis = UILayoutConstraintAxisHorizontal;
    sv.distribution = UIStackViewDistributionFillEqually;
    sv.alignment = UIStackViewAlignmentFill;
    sv.spacing = 0;
    return sv;
}

static void KbCollectItems(UIView *root, UIView *dock, NSArray *skips, int depth, NSMutableArray *out) {
    if (depth > 6) return;
    for (UIView *v in root.subviews) {
        if ([skips indexOfObjectIdenticalTo:v] != NSNotFound || v.hidden || v.alpha < 0.05) continue;
        CGRect f = [dock convertRect:v.bounds fromView:v];
        BOOL small = f.size.width >= 14 && f.size.width <= 110 && f.size.height >= 14 && f.size.height <= 110;
        NSString *cn = NSStringFromClass(v.class);
        BOOL img = [v isKindOfClass:UIImageView.class];
        BOOL kind = img || [v isKindOfClass:UIControl.class] ||
                    [cn containsString:@"Button"] || [cn containsString:@"DockItem"] || [cn containsString:@"Globe"];
        if (small && kind) [out addObject:@{ @"r": [NSValue valueWithCGRect:f], @"img": @(img), @"v": v }];
        KbCollectItems(v, dock, skips, depth + 1, out);
    }
}

static NSArray *KbDockSkips(UIView *dock) {
    NSMutableArray *a = [NSMutableArray new];
    id o;
    if ((o = objc_getAssociatedObject(dock, kKbBarView))) [a addObject:o];
    if ((o = objc_getAssociatedObject(dock, kKbClipBtn))) [a addObject:o];
    if ((o = objc_getAssociatedObject(dock, kKbLogBtn)))  [a addObject:o];
    return a;
}

@interface AACDockIcon : UIControl
@property (nonatomic, strong) UIImageView *iv;
@property (nonatomic, copy) NSString *sym;
@property (nonatomic, copy) NSString *symAlt;
@property (nonatomic, assign) CGSize glyph;
@property (nonatomic, assign) NSInteger styleCode;
@end
@implementation AACDockIcon
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _iv = [UIImageView new];
        _iv.contentMode = UIViewContentModeScaleAspectFit;
        _iv.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        [self addSubview:_iv];
    }
    return self;
}
- (void)setHighlighted:(BOOL)h {
    [super setHighlighted:h];
    self.iv.alpha = h ? 0.35 : 1.0;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize g = self.glyph, b = self.bounds.size;
    self.iv.frame = CGRectMake((b.width - g.width) / 2.0, (b.height - g.height) / 2.0, g.width, g.height);
}
@end

static AACDockIcon *KbMakeDockIcon(NSInteger tag, NSString *sym, NSString *alt, NSString *label) {
    AACDockIcon *ic = [[AACDockIcon alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    ic.tag = tag;
    ic.sym = sym;
    ic.symAlt = alt;
    ic.styleCode = -1;
    ic.accessibilityLabel = label;
    ic.isAccessibilityElement = YES;
    ic.accessibilityTraits = UIAccessibilityTraitButton;
    [ic addTarget:[AACKbActions shared] action:@selector(clip:) forControlEvents:UIControlEventTouchDown];
    return ic;
}

static void KbDockIconRender(AACDockIcon *ic, UIImage *globe, CGSize glyph) {
    UITraitCollection *tc = ic.traitCollection;
    BOOL dk = tc.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIImageSymbolConfiguration *cfg = (globe.isSymbolImage && globe.symbolConfiguration) ? globe.symbolConfiguration : nil;
    BOOL acc = gMaster && gOn[AACIcon] && gColor[AACIcon];
    NSInteger code = (dk ? 1 : 0) | (cfg ? 2 : 0) | (acc ? 4 : 0) | ((NSInteger)lround(glyph.height * 4) << 3) |
                     ((NSInteger)lround(glyph.width * 4) << 13) | ((NSInteger)gVersion << 23);
    if (ic.iv.image && ic.styleCode == code) return;
    ic.styleCode = code;
    if (!cfg) cfg = [UIImageSymbolConfiguration configurationWithPointSize:MAX(14.0, glyph.height * 0.85) weight:UIImageSymbolWeightRegular];
    UIImage *im = [UIImage systemImageNamed:ic.sym withConfiguration:cfg] ?: [UIImage systemImageNamed:ic.symAlt withConfiguration:cfg];
    if (!im) return;
    gTintBypass = YES;
    UIColor *col = acc ? KbStateColor(2, dk, tc) : KbStateColor(3, dk, tc);
    UIImage *o = [[im imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] imageWithTintColor:col
                                                                                     renderingMode:UIImageRenderingModeAlwaysOriginal];
    gTintBypass = NO;
    if (!o) return;
    objc_setAssociatedObject(o, kNoTouch, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(o, kKbImg, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ic.iv.image = o;
}

static CGFloat KbClipPlace(UIView *dock) {
    AACDockIcon *ky = objc_getAssociatedObject(dock, kKbClipBtn);
    AACDockIcon *cl = objc_getAssociatedObject(dock, kKbLogBtn);
    if (gClipOn && gCopyLogOn) gCopyLogOn = NO;
    if (!gClipOn && ky) { [ky removeFromSuperview]; objc_setAssociatedObject(dock, kKbClipBtn, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); ky = nil; }
    if (!gCopyLogOn && cl) { [cl removeFromSuperview]; objc_setAssociatedObject(dock, kKbLogBtn, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); cl = nil; }
    if (!gClipOn && !gCopyLogOn) return CGFLOAT_MAX;
    if (gClipOn && !ky) {
        ky = KbMakeDockIcon(20, @"list.clipboard", @"doc.on.clipboard", AACL(@"Kayoko — lịch sử bảng tạm"));
        objc_setAssociatedObject(dock, kKbClipBtn, ky, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (gCopyLogOn && !cl) {
        cl = KbMakeDockIcon(21, @"list.clipboard.fill", @"doc.on.clipboard.fill", AACL(@"CopyLog — thẻ bảng tạm"));
        objc_setAssociatedObject(dock, kKbLogBtn, cl, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<AACDockIcon *> *order = [NSMutableArray new];
    if (ky) [order addObject:ky];
    if (cl) [order addObject:cl];
    for (AACDockIcon *ic in order) if (ic.superview != dock) [dock addSubview:ic];
    CGRect b = dock.bounds;
    if (b.size.height < 20.0 || b.size.width < 200.0) { for (AACDockIcon *ic in order) ic.hidden = YES; return CGFLOAT_MAX; }

    NSMutableArray *items = [NSMutableArray new];
    KbCollectItems(dock, dock, KbDockSkips(dock), 0, items);
    CGFloat gx = CGFLOAT_MAX, gy = b.size.height / 2.0, gArea = CGFLOAT_MAX, rmin = CGFLOAT_MAX;
    CGRect gRect = CGRectZero;
    UIView *gView = nil;
    BOOL gImg = NO;
    for (NSDictionary *it in items) {
        CGRect f = [it[@"r"] CGRectValue];
        BOOL img = [it[@"img"] boolValue];
        CGFloat mx = CGRectGetMidX(f), area = f.size.width * f.size.height;
        if (mx >= b.size.width / 2.0) { rmin = MIN(rmin, CGRectGetMinX(f)); continue; }
        BOOL farther = mx > gx + 6.0;
        BOOL nearer  = mx < gx - 6.0;
        BOOL better  = nearer || (!farther && ((img && !gImg) || (img == gImg && area < gArea)));
        if (gx == CGFLOAT_MAX || better) { gx = mx; gy = CGRectGetMidY(f); gArea = area; gImg = img; gRect = f; gView = it[@"v"]; }
    }
    CGSize glyph = CGSizeMake(24, 24);
    if (gImg && gRect.size.width >= 12 && gRect.size.height >= 12)
        glyph = CGSizeMake(MIN(36.0, gRect.size.width), MIN(36.0, gRect.size.height));
    else if (gx < CGFLOAT_MAX) {
        CGFloat d = MAX(18.0, MIN(28.0, MIN(gRect.size.width, gRect.size.height) * 0.55));
        glyph = CGSizeMake(d, d);
    }
    UIImage *globe = [gView isKindOfClass:UIImageView.class] ? ((UIImageView *)gView).image : nil;
    CGFloat hit = MAX(44.0, glyph.height + 16.0);
    CGFloat cx = gx < CGFLOAT_MAX ? b.size.width - gx : b.size.width - 16.0 - hit / 2.0;
    if (rmin < CGFLOAT_MAX && rmin < cx + hit / 2.0) cx = rmin - 4.0 - hit / 2.0;
    CGFloat step = MAX(hit, glyph.width + 28.0);
    CGFloat minX = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < order.count; i++) {
        AACDockIcon *ic = order[i];
        CGFloat x = cx - step * (CGFloat)i;
        if (x - hit / 2.0 < b.size.width / 2.0) { ic.hidden = YES; continue; }
        ic.hidden = NO;
        ic.frame = CGRectMake(x - hit / 2.0, gy - hit / 2.0, hit, hit);
        ic.glyph = glyph;
        [ic setNeedsLayout];
        KbDockIconRender(ic, globe, glyph);
        [dock bringSubviewToFront:ic];
        minX = MIN(minX, CGRectGetMinX(ic.frame));
    }
    return minX;
}

static void KbBarPlace(UIView *dock, CGFloat clipMinX) {
    UIStackView *bar = objc_getAssociatedObject(dock, kKbBarView);
    if (!gKbBarOn) {
        if (bar) { [bar removeFromSuperview]; objc_setAssociatedObject(dock, kKbBarView, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return;
    }
    if (!bar) {
        bar = KbMakeBar();
        objc_setAssociatedObject(dock, kKbBarView, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        KbBarUpdateStatesSoon();
    }
    if (bar.superview != dock) [dock addSubview:bar];
    CGRect b = dock.bounds;
    if (b.size.height < 20.0) { bar.hidden = YES; return; }

    NSMutableArray *items = [NSMutableArray new];
    KbCollectItems(dock, dock, KbDockSkips(dock), 0, items);
    CGFloat cy = b.size.height / 2.0, left = 64.0, right = b.size.width - 12.0;
    CGFloat bestX = CGFLOAT_MAX, bestArea = CGFLOAT_MAX, rmin = CGFLOAT_MAX;
    BOOL bestImg = NO;
    for (NSDictionary *it in items) {
        CGRect f = [it[@"r"] CGRectValue];
        BOOL img = [it[@"img"] boolValue];
        CGFloat mx = CGRectGetMidX(f), area = f.size.width * f.size.height;
        if (mx >= b.size.width / 2.0) { rmin = MIN(rmin, CGRectGetMinX(f)); continue; }
        BOOL farther = mx > bestX + 6.0;
        BOOL nearer  = mx < bestX - 6.0;
        BOOL better  = nearer || (!farther && ((img && !bestImg) || (img == bestImg && area < bestArea)));
        if (bestX == CGFLOAT_MAX || better) {
            bestX = mx; bestArea = area; bestImg = img;
            cy = CGRectGetMidY(f);
            left = CGRectGetMaxX(f) + 8.0;
        }
    }
    if (rmin < CGFLOAT_MAX) right = rmin - 8.0;
    if (clipMinX < CGFLOAT_MAX) right = MIN(right, clipMinX - 6.0);
    CGFloat w = MIN(right - left, 340.0);
    if (w < 150.0) { bar.hidden = YES; return; }
    bar.hidden = NO;
    CGFloat h = 34.0;
    CGFloat cx = (left + right) / 2.0;
    bar.frame = CGRectMake(cx - w / 2.0, cy - h / 2.0, w, h);
    [dock bringSubviewToFront:bar];
}

KEY(kKbTopL) KEY(kKbTopR) KEY(kKbTopOrig) KEY(kKbTopTry)
static NSHashTable *gTops;
static BOOL gTopHooked;
static void (*orig_topLayout)(id, SEL);

static UIImage *KbCenteredSymbol(NSString *name, CGFloat pt) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightRegular];
    UIImage *img = [UIImage systemImageNamed:name withConfiguration:cfg];
    if (!img || !img.CGImage) return img;
    CGFloat scale = UIScreen.mainScreen.scale;
    size_t w = (size_t)ceil(img.size.width * scale), h = (size_t)ceil(img.size.height * scale);
    if (w == 0 || h == 0) return img;
    uint8_t *buf = calloc(w * h, 1);
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!ctx) { free(buf); return img; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img.CGImage);
    size_t minX = w, maxX = 0, minY = h, maxY = 0;
    for (size_t y = 0; y < h; y++)
        for (size_t x = 0; x < w; x++)
            if (buf[y * w + x] > 20) {
                if (x < minX) minX = x; if (x > maxX) maxX = x;
                if (y < minY) minY = y; if (y > maxY) maxY = y;
            }
    CGContextRelease(ctx); free(buf);
    if (maxX < minX || maxY < minY) return img;
    CGFloat cx = ((CGFloat)(minX + maxX + 1) / 2.0) / scale;
    CGFloat cy = ((CGFloat)(minY + maxY + 1) / 2.0) / scale;
    CGFloat S = ceil(pt * 1.8);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = scale; fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:fmt];
    UIImage *out = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [[img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] drawAtPoint:CGPointMake(S / 2.0 - cx, S / 2.0 - cy)];
    }];
    return [out imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIStackView *KbMakeGroup(NSArray<NSNumber *> *tags) {
    NSMutableArray *bs = [NSMutableArray new];
    for (NSNumber *n in tags) {
        switch (n.integerValue) {
            case 0:  [bs addObject:KbMakeButton(0,  AACL(@"Hoàn tác"), @"arrow.uturn.backward")]; break;
            case 1:  [bs addObject:KbMakeButton(1,  AACL(@"Làm lại"),  @"arrow.uturn.forward")]; break;
            case 5:  [bs addObject:KbMakeButton(5,  AACL(@"Dán"),      @"doc.on.clipboard")]; break;
            case 9:  [bs addObject:KbMakeButton(9,  @"B",        @"bold")]; break;
            case 10: [bs addObject:KbMakeButton(10, @"I",        @"italic")]; break;
            case 11: [bs addObject:KbMakeButton(11, @"U",        @"underline")]; break;
        }
    }
    NSDictionary *syms = @{ @0: @"arrow.uturn.backward", @1: @"arrow.uturn.forward", @5: @"doc.on.clipboard",
                            @9: @"bold", @10: @"italic", @11: @"underline" };
    for (UIButton *b in bs) {
        UIImage *ci = KbCenteredSymbol(syms[@(b.tag)], 20);
        if (ci) {
            [b setImage:ci forState:UIControlStateNormal];
            b.imageView.contentMode = UIViewContentModeCenter;
            objc_setAssociatedObject(b, kKbBase, ci, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(b, kKbStyle, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            KbStyleButton(b, 0);
        }
    }
    UIStackView *sv = [[UIStackView alloc] initWithArrangedSubviews:bs];
    sv.axis = UILayoutConstraintAxisHorizontal;
    sv.distribution = UIStackViewDistributionFillEqually;
    sv.alignment = UIStackViewAlignmentFill;
    sv.spacing = 0;
    return sv;
}

static void KbLabelMids(UIView *root, UIView *P, UIView *skipA, UIView *skipB, int depth, CGFloat *sum, int *cnt) {
    if (depth > 7) return;
    for (UIView *v in root.subviews) {
        if (v == skipA || v == skipB || v.hidden || v.alpha < 0.05) continue;
        if ([v isKindOfClass:UILabel.class] && ((UILabel *)v).text.length) {
            CGRect f = [P convertRect:v.bounds fromView:v];
            *sum += CGRectGetMidY(f); (*cnt)++;
        }
        KbLabelMids(v, P, skipA, skipB, depth + 1, sum, cnt);
    }
}

static void KbTextLayerMids(CALayer *root, CALayer *P, CALayer *skipA, CALayer *skipB, int depth, CGFloat *sum, int *cnt) {
    if (depth > 8) return;
    for (CALayer *l in root.sublayers) {
        if (l == skipA || l == skipB || l.hidden || l.opacity < 0.05) continue;
        if ([l isKindOfClass:CATextLayer.class] && ((CATextLayer *)l).string) {
            CGRect f = [P convertRect:l.bounds fromLayer:l];
            *sum += CGRectGetMidY(f); (*cnt)++;
        }
        KbTextLayerMids(l, P, skipA, skipB, depth + 1, sum, cnt);
    }
}

static void KbSeparatorMids(UIView *root, UIView *P, UIView *skipA, UIView *skipB, int depth, CGFloat *sum, int *cnt) {
    if (depth > 7) return;
    for (UIView *v in root.subviews) {
        if (v == skipA || v == skipB || v.hidden || v.alpha < 0.05) continue;
        CGRect f = [P convertRect:v.bounds fromView:v];
        if (f.size.width > 0 && f.size.width <= 2.5 && f.size.height >= 12 && f.size.height <= 45) {
            *sum += CGRectGetMidY(f); (*cnt)++;
            continue;
        }
        KbSeparatorMids(v, P, skipA, skipB, depth + 1, sum, cnt);
    }
}

static void KbSeparatorLayerMids(CALayer *root, CALayer *P, CALayer *skipA, CALayer *skipB, int depth, CGFloat *sum, int *cnt) {
    if (depth > 8) return;
    for (CALayer *l in root.sublayers) {
        if (l == skipA || l == skipB || l.hidden || l.opacity < 0.05) continue;
        CGRect f = [P convertRect:l.bounds fromLayer:l];
        if (f.size.width > 0 && f.size.width <= 2.5 && f.size.height >= 12 && f.size.height <= 45) {
            *sum += CGRectGetMidY(f); (*cnt)++;
            continue;
        }
        KbSeparatorLayerMids(l, P, skipA, skipB, depth + 1, sum, cnt);
    }
}

static void KbTopPlace(UIView *P) {
    UIStackView *L = objc_getAssociatedObject(P, kKbTopL);
    UIStackView *R = objc_getAssociatedObject(P, kKbTopR);
    BOOL on = gKbBarOn && gKbTopOn;
    if (!on) {
        if (L || R) {
            [L removeFromSuperview]; [R removeFromSuperview];
            objc_setAssociatedObject(P, kKbTopL, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(P, kKbTopR, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            for (UIView *sv in P.subviews) {
                NSValue *o = objc_getAssociatedObject(sv, kKbTopOrig);
                if (o) { sv.frame = o.CGRectValue; objc_setAssociatedObject(sv, kKbTopOrig, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            }
            [P setNeedsLayout];
        }
        return;
    }
    if (!L) { L = KbMakeGroup(@[@0, @1, @5]);    objc_setAssociatedObject(P, kKbTopL, L, OBJC_ASSOCIATION_RETAIN_NONATOMIC); KbBarUpdateStatesSoon(); }
    if (!R) { R = KbMakeGroup(@[@9, @10, @11]);  objc_setAssociatedObject(P, kKbTopR, R, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (L.superview != P) [P addSubview:L];
    if (R.superview != P) [P addSubview:R];
    CGRect pb = P.bounds;
    CGFloat bw = 36.0, gw = bw * 3.0, h = MIN(pb.size.height, 36.0);
    CGFloat sum = 0; int cnt = 0;
    KbSeparatorMids(P, P, L, R, 0, &sum, &cnt);
    if (!cnt) KbSeparatorLayerMids(P.layer, P.layer, L.layer, R.layer, 0, &sum, &cnt);
    if (!cnt) KbLabelMids(P, P, L, R, 0, &sum, &cnt);
    if (!cnt) KbTextLayerMids(P.layer, P.layer, L.layer, R.layer, 0, &sum, &cnt);
    CGFloat cy = pb.size.height / 2.0;
    if (cnt) cy = sum / cnt;
    else {
        for (UIView *sv in P.subviews) {
            if (sv == L || sv == R || sv.hidden) continue;
            NSValue *o = objc_getAssociatedObject(sv, kKbTopOrig);
            CGRect f = o ? o.CGRectValue : sv.frame;
            if (f.size.width >= pb.size.width * 0.8 && f.size.height >= 20) { cy = CGRectGetMidY(f) + 3.0; break; }
        }
    }
    static const CGFloat kTopNudge = 0.0;
    CGFloat cc = cy - kTopNudge;
    h = MAX(24.0, MIN(h, 2.0 * cc));
    CGFloat y = cc - h / 2.0;
    L.frame = CGRectMake(6.0, y, gw, h);
    R.frame = CGRectMake(pb.size.width - gw - 6.0, y, gw, h);
    CGFloat inset = gw + 10.0;
    for (UIView *sv in P.subviews) {
        if (sv == L || sv == R || sv.hidden) continue;
        if (sv.frame.size.width >= pb.size.width * 0.8) {
            if (!objc_getAssociatedObject(sv, kKbTopOrig))
                objc_setAssociatedObject(sv, kKbTopOrig, [NSValue valueWithCGRect:sv.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            sv.frame = CGRectMake(inset, sv.frame.origin.y, pb.size.width - 2 * inset, sv.frame.size.height);
        }
    }
    [P bringSubviewToFront:L]; [P bringSubviewToFront:R];
    L.userInteractionEnabled = YES; R.userInteractionEnabled = YES;
    int up = 0;
    for (UIView *a = P; a && up < 8; a = a.superview, up++) a.userInteractionEnabled = YES;
}

static UIView *(*orig_topHit)(id, SEL, CGPoint, UIEvent *);
static UIView *new_topHit(id self, SEL _cmd, CGPoint pt, UIEvent *ev) {
    @try {
        UIView *P = (UIView *)self;
        const void *keys[2] = { kKbTopL, kKbTopR };
        for (int i = 0; i < 2; i++) {
            UIStackView *g = objc_getAssociatedObject(P, keys[i]);
            if (g && g.superview == P && !g.hidden && CGRectContainsPoint(g.frame, pt)) {
                UIView *h = [g hitTest:[g convertPoint:pt fromView:P] withEvent:ev];
                if (h) return h;
            }
        }
    } @catch (__unused id x) {}
    return orig_topHit ? orig_topHit(self, _cmd, pt, ev) : nil;
}

static void new_topLayout(id self, SEL _cmd) {
    if (orig_topLayout) orig_topLayout(self, _cmd);
    @try { KbTopPlace((UIView *)self); } @catch (__unused id x) {}
}

static UIView *KbFindPrediction(UIView *v, UIView *dock, int depth) {
    if (depth > 8) return nil;
    for (UIView *c in v.subviews) {
        NSString *cn = NSStringFromClass(c.class);
        if ([cn containsString:@"Prediction"] && ![cn containsString:@"Controller"] &&
            c.bounds.size.width >= dock.bounds.size.width * 0.6 && c.bounds.size.height >= 20 && c.bounds.size.height <= 90) return c;
        UIView *r = KbFindPrediction(c, dock, depth + 1);
        if (r) return r;
    }
    return nil;
}

static UIView *KbFindTop(UIView *dock) {
    UIView *a = dock.superview;
    for (int i = 0; a && i < 8; i++, a = a.superview) {
        UIView *p = KbFindPrediction(a, dock, 0);
        if (p) return p;
    }
    return nil;
}

static void KbBarRefreshAll(void) {
    for (UIView *d in [gDocks allObjects]) [d setNeedsLayout];
    for (UIView *t in [gTops allObjects]) { KbTopPlace(t); [t setNeedsLayout]; }
}

static void (*orig_dockLayout)(id, SEL);
static void new_dockLayout(id self, SEL _cmd) {
    if (orig_dockLayout) orig_dockLayout(self, _cmd);
    @try {
        UIView *dock = (UIView *)self;
        if (!gDocks) gDocks = [NSHashTable weakObjectsHashTable];
        [gDocks addObject:dock];
        CGFloat clipX = KbClipPlace(dock);
        if (gKbBarOn && gKbTopOn) {
            UIView *P = KbFindTop(dock);
            if (P) {
                UIStackView *old = objc_getAssociatedObject(dock, kKbBarView);
                if (old) { [old removeFromSuperview]; objc_setAssociatedObject(dock, kKbBarView, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
                if (!gTops) gTops = [NSHashTable weakObjectsHashTable];
                [gTops addObject:P];
                if (!gTopHooked && P.class != UIView.class) {
                    gTopHooked = YES;
                    MSHookMessageEx(P.class, @selector(layoutSubviews), (IMP)new_topLayout, (IMP *)&orig_topLayout);
                    MSHookMessageEx(P.class, @selector(hitTest:withEvent:), (IMP)new_topHit, (IMP *)&orig_topHit);
                }
                KbTopPlace(P);
                return;
            }
            NSNumber *tr = objc_getAssociatedObject(dock, kKbTopTry);
            if (tr.intValue < 4) {
                objc_setAssociatedObject(dock, kKbTopTry, @(tr.intValue + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                __weak UIView *wd = dock;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [wd setNeedsLayout]; });
            }
        }
        KbBarPlace(dock, clipX);
    } @catch (__unused id x) {}
}

static void (*orig_winSend)(id, SEL, UIEvent *);
static __weak UITouch *gSwallow;
static CFAbsoluteTime gLastTouch;

static UIButton *KbTopButtonAt(UITouch *t) {
    if (!(gKbBarOn && gKbTopOn) || !t.window) return nil;
    const void *keys[2] = { kKbTopL, kKbTopR };
    for (UIView *P in [gTops allObjects]) {
        if (P.window != t.window || P.hidden) continue;
        for (int i = 0; i < 2; i++) {
            UIStackView *g = objc_getAssociatedObject(P, keys[i]);
            if (!g || g.hidden || g.superview != P) continue;
            CGPoint pt = [t locationInView:g];
            if (![g pointInside:pt withEvent:nil]) continue;
            for (UIView *b in g.arrangedSubviews)
                if ([b isKindOfClass:UIButton.class] && CGRectContainsPoint(b.frame, pt)) return (UIButton *)b;
        }
    }
    return nil;
}

static void new_winSend(id self, SEL _cmd, UIEvent *event) {
    @try { if (gTouchOn) AACTouchHandle((UIWindow *)self, event); } @catch (__unused id x) {}
    @try {
        if (event.type == UIEventTypeTouches || event.type == UIEventTypePresses) gLastTouch = CFAbsoluteTimeGetCurrent();
        if (event.type == UIEventTypeTouches) ClipOutsideTouch((UIWindow *)self, event);
        if (event.type == UIEventTypeTouches && gTops.count > 0) {
            NSSet *ts = event.allTouches;
            if (ts.count == 1) {
                UITouch *t = ts.anyObject;
                if (t == gSwallow) {
                    if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled) gSwallow = nil;
                    return;
                }
                if (t.phase == UITouchPhaseBegan) {
                    UIButton *b = KbTopButtonAt(t);
                    if (b) { gSwallow = t; [[AACKbActions shared] tap:b]; return; }
                }
            }
        }
    } @catch (__unused id x) {}
    if (orig_winSend) orig_winSend(self, _cmd, event);
}

static void InstallDockBar(void) {
    MSHookMessageEx(UIWindow.class, @selector(sendEvent:), (IMP)new_winSend, (IMP *)&orig_winSend);
    Class c = NSClassFromString(@"UIKeyboardDockView");
    if (!c) {
        unsigned int n = 0;
        Class *list = objc_copyClassList(&n);
        for (unsigned int i = 0; i < n; i++) {
            const char *nm = class_getName(list[i]);
            if (nm && strstr(nm, "KeyboardDock") && class_getSuperclass(list[i]) &&
                [list[i] isSubclassOfClass:UIView.class] && (!c || strlen(nm) < strlen(class_getName(c)))) c = list[i];
        }
        free(list);
    }
    if (!c) return;
    MSHookMessageEx(c, @selector(layoutSubviews), (IMP)new_dockLayout, (IMP *)&orig_dockLayout);
}

static BOOL gPbHas;
static CGRect gKbEnd;
static CFAbsoluteTime gPbChecked;
static NSTimer *gKbTimer;
static BOOL gKbUpdPending;

static void KbPbRefresh(BOOL force) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!force && now - gPbChecked < 2.0) return;
    gPbChecked = now;
    @try {
        UIPasteboard *pb = UIPasteboard.generalPasteboard;
        gPbHas = pb.hasStrings || pb.hasImages || pb.hasURLs;
    } @catch (__unused id x) {}
}

static BOOL KbAttrsHas(NSDictionary *a, NSInteger tag) {
    if (![a isKindOfClass:NSDictionary.class]) return NO;
    if (tag == 11) {
        id u = a[NSUnderlineStyleAttributeName];
        return [u respondsToSelector:@selector(integerValue)] && [u integerValue] != 0;
    }
    UIFont *f = a[NSFontAttributeName];
    if (![f isKindOfClass:UIFont.class]) return NO;
    UIFontDescriptorSymbolicTraits tr = f.fontDescriptor.symbolicTraits;
    return (tr & (tag == 9 ? UIFontDescriptorTraitBold : UIFontDescriptorTraitItalic)) != 0;
}

static BOOL KbFmtOn(UIResponder *fr, NSInteger tag) {
    NSAttributedString *as = nil;
    NSDictionary *typing = nil;
    NSRange sel = NSMakeRange(NSNotFound, 0);
    if ([fr isKindOfClass:UITextView.class]) {
        UITextView *tv = (UITextView *)fr;
        if (!tv.allowsEditingTextAttributes) return NO;
        as = tv.attributedText;
        typing = tv.typingAttributes;
        sel = tv.selectedRange;
    } else if ([fr isKindOfClass:UITextField.class]) {
        UITextField *tf = (UITextField *)fr;
        if (!tf.allowsEditingTextAttributes) return NO;
        as = tf.attributedText;
        typing = tf.typingAttributes;
        UITextRange *r = tf.selectedTextRange;
        if (r) {
            NSInteger a = [tf offsetFromPosition:tf.beginningOfDocument toPosition:r.start];
            NSInteger n = [tf offsetFromPosition:r.start toPosition:r.end];
            if (a >= 0 && n >= 0) sel = NSMakeRange((NSUInteger)a, (NSUInteger)n);
        }
    } else {
        return NO;
    }
    if (as && sel.location != NSNotFound && sel.length > 0 && NSMaxRange(sel) <= as.length) {
        __block BOOL all = YES;
        [as enumerateAttributesInRange:sel options:0 usingBlock:^(NSDictionary *attrs, NSRange r, BOOL *stop) {
            if (!KbAttrsHas(attrs, tag)) { all = NO; *stop = YES; }
        }];
        return all;
    }
    return KbAttrsHas(typing, tag);
}

static int KbFmtState(UIResponder *fr, NSInteger tag) {
    if (!fr) return 1;
    if (KbFmtOn(fr, tag)) return 2;
    SEL s = NSSelectorFromString(tag == 9 ? @"toggleBoldface:" : (tag == 10 ? @"toggleItalics:" : @"toggleUnderline:"));
    BOOL can = NO;
    @try { can = [fr targetForAction:s withSender:nil] != nil; } @catch (__unused id x) {}
    return can ? 0 : 1;
}

static void KbTimerStop(void) {
    [gKbTimer invalidate];
    gKbTimer = nil;
}

static void KbBarUpdateStates(void);
static void KbTimerStart(void) {
    if (gKbTimer || !gKbBarOn) return;
    gKbTimer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        KbPbRefresh(NO);
        KbBarUpdateStates();
    }];
    [NSRunLoop.mainRunLoop addTimer:gKbTimer forMode:NSRunLoopCommonModes];
}

static void KbBarUpdateStates(void) {
    if (!OnMain()) return;
    if (!gKbBarOn || CGRectIsEmpty(gKbEnd)) { KbTimerStop(); return; }
    NSMutableArray<UIStackView *> *groups = [NSMutableArray new];
    for (UIView *d in [gDocks allObjects]) {
        UIStackView *s = objc_getAssociatedObject(d, kKbBarView);
        if (s && s.window && !s.hidden) [groups addObject:s];
    }
    const void *keys[2] = { kKbTopL, kKbTopR };
    for (UIView *t in [gTops allObjects]) {
        for (int i = 0; i < 2; i++) {
            UIStackView *s = objc_getAssociatedObject(t, keys[i]);
            if (s && s.window && !s.hidden) [groups addObject:s];
        }
    }
    if (!groups.count) { KbTimerStop(); return; }
    KbTimerStart();
    @try {
        UIResponder *fr = KbFirstResponder();
        if (![fr conformsToProtocol:@protocol(UIKeyInput)]) fr = nil;
        KbUndoTrack(fr);
        BOOL hasText = NO, hasSel = NO, editable = fr != nil;
        if (fr) {
            hasText = [(id<UIKeyInput>)fr hasText];
            if ([fr conformsToProtocol:@protocol(UITextInput)]) {
                UITextRange *r = ((id<UITextInput>)fr).selectedTextRange;
                hasSel = r && !r.isEmpty;
            }
            if ([fr isKindOfClass:UITextView.class]) editable = ((UITextView *)fr).isEditable;
        }
        BOOL canU = KbCanUndoRedo(fr, NO), canR = KbCanUndoRedo(fr, YES);
        for (UIStackView *g in groups) {
            for (UIView *v in g.arrangedSubviews) {
                if (![v isKindOfClass:UIButton.class]) continue;
                UIButton *b = (UIButton *)v;
                int st = 0;
                switch (b.tag) {
                    case 0:  st = canU ? 0 : 1; break;
                    case 1:  st = canR ? 0 : 1; break;
                    case 2: case 3: case 6: case 7: st = hasText ? 0 : 1; break;
                    case 4:  st = (hasSel && editable) ? 0 : 1; break;
                    case 5:  st = (fr && editable && gPbHas) ? 0 : 1; break;
                    case 9: case 10: case 11: st = KbFmtState(fr, b.tag); break;
                    default: st = 0; break;
                }
                KbStyleButton(b, st);
            }
        }
    } @catch (__unused id x) {}
}

static void KbBarUpdateStatesSoon(void) {
    if (gKbUpdPending) return;
    gKbUpdPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gKbUpdPending = NO;
        KbBarUpdateStates();
    });
}

static NSMutableArray<NSMutableDictionary *> *gClip;
static BOOL gClipLoaded;
static NSInteger gClipLastCount = -1;
static BOOL gClipWriting;
static NSCache *gClipImgs;
static const NSUInteger kClipMax = 200;

static NSString *ClipDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
        dir = [base stringByAppendingPathComponent:@"AACClip"];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return dir;
}

static NSURL *ClipFileURL(void) {
    return [NSURL fileURLWithPath:[ClipDir() stringByAppendingPathComponent:@"history.plist"]];
}

static void ClipLoad(void) {
    if (gClipLoaded) return;
    gClipLoaded = YES;
    gClip = [NSMutableArray new];
    NSArray *a = [NSArray arrayWithContentsOfURL:ClipFileURL() error:nil];
    for (id o in a) {
        if (![o isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *d = (NSDictionary *)o;
        if ([d[@"t"] isKindOfClass:NSString.class] || [d[@"img"] isKindOfClass:NSString.class]) [gClip addObject:[d mutableCopy]];
    }
}

static void ClipNotify(void);

static void ClipSaveSoon(void) {
    static BOOL pending;
    if (pending) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        pending = NO;
        NSMutableArray *copy = [NSMutableArray arrayWithCapacity:gClip.count];
        for (NSDictionary *o in gClip) [copy addObject:[o copy]];
        NSURL *url = ClipFileURL();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [copy writeToURL:url error:nil]; });
    });
}

static void ClipDeleteFiles(NSDictionary *it) {
    NSString *n = it[@"img"];
    if (![n isKindOfClass:NSString.class] || !n.length) return;
    [NSFileManager.defaultManager removeItemAtPath:[ClipDir() stringByAppendingPathComponent:n] error:nil];
    [gClipImgs removeObjectForKey:n];
}

static void ClipTrim(void) {
    NSUInteger n = 0;
    NSMutableIndexSet *drop = [NSMutableIndexSet new];
    for (NSUInteger i = 0; i < gClip.count; i++) {
        if ([gClip[i][@"fav"] boolValue]) continue;
        if (++n > kClipMax) { [drop addIndex:i]; ClipDeleteFiles(gClip[i]); }
    }
    if (drop.count) [gClip removeObjectsAtIndexes:drop];
}

static void ClipInsertTop(NSMutableDictionary *it) {
    it[@"ts"] = @([NSDate date].timeIntervalSince1970);
    [gClip removeObjectIdenticalTo:it];
    [gClip insertObject:it atIndex:0];
    ClipTrim();
    ClipSaveSoon();
    ClipNotify();
}

static void ClipAddText(NSString *t) {
    if (![t isKindOfClass:NSString.class] || !t.length || t.length > 200000) return;
    if (![t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return;
    ClipLoad();
    NSMutableDictionary *it = nil;
    for (NSMutableDictionary *o in gClip) {
        if ([o[@"t"] isEqual:t]) { it = o; break; }
    }
    if (!it) it = [@{ @"t": [t copy] } mutableCopy];
    ClipInsertTop(it);
}

static void ClipAddImage(UIImage *img) {
    if (!img || !gClipSaveImg) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *use = img;
        CGFloat sc = use.scale > 0 ? use.scale : 1;
        CGSize px = CGSizeMake(use.size.width * sc, use.size.height * sc);
        if (px.width < 1 || px.height < 1) return;
        CGFloat mx = MAX(px.width, px.height);
        if (mx > 2048) {
            CGFloat k = 2048 / mx;
            CGSize ns = CGSizeMake(floor(px.width * k), floor(px.height * k));
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
            fmt.scale = 1;
            use = [[[UIGraphicsImageRenderer alloc] initWithSize:ns format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
                [img drawInRect:CGRectMake(0, 0, ns.width, ns.height)];
            }];
            px = ns;
        }
        NSData *png = UIImagePNGRepresentation(use);
        if (!png.length || png.length > 16 * 1024 * 1024) return;
        unsigned char dg[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(png.bytes, (CC_LONG)png.length, dg);
        NSMutableString *hx = [NSMutableString new];
        for (int i = 0; i < 12; i++) [hx appendFormat:@"%02x", dg[i]];
        NSString *name = [hx stringByAppendingPathExtension:@"png"];
        NSString *path = [ClipDir() stringByAppendingPathComponent:name];
        if (![NSFileManager.defaultManager fileExistsAtPath:path]) [png writeToFile:path atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            ClipLoad();
            NSMutableDictionary *it = nil;
            for (NSMutableDictionary *o in gClip) {
                if ([o[@"img"] isEqual:name]) { it = o; break; }
            }
            if (!it) it = [@{ @"img": name, @"w": @(px.width), @"h": @(px.height) } mutableCopy];
            ClipInsertTop(it);
        });
    });
}

static void ClipCheckPasteboard(BOOL user) {
    if (!(gClipOn || gCopyLogOn) || !OnMain() || gClipWriting) return;
    @try {
        UIPasteboard *pb = UIPasteboard.generalPasteboard;
        NSInteger cc = pb.changeCount;
        if (cc == gClipLastCount) return;
        if (!user && CFAbsoluteTimeGetCurrent() - gLastTouch > 3.0) return;
        gClipLastCount = cc;
        if (pb.hasStrings) { ClipAddText(pb.string); return; }
        if (pb.hasURLs) {
            NSString *u = pb.URL.absoluteString;
            if (u.length) { ClipAddText(u); return; }
        }
        if (gClipSaveImg && pb.hasImages) ClipAddImage(pb.image);
    } @catch (__unused id x) {}
}

static UIImage *ClipImageFull(NSDictionary *it) {
    NSString *n = it[@"img"];
    if (![n isKindOfClass:NSString.class] || !n.length) return nil;
    return [UIImage imageWithContentsOfFile:[ClipDir() stringByAppendingPathComponent:n]];
}

static UIImage *ClipDisplayImage(NSDictionary *it) {
    NSString *n = it[@"img"];
    if (![n isKindOfClass:NSString.class] || !n.length) return nil;
    if (!gClipImgs) { gClipImgs = [NSCache new]; gClipImgs.countLimit = 30; }
    UIImage *c = [gClipImgs objectForKey:n];
    if (c) return c;
    UIImage *im = ClipImageFull(it);
    if (!im) return nil;
    CGSize sz = im.size;
    CGFloat mx = MAX(sz.width, sz.height);
    UIImage *out = im;
    if (mx > 380) {
        CGFloat k = 380 / mx;
        CGSize ns = CGSizeMake(MAX(1.0, floor(sz.width * k)), MAX(1.0, floor(sz.height * k)));
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
        out = [[[UIGraphicsImageRenderer alloc] initWithSize:ns format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [im drawInRect:CGRectMake(0, 0, ns.width, ns.height)];
        }];
    }
    if (out) {
        objc_setAssociatedObject(out, kNoTouch, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(out, kKbImg, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gClipImgs setObject:out forKey:n];
    }
    return out;
}

static NSString *ClipPreview(NSString *t) {
    NSString *s = t;
    if (s.length > 400) s = [s substringWithRange:[s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 400)]];
    s = [[s componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return s.length ? s : AACL(@"(khoảng trắng)");
}

static NSString *ClipAgo(double ts) {
    if (ts <= 0) return @"";
    double d = [NSDate date].timeIntervalSince1970 - ts;
    if (d < 60) return AACL(@"Vừa xong");
    if (d < 3600) return [NSString stringWithFormat:AACL(@"%d phút trước"), (int)(d / 60)];
    if (d < 86400) return [NSString stringWithFormat:AACL(@"%d giờ trước"), (int)(d / 3600)];
    if (d < 86400 * 7) return [NSString stringWithFormat:AACL(@"%d ngày trước"), (int)(d / 86400)];
    static NSDateFormatter *f;
    if (!f) { f = [NSDateFormatter new]; f.dateFormat = @"dd/MM/yyyy"; }
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]];
}

static NSString *ClipTimeShort(double ts) {
    if (ts <= 0) return @"";
    static NSDateFormatter *fT, *fD, *fY;
    if (!fT) {
        fT = [NSDateFormatter new]; fT.dateFormat = @"HH:mm";
        fD = [NSDateFormatter new]; fD.dateFormat = @"dd/MM";
        fY = [NSDateFormatter new]; fY.dateFormat = @"dd/MM/yy";
    }
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:ts];
    NSCalendar *cal = NSCalendar.currentCalendar;
    if ([cal isDateInToday:d]) return [fT stringFromDate:d];
    if ([cal isDateInYesterday:d]) return AACL(@"Hôm qua");
    if ([cal component:NSCalendarUnitYear fromDate:d] == [cal component:NSCalendarUnitYear fromDate:[NSDate date]]) return [fD stringFromDate:d];
    return [fY stringFromDate:d];
}

static NSString *ClipTitle(NSDictionary *it) {
    NSString *t = it[@"t"];
    if (![t isKindOfClass:NSString.class]) return AACL(@"Hình ảnh");
    NSString *s = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (s.length && s.length < 2048 && [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound) {
        NSURL *u = [NSURL URLWithString:s];
        if (u.scheme.length && u.host.length) {
            NSString *h = u.host;
            if ([h hasPrefix:@"www."]) h = [h substringFromIndex:4];
            return h;
        }
    }
    return AACL(@"Văn bản");
}

static void ClipRemove(NSMutableDictionary *it) {
    ClipDeleteFiles(it);
    [gClip removeObjectIdenticalTo:it];
    ClipSaveSoon();
    ClipNotify();
}

static void ClipToggleFav(NSMutableDictionary *it) {
    it[@"fav"] = @(![it[@"fav"] boolValue]);
    ClipSaveSoon();
    ClipNotify();
}

static void ClipClear(int mode) {
    ClipLoad();
    NSMutableIndexSet *drop = [NSMutableIndexSet new];
    for (NSUInteger i = 0; i < gClip.count; i++) {
        BOOL fav = [gClip[i][@"fav"] boolValue];
        if (mode == 1 || (mode == 0 && !fav) || (mode == 2 && fav)) { [drop addIndex:i]; ClipDeleteFiles(gClip[i]); }
    }
    [gClip removeObjectsAtIndexes:drop];
    ClipSaveSoon();
    ClipNotify();
}

static void ClipWritePasteboard(NSDictionary *it) {
    gClipWriting = YES;
    @try {
        UIPasteboard *pb = UIPasteboard.generalPasteboard;
        NSString *t = it[@"t"];
        if ([t isKindOfClass:NSString.class]) pb.string = t;
        else {
            UIImage *im = ClipImageFull(it);
            if (im) pb.image = im;
        }
        gClipLastCount = pb.changeCount;
    } @catch (__unused id x) {}
    gClipWriting = NO;
}

static UIImage *AACGlyph(NSString *name, CGFloat pt, UIImageSymbolWeight w, UIColor *c) {
    UIImage *im = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:pt weight:w]];
    if (!im) return nil;
    gTintBypass = YES;
    UIImage *o = [im imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
    gTintBypass = NO;
    if (o) {
        objc_setAssociatedObject(o, kNoTouch, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(o, kKbImg, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return o;
}

@interface AACClipWindow : UIWindow
@property (nonatomic, assign) CGRect panelRect;
@end
@implementation AACClipWindow
- (BOOL)_canAffectStatusBarAppearance { return NO; }
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(self.panelRect, p); }
@end

@interface AACClipRootVC : UIViewController
@end
@implementation AACClipRootVC
- (BOOL)prefersStatusBarHidden { return gHideSB; }
- (void)viewDidLoad { [super viewDidLoad]; self.view.backgroundColor = UIColor.clearColor; }
@end

@class AACPanelVC;
static AACPanelVC *gClipVC;
static AACClipWindow *gClipWin;
static int gClipKind;
static __weak UIResponder *gClipTarget;
static __weak UIWindow *gClipTargetWin;

static void ClipPasteInto(NSDictionary *it) {
    UIResponder *fr = gClipTarget;
    @try {
        NSString *t = it[@"t"];
        if ([t isKindOfClass:NSString.class] && [fr conformsToProtocol:@protocol(UIKeyInput)]) [(id<UIKeyInput>)fr insertText:t];
        else [UIApplication.sharedApplication sendAction:@selector(paste:) to:nil from:nil forEvent:nil];
    } @catch (__unused id x) {}
}

static void ClipCopy(NSMutableDictionary *it) {
    ClipWritePasteboard(it);
    if ([gClip indexOfObjectIdenticalTo:it] != NSNotFound) ClipInsertTop(it);
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

static void ClipUse(NSMutableDictionary *it, BOOL paste) {
    ClipWritePasteboard(it);
    if ([gClip indexOfObjectIdenticalTo:it] != NSNotFound) ClipInsertTop(it);
    [[UIImpactFeedbackGenerator new] impactOccurred];
    if (!paste || !gClipTarget) { ClipHide(YES, nil); return; }
    NSDictionary *snap = [it copy];
    ClipHide(YES, ^{ ClipPasteInto(snap); KbBarUpdateStatesSoon(); });
}

@interface AACPanelVC : UIViewController
@property (nonatomic, strong) UIVisualEffectView *panel;
@property (nonatomic, copy) NSArray *rows;
@property (nonatomic, assign) BOOL floating;
@property (nonatomic, assign) UIUserInterfaceStyle lastStyle;
@property (nonatomic, strong) UIControl *menuDim;
@property (nonatomic, strong) NSArray *menuBlocks;
- (CGFloat)cornerRadiusValue;
- (void)reload;
- (void)refreshGlyphs;
- (void)layoutContent:(CGSize)size;
- (CGFloat)bottomInset;
- (void)animateIn;
- (void)animateOut:(void (^)(BOOL finished))done;
- (void)onClose;
- (void)addCloseSwipeTo:(UIView *)v;
- (void)showMenu:(NSString *)title actions:(NSArray<NSDictionary *> *)acts;
- (void)closeMenu;
- (void)showActionsFor:(NSMutableDictionary *)it;
- (NSArray *)filteredRows:(BOOL)favOnly;
@end

@implementation AACPanelVC

- (BOOL)prefersStatusBarHidden { return gHideSB; }
- (CGFloat)cornerRadiusValue { return 28; }
- (void)reload {}
- (void)refreshGlyphs {}
- (void)layoutContent:(CGSize)size {}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.panel = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    self.panel.clipsToBounds = YES;
    self.panel.layer.cornerRadius = self.floating ? 20 : [self cornerRadiusValue];
    self.panel.layer.cornerCurve = kCACornerCurveContinuous;
    if (self.floating) {
        self.view.layer.shadowColor = UIColor.blackColor.CGColor;
        self.view.layer.shadowOpacity = 0.18;
        self.view.layer.shadowRadius = 18;
        self.view.layer.shadowOffset = CGSizeMake(0, 4);
        self.panel.layer.borderWidth = 0.5;
        self.panel.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.25].CGColor;
    }
    [self.view addSubview:self.panel];
}

- (CGFloat)bottomInset { return self.floating ? 6 : MAX(self.view.safeAreaInsets.bottom, 8.0); }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize s = self.view.bounds.size;
    self.panel.frame = CGRectMake(0, 0, s.width, s.height);
    if (self.floating)
        self.view.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.view.bounds cornerRadius:20].CGPath;
    UIUserInterfaceStyle st = self.traitCollection.userInterfaceStyle;
    if (st != self.lastStyle) { self.lastStyle = st; [self refreshGlyphs]; [self reload]; }
    [self layoutContent:s];
    self.menuDim.frame = self.view.bounds;
}

- (void)addCloseSwipeTo:(UIView *)v {
    UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(onClose)];
    sw.direction = UISwipeGestureRecognizerDirectionDown;
    [v addGestureRecognizer:sw];
}

- (void)animateIn {
    UIView *v = self.view;
    if (self.floating) {
        v.alpha = 0;
        v.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.96, 0.96), CGAffineTransformMakeTranslation(0, 14));
    } else {
        v.transform = CGAffineTransformMakeTranslation(0, v.bounds.size.height);
    }
    [UIView animateWithDuration:0.34 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.3 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        v.alpha = 1;
        v.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)animateOut:(void (^)(BOOL finished))done {
    UIView *v = self.view;
    BOOL fl = self.floating;
    CGFloat h = v.bounds.size.height;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        if (fl) {
            v.alpha = 0;
            v.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.96, 0.96), CGAffineTransformMakeTranslation(0, 14));
        } else {
            v.transform = CGAffineTransformMakeTranslation(0, h);
        }
    } completion:done];
}

- (void)onClose { ClipHide(YES, nil); }

- (NSArray *)filteredRows:(BOOL)favOnly {
    ClipLoad();
    NSMutableArray *r = [NSMutableArray new];
    for (NSMutableDictionary *it in gClip) {
        if (favOnly && ![it[@"fav"] boolValue]) continue;
        [r addObject:it];
    }
    return r;
}

- (void)showMenu:(NSString *)title actions:(NSArray<NSDictionary *> *)acts {
    [self closeMenu];
    CGFloat W = self.view.bounds.size.width, H = self.view.bounds.size.height;
    if (W < 10 || H < 10 || !acts.count) return;
    UIControl *dim = [[UIControl alloc] initWithFrame:self.view.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.28];
    [dim addTarget:self action:@selector(closeMenu) forControlEvents:UIControlEventTouchUpInside];

    CGFloat cw = MIN(W - 16, 420.0), x = (W - cw) / 2.0;
    CGFloat bottom = [self bottomInset];
    CGFloat titleH = title.length ? 34 : 0;
    NSUInteger n = acts.count;
    CGFloat rowH = 46;
    CGFloat need = titleH + rowH * (CGFloat)n + 8 + rowH + bottom + 8;
    if (need > H) rowH = MAX(32.0, (H - titleH - 8 - bottom - 8) / (CGFloat)(n + 1));
    CGFloat px = 1.0 / MAX(1.0, self.traitCollection.displayScale);
    UIColor *cardBg = UIColor.secondarySystemGroupedBackgroundColor;

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    [cancel setTitle:AACL(@"Huỷ") forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    cancel.backgroundColor = cardBg;
    cancel.layer.cornerRadius = 13;
    cancel.layer.cornerCurve = kCACornerCurveContinuous;
    cancel.frame = CGRectMake(x, H - bottom - rowH, cw, rowH);
    [cancel addTarget:self action:@selector(closeMenu) forControlEvents:UIControlEventTouchUpInside];
    [dim addSubview:cancel];

    CGFloat cardH = titleH + rowH * (CGFloat)n;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(x, CGRectGetMinY(cancel.frame) - 8 - cardH, cw, cardH)];
    card.backgroundColor = cardBg;
    card.layer.cornerRadius = 13;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    if (titleH > 0) {
        UILabel *tl = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, cw - 28, titleH)];
        tl.text = title;
        tl.font = [UIFont systemFontOfSize:13];
        tl.textColor = UIColor.secondaryLabelColor;
        tl.textAlignment = NSTextAlignmentCenter;
        [card addSubview:tl];
    }
    NSMutableArray *blocks = [NSMutableArray new];
    for (NSUInteger i = 0; i < n; i++) {
        NSDictionary *a = acts[i];
        CGFloat y = titleH + rowH * (CGFloat)i;
        if (i > 0 || titleH > 0) {
            UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(0, y, cw, px)];
            sep.backgroundColor = UIColor.separatorColor;
            [card addSubview:sep];
        }
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:a[@"t"] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:17];
        if ([a[@"d"] boolValue]) [b setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
        b.frame = CGRectMake(0, y, cw, rowH);
        b.tag = (NSInteger)i;
        [b addTarget:self action:@selector(menuTap:) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:b];
        id blk = a[@"b"];
        [blocks addObject:blk ?: (id)NSNull.null];
    }
    [dim addSubview:card];
    self.menuBlocks = blocks;
    self.menuDim = dim;
    [self.view addSubview:dim];

    dim.alpha = 0;
    CGAffineTransform off = CGAffineTransformMakeTranslation(0, 40);
    card.transform = off;
    cancel.transform = off;
    [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0.3 options:0 animations:^{
        dim.alpha = 1;
        card.transform = CGAffineTransformIdentity;
        cancel.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)closeMenu {
    UIControl *d = self.menuDim;
    if (!d) return;
    self.menuDim = nil;
    self.menuBlocks = nil;
    [UIView animateWithDuration:0.16 animations:^{ d.alpha = 0; } completion:^(BOOL f) { [d removeFromSuperview]; }];
}

- (void)menuTap:(UIButton *)b {
    NSArray *bl = self.menuBlocks;
    id blk = (b.tag >= 0 && b.tag < (NSInteger)bl.count) ? bl[(NSUInteger)b.tag] : nil;
    [self closeMenu];
    if (blk && blk != (id)NSNull.null) ((void (^)(void))blk)();
}

- (void)showActionsFor:(NSMutableDictionary *)it {
    if (!it) return;
    NSString *t = it[@"t"];
    NSString *title = [t isKindOfClass:NSString.class] ? ClipPreview(t) : AACL(@"Hình ảnh");
    if (title.length > 60) title = [[title substringWithRange:[title rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 60)]] stringByAppendingString:@"…"];
    NSMutableArray *acts = [NSMutableArray new];
    if (gClipTarget) [acts addObject:@{ @"t": AACL(@"Dán"), @"b": [^{ ClipUse(it, YES); } copy] }];
    [acts addObject:@{ @"t": AACL(@"Sao chép"), @"b": [^{ ClipCopy(it); } copy] }];
    [acts addObject:@{ @"t": ([it[@"fav"] boolValue] ? AACL(@"Bỏ yêu thích") : AACL(@"Yêu thích")), @"b": [^{ ClipToggleFav(it); } copy] }];
    [acts addObject:@{ @"t": AACL(@"Xoá"), @"d": @YES, @"b": [^{ ClipRemove(it); } copy] }];
    [self showMenu:title actions:acts];
}
@end

@interface AACKayokoCell : UITableViewCell
@property (nonatomic, strong) UILabel *timeL;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UILabel *textL;
@property (nonatomic, strong) UIImageView *imgV;
@property (nonatomic, strong) UIView *line;
@end

@implementation AACKayokoCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:style reuseIdentifier:rid])) {
        self.backgroundColor = UIColor.clearColor;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _timeL = [UILabel new];
        _timeL.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
        _timeL.textColor = UIColor.secondaryLabelColor;
        _timeL.textAlignment = NSTextAlignmentCenter;
        _timeL.adjustsFontSizeToFitWidth = YES;
        _timeL.minimumScaleFactor = 0.7;
        _card = [UIView new];
        _card.layer.cornerRadius = 8;
        _card.layer.cornerCurve = kCACornerCurveContinuous;
        _card.clipsToBounds = YES;
        _textL = [UILabel new];
        _textL.font = [UIFont systemFontOfSize:15];
        _textL.textColor = UIColor.labelColor;
        _textL.numberOfLines = 1;
        _imgV = [UIImageView new];
        _imgV.contentMode = UIViewContentModeScaleAspectFill;
        _imgV.clipsToBounds = YES;
        _line = [UIView new];
        _line.backgroundColor = UIColor.separatorColor;
        [_card addSubview:_imgV];
        [_card addSubview:_textL];
        [self.contentView addSubview:_timeL];
        [self.contentView addSubview:_card];
        [self.contentView addSubview:_line];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.contentView.bounds.size;
    self.timeL.frame = CGRectMake(8, 0, 62, s.height);
    CGFloat x = 76;
    self.card.frame = CGRectMake(x, 7, MAX(0, s.width - x - 16), MAX(0, s.height - 14));
    self.textL.frame = CGRectInset(self.card.bounds, 12, 0);
    self.imgV.frame = self.card.bounds;
    CGFloat px = 1.0 / MAX(1.0, self.traitCollection.displayScale);
    self.line.frame = CGRectMake(x, s.height - px, MAX(0, s.width - x - 16), px);
}
- (void)setHighlighted:(BOOL)h animated:(BOOL)a {
    [super setHighlighted:h animated:a];
    self.card.alpha = h ? 0.55 : 1.0;
}
@end

@interface AACKayokoVC : AACPanelVC <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UIView *head;
@property (nonatomic, strong) UIView *grabber;
@property (nonatomic, strong) UIButton *trashBtn;
@property (nonatomic, strong) UIButton *closeBtn;
@property (nonatomic, strong) UISegmentedControl *seg;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UILabel *empty;
@end

@implementation AACKayokoVC

- (void)viewDidLoad {
    [super viewDidLoad];
    UIView *cv = self.panel.contentView;

    self.head = [UIView new];
    [cv addSubview:self.head];
    [self addCloseSwipeTo:self.head];

    self.grabber = [UIView new];
    self.grabber.backgroundColor = UIColor.tertiaryLabelColor;
    self.grabber.layer.cornerRadius = 2.5;
    [self.head addSubview:self.grabber];

    self.trashBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    self.trashBtn.accessibilityLabel = AACL(@"Xoá lịch sử");
    [self.trashBtn addTarget:self action:@selector(onTrash) forControlEvents:UIControlEventTouchUpInside];
    [self.head addSubview:self.trashBtn];

    self.closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    self.closeBtn.accessibilityLabel = AACL(@"Đóng");
    [self.closeBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    [self.head addSubview:self.closeBtn];

    self.seg = [[UISegmentedControl alloc] initWithItems:@[AACL(@"Lịch sử ♡"), AACL(@"♥ Yêu thích")]];
    self.seg.selectedSegmentIndex = 0;
    [self.seg setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightMedium] } forState:UIControlStateNormal];
    [self.seg setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold] } forState:UIControlStateSelected];
    [self.seg addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    [self.head addSubview:self.seg];

    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.backgroundColor = UIColor.clearColor;
    self.table.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.table.rowHeight = 46;
    self.table.tableFooterView = [UIView new];
    [self.table registerClass:AACKayokoCell.class forCellReuseIdentifier:@"k"];
    [self.table addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLong:)]];
    [cv addSubview:self.table];

    self.empty = [UILabel new];
    self.empty.numberOfLines = 0;
    self.empty.textAlignment = NSTextAlignmentCenter;
    self.empty.font = [UIFont systemFontOfSize:15];
    self.empty.textColor = UIColor.secondaryLabelColor;
    self.empty.userInteractionEnabled = NO;
    [cv addSubview:self.empty];

    [self refreshGlyphs];
    [self reload];
}

- (void)refreshGlyphs {
    UIColor *c = [UIColor.secondaryLabelColor resolvedColorWithTraitCollection:self.traitCollection];
    [self.trashBtn setImage:AACGlyph(@"trash", 20, UIImageSymbolWeightRegular, c) forState:UIControlStateNormal];
    [self.closeBtn setImage:AACGlyph(@"chevron.compact.down", 26, UIImageSymbolWeightMedium, c) forState:UIControlStateNormal];
}

- (void)layoutContent:(CGSize)s {
    CGFloat W = s.width, hh = 62;
    self.head.frame = CGRectMake(0, 0, W, hh);
    self.grabber.frame = CGRectMake((W - 36) / 2.0, 6, 36, 5);
    self.trashBtn.frame = CGRectMake(12, 14, 44, 44);
    self.closeBtn.frame = CGRectMake(W - 56, 14, 44, 44);
    CGFloat sw = MAX(150.0, MIN(250.0, W - 130));
    self.seg.frame = CGRectMake((W - sw) / 2.0, 19, sw, 32);
    self.table.frame = CGRectMake(0, hh, W, MAX(0, s.height - hh));
    UIEdgeInsets in = self.table.contentInset;
    in.bottom = [self bottomInset];
    self.table.contentInset = in;
    self.empty.frame = CGRectInset(self.table.frame, 24, 0);
}

- (void)reload {
    BOOL fav = self.seg.selectedSegmentIndex == 1;
    self.rows = [self filteredRows:fav];
    [self.table reloadData];
    self.empty.hidden = self.rows.count > 0;
    self.empty.text = fav ? AACL(@"Chưa có mục yêu thích\nVuốt sang trái một mục trong Lịch sử để thêm")
                          : AACL(@"Chưa có nội dung nào được sao chép");
}

- (void)onTrash {
    BOOL fav = self.seg.selectedSegmentIndex == 1;
    [self showMenu:(fav ? AACL(@"Xoá tất cả mục yêu thích?") : AACL(@"Xoá lịch sử bảng tạm? Mục yêu thích được giữ lại."))
           actions:@[ @{ @"t": (fav ? AACL(@"Xoá mục yêu thích") : AACL(@"Xoá lịch sử")), @"d": @YES, @"b": [^{ ClipClear(fav ? 2 : 0); } copy] } ]];
}

- (void)onLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *ip = [self.table indexPathForRowAtPoint:[g locationInView:self.table]];
    if (!ip || ip.row >= (NSInteger)self.rows.count) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self showActionsFor:self.rows[ip.row]];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.rows.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    AACKayokoCell *c = [tv dequeueReusableCellWithIdentifier:@"k" forIndexPath:ip];
    NSDictionary *it = ip.row < (NSInteger)self.rows.count ? self.rows[ip.row] : nil;
    NSString *tm = ClipTimeShort([it[@"ts"] doubleValue]);
    c.timeL.text = [it[@"fav"] boolValue] ? [@"♥ " stringByAppendingString:tm] : tm;
    NSString *t = it[@"t"];
    if ([t isKindOfClass:NSString.class]) {
        c.card.backgroundColor = UIColor.tertiarySystemFillColor;
        c.textL.hidden = NO;
        c.textL.text = ClipPreview(t);
        c.imgV.hidden = YES;
        c.imgV.image = nil;
    } else {
        c.card.backgroundColor = UIColor.secondarySystemBackgroundColor;
        c.textL.hidden = YES;
        c.imgV.hidden = NO;
        c.imgV.image = ClipDisplayImage(it);
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.row >= (NSInteger)self.rows.count) return;
    ClipUse(self.rows[ip.row], gClipAutoPaste);
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.row >= (NSInteger)self.rows.count) return nil;
    NSMutableDictionary *it = self.rows[ip.row];
    BOOL fav = [it[@"fav"] boolValue];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:AACL(@"Xoá")
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { ClipRemove(it); done(YES); }];
    del.image = AACGlyph(@"trash.fill", 17, UIImageSymbolWeightRegular, UIColor.whiteColor);
    UIContextualAction *fv = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:(fav ? AACL(@"Bỏ thích") : AACL(@"Yêu thích"))
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { ClipToggleFav(it); done(YES); }];
    fv.image = AACGlyph(fav ? @"heart.slash.fill" : @"heart.fill", 17, UIImageSymbolWeightRegular, UIColor.whiteColor);
    fv.backgroundColor = UIColor.systemPinkColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[del, fv]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.row >= (NSInteger)self.rows.count) return nil;
    NSMutableDictionary *it = self.rows[ip.row];
    UIContextualAction *cp = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:AACL(@"Sao chép")
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { ClipCopy(it); done(YES); }];
    cp.image = AACGlyph(@"doc.on.doc.fill", 17, UIImageSymbolWeightRegular, UIColor.whiteColor);
    cp.backgroundColor = UIColor.systemGreenColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[cp]];
}
@end

@interface AACCopyLogCell : UICollectionViewCell
@property (nonatomic, strong) UIView *head;
@property (nonatomic, strong) UIView *body;
@property (nonatomic, strong) UILabel *titleL;
@property (nonatomic, strong) UILabel *timeL;
@property (nonatomic, strong) UILabel *textL;
@property (nonatomic, strong) UIImageView *imgV;
@property (nonatomic, strong) UIImageView *favV;
@end

@implementation AACCopyLogCell
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.contentView.layer.cornerRadius = 14;
        self.contentView.layer.cornerCurve = kCACornerCurveContinuous;
        self.contentView.clipsToBounds = YES;
        _head = [UIView new];
        _head.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return [UIColor colorWithWhite:(tc.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.24 : 0.17) alpha:0.96];
        }];
        _body = [UIView new];
        _body.backgroundColor = UIColor.tertiarySystemBackgroundColor;
        _body.clipsToBounds = YES;
        _titleL = [UILabel new];
        _titleL.font = [UIFont systemFontOfSize:22 weight:UIFontWeightRegular];
        _titleL.textColor = [UIColor colorWithWhite:1 alpha:0.96];
        _timeL = [UILabel new];
        _timeL.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _timeL.textColor = [UIColor colorWithWhite:1 alpha:0.5];
        _favV = [UIImageView new];
        _favV.contentMode = UIViewContentModeScaleAspectFit;
        _favV.image = AACGlyph(@"star.fill", 15, UIImageSymbolWeightRegular, UIColor.systemYellowColor);
        _textL = [UILabel new];
        _textL.font = [UIFont systemFontOfSize:14];
        _textL.textColor = UIColor.labelColor;
        _textL.numberOfLines = 0;
        _imgV = [UIImageView new];
        _imgV.contentMode = UIViewContentModeScaleAspectFill;
        _imgV.clipsToBounds = YES;
        [_head addSubview:_titleL];
        [_head addSubview:_timeL];
        [_head addSubview:_favV];
        [_body addSubview:_imgV];
        [_body addSubview:_textL];
        [self.contentView addSubview:_head];
        [self.contentView addSubview:_body];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.contentView.bounds.size;
    CGFloat hh = MIN(74.0, MAX(56.0, s.height * 0.3));
    self.head.frame = CGRectMake(0, 0, s.width, hh);
    self.titleL.frame = CGRectMake(16, (hh - 46) / 2.0, MAX(0, s.width - 52), 27);
    self.timeL.frame = CGRectMake(16, CGRectGetMaxY(self.titleL.frame) + 1, MAX(0, s.width - 32), 18);
    self.favV.frame = CGRectMake(s.width - 30, 12, 16, 16);
    self.body.frame = CGRectMake(0, hh, s.width, MAX(0, s.height - hh));
    self.imgV.frame = self.body.bounds;
    CGFloat maxH = MAX(0, self.body.bounds.size.height - 24);
    CGSize fit = [self.textL sizeThatFits:CGSizeMake(MAX(0, s.width - 28), maxH)];
    self.textL.frame = CGRectMake(14, 12, MAX(0, s.width - 28), MIN(fit.height, maxH));
}
- (void)setHighlighted:(BOOL)h {
    [super setHighlighted:h];
    [UIView animateWithDuration:0.15 animations:^{
        self.contentView.transform = h ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity;
    }];
}
@end

@interface AACCopyLogVC : AACPanelVC <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property (nonatomic, strong) UIView *head;
@property (nonatomic, strong) UILabel *titleL;
@property (nonatomic, strong) UIButton *starBtn;
@property (nonatomic, strong) UICollectionViewFlowLayout *flow;
@property (nonatomic, strong) UICollectionView *collection;
@property (nonatomic, strong) UILabel *empty;
@property (nonatomic, assign) BOOL favMode;
@end

@implementation AACCopyLogVC

- (void)viewDidLoad {
    [super viewDidLoad];
    UIView *cv = self.panel.contentView;

    self.head = [UIView new];
    [cv addSubview:self.head];
    [self addCloseSwipeTo:self.head];

    self.titleL = [UILabel new];
    self.titleL.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
    self.titleL.textColor = UIColor.labelColor;
    self.titleL.adjustsFontSizeToFitWidth = YES;
    self.titleL.minimumScaleFactor = 0.7;
    [self.head addSubview:self.titleL];

    self.starBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    self.starBtn.accessibilityLabel = AACL(@"Chỉ hiện mục yêu thích");
    [self.starBtn addTarget:self action:@selector(onStar) forControlEvents:UIControlEventTouchUpInside];
    [self.head addSubview:self.starBtn];

    self.flow = [UICollectionViewFlowLayout new];
    self.flow.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    self.flow.minimumLineSpacing = 12;
    self.flow.minimumInteritemSpacing = 0;
    self.collection = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:self.flow];
    self.collection.backgroundColor = UIColor.clearColor;
    self.collection.showsHorizontalScrollIndicator = NO;
    self.collection.alwaysBounceHorizontal = YES;
    self.collection.decelerationRate = UIScrollViewDecelerationRateFast;
    self.collection.dataSource = self;
    self.collection.delegate = self;
    [self.collection registerClass:AACCopyLogCell.class forCellWithReuseIdentifier:@"c"];
    [self.collection addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLong:)]];
    [cv addSubview:self.collection];

    self.empty = [UILabel new];
    self.empty.numberOfLines = 0;
    self.empty.textAlignment = NSTextAlignmentCenter;
    self.empty.font = [UIFont systemFontOfSize:15];
    self.empty.textColor = UIColor.secondaryLabelColor;
    self.empty.userInteractionEnabled = NO;
    [cv addSubview:self.empty];

    [self reload];
}

- (void)refreshGlyphs {
    UIColor *c = [UIColor.secondaryLabelColor resolvedColorWithTraitCollection:self.traitCollection];
    UIImage *st = self.favMode ? AACGlyph(@"star.fill", 22, UIImageSymbolWeightRegular, UIColor.systemYellowColor)
                               : AACGlyph(@"star", 22, UIImageSymbolWeightRegular, c);
    [self.starBtn setImage:st forState:UIControlStateNormal];
}

- (void)layoutContent:(CGSize)s {
    CGFloat W = s.width, hh = 62;
    self.head.frame = CGRectMake(0, 0, W, hh);
    self.titleL.frame = CGRectMake(22, 12, MAX(0, W - 90), 40);
    self.starBtn.frame = CGRectMake(W - 60, 10, 44, 44);
    CGFloat bottom = [self bottomInset];
    CGFloat ch = MAX(0, s.height - hh - bottom);
    self.collection.frame = CGRectMake(0, hh, W, ch);
    CGFloat cw = MIN(W * 0.82, 380.0);
    CGSize item = CGSizeMake(cw, MAX(1.0, ch));
    UIEdgeInsets ins = UIEdgeInsetsMake(0, (W - cw) / 2.0, 0, (W - cw) / 2.0);
    if (!CGSizeEqualToSize(self.flow.itemSize, item) || !UIEdgeInsetsEqualToEdgeInsets(self.flow.sectionInset, ins)) {
        self.flow.itemSize = item;
        self.flow.sectionInset = ins;
        [self.flow invalidateLayout];
    }
    self.empty.frame = CGRectInset(self.collection.frame, 24, 0);
}

- (void)reload {
    self.rows = [self filteredRows:self.favMode];
    self.titleL.text = [NSString stringWithFormat:@"%lu %@", (unsigned long)self.rows.count, self.favMode ? AACL(@"mục yêu thích") : AACL(@"mục đã chép")];
    [self refreshGlyphs];
    [self.collection reloadData];
    self.empty.hidden = self.rows.count > 0;
    self.empty.text = self.favMode ? AACL(@"Chưa có mục yêu thích\nGiữ một thẻ rồi chọn Yêu thích để thêm")
                                   : AACL(@"Chưa có nội dung nào được sao chép");
}

- (void)onStar {
    self.favMode = !self.favMode;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self reload];
    [self.collection setContentOffset:CGPointZero animated:NO];
}

- (void)onLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *ip = [self.collection indexPathForItemAtPoint:[g locationInView:self.collection]];
    if (!ip || ip.item >= (NSInteger)self.rows.count) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self showActionsFor:self.rows[ip.item]];
}

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s { return (NSInteger)self.rows.count; }

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
    AACCopyLogCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"c" forIndexPath:ip];
    NSDictionary *it = ip.item < (NSInteger)self.rows.count ? self.rows[ip.item] : nil;
    c.titleL.text = ClipTitle(it);
    c.timeL.text = [ClipAgo([it[@"ts"] doubleValue]) uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
    c.favV.hidden = ![it[@"fav"] boolValue];
    NSString *t = it[@"t"];
    if ([t isKindOfClass:NSString.class]) {
        c.textL.hidden = NO;
        c.textL.text = t.length > 1500 ? [t substringWithRange:[t rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 1500)]] : t;
        c.imgV.hidden = YES;
        c.imgV.image = nil;
    } else {
        c.textL.hidden = YES;
        c.textL.text = nil;
        c.imgV.hidden = NO;
        c.imgV.image = ClipDisplayImage(it);
    }
    [c setNeedsLayout];
    return c;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
    if (ip.item >= (NSInteger)self.rows.count) return;
    ClipUse(self.rows[ip.item], gClipAutoPaste);
}

- (void)scrollViewWillEndDragging:(UIScrollView *)sv withVelocity:(CGPoint)v targetContentOffset:(inout CGPoint *)t {
    CGFloat step = self.flow.itemSize.width + self.flow.minimumLineSpacing;
    if (step <= 1 || !self.rows.count) return;
    CGFloat idx = round(t->x / step);
    idx = MAX(0, MIN(idx, (CGFloat)self.rows.count - 1));
    t->x = idx * step;
}
@end

static CGRect ClipHostFrame(UIView *sup, BOOL floating) {
    CGRect sb = sup.bounds;
    CGFloat W = sb.size.width, H = sb.size.height;
    id<UICoordinateSpace> sp = sup.window.windowScene.screen.coordinateSpace ?: UIScreen.mainScreen.coordinateSpace;
    CGFloat kbTop = H;
    if (!CGRectIsEmpty(gKbEnd) && sp) {
        CGRect kb = [sup convertRect:gKbEnd fromCoordinateSpace:sp];
        if (CGRectGetMinY(kb) > 40 && CGRectGetMinY(kb) < H - 20) kbTop = CGRectGetMinY(kb);
    }
    if (!floating) {
        CGFloat top = kbTop < H ? kbTop : H * 0.58;
        if (gKbBarOn && gKbTopOn) {
            for (UIView *P in [gTops allObjects]) {
                UIView *L = objc_getAssociatedObject(P, kKbTopL);
                if (!L || L.superview != P || L.hidden || P.hidden || !P.window) continue;
                CGRect pr = [sup convertRect:P.bounds fromCoordinateSpace:P];
                CGFloat b = CGRectGetMaxY(pr);
                if (b > top && b < top + 90) top = b;
            }
        }
        top = MAX(top, H * 0.25);
        return CGRectMake(0, top, W, H - top);
    }
    CGFloat safeTop = sup.safeAreaInsets.top;
    CGFloat bottom = kbTop < H ? kbTop - 2.0 : H - MAX(sup.safeAreaInsets.bottom, 8.0);
    CGFloat h = MAX(180.0, MIN(340.0, bottom - safeTop - 8.0));
    return CGRectMake(8, bottom - h, MAX(0, W - 16), h);
}

static void ClipLayoutHost(BOOL animated) {
    AACPanelVC *vc = gClipVC;
    UIView *h = vc.view, *sup = h.superview;
    if (!vc || !sup) return;
    CGRect f = ClipHostFrame(sup, vc.floating);
    void (^apply)(void) = ^{
        h.bounds = CGRectMake(0, 0, f.size.width, f.size.height);
        h.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        [h layoutIfNeeded];
    };
    if (animated) [UIView animateWithDuration:0.25 animations:apply];
    else apply();
    if (gClipWin) gClipWin.panelRect = f;
    if (!vc.floating) [sup bringSubviewToFront:h];
}

static UIView *(*orig_kbHit)(id, SEL, CGPoint, UIEvent *);
static Class gKbHitClass;
static UIView *new_kbHit(id self, SEL _cmd, CGPoint pt, UIEvent *ev) {
    @try {
        AACPanelVC *vc = gClipVC;
        UIView *h = vc.view;
        if (vc && !vc.floating && h.window == self && !h.hidden) {
            CGPoint p = [h convertPoint:pt fromView:(UIView *)self];
            if ([h pointInside:p withEvent:ev]) {
                UIView *r = [h hitTest:p withEvent:ev];
                return r ?: h;
            }
        }
    } @catch (__unused id x) {}
    return orig_kbHit ? orig_kbHit(self, _cmd, pt, ev) : nil;
}

static void ClipHookKbHit(Class c) {
    if (gKbHitClass || !c) return;
    gKbHitClass = c;
    MSHookMessageEx(c, @selector(hitTest:withEvent:), (IMP)new_kbHit, (IMP *)&orig_kbHit);
}

static void ClipNotify(void) {
    static BOOL pending;
    if (pending) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        [gClipVC reload];
    });
}

static void ClipHide(BOOL restore, void (^done)(void)) {
    AACPanelVC *vc = gClipVC;
    if (!vc) { if (done) done(); return; }
    gClipVC = nil;
    gClipKind = 0;
    AACClipWindow *w = gClipWin;
    gClipWin = nil;
    BOOL over = !vc.floating;
    [vc.view endEditing:YES];
    void (^fin)(BOOL) = ^(BOOL finished) {
        [vc.view removeFromSuperview];
        [vc removeFromParentViewController];
        w.hidden = YES;
        if (over && gOwnUI > 0) gOwnUI--;
        if (restore) {
            UIResponder *fr = gClipTarget;
            UIWindow *tw = gClipTargetWin;
            if (tw && !tw.isKeyWindow && fr && !fr.isFirstResponder) [tw makeKeyWindow];
            if (fr && !fr.isFirstResponder && fr.canBecomeFirstResponder) [fr becomeFirstResponder];
        }
        if (done) done();
    };
    [vc animateOut:fin];
}

static void ClipOpen(int kind, UIWindow *kbWin) {
    if (!(kind == 2 ? gCopyLogOn : gClipOn)) return;
    UIResponder *fr = KbFirstResponder();
    if (![fr conformsToProtocol:@protocol(UIKeyInput)]) fr = nil;
    gClipTarget = fr;
    UIWindow *fw = [fr isKindOfClass:UIView.class] ? ((UIView *)fr).window : nil;
    UIWindowScene *scene = fw.windowScene ?: kbWin.windowScene;
    if (!scene) {
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
            if ([sc isKindOfClass:UIWindowScene.class] && sc.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)sc; break; }
        }
    }
    if (!fw && scene) {
        for (UIWindow *x in scene.windows) if (x.isKeyWindow) { fw = x; break; }
    }
    gClipTargetWin = fw;
    ClipLoad();
    ClipCheckPasteboard(YES);

    BOOL over = gClipOver && kbWin != nil;
    AACPanelVC *vc = kind == 2 ? (AACPanelVC *)[AACCopyLogVC new] : (AACPanelVC *)[AACKayokoVC new];
    vc.floating = !over;
    if (over) {
        gOwnUI++;
        ClipHookKbHit(kbWin.class);
        UIView *v = vc.view;
        objc_setAssociatedObject(v, kNoTouch, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v.layer, kNoTouch, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [kbWin addSubview:v];
    } else {
        if (!scene) return;
        AACClipWindow *w = [[AACClipWindow alloc] initWithWindowScene:scene];
        w.frame = scene.coordinateSpace.bounds;
        w.windowLevel = UIWindowLevelAlert + 10;
        w.backgroundColor = UIColor.clearColor;
        AACClipRootVC *root = [AACClipRootVC new];
        w.rootViewController = root;
        [root addChildViewController:vc];
        [root.view addSubview:vc.view];
        [vc didMoveToParentViewController:root];
        gClipWin = w;
        w.hidden = NO;
    }
    gClipVC = vc;
    gClipKind = kind;
    ClipLayoutHost(NO);
    [vc animateIn];
}

static void ClipToggle(int kind, UIWindow *kbWin) {
    if (!OnMain()) return;
    if (gClipVC) {
        BOOL same = gClipKind == kind;
        ClipHide(YES, same ? nil : ^{ ClipOpen(kind, kbWin); });
        return;
    }
    ClipOpen(kind, kbWin);
}

static void ClipOutsideTouch(UIWindow *w, UIEvent *e) {
    if (!gClipVC || !w || w == gClipWin) return;
    if (w.windowLevel > UIWindowLevelNormal + 1) return;
    NSString *cn = NSStringFromClass(w.class);
    if (KbName(cn) || [cn containsString:@"TextEffects"]) return;
    for (UITouch *t in e.allTouches) {
        if (t.phase == UITouchPhaseBegan && t.window == w) {
            dispatch_async(dispatch_get_main_queue(), ^{ ClipHide(NO, nil); });
            return;
        }
    }
}

static void KbInstallObservers(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSOperationQueue *mq = NSOperationQueue.mainQueue;
    [nc addObserverForName:UIKeyboardWillShowNotification object:nil queue:mq usingBlock:^(NSNotification *n) {
        AACInstallForceSuggest();
    }];
    [nc addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:mq usingBlock:^(NSNotification *n) {
        NSValue *v = n.userInfo[UIKeyboardFrameEndUserInfoKey];
        if (v) gKbEnd = v.CGRectValue;
        if (gClipVC) ClipLayoutHost(YES);
    }];
    [nc addObserverForName:UIKeyboardDidShowNotification object:nil queue:mq usingBlock:^(NSNotification *n) {
        NSValue *v = n.userInfo[UIKeyboardFrameEndUserInfoKey];
        if (v) gKbEnd = v.CGRectValue;
        KbPbRefresh(YES);
        KbBarUpdateStatesSoon();
        if (gClipVC) ClipLayoutHost(NO);
    }];
    [nc addObserverForName:UIKeyboardDidHideNotification object:nil queue:mq usingBlock:^(NSNotification *n) {
        gKbEnd = CGRectZero;
        KbTimerStop();
        if (gClipVC) ClipHide(NO, nil);
    }];
    void (^began)(NSNotification *) = ^(NSNotification *n) {
        if ([n.object isKindOfClass:UIResponder.class]) KbUndoTrack((UIResponder *)n.object);
        KbBarUpdateStatesSoon();
    };
    [nc addObserverForName:UITextFieldTextDidBeginEditingNotification object:nil queue:mq usingBlock:began];
    [nc addObserverForName:UITextViewTextDidBeginEditingNotification object:nil queue:mq usingBlock:began];
    void (^changed)(NSNotification *) = ^(NSNotification *n) {
        UIResponder *fr = gUndoFr;
        if (fr && n.object == fr) KbUndoTrack(fr);
        KbBarUpdateStatesSoon();
    };
    [nc addObserverForName:UITextFieldTextDidChangeNotification object:nil queue:mq usingBlock:changed];
    [nc addObserverForName:UITextViewTextDidChangeNotification object:nil queue:mq usingBlock:changed];
    [nc addObserverForName:UIPasteboardChangedNotification object:nil queue:mq usingBlock:^(NSNotification *n) {
        UIPasteboard *pb = n.object;
        if ([pb isKindOfClass:UIPasteboard.class] && ![pb.name isEqualToString:UIPasteboardNameGeneral]) return;
        KbPbRefresh(YES);
        ClipCheckPasteboard(NO);
        KbBarUpdateStatesSoon();
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:mq usingBlock:^(NSNotification *n) {
        KbPbRefresh(YES);
    }];
}


static NSString *const kIPATweaksImmortalizerAltKey = @"immortalized";
static NSString *const kIPATweaksPrefsNotify        = @"com.sergy.immortalizerjailed.updateprefs";
static NSString *const kIPATweaksAVCategoryPlayback = @"AVAudioSessionCategoryPlayback";

@protocol IPATweaksAudioSession <NSObject>
- (NSString *)category;
- (BOOL)setCategory:(NSString *)category withOptions:(NSUInteger)options error:(NSError **)outError;
- (BOOL)setActive:(BOOL)active error:(NSError **)outError;
@end

@protocol IPATweaksAudioPlayer <NSObject>
- (BOOL)isPlaying;
- (BOOL)play;
- (void)stop;
- (BOOL)prepareToPlay;
- (void)setVolume:(float)volume;
- (void)setNumberOfLoops:(NSInteger)loops;
@end

static Class IPATweaksAVClass(const char *name) {
    Class c = objc_getClass(name);
    if (!c) {
        dlopen("/System/Library/Frameworks/AVFAudio.framework/AVFAudio", RTLD_LAZY);
        dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY);
        c = objc_getClass(name);
    }
    return c;
}

static id<IPATweaksAudioSession> IPATweaksAudioSessionShared(void) {
    Class c = IPATweaksAVClass("AVAudioSession");
    return c ? ((id (*)(id, SEL))objc_msgSend)((id)c, sel_registerName("sharedInstance")) : nil;
}

static void IPATweaksRefreshBackgroundKeepAlive(void);
static void IPATweaksReadImmortalizerPrefs(void);
static NSInteger IPATweaksRealAppState(void);

@interface IPATweaksBackgroundKeepAliveService : NSObject
@property (nonatomic, strong) id<IPATweaksAudioPlayer> audioPlayer;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) NSUInteger bgTask;
@property (nonatomic, assign) BOOL isImmortalized;
@property (atomic, assign) BOOL playbackRunning;
+ (instancetype)sharedInstance;
- (BOOL)isRunning;
- (void)applyEnabled:(BOOL)enabled;
- (void)userDefaultsDidChange:(NSNotification *)n;
- (void)startTimer;
- (void)stopTimer;
- (void)timerFired;
- (BOOL)canHoldTask;
- (void)beginBackgroundAssertion;
- (void)endBackgroundAssertion;
- (void)startPlayingSilentAudio;
- (void)stopPlayingSilentAudio;
- (void)handleAudioInterruption:(NSNotification *)n;
- (void)handleRouteChange:(NSNotification *)n;
- (void)handleMediaServicesReset:(NSNotification *)n;
- (void)applicationDidEnterBackground:(NSNotification *)n;
- (void)applicationWillResignActive:(NSNotification *)n;
- (void)applicationDidBecomeActive:(NSNotification *)n;
@end

@implementation IPATweaksBackgroundKeepAliveService

+ (instancetype)sharedInstance {
    static IPATweaksBackgroundKeepAliveService *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[IPATweaksBackgroundKeepAliveService alloc] init]; });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _bgTask = UIBackgroundTaskInvalid;
        _isImmortalized = NO;
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:self selector:@selector(userDefaultsDidChange:)      name:NSUserDefaultsDidChangeNotification          object:nil];
        [nc addObserver:self selector:@selector(applicationDidEnterBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
        [nc addObserver:self selector:@selector(applicationWillResignActive:)   name:UIApplicationWillResignActiveNotification   object:nil];
        [nc addObserver:self selector:@selector(applicationDidBecomeActive:)    name:UIApplicationDidBecomeActiveNotification    object:nil];
        [nc addObserver:self selector:@selector(applicationDidBecomeActive:)    name:UIApplicationWillEnterForegroundNotification object:nil];
        id<IPATweaksAudioSession> session = IPATweaksAudioSessionShared();
        [nc addObserver:self selector:@selector(handleAudioInterruption:) name:@"AVAudioSessionInterruptionNotification"           object:session];
        [nc addObserver:self selector:@selector(handleRouteChange:)       name:@"AVAudioSessionRouteChangeNotification"            object:session];
        [nc addObserver:self selector:@selector(handleMediaServicesReset:) name:@"AVAudioSessionMediaServicesWereResetNotification" object:session];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self.timer invalidate];
    [self endBackgroundAssertion];
    [self stopPlayingSilentAudio];
}

- (BOOL)isRunning {
    return self.playbackRunning;
}

- (void)applyEnabled:(BOOL)enabled {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self applyEnabled:enabled]; });
        return;
    }
    if (enabled) {
        UIApplication *app = UIApplication.sharedApplication;
        if (!app) return;
        if (!self.isImmortalized) {
            self.isImmortalized = YES;
            [self startTimer];
            return;
        }
        if (self.bgTask == UIBackgroundTaskInvalid || self.bgTask == 0) [self beginBackgroundAssertion];
        if (self.audioPlayer && [self.audioPlayer isPlaying]) return;
        [self startPlayingSilentAudio];
    } else if (self.isImmortalized) {
        self.isImmortalized = NO;
        [self stopTimer];
    }
}

- (void)userDefaultsDidChange:(NSNotification *)n {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    BOOL on = [d boolForKey:kKeepAliveKey] ?: [d boolForKey:kIPATweaksImmortalizerAltKey];
    if (on == self.isImmortalized) return;
    IPATweaksRefreshBackgroundKeepAlive();
}

- (void)startTimer {
    [self.timer invalidate];
    [self beginBackgroundAssertion];
    self.timer = [NSTimer timerWithTimeInterval:1.5 target:self selector:@selector(timerFired) userInfo:nil repeats:YES];
    self.timer.tolerance = 0.5;
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self startPlayingSilentAudio];
}

- (void)stopTimer {
    [self endBackgroundAssertion];
    [self stopPlayingSilentAudio];
    [self.timer invalidate];
    self.timer = nil;
}

- (void)timerFired {
    if (!self.isImmortalized) return;
    if ((self.bgTask == UIBackgroundTaskInvalid || self.bgTask == 0) && [self canHoldTask]) [self beginBackgroundAssertion];
    id<IPATweaksAudioSession> session = IPATweaksAudioSessionShared();
    if (![[session category] isEqualToString:kIPATweaksAVCategoryPlayback]) {
        [session setCategory:kIPATweaksAVCategoryPlayback withOptions:1 error:nil];
        [session setActive:YES error:nil];
    }
    if (self.audioPlayer && [self.audioPlayer isPlaying]) {
        self.playbackRunning = YES;
    } else {
        [self startPlayingSilentAudio];
    }
}

- (BOOL)canHoldTask {
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return NO;
    if (IPATweaksRealAppState() != UIApplicationStateBackground) return YES;
    // Đã ở nền: nếu hệ thống không còn cấp thêm thời gian (không có nền âm thanh thật) thì để app tạm ngủ bình thường,
    // không xin task mới liên tục (xin liên tục khi đã hết giờ khiến hệ thống kết thúc tiến trình -> app mở lại từ đầu).
    return app.backgroundTimeRemaining > 6.0;
}

- (void)beginBackgroundAssertion {
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return;
    if (self.bgTask != UIBackgroundTaskInvalid && self.bgTask != 0) return;
    if (![self canHoldTask]) return;
    UIBackgroundTaskIdentifier old = self.bgTask;
    __weak IPATweaksBackgroundKeepAliveService *weakSelf = self;
    __block UIBackgroundTaskIdentifier taskId = UIBackgroundTaskInvalid;
    taskId = [app beginBackgroundTaskWithName:@"imj.keepalive" expirationHandler:^{
        IPATweaksBackgroundKeepAliveService *strongSelf = weakSelf;
        UIBackgroundTaskIdentifier t = taskId;
        taskId = UIBackgroundTaskInvalid;
        if (strongSelf && strongSelf.bgTask == t) strongSelf.bgTask = UIBackgroundTaskInvalid;
        if (t != UIBackgroundTaskInvalid) [UIApplication.sharedApplication endBackgroundTask:t];
    }];
    self.bgTask = taskId;
    if (old && old != UIBackgroundTaskInvalid && old != taskId) [app endBackgroundTask:old];
}

- (void)endBackgroundAssertion {
    if (self.bgTask != UIBackgroundTaskInvalid && self.bgTask != 0) {
        [UIApplication.sharedApplication endBackgroundTask:self.bgTask];
        self.bgTask = UIBackgroundTaskInvalid;
    }
}

- (void)startPlayingSilentAudio {
    id<IPATweaksAudioSession> session = IPATweaksAudioSessionShared();
    [session setCategory:kIPATweaksAVCategoryPlayback withOptions:1 error:nil];
    [session setActive:YES error:nil];
    if (self.audioPlayer) {
        [self.audioPlayer play];
        self.playbackRunning = [self.audioPlayer isPlaying];
    } else {
        NSData *wav = [[NSData alloc] initWithBase64EncodedString:
    @"UklGRkZWAABXQVZFZm10IBAAAAABAAEAIlYAACJWAAABAAgAZGF0YSJWAACAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA"
    @"gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIA="
            options:NSDataBase64DecodingIgnoreUnknownCharacters];
        if (wav) {
            Class pc = IPATweaksAVClass("AVAudioPlayer");
            id p = pc ? [pc alloc] : nil;
            p = p ? ((id (*)(id, SEL, NSData *, NSError **))objc_msgSend)(p, sel_registerName("initWithData:error:"), wav, NULL) : nil;
            self.audioPlayer = p;
            [self.audioPlayer setVolume:1.0f];
            [self.audioPlayer setNumberOfLoops:-1];
            [self.audioPlayer prepareToPlay];
            [self.audioPlayer play];
            self.playbackRunning = [self.audioPlayer isPlaying];
        }
    }
}

- (void)stopPlayingSilentAudio {
    [self.audioPlayer stop];
    self.audioPlayer = nil;
    self.playbackRunning = NO;
}

- (void)handleAudioInterruption:(NSNotification *)n {
    if (!self.isImmortalized) return;
    id<IPATweaksAudioSession> session = IPATweaksAudioSessionShared();
    [session setCategory:kIPATweaksAVCategoryPlayback withOptions:1 error:nil];
    [session setActive:YES error:nil];
    [self.audioPlayer play];
    self.playbackRunning = [self.audioPlayer isPlaying];
}

- (void)handleRouteChange:(NSNotification *)n {
    if (!self.isImmortalized) return;
    id<IPATweaksAudioSession> session = IPATweaksAudioSessionShared();
    [session setCategory:kIPATweaksAVCategoryPlayback withOptions:1 error:nil];
    [session setActive:YES error:nil];
    if (![self.audioPlayer isPlaying]) [self.audioPlayer play];
    self.playbackRunning = [self.audioPlayer isPlaying];
}

- (void)handleMediaServicesReset:(NSNotification *)n {
    if (!self.isImmortalized) return;
    self.audioPlayer = nil;
    [self startPlayingSilentAudio];
}

- (void)applicationDidEnterBackground:(NSNotification *)n {
    if (!self.isImmortalized) return;
    [self beginBackgroundAssertion];
    id<IPATweaksAudioSession> session = IPATweaksAudioSessionShared();
    [session setCategory:kIPATweaksAVCategoryPlayback withOptions:1 error:nil];
    [session setActive:YES error:nil];
    if (self.audioPlayer && [self.audioPlayer isPlaying]) return;
    [self startPlayingSilentAudio];
}

- (void)applicationWillResignActive:(NSNotification *)n {
    if (!self.isImmortalized) return;
    [self beginBackgroundAssertion];
    id<IPATweaksAudioSession> session = IPATweaksAudioSessionShared();
    [session setCategory:kIPATweaksAVCategoryPlayback withOptions:1 error:nil];
    [session setActive:YES error:nil];
    if (self.audioPlayer && [self.audioPlayer isPlaying]) return;
    [self startPlayingSilentAudio];
}

- (void)applicationDidBecomeActive:(NSNotification *)n {
    IPATweaksRefreshBackgroundKeepAlive();
}

@end

static void IPATweaksApplyKeepAliveFromPrefs(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    BOOL on = [d boolForKey:kKeepAliveKey] ?: [d boolForKey:kIPATweaksImmortalizerAltKey];
    [[IPATweaksBackgroundKeepAliveService sharedInstance] applyEnabled:on];
}

static void IPATweaksRefreshBackgroundKeepAlive(void) {
    if ([NSThread isMainThread]) IPATweaksApplyKeepAliveFromPrefs();
    else dispatch_async(dispatch_get_main_queue(), ^{ IPATweaksApplyKeepAliveFromPrefs(); });
}

static BOOL IPATweaksIsBackgroundKeepAliveRunning(void) {
    return [[IPATweaksBackgroundKeepAliveService sharedInstance] isRunning];
}

static IMP gKAOrigSetActive;
static IMP gKAOrigSetActiveOpts;

static BOOL IPATweaksHook_setActive(id self, SEL _cmd, BOOL active, NSError **err) {
    if (!active && IPATweaksIsBackgroundKeepAliveRunning()) {
        if (err) *err = nil;
        return YES;
    }
    return gKAOrigSetActive ? ((BOOL (*)(id, SEL, BOOL, NSError **))gKAOrigSetActive)(self, _cmd, active, err) : YES;
}

static BOOL IPATweaksHook_setActiveOpts(id self, SEL _cmd, BOOL active, NSUInteger opts, NSError **err) {
    if (!active && IPATweaksIsBackgroundKeepAliveRunning()) {
        if (err) *err = nil;
        return YES;
    }
    return gKAOrigSetActiveOpts ? ((BOOL (*)(id, SEL, BOOL, NSUInteger, NSError **))gKAOrigSetActiveOpts)(self, _cmd, active, opts, err) : YES;
}

static void IPATweaksInstallAudioSessionHooks(void) {
    Class c = IPATweaksAVClass("AVAudioSession");
    if (!c) return;
    Method m = class_getInstanceMethod(c, sel_registerName("setActive:error:"));
    if (m) {
        gKAOrigSetActive = method_getImplementation(m);
        method_setImplementation(m, (IMP)IPATweaksHook_setActive);
    }
    m = class_getInstanceMethod(c, sel_registerName("setActive:withOptions:error:"));
    if (m) {
        gKAOrigSetActiveOpts = method_getImplementation(m);
        method_setImplementation(m, (IMP)IPATweaksHook_setActiveOpts);
    }
}

static void IPATweaksKeepAlivePoll(NSUInteger attempt) {
    if (UIApplication.sharedApplication) {
        IPATweaksRefreshBackgroundKeepAlive();
        return;
    }
    if (attempt <= 0x2ed) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20000000ull), dispatch_get_main_queue(), ^{
            IPATweaksKeepAlivePoll(attempt + 1);
        });
    }
}

static void IPATweaksBackgroundKeepAliveBootstrap(void) {
    static dispatch_once_t once, hooksOnce;
    dispatch_once(&once, ^{
        dispatch_once(&hooksOnce, ^{ IPATweaksInstallAudioSessionHooks(); });
        dispatch_async(dispatch_get_main_queue(), ^{ IPATweaksKeepAlivePoll(0); });
    });
}



typedef struct { __unsafe_unretained Class cls; SEL sel; IMP orig; } IPATweaksIMHookEntry;

static IMP  gIMOrigAppState, gIMOrigPostName, gIMOrigPost, gIMOrigSetDelegate, gIMOrigWillPresent;
static BOOL gIMInBackground;
static BOOL gIMEnabled;
static NSUInteger gIMSuppressed;
static NSSet *gIMBgNames;
static IPATweaksIMHookEntry gIMHooks[32];
static NSUInteger gIMHookCount;

static NSInteger IPATweaksRealAppState(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return UIApplicationStateActive;
    if (gIMOrigAppState) return ((NSInteger (*)(id, SEL))gIMOrigAppState)(app, @selector(applicationState));
    return (NSInteger)app.applicationState;
}

// Dọn cache của tweak khi vào nền / thiếu bộ nhớ để tiến trình nhẹ hơn, đỡ bị hệ thống thu hồi khi đang ngủ.
static void AACTrimMemory(void) {
    @try {
        [gKbCache removeAllObjects];
        [gClipImgs removeAllObjects];
    } @catch (__unused id x) {}
}

static BOOL IPATweaksIMIsSuppressedName(NSString *name) {
    if (!name || name.length < 12 || [name characterAtIndex:0] != 'U') return NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gIMBgNames = [[NSSet alloc] initWithObjects:UIApplicationWillResignActiveNotification,
                                                    UIApplicationDidEnterBackgroundNotification,
                                                    UISceneWillDeactivateNotification,
                                                    UISceneDidEnterBackgroundNotification, nil];
    });
    return [gIMBgNames containsObject:name];
}

static void IPATweaksIMTrackState(NSString *name) {
    if (!name || name.length < 12 || [name characterAtIndex:0] != 'U') return;
    if (name == UIApplicationDidEnterBackgroundNotification || [name isEqualToString:UIApplicationDidEnterBackgroundNotification]) {
        if (!gIMInBackground) dispatch_async(dispatch_get_main_queue(), ^{ AACTrimMemory(); });
        gIMInBackground = YES;
    } else if (name == UIApplicationWillEnterForegroundNotification || [name isEqualToString:UIApplicationWillEnterForegroundNotification])
        gIMInBackground = NO;
}

static NSInteger IPATweaksIMHook_applicationState(id self, SEL _cmd) {
    if (gIMEnabled) return UIApplicationStateActive;
    return gIMOrigAppState ? ((NSInteger (*)(id, SEL))gIMOrigAppState)(self, _cmd) : UIApplicationStateActive;
}

static void IPATweaksIMHook_postNameObjUser(id self, SEL _cmd, NSString *name, id obj, NSDictionary *ui) {
    IPATweaksIMTrackState(name);
    if (gIMEnabled && IPATweaksIMIsSuppressedName(name)) {
        gIMSuppressed++;
    } else if (gIMOrigPostName) {
        ((void (*)(id, SEL, id, id, id))gIMOrigPostName)(self, _cmd, name, obj, ui);
    }
}

static void IPATweaksIMHook_postNotification(id self, SEL _cmd, NSNotification *n) {
    if (n) IPATweaksIMTrackState(n.name);
    if (gIMEnabled && n && IPATweaksIMIsSuppressedName(n.name)) {
        gIMSuppressed++;
    } else if (gIMOrigPost) {
        ((void (*)(id, SEL, id))gIMOrigPost)(self, _cmd, n);
    }
}

static void IPATweaksIMHook_willPresent(id self, SEL _cmd, id center, id notification, void (^handler)(NSUInteger)) {
    if (gIMEnabled && gIMInBackground == YES) {
        handler(0x13);
    } else if (gIMOrigWillPresent) {
        ((void (*)(id, SEL, id, id, id))gIMOrigWillPresent)(self, _cmd, center, notification, handler);
    } else {
        handler(0);
    }
}

static void IPATweaksIMHook_setDelegate(id self, SEL _cmd, id delegate) {
    if (gIMOrigSetDelegate) ((void (*)(id, SEL, id))gIMOrigSetDelegate)(self, _cmd, delegate);
    if (!delegate) return;
    Method m = class_getInstanceMethod([delegate class], sel_registerName("userNotificationCenter:willPresentNotification:withCompletionHandler:"));
    if (!m) return;
    IMP imp = method_getImplementation(m);
    if (imp == (IMP)IPATweaksIMHook_willPresent) return;
    gIMOrigWillPresent = imp;
    method_setImplementation(m, (IMP)IPATweaksIMHook_willPresent);
}

static void IPATweaksIMHook_delegateEvent(id self, SEL _cmd, id arg) {
    if (gIMEnabled) { gIMSuppressed++; return; }
    Class cls = object_getClass(self);
    for (NSUInteger i = 0; i < gIMHookCount; i++) {
        if (gIMHooks[i].sel == _cmd && (gIMHooks[i].cls == cls || [self isKindOfClass:gIMHooks[i].cls])) {
            if (gIMHooks[i].orig) ((void (*)(id, SEL, id))gIMHooks[i].orig)(self, _cmd, arg);
            return;
        }
    }
}

static void IPATweaksIMHookInstanceMethod(id obj, SEL sel) {
    if (!obj || !sel || gIMHookCount > 0x1f) return;
    Class cls = object_getClass(obj);
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    IMP imp = method_getImplementation(m);
    if (imp == (IMP)IPATweaksIMHook_delegateEvent) return;
    for (NSUInteger i = 0; i < gIMHookCount; i++)
        if (gIMHooks[i].cls == cls && gIMHooks[i].sel == sel) return;
    if (!class_addMethod(cls, sel, (IMP)IPATweaksIMHook_delegateEvent, method_getTypeEncoding(m)))
        method_setImplementation(m, (IMP)IPATweaksIMHook_delegateEvent);
    gIMHooks[gIMHookCount].cls = cls;
    gIMHooks[gIMHookCount].sel = sel;
    gIMHooks[gIMHookCount].orig = imp;
    gIMHookCount++;
}

static void IPATweaksIMInstallDelegateHooks(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return;
    id del = app.delegate;
    if (del) {
        IPATweaksIMHookInstanceMethod(del, sel_registerName("applicationWillResignActive:"));
        IPATweaksIMHookInstanceMethod(del, sel_registerName("applicationDidEnterBackground:"));
    }
    if ([app respondsToSelector:sel_registerName("connectedScenes")]) {
        for (UIScene *scene in app.connectedScenes) {
            if ([scene respondsToSelector:sel_registerName("delegate")]) {
                id sd = scene.delegate;
                if (sd) {
                    IPATweaksIMHookInstanceMethod(sd, sel_registerName("sceneWillResignActive:"));
                    IPATweaksIMHookInstanceMethod(sd, sel_registerName("sceneDidEnterBackground:"));
                }
            }
        }
    }
}

static void IPATweaksReadImmortalizerPrefs(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    gIMEnabled = [d boolForKey:kKeepAliveKey] ?: [d boolForKey:kIPATweaksImmortalizerAltKey];
    IPATweaksRefreshBackgroundKeepAlive();
}

static void IPATweaksPrefsDarwinCallback(CFNotificationCenterRef c, void *o, CFNotificationName n, const void *obj, CFDictionaryRef u) {
    IPATweaksReadImmortalizerPrefs();
}

static void IPATweaksReplaceMethod(Class c, SEL sel, IMP imp, IMP *orig) {
    Method m = c ? class_getInstanceMethod(c, sel) : NULL;
    if (!m) return;
    *orig = method_getImplementation(m);
    method_setImplementation(m, imp);
}

static void IPATweaksInstallImmortalizerRuntimeHooks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        IPATweaksReplaceMethod(objc_getClass("UIApplication"), sel_registerName("applicationState"),
                               (IMP)IPATweaksIMHook_applicationState, &gIMOrigAppState);
        Class nc = [NSNotificationCenter class];
        IPATweaksReplaceMethod(nc, sel_registerName("postNotificationName:object:userInfo:"),
                               (IMP)IPATweaksIMHook_postNameObjUser, &gIMOrigPostName);
        IPATweaksReplaceMethod(nc, sel_registerName("postNotification:"),
                               (IMP)IPATweaksIMHook_postNotification, &gIMOrigPost);
        IPATweaksReplaceMethod(objc_getClass("UNUserNotificationCenter"), sel_registerName("setDelegate:"),
                               (IMP)IPATweaksIMHook_setDelegate, &gIMOrigSetDelegate);

        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        (void)[center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            gIMInBackground = YES;
            IPATweaksRefreshBackgroundKeepAlive();
        }];
        (void)[center addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            gIMInBackground = NO;
            IPATweaksRefreshBackgroundKeepAlive();
        }];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, IPATweaksPrefsDarwinCallback,
                                        (__bridge CFStringRef)kIPATweaksPrefsNotify, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1000000000ull), dispatch_get_main_queue(), ^{
            IPATweaksIMInstallDelegateHooks();
        });
        IPATweaksReadImmortalizerPrefs();
    });
}

static void IPATweaksSetBackgroundKeepAliveEnabled(BOOL on) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setBool:on forKey:kKeepAliveKey];
    [d setBool:on forKey:kIPATweaksImmortalizerAltKey];
    [d synchronize];
    notify_post(kIPATweaksPrefsNotify.UTF8String);
    IPATweaksRefreshBackgroundKeepAlive();
}


static BOOL gBarHooksDone;

static BOOL AACIsVCClass(Class c) {
    Class vc = UIViewController.class;
    for (Class k = c; k; k = class_getSuperclass(k)) if (k == vc) return YES;
    return NO;
}

static void AACHookBarGetter(Method m, BOOL home) {
    SEL sel = method_getName(m);
    IMP orig = method_getImplementation(m);
    if (!orig) return;
    BOOL (^blk)(id) = ^BOOL(id s) {
        if (home ? gHideHome : gHideSB) return YES;
        return ((BOOL (*)(id, SEL))orig)(s, sel);
    };
    method_setImplementation(m, imp_implementationWithBlock(blk));
}

static void AACScanBarClass(Class c, NSMutableSet *seen) {
    if (!c || !AACIsVCClass(c)) return;
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)c];
    if ([seen containsObject:key]) return;
    [seen addObject:key];
    unsigned int n = 0;
    Method *ml = class_copyMethodList(c, &n);
    if (!ml) return;
    SEL s1 = @selector(prefersStatusBarHidden), s2 = @selector(prefersHomeIndicatorAutoHidden);
    for (unsigned int i = 0; i < n; i++) {
        SEL s = method_getName(ml[i]);
        if (s == s1) AACHookBarGetter(ml[i], NO);
        else if (s == s2) AACHookBarGetter(ml[i], YES);
    }
    free(ml);
}

static void AACInstallBarHooks(void) {
    if (gBarHooksDone || !OnMain()) return;
    gBarHooksDone = YES;
    NSMutableSet *seen = [NSMutableSet new];
    for (NSString *n in @[@"UIViewController", @"UINavigationController", @"UITabBarController",
                          @"UISplitViewController", @"UIPageViewController"])
        AACScanBarClass(NSClassFromString(n), seen);
    NSString *bp = NSBundle.mainBundle.bundlePath;
    NSString *tail = [[bp.stringByDeletingLastPathComponent lastPathComponent] stringByAppendingPathComponent:bp.lastPathComponent];
    const char *needle = tail.UTF8String;
    uint32_t cnt = _dyld_image_count();
    for (uint32_t i = 0; needle && i < cnt; i++) {
        const char *path = _dyld_get_image_name(i);
        if (!path || !strstr(path, needle)) continue;
        unsigned int nc = 0;
        const char **names = objc_copyClassNamesForImage(path, &nc);
        if (!names) continue;
        for (unsigned int j = 0; j < nc; j++) AACScanBarClass(objc_getClass(names[j]), seen);
        free(names);
    }
    Class ac = UIApplication.class;
    SEL l1 = sel_registerName("setStatusBarHidden:");
    Method m1 = class_getInstanceMethod(ac, l1);
    if (m1) {
        IMP o1 = method_getImplementation(m1);
        void (^b1)(id, BOOL) = ^(id a, BOOL h) { ((void (*)(id, SEL, BOOL))o1)(a, l1, gHideSB ? YES : h); };
        method_setImplementation(m1, imp_implementationWithBlock(b1));
    }
    SEL l2 = sel_registerName("setStatusBarHidden:withAnimation:");
    Method m2 = class_getInstanceMethod(ac, l2);
    if (m2) {
        IMP o2 = method_getImplementation(m2);
        void (^b2)(id, BOOL, NSInteger) = ^(id a, BOOL h, NSInteger an) { ((void (*)(id, SEL, BOOL, NSInteger))o2)(a, l2, gHideSB ? YES : h, an); };
        method_setImplementation(m2, imp_implementationWithBlock(b2));
    }
}

static void AACVCWalk(UIViewController *vc, int depth) {
    if (!vc || depth > 14) return;
    [vc setNeedsStatusBarAppearanceUpdate];
    [vc setNeedsUpdateOfHomeIndicatorAutoHidden];
    for (UIViewController *c in [vc.childViewControllers copy]) AACVCWalk(c, depth + 1);
    UIViewController *p = vc.presentedViewController;
    if (p && p.presentingViewController == vc) AACVCWalk(p, depth + 1);
}

static void AACApplySystemBars(void) {
    if (!OnMain()) { dispatch_async(dispatch_get_main_queue(), ^{ AACApplySystemBars(); }); return; }
    if (gHideSB || gHideHome) AACInstallBarHooks();
    if (!gBarHooksDone) return;
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return;
    id vb = [NSBundle.mainBundle objectForInfoDictionaryKey:@"UIViewControllerBasedStatusBarAppearance"];
    BOOL vcBased = [vb respondsToSelector:@selector(boolValue)] ? [vb boolValue] : YES;
    static BOOL legacySet;
    if (!vcBased) {
        SEL l1 = sel_registerName("setStatusBarHidden:");
        if ([app respondsToSelector:l1] && (gHideSB || legacySet)) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(app, l1, gHideSB);
            legacySet = gHideSB;
        }
    }
    for (UIScene *s in app.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in [((UIWindowScene *)s).windows copy]) AACVCWalk(w.rootViewController, 0);
    }
}

static __unsafe_unretained NSBundle *gMainBundleRef;

static NSArray *AACPatchedModes(id orig) {
    NSMutableArray *m = [orig isKindOfClass:NSArray.class] ? [(NSArray *)orig mutableCopy] : [NSMutableArray new];
    if (![m containsObject:@"audio"]) [m addObject:@"audio"];
    return m;
}

static NSDictionary *AACMakePatchedInfo(NSDictionary *d) {
    NSMutableDictionary *m = [d mutableCopy];
    m[@"UIBackgroundModes"] = AACPatchedModes(d[@"UIBackgroundModes"]);
    return m;
}

static NSDictionary *AACPatchedInfo(NSDictionary *d) {
    static NSDictionary *src, *out;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ src = d; out = AACMakePatchedInfo(d); });
    return d == src ? out : AACMakePatchedInfo(d);
}

%hook NSBundle
- (NSDictionary *)infoDictionary {
    NSDictionary *d = %orig;
    if (!gBgDeclare || !d || self != gMainBundleRef) return d;
    return AACPatchedInfo(d);
}
- (id)objectForInfoDictionaryKey:(NSString *)key {
    id r = %orig;
    if (gBgDeclare && self == gMainBundleRef && [key isKindOfClass:NSString.class] && [key isEqualToString:@"UIBackgroundModes"])
        return AACPatchedModes(r);
    return r;
}
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    NSString *r = %orig;
    if (!gExtOn) return r;
    return AACExtLocalized(r, self, __builtin_return_address(0));
}
%end

static BOOL IsFacebookFamily(void) {
    NSBundle *b = NSBundle.mainBundle;
    NSString *bid = [b.bundleIdentifier lowercaseString] ?: @"";
    NSString *exe = [[b objectForInfoDictionaryKey:@"CFBundleExecutable"] lowercaseString] ?: @"";
    return [bid containsString:@"facebook"] || [bid containsString:@"messenger"] ||
           [exe isEqualToString:@"facebook"] || [exe isEqualToString:@"messenger"];
}

static NSUncaughtExceptionHandler *gPrevEH;

static void AACExceptionHandler(NSException *e) {
    @try {
        NSMutableString *t = [NSMutableString stringWithFormat:@"%@: %@\n", e.name, e.reason];
        for (NSString *l in e.callStackSymbols) {
            [t appendFormat:@"%@\n", l];
            if (t.length > 6000) break;
        }
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        [d setObject:t forKey:kCrashKey];
        [d synchronize];
    } @catch (__unused id x) {}
    if (gPrevEH) gPrevEH(e);
}

static void InstallEH(int n) {
    ReinstallSignals();
    NSUncaughtExceptionHandler *cur = NSGetUncaughtExceptionHandler();
    if (cur != AACExceptionHandler) {
        gPrevEH = cur;
        NSSetUncaughtExceptionHandler(AACExceptionHandler);
    }
    if (n < 8) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ InstallEH(n + 1); });
}

static NSString *SigPathStr(void) { return gSigPath[0] ? [NSString stringWithUTF8String:gSigPath] : nil; }

static NSString *PeekCrash(void) {
    NSString *t = [NSUserDefaults.standardUserDefaults stringForKey:kCrashKey];
    NSString *sp = SigPathStr();
    NSString *sg = sp ? [NSString stringWithContentsOfFile:sp encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!t.length && !sg.length) return nil;
    NSMutableString *m = [NSMutableString new];
    if (t.length) [m appendFormat:@"[NSException]\n%@\n", t];
    if (sg.length) [m appendFormat:@"[Signal]\n%@\n", sg];
    return m;
}

static void ClearCrash(void) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kCrashKey];
    NSString *sp = SigPathStr();
    if (sp) [NSFileManager.defaultManager removeItemAtPath:sp error:nil];
}

static void NotifyPrevCrash(int attempt) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSString *t = PeekCrash();
    if (!t.length || [[ud stringForKey:@"AccentColorAll_CrashNotified"] isEqualToString:t]) return;
    UIViewController *top = TopVC();
    if (!top || VCBusy(top)) {
        if (attempt < 12) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ NotifyPrevCrash(attempt + 1); });
        return;
    }
    [ud setObject:t forKey:@"AccentColorAll_CrashNotified"];
    UIPasteboard.generalPasteboard.string = t;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:AACL(@"Lần chạy trước bị crash")
        message:AACL(@"Nhật ký lỗi đã được sao chép. Hãy gửi cho tác giả để khắc phục. Xem lại tại Cài đặt → Lỗi crash lần trước.")
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [top presentViewController:ac animated:YES completion:nil];
}

%ctor {
    @autoreleasepool {
        NSString *bp = NSBundle.mainBundle.bundlePath;
        if (!bp || [bp.pathExtension isEqualToString:@"appex"]) return;
        [NSUserDefaults.standardUserDefaults registerDefaults:@{ kMasterKey: @YES, kKbBarKey: @YES, kKbTopKey: @NO, kKeepAliveKey: @YES,
                                                                 kClipKey: @YES, kCopyLogKey: @NO, kClipAutoKey: @YES, kClipImgKey: @YES,
                                                                 kBgDeclareKey: @YES, kHideSBKey: @NO, kHideHomeKey: @NO,
                                                                 kTouchOnKey: @NO, kTouchRecKey: @NO }];
        AACLangInit();
        InstallSignals();
        InstallEH(0);
        gSafe = IsFacebookFamily();
        gMainBundleRef = NSBundle.mainBundle;
        RefreshCache();
        %init;
        %init(AACContents);
        InstallDockBar();
        @try { AACExtInit(); } @catch (__unused id x) {}
        AACFontSetup();
        AACFontScaleInit();
        AACTouchReload();
        if (gSafe) { %init(AACFacebook); AACInstallCTFontHooks(); }
        AACInstallForceSuggest();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AACInstallForceSuggest(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AACInstallForceSuggest(); });
        KbInstallObservers();
        (void)[NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil
                                                          usingBlock:^(NSNotification *n) { AACTrimMemory(); }];
        dispatch_async(dispatch_get_main_queue(), ^{ @try { AACApplySystemBars(); } @catch (__unused id x) {} });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try { AACApplySystemBars(); } @catch (__unused id x) {}
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try { NotifyPrevCrash(0); } @catch (__unused id x) {}
        });
        IPATweaksBackgroundKeepAliveBootstrap();
        dispatch_async(dispatch_get_main_queue(), ^{ IPATweaksInstallImmortalizerRuntimeHooks(); });
    }
}
