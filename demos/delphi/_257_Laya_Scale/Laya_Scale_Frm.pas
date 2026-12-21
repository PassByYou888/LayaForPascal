unit Laya_Scale_Frm;
// ============================================================================
//  _257_Laya_Scale - 十家供货商，谁的箱子里在缺斤
//
//  痛点：小馆子每天进十家的货，每箱标 10 公斤。标 10 公斤，到手 9 两 3？
//  一斤两斤当场看不出来。一个月三千块的货，缺 6 个点就是 180 块，
//  一年两千多。十家加起来一年被缺走将近一万 —— 够请一个钟点工了。
//  更坑的是"箱子长"的那种：忽多忽少，验货都没法验。
//
//  视觉：箱线图 —— 每家一个箱，箱体是中间 50% 的称重，横线是中位数。
//  谁在缺、谁缺得还不稳，一眼分开。下面三根横条：三种做法一年还亏多少。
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

  NSUP     = 10;
  NSAMP    = 12;
  NOMINAL  = 10.0;
  PASSMED  = 9.8;
  PASSBAD  = 9.5;
  MONTHBUY = 3000.0;

  BX0 = 34; BSTEP = 59; BW = 44;
  BY0 = 300; BY1 = 70;

type
  TLayaScaleForm = class(TForm)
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

    FName: array[0..NSUP-1] of string;
    FMean: array[0..NSUP-1] of Double;
    FSd: array[0..NSUP-1] of Double;
    FSamp: array[0..NSUP-1, 0..NSAMP-1] of Double;
    FMin, FQ1, FMed, FQ3, FMax: array[0..NSUP-1] of Double;
    FBad: array[0..NSUP-1] of Integer;
    FLoss: array[0..NSUP-1] of Double;
    FGood: array[0..NSUP-1] of Boolean;
    FDrop: array[0..NSUP-1] of Boolean;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FDrops: array[0..2] of string;
    FLossYear: array[0..2] of Double;
    FTotalLoss: Double;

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
    function  YOf(const kg: Double): Integer;
    function  ShortName(const m: Integer): string;
    procedure SetDrops(const k: Integer);
    procedure SortSamp(var a: array of Double);
    procedure Stats;
    procedure Render;
    procedure DrawBoxes(const cv: TCanvas);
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
  LayaScaleForm: TLayaScaleForm;

implementation

{$R *.dfm}

// ---------------------------------------------------------------- 数据

procedure TLayaScaleForm.SetupData;
var
  i, j, s, r: Integer;
  g, acc: Double;
begin
  FName[0] := '老王蔬菜'; FMean[0] := 9.96; FSd[0] := 0.10;
  FName[1] := '张姐肉铺'; FMean[1] := 9.72; FSd[1] := 0.20;
  FName[2] := '小李水产'; FMean[2] := 9.42; FSd[2] := 0.30;
  FName[3] := '老陈米面'; FMean[3] := 9.98; FSd[3] := 0.06;
  FName[4] := '赵家豆腐'; FMean[4] := 9.85; FSd[4] := 0.15;
  FName[5] := '顺发干货'; FMean[5] := 9.54; FSd[5] := 0.38;
  FName[6] := '城东鸡蛋'; FMean[6] := 9.90; FSd[6] := 0.10;
  FName[7] := '刘三调料'; FMean[7] := 9.66; FSd[7] := 0.24;
  FName[8] := '老周蔬菜'; FMean[8] := 9.35; FSd[8] := 0.18;
  FName[9] := '鑫源冻品'; FMean[9] := 9.88; FSd[9] := 0.14;

  // 固定种子 LCG（Delphi 的 Random 不受全局 RandSeed 驱动）
  s := 20251209;
  for i := 0 to NSUP - 1 do
    for j := 0 to NSAMP - 1 do
      begin
        acc := 0;
        for r := 1 to 3 do
          begin
            s := (s * 1103515245 + 12345) and $7FFFFFFF;
            acc := acc + (s mod 10000) / 10000.0;
          end;
        g := (acc - 1.5) / 1.5 * 1.7;   // 近似 N(0,1)，削掉尾部
        FSamp[i, j] := FMean[i] + FSd[i] * g;
        if FSamp[i, j] > 10.19 then FSamp[i, j] := 10.19;
        if FSamp[i, j] < 9.02 then FSamp[i, j] := 9.02;
      end;
  Stats;
