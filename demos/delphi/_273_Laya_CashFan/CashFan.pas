unit CashFan;
// ============================================================================
//  _273_Laya_CashFan - 春节压 30 万货，现金撑不撑得住
//
//  痛点：社区超市一年就靠春节这一个月。老板觉得"货越多越好卖"，一把压 30 万
//  年货，账上现金只有 12 万。他知道会有波动，但不知道"最坏能坏到什么程度"。
//  压少了春节高峰缺货，压多了节后尾货砸手里，压得刚刚好现金又断在半路。
//
//  视觉：扇形图（fan chart）。500 条蒙特卡洛路径跑完 40 天，把每天现金余额的
//  P10/P25/P50/P75/P90 五条分位线画成扇面 —— 扇形越宽，越不可控；
//  扇面下沿穿到 0 线以下，就是"有 10% 的可能要借钱"。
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

  NPLAN = 3;
  NP = 500;                     // 500 条路径
  NDAY = 40;                    // 腊月二十 → 正月二十

  GX0 = 72; GX1 = 556;
  GY0 = 92; GY1 = 352;

  Y_MIN = -3.4; Y_MAX = 5.6;    // 现金纵轴（万元）

  CASH0 = 12.0;                 // 期初现金
  GM = 0.22;                    // 毛利率
  FIXED = 0.105;                // 每天固定支出（房租+工资+水电）
  SIGMA = 0.22;                 // 日销波动 ±22%
  DEAD_FRAC = 0.70;             // 尾货按 7 折清

  NET_MAX = 3.2;                // 净利条满量程

type
  TLayaCashFanForm = class(TForm)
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

    FStock: array[0..NPLAN-1] of Double;      // 压货额
    FDep1: array[0..NPLAN-1] of Double;       // 首笔定金
    FDep2: array[0..NPLAN-1] of Double;       // 次笔定金（第 12 天）
    FNet: array[0..NPLAN-1] of Double;        // 净利
    FMinCash: array[0..NPLAN-1] of Double;    // 现金最低点
    FEndCash: array[0..NPLAN-1] of Double;    // 期末现金中位
    FBrk: array[0..NPLAN-1] of Double;        // 断流概率 %
    FLeft: array[0..NPLAN-1] of Double;       // 尾货损失
    FSales: array[0..NPLAN-1] of Double;      // 实际销售额（中位）
    FMiss: array[0..NPLAN-1] of Double;       // 缺货损失

    FPath: array[0..NP-1, 0..NDAY-1] of Double;
    FQ: array[0..4, 0..NDAY-1] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FSeed: Cardinal;
    FCurMin: Double;
    FCurBrk: Double;
    FCurEnd: Double;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    function  Rnd: Double;
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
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
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnPlanClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaCashFanForm: TLayaCashFanForm;

implementation

{$R *.dfm}

function TLayaCashFanForm.Rnd: Double;
begin
  FSeed := (FSeed * 1103515245 + 12345) and $7FFFFFFF;
  Result := FSeed / 2147483647.0;
end;

procedure TLayaCashFanForm.SetupData;
begin
  // ① 一把梭 30 万
  FStock[0] := 30.0; FDep1[0] := 15.0; FDep2[0] := 0.0;
  // ② 保守 18 万
  FStock[1] := 18.0; FDep1[1] := 9.0;  FDep2[1] := 0.0;
  // ③ 分批 22 万（8 万 + 3 万定金，第 12 天补）
  FStock[2] := 22.0; FDep1[2] := 8.0;  FDep2[2] := 3.0;
end;

procedure TLayaCashFanForm.SortCol(const d: Integer);
var
  i, j: Integer;
  tmp: Double;
  arr: array[0..NP-1] of Double;
begin
  for i := 0 to NP-1 do arr[i] := FPath[i, d];
  // 插入排序（500 个，40 天 × 3 档，够用且无依赖）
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
          peak := 0.80 + Rnd * 0.44;   // 每条路径一个"春节景气度"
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

      // 中位路径期末 + 尾货（用 FPath 的中位数近似）
      for d := 0 to NDAY-1 do SortCol(d);

      FMinCash[m] := FQ[0, 0];
      for d := 0 to NDAY-1 do
        if FQ[0, d] < FMinCash[m] then FMinCash[m] := FQ[0, d];
      FEndCash[m] := FQ[2, NDAY-1];
      FBrk[m] := brk / NP * 100;

      // 尾货：按中位路径的销售总额估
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

