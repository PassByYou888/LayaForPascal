unit _221_Laya_PumpMix_LCL_Frm;
// ============================================================================
//  _221_Laya_PumpMix_LCL - 泵房 · 开哪几台泵最省电（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_221_Laya_PumpMix (VCL). Same six pump curves,
//  same pipeline characteristic, same 60-step bisection for the duty point and
//  the same 63-combination search for the cheapest combination.
//
//  Why this demo exists: a water plant or heat-exchange station runs six pumps
//  in parallel and needs 230 m3/h at the outlet, with the head fixed by the
//  pipeline. The old hand keeps one more pump running "just in case", so the
//  pumps sit in their low-efficiency zone and the electricity bill outgrows the
//  water bill. Here the six H-Q curves, the combined curve and the pipeline
//  characteristic share one chart: click a card to start or stop a pump, the
//  duty point (curve intersection) moves at once, and you can see which pump is
//  in its efficient zone, what the total shaft power is, and whether 230 m3/h
//  is met.
//
//  Files next to the exe:
//      _221_Laya_PumpMix_LCL_service.json / _run.log / _stats.csv
//      _221_Laya_PumpMix_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   pick the cheapest set, render, capture, save, exit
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
  PW = 640; PH = 470;
  GX = 62; GY = 40; GW = 540; GH = 300;     // H-Q plot area
  QMAX = 420.0;                              // m3/h
  HMAX = 60.0;                               // m
  PUMP_N = 6;
  CARD_Y = 372; CARD_W = 100; CARD_H = 82;
  HS0 = 15.0; KS = 0.00037;                  // pipeline H = HS0 + KS*Q^2
  QD = 230.0; HD = 38.0;                     // export requirement

type
  TPump = record
    Name: string;
    H0: Double;        // shut-off head
    A: Double;         // H = H0 - A*Q^2
    QOpt: Double;      // best-efficiency flow
    EtaMax: Double;
    On_: Boolean;
  end;

  TLayaPumpForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgChart: TImage;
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
    btnOff: TButton;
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
    procedure btnOffClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FPumps: array[0..PUMP_N - 1] of TPump;
    FQ, FH, FKW, FEta: Double;         // duty point
    FSolved: Boolean;
    FOnCount: Integer;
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
    procedure LoadPumps;
    function QatH(const i: Integer; const H: Double): Double;
    function EtaAt(const i: Integer; const Q: Double): Double;
    function SysQ(const H: Double): Double;
    function CombinedQ(const H: Double): Double;
    procedure Solve;
    procedure AutoPick;
    function MeetsDemand: Boolean;
    function LocalKey: string;
    function VerdictText: string;
    function XQ(const q: Double): Integer;
    function YH(const h: Double): Integer;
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
  end;

var
  LayaPumpForm: TLayaPumpForm;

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
  CL_ON = TColor($0080A040);
  CL_OFF = TColor($00C8CCD2);

procedure FramePx2(c: TCanvas; const r: TRect; col: TColor; w: Integer);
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

{ --------------------------------------------------------------- hydraulics --- }

function TLayaPumpForm.QatH(const i: Integer; const H: Double): Double;
begin
  if H >= FPumps[i].H0 then Result := 0
  else Result := Sqrt((FPumps[i].H0 - H) / FPumps[i].A);
end;

function TLayaPumpForm.EtaAt(const i: Integer; const Q: Double): Double;
var
  x: Double;
begin
  if Q <= 0 then
    begin
      Result := 0;
      Exit;
    end;
  x := (Q - FPumps[i].QOpt) / (0.75 * FPumps[i].QOpt);
  Result := FPumps[i].EtaMax * (1 - x * x);
  if Result < 0.05 then Result := 0.05;
  if Result > FPumps[i].EtaMax then Result := FPumps[i].EtaMax;
end;

function TLayaPumpForm.SysQ(const H: Double): Double;
begin
  if H <= HS0 then Result := 0
  else Result := Sqrt((H - HS0) / KS);
end;

function TLayaPumpForm.CombinedQ(const H: Double): Double;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PUMP_N - 1 do
    if FPumps[i].On_ then Result := Result + QatH(i, H);
end;

procedure TLayaPumpForm.Solve;
var
  lo, hi, mid, f: Double;
  k: Integer;
