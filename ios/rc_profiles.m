/* Warrior Within profiles and saves, for the native iOS front-end.
 *
 * The game keeps its data under <Documents>/game (ios_game_dir()), with one directory per profile:
 *
 *   POPWWProfiles/<dir>/Profile.DAT   "POP4" + WCHAR name[11] + sections
 *   POPWWProfiles/<dir>/SaveN.SAV     "SAV4" + level + chapter + time + SYSTEMTIME + CRC + size + state
 *
 * A profile section is { uint32 type, uint32 byte_len, uint32 crc, byte data[byte_len] }, the CRC
 * being the JAMCRC of the data. The profile name is not covered by any checksum, so a new profile
 * is made from DefaultProfile.DAT (or another profile) with only bytes 4..25 replaced.
 *
 * Save metadata: level and chapter ids, play time in seconds, and a Win32 SYSTEMTIME. The CRC covers
 * the 51,740-byte state payload; a save that fails it is still listed, but marked invalid.
 */
#import "rc_profiles.h"
#import "ios.h"
#include <zlib.h>

static NSString *const kProfileFile = @"Profile.DAT";
static NSString *const kProfileMagic = @"POP4";
static NSString *const kSaveMagic = @"SAV4";

static uint32_t rd32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static NSString *trimmed(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@implementation RCSaveInfo
- (NSString *)levelName { return RCSaveLevelName((uint32_t)self.level); }
- (NSString *)chapterName { return RCSaveChapterName((uint32_t)self.chapter); }
- (NSString *)durationText {
    uint32_t t = (uint32_t)MAX(0, self.playSeconds);
    uint32_t h = t / 3600, m = (t / 60) % 60, s = t % 60;
    if (h) return [NSString stringWithFormat:@"%u:%02u:%02u", h, m, s];
    return [NSString stringWithFormat:@"%u:%02u", m, s];
}
- (NSString *)dateText {
    if (!self.date) return @"";
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [[NSDateFormatter alloc] init];
        f.dateStyle = NSDateFormatterMediumStyle;
        f.timeStyle = NSDateFormatterShortStyle;
        f.doesRelativeDateFormatting = YES;
    });
    return [f stringFromDate:self.date];
}
@end

@implementation RCProfileInfo
- (RCSaveInfo *)newestSave {
    RCSaveInfo *best = nil;
    for (RCSaveInfo *s in self.saves) {
        if (!s.valid) continue;
        if (!best || (s.date && (!best.date || [s.date compare:best.date] == NSOrderedDescending))) best = s;
    }
    if (best) return best;
    for (RCSaveInfo *s in self.saves) if (!best || s.slot > best.slot) best = s;
    return best;
}
@end

#pragma mark - format

static RCSaveInfo *parse_save(NSString *path, NSInteger slot) {
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    if (d.length < 40) return nil;
    const uint8_t *p = d.bytes;
    if (memcmp(p, "SAV4", 4) != 0) return nil;
    RCSaveInfo *s = [RCSaveInfo new];
    s.slot = slot;
    s.path = path;
    s.level = rd32(p + 4);
    s.chapter = rd32(p + 8);
    s.playSeconds = rd32(p + 12);
    uint16_t w[8];
    for (int i = 0; i < 8; i++) w[i] = (uint16_t)(p[16 + 2 * i] | p[17 + 2 * i] << 8);
    if (w[0] >= 1970 && w[1] >= 1 && w[1] <= 12 && w[3] >= 1 && w[3] <= 31) {
        NSDateComponents *c = [NSDateComponents new];
        c.year = w[0]; c.month = w[1]; c.day = w[3];
        c.hour = w[4]; c.minute = w[5]; c.second = w[6];
        NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        s.date = [cal dateFromComponents:c];
    }
    uint32_t crc = rd32(p + 32);
    uint32_t size = rd32(p + 36);
    uint32_t avail = (uint32_t)d.length - 40;
    s.valid = size <= avail && (size == avail || size > 0);
    if (s.valid) {
        uLong c = crc32(0L, Z_NULL, 0);
        c = crc32(c, p + 40, size);
        s.valid = ((uint32_t)c ^ 0xffffffffu) == crc;
    }
    return s;
}

