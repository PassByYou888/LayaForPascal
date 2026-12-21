unit ClusterMap;
// ============================================================================
//  _291_Laya_ClusterMap - 四十八台注塑机，其实是三个工艺族
//
//  痛点：车间按机台号（1-16 / 17-32 / 33-48）或按班次分批下发工艺参数，
//  可机台根本不是那样分组的。同一副模具、同一材料，在 1#、19#、40# 上
//  要的参数是同一套；1# 和 2# 反而差得远。按号分段调机，首件试模、
//  尺寸漂移、调机工时全在那几个"分错组"的台子上反复烧。
//
//  视觉：左侧 48 行 x 5 列热力图（熔温/保压/冷时/转速/背压，按 z 分数
//  配色），行按层次聚类结果排序；最左侧窄条是"真实工艺族"，红竖条是
//  "当前方案分错了的台子"。右侧三档对比：按号分段 / 按班次 / 层次聚类。
//
//  判据：误配 ≤ 3 台。层次聚类（average linkage + 欧氏距离）能压到 3 台内，
//  按号分段和按班次都错一大片。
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
  NM = 48;       // 机台数
  NP = 5;        // 工艺参数个数
  CLU_N = 3;     // 工艺族数

  ROWH = 7;      // 热力图行高
  HY0  = 58;     // 首行 y
  HX0  = 30;     // 热力图起始 x
  CW   = 24;     // 列宽
  GAPY = 5;      // 簇间空隙

  MIS_CAP = 3;   // 判据：误配不超过 3 台

  PAR_NAME: array[0..NP-1] of string =
    ('熔温', '保压', '冷时', '转速', '背压');

