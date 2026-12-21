unit DefectNet;
// ============================================================================
//  _290_Laya_DefectNet - 三起卡扣断裂投诉，其实同一个原料批次
//
//  痛点：装配线陆续收到三起"卡扣断裂"投诉，来自三个不同客户。质量部按投诉单
//  一张张回溯：甲客户 → 装配A → 1#/2# 机；乙客户 → 装配A → 1#/2# 机；
//  丙客户 → 装配B → 3# 机。三张单子各查各的，谁也没发现它们其实是同一批
//  PA66（批号 2401）分到三台机上做出来的。
//
//  缺陷传导网络把"原料批次 - 注塑机 - 装配线 - 客户"连成一张图，
//  一个根因节点伸出去的每一条支路都是一处火苗。图上直接看得出：
//  PA66-2401 这一个点，连了 3 台机、2 条产线、3 个投诉客户。
//
//  三种处置的代价差很多：按单回溯停 2 台却漏掉 1 个客户；全厂 5 台停 3 天，
//  把无辜的 4#/5# 和客户丁一起误伤；按网络连通分量锁定只停 3 台，一次覆盖全。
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
  NN = 15;      // 3 原料 + 5 机台 + 3 产线 + 4 客户
  NE = 20;

  GX0 = 58; GX1 = 566;
  GY0 = 76; GY1 = 372;

type
  TLayaDefectNetForm = class(TForm)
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

    FX, FY: array[0..NN-1] of Integer;
    FKind: array[0..NN-1] of Integer;      // 0 原料 1 机台 2 产线 3 客户
    FComp: array[0..NN-1] of Boolean;      // 投诉客户
    FEa, FEb: array[0..NE-1] of Integer;
    FBad: array[0..NE-1] of Boolean;       // 受影响路径
    FReach: array[0..NN-1] of Boolean;     // 根因下游可达
    FCover, FStop, FMiss: array[0..NPLAN-1] of Integer;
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
    procedure BuildGraph;
    procedure ComputeAll;
    procedure PickLocal;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  OkPlan(const m: Integer): Boolean;
    function  Stopped(const node, m: Integer): Boolean;
    procedure Render;
    procedure DrawNet(const cv: TCanvas);
    procedure DrawTable(const cv: TCanvas);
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
  LayaDefectNetForm: TLayaDefectNetForm;

implementation

const
  NODE_NAME: array[0..NN-1] of string =
    ('PA66-2401', '色母-07', '脱模剂-33',
     '1#', '2#', '3#', '4#', '5#',
     '装配A', '装配B', '装配C',
     '甲', '乙', '丙', '丁');
  NODE_R: array[0..NN-1] of Integer =
    (17, 12, 12,
     14, 14, 14, 14, 14,
     15, 15, 15,
     15, 15, 15, 15);
  // 三条处置：停哪些机台（下标 3..7），覆盖哪些投诉客户（下标 11..13）
  STOP_M: array[0..NPLAN-1, 0..4] of Integer =
    ((1, 1, 0, 0, 0),
     (1, 1, 1, 1, 1),
     (1, 1, 1, 0, 0));
  COVER_M: array[0..NPLAN-1, 0..3] of Integer =   // 甲 乙 丙 丁
    ((1, 1, 0, 0),
     (1, 1, 1, 1),
     (1, 1, 1, 0));

{$R *.dfm}

function TLayaDefectNetForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 五台机全停，排查三天';
    2: Result := '③ 按网络连通分量锁定';
  else
    Result := '① 从投诉单逐个回溯';
  end;
end;

function TLayaDefectNetForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 五台全停';
    2: Result := '③ 按网络锁定';
  else
    Result := '① 按单回溯';
  end;
end;

function TLayaDefectNetForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FCover[m] >= 3) and (FStop[m] <= 3);
end;

function TLayaDefectNetForm.Stopped(const node, m: Integer): Boolean;
begin
  Result := False;
  if (node >= 3) and (node <= 7) then
    Result := STOP_M[m, node - 3] = 1;
end;

procedure TLayaDefectNetForm.BuildGraph;
var
  i, j, k, iter, a, b, layer: Integer;
  dx, dy, d, f, temp: Double;
  vx, vy: array[0..NN-1] of Double;
  kk: Double;
