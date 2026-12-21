unit _219_Laya_ColdDock_LCL_Frm;
// ============================================================================
//  _219_Laya_ColdDock_LCL - 冷库月台 · 八车货怎么排才不压车（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_219_Laya_ColdDock (VCL). Same four docks
//  (frozen / chilled / ambient / swing), same eight trucks, same half-hour snap
//  and the same 90-minute late rule.
//
//  Why this demo exists: a cold store has four loading docks - frozen, chilled,
//  ambient and one swing dock that needs 30 minutes of pre-cool when it changes
//  band. Eight trucks arrive in one day, each with a band, a handling time and a
//  priority flag. A planner with a paper grid makes two classic mistakes: he
//  puts a frozen truck on the ambient dock (the whole batch is reworked) or he
//  overlaps two trucks on one dock (the driver waits outside for hours). Here
//  the plan is a Gantt board: a truck bar can be dragged up/down to change dock
//  and left/right to change time, and the drop position is judged on the spot.
//
//  Files next to the exe:
//      _219_Laya_ColdDock_LCL_service.json / _run.log / _stats.csv
//      _219_Laya_ColdDock_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   auto-plan once, render, capture, save, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 470;            // Gantt board bitmap
  GX = 104; GY = 46;             // time axis origin
  GW = 512; GH = 384;            // axis width / four-row height
  HOURS = 14.0;                  // 0 - 14 h
  DOCK_N = 4;
  TRUCK_N = 8;
  ROW = 88;
  SNAP = 0.5;                    // half hour snap
  LATE_MIN = 90;                 // waiting longer than this counts as late

  D_FROZEN = 0;
  D_CHILL = 1;
  D_AMBIENT = 2;
  D_SWING = 3;                   // swing dock: 0.5 h pre-cool per band change

type
  TTruck = record
    Id: string;
    Arr: Double;                  // arrival time, hours
    Dur: Double;                  // handling time, hours
    Temp: Integer;                // temperature band
    Prio: Integer;                // 1 = urgent
    Tons: Double;
    Dock: Integer;                // -1 = not planned
    Start: Double;
  end;

  TLayaColdDockForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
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
    lblCap5: TLabel;
    lblV5: TLabel;
    btnAuto: TButton;
    btnBusy: TButton;
    btnReset: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnBusyClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FBoard: TBitmap;
    FTrucks: array[0..TRUCK_N - 1] of TTruck;
    FPlan: array[0..TRUCK_N - 1] of TTruck;   // the planner's hand-made plan
    FDockTemp: array[0..DOCK_N - 1] of Integer;
    FDragging: Boolean;
    FDragIdx: Integer;
    FDragOff: Double;
    FDragOld: TTruck;
    FRejects: Integer;
    FBusyDay: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest,
      FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    FLastWhy: string;
    procedure LayoutAll;
    procedure LoadDay(const Busy: Boolean);
    procedure AutoPlan;
    procedure ResetToManual;
    function XT(const t: Double): Integer;
    function YT(const d: Integer): Integer;
    function DockAt(const y: Integer): Integer;
    function TruckAt(const x, y: Integer): Integer;
    function CanPlace(const i, dockNo: Integer; const start: Double;
      out why: string): Boolean;
    function WaitMin(const i: Integer): Integer;
    function Violations: Integer;
    function Unplaced: Integer;
    function LateCount: Integer;
    function AvgWaitMin: Double;
    function UtilPct: Double;
    function LocalKey: string;
    function VerdictText: string;
    procedure Render;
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
  end;

var
  LayaColdDockForm: TLayaColdDockForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E2E4E8);
  CL_BAR_F = TColor($00D08A3C);     // frozen (blue)
  CL_BAR_C = TColor($00B0C040);     // chilled (cyan)
  CL_BAR_A = TColor($0080A060);     // ambient (grey green)

{ --------------------------------------------------------------- helpers --- }

function TLayaColdDockForm.XT(const t: Double): Integer;
begin
  Result := GX + Round(t / HOURS * GW);
