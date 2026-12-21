unit _254_Laya_Canteen_LCL_Frm;
// ============================================================================
//  _254_Laya_Canteen - staggered lunch: 2400 students, 20 counters
//
//  2400 students, 48 classes. At 12:00 the bell rings and the whole school runs
//  to the canteen. Twenty counters at 18 seconds each serve 66 portions a minute,
//  so 2400 students take 36 minutes - the queue reaches the playground, they
//  stand for half an hour to eat for ten, and some skip lunch altogether. The
//  headmaster says stagger, academic affairs says that eats class time, logistics
//  says more counters need more staff.
//
//  Every student is one horizontal line: yellow queues, green is served, dark
//  green is sitting and eating. The shallower the slope, the longer the queue.
//
//  Three plans: (1) all at 12:00, 20 counters  (2) three batches, 20 counters
//               (3) three batches, 26 counters
//  Limits: longest queue <= 15 min AND the last student out by 12:50.
//  Local choice: cheapest plan that meets both.
//
//  Port notes: RGB() -> MakeRGB(); the queue curve is drawn minute by minute,
//  so Q is sampled exactly as the original does (0..60 minutes inclusive).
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

  TOTAL = 2400;          // students
  GRPSZ = 40;            // one line = 40 students
  NGRP  = 60;            // 60 lines
  NB    = 3;             // three grades
  BATCHGAP = 12.0;       // minutes between batches
  SECPP = 0.3;           // 18 seconds per student
  EAT   = 10.0;          // ten minutes to eat

  MAXWAIT = 15.0;        // longest queue, red line
  LASTOK  = 50.0;        // last student out by 12:50

  TX0 = 92; TX1 = 600;   // time axis 0..60 minutes
  TY0 = 60; TSTEP = 4.0; // 60 lines, 4 px each
  TBOT = 304;
  QY0 = 314; QY1 = 402;  // queue curve band

type
  TLayaCanteenForm = class(TForm)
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

    FWins: array[0..2] of Integer;
    FBatch: array[0..2] of Boolean;
    FArr: array[0..NGRP - 1] of Double;   // arrival
    FSt: array[0..NGRP - 1] of Double;    // starts being served
    FFin: array[0..NGRP - 1] of Double;   // finished being served
    FQ: array[0..2, 0..61] of Double;     // queue per minute, three plans
    FMaxWait: array[0..2] of Double;
    FLastLeave: array[0..2] of Double;
    FPeakQ: array[0..2] of Double;
    FRate: array[0..2] of Double;
    FCost: array[0..2] of Double;
    FPlan: Integer;
    FKey: string;

    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    procedure RunPlan(const m: Integer);
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  PlanIdxOfKey(const k: string): Integer;
    function  Hhmm(const mins: Double): string;
    function  VerdictText: string;
    function  XOf(const t: Double): Integer;
    procedure Render;
    procedure DrawTimeline(const cv: TCanvas);
    procedure DrawQueue(const cv: TCanvas);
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
  LayaCanteenForm: TLayaCanteenForm;

implementation

{$R *.lfm}

const
  PNAME: array[0..2] of string = (
    '① 一起下课 20 窗', '② 三批错峰 20 窗', '③ 三批 + 26 窗');

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

procedure TLayaCanteenForm.SetupData;
begin
  FWins[0] := 20;  FWins[1] := 20;  FWins[2] := 26;
  FBatch[0] := False; FBatch[1] := True; FBatch[2] := True;
  FCost[0] := 0;
  FCost[1] := 0;      // just a new timetable, no money
  FCost[2] := 21.6;   // 6 counters x 3 staff x 12k a year incl. social insurance
end;

procedure TLayaCanteenForm.RunPlan(const m: Integer);
var
  i, b, per: Integer;
  t0, prevEnd, st, fin, rat: Double;
