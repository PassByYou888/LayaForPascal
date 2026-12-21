unit Laya_Survival_Frm;
// ============================================================================
//  _191_Laya_Survival - an oncology readout: Kaplan-Meier, median with its
//  confidence interval, log-rank, and a hazard ratio that is honest about
//  being unstratified.
//
//  Eighty patients, two arms, progression or death as the event, censoring at
//  last follow-up. The survival curve is a product limit estimate, the median
//  comes with a Greenwood confidence interval, and the arm comparison is a
//  log-rank test - the three numbers a tumour board actually argues about.
//
//  The trap this demo is built around: ECOG performance status is a stratifying
//  factor, and it lives in the nurse's free-text note rather than in a coded
//  field. laya reads that note and decides "ECOG 2 or worse"; the window then
//  shows the hazard ratio in each stratum, so the viewer can see how much of the
//  apparent benefit is really a treatment effect and how much is a sicker arm.
//  The unstratified log-rank stays the headline, computed locally, and laya only
//  supplies the strata label - never the p value.
//
//  Files, all next to the exe:
//      _191_Laya_Survival_service.json   endpoint
//      _191_Laya_Survival_data.csv       id|arm|months|event|ecog|note
//      _191_Laya_Survival_run.log        event log
//      _191_Laya_Survival_stats.csv      curves and tests
//      _191_Laya_Survival_screen.png     screenshot on close
//
//  Command line: -selftest  attach, analyse, screenshot, close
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
  TSurvRow = record
    Id: Integer;
    Arm: Integer;         // 1 = A (experimental), 0 = B (control)
    Months: Double;
    Event: Integer;       // 1 = progression or death, 0 = censored
    Ecog: Integer;        // human coding: 2 = impaired, 0/1 = fit
    Note: string;
  end;

  TArmFit = record
    Ready: Boolean;
    N, Events: Integer;
    Median, Lo, Hi: Double;
    S6, S12: Double;
    StepT, StepS, StepSE, StepAtRisk: TDoubleArray;
  end;

  TStratFit = record
    Ready: Boolean;
    Label_: string;
    N, Events: Integer;
    HR, HRLo, HRHi: Double;
    Chi2, P: Double;
  end;

  TLayaSurvForm = class(TForm)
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
    FRows: array of TSurvRow;
    FRendered: Boolean;
    FState, FQuestions: TZ_JsonObject;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FBuilt: Boolean;
    FArm: array [0 .. 1] of TArmFit;
    FHR, FHRLo, FHRHi, FChi2, FPValue: Double;
    FStratHuman: array [0 .. 1] of TStratFit;
    FStratLaya: array [0 .. 1] of TStratFit;
    FLayaEcog: array of Integer;
    FLayaAsked, FLayaAgree, FLayaTP, FLayaFP, FLayaFN: Integer;
    FRemarkIndex: array of Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunStats;
    procedure RunLaya;
    procedure EvalWork;
    procedure EvalDone;
    procedure Analyse;
    function FitArm(Which: Integer): TArmFit;
    function FitStratum(const Label_: string; EcogHi: Boolean;
      out F: TStratFit): Boolean;
    function FitStratumLaya(EcogHi: Boolean; out F: TStratFit): Boolean;
    function SurvivalAt(const StepT, StepS: TDoubleArray; T: Double): Double;
    procedure RenderAll;
    procedure DrawKM;
    procedure DrawForest;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaSurvForm: TLayaSurvForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;

procedure TLayaSurvForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FBuilt := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未运行：连接服务后点【运行生存分析】。';
  lblSecondNote.Caption := '';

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
  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

{ Format: id|arm|months|event|ecog|note  (arm A = experimental, B = control) }
procedure TLayaSurvForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i, p: Integer;
  line: string;
  f: TArray<string>;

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
      mmoData.Lines.Add('缺少数据文件：' + ExtractFileName(fn));
      Exit;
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
        FRows[p].Id := StrToIntDef(Field(0), p + 1);
        FRows[p].Arm := IfThen(UpperCase(Field(1)) = 'A', 1, 0);
        FRows[p].Months := StrToFloatDef(Field(2), 0);
        FRows[p].Event := StrToIntDef(Field(3), 1);
        FRows[p].Ecog := StrToIntDef(Field(4), 0);
        FRows[p].Note := Field(5);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d patients from %s', [Length(FRows),
    ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 例（A 组试验 / B 组对照），事件 = 进展或死亡', [Length(FRows)]));
  for i := 0 to High(FRows) do
    mmoData.Lines.Add(Format('%2d %s %5.1f月 %s ECOG%d',
      [FRows[i].Id, IfThen(FRows[i].Arm = 1, 'A', 'B'), FRows[i].Months,
      IfThen(FRows[i].Event = 1, '事件', '删失'), FRows[i].Ecog]));
