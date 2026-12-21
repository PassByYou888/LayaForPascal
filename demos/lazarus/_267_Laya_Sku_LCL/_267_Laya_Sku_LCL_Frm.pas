unit _267_Laya_Sku_LCL_Frm;
// ============================================================================
//  _267_Laya_Sku - 300 SKUs crammed into 46 square metres of shelf
//
//  A neighbourhood hardware store has 46 square metres of display area and 300
//  SKUs. The owner believes "the wider the range, the more customers stay", but
//  the result is goods stacked in the aisles, hinges that have not sold in three
//  months sitting in the golden position, and the hammer drill that actually
//  earns money holding two slots. "Cut the range" is easy to say; which ones,
//  whether profit per square metre really rises, and whether the freed space
//  stays empty are the things to compute.
//
//  Visual: bubble scatter over four quadrants. x = monthly units (log), y = gross
//  margin, bubble area = shelf area occupied. Big bubbles in the lower-left are
//  the ones paying rent for nothing.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; the median is taken
//  with a local insertion sort instead of TList<Double>, so no generics are
//  needed and the result is bit-identical.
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

  NCat = 5;
  NSk  = 300;
  NNew = 20;
  NCut = 90;                 // items removed by plan 2

  CAP_AREA = 46.0;           // display area, square metres

  GX0 = 72; GX1 = 476;       // plot area
  GY0 = 94; GY1 = 366;
  QLO = 1.0; QHI = 1000.0;   // x axis, log scale, units per month
  GLO = 0.0; GHI = 60.0;     // y axis, percent

  PE_MIN   = 920.0;          // gross profit per square metre >= 920 CNY/month
  TURN_MIN = 1.05;           // stock turns >= 1.05 times a month

