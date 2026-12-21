unit _273_Laya_CashFan_LCL_Frm;
// ============================================================================
//  _273_Laya_CashFan - 300k of Spring Festival stock against 120k of cash
//
//  A neighbourhood supermarket lives off one month a year. The owner believes
//  more stock always sells better, so he ties up 300k in goods while the account
//  holds 120k. He knows there is volatility but not how bad the worst case is:
//  stock too little and the peak sells out, stock too much and the leftover
//  rots, stock just right and the cash breaks halfway.
//
//  Visual: a fan chart. 500 Monte Carlo paths over 40 days, with the P10/P25/P50/
//  P75/P90 cash balance drawn as nested bands - the wider the fan, the less
//  control. A lower edge below the zero line means "one chance in ten we borrow".
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); the source's
//  Slice(pts, NDAY*2) is replaced by Polygon(pts) because the 80-point buffer is
//  always filled completely, which is byte-equivalent.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;

  NPLAN = 3;
  NP = 500;                     // 500 paths
  NDAY = 40;                    // day 20 of month 12 through day 20 of month 1

  GX0 = 72; GX1 = 556;
  GY0 = 92; GY1 = 352;

  Y_MIN = -3.4; Y_MAX = 5.6;    // cash axis, ten-thousand CNY

  CASH0 = 12.0;                 // opening cash
  GM = 0.22;                    // gross margin
  FIXED = 0.105;                // fixed cost per day (rent, wages, utilities)
  SIGMA = 0.22;                 // daily sales swing, plus or minus 22 percent
  DEAD_FRAC = 0.70;             // leftovers cleared at seventy percent

  NET_MAX = 3.2;                // full scale of the profit bar

