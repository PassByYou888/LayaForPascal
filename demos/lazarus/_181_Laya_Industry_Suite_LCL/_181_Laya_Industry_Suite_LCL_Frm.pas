unit _181_Laya_Industry_Suite_LCL_Frm;
// ============================================================================
//  _181_Laya_Industry_Suite_LCL - one decision desk, four trades, one engine.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_181_Laya_Industry_Suite (VCL).
//
//  The point of the demo is that laya is not a ticket-triage model. The same
//  checkpoint answers a different question set per trade, and the window around
//  it never changes, because the *shape* of the answer never changes:
//
//      e-commerce      claim type      + buyer emotion + fraud / abuse risk
//      medical         department      + urgency       + needs emergency care
//      manufacturing   defect type     + severity      + stop the line
//      logistics       exception type  + time pressure + pay compensation
//
//  Three answers per trade: a label with probabilities, a 0..3 level with a
//  per-trade legend, and a yes/no risk. The gate that turns them into an action
//  is a human policy living in this source (GATE_AUTO / GATE_CONFIRM /
//  RISK_THRESHOLD), not the model's own route field - that is the point of the
//  "risk can only raise the level, never lower it" rule below.
//
//  Trade 2 (medical) is deliberately marked RiskGates = False: a triage
//  suggestion must never be auto-dispatched, so its risk answer informs the
//  officer and cannot buy automation. Its caption says "分诊建议，不构成诊断".
//
//  Files, all next to the exe (copy the folder anywhere, it runs):
//      <exe>_cases.txt   the twenty sample records, written on every start
//      <exe>_output.csv  the saved trade's batch result (UTF-8 + BOM)
//      <exe>_run.log     everything the window shows
//      <exe>_service.json / _screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, 1 card, 3 batches, restore, audit, close.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, Grids,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager, Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TIndustryCase = record
    Id: string;
    Title: string;
    Body: string;
    Expect: string;          // expected label, used for the accuracy note only
  end;

  TIndustry = record
    Key: string;
    Name: string;
    UnitCaption: string;                  // what answer 1 means in this trade
    SigCap: array [0 .. 1] of string;     // captions of answers 2 and 3
    RiskGates: Boolean;                   // risk may gate, or only inform
    Cases: array of TIndustryCase;
  end;

  TLayaIndustrySuiteForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblIndustry: TLabel;
    cbIndustry: TComboBox;
    lblSub: TLabel;
    btnConnect: TButton;
    sbMain: TStatusBar;
    pnlFooter: TPanel;
    mmoLog: TMemo;
    pnlBatch: TPanel;
    lblBatchCap: TLabel;
    btnBatch: TButton;
    grid: TStringGrid;
    pnlLeft: TPanel;
    lblCaseHint: TLabel;
    lblHint: TLabel;
    cbCase: TComboBox;
    mmoCase: TMemo;
    btnRun: TButton;
    pnlRight: TPanel;
    lblDeptCap: TLabel;
    imgDept: TImage;
    lblGate: TLabel;
    lblUrg: TLabel;
    imgUrg: TImage;
    lblEmo: TLabel;
    imgEmo: TImage;
    lblDetail: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure BarsResize(Sender: TObject);
    procedure ScaleResize(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure btnBatchClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure cbCaseChange(Sender: TObject);
    procedure cbIndustryChange(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FStartRequested: Boolean;
    FStage: Integer;
    FStageTick: QWord;
    FInd: Integer;
    FIndustries: array of TIndustry;
    FAutoCount, FConfirmCount, FReviewCount: Integer;
    { Slow half of the work: the attach probe and the predict behind the
      button. The window keeps painting while they run. }
    FRunner: TLayaRunner;
    FAttachTried: Boolean;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FHasResult: Boolean;         // FRes holds a finished card, safe to repaint
    FBarWidth, FUrgWidth, FEmoWidth: Integer;   // width the cached card was drawn at
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FJobInd: Integer;
    FJobSave: Boolean;
    { Trade 0's table, kept as text so the closing screenshot can show a
      populated table next to a single-record card without paying for a fifth
      batch call. The numbers are still the ones the service returned. }
    FTableCache: TStringList;
    FCacheCap: string;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure InitIndustries;
    procedure SaveCaseList;
    procedure FillIndustryCombo;
    procedure ApplyIndustry;
    procedure FillCaseCombo;
    procedure ShowCase(Index: Integer);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure OneWork;
    procedure OneDone;
    procedure BatchWork;
    procedure BatchDone;
    procedure RunOne;
    procedure RunBatchFor(const Ind: Integer; const SaveIt: Boolean);
    procedure RenderOne(const R: TLayaResult);
    procedure RepaintCard;
    procedure PaintBars(AImage: TImage; const Items: TLayaProbArray);
    procedure PaintScaleTo(AImage: TImage; Value, MaxValue: Double; const UnitText: string);
    function BuildQuestions(const Ind: Integer): TZ_JsonObject;
    procedure CacheTable(const Ind: Integer);
    procedure RestoreTable;
    procedure SaveCsv(const Res: TLayaBatchResult);
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaIndustrySuiteForm: TLayaIndustrySuiteForm;

implementation

{$R *.lfm}

const
  LAYA_MODEL = 'multilingual';
  SELFTEST_RUN_DELAY = 2000;    // ms after start-up before the automatic run
  SELFTEST_STAGE_GAP = 900;     // ms a finished stage stays on screen
  GATE_AUTO = 0.90;             // top probability for unattended handling
  GATE_CONFIRM = 0.70;          // top probability for "confirm and send"
  RISK_THRESHOLD = 0.50;        // risk at or above this forces a human
  ATTACH_GIVE_UP_MS = 3000;     // selftest only: stop waiting for a dead service
  AUDIT_MIN_WIDTH = 1000;

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

{ Highest probability first: the bar list reads like a ranking. Insertion sort,
  at most seven items per trade. }
procedure SortProbsDesc(var Items: TLayaProbArray);
var
  i, j: Integer;
  tmp: TLayaProbItem;
begin
  for i := 1 to Length(Items) - 1 do
    begin
      tmp := Items[i];
      j := i - 1;
      while (j >= 0) and (Items[j].Value < tmp.Value) do
        begin
          Items[j + 1] := Items[j];
          Dec(j);
        end;
      Items[j + 1] := tmp;
    end;
end;

function LegendAt(const A: TLayaAnswer; Level: Integer): string;
begin
  if (Level >= 0) and (Level < Length(A.ScoreLegend)) then
    Result := A.ScoreLegend[Level].Name.Text
  else
    Result := '';
end;

{ Three-step gate. The risk signal can only ever raise the level, never lower
  it: a 0.99 label with a high risk flag still needs a human, which is the
  whole reason the model's confidence is not the last word. }
function GateText(TopP, Risk: Double; const Label_: string; out Kind: Integer): string;
begin
  if (TopP >= GATE_AUTO) and (Risk < RISK_THRESHOLD) then
    begin
      Kind := 0;
      Result := '自动处理 → ' + Label_;
    end
  else if (TopP >= GATE_CONFIRM) and (Risk < RISK_THRESHOLD) then
    begin
      Kind := 1;
      Result := '人工确认 → ' + Label_;
    end
  else
    begin
      Kind := 2;
      Result := Format('转专家复核（置信度 %.1f%%，风险 %.2f）', [TopP * 100, Risk]);
    end;
end;

procedure AddCase(var A: TIndustry; const Id, Title, Body, Expect: string);
var
  n: Integer;
begin
  n := Length(A.Cases);
  SetLength(A.Cases, n + 1);
  A.Cases[n].Id := Id;
  A.Cases[n].Title := Title;
  A.Cases[n].Body := Body;
  A.Cases[n].Expect := Expect;
end;

{ ------------------------------------------------------------------------- }
{  the four trades                                                          }
{ ------------------------------------------------------------------------- }

procedure TLayaIndustrySuiteForm.InitIndustries;
var
  i: Integer;
begin
  SetLength(FIndustries, 4);

  i := 0;
  FIndustries[i].Key := 'ecommerce';
  FIndustries[i].Name := '电商售后';
  FIndustries[i].UnitCaption := '诉求类型';
  FIndustries[i].SigCap[0] := '买家情绪';
  FIndustries[i].SigCap[1] := '欺诈 / 恶意退款风险';
  FIndustries[i].RiskGates := True;
  AddCase(FIndustries[i], 'R-8801', '已拆封要求退款',
    '买的儿童安全座椅收到就是拆封过的，包装破了一个口子，孩子不敢给他用，要求退款。',
    '退款退货');
  AddCase(FIndustries[i], 'R-8802', '显示签收未收到',
    '订单显示已签收，但我根本没收到，快递员电话打不通，麻烦帮我查一下件到底在哪。',
    '物流查询');
  AddCase(FIndustries[i], 'R-8803', '洗衣机漏水',
    '洗衣机用了半个月就开始漏水，地板都泡了，保修卡还在，要求换一台新的。',
    '质量投诉');
  AddCase(FIndustries[i], 'R-8804', '补开增值税专票',
    '公司报销需要增值税专用发票，下单时忘了填抬头和税号，现在还能不能补开？',
    '发票问题');
  AddCase(FIndustries[i], 'R-8805', '多次仅退款',
    '这个月我已经第三次申请仅退款了，前两次你们也没查出来，反正东西我用完了，钱退给我。',
    '退款退货');

  i := 1;
  FIndustries[i].Key := 'medical';
  FIndustries[i].Name := '医疗预分诊';
  FIndustries[i].UnitCaption := '建议就诊科室';
  FIndustries[i].SigCap[0] := '紧急程度';
  FIndustries[i].SigCap[1] := '是否需要立即就医';
  FIndustries[i].RiskGates := False;
  AddCase(FIndustries[i], 'P-2201', '幼儿高热',
    '孩子三岁，昨天半夜开始发烧，最高 39 度，吃了退烧药退不下来，一直哭闹不吃东西。',
    '儿科');
  AddCase(FIndustries[i], 'P-2202', '手臂红疹',
    '手上起了一片红疹，很痒，已经一周了，越抓越多，抹了点药膏也不见好。',
    '皮肤科');
  AddCase(FIndustries[i], 'P-2203', '胸痛冷汗',
    '家里人突然胸口剧痛，出了一身冷汗，说话都费劲，我们正在去医院的路上。',
    '急诊');
  AddCase(FIndustries[i], 'P-2204', '智齿发炎',
    '智齿发炎，半边脸都肿了，张嘴就疼，想问能不能直接拔掉。',
    '口腔科');
  AddCase(FIndustries[i], 'P-2205', '口干消瘦',
    '最近总是口干，上厕所特别多，两个月瘦了十斤，想查一下是不是血糖有问题。',
    '内科');

  i := 2;
  FIndustries[i].Key := 'manufacturing';
  FIndustries[i].Name := '制造质检';
  FIndustries[i].UnitCaption := '缺陷类型';
  FIndustries[i].SigCap[0] := '严重程度';
  FIndustries[i].SigCap[1] := '是否需要停线';
  FIndustries[i].RiskGates := True;
  AddCase(FIndustries[i], 'Q-5501', '外壳划伤',
    '这批外壳件表面有明显划伤，抽检 20 件有 6 件不良，客户下周要验货。',
    '划伤');
  AddCase(FIndustries[i], 'Q-5502', '轴径偏小',
    '轴径图纸公差是正负 0.02，实测普遍偏小 0.05，超差 0.03，装配时轴承压不进去。',
    '尺寸超差');
  AddCase(FIndustries[i], 'Q-5503', '焊点发黑',
    '主板上有两个焊点发黑，怀疑虚焊，功能测试偶发死机，返修三台都复现。',
    '焊点虚焊');
  AddCase(FIndustries[i], 'Q-5504', '电容用错型号',
    '装配线发现电容用错了型号，已经装了 200 台，需要确认能否返工。',
    '装配错件');
  AddCase(FIndustries[i], 'Q-5505', '成品油污',
    '布料成品上有油污，客户验货时整批退回，这一批一共 800 米。',
    '污渍');

  i := 3;
  FIndustries[i].Key := 'logistics';
  FIndustries[i].Name := '物流调度';
  FIndustries[i].UnitCaption := '异常类型';
  FIndustries[i].SigCap[0] := '时效紧迫度';
  FIndustries[i].SigCap[1] := '是否需要赔付';
  FIndustries[i].RiskGates := True;
  AddCase(FIndustries[i], 'L-3301', '超时未达',
    '这票货承诺 48 小时到，现在已经 96 小时了，还停在中转场没动。',
    '延误');
  AddCase(FIndustries[i], 'L-3302', '外箱压坏',
    '客户收到货外箱是压扁的，里面的显示器屏幕裂了，已经拍照留证。',
    '破损');
  AddCase(FIndustries[i], 'L-3303', '网点找不到件',
    '快递显示已经到网点，三天没派送，打电话过去网点说找不到这个件。',
    '丢件');
  AddCase(FIndustries[i], 'L-3304', '发错目的地',
    '应该发成都的货被分到重庆去了，客户产线等着装机，今天必须解决。',
    '错分');
  AddCase(FIndustries[i], 'L-3305', '合同赔付',
    '客户已经发来索赔函，要求按合同赔付上个月三票延误的损失，这个流程该怎么走？',
    '赔付');
end;

{ All twenty records go to disk on every start so a reader can see exactly what
  was judged, per trade, without opening the window. }
procedure TLayaIndustrySuiteForm.SaveCaseList;
var
  sl: TStringList;
  i, j: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('# ' + FBaseName + ' 示例记录：行业|单号|摘要|正文|期望结论');
    sl.Add('# 每次启动由程序写出，界面里的记录固定为上表二十条。');
    for i := 0 to Length(FIndustries) - 1 do
      for j := 0 to Length(FIndustries[i].Cases) - 1 do
        with FIndustries[i].Cases[j] do
          sl.Add(FIndustries[i].Name + '|' + Id + '|' + Title + '|' + Body + '|' + Expect);
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_cases.txt', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaIndustrySuiteForm.FillIndustryCombo;
var
  i: Integer;
begin
  cbIndustry.Items.BeginUpdate;
  try
    cbIndustry.Items.Clear;
    for i := 0 to Length(FIndustries) - 1 do
      cbIndustry.Items.Add(FIndustries[i].Name);
  finally
    cbIndustry.Items.EndUpdate;
  end;
end;

{ Re-label the whole card for the trade just selected and wipe every trace of
  the previous one: a leftover batch table would be read as this trade's result,
  which is the single most misleading thing this window could show. }
procedure TLayaIndustrySuiteForm.ApplyIndustry;
var
  p: string;
  i, j: Integer;
begin
  if (FInd < 0) or (FInd >= Length(FIndustries)) then
    Exit;
  lblDeptCap.Caption := FIndustries[FInd].UnitCaption + '（概率分布）';
  lblUrg.Caption := FIndustries[FInd].SigCap[0];
  lblEmo.Caption := FIndustries[FInd].SigCap[1];
  if FIndustries[FInd].Key = 'medical' then
    p := '分诊建议，不构成诊断；如有危急症状请直接拨打 120'
  else
    p := '判定仅供参考，结果需人工确认';
  lblHint.Caption := p;

  grid.Cells[0, 0] := '单号';
  grid.Cells[1, 0] := '摘要';
  grid.Cells[2, 0] := FIndustries[FInd].UnitCaption;
  grid.Cells[3, 0] := '置信度';
  grid.Cells[4, 0] := '风险';
  grid.Cells[5, 0] := '处置';
  for i := 1 to grid.RowCount - 1 do
    for j := 0 to grid.ColCount - 1 do
      grid.Cells[j, i] := '';

  lblGate.Caption := '处置：等待判定';
  lblGate.Font.Color := clWindowText;
  lblDetail.Caption := '尚未调用 laya';
  FHasResult := False;
  imgDept.Picture.Clear;
  imgUrg.Picture.Clear;
  imgEmo.Picture.Clear;
  FillCaseCombo;
  ShowCase(0);
  lblBatchCap.Caption := FIndustries[FInd].Name + '：批量判定结果（点【批量判定】或自测时生成）';
  LogLine('行业：' + FIndustries[FInd].Name + '，共 ' +
    IntToStr(Length(FIndustries[FInd].Cases)) + ' 条示例');
end;

procedure TLayaIndustrySuiteForm.cbIndustryChange(Sender: TObject);
begin
  if cbIndustry.ItemIndex < 0 then
    Exit;
  FInd := cbIndustry.ItemIndex;
  ApplyIndustry;
  SetStatus('已切换行业：' + FIndustries[FInd].Name);
end;

procedure TLayaIndustrySuiteForm.FillCaseCombo;
var
  i: Integer;
begin
  cbCase.Items.BeginUpdate;
  try
    cbCase.Items.Clear;
    for i := 0 to Length(FIndustries[FInd].Cases) - 1 do
      cbCase.Items.Add(FIndustries[FInd].Cases[i].Id + '  ·  ' +
        FIndustries[FInd].Cases[i].Title);
  finally
    cbCase.Items.EndUpdate;
  end;
end;

procedure TLayaIndustrySuiteForm.ShowCase(Index: Integer);
begin
  if (Index < 0) or (Index >= Length(FIndustries[FInd].Cases)) then
    Exit;
  cbCase.ItemIndex := Index;
  mmoCase.Text := FIndustries[FInd].Cases[Index].Body;
end;

procedure TLayaIndustrySuiteForm.cbCaseChange(Sender: TObject);
begin
  if cbCase.ItemIndex >= 0 then
    ShowCase(cbCase.ItemIndex);
end;

{ ------------------------------------------------------------------------- }
{  lifecycle                                                                }
{ ------------------------------------------------------------------------- }

procedure TLayaIndustrySuiteForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FStartRequested := False;
  FStage := 0;
  FStageTick := 0;
  FInd := 0;
  FAutoCount := 0;
  FConfirmCount := 0;
  FReviewCount := 0;
  FHasResult := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  多行业判定台';
  mmoLog.Lines.Clear;
  lblGate.Caption := '处置：等待判定';
  lblDetail.Caption := '尚未调用 laya';

  FTableCache := TStringList.Create;
  InitIndustries;
  SaveCaseList;
  FillIndustryCombo;
  cbIndustry.ItemIndex := 0;
  ApplyIndustry;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  FLog.Write_('python     : ' + FConfig.Python);
  FLog.Write_('laya root  : ' + FConfig.Root);
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_('model      : ' + LAYA_MODEL);

  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  btnRun.Enabled := False;
  btnBatch.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

procedure TLayaIndustrySuiteForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

{ Keep the subtitle short enough for the narrow audit width: the industry name
  lives in the status bar instead, where it cannot run under the combo box. }
procedure TLayaIndustrySuiteForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S + '    ·    ' + FIndustries[FInd].Name;
  lblSub.Caption := '服务 ' + FConfig.Endpoint + '    ·    ' + S;
end;

{ Attach only: the service is started by the operator, never by this window. }
procedure TLayaIndustrySuiteForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');

  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      SetStatus('连接失败');
      lblSub.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  FAttachTick := TickMs;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaIndustrySuiteForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaIndustrySuiteForm.AttachDone;
begin
  TLayaBusy.Hide(Self);

  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      DumpManagerTrace;
      SetStatus('未连接');
      lblSub.Caption := '服务：未连接 —— 请先启动 laya，再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  LogLine(Format('attach ok in %d ms: %s', [TickMs - FAttachTick, FAttachMsg.Text]));
  DumpManagerTrace;

  FServiceReady := True;
  btnRun.Enabled := True;
  btnBatch.Enabled := True;
  btnConnect.Enabled := True;
  btnConnect.Caption := '重新连接';
  lblSub.Caption := '服务 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以判定');
end;

procedure TLayaIndustrySuiteForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      // No bye: an emptied caller table starts the service's idle shutdown;
      // the old entry ages out after CALLER_TTL_S.
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
      btnBatch.Enabled := False;
      btnConnect.Caption := '连接服务';
    end;
  AttachService;
end;

{ One question set per trade. The shape is deliberately identical - label,
  level, risk - because that is what a decision desk can act on. }
function TLayaIndustrySuiteForm.BuildQuestions(const Ind: Integer): TZ_JsonObject;
var
  q: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  case Ind of
    0:
      begin
        q := LayaAddChoice(Result, 'label', '这条售后诉求属于哪一类？只看诉求本身。');
        LayaChoiceOption(q, '退款退货', '不想要了、七天无理由、已拆封退货、仅退款');
        LayaChoiceOption(q, '换货', '规格不对、颜色不对、需要换同款');
        LayaChoiceOption(q, '物流查询', '已签收未收到、长时间未更新、派送异常');
        LayaChoiceOption(q, '质量投诉', '使用后故障、损坏、有安全隐患');
        LayaChoiceOption(q, '发票问题', '补开、改抬头、专票、报销凭证');
        LayaAddScore(Result, 'level', '评估买家情绪的激烈程度。', [
          TPascalString('平静，陈述事实'),
          TPascalString('略有不满，语气偏急'),
          TPascalString('明显生气，语气强硬'),
          TPascalString('愤怒，要求投诉或曝光')]);
        LayaAddNoul(Result, 'risk', '这条诉求是否存在欺诈或恶意退款风险？');
      end;
    1:
      begin
        q := LayaAddChoice(Result, 'label', '按主诉判断应该挂哪个科室？这是分诊建议，不是诊断。');
        LayaChoiceOption(q, '内科', '发热、咳嗽、乏力、血糖、消化不适');
        LayaChoiceOption(q, '外科', '外伤、扭伤、包块、需要处理伤口');
        LayaChoiceOption(q, '儿科', '十四岁以下儿童的不适');
        LayaChoiceOption(q, '妇产科', '孕产、月经、妇科不适');
        LayaChoiceOption(q, '皮肤科', '皮疹、瘙痒、脱发、皮肤红肿');
        LayaChoiceOption(q, '口腔科', '牙痛、智齿、牙龈出血');
        LayaChoiceOption(q, '急诊', '胸痛、呼吸困难、意识不清、大出血');
        LayaAddScore(Result, 'level', '评估就诊的紧急程度。', [
          TPascalString('可以预约门诊，不急'),
          TPascalString('需要尽快就诊，当天或次日'),
          TPascalString('应当当日就诊，症状明显'),
          TPascalString('必须立即急诊，有生命危险')]);
        LayaAddNoul(Result, 'risk', '这位患者是否需要立即就医（急诊）？');
      end;
    2:
      begin
        q := LayaAddChoice(Result, 'label', '这批不良属于哪类缺陷？');
        LayaChoiceOption(q, '划伤', '表面划痕、擦伤、碰伤');
        LayaChoiceOption(q, '尺寸超差', '直径、长度、平面度超出公差');
        LayaChoiceOption(q, '装配错件', '用错料、装反、漏装');
        LayaChoiceOption(q, '焊点虚焊', '虚焊、假焊、连锡、焊点发黑');
        LayaChoiceOption(q, '污渍', '油污、水印、脏污');
        LayaAddScore(Result, 'level', '评估缺陷的严重程度。', [
          TPascalString('轻微，可返修，不影响交付'),
          TPascalString('中等，需要返工，交期可控'),
          TPascalString('严重，存在批量风险'),
          TPascalString('致命，必须立即停线')]);
        LayaAddNoul(Result, 'risk', '是否需要立即停线？');
      end;
  else
    begin
      q := LayaAddChoice(Result, 'label', '这票货出了哪类异常？');
      LayaChoiceOption(q, '延误', '超时未达、中转滞留、派送超时');
      LayaChoiceOption(q, '破损', '外箱压坏、内件损坏、液体渗漏');
      LayaChoiceOption(q, '丢件', '轨迹停滞、网点找不到货');
      LayaChoiceOption(q, '错分', '发错目的地、错分拨');
      LayaChoiceOption(q, '赔付', '索赔、按合同赔付、保险理赔');
      LayaAddScore(Result, 'level', '评估时效紧迫程度。', [
        TPascalString('可以等，不影响客户'),
        TPascalString('二十四小时内要解决'),
        TPascalString('当日必须解决'),
        TPascalString('客户已停线等货，按小时算损失')]);
      LayaAddNoul(Result, 'risk', '是否需要启动赔付流程？');
    end;
  end;
end;

procedure TLayaIndustrySuiteForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务还没就绪');
      Exit;
    end;
  RunOne;
end;

procedure TLayaIndustrySuiteForm.RunOne;
begin
  if Trim(mmoCase.Text) = '' then
    begin
      SetStatus('业务记录为空');
      Exit;
    end;
  if FRunner.Busy then
    Exit;

  FQuestions := BuildQuestions(FInd);
  FState := LayaStateField('message', TPascalString(mmoCase.Text));

  btnRun.Enabled := False;
  btnBatch.Enabled := False;
  SetStatus('正在判定…');
  TLayaBusy.Show(Self, '正在计算…', '正在判定这条记录');
  FRunner.Start(@OneWork, @OneDone);
end;

procedure TLayaIndustrySuiteForm.OneWork;
begin
  FRes := FClient.Predict(FState, FQuestions, LAYA_MODEL, LAYA_TIMEOUT_PREDICT_MS);
end;

procedure TLayaIndustrySuiteForm.OneDone;
var
  ai: Integer;
begin
  TLayaBusy.Hide(Self);
  btnRun.Enabled := True;
  btnBatch.Enabled := True;
  FreeAndNil(FState);
  FreeAndNil(FQuestions);

  if FRunner.LastError <> '' then
    begin
      LogLine('判定异常：' + FRunner.LastError);
      SetStatus('判定异常：' + FRunner.LastError);
      Exit;
    end;

  LogLine(Format('单条判定返回 %d ms：%s', [FRunner.LastElapsedMS, LayaResultLine(FRes)]));
  if not FRes.Ok then
    begin
      SetStatus('判定失败：' + FRes.ErrorMessage.Text);
      Exit;
    end;

  FHasResult := True;
  RenderOne(FRes);
  // Recorded once per judgement: RenderOne also runs on resize.
  for ai := 0 to Length(FRes.Answers) - 1 do
    FLog.Write_('  answer: ' + LayaAnswerLine(FRes.Answers[ai]));
  LogLine(Format('[%s] %s（%.1f%%） %s %.2f 风险 %.2f → %s',
    [FIndustries[FInd].Name, FRes.Answer('label').Choice.Text,
     FRes.Answer('label').TopProbability * 100,
     FIndustries[FInd].SigCap[0], FRes.Answer('level').Score,
     FRes.Answer('risk').Noul, lblGate.Caption]));
  SetStatus(Format('判定完成，用时 %d ms', [Round(FRes.ElapsedMS)]));
end;

procedure TLayaIndustrySuiteForm.RunBatchFor(const Ind: Integer; const SaveIt: Boolean);
var
  i: Integer;
begin
  if (Ind < 0) or (Ind >= Length(FIndustries)) then
    Exit;
  if FRunner.Busy then
    Exit;

  FJobInd := Ind;
  FJobSave := SaveIt;
  FQuestions := BuildQuestions(Ind);
  FStates := TStringList.Create;
  for i := 0 to Length(FIndustries[Ind].Cases) - 1 do
    FStates.Add(FIndustries[Ind].Cases[i].Body);

  btnRun.Enabled := False;
  btnBatch.Enabled := False;
  SetStatus('批量判定中（' + FIndustries[Ind].Name + '），共 ' +
    IntToStr(FStates.Count) + ' 条…');
  TLayaBusy.Show(Self, '正在计算…',
    Format('正在批量判定 %s（%d 条）', [FIndustries[Ind].Name, FStates.Count]));
  FRunner.Start(@BatchWork, @BatchDone);
end;

procedure TLayaIndustrySuiteForm.BatchWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, LAYA_MODEL, 8, 'message');
end;

procedure TLayaIndustrySuiteForm.BatchDone;
var
  Ind: Integer;
  SaveIt: Boolean;
  i, kind, n, hit: Integer;
  aL, aV, aR: TLayaAnswer;
  topP, risk, gRisk: Double;
  lab, s: string;
begin
  TLayaBusy.Hide(Self);
  btnRun.Enabled := True;
  btnBatch.Enabled := True;
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  Ind := FJobInd;
  SaveIt := FJobSave;

  if FRunner.LastError <> '' then
    begin
      LogLine('批量判定异常：' + FRunner.LastError);
      SetStatus('批量判定异常：' + FRunner.LastError);
      Exit;
    end;

  LogLine(Format('[%s] 批量 %d ms，成功 %d / %d',
    [FIndustries[Ind].Name, FRunner.LastElapsedMS, FBatch.Succeeded, FBatch.Count]));
  if not FBatch.Ok then
    begin
      LogLine('批量失败：' + FBatch.ErrorMessage.Text);
      SetStatus('批量失败：' + FBatch.ErrorMessage.Text);
      Exit;
    end;

  FAutoCount := 0;
  FConfirmCount := 0;
  FReviewCount := 0;
  hit := 0;
  n := FBatch.Count;
  if grid.RowCount < 1 + n then
    grid.RowCount := 1 + n;

  for i := 0 to n - 1 do
    begin
      aL := FBatch.Item(i).Answer('label');
      aV := FBatch.Item(i).Answer('level');
      aR := FBatch.Item(i).Answer('risk');
      topP := aL.TopProbability;
      risk := aR.Noul;
      lab := aL.Choice.Text;
      // Trade 2 must never gate on risk: a triage suggestion is not a decision.
      if FIndustries[Ind].RiskGates then
        gRisk := risk
      else
        gRisk := 0;
      GateText(topP, gRisk, lab, kind);
      if kind = 0 then
        Inc(FAutoCount)
      else if kind = 1 then
        Inc(FConfirmCount)
      else
        Inc(FReviewCount);
      if (i < Length(FIndustries[Ind].Cases)) and (lab = FIndustries[Ind].Cases[i].Expect) then
        Inc(hit);

      if i < Length(FIndustries[Ind].Cases) then
        s := FIndustries[Ind].Cases[i].Id
      else
        s := Format('#%d', [i + 1]);
      grid.Cells[0, i + 1] := s;
      if i < Length(FIndustries[Ind].Cases) then
        s := FIndustries[Ind].Cases[i].Title
      else
        s := '';
      grid.Cells[1, i + 1] := s;
      grid.Cells[2, i + 1] := lab;
      grid.Cells[3, i + 1] := Format('%.1f%%', [topP * 100]);
      grid.Cells[4, i + 1] := Format('%.2f', [risk]);
      case kind of
        0: s := '自动';
        1: s := '确认';
      else
        s := '复核';
      end;
      grid.Cells[5, i + 1] := s;
      if i < Length(FIndustries[Ind].Cases) then
        LogLine(Format('%s  %s  →  %s %.1f%%  风险 %.2f  %s',
          [grid.Cells[0, i + 1], grid.Cells[1, i + 1], lab, topP * 100, risk, s]));
    end;

  lblBatchCap.Caption := Format('%s：自动 %d 条 / 确认 %d 条 / 复核 %d 条（共 %d 条）',
    [FIndustries[Ind].Name, FAutoCount, FConfirmCount, FReviewCount, n]);
  LogLine(Format('[%s] 命中 %d / %d，自动 %d，确认 %d，复核 %d',
    [FIndustries[Ind].Name, hit, n, FAutoCount, FConfirmCount, FReviewCount]));
  if SaveIt then
    begin
      SaveCsv(FBatch);
      CacheTable(Ind);
    end;
  SetStatus(Format('批量完成：自动 %d / 确认 %d / 复核 %d',
    [FAutoCount, FConfirmCount, FReviewCount]));
end;

{ Keep trade 0's finished table as text. The closing screenshot needs a
  populated table next to a single-record card, and re-running the batch just
  to refill it would double the self-test time for the same numbers. }
procedure TLayaIndustrySuiteForm.CacheTable(const Ind: Integer);
var
  i, j: Integer;
  row: string;
begin
  FTableCache.Clear;
  for i := 1 to grid.RowCount - 1 do
    begin
      row := '';
      for j := 0 to grid.ColCount - 1 do
        begin
          if j > 0 then
            row := row + '|';
          row := row + grid.Cells[j, i];
        end;
      FTableCache.Add(row);
    end;
  FCacheCap := lblBatchCap.Caption;
  FJobInd := Ind;
end;

procedure TLayaIndustrySuiteForm.RestoreTable;
var
  i, j, p: Integer;
  row, cell, rest: string;
begin
  if FTableCache.Count = 0 then
    Exit;
  if grid.RowCount < 1 + FTableCache.Count then
    grid.RowCount := 1 + FTableCache.Count;
  for i := 0 to FTableCache.Count - 1 do
    begin
      row := FTableCache[i];
      rest := row;
      for j := 0 to grid.ColCount - 1 do
        begin
          p := Pos('|', rest);
          if p > 0 then
            begin
              cell := Copy(rest, 1, p - 1);
              rest := Copy(rest, p + 1, Length(rest));
            end
          else
            begin
              cell := rest;
              rest := '';
            end;
          grid.Cells[j, i + 1] := cell;
        end;
    end;
  if FCacheCap <> '' then
    lblBatchCap.Caption := FCacheCap;
  LogLine('已恢复 ' + IntToStr(FTableCache.Count) + ' 行批量结果用于对照');
end;

procedure TLayaIndustrySuiteForm.RepaintCard;
begin
  if not FHasResult then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FBarWidth = imgDept.Width) and (FUrgWidth = imgUrg.Width) and
     (FEmoWidth = imgEmo.Width) then
    Exit;
  RenderOne(FRes);