begin
  rat := FWins[m] / SECPP;    // students per minute
  FRate[m] := rat;

  per := NGRP div NB;         // 20 lines per batch
  for i := 0 to NGRP - 1 do
    begin
      if FBatch[m] then
        begin
          b := i div per;
          t0 := b * BATCHGAP;
        end
      else
        t0 := 0;
      FArr[i] := t0;
    end;

  prevEnd := 0;
  FMaxWait[m] := 0;
  FLastLeave[m] := 0;
  for i := 0 to NGRP - 1 do
    begin
      if FArr[i] > prevEnd then st := FArr[i]
      else st := prevEnd;
      fin := st + GRPSZ / rat;
      FSt[i] := st;
      FFin[i] := fin;
      prevEnd := fin;
      if st - FArr[i] > FMaxWait[m] then FMaxWait[m] := st - FArr[i];
      if fin + EAT > FLastLeave[m] then FLastLeave[m] := fin + EAT;
    end;

  FPeakQ[m] := rat * FMaxWait[m];
  if FPeakQ[m] > TOTAL then FPeakQ[m] := TOTAL;
end;

procedure TLayaCanteenForm.Compute;
var
  m, t, i: Integer;
  q: Double;
begin
  for m := 0 to 2 do
    begin
      RunPlan(m);

      // queue curve, sampled once per minute
      for t := 0 to 60 do
        begin
          q := 0;
          for i := 0 to NGRP - 1 do
            if (FArr[i] <= t + 0.0001) and (FSt[i] > t + 0.0001) then
              q := q + GRPSZ;
          FQ[m, t] := q;
        end;
    end;

  // the per-line times on screen must belong to the plan being shown
  RunPlan(FPlan);
  PickLocal;
end;

function TLayaCanteenForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FMaxWait[m] <= MAXWAIT + 0.001) and (FLastLeave[m] <= LASTOK + 0.001);
end;

