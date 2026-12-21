unit _228_Laya_PvMismatch_LCL_Frm;
// ============================================================================
//  _228_Laya_PvMismatch - one leaf on the string and the IV curve steps down
//
//  The most common reason a plant loses five percent of its yield is not a broken
//  module: it is a leaf or a purlin casting a shadow on one substring. The bypass
//  diode of that substring conducts, the IV curve grows a step, and an inverter
//  that only climbs a hill can settle on the low local maximum. This demo lays out
//  20 modules times 3 substrings with a single diode cell model: click any third of
//  a module to shade it, IV and PV are recomputed, a full sweep finds the true
//  global peak, and the loss against the unshaded baseline becomes visible.
//
//  Click path: click top / middle / bottom third of a module to shade that
//  substring, click again to clear it, use 【横担遮一排】 for the typical case, then
//  【让 laya 判组串】 to ask for the disposition.
//
//  Criterion: loss below 3 percent is fine, above 3 percent with more than one
//  local maximum is an MPPT trap, otherwise a derate and clean.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 540;
  NMOD = 20;                  // modules on the string
  NSUB = 3;                   // substrings per module
  NCELL = 20;                 // cells per substring
  NGRP = NMOD * NSUB;         // sixty substrings
  NCTOT = NGRP * NCELL;       // twelve hundred cells
  IMPS = 480;                 // sweep points
  ISC = 9.55;                 // short circuit current at full irradiance
  I0D = 1.0E-11;              // diode saturation current
  NVT = 0.0205;               // n times Vt, per cell
  RS = 0.0045;                // series resistance, ohm per cell
  VBD = -0.65;                // bypass diode drop
  GMAPX = 26; GMAPY = 42; GMODW = 56; GMODH = 56; GGAP = 4;
  GIVX = 40; GIVY = 206; GIVW = 268; GIVH = 128;
  GPVX = 344; GPVY = 206; GPVW = 268; GPVH = 128;

type
  TLayaPvMismatchForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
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
    btnClear: TButton;
    btnShadeRow: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnClearClick(Sender: TObject);
    procedure btnShadeRowClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FShade: array[0..NGRP-1] of Boolean;
    FI: array[0..IMPS] of Double;
    FV: array[0..IMPS] of Double;
    FP: array[0..IMPS] of Double;
    FPmax, FPmaxClean, FVmp, FImp, FFill: Double;
    FByPass, FLocalTrap: Integer;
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
    FStage: string;

    procedure LayoutAll;
    procedure Sweep;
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
    function GroupV(const gi: Integer; const cur: Double): Double;
    function IVx(const v: Double): Integer;
    function IVy(const a: Double): Integer;
    function PVx(const v: Double): Integer;
    function PVy(const w: Double): Integer;
    function LocalKey: string;
    function VerdictText: string;
    procedure ModuleRect(const mi: Integer; out R: TRect);
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaPvMismatchForm: TLayaPvMismatchForm;

implementation

{$R *.lfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ------------------------------------------------------------ cell model --- }
//  one substring: NCELL cells in series, each I = Iph(G) - I0(exp((V+IRs)/nVt) - 1)
//  solving backwards for voltage: V = NCELL*(nVt*ln((Iph-I)/I0 + 1) - I*Rs)
function TLayaPvMismatchForm.GroupV(const gi: Integer; const cur: Double): Double;
var
  g: Double;
  iph, vcell: Double;
begin
  if FShade[gi] then g := 0.25 else g := 1.0;
  iph := ISC * g;
  if cur >= iph then Exit(VBD);                 // this substring is bypassed
  vcell := NVT * Ln((iph - cur) / I0D + 1) - cur * RS;
  Result := NCELL * vcell;
  if Result < VBD then Result := VBD;
end;

procedure TLayaPvMismatchForm.Sweep;
var
  k, gi, i: Integer;
  cur, vtot, ptot, bestP, bestV, bestI, cleanP, cleanV, iph: Double;
  vmax: Double;
