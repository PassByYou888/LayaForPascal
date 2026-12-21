unit Laya_RotorBalance_Frm;
// ============================================================================
//  _222_Laya_RotorBalance - 转子动平衡 · 在极坐标盘上手工配重（VCL）
//
//  Why this demo exists: 风机/电机/砂轮换完轴承，装回去振得厉害。老师傅拿
//  试重块一边加一边摸轴承座，凭手感"再加一点、角度转一点"，往往要拆装三四次。
//  这里把校正平面画成极坐标盘：点盘面就落一块配重，拖着它转角度、往外拉加质量，
//  残余不平衡矢量当场缩短，偏心量、振动烈度、ISO 1940 等级同步跟着变。
//  试重的方向和重量都能一次看明白，不用再拆。
//
//  Files next to the exe:
//      _222_Laya_RotorBalance_service.json
//      _222_Laya_RotorBalance_run.log
//      _222_Laya_RotorBalance_stats.csv
//      _222_Laya_RotorBalance_screen.png
//
//  Command line: -selftest  自动配重、出图、截图、退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 540;
  CX = 228; CY = 222; RAD = 150;              // 极坐标盘心与半径（像素）
  GSCALE = RAD / 1200.0;                      // 1 g·mm 对应像素（外圈 = 1200 g·mm = 10 g × 120 mm）
  MAXW = 3;                                   // 最多三块配重
  WMAXG = 10.0;                               // 单块最大质量 g
  MR = 12.0;                                  // 转子质量 kg
  RC = 120.0;                                 // 校正半径 mm
  RPM = 3000.0;                               // 工作转速
  U0MAG = 700.0;                              // 原始不平衡量 g·mm
  U0ANG = 35.0;                               // 原始不平衡相位

type
  TWeight = record
    M: Double;      // g
    A: Double;      // 角度，0 = 正上，顺时针
  end;

  TLayaRotorForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FU0X, FU0Y: Double;              // 原始不平衡矢量 g·mm
    FRX, FRY, FMAG: Double;          // 残余不平衡矢量
    FECC, FVIB, FPHASE, FWMASS: Double;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgDisk: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnTrial, btnAuto, btnClear, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure ResetRotor;
    function  AddWeight(const M, A: Double): Boolean;
    procedure Compute;
    procedure AutoBalance;
    procedure Render;
    procedure UpdateKpi;
    function  GradeText: string;
    function  LocalKey: string;
    function  VerdictText: string;
    function  WX(const i: Integer): Integer;
    function  WY(const i: Integer): Integer;
    function  HitWeight(const X, Y: Integer): Integer;
    procedure SaveStatsCsv;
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

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;
  CL_WGT = $00C08040;          // 配重块（蓝灰）
  CL_RES0 = $00B0B4BA;         // 原始矢量

