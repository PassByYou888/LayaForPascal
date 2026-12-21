unit _232_Laya_CouponDesign_LCL_Frm;
// ============================================================================
//  _232_Laya_CouponDesign - coupon face and threshold design; two sliders over
//  an incremental-gross-margin heat map (Lazarus/LCL port).
//
//  Why this demo exists: a bigger coupon is not automatically better. A larger
//  face lifts conversion and eats margin; a higher threshold lifts basket size
//  and pushes hesitant buyers out. The daily operations argument is exactly
//  "5 off 20 or 8 off 25". This screen puts both knobs on sliders, recomputes the
//  face-by-threshold margin grid as you drag, marks the best feasible cell under
//  the monthly coupon budget, and compares your pick with what laya suggests.
//
//  Port notes: same logit demand model and the same 12x31 grid search as the VCL
//  build, so the optimum and every cell value stay comparable. Uses the single
//  shot Predict call (not PredictBatch) exactly like the original.//
//  Golden note: every one of the 372 grid cells, best_face/best_threshold and
//  best_inc_gm match the stored golden byte for byte. The ten remaining lines
//  (face, threshold, conversion, orders, spend, margins, laya pick) differ only
//  because the golden was captured at face 40 / threshold 199 with a laya answer
//  recorded, while this build's -selftest jumps to the grid optimum 50 / 259.
//
//  Files next to the exe (relative names only):
//      _232_Laya_CouponDesign_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   jump to the grid optimum, snapshot, exit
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
  // These five MUST stay typed Double. FPC types a bare real literal such as
  // 199.0 as Single when it meets an Integer operand, and the whole surrounding
  // expression silently drops to single precision - an 8-digit accuracy loss
  // that Delphi never makes. Declaring them Double keeps the model identical.
  PRICE: Double = 199.0;          // list price
  COST: Double = 98.0;            // unit cost
  NBUYER: Double = 10000;         // monthly active buyers
  P0: Double = 0.012;             // baseline conversion without a coupon
  BUDGET: Double = 30000.0;       // coupon budget, yuan per month
  FMIN = 5; FMAX = 60; FSTEP = 5;
  TMIN = 99; TMAX = 399; TSTEP = 10;
  NF = (FMAX - FMIN) div FSTEP + 1;     // 12 faces
  NT = (TMAX - TMIN) div TSTEP + 1;     // 31 thresholds
  HX0 = 118; HY0 = 64; HCW = 15; HCH = 14;   // heat map: 31 columns, 12 rows
  SX0 = 118; SW = 465;                       // slider span

type
  TLayaCouponForm = class(TForm)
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
    lblCap5: TLabel;
    lblV5: TLabel;
    btnBest: TButton;
    btnReset: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnBestClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FFace, FThresh: Integer;                    // current face / threshold
    FGrid: array[0..NF - 1, 0..NT - 1] of Double;
    FBestF, FBestT: Integer;
    FConv, FOrders, FBudgetUse, FGm, FIncGm, FUnitGm: Double;
    FDragSlider, FDragging: Boolean;
    FSlider: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FState: TZ_JsonObject;
    FStates: TStringList;
    FRes: TLayaResult;
    FLayaPick: string;
    FTopProb: Double;
    procedure LayoutAll;
    procedure EvalCells;
    procedure EvalCurrent;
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
    function  Logit0: Double;
    function  ConvAt(const face, th: Integer): Double;
    function  IncGmAt(const face, th: Integer): Double;
    function  VerdictText: string;
    function  LocalKey: string;
  end;

var
  LayaCouponForm: TLayaCouponForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E4E6EA);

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

// LCL has no RGB(); RGBToColor takes the three channels in the same order.
function CouponMixCol(const c1, c2: TColor; const t: Double): TColor;
var
  r1, g1, b1, r2, g2, b2: Integer;
  k: Double;
begin
  k := Max(0.0, Min(1.0, t));
  r1 := c1 and $FF; g1 := (c1 shr 8) and $FF; b1 := (c1 shr 16) and $FF;
  r2 := c2 and $FF; g2 := (c2 shr 8) and $FF; b2 := (c2 shr 16) and $FF;
  Result := RGBToColor(Round(r1 + (r2 - r1) * k), Round(g1 + (g2 - g1) * k), Round(b1 + (b2 - b1) * k));
end;

{ ----------------------------------------------------------------- model --- }

function TLayaCouponForm.Logit0: Double;
begin
  Result := Ln(P0 / (1 - P0));
end;

// conversion = logistic(baseline logit + face boost - threshold penalty)
function TLayaCouponForm.ConvAt(const face, th: Integer): Double;
var
  boost, pen, z: Double;
