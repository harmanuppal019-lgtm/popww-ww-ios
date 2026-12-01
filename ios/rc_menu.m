/* Native profile/save front-end for iOS.
 *
 * The game's own profile menu is a cursor-driven PC screen; this view replaces it with a touch UI.
 * It reads POPWWProfiles directly (rc_profiles.m) and, when the player starts something, drives the
 * game's hidden menus with gamephase_menu_tap(). Keep the menu TEXT simple: the layout is dimensioned
 * for an iPhone 12 mini in landscape (812x375 points) and must also survive larger phones.
 *
 * Coordinates for the game menus live in Documents/menu.txt so they can be recalibrated over USB
 * without rebuilding:
 *
 *   profile_x=0.205  profile_y=0.320  profile_dy=0.058
 *   select_x=0.060   select_y=0.735
 *   continue_x=0.500 continue_y=0.300
 *   newgame_x=0.500  newgame_y=0.380
 *   load_x=0.500     load_y=0.460
 *   save_x=0.500     save_y=0.300  save_dy=0.060
 *
 * A missing action coordinate stops after the profile is selected, leaving the game's own menu on
 * screen (useful while calibrating). The driver logs [menu] lines to Documents/popww.log.
 */
#import "ios.h"
#import "rc_profiles.h"
#include <stdio.h>
#include <stdlib.h>

int gamephase_current(void);
void gamephase_menu_tap(float nx, float ny);

#pragma mark - palette

static UIColor *rc_gold(void) { return [UIColor colorWithRed:0.84 green:0.73 blue:0.49 alpha:1]; }
static UIColor *rc_gold_dim(void) { return [UIColor colorWithRed:0.84 green:0.73 blue:0.49 alpha:0.45]; }
static UIColor *rc_parchment(void) { return [UIColor colorWithRed:0.91 green:0.88 blue:0.81 alpha:1]; }
static UIColor *rc_muted(void) { return [UIColor colorWithWhite:0.72 alpha:1]; }
static UIColor *rc_red(void) { return [UIColor colorWithRed:0.82 green:0.30 blue:0.26 alpha:1]; }

static UIFont *rc_serif(CGFloat size, BOOL bold) {
    UIFont *f = [UIFont fontWithName:(bold ? @"Georgia-Bold" : @"Georgia") size:size];
    return f ?: [UIFont systemFontOfSize:size weight:(bold ? UIFontWeightBold : UIFontWeightRegular)];
}
static UIFont *rc_sans(CGFloat size, UIFontWeight w) { return [UIFont systemFontOfSize:size weight:w]; }

static NSString *rc_documents(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
}

#pragma mark - row

@interface RCRow : UIControl
@property (nonatomic, readonly) UILabel *titleLabel;
@property (nonatomic, readonly) UILabel *detailLabel;
@property (nonatomic) BOOL destructive;
@property (nonatomic) BOOL selectedRow;
+ (instancetype)rowWithTitle:(NSString *)title detail:(NSString *)detail;
@end

@implementation RCRow {
    UILabel *_accessory;
}
@synthesize selectedRow = _selectedRow;
@synthesize destructive = _destructive;
+ (instancetype)rowWithTitle:(NSString *)title detail:(NSString *)detail {
    RCRow *r = [[RCRow alloc] initWithFrame:CGRectZero];
    r.titleLabel.text = title;
    r.detailLabel.text = detail;
    r.detailLabel.hidden = detail.length == 0;
    [r setNeedsLayout];
    return r;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerRadius = 5;
        self.layer.borderWidth = 1;
        self.layer.borderColor = rc_gold_dim().CGColor;
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.045];
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = rc_serif(16.5, NO);
        _titleLabel.textColor = rc_parchment();
        _titleLabel.numberOfLines = 1;
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.75;
        [self addSubview:_titleLabel];
        _detailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _detailLabel.font = rc_sans(10.5, UIFontWeightRegular);
        _detailLabel.textColor = rc_muted();
        _detailLabel.numberOfLines = 1;
        _detailLabel.adjustsFontSizeToFitWidth = YES;
        _detailLabel.minimumScaleFactor = 0.75;
        [self addSubview:_detailLabel];
        _accessory = [[UILabel alloc] initWithFrame:CGRectZero];
        _accessory.text = @"\u203A";
        _accessory.font = rc_serif(24, NO);
        _accessory.textColor = rc_gold_dim();
        _accessory.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_accessory];
        self.exclusiveTouch = YES;
    }
    return self;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [self refresh];
}
- (void)setSelectedRow:(BOOL)s {
    _selectedRow = s;
    [self refresh];
}
- (void)setDestructive:(BOOL)d {
    _destructive = d;
    _titleLabel.textColor = d ? rc_red() : rc_parchment();
    _accessory.textColor = d ? [rc_red() colorWithAlphaComponent:0.5] : rc_gold_dim();
    [self refresh];
}
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.alpha = enabled ? 1 : 0.38;
}
- (void)refresh {
    if (!self.enabled) return;
    if (self.highlighted) {
        self.backgroundColor = [rc_gold() colorWithAlphaComponent:0.2];
        self.layer.borderColor = rc_gold().CGColor;
    } else if (_selectedRow) {
        self.backgroundColor = [rc_gold() colorWithAlphaComponent:0.14];
        self.layer.borderColor = rc_gold().CGColor;
    } else {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.045];
        self.layer.borderColor = rc_gold_dim().CGColor;
    }
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat x = 12, w = b.size.width - 12 - 24;
    if (self.detailLabel.hidden) {
        _titleLabel.frame = CGRectMake(x, 0, w, b.size.height);
    } else {
        _titleLabel.frame = CGRectMake(x, 5, w, b.size.height * 0.52);
        _detailLabel.frame = CGRectMake(x, b.size.height * 0.50, w, b.size.height * 0.40);
    }
    _accessory.frame = CGRectMake(b.size.width - 26, 0, 20, b.size.height);
}
@end

