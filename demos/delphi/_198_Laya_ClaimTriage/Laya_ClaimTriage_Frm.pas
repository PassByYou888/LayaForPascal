unit Laya_ClaimTriage_Frm;
// ============================================================================
//  _198_Laya_ClaimTriage - 理赔单证分诊台：一条一条判，判完看账。
//
//  这一版故意不叫"运行"。桌上摊着 30 张待处理案件，左边是队列，点开哪张看
//  哪张；你要在【查勘】【直赔】【转专家】之间做决定。每做一次决定，左边的账
//  就动一次：错放了几件、白跑了几趟、省下了多少查勘工时。
//
//  为什么做成"逐条"而不是"一键出表"：分诊的真实成本不在平均值，而在尾部——
//  一件该查勘却直赔的案件，赔出去的是几万块；一件不该查勘却派人的案件，白烧
//  3.5 小时。平均值看不出这两件事，逐条的账才看得出。
//
//  laya 在这里只做两件事：从查勘员手写备注里数出"缺几件单证"，并判断这条备注
//  是否属于"重复报案 / 后补报案 / 时间线对不上"这类情形。第二个判断有本地关键字
//  规则做对照，两者一致率当场列出——模型是第二个意见，按钮在人手上。
//
//  文件（都在 exe 旁边）：
//      _198_Laya_ClaimTriage_service.json   endpoint
//      _198_Laya_ClaimTriage_data.csv       claim|amount|kind|note|onsite
//      _198_Laya_ClaimTriage_run.log        事件日志
//      _198_Laya_ClaimTriage_stats.csv      逐案判读 + 两条策略曲线
//      _198_Laya_ClaimTriage_screen.png     关闭时截图
//
//  命令行：-selftest  连接、判读、自动走完 30 条、截图、关窗
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge,
  Laya.Stat, Laya.Chart;

type
  { 一张待处理案件：登记信息、备注原文、事后审计结论，以及三方给出的意见。 }
  TClaimRow = record
    Claim: string;
    Kind: string;
    Note: string;
    Amount: Double;
    TrulyOnsite: Boolean;   { 审计事后认定：确实该到现场 }
    DocsMissing: Integer;   { laya 从备注里抽出的缺件数，-1 = 没提到 }
    ModelRepeat: Boolean;   { laya 判："重复/后补报案" }
    HasModel: Boolean;
    Decision: Integer;      { 0 未处理 1 查勘 2 直赔 3 转专家 }
    Score: Double;          { 综合分诊分，越大越该先查勘 }
  end;

  TLayaTriageForm = class(TForm)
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
    lblQueueCaption: TLabel;
    lstQueue: TListBox;
    lblCaseCaption: TLabel;
    mmoCase: TMemo;
    lblStat: TLabel;
    btnAccept: TButton;
    btnReject: TButton;
    btnEscalate: TButton;
    btnConnect: TButton;
    btnRun: TButton;
    lblService: TLabel;
    pnlRight: TPanel;
    lblMainCaption: TLabel;
    imgMain: TImage;
    lblMainNote: TLabel;
    lblSecondCaption: TLabel;
    imgSecond: TImage;
    lblSecondNote: TLabel;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FCurveVisit, FCurveLossM, FCurveLossA: TDoubleArray;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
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
    procedure Decide(Kind: Integer);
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
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaTriageForm: TLayaTriageForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2400;
  SELFTEST_SETTLE = 1800;
  HOURS_VISIT = 3.5;
  HOURS_RELEASE = 0.2;
  HOURS_ESCALATE = 1.0;

{ --------------------------------------------------------------- local rules - }

{ 登记面能看出来的东西：类别、金额、备注里的诉求词。这是可审计的规则，
  和模型判读并排放，谁对谁错留给复核员。 }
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

{ 备注里的"异常情形"词。注意：类别（人伤/火烧）不并进来，评分时分开加权，
  否则人伤案件无论备注写什么都会被顶到最前面。 }
function KwHit(const S: string): Boolean;
begin
  Result := (Pos('缺', S) > 0) or (Pos('待核', S) > 0) or (Pos('调取', S) > 0) or
            (Pos('拆', S) > 0) or (Pos('争议', S) > 0) or (Pos('未出', S) > 0) or
            (Pos('待定', S) > 0) or (Pos('报案', S) > 0) or (Pos('私了', S) > 0) or
            (Pos('复勘', S) > 0) or (Pos('第三次', S) > 0);
end;

{ laya 判的是不是同一件事：重复报案 / 后补报案 / 时间线对不上 }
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

procedure TLayaTriageForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaTriageForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ ------------------------------------------------------------------- loading - }

