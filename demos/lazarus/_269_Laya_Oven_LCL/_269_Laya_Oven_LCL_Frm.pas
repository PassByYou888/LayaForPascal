unit _269_Laya_Oven_LCL_Frm;
// ============================================================================
//  _269_Laya_Oven - the curing oven process window, gambled on one sentence
//  from the veteran
//
//  A paint shop's curing oven: the new operator only knows "the veteran said
//  180 degrees for 20 minutes". That number came from a different oven ten years
//  ago; the oven, the paint and the part thickness all changed and nobody
//  re-calibrated. So most of the monthly scrap is "overcured" or "undercured",
//  and all of it gets booked as "paint quality problem".
//
//  Visual: a two-dimensional heat matrix of temperature against dwell time. Each
//  cell is the pass rate for that combination, greener is safer. The green zone
//  is the real process window - how big it is and which corner the veteran sits
//  in becomes obvious at a glance.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; the two-dimensional
//  inzone array is a static array, which FPC accepts as a local variable.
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
  PW = 640; PH = 560;

  NT = 9;                      // temperature steps 140..220, step 10
  NS = 10;                     // dwell steps 8..26, step 2
  T0 = 140; TSTEP = 10;
  S0 = 8;   SSTEP = 2;

  GX0 = 104; GY0 = 106;        // top-left corner of the heat matrix
  CW = 42; CH = 22;

  TOPT = 176.0;                // window centre, temperature
  SOPT = 16.0;                 // window centre, dwell time
  PASS_BASE = 97.0;

  MONTH_QTY = 6000.0;          // pieces per month
  UNIT_COST = 45.0;            // cost of one scrapped piece

