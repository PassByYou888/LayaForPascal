unit _187_Laya_Ordinal_LCL_Frm;
// ============================================================================
//  _187_Laya_Ordinal_LCL - laya's ordinal (score) answer, read as statistics.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_187_Laya_Ordinal_VCL.
//
//  A score question does not hand back a single number. It hands back a
//  distribution over the legend levels plus the expectation the engine computed
//  from that distribution, and both are useful for different reasons:
//
//      distribution   how sure the model is between neighbouring levels
//      expectation    a continuous severity that can be averaged and correlated
//      argmax         the hard decision a naive caller would take
//
//  A labelled 3 level set goes through that question, and the window reports what
//  the three views disagree about: per sample stacked heat, 3x3 confusion of the
//  hard decision against the gold level, MAE / RMSE of the expectation, Spearman
//  rho of the expectation, and a switch between argmax and round(expectation).
//
//  Files, all next to the exe (no absolute path anywhere):
//      <exe>_service.json / <exe>_data.csv / <exe>_run.log / <exe>_stats.csv
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, evaluate, exercise both rules, audit, close.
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
  { One labelled row. Gold is the severity level 0..2. }
  TLayaOrdSample = record
    Gold: Integer;
    Body: string;
  end;

  TLayaOrdSummary = record
    Ready: Boolean;
    Total: Integer;
    Scored: Integer;
    Failed: Integer;
    AccArgmax: Double;
    AccRound: Double;
    Mae: Double;          // mean |expectation - gold| in level units
    Rmse: Double;
    Spearman: Double;     // rank correlation of expectation against gold
    OffByTwo: Integer;    // how often the hard answer is two levels away
    NearMiss: Integer;    // |decision - gold| = 1
    MeanExp: array[0..2] of Double;  // mean expectation inside each gold band
  end;

  TLayaOrdForm = class(TForm)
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
    lblService: TLabel;
    lblKpi: TLabel;
    mmoData: TMemo;
    btnConnect: TButton;
    btnRun: TButton;
    chkRule: TCheckBox;
    pnlRight: TPanel;
    lblStripCaption: TLabel;
    lblConfCaption: TLabel;
    lblNote: TLabel;
    lblRead: TLabel;
    imgStrip: TImage;
    imgConf: TImage;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure chkRuleClick(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAutoRan: Boolean;
    FAutoPending: Boolean;
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    FSamples: array of TLayaOrdSample;
    FProb: array of array [0 .. 2] of Double;
    FExp: array of Double;
    FRowOk: array of Boolean;
    FConf: array [0 .. 2, 0 .. 2] of Integer;   // [gold, decision]
    FSummary: TLayaOrdSummary;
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
    FStripW, FConfW: Integer;   // widths the two charts were last painted at
    FRendering: Boolean;
    FLayingOut: Boolean;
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
    function Decide(const Index: Integer): Integer;
    function ArgMaxOf(const Index: Integer): Integer;
    procedure Recompute;
    procedure LayoutCharts;
    procedure RenderAll;
    procedure DrawStrip;
    procedure DrawConfusion;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaOrdForm: TLayaOrdForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  AUDIT_MIN_WIDTH = 1100;

  { The author's hand written evaluation set: 36 support messages, twelve per
    level, so the confusion matrix has a balanced base rate. A two line starter
    produces a 1x1 confusion matrix and a meaningless Spearman. }
  STARTER: array [0 .. 35] of string = (
    '2|系统全挂了，客户在骂人，十分钟内必须有人处理。',
    '2|数据库连接池打满，线上订单全部失败，请立刻介入。',
    '2|我们的账号被锁了，整个团队都进不去，业务停摆。',
    '2|支付回调全部 500，钱收了但订单没生成，马上修。',
    '2|线上支付成功率掉到 30%，每分钟都在丢单，必须马上回滚。',
    '2|被撞库攻击了，多个客户账号出现异地登录，请立刻处置。',
    '2|主库磁盘写满，写入全部失败，业务完全不可用。',
    '2|客户合同附件被误删，法务今天下午要用，请紧急找回。',
    '2|生产环境配置被误改，所有请求 403，先帮我们回滚。',
    '2|客户数据被别的租户看到了，这是严重的隐私问题。',
    '2|定时任务连续三天没跑，积压了几万条待处理。',
    '2|安全扫描报告说我们的接口没有鉴权，请尽快确认。',
    '1|接口偶尔超时，重试能成功，但白天高峰期比较频繁。',
    '1|导出功能报错，数据量大的时候才会出现，能看看吗？',
    '1|邮件通知延迟了两个小时才到，影响不大但有点怪。',
    '1|移动端登录偶尔要试两次，桌面端正常。',
    '1|报表数字和后台列表对不上，差了几十条，麻烦核对下。',
    '1|Webhook 连续失败了几次，今天恢复正常了，想确认原因。',
    '1|文件上传超过 50MB 就断，小文件没问题。',
    '1|API 文档里的示例参数是旧的，照着调会报 400。',
    '1|单点登录配置之后，新用户第一次登录要等十几秒。',
    '1|移动端推送偶尔收不到，重装之后正常了。',
    '1|导出 CSV 的中文变成乱码，Excel 打开是问号。',
    '1|两个同事同时编辑同一条记录会互相覆盖，有冲突提示吗？',
    '0|请问一下发票的抬头能不能改？不着急。',
    '0|想确认下团队版最多能加多少个成员。',
    '0|培训视频在哪里下载？想给新同事看看。',
    '0|能不能把账号名称里写错的两个字改一下。',
    '0|你们周末有人值班吗？想约个演示。',
    '0|账单上的席位费是怎么计算的？想了解一下。',
    '0|有没有关于权限配置的文档可以看看？',
    '0|我们想试用两周，需要怎么开通？',
    '0|请问数据保留多久？能不能设置自动清理。',
    '0|支持哪些语言的 SDK？有 Go 的版本吗？',
    '0|想把账单邮箱换成财务的地址，怎么操作？',
    '0|私有化部署的大致报价是多少？');

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

function LevelName(const L: Integer): string;
begin
  case L of
    0: Result := '低';
    1: Result := '中';
  else
    Result := '高';
  end;
end;

{ Pads a string to Width screen columns. A CJK glyph takes two columns in a
  monospaced font, so counting characters would leave the numeric columns
  ragged. }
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

{ Average ranks, so ties do not bias the correlation. Reads V, writes R. }
procedure RankAverage(const V: array of Double; out R: array of Double);
var
  i, j, n, lo, hi, cnt: Integer;
  sorted: array of Double;
  tmp: Double;
begin
  n := Length(V);
  SetLength(sorted, n);
  for i := 0 to n - 1 do
    sorted[i] := V[i];
  for i := 0 to n - 2 do
    for j := i + 1 to n - 1 do
      if sorted[j] < sorted[i] then
        begin
          tmp := sorted[i];
          sorted[i] := sorted[j];
          sorted[j] := tmp;
        end;
  for i := 0 to n - 1 do
    begin
      lo := -1;
      hi := -1;
      for j := 0 to n - 1 do
        if sorted[j] = V[i] then
          begin
            if lo < 0 then
              lo := j;
            hi := j;
          end;
      cnt := hi - lo;
      if cnt <= 0 then
        R[i] := lo + 1
      else
        R[i] := (lo + 1 + hi + 1) / 2;
    end;
end;

procedure TLayaOrdForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAutoRan := False;
  FAutoPending := False;
  FAttachTried := False;
  FSummary.Ready := False;
  FRendering := False;
  FLayingOut := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  序数分级';
  lblService.Caption := '服务：尚未检查';
  lblKpi.Caption := '';
  lblNote.Caption := '尚未运行：连接服务后点【运行评估】。';
  lblRead.Caption := '怎么读：左图每行一条样本，一根横条按概率切成低/中/高三段，段越长该级概率越大，'
    + '所以整条越偏红说明模型越想判成高等级；左侧灰线把样本按真实等级分成三个区带。'
    + '右侧是硬决策与真实等级的 3x3 计数，对角线命中越多越好。勾选左下的复选框可切换「最大概率」与「期望取整」两种决策规则。';
  mmoTable.Lines.Clear;
  mmoLog.Lines.Clear;
  chkRule.Enabled := False;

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

{ Reads <exe>_data.csv, "level|text" with level 0/1/2. Missing file: the author's
  36 sample set is written so a copied folder is runnable. }
procedure TLayaOrdForm.LoadSamples;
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
        sl.Add('# level|text   0 = low severity, 1 = medium, 2 = high severity.');
        sl.Add('# 36 hand written support messages, twelve per level, so the confusion matrix');
        sl.Add('# has a balanced base rate and MAE is comparable across levels.');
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
        if (g < 0) or (g > 2) then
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
      LevelName(FSamples[i].Gold), FSamples[i].Body]));
