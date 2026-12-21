unit _286_Laya_Beeswarm_LCL_Frm;
// ============================================================================
//  _286_Laya_Beeswarm - the average first response is 5.1 minutes, yet 8% of
//                       tickets waited over half an hour
//
//  The weekly report says average first response 5.1 minutes, within the six
//  minute target, and management is satisfied. Lay the 12000 tickets out one by
//  one as a beeswarm and the truth is two unrelated populations: 77% resolved
//  within three minutes by self service or canned replies, and 8% stuck in the
//  manual handover queue for over half an hour. The average is what is left once
//  those two groups are blended - it represents neither the fast group nor the
//  slow one.
//
//  A beeswarm puts the value on the horizontal axis and stacks overlapping
//  points vertically by density, so the shape of the distribution and the
//  position of every individual appear on one screen. Bimodality, long tails and
//  outliers cannot hide, which no single number such as mean, median or P95 can
//  do.
//
//  Port notes: RGB() -> MakeRGB(); Log10 comes from Math; canvas TextWidth is
//  used for right aligned labels exactly as in the original; header height 120
//  is preserved so the layout offset matches.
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
  NBIN = 7;

  GX0 = 90; GX1 = 590;
  GCY = 222;           // swarm centre line
  GTOP = 92;           // plot top edge
  GBOT = 344;          // plot bottom edge

  TICKET = 12000;
  XLOGMAX = 1.591;     // log10(1+39)

  AVG_T = 5.1;
  P95_T = 37.5;
  SLOW_T = 30.0;       // slow ticket warning line, minutes
  SLOW_PCT = 8.0;

  AVG_CAP = 6.0;       // average pass line
  P95_CAP = 10.0;      // P95 pass line

type
  TLayaBeeswarmForm = class(TForm)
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

    FBinPct: array[0..NBIN-1] of Double;
    FBinVal: array[0..NBIN-1] of Double;
    FBinCnt: array[0..NBIN-1] of Integer;
    FBinDraw: array[0..NBIN-1] of Integer;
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
    function  XOf(const t: Double): Integer;
    procedure Render;
    procedure DrawSwarm(const cv: TCanvas);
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
  LayaBeeswarmForm: TLayaBeeswarmForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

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

function TLayaBeeswarmForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'p95';
    2: Result := 'dist';
  else
    Result := 'avg';
  end;
end;

function TLayaBeeswarmForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'avg' then Result := 0
  else if k = 'p95' then Result := 1
  else Result := 2;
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
  // seven segments, shares add up to 100%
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
  // the report must carry both P95 and the share over thirty minutes, which
  // only the whole distribution basis does
  Result := (m = 2);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaBeeswarmForm.Render;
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
  cv.TextOut(10, 6, Format('%s  ·  均值 %.1f 分 / P95 %.1f 分 / 慢单 %.1f%%',
    [ShortName(FPlan), AVG_T, P95_T, SLOW_PCT]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 28, '蜂群图：一个点代表一批工单（合计 12000 单）。横轴是响应时长（对数），纵轴按密度堆叠错开。');
  cv.TextOut(10, 42, '左峰一大团是自助应答与快捷话术，右尾一小撮是转人工排队 —— 平均值把这两群搅成了一个谁都不属于的数字。');

  FStage := 'axis';
  DrawAxis(cv);
  FStage := 'swarm';
  DrawSwarm(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaBeeswarmForm.DrawSwarm(const cv: TCanvas);
var
  i, k, n, x, y, ofs: Integer;
  c: TColor;
  jit: Double;
  s: string;
begin
  // legend: seven segments folded into four families
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Brush.Style := bsSolid;

  cv.Brush.Color := MakeRGB(72, 116, 188);
  cv.Ellipse(10, 61, 17, 68);
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(56, 60, 70);
  cv.TextOut(20, 58, '≤3 分 77%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(52, 148, 104);
  cv.Ellipse(84, 61, 91, 68);
  cv.Brush.Style := bsClear;
  cv.TextOut(94, 58, '4–7 分 13%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(214, 148, 60);
  cv.Ellipse(164, 61, 171, 68);
  cv.Brush.Style := bsClear;
  cv.TextOut(174, 58, '18 分 2%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(196, 72, 64);
  cv.Ellipse(230, 61, 237, 68);
  cv.Brush.Style := bsClear;
  cv.TextOut(240, 58, '38 分 8%（转人工）');

  // three reference lines across the plot
  cv.Pen.Color := MakeRGB(96, 132, 190);
  cv.Pen.Width := 1;
  cv.Pen.Style := psDash;
  cv.MoveTo(XOf(AVG_T), GTOP);
  cv.LineTo(XOf(AVG_T), GBOT);
  cv.Pen.Style := psSolid;

  cv.Pen.Color := MakeRGB(214, 148, 60);
  cv.Pen.Style := psDash;
  cv.MoveTo(XOf(SLOW_T), GTOP);
  cv.LineTo(XOf(SLOW_T), GBOT);
  cv.Pen.Style := psSolid;

  cv.Pen.Color := MakeRGB(196, 72, 64);
  cv.Pen.Width := 2;
  cv.MoveTo(XOf(P95_T), GTOP);
  cv.LineTo(XOf(P95_T), GBOT);
  cv.Pen.Width := 1;

  // line names hang above the lines, each on its own row
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(80, 116, 176);
  cv.TextOut(XOf(AVG_T) + 4, GTOP + 2, Format('均值 %.1f 分', [AVG_T]));

  cv.Font.Color := MakeRGB(196, 130, 44);
  s := '30 分钟警戒';
  cv.TextOut(552 - cv.TextWidth(s), GTOP + 2, s);

  cv.Font.Color := MakeRGB(186, 62, 56);
  s := Format('P95 %.1f 分', [P95_T]);
  cv.TextOut(588 - cv.TextWidth(s), GBOT - 12, s);

  // swarm dots
  for i := 0 to NBIN - 1 do
    begin
      n := FBinDraw[i];
      x := XOf(FBinVal[i]);

      if i <= 2 then c := MakeRGB(72, 116, 188)
      else if i <= 4 then c := MakeRGB(52, 148, 104)
      else if i = 5 then c := MakeRGB(214, 148, 60)
      else c := MakeRGB(196, 72, 64);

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

  // annotations
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(60, 100, 168);
  cv.TextOut(96, 106, '77% 在三分钟内解决');

  cv.Font.Color := MakeRGB(186, 62, 56);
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
      cv.Pen.Color := MakeRGB(240, 242, 246);
      cv.MoveTo(XOf(TICKS[i]), GTOP);
      cv.LineTo(XOf(TICKS[i]), GBOT);
    end;

  cv.Pen.Color := MakeRGB(206, 210, 218);
  cv.MoveTo(GX0, GBOT + 8);
  cv.LineTo(GX1, GBOT + 8);

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(146, 150, 158);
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
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 384, '三种汇报口径（判据：必须同时给出 P95 与超 30 分钟长尾占比）');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 404 + m * 19;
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

      case m of
        0: v := '4.5 万工时都白算';
        1: v := '知道慢，不知慢在哪群';
      else
        v := '双峰 + 8.0% 长尾';
      end;
      if m = 0 then cv.Font.Color := MakeRGB(186, 74, 66)
      else if m = 1 then cv.Font.Color := MakeRGB(186, 120, 60)
      else cv.Font.Color := MakeRGB(52, 128, 92);
      cv.TextOut(330, y0, v);

      cv.Font.Style := [fsBold];
      if ok then begin cv.Font.Color := MakeRGB(46, 122, 86); s := '能拿去开会'; end
      else if m = 0 then begin cv.Font.Color := MakeRGB(186, 74, 66); s := '平均值幻觉'; end
      else begin cv.Font.Color := MakeRGB(186, 120, 60); s := '只说一半'; end;
      cv.TextOut(470, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaBeeswarmForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 466, '① 均值 5.1 分比 6 分考核线还低，报表一片绿 —— 可它既不代表 77% 的两分钟，也不代表 8% 的四十分钟。');
  cv.TextOut(10, 484, '② P95 只说「5% 的工单超过 37.5 分」，方向对了，但看不出慢的那群是密集卡在一点，还是均匀拖尾。');
  cv.TextOut(10, 502, '③ 蜂群图把两群分开了：左边一大团自助应答，右边一小撮转人工。要改的是右边这撮的排队规则。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaBeeswarmForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f 分', [AVG_T]);
  lblV2.Caption := Format('%.1f 分', [P95_T]);
  lblV3.Caption := Format('%.1f%%', [SLOW_PCT]);
  lblV4.Caption := ShortName(FPlan);

  lblRule.Caption :=
    '蜂群图怎么读：' + LineEnding +
    '· 一个点（或一小簇）= 一批工单；' + LineEnding +
    '· 横轴是响应时长，这里用对数轴，否则前 3 分钟会挤成一坨；' + LineEnding +
    '· 纵轴不是第二个变量，只是把重叠的点错开，让密度看得见；' + LineEnding +
    '· 形状比数字重要：单峰 = 同质，双峰 = 两个流程混在一起；' + LineEnding +
    '· 均值只对单峰有意义；双峰下均值落在谷底，' + LineEnding +
    '  而谷底恰恰是几乎没人停留的地方。';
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaBeeswarmForm.SaveScreenshot;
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

procedure TLayaBeeswarmForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaBeeswarmForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判口径…）';
  TLayaBusy.Show(Self, '正在判口径…', '蜂群图 × 三种指标');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      '本机：' + FKey + LineEnding + '不一致 —— 由客服总监最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaBeeswarmForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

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

procedure TLayaBeeswarmForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'dist';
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
      LogLine(Format('start     : %s → 判定 %d', [PlanName(m), Ord(OkPlan(m))]));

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

procedure TLayaBeeswarmForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaBeeswarmForm.FormDestroy(Sender: TObject);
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

procedure TLayaBeeswarmForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 120;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaBeeswarmForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
