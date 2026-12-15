// deskpet: list the user's desk pets, add one the agent made, and switch to one.
//
// Reached from the `desk-pet` shell command (engine/runtime/desk-pet.mjs). No
// permission and nothing of the user's beyond this app's own pet list: an added
// pet can be deleted from the desk pet settings, and the agent can only replace
// pets it made itself.
//
// This file is only a shim. The pets live in Swift (DshDeskPetBridge.h).
#import "dsh_ios_native.h"
#import "DshDeskPetBridge.h"

static dispatch_queue_t provider_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.deskpet-provider", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

static id<DshDeskPetProviding> sProvider;

void DshDeskPetSetProvider(id<DshDeskPetProviding> provider) {
  dispatch_sync(provider_queue(), ^{ sProvider = provider; });
}

void dsh_native_deskpet(NSString *op, NSDictionary *args, DshNativeReply reply) {
  __block id<DshDeskPetProviding> provider;
  dispatch_sync(provider_queue(), ^{ provider = sProvider; });
  if (provider == nil) {
    reply(nil, @"the app has not registered its desk pets, so nothing was done");
    return;
  }
  [provider performDeskPetOperation:op arguments:args completion:^(NSDictionary *result, NSString *error) {
    reply(error == nil ? (result ?: @{}) : nil, error);
  }];
}
