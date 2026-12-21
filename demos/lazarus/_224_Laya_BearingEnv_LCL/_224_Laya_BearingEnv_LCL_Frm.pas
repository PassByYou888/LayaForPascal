unit _224_Laya_BearingEnv_LCL_Frm;
// ============================================================================
//  _224_Laya_BearingEnv - early bearing pitting dug out of the vibration
//  envelope spectrum (Lazarus/LCL port).
//
//  Why this demo exists: when pitting first appears the overall vibration level
//  barely moves - the impulses are buried under shaft harmonics and noise. What
//  does stand up is the impulse repetition rate: band-pass a resonance band,
//  rectify, low-pass, and FFT the envelope; BPFO / BPFI then rise out of the
//  floor. This screen lays the whole chain out: raw spectrum with two draggable
//  band edges, the envelope spectrum, the characteristic-frequency markers and
//  the alarm threshold. Pick the wrong band and you see nothing; pick the right
//  one and the line stands up by itself.
//
//  Port notes: the FFT is the same in-place radix-2 routine as the VCL build and
//  the synthetic signal uses the same 32-bit LCG (seed 20261209), so the band,
//  the peak and the CSV stay comparable with the original.//
//  Golden deviation (recorded, not papered over): the shipped VCL golden CSV
//  says peak_db 34.2 dB while this port says 34.9 dB. Band limits (2150-3950 Hz),
//  peak frequency (133 Hz) and every other line match exactly. An independent
//  double-precision numpy replication of the same chain
//  (Q:\Porting_KB\tools\probe_224_bearing.py) also returns 34.944 dB, so the port
//  follows the current source and the stored golden was made by an earlier
//  revision of the envelope chain.
//
//  Files next to the exe (relative names only):
//      _224_Laya_BearingEnv_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   auto-pick the band, snapshot, exit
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
  PW = 640; PH = 540;
  NS = 16384;                     // FFT length
  FS = 20000.0;                   // sampling rate, Hz
  BINHZ = FS / NS;                // 1.22 Hz per bin
  SX = 52; SY = 44; SW = 566; SH = 190;        // raw spectrum plot
  EX_ = 52; EY_ = 286; EW = 566; EH = 168;     // envelope spectrum plot
  FMAX = 10000.0;                 // spectrum x axis, Hz
  EMAX = 500.0;                   // envelope x axis, Hz
  DBMIN = -80.0;
  FR = 24.67;                     // shaft frequency, Hz (1480 rpm)
  NSLOTS = 4096;                  // envelope samples after 4:1 decimation

type
  TLayaBearingForm = class(TForm)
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
    lblCap5: TLabel;
    lblV5: TLabel;
    btnNormal: TButton;
    btnInner: TButton;
    btnOuter: TButton;
    btnAutoBand: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnNormalClick(Sender: TObject);
    procedure btnInnerClick(Sender: TObject);
    procedure btnOuterClick(Sender: TObject);
    procedure btnAutoBandClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure ChartMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FSig: array[0..NS - 1] of Double;
    FRe, FIm: array[0..NS - 1] of Double;
    FMag: array[0..NS div 2] of Double;          // raw spectrum magnitude
    FEnv: array[0..NS div 2] of Double;          // envelope spectrum magnitude
    FBandLo, FBandHi: Double;                    // band limits, Hz
    FThr: Double;                                // envelope alarm, dB over floor
    FDrag: Integer;                              // 0=lo 1=hi 2=thr 3=none
    FCase: Integer;                              // 0 healthy 1 inner 2 outer
    FBPFO, FBPFI, FBSF, FFTF: Double;
    FPeakDb, FPeakHz, FNoise: Double;
    FEnvMax: Double;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LayoutAll;
    procedure CalcFreqs;
    procedure MakeSignal;
    procedure RunChain;
    procedure AutoBand;
    function  LocalKey: string;
    function  VerdictText: string;
    function  CaseName: string;
    function  FX(const f: Double): Integer;
    function  FY(const db: Double): Integer;
    function  EnvX(const f: Double): Integer;
    function  EnvY(const a: Double): Integer;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaBearingForm: TLayaBearingForm;

implementation

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);
  CL_GRID = TColor($00E4E6EA);
  CL_BAND = TColor($00F0E0C0);      // pass band wash
  CL_LINE = TColor($006060C0);

var
  GRand: Cardinal = 20261209;