end;

procedure TLayaScaleForm.SortSamp(var a: array of Double);
var
  i, j: Integer;
  t: Double;
begin
  for i := 1 to High(a) do
    begin
      t := a[i];
      j := i - 1;
      while (j >= 0) and (a[j] > t) do
        begin
          a[j + 1] := a[j];
          Dec(j);
        end;
      a[j + 1] := t;
    end;
end;

procedure TLayaScaleForm.Stats;
var
  i, j, k: Integer;
  a: array[0..NSAMP-1] of Double;
  sum: Double;
begin
  for i := 0 to NSUP - 1 do
    begin
      for j := 0 to NSAMP - 1 do a[j] := FSamp[i, j];
      SortSamp(a);
      FMin[i] := a[0];
      FQ1[i] := a[2];
      FMed[i] := (a[5] + a[6]) / 2;
      FQ3[i] := a[9];
      FMax[i] := a[NSAMP-1];

      k := 0;
      sum := 0;
      for j := 0 to NSAMP - 1 do
        begin
          if a[j] < PASSBAD then Inc(k);
          sum := sum + a[j];
        end;
      FBad[i] := k;
      FLoss[i] := MONTHBUY * 12 * (NOMINAL - sum / NSAMP) / NOMINAL;
      if FLoss[i] < 0 then FLoss[i] := 0;
      FGood[i] := (FMed[i] >= PASSMED) and (k <= 1);
    end;
end;

procedure TLayaScaleForm.Compute;
var
  i, m, order: Integer;
  tmp: Double;
  idx: array[0..NSUP-1] of Integer;
  rest, repl: Double;

  procedure SortIdxByLoss;
  var p, q, t: Integer;
  begin
    for p := 0 to NSUP - 1 do idx[p] := p;
    for p := 1 to NSUP - 1 do
      begin
        t := idx[p]; q := p - 1;
        while (q >= 0) and (FLoss[idx[q]] < FLoss[t]) do
          begin
            idx[q + 1] := idx[q]; Dec(q);
          end;
        idx[q + 1] := t;
      end;
  end;

begin
  SortIdxByLoss;
  FTotalLoss := 0;
  for i := 0 to NSUP - 1 do FTotalLoss := FTotalLoss + FLoss[i];

  // ① 全进
  FLossYear[0] := FTotalLoss;
  FDrops[0] := '';

  // ② 换掉最差三家（新供应商按 9.90 → 1% 差额）
  rest := FTotalLoss - (FLoss[idx[0]] + FLoss[idx[1]] + FLoss[idx[2]]);
  FLossYear[1] := rest + 3 * MONTHBUY * 12 * 0.01;
  FDrops[1] := Format('%s、%s、%s', [FName[idx[0]], FName[idx[1]], FName[idx[2]]]);

  // ③ 换四家 + 到货当面过秤、短缺按比例扣款（回收 60%）
  rest := FTotalLoss - (FLoss[idx[0]] + FLoss[idx[1]] + FLoss[idx[2]] + FLoss[idx[3]]);
  FDrops[2] := FDrops[1] + '、' + FName[idx[3]];
  FLossYear[2] := (rest + 4 * MONTHBUY * 12 * 0.01) * 0.40;

  PickLocal;
end;

function TLayaScaleForm.OkPlan(const m: Integer): Boolean;
begin
  Result := FLossYear[m] <= 3000.0 + 0.001;
end;

