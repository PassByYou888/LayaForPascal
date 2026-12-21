unit Laya_SpcDrift_Frm;
// ============================================================================
//  _247_Laya_SpcDrift - 控制图：漂移谁先抓到
//
//  行业痛点：质量部说"过程没超差啊，点都在控制限里"，可客户那边尺寸已经在
//  慢慢往上爬。单点 3σ 图对 1σ 的缓漂移几乎没有反应（要四十来个点才报），
//  等它报出来，已经出去几百件了。CUSUM / EWMA 是专门为这种"小步慢走"设计
//  的，但它们不是免费午餐：限值调小就抢时间，代价是稳定段天天假报。
//  这台把同一份数据同时喂给三种监控器，让"谁先抓到、代价多大"能摊开算。
//
//  模型：过程稳定 N(0,1)（σ 已知），第 41 点起均值整体上移 δ（单位 σ）。
//        ① Shewhart  单点 |z| > 3σ
//        ② EWMA      e_i = λz_i + (1−λ)e_{i−1}，λ=0.2，限 ±3σ√(λ/(2−λ))≈±1.0σ
//        ③ CUSUM     c⁺ = max(0, c⁺+z−k)，c⁻ = min(0, c⁻+z+k)，k=0.5，h=4
//        再跑 200 组重复，统计"平均滞后点数"和"稳定段假报率"（ARL0 的实测版）。
//  画面：三行并排的小控制图（同一横轴、同一纵轴），漂移起点一条绿虚线，
//        谁先越限谁红圈；底下一条条比"滞后多少个点"，最短的发亮。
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

  NPT     = 120;          // 一次抽 120 个点
  DSTART  = 40;           // 0 基：第 41 个点开始漂移
  NMON    = 3;            // Shewhart / EWMA / CUSUM
  MCG     = 200;          // 重复组数

  CT_X0 = 56; CT_X1 = 616;
  PT0   = 26;             // 第 1 张图上沿
  PHGT  = 160;            // 每张图占的高度（含标题）
  PLOTH = 120;            // 绘图区高
  YSC   = 12.0;           // 1 个 σ = 12 px（三张图共用一把尺，±4σ 占 96 px）

  EW_LAM = 0.2;
  EW_LIM = 1.0;           // 3·√(λ/(2−λ)) ≈ 1.0
  CU_K   = 0.5;
  CU_H   = 4.0;

  BAR_X0 = 96; BAR_MAX = 420;

type
  TLayaSpcDriftForm = class(TForm)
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

    FDelta: Double;                       // 当前漂移量（σ）
    FSeed: Cardinal;                      // 这次用的随机种子
    FZ: array[0..NPT - 1] of Double;      // 点值
    FEW: array[0..NPT - 1] of Double;     // EWMA 曲线
    FCP: array[0..NPT - 1] of Double;     // CUSUM 上累积
    FCN: array[0..NPT - 1] of Double;     // CUSUM 下累积
    FA: array[0..NMON - 1] of Integer;    // 首次报警点号（0=没报）

    FMCDone: Boolean;
    FMCLag: array[0..NMON - 1] of Double; // 200 组的平均滞后点数
    FMCFalse: array[0..NMON - 1] of Double; // 稳定段假报组数 / 200
    FMCCaught: array[0..NMON - 1] of Integer;

    FLayaPick: string;
    FTopProb: Double;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblMC, lblAdvice, lblRule: TLabel;
    btnDn, btnUp, btnReMC, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    function  RandU: Double;
    function  Gauss: Double;
    procedure GenSeries(const Delta: Double; const Seed: Cardinal);
    procedure Analyze;
    procedure RunMC;
    procedure Render;
    procedure Panel(const cv: TCanvas; idx: Integer);
    procedure PanelBar(const cv: TCanvas; idx: Integer);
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
    procedure btnDnClick(Sender: TObject);
    procedure btnUpClick(Sender: TObject);
    procedure btnReMCClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaSpcDriftForm: TLayaSpcDriftForm;