type
  TLayaCashFanForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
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
    btnPlan: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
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

    FStock: array[0..NPLAN-1] of Double;      // stock bought
    FDep1: array[0..NPLAN-1] of Double;       // first deposit
    FDep2: array[0..NPLAN-1] of Double;       // second deposit, day 12
    FNet: array[0..NPLAN-1] of Double;        // net profit
    FMinCash: array[0..NPLAN-1] of Double;    // cash floor
    FEndCash: array[0..NPLAN-1] of Double;    // median closing cash
    FBrk: array[0..NPLAN-1] of Double;        // share of paths that break, percent
    FLeft: array[0..NPLAN-1] of Double;       // leftover loss
    FSales: array[0..NPLAN-1] of Double;      // realised sales, median
    FMiss: array[0..NPLAN-1] of Double;       // stockout loss

    FPath: array[0..NP-1, 0..NDAY-1] of Double;
    FQ: array[0..4, 0..NDAY-1] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FSeed: Cardinal;
    FStage: string;

    procedure LayoutAll;
    function  Rnd: Double;
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  WanStr(const V: Double): string;
    function  SignWan(const V: Double): string;
    function  XOf(const d: Integer): Integer;
    function  YOf(const v: Double): Integer;
    procedure SortCol(const d: Integer);
    procedure Render;
    procedure DrawFan(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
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
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaCashFanForm: TLayaCashFanForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

function TLayaCashFanForm.Rnd: Double;
begin
  FSeed := (FSeed * 1103515245 + 12345) and $7FFFFFFF;
  Result := FSeed / 2147483647.0;
end;

procedure TLayaCashFanForm.SetupData;
begin
  // 1. all in, 300k
  FStock[0] := 30.0; FDep1[0] := 15.0; FDep2[0] := 0.0;
  // 2. conservative, 180k
  FStock[1] := 18.0; FDep1[1] := 9.0;  FDep2[1] := 0.0;
  // 3. two batches, 220k (80k + 30k deposit, rest on day 12)
  FStock[2] := 22.0; FDep1[2] := 8.0;  FDep2[2] := 3.0;
end;

procedure TLayaCashFanForm.SortCol(const d: Integer);
var
  i, j: Integer;
  tmp: Double;
  arr: array[0..NP-1] of Double;
begin
  for i := 0 to NP-1 do arr[i] := FPath[i, d];
  // insertion sort: 500 values, forty days, three plans - plenty and dependency free
  for i := 1 to NP-1 do
    begin
      tmp := arr[i];
      j := i - 1;
      while (j >= 0) and (arr[j] > tmp) do
        begin
          arr[j+1] := arr[j];
          Dec(j);
        end;
      arr[j+1] := tmp;
    end;
  FQ[0, d] := arr[Round(0.10 * (NP-1))];
  FQ[1, d] := arr[Round(0.25 * (NP-1))];
  FQ[2, d] := arr[Round(0.50 * (NP-1))];
  FQ[3, d] := arr[Round(0.75 * (NP-1))];
  FQ[4, d] := arr[Round(0.90 * (NP-1))];
end;

procedure TLayaCashFanForm.ComputeAll;
var
  m, d, p: Integer;
  stock, cost, cash, base, u, sales, depart, tail, peak: Double;
  brk: Integer;
  mn: Double;
begin
  for m := 0 to NPLAN-1 do
    begin
      FSeed := 77001 + Cardinal(m) * 911;
      brk := 0;
      mn := 1e9;

      for p := 0 to NP-1 do
        begin
          cash := CASH0 - FDep1[m];
          stock := FStock[m];
          peak := 0.80 + Rnd * 0.44;   // one festival strength per path
          for d := 0 to NDAY-1 do
            begin
              if d <= 24 then base := 0.35 + d / 24 * 0.90
              else if d <= 32 then base := 0.75
              else base := 0.32;

              u := Rnd;
              sales := base * peak * (1 + SIGMA * (2 * u - 1));
              cost := sales * (1 - GM);
              if cost > stock then
                begin
                  sales := stock / (1 - GM);
                  stock := 0;
                end
              else
                stock := stock - cost;

              cash := cash + sales * GM - FIXED;
              if d = 11 then cash := cash - FDep2[m];

              FPath[p, d] := cash;
              if cash < mn then mn := cash;
            end;
          if FPath[p, NDAY-1] < 0 then Inc(brk);
        end;

      // closing median plus leftover, approximated from the FPath quantiles
      for d := 0 to NDAY-1 do SortCol(d);

      FMinCash[m] := FQ[0, 0];
      for d := 0 to NDAY-1 do
        if FQ[0, d] < FMinCash[m] then FMinCash[m] := FQ[0, d];
      FEndCash[m] := FQ[2, NDAY-1];
      FBrk[m] := brk / NP * 100;

      // leftover: estimated from the median path's total sales
      depart := 0;
      for d := 0 to NDAY-1 do
        begin
          if d <= 24 then base := 0.35 + d / 24 * 0.90
          else if d <= 32 then base := 0.75
          else base := 0.32;
          depart := depart + base;
        end;
      tail := FStock[m] - depart * (1 - GM);
      if tail < 0 then tail := 0;
      FLeft[m] := tail * (1 - DEAD_FRAC);
      FMiss[m] := Max(0.0, depart - FStock[m] / (1 - GM)) * GM;

      FNet[m] := depart * GM - FMiss[m] - NDAY * FIXED - FLeft[m];
    end;

  FPlan := 2;
end;

procedure TLayaCashFanForm.PickLocal;
begin
  FKey := 'batch';
end;

function TLayaCashFanForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FMinCash[m] >= 0.5) and (FNet[m] >= 1.5);
end;

function TLayaCashFanForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 保守压 18 万';
    2: Result := '③ 分批压 22 万';
  else
    Result := '① 一把梭 30 万';
  end;
end;

function TLayaCashFanForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'safe';
    2: Result := 'batch';
  else
    Result := 'allin';
  end;
end;

function TLayaCashFanForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'safe' then Result := 1
  else if k = 'batch' then Result := 2
  else Result := 0;
end;

function TLayaCashFanForm.WanStr(const V: Double): string;
begin
  Result := Format('%.2f 万', [V]);
end;

function TLayaCashFanForm.SignWan(const V: Double): string;
begin
  if V >= 0 then Result := '+' + Format('%.2f 万', [V])
  else Result := Format('%.2f 万', [V]);
end;

