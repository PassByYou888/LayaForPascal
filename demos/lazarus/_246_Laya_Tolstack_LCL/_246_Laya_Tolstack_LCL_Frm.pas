unit _246_Laya_Tolstack_LCL_Frm;
// ============================================================================
//  _246_Laya_Tolstack - a four-part axial clearance chain: too thin or too thick?
//
//  Why this demo exists: the drawing says 0.12 mm clearance on a gearbox end
//  cover, but four tolerances stack up. Worst case the clearance is -0.02 mm, so
//  the cover binds. Yet out of ten thousand units maybe a few dozen actually
//  bind. Tightening every tolerance costs money on every part; releasing on
//  statistics costs a first-piece check and shim selection. That argument is
//  what this board settles.
//
//  Model: gap = A - B - C - D with each di = nominal +/- tol.
//         worst case gmin = nom - sum(tol);
//         RSS sigma = sqrt(sum((tol/sqrt(3))^2)), P(gap<0) = Phi(-nom/sigma);
//         then 200000 Monte Carlo assemblies (on the runner thread) to see the
//         real distribution and settle the argument with numbers.
//
//  Port notes:
//    * the LCG is deliberately kept in 32-bit Integer arithmetic with the
//      $7FFFFFFF mask; FPC wraps the multiply exactly like Delphi does, so the
//      Monte Carlo bin counts - and therefore p_mc - come out identical;
//    * RGB() is a Windows macro, hence the local MakeRGB() packer;
//    * Phi() is the Abramowitz-Stegun 7.1.26 erf approximation, verbatim.
//
//  Files next to the exe (relative names only):
//      _246_Laya_Tolstack_LCL_service.json / _run.log / _stats.csv / _screen.png
//      _246_Laya_Tolstack_LCL_chart.png
//
//  Command line: -selftest     log three shim settings, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;

  PXMM: Double = 1200.0;    // 1 mm = 1200 px, one ruler for every band
  ZEROX = 320;              // canvas x of the 0 line

  NDIM = 4;
  MCN = 200000;             // Monte Carlo assemblies
  NBIN = 64;                // histogram bins

  HIST_X0 = 60; HIST_X1 = 600;
  HIST_Y0 = 360; HIST_Y1 = 468;   // bars sit on 468, top at 360
  HIST_LO: Double = -0.10; HIST_HI: Double = 0.30;

type
  TDim = record
    Name: string;           // A housing
    Nom: Double;            // nominal
    Tol: Double;            // +/- tolerance
    Sign: Integer;          // +1 increases the gap, -1 decreases it
    Note: string;
  end;

  TLayaTolstackForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgBoard: TImage;
    pnlRight: TPanel;
    lblCap1: TLabel;
    lblV1: TLabel;
    lblCap2: TLabel;
    lblV2: TLabel;
    lblCap3: TLabel;
    lblV3: TLabel;
    lblCap4: TLabel;
    lblV4: TLabel;
    btnShimUp: TButton;
    btnShimDn: TButton;
    btnReMC: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnShimUpClick(Sender: TObject);
    procedure btnShimDnClick(Sender: TObject);
    procedure btnReMCClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FLog: TLayaRunLog;
    FConfig: TLayaServiceConfig;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FStates: TStringList;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FBaseName: string;
    FChart: TBitmap;

    FDims: array[0..NDIM - 1] of TDim;
    FShimIdx: Integer;

    FNom, FTolSum, FGMin, FGMax: Double;
    FSig, FPNeg: Double;
    FMCDone: Boolean;
    FHist: array[0..NBIN - 1] of Integer;
    FMCMin, FMCMax, FMCPNeg: Double;
    FMCBelow: Integer;

    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    procedure InitDims;
    procedure Recalc;
    procedure RunMC;
    function  Phi(const z: Double): Double;
    function  PEff: Double;
    function  ColOf(const v: Double): TColor;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure MCWork;
    procedure MCDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaTolstackForm: TLayaTolstackForm;

implementation

{$R *.lfm}

// Delphi's RGB() is a Windows macro; TColor is 0x00BBGGRR.
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

// Standard normal tail probability, Abramowitz-Stegun 7.1.26 (error < 1.5e-7).
function TLayaTolstackForm.Phi(const z: Double): Double;
var
  t, y: Double;
  s: Integer;
