unit Laya_StatConsole_Frm;
// ============================================================================
//  _201_Laya_StatConsole - 统计台 · 命令行 + 自然语言指令
//
//  Why this demo exists: the first four demos of the batch all drive the same
//  shape - press a button, wait, read a table. This one has no run button at
//  all: the window is a console, and the work is whatever you typed. The model
//  is used for the one thing a command line cannot do by itself, turning a
//  sentence ("温度和收率有没有关系") into a command with arguments.
//
//  Local maths only for the answers (Laya.Stat / Laya.Chart); laya never
//  computes a number here, it only routes the request.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge,
  Laya.Stat, Laya.Chart;

type
  TStatRow = record
    Batch: string;
    Temp, Yield, Imp: Double;
  end;

  TLayaStatForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    lblLogCaption: TLabel;
    lblService: TLabel;
    mmoLog: TMemo;
    pnlConsole: TPanel;
    mmoCon: TMemo;
    edtCmd: TEdit;
    btnSend: TButton;
    btnClear: TButton;
    lblInputHint: TLabel;
    btnConnect: TButton;
    pnlRight: TPanel;
    lblChartCaption: TLabel;
    imgMain: TImage;
    lblRightNote: TLabel;
    sbMain: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnSendClick(Sender: TObject);
    procedure btnClearClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure edtCmdKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FBaseName: string;
    FRows: array of TStatRow;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest: Boolean;
    FStartTick, FRunDoneTick: Cardinal;
    FSelStep: Integer;
    FBusyCmd: string;
    FPendingCmd: string;
    FOutText: string;
    FChart: TMRaster;
    FHasChart: Boolean;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPicked: string;
    FTopProb: Double;
    FLayaWhy: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure RunCommand(const S: string);
    procedure CmdWork;
    procedure CmdDone;
    procedure ParseWork;
    procedure ParseDone;
    procedure Echo(const S: string);
    procedure EchoLines(const S: string);
    procedure ExecLocal(const Cmd, A1, A2: string);
    procedure DrawChart;
    procedure BuildScatter(const X, Y: TDoubleArray; B0, B1: Double);
    procedure BuildHist(const Cap: string; MinV, Width: Double;
      const Bins: array of Integer; MeanV, SdV: Double);
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    function ColIndex(const Name: string): Integer;
    function ColCaption(Idx: Integer): string;
  end;

var
  LayaStatForm: TLayaStatForm;

implementation

{$R *.dfm}

const
  CMD_HELP =
    '可用命令：' + sLineBreak +
    '  help              这张帮助' + sLineBreak +
    '  data              看前 8 行原始数据' + sLineBreak +
    '  desc              三列的描述统计（n / 均值 / 标准差 / 最小 / 最大）' + sLineBreak +
    '  corr 温度 收率    两列的 Pearson 相关（含 t 与 p）' + sLineBreak +
    '  reg 温度 收率     一元回归 + 散点图（斜率、截距、R²、斜率 CI）' + sLineBreak +
    '  hist 收率         直方图 + 均值 ±2SD 参考线' + sLineBreak +
    '  clr               清屏' + sLineBreak +
    '列名可用中文或英文：温度/temp、收率/yield、杂质/imp';

function Signed(V: Double; Dec: Integer): string;
begin
  if V >= 0 then
    Result := '+' + Format('%.' + IntToStr(Dec) + 'f', [V])
  else
    Result := Format('%.' + IntToStr(Dec) + 'f', [V]);
end;

function TPValue(T: Double; DF: Integer): Double;
begin
  if DF <= 0 then
    begin
      Result := 1;
      Exit;
    end;
  Result := 2 * (1 - StatTCdf(Abs(T), DF));
  if Result < 0 then
    Result := 0;
  if Result > 1 then
    Result := 1;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaStatForm.FormCreate(Sender: TObject);
