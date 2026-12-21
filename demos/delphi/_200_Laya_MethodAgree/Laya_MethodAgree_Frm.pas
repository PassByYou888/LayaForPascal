unit Laya_MethodAgree_Frm;
// ============================================================================
//  _200_Laya_MethodAgree - is the new analyser allowed to replace the old one?
//
//  A lab does not accept a method because the correlation is 0.99. It accepts a
//  method when it can say, with numbers, where the two disagree and whether the
//  disagreement matters clinically. So the same 40 split samples are read two
//  ways, and the window switches between them:
//
//      numeric  - Bland-Altman: bias, 95% limits of agreement, the share of
//                 pairs inside them, plus regression slope / intercept and
//                 their confidence intervals. This answers "how far apart".
//      graded   - both methods mapped to the grades the clinic reports
//                 (<4.0 / 4.0-5.6 / 5.6-7.0 / 7.0-10.0 / >10.0 mmol/L), then a
//                 5x5 migration matrix, exact / adjacent agreement and linear
//                 plus quadratic weighted kappa with a bootstrap CI. This
//                 answers "would the report have said something different".
//
//  laya is asked one thing only: read the five run notes and say whether a note
//  points at a reagent lot change or a different operating condition, i.e.
//  whether an outlier has a plausible cause other than the method itself.
//
//  Files next to the exe:
//      _200_Laya_MethodAgree_service.json
//      _200_Laya_MethodAgree_data.csv     id|ref|test|note
//      _200_Laya_MethodAgree_run.log
//      _200_Laya_MethodAgree_stats.csv
//      _200_Laya_MethodAgree_screen.png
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
  TAgreeRow = record
    Idx: Integer;
    Ref, Test: Double;
    Note: string;
  end;

  TLayaAgreeForm = class(TForm)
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
    lblModeCaption: TLabel;
    btnNumeric: TButton;
    btnGrade: TButton;
    lblStat: TLabel;
    lblDataCaption: TLabel;
    mmoNotes: TMemo;
    lblVerdict: TLabel;
    btnRun: TButton;
    btnConnect: TButton;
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
    procedure btnNumericClick(Sender: TObject);
    procedure btnGradeClick(Sender: TObject);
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
    FAttachPending: Boolean;
    FStartTick: Cardinal;
    FRunDoneTick: Cardinal;
    FRunner: TLayaRunner;
    FRendered: Boolean;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FQuestions: TZ_JsonObject;
    FRows: array of TAgreeRow;
    FNoteIdx: array of Integer;
    FUniqIdx: array of Integer;
    FMode: Integer;
    FN: Integer;
    FBias, FSdDiff, FLoLo, FLoHi, FPctIn: Double;
    FBiasLo, FBiasHi: Double;
    FSlope, FIntercept, FR2, FSlopeLo, FSlopeHi: Double;
    FGradeRef, FGradeTest: TIntArray;
    FMat: array [0 .. 4, 0 .. 4] of Integer;
    FExact, FAdjacent: Double;
    FKwLin, FKwQuad, FKwLo, FKwHi: Double;
    FBootN: Integer;
    FLayaAsked, FLayaYes: Integer;
    FVerdictLaya, FVerdictLocal: string;
    FP: array [0 .. 3] of Double;
    FAnalyzed, FLayaDone, FClosing: Boolean;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure FillNotes;
    function StateText: string;
    procedure ShowVerdict;
    function LocalVerdict: string;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure ShowBusy(const Head, Detail: string);
    procedure StartAnalyze;
    procedure AnalyzeWork;
    procedure AnalyzeDone;
    procedure AskNotes;
    procedure EvalWork;
    procedure EvalDone;
    procedure StepStat;
    procedure RenderAll;
    procedure DrawBlandAltman;
    procedure DrawScatter;
    procedure DrawMatrix;
    procedure DrawMigration;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaAgreeForm: TLayaAgreeForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1800;
  BOOT_REPS = 500;
  CUT1 = 4.0;
  CUT2 = 5.6;
  CUT3 = 7.0;
  CUT4 = 10.0;

function GradeOf(V: Double): Integer;
begin
  if V < CUT1 then
    Result := 1
  else if V < CUT2 then
    Result := 2
  else if V < CUT3 then
    Result := 3
  else if V < CUT4 then
    Result := 4
  else
    Result := 5;
end;

function GradeName(G: Integer): string;
begin
  case G of
    1: Result := '1 <4.0';
    2: Result := '2 4-5.6';
    3: Result := '3 5.6-7';
    4: Result := '4 7-10';
  else
    Result := '5 >10';
  end;
end;

{ Delphi's Format has no %+ flag, so signs are handled here and the format
  string stays plain. }
function Signed(V: Double; Dec: Integer): string;
begin
  if V >= 0 then
    Result := '+' + Format('%.*f', [Dec, V])
  else
    Result := Format('%.*f', [Dec, V]);
end;

{ Weighted kappa from a 5x5 confusion matrix stored row major.
  Power 1 -> linear weights, Power 2 -> quadratic weights. }
function WeightedKappa(const M: array of Integer; K, Power: Integer): Double;
var
  i, j, n: Integer;
  W, Num, Den: Double;
  RowS, ColS: array [0 .. 4] of Integer;
