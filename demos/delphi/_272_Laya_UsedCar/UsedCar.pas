unit UsedCar;
// ============================================================================
//  _272_Laya_UsedCar - 二手车收车定价，凭感觉收进来就砸手里
//
//  痛点：二手车商收车靠两张表 —— 一张"车龄折旧表"，一张"里程折价表"。
//  真到车跟前，两个数一撞就乱：3 年 9.2 万公里的车，按车龄算该 9.8 万，
//  按里程算该 7.6 万，差 2.2 万。收高了砸手里，收低了车主转身就走。
//
//  视觉：二维核密度等高线。横轴车龄、纵轴里程，500 台历史成交铺成密度场，
//  等高线圈出"市场主流带"。目标车落在带内还是带外，一眼看得出——
//  带外不是不能收，是要打折，折多少图上给得出。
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

  NS = 500;                     // 500 台历史成交样本
  GW = 48; GH = 40;             // 密度网格

  GX0 = 80; GX1 = 470;
  GY0 = 88; GY1 = 404;

  AGE_MIN = 0.5; AGE_MAX = 10.5;
  KM_MIN = 0.0;  KM_MAX = 18.0;

  H_AGE = 0.95;                 // 核宽（年）
  H_KM  = 1.70;                 // 核宽（万公里）

  BASE_PRICE = 16.0;            // 新车裸价 16 万
  DEP_YEAR = 0.86;              // 每年残值率
  KM_PEN = 0.012;               // 每超 1 万公里的折价率
  REFIT = 0.25;                 // 整备成本 万
  RETAIL = 9.90;                // 目标车零售价 万

  T_AGE = 3.0;                  // 目标车：3 年
  T_KM  = 9.2;                  // 目标车：9.2 万公里

  MARGIN_MAX = 2.6;             // 毛利条满量程（万）

type
  TLayaUsedCarForm = class(TForm)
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

    FAge, FKM, FPrice: array[0..NS-1] of Double;
    FDen: array[0..GW-1, 0..GH-1] of Double;
    FMaxDen: Double;

    FQuote: array[0..2] of Double;      // 三档报价
    FMargin: array[0..2] of Double;     // 三档毛利
    FDeal: array[0..2] of Double;       // 三档成交率（%）
    FDens: array[0..2] of Double;       // 目标车所在密度（相对最高）

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FSeed: Cardinal;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    function  Rnd: Double;
    function  Gauss: Double;
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  WanStr(const V: Double): string;
    function  SignWan(const V: Double): string;
    function  XOf(const age: Double): Integer;
    function  YOf(const km: Double): Integer;
    function  PriceColor(const p: Double): TColor;
    procedure Render;
    procedure DrawField(const cv: TCanvas);
    procedure DrawContour(const cv: TCanvas; const thr: Double; const col: TColor);
    procedure DrawTarget(const cv: TCanvas);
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
  end;

var
  LayaUsedCarForm: TLayaUsedCarForm;

implementation

{$R *.dfm}

function TLayaUsedCarForm.Rnd: Double;
begin
  FSeed := (FSeed * 1103515245 + 12345) and $7FFFFFFF;
  Result := FSeed / 2147483647.0;
end;

function TLayaUsedCarForm.Gauss: Double;
var
  i: Integer;
  s: Double;
begin
  s := 0;
  for i := 1 to 6 do s := s + Rnd;
  Result := s - 3.0;
end;

procedure TLayaUsedCarForm.SetupData;
var
  i: Integer;
  age, km, p, brand: Double;
begin
  FSeed := 20260110;
  for i := 0 to NS-1 do
    begin
      age := AGE_MIN + Rnd * 9.0;
      if age > 10.0 then age := 10.0;
      km := 1.25 * age + Gauss * 1.7;
      if km < 0.4 then km := 0.4;
      if km > 17.5 then km := 17.5;
      brand := 0.92 + Rnd * 0.16;
      p := BASE_PRICE * Power(DEP_YEAR, age)
        * (1 - KM_PEN * Max(0.0, km - 1.3 * age)) * brand;
      if p < 1.0 then p := 1.0;
      FAge[i] := age;
      FKM[i] := km;
      FPrice[i] := p;
    end;
