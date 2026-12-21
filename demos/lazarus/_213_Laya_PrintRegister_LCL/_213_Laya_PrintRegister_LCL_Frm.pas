unit _213_Laya_PrintRegister_LCL_Frm;
// ============================================================================
//  _213_Laya_PrintRegister_LCL - 印刷套色 · 四块版差多少（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_213_Laya_PrintRegister (VCL). Four plate
//  buttons, four value labels and the sheet itself are declared in the .lfm;
//  the halftone rendering is unchanged in spirit: the same four coverage masks
//  are screened with four different dot cells and angles, then overprinted.
//
//  Why this demo exists: on a press, one plate 0.1 mm out of register blurs the
//  edge of every glyph and muddies the colour, yet on the shop floor there is no
//  scale between "close enough" and "out of tolerance". Here the four plates are
//  real halftone screens: nudge an offset and the dots step out of the black
//  plate's cells, visible under the 6x loupe. Arrow keys move 0.02 mm, Shift
//  plus arrow moves 0.10 mm, space zeroes the selected plate.
//
//  Rule: register error is each plate's offset against K; 0.10 mm passes,
//  0.10-0.20 mm needs stricter sampling, above 0.20 mm the press is stopped.
//
//  Defect found in the VCL original, fixed here: RenderPaper and DrawLens
//  passed phase 0 to C2InkDotCS, so FOffX/FOffY only ever moved the numbers on
//  the right, never the dots. The offsets are now fed in as screen phases
//  (negated, because C2InkDotCS adds the phase to the sample point), which is
//  what the caption promises and what makes the arrow keys mean something.
//
//  Files next to the exe:
//      _213_Laya_PrintRegister_LCL_service.json / _run.log / _stats.csv
//      _213_Laya_PrintRegister_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   render the default offsets, save, screenshot, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy, Laya.Visual, Laya.Canvas2D;

const
  PAPER_W = 700;
  PAPER_H = 378;
  PX_PER_MM = 7.0;        // a 100 mm x 54 mm sheet
  NPLATE = 4;

type
  TLayaPrintForm = class(TForm)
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
    btnPlate0: TButton;
    btnPlate1: TButton;
    btnPlate2: TButton;
    btnPlate3: TButton;
    lblPlate0: TLabel;
    lblPlate1: TLabel;
    lblPlate2: TLabel;
    lblPlate3: TLabel;
    lblPlateVal0: TLabel;
    lblPlateVal1: TLabel;
    lblPlateVal2: TLabel;
    lblPlateVal3: TLabel;
    btnAuto: TButton;
    btnDrift: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgPrint: TImage;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnDriftClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure PlateClick(Sender: TObject);
  private
    FBaseName: string;
    FPaper, FSheet, FMask: TBitmap;
    FCov: array[0..NPLATE - 1] of array of Byte;
    FOffX, FOffY: array[0..NPLATE - 1] of Double;
    FSel: Integer;
    FSin, FCos: array[0..NPLATE - 1] of Double;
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
    procedure BuildMasks;
    procedure RenderPaper;
    procedure DrawLens(DC: TCanvas; const R: TRect);
    procedure UpdateKpi;
    procedure SelectPlate(I: Integer);
    function MaxDev: Double;
    function VerdictText: string;
    function LocalKey: string;
    function Sgn(V: Double): string;
    function PlateName(I: Integer): string;
    function CovAt(I, X, Y: Integer): Byte;
    function PlateValueLabel(I: Integer): TLabel;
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
  LayaPrintForm: TLayaPrintForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00C07020);
  CL_BAD = TColor($002020D0);
  CL_GOOD = TColor($00407A3C);
  CELLS: array[0..NPLATE - 1] of Double = (5.4, 5.4, 5.8, 6.2);
  ANGLES: array[0..NPLATE - 1] of Double = (15, 75, 0, 45);

{ ------------------------------------------------------------------ form --- }

