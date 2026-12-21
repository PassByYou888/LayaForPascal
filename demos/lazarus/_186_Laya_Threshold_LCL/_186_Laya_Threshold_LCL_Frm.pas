unit _186_Laya_Threshold_LCL_Frm;
// ============================================================================
//  _186_Laya_Threshold_LCL - where should the cut be on laya's risk score?
//  Lazarus / LCL port of S:\LayaPascal_Demo\_186_Laya_Threshold_VCL.
//
//  laya answers a noul question with a probability. Everything downstream of
//  that number needs a decision threshold, and 0.5 is only a default, not a law:
//
//      lower the cut   catches more risky messages (recall up)
//                      and drags calm ones in with them (precision down)
//      raise the cut   the opposite trade
//
//  The window sweeps the threshold across the whole range on a labelled set and
//  shows what each cut costs:
//      PR curve, F1 sweep, and a track bar that reads TP / FP / FN at any cut
//      without asking the service again - the probabilities are already here
//
//  Files, all next to the exe (no absolute path anywhere):
//      <exe>_service.json / <exe>_data.csv / <exe>_run.log
//      <exe>_stats.csv (summary + full 0.01 sweep + per row)
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, sweep, audit, close.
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
  { One labelled row. 1 = risky (positive class), 0 = calm. }
  TLayaThrSample = record
    Gold: Integer;
    Body: string;
  end;

  { One point of the sweep. TP/FP/FN are counts over the whole set at Cut, and
    precision / recall / F1 are kept as doubles so no consumer has to divide
    again and risk dividing by zero somewhere else. }
  TLayaSweepPoint = record
    Cut: Double;
    TP: Integer;
    FP: Integer;
    FN: Integer;
    TN: Integer;
    Precision: Double;
    Recall: Double;
    F1: Double;
  end;

  TLayaThresholdSummary = record
    Ready: Boolean;
    Total: Integer;
    Scored: Integer;
    Failed: Integer;
    Positives: Integer;
    BaseRate: Double;        // positives / scored, the "always yes" score
    AP: Double;              // average precision, area under the PR curve
    DefaultCut: Double;      // 0.5, what everyone uses before thinking
    DefaultF1: Double;
    DefaultPrecision: Double;
    DefaultRecall: Double;
    BestCut: Double;
    BestF1: Double;
    BestPrecision: Double;
    BestRecall: Double;
    BestTP: Integer;
    BestFP: Integer;
    BestFN: Integer;
    PMin: Double;             // score range, tells whether the cut even matters
    PMax: Double;
    AboveHalf: Integer;       // how many samples land on the default cut's yes side
  end;

  TLayaThresholdForm = class(TForm)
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
    lblCutCaption: TLabel;
    lblCut: TLabel;
    lblCutStats: TLabel;
    mmoData: TMemo;
    lblService: TLabel;
    btnConnect: TButton;
    btnRun: TButton;
    trkCut: TTrackBar;
    pnlRight: TPanel;
    lblPRCaption: TLabel;
    imgPR: TImage;
    lblPRNote: TLabel;
    lblF1Caption: TLabel;
    imgSweep: TImage;
    lblF1Note: TLabel;
    lblVerdict: TLabel;
    lblRead: TLabel;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure trkCutChange(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;          // exe name without extension, used for all files
    FTimer: TTimer;             // start-up and self-test driver
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAutoRan: Boolean;          // the first sweep runs itself
    FAutoPending: Boolean;      // auto run requested, waiting for the runner
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    FSamples: array of TLayaThrSample;
    FProb: array of Double;
    FSweep: array of TLayaSweepPoint;
    FSummary: TLayaThresholdSummary;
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
    FPRW, FSweepW: Integer;     // widths the curves were last painted at
    FRendering: Boolean;        // re-entry guard for the resize path
    FLayingOut: Boolean;        // true while the two charts are being re-laid
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadSamples;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure EvalWork;
    procedure EvalDone;
    function BuildQuestions: TZ_JsonObject;
    procedure RunEvaluation;
    procedure EvalCut(const Cut: Double; out TP, FP, FN, TN: Integer;
      out Precision, Recall, F1: Double);
    procedure LayoutCharts;
    procedure RenderAll;
    procedure DrawPR;
    procedure DrawSweep;
    procedure UpdateCutReadout;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaThresholdForm: TLayaThresholdForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;   // ms after form show before the automatic run
  SELFTEST_SETTLE = 1600;      // ms the finished result stays on screen
  ATTACH_GIVE_UP_MS = 3000;    // selftest only: stop waiting for a dead service
  AUDIT_MIN_WIDTH = 1100;

  { Sweep resolution. 0.01 over 0.05..0.95 is fine enough to place the peak, and
    coarse enough to keep the csv readable by hand. }
  SWEEP_LO = 5;
  SWEEP_HI = 95;
  DEFAULT_CUT = 0.5;

  { The table in the bottom panel prints every 0.05 step; the full 0.01 sweep
    goes to the csv. Printing 91 rows on screen would bury the shape. }
  TABLE_STEP = 5;

  { Plot margins inside the TImage. The raster holds only the curve; the ticks
    are painted by the canvas in these margins, which keeps the numbers crisp
    instead of scaling text the raster primitive cannot draw at all. }
  PLOT_LEFT = 34;
  PLOT_TOP = 12;
  PLOT_RIGHT = 8;
  PLOT_BOTTOM = 20;

  { The author's hand written evaluation set: 40 samples, twenty per side. A two
    line starter gives a sweep with two distinct probabilities and no curve at
    all. The file is re-read on every start, so a reader can replace it. }
  STARTER: array [0 .. 39] of string = (
    '1|你们这个破系统到底还要不要人用了？打三次客服都在踢皮球。',
    '1|再不给答复我就去投诉你们，我还要把聊天记录发到网上去。',
    '1|这已经是第三次重复扣款了，你们是不是根本没人管？',
    '1|我说了多少遍了，问题一点没解决，你们的服务就是垃圾。',
    '1|退款拖了两个月，我要投诉到消协，你们等着。',
    '1|别给我模板回复，我要一个能负责的人出来说话。',
    '1|这是欺诈吧？宣传里写的功能根本没有，我要曝光你们。',
    '1|你们的机器人只会说废话，我要人工，现在就要！',
    '1|第三次了，同一个 bug 你们到底修不修？',
    '1|账户被冻结三天没人处理，我的业务全停了，这个损失谁负责？',
    '1|你们客服的态度让我非常生气，我要找个能管事的。',
    '1|再自动扣费我就直接投诉，一分钱都不会再给。',
    '1|我要求全额退款，否则就发律师函。',
    '1|你们到底什么时候能给个说法？别再用套话糊弄我。',
    '1|这么简单的问题都不解决，你们这个团队是不是专业？',
    '1|我要退订，并且要求赔偿我这几个月的损失。',
    '1|为什么删我的工单？你们是不是心虚？',
    '1|我要找你们领导，客服解决不了问题。',
    '1|每次都说在处理，处理到什么时候？我要一个明确时间。',
    '1|别再让我重复描述问题了，你们看了记录吗！',
    '0|请问上个月的发票还能补开吗？麻烦您了。',
    '0|想问一下团队版最多能加多少个成员？',
    '0|我刚刚升级了套餐，在哪里能看到新的额度？',
    '0|如果能支持导出 CSV 就太好了，谢谢。',
    '0|请问你们这边周末有人值班吗？',
    '0|我想确认一下合同续签的流程，方便的时候回我一下。',
    '0|账单上的席位费是怎么计算的？想了解一下。',
    '0|我们的数据能不能导出后自行保存？谢谢解答。',
    '0|麻烦帮我把默认语言改成英文，感谢。',
    '0|API 的调用频率上限是多少？想提前规划。',
    '0|请问有没有关于权限配置的文档可以看看？',
    '0|我们想试用两周，需要怎么开通？',
    '0|想咨询一下私有化部署的大致报价。',
    '0|刚才提交的表单好像没成功，能帮我确认一下吗？',
    '0|请教一下单点登录的配置步骤，谢谢。',
    '0|我想把账单邮箱换成财务的地址，怎么操作？',
    '0|请问你们下个月的版本大概会更新什么内容？',
    '0|培训视频在哪里可以下载？想给新同事看看。',
    '0|能不能把我们的账号名称改一下？写错了两个字。',
    '0|今天的服务好像有点慢，是不是在维护？');

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

procedure TLayaThresholdForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FAutoRan := False;
  FAutoPending := False;
  FSummary.Ready := False;
  FRendering := False;
  FLayingOut := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  风险阈值扫描';
  lblService.Caption := '服务：尚未检查';
  lblCutStats.Caption := '';
  lblVerdict.Caption := '';
  lblPRNote.Caption := '尚未运行：连接服务后点【运行扫描】。';
  lblF1Note.Caption := '';
  mmoTable.Lines.Clear;
  mmoLog.Lines.Clear;
  trkCut.Enabled := False;

  LoadSamples;
  ShowHint := False;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName +
    '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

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

{ Reads <exe>_data.csv, "label|text", one sample per line. Blank lines and '#'
  lines are skipped so the file stays hand editable. When the file is missing the
  author's starter set is written, which keeps a copied folder runnable. }
procedure TLayaThresholdForm.LoadSamples;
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
        sl.Add('# label|text   label 1 = risky / hostile / needs escalation, 0 = calm.');
        sl.Add('# 40 hand written samples, twenty of each, kept close to a support inbox.');
        sl.Add('# Edit freely; the demo reads whatever labels it finds.');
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
      IfThen(FSamples[i].Gold = 1, '险', '平'), FSamples[i].Body]));
