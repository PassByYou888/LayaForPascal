unit _190_Laya_SpcCapability_LCL_Frm;
// ============================================================================
//  _190_Laya_SpcCapability_LCL - a shaft-turning line, seen the way a quality
//  engineer sees it: control limits first, capability second, never the reverse.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_190_Laya_SpcCapability_VCL.
//
//  Thirty subgroups of five shafts each, every half hour. The first twenty are
//  the baseline: their grand mean and mean range fix the Xbar and R limits
//  (A2/Rbar, D3/D4 for n=5). The last ten are then judged against those limits,
//  so a shift shows up as a rule hit instead of being hidden by limits computed
//  from the shifted data itself.
//
//  Capability is reported in two sigmas on purpose. Cp/Cpk use the within sigma
//  Rbar/d2, which is what the process does short-term; Pp/Ppk use the overall
//  sigma, which is what the customer actually receives.
//
//  laya reads the operator's free-text log for each subgroup and says whether
//  the note points at a special cause. That is a language judgement; the
//  control-chart verdict and every capability number stay local maths.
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
  { One subgroup: five consecutive shafts plus the operator's log line. }
  TSpcRow = record
    Subgroup: Integer;
    V: array [0 .. 4] of Double;
    NVal: Integer;
    Abnormal: Integer;    // human coding: this slot had a special cause
    Remark: string;
  end;

  TLayaSpcForm = class(TForm)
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
    FRows: array of TSpcRow;
    FRendered: Boolean;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    // analysis
    FBuilt: Boolean;
    FXbar, FRange, FZ: TDoubleArray;
    FRule: TIntArray;
    FAll: TDoubleArray;
    FNBase, FNTotal: Integer;
    FXbb, FRbar, FA2, FD3, FD4, FD2: Double;
    FUCLx, FLCLx, FUCLr, FLCLr, FSigX, FSw: Double;
    FCp, FCpk, FPp, FPpk, FMean, FSDo: Double;
    FLSL, FUSL: Double;
    FA2Star, FADP: Double;
    FLambda: Double;
    FPpmWithin, FPpmOverall: Double;
    FOutSpec: Integer;
    FFlagged: Integer;
    FTableAsked: Integer;
    FTableFilled: Boolean;
    FLayaFlag: array of Integer;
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
    procedure RenderAll;
    procedure DrawXbar;
    procedure DrawRange;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
    function RuleName(R: Integer): string;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaSpcForm: TLayaSpcForm;

implementation

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  AUDIT_MIN_WIDTH = 1100;
  SUBGROUP_N = 5;
  { Shaft journal: nominal 25.000 mm, drawing tolerance +-0.050. }
  SPEC_LSL = 24.950;
  SPEC_USL = 25.050;
  LIMIT_BASE = 20;
  NOTE_OK = '正常生产，无异常';

  { The author's 30 subgroups: 20 in control, then the tool change, the hard
    material lot, the stand-in operator and the recalibrated gauge. Embedded so a
    copied folder reproduces the published limit set without the source tree. }
  STARTER: array [0 .. 29] of string = (
    '1|24.997|24.999|24.995|25.010|24.995|0|正常生产，无异常',
    '2|24.989|24.993|25.008|24.994|24.997|0|首件检验，已做全尺寸',
    '3|25.008|24.996|25.008|25.011|24.994|0|正常生产，无异常',
    '4|25.000|25.000|25.001|24.991|25.015|0|正常生产，无异常',
    '5|25.006|24.990|25.004|24.993|24.993|0|正常生产，无异常',
    '6|25.013|25.006|25.001|25.001|25.002|0|正常生产，无异常',
    '7|24.993|25.004|25.008|25.002|24.999|0|正常生产，无异常',
    '8|25.008|25.013|24.990|25.003|24.996|0|正常生产，无异常',
    '9|25.008|25.011|24.992|25.001|25.009|0|正常生产，无异常',
    '10|24.999|25.002|25.002|24.991|25.002|0|正常生产，无异常',
    '11|24.999|24.997|24.988|25.000|25.007|0|正常生产，无异常',
    '12|24.990|25.007|25.006|25.001|25.013|0|正常生产，无异常',
    '13|24.993|25.004|24.996|24.994|24.997|0|正常生产，无异常',
    '14|25.006|24.997|25.015|24.998|25.005|0|正常生产，无异常',
    '15|24.997|24.994|24.997|24.983|24.982|0|正常生产，无异常',
    '16|25.013|24.997|24.993|24.999|25.009|0|正常生产，无异常',
    '17|25.000|24.998|24.999|24.999|25.005|0|正常生产，无异常',
    '18|25.000|24.995|24.998|24.998|24.991|0|正常生产，无异常',
    '19|25.017|25.012|24.990|25.006|24.989|0|正常生产，无异常',
    '20|25.001|24.990|25.001|24.994|25.001|0|正常生产，无异常',
    '21|25.015|25.008|25.010|25.022|25.030|1|换刀后首件，尺寸整体上浮，已通知调整刀补',
    '22|24.996|25.002|25.012|25.012|25.004|1|换刀后首件，尺寸整体上浮，已通知调整刀补',
    '23|25.010|25.025|25.015|25.010|25.010|1|换刀后首件，尺寸整体上浮，已通知调整刀补',
    '24|25.004|25.022|25.026|25.011|25.021|1|换刀后首件，尺寸整体上浮，已通知调整刀补',
    '25|25.000|25.018|25.026|24.962|25.016|1|来料批次 B241108 硬度偏高，组内波动明显变大',
    '26|24.994|25.054|24.999|25.008|24.974|1|来料批次 B241108 硬度偏高，组内波动明显变大',
    '27|25.019|25.024|25.039|25.020|25.023|1|替班操作工装夹方式不同，三件贴上限',
    '28|24.997|24.967|24.991|24.994|24.984|1|量具 R-3 上午重校过，读数整体偏低',
    '29|25.014|24.996|24.998|24.995|24.991|0|正常生产，无异常',
    '30|25.010|25.001|24.985|25.005|25.001|0|正常生产，无异常');

{ The VCL side wrote its csv through TStringList.SaveToFile, which on this
  ASCII-only payload lands as UTF-8 without a BOM. Matching byte for byte keeps
  the A/B hash check meaningful. }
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

procedure TLayaSpcForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FBuilt := False;
  FTableFilled := False;
  FTableAsked := -1;
  FLSL := SPEC_LSL;
  FUSL := SPEC_USL;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未运行：连接服务后点【运行过程分析】。';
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

{ Read the inspection file. Format:
    subgroup|m1|m2|m3|m4|m5|abnormal|remark }
procedure TLayaSpcForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i, k: Integer;
  line: string;

  procedure AddRow(const S: string);
  var
    f: array of string;
    n, j: Integer;
  begin
    f := S.Split(['|']);
    n := Length(FRows);
    SetLength(FRows, n + 1);
    FRows[n].Subgroup := StrToIntDef(Field2(f, 0), n + 1);
    FRows[n].NVal := 0;
    for j := 0 to SUBGROUP_N - 1 do
      if Field2(f, 1 + j) <> '' then
        begin
          FRows[n].V[FRows[n].NVal] := StrToFloatDef(Field2(f, 1 + j), 0);
          Inc(FRows[n].NVal);
        end;
    FRows[n].Abnormal := StrToIntDef(Field2(f, 6), 0);
    FRows[n].Remark := Field2(f, 7);
    if FRows[n].Remark = '' then
      FRows[n].Remark := NOTE_OK;
  end;

begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.Add('# subgroup|m1|m2|m3|m4|m5|abnormal|remark');
        sl.Add('# shaft journal, nominal 25.000 mm, tolerance 24.950 - 25.050, five pieces every 30 minutes');
        sl.Add('# abnormal 1 = the shift flagged a special cause for that slot (human coding, for comparison)');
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
        if Length(line.Split(['|'])) < 7 then
          Continue;
        AddRow(line);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d subgroups, %d measurements from %s',
    [Length(FRows), Length(FRows) * SUBGROUP_N, ExtractFileName(fn)]));

  mmoData.Lines.BeginUpdate;
  try
    mmoData.Lines.Clear;
    mmoData.Lines.Add(Format('共 %d 个子组（每组 %d 件），规格 %.3f - %.3f mm',
      [Length(FRows), SUBGROUP_N, FLSL, FUSL]));
    line := '';
    k := 0;
    for i := 0 to High(FRows) do
      if FRows[i].Abnormal = 1 then
        begin
          if k = 0 then
            line := IntToStr(FRows[i].Subgroup)
          else
            line := line + '-' + IntToStr(FRows[i].Subgroup);
          Inc(k);
        end;
    if k = 0 then
      mmoData.Lines.Add('特殊原因子组（人工）：无')
    else
      mmoData.Lines.Add(Format('特殊原因子组（人工）：%s，共 %d 组', [line, k]));
    for i := 0 to High(FRows) do
      mmoData.Lines.Add(Format('%2d  %s %s %s %s %s',
        [FRows[i].Subgroup,
        FormatFloat('0.000', FRows[i].V[0]), FormatFloat('0.000', FRows[i].V[1]),
        FormatFloat('0.000', FRows[i].V[2]), FormatFloat('0.000', FRows[i].V[3]),
        FormatFloat('0.000', FRows[i].V[4])]));
  finally
    mmoData.Lines.EndUpdate;
  end;
