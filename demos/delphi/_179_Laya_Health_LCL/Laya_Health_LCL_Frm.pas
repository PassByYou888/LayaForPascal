unit Laya_Health_LCL_Frm;
// ============================================================================
//  _179_Laya_Health_LCL - a service console in Lazarus / LCL (Chinese UI).
//
//  What this demo is for
//  ---------------------
//  176/177/178 ask and answer. This one is the operational view: it ATTACHES to
//  a laya service the operator already started (laya.cmd or python laya.py),
//  shows what the service reports about itself (health), what it can answer
//  (catalog), and runs one `router` preset request so the decision path is
//  visible on a live request instead of a canned one.
//
//  The window never launches python: a copied demo folder has no idea where the
//  interpreter lives, and CreateProcess 267 was the result of pretending it did.
//
//  Why Lazarus and not Delphi: the LCL build proves that the X:\laya Pascal
//  library and the lingofuse bridge are consumed by FPC unchanged - the point
//  of keeping the shared library compiler neutral.
//
//  Files this program reads and writes, always next to the exe:
//      _179_Laya_Health_LCL_input.txt    request text (created on first run)
//      _179_Laya_Health_LCL_service.json endpoint for this machine
//      _179_Laya_Health_LCL_run.log      every line the window shows
//      _179_Laya_Health_LCL_screen.png   written by -selftest before it exits
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  ComCtrls, Grids, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.Json, Z.UnicodeMixedLib, Z.ListEngine,
  Laya.Types, Laya.Client, Laya.Presets, Laya.Service.Manager, Laya.Diagnostics,
  Laya.Async, Laya.Lcl.Busy;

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
    TimerStart: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure btnRefreshClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRouteClick(Sender: TObject);
    procedure TimerStartTimer(Sender: TObject);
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
    FIdleTimer: TTimer;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FHealth: TLayaHealth;
    FCatalog: TLayaCatalog;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FSelfStage: Integer;
    FSelfTestTick: Cardinal;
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
    procedure SelfTestAbort(const Why: string);
    procedure SelfTestFinish;
    procedure TickTimer(Sender: TObject);
    procedure RefreshHealth;
    procedure RefreshCatalog;
    procedure RouteOnce;
    procedure RunSelfTest;
    function WorkDir: string;
    function ScreenFileName: string;
    procedure CaptureScreen(const FileName: string);
  public
    property Client: TLayaClient read FClient;
  end;

var
  LayaHealthForm: TLayaHealthForm;

implementation

{$R *.lfm}

const
  { One request for the router preset; kept in a const so a fresh copy of the
    folder still has something meaningful to send on the very first run. }
  DEFAULT_REQUEST =
    '3.2 版发布之后，我们的夜间导出任务开始失败，值班看板现在全红了。' +
    '今天能不能看一下？另外请告诉我，导出文件里的客户数据要不要按敏感数据对待。';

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
  FSelfTest := (ParamCount >= 1) and SameText(ParamStr(1), '-selftest');

  FLog := TLayaRunLog.Create(WorkDir + FBaseName + '_run.log');
  FConfig := LayaLoadServiceConfig(WorkDir + FBaseName + '_service.json');
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create;
  FRunner := TLayaRunner.Create;
  // The runner releases finished workers from a timer tick, not from inside
  // their own completion callback.
  FIdleTimer := TTimer.Create(Self);
  FIdleTimer.Interval := 200;
  FIdleTimer.OnTimer := @TickTimer;
  FIdleTimer.Enabled := True;

  InitHealthGrid;
  LoadOrSeedRequest;

  lblSubtitle.Caption := Format('%s  ·  Laya.Client + lingofuse  ·  %s',
    ['Lazarus / FPC', FConfig.Endpoint]);
  SetStatus('就绪');

  if FSelfTest then
    // The first prediction takes tens of seconds; starting it inside OnCreate
    // would block the first paint, so a one-shot timer runs the sequence.
    TimerStart.Enabled := True;
