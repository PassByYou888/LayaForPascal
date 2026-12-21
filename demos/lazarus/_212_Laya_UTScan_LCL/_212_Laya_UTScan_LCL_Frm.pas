unit _212_Laya_UTScan_LCL_Frm;
// ============================================================================
//  _212_Laya_UTScan_LCL - 超声检测 · 拖探头看波形（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_212_Laya_UTScan (VCL). Every control is
//  declared in the .lfm; the painting all happens on one TBitmap handed to
//  imgScope, exactly as the original did.
//
//  Why this demo exists: an NDT report only carries pass or fail, but what the
//  man at the set actually has to judge is where the probe is, whether that
//  echo is a defect or a geometry reflection, and how far above the DAC it
//  sits. Three pictures share one window: the plate section with the probe on
//  it, the A-scan (depth against amplitude, with the DAC line), and the B-scan
//  (probe position against depth, painted as each column is scanned). Drag the
//  mouse or press 自动扫查 and the verdict follows.
//
//  Rule: NB/T 47013.3, straight beam. Echo above the DAC line fails and needs
//  repair; between 0.6 and 1.0 the plate gets a stricter re-inspection.
//
//  Files next to the exe:
//      _212_Laya_UTScan_LCL_service.json / _run.log / _stats.csv
//      _212_Laya_UTScan_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   sweep the whole 380 mm, save, screenshot, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy, Laya.Visual, Laya.Canvas2D;

const
  BSCAN_COLS = 190;    // 0..380 mm, one column every 2 mm
  BSCAN_ROWS = 64;     // 0..24 mm, one row every 0.375 mm
  SCAN_STEP_MM = 2;    // frame pitch of the automatic sweep
  WSAMP = 260;         // A-scan samples over 0..30 mm

type
  TLayaUTForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlRight: TPanel;
    lblKpiCap1: TLabel;
    lblKpi1: TLabel;
    lblKpiCap2: TLabel;
    lblKpi2: TLabel;
    lblKpiCap3: TLabel;
    lblKpi3: TLabel;
    lblSelCap: TLabel;
    lblSel: TLabel;
    lblPeakCap: TLabel;
    lblPeak: TLabel;
    lblVerdictCap: TLabel;
    lblVerdict: TLabel;
    btnScan: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgScope: TImage;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure ScopeMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ScopeMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ScopeMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnScanClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FScope: TBitmap;
    FBScan: array[0..BSCAN_COLS - 1, 0..BSCAN_ROWS - 1] of Byte;
    FProbeMm: Double;
    FDragging, FAutoScan, FScanning: Boolean;
    FScanFrom: Double;
    FScanTick: Cardinal;
    FWave: array[0..WSAMP - 1] of Double;
    FPeakPct: Double;
    FPeakDepth: Double;
    FMaxRatio: Double;
    FMaxAtMm: Double;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest,
      FSelfDone, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LayoutStage;
    procedure ClearBScan;
    procedure BuildWave;
    procedure AddBScanColumn;
    procedure DrawAll;
    procedure DrawWorkpiece(DC: TCanvas; const R: TRect);
    procedure DrawAScan(DC: TCanvas; const R: TRect);
    procedure DrawBScan(DC: TCanvas; const R: TRect);
    procedure SetProbe(AMm: Double);
    procedure UpdateKpi;
    function DefectAmpAt(AMm, ADepth: Double): Double;
    function DacAt(ADepth: Double): Double;
    function VerdictText: string;
    function LocalKey: string;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaUTForm: TLayaUTForm;

implementation

{$R *.lfm}

const
  PLATE_MM = 24.0;
  SCAN_LEN_MM = 380.0;

  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00C07020);
  CL_BAD = TColor($002020D0);
  CL_GOOD = TColor($00407A3C);
  CL_STEEL = TColor($00C8C2B8);

type
  TUtDefect = record
    Xmm, Depth, Size, Len: Double;
    Kind: Integer;   // 0 porosity, 1 slag inclusion, 2 lack of fusion
  end;

