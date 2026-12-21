unit _226_Laya_WebTension_LCL_Frm;
// ============================================================================
//  _226_Laya_WebTension - web tension and register control (LCL port).
//
//  Why this demo exists: on a rotogravure press the unwind roll goes from 800 mm
//  down to 150 mm, the inertia changes by four times, so one PI setting is right
//  at full roll and rings when the roll is empty; every tension wobble drags the
//  register along with it. Here the tension loop and the register error are
//  simulated together, three disturbances are available (splice step, roll taper,
//  eccentric roller), the gains are dragged on a two-dimensional pad and the
//  overshoot / settling time / register peak come out at the same time.
//
//  Port notes: the plant model is kept identical to the VCL original so the CSV
//  stays comparable - actuator 0..1 -> 400 N, inertia 90 ms, dead time 30 ms,
//  register = 0.085 mm per newton of tension error through a 60 ms lag.
//
//  Files next to the exe (relative names only):
//      _226_Laya_WebTension_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   auto-tune, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 540;
  SX = 64; SY = 48; SW = 548; SH = 168;        // tension plot
  RX = 64; RY = 268; RW = 548; RH = 130;       // register error plot
  TSPAN = 2.0;                                  // two seconds on screen
  DT = 0.002;
  NSTEP = 1000;                                 // 2 s / 2 ms
  TLOW = 196.0; THIGH = 244.0;                  // tension axis, N
  SP = 220.0;                                   // tension setpoint, N
  REGLOW = -0.18; REHIGH = 0.18;                // register axis, mm
  KPMAX = 9.0; KIMAX = 150.0;
  PADX = 452; PADY = 410; PADW = 168; PADH = 92; // gain pad