begin
  // sweep the current, get whole string V(I), record power as we go
  bestP := -1; bestV := 0; bestI := 0;
  vmax := 0; FByPass := 0; FLocalTrap := 0;
  for k := 0 to IMPS do
    begin
      cur := ISC * (1.0 - k / IMPS) * 1.001;
      vtot := 0;
      for gi := 0 to NGRP - 1 do
        vtot := vtot + GroupV(gi, cur);
      if vtot > vmax then vmax := vtot;
      FI[k] := cur;
      FV[k] := vtot;
      ptot := cur * vtot / 1000;               // kW
      FP[k] := ptot;
      if ptot > bestP then
        begin
          bestP := ptot; bestV := vtot; bestI := cur;
        end;
    end;
  FPmax := bestP; FVmp := bestV; FImp := bestI;
  if vmax < 1 then vmax := 1;
  FFill := FPmax * 1000 / (ISC * vmax);

  // bypassed substrings at the MPP current
  for gi := 0 to NGRP - 1 do
    if GroupV(gi, FImp) <= VBD + 1E-6 then Inc(FByPass);

  // local maxima on the power curve, the trap for a hill climbing inverter
  for k := 1 to IMPS - 1 do
    if (FP[k] > FP[k - 1]) and (FP[k] > FP[k + 1]) then Inc(FLocalTrap);

  // unshaded baseline, recomputed every time so the two always agree
  cleanP := 0; cleanV := 0;
  for k := 0 to IMPS do
    begin
      cur := ISC * (1.0 - k / IMPS) * 1.001;
      vtot := 0;
      for i := 0 to NGRP - 1 do
        begin
          iph := 0;
          iph := ISC;
          if cur < iph then
            vtot := vtot + NCELL * (NVT * Ln((iph - cur) / I0D + 1) - cur * RS)
          else
            vtot := vtot + VBD;
        end;
      if cur * vtot / 1000 > cleanP then
        begin
          cleanP := cur * vtot / 1000;
          cleanV := vtot;
        end;
    end;
  FPmaxClean := cleanP;
end;

function TLayaPvMismatchForm.LocalKey: string;
var
  loss: Double;
begin
  loss := (1 - FPmax / Max(FPmaxClean, 0.01)) * 100;
  if loss < 3 then Result := 'ok'
  else if FLocalTrap > 1 then Result := 'mppt_trap'
  else Result := 'derate';
end;

function TLayaPvMismatchForm.VerdictText: string;
var
  loss: Double;
