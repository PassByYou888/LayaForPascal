unit _238_Laya_WaterHammer_LCL_Frm;
// ============================================================================
//  _238_Laya_WaterHammer - valve closure surge: how slowly must the valve close
//  before the pipe stops bursting (Lazarus/LCL port).
//
//  Why this demo exists: on a 1.2 km main the pressure wave needs 2L/a = 2.4 s
//  for one round trip. Close faster than that and the head at the valve jumps by
//  the Joukowsky value a*v/g (~126 m) regardless of how fast you close; close
//  slower and the rise tapers off. The plant will always say "close it slowly" -
//  this screen answers "how slowly".
//
//  Method: characteristics (MOC), 25 nodes, dx = 50 m, dt = 0.05 s, 8 s horizon.
//  Upstream reservoir has a fixed head; the downstream valve is an orifice
//  Q = tau*Q0*sqrt(H/H0) solved together with the C+ line by fixed-point
//  iteration. Both the iteration and the sweep are reproduced literally, because
//  the required closure time (8.61 s) is interpolated from a 14-point sweep and
//  any change of the pass-through loop would move it.
//
//  Port notes:
//    * all physical constants are typed Double (§51 in 22_laya_port.md): a Single
//      grade rounding inside the MOC recursion shows up in the 0.1 m peak;
//    * clamping is done by a local ClampD helper instead of Min()/Max() on mixed
//      Integer/Double arguments, whose FPC overload resolution is ambiguous;
//    * the envelope polygon is a fixed-size static array (no Delphi Slice());
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _238_Laya_WaterHammer_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   log the fast / slow / default closures, snapshot at
//                            the default 1.0 s closure, exit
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
  PW = 640; PH = 560;
  NL = 24;                 // pipe reaches, NL+1 nodes
  NSTEP = 160;             // 8 s / 0.05 s
  NSCEN = 14;              // closure-time candidates
  // Typed on purpose - see the §51 note in the unit header.
  PIPE_L: Double = 1200.0;     // m
  WAVE_A: Double = 1000.0;     // m/s
  DX_M: Double = 50.0;         // PIPE_L / NL
  DT_S: Double = 0.05;         // DX / a
  G_ACC: Double = 9.81;
  PIPE_D: Double = 0.6;        // m
  AREA: Double = 0.28274;      // pi*D^2/4
  FRIC: Double = 0.02;
  Q0: Double = 0.35;           // m3/s
  V0: Double = 1.2379;         // Q0 / AREA
  H_RES: Double = 60.0;        // reservoir head, m
  H_STEADY: Double = 56.876;   // steady valve head
  H_DESIGN: Double = 81.5;     // design head of the pipe
  B_MOC: Double = 360.60;      // a/(g*A)
  R_MOC: Double = 1.0626;      // f*dx/(2*g*D*A^2)
  JOUK: Double = 126.2;        // a*v/g, instant closure

type
  TLayaHammerForm = class(TForm)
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
    btnFast: TButton;
    btnSlow: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnFastClick(Sender: TObject);
    procedure btnSlowClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FLog: TLayaRunLog;
    FConfig: TLayaServiceConfig;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FStates: TStringList;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FBaseName: string;
    FChart: TBitmap;

    FHMax, FHMin: array[0..NL] of Double;      // envelope along the pipe
    FHValve: array[0..NSTEP] of Double;        // valve head history
    FScTc, FScH, FScHMin: array[0..NSCEN - 1] of Double;
    FScene: Integer;
    FTc, FHMaxNow, FHMinNow, FNeedTc: Double;
    FCav: Boolean;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    procedure LayoutAll;
    procedure RunTc(const Tc: Double);
    procedure ScanAll;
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
    function  LocalKey: string;
    function  VerdictText: string;
    function  ScPx(const i: Integer): Integer;
    function  ScFromPx(const X: Integer): Integer;
  end;

var
  LayaHammerForm: TLayaHammerForm;

implementation

{$R *.lfm}

const
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_HOT = TColor($003030C0);
  CL_DESIGN = TColor($005050D0);
  CL_WARN = TColor($00C04040);

function ClampD(const v, lo, hi: Double): Double;
begin
  Result := v;
  if Result < lo then Result := lo;
  if Result > hi then Result := hi;
end;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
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

procedure TLayaHammerForm.ScanAll;
var
  i: Integer;
  prevH: Double;
  found: Boolean;
