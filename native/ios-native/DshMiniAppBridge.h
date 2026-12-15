// How `mini-app` reaches the Mini App pinned to the tab bar, which lives in Swift.
//
// The pin is the app's (`MiniAppPin`) and shows in its tab bar, so — like the
// desk pets — the work happens in Swift and this file is the seam.
#ifndef DSH_MINIAPP_BRIDGE_H
#define DSH_MINIAPP_BRIDGE_H

#import <Foundation/Foundation.h>
#import "dsh_ios_native.h"

NS_ASSUME_NONNULL_BEGIN

/// What the app implements so `miniapp.*` has a tab to read and change.
@protocol DshMiniAppProviding <NSObject>

/// Run one operation (`pinned`, `pin`, `unpin`; the table in ios_native.m lets no
/// other through). The completion is called once, on any thread, with either
/// the result or why it failed, in words for the model.
- (void)performMiniAppOperation:(NSString *)op
                      arguments:(NSDictionary<NSString *, id> *)args
                     completion:(void (^)(NSDictionary<NSString *, id> *_Nullable result,
                                          NSString *_Nullable error))done;

@end

/// Registered once by the app at launch, next to the desk pets.
void DshMiniAppSetProvider(id<DshMiniAppProviding> _Nullable provider);

void dsh_native_miniapp(NSString *op, NSDictionary *args, DshNativeReply reply);

NS_ASSUME_NONNULL_END

#endif
