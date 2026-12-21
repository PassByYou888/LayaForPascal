unit _272_Laya_UsedCar_LCL_Frm;
// ============================================================================
//  _272_Laya_UsedCar - pricing a trade-in on gut feel and eating the loss
//
//  A used-car dealer prices with two tables: one for age depreciation, one for
//  mileage. In front of an actual car the two numbers collide: a three-year-old
//  car with 92000 km is worth 98000 by age and 76000 by mileage, a gap of 22000.
//  Quote high and the car sits on the lot; quote low and the owner walks away.
//
//  Visual: a two-dimensional kernel density with contour lines. Age on x,
//  mileage on y, 500 historical deals spread into a density field whose contours
//  mark the mainstream band. Whether the target car sits inside the band is
//  obvious at a glance - outside is not unsellable, it just needs a discount,
//  and the map says how much.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; the LCG uses a
//  Cardinal multiply that wraps at 32 bits, which FPC does identically with range
//  checks off (the default), so the 500 samples stay bit-identical.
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

  NS = 500;                     // 500 historical deals
  GW = 48; GH = 40;             // density grid

  GX0 = 80; GX1 = 470;
  GY0 = 88; GY1 = 404;

  AGE_MIN = 0.5; AGE_MAX = 10.5;
  KM_MIN = 0.0;  KM_MAX = 18.0;

  H_AGE = 0.95;                 // kernel width in years
  H_KM  = 1.70;                 // kernel width in ten-thousand km

  BASE_PRICE = 16.0;            // new car list price, ten-thousand CNY
  DEP_YEAR = 0.86;              // residual rate per year
  KM_PEN = 0.012;               // discount per ten-thousand km above the norm
  REFIT = 0.25;                 // refurbishing cost
  RETAIL = 9.90;                // target car retail value

  T_AGE = 3.0;                  // target car: 3 years
  T_KM  = 9.2;                  // target car: 92000 km

  MARGIN_MAX = 2.6;             // full scale of the margin bar

type
  TLayaUsedCarForm = class(TForm)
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

    FAge, FKM, FPrice: array[0..NS-1] of Double;
    FDen: array[0..GW-1, 0..GH-1] of Double;
    FMaxDen: Double;

    FQuote: array[0..2] of Double;      // three quotes
    FMargin: array[0..2] of Double;     // margin per plan
    FDeal: array[0..2] of Double;       // deal rate, percent
    FDens: array[0..2] of Double;       // local density relative to the peak

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FSeed: Cardinal;
    FStage: string;

    procedure LayoutAll;
    function  Rnd: Double;
    function  Gauss: Double;
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    procedure SortSel;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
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
  LayaUsedCarForm: TLayaUsedCarForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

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
  // two-dimensional kernel density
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

  // theoretical retail value of the target car and the three quotes
  comp := 1 - KM_PEN * Max(0.0, T_KM - 1.3 * T_AGE);

  // 1. age table: 16 * 0.85^3
  FQuote[0] := BASE_PRICE * Power(0.85, T_AGE);
  // 2. mileage only: 16 - 0.9 per ten-thousand km
  FQuote[1] := BASE_PRICE - 0.9 * T_KM;
  // 3. density adjusted: retail * (1 - 6 percent deviation)
  FQuote[2] := RETAIL * 0.855;

  FMargin[0] := RETAIL - FQuote[0] - REFIT;
  FMargin[1] := RETAIL - FQuote[1] - REFIT;
  FMargin[2] := RETAIL - FQuote[2] - REFIT;

  FDeal[0] := 90;   // high quote, the owner is happy to sell
  FDeal[1] := 15;   // low quote, the owner refuses
  FDeal[2] := 65;   // in between

  // local density at the target car, relative to the peak
  gi := Round((T_AGE - AGE_MIN) / (AGE_MAX - AGE_MIN) * (GW - 1));
  gj := Round((T_KM - KM_MIN) / (KM_MAX - KM_MIN) * (GH - 1));
  if gi < 0 then gi := 0;
  if gi > GW-1 then gi := GW-1;
  if gj < 0 then gj := 0;
  if gj > GH-1 then gj := GH-1;
  FDens[0] := FDen[gi, gj] / FMaxDen;
  FDens[1] := FDens[0];
  FDens[2] := FDens[0];
