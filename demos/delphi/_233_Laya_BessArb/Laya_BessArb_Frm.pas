unit Laya_BessArb_Frm;
// ============================================================================
//  _233_Laya_BessArb - 工厂储能峰谷套利
//
//  行业痛点：装了储能，却靠"人工看电价表拍脑袋"决定几点充几点放。谷电充不满、
//  尖峰放早了，一年白扔几万块；同时基本电费（需量）还按最高那一小时收。
//
//  这台做三件事：
//    1. 24 时段电价 + 净负荷（负荷 − 光伏）铺在一张图上，谁贵谁便宜一眼看清；
//    2. 用动态规划在"SOC 窗口 × 需量上限"上搜充放电计划，给出全天 24 条指令；
//    3. 收益拆成三块：峰谷价差、需量削峰、循环损耗，给静态回收期。
//
//  laya 只在"保守 / 均衡 / 激进"三档上给倾向；具体每个小时充多少，本机 DP 定。
// ============================================================================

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
  PW = 640; PH = 560;
  NH = 24;
  CAP = 500.0;          // 电池容量 kWh
  PMAX = 200.0;         // 变流器功率 kW
  ETA = 0.95;           // 单向效率
  CYC = 0.10;           // 循环损耗 元/kWh（按吞吐）
  CAPEX = 800.0;        // 单位造价 元/kWh
  DEMAND_DAY = 45 / 30;  // 基本电费 45 元/kW·月，日摊
  KSTEP = 12.5;         // SOC 离散步长 kWh
  NST = 41;             // 0..500 kWh / 12.5
  SOCLO_MIN = 5.0; SOCLO_MAX = 45.0;
  SOCHI_MIN = 55.0; SOCHI_MAX = 95.0;
  SOC_INIT = 50.0;
  CAPMIN = 380.0; CAPMAX = 900.0; CAPSTEP = 40.0; NCAP = 14;

  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;
  CL_VALLEY = $00C8B08A;
  CL_FLAT = $00A8A8A8;
  CL_PEAK = $00508CD8;
  CL_TOP = $003030C0;

type
  TLayaBessForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnOptimizeClick(Sender: TObject);
    procedure btnNoBattClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FPrice, FLoad, FPV, FNet: array[0..NH - 1] of Double;
    FP: array[0..NH - 1] of Double;       // 充放电功率 kW（正=放）
    FSocK: array[0..NH] of Double;         // 每小时末 SOC kWh
    FSocLo, FSocHi: Double;                // SOC 窗口 %
    FSel: Integer;                          // 选中的小时
    FArb, FCycle, FPeakSave, FNetGain, FCycles, FPayback, FBestCap: Double;
    FUseBatt: Boolean;
    FDrag: Integer;                         // 0 无 / 1 下限 / 2 上限
    FDragging: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FState: TZ_JsonObject;
    FStates: TStringList;
    FRes: TLayaResult;
    FBatch: TLayaBatchResult;
    FLayaPick: string;
    FTopProb: Double;
    DPVal: array[0..NH, 0..NST - 1] of Double;
    DPAct: array[0..NH - 1, 0..NST - 1] of Integer;
    DPPrev: array[0..NH - 1, 0..NST - 1] of Integer;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnOptimize, btnNoBatt, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure InitProfile;
    procedure Solve;
    procedure ApplyPlanToSoc;
    procedure ComputeMetrics;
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
    function  PriceAt(h: Integer): Double;
    function  SocPx(const pct: Double): Integer;
    function  PriceColor(const p: Double): TColor;
    function  VerdictText: string;
    function  LocalKey: string;
  end;

var
  LayaBessForm: TLayaBessForm;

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

function TLayaBessForm.PriceAt(h: Integer): Double;
begin
  Result := FPrice[h];
end;

function TLayaBessForm.PriceColor(const p: Double): TColor;
begin
  if p >= 1.0 then Result := CL_TOP
  else if p >= 0.9 then Result := CL_PEAK
  else if p <= 0.35 then Result := CL_VALLEY
  else Result := CL_FLAT;
end;

procedure TLayaBessForm.InitProfile;
var
  h: Integer;
