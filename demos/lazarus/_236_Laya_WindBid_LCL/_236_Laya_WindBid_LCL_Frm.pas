unit _236_Laya_WindBid_LCL_Frm;
// ============================================================================
//  _236_Laya_WindBid - wind farm output bidding: which quantile to declare
//  under an asymmetric deviation penalty (Lazarus/LCL port).
//
//  Why this demo exists: a wind farm declares tomorrow's output in 15-minute
//  blocks. Bid high and short generation is penalized; bid low and spilled wind
//  is penalized harder. So the right answer is not the forecast mean, it is a
//  conservative quantile - and "how conservative" is exactly what nobody in the
//  control room can price. This screen scans all 50 quantiles over 7 days x 96
//  points and draws the resulting U-shaped cost curve.
//
//  Port notes:
//    * NormInv keeps Acklam's rational approximation constant for constant;
//    * every literal that meets an Integer operand is a typed Double constant
//      (see 22_laya_port.md §51): FPC would otherwise evaluate that
//      sub-expression in Single and shift the quantile by ~1e-8, which is enough
//      to move a 0.01 of a bin and every cost printed below;
//    * the arrival sample keeps the original 32-bit LCG and Box-Muller;
//    * LocalKey returns '' in the middle band, exactly like the VCL build,
//      which relied on the default empty string function result (documented
//      here so nobody "fixes" it into a crash or a wrong label).
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _236_Laya_WindBid_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   log both presets, snapshot at the 95% bid, exit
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
  NPT = 96;                // 15-minute points per day
  NDAY = 7;
  NBIN = 50;               // quantiles 0.50 .. 0.99
  // Typed on purpose - see the §51 note in the unit header.
  CAP: Double = 50.0;      // installed capacity, MW
  PBIN: Double = 0.50;     // first scanned quantile
  QSTEP: Double = 0.01;    // quantile step
  BAND: Double = 0.10;     // deviation band, +-10% of capacity
  PEN_SHORT: Double = 150.0;   // under-delivery penalty, yuan per MWh
  PEN_LONG: Double = 300.0;    // spilled-wind penalty, yuan per MWh, heavier
  PHASE_STEP: Double = 0.8;    // per-day weather phase shift, hours
  DAYF_BASE: Double = 0.82;    // per-day weather level, base
  DAYF_STEP: Double = 0.10;    // per-day weather level, step
  SD_BASE: Double = 0.030;     // forecast error, flat part
  SD_GAIN: Double = 0.075;     // forecast error, output-dependent part

type
  TLayaWindForm = class(TForm)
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
    btnSafe: TButton;
    btnBal: TButton;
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
    procedure btnSafeClick(Sender: TObject);
    procedure btnBalClick(Sender: TObject);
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

    FPred, FAct: array[0..NDAY - 1, 0..NPT - 1] of Double;
    FErrSd: array[0..NDAY - 1, 0..NPT - 1] of Double;
    FCost: array[0..NBIN - 1] of Double;
    FBestBin: Integer;
    FBin: Integer;
    FDayCost, FDayAcc, FCurPen, FBestCost: Double;
    FSelDay: Integer;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    procedure LayoutAll;
    function  Quantile(const Z: Double): Double;
    procedure BuildSample;
    function  BinQ(const i: Integer): Double;
    procedure EvalBin(const i: Integer; out Cost, Acc: Double);
    procedure ScanBins;
    procedure ApplyBin(const i: Integer);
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
    function  LocalKey: string;
    function  VerdictText: string;
    function  QPx(const Q: Double): Integer;
    function  QFromPx(const X: Integer): Integer;
  end;

var
  LayaWindForm: TLayaWindForm;

implementation

{$R *.lfm}

const
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_BID = TColor($003030C0);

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

function Lcg01(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFFFF) / 16777216.0;
end;

function GaussRnd(var s: Cardinal; const Mean, Sd: Double): Double;
var
  u1, u2: Double;