procedure TLayaScaleForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FLossYear[m] < FLossYear[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FLossYear[m] < FLossYear[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaScaleForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 换掉最差三家';
    2: Result := '③ 换四家 + 过秤扣款';
  else
    Result := '① 十家照旧全进';
  end;
end;

function TLayaScaleForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'swap3';
    2: Result := 'swap4';
  else
    Result := 'keep';
  end;
end;

function TLayaScaleForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 换三家';
    2: Result := '③ 换四家+过秤';
  else
    Result := '① 全进';
  end;
end;

procedure TLayaScaleForm.SetDrops(const k: Integer);
var
  i, t, best: Integer;
  used: array[0..NSUP-1] of Boolean;
begin
  for i := 0 to NSUP - 1 do
    begin
      FDrop[i] := False;
      used[i] := False;
    end;
  for t := 1 to k do
    begin
      best := -1;
      for i := 0 to NSUP - 1 do
        if (not used[i]) and ((best < 0) or (FLoss[i] > FLoss[best])) then best := i;
      if best >= 0 then
        begin
          used[best] := True;
          FDrop[best] := True;
        end;
    end;
end;

function TLayaScaleForm.YOf(const kg: Double): Integer;
begin
  Result := Round(BY0 - (kg - 9.0) * (BY0 - BY1) / 1.2);
end;

// ---------------------------------------------------------------- 绘制

procedure TLayaScaleForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  一年还亏 %.0f 元（十家全进要亏 %.0f 元）',
    [PlanName(FPlan), FLossYear[FPlan], FTotalLoss]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '上面：十家的箱线图，箱体越靠下越缺；箱子越长越没准。下面：三种做法一年还亏多少。');

  if FPlan = 1 then SetDrops(3)
  else if FPlan = 2 then SetDrops(4)
  else SetDrops(0);

  DrawBoxes(cv);  DrawBars(cv);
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

procedure TLayaScaleForm.DrawBoxes(const cv: TCanvas);
var
  i, cx, x, yTop, yBot, y1, y2: Integer;
begin
  // 标称 10 kg
  y1 := YOf(NOMINAL);
  cv.Pen.Color := RGB(180, 184, 192);
  x := BX0 - 8;
  while x < BX0 + NSUP * BSTEP do
    begin
      cv.MoveTo(x, y1);
      cv.LineTo(Min(x + 5, BX0 + NSUP * BSTEP), y1);
      Inc(x, 10);
    end;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(140, 144, 150);
  cv.Brush.Style := bsClear;
  cv.TextOut(2, y1 - 7, '10.0');

  // 合格线 9.8
  y1 := YOf(PASSMED);
  cv.Pen.Color := RGB(236, 190, 140);
  cv.MoveTo(BX0 - 8, y1);
  cv.LineTo(BX0 + NSUP * BSTEP - 8, y1);
  cv.Font.Color := RGB(206, 154, 92);
  cv.Brush.Style := bsClear;
  cv.TextOut(4, y1 - 7, '9.8');

  for i := 0 to NSUP - 1 do
    begin
      x := BX0 + i * BSTEP;
      cx := x + BW div 2;
      yTop := YOf(FMax[i]);
      yBot := YOf(FMin[i]);

      if FDrop[i] then
        begin
          cv.Pen.Color := RGB(206, 208, 214);
          cv.Brush.Color := RGB(238, 239, 242);
        end
      else if FGood[i] then
        begin
          cv.Pen.Color := RGB(72, 132, 100);
          cv.Brush.Color := RGB(196, 226, 208);
        end
      else
        begin
          cv.Pen.Color := RGB(178, 78, 70);
          cv.Brush.Color := RGB(244, 200, 194);
        end;

      // 须
      cv.MoveTo(cx, yTop);
      cv.LineTo(cx, yBot);
      cv.MoveTo(cx - 8, yTop); cv.LineTo(cx + 8, yTop);
      cv.MoveTo(cx - 8, yBot); cv.LineTo(cx + 8, yBot);

      // 箱
      y1 := YOf(FQ3[i]);
      y2 := YOf(FQ1[i]);
      cv.Brush.Style := bsSolid;
      cv.FillRect(Rect(x, y1, x + BW, y2));
      cv.Brush.Style := bsClear;
      cv.Rectangle(x, y1, x + BW, y2);

      // 中位
      cv.Pen.Width := 2;
      y1 := YOf(FMed[i]);
      cv.MoveTo(x + 2, y1);
      cv.LineTo(x + BW - 2, y1);
      cv.Pen.Width := 1;

      // 中位数值
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00404040;
      cv.TextOut(cx - 14, YOf(FMed[i]) - 16, Format('%.2f', [FMed[i]]));

      // 名字
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(96, 100, 108);
      if FDrop[i] then cv.Font.Color := RGB(176, 178, 184);
      cv.TextOut(x - 2, BY0 + 6, FName[i]);

      // 缺斤次数
      cv.Font.Size := 7;
      if FBad[i] > 0 then cv.Font.Color := RGB(186, 84, 74)
      else cv.Font.Color := RGB(120, 150, 130);
      if FDrop[i] then cv.Font.Color := RGB(176, 178, 184);
      cv.TextOut(x + 2, BY0 + 20, Format('缺 %d/%d', [FBad[i], NSAMP]));
    end;

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 160);
  cv.TextOut(2, BY1 - 6, '10.2');
  cv.TextOut(6, YOf(9.0) - 6, '9.0');
