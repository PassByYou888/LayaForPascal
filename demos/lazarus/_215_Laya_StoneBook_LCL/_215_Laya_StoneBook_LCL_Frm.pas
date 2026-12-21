unit _215_Laya_StoneBook_LCL_Frm;
// ============================================================================
//  _215_Laya_StoneBook_LCL - 岩板对花 · 缝对不上差几毫米（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_215_Laya_StoneBook (VCL). Same noise field,
//  same seam cost, same loupe; the window is declared in the .lfm.
//
//  Why this demo exists: book-matched porcelain slabs are cut mirrored from one
//  block, so the grain has to meet in the middle seam. On site that judgement
//  is "look at it and squint": nobody can say whether the offset is 2 mm or
//  8 mm, and that decides trim-the-edge versus reject-the-slab. Here both
//  halves are rendered from a real texture field, dragging moves the right
//  slab, and the seam is measured: horizontal offset, vertical grain lag, grey
//  difference along the seam, and an overall fit.
//
//  Rule: fit = 100 - min(60, seam*1.6) - min(35, (|dx|+|dy|)*2.5).
//  85 or more assemble now, 70-84 trim 1-2 mm and re-check, below 70 replace.
//
//  Files next to the exe:
//      _215_Laya_StoneBook_LCL_service.json / _run.log / _stats.csv
//      _215_Laya_StoneBook_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   capture the preset offset, auto-align, save, exit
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
  SLAB_W = 380;
  SLAB_H = 460;
  IMG_W = 760;
  IMG_H = 460;
  CURVE_H = 84;
  FW = 820;
  FH = 620;
  MM_PER_PX = 2.0;

type
  // FPC has no PRGBQuad; a 32 bit DIB is BGRA in memory.
  TBgraQuad = packed record
    rgbBlue, rgbGreen, rgbRed, rgbAlpha: Byte;
  end;
  PBgraQuad = ^TBgraQuad;

  TLayaStoneForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgSlab: TImage;
    lblCurveCap: TLabel;
    imgCurve: TImage;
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
    btnZero: TButton;
    btnNew: TButton;
    btnMirror: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnZeroClick(Sender: TObject);
    procedure btnNewSlabClick(Sender: TObject);
    procedure btnMirrorClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure StageMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure StageMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure StageMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FField: array[0..FW - 1, 0..FH - 1] of Byte;
    FRaw, FCurve: TBitmap;
    FSeed, FDx, FDy: Integer;
    FMirror: Boolean;
    FDragging: Boolean;
    FDragX, FDragY: Integer;
    FSeamCost: Double;          // grey difference 0..255
    FShiftPx: Integer;          // vertical grain lag in pixels
    FFit: Integer;              // fit 0..100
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
    procedure GenField(const Seed: Integer);
    function SampleField(const X, Y: Integer): Byte;
    function LeftAt(const X, Y: Integer): Byte;
    function RightAt(const X, Y: Integer): Byte;
    function CostAt(const Dx, Dy: Integer): Double;
    procedure Measure;
    procedure Render;
    procedure RenderCurve;
    procedure DrawLoupe(DC: TCanvas);
    procedure UpdateKpi;
    procedure AutoAlign;
    function LocalKey: string;
    function VerdictText: string;
    function SgnMm(const Px: Integer): string;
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
  LayaStoneForm: TLayaStoneForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020D0);

{ --------------------------------------------------------------- texture --- }

function HashI(X, Y, Seed: Integer): Double;
var
  h: Integer;
begin
  h := X * 374761393 + Y * 668265263 + Seed * 1442695041;
  h := (h xor (h shr 13)) * 1274126177;
  h := h xor (h shr 16);
  Result := (h and $7FFFFFFF) / $7FFFFFFF;
end;

function ValueNoise(const X, Y: Double; const Seed: Integer): Double;
var
  xi, yi: Integer;
  fx, fy, u, v, a, b, c, d: Double;
