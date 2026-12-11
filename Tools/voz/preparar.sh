#!/bin/bash
# Prepara el motor de dictado del asistente de voz de Openbar (rama vanguardia; antes vivía en muster): descarga transcribe.cpp (el motor de Handy, MIT) fijado por versión y
# sha256, compila muster-voz.c contra él y lo deja con sus bibliotecas y licencias en el destino.
#
# Uso: Tools/voz/preparar.sh [destino]        por defecto ~/Library/Application Support/MusterNotch/motor
#      Tools/voz/preparar.sh --modelo [destino] además descarga Cohere Transcribe 2 nano Q8 si no está ni en MusterNotch ni en
#                                             la caché de Hugging Face que usa Handy
# Es idempotente: con la misma versión y el mismo muster-voz.c no descarga ni compila nada.
# Solo Apple silicon (el paquete es macos-arm64-metal).
set -euo pipefail
aqui="$(cd "$(dirname "$0")" && pwd)"
modelo=0
if [[ "${1:-}" == "--modelo" ]]; then modelo=1; shift; fi
soporte="$HOME/Library/Application Support/MusterNotch"
destino="${1:-$soporte/motor}"

VERSION=0.6.0
PAQUETE_SHA=fd0449374270bf29e38669dbb503d9ab646b0ee6f04a6fff208f2e76c41bde2a   # transcribe-native-0.6.0-macos-arm64-metal.tar.gz
CABECERA_SHA=0805c6208f32446bb9fea011861062c6557ca035c9d939146dd42b0c0a5b7312  # include/transcribe.h en v0.6.0
MODELO=cohere-transcribe-2.0-nano-Q8_0.gguf
MODELO_SHA=2afb16bce03e75f2c25aefc3dbc0eaba8734a98a6ddb3bba50147d6b6fcbcd89    # handy-computer/cohere-transcribe-2.0-nano-gguf, Apache-2.0

[[ "$(uname -m)" == arm64 ]] || { echo "preparar.sh: solo Apple silicon" >&2; exit 1; }
fuente_sha="$(shasum -a 256 "$aqui/muster-voz.c" | cut -d' ' -f1)"
sello="$VERSION $fuente_sha"
if [[ -x "$destino/muster-voz" && "$(cat "$destino/SELLO" 2>/dev/null)" == "$sello" ]]; then
  echo "muster-voz al día en $destino"
else
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  base="https://github.com/handy-computer/transcribe.cpp"
  curl -fsSL -o "$tmp/paquete.tar.gz" "$base/releases/download/v$VERSION/transcribe-native-$VERSION-macos-arm64-metal.tar.gz"
  echo "$PAQUETE_SHA  $tmp/paquete.tar.gz" | shasum -a 256 -c - >/dev/null
  curl -fsSL -o "$tmp/transcribe.h" "https://raw.githubusercontent.com/handy-computer/transcribe.cpp/v$VERSION/include/transcribe.h"
  echo "$CABECERA_SHA  $tmp/transcribe.h" | shasum -a 256 -c - >/dev/null
  mkdir "$tmp/x"
  tar -xzf "$tmp/paquete.tar.gz" -C "$tmp/x"
  nativo="$tmp/x/transcribe-native-macos-arm64-metal"
  # Se monta al lado y se cambia de golpe: un muster-voz vivo sigue con los ficheros viejos.
  nuevo="$destino.nuevo"
  rm -rf "$nuevo"
  mkdir -p "$nuevo/licencias"
  cp "$nativo"/*.dylib "$nuevo/"
  cp -R "$nativo/licenses/." "$nuevo/licencias/"
  clang -O2 -Wall -I "$tmp" "$aqui/muster-voz.c" -L "$nuevo" -ltranscribe -Wl,-rpath,@executable_path \
    -o "$nuevo/muster-voz"
  echo "$sello" > "$nuevo/SELLO"
  rm -rf "$destino.viejo"
  [[ -d "$destino" ]] && mv "$destino" "$destino.viejo"
  mv "$nuevo" "$destino"
  rm -rf "$destino.viejo"
  echo "muster-voz $VERSION listo en $destino"
fi

# El modelo: el de MusterNotch o el que ya descargó Handy (solo se lee).
cache="${HF_HOME:-$HOME/.cache/huggingface}/hub/models--handy-computer--cohere-transcribe-2.0-nano-gguf/snapshots"
encontrado="$(ls "$soporte/modelos/$MODELO" "$cache"/*/"$MODELO" 2>/dev/null | head -1 || true)"
if [[ -n "$encontrado" ]]; then
  echo "modelo: $encontrado"
elif (( modelo )); then
  mkdir -p "$soporte/modelos"
  curl -fsSL -o "$soporte/modelos/$MODELO.part" \
    "https://huggingface.co/handy-computer/cohere-transcribe-2.0-nano-gguf/resolve/main/$MODELO"
  echo "$MODELO_SHA  $soporte/modelos/$MODELO.part" | shasum -a 256 -c - >/dev/null
  mv "$soporte/modelos/$MODELO.part" "$soporte/modelos/$MODELO"
  echo "modelo: $soporte/modelos/$MODELO"
else
  echo "aviso: sin $MODELO; el asistente de voz no podrá dictar. Para bajarlo: Tools/voz/preparar.sh --modelo" >&2
fi
