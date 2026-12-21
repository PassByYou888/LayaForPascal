unit Beeswarm;
// ============================================================================
//  _286_Laya_Beeswarm - 客服说平均响应 5.1 分钟，其实 8% 的工单等了半小时以上
//
//  痛点：客服中心周报写「平均响应 5.1 分钟，达标（≤6 分钟）」，管理层看着挺好。
//  可蜂群图把 12000 条工单一条一条铺开，真相是两个互不相干的群体：
//  77% 的工单在 3 分钟内被自助或快捷话术解决，剩下 8% 卡在人工转接排队上，
//  一等就是半个多小时。平均值是这两个群体被搅碎后的产物 —— 它既不代表快的
//  那一群，也不代表慢的那一群，只代表「一个谁都不属于的中位数幻觉」。
//
//  蜂群图（Beeswarm）用横轴表示数值、纵轴用密度堆叠错开重叠点，一屏之内同时
//  呈现「分布形状 + 每个个体的位置」。双峰、长尾、离群点全都藏不住，
//  这是均值、中位数、P95 任何一个单值指标都做不到的。
//
//  结论：客户体验是被最慢的那 8% 定义的，不是被平均值定义的。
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
  NBIN = 7;

  GX0 = 90; GX1 = 590;
  GCY = 222;           // 蜂群中心线
  GTOP = 92;           // 绘图区上边界
  GBOT = 344;          // 绘图区下边界

  TICKET = 12000;
  XLOGMAX = 1.591;     // log10(1+39)

  AVG_T = 5.1;
  P95_T = 37.5;
  SLOW_T = 30.0;       // 慢单警戒线（分钟）
  SLOW_PCT = 8.0;

  AVG_CAP = 6.0;       // 均值考核线
  P95_CAP = 10.0;      // P95 考核线

type
  TLayaBeeswarmForm = class(TForm)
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

    FBinPct: array[0..NBIN-1] of Double;
    FBinVal: array[0..NBIN-1] of Double;
    FBinCnt: array[0..NBIN-1] of Integer;
    FBinDraw: array[0..NBIN-1] of Integer;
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
    function  XOf(const t: Double): Integer;
    procedure Render;
    procedure DrawSwarm(const cv: TCanvas);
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
  LayaBeeswarmForm: TLayaBeeswarmForm;

implementation

{$R *.dfm}

function TLayaBeeswarmForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 只看 P95（37.5 分钟）';
    2: Result := '③ 看全分布：双峰 + 长尾占比';
  else
    Result := '① 只看平均值（5.1 分钟，达标）';
  end;
end;

function TLayaBeeswarmForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② P95 口径';
    2: Result := '③ 全分布口径';
  else
    Result := '① 均值口径';
  end;
end;

function TLayaBeeswarmForm.XOf(const t: Double): Integer;
var
  lg, tv: Double;
begin
  tv := t;
  if tv <= 0 then tv := 0.1;
  lg := Log10(1.0 + tv);
  if lg > XLOGMAX then lg := XLOGMAX;
  Result := GX0 + Round(lg / XLOGMAX * (GX1 - GX0));
end;

procedure TLayaBeeswarmForm.ComputeAll;
var
  i: Integer;
begin
  // 七个分段的占比与代表值（合计 100%）
  FBinPct[0] := 0.25; FBinVal[0] := 0.5;
  FBinPct[1] := 0.30; FBinVal[1] := 1.5;
  FBinPct[2] := 0.22; FBinVal[2] := 2.5;
  FBinPct[3] := 0.10; FBinVal[3] := 4.0;
  FBinPct[4] := 0.03; FBinVal[4] := 7.0;
  FBinPct[5] := 0.02; FBinVal[5] := 18.0;
  FBinPct[6] := 0.08; FBinVal[6] := 38.0;

  for i := 0 to NBIN - 1 do
    begin
      FBinCnt[i] := Round(TICKET * FBinPct[i]);
      FBinDraw[i] := FBinCnt[i] div 75;
      if FBinDraw[i] > 32 then FBinDraw[i] := 32;
      if FBinDraw[i] < 5 then FBinDraw[i] := 5;
    end;

  FPlan := 1;
end;

procedure TLayaBeeswarmForm.PickLocal;
begin
  FKey := 'dist';
end;