end;

procedure TLayaHealthForm.FormShow(Sender: TObject);
begin
  if not FReady then
    SetStatus('请先启动 laya 服务（laya.cmd 或 python laya.py），再点【连接服务】');
  if not FSelfTest then
    Application.ProcessMessages;
end;

procedure TLayaHealthForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  // No bye on close: the service counts callers and starts a 5 s idle
  // shutdown when the table empties, so one closing window would take the
  // service down under the next one. The entry ages out after CALLER_TTL_S.
  // The disconnect still matters: without it the mesh keeps a live reference
  // and the process lingers after the window is gone.
  if FReady then
    begin
      LogLine('close: leaving without bye');
      FClient.Disconnect;
      FReady := False;
      LogLine('close: mesh disconnected');
    end;
  // The service belongs to the operator: no StopService here.
  TimerStart.Enabled := False;
  LogLine('close: done');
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

procedure TLayaHealthForm.btnRouteClick(Sender: TObject);
begin
  if not FReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RouteOnce;
end;

procedure TLayaHealthForm.TimerStartTimer(Sender: TObject);
begin
  TimerStart.Enabled := False;
  RunSelfTest;
end;

{ ------------------------------------------------------------------------- }
{  service lifecycle                                                         }
{ ------------------------------------------------------------------------- }

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaHealthForm.AttachService;
begin
  if FReady or ((FRunner <> nil) and FRunner.Busy) then
    Exit;
  SetStatus('正在连接 laya 服务…');

  // Connect only prepares the mesh and returns; the attach probe is a round
  // trip, so it runs on the worker behind the cover.
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + string(FClient.LastError));
      SetStatus('连接失败：' + string(FClient.LastError));
      if FSelfTest then
        SelfTestAbort('service not running (start laya first)');
      Exit;
    end;

  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + string(FConfig.Endpoint));
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaHealthForm.InitHealthGrid;
begin
  sgHealth.ColCount := 2;
  sgHealth.RowCount := 11;
  sgHealth.FixedCols := 1;
  sgHealth.FixedRows := 1;
  sgHealth.ColWidths[0] := 150;
  sgHealth.ColWidths[1] := 280;
  // Eleven rows have to fit the group box without a scrollbar; the default row
  // height is taller than the labels need.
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
  sl: TStringList;
begin
  fn := WorkDir + FBaseName + '_input.txt';
  if FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.LoadFromFile(fn);
        mmoRequest.Lines.Assign(sl);
      finally
        sl.Free;
      end;
      LogLine('request text: loaded from ' + ExtractFileName(fn));
      Exit;
    end;

  mmoRequest.Text := DEFAULT_REQUEST;
  sl := TStringList.Create;
  try
    sl.Text := DEFAULT_REQUEST;
    sl.SaveToFile(fn);
  finally
    sl.Free;
  end;
  LogLine('request text: sample written to ' + ExtractFileName(fn));
end;

procedure TLayaHealthForm.RefreshHealth;
begin
  if not FReady then
    Exit;
  if FRunner.Busy then
    Exit;
  TLayaBusy.Show(Self, '正在查询…', '正在读取服务健康状态');
  FRunner.Start(@HealthWork, @HealthDone);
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

procedure TLayaHealthForm.RouteOnce;
begin
  if not FReady then
    Exit;
  if FRunner.Busy then
    Exit;

  FState := LayaStateField('request', TPascalString(mmoRequest.Text));
  FQuestions := LayaQuestionsRouter;
  SetStatus('正在路由请求…（首条可能稍慢）');
  TLayaBusy.Show(Self, '正在计算…', 'laya 正在路由这条请求');
  FRunner.Start(@RouteWork, @RouteDone);
end;