begin
  xi := Floor(X);
  yi := Floor(Y);
  fx := X - xi;
  fy := Y - yi;
  u := fx * fx * (3 - 2 * fx);
  v := fy * fy * (3 - 2 * fy);
  a := HashI(xi, yi, Seed);
  b := HashI(xi + 1, yi, Seed);
  c := HashI(xi, yi + 1, Seed);
  d := HashI(xi + 1, yi + 1, Seed);
  Result := (a + (b - a) * u) + ((c + (d - c) * u) - (a + (b - a) * u)) * v;
end;

function Fbm(const X, Y: Double; const Seed: Integer): Double;
var
  s, amp, f: Double;
  i: Integer;
begin
  s := 0;
  amp := 1;
  f := 1;
  for i := 0 to 3 do
    begin
      s := s + amp * ValueNoise(X * f, Y * f, Seed + i * 17);
      amp := amp * 0.5;
      f := f * 2.03;
    end;
  Result := s / 1.875;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaStoneForm.FormCreate(Sender: TObject);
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

  FSeed := 20261209;
  // Opening state: the right slab has been pushed 9 px (18 mm) and dropped
  // 6 px (12 mm) - the classic "looks close enough" offset.
  FDx := 9;
  FDy := -6;
  FMirror := True;
  FDragging := False;

  GenField(FSeed);
  Measure;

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
  RenderCurve;
  UpdateKpi;
  LogLine(Format('slab       : 两张 760 × 920 mm 岩板对开，镜像拼花；开局错位 水平 %.0f mm / 垂直 %.0f mm，吻合度 %d%%',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FFit]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaStoneForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaStoneForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRaw);
  FreeAndNil(FCurve);
  FreeAndNil(FLog);
end;

procedure TLayaStoneForm.LayoutStage;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 172;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaStoneForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ----------------------------------------------------------------- field --- }

procedure TLayaStoneForm.GenField(const Seed: Integer);
var
  x, y, k: Integer;
  v, d, yy, amp, w: Double;
  vein: array[0..4] of Double;
begin
  for x := 0 to FW - 1 do
    for y := 0 to FH - 1 do
      begin
        // Base: broad clouding plus fine grain.
        v := 238 + (Fbm(x / 46, y / 46, Seed) - 0.5) * 34;
        v := v + (Fbm(x / 9, y / 9, Seed + 91) - 0.5) * 13;
        // Cloudy dark patches, the "fog" of a real slab.
        v := v - Max(0, Fbm(x / 130, y / 130, Seed + 11) - 0.54) * 150;
        // Five main veins, each with its own swing and width.
        for k := 0 to 4 do
          begin
            case k of
              0:
                begin
                  yy := 60 + 40 * Sin(x * 0.0031 + 0.4);
                  amp := 86;
                  w := 9.0;
                end;
              1:
                begin
                  yy := 170 + 52 * Sin(x * 0.0024 + 2.2);
                  amp := 104;
                  w := 13.0;
                end;
              2:
                begin
                  yy := 300 + 66 * Sin(x * 0.0027 + 3.7) + 24 * Sin(x * 0.0091 + 0.9);
                  amp := 96;
                  w := 11.0;
                end;
              3:
                begin
                  yy := 420 + 44 * Sin(x * 0.0038 + 5.1);
                  amp := 78;
                  w := 7.5;
                end;
            else
              begin
                yy := 520 + 36 * Sin(x * 0.0044 + 1.8) + 20 * Sin(x * 0.0121 + 3.3);
                amp := 92;
                w := 10.0;
              end;
            end;
            yy := yy + (Fbm(x / 65, y / 65, Seed + 7 + k * 13) - 0.5) * 54;
            d := Abs(y - yy);
            vein[k] := Exp(-Sqr(d / w)) * amp;
          end;
        v := v - vein[0] - vein[1] - vein[2] - vein[3] - vein[4];
        // Branch veins: thin and broken.
        v := v - Max(0, Fbm(x / 26, y / 26, Seed + 55) - 0.60) * 120;
        FField[x, y] := Round(Max(96, Min(250, v)));
      end;
end;

function TLayaStoneForm.SampleField(const X, Y: Integer): Byte;
var
  cx, cy: Integer;
