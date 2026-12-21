unit _185_Laya_Confusion_LCL_Frm;
// ============================================================================
//  _185_Laya_Confusion_LCL - where does laya put its mistakes?
//  Lazarus / LCL port of S:\LayaPascal_Demo\_185_Laya_Confusion_VCL.
//
//  A single accuracy number hides everything a classifier does wrong. This
//  window asks laya for the intent of a labelled set (label|text), then builds
//  the table every machine-learning engineer reads first:
//
//      confusion matrix   rows = gold label, columns = what laya predicted
//      per class P/R/F1   precision, recall, F1 and support for each class
//      macro F1           the unweighted mean, so a dead class cannot hide
//      worst pair         the largest off-diagonal cell, named out loud
//
//  Files, all next to the exe (no absolute path anywhere):
//      <exe>_service.json / <exe>_data.csv
//      <exe>_run.log / <exe>_stats.csv
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, evaluate, audit, close.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils, Math,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager, Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TLayaSample = record
    Gold: string;
    Body: string;
  end;

  { Per class metrics. Support is the gold count, Predicted the column sum;
    both are needed because a class can be silent or loud in the predictions
    while its support stays the same. }
  TLayaClassMetric = record
    Key: string;
    Support: Integer;     // gold rows of this class
    Predicted: Integer;   // rows the model assigned to this class
    Hits: Integer;        // diagonal cell
    Precision: Double;
    Recall: Double;
    F1: Double;
  end;

  TLayaConfusionSummary = record
    Ready: Boolean;
    Total, Scored, Failed, Correct: Integer;
    Accuracy: Double;
    MacroF1: Double;
    WorstGold, WorstPred: Integer;   // indices of the largest off-diagonal cell
    WorstCount: Integer;
  end;

  TLayaConfusionForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    lblTableCaption: TLabel;
    mmoTable: TMemo;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    pnlLeft: TPanel;
    lblDataCaption: TLabel;
    mmoData: TMemo;
    lblService: TLabel;
    btnConnect: TButton;
    btnRun: TButton;
    pnlRight: TPanel;
    lblMatrixCaption: TLabel;
    imgMatrix: TImage;
    lblMatrixNote: TLabel;
    lblF1Caption: TLabel;
    imgF1: TImage;
    lblF1Note: TLabel;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure ChartResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;          // exe name without extension, used for all files
    FTimer: TTimer;             // start-up and self-test driver
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAutoRan: Boolean;          // the first evaluation runs itself
    FAutoPending: Boolean;      // auto run requested, waiting for the runner
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    FSamples: array of TLayaSample;
    FClasses: array of TLayaClassMetric;
    FMatrix: array of Double;     // row major, gold * Count + pred
    FPredKeys: array of string;   // prediction per row, for the audit csv
    FPredHit: array of Boolean;
    FSummary: TLayaConfusionSummary;
    { Slow half of the work: the attach probe and the batch behind the button.
      The window keeps painting while they run. }
    FRunner: TLayaRunner;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FMatrixW, FF1W: Integer;    // widths the charts were last painted at
    FRendering: Boolean;        // re-entry guard for the resize path
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadSamples;
    procedure BuildClassList;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure EvalWork;
    procedure EvalDone;
    function BuildQuestions: TZ_JsonObject;
    function ClassIndex(const Key: string): Integer;
    procedure RunEvaluation;
    procedure ComputeMetrics;
    procedure RenderAll;
    procedure DrawMatrixChart;
    procedure DrawF1Chart;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaConfusionForm: TLayaConfusionForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;   // ms after form show before the automatic run
  SELFTEST_SETTLE = 1600;      // ms the finished result stays on screen
  ATTACH_GIVE_UP_MS = 3000;    // selftest only: stop waiting for a dead service
  AUDIT_MIN_WIDTH = 1100;

  CLASS_COUNT = 6;
  CLASS_KEYS: array [0 .. CLASS_COUNT - 1] of string = ('refund', 'technical_help',
    'billing_question', 'information', 'cancellation', 'other');
  CLASS_CN: array [0 .. CLASS_COUNT - 1] of string = ('退款', '技术', '账单',
    '咨询', '取消', '其它');

  { The author's hand written evaluation set, shipped with the demo: 30 samples,
    five per class. A two line starter would light a single matrix cell and prove
    nothing about the classifier. The file is re-read on every start. }
  STARTER: array [0 .. 29] of string = (
    'refund|上个月同一天被扣了两次款，请把多扣的那笔退给我。',
    'refund|订单取消了，钱到现在还没退回来，麻烦尽快处理。',
    'refund|I was charged for the annual plan after I cancelled, please refund it.',
    'refund|收到货是坏的，我已经寄回，退款流程走到哪一步了？',
    'refund|试用期结束自动扣款了，我根本没同意，要求原路退回。',
    'technical_help|升级到 3.2 之后登录页一直转圈，日志里报 502。',
    'technical_help|调用接口返回 401，可 token 是五分钟前刚生成的。',
    'technical_help|Webhook 一直收不到推送，控制台显示重试 12 次全部失败。',
    'technical_help|客户端在 Windows 11 上启动就闪退，没有任何提示。',
    'technical_help|API 翻到第 3 页以后返回空数组，是不是后端有 bug？',
    'billing_question|这张发票的金额和合同差了两百块，是怎么算出来的？',
    'billing_question|我们买的是年付，为什么账单上写的是按月计费？',
    'billing_question|增值税专票怎么申请？需要提供哪些资料？',
    'billing_question|账单里的席位费和存储费分别对应什么？',
    'billing_question|上个月的账单比平时多了三倍，能给我一个明细吗？',
    'information|你们的团队版最多支持多少个成员？',
    'information|想问一下这个产品有没有离线部署的方案？',
    'information|支持哪些语言的 SDK？有 Go 的版本吗？',
    'information|数据保留多久？能不能设置自动清理？',
    'information|服务等级协议里承诺的可用性是多少？',
    'cancellation|账号不想续了，帮我关掉自动续费。',
    'cancellation|我们要整体迁移到别家，请把这个季度的订阅停掉。',
    'cancellation|试用到期就别扣款了，我不打算继续用。',
    'cancellation|麻烦取消我们团队五个席位里的三个。',
    'cancellation|合同到期后不再续签，需要走什么流程？',
    'other|昨天公众号那篇讲客服自动化的文章还有后续吗？',
    'other|想应聘贵公司的后端岗位，简历投哪个邮箱？',
    'other|我们想做一个联合市场活动，找谁对接？',
    'other|请问你们办公室的地址在哪里？想上门拜访。',
    'other|能不能送我们几张展会的门票？');

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

