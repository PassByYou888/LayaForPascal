# LayaForPascal 平台、编译器与兼容性统一规范

> 适用项目：`LayaForPascal`（GitHub：`PassByYou888/LayaForPascal`）
> 规范版本：Z 系 GitHub 开源项目《平台与编译器兼容性统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `cca2ee6`（整理前 HEAD）；证据来自仓库 README、`docs/`、`THIRD_PARTY_NOTICES.md` 与本次文件扫描。

## 1. 规范摘要

- 项目定位：Object Pascal 决策引擎客户端 + 250 台演示；附 Python / C++ Laya 后端
- 实现语言：Object Pascal（Pascal 客户端/演示）；Python 3（Python 后端）；C++17 与 CMake（C++ 后端）
- 已验证平台与编译器：见第 3 节（只列仓库有记录者）。
- 源码设计或可移植目标：1 条，见第 4 节。
- 明确不支持或未实测：2 条，见第 4 节。
- 统一结论：Windows x64 上 Delphi 37 与 Lazarus 4.8/FPC 3.2.2 全量编译 250/250；Python/C++ 后端只有 Windows 构建路径；其他平台未验证。

## 2. 兼容性分级图例

- L1 运行级验证：已在目标 OS/CPU 上编译并实际运行测试、演示或自测通过。
- L2 编译级验证：已在目标 OS/CPU 上编译链接通过，但未运行或仅少量运行。
- L3 源码可用、未记录实测：源码或构建脚本面向该目标，但仓库内没有可核实的构建/运行记录；对外不宣称已支持。
- L4 明确不支持/不适用：编译期拒绝、文档明确不支持或不在项目职责范围。

## 3. 已验证环境

- Pascal 客户端与演示：Windows x64；Delphi Studio 37.0 与 Lazarus 4.8 / FPC 3.2.2（Release）。Lazarus 125/125、Delphi 套件 125/125 全量编译通过（含 123 VCL、1 FMX、1 LCL）；补齐 44 个第三方/派生文件许可头后再次编译 250/250 通过。
- Python 后端：Windows x64 + Python 3.10+（实测 3.14），安装 torch、transformers、safetensors、huggingface_hub、numpy、vegaml、cryptography 后运行。
- C++ 后端：Windows 构建脚本 `build_cpu.ps1` / `build_cuda.ps1`，依赖 VS2022 C++、CMake、ICU；启用 CUDA 时另需 NVIDIA 驱动与 CUDA Toolkit。

## 4. 源码设计目标、未验证平台与不支持项

源码设计或可移植目标：

- Python 与 C++ 后端宣称可运行于 Windows x64；Linux/macOS 的 Laya 后端与 Pascal 工程未在仓库验证。

未验证或明确不支持：

- Linux、macOS、移动端上的 Pascal 客户端与演示：未验证。
- 无法加载 LingoFuse 原生库的受限平台（iOS/Android/WASM/嵌入式）不能作为 LingoFuse Service；本仓库未提供对应移动端方案。

## 5. 编译器、语言模式与构建链

- Pascal：Delphi Studio 37.0 或 Lazarus 4.8 / FPC 3.2.2；工程文件可由已提交的 `.dproj`/`.lpi` 直接打开，可选 pmmake 1.1 重新生成。
- Python：3.10+；C++：VS2022 C++ 工具链 + CMake + ICU，CUDA 可选。
- 编译期依赖闭包在 `dep/`：220 个编译单元、150 个 `.inc` 与 4 个资源/目标文件；不依赖全局单元路径。

## 6. 运行时与外部依赖

- Pascal 演示运行前需执行 `demos\runtime\copy_runtime.cmd`，把 `LingoFuse64.dll`、`z_ipc_64.dll`、`mimalloc64.dll`、`mimalloc-redirect.dll` 放到可执行文件同目录。
- 在线预测前需启动 Python 或 C++ 的 `laya-lf-service` 并监听 `ipc:laya_service`；离线自测可加 `-selftest`。
- 模型权重不随仓库分发，首次运行或执行 `download_models.py` 时从 ModelScope 下载。

## 7. 兼容性边界与已知限制

- 仅做编译与离线自测路径验证，不声称覆盖所有模型/服务版本或所有交互路径的人工验收。
- Pascal 端只在 Windows x64 验证；Linux/macOS 未验证。
- `dep/` 只是编译依赖闭包，不代表完整 Z 平台发行；未纳入视频/音频编解码器、FFmpeg、MiniAudio、BASS、数据库服务器体系。

## 8. 构建与验证入口

- Pascal：`pmmake demos\pmmake.pms` 可选；Lazarus 执行 `pmmake demos\pmmake.pms --build-tree=demos\lazarus --jobs=8 --mode=Release --target=lpi`；Delphi 先 `call "<Studio>\bin\rsvars.bat"`，再执行 `pmmake ... --target=dproj`。
- Python：在仓库根执行 `python download_models.py --target python` 补齐模型，再按 README 启动 `python/` 服务。
- C++：进入 `cpp/` 按 `cpp/BUILD_LF.md`，用 `build_cpu.ps1` 或 `build_cuda.ps1` 构建。

## 9. 复核记录与维护规则

- 本文件整理日期：2026-12-21；整理前基线提交：`cca2ee6`。
- 本次整理只新增说明文档，不改动源码、工程文件或构建脚本，不把 L2/L3 结论升级为运行级验证。
- 若在目标平台完成真实运行验证，请补充：OS 与版本、CPU 架构、编译器与版本、构建命令、运行或自测结果、日期，再把相应目标从 L2/L3 上调。
- 新增目标平台、编译器版本或条件编译分支时，须同步更新本文件与 README；若只记录理论可移植性，必须明确标注 L3 而非“已支持”。
