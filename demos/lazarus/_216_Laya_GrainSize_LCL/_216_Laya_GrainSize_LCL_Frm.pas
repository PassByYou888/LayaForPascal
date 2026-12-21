unit _216_Laya_GrainSize_LCL_Frm;
// ============================================================================
//  _216_Laya_GrainSize_LCL - 金相晶粒度 · 这块料是几级（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_216_Laya_GrainSize (VCL). Same Voronoi
//  grain field, same intercept measurement, same GB/T 6394 grade.
//
//  Why this demo exists: a heat-treatment batch has to be graded by intercept
//  count (GB/T 6394). Under the microscope a skilled hand counts grain
//  boundaries three times and gets three numbers, yet the report carries one
//  grade. Here a metallograph is really synthesised (Voronoi grains + twins +
//  second-phase particles) and a measuring line is drawn with the mouse: how
//  many boundaries it crosses, the mean intercept in micrometres, the grade G
//  and whether it clears the drawing requirement.
//
//  G = -6.6438*log10(L_mm) - 3.288   (ASTM E112 / GB/T 6394).
//
//  Note on reproducibility: the field is seeded, and Delphi's own LCG is
//  reproduced bit for bit (DRand*) so the port draws exactly the same grains
//  and therefore counts exactly the same boundaries as the VCL original.
//
//  Files next to the exe:
//      _216_Laya_GrainSize_LCL_service.json / _run.log / _stats.csv
//      _216_Laya_GrainSize_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   lay the three standard lines, capture, save, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}
{$ENDIF FPC}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  MW = 620;                 // metallograph width in pixels
  MH = 460;
  UM_PER_PX = 0.4;          // 1 px = 0.4 um, i.e. about 200x
  SEEDS = 96;               // 96 grains -> mean intercept about 20 um -> G about 8
  GRADE_MIN = 1.0;
  GRADE_MAX = 12.0;
  SPEC_GRADE = 6.0;         // drawing calls for G 6 or coarser
  BAR_W = 620;
  BAR_H = 62;

type
  // FPC has no PRGBQuad; a 32 bit DIB is BGRA in memory.
  TBgraQuad = packed record
    rgbBlue, rgbGreen, rgbRed, rgbAlpha: Byte;
  end;
  PBgraQuad = ^TBgraQuad;

  TLayaGrainForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgStage: TImage;
    lblBarCap: TLabel;
    imgBar: TImage;
    pnlRight: TPanel;
    lblCap1: TLabel;
    lblV1: TLabel;
    lblCap2: TLabel;
    lblV2: TLabel;
    lblCap3: TLabel;
    lblV3: TLabel;
    lblCap4: TLabel;
    lblV4: TLabel;
    lblCap5: TLabel;
    lblV5: TLabel;
    btnAuto: TButton;
    btnClear: TButton;
    btnField: TButton;
    btnOverheat: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnClearClick(Sender: TObject);
    procedure btnFieldClick(Sender: TObject);
    procedure btnOverheatClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure StageMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure StageMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure StageMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FCells: array[0..MW * MH - 1] of Byte;
    FGray: array[0..MW * MH - 1] of Byte;
    FSeedX, FSeedY: array[0..SEEDS - 1] of Integer;
    FAng: array[0..SEEDS - 1] of Double;
    FRaw, FBar: TBitmap;
    FSeed, FSeedCount: Integer;
    FRandSeed: Cardinal;
    FDragging: Boolean;
    FX1, FY1, FX2, FY2: Integer;
    FXs, FYs: array of Integer;
    FCross: Integer;
    FLenUm, FMeanUm, FGrade: Double;
    FHistLen: array[0..3] of Double;
    FHistCross: array[0..3] of Integer;
    FHX1, FHY1, FHX2, FHY2: array[0..3] of Integer;
    FHistN: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest,
      FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LayoutStage;
    function NextRand(const Range: Integer): Integer;
    function NextRand01: Double;
    procedure GenField(const Seed, Count: Integer);
    function CellAt(const X, Y: Integer): Integer;
    procedure Measure;
    procedure AutoMeasure;
    procedure ClearLines;
    procedure Render;
    procedure RenderBar;
    procedure UpdateKpi;
    function GradeOf(const Lum: Double): Double;
    function MeanInterceptUm: Double;
    function LocalKey: string;
    function VerdictText: string;
    procedure DrawOverlay(DC: TCanvas);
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
  LayaGrainForm: TLayaGrainForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020D0);
  CL_WARN = TColor($002080C0);

