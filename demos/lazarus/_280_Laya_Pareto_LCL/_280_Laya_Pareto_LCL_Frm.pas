unit _280_Laya_Pareto_LCL_Frm;
// ============================================================================
//  _280_Laya_Pareto - stock every fault category, and the capital dies there
//
//  The phone repair warehouse gets asked the same question every year: with 4.2
//  million CNY of spare parts, why do customers still wait three days? The work
//  orders answer it: of eight fault categories the first four cover 78 percent
//  and the last four together less than a quarter - yet the warehouse stocks all
//  of them equally, so the tail parts never move and the money sits there. A
//  Pareto chart does exactly this job: sort the bars descending, draw the
//  cumulative line, and it is obvious what to stock and what to order on demand.
//
//  Visual: descending bar chart, cumulative percentage line on a second axis,
//  an 80 percent reference line and a shaded "vital few" zone.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding(); BX/BY/CY stay
//  unit-level helpers; the 80 percent marker keeps psDash exactly as written.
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
  NF = 8;

  // plot area
  GX0 = 66; GX1 = 592;
  GY0 = 62; GY1 = 396;

  BARW = 46;
  VMAX = 35.0;          // single-category share ceiling, percent

  KEY_N = 4;            // vital few: the first four categories

  // gates
  FIX_CAP = 85.0;       // first-time fix floor
  STOCK_CAP = 200.0;    // stock ceiling, ten thousand CNY

type
  TLayaParetoForm = class(TForm)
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

    FCum: array[0..NF-1] of Double;
    FKeyCov: Double;                    // cumulative coverage of the first four

    FFix: array[0..NPLAN-1] of Double;  // first-time fix rate
    FStock: array[0..NPLAN-1] of Double;
    FTurn: array[0..NPLAN-1] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure ComputeAll;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    procedure Render;
    procedure DrawPareto(const cv: TCanvas);
    procedure DrawPlanTable(const cv: TCanvas);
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
  LayaParetoForm: TLayaParetoForm;

implementation

{$R *.lfm}

const
  F_NAME: array[0..NF-1] of string =
    ('电池衰减', '屏幕碎裂', '充电口松动', '主板虚焊',
     '按键失灵', '摄像头进灰', '扬声器杂音', '其他');
  F_PCT: array[0..NF-1] of Double =
    (32, 21, 14, 11, 8, 6, 5, 3);

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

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

{ ------------------------------------------------------------------ models --- }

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

function TLayaParetoForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'top4';
    2: Result := 'nostock';
  else
    Result := 'stock8';
  end;
end;

function TLayaParetoForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'stock8' then Result := 0
  else if k = 'nostock' then Result := 2
  else Result := 1;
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

  // 1. stock all eight: fastest repair, capital buried
  FFix[0] := 98.0;
  FStock[0] := 420.0;
  FTurn[0] := 4.2;

  // 2. stock only the first four: fix rate dips, stock cut by sixty percent
  FFix[1] := 88.0;
  FStock[1] := 168.0;
  FTurn[1] := 8.6;

  // 3. stock nothing: zero inventory, customers wait for parts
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

{ -------------------------------------------------------------------- draw --- }

