#!/bin/sh
# Run after the macOS BOKKICore build, under /tmp/bokki-build.lock.
# Compile the app's actual query paths against an in-memory stand-in. No Photos import.
set -eu
cd "$(dirname "$0")/.."
base="${EDITOR_SCRATCH:-/Volumes/외장형HDD/dev-scratch/BOKKI-Editor}"
products="$base/dd-core/Build/Products/Debug"
work=$(mktemp -d "$base/scope.XXXXXX")
trap 'rm -f "$work/check" "$work/Queries.swift"; rmdir "$work"' EXIT
{
    echo 'import Foundation
import Observation
import CoreMedia
import BOKKICore'
    sed -n '/^@MainActor @Observable$/,/^    func asset(id: String)/p' App/Sources/Photos/PhotoLibrary.swift | sed '$d'
    sed -n '/^    func asset(id: String)/,/^    }$/p' App/Sources/Photos/PhotoLibrary.swift
    echo '}
enum CreatorLookup {'
    sed -n '/^    nonisolated private static func resolve(/,/^    }$/p' App/Sources/Photos/CreatorInbox.swift | sed 's/private static func resolve/static func resolve/'
    echo '}'
} > "$work/Queries.swift"
xcrun swiftc -parse-as-library -j 1 -target arm64-apple-macos26.0 -I "$products" \
    -module-cache-path "$base/dd-core/ModuleCache.noindex" \
    "$products/BOKKICore.o" "$products/BokkiEncoderCore.o" \
    "$products/FinalierProjectFormatKit.o" "$products/FinalierPackageIO.o" \
    "$work/Queries.swift" tools/check-creator-scope.swift -o "$work/check"
"$work/check"
