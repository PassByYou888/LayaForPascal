unit _283_Laya_Bullet_LCL_Frm;
// ============================================================================
//  _283_Laya_Bullet - twelve stores below target, and it was the hours that lied
//
//  The chain measures people productivity as sales divided by scheduled labour
//  hours against a 180 CNY per hour target. The general manager saw twelve red
//  numbers and scolded every store manager. The problem is the denominator:
//  three flagship stores folded headquarters support hours into their own
//  denominator and were diluted by 12%; a few others quietly dropped promoter
//  temporary hours and were inflated by 4%. Three definitions, three completely
//  different lists.
//
//  A bullet chart is the right tool: one row per store, a three-segment
//  background for poor / acceptable / good, a thick dark bar for the actual
//  value and a vertical line for the target, so "how far off and in which band"
//  reads in one glance. Twelve stores still fit on one screen with names.
//
//  Port notes: RGB() -> MakeRGB(); the average marker polygon uses a local
//  static TPoint array instead of an open array literal; the rule text is built
//  at runtime with LineEnding instead of sLineBreak.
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
  NSHOP = 12;
  NPLAN = 3;

  GX0 = 136; GX1 = 578;
  GY0 = 94;  ROWH = 25;

  VMIN = 0.0; VMAX = 240.0;
  TARGET = 180.0;          // target productivity, CNY per labour hour
  BAND_LO = 150.0;         // poor / acceptable boundary
  BAND_HI = 210.0;         // acceptable / good boundary

  RATE_CAP = 70.0;         // minimum on-target rate, percent

