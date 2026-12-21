unit _294_Laya_FanChart_LCL_Frm;
// ============================================================================
//  _294_Laya_FanChart - bidding the most likely duration means an eighty percent
//                       chance of being late
//
//  An EPC contractor bids a plant with fourteen sequential activities. Summing the
//  most likely value of each activity gives 149 days, and that is what the bid
//  says. Every activity however has an optimistic and a pessimistic side, and
//  fourteen of them stacked do not concentrate on that number: ten thousand
//  triangular Monte Carlo runs give a mean of 158.7 days, a P80 of 171 and a P95
//  of 182. Bidding 149 days leaves only a 25 percent chance of finishing on time.
//
//  The fan chart is the cumulative distribution of the simulated project duration
//  with the P10 to P90 band shaded behind it, a histogram of the same runs along
//  the bottom, and three vertical lines for the three candidate commitments. Where
//  a line crosses the curve is the on time probability of that commitment.
//
//  Criterion: on time probability at least 80 percent and commitment at most 176
//  days. Point estimate 149 days gives 25 percent. A flat twenty percent buffer
//  gives 179 days, 92 percent, but blows the ceiling. The P80 of 171 days gives
//  81 percent and stays inside.
//
//  Port notes: source nits kept as is and recorded - the header prose says 148
//  days and mean 163, the model actually yields 149 and 158.67; the histogram
//  split sits at the twenty percent buffer line (179 days) while the footer calls
//  it the P80 split.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;
  NPLAN = 3;
  NTASK = 14;
  NSIM = 10000;
  NBIN = 36;

  TMIN = 130;      // axis lower bound, days
  TMAX = 220;      // axis upper bound
  X0 = 56;         // chart left
  X1 = 424;        // chart right
  Y0 = 66;         // chart top, probability 100 percent
  Y1 = 340;        // chart bottom, probability 0
  HB0 = 352;       // histogram top
  HB1 = 414;       // histogram bottom

  PROB_CAP = 0.80;
  DAY_CAP  = 176;

  TASK_NAME: array[0..NTASK-1] of string =
    ('设计冻结', '桩基', '承台', '钢结构', '管道预制', '设备到货', '设备安装',
     '电气', '仪表', '保温', '试压', '单机调试', '联动试车', '性能考核');

type
  TLayaFanChartForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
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
    btnPlan: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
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

    FA, FM, FB: array[0..NTASK-1] of Double;   // optimistic / most likely / pessimistic
    FSumM: Double;                             // sum of the most likely values
    FSim: array[0..NSIM-1] of Double;          // simulated total duration
    FHist: array[0..NBIN-1] of Integer;
    FMaxHist: Integer;
    FMean, FSd, FP50, FP80, FP90, FP95: Double;
    FPlanDay: array[0..NPLAN-1] of Integer;
    FPlanProb: array[0..NPLAN-1] of Double;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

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
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaFanChartForm: TLayaFanChartForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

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

procedure SortDoubles(var a: array of Double);
// Shell sort: ten thousand samples, a plain insertion sort would be too slow and
// the values are distinct, so any correct sort matches the original quicksort.
var
  n, gap, i, j: Integer;
  t: Double;
begin
  n := Length(a);
  gap := n div 2;
  while gap > 0 do
    begin
      for i := gap to n - 1 do
        begin
          t := a[i];
          j := i;
          while (j >= gap) and (a[j - gap] > t) do
            begin
              a[j] := a[j - gap];
              Dec(j, gap);
            end;
          a[j] := t;
        end;
      gap := gap div 2;
    end;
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

