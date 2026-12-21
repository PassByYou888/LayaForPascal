unit _237_Laya_CellPack_LCL_Frm;
// ============================================================================
//  _237_Laya_CellPack - cell binning and pack assembly: in-pack spread against
//  pack yield (Lazarus/LCL port).
//
//  Why this demo exists: a pack is 16 series cells, so the whole pack behaves
//  like its weakest cell. Binning too tightly leaves a tail of unmatched cells;
//  binning too loosely lets the spread drift and the barrel collapses after a
//  few cycles. The real decision is where to put the spread limit, and this
//  screen draws that staircase: limit on the x axis, achievable pack count on
//  the y axis, with the knee marked.
//
//  Port notes:
//    * the arrival sample keeps the original 32-bit LCG plus Box-Muller;
//    * RMIN / RSTEP are typed Double on purpose: SceneLimit feeds a Trunc()
//      binning divisor, so a Single-grade rounding of even 1e-8 would move a
//      boundary and change the pack count (see 22_laya_port.md §51);
//    * the greedy packer is reproduced literally, including the two-ended pick
//      (one pack eats both ends of a bin so its spread really equals the bin
//      width) and the "partial pack is returned to the tail" rollback;
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _237_Laya_CellPack_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   log the loosest and default scenes, snapshot the
//                            default scene, exit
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
  NCELL = 240;             // incoming cells
  NSERIES = 16;            // series cells per pack
  NSCEN = 22;              // spread-limit scenarios
  // Typed on purpose - see the §51 note in the unit header.
  RMIN: Double = 0.20;     // first spread limit, Ah
  RSTEP: Double = 0.05;    // spread limit step, Ah
  CAP_MU: Double = 52.0;
  CAP_SD: Double = 0.55;
  IR_MU: Double = 18.5;
  IR_SD: Double = 1.20;
  DSTART = 6;              // default scene index -> 0.50 Ah

type
  TCell = record
    Cap, IR: Double;
    Grp: Integer;          // -1 = not packed
  end;

  TLayaCellForm = class(TForm)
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
    btnLoose: TButton;
    btnTight: TButton;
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
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnLooseClick(Sender: TObject);
    procedure btnTightClick(Sender: TObject);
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

    FCells: array[0..NCELL - 1] of TCell;
    FPackIdx: array[0..NCELL - 1] of Integer;
    FPackCap: array[0..NCELL div NSERIES] of array[0..NSERIES - 1] of Double;
    NPack, NSingle: Integer;
    FAvgRange, FBucket: Double;
    FScene: Integer;
    FScPack, FScSingle: array[0..NSCEN - 1] of Integer;
    FScRange: array[0..NSCEN - 1] of Double;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    procedure LayoutAll;
    procedure BuildCells;
    function  SceneLimit(const i: Integer): Double;
    procedure PackAt(const i: Integer);
    procedure ScanScenes;
    procedure Render;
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
    function  LocalKey: string;
    function  VerdictText: string;
    function  ScPx(const i: Integer): Integer;
    function  ScFromPx(const X: Integer): Integer;
  end;

var
  LayaCellForm: TLayaCellForm;

implementation

{$R *.lfm}

const
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);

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

function Lcg01(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFFFF) / 16777216.0;
end;

function GaussRnd(var s: Cardinal; const Mean, Sd: Double): Double;
var
  u1, u2: Double;
begin
  u1 := Lcg01(s);
  if u1 < 1E-12 then u1 := 1E-12;
  u2 := Lcg01(s);
  Result := Mean + Sd * Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

function TLayaCellForm.SceneLimit(const i: Integer): Double;
begin
  Result := RMIN + i * RSTEP;
end;

procedure TLayaCellForm.BuildCells;
var
  i: Integer;
  rnd: Cardinal;
begin
  rnd := 20261209;
  for i := 0 to NCELL - 1 do
    begin
      FCells[i].Cap := GaussRnd(rnd, CAP_MU, CAP_SD);
      FCells[i].IR := GaussRnd(rnd, IR_MU, IR_SD);
      FCells[i].Grp := -1;
      FPackIdx[i] := -1;
    end;
end;

