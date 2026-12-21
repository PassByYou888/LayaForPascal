unit _176_Laya_Triage_LCL_Frm;
// ============================================================================
//  _176_Laya_Triage_LCL - support ticket triage, Lazarus / LCL edition of
//  S:\LayaPascal_Demo\_176_Laya_Triage_VCL.
//
//  Working model, unchanged from the Delphi demo (and from every demo in this
//  family):
//
//      the user starts laya first   laya.cmd  or  python laya.py
//      start-up                     load <exe>_service.json, ATTACH to the
//                                   running service (never launch python)
//      run                          wrap the memo text in a state object, ask
//                                   laya, render the answer
//      close                        write the run log, save a screenshot
//
//  The demo never spawns a process: a copied demo folder has no idea where the
//  python interpreter lives, and CreateProcess error 267 was the result of
//  pretending it did. Attach only asks whether something already answers on
//  the endpoint.
//
//  laya is asked with the built-in "triage" preset: intent (choice),
//  is_urgent (noul), frustration (score), refund_requested (noul),
//  churn_risk (noul).
//
//  What changed for Lazarus, and why
//  ---------------------------------
//  * the form is .lfm + .pas, every widget streamed from the resource, no
//    control created in code;
//  * rasters reach the TImage through Common\Laya.Lcl.Bridge (LCL has no
//    Vcl.Imaging.pngimage, and its own PNG writer lives in Graphics);
//  * the screenshot is taken with TCustomForm.GetFormImage instead of BitBlt
//    on a window DC, because LCL paints through its own double buffer and a DC
//    blit can catch a half-painted window;
//  * GetTickCount became GetTickCount64 (FPC's SysUtils has no 32-bit variant
//    on all targets), so the tick variables are QWord;
//  * the log memo scrolls with SelStart: EM_LINESCROLL is a Windows message
//    constant that LCL does not publish.
//
//  Files, always next to the exe:
//      _176_Laya_Triage_LCL_service.json  endpoint for this machine (editable)
//      _176_Laya_Triage_LCL_input.txt     ticket text used on start-up
//      _176_Laya_Triage_LCL_run.log       every step, one line per event
//      _176_Laya_Triage_LCL_screen.png    written on close
//
//  Command line:
//      -selftest     attach, run once, hold the result, screenshot, close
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
  TLayaTriageForm = class(TForm)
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
    lblUrgency: TLabel;
    imgUrgency: TImage;
    lblFrustration: TLabel;
    imgFrustration: TImage;
    lblChurn: TLabel;
    imgChurn: TImage;
    lblSummary: TLabel;
    pnlFooter: TPanel;
    mmoLog: TMemo;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
    FStartTick: QWord;
    FRunDoneTick: QWord;
    { Everything slow runs through this runner: attach on start-up and the
      predict behind the button. The window stays alive while they work. }
    FRunner: TLayaRunner;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadTicketText;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunTriage;
    procedure TriageWork;
    procedure TriageDone;
    procedure RenderAnswers(const R: TLayaResult);
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaTriageForm: TLayaTriageForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;   // ms after form show before the automatic run
  SELFTEST_SETTLE = 1500;      // ms the finished result stays on screen
  ATTACH_GIVE_UP_MS = 3000;    // selftest only: stop waiting for a dead service

{ laya only fills Route on some checkpoints; an empty one must not turn into a
  dangling "route=" in a caption. }
function RouteSuffix(const A: TLayaAnswer): string;
begin
  if A.Route = '' then
    Result := ''
  else
    Result := '  路由=' + A.Route.Text;
end;

{ The triage preset answers with ASCII option keys; the captions speak Chinese.
  The bar image keeps the schema keys, which is what the run log matches. }
function IntentCN(const S: string): string;
begin
  if SameText(S, 'refund') then
    Result := '退款申请'
  else if SameText(S, 'billing_question') then
    Result := '账单咨询'
  else if SameText(S, 'cancellation') then
    Result := '取消威胁'
  else if SameText(S, 'technical_help') then
    Result := '技术支持'
  else if SameText(S, 'information') then
    Result := '信息咨询'
  else if SameText(S, 'other') then
    Result := '其他'
  else
    Result := S;
end;

