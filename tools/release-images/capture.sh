#!/bin/zsh
# Launches the Debug MacRemote app on the iPhone with screenshot hooks and captures the screen.
#
#   tools/release-images/capture.sh <name> <wait-seconds> [app launch args...]
#
# Writes tools/release-images/captures/<name>.png (real 1179x2556 device screenshot).
# Hooks (Debug builds only): -ScreenshotTab window|trackpad, -WindowDisplay <id>, -WindowZoom 3,
# -WindowZoomCenter 0.3,0.4, -windowShowsStats YES, -WindowLandscape YES, -WindowFullScreen YES,
# -WindowMode control, -TrackpadShowsScreen YES.
set -e
DEVICE=${DEVICE:-00008140-000625D83678801C}
DIR=${0:A:h}/captures
mkdir -p "$DIR"
name=$1; wait=$2; shift 2
xcrun devicectl device process launch --terminate-existing --device "$DEVICE" com.eeman1113.macremote -- "$@" >/dev/null
sleep "$wait"
xcrun devicectl device capture screenshot --device "$DEVICE" --destination "$DIR/$name.png" -q
echo "$DIR/$name.png"
