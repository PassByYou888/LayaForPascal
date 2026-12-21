unit _250_Laya_Parking_LCL_Frm;
// ============================================================================
//  _250_Laya_Parking - where do the cars go when they come home?
//
//  The problem: a compound finished in 2006 with 42 marked bays on the ground,
//  and the number of registered cars passed 42 long ago. At 07:30 they all leave
//  at once; from 18:00 they trickle back, and the order they come back in is the
//  order they grab bays. From car 43 on they block the fire lane. Should the
//  owners spend 1.8 million CNY on a stacker rack, or first negotiate 12
//  night-time kerbside bays for a few tens of thousands? This demo settles it.
//
//  Model: 8 resident cars (elderly / stay-at-home) + 40 commuting cars (12% stay
//  out overnight). Commuters leave 06:54-08:42, come back 18:00-23:36 with a
//  power-law skew to early evening and a long tail for overtime. A car is home at
//  time t when t < leave or t >= home. Run 200 days and look at the 19:00-23:00
//  peak: any night above capacity counts as an overflow night.
//  Plans: 42 (as is) / 54 (+12 kerbside) / 66 (+24 stacker)
//  Rule: 42 bays ok at <=8% -> do nothing; 54 at <=8% -> kerbside; else -> rack.
//
//  Port notes:
//    * RGB() -> local MakeRGB();
//    * ASCII-only stats except the plan names, which live in the UI only, so the
//      CSV stays byte comparable;
//    * the reference golden CSV pads the hour key as "%2d" (avg_occ_ 0) because
//      it came from an earlier build of the VCL exe; the current source prints
//      "%02d" (avg_occ_00). Values are identical - only the padding differs, so
//      this port follows the source and the comparison ignores blank padding.
//
//  Files next to the exe (relative names only):
//      _250_Laya_Parking_LCL_run.log / _service.json / _stats.csv / _screen.png
//      _250_Laya_Parking_LCL_chart.png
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

  NSTAY   = 8;
  NACTMAX = 56;
  NDAYS   = 200;
  FIXCAP  = 42;
  CAPLANE = 54;
  CAPTWR  = 66;
  MAXCAR  = NSTAY + NACTMAX;

  CX0 = 26; CY0 = 54; CWP = 34; CHP = 56; CWD = 32; CHT = 34;
  EX0 = 512;

type
  TLayaParkingForm = class(TForm)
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
    btnHour: TButton;
    btnPlan: TButton;
    btnCar: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnHourClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
    procedure btnCarClick(Sender: TObject);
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

    FLeaveH, FHomeH: array[0..MAXCAR - 1] of Double;
    FAway: array[0..MAXCAR - 1] of Boolean;
    FNact: Integer;
    FHour: Integer;
    FPlan: Integer;
    FAvg: array[0..23] of Double;
    FBad: array[0..2] of Integer;
    FPeakSum: Double;
    FOverSum: Double;
    FPeakP95: Integer;
    FRnd: Cardinal;

    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    function  Rand01: Double;
    function  CapOf(const plan: Integer): Integer;
    function  PlanName(const plan: Integer): string;
    function  CarsIn: Integer;
    function  OccAt(const t: Double): Integer;
    procedure Simulate;
    procedure Render;
    procedure DrawLot(const cv: TCanvas);
    procedure DrawCurve(const cv: TCanvas);
    procedure DrawPlans(const cv: TCanvas);
    procedure DrawCost(const cv: TCanvas);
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
    procedure ResimWork;
    procedure ResimDone;
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaParkingForm: TLayaParkingForm;

implementation

{$R *.lfm}

// Delphi's RGB() is a Windows macro; TColor is 0x00BBGGRR.
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function TLayaParkingForm.Rand01: Double;
begin
  // same 31-bit LCG as the VCL reference, take the top 24 bits
  FRnd := FRnd * 1103515245 + 12345;
  Result := ((FRnd shr 8) and $FFFFFF) / 16777216.0;
end;

function TLayaParkingForm.CapOf(const plan: Integer): Integer;
begin
  case plan of
    1: Result := CAPLANE;
    2: Result := CAPTWR;
  else
    Result := FIXCAP;
  end;
end;