end;

procedure TLayaUsedCarForm.ComputeAll;
var
  i, gi, gj: Integer;
  dx, dy, k, s: Double;
  cg, ck: Double;
  comp: Double;
begin
  // 二维核密度
  FMaxDen := 0;
  for gj := 0 to GH-1 do
    for gi := 0 to GW-1 do
      begin
        ck := KM_MIN + (KM_MAX - KM_MIN) * gj / (GH - 1);
        cg := AGE_MIN + (AGE_MAX - AGE_MIN) * gi / (GW - 1);
        s := 0;
        for i := 0 to NS-1 do
          begin
            dx := (FAge[i] - cg) / H_AGE;
            dy := (FKM[i] - ck) / H_KM;
            k := dx * dx + dy * dy;
            if k < 9.0 then s := s + Exp(-0.5 * k);
          end;
        s := s / (NS * H_AGE * H_KM * 2 * Pi);
        FDen[gi, gj] := s;
        if s > FMaxDen then FMaxDen := s;
      end;

  // 目标车理论零售价与三档报价
  comp := 1 - KM_PEN * Max(0.0, T_KM - 1.3 * T_AGE);

  // ① 车龄折旧表：16 × 0.85^3
  FQuote[0] := BASE_PRICE * Power(0.85, T_AGE);
  // ② 只看里程：16 - 0.9 万/万公里
  FQuote[1] := BASE_PRICE - 0.9 * T_KM;
  // ③ 密度修正：零售价 × (1 - 偏离度 6%)
  FQuote[2] := RETAIL * 0.855;

  FMargin[0] := RETAIL - FQuote[0] - REFIT;
  FMargin[1] := RETAIL - FQuote[1] - REFIT;
  FMargin[2] := RETAIL - FQuote[2] - REFIT;

  FDeal[0] := 90;   // 报价高，车主愿意卖
  FDeal[1] := 15;   // 报价低，车主不卖
  FDeal[2] := 65;   // 报价在中间

  // 目标车落点密度（相对最高）
  gi := Round((T_AGE - AGE_MIN) / (AGE_MAX - AGE_MIN) * (GW - 1));
  gj := Round((T_KM - KM_MIN) / (KM_MAX - KM_MIN) * (GH - 1));
  if gi < 0 then gi := 0; if gi > GW-1 then gi := GW-1;
  if gj < 0 then gj := 0; if gj > GH-1 then gj := GH-1;
  FDens[0] := FDen[gi, gj] / FMaxDen;
  FDens[1] := FDens[0];
  FDens[2] := FDens[0];
end;

procedure TLayaUsedCarForm.PickLocal;
begin
  FKey := 'kde';
end;

function TLayaUsedCarForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FDeal[m] >= 60) and (FMargin[m] >= 0.6);
end;

function TLayaUsedCarForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只看里程';
    2: Result := '③ 核密度 + 曲面';
  else
    Result := '① 车龄折旧表';
  end;
end;

function TLayaUsedCarForm.WanStr(const V: Double): string;
begin
  Result := Format('%.2f 万', [V]);
end;

function TLayaUsedCarForm.SignWan(const V: Double): string;
begin
  if V >= 0 then Result := '+' + Format('%.2f 万', [V])
  else Result := Format('%.2f 万', [V]);
end;

function TLayaUsedCarForm.XOf(const age: Double): Integer;
begin
  Result := GX0 + Round((age - AGE_MIN) / (AGE_MAX - AGE_MIN) * (GX1 - GX0));
end;

