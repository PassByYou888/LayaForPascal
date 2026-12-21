unit _191_Laya_Survival_LCL_Frm;
// ============================================================================
//  _191_Laya_Survival_LCL - an oncology readout: Kaplan-Meier, median with its
//  confidence interval, log-rank, and a hazard ratio that is honest about being
//  unstratified.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_191_Laya_Survival (VCL).
//
//  Eighty patients, two arms, progression or death as the event, censoring at
//  last follow-up. The curve is a product-limit estimate, the median comes with
//  a Greenwood confidence interval, and the arm comparison is a log-rank test -
//  the three numbers a tumour board actually argues about.
//
//  The trap the demo is built around: ECOG performance status is a stratifying
//  factor and it lives in the nurse's free text, not in a coded field. laya reads
//  the note and decides "ECOG 2 or worse"; the window then shows the hazard ratio
//  inside each stratum, so the viewer can see how much of the apparent benefit is
//  a treatment effect and how much is a sicker arm. The headline log-rank stays
//  local; laya only supplies the stratum label, never the p value.
//
//  Files, all next to the exe:
//      <exe>_service.json / <exe>_data.csv / <exe>_run.log / <exe>_stats.csv
//      <exe>_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest  attach, analyse, audit, screenshot, close
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Stat, Laya.Chart,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  { One follow-up record. Arm 1 = A (experimental), 0 = B (control).
    Event 1 = progression or death, 0 = censored at last follow-up.
    Ecog is the human coding used for stratification. }
  TSurvRow = record
    Id: Integer;
    Arm: Integer;
    Months: Double;
    Event: Integer;
    Ecog: Integer;
    Note: string;
  end;

  { One arm's product-limit estimate plus the numbers the table quotes. }
  TArmFit = record
    Ready: Boolean;
    N, Events: Integer;
    Median, Lo, Hi: Double;
    S6, S12: Double;
    StepT, StepS, StepSE, StepAtRisk: TDoubleArray;
  end;

  { One stratum: the log-rank inside it, plus its hazard ratio. }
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
    FServiceReady: Boolean;
    FAttachTried: Boolean;
    FShotTick: Integer;
    FStartTick: QWord;
    FRunDoneTick: QWord;
    FRunner: TLayaRunner;
    FRows: array of TSurvRow;
    FRendered: Boolean;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBuilt: Boolean;
    FArm: array [0 .. 1] of TArmFit;
    FHR, FHRLo, FHRHi, FChi2, FPValue: Double;
    FStratHuman: array [0 .. 1] of TStratFit;
    FStratLaya: array [0 .. 1] of TStratFit;
    FLayaEcog: array of Integer;
    FLayaAsked, FLayaAgree, FLayaTP, FLayaFP, FLayaFN: Integer;
    FRemarkIndex: array of Integer;
    FTableAsked: Integer;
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
    function FitStratum(const ALabel: string; EcogHi: Boolean;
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

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  AUDIT_MIN_WIDTH = 1100;

  { Four distinct nurse notes; all eighty rows point at one of them. The text is
    the stratifying information the model has to read, so it is reproduced as
    written - the demo is about reading free text, not about tidy codes. }
  NOTE_ECOG2 = '初诊 ECOG 2，日间卧床时间超过一半，需人协助起居';
  NOTE_ECOG1 = '初诊 ECOG 1，生活自理，可从事轻度活动';
  NOTE_ECOG0 = '初诊 ECOG 0，活动完全正常';

  { The author's eighty patients, embedded so a copied exe reproduces the
    published curves without the source tree. Format:
      id|arm|months|event|ecog|note }
  STARTER: array [0 .. 79] of string = (
    '1|A|6.0|1|2|' + NOTE_ECOG2,
    '2|B|4.7|1|2|' + NOTE_ECOG2,
    '3|A|22.8|1|2|' + NOTE_ECOG2,
    '4|B|24.4|1|1|' + NOTE_ECOG1,
    '5|A|0.0|1|1|' + NOTE_ECOG1,
    '6|B|15.2|1|0|' + NOTE_ECOG0,
    '7|A|22.9|1|1|' + NOTE_ECOG1,
    '8|B|3.8|1|1|' + NOTE_ECOG1,
    '9|A|2.4|1|2|' + NOTE_ECOG2,
    '10|B|9.1|1|1|' + NOTE_ECOG1,
    '11|A|5.7|1|2|' + NOTE_ECOG2,
    '12|B|0.1|1|0|' + NOTE_ECOG0,
    '13|A|0.8|1|2|' + NOTE_ECOG2,
    '14|B|28.2|0|0|' + NOTE_ECOG0,
    '15|A|20.5|1|0|' + NOTE_ECOG0,
    '16|B|1.3|1|2|' + NOTE_ECOG2,
    '17|A|26.1|1|0|' + NOTE_ECOG0,
    '18|B|30.9|0|0|' + NOTE_ECOG0,
    '19|A|32.0|0|1|' + NOTE_ECOG1,
    '20|B|3.3|1|0|' + NOTE_ECOG0,
    '21|A|31.3|0|0|' + NOTE_ECOG0,
    '22|B|4.4|1|2|' + NOTE_ECOG2,
    '23|A|32.1|0|0|' + NOTE_ECOG0,
    '24|B|6.0|1|0|' + NOTE_ECOG0,
    '25|A|31.1|0|0|' + NOTE_ECOG0,
    '26|B|14.7|1|1|' + NOTE_ECOG1,
    '27|A|9.6|1|2|' + NOTE_ECOG2,
    '28|B|16.4|1|2|' + NOTE_ECOG2,
    '29|A|31.5|0|0|' + NOTE_ECOG0,
    '30|B|10.5|1|1|' + NOTE_ECOG1,
    '31|A|30.2|0|1|' + NOTE_ECOG1,
    '32|B|4.3|1|0|' + NOTE_ECOG0,
    '33|A|6.7|1|2|' + NOTE_ECOG2,
    '34|B|2.9|1|2|' + NOTE_ECOG2,
    '35|A|3.4|1|2|' + NOTE_ECOG2,
    '36|B|14.0|1|0|' + NOTE_ECOG0,
    '37|A|29.5|0|1|' + NOTE_ECOG1,
    '38|B|0.6|1|1|' + NOTE_ECOG1,
    '39|A|10.2|1|2|' + NOTE_ECOG2,
    '40|B|15.0|1|1|' + NOTE_ECOG1,
    '41|A|22.5|1|0|' + NOTE_ECOG0,
    '42|B|23.1|1|2|' + NOTE_ECOG2,
    '43|A|19.6|1|2|' + NOTE_ECOG2,
    '44|B|10.3|1|1|' + NOTE_ECOG1,
    '45|A|10.4|1|2|' + NOTE_ECOG2,
    '46|B|16.6|1|0|' + NOTE_ECOG0,
    '47|A|29.4|0|1|' + NOTE_ECOG1,
    '48|B|0.5|1|1|' + NOTE_ECOG1,
    '49|A|4.6|1|2|' + NOTE_ECOG2,
    '50|B|6.8|1|1|' + NOTE_ECOG1,
    '51|A|1.7|1|2|' + NOTE_ECOG2,
    '52|B|17.1|1|1|' + NOTE_ECOG1,
    '53|A|27.4|0|1|' + NOTE_ECOG1,
    '54|B|11.3|1|1|' + NOTE_ECOG1,
    '55|A|20.9|1|2|' + NOTE_ECOG2,
    '56|B|1.3|1|1|' + NOTE_ECOG1,
    '57|A|10.7|1|2|' + NOTE_ECOG2,
    '58|B|4.7|1|2|' + NOTE_ECOG2,
    '59|A|8.5|1|2|' + NOTE_ECOG2,
    '60|B|20.4|1|0|' + NOTE_ECOG0,
    '61|A|23.1|1|1|' + NOTE_ECOG1,
    '62|B|14.5|1|0|' + NOTE_ECOG0,
    '63|A|2.8|1|2|' + NOTE_ECOG2,
    '64|B|16.1|1|1|' + NOTE_ECOG1,
    '65|A|20.2|1|2|' + NOTE_ECOG2,
    '66|B|21.7|1|1|' + NOTE_ECOG1,
    '67|A|16.1|1|0|' + NOTE_ECOG0,
    '68|B|19.4|1|1|' + NOTE_ECOG1,
    '69|A|28.0|0|0|' + NOTE_ECOG0,
    '70|B|0.8|1|1|' + NOTE_ECOG1,
    '71|A|25.1|1|0|' + NOTE_ECOG0,
    '72|B|3.2|1|1|' + NOTE_ECOG1,
    '73|A|16.1|1|2|' + NOTE_ECOG2,
    '74|B|1.8|1|1|' + NOTE_ECOG1,
    '75|A|2.4|1|2|' + NOTE_ECOG2,
    '76|B|31.2|0|1|' + NOTE_ECOG1,
    '77|A|30.9|1|0|' + NOTE_ECOG0,
    '78|B|12.9|1|1|' + NOTE_ECOG1,
    '79|A|9.4|1|2|' + NOTE_ECOG2,
    '80|B|16.0|1|1|' + NOTE_ECOG1);

{ The VCL side wrote its csv through TStringList.SaveToFile, which on this
  payload lands as UTF-8 without a BOM (the survivor table holds no CJK text).
  Matching byte for byte keeps the A/B hash check meaningful. }
function WriteTextNoBom(const FileName, Text: string): Boolean;
var
  fs: TFileStream;
  s: RawByteString;
begin
  Result := False;
  s := UTF8Encode(Text);
  try
    fs := TFileStream.Create(FileName, fmCreate);
    try
      if Length(s) > 0 then
        fs.WriteBuffer(Pointer(s)^, Length(s));
    finally
      fs.Free;
    end;
    Result := True;
  except
    Result := False;
  end;
end;

function Field2(const Parts: array of string; Index: Integer): string;
begin
  if Index <= High(Parts) then
    Result := Trim(Parts[Index])
  else
    Result := '';
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaSurvForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FBuilt := False;
  FTableAsked := -1;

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

  FStartTick := GetTickCount64;
  FShotTick := 0;
  btnRun.Enabled := False;
  btnConnect.Enabled := False;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 250;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
end;

{ Read the follow-up file. Format: id|arm|months|event|ecog|note }
procedure TLayaSurvForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;

  procedure AddRow(const S: string);
  var
    f: array of string;
    n: Integer;
    armTxt: string;
  begin
    f := S.Split(['|']);
    n := Length(FRows);
    SetLength(FRows, n + 1);
    FRows[n].Id := StrToIntDef(Field2(f, 0), n + 1);
    armTxt := UpperCase(Field2(f, 1));
    if armTxt = 'A' then
      FRows[n].Arm := 1
    else
      FRows[n].Arm := 0;
    FRows[n].Months := StrToFloatDef(Field2(f, 2), 0);
    FRows[n].Event := StrToIntDef(Field2(f, 3), 1);
    FRows[n].Ecog := StrToIntDef(Field2(f, 4), 0);
    FRows[n].Note := Field2(f, 5);
  end;

begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      // Keep the demo runnable after the exe is copied to a bare folder.
      sl := TStringList.Create;
      try
        sl.Add('# id|arm|months|event|ecog|note');
        sl.Add('# arm A = experimental, B = control; event 1 = progression or death, 0 = censored');
        sl.Add('# ecog 0/1 = self-caring, 2 = in bed more than half the day (stratifying factor)');
        for i := Low(STARTER) to High(STARTER) do
          sl.Add(STARTER[i]);
        WriteTextNoBom(fn, sl.Text);
      finally
        sl.Free;
      end;
      FLog.Write_('data       : starter file written to ' + ExtractFileName(fn));
    end;

  sl := TStringList.Create;
  try
    sl.Text := LayaReadTextFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then
          Continue;
        if Length(line.Split(['|'])) < 5 then
          Continue;
        AddRow(line);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d patients from %s',
    [Length(FRows), ExtractFileName(fn)]));

  mmoData.Lines.BeginUpdate;
  try
    mmoData.Lines.Clear;
    mmoData.Lines.Add(Format('共 %d 例（A 组试验 / B 组对照），事件 = 进展或死亡', [Length(FRows)]));
    for i := 0 to High(FRows) do
      begin
        if FRows[i].Arm = 1 then
          line := 'A'
        else
          line := 'B';
        if FRows[i].Event = 1 then
          line := Format('%2d %s %5.1f月 事件 ECOG%d', [FRows[i].Id, line, FRows[i].Months,
            FRows[i].Ecog])
        else
          line := Format('%2d %s %5.1f月 删失 ECOG%d', [FRows[i].Id, line, FRows[i].Months,
            FRows[i].Ecog]);
        mmoData.Lines.Add(line);
      end;
  finally
    mmoData.Lines.EndUpdate;
  end;
