unit _217_Laya_RelayCoord_LCL_Frm;
// ============================================================================
//  _217_Laya_RelayCoord_LCL - 继电保护定值 · 越级跳闸从哪来（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_217_Laya_RelayCoord (VCL). Same three IEC
//  60255 inverse curves, same 0.3 s discrimination requirement, same sweep.
//
//  Why this demo exists: a 10 kV feeder has three overcurrent relays in series
//  (customer incomer / feeder / transformer LV side). The setting sheet is
//  calculated, but in the field one replaced breaker or one added line breaks
//  the coordination. The result is not "a trip", it is a trip at the WRONG
//  level: the transformer trips before the customer relay, and one line fault
//  drops a whole busbar. Here the three curves are drawn on log-log axes and
//  the discrimination margin is computed at every fault current.
//
//  t = TMS * 0.14 / ((I/Is)^0.02 - 1)      (IEC 60255 standard inverse)
//
//  Deviation from the VCL original: the current-fault marker on the margin
//  strip was drawn AFTER the bitmap had been handed to the TImage, so it never
//  appeared on screen. It is drawn before the assign here, which is what the
//  caption promises.
//
//  Files next to the exe:
//      _217_Laya_RelayCoord_LCL_service.json / _run.log / _stats.csv
//      _217_Laya_RelayCoord_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   set 4 kA, sweep the range, capture, save, exit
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
  PW = 660;                 // main plot bitmap width
  PH = 470;
  CW = 660;                 // margin strip width
  CH = 84;
  PLOT_L = 62;
  PLOT_T = 22;
  PLOT_W = 574;
  PLOT_H = 404;
  I_MIN = 0.3;              // kA
  I_MAX = 20.0;
  T_MIN = 0.01;             // s
  T_MAX = 100.0;
  MARGIN_OK = 0.30;         // required discrimination margin, seconds
  SCAN_LO = 1.2;
  SCAN_HI = 12.0;

type
  TLayaRelayForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgPlot: TImage;
    lblCurveCap: TLabel;
    imgCurve: TImage;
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
    btnScan: TButton;
    btnReset: TButton;
    btnFast: TButton;
    btnSlowUp: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnScanClick(Sender: TObject);
    procedure btnFastClick(Sender: TObject);
    procedure btnSlowUpClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure PlotMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure PlotMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure PlotMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FPlot, FCurve: TBitmap;
    FIs: array[0..2] of Double;      // pickup current, kA
    FTms: array[0..2] of Double;     // time multiplier setting
    FNames: array[0..2] of string;
    FTrip: array[0..2] of Double;    // trip time at the current fault level
    FFault: Double;                  // fault current, kA
    FDragging: Boolean;
    FWorstMargin, FWorstIf: Double;  // worst discrimination margin over the sweep
    FScanned: Boolean;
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
    procedure LayoutStage;
    function Ix(const I: Double): Double;
    function Ty(const T: Double): Double;
    function TccTime(const Idx: Integer; const I: Double): Double;
    procedure Compute;
    function Margin12: Double;
    function Margin23: Double;
    function MinMargin: Double;
    procedure ScanRange;
    procedure RenderPlot;
    procedure RenderCurve;
    procedure UpdateKpi;
    function LocalKey: string;
    function VerdictText: string;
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
  LayaRelayForm: TLayaRelayForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020D0);
  CL_R1 = TColor($00C06030);
  CL_R2 = TColor($0030A030);
  CL_R3 = TColor($003080C0);

{ ---------------------------------------------------------- curve maths --- }

function TLayaRelayForm.Ix(const I: Double): Double;
begin
  Result := PLOT_L + (Log10(I) - Log10(I_MIN)) / (Log10(I_MAX) - Log10(I_MIN)) * PLOT_W;
end;

function TLayaRelayForm.Ty(const T: Double): Double;
var
  tt: Double;
begin
  tt := Max(T_MIN, Min(T_MAX, T));
  Result := PLOT_T + (Log10(T_MAX) - Log10(tt)) / (Log10(T_MAX) - Log10(T_MIN)) * PLOT_H;
end;

function TLayaRelayForm.TccTime(const Idx: Integer; const I: Double): Double;
var
  m: Double;
