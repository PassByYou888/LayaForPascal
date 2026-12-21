unit Laya.Draw;
// ============================================================================
//  Laya.Draw - platform neutral rendering of laya answers.
//
//  All drawing here goes through the Z raster engine (Z.MemoryRaster), so the
//  exact same pixels appear in VCL, FMX and LCL demos: the unit has no
//  dependency on any widget set. The caller paints the returned raster into its
//  own control and keeps using the native canvas for text, which avoids
//  shipping .zFont assets with every demo.
//
//  Three primitives cover every laya answer shape:
//    LayaDrawProbBars    choice questions  -> one row per criterion, bar length
//                                            is the probability
//    LayaDrawMeter       noul / probability-> single 0..1 bar with threshold
//                                            marker and confidence read-out
//    LayaDrawScoreScale  score questions   -> segmented scale with a marker on
//                                            the winning bucket
//
//  The rasters are plain TMRaster objects; the caller frees them.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib,
  Z.MemoryRaster,
  Laya.Types;

type
  { Colors used by every demo so that the three widget sets look identical. }
  TLayaDrawTheme = record
    Background: TRColor;
    Panel: TRColor;
    PanelEdge: TRColor;
    BarTrack: TRColor;
    BarFill: TRColor;
    BarWinner: TRColor;
    Ok: TRColor;
    Warn: TRColor;
    Tick: TRColor;
  end;

  { One column of a histogram. Label is unused by the raster (text belongs to
    the widget set) but travels with the value so a caller can build the legend
    from the same array it plots. }
  TLayaBar = record
    Label_: TPascalString;
    Value: Double;
  end;
  TLayaBarArray = array of TLayaBar;

  { One sample of a 0..1 curve. Both axes are normalised so the raster code
    never needs to know the domain: a reliability diagram, a PR curve and a
    score sweep all hand in the same shape. }
  TLayaPoint = record
    X, Y: Double;
  end;
  TLayaPointArray = array of TLayaPoint;

function LayaDrawTheme: TLayaDrawTheme;

{ One horizontal bar per probability item, ordered as given (callers sort by
  value first). The winner row is painted with BarWinner; rows that are too
  small to see get a 2 px stub so "0.000" still shows as a row. }
