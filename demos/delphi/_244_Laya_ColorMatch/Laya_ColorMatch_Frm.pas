unit Laya_ColorMatch_Frm;
// ============================================================================
//  _244_Laya_ColorMatch - 电脑测配色：三只染料，配到多像算像
//
//  行业痛点：印染厂来一块客户样布，打样员凭经验开三方（A/B/C 三只染料），
//  配出来偏一点就回修，一缸布几十公斤。更麻烦的是"配得像"和"配得起"是两件事：
//  蓝染料显色正、但湿牢度差，车间规定用量不能超过 0.32；压到 0.32 以内色差
//  就上去了 —— 到底交"最像的"还是"最省的"，得同时看色差和成本。
//
//  模型：Kubelka-Munk 单常数，K/S = (1-R)²/(2R)，
//        (K/S)mix = (K/S)base + Σ ci·(K/S)i，反解 R，再按 sRGB→XYZ→Lab 算色差。
//  画面：三元浓度三角（热力点 = 色差，绿点 = 达标区，斜线 = 牢度上限）、
//        来样/当前配方两块色片 + ΔE、三只染料用量条 + 成本。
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
  NG = 44;                 // 三角网格分辨率
  TOL = 1.2;               // 色差合格线
  CMAX = 0.32;             // 蓝染料湿牢度上限

type
  TRGB = record R, G, B: Double; end;
  TLab = record L, A, B: Double; end;

  TLayaColorForm = class(TForm)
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

    FCa, FCb, FCc: Double;        // 当前配方
    FTa, FTb, FTc: Double;        // 来样（真值，用于生成目标色）
    FTarget: TLab;
    FCurDE, FCurCost: Double;
    FCurLab: TLab;
    // 网格结果
    FGridDE: array[0..NG, 0..NG] of Double;
    FBestA, FBestB, FBestC: Double;   // 约束内最省
    FBestDE, FBestCost: Double;
    FPureA, FPureB, FPureC: Double;   // 无约束最小色差
    FPureDE, FPureCost: Double;
    FHasFeas: Boolean;
    FLayaPick: string;
    FTopProb: Double;
    FSample: Integer;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnMinDE, btnCheap, btnSample, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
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
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure CanvasMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnMinDEClick(Sender: TObject);
    procedure btnCheapClick(Sender: TObject);
    procedure btnSampleClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaColorForm: TLayaColorForm;

implementation

{$R *.dfm}

const
  // 三只染料在 R/G/B 三个波段的 K/S 系数（单位浓度）
  KA_R = 0.16; KA_G = 1.85; KA_B = 2.30;   // A 红
  KB_R = 0.05; KB_G = 0.10; KB_B = 1.15;   // B 黄
  KC_R = 1.80; KC_G = 1.25; KC_B = 0.22;   // C 蓝
  KSB_R = 0.075; KSB_G = 0.075; KSB_B = 0.095;   // 基布
  PRICE_A = 14.0; PRICE_B = 9.0; PRICE_C = 22.0; // 元/kg 折算

function Sgn(const v: Double): Double;
begin
  if v < 0 then Result := -1 else Result := 1;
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
  // 线性反射率直接当线性 sRGB 用（D65）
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
      // 没有达标配方：取牢度上限内色差最小的那个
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
      if FPureDE + 0.3 < FBestDE then Result := 'accept_cheap'
      else Result := 'accept_tight';
    end
  else
    Result := 'rematch';
end;

function TLayaColorForm.VerdictText: string;
begin
  Result := Format('当前 %.3f/%.3f/%.3f，ΔE %.2f，成本 %.1f 元；约束内最省 ΔE %.2f / %.1f 元（%s）',
    [FCa, FCb, FCc, FCurDE, FCurCost, FBestDE, FBestCost,
     IfThen(FHasFeas, '有达标配方', '无达标配方')]);
end;

{ ------------------------------------------------------------------ 绘制 --- }

