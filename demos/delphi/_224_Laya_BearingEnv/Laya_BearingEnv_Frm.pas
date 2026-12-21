unit Laya_BearingEnv_Frm;
// ============================================================================
//  _224_Laya_BearingEnv - 轴承早期点蚀 · 从振动里把包络谱挖出来（VCL）
//
//  Why this demo exists: 风机/泵的轴承刚开始点蚀时，振动总值只涨一点点，
//  被转频和噪声盖住；真正能看出问题的是"冲击重复频率"——把高频谐振带做包络解调，
//  再对包络做低通与 FFT，内圈 BPFI / 外圈 BPFO 会在谱底上立起来。
//  这台把整条链摊开：原始频谱、可拖的带通、包络谱、特征频率竖线与告警阈值，
//  带通选错就什么也看不出来，选对了峰自己会站起来。
//
//  Files next to the exe:
//      _224_Laya_BearingEnv_service.json
//      _224_Laya_BearingEnv_run.log
//      _224_Laya_BearingEnv_stats.csv
//      _224_Laya_BearingEnv_screen.png
//
//  Command line: -selftest  自动选带、出图、截图、退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 540;
  NS = 16384;                 // FFT 点数
  FS = 20000.0;               // 采样率 Hz
  BINHZ = FS / NS;            // 1.22 Hz / bin
  SX = 52; SY = 44; SW = 566; SH = 190;      // 原始频谱图
  EX_ = 52; EY_ = 286; EW = 566; EH = 168;   // 包络谱
  FMAX = 10000.0;             // 频谱横轴
  EMAX = 500.0;               // 包络谱横轴
  DBMIN = -80.0;
  FR = 24.67;                 // 转频 Hz（1480 rpm）
  NSLOTS = 4096;              // 包络低通后的重采样点数

type
  TLayaBearingForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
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
    procedure ChartMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ChartMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FSig: array[0..NS - 1] of Double;
    FRe, FIm: array[0..NS - 1] of Double;
    FMag: array[0..NS div 2] of Double;       // 原始谱幅值
    FEnv: array[0..NS div 2] of Double;       // 包络谱幅值
    FBandLo, FBandHi: Double;                 // 带通边界 Hz
    FThr: Double;                             // 包络谱告警阈值（相对底噪倍数）
    FDrag: Integer;                           // 0=lo 1=hi 2=thr 3=无
    FCase: Integer;                           // 0 正常 1 内圈 2 外圈
    FBPFO, FBPFI, FBSF, FFTF: Double;
    FPeakDb, FPeakHz, FNoise: Double;
    FEnvMax: Double;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnNormal, btnInner, btnOuter, btnAutoBand, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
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
    function  EX(const f: Double): Integer;
    function  EY(const a: Double): Integer;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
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

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;
  CL_BAND = $00F0E0C0;      // 带通区（浅蓝）
  CL_LINE = $006060C0;

var
  GRand: Cardinal = 20261209;

function NextRand: Double;
begin
  GRand := GRand * 1103515245 + 12345;
  Result := ((GRand shr 8) and $FFFFFF) / $1000000;   // 0..1
end;

procedure FramePx5(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ------------------------------------------------------------------ FFT --- }

procedure FFT(var re, im: array of Double; const Inverse: Boolean);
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
      wr := Cos(ang); wi := Sin(ang);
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

{ ----------------------------------------------------------------- 数据 --- }

procedure TLayaBearingForm.CalcFreqs;
var
  dia, ball, ratio: Double;
