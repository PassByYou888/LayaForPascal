unit Laya_Parking_Frm;
// ============================================================================
//  _250_Laya_Parking - 停车：晚上回来停哪
//
//  行业痛点：老小区 06 年交房，地面划了 42 个位，登记的私家车早过了这个数。
//  早上 7 点半一窝蜂开走，晚上 6 点之后陆续回来 —— 回来的顺序就是抢位的顺序，
//  第 43 辆开始只能停消防通道。要不要建立体车库（180 万）？还是先跟交警谈
//  12 个夜间路侧泊位（几万块）？这台就把这两笔钱算清楚。
//
//  模型：8 辆常驻车（老人/全职）+ 40 辆通勤车（12% 当夜不回）。
//        离家 6:54-8:42，回家 18:00-23:36（幂律偏早，长尾是加班）。
//        某时刻在家的判据：t < 离家 or t >= 回家。
//        跑 200 天，看每晚 19-23 点的峰值，超过车位数算"爆满天"。
//  方案：42（现状）/ 54（+12 路侧夜间泊位）/ 66（+24 双层立体架）
//  判据：42 位 ≤8% → 不动；54 位 ≤8% → 划泊位；否则 → 立体库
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

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnHour, btnPlan, btnCar, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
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
    procedure btnHourClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
    procedure btnCarClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaParkingForm: TLayaParkingForm;

implementation

{$R *.dfm}

function TLayaParkingForm.Rand01: Double;
begin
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
  peaks: TArray<Integer>;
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

  for i := 0 to High(peaks) - 1 do
    for j := 0 to High(peaks) - 1 - i do
      if peaks[j] > peaks[j + 1] then
        begin
          t2 := peaks[j]; peaks[j] := peaks[j + 1]; peaks[j + 1] := t2;
        end;
  if Length(peaks) > 0 then
    FPeakP95 := peaks[Round(0.95 * (Length(peaks) - 1))];
end;

{ ---------------------------------------------------------------- 画面 --- }

procedure TLayaParkingForm.Render;
var
  cv: TCanvas;
  occ, cap: Integer;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  occ := OccAt(FHour);
  cap := CapOf(FPlan);

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  %02d:00 这一刻', [PlanName(FPlan), FHour]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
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
  cv.Font.Color := RGB(60, 60, 60);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 440, '结论：' + VerdictText);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00707070;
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

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaParkingForm.DrawLot(const cv: TCanvas);
var
  c, r, k, n, cap, home, x, y, over, i, j: Integer;
  order: array[0..MAXCAR - 1] of Integer;
  txt: string;

  procedure DrawCar(const px, py, pw, ph: Integer; const parked: Boolean);
  begin
    cv.Brush.Style := bsSolid;
    if parked then cv.Brush.Color := RGB(74, 104, 148)
    else cv.Brush.Color := RGB(196, 84, 76);
    cv.FillRect(Rect(px + 3, py + 3, px + pw - 3, py + ph - 3));
    cv.Brush.Color := RGB(236, 244, 252);
    cv.FillRect(Rect(px + 5, py + 7, px + pw - 5, py + 11));
    cv.Brush.Style := bsClear;
  end;