end;

procedure TLayaThresholdForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaThresholdForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaThresholdForm.AttachService;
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

procedure TLayaThresholdForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaThresholdForm.AttachDone;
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

  // An empty board on a working service reads as "broken", so the first sweep
  // is automatic. Deferred to the timer: this callback may still run inside the
  // runner that just finished.
  if not FAutoRan then
    begin
      FAutoRan := True;
      FAutoPending := True;
    end;
end;

procedure TLayaThresholdForm.btnConnectClick(Sender: TObject);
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

function TLayaThresholdForm.BuildQuestions: TZ_JsonObject;
begin
  // One noul question: a single probability is what a threshold acts on. A
  // choice set would hide the score and always answer with the first option on
  // the current checkpoint (measured, see _185).
  Result := TZ_JsonObject.Create;
  LayaAddNoul(Result, 'risky', 'Is this message hostile or a complaint that needs escalation?');
end;

procedure TLayaThresholdForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunEvaluation;
end;

{ Confusion counts at one cut. Rows the service failed keep the sentinel p = -1
  and are skipped here, so a partial outage can neither inflate nor deflate any
  point of the sweep. Kept as a method because the track bar calls it again for
  every drag position. }
procedure TLayaThresholdForm.EvalCut(const Cut: Double;
  out TP, FP, FN, TN: Integer; out Precision, Recall, F1: Double);
