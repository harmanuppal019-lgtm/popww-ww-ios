/* On-screen controls for iOS: a virtual stick (WASD), a look/click area, and the action buttons the
 * PC version's default controls use. Everything goes through the same host entry points the desktop
 * window uses, so the game cannot tell the difference between this and a keyboard and mouse.
 *
 * The layout follows a controller: left thumb = movement, right thumb = camera, buttons under the
 * right thumb. In menus a tap steers the game's own cursor there and clicks (host/gamephase.c), so
 * menus need no buttons at all.
 *
 * A connected MFi controller hides the overlay; touching the screen brings it back.
 */
#import "ios.h"
#include <math.h>
#include <stdio.h>
#include <unistd.h>

void input_key_hid(int usage, int down);
void input_mouse_button(int b, int down);
void dinput_mouse_move(int dx, int dy);
void gamephase_menu_tap(float nx, float ny);
int  gamephase_current(void);
int  ios_menu_visible(void);
void bink_skip(void);

/* USB HID usages (= SDL scancodes), as in the Android overlay */
enum { HID_A = 4, HID_C = 6, HID_D = 7, HID_E = 8, HID_R = 21, HID_S = 22, HID_W = 26, HID_X = 27,
       HID_ENTER = 40, HID_ESC = 41, HID_SPACE = 44, HID_RIGHT = 79, HID_LEFT = 80, HID_DOWN = 81,
       HID_UP = 82 };

static BOOL g_physical_pad;

/* Typing into the game. The profile-name field reads the keyboard through GetKeyboardState/ToAsciiEx
 * (host/user32.c) and DirectInput, so pressing the matching HID usage is all a character needs. Upper
 * case comes out of ToAsciiEx either way: VK 'A'..'Z' map to themselves. */
static int hid_usage_for(char c) {
    if (c >= 'a' && c <= 'z') return HID_A + (c - 'a');
    if (c >= 'A' && c <= 'Z') return HID_A + (c - 'A');
    if (c >= '1' && c <= '9') return 30 + (c - '1');
    if (c == '0') return 39;
    if (c == ' ') return HID_SPACE;
    if (c == '-') return 45;
    if (c == '.') return 55;
    return 0;
}

/* A press the game can see: it polls the keyboard once per frame, so hold each key a few frames. */
static void type_text(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        int u = hid_usage_for((char)[text characterAtIndex:i]);
        if (!u) continue;
        input_key_hid(u, 1);
        usleep(80 * 1000);
        input_key_hid(u, 0);
        usleep(80 * 1000);
    }
}

/* ------------------------------------------------------------------ button */

@interface RCButton : UIControl
@property (nonatomic) int hid;       /* keyboard usage to press, or 0 */
@property (nonatomic) int mouse;     /* 1 = left button, 2 = right, 0 = none */
@property (nonatomic, copy) void (^tapAction)(void);   /* for host calls such as bink_skip() */
@property (nonatomic) BOOL lit;
- (instancetype)initWithCaption:(NSString *)c diameter:(CGFloat)d;
@end

@implementation RCButton {
    UILabel *_label;
}
- (instancetype)initWithCaption:(NSString *)c diameter:(CGFloat)d {
    if ((self = [super initWithFrame:CGRectMake(0, 0, d, d)])) {
        self.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.35];
        self.layer.cornerRadius = d / 2;
        self.layer.borderWidth = 1.5;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.55].CGColor;
        self.layer.masksToBounds = YES;
        _label = [[UILabel alloc] initWithFrame:self.bounds];
        _label.text = c;
        _label.textAlignment = NSTextAlignmentCenter;
        _label.textColor = [UIColor colorWithWhite:1 alpha:0.9];
        _label.font = [UIFont systemFontOfSize:d * 0.26 weight:UIFontWeightSemibold];
        _label.adjustsFontSizeToFitWidth = YES;
        _label.userInteractionEnabled = NO;
        [self addSubview:_label];
        [self addTarget:self action:@selector(down) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(up) forControlEvents:UIControlEventTouchUpInside |
                                                         UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    }
    return self;
}
- (void)setLit:(BOOL)lit {
    _lit = lit;
    self.backgroundColor = lit ? [UIColor colorWithWhite:0.95 alpha:0.55] : [UIColor colorWithWhite:0.15 alpha:0.35];
}
- (void)down {
    self.lit = YES;
    NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
    if (![u objectForKey:@"RCHaptics"] || [u boolForKey:@"RCHaptics"]) {
        UIImpactFeedbackGenerator *h = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [h impactOccurred];
    }
    if (self.hid) input_key_hid(self.hid, 1);
    if (self.mouse) input_mouse_button(self.mouse - 1, 1);
    if (self.tapAction) self.tapAction();
}
- (void)up {
    BOOL was = self.lit;
    self.lit = NO;
    if (!was) return;
    if (self.hid) input_key_hid(self.hid, 0);
    if (self.mouse) input_mouse_button(self.mouse - 1, 0);
}
- (void)releaseButton { [self up]; }
@end

