unit Laya_PipeRoute_Frm;
// ============================================================================
//  _227_Laya_PipeRoute - 机电管线综合：拖柱子/风管/设备，路径实时重算
//
//  Why this demo exists: 机房、管廊里真正贵的不是管子，是弯头和返工。柱子挪 200 mm，
//  一条冷却水管就可能从 4 个弯变成 9 个弯，还多出两个焊口。这里把"按网格绕障 +
//  弯头计价"做成一屏：拖障碍块和起终点，Dijkstra 带方向状态重算，弯头数、
//  总长、比理论直线多走多少同时出来。
//
//  Command line: -selftest  自动跑一遍、截图、退出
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
  GW = 38; GH = 24;            // 网格
  CELL = 13;                   // 每格像素
  GX = 30; GY = 58;            // 网格原点
  CELLM = 0.25;                // 一格 0.25 m
  NOBST = 5;
  MAXSTATE = GW * GH * 8;
  COST_LIN = 0.0;
  INF = 1E18;

type
  TObst = record
    X, Y, W, H: Integer;      // 以格为单位
    Kind: Integer;            // 0 柱 1 风管 2 设备
  end;

  TLayaPipeForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnBend0Click(Sender: TObject);
    procedure btnBend2Click(Sender: TObject);
    procedure btnBend6Click(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FObs: array[0..NOBST - 1] of TObst;
    FSx, FSy, FEx, FEy: Integer;        // 起点/终点（格）
    FBend: Double;                       // 弯头代价（格当量）
    FPath: array of TPoint;              // 折点（格坐标）
    FPathLenM, FPathBends, FPathCost, FSolveMs: Double;
    FNoPath: Boolean;
    FDragKind, FDragIdx, FOffX, FOffY: Integer;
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
    FLayaPick: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnBend0, btnBend2, btnBend6, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure ResetScene;
    procedure SolveRoute;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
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

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E8EAEE;

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ----------------------------------------------------------------- 场景 --- }

procedure TLayaPipeForm.ResetScene;
begin
  // 柱 900×900（3.6 格）、风管、两组设备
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
      Exit(True);
end;

function TLayaPipeForm.GXp(const cx: Double): Integer;
begin
  Result := GX + Round(cx * CELL);
end;

function TLayaPipeForm.GYp(const cy: Double): Integer;
begin
  Result := GY + Round(cy * CELL);
end;

{ ------------------------------------------------- 带方向状态的 Dijkstra --- }
//  状态 = 格索引 × 8 + 进入方向；堆用全局数组，避免 100 KB 级记录压栈。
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
  i, p: Integer;
  d: Double;
  ii: Integer;
begin
  if GH_.N >= High(GH_.Key) then Exit;
  i := GH_.N; Inc(GH_.N);
  GH_.Key[i] := k; GH_.Id[i] := id;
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
  i, l, r, s: Integer;
  d: Double;
  ii: Integer;
