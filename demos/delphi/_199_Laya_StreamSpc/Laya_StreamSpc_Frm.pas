unit Laya_StreamSpc_Frm;
// ============================================================================
//  _199_Laya_StreamSpc - 在线流控看板：数据一片一片进来，判异跟着走。
//
//  前面几个 demo 都是"给我数据，我出表"。这一版反过来：表不会等你。
//  点【开始推流】，每 150 ms 进来一片 CMP 抛光后的氧化层厚度；X 图、EWMA、
//  双侧 CUSUM 三条监控同时在跑，谁先越界谁报警。报警灯亮起来的时候，界面上
//  只有一件事可以按——【调机】，按下去记录一次干预，量测中心随之移动。
//
//  为什么这件事统计上难：X 图对 1.5σ 这种"漂移"几乎无感，CUSUM 看累积偏差，
//  EWMA 看平滑后的位置，三者灵敏区间不同。同一段数据，X 图可能一片太平，
//  CUSUM 早就报警了。停不停线，取决于你信哪一条。
//
//  laya 在这里读设备维护记录（换抛光垫、修气路、调压力），判断这次偏移是不是
//  已知干预引起的——是，则更像设备动作；不是，才值得判工艺漂移、停线复查。
//
//  文件：_199_Laya_StreamSpc_service.json / _data.csv(t|thickness|note) /
//        _run.log / _stats.csv / _screen.png
//  命令行：-selftest  连接、推完 200 片、读维护记录、截图、关窗
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge,
  Laya.Stat, Laya.Chart;

type
  TWaferRow = record
    T: Integer;
    V: Double;
    Note: string;
  end;

  TLayaStreamForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    lblTableCaption: TLabel;
    mmoTable: TMemo;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    pnlLeft: TPanel;
    lblParamCaption: TLabel;
    lblSpeed: TLabel;
    edSpeed: TEdit;
    lblAlarm: TLabel;
    lblStat: TLabel;
    btnStart: TButton;
    btnPause: TButton;
    btnAdjust: TButton;
    btnConnect: TButton;
    lblService: TLabel;
    pnlRight: TPanel;
    lblMainCaption: TLabel;
    imgMain: TImage;
    lblMainNote: TLabel;
    lblSecondCaption: TLabel;
    imgSecond: TImage;
    lblSecondNote: TLabel;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnStartClick(Sender: TObject);
    procedure btnPauseClick(Sender: TObject);
    procedure btnAdjustClick(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: Cardinal;
    FRunDoneTick: Cardinal;
    FRunner: TLayaRunner;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FQuestions: TZ_JsonObject;
    FRows: array of TWaferRow;
    FIndex: Integer;
    FLive: Boolean;
    FAdjust: Double;
    FMu, FSig: Double;
FTailMean: Double;
    FEwma: Double;
    FAlarmIdx: Integer;
    FAlarmKind: string;
    FCusHigh, FCusLow: Double;
    FPeakCusHigh, FPeakCusLow: Double;
    FModelAsked, FModelYes: Integer;
    FNoteIdx: array of Integer;
    FAlarms: TStringList;
    FRendered: Boolean;
    FTickCount: Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure ResetRun;
    procedure PushOne;
    procedure StepStat;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AskNotes;
    procedure EvalWork;
    procedure EvalDone;
    procedure RenderAll;
    procedure DrawX;
    procedure DrawCusum;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaStreamForm: TLayaStreamForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2400;
  SELFTEST_SETTLE = 1600;
  BASE_N = 20;
  EWMA_LAMBDA = 0.2;
  EWMA_L = 3.0;
  CUSUM_K = 0.5;
  CUSUM_H = 5.0;
  TARGET = 950.0;

procedure TLayaStreamForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaStreamForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaStreamForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;
  f: TArray<string>;
  p: Integer;
begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    begin
      FLog.Write_('data       : missing ' + ExtractFileName(fn));
      Exit;
    end;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn, TEncoding.UTF8);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        f := line.Split(['|']);
        if Length(f) < 2 then
          Continue;
        p := Length(FRows);
        SetLength(FRows, p + 1);
        FRows[p].T := StrToIntDef(f[0], p);
        FRows[p].V := StrToFloatDef(StringReplace(Trim(f[1]), ',', '.', []), 0);
        if Length(f) > 2 then
          FRows[p].Note := Trim(f[2])
        else
          FRows[p].Note := '';
      end;
  finally
    sl.Free;
  end;
  FLog.Write_(Format('data       : %d wafers from %s', [Length(FRows), ExtractFileName(fn)]));