begin
  // IEC 60255 standard inverse: t = TMS * 0.14 / ((I/Is)^0.02 - 1).
  if I <= FIs[Idx] then
    begin
      Result := 1E9;          // below pickup this stage does not move
      Exit;
    end;
  m := Power(I / FIs[Idx], 0.02) - 1;
  if m <= 1E-6 then
    Result := 1E9
  else
    Result := FTms[Idx] * 0.14 / m;
  Result := Max(0.005, Min(180, Result));
end;

procedure TLayaRelayForm.Compute;
var
  i: Integer;
begin
  for i := 0 to 2 do
    FTrip[i] := TccTime(i, FFault);
end;

function TLayaRelayForm.Margin12: Double;
begin
  Result := FTrip[1] - FTrip[0];
end;

function TLayaRelayForm.Margin23: Double;
begin
  Result := FTrip[2] - FTrip[1];
end;

function TLayaRelayForm.MinMargin: Double;
begin
  Result := Min(Margin12, Margin23);
end;

procedure TLayaRelayForm.ScanRange;
var
  i, k: Integer;
  cur, m, m12, m23: Double;
  t: array[0..2] of Double;
begin
  FWorstMargin := 1E9;
  FWorstIf := SCAN_LO;
  for k := 0 to 239 do
    begin
      cur := SCAN_LO * Power(SCAN_HI / SCAN_LO, k / 239);
      for i := 0 to 2 do
        t[i] := TccTime(i, cur);
      m12 := t[1] - t[0];
      m23 := t[2] - t[1];
      m := Min(m12, m23);
      if m < FWorstMargin then
        begin
          FWorstMargin := m;
          FWorstIf := cur;
        end;
    end;
  FScanned := True;
end;

{ --------------------------------------------------------------- drawing --- }

procedure TLayaRelayForm.RenderPlot;
var
  c: TCanvas;
  i, k, px: Integer;
  cur, t, y, x: Double;
  ticks: array[0..5] of Double;
  tt: array[0..4] of Double;
  col: array[0..2] of TColor;
  lbl: string;
