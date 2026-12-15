// Objective-C the SwiftUI side needs. Keep this to headers that are free of
// Node: the addon's N-API entry is for the engine, not for the app.
#import "DshNativeCapabilities.h"
#import "DshNativeAudit.h"
#import "DshNativeBridge.h"
// alarm and weather are the capabilities whose native half is Swift: AlarmKit
// and WeatherKit have no Objective-C surface at all, so these protocols are
// what the Swift providers register against. Node-free like the rest of this list.
#import "DshAlarmBridge.h"
#import "DshWeatherBridge.h"
#import "DshMusicBridge.h"
// The browser's native half is Swift too: it is the workbench's WKWebView.
#import "DshBrowserBridge.h"
// And the voice call, for `end-call`.
#import "DshCallBridge.h"
#import "DshDeskPetBridge.h"
#import "DshMiniAppBridge.h"
// And the document viewer behind office_render, a hidden WKWebView.
#import "DshOfficeBridge.h"
// The engine's filesystem view (DshRoot), so the browser can turn the engine's paths into the app's
// when it saves a download or uploads a file. Plain C, no Node.
#import "root.h"
// WebRTC's echo canceller for the voice call (native/aec3): plain C in front of C++.
#import "dsh_aec3.h"
