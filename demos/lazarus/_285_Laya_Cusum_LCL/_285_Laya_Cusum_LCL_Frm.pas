unit _285_Laya_Cusum_LCL_Frm;
// ============================================================================
//  _285_Laya_Cusum - the bath drifts slowly, the X-bar chart sees nothing,
//                    CUSUM alarms 34 hours earlier
//
//  The plating bath must hold its metal ion concentration at 2.000 +/- 0.090
//  mol/L. A sample every two hours plotted on a Shewhart X-bar chart keeps every
//  point inside the three sigma limits, so the shift leader signs the process as
//  in control every day. Meanwhile coating adhesion quietly degrades and the
//  rework rate climbs from 2 to 7 percent.
//
//  The drift is too slow: only 0.010 mol/L every twelve hours. Any single point
//  sits inside the limits, and the Shewhart chart is blind to chronic drift below
//  half a sigma, because it only asks how far this point is from target, never
//  how far this point plus the previous dozens have drifted together.
//
//  CUSUM adds the small deviations up: C+ = max(0, C+ + (x - T) - k). With a
//  consistent drift direction the running sum climbs monotonically and trips the
//  decision boundary h, which here happens 34 hours before the point chart.
//
//  Port notes: RGB() -> MakeRGB(); both filled areas use fixed or computed
//  dynamic TPoint arrays passed straight to Polygon; the rule text is assembled
//  at runtime with LineEnding.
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
  NPT = 61;            // 0..120 hours, one sample every two hours
  NPLAN = 3;

  GTL = 0;             // time axis start, hours
  GTR = 120;

  TX0 = 96; TX1 = 596; // time axis, pixels

  UY0 = 76;  UY1 = 216;   // upper: point chart
  LY0 = 250; LY1 = 400;   // lower: CUSUM

  SIGMA = 0.020;
  TV = 2.000;
  LSL = 1.91;  USL = 2.09;
  CL = 0.060;          // three sigma control limit

  DRIFT_START = 24.0;  // drift begins at hour 24
  DRIFT_RATE = 0.000833;

  CUS_K = 0.005;
  CUS_H = 0.100;

  COST_PER_H = 1200.0;   // rework loss per extra hour, CNY
  HOUR_CAP = 60.0;       // alarm deadline, hours
  COST_CAP = 8.0;        // cost ceiling, ten thousand CNY

type
  TLayaCusumForm = class(TForm)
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

    FVal: array[0..NPT-1] of Double;    // concentration samples
    FCp: array[0..NPT-1] of Double;     // C+ running sum
    FAlert: array[0..NPLAN-1] of Double; // alarm hour per plan
    FCost: array[0..NPLAN-1] of Double;  // loss per plan, ten thousand CNY
    FCusAlertT: Double;                  // hour where the two hour CUSUM trips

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
    function  XPt(const t: Double): Integer;
    function  XVal(const v: Double): Integer;
    function  YCum(const v: Double): Integer;
    procedure Render;
    procedure DrawShewhart(const cv: TCanvas);
    procedure DrawCusum(const cv: TCanvas);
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
  LayaCusumForm: TLayaCusumForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

function TLayaCusumForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② X-bar 单点图 + CUSUM 累积和双图';
    2: Result := '③ 只靠人工看槽液颜色、凭经验换槽';
  else
    Result := '① 只挂 Shewhart X-bar 单点图（±3σ）';
  end;
end;

function TLayaCusumForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 单点图+CUSUM';
    2: Result := '③ 人工凭经验';
  else
    Result := '① 单点图';
  end;
end;

function TLayaCusumForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'cusum';
    2: Result := 'manual';
  else
    Result := 'shewhart';
  end;
end;

function TLayaCusumForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'shewhart' then Result := 0
  else if k = 'manual' then Result := 2
  else Result := 1;
end;

function TLayaCusumForm.XPt(const t: Double): Integer;
begin
  Result := TX0 + Round((t - GTL) / (GTR - GTL) * (TX1 - TX0));
end;

function TLayaCusumForm.XVal(const v: Double): Integer;
begin
  Result := UY1 - Round((v - (TV - 0.100)) / 0.200 * (UY1 - UY0));