#pragma mark - menu

typedef NS_ENUM(NSInteger, RCMenuScreen) { RCScreenProfiles, RCScreenSaves, RCScreenInfo };

@interface RCMenuView : UIView
- (void)reload;
- (void)present;
- (void)dismiss;
- (BOOL)isPresented;
- (BOOL)debugCommand:(NSString *)command;
- (void)disableAutoPresent;
@end

@implementation RCMenuView {
    CAGradientLayer *_gradient;
    UIView *_glow;
    UILabel *_title;
    UILabel *_subtitle;
    UIView *_body;
    UIView *_footer;
    UIButton *_controlsButton, *_settingsButton, *_quitButton, *_backButton;
    UIScrollView *_scroll;
    UILabel *_leftHeading, *_rightHeading;
    UILabel *_profileSummary;
    NSMutableArray<RCRow *> *_profileRows;
    NSMutableArray<RCRow *> *_actionRows;
    NSArray<RCProfileInfo *> *_profiles;
    RCProfileInfo *_selectedProfile;
    RCMenuScreen _screen;
    UIView *_busy;
    UIActivityIndicatorView *_spinner;
    UILabel *_busyLabel;
    BOOL _presented;
    BOOL _busyRunning;
    NSTimer *_phaseTimer;
    BOOL _waitingForMenuPhase;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor blackColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.hidden = YES;  /* Start hidden; present when game reaches profile menu (phase 1) */

        _gradient = [CAGradientLayer layer];
        _gradient.colors = @[ (id)[UIColor colorWithRed:0.035 green:0.034 blue:0.038 alpha:1].CGColor,
                              (id)[UIColor colorWithRed:0.10 green:0.035 blue:0.035 alpha:1].CGColor,
                              (id)[UIColor colorWithRed:0.028 green:0.027 blue:0.030 alpha:1].CGColor ];
        _gradient.locations = @[ @0, @0.55, @1 ];
        _gradient.startPoint = CGPointMake(0.1, 0);
        _gradient.endPoint = CGPointMake(0.9, 1);
        [self.layer addSublayer:_gradient];

        _glow = [[UIView alloc] initWithFrame:CGRectZero];
        _glow.userInteractionEnabled = NO;
        _glow.backgroundColor = [UIColor colorWithRed:0.45 green:0.03 blue:0.04 alpha:0.22];
        _glow.layer.cornerRadius = 220;
        _glow.layer.masksToBounds = NO;
        _glow.layer.shadowColor = [UIColor colorWithRed:0.7 green:0.05 blue:0.05 alpha:0.55].CGColor;
        _glow.layer.shadowRadius = 120;
        _glow.layer.shadowOpacity = 1;
        _glow.layer.shadowOffset = CGSizeZero;
        [self addSubview:_glow];

        _title = [self labelWithFont:rc_serif(27, YES) color:rc_gold()];
        _title.text = @"WARRIOR WITHIN";
        [self addSubview:_title];
        _subtitle = [self labelWithFont:rc_sans(9.5, UIFontWeightSemibold) color:rc_muted()];
        _subtitle.text = @"PRINCE OF PERSIA";
        [self addSubview:_subtitle];

        _controlsButton = [self smallButton:@"CONTROLS" action:@selector(showControls)];
        _settingsButton = [self smallButton:@"SETTINGS" action:@selector(showSettings)];
        _quitButton = [self smallButton:@"QUIT" action:@selector(confirmQuit)];
        _quitButton.tintColor = rc_red();
        [_quitButton setTitleColor:rc_red() forState:UIControlStateNormal];
        _backButton = [self smallButton:@"BACK" action:@selector(backToProfiles)];
        _backButton.hidden = YES;
        [self addSubview:_controlsButton];
        [self addSubview:_settingsButton];
        [self addSubview:_quitButton];
        [self addSubview:_backButton];

        _body = [[UIView alloc] initWithFrame:CGRectZero];
        [self addSubview:_body];

        _footer = [[UIView alloc] initWithFrame:CGRectZero];
        [_footer addSubview:_quitButton];
        [self addSubview:_footer];

        _busy = [[UIView alloc] initWithFrame:CGRectZero];
        _busy.backgroundColor = [UIColor colorWithWhite:0 alpha:0.80];
        _busy.hidden = YES;
        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
        _spinner.color = rc_gold();
        [_busy addSubview:_spinner];
        _busyLabel = [self labelWithFont:rc_serif(17, NO) color:rc_parchment()];
        _busyLabel.textAlignment = NSTextAlignmentCenter;
        _busyLabel.numberOfLines = 2;
        [_busy addSubview:_busyLabel];
        [self addSubview:_busy];

        _profiles = @[];
        _profileRows = [NSMutableArray array];
        _actionRows = [NSMutableArray array];
        _screen = RCScreenProfiles;

        _waitingForMenuPhase = YES;
        _phaseTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
            [self checkGamePhase];
        }];
    }
    return self;
}