begin
  n := 0;
  for i := 0 to K - 1 do
    begin
      RowS[i] := 0;
      ColS[i] := 0;
    end;
  for i := 0 to K - 1 do
    for j := 0 to K - 1 do
      begin
        n := n + M[i * K + j];
        RowS[i] := RowS[i] + M[i * K + j];
        ColS[j] := ColS[j] + M[i * K + j];
      end;
  if n = 0 then
    Exit(1);
  Num := 0;
  Den := 0;
  for i := 0 to K - 1 do
    for j := 0 to K - 1 do
      begin
        if Power = 1 then
          W := 1 - Abs(i - j) / (K - 1)
        else
          W := 1 - Sqr(i - j) / Sqr(K - 1);
        Num := Num + W * M[i * K + j];
        Den := Den + W * RowS[i] * ColS[j] / n;
      end;
  if Den = 0 then
    Exit(1);
  Result := (Num - Den) / (n - Den);
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaAgreeForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FStartTick := GetTickCount;
  FRendered := False;
  FAnalyzed := False;
  FLayaDone := False;
  FClosing := False;
  FMode := 0;
  FBootN := 0;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  LoadRows;
  FLog.Write_(Format('data       : %d 对样本 from %s_data.csv', [Length(FRows), FBaseName]));
  FillNotes;
  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 40;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  StepStat;
  RenderAll;
end;

procedure TLayaAgreeForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then
    Exit;
  FClosing := True;
  try
    if FRendered then
      SaveScreenshot;
    SaveStatsCsv;
    if (FClient <> nil) and FClient.Connected then
      FClient.Disconnect;
  except
    on E: Exception do
      LogLine('close error: ' + E.ClassName + ': ' + E.Message);
  end;
  if FSelfTest then
    begin
      Application.Terminate;
      PostQuitMessage(0);
    end;
end;

procedure TLayaAgreeForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FRunner <> nil then
    FreeAndNil(FRunner);
  if FClient <> nil then
    FreeAndNil(FClient);
  if FManager <> nil then
    FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then
    FreeAndNil(FQuestions);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

procedure TLayaAgreeForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaAgreeForm.LogLine(const S: string);
begin
  if FLog <> nil then
    FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaAgreeForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

{ ------------------------------------------------------------------ data --- }

procedure TLayaAgreeForm.LoadRows;
var
  fname: string;
  sl: TStringList;
  i, n, k: Integer;
  p: TArray<string>;
  line: string;
begin
  SetLength(FRows, 0);
  SetLength(FNoteIdx, 0);
  fname := ChangeFileExt(Application.ExeName, '') + '_data.csv';
  if not FileExists(fname) then
    Exit;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fname, TEncoding.UTF8);
    n := 0;
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        p := line.Split(['|']);
        if Length(p) < 3 then
          Continue;
        SetLength(FRows, n + 1);
        FRows[n].Idx := n + 1;
        FRows[n].Ref := StrToFloatDef(Trim(p[1]), 0);
        FRows[n].Test := StrToFloatDef(Trim(p[2]), 0);
        if Length(p) >= 4 then
          FRows[n].Note := Trim(p[3])
        else
          FRows[n].Note := '';
        if FRows[n].Note <> '' then
          begin
            k := Length(FNoteIdx);
            SetLength(FNoteIdx, k + 1);
            FNoteIdx[k] := n;
          end;
        Inc(n);
      end;
  finally
    sl.Free;
  end;
end;

function YesNo(const B: Boolean): string;
begin
  if B then
    Result := 'yes'
  else
    Result := 'no';
end;

function TLayaAgreeForm.StateText: string;
begin
  Result := Format(
    'Method comparison, %d paired samples, mmol/L. ' +
    'Bias (candidate minus reference) %.3f, 95%% CI %.3f to %.3f. ' +
    'Limits of agreement %.2f to %.2f, %.1f%% of pairs inside. ' +
    'Regression candidate = %.3f + %.3f x reference, slope 95%% CI %.3f to %.3f, R2 %.3f. ' +
    'Graded agreement exact %.1f%%, adjacent %.1f%%, linear weighted kappa %.3f, ' +
    'quadratic weighted kappa %.3f, 95%% CI %.3f to %.3f. ' +
    'Acceptance rule: the bias CI must include zero, the slope CI must include one, ' +
    'and the quadratic kappa must reach 0.90. ' +
    'Checklist: bias CI includes zero -> %s. Slope CI includes one -> %s. ' +
    'Quadratic kappa >= 0.90 -> %s. If any answer is no the method cannot replace the old one.',
    [FN, FBias, FBiasLo, FBiasHi, FLoLo, FLoHi, FPctIn,
     FIntercept, FSlope, FSlopeLo, FSlopeHi, FR2,
     FExact, FAdjacent, FKwLin, FKwQuad, FKwLo, FKwHi,
     YesNo((FBiasLo <= 0) and (FBiasHi >= 0)),
     YesNo((FSlopeLo <= 1) and (FSlopeHi >= 1)),
     YesNo(FKwQuad >= 0.90)]);
end;

procedure TLayaAgreeForm.FillNotes;
begin
  mmoNotes.Lines.Clear;
  if FAnalyzed then
    mmoNotes.Lines.Add(StateText)
  else
    mmoNotes.Lines.Add('（等待计算）');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaAgreeForm.AttachService;
begin
  lblService.Caption := '服务：正在连接 ' + FConfig.Endpoint + ' …';
  FreeAndNil(FClient);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  if not FAttachTried then
    begin
      FAttachTried := True;
      FreeAndNil(FManager);
      FManager := TLayaServiceManager.Create(FConfig);
    end;