begin
  cx := Max(0, Min(FW - 1, X));
  cy := Max(0, Min(FH - 1, Y));
  Result := FField[cx, cy];
end;

function TLayaStoneForm.LeftAt(const X, Y: Integer): Byte;
begin
  Result := SampleField(X, Y);
end;

function TLayaStoneForm.RightAt(const X, Y: Integer): Byte;
var
  fx: Integer;
begin
  // Screen x inside the right half: mirrored book match reads the field back to
  // front, a running match reads it straight on.
  if FMirror then
    fx := 2 * SLAB_W - 1 - X + FDx
  else
    fx := SLAB_W + X + FDx;
  Result := SampleField(fx, Y + FDy);
end;

function TLayaStoneForm.CostAt(const Dx, Dy: Integer): Double;
var
  x, y, k, fx: Integer;
  s: Double;
  n: Integer;
begin
  s := 0;
  n := 0;
  for y := 6 to SLAB_H - 7 do
    for k := 0 to 7 do
      begin
        if FMirror then fx := 2 * SLAB_W - 1 - (SLAB_W + k) + Dx
        else fx := SLAB_W + (SLAB_W + k) + Dx;
        s := s + Abs(SampleField(SLAB_W - 1 - k, y) - SampleField(fx, y + Dy));
        Inc(n);
      end;
  Result := s / Max(1, n);
end;

procedure TLayaStoneForm.Measure;
var
  dx, dy, bestS, s: Integer;
  c, best: Double;
begin
  // Seam difference at the current placement.
  FSeamCost := CostAt(FDx, FDy);

  // Vertical lag: within +-10 px, find the shift that makes the seam meet, which
  // is how far the grain is behind.
  bestS := 0;
  best := 1E9;
  for s := -10 to 10 do
    begin
      c := CostAt(FDx, FDy + s);
      if c < best then
        begin
          best := c;
          bestS := s;
        end;
    end;
  FShiftPx := -bestS;

  // Fit counts both the grey difference and the placement error, so a texture
  // that happens to meet cannot hide a slab that is out of position.
  dx := FDx;
  dy := FDy;
  FFit := Round(100 - Min(60, FSeamCost * 1.6) - Min(35, (Abs(dx) + Abs(dy)) * 2.5));
  FFit := Max(0, Min(100, FFit));
end;

{ ----------------------------------------------------------------- paint --- }

procedure TLayaStoneForm.Render;
var
  px, py, v, fx: Integer;
  line: PBgraQuad;
  bmp: TBitmap;
  c: TCanvas;
begin
  if FRaw = nil then
    begin
      FRaw := TBitmap.Create;
      FRaw.Width := IMG_W;
      FRaw.Height := IMG_H;
      FRaw.PixelFormat := pf32bit;
    end;
  bmp := FRaw;

  for py := 0 to IMG_H - 1 do
    begin
      line := PBgraQuad(bmp.ScanLine[py]);
      for px := 0 to IMG_W - 1 do
        begin
          if px < SLAB_W then
            v := LeftAt(px, py)
          else
            begin
              if FMirror then fx := 2 * SLAB_W - 1 - px + FDx
              else fx := px + FDx;
              v := SampleField(fx, py + FDy);
            end;
          line[px].rgbRed := v;
          line[px].rgbGreen := Max(0, v - 1);
          line[px].rgbBlue := Max(0, v - 8);
        end;
    end;

  c := bmp.Canvas;
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 8;
  c.Font.Style := [];
  c.Brush.Style := bsClear;

  // The seam itself.
  c.Pen.Color := clWhite;
  c.Pen.Width := 1;
  c.Pen.Style := psDash;
  c.MoveTo(SLAB_W, 0);
  c.LineTo(SLAB_W, IMG_H);
  c.Pen.Style := psSolid;

  // Border, so the two halves read as two separate boards.
  c.Pen.Color := TColor($00909090);
  c.Rectangle(0, 0, IMG_W, IMG_H);

  c.Font.Color := TColor($00505050);
  c.TextOut(10, 8, '左板（固定）');
  c.TextOut(SLAB_W + 10, 8, '右板（可拖）' + IfThen(FMirror, ' · 镜像对花', ' · 顺花'));

  DrawLoupe(c);

  imgSlab.Picture.Assign(bmp);
