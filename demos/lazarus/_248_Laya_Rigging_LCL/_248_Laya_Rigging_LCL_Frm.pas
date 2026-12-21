unit _248_Laya_Rigging_LCL_Frm;
// ============================================================================
//  _248_Laya_Rigging - two-leg lift: which sling breaks first?
//
//  Why this demo exists: a 12 m, 12 t beam is lifted on two wire ropes from one
//  hook. It looks "even on both sides", but the centre of gravity sits 0.8 m off
//  centre, so on the pick one sling takes about seventy percent of the load and
//  the other hangs slack. The slings are rated 8 t; the number comes out 8.3 t.
//  The fix is simple in principle - raise the hook, shrink the included angle -
//  but headroom and lift height are limited. That trade is usually settled by an
//  experienced eye until something fails.
//
//  Model: beam horizontal, pick points A and B, centre of gravity xg, weight W,
//  hook at height h.
//    vertical reactions  VA = W(xB-xg)/(xB-xA), VB = W - VA;
//    the hook slides until horizontal components balance: VA*a/h = VB*b/h, so
//    a = d*VB/W;
//    sling tension  T = V*sqrt(a^2+h^2)/h  (i.e. V/cos(theta));
//    included angle = thetaA + thetaB; horizontal squeeze Fh = T*sin(theta).
//
//  Port notes:
//    * RGB() replaced by the local MakeRGB() packer;
//    * every physical constant is ": Double" typed (§51) so the printed three
//      decimals cannot drift on constant folding;
//    * DrawCurve sweeps h in 0.25 m steps exactly like the reference - the curve
//      is the real-scale one, the sketch above it is vertically compressed.
//
//  Files next to the exe (relative names only):
//      _248_Laya_Rigging_LCL_service.json / _run.log / _stats.csv / _screen.png
//      _248_Laya_Rigging_LCL_chart.png
//
//  Command line: -selftest     log four rigging states, snapshot, exit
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

  BLEN: Double = 12.0;      // beam length, m
  BWEI: Double = 12.0;      // total weight, t
  XA_C: Double = 1.5;       // pick point A from the left end, m
  XB_C: Double = 10.5;      // pick point B from the left end, m
  XG_C: Double = 5.2;       // centre of gravity, 0.8 m off centre
  WLL: Double = 8.0;        // single sling rating, t
  HMIN: Double = 3.0; HMAX: Double = 11.0;   // hook height range, m
  ANGMAX: Double = 60.0;    // code: sling angle should stay under 60 deg

  PPM: Double = 24.0;       // sketch scale: 1 m = 24 px
  BX0 = 40;                 // beam left end on canvas
  BY = 186;                 // beam centre line y

  CX0 = 64; CX1 = 604;      // curve area
  CY0 = 282; CY1 = 438;
  TMAX: Double = 14.0;      // left axis: sling tension, t
  AMAX: Double = 140.0;     // right axis: included angle, degrees

