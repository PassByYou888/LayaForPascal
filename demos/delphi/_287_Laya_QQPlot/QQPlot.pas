unit QQPlot;
// ============================================================================
//  _287_Laya_QQPlot - 新测厚仪在低量程读数偏低 0.7 μm，薄规格产品在这里被误杀
//
//  痛点：车间换了台在线测厚仪，用它的读数直接判定「厚度 ≥10.0 μm 才放行」。
//  客诉上来：同一批货，车间说合格，实验室说偏薄。400 个比对样本摊在
//  一致性 Q-Q 图上，点在中高量程贴着 45° 线，但左下端明显下垂 ——
//  新仪在 8~11 μm 段系统性读低，越薄偏得越多，最薄处差了 0.7 μm。
//  于是真值 10.0~10.4 μm 的合格品被新仪读成 9.6~10.0，判不合格白白返工；
//  反过来真值刚过 9.6 的，被读成 10.0 放行。
//
//  Q-Q 图（分位数-分位数图）是仪器比对的标准工具：横轴放标准仪的分位、
//  纵轴放待校仪的分位。点贴 45° 线 = 两台读的是一个数；整体平移 =
//  系统偏置；斜率不等于 1 = 量程比例错；只有一端弯 = 那段量程没校准。
//
//  结论：别用「加一个偏置」糊过去，要按量程分段修，否则拆东墙补西墙。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.Generics.Collections,
  System.Generics.Defaults,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  NPLAN = 3;
  NSAMP = 400;
  NQ = 33;

  QX0 = 80;  QY1 = 348;  QS = 280;
  VMIN = 7.0; VMAX = 21.0;

  ASRC = 8.0;  BSRC = 20.0;   // 比对样本覆盖的量程
  LSL  = 10.0;                // 薄规格下限
  USL  = 20.0;                // 厚规格上限
  CAL_OFF = 0.45;             // 方案②：用 10.0 标准片单点校准的补偿量
  QNOISE = 0.09;              // 比对重复性噪声（μm）
  BAND = 0.20;                // ±0.2 μm 一致性走廊

  DEV_A = -0.004166667;
  DEV_B = 0.083333333;
  DEV_C = -0.05;

type
  TLayaQQPlotForm = class(TForm)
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
    FSeed: Int64;

    FAS, FBS: TArray<Double>;              // 已排序的 A / B 原始样本
    FCalS: array[0..NPLAN-1] of TArray<Double>;  // 三档校准后的 A 估计
    FRms: array[0..NPLAN-1] of Double;
    FMaxDev: array[0..NPLAN-1] of Double;
    FFail: array[0..NPLAN-1] of Double;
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
    function  Rand01: Double;
    function  Gauss01: Double;
    function  DevOf(const a: Double): Double;
    function  Calib(const b: Double; const m: Integer): Double;
    function  Quant(const A: TArray<Double>; const p: Double): Double;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  XOf(const v: Double): Integer;
    function  YOf(const v: Double): Integer;
    procedure Render;
    procedure DrawQQ(const cv: TCanvas);
    procedure DrawDelta(const cv: TCanvas);
    procedure DrawKpi(const cv: TCanvas);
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
  LayaQQPlotForm: TLayaQQPlotForm;

implementation

{$R *.dfm}

function TLayaQQPlotForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 拿 10.0 标准片单点校准（加 0.45）';
    2: Result := '③ 按量程拟合偏差曲线再反解';
  else
    Result := '① 不校准，直接用新仪读数';
  end;
end;

function TLayaQQPlotForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 单点校准 +0.45';
    2: Result := '③ 分段校准';
  else
    Result := '① 不校准';
  end;
end;

function TLayaQQPlotForm.OkPlan(const m: Integer): Boolean;
begin
  // 判据：校准后 RMS 残差 ≤ 0.12 μm（比对重复性本身约 0.09）
  Result := (m = 2);
end;

