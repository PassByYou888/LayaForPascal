unit _256_Laya_RiceBowl_LCL_Frm;
// ============================================================================
//  _256_Laya_RiceBowl - a 28 CNY rice bowl: what the owner really keeps
//
//  A 40 square metre shop in Chengdu sells 180 rice bowls a day at 28 CNY.
//  Ingredients 9.8, rent 4.8, two cooks 7.5, utilities 1.9; the delivery platform
//  takes 20 percent of the listed price and a box costs 0.4. That leaves 1.6 CNY
//  per bowl - not a joke, the real ledger of a small kitchen. Worse: every 10
//  points of delivery share costs another 0.6 CNY, and at 17 percent the bowl
//  stops earning anything.
//
//  Top half: a waterfall dropping from 28 CNY to 1.6. Bottom half: net profit
//  against delivery share, with the 3 CNY survival line.
//
//  Three plans: (1) keep  (2) delivery price +2 CNY  (3) push self-pickup to 15%
//  Rule: net profit per bowl >= 3 CNY; among those, take the highest.
//
//  Port notes: RGB() -> MakeRGB(); the original paints with Brush.Color set
//  before FillRect, so the same order is kept or the waterfall colours shift.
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

  BASE     = 28.0;    // dine-in price
  C_MAT    = 9.8;     // ingredients
  C_RENT   = 4.8;     // rent, 40 sqm at 3600 a month over 5400 bowls
  C_LABOR  = 7.5;     // two cooks
  C_UTIL   = 1.9;     // utilities
  R_PLAT   = 0.20;    // platform commission
  C_PACK   = 0.4;     // one box
  PER_DAY  = 180;

  ALIVE    = 3.0;     // 3 CNY a bowl is the survival line

  WX0 = 24; WSTEP = 74; WBAR = 56;
  WY0 = 310; WY1 = 66;    // 0 CNY .. 29 CNY

  CX0 = 44; CX1 = 620;    // delivery share 0..60 percent
  CY0 = 462; CY1 = 352;   // 0..4.5 CNY

type
  TLayaRiceBowlForm = class(TForm)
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

    FTake: array[0..2] of Double;    // delivery share
    FPrice: array[0..2] of Double;   // delivery price
    FRev: array[0..2] of Double;     // revenue per bowl
    FPlat: array[0..2] of Double;    // platform commission
    FPack: array[0..2] of Double;    // packaging
    FNet: array[0..2] of Double;     // net profit
    FMon: array[0..2] of Double;     // monthly profit, CNY

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  YOf(const v: Double): Integer;
    function  NetAt(const p, price: Double): Double;
    function  VerdictText: string;
    procedure Render;
    procedure DrawWaterfall(const cv: TCanvas);
    procedure DrawLine(const cv: TCanvas);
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
  LayaRiceBowlForm: TLayaRiceBowlForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

procedure TLayaRiceBowlForm.SetupData;
begin
  FTake[0] := 0.40; FPrice[0] := 28.0;
  FTake[1] := 0.40; FPrice[1] := 30.0;   // delivery 2 CNY dearer
  FTake[2] := 0.15; FPrice[2] := 28.0;   // push self-pickup, delivery down to 15%
end;

function TLayaRiceBowlForm.NetAt(const p, price: Double): Double;
var
  rev: Double;
begin
  rev := (1 - p) * BASE + p * price;
  Result := rev - C_MAT - C_RENT - C_LABOR - C_UTIL - p * price * R_PLAT - p * C_PACK;
end;

procedure TLayaRiceBowlForm.Compute;
var
  m: Integer;
begin
  for m := 0 to 2 do
    begin
      FRev[m] := (1 - FTake[m]) * BASE + FTake[m] * FPrice[m];
      FPlat[m] := FTake[m] * FPrice[m] * R_PLAT;
      FPack[m] := FTake[m] * C_PACK;
      FNet[m] := FRev[m] - C_MAT - C_RENT - C_LABOR - C_UTIL - FPlat[m] - FPack[m];
      FMon[m] := FNet[m] * PER_DAY * 30;
    end;
  PickLocal;
