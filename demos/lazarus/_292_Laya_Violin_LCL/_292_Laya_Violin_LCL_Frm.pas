unit _292_Laya_Violin_LCL_Frm;
// ============================================================================
//  _292_Laya_Violin - the same spec part from three suppliers, and a passing
//                     mean still does not make it usable
//
//  Incoming inspection only checks mean and standard deviation. Supplier A's
//  O-ring wire diameter averages 3.500 with a standard deviation of 0.021, which
//  reads as fine on paper, but the pieces come off two moulding machines: half at
//  3.48, half at 3.52, so assembly gets a loose batch and a tight batch with a
//  6.8 percent defect rate. C also averages in spec but has four pieces above the
//  upper limit, 3.2 percent assembly defects. Only B is both stable and centred.
//
//  A violin plot mirrors a gaussian kernel density, puts a quartile box inside it
//  and scatters the 120 individual pieces. The two red dashed lines are the plus
//  or minus 0.05 limits, the pale green band is the acceptance zone. A mean card
//  cannot show A's two peaks; the violin shows the hourglass immediately.
//
//  Criterion: both suppliers that must be stopped (A and C) have to be caught.
//  Mean plus sd catches none, adding the out of tolerance count catches only C,
//  adding the mode count catches both.
//
//  Port notes: the source's SaveStatsCsv fills a TStringList and never calls
//  SaveToFile, so the VCL build produces no stats CSV at all (verified by running
//  the shipped exe with -selftest in an empty folder). This port writes the file,
//  and the summary numbers were cross checked against the VCL selftest log.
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
  NPLAN = 3;
  NSUP = 3;          // three suppliers
  NSMP = 120;        // pieces per supplier
  NG   = 180;        // density grid points

  NOM  = 3.50;       // nominal wire diameter, mm
  TOL  = 0.05;       // symmetric tolerance
  VLO  = 3.44;
  VHI  = 3.56;

  AXY0 = 60;         // top of the value axis (VHI)
  AXY1 = 420;        // bottom of the value axis (VLO)
  HALFW = 62;        // half width of a violin

type
  TLayaViolinForm = class(TForm)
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
    FStage: string;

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
  LayaViolinForm: TLayaViolinForm;

implementation

{$R *.lfm}

const
  SUP_NAME: array[0..NSUP-1] of string = ('供应商 A', '供应商 B', '供应商 C');
  SUP_NOTE: array[0..NSUP-1] of string =
    ('两台成型机混料', '单台机、受控', '尾部四件超上限');

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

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
    0: Result := MakeRGB(96, 132, 196);
    1: Result := MakeRGB(92, 162, 124);
  else
    Result := MakeRGB(206, 150, 74);
  end;
end;

{ ------------------------------------------------------------------- model --- }

procedure TLayaViolinForm.BuildData;
var
  i, k: Integer;
  s: Cardinal;
begin
  s := 20261211;

  // A: two moulding machines mixed, 60 pieces each, centres 0.04 apart
  for k := 0 to NSMP - 1 do
    begin
      if k < 60 then
        FData[0, k] := 3.4800 + 0.0080 * Gauss(s)
      else
        FData[0, k] := 3.5200 + 0.0080 * Gauss(s);
    end;

  // B: single machine, steady and centred
  for k := 0 to NSMP - 1 do
    FData[1, k] := 3.5010 + 0.0110 * Gauss(s);

  // C: normal body, four pieces in the tail above the limit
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

  // insertion sort, 120 pieces is small enough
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
  // Silverman bandwidth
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

  // three point smoothing, then count local maxima above 15 percent of the peak
  // and at least 8 grid points apart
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