implementation

{$R *.dfm}

{ ------------------------------------------------------------------ 随机 --- }

function TLayaSpcDriftForm.RandU: Double;
begin
  // 自建 LCG：Delphi 12 的 Random 不再受全局 RandSeed 驱动
  FSeed := FSeed * 1103515245 + 12345;
  Result := ((FSeed shr 16) and $7FFF) / 32768;
  if Result < 1E-9 then Result := 1E-9;
end;

function TLayaSpcDriftForm.Gauss: Double;
var
  u1, u2: Double;
begin
  u1 := RandU; u2 := RandU;
  Result := Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

procedure TLayaSpcDriftForm.GenSeries(const Delta: Double; const Seed: Cardinal);
var
  i: Integer;
begin
  FSeed := Seed;
  for i := 0 to NPT - 1 do
    begin
      FZ[i] := Gauss;
      if i >= DSTART then FZ[i] := FZ[i] + Delta;
    end;
end;

// 三种监控器在同一串数据上的首次报警点号（0 = 没报）
function MonFirst(const z: array of Double; which: Integer): Integer;
var
  i, n: Integer;
  e, cp, cn: Double;
begin
  Result := 0; e := 0; cp := 0; cn := 0;
  n := Length(z);
  for i := 0 to n - 1 do
    begin
      if which = 0 then
        begin
          if Abs(z[i]) > 3.0 then begin Result := i + 1; Exit; end;
        end
      else if which = 1 then
        begin
          e := EW_LAM * z[i] + (1 - EW_LAM) * e;
          if Abs(e) > EW_LIM then begin Result := i + 1; Exit; end;
        end
      else
        begin
          cp := cp + z[i] - CU_K; if cp < 0 then cp := 0;
          cn := cn + z[i] + CU_K; if cn > 0 then cn := 0;
          if (cp > CU_H) or (cn < -CU_H) then begin Result := i + 1; Exit; end;
        end;
    end;
end;

procedure TLayaSpcDriftForm.Analyze;
var
  i: Integer;
  e, cp, cn: Double;
begin
  e := 0; cp := 0; cn := 0;
  for i := 0 to NPT - 1 do
    begin
      e := EW_LAM * FZ[i] + (1 - EW_LAM) * e;
      FEW[i] := e;
      cp := cp + FZ[i] - CU_K; if cp < 0 then cp := 0;
      cn := cn + FZ[i] + CU_K; if cn > 0 then cn := 0;
      FCP[i] := cp; FCN[i] := cn;
    end;
  for i := 0 to NMON - 1 do
    FA[i] := MonFirst(FZ, i);
end;

procedure TLayaSpcDriftForm.RunMC;
var
  g, i, first: Integer;
  z: array[0..NPT - 1] of Double;
  sum: array[0..NMON - 1] of Double;
  fals: array[0..NMON - 1] of Integer;
  caut: array[0..NMON - 1] of Integer;
  m: Integer;
  lag: Integer;
begin
  for m := 0 to NMON - 1 do begin sum[m] := 0; fals[m] := 0; caut[m] := 0; end;

  for g := 0 to MCG - 1 do
    begin
      FSeed := Cardinal(20261209 + g * 7919);
      for i := 0 to NPT - 1 do
        begin
          z[i] := Gauss;
          if i >= DSTART then z[i] := z[i] + FDelta;
        end;
      for m := 0 to NMON - 1 do
        begin
          first := MonFirst(z, m);
          if first = 0 then
            begin
              sum[m] := sum[m] + (NPT - DSTART);   // 没抓到算满 80 点
              Inc(caut[m]);
            end
          else if first <= DSTART then
            Inc(fals[m])                                 // 稳定段就报了 = 假报
          else
            begin
              lag := first - DSTART;
              sum[m] := sum[m] + lag;
              Inc(caut[m]);
            end;
        end;
    end;

  for m := 0 to NMON - 1 do
    begin
      FMCLag[m] := sum[m] / (MCG - fals[m]);        // 去掉假报组的平均滞后
      if FMCFalse[m] < 0 then FMCFalse[m] := 0;
      FMCFalse[m] := fals[m] / MCG;
      FMCCaught[m] := caut[m];
    end;
  FMCDone := True;
