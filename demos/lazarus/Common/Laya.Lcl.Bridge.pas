unit Laya.Lcl.Bridge;
// ============================================================================
//  Laya.Lcl.Bridge - LCL adapter for the platform neutral Laya.Draw rasters.
//
//  S:\LayaPascal_Demo\Common\Laya.Vcl.Bridge.pas is the VCL twin of this unit.
//  It could not be reused as is, for three concrete reasons, none of them
//  cosmetic:
//
//   1. it imports Vcl.Graphics / Vcl.Imaging.pngimage / Windows; FPC has no
//      such units, and the Lazarus PNG support lives in Graphics
//      (TPortableNetworkGraphic), not in a VCL package;
//   2. it captures with BitBlt on a window DC. LCL owns its own double
//      buffering, so a DC blit can catch a half-painted window; LCL offers
//      TCustomForm.GetFormImage, which runs the normal paint path into a
//      bitmap and therefore works for occluded windows too;
//   3. TLayaBusy already exists for LCL in Laya.Lcl.Busy.pas, so the cover is
//      not duplicated here.
//
//  The layering rule stays: X:\laya holds only widget-set free code, so every
//  unit that touches TBitmap / TCanvas / TForm lives in Common.
//
//  TRColor inside the Z raster engine is packed as $AARRGGBB, which is the same
//  byte order a 32-bit Windows DIB uses (B,G,R,A in memory), so the pixel copy
//  is a straight 32-bit assignment with no channel shuffling. Alpha is forced
//  to $FF before saving: GDI leaves it at zero, and a PNG saved with a zero
//  alpha channel is fully transparent and looks like a black rectangle in every
//  viewer.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Types, Graphics, Controls, Forms, StdCtrls, ExtCtrls, LConvEncoding,
  Z.Core, Z.PascalStrings, Z.MemoryRaster, Laya.Types;

{ Convert a raster into a 32-bit bitmap. Caller owns the result. }
function LayaRasterToBitmap(R: TMRaster): TBitmap;

{ Draw a raster scaled into the given rectangle of a canvas. }
procedure LayaDrawRaster(Canvas: TCanvas; R: TMRaster; const Dst: TRect);

{ Put a raster into a TImage, the way every demo in this family shows its
  answer. The image keeps its design size; Stretch (set in the .lfm) decides
  what happens after a resize. Owns nothing. }
procedure LayaShowRaster(AImage: TImage; R: TMRaster);