var
  fn, line: string;
  sl: TStringList;
  i, p: Integer;
  f: TArray<string>;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FStartTick := GetTickCount;
  FRunDoneTick := 0;
  FSelStep := 0;
  FPendingCmd := '';
  FClosing := False;
  FHasChart := False;
  FChart := nil;
  FLayaPicked := '';
  FTopProb := 0;
  FLayaWhy := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if FileExists(fn) then
    begin
      sl := TStringList.Create;
      try
        sl.LoadFromFile(fn, TEncoding.UTF8);
        for i := 0 to sl.Count - 1 do
          begin
            line := Trim(sl[i]);
            if (line = '') or (line[1] = '#') then
              Continue;
            f := line.Split(['|']);
            if Length(f) < 4 then
              Continue;
            if SameText(Trim(f[0]), 'batch') then
              Continue;
            p := Length(FRows);
            SetLength(FRows, p + 1);
            FRows[p].Batch := Trim(f[0]);
            FRows[p].Temp := StrToFloatDef(StringReplace(Trim(f[1]), ',', '.', []), 0);
            FRows[p].Yield := StrToFloatDef(StringReplace(Trim(f[2]), ',', '.', []), 0);
            FRows[p].Imp := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', []), 0);
          end;
      finally
        sl.Free;
      end;
    end;
  FLog.Write_(Format('data       : %d 批 from %s_data.csv',
    [Length(FRows), FBaseName]));

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  mmoCon.Lines.Clear;
  Echo('统计台 · 输入 help 看命令，或者直接说一句话');
  Echo(Format('已载入 %d 批数据（%s_data.csv）', [Length(FRows), FBaseName]));
  Echo('');
  EchoLines(CMD_HELP);
  Echo('');

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  SetStatus('就绪：输入命令或一句话');
end;

procedure TLayaStatForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then
    Exit;
  FClosing := True;
  try
    try
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do
        LogLine('screen error: ' + E.Message);
    end;
    try
      SaveStatsCsv;
    except
      on E: Exception do
        LogLine('stats error: ' + E.Message);
    end;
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

procedure TLayaStatForm.FormDestroy(Sender: TObject);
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
  if FChart <> nil then
    FreeAndNil(FChart);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

procedure TLayaStatForm.FormResize(Sender: TObject);
begin
  if FHasChart then
    DrawChart;
end;

procedure TLayaStatForm.LogLine(const S: string);
begin
  if FLog <> nil then
    FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaStatForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaStatForm.Echo(const S: string);
begin
  mmoCon.Lines.Add(S);
  SendMessage(mmoCon.Handle, EM_SCROLLCARET, 0, 0);
end;

procedure TLayaStatForm.EchoLines(const S: string);
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Text := S;
    for i := 0 to sl.Count - 1 do
      Echo(sl[i]);
  finally
    sl.Free;
  end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaStatForm.AttachService;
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

procedure TLayaStatForm.AttachWork;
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
  if ok then
    FServiceReady := True
  else
    FServiceReady := False;
  if msg = '' then
    msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaStatForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
      Echo('（服务已连接：说人话也能跑）');
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
      Echo('（服务没连上：命令照常用，只是不再解析人话）');
    end;
end;

{ ------------------------------------------------------------------ data --- }

function TLayaStatForm.ColIndex(const Name: string): Integer;
var
  s: string;
begin
  s := LowerCase(Trim(Name));
  if (s = '温度') or (s = 'temp') or (s = 'temp_c') or (s = '') then
    Result := 0
  else if (s = '收率') or (s = 'yield') or (s = 'yield_pct') then
    Result := 1
  else if (s = '杂质') or (s = 'imp') or (s = 'impurity') or (s = 'impurity_ppm') then
    Result := 2
  else
    Result := -1;
end;

function TLayaStatForm.ColCaption(Idx: Integer): string;
begin
  case Idx of
    0: Result := '温度 ℃';
    1: Result := '收率 %';
  else
    Result := '杂质 ppm';
  end;
end;

function ColumnArray(const Rows: array of TStatRow; Idx: Integer): TDoubleArray;
var
  i: Integer;
begin
  SetLength(Result, Length(Rows));
  for i := 0 to High(Rows) do
    case Idx of
      0: Result[i] := Rows[i].Temp;
      1: Result[i] := Rows[i].Yield;
    else
      Result[i] := Rows[i].Imp;
    end;
end;

{ -------------------------------------------------------------- commands --- }

procedure TLayaStatForm.RunCommand(const S: string);
var
  cmd, a1, a2, low: string;
  f: TArray<string>;
  ci: Integer;
