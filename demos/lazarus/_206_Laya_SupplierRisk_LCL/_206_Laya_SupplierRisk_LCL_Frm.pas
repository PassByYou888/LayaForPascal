unit _206_Laya_SupplierRisk_LCL_Frm;
// ============================================================================
//  Supplier risk matrix - LCL port of _206_Laya_SupplierRisk.
//
//  A purchasing director keeps two lists that never sit on the same page:
//  annual spend per supplier, and how sick that supplier is. Put them on one
//  plane and the portfolio divides itself into four rooms - strategic (big
//  money, stable), bottleneck (little money, big risk), leverage (big money,
//  big risk) and routine. Click a bubble and the window says what to do; laya
//  reads the same numbers and proposes an action, the local rule decides.
//
//  The original built its window from code; this port keeps the same layout as
//  a designer form (.lfm) because a form is meant to be edited by a human.
//
//  Files next to the exe (relative only, never absolute):
//      <base>_service.json
//      <base>_data.csv  supplier|category|spend_k|risk|critical|single
//      <base>_run.log
//      <base>_stats.csv
//      <base>_screen.png (+ _wide / _narrow from the audit)
//
//  Command line: -selftest  pick the top supplier, snapshot, close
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
  TSup = record
    Name, Cat: string;
    Spend, Risk: Double;
    Crit, Single: Integer;
  end;

  TLayaSupForm = class(TForm)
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
    lblMatCap: TLabel;
    imgMatrix: TImage;
    lblLegend: TLabel;
    lblBarCap: TLabel;
    imgBars: TImage;
    pnlRight: TPanel;
    lblHighCap: TLabel;
    lblHigh: TLabel;
    lblSingleCap: TLabel;
    lblSingle: TLabel;
    lblCr3Cap: TLabel;
    lblCr3: TLabel;
    lblPendCap: TLabel;
    lblPend: TLabel;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblCard: TLabel;
    lblAdvice: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure MatrixMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FSup: array of TSup;
    FSel: Integer;
    FX, FY, FR: array of Integer;
    FMedSpend: Double;
    FMaxSpend: Double;
    FHighShare, FCR3: Double;
    FSingleCnt, FPending: Integer;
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
    procedure Recalc;
    procedure DrawMatrix;
    procedure DrawBars;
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
    function TotalSpend: Double;
    function Quadrant(i: Integer): Integer;
    function QuadText(q: Integer): string;
    function LocalAction(i: Integer): string;
    function ActionText(const A: string): string;
    procedure ShowCard;
  end;

var
  LayaSupForm: TLayaSupForm;

implementation

const
  RISK_LINE = 60.0;
  CL_BG   = $00F7F7F7;
  CL_INK  = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_ACC  = $00B05A00;
  CL_BAD  = $002020D0;
  CL_GOOD = $00407A3C;
  CL_WARN = $003070E8;
  QUAD_COL: array[0..3] of TColor = ($00F2F8F0, $00EEF6EE, $00F8F2EC, $00FBF0F0);

  // 40 suppliers. Embedded so the exe runs from any folder; the writer rebuilds
  // the reference CSV byte for byte (UTF-8, no BOM, CRLF, trailing CRLF).
  STARTER: array [0..41] of string = (
    '# supplier portfolio, spend in 10k CNY per year, risk 0-100 (quality+delivery+finance)',
    'supplier|category|spend_k|risk|critical|single',
    '华鑫电子|电子件|749.6|60.5|5|0',
    '恒达结构|结构件|923.0|88.8|1|0',
    '瑞通包材|包材|235.2|46.5|4|1',
    '中科化工|化工|425.7|31.2|1|0',
    '顺捷物流|物流|636.3|22.6|5|0',
    '立信精密|电子件|565.5|23.7|4|1',
    '东盛五金|结构件|225.9|46.3|2|0',
    '天元塑胶|包材|261.9|58.2|1|0',
    '海纳光电|化工|493.4|20.9|4|1',
    '金鹏线束|物流|243.9|77.2|2|0',
    '新锐模具|电子件|1551.0|32.5|4|0',
    '联诚机电|结构件|189.5|50.7|4|0',
    '普洛材料|包材|358.7|26.1|5|1',
    '宏基包装|化工|1059.3|18.9|2|0',
    '远洋货运|物流|214.1|7.7|3|1',
    '博通芯片|电子件|494.4|27.6|2|0',
    '晶诚半导体|结构件|237.2|16.2|1|0',
    '泰和金属|包材|160.9|12.9|1|0',
    '德昌注塑|化工|719.1|82.6|1|1',
    '安捷仓储|物流|434.8|37.1|2|0',
    '瑞丰涂层|电子件|1875.2|34.8|1|1',
    '中恒电池|结构件|720.1|35.9|4|0',
    '锦程物流|包材|64.1|6.3|3|0',
    '凯达轴承|化工|758.6|18.9|4|0',
    '旭日玻璃|物流|206.5|53.8|1|0',
    '昌盛铜业|电子件|1558.9|32.6|1|1',
    '华瑞连接器|结构件|383.5|11.8|3|0',
    '华宇电感|包材|112.9|41.1|1|0',
    '联合胶粘|化工|2110.8|35.5|2|0',
    '恒信仓储|物流|108.8|47.2|2|1',
    '鑫源铝材|电子件|1314.1|21.7|4|1',
    '通达快运|结构件|207.5|49.6|3|0',
    '先导薄膜|包材|124.1|44.4|2|0',
    '国微电子|化工|330.9|91.5|4|1',
    '双利弹簧|物流|355.1|42.4|2|0',
    '宏远铸造|电子件|1564.0|64.1|3|0',
    '佳合纸品|结构件|1123.1|87.9|3|0',
    '润达油脂|包材|180.4|72.3|2|1',
    '迅捷冷链|化工|333.4|51.0|1|0',
    '天成锻造|物流|309.1|70.1|3|0');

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
  if ACond then Result := ATrue else Result := AFalse;
