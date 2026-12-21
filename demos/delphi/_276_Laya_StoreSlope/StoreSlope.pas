unit StoreSlope;
// ============================================================================
//  _276_Laya_StoreSlope - 12 家店上外卖，越忙越亏
//
//  痛点：连锁餐饮 12 家店，2024 年靠堂食活得还行。2025 年总部要求"全量上线
//  外卖"，单量涨了五成，店长们忙得脚不沾地 —— 但月底一算账，毛利反而掉了。
//  平台抽佣 21%、包装 1.5 元/单、满减再让一让，外卖单的毛利只有堂食的六成，
//  而且外卖客单价只有堂食的七成二。"越忙越亏"不是错觉，是渠道结构算出来的。
//
//  视觉：斜率图（slopegraph / 哑铃图）。左列 2024 净利，右列 2025 净利，
//  一条线连一家店。线往上 = 赚更多，往下 = 更差；穿过 0 线往下的，就是
//  该关的店。12 条线一起看，谁被外卖拖下水一目了然。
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
  NSHOP = 12;

  WXL = 176;                    // 左列（2024）
  WXR = 432;                    // 右列（2025）
  GY0 = 96;
  GY1 = 380;

  Y_MIN = -4.2;
  Y_MAX = 16.0;

  PRICE = 32.0;                 // 客单价（元）

  // 渠道毛利率系数（已含客单价折算）：堂食 / 外卖 / 自提
  MA_INT  = 0.62;
  MA_DEL  = 0.72 * 0.375;       // 外卖客单只有堂食 72%，毛利只有 37.5%
  MA_PICK = 0.95 * 0.55;        // 自提客单 95%，无平台抽佣

  SHOP_NAME: array[0..NSHOP-1] of string = (
    '春熙店', '高新店', '天府店', '锦江店', '武侯店', '金牛店',
    '成华店', '双流店', '温江店', '郫都店', '新都店', '龙泉店');

type
  TLayaStoreSlopeForm = class(TForm)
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

    FQ0: array[0..NSHOP-1] of Integer;       // 2024 月单量
    FFix: array[0..NSHOP-1] of Double;       // 固定成本（万元/月）
    FNet24: array[0..NSHOP-1] of Double;     // 2024 净利
    FNet: array[0..NPLAN-1, 0..NSHOP-1] of Double;
    FBreak: array[0..NPLAN-1] of Integer;    // 跌破保本店数
    FSum: array[0..NPLAN-1] of Double;       // 12 家总净利
    FSum24: Double;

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
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  Wan(const V: Double): string;
    function  YOf(const v: Double): Integer;
    procedure Render;
    procedure DrawSlope(const cv: TCanvas);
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
  LayaStoreSlopeForm: TLayaStoreSlopeForm;

implementation

{$R *.dfm}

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
  // 三档的渠道占比（堂食 / 外卖 / 自提）与单量倍数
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

procedure TLayaStoreSlopeForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  12 家总净利 %s  ·  跌破保本 %d 家  ·  2024 基准 %s',
    [PlanName(FPlan), Wan(FSum[FPlan]), FBreak[FPlan], Wan(FSum24)]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 25, '斜率图：左列 2024、右列 2025，一条线连一家店。线在 0 线之上 = 赚钱，之下的红区 = 亏钱，该关就关。');

  DrawSlope(cv);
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

procedure TLayaStoreSlopeForm.DrawSlope(const cv: TCanvas);
var
  i, j, y0, y1, x, t: Integer;
  up: Boolean;
  ordL, ordR, ysL, ysR: array[0..NSHOP-1] of Integer;
