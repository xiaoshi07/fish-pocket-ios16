// office: a Word, Excel or PowerPoint file as a PDF, drawn by iOS's own document
// viewer. Reached from engine/plugins/office-kit-ios, the stand-in for DSH's
// LibreOffice service: office_render draws the PDF's pages as images and
// office_convert saves it.
//
// No permission and nothing of the user's: the engine copies the document into
// its own temporary folder first, and the viewer reads that copy and nothing
// else, with the network blocked. The two paths are the engine's, resolved here
// through `dsh_root_real` as vision and transcribe do, so this reaches only
// files the engine could already open.
//
// This file is only a shim. The viewer lives in Swift (DshOfficeBridge.h).
#import "dsh_ios_native.h"
#import "DshOfficeBridge.h"
#import "root.h"

static dispatch_queue_t provider_queue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = dispatch_queue_create("com.wsw.dsh-ios.office-provider", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

static id<DshOfficeProviding> sProvider;

void DshOfficeSetProvider(id<DshOfficeProviding> provider) {
  dispatch_sync(provider_queue(), ^{ sProvider = provider; });
}

/// The real path for an engine path, or nil.
static NSString *real_path(id path) {
  if (![path isKindOfClass:NSString.class] || [path length] == 0) return nil;
  char real[4096];
  if (dsh_root_real([path fileSystemRepresentation], real, sizeof(real)) != 0) return nil;
  return @(real);
}

void dsh_native_office(NSString *op, NSDictionary *args, DshNativeReply reply) {
  NSString *input = real_path(args[@"input"]);
  NSString *output = real_path(args[@"output"]);
  if (input == nil || output == nil) {
    reply(nil, @"invalid-request: office needs 'input' and 'output', paths this app can reach");
    return;
  }
  __block id<DshOfficeProviding> provider;
  dispatch_sync(provider_queue(), ^{ provider = sProvider; });
  if (provider == nil) {
    reply(nil, @"unavailable: the app has not registered its document viewer");
    return;
  }
  NSMutableDictionary *resolved = [args mutableCopy];
  resolved[@"input"] = input;
  resolved[@"output"] = output;
  [provider performOfficeOperation:op arguments:resolved completion:^(NSDictionary *result, NSString *error) {
    reply(error == nil ? (result ?: @{}) : nil, error);
  }];
}
