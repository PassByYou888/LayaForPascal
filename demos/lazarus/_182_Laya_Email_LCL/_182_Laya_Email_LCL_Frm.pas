unit _182_Laya_Email_LCL_Frm;
// ============================================================================
//  _182_Laya_Email_LCL - inbound email triage.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_182_Laya_Email_VCL (VCL).
//
//  Same working model as every demo in this family:
//
//      the operator starts laya first        laya.cmd  or  python laya.py
//      start-up                             load <exe>_service.json, ATTACH
//                                           to the running service
//      run                                  wrap the email body in a state, ask
//                                           laya, render the answers
//      close                                no bye, write the log, screenshot
//
//  The demo never spawns a process: a copied folder has no idea where python
//  lives, and CreateProcess 267 was the result of trying. Attach only asks
//  whether something already answers on the endpoint.
//
//  Questions come from the built-in "email" preset, so this demo is also the
//  check that the preset still matches the checkpoint:
//      category (choice)   is_spam (noul)   is_phishing (noul)
//      urgency (score 0..2)                 needs_reply (noul)
//
//  The preset answers with ASCII keys (billing / technical / ...); the window
//  shows Chinese captions and keeps the raw key in the summary line, because
//  that is the string the run log and the service actually use.
//
//  Files, all next to the exe (copy the folder anywhere, it runs):
//      <exe>_input.txt   the email body, written as a sample on first start
//      <exe>_run.log     everything the window shows
//      <exe>_service.json / _screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, triage once, audit, close.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager, Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TLayaEmailForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblService: TLabel;
    sbMain: TStatusBar;
    pnlFooter: TPanel;
    mmoLog: TMemo;
    pnlTicket: TPanel;
    lblTicketHint: TLabel;
    lblRunHint: TLabel;
    mmoTicket: TMemo;
    btnRun: TButton;
    btnConnect: TButton;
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
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure PictureResize(Sender: TObject);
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
    FAutoPending: Boolean;      // auto run requested, waiting for the runner to be free
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    { Slow half of the work: the attach probe and the predict behind the button.
      The window keeps painting while they run. }
    FRunner: TLayaRunner;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FHasResult: Boolean;        // FRes holds a finished card, safe to repaint
    FBarW, FSpamW, FPhishW, FUrgW, FReplyW: Integer;  // widths the card was drawn at
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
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
    procedure RepaintCard;
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaEmailForm: TLayaEmailForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;   // ms after form show before the automatic run
  SELFTEST_SETTLE = 1500;      // ms the finished result stays on screen
  ATTACH_GIVE_UP_MS = 3000;    // selftest only: stop waiting for a dead service
  AUDIT_MIN_WIDTH = 980;

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

{ laya only fills Route on some checkpoints; an empty one must not turn into a
  dangling "route=" in a caption. }
function RouteSuffix(const A: TLayaAnswer): string;
begin
  if A.Route = '' then
    Result := ''
  else
    Result := '  路由=' + A.Route.Text;
end;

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
  FAutoRan := False;
  FAutoPending := False;
  FHasResult := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  邮件智能分诊';
  lblService.Caption := '服务：尚未检查';
  lblSummary.Caption := '尚未调用 laya';
  mmoLog.Lines.Clear;

  LoadEmailText;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_('config py  : ' + FConfig.Python + '  (only logged, never launched)');
  FLog.Write_('laya root  : ' + FConfig.Root + '  (only used for pid/log)');

  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  FStartTick := TickMs;
  FShotTick := 0;
  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

{ The email body lives next to the exe so a reader can edit it and press the
  button again; a fresh copy of the folder gets a Chinese sample instead of an
  empty box. }