end;

function TLayaColdDockForm.YT(const d: Integer): Integer;
begin
  Result := GY + d * ROW;
end;

function TLayaColdDockForm.DockAt(const y: Integer): Integer;
begin
  Result := (y - GY) div ROW;
  if Result < 0 then Result := 0;
  if Result > DOCK_N - 1 then Result := DOCK_N - 1;
end;

function TLayaColdDockForm.TruckAt(const x, y: Integer): Integer;
var
  i, d, x1, x2: Integer;
begin
  Result := -1;
  d := DockAt(y);
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock = d then
      begin
        x1 := XT(FTrucks[i].Start);
        x2 := XT(FTrucks[i].Start + FTrucks[i].Dur);
        if (x >= x1) and (x <= x2) and
           (y >= YT(d) + 8) and (y <= YT(d) + ROW - 8) then
          begin
            Result := i;
            Exit;
          end;
      end;
end;

function TLayaColdDockForm.WaitMin(const i: Integer): Integer;
begin
  if FTrucks[i].Dock < 0 then
    Result := 9999
  else
    Result := Round((FTrucks[i].Start - FTrucks[i].Arr) * 60);
end;

function TLayaColdDockForm.Violations: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock >= 0 then
      if (FDockTemp[FTrucks[i].Dock] <> D_SWING) and
         (FDockTemp[FTrucks[i].Dock] <> FTrucks[i].Temp) then
        Inc(Result);
end;

function TLayaColdDockForm.Unplaced: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock < 0 then Inc(Result);
end;

function TLayaColdDockForm.LateCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to TRUCK_N - 1 do
    if (FTrucks[i].Dock >= 0) and (WaitMin(i) > LATE_MIN) then Inc(Result);
end;

function TLayaColdDockForm.AvgWaitMin: Double;
var
  i, n: Integer;
  s: Double;
begin
  s := 0;
  n := 0;
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock >= 0 then
      begin
        s := s + WaitMin(i);
        Inc(n);
      end;
  if n = 0 then Result := 0 else Result := s / n;
end;

function TLayaColdDockForm.UtilPct: Double;
var
  i: Integer;
  s: Double;
begin
  s := 0;
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock >= 0 then s := s + FTrucks[i].Dur;
  Result := s / (DOCK_N * HOURS) * 100;
end;

function TLayaColdDockForm.LocalKey: string;
begin
  if (Violations > 0) or (Unplaced > 0) or (LateCount > 0) then
    Result := 'replan'
  else
    Result := 'release';
end;

function TLayaColdDockForm.VerdictText: string;
begin
  if Unplaced > 0 then
    Result := Format('不能发车：还有 %d 车没排完', [Unplaced])
  else if Violations > 0 then
    Result := Format('不能发车：%d 车温度带对不上', [Violations])
  else if LateCount > 0 then
    Result := Format('可以发，但 %d 车等超过 %d 分钟', [LateCount, LATE_MIN])
  else
    Result := '可以发车：温度全对、没有撞台';
end;

function TLayaColdDockForm.CanPlace(const i, dockNo: Integer; const start: Double;
  out why: string): Boolean;
var
  j: Integer;
begin
  Result := False;
  why := '';
  if (FDockTemp[dockNo] <> D_SWING) and (FDockTemp[dockNo] <> FTrucks[i].Temp) then
    begin
      why := '温度带不匹配';
      Exit;
    end;
  if start < 0 then
    begin
      why := '排到昨天去了';
      Exit;
    end;
  for j := 0 to TRUCK_N - 1 do
    if (j <> i) and (FTrucks[j].Dock = dockNo) then
      if (start < FTrucks[j].Start + FTrucks[j].Dur - 0.01) and
         (start + FTrucks[i].Dur > FTrucks[j].Start + 0.01) then
        begin
          why := '该时段已被 ' + FTrucks[j].Id + ' 占用';
          Exit;
        end;
  Result := True;
