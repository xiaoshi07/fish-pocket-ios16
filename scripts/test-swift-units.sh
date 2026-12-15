#!/bin/bash
# Checks of the app's rules that need no app around them: each test in app/UnitTests is built
# with the plain Foundation sources it names and run on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT

run() {
  local name="$1"; shift
  xcrun swiftc -parse-as-library -o "$out/$name" "$@" "app/UnitTests/$name.swift"
  "$out/$name"
}

# The same for a native capability (native/ios-native), whose rules are Objective-C.
run_objc() {
  local name="$1"; shift
  xcrun clang -fobjc-arc -Inative/ios-native -framework Foundation -framework EventKit \
    -o "$out/$name" "$@" "app/UnitTests/$name.m"
  "$out/$name"
}

run BrowserOwnershipTests app/DshIOS/Browser/BrowserOwnership.swift
run FishPocketBillingTests app/DshIOS/Core/JSON.swift app/DshIOS/Models/FishPocketBilling.swift
run ConnectorListTests app/DshIOS/Core/JSON.swift app/DshIOS/Core/SVGPath.swift app/DshIOS/Core/ConnectorList.swift
run BrowserPreviewSettingTests app/DshIOS/Browser/BrowserPreviewSetting.swift
run GroupMembersTests app/DshIOS/Browser/GroupMembers.swift
run OutputCutTests app/DshIOS/Core/OutputCut.swift
run BareLinksTests app/DshIOS/Core/BareLinks.swift
run BottomDocksTests app/DshIOS/Core/BottomDocks.swift
run CallFarewellTests app/DshIOS/Call/CallFarewell.swift
run ThinkingLevelTests app/DshIOS/Models/ThinkingLevel.swift
run DeviceOutcomeTests app/DshIOS/Core/JSON.swift app/DshIOS/Models/DeviceOutcome.swift
run ZipAppendTests app/DshIOS/Core/ZipAppend.swift
run MiniAppArchiveTests app/DshIOS/MiniApps/MiniAppArchive.swift
run MarkdownListTests app/DshIOS/Core/MarkdownList.swift
run MarkdownTableTests app/DshIOS/Core/MarkdownTable.swift
run NameCheckTests app/DshIOS/Core/NameCheck.swift
run AvatarCheckTests app/DshIOS/Core/NameCheck.swift app/DshIOS/Core/AvatarCheck.swift
run TelemetryNamesTests app/DshIOS/Core/JSON.swift app/DshIOS/Core/TelemetryNames.swift app/DshIOS/Core/TelemetryUpload.swift
TZ=America/New_York run_objc AlarmDateTests native/ios-native/caps_alarm.m
