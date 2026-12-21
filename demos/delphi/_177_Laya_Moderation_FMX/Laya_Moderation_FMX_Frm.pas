unit Laya_Moderation_FMX_Frm;
// ============================================================================
//  Post moderation console (FireMonkey, Chinese UI).
//
//  Shows the same three rendering primitives as the VCL demo - Laya.Draw is
//  widget set neutral - but answers the "moderation" preset instead of triage:
//  toxic / harassment / threat / spam as probabilities and severity as a score.
//
//  Working model, same for every demo here: the operator starts laya first
//  (laya.cmd or python laya.py), this window only ATTACHES. It never spawns
//  python: a copied demo folder has no idea where the interpreter lives, and
//  CreateProcess 267 was the result of pretending otherwise.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  System.SysUtils, System.Classes, System.UITypes, System.Types,
  FMX.Types, FMX.Controls, FMX.Controls.Presentation, FMX.Forms, FMX.StdCtrls,
  FMX.Memo, FMX.Objects, FMX.Graphics, FMX.Layouts, FMX.ScrollBox,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Fmx.Bridge;

type
  TLayaModerationForm = class(TForm)
    layHeader: TLayout;
    lblTitle: TLabel;
    lblService: TLabel;
    layBody: TLayout;
    layInput: TLayout;
    lblInputHint: TLabel;
    layButtons: TLayout;
    btnRun: TButton;
    btnConnect: TButton;
    mmoPost: TMemo;
    layResult: TLayout;
    lblBarsCaption: TLabel;
    lblToxic: TLabel;
    imgToxic: TImage;
    lblHarass: TLabel;
    imgHarass: TImage;
    lblSeverity: TLabel;
    imgSeverity: TImage;
    lblSummary: TLabel;
    layFooter: TLayout;
    mmoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FStartTick: Cardinal;
    FRunDoneTick: Cardinal;
    { Slow half of the work: the attach probe and the predict behind
      the button. The window keeps painting while they run. }
    FRunner: TLayaRunner;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadPostText;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure ModerationWork;
    procedure ModerationDone;
    procedure RunModeration;
    procedure RenderAnswers(const R: TLayaResult);
    procedure ShowRaster(AImage: TImage; R: TMRaster);
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  end;

var
  LayaModerationForm: TLayaModerationForm;

implementation

{$R *.fmx}

const
  SELFTEST_RUN_DELAY = 1500;
  SELFTEST_SETTLE = 1500;
  ATTACH_GIVE_UP_MS = 3000;   // selftest only: stop waiting for a dead service

procedure TLayaModerationForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FShotStage := 0;
  FStartTick := GetTimeTick;

  FLog := TLayaRunLog.Create(ExtractFilePath(ParamStr(0)) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe      : ' + ParamStr(0));
  FLog.Write_('selftest : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  内容审核';
  lblService.Text := '服务：尚未检查';
  lblSummary.Text := '尚未调用 laya。';
  mmoLog.Lines.Clear;

  LoadPostText;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(ParamStr(0)) + FBaseName + '_service.json');
  FLog.Write_('endpoint : ' + FConfig.Endpoint);
  FLog.Write_('config py: ' + FConfig.Python + '  (only logged, never launched)');

  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

procedure TLayaModerationForm.LoadPostText;
var
  fn, seed: string;
begin
  fn := ExtractFilePath(ParamStr(0)) + FBaseName + '_input.txt';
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
end;

procedure TLayaModerationForm.SetStatus(const S: string);
begin
  lblService.Text := '服务：' + FConfig.Endpoint + '   ' + S;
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
      lblService.Text := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Text := '连接服务';
      Exit;
    end;

  FAttachTick := GetTimeTick;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(AttachWork, AttachDone);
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
      lblService.Text :=
        '服务：未连接 —— 请先启动 laya（在 laya 目录运行 laya.cmd 或 python laya.py），再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Text := '连接服务';
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s',
    [GetTimeTickDiff(FAttachTick, GetTimeTick), FAttachMsg.Text]));
  DumpManagerTrace;

  FServiceReady := True;
  btnRun.Enabled := True;
  btnConnect.Enabled := True;
  btnConnect.Text := '重新连接';
  lblService.Text := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以开始判定   app=' + FClient.ServiceApp);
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
  FRunner.Start(ModerationWork, ModerationDone);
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
      FRunDoneTick := GetTimeTick;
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

  RenderAnswers(FRes);
  SetStatus('完成，模型=' + FRes.Model.Text);