{ Short Chinese caption for a class key; unknown keys fall back to the key so a
  catalogue that grows still renders. }
function ClassCaption(const Key: string): string;
var
  i: Integer;
begin
  for i := 0 to CLASS_COUNT - 1 do
    if Key = CLASS_KEYS[i] then
      Exit(CLASS_CN[i]);
  Result := Key;
end;

// Pads a string to Width screen columns. A CJK glyph occupies two columns in
// every console font we use, so counting characters would leave the numeric
// columns of the table ragged.
function DispPad(const S: string; Width: Integer): string;
var
  i, w: Integer;
begin
  w := 0;
  for i := 1 to Length(S) do
    if Ord(S[i]) < 128 then
      Inc(w)
    else
      Inc(w, 2);
  if w >= Width then
    Exit(S);
  Result := S + StringOfChar(' ', Width - w);
end;

procedure TLayaConfusionForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FAutoRan := False;
  FAutoPending := False;
  FSummary.Ready := False;
  FRendering := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  混淆矩阵';
  lblService.Caption := '服务：尚未检查';
  lblMatrixNote.Caption := '尚未运行：连接服务后点【运行评估】。';
  lblF1Note.Caption := '';
  mmoTable.Lines.Clear;
  mmoLog.Lines.Clear;

  LoadSamples;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName +
    '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_('laya root  : ' + FConfig.Root + '  (pid/log only)');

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