procedure TLayaHealthForm.RunSelfTest;
begin
  LogLine('selftest: start');
  FSelfTestTick := GetTickCount;
  FSelfStage := 1;
  AttachService;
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
      LogLine('attach failed: ' + string(FAttachMsg));
      SetStatus('未连接：请先启动 laya（laya.cmd 或 python laya.py），再点【连接服务】');
      if FSelfTest then
        SelfTestAbort('service not running (start laya first)');
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, string(FAttachMsg)]));

  FReady := True;
  btnConnect.Caption := '重新连接';
  LogLine('connected as ' + string(FClient.ServiceApp) + '@' + FClient.Endpoint);
  SetStatus('服务就绪');

  if FSelfTest then
    begin
      FSelfStage := 2;
      RefreshHealth;
    end;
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
      SetStatus('健康查询异常');
      Exit;
    end;

  if not FHealth.Ok then
    begin
      LogLine('health failed: ' + string(FHealth.ErrorCode) + ' ' + string(FHealth.ErrorMessage));
      SetStatus('健康查询失败');
      Exit;
    end;

  sgHealth.Cells[1, 1] := string(FHealth.Endpoint);
  sgHealth.Cells[1, 2] := string(FHealth.ServiceName);
  sgHealth.Cells[1, 3] := string(FHealth.LayaVersion);
  if FHealth.CudaAvailable then
    sgHealth.Cells[1, 4] := string(FHealth.Device) + '（cuda）'
  else
    sgHealth.Cells[1, 4] := string(FHealth.Device);
  sgHealth.Cells[1, 5] := string(FHealth.TorchVersion);
  sgHealth.Cells[1, 6] := Format('%.0f 秒', [FHealth.UptimeSec]);
  sgHealth.Cells[1, 7] := IntToStr(FHealth.TotalCalls) + '（在途 ' +
    IntToStr(FHealth.Callers) + '）';
  sgHealth.Cells[1, 8] := IntToStr(FHealth.PredictCount);
  sgHealth.Cells[1, 9] := IntToStr(FHealth.Callers);
  sgHealth.Cells[1, 10] := BoolText(FHealth.RouterReady);

  LogLine(Format('health: %s %s 设备=%s 运行=%.0f 秒 调用=%d 判定=%d',
    [string(FHealth.ServiceName), string(FHealth.LayaVersion), string(FHealth.Device),
     FHealth.UptimeSec, FHealth.TotalCalls, FHealth.PredictCount]));

  // The loaded-checkpoint list is the useful part of health that does not fit
  // in the grid: it says whether the next prediction still has to load torch
  // weights or will answer from memory.
  for i := 0 to FHealth.Loaded.Count - 1 do
    LogLine('  常驻模型: ' + string(FHealth.Loaded[i]));

  if FSelfTest and (FSelfStage = 2) then
    begin
      FSelfStage := 3;
      RefreshCatalog;
    end;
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
      SetStatus('清单查询异常');
      Exit;
    end;

  if not FCatalog.Ok then
    begin
      LogLine('catalog failed: ' + string(FCatalog.ErrorCode) + ' ' +
        string(FCatalog.ErrorMessage));
      Exit;
    end;

  lstCatalog.Items.BeginUpdate;
  try
    lstCatalog.Items.Clear;
    for i := 0 to FCatalog.Presets.Count - 1 do
      lstCatalog.Items.Add('预设    ' + string(FCatalog.Presets[i]));
    for i := 0 to FCatalog.Checkpoints.Count - 1 do
      lstCatalog.Items.Add('模型    ' + string(FCatalog.Checkpoints[i]));
    for i := 0 to FCatalog.QuestionTypes.Count - 1 do
      lstCatalog.Items.Add('题型    ' + string(FCatalog.QuestionTypes[i]));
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

  if FRunner.LastError <> '' then
    begin
      LogLine('predict raised: ' + FRunner.LastError);
      SetStatus('判定异常');
      Exit;
    end;

  if not FRes.Ok then
    begin
      LogLine('predict failed: ' + string(FRes.ErrorCode) + ' / ' + string(FRes.ErrorMessage));
      SetStatus('判定失败');
      Exit;
    end;

  domain := FRes.Answer('domain');
  difficulty := FRes.Answer('difficulty');
  tools := FRes.Answer('needs_tools');
  sensitive := FRes.Answer('is_sensitive');

  lblDomain.Caption := Format('领域：%s   p=%s   置信度=%s',
    [string(domain.Choice), LayaNum(domain.TopProbability), LayaNum(domain.Confidence)]);

  // The router preset scores difficulty on a small ladder; the legend says how
  // many rungs, so the meter is scaled from the answer itself instead of a
  // constant that would silently rot if the preset changed.
  pbDifficulty.Position := Round(difficulty.Score / 3 * 100);
  lblDifficultyCaption.Caption := Format('难度  %.1f / 3   %s',
    [difficulty.Score, LegendFor(difficulty.ScoreLegend, difficulty.Score)]);

  lblFlags.Caption :=
    Format('需要工具：%s（%.3f）' + sLineBreak + '敏感数据：%s（%.3f）',
      [BoolText(tools.Noul > 0.5), tools.Noul, BoolText(sensitive.Noul > 0.5), sensitive.Noul]);

  LogLine(Format('route: 模型=%s 用时=%.0f ms tokens=%d/%d 截断=%s',
    [string(FRes.Model), FRes.ElapsedMS, FRes.InputTokens, FRes.StateTokens,
     BoolText(FRes.Truncated)]));
  LogLine('  ' + LayaAnswerLine(domain));
  LogLine('  ' + LayaAnswerLine(difficulty));
  LogLine('  ' + LayaAnswerLine(tools));
  LogLine('  ' + LayaAnswerLine(sensitive));
  SetStatus(Format('路由完成，用时 %.0f ms', [FRes.ElapsedMS]));

  if FSelfTest and (FSelfStage = 4) then
    begin
      FSelfStage := 5;
      SelfTestFinish;
    end;
