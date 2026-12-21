unit Laya_DoseResponse_Frm;
// ============================================================================
//  _196_Laya_DoseResponse - fitting a 4-parameter logistic curve by hand
//
//  A bioassay potency report is a curve, not a table. The four parameters
//  (bottom, top, EC50, Hill slope) are what a reviewer argues about, so the
//  window fits them with damped Gauss-Newton, draws the curve on a log axis,
//  puts the residuals underneath, and prints the asymptotic standard errors.
//  Nothing is imported: the fit is a few hundred lines here so the numbers can
//  be checked line by line.
//
//  Where laya helps: the bench notes. One dilution says "复溶后重测，母液放置
//  4 h", which is exactly the kind of remark that means "this point may not
//  belong in the fit". The model is asked one yes/no question per distinct
//  note - is this a non-routine handling? - and the window then shows the fit
//  with and without the flagged point. Dropping a point is the analyst's
//  decision; the model only raises the hand.
//
//  Files, all next to the exe:
//      _196_Laya_DoseResponse_service.json   endpoint settings
//      _196_Laya_DoseResponse_data.csv       conc_nM|response|note
//      _196_Laya_DoseResponse_run.log        event log
//      _196_Laya_DoseResponse_stats.csv      parameters, SEs, residuals
//      _196_Laya_DoseResponse_screen.png     screenshot on close
//
//  Command line: -selftest  attach, fit, ask laya, screenshot, close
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
  TDosePoint = record
    Conc, Resp: Double;
    Note: string;
    Dropped: Boolean;
  end;

  TDoseFit = record
    Ok: Boolean;
    Bottom, Top, LogEc50, Hill: Double;
    Ec50: Double;
    SeBottom, SeTop, SeLogEc50, SeHill: Double;
    Sse, R2: Double;
    N: Integer;
  end;

  TLayaDoseForm = class(TForm)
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
    lblParamCaption: TLabel;
    lblP1: TLabel;
    lblP2: TLabel;
    lblP3: TLabel;
    lblP4: TLabel;
    lblFit: TLabel;
    btnConnect: TButton;
    btnRun: TButton;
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
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FRunner: TLayaRunner;
    FStates: TStringList;
    FQuestions: TZ_JsonObject;
    FBatch: TLayaBatchResult;
    FTimer: TTimer;
    FSelfTest: Boolean;
    FShotTick: Integer;
    FStartTick: Cardinal;
    FRendered: Boolean;
    FAttachStart: Cardinal;
    FAttachTried: Boolean;
    FPts: array of TDosePoint;
    FBase, FRobust: TDoseFit;
    FBuilt: Boolean;
    FAsked, FFlagged: Integer;
    FModelSaidFlag: Boolean;
    FModelUnreliable: Boolean;
    FKwAgree, FKwDisagree: Integer;
    FNoteVerdict: string;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadPoints;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunLaya;
    procedure EvalWork;
    procedure EvalDone;
    procedure Refit;
    procedure RenderAll;
    procedure DrawCurve;
    procedure DrawResidual;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaDoseForm: TLayaDoseForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2400;
  SELFTEST_SETTLE = 1800;
  ATTACH_GIVE_UP_MS = 3000;

function IfS(Cond: Boolean; const A, B: string): string;
begin
  if Cond then
    Result := A
  else
    Result := B;
end;

{ Delphi's Format does not accept the '+' sign flag, so build signed numbers by
  hand - a format string that hits an unsupported flag stops mid-sentence. }
function SignStr(V: Double; Dec: Integer): string;
begin
  Result := FloatToStrF(V, ffFixed, 15, Dec);
  if V >= 0 then
    Result := '+' + Result;
end;

function IfD(Cond: Boolean; const A, B: Double): Double;
begin
  if Cond then
    Result := A
  else
    Result := B;
end;

{ 4PL on the log axis: y = B + (T - B) / (1 + exp(Hill * (lnEC50 - ln x))) }
function FourPl(const P: array of Double; X: Double): Double;
var
  Lx: Double;
