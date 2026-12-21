unit _252_Laya_Bus_LCL_Frm;
// ============================================================================
//  _252_Laya_Bus - the bus working timetable: how many buses before the doors jam
//
//  A 16-stop trunk line in Chengdu, two hours of morning peak. The depot owns
//  eight buses, one trip takes 42 minutes, a full cycle with layover is 90, so
//  the headway works out at 11 minutes - people queue past the kerb and hang on
//  the rear door. One more bus costs 300 thousand CNY a year; a limited-stop
//  service is cheaper but the six skipped stops walk 500 metres.
//
//  Three crewing plans:
//    (1) keep 8 buses  (2) add 3 -> 11 buses  (3) express 9 buses skipping 6 stops
//  Limits: maximum wait <= 10 min AND peak load factor <= 100% of 80 seats.
//  Local choice: among the plans that meet both, take the one with fewest buses.
//
//  Port notes: RGB() -> local MakeRGB(); the working timetable is drawn with
//  plain MoveTo/LineTo, no canvas sugar needed.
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

  NST   = 16;
  CAP   = 80.0;          // rated capacity, passengers
  DWELL = 0.35;          // 21 s at each stop
  TMAX  = 120.0;         // the chart spans 120 minutes of peak
  MAXWAIT = 10.0;        // maximum wait, red line
  CARYEAR = 30.0;        // one bus, thousand CNY per year

  GX0 = 92; GX1 = 620;   // time axis
  GY0 = 62; GSTEP = 15;  // stop axis

