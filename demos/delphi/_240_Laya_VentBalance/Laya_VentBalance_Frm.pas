unit Laya_VentBalance_Frm;
// ============================================================================
//  _240_Laya_VentBalance - 矿井风网按需分风：一道风窗换来什么
//
//  行业痛点：矿井（或地铁隧道）通风机一天到晚在吹，两个采区按规程要 58 : 42
//  分风，可自然分风总是往阻力小的那一路跑。想让富余那一路少吹、缺的那一路多吹，
//  只能在富余侧加风窗（调节风窗）——增加阻力，总风量随之下降，风机工况点左移。
//  值不值？这台把风网、风机曲线、分风比、电功率放在一屏算给你看。
//
//  算法：节点压力法。q = sign(ΔH)·sqrt(|ΔH|/R)，节点流量守恒，风机按
//  H = H0 − k·Q² 迭代到工况点；风窗只改二采区支路阻力。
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
  NS = 21;                    // 风窗倍率 1.0 .. 3.0，0.1 一档
  R_MAIN = 0.12;              // 主进风
  R_D1 = 1.40;  R_R1 = 0.35;  // 一采区 + 其回风
  R_D2 = 1.20;  R_R2 = 0.45;  // 二采区 + 其回风（风窗加在这条上）
  FAN_H0 = 2600.0;            // 风机零流量压头 Pa
  FAN_K = 0.35;               // 风机内阻系数
  FAN_ETA = 0.75;             // 风机效率
  TARGET1 = 58.0;             // 一采区按需风量占比 %
  TARGET_TOL = 1.5;           // 允许偏差 %

type
  TLayaVentForm = class(TForm)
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

    FScM, FScS1, FScQ, FScKW: array[0..NS - 1] of Double;
    FScene: Integer;
    FMult, FQt, FQ1, FQ2, FHf, FKW, FSplit: Double;
    FNatQ, FNatS1, FNatKW: Double;      // 不调风窗的自然分风
    FNeedMult: Double;                  // 达到按需分风需要的倍率
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnFree, btnBalance, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure SolveFor(const Mult: Double; var Qt, Q1, Q2, Hf, KW: Double);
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
    procedure btnFreeClick(Sender: TObject);
    procedure btnBalanceClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaVentForm: TLayaVentForm;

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

// 节点压力法：给定风窗倍率，迭代到风机工况点
procedure TLayaVentForm.SolveFor(const Mult: Double; var Qt, Q1, Q2, Hf, KW: Double);
var
  R13, H0, H1, qa, qb, hh: Double;
  it, k: Integer;
  tmp: Double;
begin
  R13 := R_D2 * Max(1.0, Mult);
  H0 := 1500.0;
  qa := 0; qb := 0; H1 := H0;
  for it := 1 to 600 do
    begin
      // 内层：节点 1 的压力，使 主进风 = 两个采区之和
      for k := 1 to 60 do
        begin
          qa := Sqrt(Max(0.0, H1) / (R_D1 + R_R1));
          qb := Sqrt(Max(0.0, H1) / (R13 + R_R2));
          hh := H0 - R_MAIN * Sqr(qa + qb);
          if hh < 0 then hh := 0;
          H1 := H1 * 0.5 + 0.5 * hh;
        end;
      qa := Sqrt(Max(0.0, H1) / (R_D1 + R_R1));
      qb := Sqrt(Max(0.0, H1) / (R13 + R_R2));
      Qt := qa + qb;
      Hf := FAN_H0 - FAN_K * Sqr(Qt);
      if Hf < 300 then Hf := 300;
      // 外层层：风机工况点
      H0 := H0 * 0.5 + 0.5 * Hf;
    end;
  Q1 := qa;
  Q2 := qb;
  KW := Qt * Hf / FAN_ETA / 1000.0;
end;

procedure TLayaVentForm.ScanAll;
var
  i: Integer;
  q, q1, q2, h, kw: Double;
