#ifndef RC_IOS_H
#define RC_IOS_H
#import <UIKit/UIKit.h>

void ios_window_setup(void);            /* window_ios.m: creates the window, the CAMetalLayer and the overlay */
const char *ios_game_dir(void);         /* <Documents>/game, created on first run */
void ios_controllers_start(void);       /* window_ios.m: MFi pads -> input_gamepad() */
void ios_touch_install(UIView *parent); /* touch_ios.m */
void ios_touch_set_physical(int connected);
UIViewController *ios_root_vc(void);    /* window_ios.m */

/* Native profile/save front-end (rc_menu.m). Installed above the touch overlay; while it is
 * presented the gameplay overlay stays hidden. */
void ios_menu_install(UIView *parent);
void ios_menu_present(void);
void ios_menu_dismiss(void);
int  ios_menu_visible(void);
int  ios_menu_debug(NSString *command);  /* tap.txt harness: action=..., menu=... */

#endif
