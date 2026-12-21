unit _244_Laya_ColorMatch_LCL_Frm;
// ============================================================================
//  _244_Laya_ColorMatch - recipe colour matching with three dyes (LCL port).
//
//  Why this demo exists: a customer brings a swatch, the colourist opens a
//  three-dye recipe (A red, B yellow, C blue), and a slightly-off recipe means
//  a whole batch goes back for correction. Worse, "matching it" and "affording
//  it" are two different things: the blue dye reads clean but has a wet-fastness
//  limit of 0.32, and squeezing inside that limit pushes the colour difference
//  up. So both the delta-E and the money have to be on one page.
//
//  Model: single-constant Kubelka-Munk, K/S = (1-R)^2/(2R),
//         (K/S)mix = (K/S)base + sum(ci * (K/S)i), reflect back to R, then
//         linear sRGB -> XYZ (D65) -> Lab and a plain dE76.
//
//  Port notes:
//    * every optical and price constant is declared ": Double" (§51 in
//      22_laya_port.md). Untyped real constants let FPC keep extra precision
//      inside an expression, which shifts the Lab values in the fourth decimal
//      and can flip a grid point across the 1.2 tolerance line;
//    * the 45x45 concentration grid is precomputed once per sample; the shaded
//      triangle is drawn straight from that grid, so the picture and the numbers
//      can never disagree;
//    * IfThen() from Math is replaced by explicit branches - the string overload
//      behaves differently between compilers for empty branches;
//    * offline stats leave laya_pick / laya_prob empty; the golden pair was
//      captured with the model attached, so use "-selftest -attach".
//
//  Files next to the exe (relative names only):
//      _244_Laya_ColorMatch_LCL_service.json / _run.log / _stats.csv / _screen.png
//      _244_Laya_ColorMatch_LCL_chart.png   (board only, for pixel diffing)
//
//  Command line: -selftest            log both optima, snapshot, exit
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
  NG = 44;                 // triangle grid resolution
  TOL: Double = 1.2;       // delta-E acceptance line
  CMAX: Double = 0.32;     // wet-fastness limit on the blue dye

type
  TRGB = record R, G, B: Double; end;
  TLab = record L, A, B: Double; end;

  TLayaColorForm = class(TForm)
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
    btnMinDE: TButton;
    btnCheap: TButton;
    btnSample: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure CanvasMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnMinDEClick(Sender: TObject);
    procedure btnCheapClick(Sender: TObject);
    procedure btnSampleClick(Sender: TObject);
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

    FCa, FCb, FCc: Double;        // current recipe
    FTa, FTb, FTc: Double;        // swatch (ground truth that builds the target)
    FTarget: TLab;
    FCurDE, FCurCost: Double;
    FCurLab: TLab;
    FGridDE: array[0..NG, 0..NG] of Double;
    FBestA, FBestB, FBestC: Double;   // cheapest inside the fastness limit
    FBestDE, FBestCost: Double;
    FPureA, FPureB, FPureC: Double;   // unconstrained closest colour
    FPureDE, FPureCost: Double;
    FHasFeas: Boolean;
    FLayaPick: string;
    FTopProb: Double;
    FSample: Integer;

    procedure LayoutAll;
    procedure MixToRGB(const ca, cb, cc: Double; var C: TRGB);
    function  RGBToLab(const C: TRGB): TLab;
    function  DeltaE(const X, Y: TLab): Double;
    function  MixToLab(const ca, cb, cc: Double): TLab;
    function  CostOf(const ca, cb, cc: Double): Double;
    procedure EvalRecipe;
    procedure Solve;
    procedure SetSample(const N: Integer);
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
    procedure AdviceWork;
    procedure AdviceDone;
    procedure ServiceProbe;
    function  BuildAdviceState: string;
  end;

var
  LayaColorForm: TLayaColorForm;

implementation

{$R *.lfm}

const
  // K/S per unit concentration in the R/G/B bands
  KA_R: Double = 0.16;  KA_G: Double = 1.85;  KA_B: Double = 2.30;   // A red
  KB_R: Double = 0.05;  KB_G: Double = 0.10;  KB_B: Double = 1.15;   // B yellow
  KC_R: Double = 1.80;  KC_G: Double = 1.25;  KC_B: Double = 0.22;   // C blue
  KSB_R: Double = 0.075; KSB_G: Double = 0.075; KSB_B: Double = 0.095; // greige base
  PRICE_A: Double = 14.0; PRICE_B: Double = 9.0; PRICE_C: Double = 22.0;

