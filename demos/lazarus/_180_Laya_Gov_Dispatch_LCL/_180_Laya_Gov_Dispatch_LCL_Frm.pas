unit _180_Laya_Gov_Dispatch_LCL_Frm;
// ============================================================================
//  _180_Laya_Gov_Dispatch_LCL - a 12345 hotline dispatch desk.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_180_Laya_Gov_Dispatch (VCL).
//
//  One free-text citizen request in, one dispatch card out. The card is what a
//  duty officer needs to route the ticket:
//
//      owning department   choice over the seven bureaus a city hotline routes
//                          to, shown with the full probability distribution so
//                          a close second is visible instead of hidden
//      urgency             score 0..3, one cell per level
//      caller emotion      score 0..3, same shape
//      gate                auto dispatch / suggest / human review, decided from
//                          the top probability, not from the model's opinion
//
//  The batch table exists because a single pretty card proves nothing. Seven
//  tickets in one call, then "n auto / n suggest / n review" is the number a
//  hotline manager can actually staff against.
//
//  The schema is built here in Chinese on purpose: the built-in English presets
//  scored worse on Chinese text, and the checkpoint is laya-multilingual.
//
//  Files, all next to the exe (copy the folder anywhere, it runs):
//      <exe>_cases.txt   the seven sample tickets, written on every start
//      <exe>_output.csv  one row per ticket after a batch run (UTF-8 + BOM)
//      <exe>_run.log     everything the window shows
//      <exe>_service.json / _screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, one dispatch, one batch, audit, close.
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
  TGovCase = record
    Id: string;
    Title: string;
    Body: string;
    ExpectDept: string;     // used for the accuracy note in the log only
  end;

  TLayaGovDispatchForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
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
    FStage: Integer;             // self-test choreography
    FStageTick: QWord;
    FAutoCount, FSuggestCount, FReviewCount: Integer;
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
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadCases;
    procedure SaveCaseList;
    procedure FillCaseCombo;
    procedure ShowCase(Index: Integer);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure DispatchWork;
    procedure DispatchDone;
    procedure BatchWork;
    procedure BatchDone;
    procedure RunDispatch;
    procedure RunBatch;
    procedure RenderDispatch(const R: TLayaResult);
    procedure RepaintCard;
    procedure PaintBars(AImage: TImage; const Items: TLayaProbArray);
    procedure PaintScaleTo(AImage: TImage; Value, MaxValue: Double; const UnitText: string);
    procedure SaveCsv(const Res: TLayaBatchResult);
    procedure SaveScreenshot;
    procedure DumpManagerTrace;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaGovDispatchForm: TLayaGovDispatchForm;

implementation

{$R *.lfm}

const
  LAYA_MODEL = 'multilingual';
  SELFTEST_RUN_DELAY = 2000;    // ms after start-up before the automatic run
  SELFTEST_STAGE_GAP = 1200;    // ms a finished stage stays on screen
  GATE_AUTO = 0.90;             // top probability for an unattended dispatch
  GATE_SUGGEST = 0.70;          // top probability for "confirm and send"
  ATTACH_GIVE_UP_MS = 3000;     // selftest only: stop waiting for a dead service
  AUDIT_MIN_WIDTH = 1000;

  // Seven bureaus a 12345 desk actually routes to. The option names are Chinese
  // on purpose: an A/B on this machine scored 6/7 with Chinese option names
  // against 5/7 with ASCII keys, because the option name and its description are
  // then written in the same language and the model stops guessing what "water"
  // means. The answers come back as these exact strings.
  C_DEPT_NAMES: array [0 .. 6] of string = (
    '水务', '人社', '生态环境', '交通运输', '市场监管', '教育', '应急管理');

var
  GCases: array of TGovCase;

function TickMs: QWord;
begin
  Result := GetTickCount64;
end;

function DeptName(const Key: string): string;
begin
  if Key = '' then
    Result := '（未判定）'
  else
    Result := Key;
end;

{ Highest probability first: the bar list reads like a ranking, which is how a
  duty officer scans it. Insertion sort, at most seven items. }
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

{ The gate is a policy decision, so it lives in the demo, not in the model:
  laya supplies a calibrated probability and the bureau decides how much
  automation that probability buys. }
