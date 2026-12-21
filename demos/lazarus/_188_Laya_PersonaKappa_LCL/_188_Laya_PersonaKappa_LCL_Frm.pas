unit _188_Laya_PersonaKappa_LCL_Frm;
// ============================================================================
//  _188_Laya_PersonaKappa_LCL - prompt personas as raters, measured with kappa.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_188_Laya_PersonaKappa_VCL.
//
//  The same 24 tickets go through the same 3 option question three times, each
//  time under a different instruction set (first line support / on call engineer
//  / quality manager). Nothing about the tickets changes between the runs, so any
//  disagreement is produced by the instruction, not by the data. Fleiss' kappa
//  subtracts the agreement a rater set would show by chance; accuracy against the
//  hand labels stays next to it because three raters can agree on the wrong
//  answer, which reads very differently from three raters who disagree.
//
//  Files, all next to the exe (no absolute path anywhere):
//      <exe>_service.json / <exe>_data.csv / <exe>_run.log / <exe>_stats.csv
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line:
//      -selftest   attach, evaluate three personas, audit, close
//      -replay     rebuild the window from an existing <exe>_stats.csv, no service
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
  { One ticket. Kind is the hand label 0..2 and is only used for the accuracy
    side table: the kappa on the left needs no labels at all. }
  TLayaKappaSample = record
    Kind: Integer;
    Body: string;
  end;

  TIntArr = array of Integer;

  { One "rater". Name and Short go to the screen, Instruction to the engine. }
  TPersonaInfo = record
    Name: string;
    Short: string;
    Instruction: string;
  end;

  TLayaKappaSummary = record
    Ready: Boolean;
    Total: Integer;
    Scored: Integer;      // tickets answered by all three personas
    Failed: Integer;      // tickets with at least one missing answer
    Unanimous: Integer;   // all three picked the same class
    Majority: Integer;    // 2 against 1
    Split: Integer;       // 1 / 1 / 1
    Observed: Double;     // P_o
    Expected: Double;     // P_e
    Kappa: Double;
    Acc: array [0 .. 2] of Double;       // per persona, against the hand label
    AccAll: Double;        // all three hit the hand label
  end;

  TLayaKappaForm = class(TForm)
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
    pnlRight: TPanel;
    lblGridCaption: TLabel;
    lblBarsCaption: TLabel;
    lblNote: TLabel;
    lblRead: TLabel;
    imgGrid: TImage;
    imgBars: TImage;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FReplay: Boolean;
    FServiceReady: Boolean;
    FAutoRan: Boolean;
    FAutoPending: Boolean;
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    FSamples: array of TLayaKappaSample;
    // [persona][ticket] -> class 0..2, -1 when the service gave no usable answer
    FChoice: array [0 .. 2] of TIntArr;
    FSummary: TLayaKappaSummary;
    FClassCount: array [0 .. 2, 0 .. 2] of Integer;   // [persona, class]
    { Slow half of the work: the attach probe and the three batches behind the
      button. The window keeps painting while they run. }
    FRunner: TLayaRunner;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    { One batch per persona, and one question set each. }
    FBatches: array [0 .. 2] of TLayaBatchResult;
    FQ: array [0 .. 2] of TZ_JsonObject;
    FMs: array [0 .. 2] of Integer;   // per persona round trip
    FStates: TStringList;
    FGridW, FBarsW: Integer;          // widths the drawings were last made at
    FRendering: Boolean;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadSamples;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure EvalWork;
    procedure EvalDone;
    function BuildQuestions(const Idx: Integer): TZ_JsonObject;
    procedure RunEvaluation;
    procedure Recompute;
    procedure RenderAll;
    procedure DrawGrid;
    procedure DrawBars;
    procedure SaveStatsCsv;
    procedure LoadStatsCsv;
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaKappaForm: TLayaKappaForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1800;
  ATTACH_GIVE_UP_MS = 3000;
  AUDIT_MIN_WIDTH = 1100;

  // Engine side option names. They never change: the personas only change the
  // instructions, otherwise the three runs would not be comparable.
  CLASS_KEY: array [0 .. 2] of string = ('billing', 'bug', 'howto');
  CLASS_UI: array [0 .. 2] of string = ('账单', '故障', '用法');

  // Named PERSONAS, not PERSONA: Pascal is case insensitive and the builder
  // takes a parameter called Idx, a constant named after it would collide.
  PERSONAS: array [0 .. 2] of TPersonaInfo = (
    (Name: '一线客服（按字面诉求）';
     Short: '客服';
     Instruction: 'You are a first line support agent and you read the ticket literally. ' +
       'billing = money, invoices, refunds, plan or seat changes. ' +
       'bug = something is broken, errors out, or behaves unlike it used to. ' +
       'howto = the customer asks how to do something and reports no fault.'),
    (Name: '值班工程师（要不要动代码）';
     Short: '工程';
     Instruction: 'You are the on call engineer. Read the ticket as "does this need a change to ' +
       'code, configuration or data?". bug if such a change is needed, howto if the customer can ' +
       'be unblocked with instructions, billing if the matter is only about money or contracts.'),
    (Name: '质量经理（按业务影响）';
     Short: '质量';
     Instruction: 'You are the support quality manager and you judge by business impact. ' +
       'billing if money or contract terms are at risk, bug if the product fails for users, ' +
       'howto if the customer only needs guidance and nothing is at risk.'));

  { The author's hand written set: 24 tickets, eight per class. A three line
    starter gives three tickets, kappa on three items is noise, and the grid would
    show three rows in a 224 px plate. }
  STARTER: array [0 .. 23] of string = (
    'billing|发票抬头写错了两个字，能不能改成公司全称？',
    'billing|上周申请的退款到现在还没到账，帮我查一下进度。',
    'billing|要把团队版升到企业版，差价是怎么补的？',
    'billing|这个月账单被扣了两次，同一笔订单重复收费。',
    'billing|优惠券在结算页没有抵扣，订单金额是原价。',
    'billing|合同下个月续费，价格会不会按新价目表走？',
    'billing|席位费是按人头算还是按活跃账号算？',
    'billing|我们想换支付方式，从对公转账改成在线支付，怎么弄？',
    'bug|导出 CSV 的中文全是问号，Excel 打开是乱码。',
    'bug|登录接口偶尔返回 500，重试几次又能进去。',
    'bug|上传超过 30MB 的附件就会卡在 99% 不动。',
    'bug|报表里的合计和明细加起来对不上，差了几十条。',
    'bug|站内通知延迟两小时才收到，邮件却准时。',
    'bug|搜索结果为空，但这条记录在后台确实存在。',
    'bug|工单里的附件点开是白屏，换浏览器也一样。',
    'bug|移动端切到后台再回来会闪退，安卓和 iOS 都有。',
    'howto|怎么把新同事加进团队并分配只读权限？',
    'howto|API key 在哪里生成？想接你们的数据接口。',
    'howto|想把三个月的数据导出来做分析，有推荐的做法吗？',
    'howto|系统里的角色和权限是怎么对应的，有没有对照表？',
    'howto|Webhook 要填的地址格式是什么，能给个例子吗？',
    'howto|时区显示不对，怎么改成北京时间？',
    'howto|历史工单能批量导入吗，模板在哪里下载？',
    'howto|单点登录要怎么接？我们用的是自家的 IdP。');

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

