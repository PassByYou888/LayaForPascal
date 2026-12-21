# Unit map

## Engine core (`src/`)

- `src/Laya.Types.pas` — shared request, response, decision, severity, confidence, model and route types.
- `src/Laya.Json.pas` — JSON serialization and parsing for Laya protocol objects.
- `src/Laya.Protocol.pas` — request/response, health-check, model catalogue and route protocol codecs.
- `src/Laya.Client.pas` — client facade and request orchestration.
- `src/Laya.Diagnostics.pas` — diagnostics, logging and runtime-status helpers.
- `src/Laya.Draw.pas` — visualization helpers for decision results using `Z.MemoryRaster`.
- `src/Laya.Presets.pas` — task presets and configuration assembly.
- `src/Laya.Service.Manager.pas` — service lifecycle and route management.

## Demo helpers

- `demos/lazarus/Common/` — 7 LCL helper units: `Laya.Async`, `Laya.Canvas2D`, `Laya.Chart`, `Laya.Lcl.Bridge`, `Laya.Lcl.Busy`, `Laya.Stat`, `Laya.Visual`.
- `demos/delphi/Common/` — 8 Delphi helper units: `Laya.Async`, `Laya.Canvas2D`, `Laya.Chart`, `Laya.Fmx.Bridge`, `Laya.Lcl.Busy`, `Laya.Stat`, `Laya.Vcl.Bridge`, `Laya.Visual`.

## Vendored dependency closure (`dep/`)

`dep/` is the real compiler-referenced closure (`uses` + `{$I}` + `{$L}` + `{$RESOURCE}`), not the whole mother library and not all author-original code.

- Z base root (38 units, 48 include fragments, 2 MD5 object files): core strings, streams, containers, ZDB2, JSON, Cipher, compression, shell runner and related support.
- Raster and graphics (`Z.MemoryRaster.*`, `Z.DrawEngine`, `Z.Agg.*`, `Z.JLS.*`, font resources): PNG/JPEG/JPEG-LS/WebP, font rendering, AGG 2.4 and raster helpers.
- Statistics and operations research (`Z.Learn.NLOPT.*`, `Z.Learn.TSP`, `Z.Learn.PageRank`, `Z.Industry.CutNest`, `Z.Learn.Type_LIB` and fragments): optimizer, PageRank, nesting and statistical demos.
- LingoFuse bridge (`lingofuse_helper`, `lingofuse_import`, `lf_http_bridge_client`, `pascal_agent_service_unit`): local service and IPC/HTTP bridge.
- Clean replacements: `Z.AES.pas` and `Z.Int128.pas` come from the clean-room Z-H265 implementations, not the old unclear mother files.
- The closure contains no video/audio codecs, FFmpeg, MiniAudio, BASS or database-server stack.

All generated `.dproj` / `.lpi` files carry relative search paths `.`, `Common`, `..\src`, `..\dep` through `demos/pmmake.pms`; `dep/Z.Define.inc` is aligned by CodeBuilder.