begin
  u1 := Lcg01(s);
  if u1 < 1E-12 then u1 := 1E-12;
  u2 := Lcg01(s);
  Result := Mean + Sd * Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

// Standard normal quantile, Acklam's rational approximation.
function NormInv(const P: Double): Double;
const
  A: array[0..5] of Double = (-3.969683028665376E+01, 2.209460984245205E+02,
    -2.759285104469687E+02, 1.383577518672690E+02, -3.066479806614716E+01, 2.506628277459239E+00);
  B: array[0..4] of Double = (-5.447609879822406E+01, 1.615858368580409E+02,
    -1.556989798598866E+02, 6.680131188771972E+01, -1.328068155288572E+01);
  C: array[0..5] of Double = (-7.784894002430293E-03, -3.223964580411365E-01,
    -2.400758277161838E+00, -2.549732539343734E+00, 4.374664141464968E+00, 2.938163982698783E+00);
  D: array[0..3] of Double = (7.784695709041462E-03, 3.224671290700398E-01,
    2.445134137142996E+00, 3.754408661907416E+00);
  P_LOW = 0.02425;
  P_HIGH = 1 - 0.02425;
var
  q, r: Double;
begin
  if P <= 0 then
    begin
      Result := -9;
      Exit;
    end;
  if P >= 1 then
    begin
      Result := 9;
      Exit;
    end;
  if P < P_LOW then
    begin
      q := Sqrt(-2 * Ln(P));
      Result := (((((C[0] * q + C[1]) * q + C[2]) * q + C[3]) * q + C[4]) * q + C[5]) /
        ((((D[0] * q + D[1]) * q + D[2]) * q + D[3]) * q + 1);
    end
  else if P <= P_HIGH then
    begin
      q := P - 0.5;
      r := q * q;
      Result := (((((A[0] * r + A[1]) * r + A[2]) * r + A[3]) * r + A[4]) * r + A[5]) * q /
        (((((B[0] * r + B[1]) * r + B[2]) * r + B[3]) * r + B[4]) * r + 1);
    end
  else
    begin
      q := Sqrt(-2 * Ln(1 - P));
      Result := -(((((C[0] * q + C[1]) * q + C[2]) * q + C[3]) * q + C[4]) * q + C[5]) /
        ((((D[0] * q + D[1]) * q + D[2]) * q + D[3]) * q + 1);
    end;
end;

function TLayaWindForm.Quantile(const Z: Double): Double;
begin
  Result := NormInv(Z);
end;

function TLayaWindForm.BinQ(const i: Integer): Double;
begin
  Result := PBIN + i * QSTEP;
end;

function TLayaWindForm.QPx(const Q: Double): Integer;
begin
  Result := 70 + Round((Q - PBIN) / (0.99 - PBIN) * 542);
end;

function TLayaWindForm.QFromPx(const X: Integer): Integer;
var
  q: Double;
  i: Integer;
begin
  q := PBIN + (X - 70) / 542 * (0.99 - PBIN);
  i := Round((q - PBIN) / QSTEP);
  if i < 0 then i := 0;
  if i > NBIN - 1 then i := NBIN - 1;
  Result := i;
end;

// Daily shape: three Gaussian wind humps over 24 hours.
function ShapeAt(const t: Integer; const phase: Double): Double;
var
  h: Double;
begin
  h := t / 4;                                      // quarter index -> hours
  Result := 0.10 +
    0.55 * Exp(-Sqr((h - 5.0 - phase) / 2.6)) +
    0.62 * Exp(-Sqr((h - 13.5 + phase * 0.5) / 3.2)) +
    0.40 * Exp(-Sqr((h - 20.0) / 2.2));
  if Result > 1 then Result := 1;
end;

procedure TLayaWindForm.BuildSample;
var
  d, t: Integer;
  rnd: Cardinal;
  dayF, p, sd: Double;