end;

procedure TLayaColdDockForm.LoadDay(const Busy: Boolean);
var
  i: Integer;
begin
  FBusyDay := Busy;
  FDockTemp[0] := D_FROZEN;
  FDockTemp[1] := D_CHILL;
  FDockTemp[2] := D_AMBIENT;
  FDockTemp[3] := D_SWING;

  if not Busy then
    begin
      FTrucks[0].Id := 'T-101'; FTrucks[0].Arr := 3.0; FTrucks[0].Dur := 1.5; FTrucks[0].Temp := D_FROZEN;  FTrucks[0].Prio := 1; FTrucks[0].Tons := 12;
      FTrucks[1].Id := 'T-102'; FTrucks[1].Arr := 3.5; FTrucks[1].Dur := 1.0; FTrucks[1].Temp := D_CHILL;   FTrucks[1].Prio := 0; FTrucks[1].Tons := 8;
      FTrucks[2].Id := 'T-103'; FTrucks[2].Arr := 4.0; FTrucks[2].Dur := 1.5; FTrucks[2].Temp := D_AMBIENT; FTrucks[2].Prio := 0; FTrucks[2].Tons := 15;
      FTrucks[3].Id := 'T-104'; FTrucks[3].Arr := 4.0; FTrucks[3].Dur := 2.0; FTrucks[3].Temp := D_FROZEN;  FTrucks[3].Prio := 0; FTrucks[3].Tons := 20;
      FTrucks[4].Id := 'T-105'; FTrucks[4].Arr := 5.5; FTrucks[4].Dur := 1.5; FTrucks[4].Temp := D_CHILL;   FTrucks[4].Prio := 1; FTrucks[4].Tons := 9;
      FTrucks[5].Id := 'T-106'; FTrucks[5].Arr := 8.0; FTrucks[5].Dur := 1.0; FTrucks[5].Temp := D_FROZEN;  FTrucks[5].Prio := 0; FTrucks[5].Tons := 6;
      FTrucks[6].Id := 'T-107'; FTrucks[6].Arr := 5.0; FTrucks[6].Dur := 2.0; FTrucks[6].Temp := D_AMBIENT; FTrucks[6].Prio := 0; FTrucks[6].Tons := 18;
      FTrucks[7].Id := 'T-108'; FTrucks[7].Arr := 6.0; FTrucks[7].Dur := 1.5; FTrucks[7].Temp := D_CHILL;   FTrucks[7].Prio := 0; FTrucks[7].Tons := 11;
    end
  else
    begin
      FTrucks[0].Id := 'T-201'; FTrucks[0].Arr := 1.0; FTrucks[0].Dur := 1.5; FTrucks[0].Temp := D_FROZEN;  FTrucks[0].Prio := 1; FTrucks[0].Tons := 12;
      FTrucks[1].Id := 'T-202'; FTrucks[1].Arr := 1.5; FTrucks[1].Dur := 1.0; FTrucks[1].Temp := D_CHILL;   FTrucks[1].Prio := 0; FTrucks[1].Tons := 8;
      FTrucks[2].Id := 'T-203'; FTrucks[2].Arr := 2.0; FTrucks[2].Dur := 1.5; FTrucks[2].Temp := D_AMBIENT; FTrucks[2].Prio := 0; FTrucks[2].Tons := 15;
      FTrucks[3].Id := 'T-204'; FTrucks[3].Arr := 2.0; FTrucks[3].Dur := 2.0; FTrucks[3].Temp := D_FROZEN;  FTrucks[3].Prio := 0; FTrucks[3].Tons := 20;
      FTrucks[4].Id := 'T-205'; FTrucks[4].Arr := 2.5; FTrucks[4].Dur := 1.5; FTrucks[4].Temp := D_CHILL;   FTrucks[4].Prio := 1; FTrucks[4].Tons := 9;
      FTrucks[5].Id := 'T-206'; FTrucks[5].Arr := 3.0; FTrucks[5].Dur := 1.0; FTrucks[5].Temp := D_FROZEN;  FTrucks[5].Prio := 0; FTrucks[5].Tons := 6;
      FTrucks[6].Id := 'T-207'; FTrucks[6].Arr := 3.5; FTrucks[6].Dur := 2.0; FTrucks[6].Temp := D_AMBIENT; FTrucks[6].Prio := 0; FTrucks[6].Tons := 18;
      FTrucks[7].Id := 'T-208'; FTrucks[7].Arr := 4.0; FTrucks[7].Dur := 1.5; FTrucks[7].Temp := D_CHILL;   FTrucks[7].Prio := 0; FTrucks[7].Tons := 11;
    end;
  for i := 0 to TRUCK_N - 1 do
    begin
      FTrucks[i].Dock := -1;
      FTrucks[i].Start := 0;
    end;