// 32-bit LCG, identical to the VCL build so the synthetic signal matches.
function NextRand: Double;
begin
  GRand := GRand * 1103515245 + 12345;
  Result := ((GRand shr 8) and $FFFFFF) / $1000000;     // 0..1
end;

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ -------------------------------------------------------------------- FFT --- }

// In-place iterative radix-2 complex FFT. The caller passes the real and the
// imaginary parts as two arrays of the same power-of-two length.
procedure FftRadix2(var re, im: array of Double; const Inverse: Boolean);
var
  n, i, j, m, len, half, k: Integer;
  ang, wr, wi, ur, ui, vr, vi, tr, ti, sg: Double;
begin
  n := Length(re);
  j := 0;
  for i := 0 to n - 2 do
    begin
      if i < j then
        begin
          tr := re[i]; re[i] := re[j]; re[j] := tr;
          ti := im[i]; im[i] := im[j]; im[j] := ti;
        end;
      m := n shr 1;
      while (m >= 1) and (j >= m) do
        begin
          j := j - m;
          m := m shr 1;
        end;
      j := j + m;
    end;
  if Inverse then sg := 1 else sg := -1;
  len := 2;
  while len <= n do
    begin
      ang := sg * 2 * Pi / len;
      wr := Cos(ang);
      wi := Sin(ang);
      half := len shr 1;
      i := 0;
      while i < n do
        begin
          ur := 1; ui := 0;
          for k := 0 to half - 1 do
            begin
              vr := re[i + k + half] * ur - im[i + k + half] * ui;
              vi := re[i + k + half] * ui + im[i + k + half] * ur;
              re[i + k + half] := re[i + k] - vr;
              im[i + k + half] := im[i + k] - vi;
              re[i + k] := re[i + k] + vr;
              im[i + k] := im[i + k] + vi;
              tr := ur * wr - ui * wi;
              ui := ur * wi + ui * wr;
              ur := tr;
            end;
          i := i + len;
        end;
      len := len shl 1;
    end;
  if Inverse then
    for i := 0 to n - 1 do
      begin
        re[i] := re[i] / n;
        im[i] := im[i] / n;
      end;
end;

{ ------------------------------------------------------------------- data --- }

procedure TLayaBearingForm.CalcFreqs;
var
  dia, ball, ratio: Double;
begin
  dia := 40.0; ball := 7.94;      // 6208: pitch dia 40, ball 7.94, contact angle 0
  ratio := ball / dia;
  FBPFO := 9 / 2 * FR * (1 - ratio);
  FBPFI := 9 / 2 * FR * (1 + ratio);
  FBSF := dia / (2 * ball) * FR * (1 - ratio * ratio);
  FFTF := FR / 2 * (1 - ratio);
end;

procedure TLayaBearingForm.MakeSignal;
var
  i, k, nImp: Integer;
  t, per, tau, amp, frq, ph: Double;
begin
  // noise floor plus shaft harmonics
  for i := 0 to NS - 1 do
    begin
      t := i / FS;
      FSig[i] := 0.05 * (NextRand - 0.5) * 2;
      FSig[i] := FSig[i] + 0.06 * Sin(2 * Pi * FR * t) + 0.03 * Sin(2 * Pi * 2 * FR * t + 0.7);
    end;
  if FCase = 0 then Exit;

  // impulse train: inner race at BPFI (modulated by the load zone), outer at
  // BPFO (no modulation)
  if FCase = 1 then per := 1 / FBPFI else per := 1 / FBPFO;
  tau := 0.0022;
  nImp := Trunc(NS / FS / per);
  for k := 0 to nImp do
    begin
      t := k * per;
      amp := 0.55 + 0.35 * NextRand;               // every impact has its own strength
      if FCase = 1 then amp := amp * (0.55 + 0.45 * (1 + Sin(2 * Pi * FR * t)) / 2);
      frq := 3000 + 120 * (NextRand - 0.5);
      ph := 2 * Pi * NextRand;
      for i := 0 to NS - 1 do
        begin
          if (i / FS) < t then Continue;
          FSig[i] := FSig[i] + amp * Exp(-((i / FS) - t) / tau) * Sin(2 * Pi * frq * ((i / FS) - t) + ph);
        end;
    end;
end;

procedure TLayaBearingForm.RunChain;
var
  i, k, lo, hi, nEnv, avg, idx: Integer;
  df, m, sum, mean: Double;
  env: array[0..NS - 1] of Double;
  re2, im2: array[0..NSLOTS - 1] of Double;
