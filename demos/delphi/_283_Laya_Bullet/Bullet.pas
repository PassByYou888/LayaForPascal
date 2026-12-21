unit Bullet;
// ============================================================================
//  _283_Laya_Bullet - 12 家门店人效不达标，其实是工时记错了
//
//  痛点：连锁便利店用「销售额 ÷ 排班工时」看人效，目标 180 元/工时。总经理看到
//  12 家全是红字，把店长叫来骂了一轮。可问题不在人 —— 3 家旗舰店把总部派来的
//  支援工时也算进了自己店的分母，人效被无端稀释 12%；另有几家店为了报表好看，
//  把促销员临时工时踢出了分母，虚高 4%。三种口径，三份完全不同的名单。
//
//  子弹图（Bullet Chart）专门治这个：一行一店，背景三段表示「差 / 合格 / 优」，
//  中间黑粗条是实际值，竖线是目标，一眼看出「差多少、差在哪个区间」。
//  比一堆柱状图密度高得多 —— 12 家店塞进一屏还能读出名字。
//
//  结论：口径没对齐之前，任何排名都是冤案。先把分母定义清楚，再谈谁该被管。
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
  NSHOP = 12;
  NPLAN = 3;

  GX0 = 136; GX1 = 578;
  GY0 = 94;  ROWH = 25;

  VMIN = 0.0; VMAX = 240.0;
  TARGET = 180.0;          // 目标人效（元/工时）
  BAND_LO = 150.0;         // 差 / 合格 分界
  BAND_HI = 210.0;         // 合格 / 优 分界

  RATE_CAP = 70.0;         // 达标率下限（%）

type
  TLayaBulletForm = class(TForm)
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

    FVal: array[0..NPLAN-1, 0..NSHOP-1] of Double;   // 三档口径下的 12 家人效
    FOkCnt: array[0..NPLAN-1] of Integer;
    FAvg: array[0..NPLAN-1] of Double;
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
    function  ShopName(const i: Integer): string;
    function  XOf(const v: Double): Integer;
    procedure Render;
    procedure DrawBands(const cv: TCanvas);
    procedure DrawRows(const cv: TCanvas);
    procedure DrawAxis(const cv: TCanvas);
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
  LayaBulletForm: TLayaBulletForm;

implementation

{$R *.dfm}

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
  // ② 正确口径：只算本店员工出勤工时
  for i := 0 to NSHOP - 1 do
    FVal[1, i] := BASE[i];
  // ① 含总部支援工时：分母虚增约 12% → 人效 = 基数 × 0.88
  for i := 0 to NSHOP - 1 do
    FVal[0, i] := BASE[i] * 0.88;
  // ③ 剔掉促销员临时工时：分母虚减约 4% → 人效 = 基数 × 1.04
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
  // 判据：分母只能含本店员工实际出勤工时（口径合规即可 —— 业绩好不好是另一件事）
  Result := (m = 1);
end;

procedure TLayaBulletForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  达标 %d/12 家  ·  平均 %.0f 元/工时',
    [ShortName(FPlan), FOkCnt[FPlan], FAvg[FPlan]]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, '子弹图：背景三段 = 差(<150) / 合格(150~210) / 优(>210)，黑粗条 = 实际人效，红色竖线 = 目标 180 元/工时。');

  DrawBands(cv);
  DrawAxis(cv);
  DrawRows(cv);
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

procedure TLayaBulletForm.DrawBands(const cv: TCanvas);
var
  i, y0, y1: Integer;
