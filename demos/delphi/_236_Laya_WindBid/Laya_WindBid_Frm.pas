unit Laya_WindBid_Frm;
// ============================================================================
//  _236_Laya_WindBid - 风电功率申报：分位数申报 vs 偏差考核
//
//  行业痛点：风电场每天要按 15 分钟向调度申报次日出力。报高了，实际发不出来，
//  偏差超带按"少发"罚；报低了，风白白弃掉还要按"多发"罚。两个细则里少发罚得
//  比多发重，所以"报多少"根本不是报预测均值，而是报一个偏保守的分位数。
//  真正的难点是：保守到什么程度？太保守，偏差带外的弃风损失一样肉疼。
//
//  这台干的事：
//    1. 用 7 天 × 96 点的预测-实际样本（误差随出力放大）算出每个申报分位的
//       日考核费用，画出 U 形曲线；
//    2. 现场可拖分位，看当天 24 小时曲线怎么被"申报线"切；
//    3. laya 只判"该更保守还是更激进"，钱由本机算。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  CAP = 50.0;              // 装机 50 MW
  NPT = 96;                // 一天 96 个 15 分钟点
  NDAY = 7;
  NBIN = 50;               // 分位 0.50..0.99 共 50 格
  PBIN = 0.50;             // 起始分位
  BAND = 0.10;             // 偏差带 ±10% 装机
  PEN_SHORT = 150.0;       // 少发（申报 > 实际）罚 元/MWh
  PEN_LONG = 300.0;        // 弃风多发（申报 < 实际）罚 元/MWh，更重

type
  TLayaWindForm = class(TForm)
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

    FPred, FAct: array[0..NDAY - 1, 0..NPT - 1] of Double;   // 预测 / 实际
    FErrSd: array[0..NDAY - 1, 0..NPT - 1] of Double;       // 该点误差标准差
    FCost: array[0..NBIN - 1] of Double;                    // 各分位的日考核费用
    FBestBin: Integer;                                      // 最优分位索引
    FBin: Integer;                                          // 当前分位索引
    FDayCost, FDayAcc, FCurPen, FBestCost: Double;
    FSelDay: Integer;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnSafe, btnBal, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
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
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnSafeClick(Sender: TObject);
    procedure btnBalClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaWindForm: TLayaWindForm;

implementation

