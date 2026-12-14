#!/bin/zsh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The phase gate's one command: lint, check the Xcode project is current, build Debug and
# Release for arm64, then run every package test and the app tests. Any failure stops the
# script with a non-zero exit status.
#
# Retail-data tests run when SWIFTQUAKE_DATA, or "Original Files/id1" or "Game Files/id1" beside the project, exists;
# otherwise they are skipped, which the summary reports.
set -euo pipefail

root=${0:A:h:h}
cd "$root"
build_root="$root/build/verify"
derived_data="$build_root/DerivedData"
destination='platform=macOS,arch=arm64'
mkdir -p "$build_root"

step() { print -P "\n%B==> $1%b" }

step "Classic oracle unchanged (Reference/classic.manifest)"
# 2.0 rule: the WinQuake harness, its verifiers and every 1.x fixture are frozen. Additions are allowed.
grep -v '^#' Reference/classic.manifest | shasum -a 256 --check --quiet

step "Lint (swift-format --strict)"
swift format lint --strict --recursive Engine App AppTests

step "Xcode project matches project.yml"
# XcodeGen writes paths relative to the project, so regenerate in place against a saved copy.
committed="$build_root/committed-project"
rm -rf "$committed" && cp -R SwiftQuake.xcodeproj "$committed"
xcodegen generate --quiet --spec project.yml
if ! diff -r -q "$committed" SwiftQuake.xcodeproj -x xcuserdata -x project.xcworkspace; then
    rm -rf SwiftQuake.xcodeproj && mv "$committed" SwiftQuake.xcodeproj
    print "SwiftQuake.xcodeproj is stale: run 'xcodegen generate' and commit the result." >&2
    exit 1
fi

for configuration in debug release; do
    step "Engine package build ($configuration, arm64)"
    swift build --package-path Engine --configuration "$configuration" --arch arm64 \
        --scratch-path "$build_root/swiftpm-$configuration"
done

for configuration in Debug Release; do
    step "App build ($configuration, arm64)"
    xcodebuild -quiet -project SwiftQuake.xcodeproj -scheme SwiftQuake -configuration "$configuration" \
        -destination "$destination" -derivedDataPath "$derived_data" build
done

# T7.6 records a GPU capture; Metal allows that outside Xcode only with this set.
export MTL_CAPTURE_ENABLED=1

step "Engine package tests"
package_log="$build_root/package-tests.log"
swift test --package-path Engine --scratch-path "$build_root/swiftpm-debug" 2>&1 | tee "$package_log"

step "App and package tests through the SwiftQuake scheme"
rm -rf "$build_root/app-tests.xcresult"
xcodebuild -quiet -project SwiftQuake.xcodeproj -scheme SwiftQuake -destination "$destination" \
    -derivedDataPath "$derived_data" -resultBundlePath "$build_root/app-tests.xcresult" test

step "Summary"
grep -E 'Test run with' "$package_log" || true
print "Skipped package tests: $(grep -c ' skipped' "$package_log" || true)"
print "verify.sh: all steps passed."
