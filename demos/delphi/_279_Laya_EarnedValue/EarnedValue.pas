unit EarnedValue;
// ============================================================================
//  _279_Laya_EarnedValue - 项目做到一半，超支还是延期？一条 S 曲线说清
//
//  痛点：机电安装项目开工 16 周，项目经理拿到的报表只有一堆流水账 ——
//  「花了 2960 万，做了 2680 万的活」。老板问两句就卡住：到底是超支还是延期？
//  还剩多少要花？年底能不能交付？财务、采购、施工三方各说各的，谁也拿不出
//  一句能拍板的话。
//
//  挣值管理（EVM）就是给这件事造一套坐标系：把「计划值 PV」「挣值 EV」
//  「实际成本 AC」三条累计曲线叠在一张图上。EV 落在 PV 下面 = 进度落后；
//  AC 落在 EV 上面 = 成本超支。两条缝的宽度一量，SPI、CPI 直接出来，
//  再用 CPI 反推完工估算 EAC，年底要花多少钱、能不能按期交，全在同一张图上。
//
//  视觉：挣值 S 曲线（三条累计曲线 + 落后区/超支区面积填充 + 第 16 周检查线
//  + 虚线外推到 EAC）+ 底部三档纠偏方案对比。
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
  NPLAN = 3;

  // 坐标系
  GX0 = 62; GX1 = 566;
  GY0 = 55; GY1 = 425;
  TMAX = 30.0;         // 横轴到 30 周（含外推）
  VMAX = 5400.0;       // 纵轴到 5400 万

  // 项目基线
  BAC = 4200.0;        // 总预算（万元）
  DUR = 24;            // 计划工期 24 周
  CHK = 16;            // 第 16 周检查点
  PLAN_PV = 3290.0;    // 检查点计划值
  PLAN_EV = 2680.0;    // 检查点挣值
  PLAN_AC = 2960.0;    // 检查点实际成本

  // 纠偏门槛
  EAC_CAP = 4400.0;
  WEEK_CAP = 26.0;