// Delphi's RGB() is a Windows macro; LCL has no such identifier in scope here,
// so pack the bytes by hand (the order is BGR because TColor is 0x00BBGGRR).
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

procedure TLayaColorForm.MixToRGB(const ca, cb, cc: Double; var C: TRGB);
var
  ks, r: array[0..2] of Double;
  i: Integer;
begin
  ks[0] := KSB_R + ca * KA_R + cb * KB_R + cc * KC_R;
  ks[1] := KSB_G + ca * KA_G + cb * KB_G + cc * KC_G;
  ks[2] := KSB_B + ca * KA_B + cb * KB_B + cc * KC_B;
  for i := 0 to 2 do
    begin
      // Invert K/S = (1-R)^2/(2R) for R, then clamp to what a screen can show.
      r[i] := 1 + ks[i] - Sqrt(ks[i] * ks[i] + 2 * ks[i]);
      if r[i] < 0.004 then r[i] := 0.004;
      if r[i] > 1 then r[i] := 1;
    end;
  C.R := r[0]; C.G := r[1]; C.B := r[2];
end;

function LabF(const t: Double): Double;
begin
  if t > 0.008856 then Result := Exp(Ln(t) / 3)
  else Result := 7.787 * t + 16 / 116;
end;

function TLayaColorForm.RGBToLab(const C: TRGB): TLab;
var
  X, Y, Z, fx, fy, fz: Double;
begin
  // Linear reflectance treated as linear sRGB under D65.
  X := 0.4124 * C.R + 0.3576 * C.G + 0.1805 * C.B;
  Y := 0.2126 * C.R + 0.7152 * C.G + 0.0722 * C.B;
  Z := 0.0193 * C.R + 0.1192 * C.G + 0.9505 * C.B;
  fx := LabF(X / 0.95047);
  fy := LabF(Y / 1.0);
  fz := LabF(Z / 1.08883);
  Result.L := 116 * fy - 16;
  Result.A := 500 * (fx - fy);
  Result.B := 200 * (fy - fz);
end;

function TLayaColorForm.DeltaE(const X, Y: TLab): Double;
begin
  Result := Sqrt(Sqr(X.L - Y.L) + Sqr(X.A - Y.A) + Sqr(X.B - Y.B));
end;

function TLayaColorForm.MixToLab(const ca, cb, cc: Double): TLab;
var
  C: TRGB;
begin
  MixToRGB(ca, cb, cc, C);
  Result := RGBToLab(C);
end;

function TLayaColorForm.CostOf(const ca, cb, cc: Double): Double;
begin
  Result := ca * PRICE_A + cb * PRICE_B + cc * PRICE_C;
end;

procedure TLayaColorForm.SetSample(const N: Integer);
var
  C: TRGB;
begin
  FSample := N;
  if N = 0 then
    begin
      FTa := 0.20; FTb := 0.46; FTc := 0.34;
    end
  else
    begin
      FTa := 0.34; FTb := 0.30; FTc := 0.36;
    end;
  MixToRGB(FTa, FTb, FTc, C);
  FTarget := RGBToLab(C);
end;

procedure TLayaColorForm.EvalRecipe;
var
  C: TRGB;
begin
  MixToRGB(FCa, FCb, FCc, C);
  FCurLab := RGBToLab(C);
  FCurDE := DeltaE(FCurLab, FTarget);
  FCurCost := CostOf(FCa, FCb, FCc);
end;

procedure TLayaColorForm.Solve;
// Exhaustive search over the concentration simplex: one pass records the
// unconstrained optimum and the cheapest feasible recipe at the same time.
var
  i, j, n: Integer;
  ca, cb, cc, de, cost: Double;