procedure TLayaPrintForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FSel := 2;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  // Opening state: yellow has drifted 0.13 mm, cyan and magenta a little,
  // black is the reference.
  FOffX[0] := 0.030;  FOffY[0] := 0.010;
  FOffX[1] := -0.020; FOffY[1] := 0.025;
  FOffX[2] := 0.130;  FOffY[2] := -0.030;
  FOffX[3] := 0.000;  FOffY[3] := 0.000;

  for i := 0 to NPLATE - 1 do
    begin
      FSin[i] := Sin(ANGLES[i] * Pi / 180);
      FCos[i] := Cos(ANGLES[i] * Pi / 180);
    end;

  BuildMasks;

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
  UpdateKpi;
  LogLine(Format('press      : 四色胶印，Y 版偏 %.2f mm，最大相对偏差 %.2f mm，%s',
    [Sqrt(Sqr(FOffX[2]) + Sqr(FOffY[2])), MaxDev, VerdictText]));

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPrintForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaPrintForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FSheet);
  FreeAndNil(FPaper);
  FreeAndNil(FMask);
  FreeAndNil(FLog);
end;

procedure TLayaPrintForm.LayoutStage;
begin
  if (imgPrint = nil) or (pnlStage = nil) then Exit;
  imgPrint.Left := 10;
  imgPrint.Top := 34;
  imgPrint.Width := pnlStage.ClientWidth - 20;
  imgPrint.Height := pnlStage.ClientHeight - 46;
  if imgPrint.Height < 380 then imgPrint.Height := 380;
  RenderPaper;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaPrintForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ------------------------------------------------------------------ masks --- }

procedure TLayaPrintForm.BuildMasks;
var
  i, x, y: Integer;
  row: PByte;
  v, total: Integer;
begin
  // The K mask is drawn with GDI - a headline plus a frame - and read back as
  // darkness, so the black plate has real type edges instead of a rectangle.
  FMask := TBitmap.Create;
  FMask.Width := PAPER_W;
  FMask.Height := PAPER_H;
  FMask.PixelFormat := pf24bit;
  FMask.Canvas.Brush.Color := clWhite;
  FMask.Canvas.FillRect(Rect(0, 0, PAPER_W, PAPER_H));
  FMask.Canvas.Font.Name := 'Microsoft YaHei UI';
  FMask.Canvas.Font.Size := 46;
  FMask.Canvas.Font.Style := [fsBold];
  FMask.Canvas.Font.Color := clBlack;
  FMask.Canvas.TextOut(40, 128, 'LAYA');
  FMask.Canvas.Font.Size := 22;
  FMask.Canvas.TextOut(44, 208, '四色套印 · 验收 0.10 mm');
  FMask.Canvas.Pen.Color := clBlack;
  FMask.Canvas.Pen.Width := 3;
  FMask.Canvas.Brush.Style := bsClear;
  FMask.Canvas.Rectangle(14, 14, PAPER_W - 14, PAPER_H - 14);
  FMask.Canvas.Brush.Style := bsSolid;
  FMask.Canvas.Pen.Width := 1;

  for i := 0 to NPLATE - 1 do
    SetLength(FCov[i], PAPER_W * PAPER_H);

  for y := 0 to PAPER_H - 1 do
    begin
      row := FMask.ScanLine[y];
      for x := 0 to PAPER_W - 1 do
        begin
          // K: ink coverage from the mask's darkness.
          v := 255 - row[x * 3];
          if v < 0 then v := 0;
          if v > 255 then v := 255;
          FCov[3][y * PAPER_W + x] := Byte(v);

          // C: a gradient bar top left.
          v := 0;
          if (y > 34) and (y < 112) and (x > 34) and (x < 344) then
            v := Round(255 * (0.12 + 0.62 * (x - 34) / 310));
          FCov[0][y * PAPER_W + x] := Byte(Max(0, Min(255, v)));

          // M: a disc in the middle.
          v := 0;
          total := Round(Sqrt(Sqr(x - 300.0) + Sqr(y - 250.0)));
          if total < 104 then v := Round(255 * 0.62 * Min(1.0, (104 - total) / 8.0));
          FCov[1][y * PAPER_W + x] := Byte(Max(0, Min(255, v)));

          // Y: a block on the right plus a bar along the bottom.
          v := 0;
          if (x > 380) and (x < 660) and (y > 40) and (y < 120) then v := 150;
          if (y > 300) and (y < 340) and (x > 34) and (x < 660) then v := 175;
          FCov[2][y * PAPER_W + x] := Byte(v);
        end;
    end;