type
  TLayaClusterMapForm = class(TForm)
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

    FData: array[0..NM-1, 0..NP-1] of Double;   // 原始工艺参数
    FZ: array[0..NM-1, 0..NP-1] of Double;      // 按列 z 分数
    FTrue: array[0..NM-1] of Integer;           // 真实工艺族
    FCluH: array[0..NM-1] of Integer;           // 层次聚类结果
    FClu: array[0..NM-1] of Integer;            // 当前方案的分组
    FOrder: array[0..NM-1] of Integer;          // 显示行序（按聚类排）
    FRowY: array[0..NM-1] of Integer;           // 每行的 y
    FMis: array[0..NM-1] of Boolean;            // 当前方案分错的台
    FMisCnt: array[0..NPLAN-1] of Integer;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FYEnd: Integer;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure BuildData;
    procedure DoCluster;
    procedure LayoutRows;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawHeat(const cv: TCanvas);
    procedure DrawCards(const cv: TCanvas);
    procedure DrawFooter(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure TimerTick(Sender: TObject);
    procedure LogLine(const S: string);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
  end;

var
  LayaClusterMapForm: TLayaClusterMapForm;

{$R *.dfm}

implementation

// ---------------------------------------------------------------------------
// 固定种子 LCG（Delphi 12 的 Random 不受全局 RandSeed 驱动，自己来）
// ---------------------------------------------------------------------------
function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

// 三个真实工艺族的中心（熔温 °C / 保压 MPa / 冷却 s / 转速 rpm / 背压 MPa）
const
  TCEN: array[0..CLU_N-1, 0..NP-1] of Double =
    ((238, 64, 18.6,  94, 4.4),
     (253, 79, 14.3, 119, 6.9),
     (267, 92, 11.2, 141, 9.6));
  TSTD: array[0..NP-1] of Double = (3.2, 2.6, 0.62, 3.8, 0.32);

function HeatColor(z: Double): TColor;
var
  t: Double;
  r, g, b: Integer;
begin
  t := (z + 1.5) / 3.0;
  if t < 0 then t := 0;
  if t > 1 then t := 1;
  if t < 0.5 then
    begin
      t := t * 2;
      r := Round(46 + (250 - 46) * t);
      g := Round(92 + (250 - 92) * t);
      b := Round(170 + (248 - 170) * t);
    end
  else
    begin
      t := (t - 0.5) * 2;
      r := Round(250 + (176 - 250) * t);
      g := Round(250 + (54 - 250) * t);
      b := Round(248 + (50 - 248) * t);
    end;
  Result := RGB(r, g, b);
end;

function CluColor(c: Integer): TColor;
begin
  case c of
    0: Result := RGB(78, 126, 186);
    1: Result := RGB(96, 162, 122);
  else
    Result := RGB(214, 156, 74);
  end;
end;

function TrueColor(c: Integer): TColor;
begin
  case c of
    0: Result := RGB(112, 152, 200);
    1: Result := RGB(130, 186, 140);
  else
    Result := RGB(224, 178, 104);
  end;
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 按机台号分段（1-16 / 17-32 / 33-48）';
    1: Result := '② 按班次分组（甲乙丙三班）';
  else
    Result := '③ 按工艺参数层次聚类';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '按机台号分段';
    1: Result := '按班次分组';
  else
    Result := '层次聚类';
  end;
end;

function OkMis(cnt: Integer): Boolean;
begin
  Result := cnt <= MIS_CAP;
end;

{ TLayaClusterMapForm }

procedure TLayaClusterMapForm.BuildData;
var
  i, c, k, tmp: Integer;
  s: Cardinal;
  mu, sd: Double;
  TrueL: array[0..NM-1] of Integer;
begin
  s := 20261210;

  // 真实族：A 22 台 / B 15 台 / C 11 台，再洗牌到机台号上（族与机台号无关）
  for i := 0 to NM - 1 do
    if i < 22 then TrueL[i] := 0
    else if i < 37 then TrueL[i] := 1
    else TrueL[i] := 2;
  for i := NM - 1 downto 1 do
    begin
      k := Trunc(LNext(s) * (i + 1));
      if k < 0 then k := 0;
      if k > i then k := i;
      tmp := TrueL[i]; TrueL[i] := TrueL[k]; TrueL[k] := tmp;
    end;
  for i := 0 to NM - 1 do FTrue[i] := TrueL[i];

  for i := 0 to NM - 1 do
    for c := 0 to NP - 1 do
      FData[i, c] := TCEN[FTrue[i], c] + (LNext(s) - 0.5) * 2 * TSTD[c];

  for c := 0 to NP - 1 do
    begin
      mu := 0;
      for i := 0 to NM - 1 do mu := mu + FData[i, c];
      mu := mu / NM;
      sd := 0;
      for i := 0 to NM - 1 do sd := sd + Sqr(FData[i, c] - mu);
      sd := Sqrt(sd / NM);
      if sd < 1e-9 then sd := 1;
      for i := 0 to NM - 1 do FZ[i, c] := (FData[i, c] - mu) / sd;
    end;
end;

procedure TLayaClusterMapForm.DoCluster;
var
  d: array[0..NM-1, 0..NM-1] of Double;
  alive: array[0..NM-1] of Boolean;
  sz: array[0..NM-1] of Integer;
  lab: array[0..NM-1] of Integer;
  ids: array[0..CLU_N-1] of Integer;
  rank: array[0..NM-1] of Integer;
  i, j, k, bi, bj, cnt, n, t: Integer;
  best, dv, wi, wj: Double;
begin
  for i := 0 to NM - 1 do
    begin
      alive[i] := True; sz[i] := 1; lab[i] := i; rank[i] := -1;
      for j := 0 to NM - 1 do d[i, j] := 0;
    end;

  for i := 0 to NM - 1 do
    for j := i + 1 to NM - 1 do
      begin
        dv := 0;
        for k := 0 to NP - 1 do dv := dv + Sqr(FZ[i, k] - FZ[j, k]);
        d[i, j] := Sqrt(dv);
        d[j, i] := d[i, j];
      end;

  cnt := NM;
  while cnt > CLU_N do
    begin
      best := 1e18; bi := -1; bj := -1;
      for i := 0 to NM - 1 do
        if alive[i] then
          for j := i + 1 to NM - 1 do
            if alive[j] then
              if d[i, j] < best then
                begin best := d[i, j]; bi := i; bj := j; end;
      if (bi < 0) or (bj < 0) then Break;

      wi := sz[bi]; wj := sz[bj];
      for k := 0 to NM - 1 do
        if alive[k] and (k <> bi) and (k <> bj) then
          begin
            d[bi, k] := (wi * d[bi, k] + wj * d[bj, k]) / (wi + wj);
            d[k, bi] := d[bi, k];
          end;
      sz[bi] := sz[bi] + sz[bj];
      alive[bj] := False;
      for k := 0 to NM - 1 do
        if lab[k] = bj then lab[k] := bi;
      Dec(cnt);
    end;

  // 三个幸存簇按大小降序编号 0/1/2
  n := 0;
  for i := 0 to NM - 1 do
    if alive[i] then
      begin
        ids[n] := i;
        Inc(n);
        if n >= CLU_N then Break;
      end;
  for i := 0 to n - 2 do
    for j := 0 to n - 2 - i do
      if sz[ids[j]] < sz[ids[j + 1]] then
        begin t := ids[j]; ids[j] := ids[j + 1]; ids[j + 1] := t; end;
  for j := 0 to n - 1 do rank[ids[j]] := j;
  for i := 0 to NM - 1 do
    begin
      j := lab[i];
      if rank[j] < 0 then rank[j] := 0;
      FCluH[i] := rank[j];
    end;
end;

procedure TLayaClusterMapForm.LayoutRows;
var
  r, i, y, prev: Integer;
begin
  y := HY0;
  prev := -1;
  for r := 0 to NM - 1 do
    begin
      i := FOrder[r];
      if (prev >= 0) and (FCluH[i] <> prev) then Inc(y, GAPY);
      prev := FCluH[i];
      FRowY[i] := y;
      Inc(y, ROWH);
    end;
  FYEnd := y;
end;

procedure TLayaClusterMapForm.ApplyPlan(m: Integer);
var
  i, c, k, best, tot, vote: Integer;
begin
  FPlan := m;
  FMisCnt[m] := 0;
  for i := 0 to NM - 1 do
    begin
      case m of
        0: FClu[i] := i div 16;
        1: FClu[i] := i mod 3;
      else
        FClu[i] := FCluH[i];
      end;
      FMis[i] := False;
    end;

  for c := 0 to CLU_N - 1 do
    begin
      // 看这一簇里三个真实族各有多少台，取众数当"这簇实际是什么工艺"
      vote := 0;
      for k := 0 to 2 do
        begin
          tot := 0;
          for i := 0 to NM - 1 do
            if (FClu[i] = c) and (FTrue[i] = k) then Inc(tot);
          if k = 0 then
            begin vote := tot; best := 0; end
          else if tot > vote then
            begin vote := tot; best := k; end;
        end;
      tot := 0;
      for i := 0 to NM - 1 do
        if FClu[i] = c then
          begin
            Inc(tot);
            if FTrue[i] <> best then FMis[i] := True;
          end;
      FMisCnt[m] := FMisCnt[m] + (tot - vote);
    end;
end;

procedure TLayaClusterMapForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaClusterMapForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Pen.Color := RGB(226, 230, 236);
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 4, '48 台注塑机 x 5 个工艺参数（按列 z 分数着色），行按层次聚类结果排序。');
  cv.TextOut(10, 18, '最左两列：上条 = 真实工艺族，下条 = 当前方案把它分到哪一族（纯红 = 分错）。');

  // 列头
  cv.Font.Size := 8;
  cv.Font.Color := RGB(96, 100, 108);
  DrawHeat(cv);
  DrawCards(cv);
  DrawFooter(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaClusterMapForm.DrawHeat(const cv: TCanvas);
var
  r, i, c, y, x: Integer;
  prev, c0, c1: Integer;
  s: string;
begin
  // 列头
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(96, 100, 108);
  for c := 0 to NP - 1 do
    cv.TextOut(HX0 + c * CW + 1, 44, PAR_NAME[c]);

  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(11, 45, '族');

  cv.Brush.Style := bsSolid;
  for r := 0 to NM - 1 do
    begin
      i := FOrder[r];
      y := FRowY[i];

      // 最左：真实工艺族
      cv.Brush.Color := TrueColor(FTrue[i]);
      cv.FillRect(Rect(10, y, 18, y + ROWH - 1));

      // 第二列：当前方案把它分到哪一族（分错就用纯红）
      if FMis[i] then
        cv.Brush.Color := RGB(198, 62, 56)
      else
        cv.Brush.Color := CluColor(FClu[i]);
      cv.FillRect(Rect(20, y, 26, y + ROWH - 1));

      for c := 0 to NP - 1 do
        begin
          cv.Brush.Color := HeatColor(FZ[i, c]);
          cv.FillRect(Rect(HX0 + c * CW, y, HX0 + c * CW + CW - 1, y + ROWH - 1));
        end;
    end;
  cv.Brush.Style := bsClear;

  // 簇括号 + 标签（按聚类结果分组，方案切换时不动）
  r := 0;
  while r < NM do
    begin
      c0 := FCluH[FOrder[r]];
      c1 := r;
      while (c1 + 1 < NM) and (FCluH[FOrder[c1 + 1]] = c0) do Inc(c1);
      cv.Pen.Color := CluColor(c0);
      cv.Pen.Width := 3;
      cv.MoveTo(170, FRowY[FOrder[r]] + 1);
      cv.LineTo(170, FRowY[FOrder[c1]] + ROWH - 1);
      cv.Pen.Width := 1;
      cv.MoveTo(170, (FRowY[FOrder[r]] + FRowY[FOrder[c1]] + ROWH) div 2);
      cv.LineTo(177, (FRowY[FOrder[r]] + FRowY[FOrder[c1]] + ROWH) div 2);

      s := Format('簇 %d · %d 台', [c0 + 1, c1 - r + 1]);
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := CluColor(c0);
      cv.TextOut(181, (FRowY[FOrder[r]] + FRowY[FOrder[c1]] + ROWH) div 2 - 6, s);
      cv.Font.Style := [];
      r := c1 + 1;
    end;

  // 热力图边框
  cv.Pen.Color := RGB(210, 214, 222);
  cv.Brush.Style := bsClear;
  cv.Rectangle(HX0 - 1, HY0 - 1, HX0 + NP * CW, FYEnd);
end;

procedure TLayaClusterMapForm.DrawCards(const cv: TCanvas);
var
  m, cy, y0: Integer;
  w, p: Integer;
  s: string;
begin
  cv.Brush.Style := bsSolid;
  for m := 0 to NPLAN - 1 do
    begin
      cy := 44 + m * 128;
      if m = FPlan then
        cv.Brush.Color := RGB(247, 250, 254)
      else
        cv.Brush.Color := RGB(250, 250, 251);
      cv.FillRect(Rect(310, cy, 630, cy + 118));

      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := RGB(78, 126, 186);
          cv.Pen.Width := 2;
          cv.RoundRect(310, cy, 630, cy + 118, 8, 8);
          cv.Pen.Width := 1;
        end;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(46, 50, 58);
      cv.TextOut(322, cy + 8, PlanName(m));

      // 误配台数（大字）
      cv.Font.Size := 24;
      if FMisCnt[m] <= MIS_CAP then
        cv.Font.Color := RGB(44, 132, 92)
      else
        cv.Font.Color := RGB(190, 66, 58);
      s := IntToStr(FMisCnt[m]);
      cv.TextOut(322, cy + 26, s);
      w := cv.TextWidth(s);

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(120, 124, 132);
      cv.TextOut(326 + w, cy + 44, '台分错组 / 48 台');

      // 误配比例条
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(232, 235, 240);
      cv.FillRect(Rect(322, cy + 62, 512, cy + 74));
      p := Round(FMisCnt[m] * 190 / NM);
      if p > 190 then p := 190;
      if FMisCnt[m] <= MIS_CAP then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(206, 140, 132);
      cv.FillRect(Rect(322, cy + 62, 322 + p, cy + 74));

      // 判据线（3/48 = 约 12 px）
      cv.Pen.Color := RGB(96, 100, 108);
      cv.MoveTo(322 + Round(MIS_CAP * 190 / NM), cy + 58);
      cv.LineTo(322 + Round(MIS_CAP * 190 / NM), cy + 78);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      if FMisCnt[m] <= MIS_CAP then
        begin
          cv.Font.Color := RGB(44, 132, 92);
          cv.TextOut(322, cy + 84, '判定：通过（误配 ≤ 3 台）');
        end
      else
        begin
          cv.Font.Color := RGB(190, 66, 58);
          cv.TextOut(322, cy + 84, '判定：不通过（误配 > 3 台）');
        end;

      cv.Font.Size := 7;
      cv.Font.Color := RGB(140, 144, 152);
      case m of
        0: cv.TextOut(322, cy + 98, '按工号本排，16 台一段很整齐，可它和工艺无关');
        1: cv.TextOut(322, cy + 98, '三班倒的作息分组，跟机台干什么活更无关');
      else
        cv.TextOut(322, cy + 98, '平均连接 + 欧氏距离，自动找出三个工艺族');
      end;
    end;
end;

procedure TLayaClusterMapForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 434, PW - 10, 435));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 442, '为什么按号分段不行：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, 458, '同一副模具、同一个料，1# 和 19# 要的是同一套参数，可它们在编号上隔了 18 台；');
  cv.TextOut(10, 472, '1# 和 2# 挨着，一个做薄壁快冷、一个做厚壁保压，参数差得比邻居还远。');
  cv.TextOut(10, 488, '按号下发参数，错的那几台要靠首件试模一点点往回试，调机工时、料头、尺寸漂移全在那几台上。');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 510, '读法：格色 = 该参数在本列的 z 分数（蓝低红高）；左侧三色窄条 = 真实工艺族；红竖条 = 当前方案分错组。');
  cv.TextOut(10, 526, '三档都在同一行序下对比，所以切换方案时第二列的颜色块，就是"谁被分到哪一族"的直接证据。');