end;

function IfStr(ACond: Boolean; const ATrue, AFalse: string): string;
begin
  if ACond then Result := ATrue else Result := AFalse;
end;

function FormatWholeTenths(const V: Double): string;
// Delphi's Format('%.0f') rounds a trailing .5 to the even neighbour, FPC rounds
// away from zero. The spend column carries one decimal, so a portfolio total can
// land exactly on .5 (here 23920.5) and the two runtimes disagree. Round the
// tenths explicitly so the report matches the reference build.
var
  tenths, n, r: Int64;
begin
  tenths := Round(V * 10);
  n := tenths div 10;
  r := Abs(tenths mod 10);
  if r > 5 then Inc(n)
  else if (r = 5) and Odd(n) then Inc(n);   // half to even
  Result := IntToStr(n);
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaSupForm.WriteStarterData(const FileName: string);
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

procedure TLayaSupForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TStringArray;
begin
  SetLength(FSup, 0);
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
        if Length(f) < 6 then Continue;
        if SameText(Trim(f[0]), 'supplier') then Continue;
        SetLength(FSup, Length(FSup) + 1);
        with FSup[High(FSup)] do
          begin
            Name := Trim(f[0]);
            Cat := Trim(f[1]);
            Spend := StrToFloatDef(StringReplace(Trim(f[2]), ',', '.', [rfReplaceAll]), 0);
            Risk := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', [rfReplaceAll]), 0);
            Crit := StrToIntDef(Trim(f[4]), 3);
            Single := StrToIntDef(Trim(f[5]), 0);
          end;
      end;
  finally
    sl.Free;
  end;
  SetLength(FX, Length(FSup));
  SetLength(FY, Length(FSup));
  SetLength(FR, Length(FSup));
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaSupForm.FormCreate(Sender: TObject);
var
  i, best: Integer;
  pt: TPoint;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FSel := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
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
  FLog.Write_(Format('data       : %d suppliers', [Length(FSup)]));

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  Recalc;

  // Start on the biggest spender: that is where the money is.
  best := 0;
  for i := 1 to High(FSup) do
    if FSup[i].Spend > FSup[best].Spend then best := i;
  FSel := best;
  DrawMatrix;
  ShowCard;
  LogLine(Format('portfolio  : %d suppliers, spend %s 万, high-risk share %.1f%%, CR3 %.1f%%',
    [Length(FSup), FormatWholeTenths(TotalSpend), FHighShare * 100, FCR3 * 100]));
  sbMain.SimpleText := '点气泡看供应商档案；右上角=杠杆（钱多、事大，先动它）';

  // Debug anchor for the GUI driver: where the selected bubble sits in the form.
  pt := imgMatrix.ClientToScreen(Point(0, 0));
  pt := Self.ScreenToClient(pt);
  LogLine(Format('anchor     : matrix client=%d,%d sel=%d,%d r=%d',
    [pt.X, pt.Y, FX[FSel], FY[FSel], FR[FSel]]));
end;

