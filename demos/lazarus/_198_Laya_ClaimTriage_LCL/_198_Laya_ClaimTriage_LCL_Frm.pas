unit _198_Laya_ClaimTriage_LCL_Frm;
// ============================================================================
//  Claim triage desk - LCL port.
//
//  Thirty claims sit in a queue. You open one, decide 查勘 / 直赔 / 转专家, and
//  the books move: wrong releases (money out the door), wasted visits (hours
//  burned), hours saved. The point of doing it claim by claim is that the cost
//  lives in the tail, not in the average.
//
//  laya does two small jobs: count missing documents in the surveyor's note and
//  judge whether the note smells of a repeat / late report. The second verdict is
//  shown against a local keyword rule, and the agreement is counted, never
//  applied - the button stays with the human.
//
//  The policy curves compare "rank by composite score" with "rank by amount":
//  same survey capacity, fewer genuinely-onsite claims missed.
// ============================================================================
{$mode objfpc}{$H+}
{$R *.lfm}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Stat, Laya.Chart,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

const
  SELFTEST_RUN_DELAY = 2400;
  SELFTEST_SETTLE    = 1800;
  HOURS_VISIT    = 3.5;
  HOURS_RELEASE  = 0.2;
  HOURS_ESCALATE = 1.0;

type
  TClaimRow = record
    Claim: string;
    Kind: string;
    Note: string;
    Amount: Double;
    TrulyOnsite: Boolean;   // audited truth: a visit really was needed
    DocsMissing: Integer;   // documents laya counted, -1 = not mentioned
    ModelRepeat: Boolean;   // laya: repeat / late report
    HasModel: Boolean;
    Decision: Integer;      // 0 open, 1 visit, 2 release, 3 escalate
    Score: Double;          // composite priority, higher = visit first
  end;

  TLayaTriageForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    sbMain: TStatusBar;
    pnlBottom: TPanel;
    lblTableCaption: TLabel;
    lblLogCaption: TLabel;
    mmoTable: TMemo;
    mmoLog: TMemo;
    pnlLeft: TPanel;
    lblQueueCaption: TLabel;
    lstQueue: TListBox;
    lblCaseCaption: TLabel;
    mmoCase: TMemo;
    btnAccept: TButton;
    btnReject: TButton;
    btnEscalate: TButton;
    btnConnect: TButton;
    btnRun: TButton;
    lblStat: TLabel;
    lblService: TLabel;
    pnlRight: TPanel;
    lblMainCaption: TLabel;
    imgMain: TImage;
    lblMainNote: TLabel;
    lblSecondCaption: TLabel;
    imgSecond: TImage;
    lblSecondNote: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure btnAcceptClick(Sender: TObject);
    procedure btnRejectClick(Sender: TObject);
    procedure btnEscalateClick(Sender: TObject);
    procedure QueueClick(Sender: TObject);
  private
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FBaseName: string;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FServiceReady: Boolean;
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: Cardinal;
    FRunDoneTick: Cardinal;
    FRunner: TLayaRunner;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FQuestions: TZ_JsonObject;
    FRemarkIdx: array of Integer;
    FRows: array of TClaimRow;
    FCur: Integer;
    FRendered: Boolean;
    FDecided, FVisit, FRelease, FEscalate: Integer;
    FWrongRelease, FWastedVisit: Integer;
    FWrongAmount: Double;
    FRuleTp, FRuleFp, FRuleFn, FRuleTn: Integer;
    FRepeatAsked, FRepeatAgree: Integer;
    FCurveVisit, FCurveLossM, FCurveLossA: array of Double;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure WriteStarterData(const FileName: string);
    procedure LoadRows;
    procedure ComputeAll;
    procedure BuildPolicyCurve(ByAmount: Boolean);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunLaya;
    procedure EvalWork;
    procedure EvalDone;
    procedure ShowCase(Idx: Integer);
    procedure Decide(KindNo: Integer);
    procedure AutoDecideAll;
    procedure RefreshQueue;
    procedure RefreshStats;
    procedure RenderAll;
    procedure DrawMatrix;
    procedure DrawCurves;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
  end;

var
  LayaTriageForm: TLayaTriageForm;

implementation