const
  // Three seeded indications. Xmm is the probe position where they sit, Depth
  // and Size are in mm, Len is the sound-beam footprint along the scan axis.
  Defs: array[0..2] of TUtDefect = (
    (Xmm: 95;  Depth: 9;  Size: 2.0; Len: 4;  Kind: 0),
    (Xmm: 250; Depth: 15; Size: 4.0; Len: 10; Kind: 1),
    (Xmm: 340; Depth: 5;  Size: 3.0; Len: 22; Kind: 2));

{ ------------------------------------------------------------------ form --- }

procedure TLayaUTForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FDragging := False;
  FAutoScan := False;
  FScanning := False;
  FProbeMm := 60;
  FScanFrom := 0;
  FPeakPct := 0;
  FPeakDepth := 0;
  FMaxRatio := 0;
  FMaxAtMm := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  ClearBScan;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine('plate      : 24 mm 钢板，扫查长度 380 mm，3 处预置缺陷（气孔/夹渣/未熔合）');

  SetProbe(60);

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 12;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaUTForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  if FTimer <> nil then FTimer.Enabled := False;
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

procedure TLayaUTForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FScope);
  FreeAndNil(FLog);
end;

procedure TLayaUTForm.LayoutStage;
begin
  if (imgScope = nil) or (pnlStage = nil) then Exit;
  imgScope.Left := 10;
  imgScope.Top := 34;
  imgScope.Width := pnlStage.ClientWidth - 20;
  imgScope.Height := pnlStage.ClientHeight - 46;
  if imgScope.Height < 380 then imgScope.Height := 380;
  DrawAll;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaUTForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ----------------------------------------------------------------- model --- }

function TLayaUTForm.DefectAmpAt(AMm, ADepth: Double): Double;
// Echo amplitude 0..1 from the indication at this position and depth, 0 when
// the probe is not over one.
var
  i: Integer;
  d: TUtDefect;
  dx, halfLen, near, hit: Double;
begin
  Result := 0;
  for i := 0 to High(Defs) do
    begin
      d := Defs[i];
      halfLen := Max(3.0, d.Len / 2);
      dx := Abs(AMm - d.Xmm);
      if dx > halfLen then Continue;
      // Envelope along the length: strongest in the middle, weaker at the edges.
      near := 1 - 0.55 * (dx / halfLen);
      // Depth direction: the indication is a narrow pulse around d.Depth.
      hit := Exp(-Sqr((ADepth - d.Depth) / 1.2));
      Result := Max(Result, d.Size / 4.0 * near * hit);
    end;
end;

function TLayaUTForm.DacAt(ADepth: Double): Double;
begin
  // DAC curve: attenuates with depth, still 0.55 near the 24 mm back wall.
  Result := 0.92 * Exp(-ADepth / 45.0);
end;

procedure TLayaUTForm.BuildWave;
var
  i: Integer;
  d, amp: Double;
begin
  for i := 0 to WSAMP - 1 do
    FWave[i] := 0;

  FPeakPct := 0;
  FPeakDepth := 0;

  // Initial pulse at d ~ 0.
  for i := 0 to WSAMP - 1 do
    begin
      d := 30.0 * i / (WSAMP - 1);
      FWave[i] := 1.0 * Exp(-Sqr(d / 0.45));
    end;
  // Back wall echo at 24 mm.
  for i := 0 to WSAMP - 1 do
    begin
      d := 30.0 * i / (WSAMP - 1);
      FWave[i] := FWave[i] + 0.42 * Exp(-Sqr((d - PLATE_MM) / 0.7));
    end;
  // Defect echo, added sample by sample. The VCL original had an extra first
  // pass here whose contribution was multiplied by zero; it is dropped, the
  // resulting waveform is identical.
  for i := 0 to WSAMP - 1 do
    begin
      d := 30.0 * i / (WSAMP - 1);
      amp := DefectAmpAt(FProbeMm, d);
      if amp > 0.0001 then
        begin
          FWave[i] := FWave[i] + amp;
          if (d > 1.0) and (amp > FPeakPct) then
            begin
              FPeakPct := amp;
              FPeakDepth := d;
            end;
        end;
    end;

  // A little noise so it looks like an instrument. Fixed seed: the picture has
  // to be the same on every run, and the noise must not touch FPeakPct.
  RandSeed := 12345;
  for i := 0 to WSAMP - 1 do
    FWave[i] := Max(0, Min(1.05, FWave[i] + (Random - 0.5) * 0.012));

  // The greatest equivalent is taken from the A-scan peak, not from the B-scan
  // grid: the grid samples depth far too coarsely to size a defect.
  if FPeakPct > 0.05 then
    begin
      d := FPeakPct / Max(0.05, DacAt(FPeakDepth));
      if d > FMaxRatio then
        begin
          FMaxRatio := d;
          FMaxAtMm := FProbeMm;
        end;
    end;
