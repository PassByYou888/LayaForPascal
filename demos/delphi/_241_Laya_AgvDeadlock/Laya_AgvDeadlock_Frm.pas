unit Laya_AgvDeadlock_Frm;
// ============================================================================
//  _241_Laya_AgvDeadlock - 立体库 AGV 堵死：三种避让规则谁更能出货
//
//  行业痛点：格口仓里十几台 AGV 共用巷道，两台顶头、三台绕圈，五分钟就锁死一片。
//  现场的做法通常是"谁资历老谁先走"或者"先预约下一格"，但两条规则都会在密集
//  货位下带来新的堵点。到底哪条规则出货多、堵得少，光看现场是数不清的 ——
//  这台把同一张地图、同一批任务在三种规则下各跑 600 步，摆在一起比。
//
//  规则：
//    0 自由抢行 —— 谁先算到谁先动，顶头就互相等（最接近"没规则"的现场）
//    1 优先级避让 —— 等出环时，环里编号最大的那台退一格让路
//    2 预约下一格 —— 动之前先占住下一格，减少顶头，但会留下"预约锁"
//
//  画面：货位地图 + AGV + 目标工位 + 当前死锁环（红框）；右下三种规则的出货
//  与堵死次数对比；点任意格子可以加/拆一排货架，立刻重算。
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
  GW = 12; GH = 8;
  NAGV = 4;
  NSTEP = 600;
  NPOL = 3;
  CELL = 34;
  MX0 = 62; MY0 = 92;
  NSTA = 4;