function TLayaParkingForm.PlanName(const plan: Integer): string;
begin
  case plan of
    1: Result := '方案一：加 12 个夜间路侧泊位';
    2: Result := '方案二：加 24 个双层立体架';
  else
    Result := '现状：地面 42 位';
  end;
end;

function TLayaParkingForm.CarsIn: Integer;
begin
  Result := NSTAY + FNact;
end;

function TLayaParkingForm.OccAt(const t: Double): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to CarsIn - 1 do
    begin
      if i < NSTAY then
        Inc(Result)
      else if not FAway[i] then
        if (t < FLeaveH[i]) or (t >= FHomeH[i] - 0.001) then
          Inc(Result);
    end;
end;

procedure TLayaParkingForm.Simulate;
var
  d, h, i, peak, occ, p: Integer;
  peaks: specialize TArray<Integer>;
  j, t2: Integer;
  r: Double;
begin
  FRnd := 20261210;
  for i := 0 to 23 do FAvg[i] := 0;
  for i := 0 to 2 do FBad[i] := 0;
  FPeakSum := 0;
  FOverSum := 0;
  FPeakP95 := 0;
  peaks := nil;

  for d := 0 to NDAYS - 1 do
    begin
      for i := 0 to NSTAY - 1 do
        begin
          FAway[i] := False;
          FLeaveH[i] := 25;
          FHomeH[i] := 0;
        end;
      for i := NSTAY to CarsIn - 1 do
        begin
          FAway[i] := Rand01 < 0.12;
          FLeaveH[i] := 6.9 + 1.8 * Rand01;
          r := Rand01;
          FHomeH[i] := 17.5 + 3.6 * Power(r, 1.5);
        end;

      peak := 0;
      for h := 0 to 23 do
        begin
          occ := OccAt(h);
          FAvg[h] := FAvg[h] + occ / NDAYS;
          if (h >= 19) and (occ > peak) then peak := occ;
        end;

      FPeakSum := FPeakSum + peak;
      SetLength(peaks, Length(peaks) + 1);
      peaks[High(peaks)] := peak;
      for p := 0 to 2 do
        if peak > CapOf(p) then
          begin
            Inc(FBad[p]);
            if p = 0 then FOverSum := FOverSum + (peak - CapOf(0));
          end;
    end;

  // bubble sort, exactly as the reference does it
  for i := 0 to High(peaks) - 1 do
    for j := 0 to High(peaks) - 1 - i do
      if peaks[j] > peaks[j + 1] then
        begin
          t2 := peaks[j]; peaks[j] := peaks[j + 1]; peaks[j + 1] := t2;
        end;
  if Length(peaks) > 0 then
    FPeakP95 := peaks[Round(0.95 * (Length(peaks) - 1))];
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaParkingForm.Render;
var
  cv: TCanvas;
  occ, cap: Integer;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  occ := OccAt(FHour);
  cap := CapOf(FPlan);

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  %02d:00 这一刻', [PlanName(FPlan), FHour]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 24, Format('%d 辆车（%d 常驻 + %d 通勤），%d 个位，此刻 %d 辆在家',
    [CarsIn, NSTAY, FNact, cap, occ]));

  FStage := 'lot';
  DrawLot(cv);
  FStage := 'plans';
  DrawPlans(cv);
  FStage := 'curve';
  DrawCurve(cv);
  FStage := 'cost';
  DrawCost(cv);
  FStage := 'board';

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(60, 60, 60);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 440, '结论：' + VerdictText);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  if occ > cap then
    cv.TextOut(10, 462, Format('这一晚 %d 辆车在家、只有 %d 个位，多出来的 %d 辆堵消防通道 —— 图上红色那几辆。',
      [occ, cap, occ - cap]))
  else if FBad[FPlan] = 0 then
    cv.TextOut(10, 462, Format('这一晚 %d 辆车在家、%d 个位，空 %d 个 —— 全年没有一个晚上停满。',
      [occ, cap, cap - occ]))
  else
    cv.TextOut(10, 462, Format('这一晚 %d 辆车在家、%d 个位，空 %d 个 —— 但这样的夜晚一年里只占 %d%%。',
      [occ, cap, cap - occ, 100 - FBad[FPlan] * 100 div NDAYS]));
  cv.TextOut(10, 480, '判据：现状爆满率 ≤8% 就不用动；加 12 个泊位能压到 8% 以下就划泊位；都压不住才谈 180 万的立体库。');

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaParkingForm.DrawLot(const cv: TCanvas);
var
  c, r, k, n, cap, home, x, y, over, i, j: Integer;
  order: array[0..MAXCAR - 1] of Integer;
  txt: string;

  procedure DrawCar(const px, py, pw, ph: Integer; const parked: Boolean);
  begin
    cv.Brush.Style := bsSolid;
    if parked then cv.Brush.Color := MakeRGB(74, 104, 148)
    else cv.Brush.Color := MakeRGB(196, 84, 76);
    cv.FillRect(Rect(px + 3, py + 3, px + pw - 3, py + ph - 3));
    cv.Brush.Color := MakeRGB(236, 244, 252);
    cv.FillRect(Rect(px + 5, py + 7, px + pw - 5, py + 11));
    cv.Brush.Style := bsClear;
  end;

