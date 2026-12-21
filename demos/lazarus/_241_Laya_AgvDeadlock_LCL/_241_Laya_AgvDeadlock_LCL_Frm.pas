unit _241_Laya_AgvDeadlock_LCL_Frm;
// ============================================================================
//  _241_Laya_AgvDeadlock - grid-warehouse AGVs: which deadlock rule wins
//  (Lazarus/LCL port).
//
//  Why this demo exists: a dozen AGVs share the aisles, two meet head-on, three
//  circle each other, and within minutes a whole block is locked. Sites usually
//  pick "seniority first" or "reserve the next cell" by gut feeling, but both
//  rules create new chokepoints once the racks get dense. Throughput and
//  deadlock count cannot be eyeballed on a live floor, so this screen runs the
//  same map and the same task stream under three rules for 600 steps each.
//
//  Rules:
//    0 free racing    - whoever computes first moves first, head-on pairs wait
//    1 priority backoff - on a wait cycle, the highest-numbered AGV reroutes or
//                         steps aside
//    2 reserve next cell - claim the target cell before moving; fewer head-ons,
//                         but leaves "reservation locks"
//
//  Port notes:
//    * the whole simulation is deterministic (LCG seeded 20261209), so the three
//      rule results must match the Delphi run line for line; nothing here depends
//      on floating point except the random tie-breakers, and those are Double
//      values from a 24-bit mantissa, exactly representable in both compilers;
//    * FRack / FSta / FPosX ... are member fields, therefore zero-filled by the
//      object allocator - station 0 is intentionally left at (0,0), the golden
//      numbers depend on it;
//    * the nested Bfs() comes in two flavours (either per-planning-step "plan
//      distance" or "reroute with the blocking cell treated as a wall"); the
//      blkOn flag keeps them apart exactly like the Delphi source;
//    * IfThen() from Math is replaced by plain if-expressions: FPC resolves
//      IfThen(Boolean, TColor, TColor) differently from Delphi when TColor is a
//      plain Integer, and a wrong overload silently changes the palette;
//    * offline stats leave laya_pick / laya_prob empty; the golden was recorded
//      with the model attached, so use "-selftest -attach" to reproduce those
//      two lines.
//
//  Files next to the exe (relative names only):
//      _241_Laya_AgvDeadlock_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest            log the three rule totals, snapshot, exit
//                -selftest -attach     same, but ask the live service first
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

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
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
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
    btnP0: TButton;
    btnP1: TButton;
    btnP2: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnP0Click(Sender: TObject);
    procedure btnP1Click(Sender: TObject);
    procedure btnP2Click(Sender: TObject);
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
    FSelfTest, FSelfDone, FCaptured, FScreenSaved, FWantService: Boolean;
    FStartTick: Cardinal;
    FBaseName: string;
    FChart: TBitmap;

    FRack: array[0..GW - 1, 0..GH - 1] of Boolean;
    FSta: array[0..NSTA - 1] of TCellRec;
    // final frame of the current policy + the worst deadlock seen
    FPosX, FPosY, FDesX, FDesY: array[0..NAGV - 1] of Integer;
    FLockCell: array[0..GW - 1, 0..GH - 1] of Boolean;
    FDone: array[0..NPOL - 1] of Integer;
    FDead: array[0..NPOL - 1] of Integer;
    FWait: array[0..NPOL - 1] of Integer;
    FStuck: array[0..NPOL - 1] of Integer;
    FPolicy, FLockN, FDoneNow, FDeadNow, FWaitNow, FStuckNow: Integer;
    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    procedure BuildMap;
    procedure RunSim(const Policy: Integer);
    procedure RunAll;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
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
    procedure ServiceProbe;
    function  BuildAdviceState: string;
  end;

var
  LayaAgvForm: TLayaAgvForm;

implementation