- (UILabel *)labelWithFont:(UIFont *)f color:(UIColor *)c {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.font = f;
    l.textColor = c;
    l.backgroundColor = [UIColor clearColor];
    return l;
}

- (UIButton *)smallButton:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:rc_gold() forState:UIControlStateNormal];
    b.titleLabel.font = rc_sans(9.5, UIFontWeightSemibold);
    b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];
    b.layer.cornerRadius = 4;
    b.layer.borderWidth = 1;
    b.layer.borderColor = rc_gold_dim().CGColor;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _gradient.frame = self.bounds;
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat left = safe.left + 22, right = safe.right + 22;
    CGFloat top = safe.top + 8, bottom = safe.bottom + 6;
    CGFloat usable = w - left - right;

    _glow.frame = CGRectMake(w * 0.30, -h * 0.30, w * 0.72, h * 1.4);
    _title.frame = CGRectMake(left, top, 330, 34);
    _subtitle.frame = CGRectMake(left + 2, top + 30, 330, 12);

    CGFloat bw = 74, bh = 24, gap = 6;
    CGFloat bx = w - right - bw;
    _settingsButton.frame = CGRectMake(bx, top + 2, bw, bh);
    _controlsButton.frame = CGRectMake(bx - bw - gap, top + 2, bw, bh);
    _backButton.frame = CGRectMake(bx, top + 2, bw, bh);

    _body.frame = CGRectMake(left, top + 48, usable, h - (top + 48) - (bottom + 34));
    _footer.frame = CGRectMake(left, h - bottom - 28, usable, 26);
    _quitButton.frame = CGRectMake(usable - 66, 0, 66, 26);

    _busy.frame = self.bounds;
    _spinner.center = CGPointMake(w / 2, h / 2 - 18);
    _busyLabel.frame = CGRectMake(60, h / 2 + 14, w - 120, 48);
    if (_busyRunning) [_spinner startAnimating];
}

- (void)present {
    _presented = YES;
    self.hidden = NO;
    _waitingForMenuPhase = NO;
    [self reload];
}
- (void)dismiss {
    _presented = NO;
    self.hidden = YES;
}
- (BOOL)isPresented { return _presented && !self.hidden; }
- (void)disableAutoPresent { _waitingForMenuPhase = NO; }

- (void)checkGamePhase {
    int phase = gamephase_current();
    if (_waitingForMenuPhase) {
        /* Phase 1 = game's own menu (profile menu appears after intros) */
        if (phase == 1) {
            fprintf(stderr, "[menu] game reached profile menu (phase 1), presenting native menu\n");
            [self present];
        }
    } else if (_presented && !self.hidden) {
        /* If menu is presented but game left the menu phase, dismiss */
        if (phase != 1) {
            fprintf(stderr, "[menu] game left menu phase (%d), dismissing native menu\n", phase);
            [self dismiss];
        }
    }
}

#pragma mark profiles

- (void)reload {
    _profiles = RCProfilesLoad();
    if (!_selectedProfile || ![_profiles containsObject:_selectedProfile]) {
        _selectedProfile = RCProfileMostRecent(_profiles) ?: _profiles.firstObject;
    }
    _screen = RCScreenProfiles;
    [self buildProfileScreen];
}

- (void)clearBody {
    for (UIView *v in _body.subviews) [v removeFromSuperview];
    [_profileRows removeAllObjects];
    [_actionRows removeAllObjects];
    _scroll = nil;
    _leftHeading = nil;
    _rightHeading = nil;
    _profileSummary = nil;
    _backButton.hidden = YES;
    _controlsButton.hidden = NO;
    _settingsButton.hidden = NO;
}

- (UIScrollView *)scrollIn:(UIView *)parent {
    UIScrollView *s = [[UIScrollView alloc] initWithFrame:parent.bounds];
    s.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    s.showsVerticalScrollIndicator = YES;
    s.alwaysBounceVertical = NO;
    [parent addSubview:s];
    return s;
}

