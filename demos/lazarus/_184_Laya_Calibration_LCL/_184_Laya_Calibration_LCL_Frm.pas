unit _184_Laya_Calibration_LCL_Frm;
// ============================================================================
//  _184_Laya_Calibration_LCL - is laya's confidence worth believing?
//  Lazarus / LCL port of S:\LayaPascal_Demo\_184_Laya_Calibration_VCL.
//
//  A statistics window, not a chat window. It reads a labelled evaluation set
//  (label|text, one sample per line, 1 = the property is present, 0 = it is
//  not), asks laya for the probability of that property on every line, then
//  compares what the model claims with what actually happens:
//
//      stated confidence   max(p, 1-p), the value the model acts on
//      hit                 1 when the thresholded answer equals the gold label
//
//  Everything on screen is derived from that comparison:
//      reliability diagram, ECE, Brier, LogLoss, confidence histogram
//
//  Why a noul question and not a choice: the native checkpoint answers choice
//  questions with the first option almost regardless of the text (measured, see
//  _185 from the confusion side). Its noul probability does track the text, so
//  that is the number worth calibrating.
//
//  Files, all next to the exe (no absolute path anywhere):
//      <exe>_service.json   endpoint, editable
//      <exe>_data.csv       evaluation set, editable
//      <exe>_run.log        event log
//      <exe>_stats.csv      per bucket + per sample evidence
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, run the calibration, audit, close.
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
  { One labelled row of the evaluation set. The separator is '|' rather than a
    comma because the texts are Chinese sentences that happily contain commas. }
  TLayaSample = record
    Gold: Integer;   // 1 = property present, 0 = absent
    Body: string;
  end;

  { One reliability bucket, covering [Index/10, +0.1). Only Count, Hits and
    ConfSum are stored: every statistic on screen derives from these three
    numbers, so the table and the diagram can never disagree. }
  TLayaCalibBin = record
    Count: Integer;
    Hits: Integer;
    ConfSum: Double;
  end;

  { Everything the charts need, filled by one batch run. }
  TLayaCalibSummary = record
    Ready: Boolean;
    Total: Integer;        // rows in the csv
    Scored: Integer;       // rows laya answered
    Failed: Integer;       // rows the service refused
    Positives: Integer;    // gold = 1 count, needed for the majority baseline
    Correct: Integer;      // thresholded answer = gold label
    MeanConf: Double;
    Accuracy: Double;
    BaseRate: Double;      // share of positives, the trivial "always yes" score
    Ece: Double;
    Brier: Double;
    LogLoss: Double;
    WorstLo: Double;       // bucket with the largest |accuracy - confidence|
    WorstGap: Double;
  end;

  TLayaCalibForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    lblBinsCaption: TLabel;
    mmoBins: TMemo;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    pnlLeft: TPanel;
    lblDataCaption: TLabel;
    mmoData: TMemo;
    lblService: TLabel;
    btnConnect: TButton;
    btnRun: TButton;
    pnlRight: TPanel;
    lblRelCaption: TLabel;
    imgReliability: TImage;
    lblRelNote: TLabel;
    lblHistCaption: TLabel;
    imgHistogram: TImage;
    lblHistNote: TLabel;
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
    FAutoRan: Boolean;          // the first calibration runs itself
    FAutoPending: Boolean;      // auto run requested, waiting for the runner
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    FSamples: array of TLayaSample;
    FBins: array [0 .. 9] of TLayaCalibBin;
    FSummary: TLayaCalibSummary;
    { Per row evidence, kept so stats.csv can be audited row by row. A summary
      that says "accuracy 61%" is worthless without the predictions behind it. }
    FRowP: array of Double;
    FRowConf: array of Double;
    FRowHit: array of Boolean;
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
    FRelW, FHistW: Integer;     // widths the charts were last painted at
    FRendering: Boolean;        // re-entry guard for the resize path
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadSamples;
    procedure ClearBins;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure EvalWork;
    procedure EvalDone;
    function BuildQuestions: TZ_JsonObject;
    procedure RunCalibration;
    procedure RenderAll;
    procedure DrawReliability;
    procedure DrawHistogram;
    function BinCaption(Index: Integer): string;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaCalibForm: TLayaCalibForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;   // ms after form show before the automatic run
  SELFTEST_SETTLE = 1600;      // ms the finished result stays on screen
  ATTACH_GIVE_UP_MS = 3000;    // selftest only: stop waiting for a dead service
  AUDIT_MIN_WIDTH = 1100;

  { The decision threshold the demo scores against. 0.5 is the conventional cut;
    a threshold demo (_186) is the place to explore other values. }
  DECISION_CUT = 0.5;

  { The author's hand written evaluation set, shipped with the demo so a fresh
    copy of the folder can produce a real reliability diagram. Two samples would
    put one marker on the chart and prove nothing; these 36 fill several
    confidence buckets. The file is re-read on every start, so a reader can
    replace it with their own labelled data. }
  STARTER: array [0 .. 35] of string = (
    '1|这已经是第三次了，你们到底有没有人管事？太离谱了。',
    '0|请问发票大概什么时候能开出来？谢谢。',
    '1|你们的客服是机器人吧？说了半天一句人话都没有，气死我了。',
    '0|想确认一下团队版的席位是怎么计费的。',
    '1|再不给个说法我就去投诉，别逼我发到网上去。',
    '0|我这边配置好了，测试通过，感谢支持。',
    '1|我已经忍了很久了，你们这种服务态度简直垃圾。',
    '0|麻烦帮我看一下这个月的账单明细，谢谢。',
    '1|三天了没人回我，收了钱就装死是吧？',
    '0|下周三我们有演示，能不能提前给一份操作文档？',
    '1|这破系统天天崩，我花钱是来受气的？',
    '0|请问数据导出支持 CSV 格式吗？',
    '1|你们是不是把我的数据弄丢了？给个明确答复，别糊弄我。',
    '0|我已经按文档操作了，目前运行正常，有问题再联系你们。',
    '1|我付了全款却告诉我没货，这不是骗人吗？',
    '0|想了解一下有没有面向教育机构的优惠。',
    '1|别再给我发模板回复了，我要真人，立刻！',
    '0|麻烦把合同模板发我一份，我这边走流程。',
    '1|上个月就反映过，到现在一点变化都没有，你们把客户当什么？',
    '0|我们打算下季度扩容，先问下价格区间。',
    '1|我真是服了，一个退款能拖一个月，你们效率能不能高一点？',
    '0|收到更新通知了，升级需要注意什么？',
    '1|你们销售答应的功能一个都没有，这就是明摆着骗签合同。',
    '0|请问周末的技术支持是几点到几点？',
    '1|我警告你们，再有下一次我直接走法律程序。',
    '0|我这边账号换人了，需要变更一下管理员。',
    '1|这个 bug 报了三遍还在，你们到底有没有在修？',
    '0|谢谢，问题已经解决了，效率很高。',
    '1|客户电话打不通，邮件不回，你们是跑路了吗？',
    '0|想咨询一下 API 的调用频率上限是多少。',
    '1|这么简单的事都做不好，我真的无话可说了。',
    '0|麻烦确认下发票抬头写成公司全称可以吗？',
    '1|你们扣我钱的时候挺快，退钱的时候就这么难？',
    '0|我们是新客户，想约一次产品介绍。',
    '1|别再解释了，解释就是掩饰，我只要结果。',
    '0|请问你们支持私有化部署的报价方式吗？');

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