end;

function TLayaRiceBowlForm.OkPlan(const m: Integer): Boolean;
begin
  Result := FNet[m] >= ALIVE - 0.001;
end;

procedure TLayaRiceBowlForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FNet[m] > FNet[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FNet[m] > FNet[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaRiceBowlForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 外卖每单涨 2 元';
    2: Result := '③ 引导自提';
  else
    Result := '① 照现在的卖法';
  end;
end;

function TLayaRiceBowlForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'price';
    2: Result := 'pickup';
  else
    Result := 'keep';
  end;
end;

function TLayaRiceBowlForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'price' then Result := 1
  else if k = 'pickup' then Result := 2
  else Result := 0;
end;

function TLayaRiceBowlForm.YOf(const v: Double): Integer;
begin
  Result := Round(WY0 - v * (WY0 - WY1) / 29.0);
end;

function TLayaRiceBowlForm.VerdictText: string;
begin
  if OkPlan(FPlan) then
    Result := Format('一份净落 %.2f 元，一天 %d 份就是 %.0f 元 —— 这份饭是挣钱的',
      [FNet[FPlan], PER_DAY, FNet[FPlan] * PER_DAY])
  else if FNet[FPlan] < 1.0 then
    Result := Format('一份净落 %.2f 元 —— 卖 28 块挣 %.0f 毛，两个师傅的工资全靠量撑',
      [FNet[FPlan], FNet[FPlan] * 10])
  else
    Result := Format('一份净落 %.2f 元，离 3 元的活命线还差 %.2f 元',
      [FNet[FPlan], ALIVE - FNet[FPlan]]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaRiceBowlForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  卖 %.0f 元 / 一份净落 %.2f 元 / 一天 %d 份 = %.0f 元',
    [PlanName(FPlan), FRev[FPlan], FNet[FPlan], PER_DAY, FNet[FPlan] * PER_DAY]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '上面：这 28 块钱一路被扣成什么（每根柱子就是一级）；下面：外卖占比每涨一点，净利就往下斜。');

  FStage := 'waterfall';
  DrawWaterfall(cv);
  FStage := 'line';
  DrawLine(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaRiceBowlForm.DrawWaterfall(const cv: TCanvas);
const
  NAM: array[0..7] of string = ('售价', '食材', '房租', '人工', '水电燃气', '平台抽成', '餐盒', '净落');
var
  i, x, y1, y2: Integer;
  acc: Double;
  vals: array[0..7] of Double;
begin
  vals[0] := FRev[FPlan];
  vals[1] := C_MAT;
  vals[2] := C_RENT;
  vals[3] := C_LABOR;
  vals[4] := C_UTIL;
  vals[5] := FPlat[FPlan];
  vals[6] := FPack[FPlan];
  vals[7] := FNet[FPlan];

  // the zero baseline
  cv.Pen.Color := MakeRGB(228, 231, 236);
  cv.MoveTo(WX0 - 6, WY0);
  cv.LineTo(WX0 + 8 * WSTEP - 10, WY0);

  acc := 0;
  for i := 0 to 7 do
    begin
      x := WX0 + i * WSTEP + 8;

      if i = 0 then
        begin
          y1 := YOf(0);
          y2 := YOf(vals[0]);
          cv.Brush.Color := MakeRGB(96, 116, 146);
          acc := vals[0];
        end
      else if i = 7 then
        begin
          y1 := YOf(0);
          y2 := YOf(vals[7]);
          if OkPlan(FPlan) then cv.Brush.Color := MakeRGB(74, 148, 110)
          else cv.Brush.Color := MakeRGB(196, 96, 88);
          acc := vals[7];
        end
      else
        begin
          y1 := YOf(acc);
          y2 := YOf(acc - vals[i]);
          cv.Brush.Color := MakeRGB(226, 152, 128);
          acc := acc - vals[i];
        end;

      cv.Brush.Style := bsSolid;
      cv.FillRect(Rect(x, Min(y1, y2), x + WBAR, Max(y1, y2)));

      // the value
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      if i = 0 then
        cv.TextOut(x, y2 - 20, Format('%.1f', [vals[0]]))
      else if i = 7 then
        cv.TextOut(x, Min(y1, y2) - 20, Format('%.2f', [vals[7]]))
      else
        cv.TextOut(x + 4, Min(y1, y2) - 18, Format('-%.1f', [vals[i]]));

      // the name under the baseline
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(110, 114, 122);
      cv.TextOut(x - 2, WY0 + 8, NAM[i]);

      // connector to the next step
      if i < 7 then
        begin
          cv.Pen.Color := MakeRGB(200, 204, 212);
          cv.MoveTo(x + WBAR, Min(y1, y2));
          cv.LineTo(x + WSTEP - WBAR + WBAR, Min(y1, y2));
        end;
    end;

  // 3 CNY survival line
  cv.Pen.Color := MakeRGB(214, 108, 96);
  cv.Pen.Width := 1;
  y1 := YOf(ALIVE);
  cv.MoveTo(WX0 - 4, y1);
  cv.LineTo(WX0 + 8 * WSTEP - 8, y1);
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(206, 96, 84);
  cv.Brush.Style := bsClear;
  cv.TextOut(2, y1 - 7, '3元');
end;

procedure TLayaRiceBowlForm.DrawLine(const cv: TCanvas);
var
  p, x, y, px: Integer;
  v: Double;
  pts: array[0..2] of TPoint;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 342, '外卖占比往上走，这碗饭还剩多少');

  // axis
  cv.Pen.Color := MakeRGB(228, 231, 236);
  cv.MoveTo(CX0, CY0);
  cv.LineTo(CX1, CY0);

  // the 3 CNY dashed line
  y := Round(CY0 - ALIVE / 4.5 * (CY0 - CY1));
  cv.Pen.Color := MakeRGB(232, 168, 160);
  px := CX0;
  while px < CX1 do
    begin
      cv.MoveTo(px, y);
      cv.LineTo(Min(px + 4, CX1), y);
      Inc(px, 8);
    end;

  // net profit against delivery share at a 28 CNY delivery price
  cv.Pen.Color := MakeRGB(186, 96, 88);
  cv.Pen.Width := 2;
  for p := 0 to 60 do
    begin
      v := NetAt(p / 100.0, BASE);
      x := Round(CX0 + p / 60.0 * (CX1 - CX0));
      y := Round(CY0 - v / 4.5 * (CY0 - CY1));
      if p = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // the three plans as dots
  for p := 0 to 2 do
    begin
      x := Round(CX0 + FTake[p] / 0.6 * (CX1 - CX0));
      if p = 0 then Dec(x, 8) else if p = 1 then Inc(x, 8);
      y := Round(CY0 - FNet[p] / 4.5 * (CY0 - CY1));
      pts[p] := Point(x, y);
      cv.Brush.Style := bsSolid;
      if p = FPlan then cv.Brush.Color := MakeRGB(70, 96, 130)
      else cv.Brush.Color := MakeRGB(190, 194, 202);
      cv.Pen.Color := clWhite;
      cv.Ellipse(x - 5, y - 5, x + 6, y + 6);
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00404040);
      cv.Brush.Style := bsClear;
      cv.TextOut(x - 4, y - 22, Copy(PlanName(p), 1, 1));
    end;

  // axis labels
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 160);
  cv.TextOut(CX0 - 4, CY0 + 4, '0%');
  cv.TextOut(CX1 - 22, CY0 + 4, '60%');
  cv.TextOut(24, CY1 - 2, '4.5 元');

  // the break-even divider
  x := Round(CX0 + ((4.0 - ALIVE) / 6.0) / 0.6 * (CX1 - CX0));
  cv.Pen.Color := MakeRGB(214, 108, 96);
  cv.MoveTo(x, CY0);
  cv.LineTo(x, CY1);
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(198, 92, 80);
  cv.TextOut(x + 4, CY1 - 4, Format('外卖占 %.0f%% 是分水岭', [(4.0 - ALIVE) / 6.0 * 100]));
