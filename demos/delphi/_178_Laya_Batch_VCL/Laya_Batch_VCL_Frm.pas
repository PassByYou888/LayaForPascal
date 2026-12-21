unit Laya_Batch_VCL_Frm;
// ============================================================================
//  Ticket queue triage, one batch call (Chinese UI).
//
//  Working model, same for every demo here: the operator starts laya first
//  (laya.cmd or python laya.py), this window only ATTACHES. It never spawns
//  python: a copied demo folder has no idea where the interpreter lives, and
//  CreateProcess 267 was the result of pretending otherwise.
//
//  laya answers a queue in one round trip (Router.predict_batch): the states
//  share forward passes, so ten tickets cost much less than ten calls.
//
//      <exe>_input.csv    id,message  (a Chinese sample is written on first run)
//      <exe>_output.csv   one row per ticket with the verdict
//      <exe>_run.log      everything the window shows
//      <exe>_service.json endpoint for the Python service
//
//  Nothing outside the exe's own directory is read or written, so the folder
//  can be copied anywhere and still runs.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, Vcl.Graphics,
  Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Grids,
  Vcl.ComCtrls, Vcl.Imaging.pngimage,
  Z.Core, Z.PascalStrings, Z.Json, Z.UnicodeMixedLib, Z.ListEngine,
  Laya.Types, Laya.Client, Laya.Presets, Laya.Service.Manager, Laya.Diagnostics,
  Laya.Async, Laya.Vcl.Bridge;

type
  TLayaBatchForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblSubtitle: TLabel;
    btnConnect: TButton;
    btnReload: TButton;
    btnRun: TButton;
    sgResults: TStringGrid;
    mmoLog: TMemo;
    sbMain: TStatusBar;
    TimerStart: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure btnReloadClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure TimerStartTimer(Sender: TObject);
  private
    FBaseName: string;
    FLog: TLayaRunLog;
    FManager: TLayaServiceManager;
    FClient: TLayaClient;
    FConfig: TLayaServiceConfig;
    FReady: Boolean;
    FAttachTried: Boolean;
    FIDs: TStringList;         // ticket id per row, same order as FTexts
    FTexts: TStringList;       // ticket text per row
    FAttachTick: Cardinal;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FSelfTest: Boolean;
    { Slow work (attach probe, the batch round trip) runs here so the window
      keeps painting while it waits. }
    FRunner: TLayaRunner;
    FQuestions: TZ_JsonObject;
    FBatchStates: TStringList;
    FBatch: TLayaBatchResult;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure InitGrid;
    procedure LoadOrSeedCsv;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure ConnectService;
    procedure RunBatch;
    procedure BatchWork;
    procedure BatchDone;
    procedure FinishSelfTest;
    procedure WriteOutputCsv;
    procedure RunSelfTest;
    function WorkDir: string;
    function InputCsv: string;
    function OutputCsv: string;
    procedure CaptureScreen(const FileName: string);
  end;

var
  LayaBatchForm: TLayaBatchForm;

implementation

{$R *.dfm}

