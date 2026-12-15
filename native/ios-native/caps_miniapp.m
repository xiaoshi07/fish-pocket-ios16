// miniapp: which Mini App is pinned to the tab bar, pin one, take it off.
//
// Reached from the `mini-app` shell command (engine/runtime/mini-app.mjs). No
// permission and nothing of the user's beyond this app's own tab: the user
// unpins or changes it from any Mini App's menu.
//
// This file is only a shim. The pin lives in Swift (DshMiniAppBridge.h).
#import "dsh_ios_native.h"
#import "DshMiniAppBridge.h"

static dispatch_queue_t provider_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.miniapp-provider", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

static id<DshMiniAppProviding> sProvider;

void DshMiniAppSetProvider(id<DshMiniAppProviding> provider) {
  dispatch_sync(provider_queue(), ^{ sProvider = provider; });
}

void dsh_native_miniapp(NSString *op, NSDictionary *args, DshNativeReply reply) {
  __block id<DshMiniAppProviding> provider;
  dispatch_sync(provider_queue(), ^{ provider = sProvider; });
  if (provider == nil) {
    reply(nil, @"the app has not registered its Mini Apps, so nothing was done");
    return;
  }
  [provider performMiniAppOperation:op arguments:args completion:^(NSDictionary *result, NSString *error) {
    reply(error == nil ? (result ?: @{}) : nil, error);
  }];
}