end;

procedure TLayaUTForm.ClearBScan;
var
  c, r: Integer;
begin
  for c := 0 to BSCAN_COLS - 1 do
    for r := 0 to BSCAN_ROWS - 1 do
      FBScan[c, r] := 0;
  FMaxRatio := 0;
  FMaxAtMm := 0;
end;

procedure TLayaUTForm.AddBScanColumn;
var
  c, r: Integer;
  d, amp, ratio: Double;
begin
  c := Round(FProbeMm / (SCAN_LEN_MM / (BSCAN_COLS - 1)));
  if (c < 0) or (c >= BSCAN_COLS) then Exit;
  for r := 0 to BSCAN_ROWS - 1 do
    begin
      d := PLATE_MM * r / (BSCAN_ROWS - 1);
      amp := 0;
      if d > 0.8 then amp := DefectAmpAt(FProbeMm, d);
      FBScan[c, r] := Round(Max(0, Min(1, amp)) * 255);
      if amp > 0 then
        begin
          ratio := amp / Max(0.05, DacAt(d));
          if ratio > FMaxRatio then
            begin
              FMaxRatio := ratio;
              FMaxAtMm := FProbeMm;
            end;
        end;
    end;
end;

procedure TLayaUTForm.SetProbe(AMm: Double);
begin
  if AMm < 0 then AMm := 0;
  if AMm > SCAN_LEN_MM then AMm := SCAN_LEN_MM;
  FProbeMm := AMm;
  BuildWave;
  AddBScanColumn;
  DrawAll;
  UpdateKpi;
end;

{ ----------------------------------------------------------------- paint --- }

procedure TLayaUTForm.DrawWorkpiece(DC: TCanvas; const R: TRect);
var
  i, x, w, y1, y2: Integer;
  tm: Double;
  d: TUtDefect;
begin
  LVText(DC, R.Left, R.Top - 18, '工件剖面（24 mm 钢板，直探头 5 MHz φ14）', CL_MUTE, 8, False);

  DC.Brush.Color := CL_STEEL;
  DC.Pen.Color := TColor($00908A80);
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
  DC.Brush.Color := TColor($00B8B2A8);
  DC.FillRect(Rect(R.Left + 2, R.Top + 2, R.Right - 2, R.Bottom - 2));

  // Depth scale: the plate is drawn depth-first, so the grid runs vertically.
  for i := 0 to 4 do
    begin
      tm := PLATE_MM * i / 4;
      x := R.Top + Round((R.Bottom - R.Top) * i / 4);
      LVDashedH(DC, R.Left, R.Right, x, TColor($00A8A296));
      LVText(DC, R.Left, x - 6, Format('%.0f', [tm]), CL_MUTE, 7);
    end;

  for i := 0 to High(Defs) do
    begin
      d := Defs[i];
      x := R.Left + Round((R.Right - R.Left) * d.Xmm / SCAN_LEN_MM);
      w := Round((R.Right - R.Left) * d.Len / SCAN_LEN_MM);
      y1 := R.Top + Round((R.Bottom - R.Top) * (d.Depth - 1.2) / PLATE_MM);
      y2 := R.Top + Round((R.Bottom - R.Top) * (d.Depth + 1.2) / PLATE_MM);
      DC.Brush.Color := TColor($00506088);
      DC.Pen.Color := TColor($00405070);
      DC.Ellipse(x - Max(3, w div 2), y1, x + Max(3, w div 2), y2);
    end;

  // Probe body sitting on the surface, with its beam drawn through the plate.
  x := R.Left + Round((R.Right - R.Left) * FProbeMm / SCAN_LEN_MM);
  DC.Brush.Color := TColor($00E8E4DC);
  DC.Pen.Color := TColor($00686058);
  DC.Rectangle(x - 16, R.Top - 22, x + 16, R.Top - 2);
  DC.Brush.Color := TColor($00C8C0B4);
  DC.FillRect(Rect(x - 14, R.Top - 20, x + 14, R.Top - 4));
  DC.Pen.Color := TColor($0030A0E0);
  DC.Pen.Style := psDot;
  DC.MoveTo(x, R.Top);
  DC.LineTo(x, R.Bottom);
  DC.Pen.Style := psSolid;
  LVTextCenter(DC, x, R.Top - 40, Format('%.0f mm', [FProbeMm]), TColor($002880E0), 8, True);