begin
  FPureDE := 1e9; FBestCost := 1e9; FBestDE := 1e9;
  FHasFeas := False;
  for i := 0 to NG do
    for j := 0 to NG - i do
      begin
        n := NG;
        ca := i / n;
        cb := j / n;
        cc := 1 - ca - cb;
        de := DeltaE(MixToLab(ca, cb, cc), FTarget);
        FGridDE[i, j] := de;
        cost := CostOf(ca, cb, cc);
        if de < FPureDE then
          begin
            FPureDE := de; FPureA := ca; FPureB := cb; FPureC := cc; FPureCost := cost;
          end;
        if (de <= TOL) and (cc <= CMAX + 1e-9) then
          begin
            FHasFeas := True;
            if cost < FBestCost then
              begin
                FBestCost := cost; FBestDE := de;
                FBestA := ca; FBestB := cb; FBestC := cc;
              end;
          end;
      end;
  if not FHasFeas then
    begin
      // Nothing meets the tolerance: fall back to the closest inside the limit.
      for i := 0 to NG do
        for j := 0 to NG - i do
          begin
            n := NG;
            ca := i / n; cb := j / n; cc := 1 - ca - cb;
            if cc <= CMAX + 1e-9 then
              begin
                de := FGridDE[i, j];
                if de < FBestDE then
                  begin
                    FBestDE := de; FBestA := ca; FBestB := cb; FBestC := cc;
                    FBestCost := CostOf(ca, cb, cc);
                  end;
              end;
          end;
    end;
end;

function TLayaColorForm.LocalKey: string;
begin
  if FHasFeas then
    begin
      // If the constrained optimum is clearly worse than the unconstrained one,
      // the honest call is to submit the cheap recipe and eat the delta-E.
      if FPureDE + 0.3 < FBestDE then Result := 'accept_cheap'
      else Result := 'accept_tight';
    end
  else
    Result := 'rematch';
end;

function TLayaColorForm.VerdictText: string;
var
  t: string;
