unit TernaryMix;
// ============================================================================
//  _277_Laya_TernaryMix - 三种料配不出好坯，试片全裂
//
//  痛点：陶瓷（或耐火材料）厂把高岭土、长石、石英三样料按比例混。老师傅的
//  配方是十年前试出来的：高岭土 48、长石 32、石英 20，稳是稳，但高岭土
//  1200 元/吨，占了一半料钱。采购想降本，直接把贵的高岭土砍到 30、拿便宜
//  石英补到 40 —— 料钱是降了 22%，可一进窑就出问题：石英多、熔剂少，坯体
//  烧不熟还在窑里翘，出窑一片变形，抗折从 48 掉到 30。
//
//  真正的难点是：三样料加起来必须 100%，改一个必然动另外两个。两维表算不出
//  来，只能画三元相图 —— 整个配比空间铺在一张等边三角形里，把「烧成窗口」
//  那条带子标出来，再在上面找「带子里最便宜的那个点」。
//
//  视觉：三元相图（ternary plot）。三个顶点是三种料的 100%，三角形内任一点
//  是一个配比。底色 = 烧成熟度（绿 = 落在烧成窗口，橙 = 欠烧吸水，紫 = 过烧
//  翘曲），两条平行虚线 = 成本等值线，三个圆点 = 三档候选配方。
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

  // 三角形三个顶点（高岭土在上、长石左下、石英右下）
  APX = 320; APY = 78;
  BLX = 104; BLY = 396;
  BRX = 536; BRY = 396;

  KILN = 1200.0;        // 窑温（节能改造后只能烧到 1200）
  KMIN = 25.0;          // 高岭土下限：少于 25% 坯体没塑性，成型就裂
  QMAX = 50.0;          // 石英上限：多于 50% 坯体太脆

  // 料价（元/吨）
  PK = 12.0;            // 高岭土 1200 元/吨
  PF = 5.0;             // 长石 500
  PQ = 2.5;             // 石英 250

  COST_CAP = 700.0;     // 采购给的成本上限

  PLAN_K: array[0..NPLAN-1] of Double = (48, 28, 27);
  PLAN_F: array[0..NPLAN-1] of Double = (32, 30, 23);
  PLAN_Q: array[0..NPLAN-1] of Double = (20, 42, 50);

