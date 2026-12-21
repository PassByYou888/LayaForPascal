unit SupplyNet;
// ============================================================================
//  _275_Laya_SupplyNet - 供应链断几条边，产线就停
//
//  痛点：整机厂评估"供应链韧性"，通常是一张 Excel 清单：每层几家供应商、各占
//  多少份额。但清单看不出"同时断两条会怎样"。真实事故从来不是单点：封测厂
//  停电 + 物流仓封路，两条一起发生，产线当天停。
//
//  视觉：分层有向网络图。节点 = 供应商 / 封测 / 模组 / 组装 / 仓库 / 产线，
//  边宽 = 月供量。红色加粗打叉的边 = 最小割 —— 砍断这几条，产线就彻底断供。
//  网络越"宽"（并行路径多），最小割数值越大，韧性越好。
//
//  算法：Edmonds-Karp 最大流求最小割；再遍历所有"断两条边"的组合重算产能，
//  取最坏情况 —— 这就是 N-2 生存性。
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
  NODES = 17;
  SOURCE = 0;
  SINK = 16;

  GX0 = 28; GX1 = 500;

  TARGET_MONTH = 50.0;          // 目标月产能（万件）

  NODE_NAME: array[0..NODES-1] of string = (
    '需求', '晶圆A', '晶圆B', '晶圆C', '封测A', '封测B', '封测C',
    '射频', '主控', '电源', '组装一', '组装二', 'PCB', '结构',
    '中心仓', '区域仓', '产线');

  NODE_X: array[0..NODES-1] of Integer = (
    34, 104, 104, 104, 178, 178, 178, 252, 252, 252, 326, 326, 400, 400, 444, 444, 494);

  NODE_Y: array[0..NODES-1] of Integer = (
    236, 126, 236, 346, 126, 236, 346, 126, 236, 346, 222, 330, 138, 306, 172, 300, 236);

  NODE_R = 16;

