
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
    return;   // đã bỏ lịch sử
    if (![code isKindOfClass:[NSString class]] || !code.length) return;
    NSMutableDictionary *e = HistFind(code);
    if (e) { e[@"n"] = @([e[@"n"] integerValue] + 1); [gHist removeObject:e]; }
    else e = [@{@"code": code, @"n": @1} mutableCopy];
    e[@"ts"] = @([[NSDate date] timeIntervalSince1970]); e[@"scene"] = @(scene);
    [gHist insertObject:e atIndex:0];
    while (gHist.count > 500) { ImgRemove(gHist.lastObject[@"code"]); [gHist removeLastObject]; }
    if ([gLastImgCode isEqualToString:code] && gLastImg) SaveImg(code, gLastImg);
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
static void h_imp(id self, SEL _cmd, id a, id b) {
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
    if (gArm && !gFilling && [image isKindOfClass:[UIImage class]]) {
        // bảng của app có thể định gắn ảnh vào lớp rỗng / lớp màu (thường là layer 1) -> chuyển sang lớp ảnh thật đầu tiên
        unsigned long long tn = num; long long tt = type; int rd = NDRedirect(self, num, NO, &tn, &tt);
        if (rd == 2) {
            Log(@"[fill] app định nhập vào lớp rỗng/lớp màu và không có lớp ảnh nào -> bỏ qua");
            gArm = NO; SetProg(nil); QuickToast(@"Không có lớp ảnh nào để nhập (lớp rỗng và lớp màu được bỏ qua)");
            void (^cb2)(UIImage *) = gCapCB; gCapCB = nil; if (cb2) cb2((UIImage *)image);
            return nil;
        }
        if (rd == 1) { Log([NSString stringWithFormat:@"[fill] lớp %llu rỗng/màu -> nhập vào lớp ảnh %llu", num + 1, tn + 1]); num = tn; type = tt; }
    }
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
// Lớp rỗng: không có ảnh, hoặc ảnh trong suốt hoàn toàn -> không nhập media vào
static BOOL NDLayerBlank(id L) {
    @try {
        id g = Obj(L, @"imageGenerator"); if (!g) return YES;
        id im = Obj(g, @"layerImage");
        if (![im isKindOfClass:[UIImage class]]) return YES;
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
// 0 rỗng, 1 3D, 2 layer ảnh, 3 loại khác (vẽ/GIF/Zaps/overlay/video), -1 không phải layer
static int Classify(id L) {
    if (![L respondsToSelector:NSSelectorFromString(@"layerNum")]) return -1;
    NDDumpProps(L, "layer"); NDDumpProps(Obj(L, @"imageGenerator"), "gen");
    if (Bool(L, @"isNullLayer")) return 0;
    if (Bool(L, @"isEmptyLayer") || Bool(L, @"isEmpty") || Bool(L, @"isBlankLayer")) return 0;
    if (Bool(L, @"is3DLayer")) return 1;
    id g = Obj(L, @"imageGenerator");
    if (!g) return 3;
    if (Obj(g, @"layerDrawing") || Obj(g, @"layerZaps") || Obj(g, @"layerGIF") || Obj(g, @"layerOverlay")) return 3;
    if (Obj(g, @"player") || Obj(g, @"playerItem")) return 3;
    if ([Obj(g, @"asset") isKindOfClass:[AVAsset class]]) return 3;
    if (NDLayerBlank(L)) { Log([NSString stringWithFormat:@"[fill] lớp %lld rỗng (không có ảnh) -> bỏ qua", Num(L, @"layerNum") + 1]); return 0; }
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
    @try {
        id g = Obj(L, @"imageGenerator"); if (!g) return NO;
        for (NSString *k in @[@"isColorLayer", @"isSolidColor", @"isSolidColorLayer", @"isColourLayer", @"isColorOnly"]) if (Bool(L, k) || Bool(g, k)) return YES;
        id im = Obj(g, @"layerImage"); if (![im isKindOfClass:[UIImage class]]) return NO;
        CGImageRef cg = ((UIImage *)im).CGImage; if (!cg) return NO;
        if (CGImageGetWidth(cg) <= 4 && CGImageGetHeight(cg) <= 4) return YES;
        return NDUniformImage(cg);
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
    if (c == 3) { if (!allowVid) return NO; id g = Obj(L, @"imageGenerator"); return [Obj(g, @"asset") isKindOfClass:[AVAsset class]]; }
    if (ty == 9 || NDIsSolid(L)) return NO;
    for (NSString *q in @[@"gifExistsOnLayerNum:", @"drawingExistsOnLayerNum:", @"zapsObjectExistsOnLayerNum:", @"overlayObjectExistsOnLayerNum:", @"particlesExistOnLayerNum:"]) if (EngHas(eng, q, ln)) return NO;
    return YES;
}
// 0: lớp num dùng được (hoặc không biết) · 1: lớp num rỗng/màu, đã chọn lớp ảnh khác (outN/outT) · 2: không có lớp nào để nhập
static int NDRedirect(id eng, unsigned long long num, BOOL vid, unsigned long long *outN, long long *outT) {
    Ivar iv = class_getInstanceVariable([eng class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(eng, iv) copy] : nil;
    if (!layers.count) return 0;
    BOOL bad = NO, found = NO; id first = nil;
    for (id L in layers) {
        int c = Classify(L); if (c < 0) continue;
        unsigned long long ln = (unsigned long long)Num(L, @"layerNum");
        if (ln == num) {
            found = YES;
            if (c == 0 || (c == 2 && ((int)Num(L, @"layerType") == 9 || NDIsSolid(L)))) bad = YES;
        } else if (!first && NDFillable(eng, L, vid)) first = L;
    }
    if (!found || !bad) return 0;
    if (!first) return 2;
    *outN = (unsigned long long)Num(first, @"layerNum"); *outT = Num(first, @"layerType");
    return 1;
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
    if (gArm && !gFilling && asset) {
        unsigned long long tn = num; long long tt = 0; int rd = NDRedirect(self, num, YES, &tn, &tt);
        if (rd == 2) {
            Log(@"[fill] app định nhập video vào lớp rỗng/lớp màu và không có lớp nào hợp lệ -> bỏ qua");
            gArm = NO; SetProg(nil); QuickToast(@"Không có lớp nào để nhập (lớp rỗng và lớp màu được bỏ qua)");
            void (^cb2)(UIImage *) = gCapCB; gCapCB = nil; if (cb2) cb2(nil);
            return nil;
        }
        if (rd == 1) { Log([NSString stringWithFormat:@"[fill] lớp %llu rỗng/màu -> nhập video vào lớp %llu", num + 1, tn + 1]); num = tn; }
    }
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
static int TTheme(void) { return [UD() objectForKey:@"nd.theme"] ? (int)[UD() integerForKey:@"nd.theme"] : 2; }   // 0 = đen, 1 = dễ thương, 2 = Liquid Glass
static BOOL TGlass(void) { return TTheme() == 2; }
static UIColor *HexC(uint32_t h) { return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:1]; }
static NSArray *TPresets(void) {
    return @[@[@"Hồng kẹo", @0xE8558F, @0xFFB3D1], @[@"Neon xanh", @0x27D3FF, @0x7B5CFF], @[@"Tím mộng mơ", @0xA874FF, @0xFF8AD8], @[@"Hoàng hôn", @0xFF8A4C, @0xFF4F8B],
             @[@"Bạc hà", @0x2FCFA0, @0x7BD8FF], @[@"Đỏ lửa", @0xFF3B4E, @0xFF9A3C], @[@"Vàng kim", @0xF2B01E, @0xFFE08A], @[@"Xanh biển", @0x2E8BFF, @0x31E0D0],
             @[@"Xanh lá", @0x3FD068, @0xC8F560], @[@"Trắng bạc", @0xDDE3EE, @0x8A96AD]];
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
static int TFx(void) { NSString *k = [NSString stringWithFormat:@"nd.fx.%d", TTheme()]; return [UD() objectForKey:k] ? (int)[UD() integerForKey:k] : (TTheme() == 0 ? 14 : (TTheme() == 2 ? 10 : 5)); }   // 1 rơi, 2 viền chạy, 4 họa tiết, 8 phát sáng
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
static void ShowLogGlass(void) {
    UIWindow *w = KeyWindow(); if (!w) return;
    UIView *dim = [[UIView alloc] initWithFrame:w.bounds]; dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35]; dim.alpha = 0;
    CGFloat cw = MIN(w.bounds.size.width - 32, 420), ch = MIN(w.bounds.size.height - 160, 560);
    UIView *c = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - cw) / 2, (w.bounds.size.height - ch) / 2, cw, ch)]; c.layer.cornerRadius = 28;
    UIVisualEffectView *ef = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]]; ef.frame = c.bounds; ef.layer.cornerRadius = 28; ef.clipsToBounds = YES; ef.alpha = 0.85; [c addSubview:ef];
    c.layer.borderWidth = 0.6; c.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.16].CGColor; RunRim(c.layer, c.bounds, 28, 1.4, 5.5, 0.7);
    [c addSubview:Lbl(@"Nhật ký Huy Pham Tool", F(18, UIFontWeightHeavy), GI(), CGRectMake(20, 16, cw - 40, 24))];
    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(14, 48, cw - 28, ch - 48 - 64)]; tv.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05]; tv.layer.cornerRadius = 16; tv.editable = NO;
    tv.textColor = [UIColor colorWithWhite:1 alpha:0.82]; tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular]; tv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    NSString *txt = gLog.length ? gLog : @"(trống)"; if (txt.length > 9000) txt = [txt substringFromIndex:txt.length - 9000];
    NSString *prev = [NSString stringWithContentsOfFile:NDDocFile(@"huypham_prev.txt") encoding:NSUTF8StringEncoding error:nil];
    if (prev.length) { if (prev.length > 3500) prev = [prev substringFromIndex:prev.length - 3500]; txt = [NSString stringWithFormat:@"=== LẦN CHẠY TRƯỚC (cuối) ===\n%@\n=== LẦN NÀY ===\n%@", prev, txt]; }
    tv.text = txt; [c addSubview:tv];
    void (^close)(void) = ^{ [UIView animateWithDuration:0.2 animations:^{ dim.alpha = 0; } completion:^(BOOL f) { [dim removeFromSuperview]; }]; };
    UIButton *cp = [UIButton buttonWithType:UIButtonTypeSystem]; cp.frame = CGRectMake(14, ch - 54, (cw - 38) / 2, 40); cp.layer.cornerRadius = 20; cp.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08]; cp.layer.borderWidth = 0.6; cp.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;
    [cp setTitle:@"Chép" forState:UIControlStateNormal]; [cp setTitleColor:GI() forState:UIControlStateNormal]; cp.titleLabel.font = F(14, UIFontWeightBold);
    NDAdd(cp, ^(UIAction *a) { UIPasteboard.generalPasteboard.string = tv.text ?: @""; [cp setTitle:@"Đã chép" forState:UIControlStateNormal]; });
    UIButton *cl = [UIButton buttonWithType:UIButtonTypeSystem]; cl.frame = CGRectMake(24 + (cw - 38) / 2, ch - 54, (cw - 38) / 2, 40); cl.layer.cornerRadius = 20; cl.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18];
    [cl setTitle:@"Đóng" forState:UIControlStateNormal]; [cl setTitleColor:GI() forState:UIControlStateNormal]; cl.titleLabel.font = F(14, UIFontWeightHeavy);
    NDAdd(cl, ^(UIAction *a) { close(); });
    [c addSubview:cp]; [c addSubview:cl]; [dim addSubview:c]; [w addSubview:dim];
    [UIView animateWithDuration:0.25 animations:^{ dim.alpha = 1; } completion:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ if (tv.text.length) [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)]; });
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
// Nhân vật riêng của tool: bé "mochi" tròn trắng, má hồng, mắt cười, cài hoa, hai trái tim, dây chuyền dâu
static NSString *NDMascotPath(void) { return NDDocFile(@"huypham_mascot.png"); }
static UIView *NDMascot(CGFloat S) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    UIImage *custom = [UIImage imageWithContentsOfFile:NDMascotPath()];
    if (custom) {   // nhân vật do người dùng chọn
        UIImageView *iv = [[UIImageView alloc] initWithImage:custom]; iv.frame = v.bounds; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = S * 0.22;
        iv.layer.borderWidth = MAX(1.5, S * 0.014); iv.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.95].CGColor;
        v.layer.shadowColor = [UIColor colorWithRed:1 green:0.55 blue:0.75 alpha:1].CGColor; v.layer.shadowOpacity = 0.4; v.layer.shadowRadius = S * 0.05; v.layer.shadowOffset = CGSizeMake(0, S * 0.02);
        [v addSubview:iv]; return v;
    }
    CGFloat u = S / 200.0;
    UIColor *pinkEdge = [UIColor colorWithRed:1 green:0.72 blue:0.84 alpha:1], *ink = [UIColor colorWithRed:0.40 green:0.20 blue:0.32 alpha:1];
    CAShapeLayer *(^oval)(CGRect, UIColor *) = ^CAShapeLayer *(CGRect r, UIColor *c) {
        CAShapeLayer *l = [CAShapeLayer layer]; l.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(r.origin.x * u, r.origin.y * u, r.size.width * u, r.size.height * u)].CGPath; l.fillColor = c.CGColor; [v.layer addSublayer:l]; return l; };
    void (^glyph)(int, CGFloat, CGFloat, CGFloat, UIColor *) = ^(int kind, CGFloat cx, CGFloat cy, CGFloat sz, UIColor *c) {
        CALayer *g = [CALayer layer]; g.contents = (id)NDGlyphImg(kind, 64, c).CGImage; g.frame = CGRectMake((cx - sz / 2) * u, (cy - sz / 2) * u, sz * u, sz * u); [v.layer addSublayer:g]; };
    // bóng dưới chân
    oval(CGRectMake(44, 178, 112, 12), [UIColor colorWithRed:0.9 green:0.5 blue:0.7 alpha:0.2]);
    // "Mây Kẹo": thân đám mây hồng-trắng (viền hồng = vòng tròn to hơn đặt dưới)
    CGFloat cc[5][3] = {{58, 128, 38}, {100, 112, 50}, {144, 128, 38}, {100, 144, 42}, {78, 100, 32}};
    for (int pass = 0; pass < 2; pass++) for (int i = 0; i < 5; i++) {
        CGFloat r = cc[i][2] + (pass == 0 ? 3.5 : 0);
        CAShapeLayer *c = oval(CGRectMake(cc[i][0] - r, cc[i][1] - r, 2 * r, 2 * r), pass == 0 ? pinkEdge : UIColor.whiteColor);
        if (pass == 1 && i == 1) { c.shadowColor = [UIColor colorWithRed:1 green:0.55 blue:0.75 alpha:1].CGColor; c.shadowOpacity = 0.3; c.shadowRadius = 8 * u; c.shadowOffset = CGSizeMake(0, 4 * u); }
    }
    oval(CGRectMake(60, 150, 80, 28), [UIColor colorWithRed:1 green:0.85 blue:0.92 alpha:0.55]);   // bụng hồng nhạt
    // ăng-ten ngôi sao
    { CAShapeLayer *st = [CAShapeLayer layer]; UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointMake(100 * u, 66 * u)]; [p addQuadCurveToPoint:CGPointMake(108 * u, 40 * u) controlPoint:CGPointMake(98 * u, 50 * u)]; st.path = p.CGPath; st.fillColor = nil; st.strokeColor = pinkEdge.CGColor; st.lineWidth = 3 * u; st.lineCap = kCALineCapRound; [v.layer addSublayer:st]; }
    glyph(1, 110, 30, 34, [UIColor colorWithRed:1 green:0.84 blue:0.45 alpha:1]);
    // má hồng
    oval(CGRectMake(44, 116, 30, 18), [UIColor colorWithRed:1 green:0.55 blue:0.70 alpha:0.5]);
    oval(CGRectMake(126, 116, 30, 18), [UIColor colorWithRed:1 green:0.55 blue:0.70 alpha:0.5]);
    // mắt tròn to long lanh
    for (int i = 0; i < 2; i++) { CGFloat cx = i ? 126 : 74; oval(CGRectMake(cx - 9, 94, 18, 26), ink); oval(CGRectMake(cx - 5, 98, 8, 9), UIColor.whiteColor); oval(CGRectMake(cx + 1, 110, 4.5, 5), [UIColor colorWithWhite:1 alpha:0.85]); }
    // miệng cười nhỏ kiểu ω
    { UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointMake(90 * u, 122 * u)]; [p addQuadCurveToPoint:CGPointMake(100 * u, 124 * u) controlPoint:CGPointMake(95 * u, 131 * u)]; [p addQuadCurveToPoint:CGPointMake(110 * u, 122 * u) controlPoint:CGPointMake(105 * u, 131 * u)];
      CAShapeLayer *m = [CAShapeLayer layer]; m.path = p.CGPath; m.fillColor = nil; m.strokeColor = ink.CGColor; m.lineWidth = 2.4 * u; m.lineCap = kCALineCapRound; [v.layer addSublayer:m]; }
    // hai tay mây nhỏ vẫy
    oval(CGRectMake(14, 118, 26, 26), pinkEdge); oval(CGRectMake(16.5, 120.5, 21, 21), UIColor.whiteColor);
    oval(CGRectMake(160, 118, 26, 26), pinkEdge); oval(CGRectMake(162.5, 120.5, 21, 21), UIColor.whiteColor);
    // tim và lấp lánh bay quanh
    glyph(3, 26, 62, 26, [UIColor colorWithRed:1 green:0.58 blue:0.74 alpha:1]);
    glyph(3, 172, 84, 20, [UIColor colorWithRed:1 green:0.72 blue:0.84 alpha:1]);
    glyph(2, 170, 36, 22, [UIColor colorWithRed:1 green:0.84 blue:0.5 alpha:1]);
    glyph(2, 34, 98, 16, [UIColor colorWithRed:1 green:0.80 blue:0.90 alpha:1]);
    glyph(2, 60, 40, 14, UIColor.whiteColor);
    return v;
}

