unit Dumbbell;
// ============================================================================
//  _284_Laya_Dumbbell - 8 条产线能耗有升有降，节能奖该发给谁
//
//  痛点：工厂做了一年节能改造，年底总电耗降了 3.1%，厂长准备给全厂发节能奖。
//  可把 8 条窑的单位产品电耗拉成哑铃图，真相立刻翻出来：3 条真降了 8~15%，
//  1 条几乎没动，4 条反而升了 1~11%。总量之所以下降，是高耗能产品减产把曲线
//  压下去了 —— 结构效应冒充了技术改造。
//
//  哑铃图（Dumbbell）专治两期对比：一行一个对象，左点 = 期初，右点 = 期末，
//  中间连线长度 = 变化幅度，颜色 = 升或降。比双柱状图省一半横向空间，而且
//  「变化」本身成为图形的主语，不再需要读者心算差值。
//
//  结论：总量指标会骗人。评奖必须落到「逐线、单位产品、剔除结构」这三层口径上，
//  否则奖发错了是小事，明年不知道该改哪条线才是大事。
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
  NLINE = 8;
  NPLAN = 3;

  GX0 = 146; GX1 = 580;
  GY0 = 108; ROWH = 30;

  VMIN = 400.0; VMAX = 600.0;

  CUT_PCT = 5.0;       // 单线降幅达 5% 才有资格拿奖
  TOTAL_CUT = 2.0;     // 总电耗达标线（%）
  NEED_LINES = 3;      // 至少几条线达标才算真改善

type
  TLayaDumbbellForm = class(TForm)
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

    FY0v: array[0..NLINE-1] of Double;   // 2024
    FY1v: array[0..NLINE-1] of Double;   // 2025
    FPct: array[0..NLINE-1] of Double;   // 变化 %
    FWgt: array[0..NLINE-1] of Double;   // 产量权重

    FTot24, FTot25, FUnit24, FUnit25, FTotPct, FUnitPct: Double;
    FCut, FFlat, FRise: Integer;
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
    function  LineName(const i: Integer): string;
    function  XOf(const v: Double): Integer;
    procedure Render;
    procedure DrawGrid(const cv: TCanvas);
    procedure DrawDumbbells(const cv: TCanvas);
    procedure DrawKpiRow(const cv: TCanvas);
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
  LayaDumbbellForm: TLayaDumbbellForm;

implementation

{$R *.dfm}

function SigPct(const v: Double): string;
begin
  if v >= 0 then Result := Format('+%.1f%%', [v])
  else Result := Format('%.1f%%', [v]);
end;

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
  wsum, s0, s1, q0, q1: Double;
begin
  wsum := 0; s0 := 0; s1 := 0; q0 := 0; q1 := 0;
  for i := 0 to NLINE - 1 do
    begin
      FY0v[i] := Y0[i];
      FY1v[i] := Y1[i];
      FWgt[i] := WG[i];
      FPct[i] := (Y1[i] - Y0[i]) / Y0[i] * 100.0;
      wsum := wsum + WG[i];
      s0 := s0 + Y0[i] * WG[i];
      s1 := s1 + Y1[i] * WG[i];
      q0 := q0 + WG[i];
      q1 := q1 + WG[i];
    end;

  FUnit24 := s0 / wsum;
  FUnit25 := s1 / wsum;
  FUnitPct := (FUnit25 - FUnit24) / FUnit24 * 100.0;

  // 总电耗：产量结构性下滑（高耗能产品减产），总量降幅大于单耗降幅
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
  // 只有逐线口径才算合规；且必须真有三条线降幅达标
  Result := (m = 2) and (FCut >= NEED_LINES);
end;

procedure TLayaDumbbellForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  降 %d 条 / 平 %d 条 / 升 %d 条',
    [ShortName(FPlan), FCut, FFlat, FRise]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 30, '哑铃图：灰点 = 2024，彩点 = 2025，连线长度 = 降/升幅度（绿降红升橙平），单位 kWh/吨产品。');

  DrawKpiRow(cv);
  DrawGrid(cv);
  DrawDumbbells(cv);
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