function GateText(TopP: Double; const Dept: string; out Kind: Integer): string;
begin
  if TopP >= GATE_AUTO then
    begin
      Kind := 0;
      Result := '自动派单 → ' + Dept;
    end
  else if TopP >= GATE_SUGGEST then
    begin
      Kind := 1;
      Result := '建议派单 → ' + Dept + '（人工确认后发出）';
    end
  else
    begin
      Kind := 2;
      Result := Format('转人工研判（最高置信度仅 %.1f%%）', [TopP * 100]);
    end;
end;

{ ------------------------------------------------------------------------- }
{  lifecycle                                                                 }
{ ------------------------------------------------------------------------- }

procedure TLayaGovDispatchForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FStartRequested := False;
  FHasResult := False;
  FStage := 0;
  FStageTick := 0;
  FAutoCount := 0;
  FSuggestCount := 0;
  FReviewCount := 0;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  Caption := FBaseName + '  -  12345 智能派单';
  mmoLog.Lines.Clear;
  lblGate.Caption := '处置：等待判定';
  lblDetail.Caption := '尚未调用 laya。';

  LoadCases;
  SaveCaseList;
  FillCaseCombo;
  ShowCase(0);

  grid.Cells[0, 0] := '工单号';
  grid.Cells[1, 0] := '摘要';
  grid.Cells[2, 0] := '归口部门';
  grid.Cells[3, 0] := '置信度';
  grid.Cells[4, 0] := '紧急度';
  grid.Cells[5, 0] := '处置';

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

{ Seven tickets that between them touch all seven bureaus. Real hotline text is
  short, rambling and has no keywords in the order a rule engine expects, which
  is the whole point of the exercise. }
procedure TLayaGovDispatchForm.LoadCases;
begin
  SetLength(GCases, 7);

  GCases[0].Id := 'G-2024-3101';
  GCases[0].Title := '高层水压低';
  GCases[0].Body :=
    '青羊区光华村街 8 号院这几天水压特别低，六楼以上基本没水，热水器都打不着火，' +
    '想问一下什么时候能恢复正常供水。';
  GCases[0].ExpectDept := '水务';

  GCases[1].Id := 'G-2024-3102';
  GCases[1].Title := '工地拖欠工资';
  GCases[1].Body :=
    '我们在天府三街一个楼盘工地干了两个多月，包工头一直拖着不给工资，现在电话也不接了。' +
    '一共十几个人，最多的欠了三万多，房租都交不上了。能不能帮我们把钱要回来？';
  GCases[1].ExpectDept := '人社';

  GCases[2].Id := 'G-2024-3103';
  GCases[2].Title := '夜间施工噪音';
  GCases[2].Body :=
    '小区隔壁的工地凌晨一点还在打桩，声音大得整栋楼都睡不着，孩子下周就要中考。' +
    '已经连续三天了，之前投诉过一次，第二天照旧。';
  GCases[2].ExpectDept := '生态环境';

  GCases[3].Id := 'G-2024-3104';
  GCases[3].Title := '电梯困人';
  GCases[3].Body :=
    '武侯区锦城花园 3 栋 2 单元的电梯突然停运，里面还关着人，按警铃没人应，' +
    '我们拍门能听见里面有人喊。快点来人，里面有老人！';
  GCases[3].ExpectDept := '市场监管';

  GCases[4].Id := 'G-2024-3105';
  GCases[4].Title := '租房能否就近入学';
  GCases[4].Body :=
    '孩子明年上小学，我们户口在青羊区，但房子是租的，租在金牛区茶店子这边，' +
    '想问一下能不能按租住地址就近入学，需要准备哪些材料。';
  GCases[4].ExpectDept := '教育';

  GCases[5].Id := 'G-2024-3106';
  GCases[5].Title := '楼道电动自行车充电';
  GCases[5].Body :=
    '我们单元楼道里天天有人把电动自行车推上来充电，电线从五楼窗户吊下来，插线板就挂在楼梯扶手上。' +
    '万一着火整栋楼都跑不掉，物业说管不了，请你们来查一下。';
  GCases[5].ExpectDept := '应急管理';

  GCases[6].Id := 'G-2024-3107';
  GCases[6].Title := '主供水管爆裂';
  GCases[6].Body :=
    '锦江区红星路三段 12 号院门口的主供水管爆了，水已经漫到人行道上，' +
    '老人小孩过不去，附近的商铺也进水了。我们打了两个电话都没人接，请马上派人来修。';
  GCases[6].ExpectDept := '水务';
