unit Capability;
// ============================================================================
//  _281_Laya_Capability - 每袋水泥都不缺斤少两，一年却白送 425 万
//
//  痛点：水泥包装线按 50 kg ±0.5 kg 控制。质检每天抽检，结论永远是「全部
//  合格」—— 因为确实没有一袋低于 49.5 kg（少装要罚款，谁也不敢）。可财务
//  年底一算，全年多发出去一万多吨水泥，白送四百多万。
//
//  原因藏在分布形状里：均值 50.28 kg，偏向上限；标准差 0.135 kg，波动不小。
//  规格是 49.5~50.5，均值却贴在 50.28 —— 5.2% 的袋子冲过了 50.5，剩下的大
//  多也在 50 以上。所有袋子都「合格」，但平均每袋多装 0.28 kg。
//
//  这就是过程能力指数要解决的：Cp 看「宽度够不够」，Cpk 看「中心偏不偏」。
//  只用「合格/不合格」判断，永远看不出这台秤在偷偷送钱。
//
//  视觉：直方图 + 规格上下限红线 + 目标线 + 超上限区红色填充 + Cp/Cpk 数字块。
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
  NBIN = 26;

  VX0 = 70; VX1 = 596;
  VY0 = 74; VY1 = 330;
  XMIN = 49.30; XMAX = 50.80;

  TARGET = 50.00;
  LSL = 49.50;
  USL = 50.50;

  NSAMP = 500;          // 抽检袋数
  BAGS_YEAR = 4000.0;   // 年产（万袋）
  PRICE_TON = 380.0;    // 水泥 380 元/吨

  CPK_CAP = 1.33;       // 过程能力下限
  GIFT_CAP = 50.0;      // 白送金额上限（万元/年）

type
  TLayaCapabilityForm = class(TForm)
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

    FBinCnt: array[0..NBIN-1] of Double;
    FBinMax: Double;

    // 三档
    FMu: array[0..NPLAN-1] of Double;
    FSig: array[0..NPLAN-1] of Double;
    FCp: array[0..NPLAN-1] of Double;
    FCpk: array[0..NPLAN-1] of Double;
    FGift: array[0..NPLAN-1] of Double;    // 白送（万元/年）
    FOver: array[0..NPLAN-1] of Double;    // 超上限比例 %
    FUnder: array[0..NPLAN-1] of Double;   // 低于下限比例 %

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
    function  NormCdf(const z: Double): Double;
    procedure BuildHist(const mu, sig: Double);
    procedure Render;
    procedure DrawHist(const cv: TCanvas);
    procedure DrawIndex(const cv: TCanvas);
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
  LayaCapabilityForm: TLayaCapabilityForm;

implementation

{$R *.dfm}

function XV(const v: Double): Integer;
begin
  Result := VX0 + Round((v - XMIN) / (XMAX - XMIN) * (VX1 - VX0));
end;

function TLayaCapabilityForm.NormCdf(const z: Double): Double;
var
  t, p: Double;
begin
  // Abramowitz-Stegun 7.1.26 近似，误差 < 1.5e-7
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

procedure TLayaCapabilityForm.ComputeAll;
var
  m: Integer;
  i: Integer;
  dx: Double;
begin
  // 现状
  FMu[0] := 50.00;  FSig[0] := 0.135;
  FMu[1] := 50.28;  FSig[1] := 0.090;
  FMu[2] := 50.02;  FSig[2] := 0.090;

  for m := 0 to NPLAN - 1 do
    begin
      FCp[m] := (USL - LSL) / (6.0 * FSig[m]);
      FCpk[m] := Min(USL - FMu[m], FMu[m] - LSL) / (3.0 * FSig[m]);
      FOver[m] := (1.0 - NormCdf((USL - FMu[m]) / FSig[m])) * 100.0;
      FUnder[m] := NormCdf((LSL - FMu[m]) / FSig[m]) * 100.0;
      // 白送：平均超出的重量 × 年产量
      FGift[m] := Max(0.0, FMu[m] - TARGET) * BAGS_YEAR * PRICE_TON / 1000.0;
    end;

  // 默认展示现状（① 调中值前一档就是现状，这里 FPlan 指向 ①）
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