static BOOL read_profile(NSString *dir, NSString *path, RCProfileInfo **out) {
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    if (d.length < 26) return NO;
    const uint8_t *p = d.bytes;
    if (memcmp(p, "POP4", 4) != 0) return NO;
    NSMutableString *name = [NSMutableString string];
    for (int i = 0; i < 11; i++) {
        uint16_t c = (uint16_t)(p[4 + 2 * i] | p[5 + 2 * i] << 8);
        if (!c) break;
        [name appendFormat:@"%C", (unichar)c];
    }
    RCProfileInfo *pr = [RCProfileInfo new];
    pr.name = trimmed(name.length ? name : [dir lastPathComponent]);
    pr.identifier = [dir lastPathComponent];
    pr.path = dir;
    NSMutableArray<RCSaveInfo *> *saves = [NSMutableArray array];
    NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    for (NSString *f in files) {
        NSString *low = f.lowercaseString;
        if (![low hasPrefix:@"save"] || ![low hasSuffix:@".sav"]) continue;
        NSInteger slot = 0;
        NSScanner *sc = [NSScanner scannerWithString:low];
        if ([sc scanString:@"save" intoString:NULL]) [sc scanInteger:&slot];
        RCSaveInfo *s = parse_save([dir stringByAppendingPathComponent:f], slot);
        if (s) [saves addObject:s];
    }
    [saves sortUsingComparator:^NSComparisonResult(RCSaveInfo *a, RCSaveInfo *b) {
        if (a.slot != b.slot) return a.slot < b.slot ? NSOrderedAscending : NSOrderedDescending;
        return [a.path compare:b.path];
    }];
    pr.saves = saves;
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:dir error:NULL];
    pr.modified = attr[NSFileModificationDate] ?: [NSDate distantPast];
    pr.created = attr[NSFileCreationDate] ?: pr.modified;
    *out = pr;
    return YES;
}

NSString *RCProfilesRoot(void) {
    NSString *game = [NSString stringWithUTF8String:ios_game_dir()];
    return [game stringByAppendingPathComponent:@"POPWWProfiles"];
}

NSArray<RCProfileInfo *> *RCProfilesLoad(void) {
    NSString *root = RCProfilesRoot();
    NSArray<NSString *> *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:NULL];
    NSMutableArray<RCProfileInfo *> *out = [NSMutableArray array];
    for (NSString *e in entries) {
        if ([e hasPrefix:@"."]) continue;
        NSString *dir = [root stringByAppendingPathComponent:e];
        BOOL isDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;
        RCProfileInfo *pr = nil;
        if (read_profile(dir, [dir stringByAppendingPathComponent:kProfileFile], &pr)) {
            [out addObject:pr];
            continue;
        }
        /* Older builds sometimes duplicated the profile path one level down. Pick those up too, but
           never descend into the extra POPWWProfiles directory. */
        if ([e isEqualToString:@"POPWWProfiles"]) continue;
        NSArray<NSString *> *subs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *s in subs) {
            NSString *sd = [dir stringByAppendingPathComponent:s];
            BOOL sdDir = NO;
            if (![[NSFileManager defaultManager] fileExistsAtPath:sd isDirectory:&sdDir] || !sdDir) continue;
            if (read_profile(sd, [sd stringByAppendingPathComponent:kProfileFile], &pr)) {
                [out addObject:pr];
                break;
            }
        }
    }
    [out sortUsingComparator:^NSComparisonResult(RCProfileInfo *a, RCProfileInfo *b) {
        RCSaveInfo *as = a.newestSave, *bs = b.newestSave;
        if (as.date && bs.date && ![as.date isEqualToDate:bs.date]) return [bs.date compare:as.date];
        if (as && !bs) return NSOrderedAscending;
        if (!as && bs) return NSOrderedDescending;
        return [a.name caseInsensitiveCompare:b.name];
    }];
    return out;
}

RCProfileInfo *RCProfileReload(NSString *identifier) {
    if (!identifier.length) return nil;
    NSString *dir = [RCProfilesRoot() stringByAppendingPathComponent:identifier];
    RCProfileInfo *pr = nil;
    return read_profile(dir, [dir stringByAppendingPathComponent:kProfileFile], &pr) ? pr : nil;
}

static NSString *safe_identifier(NSString *name) {
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        if (c == '/' || c == '\\' || c == ':' || c == 0 || c < 0x20) continue;
        [s appendFormat:@"%C", c];
    }
    NSString *r = trimmed(s);
    if ([r hasPrefix:@"."] || [r isEqualToString:@"POPWWProfiles"]) return @"";
    return r;
}

