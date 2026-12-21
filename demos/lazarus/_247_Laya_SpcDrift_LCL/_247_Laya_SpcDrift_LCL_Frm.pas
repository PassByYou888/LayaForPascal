unit _247_Laya_SpcDrift_LCL_Frm;
// ============================================================================
//  _247_Laya_SpcDrift - control charts: which monitor catches the drift first?
//
//  Why this demo exists: quality says "nothing is out of limits, the points are
//  all inside", while the dimension has been creeping up for a week. A single
//  point 3-sigma chart barely reacts to a 1-sigma drift (it needs about forty
//  points); by the time it fires, several hundred parts are gone. EWMA and CUSUM
//  were designed for exactly this slow walk, but they are not free: tighten the
//  limits and you buy speed with nuisance alarms while the process is still in
//  control. This board feeds the same data to all three so speed and cost can be
//  argued with numbers.
//
//  Model: stable N(0,1) process with known sigma; from point 41 the mean shifts
//  up by delta sigma. Shewhart |z|>3, EWMA lambda 0.2 with limits
//  +/-3 sigma sqrt(lambda/(2-lambda)), tabular CUSUM k=0.5 h=4. Then 200 repeat
//  runs give the measured average lag and the in-control false alarm rate.
//
//  Port notes:
//    * the generator is a hand-rolled 32-bit LCG on Cardinal (Delphi 12's Random
//      no longer follows RandSeed). FPC wraps Cardinal multiply mod 2^32 the same
//      way, so the series - and the recorded seed in stats - stay identical;
//    * RGB() replaced by the local MakeRGB() packer;
//    * Min/Max on Integers come from Math; the Double overloads are used as is.
//
//  Files next to the exe (relative names only):
//      _247_Laya_SpcDrift_LCL_service.json / _run.log / _stats.csv / _screen.png
//      _247_Laya_SpcDrift_LCL_chart.png
//
//  Command line: -selftest     log three deltas, snapshot, exit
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

  NPT = 120;                // one run watches 120 consecutive parts
  DSTART = 40;              // 0-based: the shift starts at point 41
  NMON = 3;                 // Shewhart / EWMA / CUSUM
  MCG = 200;                // repeat runs

  CT_X0 = 56; CT_X1 = 616;
  PT0 = 26;                 // top of the first panel
  PHGT = 160;               // panel pitch, title included
  PLOTH = 120;              // plot height
  YSC: Double = 12.0;       // 1 sigma = 12 px, one ruler for all three panels

  EW_LAM: Double = 0.2;
  EW_LIM: Double = 1.0;     // 3*sqrt(lambda/(2-lambda)) ~ 1.0
  CU_K: Double = 0.5;
  CU_H: Double = 4.0;

  BAR_X0 = 96; BAR_MAX = 420;

type
  TLayaSpcDriftForm = class(TForm)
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
    lblMC: TLabel;
    btnDn: TButton;
    btnUp: TButton;
    btnReMC: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnDnClick(Sender: TObject);
    procedure btnUpClick(Sender: TObject);
    procedure btnReMCClick(Sender: TObject);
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

    FDelta: Double;
    FSeed: Cardinal;
    FZ: array[0..NPT - 1] of Double;
    FEW: array[0..NPT - 1] of Double;
    FCP: array[0..NPT - 1] of Double;
    FCN: array[0..NPT - 1] of Double;
    FA: array[0..NMON - 1] of Integer;

    FMCDone: Boolean;
    FMCLag: array[0..NMON - 1] of Double;
    FMCFalse: array[0..NMON - 1] of Double;
    FMCCaught: array[0..NMON - 1] of Integer;

    FLayaPick: string;
    FTopProb: Double;

    procedure LayoutAll;
    function  RandU: Double;
    function  Gauss: Double;
    procedure GenSeries(const Delta: Double; const Seed: Cardinal);
    procedure Analyze;
    procedure RunMC;
    procedure Render;
    procedure Panel(const cv: TCanvas; idx: Integer);
    procedure PanelBar(const cv: TCanvas; idx: Integer);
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
    procedure MCWork;
    procedure MCDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaSpcDriftForm: TLayaSpcDriftForm;

