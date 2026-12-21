# THIRD_PARTY_NOTICES — 第三方归属、许可与残余风险

本仓库的原创引擎、演示与文档按根目录 `LICENSE` 的 MIT 许可发布（Copyright (c) 2026 老张）。`dep/` 与 `src/` 中的第三方派生文件、字体资源及历史整理代码不改变其原归属与许可；本文件按来源逐项说明。**本文件不是法律意见，也不构成权利无瑕疵担保。**

## 1. 逐项来源与许可

### 1.1 Anti-Grain Geometry 2.4 / AggPasMod

- 文件：`dep/Z.Agg.*`（134 个 `.pas` + 24 个 `.inc`，共 158 个文件）。
- 版权与上游：Anti-Grain Geometry 2.4，原由 Maxim Shemanarev 创作；Pascal 现代化分支 AggPasMod 由 Christian-W. Budde 维护；原始文件头保留了版权说明。
- 许可：AGG 2.4 Public License，全文见 `LICENSES/AGG-2.4.txt`。
- 修改声明：发布树只由 CodeBuilder 统一换行与 `include` 路径到 `Z.Define.inc`，未改变算法；文件头保持原归属。

### 1.2 pascal_jls 与 CharLS 参考

- 文件：`dep/Z.JLS.*`（10 个 `.pas`），包括 `BaseCodec`、`BitIO`、`Codec`、`Decoder`、`Encoder`、`Global`、`Jpegmark`、`Lossless`、`Melcode` 等。
- 版权与上游：pascal_jls（MIT）；JPEG-LS 算术编码缓存逻辑参考 CharLS（BSD-3-Clause）。
- 许可：`LICENSES/MIT.txt`、`LICENSES/BSD-3-Clause-CharLS.txt`。
- 修改声明：发布树统一换行与 include 路径；未删除原版权说明。

### 1.3 IJG JPEG

- 文件：`dep/Z.MemoryRaster.JPEG.*`（11 个 `.pas`，含 `DICT`、`BitStream`、`Coder`、`Huffman`、`Marker`、`Type_LIB` 等）。
- 版权与上游：Independent JPEG Group，Thomas G. Lane 等；基于 IJG JPEG 工作的算法与表。
- 许可：IJG License，全文见 `LICENSES/IJG.txt`。
- 修改声明：Pascal 移植与发布树 include/换行调整；原文件归属按上游保留；分发二进制时须在文档中注明基于 IJG 工作。

### 1.4 libwebp 参考派生

- 文件：`dep/Z.MemoryRaster.WEBP.*`（1 个 `.pas` + 11 个 `.inc`）。
- 版权与上游：Google Inc. libwebp 参考实现派生（VP8/VP8L/容器与位流逻辑）。
- 许可：BSD-3-Clause，全文见 `LICENSES/BSD-3-Clause-libwebp.txt`。
- 修改声明：纯 Pascal 重写/移植与 include 路径调整；不得使用 Google 名称背书。

### 1.5 JsonDataObjects

- 文件：`dep/Z.Delphi.JsonDataObjects.pas`。
- 版权与上游：Copyright (c) 2015-2016 Andreas Hausladen。
- 许可：MIT，文件头自带许可文本，全文见 `LICENSES/MIT.txt`。
- 修改声明：仅 include 路径与换行规范化，保留文件头。

### 1.6 mbed TLS Blowfish 与其它密码实现

- 文件：`dep/Z.Cipher.imp_TBlowfish.inc`。
- 版权与上游：ARM Limited，mbed TLS 的 Blowfish 参考实现，Apache-2.0；全文见 `LICENSES/Apache-2.0.txt`。
- 修改声明：Faithful Pascal port；保留算法说明。分发二进制时随附 Apache-2.0 许可与修改说明。
- **残余风险**：`dep/Z.Cipher.imp_TSerpent.inc` 注释称参考 Anderson/Biham/Knudsen 的官方 Serpent 参考实现，原参考代码未附单独许可；`Z.Cipher` 中 MARS、Twofish、RC6 等历史实现未逐一追溯上游许可。要求授权链完全可证时，请在商业发布前补证或替换。

