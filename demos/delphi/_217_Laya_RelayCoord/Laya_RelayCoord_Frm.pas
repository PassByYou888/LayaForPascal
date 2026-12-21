unit Laya_RelayCoord_Frm;
// ============================================================================
//  _217_Laya_RelayCoord - 继电保护定值 · 越级跳闸从哪来（VCL）
//
//  Why this demo exists: 10 kV 出线三级保护（用户进线 / 馈线 / 主变低压侧），
//  整定表是算出来的，现场却常常因为换了一台开关、加了一条线就失配。
//  失配的后果不是"跳一下"，是**越级**——本该用户侧先跳，结果主变先跳，
//  一条线的故障停掉整段母线。这里把三条反时限曲线按 IEC 60255 画在
//  对数坐标上，故障电流一拖，谁先动、级差多少秒，当场算清；
//  再把 0.6–12 kA 全范围扫一遍，找级差最小的那一点。
//
//  Files next to the exe:
//      _217_Laya_RelayCoord_service.json
//      _217_Laya_RelayCoord_run.log
//      _217_Laya_RelayCoord_stats.csv
//      _217_Laya_RelayCoord_screen.png
//
//  Command line: -selftest  设一个故障电流、全范围校核、出图、截图、退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}
{$POINTERMATH ON}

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
  PW = 660;                 // 主图位图宽
  PH = 470;
  CW = 660;                 // 级差曲线宽
  CH = 84;
  PLOT_L = 62;
  PLOT_T = 22;
  PLOT_W = 574;
  PLOT_H = 404;
  I_MIN = 0.3;              // kA
  I_MAX = 20.0;
  T_MIN = 0.01;             // s
  T_MAX = 100.0;
  MARGIN_OK = 0.30;         // 级差要求 0.3 s
  SCAN_LO = 1.2;
  SCAN_HI = 12.0;

type
  TLayaRelayForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FIs: array[0..2] of Double;      // 启动电流 kA
    FTms: array[0..2] of Double;     // 时间倍数
    FNames: array[0..2] of string;
    FTrip: array[0..2] of Double;    // 当前故障电流下的动作时间
    FFault: Double;                  // 故障电流 kA
    FDragging: Boolean;
    FWorstMargin, FWorstIf: Double;  // 全范围最坏级差
    FScanned: Boolean;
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
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblCurveCap: TLabel;
    imgPlot, imgCurve: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnScan, btnFast, btnSlowUp, btnReset, btnConnect, btnAdvice, btnReset2: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutStage;
    function  Ix(const I: Double): Double;
    function  Ty(const T: Double): Double;
    function  TccTime(const Idx: Integer; const I: Double): Double;
    procedure Compute;
    function  Margin12: Double;
    function  Margin23: Double;
    function  MinMargin: Double;
    procedure ScanRange;
    procedure RenderPlot;
    procedure RenderCurve;
    procedure UpdateKpi;
    function  LocalKey: string;
    function  VerdictText: string;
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
  LayaRelayForm: TLayaRelayForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020D0;
  CL_R1 = $00C06030;
  CL_R2 = $0030A030;
  CL_R3 = $003080C0;

{ ------------------------------------------------------------- 曲线计算 --- }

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
  // IEC 60255 标准反时限：t = TMS · 0.14 / ((I/Is)^0.02 − 1)
  if I <= FIs[Idx] then
    begin
      Result := 1E9;          // 低于启动值：这级不动，不参与级差比较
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