end;

procedure TLayaAgreeForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := '';
  ok := False;
  try
    if FClient.Connect then
      ok := True
    else if FManager <> nil then
      ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FAttachOk := ok;
  FAttachMsg := msg;
  FAttachTick := GetTickCount;
end;

procedure TLayaAgreeForm.AttachDone;
begin
  FAttachPending := False;
  FServiceReady := FAttachOk;
  if FServiceReady then
    begin
      LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, string(FAttachMsg)]));
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
      if FSelfTest then
        StartAnalyze;
    end
  else
    begin
      LogLine('attach failed: ' + string(FAttachMsg));
      lblService.Caption := '服务：连接失败（' + string(FAttachMsg) + '）';
      if FSelfTest then
        FRunDoneTick := GetTickCount;
    end;
  UpdateBusy;
end;

procedure TLayaAgreeForm.ShowBusy(const Head, Detail: string);
begin
  TLayaBusy.Show(Self, Head, Detail);
end;

procedure TLayaAgreeForm.btnConnectClick(Sender: TObject);
begin
  if FRunner.Busy then
    Exit;
  AttachService;
  FAttachPending := True;
  ShowBusy('正在连接…', 'laya 服务启动中，界面先锁住');
  FRunner.Start(AttachWork, AttachDone);
end;

{ --------------------------------------------------------------- analyse --- }

procedure TLayaAgreeForm.StartAnalyze;
begin
  if FRunner.Busy then
    Exit;
  ShowBusy('正在计算…', 'Bland-Altman 一致性限、回归、分级迁移矩阵与 500 次 bootstrap');
  FRunner.Start(AnalyzeWork, AnalyzeDone);
end;

procedure TLayaAgreeForm.AnalyzeWork;
var
  i, j, kk, df, K, nM, ri: Integer;
  sum, m, v: Double;
  DV, Y, Re, Beta, Cov: TDoubleArray;
  Design: TDoubleMatrix;
  MSE: Double;
  ok: Boolean;
  Mat: array [0 .. 24] of Integer;
  TT: Double;
begin
  K := 5;
  nM := Length(FRows);
  FN := nM;
  if nM < 6 then
    Exit;

  SetLength(DV, nM);
  SetLength(Y, nM);
  SetLength(FGradeRef, nM);
  SetLength(FGradeTest, nM);
  for i := 0 to nM - 1 do
    begin
      DV[i] := FRows[i].Test - FRows[i].Ref;
      Y[i] := FRows[i].Test;
      FGradeRef[i] := GradeOf(FRows[i].Ref);
      FGradeTest[i] := GradeOf(FRows[i].Test);
    end;

  FBias := StatMean(DV);
  FSdDiff := StatSD(DV);
  FLoHi := FBias + 1.96 * FSdDiff;
  FLoLo := FBias - 1.96 * FSdDiff;
  sum := 0;
  for i := 0 to nM - 1 do
    if (DV[i] >= FLoLo) and (DV[i] <= FLoHi) then
      sum := sum + 1;
  FPctIn := 100 * sum / nM;
  df := nM - 1;
  m := StatTInv(0.975, df) * FSdDiff / Sqrt(nM);
  FBiasLo := FBias - m;
  FBiasHi := FBias + m;

  { OLS: test = a + b * ref }
  SetLength(Design, nM);
  for i := 0 to nM - 1 do
    begin
      SetLength(Design[i], 2);
      Design[i][0] := 1;
      Design[i][1] := FRows[i].Ref;
    end;
  Beta := nil;
  ok := StatOLS(Y, Design, Beta, df, MSE);
  if ok then
    begin
      FIntercept := Beta[0];
      FSlope := Beta[1];
      if StatOLSCovDiag(Design, MSE, Cov) then
        begin
          m := StatTInv(0.975, df) * Sqrt(Cov[1]);
          FSlopeLo := FSlope - m;
          FSlopeHi := FSlope + m;
        end
      else
        begin
          FSlopeLo := FSlope;
          FSlopeHi := FSlope;
        end;
      SetLength(Re, nM);
      for i := 0 to nM - 1 do
        Re[i] := FRows[i].Ref;
      FR2 := Sqr(StatPearson(Re, Y));
    end;

  { 5x5 migration matrix }
  for i := 0 to K * K - 1 do
    Mat[i] := 0;
  for i := 0 to K - 1 do
    for j := 0 to K - 1 do
      FMat[i, j] := 0;
  for i := 0 to nM - 1 do
    begin
      j := FGradeRef[i] - 1;
      kk := FGradeTest[i] - 1;
      if (j >= 0) and (j < K) and (kk >= 0) and (kk < K) then
        begin
          Inc(FMat[j, kk]);
          Inc(Mat[j * K + kk]);
        end;
    end;
  sum := 0;
  m := 0;
  for i := 0 to nM - 1 do
    begin
      if FGradeRef[i] = FGradeTest[i] then
        sum := sum + 1;
      if Abs(FGradeRef[i] - FGradeTest[i]) <= 1 then
        m := m + 1;
    end;
  FExact := 100 * sum / nM;
  FAdjacent := 100 * m / nM;
  FKwLin := WeightedKappa(Mat, K, 1);
  FKwQuad := WeightedKappa(Mat, K, 2);

  { bootstrap the quadratic weighted kappa }
  RandSeed := 20241208;
  SetLength(Re, BOOT_REPS);
  for kk := 0 to BOOT_REPS - 1 do
    begin
      for i := 0 to K * K - 1 do
        Mat[i] := 0;
      for i := 0 to nM - 1 do
        begin
          ri := Random(nM);
          Inc(Mat[(FGradeRef[ri] - 1) * K + (FGradeTest[ri] - 1)]);
        end;
      Re[kk] := WeightedKappa(Mat, K, 2);
    end;
  for i := 0 to BOOT_REPS - 2 do
    for j := i + 1 to BOOT_REPS - 1 do
      if Re[j] < Re[i] then
        begin
          TT := Re[i];
          Re[i] := Re[j];
          Re[j] := TT;
        end;
  FKwLo := StatQuantileSorted(Re, 0.025);
  FKwHi := StatQuantileSorted(Re, 0.975);
  FBootN := BOOT_REPS;
