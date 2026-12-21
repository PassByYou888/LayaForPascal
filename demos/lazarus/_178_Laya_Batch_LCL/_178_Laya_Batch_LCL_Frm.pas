unit _178_Laya_Batch_LCL_Frm;
// ============================================================================
//  _178_Laya_Batch_LCL - a ticket queue judged in ONE round trip.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_178_Laya_Batch_VCL.
//
//  Working model, same as every demo of this suite: the operator starts laya
//  first (laya.cmd or python laya.py) and this window only ATTACHES. It never
//  spawns an interpreter - a copied demo folder has no idea where python lives.
//
//  laya answers a queue in one call (Router.predict_batch): the states share
//  forward passes, so ten tickets cost far less than ten Predict calls. That is
//  the whole point of this demo, so the grid is filled from one TLayaBatchResult
//  and the elapsed time is shown next to the per-ticket verdicts.
//
//  Runtime files, all next to the exe (copy the folder anywhere, it runs):
//      <exe>_input.csv    id,message          (Chinese sample written on first run)
//      <exe>_output.csv   one row per ticket with the verdict
//      <exe>_run.log      everything the window shows
//      <exe>_service.json endpoint for the service
//      <exe>_screen.png / _wide.png / _narrow.png   (selftest evidence)
//
//  Command line: -selftest  attach, run the queue once, audit the layout, close.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, Grids, ComCtrls, LConvEncoding,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Diagnostics, Laya.Service.Manager, Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TLayaBatchForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblSubtitle: TLabel;
    btnConnect: TButton;
    btnReload: TButton;
    btnRun: TButton;
    sbMain: TStatusBar;
    pnlBody: TPanel;
    pnlLog: TPanel;
    sgResults: TStringGrid;
    mmoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnReloadClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
  private
    FBaseName: string;
    FLog: TLayaRunLog;
    FManager: TLayaServiceManager;
    FClient: TLayaClient;
    FConfig: TLayaServiceConfig;
    FReady: Boolean;
    FAttachTried: Boolean;
    FIDs: TStringList;        // ticket id per row, same order as FTexts
    FTexts: TStringList;      // ticket text per row
    FAttachTick: QWord;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FSelfTest: Boolean;
    FTimer: TTimer;
    FShotStage: Integer;
    FStartTick: QWord;
    FBatchDoneTick: QWord;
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
    procedure WriteOutputCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    function WorkDir: string;
    function InputCsv: string;
    function OutputCsv: string;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaBatchForm: TLayaBatchForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 400;   // let the grid paint once before the round trip
  SELFTEST_SETTLE = 1200;     // let the verdicts land on screen before the shot
  ATTACH_GIVE_UP_MS = 3000;   // selftest only: stop waiting for a dead service
  // Eight columns sum to 860 px, so the grid still fits without a horizontal
  // scrollbar at the declared minimum width (980 - 24 px of margins).
  COL_WIDTHS: array [0 .. 7] of Integer = (90, 230, 70, 90, 80, 80, 110, 110);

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

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