procedure TLayaColorForm.Render;
var
  cv: TCanvas;
  i, j, n, x, y, px, py, ax, ay, bx, by, cx, cy: Integer;
  ca, cb, cc, t, de: Double;
  C: TRGB;
  lab: TLab;
  txt: string;
  r, g, b: Integer;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '配色 —— 三只染料，配到多像算像');
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 28, Format('来样 %d；ΔE 合格线 %.1f；蓝染料湿牢度上限 %.2f；点三角形内任意点改配方',
    [FSample + 1, TOL, CMAX]));

  // ---------------- 三元浓度三角 ----------------
  ax := 172; ay := 84;        // A 顶点（红染料）
  bx := 62;  by := 372;       // B 左下（黄）
  cx := 282; cy := 372;       // C 右下（蓝）

  cv.Pen.Color := $00C8C8C8;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00FCFCFD;
  cv.Polygon([Point(ax, ay), Point(cx, cy), Point(bx, by)]);
  cv.Brush.Style := bsClear;

  // 热力点：色差越小越绿
  n := NG;
  for i := 0 to n do
    for j := 0 to n - i do
      begin
        ca := i / n; cb := j / n; cc := 1 - ca - cb;
        x := Round(ax * ca + bx * cb + cx * cc);
        y := Round(ay * ca + by * cb + cy * cc);
        de := FGridDE[i, j];
        if de <= TOL then
          cv.Pen.Color := $0050A040
        else if de <= 3 then
          cv.Pen.Color := $0080C0E8
        else if de <= 8 then
          cv.Pen.Color := $00C8D8E8
        else
          cv.Pen.Color := $00DCDCE2;
        cv.Pixels[x, y] := cv.Pen.Color;
        cv.Pixels[x + 1, y] := cv.Pen.Color;
        cv.Pixels[x, y + 1] := cv.Pen.Color;
        cv.Pixels[x + 1, y + 1] := cv.Pen.Color;
        cv.Pixels[x - 1, y] := cv.Pen.Color;
        cv.Pixels[x, y - 1] := cv.Pen.Color;
      end;

  // 牢度上限线：c = CMAX 的等值线（平行于 AB 边）
  cv.Pen.Color := $002020C0; cv.Pen.Width := 2;
  cv.MoveTo(Round(ax * (1 - CMAX) + bx * 0 + cx * CMAX), Round(ay * (1 - CMAX) + by * 0 + cy * CMAX));
  cv.LineTo(Round(ax * 0 + bx * (1 - CMAX) + cx * CMAX), Round(ay * 0 + by * (1 - CMAX) + cy * CMAX));
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
  cv.Font.Color := $002020C0; cv.Font.Size := 8;
  cv.TextOut(Round(ax * (1 - CMAX) + cx * CMAX) - 30,
             Round(ay * (1 - CMAX) + cy * CMAX) - 16,
    '牢度上限 C=' + Format('%.2f', [CMAX]));

  // 约束内最省点
  if FBestCost < 1e8 then
    begin
      x := Round(ax * FBestA + bx * FBestB + cx * FBestC);
      y := Round(ay * FBestA + by * FBestB + cy * FBestC);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := $00306020;
      cv.Pen.Color := $00306020;
      cv.Ellipse(x - 5, y - 5, x + 5, y + 5);
      cv.Brush.Style := bsClear;

      cv.Font.Color := $00306020; cv.Font.Size := 8;
      cv.Brush.Style := bsSolid; cv.Brush.Color := clWhite; cv.Pen.Color := clWhite;
      cv.Rectangle(x - 44, y - 16, x - 44 + cv.TextWidth('最省') + 4, y - 16 + cv.TextHeight('最省') + 2);
      cv.Brush.Style := bsClear;
      cv.TextOut(x - 42, y - 15, '最省');
    end;

  // 最像但越线点（无约束最优）
  if FPureC > CMAX then
    begin
      px := Round(ax * FPureA + bx * FPureB + cx * FPureC);
      py := Round(ay * FPureA + by * FPureB + cy * FPureC);
      cv.Pen.Color := $008040A0; cv.Pen.Width := 2;
      cv.Brush.Style := bsClear;
      cv.Ellipse(px - 8, py - 8, px + 8, py + 8);
      cv.Pen.Width := 1;

      cv.Font.Color := $008040A0; cv.Font.Size := 8;
      txt := Format('最像 C=%.2f 越线', [FPureC]);
      cv.Brush.Style := bsSolid; cv.Brush.Color := clWhite; cv.Pen.Color := clWhite;
      cv.Rectangle(px + 8, py + 10, px + 12 + cv.TextWidth(txt), py + 12 + cv.TextHeight(txt));
      cv.Brush.Style := bsClear;
      cv.TextOut(px + 10, py + 11, txt);
    end;

  // 顶点标注
  cv.Font.Color := $00505050; cv.Font.Size := 9;
  cv.TextOut(ax - 12, ay - 20, 'A 红');
  cv.TextOut(bx - 26, by + 4, 'B 黄');
  cv.TextOut(cx + 2, cy + 4, 'C 蓝');

  // 当前配方点（空心环，和最省重合时就是"现在按最省配"）
  x := Round(ax * FCa + bx * FCb + cx * FCc);
  y := Round(ay * FCa + by * FCb + cy * FCc);
  cv.Brush.Style := bsClear;
  cv.Pen.Color := $002020C0; cv.Pen.Width := 2;
  cv.Ellipse(x - 8, y - 8, x + 8, y + 8);
  cv.Pen.Width := 1;
  // 图例
  cv.Font.Size := 8; cv.Font.Color := $00787878;
  cv.Brush.Style := bsSolid; cv.Brush.Color := $0050A040; cv.Pen.Color := $0050A040;
  cv.Rectangle(20, 392, 32, 402);
  cv.Brush.Style := bsClear;
  cv.TextOut(36, 391, 'ΔE ≤ 1.2 可交样');
  cv.Brush.Color := $0080C0E8; cv.Pen.Color := $0080C0E8; cv.Brush.Style := bsSolid;
  cv.Rectangle(130, 392, 142, 402);
  cv.Brush.Style := bsClear;
  cv.TextOut(146, 391, '3 以内 勉强');
  cv.Brush.Color := $00D8D8E0; cv.Pen.Color := $00D8D8E0; cv.Brush.Style := bsSolid;
  cv.Rectangle(242, 392, 254, 402);
  cv.Brush.Style := bsClear;
  cv.TextOut(258, 391, '更远 不像');

  // ---------------- 色片对比 ----------------
  cv.Brush.Style := bsClear;
  cv.Font.Size := 9; cv.Font.Color := $00808080;
  cv.TextOut(360, 58, '客户来样');
  cv.TextOut(470, 58, '当前配方');
  MixToRGB(FTa, FTb, FTc, C);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(Trunc(C.R * 255), Trunc(C.G * 255), Trunc(C.B * 255));
  cv.Pen.Color := $00B0B0B0;
  cv.Rectangle(360, 76, 440, 156);
  MixToRGB(FCa, FCb, FCc, C);
  cv.Brush.Color := RGB(Trunc(C.R * 255), Trunc(C.G * 255), Trunc(C.B * 255));
  cv.Pen.Color := $00B0B0B0;
  cv.Rectangle(470, 76, 550, 156);
  cv.Brush.Style := bsClear;

  cv.Font.Color := $002B2B2B; cv.Font.Size := 14; cv.Font.Style := [fsBold];
  cv.TextOut(360, 164, Format('ΔE = %.2f', [FCurDE]));
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  lab := FCurLab;
  cv.TextOut(360, 190, Format('配色 L %.1f  a %.1f  b %.1f', [lab.L, lab.A, lab.B]));
  lab := FTarget;
  cv.TextOut(360, 206, Format('来样 L %.1f  a %.1f  b %.1f', [lab.L, lab.A, lab.B]));

  // ---------------- 用量条 ----------------
  cv.Brush.Style := bsClear;
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(360, 228, '三只染料用量（浓度）');
  cv.Font.Size := 9; cv.Font.Style := [];

  // A
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00905050;
  cv.TextOut(360, 252, 'A 红');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00F0F0F2; cv.Pen.Color := $00E0E0E4;
  cv.Rectangle(400, 252, 560, 264);
  cv.Brush.Color := $008080C0; cv.Pen.Color := $008080C0;
  cv.Rectangle(400, 252, 400 + Round(FCa * 160), 264);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00505050;
  cv.TextOut(564, 250, Format('%.3f', [FCa]));

  cv.Font.Color := $00905050;
  cv.TextOut(360, 272, 'B 黄');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00F0F0F2; cv.Pen.Color := $00E0E0E4;
  cv.Rectangle(400, 272, 560, 284);
  cv.Brush.Color := $0060A0C0; cv.Pen.Color := $0060A0C0;
  cv.Rectangle(400, 272, 400 + Round(FCb * 160), 284);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00505050;
  cv.TextOut(564, 270, Format('%.3f', [FCb]));

  cv.Font.Color := $00905050;
  cv.TextOut(360, 292, 'C 蓝');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00F0F0F2; cv.Pen.Color := $00E0E0E4;
  cv.Rectangle(400, 292, 560, 304);
  cv.Brush.Color := $00C08040; cv.Pen.Color := $00C08040;
  cv.Rectangle(400, 292, 400 + Round(FCc * 160), 304);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00505050;
  cv.TextOut(564, 290, Format('%.3f', [FCc]));

  // C 的上限刻度
  px := 400 + Round(CMAX * 160);
  cv.Pen.Color := $002020C0; cv.Pen.Width := 2;
  cv.MoveTo(px, 290); cv.LineTo(px, 306);
  cv.Pen.Width := 1;
  cv.Font.Size := 8; cv.Font.Color := $002020C0;
  cv.TextOut(px - 26, 308, '牢度上限');

  // ---------------- 说明 ----------------
  cv.Font.Size := 9; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(360, 330, '为什么不能直接照最像的配');
  cv.Font.Size := 8; cv.Font.Style := []; cv.Font.Color := $00707070;
  cv.TextOut(360, 348, Format('最像那组 C = %.2f，超出湿牢度上限 %.2f；', [FPureC, CMAX]));
  cv.TextOut(360, 364, Format('压到 %.2f 以内，ΔE 从 %.2f 涨到 %.2f。', [CMAX, FPureDE, FBestDE]));
  cv.TextOut(360, 380, '要么客户认这个色差，要么换染料重打样。');

  // ---------------- 底部对比 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 410, '三条路：最像 / 最省 / 现在');
  cv.Font.Size := 9; cv.Font.Style := [];

  // 条 1：最小色差（无约束）
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00F6F7F9; cv.Pen.Color := $00E4E6EA;
  cv.Rectangle(20, 432, 618, 466);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00505050;
  cv.TextOut(28, 436, Format('只求色差：A %.3f  B %.3f  C %.3f → ΔE %.2f，成本 %.1f 元%s',
    [FPureA, FPureB, FPureC, FPureDE, FPureCost,
     IfThen(FPureC > CMAX, '（蓝超上限，做不了）', '')]));

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00F6F7F9; cv.Pen.Color := $00E4E6EA;
  cv.Rectangle(20, 472, 618, 506);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00306020;
  cv.TextOut(28, 476, Format('牢度内最省：A %.3f  B %.3f  C %.3f → ΔE %.2f，成本 %.1f 元%s',
    [FBestA, FBestB, FBestC, FBestDE, FBestCost,
     IfThen(FHasFeas, '（达标）', '（仍不达标，需放宽牢度）')]));

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00F6F7F9; cv.Pen.Color := $00E4E6EA;
  cv.Rectangle(20, 512, 618, 548);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $002020C0;
  cv.TextOut(28, 516, Format('当前：A %.3f  B %.3f  C %.3f → ΔE %.2f，成本 %.1f 元',
    [FCa, FCb, FCc, FCurDE, FCurCost]));

  imgBoard.Picture.Bitmap.Width := PW;
  imgBoard.Picture.Bitmap.Height := PH;
  imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