begin
  rnd := 20261209;
  for d := 0 to NDAY - 1 do
    begin
      dayF := DAYF_BASE + DAYF_STEP * (d mod 4);   // one weather level per day
      for t := 0 to NPT - 1 do
        begin
          p := CAP * ShapeAt(t, (d mod 3) * PHASE_STEP) * dayF;
          if p > CAP then p := CAP;
          if p < 0 then p := 0;
          // Forecast error grows with output, which is the wind farm's habit.
          sd := CAP * (SD_BASE + SD_GAIN * p / CAP);
          FPred[d, t] := p;
          FErrSd[d, t] := sd;
          FAct[d, t] := p + GaussRnd(rnd, 0, sd);
          if FAct[d, t] < 0 then FAct[d, t] := 0;
          if FAct[d, t] > CAP then FAct[d, t] := CAP;
        end;
    end;
end;

// For quantile i: bid = forecast + z * sd, then charge the deviation penalty
// point by point. Costs come back in thousand yuan per day.
procedure TLayaWindForm.EvalBin(const i: Integer; out Cost, Acc: Double);
var
  d, t: Integer;
  z, bid, e, c, ok, tot: Double;
begin
  z := Quantile(BinQ(i));
  c := 0; ok := 0; tot := 0;
  for d := 0 to NDAY - 1 do
    for t := 0 to NPT - 1 do
      begin
        bid := FPred[d, t] + z * FErrSd[d, t];
        if bid < 0 then bid := 0;
        if bid > CAP then bid := CAP;
        e := bid - FAct[d, t];               // >0 under-delivery, <0 spill
        if Abs(e) > BAND * CAP then
          begin
            if e > 0 then
              c := c + (Abs(e) - BAND * CAP) * 0.25 * PEN_SHORT / 1000
            else
              c := c + (Abs(e) - BAND * CAP) * 0.25 * PEN_LONG / 1000;
          end;
        if Abs(e) <= BAND * CAP then ok := ok + 1;
        tot := tot + 1;
      end;
  Cost := c / NDAY;
  if tot > 0 then Acc := ok / tot else Acc := 0;
end;

procedure TLayaWindForm.ScanBins;
var
  i: Integer;
  c, a: Double;
begin
  FBestBin := 0;
  FBestCost := 1E18;
  for i := 0 to NBIN - 1 do
    begin
      EvalBin(i, c, a);
      FCost[i] := c;
      if c < FBestCost then
        begin
          FBestCost := c;
          FBestBin := i;
        end;
    end;
end;

procedure TLayaWindForm.ApplyBin(const i: Integer);
var
  c, a: Double;
begin
  FBin := i;
  EvalBin(i, c, a);
  FDayCost := c;
  FDayAcc := a;
  FCurPen := c;
end;

function TLayaWindForm.LocalKey: string;
begin
  // Bidding above the optimum is conservative (afraid of short delivery);
  // below it is aggressive (betting on wind). The middle band has no label.
  Result := '';
  if FBin >= FBestBin + 6 then Result := 'conservative'
  else if FBin <= FBestBin - 6 then Result := 'aggressive';
end;

function TLayaWindForm.VerdictText: string;
var
  dcost: Double;
