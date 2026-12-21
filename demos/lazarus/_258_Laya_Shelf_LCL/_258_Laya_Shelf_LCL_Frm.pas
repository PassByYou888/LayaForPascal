unit _258_Laya_Shelf_LCL_Frm;
// ============================================================================
//  _258_Laya_Shelf - a 120 sqm supermarket and who deserves the shelf
//
//  Shelf space is the scarce resource. Rice and oil take 18 percent of the shelf
//  and sell 90000 a month; fresh produce takes 10 percent and sells 210000. Per
//  point of shelf one earns 5000, the other 21000. The owner lays out the shop by
//  the feeling that "rice is a staple" and loses a car a year.
//
//  Visual: twin treemaps - left the shelf as it is, right re-planned by revenue
//  per point. Area is shelf share, colour is revenue per point (red = wasted
//  space, green = one corner doing the work of three).
//
//  Three plans: (1) keep  (2) nudge four categories  (3) re-plan by yield.
//  Rule: at least 100000 more a month so an 80000 refit pays back in one month.
//
//  Port notes: RGB() -> MakeRGB(); the record type is named TRectF here because
//  TRect already exists in Types, and the squarified treemap keeps the original
//  tie-breaking (>= bestR) so the pixel layout matches the Delphi build.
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

  NCAT   = 8;

  LX = 20;  LY = 58;  LW = 278; LH = 256;
  RX = 332; RY = 58;  RW = 288; RH = 256;

type
  TLayaBoxF = record L, T, R, B: Double; end;

  TLayaShelfForm = class(TForm)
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

    FName: array[0..NCAT-1] of string;
    FNowPct: array[0..NCAT-1] of Double;    // shelf share, percent
    FNowSale: array[0..NCAT-1] of Double;   // monthly sales, 10000 CNY
    FEff: array[0..NCAT-1] of Double;       // revenue per point
    FTgtPct: array[0..NCAT-1] of Double;    // plan 2
    FBigPct: array[0..NCAT-1] of Double;    // plan 3
    FSale2: array[0..NCAT-1] of Double;
    FSale3: array[0..NCAT-1] of Double;

    FTot2, FTot3, FTot1: Double;
    FGain: array[0..2] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    // treemap workspace
    FSortIdx: array[0..NCAT-1] of Integer;
    FOrder: array of Integer;
    FFrac: array of Double;
    FOut: array of TLayaBoxF;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  EffColor(const e: Double): TColor;
    procedure BuildTreemap(const pct: array of Double; x, y, w, h: Double);
    procedure TmSlice(lo, hi: Integer; x, y, w, h: Double; depth: Integer);
    procedure Render;
    procedure DrawTree(const cv: TCanvas; const pct, sale: array of Double; x, y, w, h: Double; const title: string);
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
  LayaShelfForm: TLayaShelfForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaShelfForm.SetupData;
var
  i: Integer;
begin
  FName[0] := '饮料';  FNowPct[0] := 12; FNowSale[0] := 22.0;
  FName[1] := '零食';  FNowPct[1] := 15; FNowSale[1] := 18.0;
  FName[2] := '粮油';  FNowPct[2] := 18; FNowSale[2] := 9.0;
  FName[3] := '日化';  FNowPct[3] := 14; FNowSale[3] := 8.0;
  FName[4] := '生鲜';  FNowPct[4] := 10; FNowSale[4] := 21.0;
  FName[5] := '烟酒';  FNowPct[5] := 8;  FNowSale[5] := 14.0;
  FName[6] := '冷冻';  FNowPct[6] := 8;  FNowSale[6] := 5.0;
  FName[7] := '杂货';  FNowPct[7] := 15; FNowSale[7] := 3.0;

  for i := 0 to NCAT - 1 do
    FEff[i] := FNowSale[i] / FNowPct[i];

  // plan 2: rice-oil -4, sundries -4, beverages +4, fresh produce +4
  for i := 0 to NCAT - 1 do FTgtPct[i] := FNowPct[i];
  FTgtPct[2] := 14; FTgtPct[7] := 11;
  FTgtPct[0] := 16; FTgtPct[4] := 14;

  // plan 3: re-plan by yield, keeping a staple floor
  FBigPct[0] := 21; FBigPct[1] := 17; FBigPct[2] := 8; FBigPct[3] := 9;
  FBigPct[4] := 22; FBigPct[5] := 12; FBigPct[6] := 6; FBigPct[7] := 5;
