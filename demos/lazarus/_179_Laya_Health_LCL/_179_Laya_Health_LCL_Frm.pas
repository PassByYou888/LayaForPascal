unit _179_Laya_Health_LCL_Frm;
// ============================================================================
//  _179_Laya_Health_LCL - the operational console of the suite, in LCL.
//  Ported from S:\LayaPascal_Demo\_179_Laya_Health_LCL (already an LCL demo;
//  rebuilt here so every demo of Q:\LayaPascal_Demo follows one layout).
//
//  Where 176/177/178 ask and answer, this window shows what the service says
//  about itself (laya.health), what it can answer (laya.catalog), and runs one
//  `router` request so the decision path is visible on a live request.
//
//  The window never launches the service: the operator starts laya first
//  (laya.cmd or python laya.py) and this program only ATTACHES.
//
//  Files, all next to the exe (copy the folder anywhere, it runs):
//      <exe>_input.txt      request text (created on first run)
//      <exe>_service.json   endpoint for this machine (created when absent)
//      <exe>_run.log        every line the window shows
//      <exe>_screen.png / _wide.png / _narrow.png   selftest evidence
//
//  Command line: -selftest  attach, health, catalog, one route, audit, close.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, Grids,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Diagnostics, Laya.Service.Manager, Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TLayaHealthForm = class(TForm)
    lblTitle: TLabel;
    lblSubtitle: TLabel;
    btnRefresh: TButton;
    btnConnect: TButton;
    grpService: TGroupBox;
    sgHealth: TStringGrid;
    grpCatalog: TGroupBox;
    lstCatalog: TListBox;
    grpRoute: TGroupBox;
    lblPrompt: TLabel;
    mmoRequest: TMemo;
    btnRoute: TButton;
    lblDomain: TLabel;
    lblDifficultyCaption: TLabel;
    pbDifficulty: TProgressBar;
    lblFlags: TLabel;
    grpLog: TGroupBox;
    mmoLog: TMemo;
    sbar: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure btnRouteClick(Sender: TObject);
  private
    FBaseName: string;
    FLog: TLayaRunLog;
    FManager: TLayaServiceManager;
    FClient: TLayaClient;
    FConfig: TLayaServiceConfig;
    FReady: Boolean;
    FSelfTest: Boolean;
    { Slow half of the work: the probes and the predict behind the buttons.
      The window keeps painting while they run. }
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FHealth: TLayaHealth;
    FCatalog: TLayaCatalog;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FAttachTried: Boolean;
    FSelfStage: Integer;
    FSelfTestTick: QWord;
    FStageTick: QWord;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure InitHealthGrid;
    procedure LoadOrSeedRequest;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure HealthWork;
    procedure HealthDone;
    procedure CatalogWork;
    procedure CatalogDone;
    procedure RouteWork;
    procedure RouteDone;
    procedure RefreshHealth;
    procedure RefreshCatalog;
    procedure RouteOnce;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    function WorkDir: string;
  public
    property Client: TLayaClient read FClient;
  end;

var
  LayaHealthForm: TLayaHealthForm;

implementation

{$R *.lfm}

const
  SELFTEST_ATTACH_DELAY = 250;
  SELFTEST_SETTLE = 1200;     // let the verdicts land on screen before the shot
  ATTACH_GIVE_UP_MS = 3000;   // selftest only: stop waiting for a dead service
  // Nine controls wide is the layout's real floor: the two columns side by side
  // and the log strip below them still need this much room.
  AUDIT_MIN_WIDTH = 940;

  { One request for the router preset; kept in a const so a fresh copy of the
    folder still has something meaningful to send on the very first run. }
  DEFAULT_REQUEST =
    '3.2 版发布之后，我们的夜间导出任务开始失败，值班看板现在全红了。' +
    '今天能不能看一下？另外请告诉我，导出文件里的客户数据要不要按敏感数据对待。';

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

function BoolText(V: Boolean): string;
begin
  if V then
    Result := '是'
  else
    Result := '否';
end;

{ The legend of a score answer describes every rung of the ladder, which is far
  too long for a one-line caption. Only the rung the answer landed on is
  interesting here, so pick that one and keep the caption short. }
