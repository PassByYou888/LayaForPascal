unit _281_Laya_Capability_LCL_Frm;
// ============================================================================
//  _281_Laya_Capability - no bag is ever short, yet the plant gives away 4.25M
//
//  The cement packing line runs 50 kg plus or minus 0.5. Quality control samples
//  every day and always concludes "all passing", because nothing ever falls below
//  49.5 kg - short bags are fined, so nobody dares. Yet at year end finance finds
//  the plant shipped more than ten thousand extra tons, over four million CNY
//  given away.
//
//  The cause lives in the shape of the distribution: mean 50.28 kg pressed against
//  the upper limit, standard deviation 0.135 kg. The window is 49.5 to 50.5 and the
//  mean sits at 50.28, so 5.2 percent of bags cross the upper limit and most of the
//  rest still average 0.28 kg above target. Every bag passes, and every bag is
//  slightly too heavy.
//
//  That is exactly what process capability indices are for: Cp looks at whether the
//  window is wide enough, Cpk at whether the process is off centre. A pass/fail
//  count can never reveal a scale quietly handing out money.
//
//  Visual: histogram with specification limits, target line, overshoot zone shaded
//  red, and a Cp/Cpk number block.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); the recursive
//  Abramowitz-Stegun approximation is kept verbatim; XV() stays unit-level.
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
  NBIN = 26;

  VX0 = 70; VX1 = 596;
  VY0 = 74; VY1 = 330;
  XMIN = 49.30; XMAX = 50.80;

  TARGET = 50.00;
  LSL = 49.50;
  USL = 50.50;

  NSAMP = 500;          // bags sampled
  BAGS_YEAR = 4000.0;   // annual output, ten thousand bags
  PRICE_TON = 380.0;    // cement at 380 CNY per ton

  CPK_CAP = 1.33;       // capability floor
  GIFT_CAP = 50.0;      // giveaway ceiling, ten thousand CNY per year

type
  TLayaCapabilityForm = class(TForm)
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

    FBinCnt: array[0..NBIN-1] of Double;
    FBinMax: Double;

    FMu: array[0..NPLAN-1] of Double;
    FSig: array[0..NPLAN-1] of Double;
    FCp: array[0..NPLAN-1] of Double;
    FCpk: array[0..NPLAN-1] of Double;
    FGift: array[0..NPLAN-1] of Double;    // giveaway, ten thousand CNY per year
    FOver: array[0..NPLAN-1] of Double;    // share above the upper limit, percent
    FUnder: array[0..NPLAN-1] of Double;   // share below the lower limit, percent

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
    function  NormCdf(const z: Double): Double;
    procedure BuildHist(const mu, sig: Double);
    procedure Render;
    procedure DrawHist(const cv: TCanvas);
    procedure DrawIndex(const cv: TCanvas);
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
  LayaCapabilityForm: TLayaCapabilityForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function XV(const v: Double): Integer;
begin
  Result := VX0 + Round((v - XMIN) / (XMAX - XMIN) * (VX1 - VX0));
end;

function TLayaCapabilityForm.NormCdf(const z: Double): Double;
var
  t, p: Double;
begin
  // Abramowitz-Stegun 7.1.26 approximation, error below 1.5e-7
  if z < 0 then
    begin
      Result := 1.0 - NormCdf(-z);
      Exit;
    end;
  t := 1.0 / (1.0 + 0.2316419 * z);
  p := ((((1.330274429 * t - 1.821255978) * t + 1.781477937) * t
        - 0.356563782) * t + 0.319381530) * t;
  Result := 1.0 - 0.3989422804 * Exp(-0.5 * z * z) * p;
end;

{ ------------------------------------------------------------------ models --- }

function TLayaCapabilityForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只降波动（σ 0.135 → 0.090）';
    2: Result := '③ 调中值 + 降波动';
  else
    Result := '① 只把中值调到 50.00';
  end;
end;

function TLayaCapabilityForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只降波动';
    2: Result := '③ 调中值 + 降波动';
  else
    Result := '① 只调中值';
  end;
end;

function TLayaCapabilityForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'narrow';
    2: Result := 'both';
  else
    Result := 'center';
  end;
end;

function TLayaCapabilityForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'center' then Result := 0
  else if k = 'narrow' then Result := 1
  else Result := 2;
end;

procedure TLayaCapabilityForm.ComputeAll;
var
  m: Integer;
begin
  // as-found and the two adjustments
  FMu[0] := 50.00;  FSig[0] := 0.135;
  FMu[1] := 50.28;  FSig[1] := 0.090;
  FMu[2] := 50.02;  FSig[2] := 0.090;

  for m := 0 to NPLAN - 1 do
    begin
      FCp[m] := (USL - LSL) / (6.0 * FSig[m]);
      FCpk[m] := Min(USL - FMu[m], FMu[m] - LSL) / (3.0 * FSig[m]);
      FOver[m] := (1.0 - NormCdf((USL - FMu[m]) / FSig[m])) * 100.0;
      FUnder[m] := NormCdf((LSL - FMu[m]) / FSig[m]) * 100.0;
      // giveaway: average excess weight times annual output
      FGift[m] := Max(0.0, FMu[m] - TARGET) * BAGS_YEAR * PRICE_TON / 1000.0;
    end;

  // show plan 1 first, which is the centre-only adjustment
  FPlan := 0;
  BuildHist(FMu[FPlan], FSig[FPlan]);
end;

procedure TLayaCapabilityForm.PickLocal;
begin
  FKey := 'both';
end;

function TLayaCapabilityForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FCpk[m] >= CPK_CAP) and (FGift[m] <= GIFT_CAP);
end;

procedure TLayaCapabilityForm.BuildHist(const mu, sig: Double);
var
  i: Integer;
  a, b, dx: Double;
