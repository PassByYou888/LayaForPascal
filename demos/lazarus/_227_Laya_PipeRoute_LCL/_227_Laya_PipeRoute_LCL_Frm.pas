unit _227_Laya_PipeRoute_LCL_Frm;
// ============================================================================
//  _227_Laya_PipeRoute - mechanical pipe routing in a plant room; drag the
//  obstacles and the route is recomputed live (Lazarus/LCL port).
//
//  Why this demo exists: what costs money in a plant room is elbows and rework,
//  not metres of pipe. Move a column 200 mm and a chilled-water main can go from
//  four bends to nine, plus two extra welds. This screen makes that visible: an
//  octile grid, a Dijkstra that carries the direction of travel in its state, and
//  a bend penalty you can switch between 0 / 2 / 6 cells. Length, bends and the
//  detour ratio all update while you drag.
//
//  Port notes: the search reproduces the VCL build exactly - state = cell*8 +
//  entry direction, 8-neighbour moves, 1.0 / 1.4142 step, a 2.2x surcharge on
//  cells that touch a wall, and diagonal moves refused when either flanking cell
//  is blocked - so the bend count and the cost stay comparable.
//
//  Files next to the exe (relative names only):
//      _227_Laya_PipeRoute_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   solve, snapshot, exit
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
  PW = 640; PH = 540;
  GW = 38; GH = 24;               // grid, cells
  CELL = 13;                      // pixels per cell
  GX = 30; GY = 58;               // grid origin on the board
  CELLM = 0.25;                   // one cell is 0.25 m
  NOBST = 5;
  MAXSTATE = GW * GH * 8;
  INF = 1E18;

type
  TObst = record
    X, Y, W, H: Integer;          // in cells
    Kind: Integer;                // 0 column 1 duct 2 equipment
  end;

  TLayaPipeForm = class(TForm)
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
    lblCap5: TLabel;
    lblV5: TLabel;
    btnBend0: TButton;
    btnBend2: TButton;
    btnBend6: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnBend0Click(Sender: TObject);
    procedure btnBend2Click(Sender: TObject);
    procedure btnBend6Click(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure ChartMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FObs: array[0..NOBST - 1] of TObst;
    FSx, FSy, FEx, FEy: Integer;              // start / end, in cells
    FBend: Double;                            // bend penalty, cell equivalents
    FPath: array of TPoint;                   // corners, in cells
    FPathLenM, FPathBends, FPathCost, FSolveMs: Double;
    FNoPath: Boolean;
    FDragKind, FDragIdx, FOffX, FOffY: Integer;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick: string;
    FTopProb: Double;
    procedure LayoutAll;
    procedure ResetScene;
    procedure SolveRoute;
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
    function  GXp(const cx: Double): Integer;
    function  GYp(const cy: Double): Integer;
    function  Blocked(const x, y: Integer): Boolean;
    function  LocalKey: string;
    function  VerdictText: string;
  end;

var
  LayaPipeForm: TLayaPipeForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E8EAEE);

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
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

{ ------------------------------------------------------------------ scene --- }

procedure TLayaPipeForm.ResetScene;
begin
  // column 900x900 (3.6 cells), two ducts, two equipment blocks
  FObs[0].X := 12; FObs[0].Y := 4;  FObs[0].W := 3; FObs[0].H := 5;  FObs[0].Kind := 0;
  FObs[1].X := 22; FObs[1].Y := 3;  FObs[1].W := 2; FObs[1].H := 10; FObs[1].Kind := 1;
  FObs[2].X := 12; FObs[2].Y := 15; FObs[2].W := 4; FObs[2].H := 6;  FObs[2].Kind := 2;
  FObs[3].X := 26; FObs[3].Y := 17; FObs[3].W := 3; FObs[3].H := 3;  FObs[3].Kind := 0;
  FObs[4].X := 32; FObs[4].Y := 8;  FObs[4].W := 2; FObs[4].H := 2;  FObs[4].Kind := 1;
  FSx := 3;  FSy := 20;
  FEx := 35; FEy := 4;
  FBend := 2.0;