implementation

{$R *.lfm}

// Delphi's RGB() is a Windows macro; TColor is 0x00BBGGRR.
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ random --- }

function TLayaSpcDriftForm.RandU: Double;
begin
  // hand-rolled LCG on Cardinal: FPC wraps the multiply mod 2^32 like Delphi
  FSeed := FSeed * 1103515245 + 12345;
  Result := ((FSeed shr 16) and $7FFF) / 32768;
  if Result < 1E-9 then Result := 1E-9;
end;

function TLayaSpcDriftForm.Gauss: Double;
var
  u1, u2: Double;
begin
  u1 := RandU; u2 := RandU;
  Result := Sqrt(-2 * Ln(u1)) * Cos(2 * Pi * u2);
end;

procedure TLayaSpcDriftForm.GenSeries(const Delta: Double; const Seed: Cardinal);
var
  i: Integer;
begin
  FSeed := Seed;
  for i := 0 to NPT - 1 do
    begin
      FZ[i] := Gauss;
      if i >= DSTART then FZ[i] := FZ[i] + Delta;
    end;
end;

// First alarm index (1-based) of one monitor on one series; 0 = never alarmed.
function MonFirst(const z: array of Double; which: Integer): Integer;
var
  i, n: Integer;
  e, cp, cn: Double;
begin
  Result := 0; e := 0; cp := 0; cn := 0;
  n := Length(z);
  for i := 0 to n - 1 do
    begin
      if which = 0 then
        begin
          if Abs(z[i]) > 3.0 then begin Result := i + 1; Exit; end;
        end
      else if which = 1 then
        begin
          e := EW_LAM * z[i] + (1 - EW_LAM) * e;
          if Abs(e) > EW_LIM then begin Result := i + 1; Exit; end;
        end
      else
        begin
          cp := cp + z[i] - CU_K; if cp < 0 then cp := 0;
          cn := cn + z[i] + CU_K; if cn > 0 then cn := 0;
          if (cp > CU_H) or (cn < -CU_H) then begin Result := i + 1; Exit; end;
        end;
    end;
end;

procedure TLayaSpcDriftForm.Analyze;
var
  i: Integer;
  e, cp, cn: Double;
begin
  e := 0; cp := 0; cn := 0;
  for i := 0 to NPT - 1 do
    begin
      e := EW_LAM * FZ[i] + (1 - EW_LAM) * e;
      FEW[i] := e;
      cp := cp + FZ[i] - CU_K; if cp < 0 then cp := 0;
      cn := cn + FZ[i] + CU_K; if cn > 0 then cn := 0;
      FCP[i] := cp; FCN[i] := cn;
    end;
  for i := 0 to NMON - 1 do
    FA[i] := MonFirst(FZ, i);
end;

procedure TLayaSpcDriftForm.RunMC;
var
  g, i, first: Integer;
  z: array[0..NPT - 1] of Double;
  sum: array[0..NMON - 1] of Double;
  fals: array[0..NMON - 1] of Integer;
  caut: array[0..NMON - 1] of Integer;
  m: Integer;
  lag: Integer;
begin
  for m := 0 to NMON - 1 do begin sum[m] := 0; fals[m] := 0; caut[m] := 0; end;

  for g := 0 to MCG - 1 do
    begin
      FSeed := Cardinal(20261209 + g * 7919);
      for i := 0 to NPT - 1 do
        begin
          z[i] := Gauss;
          if i >= DSTART then z[i] := z[i] + FDelta;
        end;
      for m := 0 to NMON - 1 do
        begin
          first := MonFirst(z, m);
          if first = 0 then
            begin
              sum[m] := sum[m] + (NPT - DSTART);   // a miss counts as the full 80 points
              Inc(caut[m]);
            end
          else if first <= DSTART then
            Inc(fals[m])                          // alarmed before the shift = false alarm
          else
            begin
              lag := first - DSTART;
              sum[m] := sum[m] + lag;
              Inc(caut[m]);
            end;
        end;
    end;

  for m := 0 to NMON - 1 do
    begin
      FMCLag[m] := sum[m] / (MCG - fals[m]);   // mean lag over the non-false-alarm runs
      if FMCFalse[m] < 0 then FMCFalse[m] := 0;
      FMCFalse[m] := fals[m] / MCG;
      FMCCaught[m] := caut[m];
    end;
  FMCDone := True;
