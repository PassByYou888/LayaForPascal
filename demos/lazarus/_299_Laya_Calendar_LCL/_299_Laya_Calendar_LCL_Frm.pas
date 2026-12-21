unit _299_Laya_Calendar_LCL_Frm;
// ============================================================================
//  _299_Laya_Calendar - the monthly energy report cannot see the Sunday leak
//
//  A compressor station is billed on specific power, kWh per Nm3, one figure a
//  month, twelve a year. July and August look high and everyone agrees it is the
//  heat. The two real openings are hidden in the calendar: every Sunday output
//  falls to thirty percent while the leakage flow stays constant, so the ratio,
//  which has that constant in the numerator and a much smaller production in the
//  denominator, climbs; and a five day leak from the twelfth to the sixteenth of
//  August does no more than make August look slightly worse once it is averaged
//  into a month.
//
//  Visual: a calendar heat map, twelve month blocks, seven weekday rows and six
//  week columns, one cell a day, colour is specific power. It keeps month and
//  weekday on the axis at the same time, which a monthly report and a weekly
//  report each flatten away.
//
//  Criterion: name both patterns, the Sunday effect and the leak segment.
//  Monthly totals give 0, a weekly average line gives 1, the calendar gives 2.
//
//  Port note: Copy() on a UTF-8 literal cuts bytes, UTF8Copy is used instead.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types, DateUtils, LazUTF8,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;
  NPLAN = 3;
  NDAY = 365;
  NCOL = 6;               // six week columns per month block
  CELL = 12;
  GAP = 2;
  BLKX = 14;              // block area left
  BLKY = 44;              // block area top
  BLKW = 99;              // block pitch
  BLKH = 118;

  PATTERN_CAP = 2;        // patterns required