function TickMs: QWord;
begin
  // FPC's SysUtils exposes the 64-bit counter on every target; the 32-bit
  // GetTickCount would wrap after 49 days and its name differs per platform.
  Result := GetTickCount64;
end;

procedure TLayaTriageForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  工单智能分诊';
  lblService.Caption := '服务：尚未检查';
  lblSummary.Caption := '尚未调用 laya。';
  mmoLog.Lines.Clear;

  LoadTicketText;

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

procedure TLayaTriageForm.LoadTicketText;
var
  fn, seed: string;
  sl: TStringList;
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
      FLog.Write_('ticket text : loaded from ' + ExtractFileName(fn));
      Exit;
    end;

  // First run on a fresh copy of the folder: write a Chinese sample so the
  // window is never empty and the expected input shape is obvious.
  seed :=
    '主题：重复扣费，九天无人回复' + sLineBreak +
    '三月被扣了两次（发票 4417）。我九天前就提了工单，至今没有人回复。' + sLineBreak +
    '今天之内把重复的那笔退回来，否则我们就取消团队套餐，换别家。';
  mmoTicket.Text := seed;
  sl := TStringList.Create;
  try
    sl.Text := seed;
    sl.SaveToFile(fn);
  finally
    sl.Free;
  end;
  FLog.Write_('ticket text : sample written to ' + ExtractFileName(fn));
end;

procedure TLayaTriageForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Keep the newest line visible without stealing focus. Assigning SelStart
  // moves the caret, which scrolls the memo; it does not activate the control.
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaTriageForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window.

  Two steps on purpose. The mesh is prepared here, on the window thread,
  because that is the thread LingoFuse starts its network on; with the
  ReadyOk wait off (Laya.Client) that call costs milliseconds. The probe that
  actually asks the service whether it answers runs on the worker, so a
  service that is not up costs a few seconds of waiting with a responsive
  window instead of a frozen one. }
procedure TLayaTriageForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');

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

procedure TLayaTriageForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaTriageForm.AttachDone;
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
  if not FAutoRan then
    begin
      FAutoRan := True;
      btnRunClick(nil);
    end;
end;

procedure TLayaTriageForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      // Both windows are server side: Disconnect drops this client, and the
      // old caller entry is pruned after CALLER_TTL_S. A bye here would empty
      // the caller table and, with an idle-exit service, start its shutdown.
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

procedure TLayaTriageForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunTriage;
end;

procedure TLayaTriageForm.RunTriage;
begin
  if Trim(mmoTicket.Text) = '' then
    begin
      SetStatus('工单内容为空');
      Exit;
    end;
  if FRunner.Busy then
    Exit;

  // Gathering the request is cheap and touches the memo, so it stays here;
  // the round trip is the slow half and moves to the worker.
  FQuestions := LayaQuestionsTriage;
  FState := LayaStateField('message', TPascalString(mmoTicket.Text));
  SetStatus('正在询问 laya…（首条可能稍慢）');
  TLayaBusy.Show(Self, '正在计算…', 'laya 正在判定工单归属，请稍候');
  FRunner.Start(@TriageWork, @TriageDone);
end;

procedure TLayaTriageForm.TriageWork;
begin
  FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
end;

procedure TLayaTriageForm.TriageDone;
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
          FLog.Write_(LayaAnswerBlock(FRes.Answer('intent')));
          RenderAnswers(FRes);
          SetStatus(Format('完成，用时 %d ms，模型=%s',
            [Round(FRes.ElapsedMS), FRes.Model.Text]));
        end;
    end;

  FreeAndNil(FState);
  FreeAndNil(FQuestions);
end;

procedure TLayaTriageForm.RenderAnswers(const R: TLayaResult);
var
  a: TLayaAnswer;
  mr: TMRaster;
  th: TLayaDrawTheme;
  lines: string;
  i: Integer;