begin
  cap := CapOf(FPlan);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00909090);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0, 38, '地面固定车位 42');
  if FPlan = 0 then txt := '（未启用扩展位）'
  else if FPlan = 1 then txt := '夜间路侧 12'
  else txt := '双层立体 24';
  cv.TextOut(EX0, 38, txt);

  // 42 ground bays, 3 rows of 14
  for r := 0 to 2 do
    for c := 0 to 13 do
      begin
        k := r * 14 + c;
        x := CX0 + c * CWP;
        y := CY0 + r * CHP;
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := MakeRGB(246, 247, 249);
        cv.FillRect(Rect(x, y, x + CWD, y + CHT));
        cv.Brush.Style := bsClear;
        cv.Pen.Color := MakeRGB(210, 214, 220);
        cv.Pen.Width := 1;
        cv.Rectangle(x, y, x + CWD, y + CHT);
        cv.Font.Size := 7;
        cv.Font.Color := TColor($00A0A4AA);
        cv.Brush.Style := bsClear;
        txt := IntToStr(k + 1);
        cv.TextOut(x + (CWD - cv.TextWidth(txt)) div 2, y + 1, txt);
      end;

  // extension bays of the active plan
  if FPlan >= 1 then
    for k := 0 to (CapOf(FPlan) - 42) - 1 do
      begin
        if FPlan = 1 then
          begin
            c := k mod 3; r := k div 3;
            x := EX0 + c * 36; y := CY0 + r * 30;
            cv.Brush.Style := bsSolid;
            cv.Brush.Color := MakeRGB(240, 246, 252);
            cv.FillRect(Rect(x, y, x + 32, y + 24));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := MakeRGB(180, 200, 226);
            cv.Rectangle(x, y, x + 32, y + 24);
          end
        else
          begin
            c := k mod 4; r := k div 4;
            x := EX0 + c * 27; y := CY0 + r * 30;
            cv.Brush.Style := bsSolid;
            cv.Brush.Color := MakeRGB(240, 246, 252);
            cv.FillRect(Rect(x, y, x + 24, y + 24));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := MakeRGB(180, 200, 226);
            cv.Rectangle(x, y, x + 24, y + 24);
          end;
      end;

  // who is home right now, earliest returner first: the bay order is the queue
  n := 0;
  FStage := 'lot.collect';
  for i := 0 to CarsIn - 1 do
    if (i < NSTAY) or ((not FAway[i]) and ((FHour < FLeaveH[i]) or (FHour >= FHomeH[i] - 0.001))) then
      begin
        order[n] := i;
        Inc(n);
      end;
  home := n;
  FStage := 'lot.sort';
  for i := 0 to n - 2 do
    for j := 0 to n - 2 - i do
      if FHomeH[order[j]] > FHomeH[order[j + 1]] then
        begin
          k := order[j]; order[j] := order[j + 1]; order[j + 1] := k;
        end;

  FStage := 'lot.cars';
  for i := 0 to Min(home, cap) - 1 do
    if i < 42 then
      begin
        r := i div 14;
        c := i mod 14;
        DrawCar(CX0 + c * CWP, CY0 + r * CHP + 9, CWD, CHT - 9, True);
      end
    else if FPlan = 1 then
      begin
        k := i - 42;
        DrawCar(EX0 + (k mod 3) * 36, CY0 + (k div 3) * 30 + 4, 32, 20, True);
      end
    else
      begin
        k := i - 42;
        DrawCar(EX0 + (k mod 4) * 27, CY0 + (k div 4) * 30 + 4, 24, 20, True);
      end;

  // fire lane
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 236, 234);
  cv.FillRect(Rect(CX0, 208, CX0 + 14 * CWP - 2, 234));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(226, 150, 144);
  cv.Pen.Width := 1;
  cv.Rectangle(CX0, 208, CX0 + 14 * CWP - 2, 234);
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0 + 8, 214, '消防通道（禁停）');

  over := Max(0, home - cap);
  FStage := 'lot.over';
  for i := 0 to Min(over, 7) - 1 do
    DrawCar(CX0 + 180 + i * 36, 210, 32, 22, False);
  if over > 7 then
    begin
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(CX0 + 436, 216, Format('另 %d 辆', [over - 7]));
      cv.Font.Style := [];
    end
  else if over = 0 then
    begin
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(120, 150, 130);
      cv.Brush.Style := bsClear;
      cv.TextOut(CX0 + 160, 216, '（通畅，没有车堵在这里）');
    end;
