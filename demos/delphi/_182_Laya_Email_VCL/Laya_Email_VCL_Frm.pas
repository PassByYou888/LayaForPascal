unit Laya_Email_VCL_Frm;
// ============================================================================
//  Inbound email triage window (Chinese UI).
//
//  Working model, same for every demo in this family:
//
//      the user starts laya first   laya.cmd  or  python laya.py
//      start-up                     load <exe>_service.json, ATTACH to the
//                                   running service (never launch python)
//      run                          wrap the email body in a state object, ask
//                                   laya, render the answer
//      close                        say bye, write the run log, save a screenshot
//
//  The demo never spawns a process: a copied demo folder has no idea where
//  python lives, and CreateProcess 267 was the result. Attach only asks whether
//  something already answers on the endpoint.
//
//  laya is asked with the built-in "email" preset: category (choice), is_spam,
//  is_phishing, urgency (score), needs_reply.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Vcl.Imaging.pngimage,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

type
  TLayaEmailForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblService: TLabel;
    pnlTicket: TPanel;
    lblTicketHint: TLabel;
    mmoTicket: TMemo;
    btnRun: TButton;
    btnConnect: TButton;
    lblRunHint: TLabel;
    pnlResult: TPanel;
    lblBarsCaption: TLabel;
    imgBars: TImage;
    lblMetersCaption: TLabel;
    lblSpam: TLabel;
    imgSpam: TImage;
    lblPhishing: TLabel;
    imgPhishing: TImage;
    lblUrgency: TLabel;
    imgUrgency: TImage;
    lblReply: TLabel;
    imgReply: TImage;
    lblSummary: TLabel;
    pnlFooter: TPanel;
    mmoLog: TMemo;
    sbMain: TStatusBar;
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
    FBaseName: string;          // exe name without extension, used for all files
    FTimer: TTimer;             // start-up and self-test driver
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAutoRan: Boolean;          // the first analysis runs itself; an empty board reads as "broken"
    FAttachTried: Boolean;
    FShotTick: Integer;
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
    procedure LoadEmailText;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure EmailWork;
    procedure EmailDone;
    procedure RunEmail;
    procedure RenderAnswers(const R: TLayaResult);
    procedure ShowRaster(AImage: TImage; R: TMRaster);
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaEmailForm: TLayaEmailForm;

implementation

{$R *.dfm}

{ laya only fills Route on some checkpoints; an empty one must not turn into a
  dangling "route=" in a caption. }
function RouteSuffix(const A: TLayaAnswer): string;
begin
  if A.Route = '' then
    Result := ''
  else
    Result := '  路由=' + A.Route.Text;
end;

const
  SELFTEST_RUN_DELAY = 2200;   // ms after form show before the automatic run
  SELFTEST_SETTLE = 1500;      // ms the finished result stays on screen
  ATTACH_GIVE_UP_MS = 3000;    // selftest only: stop waiting for a dead service

{ The email preset answers with ASCII option keys; the captions speak Chinese.
  The bar image keeps the schema keys, which is what the run log matches. }
function CategoryCN(const S: string): string;
begin
  if SameText(S, 'billing') then
    Result := '账单发票'
  else if SameText(S, 'technical') then
    Result := '技术故障'
  else if SameText(S, 'sales') then
    Result := '商务销售'
  else if SameText(S, 'security') then
    Result := '安全诈骗'
  else if SameText(S, 'hr') then
    Result := '人事薪资'
  else if SameText(S, 'other') then
    Result := '其他'
  else
    Result := S;
end;

procedure TLayaEmailForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  邮件智能分诊';
  lblService.Caption := '服务：尚未检查';
  lblSummary.Caption := '尚未调用 laya。';
  mmoLog.Lines.Clear;

  LoadEmailText;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_('config py  : ' + FConfig.Python + '  (only logged, never launched)');
  FLog.Write_('laya root  : ' + FConfig.Root + '  (only used for pid/log)');

  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  FStartTick := GetTickCount;
  FShotTick := 0;
  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

procedure TLayaEmailForm.LoadEmailText;
var
  fn: string;
  sl: TStringList;
  seed: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_input.txt';
  if FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.LoadFromFile(fn);
        mmoTicket.Lines.Assign(sl);
      finally
        sl.Free;
      end;
      FLog.Write_('email text : loaded from ' + ExtractFileName(fn));
      Exit;
    end;

  // First run on a fresh copy of the folder: write a Chinese sample so the
  // window is never empty and the expected input shape is obvious.
  seed :=
    '主题：发票与付款方式咨询' + sLineBreak +
    '您好，我们上个月收到的发票金额对不上，订单号 88213，' +
    '想确认是否可以换成电子发票，另外付款方式能否改为对公转账。' + sLineBreak +
    '麻烦尽快回复，谢谢。';
  mmoTicket.Text := seed;
  sl := TStringList.Create;
  try
    sl.Text := seed;
    sl.SaveToFile(fn);
  finally
    sl.Free;
  end;
  FLog.Write_('email text : sample written to ' + ExtractFileName(fn));
