unit Laya_Tolstack_Frm;
// ============================================================================
//  _246_Laya_Tolstack - 尺寸链公差叠加：薄了还是厚了
//
//  行业痛点：减速箱端盖压下去，图纸上间隙 0.12 mm，四个零件公差一叠加，
//  按"最坏情况"算出来是 −0.02 mm —— 会顶死；可车间一万台里真正顶死的可能
//  只有几十台。到底要不要加严公差（每件成本涨）？还是按统计放行、靠首件
//  和选配兜住？这是设计、工艺、质量天天吵的那件事。
//
//  模型：链  gap = A − B − C − D，各尺寸 di = nominal ± tol，
//        最坏情况  gmin = nom − Σtol；
//        统计(RSS)  σ = sqrt(Σ (tol/√3)²)，P(gap<0) = Φ(−nom/σ)；
//        再跑 20 万次蒙特卡洛出真实分布（线程里算，遮 UI）。
//  画面：上面是四条公差带堆叠（绿=增环、红=减环），下面是间隙区间
//        （灰=最坏情况、蓝=±3σ）和 20 万件的直方图，0 左侧全红。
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

  PXMM = 1200.0;            // 1 mm = 1200 px（公差带用同一把尺）
  ZEROX = 320;              // 0 的画布 x

  NDIM = 4;
  MCN  = 200000;            // 蒙特卡洛样本数
  NBIN = 64;                // 直方图分箱

  HIST_X0 = 60; HIST_X1 = 600;
  HIST_Y0 = 360; HIST_Y1 = 468;   // 柱底 468，顶 360
  HIST_LO = -0.10; HIST_HI = 0.30;

type
  TDim = record
    Name: string;           // A 箱体
    Nom: Double;            // 名义
    Tol: Double;            // ±公差
    Sign: Integer;          // +1 增环 / −1 减环
    Note: string;
  end;

  TLayaTolstackForm = class(TForm)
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

    FDims: array[0..NDIM - 1] of TDim;
    FShimIdx: Integer;          // 垫片是第几个

    FNom, FTolSum, FGMin, FGMax: Double;   // 名义 / Σtol / 最坏下界 / 上界
    FSig, FPNeg: Double;                   // RSS σ / P(干涉)
    FMCDone: Boolean;
    FHist: array[0..NBIN - 1] of Integer;
    FMCMin, FMCMax, FMCPNeg: Double;
    FMCBelow: Integer;

    FLayaPick: string;
    FTopProb: Double;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnShimUp, btnShimDn, btnReMC, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure InitDims;
    procedure Recalc;
    procedure RunMC;
    function  Phi(const z: Double): Double;
    function  PEff: Double;
    function  ColOf(const v: Double): TColor;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure MCWork;
    procedure MCDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnShimUpClick(Sender: TObject);
    procedure btnShimDnClick(Sender: TObject);
    procedure btnReMCClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaTolstackForm: TLayaTolstackForm;

implementation

{$R *.dfm}

// 标准正态尾概率（Abramowitz-Stegun 7.1.26 的 erf 近似，误差 < 1.5e-7）
function TLayaTolstackForm.Phi(const z: Double): Double;
var
  t, y: Double;
  s: Integer;
begin
  t := Abs(z) / Sqrt(2);
  y := 1 + t * (0.0705230784 + t * (0.0422820123 + t * (0.0092705272 +
       t * (0.0001520143 + t * (0.0002765672 + t * 0.0000430638)))));
  y := 1 - 1 / (y * y * y * y * y * y * y * y * y * y * y * y * y * y * y * y);
  if z < 0 then s := -1 else s := 1;
  Result := 0.5 * (1 + s * y);
end;

function TLayaTolstackForm.PEff: Double;
begin
  // 判定用实测（20 万件里真顶死几件）；没跑过蒙特卡洛就用正态近似
  if FMCDone then Result := FMCPneg / 100 else Result := FPNeg;
end;

procedure TLayaTolstackForm.InitDims;
begin
  // 减速箱端盖轴向链：gap = A − B − C − D
  FDims[0].Name := 'A 箱体两止口'; FDims[0].Nom := 30.00; FDims[0].Tol := 0.05;
  FDims[0].Sign := 1;  FDims[0].Note := '铸件，公差大';
  FDims[1].Name := 'B 轴承宽';     FDims[1].Nom := 12.00; FDims[1].Tol := 0.03;
  FDims[1].Sign := -1; FDims[1].Note := '外购件，稳定';
  FDims[2].Name := 'C 隔套长';     FDims[2].Nom := 17.60; FDims[2].Tol := 0.04;
  FDims[2].Sign := -1; FDims[2].Note := '车削件';
  FDims[3].Name := 'D 调整垫片';   FDims[3].Nom := 0.28;  FDims[3].Tol := 0.02;
  FDims[3].Sign := -1; FDims[3].Note := '按选配装，可改';
  FShimIdx := 3;
