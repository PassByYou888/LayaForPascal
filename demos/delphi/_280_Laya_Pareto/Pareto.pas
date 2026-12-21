unit Pareto;
// ============================================================================
//  _280_Laya_Pareto - 售后什么故障都备货，钱全压在死库存上
//
//  痛点：手机售后仓管每年被问同一个问题「备件库存 420 万，为什么客户还要
//  等三天」。答案在维修工单里：八类故障，前四类占了 78%，后四类加起来不到
//  四分之一 —— 但仓库是按「一视同仁」备的，最后四类的备件一年不动一次，
//  钱就压在那里。帕累托图（20/80 法则）就是干这件事的：把柱子按降序排，
//  累计线一画，哪几类值得备、哪几类该现调，一目了然。
//
//  视觉：降序柱状图 + 双轴累计百分比折线 + 80% 参考线 + 「关键少数」区着色。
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
  NF = 8;

  // 绘图区
  GX0 = 66; GX1 = 592;
  GY0 = 62; GY1 = 396;

  BARW = 46;
  VMAX = 35.0;          // 单类占比上限（%）

  KEY_N = 4;            // 关键少数：前 4 类

  // 判据
  FIX_CAP = 85.0;       // 一次修复率下限
  STOCK_CAP = 200.0;    // 库存上限（万元）

type
  TLayaParetoForm = class(TForm)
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

    FCum: array[0..NF-1] of Double;
    FKeyCov: Double;                    // 前 4 类累计覆盖

    FFix: array[0..NPLAN-1] of Double;  // 一次修复率
    FStock: array[0..NPLAN-1] of Double;
    FTurn: array[0..NPLAN-1] of Double;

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
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    procedure Render;
    procedure DrawPareto(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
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
  LayaParetoForm: TLayaParetoForm;

implementation

{$R *.dfm}

const
  F_NAME: array[0..NF-1] of string =
    ('电池衰减', '屏幕碎裂', '充电口松动', '主板虚焊',
     '按键失灵', '摄像头进灰', '扬声器杂音', '其他');
  F_PCT: array[0..NF-1] of Double =
    (32, 21, 14, 11, 8, 6, 5, 3);

function BX(const i: Integer): Integer;
begin
  Result := GX0 + 8 + i * 66;
end;

function BY(const v: Double): Integer;
begin
  Result := GY1 - Round(v / VMAX * (GY1 - GY0));
end;

function CY(const c: Double): Integer;
begin
  Result := GY1 - Round(c / 100.0 * (GY1 - GY0));
end;

function TLayaParetoForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只备前 4 类（覆盖 78%）';
    2: Result := '③ 不备件，全现调';
  else
    Result := '① 八类全备';
  end;
end;

function TLayaParetoForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 备前 4 类';
    2: Result := '③ 不备件';
  else
    Result := '① 八类全备';
  end;
end;

procedure TLayaParetoForm.ComputeAll;
var
  i: Integer;
  s: Double;
begin
  s := 0;
  for i := 0 to NF - 1 do
    begin
      s := s + F_PCT[i];
      FCum[i] := s;
    end;
  FKeyCov := FCum[KEY_N - 1];

  // ① 八类全备：修得快，钱压死
  FFix[0] := 98.0;
  FStock[0] := 420.0;
  FTurn[0] := 4.2;

  // ② 只备前 4 类：一次修复率小降，库存砍六成
  FFix[1] := 88.0;
  FStock[1] := 168.0;
  FTurn[1] := 8.6;

  // ③ 不备件：零库存，客户等件
  FFix[2] := 62.0;
  FStock[2] := 0.0;
  FTurn[2] := 0.0;

  FPlan := 1;
end;

procedure TLayaParetoForm.PickLocal;
begin
  FKey := 'top4';
end;

function TLayaParetoForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FFix[m] >= FIX_CAP) and (FStock[m] <= STOCK_CAP);
end;

