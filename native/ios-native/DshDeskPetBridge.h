// How `desk-pet` reaches the desk pets, which live in Swift.
//
// The pets are the app's (`DeskPetLibrary`), and checking a skin needs the
// renderer page that draws them, so — like the call — the work happens in Swift
// and this file is the seam.
#ifndef DSH_DESKPET_BRIDGE_H
#define DSH_DESKPET_BRIDGE_H

#import <Foundation/Foundation.h>
#import "dsh_ios_native.h"

NS_ASSUME_NONNULL_BEGIN

/// What the app implements so `deskpet.*` has pets to list, add and switch to.
@protocol DshDeskPetProviding <NSObject>

/// Run one operation (`list`, `add`, `use`; the table in ios_native.m lets no
/// other through). The completion is called once, on any thread, with either
/// the result or why it failed, in words for the model.
- (void)performDeskPetOperation:(NSString *)op
                      arguments:(NSDictionary<NSString *, id> *)args
                     completion:(void (^)(NSDictionary<NSString *, id> *_Nullable result,
                                          NSString *_Nullable error))done;

@end

/// Registered once by the app at launch, next to the call.
void DshDeskPetSetProvider(id<DshDeskPetProviding> _Nullable provider);

void dsh_native_deskpet(NSString *op, NSDictionary *args, DshNativeReply reply);

NS_ASSUME_NONNULL_END

#endif