end;

procedure TLayaOrdForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaOrdForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaOrdForm.AttachService;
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

procedure TLayaOrdForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaOrdForm.AttachDone;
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

  if not FAutoRan then
    begin
      FAutoRan := True;
      FAutoPending := True;
    end;
end;

procedure TLayaOrdForm.btnConnectClick(Sender: TObject);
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

function TLayaOrdForm.BuildQuestions: TZ_JsonObject;
begin
  // One score question with a three step legend. The engine answers with a
  // distribution over these steps plus the expectation, which is the object this
  // window measures; a noul question would throw the ordinal structure away.
  Result := TZ_JsonObject.Create;
  LayaAddScore(Result, 'level', 'How severe is the situation in `message`?',
    ['low severity', 'medium severity', 'high severity']);
end;

procedure TLayaOrdForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunEvaluation;
end;

{ One batch call, then everything else is local arithmetic on the returned
  distributions. Rows the service refused keep FRowOk = False and are excluded
  from every statistic instead of being silently scored as a wrong answer. }
procedure TLayaOrdForm.RunEvaluation;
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

procedure TLayaOrdForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'message');
end;

procedure TLayaOrdForm.EvalDone;
var
  res: TLayaResult;
  a: TLayaAnswer;
  i, k, okCount: Integer;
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
    SetLength(FExp, Length(FSamples));
    SetLength(FRowOk, Length(FSamples));
    okCount := 0;
    for i := 0 to High(FSamples) do
      begin
        FRowOk[i] := False;
        FExp[i] := 0;
        for k := 0 to 2 do
          FProb[i][k] := 0;

        if i >= FBatch.Count then
          Continue;
        res := FBatch.Item(i);
        if not res.Ok then
          begin
            LogLine(Format('row %d failed: %s', [i + 1, res.ErrorMessage.Text]));
            Continue;
          end;
        a := res.Answer('level');
        if not a.HasScore then
          begin
            LogLine(Format('row %d: no score in the answer, skipped', [i + 1]));
            Continue;
          end;

        // Probabilities are named by legend index ("0".."2"); read them by
        // position so a renamed legend cannot silently shift the columns.
        for k := 0 to 2 do
          if k < Length(a.Probabilities) then
            FProb[i][k] := a.Probabilities[k].Value;

        FExp[i] := a.Score;
        FRowOk[i] := True;
        Inc(okCount);
      end;

    if okCount = 0 then
      begin
        SetStatus('没有任何一条成功，无法统计');
        Exit;
      end;

    FSummary.Ready := True;
    FSummary.Total := Length(FSamples);
    FSummary.Scored := okCount;
    FSummary.Failed := Length(FSamples) - okCount;
    Recompute;

    LogLine(Format('stats: n=%d acc_argmax=%.4f acc_round=%.4f mae=%.4f rmse=%.4f spearman=%.4f',
      [okCount, FSummary.AccArgmax, FSummary.AccRound, FSummary.Mae, FSummary.Rmse,
      FSummary.Spearman]));

    SaveStatsCsv;
    chkRule.Enabled := True;
    LayoutCharts;
    RenderAll;

    if FSelfTest then
      begin
        // Exercise the other decision rule as well: a checkbox nobody has ever
        // clicked is an untested path. Flip it, fold the data again, log it, then
        // leave the canonical argmax view on screen.
        chkRule.Checked := True;
        Recompute;
        RenderAll;
        LogLine(Format('rule switch: round(expec) acc=%.4f mae=%.4f off_by_two=%d',
          [FSummary.AccRound, FSummary.Mae, FSummary.OffByTwo]));
        chkRule.Checked := False;
        Recompute;
        RenderAll;
      end;

    SetStatus(Format('完成：%d 条，argmax 准确率 %.1f%%，期望取整 %.1f%%，MAE %.2f 级',
      [okCount, FSummary.AccArgmax * 100, FSummary.AccRound * 100, FSummary.Mae]));
  finally
    btnConnect.Enabled := True;
    btnRun.Enabled := FServiceReady;
    Screen.Cursor := crDefault;
  end;