end;

procedure TLayaEmailForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Keep the newest line visible without stealing focus.
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaEmailForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaEmailForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');

  // Prepare the mesh here: LingoFuse starts its network on the calling thread
  // and, with the ReadyOk wait off, this returns in milliseconds. Whether the
  // service answers is a round trip, so that half runs on the worker.
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      SetStatus('连接失败');
      lblService.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaEmailForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaEmailForm.AttachDone;
begin
  TLayaBusy.Hide(Self);

  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      DumpManagerTrace;
      SetStatus('未连接');
      lblService.Caption :=
        '服务：未连接 —— 请先启动 laya（在 laya 目录运行 laya.cmd 或 python laya.py），再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  DumpManagerTrace;

  FServiceReady := True;
  btnRun.Enabled := True;
  btnConnect.Enabled := True;
  btnConnect.Caption := '重新连接';
  // the form says "start laya first" until it is actually connected; once the
  // attach is done that instruction is wrong, so replace it
  lblRunHint.Caption := '服务已就绪；点【开始分诊】，调用明细见下方日志。';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以开始分诊');
  if not FAutoRan then
    begin
      FAutoRan := True;
      btnRunClick(nil);
    end;
end;
procedure TLayaEmailForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      // Both windows are server side: Disconnect drops this client, and the
      // old caller entry is pruned after CALLER_TTL_S. A bye here would empty
      // the caller table and start the service's 5 s idle shutdown.
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

procedure TLayaEmailForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunEmail;
end;

procedure TLayaEmailForm.RunEmail;
begin
  if Trim(mmoTicket.Text) = '' then
    begin
      SetStatus('邮件正文为空');
      Exit;
    end;
  if FRunner.Busy then
    Exit;

  FQuestions := LayaQuestionsEmail;
  FState := LayaStateField('body', TPascalString(mmoTicket.Text));
  SetStatus('正在询问 laya…（首条可能稍慢）');
  TLayaBusy.Show(Self, '正在计算…', 'laya 正在判定邮件类型，请稍候');
  FRunner.Start(EmailWork, EmailDone);
end;

procedure TLayaEmailForm.EmailWork;
begin
  FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
end;

procedure TLayaEmailForm.EmailDone;
begin
  TLayaBusy.Hide(Self);
  if FSelfTest then
    begin
      FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;

  if FRunner.LastError <> '' then
    begin
      LogLine('predict raised: ' + FRunner.LastError);
      SetStatus('判定异常：' + FRunner.LastError);
    end
  else
    begin
      LogLine(Format('predict returned in %d ms: %s',
        [FRunner.LastElapsedMS, LayaResultLine(FRes)]));
      if not FRes.Ok then
        SetStatus('判定失败：' + FRes.ErrorMessage.Text)
      else
        begin
          FLog.Write_(LayaAnswerBlock(FRes.Answer('category')));
          RenderAnswers(FRes);
          SetStatus(Format('完成，用时 %d ms，模型=%s',
            [Round(FRes.ElapsedMS), FRes.Model.Text]));
        end;
    end;

  FreeAndNil(FState);
  FreeAndNil(FQuestions);
end;





{ Attach only: the service is started by the operator, never by this window. }

procedure TLayaEmailForm.ShowRaster(AImage: TImage; R: TMRaster);
var
  bmp: TBitmap;
begin
  if R = nil then
    Exit;
  bmp := LayaRasterToBitmap(R);
  try
    AImage.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaEmailForm.RenderAnswers(const R: TLayaResult);
var
  a: TLayaAnswer;
  mr: TMRaster;
  th: TLayaDrawTheme;
  lines: string;
  i: Integer;