{ ------------------------------------------------- Delphi compatible RNG --- }
// The VCL demo uses the Delphi System.Random, which is a plain 32 bit LCG:
//   seed := seed * $08088405 + 1
//   Random(n) = high 32 bits of (seed * n)
//   Random    = seed / 2^32
// FPC ships a different generator, so it is re-implemented here to keep the
// grain field, the boundary count and the grade identical to the original.

function TLayaGrainForm.NextRand(const Range: Integer): Integer;
begin
  FRandSeed := FRandSeed * Cardinal($08088405) + 1;
  Result := Integer((UInt64(FRandSeed) * UInt64(Cardinal(Range))) shr 32);
end;

function TLayaGrainForm.NextRand01: Double;
begin
  FRandSeed := FRandSeed * Cardinal($08088405) + 1;
  Result := FRandSeed / 4294967296.0;
end;

{ ------------------------------------------------------------ grain field --- }

procedure TLayaGrainForm.GenField(const Seed, Count: Integer);
var
  i, k, x, y, best, bd, dx, dy, cid, v, cx, cy, r: Integer;
  d, s: Double;
begin
  FSeed := Seed;
  FSeedCount := Count;
  FRandSeed := Cardinal(Seed);

  for i := 0 to Count - 1 do
    begin
      FSeedX[i] := 10 + NextRand(MW - 20);
      FSeedY[i] := 10 + NextRand(MH - 20);
      FAng[i] := NextRand01 * Pi;
    end;

  // 1) Nearest Voronoi seed gives equiaxed grains.
  for y := 0 to MH - 1 do
    for x := 0 to MW - 1 do
      begin
        best := 0;
        bd := MaxInt;
        for i := 0 to Count - 1 do
          begin
            dx := x - FSeedX[i];
            dy := y - FSeedY[i];
            k := dx * dx + dy * dy;
            if k < bd then
              begin
                bd := k;
                best := i;
              end;
          end;
        FCells[y * MW + x] := best;
      end;

  // 2) Grey level: one base tone per grain, etched twins, fine noise.
  for y := 0 to MH - 1 do
    for x := 0 to MW - 1 do
      begin
        cid := FCells[y * MW + x];
        v := 146 + ((cid * 37) mod 44);
        v := v + NextRand(9) - 4;
        // Some grains carry parallel twin bands, typical of stainless steel.
        if (cid mod 5) = 0 then
          begin
            d := Abs(Cos(FAng[cid]) * (y - FSeedY[cid]) - Sin(FAng[cid]) * (x - FSeedX[cid]));
            if d < 2.4 then v := 218;
          end;
        FGray[y * MW + x] := Byte(Max(60, Min(250, v)));
      end;

  // 3) Boundaries: a different grain to the right or below etches dark.
  for y := 0 to MH - 1 do
    for x := 0 to MW - 1 do
      begin
        cid := FCells[y * MW + x];
        if ((x < MW - 1) and (FCells[y * MW + x + 1] <> cid)) or
           ((y < MH - 1) and (FCells[(y + 1) * MW + x] <> cid)) then
          FGray[y * MW + x] := 46;
      end;

  // 4) Second-phase particles (carbides, inclusions): dark specks.
  for i := 0 to 460 do
    begin
      cx := NextRand(MW - 4) + 2;
      cy := NextRand(MH - 4) + 2;
      r := NextRand(2);
      for dy := -r to r do
        for dx := -r to r do
          if (dx * dx + dy * dy <= r * r + 1) and (FGray[(cy + dy) * MW + (cx + dx)] > 60) then
            FGray[(cy + dy) * MW + (cx + dx)] := 38;
    end;

  // 5) A touch of defocus: one 3x3 mean pass.
  for y := 1 to MH - 2 do
    for x := 1 to MW - 2 do
      begin
        s := FGray[(y - 1) * MW + x - 1] + FGray[(y - 1) * MW + x] + FGray[(y - 1) * MW + x + 1] +
             FGray[y * MW + x - 1] + FGray[y * MW + x] + FGray[y * MW + x + 1] +
             FGray[(y + 1) * MW + x - 1] + FGray[(y + 1) * MW + x] + FGray[(y + 1) * MW + x + 1];
        FGray[y * MW + x] := Byte(Round(s / 9));
      end;