end;

{ The ticket list is written next to the exe on every start so a reader can see
  exactly what was judged, and edit it before the next run. }
procedure TLayaGovDispatchForm.SaveCaseList;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('# ' + FBaseName + ' 示例工单：工单号|标题|正文|期望部门');
    sl.Add('# 这是每次启动时由程序写出的说明文件；界面里的工单固定为上表七条。');
    for i := 0 to Length(GCases) - 1 do
      sl.Add(GCases[i].Id + '|' + GCases[i].Title + '|' + GCases[i].Body + '|' +
        GCases[i].ExpectDept);
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_cases.txt', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaGovDispatchForm.FillCaseCombo;
var
  i: Integer;
begin
  cbCase.Items.BeginUpdate;
  try
    cbCase.Items.Clear;
    for i := 0 to Length(GCases) - 1 do
      cbCase.Items.Add(GCases[i].Id + '  ·  ' + GCases[i].Title);
  finally
    cbCase.Items.EndUpdate;
  end;
end;

procedure TLayaGovDispatchForm.ShowCase(Index: Integer);
begin
  if (Index < 0) or (Index >= Length(GCases)) then
    Exit;
  cbCase.ItemIndex := Index;
  mmoCase.Text := GCases[Index].Body;
end;

procedure TLayaGovDispatchForm.cbCaseChange(Sender: TObject);
begin
  if cbCase.ItemIndex >= 0 then
    ShowCase(cbCase.ItemIndex);
end;

procedure TLayaGovDispatchForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // Newest line visible without stealing focus (EM_LINESCROLL is not LCL).
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaGovDispatchForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
  lblSub.Caption := '服务：' + FConfig.Endpoint + '    ·    模型：' + LAYA_MODEL +
    '    ·    ' + S;
end;

{ Attach only: the service is started by the operator, never by this window.
  A copied demo folder has no idea where the interpreter lives. }
procedure TLayaGovDispatchForm.AttachService;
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
      lblSub.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;

  FAttachTick := TickMs;
  TLayaBusy.Show(Self, '正在连接 laya 服务…', '正在确认 ' + FConfig.Endpoint);
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaGovDispatchForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaGovDispatchForm.AttachDone;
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
  lblSub.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  LogLine('connected as ' + FClient.ServiceApp + '@' + FClient.Endpoint);
  SetStatus('服务就绪，可以派单');
end;

procedure TLayaGovDispatchForm.btnConnectClick(Sender: TObject);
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

{ Custom Chinese schema. Options and legends are the bureau's own vocabulary,
  which is what makes the distributions readable to a duty officer. }
function BuildQuestions: TZ_JsonObject;
var
  q: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;

  q := LayaAddChoice(Result, 'department',
    '这条市民诉求的核心对象是什么？应该由哪个部门归口处理？只看诉求本身的核心对象，' +
    '不要因为提到了物业、投诉、赔偿就选市场监管。');
  LayaChoiceOption(q, '水务', '供水、停水、水压不足、水质异常、管道爆裂涌水、路面大量积水、二次供水、水表');
  LayaChoiceOption(q, '人社', '拖欠工资、社保医保、就业、劳动关系、退休待遇');
  LayaChoiceOption(q, '生态环境', '工地施工噪音、餐饮油烟、扬尘、企业排污、异味、河道黑臭');
  LayaChoiceOption(q, '交通运输', '公交、地铁、出租车、网约车、道路破损、站牌、停车场秩序');
  LayaChoiceOption(q, '市场监管', '电梯困人、扶梯故障、特种设备、食品药品、价格欺诈、计量不准');
  LayaChoiceOption(q, '教育', '入学、学区、转学、培训机构退费、教师师德');
  LayaChoiceOption(q, '应急管理', '火灾隐患、消防通道堵塞、电动车楼道充电、燃气泄漏、安全生产事故、危化品');

  LayaAddScore(Result, 'urgency',
    '评估这条诉求的紧急程度，越涉及人身安全和多人生活影响越高。', [
    TPascalString('一般咨询，按正常流程办理即可'),
    TPascalString('需要尽快答复，但暂不涉及人身安全'),
    TPascalString('影响多人生活或存在财产损失风险'),
    TPascalString('涉及人身安全，必须立即处置')]);

  LayaAddScore(Result, 'emotion',
    '评估诉求人的情绪激烈程度。', [
    TPascalString('平静，陈述事实'),
    TPascalString('略有不满，语气偏急'),
    TPascalString('明显生气，语气强硬'),
    TPascalString('愤怒，威胁投诉或曝光')]);
