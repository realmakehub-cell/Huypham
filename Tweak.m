
// Credits: Huy Pham
#import <mach-o/dyld.h>
#import <os/proc.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <sys/mman.h>
#import <sys/time.h>
#import <pthread.h>
#import <unistd.h>
#import <execinfo.h>
#import <signal.h>
#import <fcntl.h>
#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMotion/CoreMotion.h>
#import <PhotosUI/PhotosUI.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <CoreMedia/CoreMedia.h>
#import <Security/Security.h>


#pragma mark - Tương thích iOS 13+ (UIAction chỉ có từ iOS 14)
@interface NDBlk : NSObject { @public void (^h)(void); } - (void)fire:(id)s; @end
@implementation NDBlk - (void)fire:(id)s { if (h) h(); } @end
static void NDAdd(UIControl *c, void (^h)(UIAction *a)) {
    // kiểm tra bằng runtime (không dùng @available vì cần thư viện compiler-rt, build Theos bị lỗi ___isOSVersionAtLeast)
    Class ua = NSClassFromString(@"UIAction");
    if (ua && [c respondsToSelector:NSSelectorFromString(@"addAction:forControlEvents:")]) { [c addAction:[ua actionWithHandler:h] forControlEvents:UIControlEventTouchUpInside]; return; }
    NDBlk *k = [NDBlk new]; k->h = ^{ h(nil); };
    objc_setAssociatedObject(c, "ndblk", k, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [c addTarget:k action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
}

static NSMutableString *gLog;
static UIButton *gFpsBtn; static int gWantFPS;
static NSUInteger gTotalReplaced = 0;

static NSString *NDDocFile(NSString *n) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:n];
}
static NSFileHandle *gLiveFH;
static void Log(NSString *s) {
    if (!gLog) gLog = [NSMutableString new];
    [gLog appendFormat:@"%@\n", s];
    @try {   // ghi ra file ngay (để nếu app văng vẫn còn nhật ký của lần chạy đó)
        if (!gLiveFH) { NSString *pth = NDDocFile(@"huypham_live.txt"); if (![NSFileManager.defaultManager fileExistsAtPath:pth]) [NSFileManager.defaultManager createFileAtPath:pth contents:nil attributes:nil]; gLiveFH = [NSFileHandle fileHandleForWritingAtPath:pth]; [gLiveFH seekToEndOfFile]; }
        if (gLiveFH.offsetInFile < 300000) [gLiveFH writeData:[[s stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    } @catch (NSException *e) {}
    if (gLog.length > 6000) [gLog deleteCharactersInRange:NSMakeRange(0, gLog.length - 4000)];
}
static NSString *LogPath(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:@"huypham_classes.txt"];
}

#pragma mark - Runtime helpers
static long long NumCall(id o, SEL s, BOOL *ok) {
    if (ok) *ok = YES;
    Method m = o ? class_getInstanceMethod(object_getClass(o), s) : NULL;
    if (!m) { if (ok) *ok = NO; return 0; }
    char t[16]; method_getReturnType(m, t, 16);
    switch (t[0]) {
        case 'Q': case 'q': case 'L': case 'l': return ((long long (*)(id, SEL))objc_msgSend)(o, s);
        case 'I': return (long long)((unsigned int (*)(id, SEL))objc_msgSend)(o, s);
        case 'i': return ((int (*)(id, SEL))objc_msgSend)(o, s);
        case 'S': return ((unsigned short (*)(id, SEL))objc_msgSend)(o, s);
        case 's': return ((short (*)(id, SEL))objc_msgSend)(o, s);
        case 'C': return ((unsigned char (*)(id, SEL))objc_msgSend)(o, s);
        case 'c': return ((signed char (*)(id, SEL))objc_msgSend)(o, s);
        case 'B': return ((BOOL (*)(id, SEL))objc_msgSend)(o, s);
    }
    if (ok) *ok = NO; return 0;
}
static long long Num(id o, NSString *sel) { return NumCall(o, NSSelectorFromString(sel), NULL); }
static BOOL Bool(id o, NSString *sel) { return Num(o, sel) != 0; }
static id Obj(id o, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    if (!o || ![o respondsToSelector:s]) return nil;
    Method m = class_getInstanceMethod(object_getClass(o), s);
    char t[16]; method_getReturnType(m, t, 16);
    if (t[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(o, s);
}
static UIWindow *KeyWindow(void) {
    UIApplication *app = UIApplication.sharedApplication; if (!app) return nil;
    Class wsc = NSClassFromString(@"UIWindowScene");
    if (wsc && [app respondsToSelector:NSSelectorFromString(@"connectedScenes")]) {
        UIWindow *fallback = nil;
        for (id sc in [app valueForKey:@"connectedScenes"]) {
            if (![sc isKindOfClass:wsc]) continue;
            for (UIWindow *x in [sc valueForKey:@"windows"]) { if (x.isKeyWindow) return x; if (!fallback && !x.hidden) fallback = x; }
        }
        if (fallback) return fallback;
    }
    UIWindow *w = app.keyWindow; if (w) return w;
    for (UIWindow *x in app.windows) if (!x.hidden) return x;
    return app.windows.firstObject;
}
static UIViewController *FindVC(Class cls, UIViewController *vc, int d) {
    if (!vc || !cls || d > 14) return nil;
    if ([vc isKindOfClass:cls]) return vc;
    UIViewController *r = FindVC(cls, vc.presentedViewController, d + 1);
    if (r) return r;
    for (UIViewController *c in vc.childViewControllers) { r = FindVC(cls, c, d + 1); if (r) return r; }
    return nil;
}
static UIViewController *TopVC(void) {
    UIViewController *t = KeyWindow().rootViewController;
    while (t.presentedViewController) t = t.presentedViewController;
    return t;
}

#pragma mark - QR hooks + bulk plumbing
static BOOL gChain = NO; static BOOL gBulk = NO, gBulkCancel = NO, gBulkDone = NO;
static __weak id gBulkWiz, gMgr;
static id gPickedQR, gValidQR;
static NSString *const kFit = @"Trùng khớp";
static BOOL gArm = NO, gFilling = NO, gSetupHooked = NO, gCapturing = NO;
typedef id (*SetupFn)(id, SEL, id, unsigned long long, long long, BOOL);
static IMP o_setup;
typedef id (*VidFn)(id, SEL, id, unsigned long long, float, BOOL);
static IMP o_vid; static id gVidAsset; static float gVidVol; static BOOL gVidMulti;
static id h_vid(id self, SEL _cmd, id asset, unsigned long long num, float vol, BOOL multi);
typedef void (^FillDone)(NSDictionary *);
static void FillLayersAsync(id engine, id image, unsigned long long srcNum, long long srcType, BOOL clear, double gap, FillDone fin);
static void FillVideoAsync(id engine, id asset, unsigned long long srcNum, float vol, BOOL multi, double gap, FillDone fin);
static void ArmDone(NSDictionary *r);

#pragma mark history
static NSMutableArray *gHist;
static NSData *gLastImg; static NSString *gLastImgCode;
static BOOL gExporting; static NSString *gExpCode; static id gExpImg;
static IMP o_shareCode, o_shareImg, o_savePlist;
static NSArray *gPendImgs, *gPendCodes;
static NSDictionary *gPinMap; static NSSet *gPinSkip; static BOOL gPause3D;
static NSMutableDictionary *gMediaSet;   // bộ code đang dùng: ảnh thay đã lưu theo bộ
static NSMutableDictionary *gPinLast;
static NSString *HistPath(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:@"huypham_codes.json"];
}
static void HistLoad(void) {
    if (gHist) return;
    gHist = [NSMutableArray array];
    NSData *d = [NSData dataWithContentsOfFile:HistPath()];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if ([j isKindOfClass:[NSArray class]]) for (id e in j) if ([e isKindOfClass:[NSDictionary class]]) [gHist addObject:[e mutableCopy]];
}
static void HistSave(void) {
    NSData *d = gHist ? [NSJSONSerialization dataWithJSONObject:gHist options:0 error:nil] : nil;
    if (d) [d writeToFile:HistPath() atomically:YES];
}
static NSMutableDictionary *HistFind(NSString *code) {
    HistLoad();
    for (NSMutableDictionary *e in gHist) if ([e[@"code"] isEqualToString:code]) return e;
    return nil;
}
static NSString *ImgDir(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *d = [doc stringByAppendingPathComponent:@"huypham_qr"];
    [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
static NSString *ImgBase(NSString *code) {
    unsigned long long h = 1469598103934665603ULL;
    for (const unsigned char *p = (const unsigned char *)code.UTF8String; p && *p; p++) { h ^= *p; h *= 1099511628211ULL; }
    return [NSString stringWithFormat:@"%016llx", h];
}
static NSString *ImgPath(NSString *code) { return [[ImgDir() stringByAppendingPathComponent:ImgBase(code)] stringByAppendingString:@".jpg"]; }
static NSString *ThumbPath(NSString *code) { return [[ImgDir() stringByAppendingPathComponent:ImgBase(code)] stringByAppendingString:@"_t.jpg"]; }
// Preset (dữ liệu QR đã tải) lưu lại: lần sau nhập lại cùng code thì bỏ qua bộ chọn QR + tải mạng
static NSMutableDictionary *gDataCache; static BOOL gReplay;
static NSString *CachePath(NSString *code) { return [[ImgDir() stringByAppendingPathComponent:ImgBase(code)] stringByAppendingString:@".preset"]; }
static NSData *CacheGet(NSString *code) {
    if (![code isKindOfClass:[NSString class]] || !code.length) return nil;
    NSData *d = gDataCache[code]; if (d.length) return d;
    d = [NSData dataWithContentsOfFile:CachePath(code)];
    if (d.length) { if (!gDataCache) gDataCache = [NSMutableDictionary dictionary]; gDataCache[code] = d; return d; }
    return nil;
}
static void CachePut(NSString *code, NSData *d) {
    if (![code isKindOfClass:[NSString class]] || !code.length || ![d isKindOfClass:[NSData class]] || !d.length) return;
    if (!gDataCache) gDataCache = [NSMutableDictionary dictionary];
    gDataCache[code] = d; [d writeToFile:CachePath(code) atomically:YES];
}
static void CacheDrop(NSString *code) {
    if (![code isKindOfClass:[NSString class]]) return;
    [gDataCache removeObjectForKey:code]; [[NSFileManager defaultManager] removeItemAtPath:CachePath(code) error:nil];
}
// Ảnh người dùng chọn: xoay đúng chiều + thu về tối đa maxSide px (decode 1 lần, dùng cho mọi layer/Scene)
static UIImage *NormImage(NSData *d, CGFloat maxSide) {
    UIImage *u = [UIImage imageWithData:d]; if (!u) return nil;
    CGSize sz = u.size; CGFloat k = MIN((CGFloat)1, maxSide / MAX(MAX(sz.width, sz.height), (CGFloat)1));
    if (k >= 1 && u.imageOrientation == UIImageOrientationUp) return u;
    CGSize ns = CGSizeMake(MAX((CGFloat)1, floor(sz.width * k)), MAX((CGFloat)1, floor(sz.height * k)));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 1; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:ns format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { [u drawInRect:CGRectMake(0, 0, ns.width, ns.height)]; }];
}
static void ImgRemove(NSString *code) {
    if (![code isKindOfClass:[NSString class]]) return;
    [[NSFileManager defaultManager] removeItemAtPath:CachePath(code) error:nil]; [gDataCache removeObjectForKey:code];
    [[NSFileManager defaultManager] removeItemAtPath:ImgPath(code) error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:ThumbPath(code) error:nil];
}
static void SaveImg(NSString *code, NSData *img) {
    if (!code.length || !img.length) return;
    UIImage *ui = [UIImage imageWithData:img]; if (!ui) return;
    CGFloat pw = ui.size.width * ui.scale, ph = ui.size.height * ui.scale;
    CGFloat k = MIN(1.0, 1280.0 / MAX(MAX(pw, ph), 1));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 1; f.opaque = YES;
    UIImage *big = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(pw * k, ph * k) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0, 0, pw * k, ph * k)); [ui drawInRect:CGRectMake(0, 0, pw * k, ph * k)];
    }];
    [UIImageJPEGRepresentation(big, 0.9) writeToFile:ImgPath(code) atomically:YES];
    UIGraphicsImageRendererFormat *f2 = [UIGraphicsImageRendererFormat defaultFormat]; f2.scale = 2; f2.opaque = YES;
    UIImage *th = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(44, 44) format:f2] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0, 0, 44, 44));
        CGFloat m = MAX(pw, ph) ?: 1, w = pw / m * 44, h = ph / m * 44;
        [ui drawInRect:CGRectMake((44 - w) / 2, (44 - h) / 2, w, h)];
    }];
    [UIImageJPEGRepresentation(th, 0.85) writeToFile:ThumbPath(code) atomically:YES];
}
static void HistAdd(NSString *code, long long scene) {
    if (![code isKindOfClass:[NSString class]] || !code.length) return;
    NSMutableDictionary *e = HistFind(code);
    if (e) { e[@"n"] = @([e[@"n"] integerValue] + 1); [gHist removeObject:e]; }
    else e = [@{@"code": code, @"n": @1} mutableCopy];
    e[@"ts"] = @([[NSDate date] timeIntervalSince1970]); e[@"scene"] = @(scene);
    [gHist insertObject:e atIndex:0];
    while (gHist.count > 500) { ImgRemove(gHist.lastObject[@"code"]); [gHist removeLastObject]; }
    HistSave();
}
static void HistAddOut(NSString *code, long long scene, id img) {
    HistAdd(code, scene);
    NSMutableDictionary *e = HistFind(code); if (e) { e[@"out"] = @YES; HistSave(); }
    NSData *d = [img isKindOfClass:[NSData class]] ? img : ([img isKindOfClass:[UIImage class]] ? UIImageJPEGRepresentation(img, 0.95) : nil);
    if (d) SaveImg(code, d);
}
static NSString *ReadCode(NSData *img) {
    id m = gMgr;
    if (!m) {
        static id solo; static dispatch_once_t once;
        dispatch_once(&once, ^{ Class c = NSClassFromString(@"QRCodeManager"); if (c) { @try { solo = [[c alloc] init]; } @catch (NSException *e) {} } });
        m = solo;
    }
    NSString *code = nil;
    SEL rs = NSSelectorFromString(@"readQRCode:");
    if (m && [m respondsToSelector:rs]) {
        @try { id r = ((id (*)(id, SEL, id))objc_msgSend)(m, rs, img); if ([r isKindOfClass:[NSString class]]) code = r; } @catch (NSException *e) {}
    }
    if (!code.length) {
        CIImage *ci = [[CIImage alloc] initWithData:img];
        CIDetector *d = ci ? [CIDetector detectorOfType:CIDetectorTypeQRCode context:nil options:@{CIDetectorAccuracy: CIDetectorAccuracyHigh}] : nil;
        for (CIFeature *f in [d featuresInImage:ci]) if ([f isKindOfClass:[CIQRCodeFeature class]]) { code = ((CIQRCodeFeature *)f).messageString; break; }
    }
    return code.length ? code : nil;
}

static NSString *Desc(id o) {
    if (!o) return @"nil";
    if ([o isKindOfClass:[NSString class]]) { NSString *t = o; return [NSString stringWithFormat:@"NSString(%lu) \"%@\"", (unsigned long)t.length, t.length > 200 ? [t substringToIndex:200] : t]; }
    if ([o isKindOfClass:[NSData class]]) return [NSString stringWithFormat:@"NSData %lu bytes", (unsigned long)[(NSData *)o length]];
    if ([o isKindOfClass:[NSDictionary class]]) return [NSString stringWithFormat:@"NSDictionary keys=%@", [[(NSDictionary *)o allKeys] subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)30, [(NSDictionary *)o count]))]];
    if ([o isKindOfClass:[UIImage class]]) return [NSString stringWithFormat:@"UIImage %@", NSStringFromCGSize([(UIImage *)o size])];
    NSString *d = [o description];
    return [NSString stringWithFormat:@"%@ %@", NSStringFromClass([o class]), d.length > 160 ? [d substringToIndex:160] : d];
}
struct NDBlkDesc { unsigned long reserved, size; };
struct NDBlk { void *isa; int flags; int reserved; void *invoke; struct NDBlkDesc *desc; };
static const char *BlockSig(id blk) {
    if (!blk) return NULL;
    struct NDBlk *b = (__bridge struct NDBlk *)blk;
    if (!(b->flags & (1 << 30))) return NULL;
    uint8_t *p = (uint8_t *)b->desc + 2 * sizeof(unsigned long);
    if (b->flags & (1 << 25)) p += 2 * sizeof(void *);
    return *(const char **)p;
}
static unsigned long long IvarU64(id o, const char *name) {
    Ivar iv = class_getInstanceVariable([o class], name);
    if (!iv) return ULLONG_MAX;
    return *(unsigned long long *)((uint8_t *)(__bridge void *)o + ivar_getOffset(iv));
}
static void After(double s, void (^b)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}
@interface NDWait : NSObject { @public BOOL (^cond)(void); void (^done)(BOOL); NSDate *end; }
- (void)tick;
@end
@implementation NDWait
- (void)tick {
    if (cond()) { done(YES); return; }
    if (end.timeIntervalSinceNow < 0) { done(NO); return; }
    [self performSelector:@selector(tick) withObject:nil afterDelay:0.004];
}
@end
static void WaitFor(BOOL (^cond)(void), NSTimeInterval timeout, void (^done)(BOOL ok)) {
    NDWait *w = [NDWait new];
    w->cond = cond; w->done = done; w->end = [NSDate dateWithTimeIntervalSinceNow:timeout];
    [w tick];
}

static IMP o_read, o_sel, o_imp, o_new, o_start, o_setDel, o_apInit;
static id h_read(id self, SEL _cmd, id a) {
    id r = ((id (*)(id, SEL, id))o_read)(self, _cmd, a);
    Log([NSString stringWithFormat:@"[QR] readQRCode: arg=%@ -> %@", Desc(a), Desc(r)]);
    return r;
}
static void h_sel(id self, SEL _cmd, id a, id b) {
    if ([a isKindOfClass:[NSString class]] && [b isKindOfClass:[NSData class]]) { gLastImgCode = a; gLastImg = b; }
    Log([NSString stringWithFormat:@"[QR] selectedCode:%@ withImageData:%@", Desc(a), Desc(b)]);
    ((void (*)(id, SEL, id, id))o_sel)(self, _cmd, a, b);
}
static NSString *gImpCode;
static void h_imp(id self, SEL _cmd, id a, id b) {
    if ([b isKindOfClass:[NSString class]]) gImpCode = b;
    Log([NSString stringWithFormat:@"[QR] importedData:%@ code:%@ | sceneIndex=%lld", Desc(a), Desc(b), Num(self, @"sceneIndex")]);
    if ([b isKindOfClass:[NSString class]]) HistAdd(b, Num(self, @"sceneIndex") + 1);
    if (!gReplay && [a isKindOfClass:[NSData class]]) CachePut(b, a);
    ((void (*)(id, SEL, id, id))o_imp)(self, _cmd, a, b);
}
static void h_new(id self, SEL _cmd, id a, id b, long long q) {
    Log([NSString stringWithFormat:@"[QR] importNewPreset keyFrameAction:%@ qrDurationInFrames:%lld | sceneIndex=%lld", Desc(b), q, Num(self, @"sceneIndex")]);
    ((void (*)(id, SEL, id, id, long long))o_new)(self, _cmd, a, b, q);
}
// Chế độ bulk: bỏ qua hộp hỏi co giãn, nhập thẳng với "Trùng khớp"
static void h_start(id self, SEL _cmd, id a) {
    Log([NSString stringWithFormat:@"[QR] startImport:%@ | bulk=%d", Desc(a), (int)(gBulk && self == gBulkWiz)]);
    if (gBulk && o_new && self == gBulkWiz && [a isKindOfClass:[NSDictionary class]]) {
        long long dur = 0;
        SEL g = NSSelectorFromString(@"getQRDurationInFrames:");
        if ([self respondsToSelector:g]) dur = ((long long (*)(id, SEL, id))objc_msgSend)(self, g, a);
        if (dur <= 0) dur = [a[@"maxFrames"] longLongValue];
        @try {
            ((void (*)(id, SEL, id, id, long long))o_new)(self, NSSelectorFromString(@"importNewPreset:keyFrameAction:qrDurationInFrames:"), a, kFit, dur);
        } @catch (NSException *e) { Log([NSString stringWithFormat:@"[bulk] importNewPreset lỗi: %@", e]); }
        gBulkDone = YES;
        return;
    }
    ((void (*)(id, SEL, id))o_start)(self, _cmd, a);
}
static void h_setDel(id self, SEL _cmd, id d) {
    if (d) gMgr = self;
    ((void (*)(id, SEL, id))o_setDel)(self, _cmd, d);
}
static id h_apInit(id self, SEL _cmd, id ctx, id valid, id picked) {
    gValidQR = [valid copy]; gPickedQR = [picked copy];
    const char *sg = BlockSig(picked);
    Log([NSString stringWithFormat:@"[QR] picker init pickedQR sig=%s", sg ? sg : "?"]);
    return ((id (*)(id, SEL, id, id, id))o_apInit)(self, _cmd, ctx, valid, picked);
}
// Khi người dùng thay ảnh ở bảng của app, tự thay luôn các layer ảnh còn lại
static void (^gCapCB)(UIImage *img);
static int NDRedirect(id eng, unsigned long long num, BOOL vid, unsigned long long *outN, long long *outT);
static void SetProg(NSString *t);
static void QuickToast(NSString *msg);
static id h_setup(id self, SEL _cmd, id image, unsigned long long num, long long type, BOOL clear) {
    id ret = ((SetupFn)o_setup)(self, _cmd, image, num, type, clear);
    if (!gArm || gFilling || ![image isKindOfClass:[UIImage class]]) return ret;
    gFilling = YES; gArm = NO; UIImage *im0 = image;
    // thay từng layer một (có nghỉ giữa các layer) để engine kịp nạp, thay cùng lúc dễ làm hình bị lỗi
    FillLayersAsync(self, image, num, type, clear, gBulk ? 0.008 : 0.03, ^(NSDictionary *r) {
        gFilling = NO;
        void (^cb)(UIImage *) = gCapCB; gCapCB = nil;
        if (cb) { cb(im0); return; }
        ArmDone(r);
    });
    return ret;
}
static IMP o_pm1, o_pm2, o_oneTime, o_impConf;
static void h_pm1(id self, SEL _cmd, id a, id b) { if (gBulk) { Log([NSString stringWithFormat:@"[bulk] chặn showPopupMessage: %@", Desc(a)]); return; } ((void (*)(id, SEL, id, id))o_pm1)(self, _cmd, a, b); }
static void h_pm2(id self, SEL _cmd, id a, id b) { if (gBulk) { Log([NSString stringWithFormat:@"[bulk] chặn showPopupMessage: %@", Desc(a)]); return; } ((void (*)(id, SEL, id, id))o_pm2)(self, _cmd, a, b); }
static void h_oneTime(id self, SEL _cmd) { if (gBulk) { Log(@"[bulk] chặn popup hướng dẫn"); return; } ((void (*)(id, SEL))o_oneTime)(self, _cmd); }
static BOOL h_impConf(id self, SEL _cmd) { if (gBulk) return NO; return ((BOOL (*)(id, SEL))o_impConf)(self, _cmd); }
static void h_shareCode(id self, SEL _cmd, id a) {
    Log([NSString stringWithFormat:@"[QR] shareQRCode:%@ | exporting=%d", Desc(a), (int)gExporting]);
    if (gExporting && [a isKindOfClass:[NSString class]] && !gExpCode) gExpCode = a;
    ((void (*)(id, SEL, id))o_shareCode)(self, _cmd, a);
}
static void h_shareImg(id self, SEL _cmd, id img, id code) {
    Log([NSString stringWithFormat:@"[QR] shareQRImage:%@ forCode:%@ | exporting=%d", Desc(img), Desc(code), (int)gExporting]);
    if (gExporting) { // đang tạo code hàng loạt: chỉ ghi lại code + ảnh, không bật bảng chia sẻ
        if ([code isKindOfClass:[NSString class]]) gExpCode = code;
        gExpImg = img; return;
    }
    ((void (*)(id, SEL, id, id))o_shareImg)(self, _cmd, img, code);
}
static void h_savePlist(id self, SEL _cmd, id code, id desc) {
    Log([NSString stringWithFormat:@"[QR] saveCodeToPlist:%@ desc:%@ | exporting=%d", Desc(code), Desc(desc), (int)gExporting]);
    if (gExporting && [code isKindOfClass:[NSString class]] && !gExpCode) gExpCode = code;
    ((void (*)(id, SEL, id, id))o_savePlist)(self, _cmd, code, desc);
}
static void InstallSetupHook(void) {
    if (gSetupHooked) return;
    Class c = objc_getClass("MultiLayerEngine");
    SEL sel = NSSelectorFromString(@"setupImage:layerNum:layerType:clearMask:");
    Method m = c ? class_getInstanceMethod(c, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != 6) { Log(@"hook setupImage: không thấy hàm"); return; }
    char rt[32], t[32];
    method_getReturnType(m, rt, 32);
    if (rt[0] != '@') { Log([NSString stringWithFormat:@"hook setupImage: kiểu trả về lạ (%s)", rt]); return; }
    for (unsigned i = 2; i < 6; i++) {
        method_getArgumentType(m, i, t, 32);
        if (t[0] == 'f' || t[0] == 'd' || t[0] == '{') { Log(@"hook setupImage: kiểu tham số lạ"); return; }
    }
    o_setup = method_setImplementation(m, (IMP)h_setup);
    gSetupHooked = YES;
    Log([NSString stringWithFormat:@"hook setupImage ok: %s", method_getTypeEncoding(m)]);
    { Method mv = class_getInstanceMethod(c, NSSelectorFromString(@"setupVideoLayer:forLayer:withInitialVolume:multiCheck:"));
      const char *te = mv ? method_getTypeEncoding(mv) : NULL;
      if (mv && te && !strncmp(te, "@40@0:8@16Q24f32B36", 19) && !o_vid) { o_vid = method_setImplementation(mv, (IMP)h_vid); Log(@"hook setupVideoLayer ok"); }
      else Log([NSString stringWithFormat:@"hook setupVideoLayer: không dùng được (%s)", te ?: "không thấy"]); }
}
// Đo thời gian từng bước của "Tạo" để biết thời gian đang tốn ở đâu (xem trong Nhật ký)
static int gFdHits; // số lần ép fps khi xuất
static void ExportBannerUpdate(float p);
static void ExportBannerHide(void);
static IMP o_ex0, o_ex1, o_ex2, o_ex3;
static void h_ex0(id self, SEL _cmd, float p) { ExportBannerUpdate(p); ((void (*)(id, SEL, float))o_ex0)(self, _cmd, p); }
static void h_ex1(id self, SEL _cmd) { ExportBannerHide(); ((void (*)(id, SEL))o_ex1)(self, _cmd); }
static void h_ex2(id self, SEL _cmd) { ExportBannerHide(); ((void (*)(id, SEL))o_ex2)(self, _cmd); }
static void h_ex3(id self, SEL _cmd, id a) { ExportBannerHide(); ((void (*)(id, SEL, id))o_ex3)(self, _cmd, a); }
static IMP o_tm0, o_tm1, o_tm2, o_tm3, o_tm4; static CFAbsoluteTime gTm0;
static void TmLog(const char *n) { if (gBulk) Log([NSString stringWithFormat:@"[tạo] %@ +%.2fs", [NSString stringWithUTF8String:n] ?: @"?", gTm0 ? CFAbsoluteTimeGetCurrent() - gTm0 : 0.0]); }
// Đo bên trong bước dựng video của engine: bao nhiêu khung, mỗi hàm tốn bao lâu, chạy ở luồng nào
static IMP o_e1, o_e2, o_e3, o_e4, o_e5; static double gEt[4]; static int gEn[4]; static BOOL gEbg[4];
#define ENG_TIMED(IDX, FN, OIMP) static void FN(id self, SEL _cmd, long long f) { CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); ((void (*)(id, SEL, long long))OIMP)(self, _cmd, f); gEt[IDX] += CFAbsoluteTimeGetCurrent() - t0; gEn[IDX]++; if (![NSThread isMainThread]) gEbg[IDX] = YES; }
ENG_TIMED(0, h_e1, o_e1) ENG_TIMED(1, h_e2, o_e2) ENG_TIMED(2, h_e3, o_e3) ENG_TIMED(3, h_e4, o_e4)
static void TmLog(const char *n);
static void h_e5(id self, SEL _cmd, CMTime d, id ft, id comp) { TmLog("cleanupWriters (bắt đầu)"); ((void (*)(id, SEL, CMTime, id, id))o_e5)(self, _cmd, d, ft, comp); }
static IMP o_e6, o_e7;
// prepLayersForCreate luôn tốn đúng 1.00s -> nghi có lệnh chờ cố định. Bắt các lệnh ngủ/chờ của Foundation trong lúc nó chạy và rút ngắn.
// ====== Chặn các lệnh chờ ở tầng C (sleep/semaphore/...) của app trong lúc prepLayersForCreate, kiểu fishhook ======
static BOOL gInPrep;
typedef struct { const char *name; void *repl; void **orig; } NDRb;
static const struct mach_header *gOwnHdr;
static void ND_RbSection(const struct section_64 *sec, intptr_t slide, const struct nlist_64 *symtab, const char *strtab, const uint32_t *ind, NDRb *rb, int n, BOOL isConst) {
    const uint32_t *isym = ind + sec->reserved1;
    void **bind = (void **)((uintptr_t)slide + sec->addr);
    size_t cnt = sec->size / sizeof(void *); BOOL prot = NO;
    for (size_t i = 0; i < cnt; i++) {
        uint32_t si = isym[i];
        if (si == INDIRECT_SYMBOL_ABS || si == INDIRECT_SYMBOL_LOCAL || si == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) continue;
        const char *nm = strtab + symtab[si].n_un.n_strx; if (nm[0] != '_') continue; nm++;
        for (int k = 0; k < n; k++) {
            if (strcmp(nm, rb[k].name)) continue;
            if (bind[i] == rb[k].repl) continue;
            if (isConst && !prot) { prot = YES; uintptr_t pg = (uintptr_t)bind & ~(uintptr_t)(getpagesize() - 1); if (mprotect((void *)pg, (uintptr_t)bind + sec->size - pg, PROT_READ | PROT_WRITE) != 0) return; }
            if (rb[k].orig && !*rb[k].orig) *rb[k].orig = bind[i];
            bind[i] = rb[k].repl;
        }
    }
}
static void ND_RbImage(const struct mach_header *h, intptr_t slide, NDRb *rb, int n) {
    if (!h || h->magic != MH_MAGIC_64 || h == gOwnHdr) return;
    Dl_info di; if (!dladdr(h, &di) || !di.dli_fname || !strstr(di.dli_fname, ".app/")) return;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)h;
    const struct segment_command_64 *link = NULL; const struct symtab_command *st = NULL; const struct dysymtab_command *dst = NULL;
    uintptr_t cur = (uintptr_t)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, cur += ((const struct load_command *)cur)->cmdsize) {
        const struct load_command *lc = (const struct load_command *)cur;
        if (lc->cmd == LC_SEGMENT_64) { const struct segment_command_64 *sg = (const void *)lc; if (!strcmp(sg->segname, "__LINKEDIT")) link = sg; }
        else if (lc->cmd == LC_SYMTAB) st = (const void *)lc; else if (lc->cmd == LC_DYSYMTAB) dst = (const void *)lc;
    }
    if (!link || !st || !dst || !dst->nindirectsyms) return;
    uintptr_t base = (uintptr_t)slide + link->vmaddr - link->fileoff;
    const struct nlist_64 *symtab = (const void *)(base + st->symoff); const char *strtab = (const char *)(base + st->stroff); const uint32_t *ind = (const void *)(base + dst->indirectsymoff);
    cur = (uintptr_t)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, cur += ((const struct load_command *)cur)->cmdsize) {
        const struct load_command *lc = (const struct load_command *)cur; if (lc->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *sg = (const void *)lc;
        BOOL isConst = !strcmp(sg->segname, "__DATA_CONST"); if (!isConst && strcmp(sg->segname, "__DATA")) continue;
        const struct section_64 *sec = (const void *)(sg + 1);
        for (uint32_t j = 0; j < sg->nsects; j++, sec++) { uint32_t t = sec->flags & SECTION_TYPE; if (t == S_LAZY_SYMBOL_POINTERS || t == S_NON_LAZY_SYMBOL_POINTERS) ND_RbSection(sec, slide, symtab, strtab, ind, rb, n, isConst); }
    }
}
static BOOL InPrepMain(void) { return gInPrep && gBulk && pthread_main_np(); }
static const double kCCut = 0.04;
static int (*o_usleep)(useconds_t); static unsigned (*o_sleep)(unsigned); static int (*o_nanosleep)(const struct timespec *, struct timespec *);
static long (*o_semw)(dispatch_semaphore_t, dispatch_time_t); static long (*o_grpw)(dispatch_group_t, dispatch_time_t);
static int (*o_cndt)(pthread_cond_t *, pthread_mutex_t *, const struct timespec *);
static int h_usleep(useconds_t us) { if (InPrepMain() && us > kCCut * 1e6) { Log([NSString stringWithFormat:@"[chờ] usleep %.2fs -> %.2f", us / 1e6, kCCut]); us = (useconds_t)(kCCut * 1e6); } return o_usleep(us); }
static unsigned h_sleep(unsigned sec) { if (InPrepMain() && sec > 0) { Log([NSString stringWithFormat:@"[chờ] sleep %us -> %.2f", sec, kCCut]); usleep((useconds_t)(kCCut * 1e6)); return 0; } return o_sleep(sec); }
static int h_nanosleep(const struct timespec *rq, struct timespec *rm) {
    if (InPrepMain() && rq) { double d = rq->tv_sec + rq->tv_nsec / 1e9; if (d > kCCut) { Log([NSString stringWithFormat:@"[chờ] nanosleep %.2fs -> %.2f", d, kCCut]); struct timespec t = {0, (long)(kCCut * 1e9)}; return o_nanosleep(&t, rm); } }
    return o_nanosleep(rq, rm);
}
static long h_semw(dispatch_semaphore_t s, dispatch_time_t t) {
    if (!InPrepMain() || t == DISPATCH_TIME_NOW) return o_semw(s, t);
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); BOOL cut = (t != DISPATCH_TIME_FOREVER);
    long r = o_semw(s, cut ? dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCCut * NSEC_PER_SEC)) : t); double d = CFAbsoluteTimeGetCurrent() - t0;
    if (d > 0.02) Log([NSString stringWithFormat:@"[chờ] semaphore_wait %.2fs %@%@", d, r ? @"hết giờ" : @"được báo", cut ? @" (đã rút timeout)" : @" (chờ vô hạn, không rút)"]);
    return r;
}
static long h_grpw(dispatch_group_t g, dispatch_time_t t) {
    if (!InPrepMain() || t == DISPATCH_TIME_NOW) return o_grpw(g, t);
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); BOOL cut = (t != DISPATCH_TIME_FOREVER);
    long r = o_grpw(g, cut ? dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCCut * NSEC_PER_SEC)) : t); double d = CFAbsoluteTimeGetCurrent() - t0;
    if (d > 0.02) Log([NSString stringWithFormat:@"[chờ] group_wait %.2fs %@%@", d, r ? @"hết giờ" : @"được báo", cut ? @" (đã rút timeout)" : @" (chờ vô hạn, không rút)"]);
    return r;
}
static int h_cndt(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *ab) {
    if (!InPrepMain() || !ab) return o_cndt(c, m, ab);
    struct timeval tv; gettimeofday(&tv, NULL); struct timespec ts; ts.tv_sec = tv.tv_sec; ts.tv_nsec = tv.tv_usec * 1000 + (long)(kCCut * 1e9); if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); int r = o_cndt(c, m, &ts); double d = CFAbsoluteTimeGetCurrent() - t0;
    if (d > 0.02) Log([NSString stringWithFormat:@"[chờ] cond_timedwait %.2fs %@ (đã rút timeout)", d, r ? @"hết giờ" : @"được báo"]);
    return r;
}
static void CWaitHooksInstall(void) {
    static BOOL done; if (done) return; done = YES;
    Dl_info di; if (dladdr((void *)&CWaitHooksInstall, &di)) gOwnHdr = (const struct mach_header *)di.dli_fbase;
    static NDRb rb[6];
    rb[0] = (NDRb){"usleep", (void *)h_usleep, (void **)&o_usleep}; rb[1] = (NDRb){"sleep", (void *)h_sleep, (void **)&o_sleep}; rb[2] = (NDRb){"nanosleep", (void *)h_nanosleep, (void **)&o_nanosleep};
    rb[3] = (NDRb){"dispatch_semaphore_wait", (void *)h_semw, (void **)&o_semw}; rb[4] = (NDRb){"dispatch_group_wait", (void *)h_grpw, (void **)&o_grpw}; rb[5] = (NDRb){"pthread_cond_timedwait", (void *)h_cndt, (void **)&o_cndt};
    uint32_t cnt = _dyld_image_count(), hit = 0;
    for (uint32_t i = 0; i < cnt; i++) { ND_RbImage(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i), rb, 6); }
    for (int k = 0; k < 6; k++) if (*rb[k].orig) hit++;
    // hàm nào app không gọi trực tiếp thì orig còn trống -> lấy bản gốc để hook không bao giờ gọi NULL
    if (!o_usleep) o_usleep = dlsym(RTLD_DEFAULT, "usleep"); if (!o_sleep) o_sleep = dlsym(RTLD_DEFAULT, "sleep"); if (!o_nanosleep) o_nanosleep = dlsym(RTLD_DEFAULT, "nanosleep");
    if (!o_semw) o_semw = dlsym(RTLD_DEFAULT, "dispatch_semaphore_wait"); if (!o_grpw) o_grpw = dlsym(RTLD_DEFAULT, "dispatch_group_wait"); if (!o_cndt) o_cndt = dlsym(RTLD_DEFAULT, "pthread_cond_timedwait");
    Log([NSString stringWithFormat:@"[chờ] chặn lệnh chờ C: %u/6 hàm được app gọi trực tiếp", hit]);
}

// Tìm xem địa chỉ code thuộc hàm ObjC nào của Video Star (để biết vòng chờ nằm ở đâu)
static NSString *NDWhere(uintptr_t ra) {
    static const char *cls[] = {"MultiLayerEngine", "MultiLayerWizEffectVC", "MultiLayerNavController", "VideoReviewEditVC", NULL};
    uintptr_t best = 0; NSString *name = nil;
    for (int i = 0; cls[i]; i++) {
        Class c = objc_getClass(cls[i]); if (!c) continue;
        for (int meta = 0; meta < 2; meta++) {
            Class k = meta ? object_getClass(c) : c; unsigned n = 0; Method *ms = class_copyMethodList(k, &n);
            for (unsigned j = 0; j < n; j++) { uintptr_t ip = (uintptr_t)method_getImplementation(ms[j]); if (ip <= ra && ip > best) { best = ip; name = [NSString stringWithFormat:@"%c[%s %@]+%lu", meta ? '+' : '-', cls[i], NSStringFromSelector(method_getName(ms[j])), (unsigned long)(ra - ip)]; } }
            free(ms);
        }
    }
    if (name && ra - best > 0x6000) name = nil;
    if (!name) { Dl_info di; if (dladdr((void *)ra, &di) && di.dli_fname) name = [NSString stringWithFormat:@"%s+0x%lx", strrchr(di.dli_fname, '/') ? strrchr(di.dli_fname, '/') + 1 : di.dli_fname, (unsigned long)(ra - (uintptr_t)di.dli_fbase)]; }
    return name ?: @"?";
}
static void NDLogStack(const char *tag) {
    static int shown; if (shown >= 3) return; shown++;
    NSArray *a = [NSThread callStackReturnAddresses]; NSMutableString *o = [NSMutableString stringWithFormat:@"[chờ] %s gọi từ:", tag];
    for (NSUInteger i = 1; i < a.count && i < 9; i++) [o appendFormat:@"\n   %@", NDWhere([a[i] unsignedLongValue])];
    Log(o);
}
static IMP o_sl1, o_sl2, o_sl3; static const double kSleepCut = 0.03; static int gSlCnt; static double gSlSaved;
static void h_sl1(id self, SEL _cmd, double t) {
    if (gInPrep && gBulk && t > kSleepCut) { NDLogStack("NSThread sleep"); gSlCnt++; gSlSaved += t - kSleepCut; t = kSleepCut; }
    ((void (*)(id, SEL, double))o_sl1)(self, _cmd, t);
}
static void h_sl2(id self, SEL _cmd, NSDate *d) {
    if (gInPrep && gBulk) { double t = d.timeIntervalSinceNow; if (t > kSleepCut) { Log([NSString stringWithFormat:@"[chờ] NSThread sleepUntilDate (%.2fs) -> rút còn %.2f", t, kSleepCut]); d = [NSDate dateWithTimeIntervalSinceNow:kSleepCut]; } }
    ((void (*)(id, SEL, id))o_sl2)(self, _cmd, d);
}
static void h_sl3(id self, SEL _cmd, NSDate *d) {
    if (gInPrep && gBulk) { double t = d.timeIntervalSinceNow; if (t > kSleepCut) { Log([NSString stringWithFormat:@"[chờ] NSRunLoop runUntilDate (%.2fs) -> rút còn %.2f", t, kSleepCut]); d = [NSDate dateWithTimeIntervalSinceNow:kSleepCut]; } }
    ((void (*)(id, SEL, id))o_sl3)(self, _cmd, d);
}
static void HookClassM(Class c, SEL sel, IMP imp, IMP *store) { Method m = class_getClassMethod(c, sel); if (m) *store = method_setImplementation(m, imp); }
static void SleepHooksInstall(void) {
    static BOOL done; if (done) return; done = YES;
    HookClassM([NSThread class], @selector(sleepForTimeInterval:), (IMP)h_sl1, &o_sl1);
    HookClassM([NSThread class], @selector(sleepUntilDate:), (IMP)h_sl2, &o_sl2);
    Method m = class_getInstanceMethod([NSRunLoop class], @selector(runUntilDate:)); if (m) o_sl3 = method_setImplementation(m, (IMP)h_sl3);
}
// Giả thuyết: prepLayersForCreate chờ "asset đã nạp" của từng lớp; lớp trống không có asset nên không bao giờ "đã nạp" -> chờ hết thời gian chờ tối đa.
// Lớp không có asset thì không có gì để chờ -> báo đã nạp xong.
static IMP o_ahl; static unsigned char gAhlSeen[256]; static int gAhlSkipped; static double gAhlT0[256], gAhlT1[256]; static NSString *gAhlWhat[256];
static BOOL h_ahl(id self, SEL _cmd, unsigned long long n) {
    BOOL r = ((BOOL (*)(id, SEL, unsigned long long))o_ahl)(self, _cmd, n);
    if (!gInPrep || !gBulk || n > 255) return r;
    double now = CFAbsoluteTimeGetCurrent(); if (!gAhlT0[n]) gAhlT0[n] = now;
    id a = nil;
    if (!r || !gAhlWhat[n]) a = ((id (*)(id, SEL, unsigned long long))objc_msgSend)(self, NSSelectorFromString(@"assetForLayer:"), n);
    if (!gAhlWhat[n]) {
        NSString *d = a ? NSStringFromClass([a class]) : @"trống";
        if ([a respondsToSelector:@selector(URL)]) { NSURL *u = [a performSelector:@selector(URL)]; if ([u isKindOfClass:[NSURL class]]) d = [d stringByAppendingFormat:@" %@", u.lastPathComponent]; }
        gAhlWhat[n] = d;
    }
    if (!r && !a) { gAhlSkipped++; gAhlSeen[n] = 1; r = YES; }
    if (r && !gAhlT1[n]) gAhlT1[n] = now;
    return r;
}
static void h_e6(id self, SEL _cmd) { memset(gAhlSeen, 0, sizeof gAhlSeen); memset(gAhlT0, 0, sizeof gAhlT0); memset(gAhlT1, 0, sizeof gAhlT1); for (int i = 0; i < 256; i++) gAhlWhat[i] = nil; gAhlSkipped = 0; gSlCnt = 0; gSlSaved = 0; TmLog("prepLayersForCreate (vào)"); SleepHooksInstall(); CWaitHooksInstall(); gInPrep = YES; ((void (*)(id, SEL))o_e6)(self, _cmd); gInPrep = NO; TmLog("prepLayersForCreate (ra)"); Log([NSString stringWithFormat:@"[chờ] rút %d lần ngủ (tiết kiệm tối đa %.1fs), bỏ chờ lớp trống %d lần", gSlCnt, gSlSaved, gAhlSkipped]);
    for (int i = 0; i < 256; i++) if (gAhlT0[i]) Log([NSString stringWithFormat:@"[nạp] lớp %d (%@): %@", i, gAhlWhat[i] ?: @"?", gAhlT1[i] ? [NSString stringWithFormat:@"xong sau %.2fs", gAhlT1[i] - gAhlT0[i]] : @"CHƯA xong khi thoát"]);
}
static void h_e7(id self, SEL _cmd) { TmLog(![NSThread isMainThread] ? "previewRendered (luồng nền)" : "previewRendered (luồng chính)"); ((void (*)(id, SEL))o_e7)(self, _cmd); }
static void EngDump(void) {
    if (!gBulk) { memset(gEt, 0, sizeof gEt); memset(gEn, 0, sizeof gEn); memset(gEbg, 0, sizeof gEbg); return; }
    const char *nm[4] = {"renderLayersAtFrame", "compositeLayersAtFrame", "syncCompositeLayersAtFrame", "asyncCompositeLayersAtFrame"};
    for (int i = 0; i < 4; i++) if (gEn[i]) Log([NSString stringWithFormat:@"[tạo] %s: %d lần, tổng %.2fs (%.0f ms/lần) %@", nm[i], gEn[i], gEt[i], gEt[i] * 1000 / gEn[i], gEbg[i] ? @"luồng nền" : @"luồng chính"]);
    memset(gEt, 0, sizeof gEt); memset(gEn, 0, sizeof gEn); memset(gEbg, 0, sizeof gEbg);
}
static void h_tm0(id self, SEL _cmd) { gTm0 = CFAbsoluteTimeGetCurrent(); TmLog("startCreate"); ((void (*)(id, SEL))o_tm0)(self, _cmd); }
static void h_tm1(id self, SEL _cmd) { TmLog("createStepTwo"); ((void (*)(id, SEL))o_tm1)(self, _cmd); }
static void h_tm2(id self, SEL _cmd) { TmLog("showPreview"); ((void (*)(id, SEL))o_tm2)(self, _cmd); }
static void h_tm3(id self, SEL _cmd, id a, id b) {
    TmLog("openPreviewPlayer"); EngDump(); if (gBulk) Log([NSString stringWithFormat:@"[tạo] frameTimes=%@ (%lu)", NSStringFromClass([b class]), (unsigned long)([b respondsToSelector:@selector(count)] ? [(NSArray *)b count] : 0)]);
    ((void (*)(id, SEL, id, id))o_tm3)(self, _cmd, a, b);
}
static void h_tm4(id self, SEL _cmd) { TmLog("closeLoadingProgressView"); ((void (*)(id, SEL))o_tm4)(self, _cmd); }
static void HookQR(const char *cls, NSString *sel, const char *enc, IMP imp, IMP *store) {
    if (*store) return; // đã hook rồi (gọi lại khi thử cài lại)
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m || (enc && strcmp(method_getTypeEncoding(m), enc) != 0)) { Log([NSString stringWithFormat:@"hook skip %s %@ (%s)", cls, sel, m ? method_getTypeEncoding(m) : "không có"]); return; }
    *store = method_setImplementation(m, imp);
}

static IMP o_wDA, o_wLay;
static void h_wDA(id self, SEL _cmd, BOOL a);
static void h_wLay(id self, SEL _cmd);
static void InstallQRRecorder(void) {
    HookQR("QRCodeManager", @"readQRCode:", "@24@0:8@16", (IMP)h_read, &o_read);
    HookQR("QRCodeManager", @"selectedCode:withImageData:", "v32@0:8@16@24", (IMP)h_sel, &o_sel);
    HookQR("QRCodeManager", @"setDelegate:", "v24@0:8@16", (IMP)h_setDel, &o_setDel);
    HookQR("QRCodeManager", @"shareQRCode:", "v24@0:8@16", (IMP)h_shareCode, &o_shareCode);
    HookQR("QRCodeManager", @"shareQRImage:forCode:", "v32@0:8@16@24", (IMP)h_shareImg, &o_shareImg);
    HookQR("QRCodeManager", @"saveCodeToPlist:desc:", "v32@0:8@16@24", (IMP)h_savePlist, &o_savePlist);
    HookQR("MultiLayerWizEffectVC", @"importedData:code:", "v32@0:8@16@24", (IMP)h_imp, &o_imp);
    HookQR("MultiLayerWizEffectVC", @"importNewPreset:keyFrameAction:qrDurationInFrames:", "v40@0:8@16@24q32", (IMP)h_new, &o_new);
    HookQR("MultiLayerWizEffectVC", @"startImport:", "v24@0:8@16", (IMP)h_start, &o_start);
    HookQR("Video_Star.AssetPickerNavigationController", @"initWithContext:validQRCheck:pickedQR:", "@40@0:8@16@?24@?32", (IMP)h_apInit, &o_apInit);
    HookQR("MultiLayerWizEffectVC", @"showPopupMessage:fromButton:", "v32@0:8@16@24", (IMP)h_pm1, &o_pm1);
    HookQR("VideoReviewEditVC", @"showPopupMessage:fromButton:", "v32@0:8@16@24", (IMP)h_pm2, &o_pm2);
    HookQR("VideoReviewEditVC", @"exportProgress:", "v20@0:8f16", (IMP)h_ex0, &o_ex0);
    HookQR("VideoReviewEditVC", @"exportComplete", "v16@0:8", (IMP)h_ex1, &o_ex1);
    HookQR("VideoReviewEditVC", @"exportCancelled", "v16@0:8", (IMP)h_ex2, &o_ex2);
    HookQR("VideoReviewEditVC", @"exportFailed:", "v24@0:8@16", (IMP)h_ex3, &o_ex3);
    HookQR("MultiLayerEngine", @"renderLayersAtFrame:", "v24@0:8q16", (IMP)h_e1, &o_e1);
    HookQR("MultiLayerEngine", @"compositeLayersAtFrame:", "v24@0:8q16", (IMP)h_e2, &o_e2);
    HookQR("MultiLayerEngine", @"syncCompositeLayersAtFrame:", "v24@0:8q16", (IMP)h_e3, &o_e3);
    HookQR("MultiLayerEngine", @"asyncCompositeLayersAtFrame:", "v24@0:8q16", (IMP)h_e4, &o_e4);
    HookQR("MultiLayerEngine", @"assetHasBeenLoadedForLayer:", "B24@0:8Q16", (IMP)h_ahl, &o_ahl);
    HookQR("MultiLayerEngine", @"prepLayersForCreate", "v16@0:8", (IMP)h_e6, &o_e6);
    HookQR("MultiLayerEngine", @"previewRendered", "v16@0:8", (IMP)h_e7, &o_e7);
    HookQR("MultiLayerEngine", @"cleanupVideoAudioWritersWithDuration:frameTimes:completion:", "v56@0:8{?=qiIq}16@40@?48", (IMP)h_e5, &o_e5);
    HookQR("MultiLayerWizEffectVC", @"viewDidAppear:", "v20@0:8B16", (IMP)h_wDA, &o_wDA);
    HookQR("MultiLayerWizEffectVC", @"viewDidLayoutSubviews", "v16@0:8", (IMP)h_wLay, &o_wLay);
    HookQR("MultiLayerWizEffectVC", @"startCreate", "v16@0:8", (IMP)h_tm0, &o_tm0);
    HookQR("MultiLayerWizEffectVC", @"createStepTwo", "v16@0:8", (IMP)h_tm1, &o_tm1);
    HookQR("MultiLayerWizEffectVC", @"showPreview", "v16@0:8", (IMP)h_tm2, &o_tm2);
    HookQR("MultiLayerWizEffectVC", @"openPreviewPlayer:frameTimes:", "v32@0:8@16@24", (IMP)h_tm3, &o_tm3);
    HookQR("MultiLayerWizEffectVC", @"closeLoadingProgressView", "v16@0:8", (IMP)h_tm4, &o_tm4);
    HookQR("MultiLayerWizEffectVC", @"maybeShowOneTimeButtonScrollerPopup", "v16@0:8", (IMP)h_oneTime, &o_oneTime);
    HookQR("MultiLayerWizEffectVC", @"showImportConfirmation", "B16@0:8", (IMP)h_impConf, &o_impConf);
    Log(@"hooks ready");
}

#pragma mark - Core: thay ảnh hàng loạt layer
static id FindEngine(id root) {
    Class ec = NSClassFromString(@"MultiLayerEngine"); if (!ec || !root) return nil;
    NSMutableArray *lvl = [NSMutableArray arrayWithObject:root]; NSMutableSet *seen = [NSMutableSet set];
    for (int depth = 0; depth < 4 && lvl.count; depth++) {
        NSMutableArray *next = [NSMutableArray array];
        for (id o in lvl) {
            NSValue *key = [NSValue valueWithNonretainedObject:o]; if ([seen containsObject:key]) continue; [seen addObject:key];
            for (Class k = [o class]; k && k != [NSObject class]; k = class_getSuperclass(k)) {
                unsigned n = 0; Ivar *iv = class_copyIvarList(k, &n);
                for (unsigned j = 0; j < n; j++) {
                    const char *t = ivar_getTypeEncoding(iv[j]); if (!t || t[0] != '@' || t[1] == '?') continue;
                    id v = nil; @try { v = object_getIvar(o, iv[j]); } @catch (NSException *e) {}
                    if (!v) continue;
                    if ([v isKindOfClass:ec]) { Log([NSString stringWithFormat:@"[engine] thấy ở %@.%s", NSStringFromClass([o class]), ivar_getName(iv[j])]); free(iv); return v; }
                    NSString *cn = NSStringFromClass([v class]);
                    if (![cn hasPrefix:@"NS"] && ![cn hasPrefix:@"__NS"] && ![cn hasPrefix:@"UI"] && ![cn hasPrefix:@"_UI"] && ![cn hasPrefix:@"CA"] && ![cn hasPrefix:@"__"]) [next addObject:v];
                }
                free(iv);
            }
        }
        lvl = next;
    }
    return nil;
}
// Ghi vào Nhật ký các hàm liên quan đến "màu / rỗng" của lớp (1 lần cho mỗi class) để dễ dò khi app đổi bản
static void NDDumpProps(id o, const char *tag) {
    static NSMutableSet *seen; if (!seen) seen = [NSMutableSet set];
    if (!o) return; NSString *cn = NSStringFromClass([o class]); if ([seen containsObject:cn]) return; [seen addObject:cn];
    NSMutableArray *hit = [NSMutableArray array];
    for (Class k = [o class]; k && k != [NSObject class]; k = class_getSuperclass(k)) {
        unsigned n = 0; Method *ms = class_copyMethodList(k, &n);
        for (unsigned j = 0; j < n; j++) {
            NSString *s = NSStringFromSelector(method_getName(ms[j])), *ls = s.lowercaseString;
            if ([ls containsString:@"color"] || [ls containsString:@"solid"] || [ls containsString:@"empty"] || [ls containsString:@"null"] || [ls containsString:@"blank"]) [hit addObject:s];
        }
        free(ms);
    }
    Log([NSString stringWithFormat:@"[probe] %s %@: %@", tag, cn, [hit componentsJoinedByString:@", "]]);
}
// Chế độ "rộng": bật tạm khi chế độ chặt không tìm ra lớp nào -> thà nhập vào lớp nghi ngờ còn hơn báo "không có lớp ảnh"
static BOOL gLen = NO;
// Lớp rỗng: không có ảnh, hoặc ảnh trong suốt hoàn toàn -> không nhập media vào
static BOOL NDLayerBlank(id L) {
    @try {
        id g = Obj(L, @"imageGenerator"); if (!g) return YES;
        id im = Obj(g, @"layerImage");
        if (![im isKindOfClass:[UIImage class]]) return gLen ? NO : !Obj(g, @"layerImage") && [g respondsToSelector:NSSelectorFromString(@"layerImage")];
        CGImageRef cg = ((UIImage *)im).CGImage; if (!cg) return YES;
        const size_t S = 16; uint8_t px[16 * 16 * 4]; memset(px, 0, sizeof px);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef cx = CGBitmapContextCreate(px, S, S, 8, S * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs); if (!cx) return NO;
        CGContextDrawImage(cx, CGRectMake(0, 0, S, S), cg); CGContextRelease(cx);
        size_t vis = 0; for (size_t i = 3; i < sizeof px; i += 4) if (px[i] > 6) vis++;
        return vis == 0;
    } @catch (NSException *e) { return NO; }
}
static BOOL NDIsTextLayer(id L);
static BOOL NDSkipEmpty(void) { return NO; }
static BOOL NDIsVidLayer(id L) { id g = Obj(L, @"imageGenerator"); return g && ([Obj(g, @"asset") isKindOfClass:[AVAsset class]] || Obj(g, @"player") || Obj(g, @"playerItem")); }
// 0 rỗng, 1 3D, 2 layer ảnh, 3 loại khác (vẽ/GIF/Zaps/overlay/video/chữ), -1 không phải layer
// Logic nhận diện lấy từ bản NgDuong (chạy ổn): chỉ isNullLayer là rỗng; chỉ ảnh <=4px mới là lớp màu.
static int Classify(id L) {
    if (![L respondsToSelector:NSSelectorFromString(@"layerNum")]) return -1;
    if (Bool(L, @"isNullLayer")) return 0;
    if (Bool(L, @"is3DLayer")) return 1;
    if (!gLen && (NDIsTextLayer(L) || Bool(L, @"isTextLayer"))) return 3;   // lớp chữ: né (không áp dụng ở chế độ rộng)
    id g = Obj(L, @"imageGenerator");
    if (!g) return 3;
    if (Obj(g, @"layerDrawing") || Obj(g, @"layerZaps") || Obj(g, @"layerGIF") || Obj(g, @"layerOverlay")) return 3;
    if (Obj(g, @"player") || Obj(g, @"playerItem")) return 3;
    if ([Obj(g, @"asset") isKindOfClass:[AVAsset class]]) return 3;
    return 2;
}
// Ảnh đồng đều một màu (thu về 16x16): dùng để nhận ra lớp màu
static BOOL NDUniformImage(CGImageRef cg) {
    const size_t S = 16; uint8_t px[16 * 16 * 4]; memset(px, 0, sizeof px);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef cx = CGBitmapContextCreate(px, S, S, 8, S * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs); if (!cx) return NO;
    CGContextDrawImage(cx, CGRectMake(0, 0, S, S), cg); CGContextRelease(cx);
    int mn[3] = {255, 255, 255}, mx[3] = {0, 0, 0}; size_t vis = 0;
    for (size_t i = 0; i < sizeof px; i += 4) {
        if (px[i + 3] <= 6) continue; vis++;
        for (int k = 0; k < 3; k++) { int v = px[i + k]; if (v < mn[k]) mn[k] = v; if (v > mx[k]) mx[k] = v; }
    }
    if (vis < 200) return NO;
    return (mx[0] - mn[0] <= 10) && (mx[1] - mn[1] <= 10) && (mx[2] - mn[2] <= 10);
}
// Lớp màu (nền một màu): có cờ màu của app, ảnh rất nhỏ, hoặc ảnh đồng đều một màu -> không nhập media vào
static BOOL NDIsSolid(id L) {
    @try {   // chỉ coi là lớp màu khi ảnh của lớp thật sự rất nhỏ (<=4px)
        id g = Obj(L, @"imageGenerator"); if (!g) return NO;
        id im = Obj(g, @"layerImage"); if (![im isKindOfClass:[UIImage class]]) return NO;
        CGImageRef cg = ((UIImage *)im).CGImage; if (!cg) return NO;
        return CGImageGetWidth(cg) <= 4 && CGImageGetHeight(cg) <= 4;
    } @catch (NSException *e) { return NO; }
}
static BOOL EngHas(id eng, NSString *sel, unsigned long long n) {
    SEL s = NSSelectorFromString(sel);
    Method m = class_getInstanceMethod(object_getClass(eng), s);
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    char r[16], a[16]; method_getReturnType(m, r, 16); method_getArgumentType(m, 2, a, 16);
    if ((r[0] != 'B' && r[0] != 'c') || (a[0] != 'Q' && a[0] != 'q')) return NO;
    return ((BOOL (*)(id, SEL, unsigned long long))objc_msgSend)(eng, s, n);
}
// Lớp nào được phép nhập media: không rỗng, không 3D, không màu, không vẽ/GIF/overlay (video chỉ khi allowVid)
static BOOL NDFillable(id eng, id L, BOOL allowVid) {
    int c = Classify(L); if (c < 0 || c == 0 || c == 1) return NO;
    unsigned long long ln = (unsigned long long)Num(L, @"layerNum"); int ty = (int)Num(L, @"layerType");
    if (c == 3) { return NDIsVidLayer(L); }   // lớp video: nhập được cả ảnh lẫn video
    if (ty == 9 || NDIsSolid(L)) return NO;
    for (NSString *q in @[@"gifExistsOnLayerNum:", @"drawingExistsOnLayerNum:", @"zapsObjectExistsOnLayerNum:", @"overlayObjectExistsOnLayerNum:", @"particlesExistOnLayerNum:"]) if (EngHas(eng, q, ln)) return NO;
    return YES;
}
// 0: lớp num dùng được (hoặc không biết) · 1: lớp num rỗng/màu, đã chọn lớp ảnh khác (outN/outT) · 2: không có lớp nào để nhập
static int NDRedirectImpl(id eng, unsigned long long num, BOOL vid, unsigned long long *outN, long long *outT) {
    Ivar iv = class_getInstanceVariable([eng class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(eng, iv) copy] : nil;
    if (!layers.count) return 0;
    BOOL bad = NO, found = NO; id first = nil;
    for (id L in layers) {
        int c = Classify(L); if (c < 0) continue;
        unsigned long long ln = (unsigned long long)Num(L, @"layerNum");
        if (ln == num) {
            found = YES;
            if (c == 0 || c == 1 || (c == 3 && (NDIsTextLayer(L) || Bool(L, @"isTextLayer"))) || (c == 2 && ((int)Num(L, @"layerType") == 9 || NDIsSolid(L)))) bad = YES;
        } else if (!first && NDFillable(eng, L, vid)) first = L;
    }
    if (!found || !bad) return 0;
    if (!first) return 2;
    *outN = (unsigned long long)Num(first, @"layerNum"); *outT = Num(first, @"layerType");
    return 1;
}
static int NDRedirect(id eng, unsigned long long num, BOOL vid, unsigned long long *outN, long long *outT) {
    int r = NDRedirectImpl(eng, num, vid, outN, outT);
    if (r == 2 && !gLen) {   // chặt quá: thử lại ở chế độ rộng trước khi báo "không có lớp ảnh"
        gLen = YES; r = NDRedirectImpl(eng, num, vid, outN, outT); gLen = NO;
        Log([NSString stringWithFormat:@"[fill] chế độ chặt không thấy lớp ảnh -> thử chế độ rộng: %d", r]);
    }
    return r;
}
static void NDPace(NSUInteger n, double gap, void (^each)(NSUInteger), void (^fin)(void)) {
    __block void (^step)(NSUInteger) = nil;
    step = ^(NSUInteger i) {
        if (i >= n) { void (^f)(void) = fin; step = nil; f(); return; }
        @try { each(i); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[fill] lỗi: %@", e]); }
        if (gap <= 0.001) step(i + 1); else After(gap, ^{ if (step) step(i + 1); });
    };
    step(0);
}
static void NDRefreshPreview(void) {
    UIViewController *wiz = FindVC(NSClassFromString(@"MultiLayerWizEffectVC"), KeyWindow().rootViewController, 0);
    SEL up = NSSelectorFromString(@"updatePreview");
    if (wiz && [wiz respondsToSelector:up]) ((void (*)(id, SEL))objc_msgSend)(wiz, up);
}
static void FillLayersAsync(id engine, id image, unsigned long long srcNum, long long srcType, BOOL clear, double gap, FillDone fin) {
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    SEL setSel = NSSelectorFromString(@"setupImage:layerNum:layerType:clearMask:");
    Ivar iv = class_getInstanceVariable([engine class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(engine, iv) copy] : nil;
    NSArray *special = @[@"gifExistsOnLayerNum:", @"drawingExistsOnLayerNum:", @"zapsObjectExistsOnLayerNum:", @"overlayObjectExistsOnLayerNum:", @"particlesExistOnLayerNum:"];
    __block NSUInteger total = 0, empty = 0, d3 = 0, other = 0;
    NSMutableArray *done = [NSMutableArray array], *targets = [NSMutableArray array];
    for (int pass = 0; pass < 2; pass++) {
    if (pass == 1) { if (targets.count || gLen || done.count) break; gLen = YES; total = empty = d3 = other = 0; [done removeAllObjects]; Log(@"[fill] chế độ chặt không có lớp đích -> thử chế độ rộng"); }
    for (id L in layers) {
        int c = Classify(L); if (c < 0) continue;
        total++;
        unsigned long long ln = (unsigned long long)Num(L, @"layerNum");
        int ty = (int)Num(L, @"layerType");
        Log([NSString stringWithFormat:@"[fill] layer=%llu type=%d class=%d", ln + 1, ty, c]);
        if (ln == srcNum) { [done addObject:@(ln + 1)]; continue; }
        if (gPinSkip && [gPinSkip containsObject:@(ln + 1)]) continue;
        if (c == 0) { empty++; continue; }
        if (c == 1) { d3++; continue; }
        if (c == 2 && (ty == 9 || NDIsSolid(L))) { other++; Log([NSString stringWithFormat:@"[fill] bỏ qua lớp màu %llu", ln + 1]); continue; }
        BOOL sp = (c == 3);
        for (NSString *q in special) if (!sp && EngHas(engine, q, ln)) sp = YES;
        if (sp) { other++; continue; }
        [targets addObject:@[@(ln), @(ty)]];
    }
    }
    gLen = NO;
    NDPace(targets.count, gap, ^(NSUInteger i) {
        unsigned long long ln = [targets[i][0] unsignedLongLongValue]; int ty = [targets[i][1] intValue];
        @try { ((SetupFn)o_setup)(engine, setSel, image, ln, ty, clear); [done addObject:@(ln + 1)]; }
        @catch (NSException *e) { other++; Log([NSString stringWithFormat:@"[fill] layer %llu lỗi: %@", ln, e]); }
    }, ^{
        NDRefreshPreview();
        gTotalReplaced += done.count;
        NSDictionary *r = @{@"done": done, @"total": @(total), @"empty": @(empty), @"d3": @(d3), @"other": @(other), @"ms": @((int)((CFAbsoluteTimeGetCurrent() - t0) * 1000))};
        fin(r);
    });
}
static void FillVideoAsync(id engine, id asset, unsigned long long srcNum, float vol, BOOL multi, double gap, FillDone fin) {
    SEL vs = NSSelectorFromString(@"setupVideoLayer:forLayer:withInitialVolume:multiCheck:");
    Ivar iv = class_getInstanceVariable([engine class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(engine, iv) copy] : nil;
    NSMutableArray *done = [NSMutableArray array], *targets = [NSMutableArray array]; __block NSUInteger total = 0;
    for (int pass = 0; pass < 2; pass++) {
    if (pass == 1) { if (targets.count || gLen || done.count) break; gLen = YES; total = 0; [done removeAllObjects]; Log(@"[fill] video: chế độ chặt không có lớp đích -> thử chế độ rộng"); }
    for (id L in layers) {
        int c = Classify(L); if (c < 0) continue; total++;
        unsigned long long ln = (unsigned long long)Num(L, @"layerNum");
        Log([NSString stringWithFormat:@"[fill] layer=%llu type=%d class=%d", ln + 1, (int)Num(L, @"layerType"), c]);
        if (ln == srcNum) { [done addObject:@(ln + 1)]; continue; }
        if (gPinSkip && [gPinSkip containsObject:@(ln + 1)]) continue;
        BOOL vidLayer = NO; if (c == 3) { id g = Obj(L, @"imageGenerator"); vidLayer = [Obj(g, @"asset") isKindOfClass:[AVAsset class]]; }
        if (c == 0) { Log([NSString stringWithFormat:@"[fill] lớp %llu rỗng -> không nhập video", ln + 1]); continue; }
        if (c != 2 && !vidLayer) continue;
        if (c == 2 && ((int)Num(L, @"layerType") == 9 || NDIsSolid(L))) { Log([NSString stringWithFormat:@"[fill] bỏ qua lớp màu %llu", ln + 1]); continue; }
        [targets addObject:@(ln)];
    }
    }
    gLen = NO;
    NDPace(targets.count, gap, ^(NSUInteger i) {
        unsigned long long ln = [targets[i] unsignedLongLongValue];
        @try {
            id useAsset = asset;
            if ([asset isKindOfClass:[AVURLAsset class]]) { NSURL *u = ((AVURLAsset *)asset).URL; if (u) useAsset = [AVURLAsset URLAssetWithURL:u options:nil]; }
            ((VidFn)o_vid)(engine, vs, useAsset, ln, vol, multi); [done addObject:@(ln + 1)];
        }
        @catch (NSException *e) { Log([NSString stringWithFormat:@"[fill] video layer %llu lỗi: %@", ln, e]); }
    }, ^{
        NDRefreshPreview();
        gTotalReplaced += done.count;
        fin(@{@"done": done, @"total": @(total)});
    });
}
static id h_vid(id self, SEL _cmd, id asset, unsigned long long num, float vol, BOOL multi) {
    id ret = ((VidFn)o_vid)(self, _cmd, asset, num, vol, multi);
    if (!gArm || gFilling || !asset) return ret;
    gFilling = YES; gArm = NO; gVidAsset = asset; gVidVol = vol; gVidMulti = multi;
    FillVideoAsync(self, asset, num, vol, multi, gBulk ? 0.008 : 0.03, ^(NSDictionary *r) {
        gFilling = NO;
        Log([NSString stringWithFormat:@"[fill] video từ bảng app: %@", r]);
        void (^cb)(UIImage *) = gCapCB; gCapCB = nil;
        if (cb) { cb(nil); return; }
        ArmDone(r);
    });
    return ret;
}

#pragma mark - Class scan
static void CollectVCs(UIViewController *vc, NSMutableArray *acc, int d) {
    if (!vc || d > 10 || [acc containsObject:vc]) return;
    [acc addObject:vc];
    CollectVCs(vc.presentedViewController, acc, d + 1);
    for (UIViewController *c in vc.childViewControllers) CollectVCs(c, acc, d + 1);
}
static NSString *ScanClasses(void) {
    NSArray *keys = @[@"Layer", @"Scene", @"Media", @"Import", @"Picker", @"Asset", @"Replace", @"Photo", @"QR", @"Project", @"Split", @"Beat", @"Timeline", @"Review", @"Mixer", @"Select", @"Merge"];
    unsigned cnt = 0;
    const char **names = objc_copyClassNamesForImage([[NSBundle mainBundle] executablePath].UTF8String, &cnt);
    NSMutableString *out = [NSMutableString stringWithFormat:@"# Huy Pham Tool scan - %u classes\n", cnt];
    for (unsigned i = 0; i < cnt; i++) {
        NSString *n = [NSString stringWithUTF8String:names[i]];
        BOOL hit = NO;
        for (NSString *k in keys) if ([n rangeOfString:k options:NSCaseInsensitiveSearch].location != NSNotFound) { hit = YES; break; }
        if (!hit) continue;
        [out appendFormat:@"\n@%@\n", n];
        Class c = objc_getClass(names[i]);
        unsigned mc = 0; Method *ms = class_copyMethodList(c, &mc);
        for (unsigned j = 0; j < mc; j++)
            [out appendFormat:@"  - %@  [%s]\n", NSStringFromSelector(method_getName(ms[j])), method_getTypeEncoding(ms[j])];
        free(ms);
    }
    // --- classes that implement QRCodeManagerDelegate (nơi app thật sự áp code vào Scene) ---
    Protocol *pr = objc_getProtocol("QRCodeManagerDelegate");
    [out appendString:@"\n# PROTOCOL QRCodeManagerDelegate\n"];
    if (!pr) [out appendString:@"  (không tìm thấy protocol)\n"];
    else {
        for (int req = 1; req >= 0; req--) {
            unsigned pc = 0;
            struct objc_method_description *d = protocol_copyMethodDescriptionList(pr, req, YES, &pc);
            for (unsigned j = 0; j < pc; j++)
                [out appendFormat:@"  %@ %@  [%s]\n", req ? @"required" : @"optional", NSStringFromSelector(d[j].name), d[j].types];
            free(d);
        }
        for (unsigned i = 0; i < cnt; i++) {
            Class c = objc_getClass(names[i]);
            if (!c || !class_conformsToProtocol(c, pr)) continue;
            [out appendFormat:@"\n@DELEGATE %s\n", names[i]];
            unsigned mc = 0; Method *ms = class_copyMethodList(c, &mc);
            for (unsigned j = 0; j < mc; j++)
                [out appendFormat:@"  - %@  [%s]\n", NSStringFromSelector(method_getName(ms[j])), method_getTypeEncoding(ms[j])];
            free(ms);
        }
    }
    free(names);
    // --- các màn hình (VC) đang mở ngay lúc quét: giúp tìm class của màn chỉnh Scene ---
    NSMutableArray *vcs = [NSMutableArray array];
    CollectVCs(KeyWindow().rootViewController, vcs, 0);
    [out appendString:@"\n# VISIBLE VC CHAIN\n"];
    NSMutableSet *seen = [NSMutableSet set];
    for (UIViewController *v in vcs) {
        NSString *cn = NSStringFromClass([v class]);
        [out appendFormat:@"\n@VC %@  (visible=%d)\n", cn, (int)(v.isViewLoaded && v.view.window != nil)];
        if ([seen containsObject:cn] || [cn hasPrefix:@"UI"] || [cn hasPrefix:@"_UI"] || [cn hasPrefix:@"PH"] || [cn hasPrefix:@"NS"]) continue;
        [seen addObject:cn];
        unsigned mc = 0; Method *ms = class_copyMethodList([v class], &mc);
        for (unsigned j = 0; j < mc; j++)
            [out appendFormat:@"  - %@  [%s]\n", NSStringFromSelector(method_getName(ms[j])), method_getTypeEncoding(ms[j])];
        free(ms);
        unsigned ic = 0; Ivar *iv = class_copyIvarList([v class], &ic);
        for (unsigned j = 0; j < ic; j++) [out appendFormat:@"  ivar %s %s\n", ivar_getName(iv[j]), ivar_getTypeEncoding(iv[j])];
        free(iv);
    }
    [out appendFormat:@"\n# log\n%@", gLog ?: @""];
    return out;
}

#pragma mark - UI helpers
#define NDNAME @"Huy Pham Tool"
static UIColor *Pink(void) { return [UIColor colorWithRed:0.96 green:0.52 blue:0.72 alpha:1]; }
static UIColor *W(CGFloat a) { return [UIColor colorWithRed:0.96 green:0.52 blue:0.72 alpha:a]; }
static UIColor *K(CGFloat a) { return [UIColor colorWithRed:1 green:1 blue:1 alpha:a]; }
static UIColor *Plum(void) { return [UIColor colorWithRed:0.82 green:0.36 blue:0.60 alpha:1]; }
// ===== Lõi giao diện: theme, màu mix, font =====
static NSUserDefaults *UD(void) { return [NSUserDefaults standardUserDefaults]; }
static BOOL NDSkip3D(void) { return [UD() objectForKey:@"hp.skip3d"] ? [UD() boolForKey:@"hp.skip3d"] : YES; }   // né lớp 3D, không dừng chờ
static int TTheme(void) { return [UD() objectForKey:@"nd.theme"] ? (int)[UD() integerForKey:@"nd.theme"] : 2; }   // 0 = đen, 1 = dễ thương, 2 = Liquid Glass
static BOOL TGlass(void) { return TTheme() == 2; }
static UIColor *HexC(uint32_t h) { return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:1]; }
static NSArray *TPresets(void) {
    return @[@[@"Hồng kẹo", @0xE8558F, @0xFFB3D1], @[@"Neon xanh", @0x27D3FF, @0x7B5CFF], @[@"Tím mộng mơ", @0xA874FF, @0xFF8AD8], @[@"Hoàng hôn", @0xFF8A4C, @0xFF4F8B],
             @[@"Bạc hà", @0x2FCFA0, @0x7BD8FF], @[@"Đỏ lửa", @0xFF3B4E, @0xFF9A3C], @[@"Vàng kim", @0xF2B01E, @0xFFE08A], @[@"Xanh biển", @0x2E8BFF, @0x31E0D0],
             @[@"Xanh lá", @0x3FD068, @0xC8F560], @[@"Trắng bạc", @0xDDE3EE, @0x8A96AD],
             @[@"Anh đào", @0xFF6FA5, @0xFFD1E3], @[@"Cam đào", @0xFF9F7A, @0xFFD3B0], @[@"Chanh", @0xD7F23C, @0x7BE86B], @[@"Ngọc lục", @0x00C9A7, @0x845EC2],
             @[@"Oải hương", @0x9D8CFF, @0xD9C8FF], @[@"Mận", @0xA23B8C, @0xFF7BB3], @[@"Cam quýt", @0xFF7A00, @0xFFC400], @[@"Băng giá", @0x7FDBFF, @0xE4F7FF],
             @[@"Rêu", @0x6B8E23, @0xC7E36B], @[@"Đêm xanh", @0x3B4BFF, @0x15C6FF], @[@"Dâu tây", @0xFF2E63, @0xFF9AB5], @[@"Kẹo bông", @0xFFB6F0, @0x9FD8FF],
             @[@"Cà phê", @0xB07A52, @0xF1C9A3], @[@"Tím than", @0x5B2EFF, @0xB36BFF], @[@"Mặt trời", @0xFFD200, @0xFF5E62], @[@"Cực quang", @0x00F5A0, @0x00D9F5],
             @[@"Hồng đào", @0xFF5E7E, @0xFFB347], @[@"Xanh ngọc", @0x14B8A6, @0xA7F3D0], @[@"Đỏ rượu", @0xB0123A, @0xFF6B81], @[@"Đen vàng", @0x2B2B2B, @0xF2C94C]];
}
static uint32_t TCol(int which) {
    NSString *k = [NSString stringWithFormat:@"nd.c%d.%d", which, TTheme()];
    if ([UD() objectForKey:k]) return (uint32_t)[UD() integerForKey:k];
    NSArray *p = TPresets()[TTheme() == 1 ? 0 : 1]; return [p[which] unsignedIntValue];
}
static UIColor *TA1(void) { return HexC(TCol(1)); }
static UIColor *TA2(void) { return HexC(TCol(2)); }
static UIColor *TDark(UIColor *c, CGFloat k) { CGFloat h, s, b, a; if (![c getHue:&h saturation:&s brightness:&b alpha:&a]) return c; return [UIColor colorWithHue:h saturation:MIN(1, s * 1.1) brightness:b * k alpha:1]; }
static BOOL TLight(UIColor *c) { CGFloat r, g, b, a; [c getRed:&r green:&g blue:&b alpha:&a]; return 0.299 * r + 0.587 * g + 0.114 * b > 0.68; }
static UIColor *TTitleC(void) { return TTheme() == 1 ? TDark(TA1(), 0.85) : (TGlass() ? [UIColor colorWithWhite:1 alpha:0.98] : TA1()); }
static UIColor *TTxt(void) { return TTheme() != 1 ? [UIColor colorWithWhite:1 alpha:0.95] : TDark(TA1(), 0.42); }
static UIColor *TSub(void) { return TTheme() != 1 ? [UIColor colorWithWhite:1 alpha:0.6] : [TDark(TA1(), 0.62) colorWithAlphaComponent:0.85]; }
static UIColor *TTile(void) { return TTheme() != 1 ? [UIColor colorWithWhite:1 alpha:(TTheme() == 2 ? 0.14 : 0.08)] : [UIColor colorWithWhite:1 alpha:0.93]; }
static UIColor *TPanelBg(void) { return TTheme() == 2 ? [UIColor clearColor] : (TTheme() == 0 ? [UIColor colorWithRed:0.04 green:0.04 blue:0.06 alpha:1] : [UIColor colorWithRed:1 green:0.975 blue:0.985 alpha:1]); }
static int TFx(void) { NSString *k = [NSString stringWithFormat:@"nd.fx.%d", TTheme()]; return [UD() objectForKey:k] ? (int)[UD() integerForKey:k] : (TTheme() == 0 ? (14 | 64 | 512) : (TTheme() == 2 ? (10 | 16 | 256) : (5 | 128 | 512))); }   // 1 rơi, 2 viền chạy, 4 họa tiết, 8 phát sáng, 16 bong bóng, 32 tuyết, 64 đom đóm, 128 tim bay, 256 cực quang, 512 lấp lánh
static NSMutableArray *gFontsExtra;
static NSArray *TFontList(void) {
    static NSArray *base;
    if (!base) base = @[
        @[@"Tròn mềm (mặc định)", @"", @""], @[@"Hệ thống", @"", @""],
        @[@"Avenir Next", @"AvenirNext-Medium", @"AvenirNext-Heavy"], @[@"Chalkboard", @"ChalkboardSE-Regular", @"ChalkboardSE-Bold"],
        @[@"Marker Felt", @"MarkerFelt-Thin", @"MarkerFelt-Wide"], @[@"Noteworthy", @"Noteworthy-Light", @"Noteworthy-Bold"],
        @[@"Bradley Hand", @"BradleyHandITCTT-Bold", @"BradleyHandITCTT-Bold"], @[@"Snell Roundhand", @"SnellRoundhand", @"SnellRoundhand-Bold"],
        @[@"Georgia", @"Georgia", @"Georgia-Bold"], @[@"Baskerville", @"Baskerville", @"Baskerville-Bold"], @[@"Didot", @"Didot", @"Didot-Bold"],
        @[@"Palatino", @"Palatino-Roman", @"Palatino-Bold"], @[@"Futura", @"Futura-Medium", @"Futura-CondensedExtraBold"],
        @[@"Optima", @"Optima-Regular", @"Optima-ExtraBlack"], @[@"Gill Sans", @"GillSans", @"GillSans-Bold"], @[@"Trebuchet", @"TrebuchetMS", @"TrebuchetMS-Bold"],
        @[@"Copperplate", @"Copperplate", @"Copperplate-Bold"], @[@"American Typewriter", @"AmericanTypewriter", @"AmericanTypewriter-Bold"],
        @[@"Menlo (máy chữ)", @"Menlo-Regular", @"Menlo-Bold"], @[@"Courier", @"Courier", @"Courier-Bold"], @[@"Chalkduster", @"Chalkduster", @"Chalkduster"],
        @[@"Papyrus", @"Papyrus", @"Papyrus-Condensed"], @[@"Party LET", @"PartyLetPlain", @"PartyLetPlain"]];
    if (!gFontsExtra.count) return base;
    return [base arrayByAddingObjectsFromArray:gFontsExtra];
}
static UIFont *TFontAt(NSInteger idx, CGFloat s, UIFontWeight w) {
    NSArray *L = TFontList();
    if (idx >= 2 && idx < (NSInteger)L.count) {
        NSString *n = w >= UIFontWeightSemibold ? L[idx][2] : L[idx][1]; UIFont *f = n.length ? [UIFont fontWithName:n size:s] : nil; if (f) return f;
    }
    UIFont *b = [UIFont systemFontOfSize:s weight:w]; if (idx == 1) return b;
    UIFontDescriptor *d = [b.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return d ? [UIFont fontWithDescriptor:d size:s] : b;
}
static UIFont *F(CGFloat s, UIFontWeight w) { return TFontAt([UD() integerForKey:@"nd.font"], s, w); }
// Tiếng giọt nước: tự tổng hợp (bloop + gợn vang lại), phát bằng System Sound
static UIView *gProg; static BOOL gKeepAwake = NO, gHaptic = YES; static BOOL gSoundOn = YES, gHideFab = NO, gTempHide = NO; static UIButton *gSndBtn, *gFabBtn;
static void SettingsLoad(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d objectForKey:@"huypham.sound"]) gSoundOn = [d boolForKey:@"huypham.sound"];
    gHideFab = NO;
    gKeepAwake = [d boolForKey:@"huypham.awake"]; if ([d objectForKey:@"huypham.haptic"]) gHaptic = [d boolForKey:@"huypham.haptic"];
    [UIApplication sharedApplication].idleTimerDisabled = gKeepAwake;
}
static void SettingsSave(void) { NSUserDefaults *d = [NSUserDefaults standardUserDefaults]; [d setBool:gSoundOn forKey:@"huypham.sound"]; [d setBool:gHideFab forKey:@"huypham.hidefab2"]; [d setBool:gKeepAwake forKey:@"huypham.awake"]; [d setBool:gHaptic forKey:@"huypham.haptic"]; }
static SystemSoundID gSq[3]; static BOOL gSqInit; static int gSqN;
static void SqInit(void) {
    if (gSqInit) return; gSqInit = YES;
    const double sr = 22050; double base[3] = {196.0, 233.1, 261.6}, dur[3] = {0.26, 0.26, 0.30}; // trầm: G3 / Bb3 / C4
    for (int v = 0; v < 3; v++) {
        int n = (int)(sr * dur[v]); NSMutableData *pcm = [NSMutableData dataWithLength:n * 2]; int16_t *o = pcm.mutableBytes;
        for (int i = 0; i < n; i++) {
            double tt = i / sr, f = base[v] * (1 + 0.05 * exp(-tt * 40));
            double a = (1 - exp(-tt * 220)) * exp(-tt * 13); // vào nhẹ, tắt mượt, không gắt
            double x = (sin(2 * M_PI * f * tt) * 0.9 + sin(2 * M_PI * f * 2 * tt) * 0.09 * exp(-tt * 30)) * a;
            o[i] = (int16_t)(x * 0.5 * 32767);
        }
        NSMutableData *w = [NSMutableData data]; uint32_t dl = (uint32_t)pcm.length, rl = 36 + dl, sr32 = (uint32_t)sr, br = sr32 * 2; uint16_t fm = 1, ch = 1, ba = 2, bp = 16; uint32_t sixteen = 16;
        [w appendBytes:"RIFF" length:4]; [w appendBytes:&rl length:4]; [w appendBytes:"WAVEfmt " length:8]; [w appendBytes:&sixteen length:4];
        [w appendBytes:&fm length:2]; [w appendBytes:&ch length:2]; [w appendBytes:&sr32 length:4]; [w appendBytes:&br length:4]; [w appendBytes:&ba length:2]; [w appendBytes:&bp length:2];
        [w appendBytes:"data" length:4]; [w appendBytes:&dl length:4]; [w appendData:pcm];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"nddrop%d.wav", v]];
        [w writeToFile:path atomically:YES];
        AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:path], &gSq[v]);
    }
}
static void Squeak(void) { if (!gSoundOn) return; SqInit(); static const int seq[4] = {0, 1, 2, 1}; int v = seq[gSqN++ % 4]; if (gSq[v]) AudioServicesPlaySystemSound(gSq[v]); }
static void Glow(CALayer *l, CGFloat r, CGFloat o) {
    l.shadowColor = UIColor.blackColor.CGColor; l.shadowRadius = r; l.shadowOpacity = o * 0.22; l.shadowOffset = CGSizeMake(0, r * 0.25);
}
// Giao diện kính: chữ trắng, nền trong suốt. Không dùng icon nữa (Sym trả về nil).
static UIColor *GI(void) { return [UIColor colorWithWhite:1 alpha:0.96]; }
static UIColor *GInk(void) { return [UIColor colorWithRed:0.07 green:0.07 blue:0.09 alpha:1]; }
static UIColor *GW(CGFloat a) { return [UIColor colorWithWhite:1 alpha:a]; }
static UIColor *GK(CGFloat a) { return [UIColor colorWithRed:0.05 green:0.05 blue:0.07 alpha:a]; }
static UIImage *Sym(NSString *n, CGFloat sz) { return nil; }
static UILabel *Lbl(NSString *t, UIFont *f, UIColor *c, CGRect r) {
    UILabel *l = [[UILabel alloc] initWithFrame:r];
    l.text = t; l.font = f; l.textColor = c; return l;
}
// Viền sáng chạy dọc mép (conic gradient, điểm sáng chạy vòng quanh)
static UIColor *gRimCol;
#define RC(a) ((id)[(gRimCol ?: [UIColor whiteColor]) colorWithAlphaComponent:(a)].CGColor)
static void RunRim(CALayer *host, CGRect r, CGFloat rad, CGFloat lw, CFTimeInterval dur, CGFloat peak) {
    CAGradientLayer *g = [CAGradientLayer layer]; g.frame = r; g.type = kCAGradientLayerConic;
    g.startPoint = CGPointMake(0.5, 0.5); g.endPoint = CGPointMake(0.5, 0);
    g.colors = @[RC(0), RC(0), RC(peak), RC(0)];
    g.locations = @[@0, @0.6, @0.9, @1];
    CAShapeLayer *m = [CAShapeLayer layer]; m.frame = g.bounds; m.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(g.bounds, lw / 2, lw / 2) cornerRadius:MAX(rad - lw / 2, 0)].CGPath;
    m.fillColor = nil; m.strokeColor = UIColor.blackColor.CGColor; m.lineWidth = lw; g.mask = m;
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"endPoint"];
    a.values = @[[NSValue valueWithCGPoint:CGPointMake(0.5, 0)], [NSValue valueWithCGPoint:CGPointMake(1, 0)], [NSValue valueWithCGPoint:CGPointMake(1, 0.5)], [NSValue valueWithCGPoint:CGPointMake(1, 1)], [NSValue valueWithCGPoint:CGPointMake(0.5, 1)], [NSValue valueWithCGPoint:CGPointMake(0, 1)], [NSValue valueWithCGPoint:CGPointMake(0, 0.5)], [NSValue valueWithCGPoint:CGPointMake(0, 0)], [NSValue valueWithCGPoint:CGPointMake(0.5, 0)]];
    a.duration = dur; a.repeatCount = HUGE_VALF; [g addAnimation:a forKey:@"run"];
    [host addSublayer:g];
}
// Nhật ký dạng kính
static NSString *NDCodeListText(void) {
    HistLoad();
    if (!gHist.count) return @"Chưa nhập code nào.\nCode nhập xong sẽ hiện ở đây.";
    static NSDateFormatter *df; if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm"; }
    NSMutableString *o = [NSMutableString string]; NSUInteger i = 0;
    for (NSDictionary *e in gHist) {
        i++; NSString *c = e[@"code"]; if (![c isKindOfClass:[NSString class]]) continue;
        NSString *when = [e[@"ts"] doubleValue] > 0 ? [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]]] : @"";
        NSInteger n = [e[@"n"] integerValue];
        [o appendFormat:@"%lu. %@\n     Scene %@ · %@%@\n\n", (unsigned long)i, c, e[@"scene"] ?: @"?", when, n > 1 ? [NSString stringWithFormat:@" · đã nhập %ld lần", (long)n] : @""];
    }
    return o;
}
// Nhật ký = danh sách tất cả code đã nhập (nút "Log lỗi" để xem nhật ký kỹ thuật)
static void ShowLogGlass(void) {
    UIWindow *w = KeyWindow(); if (!w) return;
    UIView *dim = [[UIView alloc] initWithFrame:w.bounds]; dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35]; dim.alpha = 0;
    CGFloat cw = MIN(w.bounds.size.width - 32, 420), ch = MIN(w.bounds.size.height - 160, 560);
    UIView *c = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - cw) / 2, (w.bounds.size.height - ch) / 2, cw, ch)]; c.layer.cornerRadius = 28;
    UIVisualEffectView *ef = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]]; ef.frame = c.bounds; ef.layer.cornerRadius = 28; ef.clipsToBounds = YES; ef.alpha = 0.92; [c addSubview:ef];
    c.layer.borderWidth = 0.6; c.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.16].CGColor;
    HistLoad();
    UILabel *title = Lbl([NSString stringWithFormat:@"Nhật ký · %lu code đã nhập", (unsigned long)gHist.count], F(18, UIFontWeightHeavy), GI(), CGRectMake(20, 16, cw - 40, 24)); title.adjustsFontSizeToFitWidth = YES; title.minimumScaleFactor = 0.7; [c addSubview:title];
    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(14, 48, cw - 28, ch - 48 - 64)]; tv.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05]; tv.layer.cornerRadius = 16; tv.editable = NO;
    tv.textColor = [UIColor colorWithWhite:1 alpha:0.88]; tv.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular]; tv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    tv.text = NDCodeListText(); [c addSubview:tv];
    __block BOOL techMode = NO;
    void (^close)(void) = ^{ [UIView animateWithDuration:0.2 animations:^{ dim.alpha = 0; } completion:^(BOOL f) { [dim removeFromSuperview]; }]; };
    CGFloat bw = (cw - 28 - 16) / 3, by = ch - 54;
    UIButton *(^mk)(NSString *, NSUInteger, BOOL) = ^UIButton *(NSString *t, NSUInteger k, BOOL strong) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem]; b.frame = CGRectMake(14 + k * (bw + 8), by, bw, 40); b.layer.cornerRadius = 20;
        b.backgroundColor = [UIColor colorWithWhite:1 alpha:strong ? 0.18 : 0.08]; b.layer.borderWidth = 0.6; b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;
        [b setTitle:t forState:UIControlStateNormal]; [b setTitleColor:GI() forState:UIControlStateNormal]; b.titleLabel.font = F(13.5, UIFontWeightBold); b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7; [c addSubview:b]; return b; };
    UIButton *cp = mk(@"Chép code", 0, NO), *lg = mk(@"Log lỗi", 1, NO), *cl = mk(@"Đóng", 2, YES);
    NDAdd(cp, ^(UIAction *a) {
        NSMutableArray *codes = [NSMutableArray array]; for (NSDictionary *e in gHist) if ([e[@"code"] length]) [codes addObject:e[@"code"]];
        UIPasteboard.generalPasteboard.string = techMode ? (tv.text ?: @"") : [codes componentsJoinedByString:@"\n"];
        [cp setTitle:@"Đã chép" forState:UIControlStateNormal]; });
    NDAdd(lg, ^(UIAction *a) {
        techMode = !techMode;
        if (techMode) {
            NSString *txt = gLog.length ? gLog : @"(trống)"; if (txt.length > 9000) txt = [txt substringFromIndex:txt.length - 9000];
            NSString *prev = [NSString stringWithContentsOfFile:NDDocFile(@"huypham_prev.txt") encoding:NSUTF8StringEncoding error:nil];
            if (prev.length) { if (prev.length > 3500) prev = [prev substringFromIndex:prev.length - 3500]; txt = [NSString stringWithFormat:@"=== LẦN CHẠY TRƯỚC (cuối) ===\n%@\n=== LẦN NÀY ===\n%@", prev, txt]; }
            tv.text = txt; tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular]; title.text = @"Nhật ký kỹ thuật";
            [lg setTitle:@"Xem code" forState:UIControlStateNormal]; [cp setTitle:@"Chép log" forState:UIControlStateNormal];
            dispatch_async(dispatch_get_main_queue(), ^{ if (tv.text.length) [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)]; });
        } else {
            tv.text = NDCodeListText(); tv.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular]; title.text = [NSString stringWithFormat:@"Nhật ký · %lu code đã nhập", (unsigned long)gHist.count];
            [lg setTitle:@"Log lỗi" forState:UIControlStateNormal]; [cp setTitle:@"Chép code" forState:UIControlStateNormal]; [tv scrollRangeToVisible:NSMakeRange(0, 0)];
        } });
    NDAdd(cl, ^(UIAction *a) { close(); });
    [dim addSubview:c]; [w addSubview:dim];
    [UIView animateWithDuration:0.25 animations:^{ dim.alpha = 1; } completion:nil];
}
static void Tap(void) { [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred]; Squeak(); }

static void BulkBegin(void);
static CALayer *AddHeartLayer(CALayer *parent, CGSize sz);
static CALayer *AddCosmos(CALayer *parent, CGSize sz);
static UIView *StarView(CGFloat size, UIColor *fill);
static void Ripple(UIView *host, CGPoint at);
static void RepeatPicked(NSArray *imgs); static void ChainPicked(NSArray *imgs);
static void ReplacePicked(NSArray *imgs); static void SinglePicked(NSArray *imgs); static void AlertWatch(BOOL on);
static void PresentPicker(NSInteger limit, int mode, BOOL ordered);
static UIViewController *FindWiz(void);
static void BulkPrepare(NSArray *imgs);
static void StartReplace(void);
static void ScanBegin(void);
static void LibImportPack(void);
static void LibOpen(void); static void LibSingleSet(NSMutableDictionary *set);
static void LibSingleOpen(void);
static void LibOpenKind(int k);
static void LibPinPicked(NSArray *imgs);
static void LibMediaPicked(NSArray *imgs);
static void LibPicked(NSArray *imgs);
static void ScanHistory(NSArray *imgs);
static void BulkRun(NSArray *imgs, NSArray *codes, NSArray *media);
static void MediaPicked(NSArray *media);
static int gPickMode = 0; // 0 = nhập QR hàng loạt, 1 = dò ảnh QR, 2 = ảnh thay media tự động, 3 = Thay Media, 4 = 1 code nhiều lần

static void QuickPill(NSString *msg);
static UIView *NDMascot(CGFloat S);
static UIImage *NDMascotImage(CGFloat S) {
    UIView *m = NDMascot(S);
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) { [m.layer renderInContext:c.CGContext]; }];
}
// gắn nhân vật đại diện lên đầu mọi hộp thoại hệ thống
static void NDDeco(UIAlertController *ac) {
    @try {
        NSTextAttachment *at = [NSTextAttachment new]; at.image = NDMascotImage(44); at.bounds = CGRectMake(0, -6, 44, 44);
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = NSTextAlignmentCenter; ps.paragraphSpacing = 4; ps.lineSpacing = 4;
        NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:@"\n" attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:10]}];
        [as appendAttributedString:[NSAttributedString attributedStringWithAttachment:at]];
        [as appendAttributedString:[[NSAttributedString alloc] initWithString:ac.title.length ? [@"\n" stringByAppendingString:ac.title] : @"" attributes:@{NSFontAttributeName: F(17, UIFontWeightHeavy), NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.80 blue:0.90 alpha:1]}]];
        [as addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, as.length)];
        [ac setValue:as forKey:@"attributedTitle"];
    } @catch (NSException *e) {}
}
static void QuickPill(NSString *msg) {
    UIWindow *w = KeyWindow(); if (!w || !msg.length) return;
    CGFloat maxW = w.bounds.size.width - 32, av = 42, pad = 12;
    UILabel *lb = Lbl(msg, F(14, UIFontWeightBold), TTxt(), CGRectZero); lb.numberOfLines = 3;
    CGSize ts = [lb sizeThatFits:CGSizeMake(maxW - av - pad * 3, 200)];
    CGFloat h = MAX(av + 16, ts.height + 22), wd = MIN(maxW, ts.width + av + pad * 3 + 4);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - wd) / 2, w.safeAreaInsets.top + 10, wd, h)];
    card.backgroundColor = TTheme() != 1 ? [UIColor colorWithRed:0.07 green:0.07 blue:0.10 alpha:0.97] : [UIColor colorWithRed:1 green:0.97 blue:0.985 alpha:0.97]; card.layer.cornerRadius = MIN(24, h / 2); card.layer.borderWidth = 1.5; card.layer.borderColor = [TA1() colorWithAlphaComponent:0.7].CGColor;
    card.layer.shadowColor = TA1().CGColor; card.layer.shadowOpacity = 0.35; card.layer.shadowRadius = 10; card.layer.shadowOffset = CGSizeMake(0, 4); card.userInteractionEnabled = NO;
    UIView *m = NDMascot(av); m.frame = CGRectMake(pad, (h - av) / 2, av, av); [card addSubview:m];
    lb.frame = CGRectMake(pad * 2 + av, (h - ts.height) / 2, ts.width + 2, ts.height); [card addSubview:lb];
    card.alpha = 0; card.transform = CGAffineTransformMakeTranslation(0, -16); [w addSubview:card];
    double hold = 1.6 + MIN(2.0, msg.length * 0.025);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.4 options:0 animations:^{ card.alpha = 1; card.transform = CGAffineTransformIdentity; } completion:^(BOOL f) {
        [UIView animateWithDuration:0.3 delay:hold options:0 animations:^{ card.alpha = 0; card.transform = CGAffineTransformMakeTranslation(0, -10); } completion:^(BOOL f2) { [card removeFromSuperview]; }];
    }];
}
static void QuickToast(NSString *msg) { QuickPill(msg); }
static void NDSheetFromAlert(UIAlertController *ac);
static void NDShowAlertTry(UIAlertController *ac, int n) {
    UIViewController *t = TopVC();
    BOOL busy = !t || t.isBeingDismissed || t.isBeingPresented || t.presentedViewController || [t isKindOfClass:NSClassFromString(@"PHPickerViewController")];
    if (busy && n < 50) { After(0.1, ^{ NDShowAlertTry(ac, n + 1); }); return; }   // bộ chọn ảnh còn đang đóng -> chờ rồi mới hiện
    NDSheetFromAlert(ac);
}
static void NDShowAlert(UIAlertController *ac) {
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; ac.view.tintColor = [UIColor colorWithRed:1 green:0.62 blue:0.78 alpha:1]; NDDeco(ac);
    NDShowAlertTry(ac, 0);
}
static void ConfirmPopup(NSString *title, NSString *msg, NSString *okTitle, void (^onOK)(void)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:okTitle ?: @"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { if (onOK) After(0.25, onOK); }]];
    NDShowAlert(ac);
}

static void ChoicePopup(NSString *title, NSString *msg, NSArray *labels, void (^pick)(NSInteger)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    for (NSUInteger i = 0; i < labels.count; i++) {
        NSInteger idx = (NSInteger)i;
        [ac addAction:[UIAlertAction actionWithTitle:labels[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { if (pick) After(0.25, ^{ pick(idx); }); }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}

static void ShowQRPreview(NSDictionary *e) {
    UIWindow *w = KeyWindow(); if (!w || ![e isKindOfClass:[NSDictionary class]]) return;
    NSString *code = e[@"code"];
    UIImage *img = [UIImage imageWithContentsOfFile:ImgPath(code)];
    UIView *dim = [[UIView alloc] initWithFrame:w.bounds]; dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4]; dim.alpha = 0;
    CGFloat top = w.safeAreaInsets.top + 20, bot = w.safeAreaInsets.bottom + 20, W2 = w.bounds.size.width;
    UILabel *t = Lbl(@"Ảnh QR đã nhập", F(20, UIFontWeightHeavy), GI(), CGRectMake(20, top, W2 - 40, 28)); t.textAlignment = NSTextAlignmentCenter; [dim addSubview:t];
    CGFloat ih = w.bounds.size.height - top - bot - 28 - 150;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(24, top + 40, W2 - 48, ih)];
    box.backgroundColor = GI(); box.layer.cornerRadius = 20; box.clipsToBounds = YES; [dim addSubview:box];
    if (img) {
        UIImageView *iv = [[UIImageView alloc] initWithImage:img]; iv.contentMode = UIViewContentModeScaleAspectFit; iv.frame = CGRectInset(box.bounds, 8, 8); [box addSubview:iv];
    } else {
        UILabel *n = Lbl(@"Không có ảnh lưu cho code này\n(nhập trước khi có tính năng lưu ảnh)", F(14, UIFontWeightMedium), GInk(), box.bounds);
        n.numberOfLines = 0; n.textAlignment = NSTextAlignmentCenter; [box addSubview:n];
    }
    UILabel *cl = Lbl(code, [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightBold], GI(), CGRectMake(24, top + 48 + ih, W2 - 48, 22));
    cl.textAlignment = NSTextAlignmentCenter; cl.adjustsFontSizeToFitWidth = YES; cl.minimumScaleFactor = 0.6; [dim addSubview:cl];
    void (^close)(void) = ^{ [UIView animateWithDuration:0.2 animations:^{ dim.alpha = 0; } completion:^(BOOL f) { [dim removeFromSuperview]; }]; };
    CGFloat by = w.bounds.size.height - bot - 96, bw = (W2 - 48 - 10) / 2;
    UIButton *b1 = [UIButton buttonWithType:UIButtonTypeSystem]; b1.frame = CGRectMake(24, by, bw, 44); b1.layer.cornerRadius = 22; b1.backgroundColor = GW(0.1);
    [b1 setTitle:@"Sao chép code" forState:UIControlStateNormal]; [b1 setTitleColor:GI() forState:UIControlStateNormal]; b1.titleLabel.font = F(14.5, UIFontWeightBold);
    NDAdd(b1, ^(UIAction *a) { UIPasteboard.generalPasteboard.string = code; [b1 setTitle:@"Đã sao chép" forState:UIControlStateNormal]; });
    UIButton *b2 = [UIButton buttonWithType:UIButtonTypeSystem]; b2.frame = CGRectMake(24 + bw + 10, by, bw, 44); b2.layer.cornerRadius = 22; b2.backgroundColor = GW(0.1);
    [b2 setTitle:@"Chia sẻ / Lưu ảnh" forState:UIControlStateNormal]; [b2 setTitleColor:GI() forState:UIControlStateNormal]; b2.titleLabel.font = F(14.5, UIFontWeightBold);
    b2.enabled = img != nil; b2.alpha = img ? 1 : 0.4;
    NDAdd(b2, ^(UIAction *a) {
        UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[img] applicationActivities:nil];
        av.popoverPresentationController.sourceView = b2; [TopVC() presentViewController:av animated:YES completion:nil];
    });
    UIButton *b3 = [UIButton buttonWithType:UIButtonTypeSystem]; b3.frame = CGRectMake(24, by + 52, W2 - 48, 44); b3.layer.cornerRadius = 22; b3.backgroundColor = GI();
    [b3 setTitle:@"Đóng" forState:UIControlStateNormal]; [b3 setTitleColor:GInk() forState:UIControlStateNormal]; b3.titleLabel.font = F(15, UIFontWeightHeavy);
    NDAdd(b3, ^(UIAction *a) { close(); });
    [dim addSubview:b1]; [dim addSubview:b2]; [dim addSubview:b3]; [w addSubview:dim];
    [UIView animateWithDuration:0.25 animations:^{ dim.alpha = 1; }];
}

#pragma mark - UI
static UIImage *PetalImage(CGFloat gray, int variant);
static CALayer *AddPetalLayer(CALayer *parent, CGSize sz, int count, CGFloat minW, CGFloat maxW, CGFloat opMul);

static UIView *gIntro, *gCover; // khai báo trước (định nghĩa tạm), dùng trong NDUI
static UILabel *gFpsLbl;
static UIImage *PolkaImage(void) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(30, 30) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextSetFillColorWithColor(c.CGContext, [UIColor colorWithRed:1 green:0.62 blue:0.80 alpha:0.16].CGColor);
        CGContextFillEllipseInRect(c.CGContext, CGRectMake(5, 5, 5, 5)); CGContextFillEllipseInRect(c.CGContext, CGRectMake(20, 20, 5, 5));
    }];
}
// Nhân vật chibi (tự vẽ, nhân vật riêng của tool): thân tròn trắng, tai, má hồng, mắt chớp, ngôi sao xoay trên đầu
static UIView *MascotView(CGFloat s) {
    // Nhân vật riêng của Huy Pham: bé tóc đen mái dài, mắt tròn to, khăn đỏ (tự vẽ bằng code)
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, s, s)];
    UIColor *ink = [UIColor colorWithRed:0.05 green:0.05 blue:0.06 alpha:1];
    UIColor *red = [UIColor colorWithRed:0.90 green:0.18 blue:0.15 alpha:1];
    CALayer *host = [CALayer layer]; host.frame = v.bounds; [v.layer addSublayer:host];
    CAShapeLayer *(^shape)(UIBezierPath *, UIColor *, UIColor *, CGFloat) = ^CAShapeLayer *(UIBezierPath *pp, UIColor *fill, UIColor *stroke, CGFloat lw) {
        CAShapeLayer *l = [CAShapeLayer layer]; l.path = pp.CGPath; l.fillColor = fill ? fill.CGColor : nil; l.strokeColor = stroke ? stroke.CGColor : nil; l.lineWidth = lw; l.lineJoin = kCALineJoinRound; l.lineCap = kCALineCapRound; [host addSublayer:l]; return l;
    };
    CGFloat lw = MAX(1.2, s * 0.018);
    // thân áo đen
    UIBezierPath *bd = [UIBezierPath bezierPath]; [bd moveToPoint:CGPointMake(s * 0.30, s * 0.82)]; [bd addLineToPoint:CGPointMake(s * 0.70, s * 0.82)]; [bd addLineToPoint:CGPointMake(s * 0.78, s * 1.0)]; [bd addLineToPoint:CGPointMake(s * 0.22, s * 1.0)]; [bd closePath];
    shape(bd, ink, nil, 0);
    // tóc sau (khối đen tròn + hai lọn buông)
    UIBezierPath *hr = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.12, s * 0.06, s * 0.76, s * 0.70)];
    for (int k = 0; k < 2; k++) {
        CGFloat x0 = k ? 0.88 : 0.12, dir = k ? -1 : 1;
        [hr moveToPoint:CGPointMake(s * x0, s * 0.45)]; [hr addLineToPoint:CGPointMake(s * (x0 + dir * 0.14), s * 0.90)]; [hr addLineToPoint:CGPointMake(s * (x0 + dir * 0.08), s * 0.40)]; [hr closePath];
    }
    shape(hr, ink, nil, 0);
    // mặt trắng
    shape([UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.25, s * 0.34, s * 0.50, s * 0.42)], UIColor.whiteColor, nil, 0);
    // mái đen chữ V
    UIBezierPath *fr = [UIBezierPath bezierPath]; [fr moveToPoint:CGPointMake(s * 0.18, s * 0.20)];
    [fr addCurveToPoint:CGPointMake(s * 0.50, s * 0.56) controlPoint1:CGPointMake(s * 0.28, s * 0.34) controlPoint2:CGPointMake(s * 0.42, s * 0.50)];
    [fr addCurveToPoint:CGPointMake(s * 0.82, s * 0.20) controlPoint1:CGPointMake(s * 0.58, s * 0.50) controlPoint2:CGPointMake(s * 0.74, s * 0.34)];
    [fr addLineToPoint:CGPointMake(s * 0.82, s * 0.10)]; [fr addLineToPoint:CGPointMake(s * 0.18, s * 0.10)]; [fr closePath];
    shape(fr, ink, nil, 0);
    // mắt to có chớp
    for (int k = 0; k < 2; k++) {
        CGFloat ex = s * (k ? 0.54 : 0.26), ey = s * 0.44, ed = s * 0.21;
        UIBezierPath *ep = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(ex, ey, ed, ed)];
        CALayer *eg = [CALayer layer]; eg.bounds = CGRectMake(0, 0, s, s); eg.anchorPoint = CGPointMake(0.5, (ey + ed / 2) / s); eg.position = CGPointMake(s / 2, ey + ed / 2); [host addSublayer:eg];
        CAShapeLayer *ring = [CAShapeLayer layer]; ring.path = ep.CGPath; ring.fillColor = UIColor.whiteColor.CGColor; ring.strokeColor = [UIColor colorWithWhite:0.2 alpha:1].CGColor; ring.lineWidth = lw; [eg addSublayer:ring];
        CAShapeLayer *pu = [CAShapeLayer layer]; pu.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(ex + ed * (k ? 0.12 : 0.30), ey + ed * 0.10, ed * 0.58, ed * 0.80)].CGPath; pu.fillColor = ink.CGColor; [eg addSublayer:pu];
        CAKeyframeAnimation *bk = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale.y"]; bk.values = @[@1, @1, @0.08, @1, @1]; bk.keyTimes = @[@0, @0.9, @0.935, @0.97, @1]; bk.duration = 3.8; bk.repeatCount = HUGE_VALF; [eg addAnimation:bk forKey:@"blink"];
    }
    // miệng nhỏ
    shape([UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.465, s * 0.665, s * 0.07, s * 0.05)], ink, nil, 0);
    // khăn đỏ
    UIBezierPath *sc = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(s * 0.28, s * 0.725, s * 0.44, s * 0.11) cornerRadius:s * 0.05];
    [sc moveToPoint:CGPointMake(s * 0.30, s * 0.77)]; [sc addLineToPoint:CGPointMake(s * 0.70, s * 0.80)];
    CAShapeLayer *scl = shape(sc, red, nil, 0); (void)scl;
    CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bob.fromValue = @0; bob.toValue = @(-s * 0.03); bob.duration = 1.0; bob.autoreverses = YES; bob.repeatCount = HUGE_VALF; bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [host addAnimation:bob forKey:@"bob"];
    return v;
}
static UIFont *Serif(CGFloat sz) { UIFont *f = [UIFont fontWithName:@"Didot-Italic" size:sz] ?: [UIFont fontWithName:@"Georgia-Italic" size:sz]; return f ?: [UIFont italicSystemFontOfSize:sz]; }
static UIFont *Mono(CGFloat sz, UIFontWeight w) { return [UIFont monospacedSystemFontOfSize:sz weight:w]; }
// hạt nhiễu phim (grain) để nền có cảm giác ảnh đen trắng cũ
static UIImage *GrainImage(void) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 1; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(96, 96) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        for (int i = 0; i < 2600; i++) { CGContextSetGrayFillColor(c.CGContext, (arc4random() & 1) ? 1 : 0, 0.55); CGContextFillRect(c.CGContext, CGRectMake(arc4random_uniform(96), arc4random_uniform(96), 1, 1)); }
    }];
}
static void AddBracket(CALayer *host, CGPoint at, int sx, int sy) {
    CAShapeLayer *l = [CAShapeLayer layer]; UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(at.x + sx * 16, at.y)]; [p addLineToPoint:at]; [p addLineToPoint:CGPointMake(at.x, at.y + sy * 16)];
    l.path = p.CGPath; l.strokeColor = W(0.75).CGColor; l.fillColor = nil; l.lineWidth = 1.3; [host addSublayer:l];
}
static CALayer *gCosHost; static CMMotionManager *gMM;
static void StartParallax(void) {
    if (!gCosHost) return;
    if (!gMM) gMM = [CMMotionManager new];
    if (!gMM.deviceMotionAvailable || gMM.deviceMotionActive) return;
    gMM.deviceMotionUpdateInterval = 1.0 / 30;
    [gMM startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *m, NSError *e) {
        if (!m || !gCosHost) return;
        double dx = MAX(-1.0, MIN(1.0, m.attitude.roll)) * -20, dy = MAX(-1.0, MIN(1.0, m.attitude.pitch - 0.9)) * 20;
        [CATransaction begin]; [CATransaction setDisableActions:YES]; gCosHost.transform = CATransform3DMakeTranslation(dx, dy, 0); [CATransaction commit];
    }];
}
static void StopParallax(void) { [gMM stopDeviceMotionUpdates]; gCosHost.transform = CATransform3DIdentity; }
@interface NDPass : UIView @end
@implementation NDPass
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { UIView *h = [super hitTest:p withEvent:e]; return h == self ? nil : h; }
@end
static CGPoint gSheetOrigin; static BOOL gSheetPlaced; static UIPanGestureRecognizer *gSheetPan;
@interface NDUI : NSObject <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *overlay, *dim, *sheet, *featuresView, *infoView, *seg, *segThumb, *fab;
@property (nonatomic, strong) UIButton *tabA, *tabB, *tabC;
@property (nonatomic, strong) UIView *historyView;
@property (nonatomic, strong) UITextField *histSearch;
@property (nonatomic, strong) UITableView *histTable;
@property (nonatomic, strong) UILabel *histCount;
@property (nonatomic, strong) NSArray *histData;
@property (nonatomic, strong) UILabel *hookLbl, *countLbl;
@property (nonatomic, assign) CGFloat H, W;
+ (instancetype)shared;
- (void)openSheet;
- (void)installIn:(UIWindow *)w;
- (void)showFabAt:(CGPoint)p;
- (void)hideFab;
- (void)armFabAutoHide;
@end

@interface NDPickQR : NSObject <PHPickerViewControllerDelegate> @end
static NDPickQR *gPickQR;
@implementation NDPickQR
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!results.count) { if (gPickMode == 2) { Log(@"[bulk] không chọn ảnh thay, nhập QR không thay ảnh"); After(0.4, ^{ BulkRun(gPendImgs, gPendCodes, nil); }); } return; }
    NSMutableArray *datas = [NSMutableArray array];
    for (NSUInteger i = 0; i < results.count; i++) [datas addObject:[NSNull null]];
    dispatch_group_t g = dispatch_group_create();
    for (NSUInteger i = 0; i < results.count; i++) {
        dispatch_group_enter(g);
        [results[i].itemProvider loadDataRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSData *d, NSError *e) {
            if (d) @synchronized (datas) { datas[i] = d; }
            dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{
        NSMutableArray *out = [NSMutableArray array];
        for (id d in datas) if ([d isKindOfClass:[NSData class]]) [out addObject:d];
        Log([NSString stringWithFormat:@"[bulk] đã chọn %lu ảnh, đọc được %lu", (unsigned long)results.count, (unsigned long)out.count]);
        if (gPickMode == 1) ScanHistory(out); else if (gPickMode == 2) MediaPicked(out); else if (gPickMode == 3) ReplacePicked(out); else if (gPickMode == 4) RepeatPicked(out); else if (gPickMode == 5) ChainPicked(out); else if (gPickMode == 7) LibPicked(out); else if (gPickMode == 8) LibPinPicked(out); else if (gPickMode == 9) LibMediaPicked(out); else if (gPickMode == 6) SinglePicked(out); else BulkPrepare(out);
    });
}
@end


#pragma mark - Nút gắn thẳng vào màn hình Multi-layer của app

#pragma mark - Giao diện kawaii (nền màu nước hồng, hoa anh đào, sao, tim, nơ) + nhân vật riêng + intro
static UIBezierPath *NDHeartPath(CGFloat w, CGFloat h);
static void NDDrawGlyph(int kind, CGPoint c, CGFloat r, CGFloat rot, UIColor *col) {
    CGContextRef g = UIGraphicsGetCurrentContext(); if (!g) return;
    CGContextSaveGState(g); CGContextTranslateCTM(g, c.x, c.y); CGContextRotateCTM(g, rot); [col setFill];
    switch (kind) {
        case 0: {   // hoa 5 cánh
            for (int i = 0; i < 5; i++) { CGContextSaveGState(g); CGContextRotateCTM(g, i * 2 * M_PI / 5); [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r * 0.34, -r, r * 0.68, r * 0.95)] fill]; CGContextRestoreGState(g); }
            [[UIColor colorWithWhite:1 alpha:0.75] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r * 0.14, -r * 0.14, r * 0.28, r * 0.28)] fill]; break; }
        case 1: {   // sao 5 cánh
            UIBezierPath *p = [UIBezierPath bezierPath];
            for (int i = 0; i < 10; i++) { double a = -M_PI / 2 + i * M_PI / 5, rr = (i % 2) ? r * 0.48 : r; CGPoint q = CGPointMake(cos(a) * rr, sin(a) * rr); if (!i) [p moveToPoint:q]; else [p addLineToPoint:q]; }
            [p closePath]; p.lineJoinStyle = kCGLineJoinRound; p.lineWidth = r * 0.18; [col setStroke]; [p stroke]; [p fill]; break; }
        case 2: {   // lấp lánh 4 cánh
            UIBezierPath *p = [UIBezierPath bezierPath]; CGFloat k = r * 0.14;
            [p moveToPoint:CGPointMake(0, -r)]; [p addQuadCurveToPoint:CGPointMake(r, 0) controlPoint:CGPointMake(k, -k)]; [p addQuadCurveToPoint:CGPointMake(0, r) controlPoint:CGPointMake(k, k)];
            [p addQuadCurveToPoint:CGPointMake(-r, 0) controlPoint:CGPointMake(-k, k)]; [p addQuadCurveToPoint:CGPointMake(0, -r) controlPoint:CGPointMake(-k, -k)]; [p fill]; break; }
        case 3: {   // tim
            CGContextTranslateCTM(g, -r, -r * 0.9); [NDHeartPath(2 * r, 1.8 * r) fill]; break; }
        default: {  // nơ
            UIBezierPath *l = [UIBezierPath bezierPath]; [l moveToPoint:CGPointZero]; [l addQuadCurveToPoint:CGPointMake(-r, -r * 0.55) controlPoint:CGPointMake(-r * 0.5, -r * 0.7)]; [l addLineToPoint:CGPointMake(-r, r * 0.55)]; [l addQuadCurveToPoint:CGPointZero controlPoint:CGPointMake(-r * 0.5, r * 0.7)];
            UIBezierPath *rr2 = [UIBezierPath bezierPath]; [rr2 moveToPoint:CGPointZero]; [rr2 addQuadCurveToPoint:CGPointMake(r, -r * 0.55) controlPoint:CGPointMake(r * 0.5, -r * 0.7)]; [rr2 addLineToPoint:CGPointMake(r, r * 0.55)]; [rr2 addQuadCurveToPoint:CGPointZero controlPoint:CGPointMake(r * 0.5, r * 0.7)];
            [l fill]; [rr2 fill]; [[UIColor colorWithWhite:1 alpha:0.55] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r * 0.2, -r * 0.2, r * 0.4, r * 0.4)] fill]; break; }
    }
    CGContextRestoreGState(g);
}
static UIImage *NDGlyphImg(int kind, CGFloat s, UIColor *c) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { NDDrawGlyph(kind, CGPointMake(s / 2, s / 2), s / 2 * 0.9, 0, c); }];
}
static NSMutableDictionary *gKawaiiCache;
static UIImage *NDKawaiiBG(CGSize sz) {
    NSString *key = [NSString stringWithFormat:@"%.0fx%.0f", sz.width, sz.height];
    if (!gKawaiiCache) gKawaiiCache = [NSMutableDictionary dictionary];
    if (gKawaiiCache[key]) return gKawaiiCache[key];
    __block uint32_t seed = 20261128;
    double (^rnd)(void) = ^double{ seed = seed * 1664525u + 1013904223u; return (seed >> 8) / 16777216.0; };
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = MIN(fm.scale, 2);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz format:fm];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef g = ctx.CGContext; [[UIColor colorWithRed:1 green:0.975 blue:0.985 alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, sz.width, sz.height));
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        for (int i = 0; i < 16; i++) {   // vệt màu nước hồng loang
            CGPoint c = CGPointMake(sz.width * (i % 3 == 0 ? 0.1 + rnd() * 0.5 : rnd()), sz.height * rnd()); CGFloat rad = MAX(sz.width, sz.height) * (0.16 + rnd() * 0.22);
            CGFloat cols[8] = {1, 0.80, 0.88, 0.30 + rnd() * 0.18, 1, 0.80, 0.88, 0};
            CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2); CGContextDrawRadialGradient(g, gr, c, 0, c, rad, 0); CGGradientRelease(gr);
        }
        CGColorSpaceRelease(cs);
        int n = (int)MAX(14, sz.width * sz.height / 9000);
        NSArray *pal = @[[UIColor colorWithRed:1 green:0.70 blue:0.82 alpha:0.85], [UIColor colorWithRed:1 green:0.80 blue:0.88 alpha:0.9], [UIColor colorWithRed:0.97 green:0.62 blue:0.78 alpha:0.8], [UIColor colorWithWhite:1 alpha:0.95], [UIColor colorWithRed:1 green:0.90 blue:0.66 alpha:0.9]];
        for (int i = 0; i < n; i++) {
            int kind = (int)(rnd() * 5.0); if (kind > 4) kind = 4; double sx = rnd(), sy = rnd(), rr = 4 + rnd() * (kind == 4 ? 9 : 8), rot = rnd() * M_PI * 2;
            UIColor *c = pal[(int)(rnd() * pal.count) % pal.count]; if (kind == 0) c = pal[(int)(rnd() * 3) % 3];
            NDDrawGlyph(kind, CGPointMake(sx * sz.width, sy * sz.height), rr, kind == 4 ? (rnd() - 0.5) * 0.8 : rot, c);
        }
        for (int i = 0; i < n * 2; i++) { [[UIColor colorWithRed:1 green:0.74 blue:0.84 alpha:0.55] setFill]; double d = 1 + rnd() * 2; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(rnd() * sz.width, rnd() * sz.height, d, d)] fill]; }
    }];
    gKawaiiCache[key] = img; return img;
}
// Nhân vật riêng của tool: bé thỏ "Bông" (nhân vật gốc, cố định)
static NSString *NDMascotPath(void) { return NDDocFile(@"huypham_mascot.png"); }
static UIView *NDMascotRabbit(CGFloat S) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    CGFloat u = S / 200.0;
    UIColor *ink = [UIColor colorWithRed:0.30 green:0.24 blue:0.42 alpha:1], *fur = [UIColor colorWithRed:0.99 green:0.98 blue:1 alpha:1],
            *lav = [UIColor colorWithRed:0.80 green:0.74 blue:1 alpha:1], *mint = [UIColor colorWithRed:0.50 green:0.86 blue:0.80 alpha:1], *blush = [UIColor colorWithRed:1 green:0.66 blue:0.78 alpha:1];
    CAShapeLayer *(^shape)(UIBezierPath *, UIColor *, UIColor *, CGFloat) = ^CAShapeLayer *(UIBezierPath *pp, UIColor *fill, UIColor *stroke, CGFloat lw) {
        CAShapeLayer *l = [CAShapeLayer layer]; l.path = pp.CGPath; l.fillColor = fill ? fill.CGColor : nil; l.strokeColor = stroke ? stroke.CGColor : nil; l.lineWidth = lw * u;
        l.lineJoin = kCALineJoinRound; l.lineCap = kCALineCapRound; [v.layer addSublayer:l]; return l; };
    UIBezierPath *(^oval)(CGFloat, CGFloat, CGFloat, CGFloat) = ^UIBezierPath *(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x * u, y * u, w * u, h * u)]; };
    UIBezierPath *(^rot)(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = ^UIBezierPath *(CGFloat cx, CGFloat cy, CGFloat rx, CGFloat ry, CGFloat deg) {
        UIBezierPath *t = [UIBezierPath bezierPathWithOvalInRect:CGRectMake((cx - rx) * u, (cy - ry) * u, 2 * rx * u, 2 * ry * u)];
        CGAffineTransform tr = CGAffineTransformTranslate(CGAffineTransformRotate(CGAffineTransformMakeTranslation(cx * u, cy * u), deg * M_PI / 180), -cx * u, -cy * u); [t applyTransform:tr]; return t; };
    UIBezierPath *(^line)(CGFloat, CGFloat, CGFloat, CGFloat) = ^UIBezierPath *(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2) {
        UIBezierPath *t = [UIBezierPath bezierPath]; [t moveToPoint:CGPointMake(x1 * u, y1 * u)]; [t addLineToPoint:CGPointMake(x2 * u, y2 * u)]; return t; };
    shape(oval(50, 181, 100, 10), [UIColor colorWithRed:0.3 green:0.24 blue:0.42 alpha:0.13], nil, 0);
    // tai dài dựng đứng + phần trong tai tím nhạt
    shape(rot(66, 52, 19, 46, -9), fur, ink, 3.4); shape(rot(134, 52, 19, 46, 9), fur, ink, 3.4);
    shape(rot(66, 56, 9, 31, -9), lav, nil, 0); shape(rot(134, 56, 9, 31, 9), lav, nil, 0);
    // đầu tròn
    shape(oval(22, 74, 156, 112), fur, ink, 3.6);
    // chỏm tóc + má hồng
    shape(oval(92, 76, 16, 11), fur, nil, 0); { UIBezierPath *t = [UIBezierPath bezierPath]; [t moveToPoint:CGPointMake(94 * u, 78 * u)]; [t addQuadCurveToPoint:CGPointMake(100 * u, 70 * u) controlPoint:CGPointMake(93 * u, 70 * u)]; [t addQuadCurveToPoint:CGPointMake(106 * u, 78 * u) controlPoint:CGPointMake(107 * u, 70 * u)]; shape(t, nil, ink, 2.6); }
    shape(oval(34, 128, 28, 17), [blush colorWithAlphaComponent:0.6], nil, 0); shape(oval(138, 128, 28, 17), [blush colorWithAlphaComponent:0.6], nil, 0);
    // mắt tròn đen long lanh
    for (int i = 0; i < 2; i++) { CGFloat cx = i ? 132 : 68;
        shape(oval(cx - 9, 108, 18, 22), ink, nil, 0); shape(oval(cx - 5.5, 111, 8, 9), UIColor.whiteColor, nil, 0); shape(oval(cx + 1, 122, 4, 4.5), [UIColor colorWithWhite:1 alpha:0.85], nil, 0); }
    // mũi nhỏ + miệng w
    shape(oval(95, 124, 10, 7), blush, ink, 1.6);
    { UIBezierPath *m = [UIBezierPath bezierPath]; [m moveToPoint:CGPointMake(100 * u, 131 * u)]; [m addQuadCurveToPoint:CGPointMake(90 * u, 138 * u) controlPoint:CGPointMake(98 * u, 144 * u)];
      [m moveToPoint:CGPointMake(100 * u, 131 * u)]; [m addQuadCurveToPoint:CGPointMake(110 * u, 138 * u) controlPoint:CGPointMake(102 * u, 144 * u)]; shape(m, nil, ink, 2.6); }
    // khăn quàng bạc hà + ngôi sao nhỏ
    shape(rot(100, 182, 40, 10, 0), mint, ink, 2.8); shape(oval(104, 180, 22, 24), mint, ink, 2.8);
    { CALayer *g = [CALayer layer]; g.contents = (id)NDGlyphImg(1, 64, [UIColor colorWithRed:1 green:0.84 blue:0.45 alpha:1]).CGImage; g.frame = CGRectMake(108 * u, 184 * u, 14 * u, 14 * u); [v.layer addSublayer:g]; }
    // tim + lấp lánh
    { CALayer *g = [CALayer layer]; g.contents = (id)NDGlyphImg(3, 64, lav).CGImage; g.frame = CGRectMake(162 * u, 70 * u, 24 * u, 24 * u); [v.layer addSublayer:g]; }
    { CALayer *g = [CALayer layer]; g.contents = (id)NDGlyphImg(2, 64, mint).CGImage; g.frame = CGRectMake(12 * u, 84 * u, 20 * u, 20 * u); [v.layer addSublayer:g]; }
    return v;
}

// Nhân vật mới: ảnh em bé (ảnh 1 người dùng gửi), cắt tròn
static const char kBabyB64[] = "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";
static UIImage *NDBabyImage(void) {
    static UIImage *im; static BOOL tried;
    if (tried) return im; tried = YES;
    NSData *d = [[NSData alloc] initWithBase64EncodedString:[NSString stringWithUTF8String:kBabyB64] options:NSDataBase64DecodingIgnoreUnknownCharacters];
    im = d ? [UIImage imageWithData:d] : nil; return im;
}
static UIView *NDMascot(CGFloat S) {
    UIImage *bi = NDBabyImage();
    if (!bi) return NDMascotRabbit(S);   // không đọc được ảnh -> dùng lại thỏ cũ
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    CALayer *g = [CALayer layer]; g.frame = v.bounds; g.contents = (id)bi.CGImage; g.contentsGravity = kCAGravityResizeAspectFill;
    g.cornerRadius = S / 2; g.masksToBounds = YES; g.borderWidth = MAX(1.5, S * 0.03); g.borderColor = [UIColor colorWithWhite:1 alpha:0.9].CGColor;
    [v.layer addSublayer:g];
    return v;
}
static void NDFabRefresh(void);
#pragma mark - Menu thực thụ: 2 giao diện, màu mix, nền ảnh/video/gif, font, ngăn gập
static UIImage *NDDarkBG(CGSize sz, BOOL pat) {
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 1;
    UIColor *a1 = TA1(), *a2 = TA2();
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef g = ctx.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat c[8] = {0.03, 0.03, 0.05, 1, 0.10, 0.08, 0.16, 1};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, c, NULL, 2); CGContextDrawLinearGradient(g, gr, CGPointMake(0, 0), CGPointMake(sz.width * 0.4, sz.height), 0); CGGradientRelease(gr);
        CGFloat R = MAX(sz.width, sz.height);
        for (int i = 0; i < 2; i++) {
            CGFloat r, gg, b, a; [i ? a2 : a1 getRed:&r green:&gg blue:&b alpha:&a];
            CGFloat cc[8] = {r, gg, b, i ? 0.22 : 0.30, r, gg, b, 0};
            CGPoint p = i ? CGPointMake(0, sz.height) : CGPointMake(sz.width * 0.95, 0);
            CGGradientRef rg = CGGradientCreateWithColorComponents(cs, cc, NULL, 2); CGContextDrawRadialGradient(g, rg, p, 0, p, R * 0.8, 0); CGGradientRelease(rg);
        }
        if (pat) {
            CGContextSetLineWidth(g, 0.6); CGContextSetStrokeColorWithColor(g, [UIColor colorWithWhite:1 alpha:0.045].CGColor);
            for (CGFloat x = 0; x < sz.width; x += 26) { CGContextMoveToPoint(g, x, 0); CGContextAddLineToPoint(g, x, sz.height); }
            for (CGFloat y = 0; y < sz.height; y += 26) { CGContextMoveToPoint(g, 0, y); CGContextAddLineToPoint(g, sz.width, y); }
            CGContextStrokePath(g);
            CGContextSetLineWidth(g, 1.2);
            for (int i = 0; i < 6; i++) {
                CGContextSetStrokeColorWithColor(g, [(i % 2 ? a2 : a1) colorWithAlphaComponent:0.13].CGColor);
                CGFloat x0 = sz.width * (0.1 + 0.17 * i); CGContextMoveToPoint(g, x0, sz.height); CGContextAddLineToPoint(g, x0 + sz.height * 0.55, 0); CGContextStrokePath(g);
            }
        }
        CGColorSpaceRelease(cs);
    }];
}
static NSMutableDictionary *gTintCache;
static UIImage *NDTintKawaii(UIImage *src) {
    if (TCol(1) == 0xE8558F) return src;
    CGFloat h, s, b, a; [TA1() getHue:&h saturation:&s brightness:&b alpha:&a];
    NSString *key = [NSString stringWithFormat:@"%.0fx%.0f-%u", src.size.width, src.size.height, TCol(1)];
    if (!gTintCache) gTintCache = [NSMutableDictionary dictionary];
    if (gTintCache[key]) return gTintCache[key];
    CIImage *ci = [[CIImage alloc] initWithImage:src]; if (!ci) return src;
    CIFilter *f = [CIFilter filterWithName:@"CIHueAdjust"]; [f setValue:ci forKey:kCIInputImageKey]; [f setValue:@((h - 0.94) * 2 * M_PI) forKey:kCIInputAngleKey]; ci = f.outputImage;
    CIFilter *c2 = [CIFilter filterWithName:@"CIColorControls"]; [c2 setValue:ci forKey:kCIInputImageKey]; [c2 setValue:@(MAX(0.15, MIN(1.3, s / 0.6))) forKey:kCIInputSaturationKey]; ci = c2.outputImage;
    static CIContext *cx; if (!cx) cx = [CIContext contextWithOptions:nil];
    CGImageRef cg = ci ? [cx createCGImage:ci fromRect:ci.extent] : NULL; if (!cg) return src;
    UIImage *o = [UIImage imageWithCGImage:cg scale:src.scale orientation:UIImageOrientationUp]; CGImageRelease(cg);
    gTintCache[key] = o; return o;
}
static UIImage *NDGifImage(NSString *path) {
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL); if (!src) return nil;
    size_t n = CGImageSourceGetCount(src); size_t step = n > 80 ? (n + 79) / 80 : 1;
    NSMutableArray *fr = [NSMutableArray array]; double total = 0;
    for (size_t i = 0; i < n; i += step) {
        NSDictionary *o = @{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @640};
        CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, i, (__bridge CFDictionaryRef)o); if (!cg) continue;
        [fr addObject:[UIImage imageWithCGImage:cg]]; CGImageRelease(cg);
        NSDictionary *pr = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(src, i, NULL); NSDictionary *gd = pr[(id)kCGImagePropertyGIFDictionary];
        double d = [gd[(id)kCGImagePropertyGIFUnclampedDelayTime] doubleValue]; if (d <= 0.011) d = [gd[(id)kCGImagePropertyGIFDelayTime] doubleValue]; if (d <= 0.011) d = 0.1; total += d * step;
    }
    CFRelease(src); if (!fr.count) return nil;
    return fr.count == 1 ? fr[0] : [UIImage animatedImageWithImages:fr duration:MAX(total, 0.2)];
}
@interface NDBgHost : UIView
@property (nonatomic, strong) AVPlayer *player; @property (nonatomic, strong) AVPlayerLayer *pl; @property (nonatomic, strong) id obs; @property (nonatomic, assign) BOOL media;
- (void)stop;
@end
@implementation NDBgHost
- (void)layoutSubviews { [super layoutSubviews]; self.pl.frame = self.bounds; for (UIView *s in self.subviews) s.frame = self.bounds; }
- (void)stop { if (self.obs) { [[NSNotificationCenter defaultCenter] removeObserver:self.obs]; self.obs = nil; } [self.player pause]; self.player = nil; }
- (void)willMoveToWindow:(UIWindow *)w { if (!w) [self stop]; }
- (void)dealloc { [self stop]; }
@end
static int TBgMode(void) {
    int m = (int)[UD() integerForKey:@"nd.bg"]; if (m < 1 || m > 3) return 0;
    NSString *e = m == 1 ? @"png" : (m == 2 ? @"gif" : @"mov");
    return [[NSFileManager defaultManager] fileExistsAtPath:NDDocFile([@"huypham_bg." stringByAppendingString:e])] ? m : 0;
}
static NSString *TBgFile(int m) { return NDDocFile([@"huypham_bg." stringByAppendingString:m == 1 ? @"png" : (m == 2 ? @"gif" : @"mov")]); }
static CGFloat TBgDim(void) { return [UD() objectForKey:@"nd.bgdim"] ? [UD() floatForKey:@"nd.bgdim"] : 0.35; }
static NDBgHost *NDBgMake(CGSize sz) {
    NDBgHost *h = [[NDBgHost alloc] initWithFrame:CGRectMake(0, 0, sz.width, sz.height)]; h.clipsToBounds = YES; h.userInteractionEnabled = NO;
    h.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    int m = TBgMode(); UIView *content = nil;
    if (m == 1 || m == 2) {
        UIImage *im = m == 1 ? [UIImage imageWithContentsOfFile:TBgFile(1)] : NDGifImage(TBgFile(2));
        if (im) { UIImageView *iv = [[UIImageView alloc] initWithImage:im]; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; if (m == 2) [iv startAnimating]; content = iv; }
    } else if (m == 3) {
        AVPlayerItem *it = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:TBgFile(3)]]; AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.muted = YES; p.actionAtItemEnd = AVPlayerActionAtItemEndNone;
        AVPlayerLayer *pl = [AVPlayerLayer playerLayerWithPlayer:p]; pl.videoGravity = AVLayerVideoGravityResizeAspectFill; pl.frame = h.bounds; [h.layer addSublayer:pl];
        h.player = p; h.pl = pl; h.media = YES;
        __weak AVPlayer *wp = p;
        h.obs = [[NSNotificationCenter defaultCenter] addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:it queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) { [wp seekToTime:kCMTimeZero]; [wp play]; }];
        [p play];
    }
    if (content) { h.media = YES; [h addSubview:content]; }
    if (h.media) { UIView *dm = [[UIView alloc] initWithFrame:h.bounds]; dm.backgroundColor = [UIColor colorWithWhite:0 alpha:TBgDim()]; [h addSubview:dm]; return h; }
    BOOL pat = (TFx() & 4) != 0; UIImage *img;
    if (TTheme() != 1) img = NDDarkBG(sz, pat);
    else if (pat) img = NDTintKawaii(NDKawaiiBG(sz));
    else {
        UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 1; UIColor *a2 = TA2();
        img = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [TPanelBg() setFill]; UIRectFill(CGRectMake(0, 0, sz.width, sz.height)); CGFloat r, gg, b, a; [a2 getRed:&r green:&gg blue:&b alpha:&a];
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB(); CGFloat cc[8] = {r, gg, b, 0.35, r, gg, b, 0}; CGGradientRef rg = CGGradientCreateWithColorComponents(cs, cc, NULL, 2);
            CGContextDrawRadialGradient(ctx.CGContext, rg, CGPointMake(sz.width, 0), 0, CGPointMake(sz.width, 0), MAX(sz.width, sz.height) * 0.9, 0); CGGradientRelease(rg); CGColorSpaceRelease(cs);
        }];
    }
    UIImageView *iv = [[UIImageView alloc] initWithImage:img]; [h addSubview:iv]; return h;
}
static void NDFxEmit(UIView *host, CGSize sz) {
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = CGRectMake(0, 0, sz.width, sz.height); em.emitterPosition = CGPointMake(sz.width / 2, -8); em.emitterSize = CGSizeMake(sz.width, 2); em.emitterShape = kCAEmitterLayerLine;
    NSMutableArray *cells = [NSMutableArray array]; int th = (TTheme() == 1);
    int kinds[3]; if (th) { kinds[0] = 0; kinds[1] = 3; kinds[2] = 1; } else { kinds[0] = 1; kinds[1] = 2; kinds[2] = 2; }
    for (int i = 0; i < 3; i++) {
        CAEmitterCell *c = [CAEmitterCell emitterCell]; c.contents = (id)NDGlyphImg(kinds[i], 22, i == 2 ? TA2() : TA1()).CGImage;
        c.birthRate = 0.9f; c.lifetime = 9; c.velocity = 34; c.velocityRange = 18; c.yAcceleration = 4; c.emissionLongitude = M_PI_2; c.emissionRange = 0.6;
        c.spin = 0.4; c.spinRange = 1.2; c.scale = 0.55; c.scaleRange = 0.35; c.alphaSpeed = -0.04; [cells addObject:c];
    }
    em.emitterCells = cells; [host.layer addSublayer:em];
}

// ===== Hiệu ứng thêm: bong bóng · tuyết · đom đóm · tim bay · cực quang · lấp lánh =====
static UIImage *NDDotImg(CGFloat d, UIColor *c, BOOL ring) {
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(d, d) format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef g = ctx.CGContext; CGRect r = CGRectInset(CGRectMake(0, 0, d, d), 1, 1);
        if (ring) {
            CGContextSetFillColorWithColor(g, [c colorWithAlphaComponent:0.10].CGColor); CGContextFillEllipseInRect(g, r);
            CGContextSetStrokeColorWithColor(g, [c colorWithAlphaComponent:0.85].CGColor); CGContextSetLineWidth(g, 1.4); CGContextStrokeEllipseInRect(g, r);
            CGContextSetFillColorWithColor(g, [UIColor colorWithWhite:1 alpha:0.85].CGColor); CGContextFillEllipseInRect(g, CGRectMake(d * 0.25, d * 0.2, d * 0.18, d * 0.12));
        } else {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB(); CGFloat comps[8]; [c getRed:&comps[0] green:&comps[1] blue:&comps[2] alpha:nil]; comps[3] = 1; comps[4] = comps[0]; comps[5] = comps[1]; comps[6] = comps[2]; comps[7] = 0;
            CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, NULL, 2); CGContextDrawRadialGradient(g, gr, CGPointMake(d / 2, d / 2), 0, CGPointMake(d / 2, d / 2), d / 2, 0); CGGradientRelease(gr); CGColorSpaceRelease(cs);
        }
    }];
}
static CAEmitterLayer *NDEmitter(CGSize sz, CGPoint pos, CGSize esz, NSString *shape) {
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = CGRectMake(0, 0, sz.width, sz.height); em.emitterPosition = pos; em.emitterSize = esz; em.emitterShape = shape; return em;
}
static void NDFxExtra(UIView *host, CGSize sz, int fx) {
    UIColor *a1 = TA1(), *a2 = TA2();
    if (fx & 16) {   // bong bóng nổi lên
        CAEmitterLayer *em = NDEmitter(sz, CGPointMake(sz.width / 2, sz.height + 8), CGSizeMake(sz.width, 2), kCAEmitterLayerLine); NSMutableArray *cs = [NSMutableArray array];
        for (int i = 0; i < 2; i++) { CAEmitterCell *c = [CAEmitterCell emitterCell]; c.contents = (id)NDDotImg(34, i ? a2 : a1, YES).CGImage; c.birthRate = 0.7f; c.lifetime = 11; c.velocity = 38; c.velocityRange = 22; c.emissionLongitude = -M_PI_2; c.emissionRange = 0.35; c.xAcceleration = 0; c.scale = 0.5; c.scaleRange = 0.4; c.alphaSpeed = -0.07; c.spin = 0; [cs addObject:c]; }
        em.emitterCells = cs; [host.layer addSublayer:em];
    }
    if (fx & 32) {   // tuyết rơi
        CAEmitterLayer *em = NDEmitter(sz, CGPointMake(sz.width / 2, -8), CGSizeMake(sz.width, 2), kCAEmitterLayerLine); CAEmitterCell *c = [CAEmitterCell emitterCell];
        c.contents = (id)NDDotImg(14, UIColor.whiteColor, NO).CGImage; c.birthRate = 7; c.lifetime = 12; c.velocity = 24; c.velocityRange = 14; c.emissionLongitude = M_PI_2; c.emissionRange = 0.5; c.yAcceleration = 3;
        c.scale = 0.5; c.scaleRange = 0.35; c.alphaSpeed = -0.05; em.emitterCells = @[c]; [host.layer addSublayer:em];
    }
    if (fx & 64) {   // đom đóm lập lòe
        CAEmitterLayer *em = NDEmitter(sz, CGPointMake(sz.width / 2, sz.height / 2), sz, kCAEmitterLayerRectangle); CAEmitterCell *c = [CAEmitterCell emitterCell];
        c.contents = (id)NDDotImg(26, [UIColor colorWithRed:1 green:0.93 blue:0.45 alpha:1], NO).CGImage; c.birthRate = 3; c.lifetime = 6; c.lifetimeRange = 2; c.velocity = 10; c.velocityRange = 8; c.emissionRange = M_PI * 2;
        c.scale = 0.45; c.scaleRange = 0.3; c.alphaRange = 0.5; c.alphaSpeed = -0.16; em.emitterCells = @[c]; [host.layer addSublayer:em];
    }
    if (fx & 128) {  // tim bay lên
        CAEmitterLayer *em = NDEmitter(sz, CGPointMake(sz.width / 2, sz.height + 10), CGSizeMake(sz.width, 2), kCAEmitterLayerLine); NSMutableArray *cs = [NSMutableArray array];
        for (int i = 0; i < 2; i++) { CAEmitterCell *c = [CAEmitterCell emitterCell]; c.contents = (id)NDGlyphImg(3, 24, i ? a2 : a1).CGImage; c.birthRate = 0.55f; c.lifetime = 10; c.velocity = 44; c.velocityRange = 20; c.emissionLongitude = -M_PI_2; c.emissionRange = 0.4; c.spin = 0.2; c.spinRange = 0.5; c.scale = 0.5; c.scaleRange = 0.3; c.alphaSpeed = -0.08; [cs addObject:c]; }
        em.emitterCells = cs; [host.layer addSublayer:em];
    }
    if (fx & 512) {  // lấp lánh nhấp nháy
        CAEmitterLayer *em = NDEmitter(sz, CGPointMake(sz.width / 2, sz.height / 2), sz, kCAEmitterLayerRectangle); CAEmitterCell *c = [CAEmitterCell emitterCell];
        c.contents = (id)NDGlyphImg(2, 22, UIColor.whiteColor).CGImage; c.birthRate = 2.2f; c.lifetime = 2.6f; c.lifetimeRange = 1; c.velocity = 0; c.scale = 0.5; c.scaleRange = 0.3; c.scaleSpeed = 0.1; c.alphaRange = 0.4; c.alphaSpeed = -0.4; c.spin = 0.6; c.spinRange = 0.6;
        em.emitterCells = @[c]; [host.layer addSublayer:em];
    }
    if (fx & 256) {  // cực quang: các quầng màu trôi chậm
        UIColor *cols[3] = {a1, a2, a1}; CGPoint st[3] = {CGPointMake(0.15, 0.2), CGPointMake(0.85, 0.5), CGPointMake(0.4, 0.95)}, en[3] = {CGPointMake(0.85, 0.35), CGPointMake(0.2, 0.75), CGPointMake(0.8, 0.15)};
        for (int i = 0; i < 3; i++) {
            CGFloat r = MAX(sz.width, sz.height) * 0.42; CAGradientLayer *g = [CAGradientLayer layer]; g.type = kCAGradientLayerRadial; g.bounds = CGRectMake(0, 0, r * 2, r * 2); g.position = CGPointMake(sz.width * st[i].x, sz.height * st[i].y);
            g.colors = @[(id)[cols[i] colorWithAlphaComponent:0.26].CGColor, (id)[cols[i] colorWithAlphaComponent:0].CGColor]; g.startPoint = CGPointMake(0.5, 0.5); g.endPoint = CGPointMake(1, 1); [host.layer addSublayer:g];
            CABasicAnimation *mv = [CABasicAnimation animationWithKeyPath:@"position"]; mv.fromValue = [NSValue valueWithCGPoint:g.position]; mv.toValue = [NSValue valueWithCGPoint:CGPointMake(sz.width * en[i].x, sz.height * en[i].y)]; mv.duration = 9 + i * 3; mv.autoreverses = YES; mv.repeatCount = HUGE_VALF; mv.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [g addAnimation:mv forKey:@"mv"];
            CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"]; op.fromValue = @0.5; op.toValue = @1; op.duration = 4 + i; op.autoreverses = YES; op.repeatCount = HUGE_VALF; [g addAnimation:op forKey:@"op"];
        }
    }
}

static UIView *gPanel; static NSArray *(^gPanelBuild)(void); static NSString *gPanelTitle, *gPanelSub; static void (^gPanelCancel)(void);
static NSMutableArray *gPanelItems, *gPanelFolds; static id gKbObs;
static BOOL gPanelTabbar, gTabAnim; static NSInteger gMainTab, gPrevTab;
static void NDPanelRender(BOOL anim, CGFloat keepOff);
static CAEmitterLayer *NDRainLayer(CGSize sz, CGFloat len, CGFloat slant, CGFloat alpha, float rate, CGFloat vel);
static void NDMeteor(CALayer *host, CGSize sz, BOOL big);
static void NDPanelWeather(UIView *host, CGSize sz);
static void NDPanelClose(void (^then)(void));
static void NDPanelRefresh(void) { if (!gPanel) return; UIScrollView *sc = (UIScrollView *)[gPanel viewWithTag:0x4E53]; NDPanelRender(NO, sc ? sc.contentOffset.y : 0); }
static void NDPanelOpen(NSString *title, NSString *sub, NSArray *(^build)(void)) {
    if (gPanel) { [gPanel removeFromSuperview]; gPanel = nil; }
    gPanelTitle = title; gPanelSub = sub; gPanelBuild = [build copy]; gPanelCancel = nil; gPanelTabbar = NO; NDPanelRender(YES, 0);
}
static void NDPanelOpenTabs(NSString *title, NSString *sub, NSArray *(^build)(void)) {
    if (gPanel) { [gPanel removeFromSuperview]; gPanel = nil; }
    gPanelTitle = title; gPanelSub = sub; gPanelBuild = [build copy]; gPanelCancel = nil; gPanelTabbar = YES; gPrevTab = gMainTab; NDPanelRender(YES, 0);
}
@interface NDPanelH : NSObject @end
@implementation NDPanelH
+ (void)tap:(UIControl *)b {
    NSInteger i = b.tag - 0x6000; if (i < 0 || i >= (NSInteger)gPanelItems.count) return;
    NSDictionary *it = gPanelItems[i]; void (^a)(void) = it[@"a"]; Tap();
    if ([it[@"keep"] boolValue]) { if (a) a(); NDPanelRefresh(); } else NDPanelClose(^{ if (a) After(0.12, a); });
}
+ (void)tog:(UISwitch *)sw {
    NSInteger i = sw.tag - 0x6000; if (i < 0 || i >= (NSInteger)gPanelItems.count) return;
    void (^s)(BOOL) = gPanelItems[i][@"s"]; if (s) s(sw.isOn); NDPanelRefresh();
}
+ (void)fold:(UIButton *)b {
    NSInteger i = b.tag - 0x7000; if (i < 0 || i >= (NSInteger)gPanelFolds.count) return;
    NSString *k = [@"nd.fold." stringByAppendingString:gPanelFolds[i][@"id"]]; [UD() setBool:![gPanelFolds[i][@"f"] boolValue] forKey:k]; Tap(); NDPanelRefresh();
}
+ (void)down:(UIControl *)b { [UIView animateWithDuration:0.2 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.6 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{ b.transform = CGAffineTransformMakeScale(0.95, 0.95); } completion:nil]; }
+ (void)up:(UIControl *)b { [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.5 initialSpringVelocity:0.9 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{ b.transform = CGAffineTransformIdentity; } completion:nil]; }
+ (void)tab:(UIButton *)b {
    NSInteger k = b.tag - 0x7800; if (k < 0 || k > 5 || k == gMainTab) return;
    gPrevTab = gMainTab; gMainTab = k; gTabAnim = YES; Tap();
    if (gHaptic) [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
    NDPanelRender(NO, 0);
}
+ (void)dim:(id)g { void (^c)(void) = gPanelCancel; NDPanelClose(^{ if (c) c(); }); }
+ (void)pan:(UIPanGestureRecognizer *)g {
    UIView *sh = [gPanel viewWithTag:0x4E52]; if (!sh) return; CGFloat ty = MAX(0, [g translationInView:gPanel].y);
    if (g.state == UIGestureRecognizerStateChanged) sh.transform = CGAffineTransformMakeTranslation(0, ty);
    else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (ty > 90 || [g velocityInView:gPanel].y > 900) [self dim:nil];
        else [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0.4 options:0 animations:^{ sh.transform = CGAffineTransformIdentity; } completion:nil];
    }
}
@end
static void NDPanelClose(void (^then)(void)) {
    UIView *r = gPanel; if (!r) { if (then) then(); return; }
    gPanel = nil; gPanelBuild = nil; [r endEditing:YES];
    if (gKbObs) { [[NSNotificationCenter defaultCenter] removeObserver:gKbObs]; gKbObs = nil; }
    UIView *sh = [r viewWithTag:0x4E52], *dm = [r viewWithTag:0x4E51];
    [UIView animateWithDuration:0.24 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ sh.transform = CGAffineTransformMakeTranslation(0, sh.bounds.size.height + 80); dm.alpha = 0; } completion:^(BOOL f) { [r removeFromSuperview]; if (then) then(); }];
}
// Lưới + vệt chéo mảnh phủ lên kính (công tắc "Họa tiết" trước đây không có tác dụng ở giao diện Liquid Glass)
static UIImage *NDGridOverlay(CGSize sz) {
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 2; fm.opaque = NO;
    UIColor *a1 = TA1(), *a2 = TA2();
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef g = ctx.CGContext; CGContextSetLineWidth(g, 0.5); CGContextSetStrokeColorWithColor(g, [UIColor colorWithWhite:1 alpha:0.07].CGColor);
        for (CGFloat x = 0; x < sz.width; x += 26) { CGContextMoveToPoint(g, x, 0); CGContextAddLineToPoint(g, x, sz.height); }
        for (CGFloat y = 0; y < sz.height; y += 26) { CGContextMoveToPoint(g, 0, y); CGContextAddLineToPoint(g, sz.width, y); }
        CGContextStrokePath(g); CGContextSetLineWidth(g, 1.1);
        for (int i = 0; i < 6; i++) {
            CGContextSetStrokeColorWithColor(g, [(i % 2 ? a2 : a1) colorWithAlphaComponent:0.20].CGColor);
            CGFloat x0 = sz.width * (0.05 + 0.18 * i); CGContextMoveToPoint(g, x0, sz.height); CGContextAddLineToPoint(g, x0 + sz.height * 0.55, 0); CGContextStrokePath(g);
        }
    }];
}
// ===== Trang trí panel v7: viền gradient, quầng sáng, chip icon, vệt sáng =====
static void NDPanelGradBorder(UIView *v, CGFloat radius, UIColor *c1, UIColor *c2, CGFloat w) {
    if (!v) return;
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = v.bounds;
    g.colors = @[(id)[c1 colorWithAlphaComponent:0.95].CGColor, (id)[c2 colorWithAlphaComponent:0.9].CGColor, (id)[c1 colorWithAlphaComponent:0.95].CGColor];
    g.startPoint = CGPointMake(0, 0); g.endPoint = CGPointMake(1, 1);
    CAShapeLayer *m = [CAShapeLayer layer]; m.frame = v.bounds;
    m.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(v.bounds, w / 2, w / 2) cornerRadius:MAX(1, radius - w / 2)].CGPath;
    m.fillColor = nil; m.strokeColor = UIColor.whiteColor.CGColor; m.lineWidth = w;
    g.mask = m;
    [v.layer addSublayer:g];
}
static void NDPanelBlob(UIView *parent, CGPoint c, CGFloat r, UIColor *col, CGFloat op) {
    if (!parent || r <= 0) return;
    CAGradientLayer *g = [CAGradientLayer layer]; g.type = kCAGradientLayerRadial;
    g.frame = CGRectMake(c.x - r, c.y - r, r * 2, r * 2);
    g.colors = @[(id)[col colorWithAlphaComponent:op].CGColor, (id)[col colorWithAlphaComponent:op * 0.35].CGColor, (id)[col colorWithAlphaComponent:0].CGColor];
    g.locations = @[@0, @0.55, @1];
    g.startPoint = CGPointMake(0.5, 0.5); g.endPoint = CGPointMake(1, 0.92);
    [parent.layer addSublayer:g];
}
static UIView *NDIconChip(CGFloat S, NSString *sym, UIColor *c1, UIColor *c2, CGFloat rad) {
    UIView *bd = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; bd.userInteractionEnabled = NO;
    bd.layer.cornerRadius = rad; bd.layer.cornerCurve = kCACornerCurveContinuous;
    CAGradientLayer *g = [CAGradientLayer layer]; g.frame = bd.bounds; g.cornerRadius = rad; g.cornerCurve = kCACornerCurveContinuous;
    g.colors = @[(id)c1.CGColor, (id)c2.CGColor]; g.startPoint = CGPointMake(0, 0); g.endPoint = CGPointMake(1, 1);
    [bd.layer addSublayer:g];
    CAGradientLayer *hi = [CAGradientLayer layer]; hi.frame = bd.bounds; hi.cornerRadius = rad;
    hi.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.30].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    hi.startPoint = CGPointMake(0.1, 0); hi.endPoint = CGPointMake(0.45, 1);
    [bd.layer addSublayer:hi];
    bd.layer.shadowColor = c1.CGColor; bd.layer.shadowOpacity = 0.38; bd.layer.shadowRadius = S * 0.22; bd.layer.shadowOffset = CGSizeMake(0, S * 0.09);
    UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:S * 0.46 weight:UIImageSymbolWeightSemibold];
    UIImageView *ic = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:sym withConfiguration:sc]];
    ic.tintColor = TLight(c1) ? [UIColor colorWithWhite:0.07 alpha:1] : UIColor.whiteColor;
    ic.contentMode = UIViewContentModeCenter; ic.frame = bd.bounds; ic.userInteractionEnabled = NO; [bd addSubview:ic];
    return bd;
}
static void NDVSheen(UIView *v, CGFloat radius, CGFloat alpha) {
    if (!v) return;
    CAGradientLayer *s = [CAGradientLayer layer];
    s.frame = CGRectMake(0, 0, v.bounds.size.width, v.bounds.size.height * 0.62);
    s.colors = @[(id)[UIColor colorWithWhite:1 alpha:alpha].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    s.startPoint = CGPointMake(0.15, 0); s.endPoint = CGPointMake(0.55, 1);
    s.cornerRadius = radius; s.masksToBounds = YES;
    [v.layer addSublayer:s];
}
static void NDPanelRender(BOOL anim, CGFloat keepOff) {
    UIWindow *w = KeyWindow(); if (!w || !gPanelBuild) return;
    if (gPanel) { [gPanel removeFromSuperview]; gPanel = nil; }
    if (gKbObs) { [[NSNotificationCenter defaultCenter] removeObserver:gKbObs]; gKbObs = nil; }
    int th = TTheme() == 1 ? 1 : 0, fx = TFx(); BOOL glassT = (TTheme() == 2); UIColor *a1 = TA1(), *a2 = TA2(), *tx = TTxt(), *sb = TSub(), *tl = TTile(), *tc = TTitleC();
    BOOL glow = (fx & 8) != 0;
    CGFloat W0 = w.bounds.size.width, H0 = w.bounds.size.height, M = 10, safeT = w.safeAreaInsets.top + 8, safeB = MAX(w.safeAreaInsets.bottom, 10);
    CGFloat PW = MIN(W0 - 2 * M, 500), PX = (W0 - PW) / 2, IN = 14, CW = PW - 2 * IN, HH = 92, TBH = gPanelTabbar ? 74 : 0;
    gPanelItems = [NSMutableArray array]; gPanelFolds = [NSMutableArray array];
    UIView *root = [[UIView alloc] initWithFrame:w.bounds]; root.tag = 0x4E50; root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIView *dim = [[UIView alloc] initWithFrame:root.bounds]; dim.tag = 0x4E51; dim.backgroundColor = th == 0 ? [UIColor colorWithWhite:0 alpha:0.6] : [UIColor colorWithRed:0.30 green:0.10 blue:0.20 alpha:0.38]; dim.alpha = anim ? 0 : 1;
    [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:[NDPanelH class] action:@selector(dim:)]]; [root addSubview:dim];
    // ---- nội dung cuộn
    UIView *ct = [[UIView alloc] initWithFrame:CGRectMake(0, 0, PW, 10)]; CGFloat y = 6; CGFloat TH = 92, G = 10, TW = (CW - G) / 2;
    NSArray *secs = gPanelBuild();
    for (NSDictionary *sec in secs) {
        NSString *fid = sec[@"id"], *st = sec[@"t"]; BOOL folded = NO;
        if (fid) { NSString *k = [@"nd.fold." stringByAppendingString:fid]; folded = [UD() objectForKey:k] ? [UD() boolForKey:k] : [sec[@"def"] boolValue]; }
        if (st.length) {
            UIButton *hb = [UIButton buttonWithType:UIButtonTypeCustom]; hb.frame = CGRectMake(IN, y, CW, 30);
            UIView *sdot = [[UIView alloc] initWithFrame:CGRectMake(4, 12, 6, 6)]; sdot.layer.cornerRadius = 3; sdot.userInteractionEnabled = NO;
            CAGradientLayer *dg = [CAGradientLayer layer]; dg.frame = sdot.bounds; dg.cornerRadius = 3; dg.colors = @[(id)a1.CGColor, (id)a2.CGColor]; dg.startPoint = CGPointMake(0, 0); dg.endPoint = CGPointMake(1, 1); [sdot.layer addSublayer:dg];
            [hb addSubview:sdot];
            UILabel *hl = Lbl(@"", F(13, UIFontWeightHeavy), tc, CGRectMake(18, 0, CW - 60, 30)); hl.userInteractionEnabled = NO; hl.adjustsFontSizeToFitWidth = YES; hl.minimumScaleFactor = 0.75;
            hl.attributedText = [[NSAttributedString alloc] initWithString:st attributes:@{NSFontAttributeName: F(13, UIFontWeightHeavy), NSForegroundColorAttributeName: tc, NSKernAttributeName: @0.5}];
            [hb addSubview:hl];
            NSInteger nitems = [sec[@"items"] isKindOfClass:[NSArray class]] ? (NSInteger)[(NSArray *)sec[@"items"] count] : 0;
            if (NO && nitems) {
                UILabel *cnt = Lbl([NSString stringWithFormat:@"%ld", (long)nitems], F(10.5, UIFontWeightBold), [a1 colorWithAlphaComponent:0.95], CGRectMake(CW - (fid ? 64 : 36), 9, 19, 19));
                cnt.textAlignment = NSTextAlignmentCenter; cnt.backgroundColor = [a1 colorWithAlphaComponent:0.16]; cnt.layer.cornerRadius = 9.5; cnt.clipsToBounds = YES; cnt.userInteractionEnabled = NO; [hb addSubview:cnt];
            }
            if (fid) {
                UIImageSymbolConfiguration *csc = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold];
                UIImageView *cv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.down" withConfiguration:csc]];
                cv.tintColor = [a1 colorWithAlphaComponent:0.9]; cv.contentMode = UIViewContentModeCenter; cv.frame = CGRectMake(CW - 26, 5, 20, 20); cv.userInteractionEnabled = NO;
                if (folded) cv.transform = CGAffineTransformMakeRotation(-M_PI_2);
                [hb addSubview:cv];
                hb.tag = 0x7000 + (NSInteger)gPanelFolds.count; [gPanelFolds addObject:@{@"id": fid, @"f": @(folded)}]; [hb addTarget:[NDPanelH class] action:@selector(fold:) forControlEvents:UIControlEventTouchUpInside];
            }
            [ct addSubview:hb]; y += 36;
        }
        if (!folded) {
            int col = 0;
            for (NSDictionary *it in sec[@"items"]) {
                NSString *k = it[@"k"]; NSInteger idx = (NSInteger)gPanelItems.count;
                if ([k isEqualToString:@"tile"]) {
                    CGFloat x = IN + col * (TW + G); BOOL sel = [it[@"sel"] boolValue];
                    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(x, y, TW, TH); b.tag = 0x6000 + idx; [gPanelItems addObject:it];
                    b.backgroundColor = glassT ? [UIColor colorWithWhite:1 alpha:0.10] : tl; b.layer.cornerRadius = 20; b.layer.cornerCurve = kCACornerCurveContinuous;
                    b.layer.borderWidth = 0.8; b.layer.borderColor = (th == 1 ? [a1 colorWithAlphaComponent:0.28] : [UIColor colorWithWhite:1 alpha:0.13]).CGColor;
                    if (glassT) NDVSheen(b, 20, 0.12);
                    if (sel) { b.layer.shadowColor = a1.CGColor; b.layer.shadowOpacity = 0.30; b.layer.shadowRadius = 10; b.layer.shadowOffset = CGSizeMake(0, 4); NDPanelGradBorder(b, 20, a1, a2, 1.5); }
                    NSString *sym = it[@"i"]; BOOL hasI = sym.length > 0;
                    if (hasI) { UIView *bd = NDIconChip(36, sym, a1, a2, 12); bd.frame = CGRectMake(14, 12, 36, 36); [b addSubview:bd]; }
                    UILabel *lb = Lbl(it[@"t"], F(14, UIFontWeightSemibold), tx, CGRectMake(15, hasI ? TH - 34 : 0, TW - 30, hasI ? 22 : TH)); lb.textAlignment = hasI ? NSTextAlignmentLeft : NSTextAlignmentCenter; lb.adjustsFontSizeToFitWidth = YES; lb.minimumScaleFactor = 0.65; lb.userInteractionEnabled = NO; [b addSubview:lb];
                    if (sel) {
                        UIView *ckc = [[UIView alloc] initWithFrame:CGRectMake(TW - 36, 12, 22, 22)]; ckc.layer.cornerRadius = 11; ckc.backgroundColor = a1; ckc.userInteractionEnabled = NO;
                        UIImageSymbolConfiguration *sc2 = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold];
                        UIImageView *ck = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark" withConfiguration:sc2]]; ck.tintColor = TLight(a1) ? [UIColor colorWithWhite:0.1 alpha:1] : UIColor.whiteColor; ck.contentMode = UIViewContentModeCenter; ck.frame = ckc.bounds; ck.userInteractionEnabled = NO; [ckc addSubview:ck]; [b addSubview:ckc];
                    }
                    [b addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
                    [b addTarget:[NDPanelH class] action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
                    [b addTarget:[NDPanelH class] action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
                    [ct addSubview:b];
                    col++; if (col == 2) { col = 0; y += TH + G; }
                    continue;
                }
                if (col == 1) { y += TH + G; col = 0; }
                if ([k isEqualToString:@"text"]) {
                    UILabel *l = Lbl(it[@"t"], F(13, UIFontWeightMedium), sb, CGRectMake(IN + 4, y, CW - 8, 10)); l.numberOfLines = 0;
                    if (TTheme() == 1) l.textColor = [tx colorWithAlphaComponent:0.85]; else l.textColor = [UIColor colorWithWhite:1 alpha:0.78];
                    CGSize s = [l sizeThatFits:CGSizeMake(CW - 8, 2000)]; l.frame = CGRectMake(IN + 4, y, CW - 8, s.height); [ct addSubview:l]; y += s.height + 12;
                } else if ([k isEqualToString:@"field"]) {
                    UITextField *tf = it[@"v"]; [tf removeFromSuperview]; tf.frame = CGRectMake(IN, y, CW, 46); tf.backgroundColor = th == 0 ? [UIColor colorWithWhite:1 alpha:0.09] : [UIColor colorWithWhite:1 alpha:0.95];
                    tf.textColor = tx; tf.tintColor = a1; tf.font = F(16, UIFontWeightSemibold); tf.layer.cornerRadius = 16; tf.layer.borderWidth = 1.2; tf.layer.borderColor = [a1 colorWithAlphaComponent:0.55].CGColor;
                    tf.keyboardAppearance = th == 0 ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight; tf.borderStyle = UITextBorderStyleNone; tf.overrideUserInterfaceStyle = th == 0 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                    UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 10)]; tf.leftView = pad; tf.leftViewMode = UITextFieldViewModeAlways;
                    if (tf.placeholder.length) tf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:tf.placeholder attributes:@{NSForegroundColorAttributeName: sb}];
                    [ct addSubview:tf]; y += 46 + 10;
                } else if ([k isEqualToString:@"keyrow"]) {
                    BOOL shw = [it[@"show"] boolValue]; CGFloat KH = shw ? 84 : 58;
                    UIView *kv = [[UIView alloc] initWithFrame:CGRectMake(IN, y, CW, KH)]; kv.layer.cornerRadius = 18; kv.layer.cornerCurve = kCACornerCurveContinuous; kv.backgroundColor = tl; kv.layer.borderWidth = 1; kv.layer.borderColor = [a1 colorWithAlphaComponent:0.35].CGColor;
                    UILabel *kl = Lbl(it[@"t"], Mono(shw ? 11 : 15, UIFontWeightSemibold), tx, CGRectMake(16, 6, CW - 16 - 58, KH - 12)); kl.numberOfLines = shw ? 5 : 1; kl.lineBreakMode = NSLineBreakByCharWrapping; kl.userInteractionEnabled = NO;
                    if (!shw) { kl.adjustsFontSizeToFitWidth = YES; kl.minimumScaleFactor = 0.7; } [kv addSubview:kl];
                    UIButton *eb = [UIButton buttonWithType:UIButtonTypeCustom]; eb.frame = CGRectMake(CW - 54, (KH - 44) / 2, 44, 44); eb.tag = 0x6000 + idx;
                    [gPanelItems addObject:@{@"keep": @YES, @"a": it[@"a"] ?: [^{} copy]}];
                    UIImageSymbolConfiguration *esc = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold];
                    UIImageView *ev = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:shw ? @"eye.slash.fill" : @"eye.fill" withConfiguration:esc]]; ev.tintColor = a1; ev.contentMode = UIViewContentModeCenter; ev.frame = eb.bounds; ev.userInteractionEnabled = NO; [eb addSubview:ev];
                    [eb addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
                    [kv addSubview:eb]; [ct addSubview:kv]; y += KH + 10;
                } else if ([k isEqualToString:@"sw"]) {
                    NSArray *P = TPresets(); CGFloat D = 46, S = 10; int per = MAX(1, (int)floor((CW + S) / (D + S))); CGFloat gx = IN + (CW - (per * D + (per - 1) * S)) / 2;
                    for (NSUInteger i = 0; i < P.count; i++) {
                        uint32_t c1 = [P[i][1] unsignedIntValue], c2 = [P[i][2] unsignedIntValue]; BOOL on = (TCol(1) == c1 && TCol(2) == c2);
                        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(gx + (i % per) * (D + S), y + (i / per) * (D + S + 14), D, D); b.layer.cornerRadius = D / 2; b.clipsToBounds = NO;
                        CAGradientLayer *gl = [CAGradientLayer layer]; gl.frame = b.bounds; gl.cornerRadius = D / 2; gl.colors = @[(id)HexC(c1).CGColor, (id)HexC(c2).CGColor]; gl.startPoint = CGPointMake(0, 0); gl.endPoint = CGPointMake(1, 1); [b.layer addSublayer:gl];
                        b.layer.borderWidth = on ? 3 : 1; b.layer.borderColor = (on ? tx : [sb colorWithAlphaComponent:0.4]).CGColor;
                        if (on) { b.layer.shadowColor = HexC(c1).CGColor; b.layer.shadowOpacity = 0.6; b.layer.shadowRadius = 8; b.layer.shadowOffset = CGSizeZero; }
                        NSString *nm = P[i][0]; uint32_t cc1 = c1, cc2 = c2;
                        NSDictionary *swit = @{@"keep": @YES, @"a": [^{ NSString *s1 = [NSString stringWithFormat:@"nd.c1.%d", TTheme()], *s2 = [NSString stringWithFormat:@"nd.c2.%d", TTheme()]; [UD() setInteger:cc1 forKey:s1]; [UD() setInteger:cc2 forKey:s2]; gTintCache = nil; } copy]};
                        b.tag = 0x6000 + (NSInteger)gPanelItems.count; [gPanelItems addObject:swit]; [b addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
                        UILabel *nl = Lbl(nm, F(9, UIFontWeightSemibold), sb, CGRectMake(-8, D + 2, D + 16, 12)); nl.textAlignment = NSTextAlignmentCenter; nl.adjustsFontSizeToFitWidth = YES; nl.minimumScaleFactor = 0.6; [b addSubview:nl];
                        [ct addSubview:b];
                    }
                    int rows = (int)((P.count + per - 1) / per); y += rows * (D + S + 14) + 2;
                } else {   // row / tog
                    BOOL isTog = [k isEqualToString:@"tog"]; NSString *sub = it[@"s"]; if (isTog) sub = nil;
                    int st2 = [it[@"st"] intValue]; CGFloat RH = sub.length ? 62 : 52;
                    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(IN, y, CW, RH); b.layer.cornerRadius = 16; b.layer.cornerCurve = kCACornerCurveContinuous; [gPanelItems addObject:it]; b.tag = 0x6000 + idx;
                    UIColor *tcol = tx;
                    if (st2 == 2) {
                        CAGradientLayer *gl = [CAGradientLayer layer]; gl.frame = b.bounds; gl.cornerRadius = 16; gl.cornerCurve = kCACornerCurveContinuous; gl.colors = @[(id)a1.CGColor, (id)a2.CGColor]; gl.startPoint = CGPointMake(0, 0.5); gl.endPoint = CGPointMake(1, 0.5); [b.layer addSublayer:gl];
                        b.layer.shadowColor = a1.CGColor; b.layer.shadowOpacity = 0.25; b.layer.shadowRadius = 10; b.layer.shadowOffset = CGSizeMake(0, 4);
                        tcol = TLight(a1) ? [UIColor colorWithWhite:0.1 alpha:1] : UIColor.whiteColor;
                    } else if (st2 == 3) { b.layer.borderWidth = 1; b.layer.borderColor = [sb colorWithAlphaComponent:0.28].CGColor; tcol = [sb colorWithAlphaComponent:0.92]; }
                    else {
                        b.backgroundColor = glassT ? [UIColor colorWithWhite:1 alpha:0.08] : tl;
                        b.layer.borderWidth = 0.7; b.layer.borderColor = (th == 1 ? [a1 colorWithAlphaComponent:0.22] : [UIColor colorWithWhite:1 alpha:0.11]).CGColor;
                        if (st2 == 1) tcol = [UIColor colorWithRed:1 green:0.36 blue:0.40 alpha:1];
                    }
                    UIFont *pf = it[@"f"] ?: F(15.5, UIFontWeightSemibold);
                    CGFloat rw = isTog ? CW - 96 : CW - 74;
                    UILabel *tt = Lbl(it[@"t"], pf, tcol, CGRectMake(18, sub.length ? 10 : 0, rw, sub.length ? 24 : RH)); tt.userInteractionEnabled = NO; tt.adjustsFontSizeToFitWidth = YES; tt.minimumScaleFactor = 0.7; if (st2 == 2 || st2 == 3) { tt.textAlignment = NSTextAlignmentCenter; tt.frame = CGRectMake(8, 0, CW - 16, RH); } [b addSubview:tt];
                    if (sub.length) { UILabel *sl = Lbl(sub, F(12, UIFontWeightMedium), sb, CGRectMake(18, 34, rw, 20)); sl.userInteractionEnabled = NO; sl.adjustsFontSizeToFitWidth = YES; sl.minimumScaleFactor = 0.7; [b addSubview:sl]; }
                    if (!isTog && ![it[@"chk"] boolValue]) {
                        UIImageSymbolConfiguration *csc = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
                        UIImageView *cv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:csc]];
                        cv.tintColor = [a1 colorWithAlphaComponent:0.55]; cv.contentMode = UIViewContentModeCenter; cv.frame = CGRectMake(CW - 30, (RH - 20) / 2, 20, 20); cv.userInteractionEnabled = NO; [b addSubview:cv];
                    }
                    if (isTog) {
                        UISwitch *sw = [UISwitch new]; sw.on = [it[@"on"] boolValue]; sw.onTintColor = a1; sw.center = CGPointMake(CW - 16 - sw.bounds.size.width / 2, RH / 2); sw.tag = 0x6000 + idx; [sw addTarget:[NDPanelH class] action:@selector(tog:) forControlEvents:UIControlEventValueChanged]; [b addSubview:sw];
                    } else {
                        [b addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
                        [b addTarget:[NDPanelH class] action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
                        [b addTarget:[NDPanelH class] action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
                        if ([it[@"chk"] boolValue]) { UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightBold]; UIImageView *ck = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill" withConfiguration:sc]]; ck.tintColor = a1; ck.frame = CGRectMake(CW - 40, (RH - 26) / 2, 26, 26); ck.contentMode = UIViewContentModeScaleAspectFit; [b addSubview:ck]; }
                    }
                    [ct addSubview:b]; y += RH + 8;
                }
            }
            if (col == 1) y += TH + G;
        }
        y += 6;
    }
    CGFloat contentH = y + 4; ct.frame = CGRectMake(0, 0, PW, contentH);
    CGFloat maxCH = H0 - safeT - safeB - HH - 12 - 20 - TBH; CGFloat CHs = MIN(contentH, maxCH), CH = HH + CHs + 12 + TBH;
    // ---- thẻ
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(PX, H0 - safeB - CH, PW, CH)]; card.tag = 0x4E52; card.layer.cornerRadius = 28;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowOpacity = 0.35; card.layer.shadowRadius = 24; card.layer.shadowOffset = CGSizeMake(0, 10);
    UIView *cl = [[UIView alloc] initWithFrame:card.bounds]; cl.layer.cornerRadius = 28; cl.layer.cornerCurve = kCACornerCurveContinuous; cl.clipsToBounds = YES; cl.backgroundColor = TPanelBg(); [card addSubview:cl];
    if (!glassT) NDPanelBlob(cl, CGPointMake(PW * 0.18, -30), PW * 0.75, a1, glow ? 0.20 : 0.10);
    NDBgHost *bg = nil;
    if (glassT && !TBgMode()) {
        UIVisualEffectView *ev = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        ev.frame = card.bounds; ev.userInteractionEnabled = NO; [cl addSubview:ev];
        CAGradientLayer *tint = [CAGradientLayer layer]; tint.frame = card.bounds;
        tint.colors = @[(id)[a1 colorWithAlphaComponent:0.22].CGColor, (id)[a2 colorWithAlphaComponent:0.10].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.03].CGColor];
        tint.startPoint = CGPointMake(0, 0); tint.endPoint = CGPointMake(1, 1); [cl.layer addSublayer:tint];
        CAGradientLayer *spec = [CAGradientLayer layer]; spec.frame = CGRectMake(0, 0, PW, CH * 0.45);
        spec.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.32].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        [cl.layer addSublayer:spec];
        if (fx & 4) { CALayer *gridL = [CALayer layer]; gridL.frame = card.bounds; gridL.contents = (id)NDGridOverlay(card.bounds.size).CGImage; [cl.layer addSublayer:gridL]; }
        NDPanelBlob(cl, CGPointMake(PW * 0.5, CH * 0.02), PW * 0.75, a1, 0.30);
    } else { bg = NDBgMake(card.bounds.size); [cl addSubview:bg]; }
    if (!bg.media && (fx & 1)) NDFxEmit(cl, card.bounds.size);
    if (!bg.media && (fx & (16 | 32 | 64 | 128 | 256 | 512))) NDFxExtra(cl, card.bounds.size, fx);
    if (!bg.media) NDPanelWeather(cl, card.bounds.size);
    if (!bg.media && (fx & 2)) { gRimCol = a2; RunRim(card.layer, card.bounds, 28, 1.5, 6.0, 0.9); gRimCol = nil; }
    NDPanelGradBorder(card, 28, [a1 colorWithAlphaComponent:(glassT ? 0.70 : 0.40)], [a2 colorWithAlphaComponent:(glassT ? 0.62 : 0.30)], 1.0);
    // đầu thẻ
    UIView *hv = [[UIView alloc] initWithFrame:CGRectMake(0, 0, PW, HH)]; [cl addSubview:hv];
    [hv addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:[NDPanelH class] action:@selector(pan:)]];
    UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(PW / 2 - 20, 9, 40, 4)]; grab.layer.cornerRadius = 2; grab.backgroundColor = [a1 colorWithAlphaComponent:0.6]; [hv addSubview:grab];

    UIButton *cls = [UIButton buttonWithType:UIButtonTypeCustom]; cls.frame = CGRectMake(PW - IN - 30, 24, 30, 30);
    cls.backgroundColor = glassT ? [UIColor colorWithWhite:1 alpha:0.14] : [UIColor colorWithWhite:1 alpha:0.09];
    cls.layer.cornerRadius = 15; cls.layer.borderWidth = 0.8; cls.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor;
    UIImageSymbolConfiguration *xsc = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold];
    UIImageView *xiv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"xmark" withConfiguration:xsc]];
    xiv.tintColor = [tx colorWithAlphaComponent:0.85]; xiv.contentMode = UIViewContentModeCenter; xiv.frame = cls.bounds; xiv.userInteractionEnabled = NO; [cls addSubview:xiv];
    [cls addTarget:[NDPanelH class] action:@selector(dim:) forControlEvents:UIControlEventTouchUpInside]; [hv addSubview:cls];

    UIView *ring = [[UIView alloc] initWithFrame:CGRectMake(IN + 2, 25, 54, 54)]; ring.backgroundColor = [UIColor colorWithWhite:1 alpha:(glassT ? 0.12 : 0.08)]; ring.layer.cornerRadius = 27; [hv addSubview:ring];
    NDPanelGradBorder(ring, 27, [a1 colorWithAlphaComponent:0.9], [a2 colorWithAlphaComponent:0.8], 1.3);
    UIView *mm = NDMascot(44); mm.frame = CGRectMake(5, 5, 44, 44); [ring addSubview:mm];

    CGFloat tx0 = IN + 70, tw0 = PW - IN - 70 - 42;
    UILabel *ti = Lbl(gPanelTitle ?: NDNAME, F(21, UIFontWeightHeavy), tc, CGRectMake(tx0, 26, tw0, 27)); ti.adjustsFontSizeToFitWidth = YES; ti.minimumScaleFactor = 0.6;
    [hv addSubview:ti];
    UIView *hdot = [[UIView alloc] initWithFrame:CGRectMake(tx0 + 1, 60, 6, 6)]; hdot.layer.cornerRadius = 3; hdot.backgroundColor = a1; [hv addSubview:hdot];
    UILabel *su = Lbl(gPanelSub ?: @"", F(12.5, UIFontWeightSemibold), sb, CGRectMake(tx0 + 12, 55, tw0 - 12, 18)); [hv addSubview:su];

    CAGradientLayer *hln = [CAGradientLayer layer]; hln.frame = CGRectMake(IN, HH - 1, CW, 1);
    hln.colors = @[(id)[a1 colorWithAlphaComponent:0].CGColor, (id)[a1 colorWithAlphaComponent:0.5].CGColor, (id)[a2 colorWithAlphaComponent:0].CGColor];
    hln.locations = @[@0, @0.5, @1]; hln.startPoint = CGPointMake(0, 0.5); hln.endPoint = CGPointMake(1, 0.5); [hv.layer addSublayer:hln];
    UIView *scWrap = [[UIView alloc] initWithFrame:CGRectMake(0, HH, PW, CHs)];   // mask đặt trên khung bọc, KHÔNG đặt trên scrollview (mask sẽ trôi theo nội dung làm mất hàng)
    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:scWrap.bounds]; sc.tag = 0x4E53; sc.showsVerticalScrollIndicator = NO; sc.alwaysBounceVertical = NO; sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    sc.contentSize = CGSizeMake(PW, contentH); [sc addSubview:ct]; [scWrap addSubview:sc]; [cl addSubview:scWrap];
    {
        CAGradientLayer *fm = [CAGradientLayer layer]; fm.frame = CGRectMake(0, 0, PW, CHs);
        fm.colors = @[(id)[UIColor clearColor].CGColor, (id)UIColor.whiteColor.CGColor, (id)UIColor.whiteColor.CGColor, (id)[UIColor clearColor].CGColor];
        fm.locations = @[@0, @0.02, @0.95, @1]; fm.startPoint = CGPointMake(0, 0); fm.endPoint = CGPointMake(0, 1);
        scWrap.layer.mask = fm;
    }
    CGFloat off = MIN(keepOff, MAX(0, contentH - CHs)); sc.contentOffset = CGPointMake(0, off);
    // ---- thanh tab kiểu iOS (kính mờ, viên thuốc trượt, icon nảy)
    if (gPanelTabbar) {
        CGFloat TBW2 = PW - 20, TBH2 = TBH - 14, TBY2 = CH - TBH + 5, TBBW = TBW2 / 6;
        UIView *tb = [[UIView alloc] initWithFrame:CGRectMake(10, TBY2, TBW2, TBH2)]; tb.tag = 0x4E60;
        tb.layer.cornerRadius = TBH2 / 2; tb.layer.cornerCurve = kCACornerCurveContinuous; tb.clipsToBounds = YES;
        UIVisualEffectView *tbe = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]]; tbe.frame = tb.bounds; tbe.userInteractionEnabled = NO; [tb addSubview:tbe];
        UIView *tbl = [[UIView alloc] initWithFrame:tb.bounds]; tbl.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05]; tbl.userInteractionEnabled = NO; [tb addSubview:tbl];
        NSArray *tn = @[@"Công cụ", @"Thư viện", @"Giao diện", @"Thông tin", @"KEY", @"Bóng cube"], *ts = @[@"wrench.and.screwdriver.fill", @"books.vertical.fill", @"paintpalette.fill", @"person.crop.circle.fill", @"key.fill", @"square.stack.3d.up.fill"];
        UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(gPrevTab * TBBW + 5, 5, TBBW - 10, TBH2 - 10)]; pill.layer.cornerRadius = (TBH2 - 10) / 2; pill.layer.cornerCurve = kCACornerCurveContinuous; pill.backgroundColor = [a1 colorWithAlphaComponent:0.22]; pill.layer.borderWidth = 0.8; pill.layer.borderColor = [a1 colorWithAlphaComponent:0.38].CGColor; pill.userInteractionEnabled = NO; [tb addSubview:pill];
        if (gPrevTab != gMainTab) { UIView *pl = pill; After(0.01, ^{ [UIView animateWithDuration:0.55 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.6 options:0 animations:^{ pl.frame = CGRectMake(gMainTab * TBBW + 5, 5, TBBW - 10, TBH2 - 10); } completion:nil]; }); }
        for (NSInteger i = 0; i < 6; i++) {
            BOOL on = (i == gMainTab);
            UIButton *tbn = [UIButton buttonWithType:UIButtonTypeCustom]; tbn.frame = CGRectMake(i * TBBW, 0, TBBW, TBH2); tbn.tag = 0x7800 + i;
            UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:on ? UIImageSymbolWeightBold : UIImageSymbolWeightMedium];
            UIImageView *ic = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:ts[i] withConfiguration:sc]]; ic.tintColor = on ? a1 : [UIColor colorWithWhite:1 alpha:0.45]; ic.contentMode = UIViewContentModeCenter; ic.frame = CGRectMake(0, 8, TBBW, 22); ic.userInteractionEnabled = NO; [tbn addSubview:ic];
            UILabel *tl2 = Lbl(tn[i], F(9.5, on ? UIFontWeightBold : UIFontWeightMedium), on ? a1 : [UIColor colorWithWhite:1 alpha:0.45], CGRectMake(2, 30, TBBW - 4, 13)); tl2.textAlignment = NSTextAlignmentCenter; tl2.adjustsFontSizeToFitWidth = YES; tl2.minimumScaleFactor = 0.65; tl2.userInteractionEnabled = NO; [tbn addSubview:tl2];
            if (on && gPrevTab != gMainTab) { ic.transform = CGAffineTransformMakeScale(0.6, 0.6); UIImageView *ii = ic; After(0.02, ^{ [UIView animateWithDuration:0.6 delay:0 usingSpringWithDamping:0.45 initialSpringVelocity:0.9 options:0 animations:^{ ii.transform = CGAffineTransformIdentity; } completion:nil]; }); }
            [tbn addTarget:[NDPanelH class] action:@selector(tab:) forControlEvents:UIControlEventTouchUpInside];
            [tb addSubview:tbn];
        }
        [cl addSubview:tb]; gPrevTab = gMainTab;
    }
    // ---- hiệu ứng xuất hiện lần lượt cho từng ô
    BOOL stag = anim || gTabAnim; gTabAnim = NO;
    if (stag) {
        NSInteger kk = 0; double base = anim ? 0.2 : 0.02;
        for (UIView *sv in ct.subviews) {
            sv.alpha = 0; sv.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.94, 0.94), CGAffineTransformMakeTranslation(0, 16));
            [UIView animateWithDuration:0.55 delay:base + MIN(0.5, 0.045 * kk) usingSpringWithDamping:0.78 initialSpringVelocity:0.5 options:UIViewAnimationOptionAllowUserInteraction animations:^{ sv.alpha = 1; sv.transform = CGAffineTransformIdentity; } completion:nil];
            kk++;
        }
    }
    [root addSubview:card]; [w addSubview:root]; gPanel = root;
    __weak UIView *wc = card;
    gKbObs = [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        UIView *c = wc; if (!c) return; CGRect kf = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]; CGFloat want = 0;
        if (kf.origin.y < H0 - 1) { want = MIN(0, kf.origin.y - 8 - (c.frame.origin.y + c.frame.size.height)); if (c.frame.origin.y + want < safeT) want = safeT - c.frame.origin.y; }
        [UIView animateWithDuration:0.25 animations:^{ c.transform = CGAffineTransformMakeTranslation(0, want); }];
    }];
    if (anim) {
        card.transform = CGAffineTransformMakeTranslation(0, CH + 80);
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.84 initialSpringVelocity:0.3 options:0 animations:^{ card.transform = CGAffineTransformIdentity; dim.alpha = 1; } completion:nil];
    }
}
// Biến mọi UIAlertController của tool thành menu trượt riêng
static void NDSheetFromAlert(UIAlertController *ac) {
    NSString *title = ac.title ?: NDNAME, *msg = ac.message; NSArray *acts = ac.actions, *tfs = ac.textFields;
    UIAlertAction *cancel = nil; for (UIAlertAction *a in acts) if (a.style == UIAlertActionStyleCancel) cancel = a;
    void (^run)(UIAlertAction *) = ^(UIAlertAction *a) { void (^h)(UIAlertAction *) = nil; @try { h = [a valueForKey:@"handler"]; } @catch (NSException *e) {} if (h) h(a); };
    NDPanelOpen(title, @"", ^NSArray *{
        NSMutableArray *items = [NSMutableArray array];
        if (msg.length) [items addObject:@{@"k": @"text", @"t": msg}];
        for (UITextField *tf in tfs) [items addObject:@{@"k": @"field", @"v": tf}];
        BOOL first = YES;
        for (UIAlertAction *a in acts) {
            if (a == cancel) continue; UIAlertAction *aa = a; UIAlertController *keep = ac;
            int st = a.style == UIAlertActionStyleDestructive ? 1 : ((first && acts.count <= 3) ? 2 : 0); first = NO;
            [items addObject:@{@"k": @"row", @"t": a.title ?: @"OK", @"st": @(st), @"a": [^{ (void)keep; run(aa); } copy]}];
        }
        if (cancel) { UIAlertAction *ca = cancel; UIAlertController *keep = ac; [items addObject:@{@"k": @"row", @"t": cancel.title ?: @"Đóng", @"st": @3, @"a": [^{ (void)keep; run(ca); } copy]}]; }
        return @[@{@"items": items}];
    });
    if (cancel) { UIAlertAction *ca = cancel; gPanelCancel = [^{ run(ca); } copy]; }
    if (tfs.count) After(0.45, ^{ [tfs.firstObject becomeFirstResponder]; });
}
static NSDictionary *NDT(NSString *sym, NSString *t, BOOL sel, BOOL keep, void (^a)(void)) { return @{@"k": @"tile", @"i": sym ?: @"", @"t": t ?: @"", @"sel": @(sel), @"keep": @(keep), @"a": [a copy] ?: [^{} copy]}; }
static NSDictionary *NDR(NSString *t, NSString *s, int st, BOOL chk, BOOL keep, UIFont *f, void (^a)(void)) {
    NSMutableDictionary *d = [@{@"k": @"row", @"t": t ?: @"", @"st": @(st), @"chk": @(chk), @"keep": @(keep), @"a": [a copy] ?: [^{} copy]} mutableCopy];
    if (s.length) d[@"s"] = s; if (f) d[@"f"] = f; return d;
}
static NSDictionary *NDG(NSString *t, BOOL on, void (^s)(BOOL)) { return @{@"k": @"tog", @"t": t ?: @"", @"on": @(on), @"s": [s copy] ?: [^(BOOL b){} copy]}; }

#pragma mark - Chọn nền / font / màu
@interface NDBgPick : NSObject <PHPickerViewControllerDelegate> @end
@interface NDFontPick : NSObject <UIDocumentPickerDelegate> @end
@interface NDColPick : NSObject <UIColorPickerViewControllerDelegate> @property (nonatomic, assign) int which; @end
static NDBgPick *gBgPick; static NDFontPick *gFontPick; static NDColPick *gColPick;
static void NDSettingsOpen(void);
static void NDRemoveBg(void) { for (int m = 1; m <= 3; m++) [[NSFileManager defaultManager] removeItemAtPath:TBgFile(m) error:nil]; [UD() setInteger:0 forKey:@"nd.bg"]; }
static void NDBgSaved(int m, BOOL ok) { dispatch_async(dispatch_get_main_queue(), ^{ if (ok) [UD() setInteger:m forKey:@"nd.bg"]; if (gPanel) NDPanelRefresh(); else NDSettingsOpen(); QuickToast(ok ? @"Đã đổi nền ♡" : @"Không lấy được tệp"); }); }
@implementation NDBgPick
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:^{ if (!gPanel) NDSettingsOpen(); }];
    NSItemProvider *pr = results.firstObject.itemProvider; if (!pr) return;
    if ([pr hasItemConformingToTypeIdentifier:@"public.movie"]) {
        [pr loadFileRepresentationForTypeIdentifier:@"public.movie" completionHandler:^(NSURL *url, NSError *e) {
            if (!url) { NDBgSaved(0, NO); return; }
            NDRemoveBg(); NSError *er = nil; BOOL ok = [[NSFileManager defaultManager] copyItemAtURL:url toURL:[NSURL fileURLWithPath:TBgFile(3)] error:&er]; NDBgSaved(3, ok);
        }];
    } else if ([pr hasItemConformingToTypeIdentifier:@"com.compuserve.gif"]) {
        [pr loadDataRepresentationForTypeIdentifier:@"com.compuserve.gif" completionHandler:^(NSData *d, NSError *e) {
            if (!d) { NDBgSaved(0, NO); return; } NDRemoveBg(); NDBgSaved(2, [d writeToFile:TBgFile(2) atomically:YES]);
        }];
    } else {
        [pr loadDataRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSData *d, NSError *e) {
            UIImage *im = d ? [UIImage imageWithData:d] : nil; if (!im) { NDBgSaved(0, NO); return; }
            CGFloat mx = MAX(im.size.width, im.size.height), sc = mx > 1600 ? 1600 / mx : 1; CGSize ns = CGSizeMake(floor(im.size.width * sc), floor(im.size.height * sc));
            UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 1;
            UIImage *sm = [[[UIGraphicsImageRenderer alloc] initWithSize:ns format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) { [im drawInRect:CGRectMake(0, 0, ns.width, ns.height)]; }];
            NDRemoveBg(); NDBgSaved(1, [UIImagePNGRepresentation(sm) writeToFile:TBgFile(1) atomically:YES]);
        }];
    }
}
@end
static void NDBgChoose(void) {
    Class pc = NSClassFromString(@"PHPickerViewController"), cc = NSClassFromString(@"PHPickerConfiguration"); if (!pc || !cc) return;
    PHPickerConfiguration *cfg = [[cc alloc] init]; cfg.filter = [PHPickerFilter anyFilterMatchingSubfilters:@[[PHPickerFilter imagesFilter], [PHPickerFilter videosFilter]]]; cfg.selectionLimit = 1;
    PHPickerViewController *p = [[pc alloc] initWithConfiguration:cfg]; gBgPick = [NDBgPick new]; p.delegate = gBgPick;
    [TopVC() presentViewController:p animated:YES completion:nil];
}
static void NDFontRegister(NSString *path, BOOL select) {
    NSURL *u = [NSURL fileURLWithPath:path]; CFErrorRef er = NULL; CTFontManagerRegisterFontsForURL((__bridge CFURLRef)u, kCTFontManagerScopeProcess, &er); if (er) CFRelease(er);
    CFArrayRef ds = CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)u); if (!ds) return;
    if (!gFontsExtra) gFontsExtra = [NSMutableArray array];
    for (CFIndex i = 0; i < CFArrayGetCount(ds); i++) {
        CTFontDescriptorRef d = (CTFontDescriptorRef)CFArrayGetValueAtIndex(ds, i);
        NSString *ps = (__bridge_transfer NSString *)CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute), *dn = (__bridge_transfer NSString *)CTFontDescriptorCopyAttribute(d, kCTFontDisplayNameAttribute);
        if (!ps.length) continue; BOOL dup = NO; for (NSArray *e in gFontsExtra) if ([e[1] isEqualToString:ps]) dup = YES; if (dup) continue;
        [gFontsExtra addObject:@[[@"★ " stringByAppendingString:dn.length ? dn : ps], ps, ps]];
        if (select && i == 0) [UD() setInteger:(NSInteger)TFontList().count - 1 forKey:@"nd.font"];
    }
    CFRelease(ds);
}
static void NDFontsLoad(void) {
    static BOOL done; if (done) return; done = YES;
    NSString *dir = NDDocFile(@"huypham_fonts"); NSArray *fs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    for (NSString *f in [fs sortedArrayUsingSelector:@selector(compare:)]) NDFontRegister([dir stringByAppendingPathComponent:f], NO);
}
@implementation NDFontPick
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject; gFontPick = nil; if (!u) return;
    BOOL sec = [u startAccessingSecurityScopedResource]; NSData *d = [NSData dataWithContentsOfURL:u]; if (sec) [u stopAccessingSecurityScopedResource];
    NSString *dir = NDDocFile(@"huypham_fonts"); [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dst = [dir stringByAppendingPathComponent:u.lastPathComponent]; BOOL ok = d.length && [d writeToFile:dst atomically:YES];
    if (ok) NDFontRegister(dst, YES);
    After(0.3, ^{ NDSettingsOpen(); QuickToast(ok ? @"Đã nhập font ♡" : @"Không nhập được font"); });
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c { gFontPick = nil; After(0.2, ^{ NDSettingsOpen(); }); }
@end
static void NDFontChoose(void) {
    Class dc = NSClassFromString(@"UIDocumentPickerViewController"); if (!dc) return;
    id dp = ((id (*)(id, SEL, NSArray *, NSInteger))objc_msgSend)([dc alloc], NSSelectorFromString(@"initWithDocumentTypes:inMode:"), @[@"public.font"], 0);
    if (!dp) { QuickToast(@"Không mở được bộ chọn file"); return; }
    gFontPick = [NDFontPick new]; ((UIDocumentPickerViewController *)dp).delegate = gFontPick; [TopVC() presentViewController:dp animated:YES completion:nil];
}
@implementation NDColPick
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc { gColPick = nil; After(0.2, ^{ NDSettingsOpen(); }); }
- (void)colorPickerViewController:(UIColorPickerViewController *)vc didSelectColor:(UIColor *)color continuously:(BOOL)cont {
    CGFloat r, g, b, a; if (![color getRed:&r green:&g blue:&b alpha:&a]) return;
    uint32_t h = ((uint32_t)lround(r * 255) << 16) | ((uint32_t)lround(g * 255) << 8) | (uint32_t)lround(b * 255);
    [UD() setInteger:h forKey:[NSString stringWithFormat:@"nd.c%d.%d", self.which, TTheme()]]; gTintCache = nil;
}
@end
static void NDColChoose(int which) {
    gColPick = [NDColPick new]; gColPick.which = which; UIColorPickerViewController *p = [UIColorPickerViewController new]; p.delegate = gColPick; p.supportsAlpha = NO; p.selectedColor = which == 1 ? TA1() : TA2();
    [TopVC() presentViewController:p animated:YES completion:nil];
}

#pragma mark - KEY offline (chữ ký ECDSA P-256 · tạo key bằng trang web key_generator.html)
// Public key (X9.63, base64) khớp với trang tạo key. Để chuỗi rỗng @"" = tắt hệ key.
#define HP_PUBKEY @"BC5H9xhA0fhHgxTncmXpTiCajgjn7bMCBEZBGplVkU1cxiAN+Fnt4i8YZao/k0M9NOjOgc4hwOTUknX4jQcMUnM="
static BOOL gKeyShow;
static UITextField *gKeyField;
static void NDMenuShow(void);
static void NDMenuOpenMain(void);
static NSString *HPDeviceID(void) {
    NSString *v = UIDevice.currentDevice.identifierForVendor.UUIDString;
    return v.length ? v : @"ios-device-unknown";
}
static NSData *HPB64U(NSString *s) {
    NSMutableString *t = [[[s stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"] mutableCopy];
    while (t.length % 4) [t appendString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:t options:0];
}
// Key dạng HP1.<payload>.<chữ ký>; payload = "hạn(giây)|mã máy hoặc *|mã". Trả về {exp, hwid} hoặc nil
static NSDictionary *HPKeyParse(NSString *key, NSString **why) {
    NSString *k = [[key componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString:@""];
    NSArray *p = [k componentsSeparatedByString:@"."];
    if (p.count != 3 || ![p[0] isEqualToString:@"HP1"]) { if (why) *why = @"Key sai định dạng"; return nil; }
    NSData *pay = HPB64U(p[1]), *sig = HPB64U(p[2]), *pub = [[NSData alloc] initWithBase64EncodedString:HP_PUBKEY options:0];
    if (!pay.length || !sig.length || pub.length != 65) { if (why) *why = @"Key sai định dạng"; return nil; }
    NSDictionary *attr = @{(id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom, (id)kSecAttrKeyClass: (id)kSecAttrKeyClassPublic, (id)kSecAttrKeySizeInBits: @256};
    CFErrorRef er = NULL;
    SecKeyRef pk = SecKeyCreateWithData((__bridge CFDataRef)pub, (__bridge CFDictionaryRef)attr, &er);
    if (er) { CFRelease(er); er = NULL; }
    if (!pk) { if (why) *why = @"Lỗi khóa công khai trong tool"; return nil; }
    BOOL ok = SecKeyVerifySignature(pk, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, (__bridge CFDataRef)pay, (__bridge CFDataRef)sig, &er);
    CFRelease(pk); if (er) CFRelease(er);
    if (!ok) { if (why) *why = @"Key không hợp lệ"; return nil; }
    NSArray *f = [[[NSString alloc] initWithData:pay encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"|"];
    if (f.count < 2) { if (why) *why = @"Key sai định dạng"; return nil; }
    if (![f[1] isEqualToString:@"*"] && ![f[1] isEqualToString:HPDeviceID()]) { if (why) *why = @"Key này gắn với thiết bị khác"; return nil; }
    return @{@"exp": @([f[0] doubleValue]), @"hwid": f[1]};
}
static NSString *HPStoredKey(void) { return [UD() stringForKey:@"hp.license.key"] ?: @""; }
static NSDictionary *HPKeyState(void) { NSString *k = HPStoredKey(); return k.length ? HPKeyParse(k, NULL) : nil; }
static BOOL HPKeyOK(void) {
    if (![HP_PUBKEY length]) return YES;
    NSDictionary *d = HPKeyState(); if (!d) return NO;
    double now = [[NSDate date] timeIntervalSince1970], seen = [UD() doubleForKey:@"hp.license.seen"];
    if (now > seen) [UD() setDouble:now forKey:@"hp.license.seen"]; else if (seen - now > 3600) return NO;   // chỉnh đồng hồ lùi
    return now < [d[@"exp"] doubleValue];
}
static NSString *HPExpText(double exp) {
    if (exp >= 4102444799.0) return @"Vĩnh viễn";
    static NSDateFormatter *df; if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM/yyyy HH:mm"; }
    return [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:exp]];
}
static NSString *HPLeftText(double exp) {
    if (exp >= 4102444799.0) return @"Không giới hạn";
    double s = exp - [[NSDate date] timeIntervalSince1970];
    if (s <= 0) return @"Đã hết hạn";
    long d = (long)(s / 86400), h = (long)(fmod(s, 86400) / 3600), m = (long)(fmod(s, 3600) / 60);
    return d > 0 ? [NSString stringWithFormat:@"Còn %ld ngày %ld giờ", d, h] : [NSString stringWithFormat:@"Còn %ld giờ %ld phút", h, m];
}
static NSString *NDKeyBadge(void) {
    if (![HP_PUBKEY length]) return @"Key: tắt";
    NSDictionary *d = HPKeyState(); if (!d) return @"Chưa có key";
    return HPLeftText([d[@"exp"] doubleValue]);
}
static void HPKeyActivate(NSString *key) {
    NSString *why = nil, *k = [[key componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString:@""];
    if (!k.length) { QuickToast(@"Bạn chưa nhập key"); return; }
    NSDictionary *d = HPKeyParse(k, &why);
    if (!d) { QuickToast(why ?: @"Key không hợp lệ"); return; }
    double now = [[NSDate date] timeIntervalSince1970], exp = [d[@"exp"] doubleValue];
    if (now >= exp) { QuickToast(@"Key đã hết hạn"); return; }
    [UD() setObject:k forKey:@"hp.license.key"];
    if (now > [UD() doubleForKey:@"hp.license.seen"]) [UD() setDouble:now forKey:@"hp.license.seen"];
    gKeyShow = NO; gKeyField.text = @""; [gKeyField resignFirstResponder];
    QuickToast([NSString stringWithFormat:@"Kích hoạt thành công · %@", HPLeftText(exp)]);
    if (gPanel && !gPanelTabbar) After(0.5, ^{ if (HPKeyOK()) NDMenuOpenMain(); });   // đang ở màn nhập key -> vào panel chính
}
static void HPEnsureField(void) {
    if (gKeyField) return;
    gKeyField = [UITextField new]; gKeyField.placeholder = @"Dán key HP1... vào đây";
    gKeyField.autocorrectionType = UITextAutocorrectionTypeNo; gKeyField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    gKeyField.spellCheckingType = UITextSpellCheckingTypeNo; gKeyField.clearButtonMode = UITextFieldViewModeWhileEditing;
    gKeyField.returnKeyType = UIReturnKeyDone; gKeyField.delegate = (id<UITextFieldDelegate>)[NDUI shared];
}
// Màn nhập key: hiện trước, nhập đúng mới mở panel chính
static NSArray *NDKeyGateSections(void) {
    HPEnsureField();
    NSString *msg = HPStoredKey().length ? @"Key hiện tại đã hết hạn hoặc không hợp lệ. Nhập key mới để tiếp tục." : @"Nhập key để mở bảng điều khiển Huy Pham Tool.";
    return @[@{@"items": @[
        @{@"k": @"text", @"t": msg},
        @{@"k": @"field", @"v": gKeyField},
        NDR(@"Kích hoạt", nil, 2, NO, YES, nil, ^{ HPKeyActivate(gKeyField.text ?: @""); }),
        NDR(@"Dán key từ bộ nhớ tạm", nil, 0, NO, YES, nil, ^{ gKeyField.text = UIPasteboard.generalPasteboard.string ?: @""; }),
        NDR(@"Mã thiết bị", HPDeviceID(), 0, NO, YES, nil, ^{ UIPasteboard.generalPasteboard.string = HPDeviceID(); QuickToast(@"Đã sao chép mã thiết bị"); })]}];
}
static void NDKeyScreenShow(void) {
    NDPanelOpen(@"Kích hoạt KEY", @"Nhập key trước khi dùng", ^NSArray *{ return NDKeyGateSections(); });
}
static BOOL NDKeyGate(void) {
    if (HPKeyOK()) return YES;
    QuickToast(HPKeyState() ? @"Key đã hết hạn · nhập key mới" : @"Cần nhập key để dùng chức năng này");
    NDKeyScreenShow();
    return NO;
}
static NSArray *NDKeySections(void) {
    if (![HP_PUBKEY length]) return @[@{@"t": @"KEY", @"items": @[@{@"k": @"text", @"t": @"Hệ thống key đang tắt."}]}];
    NSString *k = HPStoredKey(); NSDictionary *d = HPKeyState();
    double exp = d ? [d[@"exp"] doubleValue] : 0, now = [[NSDate date] timeIntervalSince1970];
    BOOL live = d && now < exp;
    NSString *title = live ? @"Đang hoạt động" : (d ? @"Đã hết hạn" : (k.length ? @"Key không hợp lệ" : @"Chưa kích hoạt"));
    NSString *sub = d ? [NSString stringWithFormat:@"%@ · hết hạn %@", HPLeftText(exp), HPExpText(exp)] : @"Nhập key bên dưới để mở khóa tool";
    NSString *shown = !k.length ? @"Chưa có key" : (gKeyShow ? k : @"HP1.••••••••••••••••••••••••");
    if (!gKeyField) {
        gKeyField = [UITextField new]; gKeyField.placeholder = @"Dán key HP1... vào đây";
        gKeyField.autocorrectionType = UITextAutocorrectionTypeNo; gKeyField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        gKeyField.spellCheckingType = UITextSpellCheckingTypeNo; gKeyField.clearButtonMode = UITextFieldViewModeWhileEditing;
        gKeyField.returnKeyType = UIReturnKeyDone; gKeyField.delegate = (id<UITextFieldDelegate>)[NDUI shared];
    }
    NSMutableArray *entry = [NSMutableArray arrayWithArray:@[
        @{@"k": @"field", @"v": gKeyField},
        NDR(@"Kích hoạt", nil, 2, NO, YES, nil, ^{ HPKeyActivate(gKeyField.text ?: @""); }),
        NDR(@"Dán key từ bộ nhớ tạm", nil, 0, NO, YES, nil, ^{ gKeyField.text = UIPasteboard.generalPasteboard.string ?: @""; })]];
    if (k.length) [entry addObject:NDR(@"Gỡ key", nil, 1, NO, YES, nil, ^{ [UD() removeObjectForKey:@"hp.license.key"]; gKeyShow = NO; QuickToast(@"Đã gỡ key"); })];
    return @[
        @{@"t": @"Trạng thái KEY", @"items": @[
            NDR(title, sub, 0, NO, YES, nil, ^{}),
            @{@"k": @"keyrow", @"t": shown, @"show": @(gKeyShow), @"keep": @YES, @"a": [^{ gKeyShow = !gKeyShow; } copy]}]},
        @{@"t": @"Nhập key", @"items": entry},
        @{@"t": @"Thiết bị", @"items": @[
            NDR(@"Mã thiết bị", HPDeviceID(), 0, NO, YES, nil, ^{ UIPasteboard.generalPasteboard.string = HPDeviceID(); QuickToast(@"Đã sao chép mã thiết bị"); }),
            @{@"k": @"text", @"t": @"Gửi Mã thiết bị cho người bán nếu key được gắn theo máy."}]}];
}

#pragma mark - Màn tùy chỉnh giao diện + menu chính
static NSArray *NDSettingsSections(BOOL withDone) {
        int th = TTheme(), fx = TFx(), bm = TBgMode(); NSInteger cur = [UD() integerForKey:@"nd.font"]; NSArray *FL = TFontList();
        NSMutableArray *fonts = [NSMutableArray array];
        for (NSUInteger i = 0; i < FL.count; i++) {
            NSInteger ii = (NSInteger)i; UIFont *pf = TFontAt(ii, 17, UIFontWeightHeavy);
            [fonts addObject:NDR(FL[i][0], nil, 0, cur == ii, YES, pf, ^{ [UD() setInteger:ii forKey:@"nd.font"]; })];
        }
        [fonts addObject:NDR(@"Thêm font", nil, 2, NO, NO, nil, ^{ NDFontChoose(); })];
        NSString *bgn = bm == 1 ? @"Đang dùng: ảnh" : (bm == 2 ? @"Đang dùng: GIF" : (bm == 3 ? @"Đang dùng: video" : @"Đang dùng: mặc định"));
        int dimPct = (int)lround(TBgDim() * 100);
        NSMutableArray *res = [NSMutableArray arrayWithArray:@[
            @{@"t": @"Kiểu", @"id": @"s1", @"def": @YES, @"items": @[NDT(@"moon.stars.fill", @"Đen", th == 0, YES, ^{ [UD() setInteger:0 forKey:@"nd.theme"]; }), NDT(@"heart.fill", @"Dễ thương", th == 1, YES, ^{ [UD() setInteger:1 forKey:@"nd.theme"]; }), NDT(@"drop.fill", @"Liquid Glass", th == 2, YES, ^{ [UD() setInteger:2 forKey:@"nd.theme"]; })]},
            @{@"t": @"Màu", @"id": @"s2", @"def": @YES, @"items": @[@{@"k": @"sw"}, NDT(@"paintpalette.fill", @"Màu 1", NO, NO, ^{ NDColChoose(1); }), NDT(@"paintpalette", @"Màu 2", NO, NO, ^{ NDColChoose(2); }),
                NDR(@"Mặc định", nil, 3, NO, YES, nil, ^{ for (int c = 1; c <= 2; c++) [UD() removeObjectForKey:[NSString stringWithFormat:@"nd.c%d.%d", c, TTheme()]]; gTintCache = nil; })]},
            @{@"t": @"Hiệu ứng", @"id": @"s3", @"def": @YES, @"items": @[
                NDG(@"Hoa rơi", (fx & 1) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 1) : (TFx() & ~1) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Viền sáng", (fx & 2) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 2) : (TFx() & ~2) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Họa tiết", (fx & 4) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 4) : (TFx() & ~4) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Sáng", (fx & 8) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 8) : (TFx() & ~8) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Bong bóng", (fx & 16) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 16) : (TFx() & ~16) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Tuyết rơi", (fx & 32) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 32) : (TFx() & ~32) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Đom đóm", (fx & 64) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 64) : (TFx() & ~64) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Tim bay", (fx & 128) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 128) : (TFx() & ~128) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Cực quang", (fx & 256) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 256) : (TFx() & ~256) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                NDG(@"Lấp lánh", (fx & 512) != 0, ^(BOOL on) { [UD() setInteger:on ? (TFx() | 512) : (TFx() & ~512) forKey:[NSString stringWithFormat:@"nd.fx.%d", TTheme()]]; }),
                 NDG(@"Mưa", [UD() objectForKey:@"hp.fx.rain"] ? [UD() boolForKey:@"hp.fx.rain"] : NO, ^(BOOL on) { [UD() setBool:on forKey:@"hp.fx.rain"]; }),
                 NDG(@"Sao băng", [UD() objectForKey:@"hp.fx.meteor"] ? [UD() boolForKey:@"hp.fx.meteor"] : NO, ^(BOOL on) { [UD() setBool:on forKey:@"hp.fx.meteor"]; }),
                @{@"k": @"text", @"t": @"Có nền riêng thì hiệu ứng tự tắt."}]},
            @{@"t": @"Nền", @"id": @"s4", @"def": @YES, @"items": @[@{@"k": @"text", @"t": bgn},
                NDT(@"photo.stack", @"Chọn nền", NO, NO, ^{ NDBgChoose(); }), NDT(@"xmark.circle", @"Bỏ nền", NO, YES, ^{ NDRemoveBg(); }),
                NDR([NSString stringWithFormat:@"Độ tối %d%%", dimPct], nil, 0, NO, YES, nil, ^{ CGFloat c = TBgDim(), n = c < 0.1 ? 0.25 : (c < 0.3 ? 0.4 : (c < 0.5 ? 0.6 : (c < 0.7 ? 0.8 : 0))); [UD() setFloat:n forKey:@"nd.bgdim"]; })]},
            @{@"t": @"Chữ", @"id": @"s5", @"def": @YES, @"items": fonts},
            @{@"t": @"Khác", @"id": @"s7", @"def": @YES, @"items": @[
                NDG(@"Âm thanh", gSoundOn, ^(BOOL on) { gSoundOn = on; SettingsSave(); }), NDG(@"Rung", gHaptic, ^(BOOL on) { gHaptic = on; SettingsSave(); }),
                NDG(@"Luôn sáng", gKeepAwake, ^(BOOL on) { gKeepAwake = on; [UIApplication sharedApplication].idleTimerDisabled = on; SettingsSave(); })]}
        ]];
        if (withDone) [res addObject:@{@"items": @[NDR(@"Xong", nil, 2, NO, NO, nil, ^{})]}];
        return res;
}
static void NDSettingsOpen(void) {
    NDPanelOpen(@"Giao diện", @"Tùy chỉnh", ^NSArray *{ return NDSettingsSections(YES); });
}
static void NDOpenURL(NSString *u) { NSURL *x = [NSURL URLWithString:u]; if (x) [UIApplication.sharedApplication openURL:x options:@{} completionHandler:nil]; }
static void BongCubeImport(int which);
static NSArray *NDMainSections(void) {
    switch (gMainTab) {
        case 0: return @[@{@"t": @"Công cụ", @"items": @[
            NDT(@"qrcode", @"Nhập QR", NO, NO, ^{ BulkBegin(); }), NDT(@"photo.on.rectangle.angled", @"Thay media", NO, NO, ^{ StartReplace(); }),
            NDT(@"qrcode.viewfinder", @"Nhập 1 code", NO, NO, ^{ LibSingleOpen(); }), NDT(@"doc.text.magnifyingglass", @"Nhật ký", NO, NO, ^{ ShowLogGlass(); }),
            NDG(@"Né lớp 3D (không dừng chờ)", NDSkip3D(), ^(BOOL on) { [UD() setBool:on forKey:@"hp.skip3d"]; }),
            @{@"k": @"text", @"t": @"Lớp rỗng, lớp màu, lớp chữ, lớp video và lớp 3D được né khi nhập ảnh."}]}];
        case 1: return @[@{@"t": @"Thư viện code", @"items": @[
            NDT(@"books.vertical.fill", @"Thư viện", NO, NO, ^{ LibOpenKind(0); }), NDT(@"sparkles", @"Code lẻ", NO, NO, ^{ LibOpenKind(1); }),
            NDR(@"Nhập gói .vscb", @"Mở file gói code đã chia sẻ", 0, NO, NO, nil, ^{ LibImportPack(); })]}];
        case 2: return NDSettingsSections(NO);
        case 4: return NDKeySections();
        case 5: return @[@{@"t": @"Nhập bóng cube", @"items": @[
            NDT(@"square.stack.3d.up.fill", @"Nhập cả 3 code", NO, NO, ^{ BongCubeImport(-1); }),
            NDT(@"1.circle.fill", @"Code 1", NO, NO, ^{ BongCubeImport(0); }),
            NDT(@"2.circle.fill", @"Code 1.2", NO, NO, ^{ BongCubeImport(1); }),
            NDT(@"3.circle.fill", @"Code 1.3", NO, NO, ^{ BongCubeImport(2); }),
            @{@"k": @"text", @"t": @"Mở màn chỉnh Scene của Video Star, chọn Scene cần nhập rồi bấm \"Nhập cả 3 code\". Tool nhập lần lượt code 1, 1.2, 1.3 vào cùng 1 Scene."}]}];
        default: return @[
            @{@"t": @"Hồ sơ", @"items": @[
                @{@"k": @"text", @"t": @"Coder by Huy Pham"},
                NDR(@"Agribank Plus · 5900281058654", @"Chạm để sao chép", 0, NO, YES, nil, ^{ UIPasteboard.generalPasteboard.string = @"5900281058654"; QuickToast(@"Đã sao chép số tài khoản"); }),
                ]},
            @{@"t": @"Mạng xã hội", @"items": @[
                NDT(@"music.note", @"TikTok", NO, NO, ^{ NDOpenURL(@"https://www.tiktok.com/@exewel5"); }),
                NDT(@"bubble.left.and.bubble.right.fill", @"Discord", NO, NO, ^{ NDOpenURL(@"https://discord.gg/tstno1"); })]}];
    }
}
static void NDMenuOpenMain(void) {
    gMainTab = 0; gPrevTab = 0;
    NDPanelOpenTabs(NDNAME, [NSString stringWithFormat:@"Đã thay %lu layer · %@", (unsigned long)gTotalReplaced, NDKeyBadge()], ^NSArray *{ return NDMainSections(); });
}
static void NDMenuShow(void) {
    if (gPanel) { NDPanelClose(nil); return; }
    if (!HPKeyOK()) { NDKeyScreenShow(); return; }
    NDMenuOpenMain();
}
static void NativeMenu(void) { NDMenuShow(); }

static BOOL NDVisible(UIView *v) {
    if (!v.window) return NO;
    for (UIView *x = v; x; x = x.superview) if (x.hidden || x.alpha < 0.05) return NO;
    return CGRectIntersectsRect([v convertRect:v.bounds toView:nil], v.window.bounds);
}
static UIButton *NDFindBtn(UIView *v, NSString *t, int d) {
    if (d > 12) return nil;
    for (UIView *x in v.subviews) {
        if ([x isKindOfClass:[UIButton class]] && x.tag != 0x4E44 && x.tag != 0x4E45 && x.tag != 0x4E46 && x.tag != 0x4E47 && x.tag != 0x4E48) {
            NSString *tt = ((UIButton *)x).titleLabel.text; if (!tt) tt = [(UIButton *)x titleForState:UIControlStateNormal];
            if (tt && [tt caseInsensitiveCompare:t] == NSOrderedSame && NDVisible(x)) return (UIButton *)x;
        }
        UIButton *r = NDFindBtn(x, t, d + 1); if (r) return r;
    }
    return nil;
}
static UIButton *NDFindMerge(UIView *w) {
    NSArray *names = @[@"Hợp nhất", @"Merge", @"Combine", @"Fusionner", @"Fusionar", @"Zusammenführen", @"Unisci", @"Mesclar", @"Unir", @"合并", @"合併", @"結合", @"統合", @"병합", @"Объединить", @"Слияние", @"Gabung", @"Birleştir", @"รวม", @"Samenvoegen", @"Scalić", @"Sammanfoga", @"دمج"];
    for (NSString *n in names) { UIButton *b = NDFindBtn(w, n, 0); if (b) return b; }
    return nil;
}
static void NDCollectBtns(UIView *v, NSMutableArray *acc, int d) {
    if (d > 14) return;
    for (UIView *x in v.subviews) {
        if ([x isKindOfClass:[UIControl class]] && x.tag != 0x4E44 && x.tag != 0x4E45 && x.tag != 0x4E46 && x.tag != 0x4E47 && x.tag != 0x4E48 && NDVisible(x)) [acc addObject:x];
        NDCollectBtns(x, acc, d + 1);
    }
}
// nút 3D có thể chỉ là ảnh (không có chữ) -> tìm theo vị trí: nút nằm ở dải đen dưới thanh trên, bên phải, lấy nút bên trái nhất
static UIButton *NDFindByGeom(UIWindow *w) {
    NSMutableArray *all = [NSMutableArray array]; NDCollectBtns(w, all, 0);
    static BOOL dumped;
    if (!dumped && all.count) { dumped = YES; NSMutableString *o = [NSMutableString stringWithString:@"[ui] điều khiển trên màn:"];
        for (UIView *b in all) { CGRect r = [b convertRect:b.bounds toView:nil]; if (r.origin.y < 260) [o appendFormat:@"\n   %@ '%@' x%.0f y%.0f %.0fx%.0f", NSStringFromClass([b class]), [b isKindOfClass:[UIButton class]] ? (((UIButton *)b).titleLabel.text ?: @"") : @"", r.origin.x, r.origin.y, r.size.width, r.size.height]; }
        Log(o); }
    UIButton *best = nil; CGFloat bx = 1e9; CGFloat W = w.bounds.size.width;
    for (UIView *b in all) {
        if (![b isKindOfClass:[UIButton class]]) continue;
        CGRect r = [b convertRect:b.bounds toView:nil];
        if (r.size.width < 28 || r.size.width > 64 || r.size.height < 28 || r.size.height > 64) continue;
        if (r.origin.y < 85 || r.origin.y > 170 || r.origin.x < W * 0.5) continue;
        if (r.origin.x < bx) { bx = r.origin.x; best = (UIButton *)b; }
    }
    return best;
}
static UIButton *NDMake(NSInteger tag, NSString *title, UIFont *font, UIColor *tc, void (^tap)(void)) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = tag;
    [b setTitle:title forState:UIControlStateNormal]; [b setTitleColor:tc forState:UIControlStateNormal];
    [b setTitleColor:[tc colorWithAlphaComponent:0.5] forState:UIControlStateHighlighted];
    b.titleLabel.font = font; b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    NDAdd(b, ^(UIAction *a) { Tap(); tap(); });
    NDBlk *k = [NDBlk new]; k->h = ^{ Tap(); NativeMenu(); };
    objc_setAssociatedObject(b, "ndhold", k, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:k action:@selector(fire:)]; lp.minimumPressDuration = 0.6; [b addGestureRecognizer:lp];
    return b;
}
static void NativeCodeEntry(void) { if (gBulk) return; if (!NDKeyGate()) return; if (!FindWiz()) return; PresentPicker(1, 6, NO); }
static UIImage *NDGlyph(BOOL qr, CGFloat S) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S)] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; UIColor *w = [UIColor colorWithWhite:1 alpha:0.96]; [w setFill]; [w setStroke];
        if (qr) {
            CGFloat m = S * 0.1, f = S * 0.32, lw = S * 0.07;
            CGContextSetLineWidth(g, lw);
            CGFloat xs[3] = {m, S - m - f, m}, ys[3] = {m, m, S - m - f};
            for (int i = 0; i < 3; i++) {
                CGContextStrokeRect(g, CGRectMake(xs[i] + lw / 2, ys[i] + lw / 2, f - lw, f - lw));
                CGContextFillRect(g, CGRectMake(xs[i] + f * 0.3, ys[i] + f * 0.3, f * 0.4, f * 0.4));
            }
            CGFloat d = S * 0.11; CGFloat px[4] = {0.52, 0.72, 0.52, 0.76}, py[4] = {0.52, 0.52, 0.74, 0.76};
            for (int i = 0; i < 4; i++) CGContextFillRect(g, CGRectMake(px[i] * S, py[i] * S, d, d));
        } else {
            CGFloat m = S * 0.12, lw = S * 0.075; CGRect fr = CGRectMake(m, m + S * 0.04, S - 2 * m, S - 2 * m - S * 0.08);
            CGContextSetLineWidth(g, lw);
            [[UIBezierPath bezierPathWithRoundedRect:CGRectInset(fr, lw / 2, lw / 2) cornerRadius:S * 0.12] stroke];
            CGContextFillEllipseInRect(g, CGRectMake(fr.origin.x + fr.size.width * 0.58, fr.origin.y + fr.size.height * 0.2, S * 0.14, S * 0.14));
            UIBezierPath *mt = [UIBezierPath bezierPath]; CGFloat bx = fr.origin.x + lw, by = CGRectGetMaxY(fr) - lw, rx = CGRectGetMaxX(fr) - lw;
            [mt moveToPoint:CGPointMake(bx, by)]; [mt addLineToPoint:CGPointMake(bx + (rx - bx) * 0.34, by - S * 0.26)];
            [mt addLineToPoint:CGPointMake(bx + (rx - bx) * 0.58, by - S * 0.08)]; [mt addLineToPoint:CGPointMake(bx + (rx - bx) * 0.74, by - S * 0.18)];
            [mt addLineToPoint:CGPointMake(rx, by)]; [mt closePath]; [mt fill];
        }
    }];
}
static void NativeScan(void) {
    UIWindow *w = KeyWindow(); if (!w) return;
    static __weak UIView *gRepBtn, *gQRBtn, *gCodeBtn, *gBgBtn;
    UIButton *merge = NDFindMerge(w), *d3 = NDFindBtn(w, @"3D", 0);
    if (!d3 && !merge && FindWiz()) d3 = NDFindByGeom(w);
    if (merge && merge.superview) {
        UIView *par = merge.superview; CGRect f = merge.frame;
        UIButton *q = (UIButton *)gQRBtn;
        if (q && q.superview != par) { [q removeFromSuperview]; q = nil; }
        if (!q) {
            UIColor *tc = [merge titleColorForState:UIControlStateNormal] ?: UIColor.whiteColor;
            q = NDMake(0x4E45, @"Nhập QR", merge.titleLabel.font ?: [UIFont systemFontOfSize:19 weight:UIFontWeightMedium], tc, ^{ BulkBegin(); });
            [par addSubview:q]; gQRBtn = q;
        }
        CGFloat bw = 112, bh = MIN(f.size.height, 52), x = MIN(par.bounds.size.width - bw - 10, CGRectGetMaxX(f) + 20);
        q.frame = CGRectMake(x, f.origin.y + (f.size.height - bh) / 2, bw, bh); [par bringSubviewToFront:q];
    } else if (gQRBtn) { [gQRBtn removeFromSuperview]; gQRBtn = nil; }
    if (d3 && d3.superview && !merge) {
        UIView *par = d3.superview; CGRect f = d3.frame; CGFloat bw = 38, gap = 7;
        UIButton *r = (UIButton *)gRepBtn, *cb = (UIButton *)gCodeBtn, *bb = (UIButton *)gBgBtn;
        if (bb && bb.superview != par) { [bb removeFromSuperview]; bb = nil; }
        if (r && r.superview != par) { [r removeFromSuperview]; r = nil; }
        if (cb && cb.superview != par) { [cb removeFromSuperview]; cb = nil; }
        UIFont *font = [UIFont systemFontOfSize:1];
        void (^style)(UIButton *) = ^(UIButton *x) {
            x.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1]; x.layer.cornerRadius = 12; x.clipsToBounds = YES;
            x.layer.borderWidth = 1.6; x.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.92].CGColor;
        };
        if (!r) { r = NDMake(0x4E44, @"", font, UIColor.whiteColor, ^{ StartReplace(); }); style(r); [r setImage:NDGlyph(NO, 22) forState:UIControlStateNormal]; r.accessibilityLabel = @"Thay media"; [par addSubview:r]; gRepBtn = r; }
        if (!cb) { cb = NDMake(0x4E46, @"", font, UIColor.whiteColor, ^{ NativeCodeEntry(); }); style(cb); [cb setImage:NDGlyph(YES, 22) forState:UIControlStateNormal]; cb.accessibilityLabel = @"Nhập code"; [par addSubview:cb]; gCodeBtn = cb; }
        if (!bb) {
            bb = NDMake(0x4E47, @"", font, UIColor.whiteColor, ^{ LibSingleOpen(); }); style(bb);
            UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
            UIImage *gi = [[UIImage systemImageNamed:@"books.vertical" withConfiguration:sc] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            if (!gi) gi = [[UIImage systemImageNamed:@"photo.on.rectangle" withConfiguration:sc] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            bb.tintColor = UIColor.whiteColor; [bb setImage:gi forState:UIControlStateNormal]; bb.accessibilityLabel = @"Nhập 1 code từ thư viện"; [par addSubview:bb]; gBgBtn = bb;
        }
        r.frame = CGRectMake(f.origin.x - gap - bw, f.origin.y, bw, f.size.height);
        cb.frame = CGRectMake(r.frame.origin.x - gap - bw, f.origin.y, bw, f.size.height);
        bb.frame = CGRectMake(cb.frame.origin.x - gap - bw, f.origin.y, bw, f.size.height);
        [par bringSubviewToFront:r]; [par bringSubviewToFront:cb]; [par bringSubviewToFront:bb];
    } else { if (gRepBtn) { [gRepBtn removeFromSuperview]; gRepBtn = nil; } if (gCodeBtn) { [gCodeBtn removeFromSuperview]; gCodeBtn = nil; } if (gBgBtn) { [gBgBtn removeFromSuperview]; gBgBtn = nil; } }
}
static void NativeBtnInstall(UIViewController *vc) { NativeScan(); }
static void h_wDA(id self, SEL _cmd, BOOL a) { ((void (*)(id, SEL, BOOL))o_wDA)(self, _cmd, a); @try { NativeBtnInstall(self); } @catch (NSException *e) {} }
static void h_wLay(id self, SEL _cmd) { ((void (*)(id, SEL))o_wLay)(self, _cmd); @try { UIView *b = [[(UIViewController *)self view] viewWithTag:0x4E44]; if (b) [b.superview bringSubviewToFront:b]; } @catch (NSException *e) {} }


// Nút nổi dễ thương: bóng hồng pastel có mặt cười, trái tim nhỏ, lắc nhẹ
static UIBezierPath *NDHeartPath(CGFloat w, CGFloat h) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(w / 2, h)];
    [p addCurveToPoint:CGPointMake(0, h * 0.3) controlPoint1:CGPointMake(w * 0.15, h * 0.85) controlPoint2:CGPointMake(0, h * 0.6)];
    [p addCurveToPoint:CGPointMake(w / 2, h * 0.25) controlPoint1:CGPointMake(0, -h * 0.05) controlPoint2:CGPointMake(w * 0.45, 0)];
    [p addCurveToPoint:CGPointMake(w, h * 0.3) controlPoint1:CGPointMake(w * 0.55, 0) controlPoint2:CGPointMake(w, -h * 0.05)];
    [p addCurveToPoint:CGPointMake(w / 2, h) controlPoint1:CGPointMake(w, h * 0.6) controlPoint2:CGPointMake(w * 0.85, h * 0.85)];
    [p closePath]; return p;
}
static UIView *VoltFabFace(CGFloat S) {
    // Quả cầu kính tối + ngôi sao 3D xoay + viền sáng chạy vòng (thay mặt cười hồng)
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.backgroundColor = UIColor.clearColor; v.userInteractionEnabled = NO;
    UIColor *a1 = TA1(), *a2 = TA2();
    v.layer.shadowColor = a1.CGColor; v.layer.shadowRadius = 12; v.layer.shadowOpacity = 0.55; v.layer.shadowOffset = CGSizeMake(0, 4);
    CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:@"shadowRadius"]; breath.fromValue = @8; breath.toValue = @18; breath.duration = 1.8; breath.autoreverses = YES; breath.repeatCount = HUGE_VALF; breath.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [v.layer addAnimation:breath forKey:@"breath"];
    UIView *ball = [[UIView alloc] initWithFrame:v.bounds]; ball.layer.cornerRadius = S / 2; ball.clipsToBounds = YES; ball.userInteractionEnabled = NO;
    ball.layer.borderWidth = 1.2; ball.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
    CAGradientLayer *g = [CAGradientLayer layer]; g.frame = ball.bounds;
    g.colors = @[(id)[UIColor colorWithRed:0.12 green:0.13 blue:0.22 alpha:1].CGColor, (id)[UIColor colorWithRed:0.02 green:0.02 blue:0.05 alpha:1].CGColor];
    g.startPoint = CGPointMake(0.25, 0); g.endPoint = CGPointMake(0.75, 1); [ball.layer addSublayer:g];
    CAGradientLayer *tint = [CAGradientLayer layer]; tint.frame = ball.bounds; tint.colors = @[(id)[a1 colorWithAlphaComponent:0.35].CGColor, (id)[a2 colorWithAlphaComponent:0].CGColor]; tint.startPoint = CGPointMake(0.1, 0.1); tint.endPoint = CGPointMake(0.9, 0.9); [ball.layer addSublayer:tint];
    CAGradientLayer *spec = [CAGradientLayer layer]; spec.frame = CGRectMake(S * 0.12, S * 0.05, S * 0.76, S * 0.42); spec.cornerRadius = S * 0.21;
    spec.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.30].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor]; [ball.layer addSublayer:spec];
    [v addSubview:ball];
    UIView *st = StarView(S * 0.46, [UIColor colorWithWhite:1 alpha:0.96]); st.center = CGPointMake(S / 2, S / 2); st.layer.shadowColor = a2.CGColor; st.layer.shadowRadius = 6; st.layer.shadowOpacity = 0.9; st.layer.shadowOffset = CGSizeZero; [v addSubview:st];
    gRimCol = a2; RunRim(v.layer, v.bounds, S / 2, 2.0, 3.4, 0.95); gRimCol = nil;
    return v;
}
static UIView *VoltFabInner(CGFloat S) {
    // nút nổi = nhân vật Mochi Mèo (cùng hình với bên trong panel), nền tròn nhẹ + viền trắng
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    v.layer.shadowColor = TA1().CGColor; v.layer.shadowRadius = 9; v.layer.shadowOpacity = 0.45; v.layer.shadowOffset = CGSizeMake(0, 4);
    UIView *ball = [[UIView alloc] initWithFrame:v.bounds]; ball.layer.cornerRadius = S / 2; ball.clipsToBounds = YES; ball.userInteractionEnabled = NO;
    ball.backgroundColor = [UIColor colorWithRed:0.93 green:0.90 blue:1 alpha:1]; ball.layer.borderWidth = 2.5; ball.layer.borderColor = UIColor.whiteColor.CGColor;
    UIView *m = NDMascot(S * 0.94); m.center = CGPointMake(S / 2, S * 0.5); [ball addSubview:m]; [v addSubview:ball];
    CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bob.fromValue = @-2; bob.toValue = @2; bob.duration = 1.4; bob.autoreverses = YES; bob.repeatCount = HUGE_VALF; bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [m.layer addAnimation:bob forKey:@"bob"];
    return v;
}
static UIView *VoltFab(CGFloat S) {
    UIView *c = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; c.backgroundColor = UIColor.clearColor;
    CAShapeLayer *ring = [CAShapeLayer layer]; ring.frame = c.bounds; ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(c.bounds, 1, 1)].CGPath; ring.fillColor = nil; ring.strokeColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor; ring.lineWidth = 1.6; ring.opacity = 0; [c.layer addSublayer:ring];
    CABasicAnimation *rs = [CABasicAnimation animationWithKeyPath:@"transform.scale"]; rs.fromValue = @1; rs.toValue = @1.7; CABasicAnimation *ro = [CABasicAnimation animationWithKeyPath:@"opacity"]; ro.fromValue = @0.7; ro.toValue = @0;
    CAAnimationGroup *rg = [CAAnimationGroup animation]; rg.animations = @[rs, ro]; rg.duration = 2.4; rg.repeatCount = HUGE_VALF; [ring addAnimation:rg forKey:@"pulse"];
    UIView *in = VoltFabInner(S); in.tag = 0x4E70; [c addSubview:in]; return c;
}
static void NDFabRefresh(void) {
    UIView *f = [NDUI shared].fab; if (!f) return;
    [[f viewWithTag:0x4E70] removeFromSuperview];
    UIView *in = VoltFabInner(f.bounds.size.width); in.tag = 0x4E70; [f addSubview:in];
}
@implementation NDUI
+ (instancetype)shared { static NDUI *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [NDUI new]; }); return s; }

- (UIView *)cardAt:(CGFloat)y icon:(NSString *)icon title:(NSString *)title badge:(NSString *)badge
               sub:(NSString *)sub enabled:(BOOL)en {
    CGFloat w = self.W - 32;
    UIView *c = [[UIView alloc] initWithFrame:CGRectMake(16, y, w, 92)];
    c.backgroundColor = GW(0.06); c.layer.cornerRadius = 22;
    c.layer.borderWidth = 1; c.layer.borderColor = GW(en ? 0.22 : 0.10).CGColor;
    c.alpha = en ? 1 : 0.5;
    UIView *ib = [[UIView alloc] initWithFrame:CGRectMake(14, 20, 52, 52)];
    ib.backgroundColor = en ? GI() : GW(0.14); ib.layer.cornerRadius = 16;
    if (en) Glow(ib.layer, 10, 0.5);
    UIImageView *iv = [[UIImageView alloc] initWithImage:Sym(icon, 22)];
    iv.tintColor = en ? GInk() : GI(); iv.contentMode = UIViewContentModeCenter; iv.frame = ib.bounds;
    [ib addSubview:iv]; [c addSubview:ib];
    [c addSubview:Lbl(title, F(16.5, UIFontWeightBold), GI(), CGRectMake(80, 14, w - 80 - 40, 22))];
    UILabel *b = Lbl(badge, F(10.5, UIFontWeightHeavy), GInk(), CGRectZero);
    b.textAlignment = NSTextAlignmentCenter; b.backgroundColor = en ? GI() : GW(0.7);
    b.layer.cornerRadius = 9; b.clipsToBounds = YES;
    CGFloat bw = [badge sizeWithAttributes:@{NSFontAttributeName: b.font}].width + 18;
    b.frame = CGRectMake(80, 40, bw, 18); [c addSubview:b];
    UILabel *s = Lbl(sub, F(12, UIFontWeightRegular), GW(0.6), CGRectMake(80, 61, w - 80 - 40, 28));
    s.numberOfLines = 2; [c addSubview:s];
    if (en) {
        UIImageView *ch = [[UIImageView alloc] initWithImage:Sym(@"chevron.right", 15)];
        ch.tintColor = GW(0.8); ch.frame = CGRectMake(w - 34, 38, 16, 16); ch.contentMode = UIViewContentModeCenter; [c addSubview:ch];
        UILongPressGestureRecognizer *pr = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(cardPress:)]; pr.minimumPressDuration = 0; pr.cancelsTouchesInView = NO; pr.delegate = self; [c addGestureRecognizer:pr];
    }
    return c;
}

- (void)installIn:(UIWindow *)w {
    self.W = w.bounds.size.width;
    self.H = 446;

    UIView *fab = VoltFab(58); { CGFloat fx = 16 + 29, fy = w.bounds.size.height - 150 + 29; NSUserDefaults *ud = [NSUserDefaults standardUserDefaults]; if ([ud objectForKey:@"huypham.fabx"]) { fx = [ud doubleForKey:@"huypham.fabx"]; fy = [ud doubleForKey:@"huypham.faby"]; } fx = MAX(32, MIN(w.bounds.size.width - 32, fx)); fy = MAX(50, MIN(w.bounds.size.height - 50, fy)); fab.center = CGPointMake(fx, fy); }
    fab.layer.shadowColor = UIColor.blackColor.CGColor; fab.layer.shadowRadius = 10; fab.layer.shadowOpacity = 0.25; fab.layer.shadowOffset = CGSizeMake(0, 4);
    [fab addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openSheet)]];
    [fab addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragFab:)]];
    { UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(fabHold:)]; lp.minimumPressDuration = 0.45; [fab addGestureRecognizer:lp]; }
    self.fab = fab; [w addSubview:fab];

    UIView *ov = [[NDPass alloc] initWithFrame:w.bounds];
    ov.hidden = YES; ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.overlay = ov;
    self.dim = [UIView new]; // không còn nền mờ: menu nổi, app phía sau vẫn thao tác được

    CGFloat TOPY = 112, CW = MIN(self.W - 24, 348), M = 14; CGFloat CH = 300;
    UIView *sh = [[UIView alloc] initWithFrame:CGRectMake((self.W - CW - 24) / 2, w.bounds.size.height * 0.5 - self.H / 2, CW + 24, self.H)];
    sh.backgroundColor = UIColor.clearColor; self.sheet = sh; [ov addSubview:sh];
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(12, 0, CW, self.H - 8)];
    card.layer.cornerRadius = 18; card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowRadius = 22; card.layer.shadowOpacity = 0.5; card.layer.shadowOffset = CGSizeMake(0, 14); [sh addSubview:card];
    // kiểu Video Star: nền xám đen đặc, viền mảnh, góc bo nhẹ
    card.backgroundColor = [UIColor colorWithRed:0.105 green:0.105 blue:0.11 alpha:0.98]; card.layer.cornerRadius = 18;
    card.layer.borderWidth = 1; card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor; card.layer.shadowOpacity = 0.5; card.layer.shadowRadius = 22;
    // thanh nắm kéo
    UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(CW / 2 - 18, 6, 36, 4)]; grab.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45]; grab.layer.cornerRadius = 2; [card addSubview:grab];
    { UIPanGestureRecognizer *pg = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragSheet:)]; pg.delegate = self; pg.cancelsTouchesInView = NO; gSheetPan = pg; [sh addGestureRecognizer:pg]; }
    { UITapGestureRecognizer *rp = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sheetRipple:)]; rp.cancelsTouchesInView = NO; rp.delegate = self; [sh addGestureRecognizer:rp]; }
    gCosHost = nil;

    // ---- đầu trang như thanh điều hướng của Video Star
    UILabel *nm = Lbl(NDNAME, F(18, UIFontWeightSemibold), [UIColor colorWithWhite:1 alpha:0.9], CGRectMake(CW / 2 - 80, 14, 160, 24)); nm.textAlignment = NSTextAlignmentCenter; [card addSubview:nm];
    UILabel *sub = Lbl(@"Sẵn sàng", F(11, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.45], CGRectMake(CW / 2 - 80, 38, 160, 14)); sub.textAlignment = NSTextAlignmentCenter; [card addSubview:sub];
    UIView *mc = StarView(26, [UIColor colorWithWhite:1 alpha:0.9]); mc.frame = CGRectMake(CW - M - 28, 15, 26, 26); [card addSubview:mc];
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    x.frame = CGRectMake(M - 4, 12, 64, 32);
    [x setTitle:@"Đóng" forState:UIControlStateNormal]; [x setTitleColor:[UIColor colorWithWhite:1 alpha:0.95] forState:UIControlStateNormal]; x.titleLabel.font = F(17, UIFontWeightRegular); x.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [x addTarget:self action:@selector(closeSheet) forControlEvents:UIControlEventTouchUpInside]; [card addSubview:x];
    { UIView *hl = [[UIView alloc] initWithFrame:CGRectMake(0, 58, CW, 0.7)]; hl.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14]; [card addSubview:hl]; }

    // ---- thanh tab
    UIView *seg = [[UIView alloc] initWithFrame:CGRectMake(M, 70, CW - 2 * M, 34)];
    seg.backgroundColor = UIColor.clearColor; self.seg = seg; [card addSubview:seg];
    CGFloat sw2 = (seg.bounds.size.width - 6) / 2;
    UIView *th = [[UIView alloc] initWithFrame:CGRectMake(3, 31, sw2, 2.5)]; th.backgroundColor = GI(); th.layer.cornerRadius = 1.2; self.segThumb = th; [seg addSubview:th];
    self.tabA = [self tabButton:@"Chính" icon:@"heart.fill" x:3 w:sw2 tag:0];
    self.tabC = [self tabButton:@"Lịch sử" icon:@"clock.fill" x:3 + sw2 w:sw2 tag:1]; self.tabC.hidden = YES;
    self.tabB = [self tabButton:@"Thông tin" icon:@"star.fill" x:3 + sw2 w:sw2 tag:2];
    [seg addSubview:self.tabA]; [seg addSubview:self.tabC]; [seg addSubview:self.tabB];

    // ---- tab Chính: dải trạng thái + 4 ô bánh bèo
    CGRect CR = CGRectMake(12, TOPY, CW, CH);
    UIView *fv = [[UIView alloc] initWithFrame:CR]; self.featuresView = fv; [sh addSubview:fv];
    CGFloat fw = CW - 2 * M;
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(M, 0, fw, 40)]; strip.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1]; strip.layer.cornerRadius = 10; [fv addSubview:strip];
    self.hookLbl = Lbl(@"", F(11.5, UIFontWeightSemibold), GI(), CGRectMake(14, 5, fw - 28, 15)); self.countLbl = Lbl(@"", F(11, UIFontWeightMedium), GW(0.7), CGRectMake(14, 21, fw - 28, 14));
    self.hookLbl.adjustsFontSizeToFitWidth = YES; self.hookLbl.minimumScaleFactor = 0.7; self.countLbl.adjustsFontSizeToFitWidth = YES; self.countLbl.minimumScaleFactor = 0.7; [strip addSubview:self.hookLbl]; [strip addSubview:self.countLbl];
    CGFloat gw = (fw - 10) / 2, gh = 104;
    UIView *(^tile)(UIColor *, CGRect, NSString *, NSString *, NSString *, SEL) = ^UIView *(UIColor *fill, CGRect fr, NSString *ic, NSString *title, NSString *sb, SEL act) {
        UIView *t = [[UIView alloc] initWithFrame:fr]; t.backgroundColor = fill; t.layer.cornerRadius = 12; t.layer.borderWidth = 1.5; t.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor; t.layer.shadowColor = UIColor.clearColor.CGColor; t.layer.shadowRadius = 0; t.layer.shadowOpacity = 0.08; t.layer.shadowOffset = CGSizeMake(0, 4);
        UILabel *tl = Lbl(title, F(19, UIFontWeightHeavy), GI(), CGRectMake(16, fr.size.height - 56, fr.size.width - 32, 26)); tl.adjustsFontSizeToFitWidth = YES; tl.minimumScaleFactor = 0.7; [t addSubview:tl];
        UILabel *sl = Lbl(sb, F(11, UIFontWeightSemibold), [GI() colorWithAlphaComponent:0.65], CGRectMake(16, fr.size.height - 29, fr.size.width - 32, 16)); sl.adjustsFontSizeToFitWidth = YES; sl.minimumScaleFactor = 0.7; sl.tag = 7; [t addSubview:sl];
        [t addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:act]];
        UILongPressGestureRecognizer *pr = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(cardPress:)]; pr.minimumPressDuration = 0; pr.cancelsTouchesInView = NO; pr.delegate = self; [t addGestureRecognizer:pr];
        return t;
    };
    UIColor *cPink = [UIColor colorWithWhite:0.17 alpha:1], *cLav = cPink, *cMint = cPink, *cBut = cPink;
    [fv addSubview:tile(cPink, CGRectMake(M, 50, gw, gh), @"photo.on.rectangle.angled", @"Thay ảnh", @"Cả Scene", @selector(startReplace))];
    [fv addSubview:tile(cLav, CGRectMake(M + gw + 10, 50, gw, gh), @"qrcode", @"Nhập QR", @"Hàng loạt", @selector(startBulk))];
    [fv addSubview:tile(cBut, CGRectMake(M, 50 + gh + 10, gw, gh), @"tray.full.fill", @"Thư viện", @"Bộ code đã lưu", @selector(libTapped))];

    // ---- tab Lịch sử
    UIView *hv = [[UIView alloc] initWithFrame:CR]; hv.alpha = 0; hv.hidden = YES; self.historyView = hv; [sh addSubview:hv];
    UITextField *sf = [[UITextField alloc] initWithFrame:CGRectMake(M, 0, CW - 2 * M - 62 - 6 - 70 - 6, 38)];
    sf.backgroundColor = GW(0.12); sf.layer.cornerRadius = 19;
    sf.textColor = GI(); sf.font = F(14, UIFontWeightMedium); sf.tintColor = GI();
    sf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Tìm code" attributes:@{NSForegroundColorAttributeName: GW(0.45)}];
    sf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 10)]; sf.leftViewMode = UITextFieldViewModeAlways;
    sf.clearButtonMode = UITextFieldViewModeWhileEditing; sf.returnKeyType = UIReturnKeyDone;
    sf.autocorrectionType = UITextAutocorrectionTypeNo; sf.autocapitalizationType = UITextAutocapitalizationTypeNone; sf.delegate = self;
    [sf addTarget:self action:@selector(histFilter) forControlEvents:UIControlEventEditingChanged];
    self.histSearch = sf; [hv addSubview:sf];
    UIButton *hc = [self actionButton:@"Xóa hết" filled:NO y:0 sel:@selector(histClear)];
    hc.frame = CGRectMake(CW - M - 62, 0, 62, 38); hc.layer.cornerRadius = 19; hc.titleLabel.font = F(12, UIFontWeightBold); [hv addSubview:hc];
    UIButton *hs = [self actionButton:@"Dò ảnh" filled:YES y:0 sel:@selector(scanTapped)];
    hs.frame = CGRectMake(CW - M - 62 - 6 - 70, 0, 70, 38); hs.layer.cornerRadius = 19; hs.titleLabel.font = F(12, UIFontWeightHeavy); [hs setTitleColor:GInk() forState:UIControlStateNormal]; [hv addSubview:hs];
    self.histCount = Lbl(@"", F(11, UIFontWeightMedium), GW(0.6), CGRectMake(M + 6, 44, CW - 2 * M, 14)); [hv addSubview:self.histCount];
    UITableView *tv = [[UITableView alloc] initWithFrame:CGRectMake(M, 62, CW - 2 * M, CH - 66) style:UITableViewStylePlain];
    tv.backgroundColor = GW(0.07); tv.layer.cornerRadius = 20; tv.clipsToBounds = YES;
    tv.separatorColor = GW(0.12); tv.dataSource = self; tv.delegate = self; tv.rowHeight = 58; tv.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.histTable = tv; [hv addSubview:tv];

    // ---- tab Thông tin (cuộn được)
    UIScrollView *iv = [[UIScrollView alloc] initWithFrame:CR]; iv.alpha = 0; iv.hidden = YES; iv.showsVerticalScrollIndicator = NO; iv.alwaysBounceVertical = YES; iv.contentSize = CGSizeMake(CW, 616); self.infoView = iv; [sh addSubview:iv];
    CGFloat cw = CW - 2 * M;
    UILabel *(^sec)(NSString *, CGFloat) = ^UILabel *(NSString *t, CGFloat y) { UILabel *l = Lbl(t, F(12, UIFontWeightHeavy), GI(), CGRectMake(M + 4, y, cw, 14)); [iv addSubview:l]; return l; };
    sec(@"Hồ sơ", 0);
    UIView *ct = [[UIView alloc] initWithFrame:CGRectMake(M, 18, cw, 160)]; ct.backgroundColor = GW(0.10); ct.layer.cornerRadius = 22; [iv addSubview:ct];
    [ct addSubview:Lbl(@"Coder by Huy Pham", F(15, UIFontWeightHeavy), GI(), CGRectMake(16, 14, cw - 32, 22))];
    [self contactRowIn:ct y:46 icon:@"creditcard.fill" caption:@"AGRIBANK PLUS" value:@"5900281058654"];
    UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(16, 102, cw - 32, 1)]; ln.backgroundColor = GW(0.14); [ct addSubview:ln];
    sec(@"Mạng xã hội", 192);
    {
        NSArray *nms = @[@"TikTok", @"Discord"], *ics = @[@"music.note", @"bubble.left.and.bubble.right.fill"];
        NSArray *fills = @[cPink, cLav]; CGFloat sw = (cw - 10) / 2;
        for (NSUInteger q = 0; q < 2; q++) {
            UIView *t = [[UIView alloc] initWithFrame:CGRectMake(M + q * (sw + 10), 210, sw, 60)]; t.tag = 100 + q;
            t.backgroundColor = fills[q]; t.layer.cornerRadius = 16; t.layer.borderWidth = 0.5; t.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
            UILabel *l = Lbl(nms[q], F(10.5, UIFontWeightHeavy), GI(), CGRectMake(2, 23, sw - 4, 14)); l.textAlignment = NSTextAlignmentCenter; l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.6; [t addSubview:l];
            [t addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(socialTapped:)]];
            UILongPressGestureRecognizer *pr = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(cardPress:)]; pr.minimumPressDuration = 0; pr.cancelsTouchesInView = NO; pr.delegate = self; [t addGestureRecognizer:pr];
            [iv addSubview:t];
        }
    }
    sec(@"Cài đặt", 284);
    UIView *(^row)(NSString *, CGFloat, BOOL, SEL) = ^UIView *(NSString *t, CGFloat y, BOOL on, SEL act) {
        UIView *r = [[UIView alloc] initWithFrame:CGRectMake(M, y, cw, 42)]; r.backgroundColor = GW(0.10); r.layer.cornerRadius = 16;
        [r addSubview:Lbl(t, F(13, UIFontWeightBold), GI(), CGRectMake(16, 12, cw - 90, 18))];
        UISwitch *sw = [UISwitch new]; sw.on = on; sw.onTintColor = GI(); sw.transform = CGAffineTransformMakeScale(0.8, 0.8); sw.center = CGPointMake(cw - 36, 21);
        [sw addTarget:self action:act forControlEvents:UIControlEventValueChanged]; [r addSubview:sw]; [iv addSubview:r]; return r;
    };
    row(@"Âm thanh", 302, gSoundOn, @selector(soundSwitched:));
    row(@"Hiện nút nổi", 350, !gHideFab, @selector(fabSwitched:));
    row(@"Luôn sáng", 398, gKeepAwake, @selector(awakeSwitched:));
    row(@"Rung khi xong", 446, gHaptic, @selector(hapticSwitched:));
    sec(@"Công cụ", 498);
    NSArray *tt = @[@"Quét", @"Nhật ký", @"Chụp khung"]; NSArray *ss = @[@"doScan", @"showLog", @"shotFrame"]; CGFloat bw3 = (cw - 16) / 3;
    for (NSUInteger q = 0; q < 3; q++) {
        UIButton *b = [self actionButton:tt[q] filled:q == 0 y:516 sel:NSSelectorFromString(ss[q])];
        b.frame = CGRectMake(M + q * (bw3 + 8), 516, bw3, 36); b.layer.cornerRadius = 18; b.titleLabel.font = F(12, UIFontWeightHeavy); if (q == 0) [b setTitleColor:GInk() forState:UIControlStateNormal]; [iv addSubview:b];
    }

    fab.hidden = YES; fab.alpha = 0;   // nút ẩn mặc định: chạm 3 ngón vào màn hình để hiện
    { UITapGestureRecognizer *t3 = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(threeFingerTap:)]; t3.numberOfTouchesRequired = 3; t3.numberOfTapsRequired = 1; t3.cancelsTouchesInView = NO; t3.delaysTouchesBegan = NO; t3.delaysTouchesEnded = NO; t3.delegate = self; [w addGestureRecognizer:t3];
      UITapGestureRecognizer *t2 = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(threeFingerTap:)]; t2.numberOfTouchesRequired = 2; t2.numberOfTapsRequired = 2; t2.cancelsTouchesInView = NO; t2.delaysTouchesBegan = NO; t2.delaysTouchesEnded = NO; t2.delegate = self; [w addGestureRecognizer:t2]; }
    [w addSubview:ov]; [w bringSubviewToFront:fab];
}

- (UIButton *)tabButton:(NSString *)t icon:(NSString *)i x:(CGFloat)x w:(CGFloat)w tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(x, 3, w, 28); b.tag = tag;
    [b setTitle:t forState:UIControlStateNormal];
    b.titleLabel.font = F(14, UIFontWeightSemibold); b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    [b addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self paintTab:b selected:tag == 0];
    return b;
}
- (void)paintTab:(UIButton *)b selected:(BOOL)s {
    UIColor *c = s ? GI() : GW(0.45);
    [b setTitleColor:c forState:UIControlStateNormal]; b.tintColor = c;
}
- (UIButton *)actionButton:(NSString *)t filled:(BOOL)f y:(CGFloat)y sel:(SEL)s {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(16, y, self.W - 32, 50); b.layer.cornerRadius = 25;
    b.titleLabel.font = F(15.5, UIFontWeightBold);
    [b setTitle:t forState:UIControlStateNormal];
    if (f) { b.backgroundColor = GI(); [b setTitleColor:GInk() forState:UIControlStateNormal]; Glow(b.layer, 10, 0.4); }
    else { b.backgroundColor = GW(0.06); b.layer.borderWidth = 1; b.layer.borderColor = GW(0.3).CGColor; [b setTitleColor:GI() forState:UIControlStateNormal]; }
    [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)tabTapped:(UIButton *)b {
    Tap(); NSInteger k = b.tag; [self refreshInfo]; [self refreshHistory]; [self.sheet endEditing:YES];
    NSArray *views = @[self.featuresView, self.historyView, self.infoView];
    NSArray *tabs = @[self.tabA, self.tabC, self.tabB];
    for (UIView *v in views) v.hidden = NO;
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4 options:0 animations:^{
        CGRect f = self.segThumb.frame; f.origin.x = 3 + (k == 2 ? 1 : k) * f.size.width; self.segThumb.frame = f;
        for (NSInteger i = 0; i < 3; i++) { [self paintTab:tabs[i] selected:i == k]; ((UIView *)views[i]).alpha = (i == k) ? 1 : 0; }
    } completion:^(BOOL f) { for (NSInteger i = 0; i < 3; i++) ((UIView *)views[i]).hidden = (i != k); }];
}
- (void)refreshInfo {
    UIViewController *root = KeyWindow().rootViewController;
    BOOL open = FindVC(NSClassFromString(@"MultiLayerNavController"), root, 0) || FindVC(NSClassFromString(@"MultiLayerWizVC"), root, 0);
    self.hookLbl.text = !gSetupHooked ? @"Chưa thấy hook thay ảnh" : (open ? @"Multi-Layer đang mở" : @"Chưa mở Multi-Layer");
    self.countLbl.text = [NSString stringWithFormat:@"Đã thay %lu layer", (unsigned long)gTotalReplaced]; self.countLbl.adjustsFontSizeToFitWidth = YES; self.countLbl.minimumScaleFactor = 0.7;
}
- (void)sheetRipple:(UITapGestureRecognizer *)g { if (g.state == UIGestureRecognizerStateEnded) Ripple(self.sheet, [g locationInView:self.sheet]); }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b { return YES; }
- (void)openSheet {
    NativeMenu(); [self hideFab]; return;
    Tap(); [self refreshInfo];
    UIView *w = self.overlay.superview; self.overlay.hidden = NO; [w bringSubviewToFront:self.overlay];
    if (gSheetPlaced) { CGRect f = self.sheet.frame; f.origin = gSheetOrigin; self.sheet.frame = f; }
    self.sheet.alpha = 0; self.sheet.transform = CGAffineTransformMakeScale(0.9, 0.9);
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.6 options:0 animations:^{ self.sheet.alpha = 1; self.sheet.transform = CGAffineTransformIdentity; } completion:nil];
    self.fab.hidden = YES; StartParallax();
}
- (void)dragSheet:(UIPanGestureRecognizer *)g {
    UIView *w = self.overlay.superview; if (!w) return;
    CGPoint t = [g translationInView:w]; [g setTranslation:CGPointZero inView:w];
    CGSize sz = self.sheet.bounds.size; CGPoint c = self.sheet.center; c.x += t.x; c.y += t.y;
    c.x = MAX(0, MIN(w.bounds.size.width, c.x)); c.y = MAX(w.safeAreaInsets.top + sz.height / 2, MIN(w.bounds.size.height - 40 + sz.height / 2 - sz.height, c.y)); if (c.y < w.safeAreaInsets.top + 30) c.y = w.safeAreaInsets.top + 30;
    self.sheet.center = c; gSheetOrigin = CGPointMake(c.x - sz.width / 2, c.y - sz.height / 2); gSheetPlaced = YES;
    if (g.state == UIGestureRecognizerStateBegan) [UIView animateWithDuration:0.15 animations:^{ self.sheet.transform = CGAffineTransformMakeScale(1.02, 1.02); }];
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0.5 options:0 animations:^{ self.sheet.transform = CGAffineTransformIdentity; } completion:nil];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    if (g == gSheetPan) return [t locationInView:self.sheet].y < 70;
    return YES;
}
- (void)closeSheetThen:(void (^)(void))done {
    UIView *w = self.overlay.superview;
    [UIView animateWithDuration:0.28 animations:^{ self.sheet.alpha = 0; self.sheet.transform = CGAffineTransformMakeScale(0.92, 0.92); } completion:^(BOOL f) { self.sheet.transform = CGAffineTransformIdentity; self.sheet.alpha = 1; self.overlay.hidden = YES; self.fab.hidden = gHideFab || gTempHide; StopParallax(); [w bringSubviewToFront:self.fab]; if (done) done(); }];
}
- (void)closeSheet { Tap(); [self closeSheetThen:nil]; }
- (void)fabHold:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    Tap(); if (FindWiz()) StartReplace(); else QuickToast(@"Mở Multi-Layer rồi giữ nút hình mặt cười");
}
- (void)dragFab:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.fab.superview];
    UIView *sp = self.fab.superview; CGFloat cx = MAX(32, MIN(sp.bounds.size.width - 32, self.fab.center.x + t.x)), cy = MAX(50, MIN(sp.bounds.size.height - 50, self.fab.center.y + t.y));
    self.fab.center = CGPointMake(cx, cy);
    [g setTranslation:CGPointZero inView:self.fab.superview];
    if (g.state == UIGestureRecognizerStateBegan) gFabTok++;
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) [self armFabAutoHide];
}

#pragma mark flow
- (void)startReplace { Tap(); [self closeSheetThen:^{ StartReplace(); }]; }
- (void)libTapped { Tap(); [self closeSheetThen:^{ LibOpen(); }]; }
- (void)startBulk { Tap(); [self closeSheetThen:^{ BulkBegin(); }]; }
static NSInteger gFabTok;
- (void)showFabAt:(CGPoint)p {
    UIView *w = self.fab.superview; if (!w) return;
    CGFloat hw = self.fab.bounds.size.width / 2, mx = w.safeAreaInsets.left + hw + 8, Mx = w.bounds.size.width - w.safeAreaInsets.right - hw - 8;
    CGFloat my = w.safeAreaInsets.top + hw + 8, My = w.bounds.size.height - MAX(w.safeAreaInsets.bottom, 8) - hw - 8;
    self.fab.center = CGPointMake(MAX(mx, MIN(Mx, p.x)), MAX(my, MIN(My, p.y)));
    [w bringSubviewToFront:self.fab];
    self.fab.hidden = NO; self.fab.alpha = 0; self.fab.transform = CGAffineTransformMakeScale(0.4, 0.4);
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{ self.fab.alpha = 1; self.fab.transform = CGAffineTransformIdentity; } completion:nil];
    Tap(); [self armFabAutoHide];
}
- (void)hideFab {
    gFabTok++; if (self.fab.hidden) return;
    [UIView animateWithDuration:0.22 animations:^{ self.fab.alpha = 0; self.fab.transform = CGAffineTransformMakeScale(0.6, 0.6); } completion:^(BOOL f) { if (self.fab.alpha < 0.05) { self.fab.hidden = YES; self.fab.transform = CGAffineTransformIdentity; } }];
}
- (void)armFabAutoHide {   // nút tự ẩn sau 6 giây nếu không chạm
    NSInteger t = ++gFabTok;
    After(6.0, ^{ if (t == gFabTok && !self.fab.hidden) [self hideFab]; });
}
- (void)threeFingerTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded || gIntro || gCover || gPanel) return;
    if (!self.fab.hidden && self.fab.alpha > 0.5) { [self hideFab]; return; }
    [self showFabAt:[g locationInView:self.fab.superview]];
}
- (void)socialTapped:(UITapGestureRecognizer *)g {
    Tap();
    NSArray *urls = @[@"https://www.tiktok.com/@exewel5", @"https://discord.gg/tstno1"];
    NSInteger i = g.view.tag - 100; if (i < 0 || i >= (NSInteger)urls.count) return;
    NSURL *u = [NSURL URLWithString:urls[i]]; if (!u) return;
    [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
}
- (void)soundSwitched:(UISwitch *)sw { gSoundOn = sw.on; SettingsSave(); if (gSoundOn) Tap(); }
- (void)awakeSwitched:(UISwitch *)sw { gKeepAwake = sw.on; SettingsSave(); [UIApplication sharedApplication].idleTimerDisabled = gKeepAwake; Tap(); }
- (void)hapticSwitched:(UISwitch *)sw { gHaptic = sw.on; SettingsSave(); Tap(); if (gHaptic) { UINotificationFeedbackGenerator *g = [UINotificationFeedbackGenerator new]; [g notificationOccurred:UINotificationFeedbackTypeSuccess]; } }
- (void)shotFrame {
    // chụp khung hình đang xem của app (ẩn menu tool), mở bảng chia sẻ để lưu ảnh
    UIWindow *w = KeyWindow(); if (!w) return;
    BOOL ho = self.overlay.hidden, hf = self.fab.hidden; self.overlay.hidden = YES; self.fab.hidden = YES; if (gProg) gProg.hidden = YES;
    After(0.15, ^{
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:w.bounds.size];
        UIImage *im = [r imageWithActions:^(UIGraphicsImageRendererContext *c) { [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:YES]; }];
        self.overlay.hidden = ho; self.fab.hidden = hf; if (gProg) gProg.hidden = NO;
        UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[im] applicationActivities:nil];
        av.popoverPresentationController.sourceView = w; av.popoverPresentationController.sourceRect = CGRectMake(w.bounds.size.width / 2, w.bounds.size.height / 2, 1, 1);
        [TopVC() presentViewController:av animated:YES completion:nil];
    });
}
- (void)fabSwitched:(UISwitch *)sw { gHideFab = !sw.on; SettingsSave(); [self toast:gHideFab ? @"Đã ẩn nút nổi · 3 ngón chạm 3 lần để mở menu" : @"Đã hiện nút nổi"]; }
- (void)soundTapped {
    gSoundOn = !gSoundOn; SettingsSave(); if (gSoundOn) Tap();
    [gSndBtn setTitle:gSoundOn ? @"Âm thanh: bật" : @"Âm thanh: tắt" forState:UIControlStateNormal]; [self toast:gSoundOn ? @"Đã bật âm thanh" : @"Đã tắt âm thanh"];
}
- (void)fabTapped {
    Tap(); gHideFab = !gHideFab; SettingsSave();
    [gFabBtn setTitle:gHideFab ? @"Nút sao: ẩn" : @"Nút sao: hiện" forState:UIControlStateNormal];
    [self toast:gHideFab ? @"Đã ẩn nút sao · chạm 3 ngón 2 lần để mở menu" : @"Đã hiện nút sao"];
}
- (void)copyCodes {
    Tap(); if (!gHist.count) { [self toast:@"Chưa có code nào"]; return; }
    NSMutableArray *a = [NSMutableArray array]; for (NSDictionary *e in gHist) if ([e[@"code"] length]) [a addObject:e[@"code"]];
    UIPasteboard.generalPasteboard.string = [a componentsJoinedByString:@"\n"]; [self toast:[NSString stringWithFormat:@"Đã chép %lu code", (unsigned long)a.count]];
}
- (void)cardPress:(UILongPressGestureRecognizer *)g {
    UIView *c = g.view; if (!c) return;
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        CGPoint p = [g locationInView:c]; CATransform3D t = CATransform3DIdentity; t.m34 = -1.0 / 520;
        t = CATransform3DRotate(t, (p.y / c.bounds.size.height - 0.5) * -0.30, 1, 0, 0); t = CATransform3DRotate(t, (p.x / c.bounds.size.width - 0.5) * 0.30, 0, 1, 0); t = CATransform3DScale(t, 0.97, 0.97, 1);
        [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ c.layer.transform = t; } completion:nil];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.5 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{ c.layer.transform = CATransform3DIdentity; } completion:nil];
    }
}
- (void)fpsTapped {
    Tap(); gWantFPS = gWantFPS == 0 ? 120 : (gWantFPS == 120 ? 144 : 0);
    gFpsLbl.text = gWantFPS ? [NSString stringWithFormat:@"%d fps", gWantFPS] : @"Theo dự án";
    [self toast:gWantFPS ? [NSString stringWithFormat:@"Xuất video %d fps", gWantFPS] : @"Xuất video theo fps của dự án"]; [self refreshInfo];
}
- (void)scanTapped { Tap(); [self closeSheetThen:^{ ScanBegin(); }]; }
- (void)openHistTab { [self tabTapped:self.tabC]; }

#pragma mark history UI
- (void)toast:(NSString *)msg {
    UILabel *t = Lbl(msg, F(13, UIFontWeightBold), GInk(), CGRectZero);
    t.textAlignment = NSTextAlignmentCenter; t.backgroundColor = GI(); t.layer.cornerRadius = 15; t.clipsToBounds = YES;
    t.frame = CGRectMake(self.sheet.bounds.size.width / 2 - 70, 84, 140, 30); t.alpha = 0; [self.sheet addSubview:t];
    [UIView animateWithDuration:0.2 animations:^{ t.alpha = 1; } completion:^(BOOL f) {
        [UIView animateWithDuration:0.3 delay:1.0 options:0 animations:^{ t.alpha = 0; } completion:^(BOOL f2) { [t removeFromSuperview]; }];
    }];
}
- (void)refreshHistory {
    HistLoad();
    NSString *q = [[(self.histSearch.text ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
    NSMutableArray *r = [NSMutableArray array];
    for (NSDictionary *e in gHist) if (!q.length || [[e[@"code"] lowercaseString] containsString:q]) [r addObject:e];
    self.histData = r;
    self.histCount.text = q.length ? [NSString stringWithFormat:@"Tìm thấy %lu / %lu code", (unsigned long)r.count, (unsigned long)gHist.count]
                                   : [NSString stringWithFormat:@"%lu code đã nhập · chạm để xem ảnh · vuốt trái để xóa", (unsigned long)gHist.count];
    [self.histTable reloadData];
}
- (void)histFilter { [self refreshHistory]; }
- (void)histClear {
    Tap(); if (!gHist.count) return;
    ConfirmPopup(@"Xóa lịch sử code", @"Xóa toàn bộ code đã nhập? Sau khi xóa, tool không còn nhận ra code trùng.", @"Xóa hết", ^{
        for (NSDictionary *e in gHist) ImgRemove(e[@"code"]);
        [gHist removeAllObjects]; HistSave(); [self refreshHistory];
    });
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; return YES; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.histData.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"h"];
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"h"];
        c.backgroundColor = UIColor.clearColor;
        c.textLabel.textColor = GI(); c.textLabel.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightBold]; c.textLabel.adjustsFontSizeToFitWidth = YES; c.textLabel.minimumScaleFactor = 0.6;
        c.detailTextLabel.textColor = GW(0.55); c.detailTextLabel.font = F(12, UIFontWeightRegular);
        UIView *sel = [UIView new]; sel.backgroundColor = GW(0.12); c.selectedBackgroundView = sel;
        UIImageView *ic = [[UIImageView alloc] initWithImage:Sym(@"doc.on.doc", 14)]; ic.tintColor = GW(0.7); c.accessoryView = ic;
    }
    static NSDateFormatter *df; if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm"; }
    NSDictionary *e = self.histData[ip.row];
    c.textLabel.text = e[@"code"];
    UIImage *th = [UIImage imageWithContentsOfFile:ThumbPath(e[@"code"])];
    c.imageView.image = th ?: Sym(@"qrcode", 26); c.imageView.tintColor = GW(0.6);
    c.imageView.layer.cornerRadius = 8; c.imageView.clipsToBounds = YES;
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@%@  ·  %@ lần  ·  Scene %@", [e[@"out"] boolValue] ? @"TẠO · " : @"", [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]]], e[@"n"], e[@"scene"]];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    Tap(); [t deselectRowAtIndexPath:ip animated:YES];
    ShowQRPreview(self.histData[ip.row]);
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    ImgRemove(self.histData[ip.row][@"code"]); [gHist removeObject:self.histData[ip.row]]; HistSave(); [self refreshHistory];
}
- (void)popupIcon:(NSString *)icon title:(NSString *)title big:(NSString *)big caption:(NSString *)cap lines:(NSArray *)lines {
    NSMutableArray *parts = [NSMutableArray array];
    if (big.length) [parts addObject:cap.length ? [NSString stringWithFormat:@"%@ %@", big, cap] : big];
    [parts addObjectsFromArray:lines ?: @[]];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:[parts componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleDefault handler:nil]];
    NDShowAlert(ac);
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
}
- (void)dismissPopup:(UIButton *)b {
    UIView *dim = b.superview.superview; Tap();
    [UIView animateWithDuration:0.22 animations:^{ dim.alpha = 0; } completion:^(BOOL f) { [dim removeFromSuperview]; }];
}
- (void)contactRowIn:(UIView *)card y:(CGFloat)y icon:(NSString *)icon caption:(NSString *)cap value:(NSString *)val {
    CGFloat w = card.bounds.size.width;
    [card addSubview:Lbl(cap, F(10.5, UIFontWeightHeavy), GW(0.5), CGRectMake(18, y + 6, w - 90, 14))];
    [card addSubview:Lbl(val, F(17, UIFontWeightBold), GI(), CGRectMake(18, y + 21, w - 90, 22))];
    UIButton *cp = [UIButton buttonWithType:UIButtonTypeSystem];
    cp.frame = CGRectMake(w - 62, y + 3, 44, 42); cp.backgroundColor = GW(0.1); cp.layer.cornerRadius = 14;
    cp.layer.borderWidth = 1; cp.layer.borderColor = GW(0.2).CGColor;
    [cp setTitle:@"Chép" forState:UIControlStateNormal]; [cp setTitleColor:GI() forState:UIControlStateNormal]; cp.titleLabel.font = F(12, UIFontWeightHeavy);
    cp.accessibilityValue = val;
    [cp addTarget:self action:@selector(copyTapped:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cp];
}
- (void)copyTapped:(UIButton *)b {
    Tap(); UIPasteboard.generalPasteboard.string = b.accessibilityValue;
    UILabel *t = Lbl(@"Đã sao chép", F(13, UIFontWeightBold), GInk(), CGRectZero);
    t.textAlignment = NSTextAlignmentCenter; t.backgroundColor = GI(); t.layer.cornerRadius = 15; t.clipsToBounds = YES;
    t.frame = CGRectMake(self.sheet.bounds.size.width / 2 - 60, 84, 120, 30); t.alpha = 0; [self.sheet addSubview:t];
    [UIView animateWithDuration:0.2 animations:^{ t.alpha = 1; } completion:^(BOOL f) {
        [UIView animateWithDuration:0.3 delay:1.0 options:0 animations:^{ t.alpha = 0; } completion:^(BOOL f2) { [t removeFromSuperview]; }];
    }];
}
- (void)doScan {
    Tap();
    [ScanClasses() writeToFile:LogPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
    UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:LogPath()]] applicationActivities:nil];
    a.popoverPresentationController.sourceView = self.sheet;
    [TopVC() presentViewController:a animated:YES completion:nil];
}
- (void)showLog { Tap(); ShowLogGlass(); }
@end


#pragma mark - Bulk QR orchestration
static void PresentPicker(NSInteger limit, int mode, BOOL ordered) {
    Class pc = NSClassFromString(@"PHPickerViewController"), cc = NSClassFromString(@"PHPickerConfiguration");
    if (!pc || !cc) { [[NDUI shared] popupIcon:@"exclamationmark" title:@"Cần iOS 14 trở lên" big:nil caption:nil lines:@[@"Bộ chọn nhiều ảnh chỉ có từ iOS 14."]]; return; }
    PHPickerConfiguration *cfg = [[cc alloc] init];
    cfg.filter = [PHPickerFilter imagesFilter]; cfg.selectionLimit = limit; gPickMode = mode;
    if (ordered) { SEL ss = NSSelectorFromString(@"setSelection:"); if ([cfg respondsToSelector:ss]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(cfg, ss, 1); }
    PHPickerViewController *p = [[pc alloc] initWithConfiguration:cfg];
    gPickQR = [NDPickQR new]; p.delegate = gPickQR;
    [TopVC() presentViewController:p animated:YES completion:nil];
}
static UIView *gProg; static UILabel *gProgLbl;
static UIView *gIntro;
static const BOOL kFastNoAnim = NO; // tắt animation của app trong lúc chạy hàng loạt để nhanh hơn
#pragma mark Màn che (ẩn màn chờ "Đang tạo Xem trước…" của app)
static UIView *gCover; static UILabel *gCoverSub; static UIView *gCoverFill;
static const CGFloat kCoverBarW = 200;
static void CoverFrac(CGFloat f) {
    if (!gCoverFill) return;
    CGRect r = gCoverFill.frame; r.size.width = kCoverBarW * MAX((CGFloat)0, MIN((CGFloat)1, f)); gCoverFill.frame = r;
}
static void CoverShow(BOOL on) {
    if (on) return; // đã bỏ màn che: để thấy app chạy thật
    if (!on) { [gCover removeFromSuperview]; gCover = nil; gCoverSub = nil; gCoverFill = nil; return; }
    UIWindow *w = KeyWindow(); if (!w || gCover) return;
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height, cy = H2 / 2 - 70;
    UIView *v = [[UIView alloc] initWithFrame:w.bounds]; v.userInteractionEnabled = YES;
    v.backgroundColor = [UIColor colorWithRed:1.0 green:0.90 blue:0.95 alpha:1];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    CAGradientLayer *bg = [CAGradientLayer layer]; bg.frame = w.bounds;
    bg.colors = @[(id)[UIColor colorWithRed:1.0 green:0.93 blue:0.97 alpha:1].CGColor, (id)[UIColor colorWithRed:0.99 green:0.78 blue:0.90 alpha:1].CGColor];
    [v.layer addSublayer:bg];
    UIImage *pk = PolkaImage();
    if (pk) { UIView *dots = [[UIView alloc] initWithFrame:w.bounds]; dots.backgroundColor = [UIColor colorWithPatternImage:pk]; dots.alpha = 0.5; dots.userInteractionEnabled = NO; [v addSubview:dots]; }
    // sao + tim nhỏ bay lên
    NSArray *em = @[@"✦", @"♥", @"✧", @"♡", @"★"];
    for (int i = 0; i < 9; i++) {
        UILabel *e = Lbl(em[i % em.count], F(14 + (i % 3) * 5, UIFontWeightHeavy), (i % 2) ? Pink() : [Plum() colorWithAlphaComponent:0.45], CGRectMake(20 + (W2 - 60) * (i / 9.0), H2 * 0.78, 28, 28));
        e.alpha = 0; [v addSubview:e];
        CABasicAnimation *up = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; up.fromValue = @0; up.toValue = @(-H2 * 0.7); up.duration = 5 + (i % 4); up.repeatCount = HUGE_VALF; up.beginTime = CACurrentMediaTime() + i * 0.6;
        CABasicAnimation *fd = [CABasicAnimation animationWithKeyPath:@"opacity"]; fd.fromValue = @0.9; fd.toValue = @0; fd.duration = up.duration; fd.repeatCount = HUGE_VALF; fd.beginTime = up.beginTime;
        [e.layer addAnimation:up forKey:@"u"]; [e.layer addAnimation:fd forKey:@"f"]; e.layer.opacity = 0;
    }
    UIView *mc = MascotView(120); mc.frame = CGRectMake(W2 / 2 - 60, cy - 60, 120, 120); [v addSubview:mc];
    CABasicAnimation *bo = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bo.fromValue = @0; bo.toValue = @(-16); bo.duration = 0.45; bo.autoreverses = YES; bo.repeatCount = HUGE_VALF;
    bo.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]; [mc.layer addAnimation:bo forKey:@"b"];
    CABasicAnimation *sq = [CABasicAnimation animationWithKeyPath:@"transform.scale.x"]; sq.fromValue = @1.0; sq.toValue = @1.06; sq.duration = 0.45; sq.autoreverses = YES; sq.repeatCount = HUGE_VALF; [mc.layer addAnimation:sq forKey:@"q"];
    UILabel *t = Lbl(@"Đang làm hàng loạt nè ♡", F(20, UIFontWeightHeavy), Plum(), CGRectMake(0, cy + 84, W2, 28)); t.textAlignment = NSTextAlignmentCenter; [v addSubview:t];
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake((W2 - kCoverBarW) / 2, cy + 128, kCoverBarW, 12)]; bar.backgroundColor = [UIColor colorWithWhite:1 alpha:0.85]; bar.layer.cornerRadius = 6; bar.layer.borderWidth = 2; bar.layer.borderColor = Pink().CGColor; bar.clipsToBounds = YES; [v addSubview:bar];
    UIView *fill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 12)]; fill.backgroundColor = Pink(); fill.layer.cornerRadius = 6; [bar addSubview:fill]; gCoverFill = fill;
    UILabel *sub = Lbl(@"", F(14, UIFontWeightSemibold), [Plum() colorWithAlphaComponent:0.8], CGRectMake(24, cy + 150, W2 - 48, 60)); sub.numberOfLines = 3; sub.textAlignment = NSTextAlignmentCenter; [v addSubview:sub]; gCoverSub = sub;
    UILabel *ft = Lbl(@"App đang được ẩn · tạo xong là tự lưu ✿", F(12, UIFontWeightMedium), [Plum() colorWithAlphaComponent:0.5], CGRectMake(0, H2 - w.safeAreaInsets.bottom - 40, W2, 16)); ft.textAlignment = NSTextAlignmentCenter; [v addSubview:ft];
    [w addSubview:v]; gCover = v;
}
static void SetProg(NSString *t) {
    UIWindow *w = KeyWindow(); if (!w) return;
    if (!t) { [gProg removeFromSuperview]; gProg = nil; gProgLbl = nil; return; }
    if (!gProg) {
        CGFloat top = w.safeAreaInsets.top + 8, cw = w.bounds.size.width - 32;
        gProg = [[UIView alloc] initWithFrame:CGRectMake(16, top, cw, 64)];
        gProg.backgroundColor = [UIColor colorWithRed:1 green:0.97 blue:0.985 alpha:0.96]; gProg.layer.cornerRadius = 26; gProg.layer.borderWidth = 1.5; gProg.layer.borderColor = [UIColor colorWithRed:1 green:0.74 blue:0.86 alpha:1].CGColor; gProg.layer.shadowColor = [UIColor colorWithRed:0.95 green:0.45 blue:0.68 alpha:1].CGColor; gProg.layer.shadowOpacity = 0.3; gProg.layer.shadowRadius = 10; gProg.layer.shadowOffset = CGSizeMake(0, 4);
        { UIView *am = NDMascot(46); am.frame = CGRectMake(10, 9, 46, 46); [gProg addSubview:am]; }
        gProgLbl = Lbl(@"", F(14, UIFontWeightBold), [UIColor colorWithRed:0.45 green:0.20 blue:0.34 alpha:1], CGRectMake(66, 10, cw - 66 - 100, 44)); gProgLbl.numberOfLines = 2; [gProg addSubview:gProgLbl];
        UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem]; x.frame = CGRectMake(cw - 92, 14, 76, 36); x.layer.cornerRadius = 18; x.backgroundColor = [UIColor colorWithRed:1 green:0.55 blue:0.74 alpha:1];
        [x setTitle:@"Dừng" forState:UIControlStateNormal]; [x setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; x.titleLabel.font = F(14, UIFontWeightHeavy);
        NDAdd(x, ^(UIAction *a) { BOOL wasArm = gArm; gBulkCancel = YES; gArm = NO; if (wasArm) SetProg(nil); });
        [gProg addSubview:x]; [w addSubview:gProg];
    }
    [w bringSubviewToFront:gProg]; gProgLbl.text = t;
    if (gCover) { [w insertSubview:gCover belowSubview:gProg]; gCoverSub.text = t; }
}
static UIViewController *FindWiz(void) {
    UIViewController *v = FindVC(NSClassFromString(@"MultiLayerWizEffectVC"), KeyWindow().rootViewController, 0);
    return (v && v.isViewLoaded && v.view.window) ? v : nil;
}
static int gGoRetry;
static void GoToScene(id rev, long long target, int guard, void (^done)(BOOL)) {
    long long cur = Num(rev, @"sceneIndex");
    if (cur == target) { done(YES); return; }
    if (guard > 150 || gBulkCancel) { done(NO); return; }
    SEL s = NSSelectorFromString(cur < target ? @"seekToNextScene" : @"seekToPreviousScene");
    if (![rev respondsToSelector:s]) { done(NO); return; }
    ((void (*)(id, SEL))objc_msgSend)(rev, s);
    WaitFor(^BOOL{ return Num(rev, @"sceneIndex") != cur; }, gGoRetry == 0 ? 0.9 : 2.5, ^(BOOL ok) {
        if (!ok) {
            // app chưa kịp nhận lệnh chuyển Scene (đang bận) -> thử lại vài lần trước khi bỏ cuộc
            if (gGoRetry < 8 && !gBulkCancel) { gGoRetry++; Log([NSString stringWithFormat:@"[scene] chưa chuyển được (Scene %lld -> %lld), thử lại lần %d", cur + 1, target + 1, gGoRetry]); After(0.06, ^{ GoToScene(rev, target, guard, done); }); return; }
            gGoRetry = 0; done(NO); return;
        }
        gGoRetry = 0;
        // nghỉ nhẹ sau mỗi bước: app hay bỏ lệnh chuyển Scene khi bị gửi dồn dập, và cần kịp nạp xong Scene mới
        After(0.06, ^{ GoToScene(rev, target, guard + 1, done); });
    });
}
static void OpenWiz(id rev, void (^done)(id wiz)) {
    ((void (*)(id, SEL))objc_msgSend)(rev, NSSelectorFromString(@"showMultiLayer"));
    WaitFor(^BOOL{ return FindWiz() != nil; }, 8.0, ^(BOOL ok) {
        if (!ok) { done(nil); return; }
        WaitFor(^BOOL{ UIViewController *w0 = FindWiz(); return w0 && FindEngine(w0) != nil; }, 0.6, ^(BOOL e) { After(0.03, ^{ done(FindWiz()); }); });
    });
}
static NSString *BtnTitle(UIButton *b) {
    NSString *t = [b titleForState:UIControlStateNormal];
    if (!t.length) t = b.currentAttributedTitle.string;
    if (!t.length) t = b.titleLabel.text;
    if (!t.length) t = b.accessibilityLabel;
    return [(t ?: @"") precomposedStringWithCanonicalMapping].lowercaseString;
}
static UIButton *FindBtn(UIView *v, NSString *key, BOOL exact, int d) {
    if (!v || d > 18) return nil;
    if ([v isKindOfClass:[UIButton class]] && !v.hidden && v.alpha > 0.1 && v.window && v.bounds.size.width > 0) {
        UIButton *b = (UIButton *)v; NSString *t = BtnTitle(b);
        if (t.length && b.enabled && (exact ? [t isEqualToString:key] : [t hasPrefix:key])) return b;
    }
    for (UIView *sv in v.subviews) { UIButton *r = FindBtn(sv, key, exact, d + 1); if (r) return r; }
    return nil;
}
static UIView *FindViewOfClass(UIView *v, Class c, int d) {
    if (!v || !c || d > 20) return nil;
    if ([v isKindOfClass:c]) return v;
    for (UIView *sv in v.subviews) { UIView *r = FindViewOfClass(sv, c, d + 1); if (r) return r; }
    return nil;
}
static void DumpUI(UIView *v, int d, NSMutableString *out) {
    if (!v || d > 14 || out.length > 1800) return;
    NSString *t = nil;
    if ([v isKindOfClass:[UIButton class]]) t = BtnTitle((UIButton *)v);
    else if ([v isKindOfClass:[UILabel class]]) t = ((UILabel *)v).text;
    else if ([v isKindOfClass:[UIToolbar class]]) { NSMutableArray *a = [NSMutableArray array]; for (UIBarButtonItem *b in ((UIToolbar *)v).items) [a addObject:b.title ?: @"-"]; t = [a componentsJoinedByString:@"|"]; }
    if (t.length || [v isKindOfClass:[UIControl class]]) [out appendFormat:@"  %@ \"%@\"\n", NSStringFromClass([v class]), t ?: @""];
    for (UIView *sv in v.subviews) DumpUI(sv, d + 1, out);
}
static BOOL TapBarItem(UIView *v, NSString *key, int d) {
    if (!v || d > 20) return NO;
    NSMutableArray *items = [NSMutableArray array];
    if ([v isKindOfClass:[UIToolbar class]]) [items addObjectsFromArray:((UIToolbar *)v).items ?: @[]];
    if ([v isKindOfClass:[UINavigationBar class]]) {
        UINavigationItem *ni = ((UINavigationBar *)v).topItem;
        [items addObjectsFromArray:ni.leftBarButtonItems ?: @[]]; [items addObjectsFromArray:ni.rightBarButtonItems ?: @[]];
    }
    for (UIBarButtonItem *b in items) {
        NSString *t = [(b.title ?: @"") precomposedStringWithCanonicalMapping].lowercaseString;
        if ([t hasPrefix:key] && b.enabled && b.action && b.target) { [UIApplication.sharedApplication sendAction:b.action to:b.target from:b forEvent:nil]; return YES; }
    }
    for (UIView *sv in v.subviews) if (TapBarItem(sv, key, d + 1)) return YES;
    return NO;
}
// save=YES: gọi hành động của nút "Tạo" (create), đợi app tạo Xem trước rồi tự bấm "Hoàn tất"
static void CloseWiz(id wiz, BOOL save, void (^done)(BOOL)) {
    if (save) {
        SEL cr = NSSelectorFromString(@"create");
        UIButton *tb = [wiz respondsToSelector:cr] ? nil : FindBtn(((UIViewController *)wiz).view, @"tạo", YES, 0);
        if ([wiz respondsToSelector:cr]) { Log(@"[bulk] gọi create (nút Tạo)"); ((void (*)(id, SEL))objc_msgSend)(wiz, cr); }
        else if (tb) { Log(@"[bulk] bấm nút Tạo"); [tb sendActionsForControlEvents:UIControlEventTouchUpInside]; }
        else { Log(@"[bulk] không có create/Tạo, gọi close"); ((void (*)(id, SEL))objc_msgSend)(wiz, NSSelectorFromString(@"close")); }
    } else if ([wiz respondsToSelector:NSSelectorFromString(@"cancel")]) ((void (*)(id, SEL))objc_msgSend)(wiz, NSSelectorFromString(@"cancel"));
    __block CFAbsoluteTime lastTap = 0; static BOOL dumped = NO;
    WaitFor(^BOOL{
        if (FindWiz() == nil) return YES;
        if (save && CFAbsoluteTimeGetCurrent() - lastTap > 0.3) {
            UIView *pp = FindViewOfClass(KeyWindow(), NSClassFromString(@"PreviewPlayer"), 0);
            if (pp && !dumped) { dumped = YES; NSMutableString *o = [NSMutableString string]; DumpUI(pp.superview ?: pp, 0, o); Log([NSString stringWithFormat:@"[bulk] màn xem trước:\n%@", o]); }
            UIButton *hb = FindBtn(KeyWindow(), @"hoàn", NO, 0);
            if (hb) { lastTap = CFAbsoluteTimeGetCurrent(); Log([NSString stringWithFormat:@"[bulk] bấm %@", BtnTitle(hb)]); [hb sendActionsForControlEvents:UIControlEventTouchUpInside]; }
            else if (pp && TapBarItem(KeyWindow(), @"hoàn", 0)) { lastTap = CFAbsoluteTimeGetCurrent(); Log(@"[bulk] bấm Hoàn (bar item)"); }
        }
        return NO;
    }, 90.0, ^(BOOL ok) { if (!ok) Log(@"[bulk] hết giờ chờ Hoàn tất"); After(0.03, ^{ done(ok); }); });
}
static void DismissPicker(void) {
    UIViewController *p = FindVC(NSClassFromString(@"Video_Star.AssetPickerNavigationController"), KeyWindow().rootViewController, 0);
    if (!p) { UIViewController *t = TopVC(); if ([NSStringFromClass([t class]) containsString:@"AssetPicker"]) p = t; }
    if (p) [p dismissViewControllerAnimated:NO completion:nil];
}
static void TryEntry(id mgr, NSArray *entries, NSUInteger idx, NSData *img, NSString *code, void (^done)(BOOL, NSString *)) {
    if (idx >= entries.count) { done(NO, @"không mở được bộ chọn QR của app"); return; }
    SEL e = NSSelectorFromString(entries[idx]);
    if (![mgr respondsToSelector:e]) { TryEntry(mgr, entries, idx + 1, img, code, done); return; }
    ((void (*)(id, SEL))objc_msgSend)(mgr, e);
    WaitFor(^BOOL{ return gPickedQR != nil; }, 1.5, ^(BOOL ok) {
        if (!ok) { TryEntry(mgr, entries, idx + 1, img, code, done); return; }
        After(0.03, ^{
            DismissPicker();
            const char *sg = BlockSig(gPickedQR);
            NSMethodSignature *ms = sg ? [NSMethodSignature signatureWithObjCTypes:sg] : nil;
            Log([NSString stringWithFormat:@"[bulk] pickedQR sig=%s args=%lu code=%@", sg ? sg : "?", (unsigned long)ms.numberOfArguments, code]);
            @try {
                if (ms.numberOfArguments == 3) { void (^b)(id, id) = gPickedQR; b(code, img); }
                else if (ms.numberOfArguments == 2) { void (^b)(id) = gPickedQR; b(img); }
                else { done(NO, [NSString stringWithFormat:@"chữ ký pickedQR lạ: %s", sg ? sg : "?"]); return; }
            } @catch (NSException *ex) {
                Log([NSString stringWithFormat:@"[bulk] pickedQR lỗi: %@", ex]); done(NO, @"pickedQR lỗi"); return;
            }
            WaitFor(^BOOL{ return gBulkDone; }, 12.0, ^(BOOL ok3) {
                DismissPicker();
                After(0.03, ^{ done(ok3, ok3 ? nil : @"app không nạp xong QR (ảnh có thể không phải QR Video Star)"); });
            });
        });
    });
}
static void ImportOneSlow(id wiz, NSData *img, NSString *code, void (^done)(BOOL ok, NSString *why)) {
    gBulkWiz = wiz; gBulkDone = NO; gPickedQR = nil; gLastImg = img; gLastImgCode = code;
    void (^go)(void) = ^{
        id mgr = gMgr;
        SEL dis = NSSelectorFromString(@"dismissImportExportChoicePopUp");
        if ([mgr respondsToSelector:dis]) ((void (*)(id, SEL))objc_msgSend)(mgr, dis);
        TryEntry(mgr, @[@"importQR", @"startQRImport"], 0, img, code, done);
    };
    id m = gMgr;
    if (m && Obj(m, @"delegate") == wiz) { go(); return; }
    ((void (*)(id, SEL))objc_msgSend)(wiz, NSSelectorFromString(@"importExportChoice"));
    WaitFor(^BOOL{ return gMgr != nil && Obj(gMgr, @"delegate") == wiz; }, 3.0, ^(BOOL ok) {
        if (!ok) { done(NO, @"không lấy được QRCodeManager"); return; }
        go();
    });
}

static void ImportOneRaw(id wiz, NSData *img, NSString *code, void (^done)(BOOL ok, NSString *why)) {
    NSData *cached = CacheGet(code);
    SEL impSel = NSSelectorFromString(@"importedData:code:");
    if (cached && o_imp && [wiz respondsToSelector:impSel]) {
        gBulkWiz = wiz; gBulkDone = NO; gPickedQR = nil; gLastImg = img; gLastImgCode = code;
        Log([NSString stringWithFormat:@"[bulk] dùng preset đã lưu (bỏ qua bộ chọn QR + tải mạng): %@", code]);
        gReplay = YES;
        @try { ((void (*)(id, SEL, id, id))objc_msgSend)(wiz, impSel, cached, code); }
        @catch (NSException *e) { Log([NSString stringWithFormat:@"[bulk] preset lỗi: %@", e]); }
        gReplay = NO;
        WaitFor(^BOOL{ return gBulkDone; }, 6.0, ^(BOOL ok) {
            if (ok) { After(0.02, ^{ done(YES, nil); }); return; }
            Log(@"[bulk] preset đã lưu không dùng được, quay về cách thường");
            CacheDrop(code); gBulkDone = NO;
            ImportOneSlow(wiz, img, code, done);
        });
        return;
    }
    ImportOneSlow(wiz, img, code, done);
}

// Chống nhập sai: nếu app nạp một code khác với code đang cần thì huỷ Scene đó (không lưu) và báo lỗi, thay vì lưu nhầm
static NSString *NDNormCode(NSString *c) { return [[c stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString]; }
static void ImportOne(id wiz, NSData *img, NSString *code, void (^done)(BOOL ok, NSString *why)) {
    gImpCode = nil;
    ImportOneRaw(wiz, img, code, ^(BOOL ok, NSString *why) {
        NSString *got = gImpCode; gImpCode = nil;
        if (ok && got.length && code.length) {
            NSString *a = NDNormCode(got), *b = NDNormCode(code);
            if (![a isEqualToString:b] && ![a containsString:b] && ![b containsString:a]) {
                Log([NSString stringWithFormat:@"[bulk] app nạp nhầm code: cần %@ nhưng nhận %@ -> huỷ Scene này", code, got]);
                done(NO, [NSString stringWithFormat:@"app nạp nhầm code (%@ thay vì %@)", got, code]); return;
            }
        }
        done(ok, why);
    });
}

static NSMutableArray *gDetectLines;
static BOOL NDIsTextLayer(id L) {
    @try {
        if (Bool(L, @"is3DLayer") || Bool(L, @"isNullLayer")) return NO;
        id n = Obj(L, @"animatedTextEffectNameForThisLayer");
        if ([n isKindOfClass:[NSString class]]) { NSString *nn = [[(NSString *)n stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
            if (nn.length && ![nn isEqualToString:@"none"] && ![nn isEqualToString:@"off"] && ![nn isEqualToString:@"(null)"] && ![nn isEqualToString:@"no effect"]) return YES; }
    } @catch (NSException *e) {}
    return NO;
}
static NSString *NDDetect(id wiz) {
    @try {
        id eng = FindEngine(wiz); if (!eng) return @"";
        Ivar iv = class_getInstanceVariable([eng class], "layers");
        NSArray *layers = iv ? [(NSArray *)object_getIvar(eng, iv) copy] : nil;
        NSMutableArray *tx = [NSMutableArray array], *d3 = [NSMutableArray array];
        for (id L in layers) {
            if (![L respondsToSelector:NSSelectorFromString(@"layerNum")]) continue;
            long long ln = Num(L, @"layerNum") + 1;
            if (Bool(L, @"is3DLayer")) [d3 addObject:@(ln)]; else if (NDIsTextLayer(L)) [tx addObject:@(ln)];
            Log([NSString stringWithFormat:@"[detect] layer=%lld type=%d 3d=%d text=%d", ln, (int)Num(L, @"layerType"), (int)Bool(L, @"is3DLayer"), (int)NDIsTextLayer(L)]);
        }
        NSMutableArray *parts = [NSMutableArray array];
        if (tx.count) [parts addObject:[@"Văn bản: lớp " stringByAppendingString:[[tx valueForKey:@"stringValue"] componentsJoinedByString:@", "]]];
        if (d3.count) [parts addObject:[@"3D: lớp " stringByAppendingString:[[d3 valueForKey:@"stringValue"] componentsJoinedByString:@", "]]];
        return [parts componentsJoinedByString:@" · "];
    } @catch (NSException *e) { return @""; }
}
static void NDDetectNote(id wiz, long long scene) {
    NSString *d = NDDetect(wiz); if (!d.length) return;
    if (!gDetectLines) gDetectLines = [NSMutableArray array];
    [gDetectLines addObject:[NSString stringWithFormat:@"Scene %lld · %@", scene, d]];
}
static void SinglePicked(NSArray *imgs) {
    NSData *img = imgs.firstObject; UIViewController *wiz = FindWiz();
    if (!img || !wiz) return;
    NSString *code = ReadCode(img);
    if (!code) { QuickToast(@"Không đọc được code trong ảnh này"); return; }
    Log([NSString stringWithFormat:@"[code] nhập ảnh QR vào Scene hiện tại: %@", code]);
    gBulk = YES; gBulkCancel = NO; AlertWatch(YES);
    ImportOne(wiz, img, code, ^(BOOL ok, NSString *why) {
        gBulk = NO; AlertWatch(NO); gBulkWiz = nil;
        if (ok) { QuickToast(@"Đã nhập code vào Scene"); After(0.35, ^{ NSString *d = NDDetect(wiz); if (d.length) QuickToast(d); }); }
        else { Log([NSString stringWithFormat:@"[code] lỗi: %@", why]); QuickToast([@"Nhập chưa được: " stringByAppendingString:why ?: @""]); }
    });
}

@interface NDBulk : NSObject
@property (nonatomic, strong) NSArray *imgs, *codes;
@property (nonatomic, strong) id rev;
@property (nonatomic, assign) long long st, n; @property (nonatomic, assign) BOOL same;
@property (nonatomic, assign) CFAbsoluteTime t0;
@property (nonatomic, strong) NSMutableArray *okList, *failList, *mediaOK, *outList, *outCodes;
@property (nonatomic, strong) NSArray *media;
@property (nonatomic, assign) BOOL appPick, capturing;
@end
@implementation NDBulk
@end

static NSTimer *gAlertTimer;
// Tự bấm bỏ qua các hộp thông báo (UIAlertController) của app trong lúc chạy hàng loạt
static void AutoAlert(void) {
    if (gCapturing) return;
    UIViewController *t = TopVC();
    if (![t isKindOfClass:[UIAlertController class]]) return;
    UIAlertController *ac = (UIAlertController *)t;
    if ([ac.title isEqualToString:@"Nhật ký Huy Pham Tool"] || [ac.title isEqualToString:@"Huy Pham Tool"] || [ac.title isEqualToString:@"Thư viện"] || [ac.title isEqualToString:@"Thư viện nền"]) return;
    NSArray *prefer = @[@"bỏ qua", @"để sau", @"không", @"đóng", @"ok", @"đồng ý", @"tiếp tục", @"skip", @"later", @"dismiss", @"close", @"continue", @"no"];
    UIAlertAction *pick = nil;
    for (NSString *k in prefer) {
        for (UIAlertAction *a in ac.actions) {
            NSString *tt = [(a.title ?: @"") precomposedStringWithCanonicalMapping].lowercaseString;
            if (a.style != UIAlertActionStyleDestructive && a.enabled && [tt hasPrefix:k]) { pick = a; break; }
        }
        if (pick) break;
    }
    if (!pick) for (UIAlertAction *a in ac.actions) if (a.style == UIAlertActionStyleCancel) { pick = a; break; }
    if (!pick) for (UIAlertAction *a in ac.actions) if (a.style != UIAlertActionStyleDestructive) { pick = a; break; }
    Log([NSString stringWithFormat:@"[bulk] tự bỏ qua thông báo \"%@\" | %@ -> %@", ac.title, ac.message, pick.title]);
    if (!pick) return;
    void (^h)(UIAlertAction *) = nil; @try { h = [pick valueForKey:@"handler"]; } @catch (NSException *e) {}
    [ac dismissViewControllerAnimated:NO completion:^{ if (h) h(pick); }];
}
static BOOL InOurUI(UIView *v) {
    for (UIView *x = v; x; x = x.superview) { if (x.tag == 0x4E50 || x == gIntro || x == gCover || x == gProg || x == [NDUI shared].overlay || x == [NDUI shared].fab) return YES; }
    return NO;
}
static void LogNotices(UIView *v, int d, NSMutableSet *seen) {
    if (!v || d > 16 || v.hidden || v.alpha < 0.1 || InOurUI(v)) return;
    if ([v isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)v).text;
        if (t.length >= 12 && ![seen containsObject:t] && seen.count < 60) { [seen addObject:t]; Log([NSString stringWithFormat:@"[notice] \"%@\" (trong %@)", t, NSStringFromClass([v.superview class])]); }
    }
    for (UIView *sv in v.subviews) LogNotices(sv, d + 1, seen);
}
static void AutoPopup(void) {
    if (gCapturing) return;
    static CFAbsoluteTime last = 0; static NSMutableSet *seen;
    if (!seen) seen = [NSMutableSet set];
    UIWindow *w = KeyWindow(); if (!w) return;
    LogNotices(w, 0, seen);
    if (CFAbsoluteTimeGetCurrent() - last < 0.5) return;
    for (NSString *k in @[@"đã hiểu", @"hiểu rồi", @"bỏ qua", @"không, cảm ơn", @"không cảm ơn", @"để sau", @"đóng", @"ok", @"got it", @"no thanks", @"maybe later", @"later", @"dismiss", @"close"]) {
        UIButton *b = FindBtn(w, k, YES, 0);
        if (b && !InOurUI(b)) { last = CFAbsoluteTimeGetCurrent(); Log([NSString stringWithFormat:@"[bulk] tự bấm \"%@\" trên popup", k]); [b sendActionsForControlEvents:UIControlEventTouchUpInside]; return; }
    }
}
static void AlertWatch(BOOL on) {
    [gAlertTimer invalidate]; gAlertTimer = nil;
    if (on) gAlertTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *tm) { if (!gBulk) { [tm invalidate]; return; } if (gPause3D) return; AutoAlert(); AutoPopup(); }];
}
static BOOL gAppPick; static NSInteger gArmSession;
static void BulkFinish(NDBulk *c, NSString *abortWhy);
#define BulkFinishFwd BulkFinish
static void OpenAppPicker(id wiz) {
    SEL pn = NSSelectorFromString(@"pickNewContent"), sp = NSSelectorFromString(@"showPhotoPicker");
    // mở thẳng bộ chọn Ảnh (Photos) của app, bỏ qua menu chọn loại layer
    gVidAsset = nil;
    if (o_vid && [wiz respondsToSelector:pn]) { Log(@"[replace] mở bảng thay nội dung của app (ảnh hoặc video)"); ((void (*)(id, SEL))objc_msgSend)(wiz, pn); }
    else if ([wiz respondsToSelector:sp]) { Log(@"[replace] mở showPhotoPicker (chọn ảnh từ Photos)"); ((void (*)(id, SEL))objc_msgSend)(wiz, sp); }
    else if ([wiz respondsToSelector:pn]) { Log(@"[replace] không có showPhotoPicker, mở pickNewContent"); ((void (*)(id, SEL))objc_msgSend)(wiz, pn); }
}
static void ApplyPins(id eng, NSArray *pins, void (^fin)(void)) {
    SEL setSel = NSSelectorFromString(@"setupImage:layerNum:layerType:clearMask:");
    Ivar iv = class_getInstanceVariable([eng class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(eng, iv) copy] : nil;
    if (!o_setup) { Log(@"[pin] chưa hook setupImage"); fin(); return; }
    NDPace(pins.count, 0.03, ^(NSUInteger k) {
        NSDictionary *p = pins[k]; unsigned long long ln = (unsigned long long)MAX(1, [p[@"layer"] intValue]) - 1; int ty = 1; BOOL found = NO;
        for (id L in layers) if (Classify(L) >= 0 && (unsigned long long)Num(L, @"layerNum") == ln) { ty = (int)Num(L, @"layerType"); found = YES; break; }
        if (!found) { Log([NSString stringWithFormat:@"[pin] không có layer %llu", ln + 1]); return; }
        for (id L in layers) if (Classify(L) == 0 && (unsigned long long)Num(L, @"layerNum") == ln) { Log([NSString stringWithFormat:@"[pin] layer %llu rỗng -> không nhập ảnh", ln + 1]); return; }
        @try { NSArray *ims = p[@"imgs"]; NSUInteger pick = 0;
            if (ims.count > 1) {   // nhiều ảnh: chọn ngẫu nhiên, không trùng ảnh lần trước của layer này
                if (!gPinLast) gPinLast = [NSMutableDictionary dictionary];
                NSNumber *last = gPinLast[p[@"key"]]; pick = arc4random_uniform((uint32_t)ims.count);
                if (last && pick == last.unsignedIntegerValue) pick = (pick + 1) % ims.count;
                gPinLast[p[@"key"]] = @(pick);
            }
            ((SetupFn)o_setup)(eng, setSel, ims[pick], ln, ty, NO); Log([NSString stringWithFormat:@"[pin] layer %llu (%@) type=%d đã thay ảnh riêng", ln + 1, p[@"kind"], ty]); }
        @catch (NSException *e) { Log([NSString stringWithFormat:@"[pin] layer %llu lỗi: %@", ln + 1, e]); }
    }, ^{ NDRefreshPreview(); fin(); });
}
static void PostImport(NDBulk *c, long long i, long long scene, id wiz, void (^done)(void)) {
    if (gBulkCancel) { done(); return; }
    NSArray *pins = (gPinMap && i >= 0 && i < (long long)c.codes.count) ? gPinMap[c.codes[i]] : nil;
    if (pins.count) {
        NSMutableSet *sk = [NSMutableSet set]; for (NSDictionary *p in pins) [sk addObject:p[@"layer"]];
        gPinSkip = sk;
        void (^orig)(void) = done;
        done = ^{
            id eng = FindEngine(wiz);
            if (eng && !gBulkCancel) After(0.05, ^{ ApplyPins(eng, pins, ^{ gPinSkip = nil; orig(); }); });
            else { gPinSkip = nil; orig(); }
        };
    }
    if (c.appPick && !c.media.count && !c.capturing && gSetupHooked) {
        // Scene đầu: hiện bảng chọn ảnh của app, người dùng chọn 1 lần, tool dùng ảnh đó cho mọi Scene
        c.capturing = YES; gCapturing = YES; NSInteger sess = ++gArmSession;
        CoverShow(NO); SetProg(nil); [UIView setAnimationsEnabled:YES];
        QuickToast(@"Chọn ảnh ở bảng của app, tool dùng cho mọi Scene");
        gArm = YES; gFilling = NO;
        gCapCB = ^(UIImage *img) {
            gCapturing = NO; c.media = @[img ?: [UIImage new]]; [c.mediaOK addObject:@(scene + 1)];
            Log([NSString stringWithFormat:@"[bulk] đã chọn ảnh từ bảng app (scene %lld)", scene + 1]);
            CoverShow(YES); CoverFrac((CGFloat)i / (CGFloat)MAX(c.n, (long long)1)); if (kFastNoAnim) [UIView setAnimationsEnabled:NO];
            After(0.06, ^{ done(); });
        };
        OpenAppPicker(wiz);
        __block CFAbsoluteTime goneAt = 0;
        WaitFor(^BOOL{
            if (!gCapCB || gBulkCancel || sess != gArmSession) return YES;
            if (FindWiz()) { goneAt = 0; return NO; }
            if (!goneAt) goneAt = CFAbsoluteTimeGetCurrent();
            return CFAbsoluteTimeGetCurrent() - goneAt > 2.5; // người dùng bấm Hủy, đóng Multi-Layer
        }, 900.0, ^(BOOL ok) {
            if (gCapCB) { // chưa chọn ảnh mà đóng bảng / hết giờ: dừng hẳn, không chạy tiếp
                gCapCB = nil; gArm = NO; gCapturing = NO; gBulkCancel = YES;
                Log(@"[bulk] chưa chọn ảnh nên dừng");
                BulkFinishFwd(c, @"Chưa chọn ảnh nên đã dừng. Bắt buộc chọn ảnh xong mới chạy.");
            }
        });
        return;
    }
    if (c.media.count && gVidAsset && o_vid) {
        id eng = FindEngine(wiz);
        if (eng) {
            SetProg([NSString stringWithFormat:@"Phân cảnh %lld: đang thay video vào các layer…", scene + 1]);
            // chờ engine nạp xong các layer của preset rồi mới thay, thay quá sớm làm hình bị lỗi
            After(0.07, ^{
                FillVideoAsync(eng, gVidAsset, ULLONG_MAX, gVidVol, gVidMulti, 0.008, ^(NSDictionary *r) {
                    Log([NSString stringWithFormat:@"[bulk] thay video scene %lld: %@", scene + 1, r]);
                    if ([r[@"done"] count]) [c.mediaOK addObject:@(scene + 1)]; else [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không có layer để thay video", scene + 1]];
                    After(0.05, ^{ done(); });
                });
            });
        } else { [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không tìm thấy engine", scene + 1]]; done(); }
        return;
    }
    if (c.media.count) {
        UIImage *im = c.media[(NSUInteger)i % c.media.count];
        id eng = FindEngine(wiz);
        if (im && eng) {
            SetProg([NSString stringWithFormat:@"Phân cảnh %lld: đang thay ảnh vào các layer…", scene + 1]);
            FillLayersAsync(eng, im, ULLONG_MAX, 0, NO, 0.008, ^(NSDictionary *r) {
                Log([NSString stringWithFormat:@"[bulk] thay ảnh scene %lld: %@", scene + 1, r]);
                if ([r[@"done"] count]) [c.mediaOK addObject:@(scene + 1)];
                else [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không có layer ảnh để thay", scene + 1]];
                done();
            });
            return;
        } else [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không thay được ảnh (%@)", scene + 1, im ? @"không tìm thấy engine" : @"ảnh lỗi"]];
    }
    done();
}
static void BulkFinish(NDBulk *c, NSString *abortWhy) {
    if (gHaptic) { UINotificationFeedbackGenerator *hg = [UINotificationFeedbackGenerator new]; [hg notificationOccurred:UINotificationFeedbackTypeSuccess]; }
    gCapturing = NO; gCapCB = nil; gBulk = NO; gPinMap = nil; gPinSkip = nil; gMediaSet = nil; AlertWatch(NO); gBulkWiz = nil; gBulkDone = NO; gExporting = NO; SetProg(nil); CoverFrac(1);
    { UIViewController *lw = FindWiz(); SEL cs = NSSelectorFromString(@"cancel"); if (lw && abortWhy && [lw respondsToSelector:cs]) ((void (*)(id, SEL))objc_msgSend)(lw, cs); }
    NSMutableArray *lines = [NSMutableArray array];
    if (gDetectLines.count) { for (NSString *dl in gDetectLines) [lines addObject:dl]; [gDetectLines removeAllObjects]; }
    if (c.okList.count) [lines addObject:[@"Đã nhập + bấm Tạo: Scene " stringByAppendingString:[[c.okList valueForKey:@"stringValue"] componentsJoinedByString:@" · "]]];
    if (c.mediaOK.count) [lines addObject:[@"Đã thay ảnh: Scene " stringByAppendingString:[[c.mediaOK valueForKey:@"stringValue"] componentsJoinedByString:@" · "]]];
    for (NSString *f in c.failList) [lines addObject:f];
    if (abortWhy) [lines addObject:abortWhy];
    [lines addObject:[NSString stringWithFormat:@"Hoàn tất trong %.1f giây", CFAbsoluteTimeGetCurrent() - c.t0]];
    BOOL any = c.okList.count > 0;
    After(0.25, ^{ CoverShow(NO); });
    [UIView setAnimationsEnabled:YES];
    [[NDUI shared] popupIcon:any ? @"checkmark" : @"exclamationmark"
                       title:any ? @"Đã xong" : @"Chưa nhập được QR"
                         big:any ? [NSString stringWithFormat:@"%lu", (unsigned long)c.okList.count] : nil
                     caption:any ? @"Scene đã tạo" : nil lines:lines];
}
static int gMemWait;
@interface NDPBtn : UIButton @property (nonatomic, copy) void (^act)(void); @end
@implementation NDPBtn
- (void)fire { if (self.act) self.act(); }
@end
static NSArray *ND3DLayers(id wiz) {
    NSMutableArray *r = [NSMutableArray array];
    @try {
        id eng = FindEngine(wiz); if (!eng) return r;
        Ivar iv = class_getInstanceVariable([eng class], "layers");
        for (id L in (iv ? [(NSArray *)object_getIvar(eng, iv) copy] : @[])) {
            if (![L respondsToSelector:NSSelectorFromString(@"layerNum")]) continue;
            if (Bool(L, @"is3DLayer")) [r addObject:@((unsigned long long)Num(L, @"layerNum"))];
        }
    } @catch (NSException *e) {}
    return r;
}
// Gặp lớp 3D: dừng, chọn/nháy layer 3D, hiện thanh nhỏ ở trên cùng, chờ bạn nhập 3D xong bấm Tiếp tục
static void NDPause3D(NSArray *l3, long long scene, id wiz, void (^resume)(void)) {
    UIWindow *w = KeyWindow(); if (!w) { resume(); return; }
    gPause3D = YES;
    SetProg(nil);
    SEL sl = NSSelectorFromString(@"selectLayerNum:flash:");
    @try { if ([wiz respondsToSelector:sl]) ((void (*)(id, SEL, unsigned long long, BOOL))objc_msgSend)(wiz, sl, [l3.firstObject unsignedLongLongValue], YES); } @catch (NSException *e) {}
    NSMutableArray *nums = [NSMutableArray array]; for (NSNumber *n in l3) [nums addObject:@(n.unsignedLongLongValue + 1)];
    NSString *ls = [nums componentsJoinedByString:@", "];
    Log([NSString stringWithFormat:@"[3d] Scene %lld có lớp 3D: layer %@ -> tạm dừng chờ người dùng", scene + 1, ls]);
    CGFloat bw = MIN(w.bounds.size.width - 28, 420), bh = 128;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - bw) / 2, w.safeAreaInsets.top + 8, bw, bh)];
    bar.backgroundColor = [UIColor colorWithWhite:0.03 alpha:0.97]; bar.layer.cornerRadius = 30; bar.layer.borderWidth = 1.5; bar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor;
    bar.layer.shadowColor = UIColor.whiteColor.CGColor; bar.layer.shadowOpacity = 0.15; bar.layer.shadowRadius = 18; bar.layer.shadowOffset = CGSizeZero;
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(18, 12, bw - 36, 24)]; t.text = [NSString stringWithFormat:@"Scene %lld có lớp 3D (layer %@)", scene + 1, ls];
    t.font = [UIFont fontWithName:@"MarkerFelt-Wide" size:18] ?: [UIFont systemFontOfSize:18 weight:UIFontWeightHeavy]; t.textColor = UIColor.whiteColor; t.textAlignment = NSTextAlignmentCenter; t.adjustsFontSizeToFitWidth = YES; t.minimumScaleFactor = 0.7; [bar addSubview:t];
    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(18, 38, bw - 36, 18)]; sub.text = @"Nhập 3D cho layer đang nháy, xong bấm Tiếp tục";
    sub.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium]; sub.textColor = [UIColor colorWithWhite:1 alpha:0.6]; sub.textAlignment = NSTextAlignmentCenter; [bar addSubview:sub];
    __block BOOL fin = NO;
    void (^end)(BOOL) = ^(BOOL cont) {
        if (fin) return; fin = YES; gPause3D = NO; [bar removeFromSuperview];
        if (!cont) gBulkCancel = YES;
        After(0.2, resume);
    };
    CGFloat bwid = (bw - 36 - 10) / 2;
    NDPBtn *go = [NDPBtn buttonWithType:UIButtonTypeCustom]; go.frame = CGRectMake(18, 68, bwid * 1.35, 44); go.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1]; go.layer.cornerRadius = 22;
    [go setTitle:@"Tiếp tục" forState:UIControlStateNormal]; [go setTitleColor:UIColor.blackColor forState:UIControlStateNormal]; go.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    go.act = ^{ end(YES); }; [go addTarget:go action:@selector(fire) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:go];
    NDPBtn *st = [NDPBtn buttonWithType:UIButtonTypeCustom]; st.frame = CGRectMake(18 + bwid * 1.35 + 10, 68, bw - 36 - bwid * 1.35 - 10, 44); st.backgroundColor = [UIColor colorWithWhite:0.1 alpha:1]; st.layer.cornerRadius = 22; st.layer.borderWidth = 1.2; st.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.5].CGColor;
    [st setTitle:@"Dừng" forState:UIControlStateNormal]; [st setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; st.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    st.act = ^{ end(NO); }; [st addTarget:st action:@selector(fire) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:st];
    bar.alpha = 0; bar.transform = CGAffineTransformMakeTranslation(0, -20); [w addSubview:bar];
    [UIView animateWithDuration:0.3 animations:^{ bar.alpha = 1; bar.transform = CGAffineTransformIdentity; }];
}
static int gOrderFix;
static void BulkStep(NDBulk *c, long long i) {
    if (i >= c.n) { BulkFinish(c, nil); return; }
    if (gBulkCancel) { BulkFinish(c, @"Đã dừng theo yêu cầu."); return; }
    // giữ bộ nhớ: nếu iOS sắp hết RAM cho app thì nghỉ vài giây cho app giải phóng, tránh bị hệ thống tắt app
    { size_t avail = os_proc_available_memory(); double mb = avail / 1048576.0;
      Log([NSString stringWithFormat:@"[mem] scene %lld/%lld: còn %.0f MB trước khi iOS tắt app", i + 1, c.n, mb]);
      if (avail > 0 && mb < 450 && gMemWait < 8) {
          gMemWait++; SetProg([NSString stringWithFormat:@"Bộ nhớ gần đầy (còn %.0f MB)\nnghỉ vài giây để app giải phóng…", mb]);
          [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidReceiveMemoryWarningNotification object:UIApplication.sharedApplication];
          After(3.0, ^{ BulkStep(c, i); }); return;
      }
      if (avail > 0 && mb < 200) { BulkFinish(c, [NSString stringWithFormat:@"Dừng ở Scene %lld vì bộ nhớ gần cạn (%.0f MB), tránh văng app. Mở lại app rồi chạy tiếp từ Scene này.", i + 1, mb]); return; }
      gMemWait = 0; }
    long long scene = c.same ? c.st : c.st + i;
    CoverFrac((CGFloat)i / (CGFloat)MAX(c.n, (long long)1));
    SetProg(c.same ? [NSString stringWithFormat:@"Nhiều code · 1 Scene\nCode %lld/%lld → phân cảnh %lld", i + 1, c.n, scene + 1] : [NSString stringWithFormat:@"Nhập QR hàng loạt (%lu ảnh)\nĐang nạp ảnh %lld/%lld → phân cảnh %lld", (unsigned long)c.imgs.count, i + 1, c.n, scene + 1]);
    GoToScene(c.rev, scene, 0, ^(BOOL a) {
        if (!a) { BulkFinish(c, [NSString stringWithFormat:@"Không chuyển được tới Scene %lld.", scene + 1]); return; }
        OpenWiz(c.rev, ^(id wiz) {
            if (!wiz) { BulkFinish(c, [NSString stringWithFormat:@"Không mở được Multi-Layer của Scene %lld.", scene + 1]); return; }
            // chống nhập sai Scene: Multi-Layer phải đang mở đúng Scene cần nhập, nếu lệch thì đóng và chuyển lại
            if (Num(c.rev, @"sceneIndex") != scene && !gBulkCancel) {
                if (gOrderFix < 4) {
                    gOrderFix++; Log([NSString stringWithFormat:@"[scene] lệch Scene (đang %lld, cần %lld) -> chuyển lại lần %d", Num(c.rev, @"sceneIndex") + 1, scene + 1, gOrderFix]);
                    CloseWiz(wiz, NO, ^(BOOL closed) { After(0.1, ^{ BulkStep(c, i); }); });
                    return;
                }
                // vẫn lệch sau 4 lần: bỏ qua code này, tuyệt đối không nhập vào sai Scene
                gOrderFix = 0; Log([NSString stringWithFormat:@"[scene] không vào được Scene %lld -> bỏ qua code này", scene + 1]);
                [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không chuyển đúng Scene, đã bỏ qua để khỏi nhập sai", scene + 1]];
                CloseWiz(wiz, NO, ^(BOOL closed) { After(0.1, ^{ BulkStep(c, i + 1); }); });
                return;
            }
            gOrderFix = 0;
            ImportOne(wiz, c.imgs[i], c.codes[i], ^(BOOL ok, NSString *why) {
                void (^finishScene)(void) = ^{
                    if (ok) SetProg([NSString stringWithFormat:@"Phân cảnh %lld: đang tạo · tự lưu khi xong (%lld/%lld)", scene + 1, i + 1, c.n]);
                    CloseWiz(wiz, ok, ^(BOOL closed) {
                        if (!closed) { BulkFinish(c, [NSString stringWithFormat:@"Không đóng được Multi-Layer ở Scene %lld.", scene + 1]); return; }
                        BulkStep(c, i + 1);
                    });
                };
                if (ok) { [c.okList addObject:@(scene + 1)]; NDDetectNote(wiz, scene + 1); PostImport(c, i, scene, wiz, ^{ NSArray *l3 = ND3DLayers(wiz); if (l3.count && !gBulkCancel && !NDSkip3D()) NDPause3D(l3, scene, wiz, finishScene); else { if (l3.count) Log(@"[3d] có lớp 3D -> né, không dừng"); finishScene(); } }); }
                else {
                    [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: %@", scene + 1, why]];
                    Log([NSString stringWithFormat:@"[bulk] scene %lld lỗi: %@", scene + 1, why]);
                    finishScene();
                }
            });
        });
    });
}
static void BulkRun(NSArray *imgs, NSArray *codes, NSArray *media) {
    NDUI *ui = [NDUI shared];
    if (gBulk) { [ui popupIcon:@"exclamationmark" title:@"Đang nhập QR" big:nil caption:nil lines:@[@"Đợi lượt hiện tại xong hoặc bấm Dừng."]]; return; }
    UIViewController *rev = FindVC(NSClassFromString(@"VideoReviewEditVC"), KeyWindow().rootViewController, 0);
    if (!rev || FindWiz()) { [ui popupIcon:@"exclamationmark" title:@"Chưa mở màn Hợp nhất" big:nil caption:nil lines:@[@"Hãy mở màn chỉnh Scene của Video Star rồi thử lại."]]; return; }
    if (!imgs.count) { [ui popupIcon:@"exclamationmark" title:@"Không đọc được ảnh QR" big:nil caption:nil lines:@[@"Hãy chọn lại ảnh QR."]]; return; }
    unsigned long long st = IvarU64(rev, "startScene"), ls = IvarU64(rev, "lastScene");
    long long cur = Num(rev, @"sceneIndex");
    if (st == ULLONG_MAX || ls == ULLONG_MAX || ls < st || ls - st > 400) { st = (unsigned long long)cur; ls = st + imgs.count - 1; Log(@"[bulk] không đọc được khoảng Hợp nhất, dùng Scene hiện tại làm đầu"); }
    long long n = MIN((long long)imgs.count, (long long)(ls - st + 1));
    gOrderFix = 0; BOOL chain = gChain; gChain = NO;
    if (chain) { st = (unsigned long long)MAX(cur, (long long)0); n = (long long)imgs.count; Log([NSString stringWithFormat:@"[chain] %lld code lần lượt vào Scene %llu", n, st + 1]); }
    Log([NSString stringWithFormat:@"[bulk] range=%llu..%llu ảnh=%lu => %lld scene", st, ls, (unsigned long)imgs.count, n]);
    Ivar mp = class_getInstanceVariable([rev class], "mergePanel");
    id panel = mp ? object_getIvar(rev, mp) : nil;
    if (panel && [rev respondsToSelector:NSSelectorFromString(@"closeMergePanel")]) ((void (*)(id, SEL))objc_msgSend)(rev, NSSelectorFromString(@"closeMergePanel"));
    gBulk = YES; gBulkCancel = NO; AlertWatch(YES);
    CoverShow(YES); CoverFrac(0); if (kFastNoAnim) [UIView setAnimationsEnabled:NO];
    NDBulk *c = [NDBulk new];
    c.appPick = gAppPick && !media.count; gAppPick = NO;
    c.same = chain; c.imgs = imgs; c.codes = codes; c.rev = rev; c.st = (long long)st; c.n = n; c.t0 = CFAbsoluteTimeGetCurrent();
    c.okList = [NSMutableArray array]; c.failList = [NSMutableArray array]; c.mediaOK = [NSMutableArray array]; c.outList = [NSMutableArray array]; c.outCodes = [NSMutableArray array];
    { NSMutableArray *um = [NSMutableArray array]; for (NSData *d in media) { UIImage *u = NormImage(d, 2160); if (u) [um addObject:u]; } c.media = um; }
    BulkStep(c, 0);
}
static NSString *PinPath(NSString *file);
static void LibSave(void);
static NSArray *LibMediaFiles(NSDictionary *set) { id f = set[@"media"]; return [f isKindOfClass:[NSArray class]] ? f : @[]; }
static NSArray *LibMediaDatas(NSDictionary *set) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSString *f in LibMediaFiles(set)) { NSData *d = [NSData dataWithContentsOfFile:PinPath(f)]; if (d.length) [r addObject:d]; }
    return r;
}
static void LibMediaClear(NSMutableDictionary *set) {
    for (NSString *f in LibMediaFiles(set)) [[NSFileManager defaultManager] removeItemAtPath:PinPath(f) error:nil];
    [set removeObjectForKey:@"media"]; LibSave();
}
static NSUInteger LibMediaSave(NSMutableDictionary *set, NSArray *datas) {
    LibMediaClear(set);
    NSString *sid = set[@"id"]; if (![sid isKindOfClass:[NSString class]] || !sid.length) { sid = [NSString stringWithFormat:@"%08x", arc4random()]; set[@"id"] = sid; }
    NSMutableArray *files = [NSMutableArray array];
    for (NSUInteger k = 0; k < datas.count; k++) {
        UIImage *u = NormImage(datas[k], 2160); NSData *p = u ? UIImagePNGRepresentation(u) : nil; if (!p.length) continue;
        NSString *file = [NSString stringWithFormat:@"set_%@_m%lu.png", sid, (unsigned long)k];
        if ([p writeToFile:PinPath(file) atomically:YES]) [files addObject:file];
    }
    if (files.count) set[@"media"] = files;
    LibSave();
    Log([NSString stringWithFormat:@"[lib] lưu %lu ảnh thay vào bộ '%@'", (unsigned long)files.count, set[@"name"]]);
    return files.count;
}
static void LibMediaPicked(NSArray *imgs) {
    NSMutableDictionary *st = gMediaSet; gMediaSet = nil;
    if (!st || !imgs.count) return;
    NSUInteger n = LibMediaSave(st, imgs);
    After(0.5, ^{ QuickToast(n ? [NSString stringWithFormat:@"Đã lưu %lu ảnh vào bộ \"%@\"", (unsigned long)n, st[@"name"]] : @"Không lưu được ảnh"); });
}
static void MediaPicked(NSArray *media) {
    gAppPick = NO;
    NSMutableDictionary *st = gMediaSet;
    if (st && media.count && ![LibMediaFiles(st) count]) {
        NSArray *m = media;
        ChoicePopup(@"Lưu ảnh vào bộ code", [NSString stringWithFormat:@"Lưu %lu ảnh này vào bộ \"%@\" để lần sau tự dùng, không cần chọn lại?", (unsigned long)m.count, st[@"name"]], @[@"Lưu và nhập", @"Chỉ nhập, không lưu"], ^(NSInteger k) {
            if (k == 0) { NSUInteger n = LibMediaSave(st, m); QuickToast([NSString stringWithFormat:@"Đã lưu %lu ảnh vào bộ", (unsigned long)n]); }
            BulkRun(gPendImgs, gPendCodes, m);
        });
        return;
    }
    BulkRun(gPendImgs, gPendCodes, media);
}
static void MediaAsk(NSArray *imgs, NSArray *codes) {
    gPendImgs = imgs; gPendCodes = codes; gAppPick = NO; gVidAsset = nil;
    NSArray *saved = gMediaSet ? LibMediaDatas(gMediaSet) : @[];
    NSMutableArray *labels = [NSMutableArray array];
    if (saved.count) [labels addObject:[NSString stringWithFormat:@"Dùng ảnh đã lưu của bộ (%lu ảnh)", (unsigned long)saved.count]];
    [labels addObjectsFromArray:@[@"Chọn trong bảng của Video Star", @"Chọn ảnh từ Photos", @"Không thay"]];
    NSInteger off = saved.count ? 1 : 0;
    ChoicePopup(@"Nội dung thay", @"Chọn nội dung thay vào các Scene:", labels, ^(NSInteger k) {
        if (off && k == 0) { BulkRun(gPendImgs, gPendCodes, saved); return; }
        NSInteger j = k - off;
        if (j == 0) { gAppPick = YES; BulkRun(gPendImgs, gPendCodes, @[]); }
        else if (j == 1) After(0.3, ^{ PresentPicker(30, 2, YES); });
        else BulkRun(gPendImgs, gPendCodes, @[]);
    });
}
static void BulkPrepare(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    NSMutableArray *keepImgs = [NSMutableArray array], *keepCodes = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger used = 0, dup = 0, bad = 0;
    for (NSData *d in imgs) {
        NSString *code = ReadCode(d);
        if (!code) { bad++; continue; }
        if ([seen containsObject:code]) { dup++; continue; }
        [seen addObject:code]; [keepImgs addObject:d]; [keepCodes addObject:code];
    }
    Log([NSString stringWithFormat:@"[bulk] đọc code: mới=%lu đã nhập=%lu trùng=%lu lỗi=%lu", (unsigned long)keepImgs.count, (unsigned long)used, (unsigned long)dup, (unsigned long)bad]);
    NSString *sum = [NSString stringWithFormat:@"Đọc %lu ảnh: %lu code mới · %lu đã nhập trước đó · %lu trùng trong lượt này · %lu không đọc được.", (unsigned long)imgs.count, (unsigned long)keepImgs.count, (unsigned long)used, (unsigned long)dup, (unsigned long)bad];
    if (!keepImgs.count) { [ui popupIcon:@"exclamationmark" title:@"Không có code mới" big:nil caption:nil lines:@[sum, @"Hãy chọn ảnh QR khác."]]; return; }
    if (used + dup + bad == 0) { MediaAsk(keepImgs, keepCodes); return; }
    ConfirmPopup(@"Phát hiện code đã nhập hoặc trùng", [sum stringByAppendingString:@" Tool sẽ chỉ nhập các code mới."], @"Tiếp tục", ^{ MediaAsk(keepImgs, keepCodes); });
}
static void ChainPicked(NSArray *imgs) {
    // đọc code theo đúng thứ tự đã chọn (1, 1.1, 1.2 …), không lọc trùng/lịch sử
    NSMutableArray *ims = [NSMutableArray array], *cds = [NSMutableArray array]; NSUInteger bad = 0;
    for (NSData *d in imgs) { NSString *code = ReadCode(d); if (code) { [ims addObject:d]; [cds addObject:code]; } else bad++; }
    Log([NSString stringWithFormat:@"[chain] đọc được %lu code, lỗi %lu: %@", (unsigned long)cds.count, (unsigned long)bad, [cds componentsJoinedByString:@" → "]]);
    if (!cds.count) { [[NDUI shared] popupIcon:@"exclamationmark" title:@"Không đọc được QR" big:nil caption:nil lines:@[@"Hãy chọn lại các ảnh QR."]]; return; }
    NSString *sum = [NSString stringWithFormat:@"%lu code theo thứ tự: %@%@", (unsigned long)cds.count, [cds componentsJoinedByString:@" → "], bad ? [NSString stringWithFormat:@" (bỏ %lu ảnh lỗi)", (unsigned long)bad] : @""];
    WaitFor(^BOOL{ return ![TopVC() isKindOfClass:NSClassFromString(@"PHPickerViewController")] && !TopVC().isBeingDismissed; }, 2.0, ^(BOOL ok) {
        After(0.3, ^{ ConfirmPopup(@"Nhập nhiều code vào 1 Scene", [sum stringByAppendingString:@"\nXong code trước, tool nhập tiếp code sau vào cùng Scene."], @"Bắt đầu", ^{ gChain = YES; BulkRun(ims, cds, nil); }); });
    });
}

#pragma mark - Tab Bóng cube: 3 code nhúng sẵn
static const char kCubeQR1[] = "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";
static const char kCubeQR12[] = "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";
static const char kCubeQR13[] = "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";
static void BongCubeImport(int which) {
    if (!NDKeyGate()) return;
    const char *src[3] = {kCubeQR1, kCubeQR12, kCubeQR13};
    NSString *codes3[3] = {@"n6crc8o", @"noKbCWq", @"nfhTNQP"}, *names[3] = {@"1", @"1.2", @"1.3"};
    NSMutableArray *ims = [NSMutableArray array], *cds = [NSMutableArray array], *nm = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        if (which >= 0 && which != i) continue;
        NSData *d = [[NSData alloc] initWithBase64EncodedString:[NSString stringWithUTF8String:src[i]] options:NSDataBase64DecodingIgnoreUnknownCharacters];
        if (!d.length) continue;
        NSString *rc = ReadCode(d);   // kiểm tra tool đọc được QR nhúng; nếu khác thì ưu tiên code đọc được
        [ims addObject:d]; [cds addObject:rc.length ? rc : codes3[i]]; [nm addObject:names[i]];
    }
    if (!ims.count) { QuickToast(@"Không đọc được QR nhúng"); return; }
    NSString *sum = [NSString stringWithFormat:@"Nhập %@ vào Scene hiện tại.\nMở màn chỉnh Scene của Video Star trước khi bấm Bắt đầu.", [nm componentsJoinedByString:@" → "]];
    ConfirmPopup(@"Nhập bóng cube", sum, @"Bắt đầu", ^{ gAppPick = NO; gChain = YES; BulkRun(ims, cds, nil); });
}
static void RepeatBegin(void) {
    ConfirmPopup(@"1 code nhiều lần",
                 @"Vào màn Hợp nhất của Video Star, bấm Cài đặt Đầu và Cài đặt Cuối để chọn khoảng Scene. Chọn 1 ảnh QR, nhập số lần, tool điền cùng 1 code vào từng Scene.",
                 @"Chọn ảnh QR", ^{ PresentPicker(1, 4, NO); });
}
static void RepeatNow(NSArray *imgs);
static void RepeatPicked(NSArray *imgs) {
    Log(@"[repeat] đã chọn ảnh, chờ bộ chọn đóng");
    // bộ chọn ảnh còn đang đóng -> present alert ngay sẽ bị bỏ; chờ nó đóng hẳn
    WaitFor(^BOOL{ return ![TopVC() isKindOfClass:NSClassFromString(@"PHPickerViewController")] && !TopVC().isBeingDismissed; }, 2.0, ^(BOOL ok) { After(0.3, ^{ RepeatNow(imgs); }); });
}
static void RepeatNow(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    NSData *d = imgs.firstObject; NSString *code = d ? ReadCode(d) : nil;
    if (!code) { [ui popupIcon:@"exclamationmark" title:@"Không đọc được QR" big:nil caption:nil lines:@[@"Ảnh này không có QR Video Star hợp lệ. Hãy chọn lại."]]; return; }
    UIViewController *rev = FindVC(NSClassFromString(@"VideoReviewEditVC"), KeyWindow().rootViewController, 0);
    if (!rev || FindWiz()) { [ui popupIcon:@"exclamationmark" title:@"Chưa mở màn Hợp nhất" big:nil caption:nil lines:@[@"Hãy mở màn chỉnh Scene của Video Star rồi thử lại."]]; return; }
    unsigned long long st = IvarU64(rev, "startScene"), ls = IvarU64(rev, "lastScene");
    Log([NSString stringWithFormat:@"[repeat] code=%@ range=%llu..%llu", code, st, ls]);
    BOOL known = !(st == ULLONG_MAX || ls == ULLONG_MAX || ls < st || ls - st > 400);
    long long maxN = known ? (long long)(ls - st + 1) : 60, def = known ? maxN : 5;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"1 code nhiều lần"
        message:[NSString stringWithFormat:@"Code: %@\n%@Nhập số lần (tối đa %lld):", code, known ? [NSString stringWithFormat:@"Khoảng Scene đã chọn: %lld Scene.\n", maxN] : @"Chưa đọc được khoảng Scene, sẽ bắt đầu từ Scene hiện tại.\n", maxN]
        preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.keyboardType = UIKeyboardTypeNumberPad; tf.text = [NSString stringWithFormat:@"%lld", def]; tf.placeholder = @"Số lần"; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Tiếp tục" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        long long n = [wac.textFields.firstObject.text longLongValue];
        if (n < 1) n = def;
        if (n > maxN) n = maxN;
        NSMutableArray *ims = [NSMutableArray array], *cds = [NSMutableArray array];
        for (long long k = 0; k < n; k++) { [ims addObject:d]; [cds addObject:code]; }
        Log([NSString stringWithFormat:@"[bulk] 1 code nhiều lần: %@ x %lld", code, n]);
        After(0.2, ^{ MediaAsk(ims, cds); });
    }]];
    UIViewController *top = TopVC();
    Log([NSString stringWithFormat:@"[repeat] hiện hộp nhập số lần trên %@", NSStringFromClass([top class])]);
    NDShowAlert(ac);
}
#pragma mark - Thư viện code (bộ code đặt tên, lưu vĩnh viễn, không giới hạn)
static NSMutableArray *gLib; static int gLibKind; // 0 = Thư viện, 1 = Thư viện nền (riêng, dùng cho nút nhập 1 code)
static NSString *LibPath(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:gLibKind ? @"huypham_lib2.json" : @"huypham_lib.json"];
}
static void LibLoad(void) {
    if (gLib) return;
    gLib = [NSMutableArray array];
    NSData *d = [NSData dataWithContentsOfFile:LibPath()];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if ([j isKindOfClass:[NSArray class]]) for (id e in j) if ([e isKindOfClass:[NSDictionary class]]) [gLib addObject:[e mutableCopy]];
}
static void LibSave(void) {
    NSData *d = gLib ? [NSJSONSerialization dataWithJSONObject:gLib options:0 error:nil] : nil;
    if (d) [d writeToFile:LibPath() atomically:YES];
}
static void LibAsk(NSString *title, NSString *msg, NSString *def, NSString *okTitle, void (^ok)(NSString *)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = def; tf.placeholder = @"Tên bộ code"; tf.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:okTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *n = [wac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        ok(n.length ? n : def);
    }]];
    NDShowAlert(ac);
}



#pragma mark - Gói .vscb + ảnh layer riêng / 3D
static NSMutableDictionary *gPinDraft;
static id gDocDel;
static NSArray *LibPinsOf(NSDictionary *set, NSString *code) { NSArray *a = [set[@"pins"] objectForKey:code]; return [a isKindOfClass:[NSArray class]] ? a : @[]; }
static NSString *PinPath(NSString *file) { return [ImgDir() stringByAppendingPathComponent:file]; }
static NSArray *PinFilesOf(NSDictionary *p) { id f = p[@"files"]; if ([f isKindOfClass:[NSArray class]]) return f; NSString *o = p[@"file"]; return o ? @[o] : @[]; }
static void PinRemoveFiles(NSDictionary *p) { for (NSString *f in PinFilesOf(p)) [[NSFileManager defaultManager] removeItemAtPath:PinPath(f) error:nil]; }
static void LibUse(NSDictionary *set) {
    NSArray *codes = set[@"codes"]; if (!codes.count) return;
    NSMutableArray *imgs = [NSMutableArray array]; NSMutableDictionary *pm = [NSMutableDictionary dictionary]; NSUInteger np = 0;
    for (NSString *c in codes) {
        NSData *d = [NSData dataWithContentsOfFile:ImgPath(c)]; [imgs addObject:d ?: [NSData data]];
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *p in LibPinsOf(set, c)) {
            NSMutableArray *ims = [NSMutableArray array];
            for (NSString *f in PinFilesOf(p)) { UIImage *u = [UIImage imageWithContentsOfFile:PinPath(f)]; if (u) [ims addObject:u]; }
            if (!ims.count) continue;
            [arr addObject:@{@"layer": p[@"layer"], @"imgs": ims, @"kind": p[@"kind"] ?: @"ovl", @"key": [NSString stringWithFormat:@"%@|%@", c, p[@"layer"]]}]; np++;
        }
        if (arr.count) pm[c] = arr;
    }
    gPinMap = pm.count ? pm : nil; gMediaSet = (NSMutableDictionary *)set;
    Log([NSString stringWithFormat:@"[lib] dùng bộ '%@' (%lu code, %lu ảnh overlay)", set[@"name"], (unsigned long)codes.count, (unsigned long)np]);
    ConfirmPopup([NSString stringWithFormat:@"Bộ \"%@\"", set[@"name"]],
                 [NSString stringWithFormat:@"%lu code%@. Vào màn Hợp nhất, bấm Cài đặt Đầu và Cài đặt Cuối để chọn khoảng Scene rồi bấm Bắt đầu.", (unsigned long)codes.count, np ? [NSString stringWithFormat:@", %lu ảnh overlay sẽ tự điền", (unsigned long)np] : @""],
                 @"Bắt đầu", ^{ MediaAsk(imgs, codes); });
}
// Tách phông xanh lá (green screen): pixel xanh -> trong suốt, viền mềm, bỏ ánh xanh còn lại
static UIImage *NDKeyGreen(UIImage *u) {
    CGImageRef cg = u.CGImage; if (!cg) return u;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg); if (!w || !h) return u;
    NSMutableData *buf = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf.mutableBytes, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs); if (!ctx) return u;
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    uint8_t *p = (uint8_t *)buf.mutableBytes;
    for (size_t i = 0; i < w * h; i++, p += 4) {
        int a = p[3]; if (!a) continue;
        int r = p[0], g = p[1], b = p[2], m = r > b ? r : b, d = g - m;
        if (d <= 25 || g < 70) continue;
        float al = d >= 90 ? 0.f : (90 - d) / 65.f;
        p[0] = (uint8_t)(r * al); p[1] = (uint8_t)(m * al); p[2] = (uint8_t)(b * al); p[3] = (uint8_t)(a * al);
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx); CGContextRelease(ctx);
    if (!out) return u;
    UIImage *res = [UIImage imageWithCGImage:out scale:1 orientation:UIImageOrientationUp]; CGImageRelease(out);
    return res ?: u;
}
static void LibPinGo(NSMutableDictionary *set, NSString *codeStr, NSString *layerStr, NSString *kind, BOOL pool) {
    NSArray *codes = set[@"codes"]; NSMutableArray *sel = [NSMutableArray array];
    NSString *cl = [codeStr lowercaseString];
    if (!cl.length || [cl containsString:@"all"] || [cl containsString:@"tất"] || [cl containsString:@"tat"] || [cl isEqualToString:@"*"]) { for (NSUInteger k = 0; k < codes.count; k++) [sel addObject:codes[k]]; }
    else for (NSString *q in [codeStr componentsSeparatedByCharactersInSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]]) {
        NSInteger ix = q.integerValue - 1; if (ix >= 0 && ix < (NSInteger)codes.count && ![sel containsObject:codes[ix]]) [sel addObject:codes[ix]];
    }
    if (!sel.count) { QuickToast([NSString stringWithFormat:@"Số code phải từ 1 đến %lu", (unsigned long)codes.count]); return; }
    NSMutableArray *layers = [NSMutableArray array];
    for (NSString *p in [layerStr componentsSeparatedByCharactersInSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]]) {
        NSInteger n = p.integerValue; if (n > 0 && ![layers containsObject:@(n)]) [layers addObject:@(n)];
    }
    if (!layers.count) { QuickToast(@"Chưa nhập số layer"); return; }
    gPinDraft = [@{@"set": set, @"codes": sel, @"layers": layers, @"kind": kind, @"pool": @(pool)} mutableCopy];
    NSUInteger nl = layers.count;
    After(0.25, ^{ PresentPicker(pool ? 12 : MAX((NSInteger)1, (NSInteger)nl), 8, YES); });
}
static void LibPinStart(NSMutableDictionary *set) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Ảnh layer overlay" message:@"Gán ảnh cho nhiều layer overlay của một code cùng lúc: nhập các layer, rồi chọn bấy nhiêu ảnh theo đúng thứ tự (ảnh 1 → layer đầu, ảnh 2 → layer kế…). Hoặc chọn \"Nhiều ảnh\": đưa tới 12 ảnh vào một kho, mỗi Scene tự lấy ngẫu nhiên 1 ảnh khác nhau cho layer đó. Phông xanh lá tự được cắt nền." preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = [NSString stringWithFormat:@"Code số: 1, 2, 3 hoặc \"tất cả\" (1–%lu)", (unsigned long)[set[@"codes"] count]]; tf.keyboardType = UIKeyboardTypeDefault; tf.text = @"tất cả"; }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Các layer overlay, ví dụ 3, 5, 8"; tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Mỗi ảnh một layer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { LibPinGo(set, wac.textFields[0].text, wac.textFields[1].text, @"ovl", NO); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhiều ảnh, mỗi Scene một ảnh khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { LibPinGo(set, wac.textFields[0].text, wac.textFields[1].text, @"ovl", YES); }]];
    NDShowAlert(ac);
}
static void LibPinPicked(NSArray *imgs) {
    NSMutableDictionary *dr = gPinDraft; gPinDraft = nil;
    if (!imgs.count || !dr) return;
    NSMutableDictionary *set = dr[@"set"]; NSArray *selCodes = dr[@"codes"]; NSString *kind = dr[@"kind"]; NSArray *layers = dr[@"layers"];
    // ảnh thứ k gán cho layer thứ k (theo thứ tự chọn); ít ảnh hơn layer thì lặp lại từ đầu
    NSMutableArray *pngs = [NSMutableArray array];
    for (NSData *d in imgs) {
        UIImage *u = NormImage(d, 1600); if (u) u = NDKeyGreen(u);
        NSData *g = u ? UIImagePNGRepresentation(u) : nil; if (g) [pngs addObject:g];
    }
    if (!pngs.count) { QuickToast(@"Không đọc được ảnh"); return; }
    NSMutableDictionary *pins = [set[@"pins"] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *code in selCodes) {
    NSMutableArray *arr = [NSMutableArray array];
    for (NSDictionary *p in LibPinsOf(set, code)) if (![layers containsObject:p[@"layer"]]) [arr addObject:p];
    BOOL pool = [dr[@"pool"] boolValue];
    for (NSUInteger li = 0; li < layers.count; li++) {
        NSNumber *n = layers[li]; NSMutableArray *files = [NSMutableArray array];
        for (NSDictionary *old in LibPinsOf(set, code)) if ([old[@"layer"] isEqual:n]) PinRemoveFiles(old);
        if (pool) {
            for (NSUInteger k = 0; k < pngs.count; k++) {
                NSString *file = [NSString stringWithFormat:@"%@_p%ld_%lu.png", ImgBase(code), (long)n.integerValue, (unsigned long)k];
                [pngs[k] writeToFile:PinPath(file) atomically:YES]; [files addObject:file];
            }
        } else {
            NSString *file = [NSString stringWithFormat:@"%@_p%ld.png", ImgBase(code), (long)n.integerValue];
            [pngs[li % pngs.count] writeToFile:PinPath(file) atomically:YES]; [files addObject:file];
        }
        [arr addObject:@{@"layer": n, @"kind": kind, @"files": files}];
    }
    pins[code] = arr; }
    set[@"pins"] = pins; LibSave();
    After(0.5, ^{ QuickToast([NSString stringWithFormat:@"Đã gán ảnh: %lu code · layer %@", (unsigned long)selCodes.count, [layers componentsJoinedByString:@", "]]); });
}
static void LibPinView(NSMutableDictionary *set) {
    NSArray *codes = set[@"codes"]; NSMutableArray *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < codes.count; i++) {
        NSArray *ps = LibPinsOf(set, codes[i]); if (!ps.count) continue;
        NSMutableArray *t = [NSMutableArray array];
        for (NSDictionary *p in ps) [t addObject:[NSString stringWithFormat:@"%@%@", p[@"layer"], PinFilesOf(p).count > 1 ? [NSString stringWithFormat:@" (%lu ảnh)", (unsigned long)PinFilesOf(p).count] : @""]];
        [lines addObject:[NSString stringWithFormat:@"Code %lu: layer %@", (unsigned long)i + 1, [t componentsJoinedByString:@", "]]];
    }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Ảnh layer overlay" message:lines.count ? [lines componentsJoinedByString:@"\n"] : @"Chưa gán ảnh nào." preferredStyle:UIAlertControllerStyleAlert];
    if (lines.count) [ac addAction:[UIAlertAction actionWithTitle:@"Xóa tất cả ảnh đã gán" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        for (NSString *c in codes) for (NSDictionary *p in LibPinsOf(set, c)) PinRemoveFiles(p);
        [set removeObjectForKey:@"pins"]; LibSave(); QuickToast(@"Đã xóa");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}
// ---- Tạo gói .vscb để chia sẻ
static NSString *SafeName(NSString *n) {
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < n.length; i++) { unichar c = [n characterAtIndex:i]; if ([[NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"] characterIsMember:c]) c = '_'; [o appendFormat:@"%C", c]; }
    return o.length ? o : @"pack";
}
static void LibExport(NSDictionary *set) {
    NSArray *codes = set[@"codes"]; if (!codes.count) return;
    NSMutableDictionary *qr = [NSMutableDictionary dictionary], *pre = [NSMutableDictionary dictionary], *pin = [NSMutableDictionary dictionary];
    for (NSString *c in codes) {
        NSData *q = [NSData dataWithContentsOfFile:ImgPath(c)]; if (q.length) qr[c] = q;
        NSData *p = CacheGet(c); if (p.length) pre[c] = p;
        NSMutableArray *pa = [NSMutableArray array];
        for (NSDictionary *e in LibPinsOf(set, c)) {
            NSMutableArray *ims = [NSMutableArray array];
            for (NSString *f in PinFilesOf(e)) { NSData *im = [NSData dataWithContentsOfFile:PinPath(f)]; if (im.length) [ims addObject:im]; }
            if (ims.count) [pa addObject:@{@"layer": e[@"layer"], @"kind": e[@"kind"] ?: @"ovl", @"imgs": ims}];
        }
        if (pa.count) pin[c] = pa;
    }
    NSDictionary *pk = @{@"magic": @"VSCB", @"ver": @1, @"name": set[@"name"] ?: @"Gói", @"codes": codes, @"qr": qr, @"presets": pre, @"pins": pin};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:pk format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data.length) { QuickToast(@"Không tạo được gói"); return; }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[SafeName(set[@"name"]) stringByAppendingString:@".vscb"]];
    [data writeToFile:path atomically:YES];
    Log([NSString stringWithFormat:@"[lib] tạo gói %@ (%lu code, %lu preset, %lu KB)", path.lastPathComponent, (unsigned long)codes.count, (unsigned long)pre.count, (unsigned long)data.length / 1024]);
    UIViewController *t = TopVC(); if (!t) return;
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    if (av.popoverPresentationController) { av.popoverPresentationController.sourceView = t.view; av.popoverPresentationController.sourceRect = CGRectMake(t.view.bounds.size.width / 2, t.view.bounds.size.height / 2, 1, 1); }
    [t presentViewController:av animated:YES completion:nil];
}
static void LibImportPackData(NSData *data) {
    id j = data.length ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil] : nil;
    if (![j isKindOfClass:[NSDictionary class]] || ![j[@"magic"] isEqual:@"VSCB"] || ![j[@"codes"] isKindOfClass:[NSArray class]]) {
        [[NDUI shared] popupIcon:@"exclamationmark" title:@"Không phải gói .vscb" big:nil caption:nil lines:@[@"File này không đọc được. Hãy chọn đúng file gói."]]; return;
    }
    LibLoad();
    NSArray *codes = j[@"codes"]; NSDictionary *qr = j[@"qr"], *pre = j[@"presets"], *pin = j[@"pins"];
    NSMutableArray *okCodes = [NSMutableArray array]; NSMutableDictionary *pins = [NSMutableDictionary dictionary];
    for (NSString *c in codes) {
        if (![c isKindOfClass:[NSString class]] || !c.length) continue;
        [okCodes addObject:c];
        NSData *q = [qr isKindOfClass:[NSDictionary class]] ? qr[c] : nil; if ([q isKindOfClass:[NSData class]] && q.length) [q writeToFile:ImgPath(c) atomically:YES];
        NSData *p = [pre isKindOfClass:[NSDictionary class]] ? pre[c] : nil; if ([p isKindOfClass:[NSData class]] && p.length) CachePut(c, p);
        NSArray *pa = [pin isKindOfClass:[NSDictionary class]] ? pin[c] : nil; NSMutableArray *arr = [NSMutableArray array];
        if ([pa isKindOfClass:[NSArray class]]) for (NSDictionary *e in pa) {
            NSNumber *ly = e[@"layer"]; if (![ly isKindOfClass:[NSNumber class]]) continue;
            NSArray *ims = [e[@"imgs"] isKindOfClass:[NSArray class]] ? e[@"imgs"] : ([e[@"img"] isKindOfClass:[NSData class]] ? @[e[@"img"]] : @[]);
            NSMutableArray *files = [NSMutableArray array];
            for (NSUInteger k = 0; k < ims.count; k++) {
                if (![ims[k] isKindOfClass:[NSData class]]) continue;
                NSString *file = [NSString stringWithFormat:@"%@_p%ld_%lu.png", ImgBase(c), (long)ly.integerValue, (unsigned long)k];
                [ims[k] writeToFile:PinPath(file) atomically:YES]; [files addObject:file];
            }
            if (files.count) [arr addObject:@{@"layer": ly, @"kind": e[@"kind"] ?: @"ovl", @"files": files}];
        }
        if (arr.count) pins[c] = arr;
    }
    NSMutableDictionary *set = [@{@"name": [j[@"name"] isKindOfClass:[NSString class]] ? j[@"name"] : @"Gói", @"codes": okCodes, @"ts": @([[NSDate date] timeIntervalSince1970])} mutableCopy];
    if (pins.count) set[@"pins"] = pins;
    [gLib addObject:set]; LibSave();
    Log([NSString stringWithFormat:@"[lib] nhập gói '%@' (%lu code)", set[@"name"], (unsigned long)okCodes.count]);
    QuickToast([NSString stringWithFormat:@"Đã nhập gói \"%@\" · %lu code", set[@"name"], (unsigned long)okCodes.count]);
}
@interface NDDocPick : NSObject <UIDocumentPickerDelegate> @end
@implementation NDDocPick
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject; if (!u) return;
    BOOL sec = [u startAccessingSecurityScopedResource];
    NSData *d = [NSData dataWithContentsOfURL:u];
    if (sec) [u stopAccessingSecurityScopedResource];
    gDocDel = nil;
    After(0.3, ^{ LibImportPackData(d); });
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c { gDocDel = nil; }
@end
static void LibImportPack(void) {
    Class dc = NSClassFromString(@"UIDocumentPickerViewController"); if (!dc) return;
    SEL ini = NSSelectorFromString(@"initWithDocumentTypes:inMode:");
    id dp = ((id (*)(id, SEL, NSArray *, NSInteger))objc_msgSend)([dc alloc], ini, @[@"public.data"], 0);
    if (!dp) { QuickToast(@"Không mở được bộ chọn file"); return; }
    gDocDel = [NDDocPick new]; ((UIDocumentPickerViewController *)dp).delegate = gDocDel;
    [TopVC() presentViewController:dp animated:YES completion:nil];
}
static void LibSetMenu(NSMutableDictionary *set) {
    NSUInteger np = 0; for (NSString *c in set[@"codes"]) np += LibPinsOf(set, c).count;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:set[@"name"] message:[NSString stringWithFormat:@"%lu code · %lu ảnh overlay · %lu ảnh đã lưu", (unsigned long)[set[@"codes"] count], (unsigned long)np, (unsigned long)LibMediaFiles(set).count] preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhập 1 code" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.2, ^{ LibSingleSet(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhập vào Scene" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { LibUse(set); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Ảnh overlay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ LibPinStart(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xem ảnh overlay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ LibPinView(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu ảnh thay vào bộ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { gMediaSet = set; After(0.25, ^{ PresentPicker(12, 9, YES); }); }]];
    if (LibMediaFiles(set).count) [ac addAction:[UIAlertAction actionWithTitle:@"Xóa ảnh đã lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { LibMediaClear(set); QuickToast(@"Đã xóa ảnh đã lưu của bộ"); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Tạo gói .vscb" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.3, ^{ LibExport(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        After(0.25, ^{ LibAsk(@"Đổi tên bộ code", nil, set[@"name"], @"Lưu", ^(NSString *n) { set[@"name"] = n; LibSave(); QuickToast(@"Đã đổi tên"); }); });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xóa bộ này" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [gLib removeObject:set]; LibSave();
        NSMutableSet *keep = [NSMutableSet set]; for (NSDictionary *o in gLib) [keep addObjectsFromArray:o[@"codes"]];
        { NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; NSData *od = [NSData dataWithContentsOfFile:[doc stringByAppendingPathComponent:gLibKind ? @"huypham_lib.json" : @"huypham_lib2.json"]]; id oj = od ? [NSJSONSerialization JSONObjectWithData:od options:0 error:nil] : nil; if ([oj isKindOfClass:[NSArray class]]) for (id oe in oj) if ([oe isKindOfClass:[NSDictionary class]] && [oe[@"codes"] isKindOfClass:[NSArray class]]) [keep addObjectsFromArray:oe[@"codes"]]; }
        for (NSString *c in set[@"codes"]) if (![keep containsObject:c]) { for (NSDictionary *p in LibPinsOf(set, c)) PinRemoveFiles(p); ImgRemove(c); }
        for (NSString *mf in LibMediaFiles(set)) [[NSFileManager defaultManager] removeItemAtPath:PinPath(mf) error:nil];
        QuickToast(@"Đã xóa bộ code");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}
static void LibOpen(void) {
    if (!NDKeyGate()) return;
    LibLoad();
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:(gLibKind ? @"Code lẻ" : @"Thư viện") message:gLib.count ? [NSString stringWithFormat:@"%lu bộ đã lưu · chọn để dùng", (unsigned long)gLib.count] : @"Chưa có bộ nào. Bấm \"Bộ mới\" rồi chọn ảnh QR, hoặc nhập gói .vscb." preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"＋ Bộ mới" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ PresentPicker(0, 7, YES); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhập gói" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ LibImportPack(); }); }]];
    for (NSMutableDictionary *set in [gLib copy])
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ · %lu code", set[@"name"], (unsigned long)[set[@"codes"] count]] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.2, ^{ LibSetMenu(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}
static void LibOpenKind(int k) { if (gLibKind != k) { gLibKind = k; gLib = nil; } LibOpen(); }
static void LibPicked(NSArray *imgs) {
    LibLoad();
    NSMutableArray *codes = [NSMutableArray array], *datas = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set]; NSUInteger bad = 0;
    for (NSData *d in imgs) {
        NSString *c = ReadCode(d);
        if (!c) { bad++; continue; }
        if ([seen containsObject:c]) continue;
        [seen addObject:c]; [codes addObject:c]; [datas addObject:d];
    }
    Log([NSString stringWithFormat:@"[lib] chọn %lu ảnh, đọc được %lu code, lỗi %lu", (unsigned long)imgs.count, (unsigned long)codes.count, (unsigned long)bad]);
    WaitFor(^BOOL{ return ![TopVC() isKindOfClass:NSClassFromString(@"PHPickerViewController")] && !TopVC().isBeingDismissed; }, 2.0, ^(BOOL ok) {
        After(0.3, ^{
            if (!codes.count) { [[NDUI shared] popupIcon:@"exclamationmark" title:@"Không đọc được QR" big:nil caption:nil lines:@[@"Hãy chọn lại các ảnh QR Video Star."]]; return; }
            LibAsk(@"Lưu bộ code", [NSString stringWithFormat:@"%lu code%@. Đặt tên để lần sau dùng lại.", (unsigned long)codes.count, bad ? [NSString stringWithFormat:@" (bỏ %lu ảnh lỗi)", (unsigned long)bad] : @""],
                   [NSString stringWithFormat:@"Bộ %lu", (unsigned long)gLib.count + 1], @"Lưu", ^(NSString *name) {
                for (NSUInteger i = 0; i < codes.count; i++) SaveImg(codes[i], datas[i]);
                [gLib addObject:[@{@"name": name, @"codes": codes, @"ts": @([[NSDate date] timeIntervalSince1970])} mutableCopy]]; LibSave();
                QuickToast([NSString stringWithFormat:@"Đã lưu bộ \"%@\"", name]);
            });
        });
    });
}

static void BgAlert(NSString *title, NSString *msg, NSArray *labels, NSArray *styles, void (^pick)(NSInteger)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; ac.view.tintColor = [UIColor colorWithRed:1 green:0.62 blue:0.78 alpha:1]; NDDeco(ac);
    for (NSUInteger i = 0; i < labels.count; i++) {
        UIAlertActionStyle st = styles ? (UIAlertActionStyle)[styles[i] integerValue] : UIAlertActionStyleDefault;
        [ac addAction:[UIAlertAction actionWithTitle:labels[i] style:st handler:^(UIAlertAction *a) { if (pick) pick((NSInteger)i); }]];
    }
    NDShowAlert(ac);
}
static void BgAskText(NSString *title, NSString *msg, NSString *def, NSString *ph, NSString *ok, void (^go)(NSString *)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; ac.view.tintColor = [UIColor colorWithRed:1 green:0.62 blue:0.78 alpha:1];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = def; tf.placeholder = ph; tf.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:ok style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        go([wac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"");
    }]];
    NDShowAlert(ac);
}

#pragma mark - Nhập 1 code từ Thư viện code vào Scene đang mở (nút trong Multi-Layer)
// Nhập 1 code + thay media: nếu bộ có ảnh đã lưu thì tự dùng (xoay vòng), không thì mở bảng chọn của app
static void LibSingleMedia(NSMutableDictionary *set, UIViewController *wiz) {
    NSArray *ds = LibMediaDatas(set);
    id eng = ds.count ? FindEngine(wiz) : nil;
    if (!eng || !o_setup) { StartReplace(); return; }
    NSUInteger k = [set[@"mi"] unsignedIntegerValue] % ds.count;
    UIImage *im = NormImage(ds[k], 2160); set[@"mi"] = @(k + 1); LibSave();
    if (!im) { StartReplace(); return; }
    FillLayersAsync(eng, im, ULLONG_MAX, 0, NO, 0.03, ^(NSDictionary *r) { Log([NSString stringWithFormat:@"[lib1] dùng ảnh đã lưu #%lu: %@", (unsigned long)k + 1, r]); ArmDone(r); });
}
static void LibSingleImport(NSMutableDictionary *set, NSInteger idx, BOOL rep) {
    NSArray *codes = set[@"codes"]; if (idx < 0 || idx >= (NSInteger)codes.count) return;
    NSString *code = codes[idx]; UIViewController *wiz = FindWiz();
    if (!wiz) { QuickToast(@"Mở Multi-Layer (màn Hợp nhất) rồi thử lại"); return; }
    NSData *img = [NSData dataWithContentsOfFile:ImgPath(code)];
    if (!img.length) { QuickToast(@"Code này chưa có ảnh QR trong thư viện"); return; }
    NSMutableArray *pins = [NSMutableArray array];
    for (NSDictionary *p in LibPinsOf(set, code)) {
        NSMutableArray *ims = [NSMutableArray array];
        for (NSString *f in PinFilesOf(p)) { UIImage *u = [UIImage imageWithContentsOfFile:PinPath(f)]; if (u) [ims addObject:u]; }
        if (ims.count) [pins addObject:@{@"layer": p[@"layer"], @"imgs": ims, @"kind": p[@"kind"] ?: @"ovl", @"key": [NSString stringWithFormat:@"%@|%@", code, p[@"layer"]]}];
    }
    Log([NSString stringWithFormat:@"[lib1] bộ '%@' code %ld/%lu: %@", set[@"name"], (long)idx + 1, (unsigned long)codes.count, code]);
    gBulk = YES; gBulkCancel = NO; AlertWatch(YES);
    NSMutableSet *sk = [NSMutableSet set]; for (NSDictionary *p in pins) [sk addObject:p[@"layer"]]; gPinSkip = pins.count ? sk : nil;
    ImportOne(wiz, img, code, ^(BOOL ok, NSString *why) {
        gBulk = NO; AlertWatch(NO); gBulkWiz = nil; gPinSkip = nil;
        if (!ok) { Log([NSString stringWithFormat:@"[lib1] lỗi: %@", why]); QuickToast([@"Nhập chưa được: " stringByAppendingString:why ?: @""]); return; }
        set[@"next"] = @((idx + 1) % (NSInteger)codes.count); LibSave();
        NDDetectNote(wiz, Num(wiz, @"sceneIndex") + 1);
        void (^fin)(void) = ^{ NDRefreshPreview(); QuickToast([NSString stringWithFormat:@"Đã nhập code %ld/%lu", (long)idx + 1, (unsigned long)codes.count]); if (rep) After(0.5, ^{ LibSingleMedia(set, wiz); }); };
        id eng = pins.count ? FindEngine(wiz) : nil;
        if (eng) After(0.1, ^{ ApplyPins(eng, pins, fin); }); else fin();
    });
}
static void LibSingleSet(NSMutableDictionary *set) {
    NSArray *codes = set[@"codes"]; NSInteger n = (NSInteger)codes.count; if (!n) return;
    NSInteger nx = [set[@"next"] integerValue]; if (nx < 0 || nx >= n) nx = 0;
    BgAlert(set[@"name"], [NSString stringWithFormat:@"%ld code · tiếp theo là code %ld", (long)n, (long)nx + 1],
            @[[NSString stringWithFormat:@"Nhập code %ld", (long)nx + 1], [NSString stringWithFormat:@"Nhập code %ld + thay media", (long)nx + 1], @"Chọn số code…", @"Về code 1", @"Đóng"], @[@0, @0, @0, @0, @1], ^(NSInteger k) {
        if (k == 0) LibSingleImport(set, nx, NO);
        else if (k == 1) LibSingleImport(set, nx, YES);
        else if (k == 2) After(0.25, ^{ BgAskText(set[@"name"], [NSString stringWithFormat:@"Gõ số code (1–%ld).", (long)n], @"", @"Số code", @"Nhập", ^(NSString *t) { NSInteger v = t.integerValue; if (v >= 1 && v <= n) LibSingleImport(set, v - 1, NO); else QuickToast(@"Số code không hợp lệ"); }); });
        else if (k == 3) { set[@"next"] = @0; LibSave(); QuickToast(@"Đã về code 1"); }
    });
}
static void LibSingleOpen(void) {
    if (!NDKeyGate()) return;
    if (gLibKind != 1) { gLibKind = 1; gLib = nil; }
    LibLoad(); NSArray *sets = [gLib copy];
    if (!sets.count) { QuickToast(@"Code lẻ trống. Mở menu → Code lẻ → Bộ mới"); return; }
    NSMutableArray *labels = [NSMutableArray array], *styles = [NSMutableArray array];
    for (NSDictionary *st in sets) { [labels addObject:[NSString stringWithFormat:@"%@ · %lu code", st[@"name"], (unsigned long)[st[@"codes"] count]]]; [styles addObject:@0]; }
    [labels addObject:@"Đóng"]; [styles addObject:@1];
    BgAlert(@"Nhập 1 code", @"Chọn bộ code trong thư viện", labels, styles, ^(NSInteger k) { if (k >= 0 && k < (NSInteger)sets.count) After(0.2, ^{ LibSingleSet((NSMutableDictionary *)sets[k]); }); });
}
static void BulkBegin(void) {
    if (!NDKeyGate()) return;
    gPinMap = nil; gMediaSet = nil;
    ChoicePopup(@"Nhập QR", @"Chọn cách nhập:",
                @[@"Nhiều ảnh QR", @"1 code nhiều lần", @"Thư viện code"], ^(NSInteger k) {
        if (k == 1) { RepeatBegin(); return; }
        if (k == 2) { LibOpen(); return; }
        ConfirmPopup(@"Chọn phân cảnh",
                     @"Vào màn Hợp nhất của Video Star, bấm Cài đặt Đầu và Cài đặt Cuối để chọn khoảng Scene, rồi bấm Bắt đầu để chọn ảnh QR.",
                     @"Bắt đầu", ^{
            PresentPicker(30, 0, YES);
        });
    });
}
static void ScanBegin(void) { PresentPicker(50, 1, NO); }
static void ScanHistory(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    static NSDateFormatter *df; if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm"; }
    NSMutableArray *lines = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
    NSUInteger used = 0, fresh = 0, dup = 0, bad = 0, i = 0;
    for (NSData *d in imgs) {
        i++;
        NSString *code = ReadCode(d), *ln;
        if (!code) { bad++; ln = [NSString stringWithFormat:@"%lu. ✗ Không đọc được QR", (unsigned long)i]; }
        else {
            NSDictionary *e = HistFind(code);
            if (e) { used++; ln = [NSString stringWithFormat:@"%lu. ✓ Đã nhập %@ · Scene %@ · %@", (unsigned long)i, [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]]], e[@"scene"], code]; }
            else if ([seen containsObject:code]) { dup++; ln = [NSString stringWithFormat:@"%lu. = Trùng trong lượt này · %@", (unsigned long)i, code]; }
            else { fresh++; ln = [NSString stringWithFormat:@"%lu. ● Mới, chưa nhập · %@", (unsigned long)i, code]; }
            [seen addObject:code];
        }
        if (lines.count < 10) [lines addObject:ln];
    }
    if (imgs.count > 10) [lines addObject:[NSString stringWithFormat:@"… và %lu ảnh nữa", (unsigned long)(imgs.count - 10)]];
    [lines insertObject:[NSString stringWithFormat:@"%lu ảnh: %lu mới · %lu đã nhập · %lu trùng · %lu lỗi", (unsigned long)imgs.count, (unsigned long)fresh, (unsigned long)used, (unsigned long)dup, (unsigned long)bad] atIndex:0];
    [ui popupIcon:@"magnifyingglass" title:@"Kết quả dò ảnh QR" big:[NSString stringWithFormat:@"%lu", (unsigned long)used] caption:@"ảnh đã nhập trước đó" lines:lines];
}

#pragma mark - Thay media bằng bảng của app
static void ArmDone(NSDictionary *r) {
    SetProg(nil);
    NSUInteger n = [r[@"done"] count], em = [r[@"empty"] unsignedIntegerValue];
    QuickToast(n ? [NSString stringWithFormat:@"Đã thay %lu layer%@", (unsigned long)n, em ? [NSString stringWithFormat:@" · bỏ qua %lu lớp rỗng", (unsigned long)em] : @""] : @"Không có layer để thay");
}
static void ReplacePicked(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    UIViewController *wiz = FindWiz();
    if (!wiz) { [ui popupIcon:@"exclamationmark" title:@"Multi-Layer đã đóng" big:nil caption:nil lines:@[@"Hãy mở lại Scene Multi-Layer rồi thử lại."]]; return; }
    UIImage *im = imgs.firstObject ? NormImage(imgs.firstObject, 2160) : nil;
    if (!im) { [ui popupIcon:@"exclamationmark" title:@"Không đọc được ảnh" big:nil caption:nil lines:@[@"Hãy chọn ảnh khác."]]; return; }
    id eng = FindEngine(wiz);
    if (!eng || !o_setup) { [ui popupIcon:@"exclamationmark" title:@"Chưa thay được" big:nil caption:nil lines:@[@"Không tìm thấy engine Multi-Layer của app (phiên bản khác?). Mở Thông tin → Nhật ký."]]; return; }
    FillLayersAsync(eng, im, ULLONG_MAX, 0, NO, 0.03, ^(NSDictionary *r) {
        Log([NSString stringWithFormat:@"[replace] %@", r]);
        ArmDone(r);
    });
}
static void StartReplace(void) {
    if (!NDKeyGate()) return;
    NDUI *ui = [NDUI shared];
    UIViewController *wiz = FindWiz();
    if (!wiz) { [ui popupIcon:@"exclamationmark" title:@"Chưa mở Multi-Layer" big:nil caption:nil lines:@[@"Hãy mở một Scene Multi-Layer rồi bấm lại."]]; return; }
    if (!gSetupHooked) { [ui popupIcon:@"exclamationmark" title:@"Chưa thay được" big:nil caption:nil lines:@[@"Không tìm thấy hàm thay ảnh của app (phiên bản khác?). Mở Thông tin → Nhật ký."]]; return; }
    gArm = YES; gFilling = NO; gBulkCancel = NO; gCapCB = nil;
    NSInteger sess = ++gArmSession;
    SetProg(@"Chọn ảnh hoặc video ở bảng của Video Star\nTool sẽ thay hết các layer còn lại");
    OpenAppPicker(wiz);
    After(150, ^{ if (gArm && sess == gArmSession) { gArm = NO; SetProg(nil); } });
}

#pragma mark - Intro đen trắng · hoa rơi 3D
static UIImage *GlyphImage(NSString *g, CGFloat sz, UIColor *c) {
    NSDictionary *at = @{NSFontAttributeName: [UIFont systemFontOfSize:sz weight:UIFontWeightBold], NSForegroundColorAttributeName: c};
    CGSize gs = [g sizeWithAttributes:at]; gs = CGSizeMake(ceil(gs.width) + 2, ceil(gs.height) + 2);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:gs] imageWithActions:^(UIGraphicsImageRendererContext *x) { [g drawAtPoint:CGPointMake(1, 1) withAttributes:at]; }];
}
static UIImage *CosmosBG(CGSize sz) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 2; f.opaque = YES;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
        CGContextSetGrayFillColor(g, 0.012, 1); CGContextFillRect(g, CGRectMake(0, 0, sz.width, sz.height));
        CGFloat nb[4][4] = {{0.78, 0.30, 330, 0.14}, {0.18, 0.55, 300, 0.10}, {0.9, 0.85, 360, 0.11}, {0.4, 0.95, 260, 0.07}};
        for (int k = 0; k < 4; k++) {
            CGFloat comps[4] = {1, nb[k][3], 1, 0}; CGFloat locs[2] = {0, 1};
            CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
            CGPoint c = CGPointMake(sz.width * nb[k][0], sz.height * nb[k][1]);
            CGContextDrawRadialGradient(g, gr, c, 0, c, nb[k][2], 0); CGGradientRelease(gr);
        }
        srand(20261118);
        for (int i = 0; i < 190; i++) {
            CGFloat x = rand() % (int)sz.width, y = rand() % (int)sz.height, r = 0.35 + (rand() % 100) / 100.0 * 0.9, a = 0.25 + (rand() % 75) / 100.0;
            CGContextSetGrayFillColor(g, 1, a); CGContextFillEllipseInRect(g, CGRectMake(x - r, y - r, r * 2, r * 2));
        }
        for (int i = 0; i < 9; i++) { // sao sáng có tia
            CGFloat x = 20 + rand() % (int)(sz.width - 40), y = 20 + rand() % (int)(sz.height - 40), L = 5 + rand() % 7;
            CGFloat comps[4] = {1, 0.5, 1, 0}; CGFloat locs[2] = {0, 1}; CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
            CGContextDrawRadialGradient(g, gr, CGPointMake(x, y), 0, CGPointMake(x, y), L * 1.3, 0); CGGradientRelease(gr);
            CGContextSetGrayStrokeColor(g, 1, 0.7); CGContextSetLineWidth(g, 0.6);
            CGContextMoveToPoint(g, x - L, y); CGContextAddLineToPoint(g, x + L, y); CGContextMoveToPoint(g, x, y - L); CGContextAddLineToPoint(g, x, y + L); CGContextStrokePath(g);
            CGContextSetGrayFillColor(g, 1, 1); CGContextFillEllipseInRect(g, CGRectMake(x - 1.2, y - 1.2, 2.4, 2.4));
        }
        CGColorSpaceRelease(cs);
    }];
}
static UIImage *OrbitImage(CGFloat S) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 2; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; CGContextTranslateCTM(g, S / 2, S / 2); CGContextRotateCTM(g, -0.42);
        CGFloat rs[5] = {0.16, 0.27, 0.38, 0.5, 0.62};
        for (int k = 0; k < 5; k++) {
            CGFloat a = S * rs[k], b = a * 0.34; CGContextSetGrayStrokeColor(g, 1, 0.55 - k * 0.08); CGContextSetLineWidth(g, k == 2 ? 1.3 : 0.7);
            CGContextStrokeEllipseInRect(g, CGRectMake(-a, -b, 2 * a, 2 * b));
            CGFloat ang = 0.9 + k * 1.3, px = a * cos(ang), py = b * sin(ang), pr = 1.6 + (k % 3) * 1.1;
            CGContextSetShadowWithColor(g, CGSizeZero, 6, UIColor.blackColor.CGColor);
            CGContextSetGrayFillColor(g, 1, 0.95); CGContextFillEllipseInRect(g, CGRectMake(px - pr, py - pr, pr * 2, pr * 2));
            CGContextSetShadowWithColor(g, CGSizeZero, 0, NULL);
        }
    }];
}
static UIImage *BlackHoleImage(CGFloat S) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 2; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray(); CGPoint c = CGPointMake(S / 2, S / 2); CGFloat R = S * 0.21;
        CGFloat comps[4] = {1, 0.42, 1, 0}; CGFloat locs[2] = {0, 1}; CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
        CGContextDrawRadialGradient(g, gr, c, R * 0.9, c, S * 0.5, 0); CGGradientRelease(gr); CGColorSpaceRelease(cs);
        CGContextSaveGState(g); CGContextSetShadowWithColor(g, CGSizeZero, 9, UIColor.blackColor.CGColor);
        CGContextSetGrayStrokeColor(g, 1, 0.55); CGContextSetLineWidth(g, 2.2);
        CGContextStrokeEllipseInRect(g, CGRectMake(c.x - S * 0.46, c.y - R * 0.34, S * 0.92, R * 0.68));
        CGContextSetLineWidth(g, 1); CGContextSetGrayStrokeColor(g, 1, 0.4);
        CGContextStrokeEllipseInRect(g, CGRectMake(c.x - S * 0.38, c.y - R * 0.22, S * 0.76, R * 0.44));
        CGContextRestoreGState(g);
        CGContextSetGrayFillColor(g, 0, 1); CGContextFillEllipseInRect(g, CGRectMake(c.x - R, c.y - R, R * 2, R * 2));
        CGContextSaveGState(g); CGContextSetShadowWithColor(g, CGSizeZero, 10, UIColor.blackColor.CGColor);
        CGContextSetGrayStrokeColor(g, 1, 0.97); CGContextSetLineWidth(g, 2.6);
        CGContextStrokeEllipseInRect(g, CGRectMake(c.x - R - 1, c.y - R - 1, R * 2 + 2, R * 2 + 2)); CGContextRestoreGState(g);
    }];
}
static UIBezierPath *StarPath(CGFloat r) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int i = 0; i < 10; i++) {
        CGFloat a = -M_PI_2 + i * M_PI / 5, rr = (i % 2 == 0) ? r : r * 0.46;
        CGPoint pt = CGPointMake(r + cos(a) * rr, r + sin(a) * rr);
        if (i == 0) [p moveToPoint:pt]; else [p addLineToPoint:pt];
    }
    [p closePath]; return p;
}
// Ngôi sao xoay 3D, vẽ bằng code, góc bo tròn
static UIView *StarView(CGFloat size, UIColor *fill) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)]; v.userInteractionEnabled = NO;
    CATransform3D persp = CATransform3DIdentity; persp.m34 = -1.0 / 260; v.layer.sublayerTransform = persp;
    CAShapeLayer *sl = [CAShapeLayer layer]; CGFloat r = size / 2 - 1.5; sl.frame = CGRectMake(1.5, 1.5, r * 2, r * 2);
    sl.path = StarPath(r).CGPath; sl.fillColor = fill.CGColor; sl.strokeColor = fill.CGColor; sl.lineWidth = 2.6; sl.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:sl];
    CABasicAnimation *ry = [CABasicAnimation animationWithKeyPath:@"transform.rotation.y"]; ry.fromValue = @0; ry.toValue = @(2 * M_PI); ry.duration = 3.4; ry.repeatCount = HUGE_VALF; [sl addAnimation:ry forKey:@"ry"];
    CABasicAnimation *rz = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; rz.fromValue = @(-0.18); rz.toValue = @(0.18); rz.duration = 1.7; rz.autoreverses = YES; rz.repeatCount = HUGE_VALF; rz.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [sl addAnimation:rz forKey:@"rz"];
    return v;
}
// Gợn nước lan ra tại điểm chạm
static void Ripple(UIView *host, CGPoint at) {
    for (int k = 0; k < 2; k++) {
        CAShapeLayer *r = [CAShapeLayer layer]; r.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(-6, -6, 12, 12)].CGPath;
        r.position = at; r.fillColor = nil; r.strokeColor = UIColor.blackColor.CGColor; r.lineWidth = 1.5; r.opacity = 0; [host.layer addSublayer:r];
        CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform.scale"]; sc.fromValue = @0.3; sc.toValue = @(k ? 9 : 6);
        CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"]; op.fromValue = @(k ? 0.35 : 0.7); op.toValue = @0;
        CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[sc, op]; g.duration = 0.8 + 0.2 * k; g.beginTime = CACurrentMediaTime() + 0.09 * k;
        g.fillMode = kCAFillModeBackwards; g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [CATransaction begin]; [CATransaction setCompletionBlock:^{ [r removeFromSuperlayer]; }]; [r addAnimation:g forKey:@"rp"]; [CATransaction commit];
    }
}
static void ShootingStar(CALayer *host, CGSize sz) {
    CAShapeLayer *l = [CAShapeLayer layer]; UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointZero]; [p addLineToPoint:CGPointMake(70, 24)];
    l.path = p.CGPath; l.strokeColor = UIColor.blackColor.CGColor; l.lineWidth = 1.4; l.lineCap = kCALineCapRound; l.opacity = 0;
    l.shadowColor = UIColor.blackColor.CGColor; l.shadowRadius = 5; l.shadowOpacity = 1; l.shadowOffset = CGSizeZero;
    CGFloat x = 20 + arc4random_uniform((uint32_t)MAX(sz.width * 0.5, (CGFloat)40)), y = 10 + arc4random_uniform(150); l.frame = CGRectMake(x, y, 70, 24);
    [host addSublayer:l];
    CABasicAnimation *mv = [CABasicAnimation animationWithKeyPath:@"transform.translation"]; mv.fromValue = [NSValue valueWithCGSize:CGSizeZero]; mv.toValue = [NSValue valueWithCGSize:CGSizeMake(190, 66)];
    CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"]; op.values = @[@0, @1, @0]; op.keyTimes = @[@0, @0.2, @1];
    CAAnimationGroup *gp = [CAAnimationGroup animation]; gp.animations = @[mv, op]; gp.duration = 0.9; gp.removedOnCompletion = YES;
    [l addAnimation:gp forKey:@"s"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [l removeFromSuperlayer]; });
}
static CALayer *AddCosmos(CALayer *parent, CGSize sz) {
    CALayer *bg = [CALayer layer]; bg.frame = CGRectMake(0, 0, sz.width, sz.height); bg.contents = (id)CosmosBG(sz).CGImage; bg.opacity = 0.97; [parent insertSublayer:bg atIndex:0];
    CGFloat OS = 400; CALayer *orb = [CALayer layer]; orb.bounds = CGRectMake(0, 0, OS, OS); orb.position = CGPointMake(sz.width * 0.74, 170); orb.contents = (id)OrbitImage(OS).CGImage; orb.opacity = 0.85; [parent addSublayer:orb];
    CABasicAnimation *rot = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; rot.fromValue = @0; rot.toValue = @(2 * M_PI); rot.duration = 140; rot.repeatCount = HUGE_VALF; [orb addAnimation:rot forKey:@"rot"];
    CGFloat BS = 230; CALayer *bh = [CALayer layer]; bh.bounds = CGRectMake(0, 0, BS, BS); bh.position = CGPointMake(sz.width - 52, 28); bh.contents = (id)BlackHoleImage(BS).CGImage; [parent addSublayer:bh];
    CABasicAnimation *pu = [CABasicAnimation animationWithKeyPath:@"opacity"]; pu.fromValue = @0.75; pu.toValue = @1; pu.duration = 2.4; pu.autoreverses = YES; pu.repeatCount = HUGE_VALF; [bh addAnimation:pu forKey:@"pu"];
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = CGRectMake(0, 0, sz.width, sz.height);
    em.emitterShape = kCAEmitterLayerRectangle; em.emitterPosition = CGPointMake(sz.width / 2, sz.height / 2); em.emitterSize = sz;
    CAEmitterCell *tw = [CAEmitterCell emitterCell]; tw.contents = (id)GlyphImage(@"✦", 14, UIColor.blackColor).CGImage;
    tw.birthRate = 7; tw.lifetime = 3.2; tw.lifetimeRange = 1.4; tw.velocity = 3; tw.scale = 0.2; tw.scaleRange = 0.18; tw.alphaRange = 0.4; tw.alphaSpeed = -0.28; tw.scaleSpeed = 0.03;
    CAEmitterCell *dr = [CAEmitterCell emitterCell]; dr.contents = (id)GlyphImage(@"•", 10, UIColor.blackColor).CGImage;
    dr.birthRate = 3; dr.lifetime = 9; dr.velocity = 7; dr.velocityRange = 6; dr.emissionLongitude = -M_PI_2; dr.emissionRange = M_PI; dr.scale = 0.18; dr.scaleRange = 0.12; dr.alphaSpeed = -0.1; dr.color = [UIColor colorWithWhite:1 alpha:0.7].CGColor;
    em.emitterCells = @[tw, dr]; [parent addSublayer:em];
    [NSTimer scheduledTimerWithTimeInterval:3.8 repeats:YES block:^(NSTimer *t) { if (!parent.superlayer) { [t invalidate]; return; } ShootingStar(parent, sz); }];
    return em;
}
static CALayer *AddHeartLayer(CALayer *parent, CGSize sz) {
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = CGRectMake(0, 0, sz.width, sz.height);
    em.emitterShape = kCAEmitterLayerLine; em.emitterPosition = CGPointMake(sz.width / 2, sz.height + 10); em.emitterSize = CGSizeMake(sz.width, 1);
    NSArray *gl = @[@"♥", @"✦", @"♥", @"✿"]; NSArray *cols = @[Pink(), [UIColor colorWithRed:0.78 green:0.65 blue:1 alpha:1], [UIColor colorWithRed:1 green:0.8 blue:0.9 alpha:1], [UIColor colorWithRed:0.8 green:0.75 blue:1 alpha:1]];
    NSMutableArray *cells = [NSMutableArray array];
    for (NSUInteger i = 0; i < gl.count; i++) {
        CAEmitterCell *c = [CAEmitterCell emitterCell];
        c.contents = (id)GlyphImage(gl[i], 22, cols[i]).CGImage;
        c.birthRate = 0.45; c.lifetime = 9; c.velocity = 34; c.velocityRange = 14; c.emissionLongitude = -M_PI_2; c.emissionRange = 0.4;
        c.scale = 0.5; c.scaleRange = 0.35; c.alphaSpeed = -0.09; c.color = [UIColor colorWithWhite:1 alpha:0.55].CGColor; c.spin = 0.25; c.spinRange = 0.5;
        [cells addObject:c];
    }
    em.emitterCells = cells; [parent addSublayer:em]; return em;
}
static UIImage *PetalImage(CGFloat gray, int variant) {
    CGSize sz = CGSizeMake(60, 90);
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.opaque = NO; f.scale = 2;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextRef g = c.CGContext; CGFloat w = sz.width, h = sz.height;
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(w / 2, h - 2)];
        [p addCurveToPoint:CGPointMake(w / 2, 2) controlPoint1:CGPointMake(-8 + variant * 4, h * 0.62) controlPoint2:CGPointMake(w * 0.1, h * 0.1)];
        [p addCurveToPoint:CGPointMake(w / 2, h - 2) controlPoint1:CGPointMake(w * 0.9, h * 0.1) controlPoint2:CGPointMake(w + 8 - variant * 4, h * 0.62)];
        [p closePath];
        CGContextSaveGState(g); [p addClip];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
        CGFloat cols[4] = {1.0, 1.0, gray, 1.0};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2);
        CGContextDrawLinearGradient(g, gr, CGPointMake(w / 2, 0), CGPointMake(w / 2, h), 0);
        CGGradientRelease(gr); CGColorSpaceRelease(cs);
        CGContextRestoreGState(g);
        UIBezierPath *v = [UIBezierPath bezierPath]; [v moveToPoint:CGPointMake(w / 2, h * 0.9)]; [v addLineToPoint:CGPointMake(w / 2, h * 0.2)];
        v.lineWidth = 0.8; [[UIColor colorWithWhite:0.3 alpha:0.35] setStroke]; [v stroke];
    }];
}
static CALayer *AddPetalLayer(CALayer *parent, CGSize sz, int count, CGFloat minW, CGFloat maxW, CGFloat opMul) {
    CALayer *pl = [CALayer layer]; pl.frame = CGRectMake(0, 0, sz.width, sz.height); [parent addSublayer:pl];
    UIImage *imgs[3] = {PetalImage(0.55, 0), PetalImage(0.72, 1), PetalImage(0.88, 2)};
    CFTimeInterval now = [pl convertTime:CACurrentMediaTime() fromLayer:nil];
    for (int i = 0; i < count; i++) {
        CGFloat z = (CGFloat)drand48(); z = z * z * 0.4 + z * 0.6;
        CGFloat pw = minW + z * (maxW - minW), ph = pw * 1.5;
        CALayer *p = [CALayer layer]; p.bounds = CGRectMake(0, 0, pw, ph);
        p.contents = (id)imgs[i % 3].CGImage; p.opacity = (0.3 + 0.7 * z) * opMul;
        p.shadowColor = UIColor.blackColor.CGColor; p.shadowRadius = 2 + z * 5; p.shadowOpacity = 0.4 + 0.4 * z; p.shadowOffset = CGSizeZero; p.doubleSided = YES;
        CFTimeInterval dur = 10.0 - z * 4.5;
        CGFloat x0 = drand48() * (sz.width + 40) - 20, sway = 12 + drand48() * 40, ph0 = drand48() * 6.28, fr = 1.0 + drand48() * 1.6;
        NSMutableArray *pos = [NSMutableArray array]; int N = 12;
        for (int k = 0; k <= N; k++) { CGFloat t = (CGFloat)k / N; [pos addObject:[NSValue valueWithCGPoint:CGPointMake(x0 + sway * sin(ph0 + t * fr * 6.28) + t * 24, -40 + t * (sz.height + 80))]]; }
        CAKeyframeAnimation *pa = [CAKeyframeAnimation animationWithKeyPath:@"position"]; pa.values = pos; pa.calculationMode = kCAAnimationCubic; pa.duration = dur;
        NSMutableArray *rot = [NSMutableArray array];
        CGFloat ax = drand48() * 6.28, ay = drand48() * 6.28, az = drand48() * 6.28;
        CGFloat sx = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), sy = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), szz = (drand48() < 0.5 ? -1 : 1) * (0.5 + drand48());
        int M = 16;
        for (int k = 0; k <= M; k++) {
            CGFloat t = (CGFloat)k / M * 6.28;
            CATransform3D tr = CATransform3DIdentity; tr.m34 = -1.0 / 420;
            tr = CATransform3DRotate(tr, ax + sx * t, 1, 0, 0); tr = CATransform3DRotate(tr, ay + sy * t, 0, 1, 0); tr = CATransform3DRotate(tr, az + szz * t, 0, 0, 1);
            [rot addObject:[NSValue valueWithCATransform3D:tr]];
        }
        CAKeyframeAnimation *ra = [CAKeyframeAnimation animationWithKeyPath:@"transform"]; ra.values = rot; ra.duration = dur;
        CAAnimationGroup *grp = [CAAnimationGroup animation]; grp.animations = @[pa, ra]; grp.duration = dur; grp.repeatCount = HUGE_VALF; grp.beginTime = now - drand48() * dur;
        p.position = CGPointMake(x0, -40); [p addAnimation:grp forKey:@"fall"]; [pl addSublayer:p];
    }
    return pl;
}
static NSAttributedString *IntroText(NSString *t, CGFloat sz, UIFontWeight wt, CGFloat kern, CGFloat white) {
    return [[NSAttributedString alloc] initWithString:t attributes:@{NSFontAttributeName: F(sz, wt), NSKernAttributeName: @(kern), NSForegroundColorAttributeName: W(white)}];
}
static UIImage *BlurredImage(UIImage *img, CGFloat radius) {
    CIImage *ci = [CIImage imageWithCGImage:img.CGImage]; if (!ci) return img;
    CIFilter *f = [CIFilter filterWithName:@"CIGaussianBlur"]; [f setValue:ci forKey:kCIInputImageKey]; [f setValue:@(radius) forKey:kCIInputRadiusKey];
    CIImage *o = [f.outputImage imageByCroppingToRect:ci.extent];
    CIContext *cx = [CIContext contextWithOptions:nil]; CGImageRef cg = [cx createCGImage:o fromRect:ci.extent]; if (!cg) return img;
    UIImage *r = [UIImage imageWithCGImage:cg scale:img.scale orientation:UIImageOrientationUp]; CGImageRelease(cg); return r;
}
static UIImage *DotImage(void) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.opaque = NO; f.scale = 2;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(10, 10) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextRef g = c.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray(); CGFloat cols[4] = {1, 1, 1, 0};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2);
        CGContextDrawRadialGradient(g, gr, CGPointMake(5, 5), 0, CGPointMake(5, 5), 5, 0); CGGradientRelease(gr); CGColorSpaceRelease(cs);
    }];
}
static CAShapeLayer *RingLayer(CGFloat r, CGFloat lw, NSArray *dash, CGFloat alpha) {
    CAShapeLayer *l = [CAShapeLayer layer]; l.bounds = CGRectMake(0, 0, r * 2, r * 2);
    l.path = [UIBezierPath bezierPathWithOvalInRect:l.bounds].CGPath; l.fillColor = nil; l.strokeColor = W(alpha).CGColor; l.lineWidth = lw; l.lineDashPattern = dash; l.lineCap = kCALineCapRound;
    return l;
}
static void ShowIntroOld(void) {
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height;
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.backgroundColor = UIColor.whiteColor;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v;
    __block BOOL closing = NO;
    UIView *flash = [[UIView alloc] initWithFrame:w.bounds]; flash.backgroundColor = Pink(); flash.alpha = 0; flash.userInteractionEnabled = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES;
        [UIView animateWithDuration:0.18 animations:^{ flash.alpha = 0.28; } completion:^(BOOL f0) {
            [UIView animateWithDuration:0.75 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ flash.alpha = 0; v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.18, 1.18); } completion:^(BOOL f) { [v removeFromSuperview]; gIntro = nil; }];
        }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    CGPoint ec = CGPointMake(W2 / 2, H2 / 2 - 118);

    // vầng sáng nhịp thở
    CAGradientLayer *glow = [CAGradientLayer layer]; glow.type = kCAGradientLayerRadial;
    glow.frame = CGRectMake(W2 / 2 - 300, H2 / 2 - 360, 600, 600);
    glow.colors = @[(id)W(0.28).CGColor, (id)W(0.0).CGColor]; glow.startPoint = CGPointMake(0.5, 0.5); glow.endPoint = CGPointMake(1, 1);
    [v.layer addSublayer:glow];
    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"]; pulse.fromValue = @0.3; pulse.toValue = @1; pulse.duration = 1.8; pulse.autoreverses = YES; pulse.repeatCount = HUGE_VALF;
    pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [glow addAnimation:pulse forKey:@"p"];

    // bụi sáng bay lên
    UIGraphicsImageRendererFormat *df = [UIGraphicsImageRendererFormat defaultFormat]; df.opaque = NO; df.scale = 2;
    UIImage *dot = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8) format:df] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray(); CGFloat cols[4] = {1, 1, 1, 0};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2);
        CGContextDrawRadialGradient(c.CGContext, gr, CGPointMake(4, 4), 0, CGPointMake(4, 4), 4, 0);
        CGGradientRelease(gr); CGColorSpaceRelease(cs);
    }];
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = v.bounds; em.emitterShape = kCAEmitterLayerLine; em.emitterPosition = CGPointMake(W2 / 2, H2 + 10); em.emitterSize = CGSizeMake(W2, 1);
    CAEmitterCell *ec1 = [CAEmitterCell emitterCell]; ec1.contents = (id)dot.CGImage; ec1.birthRate = 14; ec1.lifetime = 9; ec1.velocity = 38; ec1.velocityRange = 26;
    ec1.emissionLongitude = -M_PI_2; ec1.emissionRange = 0.5; ec1.scale = 0.9; ec1.scaleRange = 0.7; ec1.alphaRange = 0.5; ec1.alphaSpeed = -0.08; ec1.spin = 0.4; ec1.spinRange = 1;
    em.emitterCells = @[ec1]; [v.layer addSublayer:em];

    // hoa rơi 3D
    CALayer *pl = [CALayer layer]; pl.frame = v.bounds; [v.layer addSublayer:pl];
    UIImage *imgs[3] = {PetalImage(0.55, 0), PetalImage(0.72, 1), PetalImage(0.88, 2)};
    CFTimeInterval now = [pl convertTime:CACurrentMediaTime() fromLayer:nil];
    for (int i = 0; i < 46; i++) {
        CGFloat z = (CGFloat)drand48(); z = z * z * 0.4 + z * 0.6;
        CGFloat pw = 9 + z * 30, ph = pw * 1.5;
        CALayer *p = [CALayer layer]; p.bounds = CGRectMake(0, 0, pw, ph);
        p.contents = (id)imgs[i % 3].CGImage; p.opacity = 0.3 + 0.7 * z;
        p.shadowColor = UIColor.blackColor.CGColor; p.shadowRadius = 3 + z * 7; p.shadowOpacity = 0.45 + 0.45 * z; p.shadowOffset = CGSizeZero; p.doubleSided = YES;
        CFTimeInterval dur = 9.0 - z * 4.5;
        CGFloat x0 = drand48() * (W2 + 60) - 30, sway = 16 + drand48() * 56, ph0 = drand48() * 6.28, fr = 1.0 + drand48() * 1.8;
        NSMutableArray *pos = [NSMutableArray array]; int N = 14;
        for (int k = 0; k <= N; k++) { CGFloat t = (CGFloat)k / N; [pos addObject:[NSValue valueWithCGPoint:CGPointMake(x0 + sway * sin(ph0 + t * fr * 6.28) + t * 30, -60 + t * (H2 + 120))]]; }
        CAKeyframeAnimation *pa = [CAKeyframeAnimation animationWithKeyPath:@"position"]; pa.values = pos; pa.calculationMode = kCAAnimationCubic; pa.duration = dur;
        NSMutableArray *rot = [NSMutableArray array];
        CGFloat ax = drand48() * 6.28, ay = drand48() * 6.28, az = drand48() * 6.28;
        CGFloat sx = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), sy = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), sz = (drand48() < 0.5 ? -1 : 1) * (0.5 + drand48());
        int M = 18;
        for (int k = 0; k <= M; k++) {
            CGFloat t = (CGFloat)k / M * 6.28;
            CATransform3D tr = CATransform3DIdentity; tr.m34 = -1.0 / 420;
            tr = CATransform3DRotate(tr, ax + sx * t, 1, 0, 0); tr = CATransform3DRotate(tr, ay + sy * t, 0, 1, 0); tr = CATransform3DRotate(tr, az + sz * t, 0, 0, 1);
            [rot addObject:[NSValue valueWithCATransform3D:tr]];
        }
        CAKeyframeAnimation *ra = [CAKeyframeAnimation animationWithKeyPath:@"transform"]; ra.values = rot; ra.duration = dur;
        CAAnimationGroup *grp = [CAAnimationGroup animation]; grp.animations = @[pa, ra]; grp.duration = dur; grp.repeatCount = HUGE_VALF; grp.beginTime = now - drand48() * dur;
        p.position = CGPointMake(x0, -60); [p addAnimation:grp forKey:@"fall"]; [pl addSublayer:p];
    }

    // vignette
    CAGradientLayer *vg = [CAGradientLayer layer]; vg.type = kCAGradientLayerRadial; vg.frame = v.bounds;
    vg.colors = @[(id)K(0).CGColor, (id)K(0).CGColor, (id)K(0.88).CGColor]; vg.locations = @[@0, @0.5, @1]; vg.startPoint = CGPointMake(0.5, 0.5); vg.endPoint = CGPointMake(1.1, 1.1);
    [v.layer addSublayer:vg];

    // huy hiệu: vòng sáng tự vẽ + vòng đứt quay ngược + ND
    CAShapeLayer *ring = [CAShapeLayer layer]; ring.frame = CGRectMake(ec.x - 46, ec.y - 46, 92, 92);
    ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 88, 88)].CGPath; ring.fillColor = nil; ring.strokeColor = W(0.95).CGColor; ring.lineWidth = 1.6; ring.lineCap = kCALineCapRound;
    ring.shadowColor = UIColor.blackColor.CGColor; ring.shadowRadius = 8; ring.shadowOpacity = 0.9; ring.shadowOffset = CGSizeZero; ring.strokeEnd = 0; [v.layer addSublayer:ring];
    CABasicAnimation *draw = [CABasicAnimation animationWithKeyPath:@"strokeEnd"]; draw.fromValue = @0; draw.toValue = @1; draw.duration = 1.3; draw.beginTime = CACurrentMediaTime() + 0.2; draw.fillMode = kCAFillModeBoth; draw.removedOnCompletion = NO;
    draw.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [ring addAnimation:draw forKey:@"d"];
    CAShapeLayer *dash = [CAShapeLayer layer]; dash.frame = CGRectMake(ec.x - 58, ec.y - 58, 116, 116);
    dash.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 112, 112)].CGPath; dash.fillColor = nil; dash.strokeColor = W(0.5).CGColor; dash.lineWidth = 1.2; dash.lineDashPattern = @[@2, @9]; dash.lineCap = kCALineCapRound; dash.opacity = 0;
    [v.layer addSublayer:dash];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; spin.fromValue = @0; spin.toValue = @(-6.2832); spin.duration = 9; spin.repeatCount = HUGE_VALF; [dash addAnimation:spin forKey:@"s"];
    CABasicAnimation *dIn = [CABasicAnimation animationWithKeyPath:@"opacity"]; dIn.fromValue = @0; dIn.toValue = @1; dIn.duration = 0.8; dIn.beginTime = CACurrentMediaTime() + 1.0; dIn.fillMode = kCAFillModeBoth; dIn.removedOnCompletion = NO; [dash addAnimation:dIn forKey:@"i"];
    UILabel *nd = [UILabel new]; nd.attributedText = IntroText(@"ND", 30, UIFontWeightHeavy, 3, 1); [nd sizeToFit]; nd.center = CGPointMake(ec.x + 1.5, ec.y); nd.alpha = 0;
    nd.layer.shadowColor = UIColor.blackColor.CGColor; nd.layer.shadowRadius = 10; nd.layer.shadowOpacity = 0.8; nd.layer.shadowOffset = CGSizeZero; [v addSubview:nd];
    [UIView animateWithDuration:0.8 delay:0.9 options:0 animations:^{ nd.alpha = 1; } completion:nil];

    // chữ huypham rơi vào từng chữ + sóng sáng chạy qua
    NSString *name = @"huypham."; UIFont *tf = F(52, UIFontWeightHeavy); CGFloat kern = 9, total = 0, wd[16];
    for (NSUInteger i = 0; i < name.length; i++) { wd[i] = [[name substringWithRange:NSMakeRange(i, 1)] sizeWithAttributes:@{NSFontAttributeName: tf}].width + kern; total += wd[i]; }
    CGFloat x = (W2 - total + kern) / 2, ty = H2 / 2 + 22;
    for (NSUInteger i = 0; i < name.length; i++) {
        UILabel *l = [UILabel new]; l.attributedText = IntroText([name substringWithRange:NSMakeRange(i, 1)], 52, UIFontWeightHeavy, 0, 1); [l sizeToFit];
        l.center = CGPointMake(x + l.bounds.size.width / 2, ty); x += wd[i]; l.alpha = 0;
        l.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(1.7, 1.7), CGAffineTransformMakeTranslation(0, -46));
        l.layer.shadowColor = UIColor.blackColor.CGColor; l.layer.shadowRadius = 6; l.layer.shadowOpacity = 0.7; l.layer.shadowOffset = CGSizeZero; [v addSubview:l];
        [UIView animateWithDuration:0.9 delay:0.7 + i * 0.09 usingSpringWithDamping:0.62 initialSpringVelocity:0.5 options:0 animations:^{ l.alpha = 1; l.transform = CGAffineTransformIdentity; } completion:nil];
        CABasicAnimation *wave = [CABasicAnimation animationWithKeyPath:@"shadowRadius"]; wave.fromValue = @4; wave.toValue = @26; wave.duration = 0.7; wave.autoreverses = YES; wave.repeatCount = HUGE_VALF;
        wave.beginTime = CACurrentMediaTime() + 2.0 + i * 0.13; wave.fillMode = kCAFillModeBackwards; [l.layer addAnimation:wave forKey:@"w"];
    }
    UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(W2 / 2, ty + 42, 0, 1.5)]; ln.backgroundColor = W(0.9); ln.layer.shadowColor = UIColor.blackColor.CGColor; ln.layer.shadowRadius = 6; ln.layer.shadowOpacity = 1; ln.layer.shadowOffset = CGSizeZero; [v addSubview:ln];
    UILabel *sub = [UILabel new]; sub.attributedText = IntroText(@"VIDEO STAR  ·  TOOL", 12, UIFontWeightSemibold, 6, 0.62); [sub sizeToFit]; sub.center = CGPointMake(W2 / 2 + 3, ty + 68); sub.alpha = 0; [v addSubview:sub];

    // thanh tiến trình + trạng thái
    CGFloat by = H2 - w.safeAreaInsets.bottom - 92;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(W2 / 2 - 80, by, 160, 2)]; bar.backgroundColor = W(0.14); bar.layer.cornerRadius = 1; bar.alpha = 0; [v addSubview:bar];
    UIView *fill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 2)]; fill.backgroundColor = Pink(); fill.layer.cornerRadius = 1; fill.layer.shadowColor = UIColor.blackColor.CGColor; fill.layer.shadowRadius = 5; fill.layer.shadowOpacity = 1; fill.layer.shadowOffset = CGSizeZero; [bar addSubview:fill];
    UILabel *st = [UILabel new]; st.attributedText = IntroText(@"ĐANG KHỞI ĐỘNG", 10, UIFontWeightSemibold, 3.5, 0.5); [st sizeToFit]; st.center = CGPointMake(W2 / 2 + 2, by + 22); st.alpha = 0; [v addSubview:st];
    UILabel *cr = [UILabel new]; cr.attributedText = IntroText(@"Huy Pham", 11, UIFontWeightMedium, 1.5, 0.36); [cr sizeToFit]; cr.center = CGPointMake(W2 / 2, H2 - w.safeAreaInsets.bottom - 34); cr.alpha = 0; [v addSubview:cr];
    [v addSubview:flash];

    v.alpha = 0; [w addSubview:v];
    [UIView animateWithDuration:0.5 animations:^{ v.alpha = 1; }];
    [UIView animateWithDuration:0.9 delay:1.5 options:UIViewAnimationOptionCurveEaseOut animations:^{ ln.frame = CGRectMake(W2 / 2 - 76, ty + 42, 152, 1.5); } completion:nil];
    [UIView animateWithDuration:0.8 delay:1.7 options:0 animations:^{ sub.alpha = 1; cr.alpha = 1; bar.alpha = 1; st.alpha = 1; } completion:nil];
    [UIView animateWithDuration:3.0 delay:1.9 options:UIViewAnimationOptionCurveEaseInOut animations:^{ fill.frame = CGRectMake(0, 0, 160, 2); } completion:nil];
    After(5.0, ^{ if (closing) return; st.attributedText = IntroText(@"SẴN SÀNG", 10, UIFontWeightHeavy, 3.5, 1); [st sizeToFit]; st.center = CGPointMake(W2 / 2 + 2, by + 22); });
    After(5.5, ^{ dismiss(); });
}

#pragma mark - Khung hình 120 / 144 fps
static BOOL gFpsOK = NO; static int gFdLog = 0;
static NSInteger (*o_selIdx)(id, SEL);
static IMP o_segChg, o_fd;
// App (code Swift trong module chính) chỉ biết 5 mức 24/25/30/50/60: nếu đang chọn ô 120/144 thì báo cho app là ô 60 để không lệch chỉ số
static NSInteger h_selIdx(id self, SEL _cmd) {
    NSInteger r = o_selIdx(self, _cmd);
    if (r >= 5) {
        Dl_info di;
        if (dladdr(__builtin_return_address(0), &di) && di.dli_fname && !strstr(di.dli_fname, "/System/Library/") && !strstr(di.dli_fname, "/usr/lib/")) return 4;
    }
    return r;
}
static void h_segChg(id self, SEL _cmd) {
    NSInteger r = o_selIdx(self, @selector(selectedSegmentIndex));
    gWantFPS = r == 5 ? 120 : (r == 6 ? 144 : 0);
    Log([NSString stringWithFormat:@"[fps] chọn ô %ld -> %d fps", (long)r, gWantFPS]);
    ((void (*)(id, SEL))o_segChg)(self, _cmd);
    if (r >= 5) ((UISegmentedControl *)self).selectedSegmentIndex = r; // giữ hiển thị đúng ô 120/144
}
// Mọi composition video mới có frameDuration chuẩn sẽ được đổi sang 120/144 fps
static void h_fd(id self, SEL _cmd, CMTime t) {
    if (gWantFPS > 0 && t.value > 0 && t.timescale > 0) {
        double f = (double)t.timescale / (double)t.value;
        if (fabs(f - 24) < 0.01 || fabs(f - 25) < 0.01 || fabs(f - 30) < 0.01 || fabs(f - 50) < 0.01 || fabs(f - 60) < 0.01) {
            if (gFdLog++ < 6) Log([NSString stringWithFormat:@"[fps] frameDuration %.0f -> %d fps", f, gWantFPS]);
            t = CMTimeMake(1, gWantFPS); gFdHits++;
        }
    }
    ((void (*)(id, SEL, CMTime))o_fd)(self, _cmd, t);
}
static void FpsInstall(void) {
    if (gFpsOK) return;
    Class pc = objc_getClass("Video_Star.VSFrameRatePicker");
    if (pc && !o_selIdx) {
        o_selIdx = (NSInteger (*)(id, SEL))class_getMethodImplementation([UISegmentedControl class], @selector(selectedSegmentIndex));
        class_addMethod(pc, @selector(selectedSegmentIndex), (IMP)h_selIdx, "q16@0:8");
        HookQR("Video_Star.VSFrameRatePicker", @"segmentChanged", "v16@0:8", (IMP)h_segChg, &o_segChg);
    }
    HookQR("AVMutableVideoComposition", @"setFrameDuration:", NULL, (IMP)h_fd, &o_fd);
    gFpsOK = pc && o_segChg && o_fd;
    Log([NSString stringWithFormat:@"[fps] hook: picker=%d segChg=%d frameDuration=%d", pc != nil, o_segChg != NULL, o_fd != NULL]);
}
static void FpsScan(UIView *v, int d) {
    if (!v || d > 16) return;
    Class pc = objc_getClass("Video_Star.VSFrameRatePicker");
    if (pc && [v isKindOfClass:pc]) {
        UISegmentedControl *sc = (UISegmentedControl *)v;
        if (sc.numberOfSegments == 5 && [[sc titleForSegmentAtIndex:0] isEqualToString:@"24"]) {
            FpsInstall();
            [sc insertSegmentWithTitle:@"120" atIndex:5 animated:NO]; [sc insertSegmentWithTitle:@"144" atIndex:6 animated:NO];
            if (gWantFPS == 120) sc.selectedSegmentIndex = 5; else if (gWantFPS == 144) sc.selectedSegmentIndex = 6;
            Log(@"[fps] đã thêm ô 120 / 144 vào bảng Dự án Mới");
        }
        return;
    }
    for (UIView *sv in v.subviews) FpsScan(sv, d + 1);
}

// Intro vũ trụ: bay tốc độ ánh sáng -> hố đen -> sóng xung kích -> ngôi sao xoay -> tên hiện từng chữ
// Bảng trạng thái khi app đang xuất video (phát hiện qua exportProgress: của VideoReviewEditVC)
static UIView *gExBanner; static UILabel *gExT, *gExS; static CAShapeLayer *gExBar; static CFAbsoluteTime gExLast;
static UILabel *FindExportLabel(UIView *v, int d) {
    if (!v || d > 14 || v == gExBanner || v.hidden || v.alpha < 0.05) return nil;
    if ([v isKindOfClass:[UILabel class]]) { NSString *t = [[(UILabel *)v text] lowercaseString]; if ([t isEqualToString:@"xuất video"] || [t isEqualToString:@"tạo video"] || [t isEqualToString:@"exporting video"]) return (UILabel *)v; }
    for (UIView *c in v.subviews) { UILabel *r = FindExportLabel(c, d + 1); if (r) return r; }
    return nil;
}
static UIProgressView *FindProgressView(UIView *v, int d) {
    if (!v || d > 14 || v == gExBanner) return nil;
    if ([v isKindOfClass:[UIProgressView class]]) return (UIProgressView *)v;
    for (UIView *c in v.subviews) { UIProgressView *r = FindProgressView(c, d + 1); if (r) return r; }
    return nil;
}
static int gExMiss;
static void ExportScan(void) {
    UILabel *hit = nil; UIView *host = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) { hit = FindExportLabel(w, 0); if (hit) { host = w; break; } }
    if (hit) { gExMiss = 0; UIProgressView *pv = FindProgressView(host, 0); ExportBannerUpdate(pv ? pv.progress : -1); }
    else if (gExBanner && ++gExMiss >= 4) { gExMiss = 0; ExportBannerHide(); }
}
static void ExportBannerHide(void) {
    UIView *b = gExBanner; if (!b) { gFdHits = 0; return; } gExBanner = nil; gFdHits = 0;
    [UIView animateWithDuration:0.35 animations:^{ b.alpha = 0; b.transform = CGAffineTransformMakeTranslation(0, -24); } completion:^(BOOL f) { [b removeFromSuperview]; }];
}
static void ExportBannerUpdate(float p) {
    UIWindow *w = KeyWindow(); if (!w) return;
    gExLast = CFAbsoluteTimeGetCurrent();
    if (!gExBanner) {
        CGFloat bw = MIN(w.bounds.size.width - 28, (CGFloat)360), bh = 64;
        UIView *b = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - bw) / 2, w.safeAreaInsets.top + 8, bw, bh)];
        b.backgroundColor = GK(0.5); b.layer.cornerRadius = 22; b.layer.borderWidth = 1; b.layer.borderColor = GW(0.35).CGColor; Glow(b.layer, 16, 0.5); b.userInteractionEnabled = NO;
        UIView *st = StarView(30, [UIColor colorWithWhite:1 alpha:0.9]); st.center = CGPointMake(34, bh / 2); [b addSubview:st];
        gExT = Lbl(@"", F(15, UIFontWeightHeavy), GI(), CGRectMake(62, 10, bw - 80, 20)); gExT.adjustsFontSizeToFitWidth = YES; gExT.minimumScaleFactor = 0.7; [b addSubview:gExT];
        gExS = Lbl(@"", F(11.5, UIFontWeightMedium), GW(0.65), CGRectMake(62, 31, bw - 80, 16)); gExS.adjustsFontSizeToFitWidth = YES; gExS.minimumScaleFactor = 0.7; [b addSubview:gExS];
        UIView *tr = [[UIView alloc] initWithFrame:CGRectMake(62, bh - 12, bw - 84, 3)]; tr.backgroundColor = GW(0.15); tr.layer.cornerRadius = 1.5; [b addSubview:tr];
        gExBar = [CAShapeLayer layer]; gExBar.frame = tr.frame; gExBar.backgroundColor = UIColor.blackColor.CGColor; gExBar.cornerRadius = 1.5; gExBar.anchorPoint = CGPointMake(0, 0.5); gExBar.position = CGPointMake(tr.frame.origin.x, tr.frame.origin.y + 1.5); [b.layer addSublayer:gExBar];
        b.alpha = 0; b.transform = CGAffineTransformMakeTranslation(0, -24); [w addSubview:b]; gExBanner = b;
        [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.5 options:0 animations:^{ b.alpha = 1; b.transform = CGAffineTransformIdentity; } completion:nil];
        // phòng khi app không gọi exportComplete: tự ẩn nếu 8 giây không có tiến độ mới
        [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) { if (!gExBanner || gExBanner != b) { [t invalidate]; return; } if (CFAbsoluteTimeGetCurrent() - gExLast > 8) { [t invalidate]; ExportBannerHide(); } }];
    }
    [w bringSubviewToFront:gExBanner];
    gExT.text = gWantFPS ? [NSString stringWithFormat:@"Đang xuất video · %d fps", gWantFPS] : @"Đang xuất video";
    NSString *pcs = p >= 0 ? [NSString stringWithFormat:@"%d%%", (int)(p * 100)] : @"đang chạy";
    gExS.text = gWantFPS ? (gFdHits > 0 ? [NSString stringWithFormat:@"✓ Đã ép %d fps · %@", gWantFPS, pcs] : [NSString stringWithFormat:@"Chưa áp được %d fps (xem Nhật ký) · %@", gWantFPS, pcs]) : [NSString stringWithFormat:@"FPS theo dự án · %@", pcs];
    [CATransaction begin]; [CATransaction setAnimationDuration:0.25]; gExBar.transform = CATransform3DMakeScale(p >= 0 ? MAX(0.001, MIN(1.0, (double)p)) : 0.35, 1, 1); [CATransaction commit];
}
// Âm thanh intro (tự tổng hợp, khớp từng nhịp): gió vút -> bùm trầm -> chuông pha lê -> tiếng ting từng chữ -> thảm nhạc nhẹ
static SystemSoundID gIntroSnd; static BOOL gIntroSndInit;
static void IntroSound(void) {
    if (!gSoundOn) return;
    if (!gIntroSndInit) {
        gIntroSndInit = YES;
        const double sr = 22050, dur = 3.8; int n = (int)(sr * dur); NSMutableData *pcm = [NSMutableData dataWithLength:n * 2]; int16_t *o = pcm.mutableBytes;
        static const double nt[9][2] = {{0.30, 1046.5}, {0.52, 1318.5}, {0.74, 1568.0}, {0.96, 2093.0}, {1.40, 1568.0}, {1.62, 1318.5}, {1.84, 1568.0}, {2.06, 2093.0}, {2.28, 2637.0}};
        for (int i = 0; i < n; i++) {
            double t = i / sr, x = 0;
            for (int k = 0; k < 9; k++) { double tk = t - nt[k][0]; if (tk > 0 && tk < 1.6) { double f = nt[k][1] * 0.5, env = (1 - exp(-tk * 500)) * exp(-tk * 3.2); x += (sin(2 * M_PI * f * tk) + 0.35 * sin(2 * M_PI * f * 2.76 * tk) * exp(-tk * 9)) * env * 0.15; } }
            if (t > 0.2) { double pe = MIN(1.0, (t - 0.2) * 1.5) * (t > 3.0 ? MAX(0.0, 1 - (t - 3.0) / 0.8) : 1.0); x += (sin(2 * M_PI * 130.81 * t) * 0.6 + sin(2 * M_PI * 164.81 * t) * 0.45 + sin(2 * M_PI * 196.0 * t) * 0.35) * pe * 0.06; }
            if (x > 1) x = 1; else if (x < -1) x = -1;
            o[i] = (int16_t)(x * 0.9 * 32767);
        }
        NSMutableData *w = [NSMutableData data]; uint32_t dl = (uint32_t)pcm.length, rl = 36 + dl, sr32 = (uint32_t)sr, br = sr32 * 2; uint16_t fm = 1, ch = 1, ba = 2, bp = 16; uint32_t sixteen = 16;
        [w appendBytes:"RIFF" length:4]; [w appendBytes:&rl length:4]; [w appendBytes:"WAVEfmt " length:8]; [w appendBytes:&sixteen length:4];
        [w appendBytes:&fm length:2]; [w appendBytes:&ch length:2]; [w appendBytes:&sr32 length:4]; [w appendBytes:&br length:4]; [w appendBytes:&ba length:2]; [w appendBytes:&bp length:2];
        [w appendBytes:"data" length:4]; [w appendBytes:&dl length:4]; [w appendData:pcm];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ndintro.wav"]; [w writeToFile:path atomically:YES];
        AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:path], &gIntroSnd);
    }
    if (gIntroSnd) AudioServicesPlaySystemSound(gIntroSnd);
}
static void ShowIntroCosmic(void) {
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    IntroSound();
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height; CGPoint ctr = CGPointMake(W2 / 2, H2 / 2 - 40);
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.backgroundColor = UIColor.whiteColor; v.clipsToBounds = YES;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v;
    [w addSubview:v];
    __block BOOL closing = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES; if (gIntroSnd) AudioServicesDisposeSystemSoundID(gIntroSnd), gIntroSnd = 0, gIntroSndInit = YES;
        [UIView animateWithDuration:0.7 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.25, 1.25); } completion:^(BOOL f) { [v removeFromSuperview]; gIntro = nil; }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    // 1) sao bay tốc độ ánh sáng từ tâm
    CAEmitterLayer *warp = [CAEmitterLayer layer]; warp.frame = v.bounds; warp.emitterShape = kCAEmitterLayerPoint; warp.emitterPosition = ctr; warp.renderMode = kCAEmitterLayerAdditive;
    CAEmitterCell *wc = [CAEmitterCell emitterCell]; wc.contents = (id)GlyphImage(@"•", 12, UIColor.blackColor).CGImage;
    wc.birthRate = 700; wc.lifetime = 1.3; wc.lifetimeRange = 0.4; wc.velocity = 280; wc.velocityRange = 140; wc.emissionRange = 2 * M_PI; wc.scale = 0.05; wc.scaleSpeed = 0.55; wc.scaleRange = 0.04; wc.alphaSpeed = -0.35;
    wc.yAcceleration = 0; wc.color = UIColor.blackColor.CGColor;
    warp.emitterCells = @[wc]; warp.birthRate = 0; [v.layer addSublayer:warp];
    // 1) hạt sao bị hút vào tâm (nội phá), sau đó bùng nổ ra ngoài
    for (int i = 0; i < 90; i++) {
        CALayer *d = [CALayer layer]; CGFloat dz = 2 + arc4random_uniform(30) / 10.0; d.bounds = CGRectMake(0, 0, dz, dz); d.cornerRadius = dz / 2; d.backgroundColor = UIColor.blackColor.CGColor; d.position = ctr; d.opacity = 0;
        CGFloat ang = arc4random_uniform(6283) / 1000.0, R = MAX(W2, H2) * (0.55 + arc4random_uniform(40) / 100.0); CGPoint p0 = CGPointMake(ctr.x + cos(ang) * R, ctr.y + sin(ang) * R);
        CABasicAnimation *mv = [CABasicAnimation animationWithKeyPath:@"position"]; mv.fromValue = [NSValue valueWithCGPoint:p0]; mv.toValue = [NSValue valueWithCGPoint:ctr];
        CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"]; op.values = @[@0, @1, @1, @0]; op.keyTimes = @[@0, @0.2, @0.85, @1];
        CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[mv, op]; g.duration = 0.9 + arc4random_uniform(40) / 100.0; g.beginTime = CACurrentMediaTime() + arc4random_uniform(40) / 100.0;
        g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]; g.fillMode = kCAFillModeBackwards; [v.layer addSublayer:d]; [d addAnimation:g forKey:@"in"];
        After(2.2, ^{ [d removeFromSuperlayer]; });
    }
    // sao nền nhấp nháy
    CAEmitterLayer *tw = [CAEmitterLayer layer]; tw.frame = v.bounds; tw.emitterShape = kCAEmitterLayerRectangle; tw.emitterPosition = CGPointMake(W2 / 2, H2 / 2); tw.emitterSize = v.bounds.size;
    CAEmitterCell *tc = [CAEmitterCell emitterCell]; tc.contents = (id)GlyphImage(@"✦", 14, UIColor.blackColor).CGImage; tc.birthRate = 9; tc.lifetime = 2.6; tc.lifetimeRange = 1; tc.scale = 0.2; tc.scaleRange = 0.2; tc.alphaSpeed = -0.35; tc.alphaRange = 0.3;
    tw.emitterCells = @[tc]; tw.opacity = 0; [v.layer addSublayer:tw];
    // 2) hố đen
    CGFloat BS = MIN(W2 * 1.15, (CGFloat)460);
    UIImageView *bh = [[UIImageView alloc] initWithImage:BlackHoleImage(BS)]; bh.frame = CGRectMake(0, 0, BS, BS); bh.center = ctr; bh.alpha = 0; bh.transform = CGAffineTransformMakeScale(0.2, 0.2); [v addSubview:bh];
    // 4) ngôi sao xoay
    UIView *st = StarView(66, UIColor.blackColor); st.center = ctr; st.alpha = 0; st.transform = CGAffineTransformMakeScale(0.01, 0.01); st.layer.shadowColor = UIColor.blackColor.CGColor; st.layer.shadowRadius = 18; st.layer.shadowOpacity = 0.9; st.layer.shadowOffset = CGSizeZero; [v addSubview:st];
    // 5) chữ huypham hiện từng chữ
    NSString *name = NDNAME; UIFont *nf = F(27, UIFontWeightHeavy); CGFloat kern = 3;
    NSDictionary *at = @{NSFontAttributeName: nf, NSKernAttributeName: @(kern), NSForegroundColorAttributeName: UIColor.blackColor};
    CGFloat tw2 = [[[NSAttributedString alloc] initWithString:name attributes:at] size].width, x0 = (W2 - tw2 + kern) / 2, ty = ctr.y + BS * 0.34 + 10, cx = x0;
    NSMutableArray *letters = [NSMutableArray array];
    for (NSUInteger i = 0; i < name.length; i++) {
        NSAttributedString *ch = [[NSAttributedString alloc] initWithString:[name substringWithRange:NSMakeRange(i, 1)] attributes:at]; CGSize cs = ch.size;
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(cx, ty, cs.width + 2, cs.height)]; l.attributedText = ch; l.alpha = 0; l.transform = CGAffineTransformMakeTranslation(0, 18);
        l.layer.shadowColor = UIColor.blackColor.CGColor; l.layer.shadowRadius = 10; l.layer.shadowOpacity = 0.8; l.layer.shadowOffset = CGSizeZero; [v addSubview:l]; [letters addObject:l]; cx += cs.width;
    }
    UILabel *sub = [[UILabel alloc] init]; sub.attributedText = [[NSAttributedString alloc] initWithString:@"HUY PHAM TOOL" attributes:@{NSFontAttributeName: F(11, UIFontWeightSemibold), NSKernAttributeName: @4, NSForegroundColorAttributeName: W(0.6)}];
    [sub sizeToFit]; sub.center = CGPointMake(W2 / 2 + 2, ty + 54); sub.alpha = 0; [v addSubview:sub];
    UILabel *hint = Lbl(@"chạm để bỏ qua", F(10.5, UIFontWeightMedium), W(0.3), CGRectMake(0, H2 - 60, W2, 14)); hint.textAlignment = NSTextAlignmentCenter; [v addSubview:hint];

    After(0.5, ^{ [UIView animateWithDuration:1.1 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ bh.alpha = 1; bh.transform = CGAffineTransformIdentity; } completion:nil];
        CABasicAnimation *rot = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; rot.toValue = @(2 * M_PI); rot.duration = 90; rot.repeatCount = HUGE_VALF; [bh.layer addAnimation:rot forKey:@"r"]; });
    After(1.3, ^{ if (closing) return; warp.birthRate = 1; After(0.4, ^{ warp.birthRate = 0; }); tw.opacity = 1;
        UIView *fl = [[UIView alloc] initWithFrame:v.bounds]; fl.backgroundColor = UIColor.blackColor; fl.alpha = 0.35; fl.userInteractionEnabled = NO; [v insertSubview:fl aboveSubview:bh];
        [UIView animateWithDuration:0.6 animations:^{ fl.alpha = 0; } completion:^(BOOL f) { [fl removeFromSuperview]; }];
        Ripple(v, ctr); After(0.2, ^{ Ripple(v, ctr); }); After(0.4, ^{ Ripple(v, ctr); });
        [UIView animateWithDuration:0.9 delay:0 usingSpringWithDamping:0.55 initialSpringVelocity:0.8 options:0 animations:^{ st.alpha = 1; st.transform = CGAffineTransformIdentity; } completion:nil]; });
    After(2.0, ^{ if (closing) return; for (NSUInteger i = 0; i < letters.count; i++) { UILabel *l = letters[i];
            [UIView animateWithDuration:0.55 delay:0.09 * i options:UIViewAnimationOptionCurveEaseOut animations:^{ l.alpha = 1; l.transform = CGAffineTransformIdentity; } completion:nil]; }
        [UIView animateWithDuration:0.8 delay:0.9 options:0 animations:^{ sub.alpha = 1; } completion:nil]; });
    After(4.6, ^{ dismiss(); });
}
// Intro chibi: bé mascot nhảy vào, tên bật lên từng chữ, bông hoa & tim bay
static void ShowIntro(void) {
    // Intro kính trắng trong suốt: lớp mờ phủ app, ngôi sao trắng xoay trong vòng viền sáng chạy, tên Painuzz
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    IntroSound();
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height;
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.clipsToBounds = YES; v.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v; v.alpha = 0; [w addSubview:v];
    UIVisualEffectView *bl = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]]; bl.frame = v.bounds; bl.userInteractionEnabled = NO; bl.alpha = 0.9; [v addSubview:bl];
    __block BOOL closing = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES; if (gIntroSnd) AudioServicesDisposeSystemSoundID(gIntroSnd), gIntroSnd = 0, gIntroSndInit = YES;
        [UIView animateWithDuration:0.45 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.04, 1.04); } completion:^(BOOL f) { [v removeFromSuperview]; if (gIntro == v) gIntro = nil; }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    CGFloat D = 168, cy = H2 * 0.40;
    UIView *disc = [[UIView alloc] initWithFrame:CGRectMake((W2 - D) / 2, cy - D / 2, D, D)]; disc.layer.cornerRadius = D / 2; disc.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];
    disc.layer.borderWidth = 0.6; disc.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor; disc.alpha = 0; disc.transform = CGAffineTransformMakeScale(0.8, 0.8); [v addSubview:disc];
    RunRim(disc.layer, disc.bounds, D / 2, 1.8, 3.6, 0.85);
    RunRim(disc.layer, CGRectInset(disc.bounds, 14, 14), D / 2 - 14, 1.0, 5.2, 0.4);
    UIView *st = StarView(84, [UIColor colorWithWhite:1 alpha:0.9]); st.center = CGPointMake(D / 2, D / 2); [disc addSubview:st];
    NSString *name = NDNAME; NSDictionary *at = @{NSFontAttributeName: F(27, UIFontWeightHeavy), NSKernAttributeName: @3};
    CGFloat tw = [[[NSAttributedString alloc] initWithString:name attributes:at] size].width, lx = (W2 - tw) / 2; NSMutableArray *letters = [NSMutableArray array];
    for (NSUInteger i = 0; i < name.length; i++) {
        NSAttributedString *chr = [[NSAttributedString alloc] initWithString:[name substringWithRange:NSMakeRange(i, 1)] attributes:@{NSFontAttributeName: F(27, UIFontWeightHeavy), NSKernAttributeName: @4, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.9]}]; CGSize cs = chr.size;
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(lx, cy + D / 2 + 26, cs.width + 2, cs.height)]; l.attributedText = chr; l.alpha = 0; l.transform = CGAffineTransformMakeTranslation(0, 14); [v addSubview:l]; [letters addObject:l]; lx += cs.width;
    }
    UILabel *sub = Lbl(@"Huy Pham Tool", F(13, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.5], CGRectMake(0, cy + D / 2 + 74, W2, 18)); sub.textAlignment = NSTextAlignmentCenter; sub.alpha = 0; [v addSubview:sub];
    UILabel *hint = Lbl(@"chạm để vào", F(12, UIFontWeightSemibold), [UIColor colorWithWhite:1 alpha:0.4], CGRectMake(0, H2 - 56, W2, 16)); hint.textAlignment = NSTextAlignmentCenter; hint.alpha = 0; [v addSubview:hint];
    [UIView animateWithDuration:0.5 animations:^{ v.alpha = 1; } completion:nil];
    [UIView animateWithDuration:0.9 delay:0.15 usingSpringWithDamping:0.8 initialSpringVelocity:0.3 options:0 animations:^{ disc.alpha = 1; disc.transform = CGAffineTransformIdentity; } completion:nil];
    After(0.7, ^{
        if (closing) return;
        for (NSUInteger i = 0; i < letters.count; i++) { UILabel *l = letters[i]; [UIView animateWithDuration:0.5 delay:0.07 * i options:UIViewAnimationOptionCurveEaseOut animations:^{ l.alpha = 1; l.transform = CGAffineTransformIdentity; } completion:nil]; }
        [UIView animateWithDuration:0.6 delay:0.5 options:0 animations:^{ sub.alpha = 1; hint.alpha = 1; } completion:nil];
    });
    After(3.8, ^{ dismiss(); });
}


static void ShowKawaiiIntro(void) {
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    IntroSound();
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height;
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.clipsToBounds = YES; v.backgroundColor = TPanelBg();
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v; v.alpha = 0; [w addSubview:v];
    UIView *bg = NDBgMake(w.bounds.size); bg.frame = v.bounds; bg.userInteractionEnabled = NO; [v addSubview:bg];
    // cánh hoa, sao, tim rơi nhẹ
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.emitterPosition = CGPointMake(W2 / 2, -12); em.emitterSize = CGSizeMake(W2 * 1.2, 2); em.emitterShape = kCAEmitterLayerLine; em.frame = v.bounds;
    NSMutableArray *cells = [NSMutableArray array];
    int kinds[4] = {0, 3, 1, 2}; float rates[4] = {3.2f, 0.9f, 0.9f, 1.4f};
    for (int i = 0; i < 4; i++) {
        CAEmitterCell *c = [CAEmitterCell emitterCell]; c.contents = (id)NDGlyphImg(kinds[i], 26, i == 0 ? [UIColor colorWithRed:1 green:0.72 blue:0.84 alpha:1] : (i == 3 ? UIColor.whiteColor : [UIColor colorWithRed:1 green:0.62 blue:0.78 alpha:1])).CGImage;
        c.birthRate = rates[i]; c.lifetime = 11; c.velocity = 46; c.velocityRange = 26; c.yAcceleration = 6; c.emissionLongitude = M_PI_2; c.emissionRange = 0.6;
        c.spin = 0.5; c.spinRange = 1.4; c.scale = 0.7; c.scaleRange = 0.5; [cells addObject:c];
    }
    em.emitterCells = cells; [v.layer addSublayer:em];
    __block BOOL closing = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES; if (gIntroSnd) AudioServicesDisposeSystemSoundID(gIntroSnd), gIntroSnd = 0, gIntroSndInit = YES;
        [UIView animateWithDuration:0.5 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.06, 1.06); } completion:^(BOOL f) { [em removeFromSuperlayer]; [v removeFromSuperview]; if (gIntro == v) gIntro = nil; }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    CGFloat MS = MIN(W2 * 0.62, 250); UIView *mc = NDMascot(MS); mc.center = CGPointMake(W2 / 2, H2 * 0.36); mc.alpha = 0; mc.transform = CGAffineTransformMakeScale(0.4, 0.4); [v addSubview:mc];
    CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bob.fromValue = @-5; bob.toValue = @5; bob.duration = 0.9; bob.autoreverses = YES; bob.repeatCount = HUGE_VALF; bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [mc.layer addAnimation:bob forKey:@"bob"];
    UILabel *ti = Lbl(NDNAME, F(34, UIFontWeightHeavy), TTitleC(), CGRectMake(0, H2 * 0.36 + MS / 2 + 18, W2, 44)); ti.textAlignment = NSTextAlignmentCenter; ti.alpha = 0; ti.transform = CGAffineTransformMakeTranslation(0, 14);
    ti.layer.shadowColor = (TTheme() != 1 ? TA1() : UIColor.whiteColor).CGColor; ti.layer.shadowOpacity = 1; ti.layer.shadowRadius = 4; ti.layer.shadowOffset = CGSizeZero; [v addSubview:ti];
    UILabel *sub = Lbl(@"Click", F(14, UIFontWeightSemibold), TSub(), CGRectMake(0, CGRectGetMaxY(ti.frame) + 2, W2, 20)); sub.textAlignment = NSTextAlignmentCenter; sub.alpha = 0; [v addSubview:sub];
    UILabel *hint = Lbl(@"Click✿", F(13, UIFontWeightSemibold), TSub(), CGRectMake(0, H2 - w.safeAreaInsets.bottom - 56, W2, 18)); hint.textAlignment = NSTextAlignmentCenter; hint.alpha = 0; [v addSubview:hint];
    UILabel *cr = Lbl(@"by Huy Pham", F(11, UIFontWeightMedium), [UIColor colorWithRed:0.85 green:0.60 blue:0.74 alpha:0.9], CGRectMake(0, H2 - w.safeAreaInsets.bottom - 32, W2, 14)); cr.textAlignment = NSTextAlignmentCenter; cr.alpha = 0; [v addSubview:cr];
    [UIView animateWithDuration:0.45 animations:^{ v.alpha = 1; } completion:nil];
    [UIView animateWithDuration:0.8 delay:0.15 usingSpringWithDamping:0.55 initialSpringVelocity:0.6 options:0 animations:^{ mc.alpha = 1; mc.transform = CGAffineTransformIdentity; } completion:nil];
    [UIView animateWithDuration:0.6 delay:0.55 usingSpringWithDamping:0.8 initialSpringVelocity:0.3 options:0 animations:^{ ti.alpha = 1; ti.transform = CGAffineTransformIdentity; } completion:nil];
    [UIView animateWithDuration:0.6 delay:0.95 options:0 animations:^{ sub.alpha = 1; hint.alpha = 1; cr.alpha = 1; } completion:nil];
    After(4.2, ^{ dismiss(); });
}


#pragma mark - Intro đêm đen · mưa + sao băng
static UIImage *NDRainImg(CGFloat len, CGFloat slant, CGFloat alpha) {
    CGSize sz = CGSizeMake(MAX((CGFloat)4, fabs(slant) + 3), len);
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.opaque = NO; f.scale = 3;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat c[8] = {0.75, 0.86, 1, 0, 0.88, 0.95, 1, alpha};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, c, NULL, 2);
        CGContextSetLineWidth(g, 1.1); CGContextSetLineCap(g, kCGLineCapRound);
        CGContextMoveToPoint(g, 1, 0); CGContextAddLineToPoint(g, 1 + slant, len);
        CGContextReplacePathWithStrokedPath(g); CGContextClip(g);
        CGContextDrawLinearGradient(g, gr, CGPointMake(0, 0), CGPointMake(0, len), 0);
        CGGradientRelease(gr); CGColorSpaceRelease(cs);
    }];
}
static CAEmitterLayer *NDRainLayer(CGSize sz, CGFloat len, CGFloat slant, CGFloat alpha, float rate, CGFloat vel) {
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = CGRectMake(0, 0, sz.width, sz.height);
    em.emitterShape = kCAEmitterLayerLine; em.emitterPosition = CGPointMake(sz.width / 2 - 30, -40); em.emitterSize = CGSizeMake(sz.width * 1.5, 1);
    CAEmitterCell *c = [CAEmitterCell emitterCell]; c.contents = (id)NDRainImg(len, slant, alpha).CGImage;
    c.birthRate = rate; c.lifetime = (sz.height + 120) / vel + 0.3; c.velocity = vel; c.velocityRange = vel * 0.22;
    c.emissionLongitude = atan2(len, slant); c.scale = 0.9; c.scaleRange = 0.35; c.alphaRange = 0.3;
    em.emitterCells = @[c]; em.birthRate = 0; return em;
}
// Sao băng: đuôi sáng mờ dần + đầu phát sáng, bay chéo qua màn hình
static void NDMeteor(CALayer *host, CGSize sz, BOOL big) {
    CGFloat L = big ? 220 : 130, ang = 0.50 + arc4random_uniform(30) / 100.0, dist = MAX(sz.width, sz.height) * (big ? 0.9 : 0.6);
    CALayer *m = [CALayer layer]; m.bounds = CGRectMake(0, 0, L, 3); m.opacity = 0;
    CAGradientLayer *tail = [CAGradientLayer layer]; tail.frame = m.bounds; tail.cornerRadius = 1.5; tail.startPoint = CGPointMake(0, 0.5); tail.endPoint = CGPointMake(1, 0.5);
    tail.colors = @[(id)[UIColor colorWithWhite:1 alpha:0].CGColor, (id)[UIColor colorWithRed:0.75 green:0.88 blue:1 alpha:0.55].CGColor, (id)[UIColor colorWithWhite:1 alpha:1].CGColor]; [m addSublayer:tail];
    CALayer *hd = [CALayer layer]; hd.bounds = CGRectMake(0, 0, 7, 7); hd.cornerRadius = 3.5; hd.backgroundColor = UIColor.whiteColor.CGColor; hd.position = CGPointMake(L - 2, 1.5);
    hd.shadowColor = [UIColor colorWithRed:0.7 green:0.86 blue:1 alpha:1].CGColor; hd.shadowRadius = 8; hd.shadowOpacity = 1; hd.shadowOffset = CGSizeZero; [m addSublayer:hd];
    CGPoint p0 = CGPointMake(sz.width * (0.15 + arc4random_uniform(75) / 100.0), -20 + arc4random_uniform((uint32_t)MAX(sz.height * 0.35, (CGFloat)60)));
    CGPoint p1 = CGPointMake(p0.x + cos(ang) * dist, p0.y + sin(ang) * dist);
    m.position = p0; m.transform = CATransform3DMakeRotation(ang, 0, 0, 1); [host addSublayer:m];
    double dur = big ? 1.15 : 0.85;
    CABasicAnimation *mv = [CABasicAnimation animationWithKeyPath:@"position"]; mv.fromValue = [NSValue valueWithCGPoint:p0]; mv.toValue = [NSValue valueWithCGPoint:p1]; mv.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"]; op.values = @[@0, @1, @1, @0]; op.keyTimes = @[@0, @0.12, @0.7, @1];
    CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[mv, op]; g.duration = dur; g.removedOnCompletion = YES;
    [m addAnimation:g forKey:@"m"]; After(dur + 0.1, ^{ [m removeFromSuperlayer]; });
}
// Gợn nước khi mưa rơi xuống đáy màn hình
// Mưa + sao băng trong bảng điều khiển; bật/tắt ở Giao diện > Hiệu ứng
static void NDPanelWeather(UIView *host, CGSize sz) {
    BOOL rain = [UD() objectForKey:@"hp.fx.rain"] ? [UD() boolForKey:@"hp.fx.rain"] : NO;
    BOOL met = [UD() objectForKey:@"hp.fx.meteor"] ? [UD() boolForKey:@"hp.fx.meteor"] : NO;
    if (rain) {
        CAEmitterLayer *far = NDRainLayer(sz, 14, 3, 0.22, 40, 520), *near = NDRainLayer(sz, 28, 6, 0.40, 16, 900);
        far.birthRate = 1; near.birthRate = 1; [host.layer addSublayer:far]; [host.layer addSublayer:near];
    }
    if (met) {
        __weak CALayer *wl = host.layer;
        After(0.4, ^{ CALayer *l = wl; if (l.superlayer) NDMeteor(l, sz, NO); });
        [NSTimer scheduledTimerWithTimeInterval:2.4 repeats:YES block:^(NSTimer *t) {
            CALayer *l = wl; if (!l || !l.superlayer) { [t invalidate]; return; }
            NDMeteor(l, sz, NO);
            if (arc4random_uniform(3) == 0) After(0.35, ^{ CALayer *l2 = wl; if (l2.superlayer) NDMeteor(l2, sz, NO); });
        }];
    }
}
static void NDSplash(CALayer *host, CGSize sz) {
    CGFloat x = arc4random_uniform((uint32_t)sz.width), y = sz.height * (0.86 + arc4random_uniform(12) / 100.0), r = 5 + arc4random_uniform(7);
    CAShapeLayer *p = [CAShapeLayer layer]; p.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r, -r * 0.32, r * 2, r * 0.64)].CGPath; p.position = CGPointMake(x, y);
    p.fillColor = nil; p.strokeColor = [UIColor colorWithRed:0.82 green:0.92 blue:1 alpha:0.7].CGColor; p.lineWidth = 0.8; p.opacity = 0; [host addSublayer:p];
    CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform.scale"]; sc.fromValue = @0.2; sc.toValue = @2.4;
    CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"]; op.fromValue = @0.8; op.toValue = @0;
    CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[sc, op]; g.duration = 0.7; g.removedOnCompletion = YES; [p addAnimation:g forKey:@"s"];
    After(0.75, ^{ [p removeFromSuperlayer]; });
}
static void ShowNightIntro(void) {
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    IntroSound();
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height; CGSize SZ = w.bounds.size;
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.clipsToBounds = YES; v.backgroundColor = UIColor.blackColor;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v; v.alpha = 0; [w addSubview:v];
    // nền trời đêm: sao tĩnh + quầng trăng
    CALayer *sky = [CALayer layer]; sky.frame = v.bounds; sky.contents = (id)CosmosBG(SZ).CGImage; [v.layer addSublayer:sky];
    CAGradientLayer *moon = [CAGradientLayer layer]; moon.type = kCAGradientLayerRadial; moon.frame = CGRectMake(W2 * 0.45, -H2 * 0.18, W2 * 0.9, W2 * 0.9);
    moon.colors = @[(id)[UIColor colorWithRed:0.55 green:0.7 blue:1 alpha:0.20].CGColor, (id)[UIColor colorWithRed:0.4 green:0.5 blue:0.9 alpha:0.06].CGColor, (id)[UIColor colorWithWhite:0 alpha:0].CGColor];
    moon.startPoint = CGPointMake(0.5, 0.5); moon.endPoint = CGPointMake(1, 1); [v.layer addSublayer:moon];
    CABasicAnimation *mp = [CABasicAnimation animationWithKeyPath:@"opacity"]; mp.fromValue = @0.55; mp.toValue = @1; mp.duration = 2.6; mp.autoreverses = YES; mp.repeatCount = HUGE_VALF; mp.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [moon addAnimation:mp forKey:@"p"];
    // sao nhấp nháy
    CAEmitterLayer *tw = [CAEmitterLayer layer]; tw.frame = v.bounds; tw.emitterShape = kCAEmitterLayerRectangle; tw.emitterPosition = CGPointMake(W2 / 2, H2 / 2); tw.emitterSize = SZ;
    CAEmitterCell *tc = [CAEmitterCell emitterCell]; tc.contents = (id)GlyphImage(@"✦", 14, UIColor.whiteColor).CGImage; tc.birthRate = 12; tc.lifetime = 3.2; tc.lifetimeRange = 1.2; tc.scale = 0.22; tc.scaleRange = 0.2; tc.alphaSpeed = -0.32; tc.alphaRange = 0.3; tc.color = [UIColor colorWithRed:0.85 green:0.92 blue:1 alpha:0.9].CGColor;
    tw.emitterCells = @[tc]; [v.layer addSublayer:tw];
    // 2 tầng mưa (xa mờ nhỏ + gần sáng dài) để có chiều sâu
    CAEmitterLayer *rainFar = NDRainLayer(SZ, 16, 4, 0.28, 95, 520), *rainNear = NDRainLayer(SZ, 36, 9, 0.6, 55, 980);
    [v.layer addSublayer:rainFar]; [v.layer addSublayer:rainNear];
    // lớp sương mù đáy màn hình
    CAGradientLayer *mist = [CAGradientLayer layer]; mist.frame = CGRectMake(0, H2 * 0.62, W2, H2 * 0.38); mist.colors = @[(id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)[UIColor colorWithRed:0.30 green:0.38 blue:0.60 alpha:0.20].CGColor]; [v.layer addSublayer:mist];
    // chớp sáng
    UIView *flash = [[UIView alloc] initWithFrame:v.bounds]; flash.backgroundColor = [UIColor colorWithRed:0.8 green:0.9 blue:1 alpha:1]; flash.alpha = 0; flash.userInteractionEnabled = NO; [v addSubview:flash];
    __block BOOL closing = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES; if (gIntroSnd) AudioServicesDisposeSystemSoundID(gIntroSnd), gIntroSnd = 0, gIntroSndInit = YES;
        [UIView animateWithDuration:0.7 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.08, 1.08); } completion:^(BOOL f) { [v removeFromSuperview]; if (gIntro == v) gIntro = nil; }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    // trung tâm: vòng sáng chạy + ngôi sao xoay
    CGFloat D = 150, cy = H2 * 0.38;
    UIView *disc = [[UIView alloc] initWithFrame:CGRectMake((W2 - D) / 2, cy - D / 2, D, D)]; disc.layer.cornerRadius = D / 2; disc.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55]; disc.userInteractionEnabled = NO;
    disc.layer.borderWidth = 0.7; disc.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor; disc.alpha = 0; disc.transform = CGAffineTransformMakeScale(0.5, 0.5);
    disc.layer.shadowColor = [UIColor colorWithRed:0.6 green:0.78 blue:1 alpha:1].CGColor; disc.layer.shadowRadius = 26; disc.layer.shadowOpacity = 0.55; disc.layer.shadowOffset = CGSizeZero; [v addSubview:disc];
    CABasicAnimation *gl = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"]; gl.fromValue = @0.25; gl.toValue = @0.8; gl.duration = 1.6; gl.autoreverses = YES; gl.repeatCount = HUGE_VALF; [disc.layer addAnimation:gl forKey:@"g"];
    RunRim(disc.layer, disc.bounds, D / 2, 1.8, 3.2, 0.95); RunRim(disc.layer, CGRectInset(disc.bounds, 14, 14), D / 2 - 14, 1.0, 5.0, 0.45);
    UIView *st = StarView(78, UIColor.whiteColor); st.center = CGPointMake(D / 2, D / 2); st.layer.shadowColor = UIColor.whiteColor.CGColor; st.layer.shadowRadius = 14; st.layer.shadowOpacity = 0.9; st.layer.shadowOffset = CGSizeZero; [disc addSubview:st];
    // tên: từng chữ rơi vào như giọt mưa
    NSString *name = NDNAME; UIFont *nf = F(30, UIFontWeightHeavy);
    NSDictionary *at = @{NSFontAttributeName: nf, NSKernAttributeName: @4, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.82]};
    NSAttributedString *full = [[NSAttributedString alloc] initWithString:name attributes:at]; CGSize fs = full.size;
    CGFloat lx = (W2 - fs.width) / 2, ty = cy + D / 2 + 34, cx = lx; NSMutableArray *letters = [NSMutableArray array];
    for (NSUInteger i = 0; i < name.length; i++) {
        NSAttributedString *ch = [[NSAttributedString alloc] initWithString:[name substringWithRange:NSMakeRange(i, 1)] attributes:at]; CGSize cs = ch.size;
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(cx, ty, cs.width + 2, cs.height)]; l.attributedText = ch; l.alpha = 0; l.transform = CGAffineTransformMakeTranslation(0, -34);
        l.layer.shadowColor = [UIColor colorWithRed:0.65 green:0.82 blue:1 alpha:1].CGColor; l.layer.shadowRadius = 12; l.layer.shadowOpacity = 0.85; l.layer.shadowOffset = CGSizeZero; [v addSubview:l]; [letters addObject:l]; cx += cs.width;
    }
    // ánh sáng quét qua tên (shimmer)
    CAGradientLayer *sh = [CAGradientLayer layer]; sh.frame = CGRectMake(lx, ty, fs.width + 2, fs.height); sh.startPoint = CGPointMake(0, 0.5); sh.endPoint = CGPointMake(1, 0.5);
    sh.colors = @[(id)[UIColor colorWithWhite:1 alpha:0].CGColor, (id)[UIColor colorWithWhite:1 alpha:1].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor]; sh.locations = @[@(-0.4), @(-0.2), @0];
    CATextLayer *mk = [CATextLayer new]; mk.frame = CGRectMake(0, 0, fs.width + 2, fs.height); mk.contentsScale = UIScreen.mainScreen.scale; mk.string = [[NSAttributedString alloc] initWithString:name attributes:@{NSFontAttributeName: nf, NSKernAttributeName: @4, NSForegroundColorAttributeName: UIColor.whiteColor}]; sh.mask = mk; sh.opacity = 0; [v.layer addSublayer:sh];
    UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(W2 / 2, ty + fs.height + 8, 0, 1.2)]; ln.backgroundColor = [UIColor colorWithRed:0.75 green:0.88 blue:1 alpha:0.9]; ln.layer.shadowColor = ln.backgroundColor.CGColor; ln.layer.shadowOpacity = 1; ln.layer.shadowRadius = 5; ln.layer.shadowOffset = CGSizeZero; [v addSubview:ln];
    UILabel *sub = [[UILabel alloc] init]; sub.attributedText = [[NSAttributedString alloc] initWithString:@"QR  ·  THAY MEDIA  ·  THƯ VIỆN" attributes:@{NSFontAttributeName: F(11, UIFontWeightSemibold), NSKernAttributeName: @3, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.55]}];
    [sub sizeToFit]; sub.center = CGPointMake(W2 / 2 + 1, ty + fs.height + 32); sub.alpha = 0; [v addSubview:sub];
    UILabel *hint = Lbl(@"chạm để vào", F(12, UIFontWeightSemibold), [UIColor colorWithWhite:1 alpha:0.45], CGRectMake(0, H2 - w.safeAreaInsets.bottom - 58, W2, 16)); hint.textAlignment = NSTextAlignmentCenter; hint.alpha = 0; [v addSubview:hint];
    UILabel *cr = Lbl(@"by Huy Pham", F(11, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.35], CGRectMake(0, H2 - w.safeAreaInsets.bottom - 36, W2, 14)); cr.textAlignment = NSTextAlignmentCenter; cr.alpha = 0; [v addSubview:cr];
    // ---- dòng thời gian
    [UIView animateWithDuration:0.6 animations:^{ v.alpha = 1; }];
    BOOL rainEnabled = [UD() objectForKey:@"hp.fx.rain"] ? [UD() boolForKey:@"hp.fx.rain"] : NO;
    BOOL meteorEnabled = [UD() objectForKey:@"hp.fx.meteor"] ? [UD() boolForKey:@"hp.fx.meteor"] : NO;
    [CATransaction begin]; [CATransaction setAnimationDuration:1.2]; rainFar.birthRate = rainEnabled ? 1 : 0; rainNear.birthRate = rainEnabled ? 1 : 0; [CATransaction commit];
    [UIView animateWithDuration:1.0 delay:0.25 usingSpringWithDamping:0.62 initialSpringVelocity:0.5 options:0 animations:^{ disc.alpha = 1; disc.transform = CGAffineTransformIdentity; } completion:nil];
    After(0.5, ^{ if (!closing && meteorEnabled) NDMeteor(v.layer, SZ, YES); });
    After(1.3, ^{ if (closing) return;
        for (NSUInteger i = 0; i < letters.count; i++) { UILabel *l = letters[i];
            [UIView animateWithDuration:0.7 delay:0.075 * i usingSpringWithDamping:0.55 initialSpringVelocity:0.6 options:0 animations:^{ l.alpha = 1; l.transform = CGAffineTransformIdentity; } completion:nil]; }
        [UIView animateWithDuration:0.7 delay:0.9 options:UIViewAnimationOptionCurveEaseOut animations:^{ ln.frame = CGRectMake(W2 / 2 - 60, ln.frame.origin.y, 120, 1.2); } completion:nil];
        [UIView animateWithDuration:0.7 delay:1.1 options:0 animations:^{ sub.alpha = 1; hint.alpha = 1; cr.alpha = 1; } completion:nil]; });
    After(2.5, ^{ if (closing) return; sh.opacity = 1;
        CABasicAnimation *sw = [CABasicAnimation animationWithKeyPath:@"locations"]; sw.fromValue = @[@(-0.4), @(-0.2), @0]; sw.toValue = @[@1, @1.2, @1.4]; sw.duration = 1.4; sw.repeatCount = HUGE_VALF; sw.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [sh addAnimation:sw forKey:@"sw"]; });
    // sao băng liên tục + gợn mưa + chớp sáng ngẫu nhiên
    __block void (^loopM)(void) = ^{};
    loopM = ^{ if (closing) { loopM = nil; return; } if ([UD() objectForKey:@"hp.fx.meteor"] ? [UD() boolForKey:@"hp.fx.meteor"] : NO) NDMeteor(v.layer, SZ, arc4random_uniform(3) == 0); After(0.55 + arc4random_uniform(110) / 100.0, ^{ if (loopM) loopM(); }); };
    After(1.0, ^{ if (loopM) loopM(); });
    __block void (^loopS)(void) = ^{};
    loopS = ^{ if (closing) { loopS = nil; return; } if ([UD() objectForKey:@"hp.fx.rain"] ? [UD() boolForKey:@"hp.fx.rain"] : NO) NDSplash(v.layer, SZ); After(0.07 + arc4random_uniform(10) / 100.0, ^{ if (loopS) loopS(); }); };
    After(0.9, ^{ if (loopS) loopS(); });
    void (^bolt)(void) = ^{ if (closing) return; [UIView animateWithDuration:0.06 animations:^{ flash.alpha = 0.22; } completion:^(BOOL f) { [UIView animateWithDuration:0.5 animations:^{ flash.alpha = 0; }]; }]; };
    After(1.9, bolt); After(3.4, bolt);
    After(5.4, ^{ dismiss(); });
}

static void ShowUI(void) {
    UIWindow *w = KeyWindow();
    if (!w) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ShowUI(); }); return; }
    SettingsLoad(); NDFontsLoad();
    [[NSFileManager defaultManager] removeItemAtPath:NDMascotPath() error:nil];   // bỏ hình nhân vật tự chọn cũ
    [[NDUI shared] installIn:w];
    { static BOOL shown; if (!shown) { shown = YES; After(0.4, ^{ @try { ShowNightIntro(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[intro] lỗi: %@", e]); } }); } }
    [NSTimer scheduledTimerWithTimeInterval:0.6 repeats:YES block:^(NSTimer *t) { if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return; @try { static int tk; BOOL bc = tk < 3; if (bc) Log([NSString stringWithFormat:@"[tick %d] fps", tk]); if (bc) Log(@"[tick] export"); ExportScan(); if (bc) Log(@"[tick] nút"); NativeScan(); if (bc) Log(@"[tick] xong"); tk++; } @catch (NSException *e) { Log([NSString stringWithFormat:@"[lỗi] timer: %@", e]); } }];
    { static BOOL once; if (!once) { once = YES; __block void (^poll)(void) = nil; poll = ^{ if (gIntro) { After(0.4, poll); return; } poll = nil; if (!gPanel && !HPKeyOK()) NDMenuShow(); }; After(1.2, poll); } }
    [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) {
        NDUI *u = [NDUI shared];
        if (!gIntro && !gCover && u.overlay.hidden && u.fab.superview) [u.fab.superview bringSubviewToFront:u.fab];
    }];
}

static void SysInfo(void) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    Log([NSString stringWithFormat:@"[sys] iOS %@ | %@ %@ (%@) | %@", UIDevice.currentDevice.systemVersion, info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"], info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"], NSBundle.mainBundle.bundleIdentifier]);
}
static void InstallAll(int tryNo) {
    @try { InstallQRRecorder(); InstallSetupHook(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[hook] lỗi: %@", e]); }
    // class có thể nạp muộn: thử lại vài lần đến khi đủ hook
    BOOL ok = gSetupHooked && o_read && o_imp && o_start && o_new;
    if (!ok && tryNo < 12) After(0.5, ^{ InstallAll(tryNo + 1); });
}
static NSUncaughtExceptionHandler *gPrevEH;
static void NDExcHandler(NSException *e) {
    @try { NSString *l = [NSString stringWithFormat:@"[văng] %@: %@\n%@\n", e.name, e.reason, [e.callStackSymbols.firstObject description] ?: @""]; if (gLog) [gLog appendString:l]; [l writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"nd_lastcrash.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; } @catch (NSException *x) {}
    if (gPrevEH) gPrevEH(e);
}
static int gSigFD = -1;
static void NDSigHandler(int sig) {
    char b[64]; int n = snprintf(b, sizeof b, "\n[văng] tín hiệu %d\n", sig);
    if (gSigFD >= 0) { write(gSigFD, b, n); void *bt[48]; int c = backtrace(bt, 48); backtrace_symbols_fd(bt, c, gSigFD); fsync(gSigFD); }
    signal(sig, SIG_DFL); raise(sig);
}
static void NDInstallSignals(void) {
    @try { gSigFD = open([NDDocFile(@"huypham_live.txt") fileSystemRepresentation], O_WRONLY | O_APPEND | O_CREAT, 0644);
        int sigs[] = {SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE, SIGTRAP}; for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) signal(sigs[i], NDSigHandler); } @catch (NSException *e) {}
}
static void NDCompat(void) {
    NSArray *chk = @[@[@"VideoReviewEditVC", @"seekToNextScene"], @[@"VideoReviewEditVC", @"seekToPreviousScene"], @[@"MultiLayerWizEffectVC", @"selectLayerNum:flash:"],
                     @[@"MultiLayerEngine", @"setupImage:layerNum:layerType:clearMask:"], @[@"MultiLayerEngine", @"setupVideoLayer:forLayer:withInitialVolume:multiCheck:"], @[@"MultiLayerLayer", @"is3DLayer"]];
    NSMutableArray *miss = [NSMutableArray array];
    for (NSArray *c in chk) { Class k = NSClassFromString(c[0]); if (!k) { [miss addObject:[c[0] stringByAppendingString:@" (không có class)"]]; continue; } if (![k instancesRespondToSelector:NSSelectorFromString(c[1])]) [miss addObject:[NSString stringWithFormat:@"%@.%@", c[0], c[1]]]; }
    Log([NSString stringWithFormat:@"[compat] %@", miss.count ? [@"thiếu: " stringByAppendingString:[miss componentsJoinedByString:@", "]] : @"đủ hàm cần thiết"]);
    if (miss.count) QuickToast(@"Bản Video Star này thiếu vài hàm, một số chức năng có thể không chạy. Gửi Nhật ký cho tác giả.");
}
__attribute__((constructor)) static void ndInit(void) {
    // chống văng lặp: nếu 2 lần mở liên tiếp app tắt trong vài giây đầu thì lần này chạy "an toàn" (không hook gì cả)
    @try { NSFileManager *fm = NSFileManager.defaultManager; NSString *lv = NDDocFile(@"huypham_live.txt"), *pv = NDDocFile(@"huypham_prev.txt");
        if ([fm fileExistsAtPath:lv]) { [fm removeItemAtPath:pv error:nil]; [fm moveItemAtPath:lv toPath:pv error:nil]; } } @catch (NSException *e) {}
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSInteger crashes = [d boolForKey:@"nd.pending"] ? [d integerForKey:@"nd.crash"] + 1 : 0;
    BOOL safe = crashes >= 2;
    [d setInteger:safe ? 0 : crashes forKey:@"nd.crash"]; [d setBool:!safe forKey:@"nd.pending"]; [d synchronize];
    gPrevEH = NSGetUncaughtExceptionHandler(); NSSetUncaughtExceptionHandler(&NDExcHandler);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [d setBool:NO forKey:@"nd.pending"]; [d setInteger:0 forKey:@"nd.crash"]; [d synchronize]; });
    if (safe) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ @try { QuickToast(@"Chế độ an toàn: tool tạm tắt vì app vừa văng 2 lần. Mở lại app để dùng bình thường."); } @catch (NSException *e) {} });
        return;
    }
    NDInstallSignals();
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { Log([NSString stringWithFormat:@"[mem] iOS cảnh báo bộ nhớ, còn %.0f MB", os_proc_available_memory() / 1048576.0]); }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ @try { NDCompat(); } @catch (NSException *e) {} });
    @try { SysInfo(); InstallAll(0); HistLoad(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[lỗi] hook sớm: %@", e]); }
    dispatch_async(dispatch_get_main_queue(), ^{ @try { ShowUI(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[lỗi] khởi động: %@", e]); } });
}
