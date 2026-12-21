unit _193_Laya_ReliabilityWeibull_LCL_Frm;
// ============================================================================
//  _193_Laya_ReliabilityWeibull_LCL - warranty data, read the way a reliability
//  engineer reads it: a Weibull fit with right censoring, a probability plot
//  that shows whether Weibull is even the right model, and a return-rate
//  forecast per thousand units.
//  Lazarus / LCL port of S:\LayaPascal_Demo\_193_Laya_ReliabilityWeibull (VCL).
//
//  One hundred and twenty units: some failed inside the warranty window, the rest
//  were still running when the window closed and are therefore censored -
//  dropping them would bias the fit badly, which is why the estimator takes a
//  censoring flag rather than a clean sample.
//
//  The engineering judgement this demo isolates: a unit killed by the customer
//  wiring the input to the wrong voltage is not a reliability failure, and
//  counting it inflates the early-failure rate. The repair engineer's free-text
//  work order says which is which; laya reads that text and flags misuse. The
//  window then refits without those units and shows both B10 lives and both
//  warranty forecasts side by side. What to exclude stays a human decision.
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
  { One unit returned inside the warranty window. Hours is time in service,
    Failed 1 = it failed, 0 = still running when the window closed (censored).
    Mode is the repair engineer's rough class, used only for the grouping table. }
  TUnitRow = record
    UnitNo: Integer;
    Hours: Double;
    Failed: Integer;
    Mode: string;
    Note: string;
  end;

  { One Weibull fit plus the lives a warranty contract quotes. }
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
    FRows: array of TUnitRow;
    FRendered: Boolean;
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: QWord;
    FBatch: TLayaBatchResult;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBuilt: Boolean;
    FAll, FClean, FLaya: TFit;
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
    function DoFit(const ALabel: string; ExcludeMisuseLaya: Boolean;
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

{$R *.lfm}

const
  SELFTEST_RUN_DELAY = 2200;
  SELFTEST_SETTLE = 1600;
  ATTACH_GIVE_UP_MS = 3000;
  AUDIT_MIN_WIDTH = 1100;
  HOURS_PER_MONTH = 240;      // 8 h a day x 30 d - a realistic duty cycle
  WARRANTY_MONTHS = 24;
  FLEET = 1000;
  MODE_EARLY = 'early';
  MODE_WEAR = 'wear';
  MODE_MISUSE = 'misuse';

  { The author's hundred and twenty units, embedded so the bare exe reproduces
    the published fit in any folder. Format: unit|hours|failed|mode|note }
  STARTER: array [0 .. 119] of string = (
    '1|175|1|misuse|误用：用户电压接错，输入端烧毁',
    '2|3168|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '3|4248|1|misuse|误用：用户电压接错，输入端烧毁',
    '4|1203|1|incoming|来料：电容批次不良，同批次多台同位置失效',
    '5|4407|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '6|2985|1|misuse|误用：用户电压接错，输入端烧毁',
    '7|5271|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '8|5840|0||到保修截止未失效（删失）',
    '9|5840|0||到保修截止未失效（删失）',
    '10|5840|0||到保修截止未失效（删失）',
    '11|2273|1|misuse|误用：用户电压接错，输入端烧毁',
    '12|5840|0||到保修截止未失效（删失）',
    '13|3714|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '14|3124|1|misuse|误用：用户电压接错，输入端烧毁',
    '15|5840|0||到保修截止未失效（删失）',
    '16|5840|0||到保修截止未失效（删失）',
    '17|40|1|early|早期失效：装机后不久无输出，电源板虚焊',
    '18|5840|0||到保修截止未失效（删失）',
    '19|2747|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '20|5840|0||到保修截止未失效（删失）',
    '21|4556|1|misuse|误用：用户电压接错，输入端烧毁',
    '22|5840|0||到保修截止未失效（删失）',
    '23|5840|0||到保修截止未失效（删失）',
    '24|5840|0||到保修截止未失效（删失）',
    '25|5840|0||到保修截止未失效（删失）',
    '26|5840|0||到保修截止未失效（删失）',
    '27|5840|0||到保修截止未失效（删失）',
    '28|5840|0||到保修截止未失效（删失）',
    '29|5840|0||到保修截止未失效（删失）',
    '30|5840|0||到保修截止未失效（删失）',
    '31|5840|0||到保修截止未失效（删失）',
    '32|5840|0||到保修截止未失效（删失）',
    '33|3128|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '34|1661|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '35|5840|0||到保修截止未失效（删失）',
    '36|5840|0||到保修截止未失效（删失）',
    '37|1389|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '38|5840|0||到保修截止未失效（删失）',
    '39|3073|1|misuse|误用：用户电压接错，输入端烧毁',
    '40|163|1|early|早期失效：装机后不久无输出，电源板虚焊',
    '41|5058|1|misuse|误用：用户电压接错，输入端烧毁',
    '42|4274|1|misuse|误用：用户电压接错，输入端烧毁',
    '43|4789|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '44|5840|0||到保修截止未失效（删失）',
    '45|3968|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '46|5840|0||到保修截止未失效（删失）',
    '47|643|1|misuse|误用：用户电压接错，输入端烧毁',
    '48|3129|1|incoming|来料：电容批次不良，同批次多台同位置失效',
    '49|5343|1|misuse|误用：用户电压接错，输入端烧毁',
    '50|5840|0||到保修截止未失效（删失）',
    '51|5840|0||到保修截止未失效（删失）',
    '52|5840|0||到保修截止未失效（删失）',
    '53|5695|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '54|5840|0||到保修截止未失效（删失）',
    '55|5326|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '56|5840|0||到保修截止未失效（删失）',
    '57|4411|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '58|2442|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '59|5790|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '60|5840|0||到保修截止未失效（删失）',
    '61|3194|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '62|2537|1|incoming|来料：电容批次不良，同批次多台同位置失效',
    '63|662|1|incoming|来料：电容批次不良，同批次多台同位置失效',
    '64|5840|0||到保修截止未失效（删失）',
    '65|1960|1|misuse|误用：用户电压接错，输入端烧毁',
    '66|5840|0||到保修截止未失效（删失）',
    '67|392|1|misuse|误用：用户电压接错，输入端烧毁',
    '68|4080|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '69|757|1|misuse|误用：用户电压接错，输入端烧毁',
    '70|5145|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '71|5840|0||到保修截止未失效（删失）',
    '72|5840|0||到保修截止未失效（删失）',
    '73|5840|0||到保修截止未失效（删失）',
    '74|5840|0||到保修截止未失效（删失）',
    '75|207|1|early|早期失效：装机后不久无输出，电源板虚焊',
    '76|5840|0||到保修截止未失效（删失）',
    '77|5840|0||到保修截止未失效（删失）',
    '78|5840|0||到保修截止未失效（删失）',
    '79|2849|1|misuse|误用：用户电压接错，输入端烧毁',
    '80|2568|1|incoming|来料：电容批次不良，同批次多台同位置失效',
    '81|3736|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '82|5452|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '83|5840|0||到保修截止未失效（删失）',
    '84|5840|0||到保修截止未失效（删失）',
    '85|2427|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '86|866|1|misuse|误用：用户电压接错，输入端烧毁',
    '87|5840|0||到保修截止未失效（删失）',
    '88|4077|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '89|5840|0||到保修截止未失效（删失）',
    '90|3625|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '91|3569|1|misuse|误用：用户电压接错，输入端烧毁',
    '92|110|1|early|早期失效：装机后不久无输出，电源板虚焊',
    '93|3588|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '94|5039|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '95|5840|0||到保修截止未失效（删失）',
    '96|4252|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '97|5840|0||到保修截止未失效（删失）',
    '98|5344|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '99|4800|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '100|5840|0||到保修截止未失效（删失）',
    '101|5840|0||到保修截止未失效（删失）',
    '102|5840|0||到保修截止未失效（删失）',
    '103|151|1|misuse|误用：用户电压接错，输入端烧毁',
    '104|2639|1|incoming|来料：电容批次不良，同批次多台同位置失效',
    '105|5840|0||到保修截止未失效（删失）',
    '106|4157|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '107|5710|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '108|5840|0||到保修截止未失效（删失）',
    '109|5840|0||到保修截止未失效（删失）',
    '110|5840|0||到保修截止未失效（删失）',
    '111|5840|0||到保修截止未失效（删失）',
    '112|5840|0||到保修截止未失效（删失）',
    '113|5840|0||到保修截止未失效（删失）',
    '114|5840|0||到保修截止未失效（删失）',
    '115|5840|0||到保修截止未失效（删失）',
    '116|3113|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '117|2451|1|misuse|误用：用户电压接错，输入端烧毁',
    '118|5840|0||到保修截止未失效（删失）',
    '119|5455|1|wear|耗损：轴承磨损、噪音增大，属正常磨损',
    '120|5840|0||到保修截止未失效（删失）');

{ The VCL side wrote its csv through TStringList.SaveToFile, which lands as UTF-8
  without a BOM on this payload. Same bytes keeps the A/B hash check exact. }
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

{ Format: unit|hours|failed|mode|note }
procedure TLayaReliabilityForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line, m: string;

  procedure AddRow(const S: string);
  var
    f: array of string;
    n: Integer;
  begin
    f := S.Split(['|']);
    n := Length(FRows);
    SetLength(FRows, n + 1);
    FRows[n].UnitNo := StrToIntDef(Field2(f, 0), n + 1);
    FRows[n].Hours := StrToFloatDef(Field2(f, 1), 0);
    FRows[n].Failed := StrToIntDef(Field2(f, 2), 0);
    FRows[n].Mode := LowerCase(Field2(f, 3));
    FRows[n].Note := Field2(f, 4);
  end;

begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';

  if not FileExists(fn) then
    begin
      // Writing the embedded book out keeps the demo runnable from a bare folder.
      sl := TStringList.Create;
      try
        sl.Add('# unit|hours|failed|mode|note');
        sl.Add('# units returned inside the warranty window; hours = cumulative run hours');
        sl.Add('# failed 1 = failed, 0 = still running at the end of warranty (censored)');
        sl.Add('# mode is the repair engineer coarse class, used for the grouping table only');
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
        if Length(line.Split(['|'])) < 4 then
          Continue;
        AddRow(line);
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
          if m = MODE_EARLY then
            Inc(FModeCounts[0])
          else if m = MODE_WEAR then
            Inc(FModeCounts[1])
          else if m = MODE_MISUSE then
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

  mmoData.Lines.BeginUpdate;
  try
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
        if FRows[i].Failed = 1 then
          line := '失效'
        else
          line := '正常';
        mmoData.Lines.Add(Format('%3d %6.0fh %s %s', [FRows[i].UnitNo, FRows[i].Hours,
          line, FRows[i].Mode]));
      end;
  finally
    mmoData.Lines.EndUpdate;
  end;
end;

procedure TLayaReliabilityForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  // LCL has no EM_LINESCROLL; parking the caret at the end scrolls it there.
  mmoLog.SelStart := Length(mmoLog.Text);
  mmoLog.SelLength := 0;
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

  FAttachTick := GetTickCount64;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(@AttachWork, @AttachDone);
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
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount64 - FAttachTick, FAttachMsg.Text]));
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
      // No bye: an emptied caller table starts the service's idle shutdown.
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

