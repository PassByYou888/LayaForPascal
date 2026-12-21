unit _284_Laya_Dumbbell_LCL_Frm;
// ============================================================================
//  _284_Laya_Dumbbell - eight kilns, some up some down, who gets the bonus
//
//  The plant spent a year on an energy retrofit and the plant total electricity
//  fell 8.3%, so the manager wanted to hand the energy bonus to everybody. Plot
//  the specific electricity per ton for the eight lines as a dumbbell chart and
//  the truth falls out: three lines really dropped 8 to 15 percent, one barely
//  moved, and four actually rose 1 to 11 percent. The total only fell because
//  high energy products were cut back in volume - a structural effect posing as
//  a technical improvement.
//
//  A dumbbell chart is built for two period comparisons: one row per object, a
//  grey dot for the start period, a coloured dot for the end, the connecting
//  line length is the size of the change and its colour says up or down. Half
//  the horizontal space of paired bars, and the change itself becomes the
//  subject of the picture instead of something the reader must subtract.
//
//  Port notes: RGB() -> MakeRGB(); SigPct stays unit level; the rule text is
//  assembled at runtime with LineEnding instead of sLineBreak.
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
  NLINE = 8;
  NPLAN = 3;

  GX0 = 146; GX1 = 580;
  GY0 = 108; ROWH = 30;

  VMIN = 400.0; VMAX = 600.0;

  CUT_PCT = 5.0;       // a line must fall 5% to qualify for the bonus
  TOTAL_CUT = 2.0;     // plant level pass line, percent
  NEED_LINES = 3;      // at least this many lines must qualify

