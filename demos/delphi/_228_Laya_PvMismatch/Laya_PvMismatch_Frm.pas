unit Laya_PvMismatch_Frm;
// ============================================================================
//  _228_Laya_PvMismatch - 光伏组串遮挡失配：点电池片看 IV/PV 曲线塌台阶
//
//  Why this demo exists: 电站里"掉 5% 发电量"最常见的解释不是组件坏了，而是
//  一片树叶/一根横担的影子落在组串上。子串旁路二极管一导通，IV 曲线就出台阶，
//  逆变器如果只做局部寻优，会卡在低功率的局部极值上。这台把 20 块组件 ×3 个子串
//  的单二极管模型摊开：点哪一块哪一条变阴影，IV/PV 立刻重算，全局 MPPT 扫出真峰，
//  再跟无遮挡基准比，损失几个百分点看得见。
//
//  Command line: -selftest  自动遮一片、截图、退出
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
  NMOD = 20;                 // 组串组件数
  NSUB = 3;                  // 每块组件子串数
  NCELL = 20;                // 每个子串电池片数
  NGRP = NMOD * NSUB;        // 60 个子串
  NCTOT = NGRP * NCELL;      // 1200 片电池
  IMPS = 480;                // 扫描点数
  ISC = 9.55;                // 标准光强短路电流
  I0D = 1.0E-11;             // 二极管饱和电流
  NVT = 0.0205;              // n·Vt（单片）
  RS = 0.0045;               // 串联电阻 Ω/片
  VBD = -0.65;               // 旁路二极管导通压降
  GMAPX = 26; GMAPY = 42; GMODW = 56; GMODH = 56; GGAP = 4;
  GIVX = 40; GIVY = 206; GIVW = 268; GIVH = 128;
  GPVX = 344; GPVY = 206; GPVW = 268; GPVH = 128;

type
  TLayaPvForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FShade: array[0..NGRP - 1] of Boolean;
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnClear, btnShadeRow, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure Sweep;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function  GroupV(const gi: Integer; const cur: Double): Double;
    function  IVx(const v: Double): Integer;
    function  IVy(const a: Double): Integer;
    function  PVx(const v: Double): Integer;
    function  PVy(const w: Double): Integer;
    function  LocalKey: string;
    function  VerdictText: string;
    procedure ModuleRect(const mi: Integer; out R: TRect);
  end;

var
  LayaPvForm: TLayaPvForm;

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

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ------------------------------------------------------------ 电学模型 --- }
//  单个子串：NCELL 片串联，每片 I = Iph(G) − I0(e^{(V+IRs)/nVt} − 1)
//  给定电流反解电压：V = NCELL·(nVt·ln((Iph−I)/I0 + 1) − I·Rs)
function TLayaPvForm.GroupV(const gi: Integer; const cur: Double): Double;
var
  g: Double;
  iph, vcell: Double;
begin
  if FShade[gi] then g := 0.25 else g := 1.0;
  iph := ISC * g;
  if cur >= iph then Exit(VBD);                  // 该子串被旁路
  vcell := NVT * Ln((iph - cur) / I0D + 1) - cur * RS;
  Result := NCELL * vcell;
  if Result < VBD then Result := VBD;
end;

procedure TLayaPvForm.Sweep;
var
  k, gi, i: Integer;
  cur, vtot, ptot, bestP, bestV, bestI, cleanP, cleanV, iph: Double;
  vmax: Double;
begin
  // 扫描电流，求整串 V(I)；同时记录功率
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

  // 旁路导通子串数（在 MPP 电流处）
  for gi := 0 to NGRP - 1 do
    if GroupV(gi, FImp) <= VBD + 1E-6 then Inc(FByPass);

  // 局部极值陷阱：统计功率曲线上的峰（PV 曲线的局部极大）
  for k := 1 to IMPS - 1 do
    if (FP[k] > FP[k - 1]) and (FP[k] > FP[k + 1]) then Inc(FLocalTrap);

  // 无遮挡基准（只算一次也行，这里每次重算保证一致）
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

function TLayaPvForm.LocalKey: string;
var
  loss: Double;
begin
  loss := (1 - FPmax / Max(FPmaxClean, 0.01)) * 100;
  if loss < 3 then Result := 'ok'
  else if FLocalTrap > 1 then Result := 'mppt_trap'
  else Result := 'derate';
end;

function TLayaPvForm.VerdictText: string;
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

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaPvForm.ModuleRect(const mi: Integer; out R: TRect);
var
  row, col, x, y: Integer;
begin
  row := mi div 10;
  col := mi mod 10;
  x := GMAPX + col * (GMODW + GGAP);
  y := GMAPY + row * (GMODH + GGAP);
  R := Rect(x, y, x + GMODW, y + GMODH);
end;

function TLayaPvForm.IVx(const v: Double): Integer;
begin
  Result := GIVX + Round(v / 760 * GIVW);
end;

function TLayaPvForm.IVy(const a: Double): Integer;
begin
  Result := GIVY + GIVH - Round(a / (ISC * 1.1) * GIVH);
end;

function TLayaPvForm.PVx(const v: Double): Integer;
begin
  Result := GPVX + Round(v / 760 * GPVW);
end;

function TLayaPvForm.PVy(const w: Double): Integer;
begin
  Result := GPVY + GPVH - Round(w / 5.6 * GPVH);
end;

