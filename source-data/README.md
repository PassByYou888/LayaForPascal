# source-data — 构建与改写数据源

本目录保存把 Laya 从母体工作盘导出为独立仓库时实际使用的配置与任务单，方便复查文件来源、导出规则、保留原命名的决定以及重跑方法。

## codebuilder/

- `codebuilder/LayaForPascal.code_cfg` — SourceCodeBuilderTool 导出配置，共 6 条规则：
  - 规则 1：`<core-lib>\Laya` 根 `*.pas` → `src/`（8 个 Laya 核心单元）。
  - 规则 2：`<core-lib>\zAI_Key\SourceCodeBuilderTool\Z-Chart_ReplaceCode` 的 `Z.AES.pas`、`Z.Int128.pas` → `dep/`（洁净替换源，优先于 `<core-lib>` 根同名旧版）。
  - 规则 3：`<lingofuse-root>\pascal` 的 4 个桥接单元 → `dep/`。
  - 规则 4：`<core-lib>\Render` 的闭包单元、片段、字体资源与 `.RES`/`.rc`/`.zFont` → `dep/`。
  - 规则 5：`<core-lib>\Learn` 的闭包单元与 `Z.Learn.*.inc` → `dep/`。
  - 规则 6：`<core-lib>` 根闭包 `*.pas;*.inc;*.obj` → `dep/`（排除 `Z.AES.pas`、`Z.Int128.pas`）。
- 配置中的 `Output_Path` 是构建机的暂存目录 `<temp>\LayaForPascal`；复现时请改为空的本地目录，使用 `--config ... --check-config` 与 `--dry-run` 先校验再执行。
- 本次运行摘要：`files selected 377 / files copied 204 / files patched 172 / files verified 208 / directives ok 172 / directives bad 0 / errors 0 / RESULT SUCCESS`。
- `LayaForPascal.code_cfg` 中保留了构建时的绝对母盘路径，这是 CodeBuilder 数据源的正常形态；运行前请按本机母库位置调整。

## pascal-unit-rewriter/

- `job.json` — `pascal-unit-rewrite/v1` 空规则任务单。Laya 核心单元本身已是 `Laya.*` 命名空间，两个 demo 套件的公共单元也使用 `Laya.*`；用户未指定新前缀，按命名权归人类规则不做改名。
- 已用 `PascalRewriteModelCli.exe validate` 与 `build` 校验空规则任务单并生成工作区与执行模型（`LayaForPascal.OX2`、`LayaForPascal_Model.OX2`，validate 输出 `VALIDATION_OK`、build 输出 `BUILD_OK`、`stats: define=0 unit=0 pattern=0 custom=0`）；因规则为空，未对源码树运行会改写文件的 PRP 步骤，源码保持原名。工程文件由 `demos/pmmake.pms` 重新生成并第二次全量编译验证。若将来需要改名，可把规则填入 `job.json`，重建 `_Model.OX2` 后执行 PRP。
- 历史与决定记录见仓库 `docs/build-and-verify.md`。

## 与母体的差异

- `src/`：8 个 `Laya.*.pas` 为母体逐字节副本；CodeBuilder 只做换行与 include 规范化。
- `dep/`：369 个文件（含字体/资源），除 `Z.AES.pas`、`Z.Int128.pas` 替换为洁净版外，其余为母体闭包副本；CodeBuilder 只对齐 `Z.Define.inc` 相对路径。
- `demos/`：从 `<demos>\LayaPascal_Demo` 与 `<demos>\LayaPascal_Demo` 去掉 `Binary/`、`Temp/` 后归集；旧 README/LEDGER 不再原样放入（其表格与绝对路径不符合发布规范），改由生成的导航页和根 README 截图图库取代；新增统一 `demos/pmmake.pms` 并重新生成 250 个工程文件。
- 截图：617 个原始截图文件（`.png` 命名，其中 117 个实际文件头为 BMP）全部转换为 JPG（质量 50），不再保留 PNG；转换器为自编 MemoryRaster `png2jpg`。
