unit _233_Laya_BessArb_LCL_Frm;
// ============================================================================
//  _233_Laya_BessArb - factory battery storage, peak/valley arbitrage
//  (Lazarus/LCL port of the Delphi VCL demo).
//
//  Why this demo exists: a factory that already bought a 500 kWh battery still
//  schedules it by hand off the tariff sheet - valleys never filled, peaks
//  discharged too early - and the demand charge is billed on the worst hour.
//  This screen lays the 24-hour tariff, the net load, the charge/discharge plan
//  and the SOC window on one board, then solves the plan with a dynamic program
//  over (SOC state x power step) and an outer sweep over the demand cap.
//
//  Port notes:
//    * the DP is reproduced operation-for-operation, including the state
//      quantisation (states are 12.5 kWh apart, the transition is rounded to
//      the nearest state) and the strict ">" tie break, so the hourly plan is
//      comparable to the original run;
//    * every numeric constant is declared typed Double. FPC types a bare real
//      literal as Single when it meets an Integer operand, which would silently
//      shift the transition arithmetic (see Q:\Porting_KB\22_laya_port.md §51);
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _233_Laya_BessArb_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   solve the default 10-90% window, snapshot, exit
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
  NH = 24;
  // Typed on purpose - see the §51 note in the unit header.
  CAP: Double = 500.0;            // battery capacity, kWh
  PMAX: Double = 200.0;           // inverter power, kW
  ETA: Double = 0.95;             // one-way efficiency
  CYC: Double = 0.10;             // cycle wear, yuan per kWh throughput
  CAPEX: Double = 800.0;          // unit capex, yuan per kWh
  DEMAND_DAY: Double = 45 / 30;   // 45 yuan per kW per month, spread over a day
  KSTEP: Double = 12.5;           // SOC discretisation, kWh
  NST = 41;                       // 0..500 kWh in 12.5 kWh steps
  SOCLO_MIN: Double = 5.0; SOCLO_MAX: Double = 45.0;
  SOCHI_MIN: Double = 55.0; SOCHI_MAX: Double = 95.0;
  SOC_INIT: Double = 50.0;
  CAPMIN: Double = 380.0; CAPMAX: Double = 900.0; CAPSTEP: Double = 40.0; NCAP = 14;

type
  TLayaBessForm = class(TForm)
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
    btnOptimize: TButton;
    btnNoBatt: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnOptimizeClick(Sender: TObject);
    procedure btnNoBattClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FPrice, FLoad, FPV, FNet: array[0..NH - 1] of Double;
    FP: array[0..NH - 1] of Double;      // charge/discharge power, kW (plus = discharge)
    FSocK: array[0..NH] of Double;       // SOC at the end of each hour, kWh
    FSocLo, FSocHi: Double;              // SOC window, percent
    FSel: Integer;                       // hour under inspection
    FArb, FCycle, FPeakSave, FNetGain, FCycles, FPayback, FBestCap: Double;
    FUseBatt: Boolean;
    FDrag: Integer;                      // 0 none / 1 lower bound / 2 upper bound
    FDragging: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FState: TZ_JsonObject;
    FStates: TStringList;
    FRes: TLayaResult;
    FLayaPick: string;
    FTopProb: Double;
    DPVal: array[0..NH, 0..NST - 1] of Double;
    DPAct: array[0..NH - 1, 0..NST - 1] of Integer;
    DPPrev: array[0..NH - 1, 0..NST - 1] of Integer;
    procedure LayoutAll;
    procedure InitProfile;
    procedure Solve;
    procedure ApplyPlanToSoc;
    procedure ComputeMetrics;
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
    function  PriceAt(h: Integer): Double;
    function  SocPx(const pct: Double): Integer;
    function  PriceColor(const p: Double): TColor;
    function  VerdictText: string;
    function  LocalKey: string;
  end;