{$R *.lfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

// 32-bit LCG, same constants as the Delphi build so the task stream is identical.
function Lcg01c(var s: Cardinal): Double;
begin
  s := s * Cardinal(1103515245) + Cardinal(12345);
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
  // Three 2x4 rack blocks (i=2..3 / 6..7 / 10..11, j=2..5) with 2-cell aisles.
  for j := 2 to 5 do
    for i := 2 to 9 do
      if ((i >= 2) and (i <= 3)) or ((i >= 6) and (i <= 7)) or ((i >= 10) and (i <= 11)) then
        FRack[i, j] := True;
  // Stations sit on the edges, not in dead corners. Station 0 stays at (0,0):
  // the Delphi build never assigned it either, and the golden depends on that.
  FSta[1].X := 11; FSta[1].Y := 3;
  FSta[2].X := 5;  FSta[2].Y := 7;
  FSta[3].X := 0;  FSta[3].Y := 3;
end;

{ One full run: 600 steps of a chosen rule, returning throughput, deadlocks,
  accumulated waiting and the longest single stall. }
procedure TLayaAgvForm.RunSim(const Policy: Integer);
// Discrete-time simulation: per step each AGV moves at most one cell, in
// rotation order (step+k) mod N, and the occupancy table is updated immediately
// so the follower can enter the cell the leader just vacated.
const
  LOADSTEP = 4;      // dwell while loading
  UNLOADSTEP = 4;    // dwell while unloading
  RESVTTL = 3;       // reservation lifetime: long enough for one move
var
  px, py, tx, ty: array[0..NAGV - 1] of Integer;
  fst, dwell, done_, wait_: array[0..NAGV - 1] of Integer;
  dist: array[0..NAGV - 1, 0..GW - 1, 0..GH - 1] of Integer;
  occ: array[0..GW - 1, 0..GH - 1] of Integer;
  resv: array[0..GW - 1, 0..GH - 1] of Integer;
  resvT: array[0..GW - 1, 0..GH - 1] of Integer;
  jam: array[0..GW - 1, 0..GH - 1] of Integer;   // chokepoint memory
  blkX, blkY: Integer; blkOn: Boolean;
  ndx, ndy: array[0..NAGV - 1] of Integer;
  qx, qy: array[0..GW * GH - 1] of Integer;
  waitOn, stuckAt, cycSt, cycLen: array[0..NAGV - 1] of Integer;
  col: array[0..NAGV - 1] of Boolean;
  i, j, k, step, bestX, bestD, nx, ny, dd, cnt, ord: Integer;
  dead_, maxStuck, waitSum, doneSum, moves_, t2: Integer;
  rnd: Cardinal;

  procedure Bfs(const ax, ay, ai: Integer);
  // With blkOn set, (blkX,blkY) counts as a wall: used to reroute around the
  // cell that is blocking us instead of driving into it again.
  var
    x, y, h2, t3, bx2, by2: Integer;
  begin
    for x := 0 to GW - 1 do
      for y := 0 to GH - 1 do dist[ai, x, y] := 9999;
    h2 := 0; t3 := 0;
    qx[0] := ax; qy[0] := ay; dist[ai, ax, ay] := 0;
    while h2 <= t3 do
      begin
        bx2 := qx[h2]; by2 := qy[h2]; Inc(h2);
        if FreeCell(bx2 + 1, by2) and not (blkOn and (bx2 + 1 = blkX) and (by2 = blkY)) and (dist[ai, bx2 + 1, by2] > dist[ai, bx2, by2] + 1) then
          begin dist[ai, bx2 + 1, by2] := dist[ai, bx2, by2] + 1; Inc(t3); qx[t3] := bx2 + 1; qy[t3] := by2; end;
        if FreeCell(bx2 - 1, by2) and not (blkOn and (bx2 - 1 = blkX) and (by2 = blkY)) and (dist[ai, bx2 - 1, by2] > dist[ai, bx2, by2] + 1) then
          begin dist[ai, bx2 - 1, by2] := dist[ai, bx2, by2] + 1; Inc(t3); qx[t3] := bx2 - 1; qy[t3] := by2; end;
        if FreeCell(bx2, by2 + 1) and not (blkOn and (bx2 = blkX) and (by2 + 1 = blkY)) and (dist[ai, bx2, by2 + 1] > dist[ai, bx2, by2] + 1) then
          begin dist[ai, bx2, by2 + 1] := dist[ai, bx2, by2] + 1; Inc(t3); qx[t3] := bx2; qy[t3] := by2 + 1; end;
        if FreeCell(bx2, by2 - 1) and not (blkOn and (bx2 = blkX) and (by2 - 1 = blkY)) and (dist[ai, bx2, by2 - 1] > dist[ai, bx2, by2] + 1) then
          begin dist[ai, bx2, by2 - 1] := dist[ai, bx2, by2] + 1; Inc(t3); qx[t3] := bx2; qy[t3] := by2 - 1; end;
      end;
  end;

  // Dispatch: never pile everyone onto the same station - pick the idlest one.
  // The LCG only breaks ties, so all three rules see the same task stream.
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
        if (FSta[t].X = px[ai]) and (FSta[t].Y = py[ai]) then Continue;   // not the one under our feet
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

  // Build the "who waits for whom" graph and look for a cycle.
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

  // Shove an AGV into a random free neighbour (human stepping in, or a
  // priority backoff).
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
  rnd := Cardinal(20261209);   // one deck of cards for all three rules
  for i := 0 to NAGV - 1 do
    begin
      tx[i] := -1; ty[i] := -1;   // clear tasks first: dispatch must not read junk
    end;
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
      // Chokepoint memory fades one notch every four steps.
      if (step mod 4) = 0 then
        for i := 0 to GW - 1 do
          for j := 0 to GH - 1 do
            if jam[i, j] > 0 then Dec(jam[i, j]);
      // Reservations expire.
      for i := 0 to GW - 1 do
        for j := 0 to GH - 1 do
          if resvT[i, j] > 0 then Dec(resvT[i, j]);

      // Occupancy table.
      for i := 0 to GW - 1 do
        for j := 0 to GH - 1 do occ[i, j] := -1;
      for i := 0 to NAGV - 1 do occ[px[i], py[i]] := i;

      // Arrived -> start loading / unloading dwell.
      for i := 0 to NAGV - 1 do
        if (px[i] = tx[i]) and (py[i] = ty[i]) then
          begin
            if fst[i] = 0 then begin fst[i] := 1; dwell[i] := LOADSTEP; end
            else if fst[i] = 2 then begin fst[i] := 3; dwell[i] := UNLOADSTEP; end;
          end
        else if (fst[i] = 1) or (fst[i] = 3) then
          begin
            // Pushed off the station: cancel the dwell and keep driving.
            if fst[i] = 1 then fst[i] := 0 else fst[i] := 2;
          end;

      // Dwell countdown.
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

      // Each AGV picks its next cell along the distance field; the reservation
      // rule also steers away from cells somebody else just claimed.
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
                  dd := dist[i, nx, ny];
                  // Reservation rule: a freshly claimed cell costs two extra steps.
                  if (Policy = 2) and (resvT[nx, ny] > 0) and (resv[nx, ny] <> i) then dd := dd + 2;
                  if dd < bestD then
                    begin bestD := dd; ndx[i] := nx; ndy[i] := ny; end;
                end;
            end;
        end;

      // Execute in rotation order, updating occupancy as we go so followers can
      // slip into a freshly vacated cell.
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

      // Who waits for whom (waiter -> AGV occupying the cell it wants).
      for i := 0 to NAGV - 1 do waitOn[i] := -1;
      for i := 0 to NAGV - 1 do
        begin
          if (ndx[i] = px[i]) and (ndy[i] = py[i]) then Continue;
          if occ[ndx[i], ndy[i]] >= 0 then waitOn[i] := occ[ndx[i], ndy[i]];
        end;

      cnt := FindCycle(col);

      // Remember the worst scene (cycle of two or more AGVs).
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

          // Deadlock counting: one event per AGV entering a cycle, not per step.
          for i := 0 to NAGV - 1 do
            if col[i] then
              begin
                if cycSt[i] = 0 then
                  begin Inc(dead_); cycSt[i] := 1; cycLen[i] := 1; end
                else Inc(cycLen[i]);
              end
            else
              begin cycSt[i] := 0; cycLen[i] := 0; end;

          // Rule-driven escape: reroute the highest-numbered AGV in the cycle by
          // treating the blocking cell as a wall, and after 8 stuck steps step
          // aside (what the site foreman would do).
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
                      Inc(wait_[bestX], 2);        // detour cost counts as waiting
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

      // Waiting statistics, plus the "blocked 25 steps -> human clears it" escape
      // under free racing.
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
              // Someone walks over and pushes the AGV aside: costs 8 steps.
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
    1: Result := Format('优先级避让出货 %d 件、堵 %d 次；比自由抢行多 %d 件，用这条规则',
         [FDone[1], FDead[1], FDone[1] - FDone[0]]);
    2: Result := Format('预约下一格出货 %d 件、堵 %d 次；顶头少了，出货最多', [FDone[2], FDead[2]]);
  else
    Result := Format('三条规则都堵（自由 %d / 优先 %d / 预约 %d 件）：先拆掉挡道那排货架',
      [FDone[0], FDone[1], FDone[2]]);
  end;
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaAgvForm.Render;
var
  cv: TCanvas;
  i, j, x, y, bx, by, bw, p: Integer;
  txt: string;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := TColor($002B2B2B);

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, 'AGV 堵死 —— 三条规则各跑 600 步');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 30, Format('地图 %d×%d，%d 台 AGV，%d 个工位；红框 = 堵死环（%d 台）；点格子可加/拆货架',
    [GW, GH, NAGV, NSTA, FLockN]));

  // ---------------- map ----------------
  for i := 0 to GW - 1 do
    for j := 0 to GH - 1 do
      begin
        x := MX0 + i * CELL;
        y := MY0 + j * CELL;
        if FRack[i, j] then
          begin
            cv.Brush.Style := bsSolid;
            cv.Brush.Color := TColor($00585858);
            cv.FillRect(Rect(x + 1, y + 1, x + CELL - 1, y + CELL - 1));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := TColor($00404040);
            cv.MoveTo(x + 4, y + CELL - 5);
            cv.LineTo(x + CELL - 4, y + 4);
          end
        else
          begin
            cv.Brush.Style := bsSolid;
            cv.Brush.Color := TColor($00F6F7F9);
            cv.FillRect(Rect(x + 1, y + 1, x + CELL - 1, y + CELL - 1));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := TColor($00E0E2E6);
            cv.Rectangle(x + 1, y + 1, x + CELL - 1, y + CELL - 1);
          end;
      end;

  // stations
  for i := 0 to NSTA - 1 do
    begin
      x := MX0 + FSta[i].X * CELL;
      y := MY0 + FSta[i].Y * CELL;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := TColor($00F0D8A0);
      cv.FillRect(Rect(x + 4, y + 4, x + CELL - 4, y + CELL - 4));
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($00806020);
      cv.TextOut(x + 11, y + 8, '工');
    end;

  // deadlock cycle cells
  for i := 0 to GW - 1 do
    for j := 0 to GH - 1 do
      if FLockCell[i, j] then
        begin
          x := MX0 + i * CELL;
          y := MY0 + j * CELL;
          FramePx(cv, Rect(x + 2, y + 2, x + CELL - 2, y + CELL - 2), TColor($003030C0), 3);
        end;

  // intended next step
  cv.Pen.Color := TColor($00B0B0B0);
  for i := 0 to NAGV - 1 do
    begin
      if (FDesX[i] = FPosX[i]) and (FDesY[i] = FPosY[i]) then Continue;
      cv.MoveTo(MX0 + FPosX[i] * CELL + CELL div 2, MY0 + FPosY[i] * CELL + CELL div 2);
      cv.LineTo(MX0 + FDesX[i] * CELL + CELL div 2, MY0 + FDesY[i] * CELL + CELL div 2);
    end;

  // AGVs
  for i := 0 to NAGV - 1 do
    begin
      x := MX0 + FPosX[i] * CELL + CELL div 2;
      y := MY0 + FPosY[i] * CELL + CELL div 2;
      cv.Brush.Style := bsSolid;
      case i mod 5 of
        0: cv.Brush.Color := TColor($0030A060);
        1: cv.Brush.Color := TColor($00C08020);
        2: cv.Brush.Color := TColor($003060C0);
        3: cv.Brush.Color := TColor($008040A0);
      else
        cv.Brush.Color := TColor($00505050);
      end;
      cv.Pen.Color := clWhite;
      cv.Ellipse(x - 11, y - 11, x + 11, y + 11);
      cv.Brush.Style := bsClear;
      cv.Font.Color := clWhite;
      cv.TextOut(x - 3, y - 7, IntToStr(i + 1));
    end;
  cv.Font.Color := TColor($002B2B2B);

  // ---------------- lower half: three-rule comparison ----------------
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 386, '三条规则各跑 600 步：出货件数（上）与堵死次数（下）');
  cv.Font.Size := 9;
  cv.Font.Style := [];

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
      if p = FPolicy then cv.Font.Color := TColor($002020C0)
      else cv.Font.Color := TColor($00606060);
      cv.TextOut(20, by + 2, txt);
      // throughput bar
      bw := Round(FDone[p] / 90 * 300);
      if bw > 300 then bw := 300;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := TColor($00D8E4F0);
      cv.FillRect(Rect(bx, by, bx + 300, by + 14));
      if p = FPolicy then cv.Brush.Color := TColor($003060C0)
      else cv.Brush.Color := TColor($0090A8C0);
      cv.FillRect(Rect(bx, by, bx + bw, by + 14));
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($002B2B2B);
      cv.TextOut(bx + 306, by, Format('%d 件', [FDone[p]]));
      // deadlock / waiting
      cv.Font.Color := TColor($00806060);
      cv.TextOut(bx + 380, by, Format('堵 %d 次 · 等 %d 步', [FDead[p], FWait[p]]));
    end;

  cv.Font.Color := TColor($00808080);
  cv.TextOut(20, 541, '注：自由抢行堵太久会让一步（等效现场人工搬开），所以它并不是完全卡死。');

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaAgvForm.UpdateKpi;
begin
  lblV1.Caption := IntToStr(FDoneNow);
  lblV2.Caption := IntToStr(FDeadNow);
  if FDeadNow > 6 then lblV2.Font.Color := TColor($003030C0)
  else lblV2.Font.Color := TColor($00207A40);
  lblV3.Caption := IntToStr(FWaitNow);
  lblV4.Caption := IntToStr(FStuckNow);
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaAgvForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, j, k: Integer;
begin
  if Button <> mbLeft then Exit;
  i := (X - MX0) div CELL;
  j := (Y - MY0) div CELL;
  if (X < MX0) or (Y < MY0) then Exit;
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
  if FRack[i, j] then
    LogLine(Format('layout    : (%d,%d) 改为货架 → 自由 %d / 优先 %d / 预约 %d 件',
      [i, j, FDone[0], FDone[1], FDone[2]]))
  else
    LogLine(Format('layout    : (%d,%d) 改为通道 → 自由 %d / 优先 %d / 预约 %d 件',
      [i, j, FDone[0], FDone[1], FDone[2]]));
  SaveStatsCsv;
