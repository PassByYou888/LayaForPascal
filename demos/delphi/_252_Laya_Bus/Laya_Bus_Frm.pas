unit Laya_Bus_Frm;
// ============================================================================
//  _252_Laya_Bus - 公交运行图：一条线几辆车才不吊门
//
//  行业痛点：一条 16 站的市区干线，早高峰两小时。车队只有 8 辆车，一趟跑完
//  42 分钟，来回加折返一圈 90 分钟，平摊下来发车间隔 11 分钟 —— 站台上等
//  11 分钟，车上还挤不上去。想加车，一辆一年 30 万（司机 12 + 折旧 10 + 油电
//  维保 8）；想开大站快车，被跳过的 6 个站的人就得走 500 米。
//  这台把运行图画出来：横轴是时间，纵轴是站，每一条斜线是一辆车。一眼看见
//  车在哪、间隔多大、哪一段最挤，然后算三种配车法各自的最大候车和峰值满载。
//
//  三方案：① 现状 8 辆 / ② 加 3 辆 11 辆 / ③ 大站快车 9 辆（跳 6 站）
//  判据：最大候车 ≤10 分钟，且峰值满载 ≤100%（额定 80 人，不吊门）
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

  NST   = 16;
  CAP   = 80.0;          // 额定载客 80 人
  DWELL = 0.35;          // 每站停靠 21 秒
  TMAX  = 120.0;         // 运行图画 120 分钟（早高峰两小时）
  MAXWAIT = 10.0;        // 最大候车红线（分钟）
  CARYEAR = 30.0;        // 一辆车一年 30 万

  GX0 = 92; GX1 = 620;   // 运行图横向（时间轴）
  GY0 = 62; GSTEP = 15;  // 运行图纵向（16 站，每站 15 px）

  PEAKMUL: array[0..2] of Double = (1.0, 1.2, 1.4);

type
  TLayaBusForm = class(TForm)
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

    FArr0: array[0..NST - 1] of Double;     // 原始上车人次/小时
    FArr: array[0..NST - 1] of Double;      // 乘上高峰系数后
    FOff: array[0..NST - 1] of Double;      // 每站下车比例
    FRun: array[0..NST - 2] of Double;      // 站间运行分钟
    FStop: array[0..2, 0..NST - 1] of Boolean;
    FScale: array[0..2] of Double;          // 快车运行时间缩放
    FCars: array[0..2] of Integer;
    FLay: array[0..2] of Double;            // 终点折返
    FCost: array[0..2] of Double;           // 年增成本（万元）
    FOneWay: array[0..2] of Double;
    FHead: array[0..2] of Double;           // 发车间隔
    FPeak: array[0..2] of Double;           // 峰值满载率
    FPeakSt: array[0..2] of Integer;        // 峰值出现在第几站
    FPeakMul: array[0..2] of Double;        // 峰值时刻那辆车装多少人
    FDropped: array[0..2] of Double;        // 被跳过的站点小时客流

    FPlan: Integer;
    FKey: string;
    FMulIdx: Integer;
    FLoadMul: Double;

    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnPeak, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  LegTime(m, i: Integer): Double;
    function  Simulate(m: Integer): Double;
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
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnPlanClick(Sender: TObject);
    procedure btnPeakClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaBusForm: TLayaBusForm;

implementation

{$R *.dfm}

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

const
  // 快车跳过的站：文殊院 / 锦江宾馆 / 省体育馆 / 桐梓林 / 金融城 / 世纪城
  EXPSTOP: array[0..NST - 1] of Boolean = (
    True, True, False, True, True, False, True, False,
    True, False, True, True, False, True, False, True);

{ ---------------------------------------------------------------- 数据 --- }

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

function TLayaBusForm.LegTime(m, i: Integer): Double;
begin
  // 站 i 到站 i+1 的走行时间；到达 i+1 若要停靠再加停站时间
  Result := FRun[i] * FScale[m];
  if FStop[m, i + 1] then Result := Result + DWELL;
end;

function TLayaBusForm.Simulate(m: Integer): Double;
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
      // 快车不停这一站：没人上、也没人下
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
  FDropped[0] := 0;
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
  m, best: Integer;
  bestAdd: Integer;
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
        if (FPeak[m] < FPeak[best]) or ((Abs(FPeak[m] - FPeak[best]) < 0.0001) and (FHead[m] < FHead[best])) then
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
    Result := Format('间隔 %.1f 分、峰值 %.0f%% —— 站台不排长队，车上不吊门', [FHead[FPlan], FPeak[FPlan] * 100])
  else if FHead[FPlan] > MAXWAIT then
    Result := Format('要等 %.1f 分，超了 %.1f 分 —— 站台上排到人行道', [FHead[FPlan], FHead[FPlan] - MAXWAIT])
  else
    Result := Format('间隔还行（%.1f 分），可峰段装到 %.0f%% —— 后门吊着人', [FHead[FPlan], FPeak[FPlan] * 100]);