type
  TRig = record
    H, a, b, Xh: Double;
    Va, Vb, Ta, Tb: Double;
    AngA, AngB, AngSum, Fh, TMax: Double;
    Tip: Boolean;                 // centre of gravity outside the pick points
  end;

  TLayaRiggingForm = class(TForm)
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
    btnHUp: TButton;
    btnHDn: TButton;
    btnXUp: TButton;
    btnXdn: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnHUpClick(Sender: TObject);
    procedure btnHDnClick(Sender: TObject);
    procedure btnXUpClick(Sender: TObject);
    procedure btnXdnClick(Sender: TObject);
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

    FH, FXg: Double;
    R: TRig;

    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    procedure Solve(const h, xg: Double; out rr: TRig);
    function  Rise(const h, xg: Double): Double;
    function  AngleAt(const h, xg: Double): Double;
    procedure Render;
    procedure DrawScene(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
    procedure DrawCurve(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    function  SlingColor(const t: Double): TColor;
    procedure ClearAdvice;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaRiggingForm: TLayaRiggingForm;

implementation

{$R *.lfm}

// Delphi's RGB() is a Windows macro; TColor is 0x00BBGGRR.
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ----------------------------------------------------------------- statics --- }

procedure TLayaRiggingForm.Solve(const h, xg: Double; out rr: TRig);
var
  d: Double;
begin
  d := XB_C - XA_C;
  rr.H := h;
  rr.Va := BWEI * (XB_C - xg) / d;
  rr.Vb := BWEI - rr.Va;
  rr.Tip := (rr.Va <= 0) or (rr.Vb <= 0);

  if rr.Tip then
    begin
      // centre of gravity outside the pick points: the beam would tip, there is
      // no meaningful tension to report
      rr.a := 0; rr.b := d; rr.Xh := XA_C;
      rr.Ta := 0; rr.Tb := 0; rr.AngA := 0; rr.AngB := 0;
      rr.AngSum := 0; rr.Fh := 0; rr.TMax := 0;
      Exit;
    end;

  rr.a := d * rr.Vb / BWEI;         // hook offset from point A
  rr.b := d - rr.a;
  rr.Xh := XA_C + rr.a;
  rr.AngA := ArcTan2(rr.a, h) * 180 / Pi;
  rr.AngB := ArcTan2(rr.b, h) * 180 / Pi;
  rr.AngSum := rr.AngA + rr.AngB;
  rr.Ta := rr.Va * Sqrt(rr.a * rr.a + h * h) / h;
  rr.Tb := rr.Vb * Sqrt(rr.b * rr.b + h * h) / h;
  rr.TMax := Max(rr.Ta, rr.Tb);
  rr.Fh := rr.Ta * Sin(rr.AngA * Pi / 180);
end;

function TLayaRiggingForm.Rise(const h, xg: Double): Double;
var
  rr: TRig;
begin
  Solve(h, xg, rr);
  Result := rr.TMax;
end;

function TLayaRiggingForm.AngleAt(const h, xg: Double): Double;
var
  rr: TRig;
begin
  Solve(h, xg, rr);
  Result := rr.AngSum;
end;

function TLayaRiggingForm.SlingColor(const t: Double): TColor;
begin
  if t > WLL then Result := MakeRGB(198, 62, 56)
  else if t > WLL * 0.85 then Result := MakeRGB(206, 138, 40)
  else Result := MakeRGB(56, 140, 92);
end;

function TLayaRiggingForm.LocalKey: string;
begin
  if R.Tip then Result := 'spreader'
  else if R.TMax > WLL then Result := 'upsize'
  else if R.AngSum > ANGMAX then Result := 'spreader'
  else Result := 'ok';
end;

function TLayaRiggingForm.VerdictText: string;
begin
  if R.Tip then
    Result := Format('重心在吊点外面（%.1f m 之外）：一起吊就翻，先把吊点挪到重心两侧', [XB_C])
  else if R.TMax > WLL then
    Result := Format('最大索力 %.2f t 超了额定 %.1f t：抬钩高到 %.1f m 以内，或换大一级索具',
      [R.TMax, WLL, HMAX])
  else if R.AngSum > ANGMAX then
    Result := Format('索力没问题（%.2f t），可索夹角 %.0f° 超过 60°：加横梁撑开，或再抬钩',
      [R.TMax, R.AngSum])
  else
    Result := Format('最大索力 %.2f t（额定 %.1f t），夹角 %.0f°：这钩可以起', [R.TMax, WLL, R.AngSum]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaRiggingForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('12 m / 12 t 横梁，两点吊：钩高 %.1f m，重心在 %.1f m（偏 %.1f m）',
    [FH, FXg, Abs(FXg - BLEN / 2)]));

  DrawScene(cv);
  DrawBars(cv);
  DrawCurve(cv);

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(60, 60, 60);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 458, '结论：' + VerdictText);

  cv.Font.Style := [];
  cv.Font.Size := 8;
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 478, Format('VA %.2f t / VB %.2f t（偏载 %.0f%%）· 索力 TA %.2f t / TB %.2f t · 夹角 %.1f° · 水平挤压 %.2f t',
    [R.Va, R.Vb, Abs(R.Va - R.Vb) / BWEI * 100, R.Ta, R.Tb, R.AngSum, R.Fh]));
  cv.TextOut(10, 494, '注：示意图纵向压缩，非等比；下半曲线是真实比例。');
  cv.TextOut(10, 510, '规范：索夹角宜 ≤ 60°，越大水平挤压越狠；钩越高越省索，但吊装高度和净空要够。');

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaRiggingForm.DrawScene(const cv: TCanvas);
var
  ax, bx, yb, xh, yh, xg, px, i, lx, ly: Integer;
  colA, colB: TColor;