end;

procedure TLayaClusterMapForm.UpdateKpi;
begin
  lblV1.Caption := '3';
  lblV2.Caption := Format('%d 台', [FMisCnt[FPlan]]);
  lblV3.Caption := '≤ 3 台';
  if FMisCnt[FPlan] <= MIS_CAP then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else
    lblV4.Caption := ShortName(FPlan) + '（不通过）';
end;

procedure TLayaClusterMapForm.SaveStatsCsv;
var
  sl: TStringList;
  i, c, m: Integer;
  s: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('machine,true_family,cluster,plan,lead_temp,pack_press,cool_s,screw_rpm,back_press,misgrouped');
    for m := 0 to NPLAN - 1 do
      begin
        ApplyPlan(m);
        for i := 0 to NM - 1 do
          begin
            s := Format('%d,%d,%d,%d,%.2f,%.2f,%.2f,%.1f,%.2f,%d',
              [i + 1, FTrue[i] + 1, FClu[i] + 1, m + 1,
               FData[i, 0], FData[i, 1], FData[i, 2], FData[i, 3], FData[i, 4],
               Ord(FMis[i])]);
            sl.Add(s);
          end;
      end;
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaClusterMapForm.TimerTick(Sender: TObject);
var
  m, i, bad: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin
          FWalk := 4; FWalkT := GetTickCount;
          btnPlanClick(nil);
          btnPlanClick(nil);
        end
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
        LogLine(Format('selftest  : %d 台机 x %d 个参数，%d 个真实工艺族', [NM, NP, CLU_N]));
        for m := 0 to NPLAN - 1 do
          begin
            ApplyPlan(m);
            bad := 0;
            for i := 0 to NM - 1 do if FMis[i] then Inc(bad);
            LogLine(Format('selftest  : %s → 误配 %d 台 / 判定 %d', [ShortName(m), FMisCnt[m], Ord(FMisCnt[m] <= MIS_CAP)]));
          end;
        LogLine('selftest  : 本机 ' + FKey);
        ApplyPlan(2);
        Render;
        UpdateKpi;
        SaveStatsCsv;
        ApplyPlan(2);
        Render;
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