procedure TLayaCanteenForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FCost[m] < FCost[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FMaxWait[m] < FMaxWait[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaCanteenForm.PlanName(const m: Integer): string;
begin
  Result := PNAME[m];
end;

function TLayaCanteenForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'batch';
    2: Result := 'batchwin';
  else
    Result := 'all';
  end;
end;

function TLayaCanteenForm.PlanIdxOfKey(const k: string): Integer;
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

function TLayaCanteenForm.Hhmm(const mins: Double): string;
var
  tt: Integer;
begin
  tt := Round(mins);
  Result := Format('12:%02d', [tt]);
  if tt >= 60 then Result := Format('13:%02d', [tt - 60]);
end;

function TLayaCanteenForm.VerdictText: string;
begin
  if OkPlan(FPlan) then
    Result := Format('最长排 %.1f 分、最后一人 %s 吃完 —— 队不堵、课不误',
      [FMaxWait[FPlan], Hhmm(FLastLeave[FPlan])])
  else if FMaxWait[FPlan] > MAXWAIT then
    Result := Format('最长排 %.1f 分（红线 %.0f）—— 队排到操场，半个午休站着',
      [FMaxWait[FPlan], MAXWAIT])
  else
    Result := Format('队不长（%.1f 分），可最后一人 %s 才吃完 —— 赶着上课',
      [FMaxWait[FPlan], Hhmm(FLastLeave[FPlan])]);
end;

function TLayaCanteenForm.XOf(const t: Double): Integer;
begin
  Result := Round(TX0 + t * (TX1 - TX0) / 60.0);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaCanteenForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  %d 人 / %d 窗 / 一人 %.0f 秒  ·  最长排队 %.1f 分',
    [PlanName(FPlan), TOTAL, FWins[FPlan], SECPP * 60, FMaxWait[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 25, '每 40 人一条横线，从上到下按排队先后。黄=排队、绿=打饭、深绿=坐着吃。斜线越缓，队排得越长。');

  FStage := 'timeline';
  DrawTimeline(cv);
  FStage := 'queue';
  DrawQueue(cv);
  FStage := 'plans';
  DrawPlans(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCanteenForm.DrawTimeline(const cv: TCanvas);
var
  i, y, x1, x2, x3, x4, t5: Integer;
begin
  // time ruler
  t5 := 0;
  while t5 <= 60 do
    begin
      x1 := XOf(t5);
      cv.Pen.Color := MakeRGB(234, 237, 242);
      cv.Pen.Width := 1;
      cv.MoveTo(x1, TY0 - 8);
      cv.LineTo(x1, TBOT);
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(150, 154, 160);
      cv.Brush.Style := bsClear;
      if t5 < 60 then
        cv.TextOut(x1 - cv.TextWidth(Hhmm(t5)) div 2, TY0 - 22, Hhmm(t5));
      Inc(t5, 5);
    end;

  // sixty lines
  for i := 0 to NGRP - 1 do
    begin
      y := TY0 + Round(i * TSTEP);

      // queuing: yellow
      if FSt[i] > FArr[i] + 0.001 then
        begin
          x1 := XOf(FArr[i]);
          x2 := XOf(FSt[i]);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := MakeRGB(228, 190, 104);
          cv.FillRect(Rect(x1, y, x2, y + 3));
        end;

      // being served: green
      x3 := XOf(FSt[i]);
      x4 := XOf(FFin[i]);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(120, 168, 132);
      cv.FillRect(Rect(x3, y, x4, y + 3));

      // sitting and eating: dark green
      x3 := XOf(FFin[i]);
      x4 := XOf(FFin[i] + EAT);
      cv.Brush.Color := MakeRGB(64, 118, 92);
      cv.FillRect(Rect(x3, y, x4, y + 3));
    end;

  // release lines
  if FBatch[FPlan] then
    begin
      for i := 0 to NB - 1 do
        begin
          x1 := XOf(i * BATCHGAP);
          cv.Pen.Color := MakeRGB(214, 180, 96);
          cv.Pen.Width := 1;
          cv.MoveTo(x1, TY0 - 8);
          cv.LineTo(x1, TBOT);
        end;
      cv.Pen.Width := 1;
    end;

  // legend
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(228, 190, 104);
  cv.FillRect(Rect(10, TY0 + 6, 24, TY0 + 12));
  cv.Brush.Color := MakeRGB(120, 168, 132);
  cv.FillRect(Rect(10, TY0 + 24, 24, TY0 + 30));
  cv.Brush.Color := MakeRGB(64, 118, 92);
  cv.FillRect(Rect(10, TY0 + 42, 24, TY0 + 48));
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(28, TY0 + 3, '排队');
  cv.TextOut(28, TY0 + 21, '打饭');
  cv.TextOut(28, TY0 + 39, '吃 10 分');

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 160);
  cv.TextOut(10, TY0 + 70, Format('%d 条 × %d 人', [NGRP, GRPSZ]));
end;

procedure TLayaCanteenForm.DrawQueue(const cv: TCanvas);
var
  m, t, x, y, px, py: Integer;
  pk, v: Double;
  s: string;
begin
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, QY0 - 12, '排队人数（人）');

  pk := 0;
  for m := 0 to 2 do
    if FPeakQ[m] > pk then pk := FPeakQ[m];
  if pk < 100 then pk := 100;

  cv.Pen.Color := MakeRGB(228, 231, 236);
  cv.MoveTo(TX0, QY1);
  cv.LineTo(TX1, QY1);

  // dashed reference at one grade's worth of students
  py := QY1 - Round((NGRP div NB) * GRPSZ / pk * (QY1 - QY0));
  cv.Pen.Color := MakeRGB(216, 220, 226);
  x := TX0;
  while x < TX1 do
    begin
      cv.MoveTo(x, py);
      cv.LineTo(Min(x + 3, TX1), py);
      Inc(x, 7);
    end;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(176, 180, 186);
  cv.Brush.Style := bsClear;
  cv.TextOut(TX0 + 4, py - 11, Format('一批 %d 人', [(NGRP div NB) * GRPSZ]));

  // the other two plans in pale blue / pale green
  for m := 0 to 2 do
    begin
      if m = FPlan then Continue;
      if m = 1 then cv.Pen.Color := MakeRGB(150, 176, 208)
      else cv.Pen.Color := MakeRGB(146, 190, 160);
      cv.Pen.Width := 1;
      px := XOf(0);
      v := FQ[m, 0];
      py := QY1 - Round(v / pk * (QY1 - QY0));
      for t := 1 to 60 do
        begin
          x := XOf(t);
          y := QY1 - Round(FQ[m, t] / pk * (QY1 - QY0));
          cv.MoveTo(px, py);
          cv.LineTo(x, y);
          px := x; py := y;
        end;
    end;

  // current plan in red, thicker
  cv.Pen.Color := MakeRGB(186, 96, 88);
  cv.Pen.Width := 2;
  px := XOf(0);
  v := FQ[FPlan, 0];
  py := QY1 - Round(v / pk * (QY1 - QY0));
  for t := 1 to 60 do
    begin
      x := XOf(t);
      y := QY1 - Round(FQ[FPlan, t] / pk * (QY1 - QY0));
      cv.MoveTo(px, py);
      cv.LineTo(x, y);
      px := x; py := y;
    end;
  cv.Pen.Width := 1;

  // three peak tags on the right
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Brush.Style := bsClear;
  for m := 2 downto 0 do
    begin
      if m = FPlan then cv.Font.Color := MakeRGB(186, 62, 56)
      else cv.Font.Color := MakeRGB(176, 180, 186);
      s := Format('%s %.0f 人', [Copy(PlanName(m), 1, 1), FPeakQ[m]]);
      cv.TextOut(TX1 - cv.TextWidth(s), QY0 + 2 + (2 - m) * 11, s);
    end;
end;

procedure TLayaCanteenForm.DrawPlans(const cv: TCanvas);
var
  m, x, y, w1: Integer;
  ok: Boolean;
  s: string;
begin
  for m := 0 to 2 do
    begin
      x := 4 + m * 212;
      y := 412;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if m = FPlan then cv.Brush.Color := MakeRGB(247, 250, 253)
      else cv.Brush.Color := MakeRGB(251, 251, 252);
      cv.FillRect(Rect(x, y, x + 204, y + 80));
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
      cv.Rectangle(x, y, x + 204, y + 80);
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
      if FCost[m] <= 0 then
        cv.TextOut(x + 8, y + 20, Format('%d 窗 · 不花钱', [FWins[m]]))
      else
        cv.TextOut(x + 8, y + 20, Format('%d 窗 · 年增 %.1f 万', [FWins[m], FCost[m]]));

      // queue bar, red line at 15 minutes
      cv.Font.Size := 7;
      cv.Font.Color := TColor($00707070);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 33, Format('排 %.1f 分', [FMaxWait[m]]));
      w1 := Round(FMaxWait[m] / 40.0 * 118);
      if w1 > 118 then w1 := 118;
      cv.Brush.Style := bsSolid;
      if FMaxWait[m] <= MAXWAIT then cv.Brush.Color := MakeRGB(120, 176, 146)
      else cv.Brush.Color := MakeRGB(214, 120, 110);
      cv.FillRect(Rect(x + 8, y + 43, x + 8 + w1, y + 49));
      cv.Pen.Color := MakeRGB(186, 62, 56);
      cv.MoveTo(x + 8 + Round(MAXWAIT / 40.0 * 118), y + 41);
      cv.LineTo(x + 8 + Round(MAXWAIT / 40.0 * 118), y + 51);

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      if ok then cv.Font.Color := MakeRGB(38, 118, 82)
      else cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      if ok then s := '达标' else s := '不达标';
      cv.TextOut(x + 152, y + 4, s);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00808080);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 55, Format('排队峰值 %.0f 人', [FPeakQ[m]]));
      cv.TextOut(x + 8, y + 67, Format('最后一人 %s 吃完', [Hhmm(FLastLeave[m])]));
      cv.Pen.Color := MakeRGB(228, 231, 236);
    end;
