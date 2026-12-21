# Build and verification record

## 1. Source export

- Configuration: `source-data/codebuilder/LayaForPascal.code_cfg` (6 rules).
- Result: `files selected 377 / files copied 204 / files patched 172 / files verified 208 / directives ok 172 / directives bad 0 / errors 0 / RESULT SUCCESS`.
- Export tree: 8 Laya units in `src/`; `dep/` carries 220 compilation units, 150 `.inc` fragments, 2 `.obj`, 2 `.RES`, 2 `.rc` and 2 `.zFont` font assets.
- `Z.AES.pas` and `Z.Int128.pas` use the clean-room Z-H265 replacements instead of the old unclear mother files.

## 2. Demo collection

- Lazarus: 125 LCL projects from the original `LayaPascal_Demo` (`Common` 7 units), with `Binary/`, `Temp/` and old table-style README/LEDGER removed.
- Delphi: 125 projects from the original `LayaPascal_Demo` (123 VCL, 1 FMX, 1 LCL; `Common` 8 units), with build outputs and old table-style docs removed.
- Both suites keep numbers 176–300 and real project entry files; generated navigation pages only index projects and screenshots live in the root README galleries.
- All 617 `.png`-named files (Lazarus 435, Delphi 182; 500 true PNGs and 117 BMP-header files named `.png`) were converted with the MemoryRaster `png2jpg` tool at quality 50 into `demos/screenshots/lazarus` and `demos/screenshots/delphi`; original PNGs are not committed.

## 3. PascalMake project generation

- Script: `demos/pmmake.pms`, with optimization 2, debug info on, modes Debug/Release, defaultmode Release and win64 platform.
- `pmmake demos\pmmake.pms` produced `projects=250 dproj=124 lpi=126 failed=0 warnings=0`.
- Every project uses relative search paths `.`, `Common`, `..\src`, `..\dep`; `Binary/` and `..\Temp\dcu` are ignored by `.gitignore`.
- `_177_Laya_Moderation_FMX` was read back with `FrameworkType=FMX`; `_179_Laya_Health_LCL` is generated as a Lazarus LCL project by an explicit block.

## 4. Compilation verification

- Baseline full build (`--mode=Release`): Lazarus `pmmake demos\pmmake.pms --build-tree=demos\lazarus --jobs=8 --mode=Release --target=lpi` reported `tree=125 ok=125 failed=0 skipped=0 jobs=8 elapsed=640.4s`; Delphi suite `pmmake demos\pmmake.pms --build-tree=demos\delphi --jobs=6 --mode=Release --target=both` reported `tree=125 ok=125 failed=0 skipped=0 jobs=6 elapsed=419.5s`. The Delphi suite contains 123 VCL `.dproj`, 1 FMX `.dproj` and 1 Lazarus LCL `.lpi` project.
- Attribution and license headers were then prepended to 44 third-party or derived source files (`Z.JLS.*`, `Z.MemoryRaster.JPEG.*`, `Z.MemoryRaster.WEBP.*`, `Z.Learn.NLOPT*`, four LingoFuse units, `Z.MD5.pas`, Blowfish/Serpent fragments) and a second full build passed: Lazarus `tree=125 ok=125 failed=0 skipped=0 jobs=8 elapsed=248.7s`; Delphi suite `tree=125 ok=125 failed=0 skipped=0 jobs=6 elapsed=406.7s`; 500 project builds across both full Release passes, 0 failures.
- The first Delphi run exposed a `${project}` macro expansion problem in the explicit `project` block for `_179_Laya_Health_LCL`; it was fixed by using the explicit relative directory `..\..\Temp\dcu\_179_Laya_Health_LCL`, verified with `lazbuild -B --bm=Release`, and the suite was rebuilt to the 125/125 result above.

## 5. Screenshot and documentation checks

- All 617 JPGs decode as JPEG/JFIF with dimensions matching the source files; header checks passed.
- Root `README.md` and `README_en.md` embed all 617 screenshots exactly once, each with a one-line caption above it; `demos/README*` and `docs/README*` do not duplicate the gallery.
- All Markdown passed the `check_md_layout.ps1` scan: no tables, tabs, box drawing or ASCII diagrams.
- Local links and anchors report 0 broken links; text files are UTF-8 without BOM and CRLF (license texts and binaries follow `.gitattributes`).

## 6. Licensing and third-party audit

- Detailed attribution is in `THIRD_PARTY_NOTICES.md`, full texts in `LICENSES/`, and `dep/README*.md` states that the closure is not all original code.
- Clean AES/Int128 versions are used; remaining risks for font assets, Serpent and some historical implementations are disclosed in README and notices.