procedure TLayaCapabilityForm.Render;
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
  cv.TextOut(10, 2, Format('%s  ·  μ %.2f kg  ·  σ %.3f  ·  Cpk %.2f  ·  白送 %.0f 万/年',
    [ShortName(FPlan), FMu[FPlan], FSig[FPlan], FCpk[FPlan], FGift[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, '直方图：规格 50 ± 0.5 kg。全部落在红线之内（没一袋缺斤少两），可分布整个偏在上限侧 —— 钱就是这么漏的。');

  DrawHist(cv);
  DrawIndex(cv);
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

procedure TLayaCapabilityForm.DrawHist(const cv: TCanvas);
var
  i, x, y, h, bw: Integer;
  a, b, dx: Double;
begin
  dx := (XMAX - XMIN) / NBIN;
  bw := Round((VX1 - VX0) / NBIN);

  // ---- 超上限区底色 ----
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 238, 238);
  cv.FillRect(Rect(XV(USL), VY0, VX1, VY1));
  cv.Brush.Color := RGB(252, 238, 238);
  cv.FillRect(Rect(VX0, VY0, XV(LSL), VY1));
  cv.Brush.Style := bsClear;

  // ---- 基线 ----
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(196, 200, 210);
  cv.MoveTo(VX0, VY1);
  cv.LineTo(VX1, VY1);

  // ---- 柱 ----
  for i := 0 to NBIN - 1 do
    begin
      a := XMIN + i * dx;
      b := a + dx;
      x := XV((a + b) / 2.0) - bw div 2;
      if x < VX0 then x := VX0;
      h := Round(FBinCnt[i] / FBinMax * (VY1 - VY0 - 12));
      if h < 1 then h := 1;

      cv.Brush.Style := bsSolid;
      if ((a + b) / 2.0) > USL then cv.Brush.Color := RGB(214, 108, 100)
      else if ((a + b) / 2.0) < LSL then cv.Brush.Color := RGB(214, 108, 100)
      else cv.Brush.Color := RGB(96, 132, 190);
      cv.FillRect(Rect(x, VY1 - h, x + bw - 1, VY1));
      cv.Brush.Style := bsClear;
    end;

  // ---- 目标线（绿虚线）----
  cv.Pen.Color := RGB(58, 148, 108);
  cv.Pen.Width := 2;
  cv.Pen.Style := psDash;
  cv.MoveTo(XV(TARGET), VY0 - 4);
  cv.LineTo(XV(TARGET), VY1 + 4);
  cv.Pen.Style := psSolid;

  // ---- 规格线（红）----
  cv.Pen.Color := RGB(206, 74, 66);
  cv.Pen.Width := 2;
  cv.MoveTo(XV(LSL), VY0 - 8);
  cv.LineTo(XV(LSL), VY1 + 8);
  cv.MoveTo(XV(USL), VY0 - 8);
  cv.LineTo(XV(USL), VY1 + 8);

  // ---- 当前均值线 ----
  cv.Pen.Color := RGB(60, 64, 74);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDot;
  cv.MoveTo(XV(FMu[FPlan]), VY0);
  cv.LineTo(XV(FMu[FPlan]), VY1);
  cv.Pen.Style := psSolid;

  // ---- 轴标签 ----
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(160, 64, 58);
  cv.TextOut(XV(LSL) - 22, VY1 + 10, Format('LSL %.1f', [LSL]));
  cv.TextOut(XV(USL) - 22, VY1 + 10, Format('USL %.1f', [USL]));
  cv.Font.Color := RGB(46, 128, 88);
  cv.TextOut(XV(TARGET) - 16, VY1 + 22, Format('目标 %.1f', [TARGET]));

  // ---- 均值 / 超差标注 ----
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(48, 52, 62);
  cv.TextOut(XV(FMu[FPlan]) + 4, VY0 + 4, Format('均值 %.2f', [FMu[FPlan]]));
  cv.Font.Style := [];

  if FOver[FPlan] > 0.5 then
    begin
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(186, 62, 56);
      cv.TextOut(XV(USL) + 4, VY0 + 26, Format('超上限 %.1f%%', [FOver[FPlan]]));
      cv.Font.Style := [];
    end;

  // ---- 图例 ----
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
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
      cv.Brush.Color := RGB(246, 247, 250);
      cv.Pen.Color := RGB(226, 230, 238);
      cv.Pen.Width := 1;
      cv.RoundRect(x0, 372, x0 + 146, 424, 8, 8);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Color := RGB(150, 154, 162);
      cv.TextOut(x0 + 10, 378, lab[i]);

      cv.Font.Size := 13;
      cv.Font.Style := [fsBold];
      if (i = 1) and (FCpk[FPlan] < CPK_CAP) then cv.Font.Color := RGB(186, 74, 66)
      else if (i = 3) and (FGift[FPlan] > GIFT_CAP) then cv.Font.Color := RGB(186, 74, 66)
      else cv.Font.Color := RGB(48, 52, 62);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 436, Format('三档调机方案（判据：Cpk ≥%.2f 且 白送 ≤%.0f 万/年）', [CPK_CAP, GIFT_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 454 + m * 18;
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

      if FCpk[m] >= CPK_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(300, y0, Format('Cpk %.2f', [FCpk[m]]));

      if FGift[m] <= GIFT_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(376, y0, Format('白送 %.0f 万', [FGift[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := RGB(46, 122, 86);
          s := '两关都过';
        end
      else if FCpk[m] < CPK_CAP then
        begin
          cv.Font.Color := RGB(186, 120, 60);
          s := '能力不够';
        end
      else
        begin
          cv.Font.Color := RGB(186, 74, 66);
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
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 512, '结论：全部袋子都在 49.5~50.5 之内 —— 从「合格率」看是 100%，可均值 50.28 贴着上限跑，等于每袋多装 0.28 kg。');
  cv.TextOut(10, 530, '只调中值：白送归零，但 σ 还有 0.135，Cpk 只有 1.24，秤一晃就掉到下限以下，罚款风险立刻回来。');
  cv.TextOut(10, 548, '调中值 + 降波动：μ 50.02、σ 0.090，Cpk 1.78，两头都稳 —— 这才是「既不少装、也不多送」。');
end;

procedure TLayaCapabilityForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2f', [FCpk[FPlan]]);
  lblV2.Caption := Format('%.1f%%', [FOver[FPlan]]);
  lblV3.Caption := Format('%.0f 万', [FGift[FPlan]]);
  lblV4.Caption := Format('%.3f', [FSig[FPlan]]);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaCapabilityForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'center' then mi := 0
  else if FKey = 'narrow' then mi := 1;
  LogLine(Format('advice    : 本机 %s → Cpk %.2f / 白送 %.0f 万（达标 %d）',
    [FKey, FCpk[mi], FGift[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判调机方案…）';
  TLayaBusy.Show(Self, '正在判方案…', 'Cp/Cpk × 三档调机');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由工艺科最后定';

  mi := 2;
  if FKey = 'center' then mi := 0
  else if FKey = 'narrow' then mi := 1;
  FPlan := mi;
  BuildHist(FMu[FPlan], FSig[FPlan]);
  Render;
  UpdateKpi;
end;

procedure TLayaCapabilityForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  BuildHist(FMu[FPlan], FSig[FPlan]);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaCapabilityForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'both';

  Caption := '每袋水泥都不缺斤少两，一年却白送 425 万（VCL）';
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
    LogLine(Format('start     : %s → μ %.3f / σ %.3f / Cpk %.2f',
      [PlanName(m), FMu[m], FSig[m], FCpk[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCapabilityForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaCapabilityForm.FormDestroy(Sender: TObject);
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

procedure TLayaCapabilityForm.BuildUi;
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
      Caption := '每袋水泥都不缺斤少两，一年却白送 425 万';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：水泥包装线按 50±0.5 kg 控制。质检每天抽检，结论永远是「全部合格」—— 确实没有一袋低于 49.5 kg，' +
        '少装要罚款。可财务年底一算，全年多发出去一万多吨水泥，白送四百多万。原因藏在分布形状里：均值 50.28 ' +
        '贴着上限跑，σ 0.135 还不小，5.2% 的袋子冲过 50.5。全部合格 ≠ 过程有能力 —— Cp 看宽度、Cpk 看偏心，' +
        '只看合格率的厂子永远发现不了这台秤在偷偷送钱。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该怎么调 ③【换方案】在三档调机间切换看分布变化';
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
      Caption := '过程能力图（直方图 + 规格线 + Cp/Cpk）/ 三档调机对比';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := 'Cpk 实际能力'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '超上限比例'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '白送/年'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '标准差 σ'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：该怎么调'; OnClick := btnAdviceClick;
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
        '两个数别搞混：' + sLineBreak +
        '· Cp = 公差宽度 / 6σ，只看「分布够不够窄」；' + sLineBreak +
        '· Cpk = 到最近规格限的距离 / 3σ，一看偏心就掉；' + sLineBreak +
        '· Cp 高、Cpk 低 = 机器精度够，就是没调正；' + sLineBreak +
        '· Cpk < 1.33 意味着每百万件可能出 60 件以上不良；' + sLineBreak +
        '· 「合格率 100%」只是抽样没抽到边，不代表过程稳；' + sLineBreak +
        '· 调中值管偏心，降 σ 管波动 —— 两头都得动，' + sLineBreak +
        '  只动一头，另一头就会回头咬人。';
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

procedure TLayaCapabilityForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaCapabilityForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
