unit Laya_FreshOrder_Frm;
// ============================================================================
//  _235_Laya_FreshOrder - 生鲜叶菜日订货量：两期报童模型 + 损耗
//
//  行业痛点：门店每天早上订叶菜，订多了当晚打蔫进损耗，订少了 10 点就断货。
//  "凭感觉"订货，一个店一个月白扔几千块；到底是"多订"还是"少订"，没人算得清。
//
//  这台做三件事：
//    1. 单期报童的临界分位 (p−c)/(p−v) 给出教科书答案；
//    2. 但叶菜隔天还能卖（残值率 55%），所以用 7 天 × 200 条路径的蒙特卡洛
//       扫 60–200 kg 的订货量，找期望利润真正最大的那一格；
//    3. 两期解和单期解的差，就是"能隔夜"这件事值多少钱。
//
//  laya 只在"加订 / 减订 / 维持"上给倾向；利润由本机蒙特卡洛算。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  DAYS = 7;
  NPATH = 200;
  QMIN = 60; QMAX = 200; QSTEP = 5;
  NQ = (QMAX - QMIN) div QSTEP + 1;    // 29 格
  MU = 120.0;                          // 日均需求 kg
  SD = 34.0;                           // 需求标准差（叶菜当天波动大）
  COST = 3.2;                          // 进货价 元/kg
  PRICE = 6.8;                         // 售价 元/kg
  SALV = 0.3;                          // 隔夜残值 元/kg
  CARRY = 0.80;                        // 当天没卖完、第二天还能卖的比例

type
  TLayaFreshForm = class(TForm)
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

    FQ: Integer;                      // 当前订货量 kg/天
    FProfit: array[0..NQ - 1] of Double;
    FBestQ, FNewsQ: Integer;
    FBestProfit, FCurProfit, FWaste, FSellRate: Double;
    FDayOrder, FDayDemand, FDaySold, FDayLeft: array[0..DAYS - 1] of Double;
    FSelDay: Integer;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnNews, btnGrid, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure Simulate(const Q: Integer; out Profit, Waste, SellRate: Double;
      Collect: Boolean);
    procedure RebuildCurve;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function  LocalKey: string;
    function  VerdictText: string;
    function  QPx(const Q: Double): Integer;
    function  QFromPx(const X: Integer): Integer;
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnNewsClick(Sender: TObject);
    procedure btnGridClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaFreshForm: TLayaFreshForm;

implementation