- (UIStackView *)stackInScroll:(UIScrollView *)scroll spacing:(CGFloat)spacing {
    UIStackView *st = [[UIStackView alloc] initWithFrame:CGRectZero];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = spacing;
    st.alignment = UIStackViewAlignmentFill;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [st.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [st.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [st.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [st.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];
    return st;
}

- (void)buildProfileScreen {
    [self clearBody];
    _screen = RCScreenProfiles;
    [self layoutIfNeeded];
    CGRect b = _body.bounds;
    CGFloat sidebar = MIN(248, b.size.width * 0.36);
    CGFloat split = 14;

    UIView *leftPanel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sidebar, b.size.height)];
    leftPanel.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    [ _body addSubview:leftPanel];
    UIView *rightPanel = [[UIView alloc] initWithFrame:CGRectMake(sidebar + split, 0, b.size.width - sidebar - split, b.size.height)];
    rightPanel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_body addSubview:rightPanel];

    _leftHeading = [self labelWithFont:rc_sans(9, UIFontWeightSemibold) color:rc_gold_dim()];
    _leftHeading.text = @"PROFILES";
    _leftHeading.frame = CGRectMake(2, 0, sidebar, 12);
    [leftPanel addSubview:_leftHeading];
    UIView *leftScrollHost = [[UIView alloc] initWithFrame:CGRectMake(0, 16, sidebar, b.size.height - 16)];
    leftScrollHost.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    [leftPanel addSubview:leftScrollHost];
    UIScrollView *ls = [self scrollIn:leftScrollHost];
    UIStackView *lst = [self stackInScroll:ls spacing:6];
    ls.frame = leftScrollHost.bounds;

    if (_profiles.count == 0) {
        UILabel *empty = [self labelWithFont:rc_serif(14, NO) color:rc_muted()];
        empty.text = @"No profiles found. Copy the game data into Documents/game first.";
        empty.numberOfLines = 0;
        [lst addArrangedSubview:empty];
    }
    for (RCProfileInfo *p in _profiles) {
        RCSaveInfo *s = p.newestSave;
        NSString *detail = s ? [NSString stringWithFormat:@"%@ \u00B7 %@", s.chapterName, s.durationText] : @"No saved games";
        RCRow *r = [RCRow rowWithTitle:p.name detail:detail];
        r.selectedRow = (p == _selectedProfile);
        r.tag = [_profiles indexOfObject:p];
        [r addTarget:self action:@selector(profileTapped:) forControlEvents:UIControlEventTouchUpInside];
        [lst addArrangedSubview:r];
        [r.heightAnchor constraintEqualToConstant:44].active = YES;
        [_profileRows addObject:r];
    }
    RCRow *newRow = [RCRow rowWithTitle:@"+  NEW PROFILE" detail:nil];
    newRow.tag = -1;
    [newRow addTarget:self action:@selector(newProfileTapped) forControlEvents:UIControlEventTouchUpInside];
    [lst addArrangedSubview:newRow];
    [newRow.heightAnchor constraintEqualToConstant:40].active = YES;
    [_profileRows addObject:newRow];
    if (_profiles.count == 0) newRow.selectedRow = YES;

    [self buildProfileActionsIn:rightPanel];
}

- (void)buildProfileActionsIn:(UIView *)panel {
    CGFloat w = panel.bounds.size.width;
    _rightHeading = [self labelWithFont:rc_serif(25, YES) color:rc_gold()];
    _rightHeading.text = _selectedProfile.name ?: @"No Profile";
    _rightHeading.adjustsFontSizeToFitWidth = YES;
    _rightHeading.minimumScaleFactor = 0.65;
    _rightHeading.frame = CGRectMake(2, 0, w - 4, 31);
    [panel addSubview:_rightHeading];

    _profileSummary = [self labelWithFont:rc_sans(10.5, UIFontWeightRegular) color:rc_muted()];
    _profileSummary.numberOfLines = 2;
    RCSaveInfo *s = _selectedProfile.newestSave;
    if (s) {
        _profileSummary.text = [NSString stringWithFormat:@"%@  \u00B7  %@  \u00B7  %@\nLast played %@",
                                s.chapterName, s.levelName, s.durationText, s.dateText ?: @"unknown"];
    } else {
        _profileSummary.text = _selectedProfile ? @"No saved game in this profile." : @"Create a profile to begin.";
    }
    _profileSummary.frame = CGRectMake(2, 30, w - 4, 30);
    [panel addSubview:_profileSummary];

    UIView *host = [[UIView alloc] initWithFrame:CGRectMake(0, 64, w, panel.bounds.size.height - 64)];
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [panel addSubview:host];
    UIScrollView *sc = [self scrollIn:host];
    UIStackView *st = [self stackInScroll:sc spacing:6];
    sc.frame = host.bounds;

    BOOL hasSave = s != nil;
    RCRow *cont = [RCRow rowWithTitle:@"CONTINUE" detail:hasSave ? @"Resume the most recent save" : @"No saved game"];
    cont.enabled = hasSave && _selectedProfile != nil;
    [cont addTarget:self action:@selector(continueTapped) forControlEvents:UIControlEventTouchUpInside];
    [st addArrangedSubview:cont];
    [cont.heightAnchor constraintEqualToConstant:40].active = YES;
    [_actionRows addObject:cont];

    RCRow *ng = [RCRow rowWithTitle:@"NEW GAME" detail:@"Begin the story from the wreckage"];
    ng.enabled = _selectedProfile != nil;
    [ng addTarget:self action:@selector(newGameTapped) forControlEvents:UIControlEventTouchUpInside];
    [st addArrangedSubview:ng];
    [ng.heightAnchor constraintEqualToConstant:40].active = YES;
    [_actionRows addObject:ng];

    RCRow *load = [RCRow rowWithTitle:@"LOAD GAME" detail:_selectedProfile.saves.count ? [NSString stringWithFormat:@"%lu save%@", (unsigned long)_selectedProfile.saves.count, _selectedProfile.saves.count == 1 ? @"" : @"s"] : @"No saves"];
    load.enabled = _selectedProfile.saves.count > 0;
    [load addTarget:self action:@selector(loadTapped) forControlEvents:UIControlEventTouchUpInside];
    [st addArrangedSubview:load];
    [load.heightAnchor constraintEqualToConstant:40].active = YES;
    [_actionRows addObject:load];

    RCRow *del = [RCRow rowWithTitle:@"DELETE PROFILE" detail:@"Removes this profile and all of its saves"];
    del.destructive = YES;
    del.enabled = _selectedProfile != nil;
    [del addTarget:self action:@selector(deleteTapped) forControlEvents:UIControlEventTouchUpInside];
    [st addArrangedSubview:del];
    [del.heightAnchor constraintEqualToConstant:40].active = YES;
    [_actionRows addObject:del];

    _scroll = sc;
}

