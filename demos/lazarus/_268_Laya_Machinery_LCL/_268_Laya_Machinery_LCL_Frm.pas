unit _268_Laya_Machinery_LCL_Frm;
// ============================================================================
//  _268_Laya_Machinery - eight criteria to pick one air compressor, and the
//  cheapest one wins again
//
//  A small factory needs a compressor delivering 3.2 cubic metres per minute.
//  Eight suppliers sent eight quotes with eight criteria each. The owner cannot
//  read all of them, so the choice normally collapses to "the cheapest" or "the
//  one the salesman pushed". But a compressor is an electricity hog: two
//  ten-thousand CNY saved on the machine can cost eight more over five years.
//
//  Visual: parallel coordinates. Eight vertical axes are the eight criteria, one
//  polyline per model. The line that looks highest is not automatically the best
//  - it may only be high on a couple of axes and sit at the bottom on others.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; the item name array
//  is only ever used for labels, so plain strings are enough.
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

  NM = 8;                      // eight models
  NX = 8;                      // eight criteria

  AX0 = 78; ASTEP = 70;        // positions of the eight vertical axes
  AY_TOP = 102; AY_BOT = 362;

  NEED_FLOW = 3.2;             // required free air delivery, m3/min (hard gate)
  HOURS = 4000.0;              // running hours per year
  KWH = 0.65;                  // electricity price, CNY per kWh
  YEARS = 5.0;

  COST_MAX = 40.0;             // full scale of the cost bar, ten-thousand CNY

type
  TLayaMachineryForm = class(TForm)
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

    FName: array[0..NM-1] of string;
    FPrice, FSpower, FFlow, FNoise, FArea, FSvc, FWarr, FLead: array[0..NM-1] of Double;
    FTotal, FScore, FPower: array[0..NM-1] of Double;
    FEligible: array[0..NM-1] of Boolean;
    FMin, FMax: array[0..NX-1] of Double;
    FBetter: array[0..NX-1] of Integer;
    FWeight: array[0..NX-1] of Double;

    FSel: array[0..2] of Integer;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    procedure SortSel;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  WanStr(const V: Double): string;
    function  NormOf(const j: Integer; const v: Double): Double;
    function  RawOf(const i, j: Integer): Double;
    function  YOf(const v: Double): Integer;
    function  XOf(const j: Integer): Integer;
    procedure Render;
    procedure DrawParallel(const cv: TCanvas);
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
  LayaMachineryForm: TLayaMachineryForm;

implementation

{$R *.lfm}

const
  XNAME: array[0..NX-1] of string = ('价格', '比功率', '排气量', '噪声', '占地', '售后', '保修', '交期');
  XSHORT: array[0..NX-1] of string = ('万', 'kW', 'm³', 'dB', '㎡', 'h', '年', '天');

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaMachineryForm.SetupData;
var
  i, j: Integer;