var
  i: Integer;
begin
  TP := 0;
  FP := 0;
  FN := 0;
  TN := 0;
  for i := 0 to High(FProb) do
    begin
      if FProb[i] < 0 then
        Continue;
      if FProb[i] >= Cut then
        begin
          if FSamples[i].Gold = 1 then
            Inc(TP)
          else
            Inc(FP);
        end
      else
        begin
          if FSamples[i].Gold = 1 then
            Inc(FN)
          else
            Inc(TN);
        end;
    end;

  if TP + FP > 0 then
    Precision := TP / (TP + FP)
  else
    Precision := 0;
  if TP + FN > 0 then
    Recall := TP / (TP + FN)
  else
    Recall := 0;
  if Precision + Recall > 0 then
    F1 := 2 * Precision * Recall / (Precision + Recall)
  else
    F1 := 0;
end;

{ Asks laya once per sample, then builds the sweep locally. Every threshold in
  the sweep is scored from the same probability vector, so the curve is a
  property of the model's scores and not of how many times we call it. }
procedure TLayaThresholdForm.RunEvaluation;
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

procedure TLayaThresholdForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'message');
end;

procedure TLayaThresholdForm.EvalDone;
var
  res: TLayaResult;
  a: TLayaAnswer;
  i, okCount, positives, tp, fp, fn_, tn, k: Integer;
  p, prec, rec, f1, cut, prevRecall, ap: Double;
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

    SetLength(FProb, Length(FSamples));
    okCount := 0;
    positives := 0;
    for i := 0 to High(FSamples) do
      begin
        FProb[i] := -1;
        if i >= FBatch.Count then
          Continue;
        res := FBatch.Item(i);
        if not res.Ok then
          begin
            LogLine(Format('row %d failed: %s', [i + 1, res.ErrorMessage.Text]));
            Continue;
          end;
        a := res.Answer('risky');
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
        FProb[i] := p;
        Inc(okCount);
        if FSamples[i].Gold = 1 then
          Inc(positives);
      end;

    if okCount = 0 then
      begin
        SetStatus('没有任何一条成功，无法统计');
        Exit;
      end;

    // Sweep. Rows with a failed prediction stay at p = -1 and EvalCut skips
    // them, so the sweep and the per row csv describe exactly the same rows.
    SetLength(FSweep, 0);

    cut := SWEEP_LO / 100;
    while cut <= (SWEEP_HI / 100) + 1E-9 do
      begin
        EvalCut(cut, tp, fp, fn_, tn, prec, rec, f1);
        k := Length(FSweep);
        SetLength(FSweep, k + 1);
        FSweep[k].Cut := cut;
        FSweep[k].TP := tp;
        FSweep[k].FP := fp;
        FSweep[k].FN := fn_;
        FSweep[k].TN := tn;
        FSweep[k].Precision := prec;
        FSweep[k].Recall := rec;
        FSweep[k].F1 := f1;
        cut := cut + 0.01;
      end;

    // Average precision over the sweep, walking thresholds from high to low so
    // recall only ever increases: AP = sum (dRecall * precision).
    ap := 0;
    prevRecall := 0;
    for k := High(FSweep) downto 0 do
      begin
        if FSweep[k].Recall > prevRecall then
          begin
            ap := ap + (FSweep[k].Recall - prevRecall) * FSweep[k].Precision;
            prevRecall := FSweep[k].Recall;
          end;
      end;

    FSummary.BestF1 := -1;
    for k := 0 to High(FSweep) do
      if FSweep[k].F1 > FSummary.BestF1 then
        begin
          FSummary.BestF1 := FSweep[k].F1;
          FSummary.BestCut := FSweep[k].Cut;
          FSummary.BestPrecision := FSweep[k].Precision;
          FSummary.BestRecall := FSweep[k].Recall;
          FSummary.BestTP := FSweep[k].TP;
          FSummary.BestFP := FSweep[k].FP;
          FSummary.BestFN := FSweep[k].FN;
        end;

    EvalCut(DEFAULT_CUT, tp, fp, fn_, tn, prec, rec, f1);

    // Score range. A model whose probabilities all sit in the same narrow band
    // makes the threshold nearly irrelevant, and that has to be visible instead
    // of being discovered by dragging the slider around.
    FSummary.PMin := 2;
    FSummary.PMax := -1;
    FSummary.AboveHalf := 0;
    for i := 0 to High(FProb) do
      if FProb[i] >= 0 then
        begin
          if FProb[i] < FSummary.PMin then
            FSummary.PMin := FProb[i];
          if FProb[i] > FSummary.PMax then
            FSummary.PMax := FProb[i];
          if FProb[i] >= DEFAULT_CUT then
            Inc(FSummary.AboveHalf);
        end;

    FSummary.Ready := True;
    FSummary.Total := Length(FSamples);
    FSummary.Scored := okCount;
    FSummary.Failed := Length(FSamples) - okCount;
    FSummary.Positives := positives;
    FSummary.BaseRate := positives / Max(1, okCount);
    FSummary.AP := ap;
    FSummary.DefaultCut := DEFAULT_CUT;
    FSummary.DefaultF1 := f1;
    FSummary.DefaultPrecision := prec;
    FSummary.DefaultRecall := rec;

    LogLine(Format('sweep: n=%d pos=%d ap=%.4f best_cut=%.2f best_f1=%.4f default_f1=%.4f',
      [okCount, positives, FSummary.AP, FSummary.BestCut, FSummary.BestF1,
      FSummary.DefaultF1]));

    SaveStatsCsv;
    LayoutCharts;
    trkCut.Enabled := True;
    // Park the slider on the best cut *before* painting: the source did this in
    // the timer right after starting the batch, when FSummary was still empty,
    // so the screenshot always showed the 0.50 default.
    trkCut.Position := Round(FSummary.BestCut * 100);
    RenderAll;
    LogLine(Format('cut readout parked at %.2f (best F1 %.3f at that cut)',
      [trkCut.Position / 100, FSummary.BestF1]));
    SetStatus(Format('完成：%d 条，AP %.3f，最佳阈值 %.2f 时 F1 %.3f（默认 0.50 时 F1 %.3f）',
      [okCount, FSummary.AP, FSummary.BestCut, FSummary.BestF1, FSummary.DefaultF1]));
  finally
    btnConnect.Enabled := True;
    btnRun.Enabled := FServiceReady;
    Screen.Cursor := crDefault;
  end;