end;

{ ------------------------------------------------------------------ 画面 --- }

function MonName(idx: Integer): string;
begin
  case idx of
    0: Result := '单点 3σ';
    1: Result := 'EWMA λ0.2';
  else Result := 'CUSUM k0.5 h4';
  end;
end;

function MonColor(idx: Integer): TColor;
begin
  case idx of
    0: Result := RGB(96, 116, 150);
    1: Result := RGB(46, 134, 134);
  else Result := RGB(206, 126, 46);
  end;
end;

procedure TLayaSpcDriftForm.Render;
var
  cv: TCanvas;
  i: Integer;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('同一份 %d 个点，三种监控器：均值上移 %.2fσ，第 %d 点起漂移',
    [NPT, FDelta, DSTART + 1]));

  for i := 0 to NMON - 1 do Panel(cv, i);

  // ---- 底部：谁先抓到 ----
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00505050;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 488, '谁先抓到（漂移起点之后第几个点报的，越短越好）');

  for i := 0 to NMON - 1 do PanelBar(cv, i);

  // 贴到窗口上（画布是离屏位图，不贴上去窗口里是白的）
  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
    end;
end;

// 单张控制图
procedure TLayaSpcDriftForm.Panel(const cv: TCanvas; idx: Integer);
var
  top, y0, y1, ymid, x, y, i, px: Integer;
  v, lag: Integer;
  col: TColor;
