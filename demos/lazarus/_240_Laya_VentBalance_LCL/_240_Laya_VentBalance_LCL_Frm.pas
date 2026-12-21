unit _240_Laya_VentBalance_LCL_Frm;
// ============================================================================
//  _240_Laya_VentBalance - mine ventilation split: what one regulator buys
//  (Lazarus/LCL port).
//
//  Why this demo exists: two districts must be split 58 : 42, but natural flow
//  always runs down the path of least resistance. The only lever is a damper in
//  the over-supplied district - and every bit of added resistance shifts the fan
//  operating point left, so the split improves while total airflow falls. This
//  screen puts the network, the fan curve, the split and the electrical power on
//  one page so the trade is visible instead of argued about.
//
//  Algorithm: node pressure method. q = sign(dH)*sqrt(|dH|/R), node flow is
//  conserved, the fan follows H = H0 - k*Q^2, and inner/outer fixed-point loops
//  converge on the split pressure and the operating point.
//
//  Port notes:
//    * every resistance / fan / target constant is typed Double (§51 in
//      ../../Porting_KB/22_laya_port.md): the two nested loops amplify any
//      Single-grade rounding into the second decimal of the split;
//    * the multiplier axis is built from typed MBASE/MSTEP rather than
//      "1.0 + i*0.1", whose Integer times untyped-real product would be Single;
//    * clamping uses ClampD so we never lean on FPC's ambiguous Min()/Max()
//      overloads with mixed Integer/Double arguments;
//    * offline stats leave laya_pick / laya_prob empty: the golden was recorded
//      with the model attached, so those two lines reproduce only under
//      "-selftest -attach" against a live laya service;
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _240_Laya_VentBalance_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest            log free / balanced / free, snapshot, exit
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
  NS = 21;                     // damper multiplier 1.0 .. 3.0, step 0.1
  // Typed on purpose - see the §51 note in the unit header.
  R_MAIN: Double = 0.12;       // main intake
  R_D1: Double = 1.40;
  R_R1: Double = 0.35;         // district 1 + its return
  R_D2: Double = 1.20;
  R_R2: Double = 0.45;         // district 2 + its return (damper sits here)
  FAN_H0: Double = 2600.0;     // shut-off head, Pa
  FAN_K: Double = 0.35;        // fan internal resistance
  FAN_ETA: Double = 0.75;
  TARGET1: Double = 58.0;      // required share of district 1, percent
  TARGET_TOL: Double = 1.5;    // allowed deviation, points
  MBASE: Double = 1.0;
  MSTEP: Double = 0.1;
  VSTEP: Double = 0.5;         // fan-curve sampling step, m3/s

type
  TLayaVentForm = class(TForm)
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
    btnFree: TButton;
    btnBalance: TButton;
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
    procedure btnFreeClick(Sender: TObject);
    procedure btnBalanceClick(Sender: TObject);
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

    FScM, FScS1, FScQ, FScKW: array[0..NS - 1] of Double;
    FScene: Integer;
    FMult, FQt, FQ1, FQ2, FHf, FKW, FSplit: Double;
    FNatQ, FNatS1, FNatKW: Double;      // natural split, no damper
    FNeedMult: Double;                  // multiplier that reaches the target
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    procedure LayoutAll;
    procedure SolveFor(const Mult: Double; var Qt, Q1, Q2, Hf, KW: Double);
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
  LayaVentForm: TLayaVentForm;

implementation

{$R *.lfm}

const
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_HOT = TColor($002020C0);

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

// Node pressure method: for a given damper multiplier, converge on the fan
// operating point.
procedure TLayaVentForm.SolveFor(const Mult: Double; var Qt, Q1, Q2, Hf, KW: Double);
var
  R13, H0, H1, qa, qb, hh: Double;
  it, k: Integer;