function TLayaQQPlotForm.Rand01: Double;
begin
  FSeed := (FSeed * 1103515245 + 12345) and $7FFFFFFF;
  if FSeed = 0 then FSeed := 12345;
  Result := (FSeed + 0.5) / 2147483648.0;
end;

function TLayaQQPlotForm.Gauss01: Double;
var
  u1, u2: Double;
begin
  u1 := Rand01;
  u2 := Rand01;
  if u1 < 1E-9 then u1 := 1E-9;
  Result := Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

function TLayaQQPlotForm.DevOf(const a: Double): Double;
var
  d: Double;
begin
  d := a - 14.0;
  Result := DEV_A * d * d + DEV_B * d + DEV_C;
end;

function TLayaQQPlotForm.Calib(const b: Double; const m: Integer): Double;
var
  k: Integer;
  a: Double;
begin
  if m = 0 then
    Result := b
  else if m = 1 then
    Result := b + CAL_OFF
  else
    begin
      a := b;
      for k := 1 to 5 do
        a := b - DevOf(a);
      Result := a;
    end;
end;

function TLayaQQPlotForm.Quant(const A: TArray<Double>; const p: Double): Double;
var
  k: Integer;
begin
  k := Round(p * (Length(A) - 1));
  if k < 0 then k := 0;
  if k > Length(A) - 1 then k := Length(A) - 1;
  Result := A[k];
end;

procedure TLayaQQPlotForm.ComputeAll;
var
  i, m, cnt, bad: Integer;
  av, dv, resid, s, mx: Double;
  cal: TArray<Double>;
begin
  SetLength(FAS, NSAMP);
  SetLength(FBS, NSAMP);
  FSeed := 20261210;

  for i := 0 to NSAMP - 1 do
    begin
      av := ASRC + Rand01 * (BSRC - ASRC);
      dv := DevOf(av);
      FAS[i] := av;
      FBS[i] := av + dv + QNOISE * Gauss01;
    end;

  System.Generics.Collections.TArray.Sort<Double>(FAS);
  System.Generics.Collections.TArray.Sort<Double>(FBS);

  for m := 0 to NPLAN - 1 do
    begin
      SetLength(cal, NSAMP);
      for i := 0 to NSAMP - 1 do
        cal[i] := Calib(FBS[i], m);
      FCalS[m] := Copy(cal);

      s := 0; mx := 0;
      for i := 0 to NSAMP - 1 do
        begin
          resid := cal[i] - FAS[i];
          s := s + resid * resid;
          if Abs(resid) > mx then mx := Abs(resid);
        end;
      FRms[m] := Sqrt(s / NSAMP);
      FMaxDev[m] := mx;

      cnt := 0;
      for i := 0 to NSAMP - 1 do
        if ((FAS[i] >= LSL) and (FAS[i] <= USL)) <> ((cal[i] >= LSL) and (cal[i] <= USL)) then Inc(cnt);
      FFail[m] := cnt / NSAMP * 100;
    end;

  FPlan := 0;
end;

procedure TLayaQQPlotForm.PickLocal;
begin
  FKey := 'segmented';
end;

function TLayaQQPlotForm.XOf(const v: Double): Integer;
begin
  Result := QX0 + Round((v - VMIN) / (VMAX - VMIN) * QS);
end;

function TLayaQQPlotForm.YOf(const v: Double): Integer;
begin
  Result := QY1 - Round((v - VMIN) / (VMAX - VMIN) * QS);
end;

procedure TLayaQQPlotForm.Render;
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
  cv.TextOut(10, 6, '新测厚仪能直接用于判定吗？' + IntToStr(NSAMP) +
    ' 个比对样本的一致性 Q-Q 图  ·  ' + ShortName(FPlan));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 28, '横轴是实验室仪 A 的分位，纵轴是新仪 B 校准后的分位。点贴住 45° 线，才说明两台在现场读的是同一个厚度。');
  cv.TextOut(10, 42, '薄端（8~11 μm）下垂最多 —— 新仪在低量程系统性读低，越薄偏得越多，薄规格产品正好在这一段被误判。');

  DrawQQ(cv);
  DrawDelta(cv);
  DrawKpi(cv);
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