type
  TLayaWebForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgBoard: TImage;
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
    btnStep: TButton;
    btnRamp: TButton;
    btnSine: TButton;
    btnAuto: TButton;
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
    procedure btnAdviceClick(Sender: TObject);
    procedure btnDistStep(Sender: TObject);
    procedure btnDistRamp(Sender: TObject);
    procedure btnDistSine(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure ChartMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FTen: array[0..NSTEP] of Double;
    FReg: array[0..NSTEP] of Double;
    FRef: array[0..NSTEP] of Double;
    FKp, FKi: Double;
    FDist: Integer;                    // 0 step, 1 ramp, 2 sine
    FOvershoot, FSettle, FSSErr, FRegMax, FIAE: Double;
    FDragPad: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick: string;
    FTopProb: Double;
    procedure LayoutAll;
    procedure Simulate;
    procedure Render;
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
    function  FX(const t: Double): Integer;
    function  FY(const n: Double): Integer;
    function  EYy(const mm: Double): Integer;
    function  LocalKey: string;
    function  VerdictText: string;
    function  DistName: string;
  end;

var
  LayaWebForm: TLayaWebForm;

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

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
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

{ --------------------------------------------------------------- plant ---- }
//  Tension loop: actuator u (0..1) -> steady tension 400u, inertia lag 90 ms,
//  dead time 30 ms (15 samples). PI: u = u0 + Kp*e/SP + I, I += Ki*e/SP*dt.
//  Register: print pitch stretches with tension, error ~ 0.085 mm/N of tension
//  error, then a 60 ms first-order lag.
procedure TLayaWebForm.Simulate;
const
  TAU_P = 0.090;
  TAU_R = 0.060;
  GAINU = 400.0;
  DLY = 15;                                   // 15 samples = 30 ms
var
  i, k: Integer;
  t, e, u, u0, integ, tn, dist, reg, tmax, peak, sumAbs, ssSum, ssCnt: Double;
  ubuf: array[0..DLY] of Double;
  uIdx: Integer;
  settleT, band: Double;
  inBand: Boolean;
begin
  tmax := TSPAN;
  tn := SP;
  u0 := SP / GAINU;
  integ := 0;
  uIdx := 0;
  for k := 0 to DLY do ubuf[k] := u0;
  settleT := 0; inBand := False; peak := 0; sumAbs := 0; ssSum := 0; ssCnt := 0;
  FRegMax := 0; FIAE := 0;
  t := 0;
  for i := 0 to NSTEP do
    begin
      case FDist of
        0: if t >= 0.55 then dist := -30.0 else dist := 0;      // splice
        1: if t >= 0.25 then dist := -30.0 * Min(1.0, (t - 0.25) / 1.2) else dist := 0;
        2: dist := 9.0 * Sin(2 * Pi * 2.2 * t);                  // eccentric roller
      else dist := 0;
      end;

      e := SP - tn;
      integ := integ + FKi * (e / SP) * DT;
      if integ > 0.6 then integ := 0.6;
      if integ < -0.6 then integ := -0.6;
      u := u0 + FKp * (e / SP) + integ;
      if u < 0 then u := 0;
      if u > 1.4 then u := 1.4;
      ubuf[uIdx] := u;
      uIdx := (uIdx + 1) mod (DLY + 1);
      u := ubuf[uIdx];                                          // dead time

      tn := tn + DT / TAU_P * (GAINU * u - tn + dist);
      reg := 0.004 * (tn - SP);
      FTen[i] := tn;
      FRef[i] := SP;
      if i = 0 then FReg[i] := reg
      else FReg[i] := FReg[i - 1] + DT / TAU_R * (reg - FReg[i - 1]);
      if Abs(FReg[i]) > FRegMax then FRegMax := Abs(FReg[i]);
      if Abs(tn - SP) > peak then peak := Abs(tn - SP);
      sumAbs := sumAbs + Abs(e) * DT;
      if t > 1.5 then
        begin
          ssSum := ssSum + Abs(tn - SP);
          ssCnt := ssCnt + 1;
        end;
      // settling time: last time the error leaves the +-2% band
      band := SP * 0.02;
      if Abs(tn - SP) <= band then
        begin
          if not inBand then
            begin
              inBand := True;
              settleT := t;
            end;
        end
      else
        begin
          inBand := False;
          settleT := tmax;
        end;
      t := t + DT;
    end;
  FIAE := sumAbs * 1000;
  FOvershoot := peak / SP * 100;
  FSettle := settleT;
  if ssCnt > 0 then FSSErr := ssSum / ssCnt else FSSErr := 0;
end;

function TLayaWebForm.DistName: string;
begin
  case FDist of
    0: Result := '换卷接料（−30 N 阶跃）';
    1: Result := '卷径渐变（1.2 s 斜坡）';
    2: Result := '偏心辊（2.2 Hz 正弦 ±9 N）';
  else Result := '—';
  end;
end;

function TLayaWebForm.LocalKey: string;
begin
  if FOvershoot > 18 then Result := 'too_aggressive'
  else if (FSettle > 0.85) or (FSSErr > 3.0) then Result := 'too_slow'
  else Result := 'ok';
end;

function TLayaWebForm.VerdictText: string;
begin
  if LocalKey = 'too_aggressive' then
    Result := Format('超调 %.0f%% / 套印峰 %.2f mm 偏大 → Kp 收小一档，先把惯性压住',
      [FOvershoot, FRegMax])
  else if LocalKey = 'too_slow' then
    Result := Format('稳定 %.2f s、残差 %.1f N → Ki 加大，接料后追不回来', [FSettle, FSSErr])
  else
    Result := Format('超调 %.0f%%、稳定 %.2f s、套印峰 %.2f mm → 这套参数能上机',
      [FOvershoot, FSettle, FRegMax]);
end;

{ ------------------------------------------------------------------ draw ---- }

function TLayaWebForm.FX(const t: Double): Integer;
begin
  Result := SX + Round(t / TSPAN * SW);
end;

function TLayaWebForm.FY(const n: Double): Integer;
begin
  Result := SY + SH - Round((n - TLOW) / (THIGH - TLOW) * SH);
end;

function TLayaWebForm.EYy(const mm: Double): Integer;
begin
  Result := RY + RH div 2 - Round(mm / REHIGH * (RH div 2));
end;

procedure TLayaWebForm.Render;
var
  i, x, y, yz, kpX, kiY: Integer;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 10;
      Font.Color := CL_INK;
      TextOut(14, 8, '张力环响应 —— 拖右下角十字手柄改 Kp / Ki');
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(14, 26, Format('设定 %.0f N，扰动：%s；PI 输出直接驱动放卷电机，回路含 30 ms 纯滞后 + 90 ms 惯性',
        [SP, DistName]));

      // tension frame
      FramePx5(FChart.Canvas, Rect(SX, SY, SX + SW, SY + SH), TColor($0090949A), 1);
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      for i := 0 to 8 do
        begin
          x := SX + Round(i / 8 * SW);
          Pen.Color := CL_GRID;
          MoveTo(x, SY + 1);
          LineTo(x, SY + SH - 1);
          TextOut(x - 10, SY + SH + 3, Format('%.2f', [i * TSPAN / 8]));
        end;
      TextOut(SX + SW - 16, SY + SH + 16, 's');
      for i := 0 to 6 do
        begin
          y := FY(TLOW + i * (THIGH - TLOW) / 6);
          Pen.Color := CL_GRID;
          MoveTo(SX + 1, y);
          LineTo(SX + SW - 1, y);
          Brush.Color := clWhite;
          TextOut(SX - 36, y - 6, Format('%.0f', [TLOW + i * (THIGH - TLOW) / 6]));
        end;
      TextOut(8, SY - 12, 'N');

      // +-2% band and setpoint
      Pen.Color := TColor($00D0E0D0);
      MoveTo(SX + 1, FY(SP * 0.98));
      LineTo(SX + SW - 1, FY(SP * 0.98));
      MoveTo(SX + 1, FY(SP * 1.02));
      LineTo(SX + SW - 1, FY(SP * 1.02));
      Pen.Color := TColor($00808080);
      Pen.Style := psDash;
      MoveTo(SX + 1, FY(SP));
      LineTo(SX + SW - 1, FY(SP));
      Pen.Style := psSolid;

      // tension trace, clipped to the frame
      Pen.Color := TColor($00A04020);
      Pen.Width := 2;
      for i := 0 to NSTEP do
        begin
          x := SX + Round(i / NSTEP * SW);
          y := FY(FTen[i]);
          if y < SY + 1 then y := SY + 1;
          if y > SY + SH - 1 then y := SY + SH - 1;
          if i = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      Pen.Width := 1;

      // register frame
      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 10;
      Font.Color := CL_INK;
      TextOut(14, RY - 22, '套印误差（mm）—— 张力偏 30 N，600 mm 版周就差 0.12 mm');
      FramePx5(FChart.Canvas, Rect(RX, RY, RX + RW, RY + RH), TColor($0090949A), 1);
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      yz := EYy(0);
      Pen.Color := TColor($00808080);
      MoveTo(RX + 1, yz);
      LineTo(RX + RW - 1, yz);
      for i := -3 to 3 do
        begin
          y := EYy(i * 0.05);
          Pen.Color := CL_GRID;
          MoveTo(RX + 1, y);
          LineTo(RX + RW - 1, y);
          Brush.Color := clWhite;
          TextOut(RX - 26, y - 6, Format('%.2f', [i * 0.05]));
        end;
      // +-0.15 mm tolerance
      Pen.Color := TColor($00C0C0F0);
      Pen.Width := 2;
      MoveTo(RX + 1, EYy(0.15));
      LineTo(RX + RW - 1, EYy(0.15));
      MoveTo(RX + 1, EYy(-0.15));
      LineTo(RX + RW - 1, EYy(-0.15));
      Pen.Width := 1;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := TColor($00A06030);
      TextOut(RX + RW - 90, EYy(0.15) - 12, '允差 ±0.15');

      Pen.Color := TColor($00806040);
      Pen.Width := 2;
      for i := 0 to NSTEP do
        begin
          x := RX + Round(i / NSTEP * RW);
          y := EYy(Max(REGLOW, Min(REHIGH, FReg[i])));
          if i = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      Pen.Width := 1;

      // gain pad
      FramePx5(FChart.Canvas, Rect(PADX, PADY, PADX + PADW, PADY + PADH), TColor($0090949A), 1);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(PADX + 4, PADY - 14, 'Kp →');
      TextOut(PADX - 30, PADY + PADH div 2, 'Ki');
      Pen.Color := CL_GRID;
      MoveTo(PADX + PADW div 2, PADY + 1);
      LineTo(PADX + PADW div 2, PADY + PADH - 1);
      MoveTo(PADX + 1, PADY + PADH div 2);
      LineTo(PADX + PADW - 1, PADY + PADH div 2);
      kpX := PADX + Round(FKp / KPMAX * PADW);
      kiY := PADY + PADH - Round(FKi / KIMAX * PADH);
      Pen.Color := CL_ACC;
      Pen.Width := 2;
      MoveTo(kpX, PADY + 2);
      LineTo(kpX, PADY + PADH - 2);
      MoveTo(PADX + 2, kiY);
      LineTo(PADX + PADW - 2, kiY);
      Pen.Width := 1;
      Brush.Color := CL_ACC;
      Ellipse(kpX - 5, kiY - 5, kpX + 5, kiY + 5);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_INK;
      TextOut(PADX + 6, PADY + PADH - 16, Format('Kp %.1f', [FKp]));
      TextOut(PADX + PADW - 66, PADY + 4, Format('Ki %.0f', [FKi]));

      // one-line summary strip
      FramePx5(FChart.Canvas, Rect(12, 508, 388, 532), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_INK;
      TextOut(20, 512, Format('超调 %.0f%% / 稳定 %.2f s / 残差 %.1f N / 套印峰 %.2f mm / IAE %.0f',
        [FOvershoot, FSettle, FSSErr, FRegMax, FIAE]));
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaWebForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f%%', [FOvershoot]);
  if FOvershoot > 12 then lblV1.Font.Color := CL_BAD else lblV1.Font.Color := CL_INK;
  lblV2.Caption := Format('%.2f s', [FSettle]);
  lblV3.Caption := Format('%.1f N', [FSSErr]);
  lblV4.Caption := Format('%.2f mm', [FRegMax]);
  if FRegMax > 0.15 then lblV4.Font.Color := CL_BAD else lblV4.Font.Color := CL_GOOD;
  lblV5.Caption := VerdictText;
  if LocalKey = 'ok' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_ACC;
end;

{ ------------------------------------------------------------- interaction ---- }

procedure TLayaWebForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (X >= PADX - 12) and (X <= PADX + PADW + 12) and
     (Y >= PADY - 12) and (Y <= PADY + PADH + 12) then
    FDragPad := True;
end;

procedure TLayaWebForm.ChartMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  nx, ny: Integer;
begin
  if (X >= PADX) and (X <= PADX + PADW) and (Y >= PADY) and (Y <= PADY + PADH) then
    imgBoard.Cursor := crCross
  else imgBoard.Cursor := crHandPoint;
  if not FDragPad then Exit;
  nx := Max(PADX, Min(PADX + PADW, X));
  ny := Max(PADY, Min(PADY + PADH, Y));
  FKp := (nx - PADX) / PADW * KPMAX;
  FKi := (PADY + PADH - ny) / PADH * KIMAX;
  Simulate;
  Render;
  UpdateKpi;
end;

procedure TLayaWebForm.ChartMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragPad then Exit;
  FDragPad := False;
  LogLine(Format('pad        : Kp %.1f / Ki %.0f → 超调 %.0f%% / 稳定 %.2f s / 套印 %.2f mm → %s',
    [FKp, FKi, FOvershoot, FSettle, FRegMax, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaWebForm.btnDistStep(Sender: TObject);
begin
  FDist := 0;
  Simulate;
  Render;
  UpdateKpi;
  LogLine('dist       : ' + DistName);
end;

procedure TLayaWebForm.btnDistRamp(Sender: TObject);
begin
  FDist := 1;
  Simulate;
  Render;
  UpdateKpi;
  LogLine('dist       : ' + DistName);
end;

procedure TLayaWebForm.btnDistSine(Sender: TObject);
begin
  FDist := 2;
  Simulate;
  Render;
  UpdateKpi;
  LogLine('dist       : ' + DistName);
end;

// Two-dimensional grid search on the splice disturbance. Cost = IAE plus a
// penalty for overshoot and for register error beyond the 0.15 mm tolerance.
procedure TLayaWebForm.btnAutoClick(Sender: TObject);
var
  kp, ki, kpB, kiB, cost, costB, ov, st, rm: Double;
  oldKp, oldKi: Double;
  oldDist: Integer;
begin
  oldKp := FKp; oldKi := FKi; oldDist := FDist;
  FDist := 0;
  costB := 1E30; kpB := 2; kiB := 30;
  kp := 0.5;
  while kp <= KPMAX do
    begin
      ki := 5;
      while ki <= KIMAX do
        begin
          FKp := kp; FKi := ki;
          Simulate;
          ov := FOvershoot; st := FSettle; rm := FRegMax;
          cost := FIAE + 4 * Max(0, ov - 8) + 400 * Max(0, rm - 0.15) + 60 * st;
          if cost < costB then
            begin
              costB := cost; kpB := kp; kiB := ki;
            end;
          ki := ki + 6;
        end;
      kp := kp + 0.4;
    end;
  FKp := kpB; FKi := kiB; FDist := oldDist;
  Simulate;
  Render;
  UpdateKpi;
  lblAdvice.Caption := Format('自动整定：Kp %.1f / Ki %.0f（代价 %.0f），超调 %.0f%%、稳定 %.2f s、套印 %.2f mm',
    [FKp, FKi, costB, FOvershoot, FSettle, FRegMax]);
  LogLine(Format('autotune   : Kp %.1f / Ki %.0f → 超调 %.0f%% / 稳定 %.2f s / 套印 %.2f mm / IAE %.0f（原 Kp %.1f / Ki %.0f）',
    [FKp, FKi, FOvershoot, FSettle, FRegMax, FIAE, oldKp, oldKi]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service ---- }

procedure TLayaWebForm.AttachService;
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

procedure TLayaWebForm.AttachWork;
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
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaWebForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
      LogLine('attach ok  : ' + FConfig.Endpoint);
    end
  else
    begin
      lblService.Caption := '服务：连接失败';
      LogLine('attach fail');
    end;
end;

procedure TLayaWebForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaWebForm.btnAdviceClick(Sender: TObject);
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
    'Web tension and register control loop on a rotogravure press. Tension setpoint %.0f newtons. ' +
    'PI gains Kp %.1f, Ki %.0f. Disturbance %s. Measured overshoot %.0f percent, settling time %.2f seconds, ' +
    'steady state error %.1f newtons, peak register error %.2f millimetres, register tolerance 0.15 millimetres. ' +
    'Question: are the gains acceptable, too aggressive, or too slow?',
    [SP, FKp, FKi, DistName, FOvershoot, FSettle, FSSErr, FRegMax]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Judge the tuning.');
  LayaChoiceOption(FQuestions.O['disposition'], 'ok', 'Acceptable, run it');
  LayaChoiceOption(FQuestions.O['disposition'], 'too_aggressive', 'Too aggressive, reduce Kp');
  LayaChoiceOption(FQuestions.O['disposition'], 'too_slow', 'Too slow, raise Ki');

  LogLine(Format('advice     : local=%s（超调 %.0f%% / 稳定 %.2f s / 套印 %.2f mm）',
    [LocalKey, FOvershoot, FSettle, FRegMax]));
  lblAdvice.Caption := '（laya 正在看这组参数…）';
  TLayaBusy.Show(Self, '正在评参数…', '模型看超调、稳定时间与套印');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaWebForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaWebForm.AdviceDone;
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
        end;
    end;
  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以超调 18% / 稳定 0.85 s 的门限为准。';
end;

{ ----------------------------------------------------------------- files ---- }

procedure TLayaWebForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('kp|%.2f', [FKp]));
    sl.Add(Format('ki|%.1f', [FKi]));
    sl.Add('disturbance|' + DistName);
    sl.Add(Format('overshoot_pct|%.1f', [FOvershoot]));
    sl.Add(Format('settle_s|%.3f', [FSettle]));
    sl.Add(Format('ss_err_n|%.2f', [FSSErr]));
    sl.Add(Format('reg_peak_mm|%.3f', [FRegMax]));
    sl.Add(Format('iae|%.0f', [FIAE]));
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

procedure TLayaWebForm.SaveScreenshot;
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

procedure TLayaWebForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaWebForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        btnAutoClick(nil);
        LogLine(Format('selftest   : Kp %.1f / Ki %.0f，超调 %.0f%% / 稳定 %.2f s / 残差 %.1f N / 套印 %.2f mm → %s',
          [FKp, FKi, FOvershoot, FSettle, FSSErr, FRegMax, LocalKey]));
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

{ ------------------------------------------------------------------ form ---- }

procedure TLayaWebForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FDragPad := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  FDist := 0;
  FKp := 6.4;          // deliberately too aggressive at start so there is work to do
  FKi := 34;
  Simulate;

  LayoutAll;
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

  LogLine(Format('start      : Kp %.1f / Ki %.0f，%s → 超调 %.0f%% / 稳定 %.2f s / 套印 %.2f mm → %s',
    [FKp, FKi, DistName, FOvershoot, FSettle, FRegMax, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaWebForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaWebForm.FormDestroy(Sender: TObject);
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

procedure TLayaWebForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaWebForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
