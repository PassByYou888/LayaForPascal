# python 环境安装说明

> 目标：一台干净的 Windows x64 机器，照本文档装完就能
> `laya.cmd` 起服务、Pascal demo 连上来做预测。
> 全目录只依赖两样外部东西：**Python + torch 本体** 和 **LingoFuse 原生 DLL**，
> 其余（引擎副本、lingofuse 包、模型、日志配置）都在本目录里，跟着目录走。

本文写于 2026-12-07，对应实测环境：

| 项 | 实测值 |
| --- | --- |
| OS | Windows x64 |
| Python | 3.14.7（`python`） |
| torch | 2.15.0+cpu |
| transformers | 5.26.0 |
| 模型 | 3 个 checkpoint，合计 2260.8 MB |
| 端点 | `ipc:laya_service`，app 名 `laya_service` |

---

## 1. 装好了没有：一条命令自检

```bat
python\laya.cmd --health
```

正常会输出一段 JSON（`service` / `models_root` / `checkpoints` / `device` / `torch` / `uptime` …），
进程随即退出。这一段 JSON 同时证明了四件事：解释器能跑、torch 在、laya 包能 import、模型目录在。

缺少任何一环，先看第 10 节排障表，再往下装。

---

## 2. 机器前提

| 项 | 要求 | 说明 |
| --- | --- | --- |
| 系统 | Windows x64 | 原生库是 `LingoFuse64.dll` + `z_ipc_64.dll`，只按 Windows 布局写的 |
| Python | **≥ 3.10** | 引擎 `pyproject.toml` 的 `requires-python`；3.10–3.14 均可 |
| 磁盘 | 模型 2.26 GB + Python 侧约 1.5–2 GB | 装完 `python` 大约 4–5 GB |
| 内存 | 建议 ≥ 8 GB | 每个 checkpoint 权重约 800 MB，`--max-loaded` 控制同时驻留几个 |
| 显卡 | 可选 | 纯 CPU 可用；首次预测 16–31 s（冷启动载模型），之后 0.4–1.5 s |

Python 必须**真的带 torch**。Windows 自带的 `python` 商店别名能应答 `--version`，
但没有任何包，`laya.cmd` 已经会用 `find_spec('torch')` 逐个探测把它排除掉。

---

## 3. 安装步骤（5 步）

### 3.1 解释器

已装 Python 3.10+ 的跳过。没装就装到默认位置（`C:\Python3xx` 或
`%LOCALAPPDATA%\Programs\Python\Python3xx`），`laya.cmd` 的探测链覆盖这两处。

探测顺序（`laya.cmd` 内部，逐个用 `find_spec('torch')` 验真）：

```
LAYA_PYTHON 环境变量
  → py / python / python3
  → where python 的每一条结果
  → %LOCALAPPDATA%\Programs\Python\Python3*
  → C:\Python3*
  → %ProgramFiles%\Python3*
```

全都不中时报 `no python with torch found`，此时显式指定即可：

```bat
set LAYA_PYTHON=python
```

### 3.2 Python 依赖

引擎声明的运行期依赖（`laya/pyproject.toml`）：

```
torch>=2.0.0  transformers>=4.48.0  safetensors>=0.4.0
huggingface_hub>=0.20.0  numpy>=1.20.0  vegaml>=0.20.0  cryptography>=41
```

安装（CPU 版 torch 走官方 CPU 源，避免拖 CUDA 大包）：

```bat
python -m pip install -U torch --index-url https://download.pytorch.org/whl/cpu
python -m pip install -U "transformers>=4.48" safetensors huggingface_hub numpy vegaml cryptography
```

国内网络给 pip 加镜像（torch 那条仍建议走 pytorch 官方源）：

```bat
python -m pip install -U "transformers>=4.48" safetensors huggingface_hub numpy vegaml cryptography -i https://pypi.tuna.tsinghua.edu.cn/simple
```

