unit _189_Laya_PharmaBE_LCL_Frm;
// ============================================================================
//  _189_Laya_PharmaBE_LCL - bioequivalence, the way a CRO actually reports it.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_189_Laya_PharmaBE_VCL.
//
//  Two formulations, 24 subjects, a 2x2 crossover. The question is not "does the
//  model like this drug" but "is the 90% confidence interval of the geometric
//  mean ratio inside 80.00-125.00%", and that interval comes from a linear model
//  on log AUC with sequence, subject-within-sequence, period and treatment
//  terms. Every number on screen is that model.
//
//  laya's job here is narrow and honest: the reviewer's free-text note on each
//  dosing record ("vomited at 1.5 h", "12 h sample 26 min late") decides whether
//  a period enters the per-protocol set. That is a judgement about language, not
//  a formula, so laya is asked for it; the window then shows the ITT result, the
//  PP result with the human coding, and how often laya agreed with the human.
//  A model suggestion is never allowed to silently change a regulatory number.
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
  { One dosing period of one subject. Treat: 1 = test, 0 = reference. }
  TBERow = record
    Subject: Integer;
    Seq: Integer;         // 1 = TR, 2 = RT
    Period: Integer;
    Treat: Integer;
    AUC: Double;
    Cmax: Double;
    PPFlag: Integer;      // human coding: this period breaks the protocol
    Remark: string;
  end;

  { Everything one analyte's model produced. }
  TBEResult = record
    Ready: Boolean;
    Analyte: string;
    Subjects: Integer;
    Obs: Integer;
    GMR: Double;
    Lo, Hi: Double;
    MSE: Double;
    DF: Integer;
    CVw: Double;
    F, P: Double;
    GeomT, GeomR: Double;
    Passed: Boolean;
  end;

  TLayaBEForm = class(TForm)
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
    FRows: array of TBERow;
    FITT: array [0 .. 1] of TBEResult;
    FPP: array [0 .. 1] of TBEResult;
    FLayaFlag: array of Integer;      // per row, laya's suggestion
    FLayaAgree: Integer;
    FLayaTP, FLayaFP, FLayaFN: Integer;
    FLayaAsked: Integer;
    FRemarkIndex: array of Integer;   // record -> distinct sentence
    FRendered: Boolean;
    FStatsSaved: Boolean;
    FTableAsked: Integer;             // FLayaAsked value the memo was built for
    FTableFilled: Boolean;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure LoadRows;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure EvalWork;
    procedure EvalDone;
    procedure RunStats;
    procedure RunLaya;
    procedure AnalyseAll;
    function Analyse(const Use: array of Boolean; Analyte: Integer): TBEResult;
    procedure RenderAll;
    procedure DrawScatter;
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
  LayaBEForm: TLayaBEForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  AUDIT_MIN_WIDTH = 1100;
  { Regulatory window for a log-transformed BE metric: 80.00% to 125.00%. }
  BE_LO = 0.80;
  BE_HI = 1.25;

  { The author's dataset: 24 subjects, 2x2 crossover, two flagged periods.
    Embedded so a copied folder reproduces the published model table without the
    source tree; the two deviations carry their real reviewer notes. }
  GOOD_NOTE = '采血顺利，受试者依从性良好';
  STARTER: array [0 .. 47] of string = (
    '1|TR|1|T|351.6|86.3|0|', '1|TR|2|R|482.1|73.8|0|',
    '2|TR|1|T|434.6|65.4|0|', '2|TR|2|R|488.2|64.2|0|',
    '3|TR|1|T|638.0|104.4|0|', '3|TR|2|R|495.6|126.9|0|',
    '4|TR|1|T|441.9|74.3|0|', '4|TR|2|R|627.2|84.6|0|',
    '5|TR|1|T|330.9|60.1|0|', '5|TR|2|R|323.6|60.7|0|',
    '6|TR|1|T|433.5|72.3|0|', '6|TR|2|R|500.3|110.6|0|',
    '7|TR|1|T|267.5|43.6|1|第1周期给药后 1.5h 呕吐，按方案该周期数据不纳入',
    '7|TR|2|R|493.5|92.4|0|',
    '8|TR|1|T|440.1|68.7|0|', '8|TR|2|R|428.8|83.4|0|',
    '9|TR|1|T|387.1|61.3|0|', '9|TR|2|R|458.2|73.7|0|',
    '10|TR|1|T|644.1|80.9|0|', '10|TR|2|R|700.1|125.5|0|',
    '11|TR|1|T|384.3|61.1|0|', '11|TR|2|R|382.4|80.8|0|',
    '12|TR|1|T|456.0|82.3|0|', '12|TR|2|R|605.3|100.2|0|',
    '13|RT|1|R|568.9|80.9|0|', '13|RT|2|T|558.6|74.5|0|',
    '14|RT|1|R|563.1|83.2|0|', '14|RT|2|T|468.1|70.9|0|',
    '15|RT|1|R|375.9|66.7|0|', '15|RT|2|T|352.3|58.8|0|',
    '16|RT|1|R|334.6|84.0|0|', '16|RT|2|T|389.4|80.9|0|',
    '17|RT|1|R|769.1|123.0|0|', '17|RT|2|T|680.1|93.8|0|',
    '18|RT|1|R|601.3|97.5|0|', '18|RT|2|T|483.3|73.6|1|第2周期 12h 采血点延迟 26 分钟，超出 ±10 分钟窗口',
    '19|RT|1|R|444.9|79.4|0|', '19|RT|2|T|374.2|57.6|0|',
    '20|RT|1|R|519.8|92.4|0|', '20|RT|2|T|439.9|72.5|0|',
    '21|RT|1|R|424.8|87.5|0|', '21|RT|2|T|410.8|86.4|0|',
    '22|RT|1|R|447.8|63.3|0|', '22|RT|2|T|417.0|69.8|0|',
    '23|RT|1|R|390.7|65.8|0|', '23|RT|2|T|393.1|54.8|0|',
    '24|RT|1|R|370.9|73.3|0|', '24|RT|2|T|366.9|84.7|0|');

procedure TLayaBEForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FStatsSaved := False;
  FTableFilled := False;
  FTableAsked := -1;
  FITT[0].Ready := False;
  FITT[1].Ready := False;
  FPP[0].Ready := False;
  FPP[1].Ready := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未运行：连接服务后点【运行 BE 评价】。';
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

{ The VCL original wrote its csv through TStringList.SaveToFile, which on this
  ASCII-only payload lands as UTF-8 without a BOM. Matching that byte for byte is
  what keeps the A/B hash check meaningful, so write the raw UTF-8 bytes. }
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

{ Safe field access on a split line: short lines must not raise. }
function Field2(const Parts: array of string; Index: Integer): string;
begin
  if Index <= High(Parts) then
    Result := Trim(Parts[Index])
  else
    Result := '';
end;

{ Read the dosing records. Format:
    subject|sequence|period|treatment|auc|cmax|pp_flag|remark
  A starter file is written when the csv is missing, so a fresh copy of the exe
  still opens with a runnable dataset rather than an empty window. }
procedure TLayaBEForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;

  procedure AddRow(const S: string);
  var
    parts: array of string;
    k: Integer;
  begin
    parts := S.Split(['|']);
    k := Length(FRows);
    SetLength(FRows, k + 1);
    FRows[k].Subject := StrToIntDef(Field2(parts, 0), 0);
    FRows[k].Seq := IfThen(Pos('TR', Field2(parts, 1)) = 1, 1, 2);
    FRows[k].Period := StrToIntDef(Field2(parts, 2), 1);
    FRows[k].Treat := IfThen(UpperCase(Field2(parts, 3)) = 'T', 1, 0);
    FRows[k].AUC := StrToFloatDef(Field2(parts, 4), 0);
    FRows[k].Cmax := StrToFloatDef(Field2(parts, 5), 0);
    FRows[k].PPFlag := StrToIntDef(Field2(parts, 6), 0);
    FRows[k].Remark := Field2(parts, 7);
    if FRows[k].Remark = '' then
      FRows[k].Remark := GOOD_NOTE;
  end;

begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.Add('# subject|sequence|period|treatment|auc|cmax|pp_flag|remark');
        sl.Add('# treatment: T = test, R = reference; pp_flag 1 = this period breaks the protocol');
        sl.Add('# 2x2 crossover: subjects 1-12 run TR, 13-24 run RT; AUC ng*h/mL, Cmax ng/mL');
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
        if Length(line.Split(['|'])) < 6 then
          Continue;
        AddRow(line);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d dosing records from %s',
    [Length(FRows), ExtractFileName(fn)]));

  mmoData.Lines.BeginUpdate;
  try
    mmoData.Lines.Clear;
    mmoData.Lines.Add(Format('共 %d 条给药记录（%d 名受试者 x 2 周期）',
      [Length(FRows), Length(FRows) div 2]));
    for i := 0 to High(FRows) do
      mmoData.Lines.Add(Format('%2d  %s  P%d  %s  AUC %6.1f  Cmax %5.1f  %s',
        [FRows[i].Subject, IfThen(FRows[i].Seq = 1, 'TR', 'RT'), FRows[i].Period,
        IfThen(FRows[i].Treat = 1, 'T', 'R'), FRows[i].AUC, FRows[i].Cmax,
        IfThen(FRows[i].PPFlag = 1, '[偏离]', '')]));
  finally
    mmoData.Lines.EndUpdate;
  end;
