# 演示与示例

本目录收录 Laya 决策引擎的 250 个可编译示例：Lazarus LCL 125 台（编号 176–300）与 Delphi 套件 125 台（Delphi VCL 123 台、Delphi FMX 1 台、随套件交付的 Lazarus LCL 1 台，编号同样为 176–300）。Lazarus 套件来自原 `LayaPascal_Demo` 的 LCL 移植工程，Delphi 套件来自原始 VCL/FMX/LCL 工程。

- [Lazarus LCL 套件](lazarus/README.md) — 125 个 `.lpi` 工程，共享 `lazarus/Common` 7 个演示辅助单元。
- [Delphi VCL/FMX/LCL 套件](delphi/README.md) — 125 个工程（124 个 `.dpr` + 1 个随套件交付的 `.lpr`），共享 `delphi/Common` 8 个演示辅助单元。
- [统一构建脚本](pmmake.pms) — 生成并编译 250 个工程；`lazbuild` 与 `msbuild` 均由这个脚本驱动，不依赖全局库路径。
- 截图：617 张 PNG 已全部按质量 50 转换为 JPG，集中在仓库根目录 [`README.md`](../README.md) 与 [`README_en.md`](../README_en.md) 的文末图库，逐张附说明并直接嵌入；本目录 README 只做工程导航，不重复嵌图。

构建（在仓库根目录执行，要求 Windows x64、Lazarus 4.8 / FPC 3.2.2 与 Delphi Studio 37.0）：

```text
pmmake demos\pmmake.pms
pmmake demos\pmmake.pms --build-tree=demos\lazarus --jobs=8 --mode=Release --target=lpi
pmmake demos\pmmake.pms --build-tree=demos\delphi --jobs=6 --mode=Release --target=dproj
```

说明：Delphi 套件里的 `_179_Laya_Health_LCL` 是 Lazarus LCL 工程，在 `demos/pmmake.pms` 中以单独的项目块声明，仍归入 `demos/delphi` 保持原始交付编号与目录。demo 中需要连接 `laya-lf-service` 的按钮仅用于在线判定；`-selftest` 离线自测不依赖推理服务。