// Packing: cut the capacity range into bins of width "limit", collect each bin
// in ascending capacity and take NSERIES cells per pack. A bin whose leftover
// cannot fill a pack is returned to the tail (those cells stay unmatched).
procedure TLayaCellForm.PackAt(const i: Integer);
var
  order: array[0..NCELL - 1] of Integer;
  binOf: array[0..NCELL - 1] of Integer;
  j, k, b, n, nb, npk, nm, lo, hi, side: Integer;
  mem: array[0..NCELL - 1] of Integer;
  tmp: Integer;
  lim, cmin, cmax, mn, mx, sumRange: Double;
begin
  // Ascending capacity via insertion sort (240 cells, no need for more)
  for j := 0 to NCELL - 1 do
    begin
      order[j] := j;
      FPackIdx[j] := -1;
    end;
  for j := 1 to NCELL - 1 do
    begin
      tmp := order[j];
      k := j - 1;
      while (k >= 0) and (FCells[order[k]].Cap > FCells[tmp].Cap) do
        begin
          order[k + 1] := order[k];
          Dec(k);
        end;
      order[k + 1] := tmp;
    end;

  lim := SceneLimit(i);
  cmin := FCells[order[0]].Cap;
  cmax := FCells[order[NCELL - 1]].Cap;
  nb := Trunc((cmax - cmin) / lim) + 1;
  if nb > 96 then nb := 96;
  for j := 0 to NCELL - 1 do
    begin
      b := Trunc((FCells[j].Cap - cmin) / lim);
      if b < 0 then b := 0;
      if b > nb - 1 then b := nb - 1;
      binOf[j] := b;
    end;

  npk := 0;
  for b := 0 to nb - 1 do
    begin
      // Gather this bin's members in ascending capacity
      nm := 0;
      for j := 0 to NCELL - 1 do
        begin
          k := order[j];
          if binOf[k] = b then
            begin
              mem[nm] := k;
              Inc(nm);
            end;
        end;
      // Take from both ends inwards: one pack deliberately eats the bin's lower
      // and upper edge so the in-pack spread really equals the bin width.
      lo := 0; hi := nm - 1; n := 0; side := 0;
      while lo <= hi do
        begin
          if side = 0 then
            begin
              k := mem[lo]; Inc(lo);
            end
          else
            begin
              k := mem[hi]; Dec(hi);
            end;
          side := 1 - side;
          FPackCap[npk][n] := FCells[k].Cap;
          FPackIdx[k] := npk;
          Inc(n);
          if n >= NSERIES then
            begin
              Inc(npk);
              n := 0;
              if npk >= NCELL div NSERIES then Break;
            end;
        end;
      // A partial pack at the end of this bin is rolled back to the tail
      if n > 0 then
        for j := 0 to NCELL - 1 do
          begin
            k := order[j];
            if (binOf[k] = b) and (FPackIdx[k] = npk) then FPackIdx[k] := -1;
          end;
    end;

  NPack := npk;
  NSingle := 0;
  for j := 0 to NCELL - 1 do
    if FPackIdx[j] < 0 then Inc(NSingle);

  sumRange := 0;
  FBucket := 1E9;
  for k := 0 to NPack - 1 do
    begin
      mn := FPackCap[k][0]; mx := FPackCap[k][0];
      for n := 1 to NSERIES - 1 do
        begin
          if FPackCap[k][n] < mn then mn := FPackCap[k][n];
          if FPackCap[k][n] > mx then mx := FPackCap[k][n];
        end;
      sumRange := sumRange + (mx - mn);
      if mn < FBucket then FBucket := mn;
    end;
  if NPack > 0 then FAvgRange := sumRange / NPack
  else
    begin
      FAvgRange := 0;
      FBucket := 0;
    end;
end;

procedure TLayaCellForm.ScanScenes;
var
  i: Integer;
begin
  for i := 0 to NSCEN - 1 do
    begin
      PackAt(i);
      FScPack[i] := NPack;
      FScSingle[i] := NSingle;
      FScRange[i] := FAvgRange;
    end;
  PackAt(FScene);
end;

