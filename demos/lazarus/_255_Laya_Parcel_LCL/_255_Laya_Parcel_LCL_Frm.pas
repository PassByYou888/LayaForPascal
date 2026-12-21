unit _255_Laya_Parcel_LCL_Frm;
// ============================================================================
//  _255_Laya_Parcel - parcel station overflow: 260 lockers, 468 parcels
//
//  A pickup station serving 1800 households takes 300 parcels a day, has 260
//  lockers, and a parcel sits 1.56 days on average before pickup. So roughly 468
//  parcels are inside at any moment and 208 of them cannot fit and live on the
//  floor. The owner's first instinct is "buy 140 more lockers for 40 thousand",
//  but lockers only decide how many fit - the real lever is how long a parcel
//  waits.
//
//  The chart is a wall of lockers, one cell per parcel, redder = longer stay,
//  with the floor pile drawn separately on the right.
//
//  Three plans: (1) carry on  (2) add 140 lockers  (3) change the pickup rules
//  Limits: at most 60 parcels on the floor AND average stay <= 1.2 days.
//
//  Port notes: RGB() -> MakeRGB(); the dotted-cell style uses psDot on the pen,
//  which LCL supports; the floor pile is jittered per cell on purpose.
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

  ARR  = 300;            // parcels per day
  CAPMAX = 416;          // grid ceiling, 26 cols x 16 rows
  SPMAX = 300;           // floor pile drawn at most 300

  WCOLS = 26; WRW = 16;
  WX0 = 20; WY0 = 62; WCW = 13; WCH = 7; WGAP = 1;

  SCOLS = 18; SRW = 15;
  SX0 = 404; SY0 = 62; SCW = 11; SCH = 7; SGAP = 1;

  SPILLOK = 60;          // 60 parcels on the floor at most
  WKOK    = 1.2;         // 1.2 days average stay at most

type
  TLayaParcelForm = class(TForm)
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

    FCap: array[0..2] of Integer;
    FWk: array[0..2] of Double;
    FCost: array[0..2] of Double;
    FL: array[0..2] of Double;
    FFill: array[0..2] of Double;
    FSpillN: array[0..2] of Double;
    FUtil: array[0..2] of Double;
    FAgeN: array[0..2, 0..4] of Integer;
    FPct: array[0..4] of Integer;

    FAge: array[0..CAPMAX - 1] of Integer;
    FSpill: array[0..SPMAX - 1] of Integer;
    FUsed, FSpillUsed: Integer;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure Recompute(const m: Integer);
    procedure FillGrid(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  AgeColor(const k: Integer): TColor;
    function  AgeName(const k: Integer): string;
    function  VerdictText: string;
    procedure Render;
    procedure DrawWall(const cv: TCanvas);
    procedure DrawSpill(const cv: TCanvas);
    procedure DrawAgeDist(const cv: TCanvas);
    procedure DrawLaw(const cv: TCanvas);
    procedure DrawPlans(const cv: TCanvas);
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
  LayaParcelForm: TLayaParcelForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

procedure TLayaParcelForm.SetupData;
begin
  FCap[0] := 260;  FCap[1] := 400;  FCap[2] := 260;
  FWk[0] := 1.56;  FWk[1] := 1.56;  FWk[2] := 1.00;
  FCost[0] := 0;
  FCost[1] := 1.0;     // 40k of lockers over 5 years plus 2k maintenance = 10k a year
  FCost[2] := 0.8;     // SMS reminders plus billing system
end;

procedure TLayaParcelForm.Recompute(const m: Integer);
var
  k: Integer;
  pct: array[0..4] of Integer;
  L, C: Double;
begin
  L := ARR * FWk[m];
  C := FCap[m];
  FL[m] := L;
  FFill[m] := Min(L, C);
  FSpillN[m] := Max(0, L - C);
  FUtil[m] := L / C;

  // parcels that stay longer sit on a flatter, older distribution
  if FWk[m] >= 1.2 then
    begin
      pct[0] := 28; pct[1] := 25; pct[2] := 21; pct[3] := 15; pct[4] := 11;
    end
  else
    begin
      pct[0] := 40; pct[1] := 33; pct[2] := 17; pct[3] := 7; pct[4] := 3;
    end;

  for k := 0 to 4 do
    begin
      FPct[k] := pct[k];
      FAgeN[m, k] := Round(L * pct[k] / 100);
    end;
end;

procedure TLayaParcelForm.FillGrid(const m: Integer);
var
  k, j, idx, sidx, spillTotal, want: Integer;
begin
  // inside the lockers: the oldest first, so age grows towards the front
  idx := 0;
  for k := 4 downto 0 do
    for j := 1 to FAgeN[m, k] do
      if idx < FCap[m] then
        begin
          if idx < CAPMAX then FAge[idx] := k;
          Inc(idx);
        end;
  FUsed := idx;

  // on the floor: a loose pile whose ages follow the overall distribution
  spillTotal := Round(FL[m]) - FCap[m];
  if spillTotal < 0 then spillTotal := 0;
  sidx := 0;
  for k := 4 downto 0 do
    begin
      want := Round(spillTotal * FPct[k] / 100);
      for j := 1 to want do
        if sidx < SPMAX then
          begin
            FSpill[sidx] := k;
            Inc(sidx);
          end;
    end;
  FSpillUsed := sidx;
end;

procedure TLayaParcelForm.Compute;
var
  m: Integer;
begin
  for m := 0 to 2 do
    Recompute(m);
  FillGrid(FPlan);
  PickLocal;
end;

function TLayaParcelForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FSpillN[m] <= SPILLOK + 0.001) and (FWk[m] <= WKOK + 0.001);
end;

