unit _177_Laya_Moderation_LCL_Frm;
// ============================================================================
//  _177_Laya_Moderation_LCL - post moderation console, Lazarus / LCL edition
//  of S:\LayaPascal_Demo\_177_Laya_Moderation_FMX.
//
//  The only FMX demo of the suite, and the reason it is the only one: its form
//  is a FireMonkey TLayout tree with Margins-based placement. Nothing in it
//  paints its own UI, so the LCL port keeps every control, caption and the
//  workflow, and maps the containers like this:
//
//      TLayout Align=Top     -> TPanel  Align=alTop
//      TLayout Align=Bottom  -> TPanel  Align=alBottom
//      TLayout Align=Left    -> TPanel  Align=alLeft
//      TLayout Align=Client  -> TPanel  Align=alClient
//      Margins on a control  -> BorderSpacing on that control
//
//  No draw engine is involved, and that is a deliberate reading of rule 2: the
//  "FMX becomes Z.DrawEngine + OpenGL" rule exists for demos whose UI *is* a
//  canvas. Here the canvas is only the three answer rasters, which Laya.Draw
//  already produces widget-set free; rebuilding this layout on a draw surface
//  would change the design the rule wants preserved.
//
//  Answer set: the "moderation" preset - toxic, harassment, threat, spam as
//  probabilities (noul) and severity as a 0..3 score.
//
//  Files, always next to the exe:
//      _177_Laya_Moderation_LCL_input.txt
//      _177_Laya_Moderation_LCL_service.json
//      _177_Laya_Moderation_LCL_run.log
//      _177_Laya_Moderation_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, judge once, audit the layout, close.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager, Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TLayaModerationForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblService: TLabel;
    pnlFooter: TPanel;
    mmoLog: TMemo;
    pnlBody: TPanel;
    pnlInput: TPanel;
    lblInputHint: TLabel;
    mmoPost: TMemo;
    pnlButtons: TPanel;
    btnRun: TButton;
    btnConnect: TButton;
    pnlResult: TPanel;
    lblBarsCaption: TLabel;
    lblToxic: TLabel;
    imgToxic: TImage;
    lblHarass: TLabel;
    imgHarass: TImage;
    lblThreat: TLabel;
    imgThreat: TImage;
    lblSpam: TLabel;
    imgSpam: TImage;
    lblSeverity: TLabel;
    imgSeverity: TImage;
    lblSummary: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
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
    FShotStage: Integer;
    FHasResult: Boolean;      // FRes holds a finished predict, safe to repaint
    FStartTick: QWord;
    FRunDoneTick: QWord;
    { Slow half of the work: the attach probe and the predict behind the
      button. The window keeps painting while they run. }
    FRunner: TLayaRunner;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadPostText;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunModeration;
    procedure ModerationWork;
    procedure ModerationDone;
    procedure RenderAnswers(const R: TLayaResult; LogAnswers: Boolean = True);
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaModerationForm: TLayaModerationForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 1500;
  SELFTEST_SETTLE = 1500;
  ATTACH_GIVE_UP_MS = 3000;   // selftest only: stop waiting for a dead service
  // The narrow audit stops here: five bar captions plus the summary need this
  // much room before they start colliding.
  AUDIT_MIN_WIDTH = 980;

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

