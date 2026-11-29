/* iOS app shell: UIKit owns the main thread, the game gets the thread host/main.c creates.
 *
 * Order matters: the window (and therefore the CAMetalLayer the renderer draws into) must exist
 * before the game starts, so ios_window_setup() runs first, then rc_main() -- host/main.c with its
 * main() renamed -- creates the window handle, spawns the game thread and returns. didFinishLaunching
 * then returns into UIKit's run loop, which services touches and controller events.
 *
 * Two conveniences, both mirroring the Android build:
 *   - stderr also goes to Documents/popww.log (retrievable with the Files app if the console is not)
 *   - Documents/env.txt sets RC_* variables one per line, e.g. RC_LOG_IMPORTS=1
 */
#import "ios.h"
#import <AVFoundation/AVFoundation.h>
#include <os/proc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int rc_main(int argc, char **argv);   /* host/main.c, compiled with -Dmain=rc_main */

static NSString *docs_path(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
}

static void redirect_log(void) {
    NSString *p = [docs_path() stringByAppendingPathComponent:@"popww.log"];
    freopen([p fileSystemRepresentation], "a", stderr);
    setvbuf(stderr, NULL, _IOLBF, 0);
    fprintf(stderr, "\n===== launch %s =====\n", [[[NSDate date] description] UTF8String]);
}

/* RC_* variables from Documents/env.txt: one "NAME=value" per line, # starts a comment */
static void load_env_file(void) {
    NSString *p = [docs_path() stringByAppendingPathComponent:@"env.txt"];
    FILE *f = fopen([p fileSystemRepresentation], "r");
    if (!f) return;
    char line[1024];
    while (fgets(line, sizeof line, f)) {
        char *s = line;
        while (*s == ' ' || *s == '\t') s++;
        if (*s == '#' || *s == '\n' || !*s) continue;
        char *eq = strchr(s, '=');
        if (!eq) continue;
        *eq = 0;
        char *v = eq + 1;
        size_t n = strlen(v);
        while (n && (v[n - 1] == '\n' || v[n - 1] == '\r')) v[--n] = 0;
        setenv(s, v, 1);
        fprintf(stderr, "[env] %s=%s\n", s, v);
    }
    fclose(f);
}

/* host/dsound.c renders through AudioQueue, and an AudioQueue does not start until the app has an
 * audio session. Playback (rather than Ambient) keeps sound coming with the ringer switch on silent,
 * which is what we want while debugging audio. */
static void setup_audio_session(void) {
    AVAudioSession *s = [AVAudioSession sharedInstance];
    NSError *err = nil;
    if (![s setCategory:AVAudioSessionCategoryPlayback error:&err])
        fprintf(stderr, "[audio] category: %s\n", [[err description] UTF8String]);
    [s setPreferredSampleRate:44100 error:NULL];
    if (![s setActive:YES error:&err])
        fprintf(stderr, "[audio] activate: %s\n", [[err description] UTF8String]);
}

@interface RCAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation RCAppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    redirect_log();
    load_env_file();
    /* the number that decides whether ios will kill us under asset load: how much this app may
     * still allocate. Without the increased-memory-limit entitlement this is roughly 1.5-2 GB. */
    fprintf(stderr, "[mem] physical %llu MB, available to this app %llu MB\n",
            [NSProcessInfo processInfo].physicalMemory >> 20,
            (unsigned long long)(os_proc_available_memory() >> 20));
    setup_audio_session();
    ios_window_setup();
    ios_controllers_start();
    static char arg0[] = "popww";
    static char *argv[] = { arg0, NULL };
    rc_main(1, argv);          /* returns as soon as the game thread is running */
    return YES;
}
- (void)applicationWillTerminate:(UIApplication *)app { fflush(stderr); }
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([RCAppDelegate class]));
    }
}