/* ------------------------------------------------------------------ stick */

/* Left thumb stick: eight-way WASD, so the game sees key presses exactly as a keyboard would. */
@interface RCStickView : UIView
- (void)release_all;
@end

@implementation RCStickView {
    CGFloat _radius;
    UIView *_knobView;
    int _sent;   /* bit 0 up, 1 down, 2 left, 3 right */
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.userInteractionEnabled = YES;
        self.multipleTouchEnabled = NO;
        _radius = f.size.width * 0.5 - 6;
        self.layer.cornerRadius = f.size.width / 2;
        self.layer.borderWidth = 1.5;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
        self.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.22];
        CGFloat k = _radius * 0.62;
        /* a plain UIView, not a UILabel: UILabel's private layer drops cornerRadius and draws a square */
        _knobView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, k, k)];
        _knobView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
        _knobView.layer.cornerRadius = k / 2;
        _knobView.layer.masksToBounds = YES;
        _knobView.userInteractionEnabled = NO;
        [self addSubview:_knobView];
        [self moveKnob:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f))];
    }
    return self;
}
- (void)moveKnob:(CGPoint)p {
    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat dx = p.x - c.x, dy = p.y - c.y;
    CGFloat len = sqrt(dx * dx + dy * dy);
    if (len > _radius) { dx = dx / len * _radius; dy = dy / len * _radius; }
    _knobView.center = CGPointMake(c.x + dx, c.y + dy);
}
- (void)report:(CGPoint)p {
    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat dx = (p.x - c.x) / _radius, dy = (p.y - c.y) / _radius;
    const CGFloat dead = 0.34f;
    int now = 0;
    if (dy < -dead) now |= 1;
    if (dy > dead) now |= 2;
    if (dx < -dead) now |= 4;
    if (dx > dead) now |= 8;
    int changed = now ^ _sent;
    if (changed & 1) input_key_hid(HID_W, (now & 1) != 0);
    if (changed & 2) input_key_hid(HID_S, (now & 2) != 0);
    if (changed & 4) input_key_hid(HID_A, (now & 4) != 0);
    if (changed & 8) input_key_hid(HID_D, (now & 8) != 0);
    _sent = now;
}
- (void)release_all {
    if (_sent & 1) input_key_hid(HID_W, 0);
    if (_sent & 2) input_key_hid(HID_S, 0);
    if (_sent & 4) input_key_hid(HID_A, 0);
    if (_sent & 8) input_key_hid(HID_D, 0);
    _sent = 0;
    [self moveKnob:CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds))];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    CGPoint p = [[touches anyObject] locationInView:self];
    [self moveKnob:p];
    [self report:p];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    CGPoint p = [[touches anyObject] locationInView:self];
    [self moveKnob:p];
    [self report:p];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e { [self release_all]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e { [self release_all]; }
@end

/* ------------------------------------------------------------------ look / tap area */

/* Right side of the picture: a drag is mouse motion (camera in play, cursor in menus); a tap is a click,
 * or in a menu a nudge of the cursor onto the tapped item followed by a click. */
@interface RCLookView : UIView
@end

@implementation RCLookView {
    CGPoint _last;
    BOOL _moved;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = YES;
    }
    return self;
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    _last = [[t anyObject] locationInView:self];
    _moved = NO;
}
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    CGPoint p = [[t anyObject] locationInView:self];
    CGFloat dx = p.x - _last.x, dy = p.y - _last.y;
    if (fabs(dx) + fabs(dy) > 3) _moved = YES;
    _last = p;
    /* a fixed gain: the game's own mouse speed setting scales it from here */
    dinput_mouse_move((int)lround(dx * 1.4), (int)lround(dy * 1.4));
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    if (_moved) return;
    CGPoint p = [[t anyObject] locationInView:self];
    if (gamephase_current() == 1) {
        CGRect b = self.bounds;
        gamephase_menu_tap((float)(p.x / b.size.width), (float)(p.y / b.size.height));
    } else {
        input_mouse_button(0, 1);
        input_mouse_button(0, 0);
    }
}
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { }
@end