procedure FramePx3(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ------------------------------------------------------------- 矢量和 --- }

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
  ux := FU0X; uy := FU0Y;
  FWMASS := 0;
  for i := 0 to FWN - 1 do
    begin
      ux := ux + FW[i].M * RC * Sin(DegToRad(FW[i].A));
      uy := uy + FW[i].M * RC * Cos(DegToRad(FW[i].A));
      FWMASS := FWMASS + FW[i].M;
    end;
  FRX := ux; FRY := uy;
  FMAG := Sqrt(ux * ux + uy * uy);
  FECC := FMAG / MR;                               // µm（g·mm / kg = µm）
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
  m := Sqrt(ux * ux + uy * uy) / RC;               // 单块所需质量 g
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
      // 一块放不下就拆两块，同相位对半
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

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaRotorForm.Render;
var
  i, x, y, r2: Integer;
  ux, uy, s: Double;
  col: TColor;
  deg: Integer;
  bx, by, bxx, byy: Integer;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Color := CL_INK; Font.Size := 10; Font.Style := [fsBold];
      TextOut(14, 8, '极坐标校正盘（0° 正上，顺时针；半径 = 质量）');
      Font.Style := [];
      Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 26, '1 px ≈ 7.1 g·mm，外圈 10 g × 120 mm = 1200 g·mm');

      // 角刻度
      Pen.Color := CL_GRID; Pen.Width := 1;
      for deg := 0 to 11 do
        begin
          ux := Sin(DegToRad(deg * 30)); uy := Cos(DegToRad(deg * 30));
          MoveTo(CX + Round(ux * (RAD - 10)), CY - Round(uy * (RAD - 10)));
          LineTo(CX + Round(ux * RAD), CY - Round(uy * RAD));
        end;
      // 外圈
      Pen.Color := $0090949A; Pen.Width := 2;
      Ellipse(CX - RAD, CY - RAD, CX + RAD + 1, CY + RAD + 1);
      Pen.Width := 1;
      // 角度标签
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(CX - 4, CY - RAD - 16, '0°');
      TextOut(CX + RAD + 4, CY - 8, '90°');
      TextOut(CX - 8, CY + RAD + 4, '180°');
      TextOut(CX - RAD - 24, CY - 8, '270°');

      // ISO 限值环（G6.3: 20 µm → 240 g·mm；G16: 50.9 µm → 611 g·mm）
      Pen.Style := psDot; Pen.Color := $00D0A040;
      r2 := Round(240 * GSCALE);
      Ellipse(CX - r2, CY - r2, CX + r2 + 1, CY + r2 + 1);
      Pen.Color := $00A8A8C0;
      r2 := Round(611 * GSCALE);
      Ellipse(CX - r2, CY - r2, CX + r2 + 1, CY + r2 + 1);
      Pen.Style := psSolid;
      Brush.Color := clWhite; Font.Size := 7; Font.Color := $00A08030;
      TextOut(CX + 38, CY - 34, 'G6.3 限值');
      Font.Color := $00A0A0B8;
      TextOut(CX + 90, CY - 62, 'G16 限值');

      // 原点十字
      Pen.Color := $00C8CCD2;
      MoveTo(CX - 6, CY); LineTo(CX + 6, CY);
      MoveTo(CX, CY - 6); LineTo(CX, CY + 6);

      // 原始不平衡矢量（灰虚线）
      Pen.Style := psDot; Pen.Color := CL_RES0; Pen.Width := 2;
      MoveTo(CX, CY);
      LineTo(CX + Round(FU0X * GSCALE), CY - Round(FU0Y * GSCALE));
      Pen.Style := psSolid;
      bx := CX + Round(FU0X * GSCALE); by := CY - Round(FU0Y * GSCALE);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := $00909098;
      TextOut(bx - 26, by - 16, Format('原始 %.0f', [U0MAG]));

      // 配重块
      for i := 0 to FWN - 1 do
        begin
          x := WX(i); y := WY(i);
          Pen.Color := $00606068; Pen.Width := 1;
          MoveTo(CX, CY); LineTo(x, y);
          Brush.Color := CL_WGT;
          Rectangle(x - 7, y - 7, x + 8, y + 8);
          Brush.Color := clWhite; Font.Size := 7; Font.Color := $00604020;
          TextOut(x + 10, y - 6, Format('%.1fg', [FW[i].M]));
        end;

      // 残余矢量（判定色，粗箭头）
      if FECC <= 8.0 then col := CL_GOOD
      else if FECC <= 20.0 then col := $0020A060
      else if FECC <= 50.9 then col := $0020A0C0
      else col := CL_BAD;
      Pen.Color := col; Pen.Width := 4;
      bxx := CX + Round(FRX * GSCALE); byy := CY - Round(FRY * GSCALE);
      MoveTo(CX, CY); LineTo(bxx, byy);
      Pen.Width := 1;
      Brush.Color := col;
      Ellipse(bxx - 5, byy - 5, bxx + 6, byy + 6);
      Brush.Color := clWhite; Font.Size := 9; Font.Style := [fsBold]; Font.Color := col;
      TextOut(bxx + 10, byy - 6, Format('残差 %.0f g·mm', [FMAG]));
      Font.Style := [];

      // 右侧 ISO 等级尺（对数刻度 1..100 µm）
      bx := 486; bxx := 530; by := 76; byy := 432;
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(bx - 14, 54, 'ISO 1940 偏心限值（对数尺）');
      // 分区
      Brush.Color := $00D8F0D8; FillRect(Rect(bx, Round(byy - (Log10(8) / 2) * (byy - by)), bxx, byy));
      Brush.Color := $00C8E8C0; FillRect(Rect(bx, Round(byy - (Log10(20) / 2) * (byy - by)), bxx, Round(byy - (Log10(8) / 2) * (byy - by))));
      Brush.Color := $00A8D8F0; FillRect(Rect(bx, Round(byy - (Log10(50.9) / 2) * (byy - by)), bxx, Round(byy - (Log10(20) / 2) * (byy - by))));
      Brush.Color := $00C0C0F0; FillRect(Rect(bx, by, bxx, Round(byy - (Log10(50.9) / 2) * (byy - by))));
      FramePx3(FChart.Canvas, Rect(bx, by, bxx, byy), $0090949A, 1);
      // 刻度
      Brush.Color := clWhite; Font.Size := 7; Font.Color := $00606068;
      TextOut(bxx + 4, by - 2, '100');
      TextOut(bxx + 4, Round(byy - Log10(50.9) / 2 * (byy - by)) - 6, '50.9 G16');
      TextOut(bxx + 4, Round(byy - Log10(20) / 2 * (byy - by)) - 6, '20  G6.3');
      TextOut(bxx + 4, Round(byy - Log10(8) / 2 * (byy - by)) - 6, '8   G2.5');
      TextOut(bxx + 4, byy - 8, '1');
      // 当前偏心（对数位）
      if FECC < 1 then s := 1 else s := FECC;
      if s > 100 then s := 100;
      r2 := Round(byy - (Log10(s) / 2) * (byy - by));
      Pen.Color := CL_INK; Pen.Width := 2;
      MoveTo(bx - 8, r2); LineTo(bxx + 2, r2);
      Pen.Width := 1;
      Brush.Color := CL_INK;
      Ellipse(bx - 12, r2 - 4, bx - 4, r2 + 4);
      Brush.Color := clWhite; Font.Size := 8; Font.Style := [fsBold]; Font.Color := CL_INK;
      TextOut(bx - 52, r2 - 16, Format('%.1f', [FECC]));
      Font.Style := [];

      // 图例
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      Pen.Color := CL_RES0; Pen.Style := psDot; Pen.Width := 2;
      MoveTo(18, 512); LineTo(44, 512);
      Pen.Style := psSolid; Pen.Width := 1;
      TextOut(50, 503, '原始不平衡');
      Pen.Color := CL_BAD; Pen.Width := 3;
      MoveTo(122, 512); LineTo(148, 512);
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
  else if FECC <= 20.0 then lblV5.Font.Color := $00208060
  else lblV5.Font.Color := CL_BAD;