function TLayaSupForm.TotalSpend: Double;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FSup) do Result := Result + FSup[i].Spend;
end;

procedure TLayaSupForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaSupForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
end;

procedure TLayaSupForm.FormResize(Sender: TObject);
begin
  if Length(FSup) > 0 then
    begin
      DrawMatrix;
      DrawBars;
    end;
end;

procedure TLayaSupForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ----------------------------------------------------------------- maths --- }

function TLayaSupForm.Quadrant(i: Integer): Integer;
begin
  if FSup[i].Spend >= FMedSpend then
    if FSup[i].Risk >= RISK_LINE then Result := 3 else Result := 2
  else
    if FSup[i].Risk >= RISK_LINE then Result := 1 else Result := 0;
end;

function TLayaSupForm.QuadText(q: Integer): string;
begin
  case q of
    0: Result := '常规';
    1: Result := '瓶颈';
    2: Result := '战略';
    3: Result := '杠杆';
  else
    Result := '?';
  end;
end;

function TLayaSupForm.LocalAction(i: Integer): string;
// Single source outranks everything: it is the only failure mode you cannot
// buy your way out of inside the current quarter.
begin
  if (FSup[i].Single = 1) and (FSup[i].Risk >= RISK_LINE) then
    begin
      Result := 'dual';
      Exit;
    end;
  if FSup[i].Single = 1 then
    begin
      Result := 'qualify';
      Exit;
    end;
  if FSup[i].Risk >= 75 then
    begin
      Result := 'replace';
      Exit;
    end;
  if FSup[i].Risk >= RISK_LINE then
    begin
      Result := 'negotiate';
      Exit;
    end;
  Result := 'hold';
end;

function TLayaSupForm.ActionText(const A: string): string;
begin
  if A = 'dual' then
    Result := '立刻开发第二供应源'
  else if A = 'qualify' then
    Result := '一年内备份源、先做资格验证'
  else if A = 'replace' then
    Result := '招标替换或份额转移'
  else if A = 'negotiate' then
    Result := '约谈整改 + 价格与份额谈判'
  else
    Result := '维持，按季度复盘';
end;

procedure TLayaSupForm.Recalc;
var
  i, j, hi, single, pend: Integer;
  tot, v: Double;
  a: array of Double;
begin
  tot := 0;
  hi := 0;
  single := 0;
  pend := 0;
  FMaxSpend := 0;
  for i := 0 to High(FSup) do
    begin
      tot := tot + FSup[i].Spend;
      if FSup[i].Risk >= RISK_LINE then
        begin
          hi := hi + 1;
          pend := pend + 1;
        end;
      if FSup[i].Single = 1 then Inc(single);
      if FSup[i].Spend > FMaxSpend then FMaxSpend := FSup[i].Spend;
    end;
  FSingleCnt := single;
  FPending := pend;

  // Median spend decides "big money"; insertion sort keeps it dependency free.
  SetLength(a, Length(FSup));
  for i := 0 to High(FSup) do a[i] := FSup[i].Spend;
  for i := 1 to High(a) do
    begin
      v := a[i];
      j := i - 1;
      while (j >= 0) and (a[j] > v) do
        begin
          a[j + 1] := a[j];
          Dec(j);
        end;
      a[j + 1] := v;
    end;
  if Length(a) > 0 then FMedSpend := a[Length(a) div 2];
  FCR3 := 0;
  if Length(a) >= 3 then
    // Top three are the last three of the sorted array.
    FCR3 := (a[High(a)] + a[High(a) - 1] + a[High(a) - 2]) / Max(1, tot);
  if tot > 0 then
    begin
      // High-risk share by money, not by count.
      FHighShare := 0;
      for i := 0 to High(FSup) do
        if FSup[i].Risk >= RISK_LINE then FHighShare := FHighShare + FSup[i].Spend;
      FHighShare := FHighShare / tot;
    end;
  DrawBars;
  UpdateKpi;
end;

procedure TLayaSupForm.UpdateKpi;
begin
  lblHigh.Caption := Format('%.1f%%', [FHighShare * 100]);
  lblSingle.Caption := Format('%d 家', [FSingleCnt]);
  lblCr3.Caption := Format('%.1f%%', [FCR3 * 100]);
  lblPend.Caption := Format('%d 家', [FPending]);
end;

{ ----------------------------------------------------------------- charts -- }

procedure TLayaSupForm.DrawMatrix;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, i, px, py: Integer;
  sp, rk, mx: Double;