end;

procedure TLayaUsedCarForm.PickLocal;
begin
  FKey := 'kde';
end;

procedure TLayaUsedCarForm.SortSel;
begin
  // the three quotes are already in plan order, nothing to sort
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

function TLayaUsedCarForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'km';
    2: Result := 'kde';
  else
    Result := 'age';
  end;
end;

function TLayaUsedCarForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'km' then Result := 1
  else if k = 'kde' then Result := 2
  else Result := 0;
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
  if p < 4.0 then Result := MakeRGB(150, 160, 175)
  else if p < 7.0 then Result := MakeRGB(120, 152, 186)
  else if p < 10.0 then Result := MakeRGB(76, 116, 164)
  else if p < 13.0 then Result := MakeRGB(52, 88, 138)
  else Result := MakeRGB(34, 62, 106);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaUsedCarForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(10, 4, Format('%s  ·  报价 %s  ·  毛利 %s  ·  成交率 %.0f%%  ·  落在 %.0f%% 密度带',
    [PlanName(FPlan), WanStr(FQuote[FPlan]), WanStr(FMargin[FPlan]), FDeal[FPlan],
     FDens[FPlan] * 100]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 25, '二维核密度等高线：500 台历史成交（横轴车龄、纵轴里程），等高线圈出市场主流带。目标车落在带外 = 要打折。');

  FStage := 'field';
  DrawField(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaUsedCarForm.DrawField(const cv: TCanvas);
var
  i: Integer;
  x, y: Integer;
begin
  // background
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 252, 253);
  cv.FillRect(Rect(GX0, GY0, GX1, GY1));
  cv.Brush.Style := bsClear;

  // grid
  cv.Pen.Color := MakeRGB(234, 237, 242);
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

  // scatter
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

  // five contour levels
  FStage := 'contour1';
  DrawContour(cv, FMaxDen * 0.06, MakeRGB(206, 214, 226));
  FStage := 'contour2';
  DrawContour(cv, FMaxDen * 0.16, MakeRGB(180, 194, 214));
  FStage := 'contour3';
  DrawContour(cv, FMaxDen * 0.32, MakeRGB(150, 172, 200));
  FStage := 'contour4';
  DrawContour(cv, FMaxDen * 0.52, MakeRGB(116, 148, 186));
  FStage := 'contour5';
  DrawContour(cv, FMaxDen * 0.74, MakeRGB(74, 112, 158));
  FStage := 'field2';

  // frame and axes
  cv.Pen.Color := MakeRGB(196, 201, 210);
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
  cv.Rectangle(GX0, GY0, GX1, GY1);

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(120, 124, 132);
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
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(GX0, GY1 + 24, '车龄（年）');
  cv.Font.Style := [];
  cv.TextOut(14, GY0 - 16, '里程（万 km）');

  // legend for the dot colour
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(130, 134, 142);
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

        e0x := (xa + xb) div 2; e0y := ya;              // bottom edge
        e1x := xb;             e1y := (ya + yb) div 2;  // right edge
        e2x := (xa + xb) div 2; e2y := yb;              // top edge
        e3x := xa;             e3y := (ya + yb) div 2;  // left edge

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

  cv.Pen.Color := MakeRGB(206, 66, 56);
  cv.Pen.Width := 2;
  cv.MoveTo(x - 12, y); cv.LineTo(x + 12, y);
  cv.MoveTo(x, y - 12); cv.LineTo(x, y + 12);
  cv.Brush.Style := bsClear;
  cv.Ellipse(x - 18, y - 18, x + 18, y + 18);

  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(206, 66, 56);
  cv.MoveTo(x + 18, y - 14);
  cv.LineTo(x + 62, y - 34);
  cv.LineTo(x + 150, y - 34);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(x + 60, y - 52, x + 165, y - 18));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(190, 58, 50);
  cv.TextOut(x + 64, y - 50, '目标车 3 年 / 9.2 万 km');
  cv.Font.Style := [];
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(x + 64, y - 34, Format('落点密度只有峰值的 %.0f%%', [FDens[0] * 100]));

  // density legend
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(GX1 - 122, GY1 - 110, '等密度线：外疏内密');
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(206, 214, 226); cv.MoveTo(GX1 - 118, GY1 - 78); cv.LineTo(GX1 - 88, GY1 - 78);
  cv.Pen.Color := MakeRGB(180, 194, 214); cv.MoveTo(GX1 - 118, GY1 - 66); cv.LineTo(GX1 - 88, GY1 - 66);
  cv.Pen.Color := MakeRGB(150, 172, 200); cv.MoveTo(GX1 - 118, GY1 - 54); cv.LineTo(GX1 - 88, GY1 - 54);
  cv.Pen.Color := MakeRGB(116, 148, 186); cv.MoveTo(GX1 - 118, GY1 - 42); cv.LineTo(GX1 - 88, GY1 - 42);
  cv.Pen.Color := MakeRGB(74, 112, 158);  cv.MoveTo(GX1 - 118, GY1 - 30); cv.LineTo(GX1 - 88, GY1 - 30);
  cv.TextOut(GX1 - 84, GY1 - 84, '主流带外');
  cv.TextOut(GX1 - 84, GY1 - 36, '主流带核心');
