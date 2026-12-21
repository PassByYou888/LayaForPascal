unit _261_Laya_Bun_LCL_Frm;
// ============================================================================
//  _261_Laya_Bun - a bun 1.5 grams light costs 1080 CNY a month
//
//  A breakfast shop bakes buns to 85 g (81-89 g is acceptable). The owner only
//  watches "how many trays sold today", never "how heavy is a tray". A new cook
//  works with a loose hand, every bun is 1.5 g light, nobody complains, and the
//  revenue is already leaking: 800 buns a day, 26 days a month.
//
//  Visual: top is an X-bar control chart of 30 tray means with three limits,
//  bottom is a histogram of 150 single buns against the spec lines - the first
//  answers "when did it go wrong", the second "how many are bad right now".
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; the VCL BuildUi
//  procedure is gone because every control lives in the .lfm.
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

  NLOT = 30;
  NPER = 5;
  NUNIT = NLOT * NPER;

  GX0 = 70; GX1 = 612;          // chart area, left and right
  CY0 = 62;  CY1 = 288;         // control chart, top and bottom
  HY0 = 322; HY1 = 460;         // histogram, top and bottom
  NBIN = 24;                    // histogram spans 78..90, one bin per 0.5 g
  BIN0 = 78.0;

  TARGET = 85.0;
  USL = 89.0;
  LSL = 81.0;

  // 40 trays a day, 20 buns a tray, 26 days a month; a bun sells at 3 CNY / 85 g
  DAY_BUNS = 800;
  DAYS = 26;
  PRICE_PER_G = 3.0 / 85.0;

type
  TLayaBunForm = class(TForm)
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

    FBar: array[0..2, 0..NLOT-1] of Double;      // 30 tray means per plan
    FUnit: array[0..2, 0..NUNIT-1] of Double;    // 150 single buns per plan
    FMean: array[0..2] of Double;
    FSig: array[0..2] of Double;
    FCpk: array[0..2] of Double;
    FBad: array[0..2] of Integer;                // outside USL / LSL
    FLoss: array[0..2] of Double;                // CNY lost in a month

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
    procedure Render;
    procedure DrawXbar(const cv: TCanvas);
    procedure DrawHist(const cv: TCanvas);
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
  LayaBunForm: TLayaBunForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaBunForm.SetupData;
const
  // (1) 30 tray means: the old cook is fine, the new cook goes loose, he comes back
  B0: array[0..29] of Double =
    (85.1, 85.4, 84.8, 85.2, 84.9, 85.3, 85.5, 84.7, 85.0,
     85.2, 84.8, 85.1, 85.0, 85.3, 84.9, 85.2, 85.1, 84.9,
     79.9, 80.2, 79.6, 80.0, 80.1, 79.8, 79.7, 80.3, 79.9,
     84.8, 85.0, 84.7);
  // (2) scold the cook: he climbs back to about 82.8, but the spread stays
  B1: array[0..29] of Double =
    (85.1, 85.4, 84.8, 85.2, 84.9, 85.3, 85.5, 84.7, 85.0,
     85.2, 84.8, 85.1, 85.0, 85.3, 84.9, 85.2, 85.1, 84.9,
     83.1, 82.6, 83.2, 82.4, 83.4, 82.8, 82.5, 83.3, 82.7,
     84.8, 85.0, 84.7);
  // (3) weigh it out: 38 g dough, 32 g filling, every bun lands on 85.1
  B2: array[0..29] of Double =
    (85.1, 85.2, 85.0, 85.3, 84.9, 85.1, 85.2, 85.0, 85.1, 85.2,
     84.9, 85.1, 85.0, 85.2, 85.1, 85.0, 85.3, 85.1, 85.0,
     85.1, 85.2, 84.9, 85.1, 85.0, 85.2, 85.1, 85.0, 85.1, 85.2, 85.0);
  JIT: array[0..4] of Double = (-0.85, -0.38, 0.06, 0.44, 0.83);
var
  i, k, m: Integer;
  sc: Double;
begin
  for i := 0 to NLOT - 1 do
    begin
      FBar[0, i] := B0[i];
      FBar[1, i] := B1[i];
      FBar[2, i] := B2[i];
    end;

  for m := 0 to 2 do
    begin
      if m = 0 then sc := 0.75
      else if m = 1 then sc := 0.70
      else sc := 0.90;
      for i := 0 to NLOT - 1 do
        for k := 0 to NPER - 1 do
          FUnit[m, i * NPER + k] := FBar[m, i] + JIT[k] * sc;
    end;
