unit Laya_PumpMix_Frm;
// ============================================================================
//  _221_Laya_PumpMix - 泵房 · 开哪几台泵最省电（VCL）
//
//  Why this demo exists: 水厂/换热站一组六台泵并联供水，出口要 230 m³/h（扬程由管路特性定）。
//  老师傅靠"多开一台保险"，结果泵长期在低效区打转，电费比水费还贵。
//  这里把六台泵的 H-Q 曲线、并联叠加曲线、管路特性曲线画在一张图上：
//  点卡片开关泵，工作点（曲线交点）当场移动，落到哪台泵的高效区、
//  总电耗多少、够不够 230 m³/h，一眼看得见。
//
//  Files next to the exe:
//      _221_Laya_PumpMix_service.json
//      _221_Laya_PumpMix_run.log
//      _221_Laya_PumpMix_stats.csv
//      _221_Laya_PumpMix_screen.png
//
//  Command line: -selftest  自动选泵、出图、截图、退出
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
  PW = 640; PH = 470;
  GX = 62; GY = 40; GW = 540; GH = 300;     // H-Q 图区
  QMAX = 420.0;                              // m³/h
  HMAX = 60.0;                               // m
  PUMP_N = 6;
  CARD_Y = 372; CARD_W = 100; CARD_H = 82;
  HS0 = 15.0; KS = 0.00037;                  // 管路特性 H = HS0 + KS·Q²
  QD = 230.0; HD = 38.0;                     // 出口要求

type
  TPump = record
    Name: string;
    H0: Double;        // 关死扬程
    A: Double;         // H = H0 − A·Q²
    QOpt: Double;      // 高效点流量
    EtaMax: Double;
    On_: Boolean;
  end;

  TLayaPumpForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    FQ, FH, FKW, FEta: Double;         // 工作点
    FSolved: Boolean;
    FOnCount: Integer;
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
    imgChart: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnAuto, btnOff, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure LoadPumps;
    function  QatH(const i: Integer; const H: Double): Double;
    function  EtaAt(const i: Integer; const Q: Double): Double;
    function  SysQ(const H: Double): Double;
    function  CombinedQ(const H: Double): Double;
    procedure Solve;
    procedure AutoPick;
    function  MeetsDemand: Boolean;
    function  LocalKey: string;
    function  VerdictText: string;
    function  XQ(const q: Double): Integer;
    function  YH(const h: Double): Integer;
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
  end;

var
  LayaPumpForm: TLayaPumpForm;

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
  CL_ON = $0080A040;
  CL_OFF = $00C8CCD2;

procedure FramePx2(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ --------------------------------------------------------------- 水力 --- }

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
  FQ := 0; FH := 0; FKW := 0; FEta := 0;
  FOnCount := 0;
  for k := 0 to PUMP_N - 1 do
    if FPumps[k].On_ then Inc(FOnCount);
  if FOnCount = 0 then Exit;

  lo := HS0 + 0.01; hi := HMAX;
  // 在 [HS0, max H0] 上找 CombinedQ(H) − SysQ(H) 的零点（单调）
  for k := 1 to 60 do
    begin
      mid := (lo + hi) / 2;
      f := CombinedQ(mid) - SysQ(mid);
      if f > 0 then lo := mid else hi := mid;
    end;
  FH := (lo + hi) / 2;
  FQ := SysQ(FH);
  FSolved := True;

  // 每台泵在交点扬程下的流量与功率
  for k := 0 to PUMP_N - 1 do
    if FPumps[k].On_ then
      begin
        FKW := FKW + 0.002725 * QatH(k, FH) * FH / EtaAt(k, QatH(k, FH));
      end;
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
  begin
    FPumps[i].On_ := False;
  end;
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
  best := 0; bestKw := 1E9;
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
  q := FQ; h := FH; kw := FKW; eta := FEta;
  LogLine(Format('            : %.0f m³/h @ %.1f m，%.1f kW，效率 %.0f%%', [q, h, kw, eta]));
end;

