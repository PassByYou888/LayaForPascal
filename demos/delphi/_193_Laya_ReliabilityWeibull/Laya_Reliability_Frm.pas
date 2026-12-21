unit Laya_Reliability_Frm;
// ============================================================================
//  _193_Laya_ReliabilityWeibull - warranty data, read the way a reliability
//  engineer reads it: a Weibull fit with right censoring, a probability plot
//  that shows whether Weibull is even the right model, and a return-rate
//  forecast per thousand units.
//
//  One hundred and twenty units: some failed inside the warranty window, the
//  rest were still running when the window closed and are therefore censored -
//  dropping them would bias the fit badly, which is exactly why the estimator
//  takes a censoring flag rather than a clean sample.
//
//  The engineering judgement this demo isolates: a unit killed by the customer
//  wiring the input to the wrong voltage is not a reliability failure, and
//  counting it inflates the early-failure rate. The repair engineer's free-text
//  work order says which is which; laya reads that text and flags misuse. The
//  window then refits without those units and shows both B10 lives and both
//  warranty forecasts side by side. The decision of what to exclude stays with
//  the human coding.
//
//  Files, all next to the exe:
//      _193_Laya_ReliabilityWeibull_service.json   endpoint
//      _193_Laya_ReliabilityWeibull_data.csv       unit|hours|failed|mode|note
//      _193_Laya_ReliabilityWeibull_run.log        event log
//      _193_Laya_ReliabilityWeibull_stats.csv      parameters and forecast
//      _193_Laya_ReliabilityWeibull_screen.png     screenshot on close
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
  TUnitRow = record
    Unit_: Integer;
    Hours: Double;
    Failed: Integer;
    Mode: string;
    Note: string;
  end;

  TFit = record
    Ready: Boolean;
    Label_: string;
    N, Fails: Integer;
    Shape, Scale, SEShape, SEScale: Double;
    LogL: Double;
    B1, B10, B50, MTTF: Double;
  end;

  TLayaReliabilityForm = class(TForm)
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
    FRows: array of TUnitRow;
    FRendered: Boolean;
    FState, FQuestions: TZ_JsonObject;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FBuilt: Boolean;
    FAll, FClean: TFit;
    FCensored: Integer;
    FMisuseCount: Integer;
    FModeCounts: array [0 .. 3] of Integer;   // early, wear, misuse, other
    FPlotX, FPlotY: TDoubleArray;
    FLayaMisuse: array of Integer;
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
    function DoFit(const Label_: string; ExcludeMisuseLaya: Boolean;
      ExcludeMisuseHuman: Boolean): TFit;
    procedure RenderAll;
    procedure DrawProbPlot;
    procedure DrawForecast;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
  public
    property BaseName: string read FBaseName;
  end;

var
  LayaReliabilityForm: TLayaReliabilityForm;

implementation