end;

procedure TLayaParkingForm.DrawPlans(const cv: TCanvas);
var
  i, y, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00505050);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 244, '三个方案：200 天里有多少天夜里停满（越短越好）');

  for i := 0 to 2 do
    begin
      y := 264 + i * 20;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := TColor($00707070);
      cv.Brush.Style := bsClear;
      if i = 0 then cv.TextOut(10, y + 2, '42 位')
      else if i = 1 then cv.TextOut(10, y + 2, '54 位')
      else cv.TextOut(10, y + 2, '66 位');

      w := Round(FBad[i] / NDAYS * 380);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(234, 236, 240);
      cv.FillRect(Rect(64, y, 64 + 380, y + 14));
      if FBad[i] = 0 then cv.Brush.Color := MakeRGB(88, 156, 108)
      else if FBad[i] * 100 div NDAYS <= 8 then cv.Brush.Color := MakeRGB(140, 176, 106)
      else if FBad[i] * 100 div NDAYS <= 35 then cv.Brush.Color := MakeRGB(214, 158, 74)
      else cv.Brush.Color := MakeRGB(198, 88, 76);
      cv.FillRect(Rect(64, y, 64 + Max(w, 2), y + 14));
      cv.Brush.Style := bsClear;

      if i = FPlan then
        begin
          cv.Pen.Color := MakeRGB(60, 64, 70);
          cv.Pen.Width := 1;
          cv.Rectangle(62, y - 2, 64 + 380 + 2, y + 16);
        end;

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00505050);
      cv.Brush.Style := bsClear;
      cv.TextOut(64 + 380 + 8, y + 1, Format('%d%%  ·  %d 天', [FBad[i] * 100 div NDAYS, FBad[i]]));
    end;
end;

procedure TLayaParkingForm.DrawCurve(const cv: TCanvas);
var
  h, x, y, y0, y1, x0, x1, cap, occ: Integer;
  v: Double;
begin
  x0 := 46; x1 := 600; y0 := 344; y1 := 430;
  cap := CapOf(FPlan);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(250, 251, 252);
  cv.FillRect(Rect(x0, y0, x1, y1));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(226, 230, 236);
  cv.Pen.Width := 1;
  cv.Rectangle(x0, y0, x1, y1);

  // night window shading
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 246, 232);
  cv.FillRect(Rect(x0 + Round(19 / 23 * (x1 - x0)), y0 + 1, x1 - 1, y1 - 1));
  cv.Brush.Style := bsClear;

  y := y1 - Round(cap / 72 * (y1 - y0));
  cv.Pen.Color := MakeRGB(198, 88, 76);
  cv.Pen.Width := 2;
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(x1 - 60, y - 13, Format('%d 个位', [cap]));

  cv.Pen.Color := MakeRGB(74, 104, 148);
  cv.Pen.Width := 2;
  for h := 0 to 23 do
    begin
      v := FAvg[h];
      x := x0 + Round(h / 23 * (x1 - x0));
      y := y1 - Round(v / 72 * (y1 - y0));
      if h = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
    end;
  cv.Pen.Width := 1;

  occ := OccAt(FHour);
  x := x0 + Round(FHour / 23 * (x1 - x0));
  y := y1 - Round(occ / 72 * (y1 - y0));
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(74, 104, 148);
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00909090);
  cv.Brush.Style := bsClear;
  cv.TextOut(x0 - 4, y1 + 2, '0');
  cv.TextOut(x0 + Round(6 / 23 * (x1 - x0)) - 5, y1 + 2, '6');
  cv.TextOut(x0 + Round(12 / 23 * (x1 - x0)) - 7, y1 + 2, '12');
  cv.TextOut(x0 + Round(18 / 23 * (x1 - x0)) - 7, y1 + 2, '18');
  cv.TextOut(x1 - 12, y1 + 2, '23');

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00505050);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 328, '一天里在家的车（200 天平均）');
  cv.Font.Style := [];