end;

procedure TLayaColorForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FCurDE]);
  lblV2.Caption := Format('%.1f 元', [FCurCost]);
  lblV3.Caption := Format('%.3f', [FCc]);
  if FHasFeas then lblV4.Caption := Format('%.2f / %.0f 元', [FBestDE, FBestCost])
  else lblV4.Caption := Format('无（%.2f）', [FBestDE]);
end;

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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaColorForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ------------------------------------------------------------------ 界面 --- }

procedure TLayaColorForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 96;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '配色 · 三只染料配出来';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1010; AutoSize := False;
      Caption := '用途：来一块客户样布，打样员开三方（红/黄/蓝三只染料）。"配得像"和"配得起"是两件事 —— ' +
        '蓝染料显色正但湿牢度只准用 0.32，压在上限内色差就上去了。这台把色差与成本画在同一张三角图上，一眼看出该交哪一方。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1010; AutoSize := False;
      Caption := '操作：① 点三元三角内任意点换配方（右上色片与 ΔE 立刻变）→ ②【只求色差】【牢度内最省】直接跳配方 → ③【换一块来样】→ ④ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1010; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 100; Width := 724; Height := 612;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '三元浓度三角 / 色片对比 / 三条路';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := CanvasMouseDown;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 616;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '当前色差 ΔE'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 8; Caption := '配方成本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 26; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '蓝用量 / 上限'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 74; Caption := '牢度内最省'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 92; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $00306020; end;

  btnMinDE := TButton.Create(Self);
  with btnMinDE do begin Parent := pnlRight; Left := 16; Top := 128; Width := 88; Height := 28; Caption := '只求色差'; OnClick := btnMinDEClick; Font.Size := 9; end;
  btnCheap := TButton.Create(Self);
  with btnCheap do begin Parent := pnlRight; Left := 110; Top := 128; Width := 96; Height := 28; Caption := '牢度内最省'; OnClick := btnCheapClick; Font.Size := 9; end;
  btnSample := TButton.Create(Self);
  with btnSample do begin Parent := pnlRight; Left := 212; Top := 128; Width := 84; Height := 28; Caption := '换来样'; OnClick := btnSampleClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 164; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 164; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 284; Height := 92; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"交哪一方"；色差与成本由本机重算）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 300; Width := 284; Height := 308; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        'Kubelka-Munk 单常数：K/S = (1−R)²/(2R)，混拼按浓度线性叠加 K/S，' +
        '再反解出反射率 R；三波段近似当线性 sRGB，按 D65 转 XYZ→Lab，色差用 ΔE76。' + sLineBreak + sLineBreak +
        '三只染料：A 红（吸绿蓝）、B 黄（吸蓝）、C 蓝（吸红）。三只浓度之和 = 1，' +
        '所以配方落在一个三角形里 —— 三角上的位置就是配比。' + sLineBreak + sLineBreak +
        '两条约束：' + sLineBreak +
        '· 色差 ΔE ≤ 1.0 才算"对色"。' + sLineBreak +
        '· 蓝染料 C ≤ 0.32（湿牢度）。' + sLineBreak + sLineBreak +
        '绿点区是达标的配方带；蓝斜线是牢度上限。上线越靠 C 顶点，蓝色越重。' +
        '如果绿点全被压在斜线另一侧，就说明"又像又牢"做不到，只能交放宽牢度或换染料。';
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

