// music: search the user's own music library and the Apple Music catalogue, and
// drive the Music app's player.
//
// **Two sources, kept apart.** `search`, `playlists` and `play` are the library:
// `MPMediaQuery` answers from what the user bought, synced, or added from Apple
// Music, and from nothing else. `catalog`, `charts` and `play-catalog` are the
// Apple Music catalogue, through MusicKit — Swift-only, so it sits behind
// DshMusicBridge.h. Their ids are different things (a library persistent id is
// not a catalogue id), so the two are never mixed in one call. Searching the
// catalogue needs no subscription; playing from it does, and `play-catalog`
// says so rather than starting nothing.
//
// **Why the system player.** `systemMusicPlayer` is the Music app's own player:
// "what is playing" and "skip this" are then about what the user is actually
// listening to, and what `play` starts carries on after this app is suspended.
// The price is that `play` replaces the queue they had in Music, and that is
// state of theirs outside this app — which is why play, pause, next and previous
// are `writeOps` and obey the write policy, though nothing in the library itself
// is ever changed.
//
// **Persistent ids are 64-bit.** They routinely exceed 2^53, so as a JSON number
// one would come back from JS rounded to a neighbouring id that either does not
// exist or — worse — does. They cross as decimal strings in both directions, and
// a number is refused rather than converted.
#import "dsh_ios_native.h"
#import "DshMusicBridge.h"
#import "DshNativeBridge.h"
#import <MediaPlayer/MediaPlayer.h>
#import <UIKit/UIKit.h>

/// A common word matches thousands of titles and the reply crosses into JS as
/// one JSON string. These bound the size of the reply, not which matches are
/// worth seeing, so `total` and `truncated` always say what was left out (§4.5).
static const NSUInteger kDefaultSearchLimit = 25;
static const NSUInteger kMaxSearchLimit = 100;
static const NSUInteger kMaxPlaylists = 200;

/// Each id in `songs` is its own library lookup. Past this many the caller
/// means an album or a playlist, and those are one lookup each.
static const NSUInteger kMaxQueuedSongs = 200;

/// How long `play` waits for the Music app to say the queue is ready.
///
/// `prepareToPlayWithCompletionHandler:` answers from another process, and
/// there are cases where it does not answer at all: the Simulator has no Music
/// app behind the player, and a device whose user deleted Music is in the same
/// position. Without a deadline that is a Promise that never settles (§4.3.2).
/// Long enough for a song that is not downloaded to start buffering on a poor
/// connection, short enough that an agent is not left waiting on a player that
/// is not there.
static const NSTimeInterval kPrepareTimeout = 20;

static NSString *const kDeniedMessage =
    DSH_REFUSED("denied") @"music library access is off for this app. The user can turn it on in Settings > Privacy & "
     "Security > Media & Apple Music. iOS only asks once, so it cannot be requested again from here";

/// `Restricted` is not this user saying no: Screen Time or a management profile
/// has closed the media library to apps, and no switch in this app changes that.
static NSString *const kRestrictedMessage =
    DSH_REFUSED("restricted") @"the music library is restricted on this device, most likely by Screen Time or a management "
     "profile. Nothing was read or played, and the app cannot lift that restriction";

/// Names the screen's place rather than its title: this file is not translated
/// and the screen is, so a quoted title would drift from the one on display.
static NSString *const kNotEnabledMessage =
    DSH_REFUSED("off") @"the user has not switched music access on for this app yet. Nothing was read or played. Tell "
     "them they can turn it on themselves under Device capabilities in Connectors on the app's Explore "
     "tab — only they can grant it, and iOS asks once per app, so the app will not ask on its own.";

static NSString *const kPrepareTimeoutMessage =
    @"the Music app did not report the queue ready within 20 seconds, so this app stopped waiting "
     "and did not start playback. The queue in Music was already replaced with the new selection. "
     "The usual causes are songs that are not downloaded on a slow or absent connection, or the "
     "Music app not being installed. `now` shows what Music is doing";

/// A library query is synchronous and goes to the media database; on a library
/// of tens of thousands of songs that is long enough to matter. Neither Node's
/// thread nor the main thread is a place to wait for it.
static dispatch_queue_t music_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.music",
                                  dispatch_queue_attr_make_with_qos_class(
                                    DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  });
  return queue;
}

#pragma mark - Authorisation

/// nil when the library may be read, otherwise the sentence to refuse with.
/// Never prompts: `requestAuthorization:` *is* the prompt, the user gets it once
/// per install, and spending it belongs to them on the capability screen (§5.5).
///
/// Every operation goes through this, the player ones included. The now-playing
/// item is a row of the same library, and a player that answered while the
/// library refused would be a way to read it one song at a time.
static NSString *authorization_refusal(void) {
  switch (MPMediaLibrary.authorizationStatus) {
    case MPMediaLibraryAuthorizationStatusAuthorized:
      return nil;
    case MPMediaLibraryAuthorizationStatusDenied:
      return kDeniedMessage;
    case MPMediaLibraryAuthorizationStatusRestricted:
      return kRestrictedMessage;
    case MPMediaLibraryAuthorizationStatusNotDetermined:
    default:
      return kNotEnabledMessage;
  }
}

void DshMusicGrantAccess(void (^done)(BOOL granted, NSString *error)) {
  if (MPMediaLibrary.authorizationStatus != MPMediaLibraryAuthorizationStatusNotDetermined) {
    // Already answered. iOS will not ask again, so report the standing answer
    // instead of raising a dialog that will not appear.
    NSString *refusal = authorization_refusal();
    done(refusal == nil, refusal);
    return;
  }
  // Without NSAppleMusicUsageDescription in Info.plist this call does not fail,
  // it kills the app. The key is part of this capability, not an extra.
  dsh_native_on_main(^{
    [MPMediaLibrary requestAuthorization:^(MPMediaLibraryAuthorizationStatus chosen) {
      (void)chosen;
      NSString *refusal = authorization_refusal();
      done(refusal == nil, refusal);
    }];
  });
}