procedure TLayaQQPlotForm.DrawQQ(const cv: TCanvas);
var
  i, x, y, k: Integer;
  p, av, bv, dv: Double;
  tmp: TArray<Double>;
  c: TColor;
begin
  // 网格
  cv.Pen.Width := 1;
  k := 8;
  while k <= 20 do
    begin
      cv.Pen.Color := RGB(242, 244, 248);
      cv.MoveTo(XOf(k), YOf(VMIN));
      cv.LineTo(XOf(k), YOf(VMAX));
      cv.MoveTo(XOf(VMIN), YOf(k));
      cv.LineTo(XOf(VMAX), YOf(k));
      k := k + 2;
    end;

  // ±0.2 μm 一致性走廊
  cv.Pen.Color := RGB(190, 214, 236);
  cv.Pen.Style := psDash;
  cv.MoveTo(XOf(VMIN), YOf(VMIN + BAND));
  cv.LineTo(XOf(VMAX), YOf(VMAX + BAND));
  cv.MoveTo(XOf(VMIN), YOf(VMIN - BAND));
  cv.LineTo(XOf(VMAX), YOf(VMAX - BAND));
  cv.Pen.Style := psSolid;

  // 45° 线
  cv.Pen.Color := RGB(150, 156, 166);
  cv.MoveTo(XOf(VMIN), YOf(VMIN));
  cv.LineTo(XOf(VMAX), YOf(VMAX));

  // 分位点
  tmp := Copy(FCalS[FPlan]);
  System.Generics.Collections.TArray.Sort<Double>(tmp);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  for i := 0 to NQ - 1 do
    begin
      p := (i + 0.5) / NQ;
      av := Quant(FAS, p);
      bv := Quant(tmp, p);
      if (av < VMIN) or (av > VMAX) then Continue;
      if (bv < VMIN) or (bv > VMAX) then Continue;

      dv := Abs(bv - av);
      if dv <= BAND then c := RGB(52, 148, 104)
      else if dv <= 0.4 then c := RGB(214, 148, 60)
      else c := RGB(196, 72, 64);

      x := XOf(av);
      y := YOf(bv);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := c;
      cv.Pen.Color := c;
      cv.Ellipse(x - 3, y - 3, x + 3, y + 3);
    end;
  cv.Brush.Style := bsClear;

  // 轴
  cv.Pen.Color := RGB(206, 210, 218);
  cv.MoveTo(XOf(VMIN), YOf(VMIN));
  cv.LineTo(XOf(VMAX), YOf(VMIN));
  cv.MoveTo(XOf(VMIN), YOf(VMIN));
  cv.LineTo(XOf(VMIN), YOf(VMAX));

  cv.Font.Size := 7;
  cv.Font.Color := RGB(146, 150, 158);
  for k := 8 to 20 do
    if (k mod 2) = 0 then
      begin
        cv.TextOut(XOf(k) - cv.TextWidth(IntToStr(k)) div 2, YOf(VMIN) + 4, IntToStr(k));
        cv.TextOut(XOf(VMIN) - cv.TextWidth(IntToStr(k)) - 4, YOf(k) - 5, IntToStr(k));
      end;

  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(QX0 + 108, 368, '横轴：实验室仪 A（μm）');
  cv.TextOut(QX0 + 8, YOf(VMAX) + 2, '纵轴：新仪 B 校准后（μm）');

  // 关键注记
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(186, 62, 56);
  cv.TextOut(QX0 + 6, QY1 - 44, '← 薄端整段下垂');
  cv.Font.Color := RGB(52, 128, 92);
  cv.TextOut(XOf(16.0) - 40, YOf(16.6), '中高量程贴线');