begin
  if FHasFeas then t := '有达标配方' else t := '无达标配方';
  Result := Format('当前 %.3f/%.3f/%.3f，ΔE %.2f，成本 %.1f 元；约束内最省 ΔE %.2f / %.1f 元（%s）',
    [FCa, FCb, FCc, FCurDE, FCurCost, FBestDE, FBestCost, t]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaColorForm.Render;
var
  cv: TCanvas;
  i, j, n, x, y, px, py, ax, ay, bx, by, cx, cy: Integer;
  ca, cb, cc, de: Double;
  C: TRGB;
  lab: TLab;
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

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '配色 —— 三只染料，配到多像算像');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 28, Format('来样 %d；ΔE 合格线 %.1f；蓝染料湿牢度上限 %.2f；点三角形内任意点改配方',
    [FSample + 1, TOL, CMAX]));

  // ---------------- concentration triangle ----------------
  ax := 172; ay := 84;        // A vertex (red dye)
  bx := 62;  by := 372;       // B bottom-left (yellow)
  cx := 282; cy := 372;       // C bottom-right (blue)

  cv.Pen.Color := TColor($00C8C8C8);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00FCFCFD);
  cv.Polygon([Point(ax, ay), Point(cx, cy), Point(bx, by)]);
  cv.Brush.Style := bsClear;

  // heat map: green = inside tolerance
  n := NG;
  for i := 0 to n do
    for j := 0 to n - i do
      begin
        ca := i / n; cb := j / n; cc := 1 - ca - cb;
        x := Round(ax * ca + bx * cb + cx * cc);
        y := Round(ay * ca + by * cb + cy * cc);
        de := FGridDE[i, j];
        if de <= TOL then
          cv.Pen.Color := TColor($0050A040)
        else if de <= 3 then
          cv.Pen.Color := TColor($0080C0E8)
        else if de <= 8 then
          cv.Pen.Color := TColor($00C8D8E8)
        else
          cv.Pen.Color := TColor($00DCDCE2);
        cv.Pixels[x, y] := cv.Pen.Color;
        cv.Pixels[x + 1, y] := cv.Pen.Color;
        cv.Pixels[x, y + 1] := cv.Pen.Color;
        cv.Pixels[x + 1, y + 1] := cv.Pen.Color;
        cv.Pixels[x - 1, y] := cv.Pen.Color;
        cv.Pixels[x, y - 1] := cv.Pen.Color;
      end;

  // fastness limit line: the iso-line c = CMAX, parallel to edge AB
  cv.Pen.Color := TColor($002020C0);
  cv.Pen.Width := 2;
  cv.MoveTo(Round(ax * (1 - CMAX) + cx * CMAX), Round(ay * (1 - CMAX) + cy * CMAX));
  cv.LineTo(Round(bx * (1 - CMAX) + cx * CMAX), Round(by * (1 - CMAX) + cy * CMAX));
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($002020C0);
  cv.Font.Size := 8;
  cv.TextOut(Round(ax * (1 - CMAX) + cx * CMAX) - 30,
             Round(ay * (1 - CMAX) + cy * CMAX) - 16,
    '牢度上限 C=' + Format('%.2f', [CMAX]));

  // cheapest feasible recipe
  if FBestCost < 1e8 then
    begin
      x := Round(ax * FBestA + bx * FBestB + cx * FBestC);
      y := Round(ay * FBestA + by * FBestB + cy * FBestC);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := TColor($00306020);
      cv.Pen.Color := TColor($00306020);
      cv.Ellipse(x - 5, y - 5, x + 5, y + 5);
      cv.Brush.Style := bsClear;

      cv.Font.Color := TColor($00306020);
      cv.Font.Size := 8;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := clWhite;
      cv.Pen.Color := clWhite;
      cv.Rectangle(x - 44, y - 16, x - 44 + cv.TextWidth('最省') + 4, y - 16 + cv.TextHeight('最省') + 2);
      cv.Brush.Style := bsClear;
      cv.TextOut(x - 42, y - 15, '最省');
    end;

  // closest colour, even if it breaks the limit
  if FPureC > CMAX then
    begin
      px := Round(ax * FPureA + bx * FPureB + cx * FPureC);
      py := Round(ay * FPureA + by * FPureB + cy * FPureC);
      cv.Pen.Color := TColor($008040A0);
      cv.Pen.Width := 2;
      cv.Brush.Style := bsClear;
      cv.Ellipse(px - 8, py - 8, px + 8, py + 8);
      cv.Pen.Width := 1;

      cv.Font.Color := TColor($008040A0);
      cv.Font.Size := 8;
      txt := Format('最像 C=%.2f 越线', [FPureC]);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := clWhite;
      cv.Pen.Color := clWhite;
      cv.Rectangle(px + 8, py + 10, px + 12 + cv.TextWidth(txt), py + 12 + cv.TextHeight(txt));
      cv.Brush.Style := bsClear;
      cv.TextOut(px + 10, py + 11, txt);
    end;

  // vertex labels
  cv.Font.Color := TColor($00505050);
  cv.Font.Size := 9;
  cv.TextOut(ax - 12, ay - 20, 'A 红');
  cv.TextOut(bx - 26, by + 4, 'B 黄');
  cv.TextOut(cx + 2, cy + 4, 'C 蓝');

  // current recipe (hollow ring; overlaps the optimum when following it)
  x := Round(ax * FCa + bx * FCb + cx * FCc);
  y := Round(ay * FCa + by * FCb + cy * FCc);
  cv.Brush.Style := bsClear;
  cv.Pen.Color := TColor($002020C0);
  cv.Pen.Width := 2;
  cv.Ellipse(x - 8, y - 8, x + 8, y + 8);
  cv.Pen.Width := 1;

  // legend
  cv.Font.Size := 8;
  cv.Font.Color := TColor($00787878);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($0050A040);
  cv.Pen.Color := TColor($0050A040);
  cv.Rectangle(20, 392, 32, 402);
  cv.Brush.Style := bsClear;
  cv.TextOut(36, 391, 'ΔE ≤ 1.2 可交样');
  cv.Brush.Color := TColor($0080C0E8);
  cv.Pen.Color := TColor($0080C0E8);
  cv.Brush.Style := bsSolid;
  cv.Rectangle(130, 392, 142, 402);
  cv.Brush.Style := bsClear;
  cv.TextOut(146, 391, '3 以内 勉强');
  cv.Brush.Color := TColor($00D8D8E0);
  cv.Pen.Color := TColor($00D8D8E0);
  cv.Brush.Style := bsSolid;
  cv.Rectangle(242, 392, 254, 402);
  cv.Brush.Style := bsClear;
  cv.TextOut(258, 391, '更远 不像');

  // ---------------- swatch comparison ----------------
  cv.Brush.Style := bsClear;
  cv.Font.Size := 9;
  cv.Font.Color := TColor($00808080);
  cv.TextOut(360, 58, '客户来样');
  cv.TextOut(470, 58, '当前配方');
  MixToRGB(FTa, FTb, FTc, C);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(Trunc(C.R * 255), Trunc(C.G * 255), Trunc(C.B * 255));
  cv.Pen.Color := TColor($00B0B0B0);
  cv.Rectangle(360, 76, 440, 156);
  MixToRGB(FCa, FCb, FCc, C);
  cv.Brush.Color := MakeRGB(Trunc(C.R * 255), Trunc(C.G * 255), Trunc(C.B * 255));
  cv.Pen.Color := TColor($00B0B0B0);
  cv.Rectangle(470, 76, 550, 156);
  cv.Brush.Style := bsClear;

  cv.Font.Color := TColor($002B2B2B);
  cv.Font.Size := 14;
  cv.Font.Style := [fsBold];
  cv.TextOut(360, 164, Format('ΔE = %.2f', [FCurDE]));
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  lab := FCurLab;
  cv.TextOut(360, 190, Format('配色 L %.1f  a %.1f  b %.1f', [lab.L, lab.A, lab.B]));
  lab := FTarget;
  cv.TextOut(360, 206, Format('来样 L %.1f  a %.1f  b %.1f', [lab.L, lab.A, lab.B]));

  // ---------------- dye strength bars ----------------
  cv.Brush.Style := bsClear;
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(360, 228, '三只染料用量（浓度）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  cv.Font.Color := TColor($00905050);
  cv.TextOut(360, 252, 'A 红');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00F0F0F2);
  cv.Pen.Color := TColor($00E0E0E4);
  cv.Rectangle(400, 252, 560, 264);
  cv.Brush.Color := TColor($008080C0);
  cv.Pen.Color := TColor($008080C0);
  cv.Rectangle(400, 252, 400 + Round(FCa * 160), 264);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00505050);
  cv.TextOut(564, 250, Format('%.3f', [FCa]));

  cv.Font.Color := TColor($00905050);
  cv.TextOut(360, 272, 'B 黄');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00F0F0F2);
  cv.Pen.Color := TColor($00E0E0E4);
  cv.Rectangle(400, 272, 560, 284);
  cv.Brush.Color := TColor($0060A0C0);
  cv.Pen.Color := TColor($0060A0C0);
  cv.Rectangle(400, 272, 400 + Round(FCb * 160), 284);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00505050);
  cv.TextOut(564, 270, Format('%.3f', [FCb]));

  cv.Font.Color := TColor($00905050);
  cv.TextOut(360, 292, 'C 蓝');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00F0F0F2);
  cv.Pen.Color := TColor($00E0E0E4);
  cv.Rectangle(400, 292, 560, 304);
  cv.Brush.Color := TColor($00C08040);
  cv.Pen.Color := TColor($00C08040);
  cv.Rectangle(400, 292, 400 + Round(FCc * 160), 304);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00505050);
  cv.TextOut(564, 290, Format('%.3f', [FCc]));

  // red tick at the blue limit
  px := 400 + Round(CMAX * 160);
  cv.Pen.Color := TColor($002020C0);
  cv.Pen.Width := 2;
  cv.MoveTo(px, 290);
  cv.LineTo(px, 306);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := TColor($002020C0);
  cv.TextOut(px - 26, 308, '牢度上限');

  // ---------------- explanation ----------------
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(360, 330, '为什么不能直接照最像的配');
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00707070);
  cv.TextOut(360, 348, Format('最像那组 C = %.2f，超出湿牢度上限 %.2f；', [FPureC, CMAX]));
  cv.TextOut(360, 364, Format('压到 %.2f 以内，ΔE 从 %.2f 涨到 %.2f。', [CMAX, FPureDE, FBestDE]));
  cv.TextOut(360, 380, '要么客户认这个色差，要么换染料重打样。');

  // ---------------- bottom: three options ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(16, 410, '三条路：最像 / 最省 / 现在');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00F6F7F9);
  cv.Pen.Color := TColor($00E4E6EA);
  cv.Rectangle(20, 432, 618, 466);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00505050);
  if FPureC > CMAX then txt := '（蓝超上限，做不了）' else txt := '';
  cv.TextOut(28, 436, Format('只求色差：A %.3f  B %.3f  C %.3f → ΔE %.2f，成本 %.1f 元%s',
    [FPureA, FPureB, FPureC, FPureDE, FPureCost, txt]));

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00F6F7F9);
  cv.Pen.Color := TColor($00E4E6EA);
  cv.Rectangle(20, 472, 618, 506);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00306020);
  if FHasFeas then txt := '（达标）' else txt := '（仍不达标，需放宽牢度）';
  cv.TextOut(28, 476, Format('牢度内最省：A %.3f  B %.3f  C %.3f → ΔE %.2f，成本 %.1f 元%s',
    [FBestA, FBestB, FBestC, FBestDE, FBestCost, txt]));

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00F6F7F9);
  cv.Pen.Color := TColor($00E4E6EA);
  cv.Rectangle(20, 512, 618, 548);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($002020C0);
  cv.TextOut(28, 516, Format('当前：A %.3f  B %.3f  C %.3f → ΔE %.2f，成本 %.1f 元',
    [FCa, FCb, FCc, FCurDE, FCurCost]));

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaColorForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FCurDE]);
  lblV2.Caption := Format('%.1f 元', [FCurCost]);
  lblV3.Caption := Format('%.3f', [FCc]);
  if FHasFeas then lblV4.Caption := Format('%.2f / %.0f 元', [FBestDE, FBestCost])
  else lblV4.Caption := Format('无（%.2f）', [FBestDE]);
