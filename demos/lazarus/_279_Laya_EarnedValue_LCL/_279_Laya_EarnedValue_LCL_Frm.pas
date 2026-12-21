unit _279_Laya_EarnedValue_LCL_Frm;
// ============================================================================
//  _279_Laya_EarnedValue - half way in: over budget or behind schedule?
//
//  An MEP installation project is sixteen weeks in and the only report the
//  project manager has is a ledger: "spent 2960 wan, delivered 2680 wan of
//  work". The boss asks two questions and everyone stalls: is this over budget
//  or behind schedule, how much is left to spend, can it still be delivered?
//
//  Earned value management builds the coordinate system for that question: it
//  stacks three cumulative curves - planned value PV, earned value EV and
//  actual cost AC - on one chart. EV below PV means behind schedule, AC above
//  EV means over budget. Measuring both gaps gives SPI and CPI, and CPI backs
//  out the estimate at completion, so cost and date land on the same picture.
//
//  Visual: earned-value S curves (three cumulative curves, lag and overspend
//  areas filled, a week-16 check line, dashed extrapolation to EAC) plus a
//  three-plan corrective table underneath.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); LX/LY/PvAt/
//  EvAt/AcAt stay unit-level helpers exactly as written; the filled bands use
//  a dynamic TPoint array handed straight to Polygon (verified pattern).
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

  // axes
  GX0 = 62; GX1 = 566;
  GY0 = 55; GY1 = 425;
  TMAX = 30.0;         // x axis out to 30 weeks, extrapolation included
  VMAX = 5400.0;       // y axis out to 5400 wan

  // project baseline
  BAC = 4200.0;        // budget at completion, wan
  DUR = 24;            // planned duration, weeks
  CHK = 16;            // week-16 review point
  PLAN_PV = 3290.0;    // planned value at the review
  PLAN_EV = 2680.0;    // earned value at the review
  PLAN_AC = 2960.0;    // actual cost at the review

  // recovery gates
  EAC_CAP = 4400.0;
  WEEK_CAP = 26.0;