{ ------------------------------------------------------------------- model --- }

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
  FA[0] := 7;  FM[0] := 21; FB[0] := 39;   // design freeze
  FA[1] := 5;  FM[1] := 14; FB[1] := 26;   // piling
  FA[2] := 3;  FM[2] := 9;  FB[2] := 17;   // pile cap
  FA[3] := 5;  FM[3] := 14; FB[3] := 26;   // steel structure
  FA[4] := 6;  FM[4] := 16; FB[4] := 30;   // pipe prefabrication
  FA[5] := 8;  FM[5] := 22; FB[5] := 41;   // equipment delivery
  FA[6] := 4;  FM[6] := 11; FB[6] := 20;   // equipment erection
  FA[7] := 3;  FM[7] := 9;  FB[7] := 17;   // electrical
  FA[8] := 2;  FM[8] := 7;  FB[8] := 13;   // instrumentation
  FA[9] := 2;  FM[9] := 6;  FB[9] := 11;   // insulation
  FA[10] := 1; FM[10] := 4; FB[10] := 7;   // pressure test
  FA[11] := 2; FM[11] := 5; FB[11] := 9;   // single machine commissioning
  FA[12] := 2; FM[12] := 7; FB[12] := 13;  // integrated commissioning
  FA[13] := 1; FM[13] := 4; FB[13] := 7;   // performance test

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

  SortDoubles(FSim);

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
  FPlanDay[0] := Round(FSumM);          // point estimate
  FPlanDay[1] := Round(FSumM * 1.20);   // flat twenty percent buffer
  FPlanDay[2] := Round(FP80);           // P80 quantile

  for i := 0 to NPLAN - 1 do
    FPlanProb[i] := CdfOf(FPlanDay[i]);
end;

procedure TLayaFanChartForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

