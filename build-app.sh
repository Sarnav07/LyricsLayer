#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
build_options=(
    --cache-path "$PWD/.build/package-cache"
    --config-path "$PWD/.build/package-config"
    --security-path "$PWD/.build/package-security"
    --manifest-cache local
    --disable-sandbox
)
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-module-cache"

if [[ "${1:-}" == "--test" ]]; then
    frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
    if [[ -d "$frameworks/Testing.framework" ]]; then
        build_options+=(
            -Xswiftc -F -Xswiftc "$frameworks"
            -Xlinker -rpath -Xlinker "$frameworks"
            -Xlinker -rpath -Xlinker "$frameworks/../usr/lib"
        )
    fi
    exec swift test "${build_options[@]}" --disable-xctest
fi

swift build "${build_options[@]}" --configuration release
binary_dir=$(swift build "${build_options[@]}" --configuration release --show-bin-path)
mkdir -p dist

staging_dir=$(mktemp -d "$PWD/dist/.LyricLayer.XXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
bundle="$staging_dir/LyricLayer.app"
mkdir -p "$bundle/Contents/MacOS"
install -m 755 "$binary_dir/LyricLayer" "$bundle/Contents/MacOS/LyricLayer"
install -m 644 App/Info.plist "$bundle/Contents/Info.plist"

/usr/bin/codesign --force --sign - --entitlements App/Automation.entitlements "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
/usr/bin/ditto "$bundle" dist/LyricLayer.app
printf 'Built %s/dist/LyricLayer.app\n' "$PWD"
