unit Laya_Rigging_Frm;
// ============================================================================
//  _248_Laya_Rigging - 吊装：两根索谁先断
//
//  行业痛点：车间吊一根 12 米长、12 吨重的横梁，两根等长钢丝绳挂在同一个钩
//  上，看着"两边一样"，其实构件重心偏了 0.8 米 —— 起吊那一下，一根索吃七成
//  力，另一根松着。索具额定 8 t，算下来 8.3 t，就差这一点点。想救也简单：
//  钩子抬高一点，索夹角小了，力就小；可吊车净空和吊装高度又不够。这笔账平时
//  靠老师傅"看着差不多"，出了事才知道差多少。
//
//  模型：构件水平、两吊点 A(xA)、B(xB)、重心 xg、总重 W、钩在高度 h。
//        竖向反力  VA = W(xB−xg)/(xB−xA)，VB = W − VA；
//        钩的水平位置由水平分力自平衡定出：VA·a/h = VB·b/h → a = d·VB/W；
//        索力      T = V·√(a²+h²)/h（也就是 V/cosθ）；
//        索夹角    = θA + θB；水平挤压 Fh = T·sinθ。
//  画面：上半是侧视示意（梁、重心三角、钩、两根索，超载的索变红），右上角
//        两根索的力与额定线对比，下半是"钩高 → 索力/夹角"曲线，竖线是当前钩高。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.Generics.Collections,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;

  BLEN   = 12.0;        // 构件长 m
  BWEI   = 12.0;        // 总重 t
  XA_C   = 1.5;         // 吊点 A 距左端 m
  XB_C   = 10.5;        // 吊点 B 距左端 m
  XG_C   = 5.2;         // 重心距左端 m（偏 0.8 m）
  WLL    = 8.0;         // 单根索具额定 t
  HMIN   = 3.0; HMAX = 11.0;   // 钩高范围 m
  ANGMAX = 60.0;        // 规范：索夹角不宜大于 60°

  PPM    = 24.0;        // 示意：1 m = 24 px
  BX0    = 40;          // 梁左端画布 x
  BY     = 186;         // 梁中线 y

  CX0 = 64; CX1 = 604;  // 曲线区
  CY0 = 282; CY1 = 438;
  TMAX = 14.0;          // 曲线左轴：索力 t
  AMAX = 140.0;         // 曲线右轴：夹角 °

type
  TRig = record
    H, a, b, Xh: Double;
    Va, Vb, Ta, Tb: Double;
    AngA, AngB, AngSum, Fh, TMax: Double;
    Tip: Boolean;                 // 重心跑到吊点外面去了
  end;

  TLayaRiggingForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FChart: TBitmap;

    FH, FXg: Double;
    R: TRig;

    FLayaPick: string;
    FTopProb: Double;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnHUp, btnHDn, btnXUp, btnXdn, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure Solve(const h, xg: Double; out rr: TRig);
    function  Rise(const h, xg: Double): Double;   // 该钩高下的最大索力
    function  AngleAt(const h, xg: Double): Double;
    procedure Render;
    procedure DrawScene(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
    procedure DrawCurve(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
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
    procedure btnHUpClick(Sender: TObject);
    procedure btnHDnClick(Sender: TObject);
    procedure btnXUpClick(Sender: TObject);
    procedure btnXdnClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaRiggingForm: TLayaRiggingForm;

implementation

{$R *.dfm}

{ ------------------------------------------------------------------ 力学 --- }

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
      // 重心在吊点之外：构件会翻，力算不出有意义的值
      rr.a := 0; rr.b := d; rr.Xh := XA_C;
      rr.Ta := 0; rr.Tb := 0; rr.AngA := 0; rr.AngB := 0;
      rr.AngSum := 0; rr.Fh := 0; rr.TMax := 0;
      Exit;
    end;

  rr.a := d * rr.Vb / BWEI;         // 钩到 A 点的水平距离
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
  if t > WLL then Result := RGB(198, 62, 56)
  else if t > WLL * 0.85 then Result := RGB(206, 138, 40)
  else Result := RGB(56, 140, 92);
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

{ ------------------------------------------------------------------ 画面 --- }

procedure TLayaRiggingForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('12 m / 12 t 横梁，两点吊：钩高 %.1f m，重心在 %.1f m（偏 %.1f m）',
    [FH, FXg, Abs(FXg - BLEN / 2)]));

  DrawScene(cv);
  DrawBars(cv);
  DrawCurve(cv);

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(60, 60, 60);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 458, '结论：' + VerdictText);

  cv.Font.Style := [];
  cv.Font.Size := 8;
  cv.Font.Color := $00707070;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 478, Format('VA %.2f t / VB %.2f t（偏载 %.0f%%）· 索力 TA %.2f t / TB %.2f t · 夹角 %.1f° · 水平挤压 %.2f t',
    [R.Va, R.Vb, Abs(R.Va - R.Vb) / BWEI * 100, R.Ta, R.Tb, R.AngSum, R.Fh]));
  cv.TextOut(10, 494, '注：示意图纵向压缩，非等比；下半曲线是真实比例。');
  cv.TextOut(10, 510, '规范：索夹角宜 ≤ 60°，越大水平挤压越狠；钩越高越省索，但吊装高度和净空要够。');

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
    end;