begin
  // beam
  yb := BY;
  ax := BX0 + Round(XA_C * PPM);
  bx := BX0 + Round(XB_C * PPM);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(206, 210, 218);
  cv.FillRect(Rect(BX0, yb - 7, BX0 + Round(BLEN * PPM), yb + 7));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(150, 156, 168);
  cv.Rectangle(BX0, yb - 7, BX0 + Round(BLEN * PPM) + 1, yb + 8);

  // centre of gravity
  xg := BX0 + Round(FXg * PPM);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(60, 64, 72);
  cv.Polygon([Point(xg, yb + 9), Point(xg - 6, yb + 20), Point(xg + 6, yb + 20)]);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(xg - 16, yb + 22, Format('重心 %.2f m', [FXg]));
  // pick points
  cv.Pen.Color := MakeRGB(90, 96, 110);
  cv.Pen.Width := 2;
  cv.MoveTo(ax, yb - 7); cv.LineTo(ax, yb - 16);
  cv.MoveTo(bx, yb - 7); cv.LineTo(bx, yb - 16);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(90, 96, 110);
  cv.Brush.Style := bsClear;
  cv.TextOut(ax - 4, yb + 2, 'A');
  cv.TextOut(bx - 4, yb + 2, 'B');

  // hook (vertically compressed 13 px per metre so it stays on the canvas)
  xh := BX0 + Round(R.Xh * PPM);
  yh := yb - Round(FH * 13);
  if yh < 34 then yh := 34;
  cv.Pen.Color := MakeRGB(70, 74, 82);
  cv.Pen.Width := 2;
  cv.MoveTo(xh, 22); cv.LineTo(xh, yh);
  cv.Pen.Width := 1;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(240, 186, 60);
  cv.Ellipse(xh - 5, yh - 4, xh + 6, yh + 5);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(140, 110, 20);
  cv.TextOut(xh + 10, yh - 18, Format('钩高 %.1f m', [FH]));

  // slings
  colA := SlingColor(R.Ta);
  colB := SlingColor(R.Tb);
  cv.Pen.Width := 3;
  cv.Pen.Color := colA;
  cv.MoveTo(xh, yh); cv.LineTo(ax, yb - 16);
  cv.Pen.Color := colB;
  cv.MoveTo(xh, yh); cv.LineTo(bx, yb - 16);
  cv.Pen.Width := 1;

  // tension labels, placed 62% down each sling
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := colA;
  cv.Brush.Style := bsClear;
  lx := xh + Round((ax - xh) * 0.62);
  ly := yh + Round((yb - 16 - yh) * 0.62);
  cv.TextOut(lx - 44, ly, Format('%.2f t', [R.Ta]));
  cv.Font.Color := colB;
  lx := xh + Round((bx - xh) * 0.62);
  ly := yh + Round((yb - 16 - yh) * 0.62);
  cv.TextOut(lx + 8, ly, Format('%.2f t', [R.Tb]));
  cv.Font.Style := [];

  // colour legend for the slings
  cv.Font.Size := 8;
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(352, 176, '索色：绿=有余量  橙=超 85%  红=超额定');

  // included angle marker
  cv.Pen.Color := MakeRGB(180, 184, 192);
  cv.Pen.Style := psDot;
  cv.MoveTo(xh, yh); cv.LineTo(xh, yb - 30);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.Brush.Style := bsClear;
  cv.TextOut(xh - 20, yh + 40, Format('夹角 %.0f°', [R.AngSum]));

  // metre ruler under the beam
  cv.Pen.Color := MakeRGB(222, 224, 228);
  cv.MoveTo(BX0, BY + 40); cv.LineTo(BX0 + Round(BLEN * PPM), BY + 40);
  for i := 0 to 6 do
    begin
      px := BX0 + Round(i * 2 * PPM);
      cv.MoveTo(px, BY + 40); cv.LineTo(px, BY + 45);
      cv.Font.Size := 7;
      cv.Font.Color := TColor($00808080);
      cv.Brush.Style := bsClear;
      cv.TextOut(px - 4, BY + 46, IntToStr(i * 2));
    end;
  cv.Brush.Style := bsClear;