procedure TLayaParetoForm.Render;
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
  cv.TextOut(10, 2, Format('%s  ·  一次修复 %.0f%%  ·  库存 %.0f 万  ·  周转 %.1f 次',
    [ShortName(FPlan), FFix[FPlan], FStock[FPlan], FTurn[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, '帕累托图：柱子是各类故障占比（降序），折线是累计占比。前 4 类吃掉 78%，后 4 类合计不足四分之一。');

  DrawPareto(cv);
  DrawPlanTable(cv);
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

procedure TLayaParetoForm.DrawPareto(const cv: TCanvas);
var
  i, x, y, h, px, py: Integer;
begin
  // ---- 关键少数区底色 ----
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(252, 248, 236);
  cv.FillRect(Rect(GX0, GY0, BX(KEY_N - 1) + BARW + 8, GY1));
  cv.Brush.Style := bsClear;

  // ---- 网格 + 左轴 ----
  cv.Pen.Width := 1;
  cv.Font.Size := 7;
  for i := 0 to 3 do
    begin
      y := BY(i * 10.0);
      cv.Pen.Color := RGB(234, 236, 240);
      cv.MoveTo(GX0, y);
      cv.LineTo(GX1, y);
      cv.Font.Color := RGB(150, 154, 162);
      cv.TextOut(GX0 - 30, y - 6, Format('%d%%', [i * 10]));
    end;

  // ---- 右轴（累计）----
  for i := 0 to 4 do
    begin
      y := CY(i * 25.0);
      cv.Font.Color := RGB(186, 132, 96);
      cv.TextOut(GX1 + 4, y - 6, Format('%d', [i * 25]));
    end;
  cv.Font.Color := RGB(186, 132, 96);
  cv.TextOut(GX1 + 4, GY0 - 20, '累计%');

  // ---- 轴线 ----
  cv.Pen.Color := RGB(190, 194, 204);
  cv.Pen.Width := 1;
  cv.MoveTo(GX0, GY0 - 4);
  cv.LineTo(GX0, GY1);
  cv.LineTo(GX1, GY1);
  cv.MoveTo(GX1, GY0 - 4);
  cv.LineTo(GX1, GY1);

  // ---- 柱 ----
  for i := 0 to NF - 1 do
    begin
      x := BX(i);
      h := GY1 - BY(F_PCT[i]);

      cv.Brush.Style := bsSolid;
      if i < KEY_N then cv.Brush.Color := RGB(72, 106, 172)
      else cv.Brush.Color := RGB(176, 186, 202);
      cv.FillRect(Rect(x, GY1 - h, x + BARW, GY1));
      cv.Brush.Style := bsClear;

      // 柱内数值
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.TextOut(x + 10, GY1 - h + 4, Format('%.0f%%', [F_PCT[i]]));
      cv.Font.Style := [];

      // 横轴标签
      cv.Font.Size := 7;
      cv.Font.Color := RGB(80, 84, 94);
      cv.TextOut(x + 2, GY1 + 4, F_NAME[i]);
    end;

  // ---- 累计折线 ----
  cv.Pen.Color := RGB(198, 108, 74);
  cv.Pen.Width := 2;
  for i := 0 to NF - 1 do
    begin
      px := BX(i) + BARW div 2;
      py := CY(FCum[i]);
      if i = 0 then cv.MoveTo(px, py) else cv.LineTo(px, py);
    end;
  cv.Brush.Style := bsSolid;
  for i := 0 to NF - 1 do
    begin
      px := BX(i) + BARW div 2;
      py := CY(FCum[i]);
      cv.Brush.Color := clWhite;
      cv.Pen.Color := RGB(198, 108, 74);
      cv.Ellipse(px - 4, py - 4, px + 4, py + 4);
      cv.Brush.Color := RGB(198, 108, 74);
      cv.Ellipse(px - 2, py - 2, px + 2, py + 2);
    end;
  cv.Brush.Style := bsClear;

  // ---- 80% 参考线 ----
  cv.Pen.Color := RGB(58, 148, 108);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  y := CY(80.0);
  cv.MoveTo(GX0, y);
  cv.LineTo(GX1, y);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(46, 128, 88);
  cv.TextOut(GX1 - 62, y - 14, '80% 线');

  // ---- 关键少数标注 ----
  cv.Font.Size := 8;
  cv.Font.Color := RGB(122, 96, 40);
  cv.TextOut(GX0 + 6, GY0 + 4, Format('关键少数：前 %d 类 = %.0f%%', [KEY_N, FKeyCov]));

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(GX1 - 96, GY1 + 22, '· 柱：单类占比（左轴）');
  cv.TextOut(GX1 - 96, GY1 + 34, '· 线：累计占比（右轴）');

  cv.Pen.Width := 1;
  cv.Brush.Style := bsClear;
end;

procedure TLayaParetoForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 410, Format('三档备货策略（判据：一次修复率 ≥%.0f%% 且 库存 ≤%.0f 万）', [FIX_CAP, STOCK_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 426 + m * 18;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 14));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      if FFix[m] >= FIX_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(232, y0, Format('修复 %.0f%%', [FFix[m]]));

      if FStock[m] <= STOCK_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(316, y0, Format('库存 %.0f 万', [FStock[m]]));

      cv.Font.Color := RGB(96, 100, 110);
      if FTurn[m] > 0 then
        cv.TextOut(412, y0, Format('周 %.1f', [FTurn[m]]))
      else
        cv.TextOut(412, y0, '周转 —');

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := RGB(46, 122, 86);
          s := '两关都过';
        end
      else if FFix[m] < FIX_CAP then
        begin
          cv.Font.Color := RGB(186, 120, 60);
          s := '修得太慢';
        end
      else
        begin
          cv.Font.Color := RGB(186, 74, 66);
          s := '库存压死';
        end;
      cv.TextOut(500, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaParetoForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 486, Format('结论：八类故障里前 %d 类占 %.0f%%，后 %d 类加起来才 %.0f%% —— 但仓库是「一视同仁」备的。',
    [KEY_N, FKeyCov, NF - KEY_N, 100 - FKeyCov]));
  cv.TextOut(10, 504, '八类全备：修复率 98%，可 420 万库存一年只转 4.2 次，后四类的钱基本是死钱。');
  cv.TextOut(10, 522, '只备前 4 类：修复率掉到 88%（客户多等一天的有 10%），但库存砍到 168 万、周转 8.6 次 —— 两关都过。');
  cv.TextOut(10, 540, '不备件：库存为零最漂亮，可修复率砸到 62%，客户等三天就走人。这就是 20/80 的取舍点。');
end;

procedure TLayaParetoForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f%%', [FFix[FPlan]]);
  lblV2.Caption := Format('%.0f 万', [FStock[FPlan]]);
  if FTurn[FPlan] > 0 then lblV3.Caption := Format('%.1f 次', [FTurn[FPlan]])
  else lblV3.Caption := '—';
  lblV4.Caption := Format('%.0f%%', [FKeyCov]);
end;

procedure TLayaParetoForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#fault,pct,cum_pct');
    for i := 0 to NF - 1 do
      sl.Add(Format('%s,%.0f,%.0f', [F_NAME[i], F_PCT[i], FCum[i]]));
    sl.Add('#plan,fix_pct,stock_wan,turn,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.1f,%.1f,%.2f,%d',
        [m + 1, FFix[m], FStock[m], FTurn[m], Ord(OkPlan(m))]));
    sl.Add(Format('#key#,%d,%.0f', [KEY_N, FKeyCov]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaParetoForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaParetoForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 类故障 / 前 %d 类累计 %.0f%%', [NF, KEY_N, FKeyCov]));
        for i := 0 to NF - 1 do
          LogLine(Format('selftest  : %s %.0f%% → 累计 %.0f%%', [F_NAME[i], F_PCT[i], FCum[i]]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 修复 %.0f%% / 库存 %.0f 万 / 周转 %.1f（达标 %d）',
            [PlanName(m), FFix[m], FStock[m], FTurn[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 1;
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

procedure TLayaParetoForm.AttachService;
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

procedure TLayaParetoForm.AttachWork;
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

procedure TLayaParetoForm.AttachDone;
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

procedure TLayaParetoForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaParetoForm.btnAdviceClick(Sender: TObject);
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
    'A phone repair warehouse carries spare parts for eight fault categories and holds four ' +
    'million two hundred thousand CNY of stock that turns only four point two times a year, ' +
    'while customers still wait three days for parts. The work order data shows the fault mix is ' +
    'far from flat: battery degradation thirty-two percent, cracked screen twenty-one percent, ' +
    'loose charging port fourteen percent, mainboard cold solder eleven percent, dead keys eight ' +
    'percent, dust in camera six percent, speaker rattle five percent and others three percent. ' +
    'The cumulative curve reaches seventy-eight percent after the first four categories, while the ' +
    'last four together account for only twenty-two percent and their parts sit untouched for a ' +
    'year. Option one keeps stocking all eight categories: first-time fix rate ninety-eight ' +
    'percent but four million two hundred thousand CNY of stock at four point two turns. Option ' +
    'two stocks only the first four categories covering seventy-eight percent: first-time fix rate ' +
    'drops to eighty-eight percent because ten percent of jobs need to wait one extra day, but ' +
    'stock falls to one million six hundred eighty thousand and turns eight point six times. ' +
    'Option three stocks nothing and orders every part on demand: zero inventory but the ' +
    'first-time fix rate collapses to sixty-two percent and customers wait three days. ' +
    'The service director requires a first-time fix rate of at least eighty-five percent and stock ' +
    'at or below two million CNY. Question: which stocking policy should the warehouse adopt?',
    []);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the spare-parts stocking policy.');
  LayaChoiceOption(FQuestions.O['act'], 'stock8',
    'Keep stocking all eight fault categories for a ninety-eight percent first-time fix rate, ' +
    'accepting four million two hundred thousand CNY of slow-moving stock');
  LayaChoiceOption(FQuestions.O['act'], 'top4',
    'Stock only the top four categories that cover seventy-eight percent of work orders, keeping ' +
    'eighty-eight percent first-time fix with one million six hundred eighty thousand of stock');
  LayaChoiceOption(FQuestions.O['act'], 'nostock',
    'Stock nothing and order every part on demand, which frees all capital but drops the ' +
    'first-time fix rate to sixty-two percent');

  mi := 1;
  if FKey = 'stock8' then mi := 0
  else if FKey = 'nostock' then mi := 2;
  LogLine(Format('advice    : 本机 %s → 修复 %.0f%% / 库存 %.0f 万（达标 %d）',
    [FKey, FFix[mi], FStock[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判备货口径…）';
  TLayaBusy.Show(Self, '正在判策略…', '八类故障 × 三档备货');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaParetoForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaParetoForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由售后总监最后定';

  mi := 1;
  if FKey = 'stock8' then mi := 0
  else if FKey = 'nostock' then mi := 2;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaParetoForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaParetoForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'top4';

  Caption := '售后什么故障都备货，钱全压在死库存上（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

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

  for m := 0 to NPLAN - 1 do
    LogLine(Format('start     : %s → 修复 %.0f%% / 库存 %.0f 万',
      [PlanName(m), FFix[m], FStock[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaParetoForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaParetoForm.FormDestroy(Sender: TObject);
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

procedure TLayaParetoForm.BuildUi;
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
      Caption := '售后什么故障都备货，钱全压在死库存上';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：售后仓管每年被问「备件库存 420 万，为什么客户还要等三天」。答案在工单里：八类故障里前四类占 78%，' +
        '后四类加起来不到四分之一，但仓库是「一视同仁」备的 —— 最后四类的备件一年不动，钱就压在那。' +
        '帕累托图把柱子按降序排、累计线一画，哪几类值得备、哪几类该现调，一眼看清，不用再凭感觉拍库存。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该备哪几类 ③【换方案】在三档备货间切换对比';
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
      Caption := '帕累托图（降序柱 + 累计线 + 80% 线）/ 关键少数区 / 三档备货对比';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '一次修复率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '库存占用'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '年周转'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '前 4 类覆盖'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：备哪几类'; OnClick := btnAdviceClick;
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
        '帕累托不是「画个柱状图」：' + sLineBreak +
        '· 必须按降序排，乱序的柱子读不出 20/80；' + sLineBreak +
        '· 累计线要配右轴，左轴是单类占比，别混；' + sLineBreak +
        '· 80% 线一划，「关键少数」和「次要多数」就分开了；' + sLineBreak +
        '· 备货决策要看两条：修复率（客户感受）' + sLineBreak +
        '  和库存周转（老板感受），只看一头必翻车；' + sLineBreak +
        '· 后四类不是不管，是改成「现调 + 告知时长」，' + sLineBreak +
        '  让客户自己选等不等。';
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

procedure TLayaParetoForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaParetoForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