end;

procedure TLayaUTForm.DrawAScan(DC: TCanvas; const R: TRect);
var
  i, x, y: Integer;
  d: Double;
  pts: array of TPoint;
begin
  LVText(DC, R.Left, R.Top - 18, 'A 扫（横轴深度 0–30 mm，纵轴波幅；虚线 = DAC 判废线）', CL_MUTE, 8, False);
  DC.Brush.Color := TColor($00FAFBF8);
  DC.Pen.Color := TColor($00DADCD4);
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
  C2Grid(DC, R, 40, TColor($00ECEEE6));

  // DAC reference line.
  DC.Pen.Color := TColor($00408AE0);
  DC.Pen.Style := psDash;
  DC.MoveTo(R.Left, R.Bottom - Round((R.Bottom - R.Top) * DacAt(0) * 0.9));
  for i := 1 to 60 do
    begin
      d := 30.0 * i / 60;
      x := R.Left + Round((R.Right - R.Left) * i / 60);
      y := R.Bottom - Round((R.Bottom - R.Top) * DacAt(d) * 0.9);
      DC.LineTo(x, y);
    end;
  DC.Pen.Style := psSolid;

  // Waveform.
  SetLength(pts, WSAMP);
  for i := 0 to WSAMP - 1 do
    begin
      x := R.Left + Round((R.Right - R.Left) * i / (WSAMP - 1));
      y := R.Bottom - Round((R.Bottom - R.Top) * Min(1.0, FWave[i]) * 0.94);
      pts[i] := Point(x, y);
    end;
  DC.Pen.Color := TColor($00206040);
  DC.Pen.Width := 1;
  for i := 1 to WSAMP - 1 do
    begin
      DC.MoveTo(pts[i - 1].X, pts[i - 1].Y);
      DC.LineTo(pts[i].X, pts[i].Y);
    end;

  // Peak marker with its depth, the number an inspector writes down.
  if FPeakPct > 0.05 then
    begin
      x := R.Left + Round((R.Right - R.Left) * FPeakDepth / 30.0);
      y := R.Bottom - Round((R.Bottom - R.Top) * Min(1.0, FPeakPct) * 0.94);
      DC.Brush.Color := CL_BAD;
      DC.Pen.Color := CL_BAD;
      DC.Ellipse(x - 3, y - 3, x + 3, y + 3);
      LVText(DC, x + 6, y - 14, Format('%.0f%% @%.1f mm', [FPeakPct * 100, FPeakDepth]),
        CL_BAD, 8, True);
    end;

  for i := 0 to 3 do
    LVText(DC, R.Left + Round((R.Right - R.Left) * i * 10 / 30) - 4, R.Bottom + 4,
      Format('%d', [i * 10]), CL_MUTE, 7);
  LVText(DC, R.Right - 18, R.Bottom + 4, 'mm', CL_MUTE, 7);
end;