#pragma mark - Ids

static NSString *id_string(MPMediaEntityPersistentID persistentID) {
  return [NSString stringWithFormat:@"%llu", (unsigned long long)persistentID];
}

/// The id a caller sent back, or nil when it is not a decimal string that fits
/// 64 bits. A JSON number is refused on purpose even though it could be read:
/// by the time it is an NSNumber it has been through a double, and an id that
/// lost its low bits there still looks like an id.
static NSNumber *parse_id(id value) {
  if (![value isKindOfClass:NSString.class]) return nil;
  NSString *string = value;
  if (string.length == 0 || string.length > 20) return nil;
  NSCharacterSet *notDigits =
    [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
  if ([string rangeOfCharacterFromSet:notDigits].location != NSNotFound) return nil;
  errno = 0;
  unsigned long long parsed = strtoull(string.UTF8String, NULL, 10);
  if (errno == ERANGE) return nil;
  return @(parsed);
}

#pragma mark - The four kinds

static NSArray<NSString *> *kinds(void) {
  return @[@"song", @"album", @"artist", @"playlist"];
}

static MPMediaQuery *query_for_kind(NSString *kind) {
  if ([kind isEqualToString:@"album"]) return [MPMediaQuery albumsQuery];
  if ([kind isEqualToString:@"artist"]) return [MPMediaQuery artistsQuery];
  if ([kind isEqualToString:@"playlist"]) return [MPMediaQuery playlistsQuery];
  return [MPMediaQuery songsQuery];
}

/// The property `search` compares the caller's text against: each kind's own
/// name and nothing else. One field per kind is the framework's shape — a
/// predicate takes one property, and predicates only AND together — so "title
/// or artist" would be two queries merged by an order of our choosing (§4.5).
static NSString *name_property(NSString *kind) {
  if ([kind isEqualToString:@"album"]) return MPMediaItemPropertyAlbumTitle;
  if ([kind isEqualToString:@"artist"]) return MPMediaItemPropertyArtist;
  if ([kind isEqualToString:@"playlist"]) return MPMediaPlaylistPropertyName;
  return MPMediaItemPropertyTitle;
}

static NSString *id_property(NSString *kind) {
  if ([kind isEqualToString:@"album"]) return MPMediaItemPropertyAlbumPersistentID;
  if ([kind isEqualToString:@"artist"]) return MPMediaItemPropertyArtistPersistentID;
  if ([kind isEqualToString:@"playlist"]) return MPMediaPlaylistPropertyPersistentID;
  return MPMediaItemPropertyPersistentID;
}

static NSDictionary *song_json(MPMediaItem *item) {
  return @{
    @"id": id_string(item.persistentID),
    @"title": item.title ?: @"",
    @"artist": item.artist ?: @"",
    @"album": item.albumTitle ?: @"",
    @"duration": @(item.playbackDuration),
    // In the library but not on the phone. It plays only with a connection, and
    // a caller about to promise music on a flight needs to see that first.
    @"cloud": @(item.cloudItem),
  };
}

/// An album or an artist is not a record in MediaPlayer, only a grouping of
/// songs, so its id and name are read off the group's representative item.
/// A playlist is a record and carries its own.
static NSDictionary *collection_json(NSString *kind, MPMediaItemCollection *collection) {
  MPMediaItem *item = collection.representativeItem;
  if ([kind isEqualToString:@"album"]) {
    return @{
      @"id": id_string(item.albumPersistentID),
      @"title": item.albumTitle ?: @"",
      // Two albums called "Greatest Hits" are told apart by this and by nothing
      // else in the reply.
      @"artist": item.albumArtist ?: item.artist ?: @"",
      @"count": @(collection.count),
    };
  }
  if ([kind isEqualToString:@"artist"]) {
    return @{
      @"id": id_string(item.artistPersistentID),
      @"name": item.artist ?: @"",
      @"count": @(collection.count),
    };
  }
  MPMediaPlaylist *playlist = (MPMediaPlaylist *)collection;
  return @{
    @"id": id_string(playlist.persistentID),
    @"name": playlist.name ?: @"",
    @"count": @(playlist.count),
  };
}

#pragma mark - Artwork

/// The largest side `artwork` may ask for. A page shows covers at thumbnail and
/// now-playing sizes; past this the reply grows faster than the picture improves.
static const NSInteger kMaxArtwork = 1000;

/// `artwork`, the side in pixels a caller wants covers at, or 0 for none. Only a
/// page asks (a Mini App): to an agent a picture in the text is tokens it cannot see.
static BOOL read_artwork(NSDictionary *args, NSInteger *side, NSString **error) {
  id value = args[@"artwork"];
  if (value == nil || value == NSNull.null) { *side = 0; return YES; }
  if (![value isKindOfClass:NSNumber.class] || [value integerValue] < 0 || [value integerValue] > kMaxArtwork) {
    *error = [NSString stringWithFormat:@"'artwork' must be a size in pixels from 0 to %ld", (long)kMaxArtwork];
    return NO;
  }
  *side = [value integerValue];
  return YES;
}

/// `json` with the cover as a JPEG data URL under `artwork` (null when there is
/// none). The library's artwork is an image on the phone, not a link, so it has
/// to travel as data. Drawn at scale 1 so `side` is pixels, whatever the screen.
static NSDictionary *with_artwork(NSDictionary *json, MPMediaItemArtwork *artwork, NSInteger side) {
  if (side <= 0) return json;
  NSMutableDictionary *result = [json mutableCopy];
  result[@"artwork"] = NSNull.null;
  UIImage *image = [artwork imageWithSize:CGSizeMake(side, side)];
  if (image != nil && image.size.width > 0 && image.size.height > 0) {
    CGFloat scale = MIN(1, side / MAX(image.size.width, image.size.height));
    CGSize size = CGSizeMake(round(image.size.width * scale), round(image.size.height * scale));
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    format.opaque = YES;
    UIImage *drawn = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
                      imageWithActions:^(UIGraphicsImageRendererContext *context) {
      [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];
    NSData *jpeg = UIImageJPEGRepresentation(drawn, 0.8);
    if (jpeg.length > 0) {
      result[@"artwork"] = [@"data:image/jpeg;base64," stringByAppendingString:[jpeg base64EncodedStringWithOptions:0]];
    }
  }
  return result;
}

#pragma mark - Reading the library

static void search_library(NSDictionary *args, DshNativeReply reply) {
  NSString *needle = args[@"query"];
  if (![needle isKindOfClass:NSString.class] || needle.length == 0) {
    reply(nil, @"search needs 'query', the text to look for");
    return;
  }
  NSString *kind = args[@"kind"] ?: @"song";
  if (![kind isKindOfClass:NSString.class] || ![kinds() containsObject:kind]) {
    reply(nil, @"'kind' must be one of song, album, artist or playlist");
    return;
  }
  NSNumber *limit = args[@"limit"];
  NSUInteger wanted = kDefaultSearchLimit;
  if (limit != nil) {
    if (![limit isKindOfClass:NSNumber.class] || limit.integerValue < 1) {
      reply(nil, @"'limit' must be at least 1");
      return;
    }
    wanted = MIN((NSUInteger)limit.integerValue, kMaxSearchLimit);
  }
  NSInteger artwork = 0;
  NSString *invalid = nil;
  if (!read_artwork(args, &artwork, &invalid)) {
    reply(nil, invalid);
    return;
  }
  NSString *refusal = authorization_refusal();
  if (refusal != nil) {
    reply(nil, refusal);
    return;
  }

  dispatch_async(music_queue(), ^{
    MPMediaQuery *query = query_for_kind(kind);
    [query addFilterPredicate:[MPMediaPropertyPredicate predicateWithValue:needle
                                                              forProperty:name_property(kind)
                                                           comparisonType:MPMediaPredicateComparisonContains]];
    BOOL songs = [kind isEqualToString:@"song"];
    NSArray *found = songs ? (NSArray *)query.items : (NSArray *)query.collections;

    // The query's own order, cut at the limit and nothing more: no ranking by
    // how close the title is, no preferring downloaded songs. Which match was
    // meant is for the caller to say, with the whole list in front of it (§4.5).
    NSMutableArray *results = [NSMutableArray arrayWithCapacity:MIN(found.count, wanted)];
    for (NSUInteger i = 0; i < found.count && results.count < wanted; i++) {
      MPMediaItem *cover = songs ? found[i] : ((MPMediaItemCollection *)found[i]).representativeItem;
      NSDictionary *json = songs ? song_json(found[i]) : collection_json(kind, found[i]);
      [results addObject:with_artwork(json, cover.artwork, artwork)];
    }
    NSString *shown = needle.length > 40 ? [[needle substringToIndex:40] stringByAppendingString:@"…"] : needle;
    reply(@{
      @"kind": kind,
      @"results": results,
      @"total": @(found.count),
      // The (BOOL) cast is load-bearing: a C comparison has type int, so without
      // it the JSON carries 0/1 beside the neighbouring true/false.
      @"truncated": @((BOOL)(found.count > results.count)),
      // What was looked for and how many came back — never the titles. The audit
      // list is the user's view of what reached their library, not a copy of it.
      @"auditSummary": [NSString stringWithFormat:@"%@ · %lu", shown, (unsigned long)found.count],
    }, nil);
  });
}

static void list_playlists(NSDictionary *args, DshNativeReply reply) {
  NSInteger artwork = 0;
  NSString *invalid = nil;
  if (!read_artwork(args, &artwork, &invalid)) {
    reply(nil, invalid);
    return;
  }
  NSString *refusal = authorization_refusal();
  if (refusal != nil) {
    reply(nil, refusal);
    return;
  }
  dispatch_async(music_queue(), ^{
    // Everything the query returns, folders and empty playlists included. The
    // Music app nests and hides some of these; doing the same here would be
    // deciding which of the user's playlists count.
    NSArray<MPMediaItemCollection *> *found = [MPMediaQuery playlistsQuery].collections;
    NSMutableArray *playlists = [NSMutableArray arrayWithCapacity:MIN(found.count, kMaxPlaylists)];
    for (NSUInteger i = 0; i < found.count && playlists.count < kMaxPlaylists; i++) {
      [playlists addObject:with_artwork(collection_json(@"playlist", found[i]),
                                        found[i].representativeItem.artwork, artwork)];
    }
    reply(@{
      @"playlists": playlists,
      @"total": @(found.count),
      @"truncated": @((BOOL)(found.count > playlists.count)),
      @"auditSummary": [NSString stringWithFormat:@"%lu", (unsigned long)found.count],
    }, nil);
  });
}

static NSString *state_name(MPMusicPlaybackState state) {
  switch (state) {
    case MPMusicPlaybackStatePlaying: return @"playing";
    case MPMusicPlaybackStatePaused: return @"paused";
    case MPMusicPlaybackStateInterrupted: return @"interrupted";
    case MPMusicPlaybackStateSeekingForward:
    case MPMusicPlaybackStateSeekingBackward: return @"seeking";
    case MPMusicPlaybackStateStopped:
    default: return @"stopped";
  }
}

static void now_playing(NSDictionary *args, DshNativeReply reply) {
  NSInteger artwork = 0;
  NSString *invalid = nil;
  if (!read_artwork(args, &artwork, &invalid)) {
    reply(nil, invalid);
    return;
  }
  NSString *refusal = authorization_refusal();
  if (refusal != nil) {
    reply(nil, refusal);
    return;
  }
  dsh_native_on_main(^{
    MPMusicPlayerController *player = MPMusicPlayerController.systemMusicPlayer;
    MPMediaItem *item = player.nowPlayingItem;
    id current = NSNull.null;
    if (item != nil) {
      NSMutableDictionary *json = [song_json(item) mutableCopy];
      // The player can answer NaN here when it has an item but no position
      // yet, and NSJSONSerialization raises on NaN rather than encoding it — an
      // unguarded read would turn "what is playing" into a crash.
      NSTimeInterval position = player.currentPlaybackTime;
      json[@"position"] = isfinite(position) ? @(position) : NSNull.null;
      current = with_artwork(json, item.artwork, artwork);
    }
    reply(@{
      @"state": state_name(player.playbackState),
      @"item": current,
      @"auditSummary": item.title ?: @"",
    }, nil);
  });
}

#pragma mark - Resolving what to play

/// What `play` is about to hand the player, resolved from the library before
/// anyone is asked to approve it — so the sheet and the audit line describe the
/// real playlist with its real name and length, not the caller's account of it.
@interface DshMusicQueue : NSObject
/// Exactly one of these two is set. An album or an artist is a query, so it
/// plays in the library's order for that grouping; a playlist or a list of
/// songs is a collection, because their order is the playlist's or the caller's.
@property(nonatomic, strong) MPMediaQuery *query;
@property(nonatomic, strong) MPMediaItemCollection *collection;
@property(nonatomic, copy) NSString *kind;
/// The album's, artist's or playlist's own name. nil for a list of songs.
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *firstTitle;
@property(nonatomic) NSUInteger count;
/// Shown verbatim in a translated app, so it holds only the user's own titles
/// and a count, never a sentence (§5.4).
@property(nonatomic, copy) NSString *summary;
@end

@implementation DshMusicQueue
@end

static DshMusicQueue *resolve_songs(NSArray *ids, NSString **error) {
  if (![ids isKindOfClass:NSArray.class] || ids.count == 0) {
    *error = @"'songs' must be a non-empty array of song ids, as `search` returned them";
    return nil;
  }
  if (ids.count > kMaxQueuedSongs) {
    *error = [NSString stringWithFormat:
              @"'songs' takes at most %lu ids at a time, and %lu were given, so nothing was played. "
               "For more than that, play the album or the playlist by its own id",
              (unsigned long)kMaxQueuedSongs, (unsigned long)ids.count];
    return nil;
  }
  NSMutableArray<MPMediaItem *> *items = [NSMutableArray arrayWithCapacity:ids.count];
  NSMutableArray<NSString *> *missing = [NSMutableArray array];
  for (id value in ids) {
    NSNumber *persistentID = parse_id(value);
    if (persistentID == nil) {
      *error = [NSString stringWithFormat:
                @"'%@' is not a song id, so nothing was played. Ids are long decimal numbers and "
                 "must be passed as strings exactly as `search` returned them — as a JSON number "
                 "they lose their last digits", value];
      return nil;
    }
    // No media-type filter: the id is exact, and whether the thing it names is
    // "music enough" to play is not this file's call.
    MPMediaQuery *query = [[MPMediaQuery alloc] initWithFilterPredicates:[NSSet setWithObject:
      [MPMediaPropertyPredicate predicateWithValue:persistentID forProperty:MPMediaItemPropertyPersistentID]]];
    MPMediaItem *item = query.items.firstObject;
    if (item == nil) {
      [missing addObject:value];
    } else {
      [items addObject:item];
    }
  }
  if (missing.count > 0) {
    // All or nothing. Playing the ones that resolved would start music that is
    // not what was asked for, and the caller would learn of the gap only if it
    // counted the queue afterwards.
    *error = [NSString stringWithFormat:
              @"no song in the library has id %@, so nothing was played — not the other songs "
               "either. Ids come from `search`; one from an earlier session can go stale when the "
               "library changes", [missing componentsJoinedByString:@", "]];
    return nil;
  }
  DshMusicQueue *queue = [DshMusicQueue new];
  queue.kind = @"songs";
  queue.collection = [MPMediaItemCollection collectionWithItems:items];
  queue.count = items.count;
  queue.firstTitle = items.firstObject.title ?: @"";
  queue.summary = items.count == 1
    ? [NSString stringWithFormat:@"%@ · %@", queue.firstTitle, items.firstObject.artist ?: @""]
    : [NSString stringWithFormat:@"%@ · %lu", queue.firstTitle, (unsigned long)items.count];
  return queue;
}

static DshMusicQueue *resolve_grouping(NSString *kind, id value, NSString **error) {
  NSNumber *persistentID = parse_id(value);
  if (persistentID == nil) {
    *error = [NSString stringWithFormat:
              @"'%@' must be the %@'s id, so nothing was played. Ids are long decimal numbers and "
               "must be passed as a string exactly as `search` returned them — as a JSON number "
               "they lose their last digits. A name is not accepted here: search for it first",
              kind, kind];
    return nil;
  }
  MPMediaQuery *query = query_for_kind(kind);
  [query addFilterPredicate:[MPMediaPropertyPredicate predicateWithValue:persistentID
                                                            forProperty:id_property(kind)]];
  MPMediaItemCollection *collection = query.collections.firstObject;
  if (collection == nil) {
    *error = [NSString stringWithFormat:
              @"no %@ in the library has id %@, so nothing was played. Ids come from `search`%@; "
               "one from an earlier session can go stale when the library changes",
              kind, value, [kind isEqualToString:@"playlist"] ? @" or `playlists`" : @""];
    return nil;
  }
  NSDictionary *described = collection_json(kind, collection);
  NSString *name = described[@"name"] ?: described[@"title"];
  if (collection.count == 0) {
    // Real for playlists: an empty one, or one whose songs were removed from
    // the library. Handing the player an empty queue stops whatever was playing
    // and starts nothing, which is not what "play" was asked to do.
    *error = [NSString stringWithFormat:
              @"the %@ '%@' has no songs in the library, so nothing was played", kind, name];
    return nil;
  }

  DshMusicQueue *queue = [DshMusicQueue new];
  queue.kind = kind;
  queue.name = name;
  queue.count = collection.count;
  queue.firstTitle = collection.items.firstObject.title ?: @"";
  if ([kind isEqualToString:@"playlist"]) {
    queue.collection = collection;
  } else {
    queue.query = query;
  }
  queue.summary = [kind isEqualToString:@"album"]
    ? [NSString stringWithFormat:@"%@ · %@ · %lu", name, described[@"artist"], (unsigned long)collection.count]
    : [NSString stringWithFormat:@"%@ · %lu", name, (unsigned long)collection.count];
  return queue;
}

#pragma mark - Driving the player

static void apply_shuffle(MPMusicPlayerController *player, NSNumber *shuffle) {
  // Absent means "as the user left it": the shuffle switch in Music is theirs,
  // and a `play` that did not mention it has no business turning it off.
  if (shuffle == nil) return;
  player.shuffleMode = shuffle.boolValue ? MPMusicShuffleModeSongs : MPMusicShuffleModeOff;
}

/// Replace the Music app's queue with `queue` and start it.
static void start_queue(DshMusicQueue *queue, NSNumber *shuffle, DshNativeReply reply) {
  DshNativeConfirmWrite(@"music", @"play", queue.summary, NO, ^(BOOL confirmed, NSString *refusal) {
    // The player is main-thread only, and so is `settled` below: the completion
    // and the deadline both land here, so neither needs a lock to see the other.
    dsh_native_on_main(^{
      // Two different outcomes, never merged: `refusal` is the write policy
      // saying no, `confirmed == NO` is the user tapping Cancel on the sheet,
      // which is a normal answer and not a failure (§4.3.3).
      if (refusal != nil) {
        reply(nil, refusal);
        return;
      }
      if (!confirmed) {
        reply(@{@"action": DshNativeActionCancelled, @"played": @NO}, nil);
        return;
      }

      MPMusicPlayerController *player = MPMusicPlayerController.systemMusicPlayer;
      if (queue.collection != nil) {
        [player setQueueWithItemCollection:queue.collection];
      } else {
        [player setQueueWithQuery:queue.query];
      }
      apply_shuffle(player, shuffle);

      __block BOOL settled = NO;
      [player prepareToPlayWithCompletionHandler:^(NSError *prepareError) {
        dsh_native_on_main(^{
          // After the deadline has answered, a late "ready" must not start music
          // behind a reply that already said playback was not started.
          if (settled) return;
          settled = YES;
          if (prepareError != nil) {
            // MediaPlayer's own description is often just a domain and a number,
            // so it is forwarded inside a sentence rather than as the sentence.
            reply(nil, [NSString stringWithFormat:
                        @"the Music app could not get that ready to play, so nothing was started "
                         "(the queue in Music was already replaced). It reported: %@. Songs marked "
                         "`cloud` need a connection, and Apple Music items need an active subscription",
                        prepareError.localizedDescription ?: @"no reason given"]);
            return;
          }
          [player play];
          // The app's 正在播放 (NowPlaying.swift) shows what Fish Pocket put on, not the Music app's own.
          [NSNotificationCenter.defaultCenter postNotificationName:@"DshMusicStarted" object:nil];
          NSMutableDictionary *result = [@{
            @"action": DshNativeActionSaved,
            @"played": @YES,
            @"kind": queue.kind,
            @"count": @(queue.count),
            @"auditSummary": queue.summary,
          } mutableCopy];
          if (queue.name != nil) result[@"name"] = queue.name;
          // Under shuffle the player picks the first song, and it does not say
          // which until it is playing. The first in queue order would be a guess
          // presented as a fact, so it is left out and `now` answers instead.
          BOOL shuffled = player.shuffleMode != MPMusicShuffleModeOff;
          result[@"shuffle"] = @(shuffled);
          if (!shuffled) result[@"first"] = queue.firstTitle;
          reply(result, nil);
        });
      }];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kPrepareTimeout * NSEC_PER_SEC)),
                     dispatch_get_main_queue(), ^{
        if (settled) return;
        settled = YES;
        reply(nil, kPrepareTimeoutMessage);
      });
    });
  });
}