end;

function TLayaPipeForm.Blocked(const x, y: Integer): Boolean;
var
  i: Integer;
begin
  Result := (x < 0) or (y < 0) or (x >= GW) or (y >= GH);
  if Result then Exit;
  for i := 0 to NOBST - 1 do
    if (x >= FObs[i].X) and (x < FObs[i].X + FObs[i].W) and
       (y >= FObs[i].Y) and (y < FObs[i].Y + FObs[i].H) then
      begin
        Result := True;
        Exit;
      end;
end;

function TLayaPipeForm.GXp(const cx: Double): Integer;
begin
  Result := GX + Round(cx * CELL);
end;

function TLayaPipeForm.GYp(const cy: Double): Integer;
begin
  Result := GY + Round(cy * CELL);
end;

{ ---------------------------------------- Dijkstra carrying the direction --- }
// State = cell index * 8 + entry direction. The heap lives in unit-level
// variables so the 100 KB-class bookkeeping never lands on the stack.
type
  THeapArr = record
    Key: array[0..MAXSTATE * 4] of Double;
    Id: array[0..MAXSTATE * 4] of Integer;
    N: Integer;
  end;

var
  GH_: THeapArr;
  GDist: array[0..MAXSTATE - 1] of Double;
  GPrev: array[0..MAXSTATE - 1] of Integer;

procedure HPush(const k: Double; const id: Integer);
var
  i, p, ii: Integer;
  d: Double;
begin
  if GH_.N >= High(GH_.Key) then Exit;
  i := GH_.N;
  Inc(GH_.N);
  GH_.Key[i] := k;
  GH_.Id[i] := id;
  while i > 0 do
    begin
      p := (i - 1) div 2;
      if GH_.Key[p] <= GH_.Key[i] then Break;
      d := GH_.Key[p]; GH_.Key[p] := GH_.Key[i]; GH_.Key[i] := d;
      ii := GH_.Id[p]; GH_.Id[p] := GH_.Id[i]; GH_.Id[i] := ii;
      i := p;
    end;
end;

function HPop(out k: Double): Integer;
var
  i, l, r, s, ii: Integer;
  d: Double;
begin
  Result := GH_.Id[0];
  k := GH_.Key[0];
  Dec(GH_.N);
  GH_.Key[0] := GH_.Key[GH_.N];
  GH_.Id[0] := GH_.Id[GH_.N];
  i := 0;
  while True do
    begin
      l := i * 2 + 1; r := l + 1; s := i;
      if (l < GH_.N) and (GH_.Key[l] < GH_.Key[s]) then s := l;
      if (r < GH_.N) and (GH_.Key[r] < GH_.Key[s]) then s := r;
      if s = i then Break;
      d := GH_.Key[s]; GH_.Key[s] := GH_.Key[i]; GH_.Key[i] := d;
      ii := GH_.Id[s]; GH_.Id[s] := GH_.Id[i]; GH_.Id[i] := ii;
      i := s;
    end;
end;

procedure TLayaPipeForm.SolveRoute;
const
  DX: array[0..7] of Integer = (1, 1, 0, -1, -1, -1, 0, 1);
  DY: array[0..7] of Integer = (0, -1, -1, -1, 0, 1, 1, 1);
var
  st, dir, nd, nx, ny, i, j, sId, cellIdx, turn: Integer;
  step, costB, c, bestCost: Double;
  t0: Cardinal;
  cells: array of TPoint;
  k, nCells, dx1, dy1, dx2, dy2: Integer;