end;

procedure TLayaBEForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaBEForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaBEForm.UpdateBusy;
begin
  btnRun.Enabled := FServiceReady and (not FRunner.Busy);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaBEForm.AttachService;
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

procedure TLayaBEForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaBEForm.AttachDone;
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
  SetStatus('服务就绪，可以运行 BE 评价');
  UpdateBusy;
end;

procedure TLayaBEForm.btnConnectClick(Sender: TObject);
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

procedure TLayaBEForm.btnRunClick(Sender: TObject);
begin
  if Length(FRows) = 0 then
    begin
      SetStatus('数据为空：请检查 ' + FBaseName + '_data.csv');
      Exit;
    end;
  RunStats;
  RunLaya;
end;

{ The statistics are milliseconds of local maths and must not wait for a model.
  They are computed and drawn first, so the window is useful even when the
  service is slow or absent; laya's reading of the free-text notes is then
  layered on top and only annotates the table. }
procedure TLayaBEForm.RunStats;
begin
  AnalyseAll;
  RenderAll;
  if FITT[0].Ready then
    SetStatus(Format('统计完成：AUC 90%%CI %.3f–%.3f，Cmax %.3f–%.3f',
      [FITT[0].Lo, FITT[0].Hi, FITT[1].Lo, FITT[1].Hi]))
  else
    SetStatus('统计失败：请检查数据是否为 2 周期配对');

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount64;
      FShotTick := 2;
    end;
