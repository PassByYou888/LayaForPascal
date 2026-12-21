unit Laya_RiceBowl_Frm;
// ============================================================================
//  _256_Laya_RiceBowl - 一份 28 元的盖饭，老板到底到手几块
//
//  痛点：成都一家 40 平的小馆子，一天卖 180 份盖饭，卖 28 元。
//  老板算账：食材 9.8、房租 4.8、两个师傅 7.5、水电燃气 1.9，
//  再加外卖平台抽 20%、一个餐盒 4 毛 —— 一份到手 1.6 元。
//  "我卖 28 挣 1 块 6？" 这不是段子，是小馆子的真实账本。
//  更狠的是：外卖占比每涨 10 个点，这份饭就少赚 6 毛。
//  外卖占到 17%，这碗饭就白做了。
//
//  视觉：瀑布图 —— 从 28 元一级一级往下掉，掉到 1.6 元。
//  下方一条直线：横轴外卖占比，纵轴净利，红线 3 元是活命线。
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

  BASE     = 28.0;    // 堂食价
  C_MAT    = 9.8;     // 食材
  C_RENT   = 4.8;     // 房租（40 平 × 3600/月 ÷ 5400 份）
  C_LABOR  = 7.5;     // 两个师傅
  C_UTIL   = 1.9;     // 水电燃气
  R_PLAT   = 0.20;    // 平台抽成
  C_PACK   = 0.4;     // 一个餐盒
  PER_DAY  = 180;     // 一天卖几份

  ALIVE    = 3.0;     // 一份净利 3 元才活得下去

  WX0 = 24; WSTEP = 74; WBAR = 56;   // 瀑布 8 级
  WY0 = 310; WY1 = 66;               // 0 元 / 29 元

  CX0 = 44; CX1 = 620;               // 曲线：外卖占比 0..60%
  CY0 = 462; CY1 = 352;              // 0..4.5 元

type
  TLayaRiceBowlForm = class(TForm)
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

    FTake: array[0..2] of Double;    // 外卖占比
    FPrice: array[0..2] of Double;   // 外卖单价
    FRev: array[0..2] of Double;     // 一份实收
    FPlat: array[0..2] of Double;    // 平台抽成
    FPack: array[0..2] of Double;    // 包装
    FNet: array[0..2] of Double;     // 净利
    FMon: array[0..2] of Double;     // 月净利（元）

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  YOf(const v: Double): Integer;
    function  NetAt(const p, price: Double): Double;
    function  VerdictText: string;
    procedure Render;
    procedure DrawWaterfall(const cv: TCanvas);
    procedure DrawLine(const cv: TCanvas);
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
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaRiceBowlForm: TLayaRiceBowlForm;

implementation

{$R *.dfm}

procedure TLayaRiceBowlForm.SetupData;
begin
  FTake[0] := 0.40; FPrice[0] := 28.0;
  FTake[1] := 0.40; FPrice[1] := 30.0;   // 外卖每单涨 2 元
  FTake[2] := 0.15; FPrice[2] := 28.0;   // 引导自提，外卖降到 15%
end;

function TLayaRiceBowlForm.NetAt(const p, price: Double): Double;
var
  rev: Double;
begin
  rev := (1 - p) * BASE + p * price;
  Result := rev - C_MAT - C_RENT - C_LABOR - C_UTIL - p * price * R_PLAT - p * C_PACK;
end;

procedure TLayaRiceBowlForm.Compute;
var
  m: Integer;
begin
  for m := 0 to 2 do
    begin
      FRev[m] := (1 - FTake[m]) * BASE + FTake[m] * FPrice[m];
      FPlat[m] := FTake[m] * FPrice[m] * R_PLAT;
      FPack[m] := FTake[m] * C_PACK;
      FNet[m] := FRev[m] - C_MAT - C_RENT - C_LABOR - C_UTIL - FPlat[m] - FPack[m];
      FMon[m] := FNet[m] * PER_DAY * 30;
    end;
  PickLocal;
end;

function TLayaRiceBowlForm.OkPlan(const m: Integer): Boolean;
begin
  Result := FNet[m] >= ALIVE - 0.001;
end;

