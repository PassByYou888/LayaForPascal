unit _222_Laya_RotorBalance_LCL_Frm;
// ============================================================================
//  _222_Laya_RotorBalance_LCL - 转子动平衡 · 在极坐标盘上手工配重（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_222_Laya_RotorBalance (VCL). Same single-plane
//  vector model: 12 kg rotor, R 120 mm, 3000 rpm, 700 g.mm initial unbalance at
//  35 degrees, same ISO 1940 limit rings and the same log-scale eccentricity
//  ruler.
//
//  Why this demo exists: a fan, motor or grinding wheel vibrates badly after a
//  bearing change. The old hand adds trial weights and feels the bearing housing,
//  "a bit more here, a bit more angle", and usually has to strip it down three or
//  four times. Here the correction plane is a polar disc: click the disc to drop
//  a weight, drag it to change angle and pull it out to add mass. The residual
//  unbalance vector shortens immediately and eccentricity, vibration severity and
//  the ISO 1940 grade follow along, so the trial weight angle and mass are clear
//  before anything is bolted on.
//
//  Files next to the exe:
//      _222_Laya_RotorBalance_LCL_service.json / _run.log / _stats.csv
//      _222_Laya_RotorBalance_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   auto-balance, render, capture, save, exit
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
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 540;
  CX = 228; CY = 222; RAD = 150;              // disc centre and radius, pixels
  GSCALE = RAD / 1200.0;                      // px per g.mm (rim = 10 g x 120 mm)
  MAXW = 3;                                   // at most three weights
  WMAXG = 10.0;                               // max mass per weight, g
  MR = 12.0;                                  // rotor mass, kg
  RC = 120.0;                                 // correction radius, mm
  RPM = 3000.0;                               // service speed
  U0MAG = 700.0;                              // initial unbalance, g.mm
  U0ANG = 35.0;                               // initial unbalance phase

type
  TWeight = record
    M: Double;      // g
    A: Double;      // degrees, 0 = straight up, clockwise
  end;

  TLayaRotorForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgDisk: TImage;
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
    btnTrial: TButton;
    btnAuto: TButton;
    btnClear: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnTrialClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnClearClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure DiskMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DiskMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure DiskMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FW: array[0..MAXW - 1] of TWeight;
    FWN, FDrag: Integer;
    FU0X, FU0Y: Double;              // initial unbalance vector, g.mm
    FRX, FRY, FMAG: Double;          // residual unbalance vector
    FECC, FVIB, FPHASE, FWMASS: Double;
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
    procedure LayoutAll;
    procedure ResetRotor;
    function AddWeight(const M, A: Double): Boolean;
    procedure Compute;
    procedure AutoBalance;
    procedure Render;
    procedure UpdateKpi;
    function GradeText: string;
    function LocalKey: string;
    function VerdictText: string;
    function WX(const i: Integer): Integer;
    function WY(const i: Integer): Integer;
    function HitWeight(const X, Y: Integer): Integer;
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
  LayaRotorForm: TLayaRotorForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E4E6EA);
  CL_WGT = TColor($00C08040);          // weight block
  CL_RES0 = TColor($00B0B4BA);         // initial vector

procedure FramePx3(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ---------------------------------------------------------- vector maths --- }

function TLayaRotorForm.WX(const i: Integer): Integer;
begin
  Result := CX + Round(FW[i].M / WMAXG * RAD * Sin(DegToRad(FW[i].A)));
end;

function TLayaRotorForm.WY(const i: Integer): Integer;
begin
  Result := CY - Round(FW[i].M / WMAXG * RAD * Cos(DegToRad(FW[i].A)));
end;

procedure TLayaRotorForm.ResetRotor;
begin
  FWN := 0;
  FDrag := -1;
  FU0X := U0MAG * Sin(DegToRad(U0ANG));
  FU0Y := U0MAG * Cos(DegToRad(U0ANG));
  Compute;
end;

