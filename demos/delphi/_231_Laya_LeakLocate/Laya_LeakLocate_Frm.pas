unit Laya_LeakLocate_Frm;
// ============================================================================
//  _231_Laya_LeakLocate - 供水管网漏点定位：拖波形对齐，互相关定时滞
//
//  Why this demo exists: 供水管网漏损，"夜间最小流量"只能告诉你这个 DMA 有漏，
//  说不出漏在哪。真正能定位的是两只压力表的相关分析：漏点噪声沿管壁双向传播，
//  两表的时滞 Δt 与漏点位置一一对应 x = (L − v·Δt)/2。这台把两路压力波形摊开，
//  拖动 B 表波形去对齐，再和互相关自动算的时滞对一对——差几个采样点，定位就差十几米。
//
//  Command line: -selftest  自动对齐 + 截图 + 退出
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
  PW = 640; PH = 560;
  NS = 1400;                 // 采样点数
  FS = 500.0;                // 采样率 Hz
  VD = 1200.0;               // 声速 m/s（铸铁管约 1200）
  PIPE = 180.0;              // 两表间距 m
  TRUED = 62.0;              // 真实漏点距 A（演示用）
  LAGMAX = 60;               // 互相关搜索 ±60 点
  WIN0 = 210; WINN = 520;    // 显示窗口
  AX0 = 44; AX1 = 618;

type
  TLayaLeakForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAlignClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FA, FB: array[0..NS - 1] of Double;
    FCorr: array[-LAGMAX..LAGMAX] of Double;
    FPeakLag: Integer;
    FPeakCorr: Double;
    FOffset: Integer;          // 用户拖出来的对齐偏移（采样点）
    FDragging: Boolean;
    FDragX, FOffset0: Integer;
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
    FLayaPick: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnAlign, btnReset, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure GenSignals;
    procedure CrossCorr;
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
    function  RandG: Double;
    function  DistEstimate: Double;
    function  VerdictText: string;
    function  LocalKey: string;
    function  PxPerSample: Double;
  end;

var
  LayaLeakForm: TLayaLeakForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;

var
  FRandState: Cardinal;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function TLayaLeakForm.RandG: Double;
begin
  FRandState := FRandState * 1103515245 + 12345;
  Result := ((FRandState shr 8) and $FFFF) / 65535.0;
  FRandState := FRandState * 1103515245 + 12345;
  Result := Result + ((FRandState shr 8) and $FFFF) / 65535.0;
  FRandState := FRandState * 1103515245 + 12345;
  Result := (Result + ((FRandState shr 8) and $FFFF) / 65535.0) / 3.0;
  Result := (Result - 0.5) * 3.4;
end;

{ ---------------------------------------------------------------- 信号 --- }

procedure TLayaLeakForm.GenSignals;
var
  i, lg, src: Integer;
  env, leak: Double;
begin
  FRandState := 20261209;
  lg := Round((PIPE - 2 * TRUED) / VD * FS);   // 理论时滞（采样点）
  for i := 0 to NS - 1 do
    begin
      FA[i] := 0.08 * RandG;
      FB[i] := 0.08 * RandG;
    end;
  // 漏点噪声：一段带包络的宽带噪声，A 端先听到，B 端晚 lg 个采样点
  for i := 240 to 820 do
    begin
      env := Exp(-Sqr((i - 520) / 150.0));
      leak := env * (0.25 * Sin(2 * Pi * 38.0 * i / FS) + 0.95 * RandG);
      FA[i] := FA[i] + leak;
      src := i + lg;
      if (src >= 0) and (src < NS) then FB[src] := FB[src] + 0.85 * leak;
    end;
end;

procedure TLayaLeakForm.CrossCorr;
var
  lag, i, i0, i1: Integer;
  s, sa, sb: Double;
