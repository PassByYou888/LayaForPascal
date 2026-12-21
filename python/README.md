# python — laya decision engine 的 Pascal 支持库

本目录把 [laya](https://pypi.org/project/laya/)（纯 Python 的决策/路由引擎）包装成一个
**LingoFuse IPC 服务**，并提供一个 Delphi / Lazarus 都能直接引用的 Pascal 客户端库。
宿主程序（Delphi 13 + FMX/VCL，或 Lazarus 4.8 + LCL）只依赖 `python\pascal`，
不依赖任何 Python 头文件、不需要链接 CPython、也不需要安装 laya 包到系统里。

**这个目录是自足的**：laya 项目副本、服务代码、模型、启动脚本都在里面，
拷到任何盘、任何机器，`laya.cmd`（或 `py laya.py`）一行就能起服务。

**换机器 / 从零装环境、装模型 → 见 [`INSTALL.md`](INSTALL.md)**（Python 与 torch、依赖版本、
三个 checkpoint 的下载与离线拷贝、LingoFuse DLL、四级验证、排障表）。

```
python
├─ laya.py              一行启动脚本：py laya.py [--health|--selftest|...]
├─ laya.cmd             Windows 入口，自动挑一个装了 torch 的解释器
├─ laya\                laya 项目副本（仓库根），import 到的是 laya\laya\
├─ py\layaservice\      Python 侧：LingoFuse 服务（暴露 laya.predict 等 API）
├─ pascal\              Pascal 侧：8 个单元，Delphi 与 FPC 双通过
├─ scripts\             取模型、LF 自测、UID 诊断等小工具
├─ models\              三个 checkpoint（laya / laya-multilingual / laya-typed-decisions）
├─ logs\                laya_service.log、laya_service.pid、svc.log
└─ laya_src.json        机器相关配置：laya_src=laya（相对本目录），lingofuse_src 指向 LF 的 py 检出
```

## 0. 一行启动

```bat
python\laya.cmd                      :: 起服务，默认 ipc:laya_service
python\laya.cmd --health             :: 只打一份健康 JSON 就退出
python\laya.cmd --selftest           :: 进程内跑一次预测，验证副本+模型
```

`laya.cmd` 在任意工作目录都能跑（路径全部从脚本自身位置推导），并按
`LAYA_PYTHON` → `py` → `python` → `python` 的顺序挑解释器，
**只选真正装了 torch 的那个**（Windows 自带的 `python` 商店别名能应答但没有包，
直接信任它就会报 "torch unavailable"）。已经装了 py launcher 的机器上，
`py python\laya.py` 等价。

要换模型/开关，参数原样透传：

```bat
python\laya.cmd --preload --device cpu --verbose
```

## 1. 运行模型

```
宿主 .exe (Delphi/Lazarus)
   │  Laya.Client  ── lingofuse_import.pas / lingofuse_helper.pas  (X:\lingofuse\pascal)
   ▼
LingoFuse 端点 ipc:laya_service
   ▼
laya.py → layaservice  ──  import laya  (python\laya\laya)
   ▼
torch / transformers → python\models\<checkpoint>
```

* 服务的 app 名固定为 `laya_service`，端点默认 `ipc:laya_service`，两者都在
  `py\layaservice\config.py` 与 `pascal\Laya.Client.pas` 里各写一份，必须同步修改。
* Pascal 侧只引用 `lingofuse_import.pas` + `lingofuse_helper.pas`。
  **不要**引用 `Z.LingoFuse_Export.pas`：导出单元会额外注册一套同名的 `LF` 符号，
  与 helper 里的类冲突。
* 服务的 DLL（`LingoFuse64.dll`、`z_ipc_64.dll`、`mimalloc64.dll`、
  `mimalloc-redirect.dll`）必须与宿主 `.exe` **同目录**。

## 2. Python 服务

### 启动

```bat
python\laya.cmd                    :: 推荐：自动选解释器
py python\laya.py                  :: 装了 py launcher 时的等价写法
```

等价的老写法（需要自己在 `python\py` 下、且解释器已装依赖）：

```bat
cd /d python\py
python -m layaservice --endpoint ipc:laya_service
```

常用开关：

| 开关 | 作用 |
| --- | --- |
| `--preload` | 启动即载入默认 checkpoint（首次 predict 从 ~15s 降到 ~0.4s） |
| `--idle-exit` | 打开旧的空闲自杀：90 s 无调用 + 5 s 宽限后退出；**默认关闭** |
| `--no-idle-exit` | 常驻不退出；现在是默认行为，保留仅为兼容旧脚本 |
| `--verbose` | 打印每次调用与每次存活轮询 |
| `--health` | 只打印一份 health JSON 后退出，不建服务 |
| `--selftest` | 进程内跑一次 predict 后退出，用来验证模型和依赖 |
| `--device cpu\|cuda:0` / `--max-loaded N` / `--default-model name` | 见 `--help` |

### API

所有 API 都走同一个信封，请求 `{"v":1,"seq":N,"data":{...}}`，
应答 `{"ok":true,"v":1,"api":"laya.predict","data":{...},"meta":{"elapsed_ms":…, "uid":…, "ts":…}}`，
失败时 `{"ok":false,"error":{"code":"…","message":"…","detail":"…"}}`。

| API | data 入参 | data 出参 |
| --- | --- | --- |
| `laya.ping` | 无 | `{"pong":true}` |
| `laya.health` | 无 | 版本、device、torch、uptime、调用计数、活跃 caller 数、router 是否就绪 |
| `laya.catalog` | 无 | 可用的 preset / checkpoint / question type |
| `laya.predict` | `state`, `questions`, 可选 `model`/`task`/`lang` | `answers`, `model`, `routing`, `usage` |
| `laya.route` | `state`, `questions` | 只做路由决策：`model`、`reason`、`detection` |
| `laya.batch` | `states[]`, `questions`, 可选 `batch_size`/`model` | 与 `states` 等长的结果数组 |
| `laya.echo` | 任意 | 原样回显，用来量链路延迟 |
| `laya.bye` | 无 | 本 caller 退出登记 |
| `laya.shutdown` | 无 | 让服务退出（会影响别人，宿主只在"服务是自己起的"时才发） |

`state` 是字段对象而不是裸字符串：triage 用 `{"message": "..."}`，email 用
`{"body": "..."}`，moderation 用 `{"post": "..."}`，router 用 `{"request": "..."}`。
`questions` 用 `pascal\Laya.Presets.pas` 里的构造函数生成，不需要手写 schema。

### 空闲自杀（宿主可以放心地"用完不管"）

1. 启动时不武装看门狗；**第一次调用**才武装。
2. 每次调用把 caller UID 记进链表并刷新时间戳。
3. 调用 `laya.bye` 立即移出；静默超过 `CALLER_TTL_S`（20s）也视为失联。
4. 链表空了以后等 `WATCHDOG_GRACE_S`（5s），仍然为空就 `os._exit(0)`。

`LF_Check_UID` 在本机实测对"裸 C4 客户端"恒返回 0，所以 UID 是否存在不能作为唯一判据，
Pascal 客户端因此每 `CALLER_HEARTBEAT_S`（4s）心跳一次，关闭时发 `laya.bye`，
TTL 只兜住"进程被 kill"这种情况。

## 3. Pascal 库

| 单元 | 职责 |
| --- | --- |
| `Laya.Types.pas` | 结果记录：`TLayaAnswer` / `TLayaResult` / `TLayaBatchResult` / `TLayaHealth` / `TLayaCatalog` / `TLayaRouteDecision`，概率档位与 legend |
| `Laya.Json.pas` | 一个小而稳的 JSON 取值层（`LayaGetS/F/I/B`、`LayaObj`、`LayaArr`），把 Z.Json 的类型差异关在这一层 |
| `Laya.Protocol.pas` | 线协议：构造请求（`LayaBuildPredictRequest` / `LayaBuildBatchRequest`）、解析应答（`LayaParsePredict` / `LayaParsePredictData` / `LayaParseBatch` / `LayaParseRoute` / `LayaParseHealth` / `LayaParseCatalog`）。**解析永不抛异常**，坏包变成 `Ok=False` + `ErrorCode/Message/Detail` |
| `Laya.Presets.pas` | 五个 preset 的 questions schema：`LayaQuestionsTriage/Email/Moderation/Sentiment/Router`，以及 `LayaStateField` |
| `Laya.Client.pas` | `TLayaClient`：`Connect` / `Sync` / `Ping` / `Health` / `Catalog` / `Predict` / `PredictBatch` / `RouteDecision` / `SendBye` / `Disconnect`，内部封装 LF 准备、seq、超时与 JSON 编解码 |
| `Laya.Service.Manager.pas` | `TLayaServiceManager`：进程内单例的启停管理，`EnsureRunning`（ping 失败就 `Z.ShellRunner` 拉起 python 并等它就绪）、`IsAlive`、`StopService`、`Trace` 记录每一步耗时；另外提供 `TLayaServiceConfig` 的读取/保存，以及 exe 同目录的 `*_service.json` |
| `Laya.Draw.pas` | 纯 `TMRaster` 绘图：`LayaDrawProbBars` / `LayaDrawMeter` / `LayaDrawScoreScale` / `LayaSaveRaster`。不依赖 VCL/FMX/LCL，三种 UI 框架共用同一套视觉 |
| `Laya.Diagnostics.pas` | `TLayaRunLog`（带墙钟前缀的 UTF-8 追加日志，写失败也不抛）与文本格式化辅助（`LayaAnswerLine` / `LayaProbabilityLine` / `LayaResultLine` …） |

### 最小用法

```pascal
var
  Client: TLayaClient;
  Mgr: TLayaServiceManager;
  Q: TZ_JsonObject;
  R: TLayaResult;
  Msg: TPascalString;
begin
  Mgr := TLayaServiceManager.Create(ExtractFilePath(ParamStr(0)) + 'demo_service.json');
  try
    if not Mgr.EnsureRunning(Msg) then Exit;   // 没有服务就自己拉起来
    Client := TLayaClient.Create;
    try
      if not Client.Connect then Exit;
      Q := LayaQuestionsTriage;
      try
        R := Client.Predict(LayaStateField('message', 'Charged twice, refund please'), Q);
        // R.Ok / R.Answer('intent').Choice / .Confidence / .TopProbability
      finally
        Q.Free;
      end;
      Client.SendBye('form closing');   // 服务会在 5s 后自己退出
    finally
      Client.Free;
    end;
  finally
    Mgr.Free;
  end;
end;
```

线程规则：LF 的调用要在同一个线程里 `Sync`（demo 都放在 GUI 线程 + `TTimer` 里），
长任务想丢后台就用 `Z.Core.pas` 的 `TCompute`，回到 UI 用 `TSoft_Synchronize_Tool`。

## 4. 编译

* **Delphi**：`demos\Build\build_delphi.ps1 <proj>.dproj`，脚本会 `rsvars.bat`
  之后调 msbuild，并把 `X:\;X:\render;X:\ObjectData;X:\h264;python\pascal;X:\lingofuse\pascal`
  拼成 `DCC_UnitSearchPath`。工程文件里不写路径，路径全在 IDE 全局参数/脚本里。
* **Lazarus / FPC 3.2.2**：`build_lazarus.ps1 <proj>.lpi`。

FPC 有两个必须知道的坑：

1. **FPC 3.2.2 会丢弃任何指向"卷根/共享根"的单元路径**（`X:\`、`C:\`、
   `\\hpc888\CoreLibrary\` 全部报 `Path not found`，子目录正常）。所以
   `build_lazarus.ps1` 每次构建前把 `X:\` 根的 `*.pas/*.inc/*.obj`（含
   `Z.MD5_32.obj`/`Z.MD5_64.obj`）增量镜像到
   `demos\Temp\fpc_root`，并把这些路径写进机器级
   `C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.cfg`（原件备份为 `fpc.cfg.bak_laya`）。
   工程文件里因此不含任何绝对路径。
2. `-FU<目录>` 指向不存在的目录会报 `I/O error: File not open`，先建目录。

3. **`TPascalString.BuildWideChar` / `ReadWideChar` 在 FPC 下原本是坏的**：FPC 里
   `TPascalString` 的内部缓冲是 UTF-8 字节，这两个函数却按 UTF-16 原样拷贝，
   于是传给 `CreateProcessW` 的命令行成了字节错位的乱码，`Z.ShellRunner.Start`
   恒报 `CreateProcess failed: 2`（ERROR_FILE_NOT_FOUND）。已在
   `X:\Z.PascalStrings.pas` 里按 FPC 分支改成 UTF-8 ⇄ UTF-16 转换，Delphi 分支
   一字未动。任何在 FPC 下调用 Win32 `*W` 接口的 Z 代码都因此受益。

## 5. 模型与依赖

* 三个 checkpoint 在 `models\`（HuggingFace 内网不可达，hf-mirror 只有 ~0.4MB/s，
  ModelScope ~19MB/s；CDN 需要"浏览器 UA + 显式 Range"才能续传）。
  ModelScope 镜像仓库（由本机上传，`scripts\fetch_models.py` 与 Laya Python 引擎默认都从这里下）：
  [PassByYou888/laya](https://www.modelscope.cn/models/PassByYou888/laya)、
  [PassByYou888/laya-multilingual](https://www.modelscope.cn/models/PassByYou888/laya-multilingual)、
  [PassByYou888/laya-typed-decisions](https://www.modelscope.cn/models/PassByYou888/laya-typed-decisions)
  （上游为 `convaiinnovations/*`，`--source upstream` 可切回；下载/校验步骤见 `INSTALL.md` §4.2）。
* 首次启动 `laya.cmd` / `laya.py` 时若 `models\` 不完整，服务会自动从这些 ModelScope 镜像仓库断点续传补齐；已有完整文件时直接跳过，不访问网络。严格离线可设 `LAYA_AUTO_FETCH=0`。
* laya 项目副本在 `laya\`，`import laya` 解析到 `laya\laya\`。**不安装 laya 包**，
  也不引用别的盘上的检出：改这份副本，下次启动即生效，不用重装、不会和
  site-packages 里的旧版本打架。`config.laya_source()` 的选择顺序是
  `LAYA_SRC` 环境变量 → `laya_src.json` 的 `laya_src`（相对路径按本目录解析）→
  内置的 `laya\` → 最后才回退到 site-packages。
* 依赖装在 `python`：torch(cpu)、transformers、safetensors、huggingface_hub、
  vegaml、tokenizers、typer、lingofuse。
* 自检：`laya.cmd --selftest`（进程内一次 predict），`laya.cmd --health`（只打印状态）。
  两者都不建服务，最适合改完配置后先确认一遍。

## 6. 性能基线（本机 CPU）

| 场景 | 耗时 |
| --- | --- |
| `laya.echo` / `laya.ping` | ~100 ms（LF 往返 + JSON） |
| `laya.predict` 冷（首次载模型） | 10.5 – 15.8 s |
| `laya.predict` 热 | 355 – 906 ms |
| `laya.batch` 6 条（含冷启动） | 17.4 s |

UI 侧因此把"启动服务 + 首次预测"当作长任务处理：先画窗口，再用 `TTimer` 或
`TCompute` 去跑，状态栏实时更新阶段。

## 7. 配套 demo

`demos`（可执行文件统一在 `demos\Binary`）：

| Demo | 框架 | 演示的能力 |
| --- | --- | --- |
| `_176_Laya_Triage_VCL` | Delphi VCL | 单条 triage 预测 + 概率条/标尺绘制 + 运行日志 |
| `_177_Laya_Moderation_FMX` | Delphi FMX | moderation preset 的多判定 + 严重度档位 |
| `_178_Laya_Batch_VCL` | Delphi VCL | `laya.batch` 批量工单 + CSV 输出 |
| `_179_Laya_Health_LCL` | Lazarus LCL | 服务健康/目录查询 + router 路由决策 |

四个 demo 都支持 `-selftest`：自己起服务、自己跑一次、自己截图、自己退出，
不需要人工点击，退出码 0 表示通过。

## 8. 限制

* 只支持单机（同一台机器上的 IPC 端点）；跨机需要把 `--endpoint` 换成 TCP 形式，
  并在宿主侧同步改地址。
* `laya.shutdown` 是全局的：一个宿主关掉服务会影响其它正在用的宿主。demo 只在
  `StartedByUs=True`（服务是自己拉起来的）时才发。`TLayaServiceManager.StopService`
  只在**本进程仍持有 mesh** 时通过 LF 发这条请求，随后改为轮询 pid 文件等待进程消失，
  不再用 LF 探测——host 已经 disconnect 之后再 prepare 一次会永久阻塞（FPC 实测）。
* 服务端是单进程串行推理（`engine._lock`），并发调用会排队；批量请用 `laya.batch`
  而不是多客户端并发。

## 9. 客户端长调用与静默超时（2026-12-07 修订）

`CALLER_TTL_S` 原为 20 秒，由 watchdog 每秒扫描、把"静默过久"的 caller 从表里剔除。
Pascal 客户端在 `predict` 阻塞期间**无法心跳**：LF 连接是同步的，而同一进程不允许开第二条连接
（`LF_PrepareDone` 失败会拆掉进程级主线程，之后所有 prepare 永返 0）。

实测：`multilingual` checkpoint 冷进程首条中文 predict 需要 **13~32 秒**，超过 20 秒后
服务端把 caller 丢掉，答案算完却发不回去，客户端一直等到自己的超时——表现为界面卡死。

现在的默认值是 **90 秒**（`config.CALLER_TTL_S`），可用环境变量 `LAYA_CALLER_TTL` 覆盖。
崩溃客户端的模型仍会被释放，只是晚一点。

## 10. 中文 schema 的实测结论（供写 demo 参考）

* `type: score` 的 `criteria` **必须是列表**（等级描述，index 0 在前）；给 `max: 3` 会抛 ValueError。
  `choice` 的 `criteria` 是 dict（选项名 → 说明）。
* **选项名用中文比用 ASCII key 准**：同一批 7 条工单，中文选项名 6/7，ASCII key 5/7。
  原因是选项名与说明同语种时，模型不再猜 "water" 到底指什么。
* **粗粒度分类稳，细粒度仲裁不可靠**：部门/类型分派置信度常在 0.95+；
  但"是否需人工""是否欺诈"这类 `noul` 几乎不可用（常见 0.0x，也会莫名给 0.7~0.9），
  不要单独拿它当门控，只能作为"上调风险等级"的辅助信号。
* 首条冷、之后热：冷 13~32 s，热 0.5~0.9 s；批量 5~7 条一次约 1.6~4.4 s，比逐条便宜得多。

## 11. 中文行业 demo（demos）

* `_180_Laya_Gov_Dispatch`：12345 政务热线派单，VCL，7 条工单，汉语界面，
  门控 = 置信度 ≥ 0.90 自动 / ≥ 0.70 人工确认 / 否则转人工；实测归口命中 6/7。
* `_181_Laya_Industry_Suite`：一个窗口四个行业（电商售后 / 医疗预分诊 / 制造质检 / 物流调度），
  VCL，每行业 5 条案例，共用"标签 + 等级 + 风险 + 门控"四段式；实测命中 19/20。
  医疗页的风险信号只展示不门控（"是否需立即就医"对普通门诊也偏高，会误拦全部病例）。
* 两者都支持 `-selftest`：附着到已经在跑的服务、跑单条与批量、截图、退出。
  **demo 不会拉起 python**，服务没起时自测会在几秒内给出中文提示并退出。

## 12. 换机器 / 整目录拷贝的坑（已修）

本库的目标是**整目录自足**：把 `laya` 整个文件夹拷到任何一台装了 Python + torch 的机器上，
不改任何配置就能跑。模型、引擎副本、LF 的 python 包都在目录里，`laya_src.json` 全部是相对路径。

### 12.1 `TypeError: Server.expose() got an unexpected keyword argument 'with_input'`

laya 的桥要在回调里拿到 caller 的 32 字节 UID（心跳 / bye / 空闲退出都靠它），
而 UID 只有 `expose(..., with_input=True)` 注入的 `_inp` 句柄能读。
**这个参数是 lingofuse 较新版本才有的**；`pip` 里的 `lingofuse 1.0.0`（site-packages）
只有 `expose(api_name, notify=False, description="")`，连 `_lf_native.TP2P_UID` 都没有，
于是服务在 `_bind()` 阶段直接死掉。

现在三层处理，从强到弱：

1. **自带一份**：`vendor\lingofuse\` 是本库锁定的 LF python 包（与 Pascal 侧配套的版本，
   带 `with_input` 和 `TP2P_UID`，纯 Python，约 0.6 MB）。`laya_src.json` 里
   `"lingofuse_src": "vendor"` 是**相对路径**，按库根解析，和 `models_root` 同一规则，
   所以整目录搬家、改名、换盘都不用动配置。`LF_SRC` 环境变量仍可临时覆盖。
2. **日志自证**：启动时会打印实际加载的那一份，例如
   `[laya.service] lingofuse D:\CoreLibrary\laya\vendor\lingofuse`。
   看到 site-packages 的路径就说明 vendor 没被找到（被删了，或 `laya_src.json` 被改过）。
3. **代码自适应**：万一只能用旧包，`lfbridge._bind()` 探测签名后退化成单参数注册。
   9 个 API、参数、信封格式全不变，**唯一损失是 caller 追踪**：不记 UID、`laya.bye` 无效、
   空闲退出不触发，服务驻留到手工结束。日志会明说
   `lingofuse expose() has no with_input: running without caller tracking`。

`TP2P_UID` 缺失只会让 `LF_Check_UID` 这项**诊断**失效（日志提示 `using timestamps only`），
判断 caller 死活本来就只用时间戳，所以不影响回收逻辑，但说明包版本不配套，优先按第 1 条修。

### 12.2 `laya.cmd` 报 `no python with torch found`

旧探测用 `glob(sys.prefix\Lib\site-packages\torch)` 查包目录，只对标准布局成立。
Microsoft Store 版 Python、venv、conda、`pip --user` 装的 torch 都不在这个位置，
于是明明 `python` 能跑，`laya.cmd` 判定"没 torch"。

现在用 `importlib.util.find_spec('torch')`：走真实 `sys.path`，不 import torch（仍然快）。
候选也不再写死某一台机器的路径，顺序是：
`LAYA_PYTHON` → `py` → `python` → `python3` → `where python` 的每一条 →
`%LOCALAPPDATA%\Programs\Python\Python3*` → `C:\Python3*` → `%ProgramFiles%\Python3*`，
逐个探测、第一个真有 torch 的胜出。全都不中时才提示
`set LAYA_PYTHON=<path to python.exe>`。

也就是说，换机器只有一件事无法自带：**Python + torch 本体**（GB 级，不进目录）。
其余全部随目录走。


## 13. demo 的工作方式：用户先起服务，demo 只附着（2026-12-07 修订）

### 约定

1. 用户在 laya 目录先启动服务：`laya.cmd` 或 `python laya.py`。
2. 再打开任意 demo。demo 只做 "attach"：探测 `ipc:laya_service` 上有没有活着的服务，
   然后建立自己的客户端连接。**任何 demo 都不再 CreateProcess**。
3. 服务没起时，demo 不退出、不阻塞：界面顶部给出中文提示
   "服务：未连接 —— 请先启动 laya（…），再点【连接服务】"，
   用户起完服务后点该按钮即可就地重连，不必重启 demo。

### 为什么删掉自启

旧路径要在 demo 里拼 `python.exe -m layaservice`，这需要一个这台机器专属的解释器绝对路径
和一个工作目录。demo 目录一搬家就变成
`cannot start: "python" -m layaservice … [CreateProcess failed: 267]`
（267 = ERROR_DIRECTORY，工作目录不存在）。服务归用户管、demo 只管连接，就没有这个耦合。

### 库侧对应改动

* `TLayaServiceManager.Attach(out Msg)`：只做 pid 提示 + `IsAlive` 探测（Connect → Ping →
  SendBye('probe finished') → Disconnect），**绝不 StartProcess**。`EnsureRunning` 保留但 demo 不再调用。
* pid 文件只当提示，不当判据：多个 laya 实例会写同一个 `logs/laya_service.pid`，
  陈旧 pid 会把活着的服务误判成"没起"。所以 pid 不活时仍然探测。
* `TLayaClient.Connect` 里设 `LF.Set_Opt_Wait_Connection_Timeout(6000)`：
  LingoFuse 默认的连接等待是 ~35 秒，服务没起时 demo 会像卡死；
  6 秒上限保住了正常 4 秒握手，又让"没起服务"在一屏之内给出结论。
* 根目录解析优先 `LAYA_ROOT` 环境变量，其次**从 exe 所在目录向上找**
  （目录里同时有 `laya.py` 和 `models` 即为 laya 根），再其次 `_service.json` 里的 root，
  最后才回退 `python`。这样整目录搬到 `D:\CoreLibrary\laya` 也只认相对位置。
* 关窗不再 `StopService`：服务是用户的，demo 只 `SendBye` + `Disconnect`。

### 六个 demo 的界面

`_176` / `_177` / `_178` / `_179` / `_180` / `_181` 全部中文（Microsoft YaHei UI，
正文不小于 12pt，`GB2312_CHARSET`），每个都带"连接服务 / 重新连接"按钮，
标题行常驻服务状态。源文件统一 UTF-8 with BOM + CRLF，Delphi 13 按 ANSI 读会乱码。

### 不要发 bye（同一天的第二个坑）

服务端把 caller 记在表里，**表一空就开始 5 秒空闲退出**。demo 原来的做法有两个 bye：

* 探测用的 `Attach` 发 `SendBye('probe finished')`；
* 关窗时发 `SendBye('... window closed')`。

用户用 `python laya.py`（默认 idle 策略，没加 `--no-idle-exit`）时，第一个 bye 就把服务送走了：
界面刚连上，服务日志随即出现
`bye from uid=... (probe finished), 0 caller(s) left → no caller left, exiting in 5s → idle shutdown now`，
demo 的第二次连接正好撞上退出，窗口看起来"打开就退了"。
`--no-idle-exit` 会掩盖这个错，所以之前自测没发现。

现在的规矩：**demo 侧一律不发 bye**。探测只 Connect → Ping → Disconnect，
关窗也只 Disconnect；残留的 caller 条目由服务端按 `CALLER_TTL_S`（默认 90 秒）静默淘汰。
淘汰之后服务**不再退出**：默认就是常驻，直到收到 `laya.shutdown` 或 SIGINT/SIGTERM。
要恢复旧的空闲退出，启动时显式加 `--idle-exit`。实测：一次调用之后零 caller 静默 129 秒，
服务仍在（旧版会在第 95 秒消失）。

### 自测

`<exe> -selftest`：附着 → 跑样例 → 截图 `_screen.png` → 写 `_run.log` → 退出。
服务没起时：日志记 `attach failed: …`，3 秒宽限后截图退出，不尝试启动任何进程。

## 14. 两个后端可互换：Python 版 / C++ 版（2026-12-07 验收）

同一个 demo 可执行文件，只换外面的服务端进程，不需要重编译，也不需要改参数：

| 后端 | 起法 | attach | predict 往返 |
|---|---|---|---|
| Python（本目录） | `laya.cmd` 或 `python laya.py` | 2781 ms | 14875 ms（含 torch 冷启动） |
| C++（`U:\laya.cpp`） | `laya-lf-service.exe --models U:\laya.cpp\models --variant multilingual` | 2782 ms | 4531 ms |

两版返回的逐题结果一致（intent=refund 0.998 / is_urgent noul 0.019 / frustration 2.08 /
refund_requested 0.474 / churn_risk 0.020）。所以 `ipc:laya_service` 上挂谁，对
demo 和 Pascal 库都是透明的：协议、九个 API、信封、`meta` 字段完全相同。

批量路径更硬：`_178_Laya_Batch_VCL` 同一份 6 条工单，两版给出的意图、概率、置信度
逐位相同（T-1001 退款申请 0.970/0.922、T-1006 账单咨询 0.995/0.979），只有总耗时不同
（C++ 22110 ms 串行 / Python 14171 ms 并行）。六个 demo（`_176`~`_181`）在 C++ 后端下逐个跑通。

换后端的顺序：先停掉上一个（同一 endpoint 只能有一个服务端），再起下一个，
然后 demo 里点【连接服务】或重开。C++ 版的构建、部署、踩坑见
`U:\laya.cpp\BUILD_LF.md`。

注意：C++ 版的 `--models` 要指向含 `laya\` 子目录的根（`U:\laya.cpp\models`），
不能直接指本目录的 `models`——两边的模型目录命名不同（`laya\multilingual` vs `laya-multilingual`）。
如果以后要让 C++ 版直接吃本目录的模型布局，需要给 `lf_service.cpp` 加一层变体名映射。
### 14.1 C++ 版现在是单文件 exe（2026-12-07 静态化）

`demos\Binary\laya-lf-service.exe` 已改为静态链接：33.8 MB，
只依赖 `KERNEL32.dll` 与 `ADVAPI32.dll`，不再需要 `laya.dll`、`ggml*.dll`、
`icuuc77/icuin77/icudt77.dll`，也不再需要 VC 运行库。目录里只剩 LF 自己的
`LingoFuse64.dll`、`z_ipc_64.dll`、`mimalloc64.dll`（加 `mimalloc-redirect.dll`）。

起法与以前一模一样，demo 侧零改动：

```
cd /d demos\Binary
laya-lf-service.exe --models U:\laya.cpp\models --variant multilingual --no-idle-exit
```

静态化前后同一批 demo 的数值逐位不变（`_176` intent 0.998/0.989、is_urgent 0.019/0.981、
frustration 2.08、refund_requested 0.474、churn_risk 0.020；`_178` 6/6 全中）。
重建命令：`build_static.ps1`，细节见 `U:\laya.cpp\BUILD_LF.md` 第 13 节。