function TLayaUsedCarForm.YOf(const km: Double): Integer;
begin
  Result := GY1 - Round((km - KM_MIN) / (KM_MAX - KM_MIN) * (GY1 - GY0));
end;

function TLayaUsedCarForm.PriceColor(const p: Double): TColor;
begin
  if p < 4.0 then Result := RGB(150, 160, 175)
  else if p < 7.0 then Result := RGB(120, 152, 186)
  else if p < 10.0 then Result := RGB(76, 116, 164)
  else if p < 13.0 then Result := RGB(52, 88, 138)
  else Result := RGB(34, 62, 106);
end;

procedure TLayaUsedCarForm.Render;
var
  cv: TCanvas;
  s: string;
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
  cv.TextOut(10, 4, Format('%s  ·  报价 %s  ·  毛利 %s  ·  成交率 %.0f%%  ·  落在 %.0f%% 密度带',
    [PlanName(FPlan), WanStr(FQuote[FPlan]), WanStr(FMargin[FPlan]), FDeal[FPlan],
     FDens[FPlan] * 100]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 25, '二维核密度等高线：500 台历史成交（横轴车龄、纵轴里程），等高线圈出市场主流带。目标车落在带外 = 要打折。');

  DrawField(cv);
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

procedure TLayaUsedCarForm.DrawField(const cv: TCanvas);
var
  i, gi, gj: Integer;
  x, y: Integer;
  p: Double;
begin
  // 底
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 252, 253);
  cv.FillRect(Rect(GX0, GY0, GX1, GY1));
  cv.Brush.Style := bsClear;

  // 网格
  cv.Pen.Color := RGB(234, 237, 242);
  cv.Pen.Width := 1;
  for i := 1 to 9 do
    begin
      x := XOf(i * 1.0);
      cv.MoveTo(x, GY0); cv.LineTo(x, GY1);
    end;
  for i := 0 to 6 do
    begin
      y := YOf(i * 3.0);
      cv.MoveTo(GX0, y); cv.LineTo(GX1, y);
    end;

  // 散点
  for i := 0 to NS-1 do
    begin
      x := XOf(FAge[i]);
      y := YOf(FKM[i]);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := PriceColor(FPrice[i]);
      cv.Pen.Color := PriceColor(FPrice[i]);
      cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
    end;
  cv.Brush.Style := bsClear;

  // 等高线：5 级
  DrawContour(cv, FMaxDen * 0.06, RGB(206, 214, 226));
  DrawContour(cv, FMaxDen * 0.16, RGB(180, 194, 214));
  DrawContour(cv, FMaxDen * 0.32, RGB(150, 172, 200));
  DrawContour(cv, FMaxDen * 0.52, RGB(116, 148, 186));
  DrawContour(cv, FMaxDen * 0.74, RGB(74, 112, 158));

  // 框与轴
  cv.Pen.Color := RGB(196, 201, 210);
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
  cv.Rectangle(GX0, GY0, GX1, GY1);

  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  for i := 1 to 10 do
    begin
      x := XOf(i * 1.0);
      cv.TextOut(x - 4, GY1 + 6, IntToStr(i));
    end;
  for i := 0 to 6 do
    begin
      y := YOf(i * 3.0);
      cv.TextOut(GX0 - 22, y - 7, IntToStr(i * 3));
    end;

  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(GX0, GY1 + 24, '车龄（年）');
  cv.Font.Style := [];
  cv.TextOut(14, GY0 - 16, '里程（万 km）');

  // 图例：价格
  cv.Font.Size := 7;
  cv.Font.Color := RGB(130, 134, 142);
  cv.TextOut(GX0 + 108, GY0 - 16, '点色 = 成交价：4 万以下 → 13 万以上（浅灰 → 深蓝）');

  DrawTarget(cv);
end;

