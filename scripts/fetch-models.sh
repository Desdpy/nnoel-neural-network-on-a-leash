#!/usr/bin/env bash
# Fetch the voice models nnoel needs. This is the single source of truth for
# the model/lexicon URLs: ./startDev.sh calls it before exec'ing the backend,
# and you can also run it on its own — it is resumable (each download is
# skipped when its marker file exists) and never starts the server.
#
# The Docker image does NOT use this: it bakes the same models in with curl at
# build time (see Dockerfile), and a named volume then copies them on first
# ``docker compose up``. Keep the two lists in step if a model ever changes.
set -e
MODEL_DIR="models"

download_if_missing() {
    url="$1"; path="$2"
    [ -z "$url" ] || [ -z "$path" ] && return
    if [ ! -f "$path" ]; then
        echo "==> Downloading $path ..."
        mkdir -p "$(dirname "$path")"
        curl -#fL -o "$path" "$url"
    else
        echo "==> present: $path"
    fi
}

extract_if_missing() {
    url="$1"; target_dir="$2"; marker="$3"
    if [ -f "$marker" ]; then echo "==> present: $marker"; return; fi
    echo "==> Downloading + extracting $target_dir <- $url"
    mkdir -p "$target_dir"
    tmp="$(mktemp /tmp/nnoel-model-XXXXXX.tar.bz2)"
    if ! curl -#fL -o "$tmp" "$url"; then echo "FAILED: $url" >&2; rm -f "$tmp"; return 1; fi
    tar xf "$tmp" -C "$target_dir"
    rm -f "$tmp"
}

# TTS (Piper amy-medium)
extract_if_missing \
  "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-en_US-amy-medium.tar.bz2" \
  "$MODEL_DIR/tts" \
  "$MODEL_DIR/tts/vits-piper-en_US-amy-medium/en_US-amy-medium.onnx"

# Piper text lexicon. sherpa-onnx v2.x dropped the bundled espeak-ng
# phonemizer, so Piper models need this words->phonemes file to speak at all.
download_if_missing \
  "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/lexicon-en-us.txt" \
  "$MODEL_DIR/tts/lexicon-en-us.txt"

# STT (Silero VAD + Parakeet TDT 0.6B v3 int8)
download_if_missing \
  "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx" \
  "$MODEL_DIR/stt/silero_vad.onnx"
extract_if_missing \
  "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8.tar.bz2" \
  "$MODEL_DIR/stt" \
  "$MODEL_DIR/stt/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/encoder.int8.onnx"

# LID (Whisper-tiny int8)
extract_if_missing \
  "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.tar.bz2" \
  "$MODEL_DIR/lid" \
  "$MODEL_DIR/lid/sherpa-onnx-whisper-tiny/tiny-encoder.int8.onnx"

echo "ALL_MODELS_DONE"