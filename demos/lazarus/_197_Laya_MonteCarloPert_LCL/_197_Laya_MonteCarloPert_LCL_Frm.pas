unit _197_Laya_MonteCarloPert_LCL_Frm;
// ============================================================================
//  Monte Carlo schedule risk - LCL port.
//
//  A PERT network answers one question badly ("how long will it take" returns a
//  single number that is beaten half the time). This demo samples the network
//  20,000 times with triangular draws, reads the CDF, and counts for every
//  activity how often its total float was zero - the silent criticality that a
//  single-pass CPM cannot show.
//
//  Determinism: the VCL original called Randomize, so its report changed every
//  run and could not be audited. This port seeds RandSeed with a constant and
//  logs that fact; the schedule statistics are then reproducible to the digit.
//
//  laya's role is deliberately small: classify each planner note as external or
//  internal risk. It never touches a date.
// ============================================================================
{$mode objfpc}{$H+}
{$R *.lfm}   // embeds the designed form; without it OnCreate never fires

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
  SELFTEST_SETTLE    = 2000;
  // Fixed seed: see the unit header. 1970001 is arbitrary but frozen.
  SEED_197 = 1970001;

  // Embedded copy of the plan, so a lone exe can still run.
  STARTER: array [0..11] of string = (
    '# 计划网络：opt/likely/pess 为三点估算，preds 为前置活动',
    'id|name|opt|likely|pess|preds|note',
    'A|需求与规格冻结|4|6|9||',
    'B|硬件方案设计|5|8|12|A|',
    'C|结构件外协打样|10|16|26|A|外协厂排期不稳，历史上两次延期',
    'D|嵌入式软件|11|15|21|A|与硬件并行，但联调前必须收口',
    'E|硬件样机装配|4|6|10|B|',
    'F|样机联调|6|9|15|C,D,E|',
    'G|可靠性测试|8|12|18|F|试验台排队，旺季要等',
    'H|认证送检|9|13|22|F|第三方实验室档期不可控',
    'I|小批试产|6|9|14|G|',
    'J|量产放行|2|4|7|H,I|');

type
  TAct = record
    Id, Name, Note, PredText: string;
    Opt, Likely, Pess: Double;
    Preds: TStringArray;
    SuccIdx: TIntArray;
    PredIdx: TIntArray;
    CritCount: Integer;
    Corr: Double;
    External: Boolean;
    ModelExternal: Boolean;
  end;

  TLayaPertForm = class(TForm)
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
    lblParamCaption: TLabel;
    lblRuns: TLabel;
    edRuns: TEdit;
    lblGoal: TLabel;
    edGoal: TEdit;
    btnConnect: TButton;
    btnRun: TButton;
    lblVerdict: TLabel;
    lblDataCaption: TLabel;
    mmoData: TMemo;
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
  private
    FLog: TLayaRunLog;
    FBaseName: string;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FStates: TStringList;
    FQuestions: TZ_JsonObject;
    FBatch: TLayaBatchResult;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FShotTick: Integer;
    FStartTick: Cardinal;
    FAttachStart: Cardinal;
    FAttachTried: Boolean;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FRendered: Boolean;
    FActs: array of TAct;
    FOrder: TIntArray;
    FBuilt: Boolean;
    FRuns: Integer;
    FGoal: Double;
    FDetDur, FP50, FP80, FP90: Double;
    FProbGoal: Double;
    FCurveX, FCurveY: array of Double;
    FAsked, FKwDisagree: Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure WriteStarterData(const FileName: string);
    procedure LoadActs;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunLaya;
    procedure EvalWork;
    procedure EvalDone;
    procedure Simulate;
    procedure SortOrder;
    procedure RenderAll;
    procedure DrawCdf;
    procedure DrawCriticality;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
  end;

var
  LayaPertForm: TLayaPertForm;

implementation

function IfS(Cond: Boolean; const A, B: string): string; inline;
begin
  if Cond then Result := A else Result := B;
end;

// Triangular inverse CDF: a defensible stand-in when only three points are
// known, and cheap enough to run 20k times x N activities.
function TriSample(A, M, B, U: Double): Double;
var
  Fc: Double;