function ClassColor(const C: Integer): TColor;
begin
  case C of
    0: Result := RGBToColor(78, 155, 232);     // billing - blue
    1: Result := RGBToColor(232, 122, 92);     // bug     - orange
    2: Result := RGBToColor(102, 196, 138);    // howto   - green
  else
    Result := RGBToColor(58, 65, 78);          // no answer
  end;
end;

{ Pads to Width screen columns: a CJK glyph takes two columns in the console
  font, counting characters would leave the numeric columns ragged. }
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

function KappaBandName(const K: Double): string;
begin
  if K < 0 then
    Result := '低于随机'
  else if K < 0.20 then
    Result := '轻微一致'
  else if K < 0.40 then
    Result := '一般一致'
  else if K < 0.60 then
    Result := '中等一致'
  else if K < 0.80 then
    Result := '显著一致'
  else
    Result := '几乎完全一致';
end;

procedure TLayaKappaForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FReplay := FindCmdLineSwitch('replay');
  FServiceReady := False;
  FAutoRan := False;
  FAutoPending := False;
  FAttachTried := False;
  FSummary.Ready := False;
  FRendering := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  FLog.Write_('replay     : ' + BoolToStr(FReplay, True));

  Caption := FBaseName + '  -  多视角一致性';
  lblService.Caption := '服务：尚未检查';
  lblKpi.Caption := '';
  lblNote.Caption := '尚未运行：连接服务后点【运行评估】。';
  lblRead.Caption := '怎么读：左上每行一张工单，三列是三种提示视角的判定（蓝=账单、橙=故障、绿=用法），最右列是一致度。'
    + '左下是每个视角判成三类的次数，能看到提示把标签推向哪儿。κ 已经把碰巧一致扣掉：0 等于随机，1 等于完全一致，负数等于比随机还差。';
  mmoTable.Lines.Clear;
  mmoLog.Lines.Clear;

  LoadSamples;
  if FReplay then
    lblService.Caption := '服务：回放模式（读 _stats.csv，不连服务）';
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

{ Reads <exe>_data.csv, "kind|text". Missing file: the author's 24 tickets are
  written so a copied folder runs. }
procedure TLayaKappaForm.LoadSamples;
var
  fn, raw, line, key: string;
  sl: TStringList;
  i, p, k: Integer;

  procedure AddSample(const Kind: Integer; const T: string);
  begin
    SetLength(FSamples, Length(FSamples) + 1);
    FSamples[High(FSamples)].Kind := Kind;
    FSamples[High(FSamples)].Body := Trim(T);
  end;