end;

procedure TLayaRiggingForm.DrawScene(const cv: TCanvas);
var
  ax, bx, yb, xh, yh, xg, px, i, lx, ly: Integer;
  colA, colB: TColor;
begin
  // 梁
  yb := BY;
  ax := BX0 + Round(XA_C * PPM);
  bx := BX0 + Round(XB_C * PPM);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(206, 210, 218);
  cv.FillRect(Rect(BX0, yb - 7, BX0 + Round(BLEN * PPM), yb + 7));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(150, 156, 168);
  cv.Rectangle(BX0, yb - 7, BX0 + Round(BLEN * PPM) + 1, yb + 8);

  // 重心
  xg := BX0 + Round(FXg * PPM);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(60, 64, 72);
  cv.Polygon([Point(xg, yb + 9), Point(xg - 6, yb + 20), Point(xg + 6, yb + 20)]);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(xg - 16, yb + 22, Format('重心 %.2f m', [FXg]));
  // 吊点
  cv.Pen.Color := RGB(90, 96, 110);
  cv.Pen.Width := 2;
  cv.MoveTo(ax, yb - 7); cv.LineTo(ax, yb - 16);
  cv.MoveTo(bx, yb - 7); cv.LineTo(bx, yb - 16);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(90, 96, 110);
  cv.Brush.Style := bsClear;
  cv.TextOut(ax - 4, yb + 2, 'A');
  cv.TextOut(bx - 4, yb + 2, 'B');

  // 钩
  xh := BX0 + Round(R.Xh * PPM);
  yh := yb - Round(FH * 13);             // 竖向压缩，钩别跑出画面顶
  if yh < 34 then yh := 34;
  cv.Pen.Color := RGB(70, 74, 82);
  cv.Pen.Width := 2;
  cv.MoveTo(xh, 22); cv.LineTo(xh, yh);
  cv.Pen.Width := 1;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(240, 186, 60);
  cv.Ellipse(xh - 5, yh - 4, xh + 6, yh + 5);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(140, 110, 20);
  cv.Brush.Style := bsClear;
  cv.TextOut(xh + 10, yh - 18, Format('钩高 %.1f m', [FH]));

  // 索
  colA := SlingColor(R.Ta);
  colB := SlingColor(R.Tb);
  cv.Pen.Width := 3;
  cv.Pen.Color := colA;
  cv.MoveTo(xh, yh); cv.LineTo(ax, yb - 16);
  cv.Pen.Color := colB;
  cv.MoveTo(xh, yh); cv.LineTo(bx, yb - 16);
  cv.Pen.Width := 1;

  // 索力标签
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

  // 额定线（在示意图右下角画个小图例）
  cv.Font.Size := 8;
  cv.Font.Color := $00606060;
  cv.Brush.Style := bsClear;
  cv.TextOut(352, 176, '索色：绿=有余量  橙=超 85%  红=超额定');

  // 夹角弧：以钩为顶点，两条索之间
  cv.Pen.Color := RGB(180, 184, 192);
  cv.Pen.Style := psDot;
  cv.MoveTo(xh, yh); cv.LineTo(xh, yb - 30);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  cv.Brush.Style := bsClear;
  cv.TextOut(xh - 20, yh + 40, Format('夹角 %.0f°', [R.AngSum]));

  // 坐标尺
  cv.Pen.Color := RGB(222, 224, 228);
  cv.MoveTo(BX0, BY + 40); cv.LineTo(BX0 + Round(BLEN * PPM), BY + 40);
  for i := 0 to 6 do
    begin
      px := BX0 + Round(i * 2 * PPM);
      cv.MoveTo(px, BY + 40); cv.LineTo(px, BY + 45);
      cv.Font.Size := 7;
      cv.Font.Color := $00808080;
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, 60, '两根索吃多少');
  cv.Font.Style := [];
  cv.Font.Size := 8;
  cv.Font.Color := $00808080;
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, 78, Format('额定 %0.1f t／根（红线）', [WLL]));

  for i := 0 to 1 do
    begin
      if i = 0 then t := Round(R.Ta * 100) / 100 else t := Round(R.Tb * 100) / 100;
      col := SlingColor(t);
      // 槽
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(238, 240, 244);
      cv.FillRect(Rect(x0, 100 + i * 30, x0 + 240, 122 + i * 30));
      // 值
      w := Round(t / 10.0 * 240);
      if w > 240 then w := 240;
      cv.Brush.Color := col;
      cv.FillRect(Rect(x0, 100 + i * 30, x0 + w, 122 + i * 30));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.Brush.Style := bsClear;
      if w > 46 then cv.TextOut(x0 + 4, 103 + i * 30, Format('%.2f t', [t]));
      cv.Font.Color := col;
      cv.Brush.Style := bsClear;
      cv.TextOut(x0 + 246, 103 + i * 30, IfThen(i = 0, 'A', 'B'));
    end;

  // 额定红线
  cv.Pen.Color := RGB(150, 76, 70);
  cv.Pen.Width := 2;
  cv.MoveTo(x0 + Round(WLL / 10 * 240), 96);
  cv.LineTo(x0 + Round(WLL / 10 * 240), 148);
  cv.Pen.Width := 1;

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, 156, Format('偏载 %.0f%%：VA %.2f t、VB %.2f t', [Abs(R.Va - R.Vb) / BWEI * 100, R.Va, R.Vb]));
end;