begin
  cap := CapOf(FPlan);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00909090;
  cv.Brush.Style := bsClear;
  cv.TextOut(CX0, 38, '地面固定车位 42');
  if FPlan = 0 then txt := '（未启用扩展位）'
  else if FPlan = 1 then txt := '夜间路侧 12'
  else txt := '双层立体 24';
  cv.TextOut(EX0, 38, txt);

  for r := 0 to 2 do
    for c := 0 to 13 do
      begin
        k := r * 14 + c;
        x := CX0 + c * CWP;
        y := CY0 + r * CHP;
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := RGB(246, 247, 249);
        cv.FillRect(Rect(x, y, x + CWD, y + CHT));
        cv.Brush.Style := bsClear;
        cv.Pen.Color := RGB(210, 214, 220);
        cv.Pen.Width := 1;
        cv.Rectangle(x, y, x + CWD, y + CHT);
        cv.Font.Size := 7;
        cv.Font.Color := $00A0A4AA;
        cv.Brush.Style := bsClear;
        txt := IntToStr(k + 1);
        cv.TextOut(x + (CWD - cv.TextWidth(txt)) div 2, y + 1, txt);
      end;

  if FPlan >= 1 then
    for k := 0 to (CapOf(FPlan) - 42) - 1 do
      begin
        if FPlan = 1 then
          begin
            c := k mod 3; r := k div 3;
            x := EX0 + c * 36; y := CY0 + r * 30;
            cv.Brush.Style := bsSolid;
            cv.Brush.Color := RGB(240, 246, 252);
            cv.FillRect(Rect(x, y, x + 32, y + 24));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := RGB(180, 200, 226);
            cv.Rectangle(x, y, x + 32, y + 24);
          end
        else
          begin
            c := k mod 4; r := k div 4;
            x := EX0 + c * 27; y := CY0 + r * 30;
            cv.Brush.Style := bsSolid;
            cv.Brush.Color := RGB(240, 246, 252);
            cv.FillRect(Rect(x, y, x + 24, y + 24));
            cv.Brush.Style := bsClear;
            cv.Pen.Color := RGB(180, 200, 226);
            cv.Rectangle(x, y, x + 24, y + 24);
          end;
      end;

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

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 236, 234);
  cv.FillRect(Rect(CX0, 208, CX0 + 14 * CWP - 2, 234));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(226, 150, 144);
  cv.Pen.Width := 1;
  cv.Rectangle(CX0, 208, CX0 + 14 * CWP - 2, 234);
  cv.Font.Size := 8;
  cv.Font.Color := RGB(186, 62, 56);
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
      cv.Font.Color := RGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(CX0 + 436, 216, Format('另 %d 辆', [over - 7]));
      cv.Font.Style := [];
    end
  else if over = 0 then
    begin
      cv.Font.Size := 8;
      cv.Font.Color := RGB(120, 150, 130);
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
  cv.Font.Color := $00505050;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 244, '三个方案：200 天里有多少天夜里停满（越短越好）');

  for i := 0 to 2 do
    begin
      y := 264 + i * 20;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := $00707070;
      cv.Brush.Style := bsClear;
      if i = 0 then cv.TextOut(10, y + 2, '42 位')
      else if i = 1 then cv.TextOut(10, y + 2, '54 位')
      else cv.TextOut(10, y + 2, '66 位');

      w := Round(FBad[i] / NDAYS * 380);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(234, 236, 240);
      cv.FillRect(Rect(64, y, 64 + 380, y + 14));
      if FBad[i] = 0 then cv.Brush.Color := RGB(88, 156, 108)
      else if FBad[i] * 100 div NDAYS <= 8 then cv.Brush.Color := RGB(140, 176, 106)
      else if FBad[i] * 100 div NDAYS <= 35 then cv.Brush.Color := RGB(214, 158, 74)
      else cv.Brush.Color := RGB(198, 88, 76);
      cv.FillRect(Rect(64, y, 64 + Max(w, 2), y + 14));
      cv.Brush.Style := bsClear;

      if i = FPlan then
        begin
          cv.Pen.Color := RGB(60, 64, 70);
          cv.Pen.Width := 1;
          cv.Rectangle(62, y - 2, 64 + 380 + 2, y + 16);
        end;

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00505050;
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
  cv.Brush.Color := RGB(250, 251, 252);
  cv.FillRect(Rect(x0, y0, x1, y1));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := RGB(226, 230, 236);
  cv.Pen.Width := 1;
  cv.Rectangle(x0, y0, x1, y1);

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 246, 232);
  cv.FillRect(Rect(x0 + Round(19 / 23 * (x1 - x0)), y0 + 1, x1 - 1, y1 - 1));
  cv.Brush.Style := bsClear;

  y := y1 - Round(cap / 72 * (y1 - y0));
  cv.Pen.Color := RGB(198, 88, 76);
  cv.Pen.Width := 2;
  cv.MoveTo(x0, y);
  cv.LineTo(x1, y);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(x1 - 60, y - 13, Format('%d 个位', [cap]));

  cv.Pen.Color := RGB(74, 104, 148);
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
  cv.Brush.Color := RGB(74, 104, 148);
  cv.Ellipse(x - 4, y - 4, x + 4, y + 4);
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Color := $00909090;
  cv.Brush.Style := bsClear;
  cv.TextOut(x0 - 4, y1 + 2, '0');
  cv.TextOut(x0 + Round(6 / 23 * (x1 - x0)) - 5, y1 + 2, '6');
  cv.TextOut(x0 + Round(12 / 23 * (x1 - x0)) - 7, y1 + 2, '12');
  cv.TextOut(x0 + Round(18 / 23 * (x1 - x0)) - 7, y1 + 2, '18');
  cv.TextOut(x1 - 12, y1 + 2, '23');

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00505050;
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
        cv.Brush.Color := RGB(238, 246, 238)
      else
        cv.Brush.Color := RGB(248, 249, 251);
      cv.FillRect(Rect(x, y, x + 196, y + h));
      cv.Brush.Style := bsClear;
      if ((i = 0) and (nm = 'ok')) or ((i = 1) and (nm = 'lane')) or ((i = 2) and (nm = 'garage')) then
        cv.Pen.Color := RGB(88, 156, 108)
      else
        cv.Pen.Color := RGB(224, 228, 234);
      cv.Rectangle(x, y, x + 196, y + h);

      if i = 0 then begin nm := '42 位：现状'; money := '投入 0 元'; end
      else if i = 1 then begin nm := '54 位：+12 夜间泊位'; money := '投入约 6 万'; end
      else begin nm := '66 位：+24 双层立体架'; money := '投入约 180 万'; end;

      cv.Font.Size := 9; cv.Font.Style := [fsBold]; cv.Font.Color := $00404040;
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 5, nm);
      cv.Font.Size := 8; cv.Font.Style := []; cv.Font.Color := $00707070;
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 24, money);

      rate := FBad[i] * 100 div NDAYS;
      if rate > 35 then cv.Font.Color := RGB(186, 62, 56)
      else if rate > 8 then cv.Font.Color := RGB(176, 116, 32)
      else cv.Font.Color := RGB(40, 120, 78);
      cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 39, Format('夜里爆满 %d%%', [rate]));
    end;
  cv.Font.Style := [];