procedure TLayaEmailForm.LoadEmailText;
var
  fn: string;
  sl: TStringList;
  seed: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_input.txt';
  if FileExists(fn) then
    begin
      mmoTicket.Text := LayaReadTextFile(fn);
      FLog.Write_('email text : loaded from ' + ExtractFileName(fn));
      Exit;
    end;

  seed :=
    '主题：发票与付款方式咨询' + LineEnding +
    '您好，我们上个月收到的发票金额对不上，订单号 88213，' +
    '想确认是否可以换成电子发票，另外付款方式能否改为对公转账。' + LineEnding +
    '麻烦尽快回复，谢谢。';
  mmoTicket.Text := seed;
  sl := TStringList.Create;
  try
    sl.Text := seed;
    LayaWriteUtf8File(fn, sl.Text);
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
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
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

  FAttachTick := TickMs;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(@AttachWork, @AttachDone);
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
      lblService.Caption := '服务：未连接 —— 请先启动 laya，再点【连接服务】';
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
  // the form says "start laya first" until it is actually connected; once the
  // attach is done that instruction is wrong, so replace it
  lblRunHint.Caption := '服务已就绪；点【开始分诊】，调用明细见下方日志。';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以开始分诊');

  // The first analysis runs itself: an empty board on a working service reads
  // as "broken". Deferred to the timer, because this callback may still run
  // inside the runner that just finished.
  if not FAutoRan then
    begin
      FAutoRan := True;
      FAutoPending := True;
    end;
end;

procedure TLayaEmailForm.btnConnectClick(Sender: TObject);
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
    begin
      FAutoPending := True;
      Exit;
    end;

  FQuestions := LayaQuestionsEmail;
  FState := LayaStateField('body', TPascalString(mmoTicket.Text));
  SetStatus('正在询问 laya…（首条可能稍慢）');
  TLayaBusy.Show(Self, '正在计算…', 'laya 正在判定邮件类型，请稍候');
  FRunner.Start(@EmailWork, @EmailDone);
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
      FRunDoneTick := TickMs;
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
          FHasResult := True;
          // Every answer goes into the log, not just the category: the numbers
          // are the only way to check the meter widths afterwards.
          FLog.Write_(LayaAnswerBlock(FRes.Answer('category')));
          FLog.Write_(LayaAnswerLine(FRes.Answer('is_spam')));
          FLog.Write_(LayaAnswerLine(FRes.Answer('is_phishing')));
          FLog.Write_(LayaAnswerLine(FRes.Answer('urgency')));
          FLog.Write_(LayaAnswerLine(FRes.Answer('needs_reply')));
          RenderAnswers(FRes);
          SetStatus(Format('完成，用时 %d ms，模型=%s',
            [Round(FRes.ElapsedMS), FRes.Model.Text]));
        end;
    end;

  FreeAndNil(FState);
  FreeAndNil(FQuestions);
end;

