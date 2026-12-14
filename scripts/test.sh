#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
developer="$(xcode-select -p)/Library/Developer"
flags=(--disable-xctest)
if [[ -d "$developer/Frameworks/Testing.framework" ]]; then
  flags+=(-Xswiftc -F -Xswiftc "$developer/Frameworks")
  flags+=(-Xlinker -rpath -Xlinker "$developer/Frameworks")
  flags+=(-Xlinker -rpath -Xlinker "$developer/usr/lib")
fi
swift test "${flags[@]}" "$@"
