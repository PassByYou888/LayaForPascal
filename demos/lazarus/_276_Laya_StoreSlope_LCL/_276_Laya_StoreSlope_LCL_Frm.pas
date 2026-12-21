unit _276_Laya_StoreSlope_LCL_Frm;
// ============================================================================
//  _276_Laya_StoreSlope - twelve stores on delivery, busier and poorer
//
//  A twelve-store restaurant chain survived on dine-in through 2024. In 2025
//  head office demanded full delivery rollout; order volume rose by half and the
//  managers never stopped moving, yet month end showed gross profit down. The
//  platform takes 21 percent, packing costs 1.5 CNY an order and the delivery
//  ticket is only 72 percent of a dine-in one, so a delivery order earns about
//  six tenths of a dine-in order. Busier and poorer is not a feeling, it is the
//  channel mix arithmetic.
//
//  Visual: a slopegraph. Left column is 2024 net profit, right column 2025, one
//  line per store. A line going up earns more, going down earns less, and one
//  crossing below the zero line is a store to close. Twelve lines side by side
//  show at a glance who was dragged under by delivery.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding().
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
  NSHOP = 12;

  WXL = 176;                    // left column, 2024
  WXR = 432;                    // right column, 2025
  GY0 = 96;
  GY1 = 380;

  Y_MIN = -4.2;
  Y_MAX = 16.0;

  PRICE = 32.0;                 // average ticket, CNY

  // channel margin factors, ticket size already folded in: dine-in / delivery / pickup
  MA_INT  = 0.62;
  MA_DEL  = 0.72 * 0.375;       // delivery ticket is 72 percent, margin only 37.5 percent
  MA_PICK = 0.95 * 0.55;        // pickup ticket is 95 percent, no platform commission

  SHOP_NAME: array[0..NSHOP-1] of string = (
    '春熙店', '高新店', '天府店', '锦江店', '武侯店', '金牛店',
    '成华店', '双流店', '温江店', '郫都店', '新都店', '龙泉店');

type
  TLayaStoreSlopeForm = class(TForm)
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

    FQ0: array[0..NSHOP-1] of Integer;       // 2024 monthly orders
    FFix: array[0..NSHOP-1] of Double;       // fixed cost, ten-thousand CNY per month
    FNet24: array[0..NSHOP-1] of Double;     // 2024 net profit
    FNet: array[0..NPLAN-1, 0..NSHOP-1] of Double;
    FBreak: array[0..NPLAN-1] of Integer;    // stores below break-even
    FSum: array[0..NPLAN-1] of Double;       // total net profit across twelve stores
    FSum24: Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  Wan(const V: Double): string;
    function  YOf(const v: Double): Integer;
    procedure Render;
    procedure DrawSlope(const cv: TCanvas);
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
  LayaStoreSlopeForm: TLayaStoreSlopeForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaStoreSlopeForm.SetupData;
begin
  FQ0[0] := 15000;  FFix[0] := 16.0;
  FQ0[1] := 13500;  FFix[1] := 15.0;
  FQ0[2] := 12000;  FFix[2] := 14.5;
  FQ0[3] := 10500;  FFix[3] := 14.0;
  FQ0[4] := 9500;   FFix[4] := 13.5;
  FQ0[5] := 8500;   FFix[5] := 13.0;
  FQ0[6] := 7500;   FFix[6] := 12.0;
  FQ0[7] := 6800;   FFix[7] := 11.5;
  FQ0[8] := 6000;   FFix[8] := 11.0;
  FQ0[9] := 5400;   FFix[9] := 10.0;
  FQ0[10] := 4800;  FFix[10] := 9.5;
  FQ0[11] := 4500;  FFix[11] := 9.0;
end;

procedure TLayaStoreSlopeForm.ComputeAll;
const
  // channel shares (dine-in / delivery / pickup) and order volume multiplier per plan
  C_INT:  array[0..NPLAN-1] of Double = (0.45, 0.65, 0.45);
  C_DEL:  array[0..NPLAN-1] of Double = (0.45, 0.20, 0.25);
  C_PICK: array[0..NPLAN-1] of Double = (0.10, 0.15, 0.30);
  MULT:   array[0..NPLAN-1] of Double = (1.12, 1.10, 1.28);
var
  m, i: Integer;
  coef, ord24: Double;
begin
  ord24 := 0.75 * MA_INT + 0.20 * MA_DEL + 0.05 * MA_PICK;
  FSum24 := 0;
  for i := 0 to NSHOP-1 do
    begin
      FNet24[i] := FQ0[i] * PRICE * ord24 / 10000 - FFix[i];
      FSum24 := FSum24 + FNet24[i];
    end;

  for m := 0 to NPLAN-1 do
    begin
      coef := C_INT[m] * MA_INT + C_DEL[m] * MA_DEL + C_PICK[m] * MA_PICK;
      FSum[m] := 0;
      FBreak[m] := 0;
      for i := 0 to NSHOP-1 do
        begin
          FNet[m, i] := FQ0[i] * MULT[m] * PRICE * coef / 10000 - FFix[i];
          FSum[m] := FSum[m] + FNet[m, i];
          if FNet[m, i] < 0 then Inc(FBreak[m]);
        end;
    end;

  FPlan := 2;