end;

procedure TLayaTolstackForm.Recalc;
var
  i: Integer;
  s, ss: Double;
begin
  FNom := 0; FTolSum := 0; ss := 0;
  for i := 0 to NDIM - 1 do
    begin
      FNom := FNom + FDims[i].Sign * FDims[i].Nom;
      FTolSum := FTolSum + FDims[i].Tol;
      ss := ss + Sqr(FDims[i].Tol / Sqrt(3));
    end;
  FGMin := FNom - FTolSum;
  FGMax := FNom + FTolSum;
  FSig := Sqrt(ss);
  if FSig > 1e-9 then FPNeg := Phi(-FNom / FSig) else
    if FNom < 0 then FPNeg := 1 else FPNeg := 0;
end;

procedure TLayaTolstackForm.RunMC;
var
  i, k, b, seed: Integer;
  g, u: Double;
begin
  for b := 0 to NBIN - 1 do FHist[b] := 0;
  FMCBelow := 0; FMCMin := 1e9; FMCMax := -1e9;
  seed := 20261209;
  for k := 0 to MCN - 1 do
    begin
      g := 0;
      for i := 0 to NDIM - 1 do
        begin
          seed := (seed * 1103515245 + 12345) and $7FFFFFFF;
          u := seed / 2147483648.0;
          g := g + FDims[i].Sign * (FDims[i].Nom + FDims[i].Tol * (2 * u - 1));
        end;
      if g < FMCMin then FMCMin := g;
      if g > FMCMax then FMCMax := g;
      if g < 0 then Inc(FMCBelow);
      b := Trunc((g - HIST_LO) / (HIST_HI - HIST_LO) * NBIN);
      if (b >= 0) and (b < NBIN) then Inc(FHist[b]);
    end;
  FMCPNeg := FMCBelow * 100.0 / MCN;
  FMCDone := True;
end;

function TLayaTolstackForm.ColOf(const v: Double): TColor;
begin
  if v < 0 then
    Result := RGB(196, 60, 56)
  else if v < 0.05 then
    Result := RGB(224, 140, 60)
  else if v < 0.15 then
    Result := RGB(70, 160, 110)
  else
    Result := RGB(60, 120, 180);
end;

