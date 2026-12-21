unit _199_Laya_StreamSpc_LCL_Frm;
// ============================================================================
//  Streaming SPC board - LCL port.
//
//  Every 150 ms a new wafer lands. Three monitors run side by side: the X chart
//  (3 sigma), an EWMA (lambda 0.2, L=3) and a two-sided CUSUM (k=0.5, h=5). The
//  limits are frozen from the first 20 wafers - that is the SPC rule, you do not
//  move the limits while you watch the data.
//
//  The statistical point: the X chart is nearly blind to a 1.5 sigma drift, the
//  CUSUM is not. When the alarm lights up, the only button that makes sense is
//  调机 - it logs one intervention and shifts the measurement centre back.
//
//  laya reads the maintenance log and decides whether the shift is explained by
//  a known intervention; the local rule (tail mean back to baseline?) has the
//  final word, because a model verdict is not a process decision.
// ============================================================================
{$mode objfpc}{$H+}
{$R *.lfm}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Stat, Laya.Chart,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

const
  SELFTEST_RUN_DELAY = 2400;
  SELFTEST_SETTLE    = 1600;
  BASE_N       = 20;     // baseline window, frozen limits
  EWMA_LAMBDA  = 0.2;
  EWMA_L       = 3.0;
  CUSUM_K      = 0.5;
  CUSUM_H      = 5.0;
  TARGET       = 950.0;

  // Wafer stream, embedded so the exe runs on its own.
  STARTER: array [0..200] of string = (
    '# t|thickness_A|note   target 950 A, sigma 6 A, 每 3 s 一片',
    '30|956.61|',
    '33|942.21|',
    '36|939.10|',
    '39|952.32|',
    '42|946.03|',
    '45|946.61|',
    '48|952.88|',
    '51|958.59|',
    '54|949.59|',
    '57|946.01|',
    '60|948.10|',
    '63|949.50|',
    '66|948.60|',
    '69|941.38|',
    '72|949.42|',
    '75|951.38|',
    '78|949.27|',
    '81|950.70|',
    '84|950.59|',
    '87|939.97|',
    '90|939.39|',
    '93|947.57|',
    '96|947.69|',
    '99|958.64|',
    '102|946.90|',
    '105|938.04|',
    '108|954.65|',
    '111|935.29|',
    '114|960.01|',
    '117|954.75|',
    '120|954.30|',
    '123|953.00|',
    '126|941.29|',
    '129|959.43|',
    '132|941.76|',
    '135|938.18|',
    '138|949.20|',
    '141|945.26|',
    '144|951.72|',
    '147|945.69|',
    '150|958.46|07:40 更换抛光垫，新垫编号 P-2408，首片已做 break-in',
    '153|949.33|',
    '156|961.25|',
    '159|953.55|',
    '162|956.19|',
    '165|940.82|',
    '168|948.63|',
    '171|951.34|',
    '174|945.82|',
    '177|953.15|',
    '180|960.90|',
    '183|943.92|',
    '186|951.20|',
    '189|950.46|',
    '192|944.58|',
    '195|943.91|',
    '198|954.88|',
    '201|948.38|',
    '204|957.19|',
    '207|966.09|',
    '210|939.04|',
    '213|951.48|',
    '216|948.68|',
    '219|947.70|',
    '222|957.57|',
    '225|946.52|',
    '228|947.85|',
    '231|950.73|',
    '234|956.27|',
    '237|963.13|',
    '240|951.38|',
    '243|944.12|',
    '246|947.96|',
    '249|961.66|',
    '252|952.51|',
    '255|939.31|',
    '258|954.20|',
    '261|953.87|',
    '264|948.37|',
    '267|949.01|',
    '270|948.67|',
    '273|939.28|',
    '276|958.89|',
    '279|946.46|',
    '282|959.07|',
    '285|943.54|',
    '288|950.65|',
    '291|944.58|',
    '294|954.78|抛光头压力反馈漂，维修班把压力设定值由 3.2 调到 3.5 psi 后复机',
    '297|948.57|',
    '300|955.36|',
    '303|953.39|',
    '306|953.57|',
    '309|966.58|',
    '312|970.70|',
    '315|966.15|',
    '318|948.67|',
    '321|953.43|',
    '324|959.88|',
    '327|959.25|',
    '330|969.01|',
    '333|951.43|',
    '336|965.24|',
    '339|956.14|',
    '342|954.49|',
    '345|948.07|',
    '348|947.99|',
    '351|961.37|',
    '354|947.41|',
    '357|965.53|',
    '360|950.48|',
    '363|957.38|',
    '366|961.52|',
    '369|961.20|',
    '372|954.92|',
    '375|956.30|',
    '378|946.32|',
    '381|951.96|',
    '384|944.45|',
    '387|949.32|',
    '390|947.49|',
    '393|962.73|',
    '396|948.19|',
    '399|963.05|',
    '402|951.60|',
    '405|951.33|',
    '408|953.89|',
    '411|958.94|',
    '414|955.90|',
    '417|958.41|',
    '420|963.60|',
    '423|964.30|',
    '426|956.05|',
    '429|963.38|',
    '432|959.31|',
    '435|963.65|',
    '438|952.13|',
    '441|949.91|',
    '444|943.92|',
    '447|950.61|',
    '450|948.12|',
    '453|945.01|',
    '456|956.27|',
    '459|958.60|',
    '462|942.06|',
    '465|952.48|',
    '468|961.47|',
    '471|950.92|',
    '474|956.03|',
    '477|960.07|',
    '480|957.89|11:20 调机：修正抛光头压力设定值 +0.3 psi',
    '483|948.30|',
    '486|954.94|',
    '489|956.58|',
    '492|967.18|',
    '495|954.85|',
    '498|966.73|',
    '501|959.94|',
    '504|946.03|',
    '507|950.87|',
    '510|959.46|',
    '513|959.10|',
    '516|956.74|',
    '519|958.08|',
    '522|958.46|',
    '525|939.52|',
    '528|960.64|',
    '531|951.79|',
    '534|948.17|',
    '537|950.85|',
    '540|929.94|',
    '543|945.55|',
    '546|954.39|',
    '549|956.65|',
    '552|954.59|',
    '555|956.07|',
    '558|958.36|',
    '561|960.45|',
    '564|960.10|',
    '567|958.09|',
    '570|949.41|',
    '573|951.47|',
    '576|950.10|',
    '579|956.84|',
    '582|950.82|',
    '585|960.60|',
    '588|953.65|',
    '591|942.04|',
    '594|957.28|',
    '597|950.11|',
    '600|948.34|',
    '603|957.23|',
    '606|931.75|',
    '609|945.54|',
    '612|965.15|',
    '615|944.86|',
    '618|957.04|',
    '621|962.85|',
    '624|951.87|',
    '627|951.39|');