type
  TLayaBusForm = class(TForm)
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
    btnPeak: TButton;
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
    procedure btnPeakClick(Sender: TObject);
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

    FArr0: array[0..NST - 1] of Double;      // boarding demand per hour, raw
    FArr: array[0..NST - 1] of Double;       // after the peak multiplier
    FOff: array[0..NST - 1] of Double;       // alighting share per stop
    FRun: array[0..NST - 2] of Double;       // run time between stops
    FStop: array[0..2, 0..NST - 1] of Boolean;
    FScale: array[0..2] of Double;           // express run-time scaling
    FCars: array[0..2] of Integer;
    FLay: array[0..2] of Double;             // layover at the terminus
    FCost: array[0..2] of Double;            // extra cost, thousand CNY/year
    FOneWay: array[0..2] of Double;
    FHead: array[0..2] of Double;            // headway, minutes
    FPeak: array[0..2] of Double;            // peak load factor
    FPeakSt: array[0..2] of Integer;         // stop where the peak occurs
    FPeakMul: array[0..2] of Double;         // passengers on board at that peak
    FDropped: array[0..2] of Double;         // hourly demand at skipped stops

    FPlan: Integer;
    FKey: string;
    FMulIdx: Integer;
    FLoadMul: Double;

    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  LegTime(const m, i: Integer): Double;
    function  Simulate(const m: Integer): Double;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  PlanIdxOfKey(const k: string): Integer;
    function  VerdictText: string;
    function  XOf(const t: Double): Integer;
    function  YOf(const i: Integer): Integer;
    procedure Render;
    procedure DrawMarey(const cv: TCanvas);
    procedure DrawPlans(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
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
  LayaBusForm: TLayaBusForm;

implementation

{$R *.lfm}

const
  SNAME: array[0..NST - 1] of string = (
    '火车北站', '人民北路', '文殊院', '骡马市', '天府广场', '锦江宾馆',
    '华西坝', '省体育馆', '倪家桥', '桐梓林', '火车南站', '高新',
    '金融城', '孵化园', '世纪城', '天府三街');

  ARR0: array[0..NST - 1] of Double = (
    208, 72, 56, 104, 120, 48, 88, 56, 48, 72, 44, 36, 32, 28, 20, 16);

  OFF0: array[0..NST - 1] of Double = (
    0.00, 0.06, 0.07, 0.09, 0.12, 0.10, 0.13, 0.12,
    0.12, 0.13, 0.12, 0.10, 0.09, 0.08, 0.05, 1.00);

  RUN0: array[0..NST - 2] of Double = (
    2.6, 2.4, 2.2, 2.8, 2.4, 2.6, 2.8, 3.0, 2.8, 2.6, 2.4, 2.2, 2.0, 2.0, 2.0);

  MNAME: array[0..2] of string = (
    '① 现状 8 辆', '② 加 3 辆 11 辆', '③ 大站快车 9 辆');

  PEAKMUL: array[0..2] of Double = (1.0, 1.2, 1.4);

  // stops the express skips: 文殊院 / 锦江宾馆 / 省体育馆 / 桐梓林 / 金融城 / 世纪城
  EXPSTOP: array[0..NST - 1] of Boolean = (
    True, True, False, True, True, False, True, False,
    True, False, True, True, False, True, False, True);

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

procedure TLayaBusForm.SetupData;
var
  i, m: Integer;
begin
  for i := 0 to NST - 1 do
    begin
      FArr0[i] := ARR0[i];
      FOff[i] := OFF0[i];
    end;
  for i := 0 to NST - 2 do
    FRun[i] := RUN0[i];

  FScale[0] := 1.00; FScale[1] := 1.00; FScale[2] := 0.80;
  FCars[0] := 8;     FCars[1] := 11;    FCars[2] := 9;
  FLay[0] := 6.0;    FLay[1] := 6.0;    FLay[2] := 6.0;
  FCost[0] := 0.0;   FCost[1] := 90.0;  FCost[2] := 30.0;

  for m := 0 to 2 do
    for i := 0 to NST - 1 do
      if m = 2 then FStop[m, i] := EXPSTOP[i]
      else FStop[m, i] := True;
end;

function TLayaBusForm.LegTime(const m, i: Integer): Double;
begin
  // run time from stop i to i+1, plus dwell when the bus does stop there
  Result := FRun[i] * FScale[m];
  if FStop[m, i + 1] then Result := Result + DWELL;
end;

function TLayaBusForm.Simulate(const m: Integer): Double;
var
  i: Integer;
  h, load, board, off, r: Double;
begin
  h := FHead[m];
  load := 0;
  Result := 0;
  FPeakSt[m] := 0;
  FPeakMul[m] := 0;

  for i := 0 to NST - 1 do
    begin
      // the express does not serve this stop: nobody boards, nobody alights
      if FStop[m, i] then
        begin
          off := load * FOff[i];
          load := load - off;
          board := FArr[i] * h / 60.0;
          load := load + board;
        end;
      r := load / CAP;
      if r > Result then
        begin
          Result := r;
          FPeakSt[m] := i;
          FPeakMul[m] := load;
        end;
    end;
end;

procedure TLayaBusForm.Compute;
var
  i, m: Integer;
  tot, drop: Double;
begin
  for i := 0 to NST - 1 do
    FArr[i] := FArr0[i] * FLoadMul;

  for m := 0 to 2 do
    begin
      FOneWay[m] := 0;
      for i := 0 to NST - 2 do
        FOneWay[m] := FOneWay[m] + LegTime(m, i);
      FHead[m] := (2 * FOneWay[m] + FLay[m]) / FCars[m];
    end;

  drop := 0;
  for i := 0 to NST - 1 do
    if not EXPSTOP[i] then drop := drop + FArr0[i] * FLoadMul;
  FDropped[2] := drop;
  FDropped[1] := 0;

  for m := 0 to 2 do
    FPeak[m] := Simulate(m);

  tot := 0;
  for i := 0 to NST - 1 do tot := tot + FArr[i];
  FDropped[0] := tot;

  PickLocal;
end;

function TLayaBusForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FHead[m] <= MAXWAIT + 0.001) and (FPeak[m] <= 1.0 + 0.001);
end;

procedure TLayaBusForm.PickLocal;
var
  m, best, bestAdd: Integer;
begin
  best := -1;
  bestAdd := 9999;
  for m := 0 to 2 do
    if OkPlan(m) then
      if FCars[m] < bestAdd then
        begin
          bestAdd := FCars[m];
          best := m;
        end;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if (FPeak[m] < FPeak[best]) or
           ((Abs(FPeak[m] - FPeak[best]) < 0.0001) and (FHead[m] < FHead[best])) then
          best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaBusForm.PlanName(const m: Integer): string;
begin
  Result := MNAME[m];
end;

function TLayaBusForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'addcar';
    2: Result := 'express';
  else
    Result := 'keep';
  end;
end;

function TLayaBusForm.PlanIdxOfKey(const k: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to 2 do
    if KeyOf(i) = k then
      begin
        Result := i;
        Exit;
      end;
end;

function TLayaBusForm.VerdictText: string;
begin
  if OkPlan(FPlan) then
    Result := Format('间隔 %.1f 分、峰值 %.0f%% —— 站台不排长队，车上不吊门',
      [FHead[FPlan], FPeak[FPlan] * 100])
  else if FHead[FPlan] > MAXWAIT then
    Result := Format('要等 %.1f 分，超了 %.1f 分 —— 站台上排到人行道',
      [FHead[FPlan], FHead[FPlan] - MAXWAIT])
  else
    Result := Format('间隔还行（%.1f 分），可峰段装到 %.0f%% —— 后门吊着人',
      [FHead[FPlan], FPeak[FPlan] * 100]);
end;

function TLayaBusForm.XOf(const t: Double): Integer;
begin
  Result := Round(GX0 + t * (GX1 - GX0) / TMAX);
end;

function TLayaBusForm.YOf(const i: Integer): Integer;
begin
  Result := GY0 + i * GSTEP;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaBusForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  单程 %.1f 分、一圈 %.1f 分、间隔 %.1f 分（客流 ×%.1f）',
    [PlanName(FPlan), FOneWay[FPlan], 2 * FOneWay[FPlan] + FLay[FPlan], FHead[FPlan], FLoadMul]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 24, Format('一条斜线是一辆车；蓝=上行、浅蓝=下行。现在 %d 辆车、间隔 %.1f 分、峰值满载 %.0f%%（额定 %d 人）。',
    [FCars[FPlan], FHead[FPlan], FPeak[FPlan] * 100, Round(CAP)]));

  FStage := 'marey';
  DrawMarey(cv);
  FStage := 'plans';
  DrawPlans(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBusForm.DrawMarey(const cv: TCanvas);
var
  i, x, y, t15: Integer;
  t0, t, tprev, tp, leg, barw: Double;
  yprev, ycur: Integer;
begin
  // morning-peak backdrop
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(255, 251, 235);
  cv.FillRect(Rect(GX0, GY0 - 6, XOf(60), GY0 + (NST - 1) * GSTEP + 16));
  cv.Brush.Style := bsClear;

  // stop lines
  cv.Pen.Color := MakeRGB(233, 236, 241);
  cv.Pen.Width := 1;
  for i := 0 to NST - 1 do
    begin
      y := YOf(i);
      cv.MoveTo(58, y);
      cv.LineTo(GX1, y);
    end;

  // time ruler, every 15 minutes
  cv.Pen.Color := MakeRGB(226, 230, 236);
  t15 := 0;
  while t15 <= 120 do
    begin
      x := XOf(t15);
      cv.MoveTo(x, GY0 - 6);
      cv.LineTo(x, GY0 + (NST - 1) * GSTEP + 16);
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(150, 154, 160);
      cv.Brush.Style := bsClear;
      cv.TextOut(x - 9, GY0 - 20, Format('%d:%02d', [7 + t15 div 60, t15 mod 60]));
      Inc(t15, 15);
    end;

  // stop names and boarding bars
  for i := 0 to NST - 1 do
    begin
      y := YOf(i);
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(84, 88, 96);
      cv.Brush.Style := bsClear;
      cv.TextOut(2, y - 6, SNAME[i]);

      barw := FArr0[i] * FLoadMul / 260.0 * 22;
      if barw > 22 then barw := 22;
      cv.Brush.Style := bsSolid;
      if i = FPeakSt[FPlan] then cv.Brush.Color := MakeRGB(204, 76, 68)
      else cv.Brush.Color := MakeRGB(168, 190, 216);
      cv.FillRect(Rect(60, y - 3, 60 + Round(barw), y + 3));
      cv.Brush.Style := bsClear;
    end;

  // one diagonal per bus
  t0 := 0;
  while t0 <= TMAX do
    begin
      // outbound
      cv.Pen.Color := MakeRGB(52, 86, 150);
      cv.Pen.Width := 1;
      t := t0; yprev := 0; tprev := t0;
      for i := 0 to NST - 2 do
        begin
          leg := LegTime(FPlan, i);
          t := t + leg;
          ycur := i + 1;
          if t <= TMAX then
            begin
              cv.MoveTo(XOf(tprev), YOf(yprev));
              cv.LineTo(XOf(t), YOf(ycur));
            end;
          tprev := t; yprev := ycur;
          if t > TMAX then Break;
        end;

      // layover at the terminus
      tp := t + FLay[FPlan];
      if (tp <= TMAX) and (t <= TMAX) then
        begin
          cv.Pen.Color := MakeRGB(176, 186, 204);
          cv.MoveTo(XOf(t), YOf(NST - 1));
          cv.LineTo(XOf(tp), YOf(NST - 1));
        end;

      // inbound
      cv.Pen.Color := MakeRGB(128, 156, 196);
      t := tp; tprev := tp; yprev := NST - 1;
      for i := NST - 2 downto 0 do
        begin
          leg := FRun[i] * FScale[FPlan] + DWELL;
          if not FStop[FPlan, i] then leg := FRun[i] * FScale[FPlan];
          t := t + leg;
          ycur := i;
          if (t <= TMAX) and (tprev <= TMAX) then
            begin
              cv.MoveTo(XOf(tprev), YOf(yprev));
              cv.LineTo(XOf(t), YOf(ycur));
            end;
          tprev := t; yprev := ycur;
          if t > TMAX then Break;
        end;

      t0 := t0 + FHead[FPlan];
    end;

  // mark the peak section
  if FPeakSt[FPlan] > 0 then
    begin
      y := YOf(FPeakSt[FPlan]);
      cv.Pen.Color := MakeRGB(214, 96, 88);
      cv.Pen.Width := 2;
      cv.MoveTo(506, y);
      cv.LineTo(GX1, y);

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(514, y - 13, Format('峰值 %.0f%%', [FPeak[FPlan] * 100]));
      cv.Pen.Width := 1;
    end;

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(186, 152, 96);
  cv.Brush.Style := bsClear;
  cv.TextOut(XOf(5), GY0 - 18, '早高峰');
  cv.Font.Color := MakeRGB(150, 154, 160);
  cv.TextOut(GX1 - 66, GY0 + (NST - 1) * GSTEP + 2, '→ 时间（分）');
  cv.Pen.Color := MakeRGB(233, 236, 241);
end;

procedure TLayaBusForm.DrawPlans(const cv: TCanvas);
var
  m, x, y, w1, w2, redX: Integer;
  ok: Boolean;
  s: string;
begin
  for m := 0 to 2 do
    begin
      x := 4 + m * 212;
      y := 306;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if m = FPlan then cv.Brush.Color := MakeRGB(247, 250, 253)
      else cv.Brush.Color := MakeRGB(251, 251, 252);
      cv.FillRect(Rect(x, y, x + 204, y + 92));
      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := MakeRGB(70, 96, 130);
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Pen.Color := MakeRGB(228, 231, 236);
          cv.Pen.Width := 1;
        end;
      cv.Rectangle(x, y, x + 204, y + 92);
      cv.Pen.Width := 1;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00404040);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 4, PlanName(m));

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00808080);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 20, Format('%d 辆 · %.1f 分 · %+.0f 万/年',
        [FCars[m], FOneWay[m], FCost[m]]));

      // wait bar, red line at 10 minutes
      cv.Font.Size := 7;
      cv.Font.Color := TColor($00707070);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 34, Format('候车 %.1f 分', [FHead[m]]));
      w1 := Round(FHead[m] / 20.0 * 118);
      if w1 > 118 then w1 := 118;
      cv.Brush.Style := bsSolid;
      if FHead[m] <= MAXWAIT then cv.Brush.Color := MakeRGB(120, 176, 146)
      else cv.Brush.Color := MakeRGB(214, 120, 110);
      cv.FillRect(Rect(x + 8, y + 45, x + 8 + w1, y + 51));
      redX := x + 8 + Round(MAXWAIT / 20.0 * 118);
      cv.Pen.Color := MakeRGB(186, 62, 56);
      cv.MoveTo(redX, y + 43);
      cv.LineTo(redX, y + 53);

      // load-factor bar, red line at 100%
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Color := TColor($00707070);
      cv.TextOut(x + 8, y + 54, Format('满载 %.0f%%', [FPeak[m] * 100]));
      w2 := Round(FPeak[m] / 1.6 * 118);
      if w2 > 118 then w2 := 118;
      cv.Brush.Style := bsSolid;
      if FPeak[m] <= 1.0 then cv.Brush.Color := MakeRGB(120, 176, 146)
      else cv.Brush.Color := MakeRGB(214, 120, 110);
      cv.FillRect(Rect(x + 8, y + 65, x + 8 + w2, y + 71));
      redX := x + 8 + Round(1.0 / 1.6 * 118);
      cv.Pen.Color := MakeRGB(186, 62, 56);
      cv.MoveTo(redX, y + 63);
      cv.LineTo(redX, y + 73);

      // verdict tag
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      if ok then cv.Font.Color := MakeRGB(38, 118, 82)
      else cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      if ok then s := '达标' else s := '不达标';
      cv.TextOut(x + 152, y + 4, s);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00909090);
      cv.Brush.Style := bsClear;
      if m = 2 then
        cv.TextOut(x + 8, y + 77, Format('跳 6 站 · %.0f 人次/时 要走 500 米', [FDropped[2]]))
      else
        cv.TextOut(x + 8, y + 77, Format('每站都停 · 线路客流 %.0f 人次/时', [FDropped[0]]));
      cv.Pen.Color := MakeRGB(228, 231, 236);
    end;