/// The four commands that act on whatever Music already has: resume, pause,
/// next, previous. `flag` is the result key that says whether it was sent, and
/// `itemKey` names the song that was current WHEN it was sent — for a skip that
/// is the song skipped from, not the one now playing, hence a different key.
///
/// The song after a skip is deliberately not reported: the player answers from
/// another process and `nowPlayingItem` still names the old song for a moment
/// afterwards, so reading it here would report the wrong one with confidence.
static void send_command(NSString *op, NSString *flag, NSString *itemKey, DshNativeReply reply,
                         void (^command)(MPMusicPlayerController *player)) {
  dsh_native_on_main(^{
    MPMusicPlayerController *player = MPMusicPlayerController.systemMusicPlayer;
    MPMediaItem *current = player.nowPlayingItem;
    // The current song's own title, or nothing: with an empty queue there is no
    // record to describe, and the sheet's question still names the action.
    NSString *summary = current.title ?: @"";
    DshNativeConfirmWrite(@"music", op, summary, NO, ^(BOOL confirmed, NSString *refusal) {
      dsh_native_on_main(^{
        if (refusal != nil) {
          reply(nil, refusal);
          return;
        }
        if (!confirmed) {
          reply(@{@"action": DshNativeActionCancelled, flag: @NO}, nil);
          return;
        }
        command(player);
        reply(@{@"action": DshNativeActionSaved, flag: @YES,
                itemKey: current != nil ? song_json(current) : NSNull.null,
                @"auditSummary": summary}, nil);
      });
    });
  });
}