begin
  R13 := R_D2 * ClampD(Mult, 1.0, 1E9);
  H0 := 1500.0;
  qa := 0; qb := 0; H1 := H0;
  for it := 1 to 600 do
    begin
      // Inner loop: junction pressure that makes inflow equal the two districts
      for k := 1 to 60 do
        begin
          qa := Sqrt(ClampD(H1, 0.0, 1E9) / (R_D1 + R_R1));
          qb := Sqrt(ClampD(H1, 0.0, 1E9) / (R13 + R_R2));
          hh := H0 - R_MAIN * Sqr(qa + qb);
          if hh < 0 then hh := 0;
          H1 := H1 * 0.5 + 0.5 * hh;
        end;
      qa := Sqrt(ClampD(H1, 0.0, 1E9) / (R_D1 + R_R1));
      qb := Sqrt(ClampD(H1, 0.0, 1E9) / (R13 + R_R2));
      Qt := qa + qb;
      Hf := FAN_H0 - FAN_K * Sqr(Qt);
      if Hf < 300 then Hf := 300;
      // Outer loop: fan operating point
      H0 := H0 * 0.5 + 0.5 * Hf;
    end;
  Q1 := qa;
  Q2 := qb;
  KW := Qt * Hf / FAN_ETA / 1000.0;
end;

procedure TLayaVentForm.ScanAll;
var
  i: Integer;
  q, q1, q2, h, kw: Double;
begin
  for i := 0 to NS - 1 do
    begin
      SolveFor(MBASE + i * MSTEP, q, q1, q2, h, kw);
      FScM[i] := MBASE + i * MSTEP;
      FScS1[i] := q1 / ClampD(q, 0.001, 1E9) * 100;
      FScQ[i] := q;
      FScKW[i] := kw;
    end;
  SolveFor(1.0, FNatQ, FQ1, FQ2, FHf, FNatKW);
  FNatS1 := FQ1 / ClampD(FNatQ, 0.001, 1E9) * 100;

  // How much damper resistance is needed to reach the prescribed split
  // (linear interpolation between the two bracketing steps).
  FNeedMult := 99;
  for i := 1 to NS - 1 do
    if (FNeedMult > 90) and (FScS1[i] >= TARGET1) then
      begin
        if Abs(FScS1[i] - FScS1[i - 1]) > 1E-9 then
          FNeedMult := FScM[i - 1] + (TARGET1 - FScS1[i - 1]) / (FScS1[i] - FScS1[i - 1]) * (FScM[i] - FScM[i - 1])
        else
          FNeedMult := FScM[i];
      end;

  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
end;

function TLayaVentForm.LocalKey: string;
begin
  if Abs(FSplit - TARGET1) <= TARGET_TOL then Result := 'keep'
  else if FNeedMult <= 3.0 then Result := 'regulate'
  else Result := 'fan';
end;

function TLayaVentForm.VerdictText: string;
var
  dq: Double;
