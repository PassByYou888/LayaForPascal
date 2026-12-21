unit _265_Laya_Villa_LCL_Frm;
// ============================================================================
//  _265_Laya_Villa - 6 pickup points, one resident walks 1.2 km
//
//  A community group-buying operation serves 11800 people in three adjacent
//  compounds with 6 pickup points. On the map it looks like "every compound has
//  a point", but the two western compounds have to cross a main road and walk
//  1.2 km, while the eastern point handles 600+ orders and the queue reaches the
//  street. "Having a point" and "where the point is" are two different things.
//
//  Visual: a Voronoi partition. The map is cut into as many regions as there are
//  points, each region being that point's real service area. A big region means
//  the walk is long; a crowded region means the point will burst.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; UI from the .lfm.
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

  MX0 = 34; MY0 = 92;           // map origin, canvas coordinates
  MAPW = 560; MAPH = 336;       // map size in pixels, 1 px = 4 metres
  M_PER_PX = 4.0;

  NCity = 6;
  NStMax = 8;

  STEPX = 4;                    // sampling step
  STEPY = 4;

  ORD_PER_HEAD = 0.13;          // orders per resident per day
  CAP_PER_ST = 400;             // daily capacity of one station

type
  TLayaVillaForm = class(TForm)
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

    FCityX, FCityY, FCityW, FCityH, FCityPop: array[0..NCity-1] of Integer;
    FPlanSX, FPlanSY: array[0..2, 0..NStMax-1] of Integer;
    FPlanN: array[0..2] of Integer;

    FSX, FSY: array[0..NStMax-1] of Integer;   // the shown plan
    FNSt: Integer;
    FLoad: array[0..NStMax-1] of Double;       // orders a day per station
    FAvg: array[0..2] of Double;               // mean walk, metres
    FFar: array[0..2] of Double;               // farthest walk
    FWorst: array[0..2] of Double;             // busiest station, orders
    FPop: array[0..2] of Double;               // covered population

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure ComputeAll;
    procedure ComputeOne(const m: Integer);
    procedure UsePlan(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  NegCost(const m: Integer): Double;
    function  AreaColor(const k: Integer): TColor;
    procedure Render;
    procedure DrawMap(const cv: TCanvas);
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
  LayaVillaForm: TLayaVillaForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaVillaForm.SetupData;
begin
  // six compounds in map coordinates, roads and open ground in between
  FCityX[0] := 20;  FCityY[0] := 20;  FCityW[0] := 132; FCityH[0] := 104; FCityPop[0] := 3200;  // 翠苑
  FCityX[1] := 172; FCityY[1] := 14;  FCityW[1] := 140; FCityH[1] := 110; FCityPop[1] := 2800;  // 金桂
  FCityX[2] := 332; FCityY[2] := 26;  FCityW[2] := 150; FCityH[2] := 130; FCityPop[2] := 2200;  // 白沙
  FCityX[3] := 24;  FCityY[3] := 192; FCityW[3] := 140; FCityH[3] := 120; FCityPop[3] := 1500;  // 柳岸
  FCityX[4] := 196; FCityY[4] := 182; FCityW[4] := 150; FCityH[4] := 132; FCityPop[4] := 1200;  // 梅岭
  FCityX[5] := 384; FCityY[5] := 200; FCityW[5] := 142; FCityH[5] := 102; FCityPop[5] := 900;   // 竹溪

  // (1) today: 6 points, three packed in the north-east, three in the middle,
  //     the two western compounds left alone
  FPlanN[0] := 6;
  FPlanSX[0, 0] := 378; FPlanSY[0, 0] := 58;
  FPlanSX[0, 1] := 424; FPlanSY[0, 1] := 92;
  FPlanSX[0, 2] := 452; FPlanSY[0, 2] := 60;
  FPlanSX[0, 3] := 302; FPlanSY[0, 3] := 196;
  FPlanSX[0, 4] := 330; FPlanSY[0, 4] := 244;
  FPlanSX[0, 5] := 262; FPlanSY[0, 5] := 186;

  // (2) renegotiate six sites onto the population centres, one per compound
  FPlanN[1] := 6;
  FPlanSX[1, 0] := 84;  FPlanSY[1, 0] := 70;
  FPlanSX[1, 1] := 242; FPlanSY[1, 1] := 68;
  FPlanSX[1, 2] := 406; FPlanSY[1, 2] := 90;
  FPlanSX[1, 3] := 94;  FPlanSY[1, 3] := 252;
  FPlanSX[1, 4] := 270; FPlanSY[1, 4] := 248;
  FPlanSX[1, 5] := 454; FPlanSY[1, 5] := 250;

  // (3) two more points: 翠苑 is too big for one point, split it
  FPlanN[2] := 8;
  FPlanSX[2, 0] := 54;  FPlanSY[2, 0] := 62;
  FPlanSX[2, 1] := 122; FPlanSY[2, 1] := 96;
  FPlanSX[2, 2] := 242; FPlanSY[2, 2] := 68;
  FPlanSX[2, 3] := 406; FPlanSY[2, 3] := 90;
  FPlanSX[2, 4] := 94;  FPlanSY[2, 4] := 252;
  FPlanSX[2, 5] := 270; FPlanSY[2, 5] := 248;
  FPlanSX[2, 6] := 454; FPlanSY[2, 6] := 250;
  FPlanSX[2, 7] := 452; FPlanSY[2, 7] := 300;
end;

procedure TLayaVillaForm.UsePlan(const m: Integer);
var
  k: Integer;
begin
  FNSt := FPlanN[m];
  for k := 0 to FNSt - 1 do
    begin
      FSX[k] := FPlanSX[m, k];
      FSY[k] := FPlanSY[m, k];
    end;
end;

procedure TLayaVillaForm.ComputeOne(const m: Integer);
var
  px, py, k, c, i: Integer;
  wx, wy, bd, dx, dy, d: Double;
  best: Integer;
  cells: array[0..NCity-1] of Integer;
  wsum, dsum: Double;
begin
  FNSt := FPlanN[m];
  for k := 0 to FNSt - 1 do
    begin
      FSX[k] := FPlanSX[m, k];
      FSY[k] := FPlanSY[m, k];
    end;

  for c := 0 to NCity - 1 do cells[c] := 0;
  for py := 0 to (MAPH div STEPY) - 1 do
    for px := 0 to (MAPW div STEPX) - 1 do
      begin
        wx := px * STEPX;
        wy := py * STEPY;
        for c := 0 to NCity - 1 do
          if (wx >= FCityX[c]) and (wx < FCityX[c] + FCityW[c]) and
             (wy >= FCityY[c]) and (wy < FCityY[c] + FCityH[c]) then
            cells[c] := cells[c] + 1;
      end;

  for k := 0 to NStMax - 1 do FLoad[k] := 0;
  wsum := 0; dsum := 0; FFar[m] := 0;

  for py := 0 to (MAPH div STEPY) - 1 do
    for px := 0 to (MAPW div STEPX) - 1 do
      begin
        wx := px * STEPX;
        wy := py * STEPY;

        c := -1;
        for i := 0 to NCity - 1 do
          if (wx >= FCityX[i]) and (wx < FCityX[i] + FCityW[i]) and
             (wy >= FCityY[i]) and (wy < FCityY[i] + FCityH[i]) then
            begin c := i; Break; end;
        if c < 0 then Continue;

        best := 0; bd := 1e18;
        for k := 0 to FNSt - 1 do
          begin
            dx := wx - FSX[k];
            dy := wy - FSY[k];
            d := dx * dx + dy * dy;
            if d < bd then begin bd := d; best := k; end;
          end;

        d := Sqrt(bd) * M_PER_PX;                     // metres
        if cells[c] > 0 then
          begin
            FLoad[best] := FLoad[best] + FCityPop[c] / cells[c] * ORD_PER_HEAD;
            dsum := dsum + d * (FCityPop[c] / cells[c]);
            wsum := wsum + (FCityPop[c] / cells[c]);
          end;
        if d > FFar[m] then FFar[m] := d;
      end;

  if wsum > 0 then FAvg[m] := dsum / wsum else FAvg[m] := 0;

  FWorst[m] := 0;
  FPop[m] := 0;
  for k := 0 to FNSt - 1 do
    begin
      if FLoad[k] > FWorst[m] then FWorst[m] := FLoad[k];
      FPop[m] := FPop[m] + FLoad[k] / ORD_PER_HEAD;
    end;
end;

procedure TLayaVillaForm.ComputeAll;
var
  m: Integer;
begin
  for m := 0 to 2 do ComputeOne(m);
  ComputeOne(FPlan);
  PickLocal;
end;

function TLayaVillaForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FAvg[m] <= 400 + 0.01) and (FFar[m] <= 800 + 0.01) and (FWorst[m] <= CAP_PER_ST + 0.01);
end;