end;

procedure TLayaColdDockForm.ResetToManual;
var
  i: Integer;
begin
  FDragging := False;
  FRejects := 0;
  // The planner's hand-made plan: a frozen truck on the ambient dock and two
  // pairs of chilled trucks overlapping in time.
  for i := 0 to TRUCK_N - 1 do FTrucks[i] := FPlan[i];
end;

procedure TLayaColdDockForm.AutoPlan;
var
  order: array[0..TRUCK_N - 1] of Integer;
  i, j, k, best, tmp: Integer;
  dockFree, lastT: array[0..DOCK_N - 1] of Double;
  t, bestT: Double;
  why: string;
begin
  // Reset the plan, then order the trucks: urgent first, then by arrival.
  for i := 0 to TRUCK_N - 1 do
    begin
      order[i] := i;
      FTrucks[i].Dock := -1;
    end;
  for i := 1 to TRUCK_N - 1 do
    begin
      tmp := order[i];
      j := i - 1;
      while (j >= 0) and
            ((FTrucks[order[j]].Arr > FTrucks[tmp].Arr) or
             ((FTrucks[order[j]].Arr = FTrucks[tmp].Arr) and
              (FTrucks[order[j]].Prio < FTrucks[tmp].Prio))) do
        begin
          order[j + 1] := order[j];
          Dec(j);
        end;
      order[j + 1] := tmp;
    end;
  for k := 0 to DOCK_N - 1 do
    begin
      dockFree[k] := 0;
      lastT[k] := -1;
    end;

  for k := 0 to TRUCK_N - 1 do
    begin
      i := order[k];
      best := -1;
      bestT := 1E9;
      for j := 0 to DOCK_N - 1 do
        begin
          if (FDockTemp[j] <> D_SWING) and (FDockTemp[j] <> FTrucks[i].Temp) then Continue;
          t := Max(FTrucks[i].Arr, dockFree[j]);
          if (FDockTemp[j] = D_SWING) and (lastT[j] >= 0) and (lastT[j] <> FTrucks[i].Temp) then
            t := t + 0.5;                 // swing dock band change: 0.5 h pre-cool
          t := Ceil(t / SNAP) * SNAP;
          if (t < bestT - 0.001) or
             ((Abs(t - bestT) <= 0.001) and (best >= 0) and
              (FDockTemp[best] = D_SWING) and (FDockTemp[j] <> D_SWING)) then
            begin
              bestT := t;
              best := j;
            end;
        end;
      if best < 0 then Continue;
      FTrucks[i].Dock := best;
      FTrucks[i].Start := bestT;
      dockFree[best] := bestT + FTrucks[i].Dur;
      lastT[best] := FTrucks[i].Temp;
    end;

  // Re-check: the automatic planner must not leave a conflict behind.
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock >= 0 then
      if not CanPlace(i, FTrucks[i].Dock, FTrucks[i].Start, why) then
        LogLine('auto check : ' + FTrucks[i].Id + ' 冲突（' + why + '）');
end;

{ --------------------------------------------------------------- drawing --- }