end;

procedure TLayaStoneForm.DrawLoupe(DC: TCanvas);
// 6x loupe on the darkest point of the seam: a vein crosses there, so any offset
// is immediately visible. The 20x20 source block is read into a buffer first,
// because painting the frame and then reading would pick the frame up.
var
  cx, cy, i, j, sx, sy, v, bestV, yy2: Integer;
  r, cell, n: Integer;
  buf: array[0..19, 0..19] of Byte;
  line: PBgraQuad;
  bmp: TBitmap;
begin
  bmp := FRaw;
  cx := SLAB_W;
  cy := SLAB_H div 2;
  bestV := 999;
  for yy2 := 24 to SLAB_H - 25 do
    if SampleField(SLAB_W, yy2) < bestV then
      begin
        bestV := SampleField(SLAB_W, yy2);
        cy := yy2;
      end;
  cell := 5;
  n := 20;
  r := n * cell div 2;

  for j := 0 to n - 1 do
    for i := 0 to n - 1 do
      begin
        sx := cx - n div 2 + i;
        sy := cy - n div 2 + j;
        if (sx < 0) or (sx >= IMG_W) or (sy < 0) or (sy >= IMG_H) then
          buf[i, j] := 240
        else
          begin
            line := PBgraQuad(bmp.ScanLine[sy]);
            buf[i, j] := line[sx].rgbRed;
          end;
      end;

  DC.Brush.Style := bsSolid;
  DC.Pen.Color := TColor($00404040);
  DC.Pen.Width := 2;
  DC.Brush.Color := clWhite;
  DC.Rectangle(cx - r - 4, cy - r - 4, cx + r + 4, cy + r + 4);

  for j := 0 to n - 1 do
    for i := 0 to n - 1 do
      begin
        v := buf[i, j];
        DC.Brush.Color := RGBToColor(v, Max(0, v - 1), Max(0, v - 8));
        DC.FillRect(Rect(cx - r + i * cell, cy - r + j * cell,
          cx - r + (i + 1) * cell, cy - r + (j + 1) * cell));
      end;

  DC.Pen.Color := TColor($0060A0FF);
  DC.Pen.Width := 1;
  DC.MoveTo(cx, cy - r);
  DC.LineTo(cx, cy + r);

  DC.Brush.Style := bsClear;
  DC.Font.Size := 8;
  DC.Font.Color := TColor($00404040);
  DC.TextOut(cx + r + 8, cy - 10, '6× 中缝');
end;

procedure TLayaStoneForm.RenderCurve;
var
  x, y, i, n, ly, d, base, fx: Integer;
  bmp: TBitmap;
  c: TCanvas;
  amp: Double;
begin
  if FCurve = nil then
    begin
      FCurve := TBitmap.Create;
      FCurve.Width := IMG_W;
      FCurve.Height := CURVE_H;
      FCurve.PixelFormat := pf32bit;
    end;
  bmp := FCurve;
  bmp.Canvas.Brush.Color := TColor($00FAFBFC);
  bmp.Canvas.FillRect(Rect(0, 0, IMG_W, CURVE_H));

  c := bmp.Canvas;
  c.Pen.Color := TColor($00E0E2E6);
  c.Pen.Width := 1;
  for i := 0 to 3 do
    begin
      y := 6 + i * (CURVE_H - 12) div 3;
      c.MoveTo(0, y);
      c.LineTo(IMG_W, y);
    end;

  // One sample per row of the seam: left seam pixel against right seam pixel.
  base := CURVE_H - 10;
  c.Pen.Width := 2;
  c.Pen.Color := TColor($00C08040);
  n := IMG_W;
  for x := 0 to n - 1 do
    begin
      ly := x * SLAB_H div n;
      if ly >= SLAB_H then ly := SLAB_H - 1;
      if FMirror then fx := 2 * SLAB_W - 1 - SLAB_W + FDx
      else fx := SLAB_W + SLAB_W + FDx;
      d := Abs(LeftAt(SLAB_W - 1, ly) - SampleField(fx, ly + FDy));
      amp := Min(1.0, d / 60);
      y := base - Round(amp * (CURVE_H - 20));
      if x = 0 then c.MoveTo(x, y) else c.LineTo(x, y);
    end;

  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 8;
  c.Brush.Style := bsClear;
  c.Font.Color := TColor($00909090);
  c.TextOut(IMG_W - 120, 4, Format('平均 %.1f', [FSeamCost]));

  imgCurve.Picture.Assign(bmp);