begin
  top := PT0 + idx * PHGT;
  y0 := top + 18;
  y1 := y0 + PLOTH;
  ymid := (y0 + y1) div 2;
  col := MonColor(idx);

  // 标题 + 结论
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := col;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, top, MonName(idx));

  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  if FA[idx] = 0 then
    cv.TextOut(140, top, '120 个点都没报 —— 这条漂移它看不见')
  else if FA[idx] <= DSTART then
    cv.TextOut(140, top, Format('第 %d 点就报了，可那时还没漂 —— 是假报', [FA[idx]]))
  else
    cv.TextOut(140, top, Format('第 %d 点报（漂移后 %d 个点）', [FA[idx], FA[idx] - DSTART]));

  // 底色 + 边框
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 252, 253);
  cv.FillRect(Rect(CT_X0, y0, CT_X1, y1));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(226, 228, 232);
  cv.Pen.Width := 1;
  cv.Rectangle(CT_X0, y0, CT_X1 + 1, y1 + 1);

  // σ 网格（±1..±4）
  cv.Pen.Style := psDot;
  cv.Pen.Color := RGB(232, 234, 238);
  for v := -4 to 4 do
    if v <> 0 then
      begin
        y := ymid - Round(v * YSC);
        cv.MoveTo(CT_X0 + 1, y); cv.LineTo(CT_X1 - 1, y);
      end;
  cv.Pen.Style := psSolid;

  // 中心线
  cv.Pen.Color := RGB(190, 192, 198);
  cv.Pen.Width := 1;
  cv.MoveTo(CT_X0 + 1, ymid); cv.LineTo(CT_X1 - 1, ymid);

  // 控制限
  cv.Pen.Color := RGB(210, 120, 116);
  cv.Pen.Style := psDash;
  if idx = 0 then
    begin
      cv.MoveTo(CT_X0 + 1, ymid - Round(3 * YSC)); cv.LineTo(CT_X1 - 1, ymid - Round(3 * YSC));
      cv.MoveTo(CT_X0 + 1, ymid + Round(3 * YSC)); cv.LineTo(CT_X1 - 1, ymid + Round(3 * YSC));
    end
  else if idx = 1 then
    begin
      cv.MoveTo(CT_X0 + 1, ymid - Round(EW_LIM * YSC)); cv.LineTo(CT_X1 - 1, ymid - Round(EW_LIM * YSC));
      cv.MoveTo(CT_X0 + 1, ymid + Round(EW_LIM * YSC)); cv.LineTo(CT_X1 - 1, ymid + Round(EW_LIM * YSC));
    end
  else
    begin
      cv.MoveTo(CT_X0 + 1, ymid - Round(CU_H * YSC)); cv.LineTo(CT_X1 - 1, ymid - Round(CU_H * YSC));
      cv.MoveTo(CT_X0 + 1, ymid + Round(CU_H * YSC)); cv.LineTo(CT_X1 - 1, ymid + Round(CU_H * YSC));
    end;
  cv.Pen.Style := psSolid;

  // 漂移起点竖线
  px := CT_X0 + Round((DSTART / (NPT - 1)) * (CT_X1 - CT_X0));
  cv.Pen.Color := RGB(70, 160, 96);
  cv.Pen.Style := psDash;
  cv.MoveTo(px, y0 + 1); cv.LineTo(px, y1 - 1);
  cv.Pen.Style := psSolid;

  // 曲线 / 点
  if idx = 2 then
    begin
      // CUSUM 上下两条累积（画成柱状累加感）
      cv.Pen.Width := 2;
      cv.Pen.Color := RGB(220, 150, 70);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          if (FA[idx] > 0) and (i > FA[idx] + 2) then Break;   // 报过就不再往后堆，免得顶满画框
          y := ymid - Round(Min(FCP[i], 4.3) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Color := RGB(150, 120, 200);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(FCN[i], -4.3) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Width := 1;
    end
  else if idx = 1 then
    begin
      cv.Pen.Width := 2;
      cv.Pen.Color := col;
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(-4.4, Min(4.4, FEW[i])) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Width := 1;
    end
  else
    begin
      cv.Pen.Width := 1;
      cv.Pen.Color := RGB(150, 160, 178);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(-4.4, Min(4.4, FZ[i])) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(96, 116, 150);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(-4.4, Min(4.4, FZ[i])) * YSC);
          cv.Ellipse(x - 1, y - 1, x + 2, y + 2);
        end;
      cv.Brush.Style := bsClear;
    end;

  // 报警点标红
  if (FA[idx] > 0) and (FA[idx] <= NPT) then
    begin
      i := FA[idx] - 1;
      x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
      if idx = 2 then
        begin
          v := Round(Min(FCP[i], 4.3));
          if FCN[i] < -CU_H then v := Round(Max(FCN[i], -4.3));
        end
      else if idx = 1 then
        v := Round(Max(-4.4, Min(4.4, FEW[i])))
      else
        v := Round(Max(-4.4, Min(4.4, FZ[i])));
      y := ymid - Round(v * YSC);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := clWhite;
      cv.Pen.Color := RGB(200, 60, 56);
      cv.Pen.Width := 2;
      cv.Ellipse(x - 5, y - 5, x + 6, y + 6);
      cv.Brush.Color := RGB(200, 60, 56);
      cv.Ellipse(x - 2, y - 2, x + 3, y + 3);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Color := RGB(170, 50, 46);
      cv.Brush.Style := bsClear;
      if idx = 0 then cv.TextOut(Min(x + 10, CT_X1 - 40), y - 16, '报')
      else cv.TextOut(Min(x + 10, CT_X1 - 40), y + 6, '报');
    end;

  // 左轴刻度
  cv.Font.Size := 7;
  cv.Font.Color := $00808080;
  cv.Brush.Style := bsClear;
  if idx = 0 then
    begin
      cv.TextOut(CT_X0 - 20, ymid - Round(3 * YSC) - 5, '+3');
      cv.TextOut(CT_X0 - 20, ymid - 5, '0');
      cv.TextOut(CT_X0 - 20, ymid + Round(3 * YSC) - 5, '-3');
    end
  else if idx = 1 then
    begin
      cv.TextOut(CT_X0 - 22, ymid - Round(EW_LIM * YSC) - 5, '+1.0');
      cv.TextOut(CT_X0 - 20, ymid - 5, '0');
      cv.TextOut(CT_X0 - 22, ymid + Round(EW_LIM * YSC) - 5, '-1.0');
    end
  else
    begin
      cv.TextOut(CT_X0 - 20, ymid - Round(CU_H * YSC) - 5, '+4');
      cv.TextOut(CT_X0 - 20, ymid - 5, '0');
      cv.TextOut(CT_X0 - 20, ymid + Round(CU_H * YSC) - 5, '-4');
    end;
  cv.TextOut(CT_X1 - 26, y1 + 2, IntToStr(NPT));
  cv.TextOut(CT_X0 - 4, y1 + 2, '1');