procedure TLayaColdDockForm.Render;
var
  i, d, x1, x2, y, hh, h: Integer;
  r: TRect;
  s: string;
begin
  if FBoard = nil then Exit;
  with FBoard.Canvas do
    begin
      Brush.Color := clWhite;
      Brush.Style := bsSolid;
      FillRect(Rect(0, 0, PW, PH));

      Font.Name := 'Microsoft YaHei UI';
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(4, 6, '月台');

      // Hour grid.
      for h := 0 to Trunc(HOURS) do
        begin
          x1 := XT(h);
          Pen.Color := CL_GRID;
          Pen.Width := 1;
          MoveTo(x1, GY - 8);
          LineTo(x1, GY + GH);
          if h mod 2 = 0 then
            begin
              Font.Color := CL_MUTE;
              TextOut(x1 - 8, 24, Format('%d时', [h]));
            end;
        end;

      // Dock rows.
      for d := 0 to DOCK_N - 1 do
        begin
          y := YT(d);
          Pen.Color := TColor($00D8DADD);
          Pen.Width := 1;
          MoveTo(4, y + ROW - 1);
          LineTo(PW - 4, y + ROW - 1);
          Font.Size := 9;
          Font.Color := CL_INK;
          if FDockTemp[d] = D_SWING then
            s := Format('D%d 通用', [d + 1])
          else if FDockTemp[d] = D_FROZEN then
            s := Format('D%d 冷冻', [d + 1])
          else if FDockTemp[d] = D_CHILL then
            s := Format('D%d 冷藏', [d + 1])
          else
            s := Format('D%d 常温', [d + 1]);
          TextOut(6, y + 26, s);
          Font.Size := 7;
          Font.Color := CL_MUTE;
          if FDockTemp[d] = D_FROZEN then TextOut(6, y + 46, '-18 ℃')
          else if FDockTemp[d] = D_CHILL then TextOut(6, y + 46, '0~4 ℃')
          else if FDockTemp[d] = D_AMBIENT then TextOut(6, y + 46, '常温')
          else TextOut(6, y + 46, '切温 +0.5h');
        end;

      // First pass: the arrival -> start waiting line, under the bars.
      for i := 0 to TRUCK_N - 1 do
        if FTrucks[i].Dock >= 0 then
          begin
            d := FTrucks[i].Dock;
            y := YT(d) + 8;
            hh := ROW - 16;
            x1 := XT(FTrucks[i].Start);
            Pen.Color := TColor($00B0B4BC);
            Pen.Width := 2;
            if XT(FTrucks[i].Arr) < x1 - 2 then
              begin
                MoveTo(XT(FTrucks[i].Arr), y + hh div 2);
                LineTo(x1 - 1, y + hh div 2);
              end;
          end;

      // Second pass: the truck bars.
      for i := 0 to TRUCK_N - 1 do
        if FTrucks[i].Dock >= 0 then
          begin
            d := FTrucks[i].Dock;
            y := YT(d) + 8;
            hh := ROW - 16;
            x1 := XT(FTrucks[i].Start);
            x2 := XT(FTrucks[i].Start + FTrucks[i].Dur);
            if x2 - x1 < 8 then x2 := x1 + 8;

            r := Rect(x1 + 1, y, x2 - 1, y + hh);
            if FTrucks[i].Temp = D_FROZEN then Brush.Color := CL_BAR_F
            else if FTrucks[i].Temp = D_CHILL then Brush.Color := CL_BAR_C
            else Brush.Color := CL_BAR_A;
            Brush.Style := bsSolid;
            FillRect(r);

            // Temperature band mismatch: red frame plus hatching.
            if (FDockTemp[d] <> D_SWING) and (FDockTemp[d] <> FTrucks[i].Temp) then
              begin
                Pen.Color := CL_BAD;
                Pen.Width := 2;
                FrameRect(r);
                Pen.Width := 1;
                x1 := r.Left;
                while x1 < r.Right do
                  begin
                    MoveTo(x1, r.Bottom);
                    LineTo(Min(x1 + hh, r.Right), r.Top);
                    Inc(x1, 10);
                  end;
              end;

            // Waiting too long: red top stripe.
            if WaitMin(i) > LATE_MIN then
              begin
                Brush.Color := CL_BAD;
                FillRect(Rect(r.Left, r.Top, r.Right, r.Top + 3));
              end;

            // Labels.
            Pen.Color := clWhite;
            Font.Color := clWhite;
            Font.Size := 8;
            if (r.Right - r.Left) > 52 then
              TextOut(r.Left + 4, r.Top + 6, FTrucks[i].Id)
            else
              TextOut(r.Left + 2, r.Top + 6, FTrucks[i].Id);
            if (r.Right - r.Left) > 74 then
              begin
                Font.Size := 7;
                TextOut(r.Left + 4, r.Top + 22,
                  Format('%.0ft · %.1f-%.1f', [FTrucks[i].Tons, FTrucks[i].Start,
                    FTrucks[i].Start + FTrucks[i].Dur]));
              end;
            if (FTrucks[i].Prio = 1) and ((r.Right - r.Left) > 62) then
              begin
                Font.Size := 7;
                Font.Color := clWhite;
                TextOut(r.Right - 18, r.Bottom - 15, '急');
              end;
          end;

      // Legend.
      y := GY + GH + 12;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      Brush.Color := CL_BAR_F;
      FillRect(Rect(8, y + 2, 26, y + 12));
      Brush.Color := clWhite;
      TextOut(30, y, '冷冻');
      Brush.Color := CL_BAR_C;
      FillRect(Rect(70, y + 2, 88, y + 12));
      Brush.Color := clWhite;
      TextOut(92, y, '冷藏');
      Brush.Color := CL_BAR_A;
      FillRect(Rect(132, y + 2, 150, y + 12));
      Brush.Color := clWhite;
      TextOut(154, y, '常温');
      Brush.Color := clWhite;
      TextOut(196, y, '灰线 = 到货后等的时间 · 红斜线 = 温度带对不上 · 车顶红线 = 等超 90 分钟');
    end;
  if imgBoard <> nil then imgBoard.Picture.Assign(FBoard);
