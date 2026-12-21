unit _291_Laya_ClusterMap_LCL_Frm;
// ============================================================================
//  _291_Laya_ClusterMap - forty eight moulding machines, really three families
//
//  The shop hands out process recipes grouped by machine number (1-16, 17-32,
//  33-48) or by shift, but the machines are not grouped that way at all. The same
//  mould and the same material on machines 1, 19 and 40 want the same recipe,
//  while machines 1 and 2 want quite different ones. Grouping by number therefore
//  mis-assigns about a third of the shop, and those machines burn first article
//  trials, scrap and dimension drift.
//
//  Left: a 48 row by 5 column heat map (melt temperature, packing pressure,
//  cooling time, screw speed, back pressure, coloured by column z score), rows
//  ordered by the hierarchical clustering result. The narrow strip on the far left
//  is the true process family, the red band marks machines the current plan gets
//  wrong. Right: the three plans side by side.
//
//  Criterion: at most 3 mis-assigned machines. Average linkage clustering on
//  euclidean distance meets it; grouping by number or by shift misses badly.
//
//  Port notes: fixed seed LCG kept bit exact (Cardinal wrap around), RGB() ->
//  MakeRGB(), sLineBreak -> LineEnding, the CSV stays plain ASCII.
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
  NM = 48;       // machines
  NP = 5;        // process parameters
  CLU_N = 3;     // process families

  ROWH = 7;      // heat map row height
  HY0  = 58;     // first row y
  HX0  = 30;     // heat map left x
  CW   = 24;     // column width
  GAPY = 5;      // gap between clusters

  MIS_CAP = 3;   // criterion: at most 3 mis-assigned machines

type
  TLayaClusterMapForm = class(TForm)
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

    FData: array[0..NM-1, 0..NP-1] of Double;   // raw process parameters
    FZ: array[0..NM-1, 0..NP-1] of Double;      // per column z score
    FTrue: array[0..NM-1] of Integer;           // true process family
    FCluH: array[0..NM-1] of Integer;           // hierarchical clustering result
    FClu: array[0..NM-1] of Integer;            // grouping of the current plan
    FOrder: array[0..NM-1] of Integer;          // display order
    FRowY: array[0..NM-1] of Integer;           // y of every row
    FMis: array[0..NM-1] of Boolean;            // machine the plan gets wrong
    FMisCnt: array[0..NPLAN-1] of Integer;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FYEnd: Integer;
    FStage: string;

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
  LayaClusterMapForm: TLayaClusterMapForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

// fixed seed LCG, Delphi's Random is not driven by the global RandSeed any more
function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

// centres of the three true families: melt C / pack MPa / cool s / rpm / back MPa
const
  TCEN: array[0..CLU_N-1, 0..NP-1] of Double =
    ((238, 64, 18.6,  94, 4.4),
     (253, 79, 14.3, 119, 6.9),
     (267, 92, 11.2, 141, 9.6));
  TSTD: array[0..NP-1] of Double = (3.2, 2.6, 0.62, 3.8, 0.32);

  PAR_NAME: array[0..NP-1] of string =
    ('熔温', '保压', '冷时', '转速', '背压');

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
  Result := MakeRGB(r, g, b);
end;

function CluColor(c: Integer): TColor;
begin
  case c of
    0: Result := MakeRGB(78, 126, 186);
    1: Result := MakeRGB(96, 162, 122);
  else
    Result := MakeRGB(214, 156, 74);
  end;
end;

function TrueColor(c: Integer): TColor;
begin
  case c of
    0: Result := MakeRGB(112, 152, 200);
    1: Result := MakeRGB(130, 186, 140);
  else
    Result := MakeRGB(224, 178, 104);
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

{ ------------------------------------------------------------------- model --- }

procedure TLayaClusterMapForm.BuildData;
var
  i, c, k, tmp: Integer;
  s: Cardinal;
  mu, sd: Double;
  TrueL: array[0..NM-1] of Integer;
begin
  s := 20261210;

  // true families: A 22 / B 15 / C 11, then shuffled onto machine numbers so the
  // family is deliberately unrelated to the numbering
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

  // average linkage, merge the closest pair until three clusters are left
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

  // number the three survivors by size, largest first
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
      // the majority true family inside this cluster becomes its label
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

{ -------------------------------------------------------------------- draw --- }