end;

{ ------------------------------------------------------------------- draw --- }

function MonName(idx: Integer): string;
begin
  case idx of
    0: Result := '单点 3σ';
    1: Result := 'EWMA λ0.2';
  else Result := 'CUSUM k0.5 h4';
  end;
end;

function MonColor(idx: Integer): TColor;
begin
  case idx of
    0: Result := MakeRGB(96, 116, 150);
    1: Result := MakeRGB(46, 134, 134);
  else Result := MakeRGB(206, 126, 46);
  end;
end;

procedure TLayaSpcDriftForm.Render;
var
  cv: TCanvas;
  i: Integer;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('同一份 %d 个点，三种监控器：均值上移 %.2fσ，第 %d 点起漂移',
    [NPT, FDelta, DSTART + 1]));

  for i := 0 to NMON - 1 do Panel(cv, i);

  // ---- bottom: who caught it first ----
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00505050);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 488, '谁先抓到（漂移起点之后第几个点报的，越短越好）');

  for i := 0 to NMON - 1 do PanelBar(cv, i);

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaSpcDriftForm.Panel(const cv: TCanvas; idx: Integer);
var
  panTop, y0, y1, ymid, x, y, i, px: Integer;
  v, lag: Integer;
  col: TColor;
begin
  panTop := PT0 + idx * PHGT;
  y0 := panTop + 18;
  y1 := y0 + PLOTH;
  ymid := (y0 + y1) div 2;
  col := MonColor(idx);

  // title + verdict of this monitor
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := col;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, panTop, MonName(idx));

  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  if FA[idx] = 0 then
    cv.TextOut(140, panTop, '120 个点都没报 —— 这条漂移它看不见')
  else if FA[idx] <= DSTART then
    cv.TextOut(140, panTop, Format('第 %d 点就报了，可那时还没漂 —— 是假报', [FA[idx]]))
  else
    cv.TextOut(140, panTop, Format('第 %d 点报（漂移后 %d 个点）', [FA[idx], FA[idx] - DSTART]));

  // backdrop + frame
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 252, 253);
  cv.FillRect(Rect(CT_X0, y0, CT_X1, y1));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(226, 228, 232);
  cv.Pen.Width := 1;
  cv.Rectangle(CT_X0, y0, CT_X1 + 1, y1 + 1);

  // sigma grid at +/-1..4
  cv.Pen.Style := psDot;
  cv.Pen.Color := MakeRGB(232, 234, 238);
  for v := -4 to 4 do
    if v <> 0 then
      begin
        y := ymid - Round(v * YSC);
        cv.MoveTo(CT_X0 + 1, y); cv.LineTo(CT_X1 - 1, y);
      end;
  cv.Pen.Style := psSolid;

  // centre line
  cv.Pen.Color := MakeRGB(190, 192, 198);
  cv.Pen.Width := 1;
  cv.MoveTo(CT_X0 + 1, ymid); cv.LineTo(CT_X1 - 1, ymid);

  // control limits
  cv.Pen.Color := MakeRGB(210, 120, 116);
  cv.Pen.Style := psDash;
  if idx = 0 then
    begin
      cv.MoveTo(CT_X0 + 1, ymid - Round(3 * YSC)); cv.LineTo(CT_X1 - 1, ymid - Round(3 * YSC));
      cv.MoveTo(CT_X0 + 1, ymid + Round(3 * YSC)); cv.LineTo(CT_X1 - 1, ymid + Round(3 * YSC));
    end
  else if idx = 1 then
    begin
      cv.MoveTo(CT_X0 + 1, ymid - Round(EW_LIM * YSC)); cv.LineTo(CT_X1 - 1, ymid - Round(EW_LIM * YSC));
      cv.MoveTo(CT_X0 + 1, ymid + Round(EW_LIM * YSC)); cv.LineTo(CT_X1 - 1, ymid + Round(EW_LIM * YSC));
    end
  else
    begin
      cv.MoveTo(CT_X0 + 1, ymid - Round(CU_H * YSC)); cv.LineTo(CT_X1 - 1, ymid - Round(CU_H * YSC));
      cv.MoveTo(CT_X0 + 1, ymid + Round(CU_H * YSC)); cv.LineTo(CT_X1 - 1, ymid + Round(CU_H * YSC));
    end;
  cv.Pen.Style := psSolid;

  // vertical line at the shift start
  px := CT_X0 + Round((DSTART / (NPT - 1)) * (CT_X1 - CT_X0));
  cv.Pen.Color := MakeRGB(70, 160, 96);
  cv.Pen.Style := psDash;
  cv.MoveTo(px, y0 + 1); cv.LineTo(px, y1 - 1);
  cv.Pen.Style := psSolid;

  // traces
  if idx = 2 then
    begin
      // CUSUM: the upper accumulator, cut off shortly after it alarms so it
      // cannot paint over the whole frame
      cv.Pen.Width := 2;
      cv.Pen.Color := MakeRGB(220, 150, 70);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          if (FA[idx] > 0) and (i > FA[idx] + 2) then Break;
          y := ymid - Round(Min(FCP[i], 4.3) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Color := MakeRGB(150, 120, 200);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(FCN[i], -4.3) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Width := 1;
    end
  else if idx = 1 then
    begin
      cv.Pen.Width := 2;
      cv.Pen.Color := col;
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(-4.4, Min(4.4, FEW[i])) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Pen.Width := 1;
    end
  else
    begin
      cv.Pen.Width := 1;
      cv.Pen.Color := MakeRGB(150, 160, 178);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(-4.4, Min(4.4, FZ[i])) * YSC);
          if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
        end;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(96, 116, 150);
      for i := 0 to NPT - 1 do
        begin
          x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
          y := ymid - Round(Max(-4.4, Min(4.4, FZ[i])) * YSC);
          cv.Ellipse(x - 1, y - 1, x + 2, y + 2);
        end;
      cv.Brush.Style := bsClear;
    end;

  // ring the alarm point
  if (FA[idx] > 0) and (FA[idx] <= NPT) then
    begin
      i := FA[idx] - 1;
      x := CT_X0 + Round((i / (NPT - 1)) * (CT_X1 - CT_X0));
      if idx = 2 then
        begin
          v := Round(Min(FCP[i], 4.3));
          if FCN[i] < -CU_H then v := Round(Max(FCN[i], -4.3));
        end
      else if idx = 1 then
        v := Round(Max(-4.4, Min(4.4, FEW[i])))
      else
        v := Round(Max(-4.4, Min(4.4, FZ[i])));
      y := ymid - Round(v * YSC);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := clWhite;
      cv.Pen.Color := MakeRGB(200, 60, 56);
      cv.Pen.Width := 2;
      cv.Ellipse(x - 5, y - 5, x + 6, y + 6);
      cv.Brush.Color := MakeRGB(200, 60, 56);
      cv.Ellipse(x - 2, y - 2, x + 3, y + 3);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(170, 50, 46);
      if idx = 0 then cv.TextOut(Min(x + 10, CT_X1 - 40), y - 16, '报')
      else cv.TextOut(Min(x + 10, CT_X1 - 40), y + 6, '报');
    end;

  // left axis ticks
  cv.Font.Size := 7;
  cv.Font.Color := TColor($00808080);
  cv.Brush.Style := bsClear;
  if idx = 0 then
    begin
      cv.TextOut(CT_X0 - 20, ymid - Round(3 * YSC) - 5, '+3');
      cv.TextOut(CT_X0 - 20, ymid - 5, '0');
      cv.TextOut(CT_X0 - 20, ymid + Round(3 * YSC) - 5, '-3');
    end
  else if idx = 1 then
    begin
      cv.TextOut(CT_X0 - 22, ymid - Round(EW_LIM * YSC) - 5, '+1.0');
      cv.TextOut(CT_X0 - 20, ymid - 5, '0');
      cv.TextOut(CT_X0 - 22, ymid + Round(EW_LIM * YSC) - 5, '-1.0');
    end
  else
    begin
      cv.TextOut(CT_X0 - 20, ymid - Round(CU_H * YSC) - 5, '+4');
      cv.TextOut(CT_X0 - 20, ymid - 5, '0');
      cv.TextOut(CT_X0 - 20, ymid + Round(CU_H * YSC) - 5, '-4');
    end;
  cv.TextOut(CT_X1 - 26, y1 + 2, IntToStr(NPT));
  cv.TextOut(CT_X0 - 4, y1 + 2, '1');
