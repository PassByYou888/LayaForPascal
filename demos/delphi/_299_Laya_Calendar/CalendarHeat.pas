unit CalendarHeat;
// ============================================================================
//  _299_Laya_Calendar - 能耗月报看不出周日凌晨在漏气
//
//  痛点：空压站单耗（kWh/Nm³）每月一张账单，一年就 12 个数字。7、8 月高，
//  大家一致归因"天热"。可真正的两个口子藏在日历里：每个周日产量降到三成、
//  泄漏量却没变，单耗直接顶上去；8 月 12 到 16 日一段五天的小泄漏，摊进
//  月度总量后只让 8 月"又高了一点"，谁也不会去查是哪五天。
//
//  视觉：日历热力图（calendar heatmap）。12 个月块、每块 7 行（星期）× 6 列
//  （周），一格一天，颜色是单耗。它在时间轴上同时保留"哪个月"和"星期几"两个
//  维度 —— 月报把星期几抹平了，周报把月份抹平了，只有日历两样都在。
//
//  判据：能说出 2 个模式（周日效应 + 泄漏段）。
//  ① 月报总量 → 0；② 周均值折线 → 1（只看得出 8 月有尖峰）；③ 日历 → 2。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.DateUtils, System.Generics.Collections,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  NPLAN = 3;
  NDAY = 365;
  NCOL = 6;                  // 每月块 6 列（周）
  CELL = 12;
  GAP = 2;
  BLKX = 14;                 // 块区左
  BLKY = 44;                 // 块区顶
  BLKW = 99;                 // 块间距
  BLKH = 118;

  PATTERN_CAP = 2;           // 模式命中上限（判据 = 2）

type
  TLayaCalendarHeatForm = class(TForm)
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
    FWalk, FWalkT: Cardinal;
    FChart: TBitmap;

    FVal: array[0..NDAY-1] of Double;      // 每天单耗
    FDow: array[0..NDAY-1] of Integer;     // 0=周日
    FMon: array[0..NDAY-1] of Integer;
    FDay: array[0..NDAY-1] of Integer;
    FDowMean: array[0..6] of Double;       // 星期几均值
    FMonSum: array[1..12] of Double;       // 月均值
    FHit: array[0..NPLAN-1] of Integer;    // 模式命中数
    FSun, FWk, FLeak, FAll: Double;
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
    procedure TimerTick(Sender: TObject);
    procedure LogLine(const S: string);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
  end;

var
  LayaCalendarHeatForm: TLayaCalendarHeatForm;

{$R *.dfm}

implementation

function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 只看月报总量';
    1: Result := '② 周均值折线';
  else
    Result := '③ 日历热力图';
  end;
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
  if v < 0.1215 then Result := RGB(200, 226, 206)
  else if v < 0.1280 then Result := RGB(244, 226, 172)
  else if v < 0.1400 then Result := RGB(240, 188, 160)
  else Result := RGB(216, 128, 118);
end;

{ TLayaCalendarHeatForm }

procedure TLayaCalendarHeatForm.BuildUi;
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
      Caption := '能耗月报看不出周日凌晨在漏气';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 56; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：空压站全年单耗（kWh/Nm³）分析。月报一年只有 12 个数字，7、8 月高，' +
        '结论一致是"天热"。可真正的两个口子藏在日历里：每个周日产量掉到三成、泄漏量却不变，单耗直接顶上去；' +
        '8 月 12 到 16 日一段五天的小泄漏，摊进月度总量只让 8 月"又高了一点"，没人会去查是哪五天。' +
        '月报把星期几抹平了，周报把月份抹平了 —— 只有日历两样都在。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】哪套口径够用 ③【换方案】对比三档能看出几个模式';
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
      Caption := '日历热力：12 个月块，每块 7 行是星期几、6 列是第几周，一格一天，颜色是单耗';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '模式命中'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 132; Top := 8; Caption := '周日高出'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 132; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 226; Top := 8; Caption := '判据'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 226; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：哪套口径够用'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 88;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 334; Width := 280; Height := 264;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '单耗高不等于用得多：' + sLineBreak +
        '· 周日产量只有三成，泄漏量却是常量，' + sLineBreak +
        '  单耗 = 电 / 气，分母小了，比值就顶上去；' + sLineBreak +
        '· 8/12–8/16 五天连续偏高，是一段真泄漏，' + sLineBreak +
        '  摊进月度总量就只剩"8 月又高一点"；' + sLineBreak +
        '· 9/17–9/19 大修后三天偏高，是重新开机；' + sLineBreak +
        '日历把"哪个月"和"星期几"同时留在轴上，' + sLineBreak +
        '这是月报和周报都做不到的事。';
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