begin
  for i := 0 to NSHOP - 1 do
    begin
      y0 := GY0 + i * ROWH;
      y1 := y0 + 18;
      // 差
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(240, 240, 242);
      cv.Pen.Color := RGB(240, 240, 242);
      cv.Rectangle(XOf(VMIN), y0, XOf(BAND_LO), y1);
      // 合格
      cv.Brush.Color := RGB(224, 229, 236);
      cv.Pen.Color := RGB(224, 229, 236);
      cv.Rectangle(XOf(BAND_LO), y0, XOf(BAND_HI), y1);
      // 优
      cv.Brush.Color := RGB(205, 214, 226);
      cv.Pen.Color := RGB(205, 214, 226);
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
  cv.Font.Color := RGB(150, 154, 162);
  cv.Brush.Style := bsClear;
  for v := 0 to 4 do
    begin
      cv.TextOut(XOf(v * 60) - 8, GY0 + NSHOP * ROWH + 2, Format('%d', [v * 60]));
      cv.Pen.Color := RGB(232, 234, 238);
      cv.MoveTo(XOf(v * 60), GY0);
      cv.LineTo(XOf(v * 60), GY0 + NSHOP * ROWH);
    end;
  cv.TextOut(GX1 - 40, GY0 + NSHOP * ROWH + 14, '元/工时');

  // 目标线
  cv.Pen.Color := RGB(196, 62, 58);
  cv.Pen.Width := 2;
  cv.MoveTo(XOf(TARGET), GY0 - 4);
  cv.LineTo(XOf(TARGET), GY0 + NSHOP * ROWH);
  cv.Pen.Width := 1;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(196, 62, 58);
  cv.TextOut(XOf(TARGET) - 52, GY0 - 22, '目标 180');
  cv.Font.Style := [];
end;

procedure TLayaBulletForm.DrawRows(const cv: TCanvas);
var
  i, y0, x, xv: Integer;
  v: Double;
  hit: Boolean;
begin
  for i := 0 to NSHOP - 1 do
    begin
      v := FVal[FPlan, i];
      y0 := GY0 + i * ROWH;
      hit := v >= TARGET;

      // 店名
      cv.Font.Size := 8;
      cv.Font.Color := RGB(64, 68, 76);
      cv.Brush.Style := bsClear;
      cv.TextOut(10, y0 + 2, Format('%0.2d', [i + 1]) + ' ' + ShopName(i));

      // 实际值粗条
      xv := XOf(v);
      cv.Brush.Style := bsSolid;
      if hit then cv.Brush.Color := RGB(44, 112, 88)
      else cv.Brush.Color := RGB(52, 56, 66);
      cv.Pen.Color := cv.Brush.Color;
      cv.Rectangle(GX0, y0 + 5, xv, y0 + 13);

      // 条端竖帽
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.MoveTo(xv, y0 + 4);
      cv.LineTo(xv, y0 + 14);
      cv.Pen.Width := 1;

      // 数值
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      if hit then cv.Font.Color := RGB(38, 104, 80)
      else cv.Font.Color := RGB(176, 68, 60);
      cv.TextOut(GX1 + 6, y0 + 2, Format('%.0f', [v]));
      cv.Font.Style := [];
      cv.Brush.Style := bsClear;
    end;

  // 平均标记：只在上方画一个小三角，避免与目标红线混淆
  x := XOf(FAvg[FPlan]);
  cv.Pen.Color := RGB(96, 132, 190);
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(96, 132, 190);
  cv.Polygon([Point(x - 4, GY0 - 10), Point(x + 4, GY0 - 10), Point(x, GY0 - 3)]);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(88, 120, 172);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, GY0 + NSHOP * ROWH + 26,
    '三种工时口径（判据：分母只含本店员工出勤工时 —— 口径对了，才谈得上业绩）');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := GY0 + NSHOP * ROWH + 42 + m * 17;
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

      if FOkCnt[m] * 100.0 / NSHOP >= RATE_CAP then cv.Font.Color := RGB(52, 128, 92)
      else cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(310, y0, Format('达标 %d/12（%.0f%%）', [FOkCnt[m], FOkCnt[m] * 100.0 / NSHOP]));

      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(430, y0, Format('平均 %.0f', [FAvg[m]]));

      cv.Font.Style := [fsBold];
      if ok then
        begin
          cv.Font.Color := RGB(46, 122, 86);
          s := '可用';
        end
      else if m = 0 then
        begin
          cv.Font.Color := RGB(186, 74, 66);
          s := '全员被冤枉';
        end
      else
        begin
          cv.Font.Color := RGB(186, 120, 60);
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
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 492, '结论：① 把总部支援工时算进自家分母，12 家人效集体低 12%，看着全不达标 —— 骂错了一整轮人。');
  cv.TextOut(10, 510, '③ 踢掉促销员临时工时，9 家达标、报表好看，可那是只算最忙时段算出来的，虚高 4%，不能对外报。');
  cv.TextOut(10, 528, '② 只算本店员工出勤工时：7 家达标、5 家真差。这份名单不漂亮，但是唯一能拿去开经营会的 —— 先认出该管谁。');