end;

procedure TLayaSurvForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaSurvForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaSurvForm.UpdateBusy;
begin
  btnRun.Enabled := FServiceReady and (not FRunner.Busy);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaSurvForm.AttachService;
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

procedure TLayaSurvForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaSurvForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      SetStatus('未连接');
      lblService.Caption :=
        '服务：未连接 —— 请先启动 laya（在 laya 目录运行 laya.cmd 或 python laya.py），再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  FServiceReady := True;
  btnConnect.Enabled := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪，可以运行生存分析');
  UpdateBusy;
end;

procedure TLayaSurvForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

procedure TLayaSurvForm.btnRunClick(Sender: TObject);
begin
  if Length(FRows) = 0 then
    begin
      SetStatus('数据为空：请检查 ' + FBaseName + '_data.csv');
      Exit;
    end;
  RunStats;
  RunLaya;
end;

{ --------------------------------------------------------------- statistics - }

function TLayaSurvForm.SurvivalAt(const StepT, StepS: TDoubleArray; T: Double): Double;
var
  i: Integer;
begin
  Result := 1;
  for i := 0 to High(StepT) do
    if StepT[i] <= T then
      Result := StepS[i]
    else
      Break;
end;

function TLayaSurvForm.FitArm(Which: Integer): TArmFit;
var
  T: TDoubleArray;
  E: TBoolArray;
  i, n: Integer;
begin
  Result.Ready := False;
  SetLength(T, 0);
  SetLength(E, 0);
  for i := 0 to High(FRows) do
    if FRows[i].Arm = Which then
      begin
        n := Length(T);
        SetLength(T, n + 1);
        SetLength(E, n + 1);
        T[n] := FRows[i].Months;
        E[n] := FRows[i].Event = 1;
      end;
  Result.N := Length(T);
  Result.Events := 0;
  for i := 0 to High(E) do
    if E[i] then
      Inc(Result.Events);
  if Result.N < 3 then
    Exit;

  if not StatKM(T, E, Result.StepT, Result.StepS, Result.StepSE, Result.StepAtRisk) then
    Exit;
  StatKMMedian(Result.StepT, Result.StepS, Result.StepSE, Result.Median, Result.Lo, Result.Hi);
  Result.S6 := SurvivalAt(Result.StepT, Result.StepS, 6);
  Result.S12 := SurvivalAt(Result.StepT, Result.StepS, 12);
  Result.Ready := True;
end;

function TLayaSurvForm.FitStratum(const Label_: string; EcogHi: Boolean;
  out F: TStratFit): Boolean;
var
  T: TDoubleArray;
  E: TBoolArray;
  G: TIntArray;
  i, n: Integer;
  Keep: Boolean;
begin
  Result := False;
  F.Ready := False;
  F.Label_ := Label_;
  SetLength(T, 0);
  SetLength(E, 0);
  SetLength(G, 0);
  for i := 0 to High(FRows) do
    begin
      Keep := (FRows[i].Ecog >= 2) = EcogHi;
      if not Keep then
        Continue;
      n := Length(T);
      SetLength(T, n + 1);
      SetLength(E, n + 1);
      SetLength(G, n + 1);
      T[n] := FRows[i].Months;
      E[n] := FRows[i].Event = 1;
      G[n] := FRows[i].Arm;
    end;
  F.N := Length(T);
  F.Events := 0;
  for i := 0 to High(E) do
    if E[i] then
      Inc(F.Events);
  if (F.N < 6) or (F.Events < 3) then
    Exit;
  if not StatLogRank(T, E, G, F.Chi2, F.P, F.HR, F.HRLo, F.HRHi) then
    Exit;
  F.Ready := True;
  Result := True;
end;

{ Same test, but the stratum labels come from laya's reading of the notes
  instead of the human coding. Used only as a sensitivity analysis. }
function TLayaSurvForm.FitStratumLaya(EcogHi: Boolean; out F: TStratFit): Boolean;
var
  T: TDoubleArray;
  E: TBoolArray;
  G: TIntArray;
  i, n: Integer;