procedure TLayaTolstackForm.Render;
var
  cv: TCanvas;
  i, k, x, y, y2, bx, bw, bh: Integer;
  xi, xi2, v: Double;
  txt: string;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;
  cv.Pen.Width := 1;

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '公差 —— 四件一叠，薄了还是厚了');
  cv.Font.Size := 9; cv.Font.Style := []; cv.Font.Color := $00606060;
  cv.TextOut(16, 27, Format('名义间隙 %.3f mm，Σ公差 %.2f mm；灰条 = 最坏情况 %.3f…%.3f，蓝条 = ±3σ %.3f…%.3f',
    [FNom, FTolSum, FGMin, FGMax, FNom - 3 * FSig, FNom + 3 * FSig]));

  // ---------- 四条公差带 ----------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 52, '四件的公差带（同一把尺，绿=增环 红=减环）');
  cv.Font.Size := 9; cv.Font.Style := [];

  // 中轴
  cv.Pen.Color := $00D0D0D0;
  cv.MoveTo(ZEROX, 74); cv.LineTo(ZEROX, 228);

  for k := 0 to NDIM - 1 do
    begin
      y := 78 + k * 36;
      cv.Brush.Style := bsClear;
      cv.Font.Color := $00505050; cv.Font.Size := 9;
      cv.TextOut(16, y + 1, Format('%s  %.2f ±%.2f', [FDims[k].Name, FDims[k].Nom, FDims[k].Tol]));
      cv.Font.Color := $00808080; cv.Font.Size := 8;
      cv.TextOut(16, y + 15, FDims[k].Note);

      x := Round(ZEROX - FDims[k].Tol * PXMM);
      bw := Round(FDims[k].Tol * 2 * PXMM);
      cv.Brush.Style := bsSolid;
      if FDims[k].Sign > 0 then cv.Brush.Color := RGB(72, 150, 96)
      else cv.Brush.Color := RGB(196, 86, 78);
      cv.Pen.Color := cv.Brush.Color;
      cv.RoundRect(x, y, x + bw, y + 14, 6, 6);
      cv.Brush.Style := bsClear;
      cv.Font.Color := $00606060; cv.Font.Size := 8;
      cv.TextOut(x + bw + 4, y + 1, IfThen(FDims[k].Sign > 0, '+', '−'));
    end;

  // ---------- 间隙区间 ----------
  cv.Brush.Style := bsClear;
  cv.Pen.Color := $00C8C8C8;
  cv.MoveTo(16, 236); cv.LineTo(PW - 16, 236);

  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 242, '叠出来的间隙');
  cv.Font.Size := 9; cv.Font.Style := []; cv.Font.Color := $00606060;
  cv.TextOut(140, 243, '灰 = 最坏情况；蓝 = ±3σ 统计；红线 = 0（顶死）');

  // 刻度轴
  cv.Pen.Color := $00A0A0A0;
  cv.MoveTo(ZEROX - Round(0.10 * PXMM), 320);
  cv.LineTo(ZEROX + Round(0.15 * PXMM), 320);
  cv.Font.Size := 8; cv.Font.Color := $00808080;
  for i := -10 to 15 do
    if (i mod 5) = 0 then
      begin
        x := ZEROX + Round(i * 0.01 * PXMM);
        cv.Pen.Color := $00A0A0A0;
        cv.MoveTo(x, 313); cv.LineTo(x, 318);
        cv.TextOut(x - 12, 318, Format('%.2f', [i * 0.01]));
      end;

  // 最坏情况条
  x := ZEROX + Round(FGMin * PXMM);
  bw := Round((FGMax - FGMin) * PXMM);
  cv.Brush.Style := bsSolid; cv.Brush.Color := $00E8E4DC; cv.Pen.Color := $00D0CCC0;
  cv.RoundRect(x, 274, x + bw, 292, 6, 6);

  // ±3σ 条
  x := ZEROX + Round((FNom - 3 * FSig) * PXMM);
  bw := Round(6 * FSig * PXMM);
  cv.Brush.Color := $00E8D8C8; cv.Pen.Color := $00C8A888;
  cv.RoundRect(x, 302, x + bw, 316, 5, 5);
  cv.Brush.Style := bsClear;

  // 0 线
  cv.Pen.Color := $00B02020; cv.Pen.Width := 2;
  cv.MoveTo(ZEROX, 258); cv.LineTo(ZEROX, 316);
  cv.Pen.Width := 1;
  cv.Font.Color := $00B02020; cv.Font.Size := 8;
  cv.TextOut(ZEROX + 3, 260, '0');

  // 名义点
  x := ZEROX + Round(FNom * PXMM);
  cv.Brush.Color := $00202020; cv.Pen.Color := $00202020; cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 3, 270, x + 3, 276);
  cv.Brush.Style := bsClear;
  cv.TextOut(x - 10, 260, Format('%.3f', [FNom]));

  // ---------- 直方图 ----------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  if FMCDone then
    txt := Format('实测 %d 万件装出来的间隙分布', [MCN div 10000])
  else
    txt := '实测分布（还没算）';
  cv.TextOut(16, 342, txt);
  cv.Font.Size := 9; cv.Font.Style := []; cv.Font.Color := $00606060;
  cv.TextOut(250, 343, '柱高 = 件数；0 左边全部是装不进去的');

  bh := HIST_Y1 - HIST_Y0;
  cv.Pen.Color := $00C8C8C8;
  for i := 0 to 3 do
    begin
      y := HIST_Y1 - Round(i * bh / 3);
      cv.MoveTo(HIST_X0, y); cv.LineTo(HIST_X1, y);
    end;
  cv.Pen.Color := $00E0E0E0;
  cv.MoveTo(HIST_X0, HIST_Y1); cv.LineTo(HIST_X1, HIST_Y1);

  // 分箱
  if FMCDone then
    begin
      k := 0;
      for i := 0 to NBIN - 1 do if FHist[i] > k then k := FHist[i];
      if k < 1 then k := 1;
      bw := (HIST_X1 - HIST_X0) div NBIN;
      for i := 0 to NBIN - 1 do
        begin
          v := HIST_LO + (i + 0.5) * (HIST_HI - HIST_LO) / NBIN;
          y := HIST_Y1 - Round(FHist[i] / k * (bh - 4));
          x := HIST_X0 + i * bw;
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := ColOf(v);
          cv.Pen.Color := cv.Brush.Color;
          if y < HIST_Y1 then cv.Rectangle(x, y, x + bw - 1, HIST_Y1);
        end;
      cv.Brush.Style := bsClear;
    end;

  // 直方图 x 轴
  cv.Pen.Color := $00A0A0A0;
  cv.Font.Size := 8; cv.Font.Color := $00808080;
  for i := 0 to 4 do
    begin
      v := HIST_LO + i * (HIST_HI - HIST_LO) / 4;
      x := HIST_X0 + Round(i * (HIST_X1 - HIST_X0) / 4);
      cv.MoveTo(x, HIST_Y1); cv.LineTo(x, HIST_Y1 + 4);
      cv.TextOut(x - 14, HIST_Y1 + 6, Format('%.2f', [v]));
    end;
  cv.TextOut(HIST_X1 + 4, HIST_Y1 + 6, 'mm');

  // 0 竖线
  x := HIST_X0 + Round((0 - HIST_LO) / (HIST_HI - HIST_LO) * (HIST_X1 - HIST_X0));
  cv.Pen.Color := $00B02020; cv.Pen.Width := 2;
  cv.MoveTo(x, HIST_Y0 - 6); cv.LineTo(x, HIST_Y1);
  cv.Pen.Width := 1;
  cv.Font.Color := $00B02020; cv.Font.Size := 9;
  cv.TextOut(x + 4, HIST_Y0 + 2, '顶死');

  // 结论
  cv.Font.Size := 11; cv.Font.Style := [fsBold];
  if (FGMin >= 0) and (FPNeg < 0.005) then cv.Font.Color := $00306020
  else if FPneg >= 0.01 then cv.Font.Color := $00A05010
  else cv.Font.Color := $002020C0;
  cv.TextOut(16, 488, VerdictText);
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00707070;
  if FMCDone then
    cv.TextOut(16, 512, Format('蒙特卡洛：干涉 %d 件 / %d 件 = %.3f%%，范围 %.3f…%.3f mm',
      [FMCBelow, MCN, FMCPNeg, FMCMin, FMCMax]));

  imgBoard.Picture.Bitmap.Width := PW;
  imgBoard.Picture.Bitmap.Height := PH;
  imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
