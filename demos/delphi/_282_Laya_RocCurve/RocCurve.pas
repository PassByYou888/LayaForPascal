unit RocCurve;
// ============================================================================
//  _282_Laya_RocCurve - 反欺诈模型 AUC 0.86，阈值定错白赔 175 万
//
//  痛点：风控部门上了个反欺诈模型，离线评估 AUC 0.862，会上人人满意。可上线
//  三个月，客户投诉「正常买杯咖啡也被冻卡」，财务又在算「这个月漏了多少盗刷」。
//  问题不在模型，在阈值 —— AUC 只说「排序能力」，没告诉你「在哪个点切」。
//
//  两个错价完全不同：放过一笔欺诈，银行赔 2800 元；误杀一笔正常交易，人工核实
//  加客户不满 18 元。相差 155 倍。所以阈值不能拍脑袋，要把 ROC 曲线上的每个点
//  都折算成钱，再选最便宜的那个。
//
//  视觉：ROC 曲线（TPR vs FPR）+ 对角线 + 三档阈值点（红/绿/橙）+ 曲线下面积
//  填充 + 右下角 2×2 混淆矩阵（随档实时切换）+ 底部成本堆叠条。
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
  NPLAN = 3;
  NROC = 9;

  RX0 = 76; RX1 = 434;
  RY0 = 72; RY1 = 380;

  TXN = 1000000;        // 月交易笔数
  FRAUD = 1200;         // 真实欺诈笔数

  LOSS_FN = 2800.0;     // 漏一笔欺诈的损失（元）
  COST_FP = 18.0;       // 误杀一笔正常的成本（元）

  COST_CAP = 100.0;     // 总成本上限（万元）
  MISS_CAP = 20.0;      // 漏损率上限（%）