end;

// 底部对比条
procedure TLayaSpcDriftForm.PanelBar(const cv: TCanvas; idx: Integer);
var
  y, lag, w, best: Integer;
  i: Integer;
  col: TColor;
begin
  y := 500 + idx * 16;
  col := MonColor(idx);

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, y, MonName(idx));

  best := -1;
  for i := 0 to NMON - 1 do
    if (FA[i] > DSTART) and ((best < 0) or (FA[i] < FA[best])) then best := i;

  if (FA[idx] = 0) then
    begin
      cv.Font.Size := 8;
      cv.Font.Color := RGB(150, 150, 150);
      cv.Brush.Style := bsClear;
      cv.TextOut(BAR_X0 + 4, y + 1, '没抓到（120 个点都过去了）');
      Exit;
    end;

  if FA[idx] <= DSTART then
    lag := 0
  else
    lag := FA[idx] - DSTART;

  w := Round(lag / 60 * BAR_MAX);
  if w < 3 then w := 3;

  cv.Brush.Style := bsSolid;
  if idx = best then cv.Brush.Color := col else cv.Brush.Color := RGB(206, 210, 218);
  cv.FillRect(Rect(BAR_X0, y + 2, BAR_X0 + w, y + 14));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := col;
  cv.Brush.Style := bsClear;
  if FA[idx] <= DSTART then
    cv.TextOut(BAR_X0 + w + 6, y, '假报（稳定段就弹了）')
  else
    cv.TextOut(BAR_X0 + w + 6, y, Format('%d 点', [lag]) +
      IfThen((best >= 0) and (FA[idx] = FA[best]), '  ← 最快', ''));
end;

procedure TLayaSpcDriftForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2fσ', [FDelta]);
  if FA[0] = 0 then lblV2.Caption := '没报'
  else if FA[0] <= DSTART then lblV2.Caption := '假报'
  else lblV2.Caption := '第 ' + IntToStr(FA[0]) + ' 点';
  if FA[1] = 0 then lblV3.Caption := '没报'
  else if FA[1] <= DSTART then lblV3.Caption := '假报'
  else lblV3.Caption := '第 ' + IntToStr(FA[1]) + ' 点';
  if FA[2] = 0 then lblV4.Caption := '没报'
  else if FA[2] <= DSTART then lblV4.Caption := '假报'
  else lblV4.Caption := '第 ' + IntToStr(FA[2]) + ' 点';

  if FMCDone then
    lblMC.Caption := Format('200 组重复：CUSUM 平均滞后 %.0f 点，稳定段假报 %d 组（%.0f%%）',
      [FMCLag[2], Round(FMCFalse[2] * MCG), FMCFalse[2] * 100])
  else
    lblMC.Caption := '200 组重复：还没跑（点【重跑 200 组】）';
end;

