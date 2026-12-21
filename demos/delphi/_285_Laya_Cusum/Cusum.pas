unit Cusum;
// ============================================================================
//  _285_Laya_Cusum - 镀槽浓度慢慢漂，单点图看不见，CUSUM 早 34 小时报警
//
//  痛点：电镀线槽液金属离子浓度要守在 2.000±0.090 mol/L。每 2 小时抽一次样，画在
//  X-bar 单点图上，全部点都在 ±3σ 里 —— 班组长每天签字「过程受控」。可三个月里
//  镀层附着力悄悄变差，返工率从 2% 爬到 7%，客户开始退货。
//
//  因为漂移太慢：每 12 小时才挪 0.010 mol/L。任何单个点都在控制限内，Shewhart 图
//  天生对 0.5σ 以下的慢性漂移失明 —— 它只看「这一点离目标多远」，不看「这一点
//  和前面几十点加起来偏了多少」。
//
//  CUSUM（累积和）就是把每一点与目标的小偏差累加：C+ = max(0, C+ + (x-T) - k)。
//  偏差方向一致时，累积和单调爬升，撞破决策边界 h 就报警 —— 比单点图早 34 小时。
//
//  结论：控制图不是越"高级"越好，是「要检出的偏移量」决定用哪种图。0.5σ 以内的
//  漂移必须用累积和，用单点图等于没装监控。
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
  NPT = 61;            // 0..120 小时，每 2 小时一点
  NPLAN = 3;

  GTL = 0;             // 时间轴起点（小时）
  GTR = 120;

  TX0 = 96; TX1 = 596; // 时间轴像素

  UY0 = 76;  UY1 = 216;   // 上：单点图
  LY0 = 250; LY1 = 400;   // 下：CUSUM

  SIGMA = 0.020;
  TV = 2.000;
  LSL = 1.91;  USL = 2.09;
  CL = 0.060;          // 3σ 控制限

  DRIFT_START = 24.0;  // 第 24 小时开始漂移
  DRIFT_RATE = 0.000833;

  CUS_K = 0.005;
  CUS_H = 0.100;

  COST_PER_H = 1200.0;   // 夜间每多跑 1 小时的返工损失（元）
  HOUR_CAP = 60.0;       // 报警时限（小时）
  COST_CAP = 8.0;        // 成本上限（万元）

type
  TLayaCusumForm = class(TForm)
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

    FVal: array[0..NPT-1] of Double;    // 浓度采样
    FCp: array[0..NPT-1] of Double;     // C+ 累积和
    FAlert: array[0..NPLAN-1] of Double; // 三档报警时刻（小时）
    FCost: array[0..NPLAN-1] of Double;  // 三档损失（万元）
    FCusAlertT: Double;                  // 2h 采样 CUSUM 越界时刻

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
  LayaCusumForm: TLayaCusumForm;

implementation

{$R *.dfm}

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
  // ---- 生成采样序列（确定性噪声，可复现）----
  for i := 0 to NPT - 1 do
    begin
      t := i * 2.0;
      base := 0;
      if t >= DRIFT_START then base := DRIFT_RATE * (t - DRIFT_START);
      FVal[i] := TV + base
        + 0.010 * Sin(t * 0.9)
        + 0.006 * Sin(t * 2.7 + 0.5);
    end;

  // ---- 2 小时采样的 CUSUM 曲线 ----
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

  // ---- ① Shewhart 单点图：第一个越出 ±3σ 的点 ----
  FAlert[0] := GTR;
  for i := 0 to NPT - 1 do
    if Abs(FVal[i] - TV) >= CL then
      begin
        FAlert[0] := i * 2.0;
        Break;
      end;

  // ---- ② 双图：CUSUM 越界时刻 ----
  FAlert[1] := FCusAlertT;

  // ---- ③ 人工凭经验：按换槽周期，第 112 小时才发现 ----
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

