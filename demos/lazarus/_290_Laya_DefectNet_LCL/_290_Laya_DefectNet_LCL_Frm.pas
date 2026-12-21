unit _290_Laya_DefectNet_LCL_Frm;
// ============================================================================
//  _290_Laya_DefectNet - three broken snap fit complaints, one raw material lot
//
//  Three customers complain about broken snap fits within one week. Quality
//  traces each ticket on its own: customer A leads to assembly line A and
//  machines 1 and 2, customer B to the same machines, customer C to line B and
//  machine 3. Nobody notices that all three tickets start from the same PA66 lot,
//  batch 2401, split across three moulding machines.
//
//  The defect propagation network wires raw material lots to machines, machines
//  to assembly lines, lines to customers. The root node has three branches and
//  every branch ends at a complaining customer.
//
//  The three containments differ a lot in price: ticket tracing stops 2 machines
//  and misses a customer; shutting all 5 for three days also idles 4 and 5 and
//  delays customer D; locking the connected component of the lot stops 3 and
//  covers everything.
//
//  Port notes: the Fruchterman-Reingold pass below still runs, but its output is
//  overwritten by the fixed layered coordinates, exactly as in the VCL original.
//  RGB() -> MakeRGB(), the -walk screenshot walkthrough was not carried over.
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
  NN = 15;      // 3 raw materials + 5 machines + 3 lines + 4 customers
  NE = 20;

  GX0 = 58; GX1 = 566;
  GY0 = 76; GY1 = 372;

type
  TLayaDefectNetForm = class(TForm)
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

    FX, FY: array[0..NN-1] of Integer;
    FKind: array[0..NN-1] of Integer;      // 0 raw 1 machine 2 line 3 customer
    FComp: array[0..NN-1] of Boolean;      // complaining customer
    FEa, FEb: array[0..NE-1] of Integer;
    FBad: array[0..NE-1] of Boolean;       // affected path
    FReach: array[0..NN-1] of Boolean;     // reachable downstream of the root
    FCover, FStop, FMiss: array[0..NPLAN-1] of Integer;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure BuildGraph;
    procedure ComputeAll;
    procedure PickLocal;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  OkPlan(const m: Integer): Boolean;
    function  Stopped(const node, m: Integer): Boolean;
    procedure Render;
    procedure DrawNet(const cv: TCanvas);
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
  LayaDefectNetForm: TLayaDefectNetForm;

implementation

{$R *.lfm}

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
  // three containments: which machines stop (index 3..7) and which complaints
  // are covered (index 11..13, order A B C)
  STOP_M: array[0..NPLAN-1, 0..4] of Integer =
    ((1, 1, 0, 0, 0),
     (1, 1, 1, 1, 1),
     (1, 1, 1, 0, 0));
  COVER_M: array[0..NPLAN-1, 0..3] of Integer =   // A B C D
    ((1, 1, 0, 0),
     (1, 1, 1, 1),
     (1, 1, 1, 0));

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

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

function TLayaDefectNetForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'trace' then Result := 0
  else if k = 'allstop' then Result := 1
  else Result := 2;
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
  // node classes and reachability flags
  for i := 0 to NN - 1 do
    begin
      if i <= 2 then FKind[i] := 0
      else if i <= 7 then FKind[i] := 1
      else if i <= 10 then FKind[i] := 2
      else FKind[i] := 3;
      FComp[i] := (i >= 11) and (i <= 13);
    end;

  // edges, direction is material to customer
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

  // an edge is affected when its tail is reachable from the suspect lot
  for i := 0 to NN - 1 do FReach[i] := False;
  FReach[0] := True;
  for iter := 1 to NN do
    for k := 0 to NE - 1 do
      if FReach[FEa[k]] then FReach[FEb[k]] := True;
  for k := 0 to NE - 1 do
    FBad[k] := FReach[FEa[k]];

  // start from a layered layout with a deterministic jitter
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

  // Fruchterman-Reingold, kept for fidelity; the layered fix-up below wins
  kk := Sqrt((GX1 - GX0) * (GY1 - GY0) / NN) * 0.82;
  for i := 0 to NN - 1 do begin vx[i] := 0; vy[i] := 0; end;
  for iter := 1 to 220 do
    begin
      for i := 0 to NN - 1 do begin vx[i] := 0; vy[i] := 0; end;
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

  // fixed layered coordinates: the layer structure reads better than a force
  // directed blob, and it is what the original finally draws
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