end;

procedure TLayaColdDockForm.UpdateKpi;
var
  late, viol, unp: Integer;
begin
  late := LateCount;
  viol := Violations;
  unp := Unplaced;
  lblV1.Caption := Format('%d / %d 车已排', [TRUCK_N - unp, TRUCK_N]);
  lblV2.Caption := Format('%.0f 分钟', [AvgWaitMin]);
  lblV3.Caption := Format('%d 车（> %d 分钟）', [late, LATE_MIN]);
  lblV4.Caption := Format('%d 处', [viol]);
  lblV5.Caption := VerdictText;
  if (viol = 0) and (late = 0) and (unp = 0) then
    lblV5.Font.Color := CL_GOOD
  else
    lblV5.Font.Color := CL_BAD;
  lblCap3.Caption := Format('等超 %d 分钟的车', [LATE_MIN]);
  lblCap4.Caption := '温度违规（冷冻排到常温台）';
end;

{ ------------------------------------------------------------ drag a bar --- }

procedure TLayaColdDockForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if Button <> mbLeft then Exit;
  i := TruckAt(X, Y);
  if i < 0 then Exit;
  FDragIdx := i;
  FDragOld := FTrucks[i];
  // Keep the grab offset so the bar does not jump to the cursor.
  FDragOff := (X - GX) / GW * HOURS - FTrucks[i].Start;
  FDragging := True;
end;

procedure TLayaColdDockForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i, d: Integer;
  t: Double;
  why: string;