begin
  SetLength(FSamples, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.Add('# kind|text   kind = billing, bug, howto (hand label, used only for the accuracy column)');
        sl.Add('# 24 tickets, eight per class. Same tickets go through three prompt personas.');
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
        key := LowerCase(Trim(Copy(line, 1, p - 1)));
        k := -1;
        for p := Low(CLASS_KEY) to High(CLASS_KEY) do
          if key = CLASS_KEY[p] then
            k := p;
        if k < 0 then
          Continue;
        AddSample(k, Copy(line, Pos('|', line) + 1, Length(line)));
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d tickets from %s',
    [Length(FSamples), ExtractFileName(fn)]));

  mmoData.Lines.BeginUpdate;
  try
    mmoData.Lines.Clear;
    mmoData.Lines.Add('共 ' + IntToStr(Length(FSamples)) + ' 张工单（标签只用于右侧准确率）：');
    for i := 0 to High(FSamples) do
      mmoData.Lines.Add(Format('%2d %-4s %s',
        [i + 1, CLASS_UI[FSamples[i].Kind], FSamples[i].Body]));
  finally
    mmoData.Lines.EndUpdate;
  end;
end;

procedure TLayaKappaForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaKappaForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaKappaForm.AttachService;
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

procedure TLayaKappaForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaKappaForm.AttachDone;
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

procedure TLayaKappaForm.btnConnectClick(Sender: TObject);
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

procedure TLayaKappaForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务未连接：请先启动 laya，再点【连接服务】');
      Exit;
    end;
  RunEvaluation;
end;

{ One choice question, three options, one instruction set. Only the instructions
  differ between personas; the option names stay identical or the three runs
  would not be measuring the same thing. }
function TLayaKappaForm.BuildQuestions(const Idx: Integer): TZ_JsonObject;
var
  q: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  q := LayaAddChoice(Result, 'route', PERSONAS[Idx].Instruction);
  LayaChoiceOption(q, CLASS_KEY[0], 'money, invoices, refunds, plan or seat changes');
  LayaChoiceOption(q, CLASS_KEY[1], 'something is broken, errors out or misbehaves');
  LayaChoiceOption(q, CLASS_KEY[2], 'the customer asks how to do something, no fault reported');
end;

{ Three batches, one per persona, over the same ticket list. Everything after the
  network part is local arithmetic. A ticket missing any of the three answers is
  excluded from kappa instead of being counted as disagreement, because a dead
  request is not a rater opinion. }
procedure TLayaKappaForm.RunEvaluation;
var
  i, p: Integer;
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
  SetStatus(Format('正在批量询问 laya（%d 张工单，3 个 persona）…', [Length(FSamples)]));

  FStates := TStringList.Create;
  for i := 0 to High(FSamples) do
    FStates.Add(FSamples[i].Body);

  // One question set per persona: only the instruction differs, the option
  // names must stay identical or the three raters are not on the same scale.
  for p := 0 to 2 do
    FQ[p] := BuildQuestions(p);

  TLayaBusy.Show(Self, '正在计算…', '正在批量询问 laya（3 个 persona）…');
  FRunner.Start(@EvalWork, @EvalDone);
end;

procedure TLayaKappaForm.EvalWork;
var
  p, t0: QWord;
begin
  for p := 0 to 2 do
    begin
      t0 := TickMs;
      FBatches[p] := FClient.PredictBatch(FStates, FQ[p], '', 8, 'message');
      FMs[p] := Integer(TickMs - t0);
    end;
end;

procedure TLayaKappaForm.EvalDone;
var
  res: TLayaResult;
  a: TLayaAnswer;
  i, p, okAll, miss: Integer;

  function ClassIndexOf(const Text: string): Integer;
  var
    c: Integer;
  begin
    Result := -1;
    for c := 0 to 2 do
      if SameText(Trim(Text), CLASS_KEY[c]) then
        Exit(c);
  end;

begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  for p := 0 to 2 do
    FreeAndNil(FQ[p]);
  if FSelfTest then
    begin
      FRunDoneTick := TickMs;
      FShotTick := 2;
    end;

  try
    for p := 0 to 2 do
      begin
        LogLine(Format('batch %d/%d returned in %d ms: ok=%s count=%d succeeded=%d',
          [p + 1, 3, FMs[p], BoolToStr(FBatches[p].Ok, True),
          FBatches[p].Count, FBatches[p].Succeeded]));
        if not FBatches[p].Ok then
          begin
            LogLine('batch failed: ' + FBatches[p].ErrorMessage.Text);
            SetStatus('批量调用失败：' + FBatches[p].ErrorMessage.Text);
            Exit;
          end;
      end;

    // Per persona, per ticket: the class it picked, or -1 when the service gave
    // no usable answer. A dead request is not a rater opinion.
    for p := 0 to 2 do
      begin
        SetLength(FChoice[p], Length(FSamples));
        for i := 0 to High(FSamples) do
          FChoice[p][i] := -1;
      end;

    for p := 0 to 2 do
      for i := 0 to High(FSamples) do
        begin
          if i >= FBatches[p].Count then
            Continue;
          res := FBatches[p].Item(i);
          if not res.Ok then
            Continue;
          a := res.Answer('route');
          if Trim(a.Choice.Text) = '' then
            Continue;
          FChoice[p][i] := ClassIndexOf(a.Choice.Text);
        end;

    okAll := 0;
    miss := 0;
    for i := 0 to High(FSamples) do
      begin
        if (FChoice[0][i] < 0) or (FChoice[1][i] < 0) or (FChoice[2][i] < 0) then
          Inc(miss)
        else
          Inc(okAll);
      end;

    if okAll = 0 then
      begin
        SetStatus('没有任何一张工单拿到三份有效判断，无法统计一致性');
        Exit;
      end;

    FSummary.Ready := True;
    FSummary.Total := Length(FSamples);
    FSummary.Scored := okAll;
    FSummary.Failed := miss;
    Recompute;

    LogLine(Format('stats: n=%d unanimous=%d majority=%d split=%d Po=%.4f Pe=%.4f kappa=%.4f',
      [okAll, FSummary.Unanimous, FSummary.Majority, FSummary.Split,
      FSummary.Observed, FSummary.Expected, FSummary.Kappa]));

    SaveStatsCsv;
    RenderAll;
    SetStatus(Format('完成：%d 张工单，三方一致 %d 张，Fleiss κ %.3f（%s）',
      [okAll, FSummary.Unanimous, FSummary.Kappa, KappaBandName(FSummary.Kappa)]));
  finally
    btnConnect.Enabled := True;
    btnRun.Enabled := FServiceReady;
    Screen.Cursor := crDefault;
  end;
end;