end;

procedure TLayaGovDispatchForm.btnRunClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务还没就绪');
      Exit;
    end;
  RunDispatch;
end;

procedure TLayaGovDispatchForm.RunDispatch;
begin
  if Trim(mmoCase.Text) = '' then
    begin
      SetStatus('工单内容为空');
      Exit;
    end;
  if FRunner.Busy then
    Exit;

  FQuestions := BuildQuestions;
  FState := LayaStateField('message', TPascalString(mmoCase.Text));

  btnRun.Enabled := False;
  btnBatch.Enabled := False;
  SetStatus('正在判定…');
  TLayaBusy.Show(Self, '正在计算…', '正在判定这张工单');
  FRunner.Start(@DispatchWork, @DispatchDone);
end;

procedure TLayaGovDispatchForm.DispatchWork;
begin
  FRes := FClient.Predict(FState, FQuestions, LAYA_MODEL, LAYA_TIMEOUT_PREDICT_MS);
end;

procedure TLayaGovDispatchForm.DispatchDone;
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

  LogLine(Format('单条判定返回 %d ms：%s',
    [FRunner.LastElapsedMS, LayaResultLine(FRes)]));
  if not FRes.Ok then
    begin
      SetStatus('判定失败：' + FRes.ErrorMessage.Text);
      Exit;
    end;

  FHasResult := True;
  RenderDispatch(FRes);
  // The card is on screen; now record what it says, once per judgement.
  for ai := 0 to Length(FRes.Answers) - 1 do
    FLog.Write_('  answer: ' + LayaAnswerLine(FRes.Answers[ai]));
  LogLine(Format('判定：%s（%.1f%%） 紧急度 %.2f 情绪 %.2f  →  %s',
    [DeptName(FRes.Answer('department').Choice.Text),
     FRes.Answer('department').TopProbability * 100,
     FRes.Answer('urgency').Score, FRes.Answer('emotion').Score, lblGate.Caption]));
  SetStatus(Format('判定完成，用时 %d ms', [Round(FRes.ElapsedMS)]));
end;

{ The three answer pictures are drawn at the control's current width, so a
  resize repaints them from the cached result instead of stretching a bitmap.
  The handlers sit on the images, not on the form: LCL fires TForm.OnResize
  before the anchored children have their new Width, so a form-level handler
  would redraw every bar at the previous size and never catch up. TImage fires
  OnResize after its own Width is set, which is the size the painter needs. }
procedure TLayaGovDispatchForm.RepaintCard;
begin
  if not FHasResult then
    Exit;
  if FRunner.Busy then
    Exit;
  if (FBarWidth = imgDept.Width) and (FUrgWidth = imgUrg.Width) and
     (FEmoWidth = imgEmo.Width) then
    Exit;
  RenderDispatch(FRes);
end;

procedure TLayaGovDispatchForm.BarsResize(Sender: TObject);
begin
  RepaintCard;
end;

procedure TLayaGovDispatchForm.ScaleResize(Sender: TObject);
begin
  RepaintCard;
end;

procedure TLayaGovDispatchForm.RunBatch;
var
  i: Integer;
begin
  if FRunner.Busy then
    Exit;

  FStates := TStringList.Create;
  for i := 0 to Length(GCases) - 1 do
    FStates.Add(GCases[i].Body);
  FQuestions := BuildQuestions;

  btnRun.Enabled := False;
  btnBatch.Enabled := False;
  SetStatus('批量派单中，共 ' + IntToStr(FStates.Count) + ' 条…');
  TLayaBusy.Show(Self, '正在计算…', Format('正在批量派单 %d 条', [FStates.Count]));
  FRunner.Start(@BatchWork, @BatchDone);
end;

procedure TLayaGovDispatchForm.BatchWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, LAYA_MODEL, 8, 'message');
end;

procedure TLayaGovDispatchForm.BatchDone;
var
  i, kind, n, hit: Integer;
  a, aU, aE: TLayaAnswer;
  topP: Double;
  dept, s: string;