static void play(NSDictionary *args, DshNativeReply reply) {
  NSNumber *shuffle = args[@"shuffle"];
  if (shuffle != nil && ![shuffle isKindOfClass:NSNumber.class]) {
    reply(nil, @"'shuffle' must be true or false");
    return;
  }
  NSArray<NSString *> *targets = @[@"songs", @"album", @"artist", @"playlist"];
  NSString *target = nil;
  for (NSString *key in targets) {
    if (args[key] == nil || args[key] == NSNull.null) continue;
    if (target != nil) {
      // Not resolved in some order of preference: two targets is a request this
      // file cannot read, and playing either would be choosing for the caller.
      reply(nil, [NSString stringWithFormat:
                  @"play takes one of 'songs', 'album', 'artist' or 'playlist', and both '%@' and "
                   "'%@' were given, so nothing was played", target, key]);
      return;
    }
    target = key;
  }
  NSString *refusal = authorization_refusal();
  if (refusal != nil) {
    reply(nil, refusal);
    return;
  }

  if (target == nil) {
    // No target is "carry on with what was there". Whether Music has anything
    // to carry on with is not checked: its queue may hold something this app
    // cannot see as a library item, and refusing on our reading of an empty
    // `nowPlayingItem` would block exactly that case. The reply carries the item
    // (or null) so the caller can tell which it was.
    send_command(@"play", @"played", @"item", ^(NSDictionary *result, NSString *error) {
      if (result == nil || ![result[@"played"] boolValue]) {
        reply(result, error);
        return;
      }
      [NSNotificationCenter.defaultCenter postNotificationName:@"DshMusicStarted" object:nil];
      NSMutableDictionary *resumed = [result mutableCopy];
      resumed[@"kind"] = @"resume";
      reply(resumed, nil);
    }, ^(MPMusicPlayerController *player) {
      apply_shuffle(player, shuffle);
      [player play];
    });
    return;
  }

  id value = args[target];
  dispatch_async(music_queue(), ^{
    NSString *error = nil;
    DshMusicQueue *queue = [target isEqualToString:@"songs"]
      ? resolve_songs(value, &error)
      : resolve_grouping(target, value, &error);
    if (queue == nil) {
      reply(nil, error);
      return;
    }
    start_queue(queue, shuffle, reply);
  });
}