procedure TLayaPvForm.Render;
var
  i, mi, s, x, y, w, h: Integer;
  cx, cy: Integer;
  mr: TRect;
  v: Double;
  col: TColor;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '组串遮挡失配（20 块 × 3 子串）—— 点任意子串加阴影');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 22, Format('%d 片单晶电池串联，Isc %.2f A，单二极管模型；每子串 20 片带旁路二极管（−0.65 V）', [NCTOT, ISC]));

      // 组件地图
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
      // MPP 点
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
      // 全局峰与基准线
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

      // 底部结论条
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

procedure TLayaPvForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f kW', [FPmax]);
  lblV2.Caption := Format('%.0f%%', [(1 - FPmax / Max(FPmaxClean, 0.01)) * 100]);
  if FPmax / Max(FPmaxClean, 0.01) < 0.95 then lblV2.Font.Color := CL_BAD else lblV2.Font.Color := CL_GOOD;
  lblV3.Caption := Format('%d / %d', [FByPass, NGRP]);
  lblV4.Caption := Format('%d 个', [FLocalTrap]);
  lblV5.Caption := VerdictText;
  if LocalKey = 'ok' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaPvForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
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

procedure TLayaPvForm.btnClearClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to NGRP - 1 do FShade[i] := False;
  Sweep; Render; UpdateKpi;
  LogLine(Format('clear      : 全部恢复 → Pmax %.2f kW', [FPmax]));
end;

procedure TLayaPvForm.btnShadeRowClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to NGRP - 1 do FShade[i] := False;
  // 后 5 块组件的第 1 条子串全部被横担阴影压住
  for i := 15 to 19 do FShade[i * NSUB] := True;
  Sweep; Render; UpdateKpi;
  LogLine(Format('shade row  : M16–M20 第 1 子串 → Pmax %.2f kW，损失 %.1f%%，旁路 %d，局部峰 %d',
    [FPmax, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FByPass, FLocalTrap]));
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaPvForm.AttachService;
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

procedure TLayaPvForm.AttachWork;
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

procedure TLayaPvForm.AttachDone;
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

procedure TLayaPvForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaPvForm.btnAdviceClick(Sender: TObject);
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
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaPvForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaPvForm.AdviceDone;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '不一致 → 以全局峰功率和局部峰个数为准。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaPvForm.SaveStatsCsv;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaPvForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPvForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        btnShadeRowClick(nil);
        LogLine(Format('selftest   : Pmax %.2f / 基准 %.2f kW，损失 %.1f%%，旁路 %d，局部峰 %d → %s',
          [FPmax, FPmaxClean, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FByPass, FLocalTrap, LocalKey]));
        Update; Application.ProcessMessages; Sleep(120); Update;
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

procedure TLayaPvForm.BuildUi;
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
      Caption := '光伏组串失配 · 点阴影看曲线塌台阶';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1010; Height := 20; AutoSize := False;
      Caption := '用途：一片树叶、一根横担的影子落在组串上，旁路二极管一导通，IV 就出台阶；逆变器若只爬山，会卡在低峰——发电损失比阴影面积大得多。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1010; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点组件上/中/下三段给子串加阴影 → ② 看 IV 台阶与 PV 局部峰 → ③ 点【横担遮一排】看典型工况 → ④ 让 laya 判要不要清洗/换板';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1020; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1010; Height := 22; AutoSize := False;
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
      Caption := '组串布置与 IV/PV'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
      OnMouseDown := ChartMouseDown;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 10; Caption := '全局最大功率'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 10; Caption := '相对无遮挡损失'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '旁路导通子串'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 62; Caption := 'PV 局部峰'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 110; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 282; Height := 62; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnClear := TButton.Create(Self);
  with btnClear do begin Parent := pnlRight; Left := 16; Top := 200; Width := 132; Height := 28; Caption := '清空遮挡'; OnClick := btnClearClick; Font.Size := 9; end;
  btnShadeRow := TButton.Create(Self);
  with btnShadeRow do begin Parent := pnlRight; Left := 154; Top := 200; Width := 132; Height := 28; Caption := '横担遮一排'; OnClick := btnShadeRowClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 234; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 234; Width := 132; Height := 28; Caption := '让 laya 判组串'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 268; Width := 282; Height := 70; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，全局峰与局部峰个数由本机扫）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 350; Width := 282; Height := 176; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：20 块 × 3 子串 × 20 片 = 1200 片串联；Isc 9.55 A，n·Vt 20.5 mV，I0 1e-11 A，Rs 4.5 mΩ/片，' +
        '旁路二极管 −0.65 V。阴影子串光强降到 25%。扫描 480 个电流点求整串 V(I)，取 P 最大者为全局峰；' +
        '同时统计 PV 曲线局部极大个数，判断爬山法会不会卡住。' +
        '判据：损失 <3% 正常；>3% 且局部峰 >1 判 MPPT 陷阱风险；否则判降额清洗。';
    end;
end;

procedure TLayaPvForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaPvForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaPvForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '光伏组串失配 · 点阴影看曲线（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  for i := 0 to NGRP - 1 do FShade[i] := False;
  Sweep;

  BuildUi;
  Render; UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));
  FLog.Write_(Format('array      : %d modules x %d substrings x %d cells = %d cells', [NMOD, NSUB, NCELL, NCTOT]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : Pmax %.2f kW / 无遮挡 %.2f kW，损失 %.1f%%，FF %.2f → %s',
    [FPmax, FPmaxClean, (1 - FPmax / Max(FPmaxClean, 0.01)) * 100, FFill, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPvForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaPvForm.FormDestroy(Sender: TObject);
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
