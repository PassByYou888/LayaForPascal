unit _239_Laya_ColdChain_LCL_Frm;
// ============================================================================
//  _239_Laya_ColdChain - a broken cold chain: release, hold or reject this load
//  (Lazarus/LCL port).
//
//  Why this demo exists: a vaccine shipment runs 8 days with a logger sampling
//  every 10 minutes, and the compressor stopped once. QA gets that curve and has
//  to answer three things: is the mean kinetic temperature still under 8 C, how
//  much shelf life was eaten, and does this load ship, wait for testing, or get
//  rejected. The trap is arithmetic mean temperature ("it was only 6 C on
//  average") - MKT weights the hot stretch far more heavily than the mean does.
//
//  Port notes:
//    * the logger profile keeps the original 32-bit LCG and the 1/6 h sampling;
//    * all physical constants are typed Double (§51 in 22_laya_port.md): a Single
//      grade rounding inside the Arrhenius sum moves MKT in the second decimal;
//    * scenario severities are built from typed SBASE/SSTEP, not from "i*0.10",
//      because the Integer times untyped real product would be Single;
//    * clamping uses the local ClampD helper instead of Min()/Max() on mixed
//      Integer/Double arguments (ambiguous overloads in FPC);
//    * the offline stats keep laya_pick / laya_prob empty by design: the golden
//      CSV next to the VCL build was recorded with the model attached, so those
//      two lines are only reproducible with "-selftest -attach" against a live
//      laya service. All numbers above them are computed locally;
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _239_Laya_ColdChain_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest            log the three severities, snapshot, exit
//                -selftest -attach     same, but ask the live service first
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
  NSAMP = 1152;            // 192 h / 10 min
  NSCEN = 17;
  // Typed on purpose - see the §51 note in the unit header.
  SHIP_H: Double = 192.0;      // 8 days
  DT_H: Double = 1.0 / 6.0;    // one sample per 10 minutes
  T_LO: Double = 2.0;
  T_HI: Double = 8.0;
  T_SET: Double = 4.5;         // compressor set point
  T_REF: Double = 278.15;      // 5 C shelf-life reference
  ACT_E: Double = 83144.0;     // activation energy, J/mol
  R_GAS: Double = 8.314;
  BUDGET_H: Double = 2160.0;   // 3 months of shelf life
  SBASE: Double = 0.40;        // first severity
  SSTEP: Double = 0.10;
  DSTART = 4;                  // 0.80

type
  TLayaColdForm = class(TForm)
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
    btnOrig: TButton;
    btnBetter: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnOrigClick(Sender: TObject);
    procedure btnBetterClick(Sender: TObject);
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
    FSelfTest, FSelfDone, FCaptured, FScreenSaved, FWantService: Boolean;
    FStartTick: Cardinal;
    FBaseName: string;
    FChart: TBitmap;

    FTemp: array[0..NSAMP - 1] of Double;
    FScS, FScMkt, FScRem, FScOver: array[0..NSCEN - 1] of Double;
    FScene: Integer;
    FSev, FMkt, FRemain, FOverH, FMeanT, FMaxT, FPeakH: Double;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    procedure LayoutAll;
    procedure BuildProfile(const Sev: Double);
    procedure ScanAll;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure ServiceProbe;
    function  BuildAdviceState: string;
    function  LocalKey: string;
    function  VerdictText: string;
    function  ScPx(const i: Integer): Integer;
    function  ScFromPx(const X: Integer): Integer;
  end;

var
  LayaColdForm: TLayaColdForm;

implementation

{$R *.lfm}

const
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_HOT = TColor($003030C0);
  CL_ALERT = TColor($00C05050);

function ClampD(const v, lo, hi: Double): Double;
begin
  Result := v;
  if Result < lo then Result := lo;
  if Result > hi then Result := hi;
end;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function Lcg01b(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFFFF) / 16777216.0;
end;