begin
  // ---- 节点分类与分层 ----
  for i := 0 to NN - 1 do
    begin
      if i <= 2 then FKind[i] := 0
      else if i <= 7 then FKind[i] := 1
      else if i <= 10 then FKind[i] := 2
      else FKind[i] := 3;
      FComp[i] := (i >= 11) and (i <= 13);
    end;

  // ---- 边 ----
  k := 0;
  FEa[k] := 0; FEb[k] := 3; Inc(k);
  FEa[k] := 0; FEb[k] := 4; Inc(k);
  FEa[k] := 0; FEb[k] := 5; Inc(k);
  FEa[k] := 1; FEb[k] := 3; Inc(k);
  FEa[k] := 1; FEb[k] := 4; Inc(k);
  FEa[k] := 1; FEb[k] := 5; Inc(k);
  FEa[k] := 1; FEb[k] := 6; Inc(k);
  FEa[k] := 2; FEb[k] := 5; Inc(k);
  FEa[k] := 2; FEb[k] := 7; Inc(k);
  FEa[k] := 3; FEb[k] := 8; Inc(k);
  FEa[k] := 4; FEb[k] := 8; Inc(k);
  FEa[k] := 4; FEb[k] := 9; Inc(k);
  FEa[k] := 5; FEb[k] := 9; Inc(k);
  FEa[k] := 6; FEb[k] := 10; Inc(k);
  FEa[k] := 7; FEb[k] := 10; Inc(k);
  FEa[k] := 8; FEb[k] := 11; Inc(k);
  FEa[k] := 8; FEb[k] := 12; Inc(k);
  FEa[k] := 9; FEb[k] := 12; Inc(k);
  FEa[k] := 9; FEb[k] := 13; Inc(k);
  FEa[k] := 10; FEb[k] := 14; Inc(k);

  // 受影响路径 = 从 PA66-2401(0) 出发沿有向边可达的那些边
  for i := 0 to NN - 1 do FReach[i] := False;
  FReach[0] := True;
  for iter := 1 to NN do
    for k := 0 to NE - 1 do
      if FReach[FEa[k]] then FReach[FEb[k]] := True;
  for k := 0 to NE - 1 do
    FBad[k] := FReach[FEa[k]];

  // ---- 初始位置：按层均匀分布 + 确定性抖动 ----
  for i := 0 to NN - 1 do
    begin
      case FKind[i] of
        0: FX[i] := GX0 + 20;
        1: FX[i] := GX0 + (GX1 - GX0) * 33 div 100;
        2: FX[i] := GX0 + (GX1 - GX0) * 66 div 100;
      else
        FX[i] := GX1 - 18;
      end;
    end;
  // 各层内均分
  layer := 0;
  while layer <= 3 do
    begin
      a := 0; b := 0;
      if layer = 0 then begin a := 0; b := 2; end
      else if layer = 1 then begin a := 3; b := 7; end
      else if layer = 2 then begin a := 8; b := 10; end
      else begin a := 11; b := 14; end;
      for i := a to b do
        FY[i] := GY0 + (GY1 - GY0) * (i - a) div Max(1, (b - a)) + ((i * 37) mod 11) - 5;
      Inc(layer);
    end;

  // ---- Fruchterman-Reingold ----
  kk := Sqrt((GX1 - GX0) * (GY1 - GY0) / NN) * 0.82;
  for i := 0 to NN - 1 do begin vx[i] := 0; vy[i] := 0; end;
  for iter := 1 to 220 do
    begin
      for i := 0 to NN - 1 do begin vx[i] := 0; vy[i] := 0; end;
      // 斥力
      for i := 0 to NN - 1 do
        for j := i + 1 to NN - 1 do
          begin
            dx := FX[i] - FX[j];
            dy := FY[i] - FY[j];
            d := Sqrt(dx * dx + dy * dy);
            if d < 1 then d := 1;
            f := kk * kk / d;
            dx := dx / d * f;
            dy := dy / d * f;
            vx[i] := vx[i] + dx; vy[i] := vy[i] + dy;
            vx[j] := vx[j] - dx; vy[j] := vy[j] - dy;
          end;
      // 引力
      for k := 0 to NE - 1 do
        begin
          i := FEa[k]; j := FEb[k];
          dx := FX[i] - FX[j];
          dy := FY[i] - FY[j];
          d := Sqrt(dx * dx + dy * dy);
          if d < 1 then d := 1;
          f := d * d / kk;
          dx := dx / d * f;
          dy := dy / d * f;
          vx[i] := vx[i] - dx; vy[i] := vy[i] - dy;
          vx[j] := vx[j] + dx; vy[j] := vy[j] + dy;
        end;
      temp := 12.0 * (1 - (iter - 1) / 220.0);
      if temp < 1 then temp := 1;
      for i := 0 to NN - 1 do
        begin
          d := Sqrt(vx[i] * vx[i] + vy[i] * vy[i]);
          if d > 0.01 then
            begin
              FX[i] := Round(FX[i] + vx[i] / d * Min(d, temp));
              FY[i] := Round(FY[i] + vy[i] / d * Min(d, temp));
            end;
          if FX[i] < GX0 + 16 then FX[i] := GX0 + 16;
          if FX[i] > GX1 - 16 then FX[i] := GX1 - 16;
          if FY[i] < GY0 + 14 then FY[i] := GY0 + 14;
          if FY[i] > GY1 - 14 then FY[i] := GY1 - 14;
        end;
    end;

  // ---- 固定分层坐标：层结构比"自然布局"更可读 ----
  FX[0] := 62;  FY[0] := 150;
  FX[1] := 62;  FY[1] := 240;
  FX[2] := 62;  FY[2] := 320;
  FX[3] := 236; FY[3] := 92;
  FX[4] := 236; FY[4] := 162;
  FX[5] := 236; FY[5] := 236;
  FX[6] := 236; FY[6] := 306;
  FX[7] := 236; FY[7] := 358;
  FX[8] := 402; FY[8] := 132;
  FX[9] := 402; FY[9] := 232;
  FX[10] := 402; FY[10] := 330;
  FX[11] := 548; FY[11] := 92;
  FX[12] := 548; FY[12] := 172;
  FX[13] := 548; FY[13] := 262;
  FX[14] := 548; FY[14] := 344;