const
  // Embedded claim register, so a lone exe still has a desk to work from.
  STARTER: array [0..30] of string = (
    '# claim|amount|kind|note|onsite(0/1, 事后审计结论)',
    'CL-2401|8600|车损|三者车左后门剐蹭，已私了后补报案，现场已破坏|1',
    'CL-2402|12800|车损|本车后杠开裂，同一部位 45 天内第二次报案|1',
    'CL-2403|46200|人伤|骑手小腿骨折住院，事故认定书未出，医院垫付单据缺 2 张|1',
    'CL-2404|6900|车损|前挡玻璃单独破碎，玻璃险，照片齐全|0',
    'CL-2405|31500|水渍|地下车库进水，座椅以下泡水，水位线照片缺，需核实停车位置|1',
    'CL-2406|24800|车损|夜间追尾，交警责任书已出，三者车已定损，照片齐全|0',
    'CL-2407|5400|其他|随车工具丢失，清单已签字|0',
    'CL-2408|87600|盗抢|整车被盗，停车场监控只保留 7 天，公安立案回执已传|1',
    'CL-2409|15200|车损|右前翼子板凹陷，责任清楚但客户要求换件，与定损结论有争议|1',
    'CL-2410|3100|车损|后视镜外壳破裂，快赔通道|0',
    'CL-2411|52400|人伤|行人软组织挫伤，门诊病历与误工证明齐全，双方已签调解协议|0',
    'CL-2412|19800|水渍|天窗排水管堵塞导致顶棚水痕，仅内饰清洗，照片完整|0',
    'CL-2413|73500|火烧|发动机舱起火，消防认定书已出，起火点线束，需拆检|1',
    'CL-2414|9600|车损|轮毂划伤，修复即可，客户同意|0',
    'CL-2415|22400|车损|高速多车追尾，交警认定书已出，本车次责，照片齐全|0',
    'CL-2416|1280|其他|车内物品少量水湿，客户放弃索赔|0',
    'CL-2417|41200|人伤|乘客颈椎挥鞭伤，MRI 报告未见异常，已签一次性赔付协议|0',
    'CL-2418|6400|车损|左前大灯进水雾，同一车主半年内第三次玻璃单独破碎|1',
    'CL-2419|33800|水渍|暴雨涉水熄火后二次启动，发动机进水，需拆解定损|1',
    'CL-2420|5600|车损|轮胎鼓包，属易损件，按条款免赔 20%，照片齐全|0',
    'CL-2421|15900|车损|倒车撞柱，后围板变形，4S 店报价已复核并压到市场价|0',
    'CL-2422|92400|盗抢|车内音响被盗，车门锁被撬，小区无监控|1',
    'CL-2423|4200|车损|雨刮臂折断，快赔|0',
    'CL-2424|27600|人伤|对方驾驶员肋骨骨裂，双方对责任比例有分歧，需复勘现场|1',
    'CL-2425|8100|车损|底盘托底，护板变形，举升检查后无其他损伤|0',
    'CL-2426|63000|火烧|电池包热失控，新能源车，厂家与保险责任待定|1',
    'CL-2427|11500|车损|前后杠同时受损，两次事故合并报案，时间线对不上|1',
    'CL-2428|2900|其他|救援拖车费报销，票据齐全|0',
    'CL-2429|18400|水渍|空调冷凝水渗入副驾地毯，霉斑照片已传，清洗即可|0',
    'CL-2430|39800|人伤|老人髋部骨折手术，护理费标准待核，缺护理协议|1');

{ --------------------------------------------------------------- local rules - }

// What the registration desk can see without a model: category, amount, and the
// complaint words in the note. Auditable, and shown beside the model verdict.
function RuleOnsite(const R: TClaimRow): Boolean;
begin
  Result := (Pos('人伤', R.Kind) > 0) or (Pos('火烧', R.Kind) > 0) or
            (Pos('盗抢', R.Kind) > 0) or (Pos('水渍', R.Kind) > 0) or
            (R.Amount >= 30000) or
            (Pos('缺', R.Note) > 0) or (Pos('待核', R.Note) > 0) or
            (Pos('调取', R.Note) > 0) or (Pos('拆', R.Note) > 0) or
            (Pos('争议', R.Note) > 0) or (Pos('未出', R.Note) > 0) or
            (Pos('合并报案', R.Note) > 0) or (Pos('待定', R.Note) > 0) or
            (Pos('复勘', R.Note) > 0) or (Pos('第三次', R.Note) > 0);
end;

// "Something is off" words in the note. The category is deliberately not folded
// in here: it is weighted separately in the score, otherwise every injury claim
// would be pushed to the top no matter what the note says.
function KwHit(const S: string): Boolean;
begin
  Result := (Pos('缺', S) > 0) or (Pos('待核', S) > 0) or (Pos('调取', S) > 0) or
            (Pos('拆', S) > 0) or (Pos('争议', S) > 0) or (Pos('未出', S) > 0) or
            (Pos('待定', S) > 0) or (Pos('报案', S) > 0) or (Pos('私了', S) > 0) or
            (Pos('复勘', S) > 0) or (Pos('第三次', S) > 0);
end;

// The narrow question laya is asked, mirrored locally for the agreement count.
function RepeatKw(const S: string): Boolean;
begin
  Result := (Pos('报案', S) > 0) or (Pos('私了', S) > 0) or (Pos('第三次', S) > 0);
end;

function KindWeight(const K: string): Double;
begin
  if (Pos('人伤', K) > 0) or (Pos('火烧', K) > 0) or (Pos('盗抢', K) > 0) then
    Result := 0.50
  else if Pos('水渍', K) > 0 then
    Result := 0.30
  else
    Result := 0.0;
