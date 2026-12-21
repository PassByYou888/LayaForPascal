unit Laya_Villa_Frm;
// ============================================================================
//  _265_Laya_Villa - 6 个自提点，有人走 1.2 公里，有人排队到楼下
//
//  痛点：三个相邻小区一万多人做社区团购，现在 6 个自提点。地图上看着
//  "每个小区都有点"，可实际是：西边那两个点的客人要横穿一条主干道走
//  1.2 公里；东边那个点一天 600 多单，取货排队排到楼下。
//  "有没有点"和"点在哪"是两件事 —— 光有点不够，位置要落在人的重心上。
//
//  视觉：维诺剖分（Voronoi）。整张地图按"离哪个点最近"切成六块，
//  每一块就是那个点的真实服务范围。范围大 = 那个点的客人走得远；
//  范围里人多 = 那个点要挤爆。一眼看出哪块是"空白"，哪块是"肿的"。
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

  MX0 = 34; MY0 = 92;           // 地图左上（画布坐标）
  MAPW = 560; MAPH = 336;       // 地图尺寸（像素），1 px = 4 米
  M_PER_PX = 4.0;

  NCity = 6;
  NStMax = 8;

  STEPX = 4;                    // 采样步长
  STEPY = 4;

  ORD_PER_HEAD = 0.13;          // 人均每天下单
  CAP_PER_ST = 400;             // 单点日容量

