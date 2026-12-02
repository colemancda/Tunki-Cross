#!/bin/zsh
# Build one game model from its source mesh.
# usage: Tools/build_asset.sh NAME [flat|voxel]
#   flat  (default) keeps the source geometry and bakes its texture to solid-color materials
#   voxel           resamples the source into voxels first (Tools/Config/voxel/NAME.json)
# Output: TunkiCross.swiftpm/Resources/Models/NAME.usdz, previews in .build/preview/
R=${0:A:h:h}; N=$1; MODE=${2:-flat}
BLENDER=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
SRC=$R/Assets/Source/$N.glb
OUT=$R/TunkiCross.swiftpm/Resources/Models/$N.usdz
P=$R/.build/preview; mkdir -p $P
if [[ $MODE == voxel ]]; then
  $BLENDER -b --factory-startup --python $R/Tools/voxelize.py -- $SRC $OUT $R/Tools/Config/voxel/$N.json $P/$N.png $P/$N.json
else
  $BLENDER -b --factory-startup --python $R/Tools/facebake.py -- $SRC $OUT $R/Tools/Config/flat/$N.json $P/$N.json
fi 2>&1 | grep -E "REPORT|KMEANS|COLOR|Error|Traceback|File \"" | cut -c1-600
echo "usdz bytes: $(stat -f%z $OUT)"
[[ -x $R/.build/scnrender ]] || swiftc -O $R/Tools/scnrender.swift -o $R/.build/scnrender
for v in rest pose front; do $R/.build/scnrender $OUT $P/${N}_$v.png $v >/dev/null; done
echo "previews: $P/${N}_{rest,pose,front}.png"
