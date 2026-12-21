unit FanChart;
// ============================================================================
//  _294_Laya_FanChart - 按最可能值报工期，八成要延期
//
//  痛点：EPC 总包投标，工期按 14 道工序的"最可能值"加出来是 148 天，就照这个报。
//  可每道工序都有乐观和悲观两头，14 道叠起来，实际总工期的分布根本不集中在
//  148 上 —— 蒙特卡洛跑一万次，中位数 163 天，P80 已经 171 天。按 148 报，
//  按期交付的概率只有个位数。
//
//  视觉：扇形图（fan chart）—— 横轴工期、纵轴按期概率，把一万次模拟的
//  累积分布画成一条曲线，曲线下按概率带分三层颜色；底部是同一批模拟的
//  直方图。三条竖线是三档承诺工期，竖线与曲线的交点就是"承诺就得起"的概率。
//
//  判据：按期概率 ≥ 80% 且 承诺工期 ≤ 172 天（再长就丢标）。
//  ① 按最可能值报 148 天 → 概率 3%；② 拍脑袋加 20% 到 178 天 → 概率 97%
//  但已经超了 172；③ 按 P80 报 171 天 → 概率 80%，正好卡住。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.Generics.Collections,
  System.Generics.Defaults,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  NPLAN = 3;
  NTASK = 14;
  NSIM = 10000;
  NBIN = 36;

  TMIN = 130;      // 横轴下限（天）
  TMAX = 220;      // 横轴上限
  X0 = 56;         // 图表左
  X1 = 424;        // 图表右
  Y0 = 66;         // 图表上（概率 100%）
  Y1 = 340;        // 图表下（概率 0）
  HB0 = 352;       // 直方图顶
  HB1 = 414;       // 直方图底

  PROB_CAP = 0.80;
  DAY_CAP  = 176;

  TASK_NAME: array[0..NTASK-1] of string =
    ('设计冻结', '桩基', '承台', '钢结构', '管道预制', '设备到货', '设备安装',
     '电气', '仪表', '保温', '试压', '单机调试', '联动试车', '性能考核');