begin
  if (imgMatrix = nil) or (imgMatrix.ClientWidth < 100) then Exit;
  if Length(FSup) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgMatrix.ClientWidth;
    bmp.Height := imgMatrix.ClientHeight;
    w := bmp.Width;
    h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 56;
    y0 := 12;
    pw := w - 76;
    // Leave 36px under the baseline for the tick labels and the axis title.
    ph := h - 48;
    mx := FMaxSpend * 1.08;
    if mx < 1 then mx := 1;

    // Quadrant tinting.
    px := x0 + Round(FMedSpend / mx * pw);
    py := y0 + Round((1 - RISK_LINE / 100) * ph);
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := QUAD_COL[0];
    bmp.Canvas.FillRect(Rect(x0, py, px, y0 + ph));
    bmp.Canvas.Brush.Color := QUAD_COL[1];
    bmp.Canvas.FillRect(Rect(x0, y0, px, py));
    bmp.Canvas.Brush.Color := QUAD_COL[2];
    bmp.Canvas.FillRect(Rect(px, py, x0 + pw, y0 + ph));
    bmp.Canvas.Brush.Color := QUAD_COL[3];
    bmp.Canvas.FillRect(Rect(px, y0, x0 + pw, py));
    bmp.Canvas.Brush.Style := bsClear;

    // Axes + grid.
    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0);
    bmp.Canvas.LineTo(x0, y0 + ph);
    bmp.Canvas.MoveTo(x0, y0 + ph);
    bmp.Canvas.LineTo(x0 + pw, y0 + ph);
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for i := 0 to 5 do
      begin
        py := y0 + ph - i * ph div 5;
        bmp.Canvas.Pen.Color := $00E8E8E8;
        bmp.Canvas.MoveTo(x0, py);
        bmp.Canvas.LineTo(x0 + pw, py);
        bmp.Canvas.TextOut(16, py - 8, Format('%d', [i * 20]));
      end;
    for i := 0 to 4 do
      begin
        px := x0 + i * pw div 4;
        bmp.Canvas.Pen.Color := $00E8E8E8;
        bmp.Canvas.MoveTo(px, y0);
        bmp.Canvas.LineTo(px, y0 + ph);
        bmp.Canvas.TextOut(px - 10, y0 + ph + 4, Format('%.0f', [mx * i / 4]));
      end;

    // The two decision lines.
    bmp.Canvas.Pen.Color := $00909090;
    bmp.Canvas.Pen.Style := psDash;
    px := x0 + Round(FMedSpend / mx * pw);
    bmp.Canvas.MoveTo(px, y0);
    bmp.Canvas.LineTo(px, y0 + ph);
    py := y0 + Round((1 - RISK_LINE / 100) * ph);
    bmp.Canvas.MoveTo(x0, py);
    bmp.Canvas.LineTo(x0 + pw, py);
    bmp.Canvas.Pen.Style := psSolid;

    // Bubbles; the selected one is drawn last so it sits on top.
    for i := 0 to High(FSup) do
      begin
        if i = FSel then Continue;
        sp := FSup[i].Spend;
        rk := FSup[i].Risk;
        FX[i] := x0 + Round(sp / mx * pw);
        FY[i] := y0 + Round((1 - rk / 100) * ph);
        FR[i] := 5 + FSup[i].Crit * 2;
        bmp.Canvas.Brush.Style := bsSolid;
        if FSup[i].Single = 1 then
          bmp.Canvas.Brush.Color := $00C8C8F2
        else
          bmp.Canvas.Brush.Color := $00E8E0D0;
        bmp.Canvas.Pen.Color := IfCol(FSup[i].Single = 1, CL_BAD, $00A0A0A0);
        bmp.Canvas.Ellipse(FX[i] - FR[i], FY[i] - FR[i], FX[i] + FR[i], FY[i] + FR[i]);
      end;
    i := FSel;
    if (i >= 0) and (i <= High(FSup)) then
      begin
        sp := FSup[i].Spend;
        rk := FSup[i].Risk;
        FX[i] := x0 + Round(sp / mx * pw);
        FY[i] := y0 + Round((1 - rk / 100) * ph);
        FR[i] := 5 + FSup[i].Crit * 2;
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := $00A0C8F0;
        bmp.Canvas.Pen.Color := CL_ACC;
        bmp.Canvas.Pen.Width := 2;
        bmp.Canvas.Ellipse(FX[i] - FR[i], FY[i] - FR[i], FX[i] + FR[i], FY[i] + FR[i]);
        bmp.Canvas.Pen.Width := 1;
      end;
    bmp.Canvas.Brush.Style := bsClear;

    // Quadrant names.
    bmp.Canvas.Font.Size := 9;
    bmp.Canvas.Font.Color := $00B0B0B0;
    bmp.Canvas.TextOut(x0 + 10, y0 + ph - 22, '常规');
    bmp.Canvas.TextOut(x0 + 10, y0 + 6, '瓶颈');
    bmp.Canvas.TextOut(x0 + pw - 60, y0 + ph - 22, '战略');
    bmp.Canvas.TextOut(x0 + pw - 60, y0 + 6, '杠杆');

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(x0 + pw div 2 - 50, y0 + ph + 18, '年采购额（万元）');
    bmp.Canvas.TextOut(4, 4, '风险分');
    imgMatrix.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaSupForm.DrawBars;