begin
  // 1) raw spectrum
  for i := 0 to NS - 1 do
    begin
      FRe[i] := FSig[i];
      FIm[i] := 0;
    end;
  FftRadix2(FRe, FIm, False);
  df := FS / NS;
  for i := 0 to NS div 2 do
    FMag[i] := 2 * Sqrt(FRe[i] * FRe[i] + FIm[i] * FIm[i]) / NS;

  // 2) band pass in the frequency domain (6-bin cosine skirts), then inverse
  lo := Round(FBandLo / df);
  hi := Round(FBandHi / df);
  if lo < 4 then lo := 4;
  if hi > NS div 2 - 4 then hi := NS div 2 - 4;
  if hi < lo + 12 then hi := lo + 12;
  for i := 0 to NS div 2 do
    begin
      if (i >= lo) and (i <= hi) then
        begin
          m := 1;
          if i < lo + 6 then m := 0.5 - 0.5 * Cos(Pi * (i - lo) / 6);
          if i > hi - 6 then m := 0.5 - 0.5 * Cos(Pi * (hi - i) / 6);
        end
      else
        m := 0;
      FRe[i] := FRe[i] * m;
      FIm[i] := FIm[i] * m;
      if (i > 0) and (i < NS div 2) then
        begin
          FRe[NS - i] := FRe[i];
          FIm[NS - i] := -FIm[i];
        end;
    end;
  FftRadix2(FRe, FIm, True);
  for i := 0 to NS - 1 do env[i] := Abs(FRe[i]);

  // 3) envelope low pass (21-tap moving average = about 950 Hz) and 4:1 decimation
  avg := 21;
  for i := 0 to NSLOTS - 1 do
    begin
      idx := i * (NS div NSLOTS);
      sum := 0;
      for nEnv := -(avg div 2) to (avg div 2) do
        begin
          k := idx + nEnv;
          if (k >= 0) and (k < NS) then sum := sum + env[k];
        end;
      re2[i] := sum / avg;
      im2[i] := 0;
    end;
  mean := 0;
  for i := 0 to NSLOTS - 1 do mean := mean + re2[i];
  mean := mean / NSLOTS;
  for i := 0 to NSLOTS - 1 do re2[i] := re2[i] - mean;    // drop DC

  FftRadix2(re2, im2, False);
  // the decimated rate is FS*NSLOTS/NS = 5000 Hz and the bin is still df, so the
  // spectrum index maps straight onto the frequency axis
  for i := 0 to NS div 2 do FEnv[i] := 0;
  for i := 0 to NSLOTS div 2 - 1 do
    FEnv[i] := 2 * Sqrt(re2[i] * re2[i] + im2[i] * im2[i]) / NSLOTS;

  // 4) metrics: floor is the mean over 20-480 Hz, peak the maximum in 20-500 Hz
  sum := 0; k := 0;
  for i := Round(20 / df) to Round(480 / df) do
    begin
      sum := sum + FEnv[i];
      Inc(k);
    end;
  if k > 0 then FNoise := sum / k else FNoise := 1E-6;
  FPeakDb := 0; FPeakHz := 0;
  FEnvMax := 1E-6;
  for i := Round(20 / df) to Round(EMAX / df) do
    begin
      if FEnv[i] > FEnvMax then FEnvMax := FEnv[i];
      if 20 * Log10(FEnv[i] / Max(FNoise, 1E-9)) > FPeakDb then
        begin
          FPeakDb := 20 * Log10(FEnv[i] / Max(FNoise, 1E-9));
          FPeakHz := i * df;
        end;
    end;
  FEnvMax := FEnvMax * 1.15;
  if FEnvMax <= 0 then FEnvMax := 1;
end;

procedure TLayaBearingForm.AutoBand;
var
  i, bestI: Integer;
  best: Double;
begin
  // highest spectral bin inside 1.5-8 kHz is the resonance centre; open +-900 Hz
  best := 0; bestI := Round(3000 / BINHZ);
  for i := Round(1500 / BINHZ) to Round(8000 / BINHZ) do
    if FMag[i] > best then
      begin
        best := FMag[i];
        bestI := i;
      end;
  FBandLo := Max(400, Round((bestI * BINHZ - 900) / 10) * 10);
  FBandHi := Min(9600, Round((bestI * BINHZ + 900) / 10) * 10);
  LogLine(Format('auto band  : 谱峰 %.2f kHz → 带通 %.0f–%.0f Hz',
    [bestI * BINHZ / 1000, FBandLo, FBandHi]));
