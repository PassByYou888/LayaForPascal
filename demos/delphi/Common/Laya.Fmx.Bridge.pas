unit Laya.Fmx.Bridge;
// ============================================================================
//  Laya.Fmx.Bridge - FireMonkey adapter for Laya.Draw rasters.
//
//  TRColor inside the Z raster engine is packed as $AARRGGBB; FMX TAlphaColor
//  uses the same layout, so a raster becomes an FMX bitmap with a straight
//  Cardinal copy per pixel and no channel shuffling.
//
//  The screenshot helper does not rely on TForm.MakeScreenshot (not present in
//  this Studio revision): it grabs the client area of the platform window with
//  BitBlt into a DIB section and copies the rows into an FMX bitmap. GDI leaves
//  the alpha byte at zero, so alpha is forced to $FF - otherwise FMX would draw
//  the whole capture fully transparent.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  System.SysUtils, System.Classes, System.UITypes, System.Types,
  Winapi.Windows,
  FMX.Types, FMX.Graphics, FMX.Forms, FMX.Platform, FMX.Platform.Win,
  FMX.Objects, FMX.StdCtrls, FMX.Controls,
  Z.Core, Z.PascalStrings, Z.MemoryRaster;

type
  { The "正在计算" cover for FMX forms, same contract as the VCL one: an opaque
    rectangle over the client area with a centred caption, shown while a laya
    call runs on a worker thread. }
  TLayaBusy = class
  public
    class procedure Show(AForm: TCommonCustomForm; const HeadLine: string;
      const DetailLine: string = '');
    class procedure Hide(AForm: TCommonCustomForm);
    class function Showing(AForm: TCommonCustomForm): Boolean;
  end;

{ Convert a raster into an FMX bitmap. Caller owns the result. }
function LayaRasterToFmxBitmap(R: TMRaster): TBitmap;

{ Draw a raster scaled into a rectangle of an FMX canvas (inside BeginScene). }
procedure LayaDrawRaster(Canvas: TCanvas; R: TMRaster; const Dst: TRectF);

{ Screenshot of the form client area, written as PNG. Caller must be on the UI
  thread and the form must have been shown at least once. }
function LayaCaptureForm(F: TCommonCustomForm; const FileName: string): Boolean;

implementation

const
  C_CAPTUREBLT = $40000000;
  C_BUSY_PANEL = 'LayaBusyPanel';

class function TLayaBusy.Showing(AForm: TCommonCustomForm): Boolean;
begin
  Result := (AForm <> nil) and (AForm.FindComponent(C_BUSY_PANEL) <> nil);
end;

class procedure TLayaBusy.Show(AForm: TCommonCustomForm; const HeadLine: string;
  const DetailLine: string);
var
  cover: TRectangle;
  head, detail: TLabel;
begin
  if (AForm = nil) or Showing(AForm) then
    Exit;

  cover := TRectangle.Create(AForm);
  cover.Name := C_BUSY_PANEL;
  cover.Parent := AForm;
  cover.Align := TAlignLayout.Client;
  cover.Fill.Color := $FFF7F7F7;
  cover.Stroke.Kind := TBrushKind.None;
  cover.HitTest := True;      // swallows clicks aimed at the covered controls

  detail := TLabel.Create(cover);
  detail.Parent := cover;
  detail.Align := TAlignLayout.Bottom;
  detail.Height := 40;
  detail.TextAlign := TTextAlign.Center;
  detail.TextSettings.VertAlign := TTextAlign.Center;
  detail.TextSettings.Font.Size := 11;
  detail.TextSettings.FontColor := $FF808080;
  if DetailLine <> '' then
    detail.Text := DetailLine
  else
    detail.Text := '界面已暂时锁定，计算完成后自动恢复';

  head := TLabel.Create(cover);
  head.Parent := cover;
  head.Align := TAlignLayout.Client;
  head.TextAlign := TTextAlign.Center;
  head.TextSettings.VertAlign := TTextAlign.Center;
  head.TextSettings.Font.Size := 18;
  head.TextSettings.Font.Style := [TFontStyle.fsBold];
  head.Text := HeadLine;

  cover.BringToFront;
  AForm.Cursor := crHourGlass;
  AForm.Invalidate;
end;

class procedure TLayaBusy.Hide(AForm: TCommonCustomForm);
var
  c: TComponent;