begin
  FSolved := False;
  FQ := 0;
  FH := 0;
  FKW := 0;
  FEta := 0;
  FOnCount := 0;
  for k := 0 to PUMP_N - 1 do
    if FPumps[k].On_ then Inc(FOnCount);
  if FOnCount = 0 then Exit;

  lo := HS0 + 0.01;
  hi := HMAX;
  // CombinedQ(H) - SysQ(H) is monotone, so 60 bisections are plenty.
  for k := 1 to 60 do
    begin
      mid := (lo + hi) / 2;
      f := CombinedQ(mid) - SysQ(mid);
      if f > 0 then lo := mid else hi := mid;
    end;
  FH := (lo + hi) / 2;
  FQ := SysQ(FH);
  FSolved := True;

  // Flow and shaft power of every running pump at the duty head.
  for k := 0 to PUMP_N - 1 do
    if FPumps[k].On_ then
      FKW := FKW + 0.002725 * QatH(k, FH) * FH / EtaAt(k, QatH(k, FH));
  if FQ > 0 then
    FEta := 0.002725 * FQ * FH / Max(0.1, FKW) * 100;
end;

function TLayaPumpForm.MeetsDemand: Boolean;
begin
  Result := FSolved and (FQ >= QD - 1);
end;

function TLayaPumpForm.LocalKey: string;
begin
  if not FSolved then Result := 'start'
  else if not MeetsDemand then Result := 'add'
  else if FEta < 55 then Result := 'trim'
  else Result := 'keep';
end;

function TLayaPumpForm.VerdictText: string;
begin
  if not FSolved then
    Result := '一台泵都没开：出口没水'
  else if not MeetsDemand then
    Result := Format('不够：%.0f m³/h @ %.1f m（要 %.0f @ %.0f）', [FQ, FH, QD, HD])
  else if FEta < 55 then
    Result := Format('够但费电：系统效率只有 %.0f%%，换一台小的试试', [FEta])
  else
    Result := Format('可以：%.0f m³/h @ %.1f m，%.1f kW，系统效率 %.0f%%', [FQ, FH, FKW, FEta]);
end;

procedure TLayaPumpForm.LoadPumps;
var
  i: Integer;
begin
  FPumps[0].Name := 'P1 45m'; FPumps[0].H0 := 45; FPumps[0].A := 45 / Sqr(150); FPumps[0].QOpt := 105; FPumps[0].EtaMax := 0.72;
  FPumps[1].Name := 'P2 45m'; FPumps[1].H0 := 45; FPumps[1].A := 45 / Sqr(140); FPumps[1].QOpt := 98;  FPumps[1].EtaMax := 0.70;
  FPumps[2].Name := 'P3 38m'; FPumps[2].H0 := 38; FPumps[2].A := 38 / Sqr(120); FPumps[2].QOpt := 86;  FPumps[2].EtaMax := 0.68;
  FPumps[3].Name := 'P4 32m'; FPumps[3].H0 := 32; FPumps[3].A := 32 / Sqr(160); FPumps[3].QOpt := 115; FPumps[3].EtaMax := 0.75;
  FPumps[4].Name := 'P5 52m'; FPumps[4].H0 := 52; FPumps[4].A := 52 / Sqr(130); FPumps[4].QOpt := 95;  FPumps[4].EtaMax := 0.66;
  FPumps[5].Name := 'P6 26m'; FPumps[5].H0 := 26; FPumps[5].A := 26 / Sqr(200); FPumps[5].QOpt := 150; FPumps[5].EtaMax := 0.78;
  for i := 0 to PUMP_N - 1 do
    FPumps[i].On_ := False;
  FPumps[0].On_ := True;
  FPumps[2].On_ := True;
  FPumps[3].On_ := True;
end;

procedure TLayaPumpForm.AutoPick;
var
  mask, best, i: Integer;
  q, h, kw, eta, bestKw: Double;
  saveOn: array[0..PUMP_N - 1] of Boolean;
begin
  for i := 0 to PUMP_N - 1 do saveOn[i] := FPumps[i].On_;
  best := 0;
  bestKw := 1E9;
  for mask := 1 to (1 shl PUMP_N) - 1 do
    begin
      for i := 0 to PUMP_N - 1 do FPumps[i].On_ := (mask and (1 shl i)) <> 0;
      Solve;
      if (FQ >= QD - 1) and (FKW < bestKw) then
        begin
          bestKw := FKW;
          best := mask;
        end;
    end;
  if best = 0 then
    begin
      for i := 0 to PUMP_N - 1 do FPumps[i].On_ := saveOn[i];
      LogLine('auto pick  : 63 种组合都满足不了 230 m³/h，保持原状');
    end
  else
    begin
      for i := 0 to PUMP_N - 1 do FPumps[i].On_ := (best and (1 shl i)) <> 0;
      LogLine(Format('auto pick  : 枚举 63 种组合 → 最小电耗组合 mask=%d，%.1f kW', [best, bestKw]));
    end;
  Solve;
  q := FQ;
  h := FH;
  kw := FKW;
  eta := FEta;
  LogLine(Format('            : %.0f m³/h @ %.1f m，%.1f kW，效率 %.0f%%', [q, h, kw, eta]));