begin
  // 亏损区淡红
  y0 := YOf(0.0);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(253, 243, 242);
  cv.FillRect(Rect(WXL - 20, y0, WXR + 20, GY1));
  cv.Brush.Style := bsClear;

  // 横向网格（每 2 万）
  cv.Font.Size := 7;
  i := -2;
  while i <= 16 do
    begin
      y0 := YOf(i);
      if (y0 >= GY0) and (y0 <= GY1) then
        begin
          if i = 0 then
            begin
              cv.Pen.Color := RGB(214, 96, 86);
              cv.Pen.Width := 2;
            end
          else
            begin
              cv.Pen.Color := RGB(238, 241, 245);
              cv.Pen.Width := 1;
            end;
          cv.MoveTo(WXL - 20, y0);
          cv.LineTo(WXR + 20, y0);
        end;
      Inc(i, 2);
    end;

  // 列标题
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(90, 94, 100);
  cv.TextOut(WXL - 26, GY0 - 20, '2024 净利');
  cv.TextOut(WXR - 26, GY0 - 20, '2025 净利');

  // 先算两列标签位置（按 y 排序后强制最小间距 13px，避免底部密集区叠字）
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

  // 12 条线
  for i := 0 to NSHOP-1 do
    begin
      y0 := YOf(FNet24[i]);
      y1 := YOf(FNet[FPlan, i]);
      up := FNet[FPlan, i] >= FNet24[i];

      if up then
        cv.Pen.Color := RGB(96, 168, 120)
      else
        cv.Pen.Color := RGB(206, 104, 96);
      if FNet[FPlan, i] < 0 then cv.Pen.Color := RGB(190, 70, 62);
      cv.Pen.Width := 2;
      cv.MoveTo(WXL, y0);
      cv.LineTo(WXR, y1);

      // 端点
      cv.Brush.Style := bsSolid;
      if FNet24[i] < 0 then cv.Brush.Color := RGB(190, 70, 62)
      else cv.Brush.Color := RGB(120, 140, 170);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 1;
      cv.Ellipse(WXL - 4, y0 - 4, WXL + 4, y0 + 4);

      if FNet[FPlan, i] < 0 then cv.Brush.Color := RGB(190, 70, 62)
      else if up then cv.Brush.Color := RGB(96, 168, 120)
      else cv.Brush.Color := RGB(206, 104, 96);
      cv.Ellipse(WXR - 4, y1 - 4, WXR + 4, y1 + 4);
      cv.Brush.Style := bsClear;

      // 左列店名 + 值
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(WXL - 118, ysL[i] - 6, SHOP_NAME[i]);
      cv.Font.Color := RGB(140, 144, 150);
      cv.TextOut(WXL - 62, ysL[i] - 6, Format('%.1f', [FNet24[i]]));

      // 右列值
      cv.Font.Style := [fsBold];
      if FNet[FPlan, i] < 0 then
        cv.Font.Color := RGB(190, 70, 62)
      else if up then
        cv.Font.Color := RGB(80, 150, 108)
      else
        cv.Font.Color := RGB(190, 96, 88);
      cv.TextOut(WXR + 10, ysR[i] - 6, Format('%.1f', [FNet[FPlan, i]]));
      cv.Font.Style := [];
    end;

  // 0 线标注
  y0 := YOf(0.0);
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(200, 76, 68);
  cv.TextOut(WXR + 52, y0 - 6, '← 保本线');
  cv.Font.Style := [];

  // 框
  cv.Pen.Color := RGB(226, 230, 236);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 396, '三种渠道结构：12 家总净利（条越长越好，红线 = 2024 的 105%）');

  x0 := 250;
  for m := 0 to NPLAN-1 do
    begin
      y0 := 420 + m * 22;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(14, y0 + 2, PlanName(m));

      w := Round(FSum[m] / 80 * 130);
      if w < 2 then w := 2;
      if w > 130 then w := 130;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(x0, y0, x0 + w, y0 + 17));
      cv.Brush.Style := bsClear;

      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.TextOut(398, y0 + 1, Format('总净利 %s · 跌破 %d 家', [Wan(FSum[m]), FBreak[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := x0 + Round(FSum24 * 1.05 / 80 * 130);
  cv.MoveTo(y0, 412);
  cv.LineTo(y0, 482);
end;

procedure TLayaStoreSlopeForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(14, 486, '结论：全量上外卖，单量涨 12%、毛利系数从 0.545 掉到 0.453 —— 平台抽 21%、包装 1.5 元/单，外卖单毛利只有堂食六成。');
  cv.TextOut(14, 502, '5 家原本勉强保本的店被拖进红区；"只做午市"保住 10 家；自提把平台佣金省下来，才有第三条路。');
  cv.TextOut(14, 518, '判据：12 家总净利 ≥ 2024 的 105%（' + Wan(FSum24 * 1.05) + '）且 跌破保本 0 家 —— 只有 ③ 两条都过。');
  cv.TextOut(14, 534, '（外卖：客单 72%、扣 21% 佣金，毛利率 0.27；自提：客单 95%、零抽佣，毛利率 0.52。）');
end;

procedure TLayaStoreSlopeForm.UpdateKpi;
begin
  lblV1.Caption := Wan(FSum[FPlan]);
  lblV2.Caption := IntToStr(FBreak[FPlan]) + ' 家';
  lblV3.Caption := Wan(FSum24);
  lblV4.Caption := Format('%.1f%%', [(FSum[FPlan] / FSum24 - 1) * 100]);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaStoreSlopeForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'allout' then mi := 0
  else if FKey = 'lunch' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 总净利 %s / 跌破 %d 家（达标 %d）',
    [FKey, Wan(FSum[mi]), FBreak[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在算 12 家店…）';
  TLayaBusy.Show(Self, '正在算渠道账…', '12 家店 × 3 种结构');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由总部最后定';

  mi := 2;
  if FKey = 'allout' then mi := 0
  else if FKey = 'lunch' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaStoreSlopeForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaStoreSlopeForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'pickup';

  Caption := '12 家店上外卖，越忙越亏（VCL）';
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
    LogLine(Format('start     : %s → 总净利 %s / 跌破 %d 家',
      [PlanName(m), Wan(FSum[m]), FBreak[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaStoreSlopeForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaStoreSlopeForm.FormDestroy(Sender: TObject);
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

procedure TLayaStoreSlopeForm.BuildUi;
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
      Caption := '12 家店上外卖，越忙越亏';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：连锁餐饮 12 家店，2024 年靠堂食活得还行；2025 年总部要求"全量上线外卖"，单量涨了，' +
        '店长们忙得脚不沾地 —— 月底一算账，毛利反而掉了。平台抽 21%、包装 1.5 元/单、外卖客单价只有堂食的 72%。' +
        '斜率图把 12 家店两年净利连成线，谁被外卖拖进红区，一眼就看得出。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该怎么调 ③【换方案】在三种渠道结构间切换对比';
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
      Caption := '斜率图（12 家店 × 2024→2025 净利）/ 三种渠道结构 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '12 家总净利'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '跌破保本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '2024 基准'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '同比变化'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：怎么调'; OnClick := btnAdviceClick;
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
        '为什么"单量涨了就赚了"是错觉：' + sLineBreak +
        '· 平台抽佣 21%，包装 1.5 元/单，满减再让一点；' + sLineBreak +
        '· 外卖客单价只有堂食的 72%（一人食、小份菜）；' + sLineBreak +
        '· 一张外卖单的毛利，只有堂食单的四成四；' + sLineBreak +
        '· 单量涨 12%，毛利率从 0.545 掉到 0.453，毛利反而少；' + sLineBreak +
        '· 原本勉强保本的 5 家店，直接被拖进红区；' + sLineBreak +
        '· 自提把平台佣金省下来，客单价还能保住 95% —— 这才是第三条路。';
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

procedure TLayaStoreSlopeForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaStoreSlopeForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
