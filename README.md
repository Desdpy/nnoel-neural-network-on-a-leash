# Nnoel - Neural network on a leash
A local-first AI assistant that works on CPU only systems, whose every action is tightly controlled and audited by you. Everything the AI does in the background will be visualized in the web UI.

> **Working on this repo?** Read [`AGENTS.md`](./AGENTS.md) first — it is the
> canonical record of architecture, design decisions, gotchas and the
> performance benchmarking method, and it is kept up to date as the work
> happens. Parts of this README have fallen out of date (notably the stack
> section: the LLM is an external llama.cpp server, not `llama-cpp-python`,
> and the shipped model is Gemma 4 12B, not E2B), so do not treat this file as
> authoritative for design decisions.

## Goals:
- Similar goal as OpenClaw but less hands-off and more controlled active co-sessions with user. Doesn't take over full tasks but helps getting through them quicker
- Helping with e-mails, messages, appointments etc.
- Every single step executed by the AI will be visible on the UI
- Local first
- **CPU first,** make it well usable with smaller models (2B) on less powerful PCs/servers that don't have a GPU
- Full static (not with prompting) permission system separate of LLM for all steps/commands/interactions with outside systems 
- Retry current message/command (conversation branches)
- Being able to manually edit suggested commands/step by the LLM
- Less functions will go through the LLM and will be separately and statically implemented
- Every function like e-mail, appointment etc. management will be provided in enableable/disableable modules enabling easier implementation of custom plugins
- RAG for longterm memory
- STT & TTS first, an assistant that you can speak with
- instead of connecting it to other messenger apps this will have a separate web ui to make everything graphically possible
- Uses MCP internally

