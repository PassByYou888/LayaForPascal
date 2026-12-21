# 构建与验证记录

## 1. 源码导出

- 配置：`source-data/codebuilder/LayaForPascal.code_cfg`（6 条规则）。
- 结果：`files selected 377 / files copied 204 / files patched 172 / files verified 208 / directives ok 172 / directives bad 0 / errors 0 / RESULT SUCCESS`。
- 导出树：`src/` 8 个 Laya 单元；`dep/` 含 220 编译单元、150 个 `.inc` 片段、2 个 `.obj`、2 个 `.RES`、2 个 `.rc` 与 2 个 `.zFont` 字体资产。
- `Z.AES.pas`、`Z.Int128.pas` 采用 Z-H265 clean-room 替换源，不从母体旧版复制。

## 2. 演示归集

- Lazarus：来自原 `LayaPascal_Demo`（125 个 LCL 工程，`Common` 7 单元），去掉 `Binary/`、`Temp/`、旧表格型 README/LEDGER。
- Delphi：来自原 `LayaPascal_Demo`（125 工程：123 VCL、1 FMX、1 LCL；`Common` 8 单元），同样去掉构建产物与旧表格型文档。
- 两套 demo 目录均保留编号 176–300，逐台工程入口真实存在；新导航页仅列工程，截图统一放在根 README 图库。
- 617 个 `.png` 命名文件（Lazarus 435、Delphi 182；其中 500 个为真实 PNG，117 个扩展名为 `.png` 但文件头为 BMP）全部由 MemoryRaster 版 `png2jpg` 以质量 50 转 JPG，输出至 `demos/screenshots/lazarus` 与 `demos/screenshots/delphi`；原 PNG 不进入仓库。

## 3. PascalMake 工程生成

- 脚本：`demos/pmmake.pms`；`defaults` 设为 optimize 2、debuginfo on、modes Debug/Release、defaultmode Release、platforms win64。
- 生成结果：`pmmake demos\pmmake.pms` 输出 `projects=250 dproj=124 lpi=126 failed=0 warnings=0`。
- 所有工程只写相对搜索路径 `.`、`Common`、`..\src`、`..\dep`；输出目录 `Binary/` 与中间目录 `..\Temp\dcu` 由 `.gitignore` 排除。
- FMX 工程 `_177_Laya_Moderation_FMX` 的 `FrameworkType` 经回读确认为 `FMX`；`_179_Laya_Health_LCL` 由显式 project 块以 Lazarus LCL 生成。

## 4. 编译验证

- 基线全量编译（`--mode=Release`）：Lazarus `pmmake demos\pmmake.pms --build-tree=demos\lazarus --jobs=8 --mode=Release --target=lpi` 得到 `tree=125 ok=125 failed=0 skipped=0 jobs=8 elapsed=640.4s`；Delphi 套件 `pmmake demos\pmmake.pms --build-tree=demos\delphi --jobs=6 --mode=Release --target=both` 得到 `tree=125 ok=125 failed=0 skipped=0 jobs=6 elapsed=419.5s`。Delphi 套件含 123 个 VCL `.dproj`、1 个 FMX `.dproj` 与 1 个 Lazarus LCL `.lpi`。
- 随后为 44 个第三方/派生源文件（`Z.JLS.*`、`Z.MemoryRaster.JPEG.*`、`Z.MemoryRaster.WEBP.*`、`Z.Learn.NLOPT*`、LingoFuse 4 单元、`Z.MD5.pas`、Blowfish/Serpent 片段）前置版权与许可头，并再次全量编译验证：Lazarus `tree=125 ok=125 failed=0 skipped=0 jobs=8 elapsed=248.7s`；Delphi 套件 `tree=125 ok=125 failed=0 skipped=0 jobs=6 elapsed=406.7s`；两次全量 Release 编译共 500 个工程全部通过，0 失败。
- 首次 Delphi 构建曾发现 `_179_Laya_Health_LCL` 的显式 `project` 块使用 `${project}` 宏导致 `UnitOutputDirectory` 展开失败；已改为显式相对目录 `..\..\Temp\dcu\_179_Laya_Health_LCL`，单独用 `lazbuild -B --bm=Release` 验证通过后重跑，得到上述 125/125。