end;

{ ---------------------------------------------------------------- 坐标 --- }

function TLayaBusForm.XOf(const t: Double): Integer;
begin
  Result := Round(GX0 + t * (GX1 - GX0) / TMAX);
end;

function TLayaBusForm.YOf(const i: Integer): Integer;
begin
  Result := GY0 + i * GSTEP;
end;

{ ---------------------------------------------------------------- 画面 --- }

procedure TLayaBusForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  单程 %.1f 分、一圈 %.1f 分、间隔 %.1f 分（客流 ×%.1f）',
    [PlanName(FPlan), FOneWay[FPlan], 2 * FOneWay[FPlan] + FLay[FPlan], FHead[FPlan], FLoadMul]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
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

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaBusForm.DrawMarey(const cv: TCanvas);
var
  i, x, y, t15: Integer;
  t0, t, tprev, tp, leg: Double;
  yprev, ycur: Integer;
  barw: Double;
begin
  // 早高峰底纹
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(255, 251, 235);
  cv.FillRect(Rect(GX0, GY0 - 6, XOf(60), GY0 + (NST - 1) * GSTEP + 16));
  cv.Brush.Style := bsClear;

  // 站点横线
  cv.Pen.Color := RGB(233, 236, 241);
  cv.Pen.Width := 1;
  for i := 0 to NST - 1 do
    begin
      y := YOf(i);
      cv.MoveTo(58, y);
      cv.LineTo(GX1, y);
    end;

  // 时间刻度（每 15 分）
  cv.Pen.Color := RGB(226, 230, 236);
  t15 := 0;
  while t15 <= 120 do
    begin
      x := XOf(t15);
      cv.MoveTo(x, GY0 - 6);
      cv.LineTo(x, GY0 + (NST - 1) * GSTEP + 16);
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(150, 154, 160);
      cv.Brush.Style := bsClear;
      cv.TextOut(x - 9, GY0 - 20, Format('%d:%02d', [7 + t15 div 60, t15 mod 60]));
      Inc(t15, 15);
    end;

  // 站名 + 上车客流条
  for i := 0 to NST - 1 do
    begin
      y := YOf(i);
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(84, 88, 96);
      cv.Brush.Style := bsClear;
      cv.TextOut(2, y - 6, SNAME[i]);

      barw := FArr0[i] * FLoadMul / 260.0 * 22;
      if barw > 22 then barw := 22;
      cv.Brush.Style := bsSolid;
      if i = FPeakSt[FPlan] then cv.Brush.Color := RGB(204, 76, 68)
      else cv.Brush.Color := RGB(168, 190, 216);
      cv.FillRect(Rect(60, y - 3, 60 + Round(barw), y + 3));
      cv.Brush.Style := bsClear;
    end;

  // 运行线：每辆车一段旅程
  t0 := 0;
  while t0 <= TMAX do
    begin
      // ---- 上行 ----
      cv.Pen.Color := RGB(52, 86, 150);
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

      // ---- 折返 ----
      tp := t + FLay[FPlan];
      if (tp <= TMAX) and (t <= TMAX) then
        begin
          cv.Pen.Color := RGB(176, 186, 204);
          cv.MoveTo(XOf(t), YOf(NST - 1));
          cv.LineTo(XOf(tp), YOf(NST - 1));
        end;

      // ---- 下行 ----
      cv.Pen.Color := RGB(128, 156, 196);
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

  // 峰值满载标注
  if FPeakSt[FPlan] > 0 then
    begin
      y := YOf(FPeakSt[FPlan]);
      cv.Pen.Color := RGB(214, 96, 88);
      cv.Pen.Width := 2;
      cv.MoveTo(506, y);
      cv.LineTo(GX1, y);
      cv.Pen.Width := 1;
      cv.Pen.Color := RGB(233, 236, 241);

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(514, y - 13, Format('峰值 %.0f%%', [FPeak[FPlan] * 100]));
    end;

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(186, 152, 96);
  cv.Brush.Style := bsClear;
  cv.TextOut(XOf(5), GY0 - 18, '早高峰');
  cv.Font.Color := RGB(150, 154, 160);
  cv.TextOut(GX1 - 66, GY0 + (NST - 1) * GSTEP + 2, '→ 时间（分）');
end;

procedure TLayaBusForm.DrawPlans(const cv: TCanvas);
var
  m, x, y, i, w1, w2: Integer;
  ok: Boolean;
  s: string;