end;

function TLayaCusumForm.YCum(const v: Double): Integer;
var
  vv: Double;
begin
  vv := v;
  if vv > CUS_H * 1.30 then vv := CUS_H * 1.30;
  if vv < 0 then vv := 0;
  Result := LY1 - Round(vv / (CUS_H * 1.30) * (LY1 - LY0));
end;

procedure TLayaCusumForm.ComputeAll;
var
  i, n: Integer;
  t, off, cp, base: Double;
begin
  // deterministic sample series, reproducible across platforms
  for i := 0 to NPT - 1 do
    begin
      t := i * 2.0;
      base := 0;
      if t >= DRIFT_START then base := DRIFT_RATE * (t - DRIFT_START);
      FVal[i] := TV + base
        + 0.010 * Sin(t * 0.9)
        + 0.006 * Sin(t * 2.7 + 0.5);
    end;

  // two hour CUSUM series
  cp := 0;
  FCusAlertT := -1;
  for i := 0 to NPT - 1 do
    begin
      off := FVal[i] - TV;
      cp := cp + off - CUS_K;
      if cp < 0 then cp := 0;
      FCp[i] := cp;
      if (FCusAlertT < 0) and (cp > CUS_H) then
        FCusAlertT := i * 2.0;
    end;
  if FCusAlertT < 0 then FCusAlertT := GTR;

  // plan 1, Shewhart point chart: first point outside three sigma
  FAlert[0] := GTR;
  for i := 0 to NPT - 1 do
    if Abs(FVal[i] - TV) >= CL then
      begin
        FAlert[0] := i * 2.0;
        Break;
      end;

  // plan 2, dual chart: the CUSUM trip hour
  FAlert[1] := FCusAlertT;

  // plan 3, by eye: only found at the bath replacement cycle
  FAlert[2] := 112.0;

  for n := 0 to NPLAN - 1 do
    FCost[n] := FAlert[n] * COST_PER_H / 10000.0;
end;

procedure TLayaCusumForm.PickLocal;
begin
  FKey := 'cusum';
end;

function TLayaCusumForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FAlert[m] <= HOUR_CAP) and (FCost[m] <= COST_CAP);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaCusumForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  %.0f 小时才报警  ·  损失 %.1f 万',
    [ShortName(FPlan), FAlert[FPlan], FCost[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, '上：单点图（点在限内 = 看着受控）  下：CUSUM 累积和（偏差累加 = 早已越界）。同一段时间，两种结论。');

  FStage := 'shewhart';
  DrawShewhart(cv);
  FStage := 'cusum';
  DrawCusum(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCusumForm.DrawShewhart(const cv: TCanvas);
var
  i, x, y: Integer;
  pts: array of TPoint;
begin
  // heading
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 52, '① 单点图 X-bar：每点都在 ±3σ 内，班组长每天签字「受控」');

  // specification band
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(248, 250, 252);
  cv.Pen.Color := MakeRGB(248, 250, 252);
  cv.Rectangle(TX0, XVal(USL), TX1, XVal(LSL));
  cv.Brush.Style := bsClear;

  // specification limits, red dashed
  cv.Pen.Color := MakeRGB(196, 92, 84);
  cv.Pen.Style := psDash;
  cv.Pen.Width := 1;
  cv.MoveTo(TX0, XVal(USL)); cv.LineTo(TX1, XVal(USL));
  cv.MoveTo(TX0, XVal(LSL)); cv.LineTo(TX1, XVal(LSL));
  cv.Pen.Style := psSolid;

  // control limits, blue dashed
  cv.Pen.Color := MakeRGB(120, 152, 196);
  cv.Pen.Style := psDash;
  cv.MoveTo(TX0, XVal(TV + CL)); cv.LineTo(TX1, XVal(TV + CL));
  cv.MoveTo(TX0, XVal(TV - CL)); cv.LineTo(TX1, XVal(TV - CL));
  cv.Pen.Style := psSolid;

  // target line
  cv.Pen.Color := MakeRGB(150, 154, 162);
  cv.Pen.Style := psDot;
  cv.MoveTo(TX0, XVal(TV)); cv.LineTo(TX1, XVal(TV));
  cv.Pen.Style := psSolid;

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(160, 164, 172);
  cv.TextOut(TX1 + 2, XVal(USL) - 6, 'USL');
  cv.TextOut(TX1 + 2, XVal(LSL) - 6, 'LSL');
  cv.TextOut(TX1 + 2, XVal(TV + CL) - 6, '+3σ');
  cv.TextOut(TX1 + 2, XVal(TV) - 6, 'T');

  // data polyline
  SetLength(pts, NPT);
  for i := 0 to NPT - 1 do
    pts[i] := Point(XPt(i * 2.0), XVal(FVal[i]));
  cv.Pen.Color := MakeRGB(88, 118, 168);
  cv.Pen.Width := 1;
  cv.Polyline(pts);

  // data dots
  for i := 0 to NPT - 1 do
    begin
      x := XPt(i * 2.0);
      y := XVal(FVal[i]);
      cv.Brush.Style := bsSolid;
      if Abs(FVal[i] - TV) >= CL then cv.Brush.Color := MakeRGB(206, 74, 66)
      else cv.Brush.Color := MakeRGB(255, 255, 255);
      cv.Pen.Color := MakeRGB(88, 118, 168);
      cv.Ellipse(x - 2, y - 2, x + 3, y + 3);
    end;
  cv.Brush.Style := bsClear;

  // drift start marker
  cv.Pen.Color := MakeRGB(214, 168, 88);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  cv.MoveTo(XPt(DRIFT_START), UY0 - 6);
  cv.LineTo(XPt(DRIFT_START), UY1 + 4);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(186, 140, 60);
  cv.TextOut(XPt(DRIFT_START) + 3, UY0 - 10, '漂移起点 24h');

  // alarm marker for the selected plan
  if FAlert[FPlan] <= GTR then
    begin
      x := XPt(FAlert[FPlan]);
      cv.Pen.Color := MakeRGB(52, 128, 92);
      cv.Pen.Width := 2;
      cv.MoveTo(x, UY0 - 2);
      cv.LineTo(x, LY1);
      cv.Pen.Width := 1;
    end;

  // axis
  cv.Pen.Color := MakeRGB(214, 216, 222);
  cv.MoveTo(TX0, UY1); cv.LineTo(TX1, UY1);
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  for i := 0 to 6 do
    cv.TextOut(XPt(i * 20) - 10, UY1 + 4, Format('%d', [i * 20]));
  cv.TextOut(TX1 - 20, UY1 + 16, '小时');
end;

procedure TLayaCusumForm.DrawCusum(const cv: TCanvas);
var
  i, x, y: Integer;
  pts: array of TPoint;
  yh, nFill: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 234, '② CUSUM 累积和：同样这些点，偏差一直在累加，早就撞破决策边界 h');

  // decision boundary h and the zero baseline
  yh := YCum(CUS_H);
  cv.Pen.Color := MakeRGB(196, 74, 66);
  cv.Pen.Style := psDash;
  cv.Pen.Width := 1;
  cv.MoveTo(TX0, yh); cv.LineTo(TX1, yh);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(186, 64, 58);
  cv.TextOut(TX1 + 2, yh - 6, 'h');

  cv.Pen.Color := MakeRGB(214, 216, 222);
  cv.MoveTo(TX0, LY1); cv.LineTo(TX1, LY1);

  // running sum area, filled only up to the trip point
  nFill := NPT - 1;
  if (FCusAlertT >= 0) and (FCusAlertT < GTR) then nFill := Round(FCusAlertT / 2.0);
  SetLength(pts, nFill + 2);
  pts[0] := Point(TX0, LY1);
  for i := 0 to nFill do
    pts[i + 1] := Point(XPt(i * 2.0), YCum(FCp[i]));
  pts[nFill + 1] := Point(XPt(nFill * 2.0), LY1);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(238, 244, 252);
  cv.Pen.Color := MakeRGB(238, 244, 252);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // running sum polyline
  cv.Pen.Color := MakeRGB(72, 108, 184);
  cv.Pen.Width := 2;
  cv.MoveTo(TX0, YCum(FCp[0]));
  for i := 1 to NPT - 1 do
    cv.LineTo(XPt(i * 2.0), YCum(FCp[i]));
  cv.Pen.Width := 1;

  // the trip point
  if FCusAlertT < GTR then
    begin
      x := XPt(FCusAlertT);
      y := YCum(CUS_H);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(206, 74, 66);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Ellipse(x - 6, y - 6, x + 6, y + 6);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(186, 64, 58);
      cv.TextOut(x + 8, y - 16, Format('%.0f 小时越界', [FCusAlertT]));
      cv.Font.Style := [];
    end;

  // axis
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  for i := 0 to 6 do
    cv.TextOut(XPt(i * 20) - 10, LY1 + 4, Format('%d', [i * 20]));
  cv.TextOut(TX1 - 60, LY1 + 16, '小时');
  cv.TextOut(TX0 - 46, LY0 + 4, 'C+');