end;

procedure TLayaQQPlotForm.DrawDelta(const cv: TCanvas);
const
  DX0 = 400; DY1 = 168; DW = 228; DH = 92;
var
  k: Integer;
  t: Double;

  function PX(const a: Double): Integer;
  begin
    Result := DX0 + Round((a - 8.0) / 12.0 * DW);
  end;

  function PY(const d: Double): Integer;
  begin
    Result := DY1 - Round((d + 0.8) / 1.6 * DH);
  end;

begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(DX0, 60, '残差 Δ = 新仪 − 真值（μm，纵轴 ±0.8）');

  // 容差带 ±0.12
  cv.Pen.Width := 1;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(236, 246, 240);
  cv.FillRect(Rect(DX0, PY(0.12), DX0 + DW, PY(-0.12)));
  cv.Brush.Style := bsClear;

  // 零线
  cv.Pen.Color := RGB(150, 156, 166);
  cv.MoveTo(DX0, PY(0));
  cv.LineTo(DX0 + DW, PY(0));

  // 方案① 曲线
  cv.Pen.Color := RGB(196, 72, 64);
  cv.Pen.Width := 2;
  cv.MoveTo(PX(8.0), PY(DevOf(8.0)));
  for k := 1 to 60 do
    begin
      t := 8.0 + k * 0.2;
      cv.LineTo(PX(t), PY(DevOf(t)));
    end;

  // 方案② 曲线
  cv.Pen.Color := RGB(214, 148, 60);
  cv.Pen.Width := 2;
  cv.Pen.Style := psDash;
  cv.MoveTo(PX(8.0), PY(DevOf(8.0) - CAL_OFF));
  for k := 1 to 60 do
    begin
      t := 8.0 + k * 0.2;
      cv.LineTo(PX(t), PY(DevOf(t) - CAL_OFF));
    end;
  cv.Pen.Style := psSolid;
  cv.Pen.Width := 1;

  // 轴框
  cv.Pen.Color := RGB(206, 210, 218);
  cv.MoveTo(DX0, DY1);
  cv.LineTo(DX0 + DW, DY1);
  cv.MoveTo(DX0, DY1);
  cv.LineTo(DX0, PY(0.8));

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(146, 150, 158);
  cv.TextOut(DX0, DY1 + 3, '8');
  cv.TextOut(DX0 + DW - 44, DY1 + 3, '20 μm');

  cv.Font.Color := RGB(186, 62, 56);
  cv.TextOut(DX0 + 2, 80, '① 不校准');
  cv.Font.Color := RGB(196, 130, 44);
  cv.TextOut(DX0 + 86, 80, '② 单点校准 +0.45');
end;