procedure TLayaTriageForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;
  f: TArray<string>;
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
      FLog.Write_('data       : missing ' + ExtractFileName(fn));
      Exit;
    end;

  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn, TEncoding.UTF8);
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
        FRows[p].Amount := StrToFloatDef(StringReplace(Field(1), ',', '.', []), 0);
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
                      0.80 * IfThen(KwHit(FRows[i].Note), 1.0, 0.0);

  { 本地规则 × 审计真值：这是"桌面今天在用的那套判断"的真实水平 }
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

{ 把案件按某种排序取前 k 个当"查勘"，算还剩多少真查勘案件没被覆盖 }
procedure TLayaTriageForm.BuildPolicyCurve(ByAmount: Boolean);
var
  idx: TIntArray;
  i, j, k, n, tmp, Cnt: Integer;
  lost: Double;
begin
  n := Length(FRows);
  if n = 0 then
    Exit;
  SetLength(idx, n);
  for i := 0 to n - 1 do
    idx[i] := i;

  { 插入排序：n 只有 30，够用 }
  for i := 1 to n - 1 do
    begin
      tmp := idx[i];
      j := i - 1;
      while (j >= 0) and
        (ByAmount and (FRows[idx[j]].Amount < FRows[tmp].Amount) or
         (not ByAmount) and (FRows[idx[j]].Score < FRows[tmp].Score)) do
        begin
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

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaTriageForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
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

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName +
    '_service.json');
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
  FTimer.OnTimer := TimerTick;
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
  FRunner.Start(AttachWork, AttachDone);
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

