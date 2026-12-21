unit _235_Laya_FreshOrder_LCL_Frm;
// ============================================================================
//  _235_Laya_FreshOrder - daily order size for leafy greens: a two-period
//  newsvendor with carry-over and spoilage (Lazarus/LCL port).
//
//  Why this demo exists: the store orders greens every morning. Order too much
//  and tonight's stock wilts into waste; order too little and the shelf is empty
//  by ten. This screen puts the textbook single-period newsvendor answer next to
//  the two-period optimum that survives because unsold greens keep 80% of their
//  value overnight, and shows what the difference is worth per day.
//
//  Port notes:
//    * the Monte Carlo keeps the original 32-bit LCG plus Box-Muller, and the
//      same common random numbers for every candidate order, so the profit curve
//      stays as smooth as the VCL build (Delphi's Random is per-thread state and
//      cannot be reset portably, which is why the demo never used it);
//    * all money and demand constants are typed Double - a bare real literal in
//      FPC drops to Single when it meets an Integer (see 22_laya_port.md §51);
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _235_Laya_FreshOrder_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   compare both answers, snapshot at the newsvendor
//                            order, exit
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;
  DAYS = 7;
  NPATH = 200;
  QMIN = 60; QMAX = 200; QSTEP = 5;
  NQ = (QMAX - QMIN) div QSTEP + 1;    // 29 candidates
  // Typed on purpose - see the §51 note in the unit header.
  MU: Double = 120.0;                  // mean daily demand, kg
  SD: Double = 34.0;                   // demand standard deviation
  COST: Double = 3.2;                  // purchase price, yuan per kg
  PRICE: Double = 6.8;                 // retail price, yuan per kg
  SALV: Double = 0.3;                  // overnight salvage value, yuan per kg
  CARRY: Double = 0.80;                // share of leftovers that sells tomorrow

type
  TLayaFreshForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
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
    btnNews: TButton;
    btnGrid: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnNewsClick(Sender: TObject);
    procedure btnGridClick(Sender: TObject);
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

    FQ: Integer;                      // current order, kg per day
    FProfit: array[0..NQ - 1] of Double;
    FBestQ, FNewsQ: Integer;
    FBestProfit, FCurProfit, FWaste, FSellRate: Double;
    FDayOrder, FDayDemand, FDaySold, FDayLeft: array[0..DAYS - 1] of Double;
    FSelDay: Integer;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    procedure LayoutAll;
    procedure Simulate(const Qty: Integer; out Profit, Waste, SellRate: Double;
      Collect: Boolean);
    procedure RebuildCurve;
    procedure Render;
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
    function  LocalKey: string;
    function  VerdictText: string;
    function  QPx(const Qty: Double): Integer;
    function  QFromPx(const X: Integer): Integer;
  end;

var
  LayaFreshForm: TLayaFreshForm;

implementation

{$R *.lfm}

const
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function TLayaFreshForm.QPx(const Qty: Double): Integer;
begin
  Result := 78 + Round((Qty - QMIN) / (QMAX - QMIN) * 512);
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

// Own LCG plus Box-Muller: Delphi's Random is per-thread state, so the seed
// cannot be reset reliably and changing the order would draw different noise,
// which makes the curve jitter. A private generator gives common random numbers.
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

procedure TLayaFreshForm.Simulate(const Qty: Integer; out Profit, Waste,
  SellRate: Double; Collect: Boolean);
var
  p, d: Integer;
  stock, supply, demand, sold, leftover, tot, soldAll, pf: Double;
  rnd: Cardinal;
begin
  rnd := 20261209;   // common random numbers: every candidate sees the same days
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
          supply := Qty + stock;
          demand := GaussRnd(rnd, MU, SD);
          if demand < 0 then demand := 0;
          sold := Min(supply, demand);
          leftover := supply - sold;
          pf := pf + PRICE * sold - COST * Qty;
          tot := tot + Qty;
          soldAll := soldAll + sold;
          if Collect then
            begin
              FDayOrder[d] := FDayOrder[d] + Qty;
              FDayDemand[d] := FDayDemand[d] + demand;
              FDaySold[d] := FDaySold[d] + sold;
            end;
          // Only part of what is left survives to tomorrow's shelf.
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
  best := 0;
  FBestProfit := -1E18;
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
  // 5 kg grid first, then a 1 kg sweep around the peak, so the answer is not
  // "125 is best" while 123 would earn more.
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
  // Single-period critical fractile under a normal approximation.
  FNewsQ := Round(MU + SD * 0.135);   // z(0.554) ~ 0.135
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