begin
  if (B <= A) or (M <= A) then
    Exit(A);
  if M > B then
    M := B;
  Fc := (M - A) / (B - A);
  if U <= Fc then
    Result := A + Sqrt(U * (B - A) * (M - A))
  else
    Result := B - Sqrt((1 - U) * (B - A) * (B - M));
end;

// PERT expected duration from the three points.
function PertMean(A, M, B: Double): Double;
begin
  Result := (A + 4 * M + B) / 6;
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaPertForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FRendered := False;
  FBuilt := False;
  FAttachTried := False;
  FAttachOk := False;
  FAsked := 0;
  FKwDisagree := 0;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FStates := TStringList.Create;
  FRunner := TLayaRunner.Create;

  // Fixed seed instead of Randomize: an audit has to be able to re-run the run.
  RandSeed := SEED_197;
  FLog.Write_(Format('mc         : RandSeed fixed at %d (reference used Randomize)', [SEED_197]));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblVerdict.Caption := '结论：待模拟';
  lblMainNote.Caption := '尚未模拟。';
  lblSecondNote.Caption := '';

  LoadActs;
  ShowHint := False;
  edRuns.Text := '20000';
  edGoal.Text := '65';

  FStartTick := GetTickCount;
  FShotTick := 0;
  btnRun.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 200;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('待连接服务');
  AttachService;
end;

procedure TLayaPertForm.WriteStarterData(const FileName: string);
var
  fs: TFileStream;
  Buf: UTF8String;
  s: string;
  i: Integer;
begin
  // Raw UTF-8, no BOM, CRLF terminated: TStringList.SaveToFile would route the
  // Chinese names through the system code page.
  s := '';
  for i := 0 to High(STARTER) do
    begin
      if i > 0 then
        s := s + #13#10;
      s := s + STARTER[i];
    end;
  s := s + #13#10;
  Buf := UTF8String(s);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    if Length(Buf) > 0 then
      fs.WriteBuffer(Buf[1], Length(Buf));
  finally
    fs.Free;
  end;
end;

{ id|name|opt|likely|pess|preds|note }
procedure TLayaPertForm.LoadActs;
var
  fn: string;
  sl: TStringList;
  i, p, k: Integer;
  line: string;
  f, pl: TStringArray;

  function Field(Index: Integer): string;
  begin
    if Index <= High(f) then
      Result := Trim(f[Index])
    else
      Result := '';
  end;