- (void)profileTapped:(RCRow *)r {
    if (r.tag < 0 || r.tag >= (NSInteger)_profiles.count) return;
    _selectedProfile = _profiles[r.tag];
    for (RCRow *row in _profileRows) row.selectedRow = (row.tag == r.tag);
    for (RCRow *row in _actionRows) row.enabled = YES;
    RCSaveInfo *s = _selectedProfile.newestSave;
    UILabel *summary = _profileSummary;
    summary.text = s ? [NSString stringWithFormat:@"%@  \u00B7  %@  \u00B7  %@\nLast played %@",
                        s.chapterName, s.levelName, s.durationText, s.dateText ?: @"unknown"]
                     : @"No saved game in this profile.";
    [self buildProfileScreen];
}

- (void)newProfileTapped {
    UIViewController *root = ios_root_vc();
    if (!root) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Profile"
                                                              message:@"Name (1-10 characters). It is stored exactly as the game stores it."
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.placeholder = @"Name";
        tf.returnKeyType = UIReturnKeyDone;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak RCMenuView *weakSelf = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        NSString *name = a.textFields.firstObject.text;
        NSError *e = nil;
        if (!RCProfileCreate(name, &e)) {
            UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Could Not Create Profile"
                                                                        message:e.localizedDescription ?: @"Unknown error"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [root presentViewController:err animated:YES completion:nil];
            return;
        }
        RCMenuView *ss = weakSelf;
        if (!ss) return;
        [ss reload];
        for (RCProfileInfo *p in ss->_profiles) {
            if ([p.name caseInsensitiveCompare:name] == NSOrderedSame) { ss->_selectedProfile = p; break; }
        }
        [ss buildProfileScreen];
        UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"Profile Created"
                                                                   message:@"The game scans its profile list at launch, so restart the app before selecting this profile."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [ok addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [root presentViewController:ok animated:YES completion:nil];
    }]];
    [root presentViewController:a animated:YES completion:nil];
}

- (void)deleteTapped {
    if (!_selectedProfile) return;
    UIViewController *root = ios_root_vc();
    NSString *msg = [NSString stringWithFormat:@"Delete \u201C%@\u201D and its %lu saved game%@? This cannot be undone.",
                     _selectedProfile.name, (unsigned long)_selectedProfile.saves.count,
                     _selectedProfile.saves.count == 1 ? @"" : @"s"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Delete Profile" message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak RCMenuView *weakSelf = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *act) {
        RCMenuView *ss = weakSelf;
        if (!ss) return;
        NSError *e = nil;
        if (!RCProfileDelete(ss->_selectedProfile, &e)) {
            UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Could Not Delete"
                                                                        message:e.localizedDescription ?: @"Unknown error"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [root presentViewController:err animated:YES completion:nil];
            return;
        }
        ss->_selectedProfile = nil;
        [ss reload];
    }]];
    [root presentViewController:a animated:YES completion:nil];
}

#pragma mark saves

- (void)loadTapped {
    if (!_selectedProfile) return;
    [self buildSavesScreen];
}

