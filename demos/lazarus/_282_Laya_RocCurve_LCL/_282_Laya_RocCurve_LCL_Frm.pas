unit _282_Laya_RocCurve_LCL_Frm;
// ============================================================================
//  _282_Laya_RocCurve - AUC 0.86, yet the wrong threshold burns 1.75M a month
//
//  Risk control deployed a fraud model with an offline AUC of 0.862 and everyone
//  in the review meeting was satisfied. Three months later customers complain
//  that buying a coffee freezes their card, while finance counts the fraud that
//  slipped through. The problem is not the model but the threshold - AUC only
//  describes ranking ability, never where to cut.
//
//  The two mistakes cost completely different amounts: letting one fraud through
//  costs 2800 CNY, wrongly blocking one normal transaction costs 18 CNY in manual
//  review plus customer friction, a ratio of 155 to 1. So the threshold cannot be
//  guessed; every point on the ROC curve has to be converted into money and the
//  cheapest one picked.
//
//  Visual: ROC curve (TPR against FPR), the diagonal, three threshold dots, the
//  area under the curve filled in, a 2x2 confusion matrix at lower right that
//  follows the selected plan, and a stacked cost bar underneath.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); RX/RY stay
//  unit-level; the filled area uses a fixed-length dynamic TPoint array.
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
  NPLAN = 3;
  NROC = 9;

  RX0 = 76; RX1 = 434;
  RY0 = 72; RY1 = 380;

  TXN = 1000000;        // transactions per month
  FRAUD = 1200;         // actual fraud count

  LOSS_FN = 2800.0;     // loss per missed fraud, CNY
  COST_FP = 18.0;       // cost per false alarm, CNY

  COST_CAP = 100.0;     // total cost ceiling, ten thousand CNY
  MISS_CAP = 20.0;      // miss rate ceiling, percent