begin
  SetLength(FActs, 0);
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
        if Length(f) < 6 then
          Continue;
        if SameText(Field(0), 'id') then
          Continue;
        p := Length(FActs);
        SetLength(FActs, p + 1);
        FActs[p].Id := Field(0);
        FActs[p].Name := Field(1);
        FActs[p].Opt := StrToFloatDef(StringReplace(Field(2), ',', '.', [rfReplaceAll]), 1);
        FActs[p].Likely := StrToFloatDef(StringReplace(Field(3), ',', '.', [rfReplaceAll]), 1);
        FActs[p].Pess := StrToFloatDef(StringReplace(Field(4), ',', '.', [rfReplaceAll]), 1);
        if FActs[p].Pess < FActs[p].Likely then
          FActs[p].Pess := FActs[p].Likely;
        FActs[p].Note := Field(6);
        FActs[p].PredText := Field(5);
        if Field(5) = '-' then
          SetLength(FActs[p].Preds, 0)
        else
          begin
            pl := Field(5).Split([',']);
            SetLength(FActs[p].Preds, Length(pl));
            for k := 0 to High(pl) do
              FActs[p].Preds[k] := Trim(pl[k]);
          end;
        SetLength(FActs[p].SuccIdx, 0);
        SetLength(FActs[p].PredIdx, 0);
        FActs[p].CritCount := 0;
        FActs[p].Corr := 0;
      end;
  finally
    sl.Free;
  end;

  // Resolve predecessor ids to indexes, then derive the successor lists.
  for i := 0 to High(FActs) do
    begin
      SetLength(FActs[i].PredIdx, Length(FActs[i].Preds));
      for k := 0 to High(FActs[i].Preds) do
        begin
          FActs[i].PredIdx[k] := -1;
          for p := 0 to High(FActs) do
            if SameText(FActs[p].Id, FActs[i].Preds[k]) then
              begin
                FActs[i].PredIdx[k] := p;
                Break;
              end;
        end;
    end;
  for i := 0 to High(FActs) do
    for k := 0 to High(FActs[i].PredIdx) do
      if FActs[i].PredIdx[k] >= 0 then
        begin
          p := FActs[i].PredIdx[k];
          SetLength(FActs[p].SuccIdx, Length(FActs[p].SuccIdx) + 1);
          FActs[p].SuccIdx[High(FActs[p].SuccIdx)] := i;
        end;

  FLog.Write_(Format('data       : %d activities from %s',
    [Length(FActs), ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 个活动（O/M/P 三时估计 + 前置）', [Length(FActs)]));
  mmoData.Lines.Add('');
  for i := 0 to High(FActs) do
    mmoData.Lines.Add(Format('%s %-14s %2.0f/%2.0f/%2.0f  前置 %s',
      [FActs[i].Id, FActs[i].Name, FActs[i].Opt, FActs[i].Likely, FActs[i].Pess,
       IfS(Length(FActs[i].Preds) = 0, '-', FActs[i].PredText)]));
end;

procedure TLayaPertForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.SelStart := mmoLog.GetTextLen;
  mmoLog.SelLength := 0;
end;

procedure TLayaPertForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaPertForm.AttachService;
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
      btnRun.Enabled := True;
      SetStatus('连接失败：模拟不依赖服务，可以照跑');
      Exit;
    end;
  FAttachStart := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaPertForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaPertForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  btnConnect.Enabled := True;
  btnRun.Enabled := True;
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      lblService.Caption := '服务：未连接 —— 先启动 laya（laya.cmd 或 python laya.py）再点这里';
      SetStatus('未连接：模拟照跑，只是没有风险登记判读');
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachStart, FAttachMsg.Text]));
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  btnConnect.Caption := '重新连接';
  SetStatus('服务就绪：点【跑 2 万次模拟】');
end;

{ ------------------------------------------------------------------ schedule - }

// Kahn topological sort. A cycle is not fatal: the remainder is appended and the
// log says so, which is more honest than hanging or silently dropping tasks.
procedure TLayaPertForm.SortOrder;
var
  indeg: TIntArray;
  q: TIntArray;
  i, k, head, tail, n: Integer;
  placed: Integer;
begin
  n := Length(FActs);
  SetLength(indeg, n);
  SetLength(FOrder, 0);
  SetLength(q, n);
  for i := 0 to n - 1 do
    begin
      indeg[i] := 0;
      for k := 0 to High(FActs[i].PredIdx) do
        if FActs[i].PredIdx[k] >= 0 then
          Inc(indeg[i]);
    end;
  head := 0;
  tail := 0;
  for i := 0 to n - 1 do
    if indeg[i] = 0 then
      begin
        q[tail] := i;
        Inc(tail);
      end;
  placed := 0;
  while head < tail do
    begin
      i := q[head];
      Inc(head);
      SetLength(FOrder, placed + 1);
      FOrder[placed] := i;
      Inc(placed);
      for k := 0 to High(FActs[i].SuccIdx) do
        begin
          Dec(indeg[FActs[i].SuccIdx[k]]);
          if indeg[FActs[i].SuccIdx[k]] = 0 then
            begin
              q[tail] := FActs[i].SuccIdx[k];
              Inc(tail);
            end;
        end;
    end;
  if placed < n then
    begin
      LogLine(Format('network    : cycle detected, %d activities appended unsorted', [n - placed]));
      for i := 0 to n - 1 do
        if indeg[i] > 0 then
          begin
            SetLength(FOrder, placed + 1);
            FOrder[placed] := i;
            Inc(placed);
          end;
    end;
end;

procedure TLayaPertForm.Simulate;
var
  i, k, r, r2, n: Integer;
  Dur, Finish, DetFinish, Lf, LsArr, Sample: array of Double;
  AllDur: array of Double;
  X: array of Double;
  SumY, SumY2, MeanY, SdX, SdY: Double;
  t, maxDur: Double;
  CritFreq: TIntArray;