end;

procedure TLayaRiceBowlForm.DrawVerdict(const cv: TCanvas);
var
  best: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := MakeRGB(38, 108, 74)
  else cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 478, '结论：' + VerdictText);

  best := IdxOfKey(FKey);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;
  if best = 0 then
    cv.TextOut(10, 492, '本机建议 ①：维持现价 —— 一天 180 份、一份 1.6 元，一个月 8640 元，两个师傅的工资都发不出来。')
  else if best = 1 then
    cv.TextOut(10, 492, Format('本机建议 ②：外卖每单涨 2 元 —— 净利 %.2f 元，可平台跟着抽 20%% 走，涨的钱有四成进了平台口袋。', [FNet[1]]))
  else
    cv.TextOut(10, 492, Format('本机建议 ③：堂食客人来店里自提、外卖压到 15%% —— 净利 %.2f 元，一个月 %.0f 元，这才养得活两个人。', [FNet[2], FMon[2]]));

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 506, Format('判据：一份净利 ≥%.0f 元。卖 %.0f 元、成本 %.1f 元，外卖每涨 1 个点净利少 %.3f 元。',
    [ALIVE, BASE, C_MAT + C_RENT + C_LABOR + C_UTIL, BASE * R_PLAT + C_PACK]));
  cv.TextOut(10, 520, '注意：平台抽成 20% 是按"标价"抽，不是按"到手"抽 —— 涨价的四分之一会直接被抽走，这是很多人算漏的一笔。');
  cv.TextOut(10, 534, '外卖不是不能做，是不能做到 17% 以上还指望它赚钱。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaRiceBowlForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.2f 元', [FNet[m]]);
  lblV2.Caption := Format('%.0f 元', [FMon[m]]);
  lblV3.Caption := Format('%.0f%%', [FTake[m] * 100]);
  lblV4.Caption := Format('%.1f 元', [FRev[m]]);

  if OkPlan(m) then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FMon[m] >= 10000 then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这碗饭的钱（一份）' + LineEnding +
    Format('卖出 %.1f → 食材 %.1f', [FRev[m], C_MAT]) + LineEnding +
    Format('→ 房租 %.1f → 人工 %.1f', [C_RENT, C_LABOR]) + LineEnding +
    Format('→ 水电 %.1f → 平台 %.2f', [C_UTIL, FPlat[m]]) + LineEnding +
    Format('→ 餐盒 %.2f', [FPack[m]]) + LineEnding +
    Format('剩 %.2f 元 —— 这才是老板的', [FNet[m]]) + LineEnding + LineEnding +
    '判据' + LineEnding +
    Format('· 一份净利 ≥%.0f 元才活', [ALIVE]) + LineEnding +
    Format('· 一天 %d 份 × 30 天 = 一个月', [PER_DAY]) + LineEnding + LineEnding +
    '图怎么看' + LineEnding +
    '· 柱子高 = 这一级扣了多少' + LineEnding +
    '· 红虚线 = 3 元活命线';