end;

function Iff(Cond: Boolean; const A, B: string): string; inline;
begin
  if Cond then Result := A else Result := B;
end;

function IfD(Cond: Boolean; A, B: Double): Double; inline;
begin
  if Cond then Result := A else Result := B;
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaTriageForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.SelStart := mmoLog.GetTextLen;
  mmoLog.SelLength := 0;
end;

procedure TLayaTriageForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaTriageForm.WriteStarterData(const FileName: string);
var
  fs: TFileStream;
  Buf: UTF8String;
  s: string;
  i: Integer;
begin
  // The register is one blank-line separated block per claim; reproduced with
  // raw UTF-8 bytes so the header text is not routed through the ANSI code page.
  s := '';
  for i := 0 to High(STARTER) do
    s := s + STARTER[i] + #13 + #13#10;   // record + bare CR + CRLF, as the reference wrote it
  Buf := UTF8String(s);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    if Length(Buf) > 0 then
      fs.WriteBuffer(Buf[1], Length(Buf));
  finally
    fs.Free;
  end;
end;

procedure TLayaTriageForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;
  f: TStringArray;
  p: Integer;

  function Field(Index: Integer): string;
  begin
    if Index <= High(f) then
      Result := Trim(f[Index])
    else
      Result := '';
  end;

begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    begin
      WriteStarterData(fn);
      FLog.Write_('data       : missing, wrote built-in copy ' + ExtractFileName(fn));
    end;

  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        f := line.Split(['|']);
        if Length(f) < 5 then
          Continue;
        p := Length(FRows);
        SetLength(FRows, p + 1);
        FRows[p].Claim := Field(0);
        FRows[p].Amount := StrToFloatDef(StringReplace(Field(1), ',', '.', [rfReplaceAll]), 0);
        FRows[p].Kind := Field(2);
        FRows[p].Note := Field(3);
        FRows[p].TrulyOnsite := Field(4) = '1';
        FRows[p].DocsMissing := -1;
        FRows[p].ModelRepeat := False;
        FRows[p].HasModel := False;
        FRows[p].Decision := 0;
      end;
  finally
    sl.Free;
  end;
  FLog.Write_(Format('data       : %d claims from %s', [Length(FRows), ExtractFileName(fn)]));
end;

procedure TLayaTriageForm.ComputeAll;
var
  i: Integer;
begin
  for i := 0 to High(FRows) do
    FRows[i].Score := 0.25 * Min(1, FRows[i].Amount / 60000) +
                      0.80 * KindWeight(FRows[i].Kind) +
                      0.80 * IfD(KwHit(FRows[i].Note), 1.0, 0.0);

  // Local rule against audited truth: the honest level of "what the desk uses
  // today". This block is data-only and must match the reference exactly.
  FRuleTp := 0; FRuleFp := 0; FRuleFn := 0; FRuleTn := 0;
  for i := 0 to High(FRows) do
    begin
      if RuleOnsite(FRows[i]) and FRows[i].TrulyOnsite then Inc(FRuleTp)
      else if RuleOnsite(FRows[i]) then Inc(FRuleFp)
      else if FRows[i].TrulyOnsite then Inc(FRuleFn)
      else Inc(FRuleTn);
    end;

  BuildPolicyCurve(False);
  BuildPolicyCurve(True);
end;

// Rank by score or by amount, then walk k = 0..n and record how many genuinely
// onsite claims are still missed. Same survey capacity, different queue order.
procedure TLayaTriageForm.BuildPolicyCurve(ByAmount: Boolean);
var
  idx: TIntArray;
  i, j, k, n, tmp, Cnt: Integer;
  lost: Double;
  swap: Boolean;
begin
  n := Length(FRows);
  if n = 0 then
    Exit;
  SetLength(idx, n);
  for i := 0 to n - 1 do
    idx[i] := i;

  for i := 1 to n - 1 do
    begin
      tmp := idx[i];
      j := i - 1;
      while j >= 0 do
        begin
          if ByAmount then
            swap := FRows[idx[j]].Amount < FRows[tmp].Amount
          else
            swap := FRows[idx[j]].Score < FRows[tmp].Score;
          if not swap then
            Break;
          idx[j + 1] := idx[j];
          Dec(j);
        end;
      idx[j + 1] := tmp;
    end;

  Cnt := 0;
  for i := 0 to n - 1 do
    if FRows[i].TrulyOnsite then
      Inc(Cnt);
  if Cnt = 0 then
    Cnt := 1;

  SetLength(FCurveVisit, n + 1);
  if ByAmount then
    SetLength(FCurveLossA, n + 1)
  else
    SetLength(FCurveLossM, n + 1);

  lost := Cnt;
  for k := 0 to n do
    begin
      if k > 0 then
        begin
          i := idx[k - 1];
          if FRows[i].TrulyOnsite then
            lost := lost - 1;
        end;
      FCurveVisit[k] := k * 100 / n;
      if ByAmount then
        FCurveLossA[k] := Max(0, lost) * 100 / Cnt
      else
        FCurveLossM[k] := Max(0, lost) * 100 / Cnt;
    end;