procedure TLayaCusumForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  %.0f 小时才报警  ·  损失 %.1f 万',
    [ShortName(FPlan), FAlert[FPlan], FCost[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, '上：单点图（点在限内 = 看着受控）  下：CUSUM 累积和（偏差累加 = 早已越界）。同一段时间，两种结论。');

  DrawShewhart(cv);
  DrawCusum(cv);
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

procedure TLayaCusumForm.DrawShewhart(const cv: TCanvas);
var
  i, x, y, yc, yu, yl: Integer;
  pts: array of TPoint;
begin
  // 标题
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 52, '① 单点图 X-bar：每点都在 ±3σ 内，班组长每天签字「受控」');

  // 规格带
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(248, 250, 252);
  cv.Pen.Color := RGB(248, 250, 252);
  cv.Rectangle(TX0, XVal(USL), TX1, XVal(LSL));
  cv.Brush.Style := bsClear;

  // 规格线（红虚）
  cv.Pen.Color := RGB(196, 92, 84);
  cv.Pen.Style := psDash;
  cv.Pen.Width := 1;
  cv.MoveTo(TX0, XVal(USL)); cv.LineTo(TX1, XVal(USL));
  cv.MoveTo(TX0, XVal(LSL)); cv.LineTo(TX1, XVal(LSL));
  cv.Pen.Style := psSolid;

  // 控制限（蓝虚）
  cv.Pen.Color := RGB(120, 152, 196);
  cv.Pen.Style := psDash;
  cv.MoveTo(TX0, XVal(TV + CL)); cv.LineTo(TX1, XVal(TV + CL));
  cv.MoveTo(TX0, XVal(TV - CL)); cv.LineTo(TX1, XVal(TV - CL));
  cv.Pen.Style := psSolid;

  // 目标线
  cv.Pen.Color := RGB(150, 154, 162);
  cv.Pen.Style := psDot;
  cv.MoveTo(TX0, XVal(TV)); cv.LineTo(TX1, XVal(TV));
  cv.Pen.Style := psSolid;

  cv.Font.Size := 7;
  cv.Font.Color := RGB(160, 164, 172);
  cv.TextOut(TX1 + 2, XVal(USL) - 6, 'USL');
  cv.TextOut(TX1 + 2, XVal(LSL) - 6, 'LSL');
  cv.TextOut(TX1 + 2, XVal(TV + CL) - 6, '+3σ');
  cv.TextOut(TX1 + 2, XVal(TV) - 6, 'T');

  // 数据折线
  SetLength(pts, NPT);
  for i := 0 to NPT - 1 do
    pts[i] := Point(XPt(i * 2.0), XVal(FVal[i]));
  cv.Pen.Color := RGB(88, 118, 168);
  cv.Pen.Width := 1;
  cv.Polyline(pts);

  // 数据点
  for i := 0 to NPT - 1 do
    begin
      x := XPt(i * 2.0);
      y := XVal(FVal[i]);
      cv.Brush.Style := bsSolid;
      if Abs(FVal[i] - TV) >= CL then cv.Brush.Color := RGB(206, 74, 66)
      else cv.Brush.Color := RGB(255, 255, 255);
      cv.Pen.Color := RGB(88, 118, 168);
      cv.Ellipse(x - 2, y - 2, x + 3, y + 3);
    end;
  cv.Brush.Style := bsClear;

  // 漂移起点
  cv.Pen.Color := RGB(214, 168, 88);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  cv.MoveTo(XPt(DRIFT_START), UY0 - 6);
  cv.LineTo(XPt(DRIFT_START), UY1 + 4);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(186, 140, 60);
  cv.TextOut(XPt(DRIFT_START) + 3, UY0 - 10, '漂移起点 24h');

  // 报警标记
  if FAlert[FPlan] <= GTR then
    begin
      x := XPt(FAlert[FPlan]);
      cv.Pen.Color := RGB(52, 128, 92);
      cv.Pen.Width := 2;
      cv.MoveTo(x, UY0 - 2);
      cv.LineTo(x, LY1);
      cv.Pen.Width := 1;
    end;

  // 轴
  cv.Pen.Color := RGB(214, 216, 222);
  cv.MoveTo(TX0, UY1); cv.LineTo(TX1, UY1);
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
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
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 234, '② CUSUM 累积和：同样这些点，偏差一直在累加，早就撞破决策边界 h');

  // 决策边界 h 与 0 基线
  yh := YCum(CUS_H);
  cv.Pen.Color := RGB(196, 74, 66);
  cv.Pen.Style := psDash;
  cv.Pen.Width := 1;
  cv.MoveTo(TX0, yh); cv.LineTo(TX1, yh);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(186, 64, 58);
  cv.TextOut(TX1 + 2, yh - 6, 'h');

  cv.Pen.Color := RGB(214, 216, 222);
  cv.MoveTo(TX0, LY1); cv.LineTo(TX1, LY1);

  // 累积和面积（只填到越界点，越界后不再填充）
  nFill := NPT - 1;
  if (FCusAlertT >= 0) and (FCusAlertT < GTR) then nFill := Round(FCusAlertT / 2.0);
  SetLength(pts, nFill + 2);
  pts[0] := Point(TX0, LY1);
  for i := 0 to nFill do
    pts[i + 1] := Point(XPt(i * 2.0), YCum(FCp[i]));
  pts[nFill + 1] := Point(XPt(nFill * 2.0), LY1);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(238, 244, 252);
  cv.Pen.Color := RGB(238, 244, 252);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // 累积和折线
  cv.Pen.Color := RGB(72, 108, 184);
  cv.Pen.Width := 2;
  cv.MoveTo(TX0, YCum(FCp[0]));
  for i := 1 to NPT - 1 do
    cv.LineTo(XPt(i * 2.0), YCum(FCp[i]));
  cv.Pen.Width := 1;

  // 越界点
  if FCusAlertT < GTR then
    begin
      x := XPt(FCusAlertT);
      y := YCum(CUS_H);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(206, 74, 66);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Ellipse(x - 6, y - 6, x + 6, y + 6);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(186, 64, 58);
      cv.TextOut(x + 8, y - 16, Format('%.0f 小时越界', [FCusAlertT]));
      cv.Font.Style := [];
    end;

  // 轴
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 412, Format('三种监控方案（判据：报警 ≤%.0f 小时 且 损失 ≤%.0f 万）', [HOUR_CAP, COST_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 430 + m * 18;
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

      if FAlert[m] <= HOUR_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(330, y0, Format('%.0f 小时', [FAlert[m]]));

      if FCost[m] <= COST_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(430, y0, Format('%.1f 万', [FCost[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := RGB(46, 122, 86);
          s := '够快';
        end
      else if m = 0 then
        begin
          cv.Font.Color := RGB(186, 74, 66);
          s := '视而不见';
        end
      else
        begin
          cv.Font.Color := RGB(186, 120, 60);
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
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 492, '结论：① 单点图每一点都在 ±3σ 内，要等到第 86 小时点才真正碰线 —— 那时返工率已经从 2% 爬到 6%，10.3 万打了水漂。');
  cv.TextOut(10, 510, '③ 凭经验看颜色换槽，第 112 小时才动手，比碰线还晚，13.4 万。人工判断在慢性漂移面前最不可靠：颜色变的时候早已越界很久。');
  cv.TextOut(10, 528, '② CUSUM 把每点与目标的小偏差累加，第 52 小时就撞破 h —— 比单点图早 34 小时。慢性漂移不看累积，等于没装监控。');
end;

procedure TLayaCusumForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 小时', [FAlert[FPlan]]);
  lblV2.Caption := Format('%.1f 万', [FCost[FPlan]]);
  lblV3.Caption := Format('%.0f', [FCusAlertT]);
  lblV4.Caption := ShortName(FPlan);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaCusumForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 1;
  if FKey = 'shewhart' then mi := 0
  else if FKey = 'manual' then mi := 2;
  LogLine(Format('advice    : 本机 %s → 报警 %.0f 小时 / 损失 %.1f 万（达标 %d）',
    [FKey, FAlert[mi], FCost[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判方案…）';
  TLayaBusy.Show(Self, '正在判方案…', '单点图 × 累积和');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由工艺部最后定';

  mi := 1;
  if FKey = 'shewhart' then mi := 0
  else if FKey = 'manual' then mi := 2;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaCusumForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaCusumForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'cusum';

  Caption := '镀槽浓度慢慢漂，单点图看不见，CUSUM 早 34 小时报警（VCL）';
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
    LogLine(Format('start     : %s → 报警 %.0f 小时 / 损失 %.1f 万',
      [PlanName(m), FAlert[m], FCost[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCusumForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaCusumForm.FormDestroy(Sender: TObject);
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

procedure TLayaCusumForm.BuildUi;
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
      Caption := '镀槽浓度慢慢漂，单点图看不见，CUSUM 早 34 小时报警';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：电镀线槽液浓度要守在 2.000±0.090 mol/L。每 2 小时抽一次样画在 X-bar 单点图上，所有点都在 ±3σ 内，班组长每天签字「受控」。' +
        '可三个月里镀层附着力悄悄变差、返工率从 2% 爬到 7%。因为漂移太慢 —— 每 12 小时才挪 0.010，单点永远看不出。' +
        'CUSUM 把每点与目标的小偏差累加，方向一致就单调爬升，撞破决策边界即报警：同一批数据，早 34 小时发现问题。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该装哪套监控 ③【换方案】切到单点图，看上半张图怎么"一切正常"';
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
      Caption := '上下对照：单点图（平静）× CUSUM 累积和（早已越界）/ 三档监控方案';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '报警时刻'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '返工损失'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := 'CUSUM 越界（参考）'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '当前方案'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：装哪套监控'; OnClick := btnAdviceClick;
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
        'CUSUM 怎么读：' + sLineBreak +
        '· 上半张：单点图，每点问「离目标多远」，都在限内 → 看着受控；' + sLineBreak +
        '· 下半张：CUSUM 问「累计偏了多少」，一路爬升 → 早已越界；' + sLineBreak +
        '· 公式 C+ = max(0, C+ + (x−T) − k)，k 是容忍带，h 是边界；' + sLineBreak +
        '· 参数选取：要检出 δ 的偏移，取 k = δ/2、h ≈ 4~5σ；' + sLineBreak +
        '· 单点图对 0.5σ 以下的漂移基本失明，这是它设计上的盲区；' + sLineBreak +
        '· 慢性漂移（磨损、结垢、催化剂中毒）必须用累积和，' + sLineBreak +
        '  用单点图等于没装监控。';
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

procedure TLayaCusumForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaCusumForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