end;

procedure TLayaSurvForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // LCL has no EM_LINESCROLL; parking the caret at the end scrolls it there.
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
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

  FAttachTick := GetTickCount64;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(@AttachWork, @AttachDone);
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
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount64 - FAttachTick, FAttachMsg.Text]));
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
      // No bye: an emptied caller table starts the service's idle shutdown.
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

{ Step function lookup: the survival in force at month T. }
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

{ The log-rank inside one ECOG stratum, using the human coding. }
function TLayaSurvForm.FitStratum(const ALabel: string; EcogHi: Boolean;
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
  F.Label_ := ALabel;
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
  // A stratum with six patients or fewer, or fewer than three events, cannot
  // support a log-rank; say so instead of printing a number from noise.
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

  // Arm 1 is A (experimental), arm 0 is B (control); the table quotes A first.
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
  // Saving here as well as on close means the csv exists even if the window is
  // killed; the payload is identical because nothing changes in between.
  SaveStatsCsv;
  SetStatus(Format('统计完成：中位生存 A %.1f / B %.1f 月，HR %.2f [%.2f, %.2f]，log-rank p=%.4f',
    [FArm[1].Median, FArm[0].Median, FHR, FHRLo, FHRHi, FPValue]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount64;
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
  FRunner.Start(@EvalWork, @EvalDone);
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
  uniqTxt: array of Integer;
  HumanHi, LayaHi: Boolean;
  noulYes: Boolean;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  // Default to the human coding, so a failed batch degrades to "no opinion"
  // instead of silently re-labelling every patient as fit.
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
        SetLength(uniqTxt, FBatch.Count);
        for i := 0 to High(uniqTxt) do
          uniqTxt[i] := -1;
        for i := 0 to FBatch.Count - 1 do
          begin
            res := FBatch.Item(i);
            if not res.Ok then
              Continue;
            a := res.Answer('ecog2');
            if not a.HasNoul then
              Continue;
            noulYes := a.Noul >= 0.5;
            // 2 = "ECOG 2 or worse" per the model, 1 = fitter than that.
            if noulYes then
              uniqTxt[i] := 2
            else
              uniqTxt[i] := 1;
          end;
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniqTxt)) and (uniqTxt[idx] >= 0) then
              begin
                FLayaEcog[i] := uniqTxt[idx];
                Inc(FLayaAsked);
                HumanHi := FRows[i].Ecog >= 2;
                LayaHi := FLayaEcog[i] >= 2;
                if LayaHi = HumanHi then
                  Inc(FLayaAgree);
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
        FRunDoneTick := GetTickCount64;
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
  // A step series keeps the flat stretches flat: nothing changes between events.
  LayaSeriesStart(S[0], 'A experimental', lcStep, LayaChartPalette(0));
  if FArm[1].Ready then
    for k := 0 to High(FArm[1].StepT) do
      LayaSeriesAdd(S[0], FArm[1].StepT[k], FArm[1].StepS[k]);
  LayaSeriesStart(S[1], 'B control', lcStep, LayaChartPalette(1));
  if FArm[0].Ready then
    for k := 0 to High(FArm[0].StepT) do
      LayaSeriesAdd(S[1], FArm[0].StepT[k], FArm[0].StepS[k]);

  Opt := LayaChartDefaults;
  Opt.Title := 'Kaplan-Meier 曲线（进展或死亡）';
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
    // In LCL a TImage has no backing surface: hand it a bitmap, not the canvas.
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;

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
  // A forest plot needs the interval to run along the value axis: lcHRange puts
  // X = low, Y2 = high on the x axis and the row index on y. lcPoints then drops
  // the point estimate in the same slot.
  LayaSeriesStart(S[0], 'HR (95% CI)', lcHRange, LayaChartPalette(3));
  LayaSeriesStart(S[1], 'estimate', lcPoints, RColor(232, 176, 96, 255));
  LayaSeriesAddHRange(S[0], 1, FHRLo, FHRHi);
  LayaSeriesAdd(S[1], FHR, 1);
  if FStratHuman[0].Ready then
    begin
      LayaSeriesAddHRange(S[0], 2, FStratHuman[0].HRLo, FStratHuman[0].HRHi);
      LayaSeriesAdd(S[1], FStratHuman[0].HR, 2);
    end;
  if FStratHuman[1].Ready then
    begin
      LayaSeriesAddHRange(S[0], 3, FStratHuman[1].HRLo, FStratHuman[1].HRHi);
      LayaSeriesAdd(S[1], FStratHuman[1].HR, 3);
    end;
  if FStratLaya[0].Ready then
    begin
      LayaSeriesAddHRange(S[0], 4, FStratLaya[0].HRLo, FStratLaya[0].HRHi);
      LayaSeriesAdd(S[1], FStratLaya[0].HR, 4);
    end;
  if FStratLaya[1].Ready then
    begin
      LayaSeriesAddHRange(S[0], 5, FStratLaya[1].HRLo, FStratLaya[1].HRHi);
      LayaSeriesAdd(S[1], FStratLaya[1].HR, 5);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := '分层风险比（A 组 vs B 组）';
  Opt.XCaption := '风险比（A vs B）';
  Opt.YCaption := 'comparison';
  // The VCL original used X 0.5..5.5 and Y 0..3, which silently clipped three
  // of the five intervals (the whole-cohort CI starts at 0.33, the ECOG 0-1 CI
  // is 0.12..0.43 - entirely left of the axis) and pushed the two laya rows off
  // the top. Chart the data that exists: HR on a 0..3 axis, one slot per row.
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 3;
  Opt.AutoY := False;
  Opt.YMin := 0.5;
  Opt.YMax := 5.5;
  Opt.XDecimals := 1;
  Opt.YDecimals := 0;
  Opt.TickCount := 4;
  Opt.PadLeft := 44;
  Opt.PadBottom := 24;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkV(1.0, RColor(150, 160, 172, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;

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
      begin
        Result := '样本不足';
        Exit;
      end;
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
    sl.Add(Format('  Cox 风险比（A vs B） = %.2f，95%%CI %.2f - %.2f', [FHR, FHRLo, FHRHi]));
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
    FTableAsked := FLayaAsked;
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
  if not FBuilt then
    Exit;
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
    WriteTextNoBom(fn, sl.Text);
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
  elapsed: QWord;
begin
  FRunner.Tick;
  elapsed := GetTickCount64 - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if not FSelfTest then
    Exit;

  if FServiceReady and (FShotTick = 0) and (elapsed >= SELFTEST_RUN_DELAY) and
     (not FRunner.Busy) then
    begin
      FShotTick := 1;
      LogLine('selftest: running survival analysis');
      RunStats;
      RunLaya;
      Exit;
    end;

  if (FShotTick = 0) and (not FServiceReady) and FAttachTried and
     (not FRunner.Busy) and (elapsed >= ATTACH_GIVE_UP_MS) then
    begin
      FShotTick := 3;
      LogLine('selftest: service not running, closing');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
      Exit;
    end;

  if (FShotTick = 2) and (GetTickCount64 - FRunDoneTick >= SELFTEST_SETTLE) and
     (not FRunner.Busy) then
    begin
      FShotTick := 3;
      LogLine('selftest: audit, capture, close');
      LayaAuditLayout(Self, FBaseName, AUDIT_MIN_WIDTH);
      Close;
    end;
end;

procedure TLayaSurvForm.FormResize(Sender: TObject);
begin
  // Charts are rasters sized to their TImage; a new width needs a repaint.
  if FRendered and (not FRunner.Busy) then
    RenderAll;
end;

procedure TLayaSurvForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
    begin
      LogLine('leaving without bye (service keeps its idle grace)');
      FClient.Disconnect;
    end;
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
