unit Laya_Fouling_Frm;
// ============================================================================
//  _225_Laya_Fouling - 换热器结垢：用四个温度反算污垢热阻，再外推到清洗日
//
//  Why this demo exists: 现场只有四支温度计和两块流量表，没有"结垢仪"。
//  K = Q /(A·LMTD) 反算出来，污垢热阻 Rf = 1/K - 1/K0 随时间呈渐近曲线，
//  拟合 Rf∞、τ 之后就能回答车间唯一关心的问题：哪天必须停机清洗。
//  把"今天"这条游标左右拖，样本变少/变多，拟合和外推日会跟着跳——这就是
//  预测性维护里最容易被忽略的一点：预测的置信度取决于你有多少历史。
//
//  Files next to the exe:
//      _225_Laya_Fouling_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest  自动跑一遍、截图、退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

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
  PW = 640; PH = 540;
  NDAY = 200;                  // 记录天数
  SX = 56; SY = 54; SW = 556; SH = 176;     // Rf 图
  CX = 56; CY = 286; CW = 556; CH = 132;    // 温度图
  RFMAX = 0.00065;             // Rf 轴上限 m2K/W
  RFLIM = 0.00036;             // 清洗阈值
  K0 = 1200.0;                 // 洁净总传热系数 W/m2K
  AREA = 24.0;                 // 换热面积 m2
  CP = 4.186;                  // kJ/kgK
  RHO = 990.0;                 // kg/m3
  THI = 92.0;                  // 热侧进口 °C（工艺回水，稳定）
  TCI = 28.0;                  // 冷侧进口 °C（循环水塔）
  MHOT = 12.0;                 // 热侧流量 m3/h
  MCOLD = 18.0;                // 冷侧流量 m3/h

type
  TLayaFoulingForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnFitClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FDay: array[0..NDAY] of Double;        // 第几天
    FRfMeas: array[0..NDAY] of Double;     // 实测污垢热阻
    FKMeas: array[0..NDAY] of Double;
    FThi, FTho, FTci, FTco, FQ: array[0..NDAY] of Double;
    FToday: Integer;                       // 游标：只用到第几天
    FRfInf, FTau, FOff: Double;            // 拟合参数
    FRfNow, FPredDay: Double;
    FDragCursor: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnConnect, btnFit, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure MakeHistory;
    procedure FitCurve;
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
    function  FX(const d: Double): Integer;
    function  FY(const v: Double): Integer;
    function  TXP(const d: Double): Integer;
    function  TYv(const t: Double): Integer;
    function  LocalKey: string;
    function  VerdictText: string;
  end;

var
  LayaFoulingForm: TLayaFoulingForm;

implementation

{$R *.dfm}

function LMTDOf(const Thi, Tho, Tci, Tco: Double): Double;  forward;

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;

var
  GRand: Cardinal = 771211;

function NextRand: Double;
begin
  GRand := GRand * 1103515245 + 12345;
  Result := ((GRand shr 8) and $FFFFFF) / $1000000;
end;

function Gauss: Double;   // 近似正态
begin
  Result := (NextRand + NextRand + NextRand + NextRand - 2) * 0.8660;
end;

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ------------------------------------------------------------ 造历史数据 --- }

// 反算：给定 Rf 与热侧出口温度，算冷侧出口、Q、LMTD、K
// 反算：给定污垢热阻与热侧进口温度，二分求热侧出口 → 冷侧出口 → Q → LMTD → K
function KOfGuess(const candTho, thi: Double): Double;
var
  qq, d1, d2, l: Double;
begin
  qq := MHOT / 3600 * RHO * CP * (thi - candTho);            // kW
  d1 := thi - (TCI + qq / (MCOLD / 3600 * RHO * CP));
  d2 := candTho - TCI;
  if (d1 <= 0.05) or (d2 <= 0.05) then Exit(0);
  if Abs(d1 - d2) < 0.01 then l := d1 else l := (d1 - d2) / Ln(d1 / d2);
  if l <= 0 then Exit(0);
  Result := qq * 1000 / (AREA * l);
end;

procedure SolveSide(const Rf, thi: Double; out Tho, Tco, Qkw, K, Lmtd: Double);
var
  it: Integer;
  lo, hi, mid, q, d1, d2, lm, kTarget: Double;
