unit Laya_ColdDock_Frm;
// ============================================================================
//  _219_Laya_ColdDock - 冷库月台 · 八车货怎么排才不压车（VCL）
//
//  Why this demo exists: 冷库有四个装卸月台（冷冻 / 冷藏 / 常温 / 可切温的通用台），
//  一天来八车货，每车有温度带、装卸时长、急件标记。排程员拿张纸画格子，
//  常犯两种错：把冷冻车排到常温台（整批货返工），或者两台车的时段撞在一起
//  （司机在门口等两小时）。这里把排程画成甘特板：车次条可以上下换月台、
//  左右改时间，落位当场判"这个台能不能接这个温"、"这段时间有没有人占"。
//
//  Files next to the exe:
//      _219_Laya_ColdDock_service.json
//      _219_Laya_ColdDock_run.log
//      _219_Laya_ColdDock_stats.csv
//      _219_Laya_ColdDock_screen.png
//
//  Command line: -selftest  自动排一遍、出图、截图、退出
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
  PW = 640; PH = 470;            // 甘特位图
  GX = 104; GY = 46;             // 时间轴原点
  GW = 512; GH = 384;            // 时间轴宽 / 四行总高
  HOURS = 14.0;                  // 0–14 时
  DOCK_N = 4;
  TRUCK_N = 8;
  ROW = 88;
  SNAP = 0.5;                    // 半小时吸附
  LATE_MIN = 90;                 // 等超过 90 分钟记"超时"

  D_FROZEN = 0;
  D_CHILL = 1;
  D_AMBIENT = 2;
  D_SWING = 3;                   // 通用台（可切温，切一次 0.5 h）

type
  TTruck = record
    Id: string;
    Arr: Double;                 // 到货时刻（h）
    Dur: Double;                 // 装卸时长（h）
    Temp: Integer;               // 温度带
    Prio: Integer;               // 1 = 急件
    Tons: Double;
    Dock: Integer;               // -1 = 未排
    Start: Double;
  end;

  TLayaColdDockForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FPlan: array[0..TRUCK_N - 1] of TTruck;    // "人工原排"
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    FLastWhy: string;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnAuto, btnBusy, btnReset, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure LoadDay(Busy: Boolean);
    procedure AutoPlan;
    procedure ResetToManual;
    function  XT(const t: Double): Integer;
    function  YT(const d: Integer): Integer;
    function  DockAt(const y: Integer): Integer;
    function  TruckAt(const x, y: Integer): Integer;
    function  CanPlace(const i, dock: Integer; const start: Double; out why: string): Boolean;
    function  WaitMin(const i: Integer): Integer;
    function  Violations: Integer;
    function  Unplaced: Integer;
    function  LateCount: Integer;
    function  AvgWaitMin: Double;
    function  UtilPct: Double;
    function  LocalKey: string;
    function  VerdictText: string;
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
  end;

var
  LayaColdDockForm: TLayaColdDockForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E2E4E8;
  CL_BAR_F = $00D08A3C;      // 冷冻（蓝）
  CL_BAR_C = $00B0C040;      // 冷藏（青）
  CL_BAR_A = $0080A060;      // 常温（灰绿）
  CL_SWING = $00D0C080;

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
  s := 0; n := 0;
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

function TLayaColdDockForm.CanPlace(const i, dock: Integer; const start: Double;
  out why: string): Boolean;
var
  j: Integer;
begin
  Result := False;
  why := '';
  if (FDockTemp[dock] <> D_SWING) and (FDockTemp[dock] <> FTrucks[i].Temp) then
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
    if (j <> i) and (FTrucks[j].Dock = dock) then
      if (start < FTrucks[j].Start + FTrucks[j].Dur - 0.01) and
         (start + FTrucks[i].Dur > FTrucks[j].Start + 0.01) then
        begin
          why := '该时段已被 ' + FTrucks[j].Id + ' 占用';
          Exit;
        end;
  Result := True;
end;

procedure TLayaColdDockForm.LoadDay(Busy: Boolean);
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
  // 排程员的手工原排：冷冻车放到常温台，两台冷藏车时段撞车
  for i := 0 to TRUCK_N - 1 do FTrucks[i] := FPlan[i];
end;

procedure TLayaColdDockForm.AutoPlan;
var
  order: array[0..TRUCK_N - 1] of Integer;
  i, j, k, best, tmp: Integer;
  free, lastT: array[0..DOCK_N - 1] of Double;
  t, bestT, cand: Double;
  ok: Boolean;
  why: string;