procedure TLayaParcelForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FCost[m] < FCost[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FSpillN[m] < FSpillN[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaParcelForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 加 140 个柜口';
    2: Result := '③ 改取件规则';
  else
    Result := '① 现状硬扛';
  end;
end;

function TLayaParcelForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'addcap';
    2: Result := 'rule';
  else
    Result := 'keep';
  end;
end;

// The original declared PlanIdxOfKey as returning the key string, a placeholder
// it never used; here it is the integer index the rest of the code needs.
function TLayaParcelForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'addcap' then Result := 1
  else if k = 'rule' then Result := 2
  else Result := 0;
end;

function TLayaParcelForm.AgeColor(const k: Integer): TColor;
begin
  case k of
    1: Result := MakeRGB(232, 226, 160);
    2: Result := MakeRGB(244, 206, 130);
    3: Result := MakeRGB(233, 160, 120);
    4: Result := MakeRGB(200, 100, 96);
  else
    Result := MakeRGB(196, 222, 190);
  end;
end;

function TLayaParcelForm.AgeName(const k: Integer): string;
begin
  case k of
    1: Result := '1 天';
    2: Result := '2 天';
    3: Result := '3 天';
    4: Result := '4 天以上';
  else
    Result := '当天到';
  end;
end;

function TLayaParcelForm.VerdictText: string;
begin
  if OkPlan(FPlan) then
    Result := Format('地上 %.0f 件、件躺 %.2f 天 —— 柜子接得住，人也翻得着',
      [FSpillN[FPlan], FWk[FPlan]])
  else if FSpillN[FPlan] > SPILLOK then
    Result := Format('地上 %.0f 件（上限 %d）—— 纸箱堆到门口，取件全靠翻',
      [FSpillN[FPlan], SPILLOK])
  else
    Result := Format('地上 %.0f 件不算多，可件要躺 %.2f 天才走 —— 柜子周转不动',
      [FSpillN[FPlan], FWk[FPlan]]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaParcelForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  每天到 %d 件 / 柜口 %d / 在库 %.0f 件 / 件躺 %.2f 天',
    [PlanName(FPlan), ARR, FCap[FPlan], FL[FPlan], FWk[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '左：一面柜墙，一格一件，越红躺得越久（虚线框 = 还没建的柜口）。右：塞不进柜子、只能堆在地上的件。');

  FStage := 'wall';
  DrawWall(cv);
  FStage := 'spill';
  DrawSpill(cv);
  FStage := 'agedist';
  DrawAgeDist(cv);
  FStage := 'law';
  DrawLaw(cv);
  FStage := 'plans';
  DrawPlans(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaParcelForm.DrawWall(const cv: TCanvas);
var
  i, c, r, x, y, usedNow: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00383838);
  cv.Brush.Style := bsClear;
  usedNow := Trunc(FL[FPlan]);
  if usedNow > FCap[FPlan] then usedNow := FCap[FPlan];
  cv.TextOut(WX0, 44, Format('柜墙 · 用 %d / 建 %d', [usedNow, FCap[FPlan]]));
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(158, 162, 170);
  if FCap[FPlan] < CAPMAX then
    cv.TextOut(WX0 + 152, 46, '虚线 = 方案②要加的那 140 格');
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00383838);

  for i := 0 to CAPMAX - 1 do
    begin
      c := i mod WCOLS;
      r := i div WCOLS;
      x := WX0 + c * (WCW + WGAP);
      y := WY0 + r * (WCH + WGAP);

      if i >= FCap[FPlan] then
        begin
          // not built in this plan: dotted outline only
          cv.Pen.Color := MakeRGB(205, 209, 216);
          cv.Pen.Width := 1;
          cv.Pen.Style := psDot;
          cv.Brush.Style := bsClear;
          cv.Rectangle(x, y, x + WCW, y + WCH);
          cv.Pen.Style := psSolid;
        end
      else
        begin
          cv.Brush.Style := bsSolid;
          if i < FUsed then
            cv.Brush.Color := AgeColor(FAge[i])
          else
            cv.Brush.Color := MakeRGB(238, 240, 244);
          cv.Pen.Color := MakeRGB(255, 255, 255);
          cv.FillRect(Rect(x, y, x + WCW, y + WCH));
        end;
    end;

  // legend
  cv.Font.Size := 7;
  cv.Font.Style := [];
  for i := 0 to 4 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := AgeColor(i);
      cv.FillRect(Rect(WX0 + i * 66, 197, WX0 + i * 66 + 10, 203));
      cv.Brush.Style := bsClear;
      cv.Font.Color := MakeRGB(120, 124, 132);
      cv.TextOut(WX0 + i * 66 + 14, 195, AgeName(4 - i));
    end;
end;

procedure TLayaParcelForm.DrawSpill(const cv: TCanvas);
var
  i, c, r, x, y: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  if FSpillN[FPlan] > SPILLOK then cv.Font.Color := MakeRGB(186, 62, 56)
  else cv.Font.Color := MakeRGB(38, 118, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(SX0, 44, Format('地上 %.0f 件 · 塞不进柜子', [FSpillN[FPlan]]));

  if FSpillUsed = 0 then
    begin
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(150, 154, 160);
      cv.TextOut(SX0, SY0 + 40, '地上空的 —— 全部入柜。');
    end
  else
    for i := 0 to FSpillUsed - 1 do
      begin
        c := i mod SCOLS;
        r := i div SCOLS;
        if r >= SRW then Break;
        // jitter each cell by 1..2 px: a pile, not an array
        x := SX0 + c * (SCW + SGAP) + (i * 7 mod 3) - 1;
        y := SY0 + r * (SCH + SGAP) + (i * 5 mod 3) - 1;
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := AgeColor(FSpill[i]);
        cv.FillRect(Rect(x, y, x + SCW, y + SCH));
      end;

  if FSpillN[FPlan] > SPMAX then
    begin
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(SX0, SY0 + SRW * (SCH + SGAP) + 2, Format('（还多 %.0f 件画不下）', [FSpillN[FPlan] - SPMAX]));
    end;
end;

procedure TLayaParcelForm.DrawAgeDist(const cv: TCanvas);
var
  k, i, w1, base: Integer;
  mx: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(20, 206, '在库这几件，各躺了几天');

  mx := 1;
  for k := 0 to 4 do
    if FAgeN[FPlan, k] > mx then mx := FAgeN[FPlan, k];

  base := 228;
  for k := 0 to 4 do
    begin
      i := 4 - k;
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(120, 124, 132);
      cv.TextOut(20, base + i * 13, AgeName(k));

      w1 := Round(FAgeN[FPlan, k] / mx * 220);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := AgeColor(k);
      cv.FillRect(Rect(74, base + i * 13 - 1, 74 + w1, base + i * 13 + 9));

      cv.Font.Color := MakeRGB(110, 114, 122);
      cv.Brush.Style := bsClear;
      cv.TextOut(80 + w1, base + i * 13, Format('%d 件', [FAgeN[FPlan, k]]));
    end;
end;

procedure TLayaParcelForm.DrawLaw(const cv: TCanvas);
var
  x0, y0: Integer;
begin
  x0 := 372; y0 := 198;
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, y0, '为什么柜子永远不够');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($005A5A5A);
  cv.TextOut(x0, y0 + 17, '在库 = 每天到件 × 平均躺几天');
  cv.TextOut(x0, y0 + 31, Format('%d × %.2f = %.0f 件', [ARR, FWk[FPlan], FL[FPlan]]));
  cv.TextOut(x0, y0 + 45, Format('柜口只有 %d 个', [FCap[FPlan]]));
  cv.Font.Style := [fsBold];
  if FSpillN[FPlan] > 0 then cv.Font.Color := MakeRGB(186, 62, 56)
  else cv.Font.Color := MakeRGB(38, 118, 82);
  cv.TextOut(x0, y0 + 63, Format('→ %.0f 件只能堆地上', [FSpillN[FPlan]]));

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(140, 144, 150);
  cv.TextOut(x0, y0 + 82, '柜子只决定能装多少。');
end;

procedure TLayaParcelForm.DrawPlans(const cv: TCanvas);
var
  m, x, y, w1: Integer;
begin
  for m := 0 to 2 do
    begin
      x := 4 + m * 212;
      y := 312;

      cv.Brush.Style := bsSolid;
      if m = FPlan then cv.Brush.Color := MakeRGB(247, 250, 253)
      else cv.Brush.Color := MakeRGB(251, 251, 252);
      cv.FillRect(Rect(x, y, x + 204, y + 92));
      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := MakeRGB(70, 96, 130);
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Pen.Color := MakeRGB(228, 231, 236);
          cv.Pen.Width := 1;
        end;
      cv.Rectangle(x, y, x + 204, y + 92);
      cv.Pen.Width := 1;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00404040);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 4, PlanName(m));

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00808080);
      cv.TextOut(x + 8, y + 21, Format('%d 柜口 · 件躺 %.2f 天', [FCap[m], FWk[m]]));

      // floor-pile bar with the 60-parcel red line
      cv.Font.Size := 7;
      cv.Font.Color := TColor($00707070);
      cv.TextOut(x + 8, y + 36, Format('地上 %.0f 件', [FSpillN[m]]));
      w1 := Round(FSpillN[m] / 220.0 * 118);
      if w1 > 118 then w1 := 118;
      cv.Brush.Style := bsSolid;
      if FSpillN[m] <= SPILLOK then cv.Brush.Color := MakeRGB(120, 176, 146)
      else cv.Brush.Color := MakeRGB(214, 120, 110);
      cv.FillRect(Rect(x + 8, y + 46, x + 8 + Max(w1, 2), y + 52));
      cv.Pen.Color := MakeRGB(186, 62, 56);
      cv.MoveTo(x + 8 + Round(SPILLOK / 220.0 * 118), y + 44);
      cv.LineTo(x + 8 + Round(SPILLOK / 220.0 * 118), y + 54);
      cv.Pen.Color := MakeRGB(228, 231, 236);

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      if OkPlan(m) then cv.Font.Color := MakeRGB(38, 118, 82)
      else cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      if OkPlan(m) then cv.TextOut(x + 152, y + 4, '达标')
      else cv.TextOut(x + 152, y + 4, '不达标');

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00808080);
      cv.TextOut(x + 8, y + 60, Format('柜子利用率 %.0f%%', [FUtil[m] * 100]));
      if FCost[m] <= 0 then
        cv.TextOut(x + 8, y + 72, '不花钱，接着扛')
      else
        cv.TextOut(x + 8, y + 72, Format('年成本 %.1f 万', [FCost[m]]));
    end;