## 5. 截图与文档校核

- 617 张 JPG 全部可解码为 JFIF/JPEG，尺寸与源图一致，文件头抽检通过。
- 根 `README.md` 与 `README_en.md` 直接嵌入全部 617 张截图且每张仅引用一次；每张图片上方一行说明；`demos/README*` 与 `docs/README*` 不重复嵌图。
- 所有 Markdown 经过 `check_md_layout.ps1` 扫描：禁表格、禁制表符/字符框线、禁 ASCII 拼图；需要图示时不用表格。
- 本地链接与锚点检查为 0 断链；文本文件统一 UTF-8（无 BOM）+ CRLF（许可文本与二进制按属性保留）。

## 6. 授权与第三方审计

- 逐项归属见 `THIRD_PARTY_NOTICES.md`；许可全文在 `LICENSES/`；`dep/README*.md` 明确依赖闭包不是全部原创。
- 已采用洁净版 AES/Int128；仍保留的字体、Serpent 与部分历史实现残余风险已在 README 与 notices 中披露。

## 7. Laya Python/C++ 接口修复与双后端实测（2026-12-21）

- Python 源树（`<build-workspace>`）：补齐缺失 checkpoint 文件检测（7 个必需文件）、共享上级 `models/` 回退、可移植依赖提示；`laya.py --health` 与 `--selftest` 真实推理通过（`rc=0`，输出 `refund p=0.997` 等）。实测硬链接三套权重后删除 `laya-multilingual` 的 `config.json`/`configuration.json`，`Engine._ensure_models()` 自动从 ModelScope 补齐并恢复三套 checkpoint。
- Python LingoFuse 服务：`selftest_lf.py` 调用 `laya.echo/catalog/route/predict`（冷 7710 ms、热 384 ms）全部 `ok`。
- C++ 源树（`<build-workspace>`）：`lf_service.cpp` 支持扁平/嵌套模型布局并向上 8 层发现 `models/`，`main.cpp` 优先扁平 `laya-<variant>`，`download_model.py` 新增 `--layout nested|flat`。重编 `laya-lf-service.exe` 与 `laya-cli.exe` 后，扁平模型目录服务 `health/predict` 与 CLI 推理均通过；下载器嵌套/扁平 `--check` 三套全 `ready`。
- 主工程（`<temp>\LayaForPascal`）：同步上述接口修改；根 `download_models.py` 默认共享 `<repo>/models`，对共享测试模型 `--check` 返回 0；`README.md`/`README_en.md` 写明 C++（追求效率/GPU，自行编译）与 Python（纯 CPU 最快，需装 Python 附加库见 Laya 文档）选择，并补 Demo 编译/运行支撑说明。
- 运行支撑：新增 `demos/runtime/`（`LingoFuse64.dll`、`z_ipc_64.dll`、`mimalloc64.dll`、`mimalloc-redirect.dll`、`copy_runtime.ps1/.cmd`）与对应许可文本；执行拷贝脚本到两套 `Binary/` 后，示例 `_176_Laya_Triage_LCL.exe -selftest` 与 `_176_Laya_Triage_VCL.exe -selftest` 分别在 Python 服务和 C++ 服务下实测 `exit=0`，日志含 5 条预测并生成运行截图。
- 全量编译复核：`pmmake` 重新生成 250 工程 `failed=0`；Lazarus Release `tree=125 ok=125 failed=0 elapsed=125.2s`；Delphi 套件 Release `tree=125 ok=125 failed=0 elapsed=390.5s`。合计 250 台 Demo 全通过。