{$R *.dfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function TLayaFreshForm.QPx(const Q: Double): Integer;
begin
  Result := 78 + Round((Q - QMIN) / (QMAX - QMIN) * 512);
end;

function TLayaFreshForm.QFromPx(const X: Integer): Integer;
var
  q: Integer;
begin
  q := QMIN + Round((X - 78) / 512 * (QMAX - QMIN));
  q := (q div QSTEP) * QSTEP;
  if q < QMIN then q := QMIN;
  if q > QMAX then q := QMAX;
  Result := q;
end;

// 自带 LCG + Box-Muller：Delphi 12 的 Random 是每线程 xoshiro 状态，RandSeed 已经
// 不能可靠复位，换 Q 会拿到不同噪声，曲线就会抖。自己生成才保证"共同随机数"。
function Lcg01(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFFFF) / 16777216.0;
end;

function GaussRnd(var s: Cardinal; const Mean, Sd: Double): Double;
var
  u1, u2: Double;
begin
  u1 := Lcg01(s);
  if u1 < 1E-12 then u1 := 1E-12;
  u2 := Lcg01(s);
  Result := Mean + Sd * Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

procedure TLayaFreshForm.Simulate(const Q: Integer; out Profit, Waste, SellRate: Double;
  Collect: Boolean);
var
  p, d: Integer;
  stock, supply, demand, sold, leftover, tot, soldAll, pf: Double;
  rnd: Cardinal;
begin
  rnd := 20261209;   // 共同随机数：不同 Q 之间可比，曲线才平滑
  tot := 0; pf := 0; soldAll := 0;
  for d := 0 to DAYS - 1 do
    begin
      FDayOrder[d] := 0; FDayDemand[d] := 0; FDaySold[d] := 0; FDayLeft[d] := 0;
    end;
  for p := 1 to NPATH do
    begin
      stock := 0;
      for d := 0 to DAYS - 1 do
        begin
          supply := Q + stock;
          demand := GaussRnd(rnd, MU, SD);
          if demand < 0 then demand := 0;
          sold := Min(supply, demand);
          leftover := supply - sold;
          pf := pf + PRICE * sold - COST * Q;
          tot := tot + Q;
          soldAll := soldAll + sold;
          if Collect then
            begin
              FDayOrder[d] := FDayOrder[d] + Q;
              FDayDemand[d] := FDayDemand[d] + demand;
              FDaySold[d] := FDaySold[d] + sold;
            end;
          stock := leftover * CARRY;
        end;
      pf := pf + SALV * stock;
    end;
  Profit := pf / NPATH;
  if tot > 0 then Waste := 1 - soldAll / tot else Waste := 0;
  if tot > 0 then SellRate := soldAll / tot else SellRate := 0;
  if Collect then
    for d := 0 to DAYS - 1 do
      begin
        FDayOrder[d] := FDayOrder[d] / NPATH;
        FDayDemand[d] := FDayDemand[d] / NPATH;
        FDaySold[d] := FDaySold[d] / NPATH;
        FDayLeft[d] := FDayOrder[d] + 0 - FDaySold[d];
        if FDayLeft[d] < 0 then FDayLeft[d] := 0;
      end;
end;

procedure TLayaFreshForm.RebuildCurve;
var
  i, q, best: Integer;
  pr, wa, sr: Double;
begin
  best := 0; FBestProfit := -1E18;
  for i := 0 to NQ - 1 do
    begin
      q := QMIN + i * QSTEP;
      Simulate(q, pr, wa, sr, False);
      FProfit[i] := pr;
      if pr > FBestProfit then
        begin
          FBestProfit := pr;
          best := q;
        end;
    end;
  FBestQ := best;
  // 粗网格 5 kg 之后在峰值附近再按 1 kg 细扫一遍，避免"最优 125 却没 123 赚"的尴尬
  for q := best - 4 to best + 4 do
    if (q >= QMIN) and (q <= QMAX) then
      begin
        Simulate(q, pr, wa, sr, False);
        if pr > FBestProfit then
          begin
            FBestProfit := pr;
            FBestQ := q;
          end;
      end;
  // 单期报童的临界分位解（正态近似）
  FNewsQ := Round(MU + SD * 0.135);   // z(0.554) ≈ 0.135
  if FNewsQ < QMIN then FNewsQ := QMIN;
  if FNewsQ > QMAX then FNewsQ := QMAX;
end;

function TLayaFreshForm.LocalKey: string;
var
  d: Integer;
begin
  d := FQ - FBestQ;
  if d >= 10 then Result := 'cut'
  else if d <= -10 then Result := 'raise'
  else Result := 'hold';
end;

function TLayaFreshForm.VerdictText: string;
var
  gap: Double;
begin
  gap := FBestProfit - FCurProfit;
  if Abs(FQ - FBestQ) <= 5 then
    Result := Format('订货 %d kg：已在最优格附近，日利润 %.0f 元，损耗率 %.0f%%',
      [FQ, FCurProfit, FWaste * 100])
  else if FQ > FBestQ then
    Result := Format('订货 %d kg 偏多 %d kg：每天少赚 %.0f 元，损耗率 %.0f%%',
      [FQ, FQ - FBestQ, gap, FWaste * 100])
  else
    Result := Format('订货 %d kg 偏少 %d kg：每天少赚 %.0f 元，10 点后断货',
      [FQ, FBestQ - FQ, gap]);
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaFreshForm.Render;
var
  cv: TCanvas;
  i, d, x, y, y0, y1, bh, barW, x0, x1, base, top, lx: Integer;
  mx, mn: Double;
  r: TRect;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 9;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 12; cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '生鲜叶菜日订货 —— 两期报童 + 损耗');
  cv.Font.Size := 8; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 28, Format('日均需求 %.0f kg（σ=%.0f），进 %.1f / 卖 %.1f / 残值 %.1f 元·kg，隔夜残存 %.0f%%',
    [MU, SD, COST, PRICE, SALV, CARRY * 100]));

  // ---------------- 7 天 订货 / 售出 / 损耗 ----------------
  cv.Font.Size := 9; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 46, '7 天平均（kg/天）');
  cv.Font.Size := 8; cv.Font.Style := [];

  x0 := 70; x1 := 610; y0 := 70; y1 := 232;
  mx := 1;
  for d := 0 to DAYS - 1 do
    begin
      if FDayOrder[d] > mx then mx := FDayOrder[d];
      if FDayDemand[d] > mx then mx := FDayDemand[d];
    end;
  mx := mx * 1.12;

  // 图例（右上角，四项等距）
  lx := x1 - 236;
  cv.Brush.Style := bsSolid; cv.Brush.Color := $00D8C8A8;
  cv.FillRect(Rect(lx, 50, lx + 11, 58));
  cv.Brush.Color := $0078A870; cv.FillRect(Rect(lx + 58, 50, lx + 69, 58));
  cv.Pen.Color := $00404040; cv.Pen.Width := 2;
  cv.MoveTo(lx + 108, 54); cv.LineTo(lx + 128, 54);
  cv.Pen.Width := 1;
  cv.Brush.Color := $005050C8; cv.FillRect(Rect(lx + 176, 50, lx + 187, 58));
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00606060;
  cv.TextOut(lx + 14, 47, '订货');
  cv.TextOut(lx + 72, 47, '售出');
  cv.TextOut(lx + 132, 47, '需求');
  cv.TextOut(lx + 190, 47, '损耗');

  cv.Pen.Color := $00C8C8C8;
  cv.MoveTo(x0, y1); cv.LineTo(x1, y1);
  barW := 30;
  for d := 0 to DAYS - 1 do
    begin
      x := x0 + 26 + d * 76;
      bh := Round(FDayOrder[d] / mx * (y1 - y0));
      cv.Brush.Color := $00D8C8A8;
      cv.FillRect(Rect(x, y1 - bh, x + barW, y1));
      bh := Round(FDaySold[d] / mx * (y1 - y0));
      cv.Brush.Color := $0078A870;
      cv.FillRect(Rect(x, y1 - bh, x + barW, y1));
      bh := Round(FDayLeft[d] / mx * (y1 - y0));
      cv.Brush.Color := $005050C8;
      cv.FillRect(Rect(x + barW - 8, y1 - bh, x + barW, y1));
      // 需求刻度线
      y := y1 - Round(FDayDemand[d] / mx * (y1 - y0));
      cv.Pen.Color := $00404040; cv.Pen.Width := 2;
      cv.MoveTo(x - 5, y); cv.LineTo(x + barW + 5, y);
      cv.Pen.Width := 1; cv.Pen.Color := $00C8C8C8;
      cv.Brush.Style := bsClear;
      cv.Font.Color := $00484848;
      cv.TextOut(x - 4, y1 + 4, Format('D%d  %.0f', [d + 1, FDayOrder[d]]));
    end;

  // ---------------- 订货量 → 期望利润 ----------------
  cv.Font.Size := 9; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 262, '订货量 → 期望日利润（200 条 7 天路径，共同随机数）');
  cv.Font.Size := 8; cv.Font.Style := [];

  top := 288; base := 396;
  mn := FProfit[0]; mx := FProfit[0];
  for i := 1 to NQ - 1 do
    begin
      if FProfit[i] < mn then mn := FProfit[i];
      if FProfit[i] > mx then mx := FProfit[i];
    end;
  if mx - mn < 1 then mx := mn + 1;
  mn := mn - (mx - mn) * 0.10;
  mx := mx + (mx - mn) * 0.10;

  cv.Pen.Color := $00E0E0E0;
  for i := 0 to 3 do
    begin
      y := base - Round(i / 3 * (base - top));
      cv.MoveTo(72, y); cv.LineTo(614, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(30, y - 7, Format('%.0f', [mn + (mx - mn) * i / 3]));
    end;
  // 横轴刻度
  cv.Font.Color := $00A0A0A0;
  cv.Pen.Color := $00A0A0A0;
  for i := 0 to 7 do
    begin
      x := QPx(QMIN + i * 20);
      cv.MoveTo(x, base); cv.LineTo(x, base + 4);
      cv.TextOut(x - 7, base + 5, IntToStr(QMIN + i * 20));
    end;
  cv.TextOut(560, base + 5, 'kg');

  cv.Pen.Color := $00804040; cv.Pen.Width := 2;
  for i := 0 to NQ - 1 do
    begin
      x := QPx(QMIN + i * QSTEP);
      y := base - Round((FProfit[i] - mn) / (mx - mn) * (base - top));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // 最优标记
  i := (FBestQ - QMIN) div QSTEP;
  x := QPx(FBestQ);
  y := base - Round((FProfit[i] - mn) / (mx - mn) * (base - top));
  cv.Pen.Color := $00407A3C; cv.Pen.Width := 2;
  cv.MoveTo(x, y - 7); cv.LineTo(x, y + 7);
  cv.MoveTo(x - 7, y); cv.LineTo(x + 7, y);
  cv.Pen.Width := 1;
  cv.Font.Color := $00407A3C;
  cv.TextOut(x - 24, y - 24, Format('最优 %d', [FBestQ]));

  // 报童解竖线（与最优重合时只留一个标签，别叠字）
  if Abs(FNewsQ - FBestQ) >= 5 then
    begin
      x := QPx(FNewsQ);
      cv.Pen.Color := $00B0B0B0; cv.Pen.Style := psDot;
      cv.MoveTo(x, base); cv.LineTo(x, top);
      cv.Pen.Style := psSolid;
      cv.Font.Color := $00909090;
      cv.TextOut(x - 24, top - 30, Format('报童 %d', [FNewsQ]));
    end;

  // 当前订货
  x := QPx(FQ);
  cv.Pen.Color := $00B07030; cv.Pen.Width := 2;
  cv.MoveTo(x, top); cv.LineTo(x, base);
  cv.Pen.Width := 1;
  cv.Brush.Color := $00B07030;
  cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 5, base - 7, x + 5, base + 3);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $00B07030;
  cv.TextOut(x - 26, base + 16, Format('当前 %d', [FQ]));

  // ---------------- 结论 ----------------
  r := Rect(16, 440, 624, 556);
  cv.Brush.Color := $00F3F6F9;
  cv.FillRect(r);
  cv.Brush.Style := bsClear;
  FramePx(cv, r, $00CCD4DC, 1);
  cv.Font.Size := 11; cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(26, 448, VerdictText);
  cv.Font.Size := 8; cv.Font.Style := [];
  cv.Font.Color := $00484848;
  cv.TextOut(26, 470, Format('当前 %d kg：日利润 %.0f 元，损耗率 %.0f%%，售罄率 %.0f%%；最优 %d kg 日利润 %.0f 元',
    [FQ, FCurProfit, FWaste * 100, FSellRate * 100, FBestQ, FBestProfit]));
  cv.TextOut(26, 488, Format('报童临界分位 z=(p−c)/(p−v)=(6.8−3.2)/(6.8−0.3)=0.55 → Q≈%.0f kg；网格最优 %d kg，差 %+d kg。',
    [MU + SD * 0.135, FBestQ, FBestQ - FNewsQ]));
  cv.TextOut(26, 506, '差值为 0 也正常：每天都照订 Q，隔夜只是把昨天的剩菜变成今天的免费库存，能抬销量，压不下订货量。');
  cv.TextOut(26, 524, '口径：200 条 7 天路径共用一个种子（共同随机数），所以换 Q 时曲线平滑、三档之间可以直接比；');
  cv.TextOut(26, 540, '      损耗率 =（订的总量 − 卖掉的总量）/ 订的总量；售罄率 = 卖掉 / 订。叶菜损耗压到 15% 内算好。');
  imgBoard.Picture.Assign(FChart);