end;

procedure TLayaParcelForm.DrawVerdict(const cv: TCanvas);
var
  best: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := MakeRGB(38, 108, 74)
  else cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 418, '结论：' + VerdictText);

  best := IdxOfKey(FKey);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;
  if best = 0 then
    cv.TextOut(10, 438, '本机建议 ①：维持现状 —— 一件不多花，但每天在那堆纸箱里翻两小时，投诉一件接一件。')
  else if best = 1 then
    cv.TextOut(10, 438, Format('本机建议 ②：花 %.1f 万/年把柜口加到 %d 个：地上还剩 %.0f 件，仍然过不了 60 件这条线。',
      [FCost[best], FCap[best], FSpillN[best]]))
  else
    cv.TextOut(10, 438, Format('本机建议 ③：不动柜子，改取件规则 —— 件躺 %.2f 天，在库降到 %.0f 件，地上只剩 %.0f 件 —— 年花 %.1f 万，是买柜子的八折。',
      [FWk[best], FL[best], FSpillN[best], FCost[best]]));

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 456, Format('判据：地上 ≤%d 件（两个临时货架放得下）；平均滞留 ≤%.1f 天（第二天就能再提醒一次）。',
    [SPILLOK, WKOK]));
  cv.TextOut(10, 472, '注意：改规则不是白拿 —— 第 3 天收费一定会有人骂，驿站要先把"第 2 天短信提醒"做到位，收费才有底气。');
  cv.TextOut(10, 488, Format('柜口从 %d 加到 %d 要一次性掏 4 万（摊 5 年 + 维护 ≈ %.1f 万/年），规则的短信费按 300 件/天算 ≈ %.1f 万/年。',
    [FCap[0], FCap[1], FCost[1], FCost[2]]));
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaParcelForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f 件', [FSpillN[m]]);
  lblV2.Caption := Format('%.2f 天', [FWk[m]]);
  lblV3.Caption := Format('%.0f 件', [FL[m]]);
  if FCost[m] <= 0 then lblV4.Caption := '不花钱'
  else lblV4.Caption := Format('%.1f 万', [FCost[m]]);

  if FSpillN[m] <= SPILLOK then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FWk[m] <= WKOK then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    Format('判据%s· 地上 ≤%d 件：两个临时货架放得下。%s· 平均滞留 ≤%.1f 天。%s· 两条都过，再比谁便宜。%s%s图怎么看%s· 一格一件，颜色按"躺了几天"上色。%s· 虚线框 = 这个方案里还没建的柜口。%s· 右边那一堆 = 塞不进柜子的件。%s· 在库 = 每天到件 × 平均躺几天 —— 柜子只决定能装多少，装不下就堆地上。',
      [LineEnding, SPILLOK, LineEnding, WKOK, LineEnding, LineEnding, LineEnding,
       LineEnding, LineEnding, LineEnding, LineEnding]);
