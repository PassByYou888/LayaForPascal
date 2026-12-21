unit Laya.Canvas2D;
// ============================================================================
//  Laya.Canvas2D - 纹理与波形的小工具（只画，不算）
//
//  Ported to the Q:\LayaPascal_Demo tree: the original lived in
//  S:\LayaPascal_Demo\Common and pulled in Vcl.Graphics, which does not exist
//  under FPC. Only the uses clause changed - the painters already talk to a
//  plain TCanvas, which LCL provides with the same methods.
//
//  X:\laya 只管协议与推理，像素活留在这儿。
//  211 用 C2Weave / C2Grain 画布面，212 用 C2Wave 画 A 扫，
//  213 用 C2InkDot 逐像素算半色调网点（四块版叠印）。
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Types, Math,
  Graphics;

// 热力色：0..1 -> 深蓝-青-绿-黄-红
function C2Heat(T: Double): TColor;
// 把两色按 T 混合（T=0 取 A）
function C2Mix(A, B: TColor; T: Double): TColor;

// 斜纹布面：APitch 为线距，ADiag 为斜率（1=45°）
procedure C2Weave(DC: TCanvas; const R: TRect; APitch, ADiag: Integer;
  ABase, ALineColor: TColor);
// 细颗粒（用固定种子，保证每次一样）
procedure C2Grain(DC: TCanvas; const R: TRect; ADensity: Integer;
  AColor: TColor; ASeed: Integer);
// 折线波形：Amp 里每个值 -1..1，R 为绘图区
procedure C2Wave(DC: TCanvas; const R: TRect; const Amp: array of Double;
  AInk: TColor; AWidth: Integer = 1);
// 网点判定：像素 (X,Y) 是否落在该角度/网距的网点内
function C2InkDot(X, Y: Double; ACell, AAngleDeg, ADot: Double;
  APhaseX, APhaseY: Double): Boolean;
// 同上，但 sin/cos 由调用方预先算好（逐像素循环时快很多）
function C2InkDotCS(X, Y: Double; ACell, ASin, ACos, ADot: Double;
  APhaseX, APhaseY: Double): Boolean;
// 角点十字规线（印刷套准用）
procedure C2RegisterMark(DC: TCanvas; CX, CY, ASize: Integer; AInk: TColor);
// 网格
procedure C2Grid(DC: TCanvas; const R: TRect; AStep: Integer; AColor: TColor);

implementation

function C2Mix(A, B: TColor; T: Double): TColor;
var
  ca, cb: Integer;
  ra, ga, ba, rb, gb, bb: Integer;
begin
  if T < 0 then T := 0;
  if T > 1 then T := 1;
  ca := ColorToRGB(A);
  cb := ColorToRGB(B);
  ra := ca and $FF;     ga := (ca shr 8) and $FF;  ba := (ca shr 16) and $FF;
  rb := cb and $FF;     gb := (cb shr 8) and $FF;  bb := (cb shr 16) and $FF;
  Result := TColor(Round(ra + (rb - ra) * T) or
                   (Round(ga + (gb - ga) * T) shl 8) or
                   (Round(ba + (bb - ba) * T) shl 16));
end;

function C2Heat(T: Double): TColor;
begin
  if T < 0 then T := 0;
  if T > 1 then T := 1;
  if T < 0.25 then
    Result := C2Mix(TColor($00A05010), TColor($00C0C020), T / 0.25)   // 蓝 -> 青
  else if T < 0.5 then
    Result := C2Mix(TColor($00C0C020), TColor($0040B040), (T - 0.25) / 0.25)  // 青 -> 绿
  else if T < 0.75 then
    Result := C2Mix(TColor($0040B040), TColor($0030C0E0), (T - 0.5) / 0.25)   // 绿 -> 黄
  else
    Result := C2Mix(TColor($0030C0E0), TColor($002020D0), (T - 0.75) / 0.25); // 黄 -> 红
end;

procedure C2Weave(DC: TCanvas; const R: TRect; APitch, ADiag: Integer;
  ABase, ALineColor: TColor);
var
  c, x0, x1, y0, y1: Integer;