end;

procedure TLayaSpcDriftForm.PanelBar(const cv: TCanvas; idx: Integer);
var
  y, lag, w, best: Integer;
  i: Integer;
  col: TColor;
  txt: string;
begin
  y := 500 + idx * 16;
  col := MonColor(idx);

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, y, MonName(idx));

  best := -1;
  for i := 0 to NMON - 1 do
    if (FA[i] > DSTART) and ((best < 0) or (FA[i] < FA[best])) then best := i;

  if (FA[idx] = 0) then
    begin
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(150, 150, 150);
      cv.Brush.Style := bsClear;
      cv.TextOut(BAR_X0 + 4, y + 1, '没抓到（120 个点都过去了）');
      Exit;
    end;

  if FA[idx] <= DSTART then
    lag := 0
  else
    lag := FA[idx] - DSTART;

  w := Round(lag / 60 * BAR_MAX);
  if w < 3 then w := 3;

  cv.Brush.Style := bsSolid;
  if idx = best then cv.Brush.Color := col else cv.Brush.Color := MakeRGB(206, 210, 218);
  cv.FillRect(Rect(BAR_X0, y + 2, BAR_X0 + w, y + 14));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := col;
  cv.Brush.Style := bsClear;
  if FA[idx] <= DSTART then
    cv.TextOut(BAR_X0 + w + 6, y, '假报（稳定段就弹了）')
  else
    begin
      txt := Format('%d 点', [lag]);
      if (best >= 0) and (FA[idx] = FA[best]) then txt := txt + '  ← 最快';
      cv.TextOut(BAR_X0 + w + 6, y, txt);
    end;