begin
  t := Abs(z) / Sqrt(2);
  y := 1 + t * (0.0705230784 + t * (0.0422820123 + t * (0.0092705272 +
       t * (0.0001520143 + t * (0.0002765672 + t * 0.0000430638)))));
  y := 1 - 1 / (y * y * y * y * y * y * y * y * y * y * y * y * y * y * y * y);
  if z < 0 then s := -1 else s := 1;
  Result := 0.5 * (1 + s * y);
end;

function TLayaTolstackForm.PEff: Double;
begin
  // decisions use the measured rate when the Monte Carlo has run
  if FMCDone then Result := FMCPneg / 100 else Result := FPNeg;
end;

procedure TLayaTolstackForm.InitDims;
begin
  // gearbox end cover axial chain: gap = A - B - C - D
  FDims[0].Name := 'A 箱体两止口'; FDims[0].Nom := 30.00; FDims[0].Tol := 0.05;
  FDims[0].Sign := 1;  FDims[0].Note := '铸件，公差大';
  FDims[1].Name := 'B 轴承宽';     FDims[1].Nom := 12.00; FDims[1].Tol := 0.03;
  FDims[1].Sign := -1; FDims[1].Note := '外购件，稳定';
  FDims[2].Name := 'C 隔套长';     FDims[2].Nom := 17.60; FDims[2].Tol := 0.04;
  FDims[2].Sign := -1; FDims[2].Note := '车削件';
  FDims[3].Name := 'D 调整垫片';   FDims[3].Nom := 0.28;  FDims[3].Tol := 0.02;
  FDims[3].Sign := -1; FDims[3].Note := '按选配装，可改';
  FShimIdx := 3;
end;

procedure TLayaTolstackForm.Recalc;
var
  i: Integer;
  s, ss: Double;
begin
  FNom := 0; FTolSum := 0; ss := 0;
  for i := 0 to NDIM - 1 do
    begin
      FNom := FNom + FDims[i].Sign * FDims[i].Nom;
      FTolSum := FTolSum + FDims[i].Tol;
      ss := ss + Sqr(FDims[i].Tol / Sqrt(3));
    end;
  FGMin := FNom - FTolSum;
  FGMax := FNom + FTolSum;
  FSig := Sqrt(ss);
  if FSig > 1e-9 then FPNeg := Phi(-FNom / FSig) else
    if FNom < 0 then FPNeg := 1 else FPNeg := 0;
end;

// 200000 assemblies with a fixed-seed 31-bit LCG, so the histogram (and p_mc)
// is reproducible run after run and comparable against the Delphi build.
procedure TLayaTolstackForm.RunMC;
var
  i, k, b, seed: Integer;
  g, u: Double;
begin
  for b := 0 to NBIN - 1 do FHist[b] := 0;
  FMCBelow := 0; FMCMin := 1e9; FMCMax := -1e9;
  seed := 20261209;
  for k := 0 to MCN - 1 do
    begin
      g := 0;
      for i := 0 to NDIM - 1 do
        begin
          seed := (seed * 1103515245 + 12345) and $7FFFFFFF;
          u := seed / 2147483648.0;
          g := g + FDims[i].Sign * (FDims[i].Nom + FDims[i].Tol * (2 * u - 1));
        end;
      if g < FMCMin then FMCMin := g;
      if g > FMCMax then FMCMax := g;
      if g < 0 then Inc(FMCBelow);
      b := Trunc((g - HIST_LO) / (HIST_HI - HIST_LO) * NBIN);
      if (b >= 0) and (b < NBIN) then Inc(FHist[b]);
    end;
  FMCPNeg := FMCBelow * 100.0 / MCN;
  FMCDone := True;
end;

function TLayaTolstackForm.ColOf(const v: Double): TColor;
begin
  if v < 0 then
    Result := MakeRGB(196, 60, 56)
  else if v < 0.05 then
    Result := MakeRGB(224, 140, 60)
  else if v < 0.15 then
    Result := MakeRGB(70, 160, 110)
  else
    Result := MakeRGB(60, 120, 180);
end;