var
  bmp: TBitmap;
  w, h, q, i, bx, bw, by, bh, rowH: Integer;
  val: array[0..3] of Double;
  mx: Double;
begin
  if (imgBars = nil) or (imgBars.ClientWidth < 100) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgBars.ClientWidth;
    bmp.Height := imgBars.ClientHeight;
    w := bmp.Width;
    h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;
    for q := 0 to 3 do val[q] := 0;
    for i := 0 to High(FSup) do
      val[Quadrant(i)] := val[Quadrant(i)] + FSup[i].Spend;
    mx := Max(Max(val[0], val[1]), Max(val[2], val[3]));
    if mx < 1 then mx := 1;
    bx := 70;
    bw := w - 170;
    // Four bands share the height; a fixed 20px pitch pushed band 4 past the
    // bottom edge and clipped it.
    rowH := (h - 6) div 4;
    bh := Max(8, rowH - 7);
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    for q := 0 to 3 do
      begin
        by := 3 + q * rowH;
        bmp.Canvas.Font.Color := CL_INK;
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.TextOut(6, by, QuadText(q));
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := $0080A0C8;
        bmp.Canvas.FillRect(Rect(bx, by, bx + Round(bw * val[q] / mx), by + bh));
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.TextOut(bx + Round(bw * val[q] / mx) + 6, by, Format('%.0f', [val[q]]));
      end;
    imgBars.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaSupForm.ShowCard;
var
  i: Integer;
begin
  i := FSel;
  if (i < 0) or (i > High(FSup)) then Exit;
  lblCard.Caption := Format(
    '%s  ·  %s' + LineEnding +
    '年采购额 %.0f 万元  风险 %.0f 分  关键度 %d/5' + LineEnding +
    '单一供应源：%s' + LineEnding +
    '所在象限：%s' + LineEnding +
    '本机处置：%s',
    [FSup[i].Name, FSup[i].Cat, FSup[i].Spend, FSup[i].Risk, FSup[i].Crit,
     IfStr(FSup[i].Single = 1, '是', '否'),
     QuadText(Quadrant(i)),
     ActionText(LocalAction(i))]);
end;

procedure TLayaSupForm.MatrixMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, best, d, bd: Integer;
begin
  if Length(FSup) = 0 then Exit;
  best := -1;
  bd := MaxInt;
  for i := 0 to High(FSup) do
    begin
      d := Round(Sqrt(Sqr(X - FX[i]) + Sqr(Y - FY[i])));
      if (d <= FR[i] + 6) and (d < bd) then
        begin
          bd := d;
          best := i;
        end;
    end;
  if best < 0 then Exit;
  FSel := best;
  DrawMatrix;
  ShowCard;
  LogLine(Format('select     : %s spend=%.0f risk=%.0f single=%d -> %s',
    [FSup[best].Name, FSup[best].Spend, FSup[best].Risk, FSup[best].Single,
     LocalAction(best)]));
end;

// The audit pumps the message queue; one shot only or the timer nests and the
// stack dies (exit code 0xC0000409).
procedure TLayaSupForm.TimerTick(Sender: TObject);
var
  i, best: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      best := 0;
      for i := 1 to High(FSup) do
        if FSup[i].Spend > FSup[best].Spend then best := i;
      FSel := best;
      DrawMatrix;
      ShowCard;
      LogLine(Format('selftest   : selected %s spend=%.0f risk=%.0f quad=%s action=%s',
        [FSup[FSel].Name, FSup[FSel].Spend, FSup[FSel].Risk,
         QuadText(Quadrant(FSel)), LocalAction(FSel)]));
      LogLine('selftest   : wide + narrow snapshots, then closing');
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaSupForm.AttachService;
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