begin
  for m := 0 to 2 do
    begin
      x := 4 + m * 212;
      y := 306;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if m = FPlan then cv.Brush.Color := RGB(247, 250, 253)
      else cv.Brush.Color := RGB(251, 251, 252);
      cv.FillRect(Rect(x, y, x + 204, y + 92));
      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := RGB(70, 96, 130);
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Pen.Color := RGB(228, 231, 236);
          cv.Pen.Width := 1;
        end;
      cv.Rectangle(x, y, x + 204, y + 92);
      cv.Pen.Width := 1;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00404040;
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 4, PlanName(m));

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := $00808080;
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 20, Format('%d 辆 · %.1f 分 · %+.0f 万/年',
        [FCars[m], FOneWay[m], FCost[m]]));

      // 候车条（红线在 10 分处）
      cv.Font.Size := 7;
      cv.Font.Color := $00707070;
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 34, Format('候车 %.1f 分', [FHead[m]]));
      w1 := Round(FHead[m] / 20.0 * 118);
      if w1 > 118 then w1 := 118;
      cv.Brush.Style := bsSolid;
      if FHead[m] <= MAXWAIT then cv.Brush.Color := RGB(120, 176, 146)
      else cv.Brush.Color := RGB(214, 120, 110);
      cv.FillRect(Rect(x + 8, y + 45, x + 8 + w1, y + 51));
      cv.Pen.Color := RGB(186, 62, 56);
      cv.MoveTo(x + 8 + Round(MAXWAIT / 20.0 * 118), y + 43);
      cv.LineTo(x + 8 + Round(MAXWAIT / 20.0 * 118), y + 53);
      cv.Pen.Color := RGB(228, 231, 236);

      // 满载条（红线在 100%）
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Color := $00707070;
      cv.TextOut(x + 8, y + 54, Format('满载 %.0f%%', [FPeak[m] * 100]));
      w2 := Round(FPeak[m] / 1.6 * 118);
      if w2 > 118 then w2 := 118;
      cv.Brush.Style := bsSolid;
      if FPeak[m] <= 1.0 then cv.Brush.Color := RGB(120, 176, 146)
      else cv.Brush.Color := RGB(214, 120, 110);
      cv.FillRect(Rect(x + 8, y + 65, x + 8 + w2, y + 71));
      cv.Pen.Color := RGB(186, 62, 56);
      cv.MoveTo(x + 8 + Round(1.0 / 1.6 * 118), y + 63);
      cv.LineTo(x + 8 + Round(1.0 / 1.6 * 118), y + 73);
      cv.Pen.Color := RGB(228, 231, 236);

      // 结论小标签
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      if ok then cv.Font.Color := RGB(38, 118, 82)
      else cv.Font.Color := RGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      if ok then s := '达标' else s := '不达标';
      cv.TextOut(x + 152, y + 4, s);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := $00909090;
      cv.Brush.Style := bsClear;
      if m = 2 then
        cv.TextOut(x + 8, y + 77, Format('跳 6 站 · %.0f 人次/时 要走 500 米', [FDropped[2]]))
      else
        cv.TextOut(x + 8, y + 77, Format('每站都停 · 线路客流 %.0f 人次/时', [FDropped[0]]));
    end;
end;

procedure TLayaBusForm.DrawVerdict(const cv: TCanvas);
var
  best, need: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := RGB(38, 108, 74)
  else cv.Font.Color := RGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 410, '结论：' + VerdictText);

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00484848;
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
  cv.Font.Color := $00646464;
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
  cv.Font.Color := $00707070;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 470, Format('判据：最大候车 ≤%.0f 分（站台能接受的上限）、峰值满载 ≤100%%（额定 %d 人，不吊门）。两条都过才算达标。',
    [MAXWAIT, Round(CAP)]));
  cv.TextOut(10, 486, Format('成本按一辆车一年 %.0f 万（司机 12 + 折旧 10 + 油电维保 8）。现状 8 辆是车队现有的，不加车不花钱。', [CARYEAR]));
  cv.TextOut(10, 502, '客流是早高峰 7:00-9:00 的断面数据：起点装人最多，中途上上下下，峰值出现在市中心那几站 —— 也就是最挤的那一段。');

  // 三档客流乘数小标
  cv.Font.Size := 8;
  cv.Font.Color := $00949494;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 524, Format('客流三档（点【客流 ×%.1f】切）：×1.0 平常日 / ×1.2 节假日 / ×1.4 大活动散场 —— 只看平常日够不够，是要出事的。',
    [FLoadMul]));
end;

{ ---------------------------------------------------------------- KPI --- }

procedure TLayaBusForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f 分', [FHead[m]]);
  lblV2.Caption := Format('%.0f%%', [FPeak[m] * 100]);
  lblV3.Caption := Format('%d 辆', [FCars[m]]);
  lblV4.Caption := Format('%+.0f 万', [FCost[m]]);

  if FHead[m] <= MAXWAIT then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FPeak[m] <= 1.0 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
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