end;

procedure TLayaAgreeForm.AnalyzeDone;
begin
  TLayaBusy.Hide(Self);
  FAnalyzed := True;
  LogLine(Format('numeric   : n=%d bias=%.3f sd=%.3f LoA=[%.3f, %.3f] inside=%.1f%%',
    [FN, FBias, FSdDiff, FLoLo, FLoHi, FPctIn]));
  LogLine(Format('regress   : test = %.3f + %.3f*ref  R2=%.3f  slope CI [%.3f, %.3f]',
    [FIntercept, FSlope, FR2, FSlopeLo, FSlopeHi]));
  LogLine(Format('graded    : exact=%.1f%% adjacent=%.1f%% kappa lin=%.3f quad=%.3f CI[%.3f, %.3f]',
    [FExact, FAdjacent, FKwLin, FKwQuad, FKwLo, FKwHi]));
  StepStat;
  RenderAll;
  AskNotes;
end;

{ ------------------------------------------------------------------ laya --- }

procedure TLayaAgreeForm.AskNotes;
var
  cq: TZ_JsonObject;
begin
  if not FServiceReady then
    begin
      LogLine('laya       : 未连接，跳过结论起草');
      FVerdictLaya := '—';
      FLayaDone := True;
      ShowVerdict;
      if FSelfTest then
        FRunDoneTick := GetTickCount;
      Exit;
    end;
  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(StateText);
  LogLine('laya state : ' + StateText);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  cq := LayaAddChoice(FQuestions, 'concl',
    'You are the reviewer of a clinical chemistry method comparison. Read the numbers and pick the conclusion that the acceptance rule in the text supports. Do not invent numbers; follow the rule literally.');
  LayaChoiceOption(cq, 'pass', 'Accept and replace the old method: bias CI includes zero, slope CI includes one, kappa at least 0.90');
  LayaChoiceOption(cq, 'hold', 'Do not replace: at least one of the three acceptance conditions fails');
  LayaChoiceOption(cq, 'limit', 'Only usable in a restricted setting such as one lot or one analyser, with a flag in the report');
  LayaChoiceOption(cq, 'more', 'The sample size is too small to decide, need at least 100 pairs first');
  LogLine(Format('laya       : 把 %d 对的统计量交给模型起草结论', [FN]));
  ShowBusy('正在起草结论…', 'laya 读这份统计摘要，按验收规则定性');
  FRunner.Start(EvalWork, EvalDone);
end;

procedure TLayaAgreeForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 4, 'note');
end;

function TLayaAgreeForm.LocalVerdict: string;
var
  biasOk, slopeOk, kappaOk: Boolean;
begin
  biasOk := (FBiasLo <= 0) and (FBiasHi >= 0);
  slopeOk := (FSlopeLo <= 1) and (FSlopeHi >= 1);
  kappaOk := FKwQuad >= 0.90;
  if biasOk and slopeOk and kappaOk then
    Result := 'pass'
  else if (not kappaOk) and biasOk and slopeOk then
    Result := 'limit'
  else
    Result := 'hold';
end;

function VerdictName(const Key: string): string;
begin
  if Key = 'pass' then
    Result := '可以替换'
  else if Key = 'hold' then
    Result := '暂不替换'
  else if Key = 'limit' then
    Result := '限定使用'
  else if Key = 'more' then
    Result := '需扩样'
  else
    Result := '未给出';
end;

function PKey(i: Integer): string;
begin
  case i of
    0: Result := 'pass';
    1: Result := 'hold';
    2: Result := 'limit';
  else
    Result := 'more';
  end;
end;

procedure TLayaAgreeForm.ShowVerdict;
var
  i, j, t: Integer;
  idx: array [0 .. 3] of Integer;
  tmp: Double;
  pRule: Double;
  col: TColor;
  line1, line2: string;
begin
  if FVerdictLaya = '—' then
    begin
      lblVerdict.Caption := 'laya 未连接　|　本机规则：' + VerdictName(FVerdictLocal);
      lblVerdict.Font.Color := clGray;
      Exit;
    end;
  for i := 0 to 3 do
    idx[i] := i;
  for i := 0 to 2 do
    for j := i + 1 to 3 do
      if FP[idx[j]] > FP[idx[i]] then
        begin
          t := idx[i];
          idx[i] := idx[j];
          idx[j] := t;
        end;
  line1 := Format('laya 候选：%s %.0f%% / %s %.0f%%',
    [VerdictName(PKey(idx[0])), FP[idx[0]] * 100,
     VerdictName(PKey(idx[1])), FP[idx[1]] * 100]);
  pRule := 0;
  for i := 0 to 3 do
    if PKey(i) = FVerdictLocal then
      pRule := FP[i];
  if pRule >= 0.25 then
    begin
      line2 := '本机规则：' + VerdictName(FVerdictLocal) + '　→ 与模型候选吻合';
      col := clGreen;
    end
  else
    begin
      line2 := Format('本机规则：%s　→ 模型只给 %.0f%%，以规则为准',
        [VerdictName(FVerdictLocal), pRule * 100]);
      col := clMaroon;
    end;
  lblVerdict.Caption := line1 + sLineBreak + line2;
  lblVerdict.Font.Color := col;