## Features that are **NOT** in scope:
- **Be a coding agent** - I doubt that it is possible to do this with 2b LLM models and there is already a great coding agent out there called [SmallCode](https://github.com/Doorman11991/smallcode) which was build with small models (>8b) in mind
- **Create skills on her own** - The small LLM models are not smart enough to do this effectively and this would go against the idea of the project (overview over everything)
- **Adjust her behavior in any meaningful way on her own** - Same as above
- **Custom skills/plugins** - The small LLM models will be specifically finetuned to be able to do specified tasks in the program that work together with each other which makes it hard to add functions those models are not finetuned on, or the models have to be replaced with bigger ones or retrained for each specific plugin and replaced which is out of this scope

## Stack

### Frontend
- Typescript
- React
- Three.js
- Vite
- Plain CSS (hand-written; no CSS framework)

### Backend
- Python 3.11+
- llama-cpp-python
- FastAPI
- Parakeet
- Silero VAD
- Piper
- Gemma 4 E2B

## Setup

### 1. Configure

Requirements:
```bash
sudo zypper install gcc-c++ cmake
```

Copy the tracked config template and edit your copy — `config.toml` is
gitignored, so your personal settings stay out of the repo:

```bash
cp config.example.toml config.toml
```

`config.toml` is the only config file the app reads (no fallback). The compose
files bind-mount it into the container, so edits apply on
`docker compose restart` with no rebuild — so **create it before the first
`docker compose up`**. Docker auto-creates a missing bind-mount source as a
*directory*, and the image has a regular file at `/app/config.toml`, so the
container fails to start with a mount error. (`./start.sh` creates the file for
you; the image's baked-in default only applies when you run the image with no
mount at all.)

```toml
[server]
host = "0.0.0.0"
port = 5000

[llama]
# The LLM runs as a separate OpenAI-compatible server (see
# docker-compose.llama.yml), not inside this image.
url = "http://localhost:11434"
api_key = ""
model_name = "default"
```

### 2. Install backend

```bash
cd backend && python3 -m venv .venv
source .venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt
```

### 3. Install frontend

```bash
cd frontend && npm install
```

### 4. Build frontend

```bash
cd frontend && npm run build
```

### 5. Start

Two supported loops. **Without Docker** — builds the frontend, fetches the
voice models into `models/`, then runs the backend, which serves both the API
and `frontend/dist` on one port:

```bash
./startDev.sh
```

It needs `backend/.venv` to already exist (it prints the two commands to create
it if not). `npm run dev` on its own is not a working loop: `vite.config.ts`
sets no proxy, so `/config` 404s from :5173 and the globe renders empty.

**With Docker** — prebuilt image from ghcr.io. `./start.sh` checks Docker,
Compose and `config.toml`, then runs `docker compose up` against
`docker-compose.yml`:

```bash
./start.sh
```

To build the image from source instead of pulling it (same mounts, `build: .`):

```bash
docker compose -f docker-compose.dev.yml up --build
```

Open the web UI at `http://{host}:{port}` (see `config.toml`).

## Plugins

Nnoel ships with a plugin system so features like a weather lookup, notebook, or web search can be added as self-contained modules. A plugin is a single co-located folder under `plugins/<id>/` at the repo root, containing a `backend/` subpackage (the Python tool, custom endpoints, system-prompt guidance) and optionally a `frontend/` subfolder (the React panel + a default-exporting `index.ts` manifest). Adding a plugin never requires editing `backend/`, `frontend/src/`, or `config.toml`, and — with the prebuilt image — never requires rebuilding the image either: just drop the folder into `./plugins/` and `docker compose restart`.

The reference implementation is the time plugin at `plugins/time/` — the `get_local_time` tool, the autocomplete endpoint, the system-prompt rule + few-shot examples, and the Time panel UI all live in that one folder.

### Adding a new plugin

To add a feature called `weather`, create one co-located folder (the `<id>` must match the backend and frontend halves):

```
plugins/weather/
  backend/                # Python half (required for the tool)
    __init__.py
    plugin.py             # class WeatherPlugin(Plugin): ...
    tool.py               # SCHEMA + run()
  frontend/               # frontend half (optional — only if you want a GUI)
    index.tsx             # default-export FrontendPlugin
    WeatherPanel.tsx
```

The frontend entry point may be named `index.tsx` or `index.ts` — both are
globbed by the frontend registry and both are detected by the container
entrypoint.

#### Backend half

Implements the `Plugin` Protocol defined in `backend/plugins/protocol.py`:

```python
# plugins/weather/backend/plugin.py
from fastapi import APIRouter
from .tool import SCHEMA, run

router = APIRouter()
# (optional) @router.get("/forecast") ...

class WeatherPlugin:
    id = "weather"
    tools = [{"schema": SCHEMA, "run": run}]
    router = router
    system_prompt = "3. For any weather question, call the get_weather tool."
    frontend = {
        "panel_component": "weatherPanel",
        "panel_spec": {"id": "weather", "component": "weatherPanel",
                       "title": "Weather", "floating": {"width": 400, "height": 360}},
        "taskbar": {"id": "weather", "label": "Weather", "icon": "cloud",
                    "action": "launchWeather", "toolName": "get_weather"},
    }

plugin = WeatherPlugin()
```

The backend registry (`backend/plugins/registry.py`) walks `plugins/<id>/backend/` at server startup, imports each as `nnoel_plugins.<id>.backend.plugin` (via a synthetic parent module), and aggregates them into `TOOLS`, `HANDLERS`, `execute()`, `routers`, `system_prompt_fragments`, and `frontend_manifests`. A broken plugin is logged and skipped — the server still boots.

The `backend/` subfolder of a plugin **must be a regular Python package** (have its own `__init__.py`) so the relative import `from .tool import …` works inside `plugin.py`.

#### Frontend half (optional)

Exports a `FrontendPlugin` (type in `frontend/src/plugins/types.ts`):

```ts
// plugins/weather/frontend/index.ts
import type { FrontendPlugin } from "../../types";
import { WeatherPanel } from "./WeatherPanel";

export default {
    id: "weather",
    toolName: "get_weather",
    panelComponentId: "weatherPanel",
    component: WeatherPanel,
    toolToPanel: { id: "weather", component: "weatherPanel", title: "Weather",
                   floating: { width: 400, height: 360 },
                   params: (args, result, extra) => ({ city: args.city, text: result }),
                   instanceTitle: (args) => `Weather in ${args.city}` },
    taskbar: { id: "weather", label: "Weather", icon: "cloud",
               action: "launchWeather", toolName: "get_weather" },
} satisfies FrontendPlugin;
```

**Why `../../types`?** The frontend registry's Vite glob walks up to the repo root and resolves `plugins/*/frontend/index.ts` directly — no copy step is needed. The relative `../../types` resolves correctly from the plugin's source location (`plugins/<id>/frontend/`), and the `@` alias in `vite.config.ts` is an absolute path so `@/lib/logger`, `@/components/ui/...`, and `@/plugins/types` all resolve to files under `frontend/src/` regardless of where the plugin lives on disk.

The frontend registry (`frontend/src/plugins/registry.ts`) uses Vite's `import.meta.glob("../../../plugins/*/frontend/index.{ts,tsx}", { eager: true })` to pick up every plugin's entry point at build time and produces `pluginComponents` (merged into the 3D menu's `components` prop), `pluginToolToPanel` (LLM-tool-name → `ToolPanelSpec`), and `pluginTaskbarEntries` (rendered by the menu satellites).

Supported taskbar icons (by name): `clock`, `cloud`, `search`, `notebook`, `note`, `globe`. Add more by extending the `iconRegistry` in `frontend/src/components/TaskBar.tsx`.

#### Variants

- **Backend-only plugin** (no GUI): drop just `plugins/<id>/backend/` and omit the frontend half. The LLM gets the tool and system-prompt guidance; no panel, no taskbar shortcut.
- **Frontend-only plugin** (rare): drop just `plugins/<id>/frontend/` and omit the backend half. The UI shows a panel/shortcut for a tool that shouldn't exist without a backend, so this is uncommon.

#### Activate

**With the prebuilt image (`docker-compose.yml`)**: drop the folder into `./plugins/`, restart the container, refresh the browser. The `./plugins:/app/plugins` mount makes the host folder visible at the path the Vite glob expects, the entrypoint detects the mounted frontend plugins and rebuilds the bundle (~3 s when a frontend plugin is present, zero overhead otherwise), then the backend's Python registry picks up the backend half on import. **No `docker build` needed.**

```bash
mkdir -p plugins/weather/{backend,frontend}
# ... create the files ...
docker compose restart nnoel
# browser refresh → "Weather" in the menu
```

> **Important — `up` alone will not rebuild.** The rebuild happens in the
> container entrypoint, so it only runs when the container *starts*. If the
> container is already running, `docker compose up` is a no-op for it and your
> new plugin is silently ignored. After changing anything under `./plugins/`,
> force a fresh container:
>
> ```bash
> docker compose up -d --force-recreate nnoel   # or: docker compose restart nnoel
> ```
>
> Verify it took effect:
>
> ```bash
> docker compose logs nnoel | grep -i "frontend plugins"
> # [entrypoint] User frontend plugins detected, rebuilding bundle...
> ```

**With the from-source image (`docker-compose.dev.yml`)**: identical at runtime. Note that `--build` does *not* bake plugins into the image either — `.dockerignore` strips `plugins/` from the build context on purpose, so even a from-source build gets them through the `./plugins` mount.

**Local dev (no Docker)**: `./startDev.sh` does the build and the run in one step — the Vite glob picks plugins up directly from `plugins/`, no sync needed.

```bash
cd frontend && npm run build
cd .. && python3 backend/server.py
```

### Discovery mechanism (summary)

- **Backend**: `backend/plugins/registry.py` walks `plugins/<id>/backend/plugin.py` at server startup, imports each as `nnoel_plugins.<id>.backend.plugin` via a synthetic parent module, and aggregates.
- **Frontend**: `frontend/src/plugins/registry.ts` uses Vite's `import.meta.glob("../../../plugins/*/frontend/index.{ts,tsx}")` to pick up every plugin's entry point at build time. The same glob works in dev (`vite dev`), via `./startDev.sh`, and in the container — in Docker the `./plugins:/app/plugins` volume mount makes the host's plugin dir visible at the path the glob expects.

### URL namespace

Custom plugin endpoints are mounted at `/plugins/<id>/...`. The time plugin's autocomplete endpoint is `GET /plugins/time/timezones/locations` (it was `GET /tools/timezones/locations` before the plugin system was introduced). The generic `POST /tools/{name}` direct-invocation endpoint is unchanged.

### Docker (the barebones runtime-rebuild image)

The prebuilt image is **barebones** — zero plugins baked in. It ships the Python backend, Node.js 22, the frontend source, and the Vite `node_modules` so the entrypoint can rebuild the bundle at container start. The user's `plugins/` is mounted as a single volume; the entrypoint normalises it and optionally rebuilds.

**No `docker build`, no `npm run build` on the host.** Just drop plugin folders and restart.

Because the rebuild compiles the *plugin* sources inside the container, the image's `frontend/node_modules` must contain every dependency the plugin half imports, and its `frontend/src/plugins/*` must match the plugin API the folder expects. Adding a runtime dependency to `frontend/package.json` therefore requires a **new image** — a plugin that imports a package the image doesn't ship will fail the in-container `npm run build`, and with `set -eu` in the entrypoint that surfaces as a container that exits at startup (check `docker compose logs nnoel`).

#### Install + first run (no clone needed)

```bash
mkdir nnoel && cd nnoel
curl -O https://raw.githubusercontent.com/desdpy/nnoel-neural-network-on-a-leash/main/docker-compose.yml
mkdir -p plugins      # empty = zero plugins; the image runs as a plain chatbot
docker compose up -d
# open http://localhost:5000
```

**First plugin (no clone, using the README template):** see "Activate" above — drop a `plugins/hello/{backend,frontend}/` pair, `docker compose restart nnoel`, refresh.

**First plugin (with the repo's reference):** clone the repo and `cp -r plugins/time plugins/time_yours` (or just leave `plugins/time/` as-is), then `docker compose restart nnoel` — the time plugin will be mounted and live.

#### Updating the image

```bash
docker compose pull && docker compose up -d
```

Your `plugins/` (host-mounted), `data/` (chat history), and `models` (named volume) all persist across image updates.

#### Verifying a plugin is live

```bash
docker compose exec nnoel python -c "import plugins; print(plugins.TOOLS)"
curl -s http://localhost:5000/config | python -m json.tool
docker compose logs nnoel | grep -i plugin   # look for "Loaded N plugin(s): ..."
```

A broken plugin is logged and skipped — the container still boots. Look for `Plugin 'foo' failed to import; skipping` in the logs.

## References
- Inspired by [OpenClaw](https://github.com/openclaw/openclaw)