function TLayaRotorForm.AddWeight(const M, A: Double): Boolean;
begin
  Result := False;
  if FWN >= MAXW then Exit;
  FW[FWN].M := M;
  FW[FWN].A := A;
  Inc(FWN);
  Result := True;
end;

procedure TLayaRotorForm.Compute;
var
  i: Integer;
  ux, uy: Double;
begin
  ux := FU0X;
  uy := FU0Y;
  FWMASS := 0;
  for i := 0 to FWN - 1 do
    begin
      ux := ux + FW[i].M * RC * Sin(DegToRad(FW[i].A));
      uy := uy + FW[i].M * RC * Cos(DegToRad(FW[i].A));
      FWMASS := FWMASS + FW[i].M;
    end;
  FRX := ux;
  FRY := uy;
  FMAG := Sqrt(ux * ux + uy * uy);
  FECC := FMAG / MR;                               // micrometres (g.mm / kg = um)
  FVIB := 2 * Pi * (RPM / 60) * FECC / 1000;       // mm/s
  if FMAG > 1E-9 then FPHASE := RadToDeg(ArcTan2(ux, uy)) else FPHASE := 0;
  if FPHASE < 0 then FPHASE := FPHASE + 360;
end;

procedure TLayaRotorForm.AutoBalance;
var
  ux, uy, m, a, m1: Double;
  i: Integer;
begin
  for i := 0 to MAXW - 1 do FW[i].M := 0;
  FWN := 0;
  ux := -FU0X;
  uy := -FU0Y;
  m := Sqrt(ux * ux + uy * uy) / RC;               // mass a single block needs, g
  a := RadToDeg(ArcTan2(ux, uy));
  if a < 0 then a := a + 360;
  if m <= WMAXG then
    begin
      m := Round(m * 10) / 10;
      AddWeight(m, Round(a));
      FWN := 1;
      LogLine(Format('auto       : 单块 %.1f g @ %.0f°（抵消 %.0f g·mm 的原始不平衡）', [m, a, FMAG]));
    end
  else
    begin
      // One block is too heavy: split it into two half-value blocks 180 apart.
      m1 := Round(m / 2 * 10) / 10;
      if m1 > WMAXG then m1 := WMAXG;
      AddWeight(m1, Round(a));
      AddWeight(m1, Round(a) + 180);
      LogLine(Format('auto       : 一块放不下，拆两块 %.1f g @ %.0f° / 反向', [m1, a]));
    end;
  Compute;
end;

function TLayaRotorForm.GradeText: string;
begin
  if FECC <= 8.0 then Result := 'G2.5 以内'
  else if FECC <= 20.0 then Result := 'G6.3 以内'
  else if FECC <= 50.9 then Result := '只到 G16'
  else Result := '超差（G16 都过不了）';
end;

function TLayaRotorForm.LocalKey: string;
begin
  if FECC <= 8.0 then Result := 'keep'
  else if FECC <= 20.0 then Result := 'trim'
  else Result := 'add';
end;

function TLayaRotorForm.VerdictText: string;
begin
  if FECC <= 8.0 then
    Result := Format('可以交付：偏心 %.1f µm、%.1f mm/s，%s', [FECC, FVIB, GradeText])
  else if FECC <= 20.0 then
    Result := Format('到 G6.3 了：偏心 %.1f µm、%.1f mm/s，再挪一点进 G2.5', [FECC, FVIB])
  else if FECC <= 50.9 then
    Result := Format('还差：偏心 %.1f µm、%.1f mm/s（%s），继续加配重', [FECC, FVIB, GradeText])
  else
    Result := Format('超差：偏心 %.1f µm、%.1f mm/s，装上去会振', [FECC, FVIB]);
end;

{ --------------------------------------------------------------- drawing --- }

