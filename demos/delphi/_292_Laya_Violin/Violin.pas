unit Violin;
// ============================================================================
//  _292_Laya_Violin - 三个供应商的同一规格件，均值合格不等于能用
//
//  痛点：来料检验只卡均值和标准差。A 供应商的密封圈线径均值 3.500、标准差
//  0.021，纸面上合格；可它是两台成型机混料，一半偏 3.48、一半偏 3.52，
//  装到阀体上一半偏松一半偏紧，装配不良率 6.8%。C 家均值也合格，但尾巴上
//  有四件超上限，装配不良 3.2%。只有 B 家是真正又稳又准。
//
//  视觉：小提琴图 —— 高斯核密度左右镜像填充，中间嵌箱线（Q1 / 中位 / Q3），
//  再叠 120 个抖动散点。两根红虚线是 ±0.05 的规格界限，浅绿带是合格区。
//  均值卡看不出 A 的两个峰，小提琴一眼就看见那个"葫芦形"。
//
//  判据：该拦的两家（A、C）必须都拦下。① 只看均值+标准差 → 一家都不拦；
//  ② 加超差件数 → 只拦 C；③ 再加峰数（KDE 局部极大值）→ A、C 都拦。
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
  NSUP = 3;          // 三家供应商
  NSMP = 120;        // 每家样本件数
  NG   = 180;        // 密度网格数

  NOM  = 3.50;       // 名义线径 mm
  TOL  = 0.05;       // 上下公差
  VLO  = 3.44;
  VHI  = 3.56;

  AXY0 = 60;         // 值轴顶端（VHI）
  AXY1 = 420;        // 值轴底端（VLO）
  HALFW = 62;        // 小提琴半宽

  SUP_NAME: array[0..NSUP-1] of string = ('供应商 A', '供应商 B', '供应商 C');
  SUP_NOTE: array[0..NSUP-1] of string =
    ('两台成型机混料', '单台机、受控', '尾部四件超上限');