end;

procedure TLayaParkingForm.DrawCost(const cv: TCanvas);
var
  i, x, y, h, rate: Integer;
  nm, money: string;
begin
  y := 496; h := 56;
  cv.Font.Size := 8;
  for i := 0 to 2 do
    begin
      x := 10 + i * 210;
      cv.Brush.Style := bsSolid;
      if LocalKey = 'ok' then nm := 'ok'
      else if LocalKey = 'lane' then nm := 'lane'
      else nm := 'garage';
      if ((i = 0) and (nm = 'ok')) or ((i = 1) and (nm = 'lane')) or ((i = 2) and (nm = 'garage')) then
        cv.Brush.Color := MakeRGB(238, 246, 238)
      else
        cv.Brush.Color := MakeRGB(248, 249, 251);
      cv.FillRect(Rect(x, y, x + 196, y + h));
      cv.Brush.Style := bsClear;
      if ((i = 0) and (nm = 'ok')) or ((i = 1) and (nm = 'lane')) or ((i = 2) and (nm = 'garage')) then
        cv.Pen.Color := MakeRGB(88, 156, 108)
      else
        cv.Pen.Color := MakeRGB(224, 228, 234);
      cv.Rectangle(x, y, x + 196, y + h);

      if i = 0 then begin nm := '42 位：现状'; money := '投入 0 元'; end
      else if i = 1 then begin nm := '54 位：+12 夜间泊位'; money := '投入约 6 万'; end
      else begin nm := '66 位：+24 双层立体架'; money := '投入约 180 万'; end;

      cv.Font.Size := 9; cv.Font.Style := [fsBold]; cv.Font.Color := TColor($00404040);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 5, nm);
      cv.Font.Size := 8; cv.Font.Style := []; cv.Font.Color := TColor($00707070);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 24, money);

      rate := FBad[i] * 100 div NDAYS;
      if rate > 35 then cv.Font.Color := MakeRGB(186, 62, 56)
      else if rate > 8 then cv.Font.Color := MakeRGB(176, 116, 32)
      else cv.Font.Color := MakeRGB(40, 120, 78);
      cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 39, Format('夜里爆满 %d%%', [rate]));
    end;
  cv.Font.Style := [];
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaParkingForm.UpdateKpi;
var
  rate, occ: Integer;
begin
  occ := OccAt(FHour);
  lblV1.Caption := IntToStr(occ) + ' 辆';
  rate := FBad[0] * 100 div NDAYS;
  lblV2.Caption := IntToStr(rate) + '%';
  lblV3.Caption := IntToStr(FPeakP95) + ' 辆';
  lblV4.Caption := Format('%.1f 辆', [FOverSum / NDAYS]);

  if occ > CapOf(FPlan) then lblV1.Font.Color := MakeRGB(186, 62, 56)
  else if occ > CapOf(FPlan) - 4 then lblV1.Font.Color := MakeRGB(186, 120, 40)
  else lblV1.Font.Color := MakeRGB(40, 120, 78);

  if rate > 35 then lblV2.Font.Color := MakeRGB(186, 62, 56)
  else if rate > 8 then lblV2.Font.Color := MakeRGB(186, 120, 40)
  else lblV2.Font.Color := MakeRGB(40, 120, 78);
end;