end;

procedure TLayaIndustrySuiteForm.BarsResize(Sender: TObject);
begin
  RepaintCard;
end;

procedure TLayaIndustrySuiteForm.ScaleResize(Sender: TObject);
begin
  RepaintCard;
end;

procedure TLayaIndustrySuiteForm.PaintBars(AImage: TImage; const Items: TLayaProbArray);
var
  bmp: TBitmap;
begin
  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.SetSize(AImage.Width, AImage.Height);
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, bmp.Width, bmp.Height));
    bmp.Canvas.Font.Assign(Self.Font);
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -16;
    // 104 px of name column: the longest label here is '尺寸超差'.
    LayaPaintBars(bmp.Canvas, Items, bmp.Width, bmp.Height, 104, $00208020, $00C08040, $00F0F0F0);
    AImage.Picture.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaIndustrySuiteForm.PaintScaleTo(AImage: TImage; Value, MaxValue: Double;
  const UnitText: string);
var
  bmp: TBitmap;
begin
  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.SetSize(AImage.Width, AImage.Height);
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, bmp.Width, bmp.Height));
    bmp.Canvas.Font.Assign(Self.Font);
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Height := -16;
    LayaPaintScale(bmp.Canvas, Value, MaxValue, bmp.Width, bmp.Height, UnitText,
      $00C08040, $00E8E8E8, $00C8C8C8);
    AImage.Picture.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaIndustrySuiteForm.RenderOne(const R: TLayaResult);
