// How `office.pdf` reaches iOS's own document viewer, which lives in Swift.
//
// WebKit opens Word, Excel and PowerPoint files (the same conversion the Files
// app's preview uses) and the app turns the page into a PDF
// (app/DshIOS/Office/OfficeRenderer.swift). A web view is UIKit, so — like the
// browser — the work happens in Swift and this file is the seam.
#ifndef DSH_OFFICE_BRIDGE_H
#define DSH_OFFICE_BRIDGE_H

#import <Foundation/Foundation.h>
#import "dsh_ios_native.h"

NS_ASSUME_NONNULL_BEGIN

/// What the app implements so `office.*` has a document viewer to drive.
@protocol DshOfficeProviding <NSObject>

/// Run one operation (`pdf`; the table in ios_native.m lets no other through).
/// `input` and `output` arrive as real paths, already resolved from the engine's
/// view. The completion is called once, on any thread, with either the result
/// or why it failed as `<code>: <sentence>`, the code one of OfficeKitError's.
- (void)performOfficeOperation:(NSString *)op
                     arguments:(NSDictionary<NSString *, id> *)args
                    completion:(void (^)(NSDictionary<NSString *, id> *_Nullable result,
                                         NSString *_Nullable error))done;

@end

/// Registered once by the app at launch, next to the browser.
void DshOfficeSetProvider(id<DshOfficeProviding> _Nullable provider);

void dsh_native_office(NSString *op, NSDictionary *args, DshNativeReply reply);

NS_ASSUME_NONNULL_END

#endif