function TLayaCellForm.LocalKey: string;
var
  best, i: Integer;
begin
  // Knee: loosening one more step buys no extra pack, so stop there.
  best := 0;
  for i := 1 to NSCEN - 1 do
    if FScPack[i] > FScPack[best] then best := i;
  // Lower index = tighter limit, higher index = looser limit.
  // The middle band has no label (the VCL build relied on an empty default).
  Result := '';
  if FScene <= best - 3 then Result := 'tight'
  else if FScene >= best + 3 then Result := 'loose';
end;

function TLayaCellForm.VerdictText: string;
var
  gainOne, i: Integer;
  extra: Double;
begin
  gainOne := 0;
  for i := FScene + 1 to NSCEN - 1 do
    if FScPack[i] > FScPack[FScene] then
      begin
        gainOne := i;
        Break;
      end;
  if FScene >= NSCEN - 1 then
    Result := Format('极差上限 %.2f Ah：已放到全量最松，成组 %d，甩尾 %d 颗', [SceneLimit(FScene), NPack, NSingle])
  else if gainOne = 0 then
    begin
      extra := FScPack[NSCEN - 1] - FScPack[FScene];
      Result := Format('极差上限 %.2f Ah：再放宽到底也只多 %d 组，已经卡到边际上了', [SceneLimit(FScene), Round(extra)]);
    end
  else
    Result := Format('极差上限 %.2f Ah：成组 %d（甩尾 %d 颗）；放宽到 %.2f 才多 1 组，代价是极差 +%.2f Ah',
      [SceneLimit(FScene), NPack, NSingle, SceneLimit(gainOne), FScRange[gainOne] - FScRange[FScene]]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaCellForm.Render;
var
  cv: TCanvas;
  i, j, p, n, x, y, x0, x1, y0, y1, gbase, gtop, bx: Integer;
  cmn, cmx, imn, imx, v, mn, mx: Double;
  ymin, ymax: Integer;
  r: TRect;
  col: TColor;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 9;
  cv.Font.Color := CL_INK;

  cv.Font.Size := 12;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '电芯分档配组 —— 卡太紧剩料，放太松木桶塌');
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 28, Format('来料 %d 颗，每包 %d 串；容量 N(%.1f, %.2f) Ah，内阻 N(%.1f, %.1f) mΩ；当前极差上限 %.2f Ah',
    [NCELL, NSERIES, CAP_MU, CAP_SD, IR_MU, IR_SD, SceneLimit(FScene)]));

  // ---------------- left: incoming scatter ----------------
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 46, '来料散点（容量 × 内阻）');
  cv.Font.Size := 8;
  cv.Font.Style := [];

  x0 := 62; x1 := 300; y0 := 80; y1 := 292;
  cmn := CAP_MU - 3 * CAP_SD; cmx := CAP_MU + 3 * CAP_SD;
  imn := IR_MU - 3 * IR_SD; imx := IR_MU + 3 * IR_SD;
  cv.Pen.Color := TColor($00E8E8E8);
  for i := 0 to 3 do
    begin
      y := y1 - Round(i / 3 * (y1 - y0));
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      x := x0 + Round(i / 3 * (x1 - x0));
      cv.MoveTo(x, y0);
      cv.LineTo(x, y1);
    end;
  cv.Font.Color := TColor($00A0A0A0);
  cv.TextOut(28, y1 - 6, Format('%.0f', [imn]));
  cv.TextOut(28, y0 - 6, Format('%.0f', [imx]));
  cv.TextOut(x0 - 4, y1 + 4, Format('%.1f', [cmn]));
  cv.TextOut(x1 - 24, y1 + 4, Format('%.1f', [cmx]));
  cv.TextOut(24, 64, '内阻 mΩ');

  for i := 0 to NCELL - 1 do
    begin
      x := x0 + Round((FCells[i].Cap - cmn) / (cmx - cmn) * (x1 - x0));
      y := y1 - Round((FCells[i].IR - imn) / (imx - imn) * (y1 - y0));
      if FPackIdx[i] >= 0 then
        begin
          // Packed: colour by pack number, solid dot
          p := FPackIdx[i];
          case p mod 5 of
            0: col := TColor($0030A040);
            1: col := TColor($003090C0);
            2: col := TColor($00B08030);
            3: col := TColor($007040A0);
          else
            col := TColor($00505050);
          end;
          cv.Brush.Color := col;
          cv.Brush.Style := bsSolid;
          cv.Ellipse(x - 3, y - 3, x + 3, y + 3);
        end
      else
        begin
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := TColor($00D8D8D8);
          cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
        end;
    end;
  cv.Brush.Style := bsClear;
  cv.Font.Color := CL_MUTE;
  cv.TextOut(24, 314, '灰点 = 甩尾未成组；彩点 = 已配入某包（同色一包）');

  // ---------------- right: 16 series cells per pack ----------------
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(330, 46, Format('前 %d 包：每包 16 串容量', [Min(NPack, 8)]));
  cv.Font.Size := 8;
  cv.Font.Style := [];
  if NPack = 0 then
    begin
      cv.Font.Color := CL_BAD;
      cv.TextOut(340, 130, '这一档一组都配不出来：极差上限太紧了。');
      cv.TextOut(340, 150, '往右拖曲线放松一点，或直接点【放宽】。');
    end;
  for p := 0 to Min(NPack, 8) - 1 do
    begin
      bx := 330 + p * 37;
      // In-pack capacity range, mapped to 70..300
      mn := FPackCap[p][0]; mx := FPackCap[p][0];
      for n := 1 to NSERIES - 1 do
        begin
          if FPackCap[p][n] < mn then mn := FPackCap[p][n];
          if FPackCap[p][n] > mx then mx := FPackCap[p][n];
        end;
      for n := 0 to NSERIES - 1 do
        begin
          v := (FPackCap[p][n] - (CAP_MU - 1.1)) / 2.2;   // zoom on 50.9..53.1 so packs compare
          if v < 0 then v := 0;
          if v > 1 then v := 1;
          y := 288 - Round(v * 208);
          cv.Brush.Color := TColor($0090B8A0);
          cv.Brush.Style := bsSolid;
          cv.FillRect(Rect(bx, y, bx + 20, 288));
        end;
      // Spread marker: min-max verticals
      cv.Pen.Color := TColor($003030C0);
      cv.Pen.Width := 2;
      y := 288 - Round((mx - (CAP_MU - 1.1)) / 2.2 * 208);
      cv.MoveTo(bx - 2, y);
      cv.LineTo(bx + 22, y);
      y := 288 - Round((mn - (CAP_MU - 1.1)) / 2.2 * 208);
      cv.MoveTo(bx - 2, y);
      cv.LineTo(bx + 22, y);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;
      cv.Font.Color := TColor($00484848);
      cv.TextOut(bx - 2, 292, Format('P%d', [p + 1]));
      cv.Font.Color := TColor($003030C0);
      cv.TextOut(bx - 6, 304, Format('%.2f', [mx - mn]));
    end;
  if NPack > 0 then
    begin
      cv.Font.Color := CL_MUTE;
      cv.TextOut(330, 320, '蓝线 = 组内最高/最低，间距即极差（Ah）');
    end;

  // ---------------- bottom: limit versus pack count ----------------
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(16, 340, '极差上限 → 可成组数（台阶曲线），拐点之后再加宽也换不来一组');
  cv.Font.Size := 8;
  cv.Font.Style := [];
  gbase := 456; gtop := 366;
  // The y axis follows the actual step range, otherwise 12..14 packs collapse
  // into one straight line and the staircase disappears.
  ymin := FScPack[0]; ymax := FScPack[0];
  for i := 1 to NSCEN - 1 do
    begin
      if FScPack[i] < ymin then ymin := FScPack[i];
      if FScPack[i] > ymax then ymax := FScPack[i];
    end;
  ymin := Max(0, ymin - 2);
  ymax := ymax + 1;
  if ymax <= ymin then ymax := ymin + 2;
  cv.Pen.Color := TColor($00E0E0E0);
  for i := 0 to 3 do
    begin
      y := gbase - Round(i / 3 * (gbase - gtop));
      cv.MoveTo(70, y);
      cv.LineTo(610, y);
      cv.Font.Color := TColor($00A0A0A0);
      cv.TextOut(26, y - 7, IntToStr(ymin + Round(i / 3 * (ymax - ymin))));
    end;
  cv.Font.Color := TColor($00A0A0A0);
  for i := 0 to NSCEN - 1 do
    if (i mod 4) = 0 then
      begin
        x := ScPx(i);
        cv.MoveTo(x, gbase);
        cv.LineTo(x, gbase + 4);
        cv.TextOut(x - 10, gbase + 5, Format('%.2f', [SceneLimit(i)]));
      end;
  cv.Font.Color := CL_MUTE;
  cv.TextOut(520, 342, Format('纵轴 %d–%d 包', [ymin, ymax]));

  cv.Pen.Color := TColor($003030A0);
  cv.Pen.Width := 2;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := gbase - Round((FScPack[i] - ymin) / (ymax - ymin) * (gbase - gtop));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // Current scene marker
  x := ScPx(FScene);
  cv.Pen.Color := TColor($00B07030);
  cv.Pen.Width := 2;
  cv.MoveTo(x, gtop);
  cv.LineTo(x, gbase);
  cv.Pen.Width := 1;
  y := gbase - Round((FScPack[FScene] - ymin) / (ymax - ymin) * (gbase - gtop));
  cv.Brush.Color := TColor($00B07030);
  cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  cv.Brush.Style := bsClear;
  cv.Font.Color := TColor($00B07030);
  cv.TextOut(x - 20, gbase + 18, Format('当前 %.2f', [SceneLimit(FScene)]));

  // ---------------- verdict ----------------
  r := Rect(16, 494, 624, 556);
  cv.Brush.Color := TColor($00F3F6F9);
  cv.FillRect(r);
  cv.Brush.Style := bsClear;
  FramePx(cv, r, TColor($00CCD4DC), 1);
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := CL_INK;
  cv.TextOut(26, 500, VerdictText);
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.TextOut(26, 522, Format('成组 %d 包 / 甩尾 %d 颗；平均组内极差 %.2f Ah；全场木桶容量 %.2f Ah（所有包里最弱那串）',
    [NPack, NSingle, FAvgRange, FBucket]));
  cv.TextOut(26, 538, '口径：按容量升序贪心装箱，极差上限即一包内最高−最低容量；真实产线还要叠内阻/自放电双筛，这里只演极差这一维。');
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCellForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d 包', [NPack]);
  lblV2.Caption := Format('%.2f', [FAvgRange]);
  lblV3.Caption := Format('%.2f', [FBucket]);
  lblV4.Caption := Format('%d', [NSingle]);
  if NSingle > NCELL div 4 then lblV4.Font.Color := CL_BAD
  else lblV4.Font.Color := CL_GOOD;
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaCellForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 366) or (Y > 492) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaCellForm.BoardMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  PackAt(FScene);
  Render;
  UpdateKpi;