end;

procedure TLayaTolstackForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.3f', [FNom]);
  lblV2.Caption := Format('%.3f', [FGMin]);
  lblV3.Caption := Format('%.3f', [FNom - 3 * FSig]);
  if FMCDone then
    lblV4.Caption := Format('%.2f%%', [FMCPNeg])
  else
    lblV4.Caption := Format('%.2f%%', [FPNeg * 100]);
end;

procedure TLayaTolstackForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('shim|%.3f', [FDims[FShimIdx].Nom]));
    sl.Add(Format('nominal|%.4f', [FNom]));
    sl.Add(Format('tol_sum|%.4f', [FTolSum]));
    sl.Add(Format('worst_min|%.4f', [FGMin]));
    sl.Add(Format('sigma|%.5f', [FSig]));
    sl.Add(Format('p_analytic|%.5f', [FPNeg]));
    sl.Add(Format('p_mc|%.5f', [FMCPNeg / 100]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaTolstackForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

function TLayaTolstackForm.LocalKey: string;
begin
  if (FNom <= 0) or (FNom > 0.30) then Result := 'redesign'
  else if FPneg > 0.01 then Result := 'tighten'
  else Result := 'keep';
end;

function TLayaTolstackForm.VerdictText: string;
begin
  if FNom <= 0 then
    Result := Format('名义就只剩 %.3f mm：链本身算错了，先改设计（换薄垫片或减一个环）', [FNom])
  else if FNom > 0.30 then
    Result := Format('名义 %.3f mm 太大：轴向窜动、噪音都来了，垫片要加厚', [FNom])
  else if FPneg > 0.01 then
    Result := Format('统计也顶死 %.1f%%：加严公差，或把垫片按选配分档', [FPneg * 100])
  else if FGMin < 0 then
    Result := Format('最坏情况 %.3f 会顶死，但统计只有 %.2f%%：不必加严，靠首件和选配兜住', [FGMin, FPneg * 100])
  else
    Result := Format('最坏情况也是 %.3f mm，这条链是安全的，签字', [FGMin]);
end;

{ ------------------------------------------------------------------ 交互 --- }

procedure TLayaTolstackForm.btnShimUpClick(Sender: TObject);
begin
  FDims[FShimIdx].Nom := FDims[FShimIdx].Nom + 0.02;
  if FDims[FShimIdx].Nom > 0.60 then FDims[FShimIdx].Nom := 0.60;
  Recalc;
  LogLine(Format('shim      : 垫片加厚到 %.2f mm → 名义间隙 %.3f，最坏 %.3f，P %.2f%%',
    [FDims[FShimIdx].Nom, FNom, FGMin, FPneg * 100]));
  FMCDone := False;
  Render; UpdateKpi;
end;

procedure TLayaTolstackForm.btnShimDnClick(Sender: TObject);
begin
  FDims[FShimIdx].Nom := FDims[FShimIdx].Nom - 0.02;
  if FDims[FShimIdx].Nom < 0.02 then FDims[FShimIdx].Nom := 0.02;
  Recalc;
  LogLine(Format('shim      : 垫片减薄到 %.2f mm → 名义间隙 %.3f，最坏 %.3f，P %.2f%%',
    [FDims[FShimIdx].Nom, FNom, FGMin, FPneg * 100]));
  FMCDone := False;
  Render; UpdateKpi;
end;

procedure TLayaTolstackForm.btnReMCClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  TLayaBusy.Show(Self, '正在装 20 万件…', '每件抽 4 个尺寸，落在直方图上');
  FRunner.Start(MCWork, MCDone);
end;

procedure TLayaTolstackForm.MCWork;
begin
  RunMC;
end;

procedure TLayaTolstackForm.MCDone;
begin
  TLayaBusy.Hide(Self);
  Render; UpdateKpi;
  LogLine(Format('mc        : %d 件里 %d 件顶死 = %.3f%%（解析 %.3f%%）',
    [MCN, FMCBelow, FMCPneg, FPneg * 100]));
end;

{ ------------------------------------------------------------------ 服务 --- }

procedure TLayaTolstackForm.AttachService;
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

procedure TLayaTolstackForm.AttachWork;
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

procedure TLayaTolstackForm.AttachDone;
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

procedure TLayaTolstackForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaTolstackForm.btnAdviceClick(Sender: TObject);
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
    'An axial clearance chain in a gearbox end cover: clearance = A - B - C - D, where ' +
    'A = 30.00 +/-0.05, B = 12.00 +/-0.03, C = 17.60 +/-0.04 and D (a shim) = %.3f +/-0.02 mm. ' +
    'Nominal clearance is %.3f mm. Worst case (all tolerances at the bad end) gives %.3f mm, ' +
    'so the part can bind. Assuming each tolerance is uniformly distributed, the standard ' +
    'deviation of the clearance is %.4f mm and the probability of a negative clearance, ' +
    'i.e. the part cannot be assembled, is %.2f percent. ' +
    'A Monte Carlo run of %d assemblies shows %.2f percent binding. ' +
    'Question: keep as is and rely on first-piece inspection and shim selection, ' +
    'tighten the tolerances (costs money on every part), or redesign the chain?',
    [FDims[FShimIdx].Nom, FNom, FGMin, FSig, FPneg * 100, MCN, FMCPneg]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Decide what the process engineer should do about this clearance chain, balancing cost against the risk of unassemblable parts.');
  LayaChoiceOption(FQuestions.O['act'], 'keep', 'Accept the design, rely on first-piece check and shim selection');
  LayaChoiceOption(FQuestions.O['act'], 'tighten', 'Tighten tolerances, the binding rate is too high');
  LayaChoiceOption(FQuestions.O['act'], 'redesign', 'The nominal clearance itself is wrong, redesign the chain');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在算这笔账…）';
  TLayaBusy.Show(Self, '正在判加严还是放行…', '模型看概率，本机重算链');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaTolstackForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaTolstackForm.AdviceDone;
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
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 —— 以首件实测为准';
end;

procedure TLayaTolstackForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        RunMC;
        LogLine(Format('selftest  : 垫片 %.2f → 名义 %.3f，最坏 %.3f，σ %.4f，P解析 %.2f%%，P实测 %.2f%%（%s）',
          [FDims[FShimIdx].Nom, FNom, FGMin, FSig, FPneg * 100, FMCPneg, LocalKey]));
        FDims[FShimIdx].Nom := 0.34;
        Recalc; RunMC;
        LogLine(Format('selftest  : 垫片 0.34 → 名义 %.3f，最坏 %.3f，P解析 %.2f%%，P实测 %.2f%%（%s）',
          [FNom, FGMin, FPneg * 100, FMCPneg, LocalKey]));
        FDims[FShimIdx].Nom := 0.16;
        Recalc; RunMC;
        LogLine(Format('selftest  : 垫片 0.16 → 名义 %.3f，最坏 %.3f，P解析 %.2f%%，P实测 %.2f%%（%s）',
          [FNom, FGMin, FPneg * 100, FMCPneg, LocalKey]));
        FDims[FShimIdx].Nom := 0.28;
        Recalc; RunMC;
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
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

{ ------------------------------------------------------------------ 壳 --- }

procedure TLayaTolstackForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FMCDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '公差 · 薄了还是厚了（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  InitDims;
  Recalc;
  RunMC;
  FLog.Write_('step       : chain+mc ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : 垫片 %.2f，名义 %.3f，最坏 %.3f，P %.2f%% → %s',
    [FDims[FShimIdx].Nom, FNom, FGMin, FPneg * 100, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaTolstackForm.FormClose(Sender: TObject; var Action: TCloseAction);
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
    if FTimer <> nil then FTimer.Enabled := False;
    FLog.Write_('---- shut-down ----');
  finally
  end;
end;

procedure TLayaTolstackForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaTolstackForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 100;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8; Caption := '公差 · 薄了还是厚了';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 34; Width := 700; AutoSize := False;
      Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：减速箱端盖压下去，四个零件公差一叠，按"最坏情况"算会顶死，可一万台里真顶死的可能只有几十台。' +
        '加严公差每件都要涨钱 —— 这台把最坏情况和统计分布画在一起，让这笔账能吵明白。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 700; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption :=
        '操作：① 【垫片 −0.02】【垫片 +0.02】改链上那个可调环，看间隙怎么挪 → ② 【重算 20 万件】' +
        '跑蒙特卡洛，遮 UI 算完再画直方图 → ③ 【连接服务】后【让 laya 判】加严还是放行';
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
      Parent := Self; Left := 10; Top := 100; Width := 716; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3; Caption := '公差带 / 间隙区间 / 装配分布';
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
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 616;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '名义间隙 mm'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '最坏下界 mm'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 26; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '±3σ 下界 mm'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '装不进去的概率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnShimDn := TButton.Create(Self);
  with btnShimDn do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 86; Height := 28;
      Caption := '垫片 −0.02'; OnClick := btnShimDnClick;
    end;
  btnShimUp := TButton.Create(Self);
  with btnShimUp do
    begin
      Parent := pnlRight; Left := 110; Top := 128; Width := 86; Height := 28;
      Caption := '垫片 +0.02'; OnClick := btnShimUpClick;
    end;
  btnReMC := TButton.Create(Self);
  with btnReMC do
    begin
      Parent := pnlRight; Left := 204; Top := 128; Width := 86; Height := 28;
      Caption := '重算 20 万'; OnClick := btnReMCClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 130; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 160; Top := 164; Width := 130; Height := 28;
      Caption := '让 laya 判'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 204; Width := 280; Height := 100;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 310; Width := 280; Height := 300;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这台在算什么' + sLineBreak + sLineBreak +
        '· 链：gap = A − B − C − D，' + sLineBreak +
        '  A 30.00±0.05 箱体止口' + sLineBreak +
        '  B 12.00±0.03 轴承宽' + sLineBreak +
        '  C 17.60±0.04 隔套' + sLineBreak +
        '  D 0.28±0.02 垫片（可改）' + sLineBreak + sLineBreak +
        '· 最坏情况 gmin = nom − Σtol；' + sLineBreak +
        '· 统计 σ = √Σ(tol/√3)²（公差当均匀分布），' + sLineBreak +
        '  P(干涉) = Φ(−nom/σ)；' + sLineBreak +
        '· 再跑 20 万次抽样，用直方图对账。' + sLineBreak + sLineBreak +
        '· 判据：名义 ≤0 或 >0.30 → 改设计；' + sLineBreak +
        '  P > 1% → 加严公差；' + sLineBreak +
        '  其余 → 放行，靠首件和选配。';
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
end;

procedure TLayaTolstackForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaTolstackForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
