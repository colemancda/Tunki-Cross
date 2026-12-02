#!/bin/zsh
# Download a finished image-to-3d task as the source mesh for NAME.
# usage: Tools/fetch_mesh.sh NAME TASK_ID
R=${0:A:h:h}; N=$1; T=$2; D=$R/.build/source/$N; mkdir -p $D
meshy image-to-3d wait $T --timeout 900 --overwrite --format json --no-update-check >/dev/null 2>&1
meshy download --resource image-to-3d --task-id $T --model-format glb --output "$R/Assets/Source/$N.glb" --workspace "$R/Assets/Source" --overwrite --format json --no-update-check >/dev/null 2>&1
for v in primary left right back; do
  meshy download --resource image-to-3d --task-id $T --asset thumbnail.$v --output "$D/thumb_$v.png" --workspace "$D" --overwrite --format json --no-update-check >/dev/null 2>&1
done
meshy inspect faces --model "$R/Assets/Source/$N.glb" --max-faces 40000 --format json --no-update-check 2>/dev/null | python3 -c 'import json,sys;print("faces",json.load(sys.stdin)["result"]["face_count"])'
