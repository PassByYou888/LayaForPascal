# LICENSES — 第三方许可全文与索引

本目录保存 LayaForPascal 仓库中非老张原创部分所对应的许可全文或标准许可文本。根目录 `LICENSE` 是按 MIT 发布的原创部分许可；第三方组件保留各自的原许可，本目录不改变任何上游许可。逐项归属、派生关系和兼容性说明见根目录 [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)。

- `MIT.txt` — pascal_jls（`dep/Z.JLS.*`，MIT）、JsonDataObjects（`dep/Z.Delphi.JsonDataObjects.pas`，MIT）及 LingoFuse 桥接副本（`dep/lingofuse_*`、`lf_http_bridge_client.pas`、`pascal_agent_service_unit.pas`，MIT）。
- `MIT-NLopt.txt` — NLopt 2.8.0 的 BOBYQA/COBYLA/Nelder-Mead Pascal 移植（`dep/Z.Learn.NLOPT*.pas`，MIT 风格许可，参考 NLopt 上游声明）。
- `Apache-2.0.txt` — mbed TLS Blowfish 移植（`dep/Z.Cipher.imp_TBlowfish.inc`，Apache-2.0）。
- `BSD-3-Clause-libwebp.txt` — libwebp 参考实现派生部分（`dep/Z.MemoryRaster.WEBP.*`，BSD-3-Clause）。
- `BSD-3-Clause-CharLS.txt` — JPEG-LS 算术编码缓存逻辑参考（CharLS，BSD-3-Clause）。
- `IJG.txt` — Independent JPEG Group JPEG 代码（`dep/Z.MemoryRaster.JPEG.*`，IJG License）。
- `AGG-2.4.txt` — Anti-Grain Geometry 2.4 / AggPasMod（`dep/Z.Agg.*`，AGG 2.4 Public License）。
- `LGPL-3.0.txt` — MD5 x64 汇编与 FastMD5 相关文件（`dep/Z.MD5.pas`、`dep/Z.MD5_32.obj`、`dep/Z.MD5_64.obj`；MPL-2.0 或 LGPL-3.0-or-later 双许可，本仓库按 LGPL-3.0-or-later 使用）。

如果未来新增或替换依赖，请同步更新本目录和 `THIRD_PARTY_NOTICES.md`。