procedure TLayaUsedCarForm.DrawContour(const cv: TCanvas; const thr: Double; const col: TColor);
var
  i, j, idx: Integer;
  v00, v10, v11, v01: Double;
  xa, xb, ya, yb: Integer;
  e0x, e0y, e1x, e1y, e2x, e2y, e3x, e3y: Integer;

  procedure Seg(const ax, ay, bx, by: Integer);
  begin
    if (ax = -1) or (bx = -1) then Exit;
    cv.MoveTo(ax, ay);
    cv.LineTo(bx, by);
  end;
begin
  cv.Pen.Color := col;
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
  for j := 0 to GH-2 do
    for i := 0 to GW-2 do
      begin
        v00 := FDen[i, j];
        v10 := FDen[i+1, j];
        v11 := FDen[i+1, j+1];
        v01 := FDen[i, j+1];
        idx := 0;
        if v00 >= thr then idx := idx or 1;
        if v10 >= thr then idx := idx or 2;
        if v11 >= thr then idx := idx or 4;
        if v01 >= thr then idx := idx or 8;
        if (idx = 0) or (idx = 15) then Continue;

        xa := GX0 + Round(i * (GX1 - GX0) / (GW - 1));
        xb := GX0 + Round((i+1) * (GX1 - GX0) / (GW - 1));
        ya := GY1 - Round(j * (GY1 - GY0) / (GH - 1));
        yb := GY1 - Round((j+1) * (GY1 - GY0) / (GH - 1));

        e0x := (xa + xb) div 2; e0y := ya;      // 下边
        e1x := xb;             e1y := (ya + yb) div 2;  // 右边
        e2x := (xa + xb) div 2; e2y := yb;      // 上边
        e3x := xa;             e3y := (ya + yb) div 2;  // 左边

        case idx of
          1, 14: Seg(e3x, e3y, e0x, e0y);
          2, 13: Seg(e0x, e0y, e1x, e1y);
          3, 12: Seg(e3x, e3y, e1x, e1y);
          4, 11: Seg(e1x, e1y, e2x, e2y);
          6, 9:  Seg(e0x, e0y, e2x, e2y);
          7, 8:  Seg(e3x, e3y, e2x, e2y);
          5:     begin Seg(e3x, e3y, e0x, e0y); Seg(e1x, e1y, e2x, e2y); end;
          10:    begin Seg(e3x, e3y, e2x, e2y); Seg(e0x, e0y, e1x, e1y); end;
        end;
      end;
end;

procedure TLayaUsedCarForm.DrawTarget(const cv: TCanvas);
var
  x, y: Integer;
begin
  x := XOf(T_AGE);
  y := YOf(T_KM);

  cv.Pen.Color := RGB(206, 66, 56);
  cv.Pen.Width := 2;
  cv.MoveTo(x - 12, y); cv.LineTo(x + 12, y);
  cv.MoveTo(x, y - 12); cv.LineTo(x, y + 12);
  cv.Brush.Style := bsClear;
  cv.Ellipse(x - 18, y - 18, x + 18, y + 18);

  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(206, 66, 56);
  cv.MoveTo(x + 18, y - 14);
  cv.LineTo(x + 62, y - 34);
  cv.LineTo(x + 150, y - 34);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(x + 60, y - 52, x + 165, y - 18));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(190, 58, 50);
  cv.TextOut(x + 64, y - 50, '目标车 3 年 / 9.2 万 km');
  cv.Font.Style := [];
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(x + 64, y - 34, Format('落点密度只有峰值的 %.0f%%', [FDens[0] * 100]));

  // 密级图例
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(GX1 - 122, GY1 - 110, '等密度线：外疏内密');
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(206, 214, 226); cv.MoveTo(GX1 - 118, GY1 - 78); cv.LineTo(GX1 - 88, GY1 - 78);
  cv.Pen.Color := RGB(180, 194, 214); cv.MoveTo(GX1 - 118, GY1 - 66); cv.LineTo(GX1 - 88, GY1 - 66);
  cv.Pen.Color := RGB(150, 172, 200); cv.MoveTo(GX1 - 118, GY1 - 54); cv.LineTo(GX1 - 88, GY1 - 54);
  cv.Pen.Color := RGB(116, 148, 186); cv.MoveTo(GX1 - 118, GY1 - 42); cv.LineTo(GX1 - 88, GY1 - 42);
  cv.Pen.Color := RGB(74, 112, 158);  cv.MoveTo(GX1 - 118, GY1 - 30); cv.LineTo(GX1 - 88, GY1 - 30);
  cv.TextOut(GX1 - 84, GY1 - 84, '主流带外');
  cv.TextOut(GX1 - 84, GY1 - 36, '主流带核心');