procedure TLayaRiggingForm.DrawCurve(const cv: TCanvas);
var
  i, n, x, y, yT, yA: Integer;
  h, tm, an: Double;
  px, py: Integer;
begin
  // 底
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 252, 253);
  cv.FillRect(Rect(CX0, CY0, CX1, CY1));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(226, 228, 232);
  cv.Rectangle(CX0, CY0, CX1 + 1, CY1 + 1);

  // 横向网格（0..14 t 每 2 t）
  cv.Font.Size := 7;
  cv.Font.Color := $00808080;
  for i := 0 to 7 do
    begin
      yT := CY1 - Round(i * 2 / TMAX * (CY1 - CY0));
      cv.Pen.Style := psDot;
      cv.Pen.Color := RGB(232, 234, 238);
      cv.MoveTo(CX0 + 1, yT); cv.LineTo(CX1 - 1, yT);
      cv.Pen.Style := psSolid;
      cv.Brush.Style := bsClear;
      cv.TextOut(CX0 - 22, yT - 5, IntToStr(i * 2));
    end;

  // 额定线
  yT := CY1 - Round(WLL / TMAX * (CY1 - CY0));
  cv.Pen.Color := RGB(150, 76, 70);
  cv.Pen.Style := psDash;
  cv.MoveTo(CX0 + 1, yT); cv.LineTo(CX1 - 1, yT);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(170, 50, 46);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0 + 4, yT - 15, Format('额定 %.1f t', [WLL]));

  // 夹角 60° 线（右轴）
  yA := CY1 - Round(ANGMAX / AMAX * (CY1 - CY0));
  cv.Pen.Color := RGB(150, 156, 168);
  cv.Pen.Style := psDot;
  cv.MoveTo(CX0 + 1, yA); cv.LineTo(CX1 - 1, yA);
  cv.Pen.Style := psSolid;
  cv.Font.Color := RGB(120, 126, 138);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX1 - 60, yA - 15, '夹角 60°');

  // 索力曲线（实线红）—— 单独一趟画完，混着画会看成锯齿
  cv.Pen.Width := 2;
  cv.Pen.Color := RGB(198, 62, 56);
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

  // 夹角曲线（虚线灰蓝）
  cv.Pen.Style := psDash;
  cv.Pen.Color := RGB(110, 120, 150);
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

  // 当前钩高竖线
  x := CX0 + Round((FH - HMIN) / (HMAX - HMIN) * (CX1 - CX0));
  cv.Pen.Color := RGB(70, 160, 96);
  cv.Pen.Width := 2;
  cv.MoveTo(x, CY0 + 2); cv.LineTo(x, CY1 - 1);
  cv.Pen.Width := 1;
  yT := CY1 - Round(Min(R.TMax, TMAX) / TMAX * (CY1 - CY0));
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(198, 62, 56);
  cv.Ellipse(x - 3, yT - 3, x + 4, yT + 4);
  cv.Brush.Style := bsClear;

  // 轴标签
  cv.Font.Size := 8;
  cv.Font.Color := $00707070;
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0, CY1 + 4, Format('%0.0f m', [HMIN]));
  cv.TextOut(CX1 - 22, CY1 + 4, Format('%0.0f m', [HMAX]));
  cv.TextOut(CX0 + 120, CY1 + 4, '钩高 h');
  cv.TextOut(CX0 - 20, CY0 - 16, '索力 t');
  cv.TextOut(CX1 - 56, CY0 - 16, '夹角 °');
  cv.Font.Size := 8;
  cv.Font.Color := RGB(198, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0 + 60, CY0 - 16, '—— 最大索力');
  cv.Font.Color := RGB(110, 120, 150);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0 + 176, CY0 - 16, '—— 索夹角');
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(60, 60, 60);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaRiggingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaRiggingForm.ClearAdvice;
begin
  // 参数一改，上一次 laya 的结论就作废了，别让它跟新的 KPI 打架
  if FLayaPick = '' then Exit;
  FLayaPick := ''; FTopProb := 0;
  lblAdvice.Caption := '（参数变了，重新【让 laya 判】）';
