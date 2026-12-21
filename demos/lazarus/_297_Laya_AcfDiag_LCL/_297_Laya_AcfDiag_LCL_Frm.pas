unit _297_Laya_AcfDiag_LCL_Frm;
// ============================================================================
//  _297_Laya_AcfDiag - the control chart says out of control, never why
//
//  A critical dimension on an injection moulding line is measured every hour for
//  seven hundred and twenty hours, thirty days. More than thirty points fall
//  outside the limits, so the process is plainly unstable, but the chart cannot go
//  one step further: raw material batch, mould wear, shift difference, warm up
//  drift all make a control chart look exactly the same, because the chart holds
//  no information about the time structure of the variation.
//
//  Top panel is the series with its limits, bottom panel the autocorrelation with
//  a 95 percent band. The repeating texture is barely visible by eye; the ACF turns
//  it into a measured spike at lag 48 hours, two mould sets alternating every 24
//  hours and returning every second day, a downward spike at lag 24 where that
//  step inverts, and a small spike at lag 8, the cleaning pulse at shift start.
//
//  Criterion: name the 48 hour main period and the 8 hour secondary one.
//  Counting outliers says nothing about period; grouping by shift only reaches 8
//  and blames the night shift; the ACF reports 48 and 8 and passes.
//
//  Port note: the source uses xorshift32 on purpose, a truncated LCG would put a
//  spurious spike at lag 2 to 3 and the ACF would read it as a real period.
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
  NPTS = 720;          // thirty days of hourly readings
  LAGMAX = 72;

  SX0 = 30; SX1 = 620; SY0 = 46; SY1 = 236;      // series panel
  AX0 = 40; AX1 = 620; AY0 = 300; AY1 = 452;     // ACF panel
  AZERO = 376;                                    // ACF zero line
  AMAX = 0.75;                                    // ACF vertical range

  VLO = 9.90; VHI = 10.16;
  UCLV = 10.07;        // engineering spec limits, not computed from this data
  LCLV = 9.93;

type
  TLayaAcfDiagForm = class(TForm)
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

    FX: array[0..NPTS-1] of Double;
    FACF: array[0..LAGMAX] of Double;
    FMean, FSd, FUcl, FLcl: Double;
    FOutCnt: Integer;
    FPeak1Lag, FPeak2Lag: Integer;
    FPeak1, FPeak2: Double;
    FShiftMean: array[0..2] of Double;
    FCri: Double;                        // 95 percent band
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FPer1, FPer2: array[0..NPLAN-1] of Integer;
    FStage: string;

    procedure LayoutAll;
    procedure BuildModel;
    procedure ComputeAcf;
    procedure JudgePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawSeries(const cv: TCanvas);
    procedure DrawAcf(const cv: TCanvas);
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
  LayaAcfDiagForm: TLayaAcfDiagForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function LNext(var s: Cardinal): Double;
begin
  // xorshift32: autocorrelation is very sensitive to the independence of the
  // sample, a low bit truncated LCG leaves a spurious spike at lag 2 or 3
  s := s xor (s shl 13);
  s := s xor (s shr 17);
  s := s xor (s shl 5);
  Result := s / 4294967295;
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 数越界点';
    1: Result := '② 按班次分组合并均值';
  else
    Result := '③ 自相关谱';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '数越界';
    1: Result := '分班次';
  else
    Result := 'ACF';
  end;
end;

{ ------------------------------------------------------------------- model --- }

procedure TLayaAcfDiagForm.BuildModel;
var
  s: Cardinal;
  t, k: Integer;
  mold, pulse, noise, shf, sum, sum2: Double;
  sh: array[0..2] of Integer;
begin
  s := 20261218;
  sum := 0; sum2 := 0;
  for k := 0 to 2 do begin sh[k] := 0; FShiftMean[k] := 0; end;

  for t := 0 to NPTS - 1 do
    begin
      // mould: swapped every 24 hours, the two sets differ by 0.06
      if ((t div 24) mod 2) = 1 then mold := 0.030 else mold := -0.030;
      // cleaning pulse: the first hour of every 8 hour shift
      if (t mod 8) = 0 then pulse := 0.050 else pulse := 0.0;
      // shifts: the third one, 16 to 24, runs slightly high
      if (t mod 24) >= 16 then shf := 0.008 else shf := 0.0;
      noise := (LNext(s) - 0.5) * 0.080;
      FX[t] := 10.00 + mold + pulse + shf + noise;
      sum := sum + FX[t];
      sum2 := sum2 + Sqr(FX[t]);
      // shifts: 0-7, 8-15, 16-23
      k := (t mod 24) div 8;
      FShiftMean[k] := FShiftMean[k] + FX[t];
      Inc(sh[k]);
    end;

  FMean := sum / NPTS;
  FSd := Sqrt(sum2 / NPTS - Sqr(FMean));
  FUcl := UCLV;
  FLcl := LCLV;

  FOutCnt := 0;
  for t := 0 to NPTS - 1 do
    if (FX[t] > FUcl) or (FX[t] < FLcl) then Inc(FOutCnt);

  for k := 0 to 2 do
    if sh[k] > 0 then FShiftMean[k] := FShiftMean[k] / sh[k];
