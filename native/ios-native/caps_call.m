// call: end the voice call the user is on, after her goodbye has been heard.
//
// Reached from the `end-call` shell command (engine/runtime/end-call.mjs). No
// permission and nothing of the user's: it ends this app's own call, which the
// user can redial at once.
//
// This file is only a shim. The call lives in Swift (DshCallBridge.h).
#import "dsh_ios_native.h"
#import "DshCallBridge.h"

static dispatch_queue_t provider_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.call-provider", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

static id<DshCallProviding> sProvider;

void DshCallSetProvider(id<DshCallProviding> provider) {
  dispatch_sync(provider_queue(), ^{ sProvider = provider; });
}

void dsh_native_call(NSString *op, NSDictionary *args, DshNativeReply reply) {
  (void)op;
  (void)args;
  __block id<DshCallProviding> provider;
  dispatch_sync(provider_queue(), ^{ provider = sProvider; });
  if (provider == nil) {
    reply(nil, @"the app has not registered its voice call, so nothing was ended");
    return;
  }
  [provider endCallAfterSpeech:^(NSString *error) {
    reply(error == nil ? @{} : nil, error);
  }];
}