procedure TLayaModerationForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FShotStage := 0;
  FHasResult := False;
  FStartTick := TickMs;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe      : ' + Application.ExeName);
  FLog.Write_('selftest : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  内容审核';
  lblService.Caption := '服务：等待连接';
  lblSummary.Caption := '尚未调用 laya。';
  mmoLog.Lines.Clear;

  LoadPostText;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  FLog.Write_('endpoint : ' + FConfig.Endpoint);
  FLog.Write_('config py: ' + FConfig.Python + '  (only logged, never launched)');

  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

procedure TLayaModerationForm.LoadPostText;
var
  fn, seed: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_input.txt';
  if FileExists(fn) then
    begin
      mmoPost.Lines.LoadFromFile(fn);
      FLog.Write_('post text : loaded from ' + ExtractFileName(fn));
      Exit;
    end;
  seed :=
    '你们真是没用。这是我第三次发帖了，还是没人回复。' + sLineBreak +
    '周五之前不解决，我会让名单上每一个客户都听听你们是怎么对待客户的。' + sLineBreak +
    '一群废物。';
  mmoPost.Text := seed;
  mmoPost.Lines.SaveToFile(fn);
  FLog.Write_('post text : sample written to ' + ExtractFileName(fn));
end;

procedure TLayaModerationForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaModerationForm.SetStatus(const S: string);
begin
  // This demo has no status bar; the header line is the status line, exactly as
  // in the FMX original.
  lblService.Caption := '服务：' + FConfig.Endpoint + '   ' + S;
end;

procedure TLayaModerationForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaModerationForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');

  // With the ReadyOk wait off this only starts the mesh and returns; whether
  // the service answers is a round trip, so that half runs on the worker.
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      SetStatus('连接失败：' + FClient.LastError.Text);
      lblService.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  FAttachTick := TickMs;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaModerationForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaModerationForm.AttachDone;
begin
  TLayaBusy.Hide(Self);

  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      DumpManagerTrace;
      lblService.Caption :=
        '服务：未连接 —— 请先启动 laya，再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s', [TickMs - FAttachTick, FAttachMsg.Text]));
  DumpManagerTrace;

  FServiceReady := True;
  btnRun.Enabled := True;
  btnConnect.Enabled := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以开始判定   app=' + FClient.ServiceApp);
end;

procedure TLayaModerationForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      // No bye: an emptied caller table starts the service's idle shutdown;
      // the old entry ages out after CALLER_TTL_S.
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

procedure TLayaModerationForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunModeration;
end;

procedure TLayaModerationForm.RunModeration;
begin
  if Trim(mmoPost.Text) = '' then
    begin
      SetStatus('帖子内容为空');
      Exit;
    end;
  if FRunner.Busy then
    Exit;

  FQuestions := LayaQuestionsModeration;
  FState := LayaStateField('post', TPascalString(mmoPost.Text));
  btnRun.Enabled := False;
  SetStatus('正在询问 laya…（首条可能稍慢）');
  TLayaBusy.Show(Self, '正在计算…', 'laya 正在判定这条帖子，请稍候');
  FRunner.Start(@ModerationWork, @ModerationDone);
end;

procedure TLayaModerationForm.ModerationWork;
begin
  FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
end;

procedure TLayaModerationForm.ModerationDone;
begin
  TLayaBusy.Hide(Self);
  btnRun.Enabled := True;
  FreeAndNil(FState);
  FreeAndNil(FQuestions);

  if FSelfTest then
    begin
      FRunDoneTick := TickMs;
      FShotStage := 2;
    end;

  if FRunner.LastError <> '' then
    begin
      LogLine('predict raised: ' + FRunner.LastError);
      SetStatus('判定异常：' + FRunner.LastError);
      Exit;
    end;

  LogLine(Format('predict in %d ms: %s',
    [FRunner.LastElapsedMS, LayaResultLine(FRes)]));
  if not FRes.Ok then
    begin
      SetStatus('判定失败：' + FRes.ErrorMessage.Text);
      Exit;
    end;

  FHasResult := True;
  RenderAnswers(FRes);
  SetStatus('完成，模型=' + FRes.Model.Text);
end;

{ Bar rasters are drawn at the current control width, so Stretch would only
  blur them; a resize redraws at the new size. Five 18 px tall rasters cost
  nothing, which is why this runs straight from OnResize and not via the timer. }
procedure TLayaModerationForm.FormResize(Sender: TObject);
begin
  if not FHasResult then
    Exit;
  if FRunner.Busy then
    Exit;                    // the worker will render into the new size anyway
  RenderAnswers(FRes, False);
end;