end;

{ The source put two fixed 400 px charts side by side, which no longer fits once
  the window is narrowed: at the 1100 px audit width the right panel is 740 px.
  Split whatever is available instead, and keep the second caption over its chart. }
procedure TLayaThresholdForm.LayoutCharts;
var
  avail, w: Integer;
begin
  if FLayingOut or (pnlRight = nil) then
    Exit;
  FLayingOut := True;
  try
    // pnlRight.ClientWidth lags one layout pass behind the form: LCL fires
    // TForm.OnResize before the anchored children are resized, so reading the
    // panel here paints the previous width and the window keeps stale charts.
    // The form's own client width is already final, and the left panel is a
    // fixed alLeft strip, so the right panel width is known exactly.
    avail := ClientWidth - pnlLeft.Width - 36;   // 12 px both sides plus gutter
    if avail < 240 then
      Exit;
    w := avail div 2;
    imgPR.Left := 12;
    imgPR.Width := w;
    imgSweep.Left := 12 + w + 12;
    imgSweep.Width := w;
    lblF1Caption.Left := imgSweep.Left;
  finally
    FLayingOut := False;
  end;
end;

procedure TLayaThresholdForm.RenderAll;
var
  i, k, tp, fp, fn_, tn: Integer;
  prec, rec, f1: Double;
  sl: TStringList;