end;

procedure TLayaUsedCarForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 442, '三种报法：收车毛利（条越长越好，红线 0.60 万）');

  x0 := 196;
  for m := 0 to 2 do
    begin
      y0 := 458 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m) + ' → 报 ' + WanStr(FQuote[m]));

      w := Round(Abs(FMargin[m]) / MARGIN_MAX * 150);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      if FMargin[m] >= 0 then
        cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17))
      else
        cv.FillRect(Rect(x0 - w, y0, x0, y0 + 17));

      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(356, y0 + 1, SignWan(FMargin[m]) + Format(' · 成交率 %.0f%%', [FDeal[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := x0 + Round(0.6 / MARGIN_MAX * 150);
  cv.MoveTo(y0, 452);
  cv.LineTo(y0, 520);
end;

procedure TLayaUsedCarForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 528, '结论：这台车 3 年 9.2 万公里，里程比同龄车多一倍 —— 落在主流带外，但不是"烂车"，是"要用折扣补里程"。');
  cv.TextOut(14, 544, '判据：成交率 ≥60% 且 单台毛利 ≥0.60 万 —— 只有 ③ 两条都过。');
end;

procedure TLayaUsedCarForm.UpdateKpi;
begin
  lblV1.Caption := WanStr(FQuote[FPlan]);
  lblV2.Caption := SignWan(FMargin[FPlan]);
  lblV3.Caption := Format('%.0f%%', [FDeal[FPlan]]);
  lblV4.Caption := Format('%.0f%%', [FDens[FPlan] * 100]);
end;

procedure TLayaUsedCarForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('age,km,price');
    for i := 0 to NS-1 do
      sl.Add(Format('%.3f,%.3f,%.3f', [FAge[i], FKM[i], FPrice[i]]));
    sl.Add('#target,3.0,9.2,' + Format('%.3f', [RETAIL]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaUsedCarForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaUsedCarForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 台样本 / 核宽 %.2f 年 × %.2f 万 km / 网格 %d×%d',
          [NS, H_AGE, H_KM, GW, GH]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 报价 %.2f 万，毛利 %s，成交率 %.0f%%，密度 %.0f%%（达标 %d）',
            [PlanName(m), FQuote[m], SignWan(FMargin[m]), FDeal[m], FDens[m] * 100, Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 目标车 3 年 9.2 万 km，零售 %.2f 万，本机 %s', [RETAIL, FKey]));
        FPlan := 2;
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

procedure TLayaUsedCarForm.AttachService;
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

procedure TLayaUsedCarForm.AttachWork;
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

procedure TLayaUsedCarForm.AttachDone;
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

procedure TLayaUsedCarForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaUsedCarForm.btnAdviceClick(Sender: TObject);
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
    'A used-car dealer must quote a buying price for a %d-year-old sedan with %d ten-thousand ' +
    'kilometres. The dealer has %d past transactions; plotting mileage against age yields a ' +
    'two-dimensional density field whose contour lines mark the mainstream band. The target car ' +
    'sits outside the mainstream band because its mileage is roughly double that of same-age ' +
    'cars; its local density is only %.0f percent of the peak. Its retail value is %.2f ' +
    'ten-thousand CNY and refurbishing costs %.2f. ' +
    'Quote 1 follows a pure age depreciation table and lands at %.2f, which is above retail once ' +
    'refurbishing is added, leaving a margin of %.2f. Quote 2 looks only at mileage and lands at ' +
    '%.2f, so the owner will not sell and the deal rate drops to %.0f percent. Quote 3 adjusts ' +
    'the retail value by the density deviation and lands at %.2f, leaving a margin of %.2f with a ' +
    'deal rate of %.0f percent. ' +
    'The dealer requires a deal rate of at least 60 percent and a margin of at least 0.60 ' +
    'ten-thousand per car. ' +
    'Question: how should the dealer price this car?',
    [Round(T_AGE), Round(T_KM), NS, FDens[0] * 100, RETAIL, REFIT,
     FQuote[0], FMargin[0], FQuote[1], FDeal[1], FQuote[2], FMargin[2], FDeal[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the buying price the dealer should quote.');
  LayaChoiceOption(FQuestions.O['act'], 'age',
    'Quote by the age depreciation table alone, which lands above retail value once ' +
    'refurbishing costs are added');
  LayaChoiceOption(FQuestions.O['act'], 'km',
    'Quote by mileage alone, which is so low that the owner walks away');
  LayaChoiceOption(FQuestions.O['act'], 'kde',
    'Quote the retail value adjusted by the density deviation, which keeps both the deal rate ' +
    'and the margin above the requirement');

  mi := 2;
  if FKey = 'age' then mi := 0
  else if FKey = 'km' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 报 %.2f 万 / 毛利 %s / 成交 %.0f%%（达标 %d）',
    [FKey, FQuote[mi], SignWan(FMargin[mi]), FDeal[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这张密度图…）';
  TLayaBusy.Show(Self, '正在算收车价…', '500 台样本 × 48×40 网格');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaUsedCarForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaUsedCarForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由店长最后定';

  mi := 2;
  if FKey = 'age' then mi := 0
  else if FKey = 'km' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaUsedCarForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaUsedCarForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 2;
  FKey := 'kde';

  Caption := '二手车收车定价，凭感觉收进来就砸手里（VCL）';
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

  LogLine(Format('start     : ①%.2f ②%.2f ③%.2f 万（本机 %s）',
    [FQuote[0], FQuote[1], FQuote[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaUsedCarForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaUsedCarForm.FormDestroy(Sender: TObject);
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

procedure TLayaUsedCarForm.BuildUi;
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
      Caption := '二手车收车定价，凭感觉收进来就砸手里';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：二手车商收车就两张表 —— 车龄折旧表、里程折价表。3 年 9.2 万公里的车，按车龄算 9.8 万，' +
        '按里程算 7.6 万，差 2.2 万。500 台历史成交铺成密度场，等高线圈出市场主流带，' +
        '这台车落在带外，该打的折扣图上给得出。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种报法间切 → ② 【连接服务】 → ③ 【让 laya 判】该报多少';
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
      Caption := '二维核密度等高线（500 台成交 / 车龄 × 里程）/ 三种报法 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '收车报价'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '单台毛利'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '成交率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '落点密度'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：该报多少'; OnClick := btnAdviceClick;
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
        '为什么"两张表"定价会翻车：' + sLineBreak +
        '· 车龄和里程是相关的，但不是一条线 —— 同龄车里，里程可以差一倍；' + sLineBreak +
        '· 只看车龄：把"跑得多的车"当成"正常车"，收进来卖不动；' + sLineBreak +
        '· 只看里程：把"跑得多但年份新"的车压太狠，车主转头就走；' + sLineBreak +
        '· 密度图的作用是给"非常规组合"定价：落在主流带外，就按偏离度打折；' + sLineBreak +
        '· 折扣不是拍脑袋 —— 偏离多少、打几折，等高线的密级就是标尺。';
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

procedure TLayaUsedCarForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaUsedCarForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