{ Censored Weibull MLE over the rows, optionally dropping the units the human
  coding or laya calls misuse. Censoring is carried by the flag, never by
  deleting the row. }
function TLayaReliabilityForm.DoFit(const ALabel: string; ExcludeMisuseLaya: Boolean;
  ExcludeMisuseHuman: Boolean): TFit;
var
  T: TDoubleArray;
  E: TBoolArray;
  i, n: Integer;
  Skip: Boolean;
begin
  Result.Ready := False;
  Result.Label_ := ALabel;
  SetLength(T, 0);
  SetLength(E, 0);
  for i := 0 to High(FRows) do
    begin
      Skip := False;
      if ExcludeMisuseHuman and (FRows[i].Mode = MODE_MISUSE) then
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
end;

procedure TLayaReliabilityForm.Analyse;
var
  i, j, nFail: Integer;
  T: TDoubleArray;
  Sorted: TIntArray;
  Tmp: Double;
  Idx, Rank: Integer;
  F: Double;
begin
  if Length(FRows) < 10 then
    Exit;

  FAll := DoFit('全部失效（含误用）', False, False);
  FClean := DoFit('剔除误用（人工分类）', False, True);
  FBuilt := FAll.Ready;

  // Empirical CDF on the failures, for the probability plot.
  SetLength(T, 0);
  for i := 0 to High(FRows) do
    if (FRows[i].Failed = 1) and (FRows[i].Hours > 0) then
      begin
        nFail := Length(T);
        SetLength(T, nFail + 1);
        T[nFail] := FRows[i].Hours;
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
  SaveStatsCsv;
  SetStatus(Format('统计完成：形状 %.2f，B10 %.0f h，MTTF %.0f h',
    [FAll.Shape, FAll.B10, FAll.MTTF]));

  if (not FServiceReady) and FSelfTest then
    begin
      FRunDoneTick := GetTickCount64;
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
  FRunner.Start(@EvalWork, @EvalDone);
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
  uniqTxt: array of Integer;
  noulYes: Boolean;