begin
  FName[0] := 'A'; FPrice[0] := 7.2;  FSpower[0] := 7.6; FFlow[0] := 3.2; FNoise[0] := 78; FArea[0] := 2.1; FSvc[0] := 48; FWarr[0] := 1; FLead[0] := 30;
  FName[1] := 'B'; FPrice[1] := 9.0;  FSpower[1] := 5.1; FFlow[1] := 3.4; FNoise[1] := 72; FArea[1] := 2.4; FSvc[1] := 24; FWarr[1] := 2; FLead[1] := 20;
  FName[2] := 'C'; FPrice[2] := 12.5; FSpower[2] := 4.9; FFlow[2] := 3.6; FNoise[2] := 68; FArea[2] := 2.6; FSvc[2] := 12; FWarr[2] := 3; FLead[2] := 15;
  FName[3] := 'D'; FPrice[3] := 9.6;  FSpower[3] := 5.9; FFlow[3] := 3.2; FNoise[3] := 74; FArea[3] := 2.0; FSvc[3] := 28; FWarr[3] := 2; FLead[3] := 25;
  FName[4] := 'E'; FPrice[4] := 14.2; FSpower[4] := 4.4; FFlow[4] := 4.0; FNoise[4] := 66; FArea[4] := 3.0; FSvc[4] := 8;  FWarr[4] := 3; FLead[4] := 12;
  FName[5] := 'F'; FPrice[5] := 10.6; FSpower[5] := 5.6; FFlow[5] := 3.3; FNoise[5] := 70; FArea[5] := 2.2; FSvc[5] := 20; FWarr[5] := 2; FLead[5] := 18;
  FName[6] := 'G'; FPrice[6] := 11.8; FSpower[6] := 5.0; FFlow[6] := 3.6; FNoise[6] := 73; FArea[6] := 2.7; FSvc[6] := 16; FWarr[6] := 3; FLead[6] := 22;
  FName[7] := 'H'; FPrice[7] := 9.0;  FSpower[7] := 7.8; FFlow[7] := 3.0; FNoise[7] := 82; FArea[7] := 1.8; FSvc[7] := 40; FWarr[7] := 1; FLead[7] := 28;

  FBetter[0] := -1; FWeight[0] := 0.30;   // price, lower is better
  FBetter[1] := -1; FWeight[1] := 0.38;   // specific power, lower is better
  FBetter[2] := 1;  FWeight[2] := 0.00;   // free air delivery, gate only, no score
  FBetter[3] := -1; FWeight[3] := 0.06;   // noise
  FBetter[4] := -1; FWeight[4] := 0.05;   // floor space
  FBetter[5] := -1; FWeight[5] := 0.09;   // after-sales response
  FBetter[6] := 1;  FWeight[6] := 0.06;   // warranty
  FBetter[7] := -1; FWeight[7] := 0.06;   // lead time

  for i := 0 to NM - 1 do
    FEligible[i] := FFlow[i] >= NEED_FLOW - 0.001;

  // only eligible models set the scale, so a rejected unit cannot skew it
  for j := 0 to NX - 1 do
    begin
      FMin[j] := 1e18; FMax[j] := -1e18;
      for i := 0 to NM - 1 do
        if FEligible[i] then
          begin
            if RawOf(i, j) < FMin[j] then FMin[j] := RawOf(i, j);
            if RawOf(i, j) > FMax[j] then FMax[j] := RawOf(i, j);
          end;
    end;

  for i := 0 to NM - 1 do
    begin
      // shaft power = specific power x flow; five-year cost = price + five years of power
      FPower[i] := FSpower[i] * FFlow[i];
      FTotal[i] := FPrice[i] + YEARS * FPower[i] * HOURS * KWH / 10000;
      FScore[i] := 0;
      for j := 0 to NX - 1 do
        FScore[i] := FScore[i] + FWeight[j] * NormOf(j, RawOf(i, j));
    end;
end;

function TLayaMachineryForm.RawOf(const i, j: Integer): Double;
begin
  case j of
    0: Result := FPrice[i];
    1: Result := FSpower[i];
    2: Result := FFlow[i];
    3: Result := FNoise[i];
    4: Result := FArea[i];
    5: Result := FSvc[i];
    6: Result := FWarr[i];
    7: Result := FLead[i];
  else
    Result := 0;
  end;
end;

function TLayaMachineryForm.NormOf(const j: Integer; const v: Double): Double;
var
  lo, hi: Double;
begin
  lo := FMin[j]; hi := FMax[j];
  if hi - lo < 1e-9 then Result := 1
  else if FBetter[j] > 0 then Result := (v - lo) / (hi - lo)
  else Result := (hi - v) / (hi - lo);
  if Result < 0 then Result := 0;
  if Result > 1 then Result := 1;
end;

function TLayaMachineryForm.XOf(const j: Integer): Integer;
begin
  Result := AX0 + j * ASTEP;
end;

function TLayaMachineryForm.YOf(const v: Double): Integer;
begin
  Result := AY_BOT - Round(v * (AY_BOT - AY_TOP));
end;

procedure TLayaMachineryForm.ComputeAll;
var
  i, k: Integer;
  lowp, best: Double;
begin
  // 1. quote only: cheapest eligible model
  k := -1;
  for i := 0 to NM - 1 do
    if FEligible[i] then
      if (k < 0) or (FPrice[i] < FPrice[k]) then k := i;
  FSel[0] := k;

  // 2. efficiency only: lowest specific power
  k := -1; lowp := 1e18;
  for i := 0 to NM - 1 do
    if FEligible[i] and (FSpower[i] < lowp) then
      begin lowp := FSpower[i]; k := i; end;
  FSel[1] := k;

  // 3. highest weighted score over the eight criteria
  k := -1; best := -1e18;
  for i := 0 to NM - 1 do
    if FEligible[i] and (FScore[i] > best) then
      begin best := FScore[i]; k := i; end;
  FSel[2] := k;

  PickLocal;
end;

function TLayaMachineryForm.OkPlan(const m: Integer): Boolean;
var
  s: Integer;
begin
  s := FSel[m];
  if s < 0 then Result := False
  else Result := (FTotal[s] <= 34.0 + 0.001) and (FSvc[s] <= 30.0 + 0.001);