procedure TLayaRotorForm.Render;
var
  i, x, y, r2: Integer;
  ux, uy, s: Double;
  col: TColor;
  deg: Integer;
  bx, by, bxx, byy: Integer;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Color := CL_INK;
      Font.Size := 10;
      Font.Style := [fsBold];
      TextOut(14, 8, '极坐标校正盘（0° 正上，顺时针；半径 = 质量）');
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(14, 26, '1 px ≈ 7.1 g·mm，外圈 10 g × 120 mm = 1200 g·mm');

      // Angle ticks.
      Pen.Color := CL_GRID;
      Pen.Width := 1;
      for deg := 0 to 11 do
        begin
          ux := Sin(DegToRad(deg * 30));
          uy := Cos(DegToRad(deg * 30));
          MoveTo(CX + Round(ux * (RAD - 10)), CY - Round(uy * (RAD - 10)));
          LineTo(CX + Round(ux * RAD), CY - Round(uy * RAD));
        end;
      // Outer ring.
      Pen.Color := TColor($0090949A);
      Pen.Width := 2;
      Ellipse(CX - RAD, CY - RAD, CX + RAD + 1, CY + RAD + 1);
      Pen.Width := 1;
      // Angle labels.
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(CX - 4, CY - RAD - 16, '0°');
      TextOut(CX + RAD + 4, CY - 8, '90°');
      TextOut(CX - 8, CY + RAD + 4, '180°');
      TextOut(CX - RAD - 24, CY - 8, '270°');

      // ISO limit rings (G6.3: 20 um = 240 g.mm; G16: 50.9 um = 611 g.mm).
      Pen.Style := psDot;
      Pen.Color := TColor($00D0A040);
      r2 := Round(240 * GSCALE);
      Ellipse(CX - r2, CY - r2, CX + r2 + 1, CY + r2 + 1);
      Pen.Color := TColor($00A8A8C0);
      r2 := Round(611 * GSCALE);
      Ellipse(CX - r2, CY - r2, CX + r2 + 1, CY + r2 + 1);
      Pen.Style := psSolid;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := TColor($00A08030);
      TextOut(CX + 38, CY - 34, 'G6.3 限值');
      Font.Color := TColor($00A0A0B8);
      TextOut(CX + 90, CY - 62, 'G16 限值');

      // Origin cross.
      Pen.Color := TColor($00C8CCD2);
      MoveTo(CX - 6, CY);
      LineTo(CX + 6, CY);
      MoveTo(CX, CY - 6);
      LineTo(CX, CY + 6);

      // Initial unbalance vector, grey dotted.
      Pen.Style := psDot;
      Pen.Color := CL_RES0;
      Pen.Width := 2;
      MoveTo(CX, CY);
      LineTo(CX + Round(FU0X * GSCALE), CY - Round(FU0Y * GSCALE));
      Pen.Style := psSolid;
      bx := CX + Round(FU0X * GSCALE);
      by := CY - Round(FU0Y * GSCALE);
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := TColor($00909098);
      TextOut(bx - 26, by - 16, Format('原始 %.0f', [U0MAG]));

      // Correction weights.
      for i := 0 to FWN - 1 do
        begin
          x := WX(i);
          y := WY(i);
          Pen.Color := TColor($00606068);
          Pen.Width := 1;
          MoveTo(CX, CY);
          LineTo(x, y);
          Brush.Color := CL_WGT;
          Rectangle(x - 7, y - 7, x + 8, y + 8);
          Brush.Color := clWhite;
          Font.Size := 7;
          Font.Color := TColor($00604020);
          TextOut(x + 10, y - 6, Format('%.1fg', [FW[i].M]));
        end;

      // Residual vector, thick, coloured by verdict.
      if FECC <= 8.0 then col := CL_GOOD
      else if FECC <= 20.0 then col := TColor($0020A060)
      else if FECC <= 50.9 then col := TColor($0020A0C0)
      else col := CL_BAD;

      Pen.Color := col;
      Pen.Width := 4;
      bxx := CX + Round(FRX * GSCALE);
      byy := CY - Round(FRY * GSCALE);
      MoveTo(CX, CY);
      LineTo(bxx, byy);
      Pen.Width := 1;
      Brush.Color := col;
      Ellipse(bxx - 5, byy - 5, bxx + 6, byy + 6);
      Brush.Color := clWhite;
      Font.Size := 9;
      Font.Style := [fsBold];
      Font.Color := col;
      TextOut(bxx + 10, byy - 6, Format('残差 %.0f g·mm', [FMAG]));
      Font.Style := [];

      // ISO grade ruler on the right, log scale 1..100 um.
      bx := 486;
      bxx := 530;
      by := 76;
      byy := 432;
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(bx - 14, 54, 'ISO 1940 偏心限值（对数尺）');
      // Bands.
      Brush.Color := TColor($00D8F0D8);
      FillRect(Rect(bx, Round(byy - (Log10(8) / 2) * (byy - by)), bxx, byy));
      Brush.Color := TColor($00C8E8C0);
      FillRect(Rect(bx, Round(byy - (Log10(20) / 2) * (byy - by)), bxx, Round(byy - (Log10(8) / 2) * (byy - by))));
      Brush.Color := TColor($00A8D8F0);
      FillRect(Rect(bx, Round(byy - (Log10(50.9) / 2) * (byy - by)), bxx, Round(byy - (Log10(20) / 2) * (byy - by))));
      Brush.Color := TColor($00C0C0F0);
      FillRect(Rect(bx, by, bxx, Round(byy - (Log10(50.9) / 2) * (byy - by))));
      FramePx3(FChart.Canvas, Rect(bx, by, bxx, byy), TColor($0090949A), 1);
      // Ticks.
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := TColor($00606068);
      TextOut(bxx + 4, by - 2, '100');
      TextOut(bxx + 4, Round(byy - Log10(50.9) / 2 * (byy - by)) - 6, '50.9 G16');
      TextOut(bxx + 4, Round(byy - Log10(20) / 2 * (byy - by)) - 6, '20  G6.3');
      TextOut(bxx + 4, Round(byy - Log10(8) / 2 * (byy - by)) - 6, '8   G2.5');
      TextOut(bxx + 4, byy - 8, '1');
      // Current eccentricity on the log scale.
      if FECC < 1 then s := 1 else s := FECC;
      if s > 100 then s := 100;
      r2 := Round(byy - (Log10(s) / 2) * (byy - by));
      Pen.Color := CL_INK;
      Pen.Width := 2;
      MoveTo(bx - 8, r2);
      LineTo(bxx + 2, r2);
      Pen.Width := 1;
      Brush.Color := CL_INK;
      Ellipse(bx - 12, r2 - 4, bx - 4, r2 + 4);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Style := [fsBold];
      Font.Color := CL_INK;
      TextOut(bx - 52, r2 - 16, Format('%.1f', [FECC]));
      Font.Style := [];

      // Legend.
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      Pen.Color := CL_RES0;
      Pen.Style := psDot;
      Pen.Width := 2;
      MoveTo(18, 512);
      LineTo(44, 512);
      Pen.Style := psSolid;
      Pen.Width := 1;
      TextOut(50, 503, '原始不平衡');
      Pen.Color := CL_BAD;
      Pen.Width := 3;
      MoveTo(122, 512);
      LineTo(148, 512);
      Pen.Width := 1;
      TextOut(154, 503, '残差');
      Brush.Color := CL_WGT;
      Rectangle(198, 504, 212, 518);
      Brush.Color := clWhite;
      TextOut(218, 503, '配重块');
      TextOut(272, 503, Format('块数 %d / %d', [FWN, MAXW]));
      TextOut(346, 503, '拖动配重块：左右改角度，远近改质量');

      FramePx3(FChart.Canvas, Rect(8, 486, PW - 8, 530), CL_GRID, 1);
    end;
  imgDisk.Picture.Assign(FChart);