{ -------------------------------------------------------------------- draw --- }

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
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(10, 4, '原料批次 → 注塑机 → 装配线 → 客户；红边 = 同一批原料的下游支路，深红节点 = 当前方案要停的机器');

  FStage := 'net';
  DrawNet(cv);
  FStage := 'table';
  DrawTable(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaDefectNetForm.DrawNet(const cv: TCanvas);
var
  i, k, r: Integer;
  col: TColor;
  s: string;
  isStop: Boolean;
begin
  // edges
  for k := 0 to NE - 1 do
    begin
      i := FEa[k];
      if FBad[k] then
        begin
          cv.Pen.Width := 2;
          cv.Pen.Color := MakeRGB(206, 112, 106);
        end
      else
        begin
          cv.Pen.Width := 1;
          cv.Pen.Color := MakeRGB(212, 216, 224);
        end;
      cv.MoveTo(FX[i], FY[i]);
      cv.LineTo(FX[FEb[k]], FY[FEb[k]]);
    end;
  cv.Pen.Width := 1;

  // nodes
  for i := 0 to NN - 1 do
    begin
      isStop := Stopped(i, FPlan);
      case FKind[i] of
        0: col := MakeRGB(206, 154, 96);
        1: col := MakeRGB(108, 144, 184);
        2: col := MakeRGB(96, 160, 156);
      else
        col := MakeRGB(150, 154, 164);
      end;
      if isStop then col := MakeRGB(172, 74, 68);
      r := NODE_R[i];

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := col;
      cv.Pen.Width := 1;
      cv.Pen.Color := col;
      cv.Ellipse(FX[i] - r, FY[i] - r, FX[i] + r, FY[i] + r);
      cv.Brush.Style := bsClear;

      // complainants get a red ring, uncovered ones a dotted ring
      if FComp[i] then
        begin
          cv.Pen.Width := 2;
          if (COVER_M[FPlan, i - 11] = 0) then
            begin
              cv.Pen.Color := MakeRGB(196, 60, 54);
              cv.Pen.Style := psDot;
            end
          else
            begin
              cv.Pen.Color := MakeRGB(196, 60, 54);
              cv.Pen.Style := psSolid;
            end;
          cv.Ellipse(FX[i] - r - 4, FY[i] - r - 4, FX[i] + r + 4, FY[i] + r + 4);
          cv.Pen.Style := psSolid;
          cv.Pen.Width := 1;
        end;

      // raw material names sit outside the circle, everything else inside
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      s := NODE_NAME[i];
      if FKind[i] = 0 then
        begin
          cv.Font.Color := MakeRGB(146, 106, 56);
          cv.TextOut(FX[i] - cv.TextWidth(s) div 2, FY[i] + r + 1, s);
        end
      else
        begin
          cv.Font.Color := clWhite;
          cv.TextOut(FX[i] - cv.TextWidth(s) div 2, FY[i] - 5, s);
        end;
    end;

  // legend, in the gap between the network and the table
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(206, 154, 96);
  cv.Ellipse(12, 376, 24, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(28, 378, '原料批次');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(108, 144, 184);
  cv.Ellipse(96, 376, 108, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(112, 378, '注塑机');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(96, 160, 156);
  cv.Ellipse(168, 376, 180, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(184, 378, '装配线');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(150, 154, 164);
  cv.Ellipse(240, 376, 252, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(256, 378, '客户（红环 = 投诉）');
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(172, 74, 68);
  cv.Ellipse(392, 376, 404, 388);
  cv.Brush.Style := bsClear;
  cv.TextOut(408, 378, '当前方案停机');

  // root tag above the root node, clear of everything else
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(176, 82, 74);
  cv.TextOut(FX[0] - 18, FY[0] - NODE_R[0] - 13, '根因');
  cv.Font.Style := [];
end;

procedure TLayaDefectNetForm.DrawTable(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 402, PW - 10, 403));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 410, '三种处置（判据：覆盖 3 个投诉客户，且停机 ≤ 3 台）');

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(330, 412, '覆盖');
  cv.TextOut(400, 412, '停机');
  cv.TextOut(462, 412, '漏掉');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 428 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(10, y0 + 3, ShortName(m));

      // coverage bar, three cells
      w := FCover[m] * 22;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(206, 150, 140);
      cv.FillRect(Rect(330, y0, 330 + w, y0 + 12));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(400, y0 + 3, Format('%d 台', [FStop[m]]));
      if FMiss[m] > 0 then cv.Font.Color := MakeRGB(176, 82, 74)
      else cv.Font.Color := MakeRGB(46, 122, 86);
      cv.TextOut(462, y0 + 3, Format('%d 个', [FMiss[m]]));
      cv.Font.Style := [];
    end;

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 516, '按单回溯只看到自己那条线；全停覆盖全了但误伤 4#/5# 和客户丁；按网络锁定刚好一刀切干净。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaDefectNetForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d/3', [FCover[FPlan]]);
  lblV2.Caption := Format('%d 台', [FStop[FPlan]]);
  lblV3.Caption := Format('%d 个', [FMiss[FPlan]]);
  lblV4.Caption := ShortName(FPlan);

  lblRule.Caption :=
    '缺陷传导网络怎么读：' + LineEnding +
    '· 左列 = 原料批次，第二列 = 注塑机；' + LineEnding +
    '· 第三列 = 装配线，右列 = 客户；' + LineEnding +
    '· 红边 = 从疑似批次可达的下游支路；' + LineEnding +
    '· 深红节点 = 当前方案要停的机台；' + LineEnding +
    '· 客户上的红环 = 投诉，虚线圈 = 本方案没覆盖；' + LineEnding +
    '· 按单回溯会漏，全厂全停会误伤，' + LineEnding +
    '  按连通分量锁定才是刚好一刀。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaDefectNetForm.SaveScreenshot;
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

procedure TLayaDefectNetForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaDefectNetForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判怎么围…）';
  TLayaBusy.Show(Self, '正在判围堵范围…', '缺陷网络 × 三种处置');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      '本机：' + FKey + LineEnding + '不一致 —— 由质量总监最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaDefectNetForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaDefectNetForm.TimerTick(Sender: TObject);
var
  m, i, bad: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaDefectNetForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'net';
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

    BuildGraph;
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
      LogLine(Format('start     : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));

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

procedure TLayaDefectNetForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaDefectNetForm.FormDestroy(Sender: TObject);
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

procedure TLayaDefectNetForm.LayoutAll;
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

procedure TLayaDefectNetForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
