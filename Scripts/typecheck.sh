#!/bin/zsh
# typecheck.sh [debug|release] : checks all sources in well under a minute, without a build. Run both kinds.
R=${0:A:h}/..; k=${1:-debug}; o=${TMPDIR:-/tmp}/capcutcraft-check; mkdir -p $o; sdk=$(xcrun --sdk iphoneos --show-sdk-path); more=(); [[ $k == debug ]] && more=(-D DEBUG)
base=(-sdk $sdk -target arm64-apple-ios17.0 -swift-version 5 -parse-as-library)
fail() { grep -E '^[^ ].*error:' $1 | sort -u | head -60; echo "$k: failed, see $1"; exit 1; }
# The app sees the kits as modules, so those come first, and again only after a change.
for kit in AdjustKit CraftKit; do
  [[ -f $o/$kit.swiftmodule && -z $(find $R/AdjustKit $R/$kit -name '*.swift' -newer $o/$kit.swiftmodule | head -1) ]] && continue
  xcrun swiftc -emit-module -emit-module-path $o/$kit.swiftmodule $base -I $o -module-name $kit $R/$kit/**/*.swift > $o/$kit.log 2>&1 || fail $o/$kit.log
done
xcrun swiftc -typecheck $base -I $o -default-isolation MainActor -module-name CapcutCraft \
 -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature MemberImportVisibility \
 -enable-upcoming-feature DisableOutwardActorInference -enable-upcoming-feature GlobalActorIsolatedTypesUsability -enable-upcoming-feature InferSendableFromCaptures \
 $more $R/CapcutCraft/**/*.swift > $o/$k.log 2>&1 || fail $o/$k.log
grep -E '^[^ ].*warning:' $o/$k.log | sort -u | head -40; echo "$k: fine"