end;

{ ----------------------------------------------------------------- paint --- }

function TLayaPrintForm.CovAt(I, X, Y: Integer): Byte;
begin
  if (X < 0) or (Y < 0) or (X >= PAPER_W) or (Y >= PAPER_H) then
    Result := 0
  else
    Result := FCov[I][Y * PAPER_W + X];
end;

procedure TLayaPrintForm.RenderPaper;
var
  x, y, i, idx: Integer;
  row: PByte;
  cov: array[0..NPLATE - 1] of Byte;
  inkOn: array[0..NPLATE - 1] of Boolean;
  phX, phY: array[0..NPLATE - 1] of Double;
  c, m, yy, k: Double;
  r, g, b: Integer;
begin
  if FPaper = nil then
    begin
      FPaper := TBitmap.Create;
      FPaper.PixelFormat := pf24bit;
      FPaper.Width := PAPER_W;
      FPaper.Height := PAPER_H;
    end;

  // Register offset, in pixels, converted to a screen phase. C2InkDotCS adds
  // the phase to the sample point, so the sign is flipped: a positive dx must
  // move the dots to the right.
  for i := 0 to NPLATE - 1 do
    begin
      phX[i] := -FOffX[i] * PX_PER_MM;
      phY[i] := -FOffY[i] * PX_PER_MM;
    end;

  for y := 0 to PAPER_H - 1 do
    begin
      row := FPaper.ScanLine[y];
      for x := 0 to PAPER_W - 1 do
        begin
          for i := 0 to NPLATE - 1 do
            begin
              cov[i] := CovAt(i, x, y);
              if cov[i] = 0 then
                inkOn[i] := False
              else
                inkOn[i] := C2InkDotCS(x, y, CELLS[i], FSin[i], FCos[i],
                  cov[i] / 255.0, phX[i], phY[i]);
            end;
          // Simple overprint: an ink dot subtracts from its channel.
          c := 0; m := 0; yy := 0; k := 0;
          if inkOn[0] then c := 0.92;
          if inkOn[1] then m := 0.90;
          if inkOn[2] then yy := 0.92;
          if inkOn[3] then k := 0.90;
          r := Round(255 * (1 - c) * (1 - k));
          g := Round(255 * (1 - m) * (1 - k));
          b := Round(255 * (1 - yy) * (1 - k));
          idx := x * 3;
          row[idx + 2] := Byte(Max(0, r));
          row[idx + 1] := Byte(Max(0, g));
          row[idx + 0] := Byte(Max(0, b));
        end;
    end;

  if imgPrint = nil then Exit;
  if (imgPrint.Width < 40) or (imgPrint.Height < 40) then Exit;

  // The sheet is composed on its own bitmap the size of the image control, so
  // the image never holds a picture that is a different size from the control.
  if FSheet = nil then FSheet := TBitmap.Create;
  FSheet.PixelFormat := pf24bit;
  if (FSheet.Width <> imgPrint.Width) or (FSheet.Height <> imgPrint.Height) then
    begin
      FSheet.Width := imgPrint.Width;
      FSheet.Height := imgPrint.Height;
    end;
  with FSheet.Canvas do
    begin
      Brush.Color := CL_BG;
      FillRect(Rect(0, 0, imgPrint.Width, imgPrint.Height));
      // Drop shadow, then the printed sheet on top of it.
      Brush.Color := TColor($00E0E0E0);
      FillRect(Rect(28, 18, 28 + PAPER_W + 6, 18 + PAPER_H + 6));
      Draw(24, 14, FPaper);
      Pen.Color := TColor($00C0C0C0);
      Brush.Style := bsClear;
      Rectangle(24, 14, 24 + PAPER_W + 1, 14 + PAPER_H + 1);
      Brush.Style := bsSolid;
      LVText(FSheet.Canvas, 24, 14 + PAPER_H + 8,
        Format('100 mm × 54 mm，%d%% 网点，四层叠印', [55]), CL_MUTE, 8);
    end;
  DrawLens(FSheet.Canvas,
    Rect(imgPrint.Width - 246, imgPrint.Height - 206, imgPrint.Width - 16, imgPrint.Height - 16));
  imgPrint.Picture.Assign(FSheet);