end;

function TLayaGrainForm.CellAt(const X, Y: Integer): Integer;
var
  cx, cy: Integer;
begin
  cx := Max(0, Min(MW - 1, X));
  cy := Max(0, Min(MH - 1, Y));
  Result := FCells[cy * MW + cx];
end;

{ ------------------------------------------------------------ measurement --- }

function TLayaGrainForm.GradeOf(const Lum: Double): Double;
begin
  // GB/T 6394 / ASTM E112: G = -6.6438*lg(L) - 3.288 with L in mm.
  if Lum <= 0 then
    Result := GRADE_MAX
  else
    Result := -6.6438 * Log10(Lum / 1000) - 3.288;
  Result := Max(GRADE_MIN, Min(GRADE_MAX, Result));
end;

function TLayaGrainForm.MeanInterceptUm: Double;
var
  i: Integer;
  totalLen: Double;
  totalCross: Integer;
begin
  totalLen := 0;
  totalCross := 0;
  if FHistN > 0 then
    for i := 0 to FHistN - 1 do
      begin
        totalLen := totalLen + FHistLen[i];
        totalCross := totalCross + FHistCross[i];
      end
  else
    begin
      totalLen := FLenUm;
      totalCross := FCross;
    end;
  if (totalLen <= 0) or (totalCross <= 0) then
    Result := 0
  else
    Result := totalLen / totalCross;
end;

procedure TLayaGrainForm.Measure;
var
  i, steps, prev, cur, len: Integer;
  t, px, py: Double;
begin
  SetLength(FXs, 0);
  SetLength(FYs, 0);
  FCross := 0;
  len := Round(Sqrt(Sqr(FX2 - FX1) + Sqr(FY2 - FY1)));
  FLenUm := len * UM_PER_PX;
  if len < 4 then Exit;

  steps := len;
  prev := CellAt(FX1, FY1);
  for i := 1 to steps do
    begin
      t := i / steps;
      px := FX1 + (FX2 - FX1) * t;
      py := FY1 + (FY2 - FY1) * t;
      cur := CellAt(Round(px), Round(py));
      if cur <> prev then
        begin
          Inc(FCross);
          SetLength(FXs, FCross);
          SetLength(FYs, FCross);
          FXs[FCross - 1] := Round(px);
          FYs[FCross - 1] := Round(py);
          prev := cur;
        end;
    end;

  if FCross > 0 then
    FMeanUm := FLenUm / FCross
  else
    FMeanUm := 0;
  FGrade := GradeOf(FMeanUm);
end;

procedure TLayaGrainForm.ClearLines;
begin
  FHistN := 0;
  FCross := 0;
  FLenUm := 0;
  FMeanUm := 0;
  FGrade := 0;
  SetLength(FXs, 0);
  SetLength(FYs, 0);
  UpdateKpi;
  Render;
  RenderBar;
end;

procedure TLayaGrainForm.AutoMeasure;
var
  lines: array[0..2, 0..3] of Integer;
  i: Integer;