begin
  FPeakLag := 0; FPeakCorr := -2;
  for lag := -LAGMAX to LAGMAX do
    begin
      i0 := Max(0, -lag);
      i1 := Min(NS - 1, NS - 1 - lag);
      s := 0; sa := 0; sb := 0;
      if i1 > i0 then
        begin
          for i := i0 to i1 do
            begin
              s := s + FA[i] * FB[i + lag];
              sa := sa + FA[i] * FA[i];
              sb := sb + FB[i + lag] * FB[i + lag];
            end;
          if (sa > 1E-12) and (sb > 1E-12) then s := s / Sqrt(sa * sb)
          else s := 0;
        end
      else s := 0;
      FCorr[lag] := s;
      if s > FPeakCorr then
        begin
          FPeakCorr := s;
          FPeakLag := lag;
        end;
    end;
end;

function TLayaLeakForm.DistEstimate: Double;
var
  tau: Double;
begin
  tau := FPeakLag / FS;
  Result := (PIPE - VD * tau) / 2;
  if Result < 0 then Result := 0;
  if Result > PIPE then Result := PIPE;
end;

function TLayaLeakForm.LocalKey: string;
var
  d: Double;
begin
  d := DistEstimate;
  if FPeakCorr < 0.25 then Result := 'no_leak'
  else if d < 60 then Result := 'near_a'
  else if d <= 120 then Result := 'middle'
  else Result := 'near_b';
end;

function TLayaLeakForm.VerdictText: string;
var
  d, e: Double;
begin
  d := DistEstimate;
  e := Abs(d - TRUED);
  if FPeakCorr < 0.25 then
    Result := '相关峰太弱（'+Format('%.2f', [FPeakCorr])+'）→ 判不出漏点，先查夜间最小流量'
  else
    Result := Format('距 A 表 %.0f m（时滞 %d 点 / %.0f ms），真值 %.0f m，误差 %.0f m', [d, FPeakLag, FPeakLag / FS * 1000, TRUED, e]);
end;

{ ------------------------------------------------------------------ 画 --- }

function TLayaLeakForm.PxPerSample: Double;
begin
  Result := (AX1 - AX0) / WINN;
end;