begin
  for i := 0 to NS - 1 do
    begin
      SolveFor(1.0 + i * 0.1, q, q1, q2, h, kw);
      FScM[i] := 1.0 + i * 0.1;
      FScS1[i] := q1 / Max(0.001, q) * 100;
      FScQ[i] := q;
      FScKW[i] := kw;
    end;
  SolveFor(1.0, FNatQ, FQ1, FQ2, FHf, FNatKW);
  FNatS1 := FQ1 / Max(0.001, FNatQ) * 100;

  // 需要多大的风窗倍率才到按需分风（线性插值）
  FNeedMult := 99;
  for i := 1 to NS - 1 do
    if (FNeedMult > 90) and (FScS1[i] >= TARGET1) then
      begin
        if Abs(FScS1[i] - FScS1[i - 1]) > 1E-9 then
          FNeedMult := FScM[i - 1] + (TARGET1 - FScS1[i - 1]) / (FScS1[i] - FScS1[i - 1]) * (FScM[i] - FScM[i - 1])
        else
          FNeedMult := FScM[i];
      end;

  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / Max(0.001, FQt) * 100;
end;

function TLayaVentForm.LocalKey: string;
begin
  if Abs(FSplit - TARGET1) <= TARGET_TOL then Result := 'keep'
  else if FNeedMult <= 3.0 then Result := 'regulate'
  else Result := 'fan';
end;

function TLayaVentForm.VerdictText: string;
var
  dq: Double;
