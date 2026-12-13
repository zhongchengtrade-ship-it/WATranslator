// WATranslate17.xm
// 适配新版 WhatsApp（iOS 17+ / WhatsApp 2.25+）
// 思路：不 hook 任何 WhatsApp 私有类，只用公开的 UIKit API
//   1) 定时扫描窗口层级，找到聊天输入区（UITextView/UILabel）
//   2) 在旁边插一个「译」悬浮按钮
//   3) 点击 → 取输入框文字 → 翻译 → 替换回输入框
//   4) 同时监听气泡区域，自动在气泡下方加译文（用通用视图遍历）

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#define TAG_BTN  0x9A91
#define TAG_TR   0x9A92
#define TAG_HOST 0x9A93

static NSString *const kLang = @"zh-CN";

#pragma mark - 日志
static void L(NSString *fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    NSLog(@"[WA17] %@", s);
}

#pragma mark - 翻译

static NSMutableDictionary *gCache;
static NSMutableArray *gQueue;

static void TR(NSString *text, void (^done)(NSString *)) {
    if (!text.length) { done(nil); return; }
    if (!gCache) gCache = [NSMutableDictionary new];
    @synchronized (gCache) {
        if (gCache[text]) { done(gCache[text]); return; }
    }

    NSMutableCharacterSet *cs = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [cs removeCharactersInString:@"&=?/+%#"];
    NSString *enc = [text stringByAddingPercentEncodingWithAllowedCharacters:cs] ?: @"";

    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:[NSString stringWithFormat:
            @"https://translate.googleapis.com/translate_a/single"
            @"?client=gtx&sl=auto&tl=%@&dt=t&q=%@", kLang, enc]]];
    r.timeoutInterval = 12;
    [r setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_3 like Mac OS X)"
        forHTTPHeaderField:@"User-Agent"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:r
      completionHandler:^(NSData *d, NSURLResponse *resp, NSError *e) {
        if (e || !d.length) return done(nil);
        id j = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        if (![j isKindOfClass:[NSArray class]] || ![(NSArray *)j count]) return done(nil);
        NSArray *segs = ((NSArray *)j)[0];
        if (![segs isKindOfClass:[NSArray class]]) return done(nil);
        NSMutableString *m = [NSMutableString string];
        for (id g in segs)
            if ([g isKindOfClass:[NSArray class]] && [(NSArray *)g count] &&
                [((NSArray *)g)[0] isKindOfClass:[NSString class]])
                [m appendString:((NSArray *)g)[0]];
        NSString *o = m.length ? [m copy] : nil;
        if (o) { @synchronized (gCache) { gCache[text] = o; } }
        done(o);
      }] resume];
}

#pragma mark - 悬浮按钮

@interface WATRButton : UIButton @end
@implementation WATRButton
@end

#pragma mark - 视图扫描

// 找最像「聊天输入框」的 UITextView：在屏幕下方 40%，可编辑，宽度较大
static UITextView *FindInputTextView(UIWindow *w) {
    __block UITextView *best = nil;
    __block CGFloat bestArea = 0;
    CGSize sz = w.bounds.size;

    __block void (^walk)(UIView *, int);
    walk = ^(UIView *v, int depth) {
        if (!v || depth > 40) return;
        if ([v isKindOfClass:[UITextView class]]) {
            UITextView *tv = (UITextView *)v;
            if (tv.isEditable && tv.window) {
                CGRect f = [tv convertRect:tv.bounds toView:w];
                // 必须在下半屏
                if (f.origin.y > sz.height * 0.5 && f.size.width > 60) {
                    CGFloat area = f.size.width * f.size.height;
                    if (area > bestArea) { bestArea = area; best = tv; }
                }
            }
        }
        for (UIView *s in v.subviews) walk(s, depth + 1);
    };
    walk(w, 0);
    return best;
}

