unit _205_Laya_ClinicQueue_LCL_Frm;
// ============================================================================
//  Outpatient queue sandbox - LCL port of _205_Laya_ClinicQueue.
//
//  "Waiting time is too long" is not a staffing argument. This window replays
//  one real walk-in day (100 patients, 08:00-16:00) through a queue with 4, 5 or
//  6 doctors, draws every consultation as a bar on a doctor-day Gantt, and puts
//  the waiting distribution next to it. Change the doctor count and the whole
//  day reflows. laya reads the three outcomes and proposes add / hold / reduce;
//  the local rule applies the 85%-in-30-minutes target and has the final say.
//
//  The original built its window from code; this port keeps the same layout as
//  a designer form (.lfm) because a form is meant to be edited by a human.
//
//  Files next to the exe (relative only, never absolute):
//      <base>_service.json
//      <base>_data.csv   patient|arrival_min|acuity|service_min
//      <base>_run.log
//      <base>_stats.csv
//      <base>_screen.png (+ _wide / _narrow from the audit)
//
//  Command line: -selftest  simulate, snapshot, close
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
  Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TPatient = record
    Id: string;
    Arrive, Service, Start, Wait: Double;
    Acuity, Doctor: Integer;
  end;

  TPatientArray = array of TPatient;

  TLayaClinicForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    sbMain: TStatusBar;
    pnlBottom: TPanel;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlLeft: TPanel;
    lblGanttCap: TLabel;
    imgGantt: TImage;
    lblHistCap: TLabel;
    imgHist: TImage;
    lblNote: TLabel;
    btn4: TButton;
    btn5: TButton;
    btn6: TButton;
    pnlRight: TPanel;
    lblDocCap: TLabel;
    lblDoc: TLabel;
    lblWaitCap: TLabel;
    lblWait: TLabel;
    lblPctCap: TLabel;
    lblPct: TLabel;
    lblMaxCap: TLabel;
    lblMax: TLabel;
    lblUtilCap: TLabel;
    lblUtil: TLabel;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lstCmp: TListBox;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnDocsClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FPatients: array of TPatient;
    FWork: array of TPatient;      // the simulated day
    FDocCount: Integer;
    FAvgWait, FMaxWait, FPct30, FUtil: Double;
    FPct30ByDoc: array[2..8] of Double;
    FAvgWaitByDoc: array[2..8] of Double;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone,
      FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LoadData;
    procedure WriteStarterData(const FileName: string);
    procedure Simulate(nDoc: Integer; var Out_: TPatientArray;
      out AvgWait, MaxWait, Pct30, Util: Double);
    procedure Rerun(nDoc: Integer);
    procedure DrawGantt;
    procedure DrawHist;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function LocalVerdict: string;
    function VerdictText(const V: string): string;
  end;

var
  LayaClinicForm: TLayaClinicForm;

implementation