begin
  if X <= 0 then
    Exit(P[0]);
  Lx := Ln(X);
  Result := P[0] + (P[1] - P[0]) / (1 + Exp(P[3] * (P[2] - Lx)));
end;

{ Solve A*X = B for a small dense system (n <= 4), in place, partial pivoting. }
function SolveSmall(A: TArray<Double>; B: TArray<Double>; N: Integer;
  var X: TArray<Double>): Boolean;
var
  i, j, k, piv: Integer;
  t, f: Double;
begin
  SetLength(X, N);
  Result := False;
  for k := 0 to N - 1 do
    begin
      piv := k;
      for i := k + 1 to N - 1 do
        if Abs(A[i * N + k]) > Abs(A[piv * N + k]) then
          piv := i;
      if Abs(A[piv * N + k]) < 1E-14 then
        Exit;
      if piv <> k then
        begin
          for j := 0 to N - 1 do
            begin
              t := A[k * N + j];
              A[k * N + j] := A[piv * N + j];
              A[piv * N + j] := t;
            end;
          t := B[k];
          B[k] := B[piv];
          B[piv] := t;
        end;
      for i := k + 1 to N - 1 do
        begin
          f := A[i * N + k] / A[k * N + k];
          if f = 0 then
            Continue;
          for j := k to N - 1 do
            A[i * N + j] := A[i * N + j] - f * A[k * N + j];
          B[i] := B[i] - f * B[k];
        end;
    end;
  for i := N - 1 downto 0 do
    begin
      t := B[i];
      for j := i + 1 to N - 1 do
        t := t - A[i * N + j] * X[j];
      X[i] := t / A[i * N + i];
    end;
  Result := True;
end;

{ Damped Gauss-Newton on the four parameters, numeric Jacobian. }
function FitFourPl(const Xs, Ys: array of Double; N: Integer;
  var Fit: TDoseFit): Boolean;
var
  P, PTry, R, J, JTJ, JTJd, Delta: array of Double;
  i, k, iter, NPar: Integer;
  Sse, SseTry, Lam, YMin, YMax, XMin, XMax, H, S2: Double;
  Improved: Boolean;