end;

procedure TLayaAgreeForm.EvalDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key: string;
begin
  TLayaBusy.Hide(Self);
  FVerdictLaya := '—';
  FP[0] := 0; FP[1] := 0; FP[2] := 0; FP[3] := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('concl');
          FP[0] := a.ProbOf('pass');
          FP[1] := a.ProbOf('hold');
          FP[2] := a.ProbOf('limit');
          FP[3] := a.ProbOf('more');
          key := LowerCase(Trim(string(a.Choice)));
          if key = '' then
            key := LowerCase(Trim(string(a.Probabilities[0].Name)));
          if (key = 'pass') or (key = 'hold') or (key = 'limit') or (key = 'more') then
            FVerdictLaya := key;
          LogLine(Format('laya       : 结论 %s（pass %.2f / hold %.2f / limit %.2f / more %.2f）',
            [VerdictName(FVerdictLaya), a.ProbOf('pass'), a.ProbOf('hold'),
             a.ProbOf('limit'), a.ProbOf('more')]));
        end;
    end;
  FLayaAsked := 1;
  FLayaYes := Ord(FVerdictLaya = FVerdictLocal);
  FLayaDone := True;
  StepStat;
  FillTable;
  RenderAll;
  ShowVerdict;
  SetStatus(Format('n=%d；bias=%.3f；kappa(二次)=%.3f；本机规则 %s',
    [FN, FBias, FKwQuad, VerdictName(FVerdictLocal)]));
  if FSelfTest then
    FRunDoneTick := GetTickCount;
  UpdateBusy;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaAgreeForm.btnNumericClick(Sender: TObject);
begin
  FMode := 0;
  RenderAll;
  SetStatus('数值模式：Bland-Altman + 回归。看"差多远"，不看"差几级"。');
end;

procedure TLayaAgreeForm.btnGradeClick(Sender: TObject);
begin
  FMode := 1;
  RenderAll;
  SetStatus('分级模式：5×5 迁移矩阵 + 加权 kappa。看"报告会不会改"。');
end;

procedure TLayaAgreeForm.btnRunClick(Sender: TObject);
begin
  StartAnalyze;
end;

procedure TLayaAgreeForm.UpdateBusy;
begin
  btnRun.Enabled := not FRunner.Busy;
  btnConnect.Enabled := not FRunner.Busy;
  btnNumeric.Enabled := not FRunner.Busy;
  btnGrade.Enabled := not FRunner.Busy;
end;

procedure TLayaAgreeForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then
    FRunner.Tick;
  if FSelfTest and (not FServiceReady) and (not FAttachPending) and
    (GetTickCount - FStartTick > SELFTEST_RUN_DELAY) then
    begin
      AttachService;
      FAttachPending := True;
      if not FRunner.Busy then
        FRunner.Start(AttachWork, AttachDone);
    end;
  if FSelfTest and (not FClosing) and (FRunDoneTick > 0) and
    (GetTickCount - FRunDoneTick > SELFTEST_SETTLE) then
    Close;
end;

procedure TLayaAgreeForm.StepStat;
var
  sl: TStringList;
  v: string;
begin
  FVerdictLocal := LocalVerdict;
  sl := TStringList.Create;
  try
    sl.Add(Format('样本对数 %d', [FN]));
    sl.Add(Format('偏倚 %s（CI %s~%s）',
      [Format('%.3f', [FBias]), Format('%.3f', [FBiasLo]), Format('%.3f', [FBiasHi])]));
    sl.Add(Format('差值 SD %.3f', [FSdDiff]));
    sl.Add(Format('一致性限 %.2f~%.2f', [FLoLo, FLoHi]));
    sl.Add(Format('限内 %.1f%%', [FPctIn]));
    sl.Add(Format('回归 %.2f+%.3f×参考', [FIntercept, FSlope]));
    sl.Add(Format('斜率 CI %.3f~%.3f', [FSlopeLo, FSlopeHi]));
    sl.Add(Format('R² %.3f', [FR2]));
    sl.Add(Format('分级一致 %.0f%% 相邻 %.0f%%', [FExact, FAdjacent]));
    sl.Add(Format('kappa 线 %.3f / 二 %.3f', [FKwLin, FKwQuad]));
    sl.Add(Format('kappa CI %.3f~%.3f', [FKwLo, FKwHi]));
    v := '判定：';
    if (FBiasLo > 0) or (FBiasHi < 0) then
      v := v + '有系统偏倚，'
    else
      v := v + '无显著偏倚，';
    if (FSlopeLo > 1) or (FSlopeHi < 1) then
      v := v + '斜率 CI 不含 1（比例误差），';
    if (FBootN > 0) and (FKwLo < 0.8) then
      v := v + 'kappa 下限 <0.8，';
    v := v + '见下方结论行。';
    sl.Add('');
    sl.Add(v);
    lblStat.Caption := sl.Text;
    FillNotes;
  finally
    sl.Free;
  end;