/// What "previous" does with `restart` set, as the Music app's own back button:
/// a few seconds into a song, or on the first in the queue, back to its start;
/// otherwise the song before. Reads the player as the button is pressed.
static void step_back(MPMusicPlayerController *player) {
  NSTimeInterval at = player.currentPlaybackTime;
  BOOL first = player.indexOfNowPlayingItem == 0;
  if ((isfinite(at) && at > 3) || first) {
    [player skipToBeginning];
  } else {
    [player skipToPreviousItem];
  }
}

static void transport(NSString *op, NSDictionary *args, DshNativeReply reply) {
  NSString *refusal = authorization_refusal();
  if (refusal != nil) {
    reply(nil, refusal);
    return;
  }
  if ([op isEqualToString:@"pause"]) {
    send_command(op, @"paused", @"item", reply, ^(MPMusicPlayerController *player) { [player pause]; });
  } else if ([op isEqualToString:@"next"]) {
    send_command(op, @"skipped", @"from", reply, ^(MPMusicPlayerController *player) { [player skipToNextItem]; });
  } else {
    // Not `skipToBeginning` by default: the agent's "previous" asked for the song
    // before this one, and restarting the current one is a different request
    // with the same sound for the first second. A page's back button asks for
    // `restart` instead: there, a press that leaves the song where it is (the
    // first in the queue) reads as a broken button.
    BOOL restart = [args[@"restart"] isKindOfClass:NSNumber.class] && [args[@"restart"] boolValue];
    send_command(op, @"skipped", @"from", reply, ^(MPMusicPlayerController *player) {
      if (restart) step_back(player); else [player skipToPreviousItem];
    });
  }
}