type
  TLayaBulletForm = class(TForm)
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

    FVal: array[0..NPLAN-1, 0..NSHOP-1] of Double;   // 12 stores under each definition
    FOkCnt: array[0..NPLAN-1] of Integer;
    FAvg: array[0..NPLAN-1] of Double;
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
    function  ShopName(const i: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  XOf(const v: Double): Integer;
    procedure Render;
    procedure DrawBands(const cv: TCanvas);
    procedure DrawRows(const cv: TCanvas);
    procedure DrawAxis(const cv: TCanvas);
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
  LayaBulletForm: TLayaBulletForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

function TLayaBulletForm.ShopName(const i: Integer): string;
begin
  case i of
    0: Result := '春熙路店';
    1: Result := '天府三街店';
    2: Result := '高新西店';
    3: Result := '犀浦店';
    4: Result := '龙泉驿店';
    5: Result := '温江店';
    6: Result := '双流机场店';
    7: Result := '成华大道店';
    8: Result := '锦里店';
    9: Result := '三圣乡店';
    10: Result := '大丰店';
  else
    Result := '郫都店';
  end;
end;

function TLayaBulletForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只算本店员工出勤工时（对外口径）';
    2: Result := '③ 再剔除促销员临时工时（虚高）';
  else
    Result := '① 含总部支援工时（全员被稀释）';
  end;
end;

function TLayaBulletForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 本店工时';
    2: Result := '③ 剔促销员';
  else
    Result := '① 含支援工时';
  end;
end;

function TLayaBulletForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'own';
    2: Result := 'noloose';
  else
    Result := 'all';
  end;
end;

function TLayaBulletForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'all' then Result := 0
  else if k = 'noloose' then Result := 2
  else Result := 1;
end;

function TLayaBulletForm.XOf(const v: Double): Integer;
begin
  Result := GX0 + Round((v - VMIN) / (VMAX - VMIN) * (GX1 - GX0));
end;

procedure TLayaBulletForm.ComputeAll;
const
  BASE: array[0..NSHOP-1] of Double =
    (178, 186, 171, 196, 167, 199, 188, 175, 197, 169, 183, 190);
var
  i, m: Integer;
  s: Double;
begin
  // definition 2: own staff attendance hours only, the correct one
  for i := 0 to NSHOP - 1 do
    FVal[1, i] := BASE[i];
  // definition 1: add headquarters support hours, denominator up 12% -> value x 0.88
  for i := 0 to NSHOP - 1 do
    FVal[0, i] := BASE[i] * 0.88;
  // definition 3: drop promoter temporary hours, denominator down 4% -> value x 1.04
  for i := 0 to NSHOP - 1 do
    FVal[2, i] := BASE[i] * 1.04;

  for m := 0 to NPLAN - 1 do
    begin
      FOkCnt[m] := 0;
      s := 0;
      for i := 0 to NSHOP - 1 do
        begin
          if FVal[m, i] >= TARGET then Inc(FOkCnt[m]);
          s := s + FVal[m, i];
        end;
      FAvg[m] := s / NSHOP;
    end;

  FPlan := 1;
end;

procedure TLayaBulletForm.PickLocal;
begin
  FKey := 'own';
end;

function TLayaBulletForm.OkPlan(const m: Integer): Boolean;
begin
  // the denominator may only contain the store's own staff attendance hours;
  // whether the resulting numbers are good is a different question
  Result := (m = 1);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaBulletForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  达标 %d/12 家  ·  平均 %.0f 元/工时',
    [ShortName(FPlan), FOkCnt[FPlan], FAvg[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, '子弹图：背景三段 = 差(<150) / 合格(150~210) / 优(>210)，黑粗条 = 实际人效，红色竖线 = 目标 180 元/工时。');

  FStage := 'bands';
  DrawBands(cv);
  FStage := 'axis';
  DrawAxis(cv);
  FStage := 'rows';
  DrawRows(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBulletForm.DrawBands(const cv: TCanvas);
var
  i, y0, y1: Integer;
begin
  for i := 0 to NSHOP - 1 do
    begin
      y0 := GY0 + i * ROWH;
      y1 := y0 + 18;
      // poor
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(240, 240, 242);
      cv.Pen.Color := MakeRGB(240, 240, 242);
      cv.Rectangle(XOf(VMIN), y0, XOf(BAND_LO), y1);
      // acceptable
      cv.Brush.Color := MakeRGB(224, 229, 236);
      cv.Pen.Color := MakeRGB(224, 229, 236);
      cv.Rectangle(XOf(BAND_LO), y0, XOf(BAND_HI), y1);
      // good
      cv.Brush.Color := MakeRGB(205, 214, 226);
      cv.Pen.Color := MakeRGB(205, 214, 226);
      cv.Rectangle(XOf(BAND_HI), y0, XOf(VMAX), y1);
      cv.Brush.Style := bsClear;
    end;
end;

procedure TLayaBulletForm.DrawAxis(const cv: TCanvas);
var
  v: Integer;
begin
  cv.Pen.Width := 1;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.Brush.Style := bsClear;
  for v := 0 to 4 do
    begin
      cv.TextOut(XOf(v * 60) - 8, GY0 + NSHOP * ROWH + 2, Format('%d', [v * 60]));
      cv.Pen.Color := MakeRGB(232, 234, 238);
      cv.MoveTo(XOf(v * 60), GY0);
      cv.LineTo(XOf(v * 60), GY0 + NSHOP * ROWH);
    end;
  cv.TextOut(GX1 - 40, GY0 + NSHOP * ROWH + 14, '元/工时');

  // target line
  cv.Pen.Color := MakeRGB(196, 62, 58);
  cv.Pen.Width := 2;
  cv.MoveTo(XOf(TARGET), GY0 - 4);
  cv.LineTo(XOf(TARGET), GY0 + NSHOP * ROWH);
  cv.Pen.Width := 1;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(196, 62, 58);
  cv.TextOut(XOf(TARGET) - 52, GY0 - 22, '目标 180');
  cv.Font.Style := [];
end;

procedure TLayaBulletForm.DrawRows(const cv: TCanvas);
var
  i, y0, x, xv: Integer;
  v: Double;
  hit: Boolean;
  tri: array[0..2] of TPoint;
begin
  for i := 0 to NSHOP - 1 do
    begin
      v := FVal[FPlan, i];
      y0 := GY0 + i * ROWH;
      hit := v >= TARGET;

      // store name
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(64, 68, 76);
      cv.Brush.Style := bsClear;
      cv.TextOut(10, y0 + 2, Format('%0.2d', [i + 1]) + ' ' + ShopName(i));

      // actual value, thick bar
      xv := XOf(v);
      cv.Brush.Style := bsSolid;
      if hit then cv.Brush.Color := MakeRGB(44, 112, 88)
      else cv.Brush.Color := MakeRGB(52, 56, 66);
      cv.Pen.Color := cv.Brush.Color;
      cv.Rectangle(GX0, y0 + 5, xv, y0 + 13);

      // white cap at the bar tip
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.MoveTo(xv, y0 + 4);
      cv.LineTo(xv, y0 + 14);
      cv.Pen.Width := 1;

      // printed value
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      if hit then cv.Font.Color := MakeRGB(38, 104, 80)
      else cv.Font.Color := MakeRGB(176, 68, 60);
      cv.TextOut(GX1 + 6, y0 + 2, Format('%.0f', [v]));
      cv.Font.Style := [];
      cv.Brush.Style := bsClear;
    end;

  // average marker: a small triangle on top so it never looks like the target
  x := XOf(FAvg[FPlan]);
  tri[0] := Point(x - 4, GY0 - 10);
  tri[1] := Point(x + 4, GY0 - 10);
  tri[2] := Point(x, GY0 - 3);
  cv.Pen.Color := MakeRGB(96, 132, 190);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(96, 132, 190);
  cv.Polygon(tri);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(88, 120, 172);
  cv.TextOut(x + 6, GY0 - 22, Format('均 %.0f', [FAvg[FPlan]]));
end;

procedure TLayaBulletForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, GY0 + NSHOP * ROWH + 26,
    '三种工时口径（判据：分母只含本店员工出勤工时 —— 口径对了，才谈得上业绩）');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := GY0 + NSHOP * ROWH + 42 + m * 17;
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

      if FOkCnt[m] * 100.0 / NSHOP >= RATE_CAP then cv.Font.Color := MakeRGB(52, 128, 92)
      else cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(310, y0, Format('达标 %d/12（%.0f%%）', [FOkCnt[m], FOkCnt[m] * 100.0 / NSHOP]));

      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(430, y0, Format('平均 %.0f', [FAvg[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := MakeRGB(46, 122, 86);
          s := '可用';
        end
      else if m = 0 then
        begin
          cv.Font.Color := MakeRGB(186, 74, 66);
          s := '全员被冤枉';
        end
      else
        begin
          cv.Font.Color := MakeRGB(186, 120, 60);
          s := '虚高';
        end;
      cv.TextOut(524, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaBulletForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 492, '结论：① 把总部支援工时算进自家分母，12 家人效集体低 12%，看着全不达标 —— 骂错了一整轮人。');
  cv.TextOut(10, 510, '③ 踢掉促销员临时工时，9 家达标、报表好看，可那是只算最忙时段算出来的，虚高 4%，不能对外报。');
  cv.TextOut(10, 528, '② 只算本店员工出勤工时：7 家达标、5 家真差。这份名单不漂亮，但是唯一能拿去开经营会的 —— 先认出该管谁。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaBulletForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d/12', [FOkCnt[FPlan]]);
  lblV2.Caption := Format('%.0f 元', [FAvg[FPlan]]);
  lblV3.Caption := ShortName(FPlan);
  if FOkCnt[FPlan] * 100.0 / NSHOP >= RATE_CAP then
    lblV4.Caption := Format('%.0f%% ✓', [FOkCnt[FPlan] * 100.0 / NSHOP])
  else
    lblV4.Caption := Format('%.0f%% ✗', [FOkCnt[FPlan] * 100.0 / NSHOP]);

  lblRule.Caption :=
    '子弹图怎么读：' + LineEnding +
    '· 一行一店，背景三段是「差 / 合格 / 优」；' + LineEnding +
    '· 黑粗条 = 这家店的实际人效；' + LineEnding +
    '· 红色竖线 = 公司目标，条过线才算达标；' + LineEnding +
    '· 蓝色三角 = 12 家平均，看清谁拖了后腿；' + LineEnding +
    '· 密度比柱状图高 3 倍，12 家店一屏读完；' + LineEnding +
    '· 但图形只能显示分母算对之后的结果 ——' + LineEnding +
    '  分母错了，图画得再漂亮也是冤案。';
end;

procedure TLayaBulletForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#shops,target,band_lo,band_hi');
    sl.Add(Format('%d,%.0f,%.0f,%.0f', [NSHOP, TARGET, BAND_LO, BAND_HI]));
    sl.Add('#shop,' + ShortName(0) + ',' + ShortName(1) + ',' + ShortName(2));
    for i := 0 to NSHOP - 1 do
      sl.Add(Format('%s,%.1f,%.1f,%.1f', [ShopName(i), FVal[0, i], FVal[1, i], FVal[2, i]]));
    sl.Add('#plan,ok_cnt,ok_pct,avg,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d,%.1f,%.1f,%d',
        [m + 1, FOkCnt[m], FOkCnt[m] * 100.0 / NSHOP, FAvg[m], Ord(OkPlan(m))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaBulletForm.SaveScreenshot;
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

procedure TLayaBulletForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaBulletForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaBulletForm.AttachService;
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

procedure TLayaBulletForm.AttachWork;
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

procedure TLayaBulletForm.AttachDone;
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

procedure TLayaBulletForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaBulletForm.btnAdviceClick(Sender: TObject);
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

  state :=
    'A convenience store chain measures people productivity as sales divided by scheduled labor ' +
    'hours, with a target of one hundred eighty CNY per labor hour. The general manager saw all ' +
    'twelve stores below target and scolded every store manager. The real problem is the ' +
    'denominator. Three flagship stores included the labor hours sent by headquarters as support ' +
    'work into their own denominator, which diluted their productivity by about twelve percent. ' +
    'A few other stores quietly removed the temporary hours of their promoters from the ' +
    'denominator, which inflated their productivity by about four percent. With the inflated ' +
    'denominator, all twelve stores fall below the target. With the correct denominator, only ' +
    'their own staff attendance hours, seven of twelve stores reach the target and five really ' +
    'fall short. With the promoter hours removed, nine of twelve reach the target and the report ' +
    'looks good, but that number only counts the busiest hours and cannot be reported externally. ' +
    'The chain requires that the denominator contain only the store own staff attendance hours, ' +
    'and that the on-target rate be at least seventy percent. ' +
    'Question: which labor hour definition should be used for the operating review?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the labor hour definition for the review.');
  LayaChoiceOption(FQuestions.O['act'], 'all',
    'Include headquarters support hours in each store denominator, under which all twelve stores ' +
    'fall below the target');
  LayaChoiceOption(FQuestions.O['act'], 'own',
    'Use only the store own staff attendance hours, under which seven of twelve stores reach the ' +
    'target and five genuinely fall short');
  LayaChoiceOption(FQuestions.O['act'], 'noloose',
    'Remove promoter temporary hours from the denominator, under which nine of twelve stores reach ' +
    'the target but the figure is inflated by four percent');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 达标 %d/12（%.0f%%）/ 判定 %d',
    [FKey, FOkCnt[mi], FOkCnt[mi] * 100.0 / NSHOP, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判口径…）';
  TLayaBusy.Show(Self, '正在判口径…', '子弹图 × 三种分母');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaBulletForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaBulletForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由运营总监最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaBulletForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaBulletForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 家门店 / 目标 %.0f 元每工时 / 分段 %.0f~%.0f',
          [NSHOP, TARGET, BAND_LO, BAND_HI]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 达标 %d/12（%.0f%%）/ 平均 %.1f / 判定 %d',
            [PlanName(m), FOkCnt[m], FOkCnt[m] * 100.0 / NSHOP, FAvg[m], Ord(OkPlan(m))]));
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

procedure TLayaBulletForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'own';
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
      LogLine(Format('start     : %s → 达标 %d/12 / 平均 %.0f',
        [PlanName(m), FOkCnt[m], FAvg[m]]));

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

procedure TLayaBulletForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaBulletForm.FormDestroy(Sender: TObject);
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

procedure TLayaBulletForm.LayoutAll;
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

procedure TLayaBulletForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