end;

{ 前 20 片当基线：中心与 sigma 都从这一段估，之后所有限钉在它上面，
  这正是 SPC 的规矩——不能一边看数据一边改限。 }
procedure TLayaStreamForm.ResetRun;
var
  i, n: Integer;
  s: Double;
begin
  n := Min(BASE_N, Length(FRows));
  FMu := 0;
  for i := 0 to n - 1 do
    FMu := FMu + FRows[i].V;
  if n > 0 then
    FMu := FMu / n;
  s := 0;
  for i := 0 to n - 1 do
    s := s + Sqr(FRows[i].V - FMu);
  if n > 1 then
    FSig := Sqrt(s / (n - 1))
  else
    FSig := 1;
  if FSig < 0.5 then
    FSig := 0.5;

  FIndex := 0;
  FEwma := FMu;
  FAdjust := 0;
  FAlarmIdx := -1;
  FAlarmKind := '';
  FCusHigh := 0;
  FCusLow := 0;
  FPeakCusHigh := 0;
  FPeakCusLow := 0;
  FLive := False;
  FAlarms.Clear;
  LogLine(Format('baseline   : 前 %d 片 mu=%.2f sigma=%.2f（目标 %.0f）', [n, FMu, FSig, TARGET]));
end;

{ 推进一片：算 EWMA 与双侧 CUSUM，越界就记一次报警。 }
procedure TLayaStreamForm.PushOne;
var
  X, Z, SH, SL, H2: Double;
begin
  if FIndex >= Length(FRows) then
    begin
      FLive := False;
      LogLine('stream     : 200 片推完');
      SetStatus('推流结束：共 ' + IntToStr(FIndex) + ' 片');
      Exit;
    end;

  X := FRows[FIndex].V + FAdjust;

  Z := EWMA_LAMBDA * X + (1 - EWMA_LAMBDA) * FEwma;
  H2 := FMu + EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA));
  SH := FCusHigh + (X - FMu - CUSUM_K * FSig);
  if SH < 0 then
    SH := 0;
  SL := FCusLow - (X - FMu + CUSUM_K * FSig);
  if SL < 0 then
    SL := 0;

  Inc(FIndex);
  FEwma := Z;
  FCusHigh := SH;
  FCusLow := SL;
  if SH > FPeakCusHigh then
    FPeakCusHigh := SH;
  if SL > FPeakCusLow then
    FPeakCusLow := SL;

  if (FAlarmIdx < 0) and ((Abs(Z - FMu) > H2) or (SH > CUSUM_H * FSig) or
     (SL > CUSUM_H * FSig)) then
    begin
      FAlarmIdx := FIndex;
      if SH > CUSUM_H * FSig then
        FAlarmKind := 'CUSUM 上侧累积'
      else if SL > CUSUM_H * FSig then
        FAlarmKind := 'CUSUM 下侧累积'
      else
        FAlarmKind := 'EWMA 越限';
      LogLine(Format('alarm      : 第 %d 片 %s（值 %.1f，EWMA %.1f，EWMA 限 ±%.1f）',
        [FIndex, FAlarmKind, X, Z, EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA))]));
    end;
end;

procedure TLayaStreamForm.StepStat;
var
  i, n, outX: Integer;
  sum, d: Double;