@interface NDMascotPick : NSObject <PHPickerViewControllerDelegate> @end
static NDMascotPick *gMascotPick; static void NDFabRefresh(void);
@implementation NDMascotPick
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *pr = results.firstObject.itemProvider; if (!pr || ![pr canLoadObjectOfClass:[UIImage class]]) return;
    [pr loadObjectOfClass:[UIImage class] completionHandler:^(id obj, NSError *e) {
        UIImage *im = [obj isKindOfClass:[UIImage class]] ? obj : nil; if (!im) return;
        CGFloat m = MAX(im.size.width, im.size.height), sc = m > 1024 ? 1024 / m : 1; CGSize ns = CGSizeMake(floor(im.size.width * sc), floor(im.size.height * sc));
        UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 1;
        UIImage *sm = [[[UIGraphicsImageRenderer alloc] initWithSize:ns format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) { [im drawInRect:CGRectMake(0, 0, ns.width, ns.height)]; }];
        BOOL ok = [UIImagePNGRepresentation(sm) writeToFile:NDMascotPath() atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{ NDFabRefresh(); QuickToast(ok ? @"Đã đổi nhân vật đại diện ♡" : @"Không lưu được ảnh"); });
    }];
}
@end
static void NDMascotChoose(void) {
    Class pc = NSClassFromString(@"PHPickerViewController"), cc = NSClassFromString(@"PHPickerConfiguration"); if (!pc || !cc) return;
    PHPickerConfiguration *cfg = [[cc alloc] init]; cfg.filter = [PHPickerFilter imagesFilter]; cfg.selectionLimit = 1;
    PHPickerViewController *p = [[pc alloc] initWithConfiguration:cfg]; gMascotPick = [NDMascotPick new]; p.delegate = gMascotPick;
    [TopVC() presentViewController:p animated:YES completion:nil];
}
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