type
  TLayaViolinForm = class(TForm)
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
    FWalk, FWalkT: Cardinal;
    FChart: TBitmap;

    FData: array[0..NSUP-1, 0..NSMP-1] of Double;
    FDens: array[0..NSUP-1, 0..NG-1] of Double;
    FMaxD: array[0..NSUP-1] of Double;
    FMean, FSd, FQ1, FQ2, FQ3, FVMin, FVMax: array[0..NSUP-1] of Double;
    FOut, FPeaks: array[0..NSUP-1] of Integer;
    FFail: array[0..NSUP-1] of Boolean;
    FFailCnt: array[0..NPLAN-1] of Integer;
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
    procedure BuildData;
    procedure Stats(i: Integer);
    procedure DoKde(i: Integer);
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawAxes(const cv: TCanvas);
    procedure DrawViolin(const cv: TCanvas; i: Integer);
    procedure DrawTable(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure TimerTick(Sender: TObject);
    procedure LogLine(const S: string);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
  end;

var
  LayaViolinForm: TLayaViolinForm;

{$R *.dfm}

implementation

function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

function Gauss(var s: Cardinal): Double;
var
  u1, u2: Double;
begin
  u1 := LNext(s);
  if u1 < 1e-8 then u1 := 1e-8;
  u2 := LNext(s);
  Result := Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

function NormPdf(u: Double): Double;
begin
  Result := Exp(-u * u / 2) / 2.5066282746;
end;

function ValToY(v: Double): Integer;
begin
  Result := AXY1 - Round((v - VLO) / (VHI - VLO) * (AXY1 - AXY0));
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 只看均值 + 标准差';
    1: Result := '② 加超差件数（卡两端）';
  else
    Result := '③ 再加峰数（看形状）';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '均值卡';
    1: Result := '极值卡';
  else
    Result := '形状卡';
  end;
end;

function SupColor(i: Integer): TColor;
begin
  case i of
    0: Result := RGB(96, 132, 196);
    1: Result := RGB(92, 162, 124);
  else
    Result := RGB(206, 150, 74);
  end;
end;

{ TLayaViolinForm }

procedure TLayaViolinForm.BuildData;
var
  i, k: Integer;
  s: Cardinal;
begin
  s := 20261211;

  // A：两台成型机混料，各 60 件，中心差 0.04
  for k := 0 to NSMP - 1 do
    begin
      if k < 60 then
        FData[0, k] := 3.4800 + 0.0080 * Gauss(s)
      else
        FData[0, k] := 3.5200 + 0.0080 * Gauss(s);
    end;

  // B：单台机，又稳又准
  for k := 0 to NSMP - 1 do
    FData[1, k] := 3.5010 + 0.0110 * Gauss(s);

  // C：主体正常，尾巴上四件超上限
  for k := 0 to NSMP - 1 do
    FData[2, k] := 3.5000 + 0.0110 * Gauss(s);
  FData[2, 7]  := 3.5565;
  FData[2, 39] := 3.5582;
  FData[2, 68] := 3.5601;
  FData[2, 104] := 3.5553;
end;

procedure TLayaViolinForm.Stats(i: Integer);
var
  k, j: Integer;
  t: Double;
  a: array[0..NSMP-1] of Double;
begin
  FVMin[i] := 1e9; FVMax[i] := -1e9;
  t := 0;
  for k := 0 to NSMP - 1 do
    begin
      a[k] := FData[i, k];
      t := t + a[k];
      if a[k] < FVMin[i] then FVMin[i] := a[k];
      if a[k] > FVMax[i] then FVMax[i] := a[k];
    end;
  FMean[i] := t / NSMP;

  t := 0;
  for k := 0 to NSMP - 1 do t := t + Sqr(a[k] - FMean[i]);
  FSd[i] := Sqrt(t / (NSMP - 1));

  // 插入排序（120 个，够用）
  for k := 1 to NSMP - 1 do
    begin
      t := a[k];
      j := k - 1;
      while (j >= 0) and (a[j] > t) do
        begin a[j + 1] := a[j]; Dec(j); end;
      a[j + 1] := t;
    end;
  FQ1[i] := a[Round(0.25 * (NSMP - 1))];
  FQ2[i] := a[Round(0.50 * (NSMP - 1))];
  FQ3[i] := a[Round(0.75 * (NSMP - 1))];

  FOut[i] := 0;
  for k := 0 to NSMP - 1 do
    if Abs(FData[i, k] - NOM) > TOL then Inc(FOut[i]);
end;

procedure TLayaViolinForm.DoKde(i: Integer);
var
  g, k, p, n: Integer;
  v, h, u, d: Double;
  sm: array[0..NG-1] of Double;
begin
  // Silverman 带宽
  h := 1.06 * FSd[i] * Power(NSMP, -0.2);
  if h < 1e-6 then h := 1e-6;

  FMaxD[i] := 1e-9;
  for g := 0 to NG - 1 do
    begin
      v := VLO + (VHI - VLO) * g / (NG - 1);
      d := 0;
      for k := 0 to NSMP - 1 do
        begin
          u := (v - FData[i, k]) / h;
          if Abs(u) < 6 then d := d + NormPdf(u);
        end;
      d := d / (NSMP * h);
      FDens[i, g] := d;
      if d > FMaxD[i] then FMaxD[i] := d;
    end;

  // 三点平滑后数局部极大（要求峰高 > 15% 最大、间距 > 8 格）
  n := 0;
  for g := 0 to NG - 1 do
    begin
      if (g = 0) or (g = NG - 1) then sm[g] := FDens[i, g]
      else sm[g] := (FDens[i, g - 1] + FDens[i, g] + FDens[i, g + 1]) / 3;
    end;
  p := -999;
  for g := 1 to NG - 2 do
    if (sm[g] > sm[g - 1]) and (sm[g] >= sm[g + 1]) and (sm[g] > 0.15 * FMaxD[i]) then
      begin
        if (p < 0) or (g - p > 8) then
          begin
            Inc(n);
            p := g;
          end;
      end;
  FPeaks[i] := n;
end;

procedure TLayaViolinForm.ApplyPlan(m: Integer);
var
  i: Integer;
  okMean, okOut, okShape: Boolean;
begin
  FPlan := m;
  FFailCnt[m] := 0;
  for i := 0 to NSUP - 1 do
    begin
      okMean := (Abs(FMean[i] - NOM) <= 0.030) and (FSd[i] <= 0.030);
      okOut := okMean and (FOut[i] = 0);
      okShape := okOut and (FPeaks[i] <= 1);
      case m of
        0: FFail[i] := not okMean;
        1: FFail[i] := not okOut;
      else
        FFail[i] := not okShape;
      end;
      if FFail[i] then Inc(FFailCnt[m]);
    end;
end;

procedure TLayaViolinForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaViolinForm.Render;
var
  cv: TCanvas;
  i: Integer;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 4, '密封圈线径实测分布（每家 120 件）：小提琴 = 核密度镜像，中间方块 = 四分位箱，散点 = 单件。');

  DrawAxes(cv);
  for i := 0 to NSUP - 1 do DrawViolin(cv, i);
  DrawTable(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaViolinForm.DrawAxes(const cv: TCanvas);
var
  v: Double;
  y, k: Integer;
begin
  // 合格带 3.45 ~ 3.55
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(238, 246, 240);
  cv.FillRect(Rect(46, ValToY(NOM + TOL), 560, ValToY(NOM - TOL)));
  cv.Brush.Style := bsClear;

  // 刻度
  cv.Font.Size := 7;
  cv.Font.Color := RGB(140, 144, 152);
  for k := 0 to 6 do
    begin
      v := VLO + k * 0.02;
      y := ValToY(v);
      cv.Pen.Color := RGB(232, 236, 242);
      cv.Pen.Width := 1;
      cv.MoveTo(46, y);
      cv.LineTo(560, y);
      cv.TextOut(14, y - 6, Format('%.2f', [v]));
    end;

  // 公差线
  cv.Pen.Color := RGB(214, 96, 88);
  cv.Pen.Width := 2;
  cv.MoveTo(46, ValToY(NOM + TOL));
  cv.LineTo(560, ValToY(NOM + TOL));
  cv.MoveTo(46, ValToY(NOM - TOL));
  cv.LineTo(560, ValToY(NOM - TOL));
  cv.Pen.Width := 1;

  // 名义线
  cv.Pen.Color := RGB(150, 154, 162);
  cv.MoveTo(46, ValToY(NOM));
  cv.LineTo(560, ValToY(NOM));

  cv.Font.Size := 7;
  cv.Font.Color := RGB(190, 80, 72);
  cv.TextOut(564, ValToY(NOM + TOL) - 6, '上限');
  cv.TextOut(564, ValToY(NOM - TOL) - 6, '下限');
  cv.Font.Color := RGB(140, 144, 152);
  cv.TextOut(564, ValToY(NOM) - 6, '名义');
end;

procedure TLayaViolinForm.DrawViolin(const cv: TCanvas; i: Integer);
var
  cx, g, y, w, k, yy: Integer;
  v, d, jx: Double;
  s: Cardinal;
begin
  cx := 118 + i * 164;

  // 密度填充（逐行 1px）
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := SupColor(i);
  for g := 0 to NG - 1 do
    begin
      v := VLO + (VHI - VLO) * g / (NG - 1);
      y := ValToY(v);
      d := FDens[i, g] / FMaxD[i];
      if d < 0.004 then Continue;
      w := Round(d * HALFW);
      if w < 1 then w := 1;
      cv.FillRect(Rect(cx - w, y - 2, cx + w, y));
    end;

  // 轮廓（左右各一条折线）
  cv.Brush.Style := bsClear;
  cv.Pen.Color := SupColor(i);
  cv.Pen.Width := 1;
  for g := 0 to NG - 2 do
    begin
      v := VLO + (VHI - VLO) * g / (NG - 1);
      d := FDens[i, g] / FMaxD[i];
      w := Round(d * HALFW);
      if w < 1 then w := 1;
      cv.MoveTo(cx - w, ValToY(v));
      cv.LineTo(cx - w, ValToY(VLO + (VHI - VLO) * (g + 1) / (NG - 1)));
      cv.MoveTo(cx + w, ValToY(v));
      cv.LineTo(cx + w, ValToY(VLO + (VHI - VLO) * (g + 1) / (NG - 1)));
    end;

  // 抖动散点
  s := 99173 + i * 7717;
  for k := 0 to NSMP - 1 do
    begin
      jx := (LNext(s) - 0.5) * 2 * (HALFW - 6);
      yy := ValToY(FData[i, k]);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(70, 74, 82);
      cv.FillRect(Rect(cx + Round(jx) - 1, yy - 1, cx + Round(jx) + 1, yy + 1));
    end;
  cv.Brush.Style := bsClear;

  // 箱线（窄方框）
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 252, 250);
  cv.Pen.Color := RGB(60, 64, 72);
  cv.Rectangle(cx - 7, ValToY(FQ3[i]), cx + 7, ValToY(FQ1[i]));
  cv.Brush.Style := bsClear;
  cv.Pen.Width := 2;
  cv.MoveTo(cx - 7, ValToY(FQ2[i]));
  cv.LineTo(cx + 7, ValToY(FQ2[i]));
  cv.Pen.Width := 1;

  // 供应商名与真值
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(46, 50, 58);
  cv.TextOut(cx - 34, 26, SUP_NAME[i]);

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(130, 134, 142);
  cv.TextOut(cx - 40, 40, Format('均值 %.4f  sd %.4f', [FMean[i], FSd[i]]));

  // 结论徽标
  cv.Brush.Style := bsSolid;
  if FFail[i] then
    begin
      cv.Brush.Color := RGB(214, 96, 88);
      cv.FillRect(Rect(cx - 30, 430, cx + 30, 446));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.TextOut(cx - 26, 433, '拦下');
    end
  else
    begin
      cv.Brush.Color := RGB(96, 168, 126);
      cv.FillRect(Rect(cx - 30, 430, cx + 30, 446));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.TextOut(cx - 26, 433, '放行');
    end;
  cv.Font.Style := [];

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(cx - 42, 450, SUP_NOTE[i]);
end;

