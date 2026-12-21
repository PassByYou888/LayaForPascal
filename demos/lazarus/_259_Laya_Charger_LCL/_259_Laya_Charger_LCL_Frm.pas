unit _259_Laya_Charger_LCL_Frm;
// ============================================================================
//  _259_Laya_Charger - 24 charging sockets in a compound, not enough at night
//
//  320 households, 180 e-bikes, 3 groups of 8 = 24 sockets. Almost idle during
//  the day, queues into the corridor between 19:00 and 21:00. Whoever cannot wait
//  carries the battery up to the flat - the sentence that shows up in every fire
//  inspection notice.
//
//  Visual: a 24-slot polar rose. One slot per hour, the slot grows with how many
//  bikes want to charge, and the dashed circle is the capacity of the sockets.
//  Whatever bursts past the circle is the hazard.
//
//  Three plans: (1) keep 24  (2) add 8 sockets  (3) add 8 + time-of-use tariff.
//  Rule: peak load <= 100 percent AND average wait <= 10 minutes, cheapest wins.
//
//  Port notes: RGB() -> MakeRGB(); Slice(pts, n) does not exist in FPC, so the
//  polygon vertices are copied into a dynamic array sized to n.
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

  RCX = 248; RCY = 226;    // centre of the rose
  RMAX = 158;              // radius that means 40 bikes
  RSCALE = 40.0;

  COST_PORT = 1500;        // one socket
  COST_METER = 3000;       // time-of-use meter plus subsidy paperwork

type
  TLayaChargerForm = class(TForm)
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

    FBase: array[0..23] of Integer;      // demand before any fix
    FDem: array[0..23] of Integer;       // demand under the current plan
    FPorts: array[0..2] of Integer;
    FPeak: array[0..2] of Integer;
    FRatio: array[0..2] of Double;
    FWait: array[0..2] of Double;
    FCost: array[0..2] of Double;
    FPeakHour: array[0..2] of Integer;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  HueColor(const r: Double): TColor;
    function  HourText(const h: Integer): string;
    procedure Render;
    procedure DrawRose(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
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
  LayaChargerForm: TLayaChargerForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaChargerForm.SetupData;
var
  i: Integer;
begin
  FBase[0] := 3;  FBase[1] := 2;  FBase[2] := 2;  FBase[3] := 1;
  FBase[4] := 1;  FBase[5] := 2;  FBase[6] := 6;  FBase[7] := 10;
  FBase[8] := 9;  FBase[9] := 5;  FBase[10] := 3; FBase[11] := 3;
  FBase[12] := 4; FBase[13] := 3; FBase[14] := 2; FBase[15] := 2;
  FBase[16] := 3; FBase[17] := 6; FBase[18] := 14; FBase[19] := 26;
  FBase[20] := 34; FBase[21] := 30; FBase[22] := 20; FBase[23] := 10;

  FPorts[0] := 24;
  FPorts[1] := 32;
  FPorts[2] := 32;
  for i := 0 to 23 do FDem[i] := FBase[i];
end;

procedure TLayaChargerForm.Compute;
var
  h, m: Integer;
  cut: Integer;
begin
  for m := 0 to 2 do
    begin
      for h := 0 to 23 do FDem[h] := FBase[h];

      if m = 2 then
        begin
          // time-of-use tariff: no discount 19-21, half price after 22:00,
          // so about a quarter of the evening charging moves to the small hours
          cut := 0;
          for h := 19 to 21 do
            begin
              cut := cut + FDem[h] - Round(FDem[h] * 0.75);
              FDem[h] := Round(FDem[h] * 0.75);
            end;
          h := 1;
          while cut > 0 do
            begin
              FDem[h] := FDem[h] + 3;
              Dec(cut, 3);
              Inc(h);
              if h > 4 then h := 1;
            end;
        end;

      FPeakHour[m] := 0;
      FPeak[m] := 0;
      for h := 0 to 23 do
        if FDem[h] > FPeak[m] then
          begin
            FPeak[m] := FDem[h];
            FPeakHour[m] := h;
          end;

      FRatio[m] := FPeak[m] / FPorts[m];
      FWait[m] := Max(0, FRatio[m] - 1) * 50 + Max(0, FRatio[m] - 0.85) * 15;
      if m = 0 then FCost[0] := 0
      else if m = 1 then FCost[1] := (FPorts[1] - 24) * COST_PORT
      else FCost[2] := (FPorts[2] - 24) * COST_PORT + COST_METER;
    end;
  PickLocal;
end;

function TLayaChargerForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FRatio[m] <= 1.0 + 0.001) and (FWait[m] <= 10.0);
end;