end;

procedure TLayaRiggingForm.DrawBars(const cv: TCanvas);
var
  x0, i: Integer;
  t: Double;
  w: Integer;
  col: TColor;
begin
  x0 := 356;
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, 60, '两根索吃多少');
  cv.Font.Style := [];
  cv.Font.Size := 8;
  cv.Font.Color := TColor($00808080);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, 78, Format('额定 %0.1f t／根（红线）', [WLL]));

  for i := 0 to 1 do
    begin
      if i = 0 then t := Round(R.Ta * 100) / 100 else t := Round(R.Tb * 100) / 100;
      col := SlingColor(t);
      // groove
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(238, 240, 244);
      cv.FillRect(Rect(x0, 100 + i * 30, x0 + 240, 122 + i * 30));
      // value: 24 px per tonne, full scale 10 t
      w := Round(t / 10.0 * 240);
      if w > 240 then w := 240;
      cv.Brush.Color := col;
      cv.FillRect(Rect(x0, 100 + i * 30, x0 + w, 122 + i * 30));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      if w > 46 then cv.TextOut(x0 + 4, 103 + i * 30, Format('%.2f t', [t]));
      cv.Font.Color := col;
      cv.Brush.Style := bsClear;
      if i = 0 then cv.TextOut(x0 + 246, 103 + i * 30, 'A')
      else cv.TextOut(x0 + 246, 103 + i * 30, 'B');
    end;

  // rating line
  cv.Pen.Color := MakeRGB(150, 76, 70);
  cv.Pen.Width := 2;
  cv.MoveTo(x0 + Round(WLL / 10 * 240), 96);
  cv.LineTo(x0 + Round(WLL / 10 * 240), 148);
  cv.Pen.Width := 1;

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, 156, Format('偏载 %.0f%%：VA %.2f t、VB %.2f t', [Abs(R.Va - R.Vb) / BWEI * 100, R.Va, R.Vb]));
end;

procedure TLayaRiggingForm.DrawCurve(const cv: TCanvas);
var
  i, n, x, y, yT, yA: Integer;
  h, tm, an: Double;
  px, py: Integer;
