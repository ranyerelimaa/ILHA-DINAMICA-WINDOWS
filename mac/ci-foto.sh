#!/bin/bash
# Usado só no GitHub Actions: abre o app em modo demonstração, fotografa o topo da tela
# e publica a foto (JPEG em base64, em pedaços) como anotações do job.
NAME="$1"; ENVS="$2"; MODO="${3:-ilha}"   # ilha = topo da tela; janela = janela de Ajustes no centro
APP=dist/Claudinho.app/Contents/MacOS/Claudinho
[ -z "${SETA:-}" ] && "$APP" --seta-no-topo 600   # seta longe da ilha, a não ser que o teste peça
env $ENVS "$APP" & PID=$!
sleep 6
if [ -n "${SETA:-}" ]; then "$APP" --seta-no-topo "$SETA"; sleep 2; fi
W=$(osascript -e 'tell application "Finder" to get item 3 of (get bounds of window of desktop)' 2>/dev/null)
H=$(osascript -e 'tell application "Finder" to get item 4 of (get bounds of window of desktop)' 2>/dev/null)
echo "tela: ${W}x${H}"
if [ "$MODO" = "janela" ]; then
  screencapture -x -R$(( ${W:-1920} / 2 - 420 )),$(( ${H:-1080} / 2 - 330 )),840,660 "foto-$NAME.png" || true
  sips -Z 620 "foto-$NAME.png" >/dev/null 2>&1
else
  screencapture -x -R$(( ${W:-1920} / 2 - 400 )),0,800,${4:-330} "foto-$NAME.png" || true
fi
kill $PID 2>/dev/null; sleep 1
[ -f "foto-$NAME.png" ] || { echo "sem foto"; exit 0; }
sips -s format jpeg -s formatOptions ${Q:-45} "foto-$NAME.png" --out "foto-$NAME.jpg" >/dev/null
ls -la "foto-$NAME.jpg"
base64 -i "foto-$NAME.jpg" | tr -d '\n' > b64.txt
split -b 4000 b64.txt part-
n=0
for p in part-*; do n=$((n+1)); [ $n -le 10 ] && echo "::notice title=foto-$NAME-$n::$(cat "$p")"; done
rm -f part-* b64.txt