static UIView *gPanel; static NSArray *(^gPanelBuild)(void); static NSString *gPanelTitle, *gPanelSub; static void (^gPanelCancel)(void);
static NSMutableArray *gPanelItems, *gPanelFolds; static id gKbObs;
static BOOL gPanelTabbar, gTabAnim; static NSInteger gMainTab, gPrevTab;
static void NDPanelRender(BOOL anim, CGFloat keepOff);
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
    NSInteger k = b.tag - 0x7800; if (k < 0 || k > 4 || k == gMainTab) return;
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
static void NDPanelRender(BOOL anim, CGFloat keepOff) {
    UIWindow *w = KeyWindow(); if (!w || !gPanelBuild) return;
    if (gPanel) { [gPanel removeFromSuperview]; gPanel = nil; }
    if (gKbObs) { [[NSNotificationCenter defaultCenter] removeObserver:gKbObs]; gKbObs = nil; }
    int th = TTheme() == 1 ? 1 : 0, fx = TFx(); BOOL glassT = (TTheme() == 2); UIColor *a1 = TA1(), *a2 = TA2(), *tx = TTxt(), *sb = TSub(), *tl = TTile(), *tc = TTitleC();
    BOOL glow = (fx & 8) != 0;
    CGFloat W0 = w.bounds.size.width, H0 = w.bounds.size.height, M = 10, safeT = w.safeAreaInsets.top + 8, safeB = MAX(w.safeAreaInsets.bottom, 10);
    CGFloat PW = MIN(W0 - 2 * M, 500), PX = (W0 - PW) / 2, IN = 14, CW = PW - 2 * IN, HH = 84, TBH = gPanelTabbar ? 62 : 0;
    gPanelItems = [NSMutableArray array]; gPanelFolds = [NSMutableArray array];
    UIView *root = [[UIView alloc] initWithFrame:w.bounds]; root.tag = 0x4E50; root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIView *dim = [[UIView alloc] initWithFrame:root.bounds]; dim.tag = 0x4E51; dim.backgroundColor = th == 0 ? [UIColor colorWithWhite:0 alpha:0.6] : [UIColor colorWithRed:0.30 green:0.10 blue:0.20 alpha:0.38]; dim.alpha = anim ? 0 : 1;
    [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:[NDPanelH class] action:@selector(dim:)]]; [root addSubview:dim];
    // ---- nội dung cuộn
    UIView *ct = [[UIView alloc] initWithFrame:CGRectMake(0, 0, PW, 10)]; CGFloat y = 4; CGFloat TH = 96, G = 12, TW = (CW - G) / 2;
    NSArray *secs = gPanelBuild();
    for (NSDictionary *sec in secs) {
        NSString *fid = sec[@"id"], *st = sec[@"t"]; BOOL folded = NO;
        if (fid) { NSString *k = [@"nd.fold." stringByAppendingString:fid]; folded = [UD() objectForKey:k] ? [UD() boolForKey:k] : [sec[@"def"] boolValue]; }
        if (st.length) {
            UIButton *hb = [UIButton buttonWithType:UIButtonTypeCustom]; hb.frame = CGRectMake(IN, y, CW, 34);
            UILabel *hl = Lbl([NSString stringWithFormat:@"%@%@", fid ? (folded ? @"▸  " : @"▾  ") : @"", st], F(14, UIFontWeightHeavy), tc, CGRectMake(4, 0, CW - 8, 34)); hl.userInteractionEnabled = NO; [hb addSubview:hl];
            UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(0, 33, CW, 1)]; ln.backgroundColor = [a1 colorWithAlphaComponent:0.25]; ln.userInteractionEnabled = NO; [hb addSubview:ln];
            if (fid) { hb.tag = 0x7000 + (NSInteger)gPanelFolds.count; [gPanelFolds addObject:@{@"id": fid, @"f": @(folded)}]; [hb addTarget:[NDPanelH class] action:@selector(fold:) forControlEvents:UIControlEventTouchUpInside]; }
            [ct addSubview:hb]; y += 40;
        }
        if (!folded) {
            int col = 0;
            for (NSDictionary *it in sec[@"items"]) {
                NSString *k = it[@"k"]; NSInteger idx = (NSInteger)gPanelItems.count;
                if ([k isEqualToString:@"tile"]) {
                    CGFloat x = IN + col * (TW + G); BOOL sel = [it[@"sel"] boolValue];
                    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(x, y, TW, TH); b.tag = 0x6000 + idx; [gPanelItems addObject:it];
                    b.backgroundColor = glassT ? [UIColor colorWithWhite:1 alpha:0.11] : tl; b.layer.cornerRadius = 24; b.layer.cornerCurve = kCACornerCurveContinuous;
                    b.layer.borderWidth = sel ? 1.8 : 0.8; b.layer.borderColor = (sel ? a1 : (th == 1 ? [a1 colorWithAlphaComponent:0.3] : [UIColor colorWithWhite:1 alpha:0.14])).CGColor;
                    if (glow || sel) { b.layer.shadowColor = a1.CGColor; b.layer.shadowOpacity = sel ? 0.5 : 0.25; b.layer.shadowRadius = 12; b.layer.shadowOffset = CGSizeMake(0, 4); }
                    NSString *sym = it[@"i"]; BOOL hasI = sym.length > 0;
                    if (hasI) {
                        UIView *bd = [[UIView alloc] initWithFrame:CGRectMake(14, 14, 40, 40)]; bd.userInteractionEnabled = NO; bd.layer.cornerRadius = 13; bd.layer.cornerCurve = kCACornerCurveContinuous;
                        CAGradientLayer *bg2 = [CAGradientLayer layer]; bg2.frame = bd.bounds; bg2.cornerRadius = 13; bg2.colors = @[(id)a1.CGColor, (id)a2.CGColor]; bg2.startPoint = CGPointMake(0, 0); bg2.endPoint = CGPointMake(1, 1); [bd.layer addSublayer:bg2];
                        bd.layer.shadowColor = a1.CGColor; bd.layer.shadowOpacity = 0.45; bd.layer.shadowRadius = 8; bd.layer.shadowOffset = CGSizeMake(0, 3);
                        UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightSemibold];
                        UIImageView *ic = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:sym withConfiguration:sc]]; ic.tintColor = TLight(a1) ? [UIColor colorWithWhite:0.1 alpha:1] : UIColor.whiteColor; ic.contentMode = UIViewContentModeCenter; ic.frame = bd.bounds; [bd addSubview:ic]; [b addSubview:bd];
                    }
                    UILabel *lb = Lbl(it[@"t"], F(15, UIFontWeightBold), tx, CGRectMake(14, hasI ? TH - 36 : 0, TW - 28, hasI ? 24 : TH)); lb.textAlignment = hasI ? NSTextAlignmentLeft : NSTextAlignmentCenter; lb.adjustsFontSizeToFitWidth = YES; lb.minimumScaleFactor = 0.7; lb.userInteractionEnabled = NO; [b addSubview:lb];
                    if (sel) { UIImageSymbolConfiguration *sc2 = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightBold]; UIImageView *ck = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill" withConfiguration:sc2]]; ck.tintColor = a1; ck.frame = CGRectMake(TW - 36, 12, 24, 24); ck.contentMode = UIViewContentModeScaleAspectFit; ck.userInteractionEnabled = NO; [b addSubview:ck]; }
                    [b addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
                    [b addTarget:[NDPanelH class] action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
                    [b addTarget:[NDPanelH class] action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
                    [ct addSubview:b];
                    col++; if (col == 2) { col = 0; y += TH + G; }
                    continue;
                }
                if (col == 1) { y += TH + G; col = 0; }
                if ([k isEqualToString:@"text"]) {
                    UILabel *l = Lbl(it[@"t"], F(14, UIFontWeightMedium), sb, CGRectMake(IN + 4, y, CW - 8, 10)); l.numberOfLines = 0;
                    if (TTheme() == 1) l.textColor = [tx colorWithAlphaComponent:0.85]; else l.textColor = [UIColor colorWithWhite:1 alpha:0.78];
                    CGSize s = [l sizeThatFits:CGSizeMake(CW - 8, 2000)]; l.frame = CGRectMake(IN + 4, y, CW - 8, s.height); [ct addSubview:l]; y += s.height + 12;
                } else if ([k isEqualToString:@"field"]) {
                    UITextField *tf = it[@"v"]; [tf removeFromSuperview]; tf.frame = CGRectMake(IN, y, CW, 46); tf.backgroundColor = th == 0 ? [UIColor colorWithWhite:1 alpha:0.09] : [UIColor colorWithWhite:1 alpha:0.95];
                    tf.textColor = tx; tf.tintColor = a1; tf.font = F(16, UIFontWeightSemibold); tf.layer.cornerRadius = 16; tf.layer.borderWidth = 1.2; tf.layer.borderColor = [a1 colorWithAlphaComponent:0.55].CGColor;
                    tf.keyboardAppearance = th == 0 ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight; tf.borderStyle = UITextBorderStyleNone; tf.overrideUserInterfaceStyle = th == 0 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                    UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 10)]; tf.leftView = pad; tf.leftViewMode = UITextFieldViewModeAlways;
                    if (tf.placeholder.length) tf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:tf.placeholder attributes:@{NSForegroundColorAttributeName: sb}];
                    [ct addSubview:tf]; y += 46 + 10;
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
                    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(IN, y, CW, RH); b.layer.cornerRadius = 20; b.layer.cornerCurve = kCACornerCurveContinuous; [gPanelItems addObject:it]; b.tag = 0x6000 + idx;
                    UIColor *tcol = tx;
                    if (st2 == 2) {
                        CAGradientLayer *gl = [CAGradientLayer layer]; gl.frame = b.bounds; gl.cornerRadius = 18; gl.colors = @[(id)a1.CGColor, (id)a2.CGColor]; gl.startPoint = CGPointMake(0, 0.5); gl.endPoint = CGPointMake(1, 0.5); [b.layer addSublayer:gl];
                        tcol = TLight(a1) ? [UIColor colorWithWhite:0.1 alpha:1] : UIColor.whiteColor;
                        if (glow) { b.layer.shadowColor = a1.CGColor; b.layer.shadowOpacity = 0.45; b.layer.shadowRadius = 10; b.layer.shadowOffset = CGSizeMake(0, 3); }
                    } else if (st2 == 3) { b.layer.borderWidth = 1; b.layer.borderColor = [sb colorWithAlphaComponent:0.35].CGColor; tcol = sb; }
                    else { b.backgroundColor = tl; b.layer.borderWidth = 1; b.layer.borderColor = [a1 colorWithAlphaComponent:0.3].CGColor; if (st2 == 1) tcol = [UIColor colorWithRed:1 green:0.36 blue:0.40 alpha:1]; }
                    UIFont *pf = it[@"f"] ?: F(16, UIFontWeightSemibold);
                    CGFloat rw = isTog ? CW - 90 : CW - 56;
                    UILabel *tt = Lbl(it[@"t"], pf, tcol, CGRectMake(16, sub.length ? 9 : 0, rw, sub.length ? 24 : RH)); tt.userInteractionEnabled = NO; tt.adjustsFontSizeToFitWidth = YES; tt.minimumScaleFactor = 0.7; if (st2 == 2 || st2 == 3) { tt.textAlignment = NSTextAlignmentCenter; tt.frame = CGRectMake(8, 0, CW - 16, RH); } [b addSubview:tt];
                    if (sub.length) { UILabel *sl = Lbl(sub, F(12, UIFontWeightMedium), sb, CGRectMake(16, 33, rw, 20)); sl.userInteractionEnabled = NO; [b addSubview:sl]; }
                    if (isTog) {
                        UISwitch *sw = [UISwitch new]; sw.on = [it[@"on"] boolValue]; sw.onTintColor = a1; sw.center = CGPointMake(CW - 16 - sw.bounds.size.width / 2, RH / 2); sw.tag = 0x6000 + idx; [sw addTarget:[NDPanelH class] action:@selector(tog:) forControlEvents:UIControlEventValueChanged]; [b addSubview:sw];
                    } else {
                        [b addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
                        [b addTarget:[NDPanelH class] action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
                        [b addTarget:[NDPanelH class] action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
                        if ([it[@"chk"] boolValue]) { UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightBold]; UIImageView *ck = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill" withConfiguration:sc]]; ck.tintColor = a1; ck.frame = CGRectMake(CW - 44, (RH - 26) / 2, 28, 26); ck.contentMode = UIViewContentModeScaleAspectFit; [b addSubview:ck]; }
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
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(PX, H0 - safeB - CH, PW, CH)]; card.tag = 0x4E52; card.layer.cornerRadius = 30;
    card.layer.borderWidth = 1.2; card.layer.borderColor = [a1 colorWithAlphaComponent:0.55].CGColor;
    card.layer.shadowColor = (glow ? a1 : UIColor.blackColor).CGColor; card.layer.shadowOpacity = glow ? 0.45 : 0.25; card.layer.shadowRadius = glow ? 22 : 16; card.layer.shadowOffset = CGSizeMake(0, 6);
    UIView *cl = [[UIView alloc] initWithFrame:card.bounds]; cl.layer.cornerRadius = 30; cl.clipsToBounds = YES; cl.backgroundColor = TPanelBg(); [card addSubview:cl];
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
        card.layer.borderWidth = 1; card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.38].CGColor;
    } else { bg = NDBgMake(card.bounds.size); [cl addSubview:bg]; }
    if (!bg.media && (fx & 1)) NDFxEmit(cl, card.bounds.size);
    if (!bg.media && (fx & 2)) { gRimCol = a2; RunRim(card.layer, card.bounds, 30, 1.6, 5.5, 0.95); gRimCol = nil; }
    // đầu thẻ
    UIView *hv = [[UIView alloc] initWithFrame:CGRectMake(0, 0, PW, HH)]; [cl addSubview:hv];
    [hv addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:[NDPanelH class] action:@selector(pan:)]];
    UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(PW / 2 - 22, 8, 44, 5)]; grab.layer.cornerRadius = 2.5; grab.backgroundColor = [a1 colorWithAlphaComponent:0.65]; [hv addSubview:grab];
    UIView *mm = NDMascot(56); mm.frame = CGRectMake(PW - IN - 56, 16, 56, 56); [hv addSubview:mm];
    UILabel *ti = Lbl(gPanelTitle ?: NDNAME, F(23, UIFontWeightHeavy), tc, CGRectMake(IN + 6, 20, PW - 2 * IN - 70, 30)); ti.adjustsFontSizeToFitWidth = YES; ti.minimumScaleFactor = 0.6;
    if (glow) { ti.layer.shadowColor = a1.CGColor; ti.layer.shadowOpacity = 0.8; ti.layer.shadowRadius = 8; ti.layer.shadowOffset = CGSizeZero; } [hv addSubview:ti];
    UILabel *su = Lbl(gPanelSub ?: @"", F(13, UIFontWeightSemibold), sb, CGRectMake(IN + 6, 52, PW - 2 * IN - 70, 20)); [hv addSubview:su];
    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0, HH, PW, CHs)]; sc.tag = 0x4E53; sc.showsVerticalScrollIndicator = NO; sc.alwaysBounceVertical = NO; sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    sc.contentSize = CGSizeMake(PW, contentH); [sc addSubview:ct]; [cl addSubview:sc];
    CGFloat off = MIN(keepOff, MAX(0, contentH - CHs)); sc.contentOffset = CGPointMake(0, off);
    // ---- thanh tab kiểu iOS (kính mờ, viên thuốc trượt, icon nảy)
    if (gPanelTabbar) {
        UIView *tb = [[UIView alloc] initWithFrame:CGRectMake(0, CH - TBH, PW, TBH)]; tb.tag = 0x4E60;
        UIVisualEffectView *tbe = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]]; tbe.frame = tb.bounds; tbe.userInteractionEnabled = NO; [tb addSubview:tbe];
        UIView *tbl = [[UIView alloc] initWithFrame:CGRectMake(0, 0, PW, 0.6)]; tbl.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18]; [tb addSubview:tbl];
        NSArray *tn = @[@"Công cụ", @"Thư viện", @"Giao diện", @"Thông tin", @"KEY"], *ts = @[@"wrench.and.screwdriver.fill", @"books.vertical.fill", @"paintpalette.fill", @"person.crop.circle.fill", @"key.fill"];
        CGFloat bw = PW / 5;
        UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(gPrevTab * bw + 10, 7, bw - 20, TBH - 14 - 6)]; pill.layer.cornerRadius = (TBH - 20) / 2; pill.layer.cornerCurve = kCACornerCurveContinuous; pill.backgroundColor = [a1 colorWithAlphaComponent:0.2]; pill.userInteractionEnabled = NO; [tb addSubview:pill];
        if (gPrevTab != gMainTab) { UIView *pl = pill; After(0.01, ^{ [UIView animateWithDuration:0.55 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.6 options:0 animations:^{ pl.frame = CGRectMake(gMainTab * bw + 10, 7, bw - 20, TBH - 20); } completion:nil]; }); }
        else pill.frame = CGRectMake(gMainTab * bw + 10, 7, bw - 20, TBH - 20);
        for (NSInteger i = 0; i < 5; i++) {
            BOOL on = (i == gMainTab);
            UIButton *tbn = [UIButton buttonWithType:UIButtonTypeCustom]; tbn.frame = CGRectMake(i * bw, 0, bw, TBH - 6); tbn.tag = 0x7800 + i;
            UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:on ? UIImageSymbolWeightBold : UIImageSymbolWeightMedium];
            UIImageView *ic = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:ts[i] withConfiguration:sc]]; ic.tintColor = on ? a1 : [UIColor colorWithWhite:1 alpha:0.5]; ic.contentMode = UIViewContentModeCenter; ic.frame = CGRectMake(0, 9, bw, 24); ic.userInteractionEnabled = NO; [tbn addSubview:ic];
            UILabel *tl2 = Lbl(tn[i], F(10, on ? UIFontWeightBold : UIFontWeightMedium), on ? a1 : [UIColor colorWithWhite:1 alpha:0.5], CGRectMake(2, 33, bw - 4, 14)); tl2.textAlignment = NSTextAlignmentCenter; tl2.adjustsFontSizeToFitWidth = YES; tl2.minimumScaleFactor = 0.7; tl2.userInteractionEnabled = NO; [tbn addSubview:tl2];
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

