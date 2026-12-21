# 单元地图

## 引擎核心 `src/`

- `src/Laya.Types.pas` — 请求、响应、判定结果、严重度、置信度、模型与路由等公共类型；依赖 Z 基础与 `Z.ListEngine`。
- `src/Laya.Json.pas` — Laya 协议对象的 JSON 序列化与解析；依赖 Z 基础、JSON 与列表引擎。
- `src/Laya.Protocol.pas` — 服务请求/响应与路由、健康检查、模型目录的协议编解码；依赖 `Laya.Types`、`Laya.Json`。
- `src/Laya.Client.pas` — 客户端门面与请求编排；依赖 `Laya.Types`、`Laya.Json`、`Laya.Protocol`、LingoFuse 桥接。
- `src/Laya.Diagnostics.pas` — 诊断、日志与运行状态辅助；依赖 `Laya.Types`。
- `src/Laya.Draw.pas` — 判定结果的可视化绘制辅助；依赖 Z 基础、`Z.MemoryRaster` 与 `Laya.Types`。
- `src/Laya.Presets.pas` — 常用题型/预设与配置组装；依赖 `Laya.Json`。
- `src/Laya.Service.Manager.pas` — 服务生命周期管理与路由封装；依赖 `Z.ShellRunner`、LingoFuse 与客户端/协议单元。

## 演示公共单元

- `demos/lazarus/Common/` — 7 个 LCL 演示辅助单元：`Laya.Async`、`Laya.Canvas2D`、`Laya.Chart`、`Laya.Lcl.Bridge`、`Laya.Lcl.Busy`、`Laya.Stat`、`Laya.Visual`。
- `demos/delphi/Common/` — 8 个 Delphi 演示辅助单元：`Laya.Async`、`Laya.Canvas2D`、`Laya.Chart`、`Laya.Fmx.Bridge`、`Laya.Lcl.Busy`、`Laya.Stat`、`Laya.Vcl.Bridge`、`Laya.Visual`。

## 随仓依赖 `dep/`

`dep/` 是编译器真实引用（`uses` + `{$I}` + `{$L}` + `{$RESOURCE}`）得到的源码闭包，不是整盘母库，也不是全部作者原创。

- Z 基础根（38 单元、48 片段、2 个 MD5 目标文件）：`Z.Core`、`Z.PascalStrings`、`Z.UPascalStrings`、`Z.UnicodeMixedLib`、`Z.Json`、`Z.ListEngine`、`Z.MemoryStream`、`Z.HashList.Templet`、`Z.Status`、`Z.Cipher`、`Z.Compress`、`Z.LZ4_Pas`、`Z.Snappy_Pas`、`Z.ZDB2`、`Z.ShellRunner` 等。
- 光栅与图形（`Z.MemoryRaster.*`、`Z.DrawEngine`、`Z.Agg.*`、`Z.JLS.*`、字体资源）：PNG/JPEG/JPEG-LS/WebP、字体渲染、AGG 2.4 与光栅辅助。
- 统计与运筹（`Z.Learn.NLOPT.*`、`Z.Learn.TSP`、`Z.Learn.PageRank`、`Z.Industry.CutNest`、`Z.Learn.Type_LIB` 与其片段）：演示中的优化、PageRank、套裁与统计题型的依赖。
- LingoFuse 桥接（`lingofuse_helper`、`lingofuse_import`、`lf_http_bridge_client`、`pascal_agent_service_unit`）：本地服务与 IPC/HTTP 桥接。
- 洁净替换：`Z.AES.pas` 与 `Z.Int128.pas` 来自 Z-H265 的 clean-room 实现，不采用母体旧版来源不明实现。
- 依赖闭包里不含视频/音频编解码器、FFmpeg、MiniAudio、BASS 或数据库服务器体系。

编译搜索路径：Delphi 与 Lazarus 的工程文件均通过 `demos/pmmake.pms` 写入相对路径 `.`、`Common`、`..\src`、`..\dep`，`dep/Z.Define.inc` 由 CodeBuilder 对齐 include 相对路径。