begin
  t0 := GetTickCount;
  for i := 0 to MAXSTATE - 1 do
    begin
      GDist[i] := INF;
      GPrev[i] := -1;
    end;
  GH_.N := 0;
  bestCost := INF;
  st := -1;

  for dir := 0 to 7 do
    begin
      nx := FSx + DX[dir]; ny := FSy + DY[dir];
      if Blocked(nx, ny) then Continue;
      sId := (FSy * GW + FSx) * 8 + dir;
      GDist[sId] := 0;
      HPush(0, sId);
    end;

  while GH_.N > 0 do
    begin
      st := HPop(c);
      if c > GDist[st] + 1E-9 then Continue;
      cellIdx := st div 8;
      dir := st mod 8;
      j := cellIdx div GW;
      i := cellIdx - j * GW;
      if (i = FEx) and (j = FEy) then
        begin
          bestCost := c;
          Break;
        end;
      for nd := 0 to 7 do
        begin
          nx := i + DX[nd]; ny := j + DY[nd];
          if Blocked(nx, ny) then Continue;
          if (Abs(DX[nd]) + Abs(DY[nd])) = 2 then
            if Blocked(i + DX[nd], j) or Blocked(i, j + DY[nd]) then Continue;   // no corner cutting
          turn := Abs(nd - dir);
          if turn > 4 then turn := 8 - turn;
          if (Abs(DX[nd]) = 1) and (Abs(DY[nd]) = 1) then step := 1.4142 else step := 1.0;
          costB := 1.0;
          if Blocked(nx + 1, ny) or Blocked(nx - 1, ny) or Blocked(nx, ny + 1) or Blocked(nx, ny - 1) then
            costB := 2.2;                     // hugging a wall costs more: keep service access
          c := GDist[st] + step * costB + FBend * (turn / 2);
          sId := (ny * GW + nx) * 8 + nd;
          if c < GDist[sId] - 1E-9 then
            begin
              GDist[sId] := c;
              GPrev[sId] := st;
              HPush(c, sId);
            end;
        end;
    end;

  FNoPath := (st < 0) or (bestCost = INF) or ((st div 8) <> (FEy * GW + FEx));
  FPathCost := bestCost;
  FSolveMs := GetTickCount - t0;
  if FNoPath then
    begin
      SetLength(FPath, 0);
      FPathLenM := 0;
      FPathBends := 0;
      Exit;
    end;

  // walk the parents back into a cell chain, then drop the collinear middles
  SetLength(cells, 0);
  k := st;
  while k >= 0 do
    begin
      cellIdx := k div 8;
      SetLength(cells, Length(cells) + 1);
      cells[High(cells)].X := cellIdx mod GW;
      cells[High(cells)].Y := cellIdx div GW;
      k := GPrev[k];
    end;
  for k := 0 to High(cells) div 2 do
    begin
      nx := cells[k].X; ny := cells[k].Y;
      cells[k] := cells[High(cells) - k];
      cells[High(cells) - k].X := nx;
      cells[High(cells) - k].Y := ny;
    end;
  nCells := Length(cells);
  SetLength(FPath, 0);
  for k := 0 to nCells - 1 do
    begin
      if (k = 0) or (k = nCells - 1) then
        begin
          SetLength(FPath, Length(FPath) + 1);
          FPath[High(FPath)] := cells[k];
        end
      else
        begin
          dx1 := cells[k].X - cells[k - 1].X; dy1 := cells[k].Y - cells[k - 1].Y;
          dx2 := cells[k + 1].X - cells[k].X; dy2 := cells[k + 1].Y - cells[k].Y;
          if (dx1 <> dx2) or (dy1 <> dy2) then
            begin
              SetLength(FPath, Length(FPath) + 1);
              FPath[High(FPath)] := cells[k];
            end;
        end;
    end;
  FPathLenM := 0;
  for k := 0 to High(FPath) - 1 do
    FPathLenM := FPathLenM + Sqrt(Sqr(FPath[k + 1].X - FPath[k].X) + Sqr(FPath[k + 1].Y - FPath[k].Y)) * CELLM;
  FPathBends := 0;
  for k := 1 to High(FPath) - 1 do
    FPathBends := FPathBends + 1;
