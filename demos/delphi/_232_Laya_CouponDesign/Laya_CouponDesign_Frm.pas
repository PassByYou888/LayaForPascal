unit Laya_CouponDesign_Frm;
// ============================================================================
//  _232_Laya_CouponDesign - 优惠券面额/门槛设计：两个滑杆 + 增量毛利热力图
//
//  Why this demo exists: 券不是"越大越好"。面额抬转化，也直接啃毛利；门槛抬客单，
//  却也把犹豫的人挡在门外。运营每天在群里争的就是"20 减 5 还是 25 减 8"。
//  这台把两档参数做成滑杆：拖面额、拖门槛，(面额×门槛) 的增量毛利热力图当场重算，
//  预算约束下的最优点直接标出来，再和 laya 给的"保守/均衡/激进"对一对。
//
//  Command line: -selftest  跑到最优点 + 截图 + 退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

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
  PRICE = 199.0;             // 商品价
  COST = 98.0;               // 成本
  NBUYER = 10000;            // 月活买家
  P0 = 0.012;                // 无券转化率
  BUDGET = 30000.0;          // 券预算上限（元/月）
  FMIN = 5; FMAX = 60; FSTEP = 5;
  TMIN = 99; TMAX = 399; TSTEP = 10;
  NF = (FMAX - FMIN) div FSTEP + 1;     // 12
  NT = (TMAX - TMIN) div TSTEP + 1;     // 31
  HX0 = 118; HY0 = 64; HCW = 15; HCH = 14;   // 热力图网格：横=门槛 31 列，纵=面额 12 行
  SX0 = 118; SW = 465;                       // 滑杆宽度

type
  TLayaCouponForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnBestClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FFace, FThresh: Integer;         // 当前面额 / 门槛
    FGrid: array[0..NF - 1, 0..NT - 1] of Double;  // 增量毛利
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FState: TZ_JsonObject;
    FStates: TStringList;
    FRes: TLayaResult;
    FLayaPick: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnBest, btnReset, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure EvalCells;
    procedure EvalCurrent;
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
    function  Logit0: Double;
    function  ConvAt(const face, th: Integer): Double;
    function  IncGmAt(const face, th: Integer): Double;
    function  PxOfFace(const f: Integer): Integer;
    function  PxOfTh(const t: Integer): Integer;
    function  VerdictText: string;
    function  LocalKey: string;
  end;

var
  LayaCouponForm: TLayaCouponForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function MixCol(const c1, c2: TColor; const t: Double): TColor;
var
  r1, g1, b1, r2, g2, b2: Integer;
  k: Double;
begin
  k := Max(0.0, Min(1.0, t));
  r1 := c1 and $FF; g1 := (c1 shr 8) and $FF; b1 := (c1 shr 16) and $FF;
  r2 := c2 and $FF; g2 := (c2 shr 8) and $FF; b2 := (c2 shr 16) and $FF;
  Result := RGB(Round(r1 + (r2 - r1) * k), Round(g1 + (g2 - g1) * k), Round(b1 + (b2 - b1) * k));
end;

{ ---------------------------------------------------------------- 模型 --- }

function TLayaCouponForm.Logit0: Double;
begin
  Result := Ln(P0 / (1 - P0));
end;

function TLayaCouponForm.ConvAt(const face, th: Integer): Double;
var
  boost, pen, z: Double;
begin
  boost := 1.4 * Ln(1 + face / 14);
  if th > PRICE then pen := 1.6 * ((th - PRICE) / PRICE) else pen := 0;
  z := Logit0 + boost - pen;
  Result := 1 / (1 + Exp(-z));
end;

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

{ ------------------------------------------------------------------ 画 --- }

function TLayaCouponForm.PxOfFace(const f: Integer): Integer;
begin
  Result := HX0 + ((f - FMIN) div FSTEP) * HCW;
end;

function TLayaCouponForm.PxOfTh(const t: Integer): Integer;
begin
  Result := HY0 + ((t - TMIN) div TSTEP) * HCH;
end;

procedure TLayaCouponForm.Render;
var
  i, j, x, y: Integer;
  v, mx, mn: Double;
  col: TColor;