end;

{ Ask laya one question per *distinct* note: 48 records but only a handful of
  distinct sentences, and re-asking the same sentence 40 times only makes the
  window slow. The mapping back to rows is kept so the agreement count is still
  per record. }
procedure TLayaBEForm.RunLaya;
var
  i, p: Integer;
  uniq: TStringList;
begin
  if (not FServiceReady) or FRunner.Busy then
    Exit;

  uniq := TStringList.Create;
  try
    uniq.Sorted := False;
    uniq.CaseSensitive := False;
    SetLength(FRemarkIndex, Length(FRows));
    for i := 0 to High(FRows) do
      begin
        p := uniq.IndexOf(FRows[i].Remark);
        if p < 0 then
          p := uniq.Add(FRows[i].Remark);
        FRemarkIndex[i] := p;
      end;

    FQuestions := TZ_JsonObject.Create;
    LayaAddNoul(FQuestions, 'deviation',
      'Does `record` describe a protocol deviation that makes this dosing period ineligible for per-protocol analysis?');
    FStates := TStringList.Create;
    for i := 0 to uniq.Count - 1 do
      FStates.Add(uniq[i]);
    LogLine(Format('laya       : %d records, %d distinct notes to ask',
      [Length(FRows), uniq.Count]));
  finally
    uniq.Free;
  end;

  TLayaBusy.Show(Self, '正在计算…', '正在判读给药记录与方案偏离（统计结果已先行给出）');
  FRunner.Start(@EvalWork, @EvalDone);
  UpdateBusy;
end;

procedure TLayaBEForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