begin
  for i := 0 to NSCEN - 1 do
    begin
      RunTc(FScTc[i]);
      FScH[i] := FHMaxNow;
      FScHMin[i] := FHMinNow;
    end;
  // How long must a single-stage closure be to hold the peak under design?
  FNeedTc := 99.0;
  found := False;
  for i := 1 to NSCEN - 1 do
    if (not found) and (FScH[i] <= H_DESIGN) then
      begin
        prevH := FScH[i - 1];
        if Abs(FScH[i] - prevH) > 1E-9 then
          FNeedTc := FScTc[i - 1] + (prevH - H_DESIGN) / (prevH - FScH[i]) * (FScTc[i] - FScTc[i - 1])
        else
          FNeedTc := FScTc[i];
        found := True;
      end;
  if not found then FNeedTc := 99.0;
end;

// One MOC run: fixed head upstream, linearly closing valve downstream.
procedure TLayaHammerForm.RunTc(const Tc: Double);
var
  Hc, Qc, Hn, Qn: array[0..NL] of Double;
  i, n, k: Integer;
  t, tau, cp, cm, hh, hq, qq, vmax, vmin: Double;
begin
  for i := 0 to NL do
    begin
      Hc[i] := H_RES - (H_RES - H_STEADY) * i / NL;
      Qc[i] := Q0;
      FHMax[i] := Hc[i];
      FHMin[i] := Hc[i];
    end;
  vmax := H_STEADY;
  vmin := H_STEADY;
  FCav := False;

  for n := 1 to NSTEP do
    begin
      for i := 1 to NL - 1 do
        begin
          cp := Hc[i - 1] + B_MOC * Qc[i - 1] - R_MOC * Qc[i - 1] * Abs(Qc[i - 1]);
          cm := Hc[i + 1] - B_MOC * Qc[i + 1] + R_MOC * Qc[i + 1] * Abs(Qc[i + 1]);
          Qn[i] := (cp - cm) / (2 * B_MOC);
          Hn[i] := cp - B_MOC * Qn[i];
        end;

      // Upstream reservoir: head fixed, discharge from the C- line
      cm := Hc[1] - B_MOC * Qc[1] + R_MOC * Qc[1] * Abs(Qc[1]);
      Hn[0] := H_RES;
      Qn[0] := (H_RES - cm) / B_MOC;

      // Downstream valve: orifice Q = tau*Q0*sqrt(H/H0) solved with the C+ line
      t := n * DT_S;
      if Tc <= 1E-6 then tau := 0
      else if t >= Tc then tau := 0
      else tau := 1 - t / Tc;
      cp := Hc[NL - 1] + B_MOC * Qc[NL - 1] - R_MOC * Qc[NL - 1] * Abs(Qc[NL - 1]);
      hh := cp;
      for k := 1 to 60 do
        begin
          qq := tau * Q0 * Sqrt(ClampD(hh, 0.01, 1E9) / H_STEADY);
          hq := cp - B_MOC * qq;
          if Abs(hq - hh) < 1E-4 then
            begin
              hh := hq;
              Break;
            end;
          hh := 0.5 * hh + 0.5 * hq;
        end;
      Qn[NL] := tau * Q0 * Sqrt(ClampD(hh, 0.0, 1E9) / H_STEADY);
      Hn[NL] := hh;

      for i := 0 to NL do
        begin
          Hc[i] := Hn[i];
          Qc[i] := Qn[i];
          if Hc[i] > FHMax[i] then FHMax[i] := Hc[i];
          if Hc[i] < FHMin[i] then FHMin[i] := Hc[i];
        end;
      FHValve[n] := Hc[NL];
      if Hc[NL] > vmax then vmax := Hc[NL];
      if Hc[NL] < vmin then vmin := Hc[NL];
    end;

  FHMaxNow := vmax;
  FHMinNow := vmin;
  if vmin < -9.5 then FCav := True;   // below vapour pressure: real flow separates
end;

function TLayaHammerForm.LocalKey: string;
begin
  if FHMaxNow <= H_DESIGN then Result := 'keep'
  else if FNeedTc <= 20.0 then Result := 'slow'
  else Result := 'surge';
end;

