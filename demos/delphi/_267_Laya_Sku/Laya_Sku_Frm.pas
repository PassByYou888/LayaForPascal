unit Laya_Sku_Frm;
// ============================================================================
//  _267_Laya_Sku - 300 个 SKU 压在 46 ㎡ 货架上，一堆在给房东打工
//
//  痛点：社区五金店，卖场 46 ㎡ 可陈列，硬塞了 300 个 SKU。老板的逻辑是
//  "品种越全客人越留得住"，实际是：走道堆着货、黄金位摆着三个月卖不动的
//  铰链、真正赚钱的冲击钻只有两个位。
//  "砍品种"这三个字谁都会说，但要砍哪些、砍完坪效会不会真的涨、周转
//  能不能起来 —— 这才是要算的。而且砍完不补位，坪效可能反而掉。
//
//  视觉：气泡散点 + 四象限。x = 月销量（对数），y = 毛利率，
//  气泡面积 = 占用的货架面积。一张图把 300 个 SKU 摊开，
//  一眼看出哪些是"占着大位却卖不动"的红气泡。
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

  NCat = 5;
  NSk  = 300;
  NNew = 20;
  NCut = 90;                 // ② 砍掉的个数

  CAP_AREA = 46.0;           // 可陈列面积（㎡）

  GX0 = 72; GX1 = 476;       // 图区左右
  GY0 = 94; GY1 = 366;       // 图区上下
  QLO = 1.0; QHI = 1000.0;   // x 轴对数范围（件/月）
  GLO = 0.0; GHI = 60.0;     // y 轴范围（%）

  // 判据
  PE_MIN   = 920.0;          // 毛利坪效 ≥ 920 元/㎡/月
  TURN_MIN = 1.05;           // 库存周转 ≥ 1.05 次/月