procedure TLayaRiceBowlForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FNet[m] > FNet[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FNet[m] > FNet[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaRiceBowlForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 外卖每单涨 2 元';
    2: Result := '③ 引导自提';
  else
    Result := '① 照现在的卖法';
  end;
end;

function TLayaRiceBowlForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'price';
    2: Result := 'pickup';
  else
    Result := 'keep';
  end;
end;

function TLayaRiceBowlForm.YOf(const v: Double): Integer;
begin
  Result := Round(WY0 - v * (WY0 - WY1) / 29.0);
end;

function TLayaRiceBowlForm.VerdictText: string;
begin
  if OkPlan(FPlan) then
    Result := Format('一份净落 %.2f 元，一天 %d 份就是 %.0f 元 —— 这份饭是挣钱的', [FNet[FPlan], PER_DAY, FNet[FPlan] * PER_DAY])
  else if FNet[FPlan] < 1.0 then
    Result := Format('一份净落 %.2f 元 —— 卖 28 块挣 %.0f 毛，两个师傅的工资全靠量撑', [FNet[FPlan], FNet[FPlan] * 10])
  else
    Result := Format('一份净落 %.2f 元，离 3 元的活命线还差 %.2f 元', [FNet[FPlan], ALIVE - FNet[FPlan]]);
end;

procedure TLayaRiceBowlForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  卖 %.0f 元 / 一份净落 %.2f 元 / 一天 %d 份 = %.0f 元',
    [PlanName(FPlan), FRev[FPlan], FNet[FPlan], PER_DAY, FNet[FPlan] * PER_DAY]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '上面：这 28 块钱一路被扣成什么（每根柱子就是一级）；下面：外卖占比每涨一点，净利就往下斜。');

  DrawWaterfall(cv);
  DrawLine(cv);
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

procedure TLayaRiceBowlForm.DrawWaterfall(const cv: TCanvas);
const
  NAM: array[0..7] of string = ('售价', '食材', '房租', '人工', '水电燃气', '平台抽成', '餐盒', '净落');
var
  i, x, y1, y2: Integer;
  acc, val: Double;
  vals: array[0..7] of Double;
begin
  vals[0] := FRev[FPlan];
  vals[1] := C_MAT;
  vals[2] := C_RENT;
  vals[3] := C_LABOR;
  vals[4] := C_UTIL;
  vals[5] := FPlat[FPlan];
  vals[6] := FPack[FPlan];
  vals[7] := FNet[FPlan];

  // 0 元基线
  cv.Pen.Color := RGB(228, 231, 236);
  cv.MoveTo(WX0 - 6, WY0);
  cv.LineTo(WX0 + 8 * WSTEP - 10, WY0);

  acc := 0;
  for i := 0 to 7 do
    begin
      x := WX0 + i * WSTEP + 8;

      if i = 0 then
        begin
          y1 := YOf(0);
          y2 := YOf(vals[0]);
          cv.Brush.Color := RGB(96, 116, 146);
          acc := vals[0];
        end
      else if i = 7 then
        begin
          y1 := YOf(0);
          y2 := YOf(vals[7]);
          if OkPlan(FPlan) then cv.Brush.Color := RGB(74, 148, 110)
          else cv.Brush.Color := RGB(196, 96, 88);
          acc := vals[7];
        end
      else
        begin
          y1 := YOf(acc);
          y2 := YOf(acc - vals[i]);
          cv.Brush.Color := RGB(226, 152, 128);
          acc := acc - vals[i];
        end;

      cv.Brush.Style := bsSolid;
      cv.FillRect(Rect(x, Min(y1, y2), x + WBAR, Max(y1, y2)));

      // 数值
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      if i = 0 then
        cv.TextOut(x, y2 - 20, Format('%.1f', [vals[0]]))
      else if i = 7 then
        cv.TextOut(x, Min(y1, y2) - 20, Format('%.2f', [vals[7]]))
      else
        cv.TextOut(x + 4, Min(y1, y2) - 18, Format('-%.1f', [vals[i]]));

      // 名字
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(110, 114, 122);
      cv.TextOut(x - 2, WY0 + 8, NAM[i]);

      // 连接线
      if i < 7 then
        begin
          cv.Pen.Color := RGB(200, 204, 212);
          cv.MoveTo(x + WBAR, Min(y1, y2));
          cv.LineTo(x + WSTEP - WBAR + WBAR, Min(y1, y2));
        end;
    end;

  // 净利红线（3 元）
  cv.Pen.Color := RGB(214, 108, 96);
  cv.Pen.Width := 1;
  y1 := YOf(ALIVE);
  cv.MoveTo(WX0 - 4, y1);
  cv.LineTo(WX0 + 8 * WSTEP - 8, y1);
  cv.Font.Size := 8;
  cv.Font.Color := RGB(206, 96, 84);
  cv.Brush.Style := bsClear;
  cv.TextOut(2, y1 - 7, '3元');
end;

procedure TLayaRiceBowlForm.DrawLine(const cv: TCanvas);
var
  p, x, y, px, py: Integer;
  v: Double;
  pts: array[0..2] of TPoint;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 342, '外卖占比往上走，这碗饭还剩多少');

  // 轴
  cv.Pen.Color := RGB(228, 231, 236);
  cv.MoveTo(CX0, CY0);
  cv.LineTo(CX1, CY0);

  // 3 元线
  y := Round(CY0 - ALIVE / 4.5 * (CY0 - CY1));
  cv.Pen.Color := RGB(232, 168, 160);
  px := CX0;
  while px < CX1 do
    begin
      cv.MoveTo(px, y);
      cv.LineTo(Min(px + 4, CX1), y);
      Inc(px, 8);
    end;

  // 净利曲线（28 元外卖价）
  cv.Pen.Color := RGB(186, 96, 88);
  cv.Pen.Width := 2;
  px := CX0; py := CY0;
  for p := 0 to 60 do
    begin
      v := NetAt(p / 100.0, BASE);
      x := Round(CX0 + p / 60.0 * (CX1 - CX0));
      y := Round(CY0 - v / 4.5 * (CY0 - CY1));
      if p = 0 then cv.MoveTo(x, y) else cv.LineTo(x, y);
      px := x; py := y;
    end;
  cv.Pen.Width := 1;

  // 三个方案的点
  for p := 0 to 2 do
    begin
      x := Round(CX0 + FTake[p] / 0.6 * (CX1 - CX0));
      if p = 0 then Dec(x, 8) else if p = 1 then Inc(x, 8);
      y := Round(CY0 - FNet[p] / 4.5 * (CY0 - CY1));
      pts[p] := Point(x, y);
      cv.Brush.Style := bsSolid;
      if p = FPlan then cv.Brush.Color := RGB(70, 96, 130)
      else cv.Brush.Color := RGB(190, 194, 202);
      cv.Pen.Color := clWhite;
      cv.Ellipse(x - 5, y - 5, x + 6, y + 6);
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00404040;
      cv.Brush.Style := bsClear;
      cv.TextOut(x - 4, y - 22, Copy(PlanName(p), 1, 1));
    end;

  // 轴标
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 160);
  cv.TextOut(CX0 - 4, CY0 + 4, '0%');
  cv.TextOut(CX1 - 22, CY0 + 4, '60%');
  cv.TextOut(24, CY1 - 2, '4.5 元');

  // 分水岭
  x := Round(CX0 + ((4.0 - ALIVE) / 6.0) / 0.6 * (CX1 - CX0));
  cv.Pen.Color := RGB(214, 108, 96);
  cv.MoveTo(x, CY0);
  cv.LineTo(x, CY1);
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(198, 92, 80);
  cv.TextOut(x + 4, CY1 - 4, Format('外卖占 %.0f%% 是分水岭', [(4.0 - ALIVE) / 6.0 * 100]));