end;

procedure TLayaHealthForm.SelfTestAbort(const Why: string);
begin
  LogLine('selftest: FAILED, ' + Why);
  CaptureScreen(ScreenFileName);
  LogLine('selftest: screenshot written to ' + ExtractFileName(ScreenFileName));
  Close;
end;

procedure TLayaHealthForm.SelfTestFinish;
begin
  LogLine(Format('selftest: done in %d ms', [GetTickCount - FSelfTestTick]));
  // The paint has to land before the grab, and the grab needs the loop running.
  Application.ProcessMessages;
  Sleep(700);
  Application.ProcessMessages;
  CaptureScreen(ScreenFileName);
  LogLine('selftest: screenshot written to ' + ExtractFileName(ScreenFileName));
  Close;
end;

procedure TLayaHealthForm.TickTimer(Sender: TObject);
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;
end;

procedure TLayaHealthForm.CaptureScreen(const FileName: string);
var
  bmp: TBitmap;
  png: TPortableNetworkGraphic;
begin
  bmp := GetFormImage;
  if bmp = nil then
    begin
      LogLine('screenshot: GetFormImage returned nil');
      Exit;
    end;
  try
    png := TPortableNetworkGraphic.Create;
    try
      png.Assign(bmp);
      png.SaveToFile(FileName);
    finally
      png.Free;
    end;
  finally
    bmp.Free;
  end;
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
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaHealthForm.SetStatus(const S: string);
begin
  sbar.Panels[0].Text := S;
  sbar.Panels[1].Text := FConfig.Endpoint;
end;

function TLayaHealthForm.WorkDir: string;
begin
  // Everything the program reads or writes lives beside the exe; no absolute
  // path anywhere, so the folder can be copied to another machine and run.
  Result := ExtractFilePath(Application.ExeName);
end;

function TLayaHealthForm.ScreenFileName: string;
begin
  Result := WorkDir + FBaseName + '_screen.png';
end;

end.