{ ------------------------------------------------------------------- draw --- }

procedure TLayaFreshForm.Render;
var
  cv: TCanvas;
  i, d, x, y, y0, y1, bh, barW, x0, x1, gbase, gtop, lx: Integer;
  mx, mn: Double;
  r: TRect;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 9;
  cv.Font.Color := CL_INK;

  cv.Font.Size := 12;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '生鲜叶菜日订货 —— 两期报童 + 损耗');
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 28, Format('日均需求 %.0f kg（σ=%.0f），进 %.1f / 卖 %.1f / 残值 %.1f 元·kg，隔夜残存 %.0f%%',
    [MU, SD, COST, PRICE, SALV, CARRY * 100]));

  // ---------------- seven days: ordered / sold / lost ----------------
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 46, '7 天平均（kg/天）');
  cv.Font.Size := 8;
  cv.Font.Style := [];

  x0 := 70; x1 := 610; y0 := 70; y1 := 232;
  mx := 1;
  for d := 0 to DAYS - 1 do
    begin
      if FDayOrder[d] > mx then mx := FDayOrder[d];
      if FDayDemand[d] > mx then mx := FDayDemand[d];
    end;
  mx := mx * 1.12;

  // Legend, top right.
  lx := x1 - 236;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := TColor($00D8C8A8);
  cv.FillRect(Rect(lx, 50, lx + 11, 58));
  cv.Brush.Color := TColor($0078A870);
  cv.FillRect(Rect(lx + 58, 50, lx + 69, 58));
  cv.Pen.Color := TColor($00404040);
  cv.Pen.Width := 2;
  cv.MoveTo(lx + 108, 54);
  cv.LineTo(lx + 128, 54);
  cv.Pen.Width := 1;
  cv.Brush.Color := TColor($005050C8);
  cv.FillRect(Rect(lx + 176, 50, lx + 187, 58));
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00606060);
  cv.TextOut(lx + 14, 47, '订货');
  cv.TextOut(lx + 72, 47, '售出');
  cv.TextOut(lx + 132, 47, '需求');
  cv.TextOut(lx + 190, 47, '损耗');

  cv.Pen.Color := TColor($00C8C8C8);
  cv.MoveTo(x0, y1);
  cv.LineTo(x1, y1);
  barW := 30;
  for d := 0 to DAYS - 1 do
    begin
      x := x0 + 26 + d * 76;
      bh := Round(FDayOrder[d] / mx * (y1 - y0));
      cv.Brush.Color := TColor($00D8C8A8);
      cv.FillRect(Rect(x, y1 - bh, x + barW, y1));
      bh := Round(FDaySold[d] / mx * (y1 - y0));
      cv.Brush.Color := TColor($0078A870);
      cv.FillRect(Rect(x, y1 - bh, x + barW, y1));
      bh := Round(FDayLeft[d] / mx * (y1 - y0));
      cv.Brush.Color := TColor($005050C8);
      cv.FillRect(Rect(x + barW - 8, y1 - bh, x + barW, y1));
      // Demand tick
      y := y1 - Round(FDayDemand[d] / mx * (y1 - y0));
      cv.Pen.Color := TColor($00404040);
      cv.Pen.Width := 2;
      cv.MoveTo(x - 5, y);
      cv.LineTo(x + barW + 5, y);
      cv.Pen.Width := 1;
      cv.Pen.Color := TColor($00C8C8C8);
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($00484848);
      cv.TextOut(x - 4, y1 + 4, Format('D%d  %.0f', [d + 1, FDayOrder[d]]));
    end;

  // ---------------- order size versus expected profit ----------------
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 262, '订货量 → 期望日利润（200 条 7 天路径，共同随机数）');
  cv.Font.Size := 8;
  cv.Font.Style := [];

  gtop := 288; gbase := 396;
  mn := FProfit[0]; mx := FProfit[0];
  for i := 1 to NQ - 1 do
    begin
      if FProfit[i] < mn then mn := FProfit[i];
      if FProfit[i] > mx then mx := FProfit[i];
    end;
  if mx - mn < 1 then mx := mn + 1;
  mn := mn - (mx - mn) * 0.10;
  mx := mx + (mx - mn) * 0.10;

  cv.Pen.Color := TColor($00E0E0E0);
  for i := 0 to 3 do
    begin
      y := gbase - Round(i / 3 * (gbase - gtop));
      cv.MoveTo(72, y);
      cv.LineTo(614, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(30, y - 7, Format('%.0f', [mn + (mx - mn) * i / 3]));
    end;
  cv.Font.Color := TColor($00A0A0A0);
  cv.Pen.Color := TColor($00A0A0A0);
  for i := 0 to 7 do
    begin
      x := QPx(QMIN + i * 20);
      cv.MoveTo(x, gbase);
      cv.LineTo(x, gbase + 4);
      cv.TextOut(x - 7, gbase + 5, IntToStr(QMIN + i * 20));
    end;
  cv.TextOut(560, gbase + 5, 'kg');

  cv.Pen.Color := TColor($00804040);
  cv.Pen.Width := 2;
  for i := 0 to NQ - 1 do
    begin
      x := QPx(QMIN + i * QSTEP);
      y := gbase - Round((FProfit[i] - mn) / (mx - mn) * (gbase - gtop));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // Optimum marker
  i := (FBestQ - QMIN) div QSTEP;
  x := QPx(FBestQ);
  y := gbase - Round((FProfit[i] - mn) / (mx - mn) * (gbase - gtop));
  cv.Pen.Color := CL_GOOD;
  cv.Pen.Width := 2;
  cv.MoveTo(x, y - 7);
  cv.LineTo(x, y + 7);
  cv.MoveTo(x - 7, y);
  cv.LineTo(x + 7, y);
  cv.Pen.Width := 1;
  cv.Font.Color := CL_GOOD;
  cv.TextOut(x - 24, y - 24, Format('最优 %d', [FBestQ]));

  // Newsvendor line, suppressed when it coincides with the optimum.
  if Abs(FNewsQ - FBestQ) >= 5 then
    begin
      x := QPx(FNewsQ);
      cv.Pen.Color := TColor($00B0B0B0);
      cv.Pen.Style := psDot;
      cv.MoveTo(x, gbase);
      cv.LineTo(x, gtop);
      cv.Pen.Style := psSolid;
      cv.Font.Color := TColor($00909090);
      cv.TextOut(x - 24, gtop - 30, Format('报童 %d', [FNewsQ]));
    end;

  // Current order
  x := QPx(FQ);
  cv.Pen.Color := TColor($00B07030);
  cv.Pen.Width := 2;
  cv.MoveTo(x, gtop);
  cv.LineTo(x, gbase);
  cv.Pen.Width := 1;
  cv.Brush.Color := TColor($00B07030);
  cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 5, gbase - 7, x + 5, gbase + 3);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00B07030);
  cv.TextOut(x - 26, gbase + 16, Format('当前 %d', [FQ]));

  // ---------------- verdict ----------------
  r := Rect(16, 440, 624, 556);
  cv.Brush.Color := TColor($00F3F6F9);
  cv.FillRect(r);
  cv.Brush.Style := bsClear;
  FramePx(cv, r, TColor($00CCD4DC), 1);
  cv.Font.Size := 11;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(26, 448, VerdictText);
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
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
  if FWaste > 0.18 then lblV2.Font.Color := CL_BAD
  else lblV2.Font.Color := CL_GOOD;
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaFreshForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 286) or (Y > 448) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaFreshForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  q: Integer;
begin
  if not FDragging then Exit;
  q := QFromPx(X);
  if q = FQ then Exit;
  FQ := q;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
  Render;
  UpdateKpi;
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
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FQ := FNewsQ;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（订货量改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('newsboy    : %d kg（单期解）→ 日利润 %.0f 元，损耗 %.0f%%', [FQ, FCurProfit, FWaste * 100]));
  SaveStatsCsv;
end;

procedure TLayaFreshForm.btnGridClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FQ := FBestQ;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（订货量改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('grid       : %d kg（两期最优）→ 日利润 %.0f 元，损耗 %.0f%%', [FQ, FCurProfit, FWaste * 100]));
  SaveStatsCsv;
end;

{ ---------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → 按这个方向动。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以 200 条路径的期望利润为准。';
end;

{ ------------------------------------------------------------------ files --- }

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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaFreshForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaFreshForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaFreshForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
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
        Render;
        UpdateKpi;
        SaveStatsCsv;
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaFreshForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelDay := -1; FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  RebuildCurve;
  FQ := FNewsQ;
  Simulate(FQ, FCurProfit, FWaste, FSellRate, True);

  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : 订货 %d kg，日利润 %.0f，损耗 %.0f%%，最优 %d kg（%.0f 元）',
    [FQ, FCurProfit, FWaste * 100, FBestQ, FBestProfit]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFreshForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaFreshForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaFreshForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaFreshForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