end;

function TLayaBearingForm.CaseName: string;
begin
  if FCase = 1 then Result := '内圈点蚀'
  else if FCase = 2 then Result := '外圈点蚀'
  else Result := '正常';
end;

function TLayaBearingForm.LocalKey: string;
begin
  if FPeakDb < FThr then Result := 'ok'
  else if Abs(FPeakHz - FBPFI) < Abs(FPeakHz - FBPFO) then Result := 'inner'
  else Result := 'outer';
end;

function TLayaBearingForm.VerdictText: string;
var
  r: Double;
begin
  r := FPeakDb;
  if r < FThr then
    Result := Format('包络谱没立起来（峰/底噪 %.1f dB < 阈值 %.1f），按正常放行', [r, FThr])
  else if Abs(FPeakHz - FBPFI) < Abs(FPeakHz - FBPFO) then
    Result := Format('内圈谱线 %.0f Hz（BPFI %.0f）高出底噪 %.1f dB → 内圈早期点蚀', [FPeakHz, FBPFI, r])
  else
    Result := Format('外圈谱线 %.0f Hz（BPFO %.0f）高出底噪 %.1f dB → 外圈早期点蚀', [FPeakHz, FBPFO, r]);
end;

{ ------------------------------------------------------------------- draw --- }

function TLayaBearingForm.FX(const f: Double): Integer;
begin
  Result := SX + Round(f / FMAX * SW);
end;

function TLayaBearingForm.FY(const db: Double): Integer;
begin
  Result := SY + SH - Round((db - DBMIN) / (0 - DBMIN) * SH);
end;

function TLayaBearingForm.EnvX(const f: Double): Integer;
begin
  Result := EX_ + Round(f / EMAX * EW);
end;

function TLayaBearingForm.EnvY(const a: Double): Integer;
begin
  Result := EY_ + EH - Round(a / FEnvMax * EH);
end;

procedure TLayaBearingForm.Render;
var
  i, x, y, y2: Integer;
  db, f, a: Double;
  ys: array[0..566] of Integer;
