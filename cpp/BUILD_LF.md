# laya.cpp native build (CPU / CUDA) + LingoFuse service

本目录是 laya 的 **C++ 实现**（lkarlslund/laya.cpp 原生树 + ggml 后端），和 `python/`
的 Python 实现并列：两者读同一份 safetensors、在同一 endpoint 上回答同一套 `laya.*`
API，Pascal demo 不需要改代码就能在两者之间切换。

CPU 版已在本机（多核 x86-64 CPU / Win64 / VS2022 / CMake 3.31）实测通过，见第 8 节。

## 1. 产物

| 产物 | 位置 | 用途 |
|---|---|---|
| `laya-lf-service.exe` | `build-cpu\bin\Release\`、`build-cuda\bin\Release\` | **LingoFuse IPC 服务**，Pascal demo 连它 |
| `laya-cli.exe` | 同上 | 命令行推理 / `--server` HTTP / 基准 |
| `laya.dll`、`ggml*.dll` | 同上 | 运行时依赖，和 exe 放在一起 |

`laya-lf-service.exe` 只有 240 KB：推理在 `laya.dll`，LingoFuse 在运行时从
`LingoFuse64.dll` 加载（exe 目录优先，其次 PATH）。

## 2. CPU 构建

```powershell
pwsh -File build_cpu.ps1
pwsh -File build_cpu.ps1 -IcuRoot <icu> -SkipTests    # 指定外部 ICU 时
```

### 2.1 准备 ICU 与可迁移构建

GitHub 仓库按 `.gitignore` 不提交 `icu/`、`build*/` 与已编译二进制，所以全新克隆后先准备 ICU（任选一条）：

```powershell
pwsh -File fetch_icu.ps1
Expand-Archive <icu>\icu4c-77_1-Win64-MSVC2022.zip -DestinationPath <icu> -Force
cd cpp
pwsh -File build_cpu.ps1 -IcuRoot <icu>
```

如果本机目录里已有 `icu\static`（ICU 77.1 静态库 + `icudt77l.dat`），可直接 `pwsh -File build_cpu.ps1` 零参数构建：

```powershell
cd cpp
pwsh -File build_cpu.ps1                   # 带 icu\static 时自动发现并产出单文件
```

脚本自己解决四件事，不需要记住任何绝对路径：

1. **ICU 定位**：`<树根>\icu\static` → `<树根>\icu` → 上一级同名目录，最后才回落到
   `-IcuRoot` / vcpkg。找到的是静态库（`icuuc.lib` 大于 1 MB）就自动切到
   `LAYA_PORTABLE=ON` 并把 `icudt77l.dat` 嵌进 exe，产出单文件。
2. **外来缓存**：`build-cpu\CMakeCache.txt` 记录了旧的源码绝对路径，整树拷贝后
   CMake 会拒绝复用（`The current CMakeCache.txt directory ... is different than ...`）。
   脚本比对 `CMAKE_HOME_DIRECTORY`，路径变了就删掉构建目录重配，而不是报错退出。
3. **生成器变更**：缓存里 `CMAKE_GENERATOR` 与本次选择不一致时（例如从没装 ninja
   的机器搬到装了的机器）同样自动重建。
4. **相对参数**：`-IcuRoot` / `-VcpkgRoot` / `-DeployDir` 一律相对脚本所在目录解析，
   不受调用者当前目录影响。

`models\` 不参与编译，不必一起拷；`build-*\` 拷不拷都行，拷了会被第 2 条自动重置。


依赖只有 ICU（`nlohmann-json` 已内置 `LF\nlohmann\json.hpp`）。两条路线任选：

| 路线 | 命令 | 说明 |
|---|---|---|
| 预编译 ICU | `-IcuRoot <icu>` | 不编译 ICU，几分钟出 exe（本机走的就是这条） |
| vcpkg | `-VcpkgRoot <vcpkg>` 或 `-BootstrapVcpkg` | 首次要编译 ICU，十几分钟起 |

预编译 ICU 的获取方式（unicode-org 官方 Win64 包，含 VS2022 版）：

```powershell
pwsh -File fetch_icu.ps1                    # 分块续传，慢网也能下完
Expand-Archive <icu>\icu4c-77_1-Win64-MSVC2022.zip -DestinationPath <icu> -Force
# 解压后是 <icu>\{include,lib64,bin64}，-IcuRoot 就传 <icu>
```

其它参数：`-Clean` 先删构建目录，`-Target laya-lf-service` 只编服务，
`-Jobs N` 并行度，`-SmokeTest` 跑一次 `--help`。

## 3. CUDA 构建

```powershell
pwsh -File build_cuda.ps1
pwsh -File build_cuda.ps1 -CudaArch 61 -CudaPath "<ProgramFiles>\NVIDIA GPU Computing Toolkit\CUDA"
```

- **先准备 ICU**：同第 2 节 `fetch_icu.ps1` + `-IcuRoot`；若树内有 `icu\static` 会自动发现。生成器按机器能力自动选择。
- `-CudaArch` 默认是**肥二进制** `52;60;61;75;86;89;52-virtual`：Maxwell（GTX 9xx /
  NVIDIA GPU）、Pascal（GTX 10 系 / NVIDIA GPU）、Turing（RTX 20xx）、Ampere（RTX 30xx / A 系）、
  Ada（RTX 40xx）都有 SASS，外加 `compute_52` PTX 让更新的卡还能 JIT。
  **不要再按本机显卡自动收窄**：在只有 sm_86 的机器上编出来的 exe，拿到 sm_61 的卡上
  只会得到 `no kernel image is available for execution on the device`，看起来就像
  "GPU 没被用上"。确实只服务固定一台卡时，才写 `-CudaArch 86`；需要"按本机卡编译"
  时用 `-TuneForThisGpu`（会保留同架构 PTX 兜底）。
- CUDA 13 已删除 Maxwell/Pascal/Volta 代码生成，`nvcc` 直接拒绝 `sm_52/60/61`：
  两个构建脚本都会自动把这些条目从列表里裁掉并打印告警，而不是让 configure 整个失败。
- 需要 CUDA Toolkit 12.x/13.x（`nvcc`）；脚本默认在
  `<ProgramFiles>\NVIDIA GPU Computing Toolkit\CUDA` 下取版本最高的，其它路径用 `-CudaPath`。
- 构建目录 `build-cuda`，不能和 CPU 共用：顶层 CMakeLists 会改写 ggml 的 CUDA 源码。

### 3.1 生成器不是随便挑的

Visual Studio 生成器只有在 MSBuild 里注册了 NVIDIA 的 `CUDA <版本>` build
customization 时才能编 `.cu`；只装了 toolkit、没装 VS 集成组件的机器会直接报
`No CUDA toolset found`。脚本因此按能力降级：

1. VS 有 CUDA customization → `Visual Studio 17 2022`；
2. 否则有 ninja（PATH 或 pip 包 `ninja`）→ `Ninja`；
3. 否则 → `NMake Makefiles`（最慢，但只要有 VS 就能用）。

后两者都会先 `vcvars64.bat` 把 MSVC 环境导入当前会话，nvcc 的宿主编译器 cl.exe 才找得到。

### 3.2 已知坑：`/utf-8` 不能裸奔进 nvcc

`CMakeLists.txt` 早先用 `add_compile_options(/utf-8)` 修正 MSVC 在 GBK 代码页下读
UTF-8 字面量的问题。这个开关会一起传给 CUDA 语言，而 **nvcc 只识别 `-` / `--`
开头的选项**，裸的 `/utf-8` 被它当成第二个输入文件，报：

```
nvcc fatal : A single input file is required for a non-link phase when an outputfile is specified
```

现在按语言分派：C/C++ 用 `/utf-8`，CUDA 用 `-Xcompiler=/utf-8`。

### 3.3 实测状态（2026-12-08）

- **编译通过**：TestHost-1，CUDA 12.6.85，`sm_86`，静态 ICU，单文件模式。ggml-cuda 的 145 个
  `CudaCompile` 单元全部通过，产出 `build-cuda\bin\Release\{laya-lf-service.exe, laya-cli.exe}`
  （228 MB / 197 MB，体积是设备代码，正常）。
- **依赖确认**（`dumpbin /dependents`）：`cublas64_12.dll`、`cublasLt64_12.dll`、`nvcuda.dll`
  ＋系统库；`cudart` 已静态化，符合 `cmake/Portable.cmake` 的设计。
- **Windows 上 cuBLAS 没有静态库**（toolkit 里只有 `cublas.lib` / `cublasLt.lib` 导入库，
  不存在 `cublas_static.lib`），所以"单文件" CUDA 版仍然要带
  `cublas64_12.dll` + `cublasLt64_12.dll`。现在 `LAYA_PORTABLE=ON` 的 CUDA 构建会在
  POST_BUILD 自动把这两个 DLL 拷到 exe 同目录；拷目录走也不会再
  `0xC0000135 (STATUS_DLL_NOT_FOUND)`。`nvcuda.dll` 来自显卡驱动，装驱动即可。
- **运行时未验证**：部分测试机未配置可用的 CUDA 运行环境，`System32\nvcuda.dll` 不存在，
  CUDA 版 exe 一加载就 `0xC0000135 (STATUS_DLL_NOT_FOUND)`。这不是构建缺陷，是这些机器
  没有可用的 NVIDIA 驱动。要跑必须到带卡的机器。
- 首次全量构建耗时：16 核约 80 分钟，瓶颈是 `fattn-*` 的模板实例化；增量构建是秒级。

### 3.4 怎么确认"这一跑到底有没有上 GPU"

只看任务管理器会被骗，看日志的三行就够：

```
[laya.service] build: cuda + cpu backends                       ← exe 里确实编进了 CUDA
[laya.service] cuda devices: 1 (device 0: NVIDIA ... )           ← 驱动和卡都可见
[laya.service] preloaded multilingual in ... ms on backend=CUDA device=NVIDIA ...
```

- 第一行曾经在 CUDA 版里也打印 `cpu only`：`LAYA_CUDA` 只定义在 `laya` 目标上，
  服务这个编译单元没继承到宏。已修正（CMakeLists 给 `laya-lf-service` 补了同一宏）。
- 第三行不是 `backend=CUDA` 时，`--auto` 会**明确**在 stdout/stderr 各打一条告警并说明
  回落原因；`--cuda` 则不会回落到 CPU（无卡直接退出码 7）。
- 还有一处容易漏：`demos\lazarus` / `demos\delphi` 的 demo 只"连接"服务、从不自己拉起进程，
  而操作员默认启动的是 `python` 里的 **Python** 服务（纯 CPU）。要让 demo 吃到 GPU，
  就得改起 `laya-lf-service.exe --auto`（同一个 `ipc:laya_service` 端点，九个 API 同名）。



## 4. Visual Studio 工程（可选）

```powershell
pwsh -File generate_vs_cpu.ps1  -IcuRoot <icu>
pwsh -File generate_vs_cuda.ps1 -CudaArch 89 -IcuRoot <icu>
```

生成 `build-vs-cpu\laya.sln` / `build-vs-cuda\laya.sln`，可直接在 IDE 里调
`laya-lf-service`（启动参数见第 6 节）。

## 5. 模型

C++ 实现直接读 **safetensors**，不需要 ONNX/GGUF 转换。仓库根 `download_models.py` 默认把三套权重写到共享扁平布局：

```
models/laya/                 english
models/laya-multilingual/    multilingual
models/laya-typed-decisions/ typed-decisions
```

`cpp/scripts/download_model.py` 单独运行时默认写旧嵌套布局 `models/laya/{english,multilingual,typed-decisions}`；加 `--layout flat` 写共享扁平布局。两种布局 C++ 服务都能直接读取，用 `--models` 可显式指定模型根。exe 启动时默认从所在目录向上查找最近的 `models/`（最多 8 层），有 `--models` 时优先用它。

下载 / 换机器时从 ModelScope 下，镜像仓库由作者上传、与上游权重一致：

```powershell
# 仓库根统一入口：两套后端共用仓库根 models/（默认扁平布局）
python download_models.py
python download_models.py --check