procedure TLayaCalibForm.FormCreate(Sender: TObject);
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

  Caption := FBaseName + '  -  置信度校准';
  lblService.Caption := '服务：尚未检查';
  lblRelNote.Caption := '尚未运行：连接服务后点【运行校准】。';
  lblHistNote.Caption := '';
  mmoBins.Lines.Clear;
  mmoLog.Lines.Clear;

  ClearBins;
  LoadSamples;
  ShowHint := False;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName +
    '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_('config py  : ' + FConfig.Python + '  (logged only, never launched)');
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

{ Load the evaluation set from <exe>_data.csv.

  Format: one sample per line, "label|text" with label 0 or 1. Blank lines and
  lines starting with '#' are ignored, which keeps a hand annotated file
  editable in place. A starter set is written when the file is missing so the
  demo is runnable in a fresh directory. }
procedure TLayaCalibForm.LoadSamples;
var
  fn, raw, line, gold: string;
  sl: TStringList;
  i, p, g: Integer;

  procedure AddSample(const G: Integer; const T: string);
  begin
    SetLength(FSamples, Length(FSamples) + 1);
    FSamples[High(FSamples)].Gold := G;
    FSamples[High(FSamples)].Body := Trim(T);
  end;

begin
  SetLength(FSamples, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.Add('# label|text   label 1 = angry or hostile, 0 = calm');
        sl.Add('# 36 hand written samples, 18 per side. Edit freely: the demo');
        sl.Add('# re-reads this file on every start-up.');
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
        g := StrToIntDef(gold, -1);
        if (g <> 0) and (g <> 1) then
          Continue;
        AddSample(g, Copy(line, p + 1, Length(line) - p));
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d labelled samples from %s',
    [Length(FSamples), ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add('共 ' + IntToStr(Length(FSamples)) + ' 条：');
  for i := 0 to High(FSamples) do
    mmoData.Lines.Add(Format('%2d %-4s %s', [i + 1,
      IfThen(FSamples[i].Gold = 1, '怒', '平'), FSamples[i].Body]));
end;

procedure TLayaCalibForm.ClearBins;
var
  i: Integer;
begin
  for i := 0 to 9 do
    begin
      FBins[i].Count := 0;
      FBins[i].Hits := 0;
      FBins[i].ConfSum := 0;
    end;
end;

procedure TLayaCalibForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaCalibForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaCalibForm.AttachService;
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

procedure TLayaCalibForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaCalibForm.AttachDone;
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
  SetStatus('服务就绪，可以运行校准');

  // An empty board on a working service reads as "broken", so the first run is
  // automatic. Deferred to the timer: this callback may still run inside the
  // runner that just finished.
  if not FAutoRan then
    begin
      FAutoRan := True;
      FAutoPending := True;
    end;
end;

procedure TLayaCalibForm.btnConnectClick(Sender: TObject);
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

function TLayaCalibForm.BuildQuestions: TZ_JsonObject;
begin
  // One noul question. A noul answer is a single probability, which is exactly
  // the object this window calibrates; a choice set would add options this
  // checkpoint cannot separate (see the unit header).
  Result := TZ_JsonObject.Create;
  LayaAddNoul(Result, 'angry', 'Is the writer angry or hostile in `message`?');
end;

procedure TLayaCalibForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunCalibration;
end;

{ Ask laya for every sample, then fold the answers into the calibration table.

  Three numbers per row matter here:
    p      the noul probability, the value the diagram puts on the X axis
    stated max(p, 1-p): the confidence the model effectively acts on
    hit    1 when the thresholded answer equals the gold label

  A row that the service refused is counted in Failed and excluded from every
  statistic, so a partial outage cannot silently flatter the model. }
procedure TLayaCalibForm.RunCalibration;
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

procedure TLayaCalibForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'message');
end;

procedure TLayaCalibForm.EvalDone;
var
  res: TLayaResult;
  a: TLayaAnswer;
  i, okCount, correct, positives, b: Integer;
  p, stated, acc, gap, sumConf, sumBrier, sumLog, ece: Double;
  pred, truth: Integer;
  cnts: array [0 .. 9] of Integer;
  hits: array [0 .. 9] of Integer;
  confs: array [0 .. 9] of Double;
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

    ClearBins;
    for i := 0 to 9 do
      begin
        cnts[i] := 0;
        hits[i] := 0;
        confs[i] := 0;
      end;

    okCount := 0;
    correct := 0;
    positives := 0;
    sumConf := 0;
    sumBrier := 0;
    sumLog := 0;

    SetLength(FRowP, Length(FSamples));
    SetLength(FRowConf, Length(FSamples));
    SetLength(FRowHit, Length(FSamples));
    for i := 0 to High(FSamples) do
      begin
        FRowP[i] := 0;
        FRowConf[i] := 0;
        FRowHit[i] := False;
      end;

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

        a := res.Answer('angry');
        if not a.HasNoul then
          begin
            LogLine(Format('row %d: no noul in the answer, skipped', [i + 1]));
            Continue;
          end;

        p := a.Noul;
        if p < 0 then
          p := 0;
        if p > 1 then
          p := 1;

        // Confidence is what the model acts on at the 0.5 cut: 0.93 yes and
        // 0.07 no are both "93% sure", and a reliability diagram must bin them
        // together. Binning on the raw p would produce two mirror curves.
        if p >= DECISION_CUT then
          begin
            pred := 1;
            stated := p;
          end
        else
          begin
            pred := 0;
            stated := 1 - p;
          end;

        truth := FSamples[i].Gold;
        if truth = 1 then
          Inc(positives);

        // Binary Brier and log loss use the probability of the actual outcome,
        // not the stated confidence: (p - y)^2 and -ln p(y).
        sumBrier := sumBrier + Sqr(p - truth);
        if truth = 1 then
          sumLog := sumLog - Ln(Max(p, 1E-6))
        else
          sumLog := sumLog - Ln(Max(1 - p, 1E-6));

        // Bucket on the stated confidence, then record the hit.
        b := Trunc(stated * 10);
        if b < 0 then
          b := 0;
        if b > 9 then
          b := 9;

        Inc(cnts[b]);
        // Inc() is ordinal only; a confidence sum needs plain addition.
        confs[b] := confs[b] + stated;
        if pred = truth then
          begin
            Inc(hits[b]);
            Inc(correct);
            FRowHit[i] := True;
          end;

        FRowP[i] := p;
        FRowConf[i] := stated;
        Inc(okCount);
        sumConf := sumConf + stated;
      end;

    if okCount = 0 then
      begin
        SetStatus('没有任何一条成功，无法统计');
        Exit;
      end;

    // Fold the per bucket counters back into the record the charts read.
    ece := 0;
    gap := 0;
    FSummary.WorstGap := 0;
    FSummary.WorstLo := 0;
    for i := 0 to 9 do
      begin
        FBins[i].Count := cnts[i];
        FBins[i].Hits := hits[i];
        FBins[i].ConfSum := confs[i];
        if cnts[i] > 0 then
          begin
            acc := hits[i] / cnts[i];
            gap := Abs(acc - (confs[i] / cnts[i]));
            ece := ece + (cnts[i] / okCount) * gap;
            if gap > FSummary.WorstGap then
              begin
                FSummary.WorstGap := gap;
                FSummary.WorstLo := i / 10;
              end;
          end;
      end;

    FSummary.Ready := True;
    FSummary.Total := Length(FSamples);
    FSummary.Scored := okCount;
    FSummary.Failed := Length(FSamples) - okCount;
    FSummary.Positives := positives;
    FSummary.Correct := correct;
    FSummary.MeanConf := sumConf / okCount;
    FSummary.Accuracy := correct / okCount;
    FSummary.BaseRate := positives / okCount;
    FSummary.Ece := ece;
    FSummary.Brier := sumBrier / okCount;
    FSummary.LogLoss := sumLog / okCount;

    LogLine(Format('stats: n=%d pos=%d acc=%.4f conf=%.4f ece=%.4f brier=%.4f logloss=%.4f',
      [okCount, positives, FSummary.Accuracy, FSummary.MeanConf, FSummary.Ece,
      FSummary.Brier, FSummary.LogLoss]));

    SaveStatsCsv;
    RenderAll;
    SetStatus(Format('完成：%d 条，准确率 %.1f%%，平均置信 %.1f%%，ECE %.3f',
      [okCount, FSummary.Accuracy * 100, FSummary.MeanConf * 100, FSummary.Ece]));
  finally
    btnConnect.Enabled := True;
    btnRun.Enabled := FServiceReady;
    Screen.Cursor := crDefault;
  end;
end;

{ Bucket caption for the table: inclusive lower bound, exclusive upper bound. }
function TLayaCalibForm.BinCaption(Index: Integer): string;
begin
  Result := Format('%.2f-%.2f', [Index / 10, (Index + 1) / 10]);
end;

procedure TLayaCalibForm.RenderAll;
var
  i, n, dominant: Integer;
  acc, conf, gap, major: Double;
  sl: TStringList;
begin
  if not FSummary.Ready then
    Exit;
  if FRendering then
    Exit;
  FRendering := True;
  try
    DrawReliability;
    DrawHistogram;

    sl := TStringList.Create;
    try
      sl.Add('区间          样本   平均置信   实际命中   差值');
      for i := 0 to 9 do
        begin
          if FBins[i].Count = 0 then
            Continue;
          acc := FBins[i].Hits / FBins[i].Count;
          conf := FBins[i].ConfSum / FBins[i].Count;
          sl.Add(Format('%s  %4d   %8.3f   %8.3f   %+7.3f',
            [BinCaption(i), FBins[i].Count, conf, acc, acc - conf]));
        end;
      sl.Add('');
      // Reference points that make the accuracy figure interpretable at a glance.
      major := Max(FSummary.BaseRate, 1 - FSummary.BaseRate);
      sl.Add(Format('样本 %d 条（正例 %d），命中 %d 条，准确率 %.1f%%',
        [FSummary.Scored, FSummary.Positives, FSummary.Correct,
        FSummary.Accuracy * 100]));
      sl.Add(Format('多数类基线 %.1f%%（永远判同一类就能得到的结果）', [major * 100]));
      sl.Add(Format('平均置信 %.3f   平均 Brier %.4f   平均 LogLoss %.4f',
        [FSummary.MeanConf, FSummary.Brier, FSummary.LogLoss]));
      sl.Add(Format('ECE %.4f（0 完美，越大越不可信）', [FSummary.Ece]));
      if FSummary.Failed > 0 then
        sl.Add(Format('失败 %d 条，未计入统计', [FSummary.Failed]));
      mmoBins.Lines.Assign(sl);
    finally
      sl.Free;
    end;

    // Plain language verdict: the whole point of the demo is this one sentence.
    // Order matters. A binary classifier that only matches the majority class is
    // not calibrated, it is constant - say that before discussing over or under
    // confidence, otherwise the ECE reads as a quality score it does not deserve.
    major := Max(FSummary.BaseRate, 1 - FSummary.BaseRate);
    gap := FSummary.Accuracy - FSummary.MeanConf;
    if FSummary.Accuracy <= major + 0.02 then
      lblRelNote.Caption := Format(
        '准确率 %.1f%% 与多数类基线 %.1f%% 持平：模型在这批样本上基本只会往一边判，'
        + '曲线与 ECE 只说明它有多自信，不说明它有多准。',
        [FSummary.Accuracy * 100, major * 100])
    else if gap < -0.05 then
      lblRelNote.Caption := Format(
        'ECE %.3f：模型偏自信 —— 平均说 %.1f%%，实际只中 %.1f%%，高估 %.1f 个百分点；最差档 %s。',
        [FSummary.Ece, FSummary.MeanConf * 100, FSummary.Accuracy * 100, -gap * 100,
        Format('%.1f-%.1f', [FSummary.WorstLo, FSummary.WorstLo + 0.1])])
    else if gap > 0.05 then
      lblRelNote.Caption := Format(
        'ECE %.3f：模型偏保守 —— 平均说 %.1f%%，实际中 %.1f%%，低估 %.1f 个百分点；最差档 %s。',
        [FSummary.Ece, FSummary.MeanConf * 100, FSummary.Accuracy * 100, gap * 100,
        Format('%.1f-%.1f', [FSummary.WorstLo, FSummary.WorstLo + 0.1])])
    else
      lblRelNote.Caption := Format(
        'ECE %.3f：平均置信 %.1f%% 与实际命中 %.1f%% 基本吻合，这一档样本上校准良好。',
        [FSummary.Ece, FSummary.MeanConf * 100, FSummary.Accuracy * 100]);

    dominant := 0;
    n := 0;
    for i := 0 to 9 do
      if FBins[i].Count > n then
        begin
          n := FBins[i].Count;
          dominant := i;
        end;
    lblHistNote.Caption := Format(
      '置信度分布：%d 条中 %d 条落在 %s 档%s。',
      [FSummary.Scored, n, BinCaption(dominant),
      IfThen(dominant >= 7, '，模型对多数样本很自信',
        IfThen(dominant <= 2, '，模型对多数样本没把握', ''))]);
  finally
    FRendering := False;
  end;
end;

{ Reliability diagram. X = mean confidence of the bucket, Y = observed hit rate,
  one marker per occupied bucket, plus the two corner anchors so the y = x
  reference visually frames the data: above the line = under-claiming, below =
  over-claiming. Empty buckets are skipped instead of plotted at zero, because a
  zero would read as "0% accurate" rather than "no samples". }
procedure TLayaCalibForm.DrawReliability;
var
  pts: TLayaPointArray;
  mr: TMRaster;
  th: TLayaDrawTheme;
  i, n: Integer;
begin
  if (imgReliability.Width < 32) or (imgReliability.Height < 32) then
    Exit;

  SetLength(pts, 1);
  pts[0].X := 0;
  pts[0].Y := 0;

  for i := 0 to 9 do
    if FBins[i].Count > 0 then
      begin
        n := Length(pts);
        SetLength(pts, n + 1);
        pts[n].X := FBins[i].ConfSum / FBins[i].Count;
        pts[n].Y := FBins[i].Hits / FBins[i].Count;
      end;

  n := Length(pts);
  SetLength(pts, n + 1);
  pts[n].X := 1;
  pts[n].Y := 1;

  th := LayaDrawTheme;
  mr := LayaDrawCurve(pts, imgReliability.Width, imgReliability.Height, th, True);
  try
    // LCL blank TImage canvases are unreliable; assigning the bitmap through
    // the bridge works in both toolkits.
    LayaShowRaster(imgReliability, mr);
  finally
    mr.Free;
  end;
  FRelW := imgReliability.Width;
end;

{ Confidence histogram: how many samples the model pushed into each bucket. A
  model that is right 80% of the time but puts everything in the 0.99 bucket is
  a very different product from one that spreads its doubt. }
procedure TLayaCalibForm.DrawHistogram;
var
  bars: TLayaBarArray;
  mr: TMRaster;
  th: TLayaDrawTheme;
  i: Integer;
begin
  if (imgHistogram.Width < 32) or (imgHistogram.Height < 24) then
    Exit;

  SetLength(bars, 10);
  for i := 0 to 9 do
    begin
      bars[i].Label_ := TPascalString(BinCaption(i));
      if FSummary.Scored > 0 then
        bars[i].Value := FBins[i].Count / FSummary.Scored
      else
        bars[i].Value := 0;
    end;

  th := LayaDrawTheme;
  mr := LayaDrawHistogram(bars, imgHistogram.Width, imgHistogram.Height, th);
  try
    LayaShowRaster(imgHistogram, mr);
  finally
    mr.Free;
  end;
  FHistW := imgHistogram.Width;
end;

{ Per sample evidence, so a reader can audit the statistics instead of trusting
  them. Written next to the exe, name derived from the exe, never absolute. }
procedure TLayaCalibForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# summary');
    sl.Add('total,scored,failed,positives,correct,accuracy,base_rate,mean_confidence,ece,brier,logloss');
    sl.Add(Format('%d,%d,%d,%d,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f',
      [FSummary.Total, FSummary.Scored, FSummary.Failed, FSummary.Positives,
      FSummary.Correct, FSummary.Accuracy, FSummary.BaseRate, FSummary.MeanConf,
      FSummary.Ece, FSummary.Brier, FSummary.LogLoss]));
    sl.Add('');
    sl.Add('# per bucket');
    sl.Add('range,count,hits,mean_confidence,accuracy,gap');
    for i := 0 to 9 do
      if FBins[i].Count > 0 then
        sl.Add(Format('%s,%d,%d,%.4f,%.4f,%.4f',
          [BinCaption(i), FBins[i].Count, FBins[i].Hits,
          FBins[i].ConfSum / FBins[i].Count, FBins[i].Hits / FBins[i].Count,
          FBins[i].Hits / FBins[i].Count - FBins[i].ConfSum / FBins[i].Count]));

    // Row by row evidence: without this a reader cannot tell a weak model from
    // a parsing mistake, and both would look identical in the summary block.
    sl.Add('');
    sl.Add('# per sample');
    sl.Add('index,gold,p_angry,stated_confidence,hit');
    for i := 0 to High(FSamples) do
      if i <= High(FRowP) then
        sl.Add(Format('%d,%d,%.4f,%.4f,%d',
          [i + 1, FSamples[i].Gold, FRowP[i], FRowConf[i], Ord(FRowHit[i])]));
    LayaWriteUtf8File(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaCalibForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaCalibForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaCalibForm.TimerTick(Sender: TObject);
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
      RunCalibration;
      Exit;
    end;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) and
     (not FRunner.Busy) then
    begin
      FShotTick := 1;
      LogLine('selftest: running calibration');
      RunCalibration;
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

{ The charts are rasters sized to the TImage, so a resized window must repaint
  them; otherwise a maximised window shows a small picture in the corner. The
  handlers sit on the images because LCL fires TForm.OnResize before anchored
  children are sized. }
procedure TLayaCalibForm.ChartResize(Sender: TObject);
begin
  if not FSummary.Ready then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FRelW = imgReliability.Width) and (FHistW = imgHistogram.Width) then
    Exit;
  RenderAll;
end;

procedure TLayaCalibForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaCalibForm.FormDestroy(Sender: TObject);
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