procedure TLayaViolinForm.DrawTable(const cv: TCanvas);
var
  m, y0: Integer;
  s: string;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 464, PW - 10, 465));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 472, '三种判据（该拦 2 家：A 混料双峰、C 尾部超差；只有 B 该放行）');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  for m := 0 to NPLAN - 1 do
    begin
      y0 := 490 + m * 16;
      if m = FPlan then cv.Font.Color := RGB(40, 44, 52)
      else cv.Font.Color := RGB(140, 144, 152);
      cv.TextOut(10, y0, PlanName(m));

      s := Format('拦 %d 家', [FFailCnt[m]]);
      cv.TextOut(258, y0, s);
      cv.TextOut(322, y0, Format('漏拦 %d 家', [2 - FFailCnt[m]]));

      if FFailCnt[m] >= 2 then
        cv.Font.Color := RGB(44, 132, 92)
      else
        cv.Font.Color := RGB(190, 66, 58);
      cv.TextOut(420, y0, IfThen(FFailCnt[m] >= 2, '判定：通过', '判定：不通过'));
      if m = FPlan then cv.Font.Color := RGB(40, 44, 52)
      else cv.Font.Color := RGB(140, 144, 152);
    end;

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, 542, 'A 的装配不良 6.8%、C 3.2%、B 0.9% —— 均值都在公差里，出问题的都在"形状"上。');
end;