end;

procedure TLayaScaleForm.DrawBars(const cv: TCanvas);
var
  m, x0, y0, w, x: Integer;
  mx: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 336, '三种做法，一年还亏多少（横条越长越亏）');

  mx := FTotalLoss;
  if mx < 1 then mx := 1;
  x0 := 118;
  for m := 0 to 2 do
    begin
      y0 := 354 + m * 34;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 4, ShortName(m));

      w := Round(FLossYear[m] / mx * 400);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else if m = 0 then cv.Brush.Color := RGB(214, 118, 106)
      else cv.Brush.Color := RGB(232, 176, 128);
      cv.FillRect(Rect(x0, y0, x0 + w, y0 + 24));

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00303030;
      cv.Brush.Style := bsClear;
      cv.TextOut(x0 + w + 6, y0 + 5, Format('%.0f 元/年', [FLossYear[m]]));
      if OkPlan(m) then
        begin
          cv.Font.Size := 7;
          cv.Font.Color := RGB(58, 130, 90);
          cv.TextOut(x0 + w + 92, y0 + 8, '✓ 达标');
        end;
    end;
end;

procedure TLayaScaleForm.DrawVerdict(const cv: TCanvas);
var
  m, i, worst, worstN: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := RGB(38, 108, 74)
  else cv.Font.Color := RGB(186, 62, 56);
  cv.Brush.Style := bsClear;

  if OkPlan(FPlan) then
    cv.TextOut(10, 470, Format('结论：一年漏掉 %.0f 元 —— 压到 3000 元以内，这才算把账堵住', [FLossYear[FPlan]]))
  else
    cv.TextOut(10, 470, Format('结论：一年还在漏 %.0f 元 —— 墙上贴着"概不赊账"，后门却一直开着', [FLossYear[FPlan]]));

  // 最差的一家
  worst := 0;
  for i := 1 to NSUP - 1 do
    if FLoss[i] > FLoss[worst] then worst := i;
  worstN := 0;
  for i := 0 to NSUP - 1 do
    if not FGood[i] then Inc(worstN);

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00484848;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 492, Format('十家里 %d 家中位数不到 9.8：最狠的是%s，标 10 公斤给 %.2f 公斤，' +
    '一年被缺 %.0f 元。', [worstN, FName[worst], FMed[worst], FLoss[worst]]));
  cv.TextOut(10, 510, '缺得最"稳"的是' + FName[2] + '和' + FName[8] + '；缺得最不靠谱的是' + FName[5] +
    '（箱子跨 1 公斤多，今天够明天少，验货都没法验）。');
  cv.TextOut(10, 528, '三种口径：① 全进一年漏 ' + Format('%.0f', [FLossYear[0]]) + '；② 换三家漏 ' +
    Format('%.0f', [FLossYear[1]]) + '；③ 换四家外加到货过秤、短缺按比例扣款，漏 ' +
    Format('%.0f', [FLossYear[2]]) + '。');
  cv.Font.Color := $00686868;
  cv.TextOut(10, 542, '判据：一年漏 ≤3000 元。换人只能换掉明面的，过秤扣款才管住暗的 —— 两件一起做才压得住。');
