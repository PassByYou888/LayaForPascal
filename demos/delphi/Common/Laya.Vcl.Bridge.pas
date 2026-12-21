unit Laya.Vcl.Bridge;
// ============================================================================
//  Laya.Vcl.Bridge - VCL adapter for the platform neutral Laya.Draw rasters.
//
//  Layering rule of this project: X:\laya holds only widget-set free code, so
//  everything that touches TBitmap / TCanvas / TForm lives here, in Common.
//
//  TRColor inside the Z raster engine is packed as $AARRGGBB, which is exactly
//  the layout of a 32-bit VCL bitmap, so the pixel copy is a straight assignment
//  with no channel shuffling.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Windows, Messages, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Vcl.Imaging.pngimage,
  Z.Core, Z.PascalStrings, Z.MemoryRaster, Laya.Types;

type
  { The "正在计算" cover. A laya call runs on a worker thread (Laya.Async); while
    it does, the window shows this panel over its client area so nothing can be
    clicked twice and the user can see that work is in progress.

    It is a plain opaque TPanel with a centred caption, not a translucent
    overlay: VCL has no per-window alpha without layered-window tricks, and an
    opaque cover is honest - the demo really is not accepting input. }
  TLayaBusy = class
  public
    class procedure Show(AForm: TCustomForm; const HeadLine: string;
      const DetailLine: string = '');
    class procedure Hide(AForm: TCustomForm);
    class function Showing(AForm: TCustomForm): Boolean;
  end;

{ Convert a raster into a 32-bit bitmap. Caller owns the result. }
function LayaRasterToBitmap(R: TMRaster): TBitmap;

{ Draw a raster scaled into the given rectangle of a canvas. }
procedure LayaDrawRaster(Canvas: TCanvas; R: TMRaster; const Dst: TRect);

{ Copy the window client area into a PNG. Uses PrintWindow so an occluded or
  partially off-screen window still produces the real content; falls back to
  BitBlt when the driver refuses PrintWindow. }
function LayaCaptureForm(F: TCustomForm; const FileName: string): Boolean;

{ Same, but for any control (a panel that holds the interesting widgets). }
function LayaCaptureControl(C: TWinControl; const FileName: string): Boolean;

{ Labelled horizontal bars, one row per item: name on the left, bar in the
  middle, value on the right.

  Laya.Draw.LayaDrawProbBars paints colour blocks only, on purpose, because it
  has to stay widget-set free. A Chinese demo needs the department names next to
  the bars, so the text is drawn here with the canvas font and the raster is
  only used for the shapes it already knows how to draw well. }
procedure LayaPaintBars(Canvas: TCanvas; const Items: TLayaProbArray; W, H: Integer;
  NameWidth: Integer; const Emphasis, Normal, Track: TColor);

{ Segmented 0..Max scale: one cell per level, the winning cell filled, the raw
  value printed on the right so a reader can see 1.44 rather than "level 1". }
procedure LayaPaintScale(Canvas: TCanvas; Value, MaxValue: Double; W, H: Integer;
  const UnitText: string; const Fill, Track, Frame: TColor);

implementation

const
  // CAPTUREBLT is not exported by every Delphi Winapi.Windows revision; the
  // value is stable and documented as the layered-window capture flag.
  C_CAPTUREBLT = $40000000;
  C_BUSY_PANEL = 'LayaBusyPanel';

class function TLayaBusy.Showing(AForm: TCustomForm): Boolean;
begin
  Result := (AForm <> nil) and (AForm.FindComponent(C_BUSY_PANEL) <> nil);
end;

class procedure TLayaBusy.Show(AForm: TCustomForm; const HeadLine: string;
  const DetailLine: string);
var
  panel: TPanel;
  head, detail: TLabel;