end;

procedure TLayaPrintForm.DrawLens(DC: TCanvas; const R: TRect);
// 6x loupe over the gradient-to-disc corner, where a dot out of place shows up
// immediately: cyan dots must sit inside the black plate's cells.
var
  sx, sy, dx, dy, i: Integer;
  z: Integer;
  cov: array[0..NPLATE - 1] of Byte;
  inkOn: array[0..NPLATE - 1] of Boolean;
  phX, phY: array[0..NPLATE - 1] of Double;
  c, m, yy, k: Double;
  col: TColor;
  row: PByte;
  bmp: TBitmap;
begin
  z := 6;
  for i := 0 to NPLATE - 1 do
    begin
      phX[i] := -FOffX[i] * PX_PER_MM;
      phY[i] := -FOffY[i] * PX_PER_MM;
    end;
  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.Width := (R.Right - R.Left - 8) div z;
    bmp.Height := (R.Bottom - R.Top - 26) div z;
    for dy := 0 to bmp.Height - 1 do
      begin
        row := bmp.ScanLine[dy];
        sy := 226 + dy;
        for dx := 0 to bmp.Width - 1 do
          begin
            sx := 186 + dx;
            for i := 0 to NPLATE - 1 do
              begin
                cov[i] := CovAt(i, sx, sy);
                inkOn[i] := (cov[i] > 0) and
                  C2InkDotCS(sx, sy, CELLS[i], FSin[i], FCos[i], cov[i] / 255.0,
                    phX[i], phY[i]);
              end;
            c := 0; m := 0; yy := 0; k := 0;
            if inkOn[0] then c := 0.92;
            if inkOn[1] then m := 0.90;
            if inkOn[2] then yy := 0.92;
            if inkOn[3] then k := 0.90;
            col := TColor(Round(255 * (1 - c) * (1 - k)) or
              (Round(255 * (1 - m) * (1 - k)) shl 8) or
              (Round(255 * (1 - yy) * (1 - k)) shl 16));
            row[dx * 3 + 0] := (ColorToRGB(col) shr 16) and $FF;
            row[dx * 3 + 1] := (ColorToRGB(col) shr 8) and $FF;
            row[dx * 3 + 2] := ColorToRGB(col) and $FF;
          end;
      end;

    DC.Brush.Color := clWhite;
    DC.Pen.Color := TColor($00A0A0A0);
    DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
    DC.StretchDraw(Rect(R.Left + 4, R.Top + 22, R.Right - 4, R.Bottom - 4), bmp);
    LVText(DC, R.Left + 8, R.Top + 4, '放大 6×：青/品红/黄的点子是否落在黑版格子里', CL_MUTE, 8);
  finally
    bmp.Free;
  end;
end;

{ ------------------------------------------------------------------- kpi --- }