{ ---------------------------------------------------------------- 服务 --- }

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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致 —— 就报这一案' + sLineBreak +
      '（点【换方案】切到 ' + MNAME[PlanIdxOfKey(FKey)] + '）'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '模型这票不到一半，按规则以本机为准' + sLineBreak +
      '（点【换方案】切到 ' + MNAME[PlanIdxOfKey(FKey)] + '）'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 以调度所最后核定为准' + sLineBreak +
      '（点【换方案】切到 ' + MNAME[PlanIdxOfKey(FKey)] + '）';

  FPlan := PlanIdxOfKey(FKey);
  Render;
  UpdateKpi;
end;

procedure TLayaBusForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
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
  LogLine(Format('peak      : 客流 ×%.1f → 间隔 %.1f/%.1f/%.1f、峰值 %.0f%%/%.0f%%/%.0f%%',
    [FLoadMul, FHead[0], FHead[1], FHead[2], FPeak[0] * 100, FPeak[1] * 100, FPeak[2] * 100]));
end;

{ ------------------------------------------------------------------ 壳 --- }

procedure TLayaBusForm.TimerTick(Sender: TObject);
begin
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

procedure TLayaBusForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 0;
  FMulIdx := 0;
  FLoadMul := PEAKMUL[0];

  Caption := '公交运行图 · 一条线几辆车才不吊门（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  Compute;
  FLog.Write_('step       : compute ok');

  BuildUi;
  btnPeak.Caption := Format('客流 ×%.1f', [FLoadMul]);
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  LogLine(Format('start     : 16 站、客流 %.0f 人次/时 → 间隔 %.1f/%.1f/%.1f、峰值 %.0f%%/%.0f%%/%.0f%%（本机 %s）',
    [FDropped[0], FHead[0], FHead[1], FHead[2], FPeak[0] * 100, FPeak[1] * 100, FPeak[2] * 100, FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBusForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaBusForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaBusForm.BuildUi;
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
      Parent := pnlHeader; Left := 16; Top := 8; Caption := '公交运行图 · 一条线几辆车才不吊门';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 38; AutoSize := False;
      WordWrap := True;
      Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：一条 16 站的市区干线，早高峰两小时。车队只有 8 辆，一趟跑完 42 分钟、来回加折返一圈 90 分钟，' +
        '摊下来 11 分钟一班 —— 站台排到人行道，车上后门吊着人。加一辆车一年 30 万，开大站快车便宜但有人要走 500 米。' +
        '运行图上一条斜线是一辆车，先看清车在哪、哪一段最挤，再算三种配车法各自的最大候车和峰值满载。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 74; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption :=
        '操作：① 【换方案】在三种配车法间切 → ② 【客流 ×1.0】按 1.0/1.2/1.4 循环 → ③ 【连接服务】后【让 laya 判】';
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
      Parent := pnlStage; Left := 10; Top := 3; Caption := '列车运行图（时间 × 站）/ 三种配车法 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '最大候车'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '峰值满载'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '配车'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '年增成本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 130; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;
  btnPeak := TButton.Create(Self);
  with btnPeak do
    begin
      Parent := pnlRight; Left := 160; Top := 128; Width := 130; Height := 28;
      Caption := '客流 ×1.0'; OnClick := btnPeakClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 274; Height := 28;
      Caption := '让 laya 判：该报哪一案'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 90;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 326; Width := 280; Height := 286;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '三种配车法' + sLineBreak +
        '① 现状 8 辆：11.3 分一班，省钱但不达标。' + sLineBreak +
        '② 加 3 辆到 11 辆：8.2 分一班，每站都停，年增 90 万。' + sLineBreak +
        '③ 大站快车 9 辆：跳 6 站，单程缩到 32 分，7.8 分一班，年增 30 万。' + sLineBreak + sLineBreak +
        '判据' + sLineBreak +
        '· 最大候车 ≤10 分：站台能接受的上限。' + sLineBreak +
        '· 峰值满载 ≤100%：额定 80 人，再多人就吊在后门上。' + sLineBreak +
        '· 两条都过才算达标，达标里面挑配车最少的。' + sLineBreak + sLineBreak +
        '运行图怎么看' + sLineBreak +
        '· 每条斜线是一辆车，从左上到右下是上行，反向是下行。' + sLineBreak +
        '· 相邻两条斜线的横向距离就是发车间隔。' + sLineBreak +
        '· 站名右边的横条是那一站每小时上车人数，红色是峰值断面。' + sLineBreak +
        '· 淡黄底纹是早高峰 7:00-9:00。';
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

procedure TLayaBusForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaBusForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