begin
  Result := GH_.Id[0]; k := GH_.Key[0];
  Dec(GH_.N);
  GH_.Key[0] := GH_.Key[GH_.N]; GH_.Id[0] := GH_.Id[GH_.N];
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
  k, nCells: Integer;
  dx1, dy1, dx2, dy2: Integer;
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
            if Blocked(i + DX[nd], j) or Blocked(i, j + DY[nd]) then Continue;   // 不许贴角穿缝
          turn := Abs(nd - dir);
          if turn > 4 then turn := 8 - turn;
          if (Abs(DX[nd]) = 1) and (Abs(DY[nd]) = 1) then step := 1.4142 else step := 1.0;
          costB := 1.0;
          if Blocked(nx + 1, ny) or Blocked(nx - 1, ny) or Blocked(nx, ny + 1) or Blocked(nx, ny - 1) then
            costB := 2.2;                       // 贴墙走加价，留检修手位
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

  // 回溯成格链，再压掉共线的中间点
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
    Result := Format('%d 个弯、%.1f m（直线 %.1f m，多走 %.0f%%）→ 这条能施工', [Round(FPathBends), FPathLenM, straight, (FPathLenM / Max(straight, 0.1) - 1) * 100]);
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaPipeForm.Render;
var
  i, x, y, w, h: Integer;
  p: TPoint;
  lbl: string;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '管线避让 · 拖障碍块和起终点，路径实时重算');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 26, Format('机房 %.1f × %.1f m，格子 %.0f mm；代价 = 长度 + 弯头当量 %.1f 格 + 贴墙加价', [GW * CELLM, GH * CELLM, CELLM * 1000, FBend]));

      // 网格
      Brush.Color := $00FBFCFD;
      FillRect(Rect(GX, GY, GX + GW * CELL, GY + GH * CELL));
      Pen.Color := CL_GRID;
      for i := 0 to GW do
        begin
          MoveTo(GX + i * CELL, GY); LineTo(GX + i * CELL, GY + GH * CELL);
        end;
      for i := 0 to GH do
        begin
          MoveTo(GX, GY + i * CELL); LineTo(GX + GW * CELL, GY + i * CELL);
        end;
      FramePx5(FChart.Canvas, Rect(GX, GY, GX + GW * CELL, GY + GH * CELL), $0090949A, 1);

      // 障碍
      for i := 0 to NOBST - 1 do
        begin
          x := GXp(FObs[i].X); y := GYp(FObs[i].Y);
          w := FObs[i].W * CELL; h := FObs[i].H * CELL;
          case FObs[i].Kind of
            0: begin Brush.Color := $00A0A4AC; lbl := '柱'; end;
            1: begin Brush.Color := $00B0C0D0; lbl := '风管'; end;
          else  begin Brush.Color := $0090B090; lbl := '设备'; end;
          end;
          FillRect(Rect(x, y, x + w, y + h));
          FramePx5(FChart.Canvas, Rect(x, y, x + w, y + h), $0070747C, 1);
          Brush.Color := clWhite; Font.Size := 7; Font.Color := clWhite;
          TextOut(x + 3, y + 2, lbl);
        end;

      // 路径
      if Length(FPath) > 1 then
        begin
          Pen.Color := $00B06020; Pen.Width := 5;
          for i := 0 to High(FPath) - 1 do
            begin
              MoveTo(GXp(FPath[i].X + 0.5), GYp(FPath[i].Y + 0.5));
              LineTo(GXp(FPath[i + 1].X + 0.5), GYp(FPath[i + 1].Y + 0.5));
            end;
          Pen.Color := $00E0A060; Pen.Width := 2;
          for i := 0 to High(FPath) - 1 do
            begin
              MoveTo(GXp(FPath[i].X + 0.5), GYp(FPath[i].Y + 0.5));
              LineTo(GXp(FPath[i + 1].X + 0.5), GYp(FPath[i + 1].Y + 0.5));
            end;
          Pen.Width := 1;
          // 弯头小方块
          Brush.Color := $00B06020;
          for i := 1 to High(FPath) - 1 do
            FillRect(Rect(GXp(FPath[i].X + 0.5) - 3, GYp(FPath[i].Y + 0.5) - 3,
                          GXp(FPath[i].X + 0.5) + 3, GYp(FPath[i].Y + 0.5) + 3));
        end;

      // 起终点
      x := GXp(FSx + 0.5); y := GYp(FSy + 0.5);
      Brush.Color := CL_GOOD;
      Ellipse(x - 8, y - 8, x + 9, y + 9);
      Brush.Color := clWhite; Font.Size := 8; Font.Style := [fsBold]; Font.Color := clWhite;
      TextOut(x - 3, y - 6, 'S');
      x := GXp(FEx + 0.5); y := GYp(FEy + 0.5);
      Brush.Color := CL_BAD;
      Ellipse(x - 8, y - 8, x + 9, y + 9);
      Brush.Color := clWhite; Font.Size := 8; Font.Style := [fsBold]; Font.Color := clWhite;
      TextOut(x - 3, y - 6, 'E');
      Font.Style := [];

      // 状态条
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_MUTE;
      if FNoPath then
        begin
          Font.Color := CL_BAD; Font.Style := [fsBold];
          TextOut(GX + 6, GY + GH * CELL - 18, '无可行路径：障碍已切断机房');
          Font.Style := [];
        end;

      // 底部
      FramePx5(FChart.Canvas, Rect(12, 384, PW - 12, 4 * 0 + 470), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 10; Font.Color := CL_INK;
      TextOut(22, 392, Format('管长 %.1f m   弯头 %d 个   直线 %.1f m   排队代价 %.1f   求解 %.0f ms',
        [FPathLenM, Round(FPathBends), Sqrt(Sqr(FEx - FSx) + Sqr(FEy - FSy)) * CELLM, FPathCost, FSolveMs]));
      Font.Size := 8; Font.Color := CL_MUTE;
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

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaPipeForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, cx, cy: Integer;
begin
  if Button <> mbLeft then Exit;
  cx := (X - GX) div CELL;
  cy := (Y - GY) div CELL;
  if (X < GX) or (Y < GY) or (cx < 0) or (cy < 0) or (cx >= GW) or (cy >= GH) then Exit;
  // 先判起终点
  if (Abs(cx - FSx) <= 1) and (Abs(cy - FSy) <= 1) then begin FDragKind := 1; Exit; end;
  if (Abs(cx - FEx) <= 1) and (Abs(cy - FEy) <= 1) then begin FDragKind := 2; Exit; end;
  for i := 0 to NOBST - 1 do
    if (cx >= FObs[i].X) and (cx < FObs[i].X + FObs[i].W) and
       (cy >= FObs[i].Y) and (cy < FObs[i].Y + FObs[i].H) then
      begin
        FDragKind := 3; FDragIdx := i;
        FOffX := cx - FObs[i].X; FOffY := cy - FObs[i].Y;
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
  Render; UpdateKpi;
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

{ --------------------------------------------------------------- service --- }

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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '不一致 → 以弯头数与绕行倍数为准。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaPipeForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaPipeForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPipeForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        SolveRoute; Render; UpdateKpi;
        LogLine(Format('selftest   : S(%d,%d)→E(%d,%d) 管长 %.1f m / 弯头 %d / 代价 %.1f / %.0f ms → %s',
          [FSx, FSy, FEx, FEy, FPathLenM, Round(FPathBends), FPathCost, FSolveMs, LocalKey]));
        Update; Application.ProcessMessages; Sleep(120); Update;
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

procedure TLayaPipeForm.BuildUi;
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
      Caption := '管线避让 · 拖机房布置看路由';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1010; Height := 20; AutoSize := False;
      Caption := '用途：机房/管廊里管子贵在弯头和焊口，不在长度。柱子挪 200 mm，一条冷却水管可能从 4 弯变 9 弯——先在图上把这件事看清楚。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1010; Height := 20; AutoSize := False;
      Caption := '操作路径：① 拖动灰色柱、蓝色风管、绿色设备块 → ② 拖 S/E 改起终点 → ③ 换【弯头计价 0/2/6】看路径怎么变 → ④ 让 laya 判这条能不能施工';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1020; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1010; Height := 22; AutoSize := False;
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
      Caption := '机房平面与路由'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
      OnMouseDown := ChartMouseDown;
      OnMouseMove := ChartMouseMove;
      OnMouseUp := ChartMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 10; Caption := '管长'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 10; Caption := '弯头（>6 报警）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '直线距离'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 62; Caption := '绕行比例'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 110; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 282; Height := 56; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnBend0 := TButton.Create(Self);
  with btnBend0 do begin Parent := pnlRight; Left := 16; Top := 194; Width := 88; Height := 26; Caption := '弯头 0'; OnClick := btnBend0Click; Font.Size := 9; end;
  btnBend2 := TButton.Create(Self);
  with btnBend2 do begin Parent := pnlRight; Left := 108; Top := 194; Width := 88; Height := 26; Caption := '弯头 2'; OnClick := btnBend2Click; Font.Size := 9; end;
  btnBend6 := TButton.Create(Self);
  with btnBend6 do begin Parent := pnlRight; Left := 200; Top := 194; Width := 88; Height := 26; Caption := '弯头 6'; OnClick := btnBend6Click; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 228; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 228; Width := 132; Height := 28; Caption := '让 laya 判路由'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 262; Width := 282; Height := 64; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，"能不能施工"由弯头和绕行倍数定）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 336; Width := 282; Height := 180; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：机房 9.5 × 6.0 m，网格 0.25 m。障碍 5 个（柱 3.6×3.6 m、风管、设备块）。' +
        '路径 = 带方向状态的 Dijkstra：状态 (格, 进入方向)，8 邻域，直行 1 格，斜走 1.41 格；' +
        '转弯代价 = 弯头当量 × (转角/90°)。贴墙格加价 2.2 倍，留检修手位。斜走要求两侧格都不被占，避免贴角穿缝。' +
        '判据：弯头 ≤6 且管长 ≤ 直线 ×1.9 才算能施工。';
    end;
end;

procedure TLayaPipeForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaPipeForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaPipeForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FDragKind := 0;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '管线避让 · 拖机房布置看路由（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  ResetScene;
  SolveRoute;

  BuildUi;
  Render; UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));
  FLog.Write_(Format('grid       : %d x %d cells, cell %.0f mm', [GW, GH, CELLM * 1000]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : S(%d,%d)→E(%d,%d)，弯头当量 %.1f → %.1f m / %d 弯 → %s',
    [FSx, FSy, FEx, FEy, FBend, FPathLenM, Round(FPathBends), LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPipeForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaPipeForm.FormDestroy(Sender: TObject);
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