begin
  if FPlot = nil then
    begin
      FPlot := TBitmap.Create;
      FPlot.Width := PW;
      FPlot.Height := PH;
    end;
  c := FPlot.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := clWhite;
  c.FillRect(Rect(0, 0, PW, PH));
  c.Font.Name := 'Microsoft YaHei UI';

  // Grid: current on a log scale, time per decade.
  ticks[0] := 0.3; ticks[1] := 0.5; ticks[2] := 1; ticks[3] := 3; ticks[4] := 10; ticks[5] := 20;
  c.Pen.Width := 1;
  for k := 0 to 5 do
    begin
      x := Ix(ticks[k]);
      c.Pen.Color := TColor($00E4E6EA);
      c.MoveTo(Round(x), PLOT_T);
      c.LineTo(Round(x), PLOT_T + PLOT_H);
      c.Pen.Color := TColor($00909090);
      c.MoveTo(Round(x), PLOT_T + PLOT_H);
      c.LineTo(Round(x), PLOT_T + PLOT_H + 4);
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := TColor($00606060);
      lbl := Format('%.1f', [ticks[k]]);
      if ticks[k] >= 10 then lbl := Format('%.0f', [ticks[k]]);
      c.TextOut(Round(x) - 8, PLOT_T + PLOT_H + 6, lbl);
    end;

  tt[0] := 0.01; tt[1] := 0.1; tt[2] := 1; tt[3] := 10; tt[4] := 100;
  for k := 0 to 4 do
    begin
      y := Ty(tt[k]);
      c.Pen.Color := TColor($00E4E6EA);
      c.MoveTo(PLOT_L, Round(y));
      c.LineTo(PLOT_L + PLOT_W, Round(y));
      c.Pen.Color := TColor($00909090);
      c.MoveTo(PLOT_L - 4, Round(y));
      c.LineTo(PLOT_L, Round(y));
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := TColor($00606060);
      if tt[k] >= 1 then lbl := Format('%.0f s', [tt[k]]) else lbl := Format('%.2f s', [tt[k]]);
      c.TextOut(4, Round(y) - 7, lbl);
    end;

  // Axes.
  c.Pen.Color := TColor($00808080);
  c.Pen.Width := 1;
  c.MoveTo(PLOT_L, PLOT_T);
  c.LineTo(PLOT_L, PLOT_T + PLOT_H);
  c.LineTo(PLOT_L + PLOT_W, PLOT_T + PLOT_H);
  c.Brush.Style := bsClear;
  c.Font.Size := 8;
  c.Font.Color := TColor($00606060);
  c.TextOut(PLOT_L + PLOT_W - 60, PLOT_T + PLOT_H + 20, '故障电流 kA');

  // The three inverse-time curves.
  col[0] := CL_R1;
  col[1] := CL_R2;
  col[2] := CL_R3;
  for i := 0 to 2 do
    begin
      c.Pen.Width := 2;
      c.Pen.Color := col[i];
      px := -1;
      for k := 0 to 500 do
        begin
          cur := I_MIN * Power(I_MAX / I_MIN, k / 500);
          t := TccTime(i, cur);
          if (t > T_MIN) and (t < T_MAX) then
            begin
              if px < 0 then c.MoveTo(Round(Ix(cur)), Round(Ty(t)))
              else c.LineTo(Round(Ix(cur)), Round(Ty(t)));
              px := 1;
            end
          else
            px := -1;
        end;
    end;

  // Fault current vertical.
  c.Pen.Width := 2;
  c.Pen.Color := TColor($003030C8);
  c.MoveTo(Round(Ix(FFault)), PLOT_T);
  c.LineTo(Round(Ix(FFault)), PLOT_T + PLOT_H);

  // The three operating points.
  for i := 0 to 2 do
    begin
      t := FTrip[i];
      if (t > T_MIN) and (t < T_MAX) then
        begin
          c.Brush.Style := bsSolid;
          c.Brush.Color := col[i];
          c.Pen.Color := clWhite;
          c.Ellipse(Round(Ix(FFault)) - 4, Round(Ty(t)) - 4,
                    Round(Ix(FFault)) + 4, Round(Ty(t)) + 4);
          c.Brush.Style := bsClear;
          c.Font.Size := 8;
          c.Font.Color := col[i];
          c.TextOut(Round(Ix(FFault)) + 7, Round(Ty(t)) - 7, Format('%.2f s', [t]));
        end;
    end;

  // Fault current readout.
  c.Font.Size := 9;
  c.Font.Color := TColor($003030C8);
  c.TextOut(Max(PLOT_L, Min(PLOT_L + PLOT_W - 72, Round(Ix(FFault)) - 40)), 3,
    Format('If %.2f kA', [FFault]));

  // Legend.
  c.Brush.Style := bsSolid;
  c.Pen.Color := TColor($00D0D4DA);
  c.Brush.Color := TColor($00FCFDFE);
  c.Rectangle(PLOT_L + 10, PLOT_T + 8, PLOT_L + 250, PLOT_T + 62);
  c.Brush.Style := bsClear;
  for i := 0 to 2 do
    begin
      c.Brush.Style := bsSolid;
      c.Brush.Color := col[i];
      c.FillRect(Rect(PLOT_L + 18, PLOT_T + 16 + i * 15, PLOT_L + 32, PLOT_T + 24 + i * 15));
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := TColor($00404040);
      c.TextOut(PLOT_L + 38, PLOT_T + 12 + i * 15,
        Format('%s  Is %.2f kA / TMS %.2f', [FNames[i], FIs[i], FTms[i]]));
    end;

  // Margin readout under the plot.
  c.Font.Size := 8;
  c.Font.Color := TColor($00505050);
  lbl := Format('级差 %.2f s / %.2f s（要求 ≥ %.2f s）', [Margin12, Margin23, MARGIN_OK]);
  c.TextOut(PLOT_L + 10, PLOT_T + PH - 24, lbl);

  imgPlot.Picture.Assign(FPlot);
end;

procedure TLayaRelayForm.RenderCurve;
var
  c: TCanvas;
  k, n, y: Integer;
  cur, m, x, m12, m23: Double;
  t: array[0..2] of Double;