end;

{ The hard decision under the rule currently selected by the checkbox. }
function TLayaOrdForm.Decide(const Index: Integer): Integer;
var
  r: Double;
begin
  if chkRule.Checked then
    begin
      r := Round(FExp[Index]);
      if r < 0 then
        r := 0;
      if r > 2 then
        r := 2;
      Exit(Trunc(r));
    end;
  Result := ArgMaxOf(Index);
end;

{ Largest probability among the three levels. Separated from Decide because the
  accuracy pair always needs the argmax answer, whatever the checkbox says. }
function TLayaOrdForm.ArgMaxOf(const Index: Integer): Integer;
var
  k, best: Integer;
begin
  best := 0;
  for k := 1 to 2 do
    if FProb[Index][k] > FProb[Index][best] then
      best := k;
  Result := best;
end;

{ Folds the stored distributions into the summary and the confusion matrix. Runs
  again whenever the decision rule changes, so both rules are always described by
  the same source data. }
procedure TLayaOrdForm.Recompute;
var
  i, k, d, correctA, correctR, off2, near, gold, n: Integer;
  mae, mse, sumX, sumY, sumXY, sumX2, sumY2, rho: Double;
  exps, gs, rx, ry: array of Double;
  bandSum: array[0..2] of Double;
  bandCnt: array[0..2] of Integer;