end;

function TLayaPipeForm.LocalKey: string;
var
  straight: Double;
begin
  straight := Sqrt(Sqr(FEx - FSx) + Sqr(FEy - FSy)) * CELLM;
  if FNoPath then Result := 'reroute'
  else if FPathBends > 6 then Result := 'too_many_bends'
  else if FPathLenM > straight * 1.9 then Result := 'reroute'
  else Result := 'ok';
end;

function TLayaPipeForm.VerdictText: string;
var
  straight: Double;
begin
  straight := Sqrt(Sqr(FEx - FSx) + Sqr(FEy - FSy)) * CELLM;
  if FNoPath then
    Result := '通不过：障碍把机房切成两半，得改路由（绕到别的管廊）'
  else if FPathBends > 6 then
    Result := Format('%d 个弯、%.1f m（直线 %.1f m）→ 弯头太多，焊口和阻力都上去了', [Round(FPathBends), FPathLenM, straight])
  else if FPathLenM > straight * 1.9 then
    Result := Format('绕行 %.1f m，是直线的 %.1f 倍 → 换条路径或挪设备', [FPathLenM, FPathLenM / Max(straight, 0.1)])
  else
    Result := Format('%d 个弯、%.1f m（直线 %.1f m，多走 %.0f%%）→ 这条能施工',
      [Round(FPathBends), FPathLenM, straight, (FPathLenM / Max(straight, 0.1) - 1) * 100]);
end;

{ ------------------------------------------------------------------- draw --- }