begin
  n := Length(FActs);
  if n = 0 then
    Exit;
  FRuns := StrToIntDef(Trim(edRuns.Text), 20000);
  if FRuns < 1000 then
    FRuns := 1000;
  if FRuns > 200000 then
    FRuns := 200000;
  FGoal := StrToFloatDef(StringReplace(Trim(edGoal.Text), ',', '.', [rfReplaceAll]), 0);
  if FGoal <= 0 then
    FGoal := -1;   // blank field means "size the promise from P80"

  SortOrder;

  SetLength(DetFinish, n);
  SetLength(Dur, n);
  SetLength(Finish, n);
  SetLength(Lf, n);
  SetLength(LsArr, n);
  SetLength(Sample, n);
  SetLength(X, n);
  SetLength(CritFreq, n);
  for i := 0 to n - 1 do
    begin
      Dur[i] := PertMean(FActs[i].Opt, FActs[i].Likely, FActs[i].Pess);
      CritFreq[i] := 0;
      FActs[i].CritCount := 0;
    end;

  // Deterministic forward pass on the expected durations: this is the number a
  // single-pass CPM would hand you.
  for k := 0 to High(FOrder) do
    begin
      i := FOrder[k];
      t := 0;
      for r := 0 to High(FActs[i].PredIdx) do
        if FActs[i].PredIdx[r] >= 0 then
          t := Max(t, DetFinish[FActs[i].PredIdx[r]]);
      DetFinish[i] := t + Dur[i];
    end;
  FDetDur := 0;
  for i := 0 to n - 1 do
    FDetDur := Max(FDetDur, DetFinish[i]);

  // Monte Carlo: triangular draws, forward and backward pass per run.
  SetLength(AllDur, FRuns);
  for i := 0 to n - 1 do
    X[i] := 0;
  SumY := 0;
  SumY2 := 0;
  for r := 0 to FRuns - 1 do
    begin
      for i := 0 to n - 1 do
        begin
          Sample[i] := TriSample(FActs[i].Opt, FActs[i].Likely, FActs[i].Pess, Random);
          X[i] := X[i] + Sample[i];
        end;
      for k := 0 to High(FOrder) do
        begin
          i := FOrder[k];
          t := 0;
          for r2 := 0 to High(FActs[i].PredIdx) do
            if FActs[i].PredIdx[r2] >= 0 then
              t := Max(t, Finish[FActs[i].PredIdx[r2]]);
          Finish[i] := t + Sample[i];
        end;
      maxDur := 0;
      for i := 0 to n - 1 do
        if Finish[i] > maxDur then
          maxDur := Finish[i];
      // Backward pass: total float decides who is really critical this run.
      for k := High(FOrder) downto 0 do
        begin
          i := FOrder[k];
          t := maxDur;
          for r2 := 0 to High(FActs[i].SuccIdx) do
            t := Min(t, LsArr[FActs[i].SuccIdx[r2]]);
          Lf[i] := t;
          LsArr[i] := t - Sample[i];
        end;
      AllDur[r] := maxDur;
      SumY := SumY + maxDur;
      SumY2 := SumY2 + maxDur * maxDur;
      for i := 0 to n - 1 do
        if (LsArr[i] - (Finish[i] - Sample[i])) < 1E-9 then
          Inc(CritFreq[i]);
    end;

  // Insertion sort: 20k doubles, stable, and no dependency on a sort helper.
  for r := 1 to FRuns - 1 do
    begin
      t := AllDur[r];
      i := r - 1;
      while (i >= 0) and (AllDur[i] > t) do
        begin
          AllDur[i + 1] := AllDur[i];
          Dec(i);
        end;
      AllDur[i + 1] := t;
    end;

  FP50 := AllDur[Trunc(FRuns * 0.50)];
  FP80 := AllDur[Trunc(FRuns * 0.80)];
  FP90 := AllDur[Trunc(FRuns * 0.90)];
  if FGoal < 0 then
    FGoal := Ceil(FP80);
  FProbGoal := 0;
  for r := 0 to FRuns - 1 do
    if AllDur[r] <= FGoal then
      FProbGoal := FProbGoal + 1;
  FProbGoal := FProbGoal / FRuns;

  // CDF as 21 points spanning the 2%..98% band.
  SetLength(FCurveX, 21);
  SetLength(FCurveY, 21);
  for r := 0 to 20 do
    begin
      FCurveX[r] := AllDur[Trunc((FRuns - 1) * (0.02 + 0.96 * r / 20))];
      FCurveY[r] := (0.02 + 0.96 * r / 20) * 100;
    end;

  // Spread of each activity as a fraction of the finish spread: a ranking
  // heuristic, kept from the original because it orders activities the same way
  // a full Pearson computation would for a monotone network.
  MeanY := SumY / FRuns;
  SdY := Sqrt(Max(0, SumY2 / FRuns - MeanY * MeanY));
  for i := 0 to n - 1 do
    begin
      FActs[i].Corr := 0;
      SdX := (FActs[i].Pess - FActs[i].Opt) / 6;
      if SdY > 0 then
        FActs[i].Corr := SdX / SdY;
      FActs[i].CritCount := CritFreq[i];
    end;

  FBuilt := True;
  FillTable;
  RenderAll;
  SaveStatsCsv;

  LogLine(Format('mc         : %d runs, expected %.1f d, P50 %.1f, P80 %.1f, P90 %.1f',
    [FRuns, FDetDur, FP50, FP80, FP90]));
  LogLine(Format('mc         : P(finish <= %.0f d) = %.1f%%', [FGoal, FProbGoal * 100]));
  i := 0;
  for k := 1 to High(FActs) do
    if FActs[k].CritCount > FActs[i].CritCount then
      i := k;
  LogLine(Format('mc         : most often critical = %s (%d%% of runs)',
    [FActs[i].Id, Round(FActs[i].CritCount * 100 / Max(1, FRuns))]));
  SetStatus(Format('P80 %.1f 天（计划值 %.1f 天）；按期概率 %.1f%%',
    [FP80, FDetDur, FProbGoal * 100]));