begin
  dq := FQt - FNatQ;
  if Abs(FSplit - TARGET1) <= TARGET_TOL then
    Result := Format('一分区 %.1f%%（目标 %.0f%%）：分风已经到位，风机 %.0f kW，总风量 %.1f m³/s',
      [FSplit, TARGET1, FKW, FQt])
  else if FNeedMult <= 3.0 then
    Result := Format('一分区 %.1f%%（差 %.1f 点）：风窗加到 %.2f 倍就到位，总风量从 %.1f 掉到 %.1f m³/s，电机 %.0f kW',
      [FSplit, TARGET1 - FSplit, FNeedMult, FNatQ, FQt, FKW])
  else
    Result := Format('一分区 %.1f%%：光靠风窗要到 %.1f 倍，等于把风机憋死，得换风机或扩巷降阻',
      [FSplit, FNeedMult]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaVentForm.Render;
var
  cv: TCanvas;
  i, x, y, x0, x1, y0, y1, xa, ya, xb, yb, xc, yc, xd, yd, xe, ye, wq, w1, w2, mx, my: Integer;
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
  cv.TextOut(16, 6, '矿井风网 —— 风窗往哪边加');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 30, Format('风机 %.0f − %.2f·Q² Pa；风窗 ×%.2f；目标一分区 %.0f%%',
    [FAN_H0, FAN_K, FMult, TARGET1]));

  // ---------------- network sketch (y 96..312) ----------------
  xa := 66;  ya := 210;
  xb := 206; yb := 210;
  xc := 346; yc := 118;
  xd := 346; yd := 302;
  xe := 566; ye := 210;

  wq := Max(3, Round(FQt / 60 * 13));
  w1 := Max(3, Round(FQ1 / 40 * 13));
  w2 := Max(3, Round(FQ2 / 40 * 13));

  // Pale wide ducts underneath, coloured narrower ones on top; width is airflow
  cv.Pen.Color := TColor($00E4EAF0);
  cv.Pen.Width := 15;
  cv.MoveTo(xa, ya); cv.LineTo(xb, yb);
  cv.MoveTo(xb, yb); cv.LineTo(xc, yc);
  cv.MoveTo(xb, yb); cv.LineTo(xd, yd);
  cv.MoveTo(xc, yc); cv.LineTo(xe, ye);
  cv.MoveTo(xd, yd); cv.LineTo(xe, ye);

  cv.Pen.Color := TColor($005080B0);
  cv.Pen.Width := wq;
  cv.MoveTo(xa, ya); cv.LineTo(xb, yb);
  cv.Pen.Width := w1;
  cv.MoveTo(xb, yb); cv.LineTo(xc, yc);
  cv.Pen.Width := w2;
  cv.MoveTo(xb, yb); cv.LineTo(xd, yd);
  cv.Pen.Color := TColor($0060A080);
  cv.Pen.Width := w1;
  cv.MoveTo(xc, yc); cv.LineTo(xe, ye);
  cv.Pen.Width := w2;
  cv.MoveTo(xd, yd); cv.LineTo(xe, ye);
  cv.Pen.Width := 1;

  // Damper symbol
  mx := (xb + xd) div 2;
  my := (yb + yd) div 2;
  cv.Pen.Color := TColor($00202020);
  cv.Pen.Width := 3;
  cv.MoveTo(mx - 10, my - 8);
  cv.LineTo(mx + 10, my + 8);
  cv.Pen.Width := 1;
  cv.Font.Color := TColor($00202020);
  cv.TextOut(mx + 14, my - 6, Format('风窗 ×%.2f', [FMult]));

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00404040);
  cv.Ellipse(xa - 6, ya - 6, xa + 6, ya + 6);
  cv.Ellipse(xb - 6, yb - 6, xb + 6, yb + 6);
  cv.Ellipse(xe - 6, ye - 6, xe + 6, ye + 6);
  cv.Brush.Style := bsClear;

  cv.Font.Color := CL_INK;
  cv.TextOut(xa - 22, ya + 12, '风机');
  cv.TextOut(xb - 20, yb + 12, '分风点');
  cv.TextOut(xe - 22, ye + 12, '回风井');
  cv.Font.Color := TColor($00206080);
  cv.TextOut(xc - 128, yc - 10, Format('一采区 %.1f m³/s', [FQ1]));
  cv.TextOut(xd - 6, yd + 6, Format('二采区 %.1f m³/s', [FQ2]));
  cv.TextOut(xa + 4, ya - 24, Format('总风量 %.1f m³/s', [FQt]));

  // ---------------- multiplier versus district-1 share (y 336..432) --------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 336, '风窗倍率 → 一分区占比（拖这条线改风窗）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 92; x1 := 566; y0 := 358; y1 := 424;
  cv.Pen.Color := TColor($00ECECEC);
  for i := 0 to 3 do
    begin
      v := 45 + i * 5;
      y := y1 - Round((v - 45) / 20 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(66, y - 7, Format('%.0f', [v]));
    end;
  cv.Font.Color := TColor($00C04020);
  cv.TextOut(40, y0 - 12, '%');

  // Target line
  y := y1 - Round((TARGET1 - 45) / 20 * (y1 - y0));
  cv.Pen.Color := TColor($00404040);
  cv.Pen.Width := 1;
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Font.Color := TColor($00404040);
  cv.TextOut(x1 + 6, y - 7, '58%');

  // Curve
  cv.Pen.Color := TColor($00C05020);
  cv.Pen.Width := 2;
  for i := 0 to NS - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((ClampD(FScS1[i], 45, 65) - 45) / 20 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  cv.Pen.Color := TColor($00C05020);
  for i := 0 to NS - 1 do
    if (i mod 5) = 0 then
      begin
        x := ScPx(i);
        y := y1 - Round((ClampD(FScS1[i], 45, 65) - 45) / 20 * (y1 - y0));
        cv.Rectangle(x - 2, y - 2, x + 3, y + 3);
      end;

  // Current step marker and value
  x := ScPx(FScene);
  cv.Pen.Color := CL_HOT;
  cv.Pen.Width := 2;
  cv.MoveTo(x, y0 - 2);
  cv.LineTo(x, y1);
  cv.Pen.Width := 1;
  cv.Font.Color := CL_HOT;
  cv.TextOut(Min(Max(x + 4, x0), x1 - 52), y0 + 2, Format('×%.2f', [FMult]));
  y := y1 - Round((ClampD(FScS1[FScene], 45, 65) - 45) / 20 * (y1 - y0));
  cv.TextOut(Min(Max(x + 4, x0), x1 - 52), y - 16, Format('%.1f%%', [FScS1[FScene]]));

  cv.Font.Color := CL_MUTE;
  cv.TextOut(x0 - 12, y1 + 4, '×1.0');
  cv.TextOut(x1 - 16, y1 + 4, '×3.0');

  // ---------------- fan operating point (lower left) ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 440, '风机工况点');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 96; x1 := 318; y0 := 462; y1 := 528;
  cv.Pen.Color := TColor($00ECECEC);
  for i := 0 to 2 do
    begin
      y := y1 - Round(i / 2 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
    end;
  cv.Font.Color := TColor($00A0A0A0);
  cv.TextOut(50, y0 - 2, '1900');
  cv.TextOut(50, y1 - 12, '1300');
  cv.TextOut(x0 - 8, y1 + 4, '40');
  cv.TextOut(x1 - 16, y1 + 4, '60');

  cv.Pen.Color := TColor($00606060);
  cv.Pen.Width := 2;
  for i := 0 to 40 do
    begin
      v := 40 + i * VSTEP;
      x := x0 + Round((v - 40) / 20 * (x1 - x0));
      y := y1 - Round((FAN_H0 - FAN_K * Sqr(v) - 1300) / 600 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  cv.Brush.Style := bsSolid;
  x := x0 + Round((FNatQ - 40) / 20 * (x1 - x0));
  y := y1 - Round((FAN_H0 - FAN_K * Sqr(FNatQ) - 1300) / 600 * (y1 - y0));
  cv.Brush.Color := TColor($00909090);
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  x := x0 + Round((FQt - 40) / 20 * (x1 - x0));
  y := y1 - Round((FHf - 1300) / 600 * (y1 - y0));
  cv.Brush.Color := TColor($003030B0);
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  cv.Brush.Style := bsClear;
  cv.Font.Color := CL_MUTE;
  cv.TextOut(120, 441, '灰点 = 不调风窗；蓝点 = 现在');

  // ---------------- split bar (lower right) ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(348, 440, '分风比');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 380; x1 := 600;
  y := 466;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($0070A8D0);
  cv.FillRect(Rect(x0, y, x0 + Round(FSplit / 100 * (x1 - x0)), y + 22));
  cv.Brush.Color := TColor($00C0D8B8);
  cv.FillRect(Rect(x0 + Round(FSplit / 100 * (x1 - x0)), y, x1, y + 22));
  cv.Brush.Style := bsClear;
  FramePx(cv, Rect(x0, y, x1, y + 22), TColor($00D0D0D0), 1);
  cv.Pen.Color := TColor($00404040);
  cv.Pen.Width := 2;
  x := x0 + Round(TARGET1 / 100 * (x1 - x0));
  cv.MoveTo(x, y - 6);
  cv.LineTo(x, y + 28);
  cv.Pen.Width := 1;
  cv.Font.Color := CL_INK;
  cv.TextOut(x0 + 6, y + 3, Format('一 %.1f%%', [FSplit]));
  cv.TextOut(x1 - 58, y + 3, Format('二 %.1f%%', [100 - FSplit]));
  cv.Font.Color := CL_MUTE;
  cv.TextOut(x0, y + 32, Format('自然分风 一 %.1f%% / 二 %.1f%%', [FNatS1, 100 - FNatS1]));

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaVentForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f', [FQt]);
  lblV2.Caption := Format('%.1f%%', [FSplit]);
  if Abs(FSplit - TARGET1) <= TARGET_TOL then lblV2.Font.Color := TColor($00207A40)
  else lblV2.Font.Color := TColor($003030B0);
  lblV3.Caption := Format('%.0f kW', [FKW]);
  if FNeedMult > 90 then lblV4.Caption := '—'
  else lblV4.Caption := Format('×%.2f', [FNeedMult]);
  if FNeedMult <= 3.0 then lblV4.Font.Color := TColor($00207A40)
  else lblV4.Font.Color := TColor($00A04020);
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaVentForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 370) or (Y > 452) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaVentForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  FMult := FScM[i];
  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
  Render;
  UpdateKpi;
end;

procedure TLayaVentForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（风窗改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('damper    : ×%.2f → 一分区 %.1f%%，总风量 %.1f m³/s，风机 %.0f kW（本机 %s）',
    [FMult, FSplit, FQt, FKW, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaVentForm.btnFreeClick(Sender: TObject);
begin
  FScene := 0;
  FMult := FScM[0];
  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（风窗改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 不调风窗 → 一分区 %.1f%%，总风量 %.1f m³/s', [FSplit, FQt]));
  SaveStatsCsv;
end;

procedure TLayaVentForm.btnBalanceClick(Sender: TObject);
var
  i: Integer;
begin
  // Nearest step to the target share
  i := 0;
  while (i < NS - 1) and (FScS1[i] < TARGET1) do Inc(i);
  if i > 0 then
    begin
      if Abs(FScS1[i - 1] - TARGET1) < Abs(FScS1[i] - TARGET1) then Dec(i);
    end;
  FScene := i;
  FMult := FScM[i];
  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（风窗改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 按需配平 ×%.2f → 一分区 %.1f%%，总风量 %.1f m³/s，风机 %.0f kW',
    [FMult, FSplit, FQt, FKW]));
  SaveStatsCsv;
end;

function TLayaVentForm.ScPx(const i: Integer): Integer;
begin
  Result := 92 + Round(i / (NS - 1) * 498);
end;

function TLayaVentForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 92) / 498 * (NS - 1));
  if i < 0 then i := 0;
  if i > NS - 1 then i := NS - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaVentForm.AttachService;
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

procedure TLayaVentForm.AttachWork;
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

procedure TLayaVentForm.AttachDone;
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

procedure TLayaVentForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

function TLayaVentForm.BuildAdviceState: string;
begin
  Result := Format(
    'A mine ventilation network has one fan and two districts that must be split %.0f to %.0f percent. ' +
    'Without any regulator the split is %.1f to %.1f percent, total airflow %.1f m3/s, fan %.0f kW. ' +
    'A regulator (damper) can be added to the over-supplied district; its resistance multiplier is now %.2f, ' +
    'giving %.1f percent to district one and total airflow %.1f m3/s at %.0f kW. ' +
    'Scanning multipliers from 1.0 to 3.0, the prescribed split needs about %.2f. ' +
    'Question: keep as is, add more damper resistance, or change the fan / airways instead?',
    [TARGET1, 100 - TARGET1, FNatS1, 100 - FNatS1, FNatQ, FNatKW,
     FMult, FSplit, FQt, FKW, ClampD(FNeedMult, 0, 99)]);
end;

procedure TLayaVentForm.btnAdviceClick(Sender: TObject);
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
    'Compare current split with the target. If within 1.5 points, answer keep. ' +
    'If a multiplier within 3.0 would reach the target, answer regulate. Otherwise answer fan.');
  LayaChoiceOption(FQuestions.O['move'], 'keep', 'Keep the current damper setting');
  LayaChoiceOption(FQuestions.O['move'], 'regulate', 'Add damper resistance');
  LayaChoiceOption(FQuestions.O['move'], 'fan', 'Change fan or airways');

  LogLine(Format('advice    : 本机 %s（一分区 %.1f%%，需 ×%.2f）', [LocalKey, FSplit, FNeedMult]));
  lblAdvice.Caption := '（laya 正在看分风比…）';
  TLayaBusy.Show(Self, '正在判通风口径…', '模型看分风，本机重解风网');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaVentForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