end;

procedure TLayaShelfForm.Compute;
var
  i: Integer;
  d: array[0..NCAT-1] of Double;
  s: Double;
begin
  FTot1 := 0;
  for i := 0 to NCAT - 1 do FTot1 := FTot1 + FNowSale[i];

  // plan 2: the area change is realised at full yield with 0.98 / 0.99 damping
  FTot2 := 0;
  for i := 0 to NCAT - 1 do
    begin
      d[i] := FTgtPct[i] - FNowPct[i];
      if d[i] > 0 then FSale2[i] := (FNowPct[i] + d[i] * 0.98) * FEff[i]
      else if d[i] < 0 then FSale2[i] := (FNowPct[i] + d[i] * 0.99) * FEff[i]
      else FSale2[i] := FNowSale[i];
      FTot2 := FTot2 + FSale2[i];
    end;

  // plan 3: bigger gains decay harder
  FTot3 := 0;
  for i := 0 to NCAT - 1 do
    begin
      s := 1.0;
      if FBigPct[i] > FNowPct[i] then
        s := 1.0 - (FBigPct[i] - FNowPct[i]) / 100.0 * 1.2;
      if s < 0.86 then s := 0.86;
      if FBigPct[i] < FNowPct[i] then s := 1.0;
      FSale3[i] := FBigPct[i] * FEff[i] * s;
      FTot3 := FTot3 + FSale3[i];
    end;

  FGain[0] := 0;
  FGain[1] := FTot2 - FTot1;
  FGain[2] := FTot3 - FTot1;
  PickLocal;
end;

function TLayaShelfForm.OkPlan(const m: Integer): Boolean;
begin
  Result := FGain[m] >= 10.0 - 0.001;
end;