var
  LayaBessForm: TLayaBessForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E4E6EA);
  CL_VALLEY = TColor($00C8B08A);
  CL_FLAT = TColor($00A8A8A8);
  CL_PEAK = TColor($00508CD8);
  CL_TOP = TColor($003030C0);

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

// FPC's Format('%f') rounds a 15-digit decimal rendering of the value, not the
// value itself: 287.5/500*100 is stored a hair below 57.5, yet Format('%.0f')
// printed "58". Round() looks at the real binary value, which is what the
// Delphi build did, so the hourly SOC column stays comparable. See §52.
function F0(const v: Double): string;
begin
  Result := IntToStr(Round(v));
end;

// LCL has no Math.IfThen for strings; this keeps the verdict line readable.
function PickState(const p: Double): string;
begin
  if p > 0.5 then Result := '放电'
  else if p < -0.5 then Result := '充电'
  else Result := '待机';
end;

function TLayaBessForm.PriceAt(h: Integer): Double;
begin
  Result := FPrice[h];
end;

function TLayaBessForm.PriceColor(const p: Double): TColor;
begin
  if p >= 1.0 then Result := CL_TOP
  else if p >= 0.9 then Result := CL_PEAK
  else if p <= 0.35 then Result := CL_VALLEY
  else Result := CL_FLAT;
end;

procedure TLayaBessForm.InitProfile;
var
  h: Integer;
begin
  // Time-of-use tariff: valley 0.26 (23:00-07:00), flat 0.60, peak 1.08
  // (17:00-21:00), top 1.35 (12:00-14:00).
  for h := 0 to NH - 1 do
    begin
      if (h <= 6) or (h >= 23) then FPrice[h] := 0.26
      else if (h = 12) or (h = 13) then FPrice[h] := 1.35
      else if (h >= 17) and (h <= 20) then FPrice[h] := 1.08
      else FPrice[h] := 0.60;
    end;
  // Two-shift factory load, kW.
  FLoad[0] := 182; FLoad[1] := 165; FLoad[2] := 158; FLoad[3] := 152;
  FLoad[4] := 160; FLoad[5] := 205; FLoad[6] := 325; FLoad[7] := 486;
  FLoad[8] := 618; FLoad[9] := 682; FLoad[10] := 704; FLoad[11] := 662;
  FLoad[12] := 520; FLoad[13] := 545; FLoad[14] := 700; FLoad[15] := 722;
  FLoad[16] := 690; FLoad[17] := 748; FLoad[18] := 762; FLoad[19] := 740;
  FLoad[20] := 706; FLoad[21] := 420; FLoad[22] := 300; FLoad[23] := 242;
  // Rooftop PV, kW (noon hump).
  for h := 0 to NH - 1 do FPV[h] := 0;
  FPV[8] := 35; FPV[9] := 92; FPV[10] := 132; FPV[11] := 152;
  FPV[12] := 148; FPV[13] := 118; FPV[14] := 76; FPV[15] := 34;
  for h := 0 to NH - 1 do FNet[h] := FLoad[h] - FPV[h];
end;

function TLayaBessForm.SocPx(const pct: Double): Integer;
begin
  // SOC panel: y 452 is 0%, y 382 is 100%.
  Result := 452 - Round(pct / 100 * 70);
end;

procedure TLayaBessForm.Solve;
var
  k, h, s, a, ns, bestS: Integer;
  cape, nk, socLo, socHi, p, delta, g, bestV, maxNet, v, initK: Double;
  act: array[0..8] of Double;