begin
  cmd := Trim(S);
  if cmd = '' then
    Exit;
  Echo('> ' + cmd);
  low := LowerCase(cmd);
  f := low.Split([' ', '  ', '，', ','], TStringSplitOptions.ExcludeEmpty);
  if Length(f) = 0 then
    Exit;
  if (f[0] = 'help') or (f[0] = '?') then
    begin
      EchoLines(CMD_HELP);
      Exit;
    end;
  if (f[0] = 'clr') or (f[0] = 'clear') then
    begin
      mmoCon.Lines.Clear;
      Exit;
    end;
  a1 := '';
  a2 := '';
  if (f[0] = 'corr') or (f[0] = 'reg') then
    begin
      if Length(f) >= 2 then
        a1 := f[1];
      if Length(f) >= 3 then
        a2 := f[2];
      ci := ColIndex(a1);
      if ci < 0 then
        a1 := 'temp';
      ci := ColIndex(a2);
      if ci < 0 then
        a2 := 'yield';
    end
  else if f[0] = 'hist' then
    begin
      if Length(f) >= 2 then
        a1 := f[1];
      if ColIndex(a1) < 0 then
        a1 := 'yield';
    end;

  if (f[0] = 'data') or (f[0] = 'desc') or (f[0] = 'corr') or (f[0] = 'reg') or
     (f[0] = 'hist') then
    begin
      FBusyCmd := f[0] + #9 + a1 + #9 + a2;
      TLayaBusy.Show(Self, '正在算…', '命令：' + cmd + '（本地统计，不经过模型）');
      FRunner.Start(CmdWork, CmdDone);
      Exit;
    end;

  { 不是命令 - 交给模型翻译 }
  if not FServiceReady then
    begin
      Echo('看不懂这个命令，服务也没连上，先 help 一下。');
      SetStatus('未识别的命令');
      Exit;
    end;
  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(cmd);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'cmd',
    'Translate the Chinese request into one of the commands of a statistics console. ' +
    'Examples: “温度和收率有没有关系” -> corr; “拟合一条线看看斜率” -> reg; “收率散得厉害吗” -> hist; ' +
    '“先概览一下三个指标” -> desc. When the user asks whether two columns are related, pick corr, not desc.');
  LayaChoiceOption(FQuestions.O['cmd'], 'corr', 'Relationship between two columns, correlation');
  LayaChoiceOption(FQuestions.O['cmd'], 'reg', 'Fit a line, regression, slope, scatter');
  LayaChoiceOption(FQuestions.O['cmd'], 'hist', 'Distribution of one column, histogram, spread');
  LayaChoiceOption(FQuestions.O['cmd'], 'desc', 'Summary of every column, mean, sd, range');
  LayaChoiceOption(FQuestions.O['cmd'], 'data', 'Show the raw records');
  LayaChoiceOption(FQuestions.O['cmd'], 'help', 'List what the console can do');
  LogLine('laya       : 把这句人话交给模型解析：' + cmd);
  TLayaBusy.Show(Self, '正在解析…', 'laya 把这句话翻成一条命令');
  FRunner.Start(ParseWork, ParseDone);
end;

procedure TLayaStatForm.ParseWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do
      FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaStatForm.ParseDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, cmdLine: string;
begin
  TLayaBusy.Hide(Self);
  key := '';
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('cmd');
          key := LowerCase(Trim(string(a.Choice)));
          FLayaPicked := key;
          FTopProb := a.ProbOf(key);
          LogLine(Format('laya       : 解析为 %s（概率 %.2f）', [key, a.ProbOf(key)]));
        end
      else
        LogLine('laya       : 解析失败 res.Ok=False');
    end
  else
    LogLine('laya       : 解析失败 ' + FLayaWhy);

  if key = '' then
    begin
      Echo('模型没给出命令，先 help 一下。');
      SetStatus('解析失败');
      Exit;
    end;
  Echo(Format('（laya 把这句话理解成 %s，把握 %.0f%%；不对就直接敲命令，命令行永远优先）',
    [key, FTopProb * 100]));
  { 模型只给命令，参数按该命令的默认列走 }
  cmdLine := key;
  if key = 'corr' then
    cmdLine := 'corr 温度 收率'
  else if key = 'reg' then
    cmdLine := 'reg 温度 收率'
  else if key = 'hist' then
    cmdLine := 'hist 收率';
  FPendingCmd := cmdLine;
end;

procedure TLayaStatForm.CmdWork;
var
  f: TArray<string>;