BOOL RCProfileCreate(NSString *name, NSError **error) {
    name = trimmed(name ?: @"");
    if (!name.length || name.length > 10) {
        if (error) *error = [NSError errorWithDomain:@"RCProfiles" code:1 userInfo:
            @{NSLocalizedDescriptionKey: @"A profile name must have 1 to 10 characters."}];
        return NO;
    }
    NSString *ident = safe_identifier(name);
    if (!ident.length) {
        if (error) *error = [NSError errorWithDomain:@"RCProfiles" code:2 userInfo:
            @{NSLocalizedDescriptionKey: @"That name cannot be used as a folder name."}];
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = RCProfilesRoot();
    if (![fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSString *dir = [root stringByAppendingPathComponent:ident];
    if ([fm fileExistsAtPath:dir]) {
        if (error) *error = [NSError errorWithDomain:@"RCProfiles" code:3 userInfo:
            @{NSLocalizedDescriptionKey: @"A profile with that name already exists."}];
        return NO;
    }

    /* Template: the game's own DefaultProfile.DAT when present, else SafeProfile.DAT, else any existing
       profile. Only the name changes, so every section CRC stays valid. */
    NSString *template = nil;
    for (NSString *t in @[ @"DefaultProfile.DAT", @"SafeProfile.DAT" ]) {
        NSString *p = [root stringByAppendingPathComponent:t];
        if ([fm fileExistsAtPath:p]) { template = p; break; }
    }
    if (!template) {
        for (NSString *e in [fm contentsOfDirectoryAtPath:root error:NULL]) {
            NSString *p = [[root stringByAppendingPathComponent:e] stringByAppendingPathComponent:kProfileFile];
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) { template = p; break; }
        }
    }
    if (!template) {
        if (error) *error = [NSError errorWithDomain:@"RCProfiles" code:4 userInfo:
            @{NSLocalizedDescriptionKey: @"No profile template (DefaultProfile.DAT) was found in the game data."}];
        return NO;
    }
    NSMutableData *d = [NSMutableData dataWithContentsOfFile:template options:NSDataReadingMappedIfSafe error:error];
    if (!d || d.length < 26) {
        if (error) *error = [NSError errorWithDomain:@"RCProfiles" code:5 userInfo:
            @{NSLocalizedDescriptionKey: @"The profile template is damaged."}];
        return NO;
    }
    uint8_t *p = d.mutableBytes;
    if (memcmp(p, "POP4", 4) != 0) {
        if (error) *error = [NSError errorWithDomain:@"RCProfiles" code:6 userInfo:
            @{NSLocalizedDescriptionKey: @"The profile template is not a POP4 profile."}];
        return NO;
    }
    memset(p + 4, 0, 22);
    [name getBytes:p + 4 maxLength:20 usedLength:NULL encoding:NSUTF16LittleEndianStringEncoding
           options:0 range:NSMakeRange(0, name.length) remainingRange:NULL];   /* 10 chars + NUL */

    NSError *e = nil;
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:&e]) {
        if (error) *error = e;
        return NO;
    }
    if (![d writeToFile:[dir stringByAppendingPathComponent:kProfileFile] options:NSDataWritingAtomic error:&e]) {
        [fm removeItemAtPath:dir error:NULL];
        if (error) *error = e;
        return NO;
    }
    return YES;
}

BOOL RCProfileDelete(RCProfileInfo *profile, NSError **error) {
    if (!profile.identifier.length) return NO;
    NSString *root = [RCProfilesRoot() stringByStandardizingPath];
    NSString *dir = [profile.path stringByStandardizingPath];
    if (![dir hasPrefix:[root stringByAppendingString:@"/"]] || [dir isEqualToString:root]) {
        if (error) *error = [NSError errorWithDomain:@"RCProfiles" code:7 userInfo:
            @{NSLocalizedDescriptionKey: @"Refusing to delete a path outside the profile folder."}];
        return NO;
    }
    return [[NSFileManager defaultManager] removeItemAtPath:dir error:error];
}

RCProfileInfo *RCProfileMostRecent(NSArray<RCProfileInfo *> *profiles) {
    RCProfileInfo *best = nil;
    for (RCProfileInfo *p in profiles) {
        RCSaveInfo *s = p.newestSave;
        if (!s) continue;
        if (!best || !best.newestSave.date || (s.date && [s.date compare:best.newestSave.date] == NSOrderedDescending))
            best = p;
    }
    return best;
}

#pragma mark - names

/* Internal chapter ids seen in the save header. Fate's Dark Hand is 9 in the HJ save; the rest of
   the table is filled from the walkthrough where a save name is known and falls back to the number
   otherwise, so a new chapter never reads wrong. */
NSString *RCSaveChapterName(uint32_t chapter) {
    static NSDictionary<NSNumber *, NSString *> *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{
            @1: @"The Wreckage", @2: @"The Ruined Fortress", @3: @"First Steps in the Past",
            @4: @"Chasing the Girl in Black", @5: @"A Damsel in Distress", @6: @"Fate's Dark Hand",
            @7: @"A Helping Hand", @8: @"The Key and the Lock", @9: @"Fate's Dark Hand",
            @10: @"The Water Maiden", @11: @"Water and Gardens", @12: @"Clockwork and Gears",
            @13: @"The Second Tower", @14: @"The Door Is Open", @15: @"The Empress",
            @16: @"The Long Way Home", @17: @"You Cannot Change Your Fate", @18: @"A Throne and a Mask",
            @19: @"The Face of Time", @20: @"A Second Chance", @21: @"The Path of the Sandwraith",
            @22: @"Mirrored Fates", @23: @"The Race to the Throne", @24: @"The Death of a Prince",
            @25: @"The Warrior Within", @26: @"Dawning of a New Fate",
        };
    });
    NSString *n = names[@(chapter)];
    return n ?: [NSString stringWithFormat:@"Chapter %u", chapter];
}

NSString *RCSaveLevelName(uint32_t level) {
    switch (level) {
        case 29: return @"Southern Passage (Present)";
        default: return [NSString stringWithFormat:@"Level %u", level];
    }
}
