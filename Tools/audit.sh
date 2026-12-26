#!/bin/zsh
# Compiles every module as Embedded Swift with strict memory safety and warnings as errors, and checks that none of them says `unsafe`.
# Usage: Tools/audit.sh [path to swiftc]
set -e
root=${0:A:h:h}
swiftc=${1:-swiftc}
out=$(mktemp -d)
trap "rm -rf '$out'" EXIT
export SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}
flags=(-O -wmo -parse-as-library -enable-experimental-feature Embedded -enable-experimental-feature Lifetimes -strict-memory-safety -warnings-as-errors -I $out)
# The packages this one stands on, where SwiftPM or a local copy has them.
packages=($root/Packages(N) $root/.build/checkouts)
failed=0
for m in SIMDKit Raster CG GPU Timing CA CARendering ByteCodecs ImageCodecs FontCore FontUnicode FontPhrases FontParser FontShaper FontHinting FontGraphics FontLayout FontDrawing FontText CAText; do
    own=($root/Sources/$m(N))
    sources=($own $^packages/*/Sources/$m(N))
    # Embedded Swift has no main actor. Its programs have one thread, or keep layers on one themselves: that is what language mode 5 leaves to them.
    [[ $m == CA || $m == CAText ]] && version=5 || version=6
    package=$([[ -n $own ]] && print swift_ca || print others)
    [[ $m == SIMDKit || $m == Raster || $m == CG || $m == *Codecs ]] && package=swift_cg
    if $swiftc $flags -swift-version $version -package-name $package -module-name $m -emit-module -emit-module-path $out/$m.swiftmodule \
        -emit-object -o $out/$m.o $sources[1]/**/*.swift 2> $out/log; then
        print "$m: ok ($(stat -f %z $out/$m.o) bytes)"
    else
        print "$m: FAILED"; grep -E "error:|warning:|Stack dump" -A3 $out/log | head -40 || tail -20 $out/log; failed=1
    fi
    # Comments may use the word.
    if [[ -n $own ]] && sed 's,//.*,,' $own/**/*.swift | grep -nE '(^|[^a-zA-Z])(unsafe|@safe|@unchecked)([^a-zA-Z]|$)|Unsafe[A-Z][a-zA-Z]*Pointer'; then
        print "$m: contains unsafe code"; failed=1
    fi
done
# A program of it, which needs nothing but the system.
tables=(${swiftc:h:h}/lib/swift/embedded/arm64-apple-macos*/libswiftUnicodeDataTables.a(N))
if $swiftc $flags -swift-version 5 -package-name swift_ca -module-name Example $root/Tests/Embedded/Main.swift $out/{SIMDKit,Raster,CG,Timing,CA}.o $tables[1] -o $out/example 2> $out/log; then
    $out/example; print "Example: $(stat -f %z $out/example) bytes"
else
    print "Example: FAILED"; head -20 $out/log; failed=1
fi
exit $failed