end;

procedure TLayaBusForm.DrawVerdict(const cv: TCanvas);
var
  best, need: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := MakeRGB(38, 108, 74)
  else cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 410, '结论：' + VerdictText);

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;

  if FHead[FPlan] > MAXWAIT then
    cv.TextOut(10, 432, Format('为什么：一圈要跑 %.1f 分（单程 %.1f × 2 + 折返 %.0f），%d 辆车摊下来只能 %.1f 分一班。',
      [2 * FOneWay[FPlan] + FLay[FPlan], FOneWay[FPlan], FLay[FPlan], FCars[FPlan], FHead[FPlan]]))
  else if FPeak[FPlan] > 1.0 then
    cv.TextOut(10, 432, Format('为什么：间隔 %.1f 分够，但 %s 这一段装 %.0f 人，额定只有 %d —— 挤不上去的人留在站台，下一班更挤。',
      [FHead[FPlan], SNAME[FPeakSt[FPlan]], FPeakMul[FPlan], Round(CAP)]))
  else
    cv.TextOut(10, 432, Format('为什么：%d 辆车摊出 %.1f 分间隔，峰值 %s 装 %.0f 人（额定 %d），两头都在线内。',
      [FCars[FPlan], FHead[FPlan], SNAME[FPeakSt[FPlan]], FPeakMul[FPlan], Round(CAP)]));

  best := PlanIdxOfKey(FKey);
  cv.Font.Size := 8;
  cv.Font.Color := TColor($00646464);
  cv.Brush.Style := bsClear;
  if not OkPlan(best) then
    begin
      need := Ceil(FCars[best] * Max(FPeak[best], FHead[best] / MAXWAIT));
      cv.TextOut(10, 452, Format('三档都不达标 —— 客流已到 ×%.1f。按 %s 这条路，要同时压住候车和满载得配 %d 辆，比现状多 %d 辆。',
        [FLoadMul, MNAME[best], need, need - FCars[0]]));
    end
  else if best = 0 then
    cv.TextOut(10, 452, '维持现状最省钱 —— 但这是在不达标的前提下省的钱，早晚要还。')
  else if best = 2 then
    cv.TextOut(10, 452, Format('要省钱就开快车：只加 1 辆（年增 %.0f 万），代价是被跳过的 6 个站 %.0f 人次/时得走到大站坐车。',
      [FCost[best], FDropped[2]]))
  else
    cv.TextOut(10, 452, Format('加 3 辆最稳：年增 %.0f 万，每站都停，谁也不用多走路 —— 钱换来的就是"一个站都不落下"。',
      [FCost[best]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 470, Format('判据：最大候车 ≤%.0f 分（站台能接受的上限）、峰值满载 ≤100%%（额定 %d 人，不吊门）。两条都过才算达标。',
    [MAXWAIT, Round(CAP)]));
  cv.TextOut(10, 486, Format('成本按一辆车一年 %.0f 万（司机 12 + 折旧 10 + 油电维保 8）。现状 8 辆是车队现有的，不加车不花钱。', [CARYEAR]));
  cv.TextOut(10, 502, '客流是早高峰 7:00-9:00 的断面数据：起点装人最多，中途上上下下，峰值出现在市中心那几站 —— 也就是最挤的那一段。');

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00949494);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 524, Format('客流三档（点【客流 ×%.1f】切）：×1.0 平常日 / ×1.2 节假日 / ×1.4 大活动散场 —— 只看平常日够不够，是要出事的。',
    [FLoadMul]));
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaBusForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f 分', [FHead[m]]);
  lblV2.Caption := Format('%.0f%%', [FPeak[m] * 100]);
  lblV3.Caption := Format('%d 辆', [FCars[m]]);
  lblV4.Caption := Format('%+.0f 万', [FCost[m]]);

  if FHead[m] <= MAXWAIT then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FPeak[m] <= 1.0 then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);
