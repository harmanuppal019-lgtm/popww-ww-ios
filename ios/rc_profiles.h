#ifndef RC_PROFILES_H
#define RC_PROFILES_H
#import <Foundation/Foundation.h>

/* Warrior Within profile/save files, decoded from the PC format:
 *
 *   POPWWProfiles/<dir>/Profile.DAT   "POP4" + WCHAR name[11] + sections
 *   POPWWProfiles/<dir>/SaveN.SAV     "SAV4" + level + chapter + time + SYSTEMTIME + CRC + size + state
 *
 * A section is { uint32 type, uint32 byte_len, uint32 crc, byte data[byte_len] }, where crc is the
 * JAMCRC (CRC-32 with the final xor omitted) of the data. The save's crc covers its state payload.
 * The profile name is not covered by any checksum, so a new profile can be made from
 * DefaultProfile.DAT by replacing the name; the game accepts it. */

typedef NS_ENUM(NSInteger, RCProfileSection) {
    RCProfileSectionControls = 1,
    RCProfileSectionVideo = 2,
    RCProfileSectionAudio = 4,
    RCProfileSectionGame = 8,
    RCProfileSectionUnlocks = 16,
};

@interface RCSaveInfo : NSObject
@property (nonatomic) NSInteger slot;
@property (nonatomic, copy) NSString *path;
@property (nonatomic) uint32_t level;
@property (nonatomic) uint32_t chapter;
@property (nonatomic) uint32_t playSeconds;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic) BOOL valid;
@property (nonatomic, readonly) NSString *levelName;
@property (nonatomic, readonly) NSString *chapterName;
@property (nonatomic, readonly) NSString *durationText;
@property (nonatomic, readonly) NSString *dateText;
@end

@interface RCProfileInfo : NSObject
@property (nonatomic, copy) NSString *name;        /* name in Profile.DAT (what the game shows) */
@property (nonatomic, copy) NSString *identifier;  /* directory name (what the filesystem uses) */
@property (nonatomic, copy) NSString *path;
@property (nonatomic, strong) NSArray<RCSaveInfo *> *saves;
@property (nonatomic, strong) NSDate *created;      /* directory creation order, the game's list order */
@property (nonatomic, strong) NSDate *modified;
@property (nonatomic, readonly) RCSaveInfo *newestSave;
@end

NSString *RCProfilesRoot(void);
NSArray<RCProfileInfo *> *RCProfilesLoad(void);
RCProfileInfo *RCProfileReload(NSString *identifier);
BOOL RCProfileCreate(NSString *name, NSError **error);
BOOL RCProfileDelete(RCProfileInfo *profile, NSError **error);

/* the most recently played profile, by its newest save, or nil */
RCProfileInfo *RCProfileMostRecent(NSArray<RCProfileInfo *> *profiles);

NSString *RCSaveLevelName(uint32_t level);
NSString *RCSaveChapterName(uint32_t chapter);

#endif