begin
  if FCurve = nil then
    begin
      FCurve := TBitmap.Create;
      FCurve.Width := CW;
      FCurve.Height := CH;
    end;
  c := FCurve.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := TColor($00FAFBFC);
  c.FillRect(Rect(0, 0, CW, CH));
  c.Font.Name := 'Microsoft YaHei UI';

  // The 0.30 s requirement line; the strip covers 0 to 0.8 s.
  y := CH - 14 - Round(MARGIN_OK / 0.8 * (CH - 24));
  c.Pen.Color := TColor($004040C0);
  c.Pen.Width := 1;
  c.MoveTo(10, y);
  c.LineTo(CW - 10, y);
  c.Brush.Style := bsClear;
  c.Font.Size := 8;
  c.Font.Color := TColor($004040C0);
  c.TextOut(12, y - 14, '要求 0.30 s');

  // Margin curve: the smaller of the two adjacent margins.
  c.Pen.Width := 2;
  c.Pen.Color := TColor($00506080);
  n := CW - 20;
  for k := 0 to n - 1 do
    begin
      cur := SCAN_LO * Power(SCAN_HI / SCAN_LO, k / (n - 1));
      t[0] := TccTime(0, cur);
      t[1] := TccTime(1, cur);
      t[2] := TccTime(2, cur);
      m12 := t[1] - t[0];
      m23 := t[2] - t[1];
      m := Max(0, Min(0.8, Min(m12, m23)));
      x := 10 + k;
      y := CH - 14 - Round(m / 0.8 * (CH - 24));
      if k = 0 then c.MoveTo(Round(x), y) else c.LineTo(Round(x), y);
    end;

  // Worst point over the sweep.
  if FScanned then
    begin
      x := 10 + (Log10(FWorstIf / SCAN_LO) / Log10(SCAN_HI / SCAN_LO)) * (n - 1);
      m := Max(0, Min(0.8, FWorstMargin));
      y := CH - 14 - Round(m / 0.8 * (CH - 24));
      c.Brush.Style := bsSolid;
      c.Brush.Color := TColor($002020D0);
      c.Pen.Color := TColor($002020D0);
      c.Ellipse(Round(x) - 3, y - 3, Round(x) + 3, y + 3);
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := TColor($002020D0);
      if x > CW - 150 then
        c.TextOut(Round(x) - 128, y - 14, Format('最坏 %.2f s @ %.1f kA', [FWorstMargin, FWorstIf]))
      else
        c.TextOut(Round(x) + 6, y - 14, Format('最坏 %.2f s @ %.1f kA', [FWorstMargin, FWorstIf]));
    end;

  // Current fault position. Drawn before the assign so it really shows.
  c.Pen.Color := TColor($003030C8);
  c.Pen.Width := 1;
  x := 10 + (Log10(FFault / SCAN_LO) / Log10(SCAN_HI / SCAN_LO)) * (n - 1);
  if (x >= 10) and (x <= CW - 10) then
    begin
      c.MoveTo(Round(x), 16);
      c.LineTo(Round(x), CH - 12);
    end;

  imgCurve.Picture.Assign(FCurve);
end;

{ -------------------------------------------------------------------- kpi --- }

function TLayaRelayForm.LocalKey: string;
begin
  if FWorstMargin >= MARGIN_OK then Result := 'ok'
  else if FWorstMargin >= 0.20 then Result := 'retune'
  else Result := 'study';
end;

function TLayaRelayForm.VerdictText: string;
begin
  if not FScanned then
    Result := '先点【全电流范围校核】'
  else if FWorstMargin >= MARGIN_OK then
    Result := Format('整定有选择性（最坏级差 %.2f s）', [FWorstMargin])
  else if FWorstMargin >= 0.20 then
    Result := Format('级差偏小 %.2f s：上级加 0.1 s 或下级再快', [FWorstMargin])
  else
    Result := Format('会越级！最坏级差只有 %.2f s（%.1f kA 处）', [FWorstMargin, FWorstIf]);
end;

procedure TLayaRelayForm.UpdateKpi;
var
  i, first, second: Integer;
  tm: array[0..2] of Double;
  s: string;