begin
  TLayaBusy.Hide(Self);
  FreeAndNil(FStates);
  FreeAndNil(FQuestions);

  // Default to the human class, so a failed batch cannot silently exclude rows.
  SetLength(FLayaMisuse, Length(FRows));
  for i := 0 to High(FRows) do
    if FRows[i].Mode = MODE_MISUSE then
      FLayaMisuse[i] := 1
    else
      FLayaMisuse[i] := 0;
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
            a := res.Answer('misuse');
            if not a.HasNoul then
              Continue;
            noulYes := a.Noul >= 0.5;
            if noulYes then
              uniqTxt[i] := 1
            else
              uniqTxt[i] := 0;
          end;
        for i := 0 to High(FRows) do
          begin
            idx := FRemarkIndex[i];
            if (idx >= 0) and (idx <= High(uniqTxt)) and (uniqTxt[idx] >= 0) then
              begin
                FLayaMisuse[i] := uniqTxt[idx];
                Inc(FLayaAsked);
                if FLayaMisuse[i] = Ord(FRows[i].Mode = MODE_MISUSE) then
                  Inc(FLayaAgree);
                if (FLayaMisuse[i] = 1) and (FRows[i].Mode = MODE_MISUSE) then
                  Inc(FLayaTP);
                if (FLayaMisuse[i] = 1) and (FRows[i].Mode <> MODE_MISUSE) then
                  Inc(FLayaFP);
                if (FLayaMisuse[i] = 0) and (FRows[i].Mode = MODE_MISUSE) then
                  Inc(FLayaFN);
              end;
          end;
      end;

    if FLayaAsked > 0 then
      LogLine(Format('laya vs human misuse: %d/%d agree (hit %d, false-alarm %d, miss %d)',
        [FLayaAgree, FLayaAsked, FLayaTP, FLayaFP, FLayaFN]));

    if FLayaAsked > 0 then
      begin
        FLaya := DoFit('剔除 laya 判读的误用', True, False);
        if FLaya.Ready then
          LogLine(Format('laya clean fit: shape %.2f B10 %.0f h', [FLaya.Shape, FLaya.B10]));
      end;

    FillTable;
    if FLayaAsked > 0 then
      SetStatus(Format('完成：B10 %.0f h（剔除误用后 %.0f h）；laya 误用判读 %d/%d 一致',
        [FAll.B10, FClean.B10, FLayaAgree, FLayaAsked]))
    else
      SetStatus(Format('统计完成：形状 %.2f，B10 %.0f h，MTTF %.0f h',
        [FAll.Shape, FAll.B10, FAll.MTTF]));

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
  Opt.Title := 'Weibull 概率图（ln t vs ln(-ln(1-F))）';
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
    // In LCL a TImage has no backing surface: hand it a bitmap, not the canvas.
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;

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
  Opt.Title := '每 1000 台累计返修数';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := 39;
  Opt.AutoY := False;
  Opt.YMin := 0;
  Opt.YMax := MaxV * 1.2;
  Opt.XDecimals := 0;
  Opt.YDecimals := 1;
  Opt.TickCount := 5;
  Opt.PadLeft := 48;
  Opt.PadBottom := 24;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkV(WARRANTY_MONTHS, RColor(210, 96, 96, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;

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
      begin
        Result := '样本不足';
        Exit;
      end;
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
        if FLaya.Ready then
          sl.Add('  按 laya 判读剔除后重拟合：' + FitLine(FLaya));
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
  if not FBuilt then
    Exit;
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
    WriteTextNoBom(fn, sl.Text);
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
      LogLine('selftest: running reliability analysis');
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

procedure TLayaReliabilityForm.FormResize(Sender: TObject);
begin
  // Charts are rasters sized to their TImage; a new width needs a repaint.
  if FRendered and (not FRunner.Busy) then
    RenderAll;
end;

procedure TLayaReliabilityForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaReliabilityForm.FormDestroy(Sender: TObject);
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