procedure TLayaShelfForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FGain[m] > FGain[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FGain[m] > FGain[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaShelfForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 小调四个品类';
    2: Result := '③ 按坪效重排';
  else
    Result := '① 现在这样';
  end;
end;

function TLayaShelfForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'small';
    2: Result := 'big';
  else
    Result := 'keep';
  end;
end;

function TLayaShelfForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'small' then Result := 1
  else if k = 'big' then Result := 2
  else Result := 0;
end;

function TLayaShelfForm.EffColor(const e: Double): TColor;
var
  t: Double;
begin
  t := (e - 0.15) / (2.15 - 0.15);
  if t < 0 then t := 0;
  if t > 1 then t := 1;
  if t < 0.5 then
    begin
      t := t * 2;
      Result := MakeRGB(Round(206 + (238 - 206) * t), Round(112 + (198 - 112) * t),
        Round(102 + (140 - 102) * t));
    end
  else
    begin
      t := (t - 0.5) * 2;
      Result := MakeRGB(Round(238 + (116 - 238) * t), Round(198 + (182 - 198) * t),
        Round(140 + (142 - 140) * t));
    end;
end;

{ ----------------------------------------------------------------- treemap --- }

procedure TLayaShelfForm.TmSlice(lo, hi: Integer; x, y, w, h: Double; depth: Integer);
// greedy squarified layout: keep adding to a row while the worst aspect ratio
// improves, then commit the row and recurse on what is left
var
  i, k, bestK: Integer;
  rowSum, restSum, thick, wid, hei, r, bestR: Double;
  cx, cy: Double;

  function RowWorst(const a, b: Integer; const rowA, rs, rowW, rowH: Double;
    const alongX: Boolean): Double;
  var
    q: Integer;
    t, len, ww, hh: Double;
  begin
    Result := 0;
    if alongX then
      begin
        ww := rowA / rs * rowH;
        if ww <= 0.01 then Exit;
        for q := a to b do
          begin
            len := FFrac[q] / rowA * rowW;
            if len <= 0.01 then Continue;
            t := Max(ww / len, len / ww);
            if t > Result then Result := t;
          end;
      end
    else
      begin
        hh := rowA / rs * rowW;
        if hh <= 0.01 then Exit;
        for q := a to b do
          begin
            len := FFrac[q] / rowA * rowH;
            if len <= 0.01 then Continue;
            t := Max(hh / len, len / hh);
            if t > Result then Result := t;
          end;
      end;
  end;

begin
  while lo <= hi do
    begin
      restSum := 0;
      for i := lo to hi do restSum := restSum + FFrac[i];
      if restSum <= 0 then Exit;

      bestR := 1e18;
      bestK := lo;
      rowSum := 0;
      for i := lo to hi do
        begin
          rowSum := rowSum + FFrac[i];
          r := RowWorst(lo, i, rowSum, restSum, w, h, w >= h);
          if r <= bestR then
            begin
              bestR := r;
              bestK := i;
            end
          else
            Break;
        end;

      rowSum := 0;
      for i := lo to bestK do rowSum := rowSum + FFrac[i];

      if w >= h then
        begin
          thick := rowSum / restSum * h;
          cx := x;
          for i := lo to bestK do
            begin
              wid := FFrac[i] / rowSum * w;
              FOut[FOrder[i]].L := cx;
              FOut[FOrder[i]].T := y;
              FOut[FOrder[i]].R := cx + wid;
              FOut[FOrder[i]].B := y + thick;
              cx := cx + wid;
            end;
          y := y + thick;
          h := h - thick;
        end
      else
        begin
          thick := rowSum / restSum * w;
          cy := y;
          for i := lo to bestK do
            begin
              hei := FFrac[i] / rowSum * h;
              FOut[FOrder[i]].L := x;
              FOut[FOrder[i]].T := cy;
              FOut[FOrder[i]].R := x + thick;
              FOut[FOrder[i]].B := cy + hei;
              cy := cy + hei;
            end;
          x := x + thick;
          w := w - thick;
        end;

      lo := bestK + 1;
    end;
end;

procedure TLayaShelfForm.BuildTreemap(const pct: array of Double; x, y, w, h: Double);
var
  i, j, t: Integer;
  sum: Double;
begin
  SetLength(FOrder, NCAT);
  SetLength(FFrac, NCAT);
  SetLength(FOut, NCAT);

  for i := 0 to NCAT - 1 do FSortIdx[i] := i;
  for i := 1 to NCAT - 1 do
    begin
      t := FSortIdx[i]; j := i - 1;
      while (j >= 0) and (pct[FSortIdx[j]] < pct[t]) do
        begin
          FSortIdx[j + 1] := FSortIdx[j]; Dec(j);
        end;
      FSortIdx[j + 1] := t;
    end;

  sum := 0;
  for i := 0 to NCAT - 1 do
    begin
      FOrder[i] := FSortIdx[i];
      FFrac[i] := pct[FSortIdx[i]];
      sum := sum + FFrac[i];
    end;
  if sum <= 0 then Exit;
  for i := 0 to NCAT - 1 do FFrac[i] := FFrac[i] / sum;

  TmSlice(0, NCAT - 1, x, y, w, h, 0);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaShelfForm.Render;
var
  cv: TCanvas;
  pct: array[0..NCAT-1] of Double;
  sale: array[0..NCAT-1] of Double;
  i: Integer;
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
  cv.TextOut(10, 4, Format('%s  ·  月销 %.1f 万 → %.1f 万（%.1f 万）',
    [PlanName(FPlan), FTot1, FTot1 + FGain[FPlan], FGain[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '方块面积 = 给了多少货架；颜色 = 每点面积挣多少（红=白占地方，绿=一块顶三块）。左边现在，右边重排后。');

  for i := 0 to NCAT - 1 do
    begin
      if FPlan = 1 then begin pct[i] := FTgtPct[i]; sale[i] := FSale2[i]; end
      else if FPlan = 2 then begin pct[i] := FBigPct[i]; sale[i] := FSale3[i]; end
      else begin pct[i] := FNowPct[i]; sale[i] := FNowSale[i]; end;
    end;

  FStage := 'tree-now';
  DrawTree(cv, FNowPct, FNowSale, LX, LY, LW, LH, '现在：粮油占 18 个点的位子');
  FStage := 'tree-plan';
  DrawTree(cv, pct, sale, RX, RY, RW, RH, '重排后：' + PlanName(FPlan));

  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaShelfForm.DrawTree(const cv: TCanvas; const pct, sale: array of Double;
  x, y, w, h: Double; const title: string);
var
  i, ix, iy, iw, ih: Integer;
  f: TLayaBoxF;
  s1, s2: string;
  eff: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(Round(x), Round(y) - 14, title);

  BuildTreemap(pct, x, y, w, h);

  for i := 0 to NCAT - 1 do
    begin
      f := FOut[i];
      ix := Round(f.L); iy := Round(f.T);
      iw := Round(f.R - f.L); ih := Round(f.B - f.T);
      if (iw <= 1) or (ih <= 1) then Continue;

      eff := sale[i] / pct[i];
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := EffColor(eff);
      cv.FillRect(Rect(ix, iy, ix + iw, iy + ih));
      cv.Pen.Color := clWhite;
      cv.Brush.Style := bsClear;
      cv.Rectangle(ix, iy, ix + iw, iy + ih);

      if (iw >= 40) and (ih >= 22) then
        begin
          cv.Font.Size := 8;
          cv.Font.Style := [fsBold];
          cv.Font.Color := TColor($002A2A2A);
          cv.Brush.Style := bsClear;
          cv.TextOut(ix + 3, iy + 2, FName[i]);
          if ih >= 38 then
            begin
              cv.Font.Size := 7;
              cv.Font.Style := [];
              if iw >= 52 then s1 := Format('%.0f%% 位', [pct[i]])
              else s1 := Format('%.0f%%', [pct[i]]);
              s2 := Format('%.1f 万', [sale[i]]);
              cv.TextOut(ix + 3, iy + 15, s1);
              if ih >= 50 then cv.TextOut(ix + 3, iy + 27, s2);
            end;
        end
      else if iw >= 26 then
        begin
          cv.Font.Size := 7;
          cv.Font.Style := [];
          cv.Font.Color := TColor($00303030);
          cv.Brush.Style := bsClear;
          cv.TextOut(ix + 2, iy + 1, Copy(FName[i], 1, 2));
        end;
    end;
end;

procedure TLayaShelfForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  mx: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 330, '三种排法，一个月多卖多少（横条 = 增量）');

  mx := 30;
  for m := 0 to 2 do
    begin
      y0 := 348 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FGain[m] / mx * 330);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(206, 210, 216);
      cv.FillRect(Rect(150, y0, 150 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      if m = 0 then
        cv.TextOut(150 + w + 6, y0 + 3, '基准')
      else
        cv.TextOut(150 + w + 6, y0 + 3, Format('%.1f 万/月', [FGain[m]]));
      if OkPlan(m) then
        begin
          cv.Font.Size := 7;
          cv.Font.Color := MakeRGB(58, 130, 90);
          cv.TextOut(150 + w + 82, y0 + 5, '过 10 万线');
        end;
    end;
end;

procedure TLayaShelfForm.DrawVerdict(const cv: TCanvas);
var
  i, bestLow, bestHigh: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := MakeRGB(38, 108, 74)
  else cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  if FPlan = 0 then
    cv.TextOut(10, 438, Format('结论：同样的 120 平米，一个月少卖 %.1f 万 —— 地皮没变，分法变了', [FGain[2]]))
  else
    cv.TextOut(10, 438, Format('结论：一个月多卖 %.1f 万，一年多 %.0f 万 —— 没搬一堵墙', [FGain[FPlan], FGain[FPlan] * 12]));

  bestLow := 2; bestHigh := 4;
  for i := 0 to NCAT - 1 do
    begin
      if FEff[i] < FEff[bestLow] then bestLow := i;
      if FEff[i] > FEff[bestHigh] then bestHigh := i;
    end;

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 458, Format('每点面积（1%% 货架）一个月挣多少：%s 只有 %.2f 万，%s 有 %.2f 万 —— 差 %.1f 倍。',
    [FName[bestLow], FEff[bestLow], FName[bestHigh], FEff[bestHigh], FEff[bestHigh] / FEff[bestLow]]));
  cv.TextOut(10, 476, Format('粮油占 %.0f%% 的位子一个月 %s 万，生鲜占 %.0f%% 却 %s 万 —— 刚需不等于要摆两排，',
    [FNowPct[2], FormatFloat('0.0', FNowSale[2]), FNowPct[4], FormatFloat('0.0', FNowSale[4])]));
  cv.TextOut(10, 492, Format('留 %.0f 个点给粮油够街坊买，剩下的位置让给能挣钱的。', [FBigPct[2]]));
  cv.TextOut(10, 512, Format('② 只动粮油和杂货各 4 个点，多卖 %.1f 万；③ 重排七个品类，多卖 %.1f 万。', [FGain[1], FGain[2]]));
  cv.TextOut(10, 528, '③ 要改货架、贴标签、挪冷柜，一次性 8 万，一个月回本。');

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00686868);
  cv.TextOut(10, 546, '算法：新销售 = 新面积 × 原坪效 × 边际系数（0.98→0.86）。判据：一个月多卖 ≥10 万（一月回本）。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaShelfForm.UpdateKpi;
var
  m, i, bestLow, bestHigh: Integer;
begin
  m := FPlan;
  bestLow := 2; bestHigh := 4;
  for i := 0 to NCAT - 1 do
    begin
      if FEff[i] < FEff[bestLow] then bestLow := i;
      if FEff[i] > FEff[bestHigh] then bestHigh := i;
    end;

  lblV1.Caption := Format('%.1f 万', [FTot1 + FGain[m]]);
  lblV2.Caption := Format('%.1f 万', [FGain[m]]);
  lblV3.Caption := Format('%.2f', [FEff[bestLow]]);
  lblV4.Caption := Format('%.2f', [FEff[bestHigh]]);

  if OkPlan(m) then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);
  lblV1.Font.Color := TColor($002B2B2B);

  lblRule.Caption :=
    '这张图在说什么' + LineEnding +
    '· 方块越大 = 给的货架越多' + LineEnding +
    '· 越红 = 每点面积越不挣钱' + LineEnding +
    '· 越绿 = 一块地方顶好几块' + LineEnding +
    '· 左现在、右重排' + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 一个月多卖 ≥10 万（一月回本）' + LineEnding + LineEnding +
    '三种排法（月增）' + LineEnding +
    '① 现在这样：0' + LineEnding +
    Format('② 小调四品类：%.1f 万', [FGain[1]]) + LineEnding +
    Format('③ 按坪效重排：%.1f 万', [FGain[2]]);
end;

procedure TLayaShelfForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('total_now|%.2f', [FTot1]));
    for i := 0 to NCAT - 1 do
      begin
        sl.Add(Format('cat_%d|%s', [i, FName[i]]));
        sl.Add(Format('pct_now_%d|%.0f', [i, FNowPct[i]]));
        sl.Add(Format('sale_now_%d|%.2f', [i, FNowSale[i]]));
        sl.Add(Format('eff_%d|%.3f', [i, FEff[i]]));
        sl.Add(Format('pct_small_%d|%.0f', [i, FTgtPct[i]]));
        sl.Add(Format('sale_small_%d|%.2f', [i, FSale2[i]]));
        sl.Add(Format('pct_big_%d|%.0f', [i, FBigPct[i]]));
        sl.Add(Format('sale_big_%d|%.2f', [i, FSale3[i]]));
      end;
    sl.Add(Format('total_small|%.2f', [FTot2]));
    sl.Add(Format('total_big|%.2f', [FTot3]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('gain_%s|%.2f', [KeyOf(m), FGain[m]]));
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

procedure TLayaShelfForm.SaveScreenshot;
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

procedure TLayaShelfForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaShelfForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaShelfForm.AttachService;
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

procedure TLayaShelfForm.AttachWork;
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

procedure TLayaShelfForm.AttachDone;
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

procedure TLayaShelfForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaShelfForm.btnAdviceClick(Sender: TObject);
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
    'A community supermarket of 120 square metres sells %.0f wan CNY a month. Shelf space is ' +
    'split by gut feeling. Beverages take %.0f percent of the shelf and sell %.1f wan; snacks ' +
    '%.0f percent and %.1f wan; rice and oil %.0f percent but only %.1f wan; household goods ' +
    '%.0f percent and %.1f wan; fresh produce only %.0f percent but sells %.1f wan; tobacco and ' +
    'liquor %.0f percent and %.1f wan; frozen food %.0f percent and %.1f wan; sundries %.0f ' +
    'percent and only %.1f wan. Per point of shelf, fresh produce earns about four times what ' +
    'rice and oil earn. Option keep: change nothing, monthly sales stay %.1f wan. ' +
    'Option small: take four points each from rice-oil and sundries and give them to beverages ' +
    'and fresh produce, monthly sales become %.1f wan. Option big: re-plan the whole shelf by ' +
    'revenue per point, keeping rice and oil at %.0f percent because it is a staple, monthly ' +
    'sales become %.1f wan with a one-off cost of 80000 CNY. The owner wants at least 10 wan ' +
    'more per month so the refit pays back within a month. Question: which layout should he choose? ' +
    'Pick the layout with the largest monthly gain that still exceeds 10 wan.',
    [FTot1, FNowPct[0], FNowSale[0], FNowPct[1], FNowSale[1], FNowPct[2], FNowSale[2],
     FNowPct[3], FNowSale[3], FNowPct[4], FNowSale[4], FNowPct[5], FNowSale[5],
     FNowPct[6], FNowSale[6], FNowPct[7], FNowSale[7],
     FTot1, FTot2, FBigPct[2], FTot3]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the shelf layout the owner should choose.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Keep the current layout even though it leaves at least 10 wan a month on the table');
  LayaChoiceOption(FQuestions.O['act'], 'small',
    'Move four points from rice-oil and sundries to beverages and fresh produce only');
  LayaChoiceOption(FQuestions.O['act'], 'big',
    'Re-plan the whole shelf by revenue per point, keeping a staple minimum for rice and oil');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → %.1f 万/月（达标 %d）', [FKey, FGain[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种排法…）';
  TLayaBusy.Show(Self, '正在算货架的账…', '八个品类 × 坪效');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaShelfForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaShelfForm.AdviceDone;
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

  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaShelfForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → %.1f 万/月', [PlanName(FPlan), FGain[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaShelfForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 现在月销 %.1f 万，八个品类', [FTot1]));
        for i := 0 to NCAT - 1 do
          LogLine(Format('selftest  : %s 现在 %.0f%% 位 / %.1f 万 / 坪效 %.2f；② %.0f%% → %.1f 万；③ %.0f%% → %.1f 万',
            [FName[i], FNowPct[i], FNowSale[i], FEff[i], FTgtPct[i], FSale2[i], FBigPct[i], FSale3[i]]));
        LogLine(Format('selftest  : ①%.1f / ②%.1f（%.1f）/ ③%.1f（%.1f），判据 +10 万',
          [FTot1, FTot2, FGain[1], FTot3, FGain[2]]));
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

procedure TLayaShelfForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'big';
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

    LogLine(Format('start     : 现在 %.1f 万 / 小调 %.1f / 重排 %.1f（本机 %s）',
      [FTot1, FGain[1], FGain[2], FKey]));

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

procedure TLayaShelfForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaShelfForm.FormDestroy(Sender: TObject);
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

procedure TLayaShelfForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaShelfForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