begin
  TLayaBusy.Hide(Self);
  btnRun.Enabled := True;
  btnBatch.Enabled := True;
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  if FRunner.LastError <> '' then
    begin
      LogLine('批量判定异常：' + FRunner.LastError);
      SetStatus('批量判定异常：' + FRunner.LastError);
      Exit;
    end;

  LogLine(Format('批量返回 %d ms：成功 %d / %d',
    [FRunner.LastElapsedMS, FBatch.Succeeded, FBatch.Count]));
  if not FBatch.Ok then
    begin
      LogLine('批量失败：' + FBatch.ErrorMessage.Text);
      SetStatus('批量失败：' + FBatch.ErrorMessage.Text);
      Exit;
    end;

  FAutoCount := 0;
  FSuggestCount := 0;
  FReviewCount := 0;
  hit := 0;
  n := FBatch.Count;
  grid.RowCount := 1 + n;

  for i := 0 to n - 1 do
    begin
      a := FBatch.Item(i).Answer('department');
      aU := FBatch.Item(i).Answer('urgency');
      aE := FBatch.Item(i).Answer('emotion');
      topP := a.TopProbability;
      dept := DeptName(a.Choice.Text);
      GateText(topP, dept, kind);
      if kind = 0 then
        Inc(FAutoCount)
      else if kind = 1 then
        Inc(FSuggestCount)
      else
        Inc(FReviewCount);

      if i < Length(GCases) then
        s := GCases[i].Id
      else
        s := Format('#%d', [i + 1]);
      grid.Cells[0, i + 1] := s;
      if i < Length(GCases) then
        s := GCases[i].Title
      else
        s := '';
      grid.Cells[1, i + 1] := s;
      grid.Cells[2, i + 1] := dept;
      grid.Cells[3, i + 1] := Format('%.1f%%', [topP * 100]);
      grid.Cells[4, i + 1] := Format('%.2f/3', [aU.Score]);
      case kind of
        0: s := '自动';
        1: s := '建议';
      else
        s := '转人工';
      end;
      grid.Cells[5, i + 1] := s;

      // Accuracy is only ever reported against the sample set that ships with
      // the demo; it is a sanity check, not a benchmark.
      if (i < Length(GCases)) and (dept = GCases[i].ExpectDept) then
        Inc(hit);
      LogLine(Format('%s  %s  →  %s %.1f%%  紧急 %.2f  情绪 %.2f  %s',
        [grid.Cells[0, i + 1], grid.Cells[1, i + 1], dept, topP * 100,
         aU.Score, aE.Score, s]));
    end;

  lblBatchCap.Caption := Format('批量派单结果：自动 %d 条 / 建议 %d 条 / 转人工 %d 条（共 %d 条）',
    [FAutoCount, FSuggestCount, FReviewCount, n]);
  LogLine(Format('归口部门命中 %d / %d；自动 %d，建议 %d，转人工 %d',
    [hit, n, FAutoCount, FSuggestCount, FReviewCount]));
  SaveCsv(FBatch);
  SetStatus(Format('批量完成：自动 %d / 建议 %d / 转人工 %d',
    [FAutoCount, FSuggestCount, FReviewCount]));
end;