// -selftest -attach only: attach and ask once, synchronously, so the recorded
// stats can be compared with a golden that was captured with the model online.
procedure TLayaVentForm.ServiceProbe;
var
  state: string;
  i, keepScene: Integer;
  keepMult, keepQt, keepQ1, keepQ2, keepHf, keepKW, keepSplit: Double;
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

    // The golden for this demo was recorded by a human who clicked [按需配平],
    // asked laya there, then went back to [不调风窗] and let the stats save.
    // Reproduce that order: ask at the balanced point, restore the free state.
    keepScene := FScene;
    keepMult := FMult; keepQt := FQt; keepQ1 := FQ1; keepQ2 := FQ2;
    keepHf := FHf; keepKW := FKW; keepSplit := FSplit;
    i := 0;
    while (i < NS - 1) and (FScS1[i] < TARGET1) do Inc(i);
    if i > 0 then
      if Abs(FScS1[i - 1] - TARGET1) < Abs(FScS1[i] - TARGET1) then Dec(i);
    FScene := i;
    FMult := FScM[i];
    SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
    FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
    LogLine(Format('probe     : 在配平点 ×%.2f（一分区 %.1f%%）上提问，问完回到不调', [FMult, FSplit]));

    state := BuildAdviceState;
    FreeAndNil(FStates);
    FStates := TStringList.Create;
    FStates.Add(state);
    FreeAndNil(FState);
    FState := LayaStateField('ask', TPascalString(state));
    FreeAndNil(FQuestions);
    FQuestions := TZ_JsonObject.Create;
    LayaAddChoice(FQuestions, 'move',
      'Compare current split with the target. If within 1.5 points, answer keep. ' +
      'If a multiplier within 3.0 would reach the target, answer regulate. Otherwise answer fan.');
    LayaChoiceOption(FQuestions.O['move'], 'keep', 'Keep the current damper setting');
    LayaChoiceOption(FQuestions.O['move'], 'regulate', 'Add damper resistance');
    LayaChoiceOption(FQuestions.O['move'], 'fan', 'Change fan or airways');
    AdviceWork;
    AdviceDone;
    // Back to the free state; TimerTick saves the stats right after this probe,
    // so the recorded numbers match the screen while laya_pick stays sticky.
    FScene := keepScene;
    FMult := keepMult; FQt := keepQt; FQ1 := keepQ1; FQ2 := keepQ2;
    FHf := keepHf; FKW := keepKW; FSplit := keepSplit;
    LogLine('probe     : 已回到不调风窗，stats 按屏幕状态落盘');
  except
    on E: Exception do LogLine('probe error: ' + E.ClassName + ': ' + E.Message);
  end;