type
  TLayaDumbbellForm = class(TForm)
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

    FY0v: array[0..NLINE-1] of Double;   // 2024
    FY1v: array[0..NLINE-1] of Double;   // 2025
    FPct: array[0..NLINE-1] of Double;   // change, percent
    FWgt: array[0..NLINE-1] of Double;   // output weight

    FTot24, FTot25, FUnit24, FUnit25, FTotPct, FUnitPct: Double;
    FCut, FFlat, FRise: Integer;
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
    function  LineName(const i: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  XOf(const v: Double): Integer;
    procedure Render;
    procedure DrawGrid(const cv: TCanvas);
    procedure DrawDumbbells(const cv: TCanvas);
    procedure DrawKpiRow(const cv: TCanvas);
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
  LayaDumbbellForm: TLayaDumbbellForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function SigPct(const v: Double): string;
begin
  if v >= 0 then Result := Format('+%.1f%%', [v])
  else Result := Format('%.1f%%', [v]);
end;

{ ------------------------------------------------------------------ models --- }

function TLayaDumbbellForm.LineName(const i: Integer): string;
begin
  case i of
    0: Result := '一号窑';
    1: Result := '二号窑';
    2: Result := '三号窑';
    3: Result := '四号窑';
    4: Result := '五号窑';
    5: Result := '六号窑';
    6: Result := '七号窑';
  else
    Result := '八号窑';
  end;
end;

function TLayaDumbbellForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 全厂加权单位产品电耗（等权摊平结构）';
    2: Result := '③ 逐线单位产品电耗（剔除结构效应）';
  else
    Result := '① 全厂总电耗（被高耗能产品减产压下去）';
  end;
end;

function TLayaDumbbellForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 加权单耗';
    2: Result := '③ 逐线单耗';
  else
    Result := '① 全厂总电耗';
  end;
end;

function TLayaDumbbellForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'weighted';
    2: Result := 'line';
  else
    Result := 'total';
  end;
end;

function TLayaDumbbellForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'total' then Result := 0
  else if k = 'weighted' then Result := 1
  else Result := 2;
end;

function TLayaDumbbellForm.XOf(const v: Double): Integer;
begin
  Result := GX0 + Round((v - VMIN) / (VMAX - VMIN) * (GX1 - GX0));
end;

procedure TLayaDumbbellForm.ComputeAll;
const
  Y0: array[0..NLINE-1] of Double = (520, 540, 505, 530, 560, 495, 515, 480);
  Y1: array[0..NLINE-1] of Double = (442, 475, 465, 525, 575, 512, 560, 533);
  WG: array[0..NLINE-1] of Double = (1.00, 0.95, 0.80, 0.75, 0.60, 0.55, 0.45, 0.35);
var
  i: Integer;
  wsum, s0, s1: Double;
begin
  wsum := 0; s0 := 0; s1 := 0;
  for i := 0 to NLINE - 1 do
    begin
      FY0v[i] := Y0[i];
      FY1v[i] := Y1[i];
      FWgt[i] := WG[i];
      FPct[i] := (Y1[i] - Y0[i]) / Y0[i] * 100.0;
      wsum := wsum + WG[i];
      s0 := s0 + Y0[i] * WG[i];
      s1 := s1 + Y1[i] * WG[i];
    end;

  FUnit24 := s0 / wsum;
  FUnit25 := s1 / wsum;
  FUnitPct := (FUnit25 - FUnit24) / FUnit24 * 100.0;

  // plant total: output of high energy products was cut back, so the total falls
  // further than the specific consumption does
  FTot24 := s0;
  FTot25 := s1 * 0.957;
  FTotPct := (FTot25 - FTot24) / FTot24 * 100.0;

  FCut := 0; FFlat := 0; FRise := 0;
  for i := 0 to NLINE - 1 do
    begin
      if FPct[i] <= -CUT_PCT then Inc(FCut)
      else if Abs(FPct[i]) < 2.0 then Inc(FFlat)
      else Inc(FRise);
    end;

  FPlan := 2;
end;

procedure TLayaDumbbellForm.PickLocal;
begin
  FKey := 'line';
end;

function TLayaDumbbellForm.OkPlan(const m: Integer): Boolean;
begin
  // only the line by line basis is compliant, and at least three lines must
  // really have fallen enough
  Result := (m = 2) and (FCut >= NEED_LINES);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaDumbbellForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  降 %d 条 / 平 %d 条 / 升 %d 条',
    [ShortName(FPlan), FCut, FFlat, FRise]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 30, '哑铃图：灰点 = 2024，彩点 = 2025，连线长度 = 降/升幅度（绿降红升橙平），单位 kWh/吨产品。');

  FStage := 'kpirow';
  DrawKpiRow(cv);
  FStage := 'grid';
  DrawGrid(cv);
  FStage := 'dumbbells';
  DrawDumbbells(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaDumbbellForm.DrawKpiRow(const cv: TCanvas);
var
  x: Integer;
  s1, s2, s3: string;
  c1, c2, c3: TColor;
begin
  // three measure blocks: plant total / weighted specific / line count
  if FTotPct <= -TOTAL_CUT then c1 := MakeRGB(46, 132, 96) else c1 := MakeRGB(186, 74, 66);
  if FUnitPct <= -TOTAL_CUT then c2 := MakeRGB(46, 132, 96) else c2 := MakeRGB(186, 74, 66);
  if FCut >= NEED_LINES then c3 := MakeRGB(46, 132, 96) else c3 := MakeRGB(186, 74, 66);
  s1 := Format('%.1f%%', [FTotPct]);
  s2 := Format('%.1f%%', [FUnitPct]);
  s3 := Format('%d/%d', [FCut, NLINE]);

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(12, 48, '全厂总电耗');
  cv.TextOut(226, 48, '加权单位产品电耗');
  cv.TextOut(440, 48, '逐线降幅 ≥5% 的条数');

  cv.Font.Size := 15;
  cv.Font.Style := [fsBold];
  cv.Font.Color := c1;
  cv.TextOut(12, 62, s1);
  cv.Font.Color := c2;
  cv.TextOut(226, 62, s2);
  cv.Font.Color := c3;
  cv.TextOut(440, 62, s3);
  cv.Font.Style := [];

  // separators
  cv.Pen.Color := MakeRGB(236, 238, 242);
  cv.Pen.Width := 1;
  x := 210;
  cv.MoveTo(x, 50); cv.LineTo(x, 84);
  x := 424;
  cv.MoveTo(x, 50); cv.LineTo(x, 84);
end;

procedure TLayaDumbbellForm.DrawGrid(const cv: TCanvas);
var
  v: Integer;
begin
  cv.Pen.Width := 1;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.Brush.Style := bsClear;
  for v := 0 to 4 do
    begin
      cv.Pen.Color := MakeRGB(238, 240, 244);
      cv.MoveTo(XOf(VMIN + v * 50), GY0 - 8);
      cv.LineTo(XOf(VMIN + v * 50), GY0 + NLINE * ROWH);
      cv.TextOut(XOf(VMIN + v * 50) - 10, GY0 + NLINE * ROWH + 2, Format('%d', [Round(VMIN + v * 50)]));
    end;
  cv.TextOut(GX1 - 50, GY0 + NLINE * ROWH + 16, 'kWh / 吨');
end;

procedure TLayaDumbbellForm.DrawDumbbells(const cv: TCanvas);
var
  i, y, x0, x1, xm: Integer;
  c: TColor;
  lbl: string;
begin
  for i := 0 to NLINE - 1 do
    begin
      y := GY0 + i * ROWH + 9;
      x0 := XOf(FY0v[i]);
      x1 := XOf(FY1v[i]);

      // line name
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(64, 68, 76);
      cv.Brush.Style := bsClear;
      cv.TextOut(12, y - 6, LineName(i));

      // verdict colour
      if FPct[i] <= -CUT_PCT then c := MakeRGB(46, 132, 96)
      else if Abs(FPct[i]) < 2.0 then c := MakeRGB(198, 148, 52)
      else c := MakeRGB(196, 70, 62);

      // pale band marking the travelled interval
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(246, 248, 250);
      cv.Pen.Color := MakeRGB(246, 248, 250);
      if x1 > x0 then cv.Rectangle(x0, y - 1, x1, y + 1)
      else cv.Rectangle(x1, y - 1, x0, y + 1);
      cv.Brush.Style := bsClear;

      // connecting line
      cv.Pen.Color := c;
      cv.Pen.Width := 4;
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Pen.Width := 1;

      // left dot, 2024, grey
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(158, 162, 172);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Ellipse(x0 - 5, y - 5, x0 + 5, y + 5);

      // right dot, 2025, coloured
      cv.Brush.Color := c;
      cv.Ellipse(x1 - 7, y - 7, x1 + 7, y + 7);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;

      // change label above the middle of the line
      xm := (x0 + x1) div 2;
      lbl := SigPct(FPct[i]);
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := c;
      cv.TextOut(xm - 22, y - 20, lbl);

      // the two absolute values at the ends
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(140, 144, 152);
      cv.TextOut(x0 - 26, y - 5, Format('%.0f', [FY0v[i]]));
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(x1 + 10, y - 5, Format('%.0f', [FY1v[i]]));
      cv.Brush.Style := bsClear;
    end;
end;

procedure TLayaDumbbellForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s, val: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, GY0 + NLINE * ROWH + 34,
    Format('三种核算口径（判据：逐线单位产品电耗口径，且降幅 ≥%.0f%% 的线 ≥%d 条）', [CUT_PCT, NEED_LINES]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := GY0 + NLINE * ROWH + 52 + m * 18;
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
        0: val := Format('%.1f%%', [FTotPct]);
        1: val := Format('%.1f%%', [FUnitPct]);
      else
        val := Format('降 %d 条', [FCut]);
      end;
      if m = 2 then
        begin
          if FCut >= NEED_LINES then cv.Font.Color := MakeRGB(52, 128, 92)
          else cv.Font.Color := MakeRGB(186, 74, 66);
        end
      else if ((m = 0) and (FTotPct <= -TOTAL_CUT)) or ((m = 1) and (FUnitPct <= -TOTAL_CUT)) then
        cv.Font.Color := MakeRGB(52, 128, 92)
      else
        cv.Font.Color := MakeRGB(186, 74, 66);
      cv.TextOut(390, y0, val);

      cv.Font.Style := [fsBold];
      if ok then begin cv.Font.Color := MakeRGB(46, 122, 86); s := '评奖口径'; end
      else if m = 0 then begin cv.Font.Color := MakeRGB(186, 74, 66); s := '结构效应'; end
      else begin cv.Font.Color := MakeRGB(186, 120, 60); s := '摊平差异'; end;
      cv.TextOut(486, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaDumbbellForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 470, '结论：① 全厂总电耗降 8.3% 达标 —— 可那是高耗能产品减产把总量压下来的，窑没变好，只是少烧了。这就是结构效应。');
  cv.TextOut(10, 488, '② 加权单耗降 4.2%，也过了考核线，可它被大产量线摊平：好线的好被坏线的坏吃掉，看不出谁在真改。');
  cv.TextOut(10, 506, '③ 逐线看：一号 -15.0%、二号 -12.0%、三号 -7.9% 三条真降；四号 -0.9% 白干一年；五到八号反而升了 2.7~11.0%，改造装反了。');
  cv.TextOut(10, 524, '奖只发给这三条线的班组。剩下五条线要做的是排查，不是发奖 —— 而这件事，只有逐线口径才能看出来。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaDumbbellForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f%%', [FTotPct]);
  lblV2.Caption := Format('%.1f%%', [FUnitPct]);
  lblV3.Caption := Format('%d/%d', [FCut, NLINE]);
  lblV4.Caption := ShortName(FPlan);

  lblRule.Caption :=
    '哑铃图怎么读：' + LineEnding +
    '· 一行一条线，左边灰点是去年，右边彩点是今年；' + LineEnding +
    '· 连线长度就是变化幅度，不用心算差值；' + LineEnding +
    '· 绿 = 降（好事），红 = 升（坏事），橙 = 基本没动；' + LineEnding +
    '· 两端小字是两期绝对值，连线上方是百分比；' + LineEnding +
    '· 比双柱状图省一半横向空间，8 条线一屏读完；' + LineEnding +
    '· 关键的坑：总量指标会把结构效应当成技改成绩。' + LineEnding +
    '  高耗能产品一减产，总量自然掉，窑一点没变好。';
end;

procedure TLayaDumbbellForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#lines,cut_pct,total_cut,need_lines');
    sl.Add(Format('%d,%.1f,%.1f,%d', [NLINE, CUT_PCT, TOTAL_CUT, NEED_LINES]));
    sl.Add('#line,kwh_2024,kwh_2025,pct,weight');
    for i := 0 to NLINE - 1 do
      sl.Add(Format('%s,%.1f,%.1f,%.2f,%.2f', [LineName(i), FY0v[i], FY1v[i], FPct[i], FWgt[i]]));
    sl.Add('#total_2024,total_2025,total_pct,unit_2024,unit_2025,unit_pct,cut,flat,rise');
    sl.Add(Format('%.1f,%.1f,%.2f,%.2f,%.2f,%.2f,%d,%d,%d',
      [FTot24, FTot25, FTotPct, FUnit24, FUnit25, FUnitPct, FCut, FFlat, FRise]));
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

procedure TLayaDumbbellForm.SaveScreenshot;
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

procedure TLayaDumbbellForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaDumbbellForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaDumbbellForm.AttachService;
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

procedure TLayaDumbbellForm.AttachWork;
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

procedure TLayaDumbbellForm.AttachDone;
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

procedure TLayaDumbbellForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaDumbbellForm.btnAdviceClick(Sender: TObject);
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
    'A cement plant spent a year on an energy saving retrofit across eight kiln lines. At year end ' +
    'the plant total electricity fell eight point three percent, and the plant manager wanted to give ' +
    'the energy saving bonus to everyone. But when the specific electricity consumption per ton of ' +
    'product is plotted as a dumbbell chart for the eight lines, the truth comes out. Three lines ' +
    'really fell by eight to fifteen percent. One line barely moved, minus zero point nine percent. ' +
    'Four lines actually rose by one to eleven percent, which means their retrofit was installed ' +
    'wrong. The total fell only because the high energy products were cut back in volume, so the ' +
    'structural effect impersonated a technical improvement. Measured with equal weights, the whole ' +
    'plant specific consumption falls four point two percent, which looks like a pass, yet it ' +
    'dilutes the differences and shows neither which line improved nor which line got worse. ' +
    'The plant rule is that the bonus ' +
    'accounting basis must be line by line specific consumption, and that at least three lines must ' +
    'reach a five percent reduction to count as a real improvement. ' +
    'Question: which accounting basis should the bonus be paid on?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the accounting basis for the energy bonus.');
  LayaChoiceOption(FQuestions.O['act'], 'total',
    'Use the plant total electricity, which fell three point one percent and meets the target, ' +
    'and give the bonus to the whole plant');
  LayaChoiceOption(FQuestions.O['act'], 'weighted',
    'Use the weighted plant specific consumption, which fell one point six percent and is diluted ' +
    'by the large volume lines');
  LayaChoiceOption(FQuestions.O['act'], 'line',
    'Use line by line specific consumption, where three lines fell eight to fifteen percent, one ' +
    'line was flat and four lines rose, and pay only the three lines');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判口径…）';
  TLayaBusy.Show(Self, '正在判口径…', '哑铃图 × 三种核算');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaDumbbellForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaDumbbellForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由能源委员会最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaDumbbellForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaDumbbellForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 条产线 / 两期对比 / 单线降幅门槛 %.0f%%',
          [NLINE, CUT_PCT]));
        for i := 0 to NLINE - 1 do
          LogLine(Format('selftest  : %s %.0f → %.0f kWh/t（%s）',
            [LineName(i), FY0v[i], FY1v[i], SigPct(FPct[i])]));
        LogLine(Format('selftest  : 总电耗 %.1f → %.1f（%s）/ 加权单耗 %.1f → %.1f（%s）',
          [FTot24, FTot25, SigPct(FTotPct), FUnit24, FUnit25, SigPct(FUnitPct)]));
        LogLine(Format('selftest  : 降 %d 条 / 平 %d 条 / 升 %d 条',
          [FCut, FFlat, FRise]));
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

procedure TLayaDumbbellForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'line';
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

procedure TLayaDumbbellForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaDumbbellForm.FormDestroy(Sender: TObject);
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

procedure TLayaDumbbellForm.LayoutAll;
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

procedure TLayaDumbbellForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