end;

{ -------------------------------------------------------------- interact --- }

procedure TLayaStoneForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if X < SLAB_W then Exit;   // the left slab is fixed
  FDragging := True;
  FDragX := X;
  FDragY := Y;
end;

procedure TLayaStoneForm.StageMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  if not FDragging then Exit;
  FDx := FDx + (X - FDragX);
  FDy := FDy + (Y - FDragY);
  FDx := Max(-60, Min(60, FDx));
  FDy := Max(-60, Min(60, FDy));
  FDragX := X;
  FDragY := Y;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
end;

procedure TLayaStoneForm.StageMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  LogLine(Format('drag       : 水平 %.0f mm / 垂直 %.0f mm，吻合度 %d%%，%s',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FFit, VerdictText]));
end;

procedure TLayaStoneForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
var
  step: Integer;
begin
  step := 1;
  if ssShift in Shift then step := 5;
  case Key of
    VK_LEFT:  FDx := FDx - step;
    VK_RIGHT: FDx := FDx + step;
    VK_UP:    FDy := FDy - step;
    VK_DOWN:  FDy := FDy + step;
    VK_SPACE:
      begin
        FDx := 0;
        FDy := 0;
      end;
  else
    Exit;
  end;
  Key := 0;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('nudge      : 水平 %.0f mm / 垂直 %.0f mm，吻合度 %d%%，%s',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FFit, VerdictText]));
end;

procedure TLayaStoneForm.AutoAlign;
var
  dx, dy, bx, by: Integer;
  c, best, beforeCost: Double;
begin
  beforeCost := FSeamCost;
  best := 1E9;
  bx := FDx;
  by := FDy;
  for dx := -16 to 16 do
    for dy := -16 to 16 do
      begin
        c := CostAt(dx, dy);
        if c < best then
          begin
            best := c;
            bx := dx;
            by := dy;
          end;
      end;
  FDx := bx;
  FDy := by;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('autofit    : 找到最贴合位置 水平 %.0f mm / 垂直 %.0f mm（缝差 %.1f → %.1f），吻合度 %d%%',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, beforeCost, best, FFit]));
end;

procedure TLayaStoneForm.btnAutoClick(Sender: TObject);
begin
  AutoAlign;
end;

procedure TLayaStoneForm.btnZeroClick(Sender: TObject);
begin
  FDx := 0;
  FDy := 0;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('zero       : 两张板按排版零位对齐，吻合度 %d%%，%s',
    [FFit, VerdictText]));
end;

procedure TLayaStoneForm.btnNewSlabClick(Sender: TObject);
begin
  Inc(FSeed, 7919);
  GenField(FSeed);
  FDx := Random(17) - 8;
  FDy := Random(13) - 6;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('new slab   : 换一块板（seed %d），开局错位 %.0f / %.0f mm，吻合度 %d%%',
    [FSeed, FDx * MM_PER_PX, FDy * MM_PER_PX, FFit]));
end;

procedure TLayaStoneForm.btnMirrorClick(Sender: TObject);
begin
  FMirror := not FMirror;
  btnMirror.Caption := IfThen(FMirror, '切顺花', '切镜像');
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('mode       : 切到%s，吻合度 %d%%，%s',
    [IfThen(FMirror, '镜像对花', '顺花'), FFit, VerdictText]));
end;

{ ------------------------------------------------------------------ kpi --- }

function TLayaStoneForm.LocalKey: string;
begin
  if FFit >= 85 then Result := 'assemble'
  else if FFit >= 70 then Result := 'trim'
  else Result := 'replace';
end;