begin
  DC.Brush.Color := ABase;
  DC.Brush.Style := bsSolid;
  DC.FillRect(R);
  DC.Pen.Color := ALineColor;
  DC.Pen.Width := 1;
  if APitch < 1 then APitch := 1;
  // 45° 斜纹：同一条线上 x+y 为常数（ADiag 控制斜率，1 = 45°）
  c := R.Left + R.Top;
  while c <= R.Right + R.Bottom do
    begin
      x0 := Max(R.Left, c - R.Bottom);
      x1 := Min(R.Right, c - R.Top);
      if x1 > x0 then
        begin
          y0 := c - x0;
          y1 := c - x1;
          DC.MoveTo(x0, y0);
          DC.LineTo(x1, y1);
        end;
      Inc(c, APitch);
    end;
end;

procedure C2Grain(DC: TCanvas; const R: TRect; ADensity: Integer;
  AColor: TColor; ASeed: Integer);
var
  i, n: Integer;
  st: array[0..2] of Integer;
begin
  RandSeed := ASeed;
  n := ADensity * (R.Right - R.Left) * (R.Bottom - R.Top) div 100000;
  DC.Pen.Color := AColor;
  for i := 0 to n - 1 do
    begin
      st[0] := Random(R.Right - R.Left) + R.Left;
      st[1] := Random(R.Bottom - R.Top) + R.Top;
      DC.Pixels[st[0], st[1]] := AColor;
    end;
end;

procedure C2Wave(DC: TCanvas; const R: TRect; const Amp: array of Double;
  AInk: TColor; AWidth: Integer);
var
  i, n, x0, y0, x1, y1, mid, half: Integer;
begin
  n := Length(Amp);
  if n < 2 then Exit;
  mid := (R.Top + R.Bottom) div 2 - 12;
  half := (R.Bottom - R.Top) div 2 - 12;
  if half < 4 then half := 4;
  DC.Pen.Color := AInk;
  DC.Pen.Width := AWidth;
  x0 := R.Left;
  y0 := mid - Round(Amp[0] * half);
  for i := 1 to n - 1 do
    begin
      x1 := R.Left + Round((R.Right - R.Left) * i / (n - 1));
      y1 := mid - Round(Amp[i] * half);
      DC.MoveTo(x0, y0);
      DC.LineTo(x1, y1);
      x0 := x1;
      y0 := y1;
    end;
  DC.Pen.Width := 1;
end;

function C2InkDot(X, Y: Double; ACell, AAngleDeg, ADot: Double;
  APhaseX, APhaseY: Double): Boolean;
var
  a: Double;
begin
  a := AAngleDeg * Pi / 180;
  Result := C2InkDotCS(X, Y, ACell, Sin(a), Cos(a), ADot, APhaseX, APhaseY);
end;

function C2InkDotCS(X, Y: Double; ACell, ASin, ACos, ADot: Double;
  APhaseX, APhaseY: Double): Boolean;
var
  u, v, du, dv, r: Double;
begin
  if ACell < 0.5 then ACell := 0.5;
  u := (X + APhaseX) * ACos + (Y + APhaseY) * ASin;
  v := -(X + APhaseX) * ASin + (Y + APhaseY) * ACos;
  u := u - Floor(u / ACell) * ACell - ACell / 2;
  v := v - Floor(v / ACell) * ACell - ACell / 2;
  du := u; dv := v;
  r := ACell * 0.52 * Sqrt(Max(0.0, Min(1.0, ADot)));
  Result := (du * du + dv * dv) <= r * r;
end;

procedure C2RegisterMark(DC: TCanvas; CX, CY, ASize: Integer; AInk: TColor);
begin
  DC.Pen.Color := AInk;
  DC.Pen.Width := 1;
  DC.Brush.Style := bsClear;
  DC.Ellipse(CX - ASize div 2, CY - ASize div 2, CX + ASize div 2, CY + ASize div 2);
  DC.MoveTo(CX - ASize, CY);
  DC.LineTo(CX + ASize, CY);
  DC.MoveTo(CX, CY - ASize);
  DC.LineTo(CX, CY + ASize);
  DC.Brush.Style := bsSolid;
end;

procedure C2Grid(DC: TCanvas; const R: TRect; AStep: Integer; AColor: TColor);
var
  x, y: Integer;
begin
  DC.Pen.Color := AColor;
  DC.Pen.Width := 1;
  x := R.Left;
  while x <= R.Right do
    begin
      DC.MoveTo(x, R.Top);
      DC.LineTo(x, R.Bottom);
      Inc(x, AStep);
    end;
  y := R.Top;
  while y <= R.Bottom do
    begin
      DC.MoveTo(R.Left, y);
      DC.LineTo(R.Right, y);
      Inc(y, AStep);
    end;
end;

end.
