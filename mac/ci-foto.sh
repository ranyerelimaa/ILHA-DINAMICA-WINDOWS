#!/bin/bash
# Usado só no GitHub Actions: abre o app em modo demonstração, fotografa o topo da tela
# e publica a foto (JPEG em base64, em pedaços) como anotações do job.
NAME="$1"; ENVS="$2"
APP=dist/Claudinho.app/Contents/MacOS/Claudinho
env $ENVS "$APP" & PID=$!
sleep 6
W=$(osascript -e 'tell application "Finder" to get item 3 of (get bounds of window of desktop)' 2>/dev/null)
echo "largura da tela: $W"
screencapture -x -R$(( ${W:-1920} / 2 - 380 )),0,760,330 "foto-$NAME.png" || true
kill $PID 2>/dev/null; sleep 1
[ -f "foto-$NAME.png" ] || { echo "sem foto"; exit 0; }
sips -s format jpeg -s formatOptions 45 "foto-$NAME.png" --out "foto-$NAME.jpg" >/dev/null
ls -la "foto-$NAME.jpg"
base64 -i "foto-$NAME.jpg" | tr -d '\n' > b64.txt
split -b 4000 b64.txt part-
n=0
for p in part-*; do n=$((n+1)); [ $n -le 10 ] && echo "::notice title=foto-$NAME-$n::$(cat "$p")"; done
rm -f part-* b64.txt