begin
  act[0] := -200; act[1] := -150; act[2] := -100; act[3] := -50; act[4] := 0;
  act[5] := 50; act[6] := 100; act[7] := 150; act[8] := 200;

  socLo := FSocLo / 100 * CAP;
  socHi := FSocHi / 100 * CAP;
  initK := SOC_INIT / 100 * CAP;
  maxNet := 0;
  for h := 0 to NH - 1 do if FNet[h] > maxNet then maxNet := FNet[h];

  bestV := -1E18;
  FBestCap := maxNet;

  if not FUseBatt then
    begin
      for h := 0 to NH - 1 do FP[h] := 0;
      FBestCap := maxNet;
      ApplyPlanToSoc;
      ComputeMetrics;
      Exit;
    end;

  for k := 0 to NCAP - 1 do
    begin
      cape := CAPMIN + k * CAPSTEP;
      if cape > CAPMAX then Break;
      if cape < 60 then Continue;
      for s := 0 to NST - 1 do
        begin
          DPVal[0, s] := -1E18;
          DPAct[0, s] := 4; DPPrev[0, s] := s;
        end;
      DPVal[0, Round(initK / KSTEP)] := 0;

      for h := 0 to NH - 1 do
        begin
          for s := 0 to NST - 1 do
            DPVal[h + 1, s] := -1E18;
          for s := 0 to NST - 1 do
            begin
              if DPVal[h, s] <= -1E17 then Continue;
              for a := 0 to 8 do
                begin
                  p := act[a];
                  // Discharging costs 1/eta of stored energy, charging stores eta.
                  if p >= 0 then delta := -p / ETA else delta := -p * ETA;
                  nk := s * KSTEP + delta;
                  if nk < socLo - 0.01 then Continue;
                  if nk > socHi + 0.01 then Continue;
                  if FNet[h] - p > cape + 0.001 then Continue;
                  ns := Round(nk / KSTEP);
                  if ns < 0 then ns := 0;
                  if ns > NST - 1 then ns := NST - 1;
                  g := DPVal[h, s] + FPrice[h] * p - CYC * Abs(p);
                  if g > DPVal[h + 1, ns] then
                    begin
                      DPVal[h + 1, ns] := g;
                      DPAct[h, ns] := a;
                      DPPrev[h, ns] := s;
                    end;
                end;
            end;
        end;

      // Close the day: SOC may end within 25 kWh of where it started.
      bestS := -1;
      for s := 0 to NST - 1 do
        begin
          if DPVal[NH, s] <= -1E17 then Continue;
          if Abs(s * KSTEP - initK) > 26 then Continue;
          v := DPVal[NH, s] + (maxNet - cape) * DEMAND_DAY;
          if v > bestV then
            begin
              bestV := v; bestS := s; FBestCap := cape;
            end;
        end;

      if bestS >= 0 then
        begin
          // Walk the plan back and write the quantised states into the SOC
          // curve, so the board and the model cannot disagree.
          s := bestS;
          FSocK[NH] := s * KSTEP;
          for h := NH - 1 downto 0 do
            begin
              a := DPAct[h, s];
              FP[h] := act[a];
              s := DPPrev[h, s];
              FSocK[h] := s * KSTEP;
            end;
          FSocK[0] := initK;
        end;
    end;

  ComputeMetrics;
end;

procedure TLayaBessForm.ApplyPlanToSoc;
var
  h: Integer;
  kwh: Double;
begin
  kwh := SOC_INIT / 100 * CAP;
  FSocK[0] := kwh;
  for h := 0 to NH - 1 do
    begin
      if FP[h] >= 0 then kwh := kwh - FP[h] / ETA
      else kwh := kwh - FP[h] * ETA;
      if kwh < 0 then kwh := 0;
      if kwh > CAP then kwh := CAP;
      FSocK[h + 1] := kwh;
    end;
end;

procedure TLayaBessForm.ComputeMetrics;
var
  h: Integer;
  tot, maxNet: Double;
begin
  FArb := 0; tot := 0; maxNet := 0;
  for h := 0 to NH - 1 do
    begin
      FArb := FArb + FPrice[h] * FP[h];
      tot := tot + Abs(FP[h]);
      if FNet[h] > maxNet then maxNet := FNet[h];
    end;
  FCycle := CYC * tot;
  FCycles := tot / 2 / CAP;
  if FUseBatt and (FBestCap < maxNet) then FPeakSave := (maxNet - FBestCap) * DEMAND_DAY
  else FPeakSave := 0;
  FNetGain := FArb - FCycle + FPeakSave;
  if FNetGain > 1 then FPayback := (CAP * CAPEX) / (FNetGain * 365)
  else FPayback := 9999;
