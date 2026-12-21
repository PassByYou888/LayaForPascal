# dep — 随仓依赖闭包

本目录不是 Laya 作者原创代码，而是 Laya 8 个核心单元与两套 demo 在 FPC/Lazarus 与 Delphi 下实际编译引用的第三方/同体系源码闭包（`uses` + `{$I}` + `{$L}` + `{$RESOURCE}`），按母体源码原样导出并由 SourceCodeBuilderTool 对齐了 `Z.Define.inc` 的 include 路径。

- `Z.*` 根目录基础单元、容器、JSON、ZDB2、压缩、ShellRunner 等 — 老张 Z 基础库与历史整理代码；其中包含第三方派生片段，不能笼统当成“全部原创”。
- `Z.Agg.*` — AGG 2.4 Public License。
- `Z.JLS.*` — pascal_jls（MIT），部分实现参考 CharLS（BSD-3-Clause）。
- `Z.MemoryRaster.JPEG.*` — IJG License。
- `Z.MemoryRaster.WEBP.*` — libwebp 派生（BSD-3-Clause）。
- `Z.Cipher.imp_TBlowfish.inc` — mbed TLS Blowfish 移植（Apache-2.0）；`Z.Cipher.imp_TSerpent.inc` 等历史密码实现来源说明见第三方声明。
- `Z.MD5.pas`、`Z.MD5_32.obj`、`Z.MD5_64.obj` — MPL-2.0 或 LGPL-3.0-or-later 双许可，本仓库按 LGPL-3.0-or-later 使用。
- `Z.Learn.NLOPT*.pas` — NLopt 2.8.0 的 BOBYQA/COBYLA/Nelder-Mead 移植（MIT 风格，详见 `LICENSES/MIT-NLopt.txt`）。
- `lingofuse_*` / `lf_http_bridge_client.pas` / `pascal_agent_service_unit.pas` — LingoFuse Pascal 桥接（MIT）。
- `Z.AES.pas`、`Z.Int128.pas` — 来自 Z-H265 的 clean-room 实现，文件头声明无第三方算法代码。
- `MemoryRaster_DefaultFont.RES`、`MemoryRaster_LargeFont.RES`、对应 `.rc` 与 `.zFont` — 光栅库字体资源；原始字体名称与许可未留档，属于残余风险。

完整逐项声明见 [`../THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)，许可全文见 [`../LICENSES/`](../LICENSES/)。修改或新增第三方文件时必须同步更新这两处。