function TLayaHammerForm.VerdictText: string;
begin
  if FHMaxNow <= H_DESIGN then
    Result := Format('关阀 %.1f s：阀口最高 %.0f m < 设计 %.0f m，升压 %+.0f m，维持这个关阀曲线就行',
      [FTc, FHMaxNow, H_DESIGN, FHMaxNow - H_STEADY])
  else if FNeedTc <= 20.0 then
    Result := Format('关阀 %.1f s：阀口最高 %.0f m，超设计 %.0f m；把关阀拉到 %.1f s 以上才压得住',
      [FTc, FHMaxNow, FHMaxNow - H_DESIGN, FNeedTc])
  else
    Result := Format('关阀 %.1f s：阀口最高 %.0f m，单靠关慢压不下来（需 %.0f s），得上调压塔/进排气阀',
      [FTc, FHMaxNow, FNeedTc]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaHammerForm.Render;
var
  cv: TCanvas;
  i, n, x, y, x0, x1, y0, y1: Integer;
  pts: array[0..2 * (NL + 1) - 1] of TPoint;
  np, h: Integer;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := CL_INK;

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '关阀水锤 —— 关多快会把管子顶穿');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 30, Format('管长 %.0f m，波速 %.0f m/s，2L/a = %.1f s；稳态阀口 %.1f m，设计 %.1f m；当前关阀 %.1f s',
    [PIPE_L, WAVE_A, 2 * PIPE_L / WAVE_A, H_STEADY, H_DESIGN, FTc]));

  // ---------------- top: head envelope along the pipe ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 56, '沿管压力包络（最高 / 最低水头）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 66; x1 := 604; y0 := 82; y1 := 238;

  // Vertical axis 0..200 m
  cv.Pen.Color := TColor($00ECECEC);
  for i := 0 to 4 do
    begin
      h := i * 50;
      y := y1 - Round(h / 200 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(30, y - 7, IntToStr(h));
    end;
  cv.Font.Color := TColor($00A0A0A0);
  cv.TextOut(x0, y1 + 4, '上游水池');
  cv.TextOut(x1 - 96, y1 + 4, '阀门（关阀点）');

  // Design pressure line / steady line
  cv.Pen.Color := CL_DESIGN;
  cv.Pen.Width := 2;
  y := y1 - Round(H_DESIGN / 200 * (y1 - y0));
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Pen.Width := 1;
  cv.Font.Color := CL_DESIGN;
  cv.TextOut(x1 - 120, y - 16, Format('设计压力 %.0f m', [H_DESIGN]));

  cv.Pen.Color := TColor($00B0B0B0);
  y := y1 - Round(H_STEADY / 200 * (y1 - y0));
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Font.Color := CL_MUTE;
  cv.TextOut(x0 + 6, y + 2, Format('稳态 %.0f m', [H_STEADY]));

  // Envelope: upper edge forward, lower edge backward
  np := 0;
  for i := 0 to NL do
    begin
      x := x0 + Round(i / NL * (x1 - x0));
      y := y1 - Round(ClampD(FHMax[i], 0, 200) / 200 * (y1 - y0));
      pts[np] := Point(x, y);
      Inc(np);
    end;
  for i := NL downto 0 do
    begin
      x := x0 + Round(i / NL * (x1 - x0));
      y := y1 - Round(ClampD(FHMin[i], 0, 200) / 200 * (y1 - y0));
      pts[np] := Point(x, y);
      Inc(np);
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00E2E6F4);
  cv.Pen.Color := TColor($00C8D0E8);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // Trace the upper edge again to make the peak readable
  cv.Pen.Color := TColor($003030B0);
  cv.Pen.Width := 2;
  for i := 0 to NL do
    begin
      x := x0 + Round(i / NL * (x1 - x0));
      y := y1 - Round(ClampD(FHMax[i], 0, 200) / 200 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // Peak marker
  i := 0;
  for n := 1 to NL do
    if FHMax[n] > FHMax[i] then i := n;
  x := x0 + Round(i / NL * (x1 - x0));
  y := y1 - Round(ClampD(FHMax[i], 0, 200) / 200 * (y1 - y0));
  cv.Brush.Color := TColor($003030B0);
  cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 3, y - 3, x + 3, y + 3);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($003030B0);
  cv.TextOut(Min(x + 6, x1 - 70), y - 16, Format('峰 %.0f m', [FHMax[i]]));

  // ---------------- middle: valve head history ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 262, '阀口水头时程（锯齿间隔就是 2L/a）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 66; x1 := 604; y0 := 282; y1 := 392;
  // Axis -100..200 m: a fast closure drives the valve head negative, and
  // clamping at zero would hide exactly that part.
  cv.Pen.Color := TColor($00ECECEC);
  for i := 0 to 3 do
    begin
      h := -100 + i * 100;
      y := y1 - Round((h + 100) / 300 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(26, y - 7, IntToStr(h));
    end;
  cv.Pen.Color := CL_DESIGN;
  cv.Pen.Width := 2;
  y := y1 - Round((H_DESIGN + 100) / 300 * (y1 - y0));
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Pen.Width := 1;

  cv.Pen.Color := CL_WARN;
  cv.Pen.Width := 2;
  for n := 1 to NSTEP do
    begin
      x := x0 + Round((n - 1) / (NSTEP - 1) * (x1 - x0));
      y := y1 - Round((ClampD(FHValve[n], -100, 200) + 100) / 300 * (y1 - y0));
      if n = 1 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  cv.Font.Color := CL_MUTE;
  cv.TextOut(x0, y1 + 4, '0 s');
  cv.TextOut(x1 - 16, y1 + 4, '8 s');

  // ---------------- bottom: closure time versus peak head ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 416, '关阀时长 → 阀口最高水头（拖这条线改关阀时间）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

  x0 := 90; x1 := 600; y0 := 440; y1 := 516;
  cv.Pen.Color := TColor($00ECECEC);
  for i := 0 to 2 do
    begin
      h := 40 + i * 80;             // 40 / 120 / 200
      y := y1 - Round((h - 40) / 160 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(46, y - 7, IntToStr(h));
    end;
  cv.Pen.Color := CL_DESIGN;
  y := y1 - Round((H_DESIGN - 40) / 160 * (y1 - y0));
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Font.Color := CL_DESIGN;
  cv.TextOut(x1 - 110, y - 15, '设计压力');

  cv.Pen.Color := TColor($003030B0);
  cv.Pen.Width := 2;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((ClampD(FScH[i], 40, 200) - 40) / 160 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((ClampD(FScH[i], 40, 200) - 40) / 160 * (y1 - y0));
      cv.Brush.Color := TColor($003030B0);
      cv.Brush.Style := bsSolid;
      cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
      cv.Brush.Style := bsClear;
    end;

  x := ScPx(FScene);
  cv.Pen.Color := CL_WARN;
  cv.Pen.Width := 2;
  cv.MoveTo(x, y0);
  cv.LineTo(x, y1);
  cv.Pen.Width := 1;
  cv.Font.Color := CL_WARN;
  cv.TextOut(Min(Max(x - 26, x0), x1 - 60), y1 + 18, Format('当前 %.2f s', [FTc]));

  cv.Font.Color := CL_MUTE;
  cv.TextOut(x0 - 4, y1 + 4, '0.5 s');
  cv.TextOut(x1 - 24, y1 + 4, '20 s');
  cv.TextOut(x0 + 150, y1 + 4, '关阀越慢，升压越小；过了拐点再慢就不划算了');

  imgBoard.Picture.Assign(FChart);
  if FCav then
    begin
      cv.Font.Color := TColor($002020C0);
      cv.TextOut(16, 538, '注意：最低水头已低于 −9.5 m，阀后实际会汽化断流，包络只是线性理论值。');
    end;
end;

procedure TLayaHammerForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f m', [FHMaxNow]);
  lblV2.Caption := Format('%.0f m', [FHMinNow]);
  if FHMinNow < 0 then lblV2.Font.Color := TColor($003030C0)
  else lblV2.Font.Color := TColor($00308070);
  lblV3.Caption := Format('%.0f m', [H_DESIGN]);
  if FNeedTc > 90 then lblV4.Caption := '压不住'
  else lblV4.Caption := Format('%.1f s', [FNeedTc]);
  if FHMaxNow > H_DESIGN then lblV1.Font.Color := TColor($003030C0)
  else lblV1.Font.Color := CL_INK;
  if FNeedTc <= 20 then lblV4.Font.Color := TColor($00207A40)
  else lblV4.Font.Color := TColor($00A04020);
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaHammerForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 436) or (Y > 528) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaHammerForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  FTc := FScTc[i];
  RunTc(FTc);
  Render;
  UpdateKpi;
end;

procedure TLayaHammerForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（关阀时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('close      : %.1f s → 阀口峰 %.0f m，谷 %.0f m（本机 %s）',
    [FTc, FHMaxNow, FHMinNow, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaHammerForm.btnFastClick(Sender: TObject);
begin
  FScene := 0;
  FTc := FScTc[FScene];
  RunTc(FTc);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（关阀时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 快关 %.1f s → 阀口峰 %.0f m', [FTc, FHMaxNow]));
  SaveStatsCsv;
end;

procedure TLayaHammerForm.btnSlowClick(Sender: TObject);
var
  i: Integer;
begin
  i := NSCEN - 2;                 // 15 s
  FScene := i;
  FTc := FScTc[i];
  RunTc(FTc);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（关阀时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 缓闭 %.1f s → 阀口峰 %.0f m', [FTc, FHMaxNow]));
  SaveStatsCsv;
end;

function TLayaHammerForm.ScPx(const i: Integer): Integer;
begin
  Result := 90 + Round(i / (NSCEN - 1) * 510);
end;

function TLayaHammerForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 90) / 510 * (NSCEN - 1));
  if i < 0 then i := 0;
  if i > NSCEN - 1 then i := NSCEN - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaHammerForm.AttachService;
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

procedure TLayaHammerForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
    if ok then
      begin
        ok := FClient.Ping;
        if not ok then msg := 'channel opened but ping failed';
      end;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaHammerForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaHammerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaHammerForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'A water transmission main is 1200 m long, wave speed 1000 m/s, diameter 0.6 m, ' +
    'steady flow 0.35 m3/s so steady head at the downstream valve is %.0f m. ' +
    'The pipe design pressure is %.0f m of head. The valve closes linearly in %.1f s. ' +
    'Method of characteristics gives a peak head at the valve of %.0f m and a minimum of %.0f m. ' +
    'Instant closure would give Joukowsky rise of %.0f m. A single-stage linear closure must be ' +
    'longer than %.1f s to keep the peak under the design pressure (scanned from 0.5 to 20 s). ' +
    'Question: keep this closure, close even slower, or add surge protection?',
    [H_STEADY, H_DESIGN, FTc, FHMaxNow, FHMinNow, JOUK, Min(FNeedTc, 99)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare peak head with design pressure. If peak is already below design, answer keep. ' +
    'If a single-stage closure within 20 s would fix it, answer slow. If even 20 s is not enough, answer surge.');
  LayaChoiceOption(FQuestions.O['move'], 'keep', 'Keep this closure profile');
  LayaChoiceOption(FQuestions.O['move'], 'slow', 'Close slower');
  LayaChoiceOption(FQuestions.O['move'], 'surge', 'Add surge protection');

  LogLine(Format('advice     : 本机 %s（峰 %.0f m，需 %.1f s）', [LocalKey, FHMaxNow, FNeedTc]));
  lblAdvice.Caption := '（laya 正在看压力包络…）';
  TLayaBusy.Show(Self, '正在判水锤口径…', '模型看包络，本机重跑特征线');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaHammerForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaHammerForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('move');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以包络为准（水头是算出来的）：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaHammerForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('close_s|%.2f', [FTc]));
    sl.Add(Format('h_max_m|%.1f', [FHMaxNow]));
    sl.Add(Format('h_min_m|%.1f', [FHMinNow]));
    sl.Add(Format('h_design_m|%.1f', [H_DESIGN]));
    sl.Add(Format('need_close_s|%.2f', [FNeedTc]));
    sl.Add(Format('joukowsky_m|%.1f', [JOUK]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaHammerForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaHammerForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaHammerForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FScene := 0; FTc := FScTc[0];
        RunTc(FTc);
        LogLine(Format('selftest   : 快关 %.1f s → 峰 %.0f m，谷 %.0f m', [FTc, FHMaxNow, FHMinNow]));
        FScene := 12; FTc := FScTc[12];
        RunTc(FTc);
        LogLine(Format('selftest   : 缓闭 %.1f s → 峰 %.0f m，谷 %.0f m', [FTc, FHMaxNow, FHMinNow]));
        FScene := 1; FTc := FScTc[1];
        RunTc(FTc);
        LogLine(Format('selftest   : 默认 %.1f s → 峰 %.0f m，需 %.1f s', [FTc, FHMaxNow, FNeedTc]));
        Render;
        UpdateKpi;
        SaveStatsCsv;
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        FCaptured := True;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaHammerForm.FormCreate(Sender: TObject);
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
  FLayaPick := ''; FTopProb := 0;
  FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  FScTc[0] := 0.5;  FScTc[1] := 1.0;  FScTc[2] := 1.5;  FScTc[3] := 2.0;
  FScTc[4] := 2.5;  FScTc[5] := 3.0;  FScTc[6] := 4.0;  FScTc[7] := 5.0;
  FScTc[8] := 6.0;  FScTc[9] := 8.0;  FScTc[10] := 10.0; FScTc[11] := 12.0;
  FScTc[12] := 15.0; FScTc[13] := 20.0;

  FScene := 1;
  FTc := FScTc[FScene];
  ScanAll;
  RunTc(FTc);

  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : 关阀 %.1f s → 阀口峰 %.0f m，谷 %.0f m，需 %.1f s，本机 %s',
    [FTc, FHMaxNow, FHMinNow, FNeedTc, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaHammerForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaHammerForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaHammerForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaHammerForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
