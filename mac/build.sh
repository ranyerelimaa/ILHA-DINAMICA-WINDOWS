#!/bin/bash
# Compila o notchbad (ex-Claudinho) para Mac e monta o notchbad.app em mac/dist/.
#   ./build.sh             -> só compila
#   ./build.sh --instalar  -> compila, copia para /Aplicativos e abre
# Precisa das Ferramentas de Linha de Comando do Xcode (xcode-select --install).
# Universal (Apple Silicon + Intel, precisa do Xcode completo): ARCHS="arm64 x86_64" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

ARCHS="${ARCHS:-$(uname -m)}"
ARCH_FLAGS=()
for a in $ARCHS; do ARCH_FLAGS+=(--arch "$a"); done

echo "==> Compilando ($ARCHS)..."
swift build -c release "${ARCH_FLAGS[@]}"
BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

APP="dist/notchbad.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Claudinho" "$APP/Contents/MacOS/Claudinho"
cp Info.plist "$APP/Contents/Info.plist"
# carimbo da versão (data e hora da compilação): aparece no menu, para saber se o app novo está rodando
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(date +%Y.%m.%d.%H%M)" "$APP/Contents/Info.plist" || true

echo "==> Gerando o ícone..."
TMP="$(mktemp -d)"
if "$APP/Contents/MacOS/Claudinho" --gerar-icone "$TMP/icon.png" && [ -f "$TMP/icon.png" ]; then
    ICONSET="$TMP/AppIcon.iconset"; mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z $s $s "$TMP/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        d=$((s * 2)); sips -z $d $d "$TMP/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" || echo "(sem ícone, tudo bem)"
fi
rm -rf "$TMP"

echo "==> Assinando (assinatura local, ad-hoc)..."
codesign --force --deep --sign - "$APP"

echo "Pronto: $(pwd)/$APP"

if [ "${1:-}" = "--instalar" ]; then
    # fecha o Claudinho que estiver aberto e espera ele sair de verdade (senão o novo não abre)
    pkill -x Claudinho 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Claudinho >/dev/null || break; sleep 0.5; done
    pkill -9 -x Claudinho 2>/dev/null || true
    rm -rf "/Applications/notchbad.app" "/Applications/Claudinho.app"   # o app antigo (antes de virar notchbad)
    cp -R "$APP" /Applications/
    xattr -dr com.apple.quarantine /Applications/notchbad.app 2>/dev/null || true
    open /Applications/notchbad.app
    echo "Instalado em /Applications/notchbad.app e aberto (versão $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' /Applications/notchbad.app/Contents/Info.plist))."
fi