end;

procedure TLayaRiceBowlForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('base_price|%.2f', [BASE]));
    sl.Add(Format('mat|%.2f', [C_MAT]));
    sl.Add(Format('rent|%.2f', [C_RENT]));
    sl.Add(Format('labor|%.2f', [C_LABOR]));
    sl.Add(Format('util|%.2f', [C_UTIL]));
    sl.Add(Format('plat_rate|%.2f', [R_PLAT]));
    sl.Add(Format('pack|%.2f', [C_PACK]));
    sl.Add(Format('per_day|%d', [PER_DAY]));
    sl.Add(Format('alive|%.2f', [ALIVE]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('take_%s|%.2f', [KeyOf(m), FTake[m]]));
        sl.Add(Format('price_%s|%.2f', [KeyOf(m), FPrice[m]]));
        sl.Add(Format('rev_%s|%.2f', [KeyOf(m), FRev[m]]));
        sl.Add(Format('plat_%s|%.2f', [KeyOf(m), FPlat[m]]));
        sl.Add(Format('net_%s|%.3f', [KeyOf(m), FNet[m]]));
        sl.Add(Format('month_%s|%.0f', [KeyOf(m), FMon[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaRiceBowlForm.SaveScreenshot;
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

procedure TLayaRiceBowlForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaRiceBowlForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaRiceBowlForm.AttachService;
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

procedure TLayaRiceBowlForm.AttachWork;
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

procedure TLayaRiceBowlForm.AttachDone;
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

procedure TLayaRiceBowlForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaRiceBowlForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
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
    'A 40 square metre noodle shop in Chengdu sells %d rice bowls a day at %.0f CNY each. ' +
    'Ingredient costs %.1f, rent %.1f, two cooks %.1f, utilities %.1f per bowl. About %.0f ' +
    'percent of the orders come from a delivery platform which takes %.0f percent of the ' +
    'listed price, plus a %.1f CNY box. Net profit per bowl is %.2f CNY, monthly profit %.0f ' +
    'CNY, and two cooks cost 10000 CNY a month. ' +
    'Option keep: price 28, delivery share 40 percent, net %.2f per bowl. ' +
    'Option price: raise the delivery price to 30 CNY, delivery share stays 40 percent, net %.2f. ' +
    'Option pickup: keep 28 CNY but push self-pickup so delivery drops to 15 percent, net %.2f. ' +
    'The shop needs at least %.0f CNY per bowl to survive. Question: which option should the ' +
    'owner take? Pick the option that reaches %.0f CNY per bowl with the smallest change.',
    [PER_DAY, BASE, C_MAT, C_RENT, C_LABOR, C_UTIL, FTake[0] * 100, R_PLAT * 100, C_PACK,
     FNet[0], FMon[0], FNet[0], FNet[1], FNet[2], ALIVE, ALIVE]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the option the shop owner should take.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Keep everything as is - only workable if the current net profit already reaches the survival line');
  LayaChoiceOption(FQuestions.O['act'], 'price',
    'Raise the delivery price by 2 CNY - the platform also takes 20 percent of the increase');
  LayaChoiceOption(FQuestions.O['act'], 'pickup',
    'Keep the price, move most orders to self-pickup so the platform share drops to 15 percent');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 净落 %.2f 元/份、月 %.0f 元（达标 %d）',
    [FKey, FNet[mi], FMon[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算这碗饭的账…', '三档 × 七项成本');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaRiceBowlForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaRiceBowlForm.AdviceDone;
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
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := IdxOfKey(key);

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致 —— 就按这条走'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '这票不到一半，按规则以本机为准'
  else
    begin
      lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
        '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';
      if not OkPlan(mi) then
        lblAdvice.Caption := lblAdvice.Caption + LineEnding +
          Format('（laya 选的这案一份只落 %.2f 元，过不了 3 元线。）', [FNet[mi]]);
    end;

  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaRiceBowlForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 净落 %.2f 元/份、月 %.0f 元',
    [PlanName(FPlan), FNet[FPlan], FMon[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaRiceBowlForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 卖 %.0f 元 / 食材 %.1f / 房租 %.1f / 人工 %.1f / 水电 %.1f / 一天 %d 份',
          [BASE, C_MAT, C_RENT, C_LABOR, C_UTIL, PER_DAY]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 实收 %.2f、平台 %.2f、餐盒 %.2f、净落 %.2f、月 %.0f（达标 %d）',
            [PlanName(m), FRev[m], FPlat[m], FPack[m], FNet[m], FMon[m], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 本机 %s；外卖 %.0f%% 是分水岭', [FKey, (4.0 - ALIVE) / 6.0 * 100]));
        FPlan := 0;
        Compute;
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

procedure TLayaRiceBowlForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'pickup';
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
    Compute;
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

    LogLine(Format('start     : ①%.2f / ②%.2f / ③%.2f 元一份（本机 %s）',
      [FNet[0], FNet[1], FNet[2], FKey]));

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

procedure TLayaRiceBowlForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaRiceBowlForm.FormDestroy(Sender: TObject);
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

procedure TLayaRiceBowlForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 362;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaRiceBowlForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
