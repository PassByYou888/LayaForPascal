unit Laya.Chart;
// ============================================================================
//  Laya.Chart - a small multi-series plotter for the statistics demos.
//
//  Laya.Draw already knows how to draw one curve and one histogram. The new
//  demos need more than that: an Xbar chart with a centre line and control
//  limits, two Kaplan-Meier curves at once, a calibration band drawn behind a
//  scatter, a threshold sweep with the current cut-off marked. All of those are
//  the same object - a value axis, a grid, N series, a few reference bands and
//  marks - so they live here instead of being re-invented per demo.
//
//  The renderer is deliberately dumb about meaning: it maps data coordinates to
//  pixels and paints. Every judgement stays in the demo that owns the data.
//
//  Text inside the raster is limited to ASCII digits, so the tick labels are
//  safe on any font. Chinese captions belong in the VCL labels around the
//  image, where the widget set draws them properly.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Math,
  Z.Core, Z.PascalStrings, Z.MemoryRaster,
  Laya.Draw;

type
  { How a series wants its points joined. Step is what a survival curve and a
    control chart both are; Points is for a scatter with no ordering; Range is a
    vertical error bar (low in Y, high in Y2) for confidence intervals on a value
    axis; HRange is the same interval turned sideways (low in X, high in Y2, row
    in Y), which is what a forest plot needs; Bars is a column from the zero
    line, used for risk tables and month-by-month rates. }
  TLayaSeriesKind = (lcLine, lcStep, lcPoints, lcRange, lcBars, lcHRange);

  TLayaSeries = record
    Caption: string;
    Kind: TLayaSeriesKind;
    Color: TRColor;
    X: array of Double;
    Y: array of Double;
    Y2: array of Double;    // upper end, lcRange only
    Hidden: Boolean;
  end;
  TLayaSeriesArray = array of TLayaSeries;

  { A horizontal band in data units, painted behind the series. This is where
    the BE 80-125% window, the +-3 sigma zone and the "acceptable PSI" strip go. }
  TLayaBand = record
    YLo, YHi: Double;
    Color: TRColor;
  end;

  { A reference line: vertical for "today", horizontal for a spec limit. }
  TLayaMark = record
    Vertical: Boolean;
    Value: Double;
    Color: TRColor;
  end;

  TLayaChartOptions = record
    Title: string;          // ASCII only, drawn in the raster
    YCaption: string;       // ASCII only
    XCaption: string;       // ASCII only
    YMin, YMax: Double;
    XMin, XMax: Double;
    AutoY, AutoX: Boolean;
    LogY: Boolean;
    ShowGrid: Boolean;
    ShowLegend: Boolean;
    PadLeft, PadTop, PadRight, PadBottom: Integer;
    TickCount: Integer;
    YDecimals, XDecimals: Integer;
    Bands: array of TLayaBand;
    Marks: array of TLayaMark;
  end;

{ A dark theme consistent with Laya.Draw, plus the series palette. }
function LayaChartDefaults: TLayaChartOptions;
function LayaChartPalette(Index: Integer): TRColor;
function LayaSeries(const Caption: string; Kind: TLayaSeriesKind;
  Color: TRColor; const X, Y: array of Double): TLayaSeries;
function LayaSeriesXY(const Caption: string; Kind: TLayaSeriesKind;
  Color: TRColor): TLayaSeries;
procedure LayaSeriesStart(out S: TLayaSeries; const Caption: string;
  Kind: TLayaSeriesKind; Color: TRColor);
procedure LayaSeriesFill(out S: TLayaSeries; const Caption: string;
  Kind: TLayaSeriesKind; Color: TRColor; const X, Y: array of Double);
procedure LayaSeriesAdd(var S: TLayaSeries; X, Y: Double);
procedure LayaSeriesAddRange(var S: TLayaSeries; X, YLow, YHigh: Double);
{ A horizontal interval for a forest plot: Y is the row index and XLow..XHigh is
  the interval on the value axis. Stored as X = low, Y = row, Y2 = high. }
