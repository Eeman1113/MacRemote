#!/bin/zsh
# Launch with hooks, wait, then take N screenshots 2 s apart: tools/release-images/burst.sh <name> <wait> <n> [args...]
DEVICE=${DEVICE:-00008140-000625D83678801C}
DIR=${0:A:h}/captures
name=$1; wait=$2; n=$3; shift 3
xcrun devicectl device process launch --terminate-existing --device "$DEVICE" com.eeman1113.macremote -- "$@" >/dev/null || exit 1
sleep "$wait"
for i in $(seq 1 $n); do
  xcrun devicectl device capture screenshot --device "$DEVICE" --destination "$DIR/$name-$i.png" -q && echo "$DIR/$name-$i.png"
  sleep 2
done