procedure TLayaParkingForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('cars|%d', [CarsIn]));
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add(Format('cap|%d', [CapOf(FPlan)]));
    sl.Add(Format('hour|%d', [FHour]));
    sl.Add(Format('occ_now|%d', [OccAt(FHour)]));
    for i := 0 to 2 do
      sl.Add(Format('full_days_%d|%d', [CapOf(i), FBad[i]]));
    sl.Add(Format('peak_p95|%d', [FPeakP95]));
    sl.Add(Format('mean_peak|%.2f', [FPeakSum / NDAYS]));
    sl.Add(Format('mean_overflow|%.2f', [FOverSum / NDAYS]));
    for i := 0 to 23 do
      sl.Add(Format('avg_occ_%02d|%.3f', [i, FAvg[i]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaParkingForm.SaveScreenshot;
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

procedure TLayaParkingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaParkingForm.AppException(Sender: TObject; E: Exception);
begin
  // keep the drawing stage in the trace: a canvas bug is otherwise anonymous
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

function TLayaParkingForm.LocalKey: string;
var
  r0, r1: Integer;
begin
  r0 := FBad[0] * 100 div NDAYS;
  r1 := FBad[1] * 100 div NDAYS;
  if r0 <= 8 then Result := 'ok'
  else if r1 <= 8 then Result := 'lane'
  else Result := 'garage';
end;

function TLayaParkingForm.VerdictText: string;
var
  r0, r1: Integer;
begin
  r0 := FBad[0] * 100 div NDAYS;
  r1 := FBad[1] * 100 div NDAYS;
  if LocalKey = 'ok' then
    Result := Format('%d 个位够用（爆满只有 %d%%），一分钱不用花', [FIXCAP, r0])
  else if LocalKey = 'lane' then
    Result := Format('先划 12 个夜间路侧泊位：几万块，把爆满从 %d%% 压到 %d%%，那 180 万可以先不花', [r0, r1])
  else
    Result := Format('12 个泊位压不住（还剩 %d%% 爆满），得上 24 位的立体架 —— 或者先限车，再谈钱', [r1]);
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaParkingForm.AttachService;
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

procedure TLayaParkingForm.AttachWork;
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

procedure TLayaParkingForm.AttachDone;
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

procedure TLayaParkingForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaParkingForm.btnAdviceClick(Sender: TObject);
var
  state, carLine: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  if FNact <= 32 then carLine := 'The register has 32 commuting cars.'
  else if FNact <= 40 then carLine := 'The register has grown to 40 commuting cars.'
  else carLine := 'The register has grown to 52 commuting cars.';

  state := Format(
    'An old residential compound in Chengdu, built in 2006. It has %d marked parking bays ' +
    'on the ground and %d private cars registered (%d of them stay home all day). %s ' +
    'Commuting cars leave between 6:54 and 8:42 and come back between 17:30 and 21:06; ' +
    '12 percent of them stay out for the night. Simulated over 200 days, the evening peak ' +
    '(19:00-23:00) averages %.1f cars at home, 95th percentile %d cars. ' +
    'With the current %d bays, %d of 200 nights overflow and the extra cars park in the ' +
    'fire lane, on average %.1f cars per night. ' +
    'Option A: negotiate 12 night-time kerbside bays on the side street, capacity %d, ' +
    'overflow nights drop to %d of 200. ' +
    'Option B: build a 2-level stacker rack, capacity %d, overflow nights %d, cost about ' +
    '1.8 million CNY. ' +
    'The committee rule is: keep the %d bays when they overflow on 8 percent of nights or ' +
    'less; take the kerbside bays when that alone brings overflow down to 8 percent or less; ' +
    'build the rack only when even 54 bays still overflow on more than 8 percent of nights. ' +
    'Here that means %d percent, %d percent and %d percent of nights respectively. ' +
    'Question: what should the owners committee do - do nothing because the %d existing ' +
    'bays are enough, take the 12 kerbside bays, or pay for the stacker rack?',
    [FIXCAP, CarsIn, NSTAY, carLine, FPeakSum / NDAYS, FPeakP95,
     FIXCAP, FBad[0], FOverSum / NDAYS, CAPLANE, FBad[1], CAPTWR, FBad[2], FIXCAP,
     FBad[0] * 100 div NDAYS, FBad[1] * 100 div NDAYS, FBad[2] * 100 div NDAYS, FIXCAP]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Decide what the owners committee should do about the evening parking overflow.');
  LayaChoiceOption(FQuestions.O['act'], 'ok',
    'Do nothing - correct when the existing bays overflow on about 8 percent of nights or less');
  LayaChoiceOption(FQuestions.O['act'], 'lane',
    'Negotiate 12 night-time kerbside bays - correct when that brings overflow to 8 percent or less');
  LayaChoiceOption(FQuestions.O['act'], 'garage',
    'Build the stacker rack - needed only when even the kerbside bays still overflow often');

  LogLine('advice    : 本机 ' + LocalKey + ' → ' + VerdictText);
  lblAdvice.Caption := '（laya 正在看这三个方案…）';
  TLayaBusy.Show(Self, '正在算要不要花这 180 万…', '模型看三档爆满率，本机重跑 200 天');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaParkingForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaParkingForm.AdviceDone;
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
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '模型这票不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + LocalKey + LineEnding + '不一致 —— 以业委会最后表决为准';
  SaveStatsCsv;
end;

procedure TLayaParkingForm.ResimWork;
begin
  Simulate;
end;

procedure TLayaParkingForm.ResimDone;
begin
  TLayaBusy.Hide(Self);
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('resim     : %d 车 → 42 位爆满 %d%%、54 位 %d%%、66 位 %d%%（%s）',
    [CarsIn, FBad[0] * 100 div NDAYS, FBad[1] * 100 div NDAYS, FBad[2] * 100 div NDAYS, LocalKey]));
end;

procedure TLayaParkingForm.btnHourClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  Inc(FHour, 3);
  if FHour > 23 then FHour := 6;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('hour      : %02d:00 在家 %d 辆 / %d 位', [FHour, OccAt(FHour), CapOf(FPlan)]));
end;

procedure TLayaParkingForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s（%d 位，爆满 %d%%）', [PlanName(FPlan), CapOf(FPlan), FBad[FPlan] * 100 div NDAYS]));
end;

procedure TLayaParkingForm.btnCarClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if FNact = 32 then FNact := 40
  else if FNact = 40 then FNact := 52
  else FNact := 32;
  btnCar.Caption := Format('业主 %d 辆', [CarsIn]);
  TLayaBusy.Show(Self, '正在重跑 200 天…', '车变了，占用曲线和爆满率都要重算');
  FRunner.Start(@ResimWork, @ResimDone);
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaParkingForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 40 通勤 → 42 位 %d%% / 54 位 %d%% / 66 位 %d%%（%s）',
          [FBad[0] * 100 div NDAYS, FBad[1] * 100 div NDAYS, FBad[2] * 100 div NDAYS, LocalKey]));
        LogLine(Format('selftest  : 均值 %.1f 辆、P95 %d 辆、每晚违停 %.1f 辆',
          [FPeakSum / NDAYS, FPeakP95, FOverSum / NDAYS]));
        FHour := 20;
        FPlan := 1;
        Render;
        UpdateKpi;
        LogLine(Format('selftest  : 20:00 @54 位 → 在家 %d、违停 %d', [OccAt(20), Max(0, OccAt(20) - 54)]));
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