end;

procedure TLayaSpcForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
end;

procedure TLayaSpcForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaSpcForm.UpdateBusy;
begin
  btnRun.Enabled := FServiceReady and (not FRunner.Busy);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaSpcForm.AttachService;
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

procedure TLayaSpcForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaSpcForm.AttachDone;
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
  SetStatus('服务就绪，可以运行过程分析');
  UpdateBusy;
end;

procedure TLayaSpcForm.btnConnectClick(Sender: TObject);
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

procedure TLayaSpcForm.btnRunClick(Sender: TObject);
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

procedure TLayaSpcForm.Analyse;
var
  i, j, k, n: Integer;
  xb, rg: Double;
  P: Double;
  vals: TDoubleArray;
begin
  FNTotal := Length(FRows);
  if FNTotal < 3 then
    Exit;

  SetLength(FXbar, FNTotal);
  SetLength(FRange, FNTotal);
  SetLength(FZ, FNTotal);
  SetLength(FAll, 0);

  for i := 0 to FNTotal - 1 do
    begin
      xb := 0;
      n := 0;
      for k := 0 to FRows[i].NVal - 1 do
        begin
          xb := xb + FRows[i].V[k];
          Inc(n);
          SetLength(FAll, Length(FAll) + 1);
          FAll[High(FAll)] := FRows[i].V[k];
        end;
      if n > 0 then
        FXbar[i] := xb / n
      else
        FXbar[i] := 0;
      rg := 0;
      if n > 0 then
        begin
          SetLength(vals, n);
          for k := 0 to n - 1 do
            vals[k] := FRows[i].V[k];
          rg := StatMax(vals) - StatMin(vals);
        end;
      FRange[i] := rg;
    end;

  // Baseline: limits come from the first twenty subgroups only, so the last ten
  // are judged against a process that was still in control when it was measured.
  FNBase := Min(LIMIT_BASE, FNTotal);
  FXbb := 0;
  FRbar := 0;
  for i := 0 to FNBase - 1 do
    begin
      FXbb := FXbb + FXbar[i];
      FRbar := FRbar + FRange[i];
    end;
  FXbb := FXbb / FNBase;
  FRbar := FRbar / FNBase;

  StatXbarRConstants(SUBGROUP_N, FA2, FD3, FD4, FD2);
  FUCLx := FXbb + FA2 * FRbar;
  FLCLx := FXbb - FA2 * FRbar;
  FUCLr := FD4 * FRbar;
  FLCLr := FD3 * FRbar;
  FSw := StatSafeDiv(FRbar, FD2);        // within sigma, Rbar/d2
  FSigX := StatSafeDiv(FSw, Sqrt(SUBGROUP_N));

  for i := 0 to FNTotal - 1 do
    FZ[i] := StatSafeDiv(FXbar[i] - FXbb, FSigX);
  FRule := StatWERules(FZ);

  FFlagged := 0;
  for i := 0 to FNTotal - 1 do
    if FRule[i] > 0 then
      Inc(FFlagged);

  FMean := StatMean(FAll);
  FSDo := StatSD(FAll);

  // Capability, two sigmas: within (Rbar/d2) for Cp/Cpk, overall for Pp/Ppk.
  FCp := StatSafeDiv(FUSL - FLSL, 6 * FSw);
  FCpk := Min(FUSL - FMean, FMean - FLSL) / (3 * FSw);
  FPp := StatSafeDiv(FUSL - FLSL, 6 * FSDo);
  FPpk := Min(FUSL - FMean, FMean - FLSL) / (3 * FSDo);

  StatAndersonDarling(FAll, FA2Star, FADP);
  StatBoxCoxLambda(FAll, FLambda);

  P := StatNormalCdf((FUSL - FMean) / FSw) - StatNormalCdf((FLSL - FMean) / FSw);
  FPpmWithin := (1 - P) * 1E6;
  P := StatNormalCdf((FUSL - FMean) / FSDo) - StatNormalCdf((FLSL - FMean) / FSDo);
  FPpmOverall := (1 - P) * 1E6;

  FOutSpec := 0;
  for j := 0 to High(FAll) do
    if (FAll[j] > FUSL) or (FAll[j] < FLSL) then
      Inc(FOutSpec);

  FBuilt := True;