end;

{ ---------------------------------------------------------------- 交互 --- }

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
  dx := X - CX; dy := CY - Y;
  if (dx * dx + dy * dy) > RAD * RAD then Exit;
  if FWN >= MAXW then
    begin
      LogLine('drag deny  : 已经有 3 块配重，再多就是没配平');
      Exit;
    end;
  a := RadToDeg(ArcTan2(dx, dy));
  if a < 0 then a := a + 360;
  m := Sqrt(dx * dx + dy * dy) / RAD * WMAXG;
  m := Round(m * 2) / 2;              // 0.5 g 一档
  if m < 0.5 then m := 0.5;
  if m > WMAXG then m := WMAXG;
  if not AddWeight(m, Round(a)) then Exit;
  FDrag := FWN - 1;
  Compute;
  Render; UpdateKpi;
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
  dx := X - CX; dy := CY - Y;
  a := RadToDeg(ArcTan2(dx, dy));
  if a < 0 then a := a + 360;
  m := Sqrt(dx * dx + dy * dy) / RAD * WMAXG;
  m := Round(m * 10) / 10;
  if m < 0.1 then m := 0.1;
  if m > WMAXG then m := WMAXG;
  FW[FDrag].M := m;
  FW[FDrag].A := Round(a);
  Compute;
  Render; UpdateKpi;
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
  Render; UpdateKpi;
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
  Render; UpdateKpi;
  LogLine(Format('trial      : 加试重 5.0 g @ 0° → 残差 %.0f g·mm（%.1f µm）', [FMAG, FECC]));