{ ------------------------------------------------------------------------- }
{  text <-> bytes                                                            }
{                                                                             }
{  The queue is Chinese text that an operator will edit in Notepad, so the     }
{  reader has to accept three inputs: the UTF-8 file this demo writes (with    }
{  BOM), a UTF-8 file saved without BOM, and an ANSI (CP936) file saved by a   }
{  Chinese Excel or Notepad. FPC's TStrings.LoadFromFile decides between       }
{  encodings by BOM alone, which would silently mangle the third case, so the  }
{  decision is made here where it is visible.                                  }
{ ------------------------------------------------------------------------- }

function ReadWholeFile(const FileName: string; var Bytes: RawByteString): Boolean;
var
  fs: TFileStream;
  n: Int64;
begin
  Result := False;
  Bytes := '';
  if not FileExists(FileName) then
    Exit;
  fs := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    n := fs.Size;
    if n <= 0 then
      Exit(True);
    SetLength(Bytes, n);
    fs.ReadBuffer(Bytes[1], n);
    Result := True;
  finally
    fs.Free;
  end;
end;

{ A byte scan is enough: a valid UTF-8 sequence never contains a stray lead
  byte without its continuation bytes, and CP936 text full of two byte pairs
  breaks that rule almost immediately. }
function LooksLikeUTF8(const B: RawByteString): Boolean;
var
  i, n, extra: Integer;
  c: Byte;
begin
  Result := True;
  i := 1;
  n := Length(B);
  while i <= n do
    begin
      c := Byte(B[i]);
      if c < $80 then
        Inc(i)
      else if (c and $E0) = $C0 then
        begin
          extra := 1;
          Inc(i);
          while (extra > 0) and (i <= n) do
            begin
              if (Byte(B[i]) and $C0) <> $80 then
                Exit(False);
              Inc(i);
              Dec(extra);
            end;
          if extra > 0 then
            Exit(False);
        end
      else if (c and $F0) = $E0 then
        Inc(i, 3)
      else if (c and $F8) = $F0 then
        Inc(i, 4)
      else
        Exit(False);
      if i > n + 1 then
        Exit(False);
    end;
end;

function DecodeTextBytes(const B: RawByteString): string;
var
  body: RawByteString;
begin
  if B = '' then
    Exit('');
  if (Length(B) >= 3) and (B[1] = #$EF) and (B[2] = #$BB) and (B[3] = #$BF) then
    begin
      body := Copy(B, 4, MaxInt);
      Exit(UTF8Decode(body));
    end;
  if LooksLikeUTF8(B) then
    Exit(UTF8Decode(B));
  // Not UTF-8: this is what a Chinese Excel or Notepad writes by default.
  Result := UTF8Decode(CP936ToUTF8(B));
end;

{ UTF-8 with BOM, CRLF, so Excel, Notepad and this demo all read it back the
  same way. Written byte by byte instead of through TStrings so the encoding is
  a decision, not a side effect of the platform. }
procedure WriteUTF8File(const FileName: string; const Text: string);
const
  BOM: array [0 .. 2] of Byte = ($EF, $BB, $BF);
var
  fs: TFileStream;
  body: RawByteString;
begin
  body := UTF8Encode(Text);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    fs.WriteBuffer(BOM[0], 3);
    if body <> '' then
      fs.WriteBuffer(body[1], Length(body));
  finally
    fs.Free;
  end;
end;

function SplitLines(const S: string): TStringArray;
var
  i, start, n: Integer;
  line: string;
begin
  Result := nil;
  n := 0;
  start := 1;
  for i := 1 to Length(S) do
    if S[i] = #10 then
      begin
        line := Copy(S, start, i - start);
        if (line <> '') and (line[Length(line)] = #13) then
          SetLength(line, Length(line) - 1);
        SetLength(Result, n + 1);
        Result[n] := line;
        Inc(n);
        start := i + 1;
      end;
  if start <= Length(S) then
    begin
      SetLength(Result, n + 1);
      Result[n] := Copy(S, start, MaxInt);
    end;
end;

{ The triage preset answers with ASCII option keys; the window speaks Chinese.
  The CSV keeps the same Chinese wording so an operator reads one language
  everywhere, while the raw key still goes to the run log for schema debugging. }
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

{ ------------------------------------------------------------------------- }
{  form                                                                      }
{ ------------------------------------------------------------------------- }

procedure TLayaBatchForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FReady := False;
  FAttachTried := False;
  FShotStage := 0;
  FStartTick := TickMs;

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
  FIDs := TStringList.Create;
  FTexts := TStringList.Create;

  InitGrid;
  LoadOrSeedCsv;

  Caption := FBaseName + '  -  工单队列批量分诊';
  lblSubtitle.Caption := '服务未连接 —— 先启动 laya（laya.cmd 或 python laya.py），再点【连接服务】';
  SetStatus('就绪');
  btnRun.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBatchForm.InitGrid;
var
  i: Integer;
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
  for i := 0 to High(COL_WIDTHS) do
    sgResults.ColWidths[i] := COL_WIDTHS[i];
end;

procedure TLayaBatchForm.LoadOrSeedCsv;
var
  i, skipped: Integer;
  fields: TStringList;
  raw: RawByteString;
  csvText: string;      // named csvText, not text: TControl.Text is a member here
  lines: TStringArray;
  line: string;
begin
  FIDs.Clear;
  FTexts.Clear;
  skipped := 0;

  if not FileExists(InputCsv) then
    begin
      csvText := '';
      for i := Low(SEED_CSV) to High(SEED_CSV) do
        csvText := csvText + SEED_CSV[i] + sLineBreak;
      WriteUTF8File(InputCsv, csvText);
      LogLine('input: 已写入示例工单队列 ' + ExtractFileName(InputCsv));
    end;

  fields := TStringList.Create;
  try
    csvText := '';
    if ReadWholeFile(InputCsv, raw) then
      csvText := DecodeTextBytes(raw);
    lines := SplitLines(csvText);
    for i := 0 to High(lines) do
      begin
        line := Trim(lines[i]);
        if line = '' then
          Continue;
        SplitCsvLine(line, fields);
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
    fields.Free;
  end;

  LogLine(Format('input: 从 %s 读入 %d 条工单',
    [ExtractFileName(InputCsv), FTexts.Count]));
  if skipped > 0 then
    LogLine(Format('input: 跳过 %d 行格式错误（每行需要 id 和正文两列）', [skipped]));
  if FTexts.Count = 0 then
    LogLine('input: 没有可用工单；把 id,正文 两列写进 CSV 再点【重载 CSV】');

  sgResults.RowCount := FTexts.Count + 1;
  for i := 0 to FTexts.Count - 1 do
    begin
      sgResults.Cells[0, i + 1] := FIDs[i];
      sgResults.Cells[1, i + 1] := '（未运行）';
    end;
  SetStatus(Format('%d 条工单就绪', [FTexts.Count]));
end;

procedure TLayaBatchForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  // The worker owns the client while it runs: let it land before the mesh is
  // torn down, and take the cover down so the screenshot is not all overlay.
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(60000);
    end;
  TLayaBusy.Hide(Self);
  SaveScreenshot;
  if FReady and (FClient <> nil) then
    begin
      // No bye: an emptied caller table starts the service's idle shutdown;
      // the stale entry ages out after CALLER_TTL_S.
      FClient.Disconnect;
      FReady := False;
      LogLine('mesh disconnected (no bye: the service keeps its idle grace)');
    end;
  // The service belongs to the operator: no StopService here.
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaBatchForm.FormDestroy(Sender: TObject);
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
  if FIDs <> nil then
    begin
      FIDs.Free;
      FIDs := nil;
    end;
  if FTexts <> nil then
    begin
      FTexts.Free;
      FTexts := nil;
    end;
  if FLog <> nil then
    begin
      FLog.Free;
      FLog := nil;
    end;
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

  FAttachTick := TickMs;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaBatchForm.ConnectService;
begin
  // Prepare the mesh only. Whether the service answers is settled by the attach
  // probe on the worker thread.
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      lblSubtitle.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      SetStatus('连接失败');
      Exit;
    end;
  LogLine('connected as ' + string(FClient.ServiceApp) + '@' + FClient.Endpoint);
end;

procedure TLayaBatchForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaBatchForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  btnConnect.Enabled := True;
  btnConnect.Caption := '重新连接';

  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      lblSubtitle.Caption := '服务未连接 —— 先启动 laya，再点【连接服务】';
      SetStatus('未连接');
      if FSelfTest then
        FShotStage := 3;          // give the timer the job of closing cleanly
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s', [TickMs - FAttachTick, FAttachMsg.Text]));
  FReady := True;
  btnRun.Enabled := True;
  lblSubtitle.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪，可以开始批量');
end;

procedure TLayaBatchForm.btnConnectClick(Sender: TObject);
begin
  if FReady then
    begin
      // No bye: see FormClose. Disconnect alone is enough to re-attach.
      FClient.Disconnect;
      FReady := False;
      btnRun.Enabled := False;
      btnConnect.Caption := '连接服务';
    end;
  AttachService;
end;

procedure TLayaBatchForm.btnReloadClick(Sender: TObject);
begin
  if FRunner.Busy then
    Exit;
  LoadOrSeedCsv;
end;

{ ------------------------------------------------------------------------- }
{  the batch                                                                 }
{ ------------------------------------------------------------------------- }

procedure TLayaBatchForm.btnRunClick(Sender: TObject);
begin
  if not FReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunBatch;
end;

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

  btnRun.Enabled := False;
  SetStatus(Format('正在一次批量判定 %d 条工单…', [FBatchStates.Count]));
  TLayaBusy.Show(Self, '正在计算…',
    Format('laya 正在一次判定 %d 条工单，请稍候', [FBatchStates.Count]));
  FRunner.Start(@BatchWork, @BatchDone);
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
  btnRun.Enabled := True;

  if FSelfTest then
    begin
      FBatchDoneTick := TickMs;
      FShotStage := 2;
    end;

  if FRunner.LastError <> '' then
    begin
      LogLine('batch raised: ' + FRunner.LastError);
      SetStatus('批量判定异常');
      FreeAndNil(FBatchStates);
      FreeAndNil(FQuestions);
      Exit;
    end;

  if not FBatch.Ok then
    begin
      LogLine('batch failed: ' + FBatch.ErrorCode.Text + ' / ' + FBatch.ErrorMessage.Text);
      SetStatus('批量判定失败：' + FBatch.ErrorMessage.Text);
      FreeAndNil(FBatchStates);
      FreeAndNil(FQuestions);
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
  sgResults.Invalidate;
  SetStatus(Format('已判定 %d 条，用时 %.0f ms', [shown, FBatch.ElapsedMS]));

  FreeAndNil(FBatchStates);
  FreeAndNil(FQuestions);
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
    WriteUTF8File(OutputCsv, sl.Text);
  finally
    sl.Free;
  end;
  LogLine('output: 已写出 ' + ExtractFileName(OutputCsv));
end;

{ ------------------------------------------------------------------------- }
{  events and helpers                                                        }
{ ------------------------------------------------------------------------- }

procedure TLayaBatchForm.TimerTick(Sender: TObject);
var
  elapsed: QWord;
begin
  FRunner.Tick;

  elapsed := TickMs - FStartTick;
  if (not FAttachTried) and (elapsed >= 200) then
    AttachService;

  if not FSelfTest then
    Exit;

  if FReady and (FShotStage = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotStage := 1;
      LogLine('selftest: running the queue');
      RunBatch;
      Exit;
    end;

  if (not FReady) and FAttachTried and (not FRunner.Busy) and (FShotStage = 0) and
     (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotStage := 3;
      LogLine('selftest: service not running, nothing to ask');
      LayaAuditLayout(Self, FBaseName, Constraints.MinWidth);
      LogLine('selftest: layout audit written');
      Close;
      Exit;
    end;

  if (FShotStage = 2) and (TickMs - FBatchDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotStage := 3;
      LogLine('selftest: closing');
      LayaAuditLayout(Self, FBaseName, Constraints.MinWidth);
      LogLine('selftest: layout audit written (' + FBaseName + '_wide.png / _narrow.png)');
      Close;
    end;
end;

procedure TLayaBatchForm.SaveScreenshot;
var
  fn: string;
begin
  fn := WorkDir + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot: ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot: FAILED');
end;

procedure TLayaBatchForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaBatchForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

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

end.