type
  TCellRec = record
    X, Y: Integer;
  end;

  TLayaAgvForm = class(TForm)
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

    FRack: array[0..GW - 1, 0..GH - 1] of Boolean;
    FSta: array[0..NSTA - 1] of TCellRec;
    // 当前策略的终局 + 最严重死锁现场
    FPosX, FPosY, FDesX, FDesY: array[0..NAGV - 1] of Integer;
    FLockCell: array[0..GW - 1, 0..GH - 1] of Boolean;
    FDone: array[0..NPOL - 1] of Integer;
    FDead: array[0..NPOL - 1] of Integer;
    FWait: array[0..NPOL - 1] of Integer;
    FStuck: array[0..NPOL - 1] of Integer;
    FPolicy, FLockN, FDoneNow, FDeadNow, FWaitNow, FStuckNow: Integer;
    FLayaPick: string;
    FTopProb: Double;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnP0, btnP1, btnP2: TButton;
    btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure BuildMap;
    procedure RunSim(const Policy: Integer);
    procedure RunAll;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    function  FreeCell(const X, Y: Integer): Boolean;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnP0Click(Sender: TObject);
    procedure btnP1Click(Sender: TObject);
    procedure btnP2Click(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaAgvForm: TLayaAgvForm;

implementation

{$R *.dfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function Lcg01c(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFFFF) / 16777216.0;
end;

function TLayaAgvForm.FreeCell(const X, Y: Integer): Boolean;
begin
  Result := (X >= 0) and (X < GW) and (Y >= 0) and (Y < GH) and (not FRack[X, Y]);
end;

procedure TLayaAgvForm.BuildMap;
var
  i, j: Integer;
begin
  for i := 0 to GW - 1 do
    for j := 0 to GH - 1 do
      FRack[i, j] := False;
  // 三个 2x4 货区（i=2..3 / 6..7 / 10..11，j=2..5），四周留 2 格宽的双向巷道
  for j := 2 to 5 do
    for i := 2 to 9 do
      if ((i >= 2) and (i <= 3)) or ((i >= 6) and (i <= 7)) or ((i >= 10) and (i <= 11)) then
        FRack[i, j] := True;
  // 四个工位放在四条边的中点（十字交叉流），不是死角
  FSta[1].X := 11; FSta[1].Y := 3;
  FSta[2].X := 5;  FSta[2].Y := 7;
  FSta[3].X := 0;  FSta[3].Y := 3;
end;

{ 一次完整仿真：给定策略跑 600 步，返回出货 / 死锁次数 / 累计等待 / 最长堵死 }
procedure TLayaAgvForm.RunSim(const Policy: Integer);
// 离散时间仿真：一步内每台 AGV 最多走一格，按 (step+k) mod N 轮转决定先后，
// 走完立即更新占位表，所以后走的那台可以跟进前一台刚腾出来的格子（跟车效应）。
const
  LOADSTEP = 4;      // 装货驻留 4 步
  UNLOADSTEP = 4;    // 卸货驻留 4 步
  RESVTTL = 3;       // 预约格锁 3 步：够走完一格，又不会把整条巷子锁死
var
  px, py, tx, ty: array[0..NAGV - 1] of Integer;
  fst, dwell, done_, wait_: array[0..NAGV - 1] of Integer;
  dist: array[0..NAGV - 1, 0..GW - 1, 0..GH - 1] of Integer;
  occ: array[0..GW - 1, 0..GH - 1] of Integer;
  resv: array[0..GW - 1, 0..GH - 1] of Integer;
  resvT: array[0..GW - 1, 0..GH - 1] of Integer;
  jam: array[0..GW - 1, 0..GH - 1] of Integer;   // 堵点记忆：在这格等过几次
  blkX, blkY: Integer; blkOn: Boolean;
  ndx, ndy: array[0..NAGV - 1] of Integer;
  qx, qy: array[0..GW * GH - 1] of Integer;
  waitOn, stuckAt, cycSt, cycLen: array[0..NAGV - 1] of Integer;
  col: array[0..NAGV - 1] of Boolean;
  i, j, k, step, bestX, bestD, nx, ny, dd, cnt, ord: Integer;
  dead_, maxStuck, waitSum, doneSum, moves_: Integer;
  s: string;
  rnd: Cardinal;

  procedure Bfs(const ax, ay, ai: Integer);
  // blkOn 时把 (blkX,blkY) 当作墙，用于"绕开堵点重算路线"
  var
    x, y, h2, t2, bx, by: Integer;
  begin
    for x := 0 to GW - 1 do
      for y := 0 to GH - 1 do dist[ai, x, y] := 9999;
    h2 := 0; t2 := 0;
    qx[0] := ax; qy[0] := ay; dist[ai, ax, ay] := 0;
    while h2 <= t2 do
      begin
        bx := qx[h2]; by := qy[h2]; Inc(h2);
        if FreeCell(bx + 1, by) and not (blkOn and (bx + 1 = blkX) and (by = blkY)) and (dist[ai, bx + 1, by] > dist[ai, bx, by] + 1) then
          begin dist[ai, bx + 1, by] := dist[ai, bx, by] + 1; Inc(t2); qx[t2] := bx + 1; qy[t2] := by; end;
        if FreeCell(bx - 1, by) and not (blkOn and (bx - 1 = blkX) and (by = blkY)) and (dist[ai, bx - 1, by] > dist[ai, bx, by] + 1) then
          begin dist[ai, bx - 1, by] := dist[ai, bx, by] + 1; Inc(t2); qx[t2] := bx - 1; qy[t2] := by; end;
        if FreeCell(bx, by + 1) and not (blkOn and (bx = blkX) and (by + 1 = blkY)) and (dist[ai, bx, by + 1] > dist[ai, bx, by] + 1) then
          begin dist[ai, bx, by + 1] := dist[ai, bx, by] + 1; Inc(t2); qx[t2] := bx; qy[t2] := by + 1; end;
        if FreeCell(bx, by - 1) and not (blkOn and (bx = blkX) and (by - 1 = blkY)) and (dist[ai, bx, by - 1] > dist[ai, bx, by] + 1) then
          begin dist[ai, bx, by - 1] := dist[ai, bx, by] + 1; Inc(t2); qx[t2] := bx; qy[t2] := by - 1; end;
      end;
  end;

  // 派工：不跟别人抢同一个口 —— 先看每个工位已经有几台车在奔，挑最闲的那个
  // （随机只用来打破平手，所以三种规则看到的任务序列完全一样）
  function NewTarget(const ai: Integer): Boolean;
  var
    t, k2, base, best, load_, bestT, tk: Integer;
  begin
    base := Trunc(Lcg01c(rnd) * NSTA);
    if base > NSTA - 1 then base := NSTA - 1;
    bestT := -1; best := MaxInt;
    for tk := 0 to NSTA - 1 do
      begin
        t := (base + tk) mod NSTA;
        if (FSta[t].X = px[ai]) and (FSta[t].Y = py[ai]) then Continue;   // 别派自己脚下这个口
        load_ := 0;
        for k2 := 0 to NAGV - 1 do
          if (k2 <> ai) and (tx[k2] = FSta[t].X) and (ty[k2] = FSta[t].Y) then Inc(load_);
        if load_ < best then
          begin best := load_; bestT := t; end;
      end;
    Result := bestT >= 0;
    if not Result then Exit;
    tx[ai] := FSta[bestT].X;
    ty[ai] := FSta[bestT].Y;
    Bfs(tx[ai], ty[ai], ai);
  end;
  function FindCycle(var cycMask: array of Boolean): Integer;
  var
    a, b, steps: Integer;
  begin
    Result := 0;
    for a := 0 to NAGV - 1 do cycMask[a] := False;
    for a := 0 to NAGV - 1 do
      begin
        b := a; steps := 0;
        while (waitOn[b] >= 0) and (steps <= NAGV) do
          begin
            b := waitOn[b];
            Inc(steps);
            if b = a then
              begin
                b := a;
                repeat
                  cycMask[b] := True;
                  b := waitOn[b];
                until (b = a) or (b < 0);
                Exit(NAGV);
              end;
          end;
      end;
  end;

  // 把某台车怼到随机一个空邻格（模拟现场人工挪开 / 优先级退让）
  function SideStep(const ai: Integer): Boolean;
  var
    cand: array[0..3] of Integer;
    m, kk: Integer;
  begin
    Result := False; m := 0;
    for kk := 0 to 3 do
      begin
        case kk of
          0: begin nx := px[ai] + 1; ny := py[ai]; end;
          1: begin nx := px[ai] - 1; ny := py[ai]; end;
          2: begin nx := px[ai]; ny := py[ai] + 1; end;
        else
          begin nx := px[ai]; ny := py[ai] - 1; end;
        end;
        if FreeCell(nx, ny) and (occ[nx, ny] < 0) then
          begin cand[m] := kk; Inc(m); end;
      end;
    if m = 0 then Exit;
    kk := cand[Trunc(Lcg01c(rnd) * m) mod m];
    case kk of
      0: begin nx := px[ai] + 1; ny := py[ai]; end;
      1: begin nx := px[ai] - 1; ny := py[ai]; end;
      2: begin nx := px[ai]; ny := py[ai] + 1; end;
    else
      begin nx := px[ai]; ny := py[ai] - 1; end;
    end;
    occ[px[ai], py[ai]] := -1;
    px[ai] := nx; py[ai] := ny;
    occ[nx, ny] := ai;
    resv[nx, ny] := ai; resvT[nx, ny] := RESVTTL;
    Inc(wait_[ai], 3);
    Bfs(tx[ai], ty[ai], ai);
    Result := True;
  end;

begin
  rnd := Cardinal(20261209);   // 三种规则用同一副牌：任务序列完全一致，差别只能来自规则
  for i := 0 to NAGV - 1 do begin tx[i] := -1; ty[i] := -1; end;   // 先清任务，派工才不看垃圾值
  for i := 0 to NAGV - 1 do
    begin
      case i of
        0: begin px[i] := 1; py[i] := 1; end;
        1: begin px[i] := 4; py[i] := 6; end;
        2: begin px[i] := 6; py[i] := 1; end;
        3: begin px[i] := 9; py[i] := 6; end;
        4: begin px[i] := 5; py[i] := 3; end;
      else
        begin px[i] := 3; py[i] := 7; end;
      end;
      fst[i] := 0; dwell[i] := 0; done_[i] := 0; wait_[i] := 0;
      stuckAt[i] := -1; cycSt[i] := 0; cycLen[i] := 0;
      repeat until NewTarget(i);
    end;

  dead_ := 0; maxStuck := 0; waitSum := 0; doneSum := 0; moves_ := 0; blkOn := False;
  FLockN := 0;
  for i := 0 to GW - 1 do
    for j := 0 to GH - 1 do
      begin
        FLockCell[i, j] := False; resv[i, j] := -1; resvT[i, j] := 0; jam[i, j] := 0;
      end;

  for step := 1 to NSTEP do
    begin
      // 堵点记忆每 4 步退一格
      if (step mod 4) = 0 then
        for i := 0 to GW - 1 do
          for j := 0 to GH - 1 do
            if jam[i, j] > 0 then Dec(jam[i, j]);
      // 预约到期
      for i := 0 to GW - 1 do
        for j := 0 to GH - 1 do
          if resvT[i, j] > 0 then Dec(resvT[i, j]);

      // 占位表
      for i := 0 to GW - 1 do
        for j := 0 to GH - 1 do occ[i, j] := -1;
      for i := 0 to NAGV - 1 do occ[px[i], py[i]] := i;

      // 到站 -> 装/卸 驻留
      for i := 0 to NAGV - 1 do
        if (px[i] = tx[i]) and (py[i] = ty[i]) then
          begin
            if fst[i] = 0 then begin fst[i] := 1; dwell[i] := LOADSTEP; end
            else if fst[i] = 2 then begin fst[i] := 3; dwell[i] := UNLOADSTEP; end;
          end
        else if (fst[i] = 1) or (fst[i] = 3) then
          begin
            // 被人顶着没到站，驻留取消，回到行驶态
            if fst[i] = 1 then fst[i] := 0 else fst[i] := 2;
          end;

      // 驻留计时
      for i := 0 to NAGV - 1 do
        if fst[i] = 1 then
          begin
            Dec(dwell[i]);
            if dwell[i] <= 0 then
              begin fst[i] := 2; repeat until NewTarget(i); end;
          end
        else if fst[i] = 3 then
          begin
            Dec(dwell[i]);
            if dwell[i] <= 0 then
              begin Inc(done_[i]); fst[i] := 0; repeat until NewTarget(i); end;
          end;

      // 各自选下一格（顺着距离场；预约制下避开别人的预约格）
      for i := 0 to NAGV - 1 do
        begin
          ndx[i] := px[i]; ndy[i] := py[i];
          if (fst[i] = 0) or (fst[i] = 2) then
            begin
              bestD := dist[i, px[i], py[i]];
              for k := 0 to 3 do
                begin
                  case k of
                    0: begin nx := px[i] + 1; ny := py[i]; end;
                    1: begin nx := px[i] - 1; ny := py[i]; end;
                    2: begin nx := px[i]; ny := py[i] + 1; end;
                  else
                    begin nx := px[i]; ny := py[i] - 1; end;
                  end;
                  if not FreeCell(nx, ny) then Continue;
                  // 预约制：距离一样时，走没被别人预约的那条（同宽巷道里这一步就能避开顶头）
                  dd := dist[i, nx, ny];
                  if (Policy = 2) and (resvT[nx, ny] > 0) and (resv[nx, ny] <> i) then dd := dd + 2;   // 别人刚预约的格算贵两格
                  if dd < bestD then
                    begin bestD := dd; ndx[i] := nx; ndy[i] := ny; end;
                end;
            end;
        end;


      // 按轮转顺序执行，走完立即更新占位（后车可以跟进前车腾出的格）
      for k := 0 to NAGV - 1 do
        begin
          ord := (step + k) mod NAGV;
          i := ord;
          if (ndx[i] = px[i]) and (ndy[i] = py[i]) then Continue;
          nx := ndx[i]; ny := ndy[i];
          if occ[nx, ny] >= 0 then Continue;
          if (Policy = 2) and (resvT[nx, ny] > 0) and (resv[nx, ny] <> i) then Continue;
          occ[px[i], py[i]] := -1;
          px[i] := nx; py[i] := ny;
          occ[nx, ny] := i;
          resv[nx, ny] := i; resvT[nx, ny] := RESVTTL;
          Inc(moves_);
          stuckAt[i] := -1;
        end;

      // 谁在等谁（等的人 -> 占着他想去那格的车）
      for i := 0 to NAGV - 1 do waitOn[i] := -1;
      for i := 0 to NAGV - 1 do
        begin
          if (ndx[i] = px[i]) and (ndy[i] = py[i]) then Continue;
          if occ[ndx[i], ndy[i]] >= 0 then waitOn[i] := occ[ndx[i], ndy[i]];
        end;

      cnt := FindCycle(col);

      // 记最严重现场（环上 >=2 台）
      if cnt > 0 then
        begin
          bestX := -1;
          for i := 0 to NAGV - 1 do
            if col[i] then bestX := i;
          if (step > 20) and (bestX >= 0) then
            begin
              FLockN := 0;
              for i := 0 to GW - 1 do
                for j := 0 to GH - 1 do FLockCell[i, j] := False;
              for i := 0 to NAGV - 1 do
                if col[i] then
                  begin
                    FLockCell[px[i], py[i]] := True;
                    Inc(FLockN);
                  end;
              if FLockN >= 2 then
                for i := 0 to NAGV - 1 do
                  begin
                    FPosX[i] := px[i]; FPosY[i] := py[i];
                    FDesX[i] := ndx[i]; FDesY[i] := ndy[i];
                  end;
            end;

          // 死锁计数：一台车从"没卡"到"卡在环里"算一次，卡着不重复计
          for i := 0 to NAGV - 1 do
            if col[i] then
              begin
                if cycSt[i] = 0 then
                  begin Inc(dead_); cycSt[i] := 1; cycLen[i] := 1; end
                else Inc(cycLen[i]);
              end
            else
              begin cycSt[i] := 0; cycLen[i] := 0; end;

          // 有规则的做法：环里编号最大的那台绕道 —— 把顶住它的那格当成墙重算路线；
          // 卡满 8 步还解不开，才退一格（相当于现场叫人来挪车）
          if Policy > 0 then
            begin
              bestX := -1;
              for i := 0 to NAGV - 1 do
                if col[i] then bestX := i;
              if bestX >= 0 then
                begin
                  nx := ndx[bestX]; ny := ndy[bestX];
                  if (nx >= 0) and (ny >= 0) and (occ[nx, ny] >= 0) and ((cycLen[bestX] mod 3) = 0) then
                    begin
                      blkX := nx; blkY := ny; blkOn := True;
                      Bfs(tx[bestX], ty[bestX], bestX);
                      blkOn := False;
                      Inc(wait_[bestX], 2);        // 绕道多走的两格，算进等待成本
                    end;
                  if cycLen[bestX] >= 8 then
                    begin
                      if SideStep(bestX) then
                        begin
                          waitOn[bestX] := -1;
                          cycSt[bestX] := 0; cycLen[bestX] := 0;
                        end;
                    end;
                end;
            end;
        end
      else
        for i := 0 to NAGV - 1 do
          begin cycSt[i] := 0; cycLen[i] := 0; end;

      // 等待统计 + 自由抢行下的"堵 25 步人工搬开"
      for i := 0 to NAGV - 1 do
        begin
          if (waitOn[i] < 0) and not col[i] then
            begin
              if (ndx[i] = px[i]) and (ndy[i] = py[i]) then stuckAt[i] := -1;
              Continue;
            end;
          Inc(wait_[i]);
          if jam[px[i], py[i]] < 20 then Inc(jam[px[i], py[i]]);
          if stuckAt[i] < 0 then stuckAt[i] := step;
          if step - stuckAt[i] > maxStuck then maxStuck := step - stuckAt[i];
          if (Policy = 0) and (step - stuckAt[i] > 25) then
            begin
              // 现场叫人来把这台车挪开：代价记 8 步
              if SideStep(i) then
                begin
                  Inc(wait_[i], 8);
                  stuckAt[i] := -1;
                  waitOn[i] := -1;
                  cycSt[i] := 0; cycLen[i] := 0;
                end;
            end;
        end;
    end;

  for i := 0 to NAGV - 1 do
    begin
      doneSum := doneSum + done_[i];
      waitSum := waitSum + wait_[i];
      FPosX[i] := px[i]; FPosY[i] := py[i];
      FDesX[i] := ndx[i]; FDesY[i] := ndy[i];
    end;
  FDone[Policy] := doneSum;
  FDead[Policy] := dead_;
  FWait[Policy] := waitSum;
  FStuck[Policy] := maxStuck;
  if Policy = FPolicy then
    begin
      FDoneNow := doneSum;
      FDeadNow := dead_;
      FWaitNow := waitSum;
      FStuckNow := maxStuck;
    end;
end;
procedure TLayaAgvForm.RunAll;
var
  p: Integer;
begin
  for p := 0 to NPOL - 1 do
    RunSim(p);
  RunSim(FPolicy);
end;

function TLayaAgvForm.LocalKey: string;
var
  best: Integer;
  p: Integer;
begin
  best := 0;
  for p := 1 to NPOL - 1 do
    if FDone[p] > FDone[best] then best := p;
  if best = 1 then Result := 'priority'
  else if best = 2 then Result := 'reserve'
  else Result := 'layout';
end;

function TLayaAgvForm.VerdictText: string;
var
  best: Integer;
  p: Integer;
begin
  best := 0;
  for p := 1 to NPOL - 1 do
    if FDone[p] > FDone[best] then best := p;
  case best of
    1: Result := Format('优先级避让出货 %.0f 件、堵 %d 次；比自由抢行多 %.0f 件，用这条规则',
         [FDone[1], FDead[1], FDone[1] - FDone[0]]);
    2: Result := Format('预约下一格出货 %.0f 件、堵 %d 次；顶头少了，出货最多', [FDone[2], FDead[2]]);
  else
    Result := Format('三条规则都堵（自由 %.0f / 优先 %.0f / 预约 %.0f 件）：还在货位布局，先拆掉挡道那排货架',
      [FDone[0], FDone[1], FDone[2]]);
  end;
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaAgvForm.Render;
var
  cv: TCanvas;
  i, j, x, y, r, bx, by, bw, p: Integer;
  txt: string;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, 'AGV 堵死 —— 三条规则各跑 600 步');
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 30, Format('地图 %d×%d，%d 台 AGV，%d 个工位；红框 = 堵死环（%d 台）；点格子可加/拆货架',
    [GW, GH, NAGV, NSTA, FLockN]));

  // ---------------- 地图 ----------------
  for i := 0 to GW - 1 do
    for j := 0 to GH - 1 do
      begin
        x := MX0 + i * CELL;
        y := MY0 + j * CELL;
        if FRack[i, j] then
          begin
            cv.Brush.Style := bsSolid; cv.Brush.Color := $00585858;
            cv.FillRect(Rect(x + 1, y + 1, x + CELL - 1, y + CELL - 1));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := $00404040;
            cv.MoveTo(x + 4, y + CELL - 5); cv.LineTo(x + CELL - 4, y + 4);
          end
        else
          begin
            cv.Brush.Style := bsSolid; cv.Brush.Color := $00F6F7F9;
            cv.FillRect(Rect(x + 1, y + 1, x + CELL - 1, y + CELL - 1));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := $00E0E2E6;
            cv.Rectangle(x + 1, y + 1, x + CELL - 1, y + CELL - 1);
          end;
        cv.Pen.Color := $00D8D8D8;
      end;

  // 工位
  for i := 0 to NSTA - 1 do
    begin
      x := MX0 + FSta[i].X * CELL;
      y := MY0 + FSta[i].Y * CELL;
      cv.Brush.Style := bsSolid; cv.Brush.Color := $00F0D8A0;
      cv.FillRect(Rect(x + 4, y + 4, x + CELL - 4, y + CELL - 4));
      cv.Brush.Style := bsClear;
      cv.Font.Color := $00806020;
      cv.TextOut(x + 11, y + 8, '工');
    end;

  // 堵死格子红框
  for i := 0 to GW - 1 do
    for j := 0 to GH - 1 do
      if FLockCell[i, j] then
        begin
          x := MX0 + i * CELL;
          y := MY0 + j * CELL;
          FramePx(cv, Rect(x + 2, y + 2, x + CELL - 2, y + CELL - 2), $003030C0, 3);
        end;

  // 想去的方向（虚线箭头）
  cv.Pen.Color := $00B0B0B0;
  for i := 0 to NAGV - 1 do
    begin
      if (FDesX[i] = FPosX[i]) and (FDesY[i] = FPosY[i]) then Continue;
      cv.MoveTo(MX0 + FPosX[i] * CELL + CELL div 2, MY0 + FPosY[i] * CELL + CELL div 2);
      cv.LineTo(MX0 + FDesX[i] * CELL + CELL div 2, MY0 + FDesY[i] * CELL + CELL div 2);
    end;

  // AGV
  for i := 0 to NAGV - 1 do
    begin
      x := MX0 + FPosX[i] * CELL + CELL div 2;
      y := MY0 + FPosY[i] * CELL + CELL div 2;
      cv.Brush.Style := bsSolid;
      case i mod 5 of
        0: cv.Brush.Color := $0030A060;
        1: cv.Brush.Color := $00C08020;
        2: cv.Brush.Color := $003060C0;
        3: cv.Brush.Color := $008040A0;
      else
        cv.Brush.Color := $00505050;
      end;
      cv.Pen.Color := clWhite;
      cv.Ellipse(x - 11, y - 11, x + 11, y + 11);
      cv.Brush.Style := bsClear;
      cv.Font.Color := clWhite;
      cv.TextOut(x - 3, y - 7, IntToStr(i + 1));
    end;
  cv.Font.Color := $002B2B2B;

  // ---------------- 右下：三条规则对比 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold];
  cv.TextOut(16, 386, '三条规则各跑 600 步：出货件数（上）与堵死次数（下）');
  cv.Font.Size := 9; cv.Font.Style := [];

  bx := 120;
  for p := 0 to NPOL - 1 do
    begin
      by := 414 + p * 44;
      case p of
        0: txt := '自由抢行';
        1: txt := '优先级避让';
      else
        txt := '预约下一格';
      end;
      cv.Font.Color := IfThen(p = FPolicy, TColor($002020C0), TColor($00606060));
      cv.TextOut(20, by + 2, txt);
      // 出货条
      bw := Round(FDone[p] / 90 * 300);
      if bw > 300 then bw := 300;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := $00D8E4F0;
      cv.FillRect(Rect(bx, by, bx + 300, by + 14));
      cv.Brush.Color := IfThen(p = FPolicy, TColor($003060C0), TColor($0090A8C0));
      cv.FillRect(Rect(bx, by, bx + bw, by + 14));
      cv.Brush.Style := bsClear;
      cv.Font.Color := $002B2B2B;
      cv.TextOut(bx + 306, by, Format('%d 件', [FDone[p]]));
      // 堵死次数
      cv.Font.Color := $00806060;
      cv.TextOut(bx + 380, by, Format('堵 %d 次 · 等 %d 步', [FDead[p], FWait[p]]));
    end;

  cv.Font.Color := $00808080;
  cv.TextOut(20, 546, '注：自由抢行堵太久会让一步（等效现场人工搬开），所以它并不是完全卡死。');

  if imgBoard <> nil then imgBoard.Picture.Assign(FChart);