begin
  th := LayaDrawTheme;

  a := R.Answer('category');
  mr := LayaDrawProbBars(a.Probabilities, imgBars.Width, imgBars.Height, th);
  try
    ShowRaster(imgBars, mr);
  finally
    mr.Free;
  end;
  lblBarsCaption.Caption := Format('归属部门   %s   p=%s  置信度=%s%s',
    [CategoryCN(a.Choice.Text), LayaNum(a.TopProbability), LayaNum(a.Confidence), RouteSuffix(a)]);

  a := R.Answer('is_spam');
  mr := LayaDrawMeter(a.Noul, 0.5, imgSpam.Width, imgSpam.Height, th);
  try
    ShowRaster(imgSpam, mr);
  finally
    mr.Free;
  end;
  lblSpam.Caption := Format('垃圾 / 营销邮件   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  a := R.Answer('is_phishing');
  mr := LayaDrawMeter(a.Noul, 0.5, imgPhishing.Width, imgPhishing.Height, th);
  try
    ShowRaster(imgPhishing, mr);
  finally
    mr.Free;
  end;
  lblPhishing.Caption := Format('钓鱼 / 诈骗   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  a := R.Answer('urgency');
  mr := LayaDrawScoreScale(a.Score, 2, imgUrgency.Width, imgUrgency.Height, th);
  try
    ShowRaster(imgUrgency, mr);
  finally
    mr.Free;
  end;
  lblUrgency.Caption := Format('紧急度   %s / 2   （0 无压力 … 2 硬截止）',
    [LayaNum(a.Score, 0)]);

  a := R.Answer('needs_reply');
  mr := LayaDrawMeter(a.Noul, 0.5, imgReply.Width, imgReply.Height, th);
  try
    ShowRaster(imgReply, mr);
  finally
    mr.Free;
  end;
  lblReply.Caption := Format('需要回复   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  lines :=
    Format('归属=%s(%s)  p=%s  置信度=%s%s',
      [CategoryCN(R.Answer('category').Choice.Text), R.Answer('category').Choice.Text,
       LayaNum(R.Answer('category').TopProbability),
       LayaNum(R.Answer('category').Confidence), RouteSuffix(R.Answer('category'))]) + sLineBreak +
    Format('信号：垃圾=%s  钓鱼=%s  紧急=%s  需回复=%s',
      [LayaNum(R.Answer('is_spam').Noul), LayaNum(R.Answer('is_phishing').Noul),
       LayaNum(R.Answer('urgency').Score, 0), LayaNum(R.Answer('needs_reply').Noul)]) + sLineBreak +
    Format('模型=%s  输入/状态 token=%d/%d  截断=%s',
      [R.Model.Text, R.InputTokens, R.StateTokens, BoolToStr(R.Truncated, True)]);
  lblSummary.Caption := lines;

  for i := 0 to Length(R.Answers) - 1 do
    FLog.Write_('  answer: ' + LayaAnswerLine(R.Answers[i]));
end;

procedure TLayaEmailForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaEmailForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaEmailForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  elapsed := GetTickCount - FStartTick;

  // One automatic attach on the first tick keeps the window paintable first.
  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  // Self-test choreography: run once after attach, hold the result for a
  // moment so the screenshot is meaningful, then close.
  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: running email triage');
      RunEmail;
      Exit;
    end;

  if (not FServiceReady) and FAttachTried and (not FRunner.Busy) and (FShotTick = 0) and
     (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotTick := 3;
      LogLine('selftest: service not running, nothing to ask, closing');
      Close;
      Exit;
    end;

  if (FShotTick = 2) and (GetTickCount - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: closing');
      Close;
    end;
end;

procedure TLayaEmailForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  SaveScreenshot;
  if (FClient <> nil) and (FClient.Connected or FAttachTried) then
    begin
      // No bye: with the service's default idle policy a bye that empties the
      // caller table starts a 5 s shutdown, so closing one window would kill
      // the service under the next one. The entry ages out after CALLER_TTL_S.
      LogLine('leaving without bye (service keeps its idle grace)');
      // Disconnect tears the LingoFuse mesh down - also when the attach failed,
      // because PrepareClient already started the asynchronous network. Leaving
      // the mesh prepared keeps the LF main thread alive and the process then
      // hangs after the window is gone.
      FClient.Disconnect;
      LogLine('mesh disconnected');
    end;
  // The service belongs to the operator: no StopService here.
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      // LingoFuse can leave an internal thread behind when the mesh never came
      // up (a failed attach), and a demo that "exited" but keeps a process in
      // the task list is exactly what the operator reads as "it did not close".
      // Everything worth flushing is already on disk at this point.
      Halt(0);
    end;
end;

procedure TLayaEmailForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    begin
      FTimer.Free;
      FTimer := nil;
    end;
  if FLog <> nil then
    FLog.Write_('destroy: timer released');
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
  if FLog <> nil then
    FLog.Write_('destroy: client released');
  if FManager <> nil then
    begin
      FManager.Free;
      FManager := nil;
    end;
  if FLog <> nil then
    begin
      FLog.Write_('destroy: manager released');
      FLog.Free;
      FLog := nil;
    end;
end;

end.
