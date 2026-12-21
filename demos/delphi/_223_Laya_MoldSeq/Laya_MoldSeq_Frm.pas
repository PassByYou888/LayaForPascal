unit Laya_MoldSeq_Frm;
// ============================================================================
//  _223_Laya_MoldSeq - 注塑换模排序 · 拖着排产、看着模温爬（VCL）
//
//  Why this demo exists: 八副模具要上同一台机，模温 60/80/100 ℃ 三档。排产员按
//  交期排，结果 60→100→60 来回折腾，光升降温就烧掉两个班；按温度排，急件又逾期。
//  这里把排产单做成可拖的列表，右侧是模温阶梯图：每换一副模，线段斜着爬（升温）
//  或斜着掉（等冷却），斜率就是等待时间。拖一下顺序，总等待和逾期小时当场重算，
//  邻域搜索给出相邻交换爬到的最优顺序做对照。
//
//  Files next to the exe:
//      _223_Laya_MoldSeq_service.json
//      _223_Laya_MoldSeq_run.log
//      _223_Laya_MoldSeq_stats.csv
//      _223_Laya_MoldSeq_screen.png
//
//  Command line: -selftest  邻域搜索、出图、截图、退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 540;
  MOLD_N = 8;
  LIST_X = 12; LIST_Y = 52; LIST_W = 360; ROW_H = 40;
  CH_X = 404; CH_Y = 56; CH_W = 224; CH_H = 250;      // 温度阶梯图
  TMIN = 40.0; TMAXC = 110.0;                          // 温度轴
  TSPAN = 720.0;                                       // 时间轴 0..600 min
  RUN_MIN = 45.0;                                      // 每副模生产时长
  BASE_CHG = 20.0;                                     // 换模基础时间
  PER_DEG = 1.2;                                       // 每度温差附加分钟
  LATE_W = 60.0;                                       // 逾期 1 小时 = 60 分钟代价
  T0 = 60.0;                                           // 开机模温

type
  TMold = record
    Code, Product: string;
    T: Integer;
    Due: Double;      // 交期（小时）
  end;

  TLayaMoldForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnSearchClick(Sender: TObject);
    procedure btnDueClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ListMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ListMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ListMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FM: array[0..MOLD_N - 1] of TMold;
    FOrder, FSaved: array[0..MOLD_N - 1] of Integer;
    FDragIdx: Integer;
    FChange, FLate, FScore, FFinish: Double;
    FBestScore: Double;
    FBestOrder: array[0..MOLD_N - 1] of Integer;
    FRowFinish: array[0..MOLD_N - 1] of Double;
    FIter: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnSearch, btnDue, btnReset, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure LoadMolds;
    procedure ResetOrder;
    procedure ComputeSeq;
    function  LocalKey: string;
    function  VerdictText: string;
    procedure NeighborSearch;
    procedure Render;
    procedure UpdateKpi;
    function  RowAt(const Y: Integer): Integer;
    function  XT(const t: Double): Integer;
    function  YT(const tc: Double): Integer;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaMoldForm: TLayaMoldForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;
  CL_T60 = $00B08A50;       // 60 ℃ 青
  CL_T80 = $0040A0D0;       // 80 ℃ 橙
  CL_T100 = $005050C0;      // 100 ℃ 红