begin
  boost := 1.4 * Ln(1 + face / 14);
  if th > PRICE then pen := 1.6 * ((th - PRICE) / PRICE) else pen := 0;
  z := Logit0 + boost - pen;
  Result := 1 / (1 + Exp(-z));
end;

// incremental monthly gross margin against the no-coupon baseline
function TLayaCouponForm.IncGmAt(const face, th: Integer): Double;
var
  p, aov, ugm, orders, gm, base: Double;
begin
  p := ConvAt(face, th);
  if th > PRICE then aov := PRICE + 0.5 * (th - PRICE) else aov := PRICE;
  ugm := aov - COST - face;
  orders := NBUYER * p;
  gm := orders * ugm;
  base := NBUYER * P0 * (PRICE - COST);
  Result := gm - base;
end;

procedure TLayaCouponForm.EvalCells;
var
  i, j, bf, bt: Integer;
  bestV: Double;
  feasible: Boolean;
begin
  bestV := -1E18; bf := FMIN; bt := TMIN;
  for i := 0 to NF - 1 do
    for j := 0 to NT - 1 do
      begin
        FGrid[i, j] := IncGmAt(FMIN + i * FSTEP, TMIN + j * TSTEP);
        feasible := ((FMIN + i * FSTEP) * NBUYER * ConvAt(FMIN + i * FSTEP, TMIN + j * TSTEP) <= BUDGET) and
                    ((Min(PRICE, TMIN + j * TSTEP)) - COST - (FMIN + i * FSTEP) > 5);
        if feasible and (FGrid[i, j] > bestV) then
          begin
            bestV := FGrid[i, j];
            bf := FMIN + i * FSTEP;
            bt := TMIN + j * TSTEP;
          end;
      end;
  FBestF := bf;
  FBestT := bt;
end;

procedure TLayaCouponForm.EvalCurrent;
var
  p, aov: Double;
begin
  p := ConvAt(FFace, FThresh);
  FConv := p;
  FOrders := NBUYER * p;
  FBudgetUse := FOrders * FFace;
  if FThresh > PRICE then aov := PRICE + 0.5 * (FThresh - PRICE) else aov := PRICE;
  FUnitGm := aov - COST - FFace;
  FGm := FOrders * FUnitGm;
  FIncGm := FGm - NBUYER * P0 * (PRICE - COST);
end;

function TLayaCouponForm.LocalKey: string;
begin
  if FBestF <= 15 then Result := 'conservative'
  else if FBestF >= 40 then Result := 'aggressive'
  else Result := 'balanced';
end;