procedure TLayaSpcDriftForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('delta|%.3f', [FDelta]));
    sl.Add(Format('seed|%u', [FSeed]));
    sl.Add(Format('first_shewhart|%d', [FA[0]]));
    sl.Add(Format('first_ewma|%d', [FA[1]]));
    sl.Add(Format('first_cusum|%d', [FA[2]]));
    sl.Add(Format('mc_lag_shewhart|%.2f', [FMCLag[0]]));
    sl.Add(Format('mc_lag_ewma|%.2f', [FMCLag[1]]));
    sl.Add(Format('mc_lag_cusum|%.2f', [FMCLag[2]]));
    sl.Add(Format('mc_false_cusum|%.3f', [FMCFalse[2]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaSpcDriftForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

function TLayaSpcDriftForm.LocalKey: string;
begin
  // 判定以 200 组的平均滞后为准：单次抓得快只是运气，车间要的是"一般多久能抓到"
  if FMCDone then
    begin
      if FMCFalse[2] > 0.35 then Result := 'recalibrate'
      else if FMCLag[2] <= 15 then Result := 'stop'
      else Result := 'watch';
    end
  else
    begin
      if (FA[2] > DSTART) and (FA[2] - DSTART <= 15) then Result := 'stop'
      else Result := 'watch';
    end;
end;

function TLayaSpcDriftForm.VerdictText: string;
var
  lagS, lagE, lagC: Integer;
  sS: string;
begin
  if FA[0] = 0 then lagS := 999 else lagS := FA[0] - DSTART;
  if FA[1] = 0 then lagE := 999 else lagE := FA[1] - DSTART;
  if FA[2] = 0 then lagC := 999 else lagC := FA[2] - DSTART;
  if lagS > 900 then sS := '等到 120 点都没报' else sS := IntToStr(lagS) + ' 点';

  if FMCDone and (FMCFalse[2] > 0.35) then
    Result := Format('CUSUM 看着快，可 %d 组里有 %d 组在稳定段就假报：先把 h 调回 4.5 或查数据纯度',
      [MCG, Round(FMCFalse[2] * MCG)])
  else if FMCDone and (FMCLag[2] <= 15) then
    Result := Format('200 组里平均 %.0f 点就抓到，单点图这份数据要 %s —— 别等超差，现在就停线调机',
      [FMCLag[2], sS])
  else if lagC <= 40 then
    Result := Format('CUSUM 要 %d 点才抓到，δ 还偏小：先加抽检频次盯着', [lagC])
  else
    Result := Format('三种监控器都没及时抓到（δ=%.2fσ 太小）：只能靠加密集抽检或改测量分辨率', [FDelta]);
end;

{ ------------------------------------------------------------------ 交互 --- }

procedure TLayaSpcDriftForm.btnUpClick(Sender: TObject);
begin
  FDelta := FDelta + 0.25;
  if FDelta > 3.0 then FDelta := 3.0;
  GenSeries(FDelta, 20261209);
  Analyze;
  FMCDone := False;
  Render; UpdateKpi;
  LogLine(Format('delta     : %.2fσ → 单点 %d / EWMA %d / CUSUM %d', [FDelta, FA[0], FA[1], FA[2]]));
end;

procedure TLayaSpcDriftForm.btnDnClick(Sender: TObject);
begin
  FDelta := FDelta - 0.25;
  if FDelta < 0.25 then FDelta := 0.25;
  GenSeries(FDelta, 20261209);
  Analyze;
  FMCDone := False;
  Render; UpdateKpi;
  LogLine(Format('delta     : %.2fσ → 单点 %d / EWMA %d / CUSUM %d', [FDelta, FA[0], FA[1], FA[2]]));
end;

procedure TLayaSpcDriftForm.btnReMCClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  TLayaBusy.Show(Self, '正在跑 200 组…', '每组 120 个点，三种监控器各算一遍');
  FRunner.Start(MCWork, MCDone);
end;

procedure TLayaSpcDriftForm.MCWork;
begin
  RunMC;
end;

procedure TLayaSpcDriftForm.MCDone;
begin
  TLayaBusy.Hide(Self);
  Render; UpdateKpi;
  LogLine(Format('mc        : δ=%.2fσ，200 组 → 单点 %.0f / EWMA %.0f / CUSUM %.0f 点；CUSUM 假报 %.0f%%',
    [FDelta, FMCLag[0], FMCLag[1], FMCLag[2], FMCFalse[2] * 100]));
end;

{ ------------------------------------------------------------------ 服务 --- }

procedure TLayaSpcDriftForm.AttachService;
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

procedure TLayaSpcDriftForm.AttachWork;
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

procedure TLayaSpcDriftForm.AttachDone;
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

procedure TLayaSpcDriftForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaSpcDriftForm.btnAdviceClick(Sender: TObject);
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
    'A dimension on a grinding line is charted against a stable baseline with known sigma. ' +
    'From the 41st of 120 consecutive parts the process mean has shifted upward by %.2f sigma. ' +
    'Three monitors watch the same 120 points: (1) a classical individual-point chart with ' +
    '3-sigma limits, which first alarms at point %d; (2) an EWMA chart with lambda 0.2 and ' +
    'limits of plus/minus 3 sigma times sqrt(lambda/(2-lambda)), first alarm at point %d; ' +
    '(3) a tabular CUSUM with k = 0.5 sigma and h = 4 sigma, first alarm at point %d ' +
    '(0 means it never alarmed). Over %d repeated runs the average detection lag after the ' +
    'shift is %.0f points for CUSUM, and in %.0f percent of the runs CUSUM false-alarmed ' +
    'while the process was still in control. Question: should the shop stop the line and ' +
    'adjust the machine now, keep sampling and watch, or recalibrate the limits first?',
    [FDelta, FA[0], FA[1], FA[2], MCG, FMCLag[2], FMCFalse[2] * 100]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Decide what the quality engineer should do now, balancing scrap risk against nuisance alarms.');
  LayaChoiceOption(FQuestions.O['act'], 'stop', 'Stop the line and adjust the machine now');
  LayaChoiceOption(FQuestions.O['act'], 'watch', 'Keep sampling, the shift is too small to act on');
  LayaChoiceOption(FQuestions.O['act'], 'recalibrate', 'The limits or the data are wrong, recalibrate first');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在算这笔账…）';
  TLayaBusy.Show(Self, '正在判停线还是继续抽…', '模型看检出时间，本机重算 200 组');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaSpcDriftForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaSpcDriftForm.AdviceDone;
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
      '本机：' + LocalKey + sLineBreak + '不一致 —— 以 200 组的平均滞后为准';
end;

procedure TLayaSpcDriftForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        RunMC;
        LogLine(Format('selftest  : δ=%.2f → 单点 %d / EWMA %d / CUSUM %d；200 组滞后 %.0f/%.0f/%.0f，CUSUM 假报 %.0f%%（%s）',
          [FDelta, FA[0], FA[1], FA[2], FMCLag[0], FMCLag[1], FMCLag[2], FMCFalse[2] * 100, LocalKey]));

        FDelta := 0.5; GenSeries(FDelta, 20261209); Analyze; FMCDone := False; RunMC;
        LogLine(Format('selftest  : δ=0.50 → 单点 %d / EWMA %d / CUSUM %d；200 组滞后 %.0f/%.0f/%.0f（%s）',
          [FA[0], FA[1], FA[2], FMCLag[0], FMCLag[1], FMCLag[2], LocalKey]));

        FDelta := 2.0; GenSeries(FDelta, 20261209); Analyze; FMCDone := False; RunMC;
        LogLine(Format('selftest  : δ=2.00 → 单点 %d / EWMA %d / CUSUM %d；200 组滞后 %.0f/%.0f/%.0f（%s）',
          [FA[0], FA[1], FA[2], FMCLag[0], FMCLag[1], FMCLag[2], LocalKey]));

        FDelta := 1.0; GenSeries(FDelta, 20261209); Analyze; FMCDone := False; RunMC;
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

procedure TLayaSpcDriftForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FMCDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  FDelta := 1.0;
  FSeed := 20261209;

  Caption := '控制图 · 漂移谁先抓到（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  GenSeries(FDelta, FSeed);
  Analyze;
  RunMC;
  FLog.Write_('step       : series+mc ok');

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

  LogLine(Format('start     : δ=%.2fσ，单点 %d / EWMA %d / CUSUM %d → %s',
    [FDelta, FA[0], FA[1], FA[2], LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSpcDriftForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaSpcDriftForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaSpcDriftForm.BuildUi;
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
      Parent := pnlHeader; Left := 16; Top := 8; Caption := '控制图 · 漂移谁先抓到';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 38; AutoSize := False;
      WordWrap := True;
      Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：质量部说"点都在控制限里，没超差"，可尺寸已经在慢慢往上爬。单点 3σ 图对 1σ 的缓漂移要四十个点才反应，' +
        '等它报出来已经出去几百件。这台把同一份数据同时喂给三种监控器，看谁先抓到、代价是稳定段假报多少。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 74; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption :=
        '操作：① 【漂移 ±0.25σ】改缓漂移量 → ② 【重跑 200 组】看平均滞后与假报率 → ③ 【连接服务】后【让 laya 判】';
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
      Parent := pnlStage; Left := 10; Top := 3; Caption := '三种监控器 / 同一份 120 点 / 漂移起点';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '当前漂移（σ）'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '单点 3σ 抓到'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := 'EWMA 抓到'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := 'CUSUM 抓到'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 94; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblMC := TLabel.Create(Self);
  with lblMC do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 280; Height := 34;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00606060; Caption := '200 组重复：还没跑';
    end;

  btnDn := TButton.Create(Self);
  with btnDn do
    begin
      Parent := pnlRight; Left := 16; Top := 168; Width := 86; Height := 28;
      Caption := '漂移 −0.25σ'; OnClick := btnDnClick;
    end;
  btnUp := TButton.Create(Self);
  with btnUp do
    begin
      Parent := pnlRight; Left := 110; Top := 168; Width := 86; Height := 28;
      Caption := '漂移 +0.25σ'; OnClick := btnUpClick;
    end;
  btnReMC := TButton.Create(Self);
  with btnReMC do
    begin
      Parent := pnlRight; Left := 204; Top := 168; Width := 86; Height := 28;
      Caption := '重跑 200 组'; OnClick := btnReMCClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 204; Width := 130; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 160; Top := 204; Width := 130; Height := 28;
      Caption := '让 laya 判'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 242; Width := 280; Height := 84;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 330; Width := 280; Height := 270;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这台在算什么' + sLineBreak + sLineBreak +
        '· 过程稳定 N(0,1)，σ 已知；第 41 点起均值上移 δ。' + sLineBreak + sLineBreak +
        '· ① 单点 3σ：|z| > 3 就报。对 1σ 的漂移，' + sLineBreak +
        '  每个点只有 2% 多机会越限。' + sLineBreak + sLineBreak +
        '· ② EWMA：e = 0.2z + 0.8e，限 ±3σ√(λ/(2−λ))。' + sLineBreak +
        '  把最近几个点揉在一起，小漂移攒得起来。' + sLineBreak + sLineBreak +
        '· ③ CUSUM：c⁺ = max(0, c⁺ + z − 0.5)，' + sLineBreak +
        '  超过 4 就报。它专门盯"持续偏向一边"。' + sLineBreak + sLineBreak +
        '· 200 组重复 = 把 ARL 实测出来：能多快抓到、' + sLineBreak +
        '  稳定段假报几次。快和准是要花钱换的。' + sLineBreak + sLineBreak +
        '· 判据：假报 >35% → 先校准限；平均滞后 ≤15 点' + sLineBreak +
        '  → 停线调机；其余 → 加密抽检盯着。';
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

procedure TLayaSpcDriftForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaSpcDriftForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
