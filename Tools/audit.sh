#!/bin/zsh
# Compiles every module as Embedded Swift with strict memory safety and warnings as errors, and checks that none of them says `unsafe`.
# Usage: Tools/audit.sh [path to swiftc]
set -e
root=${0:A:h:h}
swiftc=${1:-swiftc}
out=$(mktemp -d)
trap "rm -rf '$out'" EXIT
export SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}
# The main actor, which layers belong to, is made once and kept.
actor=$(${0:A:h}/main-actor.sh $swiftc $root/.build/embedded)
flags=(-O -wmo -parse-as-library -enable-experimental-feature Embedded -enable-experimental-feature Lifetimes -enable-experimental-feature SafeInteropWrappers -strict-memory-safety -warnings-as-errors -I $out ${actor:+-I} $actor -I $root/.build/checkouts/swift-sync/Sources/CSync/include -I $root/.build/checkouts/swift-parallel/Sources/CParallel)
# The packages this one stands on, where SwiftPM or a local copy has them.
packages=($root/Packages(N) $root/.build/checkouts)
failed=0
# The program that writes `@OnGPU` and `@Drawing` down runs on this machine, and is no part of an app.
plugin=($^packages/swift-shaders/Sources/ShaderDialectPlugin(N))
$swiftc -O -swift-version 6 -parse-as-library -module-name ShaderDialectPlugin -o $out/plugin $plugin[1]/*.swift
flags+=(-load-plugin-executable $out/plugin#ShaderDialectPlugin)
for m in Sync SIMDKit Parallel Raster CG ShaderIR Shaders ShaderDialect ShaderShapes GPU Timing CA CARendering PackedBits ByteCodecs ImageCodecs FontCore FontUnicode FontPhrases FontParser FontShaper FontHinting FontGraphics FontLayout FontDrawing FontText CAText; do
    own=($root/Sources/$m(N))
    sources=($own $^packages/*/Sources/$m(N))
    # As in Package.swift: layers belong to the main actor.
    mode=(); [[ $m == CA || $m == CAText ]] && mode=(-default-isolation MainActor)
    [[ $m == Sync ]] && mode=(-Xfrontend -target-cpu -Xfrontend apple-m1 -enable-upcoming-feature InternalImportsByDefault
        -enable-experimental-feature RawLayout -enable-experimental-feature StaticExclusiveOnly -enable-experimental-feature BuiltinModule -enable-experimental-feature Extern)
    package=$([[ -n $own ]] && print swift_ca || print others)
    [[ $m == SIMDKit || $m == Raster || $m == CG || $m == *Codecs || $m == PackedBits ]] && package=swift_cg
    if $swiftc $flags $mode -swift-version 6 -package-name $package -module-name $m -emit-module -emit-module-path $out/$m.swiftmodule \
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
libraries=(${swiftc:A:h:h}/lib/swift/embedded/arm64-apple-macos/libswift{_Concurrency,_ConcurrencyDefaultExecutor}.a)
extra=(-Xlinker -dead_strip $libraries)
if $swiftc $flags -swift-version 6 -package-name swift_ca -module-name Example $root/Tests/Embedded/Main.swift $out/{SIMDKit,Raster,CG,Timing,CA}.o $tables[1] $extra -o $out/example 2> $out/log; then
    $out/example; print "Example: $(stat -f %z $out/example) bytes"
else
    print "Example: FAILED"; head -20 $out/log; failed=1
fi
exit $failed