{ ---------------------------------------------------------------- 绘图 --- }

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

  // 网格（电流：对数刻度 0.3/1/3/10/20；时间：10 倍频程）
  ticks[0] := 0.3; ticks[1] := 0.5; ticks[2] := 1; ticks[3] := 3; ticks[4] := 10; ticks[5] := 20;
  c.Pen.Width := 1;
  for k := 0 to 5 do
    begin
      x := Ix(ticks[k]);
      c.Pen.Color := $00E4E6EA;
      c.MoveTo(Round(x), PLOT_T);
      c.LineTo(Round(x), PLOT_T + PLOT_H);
      c.Pen.Color := $00909090;
      c.MoveTo(Round(x), PLOT_T + PLOT_H);
      c.LineTo(Round(x), PLOT_T + PLOT_H + 4);
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := $00606060;
      lbl := Format('%.1f', [ticks[k]]);
      if ticks[k] >= 10 then lbl := Format('%.0f', [ticks[k]]);
      c.TextOut(Round(x) - 8, PLOT_T + PLOT_H + 6, lbl);
    end;

  tt[0] := 0.01; tt[1] := 0.1; tt[2] := 1; tt[3] := 10; tt[4] := 100;
  for k := 0 to 4 do
    begin
      y := Ty(tt[k]);
      c.Pen.Color := $00E4E6EA;
      c.MoveTo(PLOT_L, Round(y));
      c.LineTo(PLOT_L + PLOT_W, Round(y));
      c.Pen.Color := $00909090;
      c.MoveTo(PLOT_L - 4, Round(y));
      c.LineTo(PLOT_L, Round(y));
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := $00606060;
      if tt[k] >= 1 then lbl := Format('%.0f s', [tt[k]]) else lbl := Format('%.2f s', [tt[k]]);
      c.TextOut(4, Round(y) - 7, lbl);
    end;

  // 坐标轴
  c.Pen.Color := $00808080;
  c.Pen.Width := 1;
  c.MoveTo(PLOT_L, PLOT_T);
  c.LineTo(PLOT_L, PLOT_T + PLOT_H);
  c.LineTo(PLOT_L + PLOT_W, PLOT_T + PLOT_H);
  c.Brush.Style := bsClear;
  c.Font.Size := 8;
  c.Font.Color := $00606060;
  c.TextOut(PLOT_L + PLOT_W - 60, PLOT_T + PLOT_H + 20, '故障电流 kA');

  // 三条反时限曲线
  col[0] := CL_R1; col[1] := CL_R2; col[2] := CL_R3;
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

  // 故障电流竖线
  c.Pen.Width := 2;
  c.Pen.Color := $003030C8;
  c.MoveTo(Round(Ix(FFault)), PLOT_T);
  c.LineTo(Round(Ix(FFault)), PLOT_T + PLOT_H);

  // 三个交点
  for i := 0 to 2 do
    begin
      t := FTrip[i];
      if (t > T_MIN) and (t < T_MAX) then
        begin
          c.Brush.Style := bsSolid;
          c.Brush.Color := col[i];
          c.Pen.Color := $00FFFFFF;
          c.Ellipse(Round(Ix(FFault)) - 4, Round(Ty(t)) - 4, Round(Ix(FFault)) + 4, Round(Ty(t)) + 4);
          c.Brush.Style := bsClear;
          c.Font.Size := 8;
          c.Font.Color := col[i];
          c.TextOut(Round(Ix(FFault)) + 7, Round(Ty(t)) - 7, Format('%.2f s', [t]));
        end;
    end;

  // 故障电流读数
  c.Font.Size := 9;
  c.Font.Color := $003030C8;
  c.TextOut(Max(PLOT_L, Min(PLOT_L + PLOT_W - 72, Round(Ix(FFault)) - 40)), 3, Format('If %.2f kA', [FFault]));

  // 图例
  c.Brush.Style := bsSolid;
  c.Pen.Color := $00D0D4DA;
  c.Brush.Color := $00FCFDFE;
  c.Rectangle(PLOT_L + 10, PLOT_T + 8, PLOT_L + 250, PLOT_T + 62);
  c.Brush.Style := bsClear;
  for i := 0 to 2 do
    begin
      c.Brush.Style := bsSolid;
      c.Brush.Color := col[i];
      c.FillRect(Rect(PLOT_L + 18, PLOT_T + 16 + i * 15, PLOT_L + 32, PLOT_T + 24 + i * 15));
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := $00404040;
      c.TextOut(PLOT_L + 38, PLOT_T + 12 + i * 15,
        Format('%s  Is %.2f kA / TMS %.2f', [FNames[i], FIs[i], FTms[i]]));
    end;

  // 级差标注（在两条曲线之间画一小段双箭头）
  c.Font.Size := 8;
  c.Font.Color := $00505050;
  lbl := Format('级差 %.2f s / %.2f s（要求 ≥ %.2f s）', [Margin12, Margin23, MARGIN_OK]);
  c.TextOut(PLOT_L + 10, PLOT_T + PH - 24, lbl);

  imgPlot.Picture.Bitmap := FPlot;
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
  c.Brush.Color := $00FAFBFC;
  c.FillRect(Rect(0, 0, CW, CH));
  c.Font.Name := 'Microsoft YaHei UI';

  // 0.3 s 要求线（y 轴 0–0.8 s）
  y := CH - 14 - Round(MARGIN_OK / 0.8 * (CH - 24));
  c.Pen.Color := $004040C0;
  c.Pen.Width := 1;
  c.MoveTo(10, y);
  c.LineTo(CW - 10, y);
  c.Brush.Style := bsClear;
  c.Font.Size := 8;
  c.Font.Color := $004040C0;
  c.TextOut(12, y - 14, '要求 0.30 s');

  // 级差曲线
  c.Pen.Width := 2;
  c.Pen.Color := $00506080;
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

  // 最坏点
  if FScanned then
    begin
      x := 10 + (Log10(FWorstIf / SCAN_LO) / Log10(SCAN_HI / SCAN_LO)) * (n - 1);
      m := Max(0, Min(0.8, FWorstMargin));
      y := CH - 14 - Round(m / 0.8 * (CH - 24));
      c.Brush.Style := bsSolid;
      c.Brush.Color := $002020D0;
      c.Pen.Color := $002020D0;
      c.Ellipse(Round(x) - 3, y - 3, Round(x) + 3, y + 3);
      c.Brush.Style := bsClear;
      c.Font.Size := 8;
      c.Font.Color := $002020D0;
      if x > CW - 150 then
        c.TextOut(Round(x) - 128, y - 14, Format('最坏 %.2f s @ %.1f kA', [FWorstMargin, FWorstIf]))
      else
        c.TextOut(Round(x) + 6, y - 14, Format('最坏 %.2f s @ %.1f kA', [FWorstMargin, FWorstIf]));
    end;



  imgCurve.Picture.Bitmap := FCurve;

  // 当前故障电流的位置竖线
  c.Pen.Color := $003030C8;
  c.Pen.Width := 1;
  x := 10 + (Log10(FFault / SCAN_LO) / Log10(SCAN_HI / SCAN_LO)) * (n - 1);
  if (x >= 10) and (x <= CW - 10) then
    begin
      c.MoveTo(Round(x), 16);
      c.LineTo(Round(x), CH - 12);
    end;