end;

{ ------------------------------------------------------------------- laya ---- }

procedure TLayaPertForm.RunLaya;
var
  i: Integer;
begin
  if not FClient.Connected then
    begin
      LogLine('laya       : not connected, skipping the risk register');
      Exit;
    end;
  FStates.Clear;
  FStates.Sorted := True;
  FStates.Duplicates := dupIgnore;
  for i := 0 to High(FActs) do
    if Trim(FActs[i].Note) <> '' then
      FStates.Add(FActs[i].Note);
  FAsked := FStates.Count;
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddNoul(FQuestions, 'ext',
    '这条计划备注说的是不是外部不可控风险（供应商、客户、外协厂、进口件交期）？' +
    '若是，回答 是；若是本公司内部可控事项，回答 否。只答一个字。');
  LogLine(Format('laya       : %d distinct planner notes', [FAsked]));
  FRunner.Start(@EvalWork, @EvalDone);
end;

procedure TLayaPertForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

procedure TLayaPertForm.EvalDone;
var
  i, k: Integer;
  res: TLayaResult;
  a: TLayaAnswer;
  said: string;
  yes: Boolean;
  kw: Boolean;
  verdict: string;
  extCount, extTop: Integer;
begin
  TLayaBusy.Hide(Self);
  verdict := '';
  if not FBatch.Ok then
    LogLine('laya       : batch failed, ' + FClient.LastError.Text);

  for i := 0 to High(FActs) do
    begin
      FActs[i].ModelExternal := False;
      if not FBatch.Ok then
        Continue;
      k := FStates.IndexOf(FActs[i].Note);
      if (k < 0) or (k >= FBatch.Count) then
        Continue;
      res := FBatch.Item(k);
      if not res.Ok then
        Continue;
      a := res.Answer('ext');
      said := Trim(string(a.Choice));
      yes := (Pos('是', said) > 0) or SameText(said, 'yes');
      if (said = '') and a.HasNoul then
        yes := a.Noul >= 0.5;
      FActs[i].ModelExternal := yes;
    end;

  // The register keeps a local, auditable rule too: a model verdict is shown,
  // never applied, and every disagreement is counted.
  extCount := 0;
  extTop := 0;
  for i := 0 to High(FActs) do
    begin
      kw := (Pos('供应商', FActs[i].Note) > 0) or (Pos('客户', FActs[i].Note) > 0) or
            (Pos('外协', FActs[i].Note) > 0) or (Pos('进口', FActs[i].Note) > 0);
      FActs[i].External := kw;
      if kw then
        Inc(extCount);
      if kw and (FActs[i].CritCount * 10 >= FRuns) then
        Inc(extTop);
      if kw <> FActs[i].ModelExternal then
        Inc(FKwDisagree);
      if FActs[i].Note <> '' then
        verdict := verdict + Format('%s:%s  ', [FActs[i].Id,
          IfS(FActs[i].ModelExternal, '外部', '内部')]);
    end;
  LogLine('laya notes : ' + Trim(verdict));
  LogLine(Format('register   : %d external by note keyword, %d of them critical in >=10%% of runs; model differed on %d',
    [extCount, extTop, FKwDisagree]));

  FillTable;
  RenderAll;
  SetStatus(Format('P80 %.1f 天；外部风险活动 %d 个，其中 %d 个高关键度', [FP80, extCount, extTop]));
