unit Laya.Visual;
// ============================================================================
//  Laya.Visual - shared painting helpers for the demo windows
//
//  Presentation only: no model calls, no statistics. Kept with the demos on
//  purpose - X:\laya stays about protocol and inference, the pretty part lives
//  with the demos.
//
//  Ported to Lazarus/LCL: the original imported Winapi.Windows and
//  Vcl.Graphics; FPC has neither, and nothing here really needed the Windows
//  unit. Every painter targets a plain TCanvas, so the drawing code is
//  unchanged - LCL's TCanvas carries the same FillRect / TextOut / RoundRect /
//  Polygon methods the VCL one did.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Types, Math,
  Graphics;

const
  LV_BG     = TColor($00F6F7F9);
  LV_CARD   = TColor(clWhite);
  LV_INK    = TColor($002B2B2B);
  LV_MUTE   = TColor($00808080);
  LV_LINE   = TColor($00DCDCDC);
  LV_ACCENT = TColor($00C07020);
  LV_BAD    = TColor($002020D0);
  LV_GOOD   = TColor($00407A3C);
  LV_WARN   = TColor($003070E8);

function LVBlend(A, B: TColor; T: Double): TColor;
function LVDark(AColor: TColor; Factor: Double): TColor;
function LVLight(AColor: TColor; Factor: Double): TColor;

procedure LVFillGradient(DC: TCanvas; const R: TRect; AFrom, ATo: TColor;
  Vertical: Boolean = True);
procedure LVCard(DC: TCanvas; const R: TRect; AFill, ALine: TColor;
  Radius: Integer = 8);
procedure LVChip(DC: TCanvas; X, Y: Integer; const AText: string;
  AFill, AInk: TColor; AFontSize: Integer = 8);
procedure LVDashedH(DC: TCanvas; X1, X2, Y: Integer; AColor: TColor);
procedure LVDashedV(DC: TCanvas; X, Y1, Y2: Integer; AColor: TColor);
procedure LVArrow(DC: TCanvas; X1, Y1, X2, Y2: Integer; AColor: TColor;
  AWidth: Integer = 1; AHead: Integer = 7);
procedure LVText(DC: TCanvas; X, Y: Integer; const AText: string; AColor: TColor;
  ASize: Integer = 9; ABold: Boolean = False);
procedure LVTextRight(DC: TCanvas; XRight, Y: Integer; const AText: string;
  AColor: TColor; ASize: Integer = 9; ABold: Boolean = False);
procedure LVTextCenter(DC: TCanvas; CX, Y: Integer; const AText: string;
  AColor: TColor; ASize: Integer = 9; ABold: Boolean = False);
function LVTextWidth(DC: TCanvas; const AText: string): Integer;

implementation

function LVBlend(A, B: TColor; T: Double): TColor;
var
  ca, cb, ra, ga, ba, rb, gb, bb: Integer;
begin
  if T < 0 then T := 0;
  if T > 1 then T := 1;
  ca := ColorToRGB(A);
  cb := ColorToRGB(B);
  ra := ca and $FF;       ga := (ca shr 8) and $FF;   ba := (ca shr 16) and $FF;
  rb := cb and $FF;       gb := (cb shr 8) and $FF;   bb := (cb shr 16) and $FF;
  Result := TColor(Round(ra + (rb - ra) * T) or
                   (Round(ga + (gb - ga) * T) shl 8) or
                   (Round(ba + (bb - ba) * T) shl 16));
end;

function LVDark(AColor: TColor; Factor: Double): TColor;
begin
  Result := LVBlend(AColor, clBlack, Factor);
end;

function LVLight(AColor: TColor; Factor: Double): TColor;
begin
  Result := LVBlend(AColor, clWhite, Factor);
end;

procedure LVFillGradient(DC: TCanvas; const R: TRect; AFrom, ATo: TColor;
  Vertical: Boolean);
var
  i, n: Integer;
begin
  DC.Brush.Style := bsSolid;
  if Vertical then
    begin
      n := R.Bottom - R.Top;
      if n <= 0 then Exit;
      for i := 0 to n - 1 do
        begin
          DC.Brush.Color := LVBlend(AFrom, ATo, i / n);
          DC.FillRect(Rect(R.Left, R.Top + i, R.Right, R.Top + i + 1));
        end;
    end
  else
    begin
      n := R.Right - R.Left;
      if n <= 0 then Exit;
      for i := 0 to n - 1 do
        begin
          DC.Brush.Color := LVBlend(AFrom, ATo, i / n);
          DC.FillRect(Rect(R.Left + i, R.Top, R.Left + i + 1, R.Bottom));
        end;
    end;
  DC.Brush.Color := clWhite;
end;