begin
  for k := 0 to 2 do
    for i := 0 to 2 do
      FConf[k][i] := 0;

  for k := 0 to 2 do
    begin
      bandSum[k] := 0;
      bandCnt[k] := 0;
      FSummary.MeanExp[k] := 0;
    end;

  correctA := 0;
  correctR := 0;
  off2 := 0;
  near := 0;
  mae := 0;
  mse := 0;
  n := 0;
  SetLength(exps, 0);
  SetLength(gs, 0);

  for i := 0 to High(FSamples) do
    begin
      if not FRowOk[i] then
        Continue;
      gold := FSamples[i].Gold;
      Inc(n);
      d := Decide(i);
      Inc(FConf[gold][d]);

      k := ArgMaxOf(i);
      if k = gold then
        Inc(correctA);
      if d = gold then
        Inc(correctR);
      if Abs(d - gold) = 1 then
        Inc(near);
      if Abs(d - gold) >= 2 then
        Inc(off2);

      mae := mae + Abs(FExp[i] - gold);
      mse := mse + Sqr(FExp[i] - gold);

      bandSum[gold] := bandSum[gold] + FExp[i];
      Inc(bandCnt[gold]);

      SetLength(exps, Length(exps) + 1);
      exps[High(exps)] := FExp[i];
      SetLength(gs, Length(gs) + 1);
      gs[High(gs)] := gold;
    end;

  if n = 0 then
    Exit;

  FSummary.AccArgmax := correctA / n;
  FSummary.AccRound := correctR / n;
  FSummary.Mae := mae / n;
  FSummary.Rmse := Sqrt(mse / n);
  FSummary.NearMiss := near;
  FSummary.OffByTwo := off2;

  // Mean expectation per gold band. This is the bluntest test of ordinal signal:
  // if the three means sit on top of each other the model cannot tell the levels
  // apart no matter how the hard decision is taken.
  for k := 0 to 2 do
    if bandCnt[k] > 0 then
      FSummary.MeanExp[k] := bandSum[k] / bandCnt[k];

  // Spearman = Pearson on average ranks, computed on the successful rows only.
  SetLength(rx, n);
  SetLength(ry, n);
  RankAverage(exps, rx);
  RankAverage(gs, ry);
  sumX := 0;
  sumY := 0;
  sumXY := 0;
  sumX2 := 0;
  sumY2 := 0;
  for i := 0 to n - 1 do
    begin
      sumX := sumX + rx[i];
      sumY := sumY + ry[i];
      sumXY := sumXY + rx[i] * ry[i];
      sumX2 := sumX2 + rx[i] * rx[i];
      sumY2 := sumY2 + ry[i] * ry[i];
    end;
  rho := 0;
  if (n * sumX2 - sumX * sumX > 0) and (n * sumY2 - sumY * sumY > 0) then
    rho := (n * sumXY - sumX * sumY) /
      Sqrt((n * sumX2 - sumX * sumX) * (n * sumY2 - sumY * sumY));
  FSummary.Spearman := rho;
