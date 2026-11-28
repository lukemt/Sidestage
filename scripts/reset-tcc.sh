#!/bin/zsh
# Recovery: clears the Accessibility grant so macOS asks again on next launch.
# Use when the toggle in System Settings shows ON but the app reports untrusted.
set -euo pipefail
tccutil reset Accessibility local.sidestage.app