end;

procedure TLayaRotorForm.btnAutoClick(Sender: TObject);
begin
  AutoBalance;
  Render; UpdateKpi;
  lblAdvice.Caption := '自动配重：按 −U0 算一块质径积相反的配重，角度 0° 在正上、顺时针。';
end;

procedure TLayaRotorForm.btnClearClick(Sender: TObject);
begin
  FWN := 0;
  FDrag := -1;
  Compute;
  Render; UpdateKpi;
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
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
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
      LogLine('attach ok: ' + FLayaWhy);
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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
  key := ''; p := 0;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以偏心量对 ISO 1940 的限值算出来的等级为准。' + sLineBreak +
      '摸轴承的手感没有量纲，这里看的是 µm。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaRotorForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaRotorForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaRotorForm.TimerTick(Sender: TObject);
begin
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
        Sleep(120);
        Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaRotorForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 92;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '转子动平衡 · 在极坐标盘上手工配重';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1020; Height := 20; AutoSize := False;
      Caption := '用途：风机/电机换轴承后重建，振得厉害。原来靠试重块一边加一边摸轴承，拆装三四次；这里点盘面落配重、拖着调角度和质量，残差当场缩短。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1020; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在盘面上点一下落一块配重（角度=点击方向，质量=离圆心远近）→ ② 按住拖动改角度/质量（0.1 g 一档）→ ③ 看绿色残差是否缩进 G6.3 圆环 → ④ 点【自动配重】对照 → ⑤ 点 laya 判配不配平';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1030; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1020; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 2; Width := 650; Height := 18; AutoSize := False;
      Caption := '校正平面（极坐标）：灰虚线 = 原始不平衡，彩粗线 = 当前残差，方块 = 配重';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgDisk := TImage.Create(Self);
  with imgDisk do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
      OnMouseDown := DiskMouseDown;
      OnMouseMove := DiskMouseMove;
      OnMouseUp := DiskMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '残余偏心 e'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '振动烈度（3000 rpm）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '残余不平衡量 / 相位'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 130; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 162; Caption := 'ISO 1940 等级'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 180; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 216; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 234; Width := 282; Height := 52; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnTrial := TButton.Create(Self);
  with btnTrial do
    begin
      Parent := pnlRight; Left := 16; Top := 296; Width := 130; Height := 30;
      Caption := '加试重 5 g'; OnClick := btnTrialClick; Font.Size := 9;
    end;
  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 154; Top := 296; Width := 130; Height := 30;
      Caption := '自动配重'; OnClick := btnAutoClick; Font.Size := 9;
    end;
  btnClear := TButton.Create(Self);
  with btnClear do
    begin
      Parent := pnlRight; Left := 16; Top := 332; Width := 130; Height := 30;
      Caption := '拆光重来'; OnClick := btnClearClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 154; Top := 332; Width := 130; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 368; Width := 268; Height := 30;
      Caption := '让 laya 判配不配平'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 406; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，配不配平看偏心对 ISO 限值）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 484; Width := 282; Height := 112; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：单平面影响系数法，转子 12 kg、R 120 mm、3000 rpm。' +
        '配重质径积 m·120 与原始不平衡矢量相加，残差模 ÷ 转子质量 = 偏心 e（µm）。' +
        'v = ω·e。ISO 1940 限值 e = G·1000/ω：G2.5 → 8 µm，G6.3 → 20 µm，G16 → 50.9 µm。' +
        '（现场还要做影响系数标定，这里按刚性转子直算，只为把加多重、加哪个角度讲明白）';
    end;
end;

procedure TLayaRotorForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaRotorForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaRotorForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '转子动平衡 · 极坐标配重（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildUi;
  ResetRotor;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('rotor      : 12 kg / %d rpm / R %.0f mm，原始不平衡 %.0f g·mm @ %.0f°',
    [Round(RPM), RC, U0MAG, U0ANG]));
  LogLine(Format('start      : 未配重 → 偏心 %.1f µm，%.1f mm/s，%s', [FECC, FVIB, GradeText]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRotorForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      if not (FSelfTest and FCaptured) then
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaRotorForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