begin
  lblV1.Caption := Format('%.2f kA', [FFault]);
  for i := 0 to 2 do tm[i] := FTrip[i];
  first := 0;
  if tm[1] < tm[first] then first := 1;
  if tm[2] < tm[first] then first := 2;
  second := -1;
  for i := 0 to 2 do
    if (i <> first) and ((second < 0) or (tm[i] < tm[second])) then second := i;

  lblV2.Caption := FNames[first] + Format('  %.3f s', [tm[first]]);
  if second >= 0 then
    lblV3.Caption := FNames[second] + Format('  +%.2f s', [tm[second] - tm[first]])
  else
    lblV3.Caption := '—';

  if FScanned then
    lblV4.Caption := Format('%.2f s @ %.1f kA', [FWorstMargin, FWorstIf])
  else
    lblV4.Caption := '未校核';

  lblV5.Caption := VerdictText;
  if not FScanned then lblV5.Font.Color := CL_MUTE
  else if FWorstMargin >= MARGIN_OK then lblV5.Font.Color := CL_GOOD
  else if FWorstMargin >= 0.20 then lblV5.Font.Color := CL_ACC
  else lblV5.Font.Color := CL_BAD;
  lblV4.Font.Color := lblV5.Font.Color;
end;

{ --------------------------------------------------------------- interact --- }

procedure TLayaRelayForm.PlotMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (X < PLOT_L) or (X > PLOT_L + PLOT_W) then Exit;
  FDragging := True;
  FFault := I_MIN * Power(I_MAX / I_MIN, (X - PLOT_L) / PLOT_W);
  FFault := Max(0.35, Min(I_MAX - 0.1, FFault));
  Compute;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
end;

procedure TLayaRelayForm.PlotMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  if not FDragging then Exit;
  if (X < PLOT_L) or (X > PLOT_L + PLOT_W) then Exit;
  FFault := I_MIN * Power(I_MAX / I_MIN, (X - PLOT_L) / PLOT_W);
  FFault := Max(0.35, Min(I_MAX - 0.1, FFault));
  Compute;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
end;

procedure TLayaRelayForm.PlotMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  Compute;
  UpdateKpi;
  LogLine(Format('drag       : If %.2f kA，%s %.3f s / %s %.3f s / %s %.3f s，级差 %.2f/%.2f s',
    [FFault, FNames[0], FTrip[0], FNames[1], FTrip[1], FNames[2], FTrip[2],
     Margin12, Margin23]));
end;

procedure TLayaRelayForm.btnScanClick(Sender: TObject);
begin
  ScanRange;
  FFault := Max(SCAN_LO, Min(SCAN_HI, FWorstIf));
  Compute;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('scan       : %.1f–%.0f kA 全范围，最坏级差 %.2f s @ %.1f kA（要求 ≥ %.2f s）',
    [SCAN_LO, SCAN_HI, FWorstMargin, FWorstIf, MARGIN_OK]));
end;

procedure TLayaRelayForm.btnFastClick(Sender: TObject);
begin
  FTms[0] := Max(0.02, FTms[0] - 0.01);
  ScanRange;
  Compute;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('retune     : 下级 TMS → %.2f，最坏级差 %.2f s', [FTms[0], FWorstMargin]));
end;

procedure TLayaRelayForm.btnSlowUpClick(Sender: TObject);
begin
  FTms[1] := Min(1.0, FTms[1] + 0.02);
  FTms[2] := Min(1.0, FTms[2] + 0.02);
  ScanRange;
  Compute;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('retune     : 上级 TMS → %.2f / %.2f，最坏级差 %.2f s',
    [FTms[1], FTms[2], FWorstMargin]));
end;

procedure TLayaRelayForm.btnResetClick(Sender: TObject);
begin
  FTms[0] := 0.08;
  FTms[1] := 0.16;
  FTms[2] := 0.24;
  ScanRange;
  Compute;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
  LogLine('reset      : 定值回到出厂整定（0.08 / 0.16 / 0.24）');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaRelayForm.AttachService;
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

procedure TLayaRelayForm.AttachWork;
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

procedure TLayaRelayForm.AttachDone;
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