begin
  if FChart = nil then Exit;
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 10;
      Font.Color := CL_INK;
      TextOut(14, 8, Format('原始加速度谱（%s）—— 拖两条蓝线选谐振带', [CaseName]));
      Font.Style := [];
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(14, 26, Format('采样 %.0f kHz / %.0f 点 / 转频 %.2f Hz；轴承载荷区外的冲击在谱上只是一片噪声',
        [FS / 1000, NS * 1.0, FR]));

      // spectrum frame and pass band wash
      FramePx5(FChart.Canvas, Rect(SX, SY, SX + SW, SY + SH), TColor($0090949A), 1);
      Brush.Color := CL_BAND;
      Pen.Style := psClear;
      FillRect(Rect(FX(FBandLo), SY + 1, FX(FBandHi), SY + SH));
      Pen.Style := psSolid;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      for i := 0 to 10 do
        begin
          x := SX + Round(i / 10 * SW);
          Pen.Color := CL_GRID;
          MoveTo(x, SY + 1);
          LineTo(x, SY + SH - 1);
          TextOut(x - 10, SY + SH + 3, Format('%d', [Round(i * FMAX / 1000)]));
        end;
      TextOut(SX + SW - 24, SY + SH + 16, 'kHz');
      for i := 0 to 4 do
        begin
          y := FY(-80 + i * 20);
          Pen.Color := CL_GRID;
          MoveTo(SX + 1, y);
          LineTo(SX + SW - 1, y);
          Brush.Color := clWhite;
          Font.Size := 7;
          Font.Color := CL_MUTE;
          TextOut(SX - 34, y - 6, Format('%d', [-80 + i * 20]));
        end;
      // spectrum curve
      Pen.Color := TColor($00505058);
      Pen.Width := 1;
      for i := 0 to SW do
        begin
          f := i / SW * FMAX;
          db := 20 * Log10(Max(FMag[Round(f / BINHZ)], 1E-9));
          if db < DBMIN then db := DBMIN;
          ys[i] := FY(db);
        end;
      for i := 1 to SW do
        begin
          MoveTo(SX + i - 1, ys[i - 1]);
          LineTo(SX + i, ys[i]);
        end;
      // band edges
      Pen.Color := CL_LINE;
      Pen.Width := 2;
      MoveTo(FX(FBandLo) - 6, SY + 2);
      LineTo(FX(FBandLo) + 6, SY + 2);
      MoveTo(FX(FBandLo), SY + 2);
      LineTo(FX(FBandLo), SY + SH);
      MoveTo(FX(FBandHi), SY + 2);
      LineTo(FX(FBandHi), SY + SH);
      MoveTo(FX(FBandHi) - 6, SY + 2);
      LineTo(FX(FBandHi) + 6, SY + 2);
      Pen.Width := 1;
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_LINE;
      TextOut(FX(FBandLo) + 3, SY + 4, Format('%.0f', [FBandLo]));
      TextOut(FX(FBandHi) - 34, SY + 4, Format('%.0f Hz', [FBandHi]));

      // envelope spectrum
      Brush.Color := clWhite;
      Font.Style := [fsBold];
      Font.Size := 10;
      Font.Color := CL_INK;
      TextOut(14, EY_ - 22, '包络谱（0–500 Hz）—— 冲击重复频率在这里立起来');
      FramePx5(FChart.Canvas, Rect(EX_, EY_, EX_ + EW, EY_ + EH), TColor($0090949A), 1);
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := CL_MUTE;
      for i := 0 to 10 do
        begin
          x := EX_ + Round(i / 10 * EW);
          Pen.Color := CL_GRID;
          MoveTo(x, EY_ + 1);
          LineTo(x, EY_ + EH - 1);
          TextOut(x - 8, EY_ + EH + 3, Format('%d', [Round(i * EMAX / 10)]));
        end;
      TextOut(EX_ + EW + 4, EY_ + EH - 8, 'Hz');

      // characteristic frequency markers
      Pen.Style := psDot;
      Pen.Color := TColor($00C08040);
      MoveTo(EnvX(FBPFO), EY_ + 1);
      LineTo(EnvX(FBPFO), EY_ + EH - 1);
      Pen.Color := TColor($006060C0);
      MoveTo(EnvX(FBPFI), EY_ + 1);
      LineTo(EnvX(FBPFI), EY_ + EH - 1);
      Pen.Color := TColor($00A0A0B0);
      MoveTo(EnvX(FBSF), EY_ + 1);
      LineTo(EnvX(FBSF), EY_ + EH - 1);
      Pen.Style := psSolid;
      Brush.Color := clWhite;
      Font.Size := 7;
      Font.Color := TColor($00C08040);
      TextOut(EnvX(FBPFO) - 18, EY_ - 14, Format('BPFO %.0f', [FBPFO]));
      Font.Color := TColor($006060C0);
      TextOut(EnvX(FBPFI) - 16, EY_ + EH - 16, Format('BPFI %.0f', [FBPFI]));
      Font.Color := TColor($00A0A0B0);
      TextOut(EnvX(FBSF) - 8, EY_ - 14, Format('%.0f', [FBSF]));

      // envelope curve
      Pen.Color := TColor($00806040);
      Pen.Width := 1;
      y2 := EY_ + EH;
      for i := 0 to EW do
        begin
          f := i / EW * EMAX;
          a := FEnv[Round(f / BINHZ)];
          if a > FEnvMax then a := FEnvMax;
          y := EnvY(a);
          if i > 0 then
            begin
              MoveTo(EX_ + i - 1, y2);
              LineTo(EX_ + i, y);
            end;
          y2 := y;
        end;

      // alarm threshold
      Pen.Color := CL_BAD;
      Pen.Width := 2;
      y := EnvY(FNoise * Power(10, FThr / 20));
      MoveTo(EX_ + 1, y);
      LineTo(EX_ + EW - 1, y);
      Pen.Width := 1;
      Brush.Color := clWhite;
      Font.Size := 8;
      Font.Color := CL_BAD;
      TextOut(EX_ + EW - 96, y - 14, Format('阈值 %.0f dB', [FThr]));

      // peak marker
      if FPeakDb > 3 then
        begin
          x := EnvX(FPeakHz);
          y := EnvY(FEnv[Round(FPeakHz / BINHZ)]);
          Brush.Color := CL_BAD;
          Ellipse(x - 4, y - 4, x + 5, y + 5);
          Brush.Color := clWhite;
          Font.Size := 8;
          Font.Style := [fsBold];
          Font.Color := CL_BAD;
          TextOut(x + 6, y - 14, Format('%.0f Hz / +%.1f dB', [FPeakHz, FPeakDb]));
          Font.Style := [];
        end;

      // bottom note
      FramePx5(FChart.Canvas, Rect(12, 478, PW - 12, 530), CL_GRID, 1);
      Brush.Color := clWhite;
      Font.Size := 9;
      Font.Color := CL_INK;
      TextOut(22, 486, Format('链路：原始谱 → 带通 %.0f–%.0f Hz → 整流取包络 → 低通 ≈ 950 Hz → 再 FFT → 看 %.0f/%.0f Hz',
        [FBandLo, FBandHi, FBPFO, FBPFI]));
      Font.Size := 8;
      Font.Color := CL_MUTE;
      TextOut(22, 506, '带通选错（落在噪声区或转频上），包络谱就是一片平地；选在谐振带上，故障谱线才立起来。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBearingForm.UpdateKpi;
begin
  lblV1.Caption := Format('+%.1f dB', [FPeakDb]);
  lblV2.Caption := Format('%.0f Hz', [FPeakHz]);
  lblV3.Caption := Format('外圈 %.0f / 内圈 %.0f', [FBPFO, FBPFI]);
  lblV4.Caption := Format('%.0f–%.0f Hz', [FBandLo, FBandHi]);
  lblV5.Caption := VerdictText;
  if LocalKey = 'ok' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaBearingForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  what: string;
begin
  if Button <> mbLeft then Exit;
  FDrag := 3;
  if (Y >= SY) and (Y <= SY + SH) and (X >= SX) and (X <= SX + SW) then
    begin
      if Abs(X - FX(FBandLo)) < 10 then FDrag := 0
      else if Abs(X - FX(FBandHi)) < 10 then FDrag := 1
      else if X < FX(FBandLo) then FDrag := 0
      else if X > FX(FBandHi) then FDrag := 1;
    end
  else if (Y >= EY_) and (Y <= EY_ + EH) then FDrag := 2;
  if FDrag < 3 then
    begin
      if FDrag = 0 then what := '带通下沿'
      else if FDrag = 1 then what := '带通上沿'
      else what := '告警阈值';
      LogLine(Format('grab       : %s', [what]));
    end;
end;

procedure TLayaBearingForm.ChartMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  f, a: Double;
begin
  if FDrag = 3 then
    begin
      if (Y >= SY) and (Y <= SY + SH) then imgBoard.Cursor := crSizeWE
      else if (Y >= EY_) and (Y <= EY_ + EH) then imgBoard.Cursor := crSizeNS
      else imgBoard.Cursor := crHandPoint;
      Exit;
    end;
  if FDrag = 0 then
    begin
      f := (X - SX) / SW * FMAX;
      if f < 200 then f := 200;
      if f > FBandHi - 300 then f := FBandHi - 300;
      FBandLo := Round(f / 10) * 10;
      RunChain;
    end
  else if FDrag = 1 then
    begin
      f := (X - SX) / SW * FMAX;
      if f > 9800 then f := 9800;
      if f < FBandLo + 300 then f := FBandLo + 300;
      FBandHi := Round(f / 10) * 10;
      RunChain;
    end
  else if FDrag = 2 then
    begin
      a := (EY_ + EH - Y) / EH * FEnvMax;
      if a < FNoise * 1.2 then a := FNoise * 1.2;
      FThr := 20 * Log10(a / Max(FNoise, 1E-9));
      if FThr < 1 then FThr := 1;
      if FThr > 40 then FThr := 40;
      FThr := Round(FThr * 2) / 2;
    end;
  Render;
  UpdateKpi;
end;

procedure TLayaBearingForm.ChartMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDrag = 3 then Exit;
  LogLine(Format('band/thr   : %.0f–%.0f Hz，阈值 %.1f dB → 峰 %.0f Hz（+%.1f dB），判定 %s',
    [FBandLo, FBandHi, FThr, FPeakHz, FPeakDb, LocalKey]));
  FDrag := 3;
  Render;
  UpdateKpi;
end;

procedure TLayaBearingForm.btnNormalClick(Sender: TObject);
begin
  FCase := 0; MakeSignal; RunChain; Render; UpdateKpi;
  LogLine('case       : 换成正常轴承');
end;

procedure TLayaBearingForm.btnInnerClick(Sender: TObject);
begin
  FCase := 1; MakeSignal; RunChain; Render; UpdateKpi;
  LogLine(Format('case       : 换成内圈点蚀（BPFI %.1f Hz，带转频调制）', [FBPFI]));
end;

procedure TLayaBearingForm.btnOuterClick(Sender: TObject);
begin
  FCase := 2; MakeSignal; RunChain; Render; UpdateKpi;
  LogLine(Format('case       : 换成外圈点蚀（BPFO %.1f Hz）', [FBPFO]));
end;

procedure TLayaBearingForm.btnAutoBandClick(Sender: TObject);
begin
  AutoBand; RunChain; Render; UpdateKpi;
  lblAdvice.Caption := '自动选带：找 1.5–8 kHz 内谱能量最高的位置，向两侧各扩 900 Hz。';
end;

{ ---------------------------------------------------------------- service --- }

procedure TLayaBearingForm.AttachService;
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

procedure TLayaBearingForm.AttachWork;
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
  FLayaWhy := string(msg);
end;

procedure TLayaBearingForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
      lblAdvice.Caption := '（laya 只给候选，判哪条谱线看包络峰落点）';
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaBearingForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaBearingForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;
  state := Format(
    'Bearing vibration envelope diagnosis. Shaft speed %.0f rpm, characteristic frequencies ' +
    'BPFO %.0f hertz, BPFI %.0f hertz, BSF %.0f hertz. Band pass selected %.0f to %.0f hertz. ' +
    'Envelope spectrum peak %.0f hertz, %.1f decibels above the noise floor, alarm threshold %.1f decibels. ' +
    'Question: normal, inner race fault or outer race fault?',
    [FR * 60, FBPFO, FBPFI, FBSF, FBandLo, FBandHi, FPeakHz, FPeakDb, FThr]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide the bearing condition.');
  LayaChoiceOption(FQuestions.O['disposition'], 'ok', 'No fault, keep running');
  LayaChoiceOption(FQuestions.O['disposition'], 'inner', 'Inner race defect');
  LayaChoiceOption(FQuestions.O['disposition'], 'outer', 'Outer race defect');

  LogLine(Format('advice     : local=%s（峰 %.0f Hz / +%.1f dB）', [LocalKey, FPeakHz, FPeakDb]));
  lblAdvice.Caption := '（laya 正在看包络谱…）';
  TLayaBusy.Show(Self, '正在判轴承…', '模型看特征频率与信噪比');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaBearingForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaBearingForm.AdviceDone;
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
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以包络谱峰落在哪条特征频率上为准。' + LineEnding +
      '模型没有频谱，只读到几个数和文字。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------- files --- }

procedure TLayaBearingForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add('case|' + CaseName);
    sl.Add(Format('band_lo|%.0f', [FBandLo]));
    sl.Add(Format('band_hi|%.0f', [FBandHi]));
    sl.Add(Format('thr_db|%.1f', [FThr]));
    sl.Add(Format('peak_db|%.1f', [FPeakDb]));
    sl.Add(Format('peak_hz|%.0f', [FPeakHz]));
    sl.Add(Format('bpfo|%.1f', [FBPFO]));
    sl.Add(Format('bpfi|%.1f', [FBPFI]));
    sl.Add(Format('bsf|%.1f', [FBSF]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaBearingForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaBearingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaBearingForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        btnAutoBandClick(nil);
        Render;
        UpdateKpi;
        LogLine(Format('selftest   : %s / 带通 %.0f–%.0f / 峰 %.0f Hz +%.1f dB / %s',
          [CaseName, FBandLo, FBandHi, FPeakHz, FPeakDb, LocalKey]));
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaBearingForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  FDrag := 3;
  FCase := 1;                     // open on an inner-race fault so there is something to see
  FThr := 12;
  FBandLo := 2600;
  FBandHi := 3400;
  FEnvMax := 1;

  LayoutAll;
  CalcFreqs;
  MakeSignal;
  RunChain;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('bearing    : 6208 / %.0f rpm，fr %.2f Hz，BPFO %.1f / BPFI %.1f / BSF %.1f / FTF %.2f',
    [FR * 60, FR, FBPFO, FBPFI, FBSF, FFTF]));
  LogLine(Format('start      : %s，带通 %.0f–%.0f Hz → 峰 %.0f Hz（+%.1f dB），%s',
    [CaseName, FBandLo, FBandHi, FPeakHz, FPeakDb, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBearingForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaBearingForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaBearingForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaBearingForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