type
  TWaferRow = record
    T: Integer;
    V: Double;
    Note: string;
  end;

  TLayaStreamForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    sbMain: TStatusBar;
    pnlBottom: TPanel;
    lblTableCaption: TLabel;
    lblLogCaption: TLabel;
    mmoTable: TMemo;
    mmoLog: TMemo;
    pnlLeft: TPanel;
    lblParamCaption: TLabel;
    lblSpeed: TLabel;
    edSpeed: TEdit;
    lblAlarm: TLabel;
    lblStat: TLabel;
    btnStart: TButton;
    btnPause: TButton;
    btnAdjust: TButton;
    btnConnect: TButton;
    lblService: TLabel;
    pnlRight: TPanel;
    lblMainCaption: TLabel;
    imgMain: TImage;
    lblMainNote: TLabel;
    lblSecondCaption: TLabel;
    imgSecond: TImage;
    lblSecondNote: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnStartClick(Sender: TObject);
    procedure btnPauseClick(Sender: TObject);
    procedure btnAdjustClick(Sender: TObject);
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
    FAttachOk: Boolean;
    FAttachMsg: TPascalString;
    FAttachTick: Cardinal;
    FBatch: TLayaBatchResult;
    FStates: TStringList;
    FQuestions: TZ_JsonObject;
    FRows: array of TWaferRow;
    FIndex: Integer;
    FLive: Boolean;
    FAdjust: Double;
    FMu, FSig: Double;
    FTailMean: Double;
    FEwma: Double;
    FAlarmIdx: Integer;
    FAlarmKind: string;
    FCusHigh, FCusLow: Double;
    FPeakCusHigh, FPeakCusLow: Double;
    FModelAsked, FModelYes: Integer;
    FNoteIdx: TIntArray;
    FAlarms: TStringList;
    FRendered: Boolean;
    FTickCount: Integer;
    procedure LogLine(const S: string);
    procedure SetStatus(const S: string);
    procedure WriteStarterData(const FileName: string);
    procedure LoadRows;
    procedure ResetRun;
    procedure PushOne;
    procedure StepStat;
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AskNotes;
    procedure EvalWork;
    procedure EvalDone;
    procedure RenderAll;
    procedure DrawX;
    procedure DrawCusum;
    procedure FillTable;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure TimerTick(Sender: TObject);
    procedure UpdateBusy;
  end;

var
  LayaStreamForm: TLayaStreamForm;

implementation

function Iff(Cond: Boolean; const A, B: string): string; inline;
begin
  if Cond then Result := A else Result := B;
end;