end;
procedure TLayaModerationForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      // No bye: an emptied caller table starts the service's 5 s idle
      // shutdown; the old entry ages out after CALLER_TTL_S.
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

procedure TLayaModerationForm.ShowRaster(AImage: TImage; R: TMRaster);
var
  bmp: TBitmap;
begin
  if R = nil then
    Exit;
  bmp := LayaRasterToFmxBitmap(R);
  try
    AImage.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaModerationForm.RenderAnswers(const R: TLayaResult);
var
  a: TLayaAnswer;
  mr: TMRaster;
  th: TLayaDrawTheme;
  txt: string;
  i: Integer;
begin
  th := LayaDrawTheme;

  a := R.Answer('toxic');
  mr := LayaDrawMeter(a.Noul, 0.5, Round(imgToxic.Width), Round(imgToxic.Height), th);
  try
    ShowRaster(imgToxic, mr);
  finally
    mr.Free;
  end;
  lblToxic.Text := Format('有毒内容   %s   （超过 0.500 变红）', [LayaNum(a.Noul)]);

  a := R.Answer('harassment');
  mr := LayaDrawMeter(a.Noul, 0.5, Round(imgHarass.Width), Round(imgHarass.Height), th);
  try
    ShowRaster(imgHarass, mr);
  finally
    mr.Free;
  end;
  lblHarass.Text := Format('骚扰 %s / 威胁 %s / 垃圾信息 %s   （下方条为骚扰）',
    [LayaNum(a.Noul), LayaNum(R.Answer('threat').Noul), LayaNum(R.Answer('spam').Noul)]);

  a := R.Answer('severity');
  mr := LayaDrawScoreScale(a.Score, 3, Round(imgSeverity.Width), Round(imgSeverity.Height), th);
  try
    ShowRaster(imgSeverity, mr);
  finally
    mr.Free;
  end;
  lblSeverity.Text := Format('严重程度   %s / 3   （0 无违规 … 3 严重）', [LayaNum(a.Score, 0)]);

  lblBarsCaption.Text := '判定结果 —— 审核预设：4 个判定 + 1 个评分';

  // The window speaks Chinese; the raw per-answer lines stay in the run log.
  txt :=
    Format('有毒=%s   骚扰=%s   威胁=%s   垃圾信息=%s',
      [LayaNum(R.Answer('toxic').Noul), LayaNum(R.Answer('harassment').Noul),
       LayaNum(R.Answer('threat').Noul), LayaNum(R.Answer('spam').Noul)]) + sLineBreak +
    Format('严重程度=%s / 3   （0 无违规 … 3 严重）',
      [LayaNum(R.Answer('severity').Score, 0)]) + sLineBreak +
    Format('模型=%s   输入/状态 token=%d/%d   截断=%s',
      [R.Model.Text, R.InputTokens, R.StateTokens, BoolToStr(R.Truncated, True)]);
  lblSummary.Text := txt;

  for i := 0 to Length(R.Answers) - 1 do
    FLog.Write_('  answer: ' + LayaAnswerLine(R.Answers[i]));
end;

procedure TLayaModerationForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(ParamStr(0)) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot: ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot: FAILED');
end;

procedure TLayaModerationForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  elapsed := GetTimeTickDiff(FStartTick, GetTimeTick);
  if not FAttachTried and (elapsed >= 250) then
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
      Close;
      Exit;
    end;

  if (FShotStage = 2) and (GetTimeTickDiff(FRunDoneTick, GetTimeTick) >= SELFTEST_SETTLE) then
    begin
      FShotStage := 3;
      LogLine('selftest: closing');
      Close;
    end;
end;

procedure TLayaModerationForm.FormClose(Sender: TObject; var Action: TCloseAction);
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
      // (that starts its 5 s idle shutdown under the next window).
      LogLine('leaving without bye (service keeps its idle grace)');
      FClient.Disconnect;
      LogLine('mesh disconnected');
    end;
  // The service belongs to the operator: no StopService here.
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Application.Terminate;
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
