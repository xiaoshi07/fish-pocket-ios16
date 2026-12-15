// location: where the phone is, and turning names into coordinates and back.
//
// **Only "when in use", and only one reading at a time.** There is no tracking
// here: no significant-change monitoring, no background updates, no history.
// The agent asks once, gets one fix, and the hardware goes quiet again — which
// is also why the Info.plist asks for `WhenInUse` and nothing else. A capability
// that could follow the user around would need a different conversation than
// this one, and a different permission.
//
// `geocode` and `reverse` need no permission at all: they are Apple's servers
// turning an address into a point and back. They are in this capability rather
// than in `maps` because that is where a caller looks for them, but asking
// "where is Beijing" costs the user nothing.
#import "dsh_ios_native.h"
#import "DshNativeCapabilities.h"
#import <CoreLocation/CoreLocation.h>

static NSString *const kDeniedMessage =
    DSH_REFUSED("denied") @"location is turned off for this app; the user can turn it on in Settings > Privacy & Security "
     "> Location Services";
static NSString *const kNotEnabledMessage =
    DSH_REFUSED("off") @"the user has not switched location on for this app yet. Nothing was read. Tell them they can "
     "turn it on themselves under Device capabilities in Connectors on the app's Explore tab — only they "
     "can grant it, and iOS asks once per app, so the app will not ask on its own.";

/// One manager for the process; it owns the delegate callbacks for a fix.
///
/// CoreLocation insists on being created and used from a thread with a run
/// loop, and delivers everything through a delegate, so this class exists to
/// turn "ask for one reading" into a block that settles exactly once.
@interface DshLocationOnce : NSObject <CLLocationManagerDelegate>
@property (nonatomic, strong) CLLocationManager *manager;
@property (nonatomic, copy) void (^done)(CLLocation *location, NSString *error);
@end

@implementation DshLocationOnce {
  /// A fix can arrive after an error, or twice. The caller gets one answer.
  BOOL _settled;
}

- (void)settle:(CLLocation *)location error:(NSString *)error {
  if (_settled) return;
  _settled = YES;
  void (^done)(CLLocation *, NSString *) = self.done;
  self.done = nil;
  self.manager.delegate = nil;
  self.manager = nil;
  if (done) done(location, error);
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
  [self settle:locations.lastObject error:nil];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
  [self settle:nil error:error.localizedDescription ?: @"the location could not be read"];
}
@end

/// Held while a reading is in flight, because nothing else retains it.
static DshLocationOnce *sPending;

/// Roughly mainland China: a box, less the places in it whose maps are not shifted
/// (Hong Kong, Macau and Taiwan, and the neighbouring countries the box takes in).
static BOOL in_mainland_china(double lat, double lon) {
  if (!(lat > 18.1 && lat < 53.6 && lon > 73.5 && lon < 135.1)) return NO;
  static const double outside[][4] = {
    {21.8, 25.4, 119.3, 122.2},     // Taiwan
    {22.15, 22.57, 113.83, 114.44}, // Hong Kong
    {22.10, 22.22, 113.52, 113.60}, // Macau
    {18.1, 38.7, 124.3, 135.1},     // Korea, Japan
    {18.1, 21.4, 73.5, 108.5},      // Southeast Asia below Yunnan and Guangxi
    {18.1, 28.4, 73.5, 97.4},       // Myanmar, India, Bangladesh, Bhutan
    {46.5, 53.6, 87.8, 116.0},      // Mongolia, Russia
    {45.5, 53.6, 73.5, 82.0},       // Kazakhstan
  };
  for (size_t i = 0; i < sizeof outside / sizeof outside[0]; i++) {
    if (lat >= outside[i][0] && lat <= outside[i][1] && lon >= outside[i][2] && lon <= outside[i][3]) return NO;
  }
  return YES;
}