procedure LVCard(DC: TCanvas; const R: TRect; AFill, ALine: TColor; Radius: Integer);
begin
  DC.Brush.Color := AFill;
  DC.Brush.Style := bsSolid;
  DC.Pen.Color := ALine;
  DC.Pen.Width := 1;
  if Radius > 0 then
    DC.RoundRect(R.Left, R.Top, R.Right, R.Bottom, Radius, Radius)
  else
    DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
end;

function LVTextWidth(DC: TCanvas; const AText: string): Integer;
begin
  Result := DC.TextWidth(AText);
end;

procedure LVChip(DC: TCanvas; X, Y: Integer; const AText: string;
  AFill, AInk: TColor; AFontSize: Integer);
var
  w, h: Integer;
begin
  DC.Font.Name := 'Microsoft YaHei UI';
  DC.Font.Size := AFontSize;
  DC.Font.Style := [];
  w := DC.TextWidth(AText) + 14;
  h := DC.TextHeight('国') + 4;
  DC.Brush.Color := AFill;
  DC.Brush.Style := bsSolid;
  DC.Pen.Color := LVLight(AFill, 0.35);
  DC.RoundRect(X, Y, X + w, Y + h, h, h);
  DC.Font.Color := AInk;
  DC.Brush.Style := bsClear;
  DC.TextOut(X + 7, Y + 2, AText);
  DC.Brush.Style := bsSolid;
end;

procedure LVDashedH(DC: TCanvas; X1, X2, Y: Integer; AColor: TColor);
begin
  DC.Pen.Color := AColor;
  DC.Pen.Style := psDot;
  DC.MoveTo(X1, Y);
  DC.LineTo(X2, Y);
  DC.Pen.Style := psSolid;
end;

procedure LVDashedV(DC: TCanvas; X, Y1, Y2: Integer; AColor: TColor);
begin
  DC.Pen.Color := AColor;
  DC.Pen.Style := psDot;
  DC.MoveTo(X, Y1);
  DC.LineTo(X, Y2);
  DC.Pen.Style := psSolid;
end;

procedure LVArrow(DC: TCanvas; X1, Y1, X2, Y2: Integer; AColor: TColor;
  AWidth, AHead: Integer);
var
  dx, dy, len, nx, ny, px, py: Double;
  Pts: array[0..2] of TPoint;
begin
  DC.Pen.Color := AColor;
  DC.Pen.Width := AWidth;
  DC.MoveTo(X1, Y1);
  DC.LineTo(X2, Y2);
  dx := X2 - X1; dy := Y2 - Y1;
  len := Sqrt(dx * dx + dy * dy);
  if len < 1 then Exit;
  nx := dx / len; ny := dy / len;
  px := -ny; py := nx;
  DC.Brush.Color := AColor;
  DC.Brush.Style := bsSolid;
  Pts[0] := Point(X2, Y2);
  Pts[1] := Point(Round(X2 - nx * AHead + px * AHead * 0.45),
                 Round(Y2 - ny * AHead + py * AHead * 0.45));
  Pts[2] := Point(Round(X2 - nx * AHead - px * AHead * 0.45),
                 Round(Y2 - ny * AHead - py * AHead * 0.45));
  DC.Polygon(Pts);
  DC.Pen.Width := 1;
end;

procedure LVText(DC: TCanvas; X, Y: Integer; const AText: string; AColor: TColor;
  ASize: Integer; ABold: Boolean);
begin
  DC.Font.Name := 'Microsoft YaHei UI';
  DC.Font.Size := ASize;
  if ABold then DC.Font.Style := [fsBold] else DC.Font.Style := [];
  DC.Font.Color := AColor;
  DC.Brush.Style := bsClear;
  DC.TextOut(X, Y, AText);
  DC.Brush.Style := bsSolid;
end;

procedure LVTextRight(DC: TCanvas; XRight, Y: Integer; const AText: string;
  AColor: TColor; ASize: Integer; ABold: Boolean);
begin
  DC.Font.Name := 'Microsoft YaHei UI';
  DC.Font.Size := ASize;
  if ABold then DC.Font.Style := [fsBold] else DC.Font.Style := [];
  DC.Font.Color := AColor;
  DC.Brush.Style := bsClear;
  DC.TextOut(XRight - DC.TextWidth(AText), Y, AText);
  DC.Brush.Style := bsSolid;
end;

procedure LVTextCenter(DC: TCanvas; CX, Y: Integer; const AText: string;
  AColor: TColor; ASize: Integer; ABold: Boolean);
begin
  DC.Font.Name := 'Microsoft YaHei UI';
  DC.Font.Size := ASize;
  if ABold then DC.Font.Style := [fsBold] else DC.Font.Style := [];
  DC.Font.Color := AColor;
  DC.Brush.Style := bsClear;
  DC.TextOut(CX - DC.TextWidth(AText) div 2, Y, AText);
  DC.Brush.Style := bsSolid;
end;

end.