begin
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

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 11; Font.Color := CL_INK;
      TextOut(14, 8, '券档设计 —— 面额 × 门槛的增量毛利热力图');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 30, Format('商品 %.0f 元 / 成本 %.0f 元 / 月活 %.0f 人 / 无券转化 ', [PRICE, COST, NBUYER * 1.0]) +
        Format('%.1f', [P0 * 100]) + '%' + '；拖下面两条滑杆改档位，格子越绿越赚');

      // 网格：横轴 = 门槛（31 列），纵轴 = 面额（12 行）
      FramePx(FChart.Canvas, Rect(HX0 - 2, HY0 - 2, HX0 + NT * HCW + 2, HY0 + NF * HCH + 2), CL_GRID, 1);
      for i := 0 to NF - 1 do
        for j := 0 to NT - 1 do
          begin
            v := FGrid[i, j];
            if v >= 0 then col := MixCol($00F4F7F4, $003F7D3F, v / mx)
            else col := MixCol($00F8F2F2, $00A05050, v / mn);
            Brush.Color := col;
            x := HX0 + j * HCW;
            y := HY0 + i * HCH;
            FillRect(Rect(x, y, x + HCW - 1, y + HCH - 1));
          end;

      // 纵轴：面额
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      for i := 0 to NF - 1 do
        if (FMIN + i * FSTEP) mod 10 = 0 then
          TextOut(HX0 - 42, HY0 + i * HCH + 3, Format('%d', [FMIN + i * FSTEP]));
      TextOut(14, HY0 + (NF * HCH) div 2 - 10, '面额');
      // 横轴：门槛
      for j := 0 to NT - 1 do
        if j mod 5 = 0 then
          TextOut(HX0 + j * HCW - 8, HY0 + NF * HCH + 4, Format('%d', [TMIN + j * TSTEP]));
      TextOut(HX0 + NT * HCW - 14, HY0 + NF * HCH + 18, '门槛');

      // 最优格（绿框）
      x := HX0 + (FBestT - TMIN) div TSTEP * HCW;
      y := HY0 + (FBestF - FMIN) div FSTEP * HCH;
      Pen.Color := CL_GOOD; Pen.Width := 2;
      Rectangle(x, y, x + HCW, y + HCH);
      Pen.Width := 1;
      // 当前格（黑框）
      x := HX0 + (FThresh - TMIN) div TSTEP * HCW;
      y := HY0 + (FFace - FMIN) div FSTEP * HCH;
      Pen.Color := CL_INK; Pen.Width := 2;
      Rectangle(x - 1, y - 1, x + HCW + 1, y + HCH + 1);
      Pen.Width := 1;

      // 滑杆：面额
      y := 300;
      FramePx(FChart.Canvas, Rect(SX0, y - 4, SX0 + SW, y + 4), $00D0D5DB, 1);
      x := SX0 + Round((FFace - FMIN) / (FMAX - FMIN) * SW);
      Brush.Color := CL_ACC;
      FillRect(Rect(x - 5, y - 12, x + 5, y + 12));
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(SX0, y - 30, Format('面额 %d 元（%d–%d）', [FFace, FMIN, FMAX]));
      // 滑杆：门槛
      y := 356;
      FramePx(FChart.Canvas, Rect(SX0, y - 4, SX0 + SW, y + 4), $00D0D5DB, 1);
      x := SX0 + Round((FThresh - TMIN) / (TMAX - TMIN) * SW);
      Brush.Color := $00806040;
      FillRect(Rect(x - 5, y - 12, x + 5, y + 12));
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(SX0, y - 30, Format('门槛 %d 元（%d–%d，超 %.0f 元会凑单）', [FThresh, TMIN, TMAX, PRICE]));
      if FThresh > PRICE then
        begin
          Font.Size := 7; Font.Color := CL_ACC;
          TextOut(SX0 + SW - 150, y - 30, Format('凑单后客单约 %.0f 元', [PRICE + 0.5 * (FThresh - PRICE)]));
        end;

      // 左下：当前档结论
      FramePx(FChart.Canvas, Rect(12, 396, 420, 492), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_INK;
      TextOut(18, 402, Format('%.2f', [FConv * 100]) + '%' +
        Format('（%d 单），券花费 %.0f 元', [Round(FOrders), FBudgetUse]));
      TextOut(18, 422, Format('毛利 %.0f，增量 %.0f，单均 %.0f 元', [FGm, FIncGm, FUnitGm]));
      Font.Style := [fsBold]; Font.Color := CL_GOOD;
      TextOut(18, 444, VerdictText);
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(18, 468, Format('预算内最优：减%d/满%d，增量毛利 %.0f 元（绿框那格）', [FBestF, FBestT, IncGmAt(FBestF, FBestT)]));

      // 右下：面额 → 转化 / 单均毛利
      FramePx(FChart.Canvas, Rect(430, 396, PW - 12, 492), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(436, 400, '面额 → 转化（绿）/ 单均毛利（棕）');
      for i := 0 to NF - 1 do
        begin
          x := 444 + Round(i / (NF - 1) * 158);
          y := 476 - Round(ConvAt(FMIN + i * FSTEP, FThresh) / 0.14 * 60);
          if i = 0 then begin Pen.Color := CL_GOOD; MoveTo(x, y); end else LineTo(x, y);
        end;
      for i := 0 to NF - 1 do
        begin
          x := 444 + Round(i / (NF - 1) * 158);
          v := PRICE;
          if FThresh > PRICE then v := PRICE + 0.5 * (FThresh - PRICE);
          y := 476 - Round(Max(0, v - COST - (FMIN + i * FSTEP)) / 120 * 60);
          if i = 0 then begin Pen.Color := CL_ACC; MoveTo(x, y); end else LineTo(x, y);
        end;
      Pen.Color := CL_GRID; MoveTo(444, 476); LineTo(604, 476);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      TextOut(444, 480, '5 元');
      TextOut(590, 480, '60 元');

      // 口径
      FramePx(FChart.Canvas, Rect(12, 498, PW - 12, PH - 4), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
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

{ ---------------------------------------------------------------- 交互 --- }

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

procedure TLayaCouponForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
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
  Render; UpdateKpi;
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

{ --------------------------------------------------------------- service --- }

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
    { Connect only opens the channel; a dead service answers that too, so ping
      before we tell the user the model is available. }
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
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaCouponForm.btnAdviceClick(Sender: TObject);
var
  i: Integer;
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '不一致 → 以预算内增量毛利最大的那格为准。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaCouponForm.SaveStatsCsv;
var
  sl: TStringList;
  i, j: Integer;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaCouponForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaCouponForm.TimerTick(Sender: TObject);
begin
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaCouponForm.BuildUi;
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
      Caption := '券档设计 · 两个滑杆看增量毛利';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1010; Height := 20; AutoSize := False;
      Caption := '用途：运营群里每天争"20 减 5 还是 25 减 8"。面额抬转化也啃毛利，门槛抬客单也挡人，这台把两档参数放进一张热力图里，预算内的最优点直接标出来。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1010; Height := 20; AutoSize := False;
      Caption := '操作路径：① 拖面额滑杆看热力图当前格怎么移 → ② 拖门槛滑杆越过 199 看凑单效应 → ③ 看绿框（预算内最优）在哪 → ④ 点【取最优档】对齐 → ⑤ 点【让 laya 判】看模型给保守/均衡/激进哪一档';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1020; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1010; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 2; Width := 650; Height := 18; AutoSize := False;
      Caption := '增量毛利热力图与两档滑杆'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 10; Caption := '转化率'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 10; Caption := '订单数'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '券花费'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 62; Caption := '增量毛利'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 110; Caption := '本机最优档'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 282; Height := 40; AutoSize := False;
      WordWrap := True; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnBest := TButton.Create(Self);
  with btnBest do begin Parent := pnlRight; Left := 16; Top := 186; Width := 132; Height := 28; Caption := '取最优档'; OnClick := btnBestClick; Font.Size := 9; end;
  btnReset := TButton.Create(Self);
  with btnReset do begin Parent := pnlRight; Left := 154; Top := 186; Width := 132; Height := 28; Caption := '回到 20/199'; OnClick := btnResetClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 220; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 220; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 258; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给档位倾向，增量毛利与最优格由本机搜网格）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 344; Width := 282; Height := 224; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：单品 199 元、成本 98 元、月活 10000 人、无券转化 1.2%。' +
        '转化 p = logistic(z)，z = ln(p0/(1−p0)) + 1.4×ln(1+面额/14) − 1.6×max(0,门槛−199)/199。' +
        '门槛 > 199 时约一半人肯凑单，客单 = 199 + 0.5×(门槛−199)；否则客单 = 199。' +
        '单均毛利 = 客单 − 98 − 面额；增量毛利 = 本月毛利 − 无券基线毛利。' +
        '约束：券花费 ≤ 30000 元/月，单均毛利 > 5 元。' +
        '最优档 = 网格（12×31）里满足约束且增量毛利最大的那一格。' +
        '这台不算叠加券、会员券、退货率，那些要另做。';
    end;
end;

procedure TLayaCouponForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaCouponForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaCouponForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FFace := 20; FThresh := 199;
  FDragging := False; FSlider := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '券档设计 · 面额与门槛（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  EvalCells;
  FLog.Write_('step       : EvalCells ok');
  EvalCurrent;
  FLog.Write_('step       : EvalCurrent ok');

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

  LogLine(Format('start      : 减%d/满%d，转化 %.2f%%，%d 单，券花费 %.0f，增量毛利 %.0f；最优 减%d/满%d',
    [FFace, FThresh, FConv * 100, Round(FOrders), FBudgetUse, FIncGm, FBestF, FBestT]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCouponForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaCouponForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