end;

procedure TLayaSpcDriftForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.2fσ', [FDelta]);
  if FA[0] = 0 then lblV2.Caption := '没报'
  else if FA[0] <= DSTART then lblV2.Caption := '假报'
  else lblV2.Caption := '第 ' + IntToStr(FA[0]) + ' 点';
  if FA[1] = 0 then lblV3.Caption := '没报'
  else if FA[1] <= DSTART then lblV3.Caption := '假报'
  else lblV3.Caption := '第 ' + IntToStr(FA[1]) + ' 点';
  if FA[2] = 0 then lblV4.Caption := '没报'
  else if FA[2] <= DSTART then lblV4.Caption := '假报'
  else lblV4.Caption := '第 ' + IntToStr(FA[2]) + ' 点';

  if FMCDone then
    lblMC.Caption := Format('200 组重复：CUSUM 平均滞后 %.0f 点，稳定段假报 %d 组（%.0f%%）',
      [FMCLag[2], Round(FMCFalse[2] * MCG), FMCFalse[2] * 100])
  else
    lblMC.Caption := '200 组重复：还没跑（点【重跑 200 组】）';
end;

{ ---------------------------------------------------------------- persistence --- }

procedure TLayaSpcDriftForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('delta|%.3f', [FDelta]));
    sl.Add(Format('seed|%u', [FSeed]));
    sl.Add(Format('first_shewhart|%d', [FA[0]]));
    sl.Add(Format('first_ewma|%d', [FA[1]]));
    sl.Add(Format('first_cusum|%d', [FA[2]]));
    sl.Add(Format('mc_lag_shewhart|%.2f', [FMCLag[0]]));
    sl.Add(Format('mc_lag_ewma|%.2f', [FMCLag[1]]));
    sl.Add(Format('mc_lag_cusum|%.2f', [FMCLag[2]]));
    sl.Add(Format('mc_false_cusum|%.3f', [FMCFalse[2]]));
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

