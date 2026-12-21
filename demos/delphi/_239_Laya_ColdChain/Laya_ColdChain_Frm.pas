unit Laya_ColdChain_Frm;
// ============================================================================
//  _239_Laya_ColdChain - 冷链断链：这一车还放不放行
//
//  行业痛点：疫苗/生物制品走 8 天冷链，途中冷机停过一次。温度记录仪每 10 分钟
//  一个点，QA 拿到这条曲线要做三个判断：MKT（平均动力学温度）有没有过 8 ℃、
//  等效货架期被吃掉多少、这车货是放行、待检还是拒收。三种口径各说各话的时候，
//  最容易被"平均温度才 6 ℃呀"骗过去 —— MKT 对高温段的权重远高于算术平均。
//
//  这台把记录仪曲线、MKT 标尺、货架期消耗摆在一屏，再把"断链严重程度 → MKT"
//  扫一遍，指出 8 ℃ 那条线落在哪一档。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.Generics.Collections,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  SHIP_H = 192.0;            // 8 天
  DT_H = 1.0 / 6.0;          // 10 分钟一个采样点
  NSAMP = 1152;              // 192 h / 10 min
  T_LO = 2.0; T_HI = 8.0;    // 允许温度带
  T_SET = 4.5;               // 冷机设定
  T_REF = 278.15;            // 参考温度 5 ℃（货架期基准）
  ACT_E = 83144.0;           // 活化能 J/mol（MKT 与 Arrhenius 同用）
  R_GAS = 8.314;
  BUDGET_H = 2160.0;         // 3 个月货架期预算
  NSCEN = 17;

type
  TLayaColdForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FChart: TBitmap;

    FTemp: array[0..NSAMP - 1] of Double;
    FScS, FScMkt, FScRem, FScOver: array[0..NSCEN - 1] of Double;
    FScene: Integer;
    FSev, FMkt, FRemain, FOverH, FMeanT, FMaxT, FPeakH: Double;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnOrig, btnBetter, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure BuildProfile(const Sev: Double);
    procedure ScanAll;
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
    function  LocalKey: string;
    function  VerdictText: string;
    function  ScPx(const i: Integer): Integer;
    function  ScFromPx(const X: Integer): Integer;
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnOrigClick(Sender: TObject);
    procedure btnBetterClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaColdForm: TLayaColdForm;

implementation

