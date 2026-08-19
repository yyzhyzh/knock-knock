#!/bin/bash
# Knock-Knock 测试门：typecheck（双平台）+ 调度逻辑测试；--build 时追加双 target 完整构建
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== localization resources =="
localizations=(
  Sources/Shared/Resources/en.lproj/Localizable.strings
  Sources/Shared/Resources/zh-Hans.lproj/Localizable.strings
)
for file in "${localizations[@]}"; do
  plutil -lint "$file"
done
diff \
  <(plutil -p "${localizations[0]}" | sed -n 's/^  "\([^"]*\)" =>.*$/\1/p' | sort) \
  <(plutil -p "${localizations[1]}" | sed -n 's/^  "\([^"]*\)" =>.*$/\1/p' | sort)

echo "== typecheck: Shared + iOS =="
swiftc -typecheck \
  -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  -target arm64-apple-ios17.0-simulator \
  Sources/Shared/*.swift Sources/iOS/*.swift

echo "== typecheck: Shared + watchOS =="
swiftc -typecheck \
  -sdk "$(xcrun --sdk watchsimulator --show-sdk-path)" \
  -target arm64-apple-watchos10.0-simulator \
  Sources/Shared/*.swift Sources/Watch/*.swift

echo "== Scheduler 逻辑测试 =="
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -o "$tmp/scheduler_tests" Sources/Shared/*.swift Tests/SchedulerTests/main.swift
"$tmp/scheduler_tests"

if [[ "${1:-}" == "--build" ]]; then
  echo "== xcodegen + xcodebuild（watch → iOS）=="
  xcodegen generate
  xcodebuild -project Knock.xcodeproj -scheme KnockWatch \
    -destination 'generic/platform=watchOS Simulator' build -quiet
  xcodebuild -project Knock.xcodeproj -scheme Knock \
    -destination 'generic/platform=iOS Simulator' build -quiet
fi

echo "ALL GREEN"