procedure TLayaConfusionForm.LoadSamples;
var
  fn, raw, line, gold: string;
  sl: TStringList;
  i, p: Integer;

  procedure AddSample(const G, T: string);
  begin
    SetLength(FSamples, Length(FSamples) + 1);
    FSamples[High(FSamples)].Gold := G;
    FSamples[High(FSamples)].Body := T;
  end;

begin
  SetLength(FSamples, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.Add('# label|text   label is one of refund / technical_help / billing_question /');
        sl.Add('# information / cancellation / other. 30 hand written samples, five per class.');
        sl.Add('# Edit freely: the demo rebuilds the class list from whatever labels it finds.');
        for i := Low(STARTER) to High(STARTER) do
          sl.Add(STARTER[i]);
        LayaWriteUtf8File(fn, sl.Text);
      finally
        sl.Free;
      end;
      FLog.Write_('data       : starter file written to ' + ExtractFileName(fn));
    end;

  raw := LayaReadTextFile(fn);
  sl := TStringList.Create;
  try
    sl.Text := raw;
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        p := Pos('|', line);
        if p < 2 then
          Continue;
        gold := Trim(Copy(line, 1, p - 1));
        if gold = '' then
          Continue;
        AddSample(gold, Trim(Copy(line, p + 1, Length(line) - p)));
      end;
  finally
    sl.Free;
  end;

  BuildClassList;
  FLog.Write_(Format('data       : %d labelled samples, %d classes',
    [Length(FSamples), Length(FClasses)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add('共 ' + IntToStr(Length(FSamples)) + ' 条：');
  for i := 0 to High(FSamples) do
    mmoData.Lines.Add(Format('%2d %-6s %s', [i + 1, ClassCaption(FSamples[i].Gold),
      FSamples[i].Body]));
end;

{ The class list is whatever the csv actually contains, in csv order, capped at
  the six keys the question set offers. Building it from the data instead of the
  constant means a typo in a label shows up as its own row rather than being
  silently dropped into 'other'. }
procedure TLayaConfusionForm.BuildClassList;
var
  i: Integer;
begin
  SetLength(FClasses, 0);
  for i := 0 to High(FSamples) do
    if ClassIndex(FSamples[i].Gold) < 0 then
      begin
        SetLength(FClasses, Length(FClasses) + 1);
        FClasses[High(FClasses)].Key := FSamples[i].Gold;
      end;
end;

function TLayaConfusionForm.ClassIndex(const Key: string): Integer;
var
  i: Integer;
begin
  for i := 0 to High(FClasses) do
    if FClasses[i].Key = Key then
      Exit(i);
  Result := -1;
end;

procedure TLayaConfusionForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaConfusionForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaConfusionForm.AttachService;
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

procedure TLayaConfusionForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaConfusionForm.AttachDone;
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
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以运行评测');

  // An empty board on a working service reads as "broken", so the first run is
  // automatic. Deferred to the timer: this callback may still run inside the
  // runner that just finished.
  if not FAutoRan then
    begin
      FAutoRan := True;
      FAutoPending := True;
    end;
end;

procedure TLayaConfusionForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      // No bye: an emptied caller table starts the service's idle shutdown.
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

function TLayaConfusionForm.BuildQuestions: TZ_JsonObject;
var
  q: TZ_JsonObject;
begin
  // Only the intent question: the evaluation calls the service once per sample,
  // so extra questions would multiply the cost of a window that only needs one
  // prediction per row. The six options must cover every key the csv can hold.
  Result := TZ_JsonObject.Create;
  q := LayaAddChoice(Result, 'intent',
    'Which intent does the customer show in `message`?');
  LayaChoiceOption(q, 'refund', 'money returned or a duplicate charge reversed');
  LayaChoiceOption(q, 'technical_help', 'a bug, outage or integration problem');
  LayaChoiceOption(q, 'billing_question', 'a question about an invoice, plan or payment');
  LayaChoiceOption(q, 'information', 'general information, pricing or how-to');
  LayaChoiceOption(q, 'cancellation', 'wants to cancel, downgrade or stop paying');
  LayaChoiceOption(q, 'other', 'none of the other options fits');
end;

procedure TLayaConfusionForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunEvaluation;
end;

{ Ask laya for every sample, fill the matrix, then let ComputeMetrics derive all
  the per class numbers from it. Keeping the matrix as the single source means
  the table, the heat chart and F1 bars cannot drift apart. }
procedure TLayaConfusionForm.RunEvaluation;
var
  i: Integer;
begin
  if Length(FSamples) = 0 then
    begin
      SetStatus('评测集为空：请检查 ' + FBaseName + '_data.csv');
      Exit;
    end;
  if FRunner.Busy then
    begin
      FAutoPending := True;
      Exit;
    end;

  Screen.Cursor := crHourGlass;
  btnRun.Enabled := False;
  btnConnect.Enabled := False;
  SetStatus('正在批量询问 laya…');

  // The rows and the question set are cheap to build and belong to the window
  // thread; the round trip that costs seconds runs on the runner.
  FQuestions := BuildQuestions;
  FStates := TStringList.Create;
  for i := 0 to High(FSamples) do
    FStates.Add(FSamples[i].Body);

  TLayaBusy.Show(Self, '正在计算…', '正在批量询问 laya…');
  FRunner.Start(@EvalWork, @EvalDone);
end;

procedure TLayaConfusionForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'message');
end;

procedure TLayaConfusionForm.EvalDone;
var
  res: TLayaResult;
  a: TLayaAnswer;
  i, gi, pi, okCount, n: Integer;
  rowPred: array of string;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);
  if FSelfTest then
    begin
      FRunDoneTick := TickMs;
      FShotTick := 2;
    end;

  try
    LogLine(Format('batch returned in %d ms: ok=%s count=%d succeeded=%d',
      [FRunner.LastElapsedMS, BoolToStr(FBatch.Ok, True), FBatch.Count,
      FBatch.Succeeded]));
    if not FBatch.Ok then
      begin
        LogLine('batch failed: ' + FBatch.ErrorMessage.Text);
        SetStatus('批量调用失败：' + FBatch.ErrorMessage.Text);
        Exit;
      end;

    n := Length(FClasses);
    SetLength(FMatrix, n * n);
    for i := 0 to High(FMatrix) do
      FMatrix[i] := 0;
    SetLength(FPredKeys, Length(FSamples));
    SetLength(FPredHit, Length(FSamples));
    SetLength(rowPred, Length(FSamples));
    for i := 0 to High(FSamples) do
      rowPred[i] := '';

    okCount := 0;
    for i := 0 to High(FSamples) do
      begin
        if i >= FBatch.Count then
          Continue;
        res := FBatch.Item(i);
        if not res.Ok then
          begin
            LogLine(Format('row %d failed: %s', [i + 1, res.ErrorMessage.Text]));
            Continue;
          end;

        a := res.Answer('intent');
        rowPred[i] := a.Choice.Text;
        FPredKeys[i] := rowPred[i];
        gi := ClassIndex(FSamples[i].Gold);
        pi := ClassIndex(rowPred[i]);
        // A prediction outside the label set ('' for an abstain, or a key the
        // service invented) is counted in Failed, not folded into 'other':
        // inventing a class would flatter the diagonal.
        if (gi < 0) or (pi < 0) then
          begin
            FPredHit[i] := False;
            LogLine(Format('row %d: prediction "%s" is not a known class',
              [i + 1, rowPred[i]]));
            Continue;
          end;

        FMatrix[gi * n + pi] := FMatrix[gi * n + pi] + 1;
        FPredHit[i] := gi = pi;
        Inc(okCount);
      end;

    if okCount = 0 then
      begin
        SetStatus('没有任何一条成功，无法统计');
        Exit;
      end;

    ComputeMetrics;
    SaveStatsCsv;
    RenderAll;
    SetStatus(Format('完成：%d 条，准确率 %.1f%%，macro-F1 %.3f',
      [FSummary.Scored, FSummary.Accuracy * 100, FSummary.MacroF1]));
  finally
    btnConnect.Enabled := True;
    btnRun.Enabled := FServiceReady;
    Screen.Cursor := crDefault;
  end;
end;

procedure TLayaConfusionForm.ComputeMetrics;
var
  i, n, colSum, gi, pi, total: Integer;
  sumF1: Double;
begin
  n := Length(FClasses);
  if n = 0 then
    Exit;

  FSummary.Correct := 0;
  FSummary.WorstCount := 0;
  FSummary.WorstGold := 0;
  FSummary.WorstPred := 0;

  for i := 0 to n - 1 do
    begin
      colSum := 0;
      for gi := 0 to n - 1 do
        colSum := colSum + Trunc(FMatrix[gi * n + i]);
      FClasses[i].Predicted := colSum;
    end;

  sumF1 := 0;
  for i := 0 to n - 1 do
    begin
      gi := 0;
      for pi := 0 to n - 1 do
        gi := gi + Trunc(FMatrix[i * n + pi]);
      FClasses[i].Support := gi;
      FClasses[i].Hits := Trunc(FMatrix[i * n + i]);
      Inc(FSummary.Correct, FClasses[i].Hits);

      if FClasses[i].Predicted > 0 then
        FClasses[i].Precision := FClasses[i].Hits / FClasses[i].Predicted
      else
        FClasses[i].Precision := 0;
      if FClasses[i].Support > 0 then
        FClasses[i].Recall := FClasses[i].Hits / FClasses[i].Support
      else
        FClasses[i].Recall := 0;

      // Harmonic mean, guarded: an all zero class is 0, not a division by zero.
      if (FClasses[i].Precision + FClasses[i].Recall) > 0 then
        FClasses[i].F1 := 2 * FClasses[i].Precision * FClasses[i].Recall /
          (FClasses[i].Precision + FClasses[i].Recall)
      else
        FClasses[i].F1 := 0;
      sumF1 := sumF1 + FClasses[i].F1;
    end;

  FSummary.MacroF1 := sumF1 / n;
  FSummary.Ready := True;
  FSummary.Total := Length(FSamples);

  // Scored = the sum of every cell: rows that were answered with a known class
  // on both sides. Deriving it from the matrix keeps it consistent with every
  // percentage on screen.
  total := 0;
  for i := 0 to High(FMatrix) do
    total := total + Trunc(FMatrix[i]);
  FSummary.Scored := total;
  FSummary.Failed := Length(FSamples) - FSummary.Scored;
  FSummary.Accuracy := FSummary.Correct / Max(1, FSummary.Scored);

  // Worst pair: the biggest off-diagonal cell, i.e. the mistake laya repeats.
  for gi := 0 to n - 1 do
    for pi := 0 to n - 1 do
      if (gi <> pi) and (Trunc(FMatrix[gi * n + pi]) > FSummary.WorstCount) then
        begin
          FSummary.WorstCount := Trunc(FMatrix[gi * n + pi]);
          FSummary.WorstGold := gi;
          FSummary.WorstPred := pi;
        end;

  LogLine(Format('metrics: n=%d acc=%.4f macroF1=%.4f',
    [FSummary.Scored, FSummary.Accuracy, FSummary.MacroF1]));
end;

procedure TLayaConfusionForm.RenderAll;
var
  i, n: Integer;
  sl: TStringList;
  liveCol, liveRow: Integer;
  collapsed: Boolean;
begin
  if not FSummary.Ready then
    Exit;
  if FRendering then
    Exit;
  FRendering := True;
  try
    DrawMatrixChart;
    DrawF1Chart;

    n := Length(FClasses);
    sl := TStringList.Create;
    try
      // ASCII first, Chinese name last: the console font substitutes CJK glyphs
      // with a fallback face whose advance is not a whole number of ASCII cells,
      // so any Chinese text inside an aligned column shifts every number after it.
      sl.Add(DispPad('class', 20) + '  support  predicted  hits  precision  recall     f1  name');
      for i := 0 to n - 1 do
        sl.Add(DispPad(FClasses[i].Key, 20)
          + Format('%9d  %9d  %4d  %9.3f  %7.3f  %5.3f  %s',
          [FClasses[i].Support, FClasses[i].Predicted, FClasses[i].Hits,
          FClasses[i].Precision, FClasses[i].Recall, FClasses[i].F1,
          ClassCaption(FClasses[i].Key)]));
      sl.Add('');
      sl.Add(Format('样本 %d 条，命中 %d 条，准确率 %.1f%%（随机基线 %.1f%%）',
        [FSummary.Scored, FSummary.Correct, FSummary.Accuracy * 100, 100 / Max(1, n)]));
      sl.Add(Format('macro-F1 %.3f   （各类 F1 的算术平均，死掉的类别也计入）',
        [FSummary.MacroF1]));
      if FSummary.WorstCount > 0 then
        sl.Add(Format('最易混淆对：真实「%s」被判成「%s」，共 %d 条',
          [ClassCaption(FClasses[FSummary.WorstGold].Key),
          ClassCaption(FClasses[FSummary.WorstPred].Key), FSummary.WorstCount]))
      else
        sl.Add('没有发生任何跨类误判（对角之外全为 0）');
      if FSummary.Failed > 0 then
        sl.Add(Format('失败 %d 条，未计入矩阵', [FSummary.Failed]));
      mmoTable.Lines.Assign(sl);
    finally
      sl.Free;
    end;

    // Collapse detection: one column holding most predictions means the model
    // answers with a constant, and every other class has zero recall by
    // construction. Say that in one sentence instead of leaving it to be deduced.
    liveCol := 0;
    liveRow := 0;
    for i := 0 to n - 1 do
      begin
        if FClasses[i].Predicted > FSummary.Scored div 2 then
          liveCol := i + 1;
        if FClasses[i].Support > FSummary.Scored div 2 then
          liveRow := i + 1;
      end;
    collapsed := liveCol > 0;

    lblMatrixNote.Caption :=
      '行 = 真实标签，列 = 预测标签（顺序：退款 / 技术 / 账单 / 咨询 / 取消 / 其它）。'
      + '格越亮表示落在该格的样本越多，对角线越亮越好。';

    if collapsed then
      lblF1Note.Caption := Format(
        '预测塌缩：%d%% 以上的样本都被判成同一个类，其余类召回为 0，macro-F1 只有 %.3f。'
        + '这种单列分布说明模型没有在做区分，矩阵本身就把它暴露出来了。',
        [100 * FClasses[liveCol - 1].Predicted div Max(1, FSummary.Scored), FSummary.MacroF1])
    else if FSummary.Accuracy <= (1 / Max(1, n)) * 1.25 then
      lblF1Note.Caption := Format(
        '准确率 %.1f%% 接近 %d 选 1 的随机水平（%.1f%%）：预测分散但基本不对，'
        + '看最易混淆对那几格才是重点。',
        [FSummary.Accuracy * 100, n, 100 / Max(1, n)])
    else
      lblF1Note.Caption := Format(
        '准确率 %.1f%%，macro-F1 %.3f。低于 0.5 的类（见 F1 柱状图）就是下一步该补数据或补提示词的地方。',
        [FSummary.Accuracy * 100, FSummary.MacroF1]);
  finally
    FRendering := False;
  end;
end;

{ Heat map plus axis text. LayaDrawMatrix paints the cells; the labels are drawn
  with the LCL canvas on top of the same bitmap. In LCL a TImage has no backing
  surface until a picture is assigned, so the whole card is composed in a
  TBitmap and handed over as one picture - drawing straight onto TImage.Canvas
  would be thrown away by the next repaint. }
procedure TLayaConfusionForm.DrawMatrixChart;
var
  mr: TMRaster;
  th: TLayaDrawTheme;
  bmp: TBitmap;
  n, mx0, my0, cellW, cellH, i, k, x, y: Integer;
  s: string;
  ch: Integer;
begin
  n := Length(FClasses);
  if (n = 0) or (imgMatrix.Width < 80) or (imgMatrix.Height < 60) then
    Exit;

  mx0 := 74;
  my0 := 48;
  cellW := imgMatrix.Width - mx0 - 8;
  cellH := imgMatrix.Height - my0 - 8;
  if (cellW < 20) or (cellH < 20) then
    Exit;

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgMatrix.Width, imgMatrix.Height);
    // Dark plate first: a white margin around a dark raster looks like a bug.
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    th := LayaDrawTheme;
    mr := LayaDrawMatrix(FMatrix, n, n, cellW, cellH, th);
    try
      LayaDrawRaster(bmp.Canvas, mr, Rect(mx0, my0, mx0 + cellW, my0 + cellH));
    finally
      mr.Free;
    end;

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -12;   // 9 pt, fits the 74 px label gutter
    bmp.Canvas.Font.Color := RGBToColor(190, 200, 214);

    // Row labels, right aligned against the matrix.
    for i := 0 to n - 1 do
      begin
        s := ClassCaption(FClasses[i].Key);
        y := my0 + (i * cellH) div n + (cellH div n) div 2 - 8;
        x := mx0 - 6 - bmp.Canvas.TextWidth(s);
        if x < 2 then
          x := 2;
        bmp.Canvas.TextOut(x, y, s);
      end;

    // Column labels, one character per line, centred over the column.
    for i := 0 to n - 1 do
      begin
        s := ClassCaption(FClasses[i].Key);
        x := mx0 + (i * cellW) div n + (cellW div n) div 2 - 6;
        y := my0 - 6 - 15 * Length(s);
        if y < 2 then
          y := 2;
        for k := 1 to Length(s) do
          begin
            ch := bmp.Canvas.TextWidth(Copy(s, k, 1));
            bmp.Canvas.TextOut(x + (12 - ch) div 2, y + 15 * (k - 1),
              Copy(s, k, 1));
          end;
      end;

    bmp.Canvas.Brush.Style := bsSolid;
    imgMatrix.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
  FMatrixW := imgMatrix.Width;
end;

{ Per class F1 as bars. LayaDrawHistogram normalises to the tallest column, so a
  class at 0 shows a 2 px stub: visible as "this class never fires" without
  pretending to be a real value. }
procedure TLayaConfusionForm.DrawF1Chart;
var
  bars: TLayaBarArray;
  mr: TMRaster;
  th: TLayaDrawTheme;
  bmp: TBitmap;
  i, n, cw, base: Integer;
begin
  n := Length(FClasses);
  if (n = 0) or (imgF1.Width < 40) or (imgF1.Height < 24) then
    Exit;

  SetLength(bars, n);
  for i := 0 to n - 1 do
    begin
      bars[i].Label_ := TPascalString(FClasses[i].Key);
      bars[i].Value := FClasses[i].F1;
    end;

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgF1.Width, imgF1.Height);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    th := LayaDrawTheme;
    mr := LayaDrawHistogram(bars, imgF1.Width, imgF1.Height, th);
    try
      LayaDrawRaster(bmp.Canvas, mr, Rect(0, 0, imgF1.Width, imgF1.Height));
    finally
      mr.Free;
    end;

    // Class names under the bars. The strip the histogram reserves below its
    // baseline is 1/8 of the height, so the label has to be small to clear the
    // border; the 2 px stub of a zero class stays visible.
    base := imgF1.Height - 1 - (imgF1.Height div 8);
    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -11;   // 8 pt
    bmp.Canvas.Font.Color := RGBToColor(190, 200, 214);
    for i := 0 to n - 1 do
      begin
        cw := imgF1.Width div n;
        bmp.Canvas.TextOut(i * cw + 4, base + 1,
          ClassCaption(FClasses[i].Key) + ' ' + Format('%.2f', [FClasses[i].F1]));
      end;
    bmp.Canvas.Brush.Style := bsSolid;
    imgF1.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
  FF1W := imgF1.Width;