end;

{ --------------------------------------------------------------- drawing --- }

function TLayaPumpForm.XQ(const q: Double): Integer;
begin
  Result := GX + Round(q / QMAX * GW);
end;

function TLayaPumpForm.YH(const h: Double): Integer;
begin
  Result := GY + GH - Round(h / HMAX * GH);
end;

procedure TLayaPumpForm.Render;
var
  i, k, x, y, px, py: Integer;
  q, h: Double;
  r: TRect;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      Brush.Style := bsSolid;
      FillRect(Rect(0, 0, PW, PH));
      Font.Name := 'Microsoft YaHei UI';

      // Grid.
      Pen.Color := CL_GRID;
      Pen.Width := 1;
      q := 0;
      while q <= QMAX do
        begin
          x := XQ(q);
          MoveTo(x, GY);
          LineTo(x, GY + GH);
          if (Round(q) mod 100) = 0 then
            begin
              Brush.Color := clWhite;
              Font.Size := 7;
              Font.Color := CL_MUTE;
              TextOut(x - 12, GY + GH + 4, Format('%.0f', [q]));
            end;
          q := q + 50;
        end;
      h := 0;
      while h <= HMAX do
        begin
          y := YH(h);
          MoveTo(GX, y);
          LineTo(GX + GW, y);
          if (Round(h) mod 10) = 0 then
            begin
              Brush.Color := clWhite;
              Font.Size := 7;
              Font.Color := CL_MUTE;
              TextOut(GX - 24, y - 7, Format('%.0f', [h]));
            end;
          h := h + 10;
        end;
      Pen.Color := TColor($00808890);
      MoveTo(GX, GY);
      LineTo(GX, GY + GH);
      LineTo(GX + GW, GY + GH);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(GX + GW - 76, GY + GH + 18, '流量 m³/h');
      TextOut(6, GY - 18, '扬程 m');

      // Pipeline characteristic, dashed.
      Pen.Color := TColor($00905A50);
      q := 0;
      while q <= QMAX do
        begin
          h := HS0 + KS * q * q;
          if h <= HMAX then
            begin
              x := XQ(q);
              y := YH(h);
              if (Round(q) mod 10) = 0 then
                begin
                  MoveTo(x, y);
                  LineTo(Min(x + 5, GX + GW), y);
                end;
            end;
          q := q + 5;
        end;
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := TColor($00905A50);
      TextOut(XQ(300) + 4, YH(HS0 + KS * 300 * 300) - 16, '管路特性');

      // Pump curves; stopped pumps are pale grey.
      for i := 0 to PUMP_N - 1 do
        begin
          if FPumps[i].On_ then
            begin
              if i mod 3 = 0 then Pen.Color := TColor($00C07A30)
              else if i mod 3 = 1 then Pen.Color := TColor($0050A070)
              else Pen.Color := TColor($005070B0);
              Pen.Width := 2;
            end
          else
            begin
              Pen.Color := TColor($00D8DCE0);
              Pen.Width := 1;
            end;
          q := 0;
          k := 0;
          while (q <= QMAX) and (k < 400) do
            begin
              h := FPumps[i].H0 - FPumps[i].A * q * q;
              if h < 0 then Break;
              if k = 0 then MoveTo(XQ(q), YH(h)) else LineTo(XQ(q), YH(h));
              q := q + 3;
              Inc(k);
            end;
          // Name at 0.55*H0 so the labels do not pile up on the axis.
          q := Sqrt(FPumps[i].H0 * 0.45 / FPumps[i].A);
          if q < QMAX then
            begin
              h := FPumps[i].H0 - FPumps[i].A * q * q;
              Brush.Color := clWhite;
              if FPumps[i].On_ then Font.Color := CL_INK else Font.Color := TColor($00C0C4C8);
              Font.Size := 7;
              TextOut(XQ(q) + 3, YH(h) - 14 + (i mod 2) * 13, Copy(FPumps[i].Name, 1, 2));
            end;
        end;

      // Combined parallel curve, thick.
      if FOnCount > 0 then
        begin
          Pen.Color := TColor($00303030);
          Pen.Width := 3;
          h := HS0;
          k := 0;
          while h <= HMAX do
            begin
              q := CombinedQ(h);
              if k = 0 then MoveTo(XQ(q), YH(h)) else LineTo(XQ(q), YH(h));
              h := h + 1.5;
              Inc(k);
            end;
          Pen.Width := 1;
        end;

      // Duty point.
      if FSolved and (FQ > 0) then
        begin
          x := XQ(FQ);
          y := YH(FH);
          Brush.Color := CL_GOOD;
          Pen.Color := clWhite;
          Pen.Width := 2;
          Ellipse(x - 5, y - 5, x + 5, y + 5);
          Pen.Width := 1;
          Brush.Color := clWhite;
          Font.Size := 9;
          Font.Color := CL_GOOD;
          TextOut(x + 8, y - 20, Format('%.0f m³/h · %.1f m · %.1f kW', [FQ, FH, FKW]));
        end;

      // Requirement crosshair.
      Pen.Color := TColor($002020C0);
      MoveTo(XQ(QD), GY + 4);
      LineTo(XQ(QD), GY + GH);
      MoveTo(GX, YH(HD));
      LineTo(GX + GW, YH(HD));
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := TColor($002020C0);
      TextOut(XQ(QD) + 4, GY + 6, Format('出口要求 %.0f m³/h / %.0f m', [QD, HD]));

      // Pump cards at the bottom of the bitmap.
      for i := 0 to PUMP_N - 1 do
        begin
          px := 8 + i * (CARD_W + 4);
          r := Rect(px, CARD_Y, px + CARD_W, CARD_Y + CARD_H);
          if FPumps[i].On_ then Brush.Color := TColor($00EFF6E8) else Brush.Color := TColor($00F2F3F5);
          FillRect(r);
          if FPumps[i].On_ then FramePx2(FChart.Canvas, r, CL_ON, 2)
          else FramePx2(FChart.Canvas, r, TColor($00D0D4D8), 1);

          // On/off dot.
          if FPumps[i].On_ then Brush.Color := CL_ON else Brush.Color := TColor($00C0C4C8);
          Pen.Color := clWhite;
          Ellipse(px + 8, CARD_Y + 8, px + 24, CARD_Y + 24);
          if FPumps[i].On_ then
            begin
              Brush.Color := clWhite;
              Ellipse(px + 13, CARD_Y + 13, px + 19, CARD_Y + 19);
            end;

          Brush.Color := TColor($00F2F3F5);
          if FPumps[i].On_ then Brush.Color := TColor($00EFF6E8);
          Font.Size := 9;
          Font.Color := CL_INK;
          TextOut(px + 30, CARD_Y + 10, Copy(FPumps[i].Name, 1, 2));
          Font.Size := 7;
          Font.Color := CL_MUTE;
          TextOut(px + 30, CARD_Y + 26, Format('%.0fm / %d', [FPumps[i].H0, Round(FPumps[i].QOpt)]));
          TextOut(px + 8, CARD_Y + 44, IfThen(FPumps[i].On_, '运行', '停用'));
          if FPumps[i].On_ then
            begin
              Font.Size := 7;
              Font.Color := CL_GOOD;
              q := QatH(i, FH);
              TextOut(px + 8, CARD_Y + 60, Format('%.0f m³/h η%.0f%%', [q, EtaAt(i, q) * 100]));
            end;
        end;

      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(8, CARD_Y - 16, '点卡片开/停泵（六台并联）· 粗黑线 = 并联叠加 · 绿点 = 工作点');
    end;
  if imgChart <> nil then imgChart.Picture.Assign(FChart);