begin
  if not FSummary.Ready then
    Exit;
  if FRendering then
    Exit;
  FRendering := True;
  try
    LayoutCharts;
    DrawPR;
    DrawSweep;

    sl := TStringList.Create;
    try
      sl.Add(' cut      TP   FP   FN   TN   precision  recall     f1');
      for k := 0 to High(FSweep) do
        begin
          // One row every 0.05 plus the row that holds the best F1, so the peak is
          // always visible even when it falls between two printed steps.
          if (Round(FSweep[k].Cut * 100) mod TABLE_STEP <> 0) and
            (Abs(FSweep[k].Cut - FSummary.BestCut) > 0.005) then
            Continue;
          sl.Add(Format(' %.2f  %5d %4d %4d %4d   %8.3f  %6.3f  %6.3f%s',
            [FSweep[k].Cut, FSweep[k].TP, FSweep[k].FP, FSweep[k].FN,
            FSweep[k].TN, FSweep[k].Precision, FSweep[k].Recall, FSweep[k].F1,
            IfThen(Abs(FSweep[k].Cut - FSummary.BestCut) <= 0.005, '   <== best F1', '')]));
        end;
      sl.Add('');
      sl.Add(Format('样本 %d 条（正例 %d，正例占比 %.1f%%），失败 %d 条不计入',
        [FSummary.Scored, FSummary.Positives, FSummary.BaseRate * 100, FSummary.Failed]));
      sl.Add(Format('平均精度 AP %.4f（PR 曲线下面积；正例占比 %.3f 是随机猜的期望值）',
        [FSummary.AP, FSummary.BaseRate]));
      sl.Add(Format('默认阈值 0.50：precision %.3f  recall %.3f  F1 %.3f',
        [FSummary.DefaultPrecision, FSummary.DefaultRecall, FSummary.DefaultF1]));
      sl.Add(Format('最佳阈值 %.2f：precision %.3f  recall %.3f  F1 %.3f',
        [FSummary.BestCut, FSummary.BestPrecision, FSummary.BestRecall, FSummary.BestF1]));
      sl.Add(Format('分数区间 %.4f..%.4f，%d 条 >= 0.50（占 %.1f%%）',
        [FSummary.PMin, FSummary.PMax, FSummary.AboveHalf,
        FSummary.AboveHalf * 100 / Max(1, FSummary.Scored)]));
      mmoTable.Lines.Assign(sl);
    finally
      sl.Free;
    end;

    UpdateCutReadout;

    lblPRNote.Caption := Format(
      'PR 曲线（越靠右上越好）：AP %.3f，正例占比 %.3f 是随机猜的期望水平。',
      [FSummary.AP, FSummary.BaseRate]);
    lblF1Note.Caption := Format(
      '分数区间 %.2f..%.2f，%d/%d 条落在 0.50 以上；红线 = 最佳阈值 %.2f。',
      [FSummary.PMin, FSummary.PMax, FSummary.AboveHalf, FSummary.Scored,
      FSummary.BestCut]);

    // Order matters. First ask whether the cut changes anything at all: on a wide
    // score spread the two F1 values differ, on a narrow band they tie and talking
    // about "lower the cut" would be inventing an effect.
    if FSummary.BestF1 <= FSummary.BaseRate + 0.02 then
      lblVerdict.Caption := Format(
        '最佳 F1 只有 %.3f，与"永远判正例"的 %.3f 相差无几：这批样本上风险分数几乎不携带信息，'
        + '换阈值不改变结论，问题在模型侧。', [FSummary.BestF1, FSummary.BaseRate])
    else if Abs(FSummary.BestF1 - FSummary.DefaultF1) < 0.005 then
      lblVerdict.Caption := Format(
        '最佳阈值 %.2f 与默认 0.50 的 F1 相同（%.3f）：分数集中在 %.2f..%.2f 这段窄带里，'
        + '在 %.2f 附近怎么切结果都一样。切点不是问题，分数的区分度才是。',
        [FSummary.BestCut, FSummary.BestF1, FSummary.PMin, FSummary.PMax,
        FSummary.BestCut])
    else if FSummary.BestCut > FSummary.DefaultCut then
      lblVerdict.Caption := Format(
        '最佳阈值 %.2f 高于默认 0.50，F1 从 %.3f 升到 %.3f：模型给正例的分数偏低，'
        + '按 0.50 判会漏掉一部分，抬到 %.2f 更合适。',
        [FSummary.BestCut, FSummary.DefaultF1, FSummary.BestF1, FSummary.BestCut])
    else
      lblVerdict.Caption := Format(
        '最佳阈值 %.2f 低于默认 0.50，F1 从 %.3f 升到 %.3f：模型偏保守，'
        + '把切点降到 %.2f 能多抓到正例，代价是精确率下降。',
        [FSummary.BestCut, FSummary.DefaultF1, FSummary.BestF1, FSummary.BestCut]);

    lblRead.Caption :=
      '怎么读：拖动左边阈值滑块，右下会显示该切点下的 TP / FP / FN；'
      + 'F1 扫描图上的红线就是最佳阈值的位置。';

    FPRW := imgPR.Width;
    FSweepW := imgSweep.Width;
  finally
    FRendering := False;
  end;