function TLayaVillaForm.NegCost(const m: Integer): Double;
begin
  case m of
    1: Result := 18000;          // renegotiate all six sites
    2: Result := 34000;          // renegotiate plus rent for two new sites
  else
    Result := 0;
  end;
end;

procedure TLayaVillaForm.PickLocal;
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
        if FWorst[m] < FWorst[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaVillaForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 六个点挪到人堆里';
    2: Result := '③ 再补两个点';
  else
    Result := '① 现状六个点';
  end;
end;

function TLayaVillaForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'move6';
    2: Result := 'add8';
  else
    Result := 'asis';
  end;
end;

function TLayaVillaForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'move6' then Result := 1
  else if k = 'add8' then Result := 2
  else Result := 0;
end;

function TLayaVillaForm.AreaColor(const k: Integer): TColor;
begin
  case k mod 8 of
    1: Result := MakeRGB(228, 238, 214);
    2: Result := MakeRGB(250, 234, 208);
    3: Result := MakeRGB(240, 220, 228);
    4: Result := MakeRGB(218, 224, 244);
    5: Result := MakeRGB(226, 240, 236);
    6: Result := MakeRGB(244, 238, 212);
    7: Result := MakeRGB(232, 226, 242);
  else
    Result := MakeRGB(214, 231, 240);
  end;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaVillaForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  %d 个点  ·  平均走 %.0f 米  ·  最远 %.0f 米  ·  最挤 %.0f 单/天',
    [PlanName(FPlan), FNSt, FAvg[FPlan], FFar[FPlan], FWorst[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '维诺剖分：整片地图按"离哪个点最近"切成几块，每块就是那个点的真实服务范围。范围大=客人走得远，范围里人多=要挤爆。');

  FStage := 'map';
  DrawMap(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaVillaForm.DrawMap(const cv: TCanvas);
var
  px, py, k, c, best: Integer;
  wx, wy, bd, dx, dy, d: Double;
  cx, cy: Integer;
  nm: array[0..NCity-1] of string;
  over: Boolean;
begin
  nm[0] := '翠苑 3200'; nm[1] := '金桂 2800'; nm[2] := '白沙 2200';
  nm[3] := '柳岸 1500'; nm[4] := '梅岭 1200'; nm[5] := '竹溪 900';

  // base
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(248, 249, 251);
  cv.FillRect(Rect(MX0, MY0, MX0 + MAPW, MY0 + MAPH));

  // Voronoi fill
  cv.Pen.Style := psClear;
  for py := 0 to (MAPH div STEPY) - 1 do
    for px := 0 to (MAPW div STEPX) - 1 do
      begin
        wx := px * STEPX;
        wy := py * STEPY;
        best := 0; bd := 1e18;
        for k := 0 to FNSt - 1 do
          begin
            dx := wx - FSX[k];
            dy := wy - FSY[k];
            d := dx * dx + dy * dy;
            if d < bd then begin bd := d; best := k; end;
          end;
        cv.Brush.Color := AreaColor(best);
        cv.FillRect(Rect(MX0 + Round(wx), MY0 + Round(wy),
                         MX0 + Round(wx) + STEPX, MY0 + Round(wy) + STEPY));
      end;
  cv.Pen.Style := psSolid;

  // compound outline
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  for c := 0 to NCity - 1 do
    begin
      cx := MX0 + FCityX[c];
      cy := MY0 + FCityY[c];
      cv.Pen.Color := MakeRGB(150, 154, 162);
      cv.Pen.Style := psDash;
      cv.Rectangle(cx, cy, cx + FCityW[c], cy + FCityH[c]);
      cv.Pen.Style := psSolid;
      cv.Font.Color := MakeRGB(96, 100, 108);
      cv.TextOut(cx + 8, cy + 6, nm[c]);
    end;

  // map frame
  cv.Pen.Color := MakeRGB(196, 200, 208);
  cv.Rectangle(MX0, MY0, MX0 + MAPW, MY0 + MAPH);
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(170, 174, 180);
  cv.TextOut(MX0 + MAPW - 96, MY0 + MAPH - 14, '2.2 公里 × 1.3 公里');

  // stations
  for k := 0 to FNSt - 1 do
    begin
      over := FLoad[k] > CAP_PER_ST;
      cx := MX0 + FSX[k];
      cy := MY0 + FSY[k];

      if over then
        begin
          cv.Brush.Color := MakeRGB(206, 84, 74);
          cv.Pen.Color := MakeRGB(150, 40, 32);
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Brush.Color := MakeRGB(72, 92, 126);
          cv.Pen.Color := MakeRGB(40, 56, 84);
          cv.Pen.Width := 1;
        end;
      cv.Ellipse(cx - 10, cy - 10, cx + 10, cy + 10);
      cv.Pen.Width := 1;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.Brush.Style := bsClear;
      cv.TextOut(cx - 4 - Ord(k >= 9) * 2, cy - 7, Format('%d', [k + 1]));

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      if over then cv.Font.Color := MakeRGB(168, 40, 32)
      else cv.Font.Color := MakeRGB(56, 72, 100);
      cv.TextOut(cx - 14, cy + 12, Format('%.0f 单', [FLoad[k]]));
      if over then
        begin
          cv.Font.Color := MakeRGB(206, 84, 74);
          cv.TextOut(cx - 14, cy - 24, '超载');
        end;
    end;
end;

procedure TLayaVillaForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 442, '三种布点：平均步行距离（条越短越好，红线 400 米）');

  for m := 0 to 2 do
    begin
      y0 := 458 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 2, PlanName(m));

      w := Round(FAvg[m] / 900 * 260);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 18));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 2, Format('%.0f 米   ·   最远 %.0f 米   ·   最挤 %.0f 单',
        [FAvg[m], FFar[m], FWorst[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := Round(180 + 400 / 900 * 260);
  cv.MoveTo(y0, 454);
  cv.LineTo(y0, 526);
end;

procedure TLayaVillaForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 530, Format('结论：六个点看着"每个区都有"，可西边那块范围铺得太大 —— 客人横穿主干道走 %.0f 米，东边这个点一天 %.0f 单，取货排队到楼下。',
      [FFar[0], FWorst[0]]))
  else if FPlan = 1 then
    cv.TextOut(10, 530, Format('结论：位置挪到人堆里，平均从 %.0f 米降到 %.0f 米 —— 但仍有 %.0f 米的死角，因为东北角的点要同时管两个区。',
      [FAvg[0], FAvg[1], FFar[1]]))
  else
    cv.TextOut(10, 530, Format('结论：补上中间和东南两个点，平均 %.0f 米、最远 %.0f 米、最挤 %.0f 单 —— 三条线全过。',
      [FAvg[2], FFar[2], FWorst[2]]));

  cv.TextOut(10, 546, Format('判据：平均 ≤400 米、最远 ≤800 米、无点超 %d 单。① %.0f/%.0f/%.0f；② %.0f/%.0f/%.0f；③ %.0f/%.0f/%.0f —— 只有 ③ 三条全过。',
    [CAP_PER_ST,
     FAvg[0], FFar[0], FWorst[0],
     FAvg[1], FFar[1], FWorst[1],
     FAvg[2], FFar[2], FWorst[2]]));
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaVillaForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f 米', [FAvg[m]]);
  lblV2.Caption := Format('%.0f 米', [FFar[m]]);
  lblV3.Caption := Format('%.0f 单', [FWorst[m]]);
  lblV4.Caption := Format('%d 个', [FNSt]);

  if FAvg[m] <= 400 then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FWorst[m] <= CAP_PER_ST then lblV3.Font.Color := MakeRGB(38, 120, 84)
  else lblV3.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这片区' + LineEnding +
    '· 6 个小区，11800 人' + LineEnding +
    '· 人均 0.13 单/天' + LineEnding +
    '· 单点容量 400 单/天' + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 平均步行 ≤400 米' + LineEnding +
    '· 最远 ≤800 米' + LineEnding +
    '· 无点超 400 单' + LineEnding + LineEnding +
    '为什么不能只看"有点"' + LineEnding +
    '· 点的位置决定范围' + LineEnding +
    '· 范围的面积决定走路' + LineEnding +
    '· 范围里的人数决定排队';
end;

procedure TLayaVillaForm.SaveStatsCsv;
var
  sl: TStringList;
  m, k: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        sl.Add(Format('avg_%s|%.1f', [KeyOf(m), FAvg[m]]));
        sl.Add(Format('far_%s|%.1f', [KeyOf(m), FFar[m]]));
        sl.Add(Format('worst_%s|%.0f', [KeyOf(m), FWorst[m]]));
        sl.Add(Format('pop_%s|%.0f', [KeyOf(m), FPop[m]]));
        sl.Add(Format('n_%s|%d', [KeyOf(m), FPlanN[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
        for k := 0 to FPlanN[m] - 1 do
          sl.Add(Format('st_%s_%d|%d|%d', [KeyOf(m), k + 1, FPlanSX[m, k], FPlanSY[m, k]]));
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

procedure TLayaVillaForm.SaveScreenshot;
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

procedure TLayaVillaForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaVillaForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaVillaForm.AttachService;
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

procedure TLayaVillaForm.AttachWork;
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

procedure TLayaVillaForm.AttachDone;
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

procedure TLayaVillaForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaVillaForm.btnAdviceClick(Sender: TObject);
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
    'A community group-buying operation covers three adjacent residential compounds with ' +
    '11800 residents in total, spread over an area of about 2.2 by 1.3 kilometres. Each ' +
    'resident orders about 0.13 times a day, so roughly 1530 parcels a day must be picked ' +
    'up at pickup stations. A station can handle at most 400 parcels a day before the queue ' +
    'spills onto the street. ' +
    'Today there are 6 pickup stations, but they all sit along the eastern half of the map: ' +
    'the two western compounds have their nearest station across a main road, and residents ' +
    'there walk up to %.0f metres, while the busiest station serves %.0f parcels a day. ' +
    'Average walking distance today is %.0f metres. ' +
    'Option asis keeps these 6 stations where they are. ' +
    'Option move6 renegotiates all 6 sites and moves them onto the population centres, which ' +
    'costs 18000 CNY once; average walking distance drops to %.0f metres, but the farthest ' +
    'resident still walks %.0f metres and the busiest station still handles %.0f parcels, ' +
    'because one station in the north-east must cover two separate compounds. ' +
    'Option add8 keeps the six relocated sites and adds two more, one in the middle and one in ' +
    'the south-east, costing 34000 a year; average walking distance falls to %.0f metres, the ' +
    'farthest resident walks %.0f metres, and the busiest station handles %.0f parcels. ' +
    'The operator sets three requirements: average walking distance at most 400 metres, the ' +
    'farthest resident at most 800 metres, and no station above 400 parcels a day. ' +
    'Question: which station layout should the operator adopt?',
    [FFar[0], FWorst[0], FAvg[0], FAvg[1], FFar[1], FWorst[1], FAvg[2], FFar[2], FWorst[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the pickup-station layout the operator should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'asis',
    'Keep the six existing stations where they are, accept that western residents walk over a ' +
    'kilometre and the busiest station is overwhelmed');
  LayaChoiceOption(FQuestions.O['act'], 'move6',
    'Relocate all six stations onto the population centres, cheaper but still leaves a long ' +
    'walk in the north-east and one over-loaded station');
  LayaChoiceOption(FQuestions.O['act'], 'add8',
    'Relocate the six and add two more in the middle and the south-east, the only layout that ' +
    'meets all three requirements at once');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 平均 %.0f 米 / 最远 %.0f 米 / 最挤 %.0f 单（达标 %d）',
    [FKey, FAvg[mi], FFar[mi], FWorst[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种布点…）';
  TLayaBusy.Show(Self, '正在算覆盖…', '6 个小区 × 三种布点');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaVillaForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaVillaForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由运营最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  UsePlan(FPlan);
  ComputeOne(FPlan);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaVillaForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  UsePlan(FPlan);
  ComputeOne(FPlan);
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 平均 %.0f 米 / 最挤 %.0f 单', [PlanName(FPlan), FAvg[FPlan], FWorst[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaVillaForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 6 个小区 11800 人，三种布点');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → %d 点，平均 %.0f 米，最远 %.0f 米，最挤 %.0f 单，覆盖 %.0f 人（达标 %d）',
            [PlanName(m), FPlanN[m], FAvg[m], FFar[m], FWorst[m], FPop[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
        UsePlan(FPlan);
        ComputeOne(FPlan);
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

procedure TLayaVillaForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 2;
  FKey := 'add8';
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

    LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 米（本机 %s）',
      [FAvg[0], FAvg[1], FAvg[2], FKey]));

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

procedure TLayaVillaForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaVillaForm.FormDestroy(Sender: TObject);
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

procedure TLayaVillaForm.LayoutAll;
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

procedure TLayaVillaForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