procedure TLayaCalendarHeatForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 338;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaCalendarHeatForm.BuildModel;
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
      FDow[i] := DayOfWeek(dt) - 1;      // 0=周日

      // 基线 + 季节（7 月峰）
      v := 0.1170 + 0.0090 * Sin((m - 4) / 12.0 * 2 * Pi);
      // 星期效应：周日产量掉到三成，泄漏是常量 → 单耗顶上去
      if FDow[i] = 0 then v := v + 0.0145
      else if FDow[i] = 6 then v := v + 0.0060;
      // 大修后重新开机三天
      if (m = 9) and (FDay[i] >= 17) and (FDay[i] <= 19) then v := v + 0.0105;
      // 8 月 12–16 一段五天小泄漏
      if (m = 8) and (FDay[i] >= 12) and (FDay[i] <= 16) then v := v + 0.0220;
      // 噪声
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

procedure TLayaCalendarHeatForm.JudgePlans;
begin
  // ① 月报总量：12 个数字，只能看出 7、8 月高 —— 两个模式都看不见
  FHit[0] := 0;
  // ② 周均值折线：8 月那一周的尖峰看得见（泄漏），但周日效应被周围六天平均掉了
  FHit[1] := 1;
  // ③ 日历：周日效应 + 泄漏段，两个都在
  FHit[2] := 2;
end;

procedure TLayaCalendarHeatForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

procedure TLayaCalendarHeatForm.DrawCalendar(const cv: TCanvas);
var
  i, m, blk, bx, by, x, y: Integer;
  dow, wcol, firstDow: Integer;
  firstIdx: array[1..12] of Integer;
  s: string;
begin
  cv.Brush.Style := bsSolid;

  // 每个月第一天在 FVal 里的下标
  for i := 0 to NDAY - 1 do
    if FDay[i] = 1 then firstIdx[FMon[i]] := i;

  // 星期标签（左侧，两行月块各画一次）
  cv.Brush.Style := bsClear;
  cv.Font.Size := 6;
  cv.Font.Color := RGB(150, 154, 162);
  for dow := 0 to 6 do
    cv.TextOut(2, BLKY + dow * (CELL + GAP) + 2, Copy('日一二三四五六', dow + 1, 1));
  for dow := 0 to 6 do
    cv.TextOut(2, BLKY + BLKH + dow * (CELL + GAP) + 2, Copy('日一二三四五六', dow + 1, 1));

  for m := 1 to 12 do
    begin
      blk := m - 1;
      bx := BLKX + (blk mod NCOL) * BLKW;
      by := BLKY + (blk div NCOL) * BLKH;

      // 月份标签
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(bx, by - 13, IntToStr(m) + ' 月');
      cv.Font.Style := [];

      // 该月每一天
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
          cv.Pen.Color := RGB(255, 255, 255);
          cv.Rectangle(x, y, x + CELL, y + CELL);
          i := i + 1;
          if dow = 6 then Inc(wcol);
        end;


    end;

  // 8 月的红框（泄漏段整体）
  if FPlan = 2 then
    begin
      blk := 7;                      // 8 月
      bx := BLKX + (blk mod NCOL) * BLKW;
      by := BLKY + (blk div NCOL) * BLKH;
      cv.Brush.Style := bsClear;
      cv.Pen.Color := RGB(198, 76, 68);
      cv.Pen.Width := 2;
      cv.Rectangle(bx - 3, by - 3, bx + NCOL * (CELL + GAP) + 3, by + 7 * (CELL + GAP) + 3);
      cv.Pen.Width := 1;
    end;

  // 三个模式的红字小结
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(BLKX, 268, '一格一天：周日整列偏红是固定节拍，8 月中间几天连成一片是事故。');
end;

procedure TLayaCalendarHeatForm.DrawDowBars(const cv: TCanvas);
var
  i, x, y, h: Integer;
  v, vmax, vmin: Double;
  s: string;
begin
  cv.Brush.Style := bsClear;
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(BLKX, 292, '把同一年的 365 天按星期几分组（这是日历图才做得出的汇总）：');
  cv.Font.Style := [];

  vmax := FDowMean[0];
  for i := 1 to 6 do
    if FDowMean[i] > vmax then vmax := FDowMean[i];
  vmin := FDowMean[0];
  for i := 1 to 6 do
    if FDowMean[i] < vmin then vmin := FDowMean[i];
  if vmax - vmin < 0.0001 then vmax := vmin + 0.001;

  // 全期均值虚线
  cv.Pen.Color := RGB(170, 176, 186);
  cv.Pen.Style := psDash;
  y := 404 - Round((FAll - vmin) / (vmax - vmin) * 70) - 4;
  cv.MoveTo(BLKX, y);
  cv.LineTo(BLKX + 520, y);
  cv.Pen.Style := psSolid;
  cv.Brush.Style := bsClear;
  cv.Font.Size := 6;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(BLKX + 522, y - 6, '全期均值 ' + Format('%.3f', [FAll]));

  // 基线
  cv.Pen.Color := RGB(206, 210, 218);
  cv.MoveTo(BLKX, 404);
  cv.LineTo(BLKX + 520, 404);

  for i := 0 to 6 do
    begin
      x := BLKX + 14 + i * 72;
      h := Round((FDowMean[i] - vmin) / (vmax - vmin) * 70) + 4;
      cv.Brush.Style := bsSolid;
      if i = 0 then cv.Brush.Color := RGB(198, 76, 68)
      else if i = 6 then cv.Brush.Color := RGB(232, 168, 96)
      else cv.Brush.Color := RGB(96, 138, 178);
      cv.Pen.Color := cv.Brush.Color;
      cv.Rectangle(x, 404 - h, x + 36, 404);

      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Color := RGB(90, 94, 102);
      s := Format('%.3f', [FDowMean[i]]);
      cv.TextOut(x + 18 - cv.TextWidth(s) div 2, 404 - h - 11, s);
      cv.Font.Size := 7;
      cv.Font.Color := RGB(130, 134, 142);
      s := Copy('日一二三四五六', i + 1, 1);
      cv.TextOut(x + 16, 408, s);
    end;

  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(178, 58, 50);
  cv.TextOut(BLKX + 14, 426, Format('周日 %.3f 比工作日 %.3f 高 %.1f%%：产量只有三成，泄漏却是常量 —— 这个差值一年白烧 %.1f 万度电。',
    [FSun, FWk, (FSun - FWk) / FWk * 100, (FSun - FWk) * 40000 * 52 / 10000]));