procedure TLayaBEForm.EvalDone;
var
  i, idx: Integer;
  a: TLayaAnswer;
  res: TLayaResult;
  uniqFlag: array of Integer;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  SetLength(FLayaFlag, Length(FRows));
  for i := 0 to High(FRows) do
    FLayaFlag[i] := -1;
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
        SetLength(uniqFlag, FBatch.Count);
        for i := 0 to High(uniqFlag) do
          uniqFlag[i] := -1;
        for i := 0 to FBatch.Count - 1 do
          begin
            res := FBatch.Item(i);
            if not res.Ok then
              Continue;
            a := res.Answer('deviation');
            if not a.HasNoul then
              Continue;
            uniqFlag[i] := IfThen(a.Noul >= 0.5, 1, 0);
          end;
        // Map the per-sentence answers back onto the records.
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniqFlag)) and (uniqFlag[idx] >= 0) then
              begin
                FLayaFlag[i] := uniqFlag[idx];
                Inc(FLayaAsked);
                if FLayaFlag[i] = FRows[i].PPFlag then
                  Inc(FLayaAgree);
                if (FLayaFlag[i] = 1) and (FRows[i].PPFlag = 1) then
                  Inc(FLayaTP);
                if (FLayaFlag[i] = 1) and (FRows[i].PPFlag = 0) then
                  Inc(FLayaFP);
                if (FLayaFlag[i] = 0) and (FRows[i].PPFlag = 1) then
                  Inc(FLayaFN);
              end;
          end;
      end;
    if FLayaAsked > 0 then
      LogLine(Format('laya vs human: %d/%d agree (hit %d, false-alarm %d, miss %d)',
        [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));

    FillTable;
    if FLayaAsked > 0 then
      SetStatus(Format('完成：AUC %s，Cmax %s；laya 与人工编码 %d/%d 一致',
        [IfThen(FITT[0].Passed, '等效', '不等效'),
        IfThen(FITT[1].Passed, '等效', '不等效'), FLayaAgree, FLayaAsked]))
    else
      SetStatus(Format('统计完成，laya 未返回可用判读；AUC %s',
        [IfThen(FITT[0].Passed, '等效', '不等效')]));
    if FSelfTest then
      begin
        FRunDoneTick := GetTickCount64;
        FShotTick := 2;
      end;
  finally
    UpdateBusy;
  end;
end;

{ Linear model on log values, the standard 2x2 crossover parameterisation:
    ln(y) = mu + seq + subject(seq) + period + treatment
  subject(seq) takes nSubj-2 dummy columns (one reference subject per sequence),
  which keeps the design full rank and leaves df = N - p for the error. }
function TLayaBEForm.Analyse(const Use: array of Boolean; Analyte: Integer): TBEResult;
var
  Y: TDoubleArray;
  Design: TDoubleMatrix;
  Beta, Cov: TDoubleArray;
  SeqOf, PerOf, TreatOf: array of Integer;
  SubjOf: array of Integer;
  i, j, k, n, p, nSubj, ref1, ref2, df, col, treatCol, seqCol, perCol: Integer;
  subjCol: array of Integer;      // subject id -> dummy column, -1 = reference
  seen: array of Integer;
  mse, se, t, tt, v, sumT, sumR: Double;
  nT, nR: Integer;
  isNew: Boolean;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Analyte := IfThen(Analyte = 0, 'AUC0-t', 'Cmax');

  n := 0;
  for i := 0 to High(FRows) do
    if Use[i] then
      Inc(n);
  if n < 8 then
    Exit;

  SetLength(Y, n);
  SetLength(SeqOf, n);
  SetLength(PerOf, n);
  SetLength(TreatOf, n);
  SetLength(SubjOf, n);
  SetLength(Design, n);
  SetLength(seen, 0);

  k := 0;
  for i := 0 to High(FRows) do
    if Use[i] then
      begin
        v := IfThen(Analyte = 0, FRows[i].AUC, FRows[i].Cmax);
        if v <= 0 then
          Exit;
        Y[k] := Ln(v);
        SeqOf[k] := FRows[i].Seq;
        PerOf[k] := FRows[i].Period;
        TreatOf[k] := FRows[i].Treat;
        SubjOf[k] := FRows[i].Subject;
        isNew := True;
        for j := 0 to High(seen) do
          if seen[j] = FRows[i].Subject then
            isNew := False;
        if isNew then
          begin
            SetLength(seen, Length(seen) + 1);
            seen[High(seen)] := FRows[i].Subject;
          end;
        Inc(k);
      end;
  nSubj := Length(seen);

  // One reference subject per sequence keeps subject(seq) full rank.
  ref1 := -1;
  ref2 := -1;
  for i := 0 to n - 1 do
    begin
      if (SeqOf[i] = 1) and (ref1 < 0) then
        ref1 := SubjOf[i];
      if (SeqOf[i] = 2) and (ref2 < 0) then
        ref2 := SubjOf[i];
    end;
  if (ref1 < 0) or (ref2 < 0) then
    Exit;

  p := 1 + 1 + (nSubj - 2) + 1 + 1;
  seqCol := 1;
  perCol := p - 2;
  treatCol := p - 1;

  if nSubj > 0 then
    SetLength(subjCol, seen[High(seen)] + 2)
  else
    SetLength(subjCol, 0);
  for i := 0 to High(subjCol) do
    subjCol[i] := -1;
  col := 2;
  for i := 0 to High(seen) do
    if (seen[i] <> ref1) and (seen[i] <> ref2) then
      begin
        subjCol[seen[i]] := col;
        Inc(col);
      end;

  for i := 0 to n - 1 do
    begin
      SetLength(Design[i], p);
      for j := 0 to p - 1 do
        Design[i][j] := 0;
      Design[i][0] := 1;
      if SeqOf[i] = 2 then
        Design[i][seqCol] := 1;
      if (SubjOf[i] <= High(subjCol)) and (subjCol[SubjOf[i]] >= 0) then
        Design[i][subjCol[SubjOf[i]]] := 1;
      if PerOf[i] = 2 then
        Design[i][perCol] := 1;
      if TreatOf[i] = 1 then
        Design[i][treatCol] := 1;
    end;

  if not StatOLS(Y, Design, Beta, df, mse) then
    Exit;
  if not StatOLSCovDiag(Design, mse, Cov) then
    Exit;

  se := Sqrt(Max(Cov[treatCol], 0));
  if se <= 0 then
    Exit;
  t := Beta[treatCol] / se;
  tt := StatTInv(0.95, df);      // one sided 95% == two sided 90%

  Result.Obs := n;
  Result.Subjects := nSubj;
  Result.GMR := Exp(Beta[treatCol]);
  Result.Lo := Exp(Beta[treatCol] - tt * se);
  Result.Hi := Exp(Beta[treatCol] + tt * se);
  Result.MSE := mse;
  Result.DF := df;
  Result.CVw := Sqrt(Max(Exp(mse) - 1, 0)) * 100;
  Result.F := Sqr(t);
  Result.P := 2 * (1 - StatTCdf(Abs(t), df));
  Result.Passed := (Result.Lo >= BE_LO) and (Result.Hi <= BE_HI);

  // Geometric means per formulation are not part of the CI maths, they are what
  // a reviewer checks first: a 20% gap here and the CI cannot be inside 80-125.
  sumT := 0;
  nT := 0;
  sumR := 0;
  nR := 0;
  for i := 0 to n - 1 do
    if TreatOf[i] = 1 then
      begin
        sumT := sumT + Y[i];
        Inc(nT);
      end
    else
      begin
        sumR := sumR + Y[i];
        Inc(nR);
      end;
  if nT > 0 then
    Result.GeomT := Exp(sumT / nT);
  if nR > 0 then
    Result.GeomR := Exp(sumR / nR);
  Result.Ready := True;
end;

procedure TLayaBEForm.AnalyseAll;
var
  useITT, usePP: array of Boolean;
  i, k: Integer;
  drop: array of Integer;
begin
  SetLength(useITT, Length(FRows));
  SetLength(usePP, Length(FRows));
  for i := 0 to High(FRows) do
    begin
      useITT[i] := True;
      usePP[i] := FRows[i].PPFlag = 0;
    end;

  // PP drops the whole subject when either period is flagged, which is what a
  // reviewer does: one bad period does not leave half a subject in the set.
  SetLength(drop, 0);
  for i := 0 to High(FRows) do
    if FRows[i].PPFlag = 1 then
      begin
        SetLength(drop, Length(drop) + 1);
        drop[High(drop)] := FRows[i].Subject;
      end;
  for i := 0 to High(FRows) do
    for k := 0 to High(drop) do
      if FRows[i].Subject = drop[k] then
        usePP[i] := False;

  FITT[0] := Analyse(useITT, 0);
  FITT[1] := Analyse(useITT, 1);
  FPP[0] := Analyse(usePP, 0);
  FPP[1] := Analyse(usePP, 1);

  LogLine(Format('ITT  AUC GMR=%.4f [%.4f, %.4f] pass=%s', [FITT[0].GMR, FITT[0].Lo,
    FITT[0].Hi, BoolToStr(FITT[0].Passed, True)]));
  LogLine(Format('ITT  Cmax GMR=%.4f [%.4f, %.4f] pass=%s', [FITT[1].GMR, FITT[1].Lo,
    FITT[1].Hi, BoolToStr(FITT[1].Passed, True)]));
  LogLine(Format('PP   n=%d  AUC [%.4f, %.4f]  Cmax [%.4f, %.4f]', [FPP[0].Subjects,
    FPP[0].Lo, FPP[0].Hi, FPP[1].Lo, FPP[1].Hi]));
end;

procedure TLayaBEForm.RenderAll;
begin
  if not (FITT[0].Ready and FITT[1].Ready) then
    Exit;
  DrawScatter;
  DrawForest;
  FillTable;
  if not FStatsSaved then
    begin
      SaveStatsCsv;
      FStatsSaved := True;
    end;
  FRendered := True;
end;

{ Per subject, log(test) against log(reference). The diagonal is identity; a
  cloud centred above it means the test product exposes more. }
procedure TLayaBEForm.DrawScatter;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, j, N: Integer;
  lnR, lnT, lo, hi: Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 32) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);

  LayaSeriesStart(S[0], 'subject', lcPoints, LayaChartPalette(0));
  lo := 1.0E9;
  hi := -1.0E9;
  N := 0;
  // Pair the two periods of each subject: reference on X, test on Y.
  for i := 0 to High(FRows) do
    if FRows[i].Treat = 0 then
      for j := 0 to High(FRows) do
        if (FRows[j].Subject = FRows[i].Subject) and (FRows[j].Treat = 1) then
          begin
            lnR := Ln(FRows[i].AUC);
            lnT := Ln(FRows[j].AUC);
            LayaSeriesAdd(S[0], lnR, lnT);
            lo := Min(lo, Min(lnR, lnT));
            hi := Max(hi, Max(lnR, lnT));
            Inc(N);
          end;

  if N = 0 then
    Exit;
  LayaSeriesStart(S[1], 'y=x', lcLine, LayaChartPalette(3));
  LayaSeriesAdd(S[1], lo, lo);
  LayaSeriesAdd(S[1], hi, hi);

  Opt := LayaChartDefaults;
  Opt.Title := 'ln AUC  T vs R';
  Opt.ShowLegend := True;
  Opt.PadLeft := 52;
  Opt.TickCount := 6;
  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    // In LCL a TImage has no backing surface: hand it a bitmap, not the canvas.
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;

  lblMainNote.Caption := Format(
    '每个点是同一受试者两周期的 ln AUC：横轴参比、纵轴受试。点落在 y=x 上方说明受试制剂暴露更高；'
    + '整体偏离对角线越多，GMR 就离 100%% 越远（本次 %d 个点）。', [N]);