begin
  // backdrop
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 252, 253);
  cv.FillRect(Rect(CX0, CY0, CX1, CY1));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(226, 228, 232);
  cv.Rectangle(CX0, CY0, CX1 + 1, CY1 + 1);

  // horizontal grid every 2 t
  cv.Font.Size := 7;
  cv.Font.Color := TColor($00808080);
  for i := 0 to 7 do
    begin
      yT := CY1 - Round(i * 2 / TMAX * (CY1 - CY0));
      cv.Pen.Style := psDot;
      cv.Pen.Color := MakeRGB(232, 234, 238);
      cv.MoveTo(CX0 + 1, yT); cv.LineTo(CX1 - 1, yT);
      cv.Pen.Style := psSolid;
      cv.Brush.Style := bsClear;
      cv.TextOut(CX0 - 22, yT - 5, IntToStr(i * 2));
    end;

  // rating line
  yT := CY1 - Round(WLL / TMAX * (CY1 - CY0));
  cv.Pen.Color := MakeRGB(150, 76, 70);
  cv.Pen.Style := psDash;
  cv.MoveTo(CX0 + 1, yT); cv.LineTo(CX1 - 1, yT);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(170, 50, 46);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0 + 4, yT - 15, Format('额定 %.1f t', [WLL]));

  // 60 degree line on the right axis
  yA := CY1 - Round(ANGMAX / AMAX * (CY1 - CY0));
  cv.Pen.Color := MakeRGB(150, 156, 168);
  cv.Pen.Style := psDot;
  cv.MoveTo(CX0 + 1, yA); cv.LineTo(CX1 - 1, yA);
  cv.Pen.Style := psSolid;
  cv.Font.Color := MakeRGB(120, 126, 138);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX1 - 60, yA - 15, '夹角 60°');

  // tension curve, drawn in its own pass so it does not look like a sawtooth
  cv.Pen.Width := 2;
  cv.Pen.Color := MakeRGB(198, 62, 56);
  n := 0;
  h := HMIN;
  while h <= HMAX + 0.001 do
    begin
      tm := Rise(h, FXg);
      x := CX0 + Round((h - HMIN) / (HMAX - HMIN) * (CX1 - CX0));
      py := CY1 - Round(Min(tm, TMAX) / TMAX * (CY1 - CY0));
      if n = 0 then cv.MoveTo(x, py) else cv.LineTo(x, py);
      Inc(n);
      h := h + 0.25;
    end;

  // angle curve, grey-blue dashed
  cv.Pen.Style := psDash;
  cv.Pen.Color := MakeRGB(110, 120, 150);
  n := 0;
  h := HMIN;
  while h <= HMAX + 0.001 do
    begin
      an := AngleAt(h, FXg);
      x := CX0 + Round((h - HMIN) / (HMAX - HMIN) * (CX1 - CX0));
      px := CY1 - Round(Min(an, AMAX) / AMAX * (CY1 - CY0));
      if n = 0 then cv.MoveTo(x, px) else cv.LineTo(x, px);
      Inc(n);
      h := h + 0.25;
    end;
  cv.Pen.Style := psSolid;
  cv.Pen.Width := 1;

  // current hook height
  x := CX0 + Round((FH - HMIN) / (HMAX - HMIN) * (CX1 - CX0));
  cv.Pen.Color := MakeRGB(70, 160, 96);
  cv.Pen.Width := 2;
  cv.MoveTo(x, CY0 + 2); cv.LineTo(x, CY1 - 1);
  cv.Pen.Width := 1;
  yT := CY1 - Round(Min(R.TMax, TMAX) / TMAX * (CY1 - CY0));
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(198, 62, 56);
  cv.Ellipse(x - 3, yT - 3, x + 4, yT + 4);
  cv.Brush.Style := bsClear;

  // axis labels
  cv.Font.Size := 8;
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0, CY1 + 4, Format('%0.0f m', [HMIN]));
  cv.TextOut(CX1 - 22, CY1 + 4, Format('%0.0f m', [HMAX]));
  cv.TextOut(CX0 + 120, CY1 + 4, '钩高 h');
  cv.TextOut(CX0 - 20, CY0 - 16, '索力 t');
  cv.TextOut(CX1 - 56, CY0 - 16, '夹角 °');
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(198, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0 + 60, CY0 - 16, '—— 最大索力');
  cv.Font.Color := MakeRGB(110, 120, 150);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0 + 176, CY0 - 16, '—— 索夹角');
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(60, 60, 60);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0, CY0 - 34, '钩高怎么选：越抬越省索，但吊装高度和净空要够');
  cv.Font.Style := [];