type
  TLayaRocCurveForm = class(TForm)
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

    FThr: array[0..NPLAN-1] of Double;
    FTpr: array[0..NPLAN-1] of Double;
    FFpr: array[0..NPLAN-1] of Double;
    FCostFn: array[0..NPLAN-1] of Double;   // 漏损成本（万元）
    FCostFp: array[0..NPLAN-1] of Double;   // 误杀成本（万元）
    FCost: array[0..NPLAN-1] of Double;     // 合计
    FMiss: array[0..NPLAN-1] of Double;     // 漏损率 %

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
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    procedure Render;
    procedure DrawRoc(const cv: TCanvas);
    procedure DrawMatrix(const cv: TCanvas);
    procedure DrawCost(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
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
  LayaRocCurveForm: TLayaRocCurveForm;

implementation

{$R *.dfm}

const
  ROC_X: array[0..NROC-1] of Double = (0.000, 0.004, 0.012, 0.085, 0.150, 0.300, 0.500, 0.700, 1.000);
  ROC_Y: array[0..NROC-1] of Double = (0.000, 0.380, 0.820, 0.920, 0.950, 0.975, 0.990, 0.996, 1.000);

function RX(const f: Double): Integer;
begin
  Result := RX0 + Round(f * (RX1 - RX0));
end;

function RY(const t: Double): Integer;
begin
  Result := RY1 - Round(t * (RY1 - RY0));
end;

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
      fn := FRAUD * (1.0 - FTpr[m]);                    // 漏掉的欺诈笔数
      fp := (TXN - FRAUD) * FFpr[m];                    // 误杀的正常笔数
      FCostFn[m] := fn * LOSS_FN / 10000.0;             // 万元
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

procedure TLayaRocCurveForm.Render;
var
  cv: TCanvas;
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
  cv.TextOut(10, 2, Format('%s  ·  TPR %.0f%% / FPR %.2f%%  ·  成本 %.0f 万  ·  漏损 %.0f%%',
    [ShortName(FPlan), FTpr[FPlan] * 100, FFpr[FPlan] * 100, FCost[FPlan], FMiss[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, 'ROC 曲线：横轴 = 误杀率 FPR，纵轴 = 抓到的欺诈比例 TPR。AUC 0.862 只说排序能力，切在哪一点要算钱。');

  DrawRoc(cv);
  DrawMatrix(cv);
  DrawCost(cv);
  DrawPlanTable(cv);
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

procedure TLayaRocCurveForm.DrawRoc(const cv: TCanvas);
var
  i, x, y: Integer;
  pts: array of TPoint;
begin
  // ---- 网格 ----
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(236, 238, 242);
  for i := 1 to 4 do
    begin
      x := RX(i * 0.25);
      cv.MoveTo(x, RY0);
      cv.LineTo(x, RY1);
      y := RY(i * 0.25);
      cv.MoveTo(RX0, y);
      cv.LineTo(RX1, y);
    end;

  // ---- 轴 ----
  cv.Pen.Color := RGB(190, 194, 204);
  cv.MoveTo(RX0, RY0 - 4);
  cv.LineTo(RX0, RY1);
  cv.LineTo(RX1, RY1);

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  for i := 0 to 4 do
    begin
      cv.TextOut(RX(i * 0.25) - 8, RY1 + 4, Format('%d%%', [i * 25]));
      cv.TextOut(RX0 - 30, RY(i * 0.25) - 6, Format('%d%%', [i * 25]));
    end;
  cv.TextOut(RX1 - 30, RY1 + 16, 'FPR 误杀率');
  cv.TextOut(RX0 - 34, RY0 - 18, 'TPR');

  // ---- 曲线下面积填充 ----
  SetLength(pts, NROC + 2);
  pts[0] := Point(RX0, RY1);
  for i := 0 to NROC - 1 do
    pts[i + 1] := Point(RX(ROC_X[i]), RY(ROC_Y[i]));
  pts[NROC + 1] := Point(RX1, RY1);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(228, 238, 250);
  cv.Pen.Color := RGB(228, 238, 250);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // ---- 对角线 ----
  cv.Pen.Color := RGB(180, 184, 194);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  cv.MoveTo(RX0, RY1);
  cv.LineTo(RX1, RY0);
  cv.Pen.Style := psSolid;

  // ---- ROC 曲线 ----
  cv.Pen.Color := RGB(64, 108, 190);
  cv.Pen.Width := 2;
  cv.MoveTo(RX(ROC_X[0]), RY(ROC_Y[0]));
  for i := 1 to NROC - 1 do
    cv.LineTo(RX(ROC_X[i]), RY(ROC_Y[i]));

  // ---- AUC 标注 ----
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(58, 92, 160);
  cv.TextOut(RX(0.52), RY(0.42), 'AUC 0.862');
  cv.Font.Style := [];

  // ---- 三个阈值点 ----
  for i := 0 to NPLAN - 1 do
    begin
      x := RX(FFpr[i]);
      y := RY(FTpr[i]);
      if i = 0 then cv.Brush.Color := RGB(206, 84, 72)
      else if i = 1 then cv.Brush.Color := RGB(52, 148, 104)
      else cv.Brush.Color := RGB(214, 148, 60);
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
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, y0 - 20, Format('混淆矩阵（%s）', [ShortName(m)]));
  cv.Font.Style := [];

  // 表头
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(x0 + cw + 6, y0, '预测欺诈');
  cv.TextOut(x0 + cw * 2 + 6, y0, '预测正常');
  cv.TextOut(x0 - 4, y0 + ch div 2 + 14, '真实');
  cv.TextOut(x0 - 4, y0 + ch + ch div 2 + 14, '真实');

  // 四个格
  // TP
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(228, 244, 234);
  cv.Pen.Color := RGB(200, 228, 210);
  cv.Rectangle(x0 + 4, y0 + 18, x0 + cw, y0 + 18 + ch);
  // FN
  cv.Brush.Color := RGB(252, 236, 234);
  cv.Pen.Color := RGB(238, 206, 202);
  cv.Rectangle(x0 + cw + 4, y0 + 18, x0 + cw * 2, y0 + 18 + ch);
  // FP
  cv.Brush.Color := RGB(252, 240, 226);
  cv.Pen.Color := RGB(238, 216, 190);
  cv.Rectangle(x0 + 4, y0 + 22 + ch, x0 + cw, y0 + 22 + ch * 2);
  // TN
  cv.Brush.Color := RGB(240, 244, 248);
  cv.Pen.Color := RGB(210, 220, 232);
  cv.Rectangle(x0 + cw + 4, y0 + 22 + ch, x0 + cw * 2, y0 + 22 + ch * 2);
  cv.Brush.Style := bsClear;

  cv.Font.Size := 7;
  cv.Font.Color := RGB(140, 144, 152);
  cv.TextOut(x0 + 8, y0 + 22, 'TP 抓到');
  cv.TextOut(x0 + cw + 8, y0 + 22, 'FN 漏掉');
  cv.TextOut(x0 + 8, y0 + 26 + ch, 'FP 误杀');
  cv.TextOut(x0 + cw + 8, y0 + 26 + ch, 'TN 正确放行');

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(38, 118, 84);
  cv.TextOut(x0 + 8, y0 + 34, IntToStr(tp));
  cv.Font.Color := RGB(186, 62, 56);
  cv.TextOut(x0 + cw + 8, y0 + 34, IntToStr(fn));
  cv.Font.Color := RGB(196, 126, 52);
  cv.TextOut(x0 + 8, y0 + 38 + ch, IntToStr(fp));
  cv.Font.Color := RGB(90, 98, 112);
  cv.TextOut(x0 + cw + 8, y0 + 38 + ch, IntToStr(tn));
  cv.Font.Style := [];

  // 说明
  cv.Font.Size := 7;
  cv.Font.Color := RGB(130, 134, 142);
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
  cv.Font.Color := RGB(150, 154, 162);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0, y0 - 12, Format('成本拆解：漏损 %.0f 万 + 误杀 %.0f 万 = %.0f 万', [FCostFn[m], FCostFp[m], FCost[m]]));

  w1 := Round(FCostFn[m] / total * 350);
  w2 := Round(FCostFp[m] / total * 350);
  if FCostFn[m] > 0 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(206, 84, 72);
      cv.FillRect(Rect(x0, y0, x0 + w1, y0 + 16));
    end;
  if FCostFp[m] > 0 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(226, 156, 76);
      cv.FillRect(Rect(x0 + w1, y0, x0 + w1 + w2, y0 + 16));
    end;
  cv.Brush.Style := bsClear;

  cv.Font.Size := 7;
  cv.Font.Color := clWhite;
  if w1 > 46 then cv.TextOut(x0 + 6, y0 + 3, Format('漏 %.0f 万', [FCostFn[m]]));
  if w2 > 46 then cv.TextOut(x0 + w1 + 6, y0 + 3, Format('误杀 %.0f 万', [FCostFp[m]]));

  cv.Pen.Color := RGB(120, 124, 134);
  cv.Pen.Width := 1;
  cv.MoveTo(x0 + Round(COST_CAP / total * 350), y0 - 4);
  cv.LineTo(x0 + Round(COST_CAP / total * 350), y0 + 20);
  cv.Font.Size := 7;
  cv.Font.Color := RGB(96, 100, 110);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 418, Format('三档阈值（判据：总成本 ≤%.0f 万 且 漏损率 ≤%.0f%%）', [COST_CAP, MISS_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 436 + m * 18;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 14));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(190, y0, Format('TPR %.0f%% / FPR %.2f%%', [FTpr[m] * 100, FFpr[m] * 100]));

      if FCost[m] <= COST_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(348, y0, Format('成本 %.0f 万', [FCost[m]]));

      if FMiss[m] <= MISS_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(444, y0, Format('漏 %.0f%%', [FMiss[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := RGB(46, 122, 86);
          s := '两关都过';
        end
      else if FCost[m] > COST_CAP then
        begin
          cv.Font.Color := RGB(186, 74, 66);
          s := '赔得更多';
        end
      else
        begin
          cv.Font.Color := RGB(186, 120, 60);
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
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 498, '结论：① 阈值 0.30 抓得最狠（92%），可 8.5% 的误杀等于每月冻掉 8.5 万笔正常卡，赔 175 万 —— 抓对了人，赔错了钱。');
  cv.TextOut(10, 516, '③ 阈值 0.80 不冤枉好人（误杀 0.4%），但漏掉 62% 的欺诈，赔 215 万，比不设模型还贵。');
  cv.TextOut(10, 534, '② 阈值 0.65 把两笔账加在一起最便宜：82 万，漏损 18%。ROC 上的最优点不是「最靠近左上角」，是「总成本最低」。');
end;

procedure TLayaRocCurveForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 万', [FCost[FPlan]]);
  lblV2.Caption := Format('%.0f%%', [FMiss[FPlan]]);
  lblV3.Caption := Format('%.2f%%', [FFpr[FPlan] * 100]);
  lblV4.Caption := Format('%.2f', [FThr[FPlan]]);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaRocCurveForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 1;
  if FKey = 'strict' then mi := 0
  else if FKey = 'loose' then mi := 2;
  LogLine(Format('advice    : 本机 %s → 成本 %.0f 万 / 漏损 %.0f%%（达标 %d）',
    [FKey, FCost[mi], FMiss[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判阈值…）';
  TLayaBusy.Show(Self, '正在判阈值…', 'ROC 曲线 × 三档切点');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由风控委员会最后定';

  mi := 1;
  if FKey = 'strict' then mi := 0
  else if FKey = 'loose' then mi := 2;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaRocCurveForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaRocCurveForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'mid';

  Caption := '反欺诈模型 AUC 0.86，阈值定错白赔 175 万（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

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

  for m := 0 to NPLAN - 1 do
    LogLine(Format('start     : %s → TPR %.0f%% / 成本 %.0f 万',
      [PlanName(m), FTpr[m] * 100, FCost[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRocCurveForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaRocCurveForm.FormDestroy(Sender: TObject);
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

procedure TLayaRocCurveForm.BuildUi;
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
      Caption := '反欺诈模型 AUC 0.86，阈值定错白赔 175 万';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：风控上了个反欺诈模型，离线 AUC 0.862，会上人人满意。上线三个月，客户投诉「正常买杯咖啡也被冻卡」，' +
        '财务又在算「这个月漏了多少盗刷」。问题不在模型，在阈值 —— AUC 只说排序能力，没说切在哪。' +
        '放过一笔欺诈赔 2800 元，误杀一笔正常交易赔 18 元，差 155 倍，所以阈值不能拍脑袋：' +
        '把 ROC 曲线上每个点都折算成钱，再挑最便宜的那个。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】阈值切哪 ③【换方案】看混淆矩阵和成本怎么跟着变';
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
      Caption := 'ROC 曲线 + 混淆矩阵 + 成本拆解 / 三档阈值对比';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '月度总成本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '漏损率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '误杀率 FPR'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '当前阈值'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：阈值切哪'; OnClick := btnAdviceClick;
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
        'ROC 怎么读：' + sLineBreak +
        '· 横轴 FPR = 好人被冤枉的比例，越低越好；' + sLineBreak +
        '· 纵轴 TPR = 坏人被抓到的比例，越高越好；' + sLineBreak +
        '· 对角线 = 瞎猜；曲线越往左上角鼓，模型越强；' + sLineBreak +
        '· AUC 是曲线下面积，只看排序，不看阈值；' + sLineBreak +
        '· 真正要定的是切点 —— 而切点取决于两类错误' + sLineBreak +
        '  各赔多少钱，不看这个就永远定错；' + sLineBreak +
        '· 不平衡数据里 FPR 掉一点，绝对笔数就是几万。';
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

procedure TLayaRocCurveForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaRocCurveForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