- (void)buildSavesScreen {
    [self clearBody];
    _screen = RCScreenSaves;
    [self layoutIfNeeded];
    CGRect b = _body.bounds;
    _rightHeading = [self labelWithFont:rc_serif(22, YES) color:rc_gold()];
    _rightHeading.text = [NSString stringWithFormat:@"LOAD GAME  \u00B7  %@", _selectedProfile.name];
    _rightHeading.frame = CGRectMake(2, 0, b.size.width - 4, 30);
    [_body addSubview:_rightHeading];

    UIView *host = [[UIView alloc] initWithFrame:CGRectMake(0, 38, b.size.width, b.size.height - 38)];
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_body addSubview:host];
    UIScrollView *sc = [self scrollIn:host];
    UIStackView *st = [self stackInScroll:sc spacing:6];
    sc.frame = host.bounds;

    NSArray<RCSaveInfo *> *saves = [_selectedProfile.saves sortedArrayUsingComparator:^NSComparisonResult(RCSaveInfo *a, RCSaveInfo *c) {
        if (a.slot != c.slot) return a.slot < c.slot ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    for (RCSaveInfo *s in saves) {
        NSString *detail = [NSString stringWithFormat:@"%@  \u00B7  %@%@", s.levelName, s.dateText ?: @"", s.valid ? @"" : @"  \u00B7  CHECKSUM BAD"];
        RCRow *r = [RCRow rowWithTitle:[NSString stringWithFormat:@"SAVE %ld  \u00B7  %@", (long)s.slot, s.chapterName] detail:detail];
        r.tag = [saves indexOfObject:s];
        [r addTarget:self action:@selector(saveTapped:) forControlEvents:UIControlEventTouchUpInside];
        [st addArrangedSubview:r];
        [r.heightAnchor constraintEqualToConstant:42].active = YES;
        [_actionRows addObject:r];
    }
    if (saves.count == 0) {
        UILabel *empty = [self labelWithFont:rc_serif(14, NO) color:rc_muted()];
        empty.text = @"This profile has no saved games.";
        [st addArrangedSubview:empty];
    }
    _scroll = sc;
    _backButton.hidden = NO;
    _controlsButton.hidden = YES;
    _settingsButton.hidden = YES;
}

- (void)saveTapped:(RCRow *)r {
    if (!_selectedProfile || r.tag < 0 || r.tag >= (NSInteger)_selectedProfile.saves.count) return;
    NSArray *saves = [_selectedProfile.saves sortedArrayUsingComparator:^NSComparisonResult(RCSaveInfo *a, RCSaveInfo *c) {
        return a.slot < c.slot ? NSOrderedAscending : a.slot > c.slot ? NSOrderedDescending : NSOrderedSame;
    }];
    RCSaveInfo *s = saves[r.tag];
    [self startAction:@"load" profile:_selectedProfile save:s];
}

- (void)backToProfiles {
    _screen = RCScreenProfiles;
    [self buildProfileScreen];
}

#pragma mark actions

- (void)continueTapped {
    RCSaveInfo *s = _selectedProfile.newestSave;
    if (s) [self startAction:@"continue" profile:_selectedProfile save:s];
}
- (void)newGameTapped {
    [self startAction:@"newgame" profile:_selectedProfile save:nil];
}

- (NSDictionary<NSString *, NSNumber *> *)menuConfig {
    NSMutableDictionary *d = [@{
        @"profile_x": @0.205, @"profile_y": @0.320, @"profile_dy": @0.058,
        @"select_x": @0.060, @"select_y": @0.735,
        @"continue_x": @0.0, @"continue_y": @0.0,
        @"newgame_x": @0.0, @"newgame_y": @0.0,
        @"load_x": @0.0, @"load_y": @0.0,
        @"save_x": @0.0, @"save_y": @0.0, @"save_dy": @0.060,
    } mutableCopy];
    NSString *p = [rc_documents() stringByAppendingPathComponent:@"menu.txt"];
    NSString *s = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *line in [s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (!t.length || [t hasPrefix:@"#"]) continue;
        NSRange eq = [t rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *k = [[t substringToIndex:eq.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *v = [[t substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSScanner *sc = [NSScanner scannerWithString:v];
        double f = 0;
        if ([sc scanDouble:&f] && f > 0) d[k] = @(f);
    }
    return d;
}

- (void)setBusy:(BOOL)busy text:(NSString *)text {
    _busyRunning = busy;
    _busy.hidden = !busy;
    _busyLabel.text = text;
    if (busy) [_spinner startAnimating]; else [_spinner stopAnimating];
    [self bringSubviewToFront:_busy];
}

- (void)startAction:(NSString *)action profile:(RCProfileInfo *)profile save:(RCSaveInfo *)save {
    if (_busyRunning) return;
    if (!profile) return;
    NSDictionary *cfg = [self menuConfig];
    [self setBusy:YES text:@"Entering the game\u2026"];
    fprintf(stderr, "[menu] start %s profile=%s save=%ld\n", action.UTF8String, profile.identifier.UTF8String, (long)(save.slot));

    /* The game's profile list is ordered by directory creation; PRINCE is older than HJ. Find this
       profile in that order to know which row to click. */
    NSArray<RCProfileInfo *> *byCreated = [_profiles sortedArrayUsingComparator:^NSComparisonResult(RCProfileInfo *a, RCProfileInfo *b) {
        NSDate *ac = a.created ?: a.modified, *bc = b.created ?: b.modified;
        if (ac && bc && ![ac isEqualToDate:bc]) return [ac compare:bc];
        return [a.identifier caseInsensitiveCompare:b.identifier];
    }];
    NSUInteger row = [byCreated indexOfObjectPassingTest:^BOOL(RCProfileInfo *p, NSUInteger idx, BOOL *stop) {
        return [p.identifier isEqualToString:profile.identifier];
    }];
    if (row == NSNotFound) row = 0;
    CGFloat px = [cfg[@"profile_x"] floatValue] + 0;
    CGFloat py = [cfg[@"profile_y"] floatValue] + [cfg[@"profile_dy"] floatValue] * (CGFloat)row;

    __weak RCMenuView *weakSelf = self;
    __block BOOL cancelled = NO;

    /* Wait for the game's profile menu. It may still be loading a logo movie. */
    __block int waits = 0;
    __block void (^waitForMenu)(void);
    waitForMenu = ^{
        RCMenuView *self2 = weakSelf;
        if (!self2 || !self2->_busyRunning) return;
        int phase = gamephase_current();
        if (phase == 1) {
            [self2 tap:px y:py];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)2.6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                RCMenuView *s2 = weakSelf;
                if (!s2 || !s2->_busyRunning) return;
                [s2 tap:[cfg[@"select_x"] floatValue] y:[cfg[@"select_y"] floatValue]];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)3.2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    [weakSelf actionMenu:action cfg:cfg save:save profile:profile];
                });
            });
            return;
        }
        if (++waits > 60) {
            [weakSelf finishAction:@"The game did not reach its profile menu."];
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)500 * NSEC_PER_MSEC), dispatch_get_main_queue(), waitForMenu);
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)400 * NSEC_PER_MSEC), dispatch_get_main_queue(), waitForMenu);
}