type
  TLayaSkuForm = class(TForm)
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

    FCat: array[0..NSk-1] of Integer;
    FQ, FG, FA, FP: array[0..NSk-1] of Double;   // 月销量/毛利率/面积/单价
    FKeep: array[0..2, 0..NSk-1] of Boolean;
    FCut: array[0..NSk-1] of Boolean;            // ② 判定要砍的
    FNewQ, FNewG, FNewA, FNewP: array[0..NNew-1] of Double;
    FQmid, FGmid: Double;
    FCatCnt: array[0..NCat-1] of Integer;

    FRev, FGross, FArea, FQty, FTurn, FPE, FOver, FInv: array[0..2] of Double;
    FNSk: array[0..2] of Integer;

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
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  NegCost(const m: Integer): Double;
    function  CatName(const c: Integer): string;
    function  ShelfDays(const c: Integer): Double;
    function  WanStr(const V: Double): string;
    function  XOf(const q: Double): Integer;
    function  YOf(const g: Double): Integer;
    function  QuadColor(const q, g: Double): TColor;
    function  QuadOf(const q, g: Double): Integer;
    procedure Render;
    procedure DrawScatter(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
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
  LayaSkuForm: TLayaSkuForm;

implementation

{$R *.dfm}

const
  CATN:  array[0..NCat-1] of Integer = (40, 80, 90, 50, 40);
  QMAX:  array[0..NCat-1] of Double = (22, 30, 620, 40, 26);
  GBASE: array[0..NCat-1] of Double = (26, 38, 13, 31, 34);
  PX:    array[0..NCat-1] of Double = (68, 22, 0.18, 15, 36);
  AB:    array[0..NCat-1] of Double = (0.31, 0.18, 0.085, 0.20, 0.24);
  SDAY:  array[0..NCat-1] of Double = (45, 40, 20, 35, 45);
  CNAME: array[0..NCat-1] of string = ('电动工具', '手动工具', '紧固耗材', '电工材料', '家装五金');

procedure TLayaSkuForm.SetupData;
var
  c, i, k, t: Integer;
  u, w, best: Double;
  srt: TList<Double>;
begin
  for c := 0 to NCat - 1 do FCatCnt[c] := CATN[c];

  k := 0;
  for c := 0 to NCat - 1 do
    for i := 0 to CATN[c] - 1 do
      begin
        u := i / (CATN[c] - 1);
        FCat[k] := c;
        FQ[k] := QMAX[c] * (1.0 - 0.90 * u * u);
        FG[k] := GBASE[c] + 8 * Sin(i * 1.31 + c * 2.1) - 4 * Cos(i * 0.57 + c);
        if FG[k] < 4 then FG[k] := 4;
        if FG[k] > 62 then FG[k] := 62;
        FA[k] := AB[c] * (0.5 + 0.75 * Abs(Sin(i * 0.83 + c * 1.7)));
        FP[k] := PX[c];
        Inc(k);
      end;

  // 中位线（销量 / 毛利率）
  srt := TList<Double>.Create;
  try
    for i := 0 to NSk - 1 do srt.Add(FQ[i]);
    srt.Sort;
    FQmid := (srt[NSk div 2 - 1] + srt[NSk div 2]) / 2;
    srt.Clear;
    for i := 0 to NSk - 1 do srt.Add(FG[i]);
    srt.Sort;
    FGmid := (srt[NSk div 2 - 1] + srt[NSk div 2]) / 2;
  finally
    srt.Free;
  end;

  // 按"每平方米毛利"排，最低的 NCut 个进砍单
  for i := 0 to NSk - 1 do FCut[i] := False;
  for t := 0 to NCut - 1 do
    begin
      k := -1; best := 1e18;
      for i := 0 to NSk - 1 do
        if not FCut[i] then
          begin
            w := FQ[i] * FP[i] * FG[i] / 100 / Max(FA[i], 0.001);
            if w < best then
              begin
                best := w;
                k := i;
              end;
          end;
      if k >= 0 then FCut[k] := True;
    end;

  // 20 个高毛利新品（③ 换上的位）
  for i := 0 to NNew - 1 do
    begin
      FNewQ[i] := 10 + 4 * Abs(Sin(i * 1.1));
      FNewG[i] := 41 + 5 * Abs(Cos(i * 0.9));
      FNewA[i] := 0.10 + 0.04 * Abs(Sin(i * 0.7));
      FNewP[i] := 38 + 8 * Abs(Cos(i * 1.3));
    end;
end;

function TLayaSkuForm.CatName(const c: Integer): string;
begin
  if (c >= 0) and (c < NCat) then Result := CNAME[c] else Result := '其他';
end;

function TLayaSkuForm.ShelfDays(const c: Integer): Double;
begin
  if (c >= 0) and (c < NCat) then Result := SDAY[c] else Result := 30;
end;

function TLayaSkuForm.WanStr(const V: Double): string;
begin
  if Abs(V) >= 10000 then Result := Format('%.1f 万', [V / 10000])
  else Result := Format('%.0f 元', [V]);
end;

function TLayaSkuForm.XOf(const q: Double): Integer;
var
  lq: Double;
begin
  lq := Log10(Max(q, QLO));
  Result := GX0 + Round((lq - Log10(QLO)) / (Log10(QHI) - Log10(QLO)) * (GX1 - GX0));
  if Result < GX0 then Result := GX0;
  if Result > GX1 then Result := GX1;
end;

function TLayaSkuForm.YOf(const g: Double): Integer;
var
  v: Double;
begin
  v := (g - GLO) / (GHI - GLO);
  if v < 0 then v := 0;
  if v > 1 then v := 1;
  Result := GY1 - Round(v * (GY1 - GY0));
end;

function TLayaSkuForm.QuadOf(const q, g: Double): Integer;
begin
  if (q >= FQmid) and (g >= FGmid) then Result := 0        // 右上 主力
  else if (q < FQmid) and (g >= FGmid) then Result := 1    // 左上 长尾高毛
  else if (q >= FQmid) and (g < FGmid) then Result := 2    // 右下 引流薄利
  else Result := 3;                                        // 左下 双低
end;

function TLayaSkuForm.QuadColor(const q, g: Double): TColor;
begin
  case QuadOf(q, g) of
    0: Result := RGB(92, 158, 116);
    1: Result := RGB(96, 138, 186);
    2: Result := RGB(226, 158, 84);
  else
    Result := RGB(198, 110, 100);
  end;
end;

procedure TLayaSkuForm.ComputeOne(const m: Integer);
var
  i: Integer;
  qty, rev, gross, area, inv: Double;
  n: Integer;
begin
  qty := 0; rev := 0; gross := 0; area := 0; inv := 0; n := 0;
  for i := 0 to NSk - 1 do
    begin
      FKeep[m, i] := (m = 0) or (not FCut[i]);
      if FKeep[m, i] then
        begin
          qty := qty + FQ[i];
          rev := rev + FQ[i] * FP[i];
          gross := gross + FQ[i] * FP[i] * FG[i] / 100;
          area := area + FA[i];
          inv := inv + FQ[i] * ShelfDays(FCat[i]) / 30;
          Inc(n);
        end;
    end;

  if m = 2 then
    begin
      for i := 0 to NNew - 1 do
        begin
          qty := qty + FNewQ[i];
          rev := rev + FNewQ[i] * FNewP[i];
          gross := gross + FNewQ[i] * FNewP[i] * FNewG[i] / 100;
          area := area + FNewA[i];
          inv := inv + FNewQ[i];
          Inc(n);
        end;
      // 主力（右上）提价 3%：提的部分全进毛利
      for i := 0 to NSk - 1 do
        if FKeep[m, i] and (FQ[i] >= FQmid) and (FG[i] >= FGmid) then
          gross := gross + FQ[i] * FP[i] * 0.03;
    end;

  FQty[m] := qty;
  FRev[m] := rev;
  FGross[m] := gross;
  FArea[m] := area;
  FInv[m] := inv;
  FNSk[m] := n;
  FPE[m] := gross / CAP_AREA;
  if inv > 0.01 then FTurn[m] := qty / inv else FTurn[m] := 0;
  FOver[m] := area - CAP_AREA;
end;

procedure TLayaSkuForm.ComputeAll;
var
  m: Integer;
begin
  for m := 0 to 2 do ComputeOne(m);
  PickLocal;
end;

function TLayaSkuForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FPE[m] >= PE_MIN - 0.01) and (FTurn[m] >= TURN_MIN - 0.001) and (FOver[m] <= 0.01);
end;