end;

{ --------------------------------------------------------------- interaction --- }

procedure TLayaColorForm.CanvasMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  wa, wb, wc, det: Double;
begin
  if Button <> mbLeft then Exit;
  if (Y < 80) or (Y > 376) or (X < 58) or (X > 288) then Exit;
  // barycentric inverse
  wa := (372 - Y) / (372 - 84);
  wb := ((282 - X) - (282 - 172) * wa) / (282 - 62);
  wc := 1 - wa - wb;
  if wb < 0 then wb := 0;
  if wc < 0 then wc := 0;
  det := wa + wb + wc;
  if det <= 0 then Exit;
  FCa := wa / det; FCb := wb / det; FCc := wc / det;
  EvalRecipe;
  Render;
  UpdateKpi;
  LogLine(Format('配方      : A %.3f / B %.3f / C %.3f → ΔE %.2f，成本 %.1f 元',
    [FCa, FCb, FCc, FCurDE, FCurCost]));
  SaveStatsCsv;
end;

procedure TLayaColorForm.btnMinDEClick(Sender: TObject);
var
  t: string;
begin
  FCa := FPureA; FCb := FPureB; FCc := FPureC;
  EvalRecipe;
  Render;
  UpdateKpi;
  if FCc > CMAX then t := '，超牢度上限' else t := '';
  LogLine(Format('preset    : 只求色差 → ΔE %.2f（蓝 %.3f）%s', [FCurDE, FCc, t]));
  SaveStatsCsv;