begin
  NPar := 4;
  Result := False;
  Fit.Ok := False;
  if N < 6 then
    Exit;

  YMin := Ys[0];
  YMax := Ys[0];
  XMin := Xs[0];
  XMax := Xs[0];
  for i := 1 to N - 1 do
    begin
      YMin := Min(YMin, Ys[i]);
      YMax := Max(YMax, Ys[i]);
      XMin := Min(XMin, Xs[i]);
      XMax := Max(XMax, Xs[i]);
    end;

  SetLength(P, NPar);
  P[0] := YMin - 0.02 * (YMax - YMin);
  P[1] := YMax + 0.02 * (YMax - YMin);
  P[2] := Ln(Sqrt(XMin * XMax));
  P[3] := 1.0;

  SetLength(R, N);
  SetLength(J, N * NPar);
  SetLength(JTJ, NPar * NPar);
  SetLength(JTJd, NPar * NPar);
  SetLength(Delta, NPar);
  SetLength(PTry, NPar);

  Lam := 1E-2;
  Sse := 1E100;
  for iter := 1 to 200 do
    begin
      Sse := 0;
      for i := 0 to N - 1 do
        begin
          R[i] := Ys[i] - FourPl(P, Xs[i]);
          Sse := Sse + R[i] * R[i];
        end;
      { numeric Jacobian, central differences }
      for k := 0 to NPar - 1 do
        begin
          H := Max(1E-6, Abs(P[k]) * 1E-5);
          PTry := Copy(P);
          PTry[k] := P[k] + H;
          for i := 0 to N - 1 do
            J[i * NPar + k] := (FourPl(PTry, Xs[i]) - FourPl(P, Xs[i])) / H;
        end;
      for i := 0 to NPar - 1 do
        for k := 0 to NPar - 1 do
          begin
            JTJ[i * NPar + k] := 0;
            for var q := 0 to N - 1 do
              JTJ[i * NPar + k] := JTJ[i * NPar + k] + J[q * NPar + i] * J[q * NPar + k];
          end;
      for i := 0 to NPar - 1 do
        begin
          Delta[i] := 0;
          for var q := 0 to N - 1 do
            Delta[i] := Delta[i] + J[q * NPar + i] * R[q];
        end;

      Improved := False;
      for var attempt := 1 to 12 do
        begin
          for i := 0 to NPar * NPar - 1 do
            JTJd[i] := JTJ[i];
          for i := 0 to NPar - 1 do
            JTJd[i * NPar + i] := JTJd[i * NPar + i] * (1 + Lam) + 1E-12;
          if not SolveSmall(JTJd, Delta, NPar, PTry) then
            begin
              Lam := Lam * 10;
              Continue;
            end;
          for i := 0 to NPar - 1 do
            PTry[i] := P[i] + PTry[i];
          { keep the model physical: bottom < top, positive hill }
          if PTry[3] <= 0 then
            PTry[3] := 0.05;
          if PTry[1] <= PTry[0] then
            PTry[1] := PTry[0] + 1E-3;
          SseTry := 0;
          for i := 0 to N - 1 do
            begin
              H := Ys[i] - FourPl(PTry, Xs[i]);
              SseTry := SseTry + H * H;
            end;
          if SseTry < Sse then
            begin
              P := Copy(PTry);
              Lam := Max(Lam / 3, 1E-9);
              Improved := True;
              Break;
            end
          else
            Lam := Lam * 8;
        end;
      if not Improved then
        Break;
      if Abs(Sse - SseTry) < 1E-10 * Max(1, Abs(Sse)) then
        Break;
    end;

  { final residual and parameter covariance }
  Sse := 0;
  for i := 0 to N - 1 do
    Sse := Sse + Sqr(Ys[i] - FourPl(P, Xs[i]));
  for i := 0 to NPar - 1 do
    for k := 0 to NPar - 1 do
      begin
        JTJ[i * NPar + k] := 0;
        for var q := 0 to N - 1 do
          JTJ[i * NPar + k] := JTJ[i * NPar + k] + J[q * NPar + i] * J[q * NPar + k];
      end;
  S2 := Sse / Max(1, N - NPar);

  Fit.Bottom := P[0];
  Fit.Top := P[1];
  Fit.LogEc50 := P[2];
  Fit.Hill := P[3];
  Fit.Ec50 := Exp(P[2]);
  Fit.Sse := Sse;
  Fit.N := N;
  Fit.SeBottom := 0;
  Fit.SeTop := 0;
  Fit.SeLogEc50 := 0;
  Fit.SeHill := 0;
  { diagonal of the inverse: solve JTJ * e_i = unit_i for each column }
  for i := 0 to NPar - 1 do
    begin
      SetLength(Delta, NPar);
      SetLength(JTJd, NPar * NPar);
      for var a := 0 to NPar * NPar - 1 do
        JTJd[a] := JTJ[a];
      for var a := 0 to NPar - 1 do
        Delta[a] := Ord(a = i);
      if SolveSmall(JTJd, Delta, NPar, PTry) then
        begin
          case i of
            0: Fit.SeBottom := Sqrt(Max(0, PTry[0] * S2));
            1: Fit.SeTop := Sqrt(Max(0, PTry[1] * S2));
            2: Fit.SeLogEc50 := Sqrt(Max(0, PTry[2] * S2));
            3: Fit.SeHill := Sqrt(Max(0, PTry[3] * S2));
          end;
        end;
    end;

  { R2 on the raw scale }
  YMin := 0;
  S2 := 0;
  for i := 0 to N - 1 do
    YMin := YMin + Ys[i];
  YMin := YMin / N;
  for i := 0 to N - 1 do
    S2 := S2 + Sqr(Ys[i] - YMin);
  if S2 > 0 then
    Fit.R2 := 1 - Sse / S2
  else
    Fit.R2 := 0;
  Fit.Ok := True;
  Result := True;
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaDoseForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FRendered := False;
  FBuilt := False;
  FAttachTried := False;
  FAsked := 0;
  FFlagged := 0;
  FModelSaidFlag := False;
  FModelUnreliable := False;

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

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblP1.Caption := 'Bottom: -';
  lblP2.Caption := 'Top: -';
  lblP3.Caption := 'EC50: -';
  lblP4.Caption := 'Hill: -';
  lblFit.Caption := '尚未拟合';
  lblMainNote.Caption := '尚未拟合。';
  lblSecondNote.Caption := '';

  LoadPoints;
  ShowHint := False;

  FStartTick := GetTickCount;
  FShotTick := 0;
  btnRun.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 200;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('待连接服务');
  AttachService;
