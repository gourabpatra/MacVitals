#!/bin/bash
# Builds MacVitals, checks its readings, then installs it in Applications and opens it.
# If the build or the check fails, a copy that is already installed is left alone.
# Everything printed is also saved in build-log.txt.
set -euo pipefail
cd "$(dirname "$0")"
if ! xcode-select -p >/dev/null 2>&1; then
  echo "MacVitals needs Apple's Command Line Tools. Run this, then try again: xcode-select --install"
  exit 1
fi
{
  bash build.sh
  dist/MacVitals.app/Contents/MacOS/MacVitals --self-check
  app=/Applications/MacVitals.app
  osascript -e 'quit app "MacVitals"' || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x MacVitals >/dev/null || break; sleep 0.5; done
  rm -rf "$app"
  ditto dist/MacVitals.app "$app"
  open "$app"
  echo "INSTALLED $(defaults read "$app/Contents/Info" CFBundleShortVersionString)"
} 2>&1 | tee build-log.txt