end;

procedure TLayaColorForm.btnCheapClick(Sender: TObject);
var
  t: string;
begin
  FCa := FBestA; FCb := FBestB; FCc := FBestC;
  EvalRecipe;
  Render;
  UpdateKpi;
  if FHasFeas then t := '（达标）' else t := '（仍不达标）';
  LogLine(Format('preset    : 牢度内最省 → ΔE %.2f，成本 %.1f 元%s', [FCurDE, FCurCost, t]));
  SaveStatsCsv;
end;

procedure TLayaColorForm.btnSampleClick(Sender: TObject);
begin
  SetSample(1 - FSample);
  Solve;
  FCa := FBestA; FCb := FBestB; FCc := FBestC;
  EvalRecipe;
  Render;
  UpdateKpi;
  LogLine(Format('sample    : 换到第 %d 块来样 → 目标 L %.1f a %.1f b %.1f；最省 ΔE %.2f / %.1f 元',
    [FSample + 1, FTarget.L, FTarget.A, FTarget.B, FBestDE, FBestCost]));
  SaveStatsCsv;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaColorForm.AttachService;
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

procedure TLayaColorForm.AttachWork;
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

procedure TLayaColorForm.AttachDone;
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

procedure TLayaColorForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

function TLayaColorForm.BuildAdviceState: string;
begin
  Result := Format(
    'A dyehouse must match a customer swatch with three dyes: A red, B yellow, C blue. ' +
    'The three concentrations sum to one, so every recipe is a point in a triangle. ' +
    'Chroma tolerance is delta-E 1.2, but the blue dye has a wet-fastness limit of %.2f. ' +
    'The closest possible color needs A %.3f B %.3f C %.3f, delta-E %.2f, cost %.1f. ' +
    'The cheapest recipe inside the fastness limit is A %.3f B %.3f C %.3f, delta-E %.2f, cost %.1f. ' +
    'Question: submit the cheap-but-slightly-off recipe, submit the closest color and ask ' +
    'for a fastness waiver, or change dyes entirely?',
    [CMAX, FPureA, FPureB, FPureC, FPureDE, FPureCost,
     FBestA, FBestB, FBestC, FBestDE, FBestCost]);
end;