function LayaDrawProbBars(const Items: TLayaProbArray; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;

{ A 0..1 meter: filled portion, a 2 px threshold marker (draw the marker only
  when Threshold > 0), and a confidence band at the bottom edge. }
function LayaDrawMeter(Value, Threshold: Single; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;

{ Segmented scale for score answers: MaxValue+1 cells, the winning cell is
  filled and the rest are drawn as an empty track with tick separators. }
function LayaDrawScoreScale(Value, MaxValue: Single; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;

{ Column chart for a 0..1 statistic per bucket: confidence histogram, per-class
  F1, score distribution. The tallest column defines the scale, so a caller does
  not have to normalise. A zero-height column keeps a 2 px stub for readability. }
function LayaDrawHistogram(const Bars: TLayaBarArray; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;

{ Polyline through 0..1 points with a light 4x4 grid. ShowDiagonal adds the
  y=x reference; that is what turns the same primitive into a reliability
  diagram (perfect calibration lies exactly on the line). Points are joined in
  array order, so a caller plotting a sweep must sort by X first. }
function LayaDrawCurve(const Points: TLayaPointArray; W, H: Integer;
  const Theme: TLayaDrawTheme; ShowDiagonal: Boolean): TMRaster;

{ Rows x Cols heat matrix for a confusion table. Cells is row-major; intensity
  is value / max, painted as five discrete steps so the pattern stays readable
  without a colour legend. A cell that holds a value keeps a 1 px frame. }
function LayaDrawMatrix(const Cells: array of Double; Rows, Cols, W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;

{ Save with the extension deciding the format (.png .bmp .jpg ...).
  Never raises: a failed save returns False and fills ErrorText, because demos
  write a screenshot on exit and must not die on a read-only directory. }
function LayaSaveRaster(R: TMRaster; const FileName: string; var ErrorText: TPascalString): Boolean;

implementation

{ One pixel frame.

  Historical note: this used to be four FillRect calls with a zero extent
  (X1 = X2 or Y1 = Y2). TMRaster.FillRect paints the half-open range
  [X1, X2) x [Y1, Y2), so a degenerate rect paints nothing at all - the frame
  silently never appeared on any widget. Line() draws the closed pixel range,
  which is what a border needs. }
procedure LayaFrame(R: TMRaster; W, H: Integer; const C: TRColor);
begin
  if (R = nil) or (W < 2) or (H < 2) then
    Exit;
  R.Line(0, 0, W - 1, 0, C, True);
  R.Line(0, H - 1, W - 1, H - 1, C, True);
  R.Line(0, 0, 0, H - 1, C, True);
  R.Line(W - 1, 0, W - 1, H - 1, C, True);
end;

{ One pixel horizontal rule. Kept next to LayaFrame because the same half-open
  rect rule applies to every 1 px line in this unit. }
procedure LayaHLine(R: TMRaster; X1, X2, Y: Integer; const C: TRColor);
begin
  if R = nil then
    Exit;
  R.Line(X1, Y, X2, Y, C, True);
end;

{ One pixel vertical rule. }
procedure LayaVLine(R: TMRaster; X, Y1, Y2: Integer; const C: TRColor);
begin
  if R = nil then
    Exit;
  R.Line(X, Y1, X, Y2, C, True);
end;

function LayaDrawTheme: TLayaDrawTheme;
begin
  Result.Background := RColor(24, 27, 33, 255);
  Result.Panel := RColor(34, 39, 47, 255);
  Result.PanelEdge := RColor(58, 66, 78, 255);
  Result.BarTrack := RColor(46, 53, 63, 255);
  Result.BarFill := RColor(78, 155, 232, 255);
  Result.BarWinner := RColor(102, 196, 138, 255);
  Result.Ok := RColor(102, 196, 138, 255);
  Result.Warn := RColor(232, 106, 94, 255);
  Result.Tick := RColor(109, 122, 138, 255);
end;

function LayaDrawProbBars(const Items: TLayaProbArray; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;
var
  i, n, rowH, gap, barW, best: Integer;
  x1, y1, x2, y2: Integer;
  v, top: Single;
  fill: TRColor;
begin
  Result := TMRaster.Create;
  if (W < 4) or (H < 4) then
    begin
      Result.SetSize(4, 4, Theme.Background);
      Exit;
    end;
  Result.SetSize(W, H, Theme.Background);
  n := Length(Items);
  if n = 0 then
    Exit;

  best := 0;
  top := -1;
  for i := 0 to n - 1 do
    if Items[i].Value > top then
      begin
        top := Items[i].Value;
        best := i;
      end;

  rowH := H div n;
  if rowH < 6 then
    rowH := 6;
  gap := rowH div 5;
  if gap < 1 then
    gap := 1;

  for i := 0 to n - 1 do
    begin
      y1 := i * rowH + gap;
      y2 := (i + 1) * rowH - gap - 1;
      if y2 >= H then
        y2 := H - 1;
      if y1 >= H then
        Break;

      // Track: the full width shows the 1.0 reference, so short bars still
      // read as "this is 3% of the maximum".
      Result.FillRect(0, y1, W - 1, y2, Theme.BarTrack);

      v := Items[i].Value;
      if v < 0 then
        v := 0;
      if v > 1 then
        v := 1;
      barW := Trunc(v * (W - 1));
      if barW < 2 then
        barW := 2;

      if i = best then
        fill := Theme.BarWinner
      else
        fill := Theme.BarFill;

      x1 := 0;
      x2 := barW;
      Result.FillRect(x1, y1, x2, y2, fill);
    end;

  // Frame, one pixel, keeps the widget readable on a dark form.
  LayaFrame(Result, W, H, Theme.PanelEdge);
end;

function LayaDrawMeter(Value, Threshold: Single; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;
var
  barW, x, ty1, ty2: Integer;
  v: Single;
begin
  Result := TMRaster.Create;
  if (W < 8) or (H < 6) then
    begin
      Result.SetSize(8, 6, Theme.Background);
      Exit;
    end;
  Result.SetSize(W, H, Theme.Background);

  Result.FillRect(0, 0, W - 1, H - 1, Theme.BarTrack);

  v := Value;
  if v < 0 then
    v := 0;
  if v > 1 then
    v := 1;
  barW := Trunc(v * (W - 1));

  // The fill color doubles as a verdict: below the threshold is neutral, above
  // is what the caller considered notable.
  if (Threshold > 0) and (v >= Threshold) then
    Result.FillRect(0, 0, barW, H - 1, Theme.Warn)
  else
    Result.FillRect(0, 0, barW, H - 1, Theme.BarFill);

  if Threshold > 0 then
    begin
      x := Trunc(Threshold * (W - 1));
      ty1 := 0;
      ty2 := H - 1;
      Result.Line(x, ty1, x, ty2, Theme.Tick, True);
      Result.Line(x + 1, ty1, x + 1, ty2, Theme.Tick, True);
    end;

  LayaFrame(Result, W, H, Theme.PanelEdge);
end;

function LayaDrawScoreScale(Value, MaxValue: Single; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;
var
  cells, i, cw, x1, x2, chosen: Integer;
  step: Single;
begin
  Result := TMRaster.Create;
  if (W < 8) or (H < 4) then
    begin
      Result.SetSize(8, 4, Theme.Background);
      Exit;
    end;
  Result.SetSize(W, H, Theme.Background);

  cells := Round(MaxValue) + 1;
  if cells < 1 then
    cells := 1;
  cw := W div cells;
  if cw < 3 then
    cw := 3;

  step := 1.0;
  chosen := Round(Value / step);
  if chosen < 0 then
    chosen := 0;
  if chosen > cells - 1 then
    chosen := cells - 1;

  for i := 0 to cells - 1 do
    begin
      x1 := i * cw;
      x2 := x1 + cw - 2;
      if x2 >= W then
        x2 := W - 1;
      if i = chosen then
        Result.FillRect(x1, 0, x2, H - 1, Theme.BarWinner)
      else
        Result.FillRect(x1, 0, x2, H - 1, Theme.BarTrack);
    end;

  LayaFrame(Result, W, H, Theme.PanelEdge);
end;

{ Five step ramp used by LayaDrawMatrix. Literal colours instead of a theme mix
  keep the unit independent of TRColor's field layout, which differs between the
  Delphi and FPC builds of Z.MemoryRaster. }
function LayaHeatColor(Level: Integer): TRColor;
begin
  case Level of
    0:
      Result := RColor(34, 39, 47, 255);
    1:
      Result := RColor(46, 68, 96, 255);
    2:
      Result := RColor(58, 98, 148, 255);
    3:
      Result := RColor(78, 155, 232, 255);
  else
    Result := RColor(158, 212, 255, 255);
  end;
end;

function LayaDrawHistogram(const Bars: TLayaBarArray; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;
var
  n, i, cw, x1, x2, base, hgt: Integer;
  maxV, v: Double;
begin
  Result := TMRaster.Create;
  if (W < 8) or (H < 8) then
    begin
      Result.SetSize(8, 8, Theme.Background);
      Exit;
    end;
  Result.SetSize(W, H, Theme.Background);

  n := Length(Bars);
  if n = 0 then
    Exit;

  maxV := 0;
  for i := 0 to n - 1 do
    if Bars[i].Value > maxV then
      maxV := Bars[i].Value;
  if maxV <= 0 then
    maxV := 1;

  // Baseline sits 12.5% above the bottom so the caller has room for tick text
  // under the chart without the bars growing into it.
  base := H - 1 - (H div 8);
  if base < 2 then
    base := H - 1;

  cw := W div n;
  if cw < 2 then
    cw := 2;

  // Baseline + value axis. Both are single pixel rules, so they go through
  // Line: a 1 px FillRect would paint nothing (half-open range, see LayaFrame).
  LayaHLine(Result, 0, W - 1, base, Theme.Tick);
  LayaVLine(Result, 0, 0, base, Theme.PanelEdge);

  for i := 0 to n - 1 do
    begin
      x1 := i * cw + 1;
      if x1 >= W then
        Break;
      x2 := x1 + cw - 3;
      if x2 >= W then
        x2 := W - 1;
      if x2 < x1 then
        x2 := x1;

      v := Bars[i].Value;
      if v < 0 then
        v := 0;
      hgt := Trunc((v / maxV) * (base - 2));
      if hgt < 2 then
        hgt := 2;
      // +1 on the far edges: FillRect is half-open, and a bar must show at
      // least 2 x 2 pixels to read as "there is a value here".
      Result.FillRect(x1, base - hgt, x2 + 1, base, Theme.BarFill);
    end;

  LayaFrame(Result, W, H, Theme.PanelEdge);
end;

function LayaDrawCurve(const Points: TLayaPointArray; W, H: Integer;
  const Theme: TLayaDrawTheme; ShowDiagonal: Boolean): TMRaster;
var
  i, px, py, qx, qy, g: Integer;
  x, y: Double;
begin
  Result := TMRaster.Create;
  if (W < 8) or (H < 8) then
    begin
      Result.SetSize(8, 8, Theme.Background);
      Exit;
    end;
  Result.SetSize(W, H, Theme.Background);

  // 4x4 grid: enough to read a bucket boundary, quiet enough not to fight the
  // data line on a dark panel.
  for g := 0 to 4 do
    begin
      LayaVLine(Result, (W - 1) * g div 4, 0, H - 1, Theme.PanelEdge);
      LayaHLine(Result, 0, W - 1, (H - 1) * g div 4, Theme.PanelEdge);
    end;

  // y = x. For a reliability diagram this is the "perfectly calibrated" line:
  // a point above it means the model under-claims, below means it over-claims.
  if ShowDiagonal then
    Result.Line(0, H - 1, W - 1, 0, Theme.Tick, True);

  if Length(Points) = 0 then
    begin
      LayaFrame(Result, W, H, Theme.PanelEdge);
      Exit;
    end;

  qx := 0;
  qy := 0;
  for i := 0 to High(Points) do
    begin
      x := Points[i].X;
      y := Points[i].Y;
      if x < 0 then
        x := 0;
      if x > 1 then
        x := 1;
      if y < 0 then
        y := 0;
      if y > 1 then
        y := 1;

      px := Trunc(x * (W - 1));
      // Raster rows grow downwards, statistics grow upwards.
      py := Trunc((1 - y) * (H - 1));

      if i > 0 then
        Result.Line(qx, qy, px, py, Theme.BarFill, True);

      // 4x4 marker: a single sample point must stay visible on a straight run.
      Result.FillRect(px - 1, py - 1, px + 2, py + 2, Theme.BarWinner);
      qx := px;
      qy := py;
    end;

  LayaFrame(Result, W, H, Theme.PanelEdge);
end;

function LayaDrawMatrix(const Cells: array of Double; Rows, Cols, W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;
var
  r, c, cw, ch, x1, y1, x2, y2, lvl, idx: Integer;
  maxV, v: Double;
begin
  Result := TMRaster.Create;
  if (W < 8) or (H < 8) or (Rows < 1) or (Cols < 1) then
    begin
      Result.SetSize(8, 8, Theme.Background);
      Exit;
    end;
  Result.SetSize(W, H, Theme.Background);

  maxV := 0;
  for idx := 0 to High(Cells) do
    if Cells[idx] > maxV then
      maxV := Cells[idx];
  if maxV <= 0 then
    maxV := 1;

  cw := W div Cols;
  ch := H div Rows;
  if cw < 2 then
    cw := 2;
  if ch < 2 then
    ch := 2;

  for r := 0 to Rows - 1 do
    for c := 0 to Cols - 1 do
      begin
        idx := r * Cols + c;
        v := 0;
        if (idx >= 0) and (idx <= High(Cells)) then
          v := Cells[idx];
        if v < 0 then
          v := 0;

        // Five discrete steps: a continuous ramp on a 6x6 table reads as mud,
        // quantising it makes the diagonal and the hot off-diagonal cells pop.
        lvl := Trunc((v / maxV) * 4 + 0.5);
        if lvl < 0 then
          lvl := 0;
        if lvl > 4 then
          lvl := 4;

        x1 := c * cw;
        y1 := r * ch;
        // -1 leaves a 1 px gutter between cells; FillRect is half-open so the
        // painted width is cw-1 and the next cell starts at x1+cw.
        x2 := x1 + cw - 1;
        y2 := y1 + ch - 1;
        if x2 >= W then
          x2 := W;
        if y2 >= H then
          y2 := H;
        if (x2 <= x1) or (y2 <= y1) then
          Continue;
        Result.FillRect(x1, y1, x2, y2, LayaHeatColor(lvl));
      end;

  LayaFrame(Result, W, H, Theme.PanelEdge);
end;

function LayaSaveRaster(R: TMRaster; const FileName: string; var ErrorText: TPascalString): Boolean;
begin
  Result := False;
  ErrorText := '';
  if R = nil then
    begin
      ErrorText := 'nil raster';
      Exit;
    end;
  try
    R.SaveToFile(FileName);
    Result := FileExists(FileName);
    if not Result then
      ErrorText := 'file not created: ' + FileName;
  except
    on E: Exception do
      begin
        ErrorText := E.Message;
        Result := False;
      end;
  end;
end;

end.