本机实测已装：`torch 2.15.0`、`transformers 5.26.0`、`safetensors 0.8.0`、
`huggingface_hub 2.6.0`、`numpy 2.5.2`、`vegaml 0.20.8`、`cryptography 50.0.0`、
`tokenizers 0.23.3`、`regex 2026.12.2`、`PyYAML 6.0.3`、`requests 2.34.2`、`filelock 4.3.3`。
版本不比这更旧即可。

### 3.3 lingofuse：用 `vendor\lingofuse`，不要 `pip install lingofuse`

这是本库最容易踩的一处：

* pip 上的 `lingofuse 1.0.0`（进 `site-packages`）的 `expose()` **没有 `with_input` 参数**，
  也没有 `_lf_native.TP2P_UID`。用它起服务会直接报
  `TypeError: Server.expose() got an unexpected keyword argument 'with_input'`。
* 本目录 `vendor\lingofuse` 是一份**内嵌的修订版**（约 0.6 MB），带上述两样东西。
* `laya.py` 启动时把 `py\` 和 `vendor\` 插到 `sys.path` 最前面，
  所以即使 `site-packages` 里躺着旧的 1.0.0 也不影响——它排在后面。
* 启动日志会打一行自证：`[laya.service] lingofuse D:\CoreLibrary\laya\vendor\lingofuse`。
  看不到这行、或路径指向 `site-packages`，说明 `laya_src.json` 的 `lingofuse_src` 被改了。

要用别的副本，覆盖环境变量即可（它会替换 `laya_src.json` 里的相对路径）：

```bat
set LF_SRC=D:\somewhere\lingofuse
```

`vendor\lingofuse` 没有 `__version__` 字段，判断"是不是对的那份"就看
`expose` 是否接受 `with_input`，或直接跑 `laya.cmd --health`（起得来就是对的那份）。

### 3.4 laya 引擎副本

`python\laya\` 是一份完整的 laya 仓库 checkout（含 `laya/` 包、`pyproject.toml`、
`tests/` 等），**不需要 `pip install`**。`laya.py` 把 `laya\` 加进 `sys.path`，
跑的就是这一份，改代码立即生效。

* 升级引擎：整目录替换 `python\laya\`，再跑一次 `laya.cmd --selftest`。
* 路径由 `laya_src.json` 的 `laya_src`（默认 `laya`）决定，可用 `LAYA_SRC` 覆盖。

### 3.5 目录内配置文件

不用手改，起服务时自动生成/读取。三个文件各自管什么：

| 文件 | 作用 |
| --- | --- |
| `laya_src.json` | 定位引擎、lingofuse、模型、日志，**全部相对本目录**；可用 `LAYA_SRC` / `LF_SRC` / `LAYA_MODELS` 覆盖 |
| `logs\laya_service.log` | 服务日志（默认），同名前缀生成 `.pid` |
| `logs\laya_service.pid` | 当前服务进程号，仅供诊断/demo 提示，**不是判活依据**（多实例会互相覆盖） |

---

## 4. 模型安装（重点）

### 4.1 三个 checkpoint 分别是什么

| 目录 | 服务内名称 | 大小 | 用途 |
| --- | --- | --- | --- |
| `models\laya\` | `english`（别名 `laya`） | 807.0 MB | 英文主模型，默认 |
| `models\laya-multilingual\` | `multilingual` | 646.8 MB | 多语言（含中文），demo 默认用它 |
| `models\laya-typed-decisions\` | `typed-decisions` | 807.0 MB | 结构化决策/路由 |

每个目录只需要这些文件（引擎只读这几个，README、图片、评测图都不需要）：

```
model.safetensors
rl_agent_config.json
config.json
configuration.json
encoder\config.json
tokenizer\tokenizer.json
tokenizer\tokenizer_config.json
```

### 4.2 下载

模型来自 **ModelScope**（HuggingFace 在国内多数内网不可达，脚本只走 ModelScope）。
默认从作者自己账号下上传的镜像仓库下载（与上游权重逐字节一致，SHA256 见下），
也可以用 `--source upstream` 回退到上游 `convaiinnovations/*` 仓库：

| 目录 | 默认来源（镜像） | 上游仓库 |
| --- | --- | --- |
| `laya` | [`PassByYou888/laya`](https://www.modelscope.cn/models/PassByYou888/laya) | `convaiinnovations/laya` |
| `laya-multilingual` | [`PassByYou888/laya-multilingual`](https://www.modelscope.cn/models/PassByYou888/laya-multilingual) | `convaiinnovations/laya-multilingual` |
| `laya-typed-decisions` | [`PassByYou888/laya-typed-decisions`](https://www.modelscope.cn/models/PassByYou888/laya-typed-decisions) | `convaiinnovations/laya-typed-decisions` |

分支均为 `master`。三个 `model.safetensors` 的 SHA256：

| checkpoint | SHA256 |
| --- | --- |
| `laya` | `891102d372688fc2a094dac56a384bc537b87c63f21f9f3dac0be2b7cbc8d86c` |
| `laya-multilingual` | `9d628fd971b700382ac6f65920a86f149777b2e748e0c955fb3b19695aa8f204` |
| `laya-typed-decisions` | `4fa56de72383a9d3efa9cfa78955733c81b9fc8067a587ca4beb82c78107a24e` |

脚本：`python\scripts\fetch_models.py`（纯标准库，不需要 modelscope SDK）。
首次启动 `laya.cmd` / `laya.py` 时如果 `models\` 中的 checkpoint 不全，服务也会自动
调用同一套 ModelScope 下载逻辑补齐 `PassByYou888/laya*`（断点续传，已有完整文件直接跳过）；
严格离线环境可设 `LAYA_AUTO_FETCH=0` 关闭自动下载。

在 GitHub 仓库里更推荐从仓库根运行 `python download_models.py`：它默认把三套权重写到仓库根共享目录 `models/`，Python 版从 `python/` 启动时会自动回退读取 `..\models`，C++ 版也读取同一个目录，避免同一份权重下两份。单独运行本目录脚本时仍默认写到 `python\models`，可用 `--dest ..\models` 指定共享目录。

```bat
cd /d python\scripts

:: 全部三个，下到 python\models（默认 --source mirror）
python fetch_models.py

:: 只下其中一个
python fetch_models.py --only laya-multilingual

:: 改从上游 convaiinnovations/* 下载
python fetch_models.py --source upstream

:: 校验已有文件（不下载）
python fetch_models.py --check
```

不想用脚本也可以直接走官方工具：

```bat
:: modelscope 命令行（pip install modelscope）
modelscope download --model PassByYou888/laya --local_dir python\models\laya
modelscope download --model PassByYou888/laya-multilingual --local_dir python\models\laya-multilingual
modelscope download --model PassByYou888/laya-typed-decisions --local_dir python\models\laya-typed-decisions

:: 或 Git LFS
git lfs install
git clone https://www.modelscope.cn/PassByYou888/laya.git python\models\laya
```

`--check` 正常输出：

```
[root] python\models
[ready]   laya                   807.0MB
[ready]   laya-multilingual      646.8MB
[ready]   laya-typed-decisions   807.0MB
```

下载行为：带 `Range` 断点续传、失败重试 3 次、`.part` 临时文件、按 5% 打进度。
中途断了重跑同一条命令会接着下，不会从 0 开始。

### 4.3 离线安装 / 拷贝

三件事一起做：

1. 在能上网的机器上跑一遍 `fetch_models.py`，得到完整 `models\` 目录；
2. 整个 `models\` 拷到目标机 `python\models\`（U 盘/共享盘均可，注意保留目录结构）；
3. 目标机跑 `fetch_models.py --check`，三个都 `[ready]` 即可。

`models\MANIFEST.json` 记录来源（仓库 + revision + 生成时间），换机器时一起拷过去，
方便以后核对版本。

### 4.4 模型放别处

```bat
set LAYA_MODELS=D:\models\laya
```

或改 `laya_src.json` 的 `models_root`。服务启动日志里的
`models=D:\...\models` 就是实际生效路径。

---

## 5. LingoFuse 原生 DLL

Python 侧 `import lingofuse` 和 Pascal 侧 demo 都依赖同一组 DLL：

```
LingoFuse64.dll        （32 位机器用 LingoFuse32.dll）
z_ipc_64.dll
mimalloc64.dll
mimalloc-redirect.dll
```

放法二选一：

* **方式 A（本机现状）**：放在 `C:\LF`，并把这个目录加进系统 `PATH`。
  启动日志会出现 `[INFO] Successfully loaded from system PATH: LingoFuse64.dll`。
* **方式 B**：与宿主 `.exe` 同目录（demo 换机器时最省事，不用改 PATH）。

判定标准：`laya.cmd --health` 能出 JSON 且没有 `DLL load failed`，
同时 demo 能连上 `ipc:laya_service`。

---

## 6. 验证（按顺序，四级）

```bat
:: 1) 依赖 + 模型 + 引擎，一次预测，不建服务
python\laya.cmd --selftest

:: 2) 起服务，看这一行
python\laya.cmd
::   [laya.service] listening on ipc:laya_service (app=laya_service)

:: 3) 另开一个窗口，走一遍 LingoFuse 全链路（health/catalog/route/predict）
python\scripts> python selftest_lf.py
::   每步打印耗时，末尾 [done] PASS = exit code 0
::   进程可能停 1~2 秒才退出（LingoFuse 主线程收尾），属正常

:: 4) 打开任意 demo（python 之外，见 demos），点【连接服务】
```

`--selftest` 与 `selftest_lf.py` 的区别：前者在服务进程内直接调引擎（证明模型可用），
后者通过 LingoFuse 打一遍服务（证明桥和端点可用）。两个都过，才说明整条链路通。

---

## 7. 目录结构

```
python\
  laya.cmd              一行启动器：选带 torch 的解释器 → laya.py
  laya.py               启动入口：注入 sys.path → layaservice.main
  laya_src.json         全相对路径配置（引擎/lingofuse/模型/日志）
  README.md             设计与 API 说明
  INSTALL.md            本文件
  laya\                 引擎 checkout（laya 包本体，不 pip install）
  py\layaservice\       LingoFuse 桥：暴露 laya.* 九个 API、空闲策略、日志
  vendor\lingofuse\     内嵌的 lingofuse 修订版（带 expose(with_input=)）
  models\               三个 checkpoint + MANIFEST.json
  logs\                 服务日志与 pid
  scripts\              fetch_models.py（下模型）、selftest_lf.py（全链路自测）、diagnose_uid.py（uid 存活诊断）
  pascal\               Pascal 支持库（Laya.Client / Laya.Protocol / Laya.Service.Manager …）
```

---

## 8. 服务参数与空闲策略

`laya.cmd --help` 原文：

```
--endpoint ENDPOINT        默认 ipc:laya_service
--models MODELS            checkpoint 根目录（默认 <laya>/models）
--device DEVICE            cpu | cuda | cuda:0 ...
--max-loaded MAX_LOADED    同时驻留几个 checkpoint
--default-model NAME       默认模型
--preload                  启动即载入默认 checkpoint（首次 predict 从 ~16s 降到 ~0.4s）
--idle-exit                显式打开旧的空闲退出（默认关闭，服务常驻）
--no-idle-exit             常驻不退出；现为默认，保留仅为兼容旧脚本
--log LOG                  日志路径（默认 <laya>/logs/laya_service.log）
--pid-file PATH            pid 文件路径
--health                   打一份健康 JSON 就退出
--selftest                 进程内跑一次预测就退出
--verbose                  打印每次调用与每次存活轮询
```

**空闲策略**（Pascal demo 就是按这个契约写的）：

* 第一次调用之后看门狗才启动；
* 每次调用刷新该 caller 的时间戳；caller 主动 `laya.bye` 或静默超过
  `CALLER_TTL_S`（默认 **90 秒**，`LAYA_CALLER_TTL` 可调）即从表里移除；
* 表空之后**不再退出**：默认常驻，直到 `laya.shutdown` 或 SIGINT/SIGTERM。
* 要旧行为就显式加 `--idle-exit`，这时才会在空表后再等 `WATCHDOG_GRACE_S`（**5 秒**）退出。

由此得到两条使用建议：

* 想要服务一直挂着：直接 `laya.cmd` 即可（默认常驻）。
* 正常用就行，**不要**在 demo 里发 `laya.bye`：一个 bye 就会把 caller 表清空，
  服务 5 秒后自己退出，下一个 demo 就连不上了。demo 已改为"只断开、不发 bye"。

---

## 9. 换机器 / 换盘

整目录可搬，不需要改配置：

1. 拷整个 `python` 到目标机任意路径（如 `D:\CoreLibrary\laya`）；
2. 目标机装 Python + torch，装依赖（第 3.2 节）；
3. DLL 按第 5 节放好；
4. `laya.cmd --health` 验证。

`laya_src.json` 里全是相对路径，`laya.py` / `layaservice` 的根目录都是从**文件自身位置**
推导的，所以盘符变了不影响。可选覆盖：

```bat
set LAYA_ROOT=D:\CoreLibrary\laya
set LAYA_PYTHON=python
set LAYA_ENDPOINT=ipc:laya_service
```

搬不走的两样：**Python+torch 本体**、**LingoFuse DLL**（体积/平台相关）。

Pascal 侧 demo 的根目录解析顺序是：`LAYA_ROOT` → 从 exe 所在目录向上找
（同时有 `laya.py` 和 `models` 即为根）→ `<exe名>_service.json` 里的 `root` → 默认 `python`。
所以 demo 目录跟 laya 目录的相对位置保持不变时，不需要任何配置。

---

## 10. 排障

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `no python with torch found` | 探测到的解释器没有 torch | 装 torch，或 `set LAYA_PYTHON=<python.exe>` |
| `CreateProcess failed: 267` | 旧版 demo 自己拉 python，工作目录不存在 | 换新 demo（只附着、不启动），或手工起服务 |
| 打开 demo 后服务日志出现 `no caller left, exiting in 5s` | 旧版探测发了 `laya.bye` | 换新 demo / 新库；服务端不用改 |
| 打开 demo 提示"未连接"，但服务明明在 | 端点不一致，或服务还在启动（4 s 握手） | 看日志 `listening on ipc:xxx`，确认两端 endpoint 相同 |
| `DLL load failed while importing _lf_native` | DLL 不在 PATH，也不在 exe 同目录 | 按第 5 节放 DLL |
| 首次预测 16–31 s | 冷启动载模型（CPU） | 服务加 `--preload`，或接受首答慢 |
| `TypeError: Server.expose() got an unexpected keyword argument 'with_input'` | 用了 `site-packages` 里的旧 lingofuse | 确认 `vendor\lingofuse` 在；看启动日志 `lingofuse ...\vendor\lingofuse` |
| `--check` 显示某模型非 `[ready]` | 下载不完整或文件缺失 | 重跑 `fetch_models.py --only <名字>` |
| `[IPC] Checking if queue "laya_service0" is already occupied` | 已有实例在跑 | 先关旧实例，或换 `--endpoint` |
| Pascal demo 中文乱码 | 源文件不是 UTF-8 with BOM | 转成 UTF-8 BOM + CRLF 后重编 |

---

## 11. 清理

* 停服务：在前台窗口按 `Ctrl+C`；或调用 `laya.shutdown` API（demo 不会调）；或任务管理器结束该 python 进程。
* 删目录即卸载（`C:\LF` 里的 DLL 是共享的，别删）。
* 想彻底清 Python 侧：`python -m pip uninstall torch transformers safetensors huggingface_hub vegaml`
  （不确定其他项目是否在用就别卸）。