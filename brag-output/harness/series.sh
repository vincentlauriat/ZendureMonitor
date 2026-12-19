#!/bin/zsh
S=${S:?set S to a scratch folder holding these files}; L=$1; O=$S/cap/$L; mkdir -p $O; c(){ echo "$1" >> $S/cmd; sleep $2; }
$S/run.sh $L; c panel 1; c window 1
for k in dark light; do c "look $k" 1; c "section now" 5; $S/shot.sh $O/now-$k.png; $S/shot.sh $O/panel-$k.png panel
 c "section projections" 5; $S/shot.sh $O/proj-$k.png; c "section measurements" 5; $S/shot.sh $O/meas-$k.png; c "section sun" 9; $S/shot.sh $O/sun-$k.png; done
c "look dark" 2