type
  TLayaSkuForm = class(TForm)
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

    FCat: array[0..NSk-1] of Integer;
    FQ, FG, FA, FP: array[0..NSk-1] of Double;   // units, margin, area, unit price
    FKeep: array[0..2, 0..NSk-1] of Boolean;
    FCut: array[0..NSk-1] of Boolean;            // items plan 2 removes
    FNewQ, FNewG, FNewA, FNewP: array[0..NNew-1] of Double;
    FQmid, FGmid: Double;
    FCatCnt: array[0..NCat-1] of Integer;

    FRev, FGross, FArea, FQty, FTurn, FPE, FOver, FInv: array[0..2] of Double;
    FNSk: array[0..2] of Integer;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure ComputeAll;
    procedure ComputeOne(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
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
  LayaSkuForm: TLayaSkuForm;

implementation

{$R *.lfm}

const
  CATN:  array[0..NCat-1] of Integer = (40, 80, 90, 50, 40);
  QMAX:  array[0..NCat-1] of Double = (22, 30, 620, 40, 26);
  GBASE: array[0..NCat-1] of Double = (26, 38, 13, 31, 34);
  PX:    array[0..NCat-1] of Double = (68, 22, 0.18, 15, 36);
  AB:    array[0..NCat-1] of Double = (0.31, 0.18, 0.085, 0.20, 0.24);
  SDAY:  array[0..NCat-1] of Double = (45, 40, 20, 35, 45);
  CNAME: array[0..NCat-1] of string = ('电动工具', '手动工具', '紧固耗材', '电工材料', '家装五金');

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaSkuForm.SetupData;
var
  c, i, k, t: Integer;
  u, w, best: Double;
  buf: array[0..NSk-1] of Double;

  procedure SortBuf;
  var
    a, b: Integer;
    tmp: Double;
  begin
    // insertion sort, 300 elements: same ordering as TList.Sort, no generics
    for a := 1 to NSk - 1 do
      begin
        tmp := buf[a];
        b := a - 1;
        while (b >= 0) and (buf[b] > tmp) do
          begin
            buf[b + 1] := buf[b];
            Dec(b);
          end;
        buf[b + 1] := tmp;
      end;
  end;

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

  // median lines for units and margin
  for i := 0 to NSk - 1 do buf[i] := FQ[i];
  SortBuf;
  FQmid := (buf[NSk div 2 - 1] + buf[NSk div 2]) / 2;
  for i := 0 to NSk - 1 do buf[i] := FG[i];
  SortBuf;
  FGmid := (buf[NSk div 2 - 1] + buf[NSk div 2]) / 2;

  // rank by gross profit per square metre, the lowest NCut go on the cut list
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

  // 20 high margin newcomers for plan 3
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
  if (q >= FQmid) and (g >= FGmid) then Result := 0        // top right, the core
  else if (q < FQmid) and (g >= FGmid) then Result := 1    // top left, long tail
  else if (q >= FQmid) and (g < FGmid) then Result := 2    // bottom right, traffic
  else Result := 3;                                        // bottom left, cut me
end;

function TLayaSkuForm.QuadColor(const q, g: Double): TColor;
begin
  case QuadOf(q, g) of
    0: Result := MakeRGB(92, 158, 116);
    1: Result := MakeRGB(96, 138, 186);
    2: Result := MakeRGB(226, 158, 84);
  else
    Result := MakeRGB(198, 110, 100);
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
      // core (top right) gets a 3 percent price rise, all of it drops to margin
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
    1: Result := 0;          // cutting costs nothing, it is just delisting
    2: Result := 35000;      // first stock for 20 newcomers plus shelf refit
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

function TLayaSkuForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'cut90' then Result := 1
  else if k = 'swap20' then Result := 2
  else Result := 0;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaSkuForm.Render;
var
  cv: TCanvas;
  sk: Integer;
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

  sk := FNSk[FPlan];
  cv.TextOut(10, 4, Format('%s  ·  %d 个 SKU  ·  毛利 %s/月  ·  坪效 %.0f 元/㎡  ·  周转 %.2f 次/月',
    [PlanName(FPlan), sk, WanStr(FGross[FPlan]), FPE[FPlan], FTurn[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '气泡图：横轴月销量（对数），纵轴毛利率，气泡面积就是占的货架。越靠左下、气泡越大，越是白占位。');

  FStage := 'scatter';
  DrawScatter(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaSkuForm.DrawScatter(const cv: TCanvas);
var
  i, px, py, r, qx, qy: Integer;
  ov: Double;
  i1, i2: Integer;
begin
  // quadrant backgrounds
  cv.Pen.Style := psClear;
  qx := XOf(FQmid);
  qy := YOf(FGmid);

  cv.Brush.Color := MakeRGB(246, 251, 247);        // top right
  cv.FillRect(Rect(qx, GY0, GX1, qy));
  cv.Brush.Color := MakeRGB(244, 248, 253);        // top left
  cv.FillRect(Rect(GX0, GY0, qx, qy));
  cv.Brush.Color := MakeRGB(253, 250, 244);        // bottom right
  cv.FillRect(Rect(qx, qy, GX1, GY1));
  cv.Brush.Color := MakeRGB(252, 246, 245);        // bottom left
  cv.FillRect(Rect(GX0, qy, qx, GY1));
  cv.Pen.Style := psSolid;

  // grid
  cv.Pen.Color := MakeRGB(232, 235, 240);
  for i := 1 to 3 do
    begin
      px := GX0 + Round((GX1 - GX0) * i / 4);
      cv.MoveTo(px, GY0);
      cv.LineTo(px, GY1);
      py := GY0 + Round((GY1 - GY0) * i / 4);
      cv.MoveTo(GX0, py);
      cv.LineTo(GX1, py);
    end;

  // median split
  cv.Pen.Color := MakeRGB(150, 156, 166);
  cv.Pen.Style := psDash;
  cv.MoveTo(qx, GY0); cv.LineTo(qx, GY1);
  cv.MoveTo(GX0, qy); cv.LineTo(GX1, qy);
  cv.Pen.Style := psSolid;

  // cut items: white centre, pale grey rim
  if FPlan > 0 then
    begin
      cv.Brush.Color := clWhite;
      cv.Pen.Color := MakeRGB(222, 226, 232);
      for i := 0 to NSk - 1 do
        if FCut[i] then
          begin
            px := XOf(FQ[i]);
            py := YOf(FG[i]);
            ov := Sqrt(FA[i] / 0.40);
            r := Round(1.6 + 3.4 * ov);
            cv.Ellipse(px - r, py - r, px + r + 1, py + r + 1);
          end;
    end;

  // live SKUs, small first so the big ones end up on top
  for i1 := 0 to 5 do
    for i := 0 to NSk - 1 do
      if FKeep[FPlan, i] then
        begin
          ov := Sqrt(FA[i] / 0.40);
          i2 := Round(ov * 2.5);            // bucket 0..5
          if i2 = i1 then
            begin
              px := XOf(FQ[i]);
              py := YOf(FG[i]);
              r := Round(2.0 + 6.0 * ov);
              cv.Brush.Style := bsSolid;
              cv.Brush.Color := QuadColor(FQ[i], FG[i]);
              cv.Pen.Color := clWhite;
              cv.Ellipse(px - r, py - r, px + r + 1, py + r + 1);
            end;
        end;

  // plan 3 newcomers: a cluster of small green squares towards the top right
  if FPlan = 2 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(52, 140, 92);
      cv.Pen.Color := clWhite;
      for i := 0 to NNew - 1 do
        begin
          px := XOf(FNewQ[i]) + ((i mod 5) - 2) * 4;
          py := YOf(FNewG[i]) + ((i div 5) - 2) * 4;
          cv.Rectangle(px - 3, py - 3, px + 4, py + 4);
        end;
    end;

  // frame
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(196, 200, 208);
  cv.Rectangle(GX0, GY0, GX1, GY1);

  // axis ticks
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(120, 124, 132);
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

  // quadrant labels
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(120, 160, 132);
  cv.TextOut(qx + 6, GY0 + 4, '主力');
  cv.Font.Color := MakeRGB(120, 148, 188);
  cv.TextOut(GX0 + 6, GY0 + 4, '长尾高毛');
  cv.Font.Color := MakeRGB(196, 148, 96);
  cv.TextOut(qx + 6, GY1 - 14, '引流薄利');
  cv.Font.Color := MakeRGB(186, 108, 98);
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
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(x, y - 16, '四象限（按中位切）');

  names[0] := '高销高毛 · 主力';
  names[1] := '低销高毛 · 长尾';
  names[2] := '高销低毛 · 引流';
  names[3] := '低销低毛 · 该砍';
  cols[0] := MakeRGB(92, 158, 116);
  cols[1] := MakeRGB(96, 138, 186);
  cols[2] := MakeRGB(226, 158, 84);
  cols[3] := MakeRGB(198, 110, 100);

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
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(x + 17, y + k * 22, Format('%s  %d 个', [names[k], cnt]));
    end;

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(130, 134, 140);
  cv.TextOut(x, y + 4 * 22 + 8, '气泡面积 = 占用货架');
  cv.TextOut(x, y + 4 * 22 + 22, Format('陈列面 %.0f ㎡', [CAP_AREA]));
  if FOver[FPlan] > 0.01 then
    begin
      cv.Font.Color := MakeRGB(198, 96, 86);
      cv.Font.Style := [fsBold];
      cv.TextOut(x, y + 4 * 22 + 36, Format('溢出 %.1f ㎡→ 堆走道', [FOver[FPlan]]));
    end
  else
    begin
      cv.Font.Color := MakeRGB(96, 150, 116);
      cv.TextOut(x, y + 4 * 22 + 36, '无溢出');
    end;

  // category count
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(120, 124, 132);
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
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(20, 396, Format('三种打法：毛利坪效（条越长越好，红线 %.0f 元/㎡/月）', [PE_MIN]));

  for m := 0 to 2 do
    begin
      y0 := 412 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(20, y0 + 2, PlanName(m));

      w := Round(FPE[m] / 1200 * 200);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(196, y0, 196 + w, y0 + 17));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(196 + w + 5, y0 + 1, Format('%.0f 元/㎡ · 周转 %.2f · 溢出 %.1f ㎡ · %d 个',
        [FPE[m], FTurn[m], FOver[m], FNSk[m]]));
    end;

  // threshold line
  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := 196 + Round(PE_MIN / 1200 * 200);
  cv.MoveTo(y0, 408);
  cv.LineTo(y0, 484);
end;

procedure TLayaSkuForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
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

{ --------------------------------------------------------------------- KPIs --- }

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

  if OkPlan(m) then lblV1.Font.Color := MakeRGB(28, 118, 74)
  else lblV1.Font.Color := MakeRGB(178, 62, 52);

  lblRule.Caption :=
    '怎么读这张图：' + LineEnding +
    '· 右下橙色（卖得多、毛利薄）是引流品，不能全砍，砍了客流就掉；' + LineEnding +
    '· 左上蓝色（卖得少、毛利厚）是利润品，砍之前先看是不是摆错了位置；' + LineEnding +
    '· 左下红色（又慢又不赚）且气泡大，是真正的白占位；' + LineEnding +
    '· 砍掉只是第一步 —— 空出来的位不补新品，坪效不会自己涨。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaSkuForm.SaveScreenshot;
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

procedure TLayaSkuForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaSkuForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 坪效 %.0f 元/㎡ / 周转 %.2f / 溢出 %.1f ㎡（达标 %d）',
    [FKey, FPE[mi], FTurn[mi], FOver[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种打法…）';
  TLayaBusy.Show(Self, '正在算坪效…', '300 个 SKU × 三种打法');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      '本机：' + FKey + LineEnding + '不一致 —— 由店主最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaSkuForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 坪效 %.0f 元/㎡ / 周转 %.2f / %d 个',
    [PlanName(FPlan), FPE[FPlan], FTurn[FPlan], FNSk[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaSkuForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaSkuForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 2;
  FKey := 'swap20';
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

    LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 元/㎡（本机 %s）',
      [FPE[0], FPE[1], FPE[2], FKey]));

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

procedure TLayaSkuForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaSkuForm.FormDestroy(Sender: TObject);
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

procedure TLayaSkuForm.LayoutAll;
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

procedure TLayaSkuForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