#pragma mark - The Apple Music catalogue

NSString *const DshMusicCatalogErrorDomain = @"DshMusicCatalog";

/// Each type MusicKit's search pages by. Its own limit per request is 25.
static const NSInteger kDefaultCatalogLimit = 10;
static const NSInteger kMaxCatalogLimit = 25;

/// A list of catalogue songs is one request, and MusicKit takes up to this many ids at once.
static const NSUInteger kMaxCatalogSongs = 100;

static NSString *const kNoCatalogProviderMessage =
    @"the app has not registered its Apple Music service, so the catalogue was not searched";

static NSString *const kCatalogNotEnabledMessage =
    DSH_REFUSED("unavailable") @"the Apple Music catalogue is not enabled for this build of the app: Apple would not "
     "issue it a MusicKit token. That is a setup step on the developer's side — nothing the user can switch "
     "on, and retrying will not help. Their own library (`search`, `playlists`, `play`) still works";

static NSString *const kCatalogNotSignedInMessage =
    DSH_REFUSED("signed-out") @"no Apple Account is signed in for media on this device, so the Apple Music catalogue "
     "cannot be reached. The user can sign in under Settings > [their name] > Media & Purchases";

static NSString *const kCatalogPrivacyMessage =
    DSH_REFUSED("privacy") @"the user has not yet accepted Apple Music's privacy notice on this device. Opening the "
     "Music app once shows it; after that the catalogue can be reached";

static NSString *const kNoSubscriptionMessage =
    DSH_REFUSED("no-subscription") @"playing from the Apple Music catalogue needs an Apple Music subscription, and this "
     "account has none, so nothing was played and the queue in Music was left as it was. Searching the catalogue "
     "and its 30-second previews (`preview`) work without one";

static dispatch_queue_t catalog_provider_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.music-catalog-provider", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

static id<DshMusicCatalogProviding> sCatalogProvider;

void DshMusicSetCatalogProvider(id<DshMusicCatalogProviding> provider) {
  dispatch_sync(catalog_provider_queue(), ^{ sCatalogProvider = provider; });
}

id<DshMusicCatalogProviding> DshMusicCurrentCatalogProvider(void) {
  __block id<DshMusicCatalogProviding> provider;
  dispatch_sync(catalog_provider_queue(), ^{ provider = sCatalogProvider; });
  return provider;
}