/* ------------------------------------------------------------------ overlay */

@interface RCOverlayView : UIView
- (void)refreshPhase;
@end

@implementation RCOverlayView {
    RCLookView *_look;
    RCStickView *_stick;
    NSArray<RCButton *> *_buttons;
    RCButton *_skip;
    UIButton *_type;
    int _phase;
    BOOL _menuShown;
    BOOL _padShown;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [UIColor clearColor];
        _look = [[RCLookView alloc] initWithFrame:f];
        [self addSubview:_look];

        NSArray *defs = @[ @[ @"Jump", @(HID_SPACE), @0 ], @[ @"Attack", @0, @1 ], @[ @"Block", @0, @2 ],
                           @[ @"Kill", @(HID_E), @0 ], @[ @"Rewind", @(HID_R), @0 ], @[ @"Cam", @(HID_X), @0 ],
                           @[ @"Pause", @(HID_ESC), @0 ] ];
        NSMutableArray *bs = [NSMutableArray array];
        for (NSArray *def in defs) {
            RCButton *b = [[RCButton alloc] initWithCaption:def[0] diameter:78];
            b.hid = [def[1] intValue];
            b.mouse = [def[2] intValue];
            [bs addObject:b];
            [self addSubview:b];
        }
        _buttons = bs;

        _skip = [[RCButton alloc] initWithCaption:@"Skip" diameter:52];
        _skip.tapAction = ^{ bink_skip(); };
        [self addSubview:_skip];

        /* text entry: the game has no on-screen keyboard of its own */
        _type = [UIButton buttonWithType:UIButtonTypeSystem];
        _type.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.35];
        _type.layer.cornerRadius = 26;
        _type.layer.borderWidth = 1.5;
        _type.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.55].CGColor;
        [_type setTitle:@"ABC" forState:UIControlStateNormal];
        [_type setTitleColor:[UIColor colorWithWhite:1 alpha:0.9] forState:UIControlStateNormal];
        _type.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        [_type addTarget:self action:@selector(promptText) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_type];

        _stick = [[RCStickView alloc] initWithFrame:CGRectMake(0, 0, 210, 210)];
        [self addSubview:_stick];
        _phase = -1;
        [self layoutSubviews];
        /* Stay empty until the phase timer has run once. The overlay is installed before the game starts, so a
           refresh here would ask for a phase before the guest memory exists (and did crash the app on launch);
           it would also flash play controls over the startup logos. */
        _stick.hidden = YES;
        for (RCButton *b in _buttons) b.hidden = YES;
        _skip.hidden = YES;
        _type.hidden = YES;
        _look.hidden = YES;
    }
    return self;
}

/* Phases from host/gamephase.c: 0 play, 1 menu, 2 Bink movie. Controls belong to play alone;
   during a movie only Skip remains; in the game's own menus there is nothing to show. The native
   profile/save menu covers everything until it starts an action. */
- (void)refreshPhase {
    int phase = gamephase_current();
    BOOL menu = ios_menu_visible() != 0;
    BOOL pad = g_physical_pad;
    BOOL wasPlay = _phase == 0;
    BOOL phaseChanged = phase != _phase || menu != _menuShown || pad != _padShown;
    _phase = phase;
    _menuShown = menu;
    _padShown = pad;
    if (phaseChanged && (wasPlay || menu || pad)) [self releaseAll];

    BOOL play = !menu && !pad && phase == 0;
    BOOL movie = !menu && !pad && phase == 2;
    BOOL look = !menu && !pad && (phase == 0 || phase == 1);

    self.hidden = menu || pad;
    _stick.hidden = !play;
    for (RCButton *b in _buttons) b.hidden = !play;
    _skip.hidden = !movie;
    _type.hidden = !(look && phase == 1);
    _look.hidden = !look;
    _look.userInteractionEnabled = look;
    if (!play) [_stick release_all];
}