{$R *.dfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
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

// 标准正态分位（Acklam 有理逼近）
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
  if P <= 0 then Exit(-9);
  if P >= 1 then Exit(9);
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
  Result := PBIN + i * 0.01;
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
  i := Round((q - PBIN) / 0.01);
  if i < 0 then i := 0;
  if i > NBIN - 1 then i := NBIN - 1;
  Result := i;
end;

// 日形状：三个高斯风峰
function ShapeAt(const t: Integer; const phase: Double): Double;
var
  h: Double;
begin
  h := t * 0.25;                                   // 小时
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
      dayF := 0.82 + 0.10 * (d mod 4);            // 每天的天气档次
      for t := 0 to NPT - 1 do
        begin
          p := CAP * ShapeAt(t, (d mod 3) * 0.8) * dayF;
          if p > CAP then p := CAP;
          if p < 0 then p := 0;
          // 误差随出力放大：低出力时绝对误差小，高出力时大（风电典型）
          sd := CAP * (0.030 + 0.075 * p / CAP);
          FPred[d, t] := p;
          FErrSd[d, t] := sd;
          FAct[d, t] := p + GaussRnd(rnd, 0, sd);
          if FAct[d, t] < 0 then FAct[d, t] := 0;
          if FAct[d, t] > CAP then FAct[d, t] := CAP;
        end;
    end;
end;

// 给定分位 i：申报 = pred + z*sd，逐点算偏差考核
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
        e := bid - FAct[d, t];               // >0 少发，<0 多发
        if Abs(e) > BAND * CAP then
          begin
            if e > 0 then
              c := c + (Abs(e) - BAND * CAP) * 0.25 * PEN_SHORT / 1000   // 千元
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
  FBestBin := 0; FBestCost := 1E18;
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
  // 分位报得比最优高 = 更保守（怕少发）；比最优低 = 更激进（赌大风）
  if FBin >= FBestBin + 6 then Result := 'conservative'
  else if FBin <= FBestBin - 6 then Result := 'aggressive'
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

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaWindForm.Render;
var
  cv: TCanvas;
  i, t, d, x, y, x0, x1, y0, y1, base, top, lx: Integer;
  mn, mx, v, z, bid: Double;
  r: TRect;
  day: Integer;
  pts: array of TPoint;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 9;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 12; cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '风电申报 —— 报高了罚少发，报低了罚弃风');
  cv.Font.Size := 8; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 28, Format('装机 %.0f MW，96 点/天，偏差带 ±%.0f MW；少发 %.0f / 多发 %.0f 元·MWh；当前申报 %.0f%% 分位',
    [CAP, BAND * CAP, PEN_SHORT, PEN_LONG, BinQ(FBin) * 100]));

  // ---------------- 某一天的 24 小时曲线 ----------------
  day := FSelDay;
  if day < 0 then day := 3;
  cv.Font.Size := 9; cv.Font.Style := [fsBold];
  cv.TextOut(16, 46, Format('第 %d 天：预测 / 实际 / 申报 / ±%.0f MW 偏差带', [day + 1, BAND * CAP]));
  cv.Font.Size := 8; cv.Font.Style := [];

  x0 := 62; x1 := 616; y0 := 72; y1 := 268;
  cv.Pen.Color := $00E0E0E0;
  for i := 0 to 4 do
    begin
      y := y1 - Round(i / 4 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(28, y - 7, Format('%.0f', [CAP * i / 4]));
    end;
  cv.Font.Color := $00A0A0A0;
  for i := 0 to 6 do
    begin
      x := x0 + Round(i / 6 * (x1 - x0));
      cv.MoveTo(x, y1); cv.LineTo(x, y1 + 4);
      cv.TextOut(x - 12, y1 + 5, Format('%dh', [i * 4]));
    end;

  z := Quantile(BinQ(FBin));
  // 偏差带：以申报线为中心 ±5 MW 的浅色带（Polygon 一次填完，别再逐点黑客式补边）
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
  cv.Brush.Color := $00F3F8EC;
  cv.Pen.Color := $00E0EBD8;
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // 预测（灰虚线）
  cv.Pen.Color := $00909090; cv.Pen.Style := psDash;
  for t := 0 to NPT - 1 do
    begin
      x := x0 + Round(t / (NPT - 1) * (x1 - x0));
      y := y1 - Round(FPred[day, t] / CAP * (y1 - y0));
      if t = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Style := psSolid;

  // 申报（红）
  cv.Pen.Color := $003030C0; cv.Pen.Width := 2;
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

  // 实际（蓝色点）
  cv.Brush.Style := bsSolid;
  for t := 0 to NPT - 1 do
    begin
      x := x0 + Round(t / (NPT - 1) * (x1 - x0));
      y := y1 - Round(FAct[day, t] / CAP * (y1 - y0));
      cv.Brush.Color := $00A05020;
      cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
      // 越界的点用大空心圈标出来
      bid := FPred[day, t] + z * FErrSd[day, t];
      if Abs(bid - FAct[day, t]) > BAND * CAP then
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := $002020C0;
          cv.Ellipse(x - 5, y - 5, x + 5, y + 5);
          cv.Pen.Color := $00E0E0E0;
          cv.Brush.Style := bsSolid;
        end;
    end;
  cv.Brush.Style := bsClear;

  // 图例
  lx := x1 - 250;
  cv.Pen.Color := $00909090; cv.Pen.Style := psDash;
  cv.MoveTo(lx, 60); cv.LineTo(lx + 20, 60);
  cv.Pen.Style := psSolid;
  cv.Pen.Color := $003030C0; cv.Pen.Width := 2;
  cv.MoveTo(lx + 62, 60); cv.LineTo(lx + 82, 60);
  cv.Pen.Width := 1;
  cv.Brush.Color := $00A05020; cv.Ellipse(lx + 126, 57, lx + 132, 63);
  cv.Brush.Color := $00FBF6EA; cv.FillRect(Rect(lx + 172, 55, lx + 186, 65));
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00606060;
  cv.TextOut(lx + 22, 53, '预测');
  cv.TextOut(lx + 84, 53, '申报');
  cv.TextOut(lx + 136, 53, '实际');
  cv.TextOut(lx + 190, 53, '偏差带');

  // ---------------- 分位 → 日考核费用 ----------------
  cv.Font.Size := 9; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 296, '申报分位 → 日考核费用（7 天 × 96 点），U 形底就是该报的那一档');
  cv.Font.Size := 8; cv.Font.Style := [];

  top := 320; base := 424;
  mn := FCost[0]; mx := FCost[0];
  for i := 1 to NBIN - 1 do
    begin
      if FCost[i] < mn then mn := FCost[i];
      if FCost[i] > mx then mx := FCost[i];
    end;
  if mx - mn < 0.5 then mx := mn + 0.5;
  mn := mn - (mx - mn) * 0.10;
  mx := mx + (mx - mn) * 0.10;

  cv.Pen.Color := $00E0E0E0;
  for i := 0 to 3 do
    begin
      y := base - Round(i / 3 * (base - top));
      cv.MoveTo(70, y); cv.LineTo(614, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(26, y - 7, Format('%.1f', [mn + (mx - mn) * i / 3]));
    end;
  cv.Font.Color := $00A0A0A0;
  for i := 0 to 4 do
    begin
      x := QPx(0.50 + i * 0.10);
      cv.MoveTo(x, base); cv.LineTo(x, base + 4);
      cv.TextOut(x - 12, base + 5, Format('%.0f%%', [(0.50 + i * 0.10) * 100]));
    end;
  cv.TextOut(600, base + 5, '%');

  cv.Pen.Color := $003030A0; cv.Pen.Width := 2;
  for i := 0 to NBIN - 1 do
    begin
      x := QPx(BinQ(i));
      y := base - Round((FCost[i] - mn) / (mx - mn) * (base - top));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // 最优点
  x := QPx(BinQ(FBestBin));
  y := base - Round((FCost[FBestBin] - mn) / (mx - mn) * (base - top));
  cv.Brush.Color := $0030A040;
  cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 4, y - 4, x + 5, y + 5);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $0030A040;
  cv.TextOut(x - 22, y - 24, Format('最优 %.0f%%', [BinQ(FBestBin) * 100]));

  // 当前位置
  x := QPx(BinQ(FBin));
  cv.Pen.Color := $003030C0; cv.Pen.Width := 2;
  cv.MoveTo(x, top); cv.LineTo(x, base);
  cv.Pen.Width := 1;
  cv.Font.Color := $003030C0;
  cv.TextOut(x - 24, base + 18, Format('当前 %.0f%%', [BinQ(FBin) * 100]));

  // ---------------- 结论 ----------------
  r := Rect(16, 452, 624, 556);
  cv.Brush.Color := $00F3F6F9;
  cv.FillRect(r);
  cv.Brush.Style := bsClear;
  FramePx(cv, r, $00CCD4DC, 1);
  cv.Font.Size := 11; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(26, 460, VerdictText);
  cv.Font.Size := 8; cv.Font.Style := [];
  cv.Font.Color := $00484848;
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
  if FDayCost > FBestCost * 1.6 + 0.5 then lblV1.Font.Color := $002020C0
  else lblV1.Font.Color := $00407A3C;
