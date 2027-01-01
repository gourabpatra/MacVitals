#!/bin/bash
# Double-click in Finder to build and install the latest MacVitals.
cd "$(dirname "$0")"
if bash install.sh; then echo; echo "Done. MacVitals is installed and open. You can close this window."
else echo; echo "It didn't finish. The details are in build-log.txt, and Claude can read them."; fi