end;

procedure TLayaRotorForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f µm', [FECC]);
  lblV2.Caption := Format('%.1f mm/s', [FVIB]);
  lblV3.Caption := Format('%.0f g·mm @ %.0f°', [FMAG, FPHASE]);
  lblV4.Caption := Format('%s（配重 %.1f g）', [GradeText, FWMASS]);
  lblV5.Caption := VerdictText;
  if FECC <= 8.0 then lblV5.Font.Color := CL_GOOD
  else if FECC <= 20.0 then lblV5.Font.Color := TColor($00208060)
  else lblV5.Font.Color := CL_BAD;
end;

{ ------------------------------------------------------------ interaction --- }

function TLayaRotorForm.HitWeight(const X, Y: Integer): Integer;
var
  i, dx, dy: Integer;
begin
  Result := -1;
  for i := 0 to FWN - 1 do
    begin
      dx := X - WX(i);
      dy := Y - WY(i);
      if (dx * dx + dy * dy) <= 14 * 14 then
        begin
          Result := i;
          Exit;
        end;
    end;
end;

procedure TLayaRotorForm.DiskMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  dx, dy, idx: Integer;
  m, a: Double;
begin
  if Button <> mbLeft then Exit;
  idx := HitWeight(X, Y);
  if idx >= 0 then
    begin
      FDrag := idx;
      LogLine(Format('pick       : 抓住配重 %d（%.1f g @ %.0f°）', [idx + 1, FW[idx].M, FW[idx].A]));
      Exit;
    end;
  dx := X - CX;
  dy := CY - Y;
  if (dx * dx + dy * dy) > RAD * RAD then Exit;
  if FWN >= MAXW then
    begin
      LogLine('drag deny  : 已经有 3 块配重，再多就是没配平');
      Exit;
    end;
  a := RadToDeg(ArcTan2(dx, dy));
  if a < 0 then a := a + 360;
  m := Sqrt(dx * dx + dy * dy) / RAD * WMAXG;
  m := Round(m * 2) / 2;              // 0.5 g steps
  if m < 0.5 then m := 0.5;
  if m > WMAXG then m := WMAXG;
  if not AddWeight(m, Round(a)) then Exit;
  FDrag := FWN - 1;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('place      : 配重 %d → %.1f g @ %.0f°，残差 %.1f µm', [FWN, m, a, FECC]));