end;

procedure TLayaTriageForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FAttachOk := False;
  FCur := -1;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lstQueue.Items.Clear;
  mmoCase.Lines.Clear;
  lblMainNote.Caption := '尚未判读：先点【连接服务】，laya 会读 30 条备注。';
  lblSecondNote.Caption := '';
  lblStat.Caption := '进度 0 / 0';

  LoadRows;
  ShowHint := False;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  FStartTick := GetTickCount;
  FShotTick := 0;
  FRunDoneTick := 0;
  btnConnect.Enabled := False;

  ComputeAll;
  RefreshQueue;
  if Length(FRows) > 0 then
    ShowCase(0);
  RefreshStats;
  FillTable;
  RenderAll;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 200;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

procedure TLayaTriageForm.UpdateBusy;
begin
  btnRun.Enabled := (not FRunner.Busy) and (Length(FRows) > 0);
  btnConnect.Enabled := not FRunner.Busy;
  btnAccept.Enabled := (not FRunner.Busy) and (FCur >= 0);
  btnReject.Enabled := btnAccept.Enabled;
  btnEscalate.Enabled := btnAccept.Enabled;
end;

procedure TLayaTriageForm.AttachService;
begin
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  FAttachTried := True;
  btnConnect.Enabled := False;
  SetStatus('正在连接 laya 服务…');
  if not FClient.Connect then
    begin
      LogLine('connect failed: ' + FClient.LastError.Text);
      lblService.Caption := '服务：连不上 —— ' + FClient.LastError.Text;
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;
  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaTriageForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaTriageForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      lblService.Caption :=
        '服务：未连接 —— 请在 laya 目录运行 laya.cmd 或 python laya.py，再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      UpdateBusy;
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  FServiceReady := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪：点【读备注给建议】开始分诊');
  UpdateBusy;
end;

procedure TLayaTriageForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      FClient.Disconnect;
      FServiceReady := False;
    end;
  AttachService;
end;

{ ------------------------------------------------------------------ laya ----- }

procedure TLayaTriageForm.RunLaya;
var
  i, idx: Integer;
  seen: TStringList;
begin
  if Length(FRows) = 0 then
    Exit;
  if (FRunner <> nil) and FRunner.Busy then
    Exit;
  if not FServiceReady then
    begin
      LogLine('laya       : 未连接，先用本地规则兜底');
      ComputeAll;
      RefreshQueue;
      RefreshStats;
      FillTable;
      RenderAll;
      if FSelfTest then
        FRunDoneTick := GetTickCount;
      Exit;
    end;

  SetLength(FRemarkIdx, 0);
  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Sorted := True;
  FStates.Duplicates := dupIgnore;
  seen := TStringList.Create;
  try
    seen.Sorted := True;
    seen.Duplicates := dupIgnore;
    for i := 0 to High(FRows) do
      if (Trim(FRows[i].Note) <> '') and (seen.IndexOf(Trim(FRows[i].Note)) < 0) then
        begin
          seen.Add(Trim(FRows[i].Note));
          idx := Length(FRemarkIdx);
          SetLength(FRemarkIdx, idx + 1);
          FRemarkIdx[idx] := i;
          FStates.Add(Trim(FRows[i].Note));
        end;
  finally
    seen.Free;
  end;

  if FStates.Count = 0 then
    begin
      FreeAndNil(FStates);
      FRunDoneTick := GetTickCount;
      Exit;
    end;

  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddNoul(FQuestions, 'docs',
    '从查勘备注里数出"缺几件单证/材料"（缺 2 张就算 2）。没有提到缺件就填 -1。只填数字。');
  LayaAddNoul(FQuestions, 'repeat',
    '这条查勘备注里，是否出现"重复报案、同一部位再次报案、已私了后补报案、时间线对不上"这类情形？只回答 是 或 否。');
  LogLine(Format('laya       : %d 条案件，%d 条不同备注', [Length(FRows), FStates.Count]));
  TLayaBusy.Show(Self, '正在判读…', 'laya 正在读备注：数缺件、判是否重复或后补报案');
  FRunner.Start(@EvalWork, @EvalDone);
end;

procedure TLayaTriageForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 6, 'record');
end;

procedure TLayaTriageForm.EvalDone;
var
  i, k: Integer;
  res: TLayaResult;
  a: TLayaAnswer;
  said: string;
  used: Integer;
