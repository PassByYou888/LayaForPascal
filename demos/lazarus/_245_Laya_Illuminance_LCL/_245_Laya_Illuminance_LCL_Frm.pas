unit _245_Laya_Illuminance_LCL_Frm;
// ============================================================================
//  _245_Laya_Illuminance - shop-floor lighting: where should the lamps go?
//
//  Why this demo exists: a new workshop gets its lamps placed by an electrician's
//  eye, then the acceptance measurement shows the aisles bright and the work
//  stations dark, or the middle bright and the corners dim. Fixing that means
//  moving lamp positions and re-pulling circuits. GB 50034 asks 300 lx for
//  general machining areas and a uniformity (min/avg) of at least 0.5; this
//  board uses 0.45 as the internal line.
//
//  Model: high-bay luminaires as point sources, I0 = Phi/pi, work-plane
//  illuminance E = MF * I0 * h / (d^2 + h^2)^1.5, summed over lamps. Dragging a
//  lamp re-evaluates the whole field, so the picture is a real scalar field.
//
//  Port notes:
//    * all photometric constants are ": Double" typed constants (§51) so that a
//      constant folded into a Double expression does not carry extra precision
//      from the compiler and shift the 300 lx pass count;
//    * RGB() is a Windows macro, replaced by the local MakeRGB() packer;
//    * the contour plot works on integer hundredths of a lux (Round(E*100)) and
//      interpolates on those, exactly like the reference, so the white 300 lx
//      ring lands on the same pixels.
//
//  Files next to the exe (relative names only):
//      _245_Laya_Illuminance_LCL_service.json / _run.log / _stats.csv / _screen.png
//      _245_Laya_Illuminance_LCL_chart.png   (board only)
//
//  Command line: -selftest     log the three presets, snapshot, exit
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

  ROOM_W: Double = 24.0;      // hall is 24 m wide
  ROOM_H: Double = 16.0;      // and 16 m deep
  SCALE: Double = 20.0;       // 20 px per metre
  GX0 = 26; GY0 = 62;         // top-left of the floor plan on the canvas

  NGX = 48;                   // field grid: 49 x 33 nodes, 0.5 m pitch
  NGY = 32;

  LPHI: Double = 24000.0;     // 240 W LED high-bay, 24000 lm
  LMOUNT: Double = 7.0;       // mounting height
  LWORK: Double = 0.85;       // work plane height
  MF: Double = 0.75;          // maintenance factor

  TARGET: Double = 300.0;     // required illuminance, lx
  UMIN: Double = 0.45;        // uniformity floor used by this board

  MAXL = 12;                  // hard cap on lamps

