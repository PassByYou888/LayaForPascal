unit _183_Laya_Sentiment_LCL_Frm;
// ============================================================================
//  _183_Laya_Sentiment_LCL - sentiment and escalation desk.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_183_Laya_Sentiment_VCL (VCL).
//
//  Working model, the same as every demo in this family:
//
//      the operator starts laya first        laya.cmd  or  python laya.py
//      start-up                             load <exe>_service.json, ATTACH
//                                           to the running service
//      run                                  wrap the message in a state, ask
//                                           laya, render the answers
//      close                                no bye, write the log, screenshot
//
//  This window never spawns a process: a copied folder has no idea where
//  python lives. Attach only asks whether something already answers on the
//  endpoint.
//
//  Questions come from the built-in "sentiment" preset:
//      sentiment (score 0..3)   wants_human (noul)   churn_risk (noul)
//
//  Files, all next to the exe (copy the folder anywhere, it runs):
//      <exe>_input.txt   the customer message, written as a sample on first start
//      <exe>_run.log     everything the window shows
//      <exe>_service.json / _screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, judge once, audit, close.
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
  TLayaSentimentForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblService: TLabel;
    sbMain: TStatusBar;
    pnlFooter: TPanel;
    mmoLog: TMemo;
    pnlMessage: TPanel;
    lblMessageHint: TLabel;
    lblRunHint: TLabel;
    mmoMessage: TMemo;
    btnRun: TButton;
    btnConnect: TButton;
    pnlResult: TPanel;
    lblSentimentCaption: TLabel;
    imgSentiment: TImage;
    lblMetersCaption: TLabel;
    lblHuman: TLabel;
    imgHuman: TImage;
    lblChurn: TLabel;
    imgChurn: TImage;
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
    FScaleW, FHumanW, FChurnW: Integer;   // widths the card was drawn at
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadMessageText;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure SentimentWork;
    procedure SentimentDone;
    procedure RunSentiment;
    procedure RenderAnswers(const R: TLayaResult);
    procedure RepaintCard;
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaSentimentForm: TLayaSentimentForm;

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

{ The sentiment score legend maps 0..3 onto a Chinese reading; the scale image
  lights one of its four cells, so rounding here matches what the operator
  sees. }
function SentimentCN(const Score: Double): string;
var
  lvl: Integer;
begin
  lvl := Round(Score);
  case lvl of
    0: Result := '满意';
    1: Result := '中性';
    2: Result := '不满';
    3: Result := '愤怒';
  else
    Result := '中性';
  end;
end;

procedure TLayaSentimentForm.FormCreate(Sender: TObject);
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

  Caption := FBaseName + '  -  情感与升级判定';
  lblService.Caption := '服务：尚未检查';
  lblSummary.Caption := '尚未调用 laya。';
  mmoLog.Lines.Clear;

  LoadMessageText;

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

{ The message lives next to the exe so a reader can edit it and press the
  button again; a fresh copy of the folder gets a Chinese sample instead of an
  empty box. }
procedure TLayaSentimentForm.LoadMessageText;
var
  fn: string;
  sl: TStringList;
  seed: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_input.txt';
  if FileExists(fn) then
    begin
      mmoMessage.Text := LayaReadTextFile(fn);
      FLog.Write_('message text: loaded from ' + ExtractFileName(fn));
      Exit;
    end;

  seed :=
    '这个问题反馈了三次，至今没有人跟进。' + LineEnding +
    '如果今天还得不到答复，我就直接退款并换用别家产品，再也不会推荐给朋友。';
  mmoMessage.Text := seed;
  sl := TStringList.Create;
  try
    sl.Text := seed;
    LayaWriteUtf8File(fn, sl.Text);
  finally
    sl.Free;
  end;
  FLog.Write_('message text: sample written to ' + ExtractFileName(fn));
end;

procedure TLayaSentimentForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaSentimentForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaSentimentForm.AttachService;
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

procedure TLayaSentimentForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaSentimentForm.AttachDone;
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
  lblRunHint.Caption := '服务已就绪；点【开始判定】，调用明细见下方日志。';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以开始情感判定');

  // The first analysis runs itself: an empty board on a working service reads
  // as "broken". Deferred to the timer, because this callback may still run
  // inside the runner that just finished.
  if not FAutoRan then
    begin
      FAutoRan := True;
      FAutoPending := True;
    end;
end;