end;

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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaWindForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaWindForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 312) or (Y > 446) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaWindForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := QFromPx(X);
  if i = FBin then Exit;
  ApplyBin(i);
  Render; UpdateKpi;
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
  i := Round((0.95 - PBIN) / 0.01);
  ApplyBin(i); Render; UpdateKpi;
  lblAdvice.Caption := '（分位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 保守 95%% → 日考核 %.1f 千元（%.1f 千元 vs 最优）',
    [FDayCost, FDayCost - FBestCost]));
  SaveStatsCsv;
end;

procedure TLayaWindForm.btnBalClick(Sender: TObject);
begin
  ApplyBin(FBestBin); Render; UpdateKpi;
  lblAdvice.Caption := '（分位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 最优 %.0f%% → 日考核 %.1f 千元',
    [BinQ(FBin) * 100, FDayCost]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak +
      Format('一致 → 但当前 %.0f%% 在最优 %.0f%% 的%s侧，往 %.0f%% 收，别继续单向走。',
        [BinQ(FBin) * 100, BinQ(FBestBin) * 100,
         IfThen(FBin > FBestBin, '上', '下'), BinQ(FBestBin) * 100])
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以 U 形曲线底为准（钱是算出来的）。';
end;

procedure TLayaWindForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 92;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '风电申报 · 分位数与偏差考核';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1006; AutoSize := False;
      Caption := '用途：风电每天按 15 分钟申报出力。报高了少发罚 150、报低了弃风罚 300，' +
        '所以该报的不是预测均值，而是偏保守的分位数——偏多少，这台用 7 天 96 点样本把 U 形曲线画出来。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1006; AutoSize := False;
      Caption := '操作：① 拖下方 U 形曲线改分位（申报线跟着走、出带点被圈出）→ ②【保守 95%】看多缴 → ③【回到最优】→ ④ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 724; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '24 小时预测/实际/申报 / 分位-考核 U 形曲线';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := BoardMouseDown;
      OnMouseMove := BoardMouseMove;
      OnMouseUp := BoardMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '日考核费用'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $00407A3C; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 170; Top := 8; Caption := '带内点数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 170; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '当前分位'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $003030C0; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 170; Top := 74; Caption := '最优分位'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 170; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $0030A040; end;

  btnSafe := TButton.Create(Self);
  with btnSafe do begin Parent := pnlRight; Left := 16; Top := 140; Width := 132; Height := 28; Caption := '保守 95%'; OnClick := btnSafeClick; Font.Size := 9; end;
  btnBal := TButton.Create(Self);
  with btnBal do begin Parent := pnlRight; Left := 154; Top := 140; Width := 132; Height := 28; Caption := '回到最优'; OnClick := btnBalClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 174; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 174; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 212; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"更保守 / 维持 / 更激进"；钱由本机 7×96 点算）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 296; Width := 282; Height := 312; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '装机 50 MW，申报 = 预测 + z(分位)·σ；σ = 50×(3%+7.5%·p/50)，' +
        '出力越大误差越大（风电的脾气）。' + sLineBreak + sLineBreak +
        '考核：偏差超 ±5 MW 的部分，少发 150 元/MWh、弃风多发 300 元/MWh，' +
        '按 0.25 h 折算电量。' + sLineBreak + sLineBreak +
        '为什么最优在 62–67%：弃风罚是少发的两倍，临界分位被顶到 0.667，误差随出力放大会往回拽一点；' +
        '再叠上"高出力时误差更大"，最优点还会往保守再挪一点。' + sLineBreak + sLineBreak +
        '为什么不是 95%：报得太高，白天大风爬坡时实际追不上，' +
        '大段少发被罚，反而比报 70% 更贵——U 形右臂就是这么抬起来的。' + sLineBreak + sLineBreak +
        '提示：确定申报口径前，先看连续 7 天是否都落在同一档；' +
        '天气过程切换（如冷锋过境）要单独重算，别拿平均样本顶。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1006; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;
end;

procedure TLayaWindForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaWindForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaWindForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelDay := 3; FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '风电申报 · 分位数与偏差考核（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildSample;
  ScanBins;
  FBin := Round((0.95 - PBIN) / 0.01);
  ApplyBin(FBin);
  FLog.Write_('step       : sample+scan ok');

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

  LogLine(Format('start      : 申报 %.0f%%，日考核 %.1f 千元，带内 %.0f%%；最优 %.0f%% → %.1f 千元',
    [BinQ(FBin) * 100, FDayCost, FDayAcc * 100, BinQ(FBestBin) * 100, FBestCost]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaWindForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest   : 保守 95%% → 日考核 %.1f 千元，带内 %.0f%%', [FDayCost, FDayAcc * 100]));
        ApplyBin(FBestBin);
        LogLine(Format('selftest   : 最优 %.0f%% → 日考核 %.1f 千元，带内 %.0f%%',
          [BinQ(FBin) * 100, FDayCost, FDayAcc * 100]));
        ApplyBin(Round((0.95 - PBIN) / 0.01));
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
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

procedure TLayaWindForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaWindForm.FormDestroy(Sender: TObject);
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
