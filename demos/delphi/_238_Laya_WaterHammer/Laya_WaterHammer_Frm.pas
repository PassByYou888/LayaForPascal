unit Laya_WaterHammer_Frm;
// ============================================================================
//  _238_Laya_WaterHammer - 关阀水锤：缓闭到底要多慢才不爆管
//
//  行业痛点：水厂/泵站一条 1.2 km 的输水管，末端阀门一关，压力波在管里来回
//  跑（周期 2L/a = 2.4 s）。关得快，波还没跑完一个来回阀就全关，水头直接顶到
//  儒可夫斯基升压 a*v/g（约 126 m），管子和法兰先坏；关得慢，升压才被削下来。
//  可现场只会说"慢慢关"，没人说得清多慢算慢 —— 这台就是回答这句话的。
//
//  算法：特征线法（MOC）。25 个节点、Δx=50 m、Δt=Δx/a=0.05 s，跑 8 s。
//  上游水池定水头，下游阀门用孔口式边界 Q=τ·Q0·sqrt(H/H0)，C+ 线与阀门
//  方程联立迭代求解。
//
//  三块画面：
//    1. 沿管的压力包络（最高/最低水头），一眼看哪一段先顶破设计压力；
//    2. 阀口水头时程，波来回的 2L/a 周期在图上就是锯齿的间隔；
//    3. 关阀时长 → 阀口最高水头，找它压到设计压力以下的那个时长。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.Generics.Collections,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  NL = 24;                 // 管段数，25 个计算节点
  NSTEP = 160;             // 8 s / 0.05 s
  NSCEN = 14;              // 关阀时长档位
  PIPE_L = 1200.0;         // m
  WAVE_A = 1000.0;         // m/s，钢管输水常见 900~1200
  DX_M = 50.0;             // PIPE_L / NL
  DT_S = 0.05;             // DX / a
  G_ACC = 9.81;
  PIPE_D = 0.6;            // m
  AREA = 0.28274;          // πD²/4
  FRIC = 0.02;
  Q0 = 0.35;               // m³/s
  V0 = 1.2379;             // Q0 / AREA
  H_RES = 60.0;            // 上游水池水头（计示，m）
  H_STEADY = 56.876;       // 稳态阀口水头 = H_RES − f·L/D·v²/2g
  H_DESIGN = 81.5;         // 管道设计压力 0.8 MPa 折算水头
  B_MOC = 360.60;          // a/(g·A)
  R_MOC = 1.0626;          // f·Δx/(2·g·D·A²)
  JOUK = 126.2;            // a·v/g，瞬间全关的升压

type
  TLayaHammerForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FChart: TBitmap;

    FHMax, FHMin: array[0..NL] of Double;    // 沿管包络
    FHValve: array[0..NSTEP] of Double;      // 阀口水头时程
    FScTc, FScH, FScHMin: array[0..NSCEN - 1] of Double;
    FScene: Integer;
    FTc, FHMaxNow, FHMinNow, FNeedTc: Double;
    FCav: Boolean;
    FLayaPick: string;
    FTopProb: Double;
    FDragging: Boolean;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnFast, btnSlow, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure RunTc(const Tc: Double);
    procedure ScanAll;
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
    function  LocalKey: string;
    function  VerdictText: string;
    function  ScPx(const i: Integer): Integer;
    function  ScFromPx(const X: Integer): Integer;
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnFastClick(Sender: TObject);
    procedure btnSlowClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaHammerForm: TLayaHammerForm;

implementation