// One logger trace: compressor cycling plus a single failure starting at hour
// 84, whose duration scales with severity.
procedure TLayaColdForm.BuildProfile(const Sev: Double);
var
  i: Integer;
  t, dur, tau, target, lag, base, sum, cons, over, mx, mn: Double;
  rnd: Cardinal;
  tk: Double;
begin
  dur := 12.0 + 36.0 * Sev;        // 12 h + 36 h * severity
  rnd := 20261209;
  lag := T_SET;
  sum := 0; cons := 0; over := 0; mx := -99; mn := 99; FPeakH := 0;
  for i := 0 to NSAMP - 1 do
    begin
      t := i * DT_H;
      base := T_SET + 1.0 * Sin(2 * Pi * t / 1.5) + 0.25 * (Lcg01b(rnd) - 0.5);
      // Failure: the room drifts toward 4.5 + 10, warming fast and cooling slowly
      if (t >= 84.0) and (t <= 84.0 + dur) then
        begin
          target := T_SET + 9.0;    // 13.5 C peak: compressor off plus door opening
          tau := 0.6;
          FPeakH := FPeakH + DT_H;
        end
      else
        begin
          target := base;
          tau := 2.0;
          if (t > 84.0 + dur) and (t < 84.0 + dur + 1.0) then FPeakH := FPeakH;
        end;
      lag := lag + (target - lag) * (1 - Exp(-DT_H / tau));
      FTemp[i] := lag + 0.15 * (Lcg01b(rnd) - 0.5);
      if FTemp[i] > mx then mx := FTemp[i];
      if FTemp[i] < mn then mn := FTemp[i];
      if FTemp[i] > T_HI then over := over + DT_H;
      tk := FTemp[i] + 273.15;
      sum := sum + Exp(-ACT_E / (R_GAS * tk));
      cons := cons + DT_H * Exp(-ACT_E / R_GAS * (1 / tk - 1 / T_REF));
    end;
  FSev := Sev;
  FMaxT := mx;
  // Arithmetic mean: the number that gets diluted by the hot stretch
  FMeanT := 0;
  for i := 0 to NSAMP - 1 do FMeanT := FMeanT + FTemp[i];
  FMeanT := FMeanT / NSAMP;
  // MKT = -(dH/R) / ln(mean exp(-dH/(R*T)))
  FMkt := -(ACT_E / R_GAS) / Ln(sum / NSAMP) - 273.15;
  FRemain := (BUDGET_H - cons) / BUDGET_H * 100;
  FOverH := over;
end;

procedure TLayaColdForm.ScanAll;
var
  i: Integer;
begin
  for i := 0 to NSCEN - 1 do
    begin
      BuildProfile(FScS[i]);
      FScMkt[i] := FMkt;
      FScRem[i] := FRemain;
      FScOver[i] := FOverH;
    end;
  BuildProfile(FScS[FScene]);
end;

function TLayaColdForm.LocalKey: string;
begin
  if (FMkt <= 7.5) and (FRemain >= 85) then Result := 'ship'
  else if (FMkt <= 8.0) and (FRemain >= 70) then Result := 'hold'
  else Result := 'reject';
end;