procedure TLayaTolstackForm.Render;
var
  cv: TCanvas;
  i, k, x, y, bx, bw, bh: Integer;
  xi, xi2, v: Double;
  txt: string;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := TColor($002B2B2B);
  cv.Pen.Width := 1;

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '公差 —— 四件一叠，薄了还是厚了');
  cv.Font.Size := 9; cv.Font.Style := []; cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 27, Format('名义间隙 %.3f mm，Σ公差 %.2f mm；灰条 = 最坏情况 %.3f…%.3f，蓝条 = ±3σ %.3f…%.3f',
    [FNom, FTolSum, FGMin, FGMax, FNom - 3 * FSig, FNom + 3 * FSig]));

  // ---------- four tolerance bands on one ruler ----------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(16, 52, '四件的公差带（同一把尺，绿=增环 红=减环）');
  cv.Font.Size := 9; cv.Font.Style := [];

  cv.Pen.Color := TColor($00D0D0D0);
  cv.MoveTo(ZEROX, 74); cv.LineTo(ZEROX, 228);

  for k := 0 to NDIM - 1 do
    begin
      y := 78 + k * 36;
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($00505050); cv.Font.Size := 9;
      cv.TextOut(16, y + 1, Format('%s  %.2f ±%.2f', [FDims[k].Name, FDims[k].Nom, FDims[k].Tol]));
      cv.Font.Color := TColor($00808080); cv.Font.Size := 8;
      cv.TextOut(16, y + 15, FDims[k].Note);

      x := Round(ZEROX - FDims[k].Tol * PXMM);
      bw := Round(FDims[k].Tol * 2 * PXMM);
      cv.Brush.Style := bsSolid;
      if FDims[k].Sign > 0 then cv.Brush.Color := MakeRGB(72, 150, 96)
      else cv.Brush.Color := MakeRGB(196, 86, 78);
      cv.Pen.Color := cv.Brush.Color;
      cv.RoundRect(x, y, x + bw, y + 14, 6, 6);
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($00606060); cv.Font.Size := 8;
      if FDims[k].Sign > 0 then txt := '+' else txt := '−';
      cv.TextOut(x + bw + 4, y + 1, txt);
    end;

  // ---------- resulting clearance interval ----------
  cv.Brush.Style := bsClear;
  cv.Pen.Color := TColor($00C8C8C8);
  cv.MoveTo(16, 236); cv.LineTo(PW - 16, 236);

  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(16, 242, '叠出来的间隙');
  cv.Font.Size := 9; cv.Font.Style := []; cv.Font.Color := TColor($00606060);
  cv.TextOut(140, 243, '灰 = 最坏情况；蓝 = ±3σ 统计；红线 = 0（顶死）');

  // scale axis
  cv.Pen.Color := TColor($00A0A0A0);
  cv.MoveTo(ZEROX - Round(0.10 * PXMM), 320);
  cv.LineTo(ZEROX + Round(0.15 * PXMM), 320);
  cv.Font.Size := 8; cv.Font.Color := TColor($00808080);
  for i := -10 to 15 do
    if (i mod 5) = 0 then
      begin
        x := ZEROX + Round(i * 0.01 * PXMM);
        cv.Pen.Color := TColor($00A0A0A0);
        cv.MoveTo(x, 313); cv.LineTo(x, 318);
        cv.TextOut(x - 12, 318, Format('%.2f', [i * 0.01]));
      end;

  // worst-case bar
  x := ZEROX + Round(FGMin * PXMM);
  bw := Round((FGMax - FGMin) * PXMM);
  cv.Brush.Style := bsSolid; cv.Brush.Color := TColor($00E8E4DC); cv.Pen.Color := TColor($00D0CCC0);
  cv.RoundRect(x, 274, x + bw, 292, 6, 6);

  // +/-3 sigma bar
  x := ZEROX + Round((FNom - 3 * FSig) * PXMM);
  bw := Round(6 * FSig * PXMM);
  cv.Brush.Color := TColor($00E8D8C8); cv.Pen.Color := TColor($00C8A888);
  cv.RoundRect(x, 302, x + bw, 316, 5, 5);
  cv.Brush.Style := bsClear;

  // zero line
  cv.Pen.Color := TColor($00B02020); cv.Pen.Width := 2;
  cv.MoveTo(ZEROX, 258); cv.LineTo(ZEROX, 316);
  cv.Pen.Width := 1;
  cv.Font.Color := TColor($00B02020); cv.Font.Size := 8;
  cv.TextOut(ZEROX + 3, 260, '0');

  // nominal marker
  x := ZEROX + Round(FNom * PXMM);
  cv.Brush.Color := TColor($00202020); cv.Pen.Color := TColor($00202020); cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 3, 270, x + 3, 276);
  cv.Brush.Style := bsClear;
  cv.TextOut(x - 10, 260, Format('%.3f', [FNom]));

  // ---------- histogram of assembled clearance ----------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := TColor($002B2B2B);
  if FMCDone then
    txt := Format('实测 %d 万件装出来的间隙分布', [MCN div 10000])
  else
    txt := '实测分布（还没算）';
  cv.TextOut(16, 342, txt);
  cv.Font.Size := 9; cv.Font.Style := []; cv.Font.Color := TColor($00606060);
  cv.TextOut(250, 343, '柱高 = 件数；0 左边全部是装不进去的');

  bh := HIST_Y1 - HIST_Y0;
  cv.Pen.Color := TColor($00C8C8C8);
  for i := 0 to 3 do
    begin
      y := HIST_Y1 - Round(i * bh / 3);
      cv.MoveTo(HIST_X0, y); cv.LineTo(HIST_X1, y);
    end;
  cv.Pen.Color := TColor($00E0E0E0);
  cv.MoveTo(HIST_X0, HIST_Y1); cv.LineTo(HIST_X1, HIST_Y1);

  if FMCDone then
    begin
      k := 0;
      for i := 0 to NBIN - 1 do if FHist[i] > k then k := FHist[i];
      if k < 1 then k := 1;
      bw := (HIST_X1 - HIST_X0) div NBIN;
      for i := 0 to NBIN - 1 do
        begin
          v := HIST_LO + (i + 0.5) * (HIST_HI - HIST_LO) / NBIN;
          y := HIST_Y1 - Round(FHist[i] / k * (bh - 4));
          x := HIST_X0 + i * bw;
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := ColOf(v);
          cv.Pen.Color := cv.Brush.Color;
          if y < HIST_Y1 then cv.Rectangle(x, y, x + bw - 1, HIST_Y1);
        end;
      cv.Brush.Style := bsClear;
    end;

  // histogram x axis
  cv.Pen.Color := TColor($00A0A0A0);
  cv.Font.Size := 8; cv.Font.Color := TColor($00808080);
  for i := 0 to 4 do
    begin
      v := HIST_LO + i * (HIST_HI - HIST_LO) / 4;
      x := HIST_X0 + Round(i * (HIST_X1 - HIST_X0) / 4);
      cv.MoveTo(x, HIST_Y1); cv.LineTo(x, HIST_Y1 + 4);
      cv.TextOut(x - 14, HIST_Y1 + 6, Format('%.2f', [v]));
    end;
  cv.TextOut(HIST_X1 + 4, HIST_Y1 + 6, 'mm');

  // zero vertical line in the histogram
  x := HIST_X0 + Round((0 - HIST_LO) / (HIST_HI - HIST_LO) * (HIST_X1 - HIST_X0));
  cv.Pen.Color := TColor($00B02020); cv.Pen.Width := 2;
  cv.MoveTo(x, HIST_Y0 - 6); cv.LineTo(x, HIST_Y1);
  cv.Pen.Width := 1;
  cv.Font.Color := TColor($00B02020); cv.Font.Size := 9;
  cv.TextOut(x + 4, HIST_Y0 + 2, '顶死');

  // verdict
  cv.Font.Size := 11; cv.Font.Style := [fsBold];
  if (FGMin >= 0) and (FPNeg < 0.005) then cv.Font.Color := TColor($00306020)
  else if FPneg >= 0.01 then cv.Font.Color := TColor($00A05010)
  else cv.Font.Color := TColor($002020C0);
  cv.TextOut(16, 488, VerdictText);
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := TColor($00707070);
  if FMCDone then
    cv.TextOut(16, 512, Format('蒙特卡洛：干涉 %d 件 / %d 件 = %.3f%%，范围 %.3f…%.3f mm',
      [FMCBelow, MCN, FMCPNeg, FMCMin, FMCMax]));

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaTolstackForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.3f', [FNom]);
  lblV2.Caption := Format('%.3f', [FGMin]);
  lblV3.Caption := Format('%.3f', [FNom - 3 * FSig]);
  if FMCDone then
    lblV4.Caption := Format('%.2f%%', [FMCPNeg])
  else
    lblV4.Caption := Format('%.2f%%', [FPNeg * 100]);