{ Folds the three choice vectors into Fleiss' kappa, the agreement buckets and
  the accuracy side table. Fleiss, not Cohen: the raters here are three different
  instruction sets, and Cohen's kappa only fits two. }
procedure TLayaKappaForm.Recompute;
var
  i, p, c, cnt, agreeSum, hit, allHit: Integer;
  n, cells: Integer;
  pClass: array [0 .. 2] of Double;
  pc: Double;
  pick: array [0 .. 2] of Integer;
begin
  for p := 0 to 2 do
    for c := 0 to 2 do
      FClassCount[p][c] := 0;
  for c := 0 to 2 do
    pClass[c] := 0;

  FSummary.Unanimous := 0;
  FSummary.Majority := 0;
  FSummary.Split := 0;
  agreeSum := 0;
  allHit := 0;
  n := 0;

  for i := 0 to High(FSamples) do
    begin
      if (FChoice[0][i] < 0) or (FChoice[1][i] < 0) or (FChoice[2][i] < 0) then
        Continue;
      Inc(n);

      for c := 0 to 2 do
        pick[c] := 0;
      for p := 0 to 2 do
        begin
          Inc(pick[FChoice[p][i]]);
          Inc(FClassCount[p][FChoice[p][i]]);
        end;

      // agreements inside this item: one pair per matching rater pair
      for c := 0 to 2 do
        agreeSum := agreeSum + (pick[c] * (pick[c] - 1)) div 2;

      if (pick[0] = 3) or (pick[1] = 3) or (pick[2] = 3) then
        Inc(FSummary.Unanimous)
      else if (pick[0] = 1) and (pick[1] = 1) and (pick[2] = 1) then
        Inc(FSummary.Split)
      else
        Inc(FSummary.Majority);

      if (FChoice[0][i] = FSamples[i].Kind) and (FChoice[1][i] = FSamples[i].Kind) and
        (FChoice[2][i] = FSamples[i].Kind) then
        Inc(allHit);
    end;

  if n = 0 then
    Exit;

  cells := n * 3;
  for c := 0 to 2 do
    begin
      cnt := 0;
      for p := 0 to 2 do
        Inc(cnt, FClassCount[p][c]);
      pClass[c] := cnt / cells;
    end;

  FSummary.Observed := agreeSum / (n * 3);
  pc := 0;
  for c := 0 to 2 do
    pc := pc + Sqr(pClass[c]);
  FSummary.Expected := pc;

  if Abs(1 - pc) < 1E-9 then
    FSummary.Kappa := 0     // model put every single answer in one class
  else
    FSummary.Kappa := (FSummary.Observed - pc) / (1 - pc);

  for p := 0 to 2 do
    begin
      hit := 0;
      for i := 0 to High(FSamples) do
        if (FChoice[p][i] >= 0) and (FChoice[p][i] = FSamples[i].Kind) then
          Inc(hit);
      FSummary.Acc[p] := hit / n;
    end;
  FSummary.AccAll := allHit / n;

  FLog.Write_(Format('kappa      : Po=%.4f Pe=%.4f k=%.4f cells=%d/%d',
    [FSummary.Observed, FSummary.Expected, FSummary.Kappa, n * 3, cells]));
end;

procedure TLayaKappaForm.RenderAll;
var
  i, p: Integer;
  sl: TStringList;
  txt: array [0 .. 2] of string;
  same: Boolean;
  minAcc: Double;
  maxCnt, maxCls: Integer;
begin
  if not FSummary.Ready then
    Exit;
  if FRendering then
    Exit;
  FRendering := True;
  try
    lblKpi.Caption := Format(
      '三方完全一致 %d / %d 张' + LineEnding +
      '2 比 1  %d 张   三种都不同 %d 张' + LineEnding +
      'Fleiss κ %.3f（%s）' + LineEnding +
      '一致率 P_o %.1f%%   期望一致 P_e %.1f%%' + LineEnding +
      '与人工标签：客服 %.0f%% / 工程 %.0f%% / 质量 %.0f%%' + LineEnding +
      '三方同时判对 %.0f%%',
      [FSummary.Unanimous, FSummary.Scored, FSummary.Majority, FSummary.Split,
      FSummary.Kappa, KappaBandName(FSummary.Kappa), FSummary.Observed * 100,
      FSummary.Expected * 100, FSummary.Acc[0] * 100, FSummary.Acc[1] * 100,
      FSummary.Acc[2] * 100, FSummary.AccAll * 100]);

    minAcc := FSummary.Acc[0];
    if FSummary.Acc[1] < minAcc then
      minAcc := FSummary.Acc[1];
    if FSummary.Acc[2] < minAcc then
      minAcc := FSummary.Acc[2];

    // Two very different stories hide behind the same kappa: raters who agree
    // because the label is real, and raters who agree because the instruction
    // dominates the text. Accuracy is what separates them, so it is quoted in
    // both branches.
    if FSummary.Kappa >= 0.6 then
      lblNote.Caption := Format(
        'κ %.2f：三类判定基本由工单本身决定，换提示也换不掉结论（最弱视角准确率 %.0f%%）。'
        + '这种一致性才可以直接拿去做自动分派。',
        [FSummary.Kappa, minAcc * 100])
    else if FSummary.Kappa >= 0.4 then
      lblNote.Caption := Format(
        'κ %.2f：中等一致。提示换一种说法，约有三成工单会被判到别的类里，'
        + '用哪种提示就成了产品决策；三视角准确率 %.0f%% / %.0f%% / %.0f%%，也别只看一致的那部分。',
        [FSummary.Kappa, FSummary.Acc[0] * 100, FSummary.Acc[1] * 100, FSummary.Acc[2] * 100])
    else
      begin
        same := FSummary.Unanimous > (FSummary.Scored div 2);
        if same then
          lblNote.Caption := Format(
            'κ %.2f：一致的比例看着不低（%d/%d 张全同），但扣掉期望一致 %.0f%% 之后几乎没有剩，'
            + '因为模型把大多数工单都塞进同一类（见左下柱图）。这不是一致，这是塌缩。',
            [FSummary.Kappa, FSummary.Unanimous, FSummary.Scored, FSummary.Expected * 100])
        else
          lblNote.Caption := Format(
            'κ %.2f：换一种提示就换一种答案（完全一致只有 %d/%d 张，2 比 1 有 %d 张）。'
            + '说明分派结论主要由提示措辞决定，而不是工单内容；这种模型不能直接接自动路由。',
            [FSummary.Kappa, FSummary.Unanimous, FSummary.Scored, FSummary.Majority]);
      end;

    // A single persona that puts nearly every ticket in one class makes the
    // expected agreement soar and drives kappa negative even though "agreement"
    // looks fine. Name that persona explicitly, otherwise the reader blames the
    // data instead of the prompt.
    for p := 0 to 2 do
      begin
        maxCnt := 0;
        maxCls := 0;
        for i := 0 to 2 do
          if FClassCount[p][i] > maxCnt then
            begin
              maxCnt := FClassCount[p][i];
              maxCls := i;
            end;
        if (FSummary.Scored > 0) and (maxCnt / FSummary.Scored >= 0.9) then
          lblNote.Caption := lblNote.Caption + Format(' 注意：%s 视角 %d/%d 张全判成「%s」——单类塌缩。',
            [PERSONAS[p].Short, maxCnt, FSummary.Scored, CLASS_UI[maxCls]]);
      end;

    lblGridCaption.Caption := Format('每张工单 × 三种提示视角（共 %d 张；蓝=账单 橙=故障 绿=用法；最右列 绿=3/3 黄=2/1 红=全不同）',
      [FSummary.Scored]);
    lblBarsCaption.Caption := '每个视角把工单判成三类的次数（同一份数据，只换提示）';

    // Filled once, not on every resize: RenderAll is also the resize path and
    // rewriting 24 memo lines on each drag makes the window crawl.
    if mmoTable.Lines.Count = 0 then
      begin
        sl := TStringList.Create;
        try
          // DispPad counts a CJK glyph as two columns, otherwise the numeric
          // columns drift as soon as a label is Chinese.
          sl.Add(DispPad('idx', 5) + DispPad('标签', 7) + DispPad('客服', 7) +
            DispPad('工程', 7) + DispPad('质量', 7) + '一致度');
          for i := 0 to High(FSamples) do
            begin
              for p := 0 to 2 do
                if FChoice[p][i] < 0 then
                  txt[p] := '?'
                else
                  txt[p] := CLASS_UI[FChoice[p][i]];

              if (FChoice[0][i] < 0) or (FChoice[1][i] < 0) or (FChoice[2][i] < 0) then
                sl.Add(DispPad(IntToStr(i + 1), 5) + DispPad(CLASS_UI[FSamples[i].Kind], 7) +
                  DispPad(txt[0], 7) + DispPad(txt[1], 7) + DispPad(txt[2], 7) + '缺')
              else if (FChoice[0][i] = FChoice[1][i]) and (FChoice[1][i] = FChoice[2][i]) then
                sl.Add(DispPad(IntToStr(i + 1), 5) + DispPad(CLASS_UI[FSamples[i].Kind], 7) +
                  DispPad(txt[0], 7) + DispPad(txt[1], 7) + DispPad(txt[2], 7) + '3/3 三方一致')
              else if (FChoice[0][i] = FChoice[1][i]) or (FChoice[1][i] = FChoice[2][i]) or
                (FChoice[0][i] = FChoice[2][i]) then
                sl.Add(DispPad(IntToStr(i + 1), 5) + DispPad(CLASS_UI[FSamples[i].Kind], 7) +
                  DispPad(txt[0], 7) + DispPad(txt[1], 7) + DispPad(txt[2], 7) + '2/1 两个一致')
              else
                sl.Add(DispPad(IntToStr(i + 1), 5) + DispPad(CLASS_UI[FSamples[i].Kind], 7) +
                  DispPad(txt[0], 7) + DispPad(txt[1], 7) + DispPad(txt[2], 7) + '1/1/1 三种都不同');
            end;
          mmoTable.Lines.Assign(sl);
        finally
          sl.Free;
        end;
      end;

    DrawGrid;
    DrawBars;

    FGridW := imgGrid.Width;
    FBarsW := imgBars.Width;
  finally
    FRendering := False;
  end;
end;

{ Ticket grid: one row per ticket, three persona columns, one agreement column.
  Row height is computed from the widget, so resizing the form re-fits instead of
  clipping the last tickets. Both plates are composed in a TBitmap: in LCL a
  TImage has no backing surface, so drawing on its canvas is lost on repaint. }
procedure TLayaKappaForm.DrawGrid;
var
  bmp: TBitmap;
  i, p, n, x0, y0, right, agreeW, colW, rh, x, y, x1, y1, x2, y2: Integer;
  s: string;

  function AgreeText(const Idx: Integer): string;
  var
    a, b, c: Integer;
  begin
    a := FChoice[0][Idx];
    b := FChoice[1][Idx];
    c := FChoice[2][Idx];
    if (a < 0) or (b < 0) or (c < 0) then
      Exit('缺');
    if (a = b) and (b = c) then
      Exit('3/3');
    if (a = b) or (b = c) or (a = c) then
      Exit('2/1');
    Result := '1/1/1';
  end;

  function AgreeColor(const Idx: Integer): TColor;
  begin
    if (FChoice[0][Idx] < 0) or (FChoice[1][Idx] < 0) or (FChoice[2][Idx] < 0) then
      Exit(RGBToColor(70, 52, 52));
    if (FChoice[0][Idx] = FChoice[1][Idx]) and (FChoice[1][Idx] = FChoice[2][Idx]) then
      Exit(RGBToColor(46, 92, 66));
    if (FChoice[0][Idx] = FChoice[1][Idx]) or (FChoice[1][Idx] = FChoice[2][Idx]) or
      (FChoice[0][Idx] = FChoice[2][Idx]) then
      Exit(RGBToColor(104, 88, 44));
    Result := RGBToColor(96, 52, 48);
  end;

begin
  n := FSummary.Scored;
  if (n = 0) or (imgGrid.Width < 120) or (imgGrid.Height < 60) then
    Exit;

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgGrid.Width, imgGrid.Height);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    x0 := 26;      // ticket number gutter
    y0 := 22;
    agreeW := 56;
    right := bmp.Width - 6;
    colW := (right - agreeW - x0) div 3;
    if colW < 10 then
      Exit;
    rh := (bmp.Height - y0 - 6) div n;
    if rh < 2 then
      rh := 2;

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -11;   // 8 pt
    bmp.Canvas.Font.Color := RGBToColor(190, 200, 214);

    for p := 0 to 2 do
      bmp.Canvas.TextOut(x0 + p * colW + 4, 2, PERSONAS[p].Short);
    bmp.Canvas.TextOut(x0 + 3 * colW + 6, 2, '一致度');

    for i := 0 to n - 1 do
      begin
        y1 := y0 + i * rh;
        // one pixel gap so 24 rows do not melt into a single block
        y2 := y1 + rh - 2;
        for p := 0 to 2 do
          begin
            x1 := x0 + p * colW;
            x2 := x1 + colW - 2;
            bmp.Canvas.Brush.Style := bsSolid;
            bmp.Canvas.Brush.Color := ClassColor(FChoice[p][i]);
            bmp.Canvas.FillRect(Rect(x1, y1, x2, y2));
          end;
        x1 := x0 + 3 * colW + 4;
        x2 := right;
        bmp.Canvas.Brush.Color := AgreeColor(i);
        bmp.Canvas.FillRect(Rect(x1, y1, x2, y2));
        bmp.Canvas.Brush.Style := bsClear;
        if rh >= 14 then
          begin
            s := AgreeText(i);
            bmp.Canvas.Font.Color := RGBToColor(226, 232, 240);
            bmp.Canvas.TextOut(x1 + 4, y1 + (rh - 12) div 2, s);
          end;
        if rh >= 11 then
          begin
            s := IntToStr(i + 1);
            bmp.Canvas.Font.Color := RGBToColor(150, 162, 178);
            bmp.Canvas.TextOut(x0 - 4 - bmp.Canvas.TextWidth(s), y1 + (rh - 12) div 2, s);
            bmp.Canvas.Font.Color := RGBToColor(226, 232, 240);
          end;
      end;

    bmp.Canvas.Brush.Style := bsSolid;
    imgGrid.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ Grouped bars: three personas, three classes each. Counts are printed above the
  bars because the whole point is "which class did this instruction push the
  tickets into", and that is a number, not a shade. }
