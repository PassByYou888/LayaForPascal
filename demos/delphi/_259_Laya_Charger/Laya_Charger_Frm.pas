unit Laya_Charger_Frm;
// ============================================================================
//  _259_Laya_Charger - 小区 24 个充电口，晚上不够用
//
//  痛点：320 户的小区，180 辆电动车。物业装了 3 组 × 8 = 24 个充电口，
//  白天基本没人用，晚上 19-21 点能排到楼道里。等不上的就把电池拎上楼 ——
//  这是消防通报里最常见的那句话。
//
//  视觉：极坐标玫瑰图 —— 24 个小时各占一格，格子越长那一刻要充的车越多，
//  中间那个虚线圈就是"24 个口"的容量。一眼看出哪几个小时冲出圈外。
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

  CX = 248; CY = 226;      // 玫瑰图圆心
  RMAX = 158;              // 40 辆车对应的半径
  RSCALE = 40.0;

  COST_PORT = 1500;        // 一个口 1500 元
  COST_METER = 3000;       // 分时电表 + 补贴申报

type
  TLayaChargerForm = class(TForm)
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

    FBase: array[0..23] of Integer;      // 原始需求（同时在充的车数）
    FDem: array[0..23] of Integer;       // 当前方案下的需求
    FPorts: array[0..2] of Integer;      // 三档的充电口数
    FPeak: array[0..2] of Integer;       // 峰值需求
    FRatio: array[0..2] of Double;       // 峰值占用
    FWait: array[0..2] of Double;        // 平均等待（分）
    FCost: array[0..2] of Double;        // 投资
    FPeakHour: array[0..2] of Integer;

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
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  HueColor(const r: Double): TColor;
    function  HourText(const h: Integer): string;
    procedure Render;
    procedure DrawRose(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaChargerForm: TLayaChargerForm;

implementation

{$R *.dfm}

procedure TLayaChargerForm.SetupData;
var
  i: Integer;
begin
  FBase[0] := 3;  FBase[1] := 2;  FBase[2] := 2;  FBase[3] := 1;
  FBase[4] := 1;  FBase[5] := 2;  FBase[6] := 6;  FBase[7] := 10;
  FBase[8] := 9;  FBase[9] := 5;  FBase[10] := 3; FBase[11] := 3;
  FBase[12] := 4; FBase[13] := 3; FBase[14] := 2; FBase[15] := 2;
  FBase[16] := 3; FBase[17] := 6; FBase[18] := 14; FBase[19] := 26;
  FBase[20] := 34; FBase[21] := 30; FBase[22] := 20; FBase[23] := 10;

  FPorts[0] := 24;
  FPorts[1] := 32;
  FPorts[2] := 32;
  for i := 0 to 23 do FDem[i] := FBase[i];
end;

procedure TLayaChargerForm.Compute;
var
  h, m: Integer;
  d, cut: Integer;
begin
  for m := 0 to 2 do
    begin
      for h := 0 to 23 do FDem[h] := FBase[h];

      if m = 2 then
        begin
          // 分时电价：19-21 点不打折，22 点后半价 —— 三成的车改到后半夜
          cut := 0;
          for h := 19 to 21 do
            begin
              cut := cut + FDem[h] - Round(FDem[h] * 0.75);
              FDem[h] := Round(FDem[h] * 0.75);
            end;
          // 挪到凌晨 1-4 点（那里本来只有 1-2 辆）
          h := 1;
          while cut > 0 do
            begin
              FDem[h] := FDem[h] + 3;
              Dec(cut, 3);
              Inc(h);
              if h > 4 then h := 1;
            end;
        end;

      FPeakHour[m] := 0;
      FPeak[m] := 0;
      for h := 0 to 23 do
        if FDem[h] > FPeak[m] then
          begin
            FPeak[m] := FDem[h];
            FPeakHour[m] := h;
          end;

      FRatio[m] := FPeak[m] / FPorts[m];
      FWait[m] := Max(0, FRatio[m] - 1) * 50 + Max(0, FRatio[m] - 0.85) * 15;
      if m = 0 then FCost[0] := 0
      else if m = 1 then FCost[1] := (FPorts[1] - 24) * COST_PORT
      else FCost[2] := (FPorts[2] - 24) * COST_PORT + COST_METER;
    end;
  PickLocal;
end;

function TLayaChargerForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FRatio[m] <= 1.0 + 0.001) and (FWait[m] <= 10.0);
end;