end;

procedure TLayaBunForm.Compute;
var
  m, i: Integer;
  s, sq, d: Double;
begin
  for m := 0 to 2 do
    begin
      s := 0;
      for i := 0 to NUNIT - 1 do s := s + FUnit[m, i];
      FMean[m] := s / NUNIT;
      sq := 0;
      for i := 0 to NUNIT - 1 do
        begin
          d := FUnit[m, i] - FMean[m];
          sq := sq + d * d;
        end;
      FSig[m] := Sqrt(sq / (NUNIT - 1));
      if FSig[m] < 0.01 then FSig[m] := 0.01;
      FCpk[m] := Min(USL - FMean[m], FMean[m] - LSL) / (3.0 * FSig[m]);

      FBad[m] := 0;
      for i := 0 to NUNIT - 1 do
        if (FUnit[m, i] > USL) or (FUnit[m, i] < LSL) then Inc(FBad[m]);

      // 800 buns a day, 26 days a month, 3 CNY per 85 g: grams turn into money
      FLoss[m] := (TARGET - FMean[m]) * DAY_BUNS * DAYS * PRICE_PER_G;
      if FLoss[m] < 0 then FLoss[m] := 0;
    end;
  PickLocal;
end;

function TLayaBunForm.OkPlan(const m: Integer): Boolean;
begin
  Result := FCpk[m] >= 1.33;
end;