begin
  dcost := FDayCost - FBestCost;
  if Abs(FBin - FBestBin) <= 2 then
    Result := Format('申报 %.0f%% 分位：日考核 %.1f 千元，在最优带内（%.0f%%）',
      [BinQ(FBin) * 100, FDayCost, BinQ(FBestBin) * 100])
  else if FBin > FBestBin then
    Result := Format('申报 %.0f%% 太保守（报高了）：日考核 %.1f 千元，多缴 %.1f 千元（少发被罚）',
      [BinQ(FBin) * 100, FDayCost, dcost])
  else
    Result := Format('申报 %.0f%% 太激进（报低了）：日考核 %.1f 千元，多缴 %.1f 千元（弃风被罚）',
      [BinQ(FBin) * 100, FDayCost, dcost]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaWindForm.Render;
var
  cv: TCanvas;
  i, t, x, y, x0, x1, y0, y1, gbase, gtop, lx: Integer;
  mn, mx, v, z, bid: Double;
  r: TRect;
  day: Integer;
  pts: array of TPoint;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 9;
  cv.Font.Color := CL_INK;

  cv.Font.Size := 12;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '风电申报 —— 报高了罚少发，报低了罚弃风');
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 28, Format('装机 %.0f MW，96 点/天，偏差带 ±%.0f MW；少发 %.0f / 多发 %.0f 元·MWh；当前申报 %.0f%% 分位',
    [CAP, BAND * CAP, PEN_SHORT, PEN_LONG, BinQ(FBin) * 100]));

  // ---------------- one day of 15-minute points ----------------
  day := FSelDay;
  if day < 0 then day := 3;
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 46, Format('第 %d 天：预测 / 实际 / 申报 / ±%.0f MW 偏差带', [day + 1, BAND * CAP]));
  cv.Font.Size := 8;
  cv.Font.Style := [];

  x0 := 62; x1 := 616; y0 := 72; y1 := 268;
  cv.Pen.Color := TColor($00E0E0E0);
  for i := 0 to 4 do
    begin
      y := y1 - Round(i / 4 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(28, y - 7, Format('%.0f', [CAP * i / 4]));
    end;
  cv.Font.Color := TColor($00A0A0A0);
  for i := 0 to 6 do
    begin
      x := x0 + Round(i / 6 * (x1 - x0));
      cv.MoveTo(x, y1);
      cv.LineTo(x, y1 + 4);
      cv.TextOut(x - 12, y1 + 5, Format('%dh', [i * 4]));
    end;

  z := Quantile(BinQ(FBin));
  // Deviation band around the bid line, filled in one polygon.
  SetLength(pts, NPT * 2);
  for t := 0 to NPT - 1 do
    begin
      bid := FPred[day, t] + z * FErrSd[day, t];
      if bid < 0 then bid := 0;
      if bid > CAP then bid := CAP;
      x := x0 + Round(t / (NPT - 1) * (x1 - x0));
      v := bid + BAND * CAP;
      if v > CAP then v := CAP;
      pts[t] := Point(x, y1 - Round(v / CAP * (y1 - y0)));
    end;
  for t := NPT - 1 downto 0 do
    begin
      bid := FPred[day, t] + z * FErrSd[day, t];
      if bid < 0 then bid := 0;
      if bid > CAP then bid := CAP;
      x := x0 + Round(t / (NPT - 1) * (x1 - x0));
      v := bid - BAND * CAP;
      if v < 0 then v := 0;
      pts[NPT + (NPT - 1 - t)] := Point(x, y1 - Round(v / CAP * (y1 - y0)));
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00F3F8EC);
  cv.Pen.Color := TColor($00E0EBD8);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // Forecast, grey dashed
  cv.Pen.Color := TColor($00909090);
  cv.Pen.Style := psDash;
  for t := 0 to NPT - 1 do
    begin
      x := x0 + Round(t / (NPT - 1) * (x1 - x0));
      y := y1 - Round(FPred[day, t] / CAP * (y1 - y0));
      if t = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Style := psSolid;

  // Bid, red
  cv.Pen.Color := CL_BID;
  cv.Pen.Width := 2;
  for t := 0 to NPT - 1 do
    begin
      bid := FPred[day, t] + z * FErrSd[day, t];
      if bid < 0 then bid := 0;
      if bid > CAP then bid := CAP;
      x := x0 + Round(t / (NPT - 1) * (x1 - x0));
      y := y1 - Round(bid / CAP * (y1 - y0));
      if t = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // Actual, dots; out-of-band points get a hollow ring
  cv.Brush.Style := bsSolid;
  for t := 0 to NPT - 1 do
    begin
      x := x0 + Round(t / (NPT - 1) * (x1 - x0));
      y := y1 - Round(FAct[day, t] / CAP * (y1 - y0));
      cv.Brush.Color := TColor($00A05020);
      cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
      bid := FPred[day, t] + z * FErrSd[day, t];
      if Abs(bid - FAct[day, t]) > BAND * CAP then
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := CL_BAD;
          cv.Ellipse(x - 5, y - 5, x + 5, y + 5);
          cv.Pen.Color := TColor($00E0E0E0);
          cv.Brush.Style := bsSolid;
        end;
    end;
  cv.Brush.Style := bsClear;

  // Legend
  lx := x1 - 250;
  cv.Pen.Color := TColor($00909090);
  cv.Pen.Style := psDash;
  cv.MoveTo(lx, 60);
  cv.LineTo(lx + 20, 60);
  cv.Pen.Style := psSolid;
  cv.Pen.Color := CL_BID;
  cv.Pen.Width := 2;
  cv.MoveTo(lx + 62, 60);
  cv.LineTo(lx + 82, 60);
  cv.Pen.Width := 1;
  cv.Brush.Color := TColor($00A05020);
  cv.Ellipse(lx + 126, 57, lx + 132, 63);
  cv.Brush.Color := TColor($00FBF6EA);
  cv.FillRect(Rect(lx + 172, 55, lx + 186, 65));
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00606060);
  cv.TextOut(lx + 22, 53, '预测');
  cv.TextOut(lx + 84, 53, '申报');
  cv.TextOut(lx + 136, 53, '实际');
  cv.TextOut(lx + 190, 53, '偏差带');

  // ---------------- quantile versus daily penalty ----------------
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 296, '申报分位 → 日考核费用（7 天 × 96 点），U 形底就是该报的那一档');
  cv.Font.Size := 8;
  cv.Font.Style := [];

  gtop := 320; gbase := 424;
  mn := FCost[0]; mx := FCost[0];
  for i := 1 to NBIN - 1 do
    begin
      if FCost[i] < mn then mn := FCost[i];
      if FCost[i] > mx then mx := FCost[i];
    end;
  if mx - mn < 0.5 then mx := mn + 0.5;
  mn := mn - (mx - mn) * 0.10;
  mx := mx + (mx - mn) * 0.10;

  cv.Pen.Color := TColor($00E0E0E0);
  for i := 0 to 3 do
    begin
      y := gbase - Round(i / 3 * (gbase - gtop));
      cv.MoveTo(70, y);
      cv.LineTo(614, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(26, y - 7, Format('%.1f', [mn + (mx - mn) * i / 3]));
    end;
  cv.Font.Color := TColor($00A0A0A0);
  for i := 0 to 4 do
    begin
      x := QPx(PBIN + i * 0.10);
      cv.MoveTo(x, gbase);
      cv.LineTo(x, gbase + 4);
      cv.TextOut(x - 12, gbase + 5, Format('%.0f%%', [(PBIN + i * 0.10) * 100]));
    end;
  cv.TextOut(600, gbase + 5, '%');

  cv.Pen.Color := TColor($003030A0);
  cv.Pen.Width := 2;
  for i := 0 to NBIN - 1 do
    begin
      x := QPx(BinQ(i));
      y := gbase - Round((FCost[i] - mn) / (mx - mn) * (gbase - gtop));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // Cheapest quantile
  x := QPx(BinQ(FBestBin));
  y := gbase - Round((FCost[FBestBin] - mn) / (mx - mn) * (gbase - gtop));
  cv.Brush.Color := TColor($0030A040);
  cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 4, y - 4, x + 5, y + 5);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($0030A040);
  cv.TextOut(x - 22, y - 24, Format('最优 %.0f%%', [BinQ(FBestBin) * 100]));

  // Current bid
  x := QPx(BinQ(FBin));
  cv.Pen.Color := CL_BID;
  cv.Pen.Width := 2;
  cv.MoveTo(x, gtop);
  cv.LineTo(x, gbase);
  cv.Pen.Width := 1;
  cv.Font.Color := CL_BID;
  cv.TextOut(x - 24, gbase + 18, Format('当前 %.0f%%', [BinQ(FBin) * 100]));

  // ---------------- verdict ----------------
  r := Rect(16, 452, 624, 556);
  cv.Brush.Color := TColor($00F3F6F9);
  cv.FillRect(r);
  cv.Brush.Style := bsClear;
  FramePx(cv, r, TColor($00CCD4DC), 1);
  cv.Font.Size := 11;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(26, 460, VerdictText);
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.TextOut(26, 484, Format('日考核 %.1f 千元，偏差带内点数 %.0f%%；最优 %.0f%% → %.1f 千元（省 %.1f 千元/日，年化约 %.0f 万元）',
    [FDayCost, FDayAcc * 100, BinQ(FBestBin) * 100, FBestCost, FDayCost - FBestCost,
     FBestCost * 365 / 10]));
  cv.TextOut(26, 502, '为什么最优分位不在 50%：弃风罚 300 元/MWh 是少发罚 150 的两倍，临界分位 = 300/(300+150) = 0.667，再叠上误差随出力放大。');
  cv.TextOut(26, 520, '口径：申报 = 预测 + z(分位)·σ(该点出力)；σ = 50 MW × (3% + 7.5%·p/50)，高出力时误差更大，这是风电的基本脾气。');
  cv.TextOut(26, 538, '      偏差带 ±5 MW 内不罚，出带的电量按 0.25 h 折算；7 天均值即"一天的钱"，年化按 365 天直乘（不做季节修正）。');
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaWindForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f 千元', [FDayCost]);
  lblV2.Caption := Format('%.0f%%', [FDayAcc * 100]);
  lblV3.Caption := Format('%.0f%%', [BinQ(FBin) * 100]);
  lblV4.Caption := Format('%.0f%%', [BinQ(FBestBin) * 100]);
  if FDayCost > FBestCost * 1.6 + 0.5 then lblV1.Font.Color := CL_BAD
  else lblV1.Font.Color := CL_GOOD;
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaWindForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 312) or (Y > 446) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaWindForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := QFromPx(X);
  if i = FBin then Exit;
  ApplyBin(i);
  Render;
  UpdateKpi;