procedure TLayaStreamForm.LogLine(const S: string);
begin
  FLog.Write_(S);
  if mmoLog.Lines.Count > 400 then
    mmoLog.Lines.Clear;
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  mmoLog.SelStart := mmoLog.GetTextLen;
  mmoLog.SelLength := 0;
end;

procedure TLayaStreamForm.SetStatus(const S: string);
begin
  sbMain.SimpleText := S;
end;

procedure TLayaStreamForm.WriteStarterData(const FileName: string);
var
  fs: TFileStream;
  Buf: UTF8String;
  Bom: array [0..2] of Byte;
  s: string;
  i: Integer;
begin
  // Reference layout: UTF-8 BOM, then every record followed by CRLF+CRLF, and
  // one extra CRLF at the very end (the writer left the trailing blank record).
  s := '';
  for i := 0 to High(STARTER) do
    s := s + STARTER[i] + #13#10 + #13#10;
  s := s + #13#10;
  Buf := UTF8String(s);
  Bom[0] := $EF;
  Bom[1] := $BB;
  Bom[2] := $BF;
  fs := TFileStream.Create(FileName, fmCreate);
  try
    fs.WriteBuffer(Bom[0], 3);
    if Length(Buf) > 0 then
      fs.WriteBuffer(Buf[1], Length(Buf));
  finally
    fs.Free;
  end;
end;

procedure TLayaStreamForm.LoadRows;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  line: string;
  f: TStringArray;
  p: Integer;
begin
  SetLength(FRows, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    begin
      WriteStarterData(fn);
      FLog.Write_('data       : missing, wrote built-in copy ' + ExtractFileName(fn));
    end;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        // FPC keeps the UTF-8 BOM as the three raw bytes EF BB BF, which survive
        // Trim and would turn the comment header into a bogus data row (and
        // wreck sigma). Strip any leading BOM before looking at the marker.
        while (Length(line) >= 3) and (line[1] = #$EF) and (line[2] = #$BB) and
          (line[3] = #$BF) do
          begin
            Delete(line, 1, 3);
            line := Trim(line);
          end;
        if (line = '') or (line[1] = '#') then
          Continue;
        f := line.Split(['|']);
        if Length(f) < 2 then
          Continue;
        p := Length(FRows);
        SetLength(FRows, p + 1);
        FRows[p].T := StrToIntDef(Trim(f[0]), p);
        FRows[p].V := StrToFloatDef(StringReplace(Trim(f[1]), ',', '.', [rfReplaceAll]), 0);
        if Length(f) > 2 then
          FRows[p].Note := Trim(f[2])
        else
          FRows[p].Note := '';
      end;
  finally
    sl.Free;
  end;
  FLog.Write_(Format('data       : %d wafers from %s', [Length(FRows), ExtractFileName(fn)]));
end;

// First 20 wafers set the centre and sigma; every limit afterwards is pinned to
// them. That is what makes the later alarm meaningful.
procedure TLayaStreamForm.ResetRun;
var
  i, n: Integer;
  s: Double;
begin
  n := Min(BASE_N, Length(FRows));
  FMu := 0;
  for i := 0 to n - 1 do
    FMu := FMu + FRows[i].V;
  if n > 0 then
    FMu := FMu / n;
  s := 0;
  for i := 0 to n - 1 do
    s := s + Sqr(FRows[i].V - FMu);
  if n > 1 then
    FSig := Sqrt(s / (n - 1))
  else
    FSig := 1;
  if FSig < 0.5 then
    FSig := 0.5;

  FIndex := 0;
  FEwma := FMu;
  FAdjust := 0;
  FAlarmIdx := -1;
  FAlarmKind := '';
  FCusHigh := 0;
  FCusLow := 0;
  FPeakCusHigh := 0;
  FPeakCusLow := 0;
  FLive := False;
  FAlarms.Clear;
  LogLine(Format('baseline   : 前 %d 片 mu=%.2f sigma=%.2f（目标 %.0f）', [n, FMu, FSig, TARGET]));
end;

// Advance one wafer: EWMA and both CUSUM arms; the first crossing latches the
// alarm with its kind, later crossings do not overwrite it.
procedure TLayaStreamForm.PushOne;
var
  X, Z, SH, SL, H2: Double;
begin
  if FIndex >= Length(FRows) then
    begin
      FLive := False;
      LogLine(Format('stream     : %d 片推完', [Length(FRows)]));
      SetStatus('推流结束：共 ' + IntToStr(FIndex) + ' 片');
      Exit;
    end;

  X := FRows[FIndex].V + FAdjust;

  Z := EWMA_LAMBDA * X + (1 - EWMA_LAMBDA) * FEwma;
  H2 := FMu + EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA));
  SH := FCusHigh + (X - FMu - CUSUM_K * FSig);
  if SH < 0 then
    SH := 0;
  SL := FCusLow - (X - FMu + CUSUM_K * FSig);
  if SL < 0 then
    SL := 0;

  Inc(FIndex);
  FEwma := Z;
  FCusHigh := SH;
  FCusLow := SL;
  if SH > FPeakCusHigh then
    FPeakCusHigh := SH;
  if SL > FPeakCusLow then
    FPeakCusLow := SL;

  if (FAlarmIdx < 0) and ((Abs(Z - FMu) > H2) or (SH > CUSUM_H * FSig) or
     (SL > CUSUM_H * FSig)) then
    begin
      FAlarmIdx := FIndex;
      if SH > CUSUM_H * FSig then
        FAlarmKind := 'CUSUM 上侧累积'
      else if SL > CUSUM_H * FSig then
        FAlarmKind := 'CUSUM 下侧累积'
      else
        FAlarmKind := 'EWMA 越限';
      LogLine(Format('alarm      : 第 %d 片 %s（值 %.1f，EWMA %.1f，EWMA 限 ±%.1f）',
        [FIndex, FAlarmKind, X, Z, EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA))]));
    end;