end;

procedure TLayaRiggingForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f t', [R.TMax]);
  lblV2.Caption := Format('%.0f°', [R.AngSum]);
  lblV3.Caption := Format('%.0f%%', [Abs(R.Va - R.Vb) / BWEI * 100]);
  lblV4.Caption := Format('%.2f t', [R.Fh]);
end;

{ ---------------------------------------------------------------- persistence --- }

procedure TLayaRiggingForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('hook_height|%.2f', [FH]));
    sl.Add(Format('cog_x|%.2f', [FXg]));
    sl.Add(Format('va|%.3f', [R.Va]));
    sl.Add(Format('vb|%.3f', [R.Vb]));
    sl.Add(Format('ta|%.3f', [R.Ta]));
    sl.Add(Format('tb|%.3f', [R.Tb]));
    sl.Add(Format('angle_sum|%.2f', [R.AngSum]));
    sl.Add(Format('horizontal|%.3f', [R.Fh]));
    sl.Add(Format('wll|%.2f', [WLL]));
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

procedure TLayaRiggingForm.SaveScreenshot;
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

procedure TLayaRiggingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaRiggingForm.ClearAdvice;
begin
  // any parameter change invalidates the previous laya verdict, so it cannot
  // sit next to KPIs it no longer describes
  if FLayaPick = '' then Exit;
  FLayaPick := ''; FTopProb := 0;
  lblAdvice.Caption := '（参数变了，重新【让 laya 判】）';
end;

{ --------------------------------------------------------------- interaction --- }