{ -------------------------------------------------------------------- draw --- }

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
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(10, 4, '密封圈线径实测分布（每家 120 件）：小提琴 = 核密度镜像，中间方块 = 四分位箱，散点 = 单件。');

  FStage := 'axes';
  DrawAxes(cv);
  for i := 0 to NSUP - 1 do
    begin
      FStage := 'violin' + IntToStr(i);
      DrawViolin(cv, i);
    end;
  FStage := 'table';
  DrawTable(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaViolinForm.DrawAxes(const cv: TCanvas);
var
  v: Double;
  y, k: Integer;
begin
  // acceptance band 3.45 to 3.55
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(238, 246, 240);
  cv.FillRect(Rect(46, ValToY(NOM + TOL), 560, ValToY(NOM - TOL)));
  cv.Brush.Style := bsClear;

  // grid and value labels
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(140, 144, 152);
  for k := 0 to 6 do
    begin
      v := VLO + k * 0.02;
      y := ValToY(v);
      cv.Pen.Color := MakeRGB(232, 236, 242);
      cv.Pen.Width := 1;
      cv.MoveTo(46, y);
      cv.LineTo(560, y);
      cv.TextOut(14, y - 6, Format('%.2f', [v]));
    end;

  // tolerance lines
  cv.Pen.Color := MakeRGB(214, 96, 88);
  cv.Pen.Width := 2;
  cv.MoveTo(46, ValToY(NOM + TOL));
  cv.LineTo(560, ValToY(NOM + TOL));
  cv.MoveTo(46, ValToY(NOM - TOL));
  cv.LineTo(560, ValToY(NOM - TOL));
  cv.Pen.Width := 1;

  // nominal line
  cv.Pen.Color := MakeRGB(150, 154, 162);
  cv.MoveTo(46, ValToY(NOM));
  cv.LineTo(560, ValToY(NOM));

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(190, 80, 72);
  cv.TextOut(564, ValToY(NOM + TOL) - 6, '上限');
  cv.TextOut(564, ValToY(NOM - TOL) - 6, '下限');
  cv.Font.Color := MakeRGB(140, 144, 152);
  cv.TextOut(564, ValToY(NOM) - 6, '名义');
end;

procedure TLayaViolinForm.DrawViolin(const cv: TCanvas; i: Integer);
var
  cx, g, y, w, k, yy: Integer;
  v, d, jx: Double;
  s: Cardinal;
begin
  cx := 118 + i * 164;

  // density fill, one pixel row at a time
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

  // outline, one polyline per side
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

  // jittered individual pieces
  s := 99173 + i * 7717;
  for k := 0 to NSMP - 1 do
    begin
      jx := (LNext(s) - 0.5) * 2 * (HALFW - 6);
      yy := ValToY(FData[i, k]);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(70, 74, 82);
      cv.FillRect(Rect(cx + Round(jx) - 1, yy - 1, cx + Round(jx) + 1, yy + 1));
    end;
  cv.Brush.Style := bsClear;

  // quartile box with a thick median bar
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 252, 250);
  cv.Pen.Color := MakeRGB(60, 64, 72);
  cv.Rectangle(cx - 7, ValToY(FQ3[i]), cx + 7, ValToY(FQ1[i]));
  cv.Brush.Style := bsClear;
  cv.Pen.Width := 2;
  cv.MoveTo(cx - 7, ValToY(FQ2[i]));
  cv.LineTo(cx + 7, ValToY(FQ2[i]));
  cv.Pen.Width := 1;

  // supplier name and statistics
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(46, 50, 58);
  cv.TextOut(cx - 34, 26, SUP_NAME[i]);

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(130, 134, 142);
  cv.TextOut(cx - 40, 40, Format('均值 %.4f  sd %.4f', [FMean[i], FSd[i]]));

  // verdict badge
  cv.Brush.Style := bsSolid;
  if FFail[i] then
    begin
      cv.Brush.Color := MakeRGB(214, 96, 88);
      cv.FillRect(Rect(cx - 30, 430, cx + 30, 446));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.TextOut(cx - 26, 433, '拦下');
    end
  else
    begin
      cv.Brush.Color := MakeRGB(96, 168, 126);
      cv.FillRect(Rect(cx - 30, 430, cx + 30, 446));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.TextOut(cx - 26, 433, '放行');
    end;
  cv.Font.Style := [];

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(cx - 42, 450, SUP_NOTE[i]);
end;

procedure TLayaViolinForm.DrawTable(const cv: TCanvas);
var
  m, y0: Integer;
  s: string;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 464, PW - 10, 465));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 472, '三种判据（该拦 2 家：A 混料双峰、C 尾部超差；只有 B 该放行）');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  for m := 0 to NPLAN - 1 do
    begin
      y0 := 490 + m * 16;
      if m = FPlan then cv.Font.Color := MakeRGB(40, 44, 52)
      else cv.Font.Color := MakeRGB(140, 144, 152);
      cv.TextOut(10, y0, PlanName(m));

      s := Format('拦 %d 家', [FFailCnt[m]]);
      cv.TextOut(258, y0, s);
      cv.TextOut(322, y0, Format('漏拦 %d 家', [2 - FFailCnt[m]]));

      if FFailCnt[m] >= 2 then
        cv.Font.Color := MakeRGB(44, 132, 92)
      else
        cv.Font.Color := MakeRGB(190, 66, 58);
      cv.TextOut(420, y0, IfThen(FFailCnt[m] >= 2, '判定：通过', '判定：不通过'));
      if m = FPlan then cv.Font.Color := MakeRGB(40, 44, 52)
      else cv.Font.Color := MakeRGB(140, 144, 152);
    end;

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, 542, 'A 的装配不良 6.8%、C 3.2%、B 0.9% —— 均值都在公差里，出问题的都在"形状"上。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaViolinForm.UpdateKpi;
begin
  lblV1.Caption := '2 家';
  lblV2.Caption := Format('%d 家', [FFailCnt[FPlan]]);
  lblV3.Caption := Format('%d 家', [2 - FFailCnt[FPlan]]);
  if FFailCnt[FPlan] >= 2 then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else
    lblV4.Caption := ShortName(FPlan) + '（漏拦 ' + IntToStr(2 - FFailCnt[FPlan]) + ' 家）';

  lblRule.Caption :=
    '小提琴图怎么读：' + LineEnding +
    '· 宽度 = 该线径附近的件数（核密度镜像）；' + LineEnding +
    '· 中间白方框 = Q1~Q3，横杠 = 中位数；' + LineEnding +
    '· 散点 = 每一件的实际读数；' + LineEnding +
    '· 绿色横带 = 公差带（3.45~3.55），红线 = 上下限；' + LineEnding +
    '· 葫芦形 = 两台机混料，均值照样合格；' + LineEnding +
    '· 尾巴上一小撮 = 超差件，均值只被拉走一点点；' + LineEnding +
    '· 均值卡只能拦"整体偏移"，形状问题得看峰数。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaViolinForm.SaveScreenshot;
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

procedure TLayaViolinForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaViolinForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
  SaveStatsCsv;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaViolinForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaViolinForm.FormCreate(Sender: TObject);
var
  m, i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'shape';
  FPlan := 0;
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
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

procedure TLayaViolinForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaViolinForm.FormDestroy(Sender: TObject);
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

procedure TLayaViolinForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 120;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaViolinForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