{ ------------------------------------------------------------------ 画 --- }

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
  col: TColor;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite; Brush.Style := bsSolid;
      FillRect(Rect(0, 0, PW, PH));
      Font.Name := 'Microsoft YaHei UI';

      // 网格
      Pen.Color := CL_GRID; Pen.Width := 1;
      q := 0;
      while q <= QMAX do
        begin
          x := XQ(q);
          MoveTo(x, GY); LineTo(x, GY + GH);
          if (Round(q) mod 100) = 0 then
            begin
              Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
              TextOut(x - 12, GY + GH + 4, Format('%.0f', [q]));
            end;
          q := q + 50;
        end;
      h := 0;
      while h <= HMAX do
        begin
          y := YH(h);
          MoveTo(GX, y); LineTo(GX + GW, y);
          if (Round(h) mod 10) = 0 then
            begin
              Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
              TextOut(GX - 24, y - 7, Format('%.0f', [h]));
            end;
          h := h + 10;
        end;
      Pen.Color := $00808890;
      MoveTo(GX, GY); LineTo(GX, GY + GH); LineTo(GX + GW, GY + GH);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(GX + GW - 76, GY + GH + 18, '流量 m³/h');
      TextOut(6, GY - 18, '扬程 m');

      // 管路特性（虚线）
      Pen.Color := $00905A50;
      q := 0;
      while q <= QMAX do
        begin
          h := HS0 + KS * q * q;
          if h <= HMAX then
            begin
              x := XQ(q); y := YH(h);
              if (Round(q) mod 10) = 0 then
                begin
                  MoveTo(x, y); LineTo(Min(x + 5, GX + GW), y);
                end;
            end;
          q := q + 5;
        end;
      Brush.Color := clWhite; Font.Size := 8; Font.Color := $00905A50;
      TextOut(XQ(300) + 4, YH(HS0 + KS * 300 * 300) - 16, '管路特性');

      // 各泵曲线（关着的画淡灰）
      for i := 0 to PUMP_N - 1 do
        begin
          if FPumps[i].On_ then
            begin
              if i mod 3 = 0 then Pen.Color := $00C07A30
              else if i mod 3 = 1 then Pen.Color := $0050A070
              else Pen.Color := $005070B0;
              Pen.Width := 2;
            end
          else
            begin
              Pen.Color := $00D8DCE0;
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
          // 泵名贴在曲线中段（0.55·H0 处），避免在零点挤成一团
          q := Sqrt(FPumps[i].H0 * 0.45 / FPumps[i].A);
          if q < QMAX then
            begin
              h := FPumps[i].H0 - FPumps[i].A * q * q;
              Brush.Color := clWhite;
              if FPumps[i].On_ then Font.Color := CL_INK else Font.Color := $00C0C4C8;
              Font.Size := 7;
              TextOut(XQ(q) + 3, YH(h) - 14 + (i mod 2) * 13, Copy(FPumps[i].Name, 1, 2));
            end;
        end;

      // 并联叠加曲线（粗）
      if FOnCount > 0 then
        begin
          Pen.Color := $00303030; Pen.Width := 3;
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

      // 工作点
      if FSolved and (FQ > 0) then
        begin
          x := XQ(FQ); y := YH(FH);
          Brush.Color := CL_GOOD; Pen.Color := clWhite; Pen.Width := 2;
          Ellipse(x - 5, y - 5, x + 5, y + 5);
          Pen.Width := 1;
          Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_GOOD;
          TextOut(x + 8, y - 20, Format('%.0f m³/h · %.1f m · %.1f kW', [FQ, FH, FKW]));
        end;

      // 需求十字
      Pen.Color := $002020C0;
      MoveTo(XQ(QD), GY + 4); LineTo(XQ(QD), GY + GH);
      MoveTo(GX, YH(HD)); LineTo(GX + GW, YH(HD));
      Brush.Color := clWhite; Font.Size := 8; Font.Color := $002020C0;
      TextOut(XQ(QD) + 4, GY + 6, Format('出口要求 %.0f m³/h / %.0f m', [QD, HD]));

      // 泵卡片
      for i := 0 to PUMP_N - 1 do
        begin
          px := 8 + i * (CARD_W + 4);
          r := Rect(px, CARD_Y, px + CARD_W, CARD_Y + CARD_H);
          if FPumps[i].On_ then Brush.Color := $00EFF6E8 else Brush.Color := $00F2F3F5;
          FillRect(r);
          if FPumps[i].On_ then FramePx2(FChart.Canvas, r, CL_ON, 2)
          else FramePx2(FChart.Canvas, r, $00D0D4D8, 1);

          // 开关圆点
          if FPumps[i].On_ then Brush.Color := CL_ON else Brush.Color := $00C0C4C8;
          Pen.Color := clWhite;
          Ellipse(px + 8, CARD_Y + 8, px + 24, CARD_Y + 24);
          if FPumps[i].On_ then
            begin
              Brush.Color := clWhite;
              Ellipse(px + 13, CARD_Y + 13, px + 19, CARD_Y + 19);
            end;

          Brush.Color := $00F2F3F5;
          if FPumps[i].On_ then Brush.Color := $00EFF6E8;
          Font.Size := 9; Font.Color := CL_INK;
          TextOut(px + 30, CARD_Y + 10, Copy(FPumps[i].Name, 1, 2));
          Font.Size := 7; Font.Color := CL_MUTE;
          TextOut(px + 30, CARD_Y + 26, Format('%.0fm / %d', [FPumps[i].H0, Round(FPumps[i].QOpt)]));
          TextOut(px + 8, CARD_Y + 44, IfThen(FPumps[i].On_, '运行', '停用'));
          if FPumps[i].On_ then
            begin
              Font.Size := 7; Font.Color := CL_GOOD;
              q := QatH(i, FH);
              TextOut(px + 8, CARD_Y + 60, Format('%.0f m³/h η%.0f%%', [q, EtaAt(i, q) * 100]));
            end;
        end;

      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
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