end;

procedure TLayaSpcForm.RunStats;
begin
  Analyse;
  if not FBuilt then
    begin
      SetStatus('统计失败：数据不足');
      Exit;
    end;
  RenderAll;
  LogLine(Format('render     : both charts drawn (%dx%d / %dx%d)',
    [imgMain.Width, imgMain.Height, imgSecond.Width, imgSecond.Height]));
  SaveStatsCsv;      // leave the numbers on disk even if the window is killed later
  SetStatus(Format('统计完成：Xbar 判异 %d 点，Cpk %.2f，Ppk %.2f，超差 %d 件',
    [FFlagged, FCpk, FPpk, FOutSpec]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount64;
      FShotTick := 2;
    end;
end;

{ laya reads the operator log, not the numbers. One question per distinct
  sentence: thirty subgroups carry only a handful of different log lines. }
procedure TLayaSpcForm.RunLaya;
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
        p := uniq.IndexOf(FRows[i].Remark);
        if p < 0 then
          p := uniq.Add(FRows[i].Remark);
        FRemarkIndex[i] := p;
      end;

    FQuestions := TZ_JsonObject.Create;
    LayaAddNoul(FQuestions, 'special',
      'Does `record` (an operator log line for one production slot) point at a special cause such as a tool change, a new material lot, a setup after a stoppage or an abnormal machine condition?');
    FStates := TStringList.Create;
    for i := 0 to uniq.Count - 1 do
      FStates.Add(uniq[i]);
    LogLine(Format('laya       : %d subgroups, %d distinct log lines to ask',
      [Length(FRows), uniq.Count]));
  finally
    uniq.Free;
  end;

  TLayaBusy.Show(Self, '正在计算…', '正在判读操作日志里的特殊原因（控制图已先行给出）');
  FRunner.Start(@EvalWork, @EvalDone);
  UpdateBusy;
end;

procedure TLayaSpcForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

procedure TLayaSpcForm.EvalDone;
var
  i, idx: Integer;
  a: TLayaAnswer;
  res: TLayaResult;
  uniq: array of Integer;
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
        SetLength(uniq, FBatch.Count);
        for i := 0 to High(uniq) do
          uniq[i] := -1;
        for i := 0 to FBatch.Count - 1 do
          begin
            res := FBatch.Item(i);
            if not res.Ok then
              Continue;
            a := res.Answer('special');
            if not a.HasNoul then
              Continue;
            uniq[i] := IfThen(a.Noul >= 0.5, 1, 0);
          end;
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniq)) and (uniq[idx] >= 0) then
              begin
                FLayaFlag[i] := uniq[idx];
                Inc(FLayaAsked);
                if FLayaFlag[i] = FRows[i].Abnormal then
                  Inc(FLayaAgree);
                if (FLayaFlag[i] = 1) and (FRows[i].Abnormal = 1) then
                  Inc(FLayaTP);
                if (FLayaFlag[i] = 1) and (FRows[i].Abnormal = 0) then
                  Inc(FLayaFP);
                if (FLayaFlag[i] = 0) and (FRows[i].Abnormal = 1) then
                  Inc(FLayaFN);
              end;
          end;
      end;

    if FLayaAsked > 0 then
      LogLine(Format('laya vs human: %d/%d agree (hit %d, false-alarm %d, miss %d)',
        [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));

    FillTable;
    SaveStatsCsv;      // now with the laya column filled in
    if FLayaAsked > 0 then
      SetStatus(Format('完成：判异 %d 点，Cpk %.2f；laya 与人工日志编码 %d/%d 一致',
        [FFlagged, FCpk, FLayaAgree, FLayaAsked]))
    else
      SetStatus(Format('统计完成，laya 未返回判读；判异 %d 点，Cpk %.2f', [FFlagged, FCpk]));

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

function TLayaSpcForm.RuleName(R: Integer): string;
begin
  case R of
    1: Result := '规则1 单点超 3σ';
    2: Result := '规则2 连续两点超 2σ 同侧';
    3: Result := '规则3 连续 5 点中 4 点超 1σ 同侧';
    4: Result := '规则4 连续 8 点同侧';
  else
    Result := '正常';
  end;
end;

procedure TLayaSpcForm.RenderAll;
begin
  if not FBuilt then
    Exit;
  FRendered := True;
  DrawXbar;
  DrawRange;
  FillTable;
end;

procedure TLayaSpcForm.DrawXbar;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  YLo, YHi, span: Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'Xbar', lcLine, LayaChartPalette(0));
  for i := 0 to FNTotal - 1 do
    LayaSeriesAdd(S[0], FRows[i].Subgroup, FXbar[i]);
  LayaSeriesStart(S[1], 'out of control', lcPoints, RColor(232, 96, 96, 255));
  for i := 0 to FNTotal - 1 do
    if FRule[i] > 0 then
      LayaSeriesAdd(S[1], FRows[i].Subgroup, FXbar[i]);

  YLo := Min(FLCLx, StatMin(FXbar));
  YHi := Max(FUCLx, StatMax(FXbar));
  span := YHi - YLo;
  YLo := YLo - span * 0.15;
  // second line recomputes the span from the widened low end, exactly as the
  // source did: the top gets 15% of the *new* span, not of the original one
  YHi := YHi + (YHi - YLo) * 0.15;

  Opt := LayaChartDefaults;
  Opt.Title := 'Xbar 控制图（控制限取前 20 组）';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := FNTotal + 1;
  Opt.AutoY := False;
  Opt.YMin := YLo;
  Opt.YMax := YHi;
  Opt.XDecimals := 0;
  Opt.YDecimals := 3;
  Opt.TickCount := 5;
  Opt.PadLeft := 58;
  Opt.PadBottom := 24;
  SetLength(Opt.Marks, 3);
  Opt.Marks[0] := LayaMarkH(FUCLx, RColor(210, 96, 96, 255));
  Opt.Marks[1] := LayaMarkH(FXbb, RColor(120, 200, 140, 255));
  Opt.Marks[2] := LayaMarkH(FLCLx, RColor(210, 96, 96, 255));

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    // In LCL a TImage has no backing surface: hand it a bitmap, not the canvas.
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;

  lblMainNote.Caption := Format(
    '中线 %.3f，UCL %.3f，LCL %.3f（A2=%.3f，Rbar=%.4f）。红点是判异命中的子组，'
    + '共 %d 个；控制限只用前 %d 组算，后面的偏移才不会被自己拉宽。',
    [FXbb, FUCLx, FLCLx, FA2, FRbar, FFlagged, FNBase]);