# 只走 C++ 下载脚本（默认嵌套布局；--layout flat 写共享扁平布局）
python cpp/scripts/download_model.py --source modelscope --variant all
python cpp/scripts/download_model.py --source modelscope --variant all --layout flat --dest ..\models
```

镜像仓库：[PassByYou888/laya](https://www.modelscope.cn/models/PassByYou888/laya) /
[laya-multilingual](https://www.modelscope.cn/models/PassByYou888/laya-multilingual) /
[laya-typed-decisions](https://www.modelscope.cn/models/PassByYou888/laya-typed-decisions)。
Python 版首次启动若发现 `models/` 中 checkpoint 缺失或不完整，会自动从同一组 ModelScope 仓库补齐；C++ 服务不自动下载，启动前先运行下载脚本。

## 6. 运行 service

```powershell
cpp\build-cpu\bin\Release\laya-lf-service.exe --variant multilingual --endpoint ipc:laya_service
cpp\build-cuda\bin\Release\laya-lf-service.exe --cuda --variant multilingual
```

| 参数 | 说明 |
|---|---|
| `--models DIR` | checkpoint 根（扁平或嵌套布局均可；含 `laya\` 或 `laya-multilingual\`），默认从 exe 向上查找最近的 `models` |
| `--variant NAME` | `english` / `multilingual` / `typed-decisions`，默认 `multilingual` |
| `--endpoint ADDR` | 默认 `ipc:laya_service`，**与 Python 版相同**，二选一启动 |
| `--cpu` / `--cuda` / `--auto` | 后端选择，默认 **`--auto`**：有可见 CUDA 设备就上 GPU，没有就走 CPU（并在日志里说明）。`--cuda` 不会静默回落，无设备直接退出码 7 |
| `--no-idle-exit` | 常驻不退出。**现在是默认行为**，保留该参数只为兼容旧脚本 |
| `--idle-exit` | 显式要求旧的空闲退出：90 s 无调用 + 5 s 宽限后自行结束 |

启动时会**预加载**默认 checkpoint（约 7 s），之后 `predict` 是 0.7 s 级；
不预加载的话，第一个调用要自己吃这 7 s，看起来像服务卡死。

九个 API，与 Python 版同名同信封：

```
laya.health  laya.catalog  laya.predict  laya.route  laya.batch
laya.echo    laya.ping     laya.bye      laya.shutdown
```

## 7. 部署到 demo 目录

编译产出（或本机部署目录）通常包含：

```
laya-lf-service.exe  laya-cli.exe  laya.dll  ggml.dll  ggml-base.dll  ggml-cpu.dll
icuuc77.dll  icuin77.dll  icudt77.dll
```

ICU 的 DLL 直接拷在 exe 旁边，**不依赖 PATH**（实测过）。启动示例：

```powershell
demos\lazarus\Binary\laya-lf-service.exe --models cpp\models --variant multilingual
```

`--models` 必须显式给：那个目录下没有 `models\`，默认探测会落空。

那份 `laya-lf-service.exe` 现在（2026-12-08 15:10）是**从当前源码重编的 CPU 版**，
支持 `--auto` / `--cuda` / `--cpu`，启动时会打印 `build:` / `cuda devices:` /
`device mode:` 三行。旧的两个二进制改名留档：`laya-lf-service.cpu-1330.bak`、
`laya-lf-service.avx2-slow.bak`（`<demos>` 盘不能删目录、也常有文件被句柄占住，只能改名）。

### 7.1 CUDA 便携包

`cpp\deploy-cuda\` 是"拷走就能跑"的 GPU 运行集，内容与用法见同目录
`README-cuda.txt`：

```
laya-lf-service.exe   cublas64_12.dll   cublasLt64_12.dll
LingoFuse64.dll       z_ipc_64.dll      mimalloc64.dll   mimalloc-redirect.dll
start-cuda.cmd        README-cuda.txt
```

模型走 `.\models` 或 `..\models` 探测（在 `cpp\deploy-cuda` 里正好命中上级的
`cpp\models`）。`start-cuda.cmd` 用 `--cuda` 启动：宁可退出码 7 也不静默用 CPU。

换 Python 版时，先停掉 C++ 服务（同一 endpoint 只能有一个），再
`python python\laya.py`；demo 只管连 `ipc:laya_service`，看不出后端换了语言。
注意：**默认 Python 服务是纯 CPU**，想要 GPU 就必须起 C++ CUDA 版那份。

## 8. 实测记录（本机，2026-12-07）

| 项 | 结果 |
|---|---|
| CPU 构建 | 成功，`build-cpu\bin\Release\` 出 `laya-cli.exe` / `laya-lf-service.exe` |
| 服务启动 | `listening on ipc:laya_service`，预加载 multilingual 7.1 s |
| `laya.ping` | 202 ms 往返 |
| `laya.echo`（中文载荷） | 100 ms 往返，字节原样返回 |
| `laya.predict`（2 个问题，中文 state） | 803 ms 往返，服务端推理 669~720 ms |
| `laya.cli` 单条推理 | 366 ms（模型已热） |
| 从 `demos\lazarus\Binary` 启动 | 正常，ICU 从同目录加载 |
| CUDA 构建 | 未实测（本机无 CUDA toolkit） |

## 9. 构建时踩到的三个坑（已修在源码/CMake 里）

1. **`/utf-8`**：`tokenizer.cpp` 里有 `"▁"`（U+2581）字面量，中文 Windows 默认
   按 GBK 读源码，MSVC 直接报 `C2001: newline in constant`。根 CMakeLists 已加
   `add_compile_options(/utf-8)`。
2. **`WINDOWS_EXPORT_ALL_SYMBOLS`**：ggml 的 CMakeLists 把 `BUILD_SHARED_LIBS` 打开，
   laya 跟着变 DLL，但源码没有 `dllexport`，`laya-cli` 链接时报 `LNK1181: laya.lib`。
   已给 `laya` 目标打开自动导出。
3. **LingoFuse 三步不能省**：`LF_LoadLibrary()` → `LF_PrepareService()` →
   `LF_PrepareClient(addr, app)`。少了 `PrepareClient`，服务能监听、`health` 却回空；
   `LF_LoadLibrary` 少了，所有 `LF_*` 都打在空函数指针上。
   回包必须走 `LF_WriteStringBytes`（自带 NUL 与游标处理），手搓
   `LF_WriteBuffer + '\0'` 会出现"服务端写完了、客户端收不到"。

## 10. 清理

```powershell
pwsh -File clean.ps1 -Force
```

只删 `build-*`，不动 `models\`、源码和 `LF\`。

## 11. 双后端验收：同一个 Pascal demo 挂两版服务（2026-12-07 实测）

验收口径：`demos\lazarus\Binary\_176_Laya_Triage_VCL.exe -selftest`
是同一个可执行文件，只在外面换服务端进程，demo 不重编译、不改参数、不改 endpoint。

| 后端 | 启动方式 | attach | predict 往返 | 返回 |
|---|---|---|---|---|
| Python | `python python\laya.py`（需 `demos\runtime` 在 PATH） | 2781 ms | 14875 ms（含 torch 首次预热） | 5 answers，model=`laya-rl-agent` |
| C++ | `laya-lf-service.exe --models cpp\models --variant multilingual` | 2782 ms | 4531 ms | 5 answers，model=`laya-rl-agent` |
| C++（Delphi 全量重编后再测） | 同上 | 2765 ms | 4218 ms | 同上，逐题分数完全一致 |

两版逐题结果一致：intent=refund p=0.998 conf=0.989、is_urgent noul=0.019 conf=0.981、
frustration score=2.08、refund_requested noul=0.474、churn_risk noul=0.020。

证据日志（同目录）：`_176_Laya_Triage_VCL_python.log`（Python 后端）、
`_176_Laya_Triage_VCL_cpp.log`（C++ 后端）。

### 11.1 五个 demo 全部挂到 C++ 后端跑通

| demo | attach | 结果 |
|---|---|---|
| `_176_Laya_Triage_VCL` | 2765~2782 ms | 5 题全出，见上表 |
| `_177_Laya_Moderation_FMX` | 2797 ms | predict 3921 ms，toxic/harassment/threat 等 5 题全出 |
| `_178_Laya_Batch_VCL` | 2672 ms | 批量 6 条全成功，22110 ms，写出 `_178_Laya_Batch_VCL_output.csv` |
| `_179_Laya_Health_LCL` | 3984 ms | selftest done in 10031 ms |
| `_180_Laya_Gov_Dispatch` | — | department=人社 p=0.999、urgency=1.76、emotion=1.65 |
| `_181_Laya_Industry_Suite` | — | 67 行日志走完全部行业样例，截图后正常退出 |

### 11.2 批量路径的两版逐条一致性（最强证据）

`_178_Laya_Batch_VCL` 同一份 6 条工单输入，先后挂两个后端：

| 工单 | C++ 版 | Python 版 |
|---|---|---|
| T-1001 | 退款申请 p=0.970 conf=0.922 | 退款申请 p=0.970 conf=0.922 |
| T-1002 | 技术支持 p=0.997 conf=0.985 | 技术支持 p=0.997 conf=0.985 |
| T-1003 | 技术支持 p=0.609 conf=0.378 | 技术支持 p=0.609 conf=0.378 |
| T-1004 | 退款申请 p=0.366 conf=0.191 | 退款申请 p=0.366 conf=0.191 |
| T-1005 | 技术支持 p=0.384 conf=0.346 | 技术支持 p=0.384 conf=0.346 |
| T-1006 | 账单咨询 p=0.995 conf=0.979 | 账单咨询 p=0.995 conf=0.979 |

6 条概率与置信度逐位相同，只有总耗时不同（C++ 22110 ms / Python 14171 ms，
Python 那边是批量并行、C++ 这边串行逐条推理）。

操作要点：同一 endpoint 只能有一个服务端，换后端前先把上一个停掉；
demo 不启动服务，只连 `ipc:laya_service`。

## 12. 编译面确认（Delphi / FPC / Linux）

| 面 | 命令 | 结果 |
|---|---|---|
| Delphi Win64 | `pwsh -File demos\build\build_delphi.ps1 <proj> -Config Release` | `_176/_177/_178/_180/_181` 全部 exit 0（0 error，只有既有 warning） |
| FPC / Lazarus | `pwsh -File demos\build\build_lazarus.ps1 _179_Laya_Health_LCL\_179_Laya_Health_LCL.lpi` | `[build_lazarus] ok`，出 `Binary\_179_Laya_Health_LCL.exe`，17 warning / 21 hint |
| Linux x86-64 | 见下 | 全部目标编译通过，含 `laya-lf-service` |

Linux 一条用的就是本目录这棵树（同一份 `CMakeLists.txt`、`src/lf_service.cpp`、`LF\`），
在 Ubuntu 22.04 / gcc 11.4 / ICU 70.1 上：

```bash
git clone --depth 1 https://github.com/lkarlslund/laya.cpp && cd laya.cpp
git submodule update --init --recursive --depth 1
pip install --user cmake          # 上游要求 CMake >= 3.24，系统自带 3.22 不够
cmake -S . -B build-linux -DCMAKE_BUILD_TYPE=Release -DLAYA_CUDA=OFF
cmake --build build-linux --parallel 4
```

产物：`bin/laya-cli`、`bin/laya-lf-service`（ELF 64-bit x86-64）、`liblaya.so`、
ggml 的 `libggml*.so`。`LingoFuse.c` 与 `lf_service.cpp` 的平台分支
（`#ifdef _WIN32` / `<unistd.h>`）已经在源码里，Linux 侧不需要改。

