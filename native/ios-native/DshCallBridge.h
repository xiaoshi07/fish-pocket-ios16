// How `end-call` reaches the voice call, which lives in Swift.
//
// The call is the app's (`VoiceCall`): the microphone, the synthesis and what is
// still to be heard are all on the SwiftUI side, so — like the browser — the
// work happens in Swift and this file is the seam.
#ifndef DSH_CALL_BRIDGE_H
#define DSH_CALL_BRIDGE_H

#import <Foundation/Foundation.h>
#import "dsh_ios_native.h"

NS_ASSUME_NONNULL_BEGIN

/// What the app implements so `call.end` has a call to end.
@protocol DshCallProviding <NSObject>

/// Hang up the call in progress once what it is saying has been heard. The
/// completion is called once, on any thread: `error` is nil when there is a
/// call that will end, and says why otherwise.
- (void)endCallAfterSpeech:(void (^)(NSString *_Nullable error))done;

@end

/// Registered once by the app at launch, next to the browser.
void DshCallSetProvider(id<DshCallProviding> _Nullable provider);

void dsh_native_call(NSString *op, NSDictionary *args, DshNativeReply reply);

NS_ASSUME_NONNULL_END

#endif
