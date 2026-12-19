#!/bin/zsh
# shot.sh <file> [panel]
S=${S:?set S to a scratch folder holding these files}
if [ "$2" = panel ]; then w=$(grep "^window .*Panel" $S/out.log | tail -1 | awk '{print $2}'); else w=$(grep "^window " $S/out.log | grep -v Panel | tail -1 | awk '{print $2}'); fi
mkdir -p $(dirname $1); screencapture -x -o -l $w $1 && sips -g pixelWidth -g pixelHeight $1 | tail -2 | tr '\n' ' '; echo $1
