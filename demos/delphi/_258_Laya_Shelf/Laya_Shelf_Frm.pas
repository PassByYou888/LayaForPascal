unit Laya_Shelf_Frm;
// ============================================================================
//  _258_Laya_Shelf - 120 平米超市，货架面积该给谁
//
//  痛点：社区小超市，货架位置是稀缺的。粮油占 18% 的位子，一个月只卖出
//  9 万；生鲜只占 10%，却卖出 21 万。同样的地皮，一个赚 0.5 万/点，
//  一个赚 2.1 万/点。老板凭"粮油是刚需"的感觉排货架，一年少赚一辆车。
//
//  视觉：双树图（treemap）—— 左：现在货架怎么分；右：按坪效重排。
//  方块面积 = 给了多少货架，颜色 = 每平米能挣多少（红=低效，绿=高效）。
//  两块一对比，粮油那块大红色就是白占地方的证据。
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

  NCAT   = 8;
  TOTAL_SALE = 100.0;   // 现在一个月 100 万

  LX = 20;  LY = 58;  LW = 278; LH = 256;
  RX = 332; RY = 58;  RW = 288; RH = 256;

type
  TRectF = record L, T, R, B: Double; end;

  TLayaShelfForm = class(TForm)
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

    FName: array[0..NCAT-1] of string;
    FNowPct: array[0..NCAT-1] of Double;    // 现在面积占比（%）
    FNowSale: array[0..NCAT-1] of Double;   // 现在月销（万元）
    FEff: array[0..NCAT-1] of Double;       // 坪效 = 万元 / 百分点
    FTgtPct: array[0..NCAT-1] of Double;    // ② 小调
    FBigPct: array[0..NCAT-1] of Double;    // ③ 重排
    FSale2: array[0..NCAT-1] of Double;
    FSale3: array[0..NCAT-1] of Double;

    FTot2, FTot3, FTot1: Double;
    FGain: array[0..2] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;

    // treemap 工作区
    FSortIdx: array[0..NCAT-1] of Integer;
    FOrder: array of Integer;
    FFrac: array of Double;
    FOut: array of TRectF;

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
    function  EffColor(const e: Double): TColor;
    procedure BuildTreemap(const pct: array of Double; x, y, w, h: Double);
    procedure TmSlice(lo, hi: Integer; x, y, w, h: Double; depth: Integer);
    procedure Render;
    procedure DrawTree(const cv: TCanvas; const pct, sale: array of Double; x, y, w, h: Double; const title: string);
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
  LayaShelfForm: TLayaShelfForm;

implementation

{$R *.dfm}

// ---------------------------------------------------------------- 数据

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

  // ② 小调：粮油 -4、杂货 -4，饮料 +4、生鲜 +4
  for i := 0 to NCAT - 1 do FTgtPct[i] := FNowPct[i];
  FTgtPct[2] := 14; FTgtPct[7] := 11;
  FTgtPct[0] := 16; FTgtPct[4] := 14;

  // ③ 重排：按坪效重分，保留刚需下限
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

  // ② 小调：面积变化按坪效兑现，边际递减 0.98（只动一点，几乎不掉）
  FTot2 := 0;
  for i := 0 to NCAT - 1 do
    begin
      d[i] := FTgtPct[i] - FNowPct[i];
      if d[i] > 0 then FSale2[i] := (FNowPct[i] + d[i] * 0.98) * FEff[i]
      else if d[i] < 0 then FSale2[i] := (FNowPct[i] + d[i] * 0.99) * FEff[i]
      else FSale2[i] := FNowSale[i];
      FTot2 := FTot2 + FSale2[i];
    end;

  // ③ 重排：加得多的品类边际递减更狠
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
      Result := RGB(Round(206 + (238 - 206) * t), Round(112 + (198 - 112) * t), Round(102 + (140 - 102) * t));
    end
  else
    begin
      t := (t - 0.5) * 2;
      Result := RGB(Round(238 + (116 - 238) * t), Round(198 + (182 - 198) * t), Round(140 + (142 - 140) * t));
    end;
end;

// ---------------------------------------------------------------- treemap

procedure TLayaShelfForm.TmSlice(lo, hi: Integer; x, y, w, h: Double; depth: Integer);
// 贪婪铺行（squarified）：每次尽量把几项铺成一条，长宽比最接近 1 就定下来
var
  i, k, bestK: Integer;
  rowSum, restSum, thick, wid, hei, r, bestR: Double;
  cx, cy: Double;

  function RowWorst(const a, b: Integer; const rowA, rs, rowW, rowH: Double; const alongX: Boolean): Double;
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

// ---------------------------------------------------------------- 绘制