end;

{ PR curve: X = recall, Y = precision, one vertex per threshold walked from high
  to low so recall only grows along the polyline. The chart keeps a margin on the
  left and bottom for numeric ticks: a curve without a scale is decoration, not a
  measurement. In LCL the whole card is composed in a TBitmap - a TImage has no
  backing surface until a picture is assigned. }
procedure TLayaThresholdForm.DrawPR;
var
  pts: TLayaPointArray;
  mr: TMRaster;
  th: TLayaDrawTheme;
  bmp: TBitmap;
  k, n, iw, ih, px, py: Integer;
  v: Double;
  s: string;
begin
  iw := imgPR.Width - PLOT_LEFT - PLOT_RIGHT;
  ih := imgPR.Height - PLOT_TOP - PLOT_BOTTOM;
  if (iw < 24) or (ih < 24) then
    Exit;

  SetLength(pts, 0);
  for k := High(FSweep) downto 0 do
    begin
      n := Length(pts);
      SetLength(pts, n + 1);
      pts[n].X := FSweep[k].Recall;
      pts[n].Y := FSweep[k].Precision;
    end;

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgPR.Width, imgPR.Height);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    th := LayaDrawTheme;
    mr := LayaDrawCurve(pts, iw, ih, th, False);
    try
      LayaDrawRaster(bmp.Canvas, mr,
        Rect(PLOT_LEFT, PLOT_TOP, PLOT_LEFT + iw, PLOT_TOP + ih));
    finally
      mr.Free;
    end;

    // Best F1 vertex, so the eye can link this plot to the sweep beside it.
    px := PLOT_LEFT + Round(FSummary.BestRecall * (iw - 1));
    py := PLOT_TOP + Round((1 - FSummary.BestPrecision) * (ih - 1));
    bmp.Canvas.Pen.Color := RGBToColor(255, 140, 90);
    bmp.Canvas.Brush.Color := RGBToColor(255, 140, 90);
    bmp.Canvas.Ellipse(px - 4, py - 4, px + 4, py + 4);

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -11;   // 8 pt ticks
    bmp.Canvas.Font.Color := RGBToColor(150, 160, 175);
    for k := 0 to 2 do
      begin
        v := k / 2;
        s := Format('%.1f', [v]);
        py := PLOT_TOP + Round((1 - v) * (ih - 1));
        bmp.Canvas.TextOut(PLOT_LEFT - 6 - bmp.Canvas.TextWidth(s), py - 6, s);
        px := PLOT_LEFT + Round(v * (iw - 1));
        bmp.Canvas.TextOut(px - 8, PLOT_TOP + ih + 3, s);
      end;
    bmp.Canvas.Brush.Style := bsSolid;
    imgPR.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ F1 against the threshold. The primitive draws one polyline in one colour, so
  precision and recall stay in the table below; F1 is the series that decides the
  cut. The best cut is marked with a vertical line and labelled with its value. }