end;

procedure TLayaBusForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('load_mul|%.2f', [FLoadMul]));
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    for m := 0 to 2 do
      begin
        sl.Add(Format('cars_%s|%d', [KeyOf(m), FCars[m]]));
        sl.Add(Format('oneway_%s|%.3f', [KeyOf(m), FOneWay[m]]));
        sl.Add(Format('head_%s|%.3f', [KeyOf(m), FHead[m]]));
        sl.Add(Format('peak_%s|%.3f', [KeyOf(m), FPeak[m]]));
        sl.Add(Format('peakstop_%s|%d', [KeyOf(m), FPeakSt[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    for i := 0 to NST - 1 do
      sl.Add(Format('arr_%02d|%.1f', [i, FArr0[i] * FLoadMul]));
    sl.Add(Format('dropped_express|%.0f', [FDropped[2]]));
    sl.Add(Format('total_flow|%.0f', [FDropped[0]]));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaBusForm.SaveScreenshot;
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

procedure TLayaBusForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaBusForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaBusForm.AttachService;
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

procedure TLayaBusForm.AttachWork;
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

procedure TLayaBusForm.AttachDone;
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

procedure TLayaBusForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaBusForm.btnAdviceClick(Sender: TObject);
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
    'A 16-stop city bus line in Chengdu, morning peak 07:00 to 09:00. The depot has only ' +
    '%d buses today. A round trip takes %.1f minutes one way plus %.0f minutes layover at ' +
    'the terminus, so the headway is %.1f minutes and the peak load factor reaches %.0f ' +
    'percent of the 80-seat capacity around %s. The operator accepts a maximum wait of 10 ' +
    'minutes and a load factor of 100 percent, no passengers left on the platform. ' +
    'Option keep: 8 buses, headway %.1f minutes, peak %.0f percent, no extra cost. ' +
    'Option addcar: 11 buses, headway %.1f minutes, peak %.0f percent, plus 90 ten-thousand ' +
    'CNY per year. ' +
    'Option express: 9 buses on a limited-stop service skipping 6 of the 16 stops, one way ' +
    'drops to %.1f minutes, headway %.1f minutes, peak %.0f percent, plus 30 ten-thousand ' +
    'CNY per year, but %.0f passengers per hour at the skipped stops must walk 500 metres ' +
    'to a major stop. ' +
    'Question: which option should the operator file with the transport bureau? Choose the ' +
    'cheapest option that meets both the 10-minute wait and the 100 percent load factor.',
    [FCars[0],
     2 * FOneWay[0] + FLay[0] - FOneWay[0], FLay[0],
     FHead[0], FPeak[0] * 100, SNAME[FPeakSt[0]],
     FHead[0], FPeak[0] * 100,
     FHead[1], FPeak[1] * 100,
     FOneWay[2], FHead[2], FPeak[2] * 100,
     FDropped[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Pick the crewing plan the operator should file with the transport bureau.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Keep the 8 buses - only defensible if the platform wait and the crush load are already acceptable');
  LayaChoiceOption(FQuestions.O['act'], 'addcar',
    'Add three buses - every stop keeps its service and both limits are met, at 900 thousand CNY a year');
  LayaChoiceOption(FQuestions.O['act'], 'express',
    'Run a limited-stop service with nine buses - cheapest way to meet both limits, but six stops lose their stop');

  LogLine('advice    : 本机 ' + FKey + ' → ' + VerdictText);
  lblAdvice.Caption := '（laya 正在看这三种配车法…）';
  TLayaBusy.Show(Self, '正在算几辆车才够…', '三种配车 × 16 站断面客流');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaBusForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaBusForm.AdviceDone;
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
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));
  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致 —— 就报这一案' + LineEnding +
      '（点【换方案】切到 ' + MNAME[PlanIdxOfKey(FKey)] + '）'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '模型这票不到一半，按规则以本机为准' + LineEnding +
      '（点【换方案】切到 ' + MNAME[PlanIdxOfKey(FKey)] + '）'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 以调度所最后核定为准' + LineEnding +
      '（点【换方案】切到 ' + MNAME[PlanIdxOfKey(FKey)] + '）';

  FPlan := PlanIdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaBusForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → %d 辆、间隔 %.1f 分、峰值 %.0f%%',
    [PlanName(FPlan), FCars[FPlan], FHead[FPlan], FPeak[FPlan] * 100]));
end;

procedure TLayaBusForm.btnPeakClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FMulIdx := (FMulIdx + 1) mod 3;
  FLoadMul := PEAKMUL[FMulIdx];
  btnPeak.Caption := Format('客流 ×%.1f', [FLoadMul]);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('peak      : 客流 ×%.1f → 间隔 %.1f/%.1f/%.1f、峰值 %.0f%%/%.0f%%/%.0f%%',
    [FLoadMul, FHead[0], FHead[1], FHead[2], FPeak[0] * 100, FPeak[1] * 100, FPeak[2] * 100]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaBusForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 单程 现状%.1f 快车%.1f / 一圈 %.1f / 客流 %.0f 人次/时',
          [FOneWay[0], FOneWay[2], 2 * FOneWay[0] + FLay[0], FDropped[0]]));
        LogLine(Format('selftest  : 间隔 现状%.2f 加车%.2f 快车%.2f 分（红线 %.0f）',
          [FHead[0], FHead[1], FHead[2], MAXWAIT]));
        LogLine(Format('selftest  : 峰值 现状%.0f%%@%s 加车%.0f%%@%s 快车%.0f%%@%s',
          [FPeak[0] * 100, SNAME[FPeakSt[0]], FPeak[1] * 100, SNAME[FPeakSt[1]],
           FPeak[2] * 100, SNAME[FPeakSt[2]]]));
        LogLine(Format('selftest  : 达标 现状%d 加车%d 快车%d / 本机 %s',
          [Ord(OkPlan(0)), Ord(OkPlan(1)), Ord(OkPlan(2)), FKey]));
        FPlan := 2;
        Render;
        UpdateKpi;
        LogLine(Format('selftest  : ③ 快车档 → 跳 6 站、%.0f 人次/时 走 500 米', [FDropped[2]]));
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

procedure TLayaBusForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FMulIdx := 0;
  FLoadMul := PEAKMUL[0];
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    SetupData;
    Compute;
    FLog.Write_('step       : compute ok');

    LayoutAll;
    btnPeak.Caption := Format('客流 ×%.1f', [FLoadMul]);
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

    LogLine(Format('start     : 16 站、客流 %.0f 人次/时 → 间隔 %.1f/%.1f/%.1f、峰值 %.0f%%/%.0f%%/%.0f%%（本机 %s）',
      [FDropped[0], FHead[0], FHead[1], FHead[2], FPeak[0] * 100, FPeak[1] * 100, FPeak[2] * 100, FKey]));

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

procedure TLayaBusForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaBusForm.FormDestroy(Sender: TObject);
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

procedure TLayaBusForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaBusForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