type
  TLamp = record
    X, Y: Double;             // shop coordinates in metres
    Phi: Double;
  end;
  TLampArr = array[0..MAXL - 1] of TLamp;

  TLayaIlluminanceForm = class(TForm)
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
    btnS0: TButton;
    btnS1: TButton;
    btnS2: TButton;
    btnAuto: TButton;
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
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnS0Click(Sender: TObject);
    procedure btnS1Click(Sender: TObject);
    procedure btnS2Click(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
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

    FLamps: TLampArr;
    FLampN: Integer;
    FDrag: Integer;
    FScene: Integer;
    FAutoLamps: TLampArr;
    fn, FGridRows, FGridCols: Integer;
    FAutoN: Integer;
    FAutoReady: Boolean;

    FF: array[0..NGX, 0..NGY] of Double;
    FAvg, FMin, FU0, FPassPct: Double;
    FPassN: Integer;
    FNodeN: Integer;

    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    function  FieldAt(const px, py: Double): Double;
    procedure CalcField;
    procedure LoadScene(const N: Integer);
    procedure AutoPlace;
    function  AutoFieldAvg: Double;
    function  ColOf(const E: Double): TColor;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure AutoWork;
    procedure AutoDone;
  end;

var
  LayaIlluminanceForm: TLayaIlluminanceForm;

implementation

{$R *.lfm}

const
  // contour levels drawn on the plan, lx
  LVS: array[0..4] of Double = (100, 200, 300, 400, 500);

// Delphi's RGB() is a Windows macro; TColor is 0x00BBGGRR.
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function LampI0: Double;
begin
  Result := LPHI / Pi;
end;

function LampE(const lx, ly, px, py: Double): Double;
var
  d2, h2, r2: Double;
begin
  h2 := (LMOUNT - LWORK) * (LMOUNT - LWORK);
  d2 := (px - lx) * (px - lx) + (py - ly) * (py - ly);
  r2 := d2 + h2;
  Result := MF * LampI0 * (LMOUNT - LWORK) / (r2 * Sqrt(r2));
end;

{ ------------------------------------------------------------------ field --- }

function TLayaIlluminanceForm.FieldAt(const px, py: Double): Double;
var
  i: Integer;
  s: Double;
begin
  s := 0;
  for i := 0 to FLampN - 1 do
    s := s + LampE(FLamps[i].X, FLamps[i].Y, px, py);
  Result := s;
end;

procedure TLayaIlluminanceForm.CalcField;
var
  i, j: Integer;
  x, y, e, s: Double;
begin
  s := 0; FMin := 1e9; FPassN := 0;
  for i := 0 to NGX do
    for j := 0 to NGY do
      begin
        x := ROOM_W * i / NGX;
        y := ROOM_H * j / NGY;
        e := FieldAt(x, y);
        FF[i, j] := e;
        s := s + e;
        if e < FMin then FMin := e;
        if e >= TARGET then Inc(FPassN);
      end;
  FNodeN := (NGX + 1) * (NGY + 1);
  FAvg := s / FNodeN;
  if FAvg > 1e-9 then FU0 := FMin / FAvg else FU0 := 0;
  FPassPct := FPassN * 100.0 / FNodeN;
end;

procedure TLayaIlluminanceForm.LoadScene(const N: Integer);
var
  i: Integer;
begin
  FScene := N;
  if N = 1 then
    begin
      // two rear lamps removed: only six left
      FLampN := 6;
      for i := 0 to 2 do
        begin
          FLamps[i].X := 3 + i * 6;  FLamps[i].Y := 5;
          FLamps[i].Phi := LPHI;
        end;
      for i := 0 to 2 do
        begin
          FLamps[3 + i].X := 3 + i * 6;  FLamps[3 + i].Y := 11;
          FLamps[3 + i].Phi := LPHI;
        end;
    end
  else if N = 2 then
    begin
      // one more row: 3 rows x 4 columns = 12 lamps across the 16 m depth
      FLampN := 12;
      for i := 0 to 3 do
        begin
          FLamps[i].X := 3 + i * 6;      FLamps[i].Y := 2.6;  FLamps[i].Phi := LPHI;
          FLamps[4 + i].X := 3 + i * 6;  FLamps[4 + i].Y := 8.0;  FLamps[4 + i].Phi := LPHI;
          FLamps[8 + i].X := 3 + i * 6;  FLamps[8 + i].Y := 13.4; FLamps[8 + i].Phi := LPHI;
        end;
    end
  else if (N = 3) and FAutoReady then
    begin
      FLampN := FAutoN;
      for i := 0 to FAutoN - 1 do FLamps[i] := FAutoLamps[i];
    end
  else
    begin
      // original scheme: an even 4 x 2 grid of eight
      FLampN := 8;
      for i := 0 to 3 do
        begin
          FLamps[i].X := 3 + i * 6;     FLamps[i].Y := 5;   FLamps[i].Phi := LPHI;
          FLamps[4 + i].X := 3 + i * 6; FLamps[4 + i].Y := 11;  FLamps[4 + i].Phi := LPHI;
        end;
      FScene := 0;
    end;
  FDrag := -1;
  CalcField;
end;

// Automatic layout: try every regular rows x cols grid that fits the current
// lamp count, with two margin conventions, and keep the one scoring best on
// "share of floor over target + uniformity". This is the CPU-heavy part, so it
// runs on the runner thread.
procedure TLayaIlluminanceForm.AutoPlace;
var
  rows, cols, k, j2, ci, cj, inset: Integer;
  sx, sy, mgx, mgy, best, obj, e, s, mn, pn, avg, u0: Double;
  tmp: TLampArr;
  tn: Integer;
  bx: TLampArr;
  bn: Integer;
  bRows, bCols: Integer;
begin
  best := -1e9; bn := 0; bRows := 0; bCols := 0;
  fn := FLampN;
  for rows := 2 to 4 do
    begin
      if (fn mod rows) <> 0 then Continue;
      cols := fn div rows;
      if (cols < 2) or (cols > 6) then Continue;
      for inset := 0 to 1 do
        begin
          if inset = 0 then
            begin mgx := 0.5; mgy := 0.5; end
          else
            begin mgx := 0.38; mgy := 0.38; end;
          sx := ROOM_W / cols;
          sy := ROOM_H / rows;
          tn := 0;
          for j2 := 0 to rows - 1 do
            for k := 0 to cols - 1 do
              begin
                tmp[tn].X := sx * (k + mgx);
                tmp[tn].Y := sy * (j2 + mgy);
                tmp[tn].Phi := LPHI;
                Inc(tn);
              end;
          // coarse 2 m evaluation grid
          s := 0; mn := 1e9; pn := 0;
          for ci := 0 to 12 do
            for cj := 0 to 8 do
              begin
                e := 0;
                for k := 0 to tn - 1 do
                  e := e + LampE(tmp[k].X, tmp[k].Y, ROOM_W * ci / 12, ROOM_H * cj / 8);
                s := s + e;
                if e < mn then mn := e;
                if e >= TARGET then pn := pn + 1;
              end;
          avg := s / (13 * 9);
          if avg > 1e-9 then u0 := mn / avg else u0 := 0;
          obj := (pn / (13 * 9)) * 100.0 + Min(u0, 0.8) * 15.0;
          if avg < TARGET then obj := obj - (TARGET - avg) * 2.0;
          if obj > best then
            begin
              best := obj; bn := tn; bRows := rows; bCols := cols;
              for k := 0 to tn - 1 do bx[k] := tmp[k];
            end;
        end;
    end;
  if bn > 0 then
    begin
      FLampN := bn;
      for k := 0 to bn - 1 do FLamps[k] := bx[k];
      FGridRows := bRows;
      FGridCols := bCols;
    end;
  FAutoN := FLampN;
  for k := 0 to FLampN - 1 do FAutoLamps[k] := FLamps[k];
  FAutoReady := True;
end;

function TLayaIlluminanceForm.AutoFieldAvg: Double;
begin
  CalcField;
  Result := FAvg;
end;

{ ------------------------------------------------------------------- draw --- }

function TLayaIlluminanceForm.ColOf(const E: Double): TColor;
const
  LV: array[0..4] of Double = (0, 120, 250, 380, 520);
  CR: array[0..4] of Integer = (26, 34, 58, 236, 228);
  CG: array[0..4] of Integer = (36, 106, 184, 198, 112);
  CB: array[0..4] of Integer = (92, 194, 118, 56, 38);
var
  i: Integer;
  f: Double;
begin
  if E <= LV[0] then begin Result := MakeRGB(CR[0], CG[0], CB[0]); Exit; end;
  for i := 1 to 4 do
    if E <= LV[i] then
      begin
        f := (E - LV[i - 1]) / (LV[i] - LV[i - 1]);
        Result := MakeRGB(Round(CR[i - 1] + (CR[i] - CR[i - 1]) * f),
                          Round(CG[i - 1] + (CG[i] - CG[i - 1]) * f),
                          Round(CB[i - 1] + (CB[i] - CB[i - 1]) * f));
        Exit;
      end;
  Result := MakeRGB(CR[4], CG[4], CB[4]);
end;

procedure TLayaIlluminanceForm.Render;
var
  cv: TCanvas;
  i, j, k, x, y, cw, ch: Integer;
  e: Double;
  lv, t: Double;
  pts: array[0..3] of TPoint;
  np: Integer;
  ax, ay, bx, by, cx2, cy2, dx2, dy2: Integer;
  vi, vj, vk, vl: Integer;

  // marching-squares edge crossing: one point per cell edge that straddles level
  procedure Edge(var np2: Integer; const x1, y1, v1, x2, y2, v2: Integer; const level: Double);
  begin
    if ((v1 < level) and (v2 >= level)) or ((v2 < level) and (v1 >= level)) then
      if np2 < 4 then
        begin
          if Abs(v2 - v1) < 1e-9 then t := 0.5 else t := (level - v1) / (v2 - v1);
          pts[np2].X := Round(x1 + (x2 - x1) * t);
          pts[np2].Y := Round(y1 + (y2 - y1) * t);
          Inc(np2);
        end;
  end;

begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := TColor($002B2B2B);
  cv.Pen.Width := 1;

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '照度 —— 灯摆在哪儿，角落里亮不亮');
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(16, 27, Format('%d 盏 %.0f lm 高天棚灯，装高 %.0f m，工作面 %.2f m；要求 %.0f lx、均匀度 ≥ %.1f；可以拖灯',
    [FLampN, LPHI, LMOUNT, LWORK, TARGET, UMIN]));

  cw := Round(ROOM_W * SCALE / NGX);
  ch := Round(ROOM_H * SCALE / NGY);

  // floor background
  cv.Brush.Color := TColor($00E8E6E2);
  cv.FillRect(Rect(GX0, GY0, GX0 + Round(ROOM_W * SCALE), GY0 + Round(ROOM_H * SCALE)));

  // illuminance heat map, one cell = mean of its four corners
  for i := 0 to NGX - 1 do
    for j := 0 to NGY - 1 do
      begin
        e := (FF[i, j] + FF[i + 1, j] + FF[i, j + 1] + FF[i + 1, j + 1]) / 4;
        cv.Brush.Color := ColOf(e);
        x := GX0 + i * cw;
        y := GY0 + j * ch;
        cv.FillRect(Rect(x, y, x + cw + 1, y + ch + 1));
      end;

  // contour lines; the 300 lx one is white and thick because it is the pass line
  for k := 0 to 4 do
    begin
      lv := LVS[k];
      if lv >= 300 - 1e-6 then
        begin
          cv.Pen.Color := TColor($00FFFFFF);
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Pen.Color := TColor($00606060);
          cv.Pen.Width := 1;
        end;
      for i := 0 to NGX - 1 do
        for j := 0 to NGY - 1 do
          begin
            ax := GX0 + i * cw;      ay := GY0 + j * ch;
            bx := ax + cw;           by := ay;
            cx2 := ax + cw;          cy2 := ay + ch;
            dx2 := ax;               dy2 := ay + ch;
            vi := Round(FF[i, j] * 100);
            vj := Round(FF[i + 1, j] * 100);
            vk := Round(FF[i + 1, j + 1] * 100);
            vl := Round(FF[i, j + 1] * 100);
            np := 0;
            Edge(np, ax, ay, vi, bx, by, vj, lv * 100);
            Edge(np, bx, by, vj, cx2, cy2, vk, lv * 100);
            Edge(np, cx2, cy2, vk, dx2, dy2, vl, lv * 100);
            Edge(np, dx2, dy2, vl, ax, ay, vi, lv * 100);
            if np = 2 then
              begin
                cv.MoveTo(pts[0].X, pts[0].Y);
                cv.LineTo(pts[1].X, pts[1].Y);
              end
            else if np = 4 then
              begin
                cv.MoveTo(pts[0].X, pts[0].Y);
                cv.LineTo(pts[1].X, pts[1].Y);
                cv.MoveTo(pts[2].X, pts[2].Y);
                cv.LineTo(pts[3].X, pts[3].Y);
              end;
          end;
    end;
  cv.Pen.Width := 1;

  // plan frame
  cv.Brush.Style := bsClear;
  cv.Pen.Color := TColor($00585858);
  cv.Rectangle(GX0, GY0, GX0 + Round(ROOM_W * SCALE), GY0 + Round(ROOM_H * SCALE));

  // metre ticks along the bottom
  cv.Font.Size := 8; cv.Font.Color := TColor($00707070);
  for i := 0 to 8 do
    begin
      x := GX0 + Round(i * 3 * SCALE);
      cv.Pen.Color := TColor($00909090);
      cv.MoveTo(x, GY0 + Round(ROOM_H * SCALE));
      cv.LineTo(x, GY0 + Round(ROOM_H * SCALE) + 4);
      cv.TextOut(x - 8, GY0 + Round(ROOM_H * SCALE) + 6, IntToStr(i * 3) + ' m');
    end;

  // lamps: ring + cross + label
  for k := 0 to FLampN - 1 do
    begin
      x := GX0 + Round(FLamps[k].X * SCALE);
      y := GY0 + Round(FLamps[k].Y * SCALE);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := clWhite;
      cv.Pen.Color := TColor($00303030);
      cv.Pen.Width := 2;
      cv.Ellipse(x - 8, y - 8, x + 8, y + 8);
      cv.Pen.Width := 1;
      cv.Pen.Color := TColor($00202020);
      cv.MoveTo(x - 5, y); cv.LineTo(x + 5, y);
      cv.MoveTo(x, y - 5); cv.LineTo(x, y + 5);
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7; cv.Font.Color := TColor($00303030);
      cv.TextOut(x + 9, y - 10, 'L' + IntToStr(k + 1));
    end;

  // legend colour band
  x := GX0;
  y := GY0 + Round(ROOM_H * SCALE) + 24;
  cv.Brush.Style := bsSolid;
  for i := 0 to 99 do
    begin
      e := i * 6.5;
      cv.Brush.Color := ColOf(e);
      cv.FillRect(Rect(x + i * 2, y, x + i * 2 + 2, y + 12));
    end;
  cv.Pen.Color := TColor($00808080);
  cv.Brush.Style := bsClear;
  cv.Rectangle(x, y, x + 200, y + 12);
  cv.Font.Size := 8; cv.Font.Color := TColor($00606060);
  for i := 0 to 4 do
    cv.TextOut(x + Round(i * 100 / 2) - 8, y + 15, IntToStr(i * 150));
  cv.TextOut(x + 210, y + 1, 'lx');

  // pass-line caption
  cv.Font.Size := 9; cv.Font.Color := TColor($00505050);
  cv.TextOut(GX0 + 250, y + 14, '白线圈 = ' + IntToStr(Round(TARGET)) + ' lx 达标线');

  // verdict in the blank area under the plan
  cv.Font.Size := 10; cv.Font.Style := [fsBold];
  if (FPassPct >= 90) and (FU0 >= UMIN) then
    cv.Font.Color := TColor($00306020)
  else
    cv.Font.Color := TColor($002020C0);
  cv.TextOut(GX0, GY0 + Round(ROOM_H * SCALE) + 74, VerdictText);

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaIlluminanceForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f', [FAvg]);
  lblV2.Caption := Format('%.0f', [FMin]);
  lblV3.Caption := Format('%.2f', [FU0]);
  lblV4.Caption := Format('%.0f%%', [FPassPct]);