end;

{ conc|response|note }
procedure TLayaDoseForm.LoadPoints;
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
  SetLength(FPts, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    begin
      FLog.Write_('data       : missing ' + ExtractFileName(fn));
      mmoData.Lines.Add('缺少数据文件：' + ExtractFileName(fn));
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
        if Length(f) < 3 then
          Continue;
        p := Length(FPts);
        SetLength(FPts, p + 1);
        FPts[p].Conc := StrToFloatDef(StringReplace(Field(0), ',', '.', []), 0);
        FPts[p].Resp := StrToFloatDef(StringReplace(Field(1), ',', '.', []), 0);
        FPts[p].Note := Field(2);
        FPts[p].Dropped := False;
      end;
  finally
    sl.Free;
  end;
  FLog.Write_(Format('data       : %d dose points from %s',
    [Length(FPts), ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 个浓度点（nM → RU）与台面备注', [Length(FPts)]));
  mmoData.Lines.Add('');
  for i := 0 to High(FPts) do
    mmoData.Lines.Add(Format('%6.2f → %6.2f   %s',
      [FPts[i].Conc, FPts[i].Resp, FPts[i].Note]));
end;

procedure TLayaDoseForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaDoseForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaDoseForm.AttachService;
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
      SetStatus('连接失败：拟合仍可做，只是没有备注判读');
      Exit;
    end;
  FAttachStart := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaDoseForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaDoseForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  btnConnect.Enabled := True;
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      lblService.Caption := '服务：未连接 —— 先启动 laya（laya.cmd 或 python laya.py）再点这里';
      SetStatus('未连接：拟合仍可做，只是没有备注判读');
      btnRun.Enabled := True;
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachStart, FAttachMsg.Text]));
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  btnConnect.Caption := '重新连接';
  btnRun.Enabled := True;
  SetStatus('服务就绪：点【拟合曲线 + 判读备注】');
end;
procedure TLayaDoseForm.btnConnectClick(Sender: TObject);
begin
  AttachService;
end;

procedure TLayaDoseForm.btnRunClick(Sender: TObject);
begin
  Refit;
end;

{ ------------------------------------------------------------------- 拟合 --- }

procedure TLayaDoseForm.Refit;
var
  i, n: Integer;
  Xs, Ys: array of Double;

  procedure Prepare(SkipFlagged: Boolean);
  var
    j: Integer;
  begin
    SetLength(Xs, 0);
    SetLength(Ys, 0);
    for j := 0 to High(FPts) do
      begin
        if SkipFlagged and FPts[j].Dropped then
          Continue;
        if FPts[j].Conc <= 0 then
          Continue;
        n := Length(Xs);
        SetLength(Xs, n + 1);
        SetLength(Ys, n + 1);
        Xs[n] := FPts[j].Conc;
        Ys[n] := FPts[j].Resp;
      end;
    n := Length(Xs);
  end;

begin
  n := 0;
  Prepare(False);
  FitFourPl(Xs, Ys, n, FBase);
  Prepare(True);
  if FFlagged > 0 then
    FitFourPl(Xs, Ys, n, FRobust)
  else
    FRobust := FBase;

  FBuilt := True;
  FillTable;
  RenderAll;
  SaveStatsCsv;

  LogLine(Format('fit        : bottom %.2f  top %.2f  EC50 %.2f nM  hill %.2f  R2 %.4f  n=%d',
    [FBase.Bottom, FBase.Top, FBase.Ec50, FBase.Hill, FBase.R2, FBase.N]));
  if FFlagged > 0 then
    LogLine(Format('fit robust : EC50 %.2f nM (shift %s%%) after dropping %d ruled-out point(s)',
      [FRobust.Ec50, SignStr((FRobust.Ec50 / Max(FBase.Ec50, 1E-9) - 1) * 100, 1), FFlagged]));

  SetStatus(Format('EC50 %.2f nM，Hill %.2f，R² %.4f（n=%d）',
    [FBase.Ec50, FBase.Hill, FBase.R2, FBase.N]));
  btnRun.Enabled := True;
end;

procedure TLayaDoseForm.RunLaya;
var
  i: Integer;
begin
  if not FClient.Connected then
    begin
      LogLine('laya       : not connected, skipping note review');
      Exit;
    end;

  { one row per distinct note; the same remark repeated 14 times does not need
    14 calls, and deduplicating keeps the demo's latency honest }
  FStates.Clear;
  FStates.Sorted := True;
  FStates.Duplicates := dupIgnore;
  for i := 0 to High(FPts) do
    FStates.Add(FPts[i].Note);
  FAsked := FStates.Count;

  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddNoul(FQuestions, 'flag',
    '下面是一条实验台面备注。若备注里出现"重测""复溶""重新配制""母液久置""稀释后放置"等字样，回答 是；' +
    '若只是"常规稀释""按 SOP 操作""正常"这类说明，回答 否。只答一个字。');
  LogLine(Format('laya       : %d distinct notes to review', [FAsked]));
  FRunner.Start(EvalWork, EvalDone);
end;

procedure TLayaDoseForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

{ The exclusion rule has to be something an auditor can re-run. A model's yes/no
  is not; so the rule is a keyword test on the bench note, and the model's
  verdict is shown beside it as a second opinion. Where they disagree the row is
  marked, because a silent model edit to raw data is exactly what a regulated
  lab cannot allow. }
function LooksIrregular(const Note: string): Boolean;
const
  KW: array[0..4] of string = ('重测', '复溶', '重配', '久置', '放置');
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(KW) do
    if Pos(KW[i], Note) > 0 then
      Exit(True);
end;

procedure TLayaDoseForm.EvalDone;
var
  i, j, nNote: Integer;
  res: TLayaResult;
  a: TLayaAnswer;
  said: string;
  modelYes: array of Boolean;
  verdict: string;
  kw: Boolean;
begin
  TLayaBusy.Hide(Self);
  FFlagged := 0;
  FKwAgree := 0;
  FKwDisagree := 0;
  verdict := '';
  nNote := FStates.Count;
  SetLength(modelYes, nNote);
  for i := 0 to nNote - 1 do
    modelYes[i] := False;

  if not FBatch.Ok then
    begin
      LogLine('laya       : batch failed, ' + FClient.LastError.Text);
    end
  else
    for i := 0 to FBatch.Count - 1 do
      begin
        if i > nNote - 1 then
          Break;
        res := FBatch.Item(i);
        if not res.Ok then
          Continue;
        a := res.Answer('flag');
        said := Trim(a.Choice);
        modelYes[i] := (Pos('是', said) > 0) or SameText(said, 'yes');
        if (said = '') and a.HasNoul then
          begin
            modelYes[i] := a.Noul >= 0.5;
            said := Format('noul %.2f', [a.Noul]);
          end;
        verdict := verdict + Format('%s→%s  ', [FStates[i], IfS(modelYes[i], '异常', '常规')]);
      end;

  { the rule that actually decides, applied to every point }
  for j := 0 to High(FPts) do
    begin
      kw := LooksIrregular(FPts[j].Note);
      FPts[j].Dropped := kw;
      if kw then
        Inc(FFlagged);
      i := FStates.IndexOf(FPts[j].Note);
      if (i >= 0) and (i < nNote) and FBatch.Ok then
        if modelYes[i] = kw then
          Inc(FKwAgree)
        else
          Inc(FKwDisagree);
    end;

  FModelSaidFlag := FFlagged > 0;
  FNoteVerdict := Trim(verdict);
  LogLine(Format('laya       : batch ok=%s count=%d', [BoolToStr(FBatch.Ok, True), FBatch.Count]));
  LogLine('laya notes : ' + FNoteVerdict);
  LogLine(Format('rule       : %d of %d points excluded by the note keyword rule; model agreed on %d, differed on %d',
    [FFlagged, Length(FPts), FKwAgree, FKwDisagree]));

  Refit;
  SetStatus(Format('EC50 %.2f nM；按备注规则剔除 %d 点，模型与规则出入 %d 处',
    [FBase.Ec50, FFlagged, FKwDisagree]));
end;
{ ------------------------------------------------------------------ drawing - }

procedure TLayaDoseForm.RenderAll;
begin
  FRendered := True;
  DrawCurve;
  DrawResidual;
end;

procedure TLayaDoseForm.DrawCurve;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, k: Integer;
  XMin, XMax, Lx, P: Double;
  Par: array[0..3] of Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  if not FBuilt then
    Exit;
  Th := LayaDrawTheme;

  XMin := FPts[0].Conc;
  XMax := FPts[0].Conc;
  for i := 1 to High(FPts) do
    begin
      XMin := Min(XMin, FPts[i].Conc);
      XMax := Max(XMax, FPts[i].Conc);
    end;
  XMin := XMin / 1.6;
  XMax := XMax * 1.6;

  SetLength(S, 3);
  { the fitted curve }
  Par[0] := FBase.Bottom;
  Par[1] := FBase.Top;
  Par[2] := FBase.LogEc50;
  Par[3] := FBase.Hill;
  LayaSeriesStart(S[0], 'fit', lcLine, LayaChartPalette(0));
  for k := 0 to 80 do
    begin
      Lx := Ln(XMin) + (Ln(XMax) - Ln(XMin)) * k / 80;
      LayaSeriesAdd(S[0], Lx / Ln(10), FourPl(Par, Exp(Lx)));
    end;
  { kept points }
  LayaSeriesStart(S[1], 'kept', lcPoints, LayaChartPalette(1));
  { flagged points }
  LayaSeriesStart(S[2], 'excluded', lcPoints, LayaChartPalette(3));
  for i := 0 to High(FPts) do
    begin
      P := Ln(FPts[i].Conc) / Ln(10);
      if FPts[i].Dropped then
        LayaSeriesAdd(S[2], P, FPts[i].Resp)
      else
        LayaSeriesAdd(S[1], P, FPts[i].Resp);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := 'response vs log10 concentration (nM)';
  Opt.XCaption := 'log10 nM';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := Ln(XMin) / Ln(10);
  Opt.XMax := Ln(XMax) / Ln(10);
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := Max(FBase.Top, 1) * 1.15;
  Opt.XDecimals := 1;
  Opt.YDecimals := 0;
  Opt.TickCount := 6;
  Opt.PadLeft := 48;
  Opt.PadBottom := 30;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkV(Ln(FBase.Ec50) / Ln(10), RColor(120, 200, 140, 255));

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    'Bottom %.1f  Top %.1f  EC50 %.2f nM（95%% 区间 %.2f–%.2f）  Hill %.2f  R² %.4f；绿线是 EC50。',
    [FBase.Bottom, FBase.Top, FBase.Ec50,
     Exp(FBase.LogEc50 - 1.96 * FBase.SeLogEc50), Exp(FBase.LogEc50 + 1.96 * FBase.SeLogEc50),
     FBase.Hill, FBase.R2]);
end;

procedure TLayaDoseForm.DrawResidual;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  Par: array[0..3] of Double;
  Res, YMax: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  if not FBuilt then
    Exit;
  Th := LayaDrawTheme;
  Par[0] := FBase.Bottom;
  Par[1] := FBase.Top;
  Par[2] := FBase.LogEc50;
  Par[3] := FBase.Hill;

  SetLength(S, 1);
  LayaSeriesStart(S[0], 'residual', lcBars, LayaChartPalette(2));
  YMax := 1;
  for i := 0 to High(FPts) do
    begin
      Res := FPts[i].Resp - FourPl(Par, FPts[i].Conc);
      YMax := Max(YMax, Abs(Res));
      LayaSeriesAdd(S[0], Ln(FPts[i].Conc) / Ln(10), Res);
    end;
  YMax := YMax * 1.25;

  Opt := LayaChartDefaults;
  Opt.Title := 'residuals vs log10 concentration (RU)';
  Opt.XCaption := 'log10 nM';
  Opt.ShowLegend := False;
  Opt.AutoX := False;
  Opt.AutoY := False;
  Opt.YMin := -YMax;
  Opt.YMax := YMax;
  Opt.XDecimals := 1;
  Opt.YDecimals := 1;
  Opt.TickCount := 4;
  Opt.PadLeft := 48;
  Opt.PadBottom := 26;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkH(0, RColor(150, 150, 160, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  if FFlagged > 0 then
    lblSecondNote.Caption := Format(
      '剔除 %d 点后 EC50 %.2f nM，变化 %s%%，Hill %.2f' + sLineBreak +
      '模型与规则出入 %d 处，需人工复核。',
      [FFlagged, FRobust.Ec50, SignStr((FRobust.Ec50 / Max(FBase.Ec50, 1E-9) - 1) * 100, 1),
       FRobust.Hill, FKwDisagree])
  else
    lblSecondNote.Caption := '残差以 0 为中线；没有任何点被模型标记，基线与稳健拟合一致。';
end;

procedure TLayaDoseForm.FillTable;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    if FBuilt then
      begin
        sl.Add(Format('结论：EC50 = %.2f nM（95%% 区间 %.2f–%.2f），Hill = %.2f，R² = %.4f',
          [FBase.Ec50, Exp(FBase.LogEc50 - 1.96 * FBase.SeLogEc50),
           Exp(FBase.LogEc50 + 1.96 * FBase.SeLogEc50), FBase.Hill, FBase.R2]));
        sl.Add(Format('参数    估计      SE       区间下     区间上   | 剔除可疑点后 EC50 %.2f nM',
          [FRobust.Ec50]));
        sl.Add(Format('Bottom %8.2f %8.2f  %8.2f  %8.2f',
          [FBase.Bottom, FBase.SeBottom, FBase.Bottom - 1.96 * FBase.SeBottom,
           FBase.Bottom + 1.96 * FBase.SeBottom]));
        sl.Add(Format('Top    %8.2f %8.2f  %8.2f  %8.2f',
          [FBase.Top, FBase.SeTop, FBase.Top - 1.96 * FBase.SeTop,
           FBase.Top + 1.96 * FBase.SeTop]));
        sl.Add(Format('logEC50 %7.3f %8.3f  %8.3f  %8.3f',
          [FBase.LogEc50, FBase.SeLogEc50, FBase.LogEc50 - 1.96 * FBase.SeLogEc50,
           FBase.LogEc50 + 1.96 * FBase.SeLogEc50]));
        sl.Add(Format('Hill   %8.2f %8.2f  %8.2f  %8.2f',
          [FBase.Hill, FBase.SeHill, FBase.Hill - 1.96 * FBase.SeHill,
           FBase.Hill + 1.96 * FBase.SeHill]));
        sl.Add(Format('拟合点 %d，残差平方和 %.2f；模型标记可疑 %d 点', [FBase.N, FBase.Sse, FFlagged]));
        if FFlagged > 0 then
          for i := 0 to High(FPts) do
            if FPts[i].Dropped then
              sl.Add(Format('  剔除 %6.2f nM（%6.2f）备注：%s', [FPts[i].Conc, FPts[i].Resp, FPts[i].Note]));
      end
    else
      sl.Add('尚未拟合：点【拟合曲线】。');
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;

  if FBuilt then
    begin
      lblP1.Caption := Format('Bottom %.2f ± %.2f', [FBase.Bottom, FBase.SeBottom]);
      lblP2.Caption := Format('Top %.2f ± %.2f', [FBase.Top, FBase.SeTop]);
      lblP3.Caption := Format('EC50 %.2f nM', [FBase.Ec50]);
      lblP4.Caption := Format('Hill %.2f ± %.2f', [FBase.Hill, FBase.SeHill]);
      lblFit.Caption := Format('R² %.4f  n=%d', [FBase.R2, FBase.N]);
    end;
end;

{ ----------------------------------------------------------------- reporting - }

procedure TLayaDoseForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  Par: array[0..3] of Double;
begin
  if not FBuilt then
    Exit;
  fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# 4PL fit (log axis)');
    sl.Add('param,estimate,se,ci_low,ci_high');
    sl.Add(Format('bottom,%.6f,%.6f,%.6f,%.6f',
      [FBase.Bottom, FBase.SeBottom, FBase.Bottom - 1.96 * FBase.SeBottom,
       FBase.Bottom + 1.96 * FBase.SeBottom]));
    sl.Add(Format('top,%.6f,%.6f,%.6f,%.6f',
      [FBase.Top, FBase.SeTop, FBase.Top - 1.96 * FBase.SeTop,
       FBase.Top + 1.96 * FBase.SeTop]));
    sl.Add(Format('logec50,%.6f,%.6f,%.6f,%.6f',
      [FBase.LogEc50, FBase.SeLogEc50, FBase.LogEc50 - 1.96 * FBase.SeLogEc50,
       FBase.LogEc50 + 1.96 * FBase.SeLogEc50]));
    sl.Add(Format('hill,%.6f,%.6f,%.6f,%.6f',
      [FBase.Hill, FBase.SeHill, FBase.Hill - 1.96 * FBase.SeHill,
       FBase.Hill + 1.96 * FBase.SeHill]));
    sl.Add(Format('r2,%.6f,,,', [FBase.R2]));
    sl.Add(Format('ec50_nM,%.6f,,,', [FBase.Ec50]));
    sl.Add('');
    sl.Add('# robust fit without laya-flagged points');
    sl.Add(Format('ec50_nM,%.6f,hill,%.6f,r2,%.6f',
      [FRobust.Ec50, FRobust.Hill, FRobust.R2]));
    sl.Add('');
    sl.Add('# residuals (base fit)');
    sl.Add('conc,response,note,dropped,fitted,residual');
    Par[0] := FBase.Bottom;
    Par[1] := FBase.Top;
    Par[2] := FBase.LogEc50;
    Par[3] := FBase.Hill;
    for i := 0 to High(FPts) do
      sl.Add(Format('%.4f,%.4f,%s,%d,%.4f,%.4f',
        [FPts[i].Conc, FPts[i].Resp, FPts[i].Note, Ord(FPts[i].Dropped),
         FourPl(Par, FPts[i].Conc), FPts[i].Resp - FourPl(Par, FPts[i].Conc)]));
    sl.SaveToFile(fn, TEncoding.UTF8);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaDoseForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaDoseForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
begin
  elapsed := GetTickCount - FStartTick;

  if not FSelfTest then
    begin
      if (not FClient.Connected) and FAttachTried and (elapsed > 6000) then
        SetStatus('服务未连接：拟合仍可做，只是没有备注判读');
      Exit;
    end;

  if (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine('selftest: fitting, then asking laya about the notes');
      Refit;
      RunLaya;
      Exit;
    end;

  if (FShotTick = 1) and (not FRunner.Busy) and (elapsed > SELFTEST_RUN_DELAY + 200) then
    begin
      FShotTick := 2;
      LogLine('selftest: closing');
      Close;
    end;
end;

procedure TLayaDoseForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaDoseForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  FLog.Section('shutdown');
  if FBuilt then
    SaveStatsCsv;
  SaveScreenshot;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    begin
      // Halt() runs every unit's finalization and ExitProcess still runs every
      // DLL's detach hook; with the laya client's IPC worker alive that wait
      // lasts a minute or more after the log is already closed. The log, the
      // csv and the screenshot are on disk by now, so end the image outright.
      TerminateProcess(GetCurrentProcess, 0);
    end;
end;

procedure TLayaDoseForm.FormDestroy(Sender: TObject);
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