end;

procedure TLayaUsedCarForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 442, '三种报法：收车毛利（条越长越好，红线 0.60 万）');

  x0 := 196;
  for m := 0 to 2 do
    begin
      y0 := 458 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m) + ' → 报 ' + WanStr(FQuote[m]));

      w := Round(Abs(FMargin[m]) / MARGIN_MAX * 150);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      if FMargin[m] >= 0 then
        cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17))
      else
        cv.FillRect(Rect(x0 - w, y0, x0, y0 + 17));

      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(356, y0 + 1, SignWan(FMargin[m]) + Format(' · 成交率 %.0f%%', [FDeal[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := x0 + Round(0.6 / MARGIN_MAX * 150);
  cv.MoveTo(y0, 452);
  cv.LineTo(y0, 520);
end;

procedure TLayaUsedCarForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 528, '结论：这台车 3 年 9.2 万公里，里程比同龄车多一倍 —— 落在主流带外，但不是"烂车"，是"要用折扣补里程"。');
  cv.TextOut(14, 544, '判据：成交率 ≥60% 且 单台毛利 ≥0.60 万 —— 只有 ③ 两条都过。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaUsedCarForm.UpdateKpi;
begin
  lblV1.Caption := WanStr(FQuote[FPlan]);
  lblV2.Caption := SignWan(FMargin[FPlan]);
  lblV3.Caption := Format('%.0f%%', [FDeal[FPlan]]);
  lblV4.Caption := Format('%.0f%%', [FDens[FPlan] * 100]);

  lblRule.Caption :=
    '为什么"两张表"定价会翻车：' + LineEnding +
    '· 车龄和里程是相关的，但不是一条线 —— 同龄车里，里程可以差一倍；' + LineEnding +
    '· 只看车龄：把"跑得多的车"当成"正常车"，收进来卖不动；' + LineEnding +
    '· 只看里程：把"跑得多但年份新"的车压太狠，车主转头就走；' + LineEnding +
    '· 密度图的作用是给"非常规组合"定价：落在主流带外，就按偏离度打折；' + LineEnding +
    '· 折扣不是拍脑袋 —— 偏离多少、打几折，等高线的密级就是标尺。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaUsedCarForm.SaveScreenshot;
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

procedure TLayaUsedCarForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaUsedCarForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 报 %.2f 万 / 毛利 %s / 成交 %.0f%%（达标 %d）',
    [FKey, FQuote[mi], SignWan(FMargin[mi]), FDeal[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这张密度图…）';
  TLayaBusy.Show(Self, '正在算收车价…', '500 台样本 × 48×40 网格');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由店长最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaUsedCarForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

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

procedure TLayaUsedCarForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 2;
  FKey := 'kde';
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
    PickLocal;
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

    LogLine(Format('start     : ①%.2f ②%.2f ③%.2f 万（本机 %s）',
      [FQuote[0], FQuote[1], FQuote[2], FKey]));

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

procedure TLayaUsedCarForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('---- shut-down ----');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaUsedCarForm.FormDestroy(Sender: TObject);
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

procedure TLayaUsedCarForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaUsedCarForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