type
  TLayaFanChartForm = class(TForm)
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
    FWalk, FWalkT: Cardinal;
    FChart: TBitmap;

    FA, FM, FB: array[0..NTASK-1] of Double;   // 乐观 / 最可能 / 悲观
    FSumM: Double;                             // 最可能值之和（点估计）
    FSim: array[0..NSIM-1] of Double;          // 模拟总工期
    FHist: array[0..NBIN-1] of Integer;
    FMaxHist: Integer;
    FMean, FSd, FP50, FP80, FP90, FP95: Double;
    FPlanDay: array[0..NPLAN-1] of Integer;
    FPlanProb: array[0..NPLAN-1] of Double;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    function CdfOf(d: Double): Double;
    procedure BuildModel;
    procedure Simulate;
    procedure ComputePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawFan(const cv: TCanvas);
    procedure DrawHist(const cv: TCanvas);
    procedure DrawCards(const cv: TCanvas);
    procedure DrawFooter(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure TimerTick(Sender: TObject);
    procedure LogLine(const S: string);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
  end;

var
  LayaFanChartForm: TLayaFanChartForm;

{$R *.dfm}

implementation

function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

function TriSample(a, m, b: Double; var s: Cardinal): Double;
var
  u, fc: Double;
begin
  u := LNext(s);
  fc := (m - a) / (b - a);
  if u < fc then
    Result := a + Sqrt(u * (b - a) * (m - a))
  else
    Result := b - Sqrt((1 - u) * (b - a) * (b - m));
end;

function DayToX(d: Double): Integer;
begin
  Result := X0 + Round((d - TMIN) / (TMAX - TMIN) * (X1 - X0));
end;

function ProbToY(p: Double): Integer;
begin
  Result := Y1 - Round(p * (Y1 - Y0));
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 按最可能值加总';
    1: Result := '② 拍脑袋加 20% 缓冲';
  else
    Result := '③ 按 P80 分位报';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '点估计';
    1: Result := '加 20%';
  else
    Result := 'P80 报法';
  end;
end;

{ TLayaFanChartForm }

function TLayaFanChartForm.CdfOf(d: Double): Double;
var
  lo, hi, mid: Integer;
begin
  if d <= FSim[0] then
    begin
      Result := 0;
      Exit;
    end;
  if d >= FSim[NSIM-1] then
    begin
      Result := 1;
      Exit;
    end;
  lo := 0; hi := NSIM - 1;
  while lo < hi - 1 do
    begin
      mid := (lo + hi) div 2;
      if FSim[mid] <= d then lo := mid
      else hi := mid;
    end;
  Result := (lo + 1) / NSIM;
end;

procedure TLayaFanChartForm.BuildModel;
begin
  // 设计冻结
  FA[0] := 7;  FM[0] := 21; FB[0] := 39;
  // 桩基
  FA[1] := 5;  FM[1] := 14; FB[1] := 26;
  // 承台
  FA[2] := 3;  FM[2] := 9;  FB[2] := 17;
  // 钢结构
  FA[3] := 5;  FM[3] := 14; FB[3] := 26;
  // 管道预制
  FA[4] := 6;  FM[4] := 16; FB[4] := 30;
  // 设备到货
  FA[5] := 8;  FM[5] := 22; FB[5] := 41;
  // 设备安装
  FA[6] := 4;  FM[6] := 11; FB[6] := 20;
  // 电气
  FA[7] := 3;  FM[7] := 9;  FB[7] := 17;
  // 仪表
  FA[8] := 2;  FM[8] := 7;  FB[8] := 13;
  // 保温
  FA[9] := 2;  FM[9] := 6;  FB[9] := 11;
  // 试压
  FA[10] := 1; FM[10] := 4; FB[10] := 7;
  // 单机调试
  FA[11] := 2; FM[11] := 5; FB[11] := 9;
  // 联动试车
  FA[12] := 2; FM[12] := 7; FB[12] := 13;
  // 性能考核
  FA[13] := 1; FM[13] := 4; FB[13] := 7;

  FSumM := 0;
  FSumM := FM[0] + FM[1] + FM[2] + FM[3] + FM[4] + FM[5] + FM[6] +
           FM[7] + FM[8] + FM[9] + FM[10] + FM[11] + FM[12] + FM[13];
end;

procedure TLayaFanChartForm.Simulate;
var
  i, k, b: Integer;
  s: Cardinal;
  t, sum, t2, lo, hi: Double;
begin
  s := 20261212;

  for i := 0 to NSIM - 1 do
    begin
      t := 0;
      for k := 0 to NTASK - 1 do
        t := t + TriSample(FA[k], FM[k], FB[k], s);
      FSim[i] := t;
    end;

  TArray.Sort<Double>(FSim);

  sum := 0; t2 := 0;
  for i := 0 to NSIM - 1 do
    begin
      sum := sum + FSim[i];
      t2 := t2 + Sqr(FSim[i]);
    end;
  FMean := sum / NSIM;
  FSd := Sqrt(t2 / NSIM - Sqr(FMean));

  FP50 := FSim[Round(0.50 * (NSIM - 1))];
  FP80 := FSim[Round(0.80 * (NSIM - 1))];
  FP90 := FSim[Round(0.90 * (NSIM - 1))];
  FP95 := FSim[Round(0.95 * (NSIM - 1))];

  for b := 0 to NBIN - 1 do FHist[b] := 0;
  FMaxHist := 1;
  lo := TMIN; hi := TMAX;
  for i := 0 to NSIM - 1 do
    begin
      b := Trunc((FSim[i] - lo) / (hi - lo) * NBIN);
      if b < 0 then b := 0;
      if b >= NBIN then b := NBIN - 1;
      Inc(FHist[b]);
    end;
  for b := 0 to NBIN - 1 do
    if FHist[b] > FMaxHist then FMaxHist := FHist[b];
end;

procedure TLayaFanChartForm.ComputePlans;
var
  i: Integer;
begin
  // ① 点估计
  FPlanDay[0] := Round(FSumM);
  // ② 加 20% 缓冲
  FPlanDay[1] := Round(FSumM * 1.20);
  // ③ P80 分位
  FPlanDay[2] := Round(FP80);

  for i := 0 to NPLAN - 1 do
    FPlanProb[i] := CdfOf(FPlanDay[i]);
end;

procedure TLayaFanChartForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

procedure TLayaFanChartForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaFanChartForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 4, '14 道工序各自的三角分布，蒙特卡洛跑 10000 次：曲线 = 按期概率，竖线 = 三档承诺工期。');

  DrawFan(cv);
  DrawHist(cv);
  DrawCards(cv);
  DrawFooter(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaFanChartForm.DrawFan(const cv: TCanvas);
var
  x, k, y: Integer;
  p: Double;
begin
  // 网格
  cv.Pen.Color := RGB(232, 236, 242);
  cv.Pen.Width := 1;
  for k := 0 to 5 do
    begin
      y := ProbToY(k / 5);
      cv.MoveTo(X0, y);
      cv.LineTo(X1, y);
      cv.Font.Size := 7;
      cv.Font.Color := RGB(150, 154, 162);
      cv.TextOut(X0 - 30, y - 6, IntToStr(k * 20) + '%');
    end;
  for k := 0 to 6 do
    begin
      x := DayToX(TMIN + k * 15);
      cv.MoveTo(x, Y0);
      cv.LineTo(x, Y1);
      cv.Font.Size := 7;
      cv.Font.Color := RGB(150, 154, 162);
      cv.TextOut(x - 10, Y1 + 4, IntToStr(TMIN + k * 15));
    end;

  // 背景：P10..P90 淡蓝带
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(238, 245, 252);
  cv.FillRect(Rect(DayToX(FSim[Round(0.10 * (NSIM - 1))]), Y0,
    DayToX(FSim[Round(0.90 * (NSIM - 1))]), Y1));
  // 风险区：当前承诺工期往右，淡红（报得越短，这块越宽）
  cv.Brush.Color := RGB(252, 236, 234);
  cv.FillRect(Rect(DayToX(FPlanDay[FPlan]), Y0, X1, Y1));
  cv.Brush.Style := bsClear;

  // 带区标注
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 146, 178);
  cv.TextOut(DayToX(FSim[Round(0.10 * (NSIM - 1))]) + 2, Y0 + 6, 'P10–P90 八成区间');
  cv.Font.Color := RGB(196, 118, 108);
  cv.TextOut(DayToX(FPlanDay[FPlan]) + 8, Y0 + 20, '延期风险区');

  // 曲线
  cv.Pen.Color := RGB(56, 96, 158);
  cv.Pen.Width := 2;
  for x := X0 to X1 - 1 do
    begin
      p := CdfOf(TMIN + (x - X0) / (X1 - X0) * (TMAX - TMIN));
      cv.MoveTo(x, ProbToY(p));
      p := CdfOf(TMIN + (x + 1 - X0) / (X1 - X0) * (TMAX - TMIN));
      cv.LineTo(x + 1, ProbToY(p));
    end;
  cv.Pen.Width := 1;

  // 坐标框
  cv.Pen.Color := RGB(180, 186, 196);
  cv.Brush.Style := bsClear;
  cv.Rectangle(X0, Y0, X1, Y1);

  cv.Font.Size := 8;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(X0 - 44, Y0 - 16, '按期概率');
  cv.TextOut(X1 - 26, Y1 + 18, '工期 / 天');

  // 中位数线
  cv.Pen.Color := RGB(150, 156, 168);
  cv.MoveTo(DayToX(FP50), Y0);
  cv.LineTo(DayToX(FP50), Y1);
  cv.Font.Size := 7;
  cv.Font.Color := RGB(130, 134, 142);
  cv.TextOut(DayToX(FP50) - 16, Y0 + 2, 'P50 ' + IntToStr(Round(FP50)));

  // 三档承诺线
  for k := 0 to NPLAN - 1 do
    begin
      x := DayToX(FPlanDay[k]);
      if k = FPlan then
        begin
          cv.Pen.Color := RGB(198, 76, 68);
          cv.Pen.Width := 3;
        end
      else
        begin
          cv.Pen.Color := RGB(206, 168, 158);
          cv.Pen.Width := 1;
        end;
      cv.MoveTo(x, Y0);
      cv.LineTo(x, Y1);
      cv.Pen.Width := 1;

      // 交点圆
      y := ProbToY(FPlanProb[k]);
      cv.Brush.Style := bsSolid;
      if k = FPlan then cv.Brush.Color := RGB(198, 76, 68)
      else cv.Brush.Color := RGB(214, 180, 172);
      cv.Ellipse(x - 4, y - 4, x + 5, y + 5);
      cv.Brush.Style := bsClear;

      // 标注
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(150, 60, 54);
      cv.TextOut(x + 4, y - 16, IntToStr(FPlanDay[k]) + '天');
      cv.Font.Style := [];
      cv.Font.Color := RGB(170, 100, 94);
      cv.TextOut(x + 4, y - 6, Format('%.0f%%', [FPlanProb[k] * 100]));
    end;

  // 判据线（80%）
  cv.Pen.Color := RGB(96, 168, 126);
  cv.Pen.Width := 1;
  cv.MoveTo(X0, ProbToY(PROB_CAP));
  cv.LineTo(X1, ProbToY(PROB_CAP));
  cv.Font.Size := 7;
  cv.Font.Color := RGB(70, 140, 102);
  cv.TextOut(X0 + 4, ProbToY(PROB_CAP) - 14, '判据 80%');