end;

procedure TLayaStreamForm.StepStat;
var
  i, n, outX: Integer;
  sum, d: Double;
begin
  n := FIndex;
  if n = 0 then
    Exit;
  outX := 0;
  sum := 0;
  for i := 0 to n - 1 do
    begin
      d := FRows[i].V + FAdjust;
      sum := sum + d;
      if (d > FMu + 3 * FSig) or (d < FMu - 3 * FSig) then
        Inc(outX);
    end;

  lblStat.Caption := Format(
    '已推 %d / %d 片' + sLineBreak +
    '基线 mu %.1f  sigma %.2f' + sLineBreak +
    '当前均值 %.1f   超 3σ %d 片' + sLineBreak +
    'CUSUM 峰值 +%.1fσ / -%.1fσ' + sLineBreak +
    '调机偏移 %+.1f Å',
    [n, Length(FRows), FMu, FSig, sum / n, outX,
     FPeakCusHigh / FSig, FPeakCusLow / FSig, FAdjust]);

  if FAlarmIdx < 0 then
    begin
      lblAlarm.Font.Color := RGBToColor(30, 130, 70);
      lblAlarm.Caption := '在控' + sLineBreak + '无报警';
    end
  else
    begin
      lblAlarm.Font.Color := RGBToColor(190, 30, 30);
      lblAlarm.Caption := Format('报警 @%d 片', [FAlarmIdx]) + sLineBreak + FAlarmKind;
    end;
end;

{ ------------------------------------------------------------------ plumbing - }

procedure TLayaStreamForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FSelfTest := FindCmdLineSwitch('selftest');
  FRendered := False;
  FTickCount := 0;
  FServiceReady := False;
  FAttachTried := False;
  FAttachOk := False;
  FTailMean := 0;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FAlarms := TStringList.Create;
  mmoLog.Lines.Clear;
  mmoTable.Lines.Clear;
  lblMainNote.Caption := '尚未开始：点【开始推流】。';
  lblSecondNote.Caption := '';

  LoadRows;
  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FManager := TLayaServiceManager.Create(FConfig);
  FClient := TLayaClient.Create(FConfig.Endpoint);
  FRunner := TLayaRunner.Create;

  FStartTick := GetTickCount;
  FShotTick := 0;
  FRunDoneTick := 0;
  btnConnect.Enabled := False;
  edSpeed.Text := '150';

  ResetRun;
  FillTable;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 150;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  SetStatus('正在检查 laya 服务…');
  UpdateBusy;
end;

procedure TLayaStreamForm.UpdateBusy;
begin
  btnStart.Enabled := (not FRunner.Busy) and (not FLive);
  btnPause.Enabled := FLive and (not FRunner.Busy);
  btnAdjust.Enabled := (not FRunner.Busy) and (FIndex > 0);
  btnConnect.Enabled := not FRunner.Busy;
end;

procedure TLayaStreamForm.AttachService;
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
      btnConnect.Caption := '连接服务';
      Exit;
    end;
  FAttachTick := GetTickCount;
  TLayaBusy.Show(Self, '正在连接 laya 服务…',
    '正在确认 ' + FConfig.Endpoint + '（不等待应答，连接立刻返回）');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaStreamForm.AttachWork;
begin
  FAttachOk := FManager.Attach(FAttachMsg);
end;