procedure TLayaSentimentForm.btnConnectClick(Sender: TObject);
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

procedure TLayaSentimentForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunSentiment;
end;

procedure TLayaSentimentForm.RunSentiment;
begin
  if Trim(mmoMessage.Text) = '' then
    begin
      SetStatus('消息内容为空');
      Exit;
    end;
  if FRunner.Busy then
    begin
      FAutoPending := True;
      Exit;
    end;

  FQuestions := LayaQuestionsSentiment;
  FState := LayaStateField('message', TPascalString(mmoMessage.Text));
  SetStatus('正在询问 laya…（首条可能稍慢）');
  TLayaBusy.Show(Self, '正在计算…', 'laya 正在判定情绪与升级，请稍候');
  FRunner.Start(@SentimentWork, @SentimentDone);
end;

procedure TLayaSentimentForm.SentimentWork;
begin
  FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
end;

procedure TLayaSentimentForm.SentimentDone;
var
  i: Integer;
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
          FLog.Write_(LayaAnswerBlock(FRes.Answer('sentiment')));
          for i := 0 to Length(FRes.Answers) - 1 do
            FLog.Write_('  answer: ' + LayaAnswerLine(FRes.Answers[i]));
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
procedure TLayaSentimentForm.RenderAnswers(const R: TLayaResult);
var
  a: TLayaAnswer;
  mr: TMRaster;
  th: TLayaDrawTheme;
  lines: string;
  i: Integer;
begin
  th := LayaDrawTheme;

  a := R.Answer('sentiment');
  mr := LayaDrawScoreScale(a.Score, 3, imgSentiment.Width, imgSentiment.Height, th);
  try
    LayaShowRaster(imgSentiment, mr);
  finally
    mr.Free;
  end;
  lblSentimentCaption.Caption := Format('情绪倾向   %s   %s / 3',
    [SentimentCN(a.Score), LayaNum(a.Score, 1)]);

  a := R.Answer('wants_human');
  mr := LayaDrawMeter(a.Noul, 0.5, imgHuman.Width, imgHuman.Height, th);
  try
    LayaShowRaster(imgHuman, mr);
  finally
    mr.Free;
  end;
  lblHuman.Caption := Format('要求转人工   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  a := R.Answer('churn_risk');
  mr := LayaDrawMeter(a.Noul, 0.5, imgChurn.Width, imgChurn.Height, th);
  try
    LayaShowRaster(imgChurn, mr);
  finally
    mr.Free;
  end;
  lblChurn.Caption := Format('流失风险   %s   （阈值 0.500）', [LayaNum(a.Noul)]);

  lines :=
    Format('情绪=%s(%s/3)', [SentimentCN(R.Answer('sentiment').Score),
      LayaNum(R.Answer('sentiment').Score, 1)]) + LineEnding +
    Format('信号：转人工=%s  流失=%s',
      [LayaNum(R.Answer('wants_human').Noul), LayaNum(R.Answer('churn_risk').Noul)]) + LineEnding +
    Format('模型=%s  输入/状态 token=%d/%d  截断=%s',
      [R.Model.Text, R.InputTokens, R.StateTokens, BoolToStr(R.Truncated, True)]);
  lblSummary.Caption := lines;

  // No logging here: this also runs from the resize handlers, and one predict
  // would then write its answers once per audit width.
  FScaleW := imgSentiment.Width;
  FHumanW := imgHuman.Width;
  FChurnW := imgChurn.Width;
end;

{ Repaint when a picture control changes width. The handlers live on the images
  because LCL fires TForm.OnResize before anchored children are sized. }
procedure TLayaSentimentForm.RepaintCard;
begin
  if not FHasResult then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FScaleW = imgSentiment.Width) and (FHumanW = imgHuman.Width) and
     (FChurnW = imgChurn.Width) then
    Exit;
  RenderAnswers(FRes);
end;

procedure TLayaSentimentForm.PictureResize(Sender: TObject);
begin
  RepaintCard;
end;

procedure TLayaSentimentForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaSentimentForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaSentimentForm.TimerTick(Sender: TObject);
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
      RunSentiment;
      Exit;
    end;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) and
     (not FRunner.Busy) then
    begin
      FShotTick := 1;
      LogLine('selftest: running sentiment');
      RunSentiment;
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

procedure TLayaSentimentForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
      Halt(0);
    end;
end;

procedure TLayaSentimentForm.FormDestroy(Sender: TObject);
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