end;

procedure TLayaStoreSlopeForm.PickLocal;
begin
  FKey := 'pickup';
end;

function TLayaStoreSlopeForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FBreak[m] = 0) and (FSum[m] >= FSum24 * 1.05);
end;

function TLayaStoreSlopeForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只做午市外卖 + 自提';
    2: Result := '③ 外卖 25% + 自提 30%';
  else
    Result := '① 全量上线外卖';
  end;
end;

function TLayaStoreSlopeForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'lunch';
    2: Result := 'pickup';
  else
    Result := 'allout';
  end;
end;

function TLayaStoreSlopeForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'lunch' then Result := 1
  else if k = 'pickup' then Result := 2
  else Result := 0;
end;

function TLayaStoreSlopeForm.Wan(const V: Double): string;
begin
  if V >= 0 then
    Result := Format('%.2f 万', [V])
  else
    Result := Format('-%.2f 万', [Abs(V)]);
end;

function TLayaStoreSlopeForm.YOf(const v: Double): Integer;
begin
  Result := GY1 - Round((v - Y_MIN) / (Y_MAX - Y_MIN) * (GY1 - GY0));
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaStoreSlopeForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  12 家总净利 %s  ·  跌破保本 %d 家  ·  2024 基准 %s',
    [PlanName(FPlan), Wan(FSum[FPlan]), FBreak[FPlan], Wan(FSum24)]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 25, '斜率图：左列 2024、右列 2025，一条线连一家店。线在 0 线之上 = 赚钱，之下的红区 = 亏钱，该关就关。');

  FStage := 'slope';
  DrawSlope(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaStoreSlopeForm.DrawSlope(const cv: TCanvas);
var
  i, j, y0, y1, t: Integer;
  up: Boolean;
  ordL, ordR, ysL, ysR: array[0..NSHOP-1] of Integer;
begin
  // pale red loss zone
  y0 := YOf(0.0);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(253, 243, 242);
  cv.FillRect(Rect(WXL - 20, y0, WXR + 20, GY1));
  cv.Brush.Style := bsClear;

  // horizontal grid every twenty thousand
  cv.Font.Size := 7;
  i := -2;
  while i <= 16 do
    begin
      y0 := YOf(i);
      if (y0 >= GY0) and (y0 <= GY1) then
        begin
          if i = 0 then
            begin
              cv.Pen.Color := MakeRGB(214, 96, 86);
              cv.Pen.Width := 2;
            end
          else
            begin
              cv.Pen.Color := MakeRGB(238, 241, 245);
              cv.Pen.Width := 1;
            end;
          cv.MoveTo(WXL - 20, y0);
          cv.LineTo(WXR + 20, y0);
        end;
      Inc(i, 2);
    end;

  // column headers
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(90, 94, 100);
  cv.TextOut(WXL - 26, GY0 - 20, '2024 净利');
  cv.TextOut(WXR - 26, GY0 - 20, '2025 净利');

  // label positions: sort by y, then force a 13 px minimum gap so the crowded
  // bottom cluster does not overprint
  for i := 0 to NSHOP-1 do begin ordL[i] := i; ysL[i] := YOf(FNet24[i]); end;
  for i := 1 to NSHOP-1 do
    begin
      t := ordL[i]; j := i - 1;
      while (j >= 0) and (ysL[ordL[j]] > ysL[t]) do begin ordL[j+1] := ordL[j]; Dec(j); end;
      ordL[j+1] := t;
    end;
  for i := 1 to NSHOP-1 do
    if ysL[ordL[i]] < ysL[ordL[i-1]] + 13 then ysL[ordL[i]] := ysL[ordL[i-1]] + 13;

  for i := 0 to NSHOP-1 do begin ordR[i] := i; ysR[i] := YOf(FNet[FPlan, i]); end;
  for i := 1 to NSHOP-1 do
    begin
      t := ordR[i]; j := i - 1;
      while (j >= 0) and (ysR[ordR[j]] > ysR[t]) do begin ordR[j+1] := ordR[j]; Dec(j); end;
      ordR[j+1] := t;
    end;
  for i := 1 to NSHOP-1 do
    if ysR[ordR[i]] < ysR[ordR[i-1]] + 13 then ysR[ordR[i]] := ysR[ordR[i-1]] + 13;

  // the twelve lines
  for i := 0 to NSHOP-1 do
    begin
      y0 := YOf(FNet24[i]);
      y1 := YOf(FNet[FPlan, i]);
      up := FNet[FPlan, i] >= FNet24[i];

      if up then
        cv.Pen.Color := MakeRGB(96, 168, 120)
      else
        cv.Pen.Color := MakeRGB(206, 104, 96);
      if FNet[FPlan, i] < 0 then cv.Pen.Color := MakeRGB(190, 70, 62);
      cv.Pen.Width := 2;
      cv.MoveTo(WXL, y0);
      cv.LineTo(WXR, y1);

      // end points
      cv.Brush.Style := bsSolid;
      if FNet24[i] < 0 then cv.Brush.Color := MakeRGB(190, 70, 62)
      else cv.Brush.Color := MakeRGB(120, 140, 170);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 1;
      cv.Ellipse(WXL - 4, y0 - 4, WXL + 4, y0 + 4);

      if FNet[FPlan, i] < 0 then cv.Brush.Color := MakeRGB(190, 70, 62)
      else if up then cv.Brush.Color := MakeRGB(96, 168, 120)
      else cv.Brush.Color := MakeRGB(206, 104, 96);
      cv.Ellipse(WXR - 4, y1 - 4, WXR + 4, y1 + 4);
      cv.Brush.Style := bsClear;

      // left column: store name and value
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(WXL - 118, ysL[i] - 6, SHOP_NAME[i]);
      cv.Font.Color := MakeRGB(140, 144, 150);
      cv.TextOut(WXL - 62, ysL[i] - 6, Format('%.1f', [FNet24[i]]));

      // right column value
      cv.Font.Style := [fsBold];
      if FNet[FPlan, i] < 0 then
        cv.Font.Color := MakeRGB(190, 70, 62)
      else if up then
        cv.Font.Color := MakeRGB(80, 150, 108)
      else
        cv.Font.Color := MakeRGB(190, 96, 88);
      cv.TextOut(WXR + 10, ysR[i] - 6, Format('%.1f', [FNet[FPlan, i]]));
      cv.Font.Style := [];
    end;

  // zero line label
  y0 := YOf(0.0);
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(200, 76, 68);
  cv.TextOut(WXR + 52, y0 - 6, '← 保本线');
  cv.Font.Style := [];

  // column rules
  cv.Pen.Color := MakeRGB(226, 230, 236);
  cv.Pen.Width := 1;
  cv.MoveTo(WXL, GY0 - 4); cv.LineTo(WXL, GY1 + 4);
  cv.MoveTo(WXR, GY0 - 4); cv.LineTo(WXR, GY1 + 4);
end;

procedure TLayaStoreSlopeForm.DrawBars(const cv: TCanvas);
var
  m, y0, w, x0: Integer;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 396, '三种渠道结构：12 家总净利（条越长越好，红线 = 2024 的 105%）');

  x0 := 250;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 420 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round(FSum[m] / 80 * 130);
      if w < 2 then w := 2;
      if w > 130 then w := 130;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17));
      cv.Brush.Style := bsClear;

      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.TextOut(398, y0 + 1, Format('总净利 %s · 跌破 %d 家', [Wan(FSum[m]), FBreak[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := x0 + Round(FSum24 * 1.05 / 80 * 130);
  cv.MoveTo(y0, 412);
  cv.LineTo(y0, 482);
end;

procedure TLayaStoreSlopeForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 486, '结论：全量上外卖，单量涨 12%、毛利系数从 0.545 掉到 0.453 —— 平台抽 21%、包装 1.5 元/单，外卖单毛利只有堂食六成。');
  cv.TextOut(14, 502, '5 家原本勉强保本的店被拖进红区；"只做午市"保住 10 家；自提把平台佣金省下来，才有第三条路。');
  cv.TextOut(14, 518, '判据：12 家总净利 ≥ 2024 的 105%（' + Wan(FSum24 * 1.05) + '）且 跌破保本 0 家 —— 只有 ③ 两条都过。');
  cv.TextOut(14, 534, '（外卖：客单 72%、扣 21% 佣金，毛利率 0.27；自提：客单 95%、零抽佣，毛利率 0.52。）');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaStoreSlopeForm.UpdateKpi;
begin
  lblV1.Caption := Wan(FSum[FPlan]);
  lblV2.Caption := IntToStr(FBreak[FPlan]) + ' 家';
  lblV3.Caption := Wan(FSum24);
  lblV4.Caption := Format('%.1f%%', [(FSum[FPlan] / FSum24 - 1) * 100]);

  lblRule.Caption :=
    '为什么"单量涨了就赚了"是错觉：' + LineEnding +
    '· 平台抽佣 21%，包装 1.5 元/单，满减再让一点；' + LineEnding +
    '· 外卖客单价只有堂食的 72%（一人食、小份菜）；' + LineEnding +
    '· 一张外卖单的毛利，只有堂食单的四成四；' + LineEnding +
    '· 单量涨 12%，毛利率从 0.545 掉到 0.453，毛利反而少；' + LineEnding +
    '· 原本勉强保本的 5 家店，直接被拖进红区；' + LineEnding +
    '· 自提把平台佣金省下来，客单价还能保住 95% —— 这才是第三条路。';
end;

procedure TLayaStoreSlopeForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('plan,sum_net_w,break_count,vs_2024_pct');
    for m := 0 to NPLAN-1 do
      sl.Add(Format('%d,%.3f,%d,%.1f',
        [m+1, FSum[m], FBreak[m], (FSum[m] / FSum24 - 1) * 100]));
    sl.Add('#level,shop,q0_orders,fix_w,net2024,p1,p2,p3');
    for i := 0 to NSHOP-1 do
      sl.Add(Format('shop,%s,%d,%.2f,%.3f,%.3f,%.3f,%.3f',
        [SHOP_NAME[i], FQ0[i], FFix[i], FNet24[i], FNet[0, i], FNet[1, i], FNet[2, i]]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaStoreSlopeForm.SaveScreenshot;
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

procedure TLayaStoreSlopeForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaStoreSlopeForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaStoreSlopeForm.AttachService;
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

procedure TLayaStoreSlopeForm.AttachWork;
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

procedure TLayaStoreSlopeForm.AttachDone;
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

procedure TLayaStoreSlopeForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaStoreSlopeForm.btnAdviceClick(Sender: TObject);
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
    'A restaurant chain runs twelve stores. In 2024 the channel mix was seventy-five percent ' +
    'dine-in, twenty percent delivery and five percent pickup, and the twelve stores together ' +
    'earned %.1f ten-thousand CNY of net profit a month. Delivery orders carry a thirty-eight ' +
    'percent gross margin after the platform takes twenty-one percent, packing costs one and a ' +
    'half CNY per order, and the delivery ticket is only seventy-two percent of a dine-in ticket. ' +
    'Option one moves to forty-five percent delivery, forty-five percent dine-in and ten percent ' +
    'pickup, growing order volume by twelve percent. Option two keeps delivery at twenty percent, ' +
    'raises pickup to fifteen and dine-in to sixty-five, growing volume by ten percent. Option ' +
    'three goes to twenty-five percent delivery, forty-five percent dine-in and thirty percent ' +
    'pickup, growing volume by twenty-eight percent because pickup avoids the platform commission. ' +
    'Measured result: option one earns %.1f in total and drags %d stores below break-even; option ' +
    'two earns %.1f with %d stores below; option three earns %.1f with %d stores below. ' +
    'The board requires total net profit at least one hundred and five percent of 2024 and no ' +
    'store below break-even. ' +
    'Question: which channel mix should the chain adopt?',
    [FSum24, FSum[0], FBreak[0], FSum[1], FBreak[1], FSum[2], FBreak[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the channel mix for the twelve stores.');
  LayaChoiceOption(FQuestions.O['act'], 'allout',
    'Push delivery to forty-five percent everywhere, which lifts order volume but the commission ' +
    'and smaller tickets push several stores below break-even');
  LayaChoiceOption(FQuestions.O['act'], 'lunch',
    'Keep delivery to the lunch peak only and lean on dine-in, which protects most stores but ' +
    'still leaves two below break-even');
  LayaChoiceOption(FQuestions.O['act'], 'pickup',
    'Build a pickup channel that avoids the platform commission, which lifts volume and keeps ' +
    'every store above break-even');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 总净利 %s / 跌破 %d 家（达标 %d）',
    [FKey, Wan(FSum[mi]), FBreak[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在算 12 家店…）';
  TLayaBusy.Show(Self, '正在算渠道账…', '12 家店 × 3 种结构');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaStoreSlopeForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaStoreSlopeForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由总部最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaStoreSlopeForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaStoreSlopeForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 家店 / 客单 %.0f 元 / 2024 总净利 %s',
          [NSHOP, PRICE, Wan(FSum24)]));
        for m := 0 to NPLAN-1 do
          LogLine(Format('selftest  : %s → 总净利 %s（同比 %.1f%%），跌破保本 %d 家（达标 %d）',
            [PlanName(m), Wan(FSum[m]), (FSum[m] / FSum24 - 1) * 100, FBreak[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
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

procedure TLayaStoreSlopeForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'pickup';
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
      LogLine(Format('start     : %s → 总净利 %s / 跌破 %d 家',
        [PlanName(m), Wan(FSum[m]), FBreak[m]]));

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

procedure TLayaStoreSlopeForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaStoreSlopeForm.FormDestroy(Sender: TObject);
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

procedure TLayaStoreSlopeForm.LayoutAll;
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

procedure TLayaStoreSlopeForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