end;

procedure TLayaOrdForm.chkRuleClick(Sender: TObject);
begin
  if not FSummary.Ready then
    Exit;
  Recompute;
  RenderAll;
  SetStatus(Format('决策规则：%s，准确率 %.1f%%，MAE %.2f 级',
    [IfThen(chkRule.Checked, '期望取整', '最大概率'),
    IfThen(chkRule.Checked, FSummary.AccRound, FSummary.AccArgmax) * 100,
    FSummary.Mae]));
end;

procedure TLayaOrdForm.LayoutCharts;
var
  avail: Integer;
begin
  if FLayingOut or (pnlRight = nil) then
    Exit;
  FLayingOut := True;
  try
    // pnlRight.ClientWidth lags one layout pass behind the form, so derive the
    // right panel width from the form itself: the left strip is fixed alLeft.
    avail := ClientWidth - pnlLeft.Width - 36;
    if avail < 240 then
      Exit;
    imgStrip.Left := 12;
    imgStrip.Width := avail div 2;
    imgConf.Left := 12 + imgStrip.Width + 12;
    imgConf.Width := avail div 2;
    lblConfCaption.Left := imgConf.Left;
  finally
    FLayingOut := False;
  end;
end;

procedure TLayaOrdForm.RenderAll;
var
  i, n, k: Integer;
  sl: TStringList;