procedure TLayaClusterMapForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Pen.Color := MakeRGB(226, 230, 236);
  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(10, 4, '48 台注塑机 x 5 个工艺参数（按列 z 分数着色），行按层次聚类结果排序。');
  cv.TextOut(10, 18, '最左两列：上条 = 真实工艺族，下条 = 当前方案把它分到哪一族（纯红 = 分错）。');

  FStage := 'heat';
  DrawHeat(cv);
  FStage := 'cards';
  DrawCards(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaClusterMapForm.DrawHeat(const cv: TCanvas);
var
  r, i, c, y: Integer;
  c0, c1: Integer;
  s: string;
begin
  // column headers
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(96, 100, 108);
  for c := 0 to NP - 1 do
    cv.TextOut(HX0 + c * CW + 1, 44, PAR_NAME[c]);

  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(11, 45, '族');

  cv.Brush.Style := bsSolid;
  for r := 0 to NM - 1 do
    begin
      i := FOrder[r];
      y := FRowY[i];

      // far left, the true family
      cv.Brush.Color := TrueColor(FTrue[i]);
      cv.FillRect(Rect(10, y, 18, y + ROWH - 1));

      // second column, where the current plan puts it, solid red when wrong
      if FMis[i] then
        cv.Brush.Color := MakeRGB(198, 62, 56)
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

  // cluster brackets, grouped by the clustering result, stable across plans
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

  // heat map frame
  cv.Pen.Color := MakeRGB(210, 214, 222);
  cv.Brush.Style := bsClear;
  cv.Rectangle(HX0 - 1, HY0 - 1, HX0 + NP * CW, FYEnd);
end;

procedure TLayaClusterMapForm.DrawCards(const cv: TCanvas);
var
  m, cy: Integer;
  w, p: Integer;
  s: string;
begin
  cv.Brush.Style := bsSolid;
  for m := 0 to NPLAN - 1 do
    begin
      cy := 44 + m * 128;
      if m = FPlan then
        cv.Brush.Color := MakeRGB(247, 250, 254)
      else
        cv.Brush.Color := MakeRGB(250, 250, 251);
      cv.FillRect(Rect(310, cy, 630, cy + 118));

      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := MakeRGB(78, 126, 186);
          cv.Pen.Width := 2;
          cv.RoundRect(310, cy, 630, cy + 118, 8, 8);
          cv.Pen.Width := 1;
        end;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(46, 50, 58);
      cv.TextOut(322, cy + 8, PlanName(m));

      // mis-assigned machine count, large
      cv.Font.Size := 24;
      if FMisCnt[m] <= MIS_CAP then
        cv.Font.Color := MakeRGB(44, 132, 92)
      else
        cv.Font.Color := MakeRGB(190, 66, 58);
      s := IntToStr(FMisCnt[m]);
      cv.TextOut(322, cy + 26, s);
      w := cv.TextWidth(s);

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(120, 124, 132);
      cv.TextOut(326 + w, cy + 44, '台分错组 / 48 台');

      // share bar
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(232, 235, 240);
      cv.FillRect(Rect(322, cy + 62, 512, cy + 74));
      p := Round(FMisCnt[m] * 190 / NM);
      if p > 190 then p := 190;
      if FMisCnt[m] <= MIS_CAP then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(206, 140, 132);
      cv.FillRect(Rect(322, cy + 62, 322 + p, cy + 74));

      // criterion line, 3 of 48 is about 12 px
      cv.Pen.Color := MakeRGB(96, 100, 108);
      cv.MoveTo(322 + Round(MIS_CAP * 190 / NM), cy + 58);
      cv.LineTo(322 + Round(MIS_CAP * 190 / NM), cy + 78);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      if FMisCnt[m] <= MIS_CAP then
        begin
          cv.Font.Color := MakeRGB(44, 132, 92);
          cv.TextOut(322, cy + 84, '判定：通过（误配 ≤ 3 台）');
        end
      else
        begin
          cv.Font.Color := MakeRGB(190, 66, 58);
          cv.TextOut(322, cy + 84, '判定：不通过（误配 > 3 台）');
        end;

      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(140, 144, 152);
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
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 434, PW - 10, 435));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 442, '为什么按号分段不行：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, 458, '同一副模具、同一个料，1# 和 19# 要的是同一套参数，可它们在编号上隔了 18 台；');
  cv.TextOut(10, 472, '1# 和 2# 挨着，一个做薄壁快冷、一个做厚壁保压，参数差得比邻居还远。');
  cv.TextOut(10, 488, '按号下发参数，错的那几台要靠首件试模一点点往回试，调机工时、料头、尺寸漂移全在那几台上。');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(10, 510, '读法：格色 = 该参数在本列的 z 分数（蓝低红高）；左侧三色窄条 = 真实工艺族；红竖条 = 当前方案分错组。');
  cv.TextOut(10, 526, '三档都在同一行序下对比，所以切换方案时第二列的颜色块，就是"谁被分到哪一族"的直接证据。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaClusterMapForm.UpdateKpi;
begin
  lblV1.Caption := '3';
  lblV2.Caption := Format('%d 台', [FMisCnt[FPlan]]);
  lblV3.Caption := '≤ 3 台';
  if FMisCnt[FPlan] <= MIS_CAP then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else
    lblV4.Caption := ShortName(FPlan) + '（不通过）';

  lblRule.Caption :=
    '这张图怎么读：' + LineEnding +
    '· 每行一台机，五列是熔温 / 保压 / 冷时 / 转速 / 背压；' + LineEnding +
    '· 格色是该参数在本列的 z 分数，蓝低红高；' + LineEnding +
    '· 行按聚类结果排序，所以同色的行会连成一片；' + LineEnding +
    '· 最左三色窄条 = 真实工艺族（车间后来查清楚的）；' + LineEnding +
    '· 红竖条 = 当前方案把它分到错族里的台；' + LineEnding +
    '· 右侧三块卡片，同一行序下比误配台数。';
end;

procedure TLayaClusterMapForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaClusterMapForm.SaveScreenshot;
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

procedure TLayaClusterMapForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaClusterMapForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
  SaveStatsCsv;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaClusterMapForm.TimerTick(Sender: TObject);
var
  m, i, bad: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaClusterMapForm.FormCreate(Sender: TObject);
var
  m: Integer;
  r, i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'cluster';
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

    BuildData;
    DoCluster;

    // fixed row order by cluster, so the red band stays comparable across plans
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

procedure TLayaClusterMapForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaClusterMapForm.FormDestroy(Sender: TObject);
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

procedure TLayaClusterMapForm.LayoutAll;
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

procedure TLayaClusterMapForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