end;

{ ------------------------------------------------------------------ kpi --- }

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

  s := FNames[first] + Format('  %.3f s', [tm[first]]);
  lblV2.Caption := s;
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

{ --------------------------------------------------------------- 交互 --- }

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
    [FFault, FNames[0], FTrip[0], FNames[1], FTrip[1], FNames[2], FTrip[2], Margin12, Margin23]));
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
  LogLine(Format('retune     : 上级 TMS → %.2f / %.2f，最坏级差 %.2f s', [FTms[1], FTms[2], FWorstMargin]));
end;

procedure TLayaRelayForm.btnResetClick(Sender: TObject);
begin
  FTms[0] := 0.08; FTms[1] := 0.16; FTms[2] := 0.24;
  ScanRange;
  Compute;
  RenderPlot;
  RenderCurve;
  UpdateKpi;
  LogLine('reset      : 定值回到出厂整定（0.08 / 0.16 / 0.24）');
end;

{ --------------------------------------------------------------- 服务 --- }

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

procedure TLayaRelayForm.AttachDone;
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

procedure TLayaRelayForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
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
  LayaChoiceOption(FQuestions.O['disposition'], 'study', 'Do a full short-circuit study before energising');

  LogLine(Format('advice     : local=%s（最坏级差 %.2f s）', [LocalKey, FWorstMargin]));
  lblAdvice.Caption := '（laya 正在看三条曲线与级差…）';
  TLayaBusy.Show(Self, '正在判能不能投…', '模型看最坏级差与要求');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + local + sLineBreak +
      '一致 → 按这个走，整定单上写清最坏点。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以全范围扫出来的级差为准。' + sLineBreak +
      '调度看的是曲线与秒数，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaRelayForm.SaveStatsCsv;
var
  sl: TStringList;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaRelayForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaRelayForm.TimerTick(Sender: TObject);
begin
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
        [FTrip[0], FTrip[1], FTrip[2], Margin12, Margin23, FWorstMargin, FWorstIf, VerdictText]));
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