begin
  dia := 40.0; ball := 7.94;    // 6208：节圆 40、滚珠 7.94、接触角 0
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
  // 底噪 + 转频谐波
  for i := 0 to NS - 1 do
    begin
      t := i / FS;
      FSig[i] := 0.05 * (NextRand - 0.5) * 2;
      FSig[i] := FSig[i] + 0.06 * Sin(2 * Pi * FR * t) + 0.03 * Sin(2 * Pi * 2 * FR * t + 0.7);
    end;
  if FCase = 0 then Exit;

  // 冲击序列：内圈按 BPFI（带转频调制），外圈按 BPFO（无调制）
  if FCase = 1 then per := 1 / FBPFI else per := 1 / FBPFO;
  tau := 0.0022;
  nImp := Trunc(NS / FS / per);
  for k := 0 to nImp do
    begin
      t := k * per;
      amp := 0.55 + 0.35 * NextRand;                 // 每次冲击强弱不同
      if FCase = 1 then amp := amp * (0.55 + 0.45 * (1 + Sin(2 * Pi * FR * t)) / 2);  // 载荷区调制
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
  // 1) 原始谱
  for i := 0 to NS - 1 do
    begin
      FRe[i] := FSig[i];
      FIm[i] := 0;
    end;
  FFT(FRe, FIm, False);
  df := FS / NS;
  for i := 0 to NS div 2 do
    FMag[i] := 2 * Sqrt(FRe[i] * FRe[i] + FIm[i] * FIm[i]) / NS;

  // 2) 频域带通（两端 6 bin 余弦过渡）+ 逆变换回时域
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
  FFT(FRe, FIm, True);
  for i := 0 to NS - 1 do env[i] := Abs(FRe[i]);

  // 3) 包络低通（21 点移动平均 ≈ 950 Hz）+ 按 4:1 抽取到 NSLOTS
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
  for i := 0 to NSLOTS - 1 do re2[i] := re2[i] - mean;   // 去直流

  FFT(re2, im2, False);
  // 抽取后采样率 = FS·NSLOTS/NS = 5000 Hz，bin 仍等于 df，索引可直接对上频率
  for i := 0 to NS div 2 do FEnv[i] := 0;
  for i := 0 to NSLOTS div 2 - 1 do
    FEnv[i] := 2 * Sqrt(re2[i] * re2[i] + im2[i] * im2[i]) / NSLOTS;

  // 4) 指标：底噪取 20–480 Hz 的平均，峰取同区间最大值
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
  // 在 1.5–8 kHz 里找谱幅值最高的 bin（谐振带中心），向两侧各扩 900 Hz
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

{ ------------------------------------------------------------------ 画 --- }

function TLayaBearingForm.FX(const f: Double): Integer;
begin
  Result := SX + Round(f / FMAX * SW);
end;

function TLayaBearingForm.FY(const db: Double): Integer;
begin
  Result := SY + SH - Round((db - DBMIN) / (0 - DBMIN) * SH);
end;

function TLayaBearingForm.EX(const f: Double): Integer;
begin
  Result := EX_ + Round(f / EMAX * EW);
end;

function TLayaBearingForm.EY(const a: Double): Integer;
begin
  Result := EY_ + EH - Round(a / FEnvMax * EH);
end;