function TLayaPrintForm.PlateValueLabel(I: Integer): TLabel;
begin
  case I of
    0: Result := lblPlateVal0;
    1: Result := lblPlateVal1;
    2: Result := lblPlateVal2;
  else
    Result := lblPlateVal3;
  end;
end;

function TLayaPrintForm.Sgn(V: Double): string;
var
  s: string;
begin
  if V < 0 then s := '-' else s := '+';
  Result := s + Format('%.2f', [Abs(V)]);
end;

function TLayaPrintForm.PlateName(I: Integer): string;
begin
  case I of
    0: Result := 'C';
    1: Result := 'M';
    2: Result := 'Y';
  else
    Result := 'K';
  end;
end;

function TLayaPrintForm.MaxDev: Double;
var
  i: Integer;
  d: Double;
begin
  Result := 0;
  for i := 0 to NPLATE - 1 do
    begin
      if i = 3 then Continue;   // K is the reference plate
      d := Sqrt(Sqr(FOffX[i] - FOffX[3]) + Sqr(FOffY[i] - FOffY[3]));
      if d > Result then Result := d;
    end;
end;

function TLayaPrintForm.VerdictText: string;
var
  d: Double;
begin
  d := MaxDev;
  if d <= 0.10 then Result := Format('合格（%.2f mm，余 %.2f）', [d, 0.10 - d])
  else if d <= 0.20 then Result := Format('加严抽检（%.2f mm）', [d])
  else Result := Format('停机对版（%.2f mm）', [d]);
end;

function TLayaPrintForm.LocalKey: string;
var
  d: Double;
begin
  d := MaxDev;
  if d <= 0.10 then Result := 'release'
  else if d <= 0.20 then Result := 'recheck'
  else Result := 'reregister';
end;

procedure TLayaPrintForm.UpdateKpi;
var
  i: Integer;
  lb: TLabel;
begin
  lblKpi1.Caption := Format('%.2f mm', [MaxDev]);
  lblKpi3.Caption := VerdictText;
  if MaxDev > 0.10 then
    begin
      lblKpi1.Font.Color := CL_BAD;
      lblKpi3.Font.Color := CL_BAD;
    end
  else
    begin
      lblKpi1.Font.Color := CL_GOOD;
      lblKpi3.Font.Color := CL_GOOD;
    end;
  for i := 0 to NPLATE - 1 do
    begin
      lb := PlateValueLabel(i);
      lb.Caption := '水平 ' + Sgn(FOffX[i]) + '  垂直 ' + Sgn(FOffY[i]) + ' mm';
      if i = FSel then
        begin
          lb.Font.Style := [fsBold];
          lb.Font.Color := CL_ACC;
        end
      else
        begin
          lb.Font.Style := [];
          lb.Font.Color := CL_MUTE;
        end;
    end;
end;

procedure TLayaPrintForm.SelectPlate(I: Integer);
begin
  if (I < 0) or (I > NPLATE - 1) then Exit;
  FSel := I;
  UpdateKpi;
  LogLine('select     : ' + PlateName(I) + ' 版');
end;

procedure TLayaPrintForm.PlateClick(Sender: TObject);
begin
  SelectPlate(TButton(Sender).Tag);
end;

procedure TLayaPrintForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
var
  step: Double;
begin
  step := 0.02;
  if ssShift in Shift then step := 0.10;
  case Key of
    VK_LEFT:  FOffX[FSel] := FOffX[FSel] - step;
    VK_RIGHT: FOffX[FSel] := FOffX[FSel] + step;
    VK_UP:    FOffY[FSel] := FOffY[FSel] - step;
    VK_DOWN:  FOffY[FSel] := FOffY[FSel] + step;
    VK_SPACE:
      begin
        FOffX[FSel] := 0;
        FOffY[FSel] := 0;
      end;
  else
    Exit;
  end;
  Key := 0;
  RenderPaper;
  UpdateKpi;
  LogLine('nudge      : ' + PlateName(FSel) + ' 版 水平 ' + Sgn(FOffX[FSel]) +
    ' 垂直 ' + Sgn(FOffY[FSel]) + ' mm，最大 ' + Format('%.2f', [MaxDev]) +
    ' mm，' + VerdictText);