begin
  // Standard practice: two horizontal lines plus one diagonal, same field.
  lines[0, 0] := 18; lines[0, 1] := MH div 4;      lines[0, 2] := MW - 18; lines[0, 3] := MH div 4;
  lines[1, 0] := 18; lines[1, 1] := MH * 3 div 4;  lines[1, 2] := MW - 18; lines[1, 3] := MH * 3 div 4;
  lines[2, 0] := 26; lines[2, 1] := 26;            lines[2, 2] := MW - 26; lines[2, 3] := MH - 26;

  FHistN := 0;
  for i := 0 to 2 do
    begin
      FX1 := lines[i, 0]; FY1 := lines[i, 1];
      FX2 := lines[i, 2]; FY2 := lines[i, 3];
      Measure;
      FHistLen[FHistN] := FLenUm;
      FHistCross[FHistN] := FCross;
      FHX1[FHistN] := FX1; FHY1[FHistN] := FY1;
      FHX2[FHistN] := FX2; FHY2[FHistN] := FY2;
      Inc(FHistN);
    end;
  // The last line stays on screen; the mean is taken over all three.
  FMeanUm := MeanInterceptUm;
  FGrade := GradeOf(FMeanUm);
end;

{ ---------------------------------------------------------------- drawing --- }

procedure TLayaGrainForm.DrawOverlay(DC: TCanvas);
var
  i, mx, my: Integer;
  lbl: string;
begin
  if FCross <= 0 then Exit;

  DC.Pen.Width := 1;
  DC.Pen.Color := TColor($0050A0FF);
  for i := 0 to FHistN - 1 do
    begin
      DC.MoveTo(FHX1[i], FHY1[i]);
      DC.LineTo(FHX2[i], FHY2[i]);
    end;

  for i := 0 to FCross - 1 do
    begin
      DC.Pen.Color := TColor($0030B030);
      mx := FXs[i];
      my := FYs[i];
      DC.MoveTo(mx - 4, my - 1);
      DC.LineTo(mx + 4, my + 1);
    end;

  DC.Pen.Color := TColor($003030C8);
  DC.Pen.Width := 2;
  DC.MoveTo(FX1, FY1);
  DC.LineTo(FX2, FY2);

  DC.Font.Name := 'Microsoft YaHei UI';
  DC.Font.Size := 8;
  DC.Brush.Style := bsClear;
  lbl := Format('  本次测线：%d 个晶界 / %.0f µm  ', [FCross, FLenUm]);
  DC.Brush.Style := bsSolid;
  DC.Brush.Color := TColor($00505050);
  DC.FillRect(Rect(0, 0, 214, 20));
  DC.Brush.Style := bsClear;
  DC.Font.Color := TColor($00F0F0F0);
  DC.Font.Size := 9;
  DC.TextOut(2, 2, lbl);
  DC.Font.Size := 8;

  // Scale bar: 50 um = 125 px.
  DC.Pen.Width := 2;
  DC.Pen.Color := clWhite;
  DC.MoveTo(16, MH - 20);
  DC.LineTo(16 + Round(50 / UM_PER_PX), MH - 20);
  DC.Pen.Color := TColor($00202020);
  DC.MoveTo(16, MH - 24);
  DC.LineTo(16, MH - 16);
  DC.MoveTo(16 + Round(50 / UM_PER_PX), MH - 24);
  DC.LineTo(16 + Round(50 / UM_PER_PX), MH - 16);
  DC.Font.Color := clWhite;
  DC.Font.Size := 9;
  DC.TextOut(16, MH - 40, '50 µm（200×）');

  DC.Font.Color := TColor($00E0E0E0);
  lbl := Format('视场 %d · %d 颗晶粒', [1 + (FSeed mod 7), FSeedCount]);
  DC.TextOut(MW - 160, MH - 22, lbl);
end;

procedure TLayaGrainForm.Render;
var
  x, y: Integer;
  v: Byte;
  line: PBgraQuad;
  c: TCanvas;