procedure LayaSeriesAddHRange(var S: TLayaSeries; YRow, XLow, XHigh: Double);
function LayaBand(YLo, YHi: Double; Color: TRColor): TLayaBand;
function LayaMarkH(Value: Double; Color: TRColor): TLayaMark;
function LayaMarkV(Value: Double; Color: TRColor): TLayaMark;

function LayaChartRender(const Series: TLayaSeriesArray; W, H: Integer;
  const Opt: TLayaChartOptions; const Theme: TLayaDrawTheme): TMRaster;

{ Convenience: a one-series curve with the default options filled in. }
function LayaChartOne(const S: TLayaSeries; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;

implementation

{ Laya.Draw keeps its one-pixel helpers private, and the chart needs the same
  three primitives in a raster it is already painting into. FillRect is
  half-open, so a one pixel rule has to go through Line. }

procedure ChartHLine(R: TMRaster; X1, X2, Y: Integer; const C: TRColor);
begin
  if (R = nil) or (Y < 0) or (Y >= R.Height) then
    Exit;
  R.Line(Max(X1, 0), Y, Min(X2, R.Width - 1), Y, C, False);
end;

procedure ChartVLine(R: TMRaster; X, Y1, Y2: Integer; const C: TRColor);
begin
  if (R = nil) or (X < 0) or (X >= R.Width) then
    Exit;
  R.Line(X, Max(Y1, 0), X, Min(Y2, R.Height - 1), C, False);
end;

procedure ChartFrame(R: TMRaster; W, H: Integer; const C: TRColor);
begin
  if (R = nil) or (W < 2) or (H < 2) then
    Exit;
  ChartHLine(R, 0, W - 1, 0, C);
  ChartHLine(R, 0, W - 1, H - 1, C);
  ChartVLine(R, 0, 0, H - 1, C);
  ChartVLine(R, W - 1, 0, H - 1, C);
end;

function LayaChartDefaults: TLayaChartOptions;
begin
  Result.Title := '';
  Result.YCaption := '';
  Result.XCaption := '';
  Result.YMin := 0;
  Result.YMax := 1;
  Result.XMin := 0;
  Result.XMax := 1;
  Result.AutoY := True;
  Result.AutoX := True;
  Result.LogY := False;
  Result.ShowGrid := True;
  Result.ShowLegend := False;
  Result.PadLeft := 46;
  Result.PadTop := 8;
  Result.PadRight := 8;
  Result.PadBottom := 20;
  Result.TickCount := 4;
  Result.YDecimals := 2;
  Result.XDecimals := 0;
  SetLength(Result.Bands, 0);
  SetLength(Result.Marks, 0);
end;

function LayaChartPalette(Index: Integer): TRColor;
begin
  case Index mod 6 of
    0: Result := RColor(78, 155, 232, 255);    // blue, the primary series
    1: Result := RColor(232, 148, 74, 255);    // amber, the comparison
    2: Result := RColor(102, 196, 138, 255);   // green, "in control"
    3: Result := RColor(198, 120, 221, 255);   // violet
    4: Result := RColor(232, 106, 94, 255);    // red, "out of control"
    5: Result := RColor(120, 200, 214, 255);   // teal
  else
    Result := RColor(200, 200, 200, 255);
  end;
end;

function LayaSeries(const Caption: string; Kind: TLayaSeriesKind;
  Color: TRColor; const X, Y: array of Double): TLayaSeries;
var
  i, n: Integer;
begin
  Result.Caption := Caption;
  Result.Kind := Kind;
  Result.Color := Color;
  Result.Hidden := False;
  n := Min(Length(X), Length(Y));
  SetLength(Result.X, n);
  SetLength(Result.Y, n);
  SetLength(Result.Y2, n);
  for i := 0 to n - 1 do
    begin
      Result.X[i] := X[i];
      Result.Y[i] := Y[i];
      Result.Y2[i] := Y[i];
    end;
end;

function LayaSeriesXY(const Caption: string; Kind: TLayaSeriesKind;
  Color: TRColor): TLayaSeries;
begin
  Result.Caption := Caption;
  Result.Kind := Kind;
  Result.Color := Color;
  Result.Hidden := False;
  SetLength(Result.X, 0);
  SetLength(Result.Y, 0);
end;

{ FPC refuses to assign a managed record returned by value straight into an
  array element, so the demos initialise through these instead. }
procedure LayaSeriesStart(out S: TLayaSeries; const Caption: string;
  Kind: TLayaSeriesKind; Color: TRColor);
begin
  S.Caption := Caption;
  S.Kind := Kind;
  S.Color := Color;
  S.Hidden := False;
  SetLength(S.X, 0);
  SetLength(S.Y, 0);
  SetLength(S.Y2, 0);
end;

procedure LayaSeriesFill(out S: TLayaSeries; const Caption: string;
  Kind: TLayaSeriesKind; Color: TRColor; const X, Y: array of Double);
var
  i, n: Integer;
begin
  LayaSeriesStart(S, Caption, Kind, Color);
  n := Min(Length(X), Length(Y));
  SetLength(S.X, n);
  SetLength(S.Y, n);
  SetLength(S.Y2, n);
  for i := 0 to n - 1 do
    begin
      S.X[i] := X[i];
      S.Y[i] := Y[i];
      S.Y2[i] := Y[i];
    end;
end;

procedure LayaSeriesAdd(var S: TLayaSeries; X, Y: Double);
var
  n: Integer;
begin
  n := Length(S.X);
  SetLength(S.X, n + 1);
  SetLength(S.Y, n + 1);
  SetLength(S.Y2, n + 1);
  S.X[n] := X;
  S.Y[n] := Y;
  S.Y2[n] := Y;
end;

{ Error bar: from Y (low) to Y2 (high) at position X. }
procedure LayaSeriesAddRange(var S: TLayaSeries; X, YLow, YHigh: Double);
var
  n: Integer;
begin
  n := Length(S.X);
  SetLength(S.X, n + 1);
  SetLength(S.Y, n + 1);
  SetLength(S.Y2, n + 1);
  S.X[n] := X;
  S.Y[n] := YLow;
  S.Y2[n] := YHigh;
end;

{ Horizontal interval: value axis from X (low) to Y2 (high), placed on row Y. }
procedure LayaSeriesAddHRange(var S: TLayaSeries; YRow, XLow, XHigh: Double);
var
  n: Integer;
begin
  n := Length(S.X);
  SetLength(S.X, n + 1);
  SetLength(S.Y, n + 1);
  SetLength(S.Y2, n + 1);
  S.X[n] := XLow;
  S.Y[n] := YRow;
  S.Y2[n] := XHigh;
end;

function LayaBand(YLo, YHi: Double; Color: TRColor): TLayaBand;
begin
  Result.YLo := YLo;
  Result.YHi := YHi;
  Result.Color := Color;
end;

function LayaMarkH(Value: Double; Color: TRColor): TLayaMark;
begin
  Result.Vertical := False;
  Result.Value := Value;
  Result.Color := Color;
end;

function LayaMarkV(Value: Double; Color: TRColor): TLayaMark;
begin
  Result.Vertical := True;
  Result.Value := Value;
  Result.Color := Color;
end;

{ ------------------------------------------------------------------ render - }

{ Ticks on 1, 2, 2.5, 5 x 10^k inside [AMin, AMax]. Start is the first tick at
  or above the minimum, Step the spacing, Count how many fit. }
procedure NiceTicks(AMin, AMax: Double; Target: Integer;
  out Start, Step: Double; out Count: Integer);
var
  Range_, Raw, Mag, Norm: Double;
begin
  Start := AMin;
  Step := 1;
  Count := 1;
  if AMax <= AMin then
    Exit;
  Range_ := AMax - AMin;
  Raw := Range_ / Max(Target, 1);
  if Raw <= 0 then
    Exit;
  Mag := Power(10, Floor(Log10(Raw)));
  Norm := Raw / Mag;
  if Norm <= 1 then
    Step := Mag
  else if Norm <= 2 then
    Step := 2 * Mag
  else if Norm <= 2.5 then
    Step := 2.5 * Mag
  else if Norm <= 5 then
    Step := 5 * Mag
  else
    Step := 10 * Mag;
  Start := Ceil(AMin / Step - 1.0E-9) * Step;
  Count := Trunc(Floor((AMax - Start) / Step + 1.0E-9)) + 1;
  if Count < 1 then
    Count := 1;
  if Count > 24 then
    Count := 24;
end;

function DecsFor(Step: Double): Integer;
begin
  if Step >= 1 then
    Result := 0
  else if Step >= 0.1 then
    Result := 1
  else if Step >= 0.01 then
    Result := 2
  else if Step >= 0.001 then
    Result := 3
  else
    Result := 4;
end;

function LayaChartRender(const Series: TLayaSeriesArray; W, H: Integer;
  const Opt: TLayaChartOptions; const Theme: TLayaDrawTheme): TMRaster;

var
  x0, y0, x1, y1, i, j, k, n, px, py, qx, qy, t, gx, gy: Integer;
  xmin, xmax, ymin, ymax, v, vx, vy: Double;
  yStart, yStep, xStart, xStep: Double;
  yTicks, xTicks: Integer;
  lastPx, lastPy: Integer;
  HasPoint: Boolean;
  c: TRColor;

  function MapX(v: Double): Integer;
  begin
    if xmax - xmin <= 0 then
      Result := x0
    else
      Result := x0 + Round((v - xmin) / (xmax - xmin) * (x1 - x0));
  end;

  function MapY(v: Double): Integer;
  var
    f: Double;
  begin
    if Opt.LogY then
      begin
        if (v <= 0) or (ymax <= 0) or (ymin <= 0) then
          begin
            Result := y1;
            Exit;
          end;
        f := (Ln(v) - Ln(ymin)) / (Ln(ymax) - Ln(ymin));
      end
    else if ymax - ymin <= 0 then
      f := 0
    else
      f := (v - ymin) / (ymax - ymin);
    Result := y1 - Round(f * (y1 - y0));
  end;

  function FmtAxis(v: Double; Decs: Integer): string;
  begin
    if Abs(v) >= 10000 then
      Result := FormatFloat('0.0e+0', v)
    else if Abs(v) >= 100 then
      Result := FormatFloat('0', v)
    else
      Result := FormatFloat('0.' + StringOfChar('0', Max(Decs, 0)), v);
  end;

begin
  Result := TMRaster.Create;
  if (W < 24) or (H < 24) then
    begin
      Result.SetSize(8, 8, Theme.Background);
      Exit;
    end;
  Result.SetSize(W, H, Theme.Background);

  x0 := Opt.PadLeft;
  y0 := Opt.PadTop;
  x1 := W - 1 - Opt.PadRight;
  y1 := H - 1 - Opt.PadBottom;
  if (x1 - x0 < 8) or (y1 - y0 < 8) then
    Exit;

  // Domain: from the data unless pinned, with 4% headroom so the extreme point
  // is not painted on the frame itself.
  xmin := Opt.XMin;
  xmax := Opt.XMax;
  ymin := Opt.YMin;
  ymax := Opt.YMax;
  if Opt.AutoX or Opt.AutoY then
    begin
      for i := 0 to High(Series) do
        begin
          if Series[i].Hidden then
            Continue;
          for j := 0 to High(Series[i].X) do
            begin
              vx := Series[i].X[j];
              vy := Series[i].Y[j];
              if Opt.AutoX then
                begin
                  if (i = 0) and (j = 0) then
                    begin
                      xmin := vx;
                      xmax := vx;
                    end
                  else
                    begin
                      xmin := Min(xmin, vx);
                      xmax := Max(xmax, vx);
                    end;
                end;
              if Opt.AutoY then
                begin
                  if (i = 0) and (j = 0) then
                    begin
                      ymin := vy;
                      ymax := vy;
                    end
                  else
                    begin
                      ymin := Min(ymin, vy);
                      ymax := Max(ymax, vy);
                    end;
                end;
            end;
        end;
      if xmax - xmin <= 0 then
        begin
          xmin := xmin - 0.5;
          xmax := xmax + 0.5;
        end;
      if ymax - ymin <= 0 then
        begin
          ymin := ymin - 0.5;
          ymax := ymax + 0.5;
        end;
      if Opt.AutoY and not Opt.LogY then
        begin
          v := (ymax - ymin) * 0.04;
          ymin := ymin - v;
          ymax := ymax + v;
        end;
      if Opt.AutoX then
        begin
          v := (xmax - xmin) * 0.02;
          xmin := xmin - v;
          xmax := xmax + v;
        end;
    end;

  // Bands first so every line sits on top of them.
  for i := 0 to High(Opt.Bands) do
    begin
      py := MapY(Max(Opt.Bands[i].YLo, Opt.Bands[i].YHi));
      qy := MapY(Min(Opt.Bands[i].YLo, Opt.Bands[i].YHi));
      if qy < py then
        begin
          t := py;
          py := qy;
          qy := t;
        end;
      if (qy >= y0) and (py <= y1) then
        Result.FillRect(x0, Max(py, y0), x1, Min(qy, y1) + 1, Opt.Bands[i].Color);
    end;

  // Ticks on "nice" numbers (1, 2, 2.5, 5 x 10^k) so the labels are exact
  // values rather than 0.35, 0.51, 0.68 rounded into 0.5, 0.7.
  NiceTicks(ymin, ymax, Max(2, Opt.TickCount), yStart, yStep, yTicks);
  NiceTicks(xmin, xmax, Max(2, Opt.TickCount), xStart, xStep, xTicks);

  // Grid.
  if Opt.ShowGrid then
    begin
      for i := 0 to yTicks - 1 do
        begin
          v := yStart + i * yStep;
          py := MapY(v);
          if (py >= y0) and (py <= y1) then
            ChartHLine(Result, x0, x1, py, RColor(38, 43, 52, 255));
        end;
      for i := 0 to xTicks - 1 do
        begin
          v := xStart + i * xStep;
          px := MapX(v);
          if (px >= x0) and (px <= x1) then
            ChartVLine(Result, px, y0, y1, RColor(38, 43, 52, 255));
        end;
    end;

  // Reference marks over the grid, under the data.
  for i := 0 to High(Opt.Marks) do
    begin
      if Opt.Marks[i].Vertical then
        begin
          px := MapX(Opt.Marks[i].Value);
          if (px >= x0) and (px <= x1) then
            ChartVLine(Result, px, y0, y1, Opt.Marks[i].Color);
        end
      else
        begin
          py := MapY(Opt.Marks[i].Value);
          if (py >= y0) and (py <= y1) then
            ChartHLine(Result, x0, x1, py, Opt.Marks[i].Color);
        end;
    end;

  // Series.
  for i := 0 to High(Series) do
    begin
      if Series[i].Hidden or (Length(Series[i].X) = 0) then
        Continue;
      c := Series[i].Color;
      HasPoint := False;
      lastPx := 0;
      lastPy := 0;
      for j := 0 to High(Series[i].X) do
        begin
          px := MapX(Series[i].X[j]);
          py := MapY(Series[i].Y[j]);
          if Series[i].Kind = lcPoints then
            begin
              if (px >= x0) and (px <= x1) and (py >= y0) and (py <= y1) then
                Result.FillRect(px - 1, py - 1, px + 2, py + 2, c);
              Continue;
            end;
          if Series[i].Kind = lcRange then
            begin
              qy := MapY(Series[i].Y2[j]);
              if qy < py then
                begin
                  t := py;
                  py := qy;
                  qy := t;
                end;
              if (px >= x0) and (px <= x1) then
                begin
                  ChartVLine(Result, px, Max(py, y0), Min(qy, y1), c);
                  // 3 px caps so a single interval reads as an interval
                  ChartHLine(Result, px - 3, px + 3, Max(py, y0), c);
                  ChartHLine(Result, px - 3, px + 3, Min(qy, y1), c);
                  if (py >= y0) and (py <= y1) then
                    Result.FillRect(px - 1, py - 1, px + 2, py + 2, c);
                end;
              Continue;
            end;
          if Series[i].Kind = lcHRange then
            begin
              // Horizontal interval: X = low, Y2 = high, Y = row. A forest plot
              // puts the value on the x axis, so the bar runs sideways with 3 px
              // vertical caps at both ends.
              py := MapY(Series[i].Y[j]);
              px := MapX(Series[i].X[j]);
              qy := MapX(Series[i].Y2[j]);
              if qy < px then
                begin
                  t := px;
                  px := qy;
                  qy := t;
                end;
              if (py >= y0) and (py <= y1) then
                begin
                  ChartHLine(Result, Max(px, x0), Min(qy, x1), py, c);
                  ChartVLine(Result, Max(px, x0), py - 3, py + 3, c);
                  ChartVLine(Result, Min(qy, x1), py - 3, py + 3, c);
                end;
              Continue;
            end;
          if Series[i].Kind = lcBars then
            begin
              // column from the zero line, clipped to the plot area
              qy := MapY(0);
              if qy > y1 then
                qy := y1;
              if qy < y0 then
                qy := y0;
              if (py > y1) then
                py := y1;
              if (qy < py) then
                begin
                  t := py;
                  py := qy;
                  qy := t;
                end;
              if (px >= x0) and (px <= x1) then
                begin
                  k := Max(2, (x1 - x0) div Max(1, Length(Series[i].X)) - 2);
                  if k > 14 then
                    k := 14;
                  Result.FillRect(px - k div 2, Max(py, y0), px + k div 2 + 1,
                    Min(qy, y1) + 1, c);
                end;
              Continue;
            end;
          if HasPoint then
            begin
              if Series[i].Kind = lcStep then
                begin
                  // horizontal then vertical: the value holds until the next time
                  Result.Line(lastPx, lastPy, px, lastPy, c, False);
                  Result.Line(px, lastPy, px, py, c, False);
                end
              else
                Result.Line(lastPx, lastPy, px, py, c, False);
            end;
          lastPx := px;
          lastPy := py;
          HasPoint := True;
        end;
    end;

  // Axes and tick text.
  ChartFrame(Result, W, H, Theme.PanelEdge);
  Result.Line(x0, y1, x1, y1, Theme.Tick, False);
  Result.Line(x0, y0, x0, y1, Theme.Tick, False);

  for i := 0 to yTicks - 1 do
    begin
      v := yStart + i * yStep;
      py := MapY(v);
      if (py >= y0) and (py <= y1) then
        begin
          ChartHLine(Result, x0 - 3, x0, py, Theme.Tick);
          Result.DrawText(FmtAxis(v, DecsFor(yStep)), 2, py - 5, 9, Theme.Tick);
        end;
    end;
  for i := 0 to xTicks - 1 do
    begin
      v := xStart + i * xStep;
      px := MapX(v);
      if (px >= x0) and (px <= x1) then
        begin
          ChartVLine(Result, px, y1, y1 + 3, Theme.Tick);
          // Keep the label inside the raster: the first and last tick would
          // otherwise be clipped by half their width.
          t := px - 8;
          if t < 1 then
            t := 1;
          if t > W - 26 then
            t := W - 26;
          Result.DrawText(FmtAxis(v, DecsFor(xStep)), t, y1 + 5, 9, Theme.Tick);
        end;
    end;

  if Opt.Title <> '' then
    Result.DrawText(Opt.Title, x0 + 6, 1, 11, RColor(214, 220, 228, 255));
  if Opt.YCaption <> '' then
    Result.DrawText(Opt.YCaption, 2, y0 - 0, 9, RColor(150, 160, 172, 255));

  // Legend: colour chip plus caption, top right, one row per visible series.
  if Opt.ShowLegend then
    begin
      gy := y0 + 2;
      for i := 0 to High(Series) do
        begin
          if Series[i].Hidden or (Series[i].Caption = '') then
            Continue;
          gx := x1 - 118;
          if gx < x0 + 4 then
            gx := x0 + 4;
          Result.FillRect(gx, gy + 3, gx + 10, gy + 8, Series[i].Color);
          Result.DrawText(Series[i].Caption, gx + 14, gy, 9, RColor(200, 206, 214, 255));
          Inc(gy, 12);
        end;
    end;
end;

function LayaChartOne(const S: TLayaSeries; W, H: Integer;
  const Theme: TLayaDrawTheme): TMRaster;
var
  Arr: TLayaSeriesArray;
  Opt: TLayaChartOptions;
begin
  SetLength(Arr, 1);
  Arr[0] := S;
  Opt := LayaChartDefaults;
  Result := LayaChartRender(Arr, W, H, Opt, Theme);
end;

end.