/// A GPS fix put into the terms Apple's maps use, or NO where they need nothing.
///
/// Apple's maps of mainland China, like every map published there, are drawn on
/// GCJ-02, and so is everything its services answer in or ask for there: `maps`
/// search results and routes, `location geocode` and `reverse` (measured: a GPS
/// fix of Tiananmen's flagpole reverse-geocodes to the street 500 m west of it).
/// Core Location alone reports WGS-84. Shifting the one reading that comes from
/// the hardware lets every coordinate these commands give and take line up.
static BOOL on_china_map(CLLocationCoordinate2D fix, CLLocationCoordinate2D *shifted) {
  double lat = fix.latitude, lon = fix.longitude;
  if (!in_mainland_china(lat, lon)) return NO;
  const double a = 6378245.0, ee = 0.00669342162296594323;
  double x = lon - 105.0, y = lat - 35.0;
  double dLat = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(fabs(x));
  dLat += (20.0 * sin(6.0 * x * M_PI) + 20.0 * sin(2.0 * x * M_PI)) * 2.0 / 3.0;
  dLat += (20.0 * sin(y * M_PI) + 40.0 * sin(y / 3.0 * M_PI)) * 2.0 / 3.0;
  dLat += (160.0 * sin(y / 12.0 * M_PI) + 320.0 * sin(y * M_PI / 30.0)) * 2.0 / 3.0;
  double dLon = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(fabs(x));
  dLon += (20.0 * sin(6.0 * x * M_PI) + 20.0 * sin(2.0 * x * M_PI)) * 2.0 / 3.0;
  dLon += (20.0 * sin(x * M_PI) + 40.0 * sin(x / 3.0 * M_PI)) * 2.0 / 3.0;
  dLon += (150.0 * sin(x / 12.0 * M_PI) + 300.0 * sin(x / 30.0 * M_PI)) * 2.0 / 3.0;
  double radLat = lat / 180.0 * M_PI;
  double magic = 1 - ee * sin(radLat) * sin(radLat);
  double sqrtMagic = sqrt(magic);
  dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * M_PI);
  dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * M_PI);
  *shifted = CLLocationCoordinate2DMake(lat + dLat, lon + dLon);
  return YES;
}

NSLocale *DshGeocodeLocaleForQuery(NSString *query) {
  for (NSUInteger i = 0; i < query.length; i++) {
    unichar c = [query characterAtIndex:i];
    if (c >= 0x3040 && c <= 0x30FF) return [NSLocale localeWithLocaleIdentifier:@"ja"];
    if (c >= 0xAC00 && c <= 0xD7AF) return [NSLocale localeWithLocaleIdentifier:@"ko"];
    if (c >= 0x0400 && c <= 0x04FF) return [NSLocale localeWithLocaleIdentifier:@"ru"];
    if (c >= 0x2E80) return [NSLocale localeWithLocaleIdentifier:@"zh-Hans"];
  }
  return [NSLocale localeWithLocaleIdentifier:@"en_US"];
}

static void read_current(NSDictionary *args, DshNativeReply reply) {
  dsh_native_on_main(^{
    CLLocationManager *manager = [CLLocationManager new];
    switch (manager.authorizationStatus) {
      case kCLAuthorizationStatusAuthorizedAlways:
      case kCLAuthorizationStatusAuthorizedWhenInUse:
        break;
      case kCLAuthorizationStatusDenied:
      case kCLAuthorizationStatusRestricted:
        reply(nil, kDeniedMessage);
        return;
      case kCLAuthorizationStatusNotDetermined:
      default:
        // Same rule as every other capability: the dialog belongs to the
        // capability screen, not to whichever plugin called first (§5.5).
        reply(nil, kNotEnabledMessage);
        return;
    }
    if (sPending != nil) {
      reply(nil, @"a location reading is already in progress; wait for it to finish");
      return;
    }

    DshLocationOnce *once = [DshLocationOnce new];
    once.manager = manager;
    manager.delegate = once;
    // Rough by default: "which city am I in" is the common question and it does
    // not deserve the battery or the precision of a navigation-grade fix.
    manager.desiredAccuracy = [args[@"accuracy"] isEqualToString:@"precise"]
                              ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters;
    once.done = ^(CLLocation *location, NSString *error) {
      sPending = nil;
      if (location == nil) { reply(nil, error ?: @"no location was returned"); return; }
      CLLocationCoordinate2D point = location.coordinate;
      BOOL shifted = on_china_map(location.coordinate, &point);
      NSMutableDictionary *fix = [@{
        @"latitude": @(point.latitude),
        @"longitude": @(point.longitude),
        @"accuracyMeters": @(location.horizontalAccuracy),
        @"altitudeMeters": @(location.altitude),
        @"at": @(location.timestamp.timeIntervalSince1970),
        // Coordinates are not put in the audit line: it is shown to the
        // user and a list of where they were is exactly the record this
        // app should not be keeping (§5.4).
        @"auditSummary": @"",
      } mutableCopy];
      // Said out loud, for a caller that takes the point to a service of its own:
      // one drawn on WGS-84 (OpenStreetMap, for one) puts it a few hundred metres off.
      if (shifted) fix[@"datum"] = @"GCJ-02";
      reply(fix, nil);
    };
    sPending = once;
    [manager requestLocation];
  });
}

