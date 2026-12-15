// An alarm set for a day (`device alarm create --date`): native/ios-native/caps_alarm.m reads the
// day in the phone's time zone, refuses one that is malformed, not on the calendar, skipped by the
// clocks or already past, and reports it back as the same day. Built on this Mac with a provider
// that keeps alarms in a list and a write confirmation that always says yes; run with
// TZ=America/New_York (scripts/test-swift-units.sh) so the time-zone cases mean the same everywhere.
#import <Foundation/Foundation.h>
#import "DshAlarmBridge.h"
#import "DshNativeBridge.h"

NSString *const DshNativeActionSaved = @"saved";
NSString *const DshNativeActionCancelled = @"cancelled";
NSString *const DshNativeActionDeleted = @"deleted";

static NSString *confirmed;

void DshNativeConfirmWrite(NSString *capability, NSString *op, NSString *summary, BOOL destructive,
                           void (^next)(BOOL ok, NSString *error)) {
  confirmed = summary;
  next(YES, nil);
}

@interface FakeAlarms : NSObject <DshAlarmProviding>
@property(nonatomic) NSMutableArray<NSDictionary<NSString *, id> *> *alarms;
@property(nonatomic) NSDate *moment;
@property(nonatomic) BOOL relative;
@end

@implementation FakeAlarms
- (instancetype)init {
  if ((self = [super init])) _alarms = [NSMutableArray array];
  return self;
}
- (void)alarmAuthorizationState:(void (^)(NSString *))done {
  done(DshAlarmAuthorizationAuthorized);
}
- (void)requestAlarmAuthorization:(void (^)(BOOL, NSString *))done {
  done(YES, nil);
}
- (void)listAlarmsWithCompletion:(void (^)(NSArray<NSDictionary<NSString *, id> *> *, NSString *))done {
  done(self.alarms, nil);
}
- (void)createAlarmWithTitle:(NSString *)title hour:(NSInteger)hour minute:(NSInteger)minute
                    weekdays:(NSArray<NSString *> *)weekdays
                  completion:(void (^)(NSString *, NSString *))done {
  self.relative = YES;
  [self.alarms addObject:@{@"id": @"R-1", @"state": @"scheduled", @"title": title, @"hour": @(hour), @"minute": @(minute)}];
  done(@"R-1", nil);
}
- (void)createAlarmWithTitle:(NSString *)title at:(NSDate *)moment completion:(void (^)(NSString *, NSString *))done {
  self.moment = moment;
  // As AlarmProvider.describe reports a fixed one: the moment, in seconds since 1970.
  [self.alarms addObject:@{@"id": @"F-1", @"state": @"scheduled", @"title": title, @"at": @(moment.timeIntervalSince1970)}];
  done(@"F-1", nil);
}
- (void)cancelAlarmWithIdentifier:(NSString *)identifier completion:(void (^)(NSString *))done {
  done(nil);
}
@end

static void check(BOOL ok, NSString *what) {
  if (!ok) {
    fprintf(stderr, "AlarmDateTests: %s\n", what.UTF8String);
    exit(1);
  }
}

/// Runs one call; the fake answers at once, so the reply has come by the time this returns.
static NSDictionary *call(NSString *op, NSDictionary *args, NSString **error) {
  __block NSDictionary *result;
  __block NSString *failure;
  __block BOOL replied = NO;
  dsh_native_alarm(op, args, ^(NSDictionary *value, NSString *reason) {
    result = value;
    failure = reason;
    replied = YES;
  });
  check(replied, [NSString stringWithFormat:@"%@ did not reply", op]);
  if (error) *error = failure;
  return result;
}

static NSString *refusal(NSDictionary *args) {
  NSString *error;
  NSDictionary *result = call(@"create", args, &error);
  check(result == nil && error != nil, [NSString stringWithFormat:@"%@ was not refused", args]);
  return error;
}

static NSDictionary *wake(id date) {
  return @{@"title": @"Wake up", @"hour": @6, @"minute": @0, @"date": date};
}