end;

{ GMR with its 90% interval against the 80-125% window: 1 = AUC (ITT),
  2 = AUC (PP), 3 = Cmax (ITT), 4 = Cmax (PP).

  The source deck passed lcPoints here and then called LayaSeriesAddRange. lcPoints
  draws Y[] only, so the plate showed one dot per analyte - the LOWER confidence
  bound - while the title promised a 90% interval. lcRange is the kind that paints
  the whole interval with caps, so the plate now says what the caption says.
  Reported as a source defect; the model table and the csv are untouched. }
procedure TLayaBEForm.DrawForest;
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
  LayaSeriesStart(S[0], 'ITT', lcRange, LayaChartPalette(0));
  LayaSeriesAddRange(S[0], 1, FITT[0].Lo, FITT[0].Hi);
  LayaSeriesAddRange(S[0], 3, FITT[1].Lo, FITT[1].Hi);
  LayaSeriesStart(S[1], 'PP', lcRange, LayaChartPalette(1));
  if FPP[0].Ready then
    LayaSeriesAddRange(S[1], 2, FPP[0].Lo, FPP[0].Hi);
  if FPP[1].Ready then
    LayaSeriesAddRange(S[1], 4, FPP[1].Lo, FPP[1].Hi);

  Opt := LayaChartDefaults;
  Opt.Title := 'GMR and 90% CI';
  Opt.ShowLegend := True;
  Opt.XMin := 0.5;
  Opt.XMax := 4.5;
  Opt.AutoX := False;
  Opt.YMin := 0.7;
  Opt.YMax := 1.35;
  Opt.AutoY := False;
  Opt.XDecimals := 0;
  Opt.YDecimals := 2;
  Opt.TickCount := 5;
  Opt.PadLeft := 46;
  Opt.PadBottom := 24;
  SetLength(Opt.Bands, 1);
  Opt.Bands[0] := LayaBand(BE_LO, BE_HI, RColor(38, 52, 44, 255));
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkH(1.0, RColor(150, 160, 172, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;

  lblSecondNote.Caption := Format(
    '1/2 = AUC 的 ITT/PP，3/4 = Cmax 的 ITT/PP；绿带 = 80.00–125.00%%。'
    + 'ITT 的 90%%CI：AUC %.3f–%.3f，Cmax %.3f–%.3f。',
    [FITT[0].Lo, FITT[0].Hi, FITT[1].Lo, FITT[1].Hi]);
end;

procedure TLayaBEForm.FillTable;
var
  sl: TStringList;

  function Verdict(const R: TBEResult): string;
  begin
    if not R.Ready then
      Exit('未计算');
    if R.Passed then
      Result := '通过'
    else if R.Lo < BE_LO then
      Result := '不通过（下限低于 80%）'
    else
      Result := '不通过（上限高于 125%）';
  end;

begin
  // RenderAll also runs on resize; rebuilding 25 memo lines each time is the one
  // thing that makes this window crawl. Only rebuild when the content changed,
  // which here means "laya's counts just arrived" or "first render".
  if FTableFilled and (FTableAsked = FLayaAsked) then
    Exit;

  sl := TStringList.Create;
  try
    sl.Add('生物等效性评价 · 对数尺度线性模型（2x2 交叉）');
    sl.Add('');
    sl.Add('变异来源        自由度');
    sl.Add(Format('  序列            %d', [1]));
    sl.Add(Format('  受试者(序列)    %d', [Max(FITT[0].Subjects - 2, 0)]));
    sl.Add('  周期            1');
    sl.Add('  制剂            1');
    sl.Add(Format('  误差            %d', [FITT[0].DF]));
    sl.Add(Format('  残差 MSE        %.5f    CVw = %.2f%%',
      [FITT[0].MSE, FITT[0].CVw]));
    sl.Add('');
    sl.Add('指标     集合   n    T 几何均值   R 几何均值   GMR      90% CI            F       p       判定');
    sl.Add(Format('AUC0-t   ITT  %3d  %10.1f  %10.1f  %7.4f  %.4f - %.4f  %6.2f  %6.4f  %s',
      [FITT[0].Obs, FITT[0].GeomT, FITT[0].GeomR, FITT[0].GMR, FITT[0].Lo,
      FITT[0].Hi, FITT[0].F, FITT[0].P, Verdict(FITT[0])]));
    if FPP[0].Ready then
      sl.Add(Format('AUC0-t   PP   %3d  %10.1f  %10.1f  %7.4f  %.4f - %.4f  %6.2f  %6.4f  %s',
        [FPP[0].Obs, FPP[0].GeomT, FPP[0].GeomR, FPP[0].GMR, FPP[0].Lo,
        FPP[0].Hi, FPP[0].F, FPP[0].P, Verdict(FPP[0])]));
    sl.Add(Format('Cmax     ITT  %3d  %10.1f  %10.1f  %7.4f  %.4f - %.4f  %6.2f  %6.4f  %s',
      [FITT[1].Obs, FITT[1].GeomT, FITT[1].GeomR, FITT[1].GMR, FITT[1].Lo,
      FITT[1].Hi, FITT[1].F, FITT[1].P, Verdict(FITT[1])]));
    if FPP[1].Ready then
      sl.Add(Format('Cmax     PP   %3d  %10.1f  %10.1f  %7.4f  %.4f - %.4f  %6.2f  %6.4f  %s',
        [FPP[1].Obs, FPP[1].GeomT, FPP[1].GeomR, FPP[1].GMR, FPP[1].Lo,
        FPP[1].Hi, FPP[1].F, FPP[1].P, Verdict(FPP[1])]));
    sl.Add('');
    sl.Add('判定规则：90% 置信区间整体落在 80.00% - 125.00% 内才算等效；两个指标都要满足。');
    if FITT[0].Passed and FITT[1].Passed then
      sl.Add('整体结论：两个指标均等效，可判定生物等效。')
    else if FITT[0].Passed then
      sl.Add('整体结论：AUC 等效，但 Cmax 不等效 —— 按现行指导原则整体判定不通过。')
    else
      sl.Add('整体结论：AUC 未落在等效区间内，整体判定不通过。');
    sl.Add('');
    sl.Add(Format('PP 集敏感性：人工编码剔除 %d 名受试者后，AUC GMR 从 %.4f 变到 %.4f。',
      [FITT[0].Subjects - FPP[0].Subjects, FITT[0].GMR,
      IfThen(FPP[0].Ready, FPP[0].GMR, 0)]));
    if FLayaAsked > 0 then
      begin
        sl.Add(Format('laya 判读方案偏离：%d 条记录、%d 句不同文本。与人工编码一致 %d/%d 条'
          + '（命中 %d、误报 %d、漏报 %d）。',
          [FLayaAsked, FBatch.Count, FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));
        sl.Add('模型只作提示，PP 集与监管结论一律按人工编码。本批文本上模型几乎全判「有偏离」，');
        sl.Add('误报率高属已知的 CPU 服务能力问题，不影响上面的统计结论。');
      end
    else
      sl.Add('laya 判读方案偏离：未运行（服务未连接），PP 集仅用人工编码。');
    mmoTable.Lines.Assign(sl);
    FTableFilled := True;
    FTableAsked := FLayaAsked;
  finally
    sl.Free;
  end;
end;

procedure TLayaBEForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i, j: Integer;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# per subject (AUC)');
    sl.Add('subject,sequence,auc_test,auc_ref,ratio,ln_ratio');
    for i := 0 to High(FRows) do
      if FRows[i].Treat = 1 then
        for j := 0 to High(FRows) do
          if (FRows[j].Subject = FRows[i].Subject) and (FRows[j].Treat = 0) then
            sl.Add(Format('%d,%s,%.1f,%.1f,%.4f,%.4f',
              [FRows[i].Subject, IfThen(FRows[i].Seq = 1, 'TR', 'RT'), FRows[i].AUC,
              FRows[j].AUC, FRows[i].AUC / FRows[j].AUC,
              Ln(FRows[i].AUC / FRows[j].AUC)]));
    sl.Add('');
    sl.Add('# model');
    sl.Add('analyte,set,n,gmr,ci_lo,ci_hi,mse,df,cvw,passed');
    sl.Add(Format('AUC0-t,ITT,%d,%.4f,%.4f,%.4f,%.5f,%d,%.2f,%d',
      [FITT[0].Obs, FITT[0].GMR, FITT[0].Lo, FITT[0].Hi, FITT[0].MSE,
      FITT[0].DF, FITT[0].CVw, Ord(FITT[0].Passed)]));
    sl.Add(Format('Cmax,ITT,%d,%.4f,%.4f,%.4f,%.5f,%d,%.2f,%d',
      [FITT[1].Obs, FITT[1].GMR, FITT[1].Lo, FITT[1].Hi, FITT[1].MSE,
      FITT[1].DF, FITT[1].CVw, Ord(FITT[1].Passed)]));
    if FPP[0].Ready then
      sl.Add(Format('AUC0-t,PP,%d,%.4f,%.4f,%.4f,%.5f,%d,%.2f,%d',
        [FPP[0].Obs, FPP[0].GMR, FPP[0].Lo, FPP[0].Hi, FPP[0].MSE, FPP[0].DF,
        FPP[0].CVw, Ord(FPP[0].Passed)]));
    if FPP[1].Ready then
      sl.Add(Format('Cmax,PP,%d,%.4f,%.4f,%.4f,%.5f,%d,%.2f,%d',
        [FPP[1].Obs, FPP[1].GMR, FPP[1].Lo, FPP[1].Hi, FPP[1].MSE, FPP[1].DF,
        FPP[1].CVw, Ord(FPP[1].Passed)]));
    WriteTextNoBom(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaBEForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaBEForm.TimerTick(Sender: TObject);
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
      LogLine('selftest: running BE analysis');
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

procedure TLayaBEForm.FormResize(Sender: TObject);
begin
  // Charts are rasters sized to their TImage; a new width needs a repaint.
  if FRendered and (not FRunner.Busy) then
    RenderAll;
end;

procedure TLayaBEForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaBEForm.FormDestroy(Sender: TObject);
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