const
  DAY_MIN = 480;
  TARGET30 = 0.85;
  CL_BG   = $00F7F7F7;
  CL_INK  = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_ACC  = $00B05A00;
  CL_GOOD = $00407A3C;
  CL_WARN = $003070E8;
  CL_BAD  = $002020D0;
  ACU_COL: array[1..3] of TColor = ($002020D0, $003070E8, $00407A3C);

  // One walk-in day, 100 patients. Embedded so the exe runs from any folder;
  // the writer rebuilds the reference CSV byte for byte (UTF-8, no BOM, CRLF).
  STARTER: array [0..101] of string = (
    '# outpatient walk-in list, one open clinic day 08:00-16:00, minutes from 08:00',
    'patient|arrival_min|acuity|service_min',
    'P1|1.1|2|18.0',
    'P2|4.8|1|27.6',
    'P3|12.4|3|15.5',
    'P4|22.1|3|15.5',
    'P5|37.4|3|17.5',
    'P6|39.7|2|16.1',
    'P7|42.7|1|23.1',
    'P8|59.0|1|29.6',
    'P9|64.0|3|6.0',
    'P10|64.5|2|20.2',
    'P11|71.5|2|20.7',
    'P12|73.1|2|17.8',
    'P13|76.0|1|21.9',
    'P14|78.8|2|17.8',
    'P15|81.1|2|19.0',
    'P16|91.0|2|12.9',
    'P17|93.5|2|21.6',
    'P18|99.0|1|23.1',
    'P19|105.9|3|11.8',
    'P20|116.6|3|8.1',
    'P21|122.1|3|6.0',
    'P22|128.0|2|17.3',
    'P23|131.2|2|13.6',
    'P24|131.9|3|8.0',
    'P25|134.8|2|23.0',
    'P26|135.5|3|12.6',
    'P27|136.8|2|14.4',
    'P28|142.4|1|25.5',
    'P29|153.3|2|17.7',
    'P30|167.7|2|22.6',
    'P31|172.4|2|22.0',
    'P32|177.5|2|18.6',
    'P33|179.1|1|25.2',
    'P34|182.1|2|12.7',
    'P35|183.3|3|9.7',
    'P36|191.1|2|18.1',
    'P37|200.7|2|23.9',
    'P38|210.5|2|15.6',
    'P39|221.8|2|18.8',
    'P40|224.4|1|28.4',
    'P41|228.1|2|26.0',
    'P42|241.0|2|19.0',
    'P43|250.5|3|13.0',
    'P44|251.4|2|22.0',
    'P45|254.8|2|16.1',
    'P46|260.2|2|22.6',
    'P47|263.8|3|9.7',
    'P48|264.2|2|24.6',
    'P49|265.5|3|12.6',
    'P50|269.4|2|15.3',
    'P51|274.9|2|20.1',
    'P52|279.9|1|29.3',
    'P53|302.9|2|14.6',
    'P54|304.9|3|9.0',
    'P55|308.7|3|9.0',
    'P56|314.5|2|15.8',
    'P57|319.0|2|17.0',
    'P58|323.4|2|15.9',
    'P59|323.7|3|15.4',
    'P60|330.2|1|33.5',
    'P61|330.9|3|11.2',
    'P62|331.3|3|21.2',
    'P63|335.6|2|18.9',
    'P64|336.6|2|25.6',
    'P65|346.6|3|13.0',
    'P66|348.5|3|6.3',
    'P67|349.5|2|22.5',
    'P68|350.0|2|27.7',
    'P69|354.6|1|26.3',
    'P70|361.0|2|22.0',
    'P71|361.5|2|18.7',
    'P72|362.9|2|16.8',
    'P73|370.9|3|13.6',
    'P74|373.9|3|8.0',
    'P75|375.1|2|17.9',
    'P76|376.4|1|23.0',
    'P77|376.6|1|28.5',
    'P78|380.1|1|20.7',
    'P79|381.1|3|13.6',
    'P80|383.1|3|11.9',
    'P81|388.0|2|24.0',
    'P82|390.3|3|11.7',
    'P83|393.3|2|20.1',
    'P84|396.8|2|16.9',
    'P85|399.9|1|28.8',
    'P86|408.4|2|13.9',
    'P87|409.0|1|19.3',
    'P88|412.4|3|13.9',
    'P89|418.6|2|21.9',
    'P90|419.6|2|20.1',
    'P91|421.9|1|36.2',
    'P92|422.9|2|14.6',
    'P93|425.8|2|16.8',
    'P94|427.4|1|24.5',
    'P95|438.0|2|16.2',
    'P96|441.3|2|25.7',
    'P97|448.7|1|20.1',
    'P98|450.4|2|15.4',
    'P99|451.5|3|12.3',
    'P100|453.0|3|6.3');

{ ------------------------------------------------------------------ utils --- }

function SplitChar(const S: string; Sep: Char): TStringArray;
// FPC's TStringHelper.Split is not dependable in objfpc mode, so split here.
var
  i, n, k: Integer;
begin
  SetLength(Result, 0);
  n := 0;
  k := 1;
  for i := 1 to Length(S) do
    if S[i] = Sep then
      begin
        SetLength(Result, n + 1);
        Result[n] := Copy(S, k, i - k);
        Inc(n);
        k := i + 1;
      end;
  SetLength(Result, n + 1);
  Result[n] := Copy(S, k, Length(S) - k + 1);
end;

function IfCol(ACond: Boolean; ATrue, AFalse: TColor): TColor;
begin
  if ACond then
    Result := ATrue
  else
    Result := AFalse;
end;

function IfStr(ACond: Boolean; const ATrue, AFalse: string): string;
begin
  if ACond then
    Result := ATrue
  else
    Result := AFalse;
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaClinicForm.WriteStarterData(const FileName: string);
var
  fs: TFileStream;
  Buf: UTF8String;
  s: string;
  i: Integer;