begin
  TLayaBusy.Hide(Self);
  if not FBatch.Ok then
    LogLine('laya       : batch failed, ' + FClient.LastError.Text);

  FRepeatAsked := 0;
  FRepeatAgree := 0;
  used := 0;
  if FBatch.Ok then
    for k := 0 to High(FRemarkIdx) do
      begin
        if k >= FBatch.Count then
          Break;
        res := FBatch.Item(k);
        if not res.Ok then
          Continue;
        i := FRemarkIdx[k];
        a := res.Answer('docs');
        if a.HasNoul then
          FRows[i].DocsMissing := Trunc(a.Noul);
        a := res.Answer('repeat');
        said := Trim(string(a.Choice));
        if said <> '' then
          FRows[i].ModelRepeat := (Pos('是', said) > 0) or SameText(said, 'yes')
        else if a.HasNoul then
          FRows[i].ModelRepeat := a.Noul >= 0.5
        else
          Continue;
        FRows[i].HasModel := True;
        Inc(used);
        Inc(FRepeatAsked);
        if FRows[i].ModelRepeat = RepeatKw(FRows[i].Note) then
          Inc(FRepeatAgree);
      end;

  LogLine(Format('laya       : batch ok=%s，拿到判读 %d / %d 条',
    [BoolToStr(FBatch.Ok, True), used, Length(FRows)]));
  LogLine(Format('laya 判"重复/后补报案"：%d 条里与关键字一致 %d 条',
    [FRepeatAsked, FRepeatAgree]));

  ComputeAll;
  RefreshQueue;
  if FCur >= 0 then
    ShowCase(FCur);
  RefreshStats;
  FillTable;
  RenderAll;

  if FSelfTest then
    begin
      AutoDecideAll;
      FRunDoneTick := GetTickCount;
    end;
  UpdateBusy;
  SetStatus(Format('判读完成：覆盖 %d/%d，重复报案判定与关键字一致 %d 条',
    [used, Length(FRows), FRepeatAgree]));
end;

{ -------------------------------------------------------------- queue actions - }

procedure TLayaTriageForm.RefreshQueue;
var
  i: Integer;
  mark: string;
begin
  lstQueue.Items.BeginUpdate;
  try
    lstQueue.Items.Clear;
    for i := 0 to High(FRows) do
      begin
        case FRows[i].Decision of
          1: mark := '查勘';
          2: mark := '直赔';
          3: mark := '转专家';
        else
          mark := '待办';
        end;
        lstQueue.Items.Add(Format('%s  ¥%s  %s  [%s]',
          [FRows[i].Claim, FormatFloat('#,##0', FRows[i].Amount), FRows[i].Kind, mark]));
      end;
    if (FCur >= 0) and (FCur < lstQueue.Items.Count) then
      lstQueue.ItemIndex := FCur;
  finally
    lstQueue.Items.EndUpdate;
  end;
end;

procedure TLayaTriageForm.ShowCase(Idx: Integer);
var
  R: TClaimRow;
  m: string;
begin
  if (Idx < 0) or (Idx > High(FRows)) then
    Exit;
  FCur := Idx;
  R := FRows[Idx];

  if R.HasModel then
    m := Format('laya：%s；缺件数 %s',
      [Iff(R.ModelRepeat, '疑似重复/后补报案', '未见重复报案'),
       Iff(R.DocsMissing >= 0, IntToStr(R.DocsMissing), '未提')])
  else
    m := 'laya：尚未判读（本地规则：' +
         Iff(RuleOnsite(R), '该到现场', '可直赔') + '）';

  mmoCase.Lines.BeginUpdate;
  try
    mmoCase.Lines.Clear;
    mmoCase.Lines.Add(Format('%s  %s  ¥%s', [R.Claim, R.Kind,
      FormatFloat('#,##0', R.Amount)]));
    mmoCase.Lines.Add('备注：' + R.Note);
    mmoCase.Lines.Add(m);
    mmoCase.Lines.Add('审计事后结论：' + Iff(R.TrulyOnsite, '确实该到现场', '确实不必到现场'));
  finally
    mmoCase.Lines.EndUpdate;
  end;
  UpdateBusy;
end;

procedure TLayaTriageForm.Decide(KindNo: Integer);
var
  R: TClaimRow;
begin
  if (FCur < 0) or (FCur > High(FRows)) then
    Exit;
  if FRows[FCur].Decision <> 0 then
    begin
      SetStatus('这一条已经判过了，队列里选下一条');
      Exit;
    end;

  R := FRows[FCur];
  FRows[FCur].Decision := KindNo;
  Inc(FDecided);
  case KindNo of
    1: Inc(FVisit);
    2: Inc(FRelease);
    3: Inc(FEscalate);
  end;
  if (KindNo = 2) and R.TrulyOnsite then
    begin
      Inc(FWrongRelease);
      FWrongAmount := FWrongAmount + R.Amount;
    end;
  if (KindNo = 1) and (not R.TrulyOnsite) then
    Inc(FWastedVisit);

  LogLine(Format('decide     : %s -> %s（审计 %s，¥%s）',
    [R.Claim, Iff(KindNo = 1, '查勘', Iff(KindNo = 2, '直赔', '转专家')),
     Iff(R.TrulyOnsite, '该查勘', '不必查勘'), FormatFloat('#,##0', R.Amount)]));

  RefreshQueue;
  RefreshStats;
  RenderAll;
  FillTable;

  if FCur < High(FRows) then
    if FRows[FCur + 1].Decision = 0 then
      ShowCase(FCur + 1);
  if FDecided >= Length(FRows) then
    SetStatus('全部判完：看左下"错放"与右下两条曲线');