type
  TLayaCalendarForm = class(TForm)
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

    FVal: array[0..NDAY-1] of Double;     // specific power per day
    FDow: array[0..NDAY-1] of Integer;    // 0 = Sunday
    FMon: array[0..NDAY-1] of Integer;
    FDay: array[0..NDAY-1] of Integer;
    FDowMean: array[0..6] of Double;
    FMonSum: array[1..12] of Double;
    FHit: array[0..NPLAN-1] of Integer;
    FSun, FWk, FLeak, FAll: Double;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure BuildModel;
    procedure JudgePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawCalendar(const cv: TCanvas);
    procedure DrawDowBars(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
    procedure DrawFooter(const cv: TCanvas);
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
  LayaCalendarForm: TLayaCalendarForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '月报总量';
    1: Result := '周均值';
  else
    Result := '日历热力';
  end;
end;

function HeatColor(v: Double): TColor;
begin
  if v < 0.1215 then Result := MakeRGB(200, 226, 206)
  else if v < 0.1280 then Result := MakeRGB(244, 226, 172)
  else if v < 0.1400 then Result := MakeRGB(240, 188, 160)
  else Result := MakeRGB(216, 128, 118);
end;

function DowChar(d: Integer): string;
begin
  Result := UTF8Copy('日一二三四五六', d + 1, 1);
end;

{ ------------------------------------------------------------------- model --- }

procedure TLayaCalendarForm.BuildModel;
var
  i, m: Integer;
  s: Cardinal;
  dt: TDateTime;
  v: Double;
  cnt: array[0..6] of Integer;
  mc: array[1..12] of Integer;
begin
  s := 20261220;
  for m := 1 to 12 do
    begin FMonSum[m] := 0; mc[m] := 0; end;
  for i := 0 to 6 do
    begin FDowMean[i] := 0; cnt[i] := 0; end;

  for i := 0 to NDAY - 1 do
    begin
      dt := EncodeDate(2026, 1, 1) + i;
      m := MonthOf(dt);
      FMon[i] := m;
      FDay[i] := DayOf(dt);
      FDow[i] := DayOfWeek(dt) - 1;      // 0 = Sunday

      // baseline plus season, peaking in July
      v := 0.1170 + 0.0090 * Sin((m - 4) / 12.0 * 2 * Pi);
      // weekday effect: Sunday output drops to thirty percent, leakage is constant
      if FDow[i] = 0 then v := v + 0.0145
      else if FDow[i] = 6 then v := v + 0.0060;
      // three days of restart after the September overhaul
      if (m = 9) and (FDay[i] >= 17) and (FDay[i] <= 19) then v := v + 0.0105;
      // the five day leak, August 12 to 16
      if (m = 8) and (FDay[i] >= 12) and (FDay[i] <= 16) then v := v + 0.0220;
      // noise
      v := v + (LNext(s) - 0.5) * 0.0060;

      FVal[i] := v;
      FDowMean[FDow[i]] := FDowMean[FDow[i]] + v;
      cnt[FDow[i]] := cnt[FDow[i]] + 1;
      FMonSum[m] := FMonSum[m] + v;
      mc[m] := mc[m] + 1;
    end;

  FAll := 0;
  for i := 0 to NDAY - 1 do FAll := FAll + FVal[i];
  FAll := FAll / NDAY;

  for i := 0 to 6 do
    if cnt[i] > 0 then FDowMean[i] := FDowMean[i] / cnt[i];
  for m := 1 to 12 do
    if mc[m] > 0 then FMonSum[m] := FMonSum[m] / mc[m];

  FSun := FDowMean[0];
  FWk := 0;
  for i := 1 to 5 do FWk := FWk + FDowMean[i];
  FWk := FWk / 5;

  FLeak := 0; m := 0;
  for i := 0 to NDAY - 1 do
    if (FMon[i] = 8) and (FDay[i] >= 12) and (FDay[i] <= 16) then
      begin FLeak := FLeak + FVal[i]; Inc(m); end;
  if m > 0 then FLeak := FLeak / m;
end;

procedure TLayaCalendarForm.JudgePlans;
begin
  // 1 monthly totals: twelve numbers, both patterns invisible
  FHit[0] := 0;
  // 2 weekly line: the August spike shows, the Sunday effect is averaged away
  FHit[1] := 1;
  // 3 calendar: Sunday effect and the leak segment, both present
  FHit[2] := 2;
end;

procedure TLayaCalendarForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaCalendarForm.DrawCalendar(const cv: TCanvas);
var
  i, m, blk, bx, by, x, y: Integer;
  dow, wcol, firstDow: Integer;
  firstIdx: array[1..12] of Integer;
begin
  cv.Brush.Style := bsSolid;

  // index of the first day of each month
  for i := 0 to NDAY - 1 do
    if FDay[i] = 1 then firstIdx[FMon[i]] := i;

  // weekday labels on the left, once per block row
  cv.Brush.Style := bsClear;
  cv.Font.Size := 6;
  cv.Font.Color := MakeRGB(150, 154, 162);
  for dow := 0 to 6 do
    cv.TextOut(2, BLKY + dow * (CELL + GAP) + 2, DowChar(dow));
  for dow := 0 to 6 do
    cv.TextOut(2, BLKY + BLKH + dow * (CELL + GAP) + 2, DowChar(dow));

  for m := 1 to 12 do
    begin
      blk := m - 1;
      bx := BLKX + (blk mod NCOL) * BLKW;
      by := BLKY + (blk div NCOL) * BLKH;

      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(bx, by - 13, IntToStr(m) + ' 月');
      cv.Font.Style := [];

      i := firstIdx[m];
      firstDow := FDow[i];
      wcol := 0;
      while (i < NDAY) and (FMon[i] = m) do
        begin
          dow := FDow[i];
          x := bx + wcol * (CELL + GAP);
          y := by + dow * (CELL + GAP);
          cv.Brush.Style := bsSolid;
          cv.Brush.Color := HeatColor(FVal[i]);
          cv.Pen.Color := MakeRGB(255, 255, 255);
          cv.Rectangle(x, y, x + CELL, y + CELL);
          i := i + 1;
          if dow = 6 then Inc(wcol);
        end;
    end;

  // the red frame around August once the calendar view is chosen
  if FPlan = 2 then
    begin
      blk := 7;                       // August
      bx := BLKX + (blk mod NCOL) * BLKW;
      by := BLKY + (blk div NCOL) * BLKH;
      cv.Brush.Style := bsClear;
      cv.Pen.Color := MakeRGB(198, 76, 68);
      cv.Pen.Width := 2;
      cv.Rectangle(bx - 3, by - 3, bx + NCOL * (CELL + GAP) + 3, by + 7 * (CELL + GAP) + 3);
      cv.Pen.Width := 1;
    end;

  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(BLKX, 268, '一格一天：周日整列偏红是固定节拍，8 月中间几天连成一片是事故。');
end;

procedure TLayaCalendarForm.DrawDowBars(const cv: TCanvas);
var
  i, x, y, h: Integer;
  v, vmax, vmin: Double;
  s: string;
begin
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(BLKX, 292, '把同一年的 365 天按星期几分组（这是日历图才做得出的汇总）：');
  cv.Font.Style := [];

  vmax := FDowMean[0];
  for i := 1 to 6 do
    if FDowMean[i] > vmax then vmax := FDowMean[i];
  vmin := FDowMean[0];
  for i := 1 to 6 do
    if FDowMean[i] < vmin then vmin := FDowMean[i];
  if vmax - vmin < 0.0001 then vmax := vmin + 0.001;

  // overall mean, dashed
  cv.Pen.Color := MakeRGB(170, 176, 186);
  cv.Pen.Style := psDash;
  y := 404 - Round((FAll - vmin) / (vmax - vmin) * 70) - 4;
  cv.MoveTo(BLKX, y);
  cv.LineTo(BLKX + 520, y);
  cv.Pen.Style := psSolid;
  cv.Brush.Style := bsClear;
  cv.Font.Size := 6;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(BLKX + 522, y - 6, '全期均值 ' + Format('%.3f', [FAll]));

  // baseline
  cv.Pen.Color := MakeRGB(206, 210, 218);
  cv.MoveTo(BLKX, 404);
  cv.LineTo(BLKX + 520, 404);

  for i := 0 to 6 do
    begin
      x := BLKX + 14 + i * 72;
      h := Round((FDowMean[i] - vmin) / (vmax - vmin) * 70) + 4;
      cv.Brush.Style := bsSolid;
      if i = 0 then cv.Brush.Color := MakeRGB(198, 76, 68)
      else if i = 6 then cv.Brush.Color := MakeRGB(232, 168, 96)
      else cv.Brush.Color := MakeRGB(96, 138, 178);
      cv.Pen.Color := cv.Brush.Color;
      cv.Rectangle(x, 404 - h, x + 36, 404);

      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(90, 94, 102);
      s := Format('%.3f', [FDowMean[i]]);
      cv.TextOut(x + 18 - cv.TextWidth(s) div 2, 404 - h - 11, s);
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(130, 134, 142);
      s := DowChar(i);
      cv.TextOut(x + 16, 408, s);
    end;

  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(178, 58, 50);
  cv.TextOut(BLKX + 14, 426, Format('周日 %.3f 比工作日 %.3f 高 %.1f%%：产量只有三成，泄漏却是常量 —— 这个差值一年白烧 %.1f 万度电。',
    [FSun, FWk, (FSun - FWk) / FWk * 100, (FSun - FWk) * 40000 * 52 / 10000]));
end;

procedure TLayaCalendarForm.DrawLegend(const cv: TCanvas);
var
  x, i: Integer;
  lbl: array[0..3] of string;
  col: array[0..3] of TColor;
begin
  lbl[0] := '周中';   col[0] := MakeRGB(200, 226, 206);
  lbl[1] := '周六';   col[1] := MakeRGB(244, 226, 172);
  lbl[2] := '周日';   col[2] := MakeRGB(240, 188, 160);
  lbl[3] := '泄漏';   col[3] := MakeRGB(216, 128, 118);

  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(130, 134, 142);
  cv.TextOut(268, 5, '单耗 kWh/Nm³');
  x := 358;
  for i := 0 to 3 do
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := col[i];
      cv.Pen.Color := col[i];
      cv.Rectangle(x, 5, x + 10, 15);
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(110, 114, 122);
      cv.TextOut(x + 13, 4, lbl[i]);
      x := x + 13 + cv.TextWidth(lbl[i]) + 10;
    end;
end;

procedure TLayaCalendarForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 446, PW - 10, 447));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 454, '三档口径各自能说出什么：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, 474, '① 月报总量：12 个数字，7、8 月高，结论"天热" —— 模式命中 0。');
  cv.TextOut(10, 489, '② 周均值折线：52 个点，8 月那一周一个尖峰看得见；可每周只有一个数，周日效应被另外六天平均掉了 —— 命中 1。');
  cv.Font.Color := MakeRGB(150, 60, 52);
  cv.TextOut(10, 504, '③ 日历热力：周日整列偏红（固定节拍）+ 8/12–16 连成一片（事故）+ 9/17 检修后三天回高 —— 命中 2。');

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, 526, '单耗是比值，分母变了也会让它变。把比值画在日历上，才分得清"用得多"和"产得少"。');
  cv.TextOut(10, 540, '这一台的价值不在算法，在坐标：横轴要同时容纳"月"和"星期几"，错误的坐标会把两个不同的原因混成一个"夏天"的借口。');