procedure TLayaParetoForm.Render;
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
  cv.TextOut(10, 2, Format('%s  ·  一次修复 %.0f%%  ·  库存 %.0f 万  ·  周转 %.1f 次',
    [ShortName(FPlan), FFix[FPlan], FStock[FPlan], FTurn[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, '帕累托图：柱子是各类故障占比（降序），折线是累计占比。前 4 类吃掉 78%，后 4 类合计不足四分之一。');

  FStage := 'pareto';
  DrawPareto(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaParetoForm.DrawPareto(const cv: TCanvas);
var
  i, x, y, h, px, py: Integer;
begin
  // shaded vital-few zone
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(252, 248, 236);
  cv.FillRect(Rect(GX0, GY0, BX(KEY_N - 1) + BARW + 8, GY1));
  cv.Brush.Style := bsClear;

  // grid plus left axis
  cv.Pen.Width := 1;
  cv.Font.Size := 7;
  for i := 0 to 3 do
    begin
      y := BY(i * 10.0);
      cv.Pen.Color := MakeRGB(234, 236, 240);
      cv.MoveTo(GX0, y);
      cv.LineTo(GX1, y);
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(GX0 - 30, y - 6, Format('%d%%', [i * 10]));
    end;

  // right axis for the cumulative share
  for i := 0 to 4 do
    begin
      y := CY(i * 25.0);
      cv.Font.Color := MakeRGB(186, 132, 96);
      cv.TextOut(GX1 + 4, y - 6, Format('%d', [i * 25]));
    end;
  cv.Font.Color := MakeRGB(186, 132, 96);
  cv.TextOut(GX1 + 4, GY0 - 20, '累计%');

  // axes
  cv.Pen.Color := MakeRGB(190, 194, 204);
  cv.Pen.Width := 1;
  cv.MoveTo(GX0, GY0 - 4);
  cv.LineTo(GX0, GY1);
  cv.LineTo(GX1, GY1);
  cv.MoveTo(GX1, GY0 - 4);
  cv.LineTo(GX1, GY1);

  // bars
  for i := 0 to NF - 1 do
    begin
      x := BX(i);
      h := GY1 - BY(F_PCT[i]);

      cv.Brush.Style := bsSolid;
      if i < KEY_N then cv.Brush.Color := MakeRGB(72, 106, 172)
      else cv.Brush.Color := MakeRGB(176, 186, 202);
      cv.FillRect(Rect(x, GY1 - h, x + BARW, GY1));
      cv.Brush.Style := bsClear;

      // value inside the bar
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := clWhite;
      cv.TextOut(x + 10, GY1 - h + 4, Format('%.0f%%', [F_PCT[i]]));
      cv.Font.Style := [];

      // category label under the axis
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(80, 84, 94);
      cv.TextOut(x + 2, GY1 + 4, F_NAME[i]);
    end;

  // cumulative line
  cv.Pen.Color := MakeRGB(198, 108, 74);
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
      cv.Pen.Color := MakeRGB(198, 108, 74);
      cv.Ellipse(px - 4, py - 4, px + 4, py + 4);
      cv.Brush.Color := MakeRGB(198, 108, 74);
      cv.Ellipse(px - 2, py - 2, px + 2, py + 2);
    end;
  cv.Brush.Style := bsClear;

  // 80 percent reference line
  cv.Pen.Color := MakeRGB(58, 148, 108);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  y := CY(80.0);
  cv.MoveTo(GX0, y);
  cv.LineTo(GX1, y);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(46, 128, 88);
  cv.TextOut(GX1 - 62, y - 14, '80% 线');

  // vital-few callout
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(122, 96, 40);
  cv.TextOut(GX0 + 6, GY0 + 4, Format('关键少数：前 %d 类 = %.0f%%', [KEY_N, FKeyCov]));

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 162);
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
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 410, Format('三档备货策略（判据：一次修复率 ≥%.0f%% 且 库存 ≤%.0f 万）', [FIX_CAP, STOCK_CAP]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 426 + m * 18;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 14));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      if FFix[m] >= FIX_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(232, y0, Format('修复 %.0f%%', [FFix[m]]));

      if FStock[m] <= STOCK_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(316, y0, Format('库存 %.0f 万', [FStock[m]]));

      cv.Font.Color := MakeRGB(96, 100, 110);
      if FTurn[m] > 0 then
        cv.TextOut(412, y0, Format('周 %.1f', [FTurn[m]]))
      else
        cv.TextOut(412, y0, '周转 —');

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := MakeRGB(46, 122, 86);
          s := '两关都过';
        end
      else if FFix[m] < FIX_CAP then
        begin
          cv.Font.Color := MakeRGB(186, 120, 60);
          s := '修得太慢';
        end
      else
        begin
          cv.Font.Color := MakeRGB(186, 74, 66);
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
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 486, Format('结论：八类故障里前 %d 类占 %.0f%%，后 %d 类加起来才 %.0f%% —— 但仓库是「一视同仁」备的。',
    [KEY_N, FKeyCov, NF - KEY_N, 100 - FKeyCov]));
  cv.TextOut(10, 504, '八类全备：修复率 98%，可 420 万库存一年只转 4.2 次，后四类的钱基本是死钱。');
  cv.TextOut(10, 522, '只备前 4 类：修复率掉到 88%（客户多等一天的有 10%），但库存砍到 168 万、周转 8.6 次 —— 两关都过。');
  cv.TextOut(10, 540, '不备件：库存为零最漂亮，可修复率砸到 62%，客户等三天就走人。这就是 20/80 的取舍点。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaParetoForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f%%', [FFix[FPlan]]);
  lblV2.Caption := Format('%.0f 万', [FStock[FPlan]]);
  if FTurn[FPlan] > 0 then lblV3.Caption := Format('%.1f 次', [FTurn[FPlan]])
  else lblV3.Caption := '—';
  lblV4.Caption := Format('%.0f%%', [FKeyCov]);

  lblRule.Caption :=
    '帕累托不是「画个柱状图」：' + LineEnding +
    '· 必须按降序排，乱序的柱子读不出 20/80；' + LineEnding +
    '· 累计线要配右轴，左轴是单类占比，别混；' + LineEnding +
    '· 80% 线一划，「关键少数」和「次要多数」就分开了；' + LineEnding +
    '· 备货决策要看两条：修复率（客户感受）' + LineEnding +
    '  和库存周转（老板感受），只看一头必翻车；' + LineEnding +
    '· 后四类不是不管，是改成「现调 + 告知时长」，' + LineEnding +
    '  让客户自己选等不等。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaParetoForm.SaveScreenshot;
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

procedure TLayaParetoForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaParetoForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 修复 %.0f%% / 库存 %.0f 万（达标 %d）',
    [FKey, FFix[mi], FStock[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判备货口径…）';
  TLayaBusy.Show(Self, '正在判策略…', '八类故障 × 三档备货');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      '本机：' + FKey + LineEnding + '不一致 —— 由售后总监最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaParetoForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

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

procedure TLayaParetoForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'top4';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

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

    for m := 0 to NPLAN - 1 do
      LogLine(Format('start     : %s → 修复 %.0f%% / 库存 %.0f 万',
        [PlanName(m), FFix[m], FStock[m]]));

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

procedure TLayaParetoForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaParetoForm.FormDestroy(Sender: TObject);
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

procedure TLayaParetoForm.LayoutAll;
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

procedure TLayaParetoForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