procedure TLayaStreamForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  if not FAttachOk then
    begin
      LogLine('attach failed: ' + FAttachMsg.Text);
      lblService.Caption :=
        '服务：未连接 —— 请在 laya 目录运行 laya.cmd 或 python laya.py，再点【连接服务】';
      btnConnect.Enabled := True;
      btnConnect.Caption := '连接服务';
      UpdateBusy;
      Exit;
    end;
  LogLine(Format('attach ok in %d ms: %s', [GetTickCount - FAttachTick, FAttachMsg.Text]));
  FServiceReady := True;
  btnConnect.Caption := '重新连接';
  lblService.Caption := '服务：已连接 ' + FConfig.Endpoint + '   app=' + FClient.ServiceApp;
  SetStatus('服务就绪：点【开始推流】');
  UpdateBusy;
end;

procedure TLayaStreamForm.btnConnectClick(Sender: TObject);
begin
  if FServiceReady then
    begin
      FClient.Disconnect;
      FServiceReady := False;
    end;
  AttachService;
end;

procedure TLayaStreamForm.btnStartClick(Sender: TObject);
begin
  if FIndex >= Length(FRows) then
    ResetRun;
  FLive := True;
  LogLine('stream     : 开始推流');
  SetStatus('推流中：每 150 ms 一片，越界立刻变色');
  UpdateBusy;
end;

procedure TLayaStreamForm.btnPauseClick(Sender: TObject);
begin
  FLive := False;
  FAlarms.Add(Format('停在 %d 片（%s）', [FIndex,
    Iff(FAlarmIdx >= 0, FAlarmKind, '未报警')]));
  LogLine(Format('stream     : 停在 %d 片，读维护记录', [FIndex]));
  UpdateBusy;
  FillTable;
  AskNotes;
end;

procedure TLayaStreamForm.btnAdjustClick(Sender: TObject);
var
  d: Double;
begin
  // Adjust: cancel the current EWMA offset and log one intervention. The CUSUM
  // accumulators restart, because the machine setup changed.
  d := FEwma - FMu;
  FAdjust := FAdjust - d;
  FAlarms.Add(Format('调机 @%d 片，抵消偏移 %+.1f Å（累计调机 %+.1f）',
    [FIndex, -d, FAdjust]));
  LogLine(Format('adjust     : 第 %d 片调机，量测偏移 %+.2f（EWMA 回到中心 %.1f）',
    [FIndex, -d, FMu]));
  FCusHigh := 0;
  FCusLow := 0;
  StepStat;
  RenderAll;
  FillTable;
  UpdateBusy;
end;

{ ------------------------------------------------------------- maintenance log - }

procedure TLayaStreamForm.AskNotes;
var
  i, k: Integer;
begin
  SetLength(FNoteIdx, 0);
  FreeAndNil(FStates);
  FStates := TStringList.Create;
  for i := 0 to Length(FRows) - 1 do
    if (Trim(FRows[i].Note) <> '') and (i < FIndex) then
      begin
        k := Length(FNoteIdx);
        SetLength(FNoteIdx, k + 1);
        FNoteIdx[k] := i;
        FStates.Add(Trim(FRows[i].Note));
      end;

  if FStates.Count = 0 then
    begin
      LogLine('laya       : 这一段没有维护记录可读');
      FreeAndNil(FStates);
      FRunDoneTick := GetTickCount;
      Exit;
    end;

  if not FServiceReady then
    begin
      LogLine('laya       : 未连接，跳过维护记录判读');
      FreeAndNil(FStates);
      FRunDoneTick := GetTickCount;
      Exit;
    end;

  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddNoul(FQuestions, 'shift',
    'Does the maintenance record describe an action that changes the machine setup - a pad or consumable change, a setpoint change of pressure/temperature, an air or water line adjustment, or a return to service after repair? Answer yes or no.');
  LogLine(Format('laya       : %d 条维护记录', [FStates.Count]));
  TLayaBusy.Show(Self, '正在判读…', 'laya 正在读设备维护记录：这次偏移是否由已知干预引起');
  FRunner.Start(@EvalWork, @EvalDone);
end;

procedure TLayaStreamForm.EvalWork;
begin
  FBatch := FClient.PredictBatch(FStates, FQuestions, '', 4, 'record');
end;

procedure TLayaStreamForm.EvalDone;
var
  k, i: Integer;
  res: TLayaResult;
  a: TLayaAnswer;
  said: string;
  nearIdx: Integer;
  expl, hadNear: Boolean;
  pYes, m: Double;