begin
  f := FBusyCmd.Split([#9]);
  FOutText := '';
  ExecLocal(f[0], f[1], f[2]);
end;

procedure TLayaStatForm.CmdDone;
begin
  TLayaBusy.Hide(Self);
  if FOutText <> '' then
    EchoLines(FOutText);
  Echo('');
  if FHasChart then
    DrawChart;
  SetStatus('完成：' + FBusyCmd.Replace(#9, ' '));
  LogLine('cmd        : ' + FBusyCmd.Replace(#9, ' ') + ' done');
  if FSelfTest and (FSelStep = 1) then
    FSelStep := 2
  else if FSelfTest and (FSelStep >= 2) then
    FRunDoneTick := GetTickCount;
end;

procedure TLayaStatForm.ExecLocal(const Cmd, A1, A2: string);
var
  sl: TStringList;
  x, y: TDoubleArray;
  i, n, xi, yi: Integer;
  xm, ym, sxx, sxy, syy, r, t, p, b1, b0, se1, sst, sse, r2: Double;
  design: TDoubleMatrix;
  beta: TDoubleArray;
  df: Integer;
  mse: Double;
  mn, mx, bw: Double;
  bins: array of Integer;
  bi: Integer;
  a: TDoubleArray;
begin
  sl := TStringList.Create;
  try
    FHasChart := False;
    if FChart <> nil then
      FreeAndNil(FChart);
    n := Length(FRows);
    if n < 3 then
      begin
        FOutText := '数据太少（n<3），先看 data。';
        Exit;
      end;

    if Cmd = 'help' then
      FOutText := CMD_HELP
    else if Cmd = 'data' then
      begin
        sl.Add('批次      温度℃   收率%   杂质ppm');
        for i := 0 to Min(n, 8) - 1 do
          sl.Add(Format('%-8s %7.1f %7.2f %8.1f',
            [FRows[i].Batch, FRows[i].Temp, FRows[i].Yield, FRows[i].Imp]));
        sl.Add(Format('（共 %d 批，这里只列前 8 批）', [n]));
        FOutText := sl.Text;
      end
    else if Cmd = 'desc' then
      begin
        sl.Add('描述统计（本地计算）');
        sl.Add('列             n      均值        标准差      最小      最大');
        for i := 0 to 2 do
          begin
            a := ColumnArray(FRows, i);
            sl.Add(Format('%-10s %5d %11.3f %11.3f %9.3f %9.3f',
              [ColCaption(i), Length(a), StatMean(a), StatSD(a),
               StatMin(a), StatMax(a)]));
          end;
        FOutText := sl.Text;
      end
    else if (Cmd = 'corr') or (Cmd = 'reg') then
      begin
        xi := ColIndex(A1);
        yi := ColIndex(A2);
        if (xi < 0) or (yi < 0) or (xi = yi) then
          begin
            FOutText := '列名不认识：可用 温度/temp、收率/yield、杂质/imp。';
            Exit;
          end;
        x := ColumnArray(FRows, xi);
        y := ColumnArray(FRows, yi);
        xm := StatMean(x);
        ym := StatMean(y);
        sxx := 0;
        sxy := 0;
        syy := 0;
        for i := 0 to n - 1 do
          begin
            sxx := sxx + Sqr(x[i] - xm);
            syy := syy + Sqr(y[i] - ym);
            sxy := sxy + (x[i] - xm) * (y[i] - ym);
          end;
        if (sxx <= 0) or (syy <= 0) then
          begin
            FOutText := '有一列是常数，算不了。';
            Exit;
          end;
        r := sxy / Sqrt(sxx * syy);
        t := r * Sqrt((n - 2) / Max(1E-12, 1 - r * r));
        p := TPValue(t, n - 2);

        SetLength(design, n);
        for i := 0 to n - 1 do
          begin
            SetLength(design[i], 2);
            design[i][0] := 1;
            design[i][1] := x[i];
          end;
        SetLength(y, n);
        if not StatOLS(y, design, beta, df, mse) then
          begin
            FOutText := 'OLS 没解出来（设计矩阵退化）。';
            Exit;
          end;
        b0 := beta[0];
        b1 := beta[1];
        sst := syy;
        sse := mse * df;
        r2 := 1 - sse / Max(1E-12, sst);
        se1 := Sqrt(mse / sxx);

        sl.Add(Format('%s 与 %s，n = %d', [ColCaption(xi), ColCaption(yi), n]));
        sl.Add(Format('Pearson r = %.4f   t = %.3f   p = %.4g',
          [r, t, p]));
        sl.Add(Format('回归：%s = %.4f %s × %s', [ColCaption(yi), b0,
          Signed(b1, 4), ColCaption(xi)]));
        sl.Add(Format('斜率标准误 %.4f，95%% CI 约 %s ~ %s',
          [se1, Signed(b1 - 2.0 * se1, 4), Signed(b1 + 2.0 * se1, 4)]));
        sl.Add(Format('R² = %.4f，残差标准差 %.4f', [r2, Sqrt(mse)]));

        if Cmd = 'reg' then
          begin
            FHasChart := True;
            BuildScatter(x, y, b0, b1);
            lblChartCaption.Caption := '散点 + 拟合线';
            lblRightNote.Caption := Format(
              '每个点是一批。拟合线是 %s = %.3f %s × %s；R² = %.3f。' +
              '斜率显著（p = %.3g）说明这层关系不是巧合，但别据此外推太远。',
              [ColCaption(yi), b0, Signed(b1, 3), ColCaption(xi), r2, p]);
          end
        else
          begin
            FHasChart := True;
            BuildScatter(x, y, b0, b1);
            lblChartCaption.Caption := '散点（corr 也顺手画出来）';
            lblRightNote.Caption := Format('r = %.3f，p = %.3g。换 reg 看斜率与置信区间。',
              [r, p]);
          end;
        FOutText := sl.Text;
      end
    else if Cmd = 'hist' then
      begin
        xi := ColIndex(A1);
        if xi < 0 then
          xi := 1;
        a := ColumnArray(FRows, xi);
        mn := StatMin(a);
        mx := StatMax(a);
        if mx <= mn then
          mx := mn + 1;
        SetLength(bins, 8);
        for i := 0 to 7 do
          bins[i] := 0;
        bw := (mx - mn) / 8;
        for i := 0 to High(a) do
          begin
            bi := Trunc((a[i] - mn) / bw);
            if bi < 0 then
              bi := 0;
            if bi > 7 then
              bi := 7;
            Inc(bins[bi]);
          end;
        sl.Add(Format('%s 的分布，n = %d，均值 %.3f，标准差 %.3f',
          [ColCaption(xi), Length(a), StatMean(a), StatSD(a)]));
        sl.Add('区间            计数');
        for i := 0 to 7 do
          sl.Add(Format('%7.2f ~%7.2f   %3d',
            [mn + i * bw, mn + (i + 1) * bw, bins[i]]));
        FHasChart := True;
        BuildHist(ColCaption(xi), mn, bw, bins, StatMean(a), StatSD(a));
        lblChartCaption.Caption := '直方图 + 均值 ±2SD';
        lblRightNote.Caption := Format(
          '均值 %.3f，±2SD 带 %.3f ~ %.3f。落在带外的批次值得单独看工艺记录。',
          [StatMean(a), StatMean(a) - 2 * StatSD(a), StatMean(a) + 2 * StatSD(a)]);
        FOutText := sl.Text;
      end
    else
      FOutText := '未知命令：' + Cmd;
  finally
    sl.Free;
  end;
end;

procedure TLayaStatForm.BuildScatter(const X, Y: TDoubleArray; B0, B1: Double);
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  i: Integer;
  x0, x1: Double;
begin
  if FChart <> nil then
    FreeAndNil(FChart);
  SetLength(S, 2);
  LayaSeriesStart(S[0], '批次', lcPoints, LayaChartPalette(1));
  for i := 0 to High(X) do
    LayaSeriesAdd(S[0], X[i], Y[i]);
  LayaSeriesStart(S[1], '拟合线', lcLine, LayaChartPalette(0));
  x0 := StatMin(X);
  x1 := StatMax(X);
  LayaSeriesAdd(S[1], x0, B0 + B1 * x0);
  LayaSeriesAdd(S[1], x1, B0 + B1 * x1);

  Opt := LayaChartDefaults;
  Opt.Title := 'scatter + fit';
  Opt.XCaption := 'temp';
  Opt.YCaption := 'yield';
  Opt.ShowLegend := True;
  Opt.PadTop := 30;
  Opt.PadBottom := 30;
  Th := LayaDrawTheme;
  FChart := LayaChartRender(S, 640, 480, Opt, Th);
end;

procedure TLayaStatForm.BuildHist(const Cap: string; MinV, Width: Double;
  const Bins: array of Integer; MeanV, SdV: Double);
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  i: Integer;
begin
  if FChart <> nil then
    FreeAndNil(FChart);
  SetLength(S, 1);
  LayaSeriesStart(S[0], 'count', lcBars, LayaChartPalette(2));
  for i := 0 to High(Bins) do
    LayaSeriesAdd(S[0], MinV + (i + 0.5) * Width, Bins[i]);

  Opt := LayaChartDefaults;
  Opt.Title := 'histogram';
  Opt.XCaption := 'value';
  Opt.YCaption := 'count';
  Opt.ShowLegend := False;
  Opt.PadTop := 30;
  Opt.PadBottom := 30;
  Opt.AutoX := False;
  Opt.XMin := MinV;
  Opt.XMax := MinV + Width * (High(Bins) + 1);
  SetLength(Opt.Marks, 3);
  Opt.Marks[0] := LayaMarkV(MeanV, RColor(210, 96, 96, 255));
  Opt.Marks[1] := LayaMarkV(MeanV - 2 * SdV, RColor(150, 150, 150, 255));
  Opt.Marks[2] := LayaMarkV(MeanV + 2 * SdV, RColor(150, 150, 150, 255));
  Th := LayaDrawTheme;
  FChart := LayaChartRender(S, 640, 480, Opt, Th);
end;

procedure TLayaStatForm.DrawChart;
begin
  if FChart = nil then
    Exit;
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  LayaDrawRaster(imgMain.Canvas, FChart, Rect(0, 0, imgMain.Width, imgMain.Height));
  imgMain.Invalidate;
end;

procedure TLayaStatForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  a: TDoubleArray;
begin
  sl := TStringList.Create;
  try
    sl.Add('# stat console');
    sl.Add('batches');
    sl.Add(IntToStr(Length(FRows)));
    sl.Add('');
    sl.Add('# columns');
    sl.Add('column,mean,sd,min,max');
    for i := 0 to 2 do
      begin
        a := ColumnArray(FRows, i);
        sl.Add(Format('%s,%.4f,%.4f,%.4f,%.4f',
          [ColCaption(i), StatMean(a), StatSD(a), StatMin(a), StatMax(a)]));
      end;
    sl.Add('');
    sl.Add('# last command');
    sl.Add('laya_picked,' + FLayaPicked);
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

{ ------------------------------------------------------------------- ui ---- }

procedure TLayaStatForm.btnSendClick(Sender: TObject);
var
  s: string;
begin
  s := Trim(edtCmd.Text);
  if s = '' then
    Exit;
  edtCmd.Text := '';
  RunCommand(s);
end;

procedure TLayaStatForm.edtCmdKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_RETURN then
    begin
      Key := 0;
      btnSendClick(nil);
    end;
end;

procedure TLayaStatForm.btnClearClick(Sender: TObject);
begin
  mmoCon.Lines.Clear;
  Echo('统计台 · 输入 help 看命令');
end;

procedure TLayaStatForm.btnConnectClick(Sender: TObject);
begin
  if FAttachPending or FRunner.Busy then
    Exit;
  AttachService;
  FAttachPending := True;
  TLayaBusy.Show(Self, '正在连接…', 'laya 服务启动中，界面先锁住');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaStatForm.TimerTick(Sender: TObject);
begin
  if FClosing then
    Exit;
  if (FPendingCmd <> '') and (not FRunner.Busy) then
    begin
      FSelStep := 3;
      RunCommand(FPendingCmd);
      FPendingCmd := '';
      Exit;
    end;
  if FSelfTest then
    begin
      if (not FServiceReady) and (not FAttachPending) and
         (GetTickCount - FStartTick > 600) and (FSelStep = 0) then
        begin
          AttachService;
          FAttachPending := True;
          FRunner.Start(AttachWork, AttachDone);
        end;
      if FServiceReady and (not FRunner.Busy) and (FSelStep = 0) then
        begin
          FSelStep := 1;
          RunCommand('reg 温度 收率');
        end;
      if (FSelStep = 2) and (not FRunner.Busy) then
        begin
          FSelStep := 3;
          RunCommand('温度和收率到底有没有关系？顺便看看分布');
        end;
      if (FRunDoneTick > 0) and (GetTickCount - FRunDoneTick > 1200) then
        begin
          FRunDoneTick := 0;
          Close;
        end;
    end;
end;

end.