- (void)releaseAll {
    [_stick release_all];
    for (RCButton *b in _buttons) [b releaseButton];
    [_skip releaseButton];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat w = b.size.width, h = b.size.height;
    _look.frame = b;
    _stick.frame = CGRectMake(28, h - 238, 210, 210);
    CGFloat d = 78, rr = 128;
    CGPoint c = CGPointMake(w - 250, h - 120);
    const double angles[7] = { -0.25, -0.85, -1.45, -2.05, -2.65, -3.25, -3.85 };
    for (NSUInteger i = 0; i < _buttons.count; i++) {
        double a = angles[i];
        _buttons[i].frame = CGRectMake(c.x + cos(a) * rr - d / 2, c.y + sin(a) * rr - d / 2, d, d);
    }
    _skip.frame = CGRectMake(w - 76, 24, 52, 52);
    _type.frame = CGRectMake(w - 144, 24, 52, 52);
}
- (void)promptText {
    UIViewController *root = ios_root_vc();
    if (!root) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Type into the game"
                                                              message:@"Profile name, codes, ..."
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.placeholder = @"Prince";
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weak_alert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Type" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        NSString *s = weak_alert.textFields.firstObject.text;
        if (!s.length) return;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ type_text(s); });
    }]];
    [root presentViewController:a animated:YES completion:nil];
}
@end

static RCOverlayView *g_overlay;

/* A remote-tap harness for testing without touching the phone: Documents/tap.txt holds taps as
 * "x,y[,delay_ms]" per line, normalized to the window. Rewriting the file plays the sequence; this lets a
 * host test script drive the game's menus over USB (the same path a screen tap takes). */
static NSString *g_last_taps;
static NSString *tap_documents_dir(void) {
    NSString *game = [NSString stringWithUTF8String:ios_game_dir()];
    return game ? [game stringByDeletingLastPathComponent] : nil;
}
static void tap_check_file(void) {
    NSString *p = [tap_documents_dir() stringByAppendingPathComponent:@"tap.txt"];
    if (!p) return;
    NSString *s = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:NULL];
    if (!s || [s isEqualToString:g_last_taps]) return;
    g_last_taps = [s copy];
    int index = 0;
    for (NSString *line in [s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (!t.length || [t hasPrefix:@"#"]) continue;
        int delay = index * 900;
        if ([t hasPrefix:@"action="] || [t hasPrefix:@"menu="]) {
            NSString *cmd = [t hasPrefix:@"action="] ? [t substringFromIndex:7] : [t substringFromIndex:5];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                fprintf(stderr, "[menu] remote %s -> %d\n", t.UTF8String, ios_menu_debug(cmd));
            });
            index++;
            continue;
        }
        if ([t hasPrefix:@"key="]) {
            int usage = (int)strtol(t.UTF8String + 4, NULL, 0);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                fprintf(stderr, "[tap] key %d (menu %d)\n", usage, gamephase_current());
                input_key_hid(usage, 1);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    input_key_hid(usage, 0);
                });
            });
            index++;
            continue;
        }
        float x = 0, y = 0;
        int d = 0;
        int got = sscanf(t.UTF8String, "%f,%f,%d", &x, &y, &d);
        if (got < 2) continue;
        if (got >= 3) delay = d;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            fprintf(stderr, "[tap] %.3f %.3f (menu %d)\n", x, y, gamephase_current());
            gamephase_menu_tap(x, y);
        });
        index++;
    }
}

void ios_touch_install(UIView *parent) {
    g_overlay = [[RCOverlayView alloc] initWithFrame:parent.bounds];
    g_overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [parent addSubview:g_overlay];
    if (g_physical_pad) g_overlay.hidden = YES;
    [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *timer) { tap_check_file(); }];
    [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        [g_overlay refreshPhase];
    }];
}

void ios_touch_set_physical(int connected) {
    g_physical_pad = connected != 0;
    [g_overlay refreshPhase];
}