procedure TLayaUTForm.DrawBScan(DC: TCanvas; const R: TRect);
var
  c, rr, x0: Integer;
  v: Byte;
  col: TColor;
  row: PByte;         // ScanLine as raw bytes: PByteArray indexing is not accepted here
  bmp: TBitmap;
begin
  LVText(DC, R.Left, R.Top - 18,
    'B 扫（横轴探头位置 0–380 mm，纵轴深度 0–24 mm；亮 = 波幅高）', CL_MUTE, 8, False);
  DC.Brush.Color := TColor($00202020);
  DC.Pen.Color := TColor($00606060);
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);

  // The B-scan is a 190x64 pixel map stretched over the panel: one pixel per
  // scan column, one per depth row, which keeps the grey scale exact.
  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.Width := BSCAN_COLS;
    bmp.Height := BSCAN_ROWS;
    for rr := 0 to BSCAN_ROWS - 1 do
      begin
        row := bmp.ScanLine[rr];
        for c := 0 to BSCAN_COLS - 1 do
          begin
            v := FBScan[c, rr];
            if v = 0 then
              col := TColor($00202020)
            else
              col := C2Heat(0.25 + 0.75 * v / 255);
            row[c * 3 + 0] := (ColorToRGB(col) shr 16) and $FF;
            row[c * 3 + 1] := (ColorToRGB(col) shr 8) and $FF;
            row[c * 3 + 2] := ColorToRGB(col) and $FF;
          end;
      end;
    DC.StretchDraw(Rect(R.Left + 1, R.Top + 1, R.Right - 1, R.Bottom - 1), bmp);
  finally
    bmp.Free;
  end;

  DC.Pen.Color := TColor($00606060);
  DC.Brush.Style := bsClear;
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
  DC.Brush.Style := bsSolid;

  // Probe position line keeps the two pictures tied together.
  x0 := R.Left + Round((R.Right - R.Left) * FProbeMm / SCAN_LEN_MM);
  DC.Pen.Color := TColor($0030A0E0);
  DC.MoveTo(x0, R.Top);
  DC.LineTo(x0, R.Bottom);

  LVText(DC, R.Left - 2, R.Bottom + 4, '0', CL_MUTE, 7);
  LVText(DC, R.Left + Round((R.Right - R.Left) * 100 / SCAN_LEN_MM) - 8, R.Bottom + 4, '100', CL_MUTE, 7);
  LVText(DC, R.Left + Round((R.Right - R.Left) * 200 / SCAN_LEN_MM) - 8, R.Bottom + 4, '200', CL_MUTE, 7);
  LVText(DC, R.Left + Round((R.Right - R.Left) * 300 / SCAN_LEN_MM) - 8, R.Bottom + 4, '300', CL_MUTE, 7);
  LVTextRight(DC, R.Right, R.Bottom + 4, '380 mm', CL_MUTE, 7);
  LVText(DC, R.Left - 26, R.Top - 2, '0', CL_MUTE, 7);
  LVText(DC, R.Left - 26, R.Bottom - 10, '24', CL_MUTE, 7);
end;

procedure TLayaUTForm.DrawAll;
var
  W, H: Integer;
  R1, R2, R3: TRect;
begin
  if imgScope = nil then Exit;
  if (imgScope.Width < 20) or (imgScope.Height < 20) then Exit;
  if FScope = nil then FScope := TBitmap.Create;
  W := imgScope.Width;
  H := imgScope.Height;
  FScope.Width := W;
  FScope.Height := H;
  FScope.Canvas.Brush.Color := CL_BG;
  FScope.Canvas.FillRect(Rect(0, 0, W, H));

  R1 := Rect(70, 54, W - 30, 150);
  R2 := Rect(70, 196, W - 30, 330);
  R3 := Rect(70, 388, W - 30, H - 24);

  DrawWorkpiece(FScope.Canvas, R1);
  DrawAScan(FScope.Canvas, R2);
  DrawBScan(FScope.Canvas, R3);

  imgScope.Picture.Assign(FScope);
end;

{ ------------------------------------------------------------------- kpi --- }

