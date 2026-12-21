#!/bin/zsh
D=fr.lauriat.ZendurePreview; defaults delete $D 2>/dev/null
rm -rf "$HOME/Library/Application Support/ZendurePreview/energy"
python3 -I - <<'P'
import subprocess,plistlib,tempfile,os
o=dict(connectionMode="local",deviceHosts=["solarflow.local"],ctHost="smart-ct.local",historyServer="",sunLatitude=42.6886,sunLongitude=2.87,kwhPrice=0.2,
 sunArrays='[{"id":"44A3CA99-10C5-4E15-B1F9-A53BF5951C00","tilt":25,"azimuth":180,"peakWatts":3000,"name":"","placement":{"latitude":42.6886,"longitude":2.87,"height":6}}]',sunroadHouseLat=42.6886,sunroadHouseLon=2.87,sunroadShowSidebar=True,energyStoreVersion=1,panelShowBattery=True)
t=tempfile.mktemp(suffix=".plist"); open(t,"wb").write(plistlib.dumps(o)); subprocess.run(["defaults","import","fr.lauriat.ZendurePreview",t],check=True); os.remove(t)
P