procedure TLayaLeakForm.Render;
var
  i, x, y, y0, y1, idx, lag, xx: Integer;
  d, v, pk, p2, amp: Double;
  peakX: Integer;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '管网漏点定位 —— 两表时滞 × 声速');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 26, Format('管段 %.0f m，声速 %.0f m/s，采样 %.0f Hz；拖下面 B 表的波形左右移动，让两段漏噪声对齐', [PIPE, VD, FS]));

      // 管段示意
      FramePx(FChart.Canvas, Rect(12, 44, PW - 12, 118), CL_GRID, 1);
      Pen.Color := $0090A0B0; Pen.Width := 8;
      MoveTo(70, 86); LineTo(570, 86);
      Pen.Width := 1;
      // A/B 表
      Brush.Color := CL_GOOD;
      FillRect(Rect(64, 66, 82, 106));
      FillRect(Rect(558, 66, 576, 106));
      Brush.Color := clWhite; Font.Size := 7; Font.Color := clWhite;
      TextOut(67, 82, 'A');
      TextOut(561, 82, 'B');
      // 漏点
      d := DistEstimate;
      x := 70 + Round(d / PIPE * 500);
      Pen.Color := CL_BAD; Pen.Width := 2;
      MoveTo(x, 86); LineTo(x, 110);
      Pen.Width := 1;
      Brush.Color := CL_BAD;
      Polygon([Point(x - 6, 110), Point(x + 6, 110), Point(x, 100)]);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_BAD;
      TextOut(x - 26, 58, Format('%.0f m', [d]));
      Font.Size := 7; Font.Color := CL_MUTE;
      TextOut(74, 58, '0');
      TextOut(544, 58, Format('%.0f m', [PIPE]));

      // 两路波形
      FramePx(FChart.Canvas, Rect(12, 126, PW - 12, 246), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(16, 130, 'A 表压力（dB）');
      FramePx(FChart.Canvas, Rect(12, 254, PW - 12, 374), CL_GRID, 1);
      TextOut(16, 258, 'B 表压力（dB）—— 按住这里左右拖');

      y0 := 156; y1 := 236;
      amp := 0.5;
      // A
      Pen.Color := $00806040; Pen.Width := 1;
      for i := 0 to WINN - 1 do
        begin
          idx := WIN0 + i;
          if idx >= NS then Break;
          x := AX0 + Round(i * PxPerSample);
          y := Round((y0 + y1) / 2 - FA[idx] / amp * (y1 - y0) / 2 * 0.8);
          if i = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      // B（按偏移画）
      Pen.Color := $00A05020;
      for i := 0 to WINN - 1 do
        begin
          idx := WIN0 + i - FOffset;
          if (idx < 0) or (idx >= NS) then Continue;
          x := AX0 + Round(i * PxPerSample);
          y := Round((y0 + y1) / 2 + 98 - (FB[idx] / amp * (y1 - y0) / 2 * 0.8));
          if i = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      // A 的中心线
      Pen.Color := CL_GRID;
      MoveTo(AX0, (y0 + y1) div 2); LineTo(AX1, (y0 + y1) div 2);
      MoveTo(AX0, (y0 + y1) div 2 + 98); LineTo(AX1, (y0 + y1) div 2 + 98);

      // 互相关
      FramePx(FChart.Canvas, Rect(12, 382, PW - 12, 476), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(16, 386, '互相关（归一化）—— 峰位就是时滞');
      pk := 0;
      for lag := -LAGMAX to LAGMAX do if FCorr[lag] > pk then pk := FCorr[lag];
      if pk < 0.01 then pk := 1;
      Pen.Color := $00406080;
      for lag := -LAGMAX to LAGMAX do
        begin
          xx := 44 + Round((lag + LAGMAX) / (2 * LAGMAX) * 560);
          y := 466 - Round(Max(0, FCorr[lag]) / pk * 62);
          if lag = -LAGMAX then MoveTo(xx, y) else LineTo(xx, y);
        end;
      Pen.Color := CL_GRID;
      xx := 44 + Round((0 + LAGMAX) / (2 * LAGMAX) * 560);
      MoveTo(xx, 398); LineTo(xx, 468);
      // 峰
      peakX := 44 + Round((FPeakLag + LAGMAX) / (2 * LAGMAX) * 560);
      Pen.Color := CL_BAD; Pen.Width := 2;
      MoveTo(peakX, 398); LineTo(peakX, 468);
      Pen.Width := 1;
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_BAD;
      TextOut(peakX - 18, 388, Format('%d 点', [FPeakLag]));
      Font.Color := CL_MUTE;
      TextOut(44, 468, '-60');
      TextOut(xx - 6, 468, '0');
      TextOut(586, 468, '+60');

      // 结论
      FramePx(FChart.Canvas, Rect(12, 484, PW - 12, PH - 8), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
      TextOut(22, 490, VerdictText);
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(22, 512, Format('你拖出来的偏移：%d 点（%.0f ms）；互相关峰：%d 点（%.0f ms）；相关度 %.2f',
        [FOffset, FOffset / FS * 1000, FPeakLag, FPeakLag / FS * 1000, FPeakCorr]));
      TextOut(22, 522, '公式：x = (L − v·Δt) / 2。管长 180 m、声速 1200 m/s 时，1 个采样点（2 ms）≈ 1.2 m。');
      TextOut(22, 536, '所以时滞差 5 点就偏 6 m——现场要拿管材声速和管径修正，铸铁/PE 差得不少。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaLeakForm.UpdateKpi;
var
  d, e: Double;
begin
  d := DistEstimate;
  e := Abs(d - TRUED);
  lblV1.Caption := Format('%d 点', [FPeakLag]);
  lblV2.Caption := Format('%d ms', [Round(FPeakLag / FS * 1000)]);
  lblV3.Caption := Format('%.0f m', [d]);
  lblV4.Caption := Format('%.0f m', [e]);
  if e <= 3 then lblV4.Font.Color := CL_GOOD else lblV4.Font.Color := CL_BAD;
  lblV5.Caption := Format('相关度 %.2f', [FPeakCorr]);
  if FPeakCorr >= 0.5 then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_ACC;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaLeakForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button <> mbLeft) or (Y < 254) or (Y > 374) then Exit;
  FDragging := True;
  FDragX := X;
  FOffset0 := FOffset;
end;

procedure TLayaLeakForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  dl: Integer;
begin
  if not FDragging then Exit;
  dl := Round((X - FDragX) / PxPerSample);
  FOffset := FOffset0 + dl;
  if FOffset > LAGMAX then FOffset := LAGMAX;
  if FOffset < -LAGMAX then FOffset := -LAGMAX;
  Render;
  UpdateKpi;
end;

procedure TLayaLeakForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button <> mbLeft) or (not FDragging) then Exit;
  FDragging := False;
  LogLine(Format('drag       : 手动偏移 %d 点（%.0f ms），互相关峰 %d 点', [FOffset, FOffset / FS * 1000, FPeakLag]));
  SaveStatsCsv;
end;

procedure TLayaLeakForm.btnAlignClick(Sender: TObject);
begin
  FOffset := FPeakLag;
  Render; UpdateKpi;
  LogLine(Format('align      : 按互相关峰对齐 %d 点 → 距 A %.0f m（真值 %.0f m）', [FPeakLag, DistEstimate, TRUED]));
  SaveStatsCsv;
end;

procedure TLayaLeakForm.btnResetClick(Sender: TObject);
begin
  FOffset := 0;
  Render; UpdateKpi;
  LogLine('reset      : 偏移归零');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaLeakForm.AttachService;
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

procedure TLayaLeakForm.AttachWork;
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
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaLeakForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机相关照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaLeakForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaLeakForm.btnAdviceClick(Sender: TObject);
var
  i: Integer;
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Water distribution leak location. Two pressure sensors %.0f meters apart, sound speed %.0f meters per second, ' +
    'sampling %.0f hertz. Cross correlation peak at %d samples equals %.0f milliseconds, giving leak distance %.0f meters from sensor A, ' +
    'peak correlation coefficient %.2f. Night minimum flow says the district has a leak but cannot locate it. ' +
    'Question: where is the leak?',
    [PIPE, VD, FS, FPeakLag, FPeakLag / FS * 1000, DistEstimate, FPeakCorr]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'zone', 'Pick the leak zone.');
  LayaChoiceOption(FQuestions.O['zone'], 'near_a', 'Near sensor A');
  LayaChoiceOption(FQuestions.O['zone'], 'middle', 'Middle of the section');
  LayaChoiceOption(FQuestions.O['zone'], 'near_b', 'Near sensor B');
  LayaChoiceOption(FQuestions.O['zone'], 'no_leak', 'No reliable peak');

  LogLine(Format('advice     : 本机 %s（%.0f m，相关 %.2f）', [LocalKey, DistEstimate, FPeakCorr]));
  lblAdvice.Caption := '（laya 正在看两路波形…）';
  TLayaBusy.Show(Self, '正在判漏点…', '模型看时滞与相关度，本机算距离');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaLeakForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaLeakForm.AdviceDone;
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
          a := res.Answer('zone');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
        end;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '不一致 → 以互相关时滞算出的距离为准。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaLeakForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('pipe_m|%.1f', [PIPE]));
    sl.Add(Format('sound_speed|%.1f', [VD]));
    sl.Add(Format('fs_hz|%.1f', [FS]));
    sl.Add(Format('peak_lag_samples|%d', [FPeakLag]));
    sl.Add(Format('peak_lag_ms|%.1f', [FPeakLag / FS * 1000]));
    sl.Add(Format('peak_corr|%.4f', [FPeakCorr]));
    sl.Add(Format('distance_from_a_m|%.2f', [DistEstimate]));
    sl.Add(Format('truth_m|%.1f', [TRUED]));
    sl.Add(Format('error_m|%.2f', [Abs(DistEstimate - TRUED)]));
    sl.Add(Format('user_offset_samples|%d', [FOffset]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaLeakForm.LogLine(const S: string);
begin
  // 日志器把入参当格式串，正文里的 % 必须转义，否则会被截断
  if FLog <> nil then FLog.Write_(StringReplace(S, '%', '%%', [rfReplaceAll]));
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaLeakForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FOffset := FPeakLag;
        Render; UpdateKpi;
        LogLine(Format('selftest   : 峰 %d 点（%.0f ms），距 A %.1f m，真值 %.0f m，误差 %.1f m，相关 %.2f → %s',
          [FPeakLag, FPeakLag / FS * 1000, DistEstimate, TRUED, Abs(DistEstimate - TRUED), FPeakCorr, LocalKey]));
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaLeakForm.BuildUi;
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
      Caption := '管网漏点定位 · 拖波形找时滞';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1010; Height := 20; AutoSize := False;
      Caption := '用途：DMA 夜间最小流量只能证明"这段有漏"，定不到点；两只压力表的相关时滞能把漏点收到十几米内，抢修队才有得挖。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1010; Height := 20; AutoSize := False;
      Caption := '操作路径：① 看两路波形的漏噪声错开多少 → ② 按住 B 表波形左右拖，让两段噪声对齐 → ③ 看互相关峰给出的时滞与距离 → ④ 点【自动对齐】对比你手拖的偏差 → ⑤ 让 laya 判漏点在 A 侧/中间/B 侧';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1020; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1010; Height := 22; AutoSize := False;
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
      Caption := '管段与两表波形'; Font.Size := 9; Font.Color := CL_MUTE;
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 10; Caption := '互相关峰（时滞）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 10; Caption := '折合时间'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '估计距 A'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 62; Caption := '与真值误差'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 110; Caption := '相关度'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 282; Height := 40; AutoSize := False;
      WordWrap := True; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnAlign := TButton.Create(Self);
  with btnAlign do begin Parent := pnlRight; Left := 16; Top := 186; Width := 132; Height := 28; Caption := '自动对齐'; OnClick := btnAlignClick; Font.Size := 9; end;
  btnReset := TButton.Create(Self);
  with btnReset do begin Parent := pnlRight; Left := 154; Top := 186; Width := 132; Height := 28; Caption := '偏移归零'; OnClick := btnResetClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 220; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 220; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 258; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选区段，距离由本机互相关算）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 344; Width := 282; Height := 224; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：管段 180 m，声速 1200 m/s，采样 500 Hz（1 点 = 2 ms）。' +
        '漏点噪声是一段带包络的宽带噪声，B 表比 A 表晚 (L−2x)/v 秒。' +
        '互相关归一化系数 = Σab / √(Σa²·Σb²)，搜索 ±60 点；峰位即 Δt。' +
        '距离 x = (L − v·Δt)/2，Δt 取 B 相对 A 的滞后（正 = 漏点靠 A）。' +
        '判据：相关度 <0.25 认为定不出（背景噪声盖过漏噪声）；否则按 x 分 A 侧/<60 m、中间 60–120 m、B 侧/>120 m。' +
        '实际工程还要按管材、管径、三通反射修正声速。';
    end;
end;

procedure TLayaLeakForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaLeakForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaLeakForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FOffset := 0; FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '管网漏点定位 · 拖波形找时滞（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  GenSignals;
  CrossCorr;

  BuildUi;
  Render; UpdateKpi;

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

  LogLine(Format('start      : 峰 %d 点（%.0f ms）→ 距 A %.1f m，真值 %.0f m，相关 %.2f',
    [FPeakLag, FPeakLag / FS * 1000, DistEstimate, TRUED, FPeakCorr]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaLeakForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaLeakForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