end;

procedure TLayaRotorForm.DiskMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  dx, dy: Integer;
  m, a: Double;
begin
  if FDrag < 0 then
    begin
      if (FWN < MAXW) and (HitWeight(X, Y) >= 0) then imgDisk.Cursor := crSizeAll
      else if (FWN < MAXW) and (Sqr(X - CX) + Sqr(Y - CY) <= RAD * RAD) then imgDisk.Cursor := crCross
      else imgDisk.Cursor := crHandPoint;
      Exit;
    end;
  dx := X - CX;
  dy := CY - Y;
  a := RadToDeg(ArcTan2(dx, dy));
  if a < 0 then a := a + 360;
  m := Sqrt(dx * dx + dy * dy) / RAD * WMAXG;
  m := Round(m * 10) / 10;
  if m < 0.1 then m := 0.1;
  if m > WMAXG then m := WMAXG;
  FW[FDrag].M := m;
  FW[FDrag].A := Round(a);
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaRotorForm.DiskMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDrag < 0 then Exit;
  LogLine(Format('drag       : 配重 %d → %.1f g @ %.0f°，残差 %.0f g·mm / %.1f µm（%s）',
    [FDrag + 1, FW[FDrag].M, FW[FDrag].A, FMAG, FECC, GradeText]));
  if FECC > 50.9 then
    LogLine('drag warn  : 这么配反而更差（原始 700 g·mm，加错了方向就是叠加）');
  FDrag := -1;
  Render;
  UpdateKpi;
end;

procedure TLayaRotorForm.btnTrialClick(Sender: TObject);
begin
  if FWN >= MAXW then
    begin
      LogLine('trial deny : 三块已满');
      Exit;
    end;
  AddWeight(5, 0);
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('trial      : 加试重 5.0 g @ 0° → 残差 %.0f g·mm（%.1f µm）', [FMAG, FECC]));
end;