function TLayaColdForm.VerdictText: string;
begin
  if FMkt <= 7.5 then
    Result := Format('MKT %.2f ℃、货架期剩 %.0f%%：可以放行（MKT 未过 7.5 ℃ 的内部线）', [FMkt, FRemain])
  else if FMkt <= 8.0 then
    Result := Format('MKT %.2f ℃ 已贴 8 ℃、货架期剩 %.0f%%：先待检，别急着放行', [FMkt, FRemain])
  else
    Result := Format('MKT %.2f ℃ 过 8 ℃、货架期剩 %.0f%%（超温 %.0f h）：按拒收走', [FMkt, FRemain, FOverH]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaColdForm.Render;
var
  cv: TCanvas;
  i, x, y, x0, x1, y0, y1, y2, bx, bw: Integer;
  v: Double;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := CL_INK;

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '冷链断链 —— 平均温度骗人，MKT 不骗');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 30, Format('8 天 · 10 分钟一点 · 共 %d 点；断链 %.0f h，峰 %.1f ℃；当前严重度 %.2f',
    [NSAMP, FPeakH, FMaxT, FSev]));

  // ---------------- top: logger trace ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 54, '温度记录仪（灰带 = 允许 2–8 ℃）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 60; x1 := 608; y0 := 80; y1 := 250;
  // Allowed band
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00EEF2EE);
  cv.FillRect(Rect(x0, y1 - Round((T_HI + 2) / 22 * (y1 - y0)), x1, y1 - Round((T_LO + 2) / 22 * (y1 - y0))));
  cv.Brush.Style := bsClear;

  cv.Pen.Color := TColor($00E4E4E4);
  for i := 0 to 4 do
    begin
      v := -2 + i * 5.5;               // -2 / 3.5 / 9 / 14.5 / 20
      y := y1 - Round((v + 2) / 22 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(30, y - 7, Format('%.0f', [v]));
    end;
  cv.Pen.Color := CL_ALERT;
  y := y1 - Round((T_HI + 2) / 22 * (y1 - y0));
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Font.Color := CL_ALERT;
  cv.TextOut(x1 - 46, y - 15, '8 ℃');

  // Trace
  cv.Pen.Color := TColor($00304070);
  cv.Pen.Width := 1;
  for i := 0 to NSAMP - 1 do
    begin
      x := x0 + Round(i / (NSAMP - 1) * (x1 - x0));
      y := y1 - Round((ClampD(FTemp[i], -2, 20) + 2) / 22 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  // Over-temperature stretch in red
  cv.Pen.Color := CL_HOT;
  cv.Pen.Width := 2;
  for i := 0 to NSAMP - 1 do
    if FTemp[i] > T_HI then
      begin
        x := x0 + Round(i / (NSAMP - 1) * (x1 - x0));
        y := y1 - Round((ClampD(FTemp[i], -2, 20) + 2) / 22 * (y1 - y0));
        cv.MoveTo(x, y);
        cv.LineTo(x + 1, y);
      end;
  cv.Pen.Width := 1;
  cv.Font.Color := CL_MUTE;
  for i := 0 to 8 do
    begin
      x := x0 + Round(i / 8 * (x1 - x0));
      cv.TextOut(x - 4, y1 + 4, IntToStr(i));
    end;
  cv.TextOut(x1 - 30, y1 + 16, '天');
  cv.TextOut(x0, y1 + 16, '0');

  // ---------------- middle: MKT ruler and shelf life ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 292, 'MKT 标尺（0–12 ℃）与货架期消耗');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 96; x1 := 560; y := 320;
  // Three decision bands
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00E8F0E8);
  cv.FillRect(Rect(x0, y, x0 + Round(7.5 / 12 * (x1 - x0)), y + 18));
  cv.Brush.Color := TColor($00E8F0F8);
  cv.FillRect(Rect(x0 + Round(7.5 / 12 * (x1 - x0)), y, x0 + Round(8.0 / 12 * (x1 - x0)), y + 18));
  cv.Brush.Color := TColor($00E8E8F8);
  cv.FillRect(Rect(x0 + Round(8.0 / 12 * (x1 - x0)), y, x1, y + 18));
  cv.Brush.Style := bsClear;
  FramePx(cv, Rect(x0, y, x1, y + 18), TColor($00C8C8C8), 1);

  for i := 0 to 4 do
    begin
      bx := x0 + Round(i * 3 / 12 * (x1 - x0));
      cv.Pen.Color := TColor($00B0B0B0);
      cv.MoveTo(bx, y + 18);
      cv.LineTo(bx, y + 22);
      cv.Font.Color := CL_MUTE;
      cv.TextOut(bx - 6, y + 22, IntToStr(i * 3));
    end;

  bx := x0 + Round(ClampD(FMkt, 0, 12) / 12 * (x1 - x0));
  cv.Pen.Color := CL_HOT;
  cv.Pen.Width := 2;
  cv.MoveTo(bx, y - 6);
  cv.LineTo(bx, y + 22);
  cv.Pen.Width := 1;
  cv.Brush.Color := CL_HOT;
  cv.Brush.Style := bsSolid;
  cv.Polygon([Point(bx - 5, y - 6), Point(bx + 5, y - 6), Point(bx, y)]);
  cv.Brush.Style := bsClear;
  cv.Font.Color := CL_HOT;
  cv.TextOut(x1 - 96, y - 16, Format('MKT %.2f ℃', [FMkt]));
  cv.Font.Color := CL_MUTE;
  cv.TextOut(20, y + 2, 'MKT ℃');
  cv.TextOut(x0 - 6, y + 36, '放行');
  cv.TextOut(x0 + Round(7.55 / 12 * (x1 - x0)) - 12, y + 36, '待检');
  cv.TextOut(x0 + Round(8.3 / 12 * (x1 - x0)), y + 36, '拒收');

  // Shelf-life bar
  y2 := 372;
  cv.Font.Color := CL_MUTE;
  cv.TextOut(20, y2 + 2, '货架期');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00ECECEC);
  cv.FillRect(Rect(x0, y2, x1, y2 + 16));
  bw := Round(ClampD(FRemain, 0, 100) / 100 * (x1 - x0));
  cv.Brush.Color := TColor($00408050);
  cv.FillRect(Rect(x0, y2, x0 + bw, y2 + 16));
  cv.Brush.Style := bsClear;
  cv.Font.Color := CL_INK;
  if bw > 240 then
    begin
      cv.Font.Color := clWhite;
      cv.TextOut(x0 + 8, y2 + 1, Format('剩 %.0f%%  ·  已耗 %.0f h / %.0f h', [FRemain, (100 - FRemain) / 100 * BUDGET_H, BUDGET_H]));
      cv.Font.Color := CL_INK;
    end
  else
    cv.TextOut(x0 + bw + 8, y2 + 1, Format('剩 %.0f%%', [FRemain]));

  // ---------------- bottom: severity versus MKT ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 408, '断链严重度 → MKT（拖这条线改断链时长）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 76; x1 := 596; y0 := 432; y1 := 508;
  cv.Pen.Color := TColor($00ECECEC);
  for i := 0 to 3 do
    begin
      v := 4 + i * 2;                 // 4 / 6 / 8 / 10
      y := y1 - Round((v - 4) / 6 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(46, y - 7, Format('%.0f', [v]));
    end;
  cv.Pen.Color := CL_ALERT;
  cv.Pen.Width := 2;
  y := y1 - Round((8.0 - 4) / 6 * (y1 - y0));
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Pen.Width := 1;
  cv.Font.Color := CL_ALERT;
  cv.TextOut(x1 - 60, y - 16, 'MKT 8 ℃');

  cv.Pen.Color := TColor($003030B0);
  cv.Pen.Width := 2;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((ClampD(FScMkt[i], 4, 10) - 4) / 6 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((ClampD(FScMkt[i], 4, 10) - 4) / 6 * (y1 - y0));
      cv.Brush.Color := TColor($003030B0);
      cv.Brush.Style := bsSolid;
      cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
      cv.Brush.Style := bsClear;
    end;
  x := ScPx(FScene);
  cv.Pen.Color := TColor($002020C0);
  cv.Pen.Width := 2;
  cv.MoveTo(x, y0);
  cv.LineTo(x, y1);
  cv.Pen.Width := 1;
  cv.Font.Color := TColor($002020C0);
  cv.TextOut(Min(Max(x - 24, x0), x1 - 50), y1 + 4, Format('%.2f', [FSev]));

  cv.Font.Color := CL_MUTE;
  cv.TextOut(x0 - 34, y1 + 4, '0.40');
  cv.TextOut(x1 - 22, y1 + 4, '2.00');
  cv.TextOut(x0 + 180, y1 + 4, '严重度（1.0 = 48 h 断链，峰值 13.5 ℃）');

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaColdForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f ℃', [FMkt]);
  if FMkt > 8.0 then lblV1.Font.Color := TColor($003030C0)
  else if FMkt > 7.5 then lblV1.Font.Color := TColor($00408030)
  else lblV1.Font.Color := TColor($00207A40);
  lblV2.Caption := Format('%.1f ℃', [FMeanT]);
  lblV3.Caption := Format('%.0f h', [FOverH]);
  lblV4.Caption := Format('%.0f%%', [FRemain]);
  if FRemain < 70 then lblV4.Font.Color := TColor($003030C0)
  else lblV4.Font.Color := CL_INK;
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaColdForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 426) or (Y > 516) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaColdForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  BuildProfile(FScS[i]);
  Render;
  UpdateKpi;
end;

procedure TLayaColdForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（断链时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('severity  : %.2f → MKT %.2f ℃，平均 %.2f ℃，超温 %.0f h，货架期剩 %.0f%%（本机 %s）',
    [FSev, FMkt, FMeanT, FOverH, FRemain, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaColdForm.btnOrigClick(Sender: TObject);
begin
  FScene := DSTART;                  // 0.80
  BuildProfile(FScS[FScene]);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（断链时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 原方案 %.2f → MKT %.2f ℃，货架期剩 %.0f%%', [FSev, FMkt, FRemain]));
  SaveStatsCsv;
end;

procedure TLayaColdForm.btnBetterClick(Sender: TObject);
begin
  FScene := 0;
  BuildProfile(FScS[FScene]);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（断链时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 加固保温 %.2f → MKT %.2f ℃，货架期剩 %.0f%%', [FSev, FMkt, FRemain]));
  SaveStatsCsv;
end;

function TLayaColdForm.ScPx(const i: Integer): Integer;
begin
  Result := 76 + Round(i / (NSCEN - 1) * 520);
end;

function TLayaColdForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 76) / 520 * (NSCEN - 1));
  if i < 0 then i := 0;
  if i > NSCEN - 1 then i := NSCEN - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaColdForm.AttachService;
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

procedure TLayaColdForm.AttachWork;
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

procedure TLayaColdForm.AttachDone;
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

procedure TLayaColdForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

function TLayaColdForm.BuildAdviceState: string;
begin
  Result := Format(
    'A vaccine shipment travelled 8 days with a logger sampling every 10 minutes. ' +
    'Allowed band is 2 to 8 degrees C. There was one refrigeration failure lasting %.0f hours ' +
    'with peak %.1f degrees C, so %.0f hours were above 8 C. ' +
    'Mean temperature is %.2f C but the mean kinetic temperature is %.2f C; ' +
    'the shelf life budget of %.0f hours is consumed down to %.0f percent remaining. ' +
    'Company rule: release if MKT is at or below 7.5 C and shelf life above 85 percent; ' +
    'hold if MKT is at or below 8.0 C and shelf life above 70 percent; otherwise reject. ' +
    'Question: release, hold for testing, or reject?',
    [FPeakH, FMaxT, FOverH, FMeanT, FMkt, BUDGET_H, FRemain]);
end;

procedure TLayaColdForm.btnAdviceClick(Sender: TObject);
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

  state := BuildAdviceState;

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare MKT with 7.5 and 8.0 C and shelf life with 85 and 70 percent. Answer ship, hold or reject.');
  LayaChoiceOption(FQuestions.O['move'], 'ship', 'Release the shipment');
  LayaChoiceOption(FQuestions.O['move'], 'hold', 'Hold for testing');
  LayaChoiceOption(FQuestions.O['move'], 'reject', 'Reject the shipment');

  LogLine(Format('advice     : 本机 %s（MKT %.2f ℃，剩 %.0f%%）', [LocalKey, FMkt, FRemain]));
  lblAdvice.Caption := '（laya 正在看记录仪曲线…）';
  TLayaBusy.Show(Self, '正在判放行口径…', '模型看 MKT，本机重算货架期');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaColdForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

// -selftest -attach only: attach and ask once, synchronously, so the recorded
// stats can be compared with a golden that was captured with the model online.
procedure TLayaColdForm.ServiceProbe;
var
  state: string;
begin
  try
    AttachService;
    FAttachPending := True;
    AttachWork;
    FAttachPending := False;
    if not FServiceReady then
      begin
        lblService.Caption := '服务：连接失败（本机照算）';
        LogLine('attach fail (probe)');
        Exit;
      end;
    lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    LogLine('attach ok  : ' + FConfig.Endpoint);

    state := BuildAdviceState;
    FreeAndNil(FStates);
    FStates := TStringList.Create;
    FStates.Add(state);
    FreeAndNil(FState);
    FState := LayaStateField('ask', TPascalString(state));
    FreeAndNil(FQuestions);
    FQuestions := TZ_JsonObject.Create;
    LayaAddChoice(FQuestions, 'move',
      'Compare MKT with 7.5 and 8.0 C and shelf life with 85 and 70 percent. Answer ship, hold or reject.');
    LayaChoiceOption(FQuestions.O['move'], 'ship', 'Release the shipment');
    LayaChoiceOption(FQuestions.O['move'], 'hold', 'Hold for testing');
    LayaChoiceOption(FQuestions.O['move'], 'reject', 'Reject the shipment');
    AdviceWork;
    AdviceDone;
  except
    on E: Exception do LogLine('probe error: ' + E.ClassName + ': ' + E.Message);
  end;
end;

procedure TLayaColdForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('move');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以 MKT 与货架期为准：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaColdForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('severity|%.2f', [FSev]));
    sl.Add(Format('mkt_c|%.2f', [FMkt]));
    sl.Add(Format('mean_c|%.2f', [FMeanT]));
    sl.Add(Format('peak_c|%.1f', [FMaxT]));
    sl.Add(Format('over_h|%.1f', [FOverH]));
    sl.Add(Format('shelf_left_pct|%.1f', [FRemain]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaColdForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaColdForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaColdForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FScene := 0;
        BuildProfile(FScS[0]);
        LogLine(Format('selftest  : 加固 %.2f → MKT %.2f ℃，剩 %.0f%%', [FSev, FMkt, FRemain]));
        FScene := NSCEN - 1;
        BuildProfile(FScS[FScene]);
        LogLine(Format('selftest  : 最重 %.2f → MKT %.2f ℃，超温 %.0f h，剩 %.0f%%', [FSev, FMkt, FOverH, FRemain]));
        FScene := DSTART;
        BuildProfile(FScS[FScene]);
        LogLine(Format('selftest  : 默认 %.2f → MKT %.2f ℃，剩 %.0f%%', [FSev, FMkt, FRemain]));
        Render;
        UpdateKpi;
        if FWantService then
          begin
            ServiceProbe;
            BuildProfile(FScS[FScene]);
            Render;
            UpdateKpi;
          end;
        SaveStatsCsv;
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaColdForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest');
  FWantService := FindCmdLineSwitch('attach');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  for i := 0 to NSCEN - 1 do
    FScS[i] := SBASE + i * SSTEP;     // 0.40 .. 2.00: the 7.5..8.5 C transition must land on a step

  FScene := DSTART;                   // 0.80
  BuildProfile(FScS[FScene]);
  ScanAll;
  BuildProfile(FScS[FScene]);

  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : 严重度 %.2f → MKT %.2f ℃，平均 %.2f ℃，超温 %.0f h，货架期剩 %.0f%%，本机 %s',
    [FSev, FMkt, FMeanT, FOverH, FRemain, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaColdForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaColdForm.FormDestroy(Sender: TObject);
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

procedure TLayaColdForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaColdForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