{ Copy the form's client area into a PNG next to the exe. }
function LayaCaptureForm(F: TCustomForm; const FileName: string): Boolean;

{ Same, but for any control (a panel that holds the interesting widgets). }
function LayaCaptureControl(C: TWinControl; const FileName: string): Boolean;

{ Labelled horizontal bars, one row per item: name on the left, bar in the
  middle, value on the right.

  Laya.Draw.LayaDrawProbBars paints colour blocks only, on purpose, because it
  has to stay widget-set free. A Chinese demo needs the criterion names next to
  the bars, so the text is drawn here with the canvas font and the raster is
  only used for the shapes it already knows how to draw well. }
procedure LayaPaintBars(Canvas: TCanvas; const Items: TLayaProbArray; W, H: Integer;
  NameWidth: Integer; const Emphasis, Normal, Track: TColor);

{ Segmented 0..Max scale: one cell per level, the winning cell filled, the raw
  value printed on the right so a reader can see 1.44 rather than "level 1". }
procedure LayaPaintScale(Canvas: TCanvas; Value, MaxValue: Double; W, H: Integer;
  const UnitText: string; const Fill, Track, Frame: TColor);

{ A label streamed from an .lfm keeps the height that was stored at design time;
  FPC does not measure it again after the form's font metrics settle, so a 12 pt
  CJK caption is clipped across the top of its glyphs (the same defect recorded
  in Porting_KB\04_kit_reference.md for the ZNet port). Flipping AutoSize off
  and on forces exactly one fresh measurement.

  This unit installs the fix for every form through Screen.AddHandlerFormAdded
  during its initialization, so a demo never has to remember it. }
procedure LayaFixLabelMetrics(AForm: TCustomForm);

{ Self-test visual audit. Anchor behaviour has to be *seen*, not read off the
  .lfm: a control without the right Anchors looks perfect at design size and
  falls out of the window one pixel later.

  Captures the current layout at two other widths and restores the design size:
      <exe>_wide.png     +260 px   (akRight / akBottom must follow)
      <exe>_narrow.png   -220 px   (nothing may overlap or get clipped)
  The caller keeps its own canonical <exe>_screen.png. }
procedure LayaAuditLayout(AForm: TCustomForm; const BaseName: string; MinWidth: Integer = 0);

{ Text file I/O with the encoding made explicit.

  Every demo in this family writes a CSV, a case list or a sample input that a
  human will open in Excel or Notepad. TStrings.SaveToFile in FPC stores in the
  platform default encoding, which on a Chinese Windows is CP936 and shows as
  mojibake in every UTF-8 tool - the Delphi build of _178 shipped exactly that
  defect. Write with BOM, and on read accept the three shapes that actually
  occur: UTF-8 with BOM, UTF-8 without BOM, and ANSI (CP936). }
function LayaWriteUtf8File(const FileName: string; const Text: string): Boolean;

{ Reads a whole text file and decides its encoding. Returns '' for a missing
  file; check FileExists first when the absence matters. }
function LayaReadTextFile(const FileName: string): string;

implementation

{ Force every pixel opaque. GDI (and therefore LCL's bitmap) leaves the alpha
  byte at zero, and a 32-bit PNG whose alpha is all zero is fully transparent:
  the screenshot then opens as an empty black frame. }
procedure MakeOpaque(Bitmap: TBitmap);
var
  x, y: Integer;
  row: PByte;
begin
  if Bitmap.PixelFormat <> pf32bit then
    Exit;
  for y := 0 to Bitmap.Height - 1 do
    begin
      row := PByte(Bitmap.ScanLine[y]);
      for x := 0 to Bitmap.Width - 1 do
        row[x * 4 + 3] := $FF;
    end;
end;

{ Save a bitmap as a real PNG. TBitmap.SaveToFile also guesses by extension,
  but the PNG writer is only consulted when the graphic is registered for that
  extension; encoding explicitly is the only way to be sure the file is a PNG
  and not a BMP carrying a .png name. }
function SaveBitmapAsPng(Bitmap: TBitmap; const FileName: string): Boolean;
var
  png: TPortableNetworkGraphic;
begin
  Result := False;
  png := TPortableNetworkGraphic.Create;
  try
    try
      png.Assign(Bitmap);
      png.SaveToFile(FileName);
      Result := FileExists(FileName);
    except
      // A locked or read-only target must not take the closing form down; the
      // caller writes "screenshot: FAILED" into the run log instead.
      Result := False;
    end;
  finally
    png.Free;
  end;
end;

function LayaRasterToBitmap(R: TMRaster): TBitmap;
var
  x, y: Integer;
  src: PRColor;
  dst: PCardinal;
begin
  Result := TBitmap.Create;
  if (R = nil) or (R.Width <= 0) or (R.Height <= 0) then
    begin
      Result.SetSize(1, 1);
      Exit;
    end;
  Result.PixelFormat := pf32bit;
  Result.SetSize(R.Width, R.Height);
  for y := 0 to R.Height - 1 do
    begin
      src := R.PixelPtr[0, y];
      dst := Result.ScanLine[y];
      for x := 0 to R.Width - 1 do
        begin
          dst^ := Cardinal(src^);
          Inc(src);
          Inc(dst);
        end;
    end;
end;

procedure LayaDrawRaster(Canvas: TCanvas; R: TMRaster; const Dst: TRect);
var
  bmp: TBitmap;
begin
  if (Canvas = nil) or (R = nil) then
    Exit;
  bmp := LayaRasterToBitmap(R);
  try
    Canvas.StretchDraw(Dst, bmp);
  finally
    bmp.Free;
  end;
end;

procedure LayaShowRaster(AImage: TImage; R: TMRaster);
var
  bmp: TBitmap;
begin
  if (AImage = nil) or (R = nil) then
    Exit;
  bmp := LayaRasterToBitmap(R);
  try
    AImage.Picture.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
  AImage.Invalidate;
end;

function LayaCaptureForm(F: TCustomForm; const FileName: string): Boolean;
var
  bmp, shot: TBitmap;
begin
  Result := False;
  if F = nil then
    Exit;
  // The client area only: the non-client border adds nothing to a demo
  // screenshot and its thickness depends on the DPI of the machine that runs
  // it, which would make two captures of the same state differ.
  shot := nil;
  try
    try
      F.Update;
      shot := F.GetFormImage;
      if (shot = nil) or (shot.Width <= 0) or (shot.Height <= 0) then
        Exit;
      bmp := TBitmap.Create;
      try
        bmp.PixelFormat := pf32bit;
        bmp.SetSize(shot.Width, shot.Height);
        bmp.Canvas.Draw(0, 0, shot);
        MakeOpaque(bmp);
        Result := SaveBitmapAsPng(bmp, FileName);
      finally
        bmp.Free;
      end;
    except
      Result := False;
    end;
  finally
    shot.Free;
  end;
end;

function LayaCaptureControl(C: TWinControl; const FileName: string): Boolean;
var
  bmp: TBitmap;
begin
  Result := False;
  if (C = nil) or (C.Width <= 0) or (C.Height <= 0) then
    Exit;
  bmp := TBitmap.Create;
  try
    try
      bmp.PixelFormat := pf32bit;
      bmp.SetSize(C.Width, C.Height);
      // PaintTo runs the control's own paint code into the bitmap; it is the
      // LCL equivalent of "give me the pixels this control shows".
      C.PaintTo(bmp.Canvas, 0, 0);
      MakeOpaque(bmp);
      Result := SaveBitmapAsPng(bmp, FileName);
    except
      Result := False;
    end;
  finally
    bmp.Free;
  end;
end;

procedure LayaPaintBars(Canvas: TCanvas; const Items: TLayaProbArray; W, H: Integer;
  NameWidth: Integer; const Emphasis, Normal, Track: TColor);
var
  i, n, rowH, nameW, valW, x0, x1, y1, y2, barW: Integer;
  v, top: Double;
  best: Integer;
begin
  if (Canvas = nil) or (W < 40) or (H < 8) then
    Exit;
  n := Length(Items);
  Canvas.Brush.Style := bsSolid;
  Canvas.FillRect(Rect(0, 0, W, H));
  if n = 0 then
    Exit;

  if NameWidth < 40 then
    nameW := 40
  else
    nameW := NameWidth;
  if nameW > W div 2 then
    nameW := W div 2;
  valW := Canvas.TextWidth('00.0%') + 18;
  if valW < 44 then
    valW := 44;

  best := 0;
  top := -1;
  for i := 0 to n - 1 do
    if Items[i].Value > top then
      begin
        top := Items[i].Value;
        best := i;
      end;

  rowH := H div n;
  if rowH < 18 then
    rowH := 18;

  x0 := nameW + 6;
  x1 := W - valW;
  if x1 <= x0 + 10 then
    Exit;

  for i := 0 to n - 1 do
    begin
      y1 := i * rowH + 2;
      y2 := (i + 1) * rowH - 3;
      if y2 >= H then
        y2 := H - 1;

      // Name, right aligned so the bars all start on the same pixel column.
      Canvas.Brush.Style := bsClear;
      Canvas.Font.Color := clWindowText;
      Canvas.TextOut(nameW - 8 - Canvas.TextWidth(string(Items[i].Name.Text)),
        y1 + (y2 - y1 - Canvas.TextHeight('x')) div 2, string(Items[i].Name.Text));

      // Track + fill. The track is the full 1.0 reference, the same convention
      // Laya.Draw uses, so a 3% bar still reads as 3% of the maximum.
      Canvas.Brush.Color := Track;
      Canvas.FillRect(Rect(x0, y1, x1, y2 + 1));

      v := Items[i].Value;
      if v < 0 then
        v := 0;
      if v > 1 then
        v := 1;
      barW := Trunc(v * (x1 - x0));
      if barW < 2 then
        barW := 2;
      if i = best then
        Canvas.Brush.Color := Emphasis
      else
        Canvas.Brush.Color := Normal;
      Canvas.FillRect(Rect(x0, y1, x0 + barW, y2 + 1));

      // Value on the right, always one decimal of a percent.
      Canvas.Font.Color := clWindowText;
      Canvas.TextOut(x1 + 6, y1 + (y2 - y1 - Canvas.TextHeight('0')) div 2,
        Format('%.1f%%', [v * 100]));
    end;
  Canvas.Brush.Style := bsSolid;
end;

procedure LayaPaintScale(Canvas: TCanvas; Value, MaxValue: Double; W, H: Integer;
  const UnitText: string; const Fill, Track, Frame: TColor);
var
  cells, i, gap, cw, x, level, textW: Integer;
begin
  if (Canvas = nil) or (W < 40) or (H < 6) then
    Exit;
  if MaxValue < 1 then
    cells := 1
  else
    cells := Trunc(MaxValue) + 1;

  textW := 0;
  if UnitText <> '' then
    textW := Canvas.TextWidth(UnitText) + 10;
  cw := (W - textW) div cells;
  if cw < 4 then
    Exit;
  gap := 2;
  level := Round(Value);
  if level < 0 then
    level := 0;
  if level > cells - 1 then
    level := cells - 1;

  Canvas.Pen.Color := Frame;
  Canvas.Pen.Width := 1;
  Canvas.Brush.Style := bsSolid;
  for i := 0 to cells - 1 do
    begin
      x := i * cw;
      Canvas.Brush.Color := Track;
      Canvas.FillRect(Rect(x, 0, x + cw - gap, H));
      if i = level then
        begin
          Canvas.Brush.Color := Fill;
          Canvas.FillRect(Rect(x + 2, 2, x + cw - gap - 2, H - 2));
        end;
    end;

  // Cell separators: four pale cells without them read as one grey bar.
  Canvas.Pen.Color := Frame;
  Canvas.Pen.Width := 1;
  for i := 0 to cells do
    begin
      x := i * cw;
      if x >= W then
        Break;
      Canvas.MoveTo(x, 0);
      Canvas.LineTo(x, H - 1);
    end;

  if UnitText <> '' then
    begin
      Canvas.Brush.Style := bsClear;
      Canvas.Font.Color := clWindowText;
      Canvas.TextOut(cells * cw + 6, (H - Canvas.TextHeight('0')) div 2, UnitText);
      Canvas.Brush.Style := bsSolid;
    end;
end;

procedure FixLabelsIn(Owner: TComponent);
var
  i: Integer;
  c: TComponent;
  l: TCustomLabel;
begin
  if Owner = nil then
    Exit;
  for i := 0 to Owner.ComponentCount - 1 do
    begin
      c := Owner.Components[i];
      if c is TCustomLabel then
        begin
          l := TCustomLabel(c);
          if l.AutoSize then
            begin
              l.AutoSize := False;
              l.AutoSize := True;
            end;
        end
      else if c <> nil then
        // Panels own their children, so the walk has to descend into every
        // component that can own another one.
        FixLabelsIn(c);
    end;
end;

function LayaWriteUtf8File(const FileName: string; const Text: string): Boolean;
const
  BOM: array [0 .. 2] of Byte = ($EF, $BB, $BF);
var
  fs: TFileStream;
  body: RawByteString;
begin
  Result := False;
  try
    body := UTF8Encode(Text);
    fs := TFileStream.Create(FileName, fmCreate);
    try
      fs.WriteBuffer(BOM[0], 3);
      if body <> '' then
        fs.WriteBuffer(body[1], Length(body));
    finally
      fs.Free;
    end;
    Result := True;
  except
    // A read-only folder must not kill a demo that only wanted to save a CSV.
    Result := False;
  end;
end;

{ A byte scan decides UTF-8: a valid sequence never has a lead byte without its
  continuation bytes, and CP936 text full of two byte pairs breaks that rule
  almost immediately. }
function LayaLooksLikeUtf8(const B: RawByteString): Boolean;
var
  i, n, extra: Integer;
  c: Byte;
begin
  Result := True;
  i := 1;
  n := Length(B);
  while i <= n do
    begin
      c := Byte(B[i]);
      if c < $80 then
        Inc(i)
      else if (c and $E0) = $C0 then
        begin
          extra := 1;
          Inc(i);
          while extra > 0 do
            begin
              if i > n then
                Exit(False);
              if (Byte(B[i]) and $C0) <> $80 then
                Exit(False);
              Inc(i);
              Dec(extra);
            end;
        end
      else if (c and $F0) = $E0 then
        begin
          if (i + 2 > n) or ((Byte(B[i + 1]) and $C0) <> $80) or
             ((Byte(B[i + 2]) and $C0) <> $80) then
            Exit(False);
          Inc(i, 3);
        end
      else if (c and $F8) = $F0 then
        begin
          if (i + 3 > n) or ((Byte(B[i + 1]) and $C0) <> $80) or
             ((Byte(B[i + 2]) and $C0) <> $80) or
             ((Byte(B[i + 3]) and $C0) <> $80) then
            Exit(False);
          Inc(i, 4);
        end
      else
        Exit(False);
    end;
end;

function LayaReadTextFile(const FileName: string): string;
var
  fs: TFileStream;
  n: Int64;
  b: RawByteString;
begin
  Result := '';
  if not FileExists(FileName) then
    Exit;
  fs := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    n := fs.Size;
    if n <= 0 then
      Exit('');
    SetLength(b, n);
    fs.ReadBuffer(b[1], n);
  finally
    fs.Free;
  end;
  if (Length(b) >= 3) and (b[1] = #$EF) and (b[2] = #$BB) and (b[3] = #$BF) then
    Result := UTF8Decode(Copy(b, 4, MaxInt))
  else if LayaLooksLikeUtf8(b) then
    Result := UTF8Decode(b)
  else
    // Not UTF-8: what a Chinese Excel or Notepad writes by default.
    Result := UTF8Decode(CP936ToUTF8(b));
end;

procedure LayaFixLabelMetrics(AForm: TCustomForm);
begin
  if AForm <> nil then
    FixLabelsIn(AForm);
end;

procedure LayaAuditLayout(AForm: TCustomForm; const BaseName: string; MinWidth: Integer = 0);
var
  w0, h0, w: Integer;
  dir: string;
begin
  if AForm = nil then
    Exit;
  dir := ExtractFilePath(ParamStr(0));
  w0 := AForm.Width;
  h0 := AForm.Height;
  try
    w := w0 + 260;
    AForm.Width := w;
    AForm.Update;
    Application.ProcessMessages;
    LayaCaptureForm(AForm, dir + BaseName + '_wide.png');

    // Never probe below the form's own minimum: a demo that declares
    // Constraints.MinWidth has already said where its layout stops making
    // sense, and squeezing past that would only report a known-bad state.
    w := w0 - 220;
    if w < 640 then
      w := 640;
    if (AForm.Constraints.MinWidth > 0) and (w < AForm.Constraints.MinWidth) then
      w := AForm.Constraints.MinWidth;
    // MinWidth covers what Constraints cannot: LCL clamps a *user* drag with
    // WM_GETMINMAXINFO but happily accepts a programmatic Width below it.
    if (MinWidth > 0) and (w < MinWidth) then
      w := MinWidth;
    AForm.Width := w;
    AForm.Update;
    Application.ProcessMessages;
    LayaCaptureForm(AForm, dir + BaseName + '_narrow.png');
  finally
    // Back to the design size: whatever the caller captures next must be the
    // canonical screen, not the audit's last size. The pump matters: a
    // programmatic Width only posts WM_SIZE, and without it OnResize (and any
    // repaint keyed to it) is still queued when the caller grabs the screen.
    AForm.Width := w0;
    AForm.Height := h0;
    AForm.Update;
    Application.ProcessMessages;
    AForm.Update;
  end;
end;

type
  { Screen.AddHandlerFormAdded needs an object method, so the free procedure
    above is wrapped once. AsFirst=True runs before the demo's own OnCreate. }
  TLayaLabelHook = class
    procedure FormAdded(Sender: TObject; AForm: TCustomForm);
  end;

procedure TLayaLabelHook.FormAdded(Sender: TObject; AForm: TCustomForm);
begin
  LayaFixLabelMetrics(AForm);
end;

var
  GLayaLabelHook: TLayaLabelHook = nil;

initialization
  GLayaLabelHook := TLayaLabelHook.Create;
  Screen.AddHandlerFormAdded(GLayaLabelHook.FormAdded, True);

finalization
  if GLayaLabelHook <> nil then
    begin
      Screen.RemoveHandlerFormAdded(GLayaLabelHook.FormAdded);
      FreeAndNil(GLayaLabelHook);
    end;


end.
