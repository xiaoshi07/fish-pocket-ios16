// How the music capability reaches the Apple Music catalogue, which Objective-C cannot.
//
// The library half of `music` is MediaPlayer and lives in caps_music.m. The
// catalogue is MusicKit: searching it, its charts, playing from it and asking
// whether the user subscribes are all `async throws` on Swift value types, with
// no Objective-C surface — the same position WeatherKit and AlarmKit are in
// (DshAlarmBridge.h has the long version of the argument). So the framework
// calls are in Swift and this file is the seam.
//
// Same shape as the weather seam: the ObjC side owns the contract, the argument
// checks, the authorisation check, the write policy and every sentence a caller
// reads; the app registers an implementation at launch; the capability table in
// ios_native.m stays the single dispatch path.
//
// The iOS permission is the library's: MusicKit's authorisation and
// MediaPlayer's are one switch (Settings > Privacy & Security > Media & Apple
// Music), so caps_music.m checks it once for both halves.
#ifndef DSH_MUSIC_BRIDGE_H
#define DSH_MUSIC_BRIDGE_H

#import <Foundation/Foundation.h>
#import "dsh_ios_native.h"

NS_ASSUME_NONNULL_BEGIN

/// The error domain a provider fails in when the failure is one of the cases
/// below; any other error is MusicKit's own, passed through for its text.
extern NSString *const DshMusicCatalogErrorDomain;

typedef NS_ENUM(NSInteger, DshMusicCatalogError) {
  /// Apple would not issue the developer token: the App ID does not have the
  /// MusicKit app service. Nothing the user can switch on.
  DshMusicCatalogErrorNotEnabled = 1,
  /// No Apple Account is signed in to the Media & Purchases side of the device.
  DshMusicCatalogErrorNotSignedIn = 2,
  /// The user has not yet accepted Apple Music's privacy notice; opening the
  /// Music app once shows it.
  DshMusicCatalogErrorPrivacyAcknowledgement = 3,
  /// Playing from the catalogue needs an Apple Music subscription and this
  /// account has none. `userInfo[@"canSubscribe"]` says whether it could start one.
  DshMusicCatalogErrorNoSubscription = 4,
  /// An id that names nothing in the catalogue (of the kind asked for).
  /// `userInfo[@"missing"]` lists them.
  DshMusicCatalogErrorNotFound = 5,
};

/// What `playCatalog` shows the write policy before anything is played:
/// `summary` (titles and a count only, as the library's play does), then the
/// provider waits for `decided`. `go == NO` with a nil refusal is the user
/// cancelling the sheet; a refusal is the policy saying no.
typedef void (^DshMusicCatalogConfirm)(NSString *summary,
                                       void (^decided)(BOOL go, NSString *_Nullable refusal));

/// What the app implements so the catalogue half of `music` has something to call.
///
/// **A provider decides nothing** (§4.5). Arguments arrive checked: `types` is a
/// non-empty subset of song, album, artist, playlist (charts: no artist), `limit`
/// is 1–25, `artwork` is 0 (no artwork) or a side in pixels. It asks MusicKit
/// and lays the answer out in MusicKit's own order, without ranking, filtering
/// or merging anything.
///
/// Every completion is called exactly once, on any thread, with exactly one of
/// its two arguments non-nil.
@protocol DshMusicCatalogProviding <NSObject>

/// The catalogue's search, in the user's storefront: one array per type asked
/// for (`songs`, `albums`, `artists`, `playlists`), each in MusicKit's order.
- (void)searchCatalog:(NSString *)term
                types:(NSArray<NSString *> *)types
                limit:(NSInteger)limit
              artwork:(NSInteger)artwork
           completion:(void (^)(NSDictionary<NSString *, id> *_Nullable answer,
                                NSError *_Nullable error))done;

/// The storefront's most-played charts: per type asked for, the list of charts
/// MusicKit returned, each `{title, items}` with items as search lays them out.
- (void)chartsOfTypes:(NSArray<NSString *> *)types
                limit:(NSInteger)limit
              artwork:(NSInteger)artwork
           completion:(void (^)(NSDictionary<NSString *, id> *_Nullable answer,
                                NSError *_Nullable error))done;

/// `{canPlay, canSubscribe, cloudLibrary}`: what the account's Apple Music
/// subscription allows, as MusicKit reports it.
- (void)subscriptionWithCompletion:(void (^)(NSDictionary<NSString *, id> *_Nullable answer,
                                             NSError *_Nullable error))done;

/// Replace the Music app's queue with catalogue items and start it. `kind` is
/// `songs` (`ids` up to 100) or `album` / `playlist` (one id). The items are
/// looked up first, then `confirm` is called with a summary of what they really
/// are; only after it says go is the queue replaced. `shuffle` nil leaves the
/// user's shuffle setting as it is. `start`, for `songs` only, is the id of one
/// of them to begin with; the others stay in the queue before and after it, so
/// the player can still skip back and forward. nil starts at the first.
///
/// The answer: `played` (YES once the player was told to play), `kind`, `count`,
/// `name` for an album or playlist, `first` unless shuffled, `shuffle`. When
/// `confirm` said no, `played` is NO and the refusal, if there was one, is
/// passed back as `refusal` for caps_music.m to report.
- (void)playCatalogKind:(NSString *)kind
                    ids:(NSArray<NSString *> *)ids
                  start:(nullable NSString *)start
                shuffle:(nullable NSNumber *)shuffle
                confirm:(DshMusicCatalogConfirm)confirm
             completion:(void (^)(NSDictionary<NSString *, id> *_Nullable answer,
                                  NSError *_Nullable error))done;

@end

/// Registered once by the app at launch, next to `DshWeatherSetProvider`.
void DshMusicSetCatalogProvider(id<DshMusicCatalogProviding> _Nullable provider);
id<DshMusicCatalogProviding> _Nullable DshMusicCurrentCatalogProvider(void);

NS_ASSUME_NONNULL_END

#endif