end;

procedure TLayaCanteenForm.DrawVerdict(const cv: TCanvas);
var
  best: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := MakeRGB(38, 108, 74)
  else cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 498, '结论：' + VerdictText);

  best := PlanIdxOfKey(FKey);
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;
  if best = 0 then
    cv.TextOut(10, 518, '维持一起下课 —— 一分钱不花，但队排到操场，等于每天白送半小时。')
  else if best = 1 then
    cv.TextOut(10, 518, '只改作息，不加窗口，不花一分钱：三个年级错开 12 分钟，队一下就散了 —— 这是最划算的那一步。')
  else
    cv.TextOut(10, 518, Format('错峰之后再补 6 个窗口（年增 %.1f 万），排队压到 %.1f 分，最晚 %s 收工。',
      [FCost[best], FMaxWait[best], Hhmm(FLastLeave[best])]));

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 530, Format('判据：最长排队 ≤%.0f 分；最后一人 ≤%s 吃完（留 10 分钟回教室）。%d 窗 %.0f 人/分，%d 窗 %.0f 人/分。',
    [MAXWAIT, Hhmm(LASTOK), FWins[0], FRate[0], FWins[2], FRate[2]]));
  cv.TextOut(10, 545, '注意：错峰动的是作息表 —— 教务处要重排 48 个班的课表，比买 6 个窗口难得多，这才是真正要拍板的地方。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaCanteenForm.UpdateKpi;
var
  m: Integer;
  s3: string;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f 分', [FMaxWait[m]]);
  lblV2.Caption := Hhmm(FLastLeave[m]);
  lblV3.Caption := Format('%.0f 人', [FPeakQ[m]]);
  if FCost[m] <= 0 then lblV4.Caption := '不花钱'
  else lblV4.Caption := Format('+%.1f 万', [FCost[m]]);

  if FMaxWait[m] <= MAXWAIT then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FLastLeave[m] <= LASTOK then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  if FCost[2] <= 0 then s3 := ''
  else s3 := Format('，年增 %.1f 万', [FCost[2]]);
  lblRule.Caption :=
    '判据' + LineEnding +
    Format('· 最长排队 ≤%.0f 分：超过就不如不吃。', [MAXWAIT]) + LineEnding +
    Format('· 最后一人 ≤%s 吃完：留 10 分钟回教室。', [Hhmm(LASTOK)]) + LineEnding +
    '· 两条都过才达标，达标里挑最省钱的。' + LineEnding + LineEnding +
    '图怎么看' + LineEnding +
    Format('· 一条横线 = %d 人，从上到下按排队先后。', [GRPSZ]) + LineEnding +
    '· 黄色越长，这批人站得越久。' + LineEnding +
    '· 三段黄条错开 = 错峰起作用了。' + LineEnding +
    '· 上面的斜带是每个人怎么过中午；' + LineEnding +
    '  下面的曲线是同一时刻全食堂站着多少人。' + LineEnding +
    '· 虚线圈出的 800 人 = 一个年级一批；' + LineEnding +
    '  曲线只要不越过它，就说明队没滚起来。';
end;

procedure TLayaCanteenForm.SaveStatsCsv;
var
  sl: TStringList;
  m, t: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('total|%d', [TOTAL]));
    sl.Add(Format('groups|%d', [NGRP]));
    sl.Add(Format('batch_gap|%.1f', [BATCHGAP]));
    sl.Add(Format('sec_per_person|%.2f', [SECPP]));
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    for m := 0 to 2 do
      begin
        sl.Add(Format('wins_%s|%d', [KeyOf(m), FWins[m]]));
        sl.Add(Format('batch_%s|%d', [KeyOf(m), Ord(FBatch[m])]));
        sl.Add(Format('rate_%s|%.2f', [KeyOf(m), FRate[m]]));
        sl.Add(Format('maxwait_%s|%.3f', [KeyOf(m), FMaxWait[m]]));
        sl.Add(Format('lastleave_%s|%.3f', [KeyOf(m), FLastLeave[m]]));
        sl.Add(Format('peakq_%s|%.1f', [KeyOf(m), FPeakQ[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    for t := 0 to 60 do
      sl.Add(Format('q_now_%02d|%.0f', [t, FQ[FPlan, t]]));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaCanteenForm.SaveScreenshot;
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

procedure TLayaCanteenForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaCanteenForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaCanteenForm.AttachService;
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

procedure TLayaCanteenForm.AttachWork;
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

procedure TLayaCanteenForm.AttachDone;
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

procedure TLayaCanteenForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCanteenForm.btnAdviceClick(Sender: TObject);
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
    'A middle school in Chengdu with %d students and 48 classes. At 12:00 the bell rings and ' +
    'everybody rushes to the canteen, which has %d serving counters. One counter serves a ' +
    'student every %.0f seconds, so the whole canteen can serve %.0f students per minute. ' +
    'A student then sits and eats for %.0f minutes. The school accepts a maximum queue of 15 ' +
    'minutes and the last student must be finished by 12:50 so there is time to walk back. ' +
    'Option all: everyone at 12:00 with 20 counters, longest queue %.1f minutes, last one out ' +
    'at %s. Option batch: three grades released 12 minutes apart at 12:00, 12:12 and 12:24, ' +
    'still 20 counters, longest queue %.1f minutes, last one out at %s, costs nothing but the ' +
    'timetable must be rewritten. Option batchwin: the same staggered release plus 6 more ' +
    'counters (26 in total), longest queue %.1f minutes, last one out at %s, costs 21.6 ' +
    'ten-thousand CNY a year in staff. Question: which option should the headmaster approve? ' +
    'Choose the cheapest option that meets both the 15-minute queue and the 12:50 finish.',
    [TOTAL, FWins[0], SECPP * 60, FRate[0], EAT,
     FMaxWait[0], Hhmm(FLastLeave[0]),
     FMaxWait[1], Hhmm(FLastLeave[1]),
     FMaxWait[2], Hhmm(FLastLeave[2])]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Pick the lunch arrangement the headmaster should approve.');
  LayaChoiceOption(FQuestions.O['act'], 'all',
    'Keep the single 12:00 release - only workable if the queue and the finish time are already acceptable');
  LayaChoiceOption(FQuestions.O['act'], 'batch',
    'Stagger the three grades by 12 minutes, keep 20 counters - cheapest fix, but the timetable must be rewritten');
  LayaChoiceOption(FQuestions.O['act'], 'batchwin',
    'Stagger the grades and add 6 counters - meets both limits with margin, at 216 thousand CNY a year');

  LogLine(Format('advice    : 本机 %s → 排 %.1f 分、最后 %s 吃完（达标 %d）',
    [FKey, FMaxWait[PlanIdxOfKey(FKey)], Hhmm(FLastLeave[PlanIdxOfKey(FKey)]),
     Ord(OkPlan(PlanIdxOfKey(FKey)))]));
  lblAdvice.Caption := '（laya 正在看这三种排法…）';
  TLayaBusy.Show(Self, '正在算队要排多久…', '60 组 × 三档排法');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaCanteenForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCanteenForm.AdviceDone;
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
      '（点【换方案】切到 ' + PNAME[PlanIdxOfKey(FKey)] + '）'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '模型这票不到一半，按规则以本机为准' + LineEnding +
      '（点【换方案】切到 ' + PNAME[PlanIdxOfKey(FKey)] + '）'
  else
    begin
      lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
        '本机：' + FKey + LineEnding + '不一致 —— 由校务会最后定';
      if not OkPlan(PlanIdxOfKey(key)) then
        lblAdvice.Caption := lblAdvice.Caption + LineEnding +
          Format('但 laya 选的这一案最长排 %.1f 分、%s 才吃完，两条红线都破 —— 硬约束在前，仍按 %s 报。',
            [FMaxWait[PlanIdxOfKey(key)], Hhmm(FLastLeave[PlanIdxOfKey(key)]), FKey]);
    end;

  FPlan := PlanIdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaCanteenForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 排 %.1f 分、峰值 %.0f 人、最后 %s',
    [PlanName(FPlan), FMaxWait[FPlan], FPeakQ[FPlan], Hhmm(FLastLeave[FPlan])]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaCanteenForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 人 / %d 条 / 一人 %.0f 秒 / 吃 %.0f 分 / 错峰间隔 %.0f 分',
          [TOTAL, NGRP, SECPP * 60, EAT, BATCHGAP]));
        LogLine(Format('selftest  : ① 一起 20 窗 → 排 %.1f 分、峰值 %.0f 人、最后 %s（达标 %d）',
          [FMaxWait[0], FPeakQ[0], Hhmm(FLastLeave[0]), Ord(OkPlan(0))]));
        LogLine(Format('selftest  : ② 三批 20 窗 → 排 %.1f 分、峰值 %.0f 人、最后 %s（达标 %d）',
          [FMaxWait[1], FPeakQ[1], Hhmm(FLastLeave[1]), Ord(OkPlan(1))]));
        LogLine(Format('selftest  : ③ 三批 26 窗 → 排 %.1f 分、峰值 %.0f 人、最后 %s（达标 %d）',
          [FMaxWait[2], FPeakQ[2], Hhmm(FLastLeave[2]), Ord(OkPlan(2))]));
        LogLine(Format('selftest  : 本机 %s（成本 %.1f 万）', [FKey, FCost[PlanIdxOfKey(FKey)]]));
        FPlan := 0;
        Compute;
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

procedure TLayaCanteenForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'batch';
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

    LogLine(Format('start     : ①排 %.1f / ②排 %.1f / ③排 %.1f 分（本机 %s）',
      [FMaxWait[0], FMaxWait[1], FMaxWait[2], FKey]));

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

procedure TLayaCanteenForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaCanteenForm.FormDestroy(Sender: TObject);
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

procedure TLayaCanteenForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaCanteenForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