begin
  kTarget := 1 / (1 / K0 + Rf);
  lo := TCI + 2; hi := thi - 2;
  for it := 1 to 50 do
    begin
      mid := (lo + hi) / 2;
      if KOfGuess(mid, thi) > kTarget then lo := mid else hi := mid;
    end;
  Tho := (lo + hi) / 2;
  q := MHOT / 3600 * RHO * CP * (thi - Tho);
  Tco := TCI + q / (MCOLD / 3600 * RHO * CP);
  d1 := thi - Tco;
  d2 := Tho - TCI;
  if Abs(d1 - d2) < 0.001 then lm := d1 else lm := (d1 - d2) / Ln(d1 / d2);
  Lmtd := lm;
  Qkw := q;
  K := q * 1000 / (AREA * lm);
end;

procedure TLayaFoulingForm.MakeHistory;
var
  i: Integer;
  rf, k, q, lm, tho, tco, thiD: Double;
begin
  for i := 0 to NDAY do
    begin
      FDay[i] := i;
      // 真实工况：渐近结垢 Rf∞=0.5×10⁻³、时间常数 115 天；热侧进口随生产负荷 ±4 °C 波动
      rf := 0.00050 * (1 - Exp(-i / 115.0)) + 0.000012;
      thiD := THI + 3.6 * Sin(2 * Pi * i / 37) + 1.2 * Sin(2 * Pi * i / 9);
      SolveSide(rf, thiD, tho, tco, q, k, lm);
      FThi[i] := thiD + 0.06 * Gauss;
      FTho[i] := tho + 0.08 * Gauss;
      FTci[i] := TCI + 0.08 * Gauss;
      FTco[i] := tco + 0.08 * Gauss;
      FQ[i] := q * (1 + 0.008 * Gauss);
      // 现场做法：只用四个温度 + 流量，按逆流对数平均温差反算 K
      k := FQ[i] * 1000 / (AREA * LMTDOf(FThi[i], FTho[i], FTci[i], FTco[i]));
      FKMeas[i] := k;
      FRfMeas[i] := Max(0, 1 / k - 1 / K0);
    end;
end;
procedure TLayaFoulingForm.FitCurve;
var
  d: Integer;
  n, i, bestTau: Integer;
  tau, b, b2, by, bb, rfInf, off, sse, bestSse: Double;
begin
  n := FToday + 1;
  bestSse := 1E30; bestTau := 90; FRfInf := 0.0004; FOff := 0;
  tau := 8;
  while tau <= 260 do
    begin
      // 对固定 τ，Rf = off + a·(1-exp(-t/τ)) 是线性最小二乘
      b := 0; bb := 0; by := 0;
      for i := 0 to n - 1 do
        begin
          b := 1 - Exp(-FDay[i] / tau);
          bb := bb + b * b;
          by := by + b * FRfMeas[i];
        end;
      if bb > 1E-12 then
        begin
          rfInf := by / bb;
          sse := 0;
          for i := 0 to n - 1 do
            begin
              b := 1 - Exp(-FDay[i] / tau);
              sse := sse + Sqr(FRfMeas[i] - rfInf * b);
            end;
          if sse < bestSse then
            begin
              bestSse := sse; bestTau := Round(tau); FRfInf := rfInf; FOff := 0;
            end;
        end;
      tau := tau * 1.12;
    end;
  FTau := bestTau;
  if FRfInf <= 0 then FRfInf := 1E-6;
  // 解 Rf(t)=RFLIM：t = -τ·ln(1 - RFLIM/Rf∞)
  if FRfInf > RFLIM then
    FPredDay := -FTau * Ln(1 - RFLIM / FRfInf)
  else
    FPredDay := 9999;
  FRfNow := FRfMeas[FToday];     // 当前值用实测，拟合只负责外推
end;

function LMTDOf(const Thi, Tho, Tci, Tco: Double): Double;
var
  d1, d2: Double;
begin
  d1 := Thi - Tco;
  d2 := Tho - Tci;
  if (d1 <= 0.05) or (d2 <= 0.05) then Exit(1);
  if Abs(d1 - d2) < 0.02 then Exit((d1 + d2) / 2);
  Result := (d1 - d2) / Ln(d1 / d2);
end;

function TLayaFoulingForm.LocalKey: string;
var
  left: Double;
begin
  left := FPredDay - FToday;
  if FRfNow >= RFLIM then Result := 'clean_now'
  else if left <= 14 then Result := 'plan'
  else Result := 'watch';
