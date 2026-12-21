# LayaForPascal 许可协议统一说明

> 适用项目：`LayaForPascal`（GitHub：`PassByYou888/LayaForPascal`）
> 规范版本：Z 系 GitHub 开源项目《许可协议统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `cca2ee6`（整理前 HEAD）；本文件只汇总许可事实，不替代根 `LICENSE` 与第三方许可原文，也不构成法律意见。

## 1. 结论速览

- 项目定位：Object Pascal 决策引擎客户端 + 250 台演示；附 Python / C++ Laya 后端
- 根许可：**MIT（原创引擎、演示与文档）；`dep/` 第三方组件保留各自原许可**
- SPDX 标识：`MIT`
- 版权归属：Copyright (c) 2026 老张（PassByYou888）；第三方/派生文件版权见文件头与 `THIRD_PARTY_NOTICES.md`
- 根许可全文：`LICENSE`（MIT）；第三方全文在 `LICENSES/`
- 第三方材料登记：`THIRD_PARTY_NOTICES.md` 逐项清单 + `LICENSES/` 许可全文
- 许可结构：MIT 主许可 + 随仓第三方/派生组件原许可（已登记并附全文）
- 商业分发关注度：**中**。核心原创部分为 MIT，但 `dep/` 不是全部原创；字体、Serpent 与部分历史密码/统计实现仍属残余风险。

## 2. 原创部分与许可范围

Laya Pascal 引擎、8 个核心客户端单元、250 台演示、`python/` 与 `cpp/` 中的作者原创整合代码及文档，按根目录 MIT 发布；`dep/` 是编译依赖闭包，其中第三方/派生文件不因根 MIT 而改为 MIT。

## 3. 第三方组件与派生来源

- 图形与图像：AGG 2.4 / AggPasMod（AGG 2.4 Public License）、IJG JPEG（IJG License）、pascal_jls（MIT）、CharLS 参考（BSD-3-Clause）、libwebp 派生（BSD-3-Clause，Google）。
- 基础与数值：JsonDataObjects（MIT，Andreas Hausladen）、mbed TLS Blowfish（Apache-2.0，ARM Limited）、FastMD5 / MD5_Transform-x64（MPL-2.0 或 LGPL-3.0-or-later，本仓库按 LGPL-3.0-or-later 使用）、NLopt 2.8.0 移植（主体 MIT 风格，Luksan 子算法 LGPL-2.1-or-later）。
- 运行时与桥接：LingoFuse 运行时（MIT）、Microsoft mimalloc（MIT）；演示运行需要 `LingoFuse64.dll`、`z_ipc_64.dll`、`mimalloc64.dll` 等。
- 已整改：`Z.AES.pas` 与 `Z.Int128.pas` 采用洁净实现，替代母体旧版来源不明代码。

## 4. 非代码资产、预编译产物与外部依赖

- 内置位图字体资源 `MemoryRaster_DefaultFont.RES`、`MemoryRaster_LargeFont.RES` 及对应 `.rc`/`.zFont`：原始字体名称与许可未留档（残余风险）。
- 617 张演示截图、demos 与 Python/C++ 模型下载脚本；模型权重不随仓库分发，首次运行从 ModelScope 下载并遵守模型发布方许可。
- Python 后端依赖 PyTorch、transformers、safetensors 等第三方包，各自适用上游许可；C++ 后端随仓 `third_party/` 的第三方来源与许可见对应目录及 `THIRD_PARTY_NOTICES.md`。

## 5. 专利、标准与名称

- 图形、压缩、密码与数值算法可能涉及独立专利；MIT/第三方许可只授予著作权，不提供专利授权或 FTO 分析。
- Laya、ModelScope 等名称仅用于说明兼容性与模型来源，不代表官方认证或背书。

## 6. 分发义务与使用前自评

- 分发源码或二进制前：保留 `LICENSE`、版权声明与源文件头归属；随分发附带仓库现有 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/` 中的第三方声明与全文。如项目为 GPL 许可，须按 GPLv3 提供对应源码并沿用同一许可。
- 修改第三方文件时：保留原版权头与许可声明，并注明修改内容与日期。
- 商业分发、闭源集成、应用商店或硬件内置前：逐项核对第 3、4、5 节的第三方条款与专利状态；GPL 项目不得把衍生作品改为闭源专有许可。
- 不接受任一残余风险时：先替换相关组件或取得授权，否则不要使用或分发。

## 7. 残余风险与待办

- 残余风险 1：内置字体资源的原始字体名称与许可未留档，商业发布前应补证或替换为许可明确的开源字体。
- 残余风险 2：`Z.Cipher.imp_TSerpent.inc` 注释称参考 Serpent 官方实现但未附单独许可；MARS、Twofish、RC6 等历史实现未逐一追溯。
- 残余风险 3：`Z.Learn.*` 除 NLopt 外的来源未逐文件比对；`Z.MemoryRaster.Font.Data.inc` 等字体数据来源记录不足。

## 8. 维护规则

- 根 `LICENSE` 是根许可的唯一权威文本；本文件只做汇总，冲突时以根许可与第三方原文为准。
- 新增或升级第三方代码、资源、预编译产物时，同步更新 `THIRD_PARTY_NOTICES.md`、`LICENSES/`、源文件头与本文件。
- 第三方许可不得被根许可覆盖或重写；不得删除上游版权头与许可文本。
- 修改本文件须更新整理日期与基线提交。

## 9. 声明

本文件不构成法律意见，不提供专利 FTO 分析，也不构成权利无瑕疵担保。采用前请按自身使用场景核对全部许可原文；有商业或合规疑问时咨询专业律师。