begin
  if not FDragging then Exit;
  i := FDragIdx;
  if i < 0 then Exit;
  d := DockAt(Y);
  t := (X - GX) / GW * HOURS - FDragOff;
  t := Round(t / SNAP) * SNAP;
  if t < 0 then t := 0;
  if t + FTrucks[i].Dur > HOURS then t := HOURS - FTrucks[i].Dur;
  FTrucks[i].Dock := d;
  FTrucks[i].Start := t;
  FLastWhy := '';
  Render;
  if not CanPlace(i, d, t, why) then FLastWhy := why;
end;

procedure TLayaColdDockForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, tgtDock: Integer;
  tgtStart: Double;
  why: string;
begin
  if not FDragging then Exit;
  FDragging := False;
  i := FDragIdx;
  if i < 0 then Exit;
  tgtDock := FTrucks[i].Dock;
  tgtStart := FTrucks[i].Start;
  if not CanPlace(i, tgtDock, tgtStart, why) then
    begin
      Inc(FRejects);
      FTrucks[i] := FDragOld;
      LogLine(Format('drag deny  : %s 不能放 D%d %.1f 时 —— %s（已退回 D%d）',
        [FTrucks[i].Id, tgtDock + 1, tgtStart, why, FDragOld.Dock + 1]));
      lblAdvice.Caption := '放不下：' + why + LineEnding + '已经退回去了。试试同温度的台，或往后挪。';
    end
  else
    begin
      LogLine(Format('drag       : %s → D%d %.1f–%.1f 时，等 %d 分钟',
        [FTrucks[i].Id, FTrucks[i].Dock + 1, FTrucks[i].Start,
         FTrucks[i].Start + FTrucks[i].Dur, WaitMin(i)]));
      lblAdvice.Caption := '放下了：' + FTrucks[i].Id + ' 在 D' +
        IntToStr(FTrucks[i].Dock + 1) + '，等 ' + IntToStr(WaitMin(i)) + ' 分钟。';
    end;
  Render;
  UpdateKpi;
end;

{ --------------------------------------------------------------- buttons --- }

procedure TLayaColdDockForm.btnAutoClick(Sender: TObject);
var
  i: Integer;
begin
  AutoPlan;
  Render;
  UpdateKpi;
  LogLine(Format('auto plan  : 急件优先 + 温度匹配 → 平均等 %.0f 分钟、违规 %d、超时 %d',
    [AvgWaitMin, Violations, LateCount]));
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock >= 0 then
      LogLine(Format('  %s  D%d  %.1f–%.1f  等 %d 分 %s',
        [FTrucks[i].Id, FTrucks[i].Dock + 1, FTrucks[i].Start,
         FTrucks[i].Start + FTrucks[i].Dur, WaitMin(i),
         IfThen(FTrucks[i].Prio = 1, '（急）', '')]));
end;

procedure TLayaColdDockForm.btnBusyClick(Sender: TObject);
begin
  LoadDay(not FBusyDay);
  ResetToManual;
  Render;
  UpdateKpi;
  if FBusyDay then
    LogLine('day        : 换成忙日（8:00 前挤进 8 车，四个台不够用）')
  else
    LogLine('day        : 换成常规日');
end;

procedure TLayaColdDockForm.btnResetClick(Sender: TObject);
begin
  ResetToManual;
  Render;
  UpdateKpi;
  LogLine(Format('reset      : 回到排程员的手工原排（违规 %d、撞台 %d）',
    [Violations, FRejects]));
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaColdDockForm.AttachService;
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