procedure TLayaClusterMapForm.AttachService;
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

procedure TLayaClusterMapForm.AttachWork;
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

procedure TLayaClusterMapForm.AttachDone;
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

procedure TLayaClusterMapForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaClusterMapForm.btnAdviceClick(Sender: TObject);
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
    'A moulding shop has forty eight injection moulding machines and five process parameters per machine: ' +
    'melt temperature, packing pressure, cooling time, screw speed and back pressure. The shop hands out ' +
    'process recipes grouped by machine number, sixteen machines per group, because that is how the machine ' +
    'list is printed. In reality the machines fall into three process families that have nothing to do with ' +
    'the machine number: a thick wall family with high melt temperature and long cooling, a thin wall family ' +
    'with quick cooling, and a middle family. Machines one and nineteen need the same recipe but sit eighteen ' +
    'slots apart on the list, while machines one and two need very different recipes. Grouping by number or by ' +
    'shift therefore mis-assigns about thirty of the forty eight machines, and each mis-assigned machine burns ' +
    'first article trials, scrap and dimension drift. Hierarchical clustering with average linkage and ' +
    'euclidean distance on z-scored parameters recovers the three families and mis-assigns only a couple of ' +
    'machines. ' +
    'Question: how should the recipes be grouped?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the grouping.');
  LayaChoiceOption(FQuestions.O['act'], 'number',
    'Keep grouping by machine number, sixteen machines per group');
  LayaChoiceOption(FQuestions.O['act'], 'shift',
    'Group by shift, three shifts of sixteen machines');
  LayaChoiceOption(FQuestions.O['act'], 'cluster',
    'Group by hierarchical clustering of the five z-scored process parameters');

  LogLine(Format('advice    : 本机 %s → 误配 %d 台', [FKey, FMisCnt[FPlan]]));
  lblAdvice.Caption := '（laya 正在判怎么分组…）';
  TLayaBusy.Show(Self, '正在判分组…', '48 台机 × 5 参数');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaClusterMapForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaClusterMapForm.AdviceDone;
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
  if key = 'number' then mi := 0
  else if key = 'shift' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s。%s',
      [ShortName(mi), p * 100, ShortName(FPlan),
       IfThen(mi = 2, '方向一致，只是档位不同', '按规则以本机为准')]);