end;

procedure TLayaRiceBowlForm.DrawVerdict(const cv: TCanvas);
var
  best: Integer;
begin
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if OkPlan(FPlan) then cv.Font.Color := RGB(38, 108, 74)
  else cv.Font.Color := RGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 478, '结论：' + VerdictText);

  best := 0;
  if FKey = 'price' then best := 1
  else if FKey = 'pickup' then best := 2;

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00484848;
  cv.Brush.Style := bsClear;
  if best = 0 then
    cv.TextOut(10, 492, '本机建议 ①：维持现价 —— 一天 180 份、一份 1.6 元，一个月 8640 元，两个师傅的工资都发不出来。')
  else if best = 1 then
    cv.TextOut(10, 492, Format('本机建议 ②：外卖每单涨 2 元 —— 净利 %.2f 元，可平台跟着抽 20%% 走，涨的钱有四成进了平台口袋。', [FNet[1]]))
  else
    cv.TextOut(10, 492, Format('本机建议 ③：堂食客人来店里自提、外卖压到 15%% —— 净利 %.2f 元，一个月 %.0f 元，这才养得活两个人。', [FNet[2], FMon[2]]));

  cv.Font.Size := 8;
  cv.Font.Color := $00707070;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 506, Format('判据：一份净利 ≥%.0f 元。卖 %.0f 元、成本 %.1f 元，外卖每涨 1 个点净利少 %.3f 元。', [ALIVE, BASE, C_MAT + C_RENT + C_LABOR + C_UTIL, BASE * R_PLAT + C_PACK]));
  cv.TextOut(10, 520, '注意：平台抽成 20% 是按"标价"抽，不是按"到手"抽 —— 涨价的四分之一会直接被抽走，这是很多人算漏的一笔。');
  cv.TextOut(10, 534, '外卖不是不能做，是不能做到 17% 以上还指望它赚钱。');