begin
  Result := False;
  F.Ready := False;
  if EcogHi then
    F.Label_ := 'laya ECOG 2'
  else
    F.Label_ := 'laya ECOG 0-1';
  SetLength(T, 0);
  SetLength(E, 0);
  SetLength(G, 0);
  for i := 0 to High(FRows) do
    begin
      if (i > High(FLayaEcog)) or ((FLayaEcog[i] >= 2) <> EcogHi) then
        Continue;
      n := Length(T);
      SetLength(T, n + 1);
      SetLength(E, n + 1);
      SetLength(G, n + 1);
      T[n] := FRows[i].Months;
      E[n] := FRows[i].Event = 1;
      G[n] := FRows[i].Arm;
    end;
  F.N := Length(T);
  F.Events := 0;
  for i := 0 to High(E) do
    if E[i] then
      Inc(F.Events);
  if (F.N < 6) or (F.Events < 3) then
    Exit;
  if not StatLogRank(T, E, G, F.Chi2, F.P, F.HR, F.HRLo, F.HRHi) then
    Exit;
  F.Ready := True;
  Result := True;
end;

procedure TLayaSurvForm.Analyse;
var
  T: TDoubleArray;
  E: TBoolArray;
  G: TIntArray;
  i, n: Integer;
begin
  if Length(FRows) < 10 then
    Exit;

  FArm[0] := FitArm(0);
  FArm[1] := FitArm(1);

  SetLength(T, Length(FRows));
  SetLength(E, Length(FRows));
  SetLength(G, Length(FRows));
  for i := 0 to High(FRows) do
    begin
      T[i] := FRows[i].Months;
      E[i] := FRows[i].Event = 1;
      G[i] := FRows[i].Arm;
    end;
  n := Length(T);
  if n > 0 then
    StatLogRank(T, E, G, FChi2, FPValue, FHR, FHRLo, FHRHi);

  FitStratum('ECOG 0-1', False, FStratHuman[0]);
  FitStratum('ECOG 2', True, FStratHuman[1]);

  FBuilt := FArm[0].Ready or FArm[1].Ready;
end;