begin
  if not FSummary.Ready then
    Exit;
  if FRendering then
    Exit;
  FRendering := True;
  try
    LayoutCharts;
    DrawStrip;
    DrawConfusion;

    sl := TStringList.Create;
    try
      sl.Add(DispPad('idx', 5) + DispPad('gold', 6) + DispPad('argmax', 8)
        + DispPad('round', 7) + DispPad('expect', 8) + DispPad('p_low', 8)
        + DispPad('p_mid', 8) + 'p_high');
      for i := 0 to High(FSamples) do
        begin
          if not FRowOk[i] then
            Continue;
          k := ArgMaxOf(i);
          sl.Add(DispPad(IntToStr(i + 1), 5) + DispPad(LevelName(FSamples[i].Gold), 6)
            + DispPad(LevelName(k), 8) + DispPad(LevelName(Decide(i)), 7)
            + DispPad(Format('%.3f', [FExp[i]]), 8)
            + DispPad(Format('%.3f', [FProb[i][0]]), 8)
            + DispPad(Format('%.3f', [FProb[i][1]]), 8)
            + Format('%.3f', [FProb[i][2]]));
        end;
      sl.Add('');
      sl.Add(Format('样本 %d 条，成功 %d 条，失败 %d 条不计入',
        [FSummary.Total, FSummary.Scored, FSummary.Failed]));
      sl.Add(Format('argmax 准确率 %.4f  期望取整准确率 %.4f',
        [FSummary.AccArgmax, FSummary.AccRound]));
      sl.Add(Format('MAE %.4f 级  RMSE %.4f 级  Spearman %.4f',
        [FSummary.Mae, FSummary.Rmse, FSummary.Spearman]));
      sl.Add(Format('相差一级 %d 条，相差两级 %d 条',
        [FSummary.NearMiss, FSummary.OffByTwo]));
      mmoTable.Lines.Assign(sl);
    finally
      sl.Free;
    end;

    n := FSummary.Scored;
    lblKpi.Caption := Format(
      'argmax 准确率 %.1f%%' + LineEnding +
      '期望取整 %.1f%%' + LineEnding +
      'MAE %.2f 级  RMSE %.2f' + LineEnding +
      'Spearman %.3f' + LineEnding +
      '相差一级 %d 条  两级 %d 条' + LineEnding +
      '期望均值 低 %.2f / 中 %.2f / 高 %.2f',
      [FSummary.AccArgmax * 100, FSummary.AccRound * 100, FSummary.Mae,
      FSummary.Rmse, FSummary.Spearman, FSummary.NearMiss, FSummary.OffByTwo,
      FSummary.MeanExp[0], FSummary.MeanExp[1], FSummary.MeanExp[2]]);

    // The verdict separates "ranks right, guesses wrong" from "ranks wrong".
    // A high Spearman with a low accuracy means the distribution knows the order
    // but sits between levels; that is a calibration problem, not a model failure.
    if (FSummary.Spearman < 0.35) or (FSummary.Mae >= 0.6) then
      lblNote.Caption := Format(
        'Spearman %.3f，MAE %.2f 级（三级随机猜的期望误差约 0.67 级）。三级期望均值只有 %.2f / %.2f / %.2f，'
        + '最高与最低一级相差不到 %.2f 级，说明模型对高低两级几乎不加区分；argmax 也只有 %.1f%%。'
        + '这批样本上 score 题型的序数分级没有成立，问题在模型侧，不在这个统计窗口。',
        [FSummary.Spearman, FSummary.Mae, FSummary.MeanExp[0], FSummary.MeanExp[1],
        FSummary.MeanExp[2], FSummary.MeanExp[2] - FSummary.MeanExp[0],
        FSummary.AccArgmax * 100])
    else if FSummary.Spearman >= 0.6 then
      lblNote.Caption := Format(
        'Spearman %.3f：期望值给样本排出的顺序基本正确。硬决策只有 %.1f%%，说明模型常把相邻两级混在一起'
        + '（相差一级 %d 条），这时用期望值做阈值比用 argmax 更合理。',
        [FSummary.Spearman, FSummary.AccArgmax * 100, FSummary.NearMiss])
    else if FSummary.Spearman >= 0.2 then
      lblNote.Caption := Format(
        'Spearman %.3f：排序能力偏弱，MAE %.2f 级。期望值只能当粗排用，硬决策 %.1f%% 也别指望更高。',
        [FSummary.Spearman, FSummary.Mae, FSummary.AccArgmax * 100])
    else
      lblNote.Caption := Format(
        'Spearman %.3f：期望值与真实等级几乎不相关，MAE %.2f 级接近随机（三级均值的期望误差约 0.67 级）。'
        + '这批样本上序数分级基本没有成立。', [FSummary.Spearman, FSummary.Mae]);

    lblStripCaption.Caption := Format('每条样本的三级概率堆叠条（按真实等级排序，共 %d 条）', [n]);
    lblConfCaption.Caption := Format('硬决策混淆（%s）：行 = 真实，列 = 判成',
      [IfThen(chkRule.Checked, '期望取整', '最大概率')]);

    FStripW := imgStrip.Width;
    FConfW := imgConf.Width;
  finally
    FRendering := False;
  end;
end;

{ Colour of one level segment inside the stacked bars. Three clearly different
  hues instead of one blue ramp: the point of the widget is "which level got the
  mass", and a single hue family makes neighbouring segments indistinguishable at
  seven pixels per row. }
function StripSegColor(Level: Integer): TColor;
begin
  case Level of
    0: Result := RGBToColor(52, 92, 138);      // low   - deep steel blue
    1: Result := RGBToColor(78, 155, 232);     // mid   - the theme bar blue
  else
    Result := RGBToColor(232, 122, 92);        // high  - warm orange
  end;
end;

{ One stacked bar per sample, sorted by gold level. A heat matrix was tried first
  and rejected in the source: LayaDrawMatrix normalises against the largest cell
  of the whole block, and on probability tables (every row sums to 1.0) that
  paints all rows in the same shade. Segment widths keep the absolute
  probabilities, so the reader sees directly that the high severity rows still
  spend most of their mass on "low". }
procedure TLayaOrdForm.DrawStrip;
var
  order: array of Integer;
  bmp: TBitmap;
  i, j, t, n, x0, y0, plotW, rowH, px, bandTop, bandH, cntL, tx, ty, x1, x2: Integer;
  s: string;
  p, cum: Double;