end;

{ ------------------------------------------------------------------ 交互 --- }

procedure TLayaRiggingForm.btnHUpClick(Sender: TObject);
begin
  FH := FH + 1.0;
  if FH > HMAX then FH := HMAX;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('hook      : h=%.1f m → TA %.2f / TB %.2f，夹角 %.1f°，最大 %.2f t（%s）',
    [FH, R.Ta, R.Tb, R.AngSum, R.TMax, LocalKey]));
end;

procedure TLayaRiggingForm.btnHDnClick(Sender: TObject);
begin
  FH := FH - 1.0;
  if FH < HMIN then FH := HMIN;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('hook      : h=%.1f m → TA %.2f / TB %.2f，夹角 %.1f°，最大 %.2f t（%s）',
    [FH, R.Ta, R.Tb, R.AngSum, R.TMax, LocalKey]));
end;

procedure TLayaRiggingForm.btnXUpClick(Sender: TObject);
begin
  FXg := FXg + 0.4;
  if FXg > 10.8 then FXg := 10.8;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('cog       : 重心 %.2f m → VA %.2f / VB %.2f，TA %.2f / TB %.2f（%s）',
    [FXg, R.Va, R.Vb, R.Ta, R.Tb, LocalKey]));
end;

procedure TLayaRiggingForm.btnXdnClick(Sender: TObject);
begin
  FXg := FXg - 0.4;
  if FXg < 1.2 then FXg := 1.2;
  Solve(FH, FXg, R);
  Render; UpdateKpi; ClearAdvice;
  LogLine(Format('cog       : 重心 %.2f m → VA %.2f / VB %.2f，TA %.2f / TB %.2f（%s）',
    [FXg, R.Va, R.Vb, R.Ta, R.Tb, LocalKey]));
end;