end;

{ ------------------------------------------------------------------ housekeeping --- }

procedure TLayaIlluminanceForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('lamps|%d', [FLampN]));
    sl.Add(Format('avg|%.1f', [FAvg]));
    sl.Add(Format('min|%.1f', [FMin]));
    sl.Add(Format('u0|%.3f', [FU0]));
    sl.Add(Format('pass_pct|%.1f', [FPassPct]));
    sl.Add(Format('target|%.0f', [TARGET]));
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

procedure TLayaIlluminanceForm.SaveScreenshot;
var
  shot: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  shot := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, shot) then
    FLog.Write_('screenshot : ' + ExtractFileName(shot))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaIlluminanceForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

function TLayaIlluminanceForm.LocalKey: string;
begin
  if (FPassPct >= 90) and (FU0 >= UMIN) then Result := 'accept'
  else if FAvg >= TARGET then Result := 'move_lamp'
  else Result := 'add_lamp';
end;

function TLayaIlluminanceForm.VerdictText: string;
begin
  if (FPassPct >= 90) and (FU0 >= UMIN) then
    Result := Format('达标：平均 %.0f lx、均匀度 %.2f，可以签字验收', [FAvg, FU0])
  else if FAvg >= TARGET then
    Result := Format('平均够了（%.0f lx）但均匀度只有 %.2f：角落是黑的，挪灯位而不是加灯', [FAvg, FU0])
  else
    Result := Format('平均才 %.0f lx：灯总量不够，得加灯或换大功率', [FAvg]);
