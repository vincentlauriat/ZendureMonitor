#!/bin/zsh
# run.sh <lang>
S=${S:?set S to a scratch folder holding these files}; L=${1:-fr}; R=fr_FR; [ $L = en ] && R=en_GB
[ -f $S/pid ] && kill $(cat $S/pid) 2>/dev/null; : > $S/cmd
PREVIEW_CMD=$S/cmd DEMO_CLOUDS=$S/clouds.json DEMO_HOUR=${DEMO_HOUR:-11.17} nohup $S/ddp/Build/Products/Debug/ZendureMonitor.app/Contents/MacOS/ZendureMonitor -AppleLanguages "($L)" -AppleLocale $R -NSQuitAlwaysKeepsWindows NO > $S/out.log 2>&1 &
echo $! > $S/pid; sleep 9; for c in "size 1040 720" "look dark" window info; do echo $c >> $S/cmd; done; sleep 1.5; tail -5 $S/out.log