procedure TLayaColdDockForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := '';
  ok := False;
  try
    if FClient.Connect then
      ok := True
    else if FManager <> nil then
      ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaColdDockForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok  : ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaColdDockForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaColdDockForm.btnAdviceClick(Sender: TObject);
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
    'Cold-store dock plan for one day. Four docks: frozen, chilled, ambient, ' +
    'and one swing dock that needs 30 minutes of pre-cool when switching bands. ' +
    'Eight trucks planned; average driver wait %.0f minutes, %d trucks waiting over ' +
    '%d minutes, %d temperature violations, %d trucks unassigned. ' +
    'Question: release or replan?',
    [AvgWaitMin, LateCount, LATE_MIN, Violations, Unplaced]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide whether this dock plan can be released.');
  LayaChoiceOption(FQuestions.O['disposition'], 'release', 'Release the plan to the docks');
  LayaChoiceOption(FQuestions.O['disposition'], 'replan', 'Re-plan before releasing');

  LogLine(Format('advice     : local=%s（等 %.0f 分 / 违规 %d / 超时 %d）',
    [LocalKey, AvgWaitMin, Violations, LateCount]));
  lblAdvice.Caption := '（laya 正在看这版排程…）';
  TLayaBusy.Show(Self, '正在判能不能发车…', '模型看等待与温度违规');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaColdDockForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaColdDockForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := '';
  p := 0;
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
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以甘特板上算出来的等待和违规为准。' + LineEnding +
      '排程单上写的是时段和台号，模型没看过板。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaColdDockForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('day|%s', [IfThen(FBusyDay, 'busy', 'normal')]));
    sl.Add(Format('planned|%d', [TRUCK_N - Unplaced]));
    sl.Add(Format('avg_wait_min|%.0f', [AvgWaitMin]));
    sl.Add(Format('late|%d', [LateCount]));
    sl.Add(Format('violations|%d', [Violations]));
    sl.Add(Format('util_pct|%.1f', [UtilPct]));
    sl.Add(Format('rejects|%d', [FRejects]));
    for i := 0 to TRUCK_N - 1 do
      sl.Add(Format('truck|%s|D%d|%.1f|%.1f|%d',
        [FTrucks[i].Id, FTrucks[i].Dock + 1, FTrucks[i].Start,
         FTrucks[i].Start + FTrucks[i].Dur, WaitMin(i)]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaColdDockForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaColdDockForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaColdDockForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      btnAutoClick(nil);
      Render;
      UpdateKpi;
      LogLine(Format('selftest   : %d 车全部排完，平均等 %.0f 分钟，违规 %d，超时 %d，月台利用率 %.0f%%',
        [TRUCK_N - Unplaced, AvgWaitMin, Violations, LateCount, UtilPct]));
      Update;
      Application.ProcessMessages;
      LayaAuditLayout(Self, FBaseName, 1040);
      SaveScreenshot;
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------- form --- }

procedure TLayaColdDockForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FDragging := False;
  FDragIdx := -1;
  FRejects := 0;
  FBusyDay := False;

  FBoard := TBitmap.Create;
  FBoard.SetSize(PW, PH);

  LayoutAll;
  LoadDay(False);
  // Hand-made plan: frozen truck on the ambient dock, two chilled trucks overlap.
  for i := 0 to TRUCK_N - 1 do FPlan[i] := FTrucks[i];
  FPlan[0].Dock := 2; FPlan[0].Start := 3.0;      // T-101 frozen -> ambient (violation)
  FPlan[1].Dock := 1; FPlan[1].Start := 3.5;
  FPlan[2].Dock := 2; FPlan[2].Start := 5.0;
  FPlan[3].Dock := 0; FPlan[3].Start := 5.0;
  FPlan[4].Dock := 1; FPlan[4].Start := 4.5;
  FPlan[5].Dock := 0; FPlan[5].Start := 6.0;      // overlaps T-104
  FPlan[6].Dock := 2; FPlan[6].Start := 9.0;
  FPlan[7].Dock := 1; FPlan[7].Start := 5.5;      // overlaps T-105
  for i := 0 to TRUCK_N - 1 do FTrucks[i] := FPlan[i];

  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine('dock       : D1 冷冻 / D2 冷藏 / D3 常温 / D4 通用（切温 +0.5h），0–14 时');
  LogLine(Format('manual     : 手工原排 %d 车，违规 %d 处，撞台 2 处',
    [TRUCK_N, Violations]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaColdDockForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaColdDockForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FBoard);
  FreeAndNil(FLog);
end;

procedure TLayaColdDockForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaColdDockForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