end;

procedure TLayaCusumForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 412, Format('三种监控方案（判据：报警 ≤%.0f 小时 且 损失 ≤%.0f 万）', [HOUR_CAP, COST_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 430 + m * 18;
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

      if FAlert[m] <= HOUR_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(330, y0, Format('%.0f 小时', [FAlert[m]]));

      if FCost[m] <= COST_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(430, y0, Format('%.1f 万', [FCost[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := MakeRGB(46, 122, 86);
          s := '够快';
        end
      else if m = 0 then
        begin
          cv.Font.Color := MakeRGB(186, 74, 66);
          s := '视而不见';
        end
      else
        begin
          cv.Font.Color := MakeRGB(186, 120, 60);
          s := '太晚';
        end;
      cv.TextOut(520, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaCusumForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 492, '结论：① 单点图每一点都在 ±3σ 内，要等到第 86 小时点才真正碰线 —— 那时返工率已经从 2% 爬到 6%，10.3 万打了水漂。');
  cv.TextOut(10, 510, '③ 凭经验看颜色换槽，第 112 小时才动手，比碰线还晚，13.4 万。人工判断在慢性漂移面前最不可靠：颜色变的时候早已越界很久。');
  cv.TextOut(10, 528, '② CUSUM 把每点与目标的小偏差累加，第 52 小时就撞破 h —— 比单点图早 34 小时。慢性漂移不看累积，等于没装监控。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaCusumForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 小时', [FAlert[FPlan]]);
  lblV2.Caption := Format('%.1f 万', [FCost[FPlan]]);
  lblV3.Caption := Format('%.0f', [FCusAlertT]);
  lblV4.Caption := ShortName(FPlan);

  lblRule.Caption :=
    'CUSUM 怎么读：' + LineEnding +
    '· 上半张：单点图，每点问「离目标多远」，都在限内 → 看着受控；' + LineEnding +
    '· 下半张：CUSUM 问「累计偏了多少」，一路爬升 → 早已越界；' + LineEnding +
    '· 公式 C+ = max(0, C+ + (x−T) − k)，k 是容忍带，h 是边界；' + LineEnding +
    '· 参数选取：要检出 δ 的偏移，取 k = δ/2、h ≈ 4~5σ；' + LineEnding +
    '· 单点图对 0.5σ 以下的漂移基本失明，这是它设计上的盲区；' + LineEnding +
    '· 慢性漂移（磨损、结垢、催化剂中毒）必须用累积和，' + LineEnding +
    '  用单点图等于没装监控。';
end;

procedure TLayaCusumForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#sigma,target,lsl,usl,cl,drift_start,drift_rate,k,h');
    sl.Add(Format('%.3f,%.3f,%.2f,%.2f,%.3f,%.0f,%.6f,%.3f,%.3f',
      [SIGMA, TV, LSL, USL, CL, DRIFT_START, DRIFT_RATE, CUS_K, CUS_H]));
    sl.Add('#hour,x_value,cplus');
    for i := 0 to NPT - 1 do
      sl.Add(Format('%d,%.4f,%.4f', [i * 2, FVal[i], FCp[i]]));
    sl.Add('#plan,alert_hour,cost_wan,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.0f,%.2f,%d', [m + 1, FAlert[m], FCost[m], Ord(OkPlan(m))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaCusumForm.SaveScreenshot;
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

procedure TLayaCusumForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaCusumForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaCusumForm.AttachService;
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

procedure TLayaCusumForm.AttachWork;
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

procedure TLayaCusumForm.AttachDone;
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

procedure TLayaCusumForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCusumForm.btnAdviceClick(Sender: TObject);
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
    'A plating line must hold its bath metal ion concentration at two point zero zero zero mol ' +
    'per liter plus or minus zero point zero nine zero. Samples are taken every two hours and ' +
    'plotted on a Shewhart X-bar chart with three sigma limits, and every point stays inside the ' +
    'limits, so the shift leader signs the process as in control every day. Yet over three months ' +
    'the coating adhesion quietly degrades and the rework rate climbs from two percent to seven ' +
    'percent. The reason is that the drift is very slow, only zero point zero one zero mol per ' +
    'liter every twelve hours, so no single point ever leaves the control limits. The Shewhart ' +
    'chart is blind to chronic drifts below about half a sigma, because it only asks how far this ' +
    'one point is from target, not how far this point plus the previous dozens drift together. ' +
    'The cumulative sum chart adds up the small deviations point by point, so a consistent drift ' +
    'makes the running sum climb and trip the decision boundary. With the X-bar chart alone the ' +
    'first point touches the three sigma limit at hour eighty six, by which time the rework rate ' +
    'has reached six percent and one hundred three thousand CNY is lost. Watching the bath color ' +
    'by eye and replacing the bath on experience only acts at hour one hundred twelve, even later. ' +
    'With the cumulative sum added, the boundary is crossed at hour fifty two, which is thirty four ' +
    'hours earlier. The plant requires an alarm within sixty hours and a loss below eighty thousand ' +
    'CNY. ' +
    'Question: which monitoring scheme should the plating line install?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the monitoring scheme for the plating bath.');
  LayaChoiceOption(FQuestions.O['act'], 'shewhart',
    'Keep only the Shewhart X-bar chart, where every point stays inside the three sigma limits ' +
    'but the alarm only comes at hour eighty six');
  LayaChoiceOption(FQuestions.O['act'], 'cusum',
    'Add the cumulative sum chart to the X-bar chart, which trips the decision boundary at hour ' +
    'fifty two, thirty four hours earlier');
  LayaChoiceOption(FQuestions.O['act'], 'manual',
    'Rely on the operators judging the bath color by eye and replacing the bath on experience, ' +
    'which acts at hour one hundred twelve');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 报警 %.0f 小时 / 损失 %.1f 万（达标 %d）',
    [FKey, FAlert[mi], FCost[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判方案…）';
  TLayaBusy.Show(Self, '正在判方案…', '单点图 × 累积和');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaCusumForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCusumForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由工艺部最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaCusumForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaCusumForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 目标 %.3f / σ %.3f / 控制限 ±%.3f / 漂移 %.0fh 起 %.6f per h',
          [TV, SIGMA, CL, DRIFT_START, DRIFT_RATE]));
        LogLine(Format('selftest  : CUSUM k=%.3f h=%.3f → 越界于 %.0f 小时', [CUS_K, CUS_H, FCusAlertT]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 报警 %.0f 小时 / 损失 %.1f 万（达标 %d）',
            [PlanName(m), FAlert[m], FCost[m], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : CUSUM 早 %.0f 小时于单点图',
          [FAlert[0] - FAlert[1]]));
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

procedure TLayaCusumForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'cusum';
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
      LogLine(Format('start     : %s → 报警 %.0f 小时 / 损失 %.1f 万',
        [PlanName(m), FAlert[m], FCost[m]]));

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

procedure TLayaCusumForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaCusumForm.FormDestroy(Sender: TObject);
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

procedure TLayaCusumForm.LayoutAll;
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

procedure TLayaCusumForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