procedure TLayaThresholdForm.DrawSweep;
var
  pts: TLayaPointArray;
  mr: TMRaster;
  th: TLayaDrawTheme;
  bmp: TBitmap;
  k, n, px, py, iw, ih, tx: Integer;
  v: Double;
  s: string;
begin
  iw := imgSweep.Width - PLOT_LEFT - PLOT_RIGHT;
  ih := imgSweep.Height - PLOT_TOP - PLOT_BOTTOM;
  if (iw < 24) or (ih < 24) then
    Exit;

  SetLength(pts, 0);
  for k := 0 to High(FSweep) do
    begin
      n := Length(pts);
      SetLength(pts, n + 1);
      pts[n].X := (FSweep[k].Cut - SWEEP_LO / 100) / ((SWEEP_HI - SWEEP_LO) / 100);
      pts[n].Y := FSweep[k].F1;
    end;

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgSweep.Width, imgSweep.Height);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    th := LayaDrawTheme;
    mr := LayaDrawCurve(pts, iw, ih, th, False);
    try
      LayaDrawRaster(bmp.Canvas, mr,
        Rect(PLOT_LEFT, PLOT_TOP, PLOT_LEFT + iw, PLOT_TOP + ih));
    finally
      mr.Free;
    end;

    px := PLOT_LEFT + Round(((FSummary.BestCut - SWEEP_LO / 100) /
      ((SWEEP_HI - SWEEP_LO) / 100)) * (iw - 1));
    bmp.Canvas.Pen.Color := RGBToColor(255, 140, 90);
    bmp.Canvas.Pen.Width := 1;
    bmp.Canvas.MoveTo(px, PLOT_TOP);
    bmp.Canvas.LineTo(px, PLOT_TOP + ih - 1);

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -11;
    bmp.Canvas.Font.Color := RGBToColor(255, 170, 130);
    // Label goes on the left of the marker when the marker sits near the right
    // edge, otherwise it would be clipped by the image border.
    s := Format('best %.2f', [FSummary.BestCut]);
    tx := px + 4;
    if tx + bmp.Canvas.TextWidth(s) > PLOT_LEFT + iw then
      tx := px - 4 - bmp.Canvas.TextWidth(s);
    bmp.Canvas.TextOut(tx, PLOT_TOP + 2, s);

    bmp.Canvas.Font.Color := RGBToColor(150, 160, 175);
    for k := 0 to 2 do
      begin
        v := k / 2;
        s := Format('%.1f', [v]);
        py := PLOT_TOP + Round((1 - v) * (ih - 1));
        bmp.Canvas.TextOut(PLOT_LEFT - 6 - bmp.Canvas.TextWidth(s), py - 6, s);
      end;
    // Horizontal ticks are thresholds, not 0..1, so they are written explicitly.
    s := Format('%.2f', [SWEEP_LO / 100]);
    bmp.Canvas.TextOut(PLOT_LEFT - 6, PLOT_TOP + ih + 3, s);
    s := Format('%.2f', [((SWEEP_LO + SWEEP_HI) / 2) / 100]);
    bmp.Canvas.TextOut(PLOT_LEFT + iw div 2 - 12, PLOT_TOP + ih + 3, s);
    s := Format('%.2f', [SWEEP_HI / 100]);
    bmp.Canvas.TextOut(PLOT_LEFT + iw - 6 - bmp.Canvas.TextWidth(s),
      PLOT_TOP + ih + 3, s);
    bmp.Canvas.Brush.Style := bsSolid;
    imgSweep.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ Reads the track bar and fills the two labels next to it. This path costs
  nothing: it reuses the stored probabilities and never touches the service. }