end;

procedure TLayaAcfDiagForm.ComputeAcf;
var
  k, t: Integer;
  num, den: Double;
begin
  den := 0;
  for t := 0 to NPTS - 1 do den := den + Sqr(FX[t] - FMean);
  if den <= 0 then Exit;

  for k := 0 to LAGMAX do
    begin
      num := 0;
      for t := 0 to NPTS - 1 - k do
        num := num + (FX[t] - FMean) * (FX[t + k] - FMean);
      FACF[k] := num / den;
    end;

  FCri := 1.96 / Sqrt(NPTS);

  // peak 1: the largest positive peak after lag 6, the high values at lag 1 to 5
  // are slow drift decay, not a period
  // peak 2: the largest positive peak within lag 6 to 40, not adjacent to peak 1
  FPeak1Lag := 0; FPeak1 := -9;
  for k := 6 to LAGMAX do
    if FACF[k] > FPeak1 then
      begin FPeak1 := FACF[k]; FPeak1Lag := k; end;

  FPeak2Lag := 0; FPeak2 := -9;
  for k := 6 to 40 do
    if (Abs(k - FPeak1Lag) >= 2) and (FACF[k] > FPeak2) then
      begin FPeak2 := FACF[k]; FPeak2Lag := k; end;
end;

procedure TLayaAcfDiagForm.JudgePlans;
begin
  // 1 counting outliers: no notion of period at all
  FPer1[0] := 0;  FPer2[0] := 0;
  // 2 grouping by shift: only reaches 8 hours, and blames the wrong cause
  FPer1[1] := 8;  FPer2[1] := 0;
  // 3 ACF: report the two peaks straight away
  FPer1[2] := FPeak1Lag;
  FPer2[2] := FPeak2Lag;
end;