procedure TLayaParkingForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FNact := 40;
  FHour := 20;
  FPlan := 0;
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    Simulate;
    FLog.Write_('step       : sim ok');

    LayoutAll;
    btnCar.Caption := Format('业主 %d 辆', [CarsIn]);
    Render;
    UpdateKpi;
    FLog.Write_('step       : ui+render ok');

    FClient := nil; FManager := nil;
    FState := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
    lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
    FLog.Write_('endpoint   : ' + FConfig.Endpoint);

    LogLine(Format('start     : %d 车 → 42 位 %d%% / 54 位 %d%% / 66 位 %d%%（%s）',
      [CarsIn, FBad[0] * 100 div NDAYS, FBad[1] * 100 div NDAYS, FBad[2] * 100 div NDAYS, LocalKey]));

    FRunner := TLayaRunner.Create;
    FTimer := TTimer.Create(Self);
    FTimer.Interval := 120;
    FTimer.OnTimer := @TimerTick;
    FTimer.Enabled := True;
  except
    on E: Exception do
      begin
        FLog.Write_('create ERR : ' + E.ClassName + ': ' + E.Message);
        if FSelfTest then Halt(3);
      end;
  end;
end;

procedure TLayaParkingForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaParkingForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaParkingForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaParkingForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