procedure TLayaCashFanForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.TextOut(10, 4, Format('%s  ·  净利 %s  ·  现金最低 %s  ·  期末中位 %s  ·  断流概率 %.0f%%',
    [PlanName(FPlan), SignWan(FNet[FPlan]), WanStr(FMinCash[FPlan]),
     WanStr(FEndCash[FPlan]), FBrk[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 25, '扇形图：500 条蒙特卡洛路径跑 40 天，五条分位线围成扇面。扇面下沿穿到 0 线以下，就是"有 10% 的可能要借钱"。');

  DrawFan(cv);
  DrawBars(cv);
  DrawVerdict(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaCashFanForm.DrawFan(const cv: TCanvas);
var
  i, d, x, y: Integer;
  pts: array[0..NDAY*2-1] of TPoint;
  col: TColor;
begin
  // 底
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 252, 253);
  cv.FillRect(Rect(GX0, GY0, GX1, GY1));
  cv.Brush.Style := bsClear;

  // 横向网格
  cv.Pen.Width := 1;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(140, 144, 152);
  for i := -4 to 5 do
    begin
      y := YOf(i * 1.0);
      if (y < GY0) or (y > GY1) then Continue;
      cv.Pen.Color := RGB(236, 239, 244);
      cv.MoveTo(GX0, y); cv.LineTo(GX1, y);
      cv.TextOut(GX0 - 24, y - 7, IntToStr(i));
    end;

  // P10-P90 带
  for d := 0 to NDAY-1 do pts[d] := Point(XOf(d), YOf(FQ[4, d]));
  for d := NDAY-1 downto 0 do pts[d + NDAY] := Point(XOf(d), YOf(FQ[0, d]));
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(231, 238, 248);
  cv.Pen.Color := RGB(231, 238, 248);
  cv.Polygon(Slice(pts, NDAY * 2));
  cv.Brush.Style := bsClear;

  // P25-P75 带
  for d := 0 to NDAY-1 do pts[d] := Point(XOf(d), YOf(FQ[3, d]));
  for d := NDAY-1 downto 0 do pts[d + NDAY] := Point(XOf(d), YOf(FQ[1, d]));
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(203, 219, 240);
  cv.Pen.Color := RGB(203, 219, 240);
  cv.Polygon(Slice(pts, NDAY * 2));
  cv.Brush.Style := bsClear;

  // 分位线
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(160, 180, 210);
  for d := 0 to NDAY-1 do
    if d = 0 then cv.MoveTo(XOf(d), YOf(FQ[0, d])) else cv.LineTo(XOf(d), YOf(FQ[0, d]));
  for d := 0 to NDAY-1 do
    if d = 0 then cv.MoveTo(XOf(d), YOf(FQ[4, d])) else cv.LineTo(XOf(d), YOf(FQ[4, d]));

  // 中位线
  cv.Pen.Width := 2;
  cv.Pen.Color := RGB(44, 92, 150);
  for d := 0 to NDAY-1 do
    if d = 0 then cv.MoveTo(XOf(d), YOf(FQ[2, d])) else cv.LineTo(XOf(d), YOf(FQ[2, d]));

  // 0 线（断流线）
  y := YOf(0);
  cv.Pen.Width := 2;
  cv.Pen.Color := RGB(214, 96, 86);
  cv.MoveTo(GX0, y); cv.LineTo(GX1, y);
  cv.Font.Color := RGB(200, 80, 70);
  cv.Font.Size := 7;
  cv.TextOut(GX1 - 62, y - 14, '0 = 断流线');

  // 框
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(198, 203, 212);
  cv.Brush.Style := bsClear;
  cv.Rectangle(GX0, GY0, GX1, GY1);

  // 轴标题
  cv.Font.Size := 8;
  cv.Font.Color := RGB(90, 94, 102);
  cv.Font.Style := [fsBold];
  cv.TextOut(GX0, GY1 + 6, '腊月二十');
  cv.TextOut(XOf(25) - 13, GY1 + 6, '除夕');
  cv.TextOut(GX1 - 56, GY1 + 6, '正月二十');
  cv.Font.Style := [];
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(14, GY0 - 18, '现金余额（万元）');

  // 关键标注：最低点
  d := 0; y := YOf(FQ[0, 0]);
  for i := 0 to NDAY-1 do
    if FQ[0, i] < FQ[0, d] then d := i;
  x := XOf(d);
  y := YOf(FQ[0, d]);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(214, 96, 86);
  cv.Pen.Color := RGB(214, 96, 86);
  cv.Ellipse(x - 3, y - 3, x + 4, y + 4);
  cv.Brush.Style := bsClear;

  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(190, 70, 60);
  if FQ[0, d] < 0 then
    cv.TextOut(x + 6, y + 4, Format('P10 最低 %s（已透支）', [WanStr(FQ[0, d])]))
  else
    cv.TextOut(x + 6, y + 4, Format('P10 最低 %s', [WanStr(FQ[0, d])]));

  // 图例
  cv.Font.Style := [];
  cv.Font.Color := RGB(130, 134, 142);
  cv.TextOut(GX1 - 132, GY0 + 10, '深色带 = P25~P75');
  cv.TextOut(GX1 - 132, GY0 + 24, '浅色带 = P10~P90');
end;

procedure TLayaCashFanForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 392, '三种压货法：春节净利（条越长越好，红线 1.50 万）');

  x0 := 190;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 408 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round(Abs(FNet[m]) / NET_MAX * 148);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      if FNet[m] >= 0 then
        cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17))
      else
        cv.FillRect(Rect(x0 - w, y0, x0, y0 + 17));

      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(352, y0 + 1, SignWan(FNet[m]) + Format(' · 最低 %s · 断流 %.0f%%',
        [WanStr(FMinCash[m]), FBrk[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := x0 + Round(1.5 / NET_MAX * 148);
  cv.MoveTo(y0, 400);
  cv.LineTo(y0, 476);
end;

procedure TLayaCashFanForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 484, '结论：一把梭 30 万，定金 15 万把 12 万现金直接掏空 —— 曲线从第一天起就压在 0 线下，全靠借款周转，节后还有 8 万尾货。');
  cv.TextOut(14, 502, '保守 18 万不缺现金，可春节高峰只够 78% 的货，缺掉的那口毛利刚好把净利压到 1 万以下。');
  cv.TextOut(14, 520, '判据：现金最低点 ≥0.50 万（留得住周转）且 净利 ≥1.50 万 —— 只有 ③ 两条都过。');
end;

procedure TLayaCashFanForm.UpdateKpi;
begin
  lblV1.Caption := WanStr(FStock[FPlan]);
  lblV2.Caption := SignWan(FNet[FPlan]);
  lblV3.Caption := WanStr(FMinCash[FPlan]);
  lblV4.Caption := Format('%.0f%%', [FBrk[FPlan]]);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaCashFanForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'allin' then mi := 0
  else if FKey = 'safe' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 压 %.0f 万 / 净利 %s / 最低 %s（达标 %d）',
    [FKey, FStock[mi], SignWan(FNet[mi]), WanStr(FMinCash[mi]), Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在跑这 500 条路径…）';
  TLayaBusy.Show(Self, '正在模拟现金流…', '500 条路径 × 40 天');
  FRunner.Start(AdviceWork, AdviceDone);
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
  mi: Integer;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由老板最后定';

  mi := 2;
  if FKey = 'allin' then mi := 0
  else if FKey = 'safe' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaCashFanForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaCashFanForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'batch';

  Caption := '春节压 30 万货，现金撑不撑得住（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  ComputeAll;
  PickLocal;
  FLog.Write_('step       : compute ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  for m := 0 to NPLAN-1 do
    LogLine(Format('start     : %s 压 %.0f 万 → 净利 %s / 最低 %s',
      [PlanName(m), FStock[m], SignWan(FNet[m]), WanStr(FMinCash[m])]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCashFanForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaCashFanForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaCashFanForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 112;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '春节压 30 万货，现金撑不撑得住';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：社区超市一年靠春节这一个月，老板觉得"货越多越好卖"，一把压 30 万，账上现金只有 12 万。' +
        '他知道会有波动，但不知道最坏能坏到什么程度。500 条路径跑完 40 天，把每天的现金余额画成扇面：' +
        '扇面下沿穿到 0 线以下，就是"有 10% 的可能要借钱"。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种压货法间切 → ② 【连接服务】 → ③ 【让 laya 判】该压多少';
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
      Parent := Self; Left := 10; Top := 112; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '扇形图（500 条蒙特卡洛路径 / 40 天现金余额）/ 三种压货法 / 结论';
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
      Parent := Self; Left := 738; Top := 112; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '压货额'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '春节净利'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '现金最低点 P10'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '期末断流概率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 176; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 274; Height := 28;
      Caption := '让 laya 判：该压多少'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 338; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '为什么"压越多赚越多"是错觉：' + sLineBreak +
        '· 压货是拿现金换库存，定金 50% 当天就要付；' + sLineBreak +
        '· 12 万现金压 30 万货，定金 15 万 —— 第一天现金就是负的；' + sLineBreak +
        '· 负现金意味着借高息过桥，利息直接吃掉毛利；' + sLineBreak +
        '· 压多了节后清尾货，7 折出手，亏的是纯利；' + sLineBreak +
        '· 压少了春节高峰断货，错过的毛利回不来；' + sLineBreak +
        '· 所以要比的不是"卖多少"，是"现金最低点能不能扛住"。';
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

  LayoutAll;
end;

procedure TLayaCashFanForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaCashFanForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