end;

procedure TLayaFanChartForm.DrawHist(const cv: TCanvas);
var
  b, x, h: Integer;
  w: Integer;
begin
  cv.Brush.Style := bsSolid;
  w := (X1 - X0) div NBIN;
  for b := 0 to NBIN - 1 do
    begin
      h := Round(FHist[b] * (HB1 - HB0) / FMaxHist);
      if h < 1 then h := 1;
      x := X0 + b * w;
      // 超过第二档承诺的柱子用浅灰，其余用浅蓝
      if X0 + b * (X1 - X0) / NBIN > DayToX(FPlanDay[1]) then
        cv.Brush.Color := RGB(222, 226, 232)
      else
        cv.Brush.Color := RGB(168, 196, 228);
      cv.FillRect(Rect(x, HB1 - h, x + w - 1, HB1));
    end;
  cv.Brush.Style := bsClear;

  cv.Pen.Color := RGB(180, 186, 196);
  cv.MoveTo(X0, HB1);
  cv.LineTo(X1, HB1);

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(X0 - 46, HB1 - 10, '频次');
end;

procedure TLayaFanChartForm.DrawCards(const cv: TCanvas);
var
  m, cy, w: Integer;
  ok: Boolean;
begin
  cv.Brush.Style := bsSolid;
  for m := 0 to NPLAN - 1 do
    begin
      cy := 60 + m * 118;
      if m = FPlan then
        cv.Brush.Color := RGB(247, 250, 254)
      else
        cv.Brush.Color := RGB(250, 250, 251);
      cv.FillRect(Rect(436, cy, 630, cy + 108));

      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := RGB(78, 126, 186);
          cv.Pen.Width := 2;
          cv.RoundRect(436, cy, 630, cy + 108, 8, 8);
          cv.Pen.Width := 1;
        end;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(46, 50, 58);
      cv.TextOut(446, cy + 8, PlanName(m));
      cv.Font.Style := [];

      cv.Font.Size := 20;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(46, 50, 58);
      cv.TextOut(446, cy + 26, IntToStr(FPlanDay[m]));
      w := cv.TextWidth(IntToStr(FPlanDay[m]));
      cv.Font.Size := 8;
      cv.Font.Color := RGB(120, 124, 132);
      cv.TextOut(452 + w, cy + 40, '天承诺');

      ok := (FPlanProb[m] >= PROB_CAP) and (FPlanDay[m] <= DAY_CAP);

      cv.Font.Size := 11;
      cv.Font.Style := [fsBold];
      if FPlanProb[m] >= PROB_CAP then cv.Font.Color := RGB(44, 132, 92)
      else cv.Font.Color := RGB(190, 66, 58);
      cv.TextOut(556, cy + 30, Format('%.0f%%', [FPlanProb[m] * 100]));
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(150, 154, 162);
      cv.TextOut(556, cy + 48, '按期概率');

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(232, 235, 240);
      cv.FillRect(Rect(446, cy + 66, 620, cy + 74));
      w := Round(FPlanProb[m] * 174);
      if w > 174 then w := 174;
      if FPlanProb[m] >= PROB_CAP then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(206, 140, 132);
      cv.FillRect(Rect(446, cy + 66, 446 + w, cy + 74));
      cv.Brush.Style := bsClear;

      cv.Pen.Color := RGB(96, 100, 108);
      cv.MoveTo(446 + Round(PROB_CAP * 174), cy + 62);
      cv.LineTo(446 + Round(PROB_CAP * 174), cy + 78);

      cv.Font.Size := 8;
      if ok then
        begin
          cv.Font.Color := RGB(44, 132, 92);
          cv.TextOut(446, cy + 84, '判定：通过');
        end
      else
        begin
          cv.Font.Color := RGB(190, 66, 58);
          if FPlanProb[m] < PROB_CAP then
            cv.TextOut(446, cy + 84, '判定：八成要延期')
          else
            cv.TextOut(446, cy + 84, '判定：超 ' + IntToStr(DAY_CAP) + ' 天，丢标');
        end;
    end;