procedure TLayaChargerForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FCost[m] < FCost[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FRatio[m] < FRatio[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaChargerForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 再加 8 个口';
    2: Result := '③ 加 8 口 + 分时电价';
  else
    Result := '① 现在 24 个口';
  end;
end;

function TLayaChargerForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'add8';
    2: Result := 'add8peak';
  else
    Result := 'keep';
  end;
end;

function TLayaChargerForm.HueColor(const r: Double): TColor;
begin
  if r <= 0.85 then Result := RGB(118, 178, 142)
  else if r <= 1.0 then Result := RGB(234, 198, 118)
  else Result := RGB(212, 108, 98);
end;

function TLayaChargerForm.HourText(const h: Integer): string;
begin
  Result := Format('%d', [h]);
end;

procedure TLayaChargerForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  峰值 %d 点要充 %d 辆 / %d 个口 = %.0f%%  ·  等 %.0f 分钟',
    [PlanName(FPlan), FPeakHour[FPlan], FPeak[FPlan], FPorts[FPlan], FRatio[FPlan] * 100, FWait[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '一圈 24 格 = 一天 24 小时，格子越长那一刻同时在充的车越多；中间虚线圈 = 充电口的容量，冲出去就是排队。');

  DrawRose(cv);
  DrawBars(cv);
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

procedure TLayaChargerForm.DrawRose(const cv: TCanvas);
const
  SPAN = 15.0;
var
  h, k, n: Integer;
  a0, a1, aa, r: Double;
  pts: array[0..7] of TPoint;
  capR, x1, y1: Integer;
  cap: Integer;
begin
  cap := FPorts[FPlan];

  // 同心参考圆
  cv.Pen.Color := RGB(238, 240, 244);
  for k := 1 to 4 do
    begin
      r := RMAX / 4 * k;
      cv.Brush.Style := bsClear;
      cv.Ellipse(Round(CX - r), Round(CY - r), Round(CX + r), Round(CY + r));
    end;

  // 24 格
  for h := 0 to 23 do
    begin
      a0 := -90 + h * SPAN + 1.2;
      a1 := a0 + SPAN - 2.4;
      r := FDem[h] / RSCALE * RMAX;
      if r < 3 then r := 3;

      n := 0;
      pts[n] := Point(CX, CY); Inc(n);
      pts[n] := Point(Round(CX + r * Cos(a0 * Pi / 180)), Round(CY + r * Sin(a0 * Pi / 180))); Inc(n);
      for k := 1 to 3 do
        begin
          aa := a0 + (a1 - a0) * k / 4;
          pts[n] := Point(Round(CX + r * Cos(aa * Pi / 180)), Round(CY + r * Sin(aa * Pi / 180))); Inc(n);
        end;
      pts[n] := Point(Round(CX + r * Cos(a1 * Pi / 180)), Round(CY + r * Sin(a1 * Pi / 180))); Inc(n);

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := HueColor(FDem[h] / cap);
      if FDem[h] / cap > 1.0 then cv.Brush.Color := RGB(212, 108, 98)
      else if FDem[h] / cap > 0.85 then cv.Brush.Color := RGB(234, 198, 118)
      else cv.Brush.Color := RGB(150, 196, 170);
      cv.Pen.Color := clWhite;
      cv.Polygon(Slice(pts, n));
    end;

  // 容量圈（虚线）
  capR := Round(cap / RSCALE * RMAX);
  cv.Pen.Color := RGB(90, 96, 110);
  cv.Brush.Style := bsClear;
  aa := -90;
  while aa < 270 do
    begin
      x1 := Round(CX + capR * Cos(aa * Pi / 180));
      y1 := Round(CY + capR * Sin(aa * Pi / 180));
      cv.MoveTo(x1, y1);
      aa := aa + 4;
      x1 := Round(CX + capR * Cos(aa * Pi / 180));
      y1 := Round(CY + capR * Sin(aa * Pi / 180));
      cv.LineTo(x1, y1);
      aa := aa + 4;
    end;

  // 容量标注
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 76, 90);
  cv.Brush.Style := bsClear;
  cv.TextOut(CX - 26, CY + capR + 4, Format('%d 个口', [cap]));

  // 时刻刻度
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(130, 134, 142);
  for k := 0 to 7 do
    begin
      h := k * 3;
      aa := (-90 + h * SPAN + SPAN / 2) * Pi / 180;
      x1 := Round(CX + (RMAX + 21) * Cos(aa));
      y1 := Round(CY + (RMAX + 21) * Sin(aa));
      cv.TextOut(x1 - 10, y1 - 8, Format('%d点', [h]));
    end;

  DrawLegend(cv);
end;

procedure TLayaChargerForm.DrawLegend(const cv: TCanvas);
var
  i, h: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(452, 62, '这一圈怎么看');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(80, 84, 92);
  cv.TextOut(452, 82, '· 格子越长，那一刻要充的车越多');
  cv.TextOut(452, 98, '· 虚线圈 = 充电口的总容量');
  cv.TextOut(452, 114, '· 冲出圈外的，都在排队或拎回家');
  cv.TextOut(452, 134, '绿 ≤85%   黄 85-100%   红 >100%');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(150, 196, 170);
  cv.FillRect(Rect(452, 152, 468, 164));
  cv.Brush.Color := RGB(234, 198, 118);
  cv.FillRect(Rect(500, 152, 516, 164));
  cv.Brush.Color := RGB(212, 108, 98);
  cv.FillRect(Rect(552, 152, 568, 164));
  cv.Brush.Style := bsClear;

  // 峰值时刻
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(186, 62, 56);
  cv.TextOut(452, 184, Format('最挤的一刻：%d 点', [FPeakHour[FPlan]]));
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(452, 202, Format('要充 %d 辆，只有 %d 个口', [FPeak[FPlan], FPorts[FPlan]]));
  cv.TextOut(452, 218, Format('缺口 %d 辆，等 %.0f 分钟', [FPeak[FPlan] - FPorts[FPlan], FWait[FPlan]]));

  // 一天的总量
  i := 0;
  for h := 0 to 23 do i := i + FDem[h];
  cv.Font.Size := 8;
  cv.TextOut(452, 240, Format('一天车·小时：%d', [i]));
  cv.TextOut(452, 256, Format('≈ %d 车次，每车 3-4 天充一次', [Round(i / 4)]));

  cv.Font.Color := RGB(150, 96, 60);
  cv.TextOut(452, 284, '推车上楼最常见的就是');
  cv.TextOut(452, 300, '19-22 点这几个格子。');

  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(452, 326, '注：分时电价不是涨价 ——');
  cv.TextOut(452, 342, '22:00 之后打到半价，夜里的');
  cv.TextOut(452, 358, '电本来就比白天便宜，物业');
  cv.TextOut(452, 374, '省下的比补出去的还多。');
end;

procedure TLayaChargerForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  mx: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 420, '三种做法：峰值占用（越短越好）');

  mx := 2.0;
  for m := 0 to 2 do
    begin
      y0 := 438 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FRatio[m] / mx * 300);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(212, 108, 98);
      cv.FillRect(Rect(150, y0, 150 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(150 + w + 6, y0 + 3, Format('%.0f%%  等 %.0f 分  投 %.1f 万',
        [FRatio[m] * 100, FWait[m], FCost[m] / 10000]));
    end;

  // 100% 线
  cv.Pen.Color := RGB(214, 108, 96);
  y0 := Round(150 + 1.0 / mx * 300);
  cv.MoveTo(y0, 434);
  cv.LineTo(y0, 516);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(198, 92, 80);
end;

procedure TLayaChargerForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00484848;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 526, '结论：24 个口撑不住 34 辆的晚高峰 —— 多出来的 10 辆在楼道里，不是在充电桩上。')
  else if FPlan = 1 then
    cv.TextOut(10, 526, Format('结论：加到 32 个口，峰值还是 %.0f%%，差 %.0f 个点 —— 关键不是桩不够，是全挤在同一小时。', [FRatio[1] * 100, (FRatio[1] - 1) * 100]))
  else
    cv.TextOut(10, 526, '结论：桩加到 32 个、再配上分时电价，峰值压到 80%，晚上不用排队，也没人拎电池上楼了。');

  cv.Font.Size := 8;
  cv.Font.Color := $00686868;
  cv.TextOut(10, 544, Format('判据：峰值占用 ≤100%% 且 平均等待 ≤10 分钟。① %.0f%% / %.0f 分；② %.0f%% / %.0f 分；③ %.0f%% / %.0f 分。',
    [FRatio[0] * 100, FWait[0], FRatio[1] * 100, FWait[1], FRatio[2] * 100, FWait[2]]));
end;

procedure TLayaChargerForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f%%', [FRatio[m] * 100]);
  lblV2.Caption := Format('%.0f 分', [FWait[m]]);
  lblV3.Caption := Format('%d 个', [FPorts[m]]);
  lblV4.Caption := Format('%.1f 万', [FCost[m] / 10000]);

  if OkPlan(m) then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FWait[m] <= 10 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这个小区' + sLineBreak +
    '· 320 户，180 辆电动车' + sLineBreak +
    '· 现在 3 组 × 8 = 24 个口' + sLineBreak +
    Format('· 晚高峰 %d 点要充 %d 辆', [FPeakHour[m], FPeak[m]]) + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 峰值占用 ≤100%' + sLineBreak +
    '· 平均等待 ≤10 分钟' + sLineBreak + sLineBreak +
    '三种做法' + sLineBreak +
    Format('① 现状 24 口：%.0f%% / %.0f 分', [FRatio[0] * 100, FWait[0]]) + sLineBreak +
    Format('② 加 8 口 32：%.0f%% / %.0f 分', [FRatio[1] * 100, FWait[1]]) + sLineBreak +
    Format('③ 32 口+分时：%.0f%% / %.0f 分', [FRatio[2] * 100, FWait[2]]);
end;

procedure TLayaChargerForm.SaveStatsCsv;
var
  sl: TStringList;
  h, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for h := 0 to 23 do
      sl.Add(Format('base_%d|%d', [h, FBase[h]]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('ports_%s|%d', [KeyOf(m), FPorts[m]]));
        sl.Add(Format('peak_%s|%d', [KeyOf(m), FPeak[m]]));
        sl.Add(Format('peak_hour_%s|%d', [KeyOf(m), FPeakHour[m]]));
        sl.Add(Format('ratio_%s|%.4f', [KeyOf(m), FRatio[m]]));
        sl.Add(Format('wait_%s|%.2f', [KeyOf(m), FWait[m]]));
        sl.Add(Format('cost_%s|%.0f', [KeyOf(m), FCost[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaChargerForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaChargerForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaChargerForm.AttachService;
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

procedure TLayaChargerForm.AttachWork;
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

procedure TLayaChargerForm.AttachDone;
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

procedure TLayaChargerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaChargerForm.btnAdviceClick(Sender: TObject);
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
    'A residential compound has 320 households and 180 electric bikes. The property manager ' +
    'installed 24 charging sockets. Demand is almost flat during the day but explodes in the ' +
    'evening: at %d o clock about %d bikes want to charge at the same time, while 24 sockets ' +
    'can only serve 24. People who cannot get a socket carry the battery up to their flats, ' +
    'which is a fire hazard. ' +
    'Option keep: stay at 24 sockets. This is not acceptable - the property already got a fire ' +
    'inspection warning about batteries carried upstairs, the peak load is %d bikes, ' +
    '%.0f percent of capacity, and residents wait about %.0f minutes. ' +
    'Option add8: add 8 more sockets for 12000 CNY, peak load becomes %.0f percent, waiting ' +
    '%.0f minutes - still above 100 percent. ' +
    'Option add8peak: add the same 8 sockets plus a time-of-use tariff (half price after 22:00) ' +
    'for 3000 CNY more. The engineer points out that sockets alone cannot fix this, because the ' +
    'demand is squeezed into one hour; the tariff moves about a quarter of the evening charging ' +
    'to the early morning when the grid is idle and the price is low, so peak load becomes ' +
    '%.0f percent and waiting %.0f minutes, and the property saves more on night power than it ' +
    'gives away in the discount. ' +
    'The property manager needs peak load at or below 100 percent and waiting at or below 10 ' +
    'minutes, while spending as little as possible. Question: which option should he take?',
    [FPeakHour[0], FPeak[0], FPeak[0], FRatio[0] * 100, FWait[0],
     FRatio[1] * 100, FWait[1], FRatio[2] * 100, FWait[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the option the property manager should take.');
  LayaChoiceOption(FQuestions.O['act'], 'keep',
    'Keep 24 sockets - the fire inspection already warned about batteries carried upstairs, ' +
    'peak stays at 142 percent');
  LayaChoiceOption(FQuestions.O['act'], 'add8',
    'Add 8 sockets only - waiting drops a lot but the peak is still 106 percent, over capacity');
  LayaChoiceOption(FQuestions.O['act'], 'add8peak',
    'Add 8 sockets plus a time-of-use tariff - peak falls to 81 percent and waiting to zero, ' +
    'the only option that meets both targets');

  mi := 2;
  if FKey = 'keep' then mi := 0
  else if FKey = 'add8' then mi := 1;
  LogLine(Format('advice    : 本机 %s → %.0f%% / %.0f 分 / %.1f 万（达标 %d）',
    [FKey, FRatio[mi] * 100, FWait[mi], FCost[mi] / 10000, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算这 24 小时…', '一天 24 格 × 三种做法');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaChargerForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaChargerForm.AdviceDone;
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

  mi := 0;
  if key = 'add8' then mi := 1
  else if key = 'add8peak' then mi := 2;

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由物业最后定';

  // 判完回到"最终采用"的那一档（本机规则）
  mi := 2;
  if FKey = 'keep' then mi := 0
  else if FKey = 'add8' then mi := 1;
  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaChargerForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → %.0f%% / %.0f 分 / %.1f 万',
    [PlanName(FPlan), FRatio[FPlan] * 100, FWait[FPlan], FCost[FPlan] / 10000]));
end;

procedure TLayaChargerForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 24 小时同时在充的车数（0..23）');
        LogLine(Format('selftest  : %d %d %d %d %d %d %d %d %d %d %d %d',
          [FBase[0], FBase[1], FBase[2], FBase[3], FBase[4], FBase[5],
           FBase[6], FBase[7], FBase[8], FBase[9], FBase[10], FBase[11]]));
        LogLine(Format('selftest  : %d %d %d %d %d %d %d %d %d %d %d %d',
          [FBase[12], FBase[13], FBase[14], FBase[15], FBase[16], FBase[17],
           FBase[18], FBase[19], FBase[20], FBase[21], FBase[22], FBase[23]]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → %d 口，峰值 %d 辆（%d 点）= %.0f%%，等 %.0f 分，投 %.0f 元（达标 %d）',
            [PlanName(m), FPorts[m], FPeak[m], FPeakHour[m], FRatio[m] * 100, FWait[m], FCost[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
        Compute;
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
            Halt(2);
          end;
      end;
    end;
end;

procedure TLayaChargerForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 0;
  FKey := 'add8peak';

  Caption := '小区 24 个充电口，晚上不够用（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  Compute;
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

  LogLine(Format('start     : ①%.0f%% / ②%.0f%% / ③%.0f%%（本机 %s）',
    [FRatio[0] * 100, FRatio[1] * 100, FRatio[2] * 100, FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaChargerForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaChargerForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaChargerForm.BuildUi;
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
      Caption := '小区 24 个充电口，晚上不够用';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：320 户的小区，180 辆电动车。物业装了 3 组 × 8 = 24 个充电口，白天基本没人用，' +
        '晚上 19-21 点能排到楼道里。等不上的就把电池拎上楼 —— 这是消防通报里最常见的那句话。' +
        '一格一个小时，格子冲出虚线圈的那几格，就是隐患本身。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种做法间切 → ② 【连接服务】 → ③ 【让 laya 判】该怎么做';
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
      Caption := '24 小时玫瑰图（半径 = 同时在充的车数）/ 三档峰值占用 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '峰值占用'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '平均等待'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '充电口'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '投资'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 274; Height := 28;
      Caption := '让 laya 判：该怎么做'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 336; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070; Caption := '';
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
end;

procedure TLayaChargerForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaChargerForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