end;

procedure TLayaCellForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（档位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('limit      : %.2f Ah → %d 包，甩尾 %d 颗，极差 %.2f（本机 %s）',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaCellForm.btnLooseClick(Sender: TObject);
var
  best, i: Integer;
begin
  best := 0;
  for i := 1 to NSCEN - 1 do
    if FScPack[i] > FScPack[best] then best := i;
  FScene := best;
  PackAt(FScene);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（档位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 放宽到 %.2f → %d 包，甩尾 %d 颗，极差 %.2f',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange]));
  SaveStatsCsv;
end;

procedure TLayaCellForm.btnTightClick(Sender: TObject);
begin
  FScene := 0;
  PackAt(FScene);
  Render;
  UpdateKpi;
  lblAdvice.Caption := '（档位改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 卡紧到 %.2f → %d 包，甩尾 %d 颗，极差 %.2f',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange]));
  SaveStatsCsv;
end;

function TLayaCellForm.ScPx(const i: Integer): Integer;
begin
  Result := 70 + Round(i / (NSCEN - 1) * 540);
end;

function TLayaCellForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 70) / 540 * (NSCEN - 1));
  if i < 0 then i := 0;
  if i > NSCEN - 1 then i := NSCEN - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaCellForm.AttachService;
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