begin
  if FRaw = nil then
    begin
      FRaw := TBitmap.Create;
      FRaw.Width := MW;
      FRaw.Height := MH;
      FRaw.PixelFormat := pf32bit;
    end;

  for y := 0 to MH - 1 do
    begin
      line := PBgraQuad(FRaw.ScanLine[y]);
      for x := 0 to MW - 1 do
        begin
          v := FGray[y * MW + x];
          line[x].rgbRed := v;
          line[x].rgbGreen := v;
          line[x].rgbBlue := Min(255, v + 4);
          line[x].rgbAlpha := 0;
        end;
    end;

  c := FRaw.Canvas;
  DrawOverlay(c);
  imgStage.Picture.Assign(FRaw);
end;

procedure TLayaGrainForm.RenderBar;
var
  i, x0, x1, y0, y1: Integer;
  gstep, gx, gl, gr: Double;
  c: TCanvas;
begin
  if FBar = nil then
    begin
      FBar := TBitmap.Create;
      FBar.Width := BAR_W;
      FBar.Height := BAR_H;
    end;
  c := FBar.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := TColor($00FAFBFC);
  c.FillRect(Rect(0, 0, BAR_W, BAR_H));

  gstep := (BAR_W - 48) / (GRADE_MAX - GRADE_MIN);
  y0 := 26;
  y1 := 44;

  x0 := 24;
  x1 := 24 + Round((5.0 - GRADE_MIN) * gstep);
  c.Brush.Color := TColor($00C8C0E8);
  c.FillRect(Rect(x0, y0, x1, y1));
  c.Brush.Color := TColor($00B0E0F2);
  x0 := x1;
  x1 := 24 + Round((6.5 - GRADE_MIN) * gstep);
  c.FillRect(Rect(x0, y0, x1, y1));
  c.Brush.Color := TColor($00C8E8CE);
  x0 := x1;
  x1 := BAR_W - 24;
  c.FillRect(Rect(x0, y0, x1, y1));

  c.Pen.Color := TColor($00C0C4CA);
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 8;
  c.Font.Color := TColor($00909090);
  c.Brush.Style := bsClear;
  for i := 1 to 12 do
    begin
      gx := 24 + (i - GRADE_MIN) * gstep;
      c.Pen.Width := 1;
      c.MoveTo(Round(gx), y1);
      c.LineTo(Round(gx), y1 + 5);
      c.TextOut(Round(gx) - 4, y1 + 7, IntToStr(i));
    end;

  gl := 24 + (SPEC_GRADE - GRADE_MIN) * gstep;
  c.Pen.Color := TColor($003030C0);
  c.Pen.Width := 2;
  c.MoveTo(Round(gl), y0 - 8);
  c.LineTo(Round(gl), y1 + 6);
  c.Font.Color := TColor($003030C0);
  c.Font.Size := 8;
  c.TextOut(Round(gl) + 4, 4, '图纸 ≥ 6 级');

  if FGrade > 0 then
    begin
      gr := 24 + (FGrade - GRADE_MIN) * gstep;
      c.Pen.Color := TColor($00202020);
      c.Pen.Width := 2;
      c.Brush.Style := bsSolid;
      c.Brush.Color := TColor($00202020);
      c.Polygon([Point(Round(gr) - 7, y0 - 2), Point(Round(gr) + 7, y0 - 2), Point(Round(gr), y0 + 8)]);
      c.Brush.Style := bsClear;
      c.Font.Size := 10;
      c.Font.Style := [fsBold];
      c.Font.Color := CL_INK;
      c.TextOut(Round(gr) - 14, 4, Format('G %.1f', [FGrade]));
      c.Font.Style := [];
    end;

  imgBar.Picture.Assign(FBar);
end;

{ -------------------------------------------------------------------- kpi --- }

function TLayaGrainForm.LocalKey: string;
begin
  if FGrade >= 6.5 then Result := 'accept'
  else if FGrade >= 5.0 then Result := 'retest'
  else Result := 'reject';
end;

function TLayaGrainForm.VerdictText: string;
begin
  if FGrade <= 0 then
    Result := '先在照片上划一条测线'
  else if FGrade >= 6.5 then
    Result := Format('合格放行（G %.1f ≥ 6.5，细晶）', [FGrade])
  else if FGrade >= 5.0 then
    Result := Format('临界 G %.1f（5.0–6.5）：换视场再测三条', [FGrade])
  else
    Result := Format('粗晶 G %.1f < 5.0：不能放行，正火重做', [FGrade]);