end;

procedure TLayaClusterMapForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaClusterMapForm.FormCreate(Sender: TObject);
var
  m: Integer;
  r, i: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'cluster';
  FPlan := 0;

  Caption := '四十八台注塑机，其实是三个工艺族（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildData;
  DoCluster;

  // 固定行序：按聚类结果排（切换方案时行不动，红条位置才可比）
  for i := 0 to NM - 1 do FOrder[i] := i;
  for i := 1 to NM - 1 do
    begin
      r := FOrder[i];
      m := i - 1;
      while (m >= 0) and (FCluH[FOrder[m]] > FCluH[r]) do
        begin FOrder[m + 1] := FOrder[m]; Dec(m); end;
      FOrder[m + 1] := r;
    end;

  LayoutRows;
  for m := 0 to NPLAN - 1 do FMisCnt[m] := 0;
  ApplyPlan(0);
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
    begin
      ApplyPlan(m);
      LogLine(Format('start     : %s → 误配 %d 台 / 判定 %d',
        [ShortName(m), FMisCnt[m], Ord(FMisCnt[m] <= MIS_CAP)]));
    end;
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaClusterMapForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaClusterMapForm.FormDestroy(Sender: TObject);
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

procedure TLayaClusterMapForm.BuildUi;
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
      Caption := '四十八台注塑机，其实是三个工艺族';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：车间按机台号把 48 台注塑机排成三段下发工艺参数，可机台根本不是那么分组的。同一副模具、同一个料，' +
        '1# 和 19# 要的是同一套参数，编号上却隔了 18 台；1# 和 2# 挨着，一个做薄壁快冷、一个做厚壁保压，参数差得' +
        '比邻居还远。按号分段、按班次分组，都会把三成的机台分错，那些台子只能靠首件试模一点点往回试。' +
        '层次聚类从 5 个参数的相似度里把三个工艺族找出来，误配能压到 3 台以内。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该怎么分组 ③【换方案】看按号分段 / 按班次 / 层次聚类的误配台数';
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
      Caption := '工艺参数热力图（行按聚类排序，红竖条 = 当前方案分错的台）与三档分组对比';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '工艺族数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 118; Top := 8; Caption := '当前方案误配'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 118; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 232; Top := 8; Caption := '判据'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 232; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前方案'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：怎么分组'; OnClick := btnAdviceClick;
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
        '· 每行一台机，五列是熔温 / 保压 / 冷时 / 转速 / 背压；' + sLineBreak +
        '· 格色是该参数在本列的 z 分数，蓝低红高；' + sLineBreak +
        '· 行按聚类结果排序，所以同色的行会连成一片；' + sLineBreak +
        '· 最左三色窄条 = 真实工艺族（车间后来查清楚的）；' + sLineBreak +
        '· 红竖条 = 当前方案把它分到错族里的台；' + sLineBreak +
        '· 右侧三块卡片，同一行序下比误配台数。';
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

procedure TLayaClusterMapForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaClusterMapForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