end;

{ --------------------------------------------------------------- interaction --- }

procedure TLayaIlluminanceForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  k, lx, ly: Integer;
begin
  if Button <> mbLeft then Exit;
  FDrag := -1;
  for k := 0 to FLampN - 1 do
    begin
      lx := GX0 + Round(FLamps[k].X * SCALE);
      ly := GY0 + Round(FLamps[k].Y * SCALE);
      if (Abs(X - lx) <= 11) and (Abs(Y - ly) <= 11) then
        begin
          FDrag := k;
          Break;
        end;
    end;
end;

procedure TLayaIlluminanceForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  mx, my: Double;
begin
  if FDrag < 0 then Exit;
  mx := (X - GX0) / SCALE;
  my := (Y - GY0) / SCALE;
  if mx < 0.4 then mx := 0.4;
  if mx > ROOM_W - 0.4 then mx := ROOM_W - 0.4;
  if my < 0.4 then my := 0.4;
  if my > ROOM_H - 0.4 then my := ROOM_H - 0.4;
  FLamps[FDrag].X := Round(mx * 10) / 10;
  FLamps[FDrag].Y := Round(my * 10) / 10;
  CalcField;
  Render;
  UpdateKpi;
end;

procedure TLayaIlluminanceForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDrag < 0 then Exit;
  LogLine(Format('drag      : L%d 挪到 %.1f, %.1f m → 平均 %.0f lx，均匀度 %.2f，达标 %.0f%%',
    [FDrag + 1, FLamps[FDrag].X, FLamps[FDrag].Y, FAvg, FU0, FPassPct]));
  FDrag := -1;
  SaveStatsCsv;
