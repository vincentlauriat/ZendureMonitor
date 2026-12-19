#!/bin/zsh
# Isolated copy: own bundle id, own data folder, no network to the battery.
set -e
S=${S:?set S to a scratch folder holding these files}
W=${W:?set W to a clean checkout of the repo}
P=$S/preview
mkdir -p $P
rsync -a --delete --exclude .git --exclude .claude --exclude release --exclude '*.xcodeproj' $W/ $P/
cp $S/Demo.swift $P/Sources/ZendureMonitorApp+Preview.swift
python3 -I - $P <<'P'
import sys,re,pathlib
p=pathlib.Path(sys.argv[1])
for f in (p/'Sources').rglob('*.swift'):
    s=f.read_text(); t=s.replace('"ZendureMonitor/','"ZendurePreview/').replace('@main\nstruct ZendureMonitorApp','struct ZendureMonitorApp')
    if 'Preview' not in f.name:
        t=re.sub(r'\bDate\(\)','Date.demoNow',t); t=t.replace('Date.now','Date.demoNow')
        t=re.sub(r'(Date = |\?\? |for: |timeIntervalSince\(|fetchedAt: |LoadedAt = |isToday \? )\.now\b(?!\()',r'\1.demoNow',t)
    t=t.replace('request.timeoutInterval = 30','request.timeoutInterval = 120')
    if 'Keychain' in f.name: t=t.replace('fr.lauriat.ZendureMonitor','fr.lauriat.ZendurePreview')
    if t!=s: f.write_text(t)
y=(p/'project.yml').read_text()
y=y.replace('      - target: ZendureWidget\n        embed: true\n','')
y=y.replace('PRODUCT_BUNDLE_IDENTIFIER: fr.lauriat.ZendureMonitor\n','PRODUCT_BUNDLE_IDENTIFIER: fr.lauriat.ZendurePreview\n')
y=y.replace('              - zendure-monitor\n','              - zendure-preview\n')
(p/'project.yml').write_text(y)
P
grep -rn 'applicationSupportDirectory' $P/Sources -A3 | grep ZendureMonitor/ && exit 1
cd $P; xcodegen generate >/dev/null
xcodebuild -project ZendureMonitor.xcodeproj -scheme ZendureMonitor -configuration Debug -derivedDataPath $S/ddp build CODE_SIGNING_ALLOWED=NO > $S/p.log 2>&1 || { grep error: $S/p.log | sort -u | head; exit 1; }
echo built