type
  TLayaEarnedValueForm = class(TForm)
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

    FSPI, FCPI, FSV, FCV, FEAC, FWeeks: Double;

    FEacP: array[0..NPLAN-1] of Double;
    FWeekP: array[0..NPLAN-1] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    procedure Render;
    procedure DrawCurves(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnPlanClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaEarnedValueForm: TLayaEarnedValueForm;

implementation

{$R *.dfm}

const
  PV_T: array[0..12] of Double = (0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24);
  PV_V: array[0..12] of Double = (0, 70, 250, 540, 960, 1480, 2080, 2700, 3290, 3700, 3950, 4110, 4200);

  EV_T: array[0..7] of Double = (0, 2, 4, 6, 8, 10, 12, 14);
  EV_V: array[0..7] of Double = (0, 50, 190, 430, 780, 1220, 1720, 2260);

  AC_T: array[0..7] of Double = (0, 2, 4, 6, 8, 10, 12, 14);
  AC_V: array[0..7] of Double = (0, 60, 210, 470, 840, 1310, 1860, 2440);

function LX(const t: Double): Integer;
begin
  Result := GX0 + Round(t / TMAX * (GX1 - GX0));
end;

function LY(const v: Double): Integer;
begin
  Result := GY1 - Round(v / VMAX * (GY1 - GY0));
end;

function PvAt(const t: Double): Double;
var
  i: Integer;
  u: Double;
begin
  if t <= PV_T[0] then begin Result := PV_V[0]; Exit; end;
  if t >= PV_T[12] then begin Result := PV_V[12]; Exit; end;
  for i := 0 to 11 do
    if (t >= PV_T[i]) and (t <= PV_T[i + 1]) then
      begin
        u := (t - PV_T[i]) / (PV_T[i + 1] - PV_T[i]);
        Result := PV_V[i] + (PV_V[i + 1] - PV_V[i]) * u;
        Exit;
      end;
  Result := PV_V[12];
end;

function EvAt(const t: Double): Double;
var
  i: Integer;
  u: Double;
begin
  if t <= EV_T[0] then begin Result := EV_V[0]; Exit; end;
  if t >= EV_T[7] then
    begin
      // 14 周以后按实际速率走到检查点
      Result := EV_V[7] + (PLAN_EV - EV_V[7]) / (CHK - EV_T[7]) * (t - EV_T[7]);
      Exit;
    end;
  for i := 0 to 6 do
    if (t >= EV_T[i]) and (t <= EV_T[i + 1]) then
      begin
        u := (t - EV_T[i]) / (EV_T[i + 1] - EV_T[i]);
        Result := EV_V[i] + (EV_V[i + 1] - EV_V[i]) * u;
        Exit;
      end;
  Result := PLAN_EV;
end;

function AcAt(const t: Double): Double;
var
  i: Integer;
  u: Double;
begin
  if t <= AC_T[0] then begin Result := AC_V[0]; Exit; end;
  if t >= AC_T[7] then
    begin
      Result := AC_V[7] + (PLAN_AC - AC_V[7]) / (CHK - AC_T[7]) * (t - AC_T[7]);
      Exit;
    end;
  for i := 0 to 6 do
    if (t >= AC_T[i]) and (t <= AC_T[i + 1]) then
      begin
        u := (t - AC_T[i]) / (AC_T[i + 1] - AC_T[i]);
        Result := AC_V[i] + (AC_V[i + 1] - AC_V[i]) * u;
        Exit;
      end;
  Result := PLAN_AC;
end;

function TLayaEarnedValueForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 砍 300 万范围，工期放到 26 周';
    2: Result := '③ 硬撑到底，挨 150 万违约罚';
  else
    Result := '① 加班赶工，范围不动';
  end;
end;

function TLayaEarnedValueForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 砍范围';
    2: Result := '③ 硬撑到底';
  else
    Result := '① 加班赶工';
  end;
end;

procedure TLayaEarnedValueForm.ComputeAll;
begin
  FSV := PLAN_EV - PLAN_PV;          // 负 = 落后
  FCV := PLAN_EV - PLAN_AC;          // 负 = 超支
  FSPI := PLAN_EV / PLAN_PV;
  FCPI := PLAN_EV / PLAN_AC;
  FEAC := BAC / FCPI;                // 按当前效率干到底
  FWeeks := DUR / FSPI;              // 按当前速度到底要几周

  // ① 加班赶工：多花 120 万，把速度拉回 24 周
  FEacP[0] := FEAC + 120.0;
  FWeekP[0] := DUR;

  // ② 砍掉 300 万非关键范围：基线变小，效率不变
  FEacP[1] := (BAC - 300.0) / FCPI;
  FWeekP[1] := 26.0;

  // ③ 什么都不做：原速干完，再加 150 万违约罚
  FEacP[2] := FEAC + 150.0;
  FWeekP[2] := FWeeks;

  FPlan := 1;
end;

procedure TLayaEarnedValueForm.PickLocal;
begin
  FKey := 'cutscope';
end;

function TLayaEarnedValueForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FEacP[m] <= EAC_CAP) and (FWeekP[m] <= WEEK_CAP);
end;