end;

procedure TLayaBulletForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d/12', [FOkCnt[FPlan]]);
  lblV2.Caption := Format('%.0f 元', [FAvg[FPlan]]);
  lblV3.Caption := ShortName(FPlan);
  if FOkCnt[FPlan] * 100.0 / NSHOP >= RATE_CAP then
    lblV4.Caption := Format('%.0f%% ✓', [FOkCnt[FPlan] * 100.0 / NSHOP])
  else
    lblV4.Caption := Format('%.0f%% ✗', [FOkCnt[FPlan] * 100.0 / NSHOP]);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaBulletForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 1;
  if FKey = 'all' then mi := 0
  else if FKey = 'noloose' then mi := 2;
  LogLine(Format('advice    : 本机 %s → 达标 %d/12（%.0f%%）/ 判定 %d',
    [FKey, FOkCnt[mi], FOkCnt[mi] * 100.0 / NSHOP, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判口径…）';
  TLayaBusy.Show(Self, '正在判口径…', '子弹图 × 三种分母');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由运营总监最后定';

  mi := 1;
  if FKey = 'all' then mi := 0
  else if FKey = 'noloose' then mi := 2;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaBulletForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaBulletForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'own';

  Caption := '12 家门店人效不达标，其实是工时记错了（VCL）';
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
    LogLine(Format('start     : %s → 达标 %d/12 / 平均 %.0f',
      [PlanName(m), FOkCnt[m], FAvg[m]]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBulletForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaBulletForm.FormDestroy(Sender: TObject);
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

procedure TLayaBulletForm.BuildUi;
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
      Caption := '12 家门店人效不达标，其实是工时记错了';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：连锁便利店用「销售额 ÷ 排班工时」看人效，目标 180 元/工时。总经理看到 12 家全是红字，把店长挨个骂了一轮。' +
        '可问题不在人 —— 3 家旗舰店把总部派来的支援工时算进了自家分母，人效被稀释 12%；几家店又把促销员临时工时踢出分母，虚高 4%。' +
        '同一批人，三种口径，三份完全不同的名单。子弹图一行一店，把「差多少、差在哪个区间」压进一屏。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该用哪个口径 ③【换方案】看三种分母下 12 家店的名单怎么变';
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
      Caption := '子弹图：12 家门店 × 三种工时口径 / 目标线 + 分段带 + 平均线';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '达标门店'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '平均人效'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前口径'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 76; Caption := '达标率'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：该用哪个口径'; OnClick := btnAdviceClick;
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
        '子弹图怎么读：' + sLineBreak +
        '· 一行一店，背景三段是「差 / 合格 / 优」；' + sLineBreak +
        '· 黑粗条 = 这家店的实际人效；' + sLineBreak +
        '· 红色竖线 = 公司目标，条过线才算达标；' + sLineBreak +
        '· 蓝色虚线 = 12 家平均，看清谁拖了后腿；' + sLineBreak +
        '· 密度比柱状图高 3 倍，12 家店一屏读完；' + sLineBreak +
        '· 但图形只能显示分母算对之后的结果 ——' + sLineBreak +
        '  分母错了，图画得再漂亮也是冤案。';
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

procedure TLayaBulletForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaBulletForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
