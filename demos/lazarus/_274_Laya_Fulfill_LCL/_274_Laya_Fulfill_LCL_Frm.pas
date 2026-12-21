unit _274_Laya_Fulfill_LCL_Frm;
// ============================================================================
//  _274_Laya_Fulfill - 12000 flash-sale orders and the one stage that jams
//
//  An e-commerce warehouse takes 12000 orders on a promo day. Payment confirm,
//  wave creation, picking, packing, outbound scan, carrier pickup and first-mile
//  delivery each run at their own hourly capacity. Operations only know "we got
//  slammed today", not which stage jams, until when, or how many parcels slip to
//  the next day. Release everything at once and the pick floor drowns; release in
//  late waves and the last one misses the carrier's last truck.
//
//  Visual: a swimlane time chart. Seven lanes are seven stages, x axis is 0-64
//  hours. Each wave is a chain sloping down-right; the steeper the chain, the
//  worse the jam. The red vertical line is the 24:00 same-day cutoff - whichever
//  wave crosses it ships tomorrow.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); the source's dead
//  DrawLegend is kept for parity but the render path never calls it.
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
  NLANE = 7;
  NMAXB = 6;

  TN = 64.0;                    // time axis, 0 to 64 hours
  TOTAL_ORD = 12000;            // orders on the promo day

  GX0 = 64; GX1 = 498;
  GY0 = 104;
  LANEH = 42;                   // lane height
  GY1 = GY0 + NLANE * LANEH;    // 398

  CUTOFF = 24.0;                // same-day shipping cutoff, 24:00
  PICKUP_LIMIT = 22.0;          // last carrier truck, 22:00