begin
  TLayaBusy.Hide(Self);
  FModelAsked := 0;
  FModelYes := 0;
  nearIdx := -1;

  if FBatch.Ok then
    for k := 0 to High(FNoteIdx) do
      begin
        if k >= FBatch.Count then
          Break;
        res := FBatch.Item(k);
        if not res.Ok then
          Continue;
        a := res.Answer('shift');
        // For a noul question the probability is the answer; Choice is noise.
        if a.HasNoul then
          pYes := a.Noul
        else
          pYes := IfThen(Pos('是', Trim(string(a.Choice))) > 0, 1.0, 0.0);
        i := FNoteIdx[k];
        Inc(FModelAsked);
        if pYes >= 0.40 then
          begin
            Inc(FModelYes);
            LogLine(Format('laya       : 第 %d 片 "%s" → 是（p=%.2f）', [i + 1, FRows[i].Note, pYes]));
            if (FAlarmIdx > 0) and (Abs(i + 1 - FAlarmIdx) <= 40) then
              nearIdx := i;
          end
        else
          LogLine(Format('laya       : 第 %d 片 "%s" → 否（p=%.2f）', [i + 1, FRows[i].Note, pYes]));
      end;

  hadNear := nearIdx >= 0;
  expl := hadNear;

  // Even a logged intervention explains nothing if the centre did not come back:
  // a repair followed by a still-shifted tail is a process drift, not that repair.
  if expl and (FIndex > 20) then
    begin
      m := 0;
      for k := FIndex - 20 to FIndex - 1 do
        m := m + FRows[k].V + FAdjust;
      m := m / 20;
      FTailMean := m;
      if Abs(m - FMu) > 2 * EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA)) then
        expl := False;
    end;

  if FAlarmIdx > 0 then
    if expl then
      begin
        LogLine(Format('laya       : 报警前 40 片内有已知干预，干预后末 20 片均值 %.1f 已回到基线 %.1f —— 先按设备动作结案',
          [FTailMean, FMu]));
        FAlarmKind := FAlarmKind + ' / 已知干预可解释';
      end
    else if hadNear then
      begin
        LogLine(Format('laya       : 记录说做过维修，但干预后末 20 片均值 %.1f 仍偏基线 %.1f —— 这次漂移不是那次维修造成的，判工艺漂移',
          [FTailMean, FMu]));
        FAlarmKind := FAlarmKind + ' / 疑似工艺漂移（维修未解释）';
      end
    else
      begin
        LogLine('laya       : 报警前 40 片内没有任何改变中心的维护动作 —— 判工艺漂移，建议停线复查');
        FAlarmKind := FAlarmKind + ' / 疑似工艺漂移（无干预）';
      end;

  StepStat;
  FillTable;
  RenderAll;
  if FSelfTest then
    FRunDoneTick := GetTickCount;
  UpdateBusy;
  if expl then
    said := '已知干预'
  else if hadNear then
    said := '维修未排除'
  else
    said := '未见干预';
  SetStatus(Format('维护记录 %d 条，"改变中心"%d 条；报警解释：%s',
    [FModelAsked, FModelYes, said]));
end;

{ ------------------------------------------------------------------- drawing - }

procedure TLayaStreamForm.DrawX;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, n: Integer;
  X, Z: Double;
begin
  if (imgMain.Width < 32) or (imgMain.Height < 24) then
    Exit;
  n := FIndex;
  if n < 1 then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], '单片厚度', lcPoints, LayaChartPalette(1));
  LayaSeriesStart(S[1], 'EWMA (λ=0.2)', lcLine, LayaChartPalette(0));
  Z := FMu;
  for i := 0 to n - 1 do
    begin
      X := FRows[i].V + FAdjust;
      Z := EWMA_LAMBDA * X + (1 - EWMA_LAMBDA) * Z;
      LayaSeriesAdd(S[0], i + 1, X);
      LayaSeriesAdd(S[1], i + 1, Z);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := 'X 图 + EWMA：目标 950 Å，限由前 20 片估出';
  Opt.XCaption := '片序';
  Opt.YCaption := '厚度 Å';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := Max(60, n + 5);
  Opt.AutoY := False;
  Opt.YMin := FMu - 6 * FSig;
  Opt.YMax := FMu + 6 * FSig;
  Opt.YDecimals := 0;
  Opt.XDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 52;
  Opt.PadBottom := 28;
  SetLength(Opt.Marks, 4);
  Opt.Marks[0] := LayaMarkH(FMu + 3 * FSig, RColor(200, 90, 90, 255));
  Opt.Marks[1] := LayaMarkH(FMu - 3 * FSig, RColor(200, 90, 90, 255));
  Opt.Marks[2] := LayaMarkH(FMu + EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA)),
    RColor(90, 150, 220, 255));
  Opt.Marks[3] := LayaMarkH(FMu, RColor(140, 140, 150, 255));

  R := LayaChartRender(S, imgMain.Width, imgMain.Height, Opt, Th);
  try
    LayaShowRaster(imgMain, R);
  finally
    R.Free;
  end;
  imgMain.Invalidate;

  lblMainNote.Caption := Format(
    '红色为 X 图 3σ 限（±%.1f Å），蓝色为 EWMA 限（±%.1f Å，更窄更灵敏），灰线是中心 %.1f Å。' +
    'EWMA 线先离开蓝线、散点还在红线里的那一段，就是"看平均值还没事、其实已经偏了"的那一段。',
    [3 * FSig, EWMA_L * FSig * Sqrt(EWMA_LAMBDA / (2 - EWMA_LAMBDA)), FMu]);