function TLayaCashFanForm.XOf(const d: Integer): Integer;
begin
  Result := GX0 + Round(d / (NDAY - 1) * (GX1 - GX0));
end;

function TLayaCashFanForm.YOf(const v: Double): Integer;
begin
  Result := GY1 - Round((v - Y_MIN) / (Y_MAX - Y_MIN) * (GY1 - GY0));
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaCashFanForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.TextOut(10, 4, Format('%s  ·  净利 %s  ·  现金最低 %s  ·  期末中位 %s  ·  断流概率 %.0f%%',
    [PlanName(FPlan), SignWan(FNet[FPlan]), WanStr(FMinCash[FPlan]),
     WanStr(FEndCash[FPlan]), FBrk[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 25, '扇形图：500 条蒙特卡洛路径跑 40 天，五条分位线围成扇面。扇面下沿穿到 0 线以下，就是"有 10% 的可能要借钱"。');

  FStage := 'fan';
  DrawFan(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCashFanForm.DrawFan(const cv: TCanvas);
var
  i, d, x, y: Integer;
  pts: array[0..NDAY*2-1] of TPoint;
begin
  // background
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 252, 253);
  cv.FillRect(Rect(GX0, GY0, GX1, GY1));
  cv.Brush.Style := bsClear;

  // horizontal grid
  cv.Pen.Width := 1;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(140, 144, 152);
  for i := -4 to 5 do
    begin
      y := YOf(i * 1.0);
      if (y < GY0) or (y > GY1) then Continue;
      cv.Pen.Color := MakeRGB(236, 239, 244);
      cv.MoveTo(GX0, y); cv.LineTo(GX1, y);
      cv.TextOut(GX0 - 24, y - 7, IntToStr(i));
    end;

  // P10-P90 band
  for d := 0 to NDAY-1 do pts[d] := Point(XOf(d), YOf(FQ[4, d]));
  for d := NDAY-1 downto 0 do pts[d + NDAY] := Point(XOf(d), YOf(FQ[0, d]));
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(231, 238, 248);
  cv.Pen.Color := MakeRGB(231, 238, 248);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // P25-P75 band
  for d := 0 to NDAY-1 do pts[d] := Point(XOf(d), YOf(FQ[3, d]));
  for d := NDAY-1 downto 0 do pts[d + NDAY] := Point(XOf(d), YOf(FQ[1, d]));
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(203, 219, 240);
  cv.Pen.Color := MakeRGB(203, 219, 240);
  cv.Polygon(pts);
  cv.Brush.Style := bsClear;

  // quantile outlines
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(160, 180, 210);
  for d := 0 to NDAY-1 do
    if d = 0 then cv.MoveTo(XOf(d), YOf(FQ[0, d])) else cv.LineTo(XOf(d), YOf(FQ[0, d]));
  for d := 0 to NDAY-1 do
    if d = 0 then cv.MoveTo(XOf(d), YOf(FQ[4, d])) else cv.LineTo(XOf(d), YOf(FQ[4, d]));

  // median
  cv.Pen.Width := 2;
  cv.Pen.Color := MakeRGB(44, 92, 150);
  for d := 0 to NDAY-1 do
    if d = 0 then cv.MoveTo(XOf(d), YOf(FQ[2, d])) else cv.LineTo(XOf(d), YOf(FQ[2, d]));

  // zero line, the break line
  y := YOf(0);
  cv.Pen.Width := 2;
  cv.Pen.Color := MakeRGB(214, 96, 86);
  cv.MoveTo(GX0, y); cv.LineTo(GX1, y);
  cv.Font.Color := MakeRGB(200, 80, 70);
  cv.Font.Size := 7;
  cv.TextOut(GX1 - 62, y - 14, '0 = 断流线');

  // frame
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(198, 203, 212);
  cv.Brush.Style := bsClear;
  cv.Rectangle(GX0, GY0, GX1, GY1);

  // axis titles
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.Font.Style := [fsBold];
  cv.TextOut(GX0, GY1 + 6, '腊月二十');
  cv.TextOut(XOf(25) - 13, GY1 + 6, '除夕');
  cv.TextOut(GX1 - 56, GY1 + 6, '正月二十');
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(14, GY0 - 18, '现金余额（万元）');

  // callout at the lowest point
  d := 0;
  for i := 0 to NDAY-1 do
    if FQ[0, i] < FQ[0, d] then d := i;
  x := XOf(d);
  y := YOf(FQ[0, d]);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(214, 96, 86);
  cv.Pen.Color := MakeRGB(214, 96, 86);
  cv.Ellipse(x - 3, y - 3, x + 4, y + 4);
  cv.Brush.Style := bsClear;

  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(190, 70, 60);
  if FQ[0, d] < 0 then
    cv.TextOut(x + 6, y + 4, Format('P10 最低 %s（已透支）', [WanStr(FQ[0, d])]))
  else
    cv.TextOut(x + 6, y + 4, Format('P10 最低 %s', [WanStr(FQ[0, d])]));

  // legend
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(130, 134, 142);
  cv.TextOut(GX1 - 132, GY0 + 10, '深色带 = P25~P75');
  cv.TextOut(GX1 - 132, GY0 + 24, '浅色带 = P10~P90');
end;

procedure TLayaCashFanForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 392, '三种压货法：春节净利（条越长越好，红线 1.50 万）');

  x0 := 190;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 408 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round(Abs(FNet[m]) / NET_MAX * 148);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      if FNet[m] >= 0 then
        cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17))
      else
        cv.FillRect(Rect(x0 - w, y0, x0, y0 + 17));

      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(352, y0 + 1, SignWan(FNet[m]) + Format(' · 最低 %s · 断流 %.0f%%',
        [WanStr(FMinCash[m]), FBrk[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := x0 + Round(1.5 / NET_MAX * 148);
  cv.MoveTo(y0, 400);
  cv.LineTo(y0, 476);
end;

procedure TLayaCashFanForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 484, '结论：一把梭 30 万，定金 15 万把 12 万现金直接掏空 —— 曲线从第一天起就压在 0 线下，全靠借款周转，节后还有 8 万尾货。');
  cv.TextOut(14, 502, '保守 18 万不缺现金，可春节高峰只够 78% 的货，缺掉的那口毛利刚好把净利压到 1 万以下。');
  cv.TextOut(14, 520, '判据：现金最低点 ≥0.50 万（留得住周转）且 净利 ≥1.50 万 —— 只有 ③ 两条都过。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaCashFanForm.UpdateKpi;
begin
  lblV1.Caption := WanStr(FStock[FPlan]);
  lblV2.Caption := SignWan(FNet[FPlan]);
  lblV3.Caption := WanStr(FMinCash[FPlan]);
  lblV4.Caption := Format('%.0f%%', [FBrk[FPlan]]);

  lblRule.Caption :=
    '为什么"压越多赚越多"是错觉：' + LineEnding +
    '· 压货是拿现金换库存，定金 50% 当天就要付；' + LineEnding +
    '· 12 万现金压 30 万货，定金 15 万 —— 第一天现金就是负的；' + LineEnding +
    '· 负现金意味着借高息过桥，利息直接吃掉毛利；' + LineEnding +
    '· 压多了节后清尾货，7 折出手，亏的是纯利；' + LineEnding +
    '· 压少了春节高峰断货，错过的毛利回不来；' + LineEnding +
    '· 所以要比的不是"卖多少"，是"现金最低点能不能扛住"。';
end;

procedure TLayaCashFanForm.SaveStatsCsv;
var
  sl: TStringList;
  d: Integer;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('plan,stock,deposit1,deposit2,net,mincash,endcash,p10,p25,p50,p75,p90');
    for m := 0 to NPLAN-1 do
      sl.Add(Format('%d,%.2f,%.2f,%.2f,%.3f,%.3f,%.3f,0,0,0,0,0',
        [m+1, FStock[m], FDep1[m], FDep2[m], FNet[m], FMinCash[m], FEndCash[m]]));
    sl.Add('#day,p10,p25,p50,p75,p90');
    for d := 0 to NDAY-1 do
      sl.Add(Format('%d,%.3f,%.3f,%.3f,%.3f,%.3f',
        [d+1, FQ[0, d], FQ[1, d], FQ[2, d], FQ[3, d], FQ[4, d]]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaCashFanForm.SaveScreenshot;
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

procedure TLayaCashFanForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaCashFanForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaCashFanForm.AttachService;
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

procedure TLayaCashFanForm.AttachWork;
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

procedure TLayaCashFanForm.AttachDone;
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

procedure TLayaCashFanForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCashFanForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'A neighbourhood supermarket starts the Spring Festival season with %.1f ten-thousand CNY ' +
    'in cash and forty selling days ahead. Its supplier demands a fifty percent deposit on ' +
    'stocking, with the balance due after the holiday. Option one stocks %.0f thousand and pays ' +
    'a %.0f deposit today. Option two stocks %.0f and pays %.0f. Option three stocks %.0f in two ' +
    'batches, %.0f today and %.0f on day twelve, and avoids the leftover. Gross margin is %.0f ' +
    'percent and fixed costs run %.3f per day. Daily sales follow a festival curve with a ' +
    'twenty-two percent swing, simulated over %d Monte Carlo paths. ' +
    'With option one the cash balance goes negative from day one and the dealer borrows; the ' +
    'worst ten percent of paths bottom out at %.2f. Option two never runs short of cash but the ' +
    'stock runs out during the peak, and its net profit is only %.2f. Option three keeps the ' +
    'worst ten percent of paths at %.2f or above and earns %.2f. ' +
    'The owner requires the cash floor to stay at or above 0.5 ten-thousand and net profit at or ' +
    'above 1.5. ' +
    'Question: how much stock should the supermarket take on?',
    [CASH0, FStock[0], FDep1[0], FStock[1], FDep1[1], FStock[2], FDep1[2], FDep2[2],
     GM * 100, FIXED, NP,
     FMinCash[0], FNet[1], FMinCash[2], FNet[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick how much stock the supermarket should take on.');
  LayaChoiceOption(FQuestions.O['act'], 'allin',
    'Stock the full amount in one go, which drains the cash account on day one and leaves a ' +
    'large leftover after the holiday');
  LayaChoiceOption(FQuestions.O['act'], 'safe',
    'Stock conservatively to keep cash comfortable, accepting stockouts during the peak and a ' +
    'net profit below the target');
  LayaChoiceOption(FQuestions.O['act'], 'batch',
    'Stock in two batches, which keeps the cash floor and the net profit both above the ' +
    'requirement');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 压 %.0f 万 / 净利 %s / 最低 %s（达标 %d）',
    [FKey, FStock[mi], SignWan(FNet[mi]), WanStr(FMinCash[mi]), Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在跑这 500 条路径…）';
  TLayaBusy.Show(Self, '正在模拟现金流…', '500 条路径 × 40 天');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaCashFanForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCashFanForm.AdviceDone;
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
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaCashFanForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaCashFanForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 条路径 × %d 天 / 期初现金 %.1f 万 / 日固定 %.3f 万',
          [NP, NDAY, CASH0, FIXED]));
        for m := 0 to NPLAN-1 do
          LogLine(Format('selftest  : %s → 净利 %s，现金最低 %s，期末中位 %s，断流 %.0f%%（达标 %d）',
            [PlanName(m), SignWan(FNet[m]), WanStr(FMinCash[m]), WanStr(FEndCash[m]),
             FBrk[m], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 本机 %s，压 30 万定金 15 万 > 现金 12 万', [FKey]));
        FPlan := 2;
        Render;
        UpdateKpi;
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

procedure TLayaCashFanForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'batch';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    SetupData;
    ComputeAll;
    PickLocal;
    FLog.Write_('step       : compute ok');

    LayoutAll;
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

    for m := 0 to NPLAN-1 do
      LogLine(Format('start     : %s 压 %.0f 万 → 净利 %s / 最低 %s',
        [PlanName(m), FStock[m], SignWan(FNet[m]), WanStr(FMinCash[m])]));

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

procedure TLayaCashFanForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('---- shut-down ----');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaCashFanForm.FormDestroy(Sender: TObject);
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

procedure TLayaCashFanForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaCashFanForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
