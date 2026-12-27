#!/bin/zsh
# Gives Embedded Swift its main actor. Swift 6.4 has the sources for it, but leaves them out of the module for Embedded Swift with one `#if`;
# later versions don't. This builds that module once more, from the sources of the very version of the compiler, without the `#if`. The library
# the toolchain comes with already has all that runs.
# Usage: Tools/main-actor.sh <swiftc> <directory>. Prints the directory to look for modules in, or nothing if the compiler needs no help.
set -e
swiftc=$1 out=$2/concurrency
export SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}
mkdir -p $out
print '@MainActor func f() {}' > $out/Probe.swift
if $swiftc -enable-experimental-feature Embedded -wmo -parse-as-library -typecheck $out/Probe.swift 2> /dev/null; then exit 0; fi
version=$($swiftc --version 2> /dev/null | grep -o 'swift-[0-9.]*-RELEASE' | head -1)
if [[ -z $version ]]; then print -u2 "No sources are known for this compiler."; exit 1; fi
if [[ -f $out/_Concurrency.swiftmodule && $(cat $out/version 2> /dev/null) == $version ]]; then print $out; exit 0; fi

rm -rf $out/swift
git clone --quiet --depth 1 --branch $version --filter=blob:none --sparse -c advice.detachedHead=false https://github.com/swiftlang/swift.git $out/swift >&2
git -C $out/swift sparse-checkout set stdlib/public/Concurrency utils >&2
cd $out/swift/stdlib/public/Concurrency
sed -i '' 's/^#if os(WASI) || !\$Embedded$/#if true/' MainActor.swift
sources=($(sed -n '/^set(SWIFT_RUNTIME_CONCURRENCY_SWIFT_SOURCES/,/^)/p' CMakeLists.txt | grep -o '[^ ]*\.swift') PlatformExecutorNone.swift)
for g in *.swift.gyb; do python3 $out/swift/utils/gyb.py --line-directive '' $g > made-${g%.gyb}; sources+=(made-${g%.gyb}); done
flags=(-O -wmo -parse-as-library -parse-stdlib -swift-version 5 -strict-memory-safety -suppress-warnings -target arm64-apple-macos15.0 -DSWIFT_CONCURRENCY_EMBEDDED)
for f in Embedded Lifetimes AllowUnsafeAttribute IsolatedAny Extern SuppressedAssociatedTypes BuiltinModule; do flags+=(-enable-experimental-feature $f); done
grep -v '^#\|^$' $out/swift/utils/availability-macros.def | while read -r line; do flags+=(-Xfrontend -define-availability -Xfrontend $line); done
$swiftc $flags -I InternalShims -module-name _Concurrency -module-link-name swift_Concurrency -Xfrontend -emit-empty-object-file \
    -emit-module -emit-module-path $out/_Concurrency.swiftmodule $sources >&2
print $version > $out/version
rm -rf $out/swift
print $out
