unit Laya_Bun_Frm;
// ============================================================================
//  _261_Laya_Bun - 包子轻了 1.5 克，一个月少赚 1080 块
//
//  痛点：早点铺的包子标准 85 克（81-89 克算合格）。老板只看"一天卖多少笼"，
//  从不看"一笼有多重"。新来的师傅手法松，一个包子少了 1.5 克，客人还没吭声，
//  营业额已经在漏 —— 一天 800 个、一个月 26 天，一千一百块就没了。
//
//  视觉：上面一张 X-bar 控制图（30 笼的均值，三条限），中间一张重量直方图
//  （150 个单件对着规格线）—— 一个是"什么时候开始不对"，
//  一个是"现在有多少个不合格"。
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

  NLOT = 30;
  NPER = 5;
  NUNIT = NLOT * NPER;

  GX0 = 70; GX1 = 612;          // 图区左右
  CY0 = 62;  CY1 = 288;         // 控制图上下
  HY0 = 322; HY1 = 460;         // 直方图上下
  NBIN = 24;                    // 直方图 78..90，每格 0.5 g
  BIN0 = 78.0;

  TARGET = 85.0;
  USL = 89.0;
  LSL = 81.0;

  // 一天 40 笼、一笼 20 个、一个月 26 天；包子卖 3 元 / 85 克
  DAY_BUNS = 800;
  DAYS = 26;
  PRICE_PER_G = 3.0 / 85.0;

type
  TLayaBunForm = class(TForm)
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

    FBar: array[0..2, 0..NLOT-1] of Double;      // 三档的 30 笼均值
    FUnit: array[0..2, 0..NUNIT-1] of Double;    // 三档的 150 个单件
    FMean: array[0..2] of Double;
    FSig: array[0..2] of Double;
    FCpk: array[0..2] of Double;
    FBad: array[0..2] of Integer;                // 不合格数（>USL 或 <LSL）
    FLoss: array[0..2] of Double;                // 一个月少赚多少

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
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    procedure Render;
    procedure DrawXbar(const cv: TCanvas);
    procedure DrawHist(const cv: TCanvas);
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
  LayaBunForm: TLayaBunForm;

implementation

{$R *.dfm}

procedure TLayaBunForm.SetupData;
const
  // ① 30 笼的均值：老王正常 → 新师傅松手 → 老王拉回来
  B0: array[0..29] of Double =
    (85.1, 85.4, 84.8, 85.2, 84.9, 85.3, 85.5, 84.7, 85.0,
     85.2, 84.8, 85.1, 85.0, 85.3, 84.9, 85.2, 85.1, 84.9,
     79.9, 80.2, 79.6, 80.0, 80.1, 79.8, 79.7, 80.3, 79.9,
     84.8, 85.0, 84.7);
  // ② 只罚师傅：新师傅提到 82.8 附近，但手法差异还在
  B1: array[0..29] of Double =
    (85.1, 85.4, 84.8, 85.2, 84.9, 85.3, 85.5, 84.7, 85.0,
     85.2, 84.8, 85.1, 85.0, 85.3, 84.9, 85.2, 85.1, 84.9,
     83.1, 82.6, 83.2, 82.4, 83.4, 82.8, 82.5, 83.3, 82.7,
     84.8, 85.0, 84.7);
  // ③ 过秤定量：面团 38 g、馅 32 g，个个贴 85.1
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

      // 一天 800 个、一个月 26 天；卖 3 元一个、85 克，克重直接折算成营业额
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