function LegendFor(const Items: TLayaProbArray; Level: Double): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Items) do
    if (Items[i].Name <> '') and (Round(Items[i].Value) = Round(Level)) then
      begin
        Result := string(Items[i].Name);
        if Length(Result) > 64 then
          Result := Copy(Result, 1, 61) + '...';
        Exit;
      end;
end;

{ ------------------------------------------------------------------------- }
{  lifecycle                                                                 }
{ ------------------------------------------------------------------------- }

procedure TLayaHealthForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FReady := False;
  FAttachTried := False;
  FSelfStage := 0;
  FSelfTestTick := TickMs;

  FLog := TLayaRunLog.Create(WorkDir + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe      : ' + Application.ExeName);
  FLog.Write_('selftest : ' + BoolToStr(FSelfTest, True));

  FConfig := LayaLoadServiceConfig(WorkDir + FBaseName + '_service.json');
  FLog.Write_('endpoint : ' + FConfig.Endpoint);
  FLog.Write_('config py: ' + FConfig.Python + '  (only logged, never launched)');

  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  InitHealthGrid;
  LoadOrSeedRequest;

  Caption := FBaseName + '  -  laya 服务控制台';
  lblSubtitle.Caption := Format('%s  ·  Laya.Client + LingoFuse  ·  %s',
    ['Lazarus / FPC', FConfig.Endpoint]);
  SetStatus('就绪');

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaHealthForm.FormShow(Sender: TObject);
begin
  if not FReady then
    SetStatus('正在检查 laya 服务（只在连接，不会拉起进程）…');
end;

procedure TLayaHealthForm.InitHealthGrid;
begin
  sgHealth.ColCount := 2;
  sgHealth.RowCount := 11;
  sgHealth.FixedCols := 1;
  sgHealth.FixedRows := 1;
  sgHealth.ColWidths[0] := 150;
  sgHealth.ColWidths[1] := 290;
  // Eleven rows (header + 10) at 22 px fit the 266 px client without a
  // scrollbar; at 24 px the last row was clipped in the first build.
  sgHealth.DefaultRowHeight := 22;
  sgHealth.Cells[0, 0] := '属性';
  sgHealth.Cells[1, 0] := '值';
  sgHealth.Cells[0, 1] := '端点';
  sgHealth.Cells[0, 2] := '服务名';
  sgHealth.Cells[0, 3] := '引擎版本';
  sgHealth.Cells[0, 4] := '设备';
  sgHealth.Cells[0, 5] := 'torch';
  sgHealth.Cells[0, 6] := '运行时长';
  sgHealth.Cells[0, 7] := '累计调用';
  sgHealth.Cells[0, 8] := '判定次数';
  sgHealth.Cells[0, 9] := '调用方';
  sgHealth.Cells[0, 10] := '路由就绪';
end;

procedure TLayaHealthForm.LoadOrSeedRequest;
var
  fn: string;
begin
  fn := WorkDir + FBaseName + '_input.txt';
  if FileExists(fn) then
    begin
      mmoRequest.Lines.LoadFromFile(fn);
      LogLine('request text: loaded from ' + ExtractFileName(fn));
      Exit;
    end;
  mmoRequest.Text := DEFAULT_REQUEST;
  mmoRequest.Lines.SaveToFile(fn);
  LogLine('request text: sample written to ' + ExtractFileName(fn));
end;

procedure TLayaHealthForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(60000);
    end;
  TLayaBusy.Hide(Self);
  SaveScreenshot;
  // No bye on close: the service counts callers and starts an idle shutdown
  // when the table empties, so one closing window would take the service down
  // under the next one. The entry ages out after CALLER_TTL_S. The disconnect
  // still matters: without it the mesh keeps a live reference.
  if FReady and (FClient <> nil) then
    begin
      LogLine('close: leaving without bye');
      FClient.Disconnect;
      FReady := False;
      LogLine('close: mesh disconnected');
    end;
  // The service belongs to the operator: no StopService here.
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaHealthForm.FormDestroy(Sender: TObject);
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

{ ------------------------------------------------------------------------- }
{  service lifecycle                                                         }
{ ------------------------------------------------------------------------- }

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaHealthForm.AttachService;
begin
  if FReady or ((FRunner <> nil) and FRunner.Busy) then
    Exit;
  FAttachTried := True;
  SetStatus('正在连接 laya 服务…');

  // Connect only prepares the mesh and returns; the attach probe is a round
  // trip, so it runs on the worker behind the cover.
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      SetStatus('连接失败：' + FClient.LastError.Text + '（先启动 laya.cmd 再点【连接服务】）');
      Exit;
    end;

  FAttachTick := TickMs;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaHealthForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaHealthForm.AttachDone;
begin
  TLayaBusy.Hide(Self);

  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      SetStatus('未连接：请先启动 laya（laya.cmd 或 python laya.py），再点【连接服务】');
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s', [TickMs - FAttachTick, FAttachMsg.Text]));
  FReady := True;
  btnConnect.Caption := '重新连接';
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪');

  if FSelfTest and (FSelfStage = 1) then
    begin
      FSelfStage := 2;
      RefreshHealth;
    end;
end;

procedure TLayaHealthForm.btnConnectClick(Sender: TObject);
begin
  if FReady then
    begin
      // No bye: see FormClose.
      FClient.Disconnect;
      FReady := False;
      btnConnect.Caption := '连接服务';
    end;
  AttachService;
  if FReady then
    begin
      RefreshHealth;
      RefreshCatalog;
    end;
end;

procedure TLayaHealthForm.btnRefreshClick(Sender: TObject);
begin
  if not FReady then
    begin
      AttachService;
      if not FReady then
        Exit;
    end;
  RefreshHealth;
  RefreshCatalog;
end;

{ ------------------------------------------------------------------------- }
{  probes                                                                    }
{ ------------------------------------------------------------------------- }

procedure TLayaHealthForm.RefreshHealth;
begin
  if not FReady then
    Exit;
  if FRunner.Busy then
    Exit;
  TLayaBusy.Show(Self, '正在查询…', '正在读取服务健康状态');
  FRunner.Start(@HealthWork, @HealthDone);
end;

procedure TLayaHealthForm.HealthWork;
begin
  FHealth := FClient.Health;
end;

procedure TLayaHealthForm.HealthDone;
var
  i: Integer;
begin
  TLayaBusy.Hide(Self);

  if FRunner.LastError <> '' then
    begin
      LogLine('health raised: ' + FRunner.LastError);
      SetStatus('健康查询异常：' + FRunner.LastError);
      Exit;
    end;
  if not FHealth.Ok then
    begin
      LogLine('health failed: ' + FHealth.ErrorCode.Text + ' ' + FHealth.ErrorMessage.Text);
      SetStatus('健康查询失败：' + FHealth.ErrorMessage.Text);
      Exit;
    end;

  sgHealth.Cells[1, 1] := FHealth.Endpoint;
  sgHealth.Cells[1, 2] := FHealth.ServiceName;
  sgHealth.Cells[1, 3] := FHealth.LayaVersion;
  if FHealth.CudaAvailable then
    sgHealth.Cells[1, 4] := FHealth.Device + '（cuda）'
  else
    sgHealth.Cells[1, 4] := FHealth.Device;
  sgHealth.Cells[1, 5] := FHealth.TorchVersion;
  sgHealth.Cells[1, 6] := Format('%.0f 秒', [FHealth.UptimeSec]);
  sgHealth.Cells[1, 7] := IntToStr(FHealth.TotalCalls) + '（在途 ' +
    IntToStr(FHealth.Callers) + '）';
  sgHealth.Cells[1, 8] := IntToStr(FHealth.PredictCount);
  sgHealth.Cells[1, 9] := IntToStr(FHealth.Callers);
  sgHealth.Cells[1, 10] := BoolText(FHealth.RouterReady);

  // TPascalString cannot go into a Format varargs array, hence the casts.
  LogLine(Format('health: %s %s 设备=%s 运行=%.0f 秒 调用=%d 判定=%d',
    [string(FHealth.ServiceName), string(FHealth.LayaVersion), string(FHealth.Device),
     FHealth.UptimeSec, FHealth.TotalCalls, FHealth.PredictCount]));

  // The loaded-checkpoint list is the useful part of health that does not fit
  // in the grid: it says whether the next prediction still has to load torch
  // weights or will answer from memory.
  for i := 0 to FHealth.Loaded.Count - 1 do
    LogLine('  常驻模型: ' + FHealth.Loaded[i]);

  if FSelfTest and (FSelfStage = 2) then
    begin
      FSelfStage := 3;
      RefreshCatalog;
    end;
end;

procedure TLayaHealthForm.RefreshCatalog;
begin
  if not FReady then
    Exit;
  if FRunner.Busy then
    Exit;
  TLayaBusy.Show(Self, '正在查询…', '正在读取预设与模型清单');
  FRunner.Start(@CatalogWork, @CatalogDone);
end;

procedure TLayaHealthForm.CatalogWork;
begin
  FCatalog := FClient.Catalog;
end;

procedure TLayaHealthForm.CatalogDone;
var
  i: Integer;
begin
  TLayaBusy.Hide(Self);

  if FRunner.LastError <> '' then
    begin
      LogLine('catalog raised: ' + FRunner.LastError);
      SetStatus('清单查询异常：' + FRunner.LastError);
      Exit;
    end;
  if not FCatalog.Ok then
    begin
      LogLine('catalog failed: ' + FCatalog.ErrorCode.Text + ' ' +
        FCatalog.ErrorMessage.Text);
      SetStatus('清单查询失败：' + FCatalog.ErrorMessage.Text);
      Exit;
    end;

  lstCatalog.Items.BeginUpdate;
  try
    lstCatalog.Items.Clear;
    for i := 0 to FCatalog.Presets.Count - 1 do
      lstCatalog.Items.Add('预设    ' + FCatalog.Presets[i]);
    for i := 0 to FCatalog.Checkpoints.Count - 1 do
      lstCatalog.Items.Add('模型    ' + FCatalog.Checkpoints[i]);
    for i := 0 to FCatalog.QuestionTypes.Count - 1 do
      lstCatalog.Items.Add('题型    ' + FCatalog.QuestionTypes[i]);
  finally
    lstCatalog.Items.EndUpdate;
  end;
  LogLine(Format('catalog: %d 个预设, %d 个模型, %d 种题型',
    [FCatalog.Presets.Count, FCatalog.Checkpoints.Count, FCatalog.QuestionTypes.Count]));

  if FSelfTest and (FSelfStage = 3) then
    begin
      FSelfStage := 4;
      RouteOnce;
    end;
end;

{ ------------------------------------------------------------------------- }
{  one live route                                                            }
{ ------------------------------------------------------------------------- }

procedure TLayaHealthForm.btnRouteClick(Sender: TObject);
begin
  if not FReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RouteOnce;
end;

procedure TLayaHealthForm.RouteOnce;
begin
  if not FReady then
    Exit;
  if FRunner.Busy then
    Exit;
  if Trim(mmoRequest.Text) = '' then
    begin
      SetStatus('请求文本为空');
      Exit;
    end;

  FState := LayaStateField('request', TPascalString(mmoRequest.Text));
  FQuestions := LayaQuestionsRouter;
  SetStatus('正在路由请求…（首条可能稍慢）');
  TLayaBusy.Show(Self, '正在计算…', 'laya 正在路由这条请求');
  FRunner.Start(@RouteWork, @RouteDone);
end;

procedure TLayaHealthForm.RouteWork;
begin
  FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
end;

procedure TLayaHealthForm.RouteDone;
var
  domain, difficulty, tools, sensitive: TLayaAnswer;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FState);
  FreeAndNil(FQuestions);

  if FSelfTest and (FSelfStage = 4) then
    begin
      FSelfStage := 5;
      FStageTick := TickMs;
    end;

  if FRunner.LastError <> '' then
    begin
      LogLine('predict raised: ' + FRunner.LastError);
      SetStatus('判定异常：' + FRunner.LastError);
      Exit;
    end;
  if not FRes.Ok then
    begin
      LogLine('predict failed: ' + FRes.ErrorCode.Text + ' / ' + FRes.ErrorMessage.Text);
      SetStatus('判定失败：' + FRes.ErrorMessage.Text);
      Exit;
    end;

  domain := FRes.Answer('domain');
  difficulty := FRes.Answer('difficulty');
  tools := FRes.Answer('needs_tools');
  sensitive := FRes.Answer('is_sensitive');

  lblDomain.Caption := Format('领域：%s   p=%s   置信度=%s',
    [string(domain.Choice), LayaNum(domain.TopProbability), LayaNum(domain.Confidence)]);

  // The router preset scores difficulty on a small ladder; the legend says how
  // many rungs, so the meter is scaled to 3 rungs and the caption names the rung
  // the answer landed on instead of printing the whole legend.
  pbDifficulty.Position := Round(difficulty.Score / 3 * 100);
  lblDifficultyCaption.Caption := Format('难度  %.1f / 3   %s',
    [difficulty.Score, LegendFor(difficulty.ScoreLegend, difficulty.Score)]);

  lblFlags.Caption :=
    Format('需要工具：%s（%.3f）' + sLineBreak + '敏感数据：%s（%.3f）',
      [BoolText(tools.Noul > 0.5), tools.Noul, BoolText(sensitive.Noul > 0.5), sensitive.Noul]);

  LogLine(Format('route: 模型=%s 用时=%.0f ms tokens=%d/%d 截断=%s',
    [FRes.Model.Text, FRes.ElapsedMS, FRes.InputTokens, FRes.StateTokens,
     BoolText(FRes.Truncated)]));
  LogLine('  ' + LayaAnswerLine(domain));
  LogLine('  ' + LayaAnswerLine(difficulty));
  LogLine('  ' + LayaAnswerLine(tools));
  LogLine('  ' + LayaAnswerLine(sensitive));
  SetStatus(Format('路由完成，用时 %.0f ms', [FRes.ElapsedMS]));