type
  TLayaEarnedValueForm = class(TForm)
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

    FSPI, FCPI, FSV, FCV, FEAC, FWeeks: Double;

    FEacP: array[0..NPLAN-1] of Double;
    FWeekP: array[0..NPLAN-1] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    procedure Render;
    procedure DrawCurves(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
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
  LayaEarnedValueForm: TLayaEarnedValueForm;

implementation

{$R *.lfm}

const
  PV_T: array[0..12] of Double = (0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24);
  PV_V: array[0..12] of Double = (0, 70, 250, 540, 960, 1480, 2080, 2700, 3290, 3700, 3950, 4110, 4200);

  EV_T: array[0..7] of Double = (0, 2, 4, 6, 8, 10, 12, 14);
  EV_V: array[0..7] of Double = (0, 50, 190, 430, 780, 1220, 1720, 2260);

  AC_T: array[0..7] of Double = (0, 2, 4, 6, 8, 10, 12, 14);
  AC_V: array[0..7] of Double = (0, 60, 210, 470, 840, 1310, 1860, 2440);

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function LX(const t: Double): Integer;
begin
  Result := GX0 + Round(t / TMAX * (GX1 - GX0));
end;

function LY(const v: Double): Integer;
begin
  Result := GY1 - Round(v / VMAX * (GY1 - GY0));
end;

function PvAt(const t: Double): Double;
var
  i: Integer;
  u: Double;
begin
  if t <= PV_T[0] then begin Result := PV_V[0]; Exit; end;
  if t >= PV_T[12] then begin Result := PV_V[12]; Exit; end;
  for i := 0 to 11 do
    if (t >= PV_T[i]) and (t <= PV_T[i + 1]) then
      begin
        u := (t - PV_T[i]) / (PV_T[i + 1] - PV_T[i]);
        Result := PV_V[i] + (PV_V[i + 1] - PV_V[i]) * u;
        Exit;
      end;
  Result := PV_V[12];
end;

function EvAt(const t: Double): Double;
var
  i: Integer;
  u: Double;
begin
  if t <= EV_T[0] then begin Result := EV_V[0]; Exit; end;
  if t >= EV_T[7] then
    begin
      // past week 14 the observed rate carries the curve to the review point
      Result := EV_V[7] + (PLAN_EV - EV_V[7]) / (CHK - EV_T[7]) * (t - EV_T[7]);
      Exit;
    end;
  for i := 0 to 6 do
    if (t >= EV_T[i]) and (t <= EV_T[i + 1]) then
      begin
        u := (t - EV_T[i]) / (EV_T[i + 1] - EV_T[i]);
        Result := EV_V[i] + (EV_V[i + 1] - EV_V[i]) * u;
        Exit;
      end;
  Result := PLAN_EV;
end;

function AcAt(const t: Double): Double;
var
  i: Integer;
  u: Double;
begin
  if t <= AC_T[0] then begin Result := AC_V[0]; Exit; end;
  if t >= AC_T[7] then
    begin
      Result := AC_V[7] + (PLAN_AC - AC_V[7]) / (CHK - AC_T[7]) * (t - AC_T[7]);
      Exit;
    end;
  for i := 0 to 6 do
    if (t >= AC_T[i]) and (t <= AC_T[i + 1]) then
      begin
        u := (t - AC_T[i]) / (AC_T[i + 1] - AC_T[i]);
        Result := AC_V[i] + (AC_V[i + 1] - AC_V[i]) * u;
        Exit;
      end;
  Result := PLAN_AC;
end;

{ ------------------------------------------------------------------ models --- }

function TLayaEarnedValueForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 砍 300 万范围，工期放到 26 周';
    2: Result := '③ 硬撑到底，挨 150 万违约罚';
  else
    Result := '① 加班赶工，范围不动';
  end;
end;

function TLayaEarnedValueForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 砍范围';
    2: Result := '③ 硬撑到底';
  else
    Result := '① 加班赶工';
  end;
end;

function TLayaEarnedValueForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'cutscope';
    2: Result := 'wait';
  else
    Result := 'overtime';
  end;
end;

function TLayaEarnedValueForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'overtime' then Result := 0
  else if k = 'wait' then Result := 2
  else Result := 1;
end;

procedure TLayaEarnedValueForm.ComputeAll;
begin
  FSV := PLAN_EV - PLAN_PV;          // negative means behind schedule
  FCV := PLAN_EV - PLAN_AC;          // negative means over budget
  FSPI := PLAN_EV / PLAN_PV;
  FCPI := PLAN_EV / PLAN_AC;
  FEAC := BAC / FCPI;                // keep burning at the current efficiency
  FWeeks := DUR / FSPI;              // keep moving at the current speed

  // 1. overtime: another 120 wan, speed pulled back to 24 weeks
  FEacP[0] := FEAC + 120.0;
  FWeekP[0] := DUR;

  // 2. cut 300 wan of non-critical scope: baseline shrinks, efficiency unchanged
  FEacP[1] := (BAC - 300.0) / FCPI;
  FWeekP[1] := 26.0;

  // 3. do nothing: original speed plus a 150 wan late penalty
  FEacP[2] := FEAC + 150.0;
  FWeekP[2] := FWeeks;

  FPlan := 1;
end;

procedure TLayaEarnedValueForm.PickLocal;
begin
  FKey := 'cutscope';
end;

function TLayaEarnedValueForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FEacP[m] <= EAC_CAP) and (FWeekP[m] <= WEEK_CAP);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaEarnedValueForm.Render;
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
  cv.TextOut(10, 2, Format('%s  ·  EAC %.0f 万  ·  工期 %.1f 周  ·  SPI %.2f / CPI %.2f',
    [ShortName(FPlan), FEacP[FPlan], FWeekP[FPlan], FSPI, FCPI]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 29, '挣值 S 曲线：EV 落在 PV 下面 = 进度落后（红区），AC 落在 EV 上面 = 成本超支（橙区），虚线 = 按当前效率外推。');

  FStage := 'curves';
  DrawCurves(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaEarnedValueForm.DrawCurves(const cv: TCanvas);
var
  t: Double;
  pts: array of TPoint;
  n, i: Integer;
  x, y: Integer;
begin
  // grid plus value axis ticks
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(232, 234, 238);
  for i := 0 to 5 do
    begin
      y := LY(i * 1000.0);
      cv.MoveTo(GX0, y);
      cv.LineTo(GX1, y);
    end;
  cv.Pen.Color := MakeRGB(196, 200, 210);
  cv.MoveTo(GX0, GY0 - 6);
  cv.LineTo(GX0, GY1);
  cv.LineTo(GX1, GY1);

  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  for i := 0 to 5 do
    cv.TextOut(GX0 - 28, LY(i * 1000.0) - 6, Format('%d', [i * 1000]));
  for i := 0 to 6 do
    cv.TextOut(LX(i * 5) - 8, GY1 + 4, Format('%d', [i * 5]));
  cv.TextOut(GX1 - 4, GY1 + 16, '周');

  // lag band between EV and PV
  SetLength(pts, 0);
  n := 0;
  t := 0;
  while t <= CHK + 0.01 do
    begin
      SetLength(pts, n + 1);
      pts[n] := Point(LX(t), LY(PvAt(t)));
      Inc(n);
      t := t + 0.5;
    end;
  t := CHK;
  while t >= -0.01 do
    begin
      SetLength(pts, n + 1);
      if t >= EV_T[7] then pts[n] := Point(LX(t), LY(EvAt(t)))
      else pts[n] := Point(LX(t), LY(EvAt(t)));
      Inc(n);
      t := t - 0.5;
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(246, 206, 206);
  cv.Pen.Color := MakeRGB(246, 206, 206);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // overspend band between EV and AC
  SetLength(pts, 0);
  n := 0;
  t := 0;
  while t <= CHK + 0.01 do
    begin
      SetLength(pts, n + 1);
      pts[n] := Point(LX(t), LY(EvAt(t)));
      Inc(n);
      t := t + 0.5;
    end;
  t := CHK;
  while t >= -0.01 do
    begin
      SetLength(pts, n + 1);
      pts[n] := Point(LX(t), LY(AcAt(t)));
      Inc(n);
      t := t - 0.5;
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(250, 220, 186);
  cv.Pen.Color := MakeRGB(250, 220, 186);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // PV curve
  cv.Pen.Width := 2;
  cv.Pen.Color := MakeRGB(74, 118, 196);
  t := 0;
  cv.MoveTo(LX(0), LY(PvAt(0)));
  while t <= DUR + 0.01 do
    begin
      cv.LineTo(LX(t), LY(PvAt(t)));
      t := t + 0.5;
    end;

  // EV curve up to the review point, then dashed extrapolation
  cv.Pen.Color := MakeRGB(58, 148, 108);
  t := 0;
  cv.MoveTo(LX(0), LY(EvAt(0)));
  while t <= CHK + 0.01 do
    begin
      cv.LineTo(LX(t), LY(EvAt(t)));
      t := t + 0.5;
    end;
  cv.Pen.Style := psDash;
  cv.LineTo(LX(FWeekP[FPlan]), LY(BAC));
  cv.Pen.Style := psSolid;

  // AC curve up to the review point, then dashed extrapolation
  cv.Pen.Color := MakeRGB(214, 132, 62);
  t := 0;
  cv.MoveTo(LX(0), LY(AcAt(0)));
  while t <= CHK + 0.01 do
    begin
      cv.LineTo(LX(t), LY(AcAt(t)));
      t := t + 0.5;
    end;
  cv.Pen.Style := psDash;
  cv.LineTo(LX(FWeekP[FPlan]), LY(FEacP[FPlan]));
  cv.Pen.Style := psSolid;

  // week-16 review line
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(206, 96, 88);
  cv.Pen.Style := psDash;
  cv.MoveTo(LX(CHK), GY0 - 6);
  cv.LineTo(LX(CHK), GY1);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(186, 74, 66);
  cv.TextOut(LX(CHK) + 8, GY0 + 22, '第 16 周 检查');

  // BAC reference line
  cv.Pen.Color := MakeRGB(180, 184, 194);
  cv.Pen.Style := psDot;
  cv.MoveTo(GX0, LY(BAC));
  cv.LineTo(GX1, LY(BAC));
  cv.Pen.Style := psSolid;
  cv.Font.Color := MakeRGB(130, 134, 142);
  cv.TextOut(GX1 - 78, LY(BAC) - 14, 'BAC 4200 万');

  // the three review-point values
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(74, 118, 196);
  cv.TextOut(LX(CHK) + 10, LY(PLAN_PV) - 20, Format('PV %.0f', [PLAN_PV]));
  cv.Font.Color := MakeRGB(50, 132, 96);
  cv.TextOut(LX(CHK) + 6, LY(PLAN_EV) + 4, Format('EV %.0f', [PLAN_EV]));
  cv.Font.Color := MakeRGB(198, 116, 48);
  cv.TextOut(LX(CHK) - 66, LY(PLAN_AC) - 16, Format('AC %.0f', [PLAN_AC]));
  cv.Font.Style := [];

  // legend
  cv.Font.Size := 8;
  cv.Pen.Width := 2;
  cv.Pen.Color := MakeRGB(74, 118, 196);
  cv.MoveTo(GX0 + 12, GY0 + 8);
  cv.LineTo(GX0 + 34, GY0 + 8);
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(GX0 + 40, GY0 + 1, 'PV 计划值');
  cv.Pen.Color := MakeRGB(58, 148, 108);
  cv.MoveTo(GX0 + 118, GY0 + 8);
  cv.LineTo(GX0 + 140, GY0 + 8);
  cv.TextOut(GX0 + 146, GY0 + 1, 'EV 挣值');
  cv.Pen.Color := MakeRGB(214, 132, 62);
  cv.MoveTo(GX0 + 212, GY0 + 8);
  cv.LineTo(GX0 + 234, GY0 + 8);
  cv.TextOut(GX0 + 240, GY0 + 1, 'AC 实际成本');
  cv.Pen.Width := 1;
end;

procedure TLayaEarnedValueForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 440, '三档纠偏（判据：EAC ≤ 4400 万 且 工期 ≤ 26 周）');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 456 + m * 17;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 13));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      if FEacP[m] <= EAC_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(268, y0, Format('EAC %.0f 万', [FEacP[m]]));

      if FWeekP[m] <= WEEK_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(378, y0, Format('%.1f 周', [FWeekP[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := MakeRGB(46, 122, 86);
          s := '两关都过';
        end
      else if FEacP[m] > EAC_CAP then
        begin
          cv.Font.Color := MakeRGB(186, 74, 66);
          s := '钱超了';
        end
      else
        begin
          cv.Font.Color := MakeRGB(186, 120, 60);
          s := '工期超了';
        end;
      cv.TextOut(468, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaEarnedValueForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 506, Format('结论：第 16 周花了 %.0f 万、只挣出 %.0f 万的活 —— SV %.0f 万、CV %.0f 万，两笔账同时欠。',
    [PLAN_AC, PLAN_EV, FSV, FCV]));
  cv.TextOut(10, 522, Format('SPI %.2f、CPI %.2f：这么干到底要 %.0f 万（多 %.0f 万），工期拖到 %.1f 周（晚 %.1f 周）。',
    [FSPI, FCPI, FEAC, FEAC - BAC, FWeeks, FWeeks - DUR]));
  cv.TextOut(10, 540, '加班赶工只会把钱烧得更快；砍掉 300 万非关键范围，才是唯一同时守住钱和工期的动作。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaEarnedValueForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FSPI]);
  lblV2.Caption := Format('%.2f', [FCPI]);
  lblV3.Caption := Format('%.0f 万', [FEacP[FPlan]]);
  lblV4.Caption := Format('%.1f 周', [FWeekP[FPlan]]);

  lblRule.Caption :=
    '三个数怎么读：' + LineEnding +
    '· SV = EV − PV，负数就是进度落后；' + LineEnding +
    '· CV = EV − AC，负数就是成本超支；' + LineEnding +
    '· SPI = EV / PV，小于 1 干得比计划慢；' + LineEnding +
    '· CPI = EV / AC，小于 1 花得比计划快；' + LineEnding +
    '· EAC = BAC / CPI，照现在的效率干到底要多少钱；' + LineEnding +
    '· 加班只能改 SPI，改不了 CPI —— 赶工烧钱更快；' + LineEnding +
    '· 砍范围同时改 BAC 和工期，是唯一两头都能守的动作。';
end;

procedure TLayaEarnedValueForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('item,value');
    sl.Add(Format('bac,%.1f', [BAC]));
    sl.Add(Format('pv,%.1f', [PLAN_PV]));
    sl.Add(Format('ev,%.1f', [PLAN_EV]));
    sl.Add(Format('ac,%.1f', [PLAN_AC]));
    sl.Add(Format('sv,%.1f', [FSV]));
    sl.Add(Format('cv,%.1f', [FCV]));
    sl.Add(Format('spi,%.4f', [FSPI]));
    sl.Add(Format('cpi,%.4f', [FCPI]));
    sl.Add(Format('eac,%.1f', [FEAC]));
    sl.Add(Format('weeks,%.2f', [FWeeks]));
    sl.Add('#plan,eac_wan,weeks,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.1f,%.2f,%d', [m + 1, FEacP[m], FWeekP[m], Ord(OkPlan(m))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaEarnedValueForm.SaveScreenshot;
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

procedure TLayaEarnedValueForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaEarnedValueForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaEarnedValueForm.AttachService;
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

procedure TLayaEarnedValueForm.AttachWork;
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

procedure TLayaEarnedValueForm.AttachDone;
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

procedure TLayaEarnedValueForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaEarnedValueForm.btnAdviceClick(Sender: TObject);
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
    'An MEP installation project has a budget at completion of four thousand two hundred wan ' +
    'CNY (ten thousand CNY units) and a planned duration of twenty-four weeks. At the week ' +
    'sixteen review the planned value is %.0f, the earned value is only %.0f and the actual cost ' +
    'has already reached %.0f. So the schedule variance is minus %.0f and the cost variance is ' +
    'minus %.0f: the project is both behind schedule and over budget. The schedule performance ' +
    'index is %.2f and the cost performance index is %.2f, which means the team earns about %.0f ' +
    'CNY of work for every hundred CNY spent. Extrapolating the cost index gives an estimate at ' +
    'completion of %.0f, about %.0f above budget, and extrapolating the schedule index gives ' +
    'roughly %.1f weeks, more than %.1f weeks late. Option one works overtime to pull the ' +
    'schedule back to twenty-four weeks but burns another one hundred twenty wan, pushing the ' +
    'estimate at completion to %.0f. Option two cuts three hundred wan of non-critical scope ' +
    'such as landscaping and spare capacity, which lowers the baseline and brings the estimate ' +
    'at completion down to %.0f while finishing in twenty-six weeks. Option three does nothing ' +
    'and finishes at %.1f weeks, paying a one hundred fifty wan penalty, for a final cost of ' +
    '%.0f. ' +
    'The owner requires the estimate at completion at or below four thousand four hundred wan and ' +
    'completion within twenty-six weeks. Question: which corrective action should the project ' +
    'manager take?',
    [PLAN_PV, PLAN_EV, PLAN_AC, -FSV, -FCV, FSPI, FCPI, FCPI * 100,
     FEAC, FEAC - BAC, FWeeks, FWeeks - DUR,
     FEacP[0], FEacP[1], FWeekP[2], FEacP[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the corrective action for the project.');
  LayaChoiceOption(FQuestions.O['act'], 'overtime',
    'Work overtime to recover the schedule to twenty-four weeks, accepting an estimate at ' +
    'completion of four thousand seven hundred fifty-nine wan');
  LayaChoiceOption(FQuestions.O['act'], 'cutscope',
    'Cut three hundred wan of non-critical scope so the baseline shrinks, landing at four ' +
    'thousand three hundred eight wan in twenty-six weeks');
  LayaChoiceOption(FQuestions.O['act'], 'wait',
    'Change nothing and absorb the late finish plus the one hundred fifty wan penalty, for four ' +
    'thousand seven hundred eighty-nine wan in twenty-nine and a half weeks');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → EAC %.0f 万 / 工期 %.1f 周（达标 %d）',
    [FKey, FEacP[mi], FWeekP[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判纠偏方案…）';
  TLayaBusy.Show(Self, '正在判方案…', '三条曲线 × 三档纠偏');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaEarnedValueForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaEarnedValueForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由项目办最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaEarnedValueForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaEarnedValueForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 第 %d 周 PV %.0f / EV %.0f / AC %.0f 万',
          [CHK, PLAN_PV, PLAN_EV, PLAN_AC]));
        LogLine(Format('selftest  : SV %.0f / CV %.0f / SPI %.4f / CPI %.4f',
          [FSV, FCV, FSPI, FCPI]));
        LogLine(Format('selftest  : EAC %.0f 万 / 预测工期 %.2f 周',
          [FEAC, FWeeks]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → EAC %.0f 万 / 工期 %.1f 周（达标 %d）',
            [PlanName(m), FEacP[m], FWeekP[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 1;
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

procedure TLayaEarnedValueForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'cutscope';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    ComputeAll;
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

    for m := 0 to NPLAN - 1 do
      LogLine(Format('start     : %s → EAC %.0f 万 / 工期 %.1f 周',
        [PlanName(m), FEacP[m], FWeekP[m]]));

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

procedure TLayaEarnedValueForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaEarnedValueForm.FormDestroy(Sender: TObject);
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

procedure TLayaEarnedValueForm.LayoutAll;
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

procedure TLayaEarnedValueForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
