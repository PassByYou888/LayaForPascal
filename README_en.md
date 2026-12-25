# LayaForPascal

> **Z-series open-source navigation**: this project is part of the Z-series open-source ecosystem. Project entry [zpascal.net/capability/laya-earnedvalue.html](https://zpascal.net/capability/laya-earnedvalue.html) · Capability and download overview [zpascal.net](https://zpascal.net/) · Desktop workbench [Z-Studio](https://zpascal.net/zstudio.html) · GitHub [@PassByYou888](https://github.com/PassByYou888) · Feedback [Issues](https://github.com/PassByYou888/LayaForPascal/issues)

> Chinese version: [README.md](README.md) | English version: [README_en.md](README_en.md)

> **Development philosophy: human-centered, AI-assisted.** All of Lao Zhang's projects follow this principle: without AI, people can still competently take over and continue the existing development. For example, you can take a repository's code and carry on development completely independently of AI, relying on the source code, documentation and standard engineering workflows; AI is a force that accelerates development, not a barrier to taking over a project.

**A pure-Pascal Laya decision-engine client with 250 demo projects in two suites.** This repository packages the 8 engine units, the LingoFuse bridge, the compiler-referenced Z dependency closure and 125 Lazarus LCL / 125 Delphi-suite demos into a standalone, reproducible source tree for **Delphi 37** and **Free Pascal 3.2.2 / Lazarus 4.8** on Windows x64.

- Repository: <https://github.com/PassByYou888/LayaForPascal>
- English documentation is this page; Chinese original: [`README.md`](README.md); machine-readable summary: [`llms.txt`](llms.txt)
- License: MIT for original code; third-party components keep their own licenses (see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`LICENSES/`](LICENSES/))

---

## What this is

LayaForPascal is the Pascal-side release of the Laya decision engine. It combines request/response types, JSON and protocol codecs, a client facade, diagnostics, raster drawing helpers, presets and service management into a client stack that drops into Delphi and Lazarus projects, plus 250 realistic demos spanning statistics, operations research, scheduling, engineering and public-service scenarios.

- **8 engine units**: `Laya.Types`, `Laya.Json`, `Laya.Protocol`, `Laya.Client`, `Laya.Diagnostics`, `Laya.Draw`, `Laya.Presets`, `Laya.Service.Manager`.
- **LingoFuse bridge**: `lingofuse_helper`, `lingofuse_import`, `lf_http_bridge_client`, `pascal_agent_service_unit` connect the local inference service through IPC/HTTP.
- **Complete dependency closure**: `dep/` contains 369 source and resource files — Z base units, MemoryRaster/AGG/JPEG/JPEG-LS/WebP, statistics and NLOPT subsets, font assets — with no global compiler search path required.
- **Two 125-demo suites**: Lazarus LCL (176–300, no gaps) and Delphi suite (123 VCL, 1 FMX, 1 Lazarus LCL shipped in place). One `demos/pmmake.pms` generates 250 relocatable project files.
- **617 real screenshots**: converted from the 617 `.png`-named source captures (117 have a BMP header) at quality 50 with the MemoryRaster-based `png2jpg` tool, each with a one-line caption and embedded at the end of this page.

---

## Upstream origin and packaging effort

The release tree was exported from the mother library and assembled as an auditable standalone repository:

- **Source export**: SourceCodeBuilderTool ran 6 rules over Laya, LingoFuse, Render, Learn and the Z root closure with `files selected 377 / files copied 204 / files patched 172 / files verified 208 / directives ok 172 / directives bad 0 / errors 0 / RESULT SUCCESS`.
- **Closure**: static recursive scanning from Laya, LingoFuse, both demo suites and their helpers found 220 compilation units (Render 158, Z root 38, Learn 12, Laya 8, LingoFuse 4), 150 `.inc` fragments and 4 resource/object files; 4 font-side `.rc`/`.zFont` assets are also shipped. `Z.AES.pas` and `Z.Int128.pas` are clean-room Z-H265 versions instead of the old unclear mother files.
- **Demo collection**: Delphi demos came from the original Delphi demo share and Lazarus demos from the original Lazarus demo share; old `Binary/` and `Temp/` outputs plus legacy README tables were removed. Each project folder and shared `Common` units are preserved; screenshots were converted from the old binary folders.
- **Projects and builds**: `demos/pmmake.pms` regenerates 125 Lazarus `.lpi` files, 124 Delphi `.dproj` files and one Delphi-suite LCL `.lpi`, then drives full Release builds for both suites.
- **Size**: the release tree (without build outputs) has about 2,167 files and 150.3 MB: `src/` has 8 files (109,497 B), `dep/` has 369 source files plus 2 notes (about 69.4 MB), demo sources have 1,144 files (about 30.4 MB), and the 617 JPG screenshots take about 50.1 MB; the rest is docs, licenses and scripts.

---

## Ready to use

- **Compile demos directly**: clone and open any project under `demos/lazarus/` or `demos/delphi/`, or run `pmmake demos\pmmake.pms` to regenerate all project files; every dependency lives in `src/` and `dep/`.
- **Use in your own project**: add `src/` and `dep/` to the compiler search path (Delphi `DCC_UnitSearchPath`, Lazarus Other Unit Files) and `uses Laya.Client, Laya.Types, Laya.Protocol;`. `Z.Define.inc` lives in `dep/`.
- **Local service**: interactive judgement buttons expect an external `laya-lf-service` process (the service binary and models are not shipped); the offline `-selftest` path of each demo does not need the service.
- **Statistics and operations demos**: from triage/moderation to calibration, confusion matrices, survival analysis, SPC, nesting, cold-dock scheduling, rotor balancing and PV mismatch, the 250 demos show protocol calls, drawing and result verification.

---

## Repository layout

- `src/` — 8 `Laya.*.pas` engine units.
- `python/` — the Laya Python runtime system (`laya.py`/`laya.cmd`, `py/layaservice` bridge, `vendor`, the `laya/` engine checkout, `scripts/fetch_models.py` and `download_models.py`). It defaults to the ModelScope mirrors `PassByYou888/laya*` and fills missing or incomplete checkpoints on first start.
- `cpp/` — the Laya C++ source system (`CMakeLists.txt`, `src/`, `include/`, `LF/`, `scripts/`, `docs/`, `tests/` and vendored source `third_party/`). `scripts/download_model.py` defaults to the ModelScope mirror.
- `download_models.py` — unified root downloader (`--target python|cpp|all`) delegating to both systems and sharing the repository-root `models/` directory.
- `dep/` — compiler-referenced closure (220 units, 150 include fragments and 4 resource/object files, plus 4 font assets and 2 README pages); see `dep/README_en.md`.
- `demos/lazarus/`, `demos/delphi/`, `demos/screenshots/`, `demos/runtime/`, `demos/pmmake.pms` — two 125-demo suites, 617 screenshots, LingoFuse runtime DLL support and the unified project script.
- `docs/` — build verification, unit map and screenshot index in Chinese and English.
- `source-data/` — CodeBuilder config, identity PascalUnitRewriter task and notes.
- `LICENSES/`, `LICENSE`, `THIRD_PARTY_NOTICES.md` — original license, third-party attribution, full texts and residual risks.
- `.scb_manifest`, `.gitignore`, `.gitattributes` — export manifest, build-output ignores and line-ending/binary attributes.

---

## Laya Python / C++ systems and model downloads

Alongside the Pascal client and 250 demos, this repository includes both Laya runtimes. Model weights stay outside Git and are shared under the repository-root `models/` directory; they are fetched from the author's public ModelScope repositories.