procedure TLayaCellForm.AttachWork;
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

procedure TLayaCellForm.AttachDone;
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

procedure TLayaCellForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCellForm.btnAdviceClick(Sender: TObject);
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
    'A battery pack line sorts incoming cells. 240 cells arrive with capacity about %.1f Ah. ' +
    'Each pack needs %d series cells, and the pack capacity is limited by its weakest cell. ' +
    'A cell may only join a pack if the spread between the highest and lowest capacity in that pack ' +
    'stays under a limit. Current limit %.2f Ah packs %d cells into %d packs and leaves %d cells unused, ' +
    'average in-pack spread %.2f Ah, weakest cell in the line %.2f Ah. ' +
    'Scanning limits from %.2f to %.2f Ah, the most packs achievable is %d. ' +
    'Question: should the limit be loosened, kept, or tightened?',
    [CAP_MU, NSERIES, SceneLimit(FScene), NPack * NSERIES, NPack, NSingle, FAvgRange, FBucket,
     SceneLimit(0), SceneLimit(NSCEN - 1), FScPack[NSCEN - 1]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare current pack count with the maximum achievable. If loosening would add packs without ' +
    'wrecking the spread, answer loose; if already at the knee, answer keep; if the spread is the problem, answer tight.');
  LayaChoiceOption(FQuestions.O['move'], 'loose', 'Loosen the limit');
  LayaChoiceOption(FQuestions.O['move'], 'keep', 'Keep this limit');
  LayaChoiceOption(FQuestions.O['move'], 'tight', 'Tighten the limit');

  LogLine(Format('advice     : 本机 %s（%.2f Ah，%d 包）', [LocalKey, SceneLimit(FScene), NPack]));
  lblAdvice.Caption := '（laya 正在看台阶曲线…）';
  TLayaBusy.Show(Self, '正在判配组口径…', '模型看台阶，本机重新装箱');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaCellForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCellForm.AdviceDone;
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
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → 照这个方向动。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 → 以台阶拐点为准（成组率是数出来的）。';
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaCellForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('range_limit|%.2f', [SceneLimit(FScene)]));
    sl.Add(Format('packs|%d', [NPack]));
    sl.Add(Format('singles|%d', [NSingle]));
    sl.Add(Format('avg_range|%.3f', [FAvgRange]));
    sl.Add(Format('bucket_cap|%.3f', [FBucket]));
    for i := 0 to NSCEN - 1 do
      sl.Add(Format('scene_%.2f|packs=%d,singles=%d,range=%.3f',
        [SceneLimit(i), FScPack[i], FScSingle[i], FScRange[i]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaCellForm.SaveScreenshot;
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

procedure TLayaCellForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaCellForm.TimerTick(Sender: TObject);
var
  i, best: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        best := 0;
        for i := 1 to NSCEN - 1 do
          if FScPack[i] > FScPack[best] then best := i;
        FScene := best;
        PackAt(FScene);
        LogLine(Format('selftest   : 最松 %.2f → %d 包，甩尾 %d 颗，极差 %.2f，木桶 %.2f',
          [SceneLimit(FScene), NPack, NSingle, FAvgRange, FBucket]));
        FScene := DSTART;
        PackAt(FScene);
        LogLine(Format('selftest   : 默认 %.2f → %d 包，甩尾 %d 颗，极差 %.2f，木桶 %.2f',
          [SceneLimit(FScene), NPack, NSingle, FAvgRange, FBucket]));
        Render;
        UpdateKpi;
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

procedure TLayaCellForm.FormCreate(Sender: TObject);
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
  FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildCells;
  FScene := DSTART;            // 0.50 Ah
  ScanScenes;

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

  LogLine(Format('start      : 上限 %.2f Ah → %d 包，甩尾 %d 颗，极差 %.2f，木桶 %.2f',
    [SceneLimit(FScene), NPack, NSingle, FAvgRange, FBucket]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCellForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaCellForm.FormDestroy(Sender: TObject);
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

procedure TLayaCellForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaCellForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