end;
procedure TLayaFreshForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 元', [FCurProfit]);
  lblV2.Caption := Format('%.0f%%', [FWaste * 100]);
  lblV3.Caption := Format('%.0f%%', [FSellRate * 100]);
  lblV4.Caption := Format('%d kg', [FQ]);
  if FWaste > 0.18 then lblV2.Font.Color := $002020C0
  else lblV2.Font.Color := $00407A3C;
end;

procedure TLayaFreshForm.SaveStatsCsv;
var
  sl: TStringList;
  d: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('order_kg|%d', [FQ]));
    sl.Add(Format('best_order_kg|%d', [FBestQ]));
    sl.Add(Format('newsboy_order_kg|%d', [FNewsQ]));
    sl.Add(Format('profit_yuan|%.1f', [FCurProfit]));
    sl.Add(Format('best_profit_yuan|%.1f', [FBestProfit]));
    sl.Add(Format('waste_rate|%.4f', [FWaste]));
    sl.Add(Format('sell_rate|%.4f', [FSellRate]));
    for d := 0 to DAYS - 1 do
      sl.Add(Format('day_%d|order=%.1f,demand=%.1f,sold=%.1f', [d + 1, FDayOrder[d], FDayDemand[d], FDaySold[d]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaFreshForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaFreshForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 286) or (Y > 448) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaFreshForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  q: Integer;
begin
  if not FDragging then Exit;
  q := QFromPx(X);
  if q = FQ then Exit;
  FQ := q;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
  Render; UpdateKpi;
end;

procedure TLayaFreshForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（订货量改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('order      : %d kg → 日利润 %.0f 元，损耗 %.0f%%，售罄 %.0f%%（本机 %s）',
    [FQ, FCurProfit, FWaste * 100, FSellRate * 100, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaFreshForm.btnNewsClick(Sender: TObject);
begin
  if FRunner.Busy then Exit;
  FQ := FNewsQ;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
  Render; UpdateKpi;
  lblAdvice.Caption := '（订货量改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('newsboy    : %d kg（单期解）→ 日利润 %.0f 元，损耗 %.0f%%', [FQ, FCurProfit, FWaste * 100]));
  SaveStatsCsv;
end;

procedure TLayaFreshForm.btnGridClick(Sender: TObject);
begin
  if FRunner.Busy then Exit;
  FQ := FBestQ;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
  Render; UpdateKpi;
  lblAdvice.Caption := '（订货量改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('grid       : %d kg（两期最优）→ 日利润 %.0f 元，损耗 %.0f%%', [FQ, FCurProfit, FWaste * 100]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaFreshForm.AttachService;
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

procedure TLayaFreshForm.AttachWork;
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

procedure TLayaFreshForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机模型照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaFreshForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaFreshForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'A grocery store orders leafy greens every morning. Daily demand is about %.0f kg with sd %.0f kg. ' +
    'Cost %.2f yuan per kg, retail %.2f, salvage %.2f. Unsold greens carry to tomorrow at %.0f percent. ' +
    'Current order is %d kg giving daily profit %.0f yuan, waste rate %.0f percent, sell-through %.0f percent. ' +
    'Monte Carlo optimum is %d kg with %.0f yuan per day; the single-period newsvendor answer is %d kg. ' +
    'Question: should the store raise, cut or hold the order?',
    [MU, SD, COST, PRICE, SALV, CARRY * 100, FQ, FCurProfit, FWaste * 100, FSellRate * 100,
     FBestQ, FBestProfit, FNewsQ]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare the current order with the Monte Carlo optimum, not with the textbook answer. ' +
    'If the optimum sits above the current order, raise; below, cut; within a few kg, hold.');
  LayaChoiceOption(FQuestions.O['move'], 'raise', 'Raise the order');
  LayaChoiceOption(FQuestions.O['move'], 'hold', 'Hold the order');
  LayaChoiceOption(FQuestions.O['move'], 'cut', 'Cut the order');

  LogLine(Format('advice     : 本机 %s（%d kg vs 最优 %d kg）', [LocalKey, FQ, FBestQ]));
  lblAdvice.Caption := '（laya 正在看这堆菜…）';
  TLayaBusy.Show(Self, '正在判订货…', '模型看损耗与利润，本机跑蒙特卡洛');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaFreshForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaFreshForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('move');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → 按这个方向动。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以 200 条路径的期望利润为准。';
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaFreshForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 92;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '生鲜订货 · 两期报童与损耗';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 726; AutoSize := False;
      Caption := '用途：门店每天订叶菜，"多订烂在店里、少订 10 点断货"。这台把单期报童的教科书答案、' +
        '能隔夜的两期最优、以及损耗率摆在一起，看每天差多少钱。';
      Font.Size := 9; Font.Color := $00505050; WordWrap := True;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 726; AutoSize := False;
      Caption := '操作：① 在利润曲线上左右拖改订货量 → ②【报童最优】教科书解 → ③【两期最优】隔夜解 → ④ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 724; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '7 天订货与损耗 / 订货量-利润曲线 / 结论';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := BoardMouseDown;
      OnMouseMove := BoardMouseMove;
      OnMouseUp := BoardMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '当日利润'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '损耗率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $00407A3C; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '售罄率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '当前订货'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnNews := TButton.Create(Self);
  with btnNews do begin Parent := pnlRight; Left := 16; Top := 140; Width := 132; Height := 28; Caption := '报童最优'; OnClick := btnNewsClick; Font.Size := 9; end;
  btnGrid := TButton.Create(Self);
  with btnGrid do begin Parent := pnlRight; Left := 154; Top := 140; Width := 132; Height := 28; Caption := '两期最优'; OnClick := btnGridClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 174; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 174; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 212; Width := 282; Height := 70; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给"加订 / 减订 / 维持"的倾向；利润由本机蒙特卡洛算）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 292; Width := 282; Height := 316; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '日均需求 120 kg、σ=34 kg（正态）；进货 3.2 元/kg、售价 6.8、隔夜残值 0.3；' +
        '当天卖剩的 80% 第二天仍按原价卖掉，不额外打折。' + sLineBreak + sLineBreak +
        '单期报童：临界分位 (p−c)/(p−v) = 3.6/6.5 = 0.554，' +
        '正态 z=0.135 → Q≈125 kg。' + sLineBreak + sLineBreak +
        '两期：卖剩的还能回一半库存，等于把"报童"变成"两期库存"，' +
        '最优会往上抬——抬多少就是"能隔夜"这件事值多少钱。' + sLineBreak + sLineBreak +
        '蒙特卡洛：200 条 7 天路径，每次换 Q 都用同一个种子（共同随机数），' +
        '所以曲线平滑、三档之间能直接比，而不是被抽样噪声骗。' + sLineBreak + sLineBreak +
        '损耗率 = (订的总量 − 卖掉的总量) / 订的总量；售罄率 = 卖掉 / 订。' + sLineBreak +
        '经验线：叶菜损耗率压到 15% 以内算好，超过 25% 就是订多了。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1006; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;
end;

procedure TLayaFreshForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaFreshForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaFreshForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelDay := -1; FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '生鲜订货 · 两期报童与损耗（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  RebuildCurve;
  FQ := FNewsQ;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
  FLog.Write_('step       : RebuildCurve ok');
  BuildUi;
  FLog.Write_('step       : BuildUi ok');
  Render;
  FLog.Write_('step       : Render ok');
  UpdateKpi;
  FLog.Write_('step       : UpdateKpi ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : 订货 %d kg，日利润 %.0f，损耗 %.0f%%，最优 %d kg（%.0f 元）',
    [FQ, FCurProfit, FWaste * 100, FBestQ, FBestProfit]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFreshForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest   : 单期报童 %d kg → 日利润 %.0f 元，损耗 %.0f%%', [FNewsQ, FCurProfit, FWaste * 100]));
        FQ := FBestQ;
        Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
        LogLine(Format('selftest   : 两期最优 %d kg → 日利润 %.0f 元，损耗 %.0f%%，售罄 %.0f%%',
          [FBestQ, FCurProfit, FWaste * 100, FSellRate * 100]));
        FQ := FNewsQ;
        Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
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

procedure TLayaFreshForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      if not (FSelfTest and FCaptured) then
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaFreshForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

end.