{$R *.dfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  HOURS_PER_MONTH = 240;      // 8 h a day x 30 d - a realistic duty cycle
  WARRANTY_MONTHS = 24;
  FLEET = 1000;

procedure TLayaReliabilityForm.FormCreate(Sender: TObject);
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
  lblMainNote.Caption := '尚未运行：连接服务后点【运行可靠性分析】。';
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

{ Format: unit|hours|failed|mode|note }
procedure TLayaReliabilityForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i, p: Integer;
  line: string;
  f: TArray<string>;
  m: string;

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
        if Length(f) < 4 then
          Continue;
        p := Length(FRows);
        SetLength(FRows, p + 1);
        FRows[p].Unit_ := StrToIntDef(Field(0), p + 1);
        FRows[p].Hours := StrToFloatDef(Field(1), 0);
        FRows[p].Failed := StrToIntDef(Field(2), 0);
        FRows[p].Mode := LowerCase(Field(3));
        FRows[p].Note := Field(4);
      end;
  finally
    sl.Free;
  end;

  FCensored := 0;
  FMisuseCount := 0;
  for i := 0 to 3 do
    FModeCounts[i] := 0;
  for i := 0 to High(FRows) do
    begin
      if FRows[i].Failed = 0 then
        Inc(FCensored);
      m := FRows[i].Mode;
      if FRows[i].Failed = 1 then
        begin
          if m = 'early' then
            Inc(FModeCounts[0])
          else if m = 'wear' then
            Inc(FModeCounts[1])
          else if m = 'misuse' then
            begin
              Inc(FModeCounts[2]);
              Inc(FMisuseCount);
            end
          else
            Inc(FModeCounts[3]);
        end;
    end;

  FLog.Write_(Format('data       : %d units, %d failed, %d censored from %s',
    [Length(FRows), Length(FRows) - FCensored, FCensored, ExtractFileName(fn)]));

  mmoData.Lines.Clear;
  mmoData.Lines.Add(Format('共 %d 台（失效 %d，保修期满仍正常 %d）',
    [Length(FRows), Length(FRows) - FCensored, FCensored]));
  mmoData.Lines.Add(Format('人工分类：早期 %d，耗损 %d，误用 %d，其它 %d',
    [FModeCounts[0], FModeCounts[1], FModeCounts[2], FModeCounts[3]]));
  for i := 0 to High(FRows) do
    begin
      if i >= 60 then
        begin
          mmoData.Lines.Add('… 其余 ' + IntToStr(Length(FRows) - 60) + ' 台见 csv');
          Break;
        end;
      mmoData.Lines.Add(Format('%3d %6.0fh %s %s', [FRows[i].Unit_, FRows[i].Hours,
        IfThen(FRows[i].Failed = 1, '失效', '正常'), FRows[i].Mode]));
    end;
end;

procedure TLayaReliabilityForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.Perform(EM_LINESCROLL, 0, mmoLog.Lines.Count);
end;

procedure TLayaReliabilityForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaReliabilityForm.UpdateBusy;
begin
  btnRun.Enabled := FServiceReady and (not FRunner.Busy);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaReliabilityForm.AttachService;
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

procedure TLayaReliabilityForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaReliabilityForm.AttachDone;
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
  SetStatus('服务就绪，可以运行可靠性分析');
  UpdateBusy;
end;

procedure TLayaReliabilityForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      FClient.Disconnect;
      FServiceReady := False;
      btnRun.Enabled := False;
    end;
  AttachService;
end;

procedure TLayaReliabilityForm.btnRunClick(Sender: TObject);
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

function TLayaReliabilityForm.DoFit(const Label_: string; ExcludeMisuseLaya: Boolean;
  ExcludeMisuseHuman: Boolean): TFit;
var
  T: TDoubleArray;
  E: TBoolArray;
  i, n, k: Integer;
  Skip: Boolean;
begin
  Result.Ready := False;
  Result.Label_ := Label_;
  SetLength(T, 0);
  SetLength(E, 0);
  for i := 0 to High(FRows) do
    begin
      Skip := False;
      if ExcludeMisuseHuman and (FRows[i].Mode = 'misuse') then
        Skip := True;
      if ExcludeMisuseLaya and (i <= High(FLayaMisuse)) and (FLayaMisuse[i] = 1) then
        Skip := True;
      if Skip then
        Continue;
      n := Length(T);
      SetLength(T, n + 1);
      SetLength(E, n + 1);
      T[n] := FRows[i].Hours;
      E[n] := FRows[i].Failed = 1;
    end;
  Result.N := Length(T);
  Result.Fails := 0;
  for i := 0 to High(E) do
    if E[i] then
      Inc(Result.Fails);
  if (Result.N < 10) or (Result.Fails < 5) then
    Exit;

  if not StatWeibullFit(T, E, Result.Shape, Result.Scale, Result.LogL) then
    Exit;
  StatWeibullSE(T, E, Result.Shape, Result.Scale, Result.SEShape, Result.SEScale);

  Result.B1 := StatWeibullQuantile(0.01, Result.Shape, Result.Scale);
  Result.B10 := StatWeibullQuantile(0.10, Result.Shape, Result.Scale);
  Result.B50 := StatWeibullQuantile(0.50, Result.Shape, Result.Scale);
  Result.MTTF := Result.Scale * Exp(StatLogGamma(1 + 1 / Result.Shape));
  Result.Ready := True;

  // Probability-plot points are rebuilt by the caller for the primary fit only.
  k := 0;
end;

procedure TLayaReliabilityForm.Analyse;
var
  i, j, nFail, k: Integer;
  T: TDoubleArray;
  E: TBoolArray;
  Sorted: TIntArray;
  Tmp: Double;
  Idx: Integer;
  F: Double;
  Rank: Integer;
begin
  if Length(FRows) < 10 then
    Exit;

  FAll := DoFit('全部失效（含误用）', False, False);
  FClean := DoFit('剔除误用（人工分类）', False, True);
  FBuilt := FAll.Ready;

  // Empirical CDF on the failures, for the probability plot.
  SetLength(T, 0);
  SetLength(E, 0);
  for i := 0 to High(FRows) do
    if (FRows[i].Failed = 1) and (FRows[i].Hours > 0) then
      begin
        k := Length(T);
        SetLength(T, k + 1);
        T[k] := FRows[i].Hours;
      end;
  nFail := Length(T);
  if nFail < 3 then
    Exit;
  SetLength(Sorted, nFail);
  for i := 0 to nFail - 1 do
    Sorted[i] := i;
  for i := 1 to nFail - 1 do
    begin
      Tmp := T[Sorted[i]];
      Idx := Sorted[i];
      j := i - 1;
      while (j >= 0) and (T[Sorted[j]] > Tmp) do
        begin
          Sorted[j + 1] := Sorted[j];
          Dec(j);
        end;
      Sorted[j + 1] := Idx;
    end;

  SetLength(FPlotX, nFail);
  SetLength(FPlotY, nFail);
  Rank := 0;
  for i := 0 to nFail - 1 do
    begin
      Inc(Rank);
      // Median rank (i-0.3)/(n+0.4) avoids the log(0) at the first point.
      F := (Rank - 0.3) / (nFail + 0.4);
      FPlotX[i] := Ln(Max(T[Sorted[i]], 0.5));
      FPlotY[i] := Ln(-Ln(1 - F));
    end;
end;

procedure TLayaReliabilityForm.RunStats;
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
      SetStatus('统计失败：有效样本不足');
      Exit;
    end;
  RenderAll;
  SetStatus(Format('统计完成：形状 %.2f，B10 %.0f h，MTTF %.0f h',
    [FAll.Shape, FAll.B10, FAll.MTTF]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;
end;

procedure TLayaReliabilityForm.RunLaya;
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
    LayaAddNoul(FQuestions, 'misuse',
      'Does `record` (a repair work order) describe customer misuse such as wrong supply voltage, water ingress, dropped unit or unauthorised modification, rather than a failure of the product itself?');
    FStates := TStringList.Create;
    for i := 0 to uniq.Count - 1 do
      FStates.Add(uniq[i]);
    LogLine(Format('laya       : %d units, %d distinct work orders to ask',
      [Length(FRows), uniq.Count]));
  finally
    uniq.Free;
  end;

  TLayaBusy.Show(Self, '正在计算…', '正在判读维修工单里的误用（Weibull 拟合已先行给出）');
  FRunner.Start(EvalWork, EvalDone);
  UpdateBusy;
end;

procedure TLayaReliabilityForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 8, 'record');
end;

procedure TLayaReliabilityForm.EvalDone;
var
  i, idx: Integer;
  a: TLayaAnswer;
  res: TLayaResult;
  uniq: array of Integer;
  FL: TFit;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  SetLength(FLayaMisuse, Length(FRows));
  for i := 0 to High(FRows) do
    FLayaMisuse[i] := Ord(FRows[i].Mode = 'misuse');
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
            a := res.Answer('misuse');
            if not a.HasNoul then
              Continue;
            uniq[i] := IfThen(a.Noul >= 0.5, 1, 0);
          end;
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniq)) and (uniq[idx] >= 0) then
              begin
                FLayaMisuse[i] := uniq[idx];
                Inc(FLayaAsked);
                if FLayaMisuse[i] = Ord(FRows[i].Mode = 'misuse') then
                  Inc(FLayaAgree);
                if (FLayaMisuse[i] = 1) and (FRows[i].Mode = 'misuse') then
                  Inc(FLayaTP);
                if (FLayaMisuse[i] = 1) and (FRows[i].Mode <> 'misuse') then
                  Inc(FLayaFP);
                if (FLayaMisuse[i] = 0) and (FRows[i].Mode = 'misuse') then
                  Inc(FLayaFN);
              end;
          end;
      end;

    if FLayaAsked > 0 then
      LogLine(Format('laya vs human misuse: %d/%d agree (hit %d, false-alarm %d, miss %d)',
        [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));

    FL := DoFit('剔除 laya 判读的误用', True, False);
    if FL.Ready then
      LogLine(Format('laya clean fit: shape %.2f B10 %.0f h', [FL.Shape, FL.B10]));

    FillTable;
    if FLayaAsked > 0 then
      SetStatus(Format('完成：B10 %.0f h（剔除误用后 %.0f h）；laya 误用判读 %d/%d 一致',
        [FAll.B10, FClean.B10, FLayaAgree, FLayaAsked]))
    else
      SetStatus(Format('统计完成：形状 %.2f，B10 %.0f h，MTTF %.0f h',
        [FAll.Shape, FAll.B10, FAll.MTTF]));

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

procedure TLayaReliabilityForm.RenderAll;
begin
  FRendered := True;
  DrawProbPlot;
  DrawForecast;
end;

procedure TLayaReliabilityForm.DrawProbPlot;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i: Integer;
  XLo, XHi, YLo, YHi: Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'failures', lcPoints, LayaChartPalette(0));
  for i := 0 to High(FPlotX) do
    LayaSeriesAdd(S[0], FPlotX[i], FPlotY[i]);

  XLo := StatMin(FPlotX);
  XHi := StatMax(FPlotX);
  YLo := StatMin(FPlotY);
  YHi := StatMax(FPlotY);
  if XHi - XLo < 0.5 then
    begin
      XHi := XLo + 0.5;
      YLo := YLo - 0.25;
    end;
  // Fitted line in ln-ln space: ln(-ln(1-F)) = k*ln(t) - k*ln(scale).
  LayaSeriesStart(S[1], 'Weibull fit', lcLine, LayaChartPalette(3));
  LayaSeriesAdd(S[1], XLo, FAll.Shape * XLo - FAll.Shape * Ln(FAll.Scale));
  LayaSeriesAdd(S[1], XHi, FAll.Shape * XHi - FAll.Shape * Ln(FAll.Scale));

  Opt := LayaChartDefaults;
  Opt.Title := 'Weibull probability plot (ln t vs ln(-ln(1-F)))';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := XLo - 0.2;
  Opt.XMax := XHi + 0.2;
  Opt.AutoY := False;
  Opt.YMin := YLo - 0.4;
  Opt.YMax := YHi + 0.4;
  Opt.XDecimals := 1;
  Opt.YDecimals := 1;
  Opt.TickCount := 5;
  Opt.PadLeft := 48;
  Opt.PadBottom := 24;

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaDrawRaster(imgMain.Canvas, R, Rect(0, 0, imgMain.Width, imgMain.Height));
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    '点落成一条直线，单一 Weibull 才成立；斜率即形状 k=%.2f（k<1 早期，k≈1 随机，k>1 耗损）。'
    + '点成折线说明是混合失效模式，本次 %d 个失效点。',
    [FAll.Shape, Length(FPlotX)]);