end;

procedure TLayaStreamForm.DrawCusum;
var
  S: TLayaSeriesArray;
  Opt: TLayaChartOptions;
  Th: TLayaDrawTheme;
  R: TMRaster;
  i, n: Integer;
  X, C1, C2: Double;
begin
  if (imgSecond.Width < 32) or (imgSecond.Height < 24) then
    Exit;
  n := FIndex;
  if n < 1 then
    Exit;
  Th := LayaDrawTheme;
  SetLength(S, 2);
  LayaSeriesStart(S[0], 'CUSUM+', lcLine, LayaChartPalette(2));
  LayaSeriesStart(S[1], 'CUSUM-', lcLine, LayaChartPalette(4));
  C1 := 0;
  C2 := 0;
  for i := 0 to n - 1 do
    begin
      X := FRows[i].V + FAdjust;
      C1 := C1 + (X - FMu - CUSUM_K * FSig);
      if C1 < 0 then
        C1 := 0;
      C2 := C2 - (X - FMu + CUSUM_K * FSig);
      if C2 < 0 then
        C2 := 0;
      LayaSeriesAdd(S[0], i + 1, C1 / FSig);
      LayaSeriesAdd(S[1], i + 1, C2 / FSig);
    end;

  Opt := LayaChartDefaults;
  Opt.Title := '双侧 CUSUM（k=0.5σ, h=5σ）：累积偏差，专抓 1–1.5σ 的慢漂';
  Opt.XCaption := '片序';
  Opt.YCaption := '累积量 / σ';
  Opt.ShowLegend := True;
  Opt.AutoX := False;
  Opt.XMin := 0;
  Opt.XMax := Max(60, n + 5);
  Opt.AutoY := False;
  Opt.YMin := -1;
  Opt.YMax := Max(CUSUM_H + 3, FPeakCusHigh / FSig * 1.12);
  Opt.YDecimals := 0;
  Opt.XDecimals := 0;
  Opt.TickCount := 5;
  Opt.PadLeft := 44;
  Opt.PadBottom := 26;
  SetLength(Opt.Marks, 1);
  Opt.Marks[0] := LayaMarkH(CUSUM_H, RColor(220, 90, 90, 255));

  R := LayaChartRender(S, imgSecond.Width, imgSecond.Height, Opt, Th);
  try
    LayaShowRaster(imgSecond, R);
  finally
    R.Free;
  end;
  imgSecond.Invalidate;

  lblSecondNote.Caption := Format(
    '红线是 h=%.0fσ 判定界。当前峰值 +%.1fσ / -%.1fσ。累积量一旦碰界，说明中心已偏了不止一两片——' +
    '此时 X 图上的点很可能还都在限内，这也是只挂 X 图的车间最常漏掉的那一类偏移。',
    [CUSUM_H, FPeakCusHigh / FSig, FPeakCusLow / FSig]);
end;

procedure TLayaStreamForm.RenderAll;
begin
  FRendered := True;
  DrawX;
  DrawCusum;
  StepStat;
end;

procedure TLayaStreamForm.FillTable;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add(Format('推到 %d 片：报警 %s；CUSUM 峰值 +%.1fσ / -%.1fσ；调机累计 %+.1f Å',
      [FIndex, Iff(FAlarmIdx < 0, '无', Format('@%d 片 %s', [FAlarmIdx, FAlarmKind])),
       FPeakCusHigh / FSig, FPeakCusLow / FSig, FAdjust]));
    sl.Add(Format('维护记录：%d 条，laya 判"改变量测中心"%d 条', [FModelAsked, FModelYes]));
    sl.Add('停线与调机记录');
    sl.Add('------------------------------------------');
    for i := 0 to FAlarms.Count - 1 do
      sl.Add(Format('%d. %s', [i + 1, FAlarms[i]]));
    if FAlarms.Count = 0 then
      sl.Add('（还没有停线或调机动作）');
    sl.Add('');
    sl.Add('维护记录（_data.csv 备注列）');
    sl.Add('------------------------------------------');
    for i := 0 to Length(FRows) - 1 do
      if Trim(FRows[i].Note) <> '' then
        sl.Add(Format('片 %d：%s', [i + 1, Trim(FRows[i].Note)]));
    mmoTable.Lines.Assign(sl);
  finally
    sl.Free;
  end;