begin
  n := FSummary.Scored;
  if (n = 0) or (imgStrip.Width < 60) or (imgStrip.Height < 60) then
    Exit;

  // Stable order: by gold level, samples keep their csv order inside a level.
  SetLength(order, n);
  t := 0;
  for j := 0 to 2 do
    for i := 0 to High(FSamples) do
      if FRowOk[i] and (FSamples[i].Gold = j) then
        begin
          order[t] := i;
          Inc(t);
        end;

  x0 := 46;
  y0 := 26;
  rowH := (imgStrip.Height - y0 - 6) div n;
  if rowH < 2 then
    rowH := 2;
  plotW := imgStrip.Width - x0 - 8;
  if plotW < 12 then
    Exit;

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgStrip.Width, imgStrip.Height);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    for i := 0 to n - 1 do
      begin
        px := y0 + i * rowH;
        cum := 0;
        for j := 0 to 2 do
          begin
            p := FProb[order[i]][j];
            if p < 0 then
              p := 0
            else if p > 1 then
              p := 1;
            x1 := x0 + Round(cum * plotW);
            cum := cum + p;
            if cum > 1 then
              cum := 1;
            x2 := x0 + Round(cum * plotW);
            if x2 <= x1 then
              x2 := x1 + 1;      // a 0.2% level still shows one pixel
            if x2 > x0 + plotW then
              x2 := x0 + plotW;
            bmp.Canvas.Brush.Color := StripSegColor(j);
            bmp.Canvas.FillRect(Rect(x1, px, x2, px + rowH - 1));
          end;
      end;

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -11;   // 8 pt
    bmp.Canvas.Font.Color := RGBToColor(190, 200, 214);

    // Legend: one colour chip per level, spread over the plot width.
    for j := 0 to 2 do
      begin
        tx := x0 + (j * plotW) div 3 + 2;
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := StripSegColor(j);
        bmp.Canvas.FillRect(Rect(tx, 8, tx + 10, 16));
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.TextOut(tx + 14, 2, LevelName(j));
      end;

    // Level bands instead of sample numbers. The strip is sorted by gold level,
    // so the three bands are exactly the three classes and their heights are the
    // class sizes: a reader sees "12 low / 12 medium / 12 high" without a legend.
    bandTop := y0;
    for j := 0 to 2 do
      begin
        cntL := 0;
        for i := 0 to n - 1 do
          if FSamples[order[i]].Gold = j then
            Inc(cntL);
        if cntL = 0 then
          Continue;
        bandH := cntL * rowH;
        bmp.Canvas.Pen.Color := RGBToColor(110, 120, 136);
        bmp.Canvas.MoveTo(x0, bandTop);
        bmp.Canvas.LineTo(x0 + plotW, bandTop);
        s := LevelName(j) + ' ' + IntToStr(cntL);
        ty := bandTop + bandH div 2 - 6;
        tx := x0 - 6 - bmp.Canvas.TextWidth(s);
        if tx < 2 then
          tx := 2;
        bmp.Canvas.TextOut(tx, ty, s);
        Inc(bandTop, bandH);
      end;

    bmp.Canvas.Brush.Style := bsSolid;
    imgStrip.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ 3x3 confusion heat with row and column labels around the block. }
procedure TLayaOrdForm.DrawConfusion;
var
  cells: array of Double;
  mr: TMRaster;
  th: TLayaDrawTheme;
  bmp: TBitmap;
  i, j, x0, y0, w, h, cw, rh, tx, ty, maxCell: Integer;
  s: string;