end;

procedure TLayaFanChartForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 424, PW - 10, 425));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 432, '为什么最可能值不能直接加：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, 448, Format('每道工序的"最可能"只是一个众数，十四道各自的尾巴叠起来，总工期就右偏了。点估计 %d 天只是分布的众数附近，',
    [Round(FSumM)]));
  cv.TextOut(10, 462, Format('不是它该落在的位置：模拟均值 %.0f 天、标准差 %.1f 天、P80 %.0f 天、P95 %.0f 天。',
    [FMean, FSd, FP80, FP95]));

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, 482, '读法：曲线是累积分布，取一点就是"承诺这么多天、能按期交付的概率"；淡蓝带是 P10–P90 的八成区间，淡红是当前承诺之后的延期风险区。');
  cv.TextOut(10, 496, '底部直方图是同一万次模拟的频次，浅蓝是 P80 以内，浅灰是 P80 以外（那部分就是延期风险）。');
  cv.TextOut(10, 510, '三档承诺线都画在同一张图上，所以"报多少天"和"八成交付"之间的取舍是看得见的，不是拍脑袋。');
end;

procedure TLayaFanChartForm.UpdateKpi;
begin
  lblV1.Caption := IntToStr(FPlanDay[FPlan]) + ' 天';
  lblV2.Caption := Format('%.0f%%', [FPlanProb[FPlan] * 100]);
  lblV3.Caption := '≥80%';
  if (FPlanProb[FPlan] >= PROB_CAP) and (FPlanDay[FPlan] <= DAY_CAP) then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if FPlanProb[FPlan] < PROB_CAP then
    lblV4.Caption := ShortName(FPlan) + '（延期风险高）'
  else
    lblV4.Caption := ShortName(FPlan) + '（超期丢标）';