procedure TLayaBunForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  均值 %.2f g  ·  σ %.2f  ·  CPK %.2f  ·  不合格 %d 个',
    [PlanName(FPlan), FMean[FPlan], FSig[FPlan], FCpk[FPlan], FBad[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '上：30 笼的每笼均值和三条控制限（一笼 5 个，标准 85 g）。下：150 个单件的重量分布，两条红虚线是 81 / 89 g 的规格。');

  DrawXbar(cv);
  DrawHist(cv);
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

procedure TLayaBunForm.DrawXbar(const cv: TCanvas);
var
  i, x, y, yc, yu, yl: Integer;
  m, sb: Double;
  lo, hi: Double;
  prevX, prevY: Integer;
  out1: Boolean;
begin
  m := FMean[FPlan];
  sb := FSig[FPlan] / Sqrt(NPER);      // 均值的标准差
  yc := 0; yu := 0; yl := 0;

  lo := 78.0; hi := 90.0;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(GX0 - 58, CY0 - 16, 'X-bar 控制图');

  // 网格 + y 轴
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 160);
  for i := 0 to 6 do
    begin
      y := CY1 - Round(i / 6.0 * (CY1 - CY0));
      cv.Pen.Color := RGB(240, 242, 246);
      cv.MoveTo(GX0, y);
      cv.LineTo(GX1, y);
      cv.TextOut(GX0 - 30, y - 7, Format('%d', [78 + i * 2]));
    end;

  yc := CY1 - Round((m - lo) / (hi - lo) * (CY1 - CY0));
  yu := CY1 - Round((m + 3 * sb - lo) / (hi - lo) * (CY1 - CY0));
  yl := CY1 - Round((m - 3 * sb - lo) / (hi - lo) * (CY1 - CY0));

  // UCL / LCL
  cv.Pen.Color := RGB(206, 122, 100);
  cv.Pen.Style := psDash;
  cv.MoveTo(GX0, yu); cv.LineTo(GX1, yu);
  cv.MoveTo(GX0, yl); cv.LineTo(GX1, yl);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(196, 108, 90);
  cv.TextOut(GX1 - 52, yu - 14, Format('UCL %.2f', [m + 3 * sb]));
  cv.TextOut(GX1 - 52, yl + 2, Format('LCL %.2f', [m - 3 * sb]));

  // CL
  cv.Pen.Color := RGB(110, 160, 130);
  cv.MoveTo(GX0, yc); cv.LineTo(GX1, yc);
  cv.Font.Color := RGB(70, 130, 96);
  cv.TextOut(GX0 + 4, yc - 14, Format('CL %.2f', [m]));

  // 折线 + 点
  prevX := -1; prevY := 0;
  for i := 0 to NLOT - 1 do
    begin
      x := GX0 + Round(i / (NLOT - 1.0) * (GX1 - GX0));
      y := CY1 - Round((FBar[FPlan, i] - lo) / (hi - lo) * (CY1 - CY0));
      out1 := (FBar[FPlan, i] > m + 3 * sb) or (FBar[FPlan, i] < m - 3 * sb);
      if prevX >= 0 then
        begin
          if out1 then cv.Pen.Color := RGB(200, 86, 74)
          else cv.Pen.Color := RGB(120, 138, 168);
          cv.Pen.Width := 2;
          cv.MoveTo(prevX, prevY);
          cv.LineTo(x, y);
          cv.Pen.Width := 1;
        end;
      cv.Brush.Style := bsSolid;
      if out1 then cv.Brush.Color := RGB(200, 86, 74)
      else cv.Brush.Color := clWhite;
      cv.Pen.Color := RGB(120, 138, 168);
      if out1 then cv.Pen.Color := RGB(200, 86, 74);
      cv.Ellipse(x - 3, y - 3, x + 4, y + 4);
      prevX := x; prevY := y;
    end;
  cv.Brush.Style := bsClear;

  // x 轴标签
  cv.Font.Size := 7;
  cv.Font.Color := RGB(160, 164, 170);
  cv.TextOut(GX0 - 2, CY1 + 4, '1');
  cv.TextOut(GX0 + Round(11 / 29.0 * (GX1 - GX0)) - 4, CY1 + 4, '12');
  cv.TextOut(GX0 + Round(18 / 29.0 * (GX1 - GX0)) - 4, CY1 + 4, '19');
  cv.TextOut(GX1 - 12, CY1 + 4, '30');

  // 新师傅那段标注
  x := GX0 + Round(18 / 29.0 * (GX1 - GX0));
  cv.Pen.Color := RGB(224, 228, 236);
  cv.MoveTo(x, CY0 + 4);
  cv.LineTo(x, CY1);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(160, 120, 90);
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
  cv.Font.Color := $00404040;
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

  // 规格线位置
  x0 := GX0 + Round((LSL - BIN0) / 12.0 * (GX1 - GX0));
  x1 := GX0 + Round((USL - BIN0) / 12.0 * (GX1 - GX0));

  // 合格区背景
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(246, 250, 247);
  cv.FillRect(Rect(x0, HY0, x1, HY1));
  cv.Brush.Style := bsClear;

  // 柱
  for b := 0 to NBIN - 1 do
    begin
      if cnt[b] = 0 then Continue;
      x := GX0 + b * bx;
      y := HY1 - Round(cnt[b] / mx * (HY1 - HY0 - 8));
      v := BIN0 + b * 0.5 + 0.25;
      cv.Brush.Style := bsSolid;
      if (v > USL) or (v < LSL) then cv.Brush.Color := RGB(216, 138, 124)
      else cv.Brush.Color := RGB(128, 168, 188);
      cv.Pen.Style := psClear;
      cv.FillRect(Rect(x + 1, y, x + bx - 1, HY1));
      cv.Pen.Style := psSolid;
      cv.Brush.Style := bsClear;
    end;

  // 规格线
  cv.Pen.Color := RGB(206, 78, 66);
  cv.Pen.Width := 2;
  cv.Pen.Style := psDash;
  cv.MoveTo(x0, HY0 - 4); cv.LineTo(x0, HY1 + 4);
  cv.MoveTo(x1, HY0 - 4); cv.LineTo(x1, HY1 + 4);
  cv.Pen.Style := psSolid;
  cv.Pen.Width := 1;

  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(198, 74, 62);
  cv.TextOut(x0 - 26, HY0 - 14, 'LSL 81');
  cv.TextOut(x1 - 16, HY0 - 14, 'USL 89');

  // 目标线
  b := Round((TARGET - BIN0) / 12.0 * (GX1 - GX0)) + GX0;
  cv.Pen.Color := RGB(96, 158, 118);
  cv.Pen.Style := psDot;
  cv.MoveTo(b, HY0 - 4); cv.LineTo(b, HY1 + 4);
  cv.Pen.Style := psSolid;
  cv.Font.Color := RGB(76, 136, 96);
  cv.Font.Size := 7;
  cv.TextOut(b + 3, HY0 + 2, '85');

  // 基线
  cv.Pen.Color := RGB(200, 204, 212);
  cv.MoveTo(GX0, HY1); cv.LineTo(GX1, HY1);

  // x 轴刻度
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(156, 160, 166);
  for i := 0 to 12 do
    begin
      x := GX0 + Round(i / 12.0 * (GX1 - GX0));
      cv.TextOut(x - 8, HY1 + 4, Format('%d', [78 + i]));
    end;

  // 不合格计数
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(198, 74, 62);
  cv.TextOut(300, HY0 - 18, Format('出规格 %d / 150 个', [FBad[FPlan]]));