end;

procedure TLayaAgreeForm.RenderAll;
begin
  if FMode = 0 then
    begin
      lblMainCaption.Caption := 'Bland-Altman：两法差值 vs 两法均值（红=偏倚，灰=95% 一致性限）';
      lblSecondCaption.Caption := '散点与恒等线：橙点=样本，绿线=回归，灰线=理想 y=x';
    end
  else
    begin
      lblMainCaption.Caption := '分级迁移矩阵：行=参考法分级，列=待评法分级（格内为对数）';
      lblSecondCaption.Caption := '迁移距离分布：0=完全一致，1=差一级，2=差两级';
    end;
  DrawBlandAltman;
  DrawScatter;
  FRendered := True;
  FillTable;
end;

procedure DrawTxt(cv: TCanvas; const R: TRect; const S: string; Flags: LongWord);
var
  R2: TRect;
begin
  R2 := R;
  DrawText(cv.Handle, PChar(S), Length(S), R2, Flags);
end;

procedure FillCell(cv: TCanvas; const R: TRect; const Txt: string; Clr: TColor; Light: Boolean);
begin
  cv.Brush.Color := Clr;
  cv.Brush.Style := bsSolid;
  cv.FillRect(R);
  cv.Pen.Color := clGray;
  cv.Rectangle(R);
  if Light then
    cv.Font.Color := clBlack
  else
    cv.Font.Color := clWhite;
  cv.Font.Size := 11;
  cv.Font.Style := [fsBold];
  DrawTxt(cv, R, Txt, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
  cv.Font.Style := [];
end;

procedure TLayaAgreeForm.DrawBlandAltman;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  M, D, lo, hi: Double;
begin
  if (imgMain.Width < 120) or (imgMain.Height < 90) then
    Exit;
  if FMode = 1 then
    begin
      DrawMatrix;
      Exit;
    end;
  if not FAnalyzed then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 1);
  LayaSeriesStart(S[0], '一对样本', lcPoints, LayaChartPalette(1));
  lo := 1E30;
  hi := -1E30;
  for i := 0 to FN - 1 do
    begin
      M := (FRows[i].Ref + FRows[i].Test) / 2;
      D := FRows[i].Test - FRows[i].Ref;
      LayaSeriesAdd(S[0], M, D);
      if M < lo then
        lo := M;
      if M > hi then
        hi := M;
    end;
  Opt := LayaChartDefaults;
  Opt.Title := 'Bland-Altman（mmol/L）';
  Opt.XCaption := '两法均值';
  Opt.YCaption := '待评 - 参考';
  Opt.ShowLegend := False;
  Opt.AutoX := False;
  Opt.XMin := lo - 0.6;
  Opt.XMax := hi + 0.6;
  Opt.AutoY := False;
  Opt.YMin := Min(FLoLo - 0.25, -1.0);
  Opt.YMax := Max(FLoHi + 0.25, 1.0);
  Opt.YDecimals := 1;
  Opt.XDecimals := 1;
  Opt.TickCount := 5;
  Opt.PadLeft := 56;
  Opt.PadBottom := 32;
  SetLength(Opt.Marks, 3);
  Opt.Marks[0] := LayaMarkH(FBias, RColor(210, 90, 90, 255));
  Opt.Marks[1] := LayaMarkH(FLoHi, RColor(150, 150, 160, 255));
  Opt.Marks[2] := LayaMarkH(FLoLo, RColor(150, 150, 160, 255));
  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;
  lblMainNote.Caption := Format(
    '偏倚 %s（95%% CI %s ~ %s），差值 SD %.2f，一致性限 %.2f ~ %.2f，%d 对里 %.0f%% 在限内。' +
    ' 偏倚 CI 不含 0 就是整体偏高或偏低，先别谈可替换。',
    [Signed(FBias, 2), Signed(FBiasLo, 2), Signed(FBiasHi, 2), FSdDiff, FLoLo, FLoHi, FN, FPctIn]);
end;

procedure TLayaAgreeForm.DrawScatter;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  xmin, xmax: Double;
begin
  if (imgSecond.Width < 120) or (imgSecond.Height < 70) then
    Exit;
  if not FAnalyzed then
    Exit;
  if FMode = 1 then
    begin
      DrawMigration;
      Exit;
    end;
  Th := LayaDrawTheme;
  xmin := 1E30;
  xmax := -1E30;
  for i := 0 to FN - 1 do
    begin
      if FRows[i].Ref < xmin then
        xmin := FRows[i].Ref;
      if FRows[i].Ref > xmax then
        xmax := FRows[i].Ref;
    end;
  SetLength(S, 3);
  LayaSeriesStart(S[0], '样本', lcPoints, LayaChartPalette(1));
  LayaSeriesStart(S[1], '回归', lcLine, RColor(70, 180, 120, 255));
  LayaSeriesStart(S[2], 'y = x', lcLine, RColor(150, 150, 160, 255));
  for i := 0 to FN - 1 do
    LayaSeriesAdd(S[0], FRows[i].Ref, FRows[i].Test);
  LayaSeriesAdd(S[1], xmin, FIntercept + FSlope * xmin);
  LayaSeriesAdd(S[1], xmax, FIntercept + FSlope * xmax);
  LayaSeriesAdd(S[2], xmin, xmin);
  LayaSeriesAdd(S[2], xmax, xmax);
  Opt := LayaChartDefaults;
  Opt.Title := '两法散点（mmol/L）';
  Opt.XCaption := '参考法';
  Opt.YCaption := '待评法';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := xmin - 0.5;
  Opt.XMax := xmax + 0.5;
  Opt.AutoY := False;
  Opt.YMin := xmin - 0.8;
  Opt.YMax := xmax + 0.8;
  Opt.YDecimals := 1;
  Opt.XDecimals := 1;
  Opt.PadLeft := 54;
  Opt.PadBottom := 28;
  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;
  lblSecondNote.Caption := Format(
    '斜率 %.3f（95%% CI %.3f ~ %.3f）：CI 含 1 才说明比例误差不显著；截距 %.2f。R²=%.3f 只说明相关，' +
    ' 相关再高也证明不了互换，这正是上一张图存在的理由。',
    [FSlope, FSlopeLo, FSlopeHi, FIntercept, FR2]);