procedure TLayaColorForm.btnAdviceClick(Sender: TObject);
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
  LayaAddChoice(FQuestions, 'submit',
    'Pick what the dyehouse should submit, given the fastness limit is a hard rule but the customer judges delta-E.');
  LayaChoiceOption(FQuestions.O['submit'], 'accept_cheap', 'Submit the cheap recipe inside the limit');
  LayaChoiceOption(FQuestions.O['submit'], 'accept_tight', 'Submit the closest color and ask for a waiver');
  LayaChoiceOption(FQuestions.O['submit'], 'rematch', 'Change dyes and match again');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在看色差与牢度…）';
  TLayaBusy.Show(Self, '正在判交哪一方…', '模型看数字，本机重算配方');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaColorForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaColorForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('submit');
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
      '本机：' + LocalKey + LineEnding + '不一致 → 以色差与牢度为前提：' + VerdictText;
  SaveStatsCsv;
end;

// -selftest -attach only: attach and ask once, synchronously, so the two golden
// lines recorded with the model online can be reproduced.
procedure TLayaColorForm.ServiceProbe;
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
    LayaAddChoice(FQuestions, 'submit',
      'Pick what the dyehouse should submit, given the fastness limit is a hard rule but the customer judges delta-E.');
    LayaChoiceOption(FQuestions.O['submit'], 'accept_cheap', 'Submit the cheap recipe inside the limit');
    LayaChoiceOption(FQuestions.O['submit'], 'accept_tight', 'Submit the closest color and ask for a waiver');
    LayaChoiceOption(FQuestions.O['submit'], 'rematch', 'Change dyes and match again');
    AdviceWork;
    AdviceDone;
  except
    on E: Exception do LogLine('probe error: ' + E.ClassName + ': ' + E.Message);
  end;
end;

{ ------------------------------------------------------------------- files --- }

procedure TLayaColorForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('sample|%d', [FSample]));
    sl.Add(Format('cur_a|%.4f', [FCa]));
    sl.Add(Format('cur_b|%.4f', [FCb]));
    sl.Add(Format('cur_c|%.4f', [FCc]));
    sl.Add(Format('cur_de|%.3f', [FCurDE]));
    sl.Add(Format('cur_cost|%.2f', [FCurCost]));
    sl.Add(Format('pure_de|%.3f', [FPureDE]));
    sl.Add(Format('pure_cost|%.2f', [FPureCost]));
    sl.Add(Format('pure_c|%.4f', [FPureC]));
    sl.Add(Format('best_de|%.3f', [FBestDE]));
    sl.Add(Format('best_cost|%.2f', [FBestCost]));
    sl.Add(Format('best_c|%.4f', [FBestC]));
    sl.Add(Format('feasible|%d', [Ord(FHasFeas)]));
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

procedure TLayaColorForm.SaveScreenshot;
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

procedure TLayaColorForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaColorForm.TimerTick(Sender: TObject);
var
  t: string;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        if FPureC > CMAX then t := '超' else t := '未超';
        LogLine(Format('selftest  : 只求色差 A %.3f/B %.3f/C %.3f → ΔE %.2f，成本 %.1f（蓝%s上限）',
          [FPureA, FPureB, FPureC, FPureDE, FPureCost, t]));
        if FHasFeas then t := '（达标）' else t := '（不达标）';
        LogLine(Format('selftest  : 牢度内最省 A %.3f/B %.3f/C %.3f → ΔE %.2f，成本 %.1f%s',
          [FBestA, FBestB, FBestC, FBestDE, FBestCost, t]));
        LogLine(Format('selftest  : 当前配方 ΔE %.2f，成本 %.1f', [FCurDE, FCurCost]));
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
        // Board-only image: handy for a pixel diff against the Delphi build.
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaColorForm.FormCreate(Sender: TObject);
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
  FSelfTest := FindCmdLineSwitch('selftest');
  FWantService := FindCmdLineSwitch('attach');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetSample(0);
  Solve;
  FCa := FBestA; FCb := FBestB; FCc := FBestC;
  EvalRecipe;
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

  LogLine('start     : 来样 L ' + Format('%.1f a %.1f b %.1f', [FTarget.L, FTarget.A, FTarget.B]) +
    '；本机 ' + LocalKey + '（' + VerdictText + '）');

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaColorForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaColorForm.FormDestroy(Sender: TObject);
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

procedure TLayaColorForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaColorForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