procedure TLayaColorForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaColorForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

{ ------------------------------------------------------------------ 交互 --- }

procedure TLayaColorForm.CanvasMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  wa, wb, wc, det: Double;
begin
  if Button <> mbLeft then Exit;
  if (Y < 80) or (Y > 376) or (X < 58) or (X > 288) then Exit;
  // 重心坐标反解
  wa := ((372 - Y) / (372 - 84));
  wb := ((282 - X) - (282 - 172) * wa) / (282 - 62);
  wc := 1 - wa - wb;
  if wb < 0 then wb := 0;
  if wc < 0 then wc := 0;
  det := wa + wb + wc;
  if det <= 0 then Exit;
  FCa := wa / det; FCb := wb / det; FCc := wc / det;
  EvalRecipe;
  Render; UpdateKpi;
  LogLine(Format('配方      : A %.3f / B %.3f / C %.3f → ΔE %.2f，成本 %.1f 元',
    [FCa, FCb, FCc, FCurDE, FCurCost]));
end;

procedure TLayaColorForm.btnMinDEClick(Sender: TObject);
begin
  FCa := FPureA; FCb := FPureB; FCc := FPureC;
  EvalRecipe; Render; UpdateKpi;
  LogLine(Format('preset    : 只求色差 → ΔE %.2f（蓝 %.3f）%s', [FCurDE, FCc,
    IfThen(FCc > CMAX, '，超牢度上限', '')]));