end;

procedure TLayaParcelForm.SaveStatsCsv;
var
  sl: TStringList;
  m, k: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('arrive_per_day|%d', [ARR]));
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    for m := 0 to 2 do
      begin
        sl.Add(Format('cap_%s|%d', [KeyOf(m), FCap[m]]));
        sl.Add(Format('wk_%s|%.2f', [KeyOf(m), FWk[m]]));
        sl.Add(Format('inshop_%s|%.1f', [KeyOf(m), FL[m]]));
        sl.Add(Format('spill_%s|%.1f', [KeyOf(m), FSpillN[m]]));
        sl.Add(Format('util_%s|%.3f', [KeyOf(m), FUtil[m]]));
        sl.Add(Format('cost_%s|%.1f', [KeyOf(m), FCost[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    for k := 0 to 4 do
      sl.Add(Format('age_now_%d|%d', [k, FAgeN[FPlan, k]]));
    sl.Add(Format('used|%d', [FUsed]));
    sl.Add(Format('spill_drawn|%d', [FSpillUsed]));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaParcelForm.SaveScreenshot;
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

procedure TLayaParcelForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaParcelForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaParcelForm.AttachService;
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

procedure TLayaParcelForm.AttachWork;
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

procedure TLayaParcelForm.AttachDone;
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

procedure TLayaParcelForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaParcelForm.btnAdviceClick(Sender: TObject);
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
    'A parcel pickup station serves 1800 households in a Chengdu residential compound. ' +
    '%d parcels arrive every day. The station has %d lockers and each parcel stays on ' +
    'average %.2f days before the resident picks it up, so about %.0f parcels are inside at ' +
    'any time and %d of them cannot fit and are piled on the floor. The owner is blamed ' +
    'whenever a parcel cannot be found. Option keep: %d lockers, %.2f days, %.0f parcels on ' +
    'the floor, costs nothing. Option addcap: buy 140 more lockers, %d lockers in total, ' +
    'still %.2f days average, %.0f parcels on the floor, costs 100 thousand CNY a year. ' +
    'Option rule: keep %d lockers but send a reminder on day 2 and charge 0.5 CNY per day ' +
    'from day 3, which brings the average stay down to %.2f days, %.0f parcels on the floor, ' +
    'costs 80 thousand CNY a year. The station accepts at most %d parcels on the floor. ' +
    'Question: which option should the owner take? Pick the cheapest one that meets the limit.',
    [ARR, FCap[0], FWk[0], FL[0], Round(FSpillN[0]),
     FCap[0], FWk[0], FSpillN[0],
     FCap[1], FWk[1], FSpillN[1],
     FCap[2], FWk[2], FSpillN[2], SPILLOK]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the option the parcel station owner should take.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Do nothing - only workable if the floor pile and the average stay are already acceptable');
  LayaChoiceOption(FQuestions.O['act'], 'addcap',
    'Buy 140 more lockers for 100 thousand CNY a year - adds space but parcels still stay too long');
  LayaChoiceOption(FQuestions.O['act'], 'rule',
    'Keep the lockers, add day-2 reminders and a small day-3 fee - shortens the stay, cheapest fix');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 地上 %.0f 件、件躺 %.2f 天（达标 %d）',
    [FKey, FSpillN[mi], FWk[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种办法…）';
  TLayaBusy.Show(Self, '正在算这堆件怎么消…', '三档 × 五种滞留');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaParcelForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaParcelForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '一致 —— 就报这一案'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '这票不到一半，按规则以本机为准'
  else
    begin
      lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
        '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';
      if not OkPlan(mi) then
        lblAdvice.Caption := lblAdvice.Caption + LineEnding +
          Format('（laya 选的这案地上还剩 %.0f 件、件躺 %.2f 天，过不了线。）', [FSpillN[mi], FWk[mi]]);
    end;

  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaParcelForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 地上 %.0f 件、件躺 %.2f 天',
    [PlanName(FPlan), FSpillN[FPlan], FWk[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaParcelForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 日均 %d 件 / 柜口 %d / 判据 地上≤%d 件、躺≤%.1f 天',
          [ARR, FCap[0], SPILLOK, WKOK]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 在库 %.0f、地上 %.0f、柜容 %.0f%%、年成本 %.1f 万（达标 %d）',
            [PlanName(m), FL[m], FSpillN[m], FUtil[m] * 100, FCost[m], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 本机 %s；年龄分布 %d/%d/%d/%d/%d',
          [FKey, FAgeN[0, 0], FAgeN[0, 1], FAgeN[0, 2], FAgeN[0, 3], FAgeN[0, 4]]));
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

procedure TLayaParcelForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'rule';
  FUsed := 0; FSpillUsed := 0;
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

    LogLine(Format('start     : ①地上 %.0f / ②地上 %.0f / ③地上 %.0f 件（本机 %s）',
      [FSpillN[0], FSpillN[1], FSpillN[2], FKey]));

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

procedure TLayaParcelForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaParcelForm.FormDestroy(Sender: TObject);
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

procedure TLayaParcelForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaParcelForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