end;

procedure TLayaStreamForm.SaveStatsCsv;
var
  fn: string;
  sl: TStringList;
  i: Integer;
  X, Z, C1, C2: Double;
begin
  fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
  sl := TStringList.Create;
  try
    sl.Add('# stream spc');
    sl.Add('wafers,mu,sigma,target,alarm_index,alarm_kind,cusum_peak_high_sigma,cusum_peak_low_sigma,adjust');
    sl.Add(Format('%d,%.3f,%.3f,%.0f,%d,%s,%.3f,%.3f,%.3f',
      [FIndex, FMu, FSig, TARGET, FAlarmIdx, FAlarmKind,
       FPeakCusHigh / FSig, FPeakCusLow / FSig, FAdjust]));
    sl.Add('');
    sl.Add('# series');
    sl.Add('i,x,ewma,cusum_plus,cusum_minus');
    Z := FMu;
    C1 := 0;
    C2 := 0;
    for i := 0 to FIndex - 1 do
      begin
        X := FRows[i].V + FAdjust;
        Z := EWMA_LAMBDA * X + (1 - EWMA_LAMBDA) * Z;
        C1 := C1 + (X - FMu - CUSUM_K * FSig);
        if C1 < 0 then
          C1 := 0;
        C2 := C2 - (X - FMu + CUSUM_K * FSig);
        if C2 < 0 then
          C2 := 0;
        sl.Add(Format('%d,%.3f,%.3f,%.3f,%.3f', [i + 1, X, Z, C1 / FSig, C2 / FSig]));
      end;
    sl.Add('');
    sl.Add('# model on maintenance notes');
    sl.Add('notes_asked,notes_yes');
    sl.Add(Format('%d,%d', [FModelAsked, FModelYes]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaStreamForm.SaveScreenshot;
var
  fn: string;
begin
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot  : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot  : FAILED');
end;

procedure TLayaStreamForm.TimerTick(Sender: TObject);
var
  elapsed: Cardinal;
  sp: Integer;
begin
  FRunner.Tick;
  elapsed := GetTickCount - FStartTick;

  if (not FAttachTried) and (elapsed >= 250) then
    AttachService;

  if FLive and (not FRunner.Busy) then
    begin
      Inc(FTickCount);
      sp := StrToIntDef(Trim(edSpeed.Text), 150);
      if sp < 40 then
        sp := 40;
      FTimer.Interval := sp;
      PushOne;
      if (FTickCount mod 3 = 0) or (FAlarmIdx = FIndex) then
        RenderAll;
      if FIndex >= Length(FRows) then
        begin
          FLive := False;
          UpdateBusy;
          RenderAll;
          FillTable;
        end;
    end;

  if not FSelfTest then
    Exit;

  if (FShotTick = 0) and FAttachTried and (not FRunner.Busy)
     and (elapsed >= SELFTEST_RUN_DELAY) then
    begin
      FShotTick := 1;
      LogLine(Format('selftest: pushing all %d wafers, then reading maintenance notes',
        [Length(FRows)]));
      while FIndex < Length(FRows) do
        PushOne;
      FLive := False;
      RenderAll;
      FillTable;
      AskNotes;
      Exit;
    end;

  if (FShotTick = 1) and (not FRunner.Busy) then
    begin
      if FRunDoneTick = 0 then
        FRunDoneTick := GetTickCount;
      FShotTick := 2;
    end;

  if (FShotTick = 2) and (GetTickCount - FRunDoneTick >= SELFTEST_SETTLE) then
    begin
      FShotTick := 3;
      LogLine('selftest: wide + narrow snapshots, then closing');
      LayaAuditLayout(Self, FBaseName, 1100);
      RenderAll;
      Close;
      Exit;
    end;
end;

procedure TLayaStreamForm.FormResize(Sender: TObject);
begin
  if FRendered then
    RenderAll;
end;

procedure TLayaStreamForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  FLog.Section('shutdown');
  FLive := False;
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine('close: waiting for the running job');
      FRunner.WaitIdle(15000);
    end;
  TLayaBusy.Hide(Self);
  SaveStatsCsv;
  SaveScreenshot;
  if (FClient <> nil) and (FClient.Connected or FAttachTried) then
    FClient.Disconnect;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaStreamForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FRunner <> nil then
    FreeAndNil(FRunner);
  if FClient <> nil then
    FreeAndNil(FClient);
  if FManager <> nil then
    FreeAndNil(FManager);
  if FAlarms <> nil then
    FreeAndNil(FAlarms);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

end.
