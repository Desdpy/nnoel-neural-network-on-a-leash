#!/usr/bin/env bash
# Start Nnoel directly, without Docker: build the frontend, make sure the
# Python deps are importable, fetch the voice models, then exec the backend
# (which serves ``frontend/dist`` and the API on the same port). Run it from
# the repo root. It deliberately does *not* create the venv or pip install —
# see the guard below and AGENTS.md §4.9.
set -e

echo "==> Building frontend..."
# The Vite glob in ``frontend/src/plugins/registry.ts`` walks up to
# the repo root and globs ``plugins/*/frontend/index.{ts,tsx}``
# directly, so no copy/sync step is needed — the plugin source lives at
# the path the build expects.
#
# Those plugin sources sit outside the Vite project, so both ``tsc`` and
# Vite resolve their bare imports by walking up to a root
# ``node_modules`` — the symlink that ``npm install`` creates via the
# ``postinstall`` hook in frontend/package.json. That install is a hard
# prerequisite, so run it when missing; otherwise a fresh clone dies at
# ``npm run build`` with a missing-script error.
if [ ! -d frontend/node_modules ]; then
    echo "    frontend/node_modules missing — running npm install..."
    ( cd frontend && npm install )
fi
cd frontend && npm run build && cd ..

echo ""
echo "==> Starting..."

# Activate the venv if it exists, and fail fast when the deps are missing.
# Current distros are PEP 668 "externally managed", so a venv is a prerequisite
# rather than something to silently create here; without it the server dies a
# few lines later on ``import fastapi`` with a much less helpful message. Only
# fastapi/uvicorn are required — sherpa-onnx stays optional (AGENTS.md §4.9c).
VENV_DIR="backend/.venv"
if [ -d "$VENV_DIR" ]; then
    source "$VENV_DIR/bin/activate"
fi
if ! python3 -c "import fastapi, uvicorn" 2>/dev/null; then
    echo "Python deps missing. Create the venv once with:" >&2
    echo "    python3.12 -m venv $VENV_DIR" >&2
    echo "    $VENV_DIR/bin/pip install -r backend/requirements.txt" >&2
    echo "(3.12 or 3.13 — sherpa-onnx ships no cp314 wheel)" >&2
    exit 1
fi

# Voice models (TTS + its Piper lexicon, STT + Silero VAD, spoken-language ID)
# are fetched by one script so the URL list exists in exactly one place, and it
# is idempotent: every download is skipped when its marker file is present.
# Do not inline the list here again — when it was duplicated across both
# scripts, the Piper lexicon was added to one and not the other, which made
# TTS silently produce no audio on this path (AGENTS.md §4.10).
bash scripts/fetch-models.sh

# Run the FastAPI server
python3 backend/server.py