procedure TLayaUTForm.UpdateKpi;
var
  i, best: Integer;
  d: Double;
  hitName: string;
begin
  lblKpi1.Caption := Format('%.0f mm', [FProbeMm]);
  d := DefectAmpAt(FProbeMm, FPeakDepth);
  if d > 0.01 then
    lblKpi2.Caption := Format('%.0f%% / %.0f%%', [FPeakPct * 100, DacAt(FPeakDepth) * 100])
  else
    lblKpi2.Caption := '—';

  if FMaxRatio > 0 then
    lblKpi3.Caption := Format('%.2f × DAC @ %.0f mm', [FMaxRatio, FMaxAtMm])
  else
    lblKpi3.Caption := '还没扫到缺陷';

  // Nearest indication under the probe; the larger one wins when two overlap.
  best := -1;
  for i := 0 to High(Defs) do
    if Abs(FProbeMm - Defs[i].Xmm) <= Max(3.0, Defs[i].Len / 2) then
      if (best < 0) or (Defs[i].Size > Defs[best].Size) then best := i;

  if best < 0 then
    begin
      lblSel.Caption := '（没有）';
      lblPeak.Caption := '—';
    end
  else
    begin
      case Defs[best].Kind of
        0: hitName := '气孔';
        1: hitName := '夹渣';
      else
        hitName := '未熔合';
      end;
      lblSel.Caption := Format('%s φ%.0f @ %.1f mm', [hitName, Defs[best].Size, Defs[best].Depth]);
      lblPeak.Caption := Format('%.0f%%（DAC %.0f%%）',
        [DefectAmpAt(FProbeMm, Defs[best].Depth) * 100, DacAt(Defs[best].Depth) * 100]);
    end;

  lblVerdict.Caption := VerdictText;
  if FMaxRatio > 1.0 then lblVerdict.Font.Color := CL_BAD
  else lblVerdict.Font.Color := CL_GOOD;
end;

function TLayaUTForm.VerdictText: string;
begin
  if FMaxRatio > 1.0 then
    Result := Format('超标 %.2f×，返修复验', [FMaxRatio])
  else if FMaxRatio > 0.6 then
    Result := Format('接近 DAC（%.2f×），加严复验', [FMaxRatio])
  else if FMaxRatio > 0 then
    Result := Format('低于 DAC（%.2f×），合格', [FMaxRatio])
  else
    Result := '尚未扫到缺陷';
end;

function TLayaUTForm.LocalKey: string;
begin
  if FMaxRatio > 1.0 then Result := 'rework'
  else if FMaxRatio > 0.6 then Result := 'recheck'
  else Result := 'pass';
end;

{ ----------------------------------------------------------------- mouse --- }

procedure TLayaUTForm.ScopeMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := True;
  SetProbe((X - 70) / Max(1, imgScope.Width - 100) * SCAN_LEN_MM);
end;

procedure TLayaUTForm.ScopeMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  if FDragging then
    SetProbe((X - 70) / Max(1, imgScope.Width - 100) * SCAN_LEN_MM);
end;

procedure TLayaUTForm.ScopeMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := False;
  LogLine(Format('probe      : %.0f mm，波高 %.0f%%，最大 %.2f× DAC，%s',
    [FProbeMm, FPeakPct * 100, FMaxRatio, VerdictText]));
end;

procedure TLayaUTForm.btnScanClick(Sender: TObject);
begin
  FAutoScan := True;
  FScanning := True;
  FScanFrom := 0;
  FScanTick := GetTickCount;
  LogLine('scan       : 自动扫查开始（0 → 380 mm）');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaUTForm.AttachService;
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

procedure TLayaUTForm.AttachWork;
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