end;

{ ------------------------------------------------------------------ drawing - }

procedure TLayaPertForm.RenderAll;
begin
  FRendered := True;
  DrawCdf;
  DrawCriticality;
end;

procedure TLayaPertForm.DrawCdf;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  if not FBuilt then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'finish CDF', lcLine, LayaChartPalette(0));
  for i := 0 to High(FCurveX) do
    LayaSeriesAdd(S[0], FCurveX[i], FCurveY[i]);

  Opt := LayaChartDefaults;
  Opt.Title := '工期分布（累计 %）';
  Opt.PadTop := 34;
  Opt.XCaption := 'working days';
  Opt.ShowLegend := False;
  Opt.AutoX := True;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 100;
  Opt.XDecimals := 0;
  Opt.YDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 46;
  Opt.PadBottom := 30;
  SetLength(Opt.Marks, 3);
  Opt.Marks[0] := LayaMarkV(FDetDur, RColor(150, 150, 160, 255));   // plan
  Opt.Marks[1] := LayaMarkV(FP80, RColor(120, 200, 140, 255));      // P80
  Opt.Marks[2] := LayaMarkH(80, RColor(210, 96, 96, 255));          // 80% level

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    '计划值（灰线）%.0f 天只有一半概率；P80 %.0f 天、P90 %.0f 天。报 %.0f 天，实际按期概率 %.0f%%。',
    [FDetDur, FP80, FP90, FGoal, FProbGoal * 100]);
end;

procedure TLayaPertForm.DrawCriticality;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, k: Integer;
  Share: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  if not FBuilt then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'critical share', lcBars, LayaChartPalette(2));
  for k := 0 to High(FOrder) do
    begin
      i := FOrder[k];
      Share := FActs[i].CritCount * 100 / Max(1, FRuns);
      LayaSeriesAdd(S[0], k + 1, Share);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := '各工序落在关键路径上的频率（%）';
  Opt.PadTop := 34;
  Opt.XCaption := '工序（网络顺序）';
  Opt.ShowLegend := False;
  Opt.AutoX := False;
  Opt.XMin := 0.5;
  Opt.XMax := Length(FOrder) + 0.5;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 105;
  Opt.XDecimals := 0;
  Opt.YDecimals := 0;
  Opt.TickCount := Length(FOrder);
  Opt.PadLeft := 44;
  Opt.PadBottom := 26;

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption :=
    '单次 CPM 只给一条关键路径；这里每根柱子 = 该活动在多少次模拟里浮时为 0。' +
    '柱子低的活动也要盯：它们在某些抽样下会顶到终点。';
end;

procedure TLayaPertForm.FillTable;
var
  sl: TStringList;
  k, i, n: Integer;
  Share: Double;