end;

procedure TLayaRiceBowlForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.2f 元', [FNet[m]]);
  lblV2.Caption := Format('%.0f 元', [FMon[m]]);
  lblV3.Caption := Format('%.0f%%', [FTake[m] * 100]);
  lblV4.Caption := Format('%.1f 元', [FRev[m]]);

  if OkPlan(m) then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FMon[m] >= 10000 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这碗饭的钱（一份）' + sLineBreak +
    Format('卖出 %.1f → 食材 %.1f', [FRev[m], C_MAT]) + sLineBreak +
    Format('→ 房租 %.1f → 人工 %.1f', [C_RENT, C_LABOR]) + sLineBreak +
    Format('→ 水电 %.1f → 平台 %.2f', [C_UTIL, FPlat[m]]) + sLineBreak +
    Format('→ 餐盒 %.2f', [FPack[m]]) + sLineBreak +
    Format('剩 %.2f 元 —— 这才是老板的', [FNet[m]]) + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    Format('· 一份净利 ≥%.0f 元才活', [ALIVE]) + sLineBreak +
    Format('· 一天 %d 份 × 30 天 = 一个月', [PER_DAY]) + sLineBreak + sLineBreak +
    '图怎么看' + sLineBreak +
    '· 柱子高 = 这一级扣了多少' + sLineBreak +
    '· 红虚线 = 3 元活命线';
end;