end;

procedure TLayaFanChartForm.SaveStatsCsv;
var
  sl: TStringList;
  i, k, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('task,optimistic,most_likely,pessimistic');
    for k := 0 to NTASK - 1 do
      sl.Add(Format('%s,%.0f,%.0f,%.0f', [TASK_NAME[k], FA[k], FM[k], FB[k]]));
    sl.Add('');
    sl.Add('stat,value');
    sl.Add(Format('point_estimate,%.0f', [FSumM]));
    sl.Add(Format('sim_mean,%.2f', [FMean]));
    sl.Add(Format('sim_sd,%.2f', [FSd]));
    sl.Add(Format('p50,%.0f', [FP50]));
    sl.Add(Format('p80,%.0f', [FP80]));
    sl.Add(Format('p90,%.0f', [FP90]));
    sl.Add(Format('p95,%.0f', [FP95]));
    sl.Add('');
    sl.Add('plan,committed_days,on_time_prob,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d,%.4f,%d',
        [m + 1, FPlanDay[m], FPlanProb[m],
         Ord((FPlanProb[m] >= PROB_CAP) and (FPlanDay[m] <= DAY_CAP))]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaFanChartForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin
          FWalk := 4; FWalkT := GetTickCount;
          btnPlanClick(nil);
          btnPlanClick(nil);
        end
      else if (FWalk = 4) and (GetTickCount - FWalkT > 2500) then
        begin
          FWalk := 9;
          try
            LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
            FCaptured := True;
          except
            on E: Exception do LogLine('walk shot err: ' + E.Message);
          end;
          LogLine('walk      : done');
          Close;
        end;
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 道工序，点估计 %.0f 天，模拟 %d 次', [NTASK, FSumM, NSIM]));
        LogLine(Format('selftest  : 均值 %.2f / sd %.2f / P50 %.0f / P80 %.0f / P95 %.0f',
          [FMean, FSd, FP50, FP80, FP95]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 承诺 %d 天 / 概率 %.1f%% / 判定 %d',
            [ShortName(m), FPlanDay[m], FPlanProb[m] * 100,
             Ord((FPlanProb[m] >= PROB_CAP) and (FPlanDay[m] <= DAY_CAP))]));
        LogLine('selftest  : 本机 ' + FKey);
        ApplyPlan(2);
        Render;
        UpdateKpi;
        SaveStatsCsv;
        ApplyPlan(2);
        Render;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

procedure TLayaFanChartForm.AttachService;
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

procedure TLayaFanChartForm.AttachWork;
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

procedure TLayaFanChartForm.AttachDone;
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

procedure TLayaFanChartForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaFanChartForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state :=
    'An engineering procurement and construction contractor is bidding a plant project with fourteen ' +
    'sequential activities. Each activity has a three point estimate. Summing the most likely values gives one ' +
    'hundred and forty eight days, and that is what the bid says. But every activity has an optimistic and a ' +
    'pessimistic side, and fourteen of them stacked together do not concentrate on that number: a ten thousand ' +
    'run Monte Carlo gives a mean of about one hundred and sixty three days, a standard deviation of about ' +
    'eight days, a P80 of one hundred and seventy one days and a P95 of about one hundred and eighty one. ' +
    'The client scores bids on committed duration and penalises late delivery, while the contractor cannot bid ' +
    'longer than one hundred and seventy two days without losing the tender. Committing one hundred and forty ' +
    'eight days leaves only a few percent chance of finishing on time. Adding a flat twenty percent buffer to ' +
    'one hundred and seventy eight days gives high confidence but exceeds the one hundred and seventy two day ' +
    'ceiling. Committing the P80 quantile, one hundred and seventy one days, gives exactly eighty percent ' +
    'on time confidence while staying under the ceiling. ' +
    'Question: which duration should be committed?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the committed duration.');
  LayaChoiceOption(FQuestions.O['act'], 'point',
    'Commit the sum of most likely values');
  LayaChoiceOption(FQuestions.O['act'], 'buffer',
    'Commit the sum plus a flat twenty percent buffer');
  LayaChoiceOption(FQuestions.O['act'], 'p80',
    'Commit the P80 quantile of the Monte Carlo distribution');

  LogLine(Format('advice    : 本机 %s → 承诺 %d 天 / 概率 %.1f%%',
    [FKey, FPlanDay[FPlan], FPlanProb[FPlan] * 100]));
  lblAdvice.Caption := '（laya 正在判报多少天…）';
  TLayaBusy.Show(Self, '正在判承诺工期…', '10000 次模拟 × 14 道工序');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaFanChartForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaFanChartForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
  mi: Integer;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := 2;
  if key = 'point' then mi := 0
  else if key = 'buffer' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaFanChartForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaFanChartForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'p80';
  FPlan := 0;

  Caption := '按最可能值报工期，八成要延期（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildModel;
  Simulate;
  ComputePlans;
  ApplyPlan(0);
  FLog.Write_('step       : compute ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  for m := 0 to NPLAN - 1 do
    LogLine(Format('start     : %s → 承诺 %d 天 / 概率 %.1f%% / 判定 %d',
      [ShortName(m), FPlanDay[m], FPlanProb[m] * 100,
       Ord((FPlanProb[m] >= PROB_CAP) and (FPlanDay[m] <= DAY_CAP))]));
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFanChartForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    if not (FSelfTest and FCaptured) then
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
  except
    on E: Exception do LogLine('screen error: ' + E.Message);
  end;
  if FTimer <> nil then FTimer.Enabled := False;
  FLog.Write_('---- shut-down ----');
end;

procedure TLayaFanChartForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaFanChartForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 120;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '按最可能值报工期，八成要延期';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：EPC 投标报工期，14 道工序的"最可能值"加起来是 ' + IntToStr(Round(FSumM)) + ' 天，就照这个报。' +
        '可每道工序都有乐观和悲观两头，14 道叠起来，总工期根本不集中在那个数：' +
        '蒙特卡洛一万次，均值 ' + Format('%.0f', [FMean]) + ' 天、P80 已经 ' + IntToStr(FPlanDay[2]) + ' 天，' +
        '按点估计报只有 ' + Format('%.0f', [FPlanProb[0] * 100]) + '% 的按期概率；' +
        '拍脑袋加两成到 ' + IntToStr(FPlanDay[1]) + ' 天，概率上去了却超过 ' + IntToStr(DAY_CAP) + ' 天的投标上限。' +
        '按 P80 报，既保住八成按期、又不丢标。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】报多少天 ③【换方案】看 148 / 178 / P80 三种承诺的按期概率';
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
      Parent := Self; Left := 10; Top := 120; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '扇形图：累积分布 + 八成区间带 + 延期风险区，三条竖线是三档承诺工期';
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
      Parent := Self; Left := 738; Top := 120; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '承诺工期'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 120; Top := 8; Caption := '按期概率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 120; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 218; Top := 8; Caption := '判据'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 218; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前报法'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 274; Height := 28;
      Caption := '让 laya 判：报多少天'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 338; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这张图怎么读：' + sLineBreak +
        '· 横轴是承诺工期，纵轴是能按期交付的概率；' + sLineBreak +
        '· 曲线越往右越高 —— 报得越长，越容易交付；' + sLineBreak +
        '· 三条竖线是三档报法，和曲线的交点就是概率；' + sLineBreak +
        '· 绿线是 80% 判据线，交点要在绿线上方才算稳；' + sLineBreak +
        '· 底部直方图是同一万次模拟的频次；' + sLineBreak +
        '· 浅灰那半截，就是"报了也交不上"的风险区。';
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

  LayoutAll;
end;

procedure TLayaFanChartForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaFanChartForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
