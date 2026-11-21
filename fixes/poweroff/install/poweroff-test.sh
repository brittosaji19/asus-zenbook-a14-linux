#!/bin/sh
# One-shot test for THIS boot only (not loaded at the next boot):
# power off with PSCI SYSTEM_OFF directly instead of UEFI ResetSystem.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/common.sh"
install_module
echo "Now shut down normally (KDE menu > Shut Down) with the charger PLUGGED IN."