procedure TLayaRiceBowlForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('base_price|%.2f', [BASE]));
    sl.Add(Format('mat|%.2f', [C_MAT]));
    sl.Add(Format('rent|%.2f', [C_RENT]));
    sl.Add(Format('labor|%.2f', [C_LABOR]));
    sl.Add(Format('util|%.2f', [C_UTIL]));
    sl.Add(Format('plat_rate|%.2f', [R_PLAT]));
    sl.Add(Format('pack|%.2f', [C_PACK]));
    sl.Add(Format('per_day|%d', [PER_DAY]));
    sl.Add(Format('alive|%.2f', [ALIVE]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('take_%s|%.2f', [KeyOf(m), FTake[m]]));
        sl.Add(Format('price_%s|%.2f', [KeyOf(m), FPrice[m]]));
        sl.Add(Format('rev_%s|%.2f', [KeyOf(m), FRev[m]]));
        sl.Add(Format('plat_%s|%.2f', [KeyOf(m), FPlat[m]]));
        sl.Add(Format('net_%s|%.3f', [KeyOf(m), FNet[m]]));
        sl.Add(Format('month_%s|%.0f', [KeyOf(m), FMon[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaRiceBowlForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaRiceBowlForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaRiceBowlForm.AttachService;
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

procedure TLayaRiceBowlForm.AttachWork;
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

procedure TLayaRiceBowlForm.AttachDone;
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

procedure TLayaRiceBowlForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaRiceBowlForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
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
    'A 40 square metre noodle shop in Chengdu sells %d rice bowls a day at %.0f CNY each. ' +
    'Ingredient costs %.1f, rent %.1f, two cooks %.1f, utilities %.1f per bowl. About %.0f ' +
    'percent of the orders come from a delivery platform which takes %.0f percent of the ' +
    'listed price, plus a %.1f CNY box. Net profit per bowl is %.2f CNY, monthly profit %.0f ' +
    'CNY, and two cooks cost 10000 CNY a month. ' +
    'Option keep: price 28, delivery share 40 percent, net %.2f per bowl. ' +
    'Option price: raise the delivery price to 30 CNY, delivery share stays 40 percent, net %.2f. ' +
    'Option pickup: keep 28 CNY but push self-pickup so delivery drops to 15 percent, net %.2f. ' +
    'The shop needs at least %.0f CNY per bowl to survive. Question: which option should the ' +
    'owner take? Pick the option that reaches %.0f CNY per bowl with the smallest change.',
    [PER_DAY, BASE, C_MAT, C_RENT, C_LABOR, C_UTIL, FTake[0] * 100, R_PLAT * 100, C_PACK,
     FNet[0], FMon[0], FNet[0], FNet[1], FNet[2], ALIVE, ALIVE]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the option the shop owner should take.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Keep everything as is - only workable if the current net profit already reaches the survival line');
  LayaChoiceOption(FQuestions.O['act'], 'price',
    'Raise the delivery price by 2 CNY - the platform also takes 20 percent of the increase');
  LayaChoiceOption(FQuestions.O['act'], 'pickup',
    'Keep the price, move most orders to self-pickup so the platform share drops to 15 percent');

  mi := 2;
  if FKey = 'keep' then mi := 0
  else if FKey = 'price' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 净落 %.2f 元/份、月 %.0f 元（达标 %d）',
    [FKey, FNet[mi], FMon[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算这碗饭的账…', '三档 × 七项成本');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaRiceBowlForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaRiceBowlForm.AdviceDone;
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
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := 0;
  if key = 'price' then mi := 1
  else if key = 'pickup' then mi := 2;

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致 —— 就按这条走'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '这票不到一半，按规则以本机为准'
  else
    begin
      lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
        '本机：' + FKey + sLineBreak + '不一致 —— 由老板最后定';
      if not OkPlan(mi) then
        lblAdvice.Caption := lblAdvice.Caption + sLineBreak +
          Format('（laya 选的这案一份只落 %.2f 元，过不了 3 元线。）', [FNet[mi]]);
    end;

  if FKey = 'price' then FPlan := 1
  else if FKey = 'pickup' then FPlan := 2
  else FPlan := 0;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaRiceBowlForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 净落 %.2f 元/份、月 %.0f 元',
    [PlanName(FPlan), FNet[FPlan], FMon[FPlan]]));
end;

procedure TLayaRiceBowlForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 卖 %.0f 元 / 食材 %.1f / 房租 %.1f / 人工 %.1f / 水电 %.1f / 一天 %d 份',
          [BASE, C_MAT, C_RENT, C_LABOR, C_UTIL, PER_DAY]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 实收 %.2f、平台 %.2f、餐盒 %.2f、净落 %.2f、月 %.0f（达标 %d）',
            [PlanName(m), FRev[m], FPlat[m], FPack[m], FNet[m], FMon[m], Ord(OkPlan(m))]));
        LogLine(Format('selftest  : 本机 %s；外卖 %.0f%% 是分水岭', [FKey, (4.0 - ALIVE) / 6.0 * 100]));
        FPlan := 0;
        Compute;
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

procedure TLayaRiceBowlForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 0;
  FKey := 'pickup';

  Caption := '一份 28 元的盖饭，老板到底到手几块（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  Compute;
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

  LogLine(Format('start     : ①%.2f / ②%.2f / ③%.2f 元一份（本机 %s）',
    [FNet[0], FNet[1], FNet[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRiceBowlForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaRiceBowlForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaRiceBowlForm.BuildUi;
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
      Caption := '一份 28 元的盖饭，老板到底到手几块';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：成都一家 40 平的小馆子，一天卖 180 份盖饭，卖 28 元。食材 9.8、房租 4.8、两个师傅 7.5、' +
        '水电 1.9，再加上外卖平台抽 20%、一个餐盒 4 毛 —— 一份到手 1.6 元。"我卖 28 挣 1 块 6？" ' +
        '这不是段子，是小馆子的真实账本。更狠的是：外卖占比每涨 10 个点，这份饭就少赚 6 毛。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三条路间切 → ② 【连接服务】 → ③ 【让 laya 判】该走哪条';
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
      Caption := '瀑布图（28 元怎么被扣成 1.6 元）/ 外卖占比-净利斜线 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '一份净落'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '一个月'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '外卖占比'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '一份实收'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 274; Height := 28;
      Caption := '让 laya 判：该走哪条'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 116;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 358; Width := 280; Height := 244;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070; Caption := '';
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

procedure TLayaRiceBowlForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 362;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaRiceBowlForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