procedure TLayaBunForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FCpk[m] > FCpk[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FCpk[m] > FCpk[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaBunForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只罚师傅';
    2: Result := '③ 过秤定量';
  else
    Result := '① 照现在这样';
  end;
end;

function TLayaBunForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'blame';
    2: Result := 'weigh';
  else
    Result := 'asis';
  end;
end;

function TLayaBunForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'blame' then Result := 1
  else if k = 'weigh' then Result := 2
  else Result := 0;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaBunForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  均值 %.2f g  ·  σ %.2f  ·  CPK %.2f  ·  不合格 %d 个',
    [PlanName(FPlan), FMean[FPlan], FSig[FPlan], FCpk[FPlan], FBad[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '上：30 笼的每笼均值和三条控制限（一笼 5 个，标准 85 g）。下：150 个单件的重量分布，两条红虚线是 81 / 89 g 的规格。');

  FStage := 'xbar';
  DrawXbar(cv);
  FStage := 'hist';
  DrawHist(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBunForm.DrawXbar(const cv: TCanvas);
var
  i, x, y, yc, yu, yl: Integer;
  m, sb: Double;
  lo, hi: Double;
  prevX, prevY: Integer;
  out1: Boolean;
begin
  m := FMean[FPlan];
  sb := FSig[FPlan] / Sqrt(NPER);      // standard deviation of a mean
  yc := 0; yu := 0; yl := 0;

  lo := 78.0; hi := 90.0;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(GX0 - 58, CY0 - 16, 'X-bar 控制图');

  // grid and y axis
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 160);
  for i := 0 to 6 do
    begin
      y := CY1 - Round(i / 6.0 * (CY1 - CY0));
      cv.Pen.Color := MakeRGB(240, 242, 246);
      cv.MoveTo(GX0, y);
      cv.LineTo(GX1, y);
      cv.TextOut(GX0 - 30, y - 7, Format('%d', [78 + i * 2]));
    end;

  yc := CY1 - Round((m - lo) / (hi - lo) * (CY1 - CY0));
  yu := CY1 - Round((m + 3 * sb - lo) / (hi - lo) * (CY1 - CY0));
  yl := CY1 - Round((m - 3 * sb - lo) / (hi - lo) * (CY1 - CY0));

  // UCL / LCL
  cv.Pen.Color := MakeRGB(206, 122, 100);
  cv.Pen.Style := psDash;
  cv.MoveTo(GX0, yu); cv.LineTo(GX1, yu);
  cv.MoveTo(GX0, yl); cv.LineTo(GX1, yl);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(196, 108, 90);
  cv.TextOut(GX1 - 52, yu - 14, Format('UCL %.2f', [m + 3 * sb]));
  cv.TextOut(GX1 - 52, yl + 2, Format('LCL %.2f', [m - 3 * sb]));

  // CL
  cv.Pen.Color := MakeRGB(110, 160, 130);
  cv.MoveTo(GX0, yc); cv.LineTo(GX1, yc);
  cv.Font.Color := MakeRGB(70, 130, 96);
  cv.TextOut(GX0 + 4, yc - 14, Format('CL %.2f', [m]));

  // polyline and points
  prevX := -1; prevY := 0;
  for i := 0 to NLOT - 1 do
    begin
      x := GX0 + Round(i / (NLOT - 1.0) * (GX1 - GX0));
      y := CY1 - Round((FBar[FPlan, i] - lo) / (hi - lo) * (CY1 - CY0));
      out1 := (FBar[FPlan, i] > m + 3 * sb) or (FBar[FPlan, i] < m - 3 * sb);
      if prevX >= 0 then
        begin
          if out1 then cv.Pen.Color := MakeRGB(200, 86, 74)
          else cv.Pen.Color := MakeRGB(120, 138, 168);
          cv.Pen.Width := 2;
          cv.MoveTo(prevX, prevY);
          cv.LineTo(x, y);
          cv.Pen.Width := 1;
        end;
      cv.Brush.Style := bsSolid;
      if out1 then cv.Brush.Color := MakeRGB(200, 86, 74)
      else cv.Brush.Color := clWhite;
      cv.Pen.Color := MakeRGB(120, 138, 168);
      if out1 then cv.Pen.Color := MakeRGB(200, 86, 74);
      cv.Ellipse(x - 3, y - 3, x + 4, y + 4);
      prevX := x; prevY := y;
    end;
  cv.Brush.Style := bsClear;

  // x axis labels
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(160, 164, 170);
  cv.TextOut(GX0 - 2, CY1 + 4, '1');
  cv.TextOut(GX0 + Round(11 / 29.0 * (GX1 - GX0)) - 4, CY1 + 4, '12');
  cv.TextOut(GX0 + Round(18 / 29.0 * (GX1 - GX0)) - 4, CY1 + 4, '19');
  cv.TextOut(GX1 - 12, CY1 + 4, '30');

  // mark where the new cook started
  x := GX0 + Round(18 / 29.0 * (GX1 - GX0));
  cv.Pen.Color := MakeRGB(224, 228, 236);
  cv.MoveTo(x, CY0 + 4);
  cv.LineTo(x, CY1);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(160, 120, 90);
  cv.TextOut(x + 4, CY0 + 6, '新师傅上岗');
end;

procedure TLayaBunForm.DrawHist(const cv: TCanvas);
var
  cnt: array[0..NBIN-1] of Integer;
  i, b, x, y, x0, x1, y0, mx, bx: Integer;
  v: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(GX0 - 58, HY0 - 18, '单件重量分布（150 个）');

  for b := 0 to NBIN - 1 do cnt[b] := 0;
  for i := 0 to NUNIT - 1 do
    begin
      v := FUnit[FPlan, i];
      b := Trunc((v - BIN0) / 0.5);
      if b < 0 then b := 0;
      if b > NBIN - 1 then b := NBIN - 1;
      Inc(cnt[b]);
    end;

  mx := 0;
  for b := 0 to NBIN - 1 do if cnt[b] > mx then mx := cnt[b];
  if mx = 0 then mx := 1;

  bx := Round((GX1 - GX0) / NBIN);

  // spec line positions
  x0 := GX0 + Round((LSL - BIN0) / 12.0 * (GX1 - GX0));
  x1 := GX0 + Round((USL - BIN0) / 12.0 * (GX1 - GX0));

  // in-spec background
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(246, 250, 247);
  cv.FillRect(Rect(x0, HY0, x1, HY1));
  cv.Brush.Style := bsClear;

  // bars
  for b := 0 to NBIN - 1 do
    begin
      if cnt[b] = 0 then Continue;
      x := GX0 + b * bx;
      y := HY1 - Round(cnt[b] / mx * (HY1 - HY0 - 8));
      v := BIN0 + b * 0.5 + 0.25;
      cv.Brush.Style := bsSolid;
      if (v > USL) or (v < LSL) then cv.Brush.Color := MakeRGB(216, 138, 124)
      else cv.Brush.Color := MakeRGB(128, 168, 188);
      cv.Pen.Style := psClear;
      cv.FillRect(Rect(x + 1, y, x + bx - 1, HY1));
      cv.Pen.Style := psSolid;
      cv.Brush.Style := bsClear;
    end;

  // spec lines
  cv.Pen.Color := MakeRGB(206, 78, 66);
  cv.Pen.Width := 2;
  cv.Pen.Style := psDash;
  cv.MoveTo(x0, HY0 - 4); cv.LineTo(x0, HY1 + 4);
  cv.MoveTo(x1, HY0 - 4); cv.LineTo(x1, HY1 + 4);
  cv.Pen.Style := psSolid;
  cv.Pen.Width := 1;

  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(198, 74, 62);
  cv.TextOut(x0 - 26, HY0 - 14, 'LSL 81');
  cv.TextOut(x1 - 16, HY0 - 14, 'USL 89');

  // target line
  b := Round((TARGET - BIN0) / 12.0 * (GX1 - GX0)) + GX0;
  cv.Pen.Color := MakeRGB(96, 158, 118);
  cv.Pen.Style := psDot;
  cv.MoveTo(b, HY0 - 4); cv.LineTo(b, HY1 + 4);
  cv.Pen.Style := psSolid;
  cv.Font.Color := MakeRGB(76, 136, 96);
  cv.Font.Size := 7;
  cv.TextOut(b + 3, HY0 + 2, '85');

  // baseline
  cv.Pen.Color := MakeRGB(200, 204, 212);
  cv.MoveTo(GX0, HY1); cv.LineTo(GX1, HY1);

  // x axis ticks
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(156, 160, 166);
  for i := 0 to 12 do
    begin
      x := GX0 + Round(i / 12.0 * (GX1 - GX0));
      cv.TextOut(x - 8, HY1 + 4, Format('%d', [78 + i]));
    end;

  // out-of-spec count
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(198, 74, 62);
  cv.TextOut(300, HY0 - 18, Format('出规格 %d / 150 个', [FBad[FPlan]]));
end;

procedure TLayaBunForm.DrawVerdict(const cv: TCanvas);
var
  y: Integer;
begin
  y := 480;
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, y, Format('结论：19-27 这九笼全在 LCL 下面 —— 新师傅上岗那天起就没对过，只是没人看。一个月少 %.0f 元。', [FLoss[0]]))
  else if FPlan = 1 then
    cv.TextOut(10, y, Format('结论：骂一顿，均值从 %.1f 拉回 %.1f，可三个人的手法还各走各的 —— CPK 只有 %.2f。', [FMean[0], FMean[1], FCpk[1]]))
  else
    cv.TextOut(10, y, Format('结论：面团 38 g、馅 32 g，一台 40 块的小秤过一遍 —— 30 笼全贴 CL，CPK %.2f，一个月把 %.0f 元挣回来。', [FCpk[2], FLoss[0]]));

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00686868);
  cv.TextOut(10, y + 18, '控制图看"什么时候开始不对"：点出了三条限就是过程变了，不是运气差。19 点之前 18 个点都在带子里，说明前 18 笼本来是稳的。');
  cv.TextOut(10, y + 34, '直方图看"现在什么样"：左边那条尾巴就是新师傅的九笼，45 个单件全掉到 81 g 以下。合格区里贴边的那些，客人拿着就觉得包子小了。');
  cv.TextOut(10, y + 50, 'CPK = 距规格限最近的那一边 ÷ 3σ。1.33 是行业里"还算稳"的门槛，1.0 意味着每一千个就有几个出界。');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(176, 92, 62);
  cv.TextOut(10, y + 68, Format('判据：CPK ≥1.33。① %.2f（不合格 %d 个）；② %.2f（%d 个）；③ %.2f（%d 个）。', [FCpk[0], FBad[0], FCpk[1], FBad[1], FCpk[2], FBad[2]]));
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaBunForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.2f', [FCpk[m]]);
  lblV2.Caption := Format('%.2f g', [FMean[m]]);
  lblV3.Caption := Format('%.2f', [FSig[m]]);
  lblV4.Caption := Format('%d 个', [FBad[m]]);

  if OkPlan(m) then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FBad[m] = 0 then lblV4.Font.Color := MakeRGB(38, 120, 84)
  else lblV4.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这家早点铺' + LineEnding +
    '· 一天 40 笼，一笼 20 个' + LineEnding +
    '· 一天 800 个，一个月 26 天' + LineEnding +
    '· 标准 85 g，合格 81-89 g' + LineEnding +
    '· 三个师傅轮班' + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· CPK ≥ 1.33' + LineEnding + LineEnding +
    '三个做法' + LineEnding +
    Format('① 照现在：CPK %.2f', [FCpk[0]]) + LineEnding +
    Format('② 只罚师傅：CPK %.2f', [FCpk[1]]) + LineEnding +
    Format('③ 过秤定量：CPK %.2f', [FCpk[2]]) + LineEnding + LineEnding +
    '为什么 ② 不够' + LineEnding +
    '· 骂一顿能改均值，改不了手法' + LineEnding +
    '· 三个人的面团大小还是靠手感' + LineEnding + LineEnding +
    '为什么 ③ 才对' + LineEnding +
    '· 面团 38 g、馅 32 g，各一台小秤' + LineEnding +
    '· 秤 40 块一台，一天多用 2 分钟' + LineEnding +
    Format('· 一个月少亏 %.0f 元', [FLoss[0]]);
end;

procedure TLayaBunForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for i := 0 to NLOT - 1 do
      sl.Add(Format('bar_%d_%d|%.2f', [0, i, FBar[0, i]]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('mean_%s|%.3f', [KeyOf(m), FMean[m]]));
        sl.Add(Format('sigma_%s|%.3f', [KeyOf(m), FSig[m]]));
        sl.Add(Format('cpk_%s|%.3f', [KeyOf(m), FCpk[m]]));
        sl.Add(Format('bad_%s|%d', [KeyOf(m), FBad[m]]));
        sl.Add(Format('loss_%s|%.0f', [KeyOf(m), FLoss[m]]));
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

procedure TLayaBunForm.SaveScreenshot;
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

procedure TLayaBunForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaBunForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaBunForm.AttachService;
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

procedure TLayaBunForm.AttachWork;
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

procedure TLayaBunForm.AttachDone;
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

procedure TLayaBunForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaBunForm.btnAdviceClick(Sender: TObject);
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
    'A breakfast shop makes buns. The spec is 85 grams, anything between 81 and 89 grams is ' +
    'acceptable. Three cooks work in shifts. For the first 18 trays every tray average sat ' +
    'comfortably inside the control band, then a new cook started and the next 9 tray averages ' +
    'dropped below the lower control limit, then the shop owner went back to the old cook. ' +
    'Currently the average is %.2f grams with a standard deviation of %.2f grams, so the process ' +
    'capability index CPK is %.2f and %d of 150 buns fall outside the spec. ' +
    'Option asis: change nothing, CPK stays %.2f, about %d defective buns per 150, the shop loses ' +
    '%.0f CNY a month on dough and filling that should have been in the bun. ' +
    'Option blame: scold the new cook, the average comes back to %.2f grams but each cook still ' +
    'sizes dough by feel, CPK only reaches %.2f. ' +
    'Option weigh: give each cook a small scale and fix the dough at 38 grams and the filling at ' +
    '32 grams, average %.2f grams, CPK %.2f, no defective buns. ' +
    'The owner wants CPK at or above 1.33. Question: which option should he take?',
    [FMean[0], FSig[0], FCpk[0], FBad[0], FCpk[0], FBad[0], FLoss[0],
     FMean[1], FCpk[1], FMean[2], FCpk[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick what the shop owner should do about bun weight.');
  LayaChoiceOption(FQuestions.O['act'], 'asis',
    'Change nothing although the process is out of control and losing money');
  LayaChoiceOption(FQuestions.O['act'], 'blame',
    'Scold the new cook, which fixes the average but not the variation');
  LayaChoiceOption(FQuestions.O['act'], 'weigh',
    'Give every cook a scale and fix dough and filling weights');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → CPK %.2f / 均值 %.2f / 不合格 %d（达标 %d）',
    [FKey, FCpk[mi], FMean[mi], FBad[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算 150 个包子…', '30 笼 × 5 个');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaBunForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaBunForm.AdviceDone;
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

  mi := IdxOfKey(key);

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaBunForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → CPK %.2f / 均值 %.2f / 不合格 %d',
    [PlanName(FPlan), FCpk[FPlan], FMean[FPlan], FBad[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaBunForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 30 笼均值（① 原始）');
        for i := 0 to NLOT - 1 do
          LogLine(Format('selftest  :   %d  %.2f', [i + 1, FBar[0, i]]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 均值 %.3f，σ %.3f，CPK %.3f，不合格 %d，月亏 %.0f（达标 %d）',
            [PlanName(m), FMean[m], FSig[m], FCpk[m], FBad[m], FLoss[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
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

procedure TLayaBunForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'weigh';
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

    LogLine(Format('start     : CPK ①%.2f / ②%.2f / ③%.2f（本机 %s）',
      [FCpk[0], FCpk[1], FCpk[2], FKey]));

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

procedure TLayaBunForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaBunForm.FormDestroy(Sender: TObject);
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

procedure TLayaBunForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 362;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaBunForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