{$R *.dfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function Lcg01b(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFFFF) / 16777216.0;
end;

// 一条记录仪曲线：冷机周期波动 + 第 84 h 起的一次断链（时长随严重程度放大）
procedure TLayaColdForm.BuildProfile(const Sev: Double);
var
  i: Integer;
  t, dur, tau, target, lag, base, sum, cons, over, mx, mn: Double;
  rnd: Cardinal;
  tk: Double;
begin
  dur := 12.0 + 36.0 * Sev;        // 断链时长：12 h + 36 h × 严重度
  rnd := 20261209;
  lag := T_SET;
  sum := 0; cons := 0; over := 0; mx := -99; mn := 99; FPeakH := 0;
  for i := 0 to NSAMP - 1 do
    begin
      t := i * DT_H;
      base := T_SET + 1.0 * Sin(2 * Pi * t / 1.5) + 0.25 * (Lcg01b(rnd) - 0.5);
      // 断链：温度朝 4.5 + 10 走，上升快、回冷慢
      if (t >= 84.0) and (t <= 84.0 + dur) then
        begin
          target := T_SET + 9.0;    // 断链峰值 13.5 ℃：冷机停机 + 开门取货的量级
          tau := 0.6;
          FPeakH := FPeakH + DT_H;
        end
      else
        begin
          target := base;
          tau := 2.0;
          if (t > 84.0 + dur) and (t < 84.0 + dur + 1.0) then FPeakH := FPeakH;
        end;
      lag := lag + (target - lag) * (1 - Exp(-DT_H / tau));
      FTemp[i] := lag + 0.15 * (Lcg01b(rnd) - 0.5);
      if FTemp[i] > mx then mx := FTemp[i];
      if FTemp[i] < mn then mn := FTemp[i];
      if FTemp[i] > T_HI then over := over + DT_H;
      tk := FTemp[i] + 273.15;
      sum := sum + Exp(-ACT_E / (R_GAS * tk));
      cons := cons + DT_H * Exp(-ACT_E / R_GAS * (1 / tk - 1 / T_REF));
    end;
  FSev := Sev;
  FMaxT := mx;
  // 平均温度（会被短时高温稀释，正是要对照的那个"骗人"口径）
  FMeanT := 0;
  for i := 0 to NSAMP - 1 do FMeanT := FMeanT + FTemp[i];
  FMeanT := FMeanT / NSAMP;
  // MKT = −(ΔH/R) / ln(mean exp(−ΔH/(R·T)))，恒温时退化成 T 本身；波动时高于算术平均
  FMkt := -(ACT_E / R_GAS) / Ln(sum / NSAMP) - 273.15;
  FRemain := (BUDGET_H - cons) / BUDGET_H * 100;
  FOverH := over;
end;

procedure TLayaColdForm.ScanAll;
var
  i: Integer;
begin
  for i := 0 to NSCEN - 1 do
    begin
      BuildProfile(FScS[i]);
      FScMkt[i] := FMkt;
      FScRem[i] := FRemain;
      FScOver[i] := FOverH;
    end;
  BuildProfile(FScS[FScene]);
end;

function TLayaColdForm.LocalKey: string;
begin
  if (FMkt <= 7.5) and (FRemain >= 85) then Result := 'ship'
  else if (FMkt <= 8.0) and (FRemain >= 70) then Result := 'hold'
  else Result := 'reject';
end;

function TLayaColdForm.VerdictText: string;
begin
  if FMkt <= 7.5 then
    Result := Format('MKT %.2f ℃、货架期剩 %.0f%%：可以放行（MKT 未过 7.5 ℃ 的内部线）', [FMkt, FRemain])
  else if FMkt <= 8.0 then
    Result := Format('MKT %.2f ℃ 已贴 8 ℃、货架期剩 %.0f%%：先待检，别急着放行', [FMkt, FRemain])
  else
    Result := Format('MKT %.2f ℃ 过 8 ℃、货架期剩 %.0f%%（超温 %.0f h）：按拒收走', [FMkt, FRemain, FOverH]);
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaColdForm.Render;
var
  cv: TCanvas;
  i, x, y, x0, x1, y0, y1, y2, bx, by, bw: Integer;
  t, v: Double;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '冷链断链 —— 平均温度骗人，MKT 不骗');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 30, Format('8 天 · 10 分钟一点 · 共 %d 点；断链 %.0f h，峰 %.1f ℃；当前严重度 %.2f',
    [NSAMP, FPeakH, FMaxT, FSev]));

  // ---------------- 上：记录仪曲线 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 54, '温度记录仪（灰带 = 允许 2–8 ℃）');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 60; x1 := 608; y0 := 80; y1 := 250;
  // 温度 −2..20 ℃ 映射
  y1 := 250;
  // 允许带
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00EEF2EE;
  cv.FillRect(Rect(x0, y1 - Round((T_HI + 2) / 22 * (y1 - y0)), x1, y1 - Round((T_LO + 2) / 22 * (y1 - y0))));
  cv.Brush.Style := bsClear;

  cv.Pen.Color := $00E4E4E4;
  for i := 0 to 4 do
    begin
      v := -2 + i * 5.5;               // -2 / 3.5 / 9 / 14.5 / 20
      y := y1 - Round((v + 2) / 22 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(30, y - 7, Format('%.0f', [v]));
    end;
  cv.Pen.Color := $00C05050;
  y := y1 - Round((T_HI + 2) / 22 * (y1 - y0));
  cv.MoveTo(x0, y); cv.LineTo(x1, y);
  cv.Font.Color := $00C05050;
  cv.TextOut(x1 - 46, y - 15, '8 ℃');

  // 曲线
  cv.Pen.Color := $00304070; cv.Pen.Width := 1;
  for i := 0 to NSAMP - 1 do
    begin
      x := x0 + Round(i / (NSAMP - 1) * (x1 - x0));
      y := y1 - Round((Max(-2, Min(20, FTemp[i])) + 2) / 22 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  // 超温段叠一层红
  cv.Pen.Color := $003030C0; cv.Pen.Width := 2;
  for i := 0 to NSAMP - 1 do
    if FTemp[i] > T_HI then
      begin
        x := x0 + Round(i / (NSAMP - 1) * (x1 - x0));
        y := y1 - Round((Min(20, FTemp[i]) + 2) / 22 * (y1 - y0));
        cv.MoveTo(x, y); cv.LineTo(x + 1, y);
      end;
  cv.Pen.Width := 1;
  cv.Font.Color := $00808080;
  for i := 0 to 8 do
    begin
      x := x0 + Round(i / 8 * (x1 - x0));
      cv.TextOut(x - 4, y1 + 4, IntToStr(i));
    end;
  cv.TextOut(x1 - 30, y1 + 16, '天');
  cv.TextOut(x0, y1 + 16, '0');

  // ---------------- 中：MKT 标尺 + 货架期 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 292, 'MKT 标尺（0–12 ℃）与货架期消耗');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 96; x1 := 560; y := 320;
  // 三段色带
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00E8F0E8;
  cv.FillRect(Rect(x0, y, x0 + Round(7.5 / 12 * (x1 - x0)), y + 18));
  cv.Brush.Color := $00E8F0F8;
  cv.FillRect(Rect(x0 + Round(7.5 / 12 * (x1 - x0)), y, x0 + Round(8.0 / 12 * (x1 - x0)), y + 18));
  cv.Brush.Color := $00E8E8F8;
  cv.FillRect(Rect(x0 + Round(8.0 / 12 * (x1 - x0)), y, x1, y + 18));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := $00C0C0C0;
  FramePx(cv, Rect(x0, y, x1, y + 18), $00C8C8C8, 1);

  for i := 0 to 4 do
    begin
      bx := x0 + Round(i * 3 / 12 * (x1 - x0));
      cv.Pen.Color := $00B0B0B0;
      cv.MoveTo(bx, y + 18); cv.LineTo(bx, y + 22);
      cv.Font.Color := $00808080;
      cv.TextOut(bx - 6, y + 22, IntToStr(i * 3));
    end;

  bx := x0 + Round(Min(12.0, Max(0.0, FMkt)) / 12 * (x1 - x0));
  cv.Pen.Color := $003030C0; cv.Pen.Width := 2;
  cv.MoveTo(bx, y - 6); cv.LineTo(bx, y + 22);
  cv.Pen.Width := 1;
  cv.Brush.Color := $003030C0; cv.Brush.Style := bsSolid;
  cv.Polygon([Point(bx - 5, y - 6), Point(bx + 5, y - 6), Point(bx, y)]);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $003030C0;
  cv.TextOut(x1 - 96, y - 16, Format('MKT %.2f ℃', [FMkt]));
  cv.Font.Color := $00808080;
  cv.TextOut(20, y + 2, 'MKT ℃');
  cv.TextOut(x0 - 6, y + 36, '放行');
  cv.TextOut(x0 + Round(7.55 / 12 * (x1 - x0)) - 12, y + 36, '待检');
  cv.TextOut(x0 + Round(8.3 / 12 * (x1 - x0)), y + 36, '拒收');

  // 货架期条
  y2 := 372;
  cv.Font.Color := $00808080;
  cv.TextOut(20, y2 + 2, '货架期');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00ECECEC;
  cv.FillRect(Rect(x0, y2, x1, y2 + 16));
  bw := Round(Min(100.0, Max(0.0, FRemain)) / 100 * (x1 - x0));
  cv.Brush.Color := $00408050;
  cv.FillRect(Rect(x0, y2, x0 + bw, y2 + 16));
  cv.Brush.Style := bsClear;
  cv.Font.Color := $002B2B2B;
  if bw > 240 then
    begin
      cv.Font.Color := clWhite;
      cv.TextOut(x0 + 8, y2 + 1, Format('剩 %.0f%%  ·  已耗 %.0f h / %.0f h', [FRemain, (100 - FRemain) / 100 * BUDGET_H, BUDGET_H]));
      cv.Font.Color := $002B2B2B;
    end
  else
    cv.TextOut(x0 + bw + 8, y2 + 1, Format('剩 %.0f%%', [FRemain]));

  // ---------------- 下：严重度 → MKT ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 408, '断链严重度 → MKT（拖这条线改断链时长）');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 76; x1 := 596; y0 := 432; y1 := 508;
  cv.Pen.Color := $00ECECEC;
  for i := 0 to 3 do
    begin
      v := 4 + i * 2;                 // 4 / 6 / 8 / 10
      y := y1 - Round((v - 4) / 6 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(46, y - 7, Format('%.0f', [v]));
    end;
  cv.Pen.Color := $00C05050; cv.Pen.Width := 2;
  y := y1 - Round((8.0 - 4) / 6 * (y1 - y0));
  cv.MoveTo(x0, y); cv.LineTo(x1, y);
  cv.Pen.Width := 1;
  cv.Font.Color := $00C05050;
  cv.TextOut(x1 - 60, y - 16, 'MKT 8 ℃');

  cv.Pen.Color := $003030B0; cv.Pen.Width := 2;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((Max(4, Min(10, FScMkt[i])) - 4) / 6 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((Max(4, Min(10, FScMkt[i])) - 4) / 6 * (y1 - y0));
      cv.Brush.Color := $003030B0; cv.Brush.Style := bsSolid;
      cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
      cv.Brush.Style := bsClear;
    end;
  x := ScPx(FScene);
  cv.Pen.Color := $002020C0; cv.Pen.Width := 2;
  cv.MoveTo(x, y0); cv.LineTo(x, y1);
  cv.Pen.Width := 1;
  cv.Font.Color := $002020C0;
  cv.TextOut(Min(Max(x - 24, x0), x1 - 50), y1 + 4, Format('%.2f', [FSev]));

  cv.Font.Color := $00808080;
  cv.TextOut(x0 - 34, y1 + 4, '0.40');
  cv.TextOut(x1 - 22, y1 + 4, '2.00');
  cv.TextOut(x0 + 180, y1 + 4, '严重度（1.0 = 48 h 断链，峰值 13.5 ℃）');

  if imgBoard <> nil then imgBoard.Picture.Assign(FChart);
end;

procedure TLayaColdForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f ℃', [FMkt]);
  lblV1.Font.Color := IfThen(FMkt > 8.0, TColor($003030C0), IfThen(FMkt > 7.5, TColor($00408030), TColor($00207A40)));
  lblV2.Caption := Format('%.1f ℃', [FMeanT]);
  lblV3.Caption := Format('%.0f h', [FOverH]);
  lblV4.Caption := Format('%.0f%%', [FRemain]);
  lblV4.Font.Color := IfThen(FRemain < 70, TColor($003030C0), TColor($002B2B2B));
end;

procedure TLayaColdForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('severity|%.2f', [FSev]));
    sl.Add(Format('mkt_c|%.2f', [FMkt]));
    sl.Add(Format('mean_c|%.2f', [FMeanT]));
    sl.Add(Format('peak_c|%.1f', [FMaxT]));
    sl.Add(Format('over_h|%.1f', [FOverH]));
    sl.Add(Format('shelf_left_pct|%.1f', [FRemain]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaColdForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

function TLayaColdForm.ScPx(const i: Integer): Integer;
begin
  Result := 76 + Round(i / (NSCEN - 1) * 520);
end;

function TLayaColdForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 76) / 520 * (NSCEN - 1));
  if i < 0 then i := 0;
  if i > NSCEN - 1 then i := NSCEN - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaColdForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 426) or (Y > 516) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaColdForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  BuildProfile(FScS[i]);
  Render;
  UpdateKpi;
end;

procedure TLayaColdForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（断链时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('severity  : %.2f → MKT %.2f ℃，平均 %.2f ℃，超温 %.0f h，货架期剩 %.0f%%（本机 %s）',
    [FSev, FMkt, FMeanT, FOverH, FRemain, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaColdForm.btnOrigClick(Sender: TObject);
begin
  FScene := 4;                       // 0.80
  BuildProfile(FScS[FScene]);
  Render; UpdateKpi;
  lblAdvice.Caption := '（断链时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 原方案 %.2f → MKT %.2f ℃，货架期剩 %.0f%%', [FSev, FMkt, FRemain]));
  SaveStatsCsv;
end;

procedure TLayaColdForm.btnBetterClick(Sender: TObject);
begin
  FScene := 0;
  BuildProfile(FScS[FScene]);
  Render; UpdateKpi;
  lblAdvice.Caption := '（断链时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 加固保温 %.2f → MKT %.2f ℃，货架期剩 %.0f%%', [FSev, FMkt, FRemain]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaColdForm.AttachService;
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

procedure TLayaColdForm.AttachWork;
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

procedure TLayaColdForm.AttachDone;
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

procedure TLayaColdForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaColdForm.btnAdviceClick(Sender: TObject);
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
    'A vaccine shipment travelled 8 days with a logger sampling every 10 minutes. ' +
    'Allowed band is 2 to 8 degrees C. There was one refrigeration failure lasting %.0f hours ' +
    'with peak %.1f degrees C, so %.0f hours were above 8 C. ' +
    'Mean temperature is %.2f C but the mean kinetic temperature is %.2f C; ' +
    'the shelf life budget of %.0f hours is consumed down to %.0f percent remaining. ' +
    'Company rule: release if MKT is at or below 7.5 C and shelf life above 85 percent; ' +
    'hold if MKT is at or below 8.0 C and shelf life above 70 percent; otherwise reject. ' +
    'Question: release, hold for testing, or reject?',
    [FPeakH, FMaxT, FOverH, FMeanT, FMkt, BUDGET_H, FRemain]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare MKT with 7.5 and 8.0 C and shelf life with 85 and 70 percent. Answer ship, hold or reject.');
  LayaChoiceOption(FQuestions.O['move'], 'ship', 'Release the shipment');
  LayaChoiceOption(FQuestions.O['move'], 'hold', 'Hold for testing');
  LayaChoiceOption(FQuestions.O['move'], 'reject', 'Reject the shipment');

  LogLine(Format('advice     : 本机 %s（MKT %.2f ℃，剩 %.0f%%）', [LocalKey, FMkt, FRemain]));
  lblAdvice.Caption := '（laya 正在看记录仪曲线…）';
  TLayaBusy.Show(Self, '正在判放行口径…', '模型看 MKT，本机重算货架期');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaColdForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaColdForm.AdviceDone;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以 MKT 与货架期为准：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaColdForm.BuildUi;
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
      Caption := '冷链 · 断链后放不放行';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1006; AutoSize := False;
      Caption := '用途：疫苗冷链 8 天、10 分钟一个点，中途冷机停过一次。平均温度才 5 ℃ 出头，' +
        'MKT 却已经贴到 8 ℃ —— 这台把记录仪曲线、MKT 标尺、货架期消耗摆一起，回答"放行、待检还是拒收"。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1006; AutoSize := False;
      Caption := '操作：① 在底部"严重度 → MKT"曲线上左右拖改断链时长 → 曲线、MKT 标尺、货架期一起变 → ' +
        '②【原方案】【加固保温】对比两档 → ③ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1006; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 724; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '记录仪 / MKT 标尺 / 严重度曲线';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := BoardMouseDown;
      OnMouseMove := BoardMouseMove;
      OnMouseUp := BoardMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := 'MKT'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 148; Top := 8; Caption := '算术平均'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 148; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $00808080; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '累计超温'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 148; Top := 74; Caption := '货架期剩余'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 148; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnOrig := TButton.Create(Self);
  with btnOrig do begin Parent := pnlRight; Left := 16; Top := 140; Width := 132; Height := 28; Caption := '原方案（×1.0）'; OnClick := btnOrigClick; Font.Size := 9; end;
  btnBetter := TButton.Create(Self);
  with btnBetter do begin Parent := pnlRight; Left := 154; Top := 140; Width := 132; Height := 28; Caption := '加固保温（0.40）'; OnClick := btnBetterClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 174; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 174; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 212; Width := 282; Height := 92; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"放行 / 待检 / 拒收"；MKT 与货架期由本机按记录仪重算）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 312; Width := 282; Height := 296; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '8 天 / 192 h，10 分钟一点共 1152 点；允许 2–8 ℃，冷机设定 4.5 ℃。' + sLineBreak + sLineBreak +
        'MKT 用 Arrhenius 加权：MKT = (ΔH/R) / ln(mean exp(−ΔH/(R·T)))，' +
        'ΔH = 83.144 kJ/mol。它对高温段的权重远高于算术平均，' +
        '所以"平均 5 ℃"和"能放行"不是一回事。' + sLineBreak + sLineBreak +
        '货架期：以 5 ℃ 为基准的 Arrhenius 消耗率，预算 2160 h；' +
        '13.5 ℃ 时约 2.4 倍，断链一天等于正常放两天半。' + sLineBreak + sLineBreak +
        '7.5 是内部收紧线，8.0 是法规线。' + sLineBreak + sLineBreak +
        '现实里还要看稳定性数据、偏差单、客户合同，这里只演一条链：记录仪 → 两个口径 → 一个决定。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;
end;

procedure TLayaColdForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaColdForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaColdForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '冷链 · 断链后放不放行（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  for i := 0 to NSCEN - 1 do
    FScS[i] := 0.40 + i * 0.10;   // 0.40 .. 2.00，0.1 一档：7.5–8.5 ℃ 那段过渡带要能落在格子上

  FScene := 4;                       // 0.80
  BuildProfile(FScS[FScene]);
  ScanAll;
  BuildProfile(FScS[FScene]);
  FLog.Write_('step       : profile+scan ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : 严重度 %.2f → MKT %.2f ℃，平均 %.2f ℃，超温 %.0f h，货架期剩 %.0f%%，本机 %s',
    [FSev, FMkt, FMeanT, FOverH, FRemain, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaColdForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FScene := 0;
        BuildProfile(FScS[0]);
        LogLine(Format('selftest  : 加固 %.2f → MKT %.2f ℃，剩 %.0f%%', [FSev, FMkt, FRemain]));
        FScene := NSCEN - 1;
        BuildProfile(FScS[FScene]);
        LogLine(Format('selftest  : 最重 %.2f → MKT %.2f ℃，超温 %.0f h，剩 %.0f%%', [FSev, FMkt, FOverH, FRemain]));
  FScene := 4;                       // 0.80
        BuildProfile(FScS[FScene]);
        LogLine(Format('selftest  : 默认 %.2f → MKT %.2f ℃，剩 %.0f%%', [FSev, FMkt, FRemain]));
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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

procedure TLayaColdForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaColdForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

end.