procedure TLayaShelfForm.Render;
var
  cv: TCanvas;
  pct: array[0..NCAT-1] of Double;
  sale: array[0..NCAT-1] of Double;
  i: Integer;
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
  cv.TextOut(10, 4, Format('%s  ·  月销 %.1f 万 → %.1f 万（%.1f 万）',
    [PlanName(FPlan), FTot1, FTot1 + FGain[FPlan], FGain[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '方块面积 = 给了多少货架；颜色 = 每点面积挣多少（红=白占地方，绿=一块顶三块）。左边现在，右边重排后。');

  for i := 0 to NCAT - 1 do
    begin
      if FPlan = 1 then begin pct[i] := FTgtPct[i]; sale[i] := FSale2[i]; end
      else if FPlan = 2 then begin pct[i] := FBigPct[i]; sale[i] := FSale3[i]; end
      else begin pct[i] := FNowPct[i]; sale[i] := FNowSale[i]; end;
    end;

  DrawTree(cv, FNowPct, FNowSale, LX, LY, LW, LH, '现在：粮油占 18 个点的位子');
  DrawTree(cv, pct, sale, RX, RY, RW, RH, '重排后：' + PlanName(FPlan));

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

procedure TLayaShelfForm.DrawTree(const cv: TCanvas; const pct, sale: array of Double;
  x, y, w, h: Double; const title: string);
var
  i, ix, iy, iw, ih: Integer;
  f: TRectF;
  s1, s2: string;
  eff: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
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
          cv.Font.Color := $002A2A2A;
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
          cv.Font.Color := $00303030;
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 330, '三种排法，一个月多卖多少（横条 = 增量）');

  mx := 30;
  for m := 0 to 2 do
    begin
      y0 := 348 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FGain[m] / mx * 330);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(206, 210, 216);
      cv.FillRect(Rect(150, y0, 150 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      if m = 0 then
        cv.TextOut(150 + w + 6, y0 + 3, '基准')
      else
        cv.TextOut(150 + w + 6, y0 + 3, Format('%.1f 万/月', [FGain[m]]));
      if OkPlan(m) then
        begin
          cv.Font.Size := 7;
          cv.Font.Color := RGB(58, 130, 90);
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
  if OkPlan(FPlan) then cv.Font.Color := RGB(38, 108, 74)
  else cv.Font.Color := RGB(186, 62, 56);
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
  cv.Font.Color := $00484848;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 458, Format('每点面积（1%% 货架）一个月挣多少：%s 只有 %.2f 万，%s 有 %.2f 万 —— 差 %.1f 倍。',
    [FName[bestLow], FEff[bestLow], FName[bestHigh], FEff[bestHigh], FEff[bestHigh] / FEff[bestLow]]));
  cv.TextOut(10, 476, Format('粮油占 %.0f%% 的位子一个月 %s 万，生鲜占 %.0f%% 却 %s 万 —— 刚需不等于要摆两排，',
    [FNowPct[2], FormatFloat('0.0', FNowSale[2]), FNowPct[4], FormatFloat('0.0', FNowSale[4])]));
  cv.TextOut(10, 492, Format('留 %.0f 个点给粮油够街坊买，剩下的位置让给能挣钱的。', [FBigPct[2]]));
  cv.TextOut(10, 512, Format('② 只动粮油和杂货各 4 个点，多卖 %.1f 万；③ 重排七个品类，多卖 %.1f 万。', [FGain[1], FGain[2]]));
  cv.TextOut(10, 528, '③ 要改货架、贴标签、挪冷柜，一次性 8 万，一个月回本。');

  cv.Font.Size := 8;
  cv.Font.Color := $00686868;
  cv.TextOut(10, 546, '算法：新销售 = 新面积 × 原坪效 × 边际系数（0.98→0.86）。判据：一个月多卖 ≥10 万（一月回本）。');
end;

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

  if OkPlan(m) then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);
  lblV1.Font.Color := $002B2B2B;

  lblRule.Caption :=
    '这张图在说什么' + sLineBreak +
    '· 方块越大 = 给的货架越多' + sLineBreak +
    '· 越红 = 每点面积越不挣钱' + sLineBreak +
    '· 越绿 = 一块地方顶好几块' + sLineBreak +
    '· 左现在、右重排' + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 一个月多卖 ≥10 万（一月回本）' + sLineBreak + sLineBreak +
    '三种排法（月增）' + sLineBreak +
    '① 现在这样：0' + sLineBreak +
    Format('② 小调四品类：%.1f 万', [FGain[1]]) + sLineBreak +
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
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
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'keep' then mi := 0
  else if FKey = 'small' then mi := 1;
  LogLine(Format('advice    : 本机 %s → %.1f 万/月（达标 %d）', [FKey, FGain[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种排法…）';
  TLayaBusy.Show(Self, '正在算货架的账…', '八个品类 × 坪效');
  FRunner.Start(AdviceWork, AdviceDone);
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
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := 0;
  if key = 'small' then mi := 1
  else if key = 'big' then mi := 2;

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由老板最后定';

  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaShelfForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → %.1f 万/月', [PlanName(FPlan), FGain[FPlan]]));
end;

procedure TLayaShelfForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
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

procedure TLayaShelfForm.FormCreate(Sender: TObject);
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
  FKey := 'big';

  Caption := '120 平米超市，货架面积该给谁（VCL）';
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

  LogLine(Format('start     : 现在 %.1f 万 / 小调 %.1f / 重排 %.1f（本机 %s）',
    [FTot1, FGain[1], FGain[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaShelfForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaShelfForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaShelfForm.BuildUi;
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
      Caption := '120 平米超市，货架面积该给谁';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：社区小超市，货架位置是稀缺的。粮油占 18% 的位子，一个月只卖 9 万；生鲜只占 10%，' +
        '却卖 21 万。同样的地皮，一个赚 0.5 万/点，一个赚 2.1 万/点。老板凭"粮油是刚需"的感觉排货架，' +
        '一年少赚一辆车。左边现在怎么分，右边按坪效重排，谁白占地方一眼就看出来。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种排法间切 → ② 【连接服务】 → ③ 【让 laya 判】怎么排';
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
      Caption := '双树图（面积=货架、颜色=坪效）/ 三种排法的月增量 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '一个月卖'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '比现在多'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '最差坪效'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '最好坪效'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：怎么排'; OnClick := btnAdviceClick;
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

procedure TLayaShelfForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaShelfForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