type
  TLayaOvenForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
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
    btnPlan: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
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

    // three recipes: (T1,t1) single stage; the third is two stages (T1,t1)+(T2,t2)
    FSeg: array[0..2] of Integer;
    FT1, FS1, FT2, FS2: array[0..2] of Double;
    FPass: array[0..2] of Double;
    FEnergy: array[0..2] of Double;
    FCap: array[0..2] of Double;
    FLoss: array[0..2] of Double;
    FWeff: array[0..2] of Double;          // equivalent temperature, for the marker

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure ComputeAll;
    procedure ComputeOne(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  NegCost(const m: Integer): Double;
    function  WanStr(const V: Double): string;
    function  PassOf(const T, S: Double): Double;
    function  PassColor(const p: Double): TColor;
    function  CellX(const j: Integer): Integer;
    function  CellY(const i: Integer): Integer;
    procedure Render;
    procedure DrawHeat(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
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
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaOvenForm: TLayaOvenForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaOvenForm.SetupData;
begin
  // 1. what the veteran says: 180 C x 20 min
  FSeg[0] := 1; FT1[0] := 180; FS1[0] := 20;
  // 2. the window centre: 176 C x 16 min
  FSeg[1] := 1; FT1[1] := 176; FS1[1] := 16;
  // 3. two stages: 150 C pre-heat 6 min, then 195 C cure 8 min
  FSeg[2] := 2; FT1[2] := 150; FS1[2] := 6; FT2[2] := 195; FS2[2] := 8;
end;

function TLayaOvenForm.PassOf(const T, S: Double): Double;
var
  p: Double;
begin
  p := PASS_BASE - 0.020 * (T - TOPT) * (T - TOPT) - 0.45 * (S - SOPT) * (S - SOPT)
       + 0.010 * (T - TOPT) * (S - SOPT);
  if p < 30 then p := 30;
  if p > 99 then p := 99;
  Result := p;
end;

procedure TLayaOvenForm.ComputeOne(const m: Integer);
var
  w: Double;
begin
  if FSeg[m] = 1 then
    begin
      FPass[m] := PassOf(FT1[m], FS1[m]);
      w := (FT1[m] - 25) * FS1[m];
      FWeff[m] := FT1[m];
    end
  else
    begin
      // two stages: fold (T-25)*t into one equivalent temperature point
      FPass[m] := 97.5;
      w := (FT1[m] - 25) * FS1[m] + (FT2[m] - 25) * FS2[m];
      FWeff[m] := FT2[m];
    end;

  FEnergy[m] := w * 0.004;                       // kWh per piece
  FCap[m] := 40.0 * 480.0 / (FS1[m] + FS2[m] * Ord(FSeg[m] = 2) + 5.0);
  FLoss[m] := MONTH_QTY * (100 - FPass[m]) / 100 * UNIT_COST;
end;

procedure TLayaOvenForm.ComputeAll;
var
  m: Integer;
begin
  for m := 0 to 2 do ComputeOne(m);
  PickLocal;
end;

function TLayaOvenForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FPass[m] >= 96.0 - 0.001) and (FEnergy[m] <= 10.0 + 0.001) and (FCap[m] >= 950.0 - 0.001);
end;

function TLayaOvenForm.NegCost(const m: Integer): Double;
begin
  case m of
    1: Result := 0;             // only changes the set point
    2: Result := 12000;         // extra control stage plus re-calibration
  else
    Result := 0;
  end;
end;

procedure TLayaOvenForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (NegCost(m) < NegCost(best)) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FPass[m] > FPass[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaOvenForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 窗口中心设定';
    2: Result := '③ 分段控温';
  else
    Result := '① 老师傅 180×20';
  end;
end;

function TLayaOvenForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'center';
    2: Result := 'twostep';
  else
    Result := 'old180';
  end;
end;

function TLayaOvenForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'center' then Result := 1
  else if k = 'twostep' then Result := 2
  else Result := 0;
end;

function TLayaOvenForm.WanStr(const V: Double): string;
begin
  if Abs(V) >= 10000 then Result := Format('%.1f 万', [V / 10000])
  else Result := Format('%.0f 元', [V]);
end;

function TLayaOvenForm.PassColor(const p: Double): TColor;
begin
  if p >= 97 then Result := MakeRGB(42, 128, 84)
  else if p >= 95 then Result := MakeRGB(104, 172, 120)
  else if p >= 92 then Result := MakeRGB(178, 206, 132)
  else if p >= 88 then Result := MakeRGB(238, 210, 120)
  else if p >= 84 then Result := MakeRGB(238, 168, 104)
  else Result := MakeRGB(214, 106, 94);
end;

function TLayaOvenForm.CellX(const j: Integer): Integer;
begin
  Result := GX0 + j * CW;
end;

function TLayaOvenForm.CellY(const i: Integer): Integer;
begin
  Result := GY0 + i * CH;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaOvenForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  合格 %.1f%%  ·  %.1f kWh/件  ·  %.0f 件/日  ·  月废品 %s',
    [PlanName(FPlan), FPass[FPlan], FEnergy[FPlan], FCap[FPlan], WanStr(FLoss[FPlan])]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '温度 × 时间的合格率热力图：越绿越稳。中间那块绿区就是工艺窗口，出了这块，烤多少都白烤。');

  FStage := 'heat';
  DrawHeat(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaOvenForm.DrawHeat(const cv: TCanvas);
var
  i, j, x, y, k: Integer;
  T, S, p, pw, ph: Double;
  mx, my: Integer;
  inzone: array[0..NS-1, 0..NT-1] of Boolean;
begin
  // work out the passing region first
  for i := 0 to NS - 1 do
    for j := 0 to NT - 1 do
      inzone[i, j] := PassOf(T0 + j * TSTEP, S0 + i * SSTEP) >= 95.0;

  // cells
  cv.Pen.Style := psClear;
  for i := 0 to NS - 1 do
    for j := 0 to NT - 1 do
      begin
        T := T0 + j * TSTEP;
        S := S0 + i * SSTEP;
        p := PassOf(T, S);
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := PassColor(p);
        cv.FillRect(Rect(CellX(j), CellY(i), CellX(j) + CW - 1, CellY(i) + CH - 1));

        if p >= 88 then
          begin
            cv.Font.Size := 7;
            cv.Font.Style := [];
            cv.Font.Color := clWhite;
            cv.Brush.Style := bsClear;
            cv.TextOut(CellX(j) + 6, CellY(i) + 5, Format('%.0f', [p]));
          end;
      end;
  cv.Pen.Style := psSolid;

  // outline of the passing region (>= 95)
  cv.Pen.Color := MakeRGB(38, 44, 52);
  cv.Pen.Width := 2;
  for i := 0 to NS - 1 do
    for j := 0 to NT - 1 do
      if inzone[i, j] then
        begin
          x := CellX(j); y := CellY(i);
          if (j = 0) or (not inzone[i, j - 1]) then
            begin cv.MoveTo(x, y); cv.LineTo(x, y + CH); end;
          if (j = NT - 1) or (not inzone[i, j + 1]) then
            begin cv.MoveTo(x + CW, y); cv.LineTo(x + CW, y + CH); end;
          if (i = 0) or (not inzone[i - 1, j]) then
            begin cv.MoveTo(x, y); cv.LineTo(x + CW, y); end;
          if (i = NS - 1) or (not inzone[i + 1, j]) then
            begin cv.MoveTo(x, y + CH); cv.LineTo(x + CW, y + CH); end;
        end;
  cv.Pen.Width := 1;

  // axis labels
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.Brush.Style := bsClear;
  for j := 0 to NT - 1 do
    cv.TextOut(CellX(j) + 12, GY0 + NS * CH + 4, Format('%d', [T0 + j * TSTEP]));
  for i := 0 to NS - 1 do
    cv.TextOut(GX0 - 20, CellY(i) + 5, Format('%d', [S0 + i * SSTEP]));

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(80, 84, 92);
  cv.TextOut(GX0 + NT * CW div 2 - 46, GY0 + NS * CH + 18, '炉温 °C  →');
  cv.TextOut(GX0 - 90, GY0 + NS * CH div 2 - 8, '时间 min');

  // circles for recipes 1 and 2; recipe 3 is a two-stage cycle, off this plane
  for k := 0 to 1 do
    begin
      mx := GX0 + Round((FT1[k] - T0) / TSTEP * CW) + CW div 2;
      my := GY0 + Round((FS1[k] - S0) / SSTEP * CH) + CH div 2;

      if k = FPlan then
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := clWhite;
          cv.Pen.Width := 3;
          cv.Ellipse(mx - 11, my - 11, mx + 11, my + 11);
          cv.Pen.Color := MakeRGB(30, 36, 44);
          cv.Pen.Width := 2;
          cv.Ellipse(mx - 13, my - 13, mx + 13, my + 13);
          cv.Pen.Width := 1;

          cv.Font.Size := 8;
          cv.Font.Style := [fsBold];
          cv.Font.Color := clWhite;
          cv.TextOut(mx - 4, my - 6, IntToStr(k + 1));
        end
      else
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := MakeRGB(120, 126, 134);
          cv.Pen.Width := 1;
          cv.Pen.Style := psDot;
          cv.Ellipse(mx - 8, my - 8, mx + 8, my + 8);
          cv.Pen.Style := psSolid;
          cv.Font.Size := 7;
          cv.Font.Style := [fsBold];
          cv.Font.Color := MakeRGB(120, 126, 134);
          cv.TextOut(mx - 3, my - 5, IntToStr(k + 1));
        end;
    end;

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(96, 100, 108);
  cv.Brush.Style := bsClear;
  cv.TextOut(GX0 - 68, GY0 + NS * CH + 36,
    '③ 分段控温（先低温预烘、再高温固化）不落在这张二维平面上 —— 它不是换个点，是换了个面。');

  // legend: vertical colour band on the right
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(64, 68, 76);
  cv.TextOut(508, GY0 - 2, '合格率');
  for k := 0 to 5 do
    begin
      pw := 99 - k * 3;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := PassColor(pw);
      cv.FillRect(Rect(508, GY0 + 16 + k * 18, 528, GY0 + 32 + k * 18));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(96, 100, 108);
      cv.TextOut(534, GY0 + 19 + k * 18, Format('≥%.0f%%', [pw]));
    end;

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(130, 134, 140);
  cv.TextOut(508, GY0 + 130, '黑框 = 合格区');
  cv.TextOut(508, GY0 + 144, '（≥95%）');
  cv.TextOut(508, GY0 + 164, '圆圈 = 三档设定');
end;

procedure TLayaOvenForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(20, 396, '三种烤法：单件能耗（条越短越好，红线 10 kWh）');

  for m := 0 to 2 do
    begin
      y0 := 412 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(20, y0 + 2, PlanName(m));

      w := Round(FEnergy[m] / 18 * 170);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(216, y0, 216 + w, y0 + 18));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(216 + w + 5, y0 + 1, Format('%.1f kWh · 合格 %.1f%% · 产能 %.0f 件/日',
        [FEnergy[m], FPass[m], FCap[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := 216 + Round(10.0 / 18 * 170);
  cv.MoveTo(y0, 406);
  cv.LineTo(y0, 482);
end;

procedure TLayaOvenForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(20, 494, Format('结论：180°C × 20 min 落在绿区的右上角外面 —— 烤过头了。合格率只有 %.1f%%，一年白扔 %s。',
      [FPass[0], WanStr(FLoss[0] * 12)]))
  else if FPlan = 1 then
    cv.TextOut(20, 494, Format('结论：挪到窗口中心，合格率回到 %.1f%%，可一批要 %.0f 分钟、产能只到 %.0f 件 —— 差 %.0f 件没达标。',
      [FPass[1], FS1[1] + 5, FCap[1], 950 - FCap[1]]))
  else
    cv.TextOut(20, 494, Format('结论：分段烤 —— 先 150°C 预烘再 195°C 固化，合格率 %.1f%%、能耗 %.1f kWh、产能 %.0f 件，三项全过。',
      [FPass[2], FEnergy[2], FCap[2]]));

  cv.TextOut(20, 512, '判据：合格率 ≥96% 且 单件能耗 ≤10 kWh 且 日产能 ≥950 件 —— 只有 ③ 三条都过。');
  cv.TextOut(20, 530, Format('月废品损失：① %s / ② %s / ③ %s。',
    [WanStr(FLoss[0]), WanStr(FLoss[1]), WanStr(FLoss[2])]));
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaOvenForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f%%', [FPass[m]]);
  lblV2.Caption := Format('%.1f kWh', [FEnergy[m]]);
  lblV3.Caption := Format('%.0f 件', [FCap[m]]);
  lblV4.Caption := WanStr(FLoss[m]);
  if OkPlan(m) then lblV1.Font.Color := MakeRGB(28, 118, 74)
  else lblV1.Font.Color := MakeRGB(178, 62, 52);

  lblRule.Caption :=
    '为什么废品总记在"漆的问题"上：' + LineEnding +
    '· 烤不够就掉漆、硬度不够；烤过头就起泡、色差 —— 两种废法长得不一样，但都归"漆"。' + LineEnding +
    '· 绿区不是一个大方块，是个斜着的椭圆：温度高一点，时间就要短一点。' + LineEnding +
    '· 老设定 180×20 在椭圆右上方外面，差 4 度 4 分钟，合格率就掉了 7 个点。' + LineEnding +
    '· 分段烤能同时压低能耗和时间：前段低温挥发溶剂，后段高温固化，比一段到底省 30%' + LineEnding +
    '  电，还少 3 分钟节拍。';
end;

procedure TLayaOvenForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i, j: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        sl.Add(Format('pass_%s|%.2f', [KeyOf(m), FPass[m]]));
        sl.Add(Format('energy_%s|%.3f', [KeyOf(m), FEnergy[m]]));
        sl.Add(Format('cap_%s|%.1f', [KeyOf(m), FCap[m]]));
        sl.Add(Format('loss_%s|%.1f', [KeyOf(m), FLoss[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    for i := 0 to NS - 1 do
      for j := 0 to NT - 1 do
        sl.Add(Format('cell_%d_%d|%d|%d|%.2f', [i, j, S0 + i * SSTEP, T0 + j * TSTEP,
          PassOf(T0 + j * TSTEP, S0 + i * SSTEP)]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaOvenForm.SaveScreenshot;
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

procedure TLayaOvenForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaOvenForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaOvenForm.AttachService;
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

procedure TLayaOvenForm.AttachWork;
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

procedure TLayaOvenForm.AttachDone;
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

procedure TLayaOvenForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaOvenForm.btnAdviceClick(Sender: TObject);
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
    'A paint shop runs a curing oven. Product quality depends on oven temperature and dwell ' +
    'time: too hot or too long burns the coating, too cool or too short leaves it undercured. ' +
    'A quality map over temperature 140 to 220 degrees Celsius and dwell time 8 to 26 minutes ' +
    'shows a stable green zone whose centre is about %.0f degrees and %.0f minutes. ' +
    'The veteran operator still runs 180 degrees for 20 minutes, a setting inherited from an ' +
    'older oven, which sits outside the stable zone: pass rate only %.1f percent, monthly scrap ' +
    'loss %.0f CNY, unit energy %.1f kWh, throughput %.0f pieces a day. ' +
    'Option center simply sets the oven to the centre of the green zone, which restores the ' +
    'pass rate to %.1f percent, but one batch then takes 21 minutes, so throughput only reaches ' +
    '%.0f pieces a day and misses the 950 target. ' +
    'Option twostep splits the cycle into a 150 degree pre-heat of 6 minutes followed by a 195 ' +
    'degree cure of 8 minutes, costing 12000 CNY for an extra control step and re-calibration; ' +
    'it reaches a pass rate of %.1f percent, %.1f kWh per piece and %.0f pieces a day. ' +
    'The shop requires a pass rate of at least 96 percent, unit energy at most 10 kWh and ' +
    'throughput at least 950 pieces a day. ' +
    'Question: which curing recipe should the shop adopt?',
    [TOPT, SOPT, FPass[0], FLoss[0], FEnergy[0], FCap[0],
     FPass[1], FCap[1], FPass[2], FEnergy[2], FCap[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the curing recipe the paint shop should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'old180',
    'Keep the inherited 180 degrees for 20 minutes setting, which lies outside the stable zone ' +
    'and wastes scrap');
  LayaChoiceOption(FQuestions.O['act'], 'center',
    'Move to the centre of the green zone, which fixes quality but raises energy because of ' +
    'door heat loss and still misses the throughput target');
  LayaChoiceOption(FQuestions.O['act'], 'twostep',
    'Split into a pre-heat and a cure stage, the only recipe meeting quality, energy and ' +
    'throughput targets at once');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 合格 %.1f%% / %.1f kWh / %.0f 件（达标 %d）',
    [FKey, FPass[mi], FEnergy[mi], FCap[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这张热力图…）';
  TLayaBusy.Show(Self, '正在算工艺窗口…', '9 个温度档 × 10 个时间档');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaOvenForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaOvenForm.AdviceDone;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由工艺员最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaOvenForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 合格 %.1f%% / %.1f kWh / %.0f 件',
    [PlanName(FPlan), FPass[FPlan], FEnergy[FPlan], FCap[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaOvenForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 9 个温度档 × 10 个时间档，窗口中心 176°C × 16 min');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 合格 %.1f%%，能耗 %.2f kWh，产能 %.0f 件/日，月废品 %s（达标 %d）',
            [PlanName(m), FPass[m], FEnergy[m], FCap[m], WanStr(FLoss[m]), Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
        Render;
        UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

procedure TLayaOvenForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 2;
  FKey := 'twostep';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    SetupData;
    ComputeAll;
    FLog.Write_('step       : compute ok');

    LayoutAll;
    Render;
    UpdateKpi;
    FLog.Write_('step       : ui+render ok');

    FClient := nil; FManager := nil;
    FState := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
    lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

    LogLine(Format('start     : ①%.1f%% / ②%.1f%% / ③%.1f%%（本机 %s）',
      [FPass[0], FPass[1], FPass[2], FKey]));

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

procedure TLayaOvenForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaOvenForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaOvenForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaOvenForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