end;

procedure TLayaIlluminanceForm.btnS0Click(Sender: TObject);
begin
  LoadScene(0);
  Render; UpdateKpi;
  LogLine(Format('preset    : 原方案 8 盏 → 平均 %.0f lx，最低 %.0f，均匀度 %.2f，达标 %.0f%%',
    [FAvg, FMin, FU0, FPassPct]));
  SaveStatsCsv;
end;

procedure TLayaIlluminanceForm.btnS1Click(Sender: TObject);
begin
  LoadScene(1);
  Render; UpdateKpi;
  LogLine(Format('preset    : 撤掉后排两盏（%d 盏）→ 平均 %.0f lx，最低 %.0f，达标 %.0f%%',
    [FLampN, FAvg, FMin, FPassPct]));
  SaveStatsCsv;
end;

procedure TLayaIlluminanceForm.btnS2Click(Sender: TObject);
begin
  LoadScene(2);
  Render; UpdateKpi;
  LogLine(Format('preset    : 补成三排（%d 盏）→ 平均 %.0f lx，均匀度 %.2f，达标 %.0f%%',
    [FLampN, FAvg, FU0, FPassPct]));
  SaveStatsCsv;
end;

procedure TLayaIlluminanceForm.btnAutoClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  TLayaBusy.Show(Self, '正在重新排灯位…', '8 盏 × 48 个候选位置 × 两轮');
  FRunner.Start(@AutoWork, @AutoDone);