procedure TLayaSpcDriftForm.SaveScreenshot;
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

procedure TLayaSpcDriftForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

function TLayaSpcDriftForm.LocalKey: string;
begin
  // the decision follows the 200-run average lag: one lucky catch is not a
  // process; the shop cares how long it usually takes
  if FMCDone then
    begin
      if FMCFalse[2] > 0.35 then Result := 'recalibrate'
      else if FMCLag[2] <= 15 then Result := 'stop'
      else Result := 'watch';
    end
  else
    begin
      if (FA[2] > DSTART) and (FA[2] - DSTART <= 15) then Result := 'stop'
      else Result := 'watch';
    end;
end;

function TLayaSpcDriftForm.VerdictText: string;
var
  lagS, lagE, lagC: Integer;
  sS: string;
begin
  if FA[0] = 0 then lagS := 999 else lagS := FA[0] - DSTART;
  if FA[1] = 0 then lagE := 999 else lagE := FA[1] - DSTART;
  if FA[2] = 0 then lagC := 999 else lagC := FA[2] - DSTART;
  if lagS > 900 then sS := '等到 120 点都没报' else sS := IntToStr(lagS) + ' 点';

  if FMCDone and (FMCFalse[2] > 0.35) then
    Result := Format('CUSUM 看着快，可 %d 组里有 %d 组在稳定段就假报：先把 h 调回 4.5 或查数据纯度',
      [MCG, Round(FMCFalse[2] * MCG)])
  else if FMCDone and (FMCLag[2] <= 15) then
    Result := Format('200 组里平均 %.0f 点就抓到，单点图这份数据要 %s —— 别等超差，现在就停线调机',
      [FMCLag[2], sS])
  else if lagC <= 40 then
    Result := Format('CUSUM 要 %d 点才抓到，δ 还偏小：先加抽检频次盯着', [lagC])
  else
    Result := Format('三种监控器都没及时抓到（δ=%.2fσ 太小）：只能靠加密集抽检或改测量分辨率', [FDelta]);
end;

{ --------------------------------------------------------------- interaction --- }

procedure TLayaSpcDriftForm.btnUpClick(Sender: TObject);
begin
  FDelta := FDelta + 0.25;
  if FDelta > 3.0 then FDelta := 3.0;
  GenSeries(FDelta, 20261209);
  Analyze;
  FMCDone := False;
  Render; UpdateKpi;
  LogLine(Format('delta     : %.2fσ → 单点 %d / EWMA %d / CUSUM %d', [FDelta, FA[0], FA[1], FA[2]]));
  SaveStatsCsv;
end;

procedure TLayaSpcDriftForm.btnDnClick(Sender: TObject);
begin
  FDelta := FDelta - 0.25;
  if FDelta < 0.25 then FDelta := 0.25;
  GenSeries(FDelta, 20261209);
  Analyze;
  FMCDone := False;
  Render; UpdateKpi;
  LogLine(Format('delta     : %.2fσ → 单点 %d / EWMA %d / CUSUM %d', [FDelta, FA[0], FA[1], FA[2]]));
  SaveStatsCsv;
end;

procedure TLayaSpcDriftForm.btnReMCClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  TLayaBusy.Show(Self, '正在跑 200 组…', '每组 120 个点，三种监控器各算一遍');
  FRunner.Start(@MCWork, @MCDone);
end;

procedure TLayaSpcDriftForm.MCWork;
begin
  RunMC;
end;

procedure TLayaSpcDriftForm.MCDone;
begin
  TLayaBusy.Hide(Self);
  Render; UpdateKpi;
  LogLine(Format('mc        : δ=%.2fσ，200 组 → 单点 %.0f / EWMA %.0f / CUSUM %.0f 点；CUSUM 假报 %.0f%%',
    [FDelta, FMCLag[0], FMCLag[1], FMCLag[2], FMCFalse[2] * 100]));
  SaveStatsCsv;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaSpcDriftForm.AttachService;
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