end;

procedure TLayaAgvForm.UpdateKpi;
begin
  lblV1.Caption := IntToStr(FDoneNow);
  lblV2.Caption := IntToStr(FDeadNow);
  lblV2.Font.Color := IfThen(FDeadNow > 6, TColor($003030C0), TColor($00207A40));
  lblV3.Caption := IntToStr(FWaitNow);
  lblV4.Caption := IntToStr(FStuckNow);
end;

procedure TLayaAgvForm.SaveStatsCsv;
var
  sl: TStringList;
  p: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('policy|%d', [FPolicy]));
    sl.Add(Format('done_now|%d', [FDoneNow]));
    sl.Add(Format('dead_now|%d', [FDeadNow]));
    sl.Add(Format('wait_now|%d', [FWaitNow]));
    sl.Add(Format('stuck_now|%d', [FStuckNow]));
    for p := 0 to NPOL - 1 do
      sl.Add(Format('p%d_done|%d', [p, FDone[p]]));
    for p := 0 to NPOL - 1 do
      sl.Add(Format('p%d_dead|%d', [p, FDead[p]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaAgvForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaAgvForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, j, k: Integer;
begin
  if Button <> mbLeft then Exit;
  i := (X - MX0) div CELL;
  j := (Y - MY0) div CELL;
  if (i < 0) or (i >= GW) or (j < 0) or (j >= GH) then Exit;
  for k := 0 to NSTA - 1 do
    if (FSta[k].X = i) and (FSta[k].Y = j) then
      begin
        LogLine('layout    : 工位格不能改成货架（那会让这台车永远到不了站）');
        Exit;
      end;
  FRack[i, j] := not FRack[i, j];
  RunAll;
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（布局改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('layout    : (%d,%d) 改为 %s → 自由 %d / 优先 %d / 预约 %d 件',
    [i, j, IfThen(FRack[i, j], '货架', '通道'), FDone[0], FDone[1], FDone[2]]));
  SaveStatsCsv;
end;

procedure TLayaAgvForm.btnP0Click(Sender: TObject);
begin
  FPolicy := 0;
  RunSim(0);
  Render; UpdateKpi;
  lblAdvice.Caption := '（策略改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('policy    : 自由抢行 → %d 件，堵 %d 次，等 %d 步', [FDoneNow, FDeadNow, FWaitNow]));
  SaveStatsCsv;
end;

procedure TLayaAgvForm.btnP1Click(Sender: TObject);
begin
  FPolicy := 1;
  RunSim(1);
  Render; UpdateKpi;
  lblAdvice.Caption := '（策略改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('policy    : 优先级避让 → %d 件，堵 %d 次，等 %d 步', [FDoneNow, FDeadNow, FWaitNow]));
  SaveStatsCsv;
end;

procedure TLayaAgvForm.btnP2Click(Sender: TObject);
begin
  FPolicy := 2;
  RunSim(2);
  Render; UpdateKpi;
  lblAdvice.Caption := '（策略改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('policy    : 预约下一格 → %d 件，堵 %d 次，等 %d 步', [FDoneNow, FDeadNow, FWaitNow]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaAgvForm.AttachService;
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

procedure TLayaAgvForm.AttachWork;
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

procedure TLayaAgvForm.AttachDone;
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

procedure TLayaAgvForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaAgvForm.btnAdviceClick(Sender: TObject);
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
    'A grid warehouse has %d by %d cells with two rack rows, %d AGVs and %d work stations. ' +
    'Each AGV walks to a station, unloads, and takes a new station. Three deadlock rules were ' +
    'simulated for %d steps on the same map and the same tasks. ' +
    'Rule A, free racing: %d parcels, %d deadlocks, %d waiting steps. ' +
    'Rule B, priority backoff: %d parcels, %d deadlocks. ' +
    'Rule C, reserve next cell: %d parcels, %d deadlocks. ' +
    'Question: which rule should the site adopt, or does the rack layout itself need changing?',
    [GW, GH, NAGV, NSTA, NSTEP,
     FDone[0], FDead[0], FWait[0], FDone[1], FDead[1], FDone[2], FDead[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Pick the rule with the best throughput. If all rules are poor because of the rack layout, answer layout.');
  LayaChoiceOption(FQuestions.O['move'], 'priority', 'Adopt priority backoff');
  LayaChoiceOption(FQuestions.O['move'], 'reserve', 'Adopt reserve-next-cell');
  LayaChoiceOption(FQuestions.O['move'], 'layout', 'Change the rack layout');

  LogLine(Format('advice    : 本机 %s（自由 %d / 优先 %d / 预约 %d 件）',
    [LocalKey, FDone[0], FDone[1], FDone[2]]));
  lblAdvice.Caption := '（laya 正在看三条规则的出货…）';
  TLayaBusy.Show(Self, '正在判调度口径…', '模型看对比，本机重跑仿真');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaAgvForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaAgvForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('move');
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
      '本机：' + LocalKey + sLineBreak + '不一致 → 以出货件数为准：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaAgvForm.BuildUi;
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
      Caption := '调度 · AGV 堵死怎么破';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1006; AutoSize := False;
      Caption := '用途：格口仓里 4 台 AGV 共用巷道，顶头、绕圈、几分钟锁死一片。到底是「谁资历老谁先走」好，还是「先预约下一格」好？' +
        '这台用同一张地图、同一批任务各跑 600 步，把出货与等待摆在一起比。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1006; AutoSize := False;
      Caption := '操作：① 点地图任意格子加/拆货架，三条规则立刻重算 → ②【自由抢行】【优先级】【预约下一格】切换看终局与红框 → ' +
        '③ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1006; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 724; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '货位地图 / 堵死环 / 三规则对比';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := BoardMouseDown;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '出货件数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 148; Top := 8; Caption := '堵死次数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 148; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '累计等待步'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 148; Top := 74; Caption := '最长堵死步'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 148; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnP0 := TButton.Create(Self);
  with btnP0 do begin Parent := pnlRight; Left := 16; Top := 140; Width := 84; Height := 28; Caption := '自由抢行'; OnClick := btnP0Click; Font.Size := 9; end;
  btnP1 := TButton.Create(Self);
  with btnP1 do begin Parent := pnlRight; Left := 106; Top := 140; Width := 84; Height := 28; Caption := '优先级'; OnClick := btnP1Click; Font.Size := 9; end;
  btnP2 := TButton.Create(Self);
  with btnP2 do begin Parent := pnlRight; Left := 196; Top := 140; Width := 92; Height := 28; Caption := '预约下一格'; OnClick := btnP2Click; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 174; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 174; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 212; Width := 282; Height := 96; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"用哪条规则 / 改布局"；出货与堵死由本机重跑仿真）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 316; Width := 282; Height := 292; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '12×8 格，三块货区留 2 格宽巷道，4 台 AGV、4 个工位；每步一台走一格，' +
        '到站换目标，BFS 距离场导航。' + sLineBreak + sLineBreak +
        '堵死判定：把"我在等你占的格子"建成等待图，图里出现环就是死锁。' + sLineBreak + sLineBreak +
        '三条规则：' + sLineBreak +
        '· 自由抢行：谁算到谁动，顶头互等；堵超过 25 步视作现场人工搬开（代价记 8 步）。' +
        '· 优先级避让：出环时编号最大的那台绕道 —— 把顶住它那格当墙重算路线，每 3 步试一次。' +
        '· 预约下一格：走过的格锁 3 步，别人再规划时把这种格算贵两格 —— 宁可多绕一步，也不去顶头。' +
        '为什么不能只看堵死次数：能压掉死锁的规则，代价往往是等待和出货。' +
        '所以对比要给三个数：出货、堵死、等待。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150;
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

procedure TLayaAgvForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaAgvForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaAgvForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '调度 · AGV 堵死怎么破（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildMap;
  FPolicy := 1;
  RunAll;
  FLog.Write_('step       : sim ok');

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

  LogLine(Format('start     : 自由 %d 件/堵 %d；优先 %d 件/堵 %d；预约 %d 件/堵 %d；本机 %s',
    [FDone[0], FDead[0], FDone[1], FDead[1], FDone[2], FDead[2], LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaAgvForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : p0 %d 件/堵 %d/等 %d', [FDone[0], FDead[0], FWait[0]]));
        LogLine(Format('selftest  : p1 %d 件/堵 %d/等 %d', [FDone[1], FDead[1], FWait[1]]));
        LogLine(Format('selftest  : p2 %d 件/堵 %d/等 %d', [FDone[2], FDead[2], FWait[2]]));
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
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

procedure TLayaAgvForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaAgvForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

end.