procedure TLayaKappaForm.DrawBars;
var
  bmp: TBitmap;
  p, c, maxV, gw, bw, gap, base, h, x, barH: Integer;
  s: string;
begin
  if (imgBars.Width < 120) or (imgBars.Height < 60) then
    Exit;

  bmp := TBitmap.Create;
  try
    bmp.SetSize(imgBars.Width, imgBars.Height);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := RGBToColor(24, 27, 33);
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);

    maxV := 1;
    for p := 0 to 2 do
      for c := 0 to 2 do
        if FClassCount[p][c] > maxV then
          maxV := FClassCount[p][c];

    base := bmp.Height - 24;
    // keep room for the count printed above the tallest bar
    h := base - 20;
    if h < 2 then
      h := 2;
    gw := (bmp.Width - 20) div 3;
    bw := (gw - 40) div 3;
    if bw < 4 then
      bw := 4;

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -11;

    for p := 0 to 2 do
      begin
        gap := 20;
        for c := 0 to 2 do
          begin
            x := 10 + p * gw + gap + c * bw;
            barH := 0;
            if maxV > 0 then
              barH := (FClassCount[p][c] * h) div maxV;
            if (FClassCount[p][c] > 0) and (barH < 2) then
              barH := 2;      // never let a count of 1 vanish
            bmp.Canvas.Brush.Style := bsSolid;
            bmp.Canvas.Brush.Color := ClassColor(c);
            bmp.Canvas.FillRect(Rect(x, base - barH, x + bw - 3, base));
            bmp.Canvas.Brush.Style := bsClear;
            bmp.Canvas.Font.Color := RGBToColor(214, 222, 232);
            s := IntToStr(FClassCount[p][c]);
            bmp.Canvas.TextOut(x + (bw - 3) div 2 - bmp.Canvas.TextWidth(s) div 2,
              base - barH - 14, s);
          end;
        bmp.Canvas.Font.Color := RGBToColor(190, 200, 214);
        s := PERSONAS[p].Short;
        bmp.Canvas.TextOut(10 + p * gw + gap + (3 * bw) div 2 - bmp.Canvas.TextWidth(s) div 2,
          base + 4, s);
      end;

    bmp.Canvas.Pen.Color := RGBToColor(96, 106, 120);
    bmp.Canvas.MoveTo(10, base);
    bmp.Canvas.LineTo(bmp.Width - 10, base);

    bmp.Canvas.Brush.Style := bsSolid;
    imgBars.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ Replay: rebuild the window from a previous _stats.csv without touching the
  service. Makes the layout workable in seconds instead of the minutes a real run
  costs, and it lets a reader re-open yesterday's numbers offline. }