end;

procedure TLayaTriageForm.AutoDecideAll;
var
  i: Integer;
begin
  for i := 0 to High(FRows) do
    if FRows[i].Decision = 0 then
      begin
        FCur := i;
        if FRows[i].Score >= 0.85 then
          Decide(1)
        else if FRows[i].Score <= 0.32 then
          Decide(2)
        else
          Decide(3);
      end;
  RefreshQueue;
  RefreshStats;
  FillTable;
  RenderAll;
end;

procedure TLayaTriageForm.btnAcceptClick(Sender: TObject);
begin
  Decide(1);
end;

procedure TLayaTriageForm.btnRejectClick(Sender: TObject);
begin
  Decide(2);
end;

procedure TLayaTriageForm.btnEscalateClick(Sender: TObject);
begin
  Decide(3);
end;

procedure TLayaTriageForm.btnRunClick(Sender: TObject);
begin
  RunLaya;
end;

procedure TLayaTriageForm.QueueClick(Sender: TObject);
begin
  if lstQueue.ItemIndex >= 0 then
    ShowCase(lstQueue.ItemIndex);
end;

{ --------------------------------------------------------------- three books - }

procedure TLayaTriageForm.RefreshStats;
var
  hours: Double;
begin
  hours := FVisit * HOURS_VISIT + FRelease * HOURS_RELEASE + FEscalate * HOURS_ESCALATE;

  lblStat.Caption := Format(
    '进度 %d/%d  查勘 %d 直赔 %d 转专家 %d' + sLineBreak +
    '错放 %d 件 ¥%s  白跑 %d 趟  工时 %.1f h（省 %.1f h）' + sLineBreak +
    '规则命中 %d 漏判 %d 误判 %d  laya 一致 %d/%d',
    [FDecided, Length(FRows), FVisit, FRelease, FEscalate,
     FWrongRelease, FormatFloat('#,##0', FWrongAmount), FWastedVisit,
     hours, Length(FRows) * HOURS_VISIT - hours,
     FRuleTp, FRuleFn, FRuleFp, FRepeatAgree, FRepeatAsked]);
end;

{ ------------------------------------------------------------------ drawing - }

// LCL's TextRect takes a TTextStyle, not the Win32 DT_* flags: this wrapper keeps
// the call sites readable and single-line, like the original DrawText calls.
procedure DrawCellText(cv: TCanvas; const R: TRect; const S: string;
  AAlign: TAlignment; ALayout: TTextLayout);
var
  st: TTextStyle;
begin
  st := cv.TextStyle;
  st.Alignment := AAlign;
  st.Layout := ALayout;
  st.SingleLine := True;
  st.Clipping := True;
  st.WordBreak := False;
  cv.TextRect(R, R.Left, R.Top, S, st);
end;

procedure TLayaTriageForm.DrawMatrix;
var
  bmp: TBitmap;
  W, H, cw, ch, x0, y0, i, lostAmt: Integer;
  cv: TCanvas;
  s: string;
  c: TColor;

  procedure Cell(const R2: TRect; const Txt: string; Clr: TColor);
  begin
    cv.Brush.Color := Clr;
    cv.Brush.Style := bsSolid;
    cv.FillRect(R2);
    cv.Pen.Color := clGray;
    cv.Rectangle(R2);
    cv.Font.Color := clWhite;
    cv.Font.Size := 12;
    cv.Font.Style := [fsBold];
    DrawCellText(cv, R2, Txt, taCenter, tlCenter);
    cv.Font.Style := [];
  end;