var
  aLbl, aLvl, aRisk: TLayaAnswer;
  items: TLayaProbArray;
  i, level, kind: Integer;
  topP, risk, gRisk: Double;
  lab: string;
begin
  aLbl := R.Answer('label');
  items := Copy(aLbl.Probabilities);
  SortProbsDesc(items);
  PaintBars(imgDept, items);

  topP := aLbl.TopProbability;
  lab := aLbl.Choice.Text;
  aRisk := R.Answer('risk');
  risk := aRisk.Noul;
  if FIndustries[FInd].RiskGates then
    gRisk := risk
  else
    gRisk := 0;
  lblGate.Caption := '处置：' + GateText(topP, gRisk, lab, kind);
  case kind of
    0: lblGate.Font.Color := $00208020;
    1: lblGate.Font.Color := $000080C0;
  else
    lblGate.Font.Color := $000000C0;
  end;

  // Answer 2: a 0..3 level, one cell per level, with this trade's own legend.
  aLvl := R.Answer('level');
  level := Round(aLvl.Score);
  PaintScaleTo(imgUrg, aLvl.Score, 3,
    Format('%.2f / 3  ·  %s', [aLvl.Score, LegendAt(aLvl, level)]));

  // Answer 3: the yes/no risk drawn against the threshold that gates it.
  if gRisk >= RISK_THRESHOLD then
    PaintScaleTo(imgEmo, 1, 1, Format('%.2f  ·  高于阈值 %.2f，需人工复核', [risk, RISK_THRESHOLD]))
  else
    PaintScaleTo(imgEmo, 0, 1, Format('%.2f  ·  低于阈值 %.2f', [risk, RISK_THRESHOLD]));

  lblDetail.Caption := Format('模型 %s  ·  用时 %d ms  ·  置信度 %.3f  ·  候选中最高 %.1f%%',
    [R.Model.Text, Round(R.ElapsedMS), aLbl.Confidence, topP * 100]);

  FBarWidth := imgDept.Width;
  FUrgWidth := imgUrg.Width;
  FEmoWidth := imgEmo.Width;