procedure TLayaKappaForm.LoadStatsCsv;
var
  fn, raw, line: string;
  sl: TStringList;
  i, p, row: Integer;
  parts: array of string;

  function ClassByName(const S: string): Integer;
  var
    c: Integer;
  begin
    Result := -1;
    for c := 0 to 2 do
      if SameText(Trim(S), CLASS_KEY[c]) then
        Exit(c);
  end;

begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  if not FileExists(fn) then
    begin
      LogLine('replay: no ' + ExtractFileName(fn) + ', nothing to replay');
      Exit;
    end;

  for p := 0 to 2 do
    SetLength(FChoice[p], Length(FSamples));
  for p := 0 to 2 do
    for i := 0 to High(FSamples) do
      FChoice[p][i] := -1;

  raw := LayaReadTextFile(fn);
  sl := TStringList.Create;
  try
    sl.Text := raw;
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') or (line[1] = 'i') then
          Continue;
        parts := line.Split([',']);
        if Length(parts) < 5 then
          Continue;
        row := StrToIntDef(parts[0], 0) - 1;
        if (row < 0) or (row > High(FSamples)) then
          Continue;
        FChoice[0][row] := ClassByName(parts[2]);
        FChoice[1][row] := ClassByName(parts[3]);
        FChoice[2][row] := ClassByName(parts[4]);
      end;
  finally
    sl.Free;
  end;

  FSummary.Ready := True;
  FSummary.Total := Length(FSamples);
  FSummary.Scored := Length(FSamples);
  FSummary.Failed := 0;
  Recompute;
  RenderAll;
  LogLine(Format('replay: kappa=%.4f from %s', [FSummary.Kappa, ExtractFileName(fn)]));
  SetStatus(Format('回放：%s，Fleiss κ %.3f（%s）',
    [ExtractFileName(fn), FSummary.Kappa, KappaBandName(FSummary.Kappa)]));