end;

procedure TLayaPumpForm.UpdateKpi;
var
  i: Integer;
  eff: Double;
begin
  lblV1.Caption := Format('%.0f m³/h', [FQ]);
  lblV2.Caption := Format('%.1f m', [FH]);
  lblV3.Caption := Format('%.1f kW', [FKW]);
  eff := 0;
  for i := 0 to PUMP_N - 1 do
    if FPumps[i].On_ then eff := Max(eff, EtaAt(i, QatH(i, FH)));
  lblV4.Caption := Format('%.0f %%（%.0f%%，%d 台运行）', [FEta, eff * 100, FOnCount]);
  lblV5.Caption := VerdictText;
  if MeetsDemand then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ ------------------------------------------------------------ interaction --- }

procedure TLayaPumpForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, px: Integer;
begin
  if Button <> mbLeft then Exit;
  if (Y < CARD_Y) or (Y > CARD_Y + CARD_H) then Exit;
  for i := 0 to PUMP_N - 1 do
    begin
      px := 8 + i * (CARD_W + 4);
      if (X >= px) and (X <= px + CARD_W) then
        begin
          FPumps[i].On_ := not FPumps[i].On_;
          Solve;
          LogLine(Format('toggle     : %s → %s，工作点 %.0f m³/h @ %.1f m，%.1f kW，效率 %.0f%%',
            [FPumps[i].Name, IfThen(FPumps[i].On_, '开', '停'), FQ, FH, FKW, FEta]));
          Render;
          UpdateKpi;
          Exit;
        end;
    end;