- (void)tap:(CGFloat)x y:(CGFloat)y {
    if (x <= 0 || y <= 0) return;
    fprintf(stderr, "[menu] tap %.3f %.3f\n", (double)x, (double)y);
    gamephase_menu_tap((float)x, (float)y);
}

- (void)actionMenu:(NSString *)action cfg:(NSDictionary *)cfg save:(RCSaveInfo *)save profile:(RCProfileInfo *)profile {
    if (!_busyRunning) return;
    NSString *key = [action isEqualToString:@"continue"] ? @"continue" : [action isEqualToString:@"newgame"] ? @"newgame" : @"load";
    CGFloat x = [cfg[[NSString stringWithFormat:@"%@_x", key]] floatValue];
    CGFloat y = [cfg[[NSString stringWithFormat:@"%@_y", key]] floatValue];
    if (x <= 0 || y <= 0) {
        fprintf(stderr, "[menu] %s coordinate not calibrated; leaving the game menu visible\n", key.UTF8String);
        [self finishAction:nil];
        return;
    }
    [self tap:x y:y];
    if ([action isEqualToString:@"load"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)2.8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            RCMenuView *s = self;
            if (!s->_busyRunning) return;
            CGFloat sx = [cfg[@"save_x"] floatValue];
            CGFloat sy = [cfg[@"save_y"] floatValue] + [cfg[@"save_dy"] floatValue] * (CGFloat)MAX(0, save.slot - 1);
            [s tap:sx y:sy];
            [s watchGameplay];
        });
    } else {
        [self watchGameplay];
    }
}

- (void)watchGameplay {
    __block int frames = 0;
    __block void (^watch)(void);
    __weak RCMenuView *weakSelf = self;
    watch = ^{
        RCMenuView *s = weakSelf;
        if (!s || !s->_busyRunning) return;
        /* 0 play, 2 movie: either way the native menu has done its job. */
        if (gamephase_current() != 1) { [s finishAction:nil]; return; }
        if (++frames > 50) { [s finishAction:nil]; return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)500 * NSEC_PER_MSEC), dispatch_get_main_queue(), watch);
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)500 * NSEC_PER_MSEC), dispatch_get_main_queue(), watch);
}

- (void)finishAction:(NSString *)error {
    _busyRunning = NO;
    [_spinner stopAnimating];
    _busy.hidden = YES;
    if (error) {
        fprintf(stderr, "[menu] %s\n", error.UTF8String);
        [self setBusy:NO text:nil];
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Could Not Start" message:error
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [ios_root_vc() presentViewController:a animated:YES completion:nil];
        [self buildProfileScreen];
        return;
    }
    fprintf(stderr, "[menu] dismissing native menu (phase %d)\n", gamephase_current());
    [self dismiss];
}

#pragma mark info screens

- (void)buildInfoWithTitle:(NSString *)title text:(NSString *)text {
    [self clearBody];
    _screen = RCScreenInfo;
    [self layoutIfNeeded];
    CGRect b = _body.bounds;
    _rightHeading = [self labelWithFont:rc_serif(22, YES) color:rc_gold()];
    _rightHeading.text = title;
    _rightHeading.frame = CGRectMake(2, 0, b.size.width - 4, 30);
    [_body addSubview:_rightHeading];
    UIScrollView *sc = [self scrollIn:_body];
    sc.frame = CGRectMake(0, 38, b.size.width, b.size.height - 38);
    UILabel *l = [self labelWithFont:rc_sans(12, UIFontWeightRegular) color:rc_parchment()];
    l.numberOfLines = 0;
    l.text = text;
    l.preferredMaxLayoutWidth = b.size.width - 8;
    l.frame = CGRectMake(2, 0, b.size.width - 8, 1);
    [l sizeToFit];
    sc.contentSize = CGSizeMake(b.size.width, l.frame.size.height + 12);
    [sc addSubview:l];
    _scroll = sc;
    _backButton.hidden = NO;
    _controlsButton.hidden = YES;
    _settingsButton.hidden = YES;
}