end;

procedure TLayaKappaForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# summary, Fleiss kappa over 3 prompt personas x 3 classes');
    sl.Add('tickets,scored,failed,unanimous,majority,split,p_observed,p_expected,kappa,acc_persona1,acc_persona2,acc_persona3,acc_all');
    sl.Add(Format('%d,%d,%d,%d,%d,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f',
      [FSummary.Total, FSummary.Scored, FSummary.Failed, FSummary.Unanimous,
      FSummary.Majority, FSummary.Split, FSummary.Observed, FSummary.Expected,
      FSummary.Kappa, FSummary.Acc[0], FSummary.Acc[1], FSummary.Acc[2],
      FSummary.AccAll]));
    sl.Add('');
    sl.Add('# per ticket: gold label and the three persona choices (billing/bug/howto, empty = no answer)');
    sl.Add('index,gold,persona1,persona2,persona3,agreement');
    for i := 0 to High(FSamples) do
      begin
        sl.Add(Format('%d,%s,%s,%s,%s,%s', [i + 1, CLASS_KEY[FSamples[i].Kind],
          IfThen(FChoice[0][i] >= 0, CLASS_KEY[Max(0, FChoice[0][i])], ''),
          IfThen(FChoice[1][i] >= 0, CLASS_KEY[Max(0, FChoice[1][i])], ''),
          IfThen(FChoice[2][i] >= 0, CLASS_KEY[Max(0, FChoice[2][i])], ''),
          IfThen((FChoice[0][i] = FChoice[1][i]) and (FChoice[1][i] = FChoice[2][i]) and
          (FChoice[0][i] >= 0), 'all3',
          IfThen((FChoice[0][i] < 0) or (FChoice[1][i] < 0) or (FChoice[2][i] < 0), 'missing',
          IfThen((FChoice[0][i] = FChoice[1][i]) or (FChoice[1][i] = FChoice[2][i]) or
          (FChoice[0][i] = FChoice[2][i]), '2of3', 'all-different')))]));
      end;

    LayaWriteUtf8File(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaKappaForm.SaveScreenshot;
var
  fn: string;
begin
  // The audit restores the design width without pumping the queue, so repaint
  // when a plate's width moved and the picture still belongs to the old size.
  if FSummary.Ready and ((FGridW <> imgGrid.Width) or (FBarsW <> imgBars.Width)) then
    RenderAll;

  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaKappaForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaKappaForm.TimerTick(Sender: TObject);
var
  elapsed: QWord;
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  elapsed := TickMs - FStartTick;

  if FReplay then
    begin
      // no service needed: the csv already holds the three choices per ticket
      if FShotTick = 0 then
        begin
          FShotTick := 1;
          LoadStatsCsv;
          FRunDoneTick := TickMs;
          FShotTick := 2;
        end
      else if (FShotTick = 2) and (TickMs - FRunDoneTick >= SELFTEST_SETTLE) then
        begin
          FShotTick := 3;
          LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
          Close;
        end;
      Exit;
    end;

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
      LogLine('selftest: running evaluation (3 personas)');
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

{ Both plates are bitmaps sized to their TImage, so a new width needs a repaint.
  The guard compares against the width that was actually drawn, which also stops
  the resize notification from looping. }
procedure TLayaKappaForm.FormResize(Sender: TObject);
begin
  if not FSummary.Ready then
    Exit;
  if FRunner.Busy or FRendering then
    Exit;
  if (FGridW = imgGrid.Width) and (FBarsW = imgBars.Width) then
    Exit;
  RenderAll;
end;

procedure TLayaKappaForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaKappaForm.FormDestroy(Sender: TObject);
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