begin
  th := LayaDrawTheme;

  a := R.Answer('intent');
  mr := LayaDrawProbBars(a.Probabilities, imgBars.Width, imgBars.Height, th);
  try
    LayaShowRaster(imgBars, mr);
  finally
    mr.Free;
  end;
  lblBarsCaption.Caption := Format('意图分布   %s   p=%s  置信度=%s%s',
    [IntentCN(a.Choice.Text), LayaNum(a.TopProbability), LayaNum(a.Confidence), RouteSuffix(a)]);

  a := R.Answer('is_urgent');
  mr := LayaDrawMeter(a.Noul, 0.5, imgUrgency.Width, imgUrgency.Height, th);
  try
    LayaShowRaster(imgUrgency, mr);
  finally
    mr.Free;
  end;
  lblUrgency.Caption := Format('是否紧急   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  a := R.Answer('frustration');
  mr := LayaDrawScoreScale(a.Score, 3, imgFrustration.Width, imgFrustration.Height, th);
  try
    LayaShowRaster(imgFrustration, mr);
  finally
    mr.Free;
  end;
  lblFrustration.Caption := Format('客户情绪   %s / 3   （0 平静 … 3 愤怒）',
    [LayaNum(a.Score, 0)]);

  a := R.Answer('churn_risk');
  mr := LayaDrawMeter(a.Noul, 0.5, imgChurn.Width, imgChurn.Height, th);
  try
    LayaShowRaster(imgChurn, mr);
  finally
    mr.Free;
  end;
  lblChurn.Caption := Format('流失风险   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  lines :=
    Format('意图=%s(%s)  p=%s  置信度=%s%s',
      [IntentCN(R.Answer('intent').Choice.Text), R.Answer('intent').Choice.Text,
       LayaNum(R.Answer('intent').TopProbability),
       LayaNum(R.Answer('intent').Confidence), RouteSuffix(R.Answer('intent'))]) + sLineBreak +
    Format('信号：紧急=%s  情绪=%s  退款=%s  流失=%s',
      [LayaNum(R.Answer('is_urgent').Noul), LayaNum(R.Answer('frustration').Score, 0),
       LayaNum(R.Answer('refund_requested').Noul), LayaNum(R.Answer('churn_risk').Noul)]) + sLineBreak +
    Format('模型=%s  输入/状态 token=%d/%d  截断=%s',
      [R.Model.Text, R.InputTokens, R.StateTokens, BoolToStr(R.Truncated, True)]);
  lblSummary.Caption := lines;

  for i := 0 to Length(R.Answers) - 1 do
    FLog.Write_('  answer: ' + LayaAnswerLine(R.Answers[i]));
end;

procedure TLayaTriageForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaTriageForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaTriageForm.TimerTick(Sender: TObject);
var
  elapsed: QWord;
begin
  // Releases the worker of a finished job. Cheap: one Finished check.
  FRunner.Tick;

  elapsed := TickMs - FStartTick;

  // One automatic attach on the first tick keeps the window paintable first.
  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  // Self-test choreography: run once after attach, hold the result for a
  // moment so the screenshot is meaningful, then close. The run is asynchronous,
  // so FShotTick = 2 is set by TriageDone, not here.
  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: running triage');
      RunTriage;
      Exit;
    end;

  if (not FServiceReady) and FAttachTried and (not FRunner.Busy) and
     (FShotTick = 0) and (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotTick := 3;
      LogLine('selftest: service not running, nothing to ask, closing');
      Close;
      Exit;
    end;

  if (FShotTick = 2) and (TickMs - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: closing');
      // Anchor check by pixels: two more widths, then the design size again.
      LayaAuditLayout(Self, FBaseName, 980);
      LogLine('selftest: layout audit written (' + FBaseName + '_wide.png / _narrow.png)');
      Close;
    end;
end;

procedure TLayaTriageForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  // A close during a running job: the worker owns the client, so let it land
  // first (pumping its Synchronize calls) and drop the cover, otherwise the
  // screenshot would show "正在计算" and the mesh would be torn down under a
  // call that is still in flight.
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
      // table can start a shutdown, so closing one window would kill the
      // service under the next one. The entry ages out after CALLER_TTL_S.
      LogLine('leaving without bye (service keeps its idle grace)');
      // Disconnect tears the LingoFuse mesh down - also when the attach failed,
      // because PrepareClient already started the asynchronous network.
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

procedure TLayaTriageForm.FormDestroy(Sender: TObject);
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
  if FLog <> nil then
    FLog.Write_('destroy: runner released');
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