procedure TLayaDumbbellForm.DrawKpiRow(const cv: TCanvas);
var
  x: Integer;
  s1, s2, s3: string;
  c1, c2, c3: TColor;
begin
  // 三个指标块：总电耗 / 加权单耗 / 逐线达标
  if FTotPct <= -TOTAL_CUT then c1 := RGB(46, 132, 96) else c1 := RGB(186, 74, 66);
  if FUnitPct <= -TOTAL_CUT then c2 := RGB(46, 132, 96) else c2 := RGB(186, 74, 66);
  if FCut >= NEED_LINES then c3 := RGB(46, 132, 96) else c3 := RGB(186, 74, 66);
  s1 := Format('%.1f%%', [FTotPct]);
  s2 := Format('%.1f%%', [FUnitPct]);
  s3 := Format('%d/%d', [FCut, NLINE]);

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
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

  // 分隔
  cv.Pen.Color := RGB(236, 238, 242);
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
  cv.Font.Color := RGB(150, 154, 162);
  cv.Brush.Style := bsClear;
  for v := 0 to 4 do
    begin
      cv.Pen.Color := RGB(238, 240, 244);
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

      // 行名
      cv.Font.Size := 8;
      cv.Font.Color := RGB(64, 68, 76);
      cv.Brush.Style := bsClear;
      cv.TextOut(12, y - 6, LineName(i));

      // 判定颜色
      if FPct[i] <= -CUT_PCT then c := RGB(46, 132, 96)
      else if Abs(FPct[i]) < 2.0 then c := RGB(198, 148, 52)
      else c := RGB(196, 70, 62);

      // 2025 淡色区（表示变化后的区间）
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(246, 248, 250);
      cv.Pen.Color := RGB(246, 248, 250);
      if x1 > x0 then cv.Rectangle(x0, y - 1, x1, y + 1)
      else cv.Rectangle(x1, y - 1, x0, y + 1);
      cv.Brush.Style := bsClear;

      // 连线
      cv.Pen.Color := c;
      cv.Pen.Width := 4;
      cv.MoveTo(x0, y);
      cv.LineTo(x1, y);
      cv.Pen.Width := 1;

      // 左点（2024 灰）
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(158, 162, 172);
      cv.Pen.Color := clWhite;
      cv.Pen.Width := 2;
      cv.Ellipse(x0 - 5, y - 5, x0 + 5, y + 5);

      // 右点（2025 彩）
      cv.Brush.Color := c;
      cv.Ellipse(x1 - 7, y - 7, x1 + 7, y + 7);
      cv.Pen.Width := 1;
      cv.Brush.Style := bsClear;

      // 变化标签（连线中点上方）
      xm := (x0 + x1) div 2;
      lbl := SigPct(FPct[i]);
      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := c;
      cv.TextOut(xm - 22, y - 20, lbl);

      // 两端数值
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(140, 144, 152);
      cv.TextOut(x0 - 26, y - 5, Format('%.0f', [FY0v[i]]));
      cv.Font.Color := RGB(70, 74, 82);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, GY0 + NLINE * ROWH + 34,
    Format('三种核算口径（判据：逐线单位产品电耗口径，且降幅 ≥%.0f%% 的线 ≥%d 条）', [CUT_PCT, NEED_LINES]));

  for m := 0 to NPLAN - 1 do
    begin
      y0 := GY0 + NLINE * ROWH + 52 + m * 18;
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
        0: val := Format('%.1f%%', [FTotPct]);
        1: val := Format('%.1f%%', [FUnitPct]);
      else
        val := Format('降 %d 条', [FCut]);
      end;
      if m = 2 then
        begin
          if FCut >= NEED_LINES then cv.Font.Color := RGB(52, 128, 92)
          else cv.Font.Color := RGB(186, 74, 66);
        end
      else if ((m = 0) and (FTotPct <= -TOTAL_CUT)) or ((m = 1) and (FUnitPct <= -TOTAL_CUT)) then
        cv.Font.Color := RGB(52, 128, 92)
      else
        cv.Font.Color := RGB(186, 74, 66);
      cv.TextOut(390, y0, val);

      cv.Font.Style := [fsBold];
      if ok then begin cv.Font.Color := RGB(46, 122, 86); s := '评奖口径'; end
      else if m = 0 then begin cv.Font.Color := RGB(186, 74, 66); s := '结构效应'; end
      else begin cv.Font.Color := RGB(186, 120, 60); s := '摊平差异'; end;
      cv.TextOut(486, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaDumbbellForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 470, '结论：① 全厂总电耗降 8.3% 达标 —— 可那是高耗能产品减产把总量压下来的，窑没变好，只是少烧了。这就是结构效应。');
  cv.TextOut(10, 488, '② 加权单耗降 4.2%，也过了考核线，可它被大产量线摊平：好线的好被坏线的坏吃掉，看不出谁在真改。');
  cv.TextOut(10, 506, '③ 逐线看：一号 -15.0%、二号 -12.0%、三号 -7.9% 三条真降；四号 -0.9% 白干一年；五到八号反而升了 2.7~11.0%，改造装反了。');
  cv.TextOut(10, 524, '奖只发给这三条线的班组。剩下五条线要做的是排查，不是发奖 —— 而这件事，只有逐线口径才能看出来。');