#pragma mark - Key API / tab KEY
static NSString * const HPAPIBase = @"https://huyphamquanly.wispbyte.app:9533";
static NSString *HPDeviceID(void) {
    NSString *v = UIDevice.currentDevice.identifierForVendor.UUIDString;
    return v.length ? v : @"ios-device-unknown";
}
static NSString *HPStoredKey(void) { return [UD() stringForKey:@"hp.license.key"] ?: @""; }
static BOOL HPKeyVisible(void) { return [UD() boolForKey:@"hp.license.visible"]; }
static NSString *HPMaskedKey(NSString *key) {
    if (!key.length) return @"Chưa kích hoạt key";
    if (HPKeyVisible()) return key;
    return [NSString stringWithFormat:@"%@••••••••%@", [key substringToIndex:MIN((NSUInteger)3,key.length)], [key substringFromIndex:key.length-MIN((NSUInteger)3,key.length)]];
}
static void HPShowKeyEntry(void) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Kích hoạt KEY" message:@"Nhập key được tạo từ Discord Bot" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"HP-XXXXXX-XXXXXX"; f.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters; f.autocorrectionType = UITextAutocorrectionTypeNo; f.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xác thực" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        NSString *key = a.textFields.firstObject.text ?: @"";
        if (!key.length) { QuickToast(@"Bạn chưa nhập key"); return; }
        NSURL *url = [NSURL URLWithString:[HPAPIBase stringByAppendingString:@"/api/activate"]];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url]; req.HTTPMethod = @"POST"; req.timeoutInterval = 15;
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"key":key, @"device_id":HPDeviceID()} options:0 error:nil];
        [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([j[@"ok"] boolValue]) {
                    [UD() setObject:key forKey:@"hp.license.key"]; [UD() setObject:j[@"expires_at"] ?: @"" forKey:@"hp.license.expiry"];
                    [UD() setBool:NO forKey:@"hp.license.visible"]; QuickToast(@"Kích hoạt key thành công");
                    if (gPanel) NDPanelRefresh();
                } else QuickToast(error ? @"Không kết nối được máy chủ" : ([j[@"error"] isEqual:@"key_expired"] ? @"Key đã hết hạn" : @"Key không hợp lệ hoặc đã gắn thiết bị khác"));
            });
        }] resume];
    }]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}