begin
  if (imgMain.Width < 64) or (imgMain.Height < 64) then
    Exit;
  W := imgMain.Width;
  H := imgMain.Height;
  bmp := TBitmap.Create;
  try
    bmp.SetSize(W, H);
    cv := bmp.Canvas;
    cv.Brush.Color := clWhite;
    cv.FillRect(0, 0, W, H);

    x0 := 130;
    y0 := 32;
    cw := (W - x0 - 130) div 2;
    ch := (H - y0 - 62) div 2;
    if (cw < 40) or (ch < 30) then
      Exit;

    cv.Font.Name := 'Microsoft YaHei UI';
    cv.Font.Style := [];
    cv.Font.Color := clBlack;
    cv.Font.Size := 9;

    // Column and row headers: rule verdict across, audited truth down.
    s := '规则：该到现场';
    DrawCellText(cv, Rect(x0, 4, x0 + cw, 28), s, taCenter, tlCenter);
    s := '规则：可直赔';
    DrawCellText(cv, Rect(x0 + cw, 4, x0 + cw * 2, 28), s, taCenter, tlCenter);
    s := '审计：确实该到现场';
    DrawCellText(cv, Rect(x0 + cw * 2 + 6, y0, W - 4, y0 + ch), s, taLeftJustify, tlCenter);
    s := '审计：确实不必';
    DrawCellText(cv, Rect(x0 + cw * 2 + 6, y0 + ch, W - 4, y0 + ch * 2), s, taLeftJustify, tlCenter);

    if FRuleTp > 0 then c := RGBToColor(56, 128, 84) else c := RGBToColor(208, 212, 216);
    Cell(Rect(x0, y0, x0 + cw - 4, y0 + ch - 4), Format('命中 %d', [FRuleTp]), c);
    if FRuleFn > 0 then c := RGBToColor(178, 62, 62) else c := RGBToColor(208, 212, 216);
    Cell(Rect(x0 + cw, y0, x0 + cw * 2 - 4, y0 + ch - 4), Format('漏判 %d', [FRuleFn]), c);
    if FRuleFp > 0 then c := RGBToColor(190, 132, 48) else c := RGBToColor(208, 212, 216);
    Cell(Rect(x0, y0 + ch, x0 + cw - 4, y0 + ch * 2 - 4), Format('误判 %d', [FRuleFp]), c);
    if FRuleTn > 0 then c := RGBToColor(56, 128, 84) else c := RGBToColor(208, 212, 216);
    Cell(Rect(x0 + cw, y0 + ch, x0 + cw * 2 - 4, y0 + ch * 2 - 4), Format('命中 %d', [FRuleTn]), c);

    lostAmt := 0;
    for i := 0 to High(FRows) do
      if (not RuleOnsite(FRows[i])) and FRows[i].TrulyOnsite then
        lostAmt := lostAmt + Round(FRows[i].Amount);
    cv.Font.Color := clBlack;
    cv.Font.Size := 9;
    s := Format('漏判的 %d 件合计 ¥%s：这是"规则说不用去、结果该去"的敞口',
      [FRuleFn, FormatFloat('#,##0', lostAmt)]);
    DrawCellText(cv, Rect(8, H - 30, W - 8, H - 6), s, taLeftJustify, tlCenter);

    imgMain.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
  imgMain.Invalidate;
end;

procedure TLayaTriageForm.DrawCurves;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  if Length(FCurveVisit) = 0 then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], '综合分排序', lcLine, LayaChartPalette(0));
  LayaSeriesStart(S[1], '纯金额排序', lcStep, LayaChartPalette(3));
  for i := 0 to High(FCurveVisit) do
    begin
      LayaSeriesAdd(S[0], FCurveVisit[i], FCurveLossM[i]);
      LayaSeriesAdd(S[1], FCurveVisit[i], FCurveLossA[i]);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := '查勘比例 vs 漏放的真查勘案件占比（越低越好）';
  Opt.XCaption := '送去查勘的案件比例 %';
  Opt.YCaption := '漏放占比 %';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 100;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 105;
  Opt.XDecimals := 0;
  Opt.YDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 44;
  Opt.PadBottom := 30;

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;
  imgSecond.Invalidate;
end;

procedure TLayaTriageForm.RenderAll;
var
  i, n: Integer;
  at40m, at40a: Double;
begin
  FRendered := True;
  DrawMatrix;
  DrawCurves;

  n := Length(FRows);
  at40m := 100;
  at40a := 100;
  if n > 0 then
    for i := 0 to High(FCurveVisit) do
      if Abs(FCurveVisit[i] - 40) <= 100 / n + 0.01 then
        begin
          at40m := FCurveLossM[i];
          at40a := FCurveLossA[i];
        end;

  lblMainNote.Caption := Format(
    '本地规则：命中 %d，漏判 %d 件，误判 %d 件。漏判才是成本——该查勘却直赔，赔出去的是钱。',
    [FRuleTp + FRuleTn, FRuleFn, FRuleFp]);
  lblSecondNote.Caption := Format(
    '只查勘 40%% 案件时：按综合分漏放 %.0f%% 的真查勘案件，纯按金额漏放 %.0f%%。同样的查勘人力，排得好就漏得少。',
    [at40m, at40a]);
end;

{ -------------------------------------------------------------------- table -- }

procedure TLayaTriageForm.FillTable;
var
  sl: TStringList;
  i, flag: Integer;
  mark, audit: string;