运行时另说：Linux 上要真正跑起来还需要一份 Linux 版的 LingoFuse 运行时
（Windows 侧是 `LingoFuse64.dll`），这一步按约定没做，属于后续工作。


## 13. 单文件静态构建：laya-lf-service.exe 不再需要一堆 DLL

`demos\lazarus\Binary\laya-lf-service.exe` 现在是**单文件**：33.8 MB，
导入表里只剩 `KERNEL32.dll` 和 `ADVAPI32.dll`，没有 `laya.dll`、没有
`ggml*.dll`、没有 `icu*.dll`，也不依赖 VC 运行库（/MT）。目录里只保留
LingoFuse 运行时那三个 DLL（`LingoFuse64.dll`、`z_ipc_64.dll`、
`mimalloc64.dll`，加 `mimalloc-redirect.dll`）——那是 LF 自身的动态库，
所有 LF 程序共用，无法静态化。

### 13.1 怎么构建

```powershell
# 静态 ICU 根目录（见 13.2）：include\unicode\*.h + lib64\icuuc.lib、icuin.lib、icudt.lib
pwsh -File cpp\build_static.ps1
```

脚本等价于：

```powershell
cmake -S cpp -B <temp>\laya-static -G "Visual Studio 17 2022" -A x64 `
  -DLAYA_PORTABLE=ON -DLAYA_CUDA=OFF -DBUILD_TESTING=OFF `
  -DICU_ROOT=<temp>\icu\static `
  -DLAYA_ICU_DATA_FILE=<temp>\icu\static\icudt77l.dat