begin
  dx := (XMAX - XMIN) / NBIN;
  FBinMax := 0.001;
  for i := 0 to NBIN - 1 do
    begin
      a := XMIN + i * dx;
      b := a + dx;
      FBinCnt[i] := NSAMP * (NormCdf((b - mu) / sig) - NormCdf((a - mu) / sig));
      if FBinCnt[i] > FBinMax then FBinMax := FBinCnt[i];
    end;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaCapabilityForm.Render;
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
  cv.TextOut(10, 2, Format('%s  ·  μ %.2f kg  ·  σ %.3f  ·  Cpk %.2f  ·  白送 %.0f 万/年',
    [ShortName(FPlan), FMu[FPlan], FSig[FPlan], FCpk[FPlan], FGift[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, '直方图：规格 50 ± 0.5 kg。全部落在红线之内（没一袋缺斤少两），可分布整个偏在上限侧 —— 钱就是这么漏的。');

  FStage := 'hist';
  DrawHist(cv);
  FStage := 'index';
  DrawIndex(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCapabilityForm.DrawHist(const cv: TCanvas);
var
  i, x, h, bw: Integer;
  a, b, dx: Double;
begin
  dx := (XMAX - XMIN) / NBIN;
  bw := Round((VX1 - VX0) / NBIN);

  // overshoot zones
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 238, 238);
  cv.FillRect(Rect(XV(USL), VY0, VX1, VY1));
  cv.Brush.Color := MakeRGB(252, 238, 238);
  cv.FillRect(Rect(VX0, VY0, XV(LSL), VY1));
  cv.Brush.Style := bsClear;

  // baseline
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(196, 200, 210);
  cv.MoveTo(VX0, VY1);
  cv.LineTo(VX1, VY1);

  // bins
  for i := 0 to NBIN - 1 do
    begin
      a := XMIN + i * dx;
      b := a + dx;
      x := XV((a + b) / 2.0) - bw div 2;
      if x < VX0 then x := VX0;
      h := Round(FBinCnt[i] / FBinMax * (VY1 - VY0 - 12));
      if h < 1 then h := 1;

      cv.Brush.Style := bsSolid;
      if ((a + b) / 2.0) > USL then cv.Brush.Color := MakeRGB(214, 108, 100)
      else if ((a + b) / 2.0) < LSL then cv.Brush.Color := MakeRGB(214, 108, 100)
      else cv.Brush.Color := MakeRGB(96, 132, 190);
      cv.FillRect(Rect(x, VY1 - h, x + bw - 1, VY1));
      cv.Brush.Style := bsClear;
    end;

  // target line, dashed green
  cv.Pen.Color := MakeRGB(58, 148, 108);
  cv.Pen.Width := 2;
  cv.Pen.Style := psDash;
  cv.MoveTo(XV(TARGET), VY0 - 4);
  cv.LineTo(XV(TARGET), VY1 + 4);
  cv.Pen.Style := psSolid;

  // specification limits, solid red
  cv.Pen.Color := MakeRGB(206, 74, 66);
  cv.Pen.Width := 2;
  cv.MoveTo(XV(LSL), VY0 - 8);
  cv.LineTo(XV(LSL), VY1 + 8);
  cv.MoveTo(XV(USL), VY0 - 8);
  cv.LineTo(XV(USL), VY1 + 8);

  // current mean line
  cv.Pen.Color := MakeRGB(60, 64, 74);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDot;
  cv.MoveTo(XV(FMu[FPlan]), VY0);
  cv.LineTo(XV(FMu[FPlan]), VY1);
  cv.Pen.Style := psSolid;

  // axis labels
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(160, 64, 58);
  cv.TextOut(XV(LSL) - 22, VY1 + 10, Format('LSL %.1f', [LSL]));
  cv.TextOut(XV(USL) - 22, VY1 + 10, Format('USL %.1f', [USL]));
  cv.Font.Color := MakeRGB(46, 128, 88);
  cv.TextOut(XV(TARGET) - 16, VY1 + 22, Format('目标 %.1f', [TARGET]));

  // mean and overshoot callouts
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(48, 52, 62);
  cv.TextOut(XV(FMu[FPlan]) + 4, VY0 + 4, Format('均值 %.2f', [FMu[FPlan]]));
  cv.Font.Style := [];

  if FOver[FPlan] > 0.5 then
    begin
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(186, 62, 56);
      cv.TextOut(XV(USL) + 4, VY0 + 26, Format('超上限 %.1f%%', [FOver[FPlan]]));
      cv.Font.Style := [];
    end;

  // legend line above the plot
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(VX0, VY0 - 20, Format('纵轴 = 抽检 %d 袋的频数（最高一柱 %.0f 袋）', [NSAMP, FBinMax]));

  cv.Pen.Width := 1;
end;

procedure TLayaCapabilityForm.DrawIndex(const cv: TCanvas);
var
  x0, i: Integer;
  lab: array[0..3] of string;
  val: array[0..3] of string;
begin
  lab[0] := 'Cp 潜在能力'; val[0] := Format('%.2f', [FCp[FPlan]]);
  lab[1] := 'Cpk 实际能力'; val[1] := Format('%.2f', [FCpk[FPlan]]);
  lab[2] := '超上限'; val[2] := Format('%.1f%%', [FOver[FPlan]]);
  lab[3] := '白送/年'; val[3] := Format('%.0f 万', [FGift[FPlan]]);

  for i := 0 to 3 do
    begin
      x0 := 14 + i * 156;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(246, 247, 250);
      cv.Pen.Color := MakeRGB(226, 230, 238);
      cv.Pen.Width := 1;
      cv.RoundRect(x0, 372, x0 + 146, 424, 8, 8);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(x0 + 10, 378, lab[i]);

      cv.Font.Size := 13;
      cv.Font.Style := [fsBold];
      if (i = 1) and (FCpk[FPlan] < CPK_CAP) then cv.Font.Color := MakeRGB(186, 74, 66)
      else if (i = 3) and (FGift[FPlan] > GIFT_CAP) then cv.Font.Color := MakeRGB(186, 74, 66)
      else cv.Font.Color := MakeRGB(48, 52, 62);
      cv.TextOut(x0 + 10, 392, val[i]);
      cv.Font.Style := [];
    end;
end;

procedure TLayaCapabilityForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 436, Format('三档调机方案（判据：Cpk ≥%.2f 且 白送 ≤%.0f 万/年）', [CPK_CAP, GIFT_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 454 + m * 18;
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

      if FCpk[m] >= CPK_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(300, y0, Format('Cpk %.2f', [FCpk[m]]));

      if FGift[m] <= GIFT_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(376, y0, Format('白送 %.0f 万', [FGift[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := MakeRGB(46, 122, 86);
          s := '两关都过';
        end
      else if FCpk[m] < CPK_CAP then
        begin
          cv.Font.Color := MakeRGB(186, 120, 60);
          s := '能力不够';
        end
      else
        begin
          cv.Font.Color := MakeRGB(186, 74, 66);
          s := '还在送钱';
        end;
      cv.TextOut(486, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaCapabilityForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 512, '结论：全部袋子都在 49.5~50.5 之内 —— 从「合格率」看是 100%，可均值 50.28 贴着上限跑，等于每袋多装 0.28 kg。');
  cv.TextOut(10, 530, '只调中值：白送归零，但 σ 还有 0.135，Cpk 只有 1.24，秤一晃就掉到下限以下，罚款风险立刻回来。');
  cv.TextOut(10, 548, '调中值 + 降波动：μ 50.02、σ 0.090，Cpk 1.78，两头都稳 —— 这才是「既不少装、也不多送」。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaCapabilityForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FCpk[FPlan]]);
  lblV2.Caption := Format('%.1f%%', [FOver[FPlan]]);
  lblV3.Caption := Format('%.0f 万', [FGift[FPlan]]);
  lblV4.Caption := Format('%.3f', [FSig[FPlan]]);

  lblRule.Caption :=
    '两个数别搞混：' + LineEnding +
    '· Cp = 公差宽度 / 6σ，只看「分布够不够窄」；' + LineEnding +
    '· Cpk = 到最近规格限的距离 / 3σ，一看偏心就掉；' + LineEnding +
    '· Cp 高、Cpk 低 = 机器精度够，就是没调正；' + LineEnding +
    '· Cpk < 1.33 意味着每百万件可能出 60 件以上不良；' + LineEnding +
    '· 「合格率 100%」只是抽样没抽到边，不代表过程稳；' + LineEnding +
    '· 调中值管偏心，降 σ 管波动 —— 两头都得动，' + LineEnding +
    '  只动一头，另一头就会回头咬人。';
end;

procedure TLayaCapabilityForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('spec,lsl,usl,target,bags_year_wan,price_ton');
    sl.Add(Format('50±0.5,%.2f,%.2f,%.2f,%.0f,%.0f',
      [LSL, USL, TARGET, BAGS_YEAR, PRICE_TON]));
    sl.Add('#plan,mu,sigma,cp,cpk,over_pct,under_pct,gift_wan,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.3f,%.4f,%.3f,%.3f,%.3f,%.4f,%.1f,%d',
        [m + 1, FMu[m], FSig[m], FCp[m], FCpk[m], FOver[m], FUnder[m], FGift[m], Ord(OkPlan(m))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaCapabilityForm.SaveScreenshot;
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

procedure TLayaCapabilityForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaCapabilityForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaCapabilityForm.AttachService;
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

procedure TLayaCapabilityForm.AttachWork;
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

procedure TLayaCapabilityForm.AttachDone;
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

procedure TLayaCapabilityForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCapabilityForm.btnAdviceClick(Sender: TObject);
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

  state := Format(
    'A cement packing line runs a target of fifty kilograms with a specification window of ' +
    'forty-nine point five to fifty point five kilograms. Quality control samples five hundred ' +
    'bags a day and every single bag passes, because nothing falls below the lower limit and ' +
    'underweight bags are fined. Yet finance finds the plant gave away more than ten thousand ' +
    'tons of cement last year. The reason sits in the distribution shape: the process mean is ' +
    'fifty point two eight kilograms, pressed against the upper half of the window, and the ' +
    'standard deviation is zero point one three five kilograms. So five point two percent of bags ' +
    'cross the upper limit and the rest still average zero point two eight kilograms above target, ' +
    'which over forty million bags a year costs about four point two five million CNY. The process ' +
    'capability index paints the whole picture: the potential capability Cp is one point two four, ' +
    'which says the window is wide enough, but the actual capability Cpk is only zero point five ' +
    'four, which says the process is off centre. Option one only recentres the mean to fifty point ' +
    'zero: the giveaway drops to zero but sigma stays at zero point one three five, so Cpk reaches ' +
    'only one point two four and any small drift pushes bags below the lower limit and triggers ' +
    'fines. Option two only reduces sigma from zero point one three five to zero point zero nine ' +
    'without recentring: Cpk reaches only zero point eight two and the giveaway stays because the ' +
    'mean is still high. Option three does both, moving the mean to fifty point zero two and sigma ' +
    'to zero point zero nine: Cpk reaches one point seven eight, underweight risk disappears and ' +
    'the giveaway falls to about thirty thousand CNY a year. ' +
    'The plant requires Cpk of at least one point three three and giveaway at or below five hundred ' +
    'thousand CNY per year. Question: which adjustment should the packing line make?',
    []);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the packing-line adjustment.');
  LayaChoiceOption(FQuestions.O['act'], 'center',
    'Recentre the mean to fifty point zero only, which stops the giveaway but leaves Cpk at one ' +
    'point two four and invites underweight fines on any drift');
  LayaChoiceOption(FQuestions.O['act'], 'narrow',
    'Reduce sigma to zero point zero nine only, which tightens the spread but keeps the mean high ' +
    'so the giveaway continues and Cpk stays at zero point eight two');
  LayaChoiceOption(FQuestions.O['act'], 'both',
    'Do both, setting mean to fifty point zero two and sigma to zero point zero nine, reaching Cpk ' +
    'one point seven eight with almost no giveaway');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → Cpk %.2f / 白送 %.0f 万（达标 %d）',
    [FKey, FCpk[mi], FGift[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判调机方案…）';
  TLayaBusy.Show(Self, '正在判方案…', 'Cp/Cpk × 三档调机');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaCapabilityForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCapabilityForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由工艺科最后定';

  FPlan := IdxOfKey(FKey);
  BuildHist(FMu[FPlan], FSig[FPlan]);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaCapabilityForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  BuildHist(FMu[FPlan], FSig[FPlan]);
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaCapabilityForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 规格 %.1f~%.1f kg / 年产 %.0f 万袋 / %.0f 元每吨',
          [LSL, USL, BAGS_YEAR, PRICE_TON]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → μ %.3f / σ %.3f / Cp %.3f / Cpk %.3f / 超上限 %.2f%% / 白送 %.0f 万（达标 %d）',
            [PlanName(m), FMu[m], FSig[m], FCp[m], FCpk[m], FOver[m], FGift[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 2;
        BuildHist(FMu[FPlan], FSig[FPlan]);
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

procedure TLayaCapabilityForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'both';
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
      LogLine(Format('start     : %s → μ %.3f / σ %.3f / Cpk %.2f',
        [PlanName(m), FMu[m], FSig[m], FCpk[m]]));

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

procedure TLayaCapabilityForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaCapabilityForm.FormDestroy(Sender: TObject);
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

procedure TLayaCapabilityForm.LayoutAll;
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

procedure TLayaCapabilityForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