procedure TLayaViolinForm.UpdateKpi;
begin
  lblV1.Caption := '2 家';
  lblV2.Caption := Format('%d 家', [FFailCnt[FPlan]]);
  lblV3.Caption := Format('%d 家', [2 - FFailCnt[FPlan]]);
  if FFailCnt[FPlan] >= 2 then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else
    lblV4.Caption := ShortName(FPlan) + '（漏拦 ' + IntToStr(2 - FFailCnt[FPlan]) + ' 家）';
end;

procedure TLayaViolinForm.SaveStatsCsv;
var
  sl: TStringList;
  i, k: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('supplier,sample,diameter_mm');
    for i := 0 to NSUP - 1 do
      for k := 0 to NSMP - 1 do
        sl.Add(Format('%d,%d,%.4f', [i + 1, k + 1, FData[i, k]]));
    sl.Add('');
    sl.Add('supplier,mean,sd,q1,median,q3,out_of_tol,peaks,mean_card,out_card,shape_card');
    for i := 0 to NSUP - 1 do
      sl.Add(Format('%d,%.4f,%.4f,%.4f,%.4f,%.4f,%d,%d,%d,%d,%d',
        [i + 1, FMean[i], FSd[i], FQ1[i], FQ2[i], FQ3[i], FOut[i], FPeaks[i],
         Ord(not ((Abs(FMean[i] - NOM) <= 0.030) and (FSd[i] <= 0.030))),
         Ord(not ((Abs(FMean[i] - NOM) <= 0.030) and (FSd[i] <= 0.030) and (FOut[i] = 0))),
         Ord(not ((Abs(FMean[i] - NOM) <= 0.030) and (FSd[i] <= 0.030) and (FOut[i] = 0) and (FPeaks[i] <= 1)))]));
  finally
    sl.Free;
  end;