### 1.7 FastMD5 / MD5_Transform-x64

- 文件：`dep/Z.MD5.pas`、`dep/Z.MD5_32.obj`、`dep/Z.MD5_64.obj`。
- 版权与上游：FastMD5 与 MD5_Transform-x64 的汇编/实现（历史文件头与注释保留）。
- 许可：MPL-2.0 或 LGPL-3.0-or-later 双许可；本仓库按 LGPL-3.0-or-later 使用，全文见 `LICENSES/LGPL-3.0.txt`。
- 修改声明：仅 include 路径与换行规范化；`.obj` 为原目标文件随源码分发，使用者可依 LGPL 条款重新链接。

### 1.8 NLopt 2.8.0 的 Pascal 移植

- 文件：`dep/Z.Learn.NLOPT.pas`、`Z.Learn.NLOPT.BOBYQA.pas`、`Z.Learn.NLOPT.COBYLA.pas`、`Z.Learn.NLOPT.NelderMead.pas`、`Z.Learn.NLOPT.Types.pas`。
- 版权与上游：NLopt 2.8.0（Steven G. Johnson 与贡献者；BOBYQA 为 M. J. D. Powell 算法的移植），文件头注明 Faithful port。
- 许可：MIT 风格许可，声明文本见 `LICENSES/MIT-NLopt.txt`；算法作者归属见各文件头。
- 修改声明：Pascal 移植与 include 路径调整。

### 1.9 LingoFuse Pascal 桥接

- 文件：`dep/lingofuse_helper.pas`、`dep/lingofuse_import.pas`、`dep/lf_http_bridge_client.pas`、`dep/pascal_agent_service_unit.pas`。
- 版权与上游：LingoFuse（Copyright (c) 2026 老张），MIT；见 `LICENSES/MIT.txt`。
- 修改声明：仅 include 路径调整（含 `Z.Define.inc` 对齐）与换行规范化。

### 1.10 Z 体系原创与洁净替换

- `src/Laya.*.pas`（8 个单元）与示例、文档、脚本：作者老张（PassByYou888）原创，按根 `LICENSE` 的 MIT 发布。
- `dep/Z.AES.pas`、`dep/Z.Int128.pas`：采用 Z-H265 的 clean-room 实现（AES 为 FIPS-197，Int128 为无第三方代码的兼容布局实现），不使用母体旧版来源不明实现。
- `dep/` 中其余 `Z.*` 基础单元由老张原创或历史整理；若未来发现未列出的第三方来源，应按维护规则补充归属，不应默认视为原创。

### 1.11 字体资源与残余风险

- 文件：`dep/MemoryRaster_DefaultFont.RES`、`dep/MemoryRaster_LargeFont.RES`、`dep/MemoryRaster_DefaultFont.rc`、`dep/MemoryRaster_LargeFont.rc`、`dep/MemoryRasterFont.zFont`、`dep/MemoryRasterLargeFont.zFont`。
- 来源：母体光栅库字体生成流程，原始字体名称与许可记录未留档。
- 处理：保留运行所需资源并在本文件与 README 风险清单明确披露；商业发布前应补充授权证明，或换用许可明确的开源字体重新生成。

### 1.12 Laya Python 与 Laya C++ 体系