end;

procedure TLayaPrintForm.btnAutoClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to NPLATE - 1 do
    begin
      FOffX[i] := 0;
      FOffY[i] := 0;
    end;
  RenderPaper;
  UpdateKpi;
  LogLine('auto       : 四块版归零，最大 0.00 mm，' + VerdictText);
end;

procedure TLayaPrintForm.btnDriftClick(Sender: TObject);
begin
  RandSeed := GetTickCount;
  FOffX[2] := (Random - 0.35) * 0.5;
  FOffY[2] := (Random - 0.5) * 0.4;
  FOffX[0] := (Random - 0.5) * 0.2;
  FOffY[0] := (Random - 0.5) * 0.2;
  RenderPaper;
  UpdateKpi;
  LogLine('drift      : 模拟版漂，Y 水平 ' + Sgn(FOffX[2]) + ' 垂直 ' + Sgn(FOffY[2]) +
    '，最大 ' + Format('%.2f', [MaxDev]) + ' mm，' + VerdictText);
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaPrintForm.AttachService;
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

procedure TLayaPrintForm.AttachWork;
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

procedure TLayaPrintForm.AttachDone;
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

procedure TLayaPrintForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaPrintForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按套印误差：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Sheet fed offset press, four colour job, 100 by 54 mm label. ' +
    'Register measured against the black plate: cyan 水平 %.2f 垂直 %.2f mm, ' +
    'magenta 水平 %.2f 垂直 %.2f mm, yellow 水平 %.2f 垂直 %.2f mm. ' +
    'The worst deviation is %.2f mm while the acceptance line is 0.10 mm. ' +
    'Question: release the run, re-register the plates, or keep printing and inspect more sheets? ' +
    'release, reregister or recheck.',
    [Abs(FOffX[0]), Abs(FOffY[0]), Abs(FOffX[1]), Abs(FOffY[1]),
     Abs(FOffX[2]), Abs(FOffY[2]), MaxDev]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide what to do with this print run given the register error.');
  LayaChoiceOption(FQuestions.O['disposition'], 'release', 'Release the run');
  LayaChoiceOption(FQuestions.O['disposition'], 'reregister', 'Stop and re-register the plates');
  LayaChoiceOption(FQuestions.O['disposition'], 'recheck', 'Keep running and inspect more sheets');

  LogLine(Format('advice     : local=%s (max %.2f mm)', [LocalKey, MaxDev]));
  lblAdvice.Caption := '（laya 正在看四块版的偏差…）';
  TLayaBusy.Show(Self, '正在判这批活…', '模型看套印误差与验收线');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaPrintForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaPrintForm.AdviceDone;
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
      lblAdvice.Caption := '模型没给出结论。本机按套印误差：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '一致 → 按这个处置走，首件留样，签字。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以套印误差为准。' + LineEnding +
      '客户收货看的是放大镜里的网点，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaPrintForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for i := 0 to NPLATE - 1 do
      begin
        sl.Add(Format('plate_%s_dx_mm|%.3f', [PlateName(i), FOffX[i]]));
        sl.Add(Format('plate_%s_dy_mm|%.3f', [PlateName(i), FOffY[i]]));
      end;
    sl.Add(Format('max_dev_mm|%.3f', [MaxDev]));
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

procedure TLayaPrintForm.SaveScreenshot;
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

procedure TLayaPrintForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPrintForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      RenderPaper;
      UpdateKpi;
      Update;
      Application.ProcessMessages;
      LogLine(Format('selftest   : 最大套印偏差 %.2f mm，%s', [MaxDev, VerdictText]));
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

end.