end;

procedure TLayaScaleForm.UpdateKpi;
var
  m, i, bad, worst: Integer;
begin
  m := FPlan;
  bad := 0;
  worst := 0;
  for i := 0 to NSUP - 1 do
    begin
      if not FGood[i] then Inc(bad);
      if FMed[i] < FMed[worst] then worst := i;
    end;

  lblV1.Caption := Format('%.0f 元', [FLossYear[m]]);
  lblV2.Caption := Format('%d / 10 家', [bad]);
  lblV3.Caption := Format('%.2f kg', [FMed[worst]]);
  lblV4.Caption := Format('%.0f 元', [FTotalLoss - FLossYear[m]]);

  if OkPlan(m) then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if bad = 0 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);
  lblV4.Font.Color := RGB(38, 120, 84);

  lblRule.Caption :=
    '判据（三条都过才算合格）' + sLineBreak +
    Format('· 中位数 ≥%.1f kg', [PASSMED]) + sLineBreak +
    Format('· 12 次里低于 %.1f 的不超 1 次', [PASSBAD]) + sLineBreak +
    '· 一年漏 ≤3000 元' + sLineBreak + sLineBreak +
    '三种做法（一年漏）' + sLineBreak +
    Format('① 全进：%.0f 元', [FLossYear[0]]) + sLineBreak +
    Format('② 换最差三家：%.0f 元', [FLossYear[1]]) + sLineBreak +
    Format('③ 换四家+过秤：%.0f 元', [FLossYear[2]]) + sLineBreak + sLineBreak +
    '图怎么看' + sLineBreak +
    '· 箱体 = 中间 50% 称重' + sLineBreak +
    '· 横线 = 中位数，越长越没准' + sLineBreak +
    '· 灰色 = 这案里被换掉';
end;