{ ------------------------------------------------------------------ 服务 --- }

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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 —— 以索具出厂检验单为准';
end;

procedure TLayaRiggingForm.TimerTick(Sender: TObject);
begin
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
        Update; Application.ProcessMessages; Sleep(120); Update;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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

{ ------------------------------------------------------------------ 壳 --- }

procedure TLayaRiggingForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  FH := 6.0; FXg := XG_C;

  Caption := '吊装 · 两根索谁先断（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  Solve(FH, FXg, R);
  FLog.Write_('step       : statics ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : h=%.1f m，重心 %.2f m，TA %.2f / TB %.2f，夹角 %.1f → %s',
    [FH, FXg, R.Ta, R.Tb, R.AngSum, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRiggingForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      if not (FSelfTest and FCaptured) then
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FTimer <> nil then FTimer.Enabled := False;
    FLog.Write_('---- shut-down ----');
  finally
  end;
end;

procedure TLayaRiggingForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaRiggingForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 100;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8; Caption := '吊装 · 两根索谁先断';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 38; AutoSize := False;
      WordWrap := True;
      Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：12 米长、12 吨重的横梁，两根等长钢丝绳挂同一个钩，看着"两边一样"，其实重心偏了 0.8 米 —— 起吊那一下一根索吃七成力。' +
        '想看能不能救，就得在"抬钩高省索"和"吊装高度不够"之间算清楚。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 74; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption :=
        '操作：① 【钩高 ±1 m】【重心 ±0.4 m】看索力和夹角怎么变 → ② 【连接服务】后【让 laya 判】这钩能不能起';
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 736; Top := 34; Width := 300; AutoSize := False;
      Font.Size := 9; Font.Color := $00808080; Caption := '服务：尚未连接';
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 100; Width := 716; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3; Caption := '侧视受力 / 两索对比 / 钩高选择';
      Font.Size := 9; Font.Color := $00808080;
    end;

  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 616;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '最大索力 t'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '索夹角'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '偏载率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '水平挤压 t'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnHUp := TButton.Create(Self);
  with btnHUp do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 86; Height := 28;
      Caption := '钩高 +1m'; OnClick := btnHUpClick;
    end;
  btnHDn := TButton.Create(Self);
  with btnHDn do
    begin
      Parent := pnlRight; Left := 110; Top := 128; Width := 86; Height := 28;
      Caption := '钩高 −1m'; OnClick := btnHDnClick;
    end;
  btnXUp := TButton.Create(Self);
  with btnXUp do
    begin
      Parent := pnlRight; Left := 204; Top := 128; Width := 86; Height := 28;
      Caption := '重心 +0.4'; OnClick := btnXUpClick;
    end;
  btnXdn := TButton.Create(Self);
  with btnXdn do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 86; Height := 28;
      Caption := '重心 −0.4'; OnClick := btnXdnClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 130; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 160; Top := 200; Width := 130; Height := 28;
      Caption := '让 laya 判'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 240; Width := 280; Height := 84;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 330; Width := 280; Height := 270;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这台在算什么' + sLineBreak + sLineBreak +
        '· 12 m、12 t 的梁，吊点在 1.5 m 和 10.5 m，' + sLineBreak +
        '  重心 5.2 m（偏 0.8 m）。' + sLineBreak + sLineBreak +
        '· 竖向反力由力矩平衡定：' + sLineBreak +
        '  VA = W(xB−xg)/(xB−xA)，VB = W − VA。' + sLineBreak + sLineBreak +
        '· 两根索挂同一个钩，钩会自己挪到水平' + sLineBreak +
        '  力自平衡的位置：VA·a = VB·b。' + sLineBreak + sLineBreak +
        '· 索力 T = V·√(a²+h²)/h，夹角 = θA+θB。' + sLineBreak +
        '  h 越小夹角越大、索力越大，这是纯几何。' + sLineBreak + sLineBreak +
        '· 判据：重心出吊点 → 加横梁改吊点；' + sLineBreak +
        '  索力超额定 → 换大一级；夹角 > 60° → 加横梁；' + sLineBreak +
        '  其余 → 可以起。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 146;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;
end;

procedure TLayaRiggingForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaRiggingForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