procedure TLayaUTForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok  : ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaUTForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaUTForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按 DAC：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Ultrasonic inspection of a 24 mm carbon steel plate, straight beam probe, ' +
    'scan length 380 mm. Three indications were found: a porosity of size 2 at depth 9 mm, ' +
    'a slag inclusion of size 4 at depth 15 mm, and a lack of fusion of size 3 at depth 5 mm. ' +
    'The highest echo measured %.2f times the DAC reference at %.0f mm probe position. ' +
    'Rule: any echo above the DAC line fails and needs repair. ' +
    'Question: pass this plate, send it to rework, or re-inspect with a stricter setup? ' +
    'pass, rework or recheck.',
    [FMaxRatio, FMaxAtMm]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide the disposition of this plate after ultrasonic inspection.');
  LayaChoiceOption(FQuestions.O['disposition'], 'pass', 'Accept the plate');
  LayaChoiceOption(FQuestions.O['disposition'], 'rework', 'Mark for repair and re-test');
  LayaChoiceOption(FQuestions.O['disposition'], 'recheck', 'Re-inspect with a stricter procedure');

  LogLine(Format('advice     : local=%s (max %.2f x DAC at %.0f mm)',
    [LocalKey, FMaxRatio, FMaxAtMm]));
  lblAdvice.Caption := '（laya 正在看这三处缺陷与 DAC…）';
  TLayaBusy.Show(Self, '正在判板…', '模型看缺陷当量与 DAC 的关系');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaUTForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaUTForm.AdviceDone;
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
          a := res.Answer('disposition');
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

  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机按 DAC：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '一致 → 按这个处置走，报告里写清当量、深度、探头位置。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以 DAC 当量为准。' + LineEnding +
      '探伤报告是要签字的，签的是波幅，不是语气。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaUTForm.SaveStatsCsv;
var
  sl: TStringList;
  i, over: Integer;
  fn: string;
begin
  over := 0;
  for i := 0 to High(Defs) do
    if DefectAmpAt(Defs[i].Xmm, Defs[i].Depth) > DacAt(Defs[i].Depth) then Inc(over);
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add('plate_mm|24');
    sl.Add('scan_len_mm|380');
    sl.Add(Format('defects|%d', [Length(Defs)]));
    sl.Add(Format('defects_over_dac|%d', [over]));
    sl.Add(Format('max_ratio|%.2f', [FMaxRatio]));
    sl.Add(Format('max_at_mm|%.0f', [FMaxAtMm]));
    sl.Add(Format('probe_mm|%.0f', [FProbeMm]));
    sl.Add(Format('peak_pct|%.1f', [FPeakPct * 100]));
    sl.Add(Format('peak_depth_mm|%.1f', [FPeakDepth]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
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

procedure TLayaUTForm.SaveScreenshot;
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

procedure TLayaUTForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaUTForm.TimerTick(Sender: TObject);
var
  t: Double;
  scanDone: Boolean;   // 'done' would read as a local shadowing nothing, kept plain
begin
  if FRunner <> nil then FRunner.Tick;
  scanDone := False;
  if FScanning then
    begin
      // A fixed 2 mm step, about 190 frames or 2.3 s. Stepping by elapsed time
      // gives a 6-7 mm pitch that can jump clean over the 250 mm slag, and the
      // equivalent then flickers between frames.
      if FProbeMm + SCAN_STEP_MM >= SCAN_LEN_MM then
        begin
          SetProbe(SCAN_LEN_MM);
          FScanning := False;
          FAutoScan := False;
          scanDone := True;
        end
      else
        SetProbe(FProbeMm + SCAN_STEP_MM);
      if scanDone then
        LogLine(Format('scan       : 扫完，最大 %.2f× DAC @ %.0f mm，%s',
          [FMaxRatio, FMaxAtMm, VerdictText]));
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      ClearBScan;
      t := 0;
      while t <= SCAN_LEN_MM do
        begin
          FProbeMm := t;
          BuildWave;
          AddBScanColumn;
          t := t + 2;
        end;
      FProbeMm := 250;
      BuildWave;
      DrawAll;
      UpdateKpi;
      Update;
      Application.ProcessMessages;
      LogLine(Format('selftest   : 扫完 380 mm，最大 %.2f× DAC @ %.0f mm，%s',
        [FMaxRatio, FMaxAtMm, VerdictText]));
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

end.