end;

procedure TLayaGrainForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f µm（%d 个晶界）', [FLenUm, FCross]);
  lblV2.Caption := Format('%.1f µm', [MeanInterceptUm]);
  lblV3.Caption := Format('G %.1f', [FGrade]);
  lblV4.Caption := Format('%d 条', [FHistN]);
  lblV5.Caption := VerdictText;
  if FGrade >= 6.5 then lblV3.Font.Color := CL_GOOD
  else if FGrade >= 5.0 then lblV3.Font.Color := CL_ACC
  else lblV3.Font.Color := CL_BAD;
  lblV5.Font.Color := lblV3.Font.Color;
  if imgBar <> nil then RenderBar;
end;

{ --------------------------------------------------------------- interact --- }

procedure TLayaGrainForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  FDragging := True;
  FX1 := Max(2, Min(MW - 3, X));
  FY1 := Max(2, Min(MH - 3, Y));
  FX2 := FX1;
  FY2 := FY1;
end;

procedure TLayaGrainForm.StageMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  if not FDragging then Exit;
  FX2 := Max(2, Min(MW - 3, X));
  FY2 := Max(2, Min(MH - 3, Y));
  Measure;
  Render;
  RenderBar;
  lblV1.Caption := Format('%.0f µm（%d 个晶界）', [FLenUm, FCross]);
  lblV2.Caption := Format('%.1f µm', [FMeanUm]);
  lblV3.Caption := Format('G %.1f', [FGrade]);
end;

procedure TLayaGrainForm.StageMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  Measure;
  if (FLenUm > 20) and (FCross > 0) then
    begin
      if FHistN < 4 then
        begin
          FHistLen[FHistN] := FLenUm;
          FHistCross[FHistN] := FCross;
          FHX1[FHistN] := FX1; FHY1[FHistN] := FY1;
          FHX2[FHistN] := FX2; FHY2[FHistN] := FY2;
          Inc(FHistN);
        end
      else
        begin
          FHistLen[0] := FHistLen[1];
          FHistLen[1] := FHistLen[2];
          FHistLen[2] := FHistLen[3];
          FHistCross[0] := FHistCross[1];
          FHistCross[1] := FHistCross[2];
          FHistCross[2] := FHistCross[3];
          FHX1[0] := FHX1[1]; FHY1[0] := FHY1[1]; FHX2[0] := FHX2[1]; FHY2[0] := FHY2[1];
          FHX1[1] := FHX1[2]; FHY1[1] := FHY1[2]; FHX2[1] := FHX2[2]; FHY2[1] := FHY2[2];
          FHX1[2] := FHX1[3]; FHY1[2] := FHY1[3]; FHX2[2] := FHX2[3]; FHY2[2] := FHY2[3];
          FHistLen[3] := FLenUm;
          FHistCross[3] := FCross;
          FHX1[3] := FX1; FHY1[3] := FY1;
          FHX2[3] := FX2; FHY2[3] := FY2;
        end;
    end;
  UpdateKpi;
  Render;
  LogLine(Format('measure    : 长 %.0f µm，交 %d 个晶界，L %.1f µm，G %.1f，%s',
    [FLenUm, FCross, MeanInterceptUm, FGrade, VerdictText]));
end;

procedure TLayaGrainForm.btnAutoClick(Sender: TObject);
begin
  AutoMeasure;
  UpdateKpi;
  Render;
  LogLine(Format('automeasure: 三条测线，合计 %d 个晶界，L %.1f µm，G %.1f，%s',
    [FHistCross[0] + FHistCross[1] + FHistCross[2], FMeanUm, FGrade, VerdictText]));
end;

procedure TLayaGrainForm.btnClearClick(Sender: TObject);
begin
  ClearLines;
  LogLine('clear      : 清空测线');