cmake --build <temp>\laya-static --config Release --target laya-lf-service -- /m
```

`LAYA_PORTABLE=ON` 打开上游自带的 `cmake/Portable.cmake`：`BUILD_SHARED_LIBS=OFF`
（ggml 与 laya 变静态）、MSVC 运行库换成 `/MT`。三条关键改动：

1. **ggml/laya 静态**：`BUILD_SHARED_LIBS=OFF` 在 `add_subdirectory(third_party/ggml)` 之前生效，
   否则 ggml 的 CMakeLists 会把 `BUILD_SHARED_LIBS` 强制打开，laya 又变回 DLL。
2. **ICU 静态**：`LAYA_PORTABLE` 会加 `U_STATIC_IMPLEMENTATION`，所以必须链接静态
   `icuuc.lib` / `icuin.lib`，不能是 DLL 导入库。
3. **ICU 数据内嵌**：`-DLAYA_ICU_DATA_FILE=<icudt77l.dat>` 让 CMake 生成
   `laya-icudata.rc`（`ICUDT77L RCDATA`）并把 `src/icu_static_data.cpp` 编进服务；
   那个文件的全局对象在 CRT 启动阶段就调 `udata_setCommonData()`，早于 main()，
   所以第一次分词时数据已经就位。

### 13.2 静态 ICU 是怎么来的（`<temp>`\icu\static）

上游 ICU 77.1 的 VS 解决方案只出 DLL，没有静态配置，这里手工做了三件：

1. `common.vcxproj` / `i18n.vcxproj` 复制成 `*_static.vcxproj`：
   `ConfigurationType=StaticLibrary`、加 `U_STATIC_IMPLEMENTATION`、
   `RuntimeLibrary` 从 `MultiThreadedDLL` 改 `MultiThreaded`（必须和 `/MT` 对齐，
   否则 LNK2038）。**OutDir 一定不能和 DLL 工程共用**，否则静态编译的 obj 会把
   DLL 工程的 obj 覆盖，链接出来的 `icuuc77.dll` 缺少导出符号。
2. 数据：`pkgdata -m dll` 生成 `icudt77.dll` 与 `icudt77l.dat`；静态构建只需要
   那个 `.dat`。现有这份是从已部署的 `icudt77.dll` 的 `.rdata` 段原样取出的
   （文件偏移 1024 起、长度 31895632，头部 `90 00 da 27 ... CmnD`），
   版本 77.1，与先前 DLL 版完全同源，所以分词结果逐位一致。
3. `lib64\icudt.lib` 放一个只定义 `icudt77_dat` 符号的桩静态库（850 字节）：
   静态 ICU 的 `udata.cpp` 需要一个数据符号才能链接，真实数据由 13.1 的资源注入。

### 13.3 验收（2026-12-07，本机 TestHost-5）

| 项目 | 结果 |
|---|---|
| 导入表 | `KERNEL32.dll`、`ADVAPI32.dll`，无 ICU / ggml / laya / VC 运行库 |
| 干净目录启动 | 只放 exe + LF 三个 DLL，`--models cpp\models --variant multilingual` 正常 |
| `_176` 分诊 | attach 2828 ms、predict 5437 ms，5 题答案与动态 C++ 版**逐字段相同** |
| `_178` 批量 | 6/6 成功 23125 ms，6 条意图/概率/置信度与旧 C++ 版、Python 版逐位相同 |
| `_177 / _179 / _180 / _181` | 全部跑通（FMX 4531 ms、LCL done 10531 ms、政务 6/7 归口、行业 67 行） |

与 Python 后端的对照：概率、置信度、score 全部相同（intent 0.998/0.989、
is_urgent 0.019/0.981、frustration 2.08、refund_requested 0.474、churn_risk 0.020）。
唯一差异是 choice 类题目的 `ans_conf` 字段（Python 0.998 / C++ 0.989），
这是两个实现早有的口径差异，与静态链接无关，静态版与动态 C++ 版完全一致。

### 13.4 部署目录自包含（2026-12-07，TestHost-1）

`demos\lazarus\Binary\` 现在是自包含部署目录：

```
Binary\
  laya-lf-service.exe        # 静态单文件（35,476,480 B）
  LingoFuse64.dll / z_ipc_64.dll / mimalloc64.dll / mimalloc-redirect.dll
  models\                    # 从 cpp\models 整体拷贝（36 文件，2.208 GB）
    laya\model.safetensors            # english 803.6 MB
    laya\multilingual\model.safetensors  # 614.0 MB（默认变体）
    laya\typed-decisions\model.safetensors # 803.6 MB
    laya\*\tokenizer\...
  _176.._181 六个 demo exe 与日志/截图