end;

{ ---------------------------------------------------------------- KPI --- }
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

  if occ > CapOf(FPlan) then lblV1.Font.Color := RGB(186, 62, 56)
  else if occ > CapOf(FPlan) - 4 then lblV1.Font.Color := RGB(186, 120, 40)
  else lblV1.Font.Color := RGB(40, 120, 78);

  if rate > 35 then lblV2.Font.Color := RGB(186, 62, 56)
  else if rate > 8 then lblV2.Font.Color := RGB(186, 120, 40)
  else lblV2.Font.Color := RGB(40, 120, 78);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaParkingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaParkingForm.AppException(Sender: TObject; E: Exception);
begin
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

{ ---------------------------------------------------------------- 服务 --- }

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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '模型这票不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 —— 以业委会最后表决为准';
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
  LogLine(Format('hour      : %02d:00 在家 %d 辆 / %d 位', [FHour, OccAt(FHour), CapOf(FPlan)]));
end;

procedure TLayaParkingForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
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
  FRunner.Start(ResimWork, ResimDone);
end;

{ ------------------------------------------------------------------ 壳 --- }

procedure TLayaParkingForm.TimerTick(Sender: TObject);
begin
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
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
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

procedure TLayaParkingForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FNact := 40;
  FHour := 20;
  FPlan := 0;

  Caption := '停车 · 晚上回来停哪（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  Simulate;
  FLog.Write_('step       : sim ok');

  BuildUi;
  btnCar.Caption := Format('业主 %d 辆', [CarsIn]);
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  LogLine(Format('start     : %d 车 → 42 位 %d%% / 54 位 %d%% / 66 位 %d%%（%s）',
    [CarsIn, FBad[0] * 100 div NDAYS, FBad[1] * 100 div NDAYS, FBad[2] * 100 div NDAYS, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaParkingForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    if not (FSelfTest and FCaptured) then
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
  except
    on E: Exception do LogLine('screen error: ' + E.Message);
  end;
  if FTimer <> nil then FTimer.Enabled := False;
  FLog.Write_('---- shut-down ----');
end;

procedure TLayaParkingForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaParkingForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 100;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8; Caption := '停车 · 晚上回来停哪';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 38; AutoSize := False;
      WordWrap := True;
      Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：06 年的老小区，地面 42 个位，可登记的私家车从 40 辆涨到了 60 辆。晚上下班陆续回来，回来的顺序就是抢位的顺序，' +
        '第 43 辆开始堵消防通道。要不要花 180 万建立体库？还是几万块先划 12 个夜间路侧泊位？这台把两笔钱算清楚。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 74; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption :=
        '操作：① 【时刻 +3h】看车位的潮汐 → ② 【换方案】在 42 / 54 / 66 位之间切 → ③ 【业主 +8 辆】找临界点 → ④ 【连接服务】后【让 laya 判】';
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 736; Top := 34; Width := 300; AutoSize := False;
      Font.Size := 9; Font.Color := $00808080; Caption := '服务：尚未连接';
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 100; Width := 716; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3; Caption := '车位平面 / 三档方案 / 24 小时占用';
      Font.Size := 9; Font.Color := $00808080;
    end;

  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 616;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '此刻在家的车'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '42 位爆满率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '夜间高峰 P95'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '每晚违停'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnHour := TButton.Create(Self);
  with btnHour do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 130; Height := 28;
      Caption := '时刻 +3h'; OnClick := btnHourClick;
    end;
  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 160; Top := 128; Width := 130; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnCar := TButton.Create(Self);
  with btnCar do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 130; Height := 28;
      Caption := '业主 48 辆'; OnClick := btnCarClick;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 160; Top := 164; Width := 130; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 274; Height := 28;
      Caption := '让 laya 判：要不要花这 180 万'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 90;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 332; Width := 280; Height := 268;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这台在算什么' + sLineBreak +
        '· 8 辆常驻车（老人/全职）全天在，32-52' + sLineBreak +
        '  辆通勤车 6:54-8:42 走、17:30-21:06 回。' + sLineBreak +
        '· 12% 通勤车当夜不回（停单位/外面）。' + sLineBreak +
        '· 在家的判据：t < 离家 或 t >= 回家。' + sLineBreak +
        '· 跑 200 天，看每晚 19-23 点的峰值，' + sLineBreak +
        '  超过车位数的天算"爆满天"。' + sLineBreak +
        '· 回来早的先占位，多出来的堵消防通' + sLineBreak +
        '  道 —— 就是业主投诉的那张照片。' + sLineBreak + sLineBreak +
        '· 判据：42 位爆满 ≤8% → 不动；54 位' + sLineBreak +
        '  ≤8% → 划 12 个夜间泊位；还不行 →' + sLineBreak +
        '  才谈 180 万的立体架。' + sLineBreak + sLineBreak +
        '· 关键在峰值离 54 位有多近：业主再' + sLineBreak +
        '  多 12 辆，结论就可能翻过去。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 146;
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

procedure TLayaParkingForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaParkingForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