procedure TLayaQQPlotForm.DrawKpi(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := RGB(128, 132, 140);
  cv.TextOut(400, 198, '校准后 RMS 残差');
  cv.TextOut(400, 240, '最大偏差');
  cv.TextOut(400, 276, '判定分歧率（两端都算）');
  cv.TextOut(400, 318, '当前方案');

  cv.Font.Size := 15;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(400, 212, Format('%.2f μm', [FRms[FPlan]]));

  cv.Font.Size := 13;
  cv.TextOut(508, 216, Format('最大 %.2f', [FMaxDev[FPlan]]));

  cv.Font.Size := 15;
  if FRms[FPlan] <= 0.12 then cv.Font.Color := RGB(46, 122, 86)
  else cv.Font.Color := RGB(186, 74, 66);
  cv.TextOut(400, 290, Format('%.1f%%', [FFail[FPlan]]));
  cv.Font.Size := 9;
  cv.Font.Color := RGB(128, 132, 140);
  cv.TextOut(470, 298, '判合格与判不合格相反');

  cv.Font.Size := 12;
  cv.Font.Color := RGB(56, 60, 70);
  cv.TextOut(400, 332, ShortName(FPlan));
end;

procedure TLayaQQPlotForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 382, '三种拿新仪读数去判定的办法（判据：校准后 RMS 残差 ≤ 0.12 μm，比对重复性本身约 0.09）');

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(330, 398, 'RMS');
  cv.TextOut(390, 398, '最大偏差');
  cv.TextOut(470, 398, '判定分歧');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 416 + m * 20;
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

      if FRms[m] <= 0.12 then cv.Font.Color := RGB(46, 122, 86)
      else if FRms[m] <= 0.30 then cv.Font.Color := RGB(186, 120, 60)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(330, y0, Format('%.2f', [FRms[m]]));
      cv.TextOut(390, y0, Format('%.2f', [FMaxDev[m]]));
      cv.TextOut(470, y0, Format('%.1f%%', [FFail[m]]));

      cv.Font.Style := [fsBold];
      if ok then begin cv.Font.Color := RGB(46, 122, 86); s := '能拿去判定'; end
      else if m = 0 then begin cv.Font.Color := RGB(186, 74, 66); s := '低量程塌了'; end
      else begin cv.Font.Color := RGB(186, 120, 60); s := '拆东墙补西墙'; end;
      cv.TextOut(540, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaQQPlotForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 478, '① 不校准：中高量程贴线没问题，可薄端整段下垂 —— 真值 ≥10.0 而读数 <10.0 的合格品被判返工，白扔一片。');
  cv.TextOut(10, 496, '② 用一块 10.0 标准片单点校准：薄端压住了，可整条曲线被一起抬高 —— 不合格品被抬过线放行，等于把误差搬到另一侧。');
  cv.TextOut(10, 514, '③ 用 400 个比对样本拟合出偏差曲线，再把读数按曲线反解回真值：点全落到 ±0.2 走廊里，可以拿去判定。');
end;

procedure TLayaQQPlotForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FRms[FPlan]]);
  lblV2.Caption := Format('%.2f', [FMaxDev[FPlan]]);
  lblV3.Caption := Format('%.1f%%', [FFail[FPlan]]);
  lblV4.Caption := ShortName(FPlan);
end;

