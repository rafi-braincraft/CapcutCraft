#!/bin/zsh
# phone.sh build [Debug|Release|checks]     builds for a connected phone and installs; "checks" is an optimised build with the self-test in it
# phone.sh test [groups] [arguments…]       runs the self-test on the phone and prints the result, for example: ./phone.sh test render,audio
# phone.sh fetch name…                      copies files the test left in Documents, such as contact sheets
# phone.sh tidy                             removes what tests left behind: media, sheets and "Self test" projects, nothing else
# PHONE = the phone's identifier (xcrun devicectl list devices), needed when more than one is connected. MEDIA = the folder from make-media.sh. OUT = where everything goes.
O=${OUT:-${TMPDIR:-/tmp}/capcutcraft}; M=${MEDIA:-${TMPDIR:-/tmp}/capcutcraft-media}; mkdir -p $O; cd ${0:A:h}/..
P=${PHONE:-$(xcrun devicectl list devices 2>/dev/null | grep -E "connected|available" | grep -i iphone | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}|[0-9A-F]{8}-[0-9A-F]{16}')}
[[ -z $P || $P == *$'\n'* ]] && { echo "Set PHONE to one of these:"; xcrun devicectl list devices; exit 1; }
if [[ $1 == build ]]; then c=${2:-Debug}; more=(); [[ $c == checks ]] && { c=Release; more=(SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG); }
  xcodebuild -project CapcutCraft.xcodeproj -scheme CapcutCraft -configuration $c -destination generic/platform=iOS -derivedDataPath $O/build COMPILER_INDEX_STORE_ENABLE=NO $more > $O/build.log 2>&1
  grep -E "error:|warning:|BUILD " $O/build.log | grep -v AppIntents | sort -u | head -20 | cut -c1-300
  grep -q "BUILD SUCCEEDED" $O/build.log || exit 1
  A=$O/build/Build/Products/$c-iphoneos/CapcutCraft.app; /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' $A/Info.plist > $O/id
  xcrun devicectl device install app --device $P $A | grep -iE "error|installed"; exit
fi
[[ -f $O/id ]] || { sed -n 2,6p $0; echo "Run build first."; exit 1; }
B=$(<$O/id); at=(--device $P --domain-type appDataContainer --domain-identifier $B)
get() { rm -rf $O/$1; xcrun devicectl device copy from $at --source Documents/$1 --destination $O/$1 > /dev/null 2>&1 }
case $1 in
test) xcrun devicectl device copy to $at --source $M --destination Documents/media 2>&1 | grep -i error
  g=(); [[ -n $2 ]] && g=(-only $2); shift; (( $# )) && shift
  xcrun devicectl device process launch --terminate-existing --device $P $B -- -selftest -media media $g "$@" 2>&1 | grep -iE "error|locked"
  sleep 5; for i in {1..${TRIES:-40}}; do get selftest.txt; grep -q '^DONE' $O/selftest.txt 2>/dev/null && break; sleep 5; done; cat $O/selftest.txt; echo ;;
fetch) shift; for n in "$@"; do get $n; ls -d $O/$n; done ;;
tidy) xcrun devicectl device process launch --terminate-existing --device $P $B -- -media media -tidy none 2>&1 | grep -iE "error|locked"; echo "tidied" ;;
*) sed -n 2,6p $0 ;;
esac