int main(void) {
  @autoreleasepool {
    FakeAlarms *provider = [FakeAlarms new];
    DshAlarmSetProvider(provider);

    // A day and a time of day are a moment in the phone's time zone: 06:00 in New York in winter
    // is 11:00 UTC. The confirmation and the audit show the day as it was asked for.
    NSString *error;
    NSDictionary *created = call(@"create", wake(@"2099-12-20"), &error);
    check(error == nil && [created[@"created"] isEqual:@YES], @"a day ahead is set");
    NSDate *expected = [[NSISO8601DateFormatter new] dateFromString:@"2099-12-20T11:00:00Z"];
    check([provider.moment isEqualToDate:expected], @"the day is read in the phone's time zone");
    check(!provider.relative, @"a day is a fixed moment, not the next time the clock comes round");
    check([confirmed isEqualToString:@"Wake up\n2099-12-20 06:00"], @"the summary names the day");

    // It comes back as the day and time it was set for, not as seconds since 1970.
    NSDictionary *listed = [call(@"list", @{}, nil)[@"alarms"] firstObject];
    check([listed[@"date"] isEqualToString:@"2099-12-20"], @"list reports the day");
    check([listed[@"hour"] isEqual:@6] && [listed[@"minute"] isEqual:@0], @"list reports the time of day");
    check(listed[@"at"] == nil, @"list does not report the raw moment");

    NSDictionary *cancelled = call(@"cancel", @{@"id": @"F-1"}, &error);
    check(error == nil && [cancelled[@"cancelled"] isEqual:@YES], @"it can be cancelled");
    check([cancelled[@"alarm"][@"date"] isEqualToString:@"2099-12-20"], @"cancel reports the day");
    check([confirmed isEqualToString:@"Wake up\n2099-12-20 06:00"], @"the cancel summary names the day");

    // Malformed, so the agent rewrites it; a day not on the calendar is named as such, rather than
    // quietly rolling into the next month.
    for (id malformed in @[@"2099-12-2", @"20991220", @"2099/12/20", @"2099-12-20T06:00", @20991220, @""]) {
      check([refusal(wake(malformed)) containsString:@"YYYY-MM-DD"],
            [NSString stringWithFormat:@"%@ is refused as malformed", malformed]);
    }
    check([refusal(wake(@"2099-02-29")) containsString:@"not a day on the calendar"], @"no 29 February in 2099");
    check([refusal(wake(@"2099-13-01")) containsString:@"not a day on the calendar"], @"no thirteenth month");

    // 02:30 on the night the clocks go forward does not exist, and is not moved to 03:30.
    NSDictionary *skipped = @{@"title": @"x", @"hour": @2, @"minute": @30, @"date": @"2099-03-08"};
    check([refusal(skipped) containsString:@"does not exist on 2099-03-08"], @"a skipped hour is refused");

    // Already past: refused, with the phone's own clock to correct against.
    check([refusal(wake(@"2000-01-01")) containsString:@"has already passed: it is "], @"the past is refused");

    // A day rings once; repeating weekdays with it is a contradiction, not a choice to make for them.
    NSMutableDictionary *repeating = [wake(@"2099-12-20") mutableCopy];
    repeating[@"repeatWeekdays"] = @[@"monday"];
    check([refusal(repeating) containsString:@"cannot go with 'repeatWeekdays'"], @"a day does not repeat");
    repeating[@"repeatWeekdays"] = @[];
    check(call(@"create", repeating, &error) != nil && error == nil, @"an empty weekday list is no repeat");

    // Without a day it is the next time that clock time comes round, as before.
    provider.relative = NO;
    call(@"create", @{@"title": @"Wake up", @"hour": @6, @"minute": @0, @"date": NSNull.null}, &error);
    check(error == nil && provider.relative, @"no day keeps the next occurrence");
    check([confirmed isEqualToString:@"Wake up\n06:00"], @"the summary has no day then");

    printf("alarm on a day: read in the phone's time zone, reported back as the day, malformed, "
           "off-calendar, skipped, past and repeating days refused passed\n");
  }
  return 0;
}