end;

procedure TLayaWindForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（分位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('bid        : %.0f%% → 日考核 %.1f 千元，带内 %.0f%%（本机 %s）',
    [BinQ(FBin) * 100, FDayCost, FDayAcc * 100, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaWindForm.btnSafeClick(Sender: TObject);
var
  i: Integer;
begin
  i := Round((0.95 - PBIN) / QSTEP);
  ApplyBin(i);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（分位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 保守 95%% → 日考核 %.1f 千元（%.1f 千元 vs 最优）',
    [FDayCost, FDayCost - FBestCost]));
  SaveStatsCsv;
end;

procedure TLayaWindForm.btnBalClick(Sender: TObject);
begin
  ApplyBin(FBestBin);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（分位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 最优 %.0f%% → 日考核 %.1f 千元',
    [BinQ(FBin) * 100, FDayCost]));
  SaveStatsCsv;
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaWindForm.AttachService;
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

procedure TLayaWindForm.AttachWork;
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

procedure TLayaWindForm.AttachDone;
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

procedure TLayaWindForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaWindForm.btnAdviceClick(Sender: TObject);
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
    'A wind farm must bid its output in 15-minute blocks. Installed capacity %.0f MW. ' +
    'Short generation beyond a %.0f MW band is penalized %.0f yuan per MWh, excess generation %.0f yuan. ' +
    'The forecast error grows with output. Currently bidding the %.0f percent quantile, ' +
    'daily penalty is %.1f thousand yuan with %.0f percent of points inside the band. ' +
    'Scanning all quantiles, the cheapest is the %.0f percent quantile at %.1f thousand yuan. ' +
    'Question: should the farm bid more conservative, balanced, or more aggressive?',
    [CAP, BAND * CAP, PEN_SHORT, PEN_LONG, BinQ(FBin) * 100, FDayCost, FDayAcc * 100,
     BinQ(FBestBin) * 100, FBestCost]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare the current bid quantile with the cheapest one from the scan. ' +
    'Higher quantile than optimum means too conservative; lower means too aggressive; close means balanced.');
  LayaChoiceOption(FQuestions.O['move'], 'conservative', 'Bid a higher quantile');
  LayaChoiceOption(FQuestions.O['move'], 'balanced', 'Stay near the optimum');
  LayaChoiceOption(FQuestions.O['move'], 'aggressive', 'Bid a lower quantile');

  LogLine(Format('advice     : 本机 %s（%.0f%% vs 最优 %.0f%%）', [LocalKey, BinQ(FBin) * 100, BinQ(FBestBin) * 100]));
  lblAdvice.Caption := '（laya 正在看这条 U 形曲线…）';
  TLayaBusy.Show(Self, '正在判申报口径…', '模型看罚则与曲线，本机跑 7×96 点');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaWindForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaWindForm.AdviceDone;