procedure TLayaBearingForm.Render;
var
  i, x, y, y2: Integer;
  db, f, a: Double;
  r: TRect;
  ys: array[0..566] of Integer;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, Format('原始加速度谱（%s）—— 拖两条蓝线选谐振带', [CaseName]));
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 26, Format('采样 %.0f kHz / %.0f 点 / 转频 %.2f Hz；轴承载荷区外的冲击在谱上只是一片噪声', [FS / 1000, NS * 1.0, FR]));

      // 频谱框
      FramePx5(FChart.Canvas, Rect(SX, SY, SX + SW, SY + SH), $0090949A, 1);
      // 带通阴影
      Brush.Color := CL_BAND;
      Pen.Style := psClear;
      FillRect(Rect(FX(FBandLo), SY + 1, FX(FBandHi), SY + SH));
      Pen.Style := psSolid;
      // 网格与刻度
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      for i := 0 to 10 do
        begin
          x := SX + Round(i / 10 * SW);
          Pen.Color := CL_GRID;
          MoveTo(x, SY + 1); LineTo(x, SY + SH - 1);
          TextOut(x - 10, SY + SH + 3, Format('%d', [Round(i * FMAX / 1000)]));
        end;
      TextOut(SX + SW - 24, SY + SH + 16, 'kHz');
      for i := 0 to 4 do
        begin
          y := FY(-80 + i * 20);
          Pen.Color := CL_GRID;
          MoveTo(SX + 1, y); LineTo(SX + SW - 1, y);
          Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
          TextOut(SX - 34, y - 6, Format('%d', [-80 + i * 20]));
        end;
      // 曲线
      Pen.Color := $00505058; Pen.Width := 1;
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
      // 带通边界
      Pen.Color := CL_LINE; Pen.Width := 3;
      MoveTo(SX + 1, FY(-3)); LineTo(SX + 1, FY(-3));
      Pen.Width := 2;
      MoveTo(FX(FBandLo) - 6, SY + 2); LineTo(FX(FBandLo) + 6, SY + 2);
      MoveTo(FX(FBandLo), SY + 2); LineTo(FX(FBandLo), SY + SH);
      MoveTo(FX(FBandHi), SY + 2); LineTo(FX(FBandHi), SY + SH);
      MoveTo(FX(FBandHi) - 6, SY + 2); LineTo(FX(FBandHi) + 6, SY + 2);
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_LINE;
      TextOut(FX(FBandLo) + 3, SY + 4, Format('%.0f', [FBandLo]));
      TextOut(FX(FBandHi) - 34, SY + 4, Format('%.0f Hz', [FBandHi]));

      // 包络谱
      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, EY_ - 22, '包络谱（0–500 Hz）—— 冲击重复频率在这里立起来');
      FramePx5(FChart.Canvas, Rect(EX_, EY_, EX_ + EW, EY_ + EH), $0090949A, 1);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
      for i := 0 to 10 do
        begin
          x := EX_ + Round(i / 10 * EW);
          Pen.Color := CL_GRID;
          MoveTo(x, EY_ + 1); LineTo(x, EY_ + EH - 1);
          TextOut(x - 8, EY_ + EH + 3, Format('%d', [Round(i * EMAX / 10)]));
        end;
      TextOut(EX_ + EW + 4, EY_ + EH - 8, 'Hz');

      // 特征频率竖线
      Pen.Style := psDot;
      Pen.Color := $00C08040; MoveTo(EX(FBPFO), EY_ + 1); LineTo(EX(FBPFO), EY_ + EH - 1);
      Pen.Color := $006060C0; MoveTo(EX(FBPFI), EY_ + 1); LineTo(EX(FBPFI), EY_ + EH - 1);
      Pen.Color := $00A0A0B0; MoveTo(EX(FBSF), EY_ + 1); LineTo(EX(FBSF), EY_ + EH - 1);
      Pen.Style := psSolid;
      Brush.Color := clWhite; Font.Size := 7;
      Font.Color := $00C08040; TextOut(EX(FBPFO) - 18, EY_ - 14, Format('BPFO %.0f', [FBPFO]));
      Font.Color := $006060C0; TextOut(EX(FBPFI) - 16, EY_ + EH - 16, Format('BPFI %.0f', [FBPFI]));
      Font.Color := $00A0A0B0; TextOut(EX(FBSF) - 8, EY_ - 14, Format('%.0f', [FBSF]));

      // 包络谱曲线（带填充）
      Pen.Color := $00806040; Pen.Width := 1;
      y2 := EY_ + EH;
      for i := 0 to EW do
        begin
          f := i / EW * EMAX;
          a := FEnv[Round(f / BINHZ)];
          if a > FEnvMax then a := FEnvMax;
          y := EY(a);
          if i > 0 then
            begin
              MoveTo(EX_ + i - 1, y2);
              LineTo(EX_ + i, y);
            end;
          y2 := y;
        end;

      // 阈值线
      Pen.Color := CL_BAD; Pen.Width := 2;
      y := EY(FNoise * Power(10, FThr / 20));
      MoveTo(EX_ + 1, y); LineTo(EX_ + EW - 1, y);
      Pen.Width := 1;
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_BAD;
      TextOut(EX_ + EW - 96, y - 14, Format('阈值 %.0f dB', [FThr]));

      // 峰标注
      if FPeakDb > 3 then
        begin
          x := EX(FPeakHz);
          y := EY(FEnv[Round(FPeakHz / BINHZ)]);
          Brush.Color := CL_BAD;
          Ellipse(x - 4, y - 4, x + 5, y + 5);
          Brush.Color := clWhite; Font.Size := 8; Font.Style := [fsBold]; Font.Color := CL_BAD;
          TextOut(x + 6, y - 14, Format('%.0f Hz / +%.1f dB', [FPeakHz, FPeakDb]));
          Font.Style := [];
        end;

      // 底部说明
      FramePx5(FChart.Canvas, Rect(12, 478, PW - 12, 530), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_INK;
      TextOut(22, 486, format('链路：原始谱 → 带通 %.0f–%.0f Hz → 整流取包络 → 低通 ≈ 950 Hz → 再 FFT → 看 %.0f/%.0f Hz',
        [FBandLo, FBandHi, FBPFO, FBPFI]));
      Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(22, 506, '带通选错（落在噪声区或转频上），包络谱就是一片平地；选在谐振带上，故障谱线才立起来。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBearingForm.UpdateKpi;
begin
  lblV1.Caption := Format('+%.1f dB', [FPeakDb]);
  lblV2.Caption := Format('%.0f Hz', [FPeakHz]);
  lblV3.Caption := Format('BPFO %.0f / BPFI %.0f', [FBPFO, FBPFI]);
  lblV4.Caption := Format('%.0f–%.0f Hz', [FBandLo, FBandHi]);
  lblV5.Caption := VerdictText;
  if LocalKey = 'ok' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaBearingForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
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
    LogLine(Format('grab       : %s', [IfThen(FDrag = 0, '带通下沿', IfThen(FDrag = 1, '带通上沿', '告警阈值'))]));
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
  Render; UpdateKpi;
end;

procedure TLayaBearingForm.ChartMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDrag = 3 then Exit;
  LogLine(Format('band/thr   : %.0f–%.0f Hz，阈值 %.1f dB → 峰 %.0f Hz（+%.1f dB），判定 %s',
    [FBandLo, FBandHi, FThr, FPeakHz, FPeakDb, LocalKey]));
  FDrag := 3;
  Render; UpdateKpi;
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

{ --------------------------------------------------------------- service --- }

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
      // a failed attempt may have left "服务没连上" in the advice line; now that
      // the service is up, put the normal hint back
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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以包络谱峰落在哪条特征频率上为准。' + sLineBreak +
      '模型没有频谱，只读到几个数和文字。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaBearingForm.SaveStatsCsv;
var
  sl: TStringList;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaBearingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaBearingForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        btnAutoBandClick(nil);
        Render; UpdateKpi;
        LogLine(Format('selftest   : %s / 带通 %.0f–%.0f / 峰 %.0f Hz +%.1f dB / %s',
          [CaseName, FBandLo, FBandHi, FPeakHz, FPeakDb, LocalKey]));
        Update;
        Application.ProcessMessages;
        Sleep(120);
        Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaBearingForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 92;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '轴承早期点蚀 · 包络谱诊断';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1020; Height := 20; AutoSize := False;
      Caption := '用途：点蚀刚出现时振动总值几乎不变，冲击重复频率被转频和噪声埋着。带通选在对的谐振带上、做包络解调，BPFO/BPFI 谱线才会在噪底上立起来。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1020; Height := 20; AutoSize := False;
      Caption := '操作路径：① 拖频谱上两条蓝线选谐振带（或点【自动选带】）→ ② 看包络谱里 BPFO/BPFI 竖线上有没有峰 → ③ 拖红色阈值线 → ④ 切【正常/内圈/外圈】对照 → ⑤ 让 laya 判';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1030; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1020; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 2; Width := 650; Height := 18; AutoSize := False;
      Caption := '原始谱与包络谱';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
      OnMouseDown := ChartMouseDown;
      OnMouseMove := ChartMouseMove;
      OnMouseUp := ChartMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '包络谱峰 / 底噪'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '峰所在频率'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '特征频率（6208 / 1480 rpm）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 130; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 162; Caption := '当前带通'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 180; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 216; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 234; Width := 282; Height := 52; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnNormal := TButton.Create(Self);
  with btnNormal do
    begin
      Parent := pnlRight; Left := 16; Top := 294; Width := 86; Height := 28;
      Caption := '正常'; OnClick := btnNormalClick; Font.Size := 9;
    end;
  btnInner := TButton.Create(Self);
  with btnInner do
    begin
      Parent := pnlRight; Left := 108; Top := 294; Width := 86; Height := 28;
      Caption := '内圈点蚀'; OnClick := btnInnerClick; Font.Size := 9;
    end;
  btnOuter := TButton.Create(Self);
  with btnOuter do
    begin
      Parent := pnlRight; Left := 200; Top := 294; Width := 86; Height := 28;
      Caption := '外圈点蚀'; OnClick := btnOuterClick; Font.Size := 9;
    end;
  btnAutoBand := TButton.Create(Self);
  with btnAutoBand do
    begin
      Parent := pnlRight; Left := 16; Top := 330; Width := 130; Height := 28;
      Caption := '自动选带'; OnClick := btnAutoBandClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 154; Top := 330; Width := 132; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 366; Width := 270; Height := 28;
      Caption := '让 laya 判轴承状态'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 402; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，判哪条谱线看包络峰落点）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 492; Width := 282; Height := 110; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：6208（节圆 40 / 滚珠 7.94 / 9 颗 / 接触角 0）、1480 rpm。' +
        'BPFO = 4.5·fr·(1−d/D)、BPFI = 4.5·fr·(1+d/D)、BSF、FTF 按标准式。' +
        '包络链：带通 → 取绝对值 → 移动平均低通 → FFT。判据：包络谱峰高于底噪阈值，' +
        '且落在哪条特征频率 ±3% 内，就判哪一侧；低于阈值一律按正常放行。';
    end;
end;

procedure TLayaBearingForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaBearingForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaBearingForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '轴承早期点蚀 · 包络谱诊断（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  FDrag := 3;
  FCase := 1;                 // 开局给一台内圈点蚀，才有东西可看
  FThr := 12;
  FBandLo := 2600;
  FBandHi := 3400;
  FEnvMax := 1;

  BuildUi;
  CalcFreqs;
  MakeSignal;
  RunChain;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('bearing    : 6208 / %.0f rpm，fr %.2f Hz，BPFO %.1f / BPFI %.1f / BSF %.1f / FTF %.2f',
    [FR * 60, FR, FBPFO, FBPFI, FBSF, FFTF]));
  LogLine(Format('start      : %s，带通 %.0f–%.0f Hz → 峰 %.0f Hz（+%.1f dB），%s',
    [CaseName, FBandLo, FBandHi, FPeakHz, FPeakDb, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBearingForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      if not (FSelfTest and FCaptured) then
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaBearingForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