/// The sentence a failed catalogue request is reported with: one of ours for the
/// cases the provider recognised, MusicKit's own text for everything else.
static NSString *catalog_failure(NSError *error) {
  if ([error.domain isEqualToString:DshMusicCatalogErrorDomain]) {
    switch ((DshMusicCatalogError)error.code) {
      case DshMusicCatalogErrorNotEnabled: return kCatalogNotEnabledMessage;
      case DshMusicCatalogErrorNotSignedIn: return kCatalogNotSignedInMessage;
      case DshMusicCatalogErrorPrivacyAcknowledgement: return kCatalogPrivacyMessage;
      case DshMusicCatalogErrorNoSubscription:
        return [error.userInfo[@"canSubscribe"] boolValue]
          ? [kNoSubscriptionMessage stringByAppendingString:@". This account can start one in the Music app"]
          : kNoSubscriptionMessage;
      case DshMusicCatalogErrorNotFound: {
        NSArray *missing = error.userInfo[@"missing"];
        return [NSString stringWithFormat:
                @"nothing in the Apple Music catalogue has id %@, so nothing was played. Catalogue ids come "
                 "from `catalog` or `charts`; a library id from `search` is a different thing",
                [missing isKindOfClass:NSArray.class] ? [missing componentsJoinedByString:@", "] : @"given"];
      }
    }
  }
  return error.localizedDescription.length > 0 ? error.localizedDescription : @"the Apple Music request failed";
}

/// `types`: the catalogue kinds asked for, plural as MusicKit names its results.
/// Absent means songs. Charts have no artists.
static NSArray<NSString *> *read_types(NSDictionary *args, BOOL charts, NSString **error) {
  NSArray *allowed = charts ? @[@"songs", @"albums", @"playlists"] : @[@"songs", @"albums", @"artists", @"playlists"];
  id value = args[@"types"];
  if (value == nil || value == NSNull.null) return @[@"songs"];
  if ([value isKindOfClass:NSString.class]) value = @[value];
  if (![value isKindOfClass:NSArray.class] || [value count] == 0) {
    *error = [NSString stringWithFormat:@"'types' must be a non-empty list of %@", [allowed componentsJoinedByString:@", "]];
    return nil;
  }
  NSMutableArray *types = [NSMutableArray array];
  for (id type in value) {
    if (![type isKindOfClass:NSString.class] || ![allowed containsObject:type]) {
      *error = [NSString stringWithFormat:@"'%@' is not a type here; 'types' takes %@", type,
                [allowed componentsJoinedByString:@", "]];
      return nil;
    }
    if (![types containsObject:type]) [types addObject:type];
  }
  return types;
}

static BOOL read_catalog_limit(NSDictionary *args, NSInteger *limit, NSString **error) {
  NSNumber *value = args[@"limit"];
  if (value == nil || (id)value == NSNull.null) { *limit = kDefaultCatalogLimit; return YES; }
  if (![value isKindOfClass:NSNumber.class] || value.integerValue < 1) {
    *error = @"'limit' must be at least 1";
    return NO;
  }
  *limit = MIN(value.integerValue, kMaxCatalogLimit);
  return YES;
}

/// MusicKit's catalogue calls go through a system daemon and the network, and
/// there are setups where they never come back: on a Simulator with no Apple
/// Account the developer-token request took a minute to fail. The deadline is
/// past that, so MusicKit's own reason (not enabled, signed out) still arrives.
/// Reads (search, charts, subscription) get a deadline so a caller is never left
/// waiting on a Promise that does not settle (§4.3.2). `play-catalog` does not:
/// part of its wait is the user deciding in the confirmation sheet.
static const NSTimeInterval kCatalogTimeout = 90;

static NSString *const kCatalogTimeoutMessage =
    @"Apple Music did not answer within 90 seconds, so this app stopped waiting. Nothing was played or "
     "changed. The usual cause is a slow or absent connection; trying again later may work";

/// `reply`, answered at most once: by the provider, or by the deadline.
static DshNativeReply catalog_deadline(DshNativeReply reply) {
  NSObject *gate = [NSObject new];
  __block BOOL settled = NO;
  DshNativeReply once = ^(NSDictionary *result, NSString *error) {
    @synchronized (gate) {
      if (settled) return;
      settled = YES;
    }
    reply(result, error);
  };
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCatalogTimeout * NSEC_PER_SEC)),
                 dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    once(nil, kCatalogTimeoutMessage);
  });
  return once;
}

/// Common to every catalogue operation: the provider is there, and the same
/// Media & Apple Music permission as the library allows it.
static id<DshMusicCatalogProviding> catalog_provider(DshNativeReply reply) {
  NSString *refusal = authorization_refusal();
  if (refusal != nil) {
    reply(nil, refusal);
    return nil;
  }
  id<DshMusicCatalogProviding> provider = DshMusicCurrentCatalogProvider();
  if (provider == nil) reply(nil, kNoCatalogProviderMessage);
  return provider;
}