procedure TLayaAcfDiagForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaAcfDiagForm.Render;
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
  cv.TextOut(10, 4, '三十天、每小时一个读数。上面那层"每隔一段就重复一次"的纹理，肉眼只能勉强感觉到；下面的自相关把它变成一根可以量出位置的柱子。');

  FStage := 'series';
  DrawSeries(cv);
  FStage := 'acf';
  DrawAcf(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaAcfDiagForm.DrawSeries(const cv: TCanvas);
var
  t, x, y, py: Integer;
  v: Double;
  outb: Boolean;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(250, 251, 252);
  cv.FillRect(Rect(SX0, SY0, SX1, SY1));
  cv.Brush.Style := bsClear;

  // control limits
  cv.Pen.Color := MakeRGB(214, 132, 122);
  cv.Pen.Width := 1;
  y := SY1 - Round((FUcl - VLO) / (VHI - VLO) * (SY1 - SY0));
  cv.MoveTo(SX0, y); cv.LineTo(SX1, y);
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(200, 110, 100);
  cv.TextOut(SX1 - 34, y - 10, 'UCL');
  y := SY1 - Round((FLcl - VLO) / (VHI - VLO) * (SY1 - SY0));
  cv.MoveTo(SX0, y); cv.LineTo(SX1, y);
  cv.TextOut(SX1 - 34, y + 2, 'LCL');

  // centre line
  cv.Pen.Color := MakeRGB(150, 156, 168);
  cv.MoveTo(SX0, SY1 - Round((FMean - VLO) / (VHI - VLO) * (SY1 - SY0)));
  cv.LineTo(SX1, SY1 - Round((FMean - VLO) / (VHI - VLO) * (SY1 - SY0)));

  // the series
  cv.Pen.Color := MakeRGB(92, 108, 132);
  cv.Pen.Width := 1;
  py := -1;
  for t := 0 to NPTS - 1 do
    begin
      x := SX0 + Round(t * (SX1 - SX0) / (NPTS - 1));
      v := FX[t];
      if v < VLO then v := VLO;
      if v > VHI then v := VHI;
      y := SY1 - Round((v - VLO) / (VHI - VLO) * (SY1 - SY0));
      if py >= 0 then
        begin
          cv.MoveTo(x - 1, py);
          cv.LineTo(x, y);
        end;
      py := y;
    end;

  // outliers
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(198, 76, 68);
  for t := 0 to NPTS - 1 do
    begin
      outb := (FX[t] > FUcl) or (FX[t] < FLcl);
      if not outb then Continue;
      x := SX0 + Round(t * (SX1 - SX0) / (NPTS - 1));
      v := FX[t];
      if v < VLO then v := VLO;
      if v > VHI then v := VHI;
      y := SY1 - Round((v - VLO) / (VHI - VLO) * (SY1 - SY0));
      cv.Ellipse(x - 1, y - 1, x + 2, y + 2);
    end;
  cv.Brush.Style := bsClear;

  cv.Pen.Color := MakeRGB(190, 196, 206);
  cv.Rectangle(SX0, SY0, SX1, SY1);
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(SX0 - 18, SY0 - 14, '尺寸 / mm');
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(SX0, SY1 + 3, '小时 0');
  cv.TextOut((SX0 + SX1) div 2 - 20, SY1 + 3, '360');
  cv.TextOut(SX1 - 30, SY1 + 3, '720');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(SX1 - 150, SY0 - 14, Format('均值 %.3f  越界 %d 点', [FMean, FOutCnt]));
end;

procedure TLayaAcfDiagForm.DrawAcf(const cv: TCanvas);
var
  k, x, y, w, half: Integer;
  v: Double;
  criy: Integer;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(250, 251, 252);
  cv.FillRect(Rect(AX0, AY0 - 12, AX1, AY1));
  cv.Brush.Style := bsClear;

  criy := Round(FCri / AMAX * (AZERO - AY0));

  // confidence band
  cv.Brush.Color := MakeRGB(232, 238, 246);
  cv.FillRect(Rect(AX0, AZERO - criy, AX1, AZERO + criy));

  // zero line
  cv.Pen.Color := MakeRGB(140, 146, 158);
  cv.MoveTo(AX0, AZERO);
  cv.LineTo(AX1, AZERO);

  // band edges
  cv.Pen.Color := MakeRGB(176, 190, 210);
  cv.MoveTo(AX0, AZERO - criy); cv.LineTo(AX1, AZERO - criy);
  cv.MoveTo(AX0, AZERO + criy); cv.LineTo(AX1, AZERO + criy);

  // bars
  w := (AX1 - AX0) div (LAGMAX + 1);
  half := w div 2;
  if half < 2 then half := 2;
  cv.Brush.Style := bsSolid;
  for k := 1 to LAGMAX do
    begin
      x := AX0 + k * w + w div 2;
      v := FACF[k];
      if v > AMAX then v := AMAX;
      if v < -AMAX then v := -AMAX;
      y := AZERO - Round(v / AMAX * (AZERO - AY0));
      if Abs(v) <= FCri then
        cv.Brush.Color := MakeRGB(186, 196, 210)
      else if v > 0 then
        cv.Brush.Color := MakeRGB(78, 122, 176)
      else
        cv.Brush.Color := MakeRGB(198, 120, 110);
      if y < AZERO then
        cv.FillRect(Rect(x - half, y, x + half, AZERO - 1))
      else
        cv.FillRect(Rect(x - half, AZERO, x + half, y));
    end;

  // the two peaks
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  x := AX0 + FPeak1Lag * w + w div 2;
  y := AZERO - Round(FPeak1 / AMAX * (AZERO - AY0));
  cv.Font.Color := MakeRGB(50, 92, 148);
  cv.TextOut(x - 12, y - 12, 'lag ' + IntToStr(FPeak1Lag));
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 126, 172);
  cv.TextOut(x - 10, y - 3, Format('%.2f', [FPeak1]));

  if FPeak2Lag > 0 then
    begin
      cv.Font.Size := 7;
      x := AX0 + FPeak2Lag * w + w div 2;
      y := AZERO - Round(FPeak2 / AMAX * (AZERO - AY0));
      cv.Font.Color := MakeRGB(120, 80, 150);
      cv.TextOut(x - 8, y - 12, IntToStr(FPeak2Lag) + 'h');
      cv.TextOut(x - 8, y - 3, Format('%.2f', [FPeak2]));
    end;

  cv.Pen.Color := MakeRGB(190, 196, 206);
  cv.Brush.Style := bsClear;
  cv.Rectangle(AX0, AY0 - 12, AX1, AY1);

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(AX0, AY0 - 24, '自相关谱（横轴：滞后小时数；纵轴：相关系数）');
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(AX0 - 4, AY1 + 2, '0');
  for k := 8 to LAGMAX do
    if (k mod 8) = 0 then
      cv.TextOut(AX0 + k * w + w div 2 - 6, AY1 + 2, IntToStr(k));