{ -------------------------------------------------------------------- draw --- }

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
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(10, 4, '14 道工序各自的三角分布，蒙特卡洛跑 10000 次：曲线 = 按期概率，竖线 = 三档承诺工期。');

  FStage := 'fan';
  DrawFan(cv);
  FStage := 'hist';
  DrawHist(cv);
  FStage := 'cards';
  DrawCards(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaFanChartForm.DrawFan(const cv: TCanvas);
var
  x, k, y: Integer;
  p: Double;
begin
  // grid
  cv.Pen.Color := MakeRGB(232, 236, 242);
  cv.Pen.Width := 1;
  for k := 0 to 5 do
    begin
      y := ProbToY(k / 5);
      cv.MoveTo(X0, y);
      cv.LineTo(X1, y);
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(X0 - 30, y - 6, IntToStr(k * 20) + '%');
    end;
  for k := 0 to 6 do
    begin
      x := DayToX(TMIN + k * 15);
      cv.MoveTo(x, Y0);
      cv.LineTo(x, Y1);
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(x - 10, Y1 + 4, IntToStr(TMIN + k * 15));
    end;

  // P10 to P90 pale blue band
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(238, 245, 252);
  cv.FillRect(Rect(DayToX(FSim[Round(0.10 * (NSIM - 1))]), Y0,
    DayToX(FSim[Round(0.90 * (NSIM - 1))]), Y1));
  // risk area to the right of the current commitment, pale red
  cv.Brush.Color := MakeRGB(252, 236, 234);
  cv.FillRect(Rect(DayToX(FPlanDay[FPlan]), Y0, X1, Y1));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(120, 146, 178);
  cv.TextOut(DayToX(FSim[Round(0.10 * (NSIM - 1))]) + 2, Y0 + 6, 'P10–P90 八成区间');
  cv.Font.Color := MakeRGB(196, 118, 108);
  cv.TextOut(DayToX(FPlanDay[FPlan]) + 8, Y0 + 20, '延期风险区');

  // the cumulative curve itself
  cv.Pen.Color := MakeRGB(56, 96, 158);
  cv.Pen.Width := 2;
  for x := X0 to X1 - 1 do
    begin
      p := CdfOf(TMIN + (x - X0) / (X1 - X0) * (TMAX - TMIN));
      cv.MoveTo(x, ProbToY(p));
      p := CdfOf(TMIN + (x + 1 - X0) / (X1 - X0) * (TMAX - TMIN));
      cv.LineTo(x + 1, ProbToY(p));
    end;
  cv.Pen.Width := 1;

  cv.Pen.Color := MakeRGB(180, 186, 196);
  cv.Brush.Style := bsClear;
  cv.Rectangle(X0, Y0, X1, Y1);

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(X0 - 44, Y0 - 16, '按期概率');
  cv.TextOut(X1 - 26, Y1 + 18, '工期 / 天');

  // median line
  cv.Pen.Color := MakeRGB(150, 156, 168);
  cv.MoveTo(DayToX(FP50), Y0);
  cv.LineTo(DayToX(FP50), Y1);
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(130, 134, 142);
  cv.TextOut(DayToX(FP50) - 16, Y0 + 2, 'P50 ' + IntToStr(Round(FP50)));

  // the three candidate commitments
  for k := 0 to NPLAN - 1 do
    begin
      x := DayToX(FPlanDay[k]);
      if k = FPlan then
        begin
          cv.Pen.Color := MakeRGB(198, 76, 68);
          cv.Pen.Width := 3;
        end
      else
        begin
          cv.Pen.Color := MakeRGB(206, 168, 158);
          cv.Pen.Width := 1;
        end;
      cv.MoveTo(x, Y0);
      cv.LineTo(x, Y1);
      cv.Pen.Width := 1;

      // crossing marker
      y := ProbToY(FPlanProb[k]);
      cv.Brush.Style := bsSolid;
      if k = FPlan then cv.Brush.Color := MakeRGB(198, 76, 68)
      else cv.Brush.Color := MakeRGB(214, 180, 172);
      cv.Ellipse(x - 4, y - 4, x + 5, y + 5);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(150, 60, 54);
      cv.TextOut(x + 4, y - 16, IntToStr(FPlanDay[k]) + '天');
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(170, 100, 94);
      cv.TextOut(x + 4, y - 6, Format('%.0f%%', [FPlanProb[k] * 100]));
    end;

  // eighty percent criterion line
  cv.Pen.Color := MakeRGB(96, 168, 126);
  cv.Pen.Width := 1;
  cv.MoveTo(X0, ProbToY(PROB_CAP));
  cv.LineTo(X1, ProbToY(PROB_CAP));
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(70, 140, 102);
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
      // bars beyond the second commitment turn pale grey, the rest pale blue
      if X0 + b * (X1 - X0) / NBIN > DayToX(FPlanDay[1]) then
        cv.Brush.Color := MakeRGB(222, 226, 232)
      else
        cv.Brush.Color := MakeRGB(168, 196, 228);
      cv.FillRect(Rect(x, HB1 - h, x + w - 1, HB1));
    end;
  cv.Brush.Style := bsClear;

  cv.Pen.Color := MakeRGB(180, 186, 196);
  cv.MoveTo(X0, HB1);
  cv.LineTo(X1, HB1);

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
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
        cv.Brush.Color := MakeRGB(247, 250, 254)
      else
        cv.Brush.Color := MakeRGB(250, 250, 251);
      cv.FillRect(Rect(436, cy, 630, cy + 108));

      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := MakeRGB(78, 126, 186);
          cv.Pen.Width := 2;
          cv.RoundRect(436, cy, 630, cy + 108, 8, 8);
          cv.Pen.Width := 1;
        end;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(46, 50, 58);
      cv.TextOut(446, cy + 8, PlanName(m));
      cv.Font.Style := [];

      cv.Font.Size := 20;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(46, 50, 58);
      cv.TextOut(446, cy + 26, IntToStr(FPlanDay[m]));
      w := cv.TextWidth(IntToStr(FPlanDay[m]));
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(120, 124, 132);
      cv.TextOut(452 + w, cy + 40, '天承诺');

      ok := (FPlanProb[m] >= PROB_CAP) and (FPlanDay[m] <= DAY_CAP);

      cv.Font.Size := 11;
      cv.Font.Style := [fsBold];
      if FPlanProb[m] >= PROB_CAP then cv.Font.Color := MakeRGB(44, 132, 92)
      else cv.Font.Color := MakeRGB(190, 66, 58);
      cv.TextOut(556, cy + 30, Format('%.0f%%', [FPlanProb[m] * 100]));
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(556, cy + 48, '按期概率');

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(232, 235, 240);
      cv.FillRect(Rect(446, cy + 66, 620, cy + 74));
      w := Round(FPlanProb[m] * 174);
      if w > 174 then w := 174;
      if FPlanProb[m] >= PROB_CAP then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(206, 140, 132);
      cv.FillRect(Rect(446, cy + 66, 446 + w, cy + 74));
      cv.Brush.Style := bsClear;

      cv.Pen.Color := MakeRGB(96, 100, 108);
      cv.MoveTo(446 + Round(PROB_CAP * 174), cy + 62);
      cv.LineTo(446 + Round(PROB_CAP * 174), cy + 78);

      cv.Font.Size := 8;
      if ok then
        begin
          cv.Font.Color := MakeRGB(44, 132, 92);
          cv.TextOut(446, cy + 84, '判定：通过');
        end
      else
        begin
          cv.Font.Color := MakeRGB(190, 66, 58);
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
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 424, PW - 10, 425));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 432, '为什么最可能值不能直接加：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, 448, Format('每道工序的"最可能"只是一个众数，十四道各自的尾巴叠起来，总工期就右偏了。点估计 %d 天只是分布的众数附近，',
    [Round(FSumM)]));
  cv.TextOut(10, 462, Format('不是它该落在的位置：模拟均值 %.0f 天、标准差 %.1f 天、P80 %.0f 天、P95 %.0f 天。',
    [FMean, FSd, FP80, FP95]));

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, 482, '读法：曲线是累积分布，取一点就是"承诺这么多天、能按期交付的概率"；淡蓝带是 P10–P90 的八成区间，淡红是当前承诺之后的延期风险区。');
  cv.TextOut(10, 496, '底部直方图是同一万次模拟的频次，浅蓝是加两成缓冲以内，浅灰是它以外（那部分就是延期风险）。');
  cv.TextOut(10, 510, '三档承诺线都画在同一张图上，所以"报多少天"和"八成交付"之间的取舍是看得见的，不是拍脑袋。');