begin
  if (imgConf.Width < 80) or (imgConf.Height < 60) then
    Exit;

  x0 := 46;
  y0 := 26;
  w := imgConf.Width - x0 - 6;
  h := imgConf.Height - y0 - 6;
  if (w < 20) or (h < 20) then
    Exit;

  SetLength(cells, 9);
  for i := 0 to 2 do
    for j := 0 to 2 do
      cells[i * 3 + j] := FConf[i][j];

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgConf.Width, imgConf.Height);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    th := LayaDrawTheme;
    mr := LayaDrawMatrix(cells, 3, 3, w, h, th);
    try
      LayaDrawRaster(bmp.Canvas, mr, Rect(x0, y0, x0 + w, y0 + h));
    finally
      mr.Free;
    end;

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -12;   // 9 pt
    bmp.Canvas.Font.Color := RGBToColor(190, 200, 214);

    cw := w div 3;
    rh := h div 3;
    for j := 0 to 2 do
      bmp.Canvas.TextOut(x0 + j * cw + cw div 2 - 8, 2, LevelName(j));
    for i := 0 to 2 do
      begin
        s := LevelName(i);
        ty := y0 + i * rh + rh div 2 - 8;
        bmp.Canvas.TextOut(x0 - 6 - bmp.Canvas.TextWidth(s), ty, s);
      end;

    // Counts inside the cells: the heat only shows relative size and the demo is
    // about numbers, so print them. Dark text on bright cells, light text on dark
    // ones, otherwise a zero cell renders an invisible "0".
    maxCell := 0;
    for i := 0 to 2 do
      for j := 0 to 2 do
        if FConf[i][j] > maxCell then
          maxCell := FConf[i][j];
    for i := 0 to 2 do
      for j := 0 to 2 do
        begin
          s := IntToStr(FConf[i][j]);
          if (maxCell > 0) and (FConf[i][j] / maxCell > 0.55) then
            bmp.Canvas.Font.Color := RGBToColor(20, 22, 26)
          else
            bmp.Canvas.Font.Color := RGBToColor(205, 216, 232);
          tx := x0 + j * cw + cw div 2 - bmp.Canvas.TextWidth(s) div 2;
          ty := y0 + i * rh + rh div 2 - 8;
          bmp.Canvas.TextOut(tx, ty, s);
        end;

    bmp.Canvas.Brush.Style := bsSolid;
    imgConf.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ Summary plus the per sample distributions. UTF-8 with a BOM so Excel shows the
  Chinese column headers. }
procedure TLayaOrdForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# summary');
    sl.Add('total,scored,failed,acc_argmax,acc_round,mae,rmse,spearman,near_miss,off_by_two,mean_low,mean_mid,mean_high');
    sl.Add(Format('%d,%d,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%d,%d,%.4f,%.4f,%.4f',
      [FSummary.Total, FSummary.Scored, FSummary.Failed, FSummary.AccArgmax,
      FSummary.AccRound, FSummary.Mae, FSummary.Rmse, FSummary.Spearman,
      FSummary.NearMiss, FSummary.OffByTwo, FSummary.MeanExp[0],
      FSummary.MeanExp[1], FSummary.MeanExp[2]]));
    sl.Add('');
    sl.Add('# per sample, levels 0 = low, 1 = medium, 2 = high');
    sl.Add('index,gold,p_low,p_mid,p_high,expectation,argmax');
    for i := 0 to High(FSamples) do
      begin
        if not FRowOk[i] then
          Continue;
        sl.Add(Format('%d,%d,%.4f,%.4f,%.4f,%.4f,%d',
          [i + 1, FSamples[i].Gold, FProb[i][0], FProb[i][1], FProb[i][2],
          FExp[i], ArgMaxOf(i)]));
      end;

    LayaWriteUtf8File(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaOrdForm.SaveScreenshot;
var
  fn: string;
begin
  // The audit restores the design width without pumping the queue, so re-split
  // and repaint against the client width this form really has before capturing.
  LayoutCharts;
  if FSummary.Ready and ((FStripW <> imgStrip.Width) or (FConfW <> imgConf.Width)) then
    RenderAll;

  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaOrdForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaOrdForm.TimerTick(Sender: TObject);
var
  elapsed: QWord;
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  elapsed := TickMs - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    begin
      FAttachTried := True;
      AttachService;
      Exit;
    end;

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

procedure TLayaOrdForm.FormResize(Sender: TObject);
begin
  if FLayingOut then
    Exit;
  LayoutCharts;
  if not FSummary.Ready then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FStripW = imgStrip.Width) and (FConfW = imgConf.Width) then
    Exit;
  RenderAll;
end;

procedure TLayaOrdForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
      // under the next one.
      LogLine('leaving without bye (service keeps its idle grace)');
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

procedure TLayaOrdForm.FormDestroy(Sender: TObject);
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