end;

procedure TLayaBunForm.DrawVerdict(const cv: TCanvas);
var
  y: Integer;
begin
  y := 480;
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00484848;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, y, Format('结论：19-27 这九笼全在 LCL 下面 —— 新师傅上岗那天起就没对过，只是没人看。一个月少 %.0f 元。', [FLoss[0]]))
  else if FPlan = 1 then
    cv.TextOut(10, y, Format('结论：骂一顿，均值从 %.1f 拉回 %.1f，可三个人的手法还各走各的 —— CPK 只有 %.2f。', [FMean[0], FMean[1], FCpk[1]]))
  else
    cv.TextOut(10, y, Format('结论：面团 38 g、馅 32 g，一台 40 块的小秤过一遍 —— 30 笼全贴 CL，CPK %.2f，一个月把 %.0f 元挣回来。', [FCpk[2], FLoss[0]]));

  cv.Font.Size := 8;
  cv.Font.Color := $00686868;
  cv.TextOut(10, y + 18, '控制图看"什么时候开始不对"：点出了三条限就是过程变了，不是运气差。19 点之前 18 个点都在带子里，说明前 18 笼本来是稳的。');
  cv.TextOut(10, y + 34, '直方图看"现在什么样"：左边那条尾巴就是新师傅的九笼，45 个单件全掉到 81 g 以下。合格区里贴边的那些，客人拿着就觉得包子小了。');
  cv.TextOut(10, y + 50, 'CPK = 距规格限最近的那一边 ÷ 3σ。1.33 是行业里"还算稳"的门槛，1.0 意味着每一千个就有几个出界。');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(176, 92, 62);
  cv.TextOut(10, y + 68, Format('判据：CPK ≥1.33。① %.2f（不合格 %d 个）；② %.2f（%d 个）；③ %.2f（%d 个）。', [FCpk[0], FBad[0], FCpk[1], FBad[1], FCpk[2], FBad[2]]));