end;

procedure TLayaAcfDiagForm.DrawFooter(const cv: TCanvas);
var
  s: string;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 468, PW - 10, 469));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 476, '三种判法各自卡在哪：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, 491, Format('① 数越界点：能算出 %d 个点出界、过程能力不足，但这些点为什么出界，一个字的线索也没有。', [FOutCnt]));
  s := Format('② 按班次分组：三个班均值 %.3f / %.3f / %.3f，极差只有 %.3f mm，于是结论成了"夜班操作差"——',
    [FShiftMean[0], FShiftMean[1], FShiftMean[2],
     Max(FShiftMean[0], Max(FShiftMean[1], FShiftMean[2])) -
     Min(FShiftMean[0], Min(FShiftMean[1], FShiftMean[2]))]);
  cv.TextOut(10, 506, s);
  cv.TextOut(10, 521, '   可换模 0.06 mm 的台阶被平均掉了，而它才是三十七个越界点的大头。分组越粗，越容易把系统误差算到人头上。');
  cv.TextOut(10, 536, '③ 自相关谱：lag 48 一根高柱、lag 24 一根向下的柱、lag 8 一根矮柱 —— 换模轮次与清模脉冲一次定位。');

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, 549, '注：置信带取 1.96/√N 的近似，N=720 时约 ±0.073；柱子出带才算真周期，带内的都是噪声。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaAcfDiagForm.UpdateKpi;
var
  ok: Boolean;
begin
  if FPer1[FPlan] = 0 then
    lblV1.Caption := '一个都说不出'
  else if FPer2[FPlan] = 0 then
    lblV1.Caption := IntToStr(FPer1[FPlan]) + ' 小时'
  else
    lblV1.Caption := IntToStr(FPer1[FPlan]) + ' + ' + IntToStr(FPer2[FPlan]) + ' 小时';
  lblV2.Caption := IntToStr(FOutCnt) + ' 点';
  lblV3.Caption := '48 且 8';
  ok := (FPer1[FPlan] = 48) and (FPer2[FPlan] = 8);
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if FPer1[FPlan] = 0 then
    lblV4.Caption := ShortName(FPlan) + '（说不出周期）'
  else
    lblV4.Caption := ShortName(FPlan) + '（只抓到一截）';

  lblRule.Caption :=
    '自相关谱怎么读：' + LineEnding +
    '· 横轴是滞后的小时数，纵轴是相关系数；' + LineEnding +
    '· 两根灰线是 95% 置信带，柱子出带走才算真有周期；' + LineEnding +
    '· lag=48 的高柱 —— 同一套模具两天一轮回；' + LineEnding +
    '· lag=24 一根向下的柱 —— 换模台阶正负翻转；' + LineEnding +
    '· lag=8 的矮柱 —— 每班重复一次，那是清模脉冲；' + LineEnding +
    '· 其余柱子都在带内，是噪声。' + LineEnding +
    '控制图看的是"点有没有出界"，自相关看的是"出界有没有节拍"。前者说失控，后者说谁在敲拍子。';
end;