end;

procedure TLayaReliabilityForm.DrawForecast;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  m: Integer;
  H, V1, V2, MaxV: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'all failures', lcBars, LayaChartPalette(2));
  LayaSeriesStart(S[1], 'excl. misuse', lcLine, LayaChartPalette(1));
  MaxV := 1;
  for m := 6 to 36 do
    begin
      if (m mod 6) <> 0 then
        Continue;
      H := m * HOURS_PER_MONTH;
      V1 := FLEET * StatWeibullCdf(H, FAll.Shape, FAll.Scale);
      LayaSeriesAdd(S[0], m, V1);
      MaxV := Max(MaxV, V1);
      if FClean.Ready then
        begin
          V2 := FLEET * StatWeibullCdf(H, FClean.Shape, FClean.Scale);
          LayaSeriesAdd(S[1], m, V2);
          MaxV := Max(MaxV, V2);
        end;
    end;

  Opt := LayaChartDefaults;
  Opt.Title := 'Cumulative returns per 1000 units';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 39;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := MaxV * 1.2;
  Opt.XDecimals := 0;
  Opt.YDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 48;
  Opt.PadBottom := 24;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkV(WARRANTY_MONTHS, RColor(210, 96, 96, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaDrawRaster(imgSecond.Canvas, R, Rect(0, 0, imgSecond.Width, imgSecond.Height));
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption := Format(
    '横轴月（按每天 8 h 折算），红竖线 = %d 月保修截止；24 月每千台返修 %.0f 台。',
    [WARRANTY_MONTHS, FLEET * StatWeibullCdf(WARRANTY_MONTHS * HOURS_PER_MONTH,
    FAll.Shape, FAll.Scale)]);
end;

{ ------------------------------------------------------------------- tables - }

procedure TLayaReliabilityForm.FillTable;
var
  sl: TStringList;
  H24: Double;

  function FitLine(const F: TFit): string;
  begin
    if not F.Ready then
      Exit('样本不足');
    Result := Format('n=%d 失效%d  k=%.2f±%.2f  η=%.0f±%.0f h',
      [F.N, F.Fails, F.Shape, F.SEShape, F.Scale, F.SEScale]);
  end;

begin
  H24 := WARRANTY_MONTHS * HOURS_PER_MONTH;
  sl := TStringList.Create;
  try
    sl.Add('可靠性分析 -- 保修期整机失效（右删失 Weibull 极大似然）');
    sl.Add('');
    sl.Add('一、拟合（全部失效）');
    sl.Add('  ' + FitLine(FAll));
    sl.Add(Format('  B1  %.0f h   B10 %.0f h   B50 %.0f h   MTTF %.0f h', [FAll.B1,
      FAll.B10, FAll.B50, FAll.MTTF]));
    sl.Add(Format('  对数似然 %.2f；删失 %d 台（保修期满仍正常，未失效）', [FAll.LogL,
      FCensored]));
    if FAll.Shape < 1 then
      sl.Add('  k<1：早期失效为主，问题是出厂筛选与来料，不是磨损。')
    else if FAll.Shape < 1.3 then
      sl.Add('  k≈1：接近随机失效，改进要靠降低整体失效率。')
    else
      sl.Add('  k>1：耗损型失效，B10 才是该写进合同的寿命指标。');
    sl.Add('');
    sl.Add('二、失效模式（维修工程师分类）');
    sl.Add(Format('  早期 %d，耗损 %d，误用 %d，其它 %d',
      [FModeCounts[0], FModeCounts[1], FModeCounts[2], FModeCounts[3]]));
    sl.Add('');
    sl.Add('三、剔除误用后的重拟合（误用不是可靠性失效）');
    sl.Add('  ' + FitLine(FClean));
    if FClean.Ready then
      sl.Add(Format('  B10 %.0f h（剔除前 %.0f h，变化 %+.0f%%）；MTTF %.0f h',
        [FClean.B10, FAll.B10, (FClean.B10 / Max(FAll.B10, 1) - 1) * 100, FClean.MTTF]));
    sl.Add('');
    sl.Add('四、保修预测（每 1000 台累计返修）');
    sl.Add('  时点      全部       剔除误用');
    sl.Add(Format('  12 月     %6.0f      %6.0f', [FLEET * StatWeibullCdf(12 * HOURS_PER_MONTH,
      FAll.Shape, FAll.Scale), FLEET * StatWeibullCdf(12 * HOURS_PER_MONTH,
      FClean.Shape, FClean.Scale)]));
    sl.Add(Format('  24 月     %6.0f      %6.0f', [FLEET * StatWeibullCdf(H24,
      FAll.Shape, FAll.Scale), FLEET * StatWeibullCdf(H24, FClean.Shape, FClean.Scale)]));
    sl.Add(Format('  36 月     %6.0f      %6.0f', [FLEET * StatWeibullCdf(36 * HOURS_PER_MONTH,
      FAll.Shape, FAll.Scale), FLEET * StatWeibullCdf(36 * HOURS_PER_MONTH,
      FClean.Shape, FClean.Scale)]));
    sl.Add('  预测只对“保修期内返回”的样本负责：未返回的机器按删失处理，');
    sl.Add('  如果现场还有大量不报修的失效，这张表就会系统性低估。');
    sl.Add('');
    sl.Add('五、laya 读维修工单（误用判读）');
    if FLayaAsked > 0 then
      begin
        sl.Add(Format('  与人工分类一致 %d/%d（命中 %d、误报 %d、漏报 %d）。',
          [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));
        sl.Add('  剔除范围是否采纳仍由工程师签字，模型只提供候选清单。');
      end
    else
      sl.Add('  未运行（服务未连接）。');
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

procedure TLayaReliabilityForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# fit');
    sl.Add('label,n,fails,shape,se_shape,scale,se_scale,b1,b10,b50,mttf,logl');
    sl.Add(Format('all,%d,%d,%.4f,%.4f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.3f',
      [FAll.N, FAll.Fails, FAll.Shape, FAll.SEShape, FAll.Scale, FAll.SEScale,
      FAll.B1, FAll.B10, FAll.B50, FAll.MTTF, FAll.LogL]));
    if FClean.Ready then
      sl.Add(Format('clean,%d,%d,%.4f,%.4f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.3f',
        [FClean.N, FClean.Fails, FClean.Shape, FClean.SEShape, FClean.Scale,
        FClean.SEScale, FClean.B1, FClean.B10, FClean.B50, FClean.MTTF, FClean.LogL]));
    sl.Add('');
    sl.Add('# forecast_per_1000');
    sl.Add('months,all,clean');
    sl.Add(Format('12,%.1f,%.1f', [FLEET * StatWeibullCdf(12 * HOURS_PER_MONTH,
      FAll.Shape, FAll.Scale), FLEET * StatWeibullCdf(12 * HOURS_PER_MONTH,
      FClean.Shape, FClean.Scale)]));
    sl.Add(Format('24,%.1f,%.1f', [FLEET * StatWeibullCdf(24 * HOURS_PER_MONTH,
      FAll.Shape, FAll.Scale), FLEET * StatWeibullCdf(24 * HOURS_PER_MONTH,
      FClean.Shape, FClean.Scale)]));
    sl.Add(Format('36,%.1f,%.1f', [FLEET * StatWeibullCdf(36 * HOURS_PER_MONTH,
      FAll.Shape, FAll.Scale), FLEET * StatWeibullCdf(36 * HOURS_PER_MONTH,
      FClean.Shape, FClean.Scale)]));
    sl.SaveToFile(fn);
    LogLine('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaReliabilityForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaReliabilityForm.TimerTick(Sender: TObject);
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
      LogLine('selftest: running reliability analysis');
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

procedure TLayaReliabilityForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaReliabilityForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaReliabilityForm.FormDestroy(Sender: TObject);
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