procedure FramePx4(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function TCol(const t: Integer): TColor;
begin
  if t <= 60 then Result := CL_T60
  else if t <= 80 then Result := CL_T80
  else Result := CL_T100;
end;

{ ---------------------------------------------------------------- 数据 --- }

procedure TLayaMoldForm.LoadMolds;
begin
  FM[0].Code := 'M-101'; FM[0].Product := '面板'; FM[0].T := 80;  FM[0].Due := 7.5;
  FM[1].Code := 'M-102'; FM[1].Product := '底座'; FM[1].T := 60;  FM[1].Due := 6.5;
  FM[2].Code := 'M-103'; FM[2].Product := '外壳'; FM[2].T := 100; FM[2].Due := 8.5;
  FM[3].Code := 'M-104'; FM[3].Product := '卡扣'; FM[3].T := 60;  FM[3].Due := 9;
  FM[4].Code := 'M-105'; FM[4].Product := '镜片'; FM[4].T := 100; FM[4].Due := 6;
  FM[5].Code := 'M-106'; FM[5].Product := '支架'; FM[5].T := 80;  FM[5].Due := 7;
  FM[6].Code := 'M-107'; FM[6].Product := '密封圈'; FM[6].T := 60; FM[6].Due := 8;
  FM[7].Code := 'M-108'; FM[7].Product := '齿轮'; FM[7].T := 100; FM[7].Due := 9.5;
end;

procedure TLayaMoldForm.ResetOrder;
var
  i, j, k, tmp: Integer;
begin
  for i := 0 to MOLD_N - 1 do FOrder[i] := i;
  // 初始顺序 = 按交期排（排产员的默认做法），选择排序，交期早的在前
  for i := 0 to MOLD_N - 2 do
    for j := i + 1 to MOLD_N - 1 do
      if FM[FOrder[j]].Due < FM[FOrder[i]].Due - 1E-9 then
        begin
          tmp := FOrder[i]; FOrder[i] := FOrder[j]; FOrder[j] := tmp;
        end;
  for k := 0 to MOLD_N - 1 do
  begin
    FBestOrder[k] := FOrder[k];
    FSaved[k] := FOrder[k];
  end;
  FBestScore := 1E9;
  FIter := 0;
  FDragIdx := -1;
  ComputeSeq;
end;

procedure TLayaMoldForm.ComputeSeq;
var
  i, idx: Integer;
  t, temp, c: Double;
begin
  t := 0; temp := T0; FChange := 0; FLate := 0;
  for i := 0 to MOLD_N - 1 do
    begin
      idx := FOrder[i];
      c := BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
      FChange := FChange + c;
      t := t + c;                       // 等换模（升温或冷却）
      temp := FM[idx].T;
      t := t + RUN_MIN;                 // 生产
      FRowFinish[i] := t;
      if t / 60 > FM[idx].Due then FLate := FLate + (t / 60 - FM[idx].Due);
    end;
  FFinish := t;
  FScore := FChange + FLate * LATE_W;
end;

function TLayaMoldForm.LocalKey: string;
begin
  if FScore <= FBestScore + 0.5 then Result := 'keep' else Result := 'reseq';
end;

function TLayaMoldForm.VerdictText: string;
begin
  if FLate > 0.05 then
    Result := Format('逾期 %.1f h：换模省了时间，交期还是赶不上', [FLate])
  else if FScore > FBestScore + 0.5 then
    Result := Format('赶得上，但还能省 %.0f min：点【邻域搜索】看相邻交换的结果', [FScore - FBestScore])
  else
    Result := Format('可以开工：换模等 %.0f min，逾期 0，%.0f h 全部下机', [FChange, FFinish / 60]);
end;

procedure TLayaMoldForm.NeighborSearch;
var
  i, j, k, guard, bi, bj: Integer;
  improved: Boolean;
  bestC, c: Double;
  T: array[0..MOLD_N - 1] of Integer;
  v: Integer;

  procedure MoveTo(var A: array of Integer; const From, Dest: Integer);
  var
    kk: Integer;
  begin
    v := A[From];
    if Dest > From then
      for kk := From to Dest - 1 do A[kk] := A[kk + 1]
    else
      for kk := From downto Dest + 1 do A[kk] := A[kk - 1];
    A[Dest] := v;
  end;

  function SeqCost(const A: array of Integer): Double;
  var
    ii, idx: Integer;
    tt, temp, cc, late: Double;
  begin
    tt := 0; temp := T0; cc := 0; late := 0;
    for ii := 0 to MOLD_N - 1 do
      begin
        idx := A[ii];
        cc := cc + BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
        tt := tt + BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
        temp := FM[idx].T;
        tt := tt + RUN_MIN;
        if tt / 60 > FM[idx].Due then late := late + (tt / 60 - FM[idx].Due);
      end;
    Result := cc + late * LATE_W;
  end;

begin
  // 邻域 = 取出任意一副模插到任意位置（含相邻交换），一轮里找到最好的那一手就接受，
  // 一整轮没有改进就停。局部最优，不是全局最优。
  guard := 0; improved := True; FIter := 0;
  while improved and (guard < 50) do
    begin
      improved := False;
      Inc(guard);
      bestC := FScore;
      bi := -1; bj := -1;
      for i := 0 to MOLD_N - 1 do
        for j := 0 to MOLD_N - 1 do
          begin
            if i = j then Continue;
            for k := 0 to MOLD_N - 1 do T[k] := FOrder[k];
            MoveTo(T, i, j);
            c := SeqCost(T);
            if c < bestC - 0.01 then
              begin
                bestC := c; bi := i; bj := j;
              end;
          end;
      if bi >= 0 then
        begin
          MoveTo(FOrder, bi, bj);
          ComputeSeq;
          improved := True;
          Inc(FIter);
          LogLine(Format('search     : 拿起 %s 插到第 %d 位 → 代价 %.0f min',
            [FM[FOrder[bj]].Code, bj + 1, FScore]));
        end;
    end;
  ComputeSeq;
  FBestScore := FScore;
  for i := 0 to MOLD_N - 1 do FBestOrder[i] := FOrder[i];
  LogLine(Format('search     : 插入邻域 %d 次改进后落定，换模 %.0f min，逾期 %.1f h，代价 %.0f min',
    [FIter, FChange, FLate, FScore]));
end;

{ ------------------------------------------------------------------ 画 --- }

function TLayaMoldForm.XT(const t: Double): Integer;
begin
  Result := CH_X + Round(t / TSPAN * CH_W);
end;

function TLayaMoldForm.YT(const tc: Double): Integer;
begin
  Result := CH_Y + CH_H - Round((tc - TMIN) / (TMAXC - TMIN) * CH_H);
end;

procedure TLayaMoldForm.Render;
var
  i, y, x0, x1, idx: Integer;
  t, temp, c, t2: Double;
  col: TColor;
  r: TRect;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '排产单（按住行上下拖 = 换顺序）');
      Font.Style := [];
      Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 28, '序号 / 模号 / 产品 / 模温 / 交期 —— 温度越跳，等得越久');

      // 列表
      for i := 0 to MOLD_N - 1 do
        begin
          idx := FOrder[i];
          y := LIST_Y + i * ROW_H;
          r := Rect(LIST_X, y, LIST_X + LIST_W, y + ROW_H - 4);
          if i = FDragIdx then Brush.Color := $00E8F4E0 else Brush.Color := $00FAFBFC;
          FillRect(r);
          FramePx4(FChart.Canvas, r, CL_GRID, 1);
          // 序号
          Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_MUTE;
          TextOut(LIST_X + 8, y + 11, Format('%d', [i + 1]));
          // 温度色条
          Brush.Color := TCol(FM[idx].T);
          FillRect(Rect(LIST_X + 30, y + 6, LIST_X + 36, y + ROW_H - 10));
          // 模号 + 产品
          Brush.Color := clWhite; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
          TextOut(LIST_X + 46, y + 4, FM[idx].Code);
          Font.Style := []; Font.Size := 9; Font.Color := $00505058;
          TextOut(LIST_X + 116, y + 5, FM[idx].Product);
          // 模温
          Font.Size := 9; Font.Color := TCol(FM[idx].T);
          TextOut(LIST_X + 196, y + 5, Format('%d ℃', [FM[idx].T]));
          // 交期
          Font.Size := 9; Font.Color := $00606068;
          TextOut(LIST_X + 252, y + 5, Format('交期 %.1f h', [FM[idx].Due]));
          // 完成时刻（模拟）
          Font.Size := 8; Font.Color := CL_MUTE;
          TextOut(LIST_X + 252, y + 20, Format('下机 %.0f min', [FRowFinish[i]]));
          // 拖动手柄
          Pen.Color := $00C0C4CA;
          MoveTo(LIST_X + LIST_W - 16, y + 12); LineTo(LIST_X + LIST_W - 16, y + 24);
          Pen.Width := 2;
          MoveTo(LIST_X + LIST_W - 16, y + 12); LineTo(LIST_X + LIST_W - 16, y + 24);
          Pen.Width := 1;
        end;

      // 阶梯图
      r := Rect(CH_X, CH_Y, CH_X + CH_W, CH_Y + CH_H);
      FramePx4(FChart.Canvas, r, $0090949A, 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(CH_X - 2, CH_Y - 22, '模温阶梯（每段 = 等换模 + 生产）');
      // 温度网格
      Pen.Color := CL_GRID;
      for i := 0 to 3 do
        begin
          y := YT(TMIN + i * 20);
          MoveTo(CH_X + 1, y); LineTo(CH_X + CH_W - 1, y);
          Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
          TextOut(CH_X - 22, y - 6, Format('%d', [Round(TMIN + i * 20)]));
        end;
      // 交期竖线
      for i := 0 to MOLD_N - 1 do
        begin
          x0 := XT(FM[i].Due * 60);
          if (x0 > CH_X) and (x0 < CH_X + CH_W) then
            begin
              Pen.Style := psDot; Pen.Color := $00D8A0A0;
              MoveTo(x0, CH_Y + 1); LineTo(x0, CH_Y + CH_H - 1);
              Pen.Style := psSolid;
            end;
        end;

      // 温度走线
      t := 0; temp := T0;
      Pen.Width := 2;
      for i := 0 to MOLD_N - 1 do
        begin
          idx := FOrder[i];
          c := BASE_CHG + Abs(FM[idx].T - temp) * PER_DEG;
          // 换模段：温度从 temp 变到目标（升或降）
          if FM[idx].T > temp then Pen.Color := $004080D0 else Pen.Color := $00C08040;
          MoveTo(XT(t), YT(temp));
          LineTo(XT(t + c), YT(FM[idx].T));
          // 生产段：恒温
          Pen.Color := TCol(FM[idx].T);
          MoveTo(XT(t + c), YT(FM[idx].T));
          LineTo(XT(t + c + RUN_MIN), YT(FM[idx].T));
          // 模号
          Brush.Color := clWhite; Font.Size := 7; Font.Color := $00505058;
          TextOut(XT(t + c) + 2, YT(FM[idx].T) - 14, Copy(FM[idx].Code, 3, 3));
          t := t + c + RUN_MIN;
          temp := FM[idx].T;
        end;
      // 现在时刻
      Pen.Color := CL_INK; Pen.Width := 1;
      MoveTo(XT(t), CH_Y + 1); LineTo(XT(t), CH_Y + CH_H - 1);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(CH_X + 2, CH_Y + CH_H + 2, Format('0 → %.0f min', [t]));

      // 底部汇总
      FramePx4(FChart.Canvas, Rect(12, 388, PW - 12, 470), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
      TextOut(24, 400, Format('换模等待 %.0f min   +   逾期 %.1f h × 60   =   代价 %.0f min',
        [FChange, FLate, FScore]));
      Font.Style := []; Font.Size := 9; Font.Color := CL_MUTE;
      TextOut(24, 424, Format('八副模全部下机：%.0f min（%.1f h）。灰色竖点线 = 各模交期。', [FFinish, FFinish / 60]));
      if FScore > FBestScore + 0.5 then
        begin
          Font.Style := [fsBold]; Font.Color := $00208060;
          TextOut(24, 446, Format('最优顺序还能省 %.0f min（点邻域搜索）', [FScore - FBestScore]));
          Font.Style := [];
        end
      else
        begin
          Font.Style := [fsBold]; Font.Color := CL_GOOD;
          TextOut(24, 446, '这一版已经是插入邻域爬不动的位置');
          Font.Style := [];
        end;
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaMoldForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f min', [FChange]);
  lblV2.Caption := Format('%.1f h', [FLate]);
  lblV3.Caption := Format('%.0f min', [FScore]);
  lblV4.Caption := Format('%.0f min（差 %.0f）', [FBestScore, FScore - FBestScore]);
  lblV5.Caption := VerdictText;
  if FLate > 0.05 then lblV5.Font.Color := CL_BAD
  else if FScore > FBestScore + 0.5 then lblV5.Font.Color := $00208060
  else lblV5.Font.Color := CL_GOOD;
end;

{ ---------------------------------------------------------------- 交互 --- }

function TLayaMoldForm.RowAt(const Y: Integer): Integer;
begin
  Result := -1;
  if (Y < LIST_Y) or (Y > LIST_Y + MOLD_N * ROW_H) then Exit;
  Result := (Y - LIST_Y) div ROW_H;
  if Result > MOLD_N - 1 then Result := MOLD_N - 1;
end;

procedure TLayaMoldForm.ListMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if Button <> mbLeft then Exit;
  if (X < LIST_X) or (X > LIST_X + LIST_W) then Exit;
  i := RowAt(Y);
  if i < 0 then Exit;
  FDragIdx := i;
  for i := 0 to MOLD_N - 1 do FSaved[i] := FOrder[i];
  Render;
  LogLine(Format('pick       : 第 %d 行 %s（%d ℃）', [FDragIdx + 1, FM[FOrder[FDragIdx]].Code, FM[FOrder[FDragIdx]].T]));
end;

procedure TLayaMoldForm.ListMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  tgt, i, tmp: Integer;
begin
  if FDragIdx < 0 then Exit;
  tgt := RowAt(Y);
  if (tgt < 0) or (tgt = FDragIdx) then Exit;
  if tgt > FDragIdx then
    for i := FDragIdx to tgt - 1 do
      begin
        tmp := FOrder[i]; FOrder[i] := FOrder[i + 1]; FOrder[i + 1] := tmp;
      end
  else
    for i := FDragIdx downto tgt + 1 do
      begin
        tmp := FOrder[i]; FOrder[i] := FOrder[i - 1]; FOrder[i - 1] := tmp;
      end;
  FDragIdx := tgt;
  ComputeSeq;
  Render; UpdateKpi;
end;

procedure TLayaMoldForm.ListMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDragIdx < 0 then Exit;
  LogLine(Format('reorder    : %s 挪到第 %d 位 → 换模 %.0f min，逾期 %.1f h，代价 %.0f min',
    [FM[FOrder[FDragIdx]].Code, FDragIdx + 1, FChange, FLate, FScore]));
  if FScore > FBestScore + 0.5 then
    LogLine('reorder    : 这一版比最优差，点【邻域搜索】对照');
  FDragIdx := -1;
  ComputeSeq;
  Render; UpdateKpi;
end;

procedure TLayaMoldForm.btnSearchClick(Sender: TObject);
var
  i: Integer;
begin
  NeighborSearch;
  for i := 0 to MOLD_N - 1 do FSaved[i] := FOrder[i];
  Render; UpdateKpi;
  lblAdvice.Caption := '邻域搜索：从当前顺序出发，把任意一副模拿起来插到别处，代价不再下降就停（局部最优）。';
end;

procedure TLayaMoldForm.btnDueClick(Sender: TObject);
begin
  ResetOrder;
  FBestScore := 1E9;
  NeighborSearch;      // 记住最优，方便比较
  ResetOrder;          // 回到按交期排
  Render; UpdateKpi;
  LogLine(Format('due order  : 回到按交期排 → 换模 %.0f min，逾期 %.1f h，代价 %.0f min',
    [FChange, FLate, FScore]));
end;

procedure TLayaMoldForm.btnResetClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to MOLD_N - 1 do FOrder[i] := FSaved[i];
  FDragIdx := -1;
  ComputeSeq;
  Render; UpdateKpi;
  LogLine('reset      : 回到拖动之前的那一版');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaMoldForm.AttachService;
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

procedure TLayaMoldForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaMoldForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaMoldForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaMoldForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;
  state := Format(
    'Injection moulding changeover sequencing. %d moulds on one machine, mould temperatures 60, 80 and 100 C. ' +
    'Current sequence changeover wait %.0f minutes, late delivery %.1f hours, cost %.0f minutes. ' +
    'Best sequence found by adjacent swaps costs %.0f minutes. ' +
    'Question: keep this sequence or resequence?',
    [MOLD_N, FChange, FLate, FScore, FBestScore]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the mould sequence.');
  LayaChoiceOption(FQuestions.O['disposition'], 'keep', 'Run this sequence');
  LayaChoiceOption(FQuestions.O['disposition'], 'reseq', 'Resequence to save changeover');

  LogLine(Format('advice     : local=%s（换模 %.0f min，逾期 %.1f h）', [LocalKey, FChange, FLate]));
  lblAdvice.Caption := '（laya 正在看排产单…）';
  TLayaBusy.Show(Self, '正在判排产…', '模型看换模等待与交期');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaMoldForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaMoldForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('disposition');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以阶梯图上算出来的换模分钟和逾期小时为准。' + sLineBreak +
      '模型没看过每副模的温差，它只读文字。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaMoldForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('change_min|%.0f', [FChange]));
    sl.Add(Format('late_h|%.1f', [FLate]));
    sl.Add(Format('cost_min|%.0f', [FScore]));
    sl.Add(Format('best_min|%.0f', [FBestScore]));
    sl.Add(Format('finish_h|%.1f', [FFinish / 60]));
    sl.Add(Format('iters|%d', [FIter]));
    for i := 0 to MOLD_N - 1 do
      sl.Add(Format('seq|%d|%s|%d|%d', [i + 1, FM[FOrder[i]].Code, FM[FOrder[i]].T,
        Round(FM[FOrder[i]].Due * 10)]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaMoldForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaMoldForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        NeighborSearch;
        Render; UpdateKpi;
        LogLine(Format('selftest   : 最优顺序换模 %.0f min，逾期 %.1f h，代价 %.0f min',
          [FChange, FLate, FScore]));
        Update;
        Application.ProcessMessages;
        Sleep(120);
        Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        SaveStatsCsv;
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaMoldForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 92;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '注塑换模排序 · 拖着排产、看着模温爬';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1020; Height := 20; AutoSize := False;
      Caption := '用途：八副模上同一台机，模温 60/80/100 ℃。按交期排会 60→100→60 来回折腾，升降温烧掉两个班；按温度排急件又逾期。顺序本身就是成本。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1020; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在左表按住任意一行上下拖，顺序即时重排 → ② 看右侧阶梯图的斜段（升/降温等待）与灰点线（交期）→ ③ 点【邻域搜索】让插入邻域爬到局部最优 → ④ 点【按交期排】对照排产员的默认做法 → ⑤ 点 laya 判要不要重排';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1030; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1020; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 2; Width := 650; Height := 18; AutoSize := False;
      Caption := '排产单与模温阶梯';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
      OnMouseDown := ListMouseDown;
      OnMouseMove := ListMouseMove;
      OnMouseUp := ListMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '换模等待（升降温）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '逾期合计'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '总代价（换模 + 逾期×60）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 130; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 162; Caption := '相邻交换最优'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 180; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 216; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 234; Width := 282; Height := 52; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnSearch := TButton.Create(Self);
  with btnSearch do
    begin
      Parent := pnlRight; Left := 16; Top := 296; Width := 130; Height := 30;
      Caption := '邻域搜索'; OnClick := btnSearchClick; Font.Size := 9;
    end;
  btnDue := TButton.Create(Self);
  with btnDue do
    begin
      Parent := pnlRight; Left := 154; Top := 296; Width := 130; Height := 30;
      Caption := '按交期排'; OnClick := btnDueClick; Font.Size := 9;
    end;
  btnReset := TButton.Create(Self);
  with btnReset do
    begin
      Parent := pnlRight; Left := 16; Top := 332; Width := 130; Height := 30;
      Caption := '回到拖动前'; OnClick := btnResetClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 154; Top := 332; Width := 130; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 368; Width := 268; Height := 30;
      Caption := '让 laya 判要不要重排'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 406; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，排得对不对看阶梯图）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 498; Width := 282; Height := 104; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：换模时间 = 20 min + 温差×1.2 min/℃，每副模生产 45 min。' +
        '代价 = 换模等待(min) + 逾期小时×60。开机模温 60 ℃。' +
        '邻域搜索 = 拿起任意一副模插到任意位置，代价不再下降就停（局部最优）。' +
        '同一副模不重复上机；实际还要考虑嵌件、色母、模具车吊装，这里只留最要紧的温差与交期。';
    end;
end;

procedure TLayaMoldForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaMoldForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaMoldForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '注塑换模排序 · 拖列表重排（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildUi;
  LoadMolds;
  ResetOrder;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine('shop       : 8 副模 / 一台机 / 模温 60-80-100 ℃，换模 20 min + 温差×1.2 min');
  LogLine(Format('due order  : 按交期排 → 换模 %.0f min，逾期 %.1f h，代价 %.0f min',
    [FChange, FLate, FScore]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaMoldForm.FormClose(Sender: TObject; var Action: TCloseAction);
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
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaMoldForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