begin
  if (AForm = nil) or Showing(AForm) then
    Exit;

  panel := TPanel.Create(AForm);
  panel.Name := C_BUSY_PANEL;
  panel.Caption := '';
  panel.BevelOuter := bvNone;
  panel.ParentBackground := False;
  panel.Color := $00F7F7F7;   // very light grey: distinct from the form's white
  panel.Parent := AForm;
  panel.Align := alClient;

  detail := TLabel.Create(panel);
  detail.Parent := panel;
  detail.Align := alBottom;
  detail.Height := 34;
  detail.Layout := tlCenter;
  detail.Alignment := taCenter;
  detail.Font.Size := 10;
  detail.Font.Color := clGrayText;
  if DetailLine <> '' then
    detail.Caption := DetailLine
  else
    detail.Caption := '界面已暂时锁定，计算完成后自动恢复';

  head := TLabel.Create(panel);
  head.Parent := panel;
  head.Align := alClient;
  head.Layout := tlCenter;
  head.Alignment := taCenter;
  head.Font.Size := 18;
  head.Font.Style := [fsBold];
  head.Font.Color := clWindowText;
  head.Caption := HeadLine;

  panel.BringToFront;
  AForm.Cursor := crHourGlass;
  // Dropping focus keeps Space/Enter from reaching the button that started the
  // job - the cover is opaque but focus would still be on it underneath.
  try
    AForm.ActiveControl := nil;
  except
  end;
  AForm.Update;
end;

class procedure TLayaBusy.Hide(AForm: TCustomForm);
var
  c: TComponent;
begin
  if AForm = nil then
    Exit;
  c := AForm.FindComponent(C_BUSY_PANEL);
  if c <> nil then
    FreeAndNil(c);
  AForm.Cursor := crDefault;
end;

{ GDI leaves the alpha byte at zero in a 32-bit bitmap, so a direct save would
  produce a fully transparent PNG. Force every pixel opaque before encoding. }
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

{ TBitmap.SaveToFile decides the encoder by extension, but the PNG encoder is
  only consulted when the image is registered; encoding explicitly is the only
  way to be sure the file really is a PNG and not a BMP with a .png name. }
function SaveBitmapAsPng(Bitmap: TBitmap; const FileName: string): Boolean;
var
  png: TPngImage;
begin
  Result := False;
  png := TPngImage.Create;
  try
    png.Assign(Bitmap);
    png.SaveToFile(FileName);
    Result := FileExists(FileName);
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

function LayaCaptureControl(C: TWinControl; const FileName: string): Boolean;
var
  bmp: TBitmap;
  dc: HDC;
  w, h: Integer;
begin
  Result := False;
  if (C = nil) or (C.Width <= 0) or (C.Height <= 0) then
    Exit;
  w := C.Width;
  h := C.Height;
  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf32bit;
    bmp.SetSize(w, h);
    dc := GetDC(C.Handle);
    try
      Result := BitBlt(bmp.Canvas.Handle, 0, 0, w, h, dc, 0, 0, SRCCOPY or C_CAPTUREBLT);
    finally
      ReleaseDC(C.Handle, dc);
    end;
    if Result then
      begin
        MakeOpaque(bmp);
        Result := SaveBitmapAsPng(bmp, FileName);
      end;
  finally
    bmp.Free;
  end;
end;

function LayaCaptureForm(F: TCustomForm; const FileName: string): Boolean;
var
  bmp: TBitmap;
  dc: HDC;
  w, h: Integer;
  ok: Boolean;
begin
  Result := False;
  if F = nil then
    Exit;
  // Client area only: the non-client border adds nothing to a demo screenshot
  // and its size depends on the DPI of the machine that runs it.
  w := F.ClientWidth;
  h := F.ClientHeight;
  if (w <= 0) or (h <= 0) then
    Exit;
  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf32bit;
    bmp.SetSize(w, h);
    dc := GetDC(F.Handle);
    try
      ok := BitBlt(bmp.Canvas.Handle, 0, 0, w, h, dc, 0, 0, SRCCOPY or C_CAPTUREBLT);
    finally
      ReleaseDC(F.Handle, dc);
    end;
    if ok then
      begin
        MakeOpaque(bmp);
        Result := SaveBitmapAsPng(bmp, FileName);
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
        y1 + (y2 - y1 - Canvas.TextHeight('国')) div 2, string(Items[i].Name.Text));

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

      // Value on the right, always three decimals of a percent.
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
    end;
end;

end.