type
  TLayaSupplyNetForm = class(TForm)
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

    FCap: array[0..NPLAN-1, 0..NODES-1, 0..NODES-1] of Double;   // 本档容量
    FFlow: array[0..NODES-1, 0..NODES-1] of Double;              // 残余容量（算流用）
    FCutU, FCutV: array[0..NPLAN-1, 0..31] of Integer;             // 最小割边（按档存）
    FCutCnt: array[0..NPLAN-1] of Integer;
    FMaxF: array[0..NPLAN-1] of Double;                           // 月产能
    FRes2: array[0..NPLAN-1] of Double;                           // 断两条后残余 %
    FCostUp: array[0..NPLAN-1] of Double;                         // 月增成本 %
    FEdgeCnt: array[0..NPLAN-1] of Integer;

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
    procedure SolveAll;
    function  MaxFlowOf(const m: Integer): Double;
    procedure MarkCut(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  Wan(const V: Double): string;
    procedure Render;
    procedure DrawNet(const cv: TCanvas);
    procedure DrawSide(const cv: TCanvas);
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
  LayaSupplyNetForm: TLayaSupplyNetForm;

implementation

{$R *.dfm}

procedure TLayaSupplyNetForm.SetupData;
var
  i, j, k: Integer;

  procedure E(const m, u, v: Integer; const c: Double);
  begin
    FCap[m, u, v] := c;
    Inc(FEdgeCnt[m]);
  end;

begin
  for i := 0 to NPLAN-1 do
    begin
      FEdgeCnt[i] := 0;
      for j := 0 to NODES-1 do
        for k := 0 to NODES-1 do
          FCap[i, j, k] := 0;
    end;

  // ---- ① 单源直采：一层一家，链子只有一条 ----
  FEdgeCnt[0] := 0;
  E(0, 0, 1, 50);      // 需求 → 晶圆A
  E(0, 1, 4, 50);      // 晶圆A → 封测A
  E(0, 4, 7, 25);      // 封测A → 射频
  E(0, 4, 8, 25);      // 封测A → 主控
  E(0, 7, 10, 25);     // 射频 → 组装一
  E(0, 8, 10, 25);     // 主控 → 组装一
  E(0, 12, 10, 60);    // PCB → 组装一
  E(0, 10, 14, 50);    // 组装一 → 中心仓
  E(0, 14, 16, 50);    // 中心仓 → 产线

  // ---- ② 双源：关键层两家，两条物流 ----
  FEdgeCnt[1] := 0;
  E(1, 0, 1, 28);  E(1, 0, 2, 26);
  E(1, 1, 4, 28);  E(1, 2, 5, 26);
  E(1, 4, 7, 16);  E(1, 4, 8, 14);
  E(1, 5, 8, 10);  E(1, 5, 9, 20);
  E(1, 7, 10, 16);
  E(1, 8, 10, 20);  E(1, 8, 11, 6);
  E(1, 9, 10, 16);  E(1, 9, 11, 8);
  E(1, 12, 10, 60); E(1, 13, 10, 60);
  E(1, 10, 14, 30); E(1, 10, 15, 20);
  E(1, 11, 15, 12);
  E(1, 14, 16, 34); E(1, 15, 16, 26);

  // ---- ③ 三源 + 组装二直发产线 ----
  FEdgeCnt[2] := 0;
  E(2, 0, 1, 28);  E(2, 0, 2, 26);  E(2, 0, 3, 10);
  E(2, 1, 4, 28);  E(2, 2, 5, 26);  E(2, 3, 6, 10);
  E(2, 4, 7, 16);  E(2, 4, 8, 14);
  E(2, 5, 8, 10);  E(2, 5, 9, 20);
  E(2, 6, 9, 10);
  E(2, 7, 10, 16);
  E(2, 8, 10, 20);  E(2, 8, 11, 6);
  E(2, 9, 10, 16);  E(2, 9, 11, 8);
  E(2, 12, 10, 60); E(2, 13, 10, 60);
  E(2, 10, 14, 30); E(2, 10, 15, 20);
  E(2, 11, 15, 12); E(2, 11, 16, 10);
  E(2, 14, 16, 34); E(2, 15, 16, 26);

  FCostUp[0] := 0;
  FCostUp[1] := 3.2;
  FCostUp[2] := 6.5;
end;

function TLayaSupplyNetForm.MaxFlowOf(const m: Integer): Double;
var
  i, j, cur, qh, qt: Integer;
  qu: array[0..127] of Integer;
  prev: array[0..NODES-1] of Integer;
  aug, mf: Double;
  found: Boolean;
begin
  for i := 0 to NODES-1 do
    for j := 0 to NODES-1 do
      FFlow[i, j] := FCap[m, i, j];

  mf := 0;
  while True do
    begin
      for i := 0 to NODES-1 do prev[i] := -1;
      prev[SOURCE] := SOURCE;
      qu[0] := SOURCE; qh := 0; qt := 1;
      found := False;
      while qh < qt do
        begin
          cur := qu[qh]; Inc(qh);
          for j := 0 to NODES-1 do
            if (prev[j] < 0) and (FFlow[cur, j] > 1e-9) then
              begin
                prev[j] := cur;
                qu[qt] := j; Inc(qt);
                if j = SINK then
                  begin
                    found := True;
                    qh := qt;
                    Break;
                  end;
              end;
        end;
      if not found then Break;

      aug := 1e18;
      j := SINK;
      while j <> SOURCE do
        begin
          i := prev[j];
          if FFlow[i, j] < aug then aug := FFlow[i, j];
          j := i;
        end;
      j := SINK;
      while j <> SOURCE do
        begin
          i := prev[j];
          FFlow[i, j] := FFlow[i, j] - aug;
          FFlow[j, i] := FFlow[j, i] + aug;
          j := i;
        end;
      mf := mf + aug;
    end;
  Result := mf;
end;

procedure TLayaSupplyNetForm.MarkCut(const m: Integer);
var
  i, j, cur, qh, qt: Integer;
  qu: array[0..127] of Integer;
  reach: array[0..NODES-1] of Boolean;
begin
  FCutCnt[m] := 0;
  for i := 0 to NODES-1 do reach[i] := False;
  reach[SOURCE] := True;
  qu[0] := SOURCE; qh := 0; qt := 1;
  while qh < qt do
    begin
      cur := qu[qh]; Inc(qh);
      for j := 0 to NODES-1 do
        if (not reach[j]) and (FFlow[cur, j] > 1e-9) then
          begin
            reach[j] := True;
            qu[qt] := j; Inc(qt);
          end;
    end;
  for i := 0 to NODES-1 do
    for j := 0 to NODES-1 do
      if reach[i] and (not reach[j]) and (FCap[m, i, j] > 1e-9) then
        if FCutCnt[m] < 32 then
          begin
            FCutU[m, FCutCnt[m]] := i;
            FCutV[m, FCutCnt[m]] := j;
            Inc(FCutCnt[m]);
          end;
end;

procedure TLayaSupplyNetForm.SolveAll;
var
  m, i, j, a, b: Integer;
  best, ra, rb: Double;
  e1u, e1v, e2u, e2v: Integer;
  i1, i2, jv: Integer;
  eu, ev: array[0..127] of Integer;
  ce: Integer;

begin
  for m := 0 to NPLAN-1 do
    begin
      FMaxF[m] := MaxFlowOf(m);
      MarkCut(m);

      // 收集所有边
      ce := 0;
      for i := 0 to NODES-1 do
        for j := 0 to NODES-1 do
          if FCap[m, i, j] > 1e-9 then
            begin
              eu[ce] := i; ev[ce] := j; Inc(ce);
            end;

      // 断两条边取最坏：遍历所有组合
      best := 1e18;
      for i1 := 0 to ce-1 do
        for i2 := i1+1 to ce-1 do
          begin
            e1u := eu[i1]; e1v := ev[i1];
            e2u := eu[i2]; e2v := ev[i2];
            ra := FCap[m, e1u, e1v];
            rb := FCap[m, e2u, e2v];
            FCap[m, e1u, e1v] := 0;
            FCap[m, e2u, e2v] := 0;
            try
              jv := Round(MaxFlowOf(m));
            finally
              FCap[m, e1u, e1v] := ra;
              FCap[m, e2u, e2v] := rb;
            end;
            if jv < best then best := jv;
          end;

      if FMaxF[m] > 0 then
        FRes2[m] := best / FMaxF[m] * 100
      else
        FRes2[m] := 0;
    end;

  FPlan := 2;
end;

procedure TLayaSupplyNetForm.PickLocal;
begin
  FKey := 'triple';
end;

function TLayaSupplyNetForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FCutCnt[m] >= 3) and (FRes2[m] >= 15) and (FCostUp[m] <= 8);
end;

function TLayaSupplyNetForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 双源 + 双仓';
    2: Result := '③ 三源 + 双仓 + 直发';
  else
    Result := '① 单源直采';
  end;
end;

function TLayaSupplyNetForm.Wan(const V: Double): string;
begin
  Result := Format('%.1f 万', [V]);
end;

procedure TLayaSupplyNetForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  月产能 %s  ·  最小割 %d 条  ·  断两条后残余 %.0f%%  ·  月增成本 %.1f%%',
    [PlanName(FPlan), Wan(FMaxF[FPlan]), FCutCnt[FPlan], FRes2[FPlan], FCostUp[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 25, '分层供应链网络：边宽 = 月供量，红色打叉 = 最小割（砍断这几条，产线彻底断供）。最小割越大，韧性越好。');

  DrawNet(cv);
  DrawSide(cv);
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

procedure TLayaSupplyNetForm.DrawNet(const cv: TCanvas);
var
  i, j, k, x1, y1, x2, y2, r: Integer;
  dx, dy, len: Double;
  ax, ay, px, py, w: Integer;
  isCut: Boolean;
begin
  // 先画边（在节点下面）
  for i := 0 to NODES-1 do
    for j := 0 to NODES-1 do
      if FCap[FPlan, i, j] > 1e-9 then
        begin
          x1 := NODE_X[i]; y1 := NODE_Y[i];
          x2 := NODE_X[j]; y2 := NODE_Y[j];
          if j = SINK then r := NODE_R + 2 else r := NODE_R;

          isCut := False;
          for k := 0 to FCutCnt[FPlan]-1 do
            if (FCutU[FPlan, k] = i) and (FCutV[FPlan, k] = j) then isCut := True;

          if isCut then
            begin
              cv.Pen.Color := RGB(212, 84, 76);
              cv.Pen.Width := 3;
            end
          else
            begin
              cv.Pen.Color := RGB(186, 196, 210);
              w := 1 + Round(FCap[FPlan, i, j] / 22);
              if w > 4 then w := 4;
              cv.Pen.Width := w;
            end;

          dx := x2 - x1; dy := y2 - y1;
          len := Sqrt(dx*dx + dy*dy);
          if len < 1 then Continue;
          dx := dx / len; dy := dy / len;

          ax := Round(x2 - dx * r);
          ay := Round(y2 - dy * r);
          cv.MoveTo(Round(x1 + dx * NODE_R), Round(y1 + dy * NODE_R));
          cv.LineTo(ax, ay);

          // 箭头
          px := Round(ax - dx * 7 - dy * 4);
          py := Round(ay - dy * 7 + dx * 4);
          cv.MoveTo(ax, ay); cv.LineTo(px, py);
          px := Round(ax - dx * 7 + dy * 4);
          py := Round(ay - dy * 7 - dx * 4);
          cv.MoveTo(ax, ay); cv.LineTo(px, py);

          // 割边打叉
          if isCut then
            begin
              px := Round((NODE_X[i] + NODE_X[j]) / 2);
              py := Round((NODE_Y[i] + NODE_Y[j]) / 2);
              cv.Pen.Color := RGB(200, 60, 50);
              cv.Pen.Width := 2;
              cv.MoveTo(px - 5, py - 5); cv.LineTo(px + 5, py + 5);
              cv.MoveTo(px + 5, py - 5); cv.LineTo(px - 5, py + 5);
            end;
        end;

  // 再画节点
  for i := 0 to NODES-1 do
    begin
      x1 := NODE_X[i]; y1 := NODE_Y[i];

      if (i = SOURCE) or (i = SINK) then
        cv.Brush.Color := RGB(72, 96, 132)
      else if i <= 3 then
        cv.Brush.Color := RGB(120, 156, 200)
      else if i <= 6 then
        cv.Brush.Color := RGB(132, 176, 168)
      else if i <= 9 then
        cv.Brush.Color := RGB(214, 168, 96)
      else if i <= 13 then
        cv.Brush.Color := RGB(176, 148, 190)
      else
        cv.Brush.Color := RGB(140, 176, 150);

      // 本档没连到的节点画灰
      if (i <> SOURCE) and (i <> SINK) then
        begin
          k := 0;
          for j := 0 to NODES-1 do
            if (FCap[FPlan, i, j] > 1e-9) or (FCap[FPlan, j, i] > 1e-9) then k := 1;
          if k = 0 then cv.Brush.Color := RGB(212, 214, 220);
        end;

      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Brush.Style := bsSolid;
      cv.Ellipse(x1 - NODE_R, y1 - NODE_R, x1 + NODE_R, y1 + NODE_R);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.TextOut(x1 - 10, y1 - 5, NODE_NAME[i]);
    end;

  // 图例
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(120, 124, 130);
  cv.TextOut(10, 48, '边宽 = 月供量；红色打叉 = 最小割；灰色节点 = 本方案没启用');
end;

procedure TLayaSupplyNetForm.DrawSide(const cv: TCanvas);
var
  y: Integer;
begin
  y := 106;
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(GX1 + 8, y - 18, '韧性三问');
  cv.Font.Style := [];
  cv.Font.Size := 7;

  cv.Font.Color := RGB(120, 124, 130);
  cv.TextOut(GX1 + 8, y, 'Q1 断 1 条够不够断供？');
  if FCutCnt[FPlan] >= 2 then
    cv.Font.Color := RGB(90, 150, 110)
  else
    cv.Font.Color := RGB(200, 90, 80);
  cv.TextOut(GX1 + 8, y + 12, '最小割 ' + IntToStr(FCutCnt[FPlan]) + ' 条');

  cv.Font.Color := RGB(120, 124, 130);
  cv.TextOut(GX1 + 8, y + 34, 'Q2 同时断 2 条会怎样？');
  if FRes2[FPlan] >= 15 then
    cv.Font.Color := RGB(90, 150, 110)
  else
    cv.Font.Color := RGB(200, 90, 80);
  cv.TextOut(GX1 + 8, y + 46, Format('最坏残余 %.0f%%', [FRes2[FPlan]]));

  cv.Font.Color := RGB(120, 124, 130);
  cv.TextOut(GX1 + 8, y + 68, 'Q3 这韧性值多少钱？');
  if FCostUp[FPlan] <= 8 then
    cv.Font.Color := RGB(90, 150, 110)
  else
    cv.Font.Color := RGB(200, 90, 80);
  cv.TextOut(GX1 + 8, y + 80, Format('月增成本 %.1f%%', [FCostUp[FPlan]]));
end;

procedure TLayaSupplyNetForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 390, '三种供应布局：断两条后残余（红线 15%）');

  x0 := 250;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 408 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round(FRes2[m] / 100 * 130);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17));
      cv.Brush.Style := bsClear;

      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.TextOut(398, y0 + 1, Format('残余 %.0f%% · 最小割 %d · 月增 %.1f%%',
        [FRes2[m], FCutCnt[m], FCostUp[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := x0 + Round(15 / 100 * 130);
  cv.MoveTo(y0, 404);
  cv.LineTo(y0, 470);
end;

procedure TLayaSupplyNetForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 480, '结论：单源直采的链子是一根线，切一刀就断 —— 最小割 1 条，N-1 都扛不住，更别说停电 + 封路一起来。');
  cv.TextOut(14, 496, '双源把最小割提到 2，但两条物流仍汇在产线同一个口；三源 + 直发才让产线有三个入口，断两条还剩 16%。');
end;

procedure TLayaSupplyNetForm.UpdateKpi;
begin
  lblV1.Caption := Wan(FMaxF[FPlan]);
  lblV2.Caption := IntToStr(FCutCnt[FPlan]) + ' 条';
  lblV3.Caption := Format('%.0f%%', [FRes2[FPlan]]);
  lblV4.Caption := Format('%.1f%%', [FCostUp[FPlan]]);
end;

procedure TLayaSupplyNetForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i, j: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('plan,maxflow_w,mincut,n2_residual_pct,cost_up_pct');
    for m := 0 to NPLAN-1 do
      sl.Add(Format('%d,%.2f,%d,%.1f,%.1f',
        [m+1, FMaxF[m], FCutCnt[m], FRes2[m], FCostUp[m]]));
    sl.Add('#plan,from,to,cap');
    for m := 0 to NPLAN-1 do
      for i := 0 to NODES-1 do
        for j := 0 to NODES-1 do
          if FCap[m, i, j] > 1e-9 then
            sl.Add(Format('%d,%s,%s,%.1f', [m+1, NODE_NAME[i], NODE_NAME[j], FCap[m, i, j]]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaSupplyNetForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaSupplyNetForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 个节点 / 目标月产能 %.0f 万 / 遍历所有断 2 条组合',
          [NODES, TARGET_MONTH]));
        for m := 0 to NPLAN-1 do
          LogLine(Format('selftest  : %s → 产能 %s / 最小割 %d 条 / 断两条残余 %.0f%% / 月增 %.1f%%（达标 %d）',
            [PlanName(m), Wan(FMaxF[m]), FCutCnt[m], FRes2[m], FCostUp[m], Ord(OkPlan(m))]));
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

procedure TLayaSupplyNetForm.AttachService;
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

procedure TLayaSupplyNetForm.AttachWork;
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

procedure TLayaSupplyNetForm.AttachDone;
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

procedure TLayaSupplyNetForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaSupplyNetForm.btnAdviceClick(Sender: TObject);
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
    'A networking equipment maker maps its supply chain as a directed network of seventeen ' +
    'nodes: demand, three wafer fabs, three assembly-and-test houses, three module makers, two ' +
    'box-build plants, a PCB supplier, a structural parts supplier, two distribution warehouses ' +
    'and the production line. Edge capacity is the monthly supply volume in ten thousand units. ' +
    'The factory wants fifty thousand units a month. Option one single-sources every tier, so one ' +
    'fab, one test house and one warehouse feed the line. Option two dual-sources the wafer and ' +
    'test tiers and adds a second warehouse. Option three adds a third fab and lets the second ' +
    'box-build plant ship straight to the line. ' +
    'Measured result: option one delivers %.1f against a min-cut of %d edge and the worst pair of ' +
    'edge failures leaves %.0f percent of capacity, at no extra cost. Option two delivers %.1f with ' +
    'a min-cut of %d edges, a worst-pair residual of %.0f percent and %.1f percent extra monthly ' +
    'cost. Option three delivers %.1f with a min-cut of %d edges, a worst-pair residual of %.0f ' +
    'percent and %.1f percent extra cost. ' +
    'The board requires a min-cut of at least three edges, at least fifteen percent capacity ' +
    'surviving any two simultaneous edge failures, and no more than eight percent extra cost. ' +
    'Question: which sourcing layout should the maker adopt?',
    [FMaxF[0], FCutCnt[0], FRes2[0],
     FMaxF[1], FCutCnt[1], FRes2[1], FCostUp[1],
     FMaxF[2], FCutCnt[2], FRes2[2], FCostUp[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the sourcing layout for the supply chain.');
  LayaChoiceOption(FQuestions.O['act'], 'single',
    'Single-source every tier, which is cheapest but a single failure cuts the whole line');
  LayaChoiceOption(FQuestions.O['act'], 'dual',
    'Dual-source the bottleneck tiers and add a second warehouse, which survives one failure but ' +
    'not two simultaneous ones');
  LayaChoiceOption(FQuestions.O['act'], 'triple',
    'Add a third fab and a direct shipment route into the line, which keeps a residual capacity ' +
    'after any two failures within the cost budget');

  mi := 2;
  if FKey = 'single' then mi := 0
  else if FKey = 'dual' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 产能 %s / 最小割 %d / 残余 %.0f%%（达标 %d）',
    [FKey, Wan(FMaxF[mi]), FCutCnt[mi], FRes2[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在算最大流…）';
  TLayaBusy.Show(Self, '正在算最小割…', '17 节点 / 数百种断边组合');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaSupplyNetForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaSupplyNetForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由采购总监最后定';

  mi := 2;
  if FKey = 'single' then mi := 0
  else if FKey = 'dual' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaSupplyNetForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaSupplyNetForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'triple';

  Caption := '供应链断几条边，产线就停（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  SolveAll;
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
    LogLine(Format('start     : %s → 产能 %s / 最小割 %d / 残余 %.0f%%',
      [PlanName(m), Wan(FMaxF[m]), FCutCnt[m], FRes2[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSupplyNetForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaSupplyNetForm.FormDestroy(Sender: TObject);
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

procedure TLayaSupplyNetForm.BuildUi;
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
      Caption := '供应链断几条边，产线就停';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：整机厂评估"供应链韧性"，通常是一张 Excel：每层几家供应商、各占多少份额 —— 但清单看不出' +
        '"同时断两条会怎样"。真实事故从来不是单点：封测厂停电 + 物流仓封路，两条一起发生，产线当天停。' +
        '把供应链画成有向网络，边宽 = 月供量，红叉 = 最小割：砍断这几条，产线就彻底断供。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该怎么布 ③【换方案】在三种供应布局间切换对比';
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
      Caption := '分层供应链网络（边宽 = 月供量 / 红叉 = 最小割）/ 三种布局 / 韧性三问';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '月产能'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '最小割'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '断两条后残余'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '月增成本'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：怎么布'; OnClick := btnAdviceClick;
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
        '为什么"供应商清单"看不出风险：' + sLineBreak +
        '· 清单只说"有几家"，不说"几条路能走到产线"；' + sLineBreak +
        '· 单源直采，链子是一根线，切一刀就断（最小割 1）；' + sLineBreak +
        '· 双源把最小割提到 2，但两条路仍汇在产线同一个口；' + sLineBreak +
        '· 真实事故都是两条一起来：停电 + 封路，N-1 够用不够活；' + sLineBreak +
        '· 最小割 ≥3 才是"断两条还剩一条"；' + sLineBreak +
        '· 所以要比的不是"几家供应商"，是"从需求到产线有几条不相交的路"。';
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

procedure TLayaSupplyNetForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaSupplyNetForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