procedure TLayaRotorForm.btnAutoClick(Sender: TObject);
begin
  AutoBalance;
  Render;
  UpdateKpi;
  lblAdvice.Caption := '自动配重：按 −U0 算一块质径积相反的配重，角度 0° 在正上、顺时针。';
end;

procedure TLayaRotorForm.btnClearClick(Sender: TObject);
begin
  FWN := 0;
  FDrag := -1;
  Compute;
  Render;
  UpdateKpi;
  LogLine('clear      : 配重全拆，回到原始不平衡');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaRotorForm.AttachService;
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

procedure TLayaRotorForm.AttachWork;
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

procedure TLayaRotorForm.AttachDone;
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

procedure TLayaRotorForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaRotorForm.btnAdviceClick(Sender: TObject);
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
    'Rotor balancing, single plane. Rotor %d kg, service speed %d rpm, correction radius %.0f mm. ' +
    'Initial unbalance %.0f gram millimetres at %.0f degrees. ' +
    'Residual unbalance %.0f gram millimetres, eccentricity %.1f micrometres, ' +
    'vibration %.1f millimetres per second, %d correction weights totalling %.1f grams. ' +
    'ISO 1940 grade: %s. Question: keep, trim or add?',
    [Round(MR), Round(RPM), RC, U0MAG, U0ANG, FMAG, FECC, FVIB, FWN, FWMASS, GradeText]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the balance job.');
  LayaChoiceOption(FQuestions.O['disposition'], 'keep', 'Ship it as is');
  LayaChoiceOption(FQuestions.O['disposition'], 'trim', 'Fine tune angle or mass');
  LayaChoiceOption(FQuestions.O['disposition'], 'add', 'Add more correction weight');

  LogLine(Format('advice     : local=%s（%.1f µm / %.1f mm/s / %s）',
    [LocalKey, FECC, FVIB, GradeText]));
  lblAdvice.Caption := '（laya 正在看残差…）';
  TLayaBusy.Show(Self, '正在判配不配平…', '模型看偏心、振动与 ISO 等级');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaRotorForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaRotorForm.AdviceDone;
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
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以偏心量对 ISO 1940 的限值算出来的等级为准。' + LineEnding +
      '摸轴承的手感没有量纲，这里看的是 µm。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaRotorForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('ecc_um|%.1f', [FECC]));
    sl.Add(Format('vib_mms|%.1f', [FVIB]));
    sl.Add(Format('unbalance|%.0f', [FMAG]));
    sl.Add(Format('phase_deg|%.0f', [FPHASE]));
    sl.Add(Format('grade|%s', [GradeText]));
    sl.Add(Format('weights|%d', [FWN]));
    sl.Add(Format('weight_g|%.1f', [FWMASS]));
    for i := 0 to FWN - 1 do
      sl.Add(Format('w|%d|%.1f|%.0f', [i + 1, FW[i].M, FW[i].A]));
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

procedure TLayaRotorForm.SaveScreenshot;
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

procedure TLayaRotorForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaRotorForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        btnAutoClick(nil);
        Render;
        UpdateKpi;
        LogLine(Format('selftest   : 配重 %d 块 %.1f g，偏心 %.1f µm，%.1f mm/s，%s',
          [FWN, FWMASS, FECC, FVIB, GradeText]));
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        FCaptured := True;
        SaveStatsCsv;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            Halt(2);
          end;
      end;
    end;
end;

{ ------------------------------------------------------------------- form --- }

procedure TLayaRotorForm.FormCreate(Sender: TObject);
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

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  LayoutAll;
  ResetRotor;
  Render;
  UpdateKpi;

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

  LogLine(Format('rotor      : 12 kg / %d rpm / R %.0f mm，原始不平衡 %.0f g·mm @ %.0f°',
    [Round(RPM), RC, U0MAG, U0ANG]));
  LogLine(Format('start      : 未配重 → 偏心 %.1f µm，%.1f mm/s，%s', [FECC, FVIB, GradeText]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRotorForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaRotorForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaRotorForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaRotorForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
