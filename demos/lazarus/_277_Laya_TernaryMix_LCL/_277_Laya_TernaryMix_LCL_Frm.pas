unit _277_Laya_TernaryMix_LCL_Frm;
// ============================================================================
//  _277_Laya_TernaryMix - three materials, no sound body, every test bar cracks
//
//  A ceramics plant blends kaolin, feldspar and quartz. The master's recipe is
//  ten years old: 48 kaolin, 32 feldspar, 20 quartz. It is stable but kaolin
//  costs 1200 CNY a ton and is half the material bill. Purchasing simply cut
//  kaolin to 28 and topped up with cheap quartz to 42: the bill dropped 22
//  percent, but in the kiln the body never matured and warped, and flexural
//  strength fell from 48 to 30.
//
//  The hard part: the three always sum to 100 percent, so moving one moves the
//  other two. A two-way table cannot express that - only a ternary plot can,
//  spreading the whole mixing space over one equilateral triangle, marking the
//  firing window as a band, then finding the cheapest point inside the band.
//
//  Visual: ternary plot. The three vertices are 100 percent of one material,
//  any interior point is a mix. Fill colour is firing maturity (green inside the
//  window, orange under-fired and water-hungry, violet over-fired and warped),
//  two parallel dashed lines are cost iso-lines, three dots are the candidates.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); the source's
//  PtOf(K + STEP, ...) writes x2/y2 that are then never read - kept as written.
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

  // triangle vertices: kaolin on top, feldspar bottom-left, quartz bottom-right
  APX = 320; APY = 78;
  BLX = 104; BLY = 396;
  BRX = 536; BRY = 396;

  KILN = 1200.0;        // kiln temperature after the energy retrofit
  KMIN = 25.0;          // kaolin floor: below this the body has no plasticity
  QMAX = 50.0;          // quartz ceiling: above this the body is too brittle

  // material prices, CNY per ton
  PK = 12.0;            // kaolin 1200
  PF = 5.0;             // feldspar 500
  PQ = 2.5;             // quartz 250

  COST_CAP = 700.0;     // purchasing cost ceiling

  PLAN_K: array[0..NPLAN-1] of Double = (48, 28, 27);
  PLAN_F: array[0..NPLAN-1] of Double = (32, 30, 23);
  PLAN_Q: array[0..NPLAN-1] of Double = (20, 42, 50);