end;

{ ------------------------------------------------------------------------- }
{  timer and evidence                                                        }
{ ------------------------------------------------------------------------- }

procedure TLayaHealthForm.TimerTick(Sender: TObject);
var
  elapsed: QWord;
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  elapsed := TickMs - FSelfTestTick;
  if (not FAttachTried) and (not FRunner.Busy) and (elapsed >= SELFTEST_ATTACH_DELAY) then
    begin
      LogLine('selftest: start');
      if FSelfTest then
        FSelfStage := 1;
      AttachService;
    end;

  if not FSelfTest then
    Exit;

  // Dead service: stop waiting so the evidence run still produces a screenshot.
  if (not FReady) and FAttachTried and (not FRunner.Busy) and (FSelfStage = 1) and
     (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FSelfStage := 99;
      LogLine('selftest: service not running, nothing to ask');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      LogLine('selftest: layout audit written');
      Close;
      Exit;
    end;

  if (FSelfStage = 5) and (TickMs - FStageTick >= SELFTEST_SETTLE) then
    begin
      FSelfStage := 99;
      LogLine(Format('selftest: done in %d ms', [TickMs - FSelfTestTick]));
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      LogLine('selftest: layout audit written (' + FBaseName + '_wide.png / _narrow.png)');
      Close;
    end;
end;

procedure TLayaHealthForm.SaveScreenshot;
var
  fn: string;
begin
  fn := WorkDir + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot: ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot: FAILED');
end;

{ ------------------------------------------------------------------------- }
{  small helpers                                                             }
{ ------------------------------------------------------------------------- }

procedure TLayaHealthForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 500 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaHealthForm.SetStatus(const S: string);
begin
  // One simple panel instead of two fixed-width panels: the endpoint is short
  // and a fixed right panel would clip at the narrow audit width anyway.
  sbar.SimpleText := S + '   ·   ' + FConfig.Endpoint;
end;

function TLayaHealthForm.WorkDir: string;
begin
  // Everything the program reads or writes lives beside the exe; no absolute
  // path anywhere, so the folder can be copied to another machine and run.
  Result := ExtractFilePath(Application.ExeName);
end;

end.