function TLayaSkuForm.NegCost(const m: Integer): Double;
begin
  case m of
    1: Result := 0;          // 砍品不花钱，只是下架
    2: Result := 35000;      // 20 个新品首批铺货 + 陈列改造
  else
    Result := 0;
  end;
end;

procedure TLayaSkuForm.PickLocal;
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
        if FPE[m] > FPE[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaSkuForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 砍掉最不产钱的 90 个';
    2: Result := '③ 砍尾 + 换 20 个高毛新品';
  else
    Result := '① 300 个全在架';
  end;
end;

function TLayaSkuForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'cut90';
    2: Result := 'swap20';
  else
    Result := 'asis';
  end;
end;

procedure TLayaSkuForm.Render;
var
  cv: TCanvas;
  sk: Integer;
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

  sk := FNSk[FPlan];
  cv.TextOut(10, 4, Format('%s  ·  %d 个 SKU  ·  毛利 %s/月  ·  坪效 %.0f 元/㎡  ·  周转 %.2f 次/月',
    [PlanName(FPlan), sk, WanStr(FGross[FPlan]), FPE[FPlan], FTurn[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '气泡图：横轴月销量（对数），纵轴毛利率，气泡面积就是占的货架。越靠左下、气泡越大，越是白占位。');

  DrawScatter(cv);
  DrawLegend(cv);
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

procedure TLayaSkuForm.DrawScatter(const cv: TCanvas);
var
  i, px, py, r, qx, qy: Integer;
  over: Double;
  i1, i2: Integer;
begin
  // 象限底色
  cv.Pen.Style := psClear;
  qx := XOf(FQmid);
  qy := YOf(FGmid);

  cv.Brush.Color := RGB(246, 251, 247);        // 右上
  cv.FillRect(Rect(qx, GY0, GX1, qy));
  cv.Brush.Color := RGB(244, 248, 253);        // 左上
  cv.FillRect(Rect(GX0, GY0, qx, qy));
  cv.Brush.Color := RGB(253, 250, 244);        // 右下
  cv.FillRect(Rect(qx, qy, GX1, GY1));
  cv.Brush.Color := RGB(252, 246, 245);        // 左下
  cv.FillRect(Rect(GX0, qy, qx, GY1));
  cv.Pen.Style := psSolid;

  // 网格
  cv.Pen.Color := RGB(232, 235, 240);
  for i := 1 to 3 do
    begin
      px := GX0 + Round((GX1 - GX0) * i / 4);
      cv.MoveTo(px, GY0);
      cv.LineTo(px, GY1);
      py := GY0 + Round((GY1 - GY0) * i / 4);
      cv.MoveTo(GX0, py);
      cv.LineTo(GX1, py);
    end;

  // 中位分割线
  cv.Pen.Color := RGB(150, 156, 166);
  cv.Pen.Style := psDash;
  cv.MoveTo(qx, GY0); cv.LineTo(qx, GY1);
  cv.MoveTo(GX0, qy); cv.LineTo(GX1, qy);
  cv.Pen.Style := psSolid;

  // 被砍的（②③）：白心浅灰边
  if FPlan > 0 then
    begin
      cv.Brush.Color := clWhite;
      cv.Pen.Color := RGB(222, 226, 232);
      for i := 0 to NSk - 1 do
        if FCut[i] then
          begin
            px := XOf(FQ[i]);
            py := YOf(FG[i]);
            over := Sqrt(FA[i] / 0.40);
            r := Round(1.6 + 3.4 * over);
            cv.Ellipse(px - r, py - r, px + r + 1, py + r + 1);
          end;
    end;

  // 在架 SKU：先画小的再画大的（大的压上面）
  for i1 := 0 to 5 do
    for i := 0 to NSk - 1 do
      if FKeep[FPlan, i] then
        begin
          over := Sqrt(FA[i] / 0.40);
          i2 := Round(over * 2.5);            // 0..5 档
          if i2 = i1 then
            begin
              px := XOf(FQ[i]);
              py := YOf(FG[i]);
              r := Round(2.0 + 6.0 * over);
              cv.Brush.Style := bsSolid;
              cv.Brush.Color := QuadColor(FQ[i], FG[i]);
              cv.Pen.Color := clWhite;
              cv.Ellipse(px - r, py - r, px + r + 1, py + r + 1);
            end;
        end;

  // ③ 的新品：绿色小方块簇（右上方向）
  if FPlan = 2 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(52, 140, 92);
      cv.Pen.Color := clWhite;
      for i := 0 to NNew - 1 do
        begin
          px := XOf(FNewQ[i]) + ((i mod 5) - 2) * 4;
          py := YOf(FNewG[i]) + ((i div 5) - 2) * 4;
          cv.Rectangle(px - 3, py - 3, px + 4, py + 4);
        end;
    end;

  // 外框
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(196, 200, 208);
  cv.Rectangle(GX0, GY0, GX1, GY1);

  // 轴刻度
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(GX0 - 4, GY1 + 4, '1');
  cv.TextOut(GX0 + Round((GX1 - GX0) / 3) - 6, GY1 + 4, '10');
  cv.TextOut(GX0 + Round((GX1 - GX0) * 2 / 3) - 8, GY1 + 4, '100');
  cv.TextOut(GX1 - 12, GY1 + 4, '1000');
  cv.TextOut(GX0, GY1 + 16, '月销量（件，对数轴）');

  cv.TextOut(GX0 - 36, GY0 - 2, '60%');
  cv.TextOut(GX0 - 30, YOf(40) - 6, '40%');
  cv.TextOut(GX0 - 30, YOf(20) - 6, '20%');
  cv.TextOut(GX0 - 36, qy - 6, Format('%.0f%%', [FGmid]));
  cv.TextOut(GX0 - 22, GY1 - 8, '0');
  cv.Font.Style := [fsBold];
  cv.TextOut(GX0 - 4, GY0 - 18, '毛利率 %');
  cv.Font.Style := [];

  // 象限标注
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(120, 160, 132);
  cv.TextOut(qx + 6, GY0 + 4, '主力');
  cv.Font.Color := RGB(120, 148, 188);
  cv.TextOut(GX0 + 6, GY0 + 4, '长尾高毛');
  cv.Font.Color := RGB(196, 148, 96);
  cv.TextOut(qx + 6, GY1 - 14, '引流薄利');
  cv.Font.Color := RGB(186, 108, 98);
  cv.TextOut(GX0 + 6, GY1 - 26, '双低·该砍');
  cv.Font.Style := [];
end;

procedure TLayaSkuForm.DrawLegend(const cv: TCanvas);
var
  i, x, y, cnt, k: Integer;
  names: array[0..3] of string;
  cols: array[0..3] of TColor;
begin
  x := 490; y := 100;
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(x, y - 16, '四象限（按中位切）');

  names[0] := '高销高毛 · 主力';
  names[1] := '低销高毛 · 长尾';
  names[2] := '高销低毛 · 引流';
  names[3] := '低销低毛 · 该砍';
  cols[0] := RGB(92, 158, 116);
  cols[1] := RGB(96, 138, 186);
  cols[2] := RGB(226, 158, 84);
  cols[3] := RGB(198, 110, 100);

  for k := 0 to 3 do
    begin
      cnt := 0;
      for i := 0 to NSk - 1 do
        if FKeep[FPlan, i] and (QuadOf(FQ[i], FG[i]) = k) then Inc(cnt);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := cols[k];
      cv.Pen.Color := clWhite;
      cv.Ellipse(x, y + k * 22, x + 11, y + k * 22 + 11);
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(x + 17, y + k * 22, Format('%s  %d 个', [names[k], cnt]));
    end;

  cv.Font.Size := 7;
  cv.Font.Color := RGB(130, 134, 140);
  cv.TextOut(x, y + 4 * 22 + 8, '气泡面积 = 占用货架');
  cv.TextOut(x, y + 4 * 22 + 22, Format('陈列面 %.0f ㎡', [CAP_AREA]));
  if FOver[FPlan] > 0.01 then
    begin
      cv.Font.Color := RGB(198, 96, 86);
      cv.Font.Style := [fsBold];
      cv.TextOut(x, y + 4 * 22 + 36, Format('溢出 %.1f ㎡→ 堆走道', [FOver[FPlan]]));
    end
  else
    begin
      cv.Font.Color := RGB(96, 150, 116);
      cv.TextOut(x, y + 4 * 22 + 36, '无溢出');
    end;

  // 品类小计
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(x, y + 4 * 22 + 58, '品类（个）：');
  for k := 0 to NCat - 1 do
    cv.TextOut(x, y + 4 * 22 + 72 + k * 13, Format('%s %d', [CatName(k), FCatCnt[k]]));
end;

procedure TLayaSkuForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(20, 396, Format('三种打法：毛利坪效（条越长越好，红线 %.0f 元/㎡/月）', [PE_MIN]));

  for m := 0 to 2 do
    begin
      y0 := 412 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(20, y0 + 2, PlanName(m));

      w := Round(FPE[m] / 1200 * 200);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(196, y0, 196 + w, y0 + 17));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(196 + w + 5, y0 + 1, Format('%.0f 元/㎡ · 周转 %.2f · 溢出 %.1f ㎡ · %d 个',
        [FPE[m], FTurn[m], FOver[m], FNSk[m]]));
    end;

  // 判据红线
  cv.Pen.Color := RGB(214, 108, 96);
  y0 := 196 + Round(PE_MIN / 1200 * 200);
  cv.MoveTo(y0, 408);
  cv.LineTo(y0, 484);
end;

procedure TLayaSkuForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00686868;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(20, 492, Format('结论：%d 个 SKU 挤在 %.0f ㎡ 里，需求 %.1f ㎡ —— 走道上堆的全是"以防万一"的货。',
      [FNSk[0], CAP_AREA, FArea[0]]))
  else if FPlan = 1 then
    cv.TextOut(20, 492, Format('结论：砍掉 90 个最不产钱的，溢出没了（%.1f ㎡→%.1f ㎡），可坪效反而从 %.0f 掉到 %.0f —— 空位白空着。',
      [FArea[0], FArea[1], FPE[0], FPE[1]]))
  else
    cv.TextOut(20, 492, Format('结论：腾出的位换上 20 个毛利 %.0f%% 的新品，主力提价 3%%，坪效 %.0f、周转 %.2f，两条都过。',
      [FNewG[0], FPE[2], FTurn[2]]));

  cv.TextOut(20, 510, Format('判据：毛利坪效 ≥ %.0f 元/㎡/月 且 库存周转 ≥ %.2f 次/月 且 不溢出。三档里只有 ③ 三条都过。',
    [PE_MIN, TURN_MIN]));
  cv.TextOut(20, 528, Format('月毛利 %s → %s → %s；在架 %d → %d → %d 个。',
    [WanStr(FGross[0]), WanStr(FGross[1]), WanStr(FGross[2]), FNSk[0], FNSk[1], FNSk[2]]));
end;

procedure TLayaSkuForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f', [FPE[m]]);
  lblV2.Caption := WanStr(FGross[m]);
  lblV3.Caption := Format('%.2f 次', [FTurn[m]]);
  if FOver[m] > 0.01 then
    lblV4.Caption := Format('%d 个/溢 %.1f ㎡', [FNSk[m], FOver[m]])
  else
    lblV4.Caption := Format('%d 个', [FNSk[m]]);

  if OkPlan(m) then lblV1.Font.Color := RGB(28, 118, 74)
  else lblV1.Font.Color := RGB(178, 62, 52);
end;

procedure TLayaSkuForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        sl.Add(Format('pe_%s|%.1f', [KeyOf(m), FPE[m]]));
        sl.Add(Format('turn_%s|%.3f', [KeyOf(m), FTurn[m]]));
        sl.Add(Format('gross_%s|%.1f', [KeyOf(m), FGross[m]]));
        sl.Add(Format('rev_%s|%.1f', [KeyOf(m), FRev[m]]));
        sl.Add(Format('area_%s|%.3f', [KeyOf(m), FArea[m]]));
        sl.Add(Format('over_%s|%.3f', [KeyOf(m), FOver[m]]));
        sl.Add(Format('nsk_%s|%d', [KeyOf(m), FNSk[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('qmid|%.3f', [FQmid]));
    sl.Add(Format('gmid|%.3f', [FGmid]));
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    for i := 0 to NSk - 1 do
      sl.Add(Format('sku_%d|%s|%.2f|%.1f|%.3f|%.2f|%d',
        [i + 1, CatName(FCat[i]), FQ[i], FG[i], FA[i], FP[i], Ord(FCut[i])]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaSkuForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaSkuForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaSkuForm.AttachService;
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

procedure TLayaSkuForm.AttachWork;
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

procedure TLayaSkuForm.AttachDone;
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

procedure TLayaSkuForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaSkuForm.btnAdviceClick(Sender: TObject);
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
    'A neighbourhood hardware store has only 46 square metres of display area but stocks 300 ' +
    'stock-keeping units across five categories: 40 power tools, 80 hand tools, 90 fasteners ' +
    'and consumables, 50 electrical materials and 40 household fittings. ' +
    'In the current layout the 300 items need %.1f square metres of shelving, so goods are ' +
    'stacked in the aisles. Monthly sales are %.0f CNY and gross profit is %.0f CNY. ' +
    'Gross profit per square metre of display is %.0f CNY per month, and stock turns %.2f ' +
    'times a month. ' +
    'Option asis keeps all 300 items, accepts the overflow and the current %.0f CNY per square ' +
    'metre. ' +
    'Option cut90 removes the 90 items that earn the least gross profit per square metre of ' +
    'shelf: the overflow disappears, stock turns %.2f times a month, but gross profit per ' +
    'square metre falls to %.0f CNY because the freed shelf space stays empty. ' +
    'Option swap20 removes the same 90 items and puts 20 new high-margin products on the freed ' +
    'space, costing 35000 CNY for first stock and shelf refit; it also raises prices 3 percent ' +
    'on the best-selling high-margin core, reaching %.0f CNY per square metre and %.2f turns ' +
    'a month with no overflow. ' +
    'The owner requires at least %.0f CNY per square metre per month, at least %.2f stock ' +
    'turns a month, and no overflow into the aisles. ' +
    'Question: which inventory plan should the owner adopt?',
    [FArea[0], FRev[0], FGross[0], FPE[0], FTurn[0], FPE[0],
     FTurn[1], FPE[1], FPE[2], FTurn[2], PE_MIN, TURN_MIN]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the inventory plan the store owner should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'asis',
    'Keep all 300 items, accept the aisle overflow and the current gross profit per square metre');
  LayaChoiceOption(FQuestions.O['act'], 'cut90',
    'Cut the 90 least profitable items, which clears the overflow but leaves shelf space empty ' +
    'and lowers gross profit per square metre');
  LayaChoiceOption(FQuestions.O['act'], 'swap20',
    'Cut the same 90 items and put 20 high-margin products on the freed space while raising ' +
    'core prices 3 percent, the only plan meeting all three requirements');

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'cut90' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 坪效 %.0f 元/㎡ / 周转 %.2f / 溢出 %.1f ㎡（达标 %d）',
    [FKey, FPE[mi], FTurn[mi], FOver[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种打法…）';
  TLayaBusy.Show(Self, '正在算坪效…', '300 个 SKU × 三种打法');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaSkuForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaSkuForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由店主最后定';

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'cut90' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaSkuForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 坪效 %.0f 元/㎡ / 周转 %.2f / %d 个',
    [PlanName(FPlan), FPE[FPlan], FTurn[FPlan], FNSk[FPlan]]));
end;

procedure TLayaSkuForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 300 个 SKU / 5 个品类 / 陈列面 46 ㎡');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → %d 个，毛利 %s，坪效 %.0f 元/㎡，周转 %.2f，面积 %.1f ㎡（溢出 %.1f），达标 %d',
            [PlanName(m), FNSk[m], WanStr(FGross[m]), FPE[m], FTurn[m], FArea[m], FOver[m], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 中位线 销量 %.1f 件 / 毛利率 %.1f%%', [FQmid, FGmid]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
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

procedure TLayaSkuForm.FormCreate(Sender: TObject);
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
  FKey := 'swap20';

  Caption := '300 个 SKU 压在 46 ㎡ 货架上（VCL）';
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

  LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 元/㎡（本机 %s）',
    [FPE[0], FPE[1], FPE[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSkuForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaSkuForm.FormDestroy(Sender: TObject);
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

procedure TLayaSkuForm.BuildUi;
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
      Caption := '300 个 SKU 压在 46 ㎡ 货架上，一堆在给房东打工';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：社区五金店只有 46 ㎡ 陈列面，却塞了 300 个 SKU。老板的逻辑是"品种越全客人越留得住"，' +
        '实际结果是走道上堆着货、黄金位摆着三个月卖不动的铰链，真正赚钱的冲击钻只有两个位。' +
        '这张气泡图把 300 个 SKU 一次摊开：横轴月销量、纵轴毛利率、气泡大小就是占的货架面积 —— ' +
        '越靠左下、气泡越大，越是白占位。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种打法间切 → ② 【连接服务】 → ③ 【让 laya 判】该砍哪些、砍完坪效会不会涨';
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
      Caption := '气泡散点 + 四象限（x 销量对数 / y 毛利率 / 面积 = 货架）/ 三种打法 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '毛利坪效（元/㎡/月）'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '月毛利'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '库存周转'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 74; Caption := '在架 SKU'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：该砍哪些'; OnClick := btnAdviceClick;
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
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '怎么读这张图：' + sLineBreak +
        '· 右下橙色（卖得多、毛利薄）是引流品，不能全砍，砍了客流就掉；' + sLineBreak +
        '· 左上蓝色（卖得少、毛利厚）是利润品，砍之前先看是不是摆错了位置；' + sLineBreak +
        '· 左下红色（又慢又不赚）且气泡大，是真正的白占位；' + sLineBreak +
        '· 砍掉只是第一步 —— 空出来的位不补新品，坪效不会自己涨。';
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

procedure TLayaSkuForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaSkuForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