begin
  if AForm = nil then
    Exit;
  c := AForm.FindComponent(C_BUSY_PANEL);
  if c <> nil then
    FreeAndNil(c);
  AForm.Cursor := crDefault;
  AForm.Invalidate;
end;

function LayaRasterToFmxBitmap(R: TMRaster): TBitmap;
var
  x, y: Integer;
  src: PRColor;
  dst: PAlphaColor;
  data: TBitmapData;
begin
  Result := TBitmap.Create;
  if (R = nil) or (R.Width <= 0) or (R.Height <= 0) then
    begin
      Result.SetSize(1, 1);
      Exit;
    end;
  Result.SetSize(R.Width, R.Height);
  if Result.Map(TMapAccess.Write, data) then
    try
      for y := 0 to R.Height - 1 do
        begin
          src := R.PixelPtr[0, y];
          dst := PAlphaColor(data.GetScanline(y));
          for x := 0 to R.Width - 1 do
            begin
              dst^ := TAlphaColor(Cardinal(src^));
              Inc(src);
              Inc(dst);
            end;
        end;
    finally
      Result.Unmap(data);
    end;
end;

procedure LayaDrawRaster(Canvas: TCanvas; R: TMRaster; const Dst: TRectF);
var
  bmp: TBitmap;
begin
  if (Canvas = nil) or (R = nil) then
    Exit;
  bmp := LayaRasterToFmxBitmap(R);
  try
    Canvas.DrawBitmap(bmp, TRectF.Create(0, 0, bmp.Width, bmp.Height), Dst, 1.0, True);
  finally
    bmp.Free;
  end;
end;

function LayaCaptureForm(F: TCommonCustomForm; const FileName: string): Boolean;
var
  win: TWinWindowHandle;
  rc: TRect;
  w, h: Integer;
  dcWin, dcMem: HDC;
  dib: HBITMAP;
  oldObj: HGDIOBJ;
  bi: TBitmapInfo;
  bits: Pointer;
  shot: TBitmap;
  data: TBitmapData;
  y: Integer;
  srcRow, dstRow: PByte;
  i: Integer;
begin
  Result := False;
  if F = nil then
    Exit;
  win := WindowHandleToPlatform(F.Handle);
  if (win = nil) or (win.Wnd = 0) then
    Exit;
  if not GetClientRect(win.Wnd, rc) then
    Exit;
  w := rc.Right - rc.Left;
  h := rc.Bottom - rc.Top;
  if (w <= 0) or (h <= 0) then
    Exit;

  FillChar(bi, SizeOf(bi), 0);
  bi.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  bi.bmiHeader.biWidth := w;
  bi.bmiHeader.biHeight := -h;      // top-down rows
  bi.bmiHeader.biPlanes := 1;
  bi.bmiHeader.biBitCount := 32;
  bi.bmiHeader.biCompression := BI_RGB;

  dcWin := GetDC(win.Wnd);
  if dcWin = 0 then
    Exit;
  try
    dcMem := CreateCompatibleDC(dcWin);
    if dcMem = 0 then
      Exit;
    try
      dib := CreateDIBSection(dcWin, bi, DIB_RGB_COLORS, bits, 0, 0);
      if (dib = 0) or (bits = nil) then
        Exit;
      oldObj := SelectObject(dcMem, dib);
      try
        Result := BitBlt(dcMem, 0, 0, w, h, dcWin, 0, 0, SRCCOPY or C_CAPTUREBLT);
        if not Result then
          Exit;
        shot := TBitmap.Create;
        try
          shot.SetSize(w, h);
          if shot.Map(TMapAccess.Write, data) then
            try
              for y := 0 to h - 1 do
                begin
                  srcRow := PByte(NativeUInt(bits) + NativeUInt(y) * NativeUInt(w) * 4);
                  dstRow := PByte(data.GetScanline(y));
                  Move(srcRow^, dstRow^, w * 4);
                  // GDI writes no alpha; make the capture opaque.
                  for i := 0 to w - 1 do
                    dstRow[i * 4 + 3] := $FF;
                end;
            finally
              shot.Unmap(data);
            end;
          shot.SaveToFile(FileName);
          Result := FileExists(FileName);
        finally
          shot.Free;
        end;
      finally
        SelectObject(dcMem, oldObj);
        DeleteObject(dib);
      end;
    finally
      DeleteDC(dcMem);
    end;
  finally
    ReleaseDC(win.Wnd, dcWin);
  end;
end;

end.