type
  TLayaTernaryMixForm = class(TForm)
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

    FCost: array[0..NPLAN-1] of Double;
    FTreq: array[0..NPLAN-1] of Double;
    FMor:  array[0..NPLAN-1] of Double;
    FWarp: array[0..NPLAN-1] of Double;
    FWa:   array[0..NPLAN-1] of Double;
    FBestCost: Double;                  // cheapest compliant mix in the triangle

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  PlanTag(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  TReq(const K, F, Q: Double): Double;
    function  MorOf(const K, F, Q, d: Double): Double;
    function  WarpOf(const d: Double): Double;
    function  WaOf(const d: Double): Double;
    function  CostOf(const K, F, Q: Double): Double;
    function  Verdict(const K, F, Q, d, mor: Double): Integer;   // 0 ok, 1 under, 2 over, 3 weak, 4 forming
    procedure PtOf(const K, F: Double; var X, Y: Integer);
    procedure Render;
    procedure DrawTriangle(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
  LayaTernaryMixForm: TLayaTernaryMixForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

function TLayaTernaryMixForm.TReq(const K, F, Q: Double): Double;
begin
  // feldspar is the strongest flux, quartz helps a little, kaolin is refractory
  Result := 1300.0 - 3.6 * F - 0.9 * Q + 0.7 * K;
end;

function TLayaTernaryMixForm.MorOf(const K, F, Q, d: Double): Double;
begin
  // flexural strength: more quartz is more brittle, further from the firing
  // temperature is looser
  Result := 48.0 - 0.18 * Q - 0.55 * Abs(d) + 0.08 * K;
end;

function TLayaTernaryMixForm.WarpOf(const d: Double): Double;
begin
  // only over-firing warps; under-firing just absorbs water (d < 0 means over)
  if d < 0 then Result := 0.018 * (-d) else Result := 0;
end;

function TLayaTernaryMixForm.WaOf(const d: Double): Double;
begin
  // under-firing absorbs deeply (d > 0 means under)
  if d > 0 then Result := 0.10 + 0.055 * d else Result := 0.10;
end;

function TLayaTernaryMixForm.CostOf(const K, F, Q: Double): Double;
begin
  Result := PK * K + PF * F + PQ * Q;
end;

function TLayaTernaryMixForm.Verdict(const K, F, Q, d, mor: Double): Integer;
begin
  if (K < KMIN) or (Q > QMAX) then Result := 4        // forming: no plasticity / too brittle
  else if WarpOf(d) > 0.35 then Result := 2           // over-fired: warpage out of limits
  else if WaOf(d) > 0.5 then Result := 1              // under-fired: absorption out of limits
  else if mor < 35.0 then Result := 3                 // fired but not strong enough
  else Result := 0;
end;

procedure TLayaTernaryMixForm.SetupData;
begin
  // everything is derived from the mix plus the empirical model, nothing to load
end;

procedure TLayaTernaryMixForm.ComputeAll;
const
  STEP = 1.0;
var
  m: Integer;
  K, F, Q, d: Double;
begin
  for m := 0 to NPLAN-1 do
    begin
      K := PLAN_K[m]; F := PLAN_F[m]; Q := PLAN_Q[m];
      FTreq[m] := TReq(K, F, Q);
      d := FTreq[m] - KILN;
      FMor[m] := MorOf(K, F, Q, d);
      FWarp[m] := WarpOf(d);
      FWa[m] := WaOf(d);
      FCost[m] := CostOf(K, F, Q);
    end;

  // sweep the whole triangle for the cheapest compliant mix - that is the whole
  // point of drawing the map
  FBestCost := 1E9;
  K := 0;
  while K <= 100 do
    begin
      F := 0;
      while K + F <= 100 do
        begin
          Q := 100 - K - F;
          d := TReq(K, F, Q) - KILN;
          if (K >= KMIN) and (Q <= QMAX) and
             (Verdict(K, F, Q, d, MorOf(K, F, Q, d)) = 0) and
             (CostOf(K, F, Q) < FBestCost) then
            FBestCost := CostOf(K, F, Q);
          F := F + STEP;
        end;
      K := K + STEP;
    end;

  FPlan := 2;
end;

procedure TLayaTernaryMixForm.PickLocal;
begin
  FKey := 'balanced';
end;

function TLayaTernaryMixForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FMor[m] >= 35.0) and (FWarp[m] <= 0.35) and (FCost[m] <= COST_CAP) and
            (PLAN_K[m] >= KMIN) and (PLAN_Q[m] <= QMAX) and (FWa[m] <= 0.5);
end;

function TLayaTernaryMixForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 砍高岭土补石英：28 / 30 / 42';
    2: Result := '③ 相图上找最低合格点：27 / 23 / 50';
  else
    Result := '① 老师傅配方：48 / 32 / 20';
  end;
end;

function TLayaTernaryMixForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 28 / 30 / 42';
    2: Result := '③ 27 / 23 / 50';
  else
    Result := '① 48 / 32 / 20';
  end;
end;

function TLayaTernaryMixForm.PlanTag(const m: Integer): string;
begin
  case m of
    1: Result := '降本';
    2: Result := '寻优';
  else
    Result := '沿用';
  end;
end;

function TLayaTernaryMixForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'cheap';
    2: Result := 'balanced';
  else
    Result := 'trad';
  end;
end;

function TLayaTernaryMixForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'cheap' then Result := 1
  else if k = 'balanced' then Result := 2
  else Result := 0;
end;

procedure TLayaTernaryMixForm.PtOf(const K, F: Double; var X, Y: Integer);
var
  Q: Double;
begin
  Q := 100 - K - F;
  X := Round((K * APX + F * BLX + Q * BRX) / 100);
  Y := Round((K * APY + F * BLY + Q * BRY) / 100);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaTernaryMixForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  %.0f 元/吨  ·  抗折 %.1f MPa  ·  翘曲 %.2f  ·  吸水 %.2f%%',
    [ShortName(FPlan), FCost[FPlan], FMor[FPlan], FWarp[FPlan], FWa[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, '三元相图：三个顶点是三种料的 100%，三角形里每一点是一个配比。绿 = 三条判据全过，橙 = 欠烧，紫 = 过烧，灰 = 成型不良。');

  FStage := 'triangle';
  DrawTriangle(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaTernaryMixForm.DrawTriangle(const cv: TCanvas);
const
  STEP = 2.0;
var
  K, F, Q, d, mor: Double;
  x, y, x2, y2, i, m: Integer;
  c: Double;
  v: Integer;
  px, py: Integer;
begin
  // 1. fill the lattice by firing maturity
  K := 3;
  while K <= 97 do
    begin
      F := 3;
      while K + F <= 97 do
        begin
          Q := 100 - K - F;
          d := TReq(K, F, Q) - KILN;
          mor := MorOf(K, F, Q, d);
          v := Verdict(K, F, Q, d, mor);
          PtOf(K, F, x, y);
          PtOf(K + STEP, F, x2, y2);
          if x2 <= x then x2 := x + 6;
          if y2 <= y then y2 := y + 6;
          cv.Brush.Style := bsSolid;
          case v of
            0: cv.Brush.Color := MakeRGB(198, 232, 206);      // pass
            1: cv.Brush.Color := MakeRGB(252, 224, 202);      // under-fired
            2: cv.Brush.Color := MakeRGB(228, 220, 246);      // over-fired
            3: cv.Brush.Color := MakeRGB(238, 234, 224);      // too weak
          else
            cv.Brush.Color := MakeRGB(233, 231, 228);         // forming defect
          end;
          cv.FillRect(Rect(x - 4, y - 4, x + 5, y + 5));
          F := F + STEP;
        end;
      K := K + STEP;
    end;
  cv.Brush.Style := bsClear;

  // 2. cost iso-lines: 12K + 5F + 2.5Q = c with Q = 100-K-F, so 9.5K + 2.5F = c - 250
  cv.Font.Size := 7;
  for i := 0 to 2 do
    begin
      case i of
        0: c := 640;
        1: c := COST_CAP;
      else
        c := 780;
      end;
      if i = 1 then
        begin
          cv.Pen.Color := MakeRGB(196, 122, 96);
          cv.Pen.Width := 1;
          cv.Pen.Style := psDash;
        end
      else
        begin
          cv.Pen.Color := MakeRGB(212, 210, 204);
          cv.Pen.Width := 1;
          cv.Pen.Style := psDash;
        end;
      // take both ends at F = 10 and F = 45
      F := 10;
      K := (c - 250 - 2.5 * F) / 9.5;
      PtOf(K, F, x, y);
      F := 45;
      K := (c - 250 - 2.5 * F) / 9.5;
      PtOf(K, F, x2, y2);
      cv.MoveTo(x, y);
      cv.LineTo(x2, y2);
      cv.Pen.Style := psSolid;
      if i = 1 then
        begin
          cv.Font.Color := MakeRGB(180, 100, 74);
          cv.Font.Style := [fsBold];
          cv.TextOut(x2 + 4, y2 - 6, '700 元上限');
          cv.Font.Style := [];
        end;
    end;

  // 3. triangle frame
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(150, 156, 168);
  cv.Pen.Width := 2;
  cv.MoveTo(APX, APY); cv.LineTo(BLX, BLY);
  cv.LineTo(BRX, BRY); cv.LineTo(APX, APY);

  // 4. vertex labels
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(60, 64, 72);
  cv.TextOut(APX - 36, APY - 26, '高岭土 100%');
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 108, 70);
  cv.TextOut(APX - 28, APY - 13, '1200 元/吨');
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(150, 100, 60);
  cv.TextOut(BLX - 8, BLY + 6, '长石 100%');
  cv.TextOut(BRX - 96, BRY + 6, '石英 100%');
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 108, 70);
  cv.TextOut(BLX - 4, BLY + 22, '500 元/吨 · 熔剂，越多越好烧');
  cv.Font.Color := MakeRGB(70, 108, 150);
  cv.TextOut(BRX - 108, BRY + 22, '250 元/吨 · 骨架，多了变脆');

  // 5. the three candidate mixes
  cv.Font.Size := 8;
  for m := 0 to NPLAN-1 do
    begin
      PtOf(PLAN_K[m], PLAN_F[m], px, py);
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(46, 132, 92)
      else cv.Brush.Color := MakeRGB(200, 84, 74);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Ellipse(px - 6, py - 6, px + 6, py + 6);
      cv.Brush.Style := bsClear;
      cv.Pen.Width := 1;
      cv.Pen.Color := MakeRGB(60, 60, 60);
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00202020);
      cv.TextOut(px + 9, py - 6, Format('%d', [m + 1]));
      cv.Font.Style := [];
    end;

  // 6. legend in the empty lower left
  x := 16; y := 96;
  cv.Font.Size := 7;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(198, 232, 206);
  cv.FillRect(Rect(x, y, x + 10, y + 9));
  cv.Brush.Color := MakeRGB(252, 224, 202);
  cv.FillRect(Rect(x, y + 12, x + 10, y + 21));
  cv.Brush.Color := MakeRGB(228, 220, 246);
  cv.FillRect(Rect(x, y + 24, x + 10, y + 33));
  cv.Brush.Color := MakeRGB(238, 234, 224);
  cv.FillRect(Rect(x, y + 36, x + 10, y + 45));
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(x + 13, y - 1, '合格（三条判据全过）');
  cv.TextOut(x + 13, y + 11, '欠烧：吸水率超标');
  cv.TextOut(x + 13, y + 23, '过烧：翘曲超 0.35');
  cv.TextOut(x + 13, y + 35, '强度不足 / 成型不良');