end;

procedure TLayaDumbbellForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f%%', [FTotPct]);
  lblV2.Caption := Format('%.1f%%', [FUnitPct]);
  lblV3.Caption := Format('%d/%d', [FCut, NLINE]);
  lblV4.Caption := ShortName(FPlan);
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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaDumbbellForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'total' then mi := 0
  else if FKey = 'weighted' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判口径…）';
  TLayaBusy.Show(Self, '正在判口径…', '哑铃图 × 三种核算');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由能源委员会最后定';

  mi := 2;
  if FKey = 'total' then mi := 0
  else if FKey = 'weighted' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaDumbbellForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaDumbbellForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'line';

  Caption := '8 条产线能耗有升有降，节能奖该发给谁（VCL）';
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

procedure TLayaDumbbellForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaDumbbellForm.FormDestroy(Sender: TObject);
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

procedure TLayaDumbbellForm.BuildUi;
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
      Caption := '8 条产线能耗有升有降，节能奖该发给谁';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：工厂做了一年节能改造，年底总电耗降了 8.3%，厂长准备给全厂发奖。把 8 条窑的单位产品电耗拉成哑铃图，真相立刻翻出来：' +
        '3 条真降了 8~15%，1 条几乎没动，4 条反而升了 2.7~11%。总量之所以下降，是高耗能产品减产把曲线压下去了 —— 结构效应冒充了技术改造。' +
        '哑铃图一行一条线，左点期初、右点期末，连线长度就是幅度，升红降绿，比双柱状图省一半空间。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】奖金按哪个口径发 ③【换方案】看总量口径怎么把 4 条倒退的线藏起来';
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
      Caption := '哑铃图：8 条窑两期对比 / 三个口径 KPI / 结构效应拆解';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '全厂总电耗'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 8; Caption := '加权单耗'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 236; Top := 8; Caption := '真降条数'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 236; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：奖发给谁'; OnClick := btnAdviceClick;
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
        '哑铃图怎么读：' + sLineBreak +
        '· 一行一条线，左边灰点是去年，右边彩点是今年；' + sLineBreak +
        '· 连线长度就是变化幅度，不用心算差值；' + sLineBreak +
        '· 绿 = 降（好事），红 = 升（坏事），橙 = 基本没动；' + sLineBreak +
        '· 两端小字是两期绝对值，连线上方是百分比；' + sLineBreak +
        '· 比双柱状图省一半横向空间，8 条线一屏读完；' + sLineBreak +
        '· 关键的坑：总量指标会把结构效应当成技改成绩。' + sLineBreak +
        '  高耗能产品一减产，总量自然掉，窑一点没变好。';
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

procedure TLayaDumbbellForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaDumbbellForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
