#!/bin/sh
# Downloads the unmodified Spine runtimes into Vendor/ from the official repository.
# The runtimes are licensed by Esoteric Software under the Spine Runtimes License
# (see Vendor/*/LICENSE after fetching) and are not part of this repository.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="https://github.com/EsotericSoftware/spine-runtimes"

# Only the C++ core and its C header are used. The official Swift bindings, viewer, renderer and
# examples are removed after fetching, because this project provides its own code on top of the C API.
DROP_4_2="
spine-ios/Example
spine-ios/Example - Cocoapods
spine-ios/README.md
spine-ios/CHANGELOG.md
spine-ios/setup.sh
spine-ios/Sources/Spine
spine-ios/Sources/SpineModule
spine-ios/Sources/SpineShadersStructs
"

# 4.3: only the generated C API (spine-c) and the C++ core are used. All Swift layers of the official
# package, the code generators and the examples are removed after fetching.
DROP_4_3="
spine-c/codegen
spine-c/tests
spine-ios/.gitignore
spine-ios/.vscode
spine-ios/CHANGELOG.md
spine-ios/README.md
spine-ios/Example
spine-ios/codegen
spine-ios/generate-bindings.sh
spine-ios/test
spine-ios/Sources/SpineSwift
spine-ios/Sources/SpineiOS
spine-ios/Sources/SpineiOSWrapper
spine-ios/Sources/SpineShadersStructs
"

# fetch <directory name> <commit> <paths to drop, one per line> -- <paths to keep...>
fetch() {
    name="$1"; commit="$2"; drop="$3"; shift 3
    dest="$ROOT/Vendor/$name"
    if [ -f "$dest/.fetched-$commit" ]; then
        echo "$name already at $commit"
        return
    fi
    tmp="$(mktemp -d)"
    git -C "$tmp" init -q
    git -C "$tmp" fetch -q --depth 1 "$REPO" "$commit"
    git -C "$tmp" checkout -q FETCH_HEAD
    rm -rf "$dest"
    mkdir -p "$dest"
    for path in "$@"; do cp -R "$tmp/$path" "$dest/"; done
    echo "$drop" | while IFS= read -r path; do
        if [ -n "$path" ]; then rm -rf "${dest:?}/$path"; fi
    done
    touch "$dest/.fetched-$commit"
    rm -rf "$tmp"
    echo "$name fetched at $commit"
}

fetch spine-runtimes-4.2 5cb78e77d3711ddcd80c7bd043bb11cf70fcc88c "$DROP_4_2" LICENSE spine-cpp spine-ios
fetch spine-runtimes-4.3 d8884c29f3d1c6c61b0b9cc8294683996c950d6a "$DROP_4_3" LICENSE spine-c spine-cpp spine-ios