end;

procedure TLayaConfusionForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i, k, n: Integer;
  row, header: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  n := Length(FClasses);
  sl := TStringList.Create;
  try
    sl.Add('# summary');
    sl.Add('total,scored,failed,correct,accuracy,macro_f1,worst_gold,worst_pred,worst_count');
    sl.Add(Format('%d,%d,%d,%d,%.4f,%.4f,%s,%s,%d',
      [FSummary.Total, FSummary.Scored, FSummary.Failed, FSummary.Correct,
      FSummary.Accuracy, FSummary.MacroF1,
      FClasses[FSummary.WorstGold].Key, FClasses[FSummary.WorstPred].Key,
      FSummary.WorstCount]));
    sl.Add('');
    sl.Add('# classes, in matrix order');
    sl.Add('key,display,support');
    for i := 0 to n - 1 do
      sl.Add(Format('%s,%s,%d',
        [FClasses[i].Key, ClassCaption(FClasses[i].Key), FClasses[i].Support]));
    sl.Add('');
    sl.Add('# confusion matrix, rows = gold, columns = predicted');
    header := 'gold\pred';
    for k := 0 to n - 1 do
      header := header + ',' + FClasses[k].Key;
    sl.Add(header);
    for i := 0 to n - 1 do
      begin
        row := FClasses[i].Key;
        for k := 0 to n - 1 do
          row := row + ',' + IntToStr(Trunc(FMatrix[i * n + k]));
        sl.Add(row);
      end;
    sl.Add('');
    sl.Add('# per class');
    sl.Add('class,support,predicted,hits,precision,recall,f1');
    for i := 0 to n - 1 do
      sl.Add(Format('%s,%d,%d,%d,%.4f,%.4f,%.4f',
        [FClasses[i].Key, FClasses[i].Support, FClasses[i].Predicted,
        FClasses[i].Hits, FClasses[i].Precision, FClasses[i].Recall,
        FClasses[i].F1]));
    sl.Add('');
    sl.Add('# per sample');
    sl.Add('index,gold,predicted,hit');
    for i := 0 to High(FSamples) do
      if i <= High(FPredKeys) then
        sl.Add(Format('%d,%s,%s,%d', [i + 1, FSamples[i].Gold, FPredKeys[i],
          Ord(FPredHit[i])]));

    // Written as UTF-8 with a BOM: the class column carries Chinese names and
    // Excel plus every Windows text tool needs the BOM to pick the right code
    // page. The bridge helper writes exactly that, with CRLF line endings.
    LayaWriteUtf8File(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaConfusionForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaConfusionForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaConfusionForm.TimerTick(Sender: TObject);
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
      RunEvaluation;
      Exit;
    end;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) and
     (not FRunner.Busy) then
    begin
      FShotTick := 1;
      LogLine('selftest: running evaluation');
      RunEvaluation;
      Exit;
    end;

  if (not FServiceReady) and FAttachTried and (not FRunner.Busy) and (FShotTick = 0)
    and (elapsed >= ATTACH_GIVE_UP_MS) then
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

{ The charts are bitmaps sized to the TImage, so a resized window must repaint
  them; otherwise a maximised window shows a small picture in the corner. The
  handlers sit on the images because LCL fires TForm.OnResize before anchored
  children are sized. }
procedure TLayaConfusionForm.ChartResize(Sender: TObject);
begin
  if not FSummary.Ready then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FMatrixW = imgMatrix.Width) and (FF1W = imgF1.Width) then
    Exit;
  RenderAll;
end;

procedure TLayaConfusionForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaConfusionForm.FormDestroy(Sender: TObject);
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