function TLayaStoneForm.VerdictText: string;
begin
  if FFit >= 85 then
    Result := '直接拼（缝上差 ' + IntToStr(Abs(FDx) * Round(MM_PER_PX)) + ' mm 以内）'
  else if FFit >= 70 then
    Result := '修边 1–2 mm 再复对'
  else
    Result := '别拼了：换板或改排版';
end;

function TLayaStoneForm.SgnMm(const Px: Integer): string;
var
  v: Double;
begin
  v := Px * MM_PER_PX;
  if v >= 0 then Result := '+' + Format('%.0f', [v])
  else Result := Format('%.0f', [v]);
end;

procedure TLayaStoneForm.UpdateKpi;
begin
  lblV1.Caption := '水平 ' + SgnMm(FDx) + ' mm / 垂直 ' + SgnMm(FDy) + ' mm';
  lblV2.Caption := Format('%d px（%d mm）', [FShiftPx, Round(FShiftPx * MM_PER_PX)]);
  lblV3.Caption := Format('%.1f / 255', [FSeamCost]);
  lblV4.Caption := IntToStr(FFit) + '%';
  if FFit >= 85 then lblV4.Font.Color := CL_GOOD
  else if FFit >= 70 then lblV4.Font.Color := CL_ACC
  else lblV4.Font.Color := CL_BAD;
  lblV5.Caption := VerdictText;
  lblV5.Font.Color := lblV4.Font.Color;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaStoneForm.AttachService;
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

procedure TLayaStoneForm.AttachWork;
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

procedure TLayaStoneForm.AttachDone;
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

procedure TLayaStoneForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaStoneForm.btnAdviceClick(Sender: TObject);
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
    'Two 760 by 920 mm porcelain slabs book matched, grain must meet at the seam. ' +
    'The right slab sits at 水平 %.0f mm, dy %.0f mm. Seam grey difference is %.1f of 255, ' +
    'vertical grain lag %d px, overall fit %d percent. Fit 85 or more means assemble now, ' +
    '70 to 84 means trim the edge, below 70 means replace the slab. ' +
    'Question: assemble, trim or replace? assemble, trim or replace.',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FSeamCost, FShiftPx, FFit]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide whether these two slabs can be joined as they are.');
  LayaChoiceOption(FQuestions.O['disposition'], 'assemble', 'Join them now');
  LayaChoiceOption(FQuestions.O['disposition'], 'trim', 'Trim the edge and re-check');
  LayaChoiceOption(FQuestions.O['disposition'], 'replace',
    'Reject the pair and pick another slab');

  LogLine(Format('advice     : local=%s (fit %d%%)', [LocalKey, FFit]));
  lblAdvice.Caption := '（laya 正在看缝上的毫米数…）';
  TLayaBusy.Show(Self, '正在判能不能拼…', '模型看错位与吻合度');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaStoneForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaStoneForm.AdviceDone;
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
      '一致 → 按这个走，缝上留 0.5 mm 余量。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以缝上实测为准。' + LineEnding +
      '客户验收看的是缝，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaStoneForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('dx_mm|%.0f', [FDx * MM_PER_PX]));
    sl.Add(Format('dy_mm|%.0f', [FDy * MM_PER_PX]));
    sl.Add(Format('shift_px|%d', [FShiftPx]));
    sl.Add(Format('seam_cost|%.2f', [FSeamCost]));
    sl.Add(Format('fit_pct|%d', [FFit]));
    sl.Add('mode|' + IfThen(FMirror, 'book', 'running'));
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

procedure TLayaStoneForm.SaveScreenshot;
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

procedure TLayaStoneForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaStoneForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      Measure;
      Render;
      RenderCurve;
      UpdateKpi;
      LogLine(Format('selftest   : 开局吻合度 %d%%（%s）', [FFit, VerdictText]));
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      FCaptured := True;
      AutoAlign;
      LogLine(Format('selftest   : 自动对花后吻合度 %d%%（%s）', [FFit, VerdictText]));
      Update;
      Application.ProcessMessages;
      SaveStatsCsv;
      Close;
    end;
end;

end.
