unit Laya_SpcCapability_Frm;
// ============================================================================
//  _190_Laya_SpcCapability - a shaft-turning line, seen the way a quality
//  engineer sees it: control limits first, capability second, and never the
//  other way round.
//
//  Thirty subgroups of five shafts each, every half hour. The first twenty are
//  the baseline: their grand mean and mean range fix the Xbar and R limits
//  (A2/Rbar, D3/D4 for n=5). The last ten are then judged against those limits,
//  so a shift shows up as a rule hit instead of being hidden by limits computed
//  from the shifted data itself.
//
//  Capability is reported in two sigmas on purpose. Cp/Cpk use the within
//  sigma Rbar/d2, which is what the process does short-term; Pp/Ppk use the
//  overall sigma, which is what the customer actually receives. A process can
//  look 1.7 capable and still ship scrap, and this window shows both numbers.
//
//  laya reads the operator's free-text log for each subgroup and says whether
//  the note points at a special cause (tool change, material lot change, setup
//  after a stoppage). That is a language judgement; the control-chart verdict
//  and every capability number stay local maths, and laya's reading is only
//  compared against the human coding.
//
//  Files, all next to the exe:
//      _190_Laya_SpcCapability_service.json   endpoint
//      _190_Laya_SpcCapability_data.csv       subgroup|m1..m5|abnormal|remark
//      _190_Laya_SpcCapability_run.log        event log
//      _190_Laya_SpcCapability_stats.csv      limits and indices
//      _190_Laya_SpcCapability_screen.png     screenshot on close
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
    FRows: array of TSpcRow;
    FRendered: Boolean;
    FState, FQuestions: TZ_JsonObject;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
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

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  SUBGROUP_N = 5;
  { Shaft journal: nominal 25.000 mm, drawing tolerance +-0.050. }
  SPEC_LSL = 24.950;
  SPEC_USL = 25.050;
  LIMIT_BASE = 20;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaSpcForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FServiceReady := False;
  FAttachTried := False;
  FRendered := False;
  FBuilt := False;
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

{ Read the inspection file. Format:
    subgroup|m1|m2|m3|m4|m5|abnormal|remark }
procedure TLayaSpcForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i, p, k: Integer;
  line: string;
  f: TArray<string>;
  vals: TDoubleArray;
  ForAbnormal: string;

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
        if Length(f) < 7 then
          Continue;
        p := Length(FRows);
        SetLength(FRows, p + 1);
        FRows[p].Subgroup := StrToIntDef(Field(0), p + 1);
        FRows[p].NVal := 0;
        for k := 0 to SUBGROUP_N - 1 do
          if Field(1 + k) <> '' then
            begin
              FRows[p].V[FRows[p].NVal] := StrToFloatDef(Field(1 + k), 0);
              Inc(FRows[p].NVal);
            end;
        FRows[p].Abnormal := StrToIntDef(Field(6), 0);
        FRows[p].Remark := Field(7);
      end;
  finally
    sl.Free;
  end;

  FLog.Write_(Format('data       : %d subgroups, %d measurements from %s',
    [Length(FRows), Length(FRows) * SUBGROUP_N, ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 个子组（每组 %d 件），规格 %.3f - %.3f mm',
    [Length(FRows), SUBGROUP_N, FLSL, FUSL]));
  vals := nil;
  ForAbnormal := '';
  k := 0;
  for i := 0 to High(FRows) do
    if FRows[i].Abnormal = 1 then
      begin
        if k = 0 then
          ForAbnormal := IntToStr(FRows[i].Subgroup)
        else
          ForAbnormal := ForAbnormal + '-' + IntToStr(FRows[i].Subgroup);
        Inc(k);
      end;
  if k = 0 then
    mmoData.Lines.Add('特殊原因子组（人工）：无')
  else
    mmoData.Lines.Add(Format('特殊原因子组（人工）：%s，共 %d 组', [ForAbnormal, k]));
  for i := 0 to High(FRows) do
    begin
      SetLength(vals, FRows[i].NVal);
      for k := 0 to FRows[i].NVal - 1 do
        vals[k] := FRows[i].V[k];
      mmoData.Lines.Add(Format('%2d %s', [FRows[i].Subgroup,
        FormatFloat('0.000', FRows[i].V[0]) + ' ' + FormatFloat('0.000', FRows[i].V[1]) +
        ' ' + FormatFloat('0.000', FRows[i].V[2]) + ' ' + FormatFloat('0.000', FRows[i].V[3]) +
        ' ' + FormatFloat('0.000', FRows[i].V[4])]));
    end;
end;

procedure TLayaSpcForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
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

  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(AttachWork, AttachDone);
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
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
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
  FSw := StatSafeDiv(FRbar, FD2);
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
  SetStatus(Format('统计完成：Xbar 判异 %d 点，Cpk %.2f，Ppk %.2f，超差 %d 件',
    [FFlagged, FCpk, FPpk, FOutSpec]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount;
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
  FRunner.Start(EvalWork, EvalDone);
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
    if FLayaAsked > 0 then
      SetStatus(Format('完成：判异 %d 点，Cpk %.2f；laya 与人工日志编码 %d/%d 一致',
        [FFlagged, FCpk, FLayaAgree, FLayaAsked]))
    else
      SetStatus(Format('统计完成，laya 未返回判读；判异 %d 点，Cpk %.2f', [FFlagged, FCpk]));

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
  FRendered := True;
  DrawXbar;
  DrawRange;
end;

procedure TLayaSpcForm.DrawXbar;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  YLo, YHi: Double;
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
  YLo := YLo - (YHi - YLo) * 0.15;
  YHi := YHi + (YHi - YLo) * 0.15;

  Opt := LayaChartDefaults;
  Opt.Title := 'Xbar chart (limits from the first 20 subgroups)';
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
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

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
  YLo, YHi: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'R', lcBars, LayaChartPalette(2));
  for i := 0 to FNTotal - 1 do
    LayaSeriesAdd(S[0], FRows[i].Subgroup, FRange[i]);

  YLo := 0;
  YHi := Max(FUCLr, StatMax(FRange));
  YHi := YHi * 1.15;

  Opt := LayaChartDefaults;
  Opt.Title := 'R chart (D3/D4 limits)';
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := FNTotal + 1;
  Opt.AutoY := False;
  Opt.YMin := YLo;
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
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption := Format(
    'Rbar=%.4f，UCL_R %.4f，LCL_R %.3f（D4=%.3f，D3=%.3f）；组内 σ=Rbar/d2=%.4f。',
    [FRbar, FUCLr, FLCLr, FD4, FD3, FSw]);
end;

{ ------------------------------------------------------------------- tables - }

procedure TLayaSpcForm.FillTable;
var
  sl: TStringList;
  i: Integer;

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
        sl.Add(Format('  %3d   %.4f  %+7.2f   %s', [FRows[i].Subgroup, FXbar[i],
          FZ[i], RuleName(FRule[i])]));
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
  finally
    sl.Free;
  end;
end;

procedure TLayaSpcForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
begin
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
      sl.Add(Format('%d,%.5f,%.5f,%.3f,%d,%d,%d', [FRows[i].Subgroup, FXbar[i],
        FRange[i], FZ[i], FRule[i],
        IfThen((i <= High(FLayaFlag)) and (FLayaFlag[i] >= 0), FLayaFlag[i], -1),
        FRows[i].Abnormal]));
    sl.SaveToFile(fn);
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
      LogLine('selftest: running process analysis');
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

procedure TLayaSpcForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaSpcForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaSpcForm.FormDestroy(Sender: TObject);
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