type
  TLayaFulfillForm = class(TForm)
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

    FBatchCnt: array[0..NPLAN-1] of Integer;
    FBatchT: array[0..NPLAN-1, 0..NMAXB-1] of Double;    // wave release time
    FBatchQ: array[0..NPLAN-1, 0..NMAXB-1] of Integer;   // wave size
    FRate: array[0..NPLAN-1, 0..NLANE-1] of Double;      // per-plan stage speed
    FSegS, FSegE: array[0..NPLAN-1, 0..NMAXB-1, 0..NLANE-1] of Double;
    FEndAll: array[0..NPLAN-1, 0..NMAXB-1] of Double;    // when the wave clears
    FOnTime: array[0..NPLAN-1] of Double;                // same-day shipping, percent
    FNextDay: array[0..NPLAN-1] of Integer;              // parcels pushed overnight
    FLastPick: array[0..NPLAN-1] of Double;              // last pickup completion
    FLastDone: array[0..NPLAN-1] of Double;              // last full completion

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Simulate;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  LaneColor(const e: Integer): TColor;
    function  LaneNameOf(const e: Integer): string;
    function  HourStr(const h: Double): string;
    function  HourShort(const h: Double): string;
    function  XH(const h: Double): Integer;
    function  LaneTop(const e: Integer): Integer;
    procedure Render;
    procedure DrawLanes(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
    procedure DrawSide(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
  LayaFulfillForm: TLayaFulfillForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

function TLayaFulfillForm.LaneColor(const e: Integer): TColor;
begin
  case e of
    0: Result := MakeRGB(158, 146, 205);
    1: Result := MakeRGB(108, 150, 212);
    2: Result := MakeRGB(226, 148, 88);
    3: Result := MakeRGB(222, 190, 90);
    4: Result := MakeRGB(96, 180, 178);
    5: Result := MakeRGB(210, 118, 108);
  else
    Result := MakeRGB(118, 180, 140);
  end;
end;

function TLayaFulfillForm.LaneNameOf(const e: Integer): string;
const
  LANE_NAME: array[0..NLANE-1] of string = (
    '支付确认', '波次生成', '拣货', '打包', '出库扫描', '快递揽收', '首站派送');
begin
  Result := LANE_NAME[e];
end;

function TLayaFulfillForm.HourStr(const h: Double): string;
var
  hh, mm: Integer;
begin
  hh := Trunc(h);
  mm := Round((h - hh) * 60);
  if mm >= 60 then begin Inc(hh); mm := 0; end;
  if hh >= 48 then
    Result := Format('第 %d 天 %d:%2.2d', [hh div 24 + 1, hh mod 24, mm])
  else if hh >= 24 then
    Result := Format('次日 %d:%2.2d', [hh - 24, mm])
  else
    Result := Format('%d:%2.2d', [hh, mm]);
end;

function TLayaFulfillForm.HourShort(const h: Double): string;
var
  hh, mm: Integer;
begin
  hh := Trunc(h);
  mm := Round((h - hh) * 60);
  if mm >= 60 then begin Inc(hh); mm := 0; end;
  if hh >= 48 then
    Result := Format('第%d天%d:%2.2d', [hh div 24 + 1, hh mod 24, mm])
  else if hh >= 24 then
    Result := Format('次日%d:%2.2d', [hh - 24, mm])
  else
    Result := Format('%d:%2.2d', [hh, mm]);
end;

function TLayaFulfillForm.XH(const h: Double): Integer;
begin
  Result := GX0 + Round(h / TN * (GX1 - GX0));
end;

function TLayaFulfillForm.LaneTop(const e: Integer): Integer;
begin
  Result := GY0 + e * LANEH;
end;

procedure TLayaFulfillForm.SetupData;
var
  e: Integer;
begin
  // base speed, orders per hour
  for e := 0 to NLANE-1 do
    case e of
      0: FRate[0, e] := 6000;   // payment confirmation
      1: FRate[0, e] := 5000;   // wave creation
      2: FRate[0, e] := 450;    // picking, night shift at half strength
      3: FRate[0, e] := 600;    // packing
      4: FRate[0, e] := 1500;   // outbound scan
      5: FRate[0, e] := 800;    // carrier pickup
    else
      FRate[0, e] := 700;       // first-mile delivery
    end;

  // 1. one wave of 12000 at midnight
  FBatchCnt[0] := 1;
  FBatchT[0, 0] := 0;  FBatchQ[0, 0] := 12000;

  // 2. four waves of 3000, day shift picks at 900
  FBatchCnt[1] := 4;
  FBatchT[1, 0] := 0;   FBatchQ[1, 0] := 3000;
  FBatchT[1, 1] := 6;   FBatchQ[1, 1] := 3000;
  FBatchT[1, 2] := 12;  FBatchQ[1, 2] := 3000;
  FBatchT[1, 3] := 18;  FBatchQ[1, 3] := 3000;
  for e := 0 to NLANE-1 do FRate[1, e] := FRate[0, e];
  FRate[1, 2] := 900;
  FRate[1, 3] := 1200;

  // 3. six waves of 2000, early start plus a second dock, pickup at 1600
  FBatchCnt[2] := 6;
  FBatchT[2, 0] := 0;    FBatchQ[2, 0] := 2000;
  FBatchT[2, 1] := 3;    FBatchQ[2, 1] := 2000;
  FBatchT[2, 2] := 6;    FBatchQ[2, 2] := 2000;
  FBatchT[2, 3] := 9;    FBatchQ[2, 3] := 2000;
  FBatchT[2, 4] := 12;   FBatchQ[2, 4] := 2000;
  FBatchT[2, 5] := 14.5; FBatchQ[2, 5] := 2000;
  for e := 0 to NLANE-1 do FRate[2, e] := FRate[0, e];
  FRate[2, 2] := 900;
  FRate[2, 3] := 1200;
  FRate[2, 5] := 1600;
end;

procedure TLayaFulfillForm.Simulate;
var
  m, b, e: Integer;
  t, done, q, part: Double;
begin
  for m := 0 to NPLAN-1 do
    begin
      FOnTime[m] := 0;
      FNextDay[m] := 0;
      FLastPick[m] := 0;
      FLastDone[m] := 0;

      for b := 0 to FBatchCnt[m]-1 do
        begin
          t := FBatchT[m, b];
          for e := 0 to NLANE-1 do
            begin
              // queueing: this stage waits until the upstream one clears
              if t < 0 then t := 0;
              FSegS[m, b, e] := t;
              if FRate[m, e] > 0 then
                t := t + FBatchQ[m, b] / FRate[m, e];
              FSegE[m, b, e] := t;
            end;
          FEndAll[m, b] := t;

          if t > FLastDone[m] then FLastDone[m] := t;
          if FSegE[m, b, 5] > FLastPick[m] then FLastPick[m] := FSegE[m, b, 5];

          // same-day shipping: the part scanned before the 24:00 cutoff
          q := FBatchQ[m, b];
          if FSegE[m, b, 5] <= CUTOFF then
            done := q
          else if FSegS[m, b, 5] >= CUTOFF then
            done := 0
          else
            begin
              part := (CUTOFF - FSegS[m, b, 5]) / (FSegE[m, b, 5] - FSegS[m, b, 5]);
              if part < 0 then part := 0;
              if part > 1 then part := 1;
              done := q * part;
            end;
          FOnTime[m] := FOnTime[m] + done;
          FNextDay[m] := FNextDay[m] + Round(q - done);
        end;

      FOnTime[m] := FOnTime[m] / TOTAL_ORD * 100;
    end;

  FPlan := 2;
end;

procedure TLayaFulfillForm.PickLocal;
begin
  FKey := 'sixwave';
end;

function TLayaFulfillForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FOnTime[m] > 99.5) and (FLastPick[m] <= PICKUP_LIMIT);
end;

function TLayaFulfillForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 4 波 × 3000';
    2: Result := '③ 6 波 × 2000 + 双装车口';
  else
    Result := '① 0 点一次放开 12000';
  end;
end;

function TLayaFulfillForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'fourwave';
    2: Result := 'sixwave';
  else
    Result := 'single';
  end;
end;

function TLayaFulfillForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'fourwave' then Result := 1
  else if k = 'sixwave' then Result := 2
  else Result := 0;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaFulfillForm.Render;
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
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(10, 4, Format('%s  ·  当日发出 %.1f%%  ·  揽收最晚 %s  ·  隔日 %d 单',
    [PlanName(FPlan), FOnTime[FPlan], HourStr(FLastPick[FPlan]), FNextDay[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 25, '泳道图：七条泳道 = 七个环节，横轴 0~64 小时。每个波次是一条斜向链条，越斜越堵；冲出红线的波次隔日发。');

  FStage := 'lanes';
  DrawLanes(cv);
  FStage := 'side';
  DrawSide(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaFulfillForm.DrawLanes(const cv: TCanvas);
var
  m, b, e, x1, x2, y0, yh, xt: Integer;
  h: Double;
begin
  // lane background and names
  for e := 0 to NLANE-1 do
    begin
      y0 := LaneTop(e);
      if (e mod 2) = 0 then
        cv.Brush.Color := MakeRGB(250, 251, 252)
      else
        cv.Brush.Color := MakeRGB(244, 246, 249);
      cv.Brush.Style := bsSolid;
      cv.FillRect(Rect(GX0, y0, GX1, y0 + LANEH));
      cv.Brush.Style := bsClear;

      cv.Pen.Color := MakeRGB(224, 228, 234);
      cv.Pen.Width := 1;
      cv.MoveTo(GX0, y0 + LANEH);
      cv.LineTo(GX1, y0 + LANEH);

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := LaneColor(e);
      cv.TextOut(6, y0 + 12, LaneNameOf(e));

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(150, 154, 160);
      cv.TextOut(6, y0 + 26, Format('%.0f/h', [FRate[FPlan, e]]));
    end;

  // vertical grid every eight hours
  cv.Font.Size := 7;
  cv.Font.Style := [];
  for m := 0 to 8 do
    begin
      h := m * 8;
      xt := XH(h);
      cv.Pen.Color := MakeRGB(235, 238, 242);
      cv.Pen.Width := 1;
      cv.MoveTo(xt, GY0);
      cv.LineTo(xt, GY1);
      cv.Font.Color := MakeRGB(150, 154, 160);
      cv.TextOut(xt - 8, GY1 + 3, Format('%.0fh', [h]));
    end;

  // the 24:00 same-day cutoff
  xt := XH(CUTOFF);
  cv.Pen.Color := MakeRGB(212, 88, 80);
  cv.Pen.Width := 2;
  cv.MoveTo(xt, GY0 - 8);
  cv.LineTo(xt, GY1 + 2);
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(200, 76, 68);
  cv.TextOut(xt - 46, GY0 - 18, '24:00 当日发出截止');

  // the 22:00 last carrier truck
  xt := XH(PICKUP_LIMIT);
  cv.Pen.Color := MakeRGB(230, 160, 120);
  cv.Pen.Width := 1;
  cv.MoveTo(xt, LaneTop(5));
  cv.LineTo(xt, LaneTop(5) + LANEH);
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(200, 130, 90);
  cv.TextOut(256, LaneTop(5) + 14, '← 22:00 揽收末班车');

  // wave chains: slanted links first so each wave reads as one chain
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(146, 152, 166);
  cv.Pen.Width := 1;
  for b := 0 to FBatchCnt[FPlan]-1 do
    for e := 0 to NLANE-2 do
      begin
        x1 := XH(FSegE[FPlan, b, e]);
        x2 := XH(FSegS[FPlan, b, e+1]);
        if x1 > GX1 then Continue;
        if x1 < GX0 then x1 := GX0;
        if x2 > GX1 then x2 := GX1;
        cv.MoveTo(x1, LaneTop(e) + 5 + (LANEH - 12) div 2);
        cv.LineTo(x2, LaneTop(e+1) + 5 + (LANEH - 12) div 2);
      end;

  for b := 0 to FBatchCnt[FPlan]-1 do
    for e := 0 to NLANE-1 do
      begin
        y0 := LaneTop(e) + 5;
        yh := LANEH - 12;
        x1 := XH(FSegS[FPlan, b, e]);
        x2 := XH(FSegE[FPlan, b, e]);
        if x2 <= x1 then x2 := x1 + 2;
        if x1 > GX1 then Continue;

        cv.Brush.Style := bsSolid;
        cv.Brush.Color := LaneColor(e);
        cv.Pen.Color := clWhite;
        cv.Pen.Width := 1;
        cv.RoundRect(x1, y0, x2, y0 + yh, 4, 4);
        cv.Brush.Style := bsClear;

        // narrow blocks carry no label, wide ones show the wave number
        if (x2 - x1) > 26 then
          begin
            cv.Font.Size := 7;
            cv.Font.Style := [fsBold];
            cv.Font.Color := clWhite;
            cv.Brush.Style := bsClear;
            cv.TextOut(x1 + 3, y0 + 6, Format('#%d', [b + 1]));
          end;

        // anything crossing 24:00 gets a red outline
        if FSegE[FPlan, b, e] > CUTOFF then
          begin
            cv.Pen.Color := MakeRGB(212, 88, 80);
            cv.Pen.Width := 1;
            cv.Brush.Style := bsClear;
            cv.RoundRect(x1, y0, x2, y0 + yh, 4, 4);
          end;
      end;

  // frame
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(200, 205, 214);
  cv.Pen.Width := 1;
  cv.Rectangle(GX0, GY0, GX1, GY1);
end;

procedure TLayaFulfillForm.DrawLegend(const cv: TCanvas);
var
  e, x, y: Integer;
begin
  // kept for parity with the source, the render path does not call it
  x := GX0;
  y := GY1 + 18;
  cv.Font.Size := 7;
  cv.Font.Style := [];
  for e := 0 to NLANE-1 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := LaneColor(e);
      cv.Pen.Color := LaneColor(e);
      cv.FillRect(Rect(x, y + 2, x + 10, y + 10));
      cv.Brush.Style := bsClear;
      cv.Font.Color := MakeRGB(110, 114, 120);
      cv.TextOut(x + 13, y, LaneNameOf(e));
      Inc(x, 13 + Length(LaneNameOf(e)) * 11 + 10);
    end;
end;

procedure TLayaFulfillForm.DrawSide(const cv: TCanvas);
var
  b, x, y: Integer;
begin
  // right hand side: release, pickup and completion of each wave in this plan
  x := GX1 + 8;
  y := GY0;
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(90, 94, 100);
  cv.TextOut(x, y - 14, '本档 ' + IntToStr(FBatchCnt[FPlan]) + ' 个波次');

  cv.Font.Style := [];
  for b := 0 to FBatchCnt[FPlan]-1 do
    begin
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(x, y, Format('#%d %d 单', [b + 1, FBatchQ[FPlan, b]]));
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(130, 134, 140);
      cv.TextOut(x, y + 11, '放 ' + HourStr(FBatchT[FPlan, b]));
      if FSegE[FPlan, b, 5] <= CUTOFF then
        cv.Font.Color := MakeRGB(90, 150, 110)
      else
        cv.Font.Color := MakeRGB(200, 90, 80);
      cv.TextOut(x, y + 22, '揽收 ' + HourStr(FSegE[FPlan, b, 5]));
      cv.Font.Color := MakeRGB(150, 154, 160);
      cv.TextOut(x, y + 33, '走完 ' + Format('%.1fh', [FEndAll[FPlan, b]]));
      Inc(y, 46);
    end;
end;

procedure TLayaFulfillForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 414, '三种放单节奏：当日发出率（条越长越好，红线 100%）');

  x0 := 250;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 434 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round(FOnTime[m] / 100 * 130);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17));
      cv.Brush.Style := bsClear;

      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.TextOut(398, y0 + 1, Format('%.1f%% · 揽收 %s · 隔日 %d 单',
        [FOnTime[m], HourShort(FLastPick[m]), FNextDay[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := x0 + 130;
  cv.MoveTo(y0, 426);
  cv.LineTo(y0, 496);
end;

procedure TLayaFulfillForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 502, '结论：0 点一次放开，拣货只开夜班一半人手（450 单/h），12000 单要拣 26 小时，当日发出 0%。');
  cv.TextOut(14, 518, '4 波能拉平拣货，但末波 18 点才放开、揽收 800 单/h，要揽到次日 6:41 —— 3547 单隔日；6 波 + 双装车口，末波 21:42 揽完。');
  cv.TextOut(14, 534, '判据：当日发出率 100% 且 揽收最晚 ≤22:00 —— 只有 ③ 两条都过。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaFulfillForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f%%', [FOnTime[FPlan]]);
  lblV2.Caption := HourStr(FLastPick[FPlan]);
  lblV3.Caption := IntToStr(FNextDay[FPlan]) + ' 单';
  lblV4.Caption := Format('%.1f h', [FLastDone[FPlan]]);

  lblRule.Caption :=
    '为什么"早点放开早点干完"是错觉：' + LineEnding +
    '· 环节是串联的，前面塞满，后面只能干等；' + LineEnding +
    '· 0 点放开，拣货只开夜班一半人手，12000 单要拣 26 小时；' + LineEnding +
    '· 货堆在库里，揽收车来了没东西装，车走了货还在拣；' + LineEnding +
    '· 分波要卡在"揽收末班车"之前，最后一波放开越晚，越赶不上；' + LineEnding +
    '· 6 波 + 第二个装车口，把末波揽收从 5:30 拉到 21:28；' + LineEnding +
    '· 所以要比的不是"总产能"，是"最后一波能不能赶上末班车"。';
end;

procedure TLayaFulfillForm.SaveStatsCsv;
var
  sl: TStringList;
  m, b, e: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('plan,ontime_pct,lastpickup_h,nextday,lastdone_h');
    for m := 0 to NPLAN-1 do
      sl.Add(Format('%d,%.2f,%.3f,%d,%.3f',
        [m+1, FOnTime[m], FLastPick[m], FNextDay[m], FLastDone[m]]));
    sl.Add('#plan,batch,arrive_h,qty,seg_start,seg_end');
    for m := 0 to NPLAN-1 do
      for b := 0 to FBatchCnt[m]-1 do
        for e := 0 to NLANE-1 do
          sl.Add(Format('%d,%d,%.2f,%d,%s,%.3f,%.3f',
            [m+1, b+1, FBatchT[m, b], FBatchQ[m, b], LaneNameOf(e),
             FSegS[m, b, e], FSegE[m, b, e]]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaFulfillForm.SaveScreenshot;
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

procedure TLayaFulfillForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaFulfillForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaFulfillForm.AttachService;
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

procedure TLayaFulfillForm.AttachWork;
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

procedure TLayaFulfillForm.AttachDone;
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

procedure TLayaFulfillForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaFulfillForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'An e-commerce warehouse has to ship %d orders placed during a one-day flash sale. ' +
    'The line runs through seven stages in series: payment confirmation, wave creation, picking, ' +
    'packing, outbound scan, carrier pickup and first-mile delivery. Each stage has a fixed hourly ' +
    'capacity and picking is the bottleneck. Option one releases all orders at midnight in a single ' +
    'wave, when the picking crew is at half strength. Option two releases four waves of three ' +
    'thousand at 00:00, 06:00, 12:00 and 18:00 with the full day shift. Option three releases six ' +
    'waves of two thousand starting at 00:00 and every three hours, and opens a second carrier ' +
    'loading dock so pickup capacity rises to sixteen hundred orders per hour. ' +
    'Measured result: option one ships %.1f percent on the same day and the last wave leaves the ' +
    'dock at %.1f hours; option two ships %.1f percent and finishes pickup at %.1f hours; option ' +
    'three ships %.1f percent and finishes pickup at %.1f hours. ' +
    'The operations manager requires one hundred percent same-day shipment with the last carrier ' +
    'pickup completed before 22:00. ' +
    'Question: which release plan should the warehouse use?',
    [TOTAL_ORD, FOnTime[0], FLastPick[0], FOnTime[1], FLastPick[1],
     FOnTime[2], FLastPick[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the release plan for the flash-sale orders.');
  LayaChoiceOption(FQuestions.O['act'], 'single',
    'Release all orders in one wave at midnight, which floods the picking floor and leaves most ' +
    'parcels for the next day');
  LayaChoiceOption(FQuestions.O['act'], 'fourwave',
    'Release four waves of three thousand through the day, which levels picking but the last wave ' +
    'misses the carrier cutoff');
  LayaChoiceOption(FQuestions.O['act'], 'sixwave',
    'Release six smaller waves from midnight and add a second loading dock, which ships every ' +
    'order the same day before the cutoff');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 当日发出 %.1f%% / 揽收 %s / 隔日 %d（达标 %d）',
    [FKey, FOnTime[mi], HourStr(FLastPick[mi]), FNextDay[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在排这 7 个环节…）';
  TLayaBusy.Show(Self, '正在推演履约链路…', '7 环节 × 最多 6 波');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaFulfillForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaFulfillForm.AdviceDone;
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
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由运营最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaFulfillForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaFulfillForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 单 / 7 环节 / 当日截止 %.0f 点 / 揽收末班 %.0f 点',
          [TOTAL_ORD, CUTOFF, PICKUP_LIMIT]));
        for m := 0 to NPLAN-1 do
          LogLine(Format('selftest  : %s → 当日发出 %.1f%%，揽收最晚 %s，隔日 %d 单，走完 %.1fh（达标 %d）',
            [PlanName(m), FOnTime[m], HourStr(FLastPick[m]), FNextDay[m],
             FLastDone[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 2;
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

procedure TLayaFulfillForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'sixwave';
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
    Simulate;
    PickLocal;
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

    for m := 0 to NPLAN-1 do
      LogLine(Format('start     : %s → 当日发出 %.1f%% / 揽收 %s / 隔日 %d 单',
        [PlanName(m), FOnTime[m], HourStr(FLastPick[m]), FNextDay[m]]));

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

procedure TLayaFulfillForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaFulfillForm.FormDestroy(Sender: TObject);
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

procedure TLayaFulfillForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaFulfillForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