var
  a: TLayaAnswer;
  key, side: string;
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
  if FBin > FBestBin then side := '上' else side := '下';
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding +
      Format('一致 → 但当前 %.0f%% 在最优 %.0f%% 的%s侧，往 %.0f%% 收，别继续单向走。',
        [BinQ(FBin) * 100, BinQ(FBestBin) * 100, side, BinQ(FBestBin) * 100])
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以 U 形曲线底为准（钱是算出来的）。';
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaWindForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('bid_quantile|%.2f', [BinQ(FBin)]));
    sl.Add(Format('best_quantile|%.2f', [BinQ(FBestBin)]));
    sl.Add(Format('day_cost_k|%.2f', [FDayCost]));
    sl.Add(Format('best_cost_k|%.2f', [FBestCost]));
    sl.Add(Format('band_hit|%.4f', [FDayAcc]));
    sl.Add(Format('z|%.3f', [Quantile(BinQ(FBin))]));
    for i := 0 to NBIN - 1 do
      if (i mod 5) = 0 then
        sl.Add(Format('cost_at_%.2f|%.2f', [BinQ(i), FCost[i]]));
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

procedure TLayaWindForm.SaveScreenshot;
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

procedure TLayaWindForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaWindForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest   : 保守 95%% → 日考核 %.1f 千元，带内 %.0f%%', [FDayCost, FDayAcc * 100]));
        ApplyBin(FBestBin);
        LogLine(Format('selftest   : 最优 %.0f%% → 日考核 %.1f 千元，带内 %.0f%%',
          [BinQ(FBin) * 100, FDayCost, FDayAcc * 100]));
        ApplyBin(Round((0.95 - PBIN) / QSTEP));
        Render;
        UpdateKpi;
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

procedure TLayaWindForm.FormCreate(Sender: TObject);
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
  FSelDay := 3; FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildSample;
  ScanBins;
  FBin := Round((0.95 - PBIN) / QSTEP);
  ApplyBin(FBin);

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

  LogLine(Format('start      : 申报 %.0f%%，日考核 %.1f 千元，带内 %.0f%%；最优 %.0f%% → %.1f 千元',
    [BinQ(FBin) * 100, FDayCost, FDayAcc * 100, BinQ(FBestBin) * 100, FBestCost]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaWindForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaWindForm.FormDestroy(Sender: TObject);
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

procedure TLayaWindForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaWindForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