procedure TLayaSurvForm.RunStats;
begin
  try
    Analyse;
  except
    on E: Exception do
      begin
        LogLine('stats error: ' + E.ClassName + ': ' + E.Message);
        SetStatus('统计失败：' + E.Message);
        Exit;
      end;
  end;
  if not FBuilt then
    begin
      SetStatus('统计失败：数据不足');
      Exit;
    end;
  RenderAll;
  SetStatus(Format('统计完成：中位生存 A %.1f / B %.1f 月，HR %.2f [%.2f, %.2f]，log-rank p=%.4f',
    [FArm[1].Median, FArm[0].Median, FHR, FHRLo, FHRHi, FPValue]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;
end;

procedure TLayaSurvForm.RunLaya;
var
  i, p: Integer;
  uniq: TStringList;
begin
  if (not FServiceReady) or FRunner.Busy then
    Exit;

  uniq := TStringList.Create;
  try
    uniq.CaseSensitive := False;
    SetLength(FRemarkIndex, Length(FRows));
    for i := 0 to High(FRows) do
      begin
        p := uniq.IndexOf(FRows[i].Note);
        if p < 0 then
          p := uniq.Add(FRows[i].Note);
        FRemarkIndex[i] := p;
      end;

    FQuestions := TZ_JsonObject.Create;
    LayaAddNoul(FQuestions, 'ecog2',
      'Does `record` (a nurse note written at first visit) describe an ECOG performance status of 2 or worse, i.e. the patient is up and about more than half of the day but needs help with self care?');
    FStates := TStringList.Create;
    for i := 0 to uniq.Count - 1 do
      FStates.Add(uniq[i]);
    LogLine(Format('laya       : %d patients, %d distinct notes to ask',
      [Length(FRows), uniq.Count]));
  finally
    uniq.Free;
  end;

  TLayaBusy.Show(Self, '正在计算…', '正在从护理记录判读 ECOG 分层（生存曲线已先行给出）');
  FRunner.Start(EvalWork, EvalDone);
  UpdateBusy;
end;

procedure TLayaSurvForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

procedure TLayaSurvForm.EvalDone;
var
  i, idx: Integer;
  a: TLayaAnswer;
  res: TLayaResult;
  uniq: array of Integer;
  HumanHi, LayaHi: Boolean;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  SetLength(FLayaEcog, Length(FRows));
  for i := 0 to High(FRows) do
    FLayaEcog[i] := FRows[i].Ecog;
  FLayaAsked := 0;
  FLayaAgree := 0;
  FLayaTP := 0;
  FLayaFP := 0;
  FLayaFN := 0;

  try
    LogLine(Format('batch: ok=%s count=%d in %d ms', [BoolToStr(FBatch.Ok, True),
      FBatch.Count, FRunner.LastElapsedMS]));
    if FBatch.Ok then
      begin
        SetLength(uniq, FBatch.Count);
        for i := 0 to High(uniq) do
          uniq[i] := -1;
        for i := 0 to FBatch.Count - 1 do
          begin
            res := FBatch.Item(i);
            if not res.Ok then
              Continue;
            a := res.Answer('ecog2');
            if not a.HasNoul then
              Continue;
            uniq[i] := IfThen(a.Noul >= 0.5, 2, 1);
          end;
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniq)) and (uniq[idx] >= 0) then
              begin
                FLayaEcog[i] := uniq[idx];
                Inc(FLayaAsked);
                if IfThen(FLayaEcog[i] >= 2, 1, 0) = IfThen(FRows[i].Ecog >= 2, 1, 0) then
                  Inc(FLayaAgree);
                HumanHi := FRows[i].Ecog >= 2;
                LayaHi := FLayaEcog[i] >= 2;
                if LayaHi and HumanHi then
                  Inc(FLayaTP);
                if LayaHi and (not HumanHi) then
                  Inc(FLayaFP);
                if (not LayaHi) and HumanHi then
                  Inc(FLayaFN);
              end;
          end;
      end;

    if FLayaAsked > 0 then
      LogLine(Format('laya vs human ECOG: %d/%d agree (hit %d, false-alarm %d, miss %d)',
        [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));

    // Stratum test using laya's reading, as a sensitivity analysis.
    if FLayaAsked > 0 then
      begin
        FitStratumLaya(False, FStratLaya[0]);
        FitStratumLaya(True, FStratLaya[1]);
      end;

    FillTable;
    if FLayaAsked > 0 then
      SetStatus(Format('完成：HR %.2f，p=%.4f；laya 与人工 ECOG 分层一致 %d/%d',
        [FHR, FPValue, FLayaAgree, FLayaAsked]))
    else
      SetStatus(Format('统计完成：HR %.2f，p=%.4f', [FHR, FPValue]));

    if FSelfTest then
      begin
        FRunDoneTick := GetTickCount;
        FShotTick := 2;
      end;
  except
    on E: Exception do
      LogLine('eval error: ' + E.Message);
  end;
  UpdateBusy;
end;

{ ------------------------------------------------------------------ drawing - }

procedure TLayaSurvForm.RenderAll;
begin
  FRendered := True;
  DrawKM;
  DrawForest;
end;

procedure TLayaSurvForm.DrawKM;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  k: Integer;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'A experimental', lcStep, LayaChartPalette(0));
  if FArm[1].Ready then
    for k := 0 to High(FArm[1].StepT) do
      LayaSeriesAdd(S[0], FArm[1].StepT[k], FArm[1].StepS[k]);
  LayaSeriesStart(S[1], 'B control', lcStep, LayaChartPalette(1));
  if FArm[0].Ready then
    for k := 0 to High(FArm[0].StepT) do
      LayaSeriesAdd(S[1], FArm[0].StepT[k], FArm[0].StepS[k]);

  Opt := LayaChartDefaults;
  Opt.Title := 'Kaplan-Meier, progression or death';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 24;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 1;
  Opt.XDecimals := 0;
  Opt.YDecimals := 1;
  Opt.TickCount := 6;
  Opt.PadLeft := 44;
  Opt.PadBottom := 24;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkH(0.5, RColor(150, 160, 172, 255));

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    'A 组 n=%d（%d 事件）中位 %.1f 月，12 月生存 %.0f%%；B 组 n=%d（%d 事件）中位 %.1f 月，'
    + '12 月生存 %.0f%%。阶梯线的每一跳都是一次事件，水平段是删失后的等待。',
    [FArm[1].N, FArm[1].Events, FArm[1].Median, FArm[1].S12 * 100,
    FArm[0].N, FArm[0].Events, FArm[0].Median, FArm[0].S12 * 100]);
end;