begin
  n := FIndex;
  if n = 0 then
    Exit;
  outX := 0;
  sum := 0;
  for i := 0 to n - 1 do
    begin
      d := FRows[i].V + FAdjust;
      sum := sum + d;
      if (d > FMu + 3 * FSig) or (d < FMu - 3 * FSig) then
        Inc(outX);
    end;

  lblStat.Caption := Format(
    '已推 %d / %d 片' + sLineBreak +
    '基线 mu %.1f  sigma %.2f' + sLineBreak +
    '当前均值 %.1f   超 3σ %d 片' + sLineBreak +
    'CUSUM 峰值 +%.1fσ / -%.1fσ' + sLineBreak +
    '调机偏移 %+.1f Å',
    [n, Length(FRows), FMu, FSig, sum / n, outX,
     FPeakCusHigh / FSig, FPeakCusLow / FSig, FAdjust]);

  if FAlarmIdx < 0 then
    begin
      lblAlarm.Font.Color := RGB(30, 130, 70);
      lblAlarm.Caption := '在控' + sLineBreak + '无报警';
    end
  else
    begin
      lblAlarm.Font.Color := RGB(190, 30, 30);
      lblAlarm.Caption := Format('报警 @%d 片', [FAlarmIdx]) + sLineBreak + FAlarmKind;
    end;
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaStreamForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FRendered := False;
  FTickCount := 0;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FAlarms := TStringList.Create;
  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未开始：点【开始推流】。';
  lblSecondNote.Caption := '';

  LoadRows;
  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName +
    '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  FStartTick := GetTickCount;
  FShotTick := 0;
  FRunDoneTick := 0;
  btnConnect.Enabled := False;
  edSpeed.Text := '150';

  ResetRun;
  FillTable;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 150;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
  UpdateBusy;
end;

procedure TLayaStreamForm.UpdateBusy;
begin
  btnStart.Enabled := (not FRunner.Busy) and (not FLive);
  btnPause.Enabled := FLive and (not FRunner.Busy);
  btnAdjust.Enabled := (not FRunner.Busy) and (FIndex > 0);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaStreamForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      lblService.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;
  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaStreamForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaStreamForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      lblService.Caption :=
        '服务：未连接 —— 请在 laya 目录运行 laya.cmd 或 python laya.py，再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      UpdateBusy;
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  FServiceReady := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪：点【开始推流】');
  UpdateBusy;
end;

procedure TLayaStreamForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      FClient.Disconnect;
      FServiceReady := False;
    end;
  AttachService;
end;

procedure TLayaStreamForm.btnStartClick(Sender: TObject);
begin
  if FIndex >= Length(FRows) then
    ResetRun;
  FLive := True;
  LogLine('stream     : 开始推流');
  SetStatus('推流中：每 150 ms 一片，越界面板立刻变色');
  UpdateBusy;
end;

procedure TLayaStreamForm.btnPauseClick(Sender: TObject);
begin
  FLive := False;
  FAlarms.Add(Format('停在 %d 片（%s）', [FIndex,
    IfThen(FAlarmIdx >= 0, FAlarmKind, '未报警')]));
  LogLine(Format('stream     : 停在 %d 片，读维护记录', [FIndex]));
  UpdateBusy;
  FillTable;
  AskNotes;
end;

procedure TLayaStreamForm.btnAdjustClick(Sender: TObject);
var
  d: Double;
begin
  { 调机：把当前 EWMA 与中心的偏离反向抵消，并记录一次干预 }
  d := FEwma - FMu;
  FAdjust := FAdjust - d;
  FAlarms.Add(Format('调机 @%d 片，抵消偏移 %+.1f Å（累计调机 %+.1f）',
    [FIndex, -d, FAdjust]));
  LogLine(Format('adjust     : 第 %d 片调机，量测偏移 %+.2f（EWMA 回到中心 %.1f）',
    [FIndex, -d, FMu]));
  FCusHigh := 0;
  FCusLow := 0;
  StepStat;
  RenderAll;
  FillTable;
  UpdateBusy;
end;

{ ------------------------------------------------------------- 维护记录判读 - }

procedure TLayaStreamForm.AskNotes;
var
  i, k: Integer;
begin
  SetLength(FNoteIdx, 0);
  FreeAndNil(FStates);
  FStates := TStringList.Create;
  for i := 0 to Length(FRows) - 1 do
    if (Trim(FRows[i].Note) <> '') and (i < FIndex) then
      begin
        k := Length(FNoteIdx);
        SetLength(FNoteIdx, k + 1);
        FNoteIdx[k] := i;
        FStates.Add(Trim(FRows[i].Note));
      end;

  if FStates.Count = 0 then
    begin
      LogLine('laya       : 这一段没有维护记录可读');
      FreeAndNil(FStates);
      FRunDoneTick := GetTickCount;
      Exit;
    end;

  if not FServiceReady then
    begin
      LogLine('laya       : 未连接，跳过维护记录判读');
      FreeAndNil(FStates);
      FRunDoneTick := GetTickCount;
      Exit;
    end;

  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddNoul(FQuestions, 'shift',
    'Does the maintenance record describe an action that changes the machine setup - a pad or consumable change, a setpoint change of pressure/temperature, an air or water line adjustment, or a return to service after repair? Answer yes or no.');
  LogLine(Format('laya       : %d 条维护记录', [FStates.Count]));
  TLayaBusy.Show(Self, '正在判读…', 'laya 正在读设备维护记录：这次偏移是否由已知干预引起');
  FRunner.Start(EvalWork, EvalDone);
