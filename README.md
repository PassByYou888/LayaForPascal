# LayaForPascal

> **Z 系开源项目导航**：本项目属于 Z 系开源生态。项目入口 [zpascal.net/capability/laya-earnedvalue.html](https://zpascal.net/capability/laya-earnedvalue.html) · 能力与下载总览 [zpascal.net](https://zpascal.net/) · 桌面工作台 [Z-Studio](https://zpascal.net/zstudio.html) · 开源主页 [GitHub @PassByYou888](https://github.com/PassByYou888) · 问题反馈 [Issues](https://github.com/PassByYou888/LayaForPascal/issues)


> **开发理念：以人类为中心，借助 AI 的力量。** 老张的所有项目都坚持这一原则：离开 AI 之后，人类仍然可以胜任并接手现有的开发。例如，你现在使用一个仓库的代码继续开发，可以完全脱离 AI，依靠源码、文档和常规工程流程独立完成；AI 只是加速开发的力量，不是接手项目的门槛。

**纯 Pascal 的决策引擎客户端与 250 台双套件示例**——把 Laya 决策引擎的 8 个核心单元、LingoFuse 桥接、Z 体系编译闭包与 125 台 Lazarus LCL / 125 台 Delphi 套件示例整理为可独立编译、可复现、可发布的仓库，面向 **Delphi 37** 与 **Free Pascal 3.2.2 / Lazarus 4.8**（Windows x64）。

- 仓库：<https://github.com/PassByYou888/LayaForPascal>
- 中文文档即本页；英文对应 [`README_en.md`](README_en.md)；机器可读摘要 [`llms.txt`](llms.txt)
- 许可：原创部分 MIT（第三方组件保留各自许可，见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 与 [`LICENSES/`](LICENSES/)）

---

## 这是什么

LayaForPascal 是 Laya 决策引擎的 Pascal 侧发行树。它不是只有一个 HTTP 包装，而是把业务请求/响应类型、协议编解码、客户端门面、诊断、绘图辅助、预设与服务生命周期管理组合成一套可直接接入 Delphi 与 Lazarus 工程的客户端栈，并提供 250 台覆盖统计、运筹、排程、工程与政务服务场景的真实演示。

- **8 个引擎单元**：`Laya.Types`、`Laya.Json`、`Laya.Protocol`、`Laya.Client`、`Laya.Diagnostics`、`Laya.Draw`、`Laya.Presets`、`Laya.Service.Manager`。
- **LingoFuse 桥接**：`lingofuse_helper`、`lingofuse_import`、`lf_http_bridge_client`、`pascal_agent_service_unit`，把本地推理服务连接、请求路由与 IPC/HTTP 桥接封装为可复用单元。
- **完整依赖闭包**：`dep/` 369 个源文件与资源，含 Z 基础库、MemoryRaster 光栅/AGG/JPEG/JPEG-LS/WebP、统计与 NLOPT 子集、字体资源；两套编译器都不依赖全局单元路径。
- **两套 125 台示例**：Lazarus LCL 125 台（`_176`–`_300` 无缺号）与 Delphi 套件 125 台（123 VCL + 1 FMX + 1 随套件交付的 LCL），由统一 `demos/pmmake.pms` 生成 250 个相对路径工程。
- **617 张实拍截图**：全部由原 PNG 经 MemoryRaster 自编 `png2jpg` 以质量 50 转成 JPG，逐张附说明并直接嵌入本页文末图库。

---

## 上游来源与整理工作量

本仓库由母体工作盘导出后整理为独立发行树，所有源文件保留原名，过程可复核：

- **源码导出**：SourceCodeBuilderTool 按 6 条规则从 Laya、LingoFuse、Render、Learn 与 Z 根闭包导出；`files selected 377 / files copied 204 / files patched 172 / files verified 208 / directives ok 172 / directives bad 0 / errors 0 / RESULT SUCCESS`。
- **依赖闭包**：静态递归扫描从 Laya、LingoFuse、两套 demo 与公共单元出发，得到 220 个编译单元（Render 158、Z 根 38、Learn 12、Laya 8、LingoFuse 4）、150 个 `.inc` 片段与 4 个资源/目标文件；加上 4 个字体侧 `.rc`/`.zFont` 资产后随仓导出。`Z.AES.pas` 与 `Z.Int128.pas` 采用 Z-H265 洁净实现，不使用母体旧版来源不明代码。
- **演示整理**：Delphi demo 来自原 Delphi 演示工作目录、Lazarus demo 来自原 Lazarus 演示工作目录；去掉旧 `Binary/`、`Temp/` 与旧 README 表格后归集，保留每台工程目录与 `Common` 公共单元；截图从旧 `Binary` 统一转换，不携带构建产物。
- **工程与编译**：`demos/pmmake.pms` 用相对路径重新生成 125 个 Lazarus `.lpi`、124 个 Delphi `.dproj` 与 1 个 Delphi 套件内 LCL `.lpi`，并执行两套件全量 Release 编译。
- **统计口径**：发布树（不含构建产物）合计约 2,167 个文件、150.3 MB；其中 `src/` 8 个文件 109,497 B，`dep/` 369 个来源文件加 2 个说明文件约 69.4 MB，两套 demo 源码 1,144 个文件约 30.4 MB，截图 617 张约 50.1 MB，其余为文档、许可与构建脚本。

---

## 拿来就能用

- **直接编译演示**：克隆后打开 `demos/lazarus/` 或 `demos/delphi/` 下任一工程，或执行 `pmmake demos\pmmake.pms` 统一重生成工程；所有依赖都在 `src/` 与 `dep/`。
- **接入自己的工程**：把仓库的 `src/` 与 `dep/` 加入编译器搜索路径（Delphi 用 `DCC_UnitSearchPath`，Lazarus 用 Other Unit Files），`uses Laya.Client, Laya.Types, Laya.Protocol;` 即可开始；`Z.Define.inc` 由 `dep/` 提供。
- **本地服务对接**：交互式判定按钮需要先启动外部 `laya-lf-service` 推理服务（服务二进制与模型不随本仓库分发）；每台 demo 的离线 `-selftest` 自测路径不需要服务。
- **统计与运筹演示**：从工单分诊、内容审核到校准、混淆矩阵、生存分析、SPC、排程套裁、冷库月台、动平衡与光伏失配，250 台 demo 直观展示协议调用、绘图与结果核对方法。

---

## 仓库结构

- `src/` — 8 个 `Laya.*.pas` 核心引擎单元。
- `python/` — Laya Python 运行体系（`laya.py`/`laya.cmd`、`py/layaservice` 桥接、`vendor`、`laya/` 引擎源码副本、`scripts/fetch_models.py` 与 `download_models.py`）；默认模型来源为 ModelScope 镜像 `PassByYou888/laya*`，首次启动缺模型或不完整时自动断点续传补齐。
- `cpp/` — Laya C++ 源码体系（`CMakeLists.txt`、`src/`、`include/`、`LF/`、`scripts/`、`docs/`、`tests/` 与随仓源码 `third_party/`）；模型下载器 `scripts/download_model.py` 默认走 ModelScope 镜像。
- `download_models.py` — 仓库根统一下载入口，`--target python|cpp|all` 分别调用两套体系的下载脚本，默认共用仓库根 `models/`。
- `dep/` — 编译期真实依赖闭包（220 单元 + 150 片段 + 4 个资源/目标文件，另含 4 个字体资产与 2 个说明页）；第三方来源与许可见 `dep/README.md`。
- `demos/lazarus/`、`demos/delphi/`、`demos/screenshots/`、`demos/runtime/`、`demos/pmmake.pms` — 两套 125 台 demo、617 张截图、LingoFuse 运行时 DLL 支撑与统一工程脚本。
- `docs/` — 构建验证记录、单元地图、截图索引（中英文）。
- `source-data/` — CodeBuilder 配置、空规则 PascalUnitRewriter 任务单与说明。
- `LICENSES/`、`LICENSE`、`THIRD_PARTY_NOTICES.md` — 原创许可、第三方归属、许可全文与残余风险披露。
- `.scb_manifest` — SourceCodeBuilderTool 导出的逐文件清单（供核对导出树）。
- `.gitignore`、`.gitattributes` — 排除构建产物并固定文本/二进制换行与属性。

---

## Laya Python / C++ 体系与模型下载

本仓库除 Pascal 客户端与 250 台 demo 外，还收纳了 Laya 的两套运行体系；模型权重不进入 Git，两套后端共用仓库根目录的 `models/`，统一从本账号 ModelScope 公开仓库获取。

- **后端怎么选**：追求效率、吞吐、批量或需要 GPU（CUDA）时选 **C++ 版 `cpp/`**，需要自己用 CMake 编译库和 `laya-lf-service.exe`（Windows 构建脚本 `build_cpu.ps1` / `build_cuda.ps1`，依赖 VS2022 C++、CMake、ICU，CUDA 另需 NVIDIA 驱动与 Toolkit）；纯 CPU 运行、想最快落地或不想编译时选 **Python 版 `python/`**，纯 CPU 下 Python 路径开箱即用，但需要先安装 Python 附加库（见下）。两套后端暴露同样的九个 `laya.*` API，同一个 `ipc:laya_service` 端点二选一启动，Pascal demo 和客户端库无需改代码。
- **Python 版 `python/` 与附加库**：需要 Windows x64 + Python 3.10+（实测 3.14），并安装运行依赖 `torch`、`transformers`、`safetensors`、`huggingface_hub`、`numpy`、`vegaml`、`cryptography`（`transformers` 会带入 `tokenizers` 等）。CPU 版 torch 建议走官方 CPU 源：`python -m pip install -U torch --index-url https://download.pytorch.org/whl/cpu`，再执行 `python -m pip install -U "transformers>=4.48" safetensors huggingface_hub numpy vegaml cryptography`。然后用 `python\laya.cmd` 或 `python laya.py` 启动；引擎默认从 ModelScope 镜像解析 checkpoint，首次启动发现 `models/`（或 `python/models/`）缺文件或不完整时自动补齐，`LAYA_AUTO_FETCH=0` 可关闭自动下载。详细版本与排障见 [`python/INSTALL.md`](python/INSTALL.md) 和 [`python/README.md`](python/README.md)。
- **C++ 版 `cpp/`**：包含 CMake 工程、`src/`、`include/`、`LF/`、`scripts/`、`tests/` 与源码化 `third_party/`；提交树不包含服务二进制、ICU 静态库与 CUDA 构建目录。构建与运行说明见 [`cpp/BUILD_LF.md`](cpp/BUILD_LF.md)；`cpp/scripts/download_model.py` 默认 `--source modelscope`，服务启动时从 exe 所在目录向上查找最近的 `models/`（兼容共享扁平布局 `models/laya`、`models/laya-multilingual`、`models/laya-typed-decisions` 与旧嵌套布局 `models/laya/{multilingual,typed-decisions}`），也可显式传 `--models DIR`。GPU 运行优先 `laya-lf-service.exe --auto --variant multilingual`（有 CUDA 设备即用 GPU，无设备时日志明确说明并回落 CPU；`--cuda` 无设备则退出码 7）。
- **ModelScope 镜像仓库**：[PassByYou888/laya](https://www.modelscope.cn/models/PassByYou888/laya)、[PassByYou888/laya-multilingual](https://www.modelscope.cn/models/PassByYou888/laya-multilingual)、[PassByYou888/laya-typed-decisions](https://www.modelscope.cn/models/PassByYou888/laya-typed-decisions)。公开仓库下载不需要在仓库里写入任何账号密码或 Token。
- **统一下载入口**：`python download_models.py`（默认 `--target all`，写入 `<repo>/models`），`python download_models.py --check` 校验，`--target python|cpp` 只调用对应后端脚本，`--only laya-multilingual` / `--variant` 可筛选，`--dest DIR` 可改共享模型根。单独使用时 Python 为 `python python/scripts/fetch_models.py [--check]`，C++ 为 `python cpp/scripts/download_model.py --variant all [--check]`（默认嵌套布局；加 `--layout flat` 写共享扁平布局）。
- **Demo 编译与运行支撑**：250 台工程由 `pmmake demos\pmmake.pms` 统一生成，编译期依赖闭包（`Z.MemoryRaster.*`、`Z.DrawEngine`、`Z.Agg.*`、`Z.JLS.*`、JPEG/WebP、`Z.Learn.*`、LingoFuse 桥接单元与字体资源）已在 `dep/` 中随仓提供；运行时需要把 `demos/runtime/` 里的 `LingoFuse64.dll`、`z_ipc_64.dll`、`mimalloc64.dll`、`mimalloc-redirect.dll` 放到 demo 可执行文件同目录（`demos\runtime\copy_runtime.cmd` 会复制到 `demos\lazarus\Binary` 与 `demos\delphi\Binary`）。demo 只连接服务、不自行拉起服务：先启动 Python 或 C++ 服务监听 `ipc:laya_service`，再运行 demo；`-selftest` 用于自动附着、预测与截图验证。

---

## 快速开始

环境要求：Windows x64；Delphi Studio 37.0 或 Lazarus 4.8 / FPC 3.2.2；重新生成工程需要 pmmake 1.1。已提交的 `.lpi` / `.dproj` 可被 IDE 直接打开，不强制使用 pmmake。

1. 克隆仓库：`git clone git@github.com:PassByYou888/LayaForPascal.git`。
2. 重新生成工程（可选）：`pmmake demos\pmmake.pms`。
3. 全量编译（可选，仓库已带 250 个工程文件）：
   - Lazarus：`pmmake demos\pmmake.pms --build-tree=demos\lazarus --jobs=8 --mode=Release --target=lpi`
   - Delphi：先 `call "<Studio>\bin\rsvars.bat"`，再 `pmmake demos\pmmake.pms --build-tree=demos\delphi --jobs=6 --mode=Release --target=dproj`
4. 运行前先执行 `demos\runtime\copy_runtime.cmd` 把四个 LingoFuse DLL 复制到 `Binary` 目录；再运行 `demos/lazarus/Binary/*.exe` 或 `demos/delphi/Binary/*.exe`。离线自测可加 `-selftest`；在线预测前需先启动 Python 或 C++ 的 `laya-lf-service` 并监听 `ipc:laya_service`。

---

## 单元地图

- 引擎核心：`Laya.Types`（类型）、`Laya.Json`（JSON）、`Laya.Protocol`（协议）、`Laya.Client`（客户端）、`Laya.Diagnostics`（诊断）、`Laya.Draw`（绘图）、`Laya.Presets`（预设）、`Laya.Service.Manager`（服务管理）。
- 演示公共单元：Lazarus `Common` 7 单元（异步、画布/图表/可视化、LCL 桥接、忙提示、统计）；Delphi `Common` 8 单元（在 LCL 侧基础上含 FMX 与 VCL 桥接）。
- 依赖闭包：Z 基础根、`Z.MemoryRaster.*` / `Z.DrawEngine` / `Z.Agg.*` / `Z.JLS.*`、`Z.Learn.*` 与 `Z.Industry.CutNest`、LingoFuse 4 单元、洁净版 `Z.AES` / `Z.Int128`。完整逐族说明见 [`docs/module-map.md`](docs/module-map.md)。

---

## Demo 清单

250 台演示覆盖编号 176–300（两套各自编号完整）：见 [`demos/README.md`](demos/README.md) 与各套件 `README.md` 的工程导航；每台逐张截图与说明见本页文末图库。

- 176–188 分诊/审核/批量/健康与服务、行业套件、邮件、情感、置信度校准、混淆矩阵、阈值扫描、序数分级、多视角一致性。
- 189–205 生物等效性、SPC 能力、生存分析、信贷 PD、Weibull 可靠性、AQL 抽样、Erlang C、剂量反应、Monte Carlo PERT、理赔分诊、流式 SPC、方法学比对、统计台、评分卡、冷链温度墙、拣货路线、门诊候诊。
- 206–228 供应商风险、毛利桥、套裁、路径回放、流程瓶颈、验布、超声、套色、注塑、岩板对花、晶粒度、继电保护、复配配方、冷库月台、灭菌锅、泵组、动平衡、换模排序、轴承包络谱、换热器结垢、张力环、管线避让、光伏失配。
- 229–250 电网故障、硅片派工、漏点定位、优惠券设计、储能套利、电梯群控、生鲜订货、风电报价、电芯配组、水锤、冷链、风网平衡、AGV 死锁、交接、撮合、配色、照度、尺寸链、SPC 漂移、吊装与其余扩展型视觉演示。
- 251–300 箱线/漏斗/热力/散点矩阵、统计分布、ROC/PR、校准/混淆/阈值、生存/瀑布/日历/树图/雷达/仪表/地图/甘特等统计与运营看板；逐台见根目录文末图库与 [`docs/screenshots.md`](docs/screenshots.md)。

---

## 构建验证记录

- 工程生成：`projects=250 dproj=124 lpi=126 failed=0 warnings=0`。
- 基线全量编译（Release）：Lazarus `125/125` 通过（8 并发，640.4 s）；Delphi 套件 `125/125` 通过（6 并发，419.5 s；含 123 VCL、1 FMX、1 LCL）。
- 为 44 个第三方/派生文件补齐版权与许可头后再次全量编译：Lazarus `125/125` 通过（248.7 s）；Delphi 套件 `125/125` 通过（406.7 s）；两次全量编译合计 500 工程次，失败 0。

证据与复现命令见 [`docs/build-and-verify.md`](docs/build-and-verify.md)。截图 617 个 `.png` 命名文件（500 个真实 PNG、117 个扩展名为 `.png` 但文件头为 BMP）全部转成质量 50 JPG，保留原文件名并核对 JPG 文件头与尺寸；根 README 与 README_en 逐张嵌入且不重复引用。

---

## 命名与迁移说明

- 本轮发布**未改名、未迁移命名空间**：Laya 核心单元已经统一为 `Laya.*`；`dep/` 保留母体 `Z.*` / `LingoFuse` 原名；用户未指定新前缀，按 Z 系发布规则命名权归人类。
- `source-data/pascal-unit-rewriter/job.json` 是 `pascal-unit-rewrite/v1` 空规则任务单（`units` / `symbols` / `custom` 均为空），记录本轮不发生改名。已用 `PascalRewriteModelCli` 校验空规则任务单并生成空模型（`VALIDATION_OK` / `BUILD_OK`），工程文件由 `pmmake` 重新生成并二次验证；因规则为空，未对源码树运行有变更的 PRP 改写。
- `dep/Z.AES.pas` 与 `dep/Z.Int128.pas` 不是母体旧版：来自 Z-H265 的 clean-room 实现，详见 `THIRD_PARTY_NOTICES.md`。
- 公开文档不包含盘符路径；`source-data/` 的构建配置按 SOP 保留原始绝对路径仅作审计复现说明。

---

## 授权与法律风险自评清单

**总体**：本仓库原创引擎、演示与文档按 MIT 发布（Copyright (c) 2026 老张）。`dep/` 中第三方/派生成分保留各自许可，不能把整个仓库笼统称为“全部作者原创 MIT 代码”。

- **第三方许可已补齐文本**：AGG 2.4、pascal_jls（MIT）、CharLS 参考（BSD-3-Clause）、IJG JPEG、libwebp 派生（BSD-3-Clause）、JsonDataObjects（MIT）、mbed TLS Blowfish（Apache-2.0）、FastMD5/MD5_Transform-x64（MPL-2.0 或 LGPL-3.0-or-later，本仓库按 LGPL-3.0-or-later 使用）、NLopt 2.8.0 移植（MIT 风格）、LingoFuse（MIT）。全文在 `LICENSES/`。
- **已整改**：`Z.AES.pas` 与 `Z.Int128.pas` 使用干净实现，替代母体旧版来源不明代码。
- **残余风险 1 — 内置字体资源**：`MemoryRaster_DefaultFont.RES`、`MemoryRaster_LargeFont.RES` 及对应 `.rc`/`.zFont` 的原始字体名称与许可未留档；商业发布前应补证或替换为许可明确的开源字体。
- **残余风险 2 — 历史密码实现**：`Z.Cipher.imp_TSerpent.inc` 注释称参考 Serpent 官方实现但未附单独许可；MARS/Twofish/RC6 等历史实现未逐一追溯，要求授权链完全可证时应补证或替换。
- **残余风险 3 — 历史统计算法与字体片段**：`Z.Learn.*` 除 NLopt 外的来源未逐文件比对；`Z.MemoryRaster.Font.Data.inc` 等字体数据来源记录不足。
- **使用前快速自评**：① 是否分发二进制（含静态链接）？→ 随附 `THIRD_PARTY_NOTICES.md`、`LICENSES/` 对应许可和源码，保留第三方版权头；② 是否修改第三方文件？→ 保留原归属并注明修改；③ 是否商业/应用商店/硬件发布？→ 评估密码、压缩、图形算法专利与字体/Serpent 残余风险；④ 不接受任一风险？→ 先替换或取得授权，或不要使用/分发。
- **免责声明**：本清单不是法律意见，不提供专利 FTO 分析，也不构成权利无瑕疵担保；交付物按“现状”提供，细节见 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`。

---

## 算法、著作权、专利与许可

- **著作权**：Laya 引擎、demos、docs 与截图归老张（PassByYou888）；第三方/派生文件在文件头或 `THIRD_PARTY_NOTICES.md` 标明上游作者与许可。
- **商标/背书**：libwebp 派生部分不得使用 Google 名称背书；AGG、pascal_jls、CharLS、IJG、JsonDataObjects、mbed TLS、NLopt 等均不得暗示原作者为 LayaForPascal 背书。
- **专利**：本仓库不包含视频/音频编解码器；图像/压缩/密码/统计算法按现有实现提供，不附带任何明示或暗示的专利授权；商业分发前请自行评估目标法域。
- **许可兼容性**：MIT / BSD-3-Clause / Apache-2.0 / IJG / AGG 2.4 与 LGPL-3.0-or-later 的 MD5 组件可并存；第三方部分保留原许可，逐项见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

---

## 已知限制

- 平台只在 **Windows x64** 上验证 Delphi 37 与 Lazarus 4.8 / FPC 3.2.2；Linux/macOS 未验证。
- 在线判定按钮需要外部 `laya-lf-service` 与模型，仓库不包含推理服务二进制或模型文件；离线 `-selftest` 不依赖服务。
- 本仓库仅做编译与离线自测路径验证，不声称覆盖所有模型/服务版本或所有交互路径的人工验收。
- `dep/` 是编译依赖闭包，不代表完整 Z 平台发行；未纳入视频/音频编解码器、FFmpeg、MiniAudio、BASS、数据库服务器体系。
- 未发布预编译二进制附件；Release 仅对应源码与工程。

---

## 相关 Z 系项目

- **LingoFuse** — Laya 服务桥接与本地推理通信的同体系上游；本仓库 `dep/` 含其 4 个 Pascal 桥接单元。
- **Z-Chart** — 图表/脚本图表与渲染发行；本仓库的发布结构、`pmmake` 约定与合规模板参考了它，光栅与 AGG/JLS 依赖同源。
- **Z-H265** — 本仓库洁净版 `Z.AES.pas` / `Z.Int128.pas` 的来源。
- **Z-Raster** — Z 系光栅与渲染发行，和 `Z.MemoryRaster.*` 共享同源闭包。
- 这些仓库没有强制代码依赖，可单独使用；技术体系上同属 Z 系 Pascal 栈的客户端、图形、光栅与工具层。

---

## 技术体系构成

按项目源码文件归类：

- 跨语言 RPC 与分布式体系（S07）
- 游戏世界与运行时体系（S19）
- 基础库体系（S01）
- 渲染与图形体系（S09）

---

## 代码量统计

- 代码行（非空、非注释）：1,258,497 行
- 物理行：1,592,501 行
- 代码文件：3,078 个
- 语言构成：Pascal 532,531 行（42.3%）；C/C++ 472,965 行（37.6%）；Python 142,701 行（11.3%）；Go 32,051 行（2.5%）；Java 21,287 行（1.7%）；其余语言合计 56,962 行（4.5%）
- 统计口径：代码行为非空且非注释行，不统计二进制、窗体与工程描述文件。

---

## AI 重生成成本假设估算

> 说明：本仓库代码不一定是全部由 AI 生成，很多可能由人工编写；以下仅为“如果本项目全部代码由 AI 从零重新生成”的假设性估算，不代表实际发生费用。价格按 2026 年 12 月 API 标价（1 美元 ≈ 7.1 元人民币）；假设白天工作（不使用 DeepSeek 夜间空闲折扣），按统计学估算，平均每个项目会失败 3 次以上；这里按 3 次失败保守计算（1 次成功 + 3 次失败重试，共 4 次尝试），每轮尝试按源码 token 的输入 5 倍、输出 2 倍计算，不含缓存与 Batch 折扣。
>
> 所有项目都不是凭空造出来的，而是在反反复复的失败、跌倒与重试中不断尝试做出来的，这也是 AI 智能体开发项目的常态。在智能体与 AI 时代普及之前，作者经常推翻自己的设计与架构；每一次推翻都是一次进步，每一次推翻也都是从头再来。大家可以从 ZServer4D，以及从 ZNet 到 ZNetV2 等项目的演进中看到这种蛛丝马迹。

- 源码规模：约 19,215,566 tokens（按 3.34 字符/token 抽样换算）
- 假设 token 消耗：输入约 384,311,320 tokens、输出约 153,724,528 tokens
- DeepSeek（deepseek-v4-pro 白天价）：约 ¥7,609（$1,072）
- Claude（Claude Sonnet 5.5/5.6）：约 ¥16,372（$2,306）
- GPT（GPT-6.2 Sol）：约 ¥16,372（$2,306）

---

## 截图图库（617 张）

全部截图来自原有两套 demo 的实拍 PNG，按质量 50 转成 JPG（不再保留 PNG）；每张图上方一行说明标明 demo、编号与视图类型。图片路径相对于本 README。

### Delphi 套件（182 张）

单张工单分诊：归口部门 + 紧急度 + 情绪 —— _176_Laya_Triage_VCL · 主界面
![_176_Laya_Triage_VCL screen](demos/screenshots/delphi/_176_Laya_Triage_VCL_screen.jpg)

内容审核：违规类别 + 严重度 + 处置 —— _177_Laya_Moderation_FMX · 主界面
![_177_Laya_Moderation_FMX screen](demos/screenshots/delphi/_177_Laya_Moderation_FMX_screen.jpg)

批量工单：读 csv、整批判定、写 csv —— _178_Laya_Batch_VCL · 主界面
![_178_Laya_Batch_VCL screen](demos/screenshots/delphi/_178_Laya_Batch_VCL_screen.jpg)

服务控制台：健康、模型目录、路由一次请求 —— _179_Laya_Health_LCL · 主界面
![_179_Laya_Health_LCL screen](demos/screenshots/delphi/_179_Laya_Health_LCL_screen.jpg)

12345 热线派单：7 候选部门 + 自动/建议/转人工 —— _180_Laya_Gov_Dispatch · 主界面
![_180_Laya_Gov_Dispatch screen](demos/screenshots/delphi/_180_Laya_Gov_Dispatch_screen.jpg)

多行业判定台：同一引擎四套行业口径 —— _181_Laya_Industry_Suite · 主界面
![_181_Laya_Industry_Suite screen](demos/screenshots/delphi/_181_Laya_Industry_Suite_screen.jpg)

邮件分诊：类型 + 优先级 + 是否可自动回复 —— _182_Laya_Email_VCL · 主界面
![_182_Laya_Email_VCL screen](demos/screenshots/delphi/_182_Laya_Email_VCL_screen.jpg)

情感与升级：情绪分级 + 转人工/流失信号 —— _183_Laya_Sentiment_VCL · 主界面
![_183_Laya_Sentiment_VCL screen](demos/screenshots/delphi/_183_Laya_Sentiment_VCL_screen.jpg)

置信度校准：可靠性图、ECE/Brier/LogLoss —— _184_Laya_Calibration_VCL · 主界面
![_184_Laya_Calibration_VCL screen](demos/screenshots/delphi/_184_Laya_Calibration_VCL_screen.jpg)

混淆矩阵：逐类 P/R/F1、macro-F1 —— _185_Laya_Confusion_VCL · 主界面
![_185_Laya_Confusion_VCL screen](demos/screenshots/delphi/_185_Laya_Confusion_VCL_screen.jpg)

阈值扫描：PR 曲线、F1-阈值曲线、TP/FP/FN —— _186_Laya_Threshold_VCL · 主界面
![_186_Laya_Threshold_VCL screen](demos/screenshots/delphi/_186_Laya_Threshold_VCL_screen.jpg)

序数分级：三级分布 + 期望误差 + Spearman —— _187_Laya_Ordinal_VCL · 主界面
![_187_Laya_Ordinal_VCL screen](demos/screenshots/delphi/_187_Laya_Ordinal_VCL_screen.jpg)

多视角一致性：同一工单三种提示，Fleiss κ —— _188_Laya_PersonaKappa_VCL · 主界面
![_188_Laya_PersonaKappa_VCL screen](demos/screenshots/delphi/_188_Laya_PersonaKappa_VCL_screen.jpg)

生物等效性：2×2 交叉、90% 置信区间 —— _189_Laya_PharmaBE · 主界面
![_189_Laya_PharmaBE screen](demos/screenshots/delphi/_189_Laya_PharmaBE_screen.jpg)

过程能力：Xbar-R 控制图 + Western Electric 判异 —— _190_Laya_SpcCapability · 主界面
![_190_Laya_SpcCapability screen](demos/screenshots/delphi/_190_Laya_SpcCapability_screen.jpg)

生存分析：Kaplan-Meier + 分层 log-rank —— _191_Laya_Survival · 主界面
![_191_Laya_Survival screen](demos/screenshots/delphi/_191_Laya_Survival_screen.jpg)

评分卡监控：AUC/KS/PSI + 阈值利润 —— _192_Laya_CreditPD · 主界面
![_192_Laya_CreditPD screen](demos/screenshots/delphi/_192_Laya_CreditPD_screen.jpg)

可靠性：Weibull 极大似然 + 保修预测 —— _193_Laya_ReliabilityWeibull · 主界面
![_193_Laya_ReliabilityWeibull screen](demos/screenshots/delphi/_193_Laya_ReliabilityWeibull_screen.jpg)

来料检验：抽样方案与 OC 曲线 —— _194_Laya_AqlSampling · 主界面
![_194_Laya_AqlSampling screen](demos/screenshots/delphi/_194_Laya_AqlSampling_screen.jpg)

坐席容量：Erlang C 排队决策 —— _195_Laya_ErlangC · 主界面
![_195_Laya_ErlangC screen](demos/screenshots/delphi/_195_Laya_ErlangC_screen.jpg)

剂量反应：4PL 曲线拟合 —— _196_Laya_DoseResponse · 主界面
![_196_Laya_DoseResponse screen](demos/screenshots/delphi/_196_Laya_DoseResponse_screen.jpg)

计划承诺：蒙特卡洛 PERT 网络 —— _197_Laya_MonteCarloPert · 主界面
![_197_Laya_MonteCarloPert screen](demos/screenshots/delphi/_197_Laya_MonteCarloPert_screen.jpg)

理赔单证分诊：逐张判、判完看账 —— _198_Laya_ClaimTriage · 主界面
![_198_Laya_ClaimTriage screen](demos/screenshots/delphi/_198_Laya_ClaimTriage_screen.jpg)

在线流控看板：数据流式进来，判异跟着走 —— _199_Laya_StreamSpc · 主界面
![_199_Laya_StreamSpc screen](demos/screenshots/delphi/_199_Laya_StreamSpc_screen.jpg)

方法学比对：Bland-Altman + 分级 kappa —— _200_Laya_MethodAgree · 主界面
![_200_Laya_MethodAgree screen](demos/screenshots/delphi/_200_Laya_MethodAgree_screen.jpg)

统计台：命令行 + 自然语言指令 —— _201_Laya_StatConsole · 主界面
![_201_Laya_StatConsole screen](demos/screenshots/delphi/_201_Laya_StatConsole_screen.jpg)

信贷审批台：拖阈值滑杆看坏账与收益 —— _202_Laya_CreditScorecard · 主界面
![_202_Laya_CreditScorecard screen](demos/screenshots/delphi/_202_Laya_CreditScorecard_screen.jpg)

冷链温度墙：24 探头 × 96 小时，点行看曲线 —— _203_Laya_ColdChainWall · 主界面
![_203_Laya_ColdChainWall screen](demos/screenshots/delphi/_203_Laya_ColdChainWall_screen.jpg)

仓库拣货路线：三种走法同一张单，小车跑全程 —— _204_Laya_PickRoute · 主界面
![_204_Laya_PickRoute screen](demos/screenshots/delphi/_204_Laya_PickRoute_screen.jpg)

门诊候诊沙盘：改医生数重排一天 —— _205_Laya_ClinicQueue · 主界面
![_205_Laya_ClinicQueue screen](demos/screenshots/delphi/_205_Laya_ClinicQueue_screen.jpg)

供应商风险矩阵：40 家气泡，点一家出一处置口径 —— _206_Laya_SupplierRisk · 主界面
![_206_Laya_SupplierRisk screen](demos/screenshots/delphi/_206_Laya_SupplierRisk_screen.jpg)

毛利率桥 + 归因树：点节点，桥只亮这一支 —— _207_Laya_MarginBridge · 主界面
![_207_Laya_MarginBridge screen](demos/screenshots/delphi/_207_Laya_MarginBridge_screen.jpg)

裁床套裁：一卷布两种排法，按料价算谁省 —— _208_Laya_CutNest · 主界面
![_208_Laya_CutNest screen](demos/screenshots/delphi/_208_Laya_CutNest_screen.jpg)

末端配送回放：拖滑杆看每一遍 2-opt 改短了哪两条边 —— _209_Laya_RouteReplay · 主界面
![_209_Laya_RouteReplay screen](demos/screenshots/delphi/_209_Laya_RouteReplay_screen.jpg)

工序流转卡点：线宽=流量、圆=PageRank，点一道亮上下游 —— _210_Laya_FlowBottleneck · 主界面
![_210_Laya_FlowBottleneck screen](demos/screenshots/delphi/_210_Laya_FlowBottleneck_screen.jpg)

验布机挑疵：9 处机器预标，划掉不该记分的，四分制定等 —— _211_Laya_FabricInsp · 主界面
![_211_Laya_FabricInsp screen](demos/screenshots/delphi/_211_Laya_FabricInsp_screen.jpg)

超声检测：拖探头，A 扫波形 + B 扫剖面同时出，按 DAC 判级 —— _212_Laya_UTScan · 主界面
![_212_Laya_UTScan screen](demos/screenshots/delphi/_212_Laya_UTScan_screen.jpg)

印刷套色：四块版半色调真叠印，方向键微调，放大镜看错位 —— _213_Laya_PrintRegister · 主界面
![_213_Laya_PrintRegister screen](demos/screenshots/delphi/_213_Laya_PrintRegister_screen.jpg)

注塑调机：废品率响应面，Nelder-Mead 对 BOBYQA 比试模模数（NLOPT） —— _214_Laya_InjMold · 主界面
![_214_Laya_InjMold screen](demos/screenshots/delphi/_214_Laya_InjMold_screen.jpg)

岩板对花：拖右板对中缝，量错位、缝差与吻合度，自动对花 —— _215_Laya_StoneBook · 主界面
![_215_Laya_StoneBook screen](demos/screenshots/delphi/_215_Laya_StoneBook_screen.jpg)

金相晶粒度：在晶粒照片上划测线，数晶界算 G 级，比 6 级线 —— _216_Laya_GrainSize · 主界面
![_216_Laya_GrainSize screen](demos/screenshots/delphi/_216_Laya_GrainSize_screen.jpg)

继电保护定值：三条反时限曲线，拖故障电流看级差与最坏点 —— _217_Laya_RelayCoord · 主界面
![_217_Laya_RelayCoord screen](demos/screenshots/delphi/_217_Laya_RelayCoord_screen.jpg)

复配配方：三元图拖动配方，COBYLA 在预算约束下找最高分 —— _218_Laya_BlendFormula · 主界面
![_218_Laya_BlendFormula screen](demos/screenshots/delphi/_218_Laya_BlendFormula_screen.jpg)

冷库月台 · 八车次怎么泊 —— _219_Laya_ColdDock · 主界面
![_219_Laya_ColdDock screen](demos/screenshots/delphi/_219_Laya_ColdDock_screen.jpg)

消毒供应中心 · 灭菌锅怎么装 —— _220_Laya_Sterilizer · 主界面
![_220_Laya_Sterilizer screen](demos/screenshots/delphi/_220_Laya_Sterilizer_screen.jpg)

泵房 · 开哪几台泵最省电 —— _221_Laya_PumpMix · 主界面
![_221_Laya_PumpMix screen](demos/screenshots/delphi/_221_Laya_PumpMix_screen.jpg)

转子动平衡 · 极坐标盘上拖配重 —— _222_Laya_RotorBalance · 主界面
![_222_Laya_RotorBalance screen](demos/screenshots/delphi/_222_Laya_RotorBalance_screen.jpg)

注塑换模排序 · 拖着排产单重排 —— _223_Laya_MoldSeq · 主界面
![_223_Laya_MoldSeq screen](demos/screenshots/delphi/_223_Laya_MoldSeq_screen.jpg)

轴承早期点蚀 · 包络谱诊断 —— _224_Laya_BearingEnv · 主界面
![_224_Laya_BearingEnv screen](demos/screenshots/delphi/_224_Laya_BearingEnv_screen.jpg)

换热器结垢 · 从四个温度反算清洗日 —— _225_Laya_Fouling · 主界面
![_225_Laya_Fouling screen](demos/screenshots/delphi/_225_Laya_Fouling_screen.jpg)

张力环与套准 · 拖 Kp/Ki 手柄 —— _226_Laya_WebTension · 主界面
![_226_Laya_WebTension screen](demos/screenshots/delphi/_226_Laya_WebTension_screen.jpg)

管线避让 · 拖机房布置看路由 —— _227_Laya_PipeRoute · 主界面
![_227_Laya_PipeRoute screen](demos/screenshots/delphi/_227_Laya_PipeRoute_screen.jpg)

光伏组串失配 · 点阴影看曲线塌台阶 —— _228_Laya_PvMismatch · 主界面
![_228_Laya_PvMismatch screen](demos/screenshots/delphi/_228_Laya_PvMismatch_screen.jpg)

Delphi 示例 Laya GridFault —— _229_Laya_GridFault · 主界面
![_229_Laya_GridFault screen](demos/screenshots/delphi/_229_Laya_GridFault_screen.jpg)

Delphi 示例 Laya WaferDispatch —— _230_Laya_WaferDispatch · 主界面
![_230_Laya_WaferDispatch screen](demos/screenshots/delphi/_230_Laya_WaferDispatch_screen.jpg)

Delphi 示例 Laya LeakLocate —— _231_Laya_LeakLocate · 主界面
![_231_Laya_LeakLocate screen](demos/screenshots/delphi/_231_Laya_LeakLocate_screen.jpg)

Delphi 示例 Laya CouponDesign —— _232_Laya_CouponDesign · 主界面
![_232_Laya_CouponDesign screen](demos/screenshots/delphi/_232_Laya_CouponDesign_screen.jpg)

Delphi 示例 Laya BessArb —— _233_Laya_BessArb · 主界面
![_233_Laya_BessArb screen](demos/screenshots/delphi/_233_Laya_BessArb_screen.jpg)

Delphi 示例 Laya ElevGroup —— _234_Laya_ElevGroup · 主界面
![_234_Laya_ElevGroup screen](demos/screenshots/delphi/_234_Laya_ElevGroup_screen.jpg)

Delphi 示例 Laya FreshOrder —— _235_Laya_FreshOrder · 主界面
![_235_Laya_FreshOrder screen](demos/screenshots/delphi/_235_Laya_FreshOrder_screen.jpg)

Delphi 示例 Laya WindBid —— _236_Laya_WindBid · 主界面
![_236_Laya_WindBid screen](demos/screenshots/delphi/_236_Laya_WindBid_screen.jpg)

Delphi 示例 Laya CellPack —— _237_Laya_CellPack · 主界面
![_237_Laya_CellPack screen](demos/screenshots/delphi/_237_Laya_CellPack_screen.jpg)

Delphi 示例 Laya WaterHammer —— _238_Laya_WaterHammer · 主界面
![_238_Laya_WaterHammer screen](demos/screenshots/delphi/_238_Laya_WaterHammer_screen.jpg)

Delphi 示例 Laya ColdChain —— _239_Laya_ColdChain · 主界面
![_239_Laya_ColdChain screen](demos/screenshots/delphi/_239_Laya_ColdChain_screen.jpg)

Delphi 示例 Laya VentBalance —— _240_Laya_VentBalance · 主界面
![_240_Laya_VentBalance screen](demos/screenshots/delphi/_240_Laya_VentBalance_screen.jpg)

Delphi 示例 Laya AgvDeadlock —— _241_Laya_AgvDeadlock · 主界面
![_241_Laya_AgvDeadlock screen](demos/screenshots/delphi/_241_Laya_AgvDeadlock_screen.jpg)

Delphi 示例 Laya ShiftHandover —— _242_Laya_ShiftHandover · 主界面
![_242_Laya_ShiftHandover screen](demos/screenshots/delphi/_242_Laya_ShiftHandover_screen.jpg)

Delphi 示例 Laya OrderMatch —— _243_Laya_OrderMatch · 主界面
![_243_Laya_OrderMatch screen](demos/screenshots/delphi/_243_Laya_OrderMatch_screen.jpg)

Delphi 示例 Laya ColorMatch —— _244_Laya_ColorMatch · 图表视图
![_244_Laya_ColorMatch chart](demos/screenshots/delphi/_244_Laya_ColorMatch_chart.jpg)

Delphi 示例 Laya ColorMatch —— _244_Laya_ColorMatch · 主界面
![_244_Laya_ColorMatch screen](demos/screenshots/delphi/_244_Laya_ColorMatch_screen.jpg)

Delphi 示例 Laya Illuminance —— _245_Laya_Illuminance · 图表视图
![_245_Laya_Illuminance chart](demos/screenshots/delphi/_245_Laya_Illuminance_chart.jpg)

Delphi 示例 Laya Illuminance —— _245_Laya_Illuminance · 主界面
![_245_Laya_Illuminance screen](demos/screenshots/delphi/_245_Laya_Illuminance_screen.jpg)

Delphi 示例 Laya Tolstack —— _246_Laya_Tolstack · 图表视图
![_246_Laya_Tolstack chart](demos/screenshots/delphi/_246_Laya_Tolstack_chart.jpg)

Delphi 示例 Laya Tolstack —— _246_Laya_Tolstack · 主界面
![_246_Laya_Tolstack screen](demos/screenshots/delphi/_246_Laya_Tolstack_screen.jpg)

Delphi 示例 Laya SpcDrift —— _247_Laya_SpcDrift · 图表视图
![_247_Laya_SpcDrift chart](demos/screenshots/delphi/_247_Laya_SpcDrift_chart.jpg)

Delphi 示例 Laya SpcDrift —— _247_Laya_SpcDrift · 主界面
![_247_Laya_SpcDrift screen](demos/screenshots/delphi/_247_Laya_SpcDrift_screen.jpg)

Delphi 示例 Laya Rigging —— _248_Laya_Rigging · 图表视图
![_248_Laya_Rigging chart](demos/screenshots/delphi/_248_Laya_Rigging_chart.jpg)

Delphi 示例 Laya Rigging —— _248_Laya_Rigging · 主界面
![_248_Laya_Rigging screen](demos/screenshots/delphi/_248_Laya_Rigging_screen.jpg)

. — 排班：这周谁上夜班 —— _249_Laya_Roster · 图表视图
![_249_Laya_Roster chart](demos/screenshots/delphi/_249_Laya_Roster_chart.jpg)

. — 排班：这周谁上夜班 —— _249_Laya_Roster · 主界面
![_249_Laya_Roster screen](demos/screenshots/delphi/_249_Laya_Roster_screen.jpg)

Delphi 示例 Laya Parking —— _250_Laya_Parking · 图表视图
![_250_Laya_Parking chart](demos/screenshots/delphi/_250_Laya_Parking_chart.jpg)

Delphi 示例 Laya Parking —— _250_Laya_Parking · 主界面
![_250_Laya_Parking screen](demos/screenshots/delphi/_250_Laya_Parking_screen.jpg)

. 第 251 台：加装电梯 · 六层十二户怎么摊 —— _251_Laya_Lift · 图表视图
![_251_Laya_Lift chart](demos/screenshots/delphi/_251_Laya_Lift_chart.jpg)

. 第 251 台：加装电梯 · 六层十二户怎么摊 —— _251_Laya_Lift · 主界面
![_251_Laya_Lift screen](demos/screenshots/delphi/_251_Laya_Lift_screen.jpg)

. 第 252 台：公交运行图 · 一条线几辆车才不吊门 —— _252_Laya_Bus · 图表视图
![_252_Laya_Bus chart](demos/screenshots/delphi/_252_Laya_Bus_chart.jpg)

. 第 252 台：公交运行图 · 一条线几辆车才不吊门 —— _252_Laya_Bus · 主界面
![_252_Laya_Bus screen](demos/screenshots/delphi/_252_Laya_Bus_screen.jpg)

. 第 253 台：小区公共收益 · 69 万广告费哪去了 —— _253_Laya_PublicFund · 图表视图
![_253_Laya_PublicFund chart](demos/screenshots/delphi/_253_Laya_PublicFund_chart.jpg)

. 第 253 台：小区公共收益 · 69 万广告费哪去了 —— _253_Laya_PublicFund · 主界面
![_253_Laya_PublicFund screen](demos/screenshots/delphi/_253_Laya_PublicFund_screen.jpg)

. —— 食堂错峰：2400 人 20 个窗口怎么排 —— _254_Laya_Canteen · 图表视图
![_254_Laya_Canteen chart](demos/screenshots/delphi/_254_Laya_Canteen_chart.jpg)

. —— 食堂错峰：2400 人 20 个窗口怎么排 —— _254_Laya_Canteen · 主界面
![_254_Laya_Canteen screen](demos/screenshots/delphi/_254_Laya_Canteen_screen.jpg)

. —— 快递驿站爆仓：260 个格口怎么装 468 件 —— _255_Laya_Parcel · 图表视图
![_255_Laya_Parcel chart](demos/screenshots/delphi/_255_Laya_Parcel_chart.jpg)

. —— 快递驿站爆仓：260 个格口怎么装 468 件 —— _255_Laya_Parcel · 主界面
![_255_Laya_Parcel screen](demos/screenshots/delphi/_255_Laya_Parcel_screen.jpg)

· 一份 28 元的盖饭（，TLayaRiceBowlForm） —— _256_Laya_RiceBowl · 图表视图
![_256_Laya_RiceBowl chart](demos/screenshots/delphi/_256_Laya_RiceBowl_chart.jpg)

· 一份 28 元的盖饭（，TLayaRiceBowlForm） —— _256_Laya_RiceBowl · 主界面
![_256_Laya_RiceBowl screen](demos/screenshots/delphi/_256_Laya_RiceBowl_screen.jpg)

· 十家供货商谁在缺斤（，TLayaScaleForm） —— _257_Laya_Scale · 图表视图
![_257_Laya_Scale chart](demos/screenshots/delphi/_257_Laya_Scale_chart.jpg)

· 十家供货商谁在缺斤（，TLayaScaleForm） —— _257_Laya_Scale · 主界面
![_257_Laya_Scale screen](demos/screenshots/delphi/_257_Laya_Scale_screen.jpg)

· 120 平米超市货架该给谁（，TLayaShelfForm） —— _258_Laya_Shelf · 图表视图
![_258_Laya_Shelf chart](demos/screenshots/delphi/_258_Laya_Shelf_chart.jpg)

· 120 平米超市货架该给谁（，TLayaShelfForm） —— _258_Laya_Shelf · 主界面
![_258_Laya_Shelf screen](demos/screenshots/delphi/_258_Laya_Shelf_screen.jpg)

Delphi 示例 Laya Charger —— _259_Laya_Charger · 图表视图
![_259_Laya_Charger chart](demos/screenshots/delphi/_259_Laya_Charger_chart.jpg)

Delphi 示例 Laya Charger —— _259_Laya_Charger · 主界面
![_259_Laya_Charger screen](demos/screenshots/delphi/_259_Laya_Charger_screen.jpg)

Delphi 示例 Laya Hiring —— _260_Laya_Hiring · 图表视图
![_260_Laya_Hiring chart](demos/screenshots/delphi/_260_Laya_Hiring_chart.jpg)

Delphi 示例 Laya Hiring —— _260_Laya_Hiring · 主界面
![_260_Laya_Hiring screen](demos/screenshots/delphi/_260_Laya_Hiring_screen.jpg)

Delphi 示例 Laya Bun —— _261_Laya_Bun · 图表视图
![_261_Laya_Bun chart](demos/screenshots/delphi/_261_Laya_Bun_chart.jpg)

Delphi 示例 Laya Bun —— _261_Laya_Bun · 主界面
![_261_Laya_Bun screen](demos/screenshots/delphi/_261_Laya_Bun_screen.jpg)

Delphi 示例 Laya ColdStore —— _262_Laya_ColdStore · 图表视图
![_262_Laya_ColdStore chart](demos/screenshots/delphi/_262_Laya_ColdStore_chart.jpg)

Delphi 示例 Laya ColdStore —— _262_Laya_ColdStore · 主界面
![_262_Laya_ColdStore screen](demos/screenshots/delphi/_262_Laya_ColdStore_screen.jpg)

Delphi 示例 Laya Parcel —— _263_Laya_Parcel · 图表视图
![_263_Laya_Parcel chart](demos/screenshots/delphi/_263_Laya_Parcel_chart.jpg)

Delphi 示例 Laya Parcel —— _263_Laya_Parcel · 主界面
![_263_Laya_Parcel screen](demos/screenshots/delphi/_263_Laya_Parcel_screen.jpg)

Delphi 示例 Laya Aging —— _264_Laya_Aging · 图表视图
![_264_Laya_Aging chart](demos/screenshots/delphi/_264_Laya_Aging_chart.jpg)

Delphi 示例 Laya Aging —— _264_Laya_Aging · 主界面
![_264_Laya_Aging screen](demos/screenshots/delphi/_264_Laya_Aging_screen.jpg)

Delphi 示例 Laya Villa —— _265_Laya_Villa · 图表视图
![_265_Laya_Villa chart](demos/screenshots/delphi/_265_Laya_Villa_chart.jpg)

Delphi 示例 Laya Villa —— _265_Laya_Villa · 主界面
![_265_Laya_Villa screen](demos/screenshots/delphi/_265_Laya_Villa_screen.jpg)

Delphi 示例 Laya Return —— _266_Laya_Return · 图表视图
![_266_Laya_Return chart](demos/screenshots/delphi/_266_Laya_Return_chart.jpg)

Delphi 示例 Laya Return —— _266_Laya_Return · 主界面
![_266_Laya_Return screen](demos/screenshots/delphi/_266_Laya_Return_screen.jpg)

Delphi 示例 Laya Sku —— _267_Laya_Sku · 图表视图
![_267_Laya_Sku chart](demos/screenshots/delphi/_267_Laya_Sku_chart.jpg)

Delphi 示例 Laya Sku —— _267_Laya_Sku · 主界面
![_267_Laya_Sku screen](demos/screenshots/delphi/_267_Laya_Sku_screen.jpg)

Delphi 示例 Laya Machinery —— _268_Laya_Machinery · 图表视图
![_268_Laya_Machinery chart](demos/screenshots/delphi/_268_Laya_Machinery_chart.jpg)

Delphi 示例 Laya Machinery —— _268_Laya_Machinery · 主界面
![_268_Laya_Machinery screen](demos/screenshots/delphi/_268_Laya_Machinery_screen.jpg)

Delphi 示例 Laya Oven —— _269_Laya_Oven · 图表视图
![_269_Laya_Oven chart](demos/screenshots/delphi/_269_Laya_Oven_chart.jpg)

Delphi 示例 Laya Oven —— _269_Laya_Oven · 主界面
![_269_Laya_Oven screen](demos/screenshots/delphi/_269_Laya_Oven_screen.jpg)

Delphi 示例 Laya Transfer —— _270_Laya_Transfer · 图表视图
![_270_Laya_Transfer chart](demos/screenshots/delphi/_270_Laya_Transfer_chart.jpg)

Delphi 示例 Laya Transfer —— _270_Laya_Transfer · 主界面
![_270_Laya_Transfer screen](demos/screenshots/delphi/_270_Laya_Transfer_screen.jpg)

Delphi 示例 Laya Radar —— _271_Laya_Radar · 图表视图
![_271_Laya_Radar chart](demos/screenshots/delphi/_271_Laya_Radar_chart.jpg)

Delphi 示例 Laya Radar —— _271_Laya_Radar · 主界面
![_271_Laya_Radar screen](demos/screenshots/delphi/_271_Laya_Radar_screen.jpg)

Delphi 示例 Laya UsedCar —— _272_Laya_UsedCar · 图表视图
![_272_Laya_UsedCar chart](demos/screenshots/delphi/_272_Laya_UsedCar_chart.jpg)

Delphi 示例 Laya UsedCar —— _272_Laya_UsedCar · 主界面
![_272_Laya_UsedCar screen](demos/screenshots/delphi/_272_Laya_UsedCar_screen.jpg)

Delphi 示例 Laya CashFan —— _273_Laya_CashFan · 图表视图
![_273_Laya_CashFan chart](demos/screenshots/delphi/_273_Laya_CashFan_chart.jpg)

Delphi 示例 Laya CashFan —— _273_Laya_CashFan · 主界面
![_273_Laya_CashFan screen](demos/screenshots/delphi/_273_Laya_CashFan_screen.jpg)

Delphi 示例 Laya Fulfill —— _274_Laya_Fulfill · 图表视图
![_274_Laya_Fulfill chart](demos/screenshots/delphi/_274_Laya_Fulfill_chart.jpg)

Delphi 示例 Laya Fulfill —— _274_Laya_Fulfill · 主界面
![_274_Laya_Fulfill screen](demos/screenshots/delphi/_274_Laya_Fulfill_screen.jpg)

Delphi 示例 Laya SupplyNet —— _275_Laya_SupplyNet · 图表视图
![_275_Laya_SupplyNet chart](demos/screenshots/delphi/_275_Laya_SupplyNet_chart.jpg)

Delphi 示例 Laya SupplyNet —— _275_Laya_SupplyNet · 主界面
![_275_Laya_SupplyNet screen](demos/screenshots/delphi/_275_Laya_SupplyNet_screen.jpg)

Delphi 示例 Laya StoreSlope —— _276_Laya_StoreSlope · 图表视图
![_276_Laya_StoreSlope chart](demos/screenshots/delphi/_276_Laya_StoreSlope_chart.jpg)

Delphi 示例 Laya StoreSlope —— _276_Laya_StoreSlope · 主界面
![_276_Laya_StoreSlope screen](demos/screenshots/delphi/_276_Laya_StoreSlope_screen.jpg)

Delphi 示例 Laya TernaryMix —— _277_Laya_TernaryMix · 图表视图
![_277_Laya_TernaryMix chart](demos/screenshots/delphi/_277_Laya_TernaryMix_chart.jpg)

Delphi 示例 Laya TernaryMix —— _277_Laya_TernaryMix · 主界面
![_277_Laya_TernaryMix screen](demos/screenshots/delphi/_277_Laya_TernaryMix_screen.jpg)

Delphi 示例 Laya Fishbone —— _278_Laya_Fishbone · 图表视图
![_278_Laya_Fishbone chart](demos/screenshots/delphi/_278_Laya_Fishbone_chart.jpg)

Delphi 示例 Laya Fishbone —— _278_Laya_Fishbone · 主界面
![_278_Laya_Fishbone screen](demos/screenshots/delphi/_278_Laya_Fishbone_screen.jpg)

Delphi 示例 Laya EarnedValue —— _279_Laya_EarnedValue · 图表视图
![_279_Laya_EarnedValue chart](demos/screenshots/delphi/_279_Laya_EarnedValue_chart.jpg)

Delphi 示例 Laya EarnedValue —— _279_Laya_EarnedValue · 主界面
![_279_Laya_EarnedValue screen](demos/screenshots/delphi/_279_Laya_EarnedValue_screen.jpg)

售后什么故障都备货，钱全压在死库存上 —— _280_Laya_Pareto · 图表视图
![_280_Laya_Pareto chart](demos/screenshots/delphi/_280_Laya_Pareto_chart.jpg)

售后什么故障都备货，钱全压在死库存上 —— _280_Laya_Pareto · 主界面
![_280_Laya_Pareto screen](demos/screenshots/delphi/_280_Laya_Pareto_screen.jpg)

水泥包装每袋多装 280 克，一年白送 426 万 —— _281_Laya_Capability · 图表视图
![_281_Laya_Capability chart](demos/screenshots/delphi/_281_Laya_Capability_chart.jpg)

水泥包装每袋多装 280 克，一年白送 426 万 —— _281_Laya_Capability · 主界面
![_281_Laya_Capability screen](demos/screenshots/delphi/_281_Laya_Capability_screen.jpg)

反欺诈模型 AUC 0.86，阈值定错白赔 175 万 —— _282_Laya_RocCurve · 图表视图
![_282_Laya_RocCurve chart](demos/screenshots/delphi/_282_Laya_RocCurve_chart.jpg)

反欺诈模型 AUC 0.86，阈值定错白赔 175 万 —— _282_Laya_RocCurve · 主界面
![_282_Laya_RocCurve screen](demos/screenshots/delphi/_282_Laya_RocCurve_screen.jpg)

12 家门店人效不达标，其实是工时记错了 —— _283_Laya_Bullet · 图表视图
![_283_Laya_Bullet chart](demos/screenshots/delphi/_283_Laya_Bullet_chart.jpg)

12 家门店人效不达标，其实是工时记错了 —— _283_Laya_Bullet · 主界面
![_283_Laya_Bullet screen](demos/screenshots/delphi/_283_Laya_Bullet_screen.jpg)

8 条产线能耗有升有降，节能奖该发给谁 —— _284_Laya_Dumbbell · 图表视图
![_284_Laya_Dumbbell chart](demos/screenshots/delphi/_284_Laya_Dumbbell_chart.jpg)

8 条产线能耗有升有降，节能奖该发给谁 —— _284_Laya_Dumbbell · 主界面
![_284_Laya_Dumbbell screen](demos/screenshots/delphi/_284_Laya_Dumbbell_screen.jpg)

镀槽浓度慢慢漂，单点图看不见，CUSUM 早 34 小时报警 —— _285_Laya_Cusum · 图表视图
![_285_Laya_Cusum chart](demos/screenshots/delphi/_285_Laya_Cusum_chart.jpg)

镀槽浓度慢慢漂，单点图看不见，CUSUM 早 34 小时报警 —— _285_Laya_Cusum · 主界面
![_285_Laya_Cusum screen](demos/screenshots/delphi/_285_Laya_Cusum_screen.jpg)

Delphi 示例 Laya Beeswarm —— _286_Laya_Beeswarm · 图表视图
![_286_Laya_Beeswarm chart](demos/screenshots/delphi/_286_Laya_Beeswarm_chart.jpg)

Delphi 示例 Laya Beeswarm —— _286_Laya_Beeswarm · 主界面
![_286_Laya_Beeswarm screen](demos/screenshots/delphi/_286_Laya_Beeswarm_screen.jpg)

Delphi 示例 Laya QQPlot —— _287_Laya_QQPlot · 图表视图
![_287_Laya_QQPlot chart](demos/screenshots/delphi/_287_Laya_QQPlot_chart.jpg)

Delphi 示例 Laya QQPlot —— _287_Laya_QQPlot · 主界面
![_287_Laya_QQPlot screen](demos/screenshots/delphi/_287_Laya_QQPlot_screen.jpg)

Delphi 示例 Laya ValueStream —— _288_Laya_ValueStream · 图表视图
![_288_Laya_ValueStream chart](demos/screenshots/delphi/_288_Laya_ValueStream_chart.jpg)

Delphi 示例 Laya ValueStream —— _288_Laya_ValueStream · 主界面
![_288_Laya_ValueStream screen](demos/screenshots/delphi/_288_Laya_ValueStream_screen.jpg)

Delphi 示例 Laya Sankey —— _289_Laya_Sankey · 图表视图
![_289_Laya_Sankey chart](demos/screenshots/delphi/_289_Laya_Sankey_chart.jpg)

Delphi 示例 Laya Sankey —— _289_Laya_Sankey · 主界面
![_289_Laya_Sankey screen](demos/screenshots/delphi/_289_Laya_Sankey_screen.jpg)

Delphi 示例 Laya DefectNet —— _290_Laya_DefectNet · 图表视图
![_290_Laya_DefectNet chart](demos/screenshots/delphi/_290_Laya_DefectNet_chart.jpg)

Delphi 示例 Laya DefectNet —— _290_Laya_DefectNet · 主界面
![_290_Laya_DefectNet screen](demos/screenshots/delphi/_290_Laya_DefectNet_screen.jpg)

Delphi 示例 Laya ClusterMap —— _291_Laya_ClusterMap · 图表视图
![_291_Laya_ClusterMap chart](demos/screenshots/delphi/_291_Laya_ClusterMap_chart.jpg)

Delphi 示例 Laya ClusterMap —— _291_Laya_ClusterMap · 主界面
![_291_Laya_ClusterMap screen](demos/screenshots/delphi/_291_Laya_ClusterMap_screen.jpg)

Delphi 示例 Laya Violin —— _292_Laya_Violin · 图表视图
![_292_Laya_Violin chart](demos/screenshots/delphi/_292_Laya_Violin_chart.jpg)

Delphi 示例 Laya Violin —— _292_Laya_Violin · 主界面
![_292_Laya_Violin screen](demos/screenshots/delphi/_292_Laya_Violin_screen.jpg)

Delphi 示例 Laya Euler —— _293_Laya_Euler · 图表视图
![_293_Laya_Euler chart](demos/screenshots/delphi/_293_Laya_Euler_chart.jpg)

Delphi 示例 Laya Euler —— _293_Laya_Euler · 主界面
![_293_Laya_Euler screen](demos/screenshots/delphi/_293_Laya_Euler_screen.jpg)

Delphi 示例 Laya FanChart —— _294_Laya_FanChart · 图表视图
![_294_Laya_FanChart chart](demos/screenshots/delphi/_294_Laya_FanChart_chart.jpg)

Delphi 示例 Laya FanChart —— _294_Laya_FanChart · 主界面
![_294_Laya_FanChart screen](demos/screenshots/delphi/_294_Laya_FanChart_screen.jpg)

Delphi 示例 Laya ParCoord —— _295_Laya_ParCoord · 图表视图
![_295_Laya_ParCoord chart](demos/screenshots/delphi/_295_Laya_ParCoord_chart.jpg)

Delphi 示例 Laya ParCoord —— _295_Laya_ParCoord · 主界面
![_295_Laya_ParCoord screen](demos/screenshots/delphi/_295_Laya_ParCoord_screen.jpg)

Delphi 示例 Laya TreeMap —— _296_Laya_TreeMap · 图表视图
![_296_Laya_TreeMap chart](demos/screenshots/delphi/_296_Laya_TreeMap_chart.jpg)

Delphi 示例 Laya TreeMap —— _296_Laya_TreeMap · 主界面
![_296_Laya_TreeMap screen](demos/screenshots/delphi/_296_Laya_TreeMap_screen.jpg)

Delphi 示例 Laya AcfDiag —— _297_Laya_AcfDiag · 图表视图
![_297_Laya_AcfDiag chart](demos/screenshots/delphi/_297_Laya_AcfDiag_chart.jpg)

Delphi 示例 Laya AcfDiag —— _297_Laya_AcfDiag · 主界面
![_297_Laya_AcfDiag screen](demos/screenshots/delphi/_297_Laya_AcfDiag_screen.jpg)

Delphi 示例 Laya Waterfall —— _298_Laya_Waterfall · 图表视图
![_298_Laya_Waterfall chart](demos/screenshots/delphi/_298_Laya_Waterfall_chart.jpg)

Delphi 示例 Laya Waterfall —— _298_Laya_Waterfall · 主界面
![_298_Laya_Waterfall screen](demos/screenshots/delphi/_298_Laya_Waterfall_screen.jpg)

Delphi 示例 Laya Calendar —— _299_Laya_Calendar · 图表视图
![_299_Laya_Calendar chart](demos/screenshots/delphi/_299_Laya_Calendar_chart.jpg)

Delphi 示例 Laya Calendar —— _299_Laya_Calendar · 主界面
![_299_Laya_Calendar screen](demos/screenshots/delphi/_299_Laya_Calendar_screen.jpg)

Delphi 示例 Laya Survival —— _300_Laya_Survival · 图表视图
![_300_Laya_Survival chart](demos/screenshots/delphi/_300_Laya_Survival_chart.jpg)

Delphi 示例 Laya Survival —— _300_Laya_Survival · 主界面
![_300_Laya_Survival screen](demos/screenshots/delphi/_300_Laya_Survival_screen.jpg)

### Lazarus LCL 套件（435 张）

一封工单进来先要判归属、是否紧急、客户情绪与流失风险 —— 一个引擎出四路信号，省掉人工先分类再派单。 —— _176_Laya_Triage_LCL · 窄屏布局
![_176_Laya_Triage_LCL narrow](demos/screenshots/lazarus/_176_Laya_Triage_LCL_narrow.jpg)

一封工单进来先要判归属、是否紧急、客户情绪与流失风险 —— 一个引擎出四路信号，省掉人工先分类再派单。 —— _176_Laya_Triage_LCL · 主界面
![_176_Laya_Triage_LCL screen](demos/screenshots/lazarus/_176_Laya_Triage_LCL_screen.jpg)

一封工单进来先要判归属、是否紧急、客户情绪与流失风险 —— 一个引擎出四路信号，省掉人工先分类再派单。 —— _176_Laya_Triage_LCL · 宽屏布局
![_176_Laya_Triage_LCL wide](demos/screenshots/lazarus/_176_Laya_Triage_LCL_wide.jpg)

一条帖子要同时判有没有毒、是不是垃圾、严重到什么程度 —— 三个答案加严重度，给出可复核的处置依据。 —— _177_Laya_Moderation_LCL · 窄屏布局
![_177_Laya_Moderation_LCL narrow](demos/screenshots/lazarus/_177_Laya_Moderation_LCL_narrow.jpg)

一条帖子要同时判有没有毒、是不是垃圾、严重到什么程度 —— 三个答案加严重度，给出可复核的处置依据。 —— _177_Laya_Moderation_LCL · 主界面
![_177_Laya_Moderation_LCL screen](demos/screenshots/lazarus/_177_Laya_Moderation_LCL_screen.jpg)

一条帖子要同时判有没有毒、是不是垃圾、严重到什么程度 —— 三个答案加严重度，给出可复核的处置依据。 —— _177_Laya_Moderation_LCL · 宽屏布局
![_177_Laya_Moderation_LCL wide](demos/screenshots/lazarus/_177_Laya_Moderation_LCL_wide.jpg)

一整队工单要一次分完，逐条留结论与置信度，低置信度的先挑出来人工看 —— 批量不是把单条跑十二遍。 —— _178_Laya_Batch_LCL · 窄屏布局
![_178_Laya_Batch_LCL narrow](demos/screenshots/lazarus/_178_Laya_Batch_LCL_narrow.jpg)

一整队工单要一次分完，逐条留结论与置信度，低置信度的先挑出来人工看 —— 批量不是把单条跑十二遍。 —— _178_Laya_Batch_LCL · 主界面
![_178_Laya_Batch_LCL screen](demos/screenshots/lazarus/_178_Laya_Batch_LCL_screen.jpg)

一整队工单要一次分完，逐条留结论与置信度，低置信度的先挑出来人工看 —— 批量不是把单条跑十二遍。 —— _178_Laya_Batch_LCL · 宽屏布局
![_178_Laya_Batch_LCL wide](demos/screenshots/lazarus/_178_Laya_Batch_LCL_wide.jpg)

先确认 laya 服务活着、模型与工具路由对不对，再去接业务 —— 健康检查加一次真实路由试调用。 —— _179_Laya_Health_LCL · 窄屏布局
![_179_Laya_Health_LCL narrow](demos/screenshots/lazarus/_179_Laya_Health_LCL_narrow.jpg)

先确认 laya 服务活着、模型与工具路由对不对，再去接业务 —— 健康检查加一次真实路由试调用。 —— _179_Laya_Health_LCL · 主界面
![_179_Laya_Health_LCL screen](demos/screenshots/lazarus/_179_Laya_Health_LCL_screen.jpg)

先确认 laya 服务活着、模型与工具路由对不对，再去接业务 —— 健康检查加一次真实路由试调用。 —— _179_Laya_Health_LCL · 宽屏布局
![_179_Laya_Health_LCL wide](demos/screenshots/lazarus/_179_Laya_Health_LCL_wide.jpg)

12345 热线的工单要落到 7 个归口部门之一，同时判紧急度与情绪激烈度，低置信度自动转人工。 —— _180_Laya_Gov_Dispatch_LCL · 窄屏布局
![_180_Laya_Gov_Dispatch_LCL narrow](demos/screenshots/lazarus/_180_Laya_Gov_Dispatch_LCL_narrow.jpg)

12345 热线的工单要落到 7 个归口部门之一，同时判紧急度与情绪激烈度，低置信度自动转人工。 —— _180_Laya_Gov_Dispatch_LCL · 主界面
![_180_Laya_Gov_Dispatch_LCL screen](demos/screenshots/lazarus/_180_Laya_Gov_Dispatch_LCL_screen.jpg)

12345 热线的工单要落到 7 个归口部门之一，同时判紧急度与情绪激烈度，低置信度自动转人工。 —— _180_Laya_Gov_Dispatch_LCL · 宽屏布局
![_180_Laya_Gov_Dispatch_LCL wide](demos/screenshots/lazarus/_180_Laya_Gov_Dispatch_LCL_wide.jpg)

同一个引擎换四套行业口径，看它在制造、医疗、政务、金融各业务下的结论与置信度是否还站得住。 —— _181_Laya_Industry_Suite_LCL · 窄屏布局
![_181_Laya_Industry_Suite_LCL narrow](demos/screenshots/lazarus/_181_Laya_Industry_Suite_LCL_narrow.jpg)

同一个引擎换四套行业口径，看它在制造、医疗、政务、金融各业务下的结论与置信度是否还站得住。 —— _181_Laya_Industry_Suite_LCL · 主界面
![_181_Laya_Industry_Suite_LCL screen](demos/screenshots/lazarus/_181_Laya_Industry_Suite_LCL_screen.jpg)

同一个引擎换四套行业口径，看它在制造、医疗、政务、金融各业务下的结论与置信度是否还站得住。 —— _181_Laya_Industry_Suite_LCL · 宽屏布局
![_181_Laya_Industry_Suite_LCL wide](demos/screenshots/lazarus/_181_Laya_Industry_Suite_LCL_wide.jpg)

一封邮件要判归哪个部门、是不是垃圾或钓鱼、有多急、要不要回复 —— 分诊错了就是漏单或误伤。 —— _182_Laya_Email_LCL · 窄屏布局
![_182_Laya_Email_LCL narrow](demos/screenshots/lazarus/_182_Laya_Email_LCL_narrow.jpg)

一封邮件要判归哪个部门、是不是垃圾或钓鱼、有多急、要不要回复 —— 分诊错了就是漏单或误伤。 —— _182_Laya_Email_LCL · 主界面
![_182_Laya_Email_LCL screen](demos/screenshots/lazarus/_182_Laya_Email_LCL_screen.jpg)

一封邮件要判归哪个部门、是不是垃圾或钓鱼、有多急、要不要回复 —— 分诊错了就是漏单或误伤。 —— _182_Laya_Email_LCL · 宽屏布局
![_182_Laya_Email_LCL wide](demos/screenshots/lazarus/_182_Laya_Email_LCL_wide.jpg)

客服消息要判情绪倾向、是否要求转人工、流失风险 —— 决定这条要不要升级给主管。 —— _183_Laya_Sentiment_LCL · 窄屏布局
![_183_Laya_Sentiment_LCL narrow](demos/screenshots/lazarus/_183_Laya_Sentiment_LCL_narrow.jpg)

客服消息要判情绪倾向、是否要求转人工、流失风险 —— 决定这条要不要升级给主管。 —— _183_Laya_Sentiment_LCL · 主界面
![_183_Laya_Sentiment_LCL screen](demos/screenshots/lazarus/_183_Laya_Sentiment_LCL_screen.jpg)

客服消息要判情绪倾向、是否要求转人工、流失风险 —— 决定这条要不要升级给主管。 —— _183_Laya_Sentiment_LCL · 宽屏布局
![_183_Laya_Sentiment_LCL wide](demos/screenshots/lazarus/_183_Laya_Sentiment_LCL_wide.jpg)

把 laya 给出的愤怒概率与真实命中率逐档对比 —— 它说 80% 的时候，是否真的 80% 准；给出 ECE / Brier / LogLoss。 —— _184_Laya_Calibration_LCL · 窄屏布局
![_184_Laya_Calibration_LCL narrow](demos/screenshots/lazarus/_184_Laya_Calibration_LCL_narrow.jpg)

把 laya 给出的愤怒概率与真实命中率逐档对比 —— 它说 80% 的时候，是否真的 80% 准；给出 ECE / Brier / LogLoss。 —— _184_Laya_Calibration_LCL · 主界面
![_184_Laya_Calibration_LCL screen](demos/screenshots/lazarus/_184_Laya_Calibration_LCL_screen.jpg)

把 laya 给出的愤怒概率与真实命中率逐档对比 —— 它说 80% 的时候，是否真的 80% 准；给出 ECE / Brier / LogLoss。 —— _184_Laya_Calibration_LCL · 宽屏布局
![_184_Laya_Calibration_LCL wide](demos/screenshots/lazarus/_184_Laya_Calibration_LCL_wide.jpg)

不看总分，看错在哪 —— 每类精确率/召回率/F1、macro-F1，以及模型反复搞混的那一对类别。 —— _185_Laya_Confusion_LCL · 窄屏布局
![_185_Laya_Confusion_LCL narrow](demos/screenshots/lazarus/_185_Laya_Confusion_LCL_narrow.jpg)

不看总分，看错在哪 —— 每类精确率/召回率/F1、macro-F1，以及模型反复搞混的那一对类别。 —— _185_Laya_Confusion_LCL · 主界面
![_185_Laya_Confusion_LCL screen](demos/screenshots/lazarus/_185_Laya_Confusion_LCL_screen.jpg)

不看总分，看错在哪 —— 每类精确率/召回率/F1、macro-F1，以及模型反复搞混的那一对类别。 —— _185_Laya_Confusion_LCL · 宽屏布局
![_185_Laya_Confusion_LCL wide](demos/screenshots/lazarus/_185_Laya_Confusion_LCL_wide.jpg)

0.50 只是一个默认切点。低切点多抓风险、误伤平静；高切点更干净、漏掉正例，这里把代价画出来。 —— _186_Laya_Threshold_LCL · 窄屏布局
![_186_Laya_Threshold_LCL narrow](demos/screenshots/lazarus/_186_Laya_Threshold_LCL_narrow.jpg)

0.50 只是一个默认切点。低切点多抓风险、误伤平静；高切点更干净、漏掉正例，这里把代价画出来。 —— _186_Laya_Threshold_LCL · 主界面
![_186_Laya_Threshold_LCL screen](demos/screenshots/lazarus/_186_Laya_Threshold_LCL_screen.jpg)

0.50 只是一个默认切点。低切点多抓风险、误伤平静；高切点更干净、漏掉正例，这里把代价画出来。 —— _186_Laya_Threshold_LCL · 宽屏布局
![_186_Laya_Threshold_LCL wide](demos/screenshots/lazarus/_186_Laya_Threshold_LCL_wide.jpg)

score 题型返回的不是一个数，而是三级分布加一个期望值。这里同时给出分布式、硬决策、期望误差和排序相关。 —— _187_Laya_Ordinal_LCL · 窄屏布局
![_187_Laya_Ordinal_LCL narrow](demos/screenshots/lazarus/_187_Laya_Ordinal_LCL_narrow.jpg)

score 题型返回的不是一个数，而是三级分布加一个期望值。这里同时给出分布式、硬决策、期望误差和排序相关。 —— _187_Laya_Ordinal_LCL · 主界面
![_187_Laya_Ordinal_LCL screen](demos/screenshots/lazarus/_187_Laya_Ordinal_LCL_screen.jpg)

score 题型返回的不是一个数，而是三级分布加一个期望值。这里同时给出分布式、硬决策、期望误差和排序相关。 —— _187_Laya_Ordinal_LCL · 宽屏布局
![_187_Laya_Ordinal_LCL wide](demos/screenshots/lazarus/_187_Laya_Ordinal_LCL_wide.jpg)

同一批工单、同一个三选一问题，只换提示视角（客服 / 工程 / 质量）。三次判定当作三个评审人，用 Fleiss κ 扣掉碰巧一致。 —— _188_Laya_PersonaKappa_LCL · 窄屏布局
![_188_Laya_PersonaKappa_LCL narrow](demos/screenshots/lazarus/_188_Laya_PersonaKappa_LCL_narrow.jpg)

同一批工单、同一个三选一问题，只换提示视角（客服 / 工程 / 质量）。三次判定当作三个评审人，用 Fleiss κ 扣掉碰巧一致。 —— _188_Laya_PersonaKappa_LCL · 主界面
![_188_Laya_PersonaKappa_LCL screen](demos/screenshots/lazarus/_188_Laya_PersonaKappa_LCL_screen.jpg)

同一批工单、同一个三选一问题，只换提示视角（客服 / 工程 / 质量）。三次判定当作三个评审人，用 Fleiss κ 扣掉碰巧一致。 —— _188_Laya_PersonaKappa_LCL · 宽屏布局
![_188_Laya_PersonaKappa_LCL wide](demos/screenshots/lazarus/_188_Laya_PersonaKappa_LCL_wide.jpg)

对数转换后做方差分析，给 T/R 几何均值比的 90% 置信区间，按 80.00–125.00% 判定；laya 读方案偏离文字建议 PP 剔除，ITT/PP 并列。 —— _189_Laya_PharmaBE_LCL · 窄屏布局
![_189_Laya_PharmaBE_LCL narrow](demos/screenshots/lazarus/_189_Laya_PharmaBE_LCL_narrow.jpg)

对数转换后做方差分析，给 T/R 几何均值比的 90% 置信区间，按 80.00–125.00% 判定；laya 读方案偏离文字建议 PP 剔除，ITT/PP 并列。 —— _189_Laya_PharmaBE_LCL · 主界面
![_189_Laya_PharmaBE_LCL screen](demos/screenshots/lazarus/_189_Laya_PharmaBE_LCL_screen.jpg)

对数转换后做方差分析，给 T/R 几何均值比的 90% 置信区间，按 80.00–125.00% 判定；laya 读方案偏离文字建议 PP 剔除，ITT/PP 并列。 —— _189_Laya_PharmaBE_LCL · 宽屏布局
![_189_Laya_PharmaBE_LCL wide](demos/screenshots/lazarus/_189_Laya_PharmaBE_LCL_wide.jpg)

前 20 组建 Xbar-R 控制限，后 10 组做 Western Electric 判异；同时给 Cp/Cpk、Pp/Ppk 与正态性检验。laya 读操作日志提示特殊原因。 —— _190_Laya_SpcCapability_LCL · 窄屏布局
![_190_Laya_SpcCapability_LCL narrow](demos/screenshots/lazarus/_190_Laya_SpcCapability_LCL_narrow.jpg)

前 20 组建 Xbar-R 控制限，后 10 组做 Western Electric 判异；同时给 Cp/Cpk、Pp/Ppk 与正态性检验。laya 读操作日志提示特殊原因。 —— _190_Laya_SpcCapability_LCL · 主界面
![_190_Laya_SpcCapability_LCL screen](demos/screenshots/lazarus/_190_Laya_SpcCapability_LCL_screen.jpg)

前 20 组建 Xbar-R 控制限，后 10 组做 Western Electric 判异；同时给 Cp/Cpk、Pp/Ppk 与正态性检验。laya 读操作日志提示特殊原因。 —— _190_Laya_SpcCapability_LCL · 宽屏布局
![_190_Laya_SpcCapability_LCL wide](demos/screenshots/lazarus/_190_Laya_SpcCapability_LCL_wide.jpg)

两条 KM 曲线、Greenwood 标准误、中位生存与 95%CI、log-rank 与风险比；再按 ECOG 分层看 HR。laya 读护理记录判读 ECOG，与人工录入对照。 —— _191_Laya_Survival_LCL · 窄屏布局
![_191_Laya_Survival_LCL narrow](demos/screenshots/lazarus/_191_Laya_Survival_LCL_narrow.jpg)

两条 KM 曲线、Greenwood 标准误、中位生存与 95%CI、log-rank 与风险比；再按 ECOG 分层看 HR。laya 读护理记录判读 ECOG，与人工录入对照。 —— _191_Laya_Survival_LCL · 主界面
![_191_Laya_Survival_LCL screen](demos/screenshots/lazarus/_191_Laya_Survival_LCL_screen.jpg)

两条 KM 曲线、Greenwood 标准误、中位生存与 95%CI、log-rank 与风险比；再按 ECOG 分层看 HR。laya 读护理记录判读 ECOG，与人工录入对照。 —— _191_Laya_Survival_LCL · 宽屏布局
![_191_Laya_Survival_LCL wide](demos/screenshots/lazarus/_191_Laya_Survival_LCL_wide.jpg)

AUC/Gini/KS、Hosmer-Lemeshow 校准、前后半本账的 PSI、十分位校准表与阈值利润扫描；laya 读客户经理备注判读实质困难，并给出 PD overlay 的敏感性结果。 —— _192_Laya_CreditPD_LCL · 窄屏布局
![_192_Laya_CreditPD_LCL narrow](demos/screenshots/lazarus/_192_Laya_CreditPD_LCL_narrow.jpg)

AUC/Gini/KS、Hosmer-Lemeshow 校准、前后半本账的 PSI、十分位校准表与阈值利润扫描；laya 读客户经理备注判读实质困难，并给出 PD overlay 的敏感性结果。 —— _192_Laya_CreditPD_LCL · 主界面
![_192_Laya_CreditPD_LCL screen](demos/screenshots/lazarus/_192_Laya_CreditPD_LCL_screen.jpg)

AUC/Gini/KS、Hosmer-Lemeshow 校准、前后半本账的 PSI、十分位校准表与阈值利润扫描；laya 读客户经理备注判读实质困难，并给出 PD overlay 的敏感性结果。 —— _192_Laya_CreditPD_LCL · 宽屏布局
![_192_Laya_CreditPD_LCL wide](demos/screenshots/lazarus/_192_Laya_CreditPD_LCL_wide.jpg)

带右删失的 Weibull 极大似然拟合、概率图检验模型是否成立、B1/B10/B50 与每千台累计返修预测；laya 读维修工单判读误用，与人工分类对照。 —— _193_Laya_ReliabilityWeibull_LCL · 窄屏布局
![_193_Laya_ReliabilityWeibull_LCL narrow](demos/screenshots/lazarus/_193_Laya_ReliabilityWeibull_LCL_narrow.jpg)

带右删失的 Weibull 极大似然拟合、概率图检验模型是否成立、B1/B10/B50 与每千台累计返修预测；laya 读维修工单判读误用，与人工分类对照。 —— _193_Laya_ReliabilityWeibull_LCL · 主界面
![_193_Laya_ReliabilityWeibull_LCL screen](demos/screenshots/lazarus/_193_Laya_ReliabilityWeibull_LCL_screen.jpg)

带右删失的 Weibull 极大似然拟合、概率图检验模型是否成立、B1/B10/B50 与每千台累计返修预测；laya 读维修工单判读误用，与人工分类对照。 —— _193_Laya_ReliabilityWeibull_LCL · 宽屏布局
![_193_Laya_ReliabilityWeibull_LCL wide](demos/screenshots/lazarus/_193_Laya_ReliabilityWeibull_LCL_wide.jpg)

给定批量 N、样本 n、接收数 Ac，算 OC 曲线与 AQL/LTPD 两处风险，并给 AOQL；改参数即时重算。laya 只从检验备注里抽件数。 —— _194_Laya_AqlSampling_LCL · 窄屏布局
![_194_Laya_AqlSampling_LCL narrow](demos/screenshots/lazarus/_194_Laya_AqlSampling_LCL_narrow.jpg)

给定批量 N、样本 n、接收数 Ac，算 OC 曲线与 AQL/LTPD 两处风险，并给 AOQL；改参数即时重算。laya 只从检验备注里抽件数。 —— _194_Laya_AqlSampling_LCL · 主界面
![_194_Laya_AqlSampling_LCL screen](demos/screenshots/lazarus/_194_Laya_AqlSampling_LCL_screen.jpg)

给定批量 N、样本 n、接收数 Ac，算 OC 曲线与 AQL/LTPD 两处风险，并给 AOQL；改参数即时重算。laya 只从检验备注里抽件数。 —— _194_Laya_AqlSampling_LCL · 宽屏布局
![_194_Laya_AqlSampling_LCL wide](demos/screenshots/lazarus/_194_Laya_AqlSampling_LCL_wide.jpg)

M/M/c 排队，按 λ、AHT、目标服务水平与达标阈值扫描坐席数，给出最小达标人数、等待时间与每日成本。本例没有模型——Erlang C 是闭式解。 —— _195_Laya_ErlangC_LCL · 窄屏布局
![_195_Laya_ErlangC_LCL narrow](demos/screenshots/lazarus/_195_Laya_ErlangC_LCL_narrow.jpg)

M/M/c 排队，按 λ、AHT、目标服务水平与达标阈值扫描坐席数，给出最小达标人数、等待时间与每日成本。本例没有模型——Erlang C 是闭式解。 —— _195_Laya_ErlangC_LCL · 主界面
![_195_Laya_ErlangC_LCL screen](demos/screenshots/lazarus/_195_Laya_ErlangC_LCL_screen.jpg)

M/M/c 排队，按 λ、AHT、目标服务水平与达标阈值扫描坐席数，给出最小达标人数、等待时间与每日成本。本例没有模型——Erlang C 是闭式解。 —— _195_Laya_ErlangC_LCL · 宽屏布局
![_195_Laya_ErlangC_LCL wide](demos/screenshots/lazarus/_195_Laya_ErlangC_LCL_wide.jpg)

对 log 浓度轴做 4 参数逻辑斯蒂（bottom / top / logEC50 / hill）阻尼高斯-牛顿拟合，给出 SE、95% 区间、R² 与残差；再按台面备注关键字剔除可疑点重拟合。 —— _196_Laya_DoseResponse_LCL · 窄屏布局
![_196_Laya_DoseResponse_LCL narrow](demos/screenshots/lazarus/_196_Laya_DoseResponse_LCL_narrow.jpg)

对 log 浓度轴做 4 参数逻辑斯蒂（bottom / top / logEC50 / hill）阻尼高斯-牛顿拟合，给出 SE、95% 区间、R² 与残差；再按台面备注关键字剔除可疑点重拟合。 —— _196_Laya_DoseResponse_LCL · 主界面
![_196_Laya_DoseResponse_LCL screen](demos/screenshots/lazarus/_196_Laya_DoseResponse_LCL_screen.jpg)

对 log 浓度轴做 4 参数逻辑斯蒂（bottom / top / logEC50 / hill）阻尼高斯-牛顿拟合，给出 SE、95% 区间、R² 与残差；再按台面备注关键字剔除可疑点重拟合。 —— _196_Laya_DoseResponse_LCL · 宽屏布局
![_196_Laya_DoseResponse_LCL wide](demos/screenshots/lazarus/_196_Laya_DoseResponse_LCL_wide.jpg)

三点估算（乐观/最可能/悲观）建网络，三角分布抽样 2 万次，给出 P50/P80/P90、按期概率与每个活动的"落在关键路径上的比例"。 —— _197_Laya_MonteCarloPert_LCL · 窄屏布局
![_197_Laya_MonteCarloPert_LCL narrow](demos/screenshots/lazarus/_197_Laya_MonteCarloPert_LCL_narrow.jpg)

三点估算（乐观/最可能/悲观）建网络，三角分布抽样 2 万次，给出 P50/P80/P90、按期概率与每个活动的"落在关键路径上的比例"。 —— _197_Laya_MonteCarloPert_LCL · 主界面
![_197_Laya_MonteCarloPert_LCL screen](demos/screenshots/lazarus/_197_Laya_MonteCarloPert_LCL_screen.jpg)

三点估算（乐观/最可能/悲观）建网络，三角分布抽样 2 万次，给出 P50/P80/P90、按期概率与每个活动的"落在关键路径上的比例"。 —— _197_Laya_MonteCarloPert_LCL · 宽屏布局
![_197_Laya_MonteCarloPert_LCL wide](demos/screenshots/lazarus/_197_Laya_MonteCarloPert_LCL_wide.jpg)

30 张待处理案件逐条判【查勘 / 直赔 / 转专家】，每判一次就记错放金额、白跑趟数与查勘工时；右下两条曲线对比"按综合分排序"与"纯按金额排序"的漏放。 —— _198_Laya_ClaimTriage_LCL · 窄屏布局
![_198_Laya_ClaimTriage_LCL narrow](demos/screenshots/lazarus/_198_Laya_ClaimTriage_LCL_narrow.jpg)

30 张待处理案件逐条判【查勘 / 直赔 / 转专家】，每判一次就记错放金额、白跑趟数与查勘工时；右下两条曲线对比"按综合分排序"与"纯按金额排序"的漏放。 —— _198_Laya_ClaimTriage_LCL · 主界面
![_198_Laya_ClaimTriage_LCL screen](demos/screenshots/lazarus/_198_Laya_ClaimTriage_LCL_screen.jpg)

30 张待处理案件逐条判【查勘 / 直赔 / 转专家】，每判一次就记错放金额、白跑趟数与查勘工时；右下两条曲线对比"按综合分排序"与"纯按金额排序"的漏放。 —— _198_Laya_ClaimTriage_LCL · 宽屏布局
![_198_Laya_ClaimTriage_LCL wide](demos/screenshots/lazarus/_198_Laya_ClaimTriage_LCL_wide.jpg)

每 150 ms 推一片厚度数据，X 图 / EWMA / 双侧 CUSUM 三条监控同时跑；限由前 20 片钉死，谁先越界谁报警，报警后可按【调机】记录一次干预。 —— _199_Laya_StreamSpc_LCL · 窄屏布局
![_199_Laya_StreamSpc_LCL narrow](demos/screenshots/lazarus/_199_Laya_StreamSpc_LCL_narrow.jpg)

每 150 ms 推一片厚度数据，X 图 / EWMA / 双侧 CUSUM 三条监控同时跑；限由前 20 片钉死，谁先越界谁报警，报警后可按【调机】记录一次干预。 —— _199_Laya_StreamSpc_LCL · 主界面
![_199_Laya_StreamSpc_LCL screen](demos/screenshots/lazarus/_199_Laya_StreamSpc_LCL_screen.jpg)

每 150 ms 推一片厚度数据，X 图 / EWMA / 双侧 CUSUM 三条监控同时跑；限由前 20 片钉死，谁先越界谁报警，报警后可按【调机】记录一次干预。 —— _199_Laya_StreamSpc_LCL · 宽屏布局
![_199_Laya_StreamSpc_LCL wide](demos/screenshots/lazarus/_199_Laya_StreamSpc_LCL_wide.jpg)

40 对分样用两法各测一次，同时回答"差多远"（偏倚 + 一致性限 + 回归 CI）和"报告会不会改"（分级迁移矩阵 + 加权 kappa）；验收规则三条硬指标，任一不过就不能替换。 —— _200_Laya_MethodAgree_LCL · 窄屏布局
![_200_Laya_MethodAgree_LCL narrow](demos/screenshots/lazarus/_200_Laya_MethodAgree_LCL_narrow.jpg)

40 对分样用两法各测一次，同时回答"差多远"（偏倚 + 一致性限 + 回归 CI）和"报告会不会改"（分级迁移矩阵 + 加权 kappa）；验收规则三条硬指标，任一不过就不能替换。 —— _200_Laya_MethodAgree_LCL · 主界面
![_200_Laya_MethodAgree_LCL screen](demos/screenshots/lazarus/_200_Laya_MethodAgree_LCL_screen.jpg)

40 对分样用两法各测一次，同时回答"差多远"（偏倚 + 一致性限 + 回归 CI）和"报告会不会改"（分级迁移矩阵 + 加权 kappa）；验收规则三条硬指标，任一不过就不能替换。 —— _200_Laya_MethodAgree_LCL · 宽屏布局
![_200_Laya_MethodAgree_LCL wide](demos/screenshots/lazarus/_200_Laya_MethodAgree_LCL_wide.jpg)

这个窗口没有运行按钮——工作就是你敲进去的东西。本地算数（描述、相关、回归、直方图），模型只干命令行干不了的那件事：把"温度和收率有没有关系"翻成 corr 命令。 —— _201_Laya_StatConsole_LCL · 窄屏布局
![_201_Laya_StatConsole_LCL narrow](demos/screenshots/lazarus/_201_Laya_StatConsole_LCL_narrow.jpg)

这个窗口没有运行按钮——工作就是你敲进去的东西。本地算数（描述、相关、回归、直方图），模型只干命令行干不了的那件事：把"温度和收率有没有关系"翻成 corr 命令。 —— _201_Laya_StatConsole_LCL · 主界面
![_201_Laya_StatConsole_LCL screen](demos/screenshots/lazarus/_201_Laya_StatConsole_LCL_screen.jpg)

这个窗口没有运行按钮——工作就是你敲进去的东西。本地算数（描述、相关、回归、直方图），模型只干命令行干不了的那件事：把"温度和收率有没有关系"翻成 corr 命令。 —— _201_Laya_StatConsole_LCL · 宽屏布局
![_201_Laya_StatConsole_LCL wide](demos/screenshots/lazarus/_201_Laya_StatConsole_LCL_wide.jpg)

同一张评分卡，阈值放高就少坏账、多拒好客户；放低就多放款、多吃坏账。这一个窗口把这条取舍曲线摊开给你选。 —— _202_Laya_CreditScorecard_LCL · 窄屏布局
![_202_Laya_CreditScorecard_LCL narrow](demos/screenshots/lazarus/_202_Laya_CreditScorecard_LCL_narrow.jpg)

同一张评分卡，阈值放高就少坏账、多拒好客户；放低就多放款、多吃坏账。这一个窗口把这条取舍曲线摊开给你选。 —— _202_Laya_CreditScorecard_LCL · 主界面
![_202_Laya_CreditScorecard_LCL screen](demos/screenshots/lazarus/_202_Laya_CreditScorecard_LCL_screen.jpg)

同一张评分卡，阈值放高就少坏账、多拒好客户；放低就多放款、多吃坏账。这一个窗口把这条取舍曲线摊开给你选。 —— _202_Laya_CreditScorecard_LCL · 宽屏布局
![_202_Laya_CreditScorecard_LCL wide](demos/screenshots/lazarus/_202_Laya_CreditScorecard_LCL_wide.jpg)

疫苗、血袋、生鲜只要离开 2–8°C 一段就会报废。这面墙把 24 个探头 96 小时的温度摊开，红格就是该打电话的地方。 —— _203_Laya_ColdChainWall_LCL · 窄屏布局
![_203_Laya_ColdChainWall_LCL narrow](demos/screenshots/lazarus/_203_Laya_ColdChainWall_LCL_narrow.jpg)

疫苗、血袋、生鲜只要离开 2–8°C 一段就会报废。这面墙把 24 个探头 96 小时的温度摊开，红格就是该打电话的地方。 —— _203_Laya_ColdChainWall_LCL · 主界面
![_203_Laya_ColdChainWall_LCL screen](demos/screenshots/lazarus/_203_Laya_ColdChainWall_LCL_screen.jpg)

疫苗、血袋、生鲜只要离开 2–8°C 一段就会报废。这面墙把 24 个探头 96 小时的温度摊开，红格就是该打电话的地方。 —— _203_Laya_ColdChainWall_LCL · 宽屏布局
![_203_Laya_ColdChainWall_LCL wide](demos/screenshots/lazarus/_203_Laya_ColdChainWall_LCL_wide.jpg)

同一张拣货单，按系统打印的顺序走 320 米，按货位分区走 272 米。这一屏把三条路线画在同一层楼上，谁短一眼就看出来。 —— _204_Laya_PickRoute_LCL · 窄屏布局
![_204_Laya_PickRoute_LCL narrow](demos/screenshots/lazarus/_204_Laya_PickRoute_LCL_narrow.jpg)

同一张拣货单，按系统打印的顺序走 320 米，按货位分区走 272 米。这一屏把三条路线画在同一层楼上，谁短一眼就看出来。 —— _204_Laya_PickRoute_LCL · 主界面
![_204_Laya_PickRoute_LCL screen](demos/screenshots/lazarus/_204_Laya_PickRoute_LCL_screen.jpg)

同一张拣货单，按系统打印的顺序走 320 米，按货位分区走 272 米。这一屏把三条路线画在同一层楼上，谁短一眼就看出来。 —— _204_Laya_PickRoute_LCL · 宽屏布局
![_204_Laya_PickRoute_LCL wide](demos/screenshots/lazarus/_204_Laya_PickRoute_LCL_wide.jpg)

“候诊太久”不是结论，是排队论的输入。这一屏把同一个门诊日放进 4 / 5 / 6 个医生的诊室，看每个号几点被叫进去。 —— _205_Laya_ClinicQueue_LCL · 窄屏布局
![_205_Laya_ClinicQueue_LCL narrow](demos/screenshots/lazarus/_205_Laya_ClinicQueue_LCL_narrow.jpg)

“候诊太久”不是结论，是排队论的输入。这一屏把同一个门诊日放进 4 / 5 / 6 个医生的诊室，看每个号几点被叫进去。 —— _205_Laya_ClinicQueue_LCL · 主界面
![_205_Laya_ClinicQueue_LCL screen](demos/screenshots/lazarus/_205_Laya_ClinicQueue_LCL_screen.jpg)

“候诊太久”不是结论，是排队论的输入。这一屏把同一个门诊日放进 4 / 5 / 6 个医生的诊室，看每个号几点被叫进去。 —— _205_Laya_ClinicQueue_LCL · 宽屏布局
![_205_Laya_ClinicQueue_LCL wide](demos/screenshots/lazarus/_205_Laya_ClinicQueue_LCL_wide.jpg)

采购额和风险分从来不在同一张表上。把 40 家供应商放到一个平面上，哪几家“花大钱还出事”一眼就点得出来。 —— _206_Laya_SupplierRisk_LCL · 窄屏布局
![_206_Laya_SupplierRisk_LCL narrow](demos/screenshots/lazarus/_206_Laya_SupplierRisk_LCL_narrow.jpg)

采购额和风险分从来不在同一张表上。把 40 家供应商放到一个平面上，哪几家“花大钱还出事”一眼就点得出来。 —— _206_Laya_SupplierRisk_LCL · 主界面
![_206_Laya_SupplierRisk_LCL screen](demos/screenshots/lazarus/_206_Laya_SupplierRisk_LCL_screen.jpg)

采购额和风险分从来不在同一张表上。把 40 家供应商放到一个平面上，哪几家“花大钱还出事”一眼就点得出来。 —— _206_Laya_SupplierRisk_LCL · 宽屏布局
![_206_Laya_SupplierRisk_LCL wide](demos/screenshots/lazarus/_206_Laya_SupplierRisk_LCL_wide.jpg)

月度会上一句“毛利掉了三个点”就够吵一下午。左边树把跌幅拆到明细，右边的桥从 22.4% 走到 19.2%，每一格都是一个人的责任。 —— _207_Laya_MarginBridge_LCL · 窄屏布局
![_207_Laya_MarginBridge_LCL narrow](demos/screenshots/lazarus/_207_Laya_MarginBridge_LCL_narrow.jpg)

月度会上一句“毛利掉了三个点”就够吵一下午。左边树把跌幅拆到明细，右边的桥从 22.4% 走到 19.2%，每一格都是一个人的责任。 —— _207_Laya_MarginBridge_LCL · 主界面
![_207_Laya_MarginBridge_LCL screen](demos/screenshots/lazarus/_207_Laya_MarginBridge_LCL_screen.jpg)

月度会上一句“毛利掉了三个点”就够吵一下午。左边树把跌幅拆到明细，右边的桥从 22.4% 走到 19.2%，每一格都是一个人的责任。 —— _207_Laya_MarginBridge_LCL · 宽屏布局
![_207_Laya_MarginBridge_LCL wide](demos/screenshots/lazarus/_207_Laya_MarginBridge_LCL_wide.jpg)

150 cm 门幅的布卷，12 张纸样排下去，先填宽还是先填长，差的是料钱——按 28 元/m²、45 元一次铺布算。 —— _208_Laya_CutNest_LCL · 窄屏布局
![_208_Laya_CutNest_LCL narrow](demos/screenshots/lazarus/_208_Laya_CutNest_LCL_narrow.jpg)

150 cm 门幅的布卷，12 张纸样排下去，先填宽还是先填长，差的是料钱——按 28 元/m²、45 元一次铺布算。 —— _208_Laya_CutNest_LCL · 主界面
![_208_Laya_CutNest_LCL screen](demos/screenshots/lazarus/_208_Laya_CutNest_LCL_screen.jpg)

150 cm 门幅的布卷，12 张纸样排下去，先填宽还是先填长，差的是料钱——按 28 元/m²、45 元一次铺布算。 —— _208_Laya_CutNest_LCL · 宽屏布局
![_208_Laya_CutNest_LCL wide](demos/screenshots/lazarus/_208_Laya_CutNest_LCL_wide.jpg)

26 个自提点 + 一个起点仓，调度员手上那张“看着还行”的单子，实际比最优要多跑十几公里——按 18 km/h 折成时间和油电钱。 —— _209_Laya_RouteReplay_LCL · 窄屏布局
![_209_Laya_RouteReplay_LCL narrow](demos/screenshots/lazarus/_209_Laya_RouteReplay_LCL_narrow.jpg)

26 个自提点 + 一个起点仓，调度员手上那张“看着还行”的单子，实际比最优要多跑十几公里——按 18 km/h 折成时间和油电钱。 —— _209_Laya_RouteReplay_LCL · 主界面
![_209_Laya_RouteReplay_LCL screen](demos/screenshots/lazarus/_209_Laya_RouteReplay_LCL_screen.jpg)

26 个自提点 + 一个起点仓，调度员手上那张“看着还行”的单子，实际比最优要多跑十几公里——按 18 km/h 折成时间和油电钱。 —— _209_Laya_RouteReplay_LCL · 宽屏布局
![_209_Laya_RouteReplay_LCL wide](demos/screenshots/lazarus/_209_Laya_RouteReplay_LCL_wide.jpg)

18 道工序、30 多个在制点，光看“谁堆得多”会抓错人——这里把结构中心性（PageRank）和在制/等待放在一张图上，先找“所有人都得过、而且正在堵”的那道。 —— _210_Laya_FlowBottleneck_LCL · 窄屏布局
![_210_Laya_FlowBottleneck_LCL narrow](demos/screenshots/lazarus/_210_Laya_FlowBottleneck_LCL_narrow.jpg)

18 道工序、30 多个在制点，光看“谁堆得多”会抓错人——这里把结构中心性（PageRank）和在制/等待放在一张图上，先找“所有人都得过、而且正在堵”的那道。 —— _210_Laya_FlowBottleneck_LCL · 主界面
![_210_Laya_FlowBottleneck_LCL screen](demos/screenshots/lazarus/_210_Laya_FlowBottleneck_LCL_screen.jpg)

18 道工序、30 多个在制点，光看“谁堆得多”会抓错人——这里把结构中心性（PageRank）和在制/等待放在一张图上，先找“所有人都得过、而且正在堵”的那道。 —— _210_Laya_FlowBottleneck_LCL · 宽屏布局
![_210_Laya_FlowBottleneck_LCL wide](demos/screenshots/lazarus/_210_Laya_FlowBottleneck_LCL_wide.jpg)

机器预标 9 处，真正该记分的只有 4 处——其余是标准内的轻微起毛、色点和正常结头。擦错一个真疵，这卷布就从二等掉到等外。 —— _211_Laya_FabricInsp_LCL · 窄屏布局
![_211_Laya_FabricInsp_LCL narrow](demos/screenshots/lazarus/_211_Laya_FabricInsp_LCL_narrow.jpg)

机器预标 9 处，真正该记分的只有 4 处——其余是标准内的轻微起毛、色点和正常结头。擦错一个真疵，这卷布就从二等掉到等外。 —— _211_Laya_FabricInsp_LCL · 主界面
![_211_Laya_FabricInsp_LCL screen](demos/screenshots/lazarus/_211_Laya_FabricInsp_LCL_screen.jpg)

机器预标 9 处，真正该记分的只有 4 处——其余是标准内的轻微起毛、色点和正常结头。擦错一个真疵，这卷布就从二等掉到等外。 —— _211_Laya_FabricInsp_LCL · 宽屏布局
![_211_Laya_FabricInsp_LCL wide](demos/screenshots/lazarus/_211_Laya_FabricInsp_LCL_wide.jpg)

24 mm 钢板直探头检测。报告上只有一个“合格”，现场要判断的是——探头在哪、这道回波是缺陷还是几何反射、比 DAC 高多少。 —— _212_Laya_UTScan_LCL · 窄屏布局
![_212_Laya_UTScan_LCL narrow](demos/screenshots/lazarus/_212_Laya_UTScan_LCL_narrow.jpg)

24 mm 钢板直探头检测。报告上只有一个“合格”，现场要判断的是——探头在哪、这道回波是缺陷还是几何反射、比 DAC 高多少。 —— _212_Laya_UTScan_LCL · 主界面
![_212_Laya_UTScan_LCL screen](demos/screenshots/lazarus/_212_Laya_UTScan_LCL_screen.jpg)

24 mm 钢板直探头检测。报告上只有一个“合格”，现场要判断的是——探头在哪、这道回波是缺陷还是几何反射、比 DAC 高多少。 —— _212_Laya_UTScan_LCL · 宽屏布局
![_212_Laya_UTScan_LCL wide](demos/screenshots/lazarus/_212_Laya_UTScan_LCL_wide.jpg)

四色胶印，四块版只要有一块偏 0.1 mm，字边就发虚、颜色发脏。这里把四块版画成真的四层网点，改一个偏移，网点当场错开。 —— _213_Laya_PrintRegister_LCL · 窄屏布局
![_213_Laya_PrintRegister_LCL narrow](demos/screenshots/lazarus/_213_Laya_PrintRegister_LCL_narrow.jpg)

四色胶印，四块版只要有一块偏 0.1 mm，字边就发虚、颜色发脏。这里把四块版画成真的四层网点，改一个偏移，网点当场错开。 —— _213_Laya_PrintRegister_LCL · 主界面
![_213_Laya_PrintRegister_LCL screen](demos/screenshots/lazarus/_213_Laya_PrintRegister_LCL_screen.jpg)

四色胶印，四块版只要有一块偏 0.1 mm，字边就发虚、颜色发脏。这里把四块版画成真的四层网点，改一个偏移，网点当场错开。 —— _213_Laya_PrintRegister_LCL · 宽屏布局
![_213_Laya_PrintRegister_LCL wide](demos/screenshots/lazarus/_213_Laya_PrintRegister_LCL_wide.jpg)

模温与保压互相对拉——压力低短射、压力高飞边、温高缩痕、温低熔接痕。图上是真实的废品率响应面，每个点就是一“模”：看清一次调机要废多少模。 —— _214_Laya_InjMold_LCL · 窄屏布局
![_214_Laya_InjMold_LCL narrow](demos/screenshots/lazarus/_214_Laya_InjMold_LCL_narrow.jpg)

模温与保压互相对拉——压力低短射、压力高飞边、温高缩痕、温低熔接痕。图上是真实的废品率响应面，每个点就是一“模”：看清一次调机要废多少模。 —— _214_Laya_InjMold_LCL · 主界面
![_214_Laya_InjMold_LCL screen](demos/screenshots/lazarus/_214_Laya_InjMold_LCL_screen.jpg)

模温与保压互相对拉——压力低短射、压力高飞边、温高缩痕、温低熔接痕。图上是真实的废品率响应面，每个点就是一“模”：看清一次调机要废多少模。 —— _214_Laya_InjMold_LCL · 宽屏布局
![_214_Laya_InjMold_LCL wide](demos/screenshots/lazarus/_214_Laya_InjMold_LCL_wide.jpg)

岩板/大理石对开拼花，两张镜像切开的板纹理要在中缝接上。差 2 mm 能修边，差 8 mm 只能换板——这里把错位画出来、量出来。 —— _215_Laya_StoneBook_LCL · 窄屏布局
![_215_Laya_StoneBook_LCL narrow](demos/screenshots/lazarus/_215_Laya_StoneBook_LCL_narrow.jpg)

岩板/大理石对开拼花，两张镜像切开的板纹理要在中缝接上。差 2 mm 能修边，差 8 mm 只能换板——这里把错位画出来、量出来。 —— _215_Laya_StoneBook_LCL · 主界面
![_215_Laya_StoneBook_LCL screen](demos/screenshots/lazarus/_215_Laya_StoneBook_LCL_screen.jpg)

岩板/大理石对开拼花，两张镜像切开的板纹理要在中缝接上。差 2 mm 能修边，差 8 mm 只能换板——这里把错位画出来、量出来。 —— _215_Laya_StoneBook_LCL · 宽屏布局
![_215_Laya_StoneBook_LCL wide](demos/screenshots/lazarus/_215_Laya_StoneBook_LCL_wide.jpg)

热处理出炉判晶粒度（GB/T 6394 截点法）。显微镜下数晶界最费眼，报告却只写一个 G——这里把照片"长"出来，划一条线就数给你看。 —— _216_Laya_GrainSize_LCL · 窄屏布局
![_216_Laya_GrainSize_LCL narrow](demos/screenshots/lazarus/_216_Laya_GrainSize_LCL_narrow.jpg)

热处理出炉判晶粒度（GB/T 6394 截点法）。显微镜下数晶界最费眼，报告却只写一个 G——这里把照片"长"出来，划一条线就数给你看。 —— _216_Laya_GrainSize_LCL · 主界面
![_216_Laya_GrainSize_LCL screen](demos/screenshots/lazarus/_216_Laya_GrainSize_LCL_screen.jpg)

热处理出炉判晶粒度（GB/T 6394 截点法）。显微镜下数晶界最费眼，报告却只写一个 G——这里把照片"长"出来，划一条线就数给你看。 —— _216_Laya_GrainSize_LCL · 宽屏布局
![_216_Laya_GrainSize_LCL wide](demos/screenshots/lazarus/_216_Laya_GrainSize_LCL_wide.jpg)

10 kV 三级保护整定校核。失配的后果不是"跳一下"，是越级——用户侧没跳、主变先跳，一条线的故障停一段母线。 —— _217_Laya_RelayCoord_LCL · 窄屏布局
![_217_Laya_RelayCoord_LCL narrow](demos/screenshots/lazarus/_217_Laya_RelayCoord_LCL_narrow.jpg)

10 kV 三级保护整定校核。失配的后果不是"跳一下"，是越级——用户侧没跳、主变先跳，一条线的故障停一段母线。 —— _217_Laya_RelayCoord_LCL · 主界面
![_217_Laya_RelayCoord_LCL screen](demos/screenshots/lazarus/_217_Laya_RelayCoord_LCL_screen.jpg)

10 kV 三级保护整定校核。失配的后果不是"跳一下"，是越级——用户侧没跳、主变先跳，一条线的故障停一段母线。 —— _217_Laya_RelayCoord_LCL · 宽屏布局
![_217_Laya_RelayCoord_LCL wide](demos/screenshots/lazarus/_217_Laya_RelayCoord_LCL_wide.jpg)

Laya BlendFormula (LCL) —— _218_Laya_BlendFormula_LCL · 窄屏布局
![_218_Laya_BlendFormula_LCL narrow](demos/screenshots/lazarus/_218_Laya_BlendFormula_LCL_narrow.jpg)

Laya BlendFormula (LCL) —— _218_Laya_BlendFormula_LCL · 主界面
![_218_Laya_BlendFormula_LCL screen](demos/screenshots/lazarus/_218_Laya_BlendFormula_LCL_screen.jpg)

Laya BlendFormula (LCL) —— _218_Laya_BlendFormula_LCL · 宽屏布局
![_218_Laya_BlendFormula_LCL wide](demos/screenshots/lazarus/_218_Laya_BlendFormula_LCL_wide.jpg)

Laya ColdDock (LCL) —— _219_Laya_ColdDock_LCL · 窄屏布局
![_219_Laya_ColdDock_LCL narrow](demos/screenshots/lazarus/_219_Laya_ColdDock_LCL_narrow.jpg)

Laya ColdDock (LCL) —— _219_Laya_ColdDock_LCL · 主界面
![_219_Laya_ColdDock_LCL screen](demos/screenshots/lazarus/_219_Laya_ColdDock_LCL_screen.jpg)

Laya ColdDock (LCL) —— _219_Laya_ColdDock_LCL · 宽屏布局
![_219_Laya_ColdDock_LCL wide](demos/screenshots/lazarus/_219_Laya_ColdDock_LCL_wide.jpg)

Laya Sterilizer (LCL) —— _220_Laya_Sterilizer_LCL · 窄屏布局
![_220_Laya_Sterilizer_LCL narrow](demos/screenshots/lazarus/_220_Laya_Sterilizer_LCL_narrow.jpg)

Laya Sterilizer (LCL) —— _220_Laya_Sterilizer_LCL · 主界面
![_220_Laya_Sterilizer_LCL screen](demos/screenshots/lazarus/_220_Laya_Sterilizer_LCL_screen.jpg)

Laya Sterilizer (LCL) —— _220_Laya_Sterilizer_LCL · 宽屏布局
![_220_Laya_Sterilizer_LCL wide](demos/screenshots/lazarus/_220_Laya_Sterilizer_LCL_wide.jpg)

Laya PumpMix (LCL) —— _221_Laya_PumpMix_LCL · 窄屏布局
![_221_Laya_PumpMix_LCL narrow](demos/screenshots/lazarus/_221_Laya_PumpMix_LCL_narrow.jpg)

Laya PumpMix (LCL) —— _221_Laya_PumpMix_LCL · 主界面
![_221_Laya_PumpMix_LCL screen](demos/screenshots/lazarus/_221_Laya_PumpMix_LCL_screen.jpg)

Laya PumpMix (LCL) —— _221_Laya_PumpMix_LCL · 宽屏布局
![_221_Laya_PumpMix_LCL wide](demos/screenshots/lazarus/_221_Laya_PumpMix_LCL_wide.jpg)

Laya RotorBalance (LCL) —— _222_Laya_RotorBalance_LCL · 窄屏布局
![_222_Laya_RotorBalance_LCL narrow](demos/screenshots/lazarus/_222_Laya_RotorBalance_LCL_narrow.jpg)

Laya RotorBalance (LCL) —— _222_Laya_RotorBalance_LCL · 主界面
![_222_Laya_RotorBalance_LCL screen](demos/screenshots/lazarus/_222_Laya_RotorBalance_LCL_screen.jpg)

Laya RotorBalance (LCL) —— _222_Laya_RotorBalance_LCL · 宽屏布局
![_222_Laya_RotorBalance_LCL wide](demos/screenshots/lazarus/_222_Laya_RotorBalance_LCL_wide.jpg)

Laya MoldSeq (LCL) —— _223_Laya_MoldSeq_LCL · 窄屏布局
![_223_Laya_MoldSeq_LCL narrow](demos/screenshots/lazarus/_223_Laya_MoldSeq_LCL_narrow.jpg)

Laya MoldSeq (LCL) —— _223_Laya_MoldSeq_LCL · 主界面
![_223_Laya_MoldSeq_LCL screen](demos/screenshots/lazarus/_223_Laya_MoldSeq_LCL_screen.jpg)

Laya MoldSeq (LCL) —— _223_Laya_MoldSeq_LCL · 宽屏布局
![_223_Laya_MoldSeq_LCL wide](demos/screenshots/lazarus/_223_Laya_MoldSeq_LCL_wide.jpg)

点蚀刚出现时振动总值几乎不变，冲击重复频率被转频和噪声埋着。带通选在对的谐振带上、做包络解调，BPFO/BPFI 谱线才会在噪底上立起来。 —— _224_Laya_BearingEnv_LCL · 窄屏布局
![_224_Laya_BearingEnv_LCL narrow](demos/screenshots/lazarus/_224_Laya_BearingEnv_LCL_narrow.jpg)

点蚀刚出现时振动总值几乎不变，冲击重复频率被转频和噪声埋着。带通选在对的谐振带上、做包络解调，BPFO/BPFI 谱线才会在噪底上立起来。 —— _224_Laya_BearingEnv_LCL · 主界面
![_224_Laya_BearingEnv_LCL screen](demos/screenshots/lazarus/_224_Laya_BearingEnv_LCL_screen.jpg)

点蚀刚出现时振动总值几乎不变，冲击重复频率被转频和噪声埋着。带通选在对的谐振带上、做包络解调，BPFO/BPFI 谱线才会在噪底上立起来。 —— _224_Laya_BearingEnv_LCL · 宽屏布局
![_224_Laya_BearingEnv_LCL wide](demos/screenshots/lazarus/_224_Laya_BearingEnv_LCL_wide.jpg)

Laya Fouling (LCL) —— _225_Laya_Fouling_LCL · 窄屏布局
![_225_Laya_Fouling_LCL narrow](demos/screenshots/lazarus/_225_Laya_Fouling_LCL_narrow.jpg)

Laya Fouling (LCL) —— _225_Laya_Fouling_LCL · 主界面
![_225_Laya_Fouling_LCL screen](demos/screenshots/lazarus/_225_Laya_Fouling_LCL_screen.jpg)

Laya Fouling (LCL) —— _225_Laya_Fouling_LCL · 宽屏布局
![_225_Laya_Fouling_LCL wide](demos/screenshots/lazarus/_225_Laya_Fouling_LCL_wide.jpg)

Laya WebTension (LCL) —— _226_Laya_WebTension_LCL · 窄屏布局
![_226_Laya_WebTension_LCL narrow](demos/screenshots/lazarus/_226_Laya_WebTension_LCL_narrow.jpg)

Laya WebTension (LCL) —— _226_Laya_WebTension_LCL · 主界面
![_226_Laya_WebTension_LCL screen](demos/screenshots/lazarus/_226_Laya_WebTension_LCL_screen.jpg)

Laya WebTension (LCL) —— _226_Laya_WebTension_LCL · 宽屏布局
![_226_Laya_WebTension_LCL wide](demos/screenshots/lazarus/_226_Laya_WebTension_LCL_wide.jpg)

机房/管廊里管子贵在弯头和焊口，不在长度。柱子挪 200 mm，一条冷却水管可能从 4 弯变 9 弯——先在图上把这件事看清楚。 —— _227_Laya_PipeRoute_LCL · 窄屏布局
![_227_Laya_PipeRoute_LCL narrow](demos/screenshots/lazarus/_227_Laya_PipeRoute_LCL_narrow.jpg)

机房/管廊里管子贵在弯头和焊口，不在长度。柱子挪 200 mm，一条冷却水管可能从 4 弯变 9 弯——先在图上把这件事看清楚。 —— _227_Laya_PipeRoute_LCL · 主界面
![_227_Laya_PipeRoute_LCL screen](demos/screenshots/lazarus/_227_Laya_PipeRoute_LCL_screen.jpg)

机房/管廊里管子贵在弯头和焊口，不在长度。柱子挪 200 mm，一条冷却水管可能从 4 弯变 9 弯——先在图上把这件事看清楚。 —— _227_Laya_PipeRoute_LCL · 宽屏布局
![_227_Laya_PipeRoute_LCL wide](demos/screenshots/lazarus/_227_Laya_PipeRoute_LCL_wide.jpg)

一片树叶、一根横担的影子落在组串上，旁路二极管一导通，IV 就出台阶；逆变器若只爬山，会卡在低峰——发电损失比阴影面积大得多。 —— _228_Laya_PvMismatch_LCL · 图表视图
![_228_Laya_PvMismatch_LCL chart](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_chart.jpg)

一片树叶、一根横担的影子落在组串上，旁路二极管一导通，IV 就出台阶；逆变器若只爬山，会卡在低峰——发电损失比阴影面积大得多。 —— _228_Laya_PvMismatch_LCL · 窄屏布局
![_228_Laya_PvMismatch_LCL narrow](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_narrow.jpg)

一片树叶、一根横担的影子落在组串上，旁路二极管一导通，IV 就出台阶；逆变器若只爬山，会卡在低峰——发电损失比阴影面积大得多。 —— _228_Laya_PvMismatch_LCL · 主界面
![_228_Laya_PvMismatch_LCL screen](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_screen.jpg)

一片树叶、一根横担的影子落在组串上，旁路二极管一导通，IV 就出台阶；逆变器若只爬山，会卡在低峰——发电损失比阴影面积大得多。 —— _228_Laya_PvMismatch_LCL · 宽屏布局
![_228_Laya_PvMismatch_LCL wide](demos/screenshots/lazarus/_228_Laya_PvMismatch_LCL_wide.jpg)

一条 10 kV 馈线接地，选线装置只说"这条线"，FTU 只知道电流过了哪几个开关，客户报修还带十几分钟时延——三段证据各自都不够，合起来才能落到段。 —— _229_Laya_GridFault_LCL · 图表视图
![_229_Laya_GridFault_LCL chart](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_chart.jpg)

一条 10 kV 馈线接地，选线装置只说"这条线"，FTU 只知道电流过了哪几个开关，客户报修还带十几分钟时延——三段证据各自都不够，合起来才能落到段。 —— _229_Laya_GridFault_LCL · 窄屏布局
![_229_Laya_GridFault_LCL narrow](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_narrow.jpg)

一条 10 kV 馈线接地，选线装置只说"这条线"，FTU 只知道电流过了哪几个开关，客户报修还带十几分钟时延——三段证据各自都不够，合起来才能落到段。 —— _229_Laya_GridFault_LCL · 主界面
![_229_Laya_GridFault_LCL screen](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_screen.jpg)

一条 10 kV 馈线接地，选线装置只说"这条线"，FTU 只知道电流过了哪几个开关，客户报修还带十几分钟时延——三段证据各自都不够，合起来才能落到段。 —— _229_Laya_GridFault_LCL · 宽屏布局
![_229_Laya_GridFault_LCL wide](demos/screenshots/lazarus/_229_Laya_GridFault_LCL_wide.jpg)

12 批货挤 3 台光刻机，机台节拍还差 15%；计划员每天真正在做的事就是"把哪批插到哪台前面"，这一拖的代价要马上看见。 —— _230_Laya_WaferDispatch_LCL · 图表视图
![_230_Laya_WaferDispatch_LCL chart](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_chart.jpg)

12 批货挤 3 台光刻机，机台节拍还差 15%；计划员每天真正在做的事就是"把哪批插到哪台前面"，这一拖的代价要马上看见。 —— _230_Laya_WaferDispatch_LCL · 窄屏布局
![_230_Laya_WaferDispatch_LCL narrow](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_narrow.jpg)

12 批货挤 3 台光刻机，机台节拍还差 15%；计划员每天真正在做的事就是"把哪批插到哪台前面"，这一拖的代价要马上看见。 —— _230_Laya_WaferDispatch_LCL · 主界面
![_230_Laya_WaferDispatch_LCL screen](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_screen.jpg)

12 批货挤 3 台光刻机，机台节拍还差 15%；计划员每天真正在做的事就是"把哪批插到哪台前面"，这一拖的代价要马上看见。 —— _230_Laya_WaferDispatch_LCL · 宽屏布局
![_230_Laya_WaferDispatch_LCL wide](demos/screenshots/lazarus/_230_Laya_WaferDispatch_LCL_wide.jpg)

DMA 夜间最小流量只能证明"这段有漏"，定不到点；两只压力表的相关时滞能把漏点收到十几米内，抢修队才有得挖。 —— _231_Laya_LeakLocate_LCL · 窄屏布局
![_231_Laya_LeakLocate_LCL narrow](demos/screenshots/lazarus/_231_Laya_LeakLocate_LCL_narrow.jpg)

DMA 夜间最小流量只能证明"这段有漏"，定不到点；两只压力表的相关时滞能把漏点收到十几米内，抢修队才有得挖。 —— _231_Laya_LeakLocate_LCL · 主界面
![_231_Laya_LeakLocate_LCL screen](demos/screenshots/lazarus/_231_Laya_LeakLocate_LCL_screen.jpg)

DMA 夜间最小流量只能证明"这段有漏"，定不到点；两只压力表的相关时滞能把漏点收到十几米内，抢修队才有得挖。 —— _231_Laya_LeakLocate_LCL · 宽屏布局
![_231_Laya_LeakLocate_LCL wide](demos/screenshots/lazarus/_231_Laya_LeakLocate_LCL_wide.jpg)

运营群里每天争"20 减 5 还是 25 减 8"。面额抬转化也啃毛利，门槛抬客单也挡人，这台把两档参数放进一张热力图里，预算内的最优点直接标出来。 —— _232_Laya_CouponDesign_LCL · 窄屏布局
![_232_Laya_CouponDesign_LCL narrow](demos/screenshots/lazarus/_232_Laya_CouponDesign_LCL_narrow.jpg)

运营群里每天争"20 减 5 还是 25 减 8"。面额抬转化也啃毛利，门槛抬客单也挡人，这台把两档参数放进一张热力图里，预算内的最优点直接标出来。 —— _232_Laya_CouponDesign_LCL · 主界面
![_232_Laya_CouponDesign_LCL screen](demos/screenshots/lazarus/_232_Laya_CouponDesign_LCL_screen.jpg)

运营群里每天争"20 减 5 还是 25 减 8"。面额抬转化也啃毛利，门槛抬客单也挡人，这台把两档参数放进一张热力图里，预算内的最优点直接标出来。 —— _232_Laya_CouponDesign_LCL · 宽屏布局
![_232_Laya_CouponDesign_LCL wide](demos/screenshots/lazarus/_232_Laya_CouponDesign_LCL_wide.jpg)

厂里装了 500 kWh 储能，值班的靠电价表拍脑袋定时段，谷电没充满、尖峰又放早了，一年白扔几万；基本电费还按最高那小时收。这台把电价、净负荷、充放电、SOC 摆在一张图上，DP 直接排 24 条指令。 —— _233_Laya_BessArb_LCL · 窄屏布局
![_233_Laya_BessArb_LCL narrow](demos/screenshots/lazarus/_233_Laya_BessArb_LCL_narrow.jpg)

厂里装了 500 kWh 储能，值班的靠电价表拍脑袋定时段，谷电没充满、尖峰又放早了，一年白扔几万；基本电费还按最高那小时收。这台把电价、净负荷、充放电、SOC 摆在一张图上，DP 直接排 24 条指令。 —— _233_Laya_BessArb_LCL · 主界面
![_233_Laya_BessArb_LCL screen](demos/screenshots/lazarus/_233_Laya_BessArb_LCL_screen.jpg)

厂里装了 500 kWh 储能，值班的靠电价表拍脑袋定时段，谷电没充满、尖峰又放早了，一年白扔几万；基本电费还按最高那小时收。这台把电价、净负荷、充放电、SOC 摆在一张图上，DP 直接排 24 条指令。 —— _233_Laya_BessArb_LCL · 宽屏布局
![_233_Laya_BessArb_LCL wide](demos/screenshots/lazarus/_233_Laya_BessArb_LCL_wide.jpg)

物业答"3 部梯够不够"、开发商答"P90 候梯多久"。把早高峰客流按秒铺进 18 层，三种派梯规则各跑一小时，候梯分布和每部梯的运行轨迹摆在一张图上。 —— _234_Laya_ElevGroup_LCL · 窄屏布局
![_234_Laya_ElevGroup_LCL narrow](demos/screenshots/lazarus/_234_Laya_ElevGroup_LCL_narrow.jpg)

物业答"3 部梯够不够"、开发商答"P90 候梯多久"。把早高峰客流按秒铺进 18 层，三种派梯规则各跑一小时，候梯分布和每部梯的运行轨迹摆在一张图上。 —— _234_Laya_ElevGroup_LCL · 主界面
![_234_Laya_ElevGroup_LCL screen](demos/screenshots/lazarus/_234_Laya_ElevGroup_LCL_screen.jpg)

物业答"3 部梯够不够"、开发商答"P90 候梯多久"。把早高峰客流按秒铺进 18 层，三种派梯规则各跑一小时，候梯分布和每部梯的运行轨迹摆在一张图上。 —— _234_Laya_ElevGroup_LCL · 宽屏布局
![_234_Laya_ElevGroup_LCL wide](demos/screenshots/lazarus/_234_Laya_ElevGroup_LCL_wide.jpg)

门店每天订叶菜，"多订烂在店里、少订 10 点断货"。这台把单期报童的教科书答案、能隔夜的两期最优、以及损耗率摆在一起，看每天差多少钱。 —— _235_Laya_FreshOrder_LCL · 窄屏布局
![_235_Laya_FreshOrder_LCL narrow](demos/screenshots/lazarus/_235_Laya_FreshOrder_LCL_narrow.jpg)

门店每天订叶菜，"多订烂在店里、少订 10 点断货"。这台把单期报童的教科书答案、能隔夜的两期最优、以及损耗率摆在一起，看每天差多少钱。 —— _235_Laya_FreshOrder_LCL · 主界面
![_235_Laya_FreshOrder_LCL screen](demos/screenshots/lazarus/_235_Laya_FreshOrder_LCL_screen.jpg)

门店每天订叶菜，"多订烂在店里、少订 10 点断货"。这台把单期报童的教科书答案、能隔夜的两期最优、以及损耗率摆在一起，看每天差多少钱。 —— _235_Laya_FreshOrder_LCL · 宽屏布局
![_235_Laya_FreshOrder_LCL wide](demos/screenshots/lazarus/_235_Laya_FreshOrder_LCL_wide.jpg)

风电每天按 15 分钟申报出力。报高了少发罚 150、报低了弃风罚 300，所以该报的不是预测均值，而是偏保守的分位数——偏多少，这台用 7 天 96 点样本把 U 形曲线画出来。 —— _236_Laya_WindBid_LCL · 窄屏布局
![_236_Laya_WindBid_LCL narrow](demos/screenshots/lazarus/_236_Laya_WindBid_LCL_narrow.jpg)

风电每天按 15 分钟申报出力。报高了少发罚 150、报低了弃风罚 300，所以该报的不是预测均值，而是偏保守的分位数——偏多少，这台用 7 天 96 点样本把 U 形曲线画出来。 —— _236_Laya_WindBid_LCL · 主界面
![_236_Laya_WindBid_LCL screen](demos/screenshots/lazarus/_236_Laya_WindBid_LCL_screen.jpg)

风电每天按 15 分钟申报出力。报高了少发罚 150、报低了弃风罚 300，所以该报的不是预测均值，而是偏保守的分位数——偏多少，这台用 7 天 96 点样本把 U 形曲线画出来。 —— _236_Laya_WindBid_LCL · 宽屏布局
![_236_Laya_WindBid_LCL wide](demos/screenshots/lazarus/_236_Laya_WindBid_LCL_wide.jpg)

电池包是 16 串，整包容量由最弱那串决定。来料 240 颗，极差卡太紧剩一堆甩尾料，放太松木桶塌——这台把"极差上限 → 成组数"的台阶画出来，找那个再放宽也换不来一组的拐点。 —— _237_Laya_CellPack_LCL · 窄屏布局
![_237_Laya_CellPack_LCL narrow](demos/screenshots/lazarus/_237_Laya_CellPack_LCL_narrow.jpg)

电池包是 16 串，整包容量由最弱那串决定。来料 240 颗，极差卡太紧剩一堆甩尾料，放太松木桶塌——这台把"极差上限 → 成组数"的台阶画出来，找那个再放宽也换不来一组的拐点。 —— _237_Laya_CellPack_LCL · 主界面
![_237_Laya_CellPack_LCL screen](demos/screenshots/lazarus/_237_Laya_CellPack_LCL_screen.jpg)

电池包是 16 串，整包容量由最弱那串决定。来料 240 颗，极差卡太紧剩一堆甩尾料，放太松木桶塌——这台把"极差上限 → 成组数"的台阶画出来，找那个再放宽也换不来一组的拐点。 —— _237_Laya_CellPack_LCL · 宽屏布局
![_237_Laya_CellPack_LCL wide](demos/screenshots/lazarus/_237_Laya_CellPack_LCL_wide.jpg)

1.2 km 输水管末端关阀，压力波来回跑（2L/a = 2.4 s）。关得快升压 126 m 直接顶穿设计压力，关得慢才削得下来。这台用特征线法把沿管包络和阀口时程算出来，回答"到底要多慢"。 —— _238_Laya_WaterHammer_LCL · 窄屏布局
![_238_Laya_WaterHammer_LCL narrow](demos/screenshots/lazarus/_238_Laya_WaterHammer_LCL_narrow.jpg)

1.2 km 输水管末端关阀，压力波来回跑（2L/a = 2.4 s）。关得快升压 126 m 直接顶穿设计压力，关得慢才削得下来。这台用特征线法把沿管包络和阀口时程算出来，回答"到底要多慢"。 —— _238_Laya_WaterHammer_LCL · 主界面
![_238_Laya_WaterHammer_LCL screen](demos/screenshots/lazarus/_238_Laya_WaterHammer_LCL_screen.jpg)

1.2 km 输水管末端关阀，压力波来回跑（2L/a = 2.4 s）。关得快升压 126 m 直接顶穿设计压力，关得慢才削得下来。这台用特征线法把沿管包络和阀口时程算出来，回答"到底要多慢"。 —— _238_Laya_WaterHammer_LCL · 宽屏布局
![_238_Laya_WaterHammer_LCL wide](demos/screenshots/lazarus/_238_Laya_WaterHammer_LCL_wide.jpg)

疫苗冷链 8 天、10 分钟一个点，中途冷机停过一次。平均温度才 5 ℃ 出头，MKT 却已经贴到 8 ℃ —— 这台把记录仪曲线、MKT 标尺、货架期消耗摆一起，回答"放行、待检还是拒收"。 —— _239_Laya_ColdChain_LCL · 窄屏布局
![_239_Laya_ColdChain_LCL narrow](demos/screenshots/lazarus/_239_Laya_ColdChain_LCL_narrow.jpg)

疫苗冷链 8 天、10 分钟一个点，中途冷机停过一次。平均温度才 5 ℃ 出头，MKT 却已经贴到 8 ℃ —— 这台把记录仪曲线、MKT 标尺、货架期消耗摆一起，回答"放行、待检还是拒收"。 —— _239_Laya_ColdChain_LCL · 主界面
![_239_Laya_ColdChain_LCL screen](demos/screenshots/lazarus/_239_Laya_ColdChain_LCL_screen.jpg)

疫苗冷链 8 天、10 分钟一个点，中途冷机停过一次。平均温度才 5 ℃ 出头，MKT 却已经贴到 8 ℃ —— 这台把记录仪曲线、MKT 标尺、货架期消耗摆一起，回答"放行、待检还是拒收"。 —— _239_Laya_ColdChain_LCL · 宽屏布局
![_239_Laya_ColdChain_LCL wide](demos/screenshots/lazarus/_239_Laya_ColdChain_LCL_wide.jpg)

两个采区规程要求 58 : 42 分风，自然分风总是往阻力小的那路跑。想让富余侧少吹，只能加风窗；加了阻力，总风量又掉。这台把风网、风机曲线、分风比、电功率连起来算，回答"风窗往哪边加、加多少"。 —— _240_Laya_VentBalance_LCL · 窄屏布局
![_240_Laya_VentBalance_LCL narrow](demos/screenshots/lazarus/_240_Laya_VentBalance_LCL_narrow.jpg)

两个采区规程要求 58 : 42 分风，自然分风总是往阻力小的那路跑。想让富余侧少吹，只能加风窗；加了阻力，总风量又掉。这台把风网、风机曲线、分风比、电功率连起来算，回答"风窗往哪边加、加多少"。 —— _240_Laya_VentBalance_LCL · 主界面
![_240_Laya_VentBalance_LCL screen](demos/screenshots/lazarus/_240_Laya_VentBalance_LCL_screen.jpg)

两个采区规程要求 58 : 42 分风，自然分风总是往阻力小的那路跑。想让富余侧少吹，只能加风窗；加了阻力，总风量又掉。这台把风网、风机曲线、分风比、电功率连起来算，回答"风窗往哪边加、加多少"。 —— _240_Laya_VentBalance_LCL · 宽屏布局
![_240_Laya_VentBalance_LCL wide](demos/screenshots/lazarus/_240_Laya_VentBalance_LCL_wide.jpg)

格口仓里 4 台 AGV 共用巷道，顶头、绕圈、几分钟锁死一片。到底是"谁资历老谁先走"好，还是"先预约下一格"好？这台用同一张地图、同一批任务各跑 600 步，把出货与等待摆在一起比。 —— _241_Laya_AgvDeadlock_LCL · 窄屏布局
![_241_Laya_AgvDeadlock_LCL narrow](demos/screenshots/lazarus/_241_Laya_AgvDeadlock_LCL_narrow.jpg)

格口仓里 4 台 AGV 共用巷道，顶头、绕圈、几分钟锁死一片。到底是"谁资历老谁先走"好，还是"先预约下一格"好？这台用同一张地图、同一批任务各跑 600 步，把出货与等待摆在一起比。 —— _241_Laya_AgvDeadlock_LCL · 主界面
![_241_Laya_AgvDeadlock_LCL screen](demos/screenshots/lazarus/_241_Laya_AgvDeadlock_LCL_screen.jpg)

格口仓里 4 台 AGV 共用巷道，顶头、绕圈、几分钟锁死一片。到底是"谁资历老谁先走"好，还是"先预约下一格"好？这台用同一张地图、同一批任务各跑 600 步，把出货与等待摆在一起比。 —— _241_Laya_AgvDeadlock_LCL · 宽屏布局
![_241_Laya_AgvDeadlock_LCL wide](demos/screenshots/lazarus/_241_Laya_AgvDeadlock_LCL_wide.jpg)

夜班攒下 12 条待处理，交接只有几十分钟。挑错了，第二天白班才发现消防通道还堆着货。这台把"挑哪几条现场复测"算成带走动时间的背包问题：同一份清单、三种挑法，覆盖率差多少一眼看穿。 —— _242_Laya_ShiftHandover_LCL · 窄屏布局
![_242_Laya_ShiftHandover_LCL narrow](demos/screenshots/lazarus/_242_Laya_ShiftHandover_LCL_narrow.jpg)

夜班攒下 12 条待处理，交接只有几十分钟。挑错了，第二天白班才发现消防通道还堆着货。这台把"挑哪几条现场复测"算成带走动时间的背包问题：同一份清单、三种挑法，覆盖率差多少一眼看穿。 —— _242_Laya_ShiftHandover_LCL · 主界面
![_242_Laya_ShiftHandover_LCL screen](demos/screenshots/lazarus/_242_Laya_ShiftHandover_LCL_screen.jpg)

夜班攒下 12 条待处理，交接只有几十分钟。挑错了，第二天白班才发现消防通道还堆着货。这台把"挑哪几条现场复测"算成带走动时间的背包问题：同一份清单、三种挑法，覆盖率差多少一眼看穿。 —— _242_Laya_ShiftHandover_LCL · 宽屏布局
![_242_Laya_ShiftHandover_LCL wide](demos/screenshots/lazarus/_242_Laya_ShiftHandover_LCL_wide.jpg)

客户天天问"我出价一样为什么没成交"。只按价格优先，同价里大单插到小单前面；按时间优先最公平，但同一家的买卖会自己成交（合规红线）。同一批 16 笔委托，三条规则各配一遍，成交量与自成交摆在一起。 —— _243_Laya_OrderMatch_LCL · 窄屏布局
![_243_Laya_OrderMatch_LCL narrow](demos/screenshots/lazarus/_243_Laya_OrderMatch_LCL_narrow.jpg)

客户天天问"我出价一样为什么没成交"。只按价格优先，同价里大单插到小单前面；按时间优先最公平，但同一家的买卖会自己成交（合规红线）。同一批 16 笔委托，三条规则各配一遍，成交量与自成交摆在一起。 —— _243_Laya_OrderMatch_LCL · 主界面
![_243_Laya_OrderMatch_LCL screen](demos/screenshots/lazarus/_243_Laya_OrderMatch_LCL_screen.jpg)

客户天天问"我出价一样为什么没成交"。只按价格优先，同价里大单插到小单前面；按时间优先最公平，但同一家的买卖会自己成交（合规红线）。同一批 16 笔委托，三条规则各配一遍，成交量与自成交摆在一起。 —— _243_Laya_OrderMatch_LCL · 宽屏布局
![_243_Laya_OrderMatch_LCL wide](demos/screenshots/lazarus/_243_Laya_OrderMatch_LCL_wide.jpg)

来一块客户样布，打样员开三方（红/黄/蓝三只染料）。"配得像"和"配得起"是两件事 —— 蓝染料显色正但湿牢度只准用 0.32，压在上限内色差就上去了。这台把色差与成本画在同一张三角图上，一眼看出该交哪一方。 —— _244_Laya_ColorMatch_LCL · 图表视图
![_244_Laya_ColorMatch_LCL chart](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_chart.jpg)

来一块客户样布，打样员开三方（红/黄/蓝三只染料）。"配得像"和"配得起"是两件事 —— 蓝染料显色正但湿牢度只准用 0.32，压在上限内色差就上去了。这台把色差与成本画在同一张三角图上，一眼看出该交哪一方。 —— _244_Laya_ColorMatch_LCL · 窄屏布局
![_244_Laya_ColorMatch_LCL narrow](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_narrow.jpg)

来一块客户样布，打样员开三方（红/黄/蓝三只染料）。"配得像"和"配得起"是两件事 —— 蓝染料显色正但湿牢度只准用 0.32，压在上限内色差就上去了。这台把色差与成本画在同一张三角图上，一眼看出该交哪一方。 —— _244_Laya_ColorMatch_LCL · 主界面
![_244_Laya_ColorMatch_LCL screen](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_screen.jpg)

来一块客户样布，打样员开三方（红/黄/蓝三只染料）。"配得像"和"配得起"是两件事 —— 蓝染料显色正但湿牢度只准用 0.32，压在上限内色差就上去了。这台把色差与成本画在同一张三角图上，一眼看出该交哪一方。 —— _244_Laya_ColorMatch_LCL · 宽屏布局
![_244_Laya_ColorMatch_LCL wide](demos/screenshots/lazarus/_244_Laya_ColorMatch_LCL_wide.jpg)

新车间布灯，靠"看着差不多"装完，验收一测通道亮、工位暗，挪灯改回路都是钱。这台把 24×16 m 场地按 0.5 m 网格算成一张照度场，蓝暗红亮，白圈是 300 lx 达标线。 —— _245_Laya_Illuminance_LCL · 图表视图
![_245_Laya_Illuminance_LCL chart](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_chart.jpg)

新车间布灯，靠"看着差不多"装完，验收一测通道亮、工位暗，挪灯改回路都是钱。这台把 24×16 m 场地按 0.5 m 网格算成一张照度场，蓝暗红亮，白圈是 300 lx 达标线。 —— _245_Laya_Illuminance_LCL · 窄屏布局
![_245_Laya_Illuminance_LCL narrow](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_narrow.jpg)

新车间布灯，靠"看着差不多"装完，验收一测通道亮、工位暗，挪灯改回路都是钱。这台把 24×16 m 场地按 0.5 m 网格算成一张照度场，蓝暗红亮，白圈是 300 lx 达标线。 —— _245_Laya_Illuminance_LCL · 主界面
![_245_Laya_Illuminance_LCL screen](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_screen.jpg)

新车间布灯，靠"看着差不多"装完，验收一测通道亮、工位暗，挪灯改回路都是钱。这台把 24×16 m 场地按 0.5 m 网格算成一张照度场，蓝暗红亮，白圈是 300 lx 达标线。 —— _245_Laya_Illuminance_LCL · 宽屏布局
![_245_Laya_Illuminance_LCL wide](demos/screenshots/lazarus/_245_Laya_Illuminance_LCL_wide.jpg)

减速箱端盖压下去，四个零件公差一叠，按"最坏情况"算会顶死，可一万台里真顶死的可能只有几十台。加严公差每件都要涨钱 —— 这台把最坏情况和统计分布画在一起，让这笔账能吵明白。 —— _246_Laya_Tolstack_LCL · 图表视图
![_246_Laya_Tolstack_LCL chart](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_chart.jpg)

减速箱端盖压下去，四个零件公差一叠，按"最坏情况"算会顶死，可一万台里真顶死的可能只有几十台。加严公差每件都要涨钱 —— 这台把最坏情况和统计分布画在一起，让这笔账能吵明白。 —— _246_Laya_Tolstack_LCL · 窄屏布局
![_246_Laya_Tolstack_LCL narrow](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_narrow.jpg)

减速箱端盖压下去，四个零件公差一叠，按"最坏情况"算会顶死，可一万台里真顶死的可能只有几十台。加严公差每件都要涨钱 —— 这台把最坏情况和统计分布画在一起，让这笔账能吵明白。 —— _246_Laya_Tolstack_LCL · 主界面
![_246_Laya_Tolstack_LCL screen](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_screen.jpg)

减速箱端盖压下去，四个零件公差一叠，按"最坏情况"算会顶死，可一万台里真顶死的可能只有几十台。加严公差每件都要涨钱 —— 这台把最坏情况和统计分布画在一起，让这笔账能吵明白。 —— _246_Laya_Tolstack_LCL · 宽屏布局
![_246_Laya_Tolstack_LCL wide](demos/screenshots/lazarus/_246_Laya_Tolstack_LCL_wide.jpg)

质量部说"点都在控制限里，没超差"，可尺寸已经在慢慢往上爬。单点 3σ 图对 1σ 的缓漂移要四十个点才反应，等它报出来已经出去几百件。这台把同一份数据同时喂给三种监控器，看谁先抓到、代价是稳定段假报多少。 —— _247_Laya_SpcDrift_LCL · 图表视图
![_247_Laya_SpcDrift_LCL chart](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_chart.jpg)

质量部说"点都在控制限里，没超差"，可尺寸已经在慢慢往上爬。单点 3σ 图对 1σ 的缓漂移要四十个点才反应，等它报出来已经出去几百件。这台把同一份数据同时喂给三种监控器，看谁先抓到、代价是稳定段假报多少。 —— _247_Laya_SpcDrift_LCL · 窄屏布局
![_247_Laya_SpcDrift_LCL narrow](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_narrow.jpg)

质量部说"点都在控制限里，没超差"，可尺寸已经在慢慢往上爬。单点 3σ 图对 1σ 的缓漂移要四十个点才反应，等它报出来已经出去几百件。这台把同一份数据同时喂给三种监控器，看谁先抓到、代价是稳定段假报多少。 —— _247_Laya_SpcDrift_LCL · 主界面
![_247_Laya_SpcDrift_LCL screen](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_screen.jpg)

质量部说"点都在控制限里，没超差"，可尺寸已经在慢慢往上爬。单点 3σ 图对 1σ 的缓漂移要四十个点才反应，等它报出来已经出去几百件。这台把同一份数据同时喂给三种监控器，看谁先抓到、代价是稳定段假报多少。 —— _247_Laya_SpcDrift_LCL · 宽屏布局
![_247_Laya_SpcDrift_LCL wide](demos/screenshots/lazarus/_247_Laya_SpcDrift_LCL_wide.jpg)

Laya Rigging (LCL) —— _248_Laya_Rigging_LCL · 图表视图
![_248_Laya_Rigging_LCL chart](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_chart.jpg)

Laya Rigging (LCL) —— _248_Laya_Rigging_LCL · 窄屏布局
![_248_Laya_Rigging_LCL narrow](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_narrow.jpg)

Laya Rigging (LCL) —— _248_Laya_Rigging_LCL · 主界面
![_248_Laya_Rigging_LCL screen](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_screen.jpg)

Laya Rigging (LCL) —— _248_Laya_Rigging_LCL · 宽屏布局
![_248_Laya_Rigging_LCL wide](demos/screenshots/lazarus/_248_Laya_Rigging_LCL_wide.jpg)

Laya Roster (LCL) —— _249_Laya_Roster_LCL · 图表视图
![_249_Laya_Roster_LCL chart](demos/screenshots/lazarus/_249_Laya_Roster_LCL_chart.jpg)

Laya Roster (LCL) —— _249_Laya_Roster_LCL · 窄屏布局
![_249_Laya_Roster_LCL narrow](demos/screenshots/lazarus/_249_Laya_Roster_LCL_narrow.jpg)

Laya Roster (LCL) —— _249_Laya_Roster_LCL · 主界面
![_249_Laya_Roster_LCL screen](demos/screenshots/lazarus/_249_Laya_Roster_LCL_screen.jpg)

Laya Roster (LCL) —— _249_Laya_Roster_LCL · 宽屏布局
![_249_Laya_Roster_LCL wide](demos/screenshots/lazarus/_249_Laya_Roster_LCL_wide.jpg)

Laya Parking (LCL) —— _250_Laya_Parking_LCL · 图表视图
![_250_Laya_Parking_LCL chart](demos/screenshots/lazarus/_250_Laya_Parking_LCL_chart.jpg)

Laya Parking (LCL) —— _250_Laya_Parking_LCL · 窄屏布局
![_250_Laya_Parking_LCL narrow](demos/screenshots/lazarus/_250_Laya_Parking_LCL_narrow.jpg)

Laya Parking (LCL) —— _250_Laya_Parking_LCL · 主界面
![_250_Laya_Parking_LCL screen](demos/screenshots/lazarus/_250_Laya_Parking_LCL_screen.jpg)

Laya Parking (LCL) —— _250_Laya_Parking_LCL · 宽屏布局
![_250_Laya_Parking_LCL wide](demos/screenshots/lazarus/_250_Laya_Parking_LCL_wide.jpg)

Laya Lift (LCL) —— _251_Laya_Lift_LCL · 图表视图
![_251_Laya_Lift_LCL chart](demos/screenshots/lazarus/_251_Laya_Lift_LCL_chart.jpg)

Laya Lift (LCL) —— _251_Laya_Lift_LCL · 窄屏布局
![_251_Laya_Lift_LCL narrow](demos/screenshots/lazarus/_251_Laya_Lift_LCL_narrow.jpg)

Laya Lift (LCL) —— _251_Laya_Lift_LCL · 主界面
![_251_Laya_Lift_LCL screen](demos/screenshots/lazarus/_251_Laya_Lift_LCL_screen.jpg)

Laya Lift (LCL) —— _251_Laya_Lift_LCL · 宽屏布局
![_251_Laya_Lift_LCL wide](demos/screenshots/lazarus/_251_Laya_Lift_LCL_wide.jpg)

Laya Bus (LCL) —— _252_Laya_Bus_LCL · 图表视图
![_252_Laya_Bus_LCL chart](demos/screenshots/lazarus/_252_Laya_Bus_LCL_chart.jpg)

Laya Bus (LCL) —— _252_Laya_Bus_LCL · 窄屏布局
![_252_Laya_Bus_LCL narrow](demos/screenshots/lazarus/_252_Laya_Bus_LCL_narrow.jpg)

Laya Bus (LCL) —— _252_Laya_Bus_LCL · 主界面
![_252_Laya_Bus_LCL screen](demos/screenshots/lazarus/_252_Laya_Bus_LCL_screen.jpg)

Laya Bus (LCL) —— _252_Laya_Bus_LCL · 宽屏布局
![_252_Laya_Bus_LCL wide](demos/screenshots/lazarus/_252_Laya_Bus_LCL_wide.jpg)

Laya PublicFund (LCL) —— _253_Laya_PublicFund_LCL · 图表视图
![_253_Laya_PublicFund_LCL chart](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_chart.jpg)

Laya PublicFund (LCL) —— _253_Laya_PublicFund_LCL · 窄屏布局
![_253_Laya_PublicFund_LCL narrow](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_narrow.jpg)

Laya PublicFund (LCL) —— _253_Laya_PublicFund_LCL · 主界面
![_253_Laya_PublicFund_LCL screen](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_screen.jpg)

Laya PublicFund (LCL) —— _253_Laya_PublicFund_LCL · 宽屏布局
![_253_Laya_PublicFund_LCL wide](demos/screenshots/lazarus/_253_Laya_PublicFund_LCL_wide.jpg)

Laya Canteen (LCL) —— _254_Laya_Canteen_LCL · 图表视图
![_254_Laya_Canteen_LCL chart](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_chart.jpg)

Laya Canteen (LCL) —— _254_Laya_Canteen_LCL · 窄屏布局
![_254_Laya_Canteen_LCL narrow](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_narrow.jpg)

Laya Canteen (LCL) —— _254_Laya_Canteen_LCL · 主界面
![_254_Laya_Canteen_LCL screen](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_screen.jpg)

Laya Canteen (LCL) —— _254_Laya_Canteen_LCL · 宽屏布局
![_254_Laya_Canteen_LCL wide](demos/screenshots/lazarus/_254_Laya_Canteen_LCL_wide.jpg)

Laya Parcel (LCL) —— _255_Laya_Parcel_LCL · 图表视图
![_255_Laya_Parcel_LCL chart](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_chart.jpg)

Laya Parcel (LCL) —— _255_Laya_Parcel_LCL · 窄屏布局
![_255_Laya_Parcel_LCL narrow](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_narrow.jpg)

Laya Parcel (LCL) —— _255_Laya_Parcel_LCL · 主界面
![_255_Laya_Parcel_LCL screen](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_screen.jpg)

Laya Parcel (LCL) —— _255_Laya_Parcel_LCL · 宽屏布局
![_255_Laya_Parcel_LCL wide](demos/screenshots/lazarus/_255_Laya_Parcel_LCL_wide.jpg)

Laya RiceBowl (LCL) —— _256_Laya_RiceBowl_LCL · 图表视图
![_256_Laya_RiceBowl_LCL chart](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_chart.jpg)

Laya RiceBowl (LCL) —— _256_Laya_RiceBowl_LCL · 窄屏布局
![_256_Laya_RiceBowl_LCL narrow](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_narrow.jpg)

Laya RiceBowl (LCL) —— _256_Laya_RiceBowl_LCL · 主界面
![_256_Laya_RiceBowl_LCL screen](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_screen.jpg)

Laya RiceBowl (LCL) —— _256_Laya_RiceBowl_LCL · 宽屏布局
![_256_Laya_RiceBowl_LCL wide](demos/screenshots/lazarus/_256_Laya_RiceBowl_LCL_wide.jpg)

Laya Scale (LCL) —— _257_Laya_Scale_LCL · 图表视图
![_257_Laya_Scale_LCL chart](demos/screenshots/lazarus/_257_Laya_Scale_LCL_chart.jpg)

Laya Scale (LCL) —— _257_Laya_Scale_LCL · 窄屏布局
![_257_Laya_Scale_LCL narrow](demos/screenshots/lazarus/_257_Laya_Scale_LCL_narrow.jpg)

Laya Scale (LCL) —— _257_Laya_Scale_LCL · 主界面
![_257_Laya_Scale_LCL screen](demos/screenshots/lazarus/_257_Laya_Scale_LCL_screen.jpg)

Laya Scale (LCL) —— _257_Laya_Scale_LCL · 宽屏布局
![_257_Laya_Scale_LCL wide](demos/screenshots/lazarus/_257_Laya_Scale_LCL_wide.jpg)

Laya Shelf (LCL) —— _258_Laya_Shelf_LCL · 图表视图
![_258_Laya_Shelf_LCL chart](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_chart.jpg)

Laya Shelf (LCL) —— _258_Laya_Shelf_LCL · 窄屏布局
![_258_Laya_Shelf_LCL narrow](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_narrow.jpg)

Laya Shelf (LCL) —— _258_Laya_Shelf_LCL · 主界面
![_258_Laya_Shelf_LCL screen](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_screen.jpg)

Laya Shelf (LCL) —— _258_Laya_Shelf_LCL · 宽屏布局
![_258_Laya_Shelf_LCL wide](demos/screenshots/lazarus/_258_Laya_Shelf_LCL_wide.jpg)

Laya Charger (LCL) —— _259_Laya_Charger_LCL · 图表视图
![_259_Laya_Charger_LCL chart](demos/screenshots/lazarus/_259_Laya_Charger_LCL_chart.jpg)

Laya Charger (LCL) —— _259_Laya_Charger_LCL · 窄屏布局
![_259_Laya_Charger_LCL narrow](demos/screenshots/lazarus/_259_Laya_Charger_LCL_narrow.jpg)

Laya Charger (LCL) —— _259_Laya_Charger_LCL · 主界面
![_259_Laya_Charger_LCL screen](demos/screenshots/lazarus/_259_Laya_Charger_LCL_screen.jpg)

Laya Charger (LCL) —— _259_Laya_Charger_LCL · 宽屏布局
![_259_Laya_Charger_LCL wide](demos/screenshots/lazarus/_259_Laya_Charger_LCL_wide.jpg)

Laya Hiring (LCL) —— _260_Laya_Hiring_LCL · 图表视图
![_260_Laya_Hiring_LCL chart](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_chart.jpg)

Laya Hiring (LCL) —— _260_Laya_Hiring_LCL · 窄屏布局
![_260_Laya_Hiring_LCL narrow](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_narrow.jpg)

Laya Hiring (LCL) —— _260_Laya_Hiring_LCL · 主界面
![_260_Laya_Hiring_LCL screen](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_screen.jpg)

Laya Hiring (LCL) —— _260_Laya_Hiring_LCL · 宽屏布局
![_260_Laya_Hiring_LCL wide](demos/screenshots/lazarus/_260_Laya_Hiring_LCL_wide.jpg)

Laya Bun (LCL) —— _261_Laya_Bun_LCL · 图表视图
![_261_Laya_Bun_LCL chart](demos/screenshots/lazarus/_261_Laya_Bun_LCL_chart.jpg)

Laya Bun (LCL) —— _261_Laya_Bun_LCL · 窄屏布局
![_261_Laya_Bun_LCL narrow](demos/screenshots/lazarus/_261_Laya_Bun_LCL_narrow.jpg)

Laya Bun (LCL) —— _261_Laya_Bun_LCL · 主界面
![_261_Laya_Bun_LCL screen](demos/screenshots/lazarus/_261_Laya_Bun_LCL_screen.jpg)

Laya Bun (LCL) —— _261_Laya_Bun_LCL · 宽屏布局
![_261_Laya_Bun_LCL wide](demos/screenshots/lazarus/_261_Laya_Bun_LCL_wide.jpg)

Laya ColdStore (LCL) —— _262_Laya_ColdStore_LCL · 图表视图
![_262_Laya_ColdStore_LCL chart](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_chart.jpg)

Laya ColdStore (LCL) —— _262_Laya_ColdStore_LCL · 窄屏布局
![_262_Laya_ColdStore_LCL narrow](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_narrow.jpg)

Laya ColdStore (LCL) —— _262_Laya_ColdStore_LCL · 主界面
![_262_Laya_ColdStore_LCL screen](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_screen.jpg)

Laya ColdStore (LCL) —— _262_Laya_ColdStore_LCL · 宽屏布局
![_262_Laya_ColdStore_LCL wide](demos/screenshots/lazarus/_262_Laya_ColdStore_LCL_wide.jpg)

Laya Parcel (LCL) —— _263_Laya_Parcel_LCL · 图表视图
![_263_Laya_Parcel_LCL chart](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_chart.jpg)

Laya Parcel (LCL) —— _263_Laya_Parcel_LCL · 窄屏布局
![_263_Laya_Parcel_LCL narrow](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_narrow.jpg)

Laya Parcel (LCL) —— _263_Laya_Parcel_LCL · 主界面
![_263_Laya_Parcel_LCL screen](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_screen.jpg)

Laya Parcel (LCL) —— _263_Laya_Parcel_LCL · 宽屏布局
![_263_Laya_Parcel_LCL wide](demos/screenshots/lazarus/_263_Laya_Parcel_LCL_wide.jpg)

Laya Aging (LCL) —— _264_Laya_Aging_LCL · 图表视图
![_264_Laya_Aging_LCL chart](demos/screenshots/lazarus/_264_Laya_Aging_LCL_chart.jpg)

Laya Aging (LCL) —— _264_Laya_Aging_LCL · 窄屏布局
![_264_Laya_Aging_LCL narrow](demos/screenshots/lazarus/_264_Laya_Aging_LCL_narrow.jpg)

Laya Aging (LCL) —— _264_Laya_Aging_LCL · 主界面
![_264_Laya_Aging_LCL screen](demos/screenshots/lazarus/_264_Laya_Aging_LCL_screen.jpg)

Laya Aging (LCL) —— _264_Laya_Aging_LCL · 宽屏布局
![_264_Laya_Aging_LCL wide](demos/screenshots/lazarus/_264_Laya_Aging_LCL_wide.jpg)

Laya Villa (LCL) —— _265_Laya_Villa_LCL · 图表视图
![_265_Laya_Villa_LCL chart](demos/screenshots/lazarus/_265_Laya_Villa_LCL_chart.jpg)

Laya Villa (LCL) —— _265_Laya_Villa_LCL · 窄屏布局
![_265_Laya_Villa_LCL narrow](demos/screenshots/lazarus/_265_Laya_Villa_LCL_narrow.jpg)

Laya Villa (LCL) —— _265_Laya_Villa_LCL · 主界面
![_265_Laya_Villa_LCL screen](demos/screenshots/lazarus/_265_Laya_Villa_LCL_screen.jpg)

Laya Villa (LCL) —— _265_Laya_Villa_LCL · 宽屏布局
![_265_Laya_Villa_LCL wide](demos/screenshots/lazarus/_265_Laya_Villa_LCL_wide.jpg)

Laya Return (LCL) —— _266_Laya_Return_LCL · 图表视图
![_266_Laya_Return_LCL chart](demos/screenshots/lazarus/_266_Laya_Return_LCL_chart.jpg)

Laya Return (LCL) —— _266_Laya_Return_LCL · 窄屏布局
![_266_Laya_Return_LCL narrow](demos/screenshots/lazarus/_266_Laya_Return_LCL_narrow.jpg)

Laya Return (LCL) —— _266_Laya_Return_LCL · 主界面
![_266_Laya_Return_LCL screen](demos/screenshots/lazarus/_266_Laya_Return_LCL_screen.jpg)

Laya Return (LCL) —— _266_Laya_Return_LCL · 宽屏布局
![_266_Laya_Return_LCL wide](demos/screenshots/lazarus/_266_Laya_Return_LCL_wide.jpg)

Laya Sku (LCL) —— _267_Laya_Sku_LCL · 图表视图
![_267_Laya_Sku_LCL chart](demos/screenshots/lazarus/_267_Laya_Sku_LCL_chart.jpg)

Laya Sku (LCL) —— _267_Laya_Sku_LCL · 窄屏布局
![_267_Laya_Sku_LCL narrow](demos/screenshots/lazarus/_267_Laya_Sku_LCL_narrow.jpg)

Laya Sku (LCL) —— _267_Laya_Sku_LCL · 主界面
![_267_Laya_Sku_LCL screen](demos/screenshots/lazarus/_267_Laya_Sku_LCL_screen.jpg)

Laya Sku (LCL) —— _267_Laya_Sku_LCL · 宽屏布局
![_267_Laya_Sku_LCL wide](demos/screenshots/lazarus/_267_Laya_Sku_LCL_wide.jpg)

Laya Machinery (LCL) —— _268_Laya_Machinery_LCL · 图表视图
![_268_Laya_Machinery_LCL chart](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_chart.jpg)

Laya Machinery (LCL) —— _268_Laya_Machinery_LCL · 窄屏布局
![_268_Laya_Machinery_LCL narrow](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_narrow.jpg)

Laya Machinery (LCL) —— _268_Laya_Machinery_LCL · 主界面
![_268_Laya_Machinery_LCL screen](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_screen.jpg)

Laya Machinery (LCL) —— _268_Laya_Machinery_LCL · 宽屏布局
![_268_Laya_Machinery_LCL wide](demos/screenshots/lazarus/_268_Laya_Machinery_LCL_wide.jpg)

Laya Oven (LCL) —— _269_Laya_Oven_LCL · 图表视图
![_269_Laya_Oven_LCL chart](demos/screenshots/lazarus/_269_Laya_Oven_LCL_chart.jpg)

Laya Oven (LCL) —— _269_Laya_Oven_LCL · 窄屏布局
![_269_Laya_Oven_LCL narrow](demos/screenshots/lazarus/_269_Laya_Oven_LCL_narrow.jpg)

Laya Oven (LCL) —— _269_Laya_Oven_LCL · 主界面
![_269_Laya_Oven_LCL screen](demos/screenshots/lazarus/_269_Laya_Oven_LCL_screen.jpg)

Laya Oven (LCL) —— _269_Laya_Oven_LCL · 宽屏布局
![_269_Laya_Oven_LCL wide](demos/screenshots/lazarus/_269_Laya_Oven_LCL_wide.jpg)

Laya Transfer (LCL) —— _270_Laya_Transfer_LCL · 图表视图
![_270_Laya_Transfer_LCL chart](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_chart.jpg)

Laya Transfer (LCL) —— _270_Laya_Transfer_LCL · 窄屏布局
![_270_Laya_Transfer_LCL narrow](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_narrow.jpg)

Laya Transfer (LCL) —— _270_Laya_Transfer_LCL · 主界面
![_270_Laya_Transfer_LCL screen](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_screen.jpg)

Laya Transfer (LCL) —— _270_Laya_Transfer_LCL · 宽屏布局
![_270_Laya_Transfer_LCL wide](demos/screenshots/lazarus/_270_Laya_Transfer_LCL_wide.jpg)

Laya Radar (LCL) —— _271_Laya_Radar_LCL · 图表视图
![_271_Laya_Radar_LCL chart](demos/screenshots/lazarus/_271_Laya_Radar_LCL_chart.jpg)

Laya Radar (LCL) —— _271_Laya_Radar_LCL · 窄屏布局
![_271_Laya_Radar_LCL narrow](demos/screenshots/lazarus/_271_Laya_Radar_LCL_narrow.jpg)

Laya Radar (LCL) —— _271_Laya_Radar_LCL · 主界面
![_271_Laya_Radar_LCL screen](demos/screenshots/lazarus/_271_Laya_Radar_LCL_screen.jpg)

Laya Radar (LCL) —— _271_Laya_Radar_LCL · 宽屏布局
![_271_Laya_Radar_LCL wide](demos/screenshots/lazarus/_271_Laya_Radar_LCL_wide.jpg)

Laya UsedCar (LCL) —— _272_Laya_UsedCar_LCL · 图表视图
![_272_Laya_UsedCar_LCL chart](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_chart.jpg)

Laya UsedCar (LCL) —— _272_Laya_UsedCar_LCL · 窄屏布局
![_272_Laya_UsedCar_LCL narrow](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_narrow.jpg)

Laya UsedCar (LCL) —— _272_Laya_UsedCar_LCL · 主界面
![_272_Laya_UsedCar_LCL screen](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_screen.jpg)

Laya UsedCar (LCL) —— _272_Laya_UsedCar_LCL · 宽屏布局
![_272_Laya_UsedCar_LCL wide](demos/screenshots/lazarus/_272_Laya_UsedCar_LCL_wide.jpg)

Laya CashFan (LCL) —— _273_Laya_CashFan_LCL · 图表视图
![_273_Laya_CashFan_LCL chart](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_chart.jpg)

Laya CashFan (LCL) —— _273_Laya_CashFan_LCL · 窄屏布局
![_273_Laya_CashFan_LCL narrow](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_narrow.jpg)

Laya CashFan (LCL) —— _273_Laya_CashFan_LCL · 主界面
![_273_Laya_CashFan_LCL screen](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_screen.jpg)

Laya CashFan (LCL) —— _273_Laya_CashFan_LCL · 宽屏布局
![_273_Laya_CashFan_LCL wide](demos/screenshots/lazarus/_273_Laya_CashFan_LCL_wide.jpg)

Laya Fulfill (LCL) —— _274_Laya_Fulfill_LCL · 图表视图
![_274_Laya_Fulfill_LCL chart](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_chart.jpg)

Laya Fulfill (LCL) —— _274_Laya_Fulfill_LCL · 窄屏布局
![_274_Laya_Fulfill_LCL narrow](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_narrow.jpg)

Laya Fulfill (LCL) —— _274_Laya_Fulfill_LCL · 主界面
![_274_Laya_Fulfill_LCL screen](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_screen.jpg)

Laya Fulfill (LCL) —— _274_Laya_Fulfill_LCL · 宽屏布局
![_274_Laya_Fulfill_LCL wide](demos/screenshots/lazarus/_274_Laya_Fulfill_LCL_wide.jpg)

Laya SupplyNet (LCL) —— _275_Laya_SupplyNet_LCL · 图表视图
![_275_Laya_SupplyNet_LCL chart](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_chart.jpg)

Laya SupplyNet (LCL) —— _275_Laya_SupplyNet_LCL · 窄屏布局
![_275_Laya_SupplyNet_LCL narrow](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_narrow.jpg)

Laya SupplyNet (LCL) —— _275_Laya_SupplyNet_LCL · 主界面
![_275_Laya_SupplyNet_LCL screen](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_screen.jpg)

Laya SupplyNet (LCL) —— _275_Laya_SupplyNet_LCL · 宽屏布局
![_275_Laya_SupplyNet_LCL wide](demos/screenshots/lazarus/_275_Laya_SupplyNet_LCL_wide.jpg)

Laya StoreSlope (LCL) —— _276_Laya_StoreSlope_LCL · 图表视图
![_276_Laya_StoreSlope_LCL chart](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_chart.jpg)

Laya StoreSlope (LCL) —— _276_Laya_StoreSlope_LCL · 窄屏布局
![_276_Laya_StoreSlope_LCL narrow](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_narrow.jpg)

Laya StoreSlope (LCL) —— _276_Laya_StoreSlope_LCL · 主界面
![_276_Laya_StoreSlope_LCL screen](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_screen.jpg)

Laya StoreSlope (LCL) —— _276_Laya_StoreSlope_LCL · 宽屏布局
![_276_Laya_StoreSlope_LCL wide](demos/screenshots/lazarus/_276_Laya_StoreSlope_LCL_wide.jpg)

Laya TernaryMix (LCL) —— _277_Laya_TernaryMix_LCL · 图表视图
![_277_Laya_TernaryMix_LCL chart](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_chart.jpg)

Laya TernaryMix (LCL) —— _277_Laya_TernaryMix_LCL · 窄屏布局
![_277_Laya_TernaryMix_LCL narrow](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_narrow.jpg)

Laya TernaryMix (LCL) —— _277_Laya_TernaryMix_LCL · 主界面
![_277_Laya_TernaryMix_LCL screen](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_screen.jpg)

Laya TernaryMix (LCL) —— _277_Laya_TernaryMix_LCL · 宽屏布局
![_277_Laya_TernaryMix_LCL wide](demos/screenshots/lazarus/_277_Laya_TernaryMix_LCL_wide.jpg)

Laya Fishbone (LCL) —— _278_Laya_Fishbone_LCL · 图表视图
![_278_Laya_Fishbone_LCL chart](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_chart.jpg)

Laya Fishbone (LCL) —— _278_Laya_Fishbone_LCL · 窄屏布局
![_278_Laya_Fishbone_LCL narrow](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_narrow.jpg)

Laya Fishbone (LCL) —— _278_Laya_Fishbone_LCL · 主界面
![_278_Laya_Fishbone_LCL screen](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_screen.jpg)

Laya Fishbone (LCL) —— _278_Laya_Fishbone_LCL · 宽屏布局
![_278_Laya_Fishbone_LCL wide](demos/screenshots/lazarus/_278_Laya_Fishbone_LCL_wide.jpg)

Laya EarnedValue (LCL) —— _279_Laya_EarnedValue_LCL · 图表视图
![_279_Laya_EarnedValue_LCL chart](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_chart.jpg)

Laya EarnedValue (LCL) —— _279_Laya_EarnedValue_LCL · 窄屏布局
![_279_Laya_EarnedValue_LCL narrow](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_narrow.jpg)

Laya EarnedValue (LCL) —— _279_Laya_EarnedValue_LCL · 主界面
![_279_Laya_EarnedValue_LCL screen](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_screen.jpg)

Laya EarnedValue (LCL) —— _279_Laya_EarnedValue_LCL · 宽屏布局
![_279_Laya_EarnedValue_LCL wide](demos/screenshots/lazarus/_279_Laya_EarnedValue_LCL_wide.jpg)

Laya Pareto (LCL) —— _280_Laya_Pareto_LCL · 图表视图
![_280_Laya_Pareto_LCL chart](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_chart.jpg)

Laya Pareto (LCL) —— _280_Laya_Pareto_LCL · 窄屏布局
![_280_Laya_Pareto_LCL narrow](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_narrow.jpg)

Laya Pareto (LCL) —— _280_Laya_Pareto_LCL · 主界面
![_280_Laya_Pareto_LCL screen](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_screen.jpg)

Laya Pareto (LCL) —— _280_Laya_Pareto_LCL · 宽屏布局
![_280_Laya_Pareto_LCL wide](demos/screenshots/lazarus/_280_Laya_Pareto_LCL_wide.jpg)

Laya Capability (LCL) —— _281_Laya_Capability_LCL · 图表视图
![_281_Laya_Capability_LCL chart](demos/screenshots/lazarus/_281_Laya_Capability_LCL_chart.jpg)

Laya Capability (LCL) —— _281_Laya_Capability_LCL · 窄屏布局
![_281_Laya_Capability_LCL narrow](demos/screenshots/lazarus/_281_Laya_Capability_LCL_narrow.jpg)

Laya Capability (LCL) —— _281_Laya_Capability_LCL · 主界面
![_281_Laya_Capability_LCL screen](demos/screenshots/lazarus/_281_Laya_Capability_LCL_screen.jpg)

Laya Capability (LCL) —— _281_Laya_Capability_LCL · 宽屏布局
![_281_Laya_Capability_LCL wide](demos/screenshots/lazarus/_281_Laya_Capability_LCL_wide.jpg)

Laya RocCurve (LCL) —— _282_Laya_RocCurve_LCL · 图表视图
![_282_Laya_RocCurve_LCL chart](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_chart.jpg)

Laya RocCurve (LCL) —— _282_Laya_RocCurve_LCL · 窄屏布局
![_282_Laya_RocCurve_LCL narrow](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_narrow.jpg)

Laya RocCurve (LCL) —— _282_Laya_RocCurve_LCL · 主界面
![_282_Laya_RocCurve_LCL screen](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_screen.jpg)

Laya RocCurve (LCL) —— _282_Laya_RocCurve_LCL · 宽屏布局
![_282_Laya_RocCurve_LCL wide](demos/screenshots/lazarus/_282_Laya_RocCurve_LCL_wide.jpg)

Laya Bullet (LCL) —— _283_Laya_Bullet_LCL · 图表视图
![_283_Laya_Bullet_LCL chart](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_chart.jpg)

Laya Bullet (LCL) —— _283_Laya_Bullet_LCL · 窄屏布局
![_283_Laya_Bullet_LCL narrow](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_narrow.jpg)

Laya Bullet (LCL) —— _283_Laya_Bullet_LCL · 主界面
![_283_Laya_Bullet_LCL screen](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_screen.jpg)

Laya Bullet (LCL) —— _283_Laya_Bullet_LCL · 宽屏布局
![_283_Laya_Bullet_LCL wide](demos/screenshots/lazarus/_283_Laya_Bullet_LCL_wide.jpg)

Laya Dumbbell (LCL) —— _284_Laya_Dumbbell_LCL · 图表视图
![_284_Laya_Dumbbell_LCL chart](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_chart.jpg)

Laya Dumbbell (LCL) —— _284_Laya_Dumbbell_LCL · 窄屏布局
![_284_Laya_Dumbbell_LCL narrow](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_narrow.jpg)

Laya Dumbbell (LCL) —— _284_Laya_Dumbbell_LCL · 主界面
![_284_Laya_Dumbbell_LCL screen](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_screen.jpg)

Laya Dumbbell (LCL) —— _284_Laya_Dumbbell_LCL · 宽屏布局
![_284_Laya_Dumbbell_LCL wide](demos/screenshots/lazarus/_284_Laya_Dumbbell_LCL_wide.jpg)

Laya Cusum (LCL) —— _285_Laya_Cusum_LCL · 图表视图
![_285_Laya_Cusum_LCL chart](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_chart.jpg)

Laya Cusum (LCL) —— _285_Laya_Cusum_LCL · 窄屏布局
![_285_Laya_Cusum_LCL narrow](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_narrow.jpg)

Laya Cusum (LCL) —— _285_Laya_Cusum_LCL · 主界面
![_285_Laya_Cusum_LCL screen](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_screen.jpg)

Laya Cusum (LCL) —— _285_Laya_Cusum_LCL · 宽屏布局
![_285_Laya_Cusum_LCL wide](demos/screenshots/lazarus/_285_Laya_Cusum_LCL_wide.jpg)

Laya Beeswarm (LCL) —— _286_Laya_Beeswarm_LCL · 图表视图
![_286_Laya_Beeswarm_LCL chart](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_chart.jpg)

Laya Beeswarm (LCL) —— _286_Laya_Beeswarm_LCL · 窄屏布局
![_286_Laya_Beeswarm_LCL narrow](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_narrow.jpg)

Laya Beeswarm (LCL) —— _286_Laya_Beeswarm_LCL · 主界面
![_286_Laya_Beeswarm_LCL screen](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_screen.jpg)

Laya Beeswarm (LCL) —— _286_Laya_Beeswarm_LCL · 宽屏布局
![_286_Laya_Beeswarm_LCL wide](demos/screenshots/lazarus/_286_Laya_Beeswarm_LCL_wide.jpg)

Laya QQPlot (LCL) —— _287_Laya_QQPlot_LCL · 图表视图
![_287_Laya_QQPlot_LCL chart](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_chart.jpg)

Laya QQPlot (LCL) —— _287_Laya_QQPlot_LCL · 窄屏布局
![_287_Laya_QQPlot_LCL narrow](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_narrow.jpg)

Laya QQPlot (LCL) —— _287_Laya_QQPlot_LCL · 主界面
![_287_Laya_QQPlot_LCL screen](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_screen.jpg)

Laya QQPlot (LCL) —— _287_Laya_QQPlot_LCL · 宽屏布局
![_287_Laya_QQPlot_LCL wide](demos/screenshots/lazarus/_287_Laya_QQPlot_LCL_wide.jpg)

Laya ValueStream (LCL) —— _288_Laya_ValueStream_LCL · 图表视图
![_288_Laya_ValueStream_LCL chart](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_chart.jpg)

Laya ValueStream (LCL) —— _288_Laya_ValueStream_LCL · 窄屏布局
![_288_Laya_ValueStream_LCL narrow](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_narrow.jpg)

Laya ValueStream (LCL) —— _288_Laya_ValueStream_LCL · 主界面
![_288_Laya_ValueStream_LCL screen](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_screen.jpg)

Laya ValueStream (LCL) —— _288_Laya_ValueStream_LCL · 宽屏布局
![_288_Laya_ValueStream_LCL wide](demos/screenshots/lazarus/_288_Laya_ValueStream_LCL_wide.jpg)

Laya Sankey (LCL) —— _289_Laya_Sankey_LCL · 图表视图
![_289_Laya_Sankey_LCL chart](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_chart.jpg)

Laya Sankey (LCL) —— _289_Laya_Sankey_LCL · 窄屏布局
![_289_Laya_Sankey_LCL narrow](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_narrow.jpg)

Laya Sankey (LCL) —— _289_Laya_Sankey_LCL · 主界面
![_289_Laya_Sankey_LCL screen](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_screen.jpg)

Laya Sankey (LCL) —— _289_Laya_Sankey_LCL · 宽屏布局
![_289_Laya_Sankey_LCL wide](demos/screenshots/lazarus/_289_Laya_Sankey_LCL_wide.jpg)

Laya DefectNet (LCL) —— _290_Laya_DefectNet_LCL · 图表视图
![_290_Laya_DefectNet_LCL chart](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_chart.jpg)

Laya DefectNet (LCL) —— _290_Laya_DefectNet_LCL · 窄屏布局
![_290_Laya_DefectNet_LCL narrow](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_narrow.jpg)

Laya DefectNet (LCL) —— _290_Laya_DefectNet_LCL · 主界面
![_290_Laya_DefectNet_LCL screen](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_screen.jpg)

Laya DefectNet (LCL) —— _290_Laya_DefectNet_LCL · 宽屏布局
![_290_Laya_DefectNet_LCL wide](demos/screenshots/lazarus/_290_Laya_DefectNet_LCL_wide.jpg)

Laya ClusterMap (LCL) —— _291_Laya_ClusterMap_LCL · 图表视图
![_291_Laya_ClusterMap_LCL chart](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_chart.jpg)

Laya ClusterMap (LCL) —— _291_Laya_ClusterMap_LCL · 窄屏布局
![_291_Laya_ClusterMap_LCL narrow](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_narrow.jpg)

Laya ClusterMap (LCL) —— _291_Laya_ClusterMap_LCL · 主界面
![_291_Laya_ClusterMap_LCL screen](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_screen.jpg)

Laya ClusterMap (LCL) —— _291_Laya_ClusterMap_LCL · 宽屏布局
![_291_Laya_ClusterMap_LCL wide](demos/screenshots/lazarus/_291_Laya_ClusterMap_LCL_wide.jpg)

Laya Violin (LCL) —— _292_Laya_Violin_LCL · 图表视图
![_292_Laya_Violin_LCL chart](demos/screenshots/lazarus/_292_Laya_Violin_LCL_chart.jpg)

Laya Violin (LCL) —— _292_Laya_Violin_LCL · 窄屏布局
![_292_Laya_Violin_LCL narrow](demos/screenshots/lazarus/_292_Laya_Violin_LCL_narrow.jpg)

Laya Violin (LCL) —— _292_Laya_Violin_LCL · 主界面
![_292_Laya_Violin_LCL screen](demos/screenshots/lazarus/_292_Laya_Violin_LCL_screen.jpg)

Laya Violin (LCL) —— _292_Laya_Violin_LCL · 宽屏布局
![_292_Laya_Violin_LCL wide](demos/screenshots/lazarus/_292_Laya_Violin_LCL_wide.jpg)

Laya Euler (LCL) —— _293_Laya_Euler_LCL · 图表视图
![_293_Laya_Euler_LCL chart](demos/screenshots/lazarus/_293_Laya_Euler_LCL_chart.jpg)

Laya Euler (LCL) —— _293_Laya_Euler_LCL · 窄屏布局
![_293_Laya_Euler_LCL narrow](demos/screenshots/lazarus/_293_Laya_Euler_LCL_narrow.jpg)

Laya Euler (LCL) —— _293_Laya_Euler_LCL · 主界面
![_293_Laya_Euler_LCL screen](demos/screenshots/lazarus/_293_Laya_Euler_LCL_screen.jpg)

Laya Euler (LCL) —— _293_Laya_Euler_LCL · 宽屏布局
![_293_Laya_Euler_LCL wide](demos/screenshots/lazarus/_293_Laya_Euler_LCL_wide.jpg)

Laya FanChart (LCL) —— _294_Laya_FanChart_LCL · 图表视图
![_294_Laya_FanChart_LCL chart](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_chart.jpg)

Laya FanChart (LCL) —— _294_Laya_FanChart_LCL · 窄屏布局
![_294_Laya_FanChart_LCL narrow](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_narrow.jpg)

Laya FanChart (LCL) —— _294_Laya_FanChart_LCL · 主界面
![_294_Laya_FanChart_LCL screen](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_screen.jpg)

Laya FanChart (LCL) —— _294_Laya_FanChart_LCL · 宽屏布局
![_294_Laya_FanChart_LCL wide](demos/screenshots/lazarus/_294_Laya_FanChart_LCL_wide.jpg)

Laya ParCoord (LCL) —— _295_Laya_ParCoord_LCL · 图表视图
![_295_Laya_ParCoord_LCL chart](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_chart.jpg)

Laya ParCoord (LCL) —— _295_Laya_ParCoord_LCL · 窄屏布局
![_295_Laya_ParCoord_LCL narrow](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_narrow.jpg)

Laya ParCoord (LCL) —— _295_Laya_ParCoord_LCL · 主界面
![_295_Laya_ParCoord_LCL screen](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_screen.jpg)

Laya ParCoord (LCL) —— _295_Laya_ParCoord_LCL · 宽屏布局
![_295_Laya_ParCoord_LCL wide](demos/screenshots/lazarus/_295_Laya_ParCoord_LCL_wide.jpg)

Laya TreeMap (LCL) —— _296_Laya_TreeMap_LCL · 图表视图
![_296_Laya_TreeMap_LCL chart](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_chart.jpg)

Laya TreeMap (LCL) —— _296_Laya_TreeMap_LCL · 窄屏布局
![_296_Laya_TreeMap_LCL narrow](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_narrow.jpg)

Laya TreeMap (LCL) —— _296_Laya_TreeMap_LCL · 主界面
![_296_Laya_TreeMap_LCL screen](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_screen.jpg)

Laya TreeMap (LCL) —— _296_Laya_TreeMap_LCL · 宽屏布局
![_296_Laya_TreeMap_LCL wide](demos/screenshots/lazarus/_296_Laya_TreeMap_LCL_wide.jpg)

Laya AcfDiag (LCL) —— _297_Laya_AcfDiag_LCL · 图表视图
![_297_Laya_AcfDiag_LCL chart](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_chart.jpg)

Laya AcfDiag (LCL) —— _297_Laya_AcfDiag_LCL · 窄屏布局
![_297_Laya_AcfDiag_LCL narrow](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_narrow.jpg)

Laya AcfDiag (LCL) —— _297_Laya_AcfDiag_LCL · 主界面
![_297_Laya_AcfDiag_LCL screen](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_screen.jpg)

Laya AcfDiag (LCL) —— _297_Laya_AcfDiag_LCL · 宽屏布局
![_297_Laya_AcfDiag_LCL wide](demos/screenshots/lazarus/_297_Laya_AcfDiag_LCL_wide.jpg)

Laya Waterfall (LCL) —— _298_Laya_Waterfall_LCL · 图表视图
![_298_Laya_Waterfall_LCL chart](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_chart.jpg)

Laya Waterfall (LCL) —— _298_Laya_Waterfall_LCL · 窄屏布局
![_298_Laya_Waterfall_LCL narrow](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_narrow.jpg)

Laya Waterfall (LCL) —— _298_Laya_Waterfall_LCL · 主界面
![_298_Laya_Waterfall_LCL screen](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_screen.jpg)

Laya Waterfall (LCL) —— _298_Laya_Waterfall_LCL · 宽屏布局
![_298_Laya_Waterfall_LCL wide](demos/screenshots/lazarus/_298_Laya_Waterfall_LCL_wide.jpg)

Laya Calendar (LCL) —— _299_Laya_Calendar_LCL · 图表视图
![_299_Laya_Calendar_LCL chart](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_chart.jpg)

Laya Calendar (LCL) —— _299_Laya_Calendar_LCL · 窄屏布局
![_299_Laya_Calendar_LCL narrow](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_narrow.jpg)

Laya Calendar (LCL) —— _299_Laya_Calendar_LCL · 主界面
![_299_Laya_Calendar_LCL screen](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_screen.jpg)

Laya Calendar (LCL) —— _299_Laya_Calendar_LCL · 宽屏布局
![_299_Laya_Calendar_LCL wide](demos/screenshots/lazarus/_299_Laya_Calendar_LCL_wide.jpg)

Laya Survival (LCL) —— _300_Laya_Survival_LCL · 图表视图
![_300_Laya_Survival_LCL chart](demos/screenshots/lazarus/_300_Laya_Survival_LCL_chart.jpg)

Laya Survival (LCL) —— _300_Laya_Survival_LCL · 窄屏布局
![_300_Laya_Survival_LCL narrow](demos/screenshots/lazarus/_300_Laya_Survival_LCL_narrow.jpg)

Laya Survival (LCL) —— _300_Laya_Survival_LCL · 主界面
![_300_Laya_Survival_LCL screen](demos/screenshots/lazarus/_300_Laya_Survival_LCL_screen.jpg)

Laya Survival (LCL) —— _300_Laya_Survival_LCL · 宽屏布局
![_300_Laya_Survival_LCL wide](demos/screenshots/lazarus/_300_Laya_Survival_LCL_wide.jpg)

---

## 作者

老张（PassByYou888）— 2026。仓库与反馈：<https://github.com/PassByYou888/LayaForPascal>。