end;

procedure TLayaTernaryMixForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 436, '三档配方：每吨成本（越短越省，红线 = 采购上限 700 元）');

  x0 := 268;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 454 + m * 20;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round((FCost[m] - 520) / 300 * 130);
      if w < 2 then w := 2;
      if w > 130 then w := 130;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(x0, y0, x0 + w, y0 + 16));
      cv.Brush.Style := bsClear;

      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.TextOut(412, y0 + 1, Format('%.0f 元 · 强度 %.1f · 翘曲 %.2f',
        [FCost[m], FMor[m], FWarp[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  cv.Pen.Width := 1;
  y0 := x0 + Round((COST_CAP - 520) / 300 * 130);
  cv.MoveTo(y0, 448);
  cv.LineTo(y0, 512);
end;

procedure TLayaTernaryMixForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 512, '结论：老师傅配方烧得最稳（强度 48、零翘曲），但每吨 786 元 —— 高岭土 1200 元/吨，占成本 61%。');
  cv.TextOut(14, 527, '砍高岭土补石英到 28/30/42：料钱省到 591 元，但熔剂没跟着调，坯体过烧 26℃、翘曲 0.47，出窑是废品。');
  cv.TextOut(14, 542, '判据：强度 ≥35、翘曲 ≤0.35、吸水 ≤0.5、成本 ≤700、高岭土 ≥25、石英 ≤50 —— 只有 ③ 全过。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaTernaryMixForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 元', [FCost[FPlan]]);
  lblV2.Caption := Format('%.1f MPa', [FMor[FPlan]]);
  lblV3.Caption := Format('%.2f', [FWarp[FPlan]]);
  if FBestCost < 1E8 then
    lblV4.Caption := Format('%.0f 元', [FBestCost])
  else
    lblV4.Caption := '—';

  lblRule.Caption :=
    '为什么不能拿两维表算：' + LineEnding +
    '· 三种料加起来必须 100%，改一个另两个一起动；' + LineEnding +
    '· 高岭土 1200 元/吨，占配方成本的 60% 以上；' + LineEnding +
    '· 长石是熔剂，少了坯体烧不熟、吸水率飙升；' + LineEnding +
    '· 石英是骨架，多了变脆、过烧还翘曲；' + LineEnding +
    '· 窑温改完只能到 1200℃，窗口只有 ±12℃；' + LineEnding +
    '· 合格区在相图里是一条斜带 —— 带子里最便宜那点，' + LineEnding +
    '  就是「又省又不出废品」的唯一答案。';
end;

procedure TLayaTernaryMixForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('plan,k,f,q,cost_yuan,t_req,mor_mpa,warp_mmcm,wa_pct,ok');
    for m := 0 to NPLAN-1 do
      sl.Add(Format('%d,%.0f,%.0f,%.0f,%.1f,%.1f,%.2f,%.3f,%.3f,%d',
        [m+1, PLAN_K[m], PLAN_F[m], PLAN_Q[m], FCost[m], FTreq[m], FMor[m], FWarp[m], FWa[m], Ord(OkPlan(m))]));
    sl.Add('#level,best_cost_yuan');
    sl.Add(Format('best,%.1f', [FBestCost]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaTernaryMixForm.SaveScreenshot;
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

procedure TLayaTernaryMixForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaTernaryMixForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaTernaryMixForm.AttachService;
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

procedure TLayaTernaryMixForm.AttachWork;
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

procedure TLayaTernaryMixForm.AttachDone;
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

procedure TLayaTernaryMixForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaTernaryMixForm.btnAdviceClick(Sender: TObject);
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
    'A ceramics plant blends three raw materials: kaolin, feldspar and quartz, and the three ' +
    'always add up to one hundred percent, so changing one forces the other two to move. Kaolin ' +
    'costs one thousand two hundred CNY per ton and gives plasticity; feldspar costs five hundred ' +
    'and is the flux that lowers the required firing temperature; quartz costs two hundred fifty ' +
    'and is the skeleton but makes the body brittle. The kiln runs at %.0f degrees after the ' +
    'energy retrofit, and a body only fires correctly when the required temperature sits at the ' +
    'kiln. The legacy recipe is forty-eight kaolin, thirty-two feldspar and twenty quartz: it ' +
    'fires perfectly with flexural strength %.1f MPa and no warpage, but costs %.0f CNY per ton. ' +
    'Purchasing cut kaolin to twenty-eight and made up with quartz at forty-two: cost falls to ' +
    '%.0f but the required temperature drops twenty-six degrees below the kiln, so the body is ' +
    'over-fired, strength collapses to %.1f MPa and warpage reaches %.2f millimetres per ' +
    'centimetre. A scan of the whole ternary space, keeping kaolin at or above %.0f percent and ' +
    'quartz at or below fifty percent so the body still forms, found the cheapest mix that fires ' +
    'correctly: twenty-seven kaolin, twenty-three feldspar and fifty quartz, costing %.0f CNY per ' +
    'ton with strength %.1f and warpage %.2f. ' +
    'Procurement requires cost at most seven hundred CNY per ton, strength at least thirty-five ' +
    'MPa, warpage at most zero point three five and water absorption at most zero point five. ' +
    'Question: which recipe should the plant run?',
    [KILN, FMor[0], FCost[0], FCost[1], FMor[1], FWarp[1], KMIN, FCost[2], FMor[2], FWarp[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the body recipe for the plant.');
  LayaChoiceOption(FQuestions.O['act'], 'trad',
    'Keep the legacy forty-eight thirty-two twenty mix, which fires cleanly and never warps but ' +
    'costs eighty-six CNY above the procurement cap');
  LayaChoiceOption(FQuestions.O['act'], 'cheap',
    'Cut kaolin to twenty-eight and fill with quartz to forty-two, which hits the cost target but ' +
    'over-fires the body, drops strength below thirty and warps the tiles');
  LayaChoiceOption(FQuestions.O['act'], 'balanced',
    'Run the twenty-seven twenty-three fifty mix found by scanning the ternary space, which fires at ' +
    'the kiln, holds strength above thirty-five, keeps warpage low and saves one hundred ninety-six ' +
    'CNY per ton');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 成本 %.0f 元 / 强度 %.2f / 翘曲 %.3f（达标 %d）',
    [FKey, FCost[mi], FMor[mi], FWarp[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在算配比…）';
  TLayaBusy.Show(Self, '正在算相图…', '三角空间 × 3 档配方');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaTernaryMixForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaTernaryMixForm.AdviceDone;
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
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaTernaryMixForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaTernaryMixForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 窑温 %.0f℃ / 高岭土下限 %.0f / 合格区最低成本 %.0f 元',
          [KILN, KMIN, FBestCost]));
        for m := 0 to NPLAN-1 do
          LogLine(Format('selftest  : %s → 成本 %.0f 元 / 强度 %.2f / 翘曲 %.3f / 吸水 %.3f（达标 %d）',
            [PlanName(m), FCost[m], FMor[m], FWarp[m], FWa[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 2;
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

procedure TLayaTernaryMixForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'balanced';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    SetupData;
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

    for m := 0 to NPLAN-1 do
      LogLine(Format('start     : %s → 成本 %.0f 元 / 强度 %.1f / 翘曲 %.2f',
        [PlanName(m), FCost[m], FMor[m], FWarp[m]]));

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

procedure TLayaTernaryMixForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaTernaryMixForm.FormDestroy(Sender: TObject);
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

procedure TLayaTernaryMixForm.LayoutAll;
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

procedure TLayaTernaryMixForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