type
  TLayaTernaryMixForm = class(TForm)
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

    FCost: array[0..NPLAN-1] of Double;
    FTreq: array[0..NPLAN-1] of Double;
    FMor:  array[0..NPLAN-1] of Double;
    FWarp: array[0..NPLAN-1] of Double;
    FWa:   array[0..NPLAN-1] of Double;
    FBestCost: Double;                  // 合格区里的最低成本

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
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  PlanTag(const m: Integer): string;
    function  TReq(const K, F, Q: Double): Double;
    function  MorOf(const K, F, Q, d: Double): Double;
    function  WarpOf(const d: Double): Double;
    function  WaOf(const d: Double): Double;
    function  CostOf(const K, F, Q: Double): Double;
    function  Verdict(const K, F, Q, d, mor: Double): Integer;   // 0 合格 1 欠烧 2 过烧 3 强度 4 成型不良
    procedure PtOf(const K, F: Double; var X, Y: Integer);
    procedure Render;
    procedure DrawTriangle(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
  LayaTernaryMixForm: TLayaTernaryMixForm;

implementation

{$R *.dfm}

procedure TLayaTernaryMixForm.SetupData;
begin
  // 数据全部由配比 + 经验模型算，这里只留一个入口
end;

function TLayaTernaryMixForm.TReq(const K, F, Q: Double): Double;
begin
  // 长石是最强的熔剂，石英轻微助熔，高岭土耐火
  Result := 1300.0 - 3.6 * F - 0.9 * Q + 0.7 * K;
end;

function TLayaTernaryMixForm.MorOf(const K, F, Q, d: Double): Double;
begin
  // 抗折：石英越多越脆，偏离烧成温度越远越松
  Result := 48.0 - 0.18 * Q - 0.55 * Abs(d) + 0.08 * K;
end;

function TLayaTernaryMixForm.WarpOf(const d: Double): Double;
begin
  // 过烧才翘（欠烧只吸水），d<0 过烧
  if d < 0 then Result := 0.018 * (-d) else Result := 0;
end;

function TLayaTernaryMixForm.WaOf(const d: Double): Double;
begin
  // 欠烧吸水深（d>0 欠烧）
  if d > 0 then Result := 0.10 + 0.055 * d else Result := 0.10;
end;

function TLayaTernaryMixForm.CostOf(const K, F, Q: Double): Double;
begin
  Result := PK * K + PF * F + PQ * Q;
end;

function TLayaTernaryMixForm.Verdict(const K, F, Q, d, mor: Double): Integer;
begin
  if (K < KMIN) or (Q > QMAX) then Result := 4        // 成型不良：没塑性 / 太脆
  else if WarpOf(d) > 0.35 then Result := 2           // 过烧：翘曲超限
  else if WaOf(d) > 0.5 then Result := 1              // 欠烧：吸水率超标
  else if mor < 35.0 then Result := 3                 // 烧熟但强度不够
  else Result := 0;
end;

procedure TLayaTernaryMixForm.ComputeAll;
const
  STEP = 1.0;
var
  m, i: Integer;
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

  // 扫全三角，找「合格区里最便宜的点」—— 这就是相图存在的意义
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

procedure TLayaTernaryMixForm.PtOf(const K, F: Double; var X, Y: Integer);
var
  Q: Double;
begin
  Q := 100 - K - F;
  X := Round((K * APX + F * BLX + Q * BRX) / 100);
  Y := Round((K * APY + F * BLY + Q * BRY) / 100);
end;

procedure TLayaTernaryMixForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  %.0f 元/吨  ·  抗折 %.1f MPa  ·  翘曲 %.2f  ·  吸水 %.2f%%',
    [ShortName(FPlan), FCost[FPlan], FMor[FPlan], FWarp[FPlan], FWa[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, '三元相图：三个顶点是三种料的 100%，三角形里每一点是一个配比。绿 = 三条判据全过，橙 = 欠烧，紫 = 过烧，灰 = 成型不良。');

  DrawTriangle(cv);
  DrawBars(cv);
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

procedure TLayaTernaryMixForm.DrawTriangle(const cv: TCanvas);
const
  STEP = 2.0;
var
  K, F, Q, d, mor: Double;
  x, y, x2, y2, m, i: Integer;
  c: Double;
  v: Integer;
  sel, px, py: Integer;
begin
  // ---- 1. 网格填色：每个小格按「烧成熟度」上色 ----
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
            0: cv.Brush.Color := RGB(198, 232, 206);      // 合格
            1: cv.Brush.Color := RGB(252, 224, 202);      // 欠烧
            2: cv.Brush.Color := RGB(228, 220, 246);      // 过烧
            3: cv.Brush.Color := RGB(238, 234, 224);      // 强度不足
          else
            cv.Brush.Color := RGB(233, 231, 228);         // 成型不良
          end;
          cv.FillRect(Rect(x - 4, y - 4, x + 5, y + 5));
          F := F + STEP;
        end;
      K := K + STEP;
    end;
  cv.Brush.Style := bsClear;

  // ---- 2. 成本等值线（三条平行线，线性成本在三角形内是直线）----
  cv.Font.Size := 7;
  for i := 0 to 2 do
    begin
      case i of
        0: c := 640;
        1: c := COST_CAP;
      else
        c := 780;
      end;
      // 12K + 5F + 2.5Q = c，Q = 100-K-F  =>  9.5K + 2.5F = c - 250
      if i = 1 then
        begin
          cv.Pen.Color := RGB(196, 122, 96);
          cv.Pen.Width := 1;
          cv.Pen.Style := psDash;
        end
      else
        begin
          cv.Pen.Color := RGB(212, 210, 204);
          cv.Pen.Width := 1;
          cv.Pen.Style := psDash;
        end;
      // 取两端点：F=10 与 F=45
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
          cv.Font.Color := RGB(180, 100, 74);
          cv.Font.Style := [fsBold];
          cv.TextOut(x2 + 4, y2 - 6, '700 元上限');
          cv.Font.Style := [];
        end;
    end;

  // ---- 3. 三角外框 ----
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(150, 156, 168);
  cv.Pen.Width := 2;
  cv.MoveTo(APX, APY); cv.LineTo(BLX, BLY);
  cv.LineTo(BRX, BRY); cv.LineTo(APX, APY);

  // ---- 4. 顶点标签 ----
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(60, 64, 72);
  cv.TextOut(APX - 36, APY - 26, '高岭土 100%');
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 108, 70);
  cv.TextOut(APX - 28, APY - 13, '1200 元/吨');
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(150, 100, 60);
  cv.TextOut(BLX - 8, BLY + 6, '长石 100%');
  cv.TextOut(BRX - 96, BRY + 6, '石英 100%');
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 108, 70);
  cv.TextOut(BLX - 4, BLY + 22, '500 元/吨 · 熔剂，越多越好烧');
  cv.Font.Color := RGB(70, 108, 150);
  cv.TextOut(BRX - 108, BRY + 22, '250 元/吨 · 骨架，多了变脆');

  // ---- 5. 三个候选配方点 ----
  cv.Font.Size := 8;
  for m := 0 to NPLAN-1 do
    begin
      PtOf(PLAN_K[m], PLAN_F[m], px, py);
      sel := m;
      cv.Brush.Style := bsSolid;
      if OkPlan(sel) then cv.Brush.Color := RGB(46, 132, 92)
      else cv.Brush.Color := RGB(200, 84, 74);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Ellipse(px - 6, py - 6, px + 6, py + 6);
      cv.Brush.Style := bsClear;
      cv.Pen.Width := 1;
      cv.Pen.Color := RGB(60, 60, 60);
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00202020;
      cv.TextOut(px + 9, py - 6, Format('%d', [m + 1]));
      cv.Font.Style := [];
    end;

  // ---- 6. 图例（右下空白处）----
  x := 16; y := 96;
  cv.Font.Size := 7;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(198, 232, 206);
  cv.FillRect(Rect(x, y, x + 10, y + 9));
  cv.Brush.Color := RGB(252, 224, 202);
  cv.FillRect(Rect(x, y + 12, x + 10, y + 21));
  cv.Brush.Color := RGB(228, 220, 246);
  cv.FillRect(Rect(x, y + 24, x + 10, y + 33));
  cv.Brush.Color := RGB(238, 234, 224);
  cv.FillRect(Rect(x, y + 36, x + 10, y + 45));
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(90, 94, 102);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 436, '三档配方：每吨成本（越短越省，红线 = 采购上限 700 元）');

  x0 := 268;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 454 + m * 20;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round((FCost[m] - 520) / 300 * 130);
      if w < 2 then w := 2;
      if w > 130 then w := 130;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(x0, y0, x0 + w, y0 + 16));
      cv.Brush.Style := bsClear;

      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.TextOut(412, y0 + 1, Format('%.0f 元 · 强度 %.1f · 翘曲 %.2f',
        [FCost[m], FMor[m], FWarp[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  cv.Pen.Width := 1;
  y0 := x0 + Round((COST_CAP - 520) / 300 * 130);
  cv.MoveTo(y0, 448);
  cv.LineTo(y0, 512);
end;

procedure TLayaTernaryMixForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 512, '结论：老师傅配方烧得最稳（强度 48、零翘曲），但每吨 786 元 —— 高岭土 1200 元/吨，占成本 61%。');
  cv.TextOut(14, 527, '砍高岭土补石英到 28/30/42：料钱省到 591 元，但熔剂没跟着调，坯体过烧 26℃、翘曲 0.47，出窑是废品。');
  cv.TextOut(14, 542, '判据：强度 ≥35、翘曲 ≤0.35、吸水 ≤0.5、成本 ≤700、高岭土 ≥25、石英 ≤50 —— 只有 ③ 全过。');
end;

procedure TLayaTernaryMixForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f 元', [FCost[FPlan]]);
  lblV2.Caption := Format('%.1f MPa', [FMor[FPlan]]);
  lblV3.Caption := Format('%.2f', [FWarp[FPlan]]);
  if FBestCost < 1E8 then
    lblV4.Caption := Format('%.0f 元', [FBestCost])
  else
    lblV4.Caption := '—';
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaTernaryMixForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'trad' then mi := 0
  else if FKey = 'cheap' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 成本 %.0f 元 / 强度 %.2f / 翘曲 %.3f（达标 %d）',
    [FKey, FCost[mi], FMor[mi], FWarp[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在算配比…）';
  TLayaBusy.Show(Self, '正在算相图…', '三角空间 × 3 档配方');
  FRunner.Start(AdviceWork, AdviceDone);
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
  if FKey = 'trad' then mi := 0
  else if FKey = 'cheap' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaTernaryMixForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaTernaryMixForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'balanced';

  Caption := '三种料配不出好坯，试片全裂（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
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

  for m := 0 to NPLAN-1 do
    LogLine(Format('start     : %s → 成本 %.0f 元 / 强度 %.1f / 翘曲 %.2f',
      [PlanName(m), FCost[m], FMor[m], FWarp[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaTernaryMixForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaTernaryMixForm.FormDestroy(Sender: TObject);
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

procedure TLayaTernaryMixForm.BuildUi;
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
      Caption := '三种料配不出好坯，试片全裂';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：陶瓷厂把高岭土、长石、石英三样料按比例混，三者加起来必须 100% —— 改一个必然动另外两个，' +
        '两维表根本算不了。老师傅配方稳但贵（高岭土 1200 元/吨占了一半料钱）；采购只砍料钱，' +
        '结果坯体过烧、出窑一片翘曲。三元相图把整个配比空间铺在一张三角形里，绿带是烧成窗口，' +
        '在带子里找最便宜的点，才是降本的正确姿势。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该怎么配 ③【换方案】在三种配方间切换对比';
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
      Caption := '三元相图（高岭土 / 长石 / 石英）/ 三档配方 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '每吨成本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '抗折强度'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '翘曲量'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '合格区最低成本'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：怎么配'; OnClick := btnAdviceClick;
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
        '为什么不能拿两维表算：' + sLineBreak +
        '· 三种料加起来必须 100%，改一个另两个一起动；' + sLineBreak +
        '· 高岭土 1200 元/吨，占配方成本的 60% 以上；' + sLineBreak +
        '· 长石是熔剂，少了坯体烧不熟、吸水率飙升；' + sLineBreak +
        '· 石英是骨架，多了变脆、过烧还翘曲；' + sLineBreak +
        '· 窑温改完只能到 1200℃，窗口只有 ±12℃；' + sLineBreak +
        '· 合格区在相图里是一条斜带 —— 带子里最便宜那点，' + sLineBreak +
        '  就是「又省又不出废品」的唯一答案。';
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

procedure TLayaTernaryMixForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaTernaryMixForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