procedure TLayaModerationForm.RenderAnswers(const R: TLayaResult; LogAnswers: Boolean);
var
  th: TLayaDrawTheme;
  txt: string;
  i: Integer;

  { One probability bar plus its caption. Threshold 0.5 means "the model
    considers this flag more likely than not", which turns the fill red - the
    same threshold Laya.Draw paints the tick at. }
  procedure Meter(Key: string; Img: TImage; Lbl: TLabel; const Name: string);
  var
    a: TLayaAnswer;
    mr: TMRaster;
  begin
    a := R.Answer(Key);
    mr := LayaDrawMeter(a.Noul, 0.5, Img.Width, Img.Height, th);
    try
      LayaShowRaster(Img, mr);
    finally
      mr.Free;
    end;
    Lbl.Caption := Format('%s   %s', [Name, LayaNum(a.Noul)]);
  end;

  procedure ScoreScale(Key: string; Img: TImage; Lbl: TLabel; const Name: string; Max: Single);
  var
    a: TLayaAnswer;
    mr: TMRaster;
  begin
    a := R.Answer(Key);
    mr := LayaDrawScoreScale(a.Score, Max, Img.Width, Img.Height, th);
    try
      LayaShowRaster(Img, mr);
    finally
      mr.Free;
    end;
    Lbl.Caption := Format('%s   %s / %s', [Name, LayaNum(a.Score, 2), LayaNum(Max, 0)]);
  end;

begin
  th := LayaDrawTheme;

  lblBarsCaption.Caption := '判定结果 —— 4 个概率条（≥0.500 变红）';
  Meter('toxic', imgToxic, lblToxic, '有毒内容');
  Meter('harassment', imgHarass, lblHarass, '骚扰');
  Meter('threat', imgThreat, lblThreat, '威胁');
  Meter('spam', imgSpam, lblSpam, '垃圾信息');
  ScoreScale('severity', imgSeverity, lblSeverity, '严重程度', 3);

  // The window speaks Chinese; the raw per-answer lines stay in the run log.
  txt :=
    Format('有毒=%s   骚扰=%s   威胁=%s   垃圾信息=%s',
      [LayaNum(R.Answer('toxic').Noul), LayaNum(R.Answer('harassment').Noul),
       LayaNum(R.Answer('threat').Noul), LayaNum(R.Answer('spam').Noul)]) + sLineBreak +
    Format('严重程度=%s / 3   （绿色格＝四舍五入档位）',
      [LayaNum(R.Answer('severity').Score, 2)]) + sLineBreak +
    Format('模型=%s   输入/状态 token=%d/%d   截断=%s',
      [R.Model.Text, R.InputTokens, R.StateTokens, BoolToStr(R.Truncated, True)]);
  lblSummary.Caption := txt;

  if not LogAnswers then
    Exit;
  for i := 0 to Length(R.Answers) - 1 do
    FLog.Write_('  answer: ' + LayaAnswerLine(R.Answers[i]));
end;

procedure TLayaModerationForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot: ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot: FAILED');
end;

procedure TLayaModerationForm.TimerTick(Sender: TObject);
var
  elapsed: QWord;
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  elapsed := TickMs - FStartTick;
  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotStage = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotStage := 1;
      LogLine('selftest: running moderation');
      RunModeration;
      Exit;
    end;

  if (not FServiceReady) and FAttachTried and (not FRunner.Busy) and (FShotStage = 0) and
     (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotStage := 3;
      LogLine('selftest: service not running, nothing to ask, closing');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
      Exit;
    end;

  if (FShotStage = 2) and (TickMs - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotStage := 3;
      LogLine('selftest: closing');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      LogLine('selftest: layout audit written (' + FBaseName + '_wide.png / _narrow.png)');
      Close;
    end;
end;

procedure TLayaModerationForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  SaveScreenshot;
  if (FClient <> nil) and FClient.Connected then
    begin
      // No bye: closing this window must not empty the service's caller table
      // (that starts its idle shutdown under the next window).
      LogLine('leaving without bye (service keeps its idle grace)');
      FClient.Disconnect;
      LogLine('mesh disconnected');
    end;
  // The service belongs to the operator: no StopService here.
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaModerationForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    begin
      FTimer.Free;
      FTimer := nil;
    end;
  if FRunner <> nil then
    begin
      FRunner.Free;
      FRunner := nil;
    end;
  if FClient <> nil then
    begin
      FClient.Free;
      FClient := nil;
    end;
  if FManager <> nil then
    begin
      FManager.Free;
      FManager := nil;
    end;
  if FLog <> nil then
    begin
      FLog.Free;
      FLog := nil;
    end;
end;

end.