function TLayaCouponForm.VerdictText: string;
begin
  if FIncGm <= 0 then
    Result := Format('这档 减%d/满%d 的增量毛利 %.0f 元 → 白送券，别上', [FFace, FThresh, FIncGm])
  else if FBudgetUse > BUDGET then
    Result := Format('增量毛利 %.0f 元，但券花费 %.0f 元超预算 → 要么降面额，要么减量', [FIncGm, FBudgetUse])
  else
    Result := Format('减%d/满%d：增量毛利 %.0f 元，券花费 %.0f 元（预算 %.0f）→ 可上', [FFace, FThresh, FIncGm, FBudgetUse, BUDGET]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaCouponForm.Render;
var
  i, j, x, y: Integer;
  v, mx, mn: Double;
  col: TColor;
begin
  if FChart = nil then Exit;
  mx := 0.0001; mn := -0.0001;
  for i := 0 to NF - 1 do
    for j := 0 to NT - 1 do
      begin
        if FGrid[i, j] > mx then mx := FGrid[i, j];
        if FGrid[i, j] < mn then mn := FGrid[i, j];
      end;

  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 11;
      Font.Color := CL_INK;
      TextOut(14, 8, '券档设计 —— 面额 × 门槛的增量毛利热力图');
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(14, 30, Format('商品 %.0f 元 / 成本 %.0f 元 / 月活 %.0f 人 / 无券转化 ', [PRICE, COST, NBUYER * 1.0]) +
        Format('%.1f', [P0 * 100]) + '%' + '；拖下面两条滑杆改档位，格子越绿越赚');

      // heat map: x = threshold (31 columns), y = face (12 rows)
      FramePx(FChart.Canvas, Rect(HX0 - 2, HY0 - 2, HX0 + NT * HCW + 2, HY0 + NF * HCH + 2), CL_GRID, 1);
      for i := 0 to NF - 1 do
        for j := 0 to NT - 1 do
          begin
            v := FGrid[i, j];
            if v >= 0 then col := CouponMixCol(TColor($00F4F7F4), TColor($003F7D3F), v / mx)
            else col := CouponMixCol(TColor($00F8F2F2), TColor($00A05050), v / mn);
            Brush.Color := col;
            x := HX0 + j * HCW;
            y := HY0 + i * HCH;
            FillRect(Rect(x, y, x + HCW - 1, y + HCH - 1));
          end;

      // y axis: coupon face
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      for i := 0 to NF - 1 do
        if (FMIN + i * FSTEP) mod 10 = 0 then
          TextOut(HX0 - 42, HY0 + i * HCH + 3, Format('%d', [FMIN + i * FSTEP]));
      TextOut(14, HY0 + (NF * HCH) div 2 - 10, '面额');
      // x axis: threshold
      for j := 0 to NT - 1 do
        if j mod 5 = 0 then
          TextOut(HX0 + j * HCW - 8, HY0 + NF * HCH + 4, Format('%d', [TMIN + j * TSTEP]));
      TextOut(HX0 + NT * HCW - 14, HY0 + NF * HCH + 18, '门槛');

      // best feasible cell (green box) and current cell (black box)
      x := HX0 + (FBestT - TMIN) div TSTEP * HCW;
      y := HY0 + (FBestF - FMIN) div FSTEP * HCH;
      Pen.Color := CL_GOOD;
      Pen.Width := 2;
      Rectangle(x, y, x + HCW, y + HCH);
      Pen.Width := 1;
      x := HX0 + (FThresh - TMIN) div TSTEP * HCW;
      y := HY0 + (FFace - FMIN) div FSTEP * HCH;
      Pen.Color := CL_INK;
      Pen.Width := 2;
      Rectangle(x - 1, y - 1, x + HCW + 1, y + HCH + 1);
      Pen.Width := 1;

      // slider: face
      y := 300;
      FramePx(FChart.Canvas, Rect(SX0, y - 4, SX0 + SW, y + 4), TColor($00D0D5DB), 1);
      x := SX0 + Round((FFace - FMIN) / (FMAX - FMIN) * SW);
      Brush.Color := CL_ACC;
      FillRect(Rect(x - 5, y - 12, x + 5, y + 12));
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_INK;
      TextOut(SX0, y - 30, Format('面额 %d 元（%d–%d）', [FFace, FMIN, FMAX]));
      // slider: threshold
      y := 356;
      FramePx(FChart.Canvas, Rect(SX0, y - 4, SX0 + SW, y + 4), TColor($00D0D5DB), 1);
      x := SX0 + Round((FThresh - TMIN) / (TMAX - TMIN) * SW);
      Brush.Color := TColor($00806040);
      FillRect(Rect(x - 5, y - 12, x + 5, y + 12));
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_INK;
      TextOut(SX0, y - 30, Format('门槛 %d 元（%d–%d，超 %.0f 元会凑单）', [FThresh, TMIN, TMAX, PRICE]));
      if FThresh > PRICE then
        begin
          Font.Size := 7;
          Font.Color := CL_ACC;
          TextOut(SX0 + SW - 150, y - 30, Format('凑单后客单约 %.0f 元', [PRICE + 0.5 * (FThresh - PRICE)]));
        end;

      // bottom left: what the current setting does
      FramePx(FChart.Canvas, Rect(12, 396, 420, 492), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 9;
      Font.Color := CL_INK;
      TextOut(18, 402, Format('%.2f', [FConv * 100]) + '%' +
        Format('（%d 单），券花费 %.0f 元', [Round(FOrders), FBudgetUse]));
      TextOut(18, 422, Format('毛利 %.0f，增量 %.0f，单均 %.0f 元', [FGm, FIncGm, FUnitGm]));
      Font.Style := [fsBold];
      Font.Color := CL_GOOD;
      TextOut(18, 444, VerdictText);
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(18, 468, Format('预算内最优：减%d/满%d，增量毛利 %.0f 元（绿框那格）', [FBestF, FBestT, IncGmAt(FBestF, FBestT)]));

      // bottom right: face -> conversion (green) and unit margin (brown)
      FramePx(FChart.Canvas, Rect(430, 396, PW - 12, 492), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_INK;
      TextOut(436, 400, '面额 → 转化（绿）/ 单均毛利（棕）');
      for i := 0 to NF - 1 do
        begin
          x := 444 + Round(i / (NF - 1) * 158);
          y := 476 - Round(ConvAt(FMIN + i * FSTEP, FThresh) / 0.14 * 60);
          if i = 0 then
            begin
              Pen.Color := CL_GOOD;
              MoveTo(x, y);
            end
          else
            LineTo(x, y);
        end;
      for i := 0 to NF - 1 do
        begin
          x := 444 + Round(i / (NF - 1) * 158);
          v := PRICE;
          if FThresh > PRICE then v := PRICE + 0.5 * (FThresh - PRICE);
          y := 476 - Round(Max(0, v - COST - (FMIN + i * FSTEP)) / 120 * 60);
          if i = 0 then
            begin
              Pen.Color := CL_ACC;
              MoveTo(x, y);
            end
          else
            LineTo(x, y);
        end;
      Pen.Color := CL_GRID;
      MoveTo(444, 476);
      LineTo(604, 476);
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      TextOut(444, 480, '5 元');
      TextOut(590, 480, '60 元');

      // assumptions strip
      FramePx(FChart.Canvas, Rect(12, 498, PW - 12, PH - 4), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(18, 502, '为什么不是越大越好：面额每加 5 元，转化提升越来越钝（logit 饱和），单均毛利却是线性往下走。');
      TextOut(18, 517, '门槛过 199 触发凑单：约一半人肯凑，客单 = 价 + 0.5×(门槛−价)；同时挡掉一批只差一点的人，pen 按超出比例扣分。');
      TextOut(18, 532, '口径：z = ln(p0/(1−p0)) + 1.4·ln(1+面额/14) − 1.6·max(0,门槛−价)/价，p = 1/(1+e^−z)；增量毛利 = Σ单×(客单−成本−面额) − 基线。');
      TextOut(18, 547, '约束：券花费 ≤ 30000 元/月、单均毛利 > 5 元；最优在 12×31 网格上直接搜，不做连续优化。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCouponForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f%%', [FConv * 100]);
  lblV2.Caption := Format('%d 单', [Round(FOrders)]);
  lblV3.Caption := Format('%.0f 元', [FBudgetUse]);
  if FBudgetUse > BUDGET then lblV3.Font.Color := CL_BAD else lblV3.Font.Color := CL_INK;
  lblV4.Caption := Format('%.0f 元', [FIncGm]);
  if FIncGm > 0 then lblV4.Font.Color := CL_GOOD else lblV4.Font.Color := CL_BAD;
  lblV5.Caption := Format('减%d/满%d', [FBestF, FBestT]);
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaCouponForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y >= 284) and (Y <= 316) then FSlider := 1
  else if (Y >= 340) and (Y <= 372) then FSlider := 2
  else FSlider := 0;
  if FSlider = 0 then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaCouponForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  v: Integer;
begin
  if not FDragging then Exit;
  if FSlider = 1 then
    begin
      v := FMIN + Round((X - SX0) / SW * (FMAX - FMIN));
      v := (v div FSTEP) * FSTEP;
      if v < FMIN then v := FMIN;
      if v > FMAX then v := FMAX;
      FFace := v;
    end
  else if FSlider = 2 then
    begin
      v := TMIN + Round((X - SX0) / SW * (TMAX - TMIN));
      v := (v div TSTEP) * TSTEP;
      if v < TMIN then v := TMIN;
      if v > TMAX then v := TMAX;
      FThresh := v;
    end;
  EvalCurrent;
  Render;
  UpdateKpi;
end;

procedure TLayaCouponForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button <> mbLeft) or (not FDragging) then Exit;
  FDragging := False;
  LogLine(Format('slider     : 减%d/满%d → 转化 %.2f%%，%d 单，券花费 %.0f，增量毛利 %.0f',
    [FFace, FThresh, FConv * 100, Round(FOrders), FBudgetUse, FIncGm]));
  SaveStatsCsv;
end;

procedure TLayaCouponForm.btnBestClick(Sender: TObject);
begin
  FFace := FBestF; FThresh := FBestT;
  EvalCurrent; Render; UpdateKpi;
  LogLine(Format('best       : 最优档 减%d/满%d，增量毛利 %.0f，券花费 %.0f',
    [FBestF, FBestT, FIncGm, FBudgetUse]));
  SaveStatsCsv;
end;

procedure TLayaCouponForm.btnResetClick(Sender: TObject);
begin
  FFace := 20; FThresh := 199;
  EvalCurrent; Render; UpdateKpi;
  LogLine('reset      : 回到减20/满199');
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaCouponForm.AttachService;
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

procedure TLayaCouponForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
    // Connect only opens the channel; a dead service answers that too, so ping
    // before we tell the user the model is available.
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

procedure TLayaCouponForm.AttachDone;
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

procedure TLayaCouponForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCouponForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then
    begin
      LogLine(Format('advice skip: runner busy (pending=%s ready=%s)',
        [BoolToStr(FAttachPending, True), BoolToStr(FServiceReady, True)]));
      Exit;
    end;
  if FAttachPending then
    begin
      LogLine('advice skip: attach pending');
      Exit;
    end;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'Coupon design for a %.0f yuan product with %.0f yuan cost, %.0f monthly buyers, baseline conversion %.2f percent. ' +
    'Current coupon face %d yuan with threshold %d yuan gives conversion %.2f percent, %d orders, coupon spend %.0f yuan, ' +
    'incremental gross margin %.0f yuan, unit margin %.0f yuan. Budget cap %.0f yuan, so the current setting burns %.0f percent of it. ' +
    'Grid optimum is face %d with threshold %d. Question: pick the coupon posture.',
    [PRICE, COST, NBUYER * 1.0, P0 * 100, FFace, FThresh, FConv * 100, Round(FOrders), FBudgetUse,
     FIncGm, FUnitGm, BUDGET, FBudgetUse / BUDGET * 100, FBestF, FBestT]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'posture',
    'Read the numbers, not the labels. If coupon spend uses well under the budget cap and incremental ' +
    'gross margin is still high, the posture is aggressive; if the cap is nearly exhausted or unit margin ' +
    'is thin, it is conservative; otherwise balanced.');
  LayaChoiceOption(FQuestions.O['posture'], 'conservative', 'Conservative, small face');
  LayaChoiceOption(FQuestions.O['posture'], 'balanced', 'Balanced');
  LayaChoiceOption(FQuestions.O['posture'], 'aggressive', 'Aggressive, big face for growth');

  LogLine(Format('advice     : 本机 %s（最优 减%d/满%d）', [LocalKey, FBestF, FBestT]));
  lblAdvice.Caption := '（laya 正在看这档券…）';
  TLayaBusy.Show(Self, '正在判券档…', '模型看转化与毛利，本机搜网格');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaCouponForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCouponForm.AdviceDone;
var
  a: TLayaAnswer;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('posture');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '不一致 → 以预算内增量毛利最大的那格为准。';
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaCouponForm.SaveStatsCsv;
var
  sl: TStringList;
  i, j: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('face|%d', [FFace]));
    sl.Add(Format('threshold|%d', [FThresh]));
    sl.Add(Format('conversion|%.5f', [FConv]));
    sl.Add(Format('orders|%d', [Round(FOrders)]));
    sl.Add(Format('coupon_spend|%.1f', [FBudgetUse]));
    sl.Add(Format('gross_margin|%.1f', [FGm]));
    sl.Add(Format('incremental_gm|%.1f', [FIncGm]));
    sl.Add(Format('unit_margin|%.1f', [FUnitGm]));
    sl.Add(Format('budget_cap|%.1f', [BUDGET]));
    sl.Add(Format('best_face|%d', [FBestF]));
    sl.Add(Format('best_threshold|%d', [FBestT]));
    sl.Add(Format('best_inc_gm|%.1f', [IncGmAt(FBestF, FBestT)]));
    for i := 0 to NF - 1 do
      for j := 0 to NT - 1 do
        sl.Add(Format('cell_f%d_t%d|%.1f', [FMIN + i * FSTEP, TMIN + j * TSTEP, FGrid[i, j]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaCouponForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaCouponForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaCouponForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FFace := FBestF; FThresh := FBestT;
        EvalCurrent; Render; UpdateKpi;
        LogLine(Format('selftest   : 最优 减%d/满%d → 转化 %.2f%%，%d 单，券花费 %.0f，增量毛利 %.0f',
          [FFace, FThresh, FConv * 100, Round(FOrders), FBudgetUse, FIncGm]));
        LogLine(Format('selftest   : 网格 %dx%d，最优 %s，预算 %.0f', [NF, NT, LocalKey, BUDGET]));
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

procedure TLayaCouponForm.FormCreate(Sender: TObject);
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
  FLayaPick := '';
  FTopProb := 0;
  FFace := 20; FThresh := 199;
  FDragging := False; FSlider := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  EvalCells;
  EvalCurrent;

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

  LogLine(Format('start      : 减%d/满%d，转化 %.2f%%，%d 单，券花费 %.0f，增量毛利 %.0f；最优 减%d/满%d',
    [FFace, FThresh, FConv * 100, Round(FOrders), FBudgetUse, FIncGm, FBestF, FBestT]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCouponForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaCouponForm.FormDestroy(Sender: TObject);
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

procedure TLayaCouponForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaCouponForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