- (void)showControls {
    [self buildInfoWithTitle:@"CONTROLS" text:
        @"LEFT THUMB\n"
        @"The round stick moves the Prince. It sends W A S D, so it behaves exactly like the keyboard.\n\n"
        @"RIGHT THUMB\n"
        @"Drag anywhere on the right side to look around. In the game's own menus a tap places the cursor "
        @"and clicks.\n\n"
        @"BUTTONS\n"
        @"Jump = Space \u00B7 Attack = left mouse \u00B7 Block = right mouse \u00B7 Kill = E \u00B7 "
        @"Rewind = R \u00B7 Camera = X \u00B7 Pause = Esc.\n\n"
        @"MOVIES\n"
        @"During a Bink movie the buttons disappear and only Skip remains, at the top right.\n\n"
        @"The layout will be redesigned; the current buttons are deliberately plain so they are easy to replace."];
}

- (void)showSettings {
    NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
    BOOL haptics = [u objectForKey:@"RCHaptics"] ? [u boolForKey:@"RCHaptics"] : YES;
    [self buildInfoWithTitle:@"SETTINGS" text:
        [NSString stringWithFormat:
            @"WARRIOR WITHIN for iOS\nVersion %@ (%@)\n\n"
            @"Haptics on the touch buttons: %@\n"
            @"Touch controls are hidden in menus and cutscenes, and released when the phase changes.\n\n"
            @"The control layout is being redesigned. These settings will grow with it.",
            [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0",
            [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"1",
            haptics ? @"on" : @"off"]];
}

#pragma mark remote harness

/* Documents/tap.txt also accepts "action=continue", "action=newgame", "action=load=1",
   "action=select=HJ", "menu=hide" and "menu=show". This lets a USB test drive the native menu
   without touching the phone (and is how the menu was calibrated). */
- (BOOL)debugCommand:(NSString *)cmd {
    NSString *c = [cmd stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([c isEqualToString:@"hide"] || [c isEqualToString:@"dismiss"]) { [self dismiss]; return YES; }
    if ([c isEqualToString:@"show"] || [c isEqualToString:@"present"]) { [self present]; return YES; }
    if ([c isEqualToString:@"reload"]) { [self reload]; return YES; }
    if ([c isEqualToString:@"continue"]) { [self continueTapped]; return YES; }
    if ([c isEqualToString:@"newgame"]) { [self newGameTapped]; return YES; }
    if ([c hasPrefix:@"select="]) {
        NSString *who = [c substringFromIndex:7];
        for (RCProfileInfo *p in _profiles) {
            if ([p.identifier caseInsensitiveCompare:who] == NSOrderedSame || [p.name caseInsensitiveCompare:who] == NSOrderedSame) {
                _selectedProfile = p;
                [self buildProfileScreen];
                return YES;
            }
        }
        return NO;
    }
    if ([c hasPrefix:@"load="]) {
        NSInteger slot = [[c substringFromIndex:5] integerValue];
        for (RCSaveInfo *s in _selectedProfile.saves) {
            if (s.slot == slot) { [self startAction:@"load" profile:_selectedProfile save:s]; return YES; }
        }
        return NO;
    }
    return NO;
}

- (void)confirmQuit {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Quit"
                                                               message:@"Close the game? Your saves stay on the device."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Quit" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *act) {
        fflush(stderr);
        exit(0);
    }]];
    [ios_root_vc() presentViewController:a animated:YES completion:nil];
}

@end

#pragma mark - public

static RCMenuView *g_menu;

void ios_menu_install(UIView *parent) {
    if (g_menu) return;
    g_menu = [[RCMenuView alloc] initWithFrame:parent.bounds];
    [parent addSubview:g_menu];
    /* RC_NATIVE_MENU=0 keeps the PC profile menu visible, for calibration and as an escape hatch.
       Otherwise the native menu will auto-present when the game reaches its profile menu (phase 1). */
    const char *native = getenv("RC_NATIVE_MENU");
    if (native && atoi(native) == 0) {
        [g_menu disableAutoPresent];  /* disable auto-present */
    }
}

void ios_menu_present(void) {
    if (g_menu) [g_menu present];
}

void ios_menu_dismiss(void) {
    if (g_menu) [g_menu dismiss];
}

int ios_menu_visible(void) {
    return g_menu && [g_menu isPresented];
}

int ios_menu_debug(NSString *command) {
    return g_menu && [g_menu debugCommand:command] ? 1 : 0;
}
