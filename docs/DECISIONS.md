# Decision log

**Append-only. Newest first.** This file exists because `AGENTS.md` must
stay small enough that a session actually reads it — see
[`AGENTS.md` §7](../AGENTS.md#7-decision-log).

- `AGENTS.md` = **current state**. Facts about the code as it is. Edited in
  place, therefore naturally bounded.
- This file = **history**. One entry per decision or rejection. Only grows.

**When you finish a session that produced a decision, add an entry here.**
Do not add it to `AGENTS.md` §7 — that section is a pointer to this file.
Use the template in `AGENTS.md` §0.2, and prefer a measured number over an
adjective. If a measurement wasn't possible, say so rather than implying one.

---

## 2026-12-14 — `start.sh` is not a standalone installer, and the default `llama.url` cannot work inside the container

**Context:** The user asked whether a fresh host can just download and run
`start.sh`. Tested it directly, and testing surfaced a live bug in the
`services` deployment.
**Measured (this box, Docker 29.8.1 / Compose v5.5.1 on the remote):**
- `start.sh` alone in an empty directory dies at the config guard:
  `cp: cannot stat 'config.example.toml': No such file or directory`, exit 1
  (`set -e`). It is a *repo* script, not an installer.
- With `config.example.toml` but no `docker-compose.yml`, the guard passes and
  compose fails with `no configuration file provided: not found`. So the real
  install unit is the repo checkout — `start.sh` adds only pre-flight.
- The published image is **anonymously pullable**: a tokenless
  `GET /token?scope=repository:desdpy/nnoel-neural-network-on-a-leash:pull` +
  `GET …/manifests/latest` → **HTTP 200** (and `/v2/` without auth → 401, as
  expected). No registry login is needed on a fresh host.
- `config.toml` ships `llama.url = "http://localhost:11434"`, and neither
  compose file sets `network_mode`, `extra_hosts` or `host.docker.internal`.
  On the default bridge network that URL is the **container's own loopback**.
  On `services` this is not hypothetical: inside `nnoel-nnoel-1`,
  `httpx.get("http://localhost:11434/v1/models")` →
  **`ConnectError: [Errno 111] Connection refused`**, while
  `http://llm:8080/v1/models` → **200** with the Gemma model listed
  (`nnoel-llm-1` is on the same `nnoel_default` network with the network alias
  `llm`, container port 8080, published as `0.0.0.0:11434`). `172.17.0.1:11434`
  (bridge gateway → host publish) is reachable too. So chat on that deployment
  is misconfigured; 24 h of logs contain zero connect errors only because
  nothing has hit `/chat` from it.
- **`GET /ping` cannot detect any of this.** It returns 200 on `services`
  despite the refused LLM, because it only calls `get_llm()`, which constructs
  an `httpx.Client(base_url=…)` — no socket is opened until a request is made.
  Its `except (RuntimeError, OSError, ValueError) → 503` path and its docstring
  ("503 if the LLM model isn't loaded yet") are leftovers from the in-process
  `llama-cpp-python` era (§2).
**Decision:** Docs corrected only — new §4 gotcha (12) covering the container
loopback rule and the useless `/ping`, and §3's endpoint table no longer claims
`/ping` reports LLM health. The `services` `config.toml` was **not** touched:
pointing it at `http://llm:8080` (or adding
`extra_hosts: ["host.docker.internal:host-gateway"]` to the compose files, or
making `/ping` actually `GET /v1/models`) each change runtime behaviour or a
published interface, so they are the owner's call.
**Measured (cost):** not a perf claim. Documentation + one config file; no code
paths altered. `node scripts/check-agents.mjs` → 20 passed, 0 skipped,
0 failed.
**Supersedes:** / none — but it invalidates the "`/ping` is a health check"
assumption any future debugging may lean on.

---

## 2026-12-14 — Entrypoint audit: one launcher per execution mode, one URL list

**Context:** The repo has ~7 ways to start things (`docker-compose.yml`,
`docker-compose.dev.yml`, `docker-compose.llama.yml`, `start.sh`,
`startDev.sh`, `backend/entrypoint.sh`, `npm --prefix frontend run dev/build`,
plus bare `python3 backend/server.py`). The user asked what each is for and
whether they still make sense. Audited all of them against the scripts.
**Findings (what each is actually for):**
- `docker-compose.yml` (prebuilt `ghcr.io` image) and `docker-compose.dev.yml`
  differ by **exactly two lines** — the header comment and `image:` vs
  `build: .` — everything else (ports, the four mounts, restart policy) is
  duplicated verbatim.
- `start.sh` = pre-flight (docker installed / daemon reachable / Compose v2 /
  `config.toml` is a file) + `docker compose up`, which resolves
  `docker-compose.yml` by default. So the *prebuilt* path is scripted and the
  *build-from-source* path is not.
- `startDev.sh` = no-Docker loop: `npm install` if needed → `npm run build` →
  activate `backend/.venv` if present → download voice models → exec
  `backend/server.py` (which serves `frontend/dist` itself).
- `backend/entrypoint.sh` = container-only: config-file check, rebuild the
  bundle **only if** frontend plugins are mounted, exec the server.
- `scripts/fetch-models.sh` was written as a standalone copy of `startDev.sh`'s
  download block.
- `npm run dev` is a trap, not an entrypoint: `vite.config.ts` sets only
  `server.host`, so `/config` 404s from :5173 (§2).
- `docker-compose.llama.yml` is a host-specific GPU example that contradicts the
  CPU-first target (§4.7).
**Decision:** Keep one launcher per execution mode (`start.sh` for Docker,
`startDev.sh` for no-Docker, `entrypoint.sh` inside the image) — that split is
sound. Fix what had drifted:
1. `startDev.sh` now **calls `scripts/fetch-models.sh`** instead of repeating
   the URL list. This was a live bug, not cosmetics: the copy in `startDev.sh`
   never gained the Piper lexicon when sherpa-onnx v2 made it mandatory, so the
   no-Docker loop reproduced the silent-TTS failure (§4.10) on every fresh box.
   `startDev.sh` went 107 → 56 lines and the lexicon is now fetched on both
   paths.
2. `startDev.sh` now fails with the exact two commands when
   `import fastapi, uvicorn` fails, instead of dying mid-boot. It still does not
   create the venv: on PEP 668 hosts that is the user's choice of interpreter,
   and §4.9 fixes which versions work.
3. `.dockerignore` listed `docker-compose.prod.yml`, a file that does not exist,
   and missed the two that do → replaced with `docker-compose*.yml` plus both
   launchers.
4. `README.md` prescribed three commands that cannot work: `./startProd.sh` (no
   such file), `docker compose -f docker-compose.prod.yml up --build` (no such
   file), and "`cd backend && python server.py`" without a built `dist`. It also
   claimed `--build` can bake plugins into the image — `.dockerignore` strips
   `plugins/` on purpose, so it never can. Rewritten to the real commands.
**Measured:** Not a perf claim. `bash scripts/fetch-models.sh` is idempotent
(five `==> present:` lines, `ALL_MODELS_DONE`, no downloads). The new
dependency guard was extracted and run both ways: no venv → prints the two
commands, exit 1; in-repo with the venv activated → falls through silently.
`bash -n` clean on all three scripts; `node scripts/check-agents.mjs` → 20
passed, 0 skipped, 0 failed; frontend `build` (tsc) unaffected.
**Open (deliberately not done — each changes documented commands, so it needs
the owner's call):** collapse the two compose files into one plus a
`docker-compose.build.yml` override containing only `build: .`; let the
Dockerfile run `scripts/fetch-models.sh` instead of repeating the URLs in five
`RUN curl` layers; add `server.proxy` for `/api` and `/config` so `npm run dev`
becomes a real dev loop (and delete the §2 entry); move the llama GPU example
out of the top level.
**Supersedes:** the "mirroring startDev.sh" rationale in
`scripts/fetch-models.sh`'s header — the dependency now runs the other way.

---

## 2026-12-14 — what Docker creates on a fresh host, and why `config.toml` is the one that breaks

**Context:** The user asked whether `data/`, `plugins/` and the models have to
be created by hand before `docker compose up` on a new host. Verified
empirically on the `services` box (**Docker 29.8.1, Compose v5.5.1**, Debian,
no SELinux) with a throwaway compose file replicating the project's four
mounts, using the real project image and **no host path pre-created**.
**Findings:**
- Docker auto-creates **every missing bind-mount source as a root-owned
  directory** (`0755 root:root`). Nothing needs `mkdir` by hand.
- `./data` and `./plugins` are directories on both sides, so they mount fine and
  the app uses them immediately (`routes.py`'s and the registry's lazy `mkdir`
  become no-ops). Side effect: on the host those dirs are **root-owned**, and so
  is everything the container writes into `./data` (`chat.db`, icons) — reading
  or cleaning it from the host needs root.
- `models_data:/app/models` is a **named volume**: created automatically, and on
  first use Docker copies the image's baked model tree into it — that is why a
  fresh host already has Piper / Parakeet / Silero / Whisper. Anything added
  later (e.g. `lexicon-en-us.txt`) exists *only* in the volume and is lost on
  `docker compose down -v`.
- `./config.toml:/app/config.toml` is the one that breaks. The image has a
  **regular file** there (`COPY config.example.toml config.toml`), Docker
  creates the missing source as a **directory**, and the mount is rejected:
  `Error response from daemon: … error mounting "…/config.toml" to rootfs at
  "/app/config.toml": not a directory: Are you trying to mount a directory onto
  a file (or vice-versa)?` This is at container-create time, so
  `backend/entrypoint.sh`'s friendly `[entrypoint] ERROR: /app/config.toml is
  not a readable file` message is **never reached** — the user sees only the
  daemon error.
- Recovery trap: while the directory exists, `cp config.example.toml
  config.toml` copies *into* it (`config.toml/config.example.toml`) and the next
  `up` fails identically. `rmdir config.toml` succeeds without sudo even though
  the dir is root-owned (removal needs write on the *parent*, which the compose
  user owns), and it is safe precisely because `rmdir` refuses non-empty dirs.
**Decision:** `start.sh` now pre-flights this — if `config.toml` is a directory
it prints the exact recovery commands and exits 1; if it is absent it does the
`cp` for you, says so, and continues. `README.md`'s "the image bakes in
`config.example.toml` … so a fresh clone runs without this step" was corrected:
true for `docker run` with no mount, false for compose, which mounts
unconditionally.
**Measured:** all four mount states observed on a real daemon (host dir listing
before/after, `stat` inside the container, the raw mount error). The `start.sh`
guard was exercised against all three host states (missing / directory / file)
by extracting the block and running it in a temp dir. `node
scripts/check-agents.mjs` → 20 passed, 0 skipped, 0 failed.
**Supersedes:** none. Side observation, deliberately not changed: the `:Z` flag
on the *named* volume makes Compose v5 warn `mount of type \`volume\` should not
define \`bind\` option` on every run — harmless, and SELinux hosts may want the
relabel.

---

## 2026-12-14 — check-agents must not pin counts of gitignored, per-machine files

**Context:** After copying the `services` deployment's `config.toml` onto the
local box, `check-agents.mjs` failed with "website entries: AGENTS.md says 28,
config.toml has 29" and the matching `new_tab = true` count. The user objected:
the number of `[[websites.entries]]` (and icons) *will* change — it is a
personal, gitignored file. The same conversation then flagged the two remaining
`plugins/`-dependent checks, which were only passing-by-skip and existed solely
to police the bundled example plugin.
**Decision:** Delete every check whose subject is gitignored, per-machine
content: website-entry count, `new_tab = true` count, `data/icons` PNG count,
and the `nnoel-time-plugin` backend/frontend `id`-mismatch check. Re-scope the
`.tsx` count to **tracked `frontend/src` only** (6 files), so plugin panels
under gitignored `plugins/` no longer participate. Rewrite §3 to describe those
fields' *semantics* (`new_tab` true→`window.open`, false→iframe) with an
explicit "count not documented and is not checked — do not add one."
**Why:** `config.toml`, `data/icons/` and `plugins/` are gitignored and
per-machine. A freshness check that fails whenever a user edits their own
bookmarks, or that assumes one particular plugin is installed, is noise that
trains sessions to ignore the tool — the opposite of the checker's purpose. A
pinned number can only ever match one machine, so it was never a real
cross-machine invariant. What remains are tracked-file invariants
(requirements.txt, Dockerfile py pin, tsconfig strictness, §9 reverted-change
guards, the dispose-detaches guard, doc budgets), which is the actual contract.
(My earlier "skip when the config is a zero-entry template" was a band-aid that
still failed the moment a real, differently-sized config appeared.)
**Measured:** Not a perf claim. `node scripts/check-agents.mjs` → **20 passed,
0 skipped, 0 failed** (was 2 spurious fails + 2 permanent skips).
**Supersedes:** "check-agents: skip checks that read a personal gitignored
file" in full, and the website/icon/plugin count claims formerly in §3 and §11.6.

---

## 2026-12-14 — auto-create `plugins/` so local dev mirrors the Docker layout

**Context:** `data/` appears by itself on first run (`routes.py` does
`DB_DIR.mkdir(parents=True, exist_ok=True)` at import) and the Docker image
does `RUN mkdir -p /app/plugins`, but plain `python backend/server.py` created
neither `plugins/` nor anything to put a plugin in — dev and container had
different directory layouts, and a dev wanting to add a plugin had to `mkdir`
it by hand first.
**Decision:** `_setup_plugins_path()` in `backend/plugins/registry.py` now does
`_PLUGINS_DIR.mkdir(parents=True, exist_ok=True)` before discovery, wrapped in
`try/except OSError` (a read-only mount or bad `NNOEL_PLUGINS_DIR` logs a
warning and yields zero plugins instead of crashing the server).
**Why:** Parity between execution paths, per the user's "local dev state should
function similar to the docker execution so everything is accounted for." An
empty `plugins/` is not an error — discovery already reports "Loaded 0
plugin(s)". `mkdir(parents=True, exist_ok=True)` is idempotent, so the Docker
volume mount is unaffected.
**Measured:** Not a perf claim. With no `plugins/` present, importing and
calling `discover()` created `/…/plugins` and returned `[]`
("Loaded 0 plugin(s): (none)"); `git status` stays clean because `plugins/` is
gitignored.
**Supersedes:** / (complements the entry above: with `plugins/` always present,
checks that keyed their skip on its absence would have started failing — that
class of check was removed instead).

---

## 2026-12-14 — Piper TTS silently produced no audio under sherpa-onnx v2.x

**Context:** During a clean Track-B setup (`pip install -r
backend/requirements.txt`, unpinned → **sherpa-onnx 2.0.4**), the TTS engine
loaded fine but every `synthesize()` returned `None`. sherpa-onnx's C++ log:
`phoneme_codepoints is empty, no lexicon, and no frontend available`.
**Root cause:** sherpa-onnx v2.x **removed espeak-ng / piper-phonemize** from
the binary (PR #4055) and **deprecated `data_dir`, which is now ignored**.
`backend/tts.py` was written for v1.x, where `data_dir=…/espeak-ng-data` built
the phonemizer frontend. `requirements.txt` is intentionally unpinned, so a
fresh install got 2.0.4 and TTS broke — *silently at load time*, failing only
per-`generate()`. Same class of footgun §3 already flags (unpinned deps).
**Decision:** Migrate to the **lexicon** frontend (sherpa's recommended v2
path). Added `models/tts/lexicon-en-us.txt` (downloaded by
`scripts/fetch-models.sh`), a `[tts] lexicon` config key with default
`models/tts/lexicon-en-us.txt`, and `tts.py` now passes `lexicon=` instead of
`data_dir=` and **raises at load if the lexicon is missing** rather than
returning zero audio forever. Rejected: pinning `sherpa-onnx<2` (rolls the
whole stack back to a 2024 build and just defers the same breakage); and
`piper_phonemize` (adds a GPL dep for the very thing the lexicon covers
without it — §6.6 says avoid deps).
**Measured:** Not a perf claim. Standalone: `get_tts().synthesize("The quick
brown fox…")` → 62 719 samples @ 22 050 Hz = 2.84 s, peak 0.53. Full server
boot with voice enabled completes with no warnings. (Proper noun `nnoel` is
OOV in the lexicon and skipped — expected; unknown words are dropped, not
mispronounced.)
**Supersedes:** none. (Note: the `data/` + `models/` model dirs and the lexicon
are gitignored; `scripts/fetch-models.sh` is the new standalone fetcher that
mirrors `startDev.sh` without its blocking server exec.)

---

## 2026-12-14 — check-agents: skip checks that read a personal gitignored file

**Context:** Fresh-setup runs of `check-agents.mjs` failed on claims that can
only match the author's own machine: the §3 `.tsx` count (7 incl. the
gitignored bundled plugin) and the two §3 website-count claims (the author's
28-site personal `config.toml`). A fresh clone has neither, so a clean box
fails out of the box — the exact false positive the tool's own header says not
to create.
**Decision:** Skip rather than fail when the gitignored artifact isn't the
documented personal one: `.tsx` check skips when `plugins/` is absent; the two
website checks skip when `config.toml` has **zero** `[[websites.entries]]` (a
pristine `cp config.example.toml config.toml`). A config with *any* entries is
still compared, so real drift is still caught.
**Why:** Every sibling gitignore-dependent check (`data/icons`, plugin `id`
mismatch) already skips in this situation; these two were the inconsistent
outliers.
**Measured:** `node scripts/check-agents.mjs` now reports 19 passed, 5 skipped,
0 failed on a clean setup (was 2 spurious fails).
**Supersedes:** none.

---

## 2026-12-14 — check-agents: `.tsx` count check skips when `plugins/` is absent

**Context:** On a fresh clone (no gitignored `plugins/`) `check-agents.mjs`
reported `[FAIL] §3 frontend has exactly N .tsx files — AGENTS.md says 7, repo
has 6`. The count is `frontend/src` + `plugins`, and the 7th `.tsx` is the
bundled plugin, which is gitignored and absent in a clean checkout.
**Decision:** Make the check return `skipped` when `plugins/` does not exist,
matching the sibling gitignore-dependent checks (config.toml entries,
`data/icons` PNGs, plugin `id` mismatch), which already skip in this exact
situation. When `plugins/` is present the full documented count is still
verified.
**Why:** The check's own docstring says it should not fail on absent
gitignored artifacts. This one hard-requiring the gitignored plugin made a
pristine clone fail out of the box — a false positive that would train
sessions to ignore the tool.
**Measured:** Not applicable (tooling, not a perf claim). `node
scripts/check-agents.mjs` now reports 18 passed, 6 skipped, 0 failed.
**Supersedes:** none.

---

## 2026-12-14 — Local dev setup path (what actually runs on a clean box)

**Context:** Onboarding dev work on the author machine (Node 26; Python 3.14
default with 3.13 present, no 3.12; nothing installed). The README and
`api/config.ts` comments mislead on the dev loop, so the working path is
recorded here.
**Decision:** Two supported loops. (A) **Frontend-only**: `cd frontend && npm
install && npm run build` (postinstall makes the root `node_modules` symlink
that plugin/glob resolution depends on); the `bench/` harness stubs `/config`,
so the globe renders and is measurable with no backend. (B) **Full app**:
`cp config.example.toml config.toml`, create a venv, `pip install -r
backend/requirements.txt`, `npm --prefix frontend run build`, then run
`backend/server.py`, which serves the built `frontend/dist` — i.e. **build +
serve through FastAPI**, not `npm run dev`.
**Why:** (1) There is **no Vite dev proxy** (`vite.config.ts` sets only
`server.host`), despite `api/config.ts` claiming otherwise — `npm run dev`
(:5173) cannot reach the backend (:5000), so `/config` 404s and the globe is
empty. (2) System Python is PEP 668 externally-managed → a venv is mandatory.
(3) Use **3.12/3.13**, not 3.14: `sherpa-onnx` has no cp314 wheel. (4)
`sherpa-onnx` is imported lazily and the lifespan skips TTS/STT when disabled
or when model files are missing, so with `[stt]/[tts] enabled=false` the chat
+ UI backend runs on just `fastapi`/`uvicorn`/`httpx`/`numpy` and skips the
multi-GB voice downloads `startDev.sh` would otherwise fetch. An external
OpenAI-compatible LLM is expected at `[llama].url`; `/ping` 503s until it is
up but the UI loads regardless.
**Measured:** Not applicable (setup facts, not a perf claim). `node
scripts/check-agents.mjs` still passes (18/6/0).
**Supersedes:** none.

---

## 2026-10-02 — Menu view performance pass

**Context:** The 3D menu view (30 satellites + centre ball) was suspected of
being a performance problem on the project's stated target: CPU-only
machines with no GPU.

**Decision:** Nineteen changes kept — background line batching, spatial-grid
array reuse, cached background gradient, removal of a redundant full-viewport
fill, removal of `getBoundingClientRect()` from `mousemove`, splitting the
`MenuSphere` effect so satellites rebuild in place, adding `disposeSatellite()`
that detaches CSS2D DOM, collapsing three world-matrix traversals into one,
quantising the CSS2D depth fade, removing layout-triggering CSS transitions,
caching the canvas rect and the `Chat` avatar's size per gesture, skipping
unchanged hover class writes, dropping the WebGL pixel-ratio clamp from 1.5 to
1.0, and switching the solid shells from `DoubleSide` to `FrontSide`.
Four further changes were implemented, measured, and **reverted** — see the
Reverted section below.

**Measured:** Full methodology in [`frontend/bench/README.md`](../frontend/bench/README.md).

| viewport | before | after |
|---|---|---|
| 640×360 (CPU-bound proxy) | 18.5 fps / 54.1 ms | **32.2 fps / 31.0 ms** (+74% fps, −43% frame time) |
| 1600×900 | ~16.0 fps | **~18.5 fps** (+16%) |
| simulated DPR 1.5 | 92.3 ms | **59.4 ms** (−36%), and frame time flat across DPR 1/1.5/2/3 |

Draw calls 111/frame, triangles ~88k, `texImage2D`/`bufferData` **0/frame**
(all geometry static, uploaded once). Main-thread JS 1.7–2.8 ms/frame against
a 16.67 ms budget. Canvas2D strokes per background draw ~14, down from ~680.

**Why:** The scene is fill-rate bound, not CPU bound — every material is
`transparent: true` with `depthWrite: false`, so fragment cost scales with
DPR² and there is no early-Z. The pixel-ratio clamp was the single biggest
lever and is *invisible* at DPR 1, which is why it must be measured with
`dpr.mjs` rather than the default benchmark. `FrontSide` on the shells halves
their fragment count for a 0.0% change in bright cores; the wireframe grids
stay `DoubleSide` because their far-side wires are what make the globe read
as a sphere rather than a hemisphere.

**Supersedes:** nothing.

---

## 2026-10-02 — Removed the `.bg-tint` overlay plane

**Context:** The background was dimmed by a full-viewport
`rgba(0,0,0,0.45)` div sandwiched between the opaque 2D canvas and the
transparent WebGL canvas, so the compositor blended three full-screen
surfaces every frame — for a dim applied to a background only the 2D canvas
draws.

**Decision:** Delete `App.css` and the div. The dim now lives inside the
canvas as `DIM = 0.45`, `DIM_MUL`, and `dimHex()` in
`NeuralNetworkBackground.tsx`.

**Why:** A picture background can now slot into the same content slot as the
gradient, scaled by `DIM_MUL`, with no new layer and no compositor change.

**The rule this produced:** the dim must be **scaled into the colours**, not
applied with a single `globalAlpha`. Compositing each draw at `globalAlpha = g`
lands it on an *already-dimmed* backdrop (`dst` where you want `g·dst`), so
overlapping particles and additive lines come out too dark.

**Measured:** First attempt (opaque floor + one `globalAlpha`) measured a
2.7–5.0/255 regression *and* dimmed only the gradient, leaving particles at
full brightness. The corrected version is within ~1/255 of the original,
inside run-to-run spread. **Honest result: no measurable frame-time win under
software rendering (0% to +2%)** — the structural saving is real but the
software-rasterised WebGL scene (~50 ms) swamps the compositor's blending
cost. Kept because it is structurally correct and removes a layer.

**Supersedes:** nothing.

---

## 2026-10-02 — CSS2D depth fade: quantise, don't remove

**Context:** The 62 CSS2D label/icon nodes were restyled every frame
(`style.opacity` + a `String()` each), on top of the transform
`CSS2DRenderer` already rewrites on every one of them.

**Decision (final):** Keep the fade. Quantise it to `OPACITY_STEPS = 20` and
remember the last written step per satellite, so the DOM is only touched when
the fade crosses a 5% boundary.

**Rejected first:** deleting the fade and relying on a static CSS opacity. The
user reported *"the icons in the back don't get more transparent anymore"*.

**Why:** The globe drifts at a few degrees per second even when idle, so the
fade only moves a handful of times per second — while a per-frame write costs
~3,600 style mutations per second and keeps an armed `transition: opacity`
permanently restarting, which also made the fade look laggy.

**Measured:** −1.0% mean luma versus the original's −5.6%, with the write cost
no longer measurable. Label/icon depth fade, hover, click and the visual
result all preserved.

**Supersedes:** the implicit assumption that a per-frame DOM write is the cost
to remove.

---

# Reverted approaches

**Do not re-attempt any of these without re-measuring.** All were implemented,
measured and reverted on 2026-10-02.

Every one altered **what the user sees or feels**, and every one was shipped
initially on a performance argument. Every change that was kept altered
neither. That is the pattern worth learning.

## 1. Analytic ray/sphere picking instead of `THREE.Raycaster`

Cheaper — 31 analytic tests versus ~66,000 ray/triangle tests per
`pointermove` — and geometrically *more* correct. But measurably worse.
`SphereGeometry(0.26, 32, 32)` is an **inscribed** polyhedron with a slightly
tighter silhouette, so the true-sphere test fires on rim grazes and, because
back-of-globe satellites are deliberately kept pickable, on distant balls.

**Measured:** hover fired on 65/240 probes at a median 48 px from the cursor,
versus 35/240 at 32 px for the mesh test. rAF coalescing of `pointermove`
(added in the same change) added a frame of latency to the most
latency-sensitive interaction.

**If you want picking cheaper:** add an invisible low-poly pick proxy, keep
the tight volume, then re-measure with `hover.mjs`.

## 2. Pre-rendering particle glows to canvas sprites

Instead of a radial gradient per particle per frame (~3,600 gradient
allocations/sec). Measured **~2× slower**: a scaled alpha-blended `drawImage`
costs far more per pixel than a gradient fill, and a square blit covers
4/π ≈ 1.27× the area of the circular arc it replaced.

## 3. Trimming the additive halo sprite sizes

Satellite 0.95→0.88, centre 1.4→1.25. Saved a modest amount of fill but cost
**4.6% mean luminance and 7.6% of the soft-glow area** — and the pixel-ratio
clamp already dwarfs the saving. Bright cores were unaffected, so the loss
was pure periphery.

## 4. Removing the CSS2D depth fade outright

See the dated entry above. Fixed by quantising instead of deleting.

---

## Adding to this file

Keep entries newest-first, one per decision. Use the `AGENTS.md` §0.2
template. If an entry is superseded later, edit it and add a
`**Supersedes:**` line rather than leaving two contradictory entries.

Keep the *Rejected first* / *Rejected:* fields — a future session repeating a
rejected experiment is the most expensive mistake this file prevents.