end;

procedure TLayaAgreeForm.DrawMatrix;
var
  cv: TCanvas;
  W, H, i, j, cw, ch, x0, y0, v, vmax: Integer;
  s: string;
  c: TColor;
  t: Double;
begin
  if (imgMain.Width < 240) or (imgMain.Height < 180) then
    Exit;
  cv := imgMain.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, imgMain.Width, imgMain.Height));
  W := imgMain.Width;
  H := imgMain.Height;
  x0 := 92;
  y0 := 34;
  cw := (W - x0 - 16) div 5;
  ch := (H - y0 - 46) div 5;
  if (cw < 30) or (ch < 24) then
    Exit;
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Style := [];
  cv.Font.Color := clBlack;
  cv.Font.Size := 9;

  vmax := 1;
  for i := 0 to 4 do
    for j := 0 to 4 do
      if FMat[i, j] > vmax then
        vmax := FMat[i, j];
  for i := 0 to 4 do
    for j := 0 to 4 do
      begin
        v := FMat[i, j];
        t := v / vmax;
        if i = j then
          c := RGB(60 + Round(40 * (1 - t)), 120 + Round(60 * t), 130)
        else if Abs(i - j) = 1 then
          c := RGB(215, 195 - Round(45 * t), 120)
        else
          c := RGB(205, 115 - Round(35 * t), 100);
        s := IntToStr(v);
        FillCell(cv, Rect(x0 + j * cw, y0 + i * ch, x0 + (j + 1) * cw, y0 + (i + 1) * ch),
          s, c, v = 0);
      end;
  for j := 0 to 4 do
    DrawTxt(cv, Rect(x0 + j * cw, 4, x0 + (j + 1) * cw, y0 - 2), GradeName(j + 1),
      DT_CENTER or DT_VCENTER or DT_SINGLELINE);
  for i := 0 to 4 do
    DrawTxt(cv, Rect(2, y0 + i * ch, x0 - 4, y0 + (i + 1) * ch), GradeName(i + 1),
      DT_RIGHT or DT_VCENTER or DT_SINGLELINE);
  DrawTxt(cv, Rect(x0, H - 24, W - 8, H - 4),
    Format('完全一致 %.0f%%，相邻一致 %.0f%%，二次加权 kappa %.3f（%.3f ~ %.3f）',
      [FExact, FAdjacent, FKwQuad, FKwLo, FKwHi]),
    DT_LEFT or DT_VCENTER or DT_SINGLELINE);
  imgMain.Invalidate;
  lblMainNote.Caption :=
    '对角格=两法报同一级；相邻格=差一级，多数临床场景可接受；隔两格以上才是真正的报告改变。' +
    ' 二次加权 kappa 对远距离错分罚得更重，所以它一般低于完全一致率。';
end;

procedure TLayaAgreeForm.DrawMigration;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, g: Integer;
  cnt: array [0 .. 4] of Integer;
begin
  if (imgSecond.Width < 120) or (imgSecond.Height < 70) then
    Exit;
  if not FAnalyzed then
    Exit;
  for i := 0 to 4 do
    cnt[i] := 0;
  for i := 0 to FN - 1 do
    begin
      g := Abs(FGradeRef[i] - FGradeTest[i]);
      if g > 4 then
        g := 4;
      Inc(cnt[g]);
    end;
  Th := LayaDrawTheme;
  SetLength(S, 1);
  LayaSeriesStart(S[0], '对数', lcBars, LayaChartPalette(2));
  for i := 0 to 4 do
    LayaSeriesAdd(S[0], i, cnt[i]);
  Opt := LayaChartDefaults;
  Opt.Title := '迁移距离分布';
  Opt.XCaption := '差几级';
  Opt.YCaption := '对数';
  Opt.ShowLegend := False;
  Opt.AutoX := False;
  Opt.XMin := -0.5;
  Opt.XMax := 4.5;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := Max(cnt[0], 1) * 1.3;
  Opt.YDecimals := 0;
  Opt.XDecimals := 0;
  Opt.PadLeft := 50;
  Opt.PadBottom := 26;
  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;
  lblSecondNote.Caption := Format('差 0 级 %d 对，差 1 级 %d 对，差 2 级 %d 对，差 3 级以上 %d 对。' +
    ' 差一级内科一般照旧处理，差两级可能改用药 —— 这就是分级比"相关系数"更贴近临床的地方。',
    [cnt[0], cnt[1], cnt[2], cnt[3] + cnt[4]]);
