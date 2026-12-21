# Demos

This folder contains 250 buildable examples of the Laya decision engine: 125 Lazarus LCL demos (numbers 176–300) and 125 Delphi-suite demos (123 VCL, 1 FMX and 1 Lazarus LCL project shipped with the Delphi suite, also numbered 176–300). The Lazarus suite is the hand-ported LCL companion of the original Delphi demos.

- [LCL suite](lazarus/README_en.md) — 125 `.lpi` projects sharing 7 helper units in `lazarus/Common`.
- [Delphi VCL/FMX/LCL suite](delphi/README_en.md) — 125 projects (124 `.dpr` files plus one `.lpr` LCL project), sharing 8 helper units in `delphi/Common`.
- [Unified build script](pmmake.pms) — generates and builds all 250 projects with relative paths only.
- Screenshots: all 617 PNG screenshots were converted to JPG at quality 50 and embedded with a one-line caption in the root [`README.md`](../README.md) and [`README_en.md`](../README_en.md) galleries. This folder only navigates the projects and does not duplicate the image gallery.

Build from the repository root (Windows x64, Lazarus 4.8 / FPC 3.2.2, Delphi Studio 37.0):

```text
pmmake demos\pmmake.pms
pmmake demos\pmmake.pms --build-tree=demos\lazarus --jobs=8 --mode=Release --target=lpi
pmmake demos\pmmake.pms --build-tree=demos\delphi --jobs=6 --mode=Release --target=dproj
```

Note: `_179_Laya_Health_LCL` in the Delphi suite is a Lazarus LCL project declared by its own project block in `demos/pmmake.pms`; it stays in `demos/delphi` to preserve the original delivery layout. Buttons that call `laya-lf-service` are only needed for live inference; the offline `-selftest` path does not require the service.
