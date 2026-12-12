#!/bin/bash
# Compila o Claudinho para Mac e monta o Claudinho.app em mac/dist/.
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

APP="dist/Claudinho.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Claudinho" "$APP/Contents/MacOS/Claudinho"
cp Info.plist "$APP/Contents/Info.plist"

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
    pkill -x Claudinho 2>/dev/null || true
    rm -rf "/Applications/Claudinho.app"
    cp -R "$APP" /Applications/
    xattr -dr com.apple.quarantine /Applications/Claudinho.app 2>/dev/null || true
    open /Applications/Claudinho.app
    echo "Instalado em /Applications/Claudinho.app e aberto."
fi