procedure TLayaRelayForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  FNames[0] := 'R1 用户进线';
  FNames[1] := 'R2 10kV 馈线';
  FNames[2] := 'R3 主变低压侧';
  FIs[0] := 0.50; FIs[1] := 0.70; FIs[2] := 0.90;
  FTms[0] := 0.08; FTms[1] := 0.16; FTms[2] := 0.24;
  FFault := 4.0;
  FDragging := False;
  FScanned := False;
  FWorstMargin := 0; FWorstIf := 0;

  Caption := '继电保护定值 · 越级跳闸从哪来（VCL）';
  ClientWidth := 1180;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;
  KeyPreview := True;

  Compute;
  BuildUi;
  ScanRange;
  RenderPlot;
  RenderCurve;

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

  UpdateKpi;
  LogLine(Format('relays     : 三级反时限（IEC 60255），Is %.2f/%.2f/%.2f kA，TMS %.2f/%.2f/%.2f',
    [FIs[0], FIs[1], FIs[2], FTms[0], FTms[1], FTms[2]]));
  LogLine(Format('range      : 最坏级差 %.2f s @ %.1f kA，%s', [FWorstMargin, FWorstIf, VerdictText]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRelayForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaRelayForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FPlot);
  FreeAndNil(FCurve);
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaRelayForm.BuildUi;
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
      Caption := '继电保护定值 · 越级跳闸从哪来';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1140; Height := 20; AutoSize := False;
      Caption := '用途：10 kV 三级保护整定校核。失配的后果不是"跳一下"，是越级——用户侧没跳、主变先跳，一条线的故障停一段母线。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1140; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在曲线图上按住鼠标左右拖 = 挪故障电流 → ② 看三条曲线谁先穿过竖线、级差几秒 → ③ 点【全电流范围校核】找最坏点 → ④ 用【下级提速】【上级加时差】把级差调到 0.3 s 以上';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1150; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1140; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 620;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 4; Width := 650; Height := 18; AutoSize := False;
      Caption := '时间-电流特性（双对数）· 竖线 = 故障电流，圆点 = 各保护动作时间；曲线越靠下动作越快';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgPlot := TImage.Create(Self);
  with imgPlot do
    begin
      Parent := pnlStage; Left := 8; Top := 24; Width := PW; Height := PH;
      Stretch := False; Proportional := False; Cursor := crHSplit;
      OnMouseDown := PlotMouseDown;
      OnMouseMove := PlotMouseMove;
      OnMouseUp := PlotMouseUp;
    end;
  lblCurveCap := TLabel.Create(Self);
  with lblCurveCap do
    begin
      Parent := pnlStage; Left := 12; Top := 500; Width := 650; Height := 16; AutoSize := False;
      Caption := '级差曲线（同一故障电流下"相邻两级时间差"的最小值）· 蓝线 = 0.30 s 要求，红点 = 全范围最坏点';
      Font.Size := 8; Font.Color := CL_MUTE;
    end;
  imgCurve := TImage.Create(Self);
  with imgCurve do
    begin
      Parent := pnlStage; Left := 8; Top := 518; Width := CW; Height := CH;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 858; Top := 96; Width := 310; Height := 620;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '故障电流'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := ''; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 68; Caption := '先动的一级'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 86; Caption := ''; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 122; Caption := '第二级差（与先动的一级）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 140; Caption := ''; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 176; Caption := '全范围最坏级差'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 194; Caption := '未校核'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 232; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do begin Parent := pnlRight; Left := 16; Top := 250; Width := 282; Height := 40; AutoSize := False;
    WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC; end;

  btnScan := TButton.Create(Self);
  with btnScan do
    begin
      Parent := pnlRight; Left := 16; Top := 300; Width := 130; Height := 30;
      Caption := '全电流范围校核'; OnClick := btnScanClick; Font.Size := 9;
    end;
  btnReset := TButton.Create(Self);
  with btnReset do
    begin
      Parent := pnlRight; Left := 154; Top := 300; Width := 130; Height := 30;
      Caption := '复位定值'; OnClick := btnResetClick; Font.Size := 9;
    end;
  btnFast := TButton.Create(Self);
  with btnFast do
    begin
      Parent := pnlRight; Left := 16; Top := 336; Width := 130; Height := 30;
      Caption := '下级提速 −0.01'; OnClick := btnFastClick; Font.Size := 9;
    end;
  btnSlowUp := TButton.Create(Self);
  with btnSlowUp do
    begin
      Parent := pnlRight; Left := 154; Top := 336; Width := 130; Height := 30;
      Caption := '上级加时差 +0.02'; OnClick := btnSlowUpClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 372; Width := 130; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 154; Top := 372; Width := 130; Height := 30;
      Caption := '让 laya 判能不能投'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 412; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，"投不投"按扫出来的级差定）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 494; Width := 282; Height := 96; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：IEC 60255 标准反时限 t = TMS·0.14/((I/Is)^0.02 − 1)。' +
        '级差要求 ≥0.30 s（机电式 0.4 s）；≥0.30 有选择性，0.20–0.30 偏小，<0.20 有越级风险。' +
        '曲线与级差都是按上面三个 TMS 现算的，不是示意图。';
    end;
end;

procedure TLayaRelayForm.LayoutStage;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaRelayForm.FormResize(Sender: TObject);
begin
  LayoutStage;
end;

end.