end;

procedure TLayaStreamForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 4, 'record');
end;

procedure TLayaStreamForm.EvalDone;
var
  k, i: Integer;
  res: TLayaResult;
  a: TLayaAnswer;
  said: string;
  nearIdx: Integer;
  expl, hadNear: Boolean;
  pYes, m: Double;
begin
  TLayaBusy.Hide(Self);
  FModelAsked := 0;
  FModelYes := 0;
  nearIdx := -1;

  if FBatch.Ok then
    for k := 0 to High(FNoteIdx) do
      begin
        if k >= FBatch.Count then
          Break;
        res := FBatch.Item(k);
        if not res.Ok then
          Continue;
        a := res.Answer('shift');
        { noul 问题的答案是一个"是"的概率，Choice 字段对 noul 没有意义。 }
        if a.HasNoul then
          pYes := a.Noul
        else
          pYes := IfThen(Pos('是', Trim(a.Choice)) > 0, 1.0, 0.0);
        i := FNoteIdx[k];
        Inc(FModelAsked);
        if pYes >= 0.40 then
          begin
            Inc(FModelYes);
            LogLine(Format('laya       : 第 %d 片 “%s” → 是（p=%.2f）', [i + 1, FRows[i].Note, pYes]));
            if (FAlarmIdx > 0) and (Abs(i + 1 - FAlarmIdx) <= 40) then
              nearIdx := i;
          end
        else
          LogLine(Format('laya       : 第 %d 片 “%s” → 否（p=%.2f）', [i + 1, FRows[i].Note, pYes]));
      end;

  hadNear := nearIdx >= 0;
  expl := hadNear;

  { 就算记录里有干预，也要看干预之后中心回来没有：调完了还在偏，就说明
    这次偏移不是那次维修造成的，模型给的“是”只解释了一半。 }
  if expl and (FIndex > 20) then
    begin
      m := 0;
      for k := FIndex - 20 to FIndex - 1 do
        m := m + FRows[k].V + FAdjust;
      m := m / 20;
      FTailMean := m;
      if Abs(m - FMu) > 2 * EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA)) then
        expl := False;
    end;

  if FAlarmIdx > 0 then
    if expl then
      begin
        LogLine(Format('laya       : 报警前 40 片内有已知干预，干预后末 20 片均值 %.1f 已回到基线 %.1f —— 先按设备动作结案',
          [FTailMean, FMu]));
        FAlarmKind := FAlarmKind + ' / 已知干预可解释';
      end
    else if hadNear then
      begin
        LogLine(Format('laya       : 记录说做过维修，但干预后末 20 片均值 %.1f 仍偏基线 %.1f —— 这次漂移不是那次维修造成的，判工艺漂移',
          [FTailMean, FMu]));
        FAlarmKind := FAlarmKind + ' / 疑似工艺漂移（维修未解释）';
      end
    else
      begin
        LogLine('laya       : 报警前 40 片内没有任何改变中心的维护动作 —— 判工艺漂移，建议停线复查');
        FAlarmKind := FAlarmKind + ' / 疑似工艺漂移（无干预）';
      end;

  StepStat;
  FillTable;
  RenderAll;
  if FSelfTest then
    FRunDoneTick := GetTickCount;
  UpdateBusy;
  if expl then
    said := '已知干预'
  else if hadNear then
    said := '维修未排除'
  else
    said := '未见干预';
  SetStatus(Format('维护记录 %d 条，“改变中心”%d 条；报警解释：%s',
    [FModelAsked, FModelYes, said]));
end;

{ ------------------------------------------------------------------- drawing - }