begin
  // 分时电价：谷 0.30（23-7）、平 0.62、峰 1.02（17-20）、尖 1.10（12-13）
  for h := 0 to NH - 1 do
    begin
      if (h <= 6) or (h >= 23) then FPrice[h] := 0.26
      else if (h = 12) or (h = 13) then FPrice[h] := 1.35
      else if (h >= 17) and (h <= 20) then FPrice[h] := 1.08
      else FPrice[h] := 0.60;
    end;
  // 两班制工厂负荷 kW
  FLoad[0] := 182; FLoad[1] := 165; FLoad[2] := 158; FLoad[3] := 152;
  FLoad[4] := 160; FLoad[5] := 205; FLoad[6] := 325; FLoad[7] := 486;
  FLoad[8] := 618; FLoad[9] := 682; FLoad[10] := 704; FLoad[11] := 662;
  FLoad[12] := 520; FLoad[13] := 545; FLoad[14] := 700; FLoad[15] := 722;
  FLoad[16] := 690; FLoad[17] := 748; FLoad[18] := 762; FLoad[19] := 740;
  FLoad[20] := 706; FLoad[21] := 420; FLoad[22] := 300; FLoad[23] := 242;
  // 屋顶光伏 kW（中午顶峰）
  for h := 0 to NH - 1 do FPV[h] := 0;
  FPV[8] := 35; FPV[9] := 92; FPV[10] := 132; FPV[11] := 152;
  FPV[12] := 148; FPV[13] := 118; FPV[14] := 76; FPV[15] := 34;
  for h := 0 to NH - 1 do FNet[h] := FLoad[h] - FPV[h];
end;

function TLayaBessForm.SocPx(const pct: Double): Integer;
begin
  // SOC 面板：y 344..444 表示 0..100%
  Result := 452 - Round(pct / 100 * 70);
end;

procedure TLayaBessForm.Solve;
var
  k, h, s, a, ns, bestS: Integer;
  cape, nk, socLo, socHi, p, delta, g, bestV, maxNet, v, initK: Double;
  act: array[0..8] of Double;
begin
  act[0] := -200; act[1] := -150; act[2] := -100; act[3] := -50; act[4] := 0;
  act[5] := 50; act[6] := 100; act[7] := 150; act[8] := 200;

  socLo := FSocLo / 100 * CAP;
  socHi := FSocHi / 100 * CAP;
  initK := SOC_INIT / 100 * CAP;
  maxNet := 0;
  for h := 0 to NH - 1 do if FNet[h] > maxNet then maxNet := FNet[h];

  bestV := -1E18; FBestCap := maxNet;

  if not FUseBatt then
    begin
      for h := 0 to NH - 1 do FP[h] := 0;
      FBestCap := maxNet;
      ApplyPlanToSoc;
      ComputeMetrics;
      Exit;
    end;

  for k := 0 to NCAP - 1 do
    begin
      cape := CAPMIN + k * CAPSTEP;
      if cape > CAPMAX then Break;
      if cape < 60 then Continue;
      for s := 0 to NST - 1 do
        begin
          DPVal[0, s] := -1E18;
          DPAct[0, s] := 4; DPPrev[0, s] := s;
        end;
      DPVal[0, Round(initK / KSTEP)] := 0;

      for h := 0 to NH - 1 do
        begin
          for s := 0 to NST - 1 do
            begin
              DPVal[h + 1, s] := -1E18;
            end;
          for s := 0 to NST - 1 do
            begin
              if DPVal[h, s] <= -1E17 then Continue;
              for a := 0 to 8 do
                begin
                  p := act[a];
                  if p >= 0 then delta := -p / ETA else delta := -p * ETA;
                  nk := s * KSTEP + delta;
                  if nk < socLo - 0.01 then Continue;
                  if nk > socHi + 0.01 then Continue;
                  if FNet[h] - p > cape + 0.001 then Continue;
                  ns := Round(nk / KSTEP);
                  if ns < 0 then ns := 0;
                  if ns > NST - 1 then ns := NST - 1;
                  g := DPVal[h, s] + FPrice[h] * p - CYC * Abs(p);
                  if g > DPVal[h + 1, ns] then
                    begin
                      DPVal[h + 1, ns] := g;
                      DPAct[h, ns] := a;
                      DPPrev[h, ns] := s;
                    end;
                end;
            end;
        end;

      // 收尾：SOC 允许 ±25 kWh 偏差（日循环闭环）
      bestS := -1;
      for s := 0 to NST - 1 do
        begin
          if DPVal[NH, s] <= -1E17 then Continue;
          if Abs(s * KSTEP - initK) > 26 then Continue;
          v := DPVal[NH, s] + (maxNet - cape) * DEMAND_DAY;
          if v > bestV then
            begin
              bestV := v; bestS := s; FBestCap := cape;
            end;
        end;

      if bestS >= 0 then
        begin
          // 回溯：同时把 DP 的离散步点写回 SOC 曲线，图和模型严格一致
          s := bestS;
          FSocK[NH] := s * KSTEP;
          for h := NH - 1 downto 0 do
            begin
              a := DPAct[h, s];
              FP[h] := act[a];
              s := DPPrev[h, s];
              FSocK[h] := s * KSTEP;
            end;
          FSocK[0] := initK;
        end;
    end;

  ComputeMetrics;