end;

procedure TLayaVentForm.AdviceDone;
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
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以分风比为准（风量是解出来的）：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaVentForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('mult|%.2f', [FMult]));
    sl.Add(Format('q_total|%.2f', [FQt]));
    sl.Add(Format('q_d1|%.2f', [FQ1]));
    sl.Add(Format('q_d2|%.2f', [FQ2]));
    sl.Add(Format('split_d1_pct|%.2f', [FSplit]));
    sl.Add(Format('fan_pa|%.0f', [FHf]));
    sl.Add(Format('kw|%.1f', [FKW]));
    sl.Add(Format('natural_split_pct|%.2f', [FNatS1]));
    sl.Add(Format('need_mult|%.2f', [FNeedMult]));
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

procedure TLayaVentForm.SaveScreenshot;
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

procedure TLayaVentForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaVentForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FScene := 0;
        FMult := FScM[0];
        SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
        FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
        LogLine(Format('selftest  : 不调 → 一分区 %.1f%%，总风量 %.1f m³/s，%.0f kW', [FSplit, FQt, FKW]));
        i := 0;
        while (i < NS - 1) and (FScS1[i] < TARGET1) do Inc(i);
        if i > 0 then
          if Abs(FScS1[i - 1] - TARGET1) < Abs(FScS1[i] - TARGET1) then Dec(i);
        FScene := i;
        FMult := FScM[i];
        SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
        FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
        LogLine(Format('selftest  : 配平 ×%.2f → 一分区 %.1f%%，总风量 %.1f m³/s，%.0f kW', [FMult, FSplit, FQt, FKW]));
        FScene := 0;
        FMult := FScM[0];
        SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
        FSplit := FQ1 / ClampD(FQt, 0.001, 1E9) * 100;
        LogLine(Format('selftest  : 回到不调 → 一分区 %.1f%%', [FSplit]));
        Render;
        UpdateKpi;
        if FWantService then
          begin
            ServiceProbe;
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

procedure TLayaVentForm.FormCreate(Sender: TObject);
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

  FScene := 0;
  FMult := 1.0;
  ScanAll;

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

  LogLine(Format('start     : 自然分风 一分区 %.1f%%，总风量 %.1f m³/s，风机 %.0f kW；达标需 ×%.2f，本机 %s',
    [FNatS1, FNatQ, FNatKW, FNeedMult, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaVentForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaVentForm.FormDestroy(Sender: TObject);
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

procedure TLayaVentForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaVentForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