{ --------------------------------------------------------------- 交互 --- }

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

procedure TLayaPumpForm.AttachDone;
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

procedure TLayaPumpForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
      '不一致 → 以曲线交点算出来的流量和电耗为准。' + sLineBreak +
      '泵能开几台是供水调度的事，模型没看过管路特性。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaPumpForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaPumpForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPumpForm.TimerTick(Sender: TObject);
begin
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
      Sleep(120);
      Update;
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaPumpForm.BuildUi;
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
      Caption := '泵房 · 开哪几台泵最省电';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1020; Height := 20; AutoSize := False;
      Caption := '用途：六台泵并联供水，出口要 230 m³/h（扬程由管路特性定）。多开一台图保险，泵就在低效区空转——电费比水费贵。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1020; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点底部泵卡片开/停（曲线与工作点实时变）→ ② 看工作点是否越过蓝色需求十字 → ③ 点【自动选泵】枚举 63 种组合取最省电的一版 → ④ 点 laya 判开几台';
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
      Caption := '六台泵的 H-Q 曲线 / 并联叠加 / 管路特性 / 工作点';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgChart := TImage.Create(Self);
  with imgChart do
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '出口流量'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '出口扬程'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '总电耗（轴功率）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 130; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 162; Caption := '系统效率 / 最高单泵效率'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 180; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 216; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 234; Width := 282; Height := 48; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 16; Top := 292; Width := 130; Height := 30;
      Caption := '自动选泵'; OnClick := btnAutoClick; Font.Size := 9;
    end;
  btnOff := TButton.Create(Self);
  with btnOff do
    begin
      Parent := pnlRight; Left := 154; Top := 292; Width := 130; Height := 30;
      Caption := '全停'; OnClick := btnOffClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 328; Width := 268; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 364; Width := 268; Height := 30;
      Caption := '让 laya 判开几台'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 402; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，开几台看曲线交点与电耗）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 486; Width := 282; Height := 110; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：单泵 H = H0 − A·Q²；并联按同扬程流量相加；管路 H = 15 + 0.00037·Q²；' +
        '工作点 = 并联曲线与管路特性的交点。轴功率 = 0.002725·Q·H / η（Q m³/h、H m、η 小数）。' +
        '效率曲线 η = ηmax·(1 − ((Q−Qopt)/(0.75·Qopt))²)。系统效率 = 0.002725·Q·H / ΣP。' +
        '满足 230 m³/h 才算够；系统效率 < 55% 判"够但费电"。';
    end;
end;

procedure TLayaPumpForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaPumpForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaPumpForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FSolved := False; FQ := 0; FH := 0; FKW := 0; FEta := 0; FOnCount := 0;

  Caption := '泵房 · 开哪几台泵最省电（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildUi;
  LoadPumps;
  Solve;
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

  LogLine('station    : 六台泵并联，出口要求 230 m³/h（系统曲线定扬程），管路 15 + 0.00037·Q²');
  LogLine(Format('start      : 开局开 3 台（P1/P3/P4）→ %.0f m³/h @ %.1f m，%.1f kW，η %.0f%%',
    [FQ, FH, FKW, FEta]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPumpForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaPumpForm.FormDestroy(Sender: TObject);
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