end;

procedure TLayaCalendarForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Style := [];
  FStage := 'calendar';
  DrawCalendar(cv);
  FStage := 'dow';
  DrawDowBars(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';
  imgBoard.Picture.Assign(FChart);
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaCalendarForm.UpdateKpi;
var
  ok: Boolean;
begin
  lblV1.Caption := IntToStr(FHit[FPlan]) + ' / 2';
  if FPlan = 0 then
    lblV2.Caption := '看不出'
  else
    lblV2.Caption := Format('%.1f%%', [(FSun - FWk) / FWk * 100]);
  lblV3.Caption := '2 个';
  ok := FHit[FPlan] >= PATTERN_CAP;
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else
    lblV4.Caption := ShortName(FPlan) + '（看不出）';
end;

procedure TLayaCalendarForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('date,month,dow,kwh_per_nm3');
    for i := 0 to NDAY - 1 do
      sl.Add(Format('2026-%d-%d,%d,%d,%.4f',
        [FMon[i], FDay[i], FMon[i], FDow[i], FVal[i]]));
    sl.Add('');
    sl.Add('dow,mean');
    for i := 0 to 6 do
      sl.Add(Format('%d,%.4f', [i, FDowMean[i]]));
    sl.Add('');
    sl.Add('month,mean');
    for m := 1 to 12 do
      sl.Add(Format('%d,%.4f', [m, FMonSum[m]]));
    sl.Add('');
    sl.Add('plan,patterns_hit,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%s,%d,%d', [ShortName(m), FHit[m], Ord(FHit[m] >= PATTERN_CAP)]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaCalendarForm.SaveScreenshot;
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

procedure TLayaCalendarForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaCalendarForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaCalendarForm.AttachService;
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

procedure TLayaCalendarForm.AttachWork;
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

procedure TLayaCalendarForm.AttachDone;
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

procedure TLayaCalendarForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaCalendarForm.btnAdviceClick(Sender: TObject);
var
  state: string;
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
    'A plant air compressor station is billed on specific power, kilowatt hours per normal cubic metre of air, for ' +
    'every day of a year, three hundred and sixty five daily values. The monthly report gives only twelve numbers, ' +
    'and July and August look high, which everyone explains as summer heat. Two real patterns are hidden: every Sunday ' +
    'production drops to thirty percent while the leakage flow stays constant, so specific power jumps; and between ' +
    'the twelfth and the sixteenth of August a small leak ran for five days, which inside a monthly average only makes ' +
    'August look slightly worse. After the overhaul on the sixteenth of September, the following three days also run ' +
    'high because the system is being purged and restarted. The energy manager must choose the reporting view: the ' +
    'monthly totals, a weekly average line of fifty two points, or a calendar heat map that keeps both the month and ' +
    'the day of week on the axis. The plant needs both patterns named, the Sunday effect and the leak segment. ' +
    'Question: which view should be adopted?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the reporting view.');
  LayaChoiceOption(FQuestions.O['act'], 'month',
    'Keep the twelve monthly totals');
  LayaChoiceOption(FQuestions.O['act'], 'week',
    'Switch to a fifty two point weekly average line');
  LayaChoiceOption(FQuestions.O['act'], 'cal',
    'Plot every day on a calendar heat map with weekday rows');

  LogLine(Format('advice    : 本机 %s → 模式命中 %d / 2，周日高 %.1f%%',
    [FKey, FHit[2], (FSun - FWk) / FWk * 100]));
  lblAdvice.Caption := '（laya 正在判哪套口径够用…）';
  TLayaBusy.Show(Self, '正在判口径…', '365 天 × 三档坐标');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaCalendarForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCalendarForm.AdviceDone;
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

  mi := 2;
  if key = 'month' then mi := 0
  else if key = 'week' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaCalendarForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaCalendarForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 天，全期均值 %.4f / 周日 %.4f / 工作日 %.4f（高 %.1f%%）',
          [NDAY, FAll, FSun, FWk, (FSun - FWk) / FWk * 100]));
        LogLine(Format('selftest  : 泄漏段 8/12–8/16 均值 %.4f（高 %.1f%%）',
          [FLeak, (FLeak - FAll) / FAll * 100]));
        LogLine(Format('selftest  : 月均值 1 月 %.4f / 7 月 %.4f / 8 月 %.4f / 12 月 %.4f',
          [FMonSum[1], FMonSum[7], FMonSum[8], FMonSum[12]]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 模式命中 %d / 判定 %d',
            [ShortName(m), FHit[m], Ord(FHit[m] >= PATTERN_CAP)]));
        LogLine('selftest  : 本机 ' + FKey);
        ApplyPlan(2);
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

procedure TLayaCalendarForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'cal';
  FPlan := 0;
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    BuildModel;
    JudgePlans;
    ApplyPlan(0);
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
      LogLine(Format('start     : %s → 模式命中 %d / 判定 %d',
        [ShortName(m), FHit[m], Ord(FHit[m] >= PATTERN_CAP)]));
    ApplyPlan(0);
    Render;
    UpdateKpi;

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

procedure TLayaCalendarForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaCalendarForm.FormDestroy(Sender: TObject);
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

procedure TLayaCalendarForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Top := 120;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 338;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaCalendarForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