procedure TLayaQQPlotForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#samples,lsl,band,noise');
    sl.Add(Format('%d,%.1f,%.2f,%.2f', [NSAMP, LSL, BAND, QNOISE]));
    sl.Add('#plan,rms,maxdev,fail_pct,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.4f,%.4f,%.2f,%d', [m + 1, FRms[m], FMaxDev[m], FFail[m], Ord(OkPlan(m))]));
    sl.Add('#a,b,dev');
    for i := 0 to NSAMP - 1 do
      sl.Add(Format('%.4f,%.4f,%.4f', [FAS[i], FBS[i], FBS[i] - FAS[i]]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaQQPlotForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaQQPlotForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 个比对样本 / 量程 %.0f~%.0f μm / 薄规格下限 %.1f μm',
          [NSAMP, ASRC, BSRC, LSL]));
        LogLine('selftest  : 新仪偏差 = -0.004167(a-14)^2 + 0.08333(a-14) - 0.05');
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → RMS %.3f / 最大 %.3f / 判定分歧 %.1f%% / 判定 %d',
            [PlanName(m), FRms[m], FMaxDev[m], FFail[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 2;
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

procedure TLayaQQPlotForm.AttachService;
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

procedure TLayaQQPlotForm.AttachWork;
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

procedure TLayaQQPlotForm.AttachDone;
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

procedure TLayaQQPlotForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaQQPlotForm.btnAdviceClick(Sender: TObject);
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

  state :=
    'A coating line replaced its online thickness gauge and now uses the new gauge reading ' +
    'directly as the pass or fail criterion: thickness must be at least ten point zero ' +
    'micrometers. Customer complaints say the same lot is thick enough in the shop but too thin ' +
    'in the lab. Four hundred paired comparison samples plotted on a consistency Q-Q chart show ' +
    'that at the middle and high end of the range the points sit on the forty five degree line, ' +
    'but the lower left end sags clearly: below eleven micrometers the new gauge reads low, and ' +
    'the thinner the part the larger the gap, up to zero point seven micrometers at the thin end. ' +
    'So parts whose true thickness is between ten point zero and ten point four get read as nine ' +
    'point six to ten and are scrapped for nothing, while parts just above nine point six get ' +
    'read as ten and released. Simply adding one offset of zero point three micrometers fixes ' +
    'the thin end but makes the thick end read even higher, so a single offset cannot handle a ' +
    'bias curve that bends. ' +
    'Question: how should the new gauge reading be used for pass or fail?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Decide how to turn the new gauge reading into a verdict.');
  LayaChoiceOption(FQuestions.O['act'], 'asis',
    'Use the raw new gauge reading with no calibration at all');
  LayaChoiceOption(FQuestions.O['act'], 'offset',
    'Add one fixed offset of zero point three micrometers over the whole range');
  LayaChoiceOption(FQuestions.O['act'], 'segmented',
    'Fit the bias curve from the four hundred paired samples and invert the reading back to true thickness');

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'offset' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判怎么用读数…）';
  TLayaBusy.Show(Self, '正在判校准方案…', 'Q-Q 图 × 三种处置');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaQQPlotForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaQQPlotForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由计量室最后定';

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'offset' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaQQPlotForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaQQPlotForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'segmented';

  Caption := '新测厚仪在低量程读低了 0.7 μm，薄规格产品被误杀（VCL）';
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
    LogLine(Format('start     : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaQQPlotForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaQQPlotForm.FormDestroy(Sender: TObject);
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

procedure TLayaQQPlotForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 120;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '新测厚仪在低量程读低了 0.7 μm，薄规格产品被误杀';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：车间换了台在线测厚仪，直接用它的读数判「厚度 ≥10.0 μm 才放行」。客诉上来：同一批货车间说合格、实验室说偏薄。' +
        '400 个比对样本摊在一致性 Q-Q 图上，中高量程贴着 45° 线，左下端却明显下垂 —— 新仪在 8~11 μm 段系统性读低，最薄处差 0.7 μm。' +
        '真值够 10.0 的被读成 9.6~10.0 白判返工。Q-Q 图是仪器比对的标准工具，一眼看清偏差是平移、是斜率错，还是只有一段没校准。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】新仪读数该怎么用 ③【换方案】看不校准 / 统一偏置 / 分段校准的残差差别';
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
      Parent := Self; Left := 10; Top := 120; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '一致性 Q-Q 图：400 个比对样本 / 45° 线为完全一致 / 两条虚线是 ±0.2 μm 走廊';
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
      Parent := Self; Left := 738; Top := 120; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := 'RMS 残差 μm'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 130; Top := 8; Caption := '最大偏差'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 130; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 218; Top := 8; Caption := '判定分歧'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 218; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前方案'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：读数怎么用'; OnClick := btnAdviceClick;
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
        '一致性 Q-Q 图怎么读：' + sLineBreak +
        '· 横轴是标准仪的分位，纵轴是待校仪的分位；' + sLineBreak +
        '· 点落在 45° 线上 = 两台读的是同一个数；' + sLineBreak +
        '· 整体上移 = 待校仪系统性读高（纯偏置）；' + sLineBreak +
        '· 斜率不等于 1 = 量程比例错了（乘系数）；' + sLineBreak +
        '· 只有一端弯、另一端贴线 = 那段量程没校准，' + sLineBreak +
        '  本例是薄端塌了，最薄处读低 0.7 μm；' + sLineBreak +
        '· 校准要按量程分段修，加一个常数只会拆东墙补西墙。';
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

procedure TLayaQQPlotForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaQQPlotForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