end;

{ --------------------------------------------------------------------- KPIs --- }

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

  lblRule.Caption :=
    '这张图怎么读：' + LineEnding +
    '· 横轴是承诺工期，纵轴是能按期交付的概率；' + LineEnding +
    '· 曲线越往右越高 —— 报得越长，越容易交付；' + LineEnding +
    '· 三条竖线是三档报法，和曲线的交点就是概率；' + LineEnding +
    '· 绿线是 80% 判据线，交点要在绿线上方才算稳；' + LineEnding +
    '· 底部直方图是同一万次模拟的频次；' + LineEnding +
    '· 浅灰那半截，就是"报了也交不上"的风险区。';
end;

procedure TLayaFanChartForm.SaveStatsCsv;
var
  sl: TStringList;
  k, m: Integer;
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaFanChartForm.SaveScreenshot;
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

procedure TLayaFanChartForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaFanChartForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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

{ --------------------------------------------------------------------- form --- }

procedure TLayaFanChartForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaFanChartForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'p80';
  FPlan := 0;
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    BuildModel;
    Simulate;
    ComputePlans;
    ApplyPlan(0);
    FLog.Write_('step       : compute ok');

    LayoutAll;
    Render;
    UpdateKpi;
    FLog.Write_('step       : ui+render ok');

    FClient := nil; FManager := nil;
    FState := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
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

procedure TLayaFanChartForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('---- shut-down ----');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaFanChartForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaFanChartForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Top := 120;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaFanChartForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