end;

{ ---------------------------------------------------------------- persistence --- }

procedure TLayaTolstackForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('shim|%.3f', [FDims[FShimIdx].Nom]));
    sl.Add(Format('nominal|%.4f', [FNom]));
    sl.Add(Format('tol_sum|%.4f', [FTolSum]));
    sl.Add(Format('worst_min|%.4f', [FGMin]));
    sl.Add(Format('sigma|%.5f', [FSig]));
    sl.Add(Format('p_analytic|%.5f', [FPNeg]));
    sl.Add(Format('p_mc|%.5f', [FMCPNeg / 100]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaTolstackForm.SaveScreenshot;
var
  shot: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  shot := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, shot) then
    FLog.Write_('screenshot : ' + ExtractFileName(shot))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaTolstackForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

function TLayaTolstackForm.LocalKey: string;
begin
  if (FNom <= 0) or (FNom > 0.30) then Result := 'redesign'
  else if FPneg > 0.01 then Result := 'tighten'
  else Result := 'keep';
end;

function TLayaTolstackForm.VerdictText: string;
begin
  if FNom <= 0 then
    Result := Format('名义就只剩 %.3f mm：链本身算错了，先改设计（换薄垫片或减一个环）', [FNom])
  else if FNom > 0.30 then
    Result := Format('名义 %.3f mm 太大：轴向窜动、噪音都来了，垫片要加厚', [FNom])
  else if FPneg > 0.01 then
    Result := Format('统计也顶死 %.1f%%：加严公差，或把垫片按选配分档', [FPneg * 100])
  else if FGMin < 0 then
    Result := Format('最坏情况 %.3f 会顶死，但统计只有 %.2f%%：不必加严，靠首件和选配兜住', [FGMin, FPneg * 100])
  else
    Result := Format('最坏情况也是 %.3f mm，这条链是安全的，签字', [FGMin]);
end;

{ --------------------------------------------------------------- interaction --- }

procedure TLayaTolstackForm.btnShimUpClick(Sender: TObject);
begin
  FDims[FShimIdx].Nom := FDims[FShimIdx].Nom + 0.02;
  if FDims[FShimIdx].Nom > 0.60 then FDims[FShimIdx].Nom := 0.60;
  Recalc;
  LogLine(Format('shim      : 垫片加厚到 %.2f mm → 名义间隙 %.3f，最坏 %.3f，P %.2f%%',
    [FDims[FShimIdx].Nom, FNom, FGMin, FPneg * 100]));
  FMCDone := False;
  Render; UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaTolstackForm.btnShimDnClick(Sender: TObject);
begin
  FDims[FShimIdx].Nom := FDims[FShimIdx].Nom - 0.02;
  if FDims[FShimIdx].Nom < 0.02 then FDims[FShimIdx].Nom := 0.02;
  Recalc;
  LogLine(Format('shim      : 垫片减薄到 %.2f mm → 名义间隙 %.3f，最坏 %.3f，P %.2f%%',
    [FDims[FShimIdx].Nom, FNom, FGMin, FPneg * 100]));
  FMCDone := False;
  Render; UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaTolstackForm.btnReMCClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  TLayaBusy.Show(Self, '正在装 20 万件…', '每件抽 4 个尺寸，落在直方图上');
  FRunner.Start(@MCWork, @MCDone);
end;

procedure TLayaTolstackForm.MCWork;
begin
  RunMC;
end;

procedure TLayaTolstackForm.MCDone;
begin
  TLayaBusy.Hide(Self);
  Render; UpdateKpi;
  LogLine(Format('mc        : %d 件里 %d 件顶死 = %.3f%%（解析 %.3f%%）',
    [MCN, FMCBelow, FMCPneg, FPneg * 100]));
  SaveStatsCsv;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaTolstackForm.AttachService;
begin
  lblService.Caption := '服务：正在连接 ' + FConfig.Endpoint + ' …';
  FreeAndNil(FClient);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  if not FAttachTried then
    begin
      FAttachTried := True;
      FreeAndNil(FManager);
      FManager := TLayaServiceManager.Create(FConfig);
    end;
end;

procedure TLayaTolstackForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
    if ok then
      begin
        ok := FClient.Ping;
        if not ok then msg := 'channel opened but ping failed';
      end;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaTolstackForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
      LogLine('attach ok  : ' + FConfig.Endpoint);
    end
  else
    begin
      lblService.Caption := '服务：连接失败（本机照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaTolstackForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaTolstackForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'An axial clearance chain in a gearbox end cover: clearance = A - B - C - D, where ' +
    'A = 30.00 +/-0.05, B = 12.00 +/-0.03, C = 17.60 +/-0.04 and D (a shim) = %.3f +/-0.02 mm. ' +
    'Nominal clearance is %.3f mm. Worst case (all tolerances at the bad end) gives %.3f mm, ' +
    'so the part can bind. Assuming each tolerance is uniformly distributed, the standard ' +
    'deviation of the clearance is %.4f mm and the probability of a negative clearance, ' +
    'i.e. the part cannot be assembled, is %.2f percent. ' +
    'A Monte Carlo run of %d assemblies shows %.2f percent binding. ' +
    'Question: keep as is and rely on first-piece inspection and shim selection, ' +
    'tighten the tolerances (costs money on every part), or redesign the chain?',
    [FDims[FShimIdx].Nom, FNom, FGMin, FSig, FPneg * 100, MCN, FMCPneg]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Decide what the process engineer should do about this clearance chain, balancing cost against the risk of unassemblable parts.');
  LayaChoiceOption(FQuestions.O['act'], 'keep', 'Accept the design, rely on first-piece check and shim selection');
  LayaChoiceOption(FQuestions.O['act'], 'tighten', 'Tighten tolerances, the binding rate is too high');
  LayaChoiceOption(FQuestions.O['act'], 'redesign', 'The nominal clearance itself is wrong, redesign the chain');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在算这笔账…）';
  TLayaBusy.Show(Self, '正在判加严还是放行…', '模型看概率，本机重算链');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaTolstackForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaTolstackForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 —— 以首件实测为准';
  SaveStatsCsv;
end;

{ -------------------------------------------------------------------- form --- }

procedure TLayaTolstackForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        RunMC;
        LogLine(Format('selftest  : 垫片 %.2f → 名义 %.3f，最坏 %.3f，σ %.4f，P解析 %.2f%%，P实测 %.2f%%（%s）',
          [FDims[FShimIdx].Nom, FNom, FGMin, FSig, FPneg * 100, FMCPneg, LocalKey]));
        FDims[FShimIdx].Nom := 0.34;
        Recalc; RunMC;
        LogLine(Format('selftest  : 垫片 0.34 → 名义 %.3f，最坏 %.3f，P解析 %.2f%%，P实测 %.2f%%（%s）',
          [FNom, FGMin, FPneg * 100, FMCPneg, LocalKey]));
        FDims[FShimIdx].Nom := 0.16;
        Recalc; RunMC;
        LogLine(Format('selftest  : 垫片 0.16 → 名义 %.3f，最坏 %.3f，P解析 %.2f%%，P实测 %.2f%%（%s）',
          [FNom, FGMin, FPneg * 100, FMCPneg, LocalKey]));
        FDims[FShimIdx].Nom := 0.28;
        Recalc; RunMC;
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        FChart.SaveToFile(ExtractFilePath(Application.ExeName) + FBaseName + '_chart.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            Halt(2);
          end;
      end;
    end;
end;

procedure TLayaTolstackForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FMCDone := False;
  FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  InitDims;
  Recalc;
  RunMC;
  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil; FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : 垫片 %.2f，名义 %.3f，最坏 %.3f，P %.2f%% → %s',
    [FDims[FShimIdx].Nom, FNom, FGMin, FPneg * 100, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaTolstackForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  if FTimer <> nil then FTimer.Enabled := False;
  try
    try
      SaveScreenshot;
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    try
      SaveStatsCsv;
    except
      on E: Exception do LogLine('stats error: ' + E.Message);
    end;
    if (FClient <> nil) and FClient.Connected then FClient.Disconnect;
  except
    on E: Exception do LogLine('close error: ' + E.ClassName + ': ' + E.Message);
  end;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaTolstackForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaTolstackForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaTolstackForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