end;

function TLayaFoulingForm.VerdictText: string;
var
  left: Double;
begin
  left := FPredDay - FToday;
  if FRfNow >= RFLIM then
    Result := Format('Rf 已 %.4f 超过阈值 %.4f，K 掉到 %.0f → 现在就得清洗', [FRfNow * 1000, RFLIM * 1000, FKMeas[FToday]])
  else if left <= 14 then
    Result := Format('还剩 %.0f 天到阈值（第 %.0f 天），提前备药停机 → 排进本月检修窗口', [left, FPredDay])
  else
    Result := Format('还剩 %.0f 天，K 仍有 %.0f → 继续观察，两周后再看', [left, FKMeas[FToday]]);
end;

{ ------------------------------------------------------------------ 画 --- }

function TLayaFoulingForm.FX(const d: Double): Integer;
begin
  Result := SX + Round(d / NDAY * SW);
end;

function TLayaFoulingForm.FY(const v: Double): Integer;
begin
  Result := SY + SH - Round(v / RFMAX * SH);
end;

function TLayaFoulingForm.TXP(const d: Double): Integer;
begin
  Result := CX + Round((d - (FToday - 60)) / 60 * CW);
end;

function TLayaFoulingForm.TYv(const t: Double): Integer;
begin
  Result := CY + CH - Round((t - 20) / 80 * CH);
end;

