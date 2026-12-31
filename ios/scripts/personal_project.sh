#!/bin/bash
# Prepare a separate Xcode scheme for a Personal Team, with LLDB detached for Built-in JIT.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
if [[ ! -f deps/include/slirp/libslirp.h ]]; then
    sysroot=${IOS_DEPS:-${HUSK:-$HOME/Documents/Coding/Husk}/build/ios-arm64/sysroot}
    mkdir -p deps/include
    ditto "$sysroot/include/slirp" deps/include/slirp
fi
# Keep the sandbox stable across regenerations and separate from a sideloaded Henge.
if [[ ! -s build/personal-id ]]; then
    echo "dev.henge.personal.p$(uuidgen | cut -d- -f1 | tr A-F a-f)" > build/personal-id
fi
plutil -replace CFBundleDisplayName -string 'Henge JIT' -o build/Personal-Info.plist Henge/Info.plist
cat > build/personal.yml <<YAML
include:
  - path: project.yml
    relativePaths: false
name: HengePersonal
settings:
  base:
    HENGE_BUNDLE_IDENTIFIER: $(cat build/personal-id)
    HENGE_ENTITLEMENTS: Henge/Henge.personal.entitlements
targets:
  Henge:
    settings:
      base:
        INFOPLIST_FILE: build/Personal-Info.plist
schemes:
  Henge JIT:
    build:
      targets:
        Henge: all
    run:
      config: Release
      debugEnabled: false
YAML
xcodegen generate --spec build/personal.yml --project-root "$PWD" --project "$PWD"