end;

procedure TLayaBunForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.2f', [FCpk[m]]);
  lblV2.Caption := Format('%.2f g', [FMean[m]]);
  lblV3.Caption := Format('%.2f', [FSig[m]]);
  lblV4.Caption := Format('%d 个', [FBad[m]]);

  if OkPlan(m) then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FBad[m] = 0 then lblV4.Font.Color := RGB(38, 120, 84)
  else lblV4.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这家早点铺' + sLineBreak +
    '· 一天 40 笼，一笼 20 个' + sLineBreak +
    '· 一天 800 个，一个月 26 天' + sLineBreak +
    '· 标准 85 g，合格 81-89 g' + sLineBreak +
    '· 三个师傅轮班' + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· CPK ≥ 1.33' + sLineBreak + sLineBreak +
    '三个做法' + sLineBreak +
    Format('① 照现在：CPK %.2f', [FCpk[0]]) + sLineBreak +
    Format('② 只罚师傅：CPK %.2f', [FCpk[1]]) + sLineBreak +
    Format('③ 过秤定量：CPK %.2f', [FCpk[2]]) + sLineBreak + sLineBreak +
    '为什么 ② 不够' + sLineBreak +
    '· 骂一顿能改均值，改不了手法' + sLineBreak +
    '· 三个人的面团大小还是靠手感' + sLineBreak + sLineBreak +
    '为什么 ③ 才对' + sLineBreak +
    '· 面团 38 g、馅 32 g，各一台小秤' + sLineBreak +
    '· 秤 40 块一台，一天多用 2 分钟' + sLineBreak +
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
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
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'blame' then mi := 1;
  LogLine(Format('advice    : 本机 %s → CPK %.2f / 均值 %.2f / 不合格 %d（达标 %d）',
    [FKey, FCpk[mi], FMean[mi], FBad[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算 150 个包子…', '30 笼 × 5 个');
  FRunner.Start(AdviceWork, AdviceDone);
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
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := 0;
  if key = 'blame' then mi := 1
  else if key = 'weigh' then mi := 2;

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由老板最后定';

  // 判完回到"最终采用"的那一档（本机规则）
  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'blame' then mi := 1;
  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaBunForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → CPK %.2f / 均值 %.2f / 不合格 %d',
    [PlanName(FPlan), FCpk[FPlan], FMean[FPlan], FBad[FPlan]]));
end;

procedure TLayaBunForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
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

procedure TLayaBunForm.FormCreate(Sender: TObject);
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
  FPlan := 0;
  FKey := 'weigh';

  Caption := '包子轻了 1.5 克，一个月少赚 1080 块（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  Compute;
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

  LogLine(Format('start     : CPK ①%.2f / ②%.2f / ③%.2f（本机 %s）',
    [FCpk[0], FCpk[1], FCpk[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBunForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaBunForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaBunForm.BuildUi;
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
      Caption := '包子轻了 1.5 克，一个月少赚 1080 块';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：早点铺的包子标准 85 克（81-89 克合格），一天 40 笼、一笼 20 个、三个师傅轮班。' +
        '老板只看"一天卖多少笼"，从不看"一笼有多重"。新来的师傅手法松，一个包子少了 1.5 克，' +
        '客人还没吭声，营业额已经在漏。上面那张控制图是"什么时候开始不对"，下面那张直方图是"现在有多少个不合格"。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种做法间切 → ② 【连接服务】 → ③ 【让 laya 判】该怎么办';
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
      Caption := 'X-bar 控制图 / 单件重量分布 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := 'CPK（≥1.33）'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '平均重量'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '标准差'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '出规格'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：该怎么办'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 116;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 358; Width := 280; Height := 244;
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

procedure TLayaBunForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 362;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaBunForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