end;

procedure TLayaAgvForm.btnP0Click(Sender: TObject);
begin
  FPolicy := 0;
  RunSim(0);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（策略改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('policy    : 自由抢行 → %d 件，堵 %d 次，等 %d 步', [FDoneNow, FDeadNow, FWaitNow]));
  SaveStatsCsv;
end;

procedure TLayaAgvForm.btnP1Click(Sender: TObject);
begin
  FPolicy := 1;
  RunSim(1);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（策略改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('policy    : 优先级避让 → %d 件，堵 %d 次，等 %d 步', [FDoneNow, FDeadNow, FWaitNow]));
  SaveStatsCsv;
end;

procedure TLayaAgvForm.btnP2Click(Sender: TObject);
begin
  FPolicy := 2;
  RunSim(2);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（策略改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('policy    : 预约下一格 → %d 件，堵 %d 次，等 %d 步', [FDoneNow, FDeadNow, FWaitNow]));
  SaveStatsCsv;
end;

{ ---------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
end;

function TLayaAgvForm.BuildAdviceState: string;
begin
  Result := Format(
    'A grid warehouse has %d by %d cells with two rack rows, %d AGVs and %d work stations. ' +
    'Each AGV walks to a station, unloads, and takes a new station. Three deadlock rules were ' +
    'simulated for %d steps on the same map and the same tasks. ' +
    'Rule A, free racing: %d parcels, %d deadlocks, %d waiting steps. ' +
    'Rule B, priority backoff: %d parcels, %d deadlocks. ' +
    'Rule C, reserve next cell: %d parcels, %d deadlocks. ' +
    'Question: which rule should the site adopt, or does the rack layout itself need changing?',
    [GW, GH, NAGV, NSTA, NSTEP,
     FDone[0], FDead[0], FWait[0], FDone[1], FDead[1], FDone[2], FDead[2]]);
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

  state := BuildAdviceState;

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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以出货件数为准：' + VerdictText;
  SaveStatsCsv;
end;

// -selftest -attach only: attach and ask once, synchronously, so the two golden
// lines that were captured with the model online can be reproduced.
procedure TLayaAgvForm.ServiceProbe;
var
  state: string;
begin
  try
    AttachService;
    FAttachPending := True;
    AttachWork;
    FAttachPending := False;
    if not FServiceReady then
      begin
        lblService.Caption := '服务：连接失败（本机照算）';
        LogLine('attach fail (probe)');
        Exit;
      end;
    lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    LogLine('attach ok  : ' + FConfig.Endpoint);

    state := BuildAdviceState;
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
    AdviceWork;
    AdviceDone;
  except
    on E: Exception do LogLine('probe error: ' + E.ClassName + ': ' + E.Message);
  end;
end;

{ ------------------------------------------------------------------- files --- }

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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaAgvForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaAgvForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaAgvForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : p0 %d 件/堵 %d/等 %d', [FDone[0], FDead[0], FWait[0]]));
        LogLine(Format('selftest  : p1 %d 件/堵 %d/等 %d', [FDone[1], FDead[1], FWait[1]]));
        LogLine(Format('selftest  : p2 %d 件/堵 %d/等 %d', [FDone[2], FDead[2], FWait[2]]));
        Render;
        UpdateKpi;
        if FWantService then
          begin
            ServiceProbe;
            Render;
            UpdateKpi;
          end;
        SaveStatsCsv;
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaAgvForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FWantService := FindCmdLineSwitch('attach');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildMap;
  FPolicy := 1;
  RunAll;
  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : 自由 %d 件/堵 %d；优先 %d 件/堵 %d；预约 %d 件/堵 %d；本机 %s',
    [FDone[0], FDead[0], FDone[1], FDead[1], FDone[2], FDead[2], LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaAgvForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaAgvForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaAgvForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaAgvForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