begin
  loss := (1 - FPmax / Max(FPmaxClean, 0.01)) * 100;
  if loss < 3 then
    Result := Format('损失 %.1f%% → 不影响，正常发电', [loss])
  else if FLocalTrap > 1 then
    Result := Format('损失 %.0f%%，PV 曲线有 %d 个局部峰 → 逆变器可能卡在低的那个，要全局扫描', [loss, FLocalTrap])
  else
    Result := Format('损失 %.0f%%，%d 个子串被旁路 → 组件要清洗/清障，不是换板', [loss, FByPass]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaPvMismatchForm.ModuleRect(const mi: Integer; out R: TRect);
var
  row, col, x, y: Integer;
begin
  row := mi div 10;
  col := mi mod 10;
  x := GMAPX + col * (GMODW + GGAP);
  y := GMAPY + row * (GMODH + GGAP);
  R := Rect(x, y, x + GMODW, y + GMODH);
end;

function TLayaPvMismatchForm.IVx(const v: Double): Integer;
begin
  Result := GIVX + Round(v / 760 * GIVW);
end;

function TLayaPvMismatchForm.IVy(const a: Double): Integer;
begin
  Result := GIVY + GIVH - Round(a / (ISC * 1.1) * GIVH);
end;

function TLayaPvMismatchForm.PVx(const v: Double): Integer;
begin
  Result := GPVX + Round(v / 760 * GPVW);
end;

function TLayaPvMismatchForm.PVy(const w: Double): Integer;
begin
  Result := GPVY + GPVH - Round(w / 5.6 * GPVH);
end;

procedure TLayaPvMismatchForm.Render;
var
  i, mi, s, x, y, w, h: Integer;
  cx, cy: Integer;
  mr: TRect;
  col: TColor;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '组串遮挡失配（20 块 × 3 子串）—— 点任意子串加阴影');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 22, Format('%d 片单晶电池串联，Isc %.2f A，单二极管模型；每子串 20 片带旁路二极管（−0.65 V）', [NCTOT, ISC]));

      // module map
      for mi := 0 to NMOD - 1 do
        begin
          ModuleRect(mi, mr);
          x := mr.Left; y := mr.Top; w := mr.Right; h := mr.Bottom;
          FramePx5(FChart.Canvas, Rect(x, y, w, h), $00607080, 1);
          for s := 0 to NSUB - 1 do
            begin
              if FShade[mi * NSUB + s] then col := $007080B0 else col := $00A0C0E0;
              Brush.Color := col;
              cx := x + 2 + s * ((GMODW - 4) div NSUB);
              cy := y + 2;
              FillRect(Rect(cx, cy, cx + (GMODW - 4) div NSUB - 1, cy + GMODH - 4));
            end;
          Brush.Color := clWhite; Font.Size := 7; Font.Color := $00607080;
          if mi mod 5 = 0 then TextOut(x + 2, y + GMODH - 14, Format('M%d', [mi + 1]));
        end;

      // IV
      FramePx5(FChart.Canvas, Rect(GIVX, GIVY, GIVX + GIVW, GIVY + GIVH), $0090949A, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(GIVX, GIVY - 16, 'I–V 曲线（A / V）');
      Font.Size := 7; Font.Color := CL_MUTE;
      for i := 0 to 4 do
        begin
          x := GIVX + Round(i / 4 * GIVW);
          Pen.Color := CL_GRID; MoveTo(x, GIVY + 1); LineTo(x, GIVY + GIVH - 1);
          Brush.Color := clWhite; TextOut(x - 8, GIVY + GIVH + 3, Format('%d', [Round(i * 760 / 4)]));
        end;
      for i := 0 to 4 do
        begin
          y := IVy(i * ISC / 4);
          Pen.Color := CL_GRID; MoveTo(GIVX + 1, y); LineTo(GIVX + GIVW - 1, y);
          Brush.Color := clWhite; TextOut(GIVX - 20, y - 6, Format('%.1f', [i * ISC / 4]));
        end;
      Pen.Color := $00B06020; Pen.Width := 2;
      for i := 0 to IMPS do
        begin
          x := IVx(FV[i]); y := IVy(FI[i]);
          if i = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      Pen.Width := 1;
      // the MPP marker
      Brush.Color := CL_BAD;
      x := IVx(FVmp); y := IVy(FImp);
      Ellipse(x - 4, y - 4, x + 5, y + 5);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_BAD;
      TextOut(x + 5, y - 12, Format('MPP %.1fA/%.0fV', [FImp, FVmp]));

      // PV
      FramePx5(FChart.Canvas, Rect(GPVX, GPVY, GPVX + GPVW, GPVY + GPVH), $0090949A, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(GPVX, GPVY - 16, 'P–V 曲线（kW / V）');
      Font.Size := 7; Font.Color := CL_MUTE;
      for i := 0 to 4 do
        begin
          x := GPVX + Round(i / 4 * GPVW);
          Pen.Color := CL_GRID; MoveTo(x, GPVY + 1); LineTo(x, GPVY + GPVH - 1);
          Brush.Color := clWhite; TextOut(x - 8, GPVY + GPVH + 3, Format('%d', [Round(i * 760 / 4)]));
        end;
      for i := 0 to 4 do
        begin
          y := PVy(i * 5.6 / 4);
          Pen.Color := CL_GRID; MoveTo(GPVX + 1, y); LineTo(GPVX + GPVW - 1, y);
          Brush.Color := clWhite; TextOut(GPVX - 22, y - 6, Format('%.1f', [i * 5.6 / 4]));
        end;
      Pen.Color := $00806040; Pen.Width := 2;
      for i := 0 to IMPS do
        begin
          x := PVx(FV[i]); y := PVy(Min(5.5, FP[i]));
          if i = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      Pen.Width := 1;
      // global peak and the baseline
      y := PVy(FPmaxClean);
      Pen.Color := $0080A080;
      MoveTo(GPVX + 1, y); LineTo(GPVX + GPVW - 1, y);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := $0080A080;
      TextOut(GPVX + GPVW - 92, y - 12, Format('无遮挡 %.2f kW', [FPmaxClean]));
      Brush.Color := CL_BAD;
      x := PVx(FVmp); y := PVy(FPmax);
      Ellipse(x - 4, y - 4, x + 5, y + 5);
      Brush.Color := clWhite; Font.Color := CL_BAD;
      TextOut(x + 5, y - 14, Format('%.2f kW', [FPmax]));

      // bottom conclusion strip
      FramePx5(FChart.Canvas, Rect(12, 356, PW - 12, 528), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_INK;
      TextOut(22, 366, Format('Pmax %.2f kW（无遮挡 %.2f kW），损失 %.1f%%，填充因子 %.2f，MPP %.1f A / %.0f V',
        [FPmax, FPmaxClean, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FFill, FImp, FVmp]));
      Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(22, 392, Format('旁路导通的子串 %d 个 / %d；PV 曲线局部峰 %d 个 → %s', [FByPass, NGRP, FLocalTrap, VerdictText]));
      TextOut(22, 414, '阴影子串：Iph 降到 25%，该子串电流需求超过它时二极管导通，整串电压少掉约 12 V，曲线出一级台阶。');
      TextOut(22, 438, '台阶越多，局部极值越多；只做爬山法的逆变器可能停在第一个峰，这就是"遮挡下发电量掉得比阴影面积多"的原因。');
      TextOut(22, 462, '点组件上半/中/下三段分别切三条子串；点一次加阴影，再点一次恢复。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaPvMismatchForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f kW', [FPmax]);
  lblV2.Caption := Format('%.0f%%', [(1 - FPmax / Max(FPmaxClean, 0.01)) * 100]);
  if FPmax / Max(FPmaxClean, 0.01) < 0.95 then lblV2.Font.Color := CL_BAD else lblV2.Font.Color := CL_GOOD;
  lblV3.Caption := Format('%d / %d', [FByPass, NGRP]);
  lblV4.Caption := Format('%d 个', [FLocalTrap]);
  lblV5.Caption := VerdictText;
  if LocalKey = 'ok' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ ---------------------------------------------------------------- clicks --- }

procedure TLayaPvMismatchForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  mi, s, sub, x0, y0, w, h: Integer;
  mr: TRect;
begin
  if Button <> mbLeft then Exit;
  for mi := 0 to NMOD - 1 do
    begin
      ModuleRect(mi, mr);
      x0 := mr.Left; y0 := mr.Top; w := mr.Right; h := mr.Bottom;
      if (X >= x0) and (X < w) and (Y >= y0) and (Y < h) then
        begin
          s := (X - x0 - 2) div ((GMODW - 4) div NSUB);
          if s > 2 then s := 2;
          sub := mi * NSUB + s;
          FShade[sub] := not FShade[sub];
          Sweep; Render; UpdateKpi;
          LogLine(Format('click      : M%d 子串 %d %s → Pmax %.2f kW，损失 %.1f%%，旁路 %d',
            [mi + 1, s + 1, IfThen(FShade[sub], '加阴影', '恢复'), FPmax,
             (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FByPass]));
          SaveStatsCsv;
          Exit;
        end;
    end;
end;

procedure TLayaPvMismatchForm.btnClearClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to NGRP - 1 do FShade[i] := False;
  Sweep; Render; UpdateKpi;
  LogLine(Format('clear      : 全部恢复 → Pmax %.2f kW', [FPmax]));
end;

procedure TLayaPvMismatchForm.btnShadeRowClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to NGRP - 1 do FShade[i] := False;
  // the first substring of the last five modules sits under one purlin shadow
  for i := 15 to 19 do FShade[i * NSUB] := True;
  Sweep; Render; UpdateKpi;
  LogLine(Format('shade row  : M16–M20 第 1 子串 → Pmax %.2f kW，损失 %.1f%%，旁路 %d，局部峰 %d',
    [FPmax, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FByPass, FLocalTrap]));
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaPvMismatchForm.AttachService;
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

procedure TLayaPvMismatchForm.AttachWork;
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

procedure TLayaPvMismatchForm.AttachDone;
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

procedure TLayaPvMismatchForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaPvMismatchForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  shaded: Integer;
  i: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;
  shaded := 0;
  for i := 0 to NGRP - 1 do if FShade[i] then Inc(shaded);
  state := Format(
    'Photovoltaic string of %d modules, %d substrings, %d cells, single diode model. ' +
    '%d substrings shaded to 25 percent irradiance. Bypass diodes conduct at negative 0.65 volts. ' +
    'Global maximum power %.2f kilowatts versus clean %.2f kilowatts, loss %.1f percent. ' +
    'Fill factor %.2f, MPP %.1f amps at %.0f volts, %d bypassed substrings, %d local maxima on the P-V curve. ' +
    'Question: is the array fine, does it need derating/cleaning, or is the inverter at risk of MPPT trapping?',
    [NMOD, NSUB, NCTOT, shaded, FPmax, FPmaxClean,
     (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FFill, FImp, FVmp, FByPass, FLocalTrap]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the array state.');
  LayaChoiceOption(FQuestions.O['disposition'], 'ok', 'Fine, keep running');
  LayaChoiceOption(FQuestions.O['disposition'], 'derate', 'Derated, clean or clear the shadow');
  LayaChoiceOption(FQuestions.O['disposition'], 'mppt_trap', 'MPPT trapping risk, use global scan');

  LogLine(Format('advice     : local=%s（损失 %.1f%%，局部峰 %d）',
    [LocalKey, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FLocalTrap]));
  lblAdvice.Caption := '（laya 正在看这条组串…）';
  TLayaBusy.Show(Self, '正在判组串…', '模型看损失、旁路与局部峰');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaPvMismatchForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaPvMismatchForm.AdviceDone;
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
      '本机：' + local + LineEnding + '不一致 → 以全局峰功率和局部峰个数为准。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaPvMismatchForm.SaveStatsCsv;
var
  sl: TStringList;
  i, shaded: Integer;
begin
  sl := TStringList.Create;
  try
    shaded := 0;
    for i := 0 to NGRP - 1 do if FShade[i] then Inc(shaded);
    sl.Add('metric|value');
    sl.Add(Format('pmax_kw|%.3f', [FPmax]));
    sl.Add(Format('pmax_clean_kw|%.3f', [FPmaxClean]));
    sl.Add(Format('loss_pct|%.2f', [(1 - FPmax / Max(FPmaxClean, 0.01)) * 100]));
    sl.Add(Format('fill_factor|%.3f', [FFill]));
    sl.Add(Format('vmp|%.1f', [FVmp]));
    sl.Add(Format('imp|%.2f', [FImp]));
    sl.Add(Format('shaded_substrings|%d', [shaded]));
    sl.Add(Format('bypass_on|%d', [FByPass]));
    sl.Add(Format('local_maxima|%d', [FLocalTrap]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaPvMismatchForm.SaveScreenshot;
var
  shot: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  shot := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, shot) then
    FLog.Write_('screenshot : ' + ExtractFileName(shot))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaPvMismatchForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPvMismatchForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaPvMismatchForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        btnShadeRowClick(nil);
        LogLine(Format('selftest   : Pmax %.2f / 基准 %.2f kW，损失 %.1f%%，旁路 %d，局部峰 %d → %s',
          [FPmax, FPmaxClean, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FByPass, FLocalTrap, LocalKey]));
        Update; Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        SaveStatsCsv;
        if FChart <> nil then
          FChart.SaveToFile(ExtractFilePath(Application.ExeName) + FBaseName + '_chart.png');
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaPvMismatchForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));
  FLog.Write_(Format('array      : %d modules x %d substrings x %d cells = %d cells', [NMOD, NSUB, NCELL, NCTOT]));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    for i := 0 to NGRP - 1 do FShade[i] := False;
    Sweep;
    FLog.Write_('step       : sweep ok');

    LayoutAll;
    Render; UpdateKpi;
    FLog.Write_('step       : ui+render ok');

    FClient := nil; FManager := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
    lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
    FLog.Write_('endpoint   : ' + FConfig.Endpoint);

    LogLine(Format('start      : Pmax %.2f kW / 无遮挡 %.2f kW，损失 %.1f%%，FF %.2f → %s',
      [FPmax, FPmaxClean, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FFill, LocalKey]));

    FRunner := TLayaRunner.Create;
    FTimer := TTimer.Create(Self);
    FTimer.Interval := 120;
    FTimer.OnTimer := @TimerTick;
    FTimer.Enabled := True;
  except
    on E: Exception do
      begin
        FLog.Write_('create ERR : ' + E.ClassName + ': ' + E.Message);
        if FSelfTest then Halt(3);
      end;
  end;
end;

procedure TLayaPvMismatchForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('---- shut-down ----');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaPvMismatchForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaPvMismatchForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := ClientHeight - 96 - 150 - 2;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaPvMismatchForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
