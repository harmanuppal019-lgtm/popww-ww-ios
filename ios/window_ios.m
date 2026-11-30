/* iOS host window: replaces host/window.c.
 *
 * The app owns a UIWindow whose root view is a CAMetalLayer-backed UIView (RCMetalView). The game
 * renders straight into that layer through wgpu's Metal backend (the same path macOS uses), so the
 * renderer needs no changes at all: it only reads g_metal_layer and g_window_w/h.
 *
 * Threading mirrors the desktop build: main() starts, rc_main() (host/main.c) creates the window,
 * spawns the game thread, and window_event_loop() returns at once -- UIKit then owns the main thread
 * for the touch overlay and controller events, exactly like SDLActivity does on Android.
 *
 * Game data lives in <Documents>/game so it can be copied in with the Files app or iTunes file
 * sharing, the same workflow the Porthole build uses.
 */
#import "ios.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <GameController/GameController.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* host/input.c */
void input_key_hid(int usage, int down);
void input_mouse_button(int b, int down);
void dinput_mouse_move(int dx, int dy);
void input_gamepad(int idx, int connected, uint32_t buttons, int lx, int ly, int rx, int ry);
/* host/bink.c, host/gamephase.c */
void bink_skip(void);
int  gamephase_current(void);
void gamephase_menu_tap(float nx, float ny);

void *g_metal_layer;                 /* CAMetalLayer the renderer draws into */
int g_window_w = 1024, g_window_h = 768;

extern uint32_t host_video_width(void), host_video_height(void);

/* ------------------------------------------------------------------ view */

@interface RCMetalView : UIView
@end

@interface RCViewController : UIViewController
@end

@implementation RCMetalView
+ (Class)layerClass { return [CAMetalLayer class]; }
- (BOOL)canBecomeFirstResponder { return YES; }
@end

@implementation RCViewController
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (void)viewDidLoad { [super viewDidLoad]; self.view.backgroundColor = [UIColor blackColor]; }
@end

static UIWindow *g_ui_window;
static RCMetalView *g_metal_view;

/* Called by the app delegate once UIKit exists. Sizes the drawable and publishes it to the renderer. */
void ios_window_setup(void) {
    CGRect screen = [UIScreen mainScreen].bounds;
    g_ui_window = [[UIWindow alloc] initWithFrame:screen];
    RCViewController *vc = [[RCViewController alloc] init];
    g_metal_view = [[RCMetalView alloc] initWithFrame:screen];
    vc.view = g_metal_view;
    g_ui_window.rootViewController = vc;
    [g_ui_window makeKeyAndVisible];

    CAMetalLayer *layer = (CAMetalLayer *)g_metal_view.layer;
    layer.opaque = YES;
    layer.framebufferOnly = YES;
    layer.contentsScale = [UIScreen mainScreen].scale;
    CGFloat scale = [UIScreen mainScreen].scale;
    layer.drawableSize = CGSizeMake(screen.size.width * scale, screen.size.height * scale);
    g_metal_layer = (__bridge void *)layer;
    g_window_w = (int)layer.drawableSize.width;
    g_window_h = (int)layer.drawableSize.height;
    fprintf(stderr, "window: %dx%d drawable (iOS)\n", g_window_w, g_window_h);
    [g_metal_view becomeFirstResponder];
    ios_touch_install(g_metal_view);
    ios_menu_install(g_metal_view);   /* above the touch overlay */
}

/* The overlay needs a view controller to present the keyboard alert from. */
UIViewController *ios_root_vc(void) { return g_ui_window.rootViewController; }

/* host/window.c API. The layer already exists by the time the game starts, so this only checks it. */
int window_create(const char *title) {
    (void)title;
    return g_metal_layer != NULL;
}

/* UIKit owns the main thread from here on: the app delegate returns into the run loop after rc_main(). */
void window_event_loop(void) { }

/* ------------------------------------------------------------------ game folder */

const char *ios_game_dir(void) {
    static char dir[2048];
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    snprintf(dir, sizeof dir, "%s/game", [docs fileSystemRepresentation]);
    struct stat st;
    if (stat(dir, &st) != 0 || !S_ISDIR(st.st_mode)) {
        mkdir(dir, 0755);
        fprintf(stderr, "[ios] no game folder at %s -- copy the game's files there with the Files app\n", dir);
    }
    return dir;
}

/* ------------------------------------------------------------------ controllers */

static NSMutableArray *g_pads;
static id g_pad_observer;

static void pad_report(GCController *c) {
    GCExtendedGamepad *p = c.extendedGamepad;
    if (!p) { input_gamepad(0, 0, 0, 0, 0, 0, 0); return; }
    uint32_t b = 0;
    if (p.buttonA.pressed) b |= 1u << 0;
    if (p.buttonB.pressed) b |= 1u << 1;
    if (p.buttonX.pressed) b |= 1u << 2;
    if (p.buttonY.pressed) b |= 1u << 3;
    if (p.leftShoulder.pressed) b |= 1u << 4;
    if (p.rightShoulder.pressed) b |= 1u << 5;
    if (p.leftTrigger.pressed) b |= 1u << 6;
    if (p.rightTrigger.pressed) b |= 1u << 7;
    if (p.buttonMenu.pressed) b |= 1u << 9;
    if (p.leftThumbstickButton.pressed) b |= 1u << 10;
    if (p.rightThumbstickButton.pressed) b |= 1u << 11;
    if (p.dpad.up.pressed) b |= 1u << 12;
    if (p.dpad.down.pressed) b |= 1u << 13;
    if (p.dpad.left.pressed) b |= 1u << 14;
    if (p.dpad.right.pressed) b |= 1u << 15;
    /* GameController: y is positive up; DirectInput wants positive down */
    int lx = (int)(p.leftThumbstick.xAxis.value * 32767.f), ly = (int)(-p.leftThumbstick.yAxis.value * 32767.f);
    int rx = (int)(p.rightThumbstick.xAxis.value * 32767.f), ry = (int)(-p.rightThumbstick.yAxis.value * 32767.f);
    input_gamepad(0, 1, b, lx, ly, rx, ry);
}

void ios_controllers_start(void) {
    g_pads = [NSMutableArray array];
    g_pad_observer = [[NSNotificationCenter defaultCenter]
        addObserverForName:GCControllerDidConnectNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) {
                    GCController *c = n.object;
                    [g_pads addObject:c];
                    c.extendedGamepad.valueChangedHandler = ^(GCExtendedGamepad *gp, GCControllerElement *el) { (void)gp; (void)el; pad_report(c); };
                    fprintf(stderr, "controller: %s\n", [[c vendorName] UTF8String]);
                    pad_report(c);
                    ios_touch_set_physical(1);
                }];
    [[NSNotificationCenter defaultCenter]
        addObserverForName:GCControllerDidDisconnectNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) {
                    [g_pads removeObject:n.object];
                    input_gamepad(0, 0, 0, 0, 0, 0, 0);
                    ios_touch_set_physical(g_pads.count > 0);
                }];
    if (GCController.controllers.count > 0) {
        for (GCController *c in GCController.controllers) {
            [g_pads addObject:c];
            c.extendedGamepad.valueChangedHandler = ^(GCExtendedGamepad *gp, GCControllerElement *el) { (void)gp; (void)el; pad_report(c); };
        }
        ios_touch_set_physical(1);
    }
    [GCController startWirelessControllerDiscoveryWithCompletionHandler:nil];
}