procedure TLayaRiggingForm.btnHUpClick(Sender: TObject);
begin
  FH := FH + 1.0;
  if FH > HMAX then FH := HMAX;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('hook      : h=%.1f m → TA %.2f / TB %.2f，夹角 %.1f°，最大 %.2f t（%s）',
    [FH, R.Ta, R.Tb, R.AngSum, R.TMax, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaRiggingForm.btnHDnClick(Sender: TObject);
begin
  FH := FH - 1.0;
  if FH < HMIN then FH := HMIN;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('hook      : h=%.1f m → TA %.2f / TB %.2f，夹角 %.1f°，最大 %.2f t（%s）',
    [FH, R.Ta, R.Tb, R.AngSum, R.TMax, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaRiggingForm.btnXUpClick(Sender: TObject);
begin
  FXg := FXg + 0.4;
  if FXg > 10.8 then FXg := 10.8;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('cog       : 重心 %.2f m → VA %.2f / VB %.2f，TA %.2f / TB %.2f（%s）',
    [FXg, R.Va, R.Vb, R.Ta, R.Tb, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaRiggingForm.btnXdnClick(Sender: TObject);
begin
  FXg := FXg - 0.4;
  if FXg < 1.2 then FXg := 1.2;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('cog       : 重心 %.2f m → VA %.2f / VB %.2f，TA %.2f / TB %.2f（%s）',
    [FXg, R.Va, R.Vb, R.Ta, R.Tb, LocalKey]));
  SaveStatsCsv;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaRiggingForm.AttachService;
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

procedure TLayaRiggingForm.AttachWork;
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

procedure TLayaRiggingForm.AttachDone;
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

procedure TLayaRiggingForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaRiggingForm.btnAdviceClick(Sender: TObject);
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
    'A 12 metre steel beam weighing 12 tonnes is lifted by two wire-rope slings hanging ' +
    'from the same hook. The pick points are 1.5 m and 10.5 m from the left end, and the ' +
    'centre of gravity sits at %.2f m from the left end. The hook is %.1f m above the beam. ' +
    'Vertical reactions work out to %.2f t at point A and %.2f t at point B, so the load is ' +
    'badly shared. Because both slings share one hook, the sling tensions are %.2f t and ' +
    '%.2f t, and the included angle between them is %.0f degrees, which squeezes the beam ' +
    'with a horizontal force of %.2f t. Each sling is rated at %.1f t. Question: is this lift ' +
    'acceptable as rigged, should a spreader beam be added to reduce the sling angle, or ' +
    'should the rigger go up one size in slings?',
    [FXg, FH, R.Va, R.Vb, R.Ta, R.Tb, R.AngSum, R.Fh, WLL]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Decide what the rigger should do with this lift plan.');
  LayaChoiceOption(FQuestions.O['act'], 'ok', 'The lift is acceptable as rigged, proceed');
  LayaChoiceOption(FQuestions.O['act'], 'spreader', 'Add a spreader beam or raise the hook to cut the sling angle');
  LayaChoiceOption(FQuestions.O['act'], 'upsize', 'Go up one size in slings, the tension exceeds the rating');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在算这笔账…）';
  TLayaBusy.Show(Self, '正在判这钩能不能起…', '模型看索力与夹角，本机重解静力');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaRiggingForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaRiggingForm.AdviceDone;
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
      '本机：' + LocalKey + LineEnding + '不一致 —— 以索具出厂检验单为准';
  SaveStatsCsv;
end;

{ -------------------------------------------------------------------- form --- }

procedure TLayaRiggingForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : h=%.1f xg=%.2f → VA %.2f VB %.2f，TA %.2f TB %.2f，夹角 %.1f，Fh %.2f（%s）',
          [FH, FXg, R.Va, R.Vb, R.Ta, R.Tb, R.AngSum, R.Fh, LocalKey]));

        FH := 9.0; Solve(FH, FXg, R);
        LogLine(Format('selftest  : h=%.1f → 最大 %.2f t，夹角 %.1f（%s）', [FH, R.TMax, R.AngSum, LocalKey]));

        FH := 6.0; FXg := 8.6; Solve(FH, FXg, R);
        LogLine(Format('selftest  : 重心 %.2f m → VA %.2f VB %.2f（%.1f%% 偏载），夹角 %.1f（%s）',
          [FXg, R.Va, R.Vb, Abs(R.Va - R.Vb) / BWEI * 100, R.AngSum, LocalKey]));

        FH := 6.0; FXg := 11.2; Solve(FH, FXg, R);
        LogLine(Format('selftest  : 重心 %.2f m → 吊点外，Tip=%s（%s）',
          [FXg, BoolToStr(R.Tip, True), LocalKey]));

        FH := 6.0; FXg := 5.2; Solve(FH, FXg, R);
        Render; UpdateKpi; ClearAdvice;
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

procedure TLayaRiggingForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  // open the log before touching any UI: if construction fails we still want a
  // trace of how far it got
  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FH := 6.0; FXg := XG_C;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);
    FLog.Write_('step       : chart bitmap ok');

    Solve(FH, FXg, R);
    FLog.Write_('step       : statics ok');
    LayoutAll;
    FLog.Write_('step       : layout ok');
    Render;
    FLog.Write_('step       : render ok');
    UpdateKpi;
    FLog.Write_('step       : kpi ok');

    FClient := nil; FManager := nil;
    FState := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
    lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
    FLog.Write_('endpoint   : ' + FConfig.Endpoint);

    LogLine(Format('start     : h=%.1f m，重心 %.2f m，TA %.2f / TB %.2f，夹角 %.1f → %s',
      [FH, FXg, R.Ta, R.Tb, R.AngSum, LocalKey]));

    FRunner := TLayaRunner.Create;
    FTimer := TTimer.Create(Self);
    FTimer.Interval := 120;
    FTimer.OnTimer := @TimerTick;
    FTimer.Enabled := True;
  except
    on E: Exception do
      begin
        FLog.Write_('create ERR : ' + E.ClassName + ': ' + E.Message);
        if FSelfTest then Halt(3);
      end;
  end;
end;

procedure TLayaRiggingForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaRiggingForm.FormDestroy(Sender: TObject);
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

procedure TLayaRiggingForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaRiggingForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