procedure TLayaScaleForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('nominal|%.2f', [NOMINAL]));
    sl.Add(Format('pass_med|%.2f', [PASSMED]));
    sl.Add(Format('pass_bad|%.2f', [PASSBAD]));
    sl.Add(Format('month_buy|%.0f', [MONTHBUY]));
    for i := 0 to NSUP - 1 do
      begin
        sl.Add(Format('sup_%d|%s', [i, FName[i]]));
        sl.Add(Format('min_%d|%.3f', [i, FMin[i]]));
        sl.Add(Format('q1_%d|%.3f', [i, FQ1[i]]));
        sl.Add(Format('med_%d|%.3f', [i, FMed[i]]));
        sl.Add(Format('q3_%d|%.3f', [i, FQ3[i]]));
        sl.Add(Format('max_%d|%.3f', [i, FMax[i]]));
        sl.Add(Format('bad_%d|%d', [i, FBad[i]]));
        sl.Add(Format('loss_%d|%.0f', [i, FLoss[i]]));
        sl.Add(Format('good_%d|%d', [i, Ord(FGood[i])]));
      end;
    sl.Add(Format('total_loss|%.0f', [FTotalLoss]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('loss_%s|%.0f', [KeyOf(m), FLossYear[m]]));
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

procedure TLayaScaleForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaScaleForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaScaleForm.AttachService;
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

procedure TLayaScaleForm.AttachWork;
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

procedure TLayaScaleForm.AttachDone;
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

procedure TLayaScaleForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaScaleForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + KeyOf(FPlan);
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'A small restaurant buys from ten suppliers. Every crate is labelled %.0f kg but the ' +
    'owner weighs each crate twelve times. Eight of the ten deliver close to the label, but ' +
    'three suppliers are clearly short: the worst one averages %.2f kg with a median of %.2f kg. ' +
    'One supplier is not short on average but swings more than one kilogram between crates. ' +
    'Each supplier is bought for %.0f CNY a month. Missing weight currently costs %.0f CNY a year ' +
    'across all ten. Option keep: stay with all ten and lose %.0f CNY a year. ' +
    'Option swap3: replace the three worst suppliers with new ones that deliver about 9.9 kg, ' +
    'annual loss becomes %.0f CNY. Option swap4: replace the four worst suppliers AND weigh every ' +
    'delivery, deducting the shortfall from the invoice, which recovers about 60 percent of what ' +
    'is still missing, annual loss becomes %.0f CNY. The owner wants the annual loss under 3000 ' +
    'CNY. Question: which option should he take? Choose the cheapest option that gets the loss ' +
    'under 3000 CNY.',
    [NOMINAL, FMed[8], FMed[8], MONTHBUY, FTotalLoss, FLossYear[0], FLossYear[1], FLossYear[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the option the restaurant owner should take.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Stay with all ten suppliers even though the annual loss stays above 3000 CNY');
  LayaChoiceOption(FQuestions.O['act'], 'swap3',
    'Replace the three worst suppliers but keep weighing nothing at the door');
  LayaChoiceOption(FQuestions.O['act'], 'swap4',
    'Replace the four worst suppliers and weigh every delivery, deducting the shortfall');

  mi := 2;
  if FKey = 'keep' then mi := 0
  else if FKey = 'swap3' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 一年漏 %.0f 元（达标 %d）', [FKey, FLossYear[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算这十家的账…', '十家 × 十二次称重');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaScaleForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaScaleForm.AdviceDone;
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
  if key = 'swap3' then mi := 1
  else if key = 'swap4' then mi := 2;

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

procedure TLayaScaleForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 一年漏 %.0f 元', [PlanName(FPlan), FLossYear[FPlan]]));
end;

procedure TLayaScaleForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 标称 %.0f kg / 十二次称重 / 每家每月 %.0f 元', [NOMINAL, MONTHBUY]));
        for i := 0 to NSUP - 1 do
          LogLine(Format('selftest  : %s → 最轻 %.2f / Q1 %.2f / 中位 %.2f / Q3 %.2f / 最重 %.2f，缺 %d/%d，一年漏 %.0f（%s）',
            [FName[i], FMin[i], FQ1[i], FMed[i], FQ3[i], FMax[i], FBad[i], NSAMP, FLoss[i],
             IfThen(FGood[i], '合格', '不合格')]));
        LogLine(Format('selftest  : 全进 %.0f / 换三家 %.0f / 换四家+过秤 %.0f（判据 ≤3000）',
          [FLossYear[0], FLossYear[1], FLossYear[2]]));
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

procedure TLayaScaleForm.FormCreate(Sender: TObject);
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
  FKey := 'swap4';

  Caption := '十家供货商，谁的箱子里在缺斤（VCL）';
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

  LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 元（本机 %s）',
    [FLossYear[0], FLossYear[1], FLossYear[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaScaleForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaScaleForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaScaleForm.BuildUi;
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
      Caption := '十家供货商，谁的箱子里在缺斤';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：小馆子每天进十家的货，每箱标 10 公斤。标 10 公斤，到手 9 两 3？一斤两斤当场看不出来。' +
        '一个月三千块的货，缺 6 个点就是 180 块，一年两千多，十家加起来一年被缺走将近一万 —— ' +
        '够请一个钟点工了。更坑的是"箱子长"的那种：忽多忽少，验货都没法验。';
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
      Caption := '十家箱线图（12 次称重）/ 三种做法的年损失横条 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '一年漏掉'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '不合格家数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '最差中位数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '比现状少漏'; Font.Size := 9; Font.Color := $00808080; end;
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

procedure TLayaScaleForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaScaleForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