const
  { Six Chinese tickets that cover the interesting vertices of the triage
    preset: a refund demand, a plain fault, a billing question, a cancellation
    threat, a calm question and a phishing report. Written only when the input
    file is missing, so an operator's own queue always wins. }
  SEED_CSV: array [0 .. 5] of string = (
    'T-1001,"三月的费用被扣了两次（发票 4417），工单提了九天没人回。今天必须把重复的那笔退回来，否则我们就取消团队套餐。"',
    'T-1002,"3.2 版更新后桌面程序一启动就崩，正好在闪屏那一步。Windows 11，没有任何错误提示。"',
    'T-1003,"二月的发票 PDF 在哪里下载？门户里只看到三月和四月的。"',
    'T-1004,"上次发版把我们夜间的导出任务弄坏了，电话也没人接。这周我们就在评估别家产品了。"',
    'T-1005,"/v1/route 接口支持分页吗？每个 key 有没有限流？"',
    'T-1006,"有人发邮件冒充你们的账单通知，让我点链接确认银行卡。那是你们发的吗？"');

{ The triage preset answers with ASCII option keys; the window speaks Chinese.
  The CSV keeps the same Chinese wording so an operator reads one language
  everywhere; the raw key is still in the run log for schema-level debugging. }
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

procedure TLayaBatchForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := (ParamCount >= 1) and SameText(ParamStr(1), '-selftest');

  FLog := TLayaRunLog.Create(WorkDir + FBaseName + '_run.log');
  FConfig := LayaLoadServiceConfig(WorkDir + FBaseName + '_service.json');
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create;
  FRunner := TLayaRunner.Create;
  FIDs := TStringList.Create;
  FTexts := TStringList.Create;
  FReady := False;
  FAttachTried := False;

  InitGrid;
  LoadOrSeedCsv;
  SetStatus('就绪');

  Caption := Caption + '  -  ' + FBaseName;
  if FSelfTest then
    Caption := Caption + '  [selftest]';

  // One shot after the first paint: attach to the service the user started.
  TimerStart.Enabled := True;
end;

procedure TLayaBatchForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  // The worker owns the client while it runs: let it land before the mesh is
  // torn down, and take the cover down so a screenshot is not all overlay.
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(60000);
    end;
  TLayaBusy.Hide(Self);
  if FReady then
    begin
      // No bye: an emptied caller table starts the service's 5 s idle
      // shutdown; the stale entry ages out after CALLER_TTL_S.
      FClient.Disconnect;
      FReady := False;
    end;
  // The service belongs to the operator: no StopService here.
end;

procedure TLayaBatchForm.TimerStartTimer(Sender: TObject);
begin
  TimerStart.Enabled := False;
  // The self-test now rides on the asynchronous attach: AttachDone starts the
  // batch and BatchDone takes the screenshot.
  AttachService;
end;

{ ------------------------------------------------------------------------- }
{  input / output                                                            }
{ ------------------------------------------------------------------------- }

function TLayaBatchForm.WorkDir: string;
begin
  Result := ExtractFilePath(Application.ExeName);
end;

function TLayaBatchForm.InputCsv: string;
begin
  Result := WorkDir + FBaseName + '_input.csv';
end;

function TLayaBatchForm.OutputCsv: string;
begin
  Result := WorkDir + FBaseName + '_output.csv';
end;

procedure TLayaBatchForm.InitGrid;
begin
  sgResults.ColCount := 8;
  sgResults.RowCount := 2;
  sgResults.FixedRows := 1;
  sgResults.FixedCols := 0;
  sgResults.Cells[0, 0] := '工单';
  sgResults.Cells[1, 0] := '意图';
  sgResults.Cells[2, 0] := 'p';
  sgResults.Cells[3, 0] := '置信度';
  sgResults.Cells[4, 0] := '紧急';
  sgResults.Cells[5, 0] := '情绪';
  sgResults.Cells[6, 0] := '退款';
  sgResults.Cells[7, 0] := '流失';
  sgResults.ColWidths[0] := 110;
  sgResults.ColWidths[1] := 260;
  sgResults.ColWidths[2] := 80;
  sgResults.ColWidths[3] := 110;
  sgResults.ColWidths[4] := 100;
  sgResults.ColWidths[5] := 100;
  sgResults.ColWidths[6] := 130;
  sgResults.ColWidths[7] := 130;
end;

{ Minimal CSV reader: the seeded file quotes fields that contain commas, so a
  split on ',' is not enough. A quote inside a quoted field is doubled. }
procedure SplitCsvLine(const Line: string; Fields: TStrings);
var
  i: Integer;
  cur: string;
  inQuotes: Boolean;
begin
  Fields.Clear;
  cur := '';
  inQuotes := False;
  i := 1;
  while i <= Length(Line) do
    begin
      if Line[i] = '"' then
        begin
          if inQuotes and (i < Length(Line)) and (Line[i + 1] = '"') then
            begin
              cur := cur + '"';
              Inc(i, 2);
              Continue;
            end;
          inQuotes := not inQuotes;
          Inc(i);
          Continue;
        end;
      if (Line[i] = ',') and (not inQuotes) then
        begin
          Fields.Add(cur);
          cur := '';
          Inc(i);
          Continue;
        end;
      cur := cur + Line[i];
      Inc(i);
    end;
  Fields.Add(cur);
end;

procedure TLayaBatchForm.LoadOrSeedCsv;
var
  sl, fields: TStringList;
  i, skipped: Integer;
begin
  FIDs.Clear;
  FTexts.Clear;
  skipped := 0;

  if not FileExists(InputCsv) then
    begin
      sl := TStringList.Create;
      try
        for i := Low(SEED_CSV) to High(SEED_CSV) do
          sl.Add(SEED_CSV[i]);
        sl.SaveToFile(InputCsv);
      finally
        sl.Free;
      end;
      LogLine('input: 已写入示例工单队列 ' + ExtractFileName(InputCsv));
    end;

  fields := TStringList.Create;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(InputCsv);
    for i := 0 to sl.Count - 1 do
      begin
        if Trim(sl[i]) = '' then
          Continue;
        SplitCsvLine(sl[i], fields);
        if fields.Count < 2 then
          begin
            Inc(skipped);
            Continue;
          end;
        // The first line is a header only when it says so; a file without a
        // header is accepted too, because an exported queue rarely has one.
        if (i = 0) and SameText(Trim(fields[0]), 'id') then
          Continue;
        FIDs.Add(Trim(fields[0]));
        FTexts.Add(Trim(fields[1]));
      end;
  finally
    sl.Free;
    fields.Free;
  end;

  LogLine(Format('input: 从 %s 读入 %d 条工单', [ExtractFileName(InputCsv), FTexts.Count]));
  if skipped > 0 then
    LogLine(Format('input: 跳过 %d 行格式错误', [skipped]));
  if FTexts.Count = 0 then
    LogLine('input: 没有可用工单，无法运行');

  sgResults.RowCount := FTexts.Count + 1;
  for i := 0 to FTexts.Count - 1 do
    begin
      sgResults.Cells[0, i + 1] := FIDs[i];
      sgResults.Cells[1, i + 1] := '（未运行）';
    end;
  SetStatus(Format('%d 条工单就绪', [FTexts.Count]));
end;

{ ------------------------------------------------------------------------- }
{  service                                                                   }
{ ------------------------------------------------------------------------- }

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaBatchForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');
  ConnectService;
  if not FClient.Connected then
    begin
      btnConnect.Enabled := True;
      Exit;
    end;

  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaBatchForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaBatchForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  btnConnect.Enabled := True;

  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      lblSubtitle.Caption := '服务未连接 —— 先启动 laya（laya.cmd），再点【连接服务】';
      SetStatus('未连接');
      if FSelfTest then
        FinishSelfTest;
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  FReady := True;
  btnConnect.Caption := '重新连接';
  lblSubtitle.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪，可以开始批量');

  if FSelfTest then
    RunBatch;
end;

procedure TLayaBatchForm.ConnectService;
begin
  // Prepare the mesh only. It returns at once now, and whether the service
  // answers is settled by the attach probe on the worker thread - the old
  // six-attempt Sleep loop here was a second, blocking copy of that wait.
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      lblSubtitle.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      SetStatus('连接失败');
      Exit;
    end;
  LogLine('connected as ' + string(FClient.ServiceApp) + '@' + FClient.Endpoint);
end;

procedure TLayaBatchForm.btnConnectClick(Sender: TObject);
begin
  if FReady then
    begin
      // No bye: see FormClose. Disconnect alone is enough to re-attach.
      FClient.Disconnect;
      FReady := False;
      btnConnect.Caption := '连接服务';
    end;
  AttachService;
end;

{ ------------------------------------------------------------------------- }
{  the batch                                                                 }
{ ------------------------------------------------------------------------- }

procedure TLayaBatchForm.RunBatch;
var
  i: Integer;
begin
  if FTexts.Count = 0 then
    begin
      SetStatus('没有工单可运行');
      Exit;
    end;
  if not FReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      LogLine('batch skipped: not attached');
      Exit;
    end;
  if FRunner.Busy then
    Exit;

  // Building the state list is cheap; the round trip is the slow half.
  FBatchStates := TStringList.Create;
  for i := 0 to FTexts.Count - 1 do
    FBatchStates.Add(FTexts[i]);
  FQuestions := LayaQuestionsTriage;

  SetStatus(Format('正在一次批量判定 %d 条工单…', [FBatchStates.Count]));
  TLayaBusy.Show(Self, '正在计算…',
    Format('laya 正在一次判定 %d 条工单，请稍候', [FBatchStates.Count]));
  FRunner.Start(BatchWork, BatchDone);
end;

procedure TLayaBatchForm.BatchWork;
begin
  FBatch := FClient.PredictBatch(FBatchStates, FQuestions, '', 8, 'message');
end;

procedure TLayaBatchForm.BatchDone;
var
  res: TLayaResult;
  i, shown: Integer;
  intent: TLayaAnswer;
begin
  TLayaBusy.Hide(Self);

  if FRunner.LastError <> '' then
    begin
      LogLine('batch raised: ' + FRunner.LastError);
      SetStatus('批量判定异常');
      FreeAndNil(FBatchStates);
      FreeAndNil(FQuestions);
      if FSelfTest then
        FinishSelfTest;
      Exit;
    end;

  if not FBatch.Ok then
    begin
      LogLine('batch failed: ' + FBatch.ErrorCode.Text + ' / ' + FBatch.ErrorMessage.Text);
      SetStatus('批量判定失败');
      FreeAndNil(FBatchStates);
      FreeAndNil(FQuestions);
      if FSelfTest then
        FinishSelfTest;
      Exit;
    end;

  LogLine(Format('batch: 共 %d 条，成功 %d 条，总耗时 %.0f ms',
    [FBatch.Count, FBatch.Succeeded, FBatch.ElapsedMS]));

  shown := 0;
  for i := 0 to FBatch.Count - 1 do
    begin
      res := FBatch.Item(i);
      if i < FTexts.Count then
        sgResults.Cells[0, i + 1] := FIDs[i];
      if not res.Ok then
        begin
          sgResults.Cells[1, i + 1] := '错误';
          LogLine(Format('  %s: %s %s', [FIDs[i], res.ErrorCode.Text, res.ErrorMessage.Text]));
          Inc(shown);
          Continue;
        end;

      intent := res.Answer('intent');
      sgResults.Cells[1, i + 1] := IntentCN(string(intent.Choice));
      sgResults.Cells[2, i + 1] := LayaNum(intent.TopProbability, 3);
      sgResults.Cells[3, i + 1] := LayaNum(intent.Confidence, 3);
      sgResults.Cells[4, i + 1] := LayaNum(res.Answer('is_urgent').Noul, 3);
      sgResults.Cells[5, i + 1] := Format('%.0f', [res.Answer('frustration').Score]);
      sgResults.Cells[6, i + 1] := LayaNum(res.Answer('refund_requested').Noul, 3);
      sgResults.Cells[7, i + 1] := LayaNum(res.Answer('churn_risk').Noul, 3);
      LogLine(Format('  %s: 意图=%s(%s) p=%s 置信度=%s 紧急=%s 情绪=%s',
        [FIDs[i], IntentCN(string(intent.Choice)), string(intent.Choice),
         LayaNum(intent.TopProbability), LayaNum(intent.Confidence),
         LayaNum(res.Answer('is_urgent').Noul, 2),
         LayaNum(res.Answer('frustration').Score, 0)]));
      Inc(shown);
    end;

  WriteOutputCsv;
  SetStatus(Format('已判定 %d 条，用时 %.0f ms', [shown, FBatch.ElapsedMS]));

  FreeAndNil(FBatchStates);
  FreeAndNil(FQuestions);
  if FSelfTest then
    FinishSelfTest;
end;

procedure TLayaBatchForm.FinishSelfTest;
begin
  LogLine('selftest: done');
  Application.ProcessMessages;
  Update;
  Sleep(600);                      // let the grid repaint with the verdicts
  Application.ProcessMessages;
  CaptureScreen(WorkDir + FBaseName + '_screen.png');
  LogLine('selftest: screenshot written');
  Close;
end;

procedure TLayaBatchForm.WriteOutputCsv;
var
  sl: TStringList;
  i: Integer;
  row: string;
begin
  sl := TStringList.Create;
  try
    // The CSV stays ASCII-keyed: it is a data artefact other tools read.
    sl.Add('id,intent,p,confidence,is_urgent,frustration,refund_requested,churn_risk');
    for i := 1 to sgResults.RowCount - 1 do
      begin
        row := sgResults.Cells[0, i] + ',' + sgResults.Cells[1, i] + ',' +
          sgResults.Cells[2, i] + ',' + sgResults.Cells[3, i] + ',' +
          sgResults.Cells[4, i] + ',' + sgResults.Cells[5, i] + ',' +
          sgResults.Cells[6, i] + ',' + sgResults.Cells[7, i];
        sl.Add(row);
      end;
    sl.SaveToFile(OutputCsv);
  finally
    sl.Free;
  end;
  LogLine('output: 已写出 ' + ExtractFileName(OutputCsv));
end;

{ ------------------------------------------------------------------------- }
{  events and helpers                                                        }
{ ------------------------------------------------------------------------- }

procedure TLayaBatchForm.btnReloadClick(Sender: TObject);
begin
  LoadOrSeedCsv;
end;

procedure TLayaBatchForm.btnRunClick(Sender: TObject);
begin
  RunBatch;
end;

procedure TLayaBatchForm.RunSelfTest;
begin
  LogLine('selftest: start');
  LoadOrSeedCsv;
  if FReady then
    RunBatch
  else
    begin
      LogLine('selftest: service not running, nothing to ask');
      FinishSelfTest;
    end;
end;

procedure TLayaBatchForm.CaptureScreen(const FileName: string);
begin
  // The capture itself lives in Common\Laya.Vcl.Bridge.pas: a plain BitBlt of
  // the window DC comes back black on a DWM-composited desktop, so the shared
  // helper (32-bit bitmap + CAPTUREBLT + explicit PNG encoding) is used here
  // instead of a second, subtly different copy.
  if not LayaCaptureForm(Self, FileName) then
    LogLine('screenshot: 截图失败');
end;

procedure TLayaBatchForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
end;

procedure TLayaBatchForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

end.