```

服务 `--models` 缺省解析顺序（见 `src/lf_service.cpp` 的 `parse()`）：
先 `<exe 目录>\models`，不存在再试 `<exe 目录>\..\models`；
`--variant` 缺省 `multilingual`。因此在 Binary 目录内直接启动即可，无需任何参数：

```
cd /d demos\lazarus\Binary
laya-lf-service.exe --no-idle-exit
```

启动横幅应显示 `models=demos\lazarus\Binary\models`。
实测（TestHost-1，CPU）：无参数启动 → 预载 multilingual 6085 ms；
`_176 -selftest` attach 2688 ms、predict 4344/4453 ms，
intent=refund p=0.998 conf=0.989，其余四题与历史静态 C++ / Python 数值一致。
注意：模型根按 exe 所在目录（GetModuleFileName）解析，与启动时的当前工作目录无关，
整目录拷贝到别的机器/别的盘后仍可直接运行（LF 四件套 DLL 仍需随 exe 一起带走）。

## 14. CPU 极限优化（2026-12-07，TestHost-5 实测）

目标：把 `laya.cpp` 纯 CPU 前向从“比 Python/torch 慢一个数量级”拉到同一水平，且
仍然交付**单文件静态 exe**（不带 DLL）。全部改动都在 `src/runtime.cpp`、
`src/cpu_gemm.cpp`、`CMakeLists.txt`、`build_static.ps1` 里，第三方 ggml 只加了
`set_source_files_properties`，不引入任何运行期依赖。

### 14.1 逐级实测（同一台机器，5 题 batch，输入 `<temp>\bench5.jsonl`）

机型：多核 x86-64 CPU，8 物理核 / 16 逻辑核，bench 输入 len=92、batch=5。

| 阶段 | 配置 | compute 耗时 | 备注 |
|------|------|--------------|------|
| 基线 | 4 线程 + ggml 自带 F32 mul_mat | 3180–3405 ms | 原实现 |
| 线程 | 8 / 12 / 16 线程（AVX2） | 1540 / 1233 / 1744 ms | 16 线程超订阅反而退化 |
| ISA | AVX-512 构建，12 线程 | 1233–1296 ms | ggml F32 GEMM 对 AVX-512 收益有限 |
| 自研 GEMM | 分块 GEMM + 向量化 QKV pack | 927 → 874 ms | `laya.pack-qkv` 196.8 → 5.4 ms |
| OpenBLAS | 静态 OpenBLAS 行切分，12 线程 | **435–455 ms** | `laya.cpu-linear` 552 → 219 ms |

端到端（Pascal demo `_176`，服务常驻）：predict **4344 ms → 1015–1031 ms**。

### 14.2 改了什么

1. `runtime.cpp: cpu_thread_count()`：线程数可配（`LAYA_CPU_THREADS`），缺省取逻辑核
   的 3/4（16 逻辑 → 12；8 核纯物理机不受影响）。原实现固定 4 线程。
2. 持久化 `ggml_threadpool`：ggml 默认每次 `graph compute` 新建 4 线程池，现在整模型
   只建一次；`LAYA_THREADPOOL_POLL` 可调空闲轮询级别。
3. 构建加 AVX-512：`build_static.ps1 -CpuIsa avx512` → `GGML_AVX512=ON` +
   `/arch:AVX512`（F/CD/BW/DQ/VL 全开）。**交付的 exe 需要 AVX-512**，无此指令集的
   机器请用 `-CpuIsa avx2` 重编。
4. `src/cpu_gemm.cpp`：自研 12×16 分块 FP32 GEMM（AVX-512/AVX2/标量三路）替换
   `ggml_mul_mat`；`cpu_qkv_pack` 用「component/row/head/token」自然顺序的嵌套循环消掉
   每元素 4 次整数除法，rope 用 4 组 zmm 一次转完一个 head（196.8 → 5.4 ms，36 倍）。
5. 静态 OpenBLAS（可选，推荐）：`-OpenBlas <openblas-static>` 后线性层走
   `cblas_sgemm`，每个 ggml 工作线程负责一段 16 对齐的行切片。

### 14.3 运行时开关

| 环境变量 | 作用 |
|----------|------|
| `LAYA_CPU_THREADS=12` | 覆盖线程数（缺省逻辑核 3/4） |
| `LAYA_LOG_COMPUTE=1` | 打印 `[laya] compute X ms (batch=.. len=..)` |
| `LAYA_THREADPOOL_POLL=0..100` | ggml 空闲轮询级别，缺省 50 |
| `LAYA_GEMM_DEBUG=1` | 打印每次 GEMM 的 M/N/K |

### 14.4 静态 OpenBLAS 的构建要点（踩坑记录）

用的是 **MinGW 编译、MSVC 链接**，所以必须满足「无 Fortran、无 LAPACK、无 TLS」：

```
cmake -S OpenBLAS-0.3.28 -B ob-build -G "MinGW Makefiles" \
      -DCMAKE_C_COMPILER=gcc -DCMAKE_BUILD_TYPE=Release \
      -DBUILD_SHARED_LIBS=0 -DDYNAMIC_ARCH=0 -DTARGET=SKYLAKEX \
      -DUSE_THREAD=1 -DUSE_TLS=0 -DUSE_OPENMP=0 \
      -DNO_LAPACK=1 -DNOFORTRAN=1 -DINTERFACE64=0