procedure TLayaStreamForm.DrawX;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, n: Integer;
  X, Z: Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  n := FIndex;
  if n < 1 then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], '单片厚度', lcPoints, LayaChartPalette(1));
  LayaSeriesStart(S[1], 'EWMA (λ=0.2)', lcLine, LayaChartPalette(0));
  Z := FMu;
  for i := 0 to n - 1 do
    begin
      X := FRows[i].V + FAdjust;
      Z := EWMA_LAMBDA * X + (1 - EWMA_LAMBDA) * Z;
      LayaSeriesAdd(S[0], i + 1, X);
      LayaSeriesAdd(S[1], i + 1, Z);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := 'X 图 + EWMA：目标 950 Å，限由前 20 片估出';
  Opt.XCaption := '片序';
  Opt.YCaption := '厚度 Å';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := Max(60, n + 5);
  Opt.AutoY := False;
  Opt.YMin := FMu - 6 * FSig;
  Opt.YMax := FMu + 6 * FSig;
  Opt.YDecimals := 0;
  Opt.XDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 52;
  Opt.PadBottom := 28;
  SetLength(Opt.Marks, 4);
  Opt.Marks[0] := LayaMarkH(FMu + 3 * FSig, RColor(200, 90, 90, 255));
  Opt.Marks[1] := LayaMarkH(FMu - 3 * FSig, RColor(200, 90, 90, 255));
  Opt.Marks[2] := LayaMarkH(FMu + EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA)),
    RColor(90, 150, 220, 255));
  Opt.Marks[3] := LayaMarkH(FMu, RColor(140, 140, 150, 255));

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    '红色为 X 图 3σ 限（±%.1f Å），蓝色为 EWMA 限（±%.1f Å，更窄更灵），灰线是中心 %.1f Å。' +
    'EWMA 线先离开蓝线、散点还在红线里的那一段，就是"看平均值还没事、其实已经偏了"的那一段。',
    [3 * FSig, EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA)), FMu]);
end;