procedure TLayaFoulingForm.Render;
var
  i, x, y, y2: Integer;
  v, t, b: Double;
  prevX, prevY: Integer;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '污垢热阻 Rf (×10⁻³ m²·K/W) 与预测清洗日 —— 拖动竖线改“今天”');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 26, Format('A=%.0f m²，洁净 K0=%.0f W/m²K，热侧 %.0f m³/h @ %.0f °C，冷侧 %.0f m³/h @ %.0f °C；Rf 由四个温度和流量反算',
        [AREA, K0, MHOT, THI, MCOLD, TCI]));

      FramePx5(FChart.Canvas, Rect(SX, SY, SX + SW, SY + SH), $0090949A, 1);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      for i := 0 to 8 do
        begin
          x := SX + Round(i / 8 * SW);
          Pen.Color := CL_GRID;
          MoveTo(x, SY + 1); LineTo(x, SY + SH - 1);
          TextOut(x - 8, SY + SH + 3, Format('%d', [Round(i * NDAY / 8)]));
        end;
      TextOut(SX + SW - 26, SY + SH + 16, '天');
      for i := 0 to 6 do
        begin
          y := FY(i * RFMAX / 6);
          Pen.Color := CL_GRID;
          MoveTo(SX + 1, y); LineTo(SX + SW - 1, y);
          Brush.Color := clWhite;
          TextOut(SX - 46, y - 6, Format('%.2f', [i * RFMAX / 6 * 1000]));
        end;


      // 阈值带
      y := FY(RFLIM);
      Pen.Color := CL_BAD; Pen.Width := 2;
      MoveTo(SX + 1, y); LineTo(SX + SW - 1, y);
      Pen.Width := 1;
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_BAD;
      TextOut(SX + SW - 150, y - 14, Format('清洗阈值 %.2f', [RFLIM * 1000]));

      // 实测点
      Brush.Color := $00606060;
      for i := 0 to FToday do
        begin
          x := FX(FDay[i]);
          y := FY(FRfMeas[i]);
          FillRect(Rect(x - 1, y - 1, x + 1, y + 1));
        end;

      // 拟合曲线（今天以前实线）
      Pen.Color := $00805040; Pen.Width := 2;
      prevX := -1;
      for i := 0 to 300 do
        begin
          v := i / 300 * FToday;
          x := FX(v);
          y := FY(FRfInf * (1 - Exp(-v / FTau)));
          if prevX >= 0 then begin MoveTo(prevX, prevY); LineTo(x, y); end;
          prevX := x; prevY := y;
        end;
      // 外推（虚线，到 200 天或提前撞阈值）
      Pen.Style := psDot;
      Pen.Color := $00805040;
      for i := 0 to 300 do
        begin
          v := FToday + i / 300 * (NDAY - FToday);
          x := FX(v);
          y := FY(Min(RFMAX, FRfInf * (1 - Exp(-v / FTau))));
          if i > 0 then begin MoveTo(prevX, prevY); LineTo(x, y); end;
          prevX := x; prevY := y;
        end;
      Pen.Style := psSolid;

      // 预测清洗日
      if (FPredDay < NDAY) and (FPredDay > FToday) then
        begin
          Pen.Color := CL_BAD; Pen.Style := psDash;
          MoveTo(FX(FPredDay), SY + 1); LineTo(FX(FPredDay), SY + SH - 1);
          Pen.Style := psSolid;
          Brush.Color := clWhite; Font.Size := 8; Font.Style := [fsBold]; Font.Color := CL_BAD;
          TextOut(FX(FPredDay) - 40, SY + 8, Format('第 %.0f 天', [FPredDay]));
          Font.Style := [];
          TextOut(FX(FPredDay) - 34, SY + 22, Format('再过 %.0f 天', [FPredDay - FToday]));
        end;

      // 今天游标
      Pen.Color := $0030A030; Pen.Width := 2;
      MoveTo(FX(FToday), SY + 1); LineTo(FX(FToday), SY + SH - 1);
      Pen.Width := 1;
      Brush.Color := $0030A030;
      Ellipse(FX(FToday) - 5, SY + 2, FX(FToday) + 5, SY + 12);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := $0030A030;
      TextOut(FX(FToday) + 6, SY + SH - 16, Format('今天 D%d', [FToday]));

      // 温度图
      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, CY - 22, '近期四个温度（°C）—— 热侧进出温差在收窄，就是 K 在掉');
      FramePx5(FChart.Canvas, Rect(CX, CY, CX + CW, CY + CH), $0090949A, 1);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      for i := 0 to 6 do
        begin
          y := TYv(20 + i * 80 / 6);
          Pen.Color := CL_GRID;
          MoveTo(CX + 1, y); LineTo(CX + CW - 1, y);
          Brush.Color := clWhite;
          TextOut(CX - 26, y - 6, Format('%d', [Round(20 + i * 80 / 6)]));
        end;

      // 四条曲线
      if FToday > 2 then
        begin
          // 热进
          Pen.Color := $002020C0;
          for i := 0 to 60 do
            begin
              v := FToday - 60 + i;
              if v < 0 then Continue;
              x := TXP(v); y := TYv(FThi[Round(v)]);
              if i = 0 then MoveTo(x, y) else LineTo(x, y);
            end;
          Pen.Color := $004080C0;
          for i := 0 to 60 do
            begin
              v := FToday - 60 + i;
              if v < 0 then Continue;
              x := TXP(v); y := TYv(FTho[Round(v)]);
              if i = 0 then MoveTo(x, y) else LineTo(x, y);
            end;
          Pen.Color := $00C06020;
          for i := 0 to 60 do
            begin
              v := FToday - 60 + i;
              if v < 0 then Continue;
              x := TXP(v); y := TYv(FTci[Round(v)]);
              if i = 0 then MoveTo(x, y) else LineTo(x, y);
            end;
          Pen.Color := $0040A040;
          for i := 0 to 60 do
            begin
              v := FToday - 60 + i;
              if v < 0 then Continue;
              x := TXP(v); y := TYv(FTco[Round(v)]);
              if i = 0 then MoveTo(x, y) else LineTo(x, y);
            end;
        end;
      Font.Size := 8;
      Font.Color := $002020C0; TextOut(CX + 6, CY + 4, '热进');
      Font.Color := $004080C0; TextOut(CX + 46, CY + 4, '热出');
      Font.Color := $00C06020; TextOut(CX + 86, CY + 4, '冷进');
      Font.Color := $0040A040; TextOut(CX + 126, CY + 4, '冷出');

      // 底部一行读数
      FramePx5(FChart.Canvas, Rect(12, 442, PW - 12, 526), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_INK;
      TextOut(22, 450, Format('第 %d 天实测：热 %.1f→%.1f °C，冷 %.1f→%.1f °C，热流量 %.1f m³/h，Q=%.0f kW，K=%.0f W/m²K，Rf=%.3f×10⁻³',
        [FToday, FThi[FToday], FTho[FToday], FTci[FToday], FTco[FToday], MHOT, FQ[FToday], FKMeas[FToday], FRfMeas[FToday] * 1000]));
      Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(22, 472, Format('拟合：Rf∞=%.3f×10⁻³，τ=%.0f 天（%d 个样本，网格搜索 τ + 线性最小二乘）',
        [FRfInf * 1000, FTau, FToday + 1]));
      TextOut(22, 492, Format('外推：Rf(t)=Rf∞(1−e^(−t/τ))，令 Rf=%.2f×10⁻³ 解得 t=%.0f 天 → 距今 %.0f 天',
        [RFLIM * 1000, FPredDay, FPredDay - FToday]));
      TextOut(22, 510, '注意：游标拖到 60 天以内时，τ 还没被数据约束住，预测日会明显跳动——历史越短，外推越不可信。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaFoulingForm.UpdateKpi;
var
  left: Double;
begin
  left := FPredDay - FToday;
  lblV1.Caption := Format('%.0f W/m²K', [FKMeas[FToday]]);
  lblV2.Caption := Format('%.3f ×10⁻³', [FRfNow * 1000]);
  if FRfNow >= RFLIM then lblV2.Font.Color := CL_BAD else lblV2.Font.Color := CL_INK;
  lblV3.Caption := Format('第 %.0f 天（剩 %.0f 天）', [FPredDay, left]);
  lblV4.Caption := Format('Rf∞ %.3f / τ %.0f 天', [FRfInf * 1000, FTau]);
  lblV5.Caption := VerdictText;
  if LocalKey = 'watch' then lblV5.Font.Color := CL_GOOD
  else if LocalKey = 'plan' then lblV5.Font.Color := CL_ACC
  else lblV5.Font.Color := CL_BAD;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaFoulingForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y >= SY) and (Y <= SY + SH) then FDragCursor := True;
end;

procedure TLayaFoulingForm.ChartMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  d: Integer;
begin
  if (Y >= SY) and (Y <= SY + SH) then imgBoard.Cursor := crSizeWE
  else imgBoard.Cursor := crHandPoint;
  if not FDragCursor then Exit;
  d := Round((X - SX) / SW * NDAY);
  if d < 20 then d := 20;
  if d > NDAY then d := NDAY;
  if d = FToday then Exit;
  FToday := d;
  FitCurve;
  Render; UpdateKpi;
end;

procedure TLayaFoulingForm.ChartMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragCursor then Exit;
  FDragCursor := False;
  LogLine(Format('cursor     : 今天 = 第 %d 天 → Rf %.3f×10⁻³，τ %.0f，预测第 %.0f 天（剩 %.0f 天）→ %s',
    [FToday, FRfNow * 1000, FTau, FPredDay, FPredDay - FToday, LocalKey]));
end;

procedure TLayaFoulingForm.btnFitClick(Sender: TObject);
begin
  FitCurve; Render; UpdateKpi;
  lblAdvice.Caption := '已用前 ' + IntToStr(FToday + 1) + ' 个样本重拟合。';
  LogLine(Format('refit      : n=%d → Rf∞ %.3f×10⁻³ / τ %.0f 天 / 预测 %.0f 天',
    [FToday + 1, FRfInf * 1000, FTau, FPredDay]));
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaFoulingForm.AttachService;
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

procedure TLayaFoulingForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaFoulingForm.AttachDone;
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
      lblService.Caption := '服务：连接失败';
      LogLine('attach fail: 服务未就绪');
    end;
end;

procedure TLayaFoulingForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaFoulingForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;
  state := Format(
    'Shell and tube heat exchanger fouling forecast. Area %.0f square metres, clean overall coefficient %.0f. ' +
    'Today is day %d. Current coefficient %.0f, fouling resistance %.5f square metre kelvin per watt. ' +
    'Fitted asymptote %.5f, time constant %.0f days. Predicted threshold crossing day %.0f, remaining %.0f days. ' +
    'Question: clean now, schedule cleaning in the next maintenance window, or keep watching?',
    [AREA, K0, FToday, FKMeas[FToday], FRfNow, FRfInf, FTau, FPredDay, FPredDay - FToday]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the cleaning window.');
  LayaChoiceOption(FQuestions.O['disposition'], 'clean_now', 'Stop and clean now');
  LayaChoiceOption(FQuestions.O['disposition'], 'plan', 'Schedule cleaning in this maintenance window');
  LayaChoiceOption(FQuestions.O['disposition'], 'watch', 'Keep watching, review later');

  LogLine(Format('advice     : local=%s（剩 %.0f 天）', [LocalKey, FPredDay - FToday]));
  lblAdvice.Caption := '（laya 正在看结垢曲线…）';
  TLayaBusy.Show(Self, '正在判清洗窗口…', '模型看 Rf 与剩余天数');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaFoulingForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaFoulingForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('disposition');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
        end;
    end;
  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以 Rf 与阈值的关系为准，模型只在读你给的数。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaFoulingForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('today_day|%d', [FToday]));
    sl.Add(Format('samples|%d', [FToday + 1]));
    sl.Add(Format('k_now|%.1f', [FKMeas[FToday]]));
    sl.Add(Format('rf_now_milli|%.3f', [FRfNow * 1000]));
    sl.Add(Format('rf_limit_milli|%.3f', [RFLIM * 1000]));
    sl.Add(Format('rf_inf_milli|%.3f', [FRfInf * 1000]));
    sl.Add(Format('tau_days|%.0f', [FTau]));
    sl.Add(Format('pred_day|%.0f', [FPredDay]));
    sl.Add(Format('days_left|%.0f', [FPredDay - FToday]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaFoulingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaFoulingForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        Render; UpdateKpi;
        LogLine(Format('selftest   : 第 %d 天 K=%.0f Rf=%.3f×10⁻³ → Rf∞ %.3f / τ %.0f / 预测第 %.0f 天（剩 %.0f）%s',
          [FToday, FKMeas[FToday], FRfNow * 1000, FRfInf * 1000, FTau, FPredDay, FPredDay - FToday, LocalKey]));
        Update; Application.ProcessMessages; Sleep(120); Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        SaveStatsCsv;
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaFoulingForm.BuildUi;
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
      Caption := '换热器结垢 · 从四个温度反算清洗日';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1010; Height := 20; AutoSize := False;
      Caption := '用途：车间没有结垢仪，只有四支温度计和流量表。K=Q/(A·LMTD) 反算污垢热阻，拟合渐近曲线后回答"哪天必须停机清洗"。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1010; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在 Rf 图上左右拖绿色"今天"竖线 → ② Rf∞/τ/预测日实时重拟合 → ③ 看下面四个温度的温差在收窄 → ④ 让 laya 定清洗窗口';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1020; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1010; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 2; Width := 650; Height := 18; AutoSize := False;
      Caption := 'Rf 趋势与四温度'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crSizeWE;
      OnMouseDown := ChartMouseDown;
      OnMouseMove := ChartMouseMove;
      OnMouseUp := ChartMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '当前总传热系数 K'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '当前污垢热阻 Rf'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '预测到达清洗阈值'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 130; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_ACC; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 162; Caption := '拟合参数'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 180; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 214; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 232; Width := 282; Height := 60; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnFit := TButton.Create(Self);
  with btnFit do
    begin
      Parent := pnlRight; Left := 16; Top := 302; Width := 132; Height := 28;
      Caption := '重新拟合'; OnClick := btnFitClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 154; Top := 302; Width := 132; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 338; Width := 270; Height := 28;
      Caption := '让 laya 定清洗窗口'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 374; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，阈值关系由本机算）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 464; Width := 282; Height := 138; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：A=24 m²，洁净 K0=1200 W/m²K，热侧 12 m³/h @ 92 °C、冷侧 18 m³/h @ 28 °C，逆流。' +
        'K=Q/(A·LMTD)，Rf=1/K−1/K0，Rf(t)=Rf∞(1−e^(−t/τ))。' +
        '拟合：τ 在 8–260 天按 1.12 倍网格扫描，每个 τ 用线性最小二乘解 Rf∞；' +
        '预测日由 Rf(RFLIM) 反解。阈值 0.36×10⁻³ m²K/W 对应 K≈840。' +
        '读数是四支温度计 ±0.15 °C 噪声，所以 Rf 点本身是抖的。';
    end;
end;

procedure TLayaFoulingForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaFoulingForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaFoulingForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FDragCursor := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '换热器结垢 · 反算清洗日（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  FToday := 132;
  MakeHistory;
  FitCurve;

  BuildUi;
  Render; UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));
  FLog.Write_(Format('history    : %d 天，四温度 + 热流量反算 K', [NDAY + 1]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : 第 %d 天 K=%.0f Rf=%.3f×10⁻³ → Rf∞ %.3f / τ %.0f 天 / 预测第 %.0f 天（剩 %.0f）%s',
    [FToday, FKMeas[FToday], FRfNow * 1000, FRfInf * 1000, FTau, FPredDay, FPredDay - FToday, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFoulingForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaFoulingForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