procedure TLayaSurvForm.DrawForest;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'HR (95% CI)', lcRange, LayaChartPalette(3));
  LayaSeriesStart(S[1], 'estimate', lcPoints, RColor(232, 176, 96, 255));
  LayaSeriesAddRange(S[0], 1, FHRLo, FHRHi);
  LayaSeriesAdd(S[1], 1, FHR);
  if FStratHuman[0].Ready then
    begin
      LayaSeriesAddRange(S[0], 2, FStratHuman[0].HRLo, FStratHuman[0].HRHi);
      LayaSeriesAdd(S[1], 2, FStratHuman[0].HR);
    end;
  if FStratHuman[1].Ready then
    begin
      LayaSeriesAddRange(S[0], 3, FStratHuman[1].HRLo, FStratHuman[1].HRHi);
      LayaSeriesAdd(S[1], 3, FStratHuman[1].HR);
    end;
  if FStratLaya[0].Ready then
    begin
      LayaSeriesAddRange(S[0], 4, FStratLaya[0].HRLo, FStratLaya[0].HRHi);
      LayaSeriesAdd(S[1], 4, FStratLaya[0].HR);
    end;
  if FStratLaya[1].Ready then
    begin
      LayaSeriesAddRange(S[0], 5, FStratLaya[1].HRLo, FStratLaya[1].HRHi);
      LayaSeriesAdd(S[1], 5, FStratLaya[1].HR);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := 'Hazard ratio by stratum (A vs B)';
  Opt.AutoX := False;
  Opt.XMin := 0.5;
  Opt.XMax := 5.5;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := 3;
  Opt.XDecimals := 0;
  Opt.YDecimals := 1;
  Opt.TickCount := 4;
  Opt.PadLeft := 44;
  Opt.PadBottom := 24;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkV(1.0, RColor(150, 160, 172, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption :=
    '1=全体 2/3=ECOG0-1 与 ECOG2（人工） 4/5=按 laya 判读；纵轴 HR，区间跨 1.0 即不显著。';
end;

{ ------------------------------------------------------------------- tables - }

procedure TLayaSurvForm.FillTable;
var
  sl: TStringList;

  function MedStr(const F: TArmFit): string;
  begin
    if F.Median > 0 then
      Result := Format('%.1f (%.1f-%.1f)', [F.Median, F.Lo, F.Hi])
    else
      Result := '未达到';
  end;

  function StratStr(const F: TStratFit): string;
  begin
    if not F.Ready then
      Exit('样本不足');
    Result := Format('n=%d 事件%d  HR %.2f (%.2f-%.2f)  p=%.4f',
      [F.N, F.Events, F.HR, F.HRLo, F.HRHi, F.P]);
  end;

begin
  sl := TStringList.Create;
  try
    sl.Add('肿瘤生存分析 -- 无进展生存（PFS），事件 = 进展或死亡');
    sl.Add('');
    sl.Add('一、各组（Kaplan-Meier + Greenwood）');
    sl.Add('  组别   n   事件   中位生存 (95%CI)        6 月生存   12 月生存');
    sl.Add(Format('  A      %2d   %2d    %-22s  %5.1f%%     %5.1f%%',
      [FArm[1].N, FArm[1].Events, MedStr(FArm[1]), FArm[1].S6 * 100, FArm[1].S12 * 100]));
    sl.Add(Format('  B      %2d   %2d    %-22s  %5.1f%%     %5.1f%%',
      [FArm[0].N, FArm[0].Events, MedStr(FArm[0]), FArm[0].S6 * 100, FArm[0].S12 * 100]));
    sl.Add('');
    sl.Add('二、组间比较（未分层，这是头条数字）');
    sl.Add(Format('  log-rank χ² = %.3f，p = %.4f', [FChi2, FPValue]));
    sl.Add(Format('  Cox HR (A vs B) = %.2f，95%%CI %.2f - %.2f', [FHR, FHRLo, FHRHi]));
    if (FHRLo <= 1) and (FHRHi >= 1) then
      sl.Add('  区间跨过 1：在 0.05 水准上不显著，不能说 A 优于 B。')
    else if FHR < 1 then
      sl.Add('  区间整体小于 1：A 组进展风险显著更低。')
    else
      sl.Add('  区间整体大于 1：A 组风险反而更高。');
    sl.Add('');
    sl.Add('三、按 ECOG 分层（分层因素是护士记录里的自由文本，见第四节）');
    sl.Add('  ECOG 0-1：' + StratStr(FStratHuman[0]));
    sl.Add('  ECOG 2  ：' + StratStr(FStratHuman[1]));
    if FStratHuman[1].Ready and FStratHuman[0].Ready then
      if FStratHuman[1].HR > FStratHuman[0].HR * 1.5 then
        sl.Add('  体能差的一组里 HR 明显更大：全体 HR 被体能分布摊薄了，'
          + '解释疗效必须带着分层看。');
    sl.Add('');
    sl.Add('四、laya 读护理记录判读 ECOG');
    if FLayaAsked > 0 then
      begin
        sl.Add(Format('  与人工编码一致 %d/%d（命中 %d、误报 %d、漏报 %d）。',
          [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));
        sl.Add('  用 laya 的分层重算（敏感性分析，仅供参考）：');
        sl.Add('    ECOG 0-1：' + StratStr(FStratLaya[0]));
        sl.Add('    ECOG 2  ：' + StratStr(FStratLaya[1]));
        sl.Add('  头条 HR 与 log-rank 永远来自本地计算与人工分层，模型不参与。');
      end
    else
      sl.Add('  未运行（服务未连接）。');
    sl.Add('');
    sl.Add('五、读这张表要注意什么');
    sl.Add('  1) 中位生存未达到时写成“未达到”，不是 0，也不能当无穷大；');
    sl.Add('  2) 曲线尾部样本少，12 月之后的跳跃不可靠，别对尾巴做文章；');
    sl.Add('  3) 未分层与分层结论不一致时，先怀疑入组不均，再怀疑药。');
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

procedure TLayaSurvForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# arms');
    sl.Add('arm,n,events,median,lo,hi,s6,s12');
    sl.Add(Format('A,%d,%d,%.2f,%.2f,%.2f,%.4f,%.4f', [FArm[1].N, FArm[1].Events,
      FArm[1].Median, FArm[1].Lo, FArm[1].Hi, FArm[1].S6, FArm[1].S12]));
    sl.Add(Format('B,%d,%d,%.2f,%.2f,%.2f,%.4f,%.4f', [FArm[0].N, FArm[0].Events,
      FArm[0].Median, FArm[0].Lo, FArm[0].Hi, FArm[0].S6, FArm[0].S12]));
    sl.Add('');
    sl.Add('# log-rank');
    sl.Add('chi2,p,hr,hr_lo,hr_hi');
    sl.Add(Format('%.4f,%.5f,%.4f,%.4f,%.4f', [FChi2, FPValue, FHR, FHRLo, FHRHi]));
    sl.Add('');
    sl.Add('# strata (human ECOG)');
    sl.Add('stratum,n,events,hr,hr_lo,hr_hi,p');
    sl.Add(Format('ecog01,%d,%d,%.4f,%.4f,%.4f,%.5f', [FStratHuman[0].N,
      FStratHuman[0].Events, FStratHuman[0].HR, FStratHuman[0].HRLo,
      FStratHuman[0].HRHi, FStratHuman[0].P]));
    sl.Add(Format('ecog2,%d,%d,%.4f,%.4f,%.4f,%.5f', [FStratHuman[1].N,
      FStratHuman[1].Events, FStratHuman[1].HR, FStratHuman[1].HRLo,
      FStratHuman[1].HRHi, FStratHuman[1].P]));
    sl.Add('');
    sl.Add('# curve A');
    sl.Add('t,s,se,at_risk');
    if FArm[1].Ready then
      for i := 0 to High(FArm[1].StepT) do
        sl.Add(Format('%.1f,%.4f,%.4f,%.0f', [FArm[1].StepT[i], FArm[1].StepS[i],
          FArm[1].StepSE[i], FArm[1].StepAtRisk[i]]));
    sl.Add('');
    sl.Add('# curve B');
    sl.Add('t,s,se,at_risk');
    if FArm[0].Ready then
      for i := 0 to High(FArm[0].StepT) do
        sl.Add(Format('%.1f,%.4f,%.4f,%.0f', [FArm[0].StepT[i], FArm[0].StepS[i],
          FArm[0].StepSE[i], FArm[0].StepAtRisk[i]]));
    sl.SaveToFile(fn);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaSurvForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaSurvForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  FRunner.Tick;
  elapsed := GetTickCount - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: running survival analysis');
      RunStats;
      RunLaya;
      Exit;
    end;

  if (not FServiceReady) and FAttachTried and (not FRunner.Busy) and (FShotTick = 0)
    and (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotTick := 3;
      LogLine('selftest: service not running, closing');
      Close;
      Exit;
    end;

  if (FShotTick = 2) and (GetTickCount - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: closing');
      Close;
      Exit;
    end;
end;

procedure TLayaSurvForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaSurvForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  FLog.Section('shutdown');
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  if FBuilt then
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

procedure TLayaSurvForm.FormDestroy(Sender: TObject);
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