procedure TLayaStreamForm.DrawCusum;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, n: Integer;
  X, C1, C2: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  n := FIndex;
  if n < 1 then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'CUSUM+', lcLine, LayaChartPalette(2));
  LayaSeriesStart(S[1], 'CUSUM-', lcLine, LayaChartPalette(4));
  C1 := 0;
  C2 := 0;
  for i := 0 to n - 1 do
    begin
      X := FRows[i].V + FAdjust;
      C1 := C1 + (X - FMu - CUSUM_K * FSig);
      if C1 < 0 then
        C1 := 0;
      C2 := C2 - (X - FMu + CUSUM_K * FSig);
      if C2 < 0 then
        C2 := 0;
      LayaSeriesAdd(S[0], i + 1, C1 / FSig);
      LayaSeriesAdd(S[1], i + 1, C2 / FSig);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := '双侧 CUSUM（k=0.5σ, h=5σ）：累积偏差，专抓 1–1.5σ 的慢漂';
  Opt.XCaption := '片序';
  Opt.YCaption := '累积量 / σ';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := Max(60, n + 5);
  Opt.AutoY := False;
  Opt.YMin := -1;
  Opt.YMax := Max(CUSUM_H + 3, FPeakCusHigh / FSig * 1.12);
  Opt.YDecimals := 0;
  Opt.XDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 44;
  Opt.PadBottom := 26;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkH(CUSUM_H, RColor(220, 90, 90, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption := Format(
    '红线是 h=%.0fσ 判定界。当前峰值 +%.1fσ / -%.1fσ。累积量一旦碰界，说明中心已偏了不止一两片——' +
    '此时 X 图上的点很可能还都在限内，这也是只挂 X 图的车间最常漏掉的那一类偏移。',
    [CUSUM_H, FPeakCusHigh / FSig, FPeakCusLow / FSig]);
end;

procedure TLayaStreamForm.RenderAll;
begin
  FRendered := True;
  DrawX;
  DrawCusum;
  StepStat;
end;

procedure TLayaStreamForm.FillTable;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add(Format('推到 %d 片：报警 %s；CUSUM 峰值 +%.1fσ / -%.1fσ；调机累计 %+.1f Å',
      [FIndex, IfThen(FAlarmIdx < 0, '无', Format('@%d 片 %s', [FAlarmIdx, FAlarmKind])),
       FPeakCusHigh / FSig, FPeakCusLow / FSig, FAdjust]));
    sl.Add(Format('维护记录：%d 条，laya 判“改变量测中心”%d 条', [FModelAsked, FModelYes]));
    sl.Add('停线与调机记录');
    sl.Add('------------------------------------------');
    for i := 0 to FAlarms.Count - 1 do
      sl.Add(Format('%d. %s', [i + 1, FAlarms[i]]));
    if FAlarms.Count = 0 then
      sl.Add('（还没有停线或调机动作）');
    sl.Add('');
    sl.Add('维护记录（_data.csv 备注列）');
    sl.Add('------------------------------------------');
    for i := 0 to Length(FRows) - 1 do
      if Trim(FRows[i].Note) <> '' then
        sl.Add(Format('片 %d：%s', [i + 1, Trim(FRows[i].Note)]));
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

procedure TLayaStreamForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  X, Z, C1, C2: Double;
begin
  fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# stream spc');
    sl.Add('wafers,mu,sigma,target,alarm_index,alarm_kind,cusum_peak_high_sigma,cusum_peak_low_sigma,adjust');
    sl.Add(Format('%d,%.3f,%.3f,%.0f,%d,%s,%.3f,%.3f,%.3f',
      [FIndex, FMu, FSig, TARGET, FAlarmIdx, FAlarmKind,
       FPeakCusHigh / FSig, FPeakCusLow / FSig, FAdjust]));
    sl.Add('');
    sl.Add('# series');
    sl.Add('i,x,ewma,cusum_plus,cusum_minus');
    Z := FMu;
    C1 := 0;
    C2 := 0;
    for i := 0 to FIndex - 1 do
      begin
        X := FRows[i].V + FAdjust;
        Z := EWMA_LAMBDA * X + (1 - EWMA_LAMBDA) * Z;
        C1 := C1 + (X - FMu - CUSUM_K * FSig);
        if C1 < 0 then
          C1 := 0;
        C2 := C2 - (X - FMu + CUSUM_K * FSig);
        if C2 < 0 then
          C2 := 0;
        sl.Add(Format('%d,%.3f,%.3f,%.3f,%.3f', [i + 1, X, Z, C1 / FSig, C2 / FSig]));
      end;
    sl.Add('');
    sl.Add('# model on maintenance notes');
    sl.Add('notes_asked,notes_yes');
    sl.Add(Format('%d,%d', [FModelAsked, FModelYes]));
    sl.SaveToFile(fn, TEncoding.UTF8);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaStreamForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaStreamForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
  sp: Integer;
begin
  FRunner.Tick;
  elapsed := GetTickCount - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if FLive and (not FRunner.Busy) then
    begin
      Inc(FTickCount);
      sp := StrToIntDef(Trim(edSpeed.Text), 150);
      if sp < 40 then
        sp := 40;
      FTimer.Interval := sp;
      PushOne;
      if (FTickCount mod 3 = 0) or (FAlarmIdx = FIndex) then
        RenderAll;
      if FIndex >= Length(FRows) then
        begin
          FLive := False;
          UpdateBusy;
          RenderAll;
          FillTable;
        end;
    end;

  if not FSelfTest then
    Exit;

  if (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: pushing all 200 wafers, then reading maintenance notes');
      while FIndex < Length(FRows) do
        PushOne;
      FLive := False;
      RenderAll;
      FillTable;
      AskNotes;
      Exit;
    end;

  if (FShotTick = 1) and (not FRunner.Busy) then
    begin
      if FRunDoneTick = 0 then
        FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;

  if (FShotTick = 2) and (GetTickCount - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: closing');
      Close;
      Exit;
    end;
end;

procedure TLayaStreamForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaStreamForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  FLog.Section('shutdown');
  FLive := False;
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  SaveStatsCsv;
  SaveScreenshot;
  if (FClient <> nil) and (FClient.Connected or FAttachTried) then
    FClient.Disconnect;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaStreamForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FRunner <> nil then
    FreeAndNil(FRunner);
  if FClient <> nil then
    FreeAndNil(FClient);
  if FManager <> nil then
    FreeAndNil(FManager);
  if FAlarms <> nil then
    FreeAndNil(FAlarms);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

end.