type
  TLayaRocCurveForm = class(TForm)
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

    FThr: array[0..NPLAN-1] of Double;
    FTpr: array[0..NPLAN-1] of Double;
    FFpr: array[0..NPLAN-1] of Double;
    FCostFn: array[0..NPLAN-1] of Double;   // missed-fraud cost, ten thousand CNY
    FCostFp: array[0..NPLAN-1] of Double;   // false-alarm cost, ten thousand CNY
    FCost: array[0..NPLAN-1] of Double;     // total
    FMiss: array[0..NPLAN-1] of Double;     // miss rate, percent

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    procedure Render;
    procedure DrawRoc(const cv: TCanvas);
    procedure DrawMatrix(const cv: TCanvas);
    procedure DrawCost(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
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
  LayaRocCurveForm: TLayaRocCurveForm;

implementation

{$R *.lfm}

const
  ROC_X: array[0..NROC-1] of Double = (0.000, 0.004, 0.012, 0.085, 0.150, 0.300, 0.500, 0.700, 1.000);
  ROC_Y: array[0..NROC-1] of Double = (0.000, 0.380, 0.820, 0.920, 0.950, 0.975, 0.990, 0.996, 1.000);

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function RX(const f: Double): Integer;
begin
  Result := RX0 + Round(f * (RX1 - RX0));
end;

function RY(const t: Double): Integer;
begin
  Result := RY1 - Round(t * (RY1 - RY0));
end;

{ ------------------------------------------------------------------ models --- }

function TLayaRocCurveForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 阈值 0.65（平衡）';
    2: Result := '③ 阈值 0.80（宽）';
  else
    Result := '① 阈值 0.30（严）';
  end;
end;

function TLayaRocCurveForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 阈值 0.65';
    2: Result := '③ 阈值 0.80';
  else
    Result := '① 阈值 0.30';
  end;
end;

function TLayaRocCurveForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'mid';
    2: Result := 'loose';
  else
    Result := 'strict';
  end;
end;

function TLayaRocCurveForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'strict' then Result := 0
  else if k = 'loose' then Result := 2
  else Result := 1;
end;

procedure TLayaRocCurveForm.ComputeAll;
var
  m: Integer;
  fn, fp: Double;
begin
  FThr[0] := 0.30; FTpr[0] := 0.92; FFpr[0] := 0.0850;
  FThr[1] := 0.65; FTpr[1] := 0.82; FFpr[1] := 0.0120;
  FThr[2] := 0.80; FTpr[2] := 0.38; FFpr[2] := 0.0040;

  for m := 0 to NPLAN - 1 do
    begin
      fn := FRAUD * (1.0 - FTpr[m]);                    // fraud missed, count
      fp := (TXN - FRAUD) * FFpr[m];                    // normal blocked, count
      FCostFn[m] := fn * LOSS_FN / 10000.0;             // ten thousand CNY
      FCostFp[m] := fp * COST_FP / 10000.0;
      FCost[m] := FCostFn[m] + FCostFp[m];
      FMiss[m] := (1.0 - FTpr[m]) * 100.0;
    end;

  FPlan := 1;
end;

procedure TLayaRocCurveForm.PickLocal;
begin
  FKey := 'mid';
end;

function TLayaRocCurveForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FCost[m] <= COST_CAP) and (FMiss[m] <= MISS_CAP);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaRocCurveForm.Render;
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
  cv.TextOut(10, 2, Format('%s  ·  TPR %.0f%% / FPR %.2f%%  ·  成本 %.0f 万  ·  漏损 %.0f%%',
    [ShortName(FPlan), FTpr[FPlan] * 100, FFpr[FPlan] * 100, FCost[FPlan], FMiss[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, 'ROC 曲线：横轴 = 误杀率 FPR，纵轴 = 抓到的欺诈比例 TPR。AUC 0.862 只说排序能力，切在哪一点要算钱。');

  FStage := 'roc';
  DrawRoc(cv);
  FStage := 'matrix';
  DrawMatrix(cv);
  FStage := 'cost';
  DrawCost(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaRocCurveForm.DrawRoc(const cv: TCanvas);
var
  i, x, y: Integer;
  pts: array of TPoint;
begin
  // grid
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(236, 238, 242);
  for i := 1 to 4 do
    begin
      x := RX(i * 0.25);
      cv.MoveTo(x, RY0);
      cv.LineTo(x, RY1);
      y := RY(i * 0.25);
      cv.MoveTo(RX0, y);
      cv.LineTo(RX1, y);
    end;

  // axes
  cv.Pen.Color := MakeRGB(190, 194, 204);
  cv.MoveTo(RX0, RY0 - 4);
  cv.LineTo(RX0, RY1);
  cv.LineTo(RX1, RY1);

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  for i := 0 to 4 do
    begin
      cv.TextOut(RX(i * 0.25) - 8, RY1 + 4, Format('%d%%', [i * 25]));
      cv.TextOut(RX0 - 30, RY(i * 0.25) - 6, Format('%d%%', [i * 25]));
    end;
  cv.TextOut(RX1 - 30, RY1 + 16, 'FPR 误杀率');
  cv.TextOut(RX0 - 34, RY0 - 18, 'TPR');

  // area under the curve
  SetLength(pts, NROC + 2);
  pts[0] := Point(RX0, RY1);
  for i := 0 to NROC - 1 do
    pts[i + 1] := Point(RX(ROC_X[i]), RY(ROC_Y[i]));
  pts[NROC + 1] := Point(RX1, RY1);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(228, 238, 250);
  cv.Pen.Color := MakeRGB(228, 238, 250);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // diagonal: pure guessing
  cv.Pen.Color := MakeRGB(180, 184, 194);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  cv.MoveTo(RX0, RY1);
  cv.LineTo(RX1, RY0);
  cv.Pen.Style := psSolid;

  // ROC curve
  cv.Pen.Color := MakeRGB(64, 108, 190);
  cv.Pen.Width := 2;
  cv.MoveTo(RX(ROC_X[0]), RY(ROC_Y[0]));
  for i := 1 to NROC - 1 do
    cv.LineTo(RX(ROC_X[i]), RY(ROC_Y[i]));

  // AUC callout
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(58, 92, 160);
  cv.TextOut(RX(0.52), RY(0.42), 'AUC 0.862');
  cv.Font.Style := [];

  // the three threshold dots
  for i := 0 to NPLAN - 1 do
    begin
      x := RX(FFpr[i]);
      y := RY(FTpr[i]);
      if i = 0 then cv.Brush.Color := MakeRGB(206, 84, 72)
      else if i = 1 then cv.Brush.Color := MakeRGB(52, 148, 104)
      else cv.Brush.Color := MakeRGB(214, 148, 60);
      cv.Brush.Style := bsSolid;
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Ellipse(x - 6, y - 6, x + 6, y + 6);
      cv.Pen.Width := 1;

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := cv.Brush.Color;
      if i = 2 then cv.TextOut(x + 8, y - 6, Format('③ %.2f', [FThr[i]]))
      else if i = 0 then cv.TextOut(x + 8, y - 6, Format('① %.2f', [FThr[i]]))
      else cv.TextOut(x + 8, y - 6, Format('② %.2f', [FThr[i]]));
      cv.Font.Style := [];
    end;
  cv.Brush.Style := bsClear;

  cv.Pen.Width := 1;
end;

procedure TLayaRocCurveForm.DrawMatrix(const cv: TCanvas);
var
  m, tp, fn, fp, tn, x0, y0, cw, ch: Integer;
begin
  m := FPlan;
  tp := Round(FRAUD * FTpr[m]);
  fn := FRAUD - tp;
  fp := Round((TXN - FRAUD) * FFpr[m]);
  tn := TXN - FRAUD - fp;

  cw := 62; ch := 42;
  x0 := 458; y0 := 108;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, y0 - 20, Format('混淆矩阵（%s）', [ShortName(m)]));
  cv.Font.Style := [];

  // column headers and row labels
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(x0 + cw + 6, y0, '预测欺诈');
  cv.TextOut(x0 + cw * 2 + 6, y0, '预测正常');
  cv.TextOut(x0 - 4, y0 + ch div 2 + 14, '真实');
  cv.TextOut(x0 - 4, y0 + ch + ch div 2 + 14, '真实');

  // the four cells
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(228, 244, 234);
  cv.Pen.Color := MakeRGB(200, 228, 210);
  cv.Rectangle(x0 + 4, y0 + 18, x0 + cw, y0 + 18 + ch);
  cv.Brush.Color := MakeRGB(252, 236, 234);
  cv.Pen.Color := MakeRGB(238, 206, 202);
  cv.Rectangle(x0 + cw + 4, y0 + 18, x0 + cw * 2, y0 + 18 + ch);
  cv.Brush.Color := MakeRGB(252, 240, 226);
  cv.Pen.Color := MakeRGB(238, 216, 190);
  cv.Rectangle(x0 + 4, y0 + 22 + ch, x0 + cw, y0 + 22 + ch * 2);
  cv.Brush.Color := MakeRGB(240, 244, 248);
  cv.Pen.Color := MakeRGB(210, 220, 232);
  cv.Rectangle(x0 + cw + 4, y0 + 22 + ch, x0 + cw * 2, y0 + 22 + ch * 2);
  cv.Brush.Style := bsClear;

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(140, 144, 152);
  cv.TextOut(x0 + 8, y0 + 22, 'TP 抓到');
  cv.TextOut(x0 + cw + 8, y0 + 22, 'FN 漏掉');
  cv.TextOut(x0 + 8, y0 + 26 + ch, 'FP 误杀');
  cv.TextOut(x0 + cw + 8, y0 + 26 + ch, 'TN 正确放行');

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(38, 118, 84);
  cv.TextOut(x0 + 8, y0 + 34, IntToStr(tp));
  cv.Font.Color := MakeRGB(186, 62, 56);
  cv.TextOut(x0 + cw + 8, y0 + 34, IntToStr(fn));
  cv.Font.Color := MakeRGB(196, 126, 52);
  cv.TextOut(x0 + 8, y0 + 38 + ch, IntToStr(fp));
  cv.Font.Color := MakeRGB(90, 98, 112);
  cv.TextOut(x0 + cw + 8, y0 + 38 + ch, IntToStr(tn));
  cv.Font.Style := [];

  // unit-cost note
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(130, 134, 142);
  cv.TextOut(x0 - 4, y0 + 2 * ch + 30, Format('漏 1 笔赔 %.0f 元，误杀 1 笔赔 %.0f 元', [LOSS_FN, COST_FP]));
end;

procedure TLayaRocCurveForm.DrawCost(const cv: TCanvas);
var
  m: Integer;
  w1, w2, x0, y0: Integer;
  total: Double;
begin
  m := FPlan;
  total := FCost[m];
  if total < 0.01 then total := 0.01;

  x0 := 76; y0 := 388;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, y0 - 12, Format('成本拆解：漏损 %.0f 万 + 误杀 %.0f 万 = %.0f 万', [FCostFn[m], FCostFp[m], FCost[m]]));

  w1 := Round(FCostFn[m] / total * 350);
  w2 := Round(FCostFp[m] / total * 350);
  if FCostFn[m] > 0 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(206, 84, 72);
      cv.FillRect(Rect(x0, y0, x0 + w1, y0 + 16));
    end;
  if FCostFp[m] > 0 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(226, 156, 76);
      cv.FillRect(Rect(x0 + w1, y0, x0 + w1 + w2, y0 + 16));
    end;
  cv.Brush.Style := bsClear;

  cv.Font.Size := 7;
  cv.Font.Color := clWhite;
  if w1 > 46 then cv.TextOut(x0 + 6, y0 + 3, Format('漏 %.0f 万', [FCostFn[m]]));
  if w2 > 46 then cv.TextOut(x0 + w1 + 6, y0 + 3, Format('误杀 %.0f 万', [FCostFp[m]]));

  cv.Pen.Color := MakeRGB(120, 124, 134);
  cv.Pen.Width := 1;
  cv.MoveTo(x0 + Round(COST_CAP / total * 350), y0 - 4);
  cv.LineTo(x0 + Round(COST_CAP / total * 350), y0 + 20);
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(96, 100, 110);
  cv.TextOut(x0 + Round(COST_CAP / total * 350) + 2, y0 + 20, Format('上限 %.0f 万', [COST_CAP]));
end;

procedure TLayaRocCurveForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 418, Format('三档阈值（判据：总成本 ≤%.0f 万 且 漏损率 ≤%.0f%%）', [COST_CAP, MISS_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 436 + m * 18;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 14));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(190, y0, Format('TPR %.0f%% / FPR %.2f%%', [FTpr[m] * 100, FFpr[m] * 100]));

      if FCost[m] <= COST_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(348, y0, Format('成本 %.0f 万', [FCost[m]]));

      if FMiss[m] <= MISS_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(444, y0, Format('漏 %.0f%%', [FMiss[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := MakeRGB(46, 122, 86);
          s := '两关都过';
        end
      else if FCost[m] > COST_CAP then
        begin
          cv.Font.Color := MakeRGB(186, 74, 66);
          s := '赔得更多';
        end
      else
        begin
          cv.Font.Color := MakeRGB(186, 120, 60);
          s := '漏太多';
        end;
      cv.TextOut(524, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaRocCurveForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 498, '结论：① 阈值 0.30 抓得最狠（92%），可 8.5% 的误杀等于每月冻掉 8.5 万笔正常卡，赔 175 万 —— 抓对了人，赔错了钱。');
  cv.TextOut(10, 516, '③ 阈值 0.80 不冤枉好人（误杀 0.4%），但漏掉 62% 的欺诈，赔 215 万，比不设模型还贵。');
  cv.TextOut(10, 534, '② 阈值 0.65 把两笔账加在一起最便宜：82 万，漏损 18%。ROC 上的最优点不是「最靠近左上角」，是「总成本最低」。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaRocCurveForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 万', [FCost[FPlan]]);
  lblV2.Caption := Format('%.0f%%', [FMiss[FPlan]]);
  lblV3.Caption := Format('%.2f%%', [FFpr[FPlan] * 100]);
  lblV4.Caption := Format('%.2f', [FThr[FPlan]]);

  lblRule.Caption :=
    'ROC 怎么读：' + LineEnding +
    '· 横轴 FPR = 好人被冤枉的比例，越低越好；' + LineEnding +
    '· 纵轴 TPR = 坏人被抓到的比例，越高越好；' + LineEnding +
    '· 对角线 = 瞎猜；曲线越往左上角鼓，模型越强；' + LineEnding +
    '· AUC 是曲线下面积，只看排序，不看阈值；' + LineEnding +
    '· 真正要定的是切点 —— 而切点取决于两类错误' + LineEnding +
    '  各赔多少钱，不看这个就永远定错；' + LineEnding +
    '· 不平衡数据里 FPR 掉一点，绝对笔数就是几万。';
end;

procedure TLayaRocCurveForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#txn,fraud,loss_fn,cost_fp');
    sl.Add(Format('%d,%d,%.0f,%.0f', [TXN, FRAUD, LOSS_FN, COST_FP]));
    sl.Add('#plan,threshold,tpr,fpr,cost_fn_wan,cost_fp_wan,cost_wan,miss_pct,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.2f,%.4f,%.5f,%.1f,%.1f,%.1f,%.1f,%d',
        [m + 1, FThr[m], FTpr[m], FFpr[m], FCostFn[m], FCostFp[m], FCost[m], FMiss[m], Ord(OkPlan(m))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaRocCurveForm.SaveScreenshot;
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

procedure TLayaRocCurveForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaRocCurveForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaRocCurveForm.AttachService;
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

procedure TLayaRocCurveForm.AttachWork;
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

procedure TLayaRocCurveForm.AttachDone;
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

procedure TLayaRocCurveForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaRocCurveForm.btnAdviceClick(Sender: TObject);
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
    'A bank runs a fraud detection model on one million card transactions a month, of which one ' +
    'thousand two hundred are actually fraudulent. The model has an offline AUC of zero point ' +
    'eight six two, which sounds good, yet customers complain about cards being frozen on a ' +
    'coffee purchase while finance counts the fraud that slipped through. The problem is not the ' +
    'model but the threshold. The two mistakes cost wildly different amounts: letting one fraud ' +
    'through costs the bank two thousand eight hundred CNY, while wrongly blocking one normal ' +
    'transaction costs eighteen CNY in manual review and customer friction, a ratio of about one ' +
    'hundred fifty five to one. At threshold zero point three the model catches ninety-two percent ' +
    'of fraud but blocks eight point five percent of normal transactions, which is eighty-five ' +
    'thousand false alarms a month and costs one point seven five million CNY. At threshold zero ' +
    'point eight it only blocks zero point four percent of normal transactions but misses sixty-two ' +
    'percent of fraud, costing two point one five million CNY, worse than no model at all. At ' +
    'threshold zero point six five it catches eighty-two percent of fraud and blocks one point two ' +
    'percent of normal transactions, so the missed fraud costs six hundred five thousand and the ' +
    'false alarms cost two hundred sixteen thousand, for a total of eight hundred twenty one ' +
    'thousand CNY. ' +
    'Risk control requires total cost at or below one million CNY per month and a miss rate at or ' +
    'below twenty percent. Question: which threshold should the bank set?',
    []);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the decision threshold.');
  LayaChoiceOption(FQuestions.O['act'], 'strict',
    'Set the threshold to zero point three, catching ninety-two percent of fraud but blocking ' +
    'eight point five percent of normal transactions at one point seventy-five million CNY');
  LayaChoiceOption(FQuestions.O['act'], 'mid',
    'Set the threshold to zero point six five, catching eighty-two percent of fraud with one point ' +
    'two percent false alarms for eight hundred twenty one thousand CNY');
  LayaChoiceOption(FQuestions.O['act'], 'loose',
    'Set the threshold to zero point eight, keeping false alarms at zero point four percent but ' +
    'missing sixty-two percent of fraud at two point fifteen million CNY');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 成本 %.0f 万 / 漏损 %.0f%%（达标 %d）',
    [FKey, FCost[mi], FMiss[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判阈值…）';
  TLayaBusy.Show(Self, '正在判阈值…', 'ROC 曲线 × 三档切点');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaRocCurveForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaRocCurveForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由风控委员会最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaRocCurveForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaRocCurveForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 月交易 %d 笔 / 欺诈 %d 笔（%.2f%%）',
          [TXN, FRAUD, FRAUD / TXN * 100]));
        LogLine(Format('selftest  : 漏一笔赔 %.0f 元 / 误杀一笔赔 %.0f 元（差 %.0f 倍）',
          [LOSS_FN, COST_FP, LOSS_FN / COST_FP]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → TPR %.0f%% / FPR %.2f%% / 漏损 %.0f%% / 成本 %.0f 万（达标 %d）',
            [PlanName(m), FTpr[m] * 100, FFpr[m] * 100, FMiss[m], FCost[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 1;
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

procedure TLayaRocCurveForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'mid';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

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

    for m := 0 to NPLAN - 1 do
      LogLine(Format('start     : %s → TPR %.0f%% / 成本 %.0f 万',
        [PlanName(m), FTpr[m] * 100, FCost[m]]));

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

procedure TLayaRocCurveForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaRocCurveForm.FormDestroy(Sender: TObject);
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

procedure TLayaRocCurveForm.LayoutAll;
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

procedure TLayaRocCurveForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