end;

procedure TLayaIlluminanceForm.AutoWork;
begin
  AutoPlace;
end;

procedure TLayaIlluminanceForm.AutoDone;
begin
  TLayaBusy.Hide(Self);
  CalcField;
  Render; UpdateKpi;
  LogLine(Format('auto      : 排灯完成 → 平均 %.0f lx，最低 %.0f，均匀度 %.2f，达标 %.0f%%',
    [FAvg, FMin, FU0, FPassPct]));
  SaveStatsCsv;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaIlluminanceForm.AttachService;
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

procedure TLayaIlluminanceForm.AttachWork;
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

procedure TLayaIlluminanceForm.AttachDone;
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

procedure TLayaIlluminanceForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaIlluminanceForm.btnAdviceClick(Sender: TObject);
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
    'A machine shop floor is 24 by 16 m. It has %d high-bay LED lamps of 24000 lumen each, ' +
    'mounted at 7 m over a work plane at 0.85 m. The lighting code wants 300 lux on the work plane ' +
    'and a uniformity (min/avg) of at least 0.45. Current measurement on a 0.5 m grid: average %.0f lux, ' +
    'minimum %.0f lux, uniformity %.2f, and only %.0f percent of the floor reaches 300 lux. ' +
    'Lamps can be moved freely or more lamps can be bought. ' +
    'Question: accept this layout, move the existing lamps, or add lamps?',
    [FLampN, FAvg, FMin, FU0, FPassPct]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'fix',
    'Decide what to do about the lighting layout, given a fixed code requirement and a fixed lamp count unless more are bought.');
  LayaChoiceOption(FQuestions.O['fix'], 'accept', 'The layout already meets the code, sign it off');
  LayaChoiceOption(FQuestions.O['fix'], 'move_lamp', 'Average is enough but the floor is uneven, move lamps');
  LayaChoiceOption(FQuestions.O['fix'], 'add_lamp', 'Total light is not enough, buy and add lamps');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在看照度和均匀度…）';
  TLayaBusy.Show(Self, '正在判该挪灯还是加灯…', '模型看数字，本机重算全场');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaIlluminanceForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaIlluminanceForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('fix');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 —— 以现场照度计为准';
  SaveStatsCsv;
end;

{ -------------------------------------------------------------------- form --- }

procedure TLayaIlluminanceForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LoadScene(0);
        LogLine(Format('selftest  : 原方案 %d 盏 → 平均 %.0f 最低 %.0f U0 %.2f 达标 %.0f%%（%s）',
          [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));
        LoadScene(1);
        LogLine(Format('selftest  : 撤两盏 %d 盏 → 平均 %.0f 最低 %.0f U0 %.2f 达标 %.0f%%（%s）',
          [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));
        LoadScene(2);
        LogLine(Format('selftest  : 加四盏 %d 盏 → 平均 %.0f 最低 %.0f U0 %.2f 达标 %.0f%%（%s）',
          [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));
        LoadScene(0);
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        FChart.SaveToFile(ExtractFilePath(Application.ExeName) + FBaseName + '_chart.png');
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

procedure TLayaIlluminanceForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FAutoReady := False;
  FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0; FDrag := -1;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  LoadScene(0);
  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil; FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : %d 盏，平均 %.0f lx，最低 %.0f，均匀度 %.2f，达标 %.0f%% → %s',
    [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaIlluminanceForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaIlluminanceForm.FormDestroy(Sender: TObject);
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

procedure TLayaIlluminanceForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaIlluminanceForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