end;

procedure TLayaGrainForm.btnFieldClick(Sender: TObject);
begin
  GenField(FSeed + 104729, SEEDS);
  ClearLines;
  Render;
  LogLine(Format('new field  : 换一个视场（seed %d，%d 颗晶粒）', [FSeed, SEEDS]));
end;

procedure TLayaGrainForm.btnOverheatClick(Sender: TObject);
begin
  GenField(FSeed + 7919, 12);
  ClearLines;
  Render;
  LogLine(Format('overheat   : 换一炉过热料（seed %d，只剩 %d 颗晶粒）——晶粒长大了', [FSeed, 12]));
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaGrainForm.AttachService;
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

procedure TLayaGrainForm.AttachWork;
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

procedure TLayaGrainForm.AttachDone;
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

procedure TLayaGrainForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaGrainForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Metallography, austenitic steel, 200x, field 248 by 184 micrometres. ' +
    'Mean intercept length %.1f micrometres over %d test lines, grain size grade G %.1f ' +
    '(ASTM E112 formula). Drawing calls for G 6.0 minimum; release needs 6.5, ' +
    '5.0 to 6.5 is borderline and should be re-measured on other fields, below 5.0 is coarse grain. ' +
    'Question: accept, retest or reject?',
    [MeanInterceptUm, Max(1, FHistN), FGrade]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide the disposition of this heat treatment batch.');
  LayaChoiceOption(FQuestions.O['disposition'], 'accept', 'Release the batch');
  LayaChoiceOption(FQuestions.O['disposition'], 'retest', 'Measure more fields before deciding');
  LayaChoiceOption(FQuestions.O['disposition'], 'reject', 'Coarse grain, renormalise');

  LogLine(Format('advice     : local=%s (G %.1f)', [LocalKey, FGrade]));
  lblAdvice.Caption := '（laya 正在看截距与级差…）';
  TLayaBusy.Show(Self, '正在判合不合格…', '模型看 G 级与图纸要求');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaGrainForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaGrainForm.AdviceDone;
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
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '一致 → 按这个走，报告上写 G ' + Format('%.1f', [FGrade]) + '、' +
      IntToStr(Max(1, FHistN)) + ' 条测线。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以照片上数出来的晶界为准（船级社认 GB/T 6394 的数）。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaGrainForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('seeds|%d', [FSeedCount]));
    sl.Add(Format('lines|%d', [Max(1, FHistN)]));
    sl.Add(Format('last_len_um|%.1f', [FLenUm]));
    sl.Add(Format('last_crossings|%d', [FCross]));
    sl.Add(Format('L_um|%.2f', [MeanInterceptUm]));
    sl.Add(Format('grade_G|%.2f', [FGrade]));
    sl.Add(Format('spec_G|%.1f', [SPEC_GRADE]));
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

procedure TLayaGrainForm.SaveScreenshot;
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

procedure TLayaGrainForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaGrainForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      AutoMeasure;
      UpdateKpi;
      Render;
      LogLine(Format('selftest   : 三条测线 %d 个晶界，L %.1f µm，G %.1f，%s',
        [FHistCross[0] + FHistCross[1] + FHistCross[2], FMeanUm, FGrade, VerdictText]));
      Update;
      Application.ProcessMessages;
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------- form --- }

procedure TLayaGrainForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FDragging := False;
  FHistN := 0;
  FCross := 0;
  FLenUm := 0;
  FMeanUm := 0;
  FGrade := 0;

  GenField(20261209, SEEDS);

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

  LayoutStage;
  Render;
  RenderBar;
  LogLine(Format('field      : 200× 金相，%d 颗等轴晶，1 px = %.1f µm，要求 ≥ %.0f 级',
    [SEEDS, UM_PER_PX, SPEC_GRADE]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaGrainForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaGrainForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRaw);
  FreeAndNil(FBar);
  FreeAndNil(FLog);
end;

procedure TLayaGrainForm.LayoutStage;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaGrainForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

end.