procedure TLayaPipeForm.Render;
var
  i, x, y, w, h: Integer;
  lbl: string;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 10;
      Font.Color := CL_INK;
      TextOut(14, 8, '管线避让 · 拖障碍块和起终点，路径实时重算');
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(14, 26, Format('机房 %.1f × %.1f m，格子 %.0f mm；代价 = 长度 + 弯头当量 %.1f 格 + 贴墙加价',
        [GW * CELLM, GH * CELLM, CELLM * 1000, FBend]));

      // grid
      Brush.Color := TColor($00FBFCFD);
      FillRect(Rect(GX, GY, GX + GW * CELL, GY + GH * CELL));
      Pen.Color := CL_GRID;
      for i := 0 to GW do
        begin
          MoveTo(GX + i * CELL, GY);
          LineTo(GX + i * CELL, GY + GH * CELL);
        end;
      for i := 0 to GH do
        begin
          MoveTo(GX, GY + i * CELL);
          LineTo(GX + GW * CELL, GY + i * CELL);
        end;
      FramePx5(FChart.Canvas, Rect(GX, GY, GX + GW * CELL, GY + GH * CELL), TColor($0090949A), 1);

      // obstacles
      for i := 0 to NOBST - 1 do
        begin
          x := GXp(FObs[i].X); y := GYp(FObs[i].Y);
          w := FObs[i].W * CELL; h := FObs[i].H * CELL;
          case FObs[i].Kind of
            0: begin Brush.Color := TColor($00A0A4AC); lbl := '柱'; end;
            1: begin Brush.Color := TColor($00B0C0D0); lbl := '风管'; end;
          else
            begin Brush.Color := TColor($0090B090); lbl := '设备'; end;
          end;
          FillRect(Rect(x, y, x + w, y + h));
          FramePx5(FChart.Canvas, Rect(x, y, x + w, y + h), TColor($0070747C), 1);
          Brush.Color := clWhite;
          Font.Size := 7;
          Font.Color := clWhite;
          TextOut(x + 3, y + 2, lbl);
        end;

      // route: a wide dark pass with a lighter core, then the elbow cubes
      if Length(FPath) > 1 then
        begin
          Pen.Color := TColor($00B06020);
          Pen.Width := 5;
          for i := 0 to High(FPath) - 1 do
            begin
              MoveTo(GXp(FPath[i].X + 0.5), GYp(FPath[i].Y + 0.5));
              LineTo(GXp(FPath[i + 1].X + 0.5), GYp(FPath[i + 1].Y + 0.5));
            end;
          Pen.Color := TColor($00E0A060);
          Pen.Width := 2;
          for i := 0 to High(FPath) - 1 do
            begin
              MoveTo(GXp(FPath[i].X + 0.5), GYp(FPath[i].Y + 0.5));
              LineTo(GXp(FPath[i + 1].X + 0.5), GYp(FPath[i + 1].Y + 0.5));
            end;
          Pen.Width := 1;
          Brush.Color := TColor($00B06020);
          for i := 1 to High(FPath) - 1 do
            FillRect(Rect(GXp(FPath[i].X + 0.5) - 3, GYp(FPath[i].Y + 0.5) - 3,
                          GXp(FPath[i].X + 0.5) + 3, GYp(FPath[i].Y + 0.5) + 3));
        end;

      // start / end markers
      x := GXp(FSx + 0.5); y := GYp(FSy + 0.5);
      Brush.Color := CL_GOOD;
      Ellipse(x - 8, y - 8, x + 9, y + 9);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Style := [fsBold];
      Font.Color := clWhite;
      TextOut(x - 3, y - 6, 'S');
      x := GXp(FEx + 0.5); y := GYp(FEy + 0.5);
      Brush.Color := CL_BAD;
      Ellipse(x - 8, y - 8, x + 9, y + 9);
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Style := [fsBold];
      Font.Color := clWhite;
      TextOut(x - 3, y - 6, 'E');
      Font.Style := [];

      // no-path banner inside the grid
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_MUTE;
      if FNoPath then
        begin
          Font.Color := CL_BAD;
          Font.Style := [fsBold];
          TextOut(GX + 6, GY + GH * CELL - 18, '无可行路径：障碍已切断机房');
          Font.Style := [];
        end;

      // bottom summary
      FramePx5(FChart.Canvas, Rect(12, 384, PW - 12, 470), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 10;
      Font.Color := CL_INK;
      TextOut(22, 392, Format('管长 %.1f m   弯头 %d 个   直线 %.1f m   排队代价 %.1f   求解 %.0f ms',
        [FPathLenM, Round(FPathBends), Sqrt(Sqr(FEx - FSx) + Sqr(FEy - FSy)) * CELLM, FPathCost, FSolveMs]));
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(22, 414, Format('拖【柱/风管/设备】改机房布置，拖【S/E】改起终点；弯头当量 %.1f 格 ≈ 1 m 管长，贴墙格加价 2.2 倍留检修手位。', [FBend]));
      TextOut(22, 432, '算法：状态 = (格, 进入方向)，8 邻域 Dijkstra；斜走需两侧都不被挡，避免贴角穿缝。');
      TextOut(22, 450, Format('本机定论：%s', [VerdictText]));
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaPipeForm.UpdateKpi;
var
  straight: Double;
begin
  straight := Sqrt(Sqr(FEx - FSx) + Sqr(FEy - FSy)) * CELLM;
  if FNoPath then
    begin
      lblV1.Caption := '不通';
      lblV1.Font.Color := CL_BAD;
    end
  else
    begin
      lblV1.Caption := Format('%.1f m', [FPathLenM]);
      lblV1.Font.Color := CL_INK;
    end;
  lblV2.Caption := IntToStr(Round(FPathBends)) + ' 个';
  if FPathBends > 6 then lblV2.Font.Color := CL_BAD else lblV2.Font.Color := CL_INK;
  lblV3.Caption := Format('%.1f m', [straight]);
  if straight > 0.1 then
    lblV4.Caption := Format('+%.0f%%', [(FPathLenM / straight - 1) * 100])
  else
    lblV4.Caption := '—';
  lblV5.Caption := VerdictText;
  if LocalKey = 'ok' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaPipeForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, cx, cy: Integer;
begin
  if Button <> mbLeft then Exit;
  cx := (X - GX) div CELL;
  cy := (Y - GY) div CELL;
  if (X < GX) or (Y < GY) or (cx < 0) or (cy < 0) or (cx >= GW) or (cy >= GH) then Exit;
  // start and end win over the obstacles underneath
  if (Abs(cx - FSx) <= 1) and (Abs(cy - FSy) <= 1) then
    begin
      FDragKind := 1;
      Exit;
    end;
  if (Abs(cx - FEx) <= 1) and (Abs(cy - FEy) <= 1) then
    begin
      FDragKind := 2;
      Exit;
    end;
  for i := 0 to NOBST - 1 do
    if (cx >= FObs[i].X) and (cx < FObs[i].X + FObs[i].W) and
       (cy >= FObs[i].Y) and (cy < FObs[i].Y + FObs[i].H) then
      begin
        FDragKind := 3;
        FDragIdx := i;
        FOffX := cx - FObs[i].X;
        FOffY := cy - FObs[i].Y;
        Exit;
      end;
  FDragKind := 0;
end;

procedure TLayaPipeForm.ChartMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  cx, cy, nx, ny: Integer;
begin
  cx := (X - GX) div CELL;
  cy := (Y - GY) div CELL;
  if (FDragKind = 0) or (not (ssLeft in Shift)) then
    begin
      if (X >= GX) and (X < GX + GW * CELL) and (Y >= GY) and (Y < GY + GH * CELL) then
        imgBoard.Cursor := crHandPoint;
      Exit;
    end;
  nx := Max(0, Min(GW - 1, cx));
  ny := Max(0, Min(GH - 1, cy));
  if FDragKind = 1 then
    begin
      if Blocked(nx, ny) then Exit;
      FSx := nx; FSy := ny;
    end
  else if FDragKind = 2 then
    begin
      if Blocked(nx, ny) then Exit;
      FEx := nx; FEy := ny;
    end
  else if FDragKind = 3 then
    begin
      FObs[FDragIdx].X := Max(0, Min(GW - FObs[FDragIdx].W, nx - FOffX));
      FObs[FDragIdx].Y := Max(0, Min(GH - FObs[FDragIdx].H, ny - FOffY));
    end;
  SolveRoute;
  Render;
  UpdateKpi;
end;

procedure TLayaPipeForm.ChartMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDragKind = 0 then Exit;
  FDragKind := 0;
  LogLine(Format('drag       : S(%d,%d)→E(%d,%d) 管长 %.1f m，弯头 %d，代价 %.1f → %s',
    [FSx, FSy, FEx, FEy, FPathLenM, Round(FPathBends), FPathCost, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaPipeForm.btnBend0Click(Sender: TObject);
begin
  FBend := 0; SolveRoute; Render; UpdateKpi;
  lblAdvice.Caption := '弯头不计价：只求最短，路径会钻缝隙、拐很多弯。';
  LogLine('bend cost  : 0（只看长度）');
end;

procedure TLayaPipeForm.btnBend2Click(Sender: TObject);
begin
  FBend := 2; SolveRoute; Render; UpdateKpi;
  lblAdvice.Caption := '弯头 1 个 ≈ 1 m 管长：一般机房的做法。';
  LogLine('bend cost  : 2（1 个弯 ≈ 1 m）');
end;

procedure TLayaPipeForm.btnBend6Click(Sender: TObject);
begin
  FBend := 6; SolveRoute; Render; UpdateKpi;
  lblAdvice.Caption := '弯头 1 个 ≈ 3 m 管长：高压/大管径，宁可绕远也少拐弯。';
  LogLine('bend cost  : 6（1 个弯 ≈ 3 m）');
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaPipeForm.AttachService;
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

procedure TLayaPipeForm.AttachWork;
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
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaPipeForm.AttachDone;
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
      lblService.Caption := '服务：连接失败';
      LogLine('attach fail');
    end;
end;

procedure TLayaPipeForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaPipeForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  straight: Double;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;
  straight := Sqrt(Sqr(FEx - FSx) + Sqr(FEy - FSy)) * CELLM;
  state := Format(
    'Mechanical pipe routing in a plant room, grid %.0f by %.0f cells, cell size %.0f millimetres. ' +
    'Route from cell %d,%d to cell %d,%d. Five obstacles: three columns, two air ducts, one equipment block. ' +
    'Bend penalty %.1f cells per ninety degrees. Result: length %.1f metres, straight line %.1f metres, ' +
    '%d bends, total cost %.1f. Question: accept this route, reroute it, or is it unusable due to too many bends?',
    [GW * 1.0, GH * 1.0, CELLM * 1000, FSx, FSy, FEx, FEy, FBend, FPathLenM, straight,
     Round(FPathBends), FPathCost]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the routing.');
  LayaChoiceOption(FQuestions.O['disposition'], 'ok', 'Accept this route');
  LayaChoiceOption(FQuestions.O['disposition'], 'reroute', 'Reroute, the detour is too long');
  LayaChoiceOption(FQuestions.O['disposition'], 'too_many_bends', 'Too many elbows, redesign');

  LogLine(Format('advice     : local=%s（%.1f m / %d 弯）', [LocalKey, FPathLenM, Round(FPathBends)]));
  lblAdvice.Caption := '（laya 正在看这条路由…）';
  TLayaBusy.Show(Self, '正在评路由…', '模型看管长、弯头与绕行比例');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaPipeForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaPipeForm.AdviceDone;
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
        end;
    end;
  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '不一致 → 以弯头数与绕行倍数为准。';
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaPipeForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('start|%d,%d', [FSx, FSy]));
    sl.Add(Format('end|%d,%d', [FEx, FEy]));
    sl.Add(Format('bend_penalty|%.1f', [FBend]));
    sl.Add(Format('length_m|%.2f', [FPathLenM]));
    sl.Add(Format('bends|%d', [Round(FPathBends)]));
    sl.Add(Format('straight_m|%.2f', [Sqrt(Sqr(FEx - FSx) + Sqr(FEy - FSy)) * CELLM]));
    sl.Add(Format('cost|%.1f', [FPathCost]));
    sl.Add(Format('solve_ms|%.0f', [FSolveMs]));
    sl.Add(Format('no_path|%s', [BoolToStr(FNoPath, True)]));
    for i := 0 to NOBST - 1 do
      sl.Add(Format('obstacle%d|%d,%d,%d,%d,k%d', [i, FObs[i].X, FObs[i].Y, FObs[i].W, FObs[i].H, FObs[i].Kind]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaPipeForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaPipeForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPipeForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        SolveRoute;
        Render;
        UpdateKpi;
        LogLine(Format('selftest   : S(%d,%d)→E(%d,%d) 管长 %.1f m / 弯头 %d / 代价 %.1f / %.0f ms → %s',
          [FSx, FSy, FEx, FEy, FPathLenM, Round(FPathBends), FPathCost, FSolveMs, LocalKey]));
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ ------------------------------------------------------------------- form --- }

procedure TLayaPipeForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FDragKind := 0;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  ResetScene;
  SolveRoute;

  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  FLog.Write_(Format('grid       : %d x %d cells, cell %.0f mm', [GW, GH, CELLM * 1000]));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : S(%d,%d)→E(%d,%d)，弯头当量 %.1f → %.1f m / %d 弯 → %s',
    [FSx, FSy, FEx, FEy, FBend, FPathLenM, Round(FPathBends), LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPipeForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaPipeForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaPipeForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaPipeForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