end;

procedure TLayaPumpForm.btnAutoClick(Sender: TObject);
begin
  AutoPick;
  Render;
  UpdateKpi;
  lblAdvice.Caption := '自动选泵：枚举 63 种组合，取满足出口要求的最小电耗。';
end;

procedure TLayaPumpForm.btnOffClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to PUMP_N - 1 do FPumps[i].On_ := False;
  Solve;
  Render;
  UpdateKpi;
  LogLine('all off    : 全停');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaPumpForm.AttachService;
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

procedure TLayaPumpForm.AttachWork;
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

procedure TLayaPumpForm.AttachDone;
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

procedure TLayaPumpForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaPumpForm.btnAdviceClick(Sender: TObject);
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
    'Pump station with %d parallel pumps. %d running. Duty point %.0f cubic metres per hour ' +
    'at %.1f metres head, %d pumps of 6. Shaft power %.1f kilowatts, system efficiency %.0f percent. ' +
    'Export requirement %.0f cubic metres per hour at %.0f metres. ' +
    'Question: keep, trim or add?',
    [PUMP_N, FOnCount, FQ, FH, PUMP_N, FKW, FEta, QD, HD]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the pump combination.');
  LayaChoiceOption(FQuestions.O['disposition'], 'keep', 'Keep this combination');
  LayaChoiceOption(FQuestions.O['disposition'], 'trim', 'Stop one pump and let the rest trim');
  LayaChoiceOption(FQuestions.O['disposition'], 'add', 'Start one more pump');

  LogLine(Format('advice     : local=%s（%.0f m³/h / %.1f kW / η %.0f%%）',
    [LocalKey, FQ, FKW, FEta]));
  lblAdvice.Caption := '（laya 正在看工作点…）';
  TLayaBusy.Show(Self, '正在判开几台泵…', '模型看流量、扬程与电耗');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaPumpForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaPumpForm.AdviceDone;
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
      '不一致 → 以曲线交点算出来的流量和电耗为准。' + LineEnding +
      '泵能开几台是供水调度的事，模型没看过管路特性。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaPumpForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('pumps_on|%d', [FOnCount]));
    sl.Add(Format('flow|%.0f', [FQ]));
    sl.Add(Format('head|%.1f', [FH]));
    sl.Add(Format('kw|%.1f', [FKW]));
    sl.Add(Format('sys_eta|%.0f', [FEta]));
    sl.Add(Format('demand_ok|%s', [BoolToStr(MeetsDemand, True)]));
    for i := 0 to PUMP_N - 1 do
      sl.Add(Format('pump|%s|%s|%.0f|%.0f', [FPumps[i].Name,
        BoolToStr(FPumps[i].On_, True), QatH(i, FH), EtaAt(i, QatH(i, FH)) * 100]));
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

procedure TLayaPumpForm.SaveScreenshot;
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

procedure TLayaPumpForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPumpForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      btnAutoClick(nil);
      Render;
      UpdateKpi;
      LogLine(Format('selftest   : %d 台运行，%.0f m³/h @ %.1f m，%.1f kW，系统效率 %.0f%%',
        [FOnCount, FQ, FH, FKW, FEta]));
      Update;
      Application.ProcessMessages;
      LayaAuditLayout(Self, FBaseName, 1040);
      SaveScreenshot;
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------- form --- }

procedure TLayaPumpForm.FormCreate(Sender: TObject);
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
  FSolved := False;
  FQ := 0;
  FH := 0;
  FKW := 0;
  FEta := 0;
  FOnCount := 0;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  LayoutAll;
  LoadPumps;
  Solve;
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

  LogLine('station    : 六台泵并联，出口要求 230 m³/h（系统曲线定扬程），管路 15 + 0.00037·Q²');
  LogLine(Format('start      : 开局开 3 台（P1/P3/P4）→ %.0f m³/h @ %.1f m，%.1f kW，η %.0f%%',
    [FQ, FH, FKW, FEta]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPumpForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaPumpForm.FormDestroy(Sender: TObject);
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

procedure TLayaPumpForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaPumpForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