end;

procedure TLayaColorForm.btnCheapClick(Sender: TObject);
begin
  FCa := FBestA; FCb := FBestB; FCc := FBestC;
  EvalRecipe; Render; UpdateKpi;
  LogLine(Format('preset    : 牢度内最省 → ΔE %.2f，成本 %.1f 元%s',
    [FCurDE, FCurCost, IfThen(FHasFeas, '（达标）', '（仍不达标）')]));
end;

procedure TLayaColorForm.btnSampleClick(Sender: TObject);
begin
  SetSample(1 - FSample);
  Solve;
  FCa := FBestA; FCb := FBestB; FCc := FBestC;
  EvalRecipe; Render; UpdateKpi;
  LogLine(Format('sample    : 换到第 %d 块来样 → 目标 L %.1f a %.1f b %.1f；最省 ΔE %.2f / %.1f 元',
    [FSample + 1, FTarget.L, FTarget.A, FTarget.B, FBestDE, FBestCost]));
end;

{ ------------------------------------------------------------------ 服务 --- }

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
  FRunner.Start(AttachWork, AttachDone);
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

  state := Format(
    'A dyehouse must match a customer swatch with three dyes: A red, B yellow, C blue. ' +
    'The three concentrations sum to one, so every recipe is a point in a triangle. ' +
    'Chroma tolerance is delta-E 1.2, but the blue dye has a wet-fastness limit of %.2f. ' +
    'The closest possible color needs A %.3f B %.3f C %.3f, delta-E %.2f, cost %.1f. ' +
    'The cheapest recipe inside the fastness limit is A %.3f B %.3f C %.3f, delta-E %.2f, cost %.1f. ' +
    'Question: submit the cheap-but-slightly-off recipe, submit the closest color and ask ' +
    'for a fastness waiver, or change dyes entirely?',
    [CMAX, FPureA, FPureB, FPureC, FPureDE, FPureCost,
     FBestA, FBestB, FBestC, FBestDE, FBestCost]);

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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以色差与牢度为前提：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ 启动 --- }