procedure TLayaRelayForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaRelayForm.btnAdviceClick(Sender: TObject);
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
    'MV distribution, 10 kV feeder with three overcurrent relays in series: ' +
    '%s (downstream), %s, %s (upstream). IEC 60255 inverse curves, TMS %.2f / %.2f / %.2f, ' +
    'pickup %.2f / %.2f / %.2f kA. At fault current %.2f kA the trip times are %.3f, %.3f, %.3f s. ' +
    'Sweeping 0.6 to 12 kA the worst discrimination margin is %.2f s at %.1f kA, ' +
    'the coordination requirement is 0.30 s. Question: is the setting acceptable?',
    [FNames[0], FNames[1], FNames[2], FTms[0], FTms[1], FTms[2],
     FIs[0], FIs[1], FIs[2], FFault, FTrip[0], FTrip[1], FTrip[2], FWorstMargin, FWorstIf]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide what to do with this protection setting.');
  LayaChoiceOption(FQuestions.O['disposition'], 'ok', 'Accept the setting as it is');
  LayaChoiceOption(FQuestions.O['disposition'], 'retune', 'Re-tune the upstream time delays');
  LayaChoiceOption(FQuestions.O['disposition'], 'study',
    'Do a full short-circuit study before energising');

  LogLine(Format('advice     : local=%s（最坏级差 %.2f s）', [LocalKey, FWorstMargin]));
  lblAdvice.Caption := '（laya 正在看三条曲线与级差…）';
  TLayaBusy.Show(Self, '正在判能不能投…', '模型看最坏级差与要求');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaRelayForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaRelayForm.AdviceDone;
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
      '本机：' + local + LineEnding +
      '一致 → 按这个走，整定单上写清最坏点。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以全范围扫出来的级差为准。' + LineEnding +
      '调度看的是曲线与秒数，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaRelayForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('if_kA|%.2f', [FFault]));
    sl.Add(Format('t1_s|%.3f', [FTrip[0]]));
    sl.Add(Format('t2_s|%.3f', [FTrip[1]]));
    sl.Add(Format('t3_s|%.3f', [FTrip[2]]));
    sl.Add(Format('margin12_s|%.3f', [Margin12]));
    sl.Add(Format('margin23_s|%.3f', [Margin23]));
    sl.Add(Format('worst_margin_s|%.3f', [FWorstMargin]));
    sl.Add(Format('worst_if_kA|%.2f', [FWorstIf]));
    sl.Add(Format('tms|%.2f/%.2f/%.2f', [FTms[0], FTms[1], FTms[2]]));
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

procedure TLayaRelayForm.SaveScreenshot;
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

procedure TLayaRelayForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaRelayForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      FFault := 4.0;
      ScanRange;
      Compute;
      RenderPlot;
      RenderCurve;
      UpdateKpi;
      LogLine(Format('selftest   : If 4.0 kA → %.3f/%.3f/%.3f s，级差 %.2f/%.2f，最坏 %.2f s @ %.1f kA，%s',
        [FTrip[0], FTrip[1], FTrip[2], Margin12, Margin23, FWorstMargin, FWorstIf,
         VerdictText]));
      Update;
      Application.ProcessMessages;
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------- form --- }

procedure TLayaRelayForm.FormCreate(Sender: TObject);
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

  FNames[0] := 'R1 用户进线';
  FNames[1] := 'R2 10kV 馈线';
  FNames[2] := 'R3 主变低压侧';
  FIs[0] := 0.50;
  FIs[1] := 0.70;
  FIs[2] := 0.90;
  FTms[0] := 0.08;
  FTms[1] := 0.16;
  FTms[2] := 0.24;
  FFault := 4.0;
  FDragging := False;
  FScanned := False;
  FWorstMargin := 0;
  FWorstIf := 0;

  Compute;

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

  LayoutStage;
  ScanRange;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('relays     : 三级反时限（IEC 60255），Is %.2f/%.2f/%.2f kA，TMS %.2f/%.2f/%.2f',
    [FIs[0], FIs[1], FIs[2], FTms[0], FTms[1], FTms[2]]));
  LogLine(Format('range      : 最坏级差 %.2f s @ %.1f kA，%s', [FWorstMargin, FWorstIf, VerdictText]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRelayForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaRelayForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FPlot);
  FreeAndNil(FCurve);
  FreeAndNil(FLog);
end;

procedure TLayaRelayForm.LayoutStage;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaRelayForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

end.