begin
  for i := 0 to TRUCK_N - 1 do
    begin
      order[i] := i;
      FTrucks[i].Dock := -1;
      free[i mod DOCK_N] := 0;
    end;
  // 急件优先，其次按到货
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
      free[k] := 0;
      lastT[k] := -1;
    end;

  for k := 0 to TRUCK_N - 1 do
    begin
      i := order[k];
      best := -1; bestT := 1E9;
      for j := 0 to DOCK_N - 1 do
        begin
          if (FDockTemp[j] <> D_SWING) and (FDockTemp[j] <> FTrucks[i].Temp) then Continue;
          t := Max(FTrucks[i].Arr, free[j]);
          if (FDockTemp[j] = D_SWING) and (lastT[j] >= 0) and (lastT[j] <> FTrucks[i].Temp) then
            t := t + 0.5;                       // 通用台切温预冷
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
      free[best] := bestT + FTrucks[i].Dur;
      lastT[best] := FTrucks[i].Temp;
    end;

  // 复查：自动排不该有冲突
  for i := 0 to TRUCK_N - 1 do
    if FTrucks[i].Dock >= 0 then
      begin
        ok := CanPlace(i, FTrucks[i].Dock, FTrucks[i].Start, why);
        if not ok then LogLine('auto check : ' + FTrucks[i].Id + ' 冲突（' + why + '）');
      end;
  cand := 0;
  for i := 0 to TRUCK_N - 1 do cand := cand + 0;
end;

{ ------------------------------------------------------------------- ui --- }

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

      // 时间刻度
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

      // 月台行
      for d := 0 to DOCK_N - 1 do
        begin
          y := YT(d);
          Pen.Color := $00D8DADD;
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
          Font.Size := 7; Font.Color := CL_MUTE;
          if FDockTemp[d] = D_FROZEN then TextOut(6, y + 46, '-18 ℃')
          else if FDockTemp[d] = D_CHILL then TextOut(6, y + 46, '0~4 ℃')
          else if FDockTemp[d] = D_AMBIENT then TextOut(6, y + 46, '常温')
          else TextOut(6, y + 46, '切温 +0.5h');
        end;

      // 第一遍：只画"到货 → 开工"的等待线，压在条子底下
      for i := 0 to TRUCK_N - 1 do
        if FTrucks[i].Dock >= 0 then
          begin
            d := FTrucks[i].Dock;
            y := YT(d) + 8;
            hh := ROW - 16;
            x1 := XT(FTrucks[i].Start);
            Pen.Color := $00B0B4BC;
            Pen.Width := 2;
            if XT(FTrucks[i].Arr) < x1 - 2 then
              begin
                MoveTo(XT(FTrucks[i].Arr), y + hh div 2);
                LineTo(x1 - 1, y + hh div 2);
              end;
          end;

      // 第二遍：车次条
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

            // 温度带对不上：红框 + 斜线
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

            // 等太久：橙色顶条
            if WaitMin(i) > LATE_MIN then
              begin
                Brush.Color := CL_BAD;
                FillRect(Rect(r.Left, r.Top, r.Right, r.Top + 3));
              end;

            // 标签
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
                  Format('%.0ft · %.1f-%.1f', [FTrucks[i].Tons, FTrucks[i].Start, FTrucks[i].Start + FTrucks[i].Dur]));
              end;
            if (FTrucks[i].Prio = 1) and ((r.Right - r.Left) > 62) then
              begin
                Font.Size := 7; Font.Color := clWhite;
                TextOut(r.Right - 18, r.Bottom - 15, '急');
              end;
          end;

      // 图例
      y := GY + GH + 12;
      Font.Size := 8; Font.Color := CL_MUTE;
      Brush.Color := CL_BAR_F; FillRect(Rect(8, y + 2, 26, y + 12));
      Brush.Color := clWhite; TextOut(30, y, '冷冻');
      Brush.Color := CL_BAR_C; FillRect(Rect(70, y + 2, 88, y + 12));
      Brush.Color := clWhite; TextOut(92, y, '冷藏');
      Brush.Color := CL_BAR_A; FillRect(Rect(132, y + 2, 150, y + 12));
      Brush.Color := clWhite; TextOut(154, y, '常温');
      Brush.Color := clWhite;
      TextOut(196, y, '灰线 = 到货后等的时间 · 红斜线 = 温度带对不上 · 车顶红线 = 等超 90 分钟');
    end;
  if imgBoard <> nil then imgBoard.Picture.Assign(FBoard);
end;

procedure TLayaColdDockForm.UpdateKpi;
var
  late, viol, unp: Integer;
begin
  late := LateCount; viol := Violations; unp := Unplaced;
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

{ ------------------------------------------------------------- 交互：拖条 --- }