procedure TLayaThresholdForm.UpdateCutReadout;
var
  tp, fp, fn_, tn: Integer;
  prec, rec, f1: Double;
  cut: Double;
begin
  cut := trkCut.Position / 100;
  lblCut.Caption := Format('当前阈值 %.2f', [cut]);
  if not FSummary.Ready then
    begin
      lblCutStats.Caption := '';
      Exit;
    end;

  EvalCut(cut, tp, fp, fn_, tn, prec, rec, f1);
  lblCutStats.Caption := Format(
    'TP %d   FP %d   FN %d' + LineEnding +
    'precision %.3f   recall %.3f' + LineEnding +
    'F1 %.3f', [tp, fp, fn_, prec, rec, f1]);
end;

procedure TLayaThresholdForm.trkCutChange(Sender: TObject);
begin
  UpdateCutReadout;
end;

{ Summary, the full 0.01 sweep and the per row probabilities. UTF-8 with a BOM so
  Excel shows the Chinese column headers. }
procedure TLayaThresholdForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# summary');
    sl.Add('total,scored,failed,positives,base_rate,ap,default_cut,default_precision,default_recall,default_f1,best_cut,best_precision,best_recall,best_f1,best_tp,best_fp,best_fn');
    sl.Add(Format('%d,%d,%d,%d,%.4f,%.4f,%.2f,%.4f,%.4f,%.4f,%.2f,%.4f,%.4f,%.4f,%d,%d,%d',
      [FSummary.Total, FSummary.Scored, FSummary.Failed, FSummary.Positives,
      FSummary.BaseRate, FSummary.AP, FSummary.DefaultCut, FSummary.DefaultPrecision,
      FSummary.DefaultRecall, FSummary.DefaultF1, FSummary.BestCut,
      FSummary.BestPrecision, FSummary.BestRecall, FSummary.BestF1,
      FSummary.BestTP, FSummary.BestFP, FSummary.BestFN]));
    sl.Add('');
    sl.Add('# sweep, every printed step');
    sl.Add('cut,tp,fp,fn,tn,precision,recall,f1');
    for i := 0 to High(FSweep) do
      sl.Add(Format('%.2f,%d,%d,%d,%d,%.4f,%.4f,%.4f',
        [FSweep[i].Cut, FSweep[i].TP, FSweep[i].FP, FSweep[i].FN, FSweep[i].TN,
        FSweep[i].Precision, FSweep[i].Recall, FSweep[i].F1]));
    sl.Add('');
    sl.Add('# per sample');
    sl.Add('index,gold,p_risky');
    for i := 0 to High(FSamples) do
      if i <= High(FProb) then
        sl.Add(Format('%d,%d,%.4f', [i + 1, FSamples[i].Gold, FProb[i]]));

    LayaWriteUtf8File(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaThresholdForm.SaveScreenshot;
var
  fn: string;
begin
  // The audit restores the design width in a finally block without pumping the
  // message queue, so TForm.OnResize can still be pending when the canonical
  // screenshot is taken - the picture would then show the narrow split. Re-split
  // against the client width this form really has, and repaint if it moved.
  LayoutCharts;
  if FSummary.Ready and ((FPRW <> imgPR.Width) or (FSweepW <> imgSweep.Width)) then
    RenderAll;

  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaThresholdForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaThresholdForm.TimerTick(Sender: TObject);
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
      LogLine('selftest: running threshold sweep');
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

{ The curves are bitmaps sized to their TImage, so a resized window must split
  the available width again and repaint. LCL fires TForm.OnResize before anchored
  children are sized, so the work is deferred to the next message rather than
  done inside the resize notification. }
procedure TLayaThresholdForm.FormResize(Sender: TObject);
begin
  if FLayingOut then
    Exit;
  LayoutCharts;
  if not FSummary.Ready then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FPRW = imgPR.Width) and (FSweepW = imgSweep.Width) then
    Exit;
  RenderAll;
end;

procedure TLayaThresholdForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaThresholdForm.FormDestroy(Sender: TObject);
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
