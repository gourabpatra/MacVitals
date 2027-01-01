#!/bin/bash
# Builds MacVitals, checks its readings, then replaces the copy in Applications and opens it.
# If the build or the check fails, the installed app is left alone. Everything printed is also saved in build-log.txt.
set -euo pipefail
cd "$(dirname "$0")"
{
  bash build.sh
  dist/MacVitals.app/Contents/MacOS/MacVitals --self-check
  # A picture of every page, for checking the design. Never stops the install.
  dist/MacVitals.app/Contents/MacOS/MacVitals --snapshot "$PWD/dist/pages" || echo "No page pictures"
  app=/Applications/MacVitals.app
  osascript -e 'quit app "MacVitals"' || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x MacVitals >/dev/null || break; sleep 0.5; done
  if [ -d "$app" ]; then
    mkdir -p backup-1.0
    if [ -e backup-1.0/MacVitals.app ]; then rm -rf "$app"; else mv "$app" backup-1.0/; fi
  fi
  ditto dist/MacVitals.app "$app"
  open "$app"
  echo "INSTALLED $(defaults read "$app/Contents/Info" CFBundleShortVersionString)"
} 2>&1 | tee build-log.txt