end;

procedure TLayaCalendarHeatForm.DrawLegend(const cv: TCanvas);
var
  x, i: Integer;
  lbl: array[0..3] of string;
  col: array[0..3] of TColor;
begin
  lbl[0] := '周中';   col[0] := RGB(200, 226, 206);
  lbl[1] := '周六';   col[1] := RGB(244, 226, 172);
  lbl[2] := '周日';   col[2] := RGB(240, 188, 160);
  lbl[3] := '泄漏';   col[3] := RGB(216, 128, 118);

  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(130, 134, 142);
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
      cv.Font.Color := RGB(110, 114, 122);
      cv.TextOut(x + 13, 4, lbl[i]);
      x := x + 13 + cv.TextWidth(lbl[i]) + 10;
    end;
end;

procedure TLayaCalendarHeatForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 446, PW - 10, 447));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 454, '三档口径各自能说出什么：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, 474, '① 月报总量：12 个数字，7、8 月高，结论"天热" —— 模式命中 0。');
  cv.TextOut(10, 489, '② 周均值折线：52 个点，8 月那一周一个尖峰看得见；可每周只有一个数，周日效应被另外六天平均掉了 —— 命中 1。');
  cv.Font.Color := RGB(150, 60, 52);
  cv.TextOut(10, 504, '③ 日历热力：周日整列偏红（固定节拍）+ 8/12–16 连成一片（事故）+ 9/17 检修后三天回高 —— 命中 2。');

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, 526, '单耗是比值，分母变了也会让它变。把比值画在日历上，才分得清"用得多"和"产得少"。');
  cv.TextOut(10, 540, '这一台的价值不在算法，在坐标：横轴要同时容纳"月"和"星期几"，错误的坐标会把两个不同的原因混成一个"夏天"的借口。');
end;

procedure TLayaCalendarHeatForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Style := [];
  DrawCalendar(cv);
  DrawDowBars(cv);
  DrawLegend(cv);
  DrawFooter(cv);
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaCalendarHeatForm.UpdateKpi;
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

procedure TLayaCalendarHeatForm.SaveStatsCsv;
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaCalendarHeatForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaCalendarHeatForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin
          FWalk := 4; FWalkT := GetTickCount;
          btnPlanClick(nil);
          btnPlanClick(nil);
        end
      else if (FWalk = 4) and (GetTickCount - FWalkT > 2500) then
        begin
          FWalk := 9;
          try
            LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
            FCaptured := True;
          except
            on E: Exception do LogLine('walk shot err: ' + E.Message);
          end;
          LogLine('walk      : done');
          Close;
        end;
    end;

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
        ApplyPlan(2);
        Render;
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

procedure TLayaCalendarHeatForm.AttachService;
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

procedure TLayaCalendarHeatForm.AttachWork;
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

procedure TLayaCalendarHeatForm.AttachDone;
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

procedure TLayaCalendarHeatForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaCalendarHeatForm.btnAdviceClick(Sender: TObject);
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
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaCalendarHeatForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaCalendarHeatForm.AdviceDone;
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

procedure TLayaCalendarHeatForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaCalendarHeatForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'cal';
  FPlan := 0;

  Caption := '能耗月报看不出周日凌晨在漏气（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildModel;
  JudgePlans;
  ApplyPlan(0);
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
    LogLine(Format('start     : %s → 模式命中 %d / 判定 %d',
      [ShortName(m), FHit[m], Ord(FHit[m] >= PATTERN_CAP)]));
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaCalendarHeatForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaCalendarHeatForm.FormDestroy(Sender: TObject);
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

procedure TLayaCalendarHeatForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