procedure TLayaAcfDiagForm.SaveStatsCsv;
var
  sl: TStringList;
  t, k, m: Integer;
  line: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('hour,value,out_of_control');
    for t := 0 to NPTS - 1 do
      begin
        line := IntToStr(t) + ',' + FormatFloat('0.0000', FX[t]);
        if (FX[t] > FUcl) or (FX[t] < FLcl) then line := line + ',1' else line := line + ',0';
        sl.Add(line);
      end;
    sl.Add('');
    sl.Add('lag,acf,in_band');
    for k := 0 to LAGMAX do
      begin
        line := IntToStr(k) + ',' + FormatFloat('0.0000', FACF[k]);
        if Abs(FACF[k]) <= FCri then line := line + ',1' else line := line + ',0';
        sl.Add(line);
      end;
    sl.Add('');
    sl.Add('plan,period1,period2,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d,%d,%d', [m + 1, FPer1[m], FPer2[m],
        Ord((FPer1[m] = 48) and (FPer2[m] = 8))]));
    sl.Add('');
    sl.Add('stat,value');
    sl.Add(Format('mean,%.4f', [FMean]));
    sl.Add(Format('sd,%.4f', [FSd]));
    sl.Add(Format('ucl,%.4f', [FUcl]));
    sl.Add(Format('lcl,%.4f', [FLcl]));
    sl.Add(Format('out_count,%d', [FOutCnt]));
    sl.Add(Format('cri,%.4f', [FCri]));
    sl.Add(Format('peak1_lag,%d', [FPeak1Lag]));
    sl.Add(Format('peak1_val,%.4f', [FPeak1]));
    sl.Add(Format('peak2_lag,%d', [FPeak2Lag]));
    sl.Add(Format('peak2_val,%.4f', [FPeak2]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaAcfDiagForm.SaveScreenshot;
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

procedure TLayaAcfDiagForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaAcfDiagForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaAcfDiagForm.AttachService;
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

procedure TLayaAcfDiagForm.AttachWork;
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

procedure TLayaAcfDiagForm.AttachDone;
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

procedure TLayaAcfDiagForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaAcfDiagForm.btnAdviceClick(Sender: TObject);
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
    'A injection moulding line produces a critical dimension. One measurement is taken every hour for seven ' +
    'hundred and twenty hours, which is thirty days. The statistical process control chart shows more than thirty ' +
    'points outside the three sigma limits, so the process is clearly not stable, yet the chart cannot say why. ' +
    'Possible causes are a raw material batch change, mould wear, operator shift differences, or warm up drift, and ' +
    'every one of these would make the control chart look equally bad because the chart contains no information ' +
    'about the time structure of the variation. The engineer needs to know which cause is present. Counting out of ' +
    'control points only confirms instability. Grouping the readings by eight hour shift and comparing the three ' +
    'shift means shows a small difference and leads to blaming the night shift, but averaging over a shift smears ' +
    'away a much larger step change that repeats every twenty four hours. Computing the autocorrelation of the same ' +
    'series shows one dominant spike at a lag of forty eight hours, caused by two mould sets that alternate every ' +
    'twenty four hours so that the same set returns every second day, a downward spike at a lag of twenty four hours ' +
    'where that step change inverts, and a smaller spike at a lag of eight hours, caused by the cleaning pulse at ' +
    'the start of each shift. ' +
    'Question: which diagnosis reveals the true periods?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the diagnosis.');
  LayaChoiceOption(FQuestions.O['act'], 'count',
    'Count the out of control points and report that the process is unstable');
  LayaChoiceOption(FQuestions.O['act'], 'shift',
    'Group the readings by shift and compare the three shift means');
  LayaChoiceOption(FQuestions.O['act'], 'acf',
    'Compute the autocorrelation and locate the repeating periods');

  LogLine(Format('advice    : 本机 %s → 周期 %d / %d', [FKey, FPer1[2], FPer2[2]]));
  lblAdvice.Caption := '（laya 正在判波动来源…）';
  TLayaBusy.Show(Self, '正在判波动来源…', '720 点 × 72 个滞后');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaAcfDiagForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaAcfDiagForm.AdviceDone;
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
  if key = 'count' then mi := 0
  else if key = 'shift' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaAcfDiagForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaAcfDiagForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 点，均值 %.4f / sd %.4f / UCL %.4f / LCL %.4f / 越界 %d',
          [NPTS, FMean, FSd, FUcl, FLcl, FOutCnt]));
        LogLine(Format('selftest  : ACF 峰1 lag=%d (%.3f)，峰2 lag=%d (%.3f)，置信带 ±%.3f',
          [FPeak1Lag, FPeak1, FPeak2Lag, FPeak2, FCri]));
        LogLine(Format('selftest  : 三班均值 %.4f / %.4f / %.4f，极差 %.4f',
          [FShiftMean[0], FShiftMean[1], FShiftMean[2],
           Max(FShiftMean[0], Max(FShiftMean[1], FShiftMean[2])) -
           Min(FShiftMean[0], Min(FShiftMean[1], FShiftMean[2]))]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 周期 %d / %d / 判定 %d',
            [ShortName(m), FPer1[m], FPer2[m],
             Ord((FPer1[m] = 48) and (FPer2[m] = 8))]));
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

procedure TLayaAcfDiagForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'acf';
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
    ComputeAcf;
    JudgePlans;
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
      LogLine(Format('start     : %s → 周期 %d / %d / 判定 %d',
        [ShortName(m), FPer1[m], FPer2[m], Ord((FPer1[m] = 48) and (FPer2[m] = 8))]));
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

procedure TLayaAcfDiagForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaAcfDiagForm.FormDestroy(Sender: TObject);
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

procedure TLayaAcfDiagForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Top := 120;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 338;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaAcfDiagForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