end;

procedure TLayaBessForm.ApplyPlanToSoc;
var
  h: Integer;
  kwh: Double;
begin
  kwh := SOC_INIT / 100 * CAP;
  FSocK[0] := kwh;
  for h := 0 to NH - 1 do
    begin
      if FP[h] >= 0 then kwh := kwh - FP[h] / ETA
      else kwh := kwh - FP[h] * ETA;
      if kwh < 0 then kwh := 0;
      if kwh > CAP then kwh := CAP;
      FSocK[h + 1] := kwh;
    end;
end;

procedure TLayaBessForm.ComputeMetrics;
var
  h: Integer;
  tot, maxNet: Double;
begin
  FArb := 0; tot := 0; maxNet := 0;
  for h := 0 to NH - 1 do
    begin
      FArb := FArb + FPrice[h] * FP[h];
      tot := tot + Abs(FP[h]);
      if FNet[h] > maxNet then maxNet := FNet[h];
    end;
  FCycle := CYC * tot;
  FCycles := tot / 2 / CAP;
  if FUseBatt and (FBestCap < maxNet) then FPeakSave := (maxNet - FBestCap) * DEMAND_DAY
  else FPeakSave := 0;
  FNetGain := FArb - FCycle + FPeakSave;
  if FNetGain > 1 then FPayback := (CAP * CAPEX) / (FNetGain * 365)
  else FPayback := 9999;
end;

function TLayaBessForm.VerdictText: string;
begin
  if not FUseBatt then
    Result := '不装电池 → 全天市电直供，日净收益 0 元，只付原始电费'
  else if FNetGain <= 0 then
    Result := Format('日净收益 %.0f 元 → 这套配置不划算，别上', [FNetGain])
  else if FPayback <= 3.0 then
    Result := Format('日净收益 %.0f 元，回收期 %.1f 年 → 值得上', [FNetGain, FPayback])
  else if FPayback <= 5.5 then
    Result := Format('日净收益 %.0f 元，回收期 %.1f 年 → 可上，盯紧电价政策', [FNetGain, FPayback])
  else
    Result := Format('日净收益 %.0f 元，回收期 %.1f 年 → 先谈补贴再说', [FNetGain, FPayback]);
end;

function TLayaBessForm.LocalKey: string;
begin
  if (FSocHi - FSocLo) >= 70 then Result := 'aggressive'
  else if (FSocHi - FSocLo) <= 40 then Result := 'conservative'
  else Result := 'balanced';
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaBessForm.Render;
var
  h, x, y, y0: Integer;
  maxP: Double;