static void HPKeyInfo(void) {
    NSString *key = HPStoredKey();
    if (!key.length) { HPShowKeyEntry(); return; }
    NSString *expiry = [UD() stringForKey:@"hp.license.expiry"] ?: @"Chưa có dữ liệu";
    NSString *shown = HPMaskedKey(key);
    NSString *msg = [NSString stringWithFormat:@"KEY: %@\nHết hạn: %@\nThiết bị: %@", shown, expiry, HPDeviceID()];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thông tin KEY" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:(HPKeyVisible()?@"Ẩn key":@"Hiện key") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [UD() setBool:!HPKeyVisible() forKey:@"hp.license.visible"]; HPKeyInfo(); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Nhập key khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { HPShowKeyEntry(); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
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
                 NDG(@"Mưa", [UD() objectForKey:@"hp.fx.rain"] ? [UD() boolForKey:@"hp.fx.rain"] : YES, ^(BOOL on) { [UD() setBool:on forKey:@"hp.fx.rain"]; }),
                 NDG(@"Sao băng", [UD() objectForKey:@"hp.fx.meteor"] ? [UD() boolForKey:@"hp.fx.meteor"] : YES, ^(BOOL on) { [UD() setBool:on forKey:@"hp.fx.meteor"]; }),
                @{@"k": @"text", @"t": @"Có nền riêng thì hiệu ứng tự tắt."}]},
            @{@"t": @"Nền", @"id": @"s4", @"def": @YES, @"items": @[@{@"k": @"text", @"t": bgn},
                NDT(@"photo.stack", @"Chọn nền", NO, NO, ^{ NDBgChoose(); }), NDT(@"xmark.circle", @"Bỏ nền", NO, YES, ^{ NDRemoveBg(); }),
                NDR([NSString stringWithFormat:@"Độ tối %d%%", dimPct], nil, 0, NO, YES, nil, ^{ CGFloat c = TBgDim(), n = c < 0.1 ? 0.25 : (c < 0.3 ? 0.4 : (c < 0.5 ? 0.6 : (c < 0.7 ? 0.8 : 0))); [UD() setFloat:n forKey:@"nd.bgdim"]; })]},
            @{@"t": @"Chữ", @"id": @"s5", @"def": @YES, @"items": fonts},
            @{@"t": @"Nhân vật", @"id": @"s6", @"def": @YES, @"items": @[NDT(@"person.crop.circle.badge.plus", @"Đổi hình", NO, NO, ^{ NDMascotChoose(); }), NDT(@"arrow.counterclockwise", @"Hình gốc", NO, YES, ^{ [NSFileManager.defaultManager removeItemAtPath:NDMascotPath() error:nil]; NDFabRefresh(); })]},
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
static NSArray *NDMainSections(void) {
    switch (gMainTab) {
        case 0: return @[@{@"t": @"Công cụ", @"items": @[
            NDT(@"qrcode", @"Nhập QR", NO, NO, ^{ BulkBegin(); }), NDT(@"photo.on.rectangle.angled", @"Thay media", NO, NO, ^{ StartReplace(); }),
            NDT(@"qrcode.viewfinder", @"Nhập 1 code", NO, NO, ^{ LibSingleOpen(); }), NDT(@"doc.text.magnifyingglass", @"Nhật ký", NO, NO, ^{ ShowLogGlass(); }),
            @{@"k": @"text", @"t": @"Lớp rỗng và lớp màu được tự động bỏ qua, tool không nhập media vào những lớp đó."}]}];
        case 1: return @[@{@"t": @"Thư viện code", @"items": @[
            NDT(@"books.vertical.fill", @"Thư viện", NO, NO, ^{ LibOpenKind(0); }), NDT(@"sparkles", @"Code lẻ", NO, NO, ^{ LibOpenKind(1); }),
            NDR(@"Nhập gói .vscb", @"Mở file gói code đã chia sẻ", 0, NO, NO, nil, ^{ LibImportPack(); })]}];
        case 2: return NDSettingsSections(NO);
        case 4: return @[@{@"t": @"Quản lý KEY", @"items": @[
            NDR(@"KEY đã lưu", HPMaskedKey(HPStoredKey()), 0, NO, YES, nil, ^{ HPKeyInfo(); }),
            NDR(@"Nhập / kích hoạt KEY", @"Xác thực với máy chủ Huy Pham", 2, NO, NO, nil, ^{ HPShowKeyEntry(); }),
            NDR(@"Thời gian hết hạn", [UD() stringForKey:@"hp.license.expiry"] ?: @"Chưa kích hoạt", 0, NO, YES, nil, ^{ HPKeyInfo(); }),
            NDT(@"eye", @"Ẩn / hiện KEY", NO, YES, ^{ [UD() setBool:!HPKeyVisible() forKey:@"hp.license.visible"]; })]}];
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
static void NDMenuShow(void) {
    if (gPanel) { NDPanelClose(nil); return; }
    NDPanelOpenTabs(NDNAME, [NSString stringWithFormat:@"Đã thay %lu layer", (unsigned long)gTotalReplaced], ^NSArray *{ return NDMainSections(); });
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
static void NativeCodeEntry(void) { if (gBulk) return; if (!FindWiz()) return; PresentPicker(1, 6, NO); }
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
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.backgroundColor = UIColor.clearColor;
    v.layer.shadowColor = [UIColor colorWithRed:0.95 green:0.45 blue:0.68 alpha:1].CGColor; v.layer.shadowRadius = 9; v.layer.shadowOpacity = 0.5; v.layer.shadowOffset = CGSizeMake(0, 4);
    UIView *ball = [[UIView alloc] initWithFrame:v.bounds]; ball.layer.cornerRadius = S / 2; ball.clipsToBounds = YES; ball.userInteractionEnabled = NO;
    ball.layer.borderWidth = 2; ball.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.92].CGColor;
    CAGradientLayer *g = [CAGradientLayer layer]; g.frame = ball.bounds;
    g.colors = @[(id)[UIColor colorWithRed:1 green:0.86 blue:0.92 alpha:1].CGColor, (id)[UIColor colorWithRed:1 green:0.62 blue:0.80 alpha:1].CGColor];
    g.startPoint = CGPointMake(0.2, 0); g.endPoint = CGPointMake(0.8, 1); [ball.layer addSublayer:g]; [v addSubview:ball];
    UIColor *ink = [UIColor colorWithRed:0.50 green:0.22 blue:0.36 alpha:1];
    for (int i = 0; i < 2; i++) {   // mắt cười ^ ^
        CAShapeLayer *e = [CAShapeLayer layer]; CGFloat cx = S * (i ? 0.66 : 0.34), cy = S * 0.50, r = S * 0.065;
        e.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(cx, cy) radius:r startAngle:M_PI endAngle:0 clockwise:YES].CGPath;
        e.fillColor = nil; e.strokeColor = ink.CGColor; e.lineWidth = 2; e.lineCap = kCALineCapRound; [v.layer addSublayer:e];
        CAShapeLayer *ch = [CAShapeLayer layer]; ch.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - S * 0.095 + (i ? S * 0.06 : -S * 0.06), cy + S * 0.07, S * 0.19, S * 0.11)].CGPath;
        ch.fillColor = [UIColor colorWithRed:1 green:0.45 blue:0.62 alpha:0.55].CGColor; [v.layer insertSublayer:ch atIndex:1];
    }
    CAShapeLayer *m = [CAShapeLayer layer]; UIBezierPath *mp = [UIBezierPath bezierPath];
    [mp moveToPoint:CGPointMake(S * 0.43, S * 0.66)]; [mp addQuadCurveToPoint:CGPointMake(S * 0.50, S * 0.70) controlPoint:CGPointMake(S * 0.465, S * 0.71)]; [mp addQuadCurveToPoint:CGPointMake(S * 0.57, S * 0.66) controlPoint:CGPointMake(S * 0.535, S * 0.71)];
    m.path = mp.CGPath; m.fillColor = nil; m.strokeColor = ink.CGColor; m.lineWidth = 1.8; m.lineCap = kCALineCapRound; [v.layer addSublayer:m];
    CAShapeLayer *h = [CAShapeLayer layer]; h.frame = CGRectMake(S * 0.66, S * 0.12, S * 0.2, S * 0.18); h.path = NDHeartPath(S * 0.2, S * 0.18).CGPath;
    h.fillColor = UIColor.whiteColor.CGColor; h.transform = CATransform3DMakeRotation(0.35, 0, 0, 1); [v.layer addSublayer:h];
    CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bob.fromValue = @-2.5; bob.toValue = @2.5; bob.duration = 1.4; bob.autoreverses = YES; bob.repeatCount = HUGE_VALF; bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [ball.layer addAnimation:bob forKey:@"bob"];
    return v;
}
static UIView *VoltFabInner(CGFloat S) {
    UIImage *cu = [UIImage imageWithContentsOfFile:NDMascotPath()];
    if (!cu) return VoltFabFace(S);
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    v.layer.shadowColor = [UIColor colorWithRed:0.95 green:0.45 blue:0.68 alpha:1].CGColor; v.layer.shadowRadius = 9; v.layer.shadowOpacity = 0.5; v.layer.shadowOffset = CGSizeMake(0, 4);
    UIImageView *iv = [[UIImageView alloc] initWithImage:cu]; iv.frame = v.bounds; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = S / 2; iv.layer.borderWidth = 2.5; iv.layer.borderColor = UIColor.whiteColor.CGColor; [v addSubview:iv];
    CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bob.fromValue = @-2.5; bob.toValue = @2.5; bob.duration = 1.4; bob.autoreverses = YES; bob.repeatCount = HUGE_VALF; bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [iv.layer addAnimation:bob forKey:@"bob"];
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

    fab.hidden = gHideFab;
    { UITapGestureRecognizer *t3 = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(threeFingerTap:)]; t3.numberOfTouchesRequired = 3; t3.numberOfTapsRequired = 3; t3.cancelsTouchesInView = NO; t3.delaysTouchesEnded = NO; t3.delegate = self; [w addGestureRecognizer:t3];
      UITapGestureRecognizer *t2 = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(threeFingerTap:)]; t2.numberOfTouchesRequired = 3; t2.numberOfTapsRequired = 2; t2.cancelsTouchesInView = NO; t2.delaysTouchesEnded = NO; t2.delegate = self; [t2 requireGestureRecognizerToFail:t3]; [w addGestureRecognizer:t2]; }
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
    NativeMenu(); return;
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
    if (g.state == UIGestureRecognizerStateEnded) { NSUserDefaults *ud = [NSUserDefaults standardUserDefaults]; [ud setDouble:cx forKey:@"huypham.fabx"]; [ud setDouble:cy forKey:@"huypham.faby"]; }
}