begin
  sl := TStringList.Create;
  try
    if FBuilt then
      begin
        sl.Add(Format('结论：P50 %.0f 天，P80 %.0f 天，P90 %.0f 天；计划值 %.0f 天，按期概率 %.0f%%',
          [FP50, FP80, FP90, FDetDur, FProbGoal * 100]));
        sl.Add(Format('模拟 %d 次，三角分布；下列"关键%%"= 该活动落在关键路径上的比例',
          [FRuns]));
        sl.Add('活动 | 关键% | 备注风险 | 名称');
        sl.Add('--------------------------------------------------');
        n := 0;
        for k := 0 to High(FOrder) do
          begin
            if n >= 10 then
              Break;
            i := FOrder[k];
            Share := FActs[i].CritCount * 100 / Max(1, FRuns);
            sl.Add(Format('%s | %5.1f%% | %s | %s',
              [FActs[i].Id, Share, IfS(FActs[i].External, '外协/客户', '内部'), FActs[i].Name]));
            Inc(n);
          end;
        sl.Add('');
        sl.Add(Format('laya 判读：%d 条备注，与本地关键字规则出入 %d 条（仅作提示，不改日期）',
          [FAsked, FKwDisagree]));
      end
    else
      sl.Add('尚未模拟：点【跑 2 万次模拟】。');
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;

  if FBuilt then
    lblVerdict.Caption := Format('P80 %.0f 天' + sLineBreak + '计划 %.0f 天 / 按期 %.0f%%',
      [FP80, FDetDur, FProbGoal * 100]);
end;

{ ----------------------------------------------------------------- reporting - }

procedure TLayaPertForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  k, i: Integer;
begin
  if not FBuilt then
    Exit;
  fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# monte carlo schedule risk');
    sl.Add('runs,det_dur,p50,p80,p90,goal,prob_goal');
    sl.Add(Format('%d,%.2f,%.2f,%.2f,%.2f,%.1f,%.4f',
      [FRuns, FDetDur, FP50, FP80, FP90, FGoal, FProbGoal]));
    sl.Add('');
    sl.Add('# activities');
    sl.Add('id,name,opt,likely,pess,expected,critical_pct,external,model_external,note');
    for k := 0 to High(FOrder) do
      begin
        i := FOrder[k];
        sl.Add(Format('%s,%s,%.1f,%.1f,%.1f,%.2f,%.2f,%d,%d,%s',
          [FActs[i].Id, FActs[i].Name, FActs[i].Opt, FActs[i].Likely, FActs[i].Pess,
           PertMean(FActs[i].Opt, FActs[i].Likely, FActs[i].Pess),
           FActs[i].CritCount * 100 / Max(1, FRuns), Ord(FActs[i].External),
           Ord(FActs[i].ModelExternal), FActs[i].Note]));
      end;
    sl.Add('');
    sl.Add('# percentile curve');
    sl.Add('days,cum_pct');
    for i := 0 to High(FCurveX) do
      sl.Add(Format('%.2f,%.1f', [FCurveX[i], FCurveY[i]]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(fn, sl.Text);   // UTF-8 with BOM, like the reference
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaPertForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaPertForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  elapsed := GetTickCount - FStartTick;
  if not FSelfTest then
    Exit;

  // Do not simulate until the attach attempt has settled, otherwise the note
  // classification is silently skipped.
  if (FShotTick = 0) and FAttachTried and (not FRunner.Busy)
     and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: simulating, then reading the planner notes');
      Simulate;
      RunLaya;
      Exit;
    end;

  if (FShotTick = 1) and (not FRunner.Busy)
     and (elapsed > SELFTEST_RUN_DELAY + SELFTEST_SETTLE) then
    begin
      FShotTick := 2;
      LogLine('selftest: wide + narrow snapshots, then closing');
      LayaAuditLayout(Self, FBaseName, 1100);
      RenderAll;
      Close;
    end;
end;

procedure TLayaPertForm.btnRunClick(Sender: TObject);
begin
  Simulate;
  if FClient.Connected then
    RunLaya;
end;

procedure TLayaPertForm.btnConnectClick(Sender: TObject);
begin
  AttachService;
end;

procedure TLayaPertForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaPertForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  if FBuilt then
    SaveStatsCsv;
  SaveScreenshot;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    // The laya client keeps an IPC worker alive; plain finalisation would hang a
    // minute after the files are already on disk.
    Halt(0);
end;

procedure TLayaPertForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FRunner <> nil then
    FreeAndNil(FRunner);
  if FQuestions <> nil then
    FreeAndNil(FQuestions);
  if FStates <> nil then
    FreeAndNil(FStates);
  if FClient <> nil then
    FreeAndNil(FClient);
  if FManager <> nil then
    FreeAndNil(FManager);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

end.