type
  TLayaVillaForm = class(TForm)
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

    FCityX, FCityY, FCityW, FCityH, FCityPop: array[0..NCity-1] of Integer;
    FPlanSX, FPlanSY: array[0..2, 0..NStMax-1] of Integer;   // 三档的站点坐标
    FPlanN: array[0..2] of Integer;                           // 三档各几个点

    FSX, FSY: array[0..NStMax-1] of Integer;   // 当前档
    FNSt: Integer;
    FLoad: array[0..NStMax-1] of Double;       // 每点日单量
    FAvg: array[0..2] of Double;               // 平均步行（米）
    FFar: array[0..2] of Double;               // 最远步行
    FWorst: array[0..2] of Double;             // 最挤的点单量
    FPop: array[0..2] of Double;               // 覆盖人口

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
    procedure SetupData;
    procedure ComputeAll;
    procedure ComputeOne(const m: Integer);
    procedure UsePlan(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  NegCost(const m: Integer): Double;
    function  AreaColor(const k: Integer): TColor;
    procedure Render;
    procedure DrawMap(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaVillaForm: TLayaVillaForm;

implementation

{$R *.dfm}

procedure TLayaVillaForm.SetupData;
begin
  // 六个小区（地图内坐标，单位 px）；小区之间留出道路和空地
  FCityX[0] := 20;  FCityY[0] := 20;  FCityW[0] := 132; FCityH[0] := 104; FCityPop[0] := 3200;  // 翠苑
  FCityX[1] := 172; FCityY[1] := 14;  FCityW[1] := 140; FCityH[1] := 110; FCityPop[1] := 2800;  // 金桂
  FCityX[2] := 332; FCityY[2] := 26;  FCityW[2] := 150; FCityH[2] := 130; FCityPop[2] := 2200;  // 白沙
  FCityX[3] := 24;  FCityY[3] := 192; FCityW[3] := 140; FCityH[3] := 120; FCityPop[3] := 1500;  // 柳岸
  FCityX[4] := 196; FCityY[4] := 182; FCityW[4] := 150; FCityH[4] := 132; FCityPop[4] := 1200;  // 梅岭
  FCityX[5] := 384; FCityY[5] := 200; FCityW[5] := 142; FCityH[5] := 102; FCityPop[5] := 900;   // 竹溪

  // ① 现状：6 个点，三个挤在东北、三个挤在中部，西边两个小区没人管
  FPlanN[0] := 6;
  FPlanSX[0, 0] := 378; FPlanSY[0, 0] := 58;
  FPlanSX[0, 1] := 424; FPlanSY[0, 1] := 92;
  FPlanSX[0, 2] := 452; FPlanSY[0, 2] := 60;
  FPlanSX[0, 3] := 302; FPlanSY[0, 3] := 196;
  FPlanSX[0, 4] := 330; FPlanSY[0, 4] := 244;
  FPlanSX[0, 5] := 262; FPlanSY[0, 5] := 186;

  // ② 六个点重谈到每个小区重心（一区一点）
  FPlanN[1] := 6;
  FPlanSX[1, 0] := 84;  FPlanSY[1, 0] := 70;
  FPlanSX[1, 1] := 242; FPlanSY[1, 1] := 68;
  FPlanSX[1, 2] := 406; FPlanSY[1, 2] := 90;
  FPlanSX[1, 3] := 94;  FPlanSY[1, 3] := 252;
  FPlanSX[1, 4] := 270; FPlanSY[1, 4] := 248;
  FPlanSX[1, 5] := 454; FPlanSY[1, 5] := 250;

  // ③ 再加两个点：翠苑太大，一个点吃不下，拆成两个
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

        d := Sqrt(bd) * M_PER_PX;                     // 米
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
    1: Result := 18000;          // 6 个点全部重签场地
    2: Result := 34000;          // 重签 + 2 个新点租金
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

function TLayaVillaForm.AreaColor(const k: Integer): TColor;
begin
  case k mod 8 of
    1: Result := RGB(228, 238, 214);
    2: Result := RGB(250, 234, 208);
    3: Result := RGB(240, 220, 228);
    4: Result := RGB(218, 224, 244);
    5: Result := RGB(226, 240, 236);
    6: Result := RGB(244, 238, 212);
    7: Result := RGB(232, 226, 242);
  else
    Result := RGB(214, 231, 240);
  end;
end;

procedure TLayaVillaForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  %d 个点  ·  平均走 %.0f 米  ·  最远 %.0f 米  ·  最挤 %.0f 单/天',
    [PlanName(FPlan), FNSt, FAvg[FPlan], FFar[FPlan], FWorst[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '维诺剖分：整片地图按"离哪个点最近"切成几块，每块就是那个点的真实服务范围。范围大=客人走得远，范围里人多=要挤爆。');

  DrawMap(cv);
  DrawBars(cv);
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

  // 底
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(248, 249, 251);
  cv.FillRect(Rect(MX0, MY0, MX0 + MAPW, MY0 + MAPH));

  // 维诺填充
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

  // 小区框
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  for c := 0 to NCity - 1 do
    begin
      cx := MX0 + FCityX[c];
      cy := MY0 + FCityY[c];
      cv.Pen.Color := RGB(150, 154, 162);
      cv.Pen.Style := psDash;
      cv.Rectangle(cx, cy, cx + FCityW[c], cy + FCityH[c]);
      cv.Pen.Style := psSolid;
      cv.Font.Color := RGB(96, 100, 108);
      cv.TextOut(cx + 8, cy + 6, nm[c]);
    end;

  // 地图外框
  cv.Pen.Color := RGB(196, 200, 208);
  cv.Rectangle(MX0, MY0, MX0 + MAPW, MY0 + MAPH);
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(170, 174, 180);
  cv.TextOut(MX0 + MAPW - 96, MY0 + MAPH - 14, '2.2 公里 × 1.3 公里');

  // 站点
  for k := 0 to FNSt - 1 do
    begin
      over := FLoad[k] > CAP_PER_ST;
      cx := MX0 + FSX[k];
      cy := MY0 + FSY[k];

      if over then
        begin
          cv.Brush.Color := RGB(206, 84, 74);
          cv.Pen.Color := RGB(150, 40, 32);
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Brush.Color := RGB(72, 92, 126);
          cv.Pen.Color := RGB(40, 56, 84);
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
      if over then cv.Font.Color := RGB(168, 40, 32)
      else cv.Font.Color := RGB(56, 72, 100);
      cv.TextOut(cx - 14, cy + 12, Format('%.0f 单', [FLoad[k]]));
      if over then
        begin
          cv.Font.Color := RGB(206, 84, 74);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 442, '三种布点：平均步行距离（条越短越好，红线 400 米）');

  for m := 0 to 2 do
    begin
      y0 := 458 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 2, PlanName(m));

      w := Round(FAvg[m] / 900 * 260);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 18));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 2, Format('%.0f 米   ·   最远 %.0f 米   ·   最挤 %.0f 单',
        [FAvg[m], FFar[m], FWorst[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := Round(180 + 400 / 900 * 260);
  cv.MoveTo(y0, 454);
  cv.LineTo(y0, 526);
end;

procedure TLayaVillaForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00686868;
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

procedure TLayaVillaForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f 米', [FAvg[m]]);
  lblV2.Caption := Format('%.0f 米', [FFar[m]]);
  lblV3.Caption := Format('%.0f 单', [FWorst[m]]);
  lblV4.Caption := Format('%d 个', [FNSt]);

  if FAvg[m] <= 400 then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FWorst[m] <= CAP_PER_ST then lblV3.Font.Color := RGB(38, 120, 84)
  else lblV3.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这片区' + sLineBreak +
    '· 6 个小区，11800 人' + sLineBreak +
    '· 人均 0.13 单/天' + sLineBreak +
    '· 单点容量 400 单/天' + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 平均步行 ≤400 米' + sLineBreak +
    '· 最远 ≤800 米' + sLineBreak +
    '· 无点超 400 单' + sLineBreak + sLineBreak +
    '为什么不能只看"有点"' + sLineBreak +
    '· 点的位置决定范围' + sLineBreak +
    '· 范围的面积决定走路' + sLineBreak +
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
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
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'move6' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 平均 %.0f 米 / 最远 %.0f 米 / 最挤 %.0f 单（达标 %d）',
    [FKey, FAvg[mi], FFar[mi], FWorst[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种布点…）';
  TLayaBusy.Show(Self, '正在算覆盖…', '6 个小区 × 三种布点');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由运营最后定';

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'move6' then mi := 1;
  FPlan := mi;
  ComputeOne(FPlan);
  Render;
  UpdateKpi;
end;

procedure TLayaVillaForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  UsePlan(FPlan);
  ComputeOne(FPlan);
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 平均 %.0f 米 / 最挤 %.0f 单', [PlanName(FPlan), FAvg[FPlan], FWorst[FPlan]]));
end;

procedure TLayaVillaForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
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
        ComputeOne(FPlan);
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
            Halt(2);
          end;
      end;
    end;
end;

procedure TLayaVillaForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 2;
  FKey := 'add8';

  Caption := '6 个自提点，有人走 1.2 公里，有人排队到楼下（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  ComputeAll;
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

  LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 米（本机 %s）',
    [FAvg[0], FAvg[1], FAvg[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaVillaForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaVillaForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaVillaForm.BuildUi;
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
      Caption := '6 个自提点，有人走 1.2 公里，有人排队到楼下';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：三个相邻小区、11800 人的社区团购，现在 6 个自提点。地图上看着"每个区都有点"，' +
        '可实际是西边那两个点的客人要横穿主干道走 1.2 公里，东边那个点一天 600 多单、取货排队到楼下。' +
        '"有没有点"和"点在哪"是两件事 —— 图里每一块颜色就是一个点的真实服务范围，范围大小、里面人多不多，决定该不该动。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种布点间切 → ② 【连接服务】 → ③ 【让 laya 判】该不该再补两个点';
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
      Caption := '维诺剖分（每块颜色 = 一个点的服务范围）/ 三种布点 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '平均步行'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '最远一位'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '最挤的点'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 74; Caption := '站点数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 176; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 274; Height := 28;
      Caption := '让 laya 判：该不该再补两个点'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 336; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070; Caption := '';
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
end;

procedure TLayaVillaForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaVillaForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