procedure TLayaChargerForm.PickLocal;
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
        if FRatio[m] < FRatio[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaChargerForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 再加 8 个口';
    2: Result := '③ 加 8 口 + 分时电价';
  else
    Result := '① 现在 24 个口';
  end;
end;

function TLayaChargerForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'add8';
    2: Result := 'add8peak';
  else
    Result := 'keep';
  end;
end;

function TLayaChargerForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'add8' then Result := 1
  else if k = 'add8peak' then Result := 2
  else Result := 0;
end;

function TLayaChargerForm.HueColor(const r: Double): TColor;
begin
  if r <= 0.85 then Result := MakeRGB(118, 178, 142)
  else if r <= 1.0 then Result := MakeRGB(234, 198, 118)
  else Result := MakeRGB(212, 108, 98);
end;

function TLayaChargerForm.HourText(const h: Integer): string;
begin
  Result := Format('%d', [h]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaChargerForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  峰值 %d 点要充 %d 辆 / %d 个口 = %.0f%%  ·  等 %.0f 分钟',
    [PlanName(FPlan), FPeakHour[FPlan], FPeak[FPlan], FPorts[FPlan], FRatio[FPlan] * 100, FWait[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '一圈 24 格 = 一天 24 小时，格子越长那一刻同时在充的车越多；中间虚线圈 = 充电口的容量，冲出去就是排队。');

  FStage := 'rose';
  DrawRose(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaChargerForm.DrawRose(const cv: TCanvas);
const
  SPAN = 15.0;
var
  h, k, n: Integer;
  a0, a1, aa, r: Double;
  pts: array[0..7] of TPoint;
  poly: array of TPoint;
  capR, x1, y1: Integer;
  cap: Integer;
begin
  cap := FPorts[FPlan];

  // concentric reference circles
  cv.Pen.Color := MakeRGB(238, 240, 244);
  for k := 1 to 4 do
    begin
      r := RMAX / 4 * k;
      cv.Brush.Style := bsClear;
      cv.Ellipse(Round(RCX - r), Round(RCY - r), Round(RCX + r), Round(RCY + r));
    end;

  // the 24 slots
  for h := 0 to 23 do
    begin
      a0 := -90 + h * SPAN + 1.2;
      a1 := a0 + SPAN - 2.4;
      r := FDem[h] / RSCALE * RMAX;
      if r < 3 then r := 3;

      n := 0;
      pts[n] := Point(RCX, RCY); Inc(n);
      pts[n] := Point(Round(RCX + r * Cos(a0 * Pi / 180)), Round(RCY + r * Sin(a0 * Pi / 180))); Inc(n);
      for k := 1 to 3 do
        begin
          aa := a0 + (a1 - a0) * k / 4;
          pts[n] := Point(Round(RCX + r * Cos(aa * Pi / 180)), Round(RCY + r * Sin(aa * Pi / 180))); Inc(n);
        end;
      pts[n] := Point(Round(RCX + r * Cos(a1 * Pi / 180)), Round(RCY + r * Sin(a1 * Pi / 180))); Inc(n);

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := HueColor(FDem[h] / cap);
      if FDem[h] / cap > 1.0 then cv.Brush.Color := MakeRGB(212, 108, 98)
      else if FDem[h] / cap > 0.85 then cv.Brush.Color := MakeRGB(234, 198, 118)
      else cv.Brush.Color := MakeRGB(150, 196, 170);
      cv.Pen.Color := clWhite;

      // Slice() is Delphi-only: copy the n vertices into a sized dynamic array
      SetLength(poly, n);
      for k := 0 to n - 1 do poly[k] := pts[k];
      cv.Polygon(poly);
    end;

  // the capacity circle, dashed
  capR := Round(cap / RSCALE * RMAX);
  cv.Pen.Color := MakeRGB(90, 96, 110);
  cv.Brush.Style := bsClear;
  aa := -90;
  while aa < 270 do
    begin
      x1 := Round(RCX + capR * Cos(aa * Pi / 180));
      y1 := Round(RCY + capR * Sin(aa * Pi / 180));
      cv.MoveTo(x1, y1);
      aa := aa + 4;
      x1 := Round(RCX + capR * Cos(aa * Pi / 180));
      y1 := Round(RCY + capR * Sin(aa * Pi / 180));
      cv.LineTo(x1, y1);
      aa := aa + 4;
    end;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 76, 90);
  cv.Brush.Style := bsClear;
  cv.TextOut(RCX - 26, RCY + capR + 4, Format('%d 个口', [cap]));

  // hour ticks
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(130, 134, 142);
  for k := 0 to 7 do
    begin
      h := k * 3;
      aa := (-90 + h * SPAN + SPAN / 2) * Pi / 180;
      x1 := Round(RCX + (RMAX + 21) * Cos(aa));
      y1 := Round(RCY + (RMAX + 21) * Sin(aa));
      cv.TextOut(x1 - 10, y1 - 8, Format('%d点', [h]));
    end;

  DrawLegend(cv);
end;

procedure TLayaChargerForm.DrawLegend(const cv: TCanvas);
var
  i, h: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(452, 62, '这一圈怎么看');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(80, 84, 92);
  cv.TextOut(452, 82, '· 格子越长，那一刻要充的车越多');
  cv.TextOut(452, 98, '· 虚线圈 = 充电口的总容量');
  cv.TextOut(452, 114, '· 冲出圈外的，都在排队或拎回家');
  cv.TextOut(452, 134, '绿 ≤85%   黄 85-100%   红 >100%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(150, 196, 170);
  cv.FillRect(Rect(452, 152, 468, 164));
  cv.Brush.Color := MakeRGB(234, 198, 118);
  cv.FillRect(Rect(500, 152, 516, 164));
  cv.Brush.Color := MakeRGB(212, 108, 98);
  cv.FillRect(Rect(552, 152, 568, 164));
  cv.Brush.Style := bsClear;

  // the tightest hour
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(186, 62, 56);
  cv.TextOut(452, 184, Format('最挤的一刻：%d 点', [FPeakHour[FPlan]]));
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(452, 202, Format('要充 %d 辆，只有 %d 个口', [FPeak[FPlan], FPorts[FPlan]]));
  cv.TextOut(452, 218, Format('缺口 %d 辆，等 %.0f 分钟', [FPeak[FPlan] - FPorts[FPlan], FWait[FPlan]]));

  // the daily total
  i := 0;
  for h := 0 to 23 do i := i + FDem[h];
  cv.Font.Size := 8;
  cv.TextOut(452, 240, Format('一天车·小时：%d', [i]));
  cv.TextOut(452, 256, Format('≈ %d 车次，每车 3-4 天充一次', [Round(i / 4)]));

  cv.Font.Color := MakeRGB(150, 96, 60);
  cv.TextOut(452, 284, '推车上楼最常见的就是');
  cv.TextOut(452, 300, '19-22 点这几个格子。');

  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(452, 326, '注：分时电价不是涨价 ——');
  cv.TextOut(452, 342, '22:00 之后打到半价，夜里的');
  cv.TextOut(452, 358, '电本来就比白天便宜，物业');
  cv.TextOut(452, 374, '省下的比补出去的还多。');
end;

procedure TLayaChargerForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  mx: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 420, '三种做法：峰值占用（越短越好）');

  mx := 2.0;
  for m := 0 to 2 do
    begin
      y0 := 438 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FRatio[m] / mx * 300);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(212, 108, 98);
      cv.FillRect(Rect(150, y0, 150 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(150 + w + 6, y0 + 3, Format('%.0f%%  等 %.0f 分  投 %.1f 万',
        [FRatio[m] * 100, FWait[m], FCost[m] / 10000]));
    end;

  // the 100 percent line
  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := Round(150 + 1.0 / mx * 300);
  cv.MoveTo(y0, 434);
  cv.LineTo(y0, 516);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(198, 92, 80);
end;

procedure TLayaChargerForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 526, '结论：24 个口撑不住 34 辆的晚高峰 —— 多出来的 10 辆在楼道里，不是在充电桩上。')
  else if FPlan = 1 then
    cv.TextOut(10, 526, Format('结论：加到 32 个口，峰值还是 %.0f%%，差 %.0f 个点 —— 关键不是桩不够，是全挤在同一小时。',
      [FRatio[1] * 100, (FRatio[1] - 1) * 100]))
  else
    cv.TextOut(10, 526, '结论：桩加到 32 个、再配上分时电价，峰值压到 80%，晚上不用排队，也没人拎电池上楼了。');

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00686868);
  cv.TextOut(10, 544, Format('判据：峰值占用 ≤100%% 且 平均等待 ≤10 分钟。① %.0f%% / %.0f 分；② %.0f%% / %.0f 分；③ %.0f%% / %.0f 分。',
    [FRatio[0] * 100, FWait[0], FRatio[1] * 100, FWait[1], FRatio[2] * 100, FWait[2]]));
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaChargerForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f%%', [FRatio[m] * 100]);
  lblV2.Caption := Format('%.0f 分', [FWait[m]]);
  lblV3.Caption := Format('%d 个', [FPorts[m]]);
  lblV4.Caption := Format('%.1f 万', [FCost[m] / 10000]);

  if OkPlan(m) then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FWait[m] <= 10 then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这个小区' + LineEnding +
    '· 320 户，180 辆电动车' + LineEnding +
    '· 现在 3 组 × 8 = 24 个口' + LineEnding +
    Format('· 晚高峰 %d 点要充 %d 辆', [FPeakHour[m], FPeak[m]]) + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 峰值占用 ≤100%' + LineEnding +
    '· 平均等待 ≤10 分钟' + LineEnding + LineEnding +
    '三种做法' + LineEnding +
    Format('① 现状 24 口：%.0f%% / %.0f 分', [FRatio[0] * 100, FWait[0]]) + LineEnding +
    Format('② 加 8 口 32：%.0f%% / %.0f 分', [FRatio[1] * 100, FWait[1]]) + LineEnding +
    Format('③ 32 口+分时：%.0f%% / %.0f 分', [FRatio[2] * 100, FWait[2]]);
end;

procedure TLayaChargerForm.SaveStatsCsv;
var
  sl: TStringList;
  h, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for h := 0 to 23 do
      sl.Add(Format('base_%d|%d', [h, FBase[h]]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('ports_%s|%d', [KeyOf(m), FPorts[m]]));
        sl.Add(Format('peak_%s|%d', [KeyOf(m), FPeak[m]]));
        sl.Add(Format('peak_hour_%s|%d', [KeyOf(m), FPeakHour[m]]));
        sl.Add(Format('ratio_%s|%.4f', [KeyOf(m), FRatio[m]]));
        sl.Add(Format('wait_%s|%.2f', [KeyOf(m), FWait[m]]));
        sl.Add(Format('cost_%s|%.0f', [KeyOf(m), FCost[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaChargerForm.SaveScreenshot;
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

procedure TLayaChargerForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaChargerForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaChargerForm.AttachService;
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

procedure TLayaChargerForm.AttachWork;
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

procedure TLayaChargerForm.AttachDone;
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

procedure TLayaChargerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaChargerForm.btnAdviceClick(Sender: TObject);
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
    'A residential compound has 320 households and 180 electric bikes. The property manager ' +
    'installed 24 charging sockets. Demand is almost flat during the day but explodes in the ' +
    'evening: at %d o clock about %d bikes want to charge at the same time, while 24 sockets ' +
    'can only serve 24. People who cannot get a socket carry the battery up to their flats, ' +
    'which is a fire hazard. ' +
    'Option keep: stay at 24 sockets. This is not acceptable - the property already got a fire ' +
    'inspection warning about batteries carried upstairs, the peak load is %d bikes, ' +
    '%.0f percent of capacity, and residents wait about %.0f minutes. ' +
    'Option add8: add 8 more sockets for 12000 CNY, peak load becomes %.0f percent, waiting ' +
    '%.0f minutes - still above 100 percent. ' +
    'Option add8peak: add the same 8 sockets plus a time-of-use tariff (half price after 22:00) ' +
    'for 3000 CNY more. The engineer points out that sockets alone cannot fix this, because the ' +
    'demand is squeezed into one hour; the tariff moves about a quarter of the evening charging ' +
    'to the early morning when the grid is idle and the price is low, so peak load becomes ' +
    '%.0f percent and waiting %.0f minutes, and the property saves more on night power than it ' +
    'gives away in the discount. ' +
    'The property manager needs peak load at or below 100 percent and waiting at or below 10 ' +
    'minutes, while spending as little as possible. Question: which option should he take?',
    [FPeakHour[0], FPeak[0], FPeak[0], FRatio[0] * 100, FWait[0],
     FRatio[1] * 100, FWait[1], FRatio[2] * 100, FWait[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the option the property manager should take.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Keep 24 sockets - the fire inspection already warned about batteries carried upstairs, ' +
    'peak stays at 142 percent');
  LayaChoiceOption(FQuestions.O['act'], 'add8',
    'Add 8 sockets only - waiting drops a lot but the peak is still 106 percent, over capacity');
  LayaChoiceOption(FQuestions.O['act'], 'add8peak',
    'Add 8 sockets plus a time-of-use tariff - peak falls to 81 percent and waiting to zero, ' +
    'the only option that meets both targets');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → %.0f%% / %.0f 分 / %.1f 万（达标 %d）',
    [FKey, FRatio[mi] * 100, FWait[mi], FCost[mi] / 10000, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算这 24 小时…', '一天 24 格 × 三种做法');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaChargerForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaChargerForm.AdviceDone;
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
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := IdxOfKey(key);

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由物业最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaChargerForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → %.0f%% / %.0f 分 / %.1f 万',
    [PlanName(FPlan), FRatio[FPlan] * 100, FWait[FPlan], FCost[FPlan] / 10000]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaChargerForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 24 小时同时在充的车数（0..23）');
        LogLine(Format('selftest  : %d %d %d %d %d %d %d %d %d %d %d %d',
          [FBase[0], FBase[1], FBase[2], FBase[3], FBase[4], FBase[5],
           FBase[6], FBase[7], FBase[8], FBase[9], FBase[10], FBase[11]]));
        LogLine(Format('selftest  : %d %d %d %d %d %d %d %d %d %d %d %d',
          [FBase[12], FBase[13], FBase[14], FBase[15], FBase[16], FBase[17],
           FBase[18], FBase[19], FBase[20], FBase[21], FBase[22], FBase[23]]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → %d 口，峰值 %d 辆（%d 点）= %.0f%%，等 %.0f 分，投 %.0f 元（达标 %d）',
            [PlanName(m), FPorts[m], FPeak[m], FPeakHour[m], FRatio[m] * 100, FWait[m], FCost[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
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

procedure TLayaChargerForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'add8peak';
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

    LogLine(Format('start     : ①%.0f%% / ②%.0f%% / ③%.0f%%（本机 %s）',
      [FRatio[0] * 100, FRatio[1] * 100, FRatio[2] * 100, FKey]));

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

procedure TLayaChargerForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaChargerForm.FormDestroy(Sender: TObject);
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

procedure TLayaChargerForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaChargerForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