end;

procedure TLayaMachineryForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FTotal[FSel[m]] < FTotal[FSel[best]]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FTotal[FSel[m]] < FTotal[FSel[best]] then best := m;
    end;
  FKey := KeyOf(best);
end;

procedure TLayaMachineryForm.SortSel;
begin
  // nothing to sort: FSel already carries the three plan winners in order
end;

function TLayaMachineryForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只看能效（比功率最低）';
    2: Result := '③ 八指标加权综合';
  else
    Result := '① 只看报价（最便宜那台）';
  end;
end;

function TLayaMachineryForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'lowpower';
    2: Result := 'composite';
  else
    Result := 'cheap';
  end;
end;

function TLayaMachineryForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'lowpower' then Result := 1
  else if k = 'composite' then Result := 2
  else Result := 0;
end;

function TLayaMachineryForm.WanStr(const V: Double): string;
begin
  Result := Format('%.1f 万', [V]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaMachineryForm.Render;
var
  cv: TCanvas;
  s: Integer;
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

  s := FSel[FPlan];
  cv.TextOut(10, 4, Format('%s  ·  选中 %s 型  ·  五年总成本 %s  ·  比功率 %.1f  ·  售后 %.0f 小时',
    [PlanName(FPlan), FName[s], WanStr(FTotal[s]), FSpower[s], FSvc[s]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '平行坐标：8 条竖轴就是 8 个指标，一台机器一条折线。越靠上越好 —— 但没有一条线能全在上面。');

  FStage := 'parallel';
  DrawParallel(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaMachineryForm.DrawParallel(const cv: TCanvas);
var
  i, j, x1, y1: Integer;
  sel: Integer;
begin
  sel := FSel[FPlan];

  // axes
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  for j := 0 to NX - 1 do
    begin
      x1 := XOf(j);
      cv.Pen.Color := MakeRGB(178, 184, 192);
      cv.Pen.Width := 1;
      cv.MoveTo(x1, AY_TOP);
      cv.LineTo(x1, AY_BOT);

      cv.Font.Color := MakeRGB(64, 68, 76);
      cv.TextOut(x1 - (Length(XNAME[j]) * 11) div 2, AY_TOP - 26, XNAME[j]);
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(146, 150, 158);
      cv.TextOut(x1 - 28, AY_BOT + 6, Format('%.1f~%.1f%s', [FMin[j], FMax[j], XSHORT[j]]));
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
    end;

  // rejected models first: dashed, pale red
  for i := 0 to NM - 1 do
    if not FEligible[i] then
      begin
        cv.Pen.Color := MakeRGB(226, 176, 170);
        cv.Pen.Width := 1;
        cv.Pen.Style := psDash;
        for j := 0 to NX - 1 do
          begin
            x1 := XOf(j); y1 := YOf(NormOf(j, RawOf(i, j)));
            if j = 0 then cv.MoveTo(x1, y1)
            else cv.LineTo(x1, y1);
          end;
        cv.Pen.Style := psSolid;
      end;

  // other candidates: pale grey
  for i := 0 to NM - 1 do
    if FEligible[i] and (i <> sel) then
      begin
        cv.Pen.Color := MakeRGB(200, 206, 214);
        cv.Pen.Width := 1;
        for j := 0 to NX - 1 do
          begin
            x1 := XOf(j); y1 := YOf(NormOf(j, RawOf(i, j)));
            if j = 0 then cv.MoveTo(x1, y1)
            else cv.LineTo(x1, y1);
          end;
      end;

  // the chosen one: thick green line with nodes
  cv.Pen.Color := MakeRGB(46, 132, 88);
  cv.Pen.Width := 3;
  for j := 0 to NX - 1 do
    begin
      x1 := XOf(j); y1 := YOf(NormOf(j, RawOf(sel, j)));
      if j = 0 then cv.MoveTo(x1, y1)
      else cv.LineTo(x1, y1);
    end;
  cv.Pen.Width := 1;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(46, 132, 88);
  cv.Pen.Color := clWhite;
  for j := 0 to NX - 1 do
    begin
      x1 := XOf(j); y1 := YOf(NormOf(j, RawOf(sel, j)));
      cv.Ellipse(x1 - 4, y1 - 4, x1 + 5, y1 + 5);
    end;

  // model letters, next to the first axis
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  for i := 0 to NM - 1 do
    begin
      y1 := YOf(NormOf(0, RawOf(i, 0)));
      if not FEligible[i] then cv.Font.Color := MakeRGB(214, 150, 144)
      else if i = sel then cv.Font.Color := MakeRGB(36, 112, 74)
      else cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(AX0 - 44, y1 - 7, FName[i]);
      if i = sel then
        cv.TextOut(AX0 - 44, y1 - 18, '★');
    end;

  // footnote
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(AX0 - 44, AY_BOT + 26, Format('H 型排气量 3.0 < 需求 %.1f，直接出局；★ = 当前选中', [NEED_FLOW]));
end;

procedure TLayaMachineryForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, s: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(20, 420, '三种挑法：五年总成本（含电费，条越短越好，红线 34 万）');

  for m := 0 to 2 do
    begin
      y0 := 436 + m * 26;
      s := FSel[m];
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(20, y0 + 3, PlanName(m));

      w := Round(FTotal[s] / COST_MAX * 200);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(226, y0, 226 + w, y0 + 19));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(226 + w + 6, y0 + 1, Format('%s（%s 型）· 采购 %.1f 万 · 售后 %.0f 小时',
        [WanStr(FTotal[s]), FName[s], FPrice[s], FSvc[s]]));
    end;

  // threshold line
  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := 226 + Round(34.0 / COST_MAX * 200);
  cv.MoveTo(y0, 430);
  cv.LineTo(y0, 512);
end;

procedure TLayaMachineryForm.DrawVerdict(const cv: TCanvas);
var
  s0, s1, s2: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
  cv.Brush.Style := bsClear;
  s0 := FSel[0]; s1 := FSel[1]; s2 := FSel[2];

  if FPlan = 0 then
    cv.TextOut(20, 522, Format('结论：%s 型报价最低（%.1f 万），可它比功率 %.1f 最费电 —— 五年下来 %s，比省下的采购钱多花 %.1f 万。',
      [FName[s0], FPrice[s0], FSpower[s0], WanStr(FTotal[s0]), FTotal[s0] - FTotal[s2]]))
  else if FPlan = 1 then
    cv.TextOut(20, 522, Format('结论：%s 型比功率 %.1f 最省电，五年电费只要 %.1f 万，可采购价 %.1f 万压着成本 —— 总账 %s，还是差一口气。',
      [FName[s1], FSpower[s1], YEARS * FPower[s1] * HOURS * KWH / 10000, FPrice[s1], WanStr(FTotal[s1])]))
  else
    cv.TextOut(20, 522, Format('结论：%s 型八项加权第一，五年总成本 %s、售后 %.0f 小时，比"最便宜"那台省 %.1f 万。',
      [FName[s2], WanStr(FTotal[s2]), FSvc[s2], FTotal[s0] - FTotal[s2]]));

  cv.TextOut(20, 540, '判据：五年总成本 ≤34 万 且 售后 ≤30 小时 —— 三种挑法里只有 ③ 两条都过。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaMachineryForm.UpdateKpi;
var
  s: Integer;
begin
  s := FSel[FPlan];
  lblV1.Caption := FName[s] + ' 型';
  lblV2.Caption := WanStr(FTotal[s]);
  lblV3.Caption := Format('%.1f', [FSpower[s]]);
  lblV4.Caption := Format('%.0f h', [FSvc[s]]);
  if OkPlan(FPlan) then lblV1.Font.Color := MakeRGB(28, 118, 74)
  else lblV1.Font.Color := MakeRGB(178, 62, 52);

  lblRule.Caption :=
    '为什么"看报价选"会亏：' + LineEnding +
    '· 空压机的钱不在机器上，在电表上 —— 五年电费普遍是采购价的 2~3 倍；' + LineEnding +
    '· 比功率差 1 kW/(m³/min)，按 3.2 m³/min、4000 h、0.65 元算，一年就差 8300 元；' + LineEnding +
    '· 折算五年，报价差 1.8 万完全会被电费吃掉；' + LineEnding +
    '· 但也不能只看能效 —— 高价机把采购成本推上去，售后慢一出事就停线。' + LineEnding +
    '· 八指标加权才是"总账"：把每个指标拉成 0~1，按重要性配权重，谁高选谁。';
end;

procedure TLayaMachineryForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        i := FSel[m];
        sl.Add(Format('plan_%s|%s|%.2f|%.2f|%.0f|%.3f',
          [KeyOf(m), FName[i], FPrice[i], FTotal[i], FSvc[i], FScore[i]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    for i := 0 to NM - 1 do
      sl.Add(Format('m_%s|%.2f|%.2f|%.2f|%.0f|%.2f|%.0f|%.0f|%.0f|%.2f|%.4f|%d',
        [FName[i], FPrice[i], FSpower[i], FFlow[i], FNoise[i], FArea[i], FSvc[i],
         FWarr[i], FLead[i], FTotal[i], FScore[i], Ord(FEligible[i])]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaMachineryForm.SaveScreenshot;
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

procedure TLayaMachineryForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaMachineryForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaMachineryForm.AttachService;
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

procedure TLayaMachineryForm.AttachWork;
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

procedure TLayaMachineryForm.AttachDone;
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

procedure TLayaMachineryForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaMachineryForm.btnAdviceClick(Sender: TObject);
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
    'A small factory needs one air compressor delivering at least %.1f cubic metres per ' +
    'minute. Eight suppliers quoted eight models. The decision has to cover eight criteria: ' +
    'purchase price in ten-thousand CNY, specific power in kW per cubic metre per minute, ' +
    'free air delivery, noise, floor space, after-sales response in hours, warranty in years ' +
    'and delivery lead time in days. Each machine runs %.0f hours a year and electricity ' +
    'costs %.2f CNY per kWh. Because a compressor is an electricity hog, the purchase price is ' +
    'only a fraction of the five-year cost: five-year total cost equals price plus electricity. ' +
    'Model A is the cheapest at %.1f, but its specific power of %.1f makes its five-year total ' +
    'cost %.1f. Model C has the lowest specific power at %.1f, but its purchase price of %.1f ' +
    'pushes its five-year total cost to %.1f. Model B is neither the cheapest nor the most ' +
    'efficient, yet the weighted score over all eight criteria puts it first, with a five-year ' +
    'total cost of %.1f and after-sales response of %.0f hours. ' +
    'The owner requires a five-year total cost of at most 34 and an after-sales response of at ' +
    'most 30 hours. ' +
    'Question: which model should the owner buy?',
    [NEED_FLOW, HOURS, KWH,
     FPrice[FSel[0]], FSpower[FSel[0]], FTotal[FSel[0]],
     FSpower[FSel[1]], FPrice[FSel[1]], FTotal[FSel[1]],
     FTotal[FSel[2]], FSvc[FSel[2]]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the compressor model the owner should buy.');
  LayaChoiceOption(FQuestions.O['act'], 'cheap',
    'Buy the cheapest quoted model, which has the highest specific power and the worst ' +
    'five-year total cost');
  LayaChoiceOption(FQuestions.O['act'], 'lowpower',
    'Buy the model with the lowest specific power, which saves electricity but carries the ' +
    'highest purchase price');
  LayaChoiceOption(FQuestions.O['act'], 'composite',
    'Buy the model that ranks first on the weighted score across all eight criteria, the only ' +
    'one meeting both cost and service requirements');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → %s 型 / 五年 %.1f 万 / 售后 %.0f h（达标 %d）',
    [FKey, FName[FSel[mi]], FTotal[FSel[mi]], FSvc[FSel[mi]], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在比这 8 台机器…）';
  TLayaBusy.Show(Self, '正在比指标…', '8 个型号 × 8 个指标');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaMachineryForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaMachineryForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaMachineryForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → %s 型 / 五年 %.1f 万',
    [PlanName(FPlan), FName[FSel[FPlan]], FTotal[FSel[FPlan]]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaMachineryForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 8 个型号 / 8 个指标 / 需求 3.2 m³/min / 5 年 × 4000 h');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → %s 型，采购 %.1f 万，五年 %.1f 万，比功率 %.1f，售后 %.0f h（达标 %d）',
            [PlanName(m), FName[FSel[m]], FPrice[FSel[m]], FTotal[FSel[m]],
             FSpower[FSel[m]], FSvc[FSel[m]], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 评分第一 %s（%.4f），本机 %s',
          [FName[FSel[2]], FScore[FSel[2]], FKey]));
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

procedure TLayaMachineryForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 2;
  FKey := 'composite';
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

    LogLine(Format('start     : ①%s/%.1f 万 · ②%s/%.1f 万 · ③%s/%.1f 万（本机 %s）',
      [FName[FSel[0]], FTotal[FSel[0]], FName[FSel[1]], FTotal[FSel[1]],
       FName[FSel[2]], FTotal[FSel[2]], FKey]));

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

procedure TLayaMachineryForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaMachineryForm.FormDestroy(Sender: TObject);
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

procedure TLayaMachineryForm.LayoutAll;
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

procedure TLayaMachineryForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