/// A placemark as the same shape `maps search` returns, so a caller can move
/// between the two without re-learning the fields.
static NSDictionary *placemark_json(CLPlacemark *place) {
  NSMutableDictionary *entry = [@{
    @"name": place.name ?: @"",
    @"latitude": @(place.location.coordinate.latitude),
    @"longitude": @(place.location.coordinate.longitude),
  } mutableCopy];
  for (NSString *key in @[@"thoroughfare", @"subLocality", @"locality", @"administrativeArea", @"country", @"postalCode"]) {
    NSString *value = [place valueForKey:key];
    if (value.length > 0) entry[key] = value;
  }
  return entry;
}

/// **Every candidate, in the geocoder's own order.** Not the first one.
///
/// A geocoder answers *something* even when it does not know the place, so
/// picking one here is picking blind: measured on a device in the China region,
/// "San Francisco" came back as a township in Yunnan. The caller is a language
/// model and can see at a glance that Yunnan is not San Francisco; this
/// function cannot, and a string-similarity guess that tries to is a rule we
/// would be patching forever (§4.5).
static void geocode(NSDictionary *args, DshNativeReply reply) {
  NSString *address = args[@"address"];
  if (![address isKindOfClass:NSString.class] || address.length == 0) {
    reply(nil, @"geocode needs a non-empty 'address'");
    return;
  }
  // CLGeocoder is deprecated from iOS 26 in favour of MKGeocodingRequest, but
  // this app deploys to iOS 17, where MKGeocodingRequest does not exist. An
  // availability split would double this for no difference in behaviour today.
  [[CLGeocoder new] geocodeAddressString:address
                                inRegion:nil
                         preferredLocale:DshGeocodeLocaleForQuery(address)
                       completionHandler:^(NSArray<CLPlacemark *> *places, NSError *error) {
    if (places.count == 0) {
      reply(nil, error.localizedDescription
                 ?: [NSString stringWithFormat:@"no place found for '%@'", address]);
      return;
    }
    NSMutableArray *found = [NSMutableArray arrayWithCapacity:places.count];
    for (CLPlacemark *place in places) [found addObject:placemark_json(place)];
    reply(@{@"places": found, @"total": @(places.count)}, nil);
  }];
}

static void reverse_geocode(NSDictionary *args, DshNativeReply reply) {
  NSNumber *lat = args[@"latitude"], *lon = args[@"longitude"];
  if (![lat isKindOfClass:NSNumber.class] || ![lon isKindOfClass:NSNumber.class]) {
    reply(nil, @"reverse needs 'latitude' and 'longitude'");
    return;
  }
  CLLocation *point = [[CLLocation alloc] initWithLatitude:lat.doubleValue longitude:lon.doubleValue];
  [[CLGeocoder new] reverseGeocodeLocation:point
                           preferredLocale:nil
                         completionHandler:^(NSArray<CLPlacemark *> *places, NSError *error) {
    if (places.count == 0) {
      reply(nil, error.localizedDescription ?: @"nothing is known about that point");
      return;
    }
    NSMutableArray *found = [NSMutableArray arrayWithCapacity:places.count];
    for (CLPlacemark *place in places) [found addObject:placemark_json(place)];
    reply(@{@"places": found, @"total": @(places.count)}, nil);
  }];
}

void DshLocationGrantAccess(void (^done)(BOOL granted, NSString *error)) {
  // CoreLocation reports the answer through the delegate, so the grant goes
  // through the same one-shot wrapper a reading does.
  dsh_native_on_main(^{
    CLLocationManager *manager = [CLLocationManager new];
    if (manager.authorizationStatus != kCLAuthorizationStatusNotDetermined) {
      BOOL granted = manager.authorizationStatus == kCLAuthorizationStatusAuthorizedAlways
                  || manager.authorizationStatus == kCLAuthorizationStatusAuthorizedWhenInUse;
      done(granted, granted ? nil : kDeniedMessage);
      return;
    }
    static DshLocationOnce *grantHolder;
    DshLocationOnce *once = [DshLocationOnce new];
    once.manager = manager;
    manager.delegate = once;
    once.done = ^(CLLocation *location, NSString *error) { grantHolder = nil; };
    grantHolder = once;
    [manager requestWhenInUseAuthorization];
    // The dialog is modal to the user, not to us; the screen re-reads the
    // status when the app comes back to the foreground, which is how every
    // other capability on that screen refreshes too.
    done(NO, nil);
  });
}

void dsh_native_location(NSString *op, NSDictionary *args, DshNativeReply reply) {
  if ([op isEqualToString:@"current"]) { read_current(args, reply); return; }
  if ([op isEqualToString:@"geocode"]) { geocode(args, reply); return; }
  if ([op isEqualToString:@"reverse"]) { reverse_geocode(args, reply); return; }
  // Unreachable: the dispatcher checked `op` against the table first.
  reply(nil, [NSString stringWithFormat:@"location has no operation '%@'", op]);
}