function TLayaBeeswarmForm.OkPlan(const m: Integer): Boolean;
begin
  // 汇报口径必须同时给出 P95 与超阈值长尾占比 —— 只有全分布口径能做到
  Result := (m = 2);
end;

procedure TLayaBeeswarmForm.Render;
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
  cv.TextOut(10, 6, Format('%s  ·  均值 %.1f 分 / P95 %.1f 分 / 慢单 %.1f%%',
    [ShortName(FPlan), AVG_T, P95_T, SLOW_PCT]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 28, '蜂群图：一个点代表一批工单（合计 12000 单）。横轴是响应时长（对数），纵轴按密度堆叠错开。');
  cv.TextOut(10, 42, '左峰一大团是自助应答与快捷话术，右尾一小撮是转人工排队 —— 平均值把这两群搅成了一个谁都不属于的数字。');

  DrawAxis(cv);
  DrawSwarm(cv);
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

procedure TLayaBeeswarmForm.DrawSwarm(const cv: TCanvas);
var
  i, k, n, x, y, ofs: Integer;
  c: TColor;
  jit: Double;
  s: string;
begin
  // ---- 上图例：七个分段归四类 ----
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Brush.Style := bsSolid;

  cv.Brush.Color := RGB(72, 116, 188);
  cv.Ellipse(10, 61, 17, 68);
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(56, 60, 70);
  cv.TextOut(20, 58, '≤3 分 77%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(52, 148, 104);
  cv.Ellipse(84, 61, 91, 68);
  cv.Brush.Style := bsClear;
  cv.TextOut(94, 58, '4–7 分 13%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(214, 148, 60);
  cv.Ellipse(164, 61, 171, 68);
  cv.Brush.Style := bsClear;
  cv.TextOut(174, 58, '18 分 2%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(196, 72, 64);
  cv.Ellipse(230, 61, 237, 68);
  cv.Brush.Style := bsClear;
  cv.TextOut(240, 58, '38 分 8%（转人工）');

  // ---- 三条参考线（贯穿绘图区）----
  cv.Pen.Color := RGB(96, 132, 190);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  cv.MoveTo(XOf(AVG_T), GTOP);
  cv.LineTo(XOf(AVG_T), GBOT);
  cv.Pen.Style := psSolid;

  cv.Pen.Color := RGB(214, 148, 60);
  cv.Pen.Style := psDash;
  cv.MoveTo(XOf(SLOW_T), GTOP);
  cv.LineTo(XOf(SLOW_T), GBOT);
  cv.Pen.Style := psSolid;

  cv.Pen.Color := RGB(196, 72, 64);
  cv.Pen.Width := 2;
  cv.MoveTo(XOf(P95_T), GTOP);
  cv.LineTo(XOf(P95_T), GBOT);
  cv.Pen.Width := 1;

  // 线名挂在线上方，互不错行
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(80, 116, 176);
  cv.TextOut(XOf(AVG_T) + 4, GTOP + 2, Format('均值 %.1f 分', [AVG_T]));

  cv.Font.Color := RGB(196, 130, 44);
  s := '30 分钟警戒';
  cv.TextOut(552 - cv.TextWidth(s), GTOP + 2, s);

  cv.Font.Color := RGB(186, 62, 56);
  s := Format('P95 %.1f 分', [P95_T]);
  cv.TextOut(588 - cv.TextWidth(s), GBOT - 12, s);

  // ---- 蜂群点 ----
  for i := 0 to NBIN - 1 do
    begin
      n := FBinDraw[i];
      x := XOf(FBinVal[i]);

      if i <= 2 then c := RGB(72, 116, 188)
      else if i <= 4 then c := RGB(52, 148, 104)
      else if i = 5 then c := RGB(214, 148, 60)
      else c := RGB(196, 72, 64);

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := c;
      cv.Pen.Color := c;

      for k := 0 to n - 1 do
        begin
          jit := Sin((k + 1) * 12.9898 + i * 78.233) * 9.0;
          y := GCY + Round((k - (n - 1) / 2.0) * 6.2);
          ofs := x + Round(jit);
          cv.Ellipse(ofs - 3, y - 3, ofs + 3, y + 3);
        end;
    end;
  cv.Brush.Style := bsClear;

  // ---- 注释 ----
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(60, 100, 168);
  cv.TextOut(96, 106, '77% 在三分钟内解决');

  cv.Font.Color := RGB(186, 62, 56);
  s := Format('%d 单转人工，%.1f%%', [Round(TICKET * SLOW_PCT / 100), SLOW_PCT]);
  cv.TextOut(566 - cv.TextWidth(s), 306, s);
end;

procedure TLayaBeeswarmForm.DrawAxis(const cv: TCanvas);
const
  TICKS: array[0..5] of Double = (1, 2, 3, 5, 10, 20);
var
  i: Integer;
  s: string;
begin
  cv.Brush.Style := bsClear;
  cv.Pen.Width := 1;
  for i := 0 to 5 do
    begin
      cv.Pen.Color := RGB(240, 242, 246);
      cv.MoveTo(XOf(TICKS[i]), GTOP);
      cv.LineTo(XOf(TICKS[i]), GBOT);
    end;

  cv.Pen.Color := RGB(206, 210, 218);
  cv.MoveTo(GX0, GBOT + 8);
  cv.LineTo(GX1, GBOT + 8);

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(146, 150, 158);
  for i := 0 to 5 do
    begin
      s := Format('%.0f', [TICKS[i]]);
      cv.TextOut(XOf(TICKS[i]) - cv.TextWidth(s) div 2, GBOT + 12, s);
    end;

  s := '响应时长（分钟，对数轴）';
  cv.TextOut(GX1 - cv.TextWidth(s), GBOT + 26, s);
end;

procedure TLayaBeeswarmForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s, v: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 384, '三种汇报口径（判据：必须同时给出 P95 与超 30 分钟长尾占比）');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 404 + m * 19;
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

      case m of
        0: v := '4.5 万工时都白算';
        1: v := '知道慢，不知慢在哪群';
      else
        v := '双峰 + 8.0% 长尾';
      end;
      if m = 0 then cv.Font.Color := RGB(186, 74, 66)
      else if m = 1 then cv.Font.Color := RGB(186, 120, 60)
      else cv.Font.Color := RGB(52, 128, 92);
      cv.TextOut(330, y0, v);

      cv.Font.Style := [fsBold];
      if ok then begin cv.Font.Color := RGB(46, 122, 86); s := '能拿去开会'; end
      else if m = 0 then begin cv.Font.Color := RGB(186, 74, 66); s := '平均值幻觉'; end
      else begin cv.Font.Color := RGB(186, 120, 60); s := '只说一半'; end;
      cv.TextOut(470, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaBeeswarmForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 466, '① 均值 5.1 分比 6 分考核线还低，报表一片绿 —— 可它既不代表 77% 的两分钟，也不代表 8% 的四十分钟。');
  cv.TextOut(10, 484, '② P95 只说「5% 的工单超过 37.5 分」，方向对了，但看不出慢的那群是密集卡在一点，还是均匀拖尾。');
  cv.TextOut(10, 502, '③ 蜂群图把两群分开了：左边一大团自助应答，右边一小撮转人工。要改的是右边这撮的排队规则。');
end;

procedure TLayaBeeswarmForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f 分', [AVG_T]);
  lblV2.Caption := Format('%.1f 分', [P95_T]);
  lblV3.Caption := Format('%.1f%%', [SLOW_PCT]);
  lblV4.Caption := ShortName(FPlan);
end;

procedure TLayaBeeswarmForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#tickets,avg,p95,slow_pct,avg_cap,p95_cap');
    sl.Add(Format('%d,%.1f,%.1f,%.1f,%.1f,%.1f', [TICKET, AVG_T, P95_T, SLOW_PCT, AVG_CAP, P95_CAP]));
    sl.Add('#bin,minutes,share,cnt');
    for i := 0 to NBIN - 1 do
      sl.Add(Format('%d,%.1f,%.3f,%d', [i + 1, FBinVal[i], FBinPct[i], FBinCnt[i]]));
    sl.Add('#plan,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d', [m + 1, Ord(OkPlan(m))]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaBeeswarmForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaBeeswarmForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 张工单 / 均值 %.1f / P95 %.1f / 超 %.0f 分钟 %.1f%%',
          [TICKET, AVG_T, P95_T, SLOW_T, SLOW_PCT]));
        for i := 0 to NBIN - 1 do
          LogLine(Format('selftest  : 分段 %d 代表 %.1f 分钟 占 %.0f%% = %d 单',
            [i + 1, FBinVal[i], FBinPct[i] * 100, FBinCnt[i]]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));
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

procedure TLayaBeeswarmForm.AttachService;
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

procedure TLayaBeeswarmForm.AttachWork;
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

procedure TLayaBeeswarmForm.AttachDone;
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

procedure TLayaBeeswarmForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaBeeswarmForm.btnAdviceClick(Sender: TObject);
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
    'A customer service center reports an average first response time of five point one minutes, ' +
    'which meets the six minute target, and management is satisfied. But when the twelve thousand ' +
    'tickets are laid out one by one as a beeswarm chart, the truth is two unrelated populations. ' +
    'Seventy seven percent of tickets are resolved within three minutes by self service or quick ' +
    'canned replies. Another eight percent get stuck in the manual handover queue and wait more ' +
    'than thirty minutes, with the ninety fifth percentile at thirty seven point five minutes. The ' +
    'average is what is left after these two populations are blended together, so it represents ' +
    'neither the fast group nor the slow group. Looking only at the ninety fifth percentile tells ' +
    'you that five percent of tickets exceed thirty seven minutes, which points in the right ' +
    'direction, but it cannot tell you whether the slow tail is a dense cluster stuck at one point ' +
    'or a uniform smear. The service center requires the reporting metric to include both the ' +
    'ninety fifth percentile and the share of tickets over thirty minutes. ' +
    'Question: which reporting basis should be used?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the reporting basis for response time.');
  LayaChoiceOption(FQuestions.O['act'], 'avg',
    'Report the average of five point one minutes, which meets the six minute target');
  LayaChoiceOption(FQuestions.O['act'], 'p95',
    'Report only the ninety fifth percentile of thirty seven point five minutes');
  LayaChoiceOption(FQuestions.O['act'], 'dist',
    'Report the whole distribution, the bimodal shape and the eight percent tail over thirty minutes');

  mi := 2;
  if FKey = 'avg' then mi := 0
  else if FKey = 'p95' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判口径…）';
  TLayaBusy.Show(Self, '正在判口径…', '蜂群图 × 三种指标');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaBeeswarmForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaBeeswarmForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由客服总监最后定';

  mi := 2;
  if FKey = 'avg' then mi := 0
  else if FKey = 'p95' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaBeeswarmForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaBeeswarmForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'dist';

  Caption := '客服说平均响应 5.1 分钟，其实 8% 的工单等了半小时以上（VCL）';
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
    LogLine(Format('start     : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBeeswarmForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaBeeswarmForm.FormDestroy(Sender: TObject);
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

procedure TLayaBeeswarmForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 120;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '客服说平均响应 5.1 分钟，其实 8% 的工单等了半小时以上';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：客服周报写「平均响应 5.1 分钟，达标（≤6 分钟）」，管理层看着挺好。蜂群图把 12000 张工单一条条铺开，真相是两个互不相干的群体：' +
        '77% 在 3 分钟内被自助或快捷话术解决，另一撮 8% 卡在人工转接排队上，一等半个多小时。平均值是这两群被搅碎后的产物 —— ' +
        '它既不代表快的那群，也不代表慢的那群。客户体验是被最慢的 8% 定义的。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该用哪个指标汇报 ③【换方案】看均值口径怎么把长尾藏起来';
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
      Parent := Self; Left := 10; Top := 120; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '蜂群图：12000 张工单的响应时长分布 / 双峰 + 长尾 + 均值线与 P95 线';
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
      Parent := Self; Left := 738; Top := 120; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '平均响应'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 130; Top := 8; Caption := 'P95'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 130; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 218; Top := 8; Caption := '超 30 分钟'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 218; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前口径'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：用哪个指标'; OnClick := btnAdviceClick;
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
        '蜂群图怎么读：' + sLineBreak +
        '· 一个点（或一小簇）= 一批工单；' + sLineBreak +
        '· 横轴是响应时长，这里用对数轴，否则前 3 分钟会挤成一坨；' + sLineBreak +
        '· 纵轴不是第二个变量，只是把重叠的点错开，让密度看得见；' + sLineBreak +
        '· 形状比数字重要：单峰 = 同质，双峰 = 两个流程混在一起；' + sLineBreak +
        '· 均值只对单峰有意义；双峰下均值落在谷底，' + sLineBreak +
        '  而谷底恰恰是几乎没人停留的地方。';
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

procedure TLayaBeeswarmForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaBeeswarmForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