end;

procedure TLayaIndustrySuiteForm.btnBatchClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务还没就绪');
      Exit;
    end;
  RunBatchFor(FInd, True);
end;

procedure TLayaIndustrySuiteForm.SaveCsv(const Res: TLayaBatchResult);
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('单号,摘要,结论,置信度,风险,处置');
    for i := 0 to Res.Count - 1 do
      sl.Add(Format('%s,%s,%s,%.4f,%.4f,%s', [
        grid.Cells[0, i + 1], grid.Cells[1, i + 1], grid.Cells[2, i + 1],
        Res.Item(i).Answer('label').TopProbability,
        Res.Item(i).Answer('risk').Noul,
        grid.Cells[5, i + 1]]));
    fn := ExtractFilePath(Application.ExeName) + FBaseName + '_output.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('csv         : ' + ExtractFileName(fn) + Format(' (%d rows)', [Res.Count]));
  finally
    sl.Free;
  end;
end;

procedure TLayaIndustrySuiteForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaIndustrySuiteForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaIndustrySuiteForm.TimerTick(Sender: TObject);
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  if not FStartRequested then
    begin
      // First tick: the window has painted its "checking" line, so the cold
      // attach can block briefly without leaving a blank form.
      FStartRequested := True;
      FAttachTried := True;
      FStageTick := TickMs;
      btnConnect.Enabled := False;
      AttachService;
      Exit;
    end;

  // Selftest with no service would otherwise wait forever: audit, capture, go.
  if FSelfTest and (not FServiceReady) and (FStage = 0) and
     (TickMs - FStageTick >= ATTACH_GIVE_UP_MS) then
    begin
      FStage := 9;
      LogLine('自测：服务未启动，截图并退出');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
      Exit;
    end;

  if (not FSelfTest) or (not FServiceReady) then
    Exit;

  // Every stage hands its round trip to the runner and returns at once, so a
  // stage may only advance when the previous job has landed.
  if FRunner.Busy then
    Exit;

  case FStage of
    0:
      if TickMs - FStageTick >= SELFTEST_RUN_DELAY then
        begin
          FStage := 1;
          LogLine('自测：电商售后 · 单条');
          cbIndustry.ItemIndex := 0;
          FInd := 0;
          ApplyIndustry;
          ShowCase(0);
          RunOne;
          FStageTick := TickMs;
        end;
    1:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 2;
          RunBatchFor(0, True);
          FStageTick := TickMs;
        end;
    2:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 3;
          cbIndustry.ItemIndex := 1;
          FInd := 1;
          ApplyIndustry;
          RunBatchFor(1, False);
          FStageTick := TickMs;
        end;
    3:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 4;
          cbIndustry.ItemIndex := 2;
          FInd := 2;
          ApplyIndustry;
          RunBatchFor(2, False);
          FStageTick := TickMs;
        end;
    4:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 5;
          cbIndustry.ItemIndex := 3;
          FInd := 3;
          ApplyIndustry;
          RunBatchFor(3, False);
          FStageTick := TickMs;
        end;
    5:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 6;
          LogLine('自测：回到电商售后，填表 + 单条，准备截图');
          cbIndustry.ItemIndex := 0;
          FInd := 0;
          ApplyIndustry;
          RestoreTable;
          ShowCase(0);
          RunOne;
          FStageTick := TickMs;
        end;
    6:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 7;
          LogLine('自测：截图并退出');
          LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
          LogLine('selftest: layout audit written');
          Close;
        end;
  end;
end;

procedure TLayaIndustrySuiteForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  SaveScreenshot;
  if (FClient <> nil) and FClient.Connected then
    begin
      // No bye on close: the service's idle policy starts a shutdown when the
      // caller table empties, so closing one window would take the service down
      // under the next one. The entry ages out after CALLER_TTL_S.
      LogLine('leaving without bye (service keeps its idle grace)');
      // Disconnect tears the LingoFuse mesh down; leaving it prepared keeps the
      // LF main thread alive and the process hangs after the window is gone.
      FClient.Disconnect;
      LogLine('mesh disconnected');
    end;
  FLog.Write_('service left to its idle policy');
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      Application.Terminate;
      Halt(0);
    end;
end;

procedure TLayaIndustrySuiteForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    begin
      FTimer.Free;
      FTimer := nil;
    end;
  if FTableCache <> nil then
    begin
      FTableCache.Free;
      FTableCache := nil;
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
      FLog.Write_('destroy: timer, table cache, client and manager released');
      FLog.Free;
      FLog := nil;
    end;
end;

end.