procedure TLayaGovDispatchForm.PaintBars(AImage: TImage; const Items: TLayaProbArray);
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
    // Emphasis green for the winner, slate blue for the rest, light grey track.
    LayaPaintBars(bmp.Canvas, Items, bmp.Width, bmp.Height, 88, $00208020, $00C08040, $00F0F0F0);
    AImage.Picture.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaGovDispatchForm.PaintScaleTo(AImage: TImage; Value, MaxValue: Double;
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

procedure TLayaGovDispatchForm.RenderDispatch(const R: TLayaResult);
var
  aDept, aUrg, aEmo: TLayaAnswer;
  items: TLayaProbArray;
  i, level, kind: Integer;
  topP: Double;
  dept, gate: string;
begin
  // Department distribution, translated and ranked.
  aDept := R.Answer('department');
  items := Copy(aDept.Probabilities);
  for i := 0 to Length(items) - 1 do
    items[i].Name := TPascalString(DeptName(items[i].Name.Text));
  SortProbsDesc(items);
  PaintBars(imgDept, items);

  topP := aDept.TopProbability;
  dept := DeptName(aDept.Choice.Text);
  gate := GateText(topP, dept, kind);
  lblGate.Caption := '处置：' + gate;
  case kind of
    0: lblGate.Font.Color := $00208020;
    1: lblGate.Font.Color := $000080C0;
  else
    lblGate.Font.Color := $000000C0;
  end;

  // Urgency and emotion: one cell per level, so "1.8 out of 3" and "that is
  // level 2 of 4" are both visible without a legend lookup.
  aUrg := R.Answer('urgency');
  level := Round(aUrg.Score);
  PaintScaleTo(imgUrg, aUrg.Score, 3,
    Format('%.2f / 3  ·  %s', [aUrg.Score, LegendAt(aUrg, level)]));

  aEmo := R.Answer('emotion');
  level := Round(aEmo.Score);
  PaintScaleTo(imgEmo, aEmo.Score, 3,
    Format('%.2f / 3  ·  %s', [aEmo.Score, LegendAt(aEmo, level)]));

  lblDetail.Caption := Format('模型 %s  ·  用时 %d ms  ·  置信度 %.3f  ·  候选中最高 %.1f%%',
    [R.Model.Text, Round(R.ElapsedMS), aDept.Confidence, topP * 100]);

  // Remember the widths this card was drawn at: the resize handlers use them
  // to tell a real size change from a spurious OnResize.
  FBarWidth := imgDept.Width;
  FUrgWidth := imgUrg.Width;
  FEmoWidth := imgEmo.Width;

  // No logging here on purpose: this method also runs from OnResize to redraw
  // the bars, and a resize must not look like a second judgement in the log.
end;

procedure TLayaGovDispatchForm.btnBatchClick(Sender: TObject);
begin
  if not FServiceReady then
    begin
      SetStatus('服务还没就绪');
      Exit;
    end;
  RunBatch;
end;

procedure TLayaGovDispatchForm.SaveCsv(const Res: TLayaBatchResult);
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('工单号,摘要,归口部门,置信度,紧急度,情绪,处置');
    for i := 0 to Res.Count - 1 do
      sl.Add(Format('%s,%s,%s,%.4f,%.4f,%.4f,%s', [
        grid.Cells[0, i + 1], grid.Cells[1, i + 1], grid.Cells[2, i + 1],
        Res.Item(i).Answer('department').TopProbability,
        Res.Item(i).Answer('urgency').Score,
        Res.Item(i).Answer('emotion').Score,
        grid.Cells[5, i + 1]]));
    fn := ExtractFilePath(Application.ExeName) + FBaseName + '_output.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('csv         : ' + ExtractFileName(fn) + Format(' (%d rows)', [Res.Count]));
  finally
    sl.Free;
  end;
end;

procedure TLayaGovDispatchForm.DumpManagerTrace;
var
  i: Integer;
begin
  if FManager = nil then
    Exit;
  for i := 0 to FManager.TraceLines.Count - 1 do
    FLog.Write_('  [svc] ' + FManager.TraceLines[i].Text);
end;

procedure TLayaGovDispatchForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaGovDispatchForm.TimerTick(Sender: TObject);
begin
  // Releases a finished worker; one Finished check per tick.
  FRunner.Tick;

  if not FStartRequested then
    begin
      // First tick: the window has painted its "checking" line, now the cold
      // start can block the main thread without leaving a blank form.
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
      FStage := 3;
      LogLine('自测：服务未启动，截图并退出');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
      Exit;
    end;

  if (not FSelfTest) or (not FServiceReady) then
    Exit;

  // Both runs hand their round trip to the runner and return at once, so a
  // stage may only advance when the previous job has landed.
  if FRunner.Busy then
    Exit;

  case FStage of
    0:
      if TickMs - FStageTick >= SELFTEST_RUN_DELAY then
        begin
          FStage := 1;
          LogLine('自测：单条派单');
          ShowCase(1);   // the wage case, a clean dispatch card
          RunDispatch;
          FStageTick := TickMs;
        end;
    1:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 2;
          LogLine('自测：批量派单');
          RunBatch;
          FStageTick := TickMs;
        end;
    2:
      if TickMs - FStageTick >= SELFTEST_STAGE_GAP then
        begin
          FStage := 3;
          LogLine('自测：截图并退出');
          LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
          LogLine('selftest: layout audit written');
          Close;
        end;
  end;
end;

procedure TLayaGovDispatchForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaGovDispatchForm.FormDestroy(Sender: TObject);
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
      FLog.Write_('destroy: timer, client and manager released');
      FLog.Free;
      FLog := nil;
    end;
end;

end.