- **Which backend to choose** — Pick the **C++ system `cpp/`** when you want maximum efficiency, throughput, batching, or GPU (CUDA) execution; it requires building the library and `laya-lf-service.exe` with CMake (`build_cpu.ps1` / `build_cuda.ps1`, VS2022 C++, CMake, ICU, plus NVIDIA driver/Toolkit for CUDA). Pick the **Python system `python/`** for pure-CPU use or when you do not want to compile; it runs on CPU out of the box after installing the Python extra libraries listed below. Both expose the same nine `laya.*` APIs on the same `ipc:laya_service` endpoint (start only one at a time), so Pascal demos need no changes.
- **Python system `python/` and extra libraries** — Requires Windows x64, Python 3.10+ (tested on 3.14), and `torch`, `transformers`, `safetensors`, `huggingface_hub`, `numpy`, `vegaml`, `cryptography` (`transformers` pulls in `tokenizers` and friends). For CPU torch: `python -m pip install -U torch --index-url https://download.pytorch.org/whl/cpu`, then `python -m pip install -U "transformers>=4.48" safetensors huggingface_hub numpy vegaml cryptography`. Start with `python\laya.cmd` or `python laya.py`; the engine resolves checkpoints from the ModelScope mirrors by default and auto-fills missing or incomplete checkpoints under `models/` (or `python/models/`) on first start (`LAYA_AUTO_FETCH=0` disables auto-fetch). See [`python/INSTALL.md`](python/INSTALL.md) and [`python/README.md`](python/README.md).
- **C++ system `cpp/`** — CMake project with `src/`, `include/`, `LF/`, `scripts/`, `tests/` and vendored `third_party/`; service binaries, ICU static libraries and CUDA build trees are not committed. See [`cpp/BUILD_LF.md`](cpp/BUILD_LF.md). `cpp/scripts/download_model.py` defaults to `--source modelscope`. The service discovers the nearest `models/` directory above the executable (supporting both the shared flat layout `models/laya`, `models/laya-multilingual`, `models/laya-typed-decisions` and the legacy nested layout `models/laya/{multilingual,typed-decisions}`), or accepts `--models DIR`. For GPU use prefer `laya-lf-service.exe --auto --variant multilingual` (uses CUDA when visible, otherwise clearly reports and falls back to CPU; `--cuda` exits with code 7 when no GPU is present).
- **ModelScope mirrors** — [PassByYou888/laya](https://www.modelscope.cn/models/PassByYou888/laya), [PassByYou888/laya-multilingual](https://www.modelscope.cn/models/PassByYou888/laya-multilingual), [PassByYou888/laya-typed-decisions](https://www.modelscope.cn/models/PassByYou888/laya-typed-decisions). These public repositories need no credentials stored in this repository.
- **Unified downloader** — `python download_models.py` (default `--target all`, writes `<repo>/models`), `python download_models.py --check` to verify, `--target python|cpp` for one backend, `--only` / `--variant` to filter, and `--dest DIR` to change the shared model root. Standalone scripts: `python python/scripts/fetch_models.py [--check]` and `python cpp/scripts/download_model.py --variant all [--check]` (nested layout by default; `--layout flat` writes the shared flat layout).
- **Demo build and runtime support** — All 250 project files are generated with `pmmake demos\pmmake.pms`. The compile-time closure (`Z.MemoryRaster.*`, `Z.DrawEngine`, `Z.Agg.*`, `Z.JLS.*`, JPEG/WebP, `Z.Learn.*`, LingoFuse bridge units and font assets) is already in `dep/`. Runtime needs the four DLLs in `demos/runtime/` (`LingoFuse64.dll`, `z_ipc_64.dll`, `mimalloc64.dll`, `mimalloc-redirect.dll`) next to the demo executable; run `demos\runtime\copy_runtime.cmd` to copy them into `demos\lazarus\Binary` and `demos\delphi\Binary`. Demos attach to a service and never launch one themselves: start the Python or C++ service on `ipc:laya_service` first, then run a demo; `-selftest` automates attach, prediction and screenshot checks.

---

## Quick start

Requirements: Windows x64; Delphi Studio 37.0 or Lazarus 4.8 / FPC 3.2.2; pmmake 1.1 only if regenerating projects. Committed `.lpi` / `.dproj` files can be opened directly.

1. Clone: `git clone git@github.com:PassByYou888/LayaForPascal.git`.
2. Regenerate projects (optional): `pmmake demos\pmmake.pms`.
3. Build everything (optional; 250 project files are already in the tree):
   - Lazarus: `pmmake demos\pmmake.pms --build-tree=demos\lazarus --jobs=8 --mode=Release --target=lpi`
   - Delphi: `call "<Studio>\bin\rsvars.bat"`, then `pmmake demos\pmmake.pms --build-tree=demos\delphi --jobs=6 --mode=Release --target=dproj`
4. Run `demos\runtime\copy_runtime.cmd` first to copy the four LingoFuse DLLs into the `Binary` directories, then run `demos/lazarus/Binary/*.exe` or `demos/delphi/Binary/*.exe`. Use `-selftest` for automated checks; live prediction needs a running Python or C++ service on `ipc:laya_service`.

---

## Unit map

- Engine core: `Laya.Types`, `Laya.Json`, `Laya.Protocol`, `Laya.Client`, `Laya.Diagnostics`, `Laya.Draw`, `Laya.Presets`, `Laya.Service.Manager`.
- Demo helpers: Lazarus `Common` (7 units: async, canvas/chart/visual, LCL bridge, busy overlay, statistics); Delphi `Common` (8 units: adds FMX and VCL bridges).
- Dependency closure: Z base root, `Z.MemoryRaster.*` / `Z.DrawEngine` / `Z.Agg.*` / `Z.JLS.*`, `Z.Learn.*` / `Z.Industry.CutNest`, 4 LingoFuse units and clean-room `Z.AES` / `Z.Int128`. Full map: [`docs/module-map_en.md`](docs/module-map_en.md).

---

## Demo index

250 demos cover numbers 176–300 in both suites; see [`demos/README_en.md`](demos/README_en.md) and each suite README. Every screenshot and caption is in the gallery at the end of this page.

- 176–188 triage, moderation, batch, health/service, industry suite, email, sentiment, calibration, confusion, threshold, ordinal and multi-view kappa.
- 189–205 bioequivalence, SPC capability, survival, credit PD, Weibull reliability, AQL sampling, Erlang C, dose-response, Monte Carlo PERT, claim triage, streaming SPC, method agreement, stat console, scorecard, cold-chain wall, pick route and clinic queue.
- 206–228 supplier risk, margin bridge, cut nesting, route replay, flow bottleneck, fabric/UT/print inspection, injection molding, stone matching, grain size, relay coordination, blend formula, cold dock, sterilizer, pump mix, rotor balance, mold sequencing, bearing envelope, fouling, web tension, pipe routing and PV mismatch.
- 229–250 grid fault, wafer dispatch, leak location, coupon design, BESS arbitrage, elevator grouping, fresh ordering, wind bidding, cell packing, water hammer, cold chain, ventilation balance, AGV deadlock, shift handover, order matching, colour matching, illuminance, tolerance stack, SPC drift, rigging and the remaining visual demos.
- 251–300 box/funnel/heatmap/scatter-matrix, distributions, ROC/PR, calibration/confusion/threshold, survival/waterfall/calendar/treemap/radar/gauge/map/Gantt and other statistical/operations dashboards; see the gallery and [`docs/screenshots_en.md`](docs/screenshots_en.md).

---

## Build verification

- Project generation: `projects=250 dproj=124 lpi=126 failed=0 warnings=0`.
- Baseline Release build: Lazarus `125/125` passed (8 jobs, 640.4 s); Delphi suite `125/125` passed (6 jobs, 419.5 s; 123 VCL, 1 FMX, 1 LCL).
- After adding attribution/license headers to 44 third-party or derived files, a second full Release build passed: Lazarus `125/125` (248.7 s) and Delphi suite `125/125` (406.7 s); 500 project builds across both full passes, 0 failures.

Evidence and commands: [`docs/build-and-verify.md`](docs/build-and-verify.md). All 617 `.png`-named source screenshots (500 true PNG files and 117 files named `.png` with a BMP header) were converted to quality-50 JPG with original names preserved; JPG headers and dimensions were checked, and every image is embedded once with a caption in both root READMEs.

---

## Naming and migration notes

- **No renaming or namespace migration**: the core units already use `Laya.*`; `dep/` keeps original `Z.*` and LingoFuse names. No new prefix was requested, so naming remains with the human owner per the Z release rules.
- `source-data/pascal-unit-rewriter/job.json` is a `pascal-unit-rewrite/v1` task with empty `units`, `symbols` and `custom`, documenting that this release keeps the original names. `PascalRewriteModelCli` validated the empty task and built the empty model (`VALIDATION_OK` / `BUILD_OK`); project files were regenerated and verified twice, and no mutating PRP rewrite was run because the rule set is empty.
- `dep/Z.AES.pas` and `dep/Z.Int128.pas` are clean-room Z-H265 implementations, not the old mother files; see `THIRD_PARTY_NOTICES.md`.
- Public docs contain no drive-letter paths; `source-data/` keeps absolute mother paths only in the audit/configuration notes required by the SOP.

---

## Licensing and legal risk checklist (read before use)

**Overall**: original engine, demos and docs are MIT-licensed (Copyright (c) 2026 Lao Zhang). Third-party/derived parts in `dep/` retain their own licenses; do not describe the whole tree as all-original MIT code.

- **Third-party notices and full texts**: AGG 2.4, pascal_jls (MIT), CharLS reference (BSD-3-Clause), IJG JPEG, libwebp derivation (BSD-3-Clause), JsonDataObjects (MIT), mbed TLS Blowfish (Apache-2.0), FastMD5/MD5_Transform-x64 (MPL-2.0 or LGPL-3.0-or-later, used here under LGPL-3.0-or-later), NLopt 2.8.0 ports (MIT-style) and LingoFuse (MIT). Full texts are in `LICENSES/`.
- **Already remediated**: `Z.AES.pas` and `Z.Int128.pas` use clean-room implementations instead of the old unclear mother sources.
- **Residual risk 1 — embedded fonts**: the source font names and licenses for `MemoryRaster_DefaultFont.RES`, `MemoryRaster_LargeFont.RES`, related `.rc` and `.zFont` files were not archived. Obtain proof or replace them with clearly licensed open fonts before commercial release.
- **Residual risk 2 — historical ciphers**: `Z.Cipher.imp_TSerpent.inc` cites the official Serpent reference without a standalone license file; MARS/Twofish/RC6 provenance was not traced file-by-file. Verify or replace them where a fully documented chain is required.
- **Residual risk 3 — historical statistics and font fragments**: non-NLopt `Z.Learn.*` provenance and font data fragments in `Z.MemoryRaster.Font.Data.inc` are not fully documented.
- **Quick self-check**: ① distributing binaries (including static links)? → ship `THIRD_PARTY_NOTICES.md`, applicable `LICENSES/` texts and source, keep copyright headers; ② modifying third-party files? → keep attribution and state changes; ③ commercial/app-store/hardware distribution? → evaluate algorithm patents and font/Serpent residuals; ④ do not accept a risk? → replace/clear it or do not use/distribute.
- **Disclaimer**: this checklist is not legal advice, gives no patent FTO analysis and no warranty of clean title; the software is provided “as is” — see `LICENSE` and `THIRD_PARTY_NOTICES.md`.

---

## Algorithms, copyright, patents and licenses

- **Copyright**: Laya engine, demos, docs and screenshots belong to Lao Zhang (PassByYou888); third-party/derived files carry upstream attribution in headers or `THIRD_PARTY_NOTICES.md`.
- **Trademarks/endorsement**: libwebp-derived parts must not use Google's name as endorsement; AGG, pascal_jls, CharLS, IJG, JsonDataObjects, mbed TLS and NLopt do not endorse this project.
- **Patents**: no video/audio codecs are included; graphics, compression, cipher and statistics algorithms are provided as implemented without express or implied patent grants. Evaluate your target jurisdiction before commercial distribution.
- **Compatibility**: MIT / BSD-3-Clause / Apache-2.0 / IJG / AGG 2.4 and the LGPL-3.0-or-later MD5 component coexist with preserved notices; see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

---

## Related Z-family projects

- **LingoFuse** — same-family local inference bridge; 4 Pascal bridge units are included in `dep/`.
- **Z-Chart** — chart/ScriptChart and rendering release; this repository follows its release layout, pmmake conventions and compliance template, and shares raster/AGG/JLS ancestry.
- **Z-H265** — source of the clean-room `Z.AES.pas` / `Z.Int128.pas`.
- **Z-Raster** — raster/rendering release sharing the `Z.MemoryRaster.*` lineage.
- These repositories have no mandatory code dependency on each other and can be used independently; they belong to the same Z-family Pascal stack at the client, graphics, raster and tool layers.

---

## Known limitations

- Verified only on **Windows x64** with Delphi 37 and Lazarus 4.8 / FPC 3.2.2; Linux/macOS are untested.
- Live inference buttons require the external `laya-lf-service` binary and models, which are not shipped; offline `-selftest` does not need the service.
- This release verifies compilation and offline self-test paths; it does not claim manual acceptance of every model/service version or every interactive path.
- `dep/` is the compile closure, not the full Z platform; no video/audio codecs, FFmpeg, MiniAudio, BASS or database-server stack are included.
- No prebuilt binary attachments are published; the Release corresponds to source and project files.

---

## Dependencies

- This repository is a standalone project and declares no mandatory dependency on other repositories in the family; toolchains, third-party components, models and other build/runtime requirements are described in the corresponding sections above.

---

## Technology Systems

Classified by source files:

- Cross-Language RPC & Distributed Systems (S07)
- Game World & Runtime (S19)
- Core Library (S01)
- Rendering & Graphics (S09)

---

## Code Statistics

- Code lines (non-empty, non-comment): 1,258,497
- Physical lines: 1,592,501
- Code files: 3,078
- Language breakdown: Pascal 532,531 (42.3%); C/C++ 472,965 (37.6%); Python 142,701 (11.3%); Go 32,051 (2.5%); Java 21,287 (1.7%); Other languages 56,962 (4.5%)
- Counting rules: code lines are non-empty, non-comment lines; binaries and form/project descriptor files are excluded.

---

## Hypothetical AI Regeneration Cost Estimate

> Note: This repository was not necessarily written entirely by AI; much of the code may be human-written. The figures below are only a hypothetical budget for regenerating the entire codebase with AI from scratch, not actual expenses. Based on December 2026 API list prices (1 USD ≈ 7.1 CNY), assuming daytime work (no DeepSeek off-peak discount) and, based on statistical estimates, an average of 3 or more failed attempts per project; here we conservatively assume 3 failures (1 success + 3 failed retries = 4 attempts in total), with 5x source tokens for input and 2x for output per attempt, excluding caching and Batch discounts.
>
> No project is conjured out of thin air: every project is built through repeated failures, setbacks, and retries, which is the normal way an AI agent develops software. Before agents and the AI era became mainstream, the author also frequently overturned his own designs and architectures; each overturn was a step forward, and each overturn meant starting over from scratch. Traces of this evolution can be seen in projects such as ZServer4D and in the path from ZNet to ZNetV2.

- Source size: about 19,215,566 tokens (estimated at 3.34 characters/token)
- Estimated token consumption: about 384,311,320 input tokens, about 153,724,528 output tokens
- DeepSeek (deepseek-v4-pro daytime): about ¥7,609 ($1,072)
- Claude (Claude Sonnet 5.5/5.6): about ¥16,372 ($2,306)
- GPT (GPT-6.2 Sol): about ¥16,372 ($2,306)

---

## Screenshot gallery (617 images)

All screenshots come from the original demo captures and were converted to quality-50 JPG; no PNG remains. Each caption above an image names the demo, number and view type.

### Delphi suite (182 images)

Laya Triage (VCL) — _176_Laya_Triage_VCL, primary screen
![_176_Laya_Triage_VCL screen](demos/screenshots/delphi/_176_Laya_Triage_VCL_screen.jpg)

Laya Moderation (FMX) — _177_Laya_Moderation_FMX, primary screen
![_177_Laya_Moderation_FMX screen](demos/screenshots/delphi/_177_Laya_Moderation_FMX_screen.jpg)

Laya Batch (VCL) — _178_Laya_Batch_VCL, primary screen
![_178_Laya_Batch_VCL screen](demos/screenshots/delphi/_178_Laya_Batch_VCL_screen.jpg)

Laya Health (LCL) — _179_Laya_Health_LCL, primary screen
![_179_Laya_Health_LCL screen](demos/screenshots/delphi/_179_Laya_Health_LCL_screen.jpg)

Laya Gov Dispatch — _180_Laya_Gov_Dispatch, primary screen
![_180_Laya_Gov_Dispatch screen](demos/screenshots/delphi/_180_Laya_Gov_Dispatch_screen.jpg)

Laya Industry Suite — _181_Laya_Industry_Suite, primary screen
![_181_Laya_Industry_Suite screen](demos/screenshots/delphi/_181_Laya_Industry_Suite_screen.jpg)

Laya Email (VCL) — _182_Laya_Email_VCL, primary screen
![_182_Laya_Email_VCL screen](demos/screenshots/delphi/_182_Laya_Email_VCL_screen.jpg)

Laya Sentiment (VCL) — _183_Laya_Sentiment_VCL, primary screen
![_183_Laya_Sentiment_VCL screen](demos/screenshots/delphi/_183_Laya_Sentiment_VCL_screen.jpg)

Laya Calibration (VCL) — _184_Laya_Calibration_VCL, primary screen
![_184_Laya_Calibration_VCL screen](demos/screenshots/delphi/_184_Laya_Calibration_VCL_screen.jpg)

Laya Confusion (VCL) — _185_Laya_Confusion_VCL, primary screen
![_185_Laya_Confusion_VCL screen](demos/screenshots/delphi/_185_Laya_Confusion_VCL_screen.jpg)

Laya Threshold (VCL) — _186_Laya_Threshold_VCL, primary screen
![_186_Laya_Threshold_VCL screen](demos/screenshots/delphi/_186_Laya_Threshold_VCL_screen.jpg)

Laya Ordinal (VCL) — _187_Laya_Ordinal_VCL, primary screen
![_187_Laya_Ordinal_VCL screen](demos/screenshots/delphi/_187_Laya_Ordinal_VCL_screen.jpg)

Laya PersonaKappa (VCL) — _188_Laya_PersonaKappa_VCL, primary screen
![_188_Laya_PersonaKappa_VCL screen](demos/screenshots/delphi/_188_Laya_PersonaKappa_VCL_screen.jpg)

Laya PharmaBE — _189_Laya_PharmaBE, primary screen
![_189_Laya_PharmaBE screen](demos/screenshots/delphi/_189_Laya_PharmaBE_screen.jpg)

Laya SpcCapability — _190_Laya_SpcCapability, primary screen
![_190_Laya_SpcCapability screen](demos/screenshots/delphi/_190_Laya_SpcCapability_screen.jpg)

Laya Survival — _191_Laya_Survival, primary screen
![_191_Laya_Survival screen](demos/screenshots/delphi/_191_Laya_Survival_screen.jpg)

Laya CreditPD — _192_Laya_CreditPD, primary screen
![_192_Laya_CreditPD screen](demos/screenshots/delphi/_192_Laya_CreditPD_screen.jpg)

Laya ReliabilityWeibull — _193_Laya_ReliabilityWeibull, primary screen
![_193_Laya_ReliabilityWeibull screen](demos/screenshots/delphi/_193_Laya_ReliabilityWeibull_screen.jpg)

Laya AqlSampling — _194_Laya_AqlSampling, primary screen
![_194_Laya_AqlSampling screen](demos/screenshots/delphi/_194_Laya_AqlSampling_screen.jpg)

Laya ErlangC — _195_Laya_ErlangC, primary screen
![_195_Laya_ErlangC screen](demos/screenshots/delphi/_195_Laya_ErlangC_screen.jpg)

Laya DoseResponse — _196_Laya_DoseResponse, primary screen
![_196_Laya_DoseResponse screen](demos/screenshots/delphi/_196_Laya_DoseResponse_screen.jpg)

Laya MonteCarloPert — _197_Laya_MonteCarloPert, primary screen
![_197_Laya_MonteCarloPert screen](demos/screenshots/delphi/_197_Laya_MonteCarloPert_screen.jpg)

Laya ClaimTriage — _198_Laya_ClaimTriage, primary screen
![_198_Laya_ClaimTriage screen](demos/screenshots/delphi/_198_Laya_ClaimTriage_screen.jpg)

Laya StreamSpc — _199_Laya_StreamSpc, primary screen
![_199_Laya_StreamSpc screen](demos/screenshots/delphi/_199_Laya_StreamSpc_screen.jpg)

Laya MethodAgree — _200_Laya_MethodAgree, primary screen
![_200_Laya_MethodAgree screen](demos/screenshots/delphi/_200_Laya_MethodAgree_screen.jpg)

Laya StatConsole — _201_Laya_StatConsole, primary screen
![_201_Laya_StatConsole screen](demos/screenshots/delphi/_201_Laya_StatConsole_screen.jpg)

Laya CreditScorecard — _202_Laya_CreditScorecard, primary screen
![_202_Laya_CreditScorecard screen](demos/screenshots/delphi/_202_Laya_CreditScorecard_screen.jpg)

Laya ColdChainWall — _203_Laya_ColdChainWall, primary screen
![_203_Laya_ColdChainWall screen](demos/screenshots/delphi/_203_Laya_ColdChainWall_screen.jpg)

Laya PickRoute — _204_Laya_PickRoute, primary screen
![_204_Laya_PickRoute screen](demos/screenshots/delphi/_204_Laya_PickRoute_screen.jpg)

Laya ClinicQueue — _205_Laya_ClinicQueue, primary screen
![_205_Laya_ClinicQueue screen](demos/screenshots/delphi/_205_Laya_ClinicQueue_screen.jpg)

Laya SupplierRisk — _206_Laya_SupplierRisk, primary screen
![_206_Laya_SupplierRisk screen](demos/screenshots/delphi/_206_Laya_SupplierRisk_screen.jpg)

Laya MarginBridge — _207_Laya_MarginBridge, primary screen
![_207_Laya_MarginBridge screen](demos/screenshots/delphi/_207_Laya_MarginBridge_screen.jpg)

Laya CutNest — _208_Laya_CutNest, primary screen
![_208_Laya_CutNest screen](demos/screenshots/delphi/_208_Laya_CutNest_screen.jpg)

Laya RouteReplay — _209_Laya_RouteReplay, primary screen
![_209_Laya_RouteReplay screen](demos/screenshots/delphi/_209_Laya_RouteReplay_screen.jpg)

Laya FlowBottleneck — _210_Laya_FlowBottleneck, primary screen
![_210_Laya_FlowBottleneck screen](demos/screenshots/delphi/_210_Laya_FlowBottleneck_screen.jpg)

Laya FabricInsp — _211_Laya_FabricInsp, primary screen
![_211_Laya_FabricInsp screen](demos/screenshots/delphi/_211_Laya_FabricInsp_screen.jpg)

Laya UTScan — _212_Laya_UTScan, primary screen
![_212_Laya_UTScan screen](demos/screenshots/delphi/_212_Laya_UTScan_screen.jpg)

Laya PrintRegister — _213_Laya_PrintRegister, primary screen
![_213_Laya_PrintRegister screen](demos/screenshots/delphi/_213_Laya_PrintRegister_screen.jpg)

Laya InjMold — _214_Laya_InjMold, primary screen
![_214_Laya_InjMold screen](demos/screenshots/delphi/_214_Laya_InjMold_screen.jpg)

Laya StoneBook — _215_Laya_StoneBook, primary screen
![_215_Laya_StoneBook screen](demos/screenshots/delphi/_215_Laya_StoneBook_screen.jpg)

Laya GrainSize — _216_Laya_GrainSize, primary screen
![_216_Laya_GrainSize screen](demos/screenshots/delphi/_216_Laya_GrainSize_screen.jpg)

Laya RelayCoord — _217_Laya_RelayCoord, primary screen
![_217_Laya_RelayCoord screen](demos/screenshots/delphi/_217_Laya_RelayCoord_screen.jpg)

Laya BlendFormula — _218_Laya_BlendFormula, primary screen
![_218_Laya_BlendFormula screen](demos/screenshots/delphi/_218_Laya_BlendFormula_screen.jpg)

Laya ColdDock — _219_Laya_ColdDock, primary screen
![_219_Laya_ColdDock screen](demos/screenshots/delphi/_219_Laya_ColdDock_screen.jpg)

Laya Sterilizer — _220_Laya_Sterilizer, primary screen
![_220_Laya_Sterilizer screen](demos/screenshots/delphi/_220_Laya_Sterilizer_screen.jpg)

Laya PumpMix — _221_Laya_PumpMix, primary screen
![_221_Laya_PumpMix screen](demos/screenshots/delphi/_221_Laya_PumpMix_screen.jpg)

Laya RotorBalance — _222_Laya_RotorBalance, primary screen
![_222_Laya_RotorBalance screen](demos/screenshots/delphi/_222_Laya_RotorBalance_screen.jpg)

Laya MoldSeq — _223_Laya_MoldSeq, primary screen
![_223_Laya_MoldSeq screen](demos/screenshots/delphi/_223_Laya_MoldSeq_screen.jpg)

Laya BearingEnv — _224_Laya_BearingEnv, primary screen
![_224_Laya_BearingEnv screen](demos/screenshots/delphi/_224_Laya_BearingEnv_screen.jpg)

Laya Fouling — _225_Laya_Fouling, primary screen
![_225_Laya_Fouling screen](demos/screenshots/delphi/_225_Laya_Fouling_screen.jpg)

Laya WebTension — _226_Laya_WebTension, primary screen
![_226_Laya_WebTension screen](demos/screenshots/delphi/_226_Laya_WebTension_screen.jpg)

Laya PipeRoute — _227_Laya_PipeRoute, primary screen
![_227_Laya_PipeRoute screen](demos/screenshots/delphi/_227_Laya_PipeRoute_screen.jpg)

Laya PvMismatch — _228_Laya_PvMismatch, primary screen
![_228_Laya_PvMismatch screen](demos/screenshots/delphi/_228_Laya_PvMismatch_screen.jpg)

Laya GridFault — _229_Laya_GridFault, primary screen
![_229_Laya_GridFault screen](demos/screenshots/delphi/_229_Laya_GridFault_screen.jpg)

Laya WaferDispatch — _230_Laya_WaferDispatch, primary screen
![_230_Laya_WaferDispatch screen](demos/screenshots/delphi/_230_Laya_WaferDispatch_screen.jpg)

Laya LeakLocate — _231_Laya_LeakLocate, primary screen
![_231_Laya_LeakLocate screen](demos/screenshots/delphi/_231_Laya_LeakLocate_screen.jpg)

Laya CouponDesign — _232_Laya_CouponDesign, primary screen
![_232_Laya_CouponDesign screen](demos/screenshots/delphi/_232_Laya_CouponDesign_screen.jpg)

Laya BessArb — _233_Laya_BessArb, primary screen
![_233_Laya_BessArb screen](demos/screenshots/delphi/_233_Laya_BessArb_screen.jpg)

Laya ElevGroup — _234_Laya_ElevGroup, primary screen
![_234_Laya_ElevGroup screen](demos/screenshots/delphi/_234_Laya_ElevGroup_screen.jpg)

Laya FreshOrder — _235_Laya_FreshOrder, primary screen
![_235_Laya_FreshOrder screen](demos/screenshots/delphi/_235_Laya_FreshOrder_screen.jpg)

Laya WindBid — _236_Laya_WindBid, primary screen
![_236_Laya_WindBid screen](demos/screenshots/delphi/_236_Laya_WindBid_screen.jpg)

Laya CellPack — _237_Laya_CellPack, primary screen
![_237_Laya_CellPack screen](demos/screenshots/delphi/_237_Laya_CellPack_screen.jpg)

Laya WaterHammer — _238_Laya_WaterHammer, primary screen
![_238_Laya_WaterHammer screen](demos/screenshots/delphi/_238_Laya_WaterHammer_screen.jpg)

Laya ColdChain — _239_Laya_ColdChain, primary screen
![_239_Laya_ColdChain screen](demos/screenshots/delphi/_239_Laya_ColdChain_screen.jpg)

Laya VentBalance — _240_Laya_VentBalance, primary screen
![_240_Laya_VentBalance screen](demos/screenshots/delphi/_240_Laya_VentBalance_screen.jpg)

Laya AgvDeadlock — _241_Laya_AgvDeadlock, primary screen
![_241_Laya_AgvDeadlock screen](demos/screenshots/delphi/_241_Laya_AgvDeadlock_screen.jpg)

Laya ShiftHandover — _242_Laya_ShiftHandover, primary screen
![_242_Laya_ShiftHandover screen](demos/screenshots/delphi/_242_Laya_ShiftHandover_screen.jpg)

Laya OrderMatch — _243_Laya_OrderMatch, primary screen
![_243_Laya_OrderMatch screen](demos/screenshots/delphi/_243_Laya_OrderMatch_screen.jpg)

Laya ColorMatch — _244_Laya_ColorMatch, chart view
![_244_Laya_ColorMatch chart](demos/screenshots/delphi/_244_Laya_ColorMatch_chart.jpg)

Laya ColorMatch — _244_Laya_ColorMatch, primary screen
![_244_Laya_ColorMatch screen](demos/screenshots/delphi/_244_Laya_ColorMatch_screen.jpg)

Laya Illuminance — _245_Laya_Illuminance, chart view
![_245_Laya_Illuminance chart](demos/screenshots/delphi/_245_Laya_Illuminance_chart.jpg)

Laya Illuminance — _245_Laya_Illuminance, primary screen
![_245_Laya_Illuminance screen](demos/screenshots/delphi/_245_Laya_Illuminance_screen.jpg)

Laya Tolstack — _246_Laya_Tolstack, chart view
![_246_Laya_Tolstack chart](demos/screenshots/delphi/_246_Laya_Tolstack_chart.jpg)

Laya Tolstack — _246_Laya_Tolstack, primary screen
![_246_Laya_Tolstack screen](demos/screenshots/delphi/_246_Laya_Tolstack_screen.jpg)

Laya SpcDrift — _247_Laya_SpcDrift, chart view
![_247_Laya_SpcDrift chart](demos/screenshots/delphi/_247_Laya_SpcDrift_chart.jpg)

Laya SpcDrift — _247_Laya_SpcDrift, primary screen
![_247_Laya_SpcDrift screen](demos/screenshots/delphi/_247_Laya_SpcDrift_screen.jpg)

Laya Rigging — _248_Laya_Rigging, chart view
![_248_Laya_Rigging chart](demos/screenshots/delphi/_248_Laya_Rigging_chart.jpg)

Laya Rigging — _248_Laya_Rigging, primary screen
![_248_Laya_Rigging screen](demos/screenshots/delphi/_248_Laya_Rigging_screen.jpg)

Laya Roster — _249_Laya_Roster, chart view
![_249_Laya_Roster chart](demos/screenshots/delphi/_249_Laya_Roster_chart.jpg)

Laya Roster — _249_Laya_Roster, primary screen
![_249_Laya_Roster screen](demos/screenshots/delphi/_249_Laya_Roster_screen.jpg)

Laya Parking — _250_Laya_Parking, chart view
![_250_Laya_Parking chart](demos/screenshots/delphi/_250_Laya_Parking_chart.jpg)

Laya Parking — _250_Laya_Parking, primary screen
![_250_Laya_Parking screen](demos/screenshots/delphi/_250_Laya_Parking_screen.jpg)

Laya Lift — _251_Laya_Lift, chart view
![_251_Laya_Lift chart](demos/screenshots/delphi/_251_Laya_Lift_chart.jpg)

Laya Lift — _251_Laya_Lift, primary screen
![_251_Laya_Lift screen](demos/screenshots/delphi/_251_Laya_Lift_screen.jpg)

Laya Bus — _252_Laya_Bus, chart view
![_252_Laya_Bus chart](demos/screenshots/delphi/_252_Laya_Bus_chart.jpg)

Laya Bus — _252_Laya_Bus, primary screen
![_252_Laya_Bus screen](demos/screenshots/delphi/_252_Laya_Bus_screen.jpg)

Laya PublicFund — _253_Laya_PublicFund, chart view
![_253_Laya_PublicFund chart](demos/screenshots/delphi/_253_Laya_PublicFund_chart.jpg)

Laya PublicFund — _253_Laya_PublicFund, primary screen
![_253_Laya_PublicFund screen](demos/screenshots/delphi/_253_Laya_PublicFund_screen.jpg)

Laya Canteen — _254_Laya_Canteen, chart view
![_254_Laya_Canteen chart](demos/screenshots/delphi/_254_Laya_Canteen_chart.jpg)

Laya Canteen — _254_Laya_Canteen, primary screen
![_254_Laya_Canteen screen](demos/screenshots/delphi/_254_Laya_Canteen_screen.jpg)

Laya Parcel — _255_Laya_Parcel, chart view
![_255_Laya_Parcel chart](demos/screenshots/delphi/_255_Laya_Parcel_chart.jpg)

Laya Parcel — _255_Laya_Parcel, primary screen
![_255_Laya_Parcel screen](demos/screenshots/delphi/_255_Laya_Parcel_screen.jpg)

Laya RiceBowl — _256_Laya_RiceBowl, chart view
![_256_Laya_RiceBowl chart](demos/screenshots/delphi/_256_Laya_RiceBowl_chart.jpg)

Laya RiceBowl — _256_Laya_RiceBowl, primary screen
![_256_Laya_RiceBowl screen](demos/screenshots/delphi/_256_Laya_RiceBowl_screen.jpg)

Laya Scale — _257_Laya_Scale, chart view
![_257_Laya_Scale chart](demos/screenshots/delphi/_257_Laya_Scale_chart.jpg)

Laya Scale — _257_Laya_Scale, primary screen
![_257_Laya_Scale screen](demos/screenshots/delphi/_257_Laya_Scale_screen.jpg)

Laya Shelf — _258_Laya_Shelf, chart view
![_258_Laya_Shelf chart](demos/screenshots/delphi/_258_Laya_Shelf_chart.jpg)

Laya Shelf — _258_Laya_Shelf, primary screen
![_258_Laya_Shelf screen](demos/screenshots/delphi/_258_Laya_Shelf_screen.jpg)

Laya Charger — _259_Laya_Charger, chart view
![_259_Laya_Charger chart](demos/screenshots/delphi/_259_Laya_Charger_chart.jpg)

Laya Charger — _259_Laya_Charger, primary screen
![_259_Laya_Charger screen](demos/screenshots/delphi/_259_Laya_Charger_screen.jpg)

Laya Hiring — _260_Laya_Hiring, chart view
![_260_Laya_Hiring chart](demos/screenshots/delphi/_260_Laya_Hiring_chart.jpg)

Laya Hiring — _260_Laya_Hiring, primary screen
![_260_Laya_Hiring screen](demos/screenshots/delphi/_260_Laya_Hiring_screen.jpg)

Laya Bun — _261_Laya_Bun, chart view
![_261_Laya_Bun chart](demos/screenshots/delphi/_261_Laya_Bun_chart.jpg)

Laya Bun — _261_Laya_Bun, primary screen
![_261_Laya_Bun screen](demos/screenshots/delphi/_261_Laya_Bun_screen.jpg)

Laya ColdStore — _262_Laya_ColdStore, chart view
![_262_Laya_ColdStore chart](demos/screenshots/delphi/_262_Laya_ColdStore_chart.jpg)

Laya ColdStore — _262_Laya_ColdStore, primary screen
![_262_Laya_ColdStore screen](demos/screenshots/delphi/_262_Laya_ColdStore_screen.jpg)

Laya Parcel — _263_Laya_Parcel, chart view
![_263_Laya_Parcel chart](demos/screenshots/delphi/_263_Laya_Parcel_chart.jpg)

Laya Parcel — _263_Laya_Parcel, primary screen
![_263_Laya_Parcel screen](demos/screenshots/delphi/_263_Laya_Parcel_screen.jpg)

Laya Aging — _264_Laya_Aging, chart view
![_264_Laya_Aging chart](demos/screenshots/delphi/_264_Laya_Aging_chart.jpg)

Laya Aging — _264_Laya_Aging, primary screen
![_264_Laya_Aging screen](demos/screenshots/delphi/_264_Laya_Aging_screen.jpg)

Laya Villa — _265_Laya_Villa, chart view
![_265_Laya_Villa chart](demos/screenshots/delphi/_265_Laya_Villa_chart.jpg)

Laya Villa — _265_Laya_Villa, primary screen
![_265_Laya_Villa screen](demos/screenshots/delphi/_265_Laya_Villa_screen.jpg)

Laya Return — _266_Laya_Return, chart view
![_266_Laya_Return chart](demos/screenshots/delphi/_266_Laya_Return_chart.jpg)

Laya Return — _266_Laya_Return, primary screen
![_266_Laya_Return screen](demos/screenshots/delphi/_266_Laya_Return_screen.jpg)

Laya Sku — _267_Laya_Sku, chart view
![_267_Laya_Sku chart](demos/screenshots/delphi/_267_Laya_Sku_chart.jpg)

Laya Sku — _267_Laya_Sku, primary screen
![_267_Laya_Sku screen](demos/screenshots/delphi/_267_Laya_Sku_screen.jpg)

Laya Machinery — _268_Laya_Machinery, chart view
![_268_Laya_Machinery chart](demos/screenshots/delphi/_268_Laya_Machinery_chart.jpg)

Laya Machinery — _268_Laya_Machinery, primary screen
![_268_Laya_Machinery screen](demos/screenshots/delphi/_268_Laya_Machinery_screen.jpg)

Laya Oven — _269_Laya_Oven, chart view
![_269_Laya_Oven chart](demos/screenshots/delphi/_269_Laya_Oven_chart.jpg)

Laya Oven — _269_Laya_Oven, primary screen
![_269_Laya_Oven screen](demos/screenshots/delphi/_269_Laya_Oven_screen.jpg)

Laya Transfer — _270_Laya_Transfer, chart view
![_270_Laya_Transfer chart](demos/screenshots/delphi/_270_Laya_Transfer_chart.jpg)

Laya Transfer — _270_Laya_Transfer, primary screen
![_270_Laya_Transfer screen](demos/screenshots/delphi/_270_Laya_Transfer_screen.jpg)

Laya Radar — _271_Laya_Radar, chart view
![_271_Laya_Radar chart](demos/screenshots/delphi/_271_Laya_Radar_chart.jpg)

Laya Radar — _271_Laya_Radar, primary screen
![_271_Laya_Radar screen](demos/screenshots/delphi/_271_Laya_Radar_screen.jpg)

Laya UsedCar — _272_Laya_UsedCar, chart view
![_272_Laya_UsedCar chart](demos/screenshots/delphi/_272_Laya_UsedCar_chart.jpg)

Laya UsedCar — _272_Laya_UsedCar, primary screen
![_272_Laya_UsedCar screen](demos/screenshots/delphi/_272_Laya_UsedCar_screen.jpg)

Laya CashFan — _273_Laya_CashFan, chart view
![_273_Laya_CashFan chart](demos/screenshots/delphi/_273_Laya_CashFan_chart.jpg)

Laya CashFan — _273_Laya_CashFan, primary screen
![_273_Laya_CashFan screen](demos/screenshots/delphi/_273_Laya_CashFan_screen.jpg)

Laya Fulfill — _274_Laya_Fulfill, chart view
![_274_Laya_Fulfill chart](demos/screenshots/delphi/_274_Laya_Fulfill_chart.jpg)

Laya Fulfill — _274_Laya_Fulfill, primary screen
![_274_Laya_Fulfill screen](demos/screenshots/delphi/_274_Laya_Fulfill_screen.jpg)

Laya SupplyNet — _275_Laya_SupplyNet, chart view
![_275_Laya_SupplyNet chart](demos/screenshots/delphi/_275_Laya_SupplyNet_chart.jpg)

Laya SupplyNet — _275_Laya_SupplyNet, primary screen
![_275_Laya_SupplyNet screen](demos/screenshots/delphi/_275_Laya_SupplyNet_screen.jpg)

Laya StoreSlope — _276_Laya_StoreSlope, chart view
![_276_Laya_StoreSlope chart](demos/screenshots/delphi/_276_Laya_StoreSlope_chart.jpg)

Laya StoreSlope — _276_Laya_StoreSlope, primary screen
![_276_Laya_StoreSlope screen](demos/screenshots/delphi/_276_Laya_StoreSlope_screen.jpg)

Laya TernaryMix — _277_Laya_TernaryMix, chart view
![_277_Laya_TernaryMix chart](demos/screenshots/delphi/_277_Laya_TernaryMix_chart.jpg)

Laya TernaryMix — _277_Laya_TernaryMix, primary screen
![_277_Laya_TernaryMix screen](demos/screenshots/delphi/_277_Laya_TernaryMix_screen.jpg)

Laya Fishbone — _278_Laya_Fishbone, chart view
![_278_Laya_Fishbone chart](demos/screenshots/delphi/_278_Laya_Fishbone_chart.jpg)

Laya Fishbone — _278_Laya_Fishbone, primary screen
![_278_Laya_Fishbone screen](demos/screenshots/delphi/_278_Laya_Fishbone_screen.jpg)

Laya EarnedValue — _279_Laya_EarnedValue, chart view
![_279_Laya_EarnedValue chart](demos/screenshots/delphi/_279_Laya_EarnedValue_chart.jpg)

Laya EarnedValue — _279_Laya_EarnedValue, primary screen
![_279_Laya_EarnedValue screen](demos/screenshots/delphi/_279_Laya_EarnedValue_screen.jpg)

Laya Pareto — _280_Laya_Pareto, chart view
![_280_Laya_Pareto chart](demos/screenshots/delphi/_280_Laya_Pareto_chart.jpg)

Laya Pareto — _280_Laya_Pareto, primary screen
![_280_Laya_Pareto screen](demos/screenshots/delphi/_280_Laya_Pareto_screen.jpg)

Laya Capability — _281_Laya_Capability, chart view
![_281_Laya_Capability chart](demos/screenshots/delphi/_281_Laya_Capability_chart.jpg)

Laya Capability — _281_Laya_Capability, primary screen
![_281_Laya_Capability screen](demos/screenshots/delphi/_281_Laya_Capability_screen.jpg)

Laya RocCurve — _282_Laya_RocCurve, chart view
![_282_Laya_RocCurve chart](demos/screenshots/delphi/_282_Laya_RocCurve_chart.jpg)

Laya RocCurve — _282_Laya_RocCurve, primary screen
![_282_Laya_RocCurve screen](demos/screenshots/delphi/_282_Laya_RocCurve_screen.jpg)

Laya Bullet — _283_Laya_Bullet, chart view
![_283_Laya_Bullet chart](demos/screenshots/delphi/_283_Laya_Bullet_chart.jpg)

Laya Bullet — _283_Laya_Bullet, primary screen
![_283_Laya_Bullet screen](demos/screenshots/delphi/_283_Laya_Bullet_screen.jpg)

Laya Dumbbell — _284_Laya_Dumbbell, chart view
![_284_Laya_Dumbbell chart](demos/screenshots/delphi/_284_Laya_Dumbbell_chart.jpg)

Laya Dumbbell — _284_Laya_Dumbbell, primary screen
![_284_Laya_Dumbbell screen](demos/screenshots/delphi/_284_Laya_Dumbbell_screen.jpg)

Laya Cusum — _285_Laya_Cusum, chart view
![_285_Laya_Cusum chart](demos/screenshots/delphi/_285_Laya_Cusum_chart.jpg)

Laya Cusum — _285_Laya_Cusum, primary screen
![_285_Laya_Cusum screen](demos/screenshots/delphi/_285_Laya_Cusum_screen.jpg)

Laya Beeswarm — _286_Laya_Beeswarm, chart view
![_286_Laya_Beeswarm chart](demos/screenshots/delphi/_286_Laya_Beeswarm_chart.jpg)

Laya Beeswarm — _286_Laya_Beeswarm, primary screen
![_286_Laya_Beeswarm screen](demos/screenshots/delphi/_286_Laya_Beeswarm_screen.jpg)

Laya QQPlot — _287_Laya_QQPlot, chart view
![_287_Laya_QQPlot chart](demos/screenshots/delphi/_287_Laya_QQPlot_chart.jpg)

Laya QQPlot — _287_Laya_QQPlot, primary screen
![_287_Laya_QQPlot screen](demos/screenshots/delphi/_287_Laya_QQPlot_screen.jpg)

Laya ValueStream — _288_Laya_ValueStream, chart view
![_288_Laya_ValueStream chart](demos/screenshots/delphi/_288_Laya_ValueStream_chart.jpg)

Laya ValueStream — _288_Laya_ValueStream, primary screen
![_288_Laya_ValueStream screen](demos/screenshots/delphi/_288_Laya_ValueStream_screen.jpg)

Laya Sankey — _289_Laya_Sankey, chart view
![_289_Laya_Sankey chart](demos/screenshots/delphi/_289_Laya_Sankey_chart.jpg)

Laya Sankey — _289_Laya_Sankey, primary screen
![_289_Laya_Sankey screen](demos/screenshots/delphi/_289_Laya_Sankey_screen.jpg)

Laya DefectNet — _290_Laya_DefectNet, chart view
![_290_Laya_DefectNet chart](demos/screenshots/delphi/_290_Laya_DefectNet_chart.jpg)

Laya DefectNet — _290_Laya_DefectNet, primary screen
![_290_Laya_DefectNet screen](demos/screenshots/delphi/_290_Laya_DefectNet_screen.jpg)

Laya ClusterMap — _291_Laya_ClusterMap, chart view
![_291_Laya_ClusterMap chart](demos/screenshots/delphi/_291_Laya_ClusterMap_chart.jpg)

Laya ClusterMap — _291_Laya_ClusterMap, primary screen
![_291_Laya_ClusterMap screen](demos/screenshots/delphi/_291_Laya_ClusterMap_screen.jpg)

Laya Violin — _292_Laya_Violin, chart view
![_292_Laya_Violin chart](demos/screenshots/delphi/_292_Laya_Violin_chart.jpg)

Laya Violin — _292_Laya_Violin, primary screen
![_292_Laya_Violin screen](demos/screenshots/delphi/_292_Laya_Violin_screen.jpg)

Laya Euler — _293_Laya_Euler, chart view
![_293_Laya_Euler chart](demos/screenshots/delphi/_293_Laya_Euler_chart.jpg)

Laya Euler — _293_Laya_Euler, primary screen
![_293_Laya_Euler screen](demos/screenshots/delphi/_293_Laya_Euler_screen.jpg)

Laya FanChart — _294_Laya_FanChart, chart view
![_294_Laya_FanChart chart](demos/screenshots/delphi/_294_Laya_FanChart_chart.jpg)

Laya FanChart — _294_Laya_FanChart, primary screen
![_294_Laya_FanChart screen](demos/screenshots/delphi/_294_Laya_FanChart_screen.jpg)

Laya ParCoord — _295_Laya_ParCoord, chart view
![_295_Laya_ParCoord chart](demos/screenshots/delphi/_295_Laya_ParCoord_chart.jpg)

Laya ParCoord — _295_Laya_ParCoord, primary screen
![_295_Laya_ParCoord screen](demos/screenshots/delphi/_295_Laya_ParCoord_screen.jpg)

Laya TreeMap — _296_Laya_TreeMap, chart view
![_296_Laya_TreeMap chart](demos/screenshots/delphi/_296_Laya_TreeMap_chart.jpg)

Laya TreeMap — _296_Laya_TreeMap, primary screen
![_296_Laya_TreeMap screen](demos/screenshots/delphi/_296_Laya_TreeMap_screen.jpg)

Laya AcfDiag — _297_Laya_AcfDiag, chart view
![_297_Laya_AcfDiag chart](demos/screenshots/delphi/_297_Laya_AcfDiag_chart.jpg)

Laya AcfDiag — _297_Laya_AcfDiag, primary screen
![_297_Laya_AcfDiag screen](demos/screenshots/delphi/_297_Laya_AcfDiag_screen.jpg)

Laya Waterfall — _298_Laya_Waterfall, chart view
![_298_Laya_Waterfall chart](demos/screenshots/delphi/_298_Laya_Waterfall_chart.jpg)

Laya Waterfall — _298_Laya_Waterfall, primary screen
![_298_Laya_Waterfall screen](demos/screenshots/delphi/_298_Laya_Waterfall_screen.jpg)

Laya Calendar — _299_Laya_Calendar, chart view
![_299_Laya_Calendar chart](demos/screenshots/delphi/_299_Laya_Calendar_chart.jpg)

Laya Calendar — _299_Laya_Calendar, primary screen
![_299_Laya_Calendar screen](demos/screenshots/delphi/_299_Laya_Calendar_screen.jpg)

Laya Survival — _300_Laya_Survival, chart view
![_300_Laya_Survival chart](demos/screenshots/delphi/_300_Laya_Survival_chart.jpg)

Laya Survival — _300_Laya_Survival, primary screen
![_300_Laya_Survival screen](demos/screenshots/delphi/_300_Laya_Survival_screen.jpg)

### Lazarus LCL suite (435 images)

Laya Triage (LCL) — _176_Laya_Triage_LCL, narrow layout
![_176_Laya_Triage_LCL narrow](demos/screenshots/lazarus/_176_Laya_Triage_LCL_narrow.jpg)

Laya Triage (LCL) — _176_Laya_Triage_LCL, primary screen
![_176_Laya_Triage_LCL screen](demos/screenshots/lazarus/_176_Laya_Triage_LCL_screen.jpg)

Laya Triage (LCL) — _176_Laya_Triage_LCL, wide layout
![_176_Laya_Triage_LCL wide](demos/screenshots/lazarus/_176_Laya_Triage_LCL_wide.jpg)

Laya Moderation (LCL) — _177_Laya_Moderation_LCL, narrow layout
![_177_Laya_Moderation_LCL narrow](demos/screenshots/lazarus/_177_Laya_Moderation_LCL_narrow.jpg)

Laya Moderation (LCL) — _177_Laya_Moderation_LCL, primary screen
![_177_Laya_Moderation_LCL screen](demos/screenshots/lazarus/_177_Laya_Moderation_LCL_screen.jpg)

Laya Moderation (LCL) — _177_Laya_Moderation_LCL, wide layout
![_177_Laya_Moderation_LCL wide](demos/screenshots/lazarus/_177_Laya_Moderation_LCL_wide.jpg)

Laya Batch (LCL) — _178_Laya_Batch_LCL, narrow layout
![_178_Laya_Batch_LCL narrow](demos/screenshots/lazarus/_178_Laya_Batch_LCL_narrow.jpg)

Laya Batch (LCL) — _178_Laya_Batch_LCL, primary screen
![_178_Laya_Batch_LCL screen](demos/screenshots/lazarus/_178_Laya_Batch_LCL_screen.jpg)

Laya Batch (LCL) — _178_Laya_Batch_LCL, wide layout
![_178_Laya_Batch_LCL wide](demos/screenshots/lazarus/_178_Laya_Batch_LCL_wide.jpg)

Laya Health (LCL) — _179_Laya_Health_LCL, narrow layout
![_179_Laya_Health_LCL narrow](demos/screenshots/lazarus/_179_Laya_Health_LCL_narrow.jpg)

Laya Health (LCL) — _179_Laya_Health_LCL, primary screen
![_179_Laya_Health_LCL screen](demos/screenshots/lazarus/_179_Laya_Health_LCL_screen.jpg)

Laya Health (LCL) — _179_Laya_Health_LCL, wide layout
![_179_Laya_Health_LCL wide](demos/screenshots/lazarus/_179_Laya_Health_LCL_wide.jpg)

Laya Gov Dispatch (LCL) — _180_Laya_Gov_Dispatch_LCL, narrow layout
![_180_Laya_Gov_Dispatch_LCL narrow](demos/screenshots/lazarus/_180_Laya_Gov_Dispatch_LCL_narrow.jpg)

Laya Gov Dispatch (LCL) — _180_Laya_Gov_Dispatch_LCL, primary screen
![_180_Laya_Gov_Dispatch_LCL screen](demos/screenshots/lazarus/_180_Laya_Gov_Dispatch_LCL_screen.jpg)

Laya Gov Dispatch (LCL) — _180_Laya_Gov_Dispatch_LCL, wide layout
![_180_Laya_Gov_Dispatch_LCL wide](demos/screenshots/lazarus/_180_Laya_Gov_Dispatch_LCL_wide.jpg)

Laya Industry Suite (LCL) — _181_Laya_Industry_Suite_LCL, narrow layout
![_181_Laya_Industry_Suite_LCL narrow](demos/screenshots/lazarus/_181_Laya_Industry_Suite_LCL_narrow.jpg)

Laya Industry Suite (LCL) — _181_Laya_Industry_Suite_LCL, primary screen
![_181_Laya_Industry_Suite_LCL screen](demos/screenshots/lazarus/_181_Laya_Industry_Suite_LCL_screen.jpg)

Laya Industry Suite (LCL) — _181_Laya_Industry_Suite_LCL, wide layout
![_181_Laya_Industry_Suite_LCL wide](demos/screenshots/lazarus/_181_Laya_Industry_Suite_LCL_wide.jpg)

Laya Email (LCL) — _182_Laya_Email_LCL, narrow layout
![_182_Laya_Email_LCL narrow](demos/screenshots/lazarus/_182_Laya_Email_LCL_narrow.jpg)

Laya Email (LCL) — _182_Laya_Email_LCL, primary screen
![_182_Laya_Email_LCL screen](demos/screenshots/lazarus/_182_Laya_Email_LCL_screen.jpg)

Laya Email (LCL) — _182_Laya_Email_LCL, wide layout
![_182_Laya_Email_LCL wide](demos/screenshots/lazarus/_182_Laya_Email_LCL_wide.jpg)

Laya Sentiment (LCL) — _183_Laya_Sentiment_LCL, narrow layout
![_183_Laya_Sentiment_LCL narrow](demos/screenshots/lazarus/_183_Laya_Sentiment_LCL_narrow.jpg)

Laya Sentiment (LCL) — _183_Laya_Sentiment_LCL, primary screen
![_183_Laya_Sentiment_LCL screen](demos/screenshots/lazarus/_183_Laya_Sentiment_LCL_screen.jpg)

Laya Sentiment (LCL) — _183_Laya_Sentiment_LCL, wide layout
![_183_Laya_Sentiment_LCL wide](demos/screenshots/lazarus/_183_Laya_Sentiment_LCL_wide.jpg)

Laya Calibration (LCL) — _184_Laya_Calibration_LCL, narrow layout
![_184_Laya_Calibration_LCL narrow](demos/screenshots/lazarus/_184_Laya_Calibration_LCL_narrow.jpg)

Laya Calibration (LCL) — _184_Laya_Calibration_LCL, primary screen
![_184_Laya_Calibration_LCL screen](demos/screenshots/lazarus/_184_Laya_Calibration_LCL_screen.jpg)

Laya Calibration (LCL) — _184_Laya_Calibration_LCL, wide layout
![_184_Laya_Calibration_LCL wide](demos/screenshots/lazarus/_184_Laya_Calibration_LCL_wide.jpg)

Laya Confusion (LCL) — _185_Laya_Confusion_LCL, narrow layout
![_185_Laya_Confusion_LCL narrow](demos/screenshots/lazarus/_185_Laya_Confusion_LCL_narrow.jpg)

Laya Confusion (LCL) — _185_Laya_Confusion_LCL, primary screen
![_185_Laya_Confusion_LCL screen](demos/screenshots/lazarus/_185_Laya_Confusion_LCL_screen.jpg)

Laya Confusion (LCL) — _185_Laya_Confusion_LCL, wide layout
![_185_Laya_Confusion_LCL wide](demos/screenshots/lazarus/_185_Laya_Confusion_LCL_wide.jpg)

Laya Threshold (LCL) — _186_Laya_Threshold_LCL, narrow layout
![_186_Laya_Threshold_LCL narrow](demos/screenshots/lazarus/_186_Laya_Threshold_LCL_narrow.jpg)

Laya Threshold (LCL) — _186_Laya_Threshold_LCL, primary screen
![_186_Laya_Threshold_LCL screen](demos/screenshots/lazarus/_186_Laya_Threshold_LCL_screen.jpg)

Laya Threshold (LCL) — _186_Laya_Threshold_LCL, wide layout
![_186_Laya_Threshold_LCL wide](demos/screenshots/lazarus/_186_Laya_Threshold_LCL_wide.jpg)

Laya Ordinal (LCL) — _187_Laya_Ordinal_LCL, narrow layout
![_187_Laya_Ordinal_LCL narrow](demos/screenshots/lazarus/_187_Laya_Ordinal_LCL_narrow.jpg)

Laya Ordinal (LCL) — _187_Laya_Ordinal_LCL, primary screen
![_187_Laya_Ordinal_LCL screen](demos/screenshots/lazarus/_187_Laya_Ordinal_LCL_screen.jpg)

Laya Ordinal (LCL) — _187_Laya_Ordinal_LCL, wide layout
![_187_Laya_Ordinal_LCL wide](demos/screenshots/lazarus/_187_Laya_Ordinal_LCL_wide.jpg)

Laya PersonaKappa (LCL) — _188_Laya_PersonaKappa_LCL, narrow layout
![_188_Laya_PersonaKappa_LCL narrow](demos/screenshots/lazarus/_188_Laya_PersonaKappa_LCL_narrow.jpg)

Laya PersonaKappa (LCL) — _188_Laya_PersonaKappa_LCL, primary screen
![_188_Laya_PersonaKappa_LCL screen](demos/screenshots/lazarus/_188_Laya_PersonaKappa_LCL_screen.jpg)

Laya PersonaKappa (LCL) — _188_Laya_PersonaKappa_LCL, wide layout
![_188_Laya_PersonaKappa_LCL wide](demos/screenshots/lazarus/_188_Laya_PersonaKappa_LCL_wide.jpg)

Laya PharmaBE (LCL) — _189_Laya_PharmaBE_LCL, narrow layout
![_189_Laya_PharmaBE_LCL narrow](demos/screenshots/lazarus/_189_Laya_PharmaBE_LCL_narrow.jpg)

Laya PharmaBE (LCL) — _189_Laya_PharmaBE_LCL, primary screen
![_189_Laya_PharmaBE_LCL screen](demos/screenshots/lazarus/_189_Laya_PharmaBE_LCL_screen.jpg)

Laya PharmaBE (LCL) — _189_Laya_PharmaBE_LCL, wide layout
![_189_Laya_PharmaBE_LCL wide](demos/screenshots/lazarus/_189_Laya_PharmaBE_LCL_wide.jpg)

Laya SpcCapability (LCL) — _190_Laya_SpcCapability_LCL, narrow layout
![_190_Laya_SpcCapability_LCL narrow](demos/screenshots/lazarus/_190_Laya_SpcCapability_LCL_narrow.jpg)

Laya SpcCapability (LCL) — _190_Laya_SpcCapability_LCL, primary screen
![_190_Laya_SpcCapability_LCL screen](demos/screenshots/lazarus/_190_Laya_SpcCapability_LCL_screen.jpg)

Laya SpcCapability (LCL) — _190_Laya_SpcCapability_LCL, wide layout
![_190_Laya_SpcCapability_LCL wide](demos/screenshots/lazarus/_190_Laya_SpcCapability_LCL_wide.jpg)

Laya Survival (LCL) — _191_Laya_Survival_LCL, narrow layout
![_191_Laya_Survival_LCL narrow](demos/screenshots/lazarus/_191_Laya_Survival_LCL_narrow.jpg)

Laya Survival (LCL) — _191_Laya_Survival_LCL, primary screen
![_191_Laya_Survival_LCL screen](demos/screenshots/lazarus/_191_Laya_Survival_LCL_screen.jpg)

Laya Survival (LCL) — _191_Laya_Survival_LCL, wide layout
![_191_Laya_Survival_LCL wide](demos/screenshots/lazarus/_191_Laya_Survival_LCL_wide.jpg)

Laya CreditPD (LCL) — _192_Laya_CreditPD_LCL, narrow layout
![_192_Laya_CreditPD_LCL narrow](demos/screenshots/lazarus/_192_Laya_CreditPD_LCL_narrow.jpg)

Laya CreditPD (LCL) — _192_Laya_CreditPD_LCL, primary screen
![_192_Laya_CreditPD_LCL screen](demos/screenshots/lazarus/_192_Laya_CreditPD_LCL_screen.jpg)

Laya CreditPD (LCL) — _192_Laya_CreditPD_LCL, wide layout
![_192_Laya_CreditPD_LCL wide](demos/screenshots/lazarus/_192_Laya_CreditPD_LCL_wide.jpg)

Laya ReliabilityWeibull (LCL) — _193_Laya_ReliabilityWeibull_LCL, narrow layout
![_193_Laya_ReliabilityWeibull_LCL narrow](demos/screenshots/lazarus/_193_Laya_ReliabilityWeibull_LCL_narrow.jpg)

Laya ReliabilityWeibull (LCL) — _193_Laya_ReliabilityWeibull_LCL, primary screen
![_193_Laya_ReliabilityWeibull_LCL screen](demos/screenshots/lazarus/_193_Laya_ReliabilityWeibull_LCL_screen.jpg)

Laya ReliabilityWeibull (LCL) — _193_Laya_ReliabilityWeibull_LCL, wide layout
![_193_Laya_ReliabilityWeibull_LCL wide](demos/screenshots/lazarus/_193_Laya_ReliabilityWeibull_LCL_wide.jpg)

Laya AqlSampling (LCL) — _194_Laya_AqlSampling_LCL, narrow layout
![_194_Laya_AqlSampling_LCL narrow](demos/screenshots/lazarus/_194_Laya_AqlSampling_LCL_narrow.jpg)

Laya AqlSampling (LCL) — _194_Laya_AqlSampling_LCL, primary screen
![_194_Laya_AqlSampling_LCL screen](demos/screenshots/lazarus/_194_Laya_AqlSampling_LCL_screen.jpg)

Laya AqlSampling (LCL) — _194_Laya_AqlSampling_LCL, wide layout
![_194_Laya_AqlSampling_LCL wide](demos/screenshots/lazarus/_194_Laya_AqlSampling_LCL_wide.jpg)

Laya ErlangC (LCL) — _195_Laya_ErlangC_LCL, narrow layout
![_195_Laya_ErlangC_LCL narrow](demos/screenshots/lazarus/_195_Laya_ErlangC_LCL_narrow.jpg)

Laya ErlangC (LCL) — _195_Laya_ErlangC_LCL, primary screen
![_195_Laya_ErlangC_LCL screen](demos/screenshots/lazarus/_195_Laya_ErlangC_LCL_screen.jpg)

Laya ErlangC (LCL) — _195_Laya_ErlangC_LCL, wide layout
![_195_Laya_ErlangC_LCL wide](demos/screenshots/lazarus/_195_Laya_ErlangC_LCL_wide.jpg)

Laya DoseResponse (LCL) — _196_Laya_DoseResponse_LCL, narrow layout
![_196_Laya_DoseResponse_LCL narrow](demos/screenshots/lazarus/_196_Laya_DoseResponse_LCL_narrow.jpg)

Laya DoseResponse (LCL) — _196_Laya_DoseResponse_LCL, primary screen
![_196_Laya_DoseResponse_LCL screen](demos/screenshots/lazarus/_196_Laya_DoseResponse_LCL_screen.jpg)

Laya DoseResponse (LCL) — _196_Laya_DoseResponse_LCL, wide layout
![_196_Laya_DoseResponse_LCL wide](demos/screenshots/lazarus/_196_Laya_DoseResponse_LCL_wide.jpg)

Laya MonteCarloPert (LCL) — _197_Laya_MonteCarloPert_LCL, narrow layout
![_197_Laya_MonteCarloPert_LCL narrow](demos/screenshots/lazarus/_197_Laya_MonteCarloPert_LCL_narrow.jpg)

Laya MonteCarloPert (LCL) — _197_Laya_MonteCarloPert_LCL, primary screen
![_197_Laya_MonteCarloPert_LCL screen](demos/screenshots/lazarus/_197_Laya_MonteCarloPert_LCL_screen.jpg)

Laya MonteCarloPert (LCL) — _197_Laya_MonteCarloPert_LCL, wide layout
![_197_Laya_MonteCarloPert_LCL wide](demos/screenshots/lazarus/_197_Laya_MonteCarloPert_LCL_wide.jpg)

Laya ClaimTriage (LCL) — _198_Laya_ClaimTriage_LCL, narrow layout
![_198_Laya_ClaimTriage_LCL narrow](demos/screenshots/lazarus/_198_Laya_ClaimTriage_LCL_narrow.jpg)

Laya ClaimTriage (LCL) — _198_Laya_ClaimTriage_LCL, primary screen
![_198_Laya_ClaimTriage_LCL screen](demos/screenshots/lazarus/_198_Laya_ClaimTriage_LCL_screen.jpg)

Laya ClaimTriage (LCL) — _198_Laya_ClaimTriage_LCL, wide layout
![_198_Laya_ClaimTriage_LCL wide](demos/screenshots/lazarus/_198_Laya_ClaimTriage_LCL_wide.jpg)

Laya StreamSpc (LCL) — _199_Laya_StreamSpc_LCL, narrow layout
![_199_Laya_StreamSpc_LCL narrow](demos/screenshots/lazarus/_199_Laya_StreamSpc_LCL_narrow.jpg)

Laya StreamSpc (LCL) — _199_Laya_StreamSpc_LCL, primary screen
![_199_Laya_StreamSpc_LCL screen](demos/screenshots/lazarus/_199_Laya_StreamSpc_LCL_screen.jpg)

Laya StreamSpc (LCL) — _199_Laya_StreamSpc_LCL, wide layout
![_199_Laya_StreamSpc_LCL wide](demos/screenshots/lazarus/_199_Laya_StreamSpc_LCL_wide.jpg)

Laya MethodAgree (LCL) — _200_Laya_MethodAgree_LCL, narrow layout
![_200_Laya_MethodAgree_LCL narrow](demos/screenshots/lazarus/_200_Laya_MethodAgree_LCL_narrow.jpg)

Laya MethodAgree (LCL) — _200_Laya_MethodAgree_LCL, primary screen
![_200_Laya_MethodAgree_LCL screen](demos/screenshots/lazarus/_200_Laya_MethodAgree_LCL_screen.jpg)

Laya MethodAgree (LCL) — _200_Laya_MethodAgree_LCL, wide layout
![_200_Laya_MethodAgree_LCL wide](demos/screenshots/lazarus/_200_Laya_MethodAgree_LCL_wide.jpg)

Laya StatConsole (LCL) — _201_Laya_StatConsole_LCL, narrow layout
![_201_Laya_StatConsole_LCL narrow](demos/screenshots/lazarus/_201_Laya_StatConsole_LCL_narrow.jpg)

Laya StatConsole (LCL) — _201_Laya_StatConsole_LCL, primary screen
![_201_Laya_StatConsole_LCL screen](demos/screenshots/lazarus/_201_Laya_StatConsole_LCL_screen.jpg)

Laya StatConsole (LCL) — _201_Laya_StatConsole_LCL, wide layout
![_201_Laya_StatConsole_LCL wide](demos/screenshots/lazarus/_201_Laya_StatConsole_LCL_wide.jpg)

Laya CreditScorecard (LCL) — _202_Laya_CreditScorecard_LCL, narrow layout
![_202_Laya_CreditScorecard_LCL narrow](demos/screenshots/lazarus/_202_Laya_CreditScorecard_LCL_narrow.jpg)

Laya CreditScorecard (LCL) — _202_Laya_CreditScorecard_LCL, primary screen
![_202_Laya_CreditScorecard_LCL screen](demos/screenshots/lazarus/_202_Laya_CreditScorecard_LCL_screen.jpg)

Laya CreditScorecard (LCL) — _202_Laya_CreditScorecard_LCL, wide layout
![_202_Laya_CreditScorecard_LCL wide](demos/screenshots/lazarus/_202_Laya_CreditScorecard_LCL_wide.jpg)

Laya ColdChainWall (LCL) — _203_Laya_ColdChainWall_LCL, narrow layout
![_203_Laya_ColdChainWall_LCL narrow](demos/screenshots/lazarus/_203_Laya_ColdChainWall_LCL_narrow.jpg)

Laya ColdChainWall (LCL) — _203_Laya_ColdChainWall_LCL, primary screen
![_203_Laya_ColdChainWall_LCL screen](demos/screenshots/lazarus/_203_Laya_ColdChainWall_LCL_screen.jpg)

Laya ColdChainWall (LCL) — _203_Laya_ColdChainWall_LCL, wide layout
![_203_Laya_ColdChainWall_LCL wide](demos/screenshots/lazarus/_203_Laya_ColdChainWall_LCL_wide.jpg)

Laya PickRoute (LCL) — _204_Laya_PickRoute_LCL, narrow layout
![_204_Laya_PickRoute_LCL narrow](demos/screenshots/lazarus/_204_Laya_PickRoute_LCL_narrow.jpg)

Laya PickRoute (LCL) — _204_Laya_PickRoute_LCL, primary screen
![_204_Laya_PickRoute_LCL screen](demos/screenshots/lazarus/_204_Laya_PickRoute_LCL_screen.jpg)

Laya PickRoute (LCL) — _204_Laya_PickRoute_LCL, wide layout
![_204_Laya_PickRoute_LCL wide](demos/screenshots/lazarus/_204_Laya_PickRoute_LCL_wide.jpg)

Laya ClinicQueue (LCL) — _205_Laya_ClinicQueue_LCL, narrow layout
![_205_Laya_ClinicQueue_LCL narrow](demos/screenshots/lazarus/_205_Laya_ClinicQueue_LCL_narrow.jpg)

Laya ClinicQueue (LCL) — _205_Laya_ClinicQueue_LCL, primary screen
![_205_Laya_ClinicQueue_LCL screen](demos/screenshots/lazarus/_205_Laya_ClinicQueue_LCL_screen.jpg)

Laya ClinicQueue (LCL) — _205_Laya_ClinicQueue_LCL, wide layout
![_205_Laya_ClinicQueue_LCL wide](demos/screenshots/lazarus/_205_Laya_ClinicQueue_LCL_wide.jpg)

Laya SupplierRisk (LCL) — _206_Laya_SupplierRisk_LCL, narrow layout
![_206_Laya_SupplierRisk_LCL narrow](demos/screenshots/lazarus/_206_Laya_SupplierRisk_LCL_narrow.jpg)

Laya SupplierRisk (LCL) — _206_Laya_SupplierRisk_LCL, primary screen
![_206_Laya_SupplierRisk_LCL screen](demos/screenshots/lazarus/_206_Laya_SupplierRisk_LCL_screen.jpg)

Laya SupplierRisk (LCL) — _206_Laya_SupplierRisk_LCL, wide layout
![_206_Laya_SupplierRisk_LCL wide](demos/screenshots/lazarus/_206_Laya_SupplierRisk_LCL_wide.jpg)

Laya MarginBridge (LCL) — _207_Laya_MarginBridge_LCL, narrow layout
![_207_Laya_MarginBridge_LCL narrow](demos/screenshots/lazarus/_207_Laya_MarginBridge_LCL_narrow.jpg)

Laya MarginBridge (LCL) — _207_Laya_MarginBridge_LCL, primary screen
![_207_Laya_MarginBridge_LCL screen](demos/screenshots/lazarus/_207_Laya_MarginBridge_LCL_screen.jpg)

Laya MarginBridge (LCL) — _207_Laya_MarginBridge_LCL, wide layout
![_207_Laya_MarginBridge_LCL wide](demos/screenshots/lazarus/_207_Laya_MarginBridge_LCL_wide.jpg)

Laya CutNest (LCL) — _208_Laya_CutNest_LCL, narrow layout
![_208_Laya_CutNest_LCL narrow](demos/screenshots/lazarus/_208_Laya_CutNest_LCL_narrow.jpg)

Laya CutNest (LCL) — _208_Laya_CutNest_LCL, primary screen
![_208_Laya_CutNest_LCL screen](demos/screenshots/lazarus/_208_Laya_CutNest_LCL_screen.jpg)

Laya CutNest (LCL) — _208_Laya_CutNest_LCL, wide layout
![_208_Laya_CutNest_LCL wide](demos/screenshots/lazarus/_208_Laya_CutNest_LCL_wide.jpg)

Laya RouteReplay (LCL) — _209_Laya_RouteReplay_LCL, narrow layout
![_209_Laya_RouteReplay_LCL narrow](demos/screenshots/lazarus/_209_Laya_RouteReplay_LCL_narrow.jpg)

Laya RouteReplay (LCL) — _209_Laya_RouteReplay_LCL, primary screen
![_209_Laya_RouteReplay_LCL screen](demos/screenshots/lazarus/_209_Laya_RouteReplay_LCL_screen.jpg)

Laya RouteReplay (LCL) — _209_Laya_RouteReplay_LCL, wide layout
![_209_Laya_RouteReplay_LCL wide](demos/screenshots/lazarus/_209_Laya_RouteReplay_LCL_wide.jpg)

Laya FlowBottleneck (LCL) — _210_Laya_FlowBottleneck_LCL, narrow layout
![_210_Laya_FlowBottleneck_LCL narrow](demos/screenshots/lazarus/_210_Laya_FlowBottleneck_LCL_narrow.jpg)

Laya FlowBottleneck (LCL) — _210_Laya_FlowBottleneck_LCL, primary screen
![_210_Laya_FlowBottleneck_LCL screen](demos/screenshots/lazarus/_210_Laya_FlowBottleneck_LCL_screen.jpg)

Laya FlowBottleneck (LCL) — _210_Laya_FlowBottleneck_LCL, wide layout
![_210_Laya_FlowBottleneck_LCL wide](demos/screenshots/lazarus/_210_Laya_FlowBottleneck_LCL_wide.jpg)

Laya FabricInsp (LCL) — _211_Laya_FabricInsp_LCL, narrow layout
![_211_Laya_FabricInsp_LCL narrow](demos/screenshots/lazarus/_211_Laya_FabricInsp_LCL_narrow.jpg)

Laya FabricInsp (LCL) — _211_Laya_FabricInsp_LCL, primary screen
![_211_Laya_FabricInsp_LCL screen](demos/screenshots/lazarus/_211_Laya_FabricInsp_LCL_screen.jpg)

Laya FabricInsp (LCL) — _211_Laya_FabricInsp_LCL, wide layout
![_211_Laya_FabricInsp_LCL wide](demos/screenshots/lazarus/_211_Laya_FabricInsp_LCL_wide.jpg)

Laya UTScan (LCL) — _212_Laya_UTScan_LCL, narrow layout
![_212_Laya_UTScan_LCL narrow](demos/screenshots/lazarus/_212_Laya_UTScan_LCL_narrow.jpg)

Laya UTScan (LCL) — _212_Laya_UTScan_LCL, primary screen
![_212_Laya_UTScan_LCL screen](demos/screenshots/lazarus/_212_Laya_UTScan_LCL_screen.jpg)

Laya UTScan (LCL) — _212_Laya_UTScan_LCL, wide layout
![_212_Laya_UTScan_LCL wide](demos/screenshots/lazarus/_212_Laya_UTScan_LCL_wide.jpg)

Laya PrintRegister (LCL) — _213_Laya_PrintRegister_LCL, narrow layout
![_213_Laya_PrintRegister_LCL narrow](demos/screenshots/lazarus/_213_Laya_PrintRegister_LCL_narrow.jpg)

Laya PrintRegister (LCL) — _213_Laya_PrintRegister_LCL, primary screen
![_213_Laya_PrintRegister_LCL screen](demos/screenshots/lazarus/_213_Laya_PrintRegister_LCL_screen.jpg)

Laya PrintRegister (LCL) — _213_Laya_PrintRegister_LCL, wide layout
![_213_Laya_PrintRegister_LCL wide](demos/screenshots/lazarus/_213_Laya_PrintRegister_LCL_wide.jpg)

Laya InjMold (LCL) — _214_Laya_InjMold_LCL, narrow layout
![_214_Laya_InjMold_LCL narrow](demos/screenshots/lazarus/_214_Laya_InjMold_LCL_narrow.jpg)

Laya InjMold (LCL) — _214_Laya_InjMold_LCL, primary screen
![_214_Laya_InjMold_LCL screen](demos/screenshots/lazarus/_214_Laya_InjMold_LCL_screen.jpg)

Laya InjMold (LCL) — _214_Laya_InjMold_LCL, wide layout
![_214_Laya_InjMold_LCL wide](demos/screenshots/lazarus/_214_Laya_InjMold_LCL_wide.jpg)

Laya StoneBook (LCL) — _215_Laya_StoneBook_LCL, narrow layout
![_215_Laya_StoneBook_LCL narrow](demos/screenshots/lazarus/_215_Laya_StoneBook_LCL_narrow.jpg)

Laya StoneBook (LCL) — _215_Laya_StoneBook_LCL, primary screen
![_215_Laya_StoneBook_LCL screen](demos/screenshots/lazarus/_215_Laya_StoneBook_LCL_screen.jpg)

Laya StoneBook (LCL) — _215_Laya_StoneBook_LCL, wide layout
![_215_Laya_StoneBook_LCL wide](demos/screenshots/lazarus/_215_Laya_StoneBook_LCL_wide.jpg)

Laya GrainSize (LCL) — _216_Laya_GrainSize_LCL, narrow layout
![_216_Laya_GrainSize_LCL narrow](demos/screenshots/lazarus/_216_Laya_GrainSize_LCL_narrow.jpg)

Laya GrainSize (LCL) — _216_Laya_GrainSize_LCL, primary screen
![_216_Laya_GrainSize_LCL screen](demos/screenshots/lazarus/_216_Laya_GrainSize_LCL_screen.jpg)

Laya GrainSize (LCL) — _216_Laya_GrainSize_LCL, wide layout
![_216_Laya_GrainSize_LCL wide](demos/screenshots/lazarus/_216_Laya_GrainSize_LCL_wide.jpg)

Laya RelayCoord (LCL) — _217_Laya_RelayCoord_LCL, narrow layout
![_217_Laya_RelayCoord_LCL narrow](demos/screenshots/lazarus/_217_Laya_RelayCoord_LCL_narrow.jpg)

Laya RelayCoord (LCL) — _217_Laya_RelayCoord_LCL, primary screen
![_217_Laya_RelayCoord_LCL screen](demos/screenshots/lazarus/_217_Laya_RelayCoord_LCL_screen.jpg)

Laya RelayCoord (LCL) — _217_Laya_RelayCoord_LCL, wide layout
![_217_Laya_RelayCoord_LCL wide](demos/screenshots/lazarus/_217_Laya_RelayCoord_LCL_wide.jpg)

Laya BlendFormula (LCL) — _218_Laya_BlendFormula_LCL, narrow layout
![_218_Laya_BlendFormula_LCL narrow](demos/screenshots/lazarus/_218_Laya_BlendFormula_LCL_narrow.jpg)

Laya BlendFormula (LCL) — _218_Laya_BlendFormula_LCL, primary screen
![_218_Laya_BlendFormula_LCL screen](demos/screenshots/lazarus/_218_Laya_BlendFormula_LCL_screen.jpg)

Laya BlendFormula (LCL) — _218_Laya_BlendFormula_LCL, wide layout
![_218_Laya_BlendFormula_LCL wide](demos/screenshots/lazarus/_218_Laya_BlendFormula_LCL_wide.jpg)

Laya ColdDock (LCL) — _219_Laya_ColdDock_LCL, narrow layout
![_219_Laya_ColdDock_LCL narrow](demos/screenshots/lazarus/_219_Laya_ColdDock_LCL_narrow.jpg)

Laya ColdDock (LCL) — _219_Laya_ColdDock_LCL, primary screen
![_219_Laya_ColdDock_LCL screen](demos/screenshots/lazarus/_219_Laya_ColdDock_LCL_screen.jpg)

Laya ColdDock (LCL) — _219_Laya_ColdDock_LCL, wide layout
![_219_Laya_ColdDock_LCL wide](demos/screenshots/lazarus/_219_Laya_ColdDock_LCL_wide.jpg)

Laya Sterilizer (LCL) — _220_Laya_Sterilizer_LCL, narrow layout
![_220_Laya_Sterilizer_LCL narrow](demos/screenshots/lazarus/_220_Laya_Sterilizer_LCL_narrow.jpg)

Laya Sterilizer (LCL) — _220_Laya_Sterilizer_LCL, primary screen
![_220_Laya_Sterilizer_LCL screen](demos/screenshots/lazarus/_220_Laya_Sterilizer_LCL_screen.jpg)

Laya Sterilizer (LCL) — _220_Laya_Sterilizer_LCL, wide layout
![_220_Laya_Sterilizer_LCL wide](demos/screenshots/lazarus/_220_Laya_Sterilizer_LCL_wide.jpg)

Laya PumpMix (LCL) — _221_Laya_PumpMix_LCL, narrow layout
![_221_Laya_PumpMix_LCL narrow](demos/screenshots/lazarus/_221_Laya_PumpMix_LCL_narrow.jpg)

Laya PumpMix (LCL) — _221_Laya_PumpMix_LCL, primary screen
![_221_Laya_PumpMix_LCL screen](demos/screenshots/lazarus/_221_Laya_PumpMix_LCL_screen.jpg)

Laya PumpMix (LCL) — _221_Laya_PumpMix_LCL, wide layout
![_221_Laya_PumpMix_LCL wide](demos/screenshots/lazarus/_221_Laya_PumpMix_LCL_wide.jpg)

Laya RotorBalance (LCL) — _222_Laya_RotorBalance_LCL, narrow layout
![_222_Laya_RotorBalance_LCL narrow](demos/screenshots/lazarus/_222_Laya_RotorBalance_LCL_narrow.jpg)

Laya RotorBalance (LCL) — _222_Laya_RotorBalance_LCL, primary screen
![_222_Laya_RotorBalance_LCL screen](demos/screenshots/lazarus/_222_Laya_RotorBalance_LCL_screen.jpg)

Laya RotorBalance (LCL) — _222_Laya_RotorBalance_LCL, wide layout
![_222_Laya_RotorBalance_LCL wide](demos/screenshots/lazarus/_222_Laya_RotorBalance_LCL_wide.jpg)

Laya MoldSeq (LCL) — _223_Laya_MoldSeq_LCL, narrow layout
![_223_Laya_MoldSeq_LCL narrow](demos/screenshots/lazarus/_223_Laya_MoldSeq_LCL_narrow.jpg)

Laya MoldSeq (LCL) — _223_Laya_MoldSeq_LCL, primary screen
![_223_Laya_MoldSeq_LCL screen](demos/screenshots/lazarus/_223_Laya_MoldSeq_LCL_screen.jpg)

Laya MoldSeq (LCL) — _223_Laya_MoldSeq_LCL, wide layout
![_223_Laya_MoldSeq_LCL wide](demos/screenshots/lazarus/_223_Laya_MoldSeq_LCL_wide.jpg)

Laya BearingEnv (LCL) — _224_Laya_BearingEnv_LCL, narrow layout
![_224_Laya_BearingEnv_LCL narrow](demos/screenshots/lazarus/_224_Laya_BearingEnv_LCL_narrow.jpg)

Laya BearingEnv (LCL) — _224_Laya_BearingEnv_LCL, primary screen
![_224_Laya_BearingEnv_LCL screen](demos/screenshots/lazarus/_224_Laya_BearingEnv_LCL_screen.jpg)

Laya BearingEnv (LCL) — _224_Laya_BearingEnv_LCL, wide layout
![_224_Laya_BearingEnv_LCL wide](demos/screenshots/lazarus/_224_Laya_BearingEnv_LCL_wide.jpg)

Laya Fouling (LCL) — _225_Laya_Fouling_LCL, narrow layout
![_225_Laya_Fouling_LCL narrow](demos/screenshots/lazarus/_225_Laya_Fouling_LCL_narrow.jpg)

Laya Fouling (LCL) — _225_Laya_Fouling_LCL, primary screen
![_225_Laya_Fouling_LCL screen](demos/screenshots/lazarus/_225_Laya_Fouling_LCL_screen.jpg)

Laya Fouling (LCL) — _225_Laya_Fouling_LCL, wide layout
![_225_Laya_Fouling_LCL wide](demos/screenshots/lazarus/_225_Laya_Fouling_LCL_wide.jpg)

Laya WebTension (LCL) — _226_Laya_WebTension_LCL, narrow layout
![_226_Laya_WebTension_LCL narrow](demos/screenshots/lazarus/_226_Laya_WebTension_LCL_narrow.jpg)

Laya WebTension (LCL) — _226_Laya_WebTension_LCL, primary screen
![_226_Laya_WebTension_LCL screen](demos/screenshots/lazarus/_226_Laya_WebTension_LCL_screen.jpg)

Laya WebTension (LCL) — _226_Laya_WebTension_LCL, wide layout
![_226_Laya_WebTension_LCL wide](demos/screenshots/lazarus/_226_Laya_WebTension_LCL_wide.jpg)

Laya PipeRoute (LCL) — _227_Laya_PipeRoute_LCL, narrow layout
![_227_Laya_PipeRoute_LCL narrow](demos/screenshots/lazarus/_227_Laya_PipeRoute_LCL_narrow.jpg)

Laya PipeRoute (LCL) — _227_Laya_PipeRoute_LCL, primary screen
![_227_Laya_PipeRoute_LCL screen](demos/screenshots/lazarus/_227_Laya_PipeRoute_LCL_screen.jpg)

Laya PipeRoute (LCL) — _227_Laya_PipeRoute_LCL, wide layout
![_227_Laya_PipeRoute_LCL wide](demos/screenshots/lazarus/_227_Laya_PipeRoute_LCL_wide.jpg)

Laya PvMismatch (LCL) — _228_Laya_PvMismatch_LCL, chart view
![_228_Laya_PvMismatch_LCL chart](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_chart.jpg)

Laya PvMismatch (LCL) — _228_Laya_PvMismatch_LCL, narrow layout
![_228_Laya_PvMismatch_LCL narrow](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_narrow.jpg)

Laya PvMismatch (LCL) — _228_Laya_PvMismatch_LCL, primary screen
![_228_Laya_PvMismatch_LCL screen](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_screen.jpg)

Laya PvMismatch (LCL) — _228_Laya_PvMismatch_LCL, wide layout
![_228_Laya_PvMismatch_LCL wide](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_wide.jpg)

Laya GridFault (LCL) — _229_Laya_GridFault_LCL, chart view
![_229_Laya_GridFault_LCL chart](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_chart.jpg)

Laya GridFault (LCL) — _229_Laya_GridFault_LCL, narrow layout
![_229_Laya_GridFault_LCL narrow](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_narrow.jpg)

Laya GridFault (LCL) — _229_Laya_GridFault_LCL, primary screen
![_229_Laya_GridFault_LCL screen](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_screen.jpg)

Laya GridFault (LCL) — _229_Laya_GridFault_LCL, wide layout
![_229_Laya_GridFault_LCL wide](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_wide.jpg)

Laya WaferDispatch (LCL) — _230_Laya_WaferDispatch_LCL, chart view
![_230_Laya_WaferDispatch_LCL chart](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_chart.jpg)

Laya WaferDispatch (LCL) — _230_Laya_WaferDispatch_LCL, narrow layout
![_230_Laya_WaferDispatch_LCL narrow](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_narrow.jpg)

Laya WaferDispatch (LCL) — _230_Laya_WaferDispatch_LCL, primary screen
![_230_Laya_WaferDispatch_LCL screen](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_screen.jpg)

Laya WaferDispatch (LCL) — _230_Laya_WaferDispatch_LCL, wide layout
![_230_Laya_WaferDispatch_LCL wide](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_wide.jpg)

Laya LeakLocate (LCL) — _231_Laya_LeakLocate_LCL, narrow layout
![_231_Laya_LeakLocate_LCL narrow](demos/screenshots/lazarus/_231_Laya_LeakLocate_LCL_narrow.jpg)

Laya LeakLocate (LCL) — _231_Laya_LeakLocate_LCL, primary screen
![_231_Laya_LeakLocate_LCL screen](demos/screenshots/lazarus/_231_Laya_LeakLocate_LCL_screen.jpg)

Laya LeakLocate (LCL) — _231_Laya_LeakLocate_LCL, wide layout
![_231_Laya_LeakLocate_LCL wide](demos/screenshots/lazarus/_231_Laya_LeakLocate_LCL_wide.jpg)

Laya CouponDesign (LCL) — _232_Laya_CouponDesign_LCL, narrow layout
![_232_Laya_CouponDesign_LCL narrow](demos/screenshots/lazarus/_232_Laya_CouponDesign_LCL_narrow.jpg)

Laya CouponDesign (LCL) — _232_Laya_CouponDesign_LCL, primary screen
![_232_Laya_CouponDesign_LCL screen](demos/screenshots/lazarus/_232_Laya_CouponDesign_LCL_screen.jpg)

Laya CouponDesign (LCL) — _232_Laya_CouponDesign_LCL, wide layout
![_232_Laya_CouponDesign_LCL wide](demos/screenshots/lazarus/_232_Laya_CouponDesign_LCL_wide.jpg)

Laya BessArb (LCL) — _233_Laya_BessArb_LCL, narrow layout
![_233_Laya_BessArb_LCL narrow](demos/screenshots/lazarus/_233_Laya_BessArb_LCL_narrow.jpg)

Laya BessArb (LCL) — _233_Laya_BessArb_LCL, primary screen
![_233_Laya_BessArb_LCL screen](demos/screenshots/lazarus/_233_Laya_BessArb_LCL_screen.jpg)

Laya BessArb (LCL) — _233_Laya_BessArb_LCL, wide layout
![_233_Laya_BessArb_LCL wide](demos/screenshots/lazarus/_233_Laya_BessArb_LCL_wide.jpg)

Laya ElevGroup (LCL) — _234_Laya_ElevGroup_LCL, narrow layout
![_234_Laya_ElevGroup_LCL narrow](demos/screenshots/lazarus/_234_Laya_ElevGroup_LCL_narrow.jpg)

Laya ElevGroup (LCL) — _234_Laya_ElevGroup_LCL, primary screen
![_234_Laya_ElevGroup_LCL screen](demos/screenshots/lazarus/_234_Laya_ElevGroup_LCL_screen.jpg)

Laya ElevGroup (LCL) — _234_Laya_ElevGroup_LCL, wide layout
![_234_Laya_ElevGroup_LCL wide](demos/screenshots/lazarus/_234_Laya_ElevGroup_LCL_wide.jpg)

Laya FreshOrder (LCL) — _235_Laya_FreshOrder_LCL, narrow layout
![_235_Laya_FreshOrder_LCL narrow](demos/screenshots/lazarus/_235_Laya_FreshOrder_LCL_narrow.jpg)

Laya FreshOrder (LCL) — _235_Laya_FreshOrder_LCL, primary screen
![_235_Laya_FreshOrder_LCL screen](demos/screenshots/lazarus/_235_Laya_FreshOrder_LCL_screen.jpg)

Laya FreshOrder (LCL) — _235_Laya_FreshOrder_LCL, wide layout
![_235_Laya_FreshOrder_LCL wide](demos/screenshots/lazarus/_235_Laya_FreshOrder_LCL_wide.jpg)

Laya WindBid (LCL) — _236_Laya_WindBid_LCL, narrow layout
![_236_Laya_WindBid_LCL narrow](demos/screenshots/lazarus/_236_Laya_WindBid_LCL_narrow.jpg)

Laya WindBid (LCL) — _236_Laya_WindBid_LCL, primary screen
![_236_Laya_WindBid_LCL screen](demos/screenshots/lazarus/_236_Laya_WindBid_LCL_screen.jpg)

Laya WindBid (LCL) — _236_Laya_WindBid_LCL, wide layout
![_236_Laya_WindBid_LCL wide](demos/screenshots/lazarus/_236_Laya_WindBid_LCL_wide.jpg)

Laya CellPack (LCL) — _237_Laya_CellPack_LCL, narrow layout
![_237_Laya_CellPack_LCL narrow](demos/screenshots/lazarus/_237_Laya_CellPack_LCL_narrow.jpg)

Laya CellPack (LCL) — _237_Laya_CellPack_LCL, primary screen
![_237_Laya_CellPack_LCL screen](demos/screenshots/lazarus/_237_Laya_CellPack_LCL_screen.jpg)

Laya CellPack (LCL) — _237_Laya_CellPack_LCL, wide layout
![_237_Laya_CellPack_LCL wide](demos/screenshots/lazarus/_237_Laya_CellPack_LCL_wide.jpg)

Laya WaterHammer (LCL) — _238_Laya_WaterHammer_LCL, narrow layout
![_238_Laya_WaterHammer_LCL narrow](demos/screenshots/lazarus/_238_Laya_WaterHammer_LCL_narrow.jpg)

Laya WaterHammer (LCL) — _238_Laya_WaterHammer_LCL, primary screen
![_238_Laya_WaterHammer_LCL screen](demos/screenshots/lazarus/_238_Laya_WaterHammer_LCL_screen.jpg)

Laya WaterHammer (LCL) — _238_Laya_WaterHammer_LCL, wide layout
![_238_Laya_WaterHammer_LCL wide](demos/screenshots/lazarus/_238_Laya_WaterHammer_LCL_wide.jpg)

Laya ColdChain (LCL) — _239_Laya_ColdChain_LCL, narrow layout
![_239_Laya_ColdChain_LCL narrow](demos/screenshots/lazarus/_239_Laya_ColdChain_LCL_narrow.jpg)

Laya ColdChain (LCL) — _239_Laya_ColdChain_LCL, primary screen
![_239_Laya_ColdChain_LCL screen](demos/screenshots/lazarus/_239_Laya_ColdChain_LCL_screen.jpg)

Laya ColdChain (LCL) — _239_Laya_ColdChain_LCL, wide layout
![_239_Laya_ColdChain_LCL wide](demos/screenshots/lazarus/_239_Laya_ColdChain_LCL_wide.jpg)

Laya VentBalance (LCL) — _240_Laya_VentBalance_LCL, narrow layout
![_240_Laya_VentBalance_LCL narrow](demos/screenshots/lazarus/_240_Laya_VentBalance_LCL_narrow.jpg)

Laya VentBalance (LCL) — _240_Laya_VentBalance_LCL, primary screen
![_240_Laya_VentBalance_LCL screen](demos/screenshots/lazarus/_240_Laya_VentBalance_LCL_screen.jpg)

Laya VentBalance (LCL) — _240_Laya_VentBalance_LCL, wide layout
![_240_Laya_VentBalance_LCL wide](demos/screenshots/lazarus/_240_Laya_VentBalance_LCL_wide.jpg)

Laya AgvDeadlock (LCL) — _241_Laya_AgvDeadlock_LCL, narrow layout
![_241_Laya_AgvDeadlock_LCL narrow](demos/screenshots/lazarus/_241_Laya_AgvDeadlock_LCL_narrow.jpg)

Laya AgvDeadlock (LCL) — _241_Laya_AgvDeadlock_LCL, primary screen
![_241_Laya_AgvDeadlock_LCL screen](demos/screenshots/lazarus/_241_Laya_AgvDeadlock_LCL_screen.jpg)

Laya AgvDeadlock (LCL) — _241_Laya_AgvDeadlock_LCL, wide layout
![_241_Laya_AgvDeadlock_LCL wide](demos/screenshots/lazarus/_241_Laya_AgvDeadlock_LCL_wide.jpg)

Laya ShiftHandover (LCL) — _242_Laya_ShiftHandover_LCL, narrow layout
![_242_Laya_ShiftHandover_LCL narrow](demos/screenshots/lazarus/_242_Laya_ShiftHandover_LCL_narrow.jpg)

Laya ShiftHandover (LCL) — _242_Laya_ShiftHandover_LCL, primary screen
![_242_Laya_ShiftHandover_LCL screen](demos/screenshots/lazarus/_242_Laya_ShiftHandover_LCL_screen.jpg)

Laya ShiftHandover (LCL) — _242_Laya_ShiftHandover_LCL, wide layout
![_242_Laya_ShiftHandover_LCL wide](demos/screenshots/lazarus/_242_Laya_ShiftHandover_LCL_wide.jpg)

Laya OrderMatch (LCL) — _243_Laya_OrderMatch_LCL, narrow layout
![_243_Laya_OrderMatch_LCL narrow](demos/screenshots/lazarus/_243_Laya_OrderMatch_LCL_narrow.jpg)

Laya OrderMatch (LCL) — _243_Laya_OrderMatch_LCL, primary screen
![_243_Laya_OrderMatch_LCL screen](demos/screenshots/lazarus/_243_Laya_OrderMatch_LCL_screen.jpg)

Laya OrderMatch (LCL) — _243_Laya_OrderMatch_LCL, wide layout
![_243_Laya_OrderMatch_LCL wide](demos/screenshots/lazarus/_243_Laya_OrderMatch_LCL_wide.jpg)

Laya ColorMatch (LCL) — _244_Laya_ColorMatch_LCL, chart view
![_244_Laya_ColorMatch_LCL chart](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_chart.jpg)

Laya ColorMatch (LCL) — _244_Laya_ColorMatch_LCL, narrow layout
![_244_Laya_ColorMatch_LCL narrow](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_narrow.jpg)

Laya ColorMatch (LCL) — _244_Laya_ColorMatch_LCL, primary screen
![_244_Laya_ColorMatch_LCL screen](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_screen.jpg)

Laya ColorMatch (LCL) — _244_Laya_ColorMatch_LCL, wide layout
![_244_Laya_ColorMatch_LCL wide](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_wide.jpg)

Laya Illuminance (LCL) — _245_Laya_Illuminance_LCL, chart view
![_245_Laya_Illuminance_LCL chart](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_chart.jpg)

Laya Illuminance (LCL) — _245_Laya_Illuminance_LCL, narrow layout
![_245_Laya_Illuminance_LCL narrow](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_narrow.jpg)

Laya Illuminance (LCL) — _245_Laya_Illuminance_LCL, primary screen
![_245_Laya_Illuminance_LCL screen](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_screen.jpg)

Laya Illuminance (LCL) — _245_Laya_Illuminance_LCL, wide layout
![_245_Laya_Illuminance_LCL wide](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_wide.jpg)

Laya Tolstack (LCL) — _246_Laya_Tolstack_LCL, chart view
![_246_Laya_Tolstack_LCL chart](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_chart.jpg)

Laya Tolstack (LCL) — _246_Laya_Tolstack_LCL, narrow layout
![_246_Laya_Tolstack_LCL narrow](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_narrow.jpg)

Laya Tolstack (LCL) — _246_Laya_Tolstack_LCL, primary screen
![_246_Laya_Tolstack_LCL screen](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_screen.jpg)

Laya Tolstack (LCL) — _246_Laya_Tolstack_LCL, wide layout
![_246_Laya_Tolstack_LCL wide](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_wide.jpg)

Laya SpcDrift (LCL) — _247_Laya_SpcDrift_LCL, chart view
![_247_Laya_SpcDrift_LCL chart](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_chart.jpg)

Laya SpcDrift (LCL) — _247_Laya_SpcDrift_LCL, narrow layout
![_247_Laya_SpcDrift_LCL narrow](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_narrow.jpg)

Laya SpcDrift (LCL) — _247_Laya_SpcDrift_LCL, primary screen
![_247_Laya_SpcDrift_LCL screen](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_screen.jpg)

Laya SpcDrift (LCL) — _247_Laya_SpcDrift_LCL, wide layout
![_247_Laya_SpcDrift_LCL wide](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_wide.jpg)

Laya Rigging (LCL) — _248_Laya_Rigging_LCL, chart view
![_248_Laya_Rigging_LCL chart](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_chart.jpg)

Laya Rigging (LCL) — _248_Laya_Rigging_LCL, narrow layout
![_248_Laya_Rigging_LCL narrow](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_narrow.jpg)

Laya Rigging (LCL) — _248_Laya_Rigging_LCL, primary screen
![_248_Laya_Rigging_LCL screen](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_screen.jpg)

Laya Rigging (LCL) — _248_Laya_Rigging_LCL, wide layout
![_248_Laya_Rigging_LCL wide](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_wide.jpg)

Laya Roster (LCL) — _249_Laya_Roster_LCL, chart view
![_249_Laya_Roster_LCL chart](demos/screenshots/lazarus/_249_Laya_Roster_LCL_chart.jpg)

Laya Roster (LCL) — _249_Laya_Roster_LCL, narrow layout
![_249_Laya_Roster_LCL narrow](demos/screenshots/lazarus/_249_Laya_Roster_LCL_narrow.jpg)

Laya Roster (LCL) — _249_Laya_Roster_LCL, primary screen
![_249_Laya_Roster_LCL screen](demos/screenshots/lazarus/_249_Laya_Roster_LCL_screen.jpg)

Laya Roster (LCL) — _249_Laya_Roster_LCL, wide layout
![_249_Laya_Roster_LCL wide](demos/screenshots/lazarus/_249_Laya_Roster_LCL_wide.jpg)

Laya Parking (LCL) — _250_Laya_Parking_LCL, chart view
![_250_Laya_Parking_LCL chart](demos/screenshots/lazarus/_250_Laya_Parking_LCL_chart.jpg)

Laya Parking (LCL) — _250_Laya_Parking_LCL, narrow layout
![_250_Laya_Parking_LCL narrow](demos/screenshots/lazarus/_250_Laya_Parking_LCL_narrow.jpg)

Laya Parking (LCL) — _250_Laya_Parking_LCL, primary screen
![_250_Laya_Parking_LCL screen](demos/screenshots/lazarus/_250_Laya_Parking_LCL_screen.jpg)

Laya Parking (LCL) — _250_Laya_Parking_LCL, wide layout
![_250_Laya_Parking_LCL wide](demos/screenshots/lazarus/_250_Laya_Parking_LCL_wide.jpg)

Laya Lift (LCL) — _251_Laya_Lift_LCL, chart view
![_251_Laya_Lift_LCL chart](demos/screenshots/lazarus/_251_Laya_Lift_LCL_chart.jpg)

Laya Lift (LCL) — _251_Laya_Lift_LCL, narrow layout
![_251_Laya_Lift_LCL narrow](demos/screenshots/lazarus/_251_Laya_Lift_LCL_narrow.jpg)

Laya Lift (LCL) — _251_Laya_Lift_LCL, primary screen
![_251_Laya_Lift_LCL screen](demos/screenshots/lazarus/_251_Laya_Lift_LCL_screen.jpg)

Laya Lift (LCL) — _251_Laya_Lift_LCL, wide layout
![_251_Laya_Lift_LCL wide](demos/screenshots/lazarus/_251_Laya_Lift_LCL_wide.jpg)

Laya Bus (LCL) — _252_Laya_Bus_LCL, chart view
![_252_Laya_Bus_LCL chart](demos/screenshots/lazarus/_252_Laya_Bus_LCL_chart.jpg)

Laya Bus (LCL) — _252_Laya_Bus_LCL, narrow layout
![_252_Laya_Bus_LCL narrow](demos/screenshots/lazarus/_252_Laya_Bus_LCL_narrow.jpg)

Laya Bus (LCL) — _252_Laya_Bus_LCL, primary screen
![_252_Laya_Bus_LCL screen](demos/screenshots/lazarus/_252_Laya_Bus_LCL_screen.jpg)

Laya Bus (LCL) — _252_Laya_Bus_LCL, wide layout
![_252_Laya_Bus_LCL wide](demos/screenshots/lazarus/_252_Laya_Bus_LCL_wide.jpg)

Laya PublicFund (LCL) — _253_Laya_PublicFund_LCL, chart view
![_253_Laya_PublicFund_LCL chart](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_chart.jpg)

Laya PublicFund (LCL) — _253_Laya_PublicFund_LCL, narrow layout
![_253_Laya_PublicFund_LCL narrow](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_narrow.jpg)

Laya PublicFund (LCL) — _253_Laya_PublicFund_LCL, primary screen
![_253_Laya_PublicFund_LCL screen](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_screen.jpg)

Laya PublicFund (LCL) — _253_Laya_PublicFund_LCL, wide layout
![_253_Laya_PublicFund_LCL wide](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_wide.jpg)

Laya Canteen (LCL) — _254_Laya_Canteen_LCL, chart view
![_254_Laya_Canteen_LCL chart](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_chart.jpg)

Laya Canteen (LCL) — _254_Laya_Canteen_LCL, narrow layout
![_254_Laya_Canteen_LCL narrow](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_narrow.jpg)

Laya Canteen (LCL) — _254_Laya_Canteen_LCL, primary screen
![_254_Laya_Canteen_LCL screen](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_screen.jpg)

Laya Canteen (LCL) — _254_Laya_Canteen_LCL, wide layout
![_254_Laya_Canteen_LCL wide](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_wide.jpg)

Laya Parcel (LCL) — _255_Laya_Parcel_LCL, chart view
![_255_Laya_Parcel_LCL chart](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_chart.jpg)

Laya Parcel (LCL) — _255_Laya_Parcel_LCL, narrow layout
![_255_Laya_Parcel_LCL narrow](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_narrow.jpg)

Laya Parcel (LCL) — _255_Laya_Parcel_LCL, primary screen
![_255_Laya_Parcel_LCL screen](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_screen.jpg)

Laya Parcel (LCL) — _255_Laya_Parcel_LCL, wide layout
![_255_Laya_Parcel_LCL wide](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_wide.jpg)

Laya RiceBowl (LCL) — _256_Laya_RiceBowl_LCL, chart view
![_256_Laya_RiceBowl_LCL chart](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_chart.jpg)

Laya RiceBowl (LCL) — _256_Laya_RiceBowl_LCL, narrow layout
![_256_Laya_RiceBowl_LCL narrow](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_narrow.jpg)

Laya RiceBowl (LCL) — _256_Laya_RiceBowl_LCL, primary screen
![_256_Laya_RiceBowl_LCL screen](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_screen.jpg)

Laya RiceBowl (LCL) — _256_Laya_RiceBowl_LCL, wide layout
![_256_Laya_RiceBowl_LCL wide](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_wide.jpg)

Laya Scale (LCL) — _257_Laya_Scale_LCL, chart view
![_257_Laya_Scale_LCL chart](demos/screenshots/lazarus/_257_Laya_Scale_LCL_chart.jpg)

Laya Scale (LCL) — _257_Laya_Scale_LCL, narrow layout
![_257_Laya_Scale_LCL narrow](demos/screenshots/lazarus/_257_Laya_Scale_LCL_narrow.jpg)

Laya Scale (LCL) — _257_Laya_Scale_LCL, primary screen
![_257_Laya_Scale_LCL screen](demos/screenshots/lazarus/_257_Laya_Scale_LCL_screen.jpg)

Laya Scale (LCL) — _257_Laya_Scale_LCL, wide layout
![_257_Laya_Scale_LCL wide](demos/screenshots/lazarus/_257_Laya_Scale_LCL_wide.jpg)

Laya Shelf (LCL) — _258_Laya_Shelf_LCL, chart view
![_258_Laya_Shelf_LCL chart](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_chart.jpg)

Laya Shelf (LCL) — _258_Laya_Shelf_LCL, narrow layout
![_258_Laya_Shelf_LCL narrow](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_narrow.jpg)

Laya Shelf (LCL) — _258_Laya_Shelf_LCL, primary screen
![_258_Laya_Shelf_LCL screen](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_screen.jpg)

Laya Shelf (LCL) — _258_Laya_Shelf_LCL, wide layout
![_258_Laya_Shelf_LCL wide](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_wide.jpg)

Laya Charger (LCL) — _259_Laya_Charger_LCL, chart view
![_259_Laya_Charger_LCL chart](demos/screenshots/lazarus/_259_Laya_Charger_LCL_chart.jpg)

Laya Charger (LCL) — _259_Laya_Charger_LCL, narrow layout
![_259_Laya_Charger_LCL narrow](demos/screenshots/lazarus/_259_Laya_Charger_LCL_narrow.jpg)

Laya Charger (LCL) — _259_Laya_Charger_LCL, primary screen
![_259_Laya_Charger_LCL screen](demos/screenshots/lazarus/_259_Laya_Charger_LCL_screen.jpg)

Laya Charger (LCL) — _259_Laya_Charger_LCL, wide layout
![_259_Laya_Charger_LCL wide](demos/screenshots/lazarus/_259_Laya_Charger_LCL_wide.jpg)

Laya Hiring (LCL) — _260_Laya_Hiring_LCL, chart view
![_260_Laya_Hiring_LCL chart](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_chart.jpg)

Laya Hiring (LCL) — _260_Laya_Hiring_LCL, narrow layout
![_260_Laya_Hiring_LCL narrow](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_narrow.jpg)

Laya Hiring (LCL) — _260_Laya_Hiring_LCL, primary screen
![_260_Laya_Hiring_LCL screen](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_screen.jpg)

Laya Hiring (LCL) — _260_Laya_Hiring_LCL, wide layout
![_260_Laya_Hiring_LCL wide](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_wide.jpg)

Laya Bun (LCL) — _261_Laya_Bun_LCL, chart view
![_261_Laya_Bun_LCL chart](demos/screenshots/lazarus/_261_Laya_Bun_LCL_chart.jpg)

Laya Bun (LCL) — _261_Laya_Bun_LCL, narrow layout
![_261_Laya_Bun_LCL narrow](demos/screenshots/lazarus/_261_Laya_Bun_LCL_narrow.jpg)

Laya Bun (LCL) — _261_Laya_Bun_LCL, primary screen
![_261_Laya_Bun_LCL screen](demos/screenshots/lazarus/_261_Laya_Bun_LCL_screen.jpg)

Laya Bun (LCL) — _261_Laya_Bun_LCL, wide layout
![_261_Laya_Bun_LCL wide](demos/screenshots/lazarus/_261_Laya_Bun_LCL_wide.jpg)

Laya ColdStore (LCL) — _262_Laya_ColdStore_LCL, chart view
![_262_Laya_ColdStore_LCL chart](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_chart.jpg)

Laya ColdStore (LCL) — _262_Laya_ColdStore_LCL, narrow layout
![_262_Laya_ColdStore_LCL narrow](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_narrow.jpg)

Laya ColdStore (LCL) — _262_Laya_ColdStore_LCL, primary screen
![_262_Laya_ColdStore_LCL screen](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_screen.jpg)

Laya ColdStore (LCL) — _262_Laya_ColdStore_LCL, wide layout
![_262_Laya_ColdStore_LCL wide](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_wide.jpg)

Laya Parcel (LCL) — _263_Laya_Parcel_LCL, chart view
![_263_Laya_Parcel_LCL chart](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_chart.jpg)

Laya Parcel (LCL) — _263_Laya_Parcel_LCL, narrow layout
![_263_Laya_Parcel_LCL narrow](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_narrow.jpg)

Laya Parcel (LCL) — _263_Laya_Parcel_LCL, primary screen
![_263_Laya_Parcel_LCL screen](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_screen.jpg)

Laya Parcel (LCL) — _263_Laya_Parcel_LCL, wide layout
![_263_Laya_Parcel_LCL wide](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_wide.jpg)

Laya Aging (LCL) — _264_Laya_Aging_LCL, chart view
![_264_Laya_Aging_LCL chart](demos/screenshots/lazarus/_264_Laya_Aging_LCL_chart.jpg)

Laya Aging (LCL) — _264_Laya_Aging_LCL, narrow layout
![_264_Laya_Aging_LCL narrow](demos/screenshots/lazarus/_264_Laya_Aging_LCL_narrow.jpg)

Laya Aging (LCL) — _264_Laya_Aging_LCL, primary screen
![_264_Laya_Aging_LCL screen](demos/screenshots/lazarus/_264_Laya_Aging_LCL_screen.jpg)

Laya Aging (LCL) — _264_Laya_Aging_LCL, wide layout
![_264_Laya_Aging_LCL wide](demos/screenshots/lazarus/_264_Laya_Aging_LCL_wide.jpg)

Laya Villa (LCL) — _265_Laya_Villa_LCL, chart view
![_265_Laya_Villa_LCL chart](demos/screenshots/lazarus/_265_Laya_Villa_LCL_chart.jpg)

Laya Villa (LCL) — _265_Laya_Villa_LCL, narrow layout
![_265_Laya_Villa_LCL narrow](demos/screenshots/lazarus/_265_Laya_Villa_LCL_narrow.jpg)

Laya Villa (LCL) — _265_Laya_Villa_LCL, primary screen
![_265_Laya_Villa_LCL screen](demos/screenshots/lazarus/_265_Laya_Villa_LCL_screen.jpg)

Laya Villa (LCL) — _265_Laya_Villa_LCL, wide layout
![_265_Laya_Villa_LCL wide](demos/screenshots/lazarus/_265_Laya_Villa_LCL_wide.jpg)

Laya Return (LCL) — _266_Laya_Return_LCL, chart view
![_266_Laya_Return_LCL chart](demos/screenshots/lazarus/_266_Laya_Return_LCL_chart.jpg)

Laya Return (LCL) — _266_Laya_Return_LCL, narrow layout
![_266_Laya_Return_LCL narrow](demos/screenshots/lazarus/_266_Laya_Return_LCL_narrow.jpg)

Laya Return (LCL) — _266_Laya_Return_LCL, primary screen
![_266_Laya_Return_LCL screen](demos/screenshots/lazarus/_266_Laya_Return_LCL_screen.jpg)

Laya Return (LCL) — _266_Laya_Return_LCL, wide layout
![_266_Laya_Return_LCL wide](demos/screenshots/lazarus/_266_Laya_Return_LCL_wide.jpg)

Laya Sku (LCL) — _267_Laya_Sku_LCL, chart view
![_267_Laya_Sku_LCL chart](demos/screenshots/lazarus/_267_Laya_Sku_LCL_chart.jpg)

Laya Sku (LCL) — _267_Laya_Sku_LCL, narrow layout
![_267_Laya_Sku_LCL narrow](demos/screenshots/lazarus/_267_Laya_Sku_LCL_narrow.jpg)

Laya Sku (LCL) — _267_Laya_Sku_LCL, primary screen
![_267_Laya_Sku_LCL screen](demos/screenshots/lazarus/_267_Laya_Sku_LCL_screen.jpg)

Laya Sku (LCL) — _267_Laya_Sku_LCL, wide layout
![_267_Laya_Sku_LCL wide](demos/screenshots/lazarus/_267_Laya_Sku_LCL_wide.jpg)

Laya Machinery (LCL) — _268_Laya_Machinery_LCL, chart view
![_268_Laya_Machinery_LCL chart](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_chart.jpg)

Laya Machinery (LCL) — _268_Laya_Machinery_LCL, narrow layout
![_268_Laya_Machinery_LCL narrow](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_narrow.jpg)

Laya Machinery (LCL) — _268_Laya_Machinery_LCL, primary screen
![_268_Laya_Machinery_LCL screen](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_screen.jpg)

Laya Machinery (LCL) — _268_Laya_Machinery_LCL, wide layout
![_268_Laya_Machinery_LCL wide](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_wide.jpg)

Laya Oven (LCL) — _269_Laya_Oven_LCL, chart view
![_269_Laya_Oven_LCL chart](demos/screenshots/lazarus/_269_Laya_Oven_LCL_chart.jpg)

Laya Oven (LCL) — _269_Laya_Oven_LCL, narrow layout
![_269_Laya_Oven_LCL narrow](demos/screenshots/lazarus/_269_Laya_Oven_LCL_narrow.jpg)

Laya Oven (LCL) — _269_Laya_Oven_LCL, primary screen
![_269_Laya_Oven_LCL screen](demos/screenshots/lazarus/_269_Laya_Oven_LCL_screen.jpg)

Laya Oven (LCL) — _269_Laya_Oven_LCL, wide layout
![_269_Laya_Oven_LCL wide](demos/screenshots/lazarus/_269_Laya_Oven_LCL_wide.jpg)

Laya Transfer (LCL) — _270_Laya_Transfer_LCL, chart view
![_270_Laya_Transfer_LCL chart](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_chart.jpg)

Laya Transfer (LCL) — _270_Laya_Transfer_LCL, narrow layout
![_270_Laya_Transfer_LCL narrow](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_narrow.jpg)

Laya Transfer (LCL) — _270_Laya_Transfer_LCL, primary screen
![_270_Laya_Transfer_LCL screen](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_screen.jpg)

Laya Transfer (LCL) — _270_Laya_Transfer_LCL, wide layout
![_270_Laya_Transfer_LCL wide](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_wide.jpg)

Laya Radar (LCL) — _271_Laya_Radar_LCL, chart view
![_271_Laya_Radar_LCL chart](demos/screenshots/lazarus/_271_Laya_Radar_LCL_chart.jpg)

Laya Radar (LCL) — _271_Laya_Radar_LCL, narrow layout
![_271_Laya_Radar_LCL narrow](demos/screenshots/lazarus/_271_Laya_Radar_LCL_narrow.jpg)

Laya Radar (LCL) — _271_Laya_Radar_LCL, primary screen
![_271_Laya_Radar_LCL screen](demos/screenshots/lazarus/_271_Laya_Radar_LCL_screen.jpg)

Laya Radar (LCL) — _271_Laya_Radar_LCL, wide layout
![_271_Laya_Radar_LCL wide](demos/screenshots/lazarus/_271_Laya_Radar_LCL_wide.jpg)

Laya UsedCar (LCL) — _272_Laya_UsedCar_LCL, chart view
![_272_Laya_UsedCar_LCL chart](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_chart.jpg)

Laya UsedCar (LCL) — _272_Laya_UsedCar_LCL, narrow layout
![_272_Laya_UsedCar_LCL narrow](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_narrow.jpg)

Laya UsedCar (LCL) — _272_Laya_UsedCar_LCL, primary screen
![_272_Laya_UsedCar_LCL screen](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_screen.jpg)

Laya UsedCar (LCL) — _272_Laya_UsedCar_LCL, wide layout
![_272_Laya_UsedCar_LCL wide](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_wide.jpg)

Laya CashFan (LCL) — _273_Laya_CashFan_LCL, chart view
![_273_Laya_CashFan_LCL chart](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_chart.jpg)

Laya CashFan (LCL) — _273_Laya_CashFan_LCL, narrow layout
![_273_Laya_CashFan_LCL narrow](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_narrow.jpg)

Laya CashFan (LCL) — _273_Laya_CashFan_LCL, primary screen
![_273_Laya_CashFan_LCL screen](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_screen.jpg)

Laya CashFan (LCL) — _273_Laya_CashFan_LCL, wide layout
![_273_Laya_CashFan_LCL wide](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_wide.jpg)

Laya Fulfill (LCL) — _274_Laya_Fulfill_LCL, chart view
![_274_Laya_Fulfill_LCL chart](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_chart.jpg)

Laya Fulfill (LCL) — _274_Laya_Fulfill_LCL, narrow layout
![_274_Laya_Fulfill_LCL narrow](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_narrow.jpg)

Laya Fulfill (LCL) — _274_Laya_Fulfill_LCL, primary screen
![_274_Laya_Fulfill_LCL screen](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_screen.jpg)

Laya Fulfill (LCL) — _274_Laya_Fulfill_LCL, wide layout
![_274_Laya_Fulfill_LCL wide](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_wide.jpg)

Laya SupplyNet (LCL) — _275_Laya_SupplyNet_LCL, chart view
![_275_Laya_SupplyNet_LCL chart](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_chart.jpg)

Laya SupplyNet (LCL) — _275_Laya_SupplyNet_LCL, narrow layout
![_275_Laya_SupplyNet_LCL narrow](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_narrow.jpg)

Laya SupplyNet (LCL) — _275_Laya_SupplyNet_LCL, primary screen
![_275_Laya_SupplyNet_LCL screen](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_screen.jpg)

Laya SupplyNet (LCL) — _275_Laya_SupplyNet_LCL, wide layout
![_275_Laya_SupplyNet_LCL wide](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_wide.jpg)

Laya StoreSlope (LCL) — _276_Laya_StoreSlope_LCL, chart view
![_276_Laya_StoreSlope_LCL chart](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_chart.jpg)

Laya StoreSlope (LCL) — _276_Laya_StoreSlope_LCL, narrow layout
![_276_Laya_StoreSlope_LCL narrow](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_narrow.jpg)

Laya StoreSlope (LCL) — _276_Laya_StoreSlope_LCL, primary screen
![_276_Laya_StoreSlope_LCL screen](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_screen.jpg)

Laya StoreSlope (LCL) — _276_Laya_StoreSlope_LCL, wide layout
![_276_Laya_StoreSlope_LCL wide](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_wide.jpg)

Laya TernaryMix (LCL) — _277_Laya_TernaryMix_LCL, chart view
![_277_Laya_TernaryMix_LCL chart](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_chart.jpg)

Laya TernaryMix (LCL) — _277_Laya_TernaryMix_LCL, narrow layout
![_277_Laya_TernaryMix_LCL narrow](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_narrow.jpg)

Laya TernaryMix (LCL) — _277_Laya_TernaryMix_LCL, primary screen
![_277_Laya_TernaryMix_LCL screen](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_screen.jpg)

Laya TernaryMix (LCL) — _277_Laya_TernaryMix_LCL, wide layout
![_277_Laya_TernaryMix_LCL wide](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_wide.jpg)

Laya Fishbone (LCL) — _278_Laya_Fishbone_LCL, chart view
![_278_Laya_Fishbone_LCL chart](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_chart.jpg)

Laya Fishbone (LCL) — _278_Laya_Fishbone_LCL, narrow layout
![_278_Laya_Fishbone_LCL narrow](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_narrow.jpg)

Laya Fishbone (LCL) — _278_Laya_Fishbone_LCL, primary screen
![_278_Laya_Fishbone_LCL screen](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_screen.jpg)

Laya Fishbone (LCL) — _278_Laya_Fishbone_LCL, wide layout
![_278_Laya_Fishbone_LCL wide](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_wide.jpg)

Laya EarnedValue (LCL) — _279_Laya_EarnedValue_LCL, chart view
![_279_Laya_EarnedValue_LCL chart](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_chart.jpg)

Laya EarnedValue (LCL) — _279_Laya_EarnedValue_LCL, narrow layout
![_279_Laya_EarnedValue_LCL narrow](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_narrow.jpg)

Laya EarnedValue (LCL) — _279_Laya_EarnedValue_LCL, primary screen
![_279_Laya_EarnedValue_LCL screen](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_screen.jpg)

Laya EarnedValue (LCL) — _279_Laya_EarnedValue_LCL, wide layout
![_279_Laya_EarnedValue_LCL wide](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_wide.jpg)

Laya Pareto (LCL) — _280_Laya_Pareto_LCL, chart view
![_280_Laya_Pareto_LCL chart](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_chart.jpg)

Laya Pareto (LCL) — _280_Laya_Pareto_LCL, narrow layout
![_280_Laya_Pareto_LCL narrow](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_narrow.jpg)

Laya Pareto (LCL) — _280_Laya_Pareto_LCL, primary screen
![_280_Laya_Pareto_LCL screen](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_screen.jpg)

Laya Pareto (LCL) — _280_Laya_Pareto_LCL, wide layout
![_280_Laya_Pareto_LCL wide](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_wide.jpg)

Laya Capability (LCL) — _281_Laya_Capability_LCL, chart view
![_281_Laya_Capability_LCL chart](demos/screenshots/lazarus/_281_Laya_Capability_LCL_chart.jpg)

Laya Capability (LCL) — _281_Laya_Capability_LCL, narrow layout
![_281_Laya_Capability_LCL narrow](demos/screenshots/lazarus/_281_Laya_Capability_LCL_narrow.jpg)

Laya Capability (LCL) — _281_Laya_Capability_LCL, primary screen
![_281_Laya_Capability_LCL screen](demos/screenshots/lazarus/_281_Laya_Capability_LCL_screen.jpg)

Laya Capability (LCL) — _281_Laya_Capability_LCL, wide layout
![_281_Laya_Capability_LCL wide](demos/screenshots/lazarus/_281_Laya_Capability_LCL_wide.jpg)

Laya RocCurve (LCL) — _282_Laya_RocCurve_LCL, chart view
![_282_Laya_RocCurve_LCL chart](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_chart.jpg)

Laya RocCurve (LCL) — _282_Laya_RocCurve_LCL, narrow layout
![_282_Laya_RocCurve_LCL narrow](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_narrow.jpg)

Laya RocCurve (LCL) — _282_Laya_RocCurve_LCL, primary screen
![_282_Laya_RocCurve_LCL screen](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_screen.jpg)

Laya RocCurve (LCL) — _282_Laya_RocCurve_LCL, wide layout
![_282_Laya_RocCurve_LCL wide](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_wide.jpg)

Laya Bullet (LCL) — _283_Laya_Bullet_LCL, chart view
![_283_Laya_Bullet_LCL chart](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_chart.jpg)

Laya Bullet (LCL) — _283_Laya_Bullet_LCL, narrow layout
![_283_Laya_Bullet_LCL narrow](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_narrow.jpg)

Laya Bullet (LCL) — _283_Laya_Bullet_LCL, primary screen
![_283_Laya_Bullet_LCL screen](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_screen.jpg)

Laya Bullet (LCL) — _283_Laya_Bullet_LCL, wide layout
![_283_Laya_Bullet_LCL wide](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_wide.jpg)

Laya Dumbbell (LCL) — _284_Laya_Dumbbell_LCL, chart view
![_284_Laya_Dumbbell_LCL chart](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_chart.jpg)

Laya Dumbbell (LCL) — _284_Laya_Dumbbell_LCL, narrow layout
![_284_Laya_Dumbbell_LCL narrow](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_narrow.jpg)

Laya Dumbbell (LCL) — _284_Laya_Dumbbell_LCL, primary screen
![_284_Laya_Dumbbell_LCL screen](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_screen.jpg)

Laya Dumbbell (LCL) — _284_Laya_Dumbbell_LCL, wide layout
![_284_Laya_Dumbbell_LCL wide](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_wide.jpg)

Laya Cusum (LCL) — _285_Laya_Cusum_LCL, chart view
![_285_Laya_Cusum_LCL chart](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_chart.jpg)

Laya Cusum (LCL) — _285_Laya_Cusum_LCL, narrow layout
![_285_Laya_Cusum_LCL narrow](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_narrow.jpg)

Laya Cusum (LCL) — _285_Laya_Cusum_LCL, primary screen
![_285_Laya_Cusum_LCL screen](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_screen.jpg)

Laya Cusum (LCL) — _285_Laya_Cusum_LCL, wide layout
![_285_Laya_Cusum_LCL wide](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_wide.jpg)

Laya Beeswarm (LCL) — _286_Laya_Beeswarm_LCL, chart view
![_286_Laya_Beeswarm_LCL chart](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_chart.jpg)

Laya Beeswarm (LCL) — _286_Laya_Beeswarm_LCL, narrow layout
![_286_Laya_Beeswarm_LCL narrow](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_narrow.jpg)

Laya Beeswarm (LCL) — _286_Laya_Beeswarm_LCL, primary screen
![_286_Laya_Beeswarm_LCL screen](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_screen.jpg)

Laya Beeswarm (LCL) — _286_Laya_Beeswarm_LCL, wide layout
![_286_Laya_Beeswarm_LCL wide](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_wide.jpg)

Laya QQPlot (LCL) — _287_Laya_QQPlot_LCL, chart view
![_287_Laya_QQPlot_LCL chart](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_chart.jpg)

Laya QQPlot (LCL) — _287_Laya_QQPlot_LCL, narrow layout
![_287_Laya_QQPlot_LCL narrow](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_narrow.jpg)

Laya QQPlot (LCL) — _287_Laya_QQPlot_LCL, primary screen
![_287_Laya_QQPlot_LCL screen](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_screen.jpg)

Laya QQPlot (LCL) — _287_Laya_QQPlot_LCL, wide layout
![_287_Laya_QQPlot_LCL wide](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_wide.jpg)

Laya ValueStream (LCL) — _288_Laya_ValueStream_LCL, chart view
![_288_Laya_ValueStream_LCL chart](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_chart.jpg)

Laya ValueStream (LCL) — _288_Laya_ValueStream_LCL, narrow layout
![_288_Laya_ValueStream_LCL narrow](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_narrow.jpg)

Laya ValueStream (LCL) — _288_Laya_ValueStream_LCL, primary screen
![_288_Laya_ValueStream_LCL screen](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_screen.jpg)

Laya ValueStream (LCL) — _288_Laya_ValueStream_LCL, wide layout
![_288_Laya_ValueStream_LCL wide](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_wide.jpg)

Laya Sankey (LCL) — _289_Laya_Sankey_LCL, chart view
![_289_Laya_Sankey_LCL chart](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_chart.jpg)

Laya Sankey (LCL) — _289_Laya_Sankey_LCL, narrow layout
![_289_Laya_Sankey_LCL narrow](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_narrow.jpg)

Laya Sankey (LCL) — _289_Laya_Sankey_LCL, primary screen
![_289_Laya_Sankey_LCL screen](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_screen.jpg)

Laya Sankey (LCL) — _289_Laya_Sankey_LCL, wide layout
![_289_Laya_Sankey_LCL wide](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_wide.jpg)

Laya DefectNet (LCL) — _290_Laya_DefectNet_LCL, chart view
![_290_Laya_DefectNet_LCL chart](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_chart.jpg)

Laya DefectNet (LCL) — _290_Laya_DefectNet_LCL, narrow layout
![_290_Laya_DefectNet_LCL narrow](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_narrow.jpg)

Laya DefectNet (LCL) — _290_Laya_DefectNet_LCL, primary screen
![_290_Laya_DefectNet_LCL screen](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_screen.jpg)

Laya DefectNet (LCL) — _290_Laya_DefectNet_LCL, wide layout
![_290_Laya_DefectNet_LCL wide](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_wide.jpg)

Laya ClusterMap (LCL) — _291_Laya_ClusterMap_LCL, chart view
![_291_Laya_ClusterMap_LCL chart](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_chart.jpg)

Laya ClusterMap (LCL) — _291_Laya_ClusterMap_LCL, narrow layout
![_291_Laya_ClusterMap_LCL narrow](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_narrow.jpg)

Laya ClusterMap (LCL) — _291_Laya_ClusterMap_LCL, primary screen
![_291_Laya_ClusterMap_LCL screen](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_screen.jpg)

Laya ClusterMap (LCL) — _291_Laya_ClusterMap_LCL, wide layout
![_291_Laya_ClusterMap_LCL wide](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_wide.jpg)

Laya Violin (LCL) — _292_Laya_Violin_LCL, chart view
![_292_Laya_Violin_LCL chart](demos/screenshots/lazarus/_292_Laya_Violin_LCL_chart.jpg)

Laya Violin (LCL) — _292_Laya_Violin_LCL, narrow layout
![_292_Laya_Violin_LCL narrow](demos/screenshots/lazarus/_292_Laya_Violin_LCL_narrow.jpg)

Laya Violin (LCL) — _292_Laya_Violin_LCL, primary screen
![_292_Laya_Violin_LCL screen](demos/screenshots/lazarus/_292_Laya_Violin_LCL_screen.jpg)

Laya Violin (LCL) — _292_Laya_Violin_LCL, wide layout
![_292_Laya_Violin_LCL wide](demos/screenshots/lazarus/_292_Laya_Violin_LCL_wide.jpg)

Laya Euler (LCL) — _293_Laya_Euler_LCL, chart view
![_293_Laya_Euler_LCL chart](demos/screenshots/lazarus/_293_Laya_Euler_LCL_chart.jpg)

Laya Euler (LCL) — _293_Laya_Euler_LCL, narrow layout
![_293_Laya_Euler_LCL narrow](demos/screenshots/lazarus/_293_Laya_Euler_LCL_narrow.jpg)

Laya Euler (LCL) — _293_Laya_Euler_LCL, primary screen
![_293_Laya_Euler_LCL screen](demos/screenshots/lazarus/_293_Laya_Euler_LCL_screen.jpg)

Laya Euler (LCL) — _293_Laya_Euler_LCL, wide layout
![_293_Laya_Euler_LCL wide](demos/screenshots/lazarus/_293_Laya_Euler_LCL_wide.jpg)

Laya FanChart (LCL) — _294_Laya_FanChart_LCL, chart view
![_294_Laya_FanChart_LCL chart](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_chart.jpg)

Laya FanChart (LCL) — _294_Laya_FanChart_LCL, narrow layout
![_294_Laya_FanChart_LCL narrow](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_narrow.jpg)

Laya FanChart (LCL) — _294_Laya_FanChart_LCL, primary screen
![_294_Laya_FanChart_LCL screen](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_screen.jpg)

Laya FanChart (LCL) — _294_Laya_FanChart_LCL, wide layout
![_294_Laya_FanChart_LCL wide](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_wide.jpg)

Laya ParCoord (LCL) — _295_Laya_ParCoord_LCL, chart view
![_295_Laya_ParCoord_LCL chart](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_chart.jpg)

Laya ParCoord (LCL) — _295_Laya_ParCoord_LCL, narrow layout
![_295_Laya_ParCoord_LCL narrow](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_narrow.jpg)

Laya ParCoord (LCL) — _295_Laya_ParCoord_LCL, primary screen
![_295_Laya_ParCoord_LCL screen](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_screen.jpg)

Laya ParCoord (LCL) — _295_Laya_ParCoord_LCL, wide layout
![_295_Laya_ParCoord_LCL wide](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_wide.jpg)

Laya TreeMap (LCL) — _296_Laya_TreeMap_LCL, chart view
![_296_Laya_TreeMap_LCL chart](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_chart.jpg)

Laya TreeMap (LCL) — _296_Laya_TreeMap_LCL, narrow layout
![_296_Laya_TreeMap_LCL narrow](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_narrow.jpg)

Laya TreeMap (LCL) — _296_Laya_TreeMap_LCL, primary screen
![_296_Laya_TreeMap_LCL screen](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_screen.jpg)

Laya TreeMap (LCL) — _296_Laya_TreeMap_LCL, wide layout
![_296_Laya_TreeMap_LCL wide](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_wide.jpg)

Laya AcfDiag (LCL) — _297_Laya_AcfDiag_LCL, chart view
![_297_Laya_AcfDiag_LCL chart](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_chart.jpg)

Laya AcfDiag (LCL) — _297_Laya_AcfDiag_LCL, narrow layout
![_297_Laya_AcfDiag_LCL narrow](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_narrow.jpg)

Laya AcfDiag (LCL) — _297_Laya_AcfDiag_LCL, primary screen
![_297_Laya_AcfDiag_LCL screen](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_screen.jpg)

Laya AcfDiag (LCL) — _297_Laya_AcfDiag_LCL, wide layout
![_297_Laya_AcfDiag_LCL wide](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_wide.jpg)

Laya Waterfall (LCL) — _298_Laya_Waterfall_LCL, chart view
![_298_Laya_Waterfall_LCL chart](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_chart.jpg)

Laya Waterfall (LCL) — _298_Laya_Waterfall_LCL, narrow layout
![_298_Laya_Waterfall_LCL narrow](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_narrow.jpg)

Laya Waterfall (LCL) — _298_Laya_Waterfall_LCL, primary screen
![_298_Laya_Waterfall_LCL screen](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_screen.jpg)

Laya Waterfall (LCL) — _298_Laya_Waterfall_LCL, wide layout
![_298_Laya_Waterfall_LCL wide](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_wide.jpg)

Laya Calendar (LCL) — _299_Laya_Calendar_LCL, chart view
![_299_Laya_Calendar_LCL chart](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_chart.jpg)

Laya Calendar (LCL) — _299_Laya_Calendar_LCL, narrow layout
![_299_Laya_Calendar_LCL narrow](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_narrow.jpg)

Laya Calendar (LCL) — _299_Laya_Calendar_LCL, primary screen
![_299_Laya_Calendar_LCL screen](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_screen.jpg)

Laya Calendar (LCL) — _299_Laya_Calendar_LCL, wide layout
![_299_Laya_Calendar_LCL wide](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_wide.jpg)

Laya Survival (LCL) — _300_Laya_Survival_LCL, chart view
![_300_Laya_Survival_LCL chart](demos/screenshots/lazarus/_300_Laya_Survival_LCL_chart.jpg)

Laya Survival (LCL) — _300_Laya_Survival_LCL, narrow layout
![_300_Laya_Survival_LCL narrow](demos/screenshots/lazarus/_300_Laya_Survival_LCL_narrow.jpg)

Laya Survival (LCL) — _300_Laya_Survival_LCL, primary screen
![_300_Laya_Survival_LCL screen](demos/screenshots/lazarus/_300_Laya_Survival_LCL_screen.jpg)

Laya Survival (LCL) — _300_Laya_Survival_LCL, wide layout
![_300_Laya_Survival_LCL wide](demos/screenshots/lazarus/_300_Laya_Survival_LCL_wide.jpg)

---

## Author

Lao Zhang (PassByYou888) — 2026. Repository and feedback: <https://github.com/PassByYou888/LayaForPascal>.