static void search_catalog(NSDictionary *args, DshNativeReply reply) {
  NSString *term = args[@"query"];
  if (![term isKindOfClass:NSString.class] || [term stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length == 0) {
    reply(nil, @"catalog needs 'query', the text to look for");
    return;
  }
  NSString *error = nil;
  NSInteger limit = 0, artwork = 0;
  NSArray *types = read_types(args, NO, &error);
  if (types == nil || !read_catalog_limit(args, &limit, &error) || !read_artwork(args, &artwork, &error)) {
    reply(nil, error);
    return;
  }
  id<DshMusicCatalogProviding> provider = catalog_provider(reply);
  if (provider == nil) return;
  NSString *shown = term.length > 40 ? [[term substringToIndex:40] stringByAppendingString:@"…"] : term;
  [provider searchCatalog:term types:types limit:limit artwork:artwork
               completion:^(NSDictionary *answer, NSError *failure) {
    if (failure != nil) { reply(nil, catalog_failure(failure)); return; }
    NSMutableDictionary *result = [answer mutableCopy];
    result[@"auditSummary"] = [NSString stringWithFormat:@"Apple Music · %@", shown];
    reply(result, nil);
  }];
}

static void catalog_charts(NSDictionary *args, DshNativeReply reply) {
  NSString *error = nil;
  NSInteger limit = 0, artwork = 0;
  NSArray *types = read_types(args, YES, &error);
  if (types == nil || !read_catalog_limit(args, &limit, &error) || !read_artwork(args, &artwork, &error)) {
    reply(nil, error);
    return;
  }
  id<DshMusicCatalogProviding> provider = catalog_provider(reply);
  if (provider == nil) return;
  [provider chartsOfTypes:types limit:limit artwork:artwork
               completion:^(NSDictionary *answer, NSError *failure) {
    if (failure != nil) { reply(nil, catalog_failure(failure)); return; }
    NSMutableDictionary *result = [answer mutableCopy];
    result[@"auditSummary"] = @"Apple Music";
    reply(result, nil);
  }];
}

static void catalog_subscription(DshNativeReply reply) {
  id<DshMusicCatalogProviding> provider = catalog_provider(reply);
  if (provider == nil) return;
  [provider subscriptionWithCompletion:^(NSDictionary *answer, NSError *failure) {
    if (failure != nil) { reply(nil, catalog_failure(failure)); return; }
    reply(answer, nil);
  }];
}

/// A catalogue id: digits (songs, albums) or `pl.` and letters (playlists), as a
/// string. Same rule as the library's ids: a number has been through a double.
static BOOL catalog_id(id value) {
  if (![value isKindOfClass:NSString.class]) return NO;
  NSString *string = value;
  if (string.length == 0 || string.length > 64) return NO;
  NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                             @"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-_"];
  return [string rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

static void play_catalog(NSDictionary *args, DshNativeReply reply) {
  NSNumber *shuffle = args[@"shuffle"];
  if (shuffle != nil && ![shuffle isKindOfClass:NSNumber.class]) {
    reply(nil, @"'shuffle' must be true or false");
    return;
  }
  NSString *kind = nil;
  for (NSString *key in @[@"songs", @"album", @"playlist"]) {
    if (args[key] == nil || args[key] == NSNull.null) continue;
    if (kind != nil) {
      reply(nil, [NSString stringWithFormat:
                  @"play-catalog takes one of 'songs', 'album' or 'playlist', and both '%@' and '%@' "
                   "were given, so nothing was played", kind, key]);
      return;
    }
    kind = key;
  }
  if (kind == nil) {
    reply(nil, @"play-catalog needs 'songs' (a list of catalogue song ids), 'album' or 'playlist' "
                "(one catalogue id), as `catalog` or `charts` returned them");
    return;
  }
  NSArray *ids = [kind isEqualToString:@"songs"] ? args[kind] : @[args[kind]];
  if (![ids isKindOfClass:NSArray.class] || ids.count == 0) {
    reply(nil, @"'songs' must be a non-empty list of catalogue song ids");
    return;
  }
  if (ids.count > kMaxCatalogSongs) {
    reply(nil, [NSString stringWithFormat:@"'songs' takes at most %lu ids at a time, and %lu were given, so "
                "nothing was played", (unsigned long)kMaxCatalogSongs, (unsigned long)ids.count]);
    return;
  }
  for (id value in ids) {
    if (!catalog_id(value)) {
      reply(nil, [NSString stringWithFormat:
                  @"'%@' is not a catalogue id, so nothing was played. Pass ids as strings exactly as "
                   "`catalog` or `charts` returned them", value]);
      return;
    }
  }
  // Where in `songs` to begin. Only a page sends it (a Mini App playing a list
  // from one song on); it must be one of the ids, or nothing is played.
  id start = args[@"start"];
  if (start == NSNull.null) start = nil;
  if (start != nil && (![kind isEqualToString:@"songs"] || ![ids containsObject:start])) {
    reply(nil, @"'start' is the id of one of the 'songs' to begin with, so nothing was played");
    return;
  }
  id<DshMusicCatalogProviding> provider = catalog_provider(reply);
  if (provider == nil) return;
  __block NSString *summary = @"";
  [provider playCatalogKind:kind ids:ids start:start shuffle:shuffle
                    confirm:^(NSString *described, void (^decided)(BOOL, NSString *)) {
    summary = described;
    DshNativeConfirmWrite(@"music", @"play-catalog", described, NO, ^(BOOL confirmed, NSString *refusal) {
      decided(confirmed, refusal);
    });
  } completion:^(NSDictionary *answer, NSError *failure) {
    if (failure != nil) { reply(nil, catalog_failure(failure)); return; }
    NSMutableDictionary *result = [answer mutableCopy];
    if ([result[@"played"] boolValue]) {
      result[@"action"] = DshNativeActionSaved;
      result[@"auditSummary"] = summary;
    } else {
      // The user's Cancel, or the policy's no, which the provider passed back as
      // `refusal`: the first is an answer, the second an error, never merged.
      NSString *refusal = result[@"refusal"];
      if ([refusal isKindOfClass:NSString.class]) { reply(nil, refusal); return; }
      result[@"action"] = DshNativeActionCancelled;
    }
    [result removeObjectForKey:@"refusal"];
    reply(result, nil);
  }];
}

void dsh_native_music(NSString *op, NSDictionary *args, DshNativeReply reply) {
  if ([op isEqualToString:@"catalog"]) { search_catalog(args, catalog_deadline(reply)); return; }
  if ([op isEqualToString:@"charts"]) { catalog_charts(args, catalog_deadline(reply)); return; }
  if ([op isEqualToString:@"subscription"]) { catalog_subscription(catalog_deadline(reply)); return; }
  if ([op isEqualToString:@"play-catalog"]) { play_catalog(args, reply); return; }
  if ([op isEqualToString:@"search"]) { search_library(args, reply); return; }
  if ([op isEqualToString:@"playlists"]) { list_playlists(args, reply); return; }
  if ([op isEqualToString:@"now"]) { now_playing(args, reply); return; }
  if ([op isEqualToString:@"play"]) { play(args, reply); return; }
  if ([op isEqualToString:@"pause"] || [op isEqualToString:@"next"] || [op isEqualToString:@"previous"]) {
    transport(op, args, reply);
    return;
  }
  // Unreachable: the dispatcher checked `op` against the table first.
  reply(nil, [NSString stringWithFormat:@"music has no operation '%@'", op]);
}