procedure TLayaColdDockForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, d: Integer;
begin
  if Button <> mbLeft then Exit;
  i := TruckAt(X, Y);
  if i < 0 then Exit;
  d := FTrucks[i].Dock;
  FDragIdx := i;
  FDragOld := FTrucks[i];
  FDragOff := X / (GW / HOURS) - FTrucks[i].Start * (HOURS / HOURS);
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
      lblAdvice.Caption := '放不下：' + why + sLineBreak + '已经退回去了。试试同温度的台，或往后挪。';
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
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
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
      LogLine('attach ok: ' + FLayaWhy);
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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以甘特板上算出来的等待和违规为准。' + sLineBreak +
      '排程单上写的是时段和台号，模型没看过板。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaColdDockForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaColdDockForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaColdDockForm.TimerTick(Sender: TObject);
begin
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
      Sleep(120);
      Update;
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaColdDockForm.BuildUi;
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
      Caption := '冷库月台 · 八车货怎么排才不压车';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1020; Height := 20; AutoSize := False;
      Caption := '用途：四个装卸月台（冷冻/冷藏/常温/切温通用），一天八车货各有温度带、装卸时长和急件标记——排错台要返工，排撞台司机在门口干等。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1020; Height := 20; AutoSize := False;
      Caption := '操作路径：① 按住车次条上下拖 = 换月台，左右拖 = 改装卸时间（吸半小时）→ ② 松手若温度不匹配/时段被占，条子退回并说明原因 → ③ 点【按规则重排】看急件优先的排法 → ④ 点【换一个忙日】加压试';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1030; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1020; Height := 22; AutoSize := False;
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
      Caption := '月台甘特板（拖车次条：上下换台、左右改时间）· 横轴 0–14 时';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '已排车次'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '平均等待'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '等超时的车'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 130; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 162; Caption := '温度违规'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 180; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 216; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 234; Width := 282; Height := 48; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 16; Top := 292; Width := 130; Height := 30;
      Caption := '按规则重排'; OnClick := btnAutoClick; Font.Size := 9;
    end;
  btnBusy := TButton.Create(Self);
  with btnBusy do
    begin
      Parent := pnlRight; Left := 154; Top := 292; Width := 130; Height := 30;
      Caption := '换一个忙日'; OnClick := btnBusyClick; Font.Size := 9;
    end;
  btnReset := TButton.Create(Self);
  with btnReset do
    begin
      Parent := pnlRight; Left := 16; Top := 328; Width := 130; Height := 30;
      Caption := '回到手工原排'; OnClick := btnResetClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 154; Top := 328; Width := 130; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 364; Width := 268; Height := 30;
      Caption := '让 laya 判能不能发车'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 402; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，发不发车看板上的等待和违规）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 486; Width := 282; Height := 110; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：一个台同一时刻只能接一车；冷冻/冷藏/常温台只接本温带，通用台可切温但每次加 0.5 h 预冷；' +
        '等超 90 分钟记为超时。本机排法 = 急件优先 → 温度能接的台里选最早能开工的那个。' +
        '月台利用率 = 装卸总时长 ÷（4 台 × 14 时）。';
    end;
end;

procedure TLayaColdDockForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaColdDockForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaColdDockForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FDragging := False; FDragIdx := -1; FRejects := 0; FBusyDay := False;

  Caption := '冷库月台 · 八车货怎么排才不压车（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FBoard := TBitmap.Create;
  FBoard.SetSize(PW, PH);

  BuildUi;
  LoadDay(False);
  // 手工原排：冷冻车排到常温台，两台冷藏车撞车
  for i := 0 to TRUCK_N - 1 do FPlan[i] := FTrucks[i];
  FPlan[0].Dock := 2;  FPlan[0].Start := 3.0;     // T-101 冷冻 → 常温台（违规）
  FPlan[1].Dock := 1;  FPlan[1].Start := 3.5;
  FPlan[2].Dock := 2;  FPlan[2].Start := 5.0;
  FPlan[3].Dock := 0;  FPlan[3].Start := 5.0;
  FPlan[4].Dock := 1;  FPlan[4].Start := 4.5;
  FPlan[5].Dock := 0;  FPlan[5].Start := 6.0;     // 与 T-104 撞台
  FPlan[6].Dock := 2;  FPlan[6].Start := 9.0;
  FPlan[7].Dock := 1;  FPlan[7].Start := 5.5;     // 与 T-105 撞台
  for i := 0 to TRUCK_N - 1 do FTrucks[i] := FPlan[i];

  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine('dock       : D1 冷冻 / D2 冷藏 / D3 常温 / D4 通用（切温 +0.5h），0–14 时');
  LogLine(Format('manual     : 手工原排 %d 车，违规 %d 处，撞台 %d 处',
    [TRUCK_N, Violations, 2]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaColdDockForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaColdDockForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FBoard);
end;

end.
