# dep — vendored dependency closure

This folder is not Laya author-original code. It is the source closure actually referenced by the 8 engine units and the two demo suites under FPC/Lazarus and Delphi (`uses` + `{$I}` + `{$L}` + `{$RESOURCE}`), exported from the mother library with `Z.Define.inc` include paths aligned by SourceCodeBuilderTool.

- Z base units, containers, JSON, ZDB2, compression, ShellRunner and support files — the author's Z foundation plus historical integrated code; some files contain third-party-derived parts and must not be described as all original.
- `Z.Agg.*` — AGG 2.4 Public License.
- `Z.JLS.*` — pascal_jls (MIT), with parts referencing CharLS (BSD-3-Clause).
- `Z.MemoryRaster.JPEG.*` — IJG License.
- `Z.MemoryRaster.WEBP.*` — derived from libwebp (BSD-3-Clause).
- `Z.Cipher.imp_TBlowfish.inc` — mbed TLS Blowfish port (Apache-2.0); see third-party notices for Serpent and other historical cipher notes.
- `Z.MD5.pas`, `Z.MD5_32.obj`, `Z.MD5_64.obj` — dual MPL-2.0 or LGPL-3.0-or-later, used here under LGPL-3.0-or-later.
- `Z.Learn.NLOPT*.pas` — Pascal ports of NLopt 2.8.0 BOBYQA/COBYLA/Nelder-Mead (MIT-style, see `LICENSES/MIT-NLopt.txt`).
- `lingofuse_*`, `lf_http_bridge_client.pas`, `pascal_agent_service_unit.pas` — LingoFuse Pascal bridge (MIT).
- `Z.AES.pas`, `Z.Int128.pas` — clean-room implementations from Z-H265; headers state no third-party algorithm code.
- `MemoryRaster_DefaultFont.RES`, `MemoryRaster_LargeFont.RES`, `.rc` and `.zFont` files — raster font resources with no archived source-license record; listed as a residual risk.

See [`../THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md) for the detailed inventory and [`../LICENSES/`](../LICENSES/) for full license texts. Update both whenever a dependency changes.