{ --------------------------------------------------------------- laya 判读 --- }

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
    '从查勘备注里数出“缺几件单证/材料”（缺 2 张就算 2）。没有提到缺件就填 -1。只填数字。');
  LayaAddNoul(FQuestions, 'repeat',
    '这条查勘备注里，是否出现“重复报案、同一部位再次报案、已私了后补报案、时间线对不上”这类情形？只回答 是 或 否。');
  LogLine(Format('laya       : %d 条案件，%d 条不同备注', [Length(FRows), FStates.Count]));
  TLayaBusy.Show(Self, '正在判读…', 'laya 正在读备注：数缺件、判是否重复或后补报案');
  FRunner.Start(EvalWork, EvalDone);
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
        said := Trim(a.Choice);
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
  LogLine(Format('laya 判“重复/后补报案”：%d 条里与关键字一致 %d 条',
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

{ ------------------------------------------------------------------ 队列操作 - }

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
      [IfThen(R.ModelRepeat, '疑似重复/后补报案', '未见重复报案'),
       IfThen(R.DocsMissing >= 0, IntToStr(R.DocsMissing), '未提')])
  else
    m := 'laya：尚未判读（本地规则：' +
         IfThen(RuleOnsite(R), '该到现场', '可直赔') + '）';

  mmoCase.Lines.BeginUpdate;
  try
    mmoCase.Lines.Clear;
    mmoCase.Lines.Add(Format('%s  %s  ¥%s', [R.Claim, R.Kind,
      FormatFloat('#,##0', R.Amount)]));
    mmoCase.Lines.Add('备注：' + R.Note);
    mmoCase.Lines.Add(m);
    mmoCase.Lines.Add('审计事后结论：' + IfThen(R.TrulyOnsite, '确实该到现场', '确实不必到现场'));
  finally
    mmoCase.Lines.EndUpdate;
  end;
  UpdateBusy;
end;

procedure TLayaTriageForm.Decide(Kind: Integer);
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
  FRows[FCur].Decision := Kind;
  Inc(FDecided);
  case Kind of
    1: Inc(FVisit);
    2: Inc(FRelease);
    3: Inc(FEscalate);
  end;
  if (Kind = 2) and R.TrulyOnsite then
    begin
      Inc(FWrongRelease);
      FWrongAmount := FWrongAmount + R.Amount;
    end;
  if (Kind = 1) and (not R.TrulyOnsite) then
    Inc(FWastedVisit);

  LogLine(Format('decide     : %s -> %s（审计 %s，¥%s）',
    [R.Claim, IfThen(Kind = 1, '查勘', IfThen(Kind = 2, '直赔', '转专家')),
     IfThen(R.TrulyOnsite, '该查勘', '不必查勘'), FormatFloat('#,##0', R.Amount)]));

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

{ ------------------------------------------------------------------- 三本账 -- }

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

{ ------------------------------------------------------------------- drawing - }

procedure DrawTxt(cv: TCanvas; const R: TRect; const S: string; Flags: LongWord);
var
  R2: TRect;
begin
  R2 := R;
  DrawText(cv.Handle, PChar(S), Length(S), R2, Flags);
end;

procedure FillCell(cv: TCanvas; const R: TRect; const Txt: string; Clr: TColor);
begin
  cv.Brush.Color := Clr;
  cv.Brush.Style := bsSolid;
  cv.FillRect(R);
  cv.Pen.Color := clGray;
  cv.Rectangle(R);
  cv.Font.Color := clWhite;
  cv.Font.Size := 12;
  cv.Font.Style := [fsBold];
  DrawTxt(cv, R, Txt, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
  cv.Font.Style := [];
end;

procedure TLayaTriageForm.DrawMatrix;
var
  W, H, cw, ch, x0, y0, i, lostAmt: Integer;
  cv: TCanvas;
  s: string;
  c: TColor;
begin
  if (imgMain.Width < 64) or (imgMain.Height < 64) then
    Exit;
  cv := imgMain.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, imgMain.Width, imgMain.Height));

  W := imgMain.Width;
  H := imgMain.Height;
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

  s := '规则：该到现场';
  DrawTxt(cv, Rect(x0, 4, x0 + cw, 28), s, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
  s := '规则：可直赔';
  DrawTxt(cv, Rect(x0 + cw, 4, x0 + cw * 2, 28), s, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
  s := '审计：确实该到现场';
  DrawTxt(cv, Rect(x0 + cw * 2 + 6, y0, W - 4, y0 + ch), s,
    DT_LEFT or DT_VCENTER or DT_SINGLELINE);
  s := '审计：确实不必';
  DrawTxt(cv, Rect(x0 + cw * 2 + 6, y0 + ch, W - 4, y0 + ch * 2), s,
    DT_LEFT or DT_VCENTER or DT_SINGLELINE);

  if FRuleTp > 0 then c := RGB(56, 128, 84) else c := RGB(208, 212, 216);
  FillCell(cv, Rect(x0, y0, x0 + cw - 4, y0 + ch - 4), Format('命中 %d', [FRuleTp]), c);
  if FRuleFn > 0 then c := RGB(178, 62, 62) else c := RGB(208, 212, 216);
  FillCell(cv, Rect(x0 + cw, y0, x0 + cw * 2 - 4, y0 + ch - 4), Format('漏判 %d', [FRuleFn]), c);
  if FRuleFp > 0 then c := RGB(190, 132, 48) else c := RGB(208, 212, 216);
  FillCell(cv, Rect(x0, y0 + ch, x0 + cw - 4, y0 + ch * 2 - 4), Format('误判 %d', [FRuleFp]), c);
  if FRuleTn > 0 then c := RGB(56, 128, 84) else c := RGB(208, 212, 216);
  FillCell(cv, Rect(x0 + cw, y0 + ch, x0 + cw * 2 - 4, y0 + ch * 2 - 4), Format('命中 %d', [FRuleTn]), c);

  lostAmt := 0;
  for i := 0 to High(FRows) do
    if (not RuleOnsite(FRows[i])) and FRows[i].TrulyOnsite then
      lostAmt := lostAmt + Round(FRows[i].Amount);
  cv.Font.Color := clBlack;
  cv.Font.Size := 9;
  s := Format('漏判的 %d 件合计 ¥%s：这是“规则说不用去、结果该去”的敞口',
    [FRuleFn, FormatFloat('#,##0', lostAmt)]);
  DrawTxt(cv, Rect(8, H - 30, W - 8, H - 6), s, DT_LEFT or DT_VCENTER or DT_SINGLELINE);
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
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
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

{ ------------------------------------------------------------------- 表格 --- }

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
    sl.Add(Format('规则与审计不一致 %d 条（行尾 *）；laya 判“重复报案”%d 条、与关键字一致 %d 条',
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
        audit := IfThen(FRows[i].TrulyOnsite, '该查勘', '不必');
        sl.Add(Format('%s | %s | %s | %s | %s | %s | %s%s',
          [FRows[i].Claim, FormatFloat('#,##0', FRows[i].Amount), FRows[i].Kind,
           IfThen(FRows[i].HasModel, IfThen(FRows[i].ModelRepeat, '重复', '常规'), '—'),
           IfThen(RuleOnsite(FRows[i]), '查勘', '直赔'),
           audit, mark, IfThen(flag = 1, ' *', '')]));
      end;
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

{ ----------------------------------------------------------------- report --- }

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
    sl.SaveToFile(fn, TEncoding.UTF8);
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

  if (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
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
      LogLine('selftest: closing');
      Close;
      Exit;
    end;
end;

procedure TLayaTriageForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaTriageForm.FormClose(Sender: TObject; var Action: TCloseAction);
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
    begin
      Application.Terminate;
      Halt(0);
    end;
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