mingw32-make -j8      # 产物 lib/libopenblas.a ≈ 8.3 MB
```

产物按 `<root>/include/cblas.h`、`<root>/lib/libopenblas.lib` 摆放，`src/mingw_chkstk.asm`
（栈探测桩，MSVC 没有 `___chkstk_ms`）和 `src/openblas_msvc_shim.c`
（`__mingw_fprintf/__mingw_vfprintf/__mingw_snprintf/__imp__cprintf`）负责补齐 MinGW CRT
符号，CMake 在 `MSVC` 且设了 `LAYA_OPENBLAS_ROOT` 时自动加入。

必须避开的三个坑：

1. `USE_TLS=1` 的库**无法**被 MSVC 链接后正常工作：MinGW 的 `__thread` 变量在 MSVC
   映像里读到的是错误槽位，`openblas_set_num_threads(1)` 写不进去，结果是「只有第一个
   线程算、其余返回空」——症状是全模型输出变成近似均匀分布。改成 `USE_TLS=0`
   （内存池用真锁保护）后，8 线程并发调用逐元素误差为 0。
2. `USE_THREAD=0` 的库看似更快，但内存池没有锁，多线程并发调用会静默写坏结果。
   本项目必须用 `USE_THREAD=1 -DUSE_TLS=0`。
3. 转置调用 + 行切分时，`op(A)` 的第 m0 行是 A 的第 m0 列，指针偏移必须是 `K*m0`
   而不是 `m0`；写成 `m0` 会得到「7/8 的切片全错」这种很像并发 bug 的现象。

### 14.5 复现与验收

```
pwsh -NoProfile -File cpp\build_static.ps1 -WithCli -CpuIsa avx512 -OpenBlas <openblas-static>
```

* 语法面：`laya-cli.exe --cpu --fp32 --model cpp\models\laya --variant multilingual`
  读 JSONL，`LAYA_LOG_COMPUTE=1` 看 compute 耗时。
* 一致性：1 / 12 / 14 线程三次运行逐字段相同；与不带 OpenBLAS 的内置 GEMM 版本
  （`-OpenBlas` 省略）答案逐字段相同。
* 六个 Pascal demo 全部跑通（`_176` 1031 ms、`_178` 6/6 4188 ms、`_179` 797 ms、
  `_177/_180/_181` 正常出答案），服务由人工启动，demo 不自启。
