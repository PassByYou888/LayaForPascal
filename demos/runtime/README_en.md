# Demo runtime support

Compiled Laya demos link the LingoFuse Pascal bridge dynamically. Keep these four
Windows x64 DLLs in the same directory as the demo executable:

- `LingoFuse64.dll` — LingoFuse IPC service/client runtime (MIT, `LICENSES/LingoFuse-MIT.txt`).
- `z_ipc_64.dll` — LingoFuse local IPC transport used by `LingoFuse64.dll` (MIT).
- `mimalloc64.dll` — allocator used by the LingoFuse runtime (MIT, `LICENSES/mimalloc-MIT.txt`).
- `mimalloc-redirect.dll` — mimalloc shim loaded alongside `mimalloc64.dll` (MIT).

Copy them after building or cloning:

```bat
demos\runtime\copy_runtime.cmd
```

or with PowerShell:

```powershell
pwsh -File demos/runtime/copy_runtime.ps1
pwsh -File demos/runtime/copy_runtime.ps1 -Target <workspace>\Binary
```

The default target copies into `demos/lazarus/Binary` and `demos/delphi/Binary`.
The compile-time raster and Z library closure is already in `dep/` (MemoryRaster,
AGG, JPEG, JLS, WebP, Z base, Z.Learn and LingoFuse bridge units); no extra compile
packages are needed beyond the IDE/RTL stated in the root README.

Demos do not start a model service themselves. Start either backend first so it
listens on `ipc:laya_service` (Python or C++), then run a demo, optionally with
`-selftest` for an automated attach/predict/screenshot pass.