{$R *.dfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

procedure TLayaHammerForm.ScanAll;
var
  i: Integer;
  prevH: Double;
  found: Boolean;
begin
  for i := 0 to NSCEN - 1 do
    begin
      RunTc(FScTc[i]);
      FScH[i] := FHMaxNow;
      FScHMin[i] := FHMinNow;
    end;
  // 需要多长的关阀时间，阀口最高水头才压到设计压力以下
  FNeedTc := 99.0;
  found := False;
  for i := 1 to NSCEN - 1 do
    if (not found) and (FScH[i] <= H_DESIGN) then
      begin
        prevH := FScH[i - 1];
        if Abs(FScH[i] - prevH) > 1E-9 then
          FNeedTc := FScTc[i - 1] + (prevH - H_DESIGN) / (prevH - FScH[i]) * (FScTc[i] - FScTc[i - 1])
        else
          FNeedTc := FScTc[i];
        found := True;
      end;
  if not found then FNeedTc := 99.0;
end;

// 特征线法跑一次：上游水池定水头，下游阀门按 τ 线性关闭
procedure TLayaHammerForm.RunTc(const Tc: Double);
var
  Hc, Qc, Hn, Qn: array[0..NL] of Double;
  i, n, k: Integer;
  t, tau, cp, cm, hh, hq, qq, vmax, vmin: Double;
begin
  for i := 0 to NL do
    begin
      Hc[i] := H_RES - (H_RES - H_STEADY) * i / NL;
      Qc[i] := Q0;
      FHMax[i] := Hc[i];
      FHMin[i] := Hc[i];
    end;
  vmax := H_STEADY;
  vmin := H_STEADY;
  FCav := False;

  for n := 1 to NSTEP do
    begin
      for i := 1 to NL - 1 do
        begin
          cp := Hc[i - 1] + B_MOC * Qc[i - 1] - R_MOC * Qc[i - 1] * Abs(Qc[i - 1]);
          cm := Hc[i + 1] - B_MOC * Qc[i + 1] + R_MOC * Qc[i + 1] * Abs(Qc[i + 1]);
          Qn[i] := (cp - cm) / (2 * B_MOC);
          Hn[i] := cp - B_MOC * Qn[i];
        end;

      // 上游水池：水头恒定，流速由 C− 线决定
      cm := Hc[1] - B_MOC * Qc[1] + R_MOC * Qc[1] * Abs(Qc[1]);
      Hn[0] := H_RES;
      Qn[0] := (H_RES - cm) / B_MOC;

      // 下游阀门：孔口式 Q = τ·Q0·sqrt(H/H0)，与 C+ 线联立
      t := n * DT_S;
      if Tc <= 1E-6 then tau := 0
      else if t >= Tc then tau := 0
      else tau := 1 - t / Tc;
      cp := Hc[NL - 1] + B_MOC * Qc[NL - 1] - R_MOC * Qc[NL - 1] * Abs(Qc[NL - 1]);
      hh := cp;
      for k := 1 to 60 do
        begin
          qq := tau * Q0 * Sqrt(Max(0.01, hh) / H_STEADY);
          hq := cp - B_MOC * qq;
          if Abs(hq - hh) < 1E-4 then
            begin
              hh := hq;
              Break;
            end;
          hh := 0.5 * hh + 0.5 * hq;
        end;
      Qn[NL] := tau * Q0 * Sqrt(Max(0.0, hh) / H_STEADY);
      Hn[NL] := hh;

      for i := 0 to NL do
        begin
          Hc[i] := Hn[i];
          Qc[i] := Qn[i];
          if Hc[i] > FHMax[i] then FHMax[i] := Hc[i];
          if Hc[i] < FHMin[i] then FHMin[i] := Hc[i];
        end;
      FHValve[n] := Hc[NL];
      if Hc[NL] > vmax then vmax := Hc[NL];
      if Hc[NL] < vmin then vmin := Hc[NL];
    end;

  FHMaxNow := vmax;
  FHMinNow := vmin;
  if vmin < -9.5 then FCav := True;   // 低于汽化压力当量，实际会断流弥合
end;

function TLayaHammerForm.LocalKey: string;
begin
  if FHMaxNow <= H_DESIGN then Result := 'keep'
  else if FNeedTc <= 20.0 then Result := 'slow'
  else Result := 'surge';
end;

function TLayaHammerForm.VerdictText: string;
begin
  if FHMaxNow <= H_DESIGN then
    Result := Format('关阀 %.1f s：阀口最高 %.0f m < 设计 %.0f m，升压 %+.0f m，维持这个关阀曲线就行',
      [FTc, FHMaxNow, H_DESIGN, FHMaxNow - H_STEADY])
  else if FNeedTc <= 20.0 then
    Result := Format('关阀 %.1f s：阀口最高 %.0f m，超设计 %.0f m；把关阀拉到 %.1f s 以上才压得住',
      [FTc, FHMaxNow, FHMaxNow - H_DESIGN, FNeedTc])
  else
    Result := Format('关阀 %.1f s：阀口最高 %.0f m，单靠关慢压不下来（需 %.0f s），得上调压塔/进排气阀',
      [FTc, FHMaxNow, FNeedTc]);
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaHammerForm.Render;
var
  cv: TCanvas;
  i, n, x, y, x0, x1, y0, y1, xm, ym: Integer;
  pts: array[0..2 * (NL + 1) + 1] of TPoint;
  np, h, hy: Integer;
begin
  cv := FChart.Canvas;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;

  cv.Font.Size := 13;
  cv.Font.Style := [fsBold];
  cv.TextOut(16, 6, '关阀水锤 —— 关多快会把管子顶穿');
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 30, Format('管长 %.0f m，波速 %.0f m/s，2L/a = %.1f s；稳态阀口 %.1f m，设计 %.1f m；当前关阀 %.1f s',
    [PIPE_L, WAVE_A, 2 * PIPE_L / WAVE_A, H_STEADY, H_DESIGN, FTc]));

  // ---------------- 上：沿管压力包络 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 56, '沿管压力包络（最高 / 最低水头）');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 66; x1 := 604; y0 := 82; y1 := 238;

  // 纵轴 0..200 m
  cv.Pen.Color := $00ECECEC;
  for i := 0 to 4 do
    begin
      h := i * 50;
      y := y1 - Round(h / 200 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(30, y - 7, IntToStr(h));
    end;
  cv.Font.Color := $00A0A0A0;
  cv.TextOut(x0, y1 + 4, '上游水池');
  cv.TextOut(x1 - 96, y1 + 4, '阀门（关阀点）');

  // 设计压力线 / 稳态线
  cv.Pen.Color := $005050D0; cv.Pen.Width := 2;
  y := y1 - Round(H_DESIGN / 200 * (y1 - y0));
  cv.MoveTo(x0, y); cv.LineTo(x1, y);
  cv.Pen.Width := 1;
  cv.Font.Color := $005050D0;
  cv.TextOut(x1 - 120, y - 16, Format('设计压力 %.0f m', [H_DESIGN]));

  cv.Pen.Color := $00B0B0B0;
  y := y1 - Round(H_STEADY / 200 * (y1 - y0));
  cv.MoveTo(x0, y); cv.LineTo(x1, y);
  cv.Font.Color := $00808080;
  cv.TextOut(x0 + 6, y + 2, Format('稳态 %.0f m', [H_STEADY]));

  // 包络：上沿 FHMax，下沿 FHMin 反着回来
  np := 0;
  for i := 0 to NL do
    begin
      x := x0 + Round(i / NL * (x1 - x0));
      y := y1 - Round(Max(0, Min(200, FHMax[i])) / 200 * (y1 - y0));
      pts[np] := Point(x, y);
      Inc(np);
    end;
  for i := NL downto 0 do
    begin
      x := x0 + Round(i / NL * (x1 - x0));
      y := y1 - Round(Max(0, Min(200, FHMin[i])) / 200 * (y1 - y0));
      pts[np] := Point(x, y);
      Inc(np);
    end;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := $00E2E6F4;
  cv.Pen.Color := $00C8D0E8;
  cv.Polygon(Slice(pts, np));
  cv.Brush.Style := bsClear;

  // 上限那条单独描一遍，突出峰值
  cv.Pen.Color := $003030B0; cv.Pen.Width := 2;
  for i := 0 to NL do
    begin
      x := x0 + Round(i / NL * (x1 - x0));
      y := y1 - Round(Max(0, Min(200, FHMax[i])) / 200 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  // 峰值标注
  i := 0;
  for n := 1 to NL do
    if FHMax[n] > FHMax[i] then i := n;
  x := x0 + Round(i / NL * (x1 - x0));
  y := y1 - Round(Min(200, FHMax[i]) / 200 * (y1 - y0));
  cv.Brush.Color := $003030B0; cv.Brush.Style := bsSolid;
  cv.Ellipse(x - 3, y - 3, x + 3, y + 3);
  cv.Brush.Style := bsClear;
  cv.Font.Color := $003030B0;
  cv.TextOut(Min(x + 6, x1 - 70), y - 16, Format('峰 %.0f m', [FHMax[i]]));

  // ---------------- 中：阀口水头时程 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 262, '阀口水头时程（锯齿间隔就是 2L/a）');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 66; x1 := 604; y0 := 282; y1 := 392;
  // 纵轴 −100..200 m：快关时阀后水头会掉到负值（汽化段），压在 0 以上会把这段藏起来
  cv.Pen.Color := $00ECECEC;
  for i := 0 to 3 do
    begin
      h := -100 + i * 100;
      y := y1 - Round((h + 100) / 300 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(26, y - 7, IntToStr(h));
    end;
  cv.Pen.Color := $005050D0; cv.Pen.Width := 2;
  y := y1 - Round((H_DESIGN + 100) / 300 * (y1 - y0));
  cv.MoveTo(x0, y); cv.LineTo(x1, y);
  cv.Pen.Width := 1;

  cv.Pen.Color := $00C04040; cv.Pen.Width := 2;
  for n := 1 to NSTEP do
    begin
      x := x0 + Round((n - 1) / (NSTEP - 1) * (x1 - x0));
      y := y1 - Round((Max(-100.0, Min(200.0, FHValve[n])) + 100) / 300 * (y1 - y0));
      if n = 1 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  cv.Font.Color := $00808080;
  cv.TextOut(x0, y1 + 4, '0 s');
  cv.TextOut(x1 - 16, y1 + 4, '8 s');

  // ---------------- 下：关阀时长 → 最高水头 ----------------
  cv.Font.Size := 10; cv.Font.Style := [fsBold]; cv.Font.Color := $002B2B2B;
  cv.TextOut(16, 416, '关阀时长 → 阀口最高水头（拖这条线改关阀时间）');
  cv.Font.Size := 9; cv.Font.Style := [];

  x0 := 90; x1 := 600; y0 := 440; y1 := 516;
  cv.Pen.Color := $00ECECEC;
  for i := 0 to 2 do
    begin
      h := 40 + i * 80;             // 40 / 120 / 200
      y := y1 - Round((h - 40) / 160 * (y1 - y0));
      cv.MoveTo(x0, y); cv.LineTo(x1, y);
      cv.Font.Color := $00A0A0A0;
      cv.TextOut(46, y - 7, IntToStr(h));
    end;
  cv.Pen.Color := $005050D0;
  y := y1 - Round((H_DESIGN - 40) / 160 * (y1 - y0));
  cv.MoveTo(x0, y); cv.LineTo(x1, y);
  cv.Font.Color := $005050D0;
  cv.TextOut(x1 - 110, y - 15, '设计压力');

  cv.Pen.Color := $003030B0; cv.Pen.Width := 2;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((Max(40, Min(200, FScH[i])) - 40) / 160 * (y1 - y0));
      if i = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;
  for i := 0 to NSCEN - 1 do
    begin
      x := ScPx(i);
      y := y1 - Round((Max(40, Min(200, FScH[i])) - 40) / 160 * (y1 - y0));
      cv.Brush.Color := $003030B0; cv.Brush.Style := bsSolid;
      cv.Ellipse(x - 2, y - 2, x + 2, y + 2);
      cv.Brush.Style := bsClear;
    end;

  x := ScPx(FScene);
  cv.Pen.Color := $00C04040; cv.Pen.Width := 2;
  cv.MoveTo(x, y0); cv.LineTo(x, y1);
  cv.Pen.Width := 1;
  cv.Font.Color := $00C04040;
  cv.TextOut(Min(Max(x - 26, x0), x1 - 60), y1 + 18, Format('当前 %.2f s', [FTc]));

  cv.Font.Color := $00808080;
  cv.TextOut(x0 - 4, y1 + 4, '0.5 s');
  cv.TextOut(x1 - 24, y1 + 4, '20 s');
  cv.TextOut(x0 + 150, y1 + 4, '关阀越慢，升压越小；过了拐点再慢就不划算了');

  if imgBoard <> nil then imgBoard.Picture.Assign(FChart);
  if FCav then
    begin
      cv.Font.Color := $002020C0;
      cv.TextOut(16, 538, '注意：最低水头已低于 −9.5 m，阀后实际会汽化断流，包络只是线性理论值。');
    end;
end;

procedure TLayaHammerForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f m', [FHMaxNow]);
  lblV2.Caption := Format('%.0f m', [FHMinNow]);
  lblV2.Font.Color := IfThen(FHMinNow < 0, TColor($003030C0), TColor($00308070));
  lblV3.Caption := Format('%.0f m', [H_DESIGN]);
  if FNeedTc > 90 then lblV4.Caption := '压不住'
  else lblV4.Caption := Format('%.1f s', [FNeedTc]);
  lblV1.Font.Color := IfThen(FHMaxNow > H_DESIGN, TColor($003030C0), TColor($002B2B2B));
  lblV4.Font.Color := IfThen(FNeedTc <= 20, TColor($00207A40), TColor($00A04020));
end;

procedure TLayaHammerForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('close_s|%.2f', [FTc]));
    sl.Add(Format('h_max_m|%.1f', [FHMaxNow]));
    sl.Add(Format('h_min_m|%.1f', [FHMinNow]));
    sl.Add(Format('h_design_m|%.1f', [H_DESIGN]));
    sl.Add(Format('need_close_s|%.2f', [FNeedTc]));
    sl.Add(Format('joukowsky_m|%.1f', [JOUK]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add(Format('laya_pick|%s', [FLayaPick]));
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaHammerForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

function TLayaHammerForm.ScPx(const i: Integer): Integer;
begin
  Result := 90 + Round(i / (NSCEN - 1) * 510);
end;

function TLayaHammerForm.ScFromPx(const X: Integer): Integer;
var
  i: Integer;
begin
  i := Round((X - 90) / 510 * (NSCEN - 1));
  if i < 0 then i := 0;
  if i > NSCEN - 1 then i := NSCEN - 1;
  Result := i;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaHammerForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (Y < 436) or (Y > 528) then Exit;
  FDragging := True;
  BoardMouseMove(Sender, Shift, X, Y);
end;

procedure TLayaHammerForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  i: Integer;
begin
  if not FDragging then Exit;
  i := ScFromPx(X);
  if i = FScene then Exit;
  FScene := i;
  FTc := FScTc[i];
  RunTc(FTc);
  Render;
  UpdateKpi;
end;

procedure TLayaHammerForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  lblAdvice.Caption := '（关阀时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('close      : %.1f s → 阀口峰 %.0f m，谷 %.0f m（本机 %s）',
    [FTc, FHMaxNow, FHMinNow, LocalKey]));
  SaveStatsCsv;
end;

procedure TLayaHammerForm.btnFastClick(Sender: TObject);
begin
  FScene := 0;
  FTc := FScTc[FScene];
  RunTc(FTc); Render; UpdateKpi;
  lblAdvice.Caption := '（关阀时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 快关 %.1f s → 阀口峰 %.0f m', [FTc, FHMaxNow]));
  SaveStatsCsv;