// 找输入框附近的「发送」按钮：同父层级里的 UIButton，且靠近输入框右侧
static UIButton *FindSendButton(UIView *inputContainer, UITextView *tv, UIWindow *w) {
    if (!inputContainer || !tv) return nil;
    CGRect tr = [tv convertRect:tv.bounds toView:w];
    UIButton *best = nil;
    CGFloat bestDist = CGFLOAT_MAX;

    __block void (^walk)(UIView *, int);
    walk = ^(UIView *v, int d) {
        if (!v || d > 6) return;
        if ([v isKindOfClass:[UIButton class]]) {
            UIButton *b = (UIButton *)v;
            CGRect f = [b convertRect:b.bounds toView:w];
            // 同一水平带，且在输入框右侧
            if (fabs(CGRectGetMidY(f) - CGRectGetMidY(tr)) < 80 &&
                f.origin.x > CGRectGetMaxX(tr) - 10) {
                CGFloat dist = f.origin.x - CGRectGetMaxX(tr);
                if (dist < bestDist) { bestDist = dist; best = b; }
            }
        }
        for (UIView *s in v.subviews) walk(s, d + 1);
    };
    walk(inputContainer, 0);
    return best;
}

#pragma mark - 安装按钮

static void InstallTranslateButton(UIWindow *w) {
    UITextView *tv = FindInputTextView(w);
    if (!tv) return;

    // 找输入框的父容器（往上 3 层），在里面插按钮
    UIView *host = tv;
    for (int i = 0; i < 3 && host.superview; i++) host = host.superview;
    if (!host) return;
    if ([host viewWithTag:TAG_BTN]) return;

    UIButton *btn = [WATRButton buttonWithType:UIButtonTypeSystem];
    btn.tag = TAG_BTN;
    [btn setTitle:@"译" forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    btn.layer.cornerRadius = 16;
    btn.layer.shadowColor = [UIColor blackColor].CGColor;
    btn.layer.shadowOpacity = 0.15;
    btn.layer.shadowRadius = 4;
    btn.layer.shadowOffset = CGSizeMake(0, 1);
    btn.translatesAutoresizingMaskIntoConstraints = NO;

    [host addSubview:btn];
    [NSLayoutConstraint activateConstraints:@[
        [btn.widthAnchor  constraintEqualToConstant:32],
        [btn.heightAnchor constraintEqualToConstant:32],
        [btn.topAnchor    constraintEqualToAnchor:tv.topAnchor constant:-2],
        [btn.trailingAnchor constraintEqualToAnchor:tv.leadingAnchor constant:-6],
    ]];

    // 点击 → 翻译输入框内容
    [btn addTarget:btn action:@selector(wa_tap) forControlEvents:UIControlEventTouchUpInside];

    L(@"translate button installed");
}

@interface WATRButton (Action)
- (void)wa_tap;
@end

@implementation WATRButton (Action)
- (void)wa_tap {
    UIWindow *w = self.window;
    UITextView *tv = FindInputTextView(w);
    if (!tv || !tv.text.length) {
        [self flash:@"空"];
        return;
    }
    NSString *src = tv.text;
    [self flash:@"…"];
    TR(src, ^(NSString *out) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!out) { [self flash:@"×"]; return; }
            tv.text = out;
            [tv.delegate textViewDidChange:tv];
            [self flash:@"✓"];
            L(@"translated: %@ -> %@", src, out);
        });
    });
}

- (void)flash:(NSString *)t {
    NSString *old = [self titleForState:UIControlStateNormal];
    [self setTitle:t forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self setTitle:old forState:UIControlStateNormal];
    });
}
@end

#pragma mark - 定时扫描

static void StartScanner(void) {
    dispatch_source_t timer = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
        dispatch_get_main_queue());
    dispatch_source_set_timer(timer,
        dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC),
        1 * NSEC_PER_SEC, 200 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        @try {
            for (UIWindow *w in [UIApplication sharedApplication].windows) {
                if (w.hidden || w.alpha < 0.01) continue;
                InstallTranslateButton(w);
            }
        } @catch (NSException *e) {
            L(@"scan exc: %@", e.reason);
        }
    });
    dispatch_resume(timer);
}

#pragma mark - 入口

%ctor {
    L(@"loaded v2.0.0 pid=%d", getpid());
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        StartScanner();
    });
}