- `python/laya/` 为上游 Laya Python 运行时副本，Apache-2.0（Copyright (c) Convai Innovations，全文见 `python/laya/LICENSE`）；本仓库修改了默认模型解析与下载路径（`python/laya/laya/model_source.py`、`agent.py`、`router.py`、`onnx_agent.py`、`train.py`、`serve.py`、`revisions.py`、`evals_cli.py`、`train_cli.py`）并新增 `python/py/layaservice` 的首次启动 ModelScope 补齐逻辑；修改后的文件保留原归属声明。`python/scripts/fetch_models.py`、`python/download_models.py` 为本次新增的模型下载脚本。
- `cpp/` 为上游 Laya C++ 运行时，MIT（Copyright (c) 2026 Lars Karlslund，全文见 `cpp/LICENSE`）；本仓库修改了 `cpp/scripts/download_model.py` 的默认模型来源为 ModelScope、支持 `--layout flat|nested` 与按 `models/` 向上发现模型根，新增 `cpp/download_models.py`、根目录 `download_models.py`（两套后端共享根目录 `models/`）。随仓 `cpp/third_party/ggml`（MIT）与 `cpp/third_party/cpp-httplib`（MIT）保留各自 `LICENSE`；`cpp/third_party/laya-cpp` 来自上游 Laya 项目（Apache-2.0）。
- 模型权重不进入本仓库：`PassByYou888/laya`、`PassByYou888/laya-multilingual`、`PassByYou888/laya-typed-decisions` 为公开的 ModelScope 仓库；下载脚本不写入任何密码或 Token。

### 1.13 Demo 运行时 DLL 与 LingoFuse 许可

- 文件：`demos/runtime/LingoFuse64.dll`、`z_ipc_64.dll`、`mimalloc64.dll`、`mimalloc-redirect.dll`。
- 来源：LingoFuse 官方 Windows x64 运行时产物；LingoFuse 与 z_ipc 为老张原创，MIT（全文见 `LICENSES/LingoFuse-MIT.txt`）；mimalloc 为 Microsoft Corporation 的 MIT 许可实现（全文见 `LICENSES/mimalloc-MIT.txt`）。
- 用途：供已编译 Laya demo 在同目录加载 LingoFuse IPC 与分配器；`demos/runtime/copy_runtime.ps1` 可将四个 DLL 复制到 `demos/lazarus/Binary` 与 `demos/delphi/Binary`。
- 修改声明：未修改 DLL 二进制，仅随仓库分发并附上对应许可文本。

## 2. 许可兼容性与分发口径

- AGG 2.4、MIT、BSD-3-Clause、Apache-2.0、IJG 与 MIT 原创代码可以并存；各组件保留原归属与许可声明。
- LGPL-3.0-or-later 的 MD5 组件以源码与目标文件形式随仓库提供，使用者可重新链接；分发二进制时应随附对应源码、LGPL 全文和修改说明。
- 本仓库整体标注 MIT 仅适用于老张原创部分；第三方文件不得被重新标注为 MIT，亦不得移除原版权头。
- 未纳入本仓库：FFmpeg、H.264/H.265、HEVC、MiniAudio、BASS、MP3/AAC/FLAC/Opus 或数据库服务器体系；因此不涉及这些编解码器专利池。

## 3. 仍需注意的来源与合规边界

- 内置默认/大字体 `.RES`、`.zFont` 的原始字体许可未留档。
- Serpent 参考实现及部分历史密码实现（MARS、Twofish、RC6 等）上游许可未逐一追溯。
- `Z.Learn.*` 统计/优化片段除 NLopt 外，其它历史实现的上游出处未逐文件比对；如用于高合规场景应补充审计。
- 本仓库不提供专利 FTO 分析；图形、压缩、密码与统计算法均按现有实现提供，使用者应自行评估目标地区的专利与出口合规要求。
- 交付物按“现状”提供，不附带任何明示或默示担保。

## 4. 维护规则

- 任何新增第三方代码、表、资源或二进制：同步更新本文件、`LICENSES/`、源文件版权头与 README 风险清单。
- 发现新的未知来源：先评估，再选择取得许可证明、替换为许可明确实现、独立重写或显著披露，不得沉默或虚假声明。
- 修改第三方文件时保留原版权头并新增修改说明。
- 本文件与 `LICENSE`、`LICENSES/`、`dep/README*.md`、`README.md`、`README_en.md`、`llms.txt` 保持同步。