end;

function TLayaBessForm.VerdictText: string;
begin
  if not FUseBatt then
    Result := '不装电池 → 全天市电直供，日净收益 0 元，只付原始电费'
  else if FNetGain <= 0 then
    Result := Format('日净收益 %.0f 元 → 这套配置不划算，别上', [FNetGain])
  else if FPayback <= 3.0 then
    Result := Format('日净收益 %.0f 元，回收期 %.1f 年 → 值得上', [FNetGain, FPayback])
  else if FPayback <= 5.5 then
    Result := Format('日净收益 %.0f 元，回收期 %.1f 年 → 可上，盯紧电价政策', [FNetGain, FPayback])
  else
    Result := Format('日净收益 %.0f 元，回收期 %.1f 年 → 先谈补贴再说', [FNetGain, FPayback]);
end;

function TLayaBessForm.LocalKey: string;
begin
  if (FSocHi - FSocLo) >= 70 then Result := 'aggressive'
  else if (FSocHi - FSocLo) <= 40 then Result := 'conservative'
  else Result := 'balanced';
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaBessForm.Render;
var
  h, x, y, y0: Integer;
  maxP: Double;
begin
  if FChart = nil then Exit;
  maxP := 1.45;

  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 11;
      Font.Color := CL_INK;
      TextOut(14, 4, '储能峰谷套利 —— 24 小时充放电计划');
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(14, 24, Format('电池 %.0f kWh / %.0f kW，单向效率 %.0f', [CAP, PMAX, ETA * 100]) + '%' +
        '｜净负荷 = 负荷 − 光伏｜拖 SOC 面板两条横线改窗口，松手自动重排');

      // ---------- 1) tariff ----------
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(58, 40, '分时电价（元/kWh）');
      FramePx(FChart.Canvas, Rect(58, 54, 600, 152), CL_GRID, 1);
      for h := 0 to NH - 1 do
        begin
          x := 64 + h * 22;
          y0 := 150;
          y := y0 - Round(FPrice[h] / maxP * 88);
          Brush.Color := PriceColor(FPrice[h]);
          FillRect(Rect(x + 1, y, x + 19, y0));
          if h = FSel then
            begin
              Pen.Color := CL_INK;
              Pen.Width := 2;
              Rectangle(x, y - 2, x + 20, y0 + 1);
              Pen.Width := 1;
            end;
        end;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      TextOut(36, 56, '1.35');
      TextOut(36, 100, '0.60');
      TextOut(36, 140, '0.26');

      for h := 0 to NH - 1 do
        if h mod 2 = 0 then
          TextOut(64 + h * 22 + 5, 156, Format('%d', [h]));

      // ---------- 2) net load ----------
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(58, 172, '净负荷（kW）与需量上限');
      FramePx(FChart.Canvas, Rect(58, 186, 600, 262), CL_GRID, 1);
      for h := 0 to NH - 1 do
        begin
          x := 64 + h * 22 + 10;
          y := 258 - Round(FNet[h] / 800 * 72);
          if h = 0 then
            begin
              Pen.Color := CL_ACC;
              Pen.Width := 2;
              MoveTo(x, y);
            end
          else LineTo(x, y);
        end;
      Pen.Width := 1;
      if FUseBatt then
        begin
          Pen.Color := CL_BAD;
          Pen.Style := psDash;
          y := 258 - Round(FBestCap / 800 * 72);
          MoveTo(60, y);
          LineTo(598, y);
          Pen.Style := psSolid;
          Brush.Color := clWhite;
          Font.Size := 7;
          Font.Color := CL_BAD;
          TextOut(452, y - 11, Format('需量上限 %.0f kW', [FBestCap]));
        end;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      TextOut(38, 188, '800');
      TextOut(44, 254, '0');

      // ---------- 3) charge / discharge ----------
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(58, 276, '充放电功率（kW，正=放电 / 负=充电）');
      FramePx(FChart.Canvas, Rect(58, 290, 600, 352), CL_GRID, 1);
      Pen.Color := CL_GRID;
      MoveTo(60, 321);
      LineTo(598, 321);
      for h := 0 to NH - 1 do
        begin
          if Abs(FP[h]) < 0.5 then Continue;
          x := 64 + h * 22;
          if FP[h] > 0 then
            begin
              y := 321 - Round(FP[h] / PMAX * 28);
              Brush.Color := CL_GOOD;
              FillRect(Rect(x + 3, y, x + 17, 320));
            end
          else
            begin
              y := 321 + Round(-FP[h] / PMAX * 28);
              Brush.Color := CL_PEAK;
              FillRect(Rect(x + 3, 322, x + 17, y));
            end;
        end;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      TextOut(32, 292, '200');
      TextOut(36, 318, '0');
      TextOut(26, 342, '-200');

      // ---------- 4) SOC ----------
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(58, 366, 'SOC 窗口（%）：拖红/绿两条横线');
      FramePx(FChart.Canvas, Rect(58, 380, 600, 456), CL_GRID, 1);
      Brush.Color := TColor($00F1F5F1);
      FillRect(Rect(60, SocPx(FSocHi), 598, SocPx(FSocLo)));
      Pen.Color := CL_BAD;
      Pen.Width := 3;
      MoveTo(60, SocPx(FSocLo));
      LineTo(598, SocPx(FSocLo));
      Pen.Color := CL_GOOD;
      MoveTo(60, SocPx(FSocHi));
      LineTo(598, SocPx(FSocHi));
      Pen.Width := 1;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_BAD;
      TextOut(604, SocPx(FSocLo) - 5, Format('%.0f', [FSocLo]));
      Font.Color := CL_GOOD;
      TextOut(604, SocPx(FSocHi) - 5, Format('%.0f', [FSocHi]));

      Pen.Color := CL_INK;
      Pen.Width := 2;
      for h := 0 to NH do
        begin
          x := 64 + h * 22;
          if x > 596 then x := 596;
          y := SocPx(FSocK[h] / CAP * 100);
          if h = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      Pen.Width := 1;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      TextOut(34, 382, '100');
      TextOut(40, 448, '0');

      // ---------- 5) verdict ----------
      FramePx(FChart.Canvas, Rect(12, 462, PW - 12, 514), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 9;
      Font.Style := [fsBold];
      Font.Color := CL_INK;
      TextOut(18, 466, VerdictText);
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(18, 486, Format('套利 %.0f 元 + 削峰 %.0f 元 − 循环 %.0f 元 = 日净 %.0f 元；全天 %.1f 次循环',
        [FArb, FPeakSave, FCycle, FNetGain, FCycles]));
      if FSel >= 0 then
        TextOut(18, 500, Format('第 %d 时：电价 %.2f，净负荷 %.0f kW，电池 ', [FSel, FPrice[FSel], FNet[FSel]]) +
          Format('%.0f kW（%s），SOC %.0f%% → %.0f%%',
          [FP[FSel], PickState(FP[FSel]),
           FSocK[FSel] / CAP * 100, FSocK[FSel + 1] / CAP * 100]));

      // ---------- 6) assumptions ----------
      FramePx(FChart.Canvas, Rect(12, 520, PW - 12, PH - 6), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(18, 524, '算法：24 时段 × SOC 41 档 × 9 个功率挡位的 DP，外层再扫 14 档需量上限，取总收益最大的一组；不是贪心，也不会把电池用到没电。');
      TextOut(18, 540, '不算：容量衰减到 80% 的更换、需求响应补贴、现货偏差考核——这三项要上项目得另算；表里的钱也不含增值税。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBessForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 元', [FNetGain]);
  if FPayback > 900 then lblV2.Caption := '—'
  else lblV2.Caption := Format('%.1f 年', [FPayback]);
  lblV3.Caption := Format('%.0f 元', [FArb]);
  lblV4.Caption := Format('%.0f 元', [FPeakSave]);
  lblV5.Caption := Format('SOC %.0f–%.0f%%，%.0f 次循环', [FSocLo, FSocHi, FCycles]);
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaBessForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  h: Integer;
begin
  if Button <> mbLeft then Exit;
  // Dragging the two SOC bound lines
  if (Y >= 376) and (Y <= 460) and (X >= 56) and (X <= 604) then
    begin
      if Abs(Y - SocPx(FSocLo)) <= 6 then FDrag := 1
      else if Abs(Y - SocPx(FSocHi)) <= 6 then FDrag := 2
      else FDrag := 0;
      if FDrag <> 0 then
        begin
          FDragging := True;
          BoardMouseMove(Sender, Shift, X, Y);
          Exit;
        end;
    end;
  // Selecting an hour
  if (X >= 56) and (X <= 604) and (Y >= 46) and (Y <= 340) then
    begin
      h := (X - 64) div 22;
      if (h >= 0) and (h <= NH - 1) then
        begin
          FSel := h;
          Render;
          UpdateKpi;
        end;
    end;
end;

procedure TLayaBessForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  pct: Double;
begin
  if not FDragging then Exit;
  pct := (452 - Y) / 70 * 100;
  if pct < 0 then pct := 0;
  if pct > 100 then pct := 100;
  pct := Round(pct);
  if FDrag = 1 then
    begin
      if pct < SOCLO_MIN then pct := SOCLO_MIN;
      if pct > SOCLO_MAX then pct := SOCLO_MAX;
      if pct > FSocHi - 15 then pct := FSocHi - 15;
      FSocLo := pct;
    end
  else if FDrag = 2 then
    begin
      if pct < SOCHI_MIN then pct := SOCHI_MIN;
      if pct > SOCHI_MAX then pct := SOCHI_MAX;
      if pct < FSocLo + 15 then pct := FSocLo + 15;
      FSocHi := pct;
    end;
  Solve;
  Render;
  UpdateKpi;
end;

procedure TLayaBessForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button <> mbLeft) or (not FDragging) then Exit;
  FDragging := False;
  FDrag := 0;
  LogLine(Format('soc        : 窗口 %.0f–%.0f%% → 日净 %.0f 元，回收 %.1f 年',
    [FSocLo, FSocHi, FNetGain, FPayback]));
  SaveStatsCsv;
end;

procedure TLayaBessForm.btnOptimizeClick(Sender: TObject);
begin
  FUseBatt := True;
  FSocLo := 10; FSocHi := 90;
  Solve;
  Render;
  UpdateKpi;
  LogLine(Format('optimize   : 窗口 10–90%% → 套利 %.0f，削峰 %.0f，净 %.0f，回收 %.1f 年',
    [FArb, FPeakSave, FNetGain, FPayback]));
  SaveStatsCsv;
end;

procedure TLayaBessForm.btnNoBattClick(Sender: TObject);
begin
  FUseBatt := False;
  Solve;
  Render;
  UpdateKpi;
  LogLine('no-battery : 全时段待机，只剩原始电费');
  SaveStatsCsv;
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaBessForm.AttachService;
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

procedure TLayaBessForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
    // Connect only opens the channel; ping proves the far end is alive.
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

procedure TLayaBessForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机 DP 照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaBessForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaBessForm.btnAdviceClick(Sender: TObject);
var
  h: Integer;
  state: string;
  peak, valley: Double;
begin
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('advice skip: runner busy');
      Exit;
    end;
  if FAttachPending then
    begin
      LogLine('advice skip: attach pending');
      Exit;
    end;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  peak := 0; valley := 99;
  for h := 0 to NH - 1 do
    begin
      if FPrice[h] > peak then peak := FPrice[h];
      if FPrice[h] < valley then valley := FPrice[h];
    end;

  state := Format(
    'A factory has a %.0f kWh / %.0f kW battery. Daily load peaks at %.0f kW, rooftop PV peaks at 152 kW. ' +
    'Time-of-use price runs from %.2f to %.2f yuan per kWh with a sharp noon and evening peak. ' +
    'The local dynamic program with SOC window %.0f to %.0f percent earns %.0f yuan arbitrage and %.0f yuan demand-charge saving per day, ' +
    'cycle cost %.0f yuan, net %.0f yuan per day, payback %.1f years. ' +
    'Question: how aggressively should the SOC window be used?',
    [CAP, PMAX, 722.0, valley, peak, FSocLo, FSocHi, FArb, FPeakSave, FCycle, FNetGain, FPayback]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'posture', 'Pick the battery operating posture.');
  LayaChoiceOption(FQuestions.O['posture'], 'conservative', 'Conservative, narrow SOC window, long life');
  LayaChoiceOption(FQuestions.O['posture'], 'balanced', 'Balanced window');
  LayaChoiceOption(FQuestions.O['posture'], 'aggressive', 'Aggressive, full window for arbitrage');

  LogLine(Format('advice     : 本机 %s（窗口 %.0f–%.0f%%）', [LocalKey, FSocLo, FSocHi]));
  lblAdvice.Caption := '（laya 正在看这套电池…）';
  TLayaBusy.Show(Self, '正在判策略…', '模型看档位，本机跑 DP');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaBessForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaBessForm.AdviceDone;
var
  a: TLayaAnswer;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('posture');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '一致 → 按 DP 出来的时段表执行。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '不一致 → 以本机 DP 的日净收益与回收期为准。';
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaBessForm.SaveStatsCsv;
var
  sl: TStringList;
  h: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('soc_lo|%.1f', [FSocLo]));
    sl.Add(Format('soc_hi|%.1f', [FSocHi]));
    sl.Add(Format('peak_cap_kw|%.0f', [FBestCap]));
    sl.Add(Format('arbitrage_yuan|%.1f', [FArb]));
    sl.Add(Format('demand_saving_yuan|%.1f', [FPeakSave]));
    sl.Add(Format('cycle_cost_yuan|%.1f', [FCycle]));
    sl.Add(Format('net_gain_yuan|%.1f', [FNetGain]));
    sl.Add(Format('cycles_per_day|%.3f', [FCycles]));
    sl.Add(Format('payback_year|%.2f', [FPayback]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    for h := 0 to NH - 1 do
      sl.Add('hour_' + Format('%02d', [h]) + '|price=' + Format('%.2f', [FPrice[h]]) +
        ',net=' + F0(FNet[h]) + ',p=' + F0(FP[h]) +
        ',soc_after=' + F0(FSocK[h + 1] / CAP * 100));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaBessForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaBessForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaBessForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FSocLo := 10; FSocHi := 90; FUseBatt := True;
        Solve;
        Render;
        UpdateKpi;
        LogLine(Format('selftest   : DP 窗口 10–90%% → 套利 %.0f，削峰 %.0f，循环 %.0f，净 %.0f，回收 %.1f 年',
          [FArb, FPeakSave, FCycle, FNetGain, FPayback]));
        LogLine(Format('selftest   : 需量上限 %.0f kW，%.1f 次循环，本地档位 %s',
          [FBestCap, FCycles, LocalKey]));
        SaveStatsCsv;
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaBessForm.FormCreate(Sender: TObject);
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
  FTopProb := 0;
  FSocLo := 10; FSocHi := 90; FSel := 15; FUseBatt := True;
  FDragging := False; FDrag := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  InitProfile;
  Solve;

  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : 窗口 %.0f–%.0f%%，套利 %.0f，削峰 %.0f，净 %.0f 元/日，回收 %.1f 年',
    [FSocLo, FSocHi, FArb, FPeakSave, FNetGain, FPayback]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBessForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaBessForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaBessForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaBessForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