#pragma mark flow
- (void)startReplace { Tap(); [self closeSheetThen:^{ StartReplace(); }]; }
- (void)libTapped { Tap(); [self closeSheetThen:^{ LibOpen(); }]; }
- (void)startBulk { Tap(); [self closeSheetThen:^{ BulkBegin(); }]; }
- (void)threeFingerTap:(UITapGestureRecognizer *)g {
    return; // nút V luôn hiện, không còn ẩn bằng 3 ngón
    if (g.state != UIGestureRecognizerStateEnded || gIntro || gCover) return;
    if (g.numberOfTapsRequired == 2) {            // 3 ngón chạm 2 lần: ẩn menu
        gTempHide = YES; if (!self.overlay.hidden) [self closeSheetThen:nil]; self.fab.hidden = YES;
        QuickToast(@"Đã ẩn menu · 3 ngón chạm 3 lần để hiện");
    } else {                                      // 3 ngón chạm 3 lần: hiện lại
        gTempHide = NO; self.fab.hidden = gHideFab; if (gHideFab && self.overlay.hidden) [self openSheet];
    }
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

static void ImportOne(id wiz, NSData *img, NSString *code, void (^done)(BOOL ok, NSString *why)) {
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

static NSMutableArray *gDetectLines;
static BOOL NDIsTextLayer(id L) {
    @try {
        if (Bool(L, @"is3DLayer") || Bool(L, @"isNullLayer")) return NO;
        id n = Obj(L, @"animatedTextEffectNameForThisLayer");
        if ([n isKindOfClass:[NSString class]] && [(NSString *)n length] && ![(NSString *)n isEqualToString:@"None"]) return YES;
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
            if (Num(c.rev, @"sceneIndex") != scene && gOrderFix < 4 && !gBulkCancel) {
                gOrderFix++; Log([NSString stringWithFormat:@"[scene] lệch Scene (đang %lld, cần %lld) -> chuyển lại lần %d", Num(c.rev, @"sceneIndex") + 1, scene + 1, gOrderFix]);
                CloseWiz(wiz, NO, ^(BOOL closed) { After(0.1, ^{ BulkStep(c, i); }); });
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
                if (ok) { [c.okList addObject:@(scene + 1)]; NDDetectNote(wiz, scene + 1); PostImport(c, i, scene, wiz, ^{ NSArray *l3 = ND3DLayers(wiz); if (l3.count && !gBulkCancel) NDPause3D(l3, scene, wiz, finishScene); else finishScene(); }); }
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
    BOOL chain = gChain; gChain = NO;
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
    if (gLibKind != 1) { gLibKind = 1; gLib = nil; }
    LibLoad(); NSArray *sets = [gLib copy];
    if (!sets.count) { QuickToast(@"Code lẻ trống. Mở menu → Code lẻ → Bộ mới"); return; }
    NSMutableArray *labels = [NSMutableArray array], *styles = [NSMutableArray array];
    for (NSDictionary *st in sets) { [labels addObject:[NSString stringWithFormat:@"%@ · %lu code", st[@"name"], (unsigned long)[st[@"codes"] count]]]; [styles addObject:@0]; }
    [labels addObject:@"Đóng"]; [styles addObject:@1];
    BgAlert(@"Nhập 1 code", @"Chọn bộ code trong thư viện", labels, styles, ^(NSInteger k) { if (k >= 0 && k < (NSInteger)sets.count) After(0.2, ^{ LibSingleSet((NSMutableDictionary *)sets[k]); }); });
}
static void BulkBegin(void) {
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
    BOOL rainEnabled = [UD() objectForKey:@"hp.fx.rain"] ? [UD() boolForKey:@"hp.fx.rain"] : YES;
    BOOL meteorEnabled = [UD() objectForKey:@"hp.fx.meteor"] ? [UD() boolForKey:@"hp.fx.meteor"] : YES;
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
    loopM = ^{ if (closing) { loopM = nil; return; } if ([UD() objectForKey:@"hp.fx.meteor"] ? [UD() boolForKey:@"hp.fx.meteor"] : YES) NDMeteor(v.layer, SZ, arc4random_uniform(3) == 0); After(0.55 + arc4random_uniform(110) / 100.0, ^{ if (loopM) loopM(); }); };
    After(1.0, ^{ if (loopM) loopM(); });
    __block void (^loopS)(void) = ^{};
    loopS = ^{ if (closing) { loopS = nil; return; } if ([UD() objectForKey:@"hp.fx.rain"] ? [UD() boolForKey:@"hp.fx.rain"] : YES) NDSplash(v.layer, SZ); After(0.07 + arc4random_uniform(10) / 100.0, ^{ if (loopS) loopS(); }); };
    After(0.9, ^{ if (loopS) loopS(); });
    void (^bolt)(void) = ^{ if (closing) return; [UIView animateWithDuration:0.06 animations:^{ flash.alpha = 0.22; } completion:^(BOOL f) { [UIView animateWithDuration:0.5 animations:^{ flash.alpha = 0; }]; }]; };
    After(1.9, bolt); After(3.4, bolt);
    After(5.4, ^{ dismiss(); });
}

static void ShowUI(void) {
    UIWindow *w = KeyWindow();
    if (!w) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ShowUI(); }); return; }
    SettingsLoad(); NDFontsLoad();
    [[NDUI shared] installIn:w];
    { static BOOL shown; if (!shown) { shown = YES; After(0.4, ^{ @try { ShowNightIntro(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[intro] lỗi: %@", e]); } }); } }
    [NSTimer scheduledTimerWithTimeInterval:0.6 repeats:YES block:^(NSTimer *t) { if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return; @try { static int tk; BOOL bc = tk < 3; if (bc) Log([NSString stringWithFormat:@"[tick %d] fps", tk]); if (bc) Log(@"[tick] export"); ExportScan(); if (bc) Log(@"[tick] nút"); NativeScan(); if (bc) Log(@"[tick] xong"); tk++; } @catch (NSException *e) { Log([NSString stringWithFormat:@"[lỗi] timer: %@", e]); } }];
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