begin
  sl := TStringList.Create;
  try
    sl.Add(Format('判完 %d/%d：错放 %d 件（¥%s），白跑 %d 趟，工时 %.1f h（全查勘需 %.1f h）',
      [FDecided, Length(FRows), FWrongRelease, FormatFloat('#,##0', FWrongAmount),
       FWastedVisit,
       FVisit * HOURS_VISIT + FRelease * HOURS_RELEASE + FEscalate * HOURS_ESCALATE,
       Length(FRows) * HOURS_VISIT]));
    sl.Add(Format('规则与审计不一致 %d 条（行尾 *）；laya 判"重复报案"%d 条、与关键字一致 %d 条',
      [FRuleFn + FRuleFp, FRepeatAsked, FRepeatAgree]));
    sl.Add('案件 | 金额 | 类别 | laya | 规则 | 审计 | 决定');
    sl.Add('-------------------------------------------------------------');
    for i := 0 to High(FRows) do
      begin
        flag := 0;
        if RuleOnsite(FRows[i]) <> FRows[i].TrulyOnsite then
          flag := 1;
        case FRows[i].Decision of
          1: mark := '查勘';
          2: mark := '直赔';
          3: mark := '转专家';
        else
          mark := '待办';
        end;
        audit := Iff(FRows[i].TrulyOnsite, '该查勘', '不必');
        sl.Add(Format('%s | %s | %s | %s | %s | %s | %s%s',
          [FRows[i].Claim, FormatFloat('#,##0', FRows[i].Amount), FRows[i].Kind,
           Iff(FRows[i].HasModel, Iff(FRows[i].ModelRepeat, '重复', '常规'), '—'),
           Iff(RuleOnsite(FRows[i]), '查勘', '直赔'),
           audit, mark, Iff(flag = 1, ' *', '')]));
      end;
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

{ ---------------------------------------------------------------- reporting -- }

procedure TLayaTriageForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  hours: Double;
begin
  hours := FVisit * HOURS_VISIT + FRelease * HOURS_RELEASE + FEscalate * HOURS_ESCALATE;
  fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# triage outcome');
    sl.Add('claims,decided,visit,release,escalate,wrong_release,wrong_amount,wasted_visit,hours,saved_hours');
    sl.Add(Format('%d,%d,%d,%d,%d,%d,%.2f,%d,%.2f,%.2f',
      [Length(FRows), FDecided, FVisit, FRelease, FEscalate, FWrongRelease,
       FWrongAmount, FWastedVisit, hours, Length(FRows) * HOURS_VISIT - hours]));
    sl.Add('');
    sl.Add('# local rule confusion');
    sl.Add('tp,fp,fn,tn,model_agree_with_keyword,model_flagged');
    sl.Add(Format('%d,%d,%d,%d,%d,%d',
      [FRuleTp, FRuleFp, FRuleFn, FRuleTn, FRepeatAgree, FRepeatAsked]));
    sl.Add('');
    sl.Add('# per claim');
    sl.Add('claim,amount,kind,score,model_repeat,rule_onsite,audit_onsite,docs_missing,decision');
    for i := 0 to High(FRows) do
      sl.Add(Format('%s,%.2f,%s,%.4f,%d,%d,%d,%d,%d',
        [FRows[i].Claim, FRows[i].Amount, FRows[i].Kind, FRows[i].Score,
         Ord(FRows[i].ModelRepeat), Ord(RuleOnsite(FRows[i])), Ord(FRows[i].TrulyOnsite),
         FRows[i].DocsMissing, FRows[i].Decision]));
    sl.Add('');
    sl.Add('# policy curve');
    sl.Add('visit_pct,loss_by_score,loss_by_amount');
    for i := 0 to High(FCurveVisit) do
      sl.Add(Format('%.2f,%.2f,%.2f', [FCurveVisit[i], FCurveLossM[i], FCurveLossA[i]]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(fn, sl.Text);   // UTF-8 with BOM, like the reference
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaTriageForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaTriageForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  FRunner.Tick;
  elapsed := GetTickCount - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  // Wait for the attach to settle: without this the batch runs against a closed
  // client and the notes silently stay unread.
  if (FShotTick = 0) and FAttachTried and (not FRunner.Busy)
     and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: reading notes, then judging every claim');
      RunLaya;
      Exit;
    end;

  if (FShotTick = 1) and (not FRunner.Busy) then
    begin
      if FRunDoneTick = 0 then
        FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;

  if (FShotTick = 2) and (GetTickCount - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: wide + narrow snapshots, then closing');
      LayaAuditLayout(Self, FBaseName, 1100);
      RenderAll;
      Close;
      Exit;
    end;
end;

procedure TLayaTriageForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaTriageForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  SaveStatsCsv;
  SaveScreenshot;
  if (FClient <> nil) and (FClient.Connected or FAttachTried) then
    FClient.Disconnect;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaTriageForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FRunner <> nil then
    FreeAndNil(FRunner);
  if FClient <> nil then
    FreeAndNil(FClient);
  if FManager <> nil then
    FreeAndNil(FManager);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

end.