procedure TLayaSpcDriftForm.AttachWork;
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

procedure TLayaSpcDriftForm.AttachDone;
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

procedure TLayaSpcDriftForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaSpcDriftForm.btnAdviceClick(Sender: TObject);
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
    'A dimension on a grinding line is charted against a stable baseline with known sigma. ' +
    'From the 41st of 120 consecutive parts the process mean has shifted upward by %.2f sigma. ' +
    'Three monitors watch the same 120 points: (1) a classical individual-point chart with ' +
    '3-sigma limits, which first alarms at point %d; (2) an EWMA chart with lambda 0.2 and ' +
    'limits of plus/minus 3 sigma times sqrt(lambda/(2-lambda)), first alarm at point %d; ' +
    '(3) a tabular CUSUM with k = 0.5 sigma and h = 4 sigma, first alarm at point %d ' +
    '(0 means it never alarmed). Over %d repeated runs the average detection lag after the ' +
    'shift is %.0f points for CUSUM, and in %.0f percent of the runs CUSUM false-alarmed ' +
    'while the process was still in control. Question: should the shop stop the line and ' +
    'adjust the machine now, keep sampling and watch, or recalibrate the limits first?',
    [FDelta, FA[0], FA[1], FA[2], MCG, FMCLag[2], FMCFalse[2] * 100]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Decide what the quality engineer should do now, balancing scrap risk against nuisance alarms.');
  LayaChoiceOption(FQuestions.O['act'], 'stop', 'Stop the line and adjust the machine now');
  LayaChoiceOption(FQuestions.O['act'], 'watch', 'Keep sampling, the shift is too small to act on');
  LayaChoiceOption(FQuestions.O['act'], 'recalibrate', 'The limits or the data are wrong, recalibrate first');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在算这笔账…）';
  TLayaBusy.Show(Self, '正在判停线还是继续抽…', '模型看检出时间，本机重算 200 组');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaSpcDriftForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaSpcDriftForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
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
      '本机：' + LocalKey + LineEnding + '不一致 —— 以 200 组的平均滞后为准';
  SaveStatsCsv;
end;

{ -------------------------------------------------------------------- form --- }

procedure TLayaSpcDriftForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        RunMC;
        LogLine(Format('selftest  : δ=%.2f → 单点 %d / EWMA %d / CUSUM %d；200 组滞后 %.0f/%.0f/%.0f，CUSUM 假报 %.0f%%（%s）',
          [FDelta, FA[0], FA[1], FA[2], FMCLag[0], FMCLag[1], FMCLag[2], FMCFalse[2] * 100, LocalKey]));

        FDelta := 0.5; GenSeries(FDelta, 20261209); Analyze; FMCDone := False; RunMC;
        LogLine(Format('selftest  : δ=0.50 → 单点 %d / EWMA %d / CUSUM %d；200 组滞后 %.0f/%.0f/%.0f（%s）',
          [FA[0], FA[1], FA[2], FMCLag[0], FMCLag[1], FMCLag[2], LocalKey]));

        FDelta := 2.0; GenSeries(FDelta, 20261209); Analyze; FMCDone := False; RunMC;
        LogLine(Format('selftest  : δ=2.00 → 单点 %d / EWMA %d / CUSUM %d；200 组滞后 %.0f/%.0f/%.0f（%s）',
          [FA[0], FA[1], FA[2], FMCLag[0], FMCLag[1], FMCLag[2], LocalKey]));

        FDelta := 1.0; GenSeries(FDelta, 20261209); Analyze; FMCDone := False; RunMC;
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

procedure TLayaSpcDriftForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FMCDone := False;
  FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FDelta := 1.0;
  FSeed := 20261209;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  GenSeries(FDelta, FSeed);
  Analyze;
  RunMC;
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

  LogLine(Format('start     : δ=%.2fσ，单点 %d / EWMA %d / CUSUM %d → %s',
    [FDelta, FA[0], FA[1], FA[2], LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSpcDriftForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaSpcDriftForm.FormDestroy(Sender: TObject);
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

procedure TLayaSpcDriftForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaSpcDriftForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