begin
  dq := FQt - FNatQ;
  if Abs(FSplit - TARGET1) <= TARGET_TOL then
    Result := Format('一分区 %.1f%%（目标 %.0f%%）：分风已经到位，风机 %.0f kW，总风量 %.1f m³/s',
      [FSplit, TARGET1, FKW, FQt])
  else if FNeedMult <= 3.0 then
    Result := Format('一分区 %.1f%%（差 %.1f 点）：风窗加到 %.2f 倍就到位，总风量从 %.1f 掉到 %.1f m³/s，电机 %.0f kW',
      [FSplit, TARGET1 - FSplit, FNeedMult, FNatQ, FQt, FKW])
  else
    Result := Format('一分区 %.1f%%：光靠风窗要到 %.1f 倍，等于把风机憋死，得换风机或扩巷降阻',
      [FSplit, FNeedMult]);
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaVentForm.Render;
var
  cv: TCanvas;
  i, x, y, x0, x1, y0, y1, xa, ya, xb, yb, xc, yc, xd, yd, xe, ye, wq, w1, w2, mx, my: Integer;
  v: Double;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '矿井风网 —— 风窗往哪边加');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 30, Format('风机 %.0f − %.2f·Q² Pa；风窗 ×%.2f；目标一分区 %.0f%%',
    [FAN_H0, FAN_K, FMult, TARGET1]));

  // ---------------- 风网示意（y 96..312） ----------------
  xa := 66;  ya := 210;
  xb := 206; yb := 210;
  xc := 346; yc := 118;
  xd := 346; yd := 302;
  xe := 566; ye := 210;

  wq := Max(3, Round(FQt / 60 * 13));
  w1 := Max(3, Round(FQ1 / 40 * 13));
  w2 := Max(3, Round(FQ2 / 40 * 13));

  // 底色粗管 + 上色细管，粗细即风量
  cv.Pen.Color := $00E4EAF0; cv.Pen.Width := 15;
  cv.MoveTo(xa, ya); cv.LineTo(xb, yb);
  cv.MoveTo(xb, yb); cv.LineTo(xc, yc);
  cv.MoveTo(xb, yb); cv.LineTo(xd, yd);
  cv.MoveTo(xc, yc); cv.LineTo(xe, ye);
  cv.MoveTo(xd, yd); cv.LineTo(xe, ye);

  cv.Pen.Color := $005080B0; cv.Pen.Width := wq;
  cv.MoveTo(xa, ya); cv.LineTo(xb, yb);
  cv.Pen.Width := w1;
  cv.MoveTo(xb, yb); cv.LineTo(xc, yc);
  cv.Pen.Width := w2;
  cv.MoveTo(xb, yb); cv.LineTo(xd, yd);
  cv.Pen.Color := $0060A080;
  cv.Pen.Width := w1;
  cv.MoveTo(xc, yc); cv.LineTo(xe, ye);
  cv.Pen.Width := w2;
  cv.MoveTo(xd, yd); cv.LineTo(xe, ye);
  cv.Pen.Width := 1;

  // 风窗符号
  mx := (xb + xd) div 2;
  my := (yb + yd) div 2;
  cv.Pen.Color := $00202020; cv.Pen.Width := 3;
  cv.MoveTo(mx - 10, my - 8); cv.LineTo(mx + 10, my + 8);
  cv.Pen.Width := 1;
  cv.Font.Color := $00202020;
  cv.TextOut(mx + 14, my - 6, Format('风窗 ×%.2f', [FMult]));

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00404040;
  cv.Ellipse(xa - 6, ya - 6, xa + 6, ya + 6);
  cv.Ellipse(xb - 6, yb - 6, xb + 6, yb + 6);
  cv.Ellipse(xe - 6, ye - 6, xe + 6, ye + 6);
  cv.Brush.Style := bsClear;

  cv.Font.Color := $002B2B2B;
  cv.TextOut(xa - 22, ya + 12, '风机');
  cv.TextOut(xb - 20, yb + 12, '分风点');
  cv.TextOut(xe - 22, ye + 12, '回风井');
  cv.Font.Color := $00206080;
  cv.TextOut(xc - 128, yc - 10, Format('一采区 %.1f m³/s', [FQ1]));
  cv.TextOut(xd - 6, yd + 6, Format('二采区 %.1f m³/s', [FQ2]));
  cv.TextOut(xa + 4, ya - 24, Format('总风量 %.1f m³/s', [FQt]));

  // ---------------- 倍率 → 分风比（y 336..432） ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 336, '风窗倍率 → 一分区占比（拖这条线改风窗）');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 92; x1 := 566; y0 := 358; y1 := 424;
  cv.Pen.Color := $00ECECEC;
  for i := 0 to 3 do
    begin
      v := 45 + i * 5;
      y := y1 - Round((v - 45) / 20 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(66, y - 7, Format('%.0f', [v]));
    end;
  cv.Font.Color := $00C04020;
  cv.TextOut(40, y0 - 12, '%');

  // 目标带
  y := y1 - Round((TARGET1 - 45) / 20 * (y1 - y0));
  cv.Pen.Color := $00404040; cv.Pen.Width := 1;
  cv.MoveTo(x0, y); cv.LineTo(x1, y);
  cv.Font.Color := $00404040;
  cv.TextOut(x1 + 6, y - 7, '58%');

  // 曲线（每 4 档打一个点，末档标数值）
  cv.Pen.Color := $00C05020; cv.Pen.Width := 2;
  for i := 0 to NS - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((Max(45, Min(65, FScS1[i])) - 45) / 20 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  cv.Pen.Color := $00C05020;
  for i := 0 to NS - 1 do
    if (i mod 5) = 0 then
      begin
        x := ScPx(i);
        y := y1 - Round((Max(45, Min(65, FScS1[i])) - 45) / 20 * (y1 - y0));
        cv.Rectangle(x - 2, y - 2, x + 3, y + 3);
      end;

  // 当前档的竖线 + 数值
  x := ScPx(FScene);
  cv.Pen.Color := $002020C0; cv.Pen.Width := 2;
  cv.MoveTo(x, y0 - 2); cv.LineTo(x, y1);
  cv.Pen.Width := 1;
  cv.Font.Color := $002020C0;
  cv.TextOut(Min(Max(x + 4, x0), x1 - 52), y0 + 2, Format('×%.2f', [FMult]));
  y := y1 - Round((Max(45, Min(65, FScS1[FScene])) - 45) / 20 * (y1 - y0));
  cv.TextOut(Min(Max(x + 4, x0), x1 - 52), y - 16, Format('%.1f%%', [FScS1[FScene]]));

  cv.Font.Color := $00808080;
  cv.TextOut(x0 - 12, y1 + 4, '×1.0');
  cv.TextOut(x1 - 16, y1 + 4, '×3.0');
  // ---------------- 风机曲线（左下，y 440..530） ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 440, '风机工况点');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 96; x1 := 318; y0 := 462; y1 := 528;
  cv.Pen.Color := $00ECECEC;
  for i := 0 to 2 do
    begin
      y := y1 - Round(i / 2 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
    end;
  cv.Font.Color := $00A0A0A0;
  cv.TextOut(50, y0 - 2, '1900');
  cv.TextOut(50, y1 - 12, '1300');
  cv.TextOut(x0 - 8, y1 + 4, '40');
  cv.TextOut(x1 - 16, y1 + 4, '60');

  cv.Pen.Color := $00606060; cv.Pen.Width := 2;
  for i := 0 to 40 do
    begin
      v := 40 + i * 0.5;
      x := x0 + Round((v - 40) / 20 * (x1 - x0));
      y := y1 - Round((FAN_H0 - FAN_K * Sqr(v) - 1300) / 600 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  cv.Brush.Style := bsSolid;
  x := x0 + Round((FNatQ - 40) / 20 * (x1 - x0));
  y := y1 - Round((FAN_H0 - FAN_K * Sqr(FNatQ) - 1300) / 600 * (y1 - y0));
  cv.Brush.Color := $00909090;
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  x := x0 + Round((FQt - 40) / 20 * (x1 - x0));
  y := y1 - Round((FHf - 1300) / 600 * (y1 - y0));
  cv.Brush.Color := $003030B0;
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00808080;
  cv.TextOut(120, 441, '灰点 = 不调风窗；蓝点 = 现在');

  // ---------------- 分风比（右下） ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(348, 440, '分风比');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 380; x1 := 600;
  y := 466;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $0070A8D0;
  cv.FillRect(Rect(x0, y, x0 + Round(FSplit / 100 * (x1 - x0)), y + 22));
  cv.Brush.Color := $00C0D8B8;
  cv.FillRect(Rect(x0 + Round(FSplit / 100 * (x1 - x0)), y, x1, y + 22));
  cv.Brush.Style := bsClear;
  FramePx(cv, Rect(x0, y, x1, y + 22), $00D0D0D0, 1);
  cv.Pen.Color := $00404040; cv.Pen.Width := 2;
  x := x0 + Round(TARGET1 / 100 * (x1 - x0));
  cv.MoveTo(x, y - 6); cv.LineTo(x, y + 28);
  cv.Pen.Width := 1;
  cv.Font.Color := $002B2B2B;
  cv.TextOut(x0 + 6, y + 3, Format('一 %.1f%%', [FSplit]));
  cv.TextOut(x1 - 58, y + 3, Format('二 %.1f%%', [100 - FSplit]));
  cv.Font.Color := $00808080;
  cv.TextOut(x0, y + 32, Format('自然分风 一 %.1f%% / 二 %.1f%%', [FNatS1, 100 - FNatS1]));

  if imgBoard <> nil then imgBoard.Picture.Assign(FChart);
end;

procedure TLayaVentForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f', [FQt]);
  lblV2.Caption := Format('%.1f%%', [FSplit]);
  lblV2.Font.Color := IfThen(Abs(FSplit - TARGET1) <= TARGET_TOL, TColor($00207A40), TColor($003030B0));
  lblV3.Caption := Format('%.0f kW', [FKW]);
  if FNeedMult > 90 then lblV4.Caption := '—'
  else lblV4.Caption := Format('×%.2f', [FNeedMult]);
  lblV4.Font.Color := IfThen(FNeedMult <= 3.0, TColor($00207A40), TColor($00A04020));
end;

procedure TLayaVentForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('mult|%.2f', [FMult]));
    sl.Add(Format('q_total|%.2f', [FQt]));
    sl.Add(Format('q_d1|%.2f', [FQ1]));
    sl.Add(Format('q_d2|%.2f', [FQ2]));
    sl.Add(Format('split_d1_pct|%.2f', [FSplit]));
    sl.Add(Format('fan_pa|%.0f', [FHf]));
    sl.Add(Format('kw|%.1f', [FKW]));
    sl.Add(Format('natural_split_pct|%.2f', [FNatS1]));
    sl.Add(Format('need_mult|%.2f', [FNeedMult]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaVentForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

function TLayaVentForm.ScPx(const i: Integer): Integer;
begin
  Result := 92 + Round(i / (NS - 1) * 498);
end;

function TLayaVentForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 92) / 498 * (NS - 1));
  if i < 0 then i := 0;
  if i > NS - 1 then i := NS - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaVentForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 370) or (Y > 452) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaVentForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  FMult := FScM[i];
  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / Max(0.001, FQt) * 100;
  Render;
  UpdateKpi;
end;

procedure TLayaVentForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（风窗改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('damper    : ×%.2f → 一分区 %.1f%%，总风量 %.1f m³/s，风机 %.0f kW（本机 %s）',
    [FMult, FSplit, FQt, FKW, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaVentForm.btnFreeClick(Sender: TObject);
begin
  FScene := 0;
  FMult := FScM[0];
  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / Max(0.001, FQt) * 100;
  Render; UpdateKpi;
  lblAdvice.Caption := '（风窗改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 不调风窗 → 一分区 %.1f%%，总风量 %.1f m³/s', [FSplit, FQt]));
  SaveStatsCsv;
end;

procedure TLayaVentForm.btnBalanceClick(Sender: TObject);
var
  i: Integer;
begin
  // 找最接近目标的档
  i := 0;
  while (i < NS - 1) and (FScS1[i] < TARGET1) do Inc(i);
  if i > 0 then
    begin
      if Abs(FScS1[i - 1] - TARGET1) < Abs(FScS1[i] - TARGET1) then Dec(i);
    end;
  FScene := i;
  FMult := FScM[i];
  SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
  FSplit := FQ1 / Max(0.001, FQt) * 100;
  Render; UpdateKpi;
  lblAdvice.Caption := '（风窗改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset    : 按需配平 ×%.2f → 一分区 %.1f%%，总风量 %.1f m³/s，风机 %.0f kW',
    [FMult, FSplit, FQt, FKW]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaVentForm.AttachService;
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

procedure TLayaVentForm.AttachWork;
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

procedure TLayaVentForm.AttachDone;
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

procedure TLayaVentForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaVentForm.btnAdviceClick(Sender: TObject);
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
    'A mine ventilation network has one fan and two districts that must be split %.0f to %.0f percent. ' +
    'Without any regulator the split is %.1f to %.1f percent, total airflow %.1f m3/s, fan %.0f kW. ' +
    'A regulator (damper) can be added to the over-supplied district; its resistance multiplier is now %.2f, ' +
    'giving %.1f percent to district one and total airflow %.1f m3/s at %.0f kW. ' +
    'Scanning multipliers from 1.0 to 3.0, the prescribed split needs about %.2f. ' +
    'Question: keep as is, add more damper resistance, or change the fan / airways instead?',
    [TARGET1, 100 - TARGET1, FNatS1, 100 - FNatS1, FNatQ, FNatKW,
     FMult, FSplit, FQt, FKW, Min(FNeedMult, 99)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare current split with the target. If within 1.5 points, answer keep. ' +
    'If a multiplier within 3.0 would reach the target, answer regulate. Otherwise answer fan.');
  LayaChoiceOption(FQuestions.O['move'], 'keep', 'Keep the current damper setting');
  LayaChoiceOption(FQuestions.O['move'], 'regulate', 'Add damper resistance');
  LayaChoiceOption(FQuestions.O['move'], 'fan', 'Change fan or airways');

  LogLine(Format('advice    : 本机 %s（一分区 %.1f%%，需 ×%.2f）', [LocalKey, FSplit, FNeedMult]));
  lblAdvice.Caption := '（laya 正在看分风比…）';
  TLayaBusy.Show(Self, '正在判通风口径…', '模型看分风，本机重解风网');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaVentForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaVentForm.AdviceDone;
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
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以分风比为准（风量是解出来的）：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaVentForm.BuildUi;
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
      Caption := '通风 · 一道风窗的代价';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1006; AutoSize := False;
      Caption := '用途：两个采区规程要求 58 : 42 分风，自然分风总是往阻力小的那路跑。想让富余侧少吹，只能加风窗；' +
        '加了阻力，总风量又掉。这台把风网、风机曲线、分风比、电功率连起来算，回答"风窗往哪边加、加多少"。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1006; AutoSize := False;
      Caption := '操作：① 在底部"风窗倍率 → 一分区占比"曲线上左右拖 → 风网管径、分风柱、风机工况点一起变 → ' +
        '②【不调风窗】看自然分风、【按需配平】看达标档 → ③ 连服务后【让 laya 判】';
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
      Caption := '风网示意 / 风机工况 / 分风比 / 倍率曲线';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '总风量 m³/s'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 148; Top := 8; Caption := '一分区占比'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 148; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '风机功率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 148; Top := 74; Caption := '达标所需倍率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 148; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $00207A40; end;

  btnFree := TButton.Create(Self);
  with btnFree do begin Parent := pnlRight; Left := 16; Top := 140; Width := 132; Height := 28; Caption := '不调风窗'; OnClick := btnFreeClick; Font.Size := 9; end;
  btnBalance := TButton.Create(Self);
  with btnBalance do begin Parent := pnlRight; Left := 154; Top := 140; Width := 132; Height := 28; Caption := '按需配平'; OnClick := btnBalanceClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 174; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 174; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 212; Width := 282; Height := 100; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"维持 / 加风窗 / 换风机"；分风比由本机重解风网）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 320; Width := 282; Height := 288; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '主进风 R=0.12；一采区 1.40 + 回风 0.35；二采区 1.20（可乘风窗倍率）+ 回风 0.45；' +
        'R 单位 Pa/(m³/s)²。' + sLineBreak + sLineBreak +
        '风机 H = 2600 − 0.35·Q² Pa，效率 0.75；功率 = Q·H/η。' + sLineBreak + sLineBreak +
        '解法：q = sign(ΔH)·sqrt(|ΔH|/R)，节点流量守恒，内层迭代分风点压力、' +
        '外层迭代风机工况点。' + sLineBreak + sLineBreak +
        '为什么加风窗会掉总风量：多出来的阻力让系统总阻变大，风机工况点沿曲线左移，' +
        '风压升高但风量减少 —— 分风达标，总风量可能就不够了。' + sLineBreak + sLineBreak +
        '实际矿井还要看风窗噪声、漏风、瓦斯涌出，这里只演阻力这一层。';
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

procedure TLayaVentForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaVentForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaVentForm.FormCreate(Sender: TObject);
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

  Caption := '通风 · 一道风窗的代价（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  FScene := 0;
  FMult := 1.0;
  ScanAll;
  FLog.Write_('step       : network+scan ok');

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

  LogLine(Format('start     : 自然分风 一分区 %.1f%%，总风量 %.1f m³/s，风机 %.0f kW；达标需 ×%.2f，本机 %s',
    [FNatS1, FNatQ, FNatKW, FNeedMult, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaVentForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FScene := 0;
        FMult := FScM[0];
        SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
        FSplit := FQ1 / Max(0.001, FQt) * 100;
        LogLine(Format('selftest  : 不调 → 一分区 %.1f%%，总风量 %.1f m³/s，%.0f kW', [FSplit, FQt, FKW]));
        i := 0;
        while (i < NS - 1) and (FScS1[i] < TARGET1) do Inc(i);
        if i > 0 then
          if Abs(FScS1[i - 1] - TARGET1) < Abs(FScS1[i] - TARGET1) then Dec(i);
        FScene := i;
        FMult := FScM[i];
        SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
        FSplit := FQ1 / Max(0.001, FQt) * 100;
        LogLine(Format('selftest  : 配平 ×%.2f → 一分区 %.1f%%，总风量 %.1f m³/s，%.0f kW', [FMult, FSplit, FQt, FKW]));
        FScene := 0;
        FMult := FScM[0];
        SolveFor(FMult, FQt, FQ1, FQ2, FHf, FKW);
        FSplit := FQ1 / Max(0.001, FQt) * 100;
        LogLine(Format('selftest  : 回到不调 → 一分区 %.1f%%', [FSplit]));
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

procedure TLayaVentForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaVentForm.FormDestroy(Sender: TObject);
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