{ One raster per answer. Laya.Draw paints into a TMRaster, the bridge turns it
  into an LCL bitmap, so the same drawing code serves both toolkits. }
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
  if imgBars.Width > 40 then
    begin
      mr := LayaDrawProbBars(a.Probabilities, imgBars.Width, imgBars.Height, th);
      try
        LayaShowRaster(imgBars, mr);
      finally
        mr.Free;
      end;
    end;
  lblBarsCaption.Caption := Format('归属部门   %s   p=%s  置信度=%s%s',
    [CategoryCN(a.Choice.Text), LayaNum(a.TopProbability), LayaNum(a.Confidence),
     RouteSuffix(a)]);

  a := R.Answer('is_spam');
  mr := LayaDrawMeter(a.Noul, 0.5, imgSpam.Width, imgSpam.Height, th);
  try
    LayaShowRaster(imgSpam, mr);
  finally
    mr.Free;
  end;
  lblSpam.Caption := Format('垃圾 / 营销邮件   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  a := R.Answer('is_phishing');
  mr := LayaDrawMeter(a.Noul, 0.5, imgPhishing.Width, imgPhishing.Height, th);
  try
    LayaShowRaster(imgPhishing, mr);
  finally
    mr.Free;
  end;
  lblPhishing.Caption := Format('钓鱼 / 诈骗   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  a := R.Answer('urgency');
  mr := LayaDrawScoreScale(a.Score, 2, imgUrgency.Width, imgUrgency.Height, th);
  try
    LayaShowRaster(imgUrgency, mr);
  finally
    mr.Free;
  end;
  lblUrgency.Caption := Format('紧急度   %s / 2   （0 无压力 … 2 硬截止）',
    [LayaNum(a.Score, 1)]);

  a := R.Answer('needs_reply');
  mr := LayaDrawMeter(a.Noul, 0.5, imgReply.Width, imgReply.Height, th);
  try
    LayaShowRaster(imgReply, mr);
  finally
    mr.Free;
  end;
  lblReply.Caption := Format('需要回复   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  lines :=
    Format('归属=%s(%s)  p=%s  置信度=%s%s',
      [CategoryCN(R.Answer('category').Choice.Text), R.Answer('category').Choice.Text,
       LayaNum(R.Answer('category').TopProbability),
       LayaNum(R.Answer('category').Confidence), RouteSuffix(R.Answer('category'))]) +
    LineEnding +
    Format('信号：垃圾=%s  钓鱼=%s  紧急=%s  需回复=%s',
      [LayaNum(R.Answer('is_spam').Noul), LayaNum(R.Answer('is_phishing').Noul),
       LayaNum(R.Answer('urgency').Score, 1), LayaNum(R.Answer('needs_reply').Noul)]) +
    LineEnding +
    Format('模型=%s  输入/状态 token=%d/%d  截断=%s',
      [R.Model.Text, R.InputTokens, R.StateTokens, BoolToStr(R.Truncated, True)]);
  lblSummary.Caption := lines;

  // No logging here: this also runs from the resize handlers.
  FBarW := imgBars.Width;
  FSpamW := imgSpam.Width;
  FPhishW := imgPhishing.Width;
  FUrgW := imgUrgency.Width;
  FReplyW := imgReply.Width;
end;

{ Repaint when a picture control changes width. The handlers live on the
  images because LCL fires TForm.OnResize before anchored children are sized. }
procedure TLayaEmailForm.RepaintCard;
begin
  if not FHasResult then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FBarW = imgBars.Width) and (FSpamW = imgSpam.Width) and
     (FPhishW = imgPhishing.Width) and (FUrgW = imgUrgency.Width) and
     (FReplyW = imgReply.Width) then
    Exit;
  RenderAnswers(FRes);
end;

procedure TLayaEmailForm.PictureResize(Sender: TObject);
begin
  RepaintCard;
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
  elapsed: QWord;
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  elapsed := TickMs - FStartTick;

  // One automatic attach on the first tick keeps the window paintable first.
  if (not FAttachTried) and (elapsed >= 250) then
    begin
      FAttachTried := True;
      AttachService;
      Exit;
    end;

  // The auto run waits here until the attach callback has let the runner go.
  if FAutoPending and FServiceReady and (not FRunner.Busy) then
    begin
      FAutoPending := False;
      RunEmail;
      Exit;
    end;

  if not FSelfTest then
    Exit;

  // Self-test choreography: run once after attach, hold the result for a
  // moment so the screenshot is meaningful, then audit and close.
  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) and
     (not FRunner.Busy) then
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
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
      Exit;
    end;

  if (FShotTick = 2) and (TickMs - FRunDoneTick >= SELFTEST_SETTLE) and
     (not FRunner.Busy) then
    begin
      FShotTick := 3;
      LogLine('selftest: audit, capture, close');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
    end;
end;

procedure TLayaEmailForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
      // No bye: with the service's idle policy a bye that empties the caller
      // table starts a shutdown, so closing one window would kill the service
      // under the next one. The entry ages out after CALLER_TTL_S.
      LogLine('leaving without bye (service keeps its idle grace)');
      // Disconnect also when the attach failed: PrepareClient already started
      // the asynchronous network, and a prepared mesh keeps the LF main thread
      // alive so the process hangs after the window is gone.
      FClient.Disconnect;
      LogLine('mesh disconnected');
    end;
  // The service belongs to the operator: no StopService here.
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      // Everything worth flushing is already on disk; the explicit halt keeps a
      // stray LingoFuse thread from holding the process after the window closes.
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
      FLog.Write_('destroy: timer, client and manager released');
      FLog.Free;
      FLog := nil;
    end;
end;

end.