begin
  maxP := 1.45;

  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 11; Font.Color := CL_INK;
      TextOut(14, 4, '储能峰谷套利 —— 24 小时充放电计划');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 24, Format('电池 %.0f kWh / %.0f kW，单向效率 %.0f', [CAP, PMAX, ETA * 100]) + '%' +
        '｜净负荷 = 负荷 − 光伏｜拖 SOC 面板两条横线改窗口，松手自动重排');

      // ---------- 1) 电价 ----------
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(58, 40, '分时电价（元/kWh）');
      FramePx(FChart.Canvas, Rect(58, 54, 600, 152), CL_GRID, 1);
      for h := 0 to NH - 1 do
        begin
          x := 64 + h * 22;
          y0 := 150;
          y := y0 - Round(FPrice[h] / maxP * 88);
          Brush.Color := PriceColor(FPrice[h]);
          FillRect(Rect(x + 1, y, x + 19, y0));
          if h = FSel then
            begin
              Pen.Color := CL_INK; Pen.Width := 2;
              Rectangle(x, y - 2, x + 20, y0 + 1);
              Pen.Width := 1;
            end;
        end;
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      TextOut(36, 56, '1.35');
      TextOut(36, 100, '0.60');
      TextOut(36, 140, '0.26');

      // 小时刻度
      for h := 0 to NH - 1 do
        if h mod 2 = 0 then
          TextOut(64 + h * 22 + 5, 156, Format('%d', [h]));

      // ---------- 2) 净负荷 ----------
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(58, 172, '净负荷（kW）与需量上限');
      FramePx(FChart.Canvas, Rect(58, 186, 600, 262), CL_GRID, 1);
      for h := 0 to NH - 1 do
        begin
          x := 64 + h * 22 + 10;
          y := 258 - Round(FNet[h] / 800 * 72);
          if h = 0 then begin Pen.Color := CL_ACC; Pen.Width := 2; MoveTo(x, y); end
          else LineTo(x, y);
        end;
      Pen.Width := 1;
      if FUseBatt then
        begin
          Pen.Color := CL_BAD; Pen.Style := psDash;
          y := 258 - Round(FBestCap / 800 * 72);
          MoveTo(60, y); LineTo(598, y);
          Pen.Style := psSolid;
          Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_BAD;
          TextOut(452, y - 11, Format('需量上限 %.0f kW', [FBestCap]));
        end;
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      TextOut(38, 188, '800');
      TextOut(44, 254, '0');

      // ---------- 3) 充放电 ----------
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(58, 276, '充放电功率（kW，正=放电 / 负=充电）');
      FramePx(FChart.Canvas, Rect(58, 290, 600, 352), CL_GRID, 1);
      Pen.Color := CL_GRID; MoveTo(60, 321); LineTo(598, 321);
      for h := 0 to NH - 1 do
        begin
          if Abs(FP[h]) < 0.5 then Continue;
          x := 64 + h * 22;
          if FP[h] > 0 then
            begin
              y := 321 - Round(FP[h] / PMAX * 28);
              Brush.Color := CL_GOOD;
              FillRect(Rect(x + 3, y, x + 17, 320));
            end
          else
            begin
              y := 321 + Round(-FP[h] / PMAX * 28);
              Brush.Color := CL_PEAK;
              FillRect(Rect(x + 3, 322, x + 17, y));
            end;
        end;
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      TextOut(32, 292, '200');
      TextOut(36, 318, '0');
      TextOut(26, 342, '-200');

      // ---------- 4) SOC ----------
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(58, 366, 'SOC 窗口（%）：拖红/绿两条横线');
      FramePx(FChart.Canvas, Rect(58, 380, 600, 456), CL_GRID, 1);
      Brush.Color := $00F1F5F1;
      FillRect(Rect(60, SocPx(FSocHi), 598, SocPx(FSocLo)));
      Pen.Color := CL_BAD; Pen.Width := 3;
      MoveTo(60, SocPx(FSocLo)); LineTo(598, SocPx(FSocLo));
      Pen.Color := CL_GOOD;
      MoveTo(60, SocPx(FSocHi)); LineTo(598, SocPx(FSocHi));
      Pen.Width := 1;
      Brush.Color := clWhite; Font.Size := 7;
      Font.Color := CL_BAD; TextOut(604, SocPx(FSocLo) - 5, Format('%.0f', [FSocLo]));
      Font.Color := CL_GOOD; TextOut(604, SocPx(FSocHi) - 5, Format('%.0f', [FSocHi]));

      Pen.Color := CL_INK; Pen.Width := 2;
      for h := 0 to NH do
        begin
          x := 64 + h * 22;
          if x > 596 then x := 596;
          y := SocPx(FSocK[h] / CAP * 100);
          if h = 0 then MoveTo(x, y) else LineTo(x, y);
        end;
      Pen.Width := 1;
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      TextOut(34, 382, '100');
      TextOut(40, 448, '0');

      // ---------- 5) 结论 ----------
      FramePx(FChart.Canvas, Rect(12, 462, PW - 12, 514), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
      TextOut(18, 466, VerdictText);
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(18, 486, Format('套利 %.0f 元 + 削峰 %.0f 元 − 循环 %.0f 元 = 日净 %.0f 元；全天 %.1f 次循环',
        [FArb, FPeakSave, FCycle, FNetGain, FCycles]));
      if FSel >= 0 then
        TextOut(18, 500, Format('第 %d 时：电价 %.2f，净负荷 %.0f kW，电池 ', [FSel, FPrice[FSel], FNet[FSel]]) +
          Format('%.0f kW（%s），SOC %.0f%% → %.0f%%',
          [FP[FSel], IfThen(FP[FSel] > 0.5, '放电', IfThen(FP[FSel] < -0.5, '充电', '待机')),
           FSocK[FSel] / CAP * 100, FSocK[FSel + 1] / CAP * 100]));

      // ---------- 6) 口径 ----------
      FramePx(FChart.Canvas, Rect(12, 520, PW - 12, PH - 6), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(18, 524, '算法：24 时段 × SOC 41 档 × 9 个功率挡位的 DP，外层再扫 14 档需量上限，取总收益最大的一组；不是贪心，也不会把电池用到没电。');
      TextOut(18, 540, '不算：容量衰减到 80% 的更换、需求响应补贴、现货偏差考核——这三项要上项目得另算；表里的钱也不含增值税。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBessForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 元', [FNetGain]);
  if FPayback > 900 then lblV2.Caption := '—'
  else lblV2.Caption := Format('%.1f 年', [FPayback]);
  lblV3.Caption := Format('%.0f 元', [FArb]);
  lblV4.Caption := Format('%.0f 元', [FPeakSave]);
  lblV5.Caption := Format('SOC %.0f–%.0f%%，%.0f 次循环', [FSocLo, FSocHi, FCycles]);
end;

procedure TLayaBessForm.SaveStatsCsv;
var
  sl: TStringList;
  h: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('soc_lo|%.1f', [FSocLo]));
    sl.Add(Format('soc_hi|%.1f', [FSocHi]));
    sl.Add(Format('peak_cap_kw|%.0f', [FBestCap]));
    sl.Add(Format('arbitrage_yuan|%.1f', [FArb]));
    sl.Add(Format('demand_saving_yuan|%.1f', [FPeakSave]));
    sl.Add(Format('cycle_cost_yuan|%.1f', [FCycle]));
    sl.Add(Format('net_gain_yuan|%.1f', [FNetGain]));
    sl.Add(Format('cycles_per_day|%.3f', [FCycles]));
    sl.Add(Format('payback_year|%.2f', [FPayback]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    for h := 0 to NH - 1 do
      sl.Add(Format('hour_%02d|price=%.2f,net=%.0f,p=%.0f,soc_after=%.0f',
        [h, FPrice[h], FNet[h], FP[h], FSocK[h + 1] / CAP * 100]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaBessForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaBessForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  h: Integer;
begin
  if Button <> mbLeft then Exit;
  // 拖动 SOC 上下限
  if (Y >= 376) and (Y <= 460) and (X >= 56) and (X <= 604) then
    begin
      if Abs(Y - SocPx(FSocLo)) <= 6 then FDrag := 1
      else if Abs(Y - SocPx(FSocHi)) <= 6 then FDrag := 2
      else FDrag := 0;
      if FDrag <> 0 then
        begin
          FDragging := True;
          BoardMouseMove(Sender, Shift, X, Y);
          Exit;
        end;
    end;
  // 选小时
  if (X >= 56) and (X <= 604) and (Y >= 46) and (Y <= 340) then
    begin
      h := (X - 64) div 22;
      if (h >= 0) and (h <= NH - 1) then
        begin
          FSel := h;
          Render; UpdateKpi;
        end;
    end;
end;

procedure TLayaBessForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  pct: Double;
begin
  if not FDragging then Exit;
  pct := (452 - Y) / 70 * 100;
  if pct < 0 then pct := 0;
  if pct > 100 then pct := 100;
  pct := Round(pct);
  if FDrag = 1 then
    begin
      if pct < SOCLO_MIN then pct := SOCLO_MIN;
      if pct > SOCLO_MAX then pct := SOCLO_MAX;
      if pct > FSocHi - 15 then pct := FSocHi - 15;
      FSocLo := pct;
    end
  else if FDrag = 2 then
    begin
      if pct < SOCHI_MIN then pct := SOCHI_MIN;
      if pct > SOCHI_MAX then pct := SOCHI_MAX;
      if pct < FSocLo + 15 then pct := FSocLo + 15;
      FSocHi := pct;
    end;
  Solve; Render; UpdateKpi;
end;

procedure TLayaBessForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button <> mbLeft) or (not FDragging) then Exit;
  FDragging := False; FDrag := 0;
  LogLine(Format('soc        : 窗口 %.0f–%.0f%% → 日净 %.0f 元，回收 %.1f 年',
    [FSocLo, FSocHi, FNetGain, FPayback]));
  SaveStatsCsv;
end;

procedure TLayaBessForm.btnOptimizeClick(Sender: TObject);
begin
  FUseBatt := True;
  FSocLo := 10; FSocHi := 90;
  Solve; Render; UpdateKpi;
  LogLine(Format('optimize   : 窗口 10–90%% → 套利 %.0f，削峰 %.0f，净 %.0f，回收 %.1f 年',
    [FArb, FPeakSave, FNetGain, FPayback]));
  SaveStatsCsv;
end;

procedure TLayaBessForm.btnNoBattClick(Sender: TObject);
begin
  FUseBatt := False;
  Solve; Render; UpdateKpi;
  LogLine('no-battery : 全时段待机，只剩原始电费');
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaBessForm.AttachService;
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

procedure TLayaBessForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
    { "Connected" only means the channel opened; a dead service answers that
      too. Ping proves the far end is really alive before we promise the user. }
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

procedure TLayaBessForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机 DP 照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaBessForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaBessForm.btnAdviceClick(Sender: TObject);
var
  h: Integer;
  state: string;
  peak, valley: Double;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      Exit;
    end;

  peak := 0; valley := 99;
  for h := 0 to NH - 1 do
    begin
      if FPrice[h] > peak then peak := FPrice[h];
      if FPrice[h] < valley then valley := FPrice[h];
    end;

  state := Format(
    'A factory has a %.0f kWh / %.0f kW battery. Daily load peaks at %.0f kW, rooftop PV peaks at 152 kW. ' +
    'Time-of-use price runs from %.2f to %.2f yuan per kWh with a sharp noon and evening peak. ' +
    'The local dynamic program with SOC window %.0f to %.0f percent earns %.0f yuan arbitrage and %.0f yuan demand-charge saving per day, ' +
    'cycle cost %.0f yuan, net %.0f yuan per day, payback %.1f years. ' +
    'Question: how aggressively should the SOC window be used?',
    [CAP, PMAX, 722.0, valley, peak, FSocLo, FSocHi, FArb, FPeakSave, FCycle, FNetGain, FPayback]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'posture', 'Pick the battery operating posture.');
  LayaChoiceOption(FQuestions.O['posture'], 'conservative', 'Conservative, narrow SOC window, long life');
  LayaChoiceOption(FQuestions.O['posture'], 'balanced', 'Balanced window');
  LayaChoiceOption(FQuestions.O['posture'], 'aggressive', 'Aggressive, full window for arbitrage');

  LogLine(Format('advice     : 本机 %s（窗口 %.0f–%.0f%%）', [LocalKey, FSocLo, FSocHi]));
  lblAdvice.Caption := '（laya 正在看这套电池…）';
  TLayaBusy.Show(Self, '正在判策略…', '模型看档位，本机跑 DP');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaBessForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaBessForm.AdviceDone;
var
  a: TLayaAnswer;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('posture');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → 按 DP 出来的时段表执行。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '不一致 → 以本机 DP 的日净收益与回收期为准。';
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaBessForm.BuildUi;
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
      Caption := '储能峰谷套利 · 24 小时充放电计划';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1010; Height := 20; AutoSize := False;
      Caption := '用途：厂里装了 500 kWh 储能，值班的靠电价表拍脑袋定时段，谷电没充满、尖峰又放早了，一年白扔几万；基本电费还按最高那小时收。这台把电价、净负荷、充放电、SOC 摆在一张图上，DP 直接排 24 条指令。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1010; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点【重新优化】看默认窗口的排程 → ② 拖 SOC 面板的红色下限/绿色上限，松手自动重排 → ③ 点某个小时柱子看那一小时的买卖与 SOC → ④ 点【不用电池】对比省下的钱 → ⑤ 点【让 laya 判】看模型给保守/均衡/激进哪档';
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
      Caption := '电价 / 净负荷 / 充放电 / SOC 四层对齐'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 10; Caption := '日净收益'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_GOOD; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 10; Caption := '静态回收期'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 28; Caption := '—'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 64; Caption := '峰谷套利'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 82; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 64; Caption := '需量削峰'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 82; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '当前策略'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 282; Height := 36; AutoSize := False;
      WordWrap := True; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnOptimize := TButton.Create(Self);
  with btnOptimize do begin Parent := pnlRight; Left := 16; Top := 176; Width := 132; Height := 28; Caption := '重新优化'; OnClick := btnOptimizeClick; Font.Size := 9; end;
  btnNoBatt := TButton.Create(Self);
  with btnNoBatt do begin Parent := pnlRight; Left := 154; Top := 176; Width := 132; Height := 28; Caption := '不用电池'; OnClick := btnNoBattClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 210; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 210; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 246; Width := 282; Height := 70; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给 SOC 窗口松紧的倾向；每小时充多少由本机 DP 定）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 326; Width := 282; Height := 240; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：电池 500 kWh / 200 kW，单向效率 0.95，初始 SOC 50%。' +
        '电价谷 0.30（23–7 时）、平 0.62、峰 1.02（17–20 时）、尖 1.10（12–13 时）。' +
        '负荷为两班制工厂，中午屋顶光伏 150 kW 顶一部分。' +
        '目标 = Σ电价×功率 − 循环损耗 0.10 元/kWh + 需量削减 45 元/kW·月（日摊）。' +
        '约束：SOC 不出窗口、日末回到 50%（±25 kWh）、功率不超 200 kW。' +
        '最优解 = 14 档需量上限 × 24 时段 × 41 档 SOC 的动态规划里总收益最大的那条。' +
        '不算容量衰减替换、需求响应补贴、现货偏差考核。';
    end;
end;

procedure TLayaBessForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaBessForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaBessForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSocLo := 10; FSocHi := 90; FSel := 15; FUseBatt := True;
  FDragging := False; FDrag := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '储能峰谷套利 · 24 小时充放电（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  InitProfile;
  FLog.Write_('step       : InitProfile ok');
  Solve;
  FLog.Write_('step       : Solve ok');
  BuildUi;
  FLog.Write_('step       : BuildUi ok');
  Render;
  FLog.Write_('step       : Render ok');
  UpdateKpi;
  FLog.Write_('step       : UpdateKpi ok');

  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : 窗口 %.0f–%.0f%%，套利 %.0f，削峰 %.0f，净 %.0f 元/日，回收 %.1f 年',
    [FSocLo, FSocHi, FArb, FPeakSave, FNetGain, FPayback]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBessForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FSocLo := 10; FSocHi := 90; FUseBatt := True;
        Solve; Render; UpdateKpi;
        LogLine(Format('selftest   : DP 窗口 10–90%% → 套利 %.0f，削峰 %.0f，循环 %.0f，净 %.0f，回收 %.1f 年',
          [FArb, FPeakSave, FCycle, FNetGain, FPayback]));
        LogLine(Format('selftest   : 需量上限 %.0f kW，%.1f 次循环，本地档位 %s',
          [FBestCap, FCycles, LocalKey]));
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

procedure TLayaBessForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaBessForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