procedure TLayaSupForm.AttachWork;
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

procedure TLayaSupForm.AttachDone;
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

procedure TLayaSupForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaSupForm.btnAdviceClick(Sender: TObject);
var
  i: Integer;
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  i := FSel;
  if (i < 0) or (i > High(FSup)) then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。矩阵和口径都是本机算的，' +
        '本机结论：' + ActionText(LocalAction(i));
      Exit;
    end;
  state := Format(
    'Supplier portfolio, %d suppliers, total annual spend %.0f (10k CNY). ' +
    'High-risk spend share %.1f%%, top-3 concentration %.1f%%, %d single-source suppliers. ' +
    'Selected supplier %s, category %s: annual spend %.0f, risk score %.0f out of 100, ' +
    'criticality %d of 5, single source %s, quadrant %s (spend vs median %.0f, risk line 60). ' +
    'Options: dual means develop a second source now; qualify means keep it but qualify a backup ' +
    'within a year; replace means tender it out or move the volume; negotiate means demand ' +
    'corrective action and renegotiate price and share; hold means keep and review quarterly. ' +
    'What should the buyer do with this supplier?',
    [Length(FSup), TotalSpend, FHighShare * 100, FCR3 * 100, FSingleCnt,
     FSup[i].Name, FSup[i].Cat, FSup[i].Spend, FSup[i].Risk, FSup[i].Crit,
     IfStr(FSup[i].Single = 1, 'yes', 'no'), QuadText(Quadrant(i)), FMedSpend]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the sourcing action for this supplier. Weigh spend, risk, criticality and ' +
    'single-source exposure, not the wording.');
  LayaChoiceOption(FQuestions.O['policy'], 'dual', 'Develop a second source now');
  LayaChoiceOption(FQuestions.O['policy'], 'qualify', 'Keep it, qualify a backup within a year');
  LayaChoiceOption(FQuestions.O['policy'], 'replace', 'Tender out or move the volume');
  LayaChoiceOption(FQuestions.O['policy'], 'negotiate', 'Corrective action plus price/share negotiation');
  LayaChoiceOption(FQuestions.O['policy'], 'hold', 'Keep and review quarterly');

  LogLine(Format('advice     : %s spend=%.0f risk=%.0f single=%d quad=%s',
    [FSup[i].Name, FSup[i].Spend, FSup[i].Risk, FSup[i].Single, QuadText(Quadrant(i))]));
  lblAdvice.Caption := '（laya 正在读这家供应商…）';
  TLayaBusy.Show(Self, '正在起草处置…', '模型读指标，给一个候选动作');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaSupForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaSupForm.AdviceDone;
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

  local := LocalAction(FSel);
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机规则：' + ActionText(local) +
        Format('（风险 %.0f，单源 %s）', [FSup[FSel].Risk,
         IfStr(FSup[FSel].Single = 1, '是', '否')]);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s（%.0f%%）' + LineEnding +
      '本机口径：%s' + LineEnding +
      '两者一致 → 按这个动作派单。',
      [ActionText(key), p * 100, ActionText(local)])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s（%.0f%%）' + LineEnding +
      '本机口径：%s（风险 %.0f，单源 %s）' + LineEnding +
      '不吻合 → 以规则为准。' + LineEnding +
      '单源与风险分是硬约束，措辞不改变断供概率。',
      [ActionText(key), p * 100, ActionText(local), FSup[FSel].Risk,
       IfStr(FSup[FSel].Single = 1, '是', '否')]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaSupForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('suppliers|%d', [Length(FSup)]));
    sl.Add('total_spend_k|' + FormatWholeTenths(TotalSpend));
    sl.Add(Format('high_risk_share_pct|%.1f', [FHighShare * 100]));
    sl.Add(Format('cr3_pct|%.1f', [FCR3 * 100]));
    sl.Add(Format('single_source|%d', [FSingleCnt]));
    sl.Add(Format('pending|%d', [FPending]));
    sl.Add(Format('selected|%s', [FSup[FSel].Name]));
    sl.Add(Format('selected_spend|%.0f', [FSup[FSel].Spend]));
    sl.Add(Format('selected_risk|%.0f', [FSup[FSel].Risk]));
    sl.Add('selected_quadrant|' + QuadText(Quadrant(FSel)));
    sl.Add('local_action|' + LocalAction(FSel));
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

procedure TLayaSupForm.SaveScreenshot;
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