end;

procedure TLayaAgreeForm.FillTable;
var
  sl: TStringList;
  i, j, n: Integer;
  ord: array of Integer;
  key: array of Double;
  T: Integer;
  K: Double;
begin
  sl := TStringList.Create;
  try
    n := FN;
    SetLength(ord, n);
    SetLength(key, n);
    for i := 0 to n - 1 do
      begin
        ord[i] := i;
        key[i] := Abs(FRows[i].Test - FRows[i].Ref);
      end;
    for i := 0 to n - 2 do
      for j := i + 1 to n - 1 do
        if key[ord[j]] > key[ord[i]] then
          begin
            T := ord[i];
            ord[i] := ord[j];
            ord[j] := T;
          end;
    sl.Add(Format('偏倚 %s，SD %.3f，一致性限 %.3f ~ %.3f，限内 %.1f%%',
      [Signed(FBias, 3), FSdDiff, FLoLo, FLoHi, FPctIn]));
    sl.Add(Format('斜率 %.3f (%.3f~%.3f)，截距 %.3f，R² %.3f',
      [FSlope, FSlopeLo, FSlopeHi, FIntercept, FR2]));
    sl.Add(Format('完全一致 %.1f%%，相邻一致 %.1f%%，kappa 线性 %.3f / 二次 %.3f (%.3f~%.3f)',
      [FExact, FAdjacent, FKwLin, FKwQuad, FKwLo, FKwHi]));
    sl.Add('--------------------------------------------------------------');
    sl.Add('对号 | 参考 | 待评 | 差值 | 分级(参考→待评) | 备注');
    for i := 0 to n - 1 do
      begin
        j := ord[i];
        sl.Add(Format('%3d | %5.2f | %5.2f | %s | %d→%d | %s',
          [FRows[j].Idx, FRows[j].Ref, FRows[j].Test, Signed(FRows[j].Test - FRows[j].Ref, 2),
           FGradeRef[j], FGradeTest[j], Copy(FRows[j].Note, 1, 18)]));
      end;
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

procedure TLayaAgreeForm.SaveStatsCsv;

  { Number to text with a fixed number of decimals. Written one field at a
    time: a long Format string with a dozen specifiers is far too easy to get
    out of step with its argument list, and Delphi only tells you at runtime. }
  function N(V: Double; D: Integer): string;
  begin
    Result := Format('%.*f', [D, V]);
  end;

var
  fname: string;
  sl: TStringList;
  i: Integer;
  line: string;
begin
  fname := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# method agreement');
    sl.Add('n,bias,bias_lo,bias_hi,sd_diff,loa_lo,loa_hi,pct_in,slope,slope_lo,slope_hi,intercept,r2');
    line := IntToStr(FN) + ',' + N(FBias, 4) + ',' + N(FBiasLo, 4) + ',' + N(FBiasHi, 4) + ',' +
      N(FSdDiff, 4) + ',' + N(FLoLo, 4) + ',' + N(FLoHi, 4) + ',' + N(FPctIn, 1) + ',' +
      N(FSlope, 4) + ',' + N(FSlopeLo, 4) + ',' + N(FSlopeHi, 4) + ',' +
      N(FIntercept, 4) + ',' + N(FR2, 4);
    sl.Add(line);
    sl.Add('');
    sl.Add('# graded');
    sl.Add('exact_pct,adjacent_pct,kappa_linear,kappa_quad,kappa_lo,kappa_hi,boot_reps,laya_notes,laya_yes');
    line := N(FExact, 1) + ',' + N(FAdjacent, 1) + ',' + N(FKwLin, 4) + ',' + N(FKwQuad, 4) + ',' +
      N(FKwLo, 4) + ',' + N(FKwHi, 4) + ',' + IntToStr(FBootN) + ',' +
      IntToStr(FLayaAsked) + ',' + IntToStr(FLayaYes);
    sl.Add(line);
    sl.Add('');
    sl.Add('# matrix rows = ref grade 1..5, cols = test grade 1..5');
    for i := 0 to 4 do
      sl.Add(IntToStr(FMat[i, 0]) + ',' + IntToStr(FMat[i, 1]) + ',' + IntToStr(FMat[i, 2]) + ',' +
        IntToStr(FMat[i, 3]) + ',' + IntToStr(FMat[i, 4]));
    sl.Add('');
    sl.Add('# pairs');
    sl.Add('idx,ref,test,diff,grade_ref,grade_test,note');
    for i := 0 to Length(FRows) - 1 do
      begin
        line := IntToStr(FRows[i].Idx) + ',' + N(FRows[i].Ref, 3) + ',' + N(FRows[i].Test, 3) + ',' +
          N(FRows[i].Test - FRows[i].Ref, 3) + ',' + IntToStr(FGradeRef[i]) + ',' +
          IntToStr(FGradeTest[i]) + ',' + FRows[i].Note;
        sl.Add(line);
      end;
    sl.SaveToFile(fname, TEncoding.UTF8);
  finally
    sl.Free;
  end;
  LogLine('stats.csv  : ' + ExtractFileName(fname));
end;

procedure TLayaAgreeForm.SaveScreenshot;
var
  fname: string;
begin
  fname := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  LayaCaptureForm(Self, fname);
  LogLine('screenshot : ' + ExtractFileName(fname));
end;

end.