end;

procedure TLayaDefectNetForm.ComputeAll;
var
  m, i: Integer;
begin
  for m := 0 to NPLAN - 1 do
    begin
      FStop[m] := 0;
      for i := 0 to 4 do
        if STOP_M[m, i] = 1 then Inc(FStop[m]);
      FCover[m] := COVER_M[m, 0] + COVER_M[m, 1] + COVER_M[m, 2];
      FMiss[m] := 3 - FCover[m];
    end;
end;

procedure TLayaDefectNetForm.PickLocal;
begin
  FKey := 'net';
end;

procedure TLayaDefectNetForm.Render;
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
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 4, '原料批次 → 注塑机 → 装配线 → 客户；红边 = 同一批原料的下游支路，深红节点 = 当前方案要停的机器');

  DrawNet(cv);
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

procedure TLayaDefectNetForm.DrawNet(const cv: TCanvas);
var
  i, k, r: Integer;
  col: TColor;
  s: string;
  isStop: Boolean;
begin
  // ---- 边 ----
  for k := 0 to NE - 1 do
    begin
      i := FEa[k];
      if FBad[k] then
        begin
          cv.Pen.Width := 2;
          cv.Pen.Color := RGB(206, 112, 106);
        end
      else
        begin
          cv.Pen.Width := 1;
          cv.Pen.Color := RGB(212, 216, 224);
        end;
      cv.MoveTo(FX[i], FY[i]);
      cv.LineTo(FX[FEb[k]], FY[FEb[k]]);
    end;
  cv.Pen.Width := 1;

  // ---- 节点 ----
  for i := 0 to NN - 1 do
    begin
      isStop := Stopped(i, FPlan);
      case FKind[i] of
        0: col := RGB(206, 154, 96);
        1: col := RGB(108, 144, 184);
        2: col := RGB(96, 160, 156);
      else
        col := RGB(150, 154, 164);
      end;
      if isStop then col := RGB(172, 74, 68);
      r := NODE_R[i];

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := col;
      cv.Pen.Width := 1;
      cv.Pen.Color := col;
      cv.Ellipse(FX[i] - r, FY[i] - r, FX[i] + r, FY[i] + r);
      cv.Brush.Style := bsClear;

      // 投诉客户加红环；未被覆盖的画虚线圈
      if FComp[i] then
        begin
          cv.Pen.Width := 2;
          if (COVER_M[FPlan, i - 11] = 0) then
            begin
              cv.Pen.Color := RGB(196, 60, 54);
              cv.Pen.Style := psDot;
            end
          else
            begin
              cv.Pen.Color := RGB(196, 60, 54);
              cv.Pen.Style := psSolid;
            end;
          cv.Ellipse(FX[i] - r - 4, FY[i] - r - 4, FX[i] + r + 4, FY[i] + r + 4);
          cv.Pen.Style := psSolid;
          cv.Pen.Width := 1;
        end;

      // 节点文字：原料名放圆外面，其余放圆内
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      s := NODE_NAME[i];
      if FKind[i] = 0 then
        begin
          cv.Font.Color := RGB(146, 106, 56);
          cv.TextOut(FX[i] - cv.TextWidth(s) div 2, FY[i] + r + 1, s);
        end
      else
        begin
          cv.Font.Color := clWhite;
          cv.TextOut(FX[i] - cv.TextWidth(s) div 2, FY[i] - 5, s);
        end;
    end;

  // ---- 图例（放在网络与底部表格之间的空档）----
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(120, 124, 132);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(206, 154, 96);
  cv.Ellipse(12, 376, 24, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(28, 378, '原料批次');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(108, 144, 184);
  cv.Ellipse(96, 376, 108, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(112, 378, '注塑机');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(96, 160, 156);
  cv.Ellipse(168, 376, 180, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(184, 378, '装配线');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(150, 154, 164);
  cv.Ellipse(240, 376, 252, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(256, 378, '客户（红环 = 投诉）');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(172, 74, 68);
  cv.Ellipse(392, 376, 404, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(408, 378, '当前方案停机');

  // 根因小标签（贴在节点上沿，不压别的东西）
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(176, 82, 74);
  cv.TextOut(FX[0] - 18, FY[0] - NODE_R[0] - 13, '根因');
  cv.Font.Style := [];
end;

procedure TLayaDefectNetForm.DrawTable(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 402, PW - 10, 403));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 410, '三种处置（判据：覆盖 3 个投诉客户，且停机 ≤ 3 台）');

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(330, 412, '覆盖');
  cv.TextOut(400, 412, '停机');
  cv.TextOut(462, 412, '漏掉');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 428 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(10, y0 + 3, ShortName(m));

      // 覆盖比例条（3 格）
      w := FCover[m] * 22;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(206, 150, 140);
      cv.FillRect(Rect(330, y0, 330 + w, y0 + 12));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(400, y0 + 3, Format('%d 台', [FStop[m]]));
      if FMiss[m] > 0 then cv.Font.Color := RGB(176, 82, 74)
      else cv.Font.Color := RGB(46, 122, 86);
      cv.TextOut(462, y0 + 3, Format('%d 个', [FMiss[m]]));
      cv.Font.Style := [];
    end;

  cv.Font.Size := 8;
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 516, '按单回溯只看到自己那条线；全停覆盖全了但误伤 4#/5# 和客户丁；按网络锁定刚好一刀切干净。');
end;

procedure TLayaDefectNetForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d/3', [FCover[FPlan]]);
  lblV2.Caption := Format('%d 台', [FStop[FPlan]]);
  lblV3.Caption := Format('%d 个', [FMiss[FPlan]]);
  lblV4.Caption := ShortName(FPlan);
end;

procedure TLayaDefectNetForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#node,kind,name,is_complaint');
    for i := 0 to NN - 1 do
      sl.Add(Format('%d,%d,%s,%d', [i + 1, FKind[i], NODE_NAME[i], Ord(FComp[i])]));
    sl.Add('#edge,a,b,affected');
    for i := 0 to NE - 1 do
      sl.Add(Format('%d,%d,%d,%d', [i + 1, FEa[i] + 1, FEb[i] + 1, Ord(FBad[i])]));
    sl.Add('#plan,cover,stop,miss,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d,%d,%d,%d', [m + 1, FCover[m], FStop[m], FMiss[m], Ord(OkPlan(m))]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaDefectNetForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaDefectNetForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
  bad: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin FWalk := 4; FWalkT := GetTickCount; btnPlanClick(nil); end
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
        LogLine(Format('selftest  : %d 个节点 / %d 条边', [NN, NE]));
        bad := 0;
        for i := 0 to NE - 1 do if FBad[i] then Inc(bad);
        LogLine(Format('selftest  : 受影响路径 %d 条 / 投诉客户 3 个（甲 乙 丙）', [bad]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 覆盖 %d / 停机 %d / 漏 %d / 判定 %d',
            [PlanName(m), FCover[m], FStop[m], FMiss[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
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

procedure TLayaDefectNetForm.AttachService;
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

procedure TLayaDefectNetForm.AttachWork;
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

procedure TLayaDefectNetForm.AttachDone;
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

procedure TLayaDefectNetForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaDefectNetForm.btnAdviceClick(Sender: TObject);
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
    'An assembly plant receives three complaints about broken snap fits, from three different customers, ' +
    'within one week. Quality engineers trace each complaint backwards on its own ticket: customer A leads ' +
    'to assembly line A and machines one and two; customer B leads to the same line A and the same two ' +
    'machines; customer C leads to line B and machine three. Nobody notices that all three tickets start ' +
    'from the same raw material lot, PA66 batch two four zero one, which was split across three moulding ' +
    'machines. A defect propagation network connects raw material lots to machines, then to assembly lines, ' +
    'then to customers. On the graph the root node has three branches, and each branch ends at a complaining ' +
    'customer. Tracing ticket by ticket stops two machines and still misses one customer. Shutting all five ' +
    'machines for three days covers everyone but also idles machines four and five and delays customer D who ' +
    'never had a problem. Locking down only the connected component of the root lot stops three machines and ' +
    'covers all three complaints. ' +
    'Question: which containment should be executed?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the containment plan.');
  LayaChoiceOption(FQuestions.O['act'], 'trace',
    'Trace each complaint backwards on its own ticket and stop the machines it names');
  LayaChoiceOption(FQuestions.O['act'], 'allstop',
    'Stop all five moulding machines for three days and check everything');
  LayaChoiceOption(FQuestions.O['act'], 'net',
    'Lock down the connected component of the suspect raw material lot');

  mi := 2;
  if FKey = 'trace' then mi := 0
  else if FKey = 'allstop' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判怎么围…）';
  TLayaBusy.Show(Self, '正在判围堵范围…', '缺陷网络 × 三种处置');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaDefectNetForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaDefectNetForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由质量总监最后定';

  mi := 2;
  if FKey = 'trace' then mi := 0
  else if FKey = 'allstop' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaDefectNetForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaDefectNetForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'net';
  FPlan := 0;

  Caption := '三起卡扣断裂，其实同一个原料批次（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildGraph;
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
    LogLine(Format('start     : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaDefectNetForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaDefectNetForm.FormDestroy(Sender: TObject);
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

procedure TLayaDefectNetForm.BuildUi;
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
      Caption := '三起卡扣断裂，其实同一个原料批次';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：一周内三个客户投诉卡扣断裂。质量部按投诉单一张张回溯，各自只看到自己那条线，谁也没发现三张单子' +
        '都指向同一批 PA66。缺陷传导网络把原料批次、注塑机、装配线、客户连成一张图，根因节点伸出几条支路，' +
        '就是几处火苗。按单回溯漏 1 个客户，全厂停 3 天误伤 4#/5#，按网络锁定刚好切干净。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该怎么围 ③【换方案】看按单回溯 / 全停 / 按网络锁定的覆盖与代价';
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
      Caption := '缺陷传导网络：红边 = 受同一批原料影响，红环 = 投诉客户，深红节点 = 当前方案停机';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '覆盖投诉客户'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 130; Top := 8; Caption := '停机台数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 130; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 218; Top := 8; Caption := '漏掉客户'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 218; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前处置'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：怎么围'; OnClick := btnAdviceClick;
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
        '· 橙 = 原料批次，蓝 = 注塑机，青 = 装配线，灰 = 客户；' + sLineBreak +
        '· 红边 = 在问题批次的下游；' + sLineBreak +
        '· 红环 = 投诉客户，虚线圈 = 当前方案没覆盖到；' + sLineBreak +
        '· 深红节点 = 当前方案要停的机器；' + sLineBreak +
        '· 一个根因的连通分量，就是最小围堵范围；' + sLineBreak +
        '· 停得少不一定好，停得多也不一定安全 ——' + sLineBreak +
        '  既要覆盖完，又不能误伤无辜。';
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

procedure TLayaDefectNetForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaDefectNetForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