end;

procedure TLayaHammerForm.btnSlowClick(Sender: TObject);
var
  i: Integer;
begin
  i := NSCEN - 2;                 // 16 s
  FScene := i;
  FTc := FScTc[i];
  RunTc(FTc); Render; UpdateKpi;
  lblAdvice.Caption := '（关阀时长改过，旧判档作废，重点【让 laya 判】）';
  LogLine(Format('preset     : 缓闭 %.1f s → 阀口峰 %.0f m', [FTc, FHMaxNow]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaHammerForm.AttachService;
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

procedure TLayaHammerForm.AttachWork;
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

procedure TLayaHammerForm.AttachDone;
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

procedure TLayaHammerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaHammerForm.btnAdviceClick(Sender: TObject);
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
    'A water transmission main is 1200 m long, wave speed 1000 m/s, diameter 0.6 m, ' +
    'steady flow 0.35 m3/s so steady head at the downstream valve is %.0f m. ' +
    'The pipe design pressure is %.0f m of head. The valve closes linearly in %.1f s. ' +
    'Method of characteristics gives a peak head at the valve of %.0f m and a minimum of %.0f m. ' +
    'Instant closure would give Joukowsky rise of %.0f m. A single-stage linear closure must be ' +
    'longer than %.1f s to keep the peak under the design pressure (scanned from 0.5 to 20 s). ' +
    'Question: keep this closure, close even slower, or add surge protection?',
    [H_STEADY, H_DESIGN, FTc, FHMaxNow, FHMinNow, JOUK, Min(FNeedTc, 99)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'move',
    'Compare peak head with design pressure. If peak is already below design, answer keep. ' +
    'If a single-stage closure within 20 s would fix it, answer slow. If even 20 s is not enough, answer surge.');
  LayaChoiceOption(FQuestions.O['move'], 'keep', 'Keep this closure profile');
  LayaChoiceOption(FQuestions.O['move'], 'slow', 'Close slower');
  LayaChoiceOption(FQuestions.O['move'], 'surge', 'Add surge protection');

  LogLine(Format('advice     : 本机 %s（峰 %.0f m，需 %.1f s）', [LocalKey, FHMaxNow, FNeedTc]));
  lblAdvice.Caption := '（laya 正在看压力包络…）';
  TLayaBusy.Show(Self, '正在判水锤口径…', '模型看包络，本机重跑特征线');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaHammerForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaHammerForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('move');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 → 以包络为准（水头是算出来的）：' + VerdictText;
  SaveStatsCsv;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaHammerForm.BuildUi;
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
      Caption := '水锤 · 关阀多慢才不爆管';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1006; AutoSize := False;
      Caption := '用途：1.2 km 输水管末端关阀，压力波来回跑（2L/a = 2.4 s）。关得快升压 126 m 直接顶穿设计压力，' +
        '关得慢才削得下来。这台用特征线法把沿管包络和阀口时程算出来，回答"到底要多慢"。';
      Font.Size := 9; Font.Color := $00505050;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 1006; AutoSize := False;
      Caption := '操作：① 在底部"关阀时长 → 最高水头"曲线上左右拖 → 上两块图立刻重算 → ②【快关 0.8 s】看爆管、' +
        '【缓闭 16 s】看压住 → ③ 连服务后【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 18; Top := 78; Width := 1006; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 724; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '沿管包络 / 阀口时程 / 关阀时长曲线';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := BoardMouseDown;
      OnMouseMove := BoardMouseMove;
      OnMouseUp := BoardMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '阀口最高'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 148; Top := 8; Caption := '阀口最低'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 148; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $00308070; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '设计压力'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 148; Top := 74; Caption := '需要关阀时长'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 148; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $00207A40; end;

  btnFast := TButton.Create(Self);
  with btnFast do begin Parent := pnlRight; Left := 16; Top := 140; Width := 132; Height := 28; Caption := '快关 0.8 s'; OnClick := btnFastClick; Font.Size := 9; end;
  btnSlow := TButton.Create(Self);
  with btnSlow do begin Parent := pnlRight; Left := 154; Top := 140; Width := 132; Height := 28; Caption := '缓闭 16 s'; OnClick := btnSlowClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 174; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 174; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 212; Width := 282; Height := 96; AutoSize := False;
      WordWrap := True; Caption := '（laya 只判"维持 / 再慢 / 上调压设施"；升压由本机重跑特征线）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 316; Width := 282; Height := 292; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '管长 1200 m、波速 1000 m/s、DN600、稳态 0.35 m³/s；稳态阀口 56.9 m，设计 81.5 m。' + sLineBreak + sLineBreak +
        '算法：特征线法，Δx = 50 m、Δt = 0.05 s、跑 8 s；上游定水头 60 m，' +
        '下游阀门 Q = τ·Q0·sqrt(H/H0)，τ 从 1 线性降到 0。' + sLineBreak + sLineBreak +
        '快关必爆：关阀时间短于 2L/a（2.4 s）时反射波还没回到阀门，升压就是' +
        '儒可夫斯基值 a·v/g ≈ 126 m，关多快都一样；拉过 2.4 s 才随 1/Tc 往下掉。' + sLineBreak + sLineBreak +
        '不是越慢越好：太慢低流量段泵/工况先出问题（本台不演），压到设计压力就收手。' + sLineBreak + sLineBreak +
        '最低水头低于 −9.5 m 会汽化断流，图上单独提示，此时线性理论只作参考。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;
end;

procedure TLayaHammerForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaHammerForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaHammerForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '水锤 · 关阀多慢才不爆管（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  FScTc[0] := 0.5;  FScTc[1] := 1.0;  FScTc[2] := 1.5;  FScTc[3] := 2.0;
  FScTc[4] := 2.5;  FScTc[5] := 3.0;  FScTc[6] := 4.0;  FScTc[7] := 5.0;
  FScTc[8] := 6.0;  FScTc[9] := 8.0;  FScTc[10] := 10.0; FScTc[11] := 12.0;
  FScTc[12] := 15.0; FScTc[13] := 20.0;

  FScene := 1;
  FTc := FScTc[FScene];
  ScanAll;
  RunTc(FTc);
  FLog.Write_('step       : moc+scan ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : 关阀 %.1f s → 阀口峰 %.0f m，谷 %.0f m，需 %.1f s，本机 %s',
    [FTc, FHMaxNow, FHMinNow, FNeedTc, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaHammerForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FScene := 0; FTc := FScTc[0];
        RunTc(FTc);
        LogLine(Format('selftest   : 快关 %.1f s → 峰 %.0f m，谷 %.0f m', [FTc, FHMaxNow, FHMinNow]));
        FScene := 12; FTc := FScTc[12];
        RunTc(FTc);
        LogLine(Format('selftest   : 缓闭 %.1f s → 峰 %.0f m，谷 %.0f m', [FTc, FHMaxNow, FHMinNow]));
        FScene := 1; FTc := FScTc[1];
        RunTc(FTc);
        LogLine(Format('selftest   : 默认 %.1f s → 峰 %.0f m，需 %.1f s', [FTc, FHMaxNow, FNeedTc]));
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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

procedure TLayaHammerForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaHammerForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

end.