end;

procedure TLayaViolinForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin
          FWalk := 4; FWalkT := GetTickCount;
          btnPlanClick(nil);
          btnPlanClick(nil);
        end
      else if (FWalk = 4) and (GetTickCount - FWalkT > 2500) then
        begin
          FWalk := 9;
          try
            LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
            FCaptured := True;
          except
            on E: Exception do LogLine('walk shot err: ' + E.Message);
          end;
          LogLine('walk      : done');
          Close;
        end;
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 家 x %d 件，规格 %.2f ± %.2f mm', [NSUP, NSMP, NOM, TOL]));
        for i := 0 to NSUP - 1 do
          LogLine(Format('selftest  : %s 均值 %.4f sd %.4f 超差 %d 件 峰数 %d',
            [SUP_NAME[i], FMean[i], FSd[i], FOut[i], FPeaks[i]]));
        for m := 0 to NPLAN - 1 do
          begin
            ApplyPlan(m);
            LogLine(Format('selftest  : %s → 拦 %d 家 / 漏 %d 家 / 判定 %d',
              [ShortName(m), FFailCnt[m], 2 - FFailCnt[m], Ord(FFailCnt[m] >= 2)]));
          end;
        LogLine('selftest  : 本机 ' + FKey);
        ApplyPlan(2);
        Render;
        UpdateKpi;
        SaveStatsCsv;
        ApplyPlan(2);
        Render;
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

procedure TLayaViolinForm.AttachService;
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

procedure TLayaViolinForm.AttachWork;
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

procedure TLayaViolinForm.AttachDone;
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