procedure TLayaColorForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 只求色差 A %.3f/B %.3f/C %.3f → ΔE %.2f，成本 %.1f（蓝%s上限）',
          [FPureA, FPureB, FPureC, FPureDE, FPureCost, IfThen(FPureC > CMAX, '超', '未超')]));
        LogLine(Format('selftest  : 牢度内最省 A %.3f/B %.3f/C %.3f → ΔE %.2f，成本 %.1f%s',
          [FBestA, FBestB, FBestC, FBestDE, FBestCost, IfThen(FHasFeas, '（达标）', '（不达标）')]));
        LogLine(Format('selftest  : 当前配方 ΔE %.2f，成本 %.1f', [FCurDE, FCurCost]));
        Render; UpdateKpi;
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

procedure TLayaColorForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '配色 · 三只染料配出来（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetSample(0);
  Solve;
  FCa := FBestA; FCb := FBestB; FCc := FBestC;
  EvalRecipe;
  FLog.Write_('step       : sim ok');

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

  LogLine('start     : 来样 L ' + Format('%.1f a %.1f b %.1f', [FTarget.L, FTarget.A, FTarget.B]) +
    '；本机 ' + LocalKey + '（' + VerdictText + '）');

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaColorForm.FormClose(Sender: TObject; var Action: TCloseAction);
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
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaColorForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

end.