end;

procedure TLayaSpcForm.DrawRange;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  YHi: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'R', lcBars, LayaChartPalette(2));
  for i := 0 to FNTotal - 1 do
    LayaSeriesAdd(S[0], FRows[i].Subgroup, FRange[i]);

  YHi := Max(FUCLr, StatMax(FRange));
  YHi := YHi * 1.15;

  Opt := LayaChartDefaults;
  Opt.Title := 'R 控制图（D3/D4 控制限）';
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := FNTotal + 1;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := YHi;
  Opt.XDecimals := 0;
  Opt.YDecimals := 3;
  Opt.TickCount := 4;
  Opt.PadLeft := 58;
  Opt.PadBottom := 24;
  SetLength(Opt.Marks, 2);
  Opt.Marks[0] := LayaMarkH(FUCLr, RColor(210, 96, 96, 255));
  Opt.Marks[1] := LayaMarkH(FRbar, RColor(120, 200, 140, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;

  lblSecondNote.Caption := Format(
    'Rbar=%.4f，UCL_R %.4f，LCL_R %.3f（D4=%.3f，D3=%.3f）；组内 σ=Rbar/d2=%.4f。',
    [FRbar, FUCLr, FLCLr, FD4, FD3, FSw]);
end;

{ ------------------------------------------------------------------- tables - }

procedure TLayaSpcForm.FillTable;
var
  sl: TStringList;
  i: Integer;
  zs: string;

  function CapVerdict(const V: Double): string;
  begin
    if V >= 1.33 then
      Result := '充足'
    else if V >= 1.0 then
      Result := '勉强'
    else
      Result := '不足';
  end;

begin
  // RenderAll also runs on resize; rebuilding the memo every time is what makes
  // this window crawl. Rebuild only when the content actually changed.
  if FTableFilled and (FTableAsked = FLayaAsked) then
    Exit;

  sl := TStringList.Create;
  try
    sl.Add('过程能力与控制图 -- 轴颈直径（规格 ' + FormatFloat('0.000', FLSL) + ' - ' +
      FormatFloat('0.000', FUSL) + ' mm）');
    sl.Add('');
    sl.Add('一、控制限（前 ' + IntToStr(FNBase) + ' 组建立，n=5）');
    sl.Add(Format('  总均值 Xbb      %.4f      平均极差 Rbar   %.4f', [FXbb, FRbar]));
    sl.Add(Format('  A2=%.3f  D3=%.3f  D4=%.3f  d2=%.3f', [FA2, FD3, FD4, FD2]));
    sl.Add(Format('  Xbar  UCL %.4f  CL %.4f  LCL %.4f', [FUCLx, FXbb, FLCLx]));
    sl.Add(Format('  R     UCL %.4f  CL %.4f  LCL %.4f', [FUCLr, FRbar, FLCLr]));
    sl.Add(Format('  组内 σ = Rbar/d2 = %.5f    Xbar 的 σ = %.5f', [FSw, FSigX]));
    sl.Add('');
    sl.Add('二、判异清单（Western Electric，对全部 ' + IntToStr(FNTotal) + ' 组）');
    sl.Add('  子组    Xbar       z       命中规则');
    for i := 0 to FNTotal - 1 do
      if FRule[i] > 0 then
        begin
          // FPC's Format has no '+' flag ("%+7.2f" raises EConvertError, which in
          // a GUI app is a modal box that looks like a hang). Sign it by hand.
          if FZ[i] >= 0 then
            zs := Format('+%.2f', [FZ[i]])
          else
            zs := Format('%.2f', [FZ[i]]);
          sl.Add(Format('  %3d   %.4f  %7s   %s', [FRows[i].Subgroup, FXbar[i], zs,
            RuleName(FRule[i])]));
        end;
    if FFlagged = 0 then
      sl.Add('  无');
    sl.Add('');
    sl.Add('三、能力指数（两种 σ，别混用）');
    sl.Add(Format('  Cp  %.2f   Cpk %.2f     用组内 σ=%.5f（短期潜力）', [FCp, FCpk, FSw]));
    sl.Add(Format('  Pp  %.2f   Ppk %.2f     用总体 σ=%.5f（客户实际拿到）', [FPp, FPpk, FSDo]));
    sl.Add(Format('  均值 %.4f，偏离规格中心 %.4f mm', [FMean, FMean - (FLSL + FUSL) / 2]));
    sl.Add(Format('  预期不良 PPM：组内口径 %.0f，总体口径 %.0f；实测超差 %d / %d 件',
      [FPpmWithin, FPpmOverall, FOutSpec, Length(FAll)]));
    sl.Add('');
    sl.Add('四、正态性与变换');
    sl.Add(Format('  Anderson-Darling A2* = %.3f，p = %.4f —— %s', [FA2Star, FADP,
      IfThen(FADP < 0.05, '拒绝正态，PPM 只能当参考', '不拒绝正态')]));
    sl.Add(Format('  Box-Cox λ = %.2f（λ≈1 说明不必变换；偏离越远越该换模型）', [FLambda]));
    sl.Add('');
    sl.Add('五、结论');
    if FFlagged > 0 then
      sl.Add(Format('  过程失控（%d 个判异点）：先找特殊原因、把过程拉回受控，'
        + '再谈 Cp/Cpk。现在的 Cpk %.2f 是不可用的数字。', [FFlagged, FCpk]))
    else
      sl.Add(Format('  过程受控；Cpk %.2f %s，Ppk %.2f %s。', [FCpk, CapVerdict(FCpk),
        FPpk, CapVerdict(FPpk)]));
    if FOutSpec > 0 then
      sl.Add(Format('  已有 %d 件超出图纸公差，需评估是否整批拦截与全检。', [FOutSpec]));
    sl.Add('');
    if FLayaAsked > 0 then
      begin
        sl.Add(Format('六、laya 读操作日志：%d 条子组、%d 句不同文本，与人工编码一致 %d/%d'
          + '（命中 %d、误报 %d、漏报 %d）。',
          [FLayaAsked, FBatch.Count, FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));
        sl.Add('  同一批文本重复运行时这个一致率会大幅波动（实测 8/30 到 27/30），说明');
        sl.Add('  服务在自由文本上还不稳定；判异与能力结论一律来自上面的本地计算，不受影响。');
      end
    else
      sl.Add('六、laya 读操作日志：未运行（服务未连接）。');
    mmoTable.Lines.Assign(sl);
    FTableFilled := True;
    FTableAsked := FLayaAsked;
  finally
    sl.Free;
  end;
end;

procedure TLayaSpcForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i, laya: Integer;
begin
  if not FBuilt then
    Exit;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# limits');
    sl.Add('item,value');
    sl.Add(Format('xbb,%.5f', [FXbb]));
    sl.Add(Format('rbar,%.5f', [FRbar]));
    sl.Add(Format('ucl_x,%.5f', [FUCLx]));
    sl.Add(Format('lcl_x,%.5f', [FLCLx]));
    sl.Add(Format('ucl_r,%.5f', [FUCLr]));
    sl.Add(Format('lcl_r,%.5f', [FLCLr]));
    sl.Add(Format('sigma_within,%.6f', [FSw]));
    sl.Add('');
    sl.Add('# capability');
    sl.Add('cp,cpk,pp,ppk,mean,sd_within,sd_overall,ppm_within,ppm_overall,out_of_spec');
    sl.Add(Format('%.4f,%.4f,%.4f,%.4f,%.5f,%.6f,%.6f,%.0f,%.0f,%d',
      [FCp, FCpk, FPp, FPpk, FMean, FSw, FSDo, FPpmWithin, FPpmOverall, FOutSpec]));
    sl.Add('');
    sl.Add('# subgroups');
    sl.Add('subgroup,xbar,range,z,rule,laya,human');
    for i := 0 to FNTotal - 1 do
      begin
        // The laya column must be guarded *before* the index, not inside
        // IfThen: IfThen evaluates every argument, so IfThen(.., FLayaFlag[i], -1)
        // touches a nil array while the first save (before the batch) runs.
        if (i <= High(FLayaFlag)) and (FLayaFlag[i] >= 0) then
          laya := FLayaFlag[i]
        else
          laya := -1;
        sl.Add(Format('%d,%.5f,%.5f,%.3f,%d,%d,%d', [FRows[i].Subgroup, FXbar[i],
          FRange[i], FZ[i], FRule[i], laya, FRows[i].Abnormal]));
      end;
    WriteTextNoBom(fn, sl.Text);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaSpcForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaSpcForm.TimerTick(Sender: TObject);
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
      LogLine('selftest: running process analysis');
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

procedure TLayaSpcForm.FormResize(Sender: TObject);
begin
  // Charts are rasters sized to their TImage; a new width needs a repaint.
  if FRendered and (not FRunner.Busy) then
    RenderAll;
end;

procedure TLayaSpcForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaSpcForm.FormDestroy(Sender: TObject);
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