procedure TLayaViolinForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaViolinForm.btnAdviceClick(Sender: TObject);
var
  state: string;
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
    'A receiving inspection team examines rubber O rings from three suppliers, one hundred and twenty pieces ' +
    'each, nominal diameter three point five zero millimetres with a tolerance of plus or minus zero point ' +
    'zero five. Supplier A has mean three point five zero and standard deviation zero point zero two one, ' +
    'both inside the acceptance limits, but the pieces come from two moulding machines, half at three point ' +
    'four eight and half at three point five two, so assembly ends up with a loose batch and a tight batch ' +
    'and a defect rate of six point eight percent. Supplier B is single machine, mean three point five zero ' +
    'one, standard deviation zero point zero one one, defect rate zero point nine percent. Supplier C has a ' +
    'normal body but four pieces above the upper limit, defect rate three point two percent. Incoming ' +
    'inspection currently only checks mean and standard deviation and passes all three suppliers. Adding a ' +
    'count of out of tolerance pieces catches C but still passes A. Counting the number of modes in a kernel ' +
    'density estimate catches A as well, because the bimodal shape is the evidence of mixed batches. ' +
    'Question: which acceptance rule should be used?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the acceptance rule.');
  LayaChoiceOption(FQuestions.O['act'], 'mean',
    'Keep judging by mean and standard deviation only');
  LayaChoiceOption(FQuestions.O['act'], 'out',
    'Add a count of out of tolerance pieces');
  LayaChoiceOption(FQuestions.O['act'], 'shape',
    'Add the number of modes in the kernel density estimate');

  LogLine(Format('advice    : 本机 %s → 拦 %d 家', [FKey, FFailCnt[FPlan]]));
  lblAdvice.Caption := '（laya 正在判该用哪条判据…）';
  TLayaBusy.Show(Self, '正在判验收判据…', '3 家 x 120 件');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaViolinForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaViolinForm.AdviceDone;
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

  mi := 2;
  if key = 'mean' then mi := 0
  else if key = 'out' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaViolinForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaViolinForm.FormCreate(Sender: TObject);
var
  m, i: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'shape';
  FPlan := 0;

  Caption := '三个供应商的同一规格件，均值合格不等于能用（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildData;
  for i := 0 to NSUP - 1 do
    begin
      Stats(i);
      DoKde(i);
    end;
  for m := 0 to NPLAN - 1 do FFailCnt[m] := 0;
  ApplyPlan(0);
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
    begin
      ApplyPlan(m);
      LogLine(Format('start     : %s → 拦 %d 家 / 判定 %d',
        [ShortName(m), FFailCnt[m], Ord(FFailCnt[m] >= 2)]));
    end;
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaViolinForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaViolinForm.FormDestroy(Sender: TObject);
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

procedure TLayaViolinForm.BuildUi;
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
      Caption := '三个供应商的同一规格件，均值合格不等于能用';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：密封圈线径 φ3.50±0.05，三家各送 120 件来做来料检验。只看均值和标准差，三家都在公差里、全过。' +
        '可 A 家是两台成型机混料，一半偏 3.48、一半偏 3.52，装到阀体上一半偏松一半偏紧，装配不良 6.8%；' +
        'C 家尾巴上四件超上限，不良 3.2%。小提琴图把密度形状画出来，那两个峰、那条长尾，均值卡永远看不见。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该用哪条验收判据 ③【换方案】看均值卡 / 极值卡 / 形状卡各拦下几家';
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
      Caption := '小提琴图：镜像核密度 + 四分位箱 + 单件散点，红虚线为 ±0.05 公差';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '该拦'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 110; Top := 8; Caption := '当前已拦'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 110; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 212; Top := 8; Caption := '漏拦'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 212; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前判据'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：哪条判据'; OnClick := btnAdviceClick;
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
        '这张图怎么读：' + sLineBreak +
        '· 竖轴是线径，浅绿带是 3.45 ~ 3.55 合格区；' + sLineBreak +
        '· 小提琴越宽，说明那个尺寸上的件越多；' + sLineBreak +
        '· 中间小方框是四分位箱，粗线是中位数；' + sLineBreak +
        '· 散点是单件，能看出有几件跑出公差；' + sLineBreak +
        '· 一个葫芦腰 = 两个峰 = 两台设备混料；' + sLineBreak +
        '· 均值相同、标准差相同，形状可以完全不同。';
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

procedure TLayaViolinForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaViolinForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