procedure TLayaEarnedValueForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(10, 2, Format('%s  ·  EAC %.0f 万  ·  工期 %.1f 周  ·  SPI %.2f / CPI %.2f',
    [ShortName(FPlan), FEacP[FPlan], FWeekP[FPlan], FSPI, FCPI]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 29, '挣值 S 曲线：EV 落在 PV 下面 = 进度落后（红区），AC 落在 EV 上面 = 成本超支（橙区），虚线 = 按当前效率外推。');

  DrawCurves(cv);
  DrawPlanTable(cv);
  DrawVerdict(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaEarnedValueForm.DrawCurves(const cv: TCanvas);
var
  t: Double;
  pts: array of TPoint;
  n, i: Integer;
  x, y, y2: Integer;
begin
  // ---- 网格 + 纵轴刻度 ----
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(232, 234, 238);
  for i := 0 to 5 do
    begin
      y := LY(i * 1000.0);
      cv.MoveTo(GX0, y);
      cv.LineTo(GX1, y);
    end;
  cv.Pen.Color := RGB(196, 200, 210);
  cv.MoveTo(GX0, GY0 - 6);
  cv.LineTo(GX0, GY1);
  cv.LineTo(GX1, GY1);

  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  for i := 0 to 5 do
    cv.TextOut(GX0 - 28, LY(i * 1000.0) - 6, Format('%d', [i * 1000]));
  for i := 0 to 6 do
    cv.TextOut(LX(i * 5) - 8, GY1 + 4, Format('%d', [i * 5]));
  cv.TextOut(GX1 - 4, GY1 + 16, '周');

  // ---- 落后区填充：EV 与 PV 之间 ----
  SetLength(pts, 0);
  n := 0;
  t := 0;
  while t <= CHK + 0.01 do
    begin
      SetLength(pts, n + 1);
      pts[n] := Point(LX(t), LY(PvAt(t)));
      Inc(n);
      t := t + 0.5;
    end;
  t := CHK;
  while t >= -0.01 do
    begin
      SetLength(pts, n + 1);
      if t >= EV_T[7] then pts[n] := Point(LX(t), LY(EvAt(t)))
      else pts[n] := Point(LX(t), LY(EvAt(t)));
      Inc(n);
      t := t - 0.5;
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(246, 206, 206);
  cv.Pen.Color := RGB(246, 206, 206);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // ---- 超支区填充：EV 与 AC 之间 ----
  SetLength(pts, 0);
  n := 0;
  t := 0;
  while t <= CHK + 0.01 do
    begin
      SetLength(pts, n + 1);
      pts[n] := Point(LX(t), LY(EvAt(t)));
      Inc(n);
      t := t + 0.5;
    end;
  t := CHK;
  while t >= -0.01 do
    begin
      SetLength(pts, n + 1);
      pts[n] := Point(LX(t), LY(AcAt(t)));
      Inc(n);
      t := t - 0.5;
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(250, 220, 186);
  cv.Pen.Color := RGB(250, 220, 186);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // ---- PV 曲线 ----
  cv.Pen.Width := 2;
  cv.Pen.Color := RGB(74, 118, 196);
  t := 0;
  cv.MoveTo(LX(0), LY(PvAt(0)));
  while t <= DUR + 0.01 do
    begin
      cv.LineTo(LX(t), LY(PvAt(t)));
      t := t + 0.5;
    end;

  // ---- EV 曲线（到检查点，之后虚线外推）----
  cv.Pen.Color := RGB(58, 148, 108);
  t := 0;
  cv.MoveTo(LX(0), LY(EvAt(0)));
  while t <= CHK + 0.01 do
    begin
      cv.LineTo(LX(t), LY(EvAt(t)));
      t := t + 0.5;
    end;
  cv.Pen.Style := psDash;
  cv.LineTo(LX(FWeekP[FPlan]), LY(BAC));
  cv.Pen.Style := psSolid;

  // ---- AC 曲线（到检查点，之后虚线外推）----
  cv.Pen.Color := RGB(214, 132, 62);
  t := 0;
  cv.MoveTo(LX(0), LY(AcAt(0)));
  while t <= CHK + 0.01 do
    begin
      cv.LineTo(LX(t), LY(AcAt(t)));
      t := t + 0.5;
    end;
  cv.Pen.Style := psDash;
  cv.LineTo(LX(FWeekP[FPlan]), LY(FEacP[FPlan]));
  cv.Pen.Style := psSolid;

  // ---- 第 16 周检查线 ----
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(206, 96, 88);
  cv.Pen.Style := psDash;
  cv.MoveTo(LX(CHK), GY0 - 6);
  cv.LineTo(LX(CHK), GY1);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(186, 74, 66);
  cv.TextOut(LX(CHK) + 8, GY0 + 22, '第 16 周 检查');

  // ---- BAC / EAC 水平参考线 ----
  cv.Pen.Color := RGB(180, 184, 194);
  cv.Pen.Style := psDot;
  cv.MoveTo(GX0, LY(BAC));
  cv.LineTo(GX1, LY(BAC));
  cv.Pen.Style := psSolid;
  cv.Font.Color := RGB(130, 134, 142);
  cv.TextOut(GX1 - 78, LY(BAC) - 14, 'BAC 4200 万');

  // ---- 检查点三个数值 ----
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(74, 118, 196);
  cv.TextOut(LX(CHK) + 10, LY(PLAN_PV) - 20, Format('PV %.0f', [PLAN_PV]));
  cv.Font.Color := RGB(50, 132, 96);
  cv.TextOut(LX(CHK) + 6, LY(PLAN_EV) + 4, Format('EV %.0f', [PLAN_EV]));
  cv.Font.Color := RGB(198, 116, 48);
  cv.TextOut(LX(CHK) - 66, LY(PLAN_AC) - 16, Format('AC %.0f', [PLAN_AC]));
  cv.Font.Style := [];

  // ---- 图例 ----
  cv.Font.Size := 8;
  cv.Pen.Width := 2;
  cv.Pen.Color := RGB(74, 118, 196);
  cv.MoveTo(GX0 + 12, GY0 + 8);
  cv.LineTo(GX0 + 34, GY0 + 8);
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(GX0 + 40, GY0 + 1, 'PV 计划值');
  cv.Pen.Color := RGB(58, 148, 108);
  cv.MoveTo(GX0 + 118, GY0 + 8);
  cv.LineTo(GX0 + 140, GY0 + 8);
  cv.TextOut(GX0 + 146, GY0 + 1, 'EV 挣值');
  cv.Pen.Color := RGB(214, 132, 62);
  cv.MoveTo(GX0 + 212, GY0 + 8);
  cv.LineTo(GX0 + 234, GY0 + 8);
  cv.TextOut(GX0 + 240, GY0 + 1, 'AC 实际成本');
  cv.Pen.Width := 1;
end;

procedure TLayaEarnedValueForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 440, '三档纠偏（判据：EAC ≤ 4400 万 且 工期 ≤ 26 周）');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 456 + m * 17;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 13));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      if FEacP[m] <= EAC_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(268, y0, Format('EAC %.0f 万', [FEacP[m]]));

      if FWeekP[m] <= WEEK_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(378, y0, Format('%.1f 周', [FWeekP[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := RGB(46, 122, 86);
          s := '两关都过';
        end
      else if FEacP[m] > EAC_CAP then
        begin
          cv.Font.Color := RGB(186, 74, 66);
          s := '钱超了';
        end
      else
        begin
          cv.Font.Color := RGB(186, 120, 60);
          s := '工期超了';
        end;
      cv.TextOut(468, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaEarnedValueForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 506, Format('结论：第 16 周花了 %.0f 万、只挣出 %.0f 万的活 —— SV %.0f 万、CV %.0f 万，两笔账同时欠。',
    [PLAN_AC, PLAN_EV, FSV, FCV]));
  cv.TextOut(10, 522, Format('SPI %.2f、CPI %.2f：这么干到底要 %.0f 万（多 %.0f 万），工期拖到 %.1f 周（晚 %.1f 周）。',
    [FSPI, FCPI, FEAC, FEAC - BAC, FWeeks, FWeeks - DUR]));
  cv.TextOut(10, 540, '加班赶工只会把钱烧得更快；砍掉 300 万非关键范围，才是唯一同时守住钱和工期的动作。');
end;

procedure TLayaEarnedValueForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FSPI]);
  lblV2.Caption := Format('%.2f', [FCPI]);
  lblV3.Caption := Format('%.0f 万', [FEacP[FPlan]]);
  lblV4.Caption := Format('%.1f 周', [FWeekP[FPlan]]);
end;

procedure TLayaEarnedValueForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('item,value');
    sl.Add(Format('bac,%.1f', [BAC]));
    sl.Add(Format('pv,%.1f', [PLAN_PV]));
    sl.Add(Format('ev,%.1f', [PLAN_EV]));
    sl.Add(Format('ac,%.1f', [PLAN_AC]));
    sl.Add(Format('sv,%.1f', [FSV]));
    sl.Add(Format('cv,%.1f', [FCV]));
    sl.Add(Format('spi,%.4f', [FSPI]));
    sl.Add(Format('cpi,%.4f', [FCPI]));
    sl.Add(Format('eac,%.1f', [FEAC]));
    sl.Add(Format('weeks,%.2f', [FWeeks]));
    sl.Add('#plan,eac_wan,weeks,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.1f,%.2f,%d', [m + 1, FEacP[m], FWeekP[m], Ord(OkPlan(m))]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaEarnedValueForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaEarnedValueForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 第 %d 周 PV %.0f / EV %.0f / AC %.0f 万',
          [CHK, PLAN_PV, PLAN_EV, PLAN_AC]));
        LogLine(Format('selftest  : SV %.0f / CV %.0f / SPI %.4f / CPI %.4f',
          [FSV, FCV, FSPI, FCPI]));
        LogLine(Format('selftest  : EAC %.0f 万 / 预测工期 %.2f 周',
          [FEAC, FWeeks]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → EAC %.0f 万 / 工期 %.1f 周（达标 %d）',
            [PlanName(m), FEacP[m], FWeekP[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 1;
        Render;
        UpdateKpi;
        SaveStatsCsv;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

procedure TLayaEarnedValueForm.AttachService;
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

procedure TLayaEarnedValueForm.AttachWork;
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

procedure TLayaEarnedValueForm.AttachDone;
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

procedure TLayaEarnedValueForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaEarnedValueForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'An MEP installation project has a budget at completion of four thousand two hundred wan ' +
    'CNY (ten thousand CNY units) and a planned duration of twenty-four weeks. At the week ' +
    'sixteen review the planned value is %.0f, the earned value is only %.0f and the actual cost ' +
    'has already reached %.0f. So the schedule variance is minus %.0f and the cost variance is ' +
    'minus %.0f: the project is both behind schedule and over budget. The schedule performance ' +
    'index is %.2f and the cost performance index is %.2f, which means the team earns about %.0f ' +
    'CNY of work for every hundred CNY spent. Extrapolating the cost index gives an estimate at ' +
    'completion of %.0f, about %.0f above budget, and extrapolating the schedule index gives ' +
    'roughly %.1f weeks, more than %.1f weeks late. Option one works overtime to pull the ' +
    'schedule back to twenty-four weeks but burns another one hundred twenty wan, pushing the ' +
    'estimate at completion to %.0f. Option two cuts three hundred wan of non-critical scope ' +
    'such as landscaping and spare capacity, which lowers the baseline and brings the estimate ' +
    'at completion down to %.0f while finishing in twenty-six weeks. Option three does nothing ' +
    'and finishes at %.1f weeks, paying a one hundred fifty wan penalty, for a final cost of ' +
    '%.0f. ' +
    'The owner requires the estimate at completion at or below four thousand four hundred wan and ' +
    'completion within twenty-six weeks. Question: which corrective action should the project ' +
    'manager take?',
    [PLAN_PV, PLAN_EV, PLAN_AC, -FSV, -FCV, FSPI, FCPI, FCPI * 100,
     FEAC, FEAC - BAC, FWeeks, FWeeks - DUR,
     FEacP[0], FEacP[1], FWeekP[2], FEacP[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the corrective action for the project.');
  LayaChoiceOption(FQuestions.O['act'], 'overtime',
    'Work overtime to recover the schedule to twenty-four weeks, accepting an estimate at ' +
    'completion of four thousand seven hundred fifty-nine wan');
  LayaChoiceOption(FQuestions.O['act'], 'cutscope',
    'Cut three hundred wan of non-critical scope so the baseline shrinks, landing at four ' +
    'thousand three hundred eight wan in twenty-six weeks');
  LayaChoiceOption(FQuestions.O['act'], 'wait',
    'Change nothing and absorb the late finish plus the one hundred fifty wan penalty, for four ' +
    'thousand seven hundred eighty-nine wan in twenty-nine and a half weeks');

  mi := 1;
  if FKey = 'overtime' then mi := 0
  else if FKey = 'wait' then mi := 2;
  LogLine(Format('advice    : 本机 %s → EAC %.0f 万 / 工期 %.1f 周（达标 %d）',
    [FKey, FEacP[mi], FWeekP[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判纠偏方案…）';
  TLayaBusy.Show(Self, '正在判方案…', '三条曲线 × 三档纠偏');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaEarnedValueForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaEarnedValueForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
  mi: Integer;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由项目办最后定';

  mi := 1;
  if FKey = 'overtime' then mi := 0
  else if FKey = 'wait' then mi := 2;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaEarnedValueForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaEarnedValueForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'cutscope';

  Caption := '项目做到一半，超支还是延期？挣值曲线一句话说清（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  ComputeAll;
  PickLocal;
  FLog.Write_('step       : compute ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  for m := 0 to NPLAN - 1 do
    LogLine(Format('start     : %s → EAC %.0f 万 / 工期 %.1f 周',
      [PlanName(m), FEacP[m], FWeekP[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaEarnedValueForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    if not (FSelfTest and FCaptured) then
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
  except
    on E: Exception do LogLine('screen error: ' + E.Message);
  end;
  if FTimer <> nil then FTimer.Enabled := False;
  FLog.Write_('---- shut-down ----');
end;

procedure TLayaEarnedValueForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaEarnedValueForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 112;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '项目做到一半，超支还是延期？挣值曲线一句话说清';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：机电安装项目开工 16 周，报表只有一堆流水账 ——「花了 2960 万，做了 2680 万的活」。' +
        '老板问两句就卡住：到底超支还是延期？还剩多少要花？年底能不能交？挣值管理把「计划值 PV / ' +
        '挣值 EV / 实际成本 AC」三条累计曲线叠在一张图上：EV 落在 PV 下面就是进度落后，AC 落在 EV ' +
        '上面就是成本超支，两条缝一量，SPI、CPI 直接出来，再用 CPI 反推完工估算 EAC —— 年底要花多少、' +
        '能不能按期交，全在同一张图上，不用再吵。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该纠哪一头 ③【换方案】在三档纠偏间切换对比';
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 736; Top := 34; Width := 300; AutoSize := False;
      Font.Size := 9; Font.Color := $00808080; Caption := '服务：尚未连接';
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 112; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '挣值 S 曲线（PV / EV / AC）/ 落后区与超支区 / 三档纠偏对比';
      Font.Size := 9; Font.Color := $00808080;
    end;

  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 112; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := 'SPI 进度绩效'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := 'CPI 成本绩效'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '完工估算 EAC'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '预计工期'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 176; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 274; Height := 28;
      Caption := '让 laya 判：该纠哪一头'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 338; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '三个数怎么读：' + sLineBreak +
        '· SV = EV − PV，负数就是进度落后；' + sLineBreak +
        '· CV = EV − AC，负数就是成本超支；' + sLineBreak +
        '· SPI = EV / PV，小于 1 干得比计划慢；' + sLineBreak +
        '· CPI = EV / AC，小于 1 花得比计划快；' + sLineBreak +
        '· EAC = BAC / CPI，照现在的效率干到底要多少钱；' + sLineBreak +
        '· 加班只能改 SPI，改不了 CPI —— 赶工烧钱更快；' + sLineBreak +
        '· 砍范围同时改 BAC 和工期，是唯一两头都能守的动作。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 146;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;

  LayoutAll;
end;

procedure TLayaEarnedValueForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaEarnedValueForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