begin
  // Reference file: plain UTF-8, no BOM, CRLF line ends, one trailing CRLF.
  s := '';
  for i := 0 to High(STARTER) do
    s := s + STARTER[i] + #13#10;
  Buf := UTF8String(s);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    if Length(Buf) > 0 then
      fs.WriteBuffer(Buf[1], Length(Buf));
  finally
    fs.Free;
  end;
end;

procedure TLayaClinicForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TStringArray;
begin
  SetLength(FPatients, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    WriteStarterData(fn);
  if not FileExists(fn) then Exit;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        // FPC keeps a UTF-8 BOM on the first line; strip it before testing '#'
        while (Length(line) >= 3) and (line[1] = #$EF) and (line[2] = #$BB) and
          (line[3] = #$BF) do
          begin
            Delete(line, 1, 3);
            line := Trim(line);
          end;
        if (line = '') or (line[1] = '#') then Continue;
        f := SplitChar(line, '|');
        if Length(f) < 4 then Continue;
        if SameText(Trim(f[0]), 'patient') then Continue;
        SetLength(FPatients, Length(FPatients) + 1);
        with FPatients[High(FPatients)] do
          begin
            Id := Trim(f[0]);
            Arrive := StrToFloatDef(StringReplace(Trim(f[1]), ',', '.', [rfReplaceAll]), 0);
            Acuity := StrToIntDef(Trim(f[2]), 2);
            Service := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', [rfReplaceAll]), 15);
          end;
      end;
  finally
    sl.Free;
  end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaClinicForm.FormCreate(Sender: TObject);
var
  k: Integer;
  a, b, c, u: Double;
  tmp: array of TPatient;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FDocCount := 5;
  FSelfTest := FindCmdLineSwitch('selftest');

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  LoadData;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_(Format('data       : %d patients', [Length(FPatients)]));

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  // Pre-run 2..7 doctors for the comparison strip.
  for k := 2 to 7 do
    begin
      Simulate(k, tmp, a, b, c, u);
      FPct30ByDoc[k] := c;
      FAvgWaitByDoc[k] := a;
    end;
  Rerun(5);
  LogLine('sim        : 100 patients, 08:00-16:00, target 85% within 30 min');
  sbMain.SimpleText := '点 4/5/6 位医生重排这一天；红虚线是 30 分钟承诺线';
end;

procedure TLayaClinicForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      SaveScreenshot;
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    try
      SaveStatsCsv;
    except
      on E: Exception do LogLine('stats error: ' + E.Message);
    end;
    if (FClient <> nil) and FClient.Connected then FClient.Disconnect;
  except
    on E: Exception do LogLine('close error: ' + E.ClassName + ': ' + E.Message);
  end;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaClinicForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
end;

procedure TLayaClinicForm.FormResize(Sender: TObject);
begin
  if Length(FWork) > 0 then
    begin
      DrawGantt;
      DrawHist;
    end;
end;

procedure TLayaClinicForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ------------------------------------------------------------- simulation -- }

procedure TLayaClinicForm.Simulate(nDoc: Integer; var Out_: TPatientArray;
  out AvgWait, MaxWait, Pct30, Util: Double);
// Greedy dispatch: every patient takes the first doctor who becomes free.
// Patients are served in arrival order, which is what a paper queue does.
var
  freeAt: array of Double;
  d, i, best: Integer;
  tEnd, srv: Double;
begin
  SetLength(freeAt, nDoc);
  for d := 0 to nDoc - 1 do freeAt[d] := 0;
  SetLength(Out_, Length(FPatients));
  tEnd := 0;
  srv := 0;
  for i := 0 to High(FPatients) do
    begin
      Out_[i] := FPatients[i];
      best := 0;
      for d := 1 to nDoc - 1 do
        if freeAt[d] < freeAt[best] then best := d;
      if freeAt[best] < Out_[i].Arrive then
        Out_[i].Start := Out_[i].Arrive
      else
        Out_[i].Start := freeAt[best];
      Out_[i].Wait := Out_[i].Start - Out_[i].Arrive;
      Out_[i].Doctor := best;
      freeAt[best] := Out_[i].Start + Out_[i].Service;
      if freeAt[best] > tEnd then tEnd := freeAt[best];
      srv := srv + Out_[i].Service;
    end;

  AvgWait := 0;
  MaxWait := 0;
  Pct30 := 0;
  if Length(Out_) > 0 then
    begin
      for i := 0 to High(Out_) do
        begin
          AvgWait := AvgWait + Out_[i].Wait;
          if Out_[i].Wait > MaxWait then MaxWait := Out_[i].Wait;
          if Out_[i].Wait <= 30 then Pct30 := Pct30 + 1;
        end;
      AvgWait := AvgWait / Length(Out_);
      Pct30 := Pct30 / Length(Out_);
    end;
  if nDoc * DAY_MIN > 0 then
    Util := srv / (nDoc * DAY_MIN)
  else
    Util := 0;
end;

procedure TLayaClinicForm.Rerun(nDoc: Integer);
var
  a, b, c, u: Double;
begin
  FDocCount := nDoc;
  Simulate(nDoc, FWork, a, b, c, u);
  FAvgWait := a;
  FMaxWait := b;
  FPct30 := c;
  FUtil := u;
  DrawGantt;
  DrawHist;
  UpdateKpi;
  LogLine(Format('sim        : %d doctors, avg wait %.1f, within 30 min %.0f%%, max %.0f, util %.0f%%',
    [nDoc, a, c * 100, b, u * 100]));
end;

procedure TLayaClinicForm.btnDocsClick(Sender: TObject);
begin
  Rerun(Integer((Sender as TButton).Tag));
end;

{ ----------------------------------------------------------------- charts -- }

procedure TLayaClinicForm.DrawGantt;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, rh, d, i, px, py, pw1: Integer;
  t1: Double;
begin
  if (imgGantt = nil) or (imgGantt.ClientWidth < 100) then Exit;
  if Length(FWork) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgGantt.ClientWidth;
    bmp.Height := imgGantt.ClientHeight;
    w := bmp.Width;
    h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 70;
    y0 := 22;
    pw := w - 90;
    rh := (h - y0 - 26) div FDocCount;
    if rh > 40 then rh := 40;

    // Hour grid.
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    for i := 0 to 8 do
      begin
        px := x0 + i * pw div 8;
        bmp.Canvas.Pen.Color := IfCol(i = 0, CL_AXIS, $00E8E8E8);
        bmp.Canvas.MoveTo(px, y0 - 6);
        bmp.Canvas.LineTo(px, y0 + rh * FDocCount);
        bmp.Canvas.Font.Color := CL_MUTE;
        bmp.Canvas.TextOut(px - 12, y0 + rh * FDocCount + 4, Format('%d:00', [8 + i]));
      end;

    for d := 0 to FDocCount - 1 do
      begin
        py := y0 + d * rh;
        bmp.Canvas.Font.Color := CL_INK;
        bmp.Canvas.TextOut(10, py + rh div 2 - 8, Format('诊室 %d', [d + 1]));
      end;

    // Consultations.
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    for i := 0 to High(FWork) do
      begin
        d := FWork[i].Doctor;
        if (d < 0) or (d >= FDocCount) then Continue;
        px := x0 + Round(FWork[i].Start / DAY_MIN * pw);
        t1 := FWork[i].Start + FWork[i].Service;
        if t1 > DAY_MIN then t1 := DAY_MIN;
        pw1 := x0 + Round(t1 / DAY_MIN * pw) - px;
        if pw1 < 2 then pw1 := 2;
        py := y0 + d * rh + 4;
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := ACU_COL[EnsureRange(FWork[i].Acuity, 1, 3)];
        bmp.Canvas.FillRect(Rect(px, py, px + pw1, py + rh - 8));
        bmp.Canvas.Brush.Style := bsClear;
      end;

    // Ticks on the axis for every patient who waited more than 30 minutes.
    bmp.Canvas.Pen.Color := $00C0C0C0;
    for i := 0 to High(FWork) do
      if FWork[i].Wait > 30 then
        begin
          px := x0 + Round(FWork[i].Arrive / DAY_MIN * pw);
          bmp.Canvas.MoveTo(px, y0 - 6);
          bmp.Canvas.LineTo(px, y0 - 1);
        end;

    imgGantt.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaClinicForm.DrawHist;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, i, b, bw, bh, maxv: Integer;
  buckets: array[0..11] of Integer;
  wh: Double;
  px30: Integer;
begin
  if (imgHist = nil) or (imgHist.ClientWidth < 100) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgHist.ClientWidth;
    bmp.Height := imgHist.ClientHeight;
    w := bmp.Width;
    h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    for i := 0 to 11 do buckets[i] := 0;
    maxv := 1;
    for i := 0 to High(FWork) do
      begin
        wh := FWork[i].Wait;
        b := Trunc(wh / 5);
        if wh >= 60 then b := 11;
        if b < 0 then b := 0;
        if b > 11 then b := 11;
        Inc(buckets[b]);
        if buckets[b] > maxv then maxv := buckets[b];
      end;

    x0 := 48;
    y0 := h - 24;
    pw := w - 66;
    ph := h - 42;
    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0);
    bmp.Canvas.LineTo(x0 + pw, y0);

    bw := pw div 12;
    for i := 0 to 11 do
      begin
        bh := Round(buckets[i] / maxv * ph * 0.92);
        bmp.Canvas.Brush.Style := bsSolid;
        if i <= 5 then
          bmp.Canvas.Brush.Color := $00689A5C
        else
          bmp.Canvas.Brush.Color := $003070E8;
        bmp.Canvas.FillRect(Rect(x0 + i * bw + 3, y0 - bh, x0 + i * bw + bw - 3, y0));
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
        bmp.Canvas.Font.Size := 7;
        bmp.Canvas.Font.Color := CL_MUTE;
        if buckets[i] > 0 then
          bmp.Canvas.TextOut(x0 + i * bw + bw div 2 - 6, y0 - bh - 12, IntToStr(buckets[i]));
        if (i mod 2 = 0) then
          begin
            if i = 11 then
              bmp.Canvas.TextOut(x0 + i * bw - 4, y0 + 3, '60+')
            else
              bmp.Canvas.TextOut(x0 + i * bw, y0 + 3, Format('%d', [i * 5]));
          end;
      end;

    // The 30-minute promise line.
    px30 := x0 + Round(30 / 60 * pw);
    bmp.Canvas.Pen.Color := CL_BAD;
    bmp.Canvas.Pen.Style := psDash;
    bmp.Canvas.MoveTo(px30, 6);
    bmp.Canvas.LineTo(px30, y0);
    bmp.Canvas.Pen.Style := psSolid;
    bmp.Canvas.Font.Color := CL_BAD;
    bmp.Canvas.TextOut(px30 + 4, y0 - ph - 6, '30 分钟承诺线');

    imgHist.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaClinicForm.UpdateKpi;
var
  k: Integer;
begin
  lblDoc.Caption := Format('%d 位医生', [FDocCount]);
  lblWait.Caption := Format('%.1f 分钟', [FAvgWait]);
  lblPct.Caption := Format('%.0f%%', [FPct30 * 100]);
  if FPct30 >= TARGET30 then
    lblPct.Font.Color := CL_GOOD
  else
    lblPct.Font.Color := CL_BAD;
  lblMax.Caption := Format('%.0f 分', [FMaxWait]);
  lblUtil.Caption := Format('%.0f%%', [FUtil * 100]);
  lstCmp.Items.BeginUpdate;
  try
    lstCmp.Items.Clear;
    for k := 2 to 7 do
      lstCmp.Items.Add(Format('%d 位  平均 %4.1f 分  达标 %3.0f%%%s',
        [k, FAvgWaitByDoc[k], FPct30ByDoc[k] * 100,
         IfStr(k = FDocCount, '  ← 当前', '')]));
  finally
    lstCmp.Items.EndUpdate;
  end;
end;

function TLayaClinicForm.LocalVerdict: string;
var
  up, dn: Double;
begin
  Result := 'hold';
  if FPct30 < TARGET30 then
    begin
      if FDocCount < 7 then
        begin
          up := FPct30ByDoc[FDocCount + 1];
          if up > FPct30 + 0.08 then
            begin
              Result := 'add';
              Exit;
            end;
        end;
      Exit;
    end;
  if FPct30 >= 0.95 then
    begin
      if FDocCount > 2 then
        begin
          dn := FPct30ByDoc[FDocCount - 1];
          if dn >= TARGET30 then
            begin
              Result := 'reduce';
              Exit;
            end;
        end;
    end;
end;

function TLayaClinicForm.VerdictText(const V: string): string;
begin
  if V = 'add' then
    Result := '加一位医生'
  else if V = 'reduce' then
    Result := '减一位医生'
  else
    Result := '维持现编制';
end;

// The audit pumps the message queue; one shot only or the timer nests and the
// stack dies (exit code 0xC0000409).
procedure TLayaClinicForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      // Settle on 4 doctors: that is the state the reference run recorded, and
      // it exercises the "add" verdict branch.
      Rerun(4);
      LogLine(Format('selftest   : doctors=%d avg=%.1f pct30=%.1f util=%.1f verdict=%s',
        [FDocCount, FAvgWait, FPct30 * 100, FUtil * 100, LocalVerdict]));
      LogLine('selftest   : wide + narrow snapshots, then closing');
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaClinicForm.AttachService;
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

procedure TLayaClinicForm.AttachWork;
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
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaClinicForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaClinicForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaClinicForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  kUp, kDn: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。仿真和图表都是本机算的，' +
        '但编制建议要模型读成绩。本机结论：' + VerdictText(LocalVerdict);
      Exit;
    end;

  kUp := Min(7, FDocCount + 1);
  kDn := Max(2, FDocCount - 1);
  state := Format(
    'Outpatient clinic, one walk-in day 08:00-16:00, 100 patients, mean consultation 18 minutes. ' +
    'With %d doctors: average wait %.1f minutes, %.0f%% of patients seen within 30 minutes, ' +
    'longest wait %.0f minutes, doctor utilisation %.0f%%. ' +
    'With %d doctors: %.0f%% within 30 minutes, average wait %.1f. ' +
    'With %d doctors: %.0f%% within 30 minutes, average wait %.1f. ' +
    'The service target is 85%% of patients seen within 30 minutes. ' +
    'Options: add one doctor, hold the current roster, or reduce one doctor.',
    [FDocCount, FAvgWait, FPct30 * 100, FMaxWait, FUtil * 100,
     kUp, FPct30ByDoc[kUp] * 100, FAvgWaitByDoc[kUp],
     kDn, FPct30ByDoc[kDn] * 100, FAvgWaitByDoc[kDn]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the staffing decision that meets the 85% within 30 minutes target without ' +
    'over-staffing the day. Read the numbers, not the tone.');
  LayaChoiceOption(FQuestions.O['policy'], 'add', 'Add one doctor');
  LayaChoiceOption(FQuestions.O['policy'], 'hold', 'Keep the current roster');
  LayaChoiceOption(FQuestions.O['policy'], 'reduce', 'Reduce one doctor');

  LogLine(Format('advice     : docs=%d pct30=%.3f avg=%.1f', [FDocCount, FPct30, FAvgWait]));
  lblAdvice.Caption := '（laya 正在读三个编制的成绩…）';
  TLayaBusy.Show(Self, '正在算编制…', '模型读成绩，给一个候选');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaClinicForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaClinicForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := '';
  p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('policy');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalVerdict;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机规则：' + VerdictText(local) +
        Format('（达标率 %.0f%%，目标 %.0f%%）', [FPct30 * 100, TARGET30 * 100]);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + LineEnding +
      '本机规则：%s' + LineEnding +
      '→ 两者一致，按这个编制报。',
      [VerdictText(key), p * 100, VerdictText(local)])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + LineEnding +
      '本机规则：%s（达标率 %.0f%%）' + LineEnding +
      '→ 不吻合（模型只给 %.0f%%）。以规则为准：%s。' + LineEnding +
      '85% 半小时是服务承诺，模型的措辞不改变排队。',
      [VerdictText(key), p * 100, VerdictText(local), FPct30 * 100, p * 100,
       VerdictText(local)]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaClinicForm.SaveStatsCsv;
var
  sl: TStringList;
  k: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('patients|%d', [Length(FPatients)]));
    sl.Add(Format('doctors|%d', [FDocCount]));
    sl.Add(Format('avg_wait_min|%.1f', [FAvgWait]));
    sl.Add(Format('max_wait_min|%.1f', [FMaxWait]));
    sl.Add(Format('within_30_pct|%.1f', [FPct30 * 100]));
    sl.Add(Format('utilisation_pct|%.1f', [FUtil * 100]));
    sl.Add('doc|avg_wait|within30');
    for k := 2 to 7 do
      sl.Add(Format('%d|%.1f|%.1f', [k, FAvgWaitByDoc[k], FPct30ByDoc[k] * 100]));
    sl.Add('target_pct|85');
    sl.Add('local_verdict|' + LocalVerdict);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaClinicForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

end.
