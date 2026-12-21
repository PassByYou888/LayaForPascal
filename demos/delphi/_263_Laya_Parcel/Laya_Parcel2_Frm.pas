unit Laya_Parcel2_Frm;
// ============================================================================
//  _263_Laya_Parcel - 快递驿站 618 爆仓，货堆到门口
//
//  痛点：小区驿站，平时一天 800 多件，两个人分拣。618 那三天冲到 2600 件，
//  货架满了就往地上堆，取件的人排队到马路上，丢件、投诉一起上来。
//  老板的问题是：临时加人加场地，还是常年养着？
//
//  视觉：42 天日历热力图。一格一天，颜色是"当天到件 ÷ 能处理的量"。
//  红的那几格就是爆仓日 —— 一年只有十几天，但足够把口碑砸掉。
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

  NW = 6;                    // 6 周
  ND = 7;                    // 7 天
  NDAY = NW * ND;            // 42 天

  GX0 = 76; GY0 = 96;        // 第一格左上
  CW = 46; CH = 38;          // 格子
  GAP = 4;

  YEAR_PARCEL = 300000;      // 一年 30 万件

type
  TLayaParcel2Form = class(TForm)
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

    FVol: array[0..NDAY-1] of Integer;         // 每天到件量
    FCap: array[0..2] of Integer;              // 三档日处理能力
    FPeak: array[0..2] of Integer;
    FRatio: array[0..2] of Double;
    FStay: array[0..2] of Double;              // 旺季滞留天数
    FCost: array[0..2] of Double;              // 年成本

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
    function  CostStr(const V: Double): string;
    function  HueColor(const r: Double): TColor;
    procedure Render;
    procedure DrawHeat(const cv: TCanvas);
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
  LayaParcel2Form: TLayaParcel2Form;

implementation

{$R *.dfm}

procedure TLayaParcel2Form.SetupData;
const
  V: array[0..NDAY-1] of Integer =
    (820, 850, 800, 830, 900, 1150, 1080,
     810, 840, 790, 860, 880, 1120, 1100,
     950, 1000, 1050, 1200, 1500, 1800, 1700,
     2200, 2400, 2600, 2200, 1600, 1250, 1150,
     1450, 1500, 1300, 1100, 980, 1180, 1120,
     860, 880, 830, 870, 900, 1140, 1090);
var
  i: Integer;
begin
  for i := 0 to NDAY - 1 do FVol[i] := V[i];

  FCap[0] := 1500;    // 现状：2 人 + 现有货架
  FCap[1] := 2600;    // 常年加 1 人 + 租 200 平
  FCap[2] := 2800;    // 大促前弹性租
end;

procedure TLayaParcel2Form.Compute;
var
  m, i: Integer;
begin
  for m := 0 to 2 do
    begin
      FPeak[m] := 0;
      for i := 0 to NDAY - 1 do
        if FVol[i] > FPeak[m] then FPeak[m] := FVol[i];
      FRatio[m] := FPeak[m] / FCap[m];

      if FRatio[m] <= 1.0 then FStay[m] := 0
      else if m = 0 then FStay[m] := 3.0
      else FStay[m] := 0.5;

      if m = 0 then FCost[0] := 0
      else if m = 1 then FCost[1] := 84000    // 1 人 6 万 + 场地 2.4 万
      else FCost[2] := 32000;                  // 两次大促各 1.6 万
    end;
  PickLocal;
end;

function TLayaParcel2Form.OkPlan(const m: Integer): Boolean;
begin
  Result := (FRatio[m] <= 1.0 + 0.001) and (FCost[m] <= 40000 + 0.001);
end;

procedure TLayaParcel2Form.PickLocal;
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

function TLayaParcel2Form.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 常年加人加场地';
    2: Result := '③ 大促前弹性租';
  else
    Result := '① 不准备，硬扛';
  end;
end;

function TLayaParcel2Form.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'always';
    2: Result := 'elastic';
  else
    Result := 'asis';
  end;
end;

function TLayaParcel2Form.CostStr(const V: Double): string;
begin
  if V < 500 then Result := '0 元'
  else Result := Format('%.1f 万', [V / 10000]);
end;

function TLayaParcel2Form.HueColor(const r: Double): TColor;
begin
  if r <= 0.70 then Result := RGB(152, 196, 172)
  else if r <= 1.00 then Result := RGB(234, 198, 118)
  else Result := RGB(212, 108, 98);
end;

procedure TLayaParcel2Form.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  日处理 %d 件  ·  峰值 %d 件 = %.0f%%  ·  旺季滞留 %.1f 天',
    [PlanName(FPlan), FCap[FPlan], FPeak[FPlan], FRatio[FPlan] * 100, FStay[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '42 天日历，一格一天：颜色 = 当天到件 ÷ 当天能处理的量。绿=轻松，黄=满负荷，红=爆仓（货堆到门口）。');

  DrawHeat(cv);
  DrawLegend(cv);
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

procedure TLayaParcel2Form.DrawHeat(const cv: TCanvas);
var
  w, d, i, x, y, v: Integer;
  r: Double;
  names: array[0..6] of string;
begin
  names[0] := '一'; names[1] := '二'; names[2] := '三'; names[3] := '四';
  names[4] := '五'; names[5] := '六'; names[6] := '日';

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(150, 154, 160);
  cv.Brush.Style := bsClear;
  for d := 0 to ND - 1 do
    cv.TextOut(GX0 + d * (CW + GAP) + 14, GY0 - 20, names[d]);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  for w := 0 to NW - 1 do
    if w = 3 then
      begin
        cv.Font.Style := [fsBold];
        cv.Font.Color := RGB(176, 92, 62);
        cv.TextOut(24, GY0 + w * (CH + GAP) + 12, '618');
        cv.Font.Style := [];
        cv.Font.Color := RGB(150, 154, 160);
      end
    else
      cv.TextOut(24, GY0 + w * (CH + GAP) + 12, Format('W%d', [w + 1]));

  for w := 0 to NW - 1 do
    for d := 0 to ND - 1 do
      begin
        i := w * ND + d;
        v := FVol[i];
        r := v / FCap[FPlan];
        x := GX0 + d * (CW + GAP);
        y := GY0 + w * (CH + GAP);

        cv.Brush.Style := bsSolid;
        cv.Brush.Color := HueColor(r);
        cv.Pen.Style := psClear;
        cv.FillRect(Rect(x, y, x + CW, y + CH));
        cv.Pen.Style := psSolid;

        cv.Font.Size := 8;
        cv.Font.Style := [fsBold];
        if r > 1.0 then cv.Font.Color := RGB(255, 250, 248)
        else cv.Font.Color := RGB(58, 62, 70);
        cv.Brush.Style := bsClear;
        if v >= 1000 then
          cv.TextOut(x + 5, y + 11, Format('%.1fk', [v / 1000]))
        else
          cv.TextOut(x + 12, y + 11, Format('%d', [v]));

        // 超容量的那几格加个角标
        if r > 1.0 then
          begin
            cv.Pen.Color := RGB(150, 44, 36);
            cv.Pen.Width := 2;
            cv.Brush.Style := bsClear;
            cv.Rectangle(x + 1, y + 1, x + CW - 1, y + CH - 1);
            cv.Pen.Width := 1;
          end;
      end;
end;

procedure TLayaParcel2Form.DrawLegend(const cv: TCanvas);
var
  i, mx, mn: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(436, 96, '颜色怎么读');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(80, 84, 92);
  cv.TextOut(436, 116, '绿 ≤70%  很轻松');
  cv.TextOut(436, 132, '黄 70-100%  满负荷');
  cv.TextOut(436, 148, '红 >100%  爆仓');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(152, 196, 172);
  cv.FillRect(Rect(436, 168, 452, 180));
  cv.Brush.Color := RGB(234, 198, 118);
  cv.FillRect(Rect(436, 184, 452, 196));
  cv.Brush.Color := RGB(212, 108, 98);
  cv.FillRect(Rect(436, 200, 452, 212));
  cv.Brush.Style := bsClear;

  // 峰值 / 谷值
  mx := 0; mn := 99999;
  for i := 0 to NDAY - 1 do
    begin
      if FVol[i] > mx then mx := FVol[i];
      if FVol[i] < mn then mn := FVol[i];
    end;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(186, 62, 56);
  cv.TextOut(436, 236, Format('峰值 %d 件', [mx]));
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(436, 254, Format('谷值 %d 件，差 %.1f 倍', [mn, mx / mn]));
  cv.TextOut(436, 270, '一年只有 3 天真正爆');

  cv.Font.Color := RGB(150, 96, 60);
  cv.TextOut(436, 296, '这 3 天赔掉的：');
  cv.TextOut(436, 312, '· 丢件赔付 ~2000 元');
  cv.TextOut(436, 328, '· 投诉罚款 + 差评');
  cv.TextOut(436, 344, '· 取件排队排到马路上');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(140, 144, 150);
  cv.TextOut(436, 372, '爆仓不是"量太大"，');
  cv.TextOut(436, 388, '是"能力是一条直线，');
  cv.TextOut(436, 404, '需求是一个尖峰"。');
end;

procedure TLayaParcel2Form.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  mx: Double;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 416, '三种做法：峰值占用（条越短越好，红线 100%）');

  mx := 2.0;
  for m := 0 to 2 do
    begin
      y0 := 434 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FRatio[m] / mx * 262);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(212, 108, 98);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.0f%%   ·   %s   ·   滞留 %.1f 天',
        [FRatio[m] * 100, CostStr(FCost[m]), FStay[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := Round(180 + 1.0 / mx * 262);
  cv.MoveTo(y0, 430);
  cv.LineTo(y0, 508);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(198, 92, 80);
  cv.TextOut(y0 - 12, 416, '100%');
end;

procedure TLayaParcel2Form.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00686868;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 512, '结论：一年就 3 天爆，但那 3 天丢的件、挨的投诉，远不是省下那 3 万块能抵的。')
  else if FPlan = 1 then
    cv.TextOut(10, 512, '结论：常年加 1 人 + 租 200 平，峰值刚好压到 100% —— 可剩下 350 天，这些人和场地都在白养。')
  else
    cv.TextOut(10, 512, '结论：平常照旧，大促前 10 天租临场 + 2 个临时工，峰值压到 93%，成本只有常年的四成。');

  cv.Font.Size := 8;
  cv.TextOut(10, 528, '判据：峰值 ≤100% 且 年成本 ≤4 万。① 173% 且滞留 3 天；② 100% 但 8.4 万；③ 93% / 3.2 万 —— 只有 ③ 两条都过。');
  cv.TextOut(10, 542, '为什么不该常年加人：弹性只需尖峰那十几天，剩下 350 天多出来的人手是纯成本；尖峰又完全可预测。');
end;

procedure TLayaParcel2Form.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f%%', [FRatio[m] * 100]);
  lblV2.Caption := CostStr(FCost[m]);
  lblV3.Caption := Format('%.1f 天', [FStay[m]]);
  lblV4.Caption := Format('%.2f 元', [FCost[m] / YEAR_PARCEL]);

  if OkPlan(m) then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FCost[m] <= 40000 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这个驿站' + sLineBreak +
    '· 1400 户，2 个店员' + sLineBreak +
    '· 平时 800 件，618 冲 2600' + sLineBreak +
    '· 一年 30 万件' + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 峰值占用 ≤100%' + sLineBreak +
    '· 年成本 ≤4 万' + sLineBreak + sLineBreak +
    '弹性怎么算' + sLineBreak +
    '· 618 / 双11 各 1.6 万' + sLineBreak +
    '· 临场 200 平 × 10 天' + sLineBreak +
    '· 临时工 2 人 × 10 天';
end;

procedure TLayaParcel2Form.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for i := 0 to NDAY - 1 do
      sl.Add(Format('vol_%d|%d', [i, FVol[i]]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('cap_%s|%d', [KeyOf(m), FCap[m]]));
        sl.Add(Format('peak_%s|%d', [KeyOf(m), FPeak[m]]));
        sl.Add(Format('ratio_%s|%.4f', [KeyOf(m), FRatio[m]]));
        sl.Add(Format('stay_%s|%.1f', [KeyOf(m), FStay[m]]));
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

procedure TLayaParcel2Form.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaParcel2Form.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaParcel2Form.AttachService;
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

procedure TLayaParcel2Form.AttachWork;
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

procedure TLayaParcel2Form.AttachDone;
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

procedure TLayaParcel2Form.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaParcel2Form.btnAdviceClick(Sender: TObject);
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
    'A neighbourhood parcel station serves 1400 households with 2 staff. On a normal day it ' +
    'handles about 800 parcels; the shelves and the two staff can absorb up to 1500 a day. ' +
    'During the June 18 shopping festival the daily volume jumps: 2200, 2400 and 2600 parcels ' +
    'on three consecutive days, then decays back over the following week. The same happens ' +
    'during Double 11. ' +
    'When volume exceeds capacity, parcels are stacked on the floor, the pickup queue reaches ' +
    'the street, and parcels get lost: the three peak days cost roughly 2000 CNY in compensation ' +
    'plus fines and bad reviews, and it takes about 3 days to clear the backlog. ' +
    'Option asis: keep 2 staff and the current shelves, capacity 1500 a day, peak load %.0f ' +
    'percent, 3 days of backlog, no extra cost. ' +
    'Option always: hire one more person and rent 200 square metres all year, capacity 2600 a ' +
    'day, peak load %.0f percent, cost 84000 CNY a year, but the extra capacity sits idle for ' +
    '350 days. ' +
    'Option elastic: run normally the rest of the year and only rent space and hire 2 temporary ' +
    'workers for 10 days before each big promotion, capacity 2800 a day, peak load %.0f percent, ' +
    'cost 16000 CNY per promotion, 2 promotions a year, 32000 CNY total. ' +
    'The owner wants peak load at or below 100 percent and annual cost at or below 40000 CNY. ' +
    'Question: which staffing plan should he choose?',
    [FRatio[0] * 100, FRatio[1] * 100, FRatio[2] * 100]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the staffing plan the parcel station owner should choose.');
  LayaChoiceOption(FQuestions.O['act'], 'asis',
    'Keep 2 staff all year, accept 3 days of overflow and the resulting lost parcels and complaints');
  LayaChoiceOption(FQuestions.O['act'], 'always',
    'Hire one more person and rent extra space all year, which meets the peak but costs 84000 ' +
    'and stays idle 350 days');
  LayaChoiceOption(FQuestions.O['act'], 'elastic',
    'Stay lean all year but rent space and hire temporary workers for 10 days before each big ' +
    'promotion, the only option that meets both the peak and the 40000 budget');

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'always' then mi := 1;
  LogLine(Format('advice    : 本机 %s → %.0f%% / %.1f 万 / 滞留 %.1f 天（达标 %d）',
    [FKey, FRatio[mi] * 100, FCost[mi] / 10000, FStay[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种做法…）';
  TLayaBusy.Show(Self, '正在算 42 天…', '6 周 × 7 天 × 三种做法');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaParcel2Form.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaParcel2Form.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由老板最后定';

  mi := 2;
  if FKey = 'asis' then mi := 0
  else if FKey = 'always' then mi := 1;
  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaParcel2Form.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → %.0f%% / %.1f 万', [PlanName(FPlan), FRatio[FPlan] * 100, FCost[FPlan] / 10000]));
end;

procedure TLayaParcel2Form.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 42 天到件量（周 × 7）');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 能力 %d，峰值 %d = %.0f%%，滞留 %.1f 天，年成本 %.0f（达标 %d）',
            [PlanName(m), FCap[m], FPeak[m], FRatio[m] * 100, FStay[m], FCost[m], Ord(OkPlan(m))]));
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

procedure TLayaParcel2Form.FormCreate(Sender: TObject);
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
  FKey := 'elastic';

  Caption := '快递驿站 618 爆仓，货堆到门口（VCL）';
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

procedure TLayaParcel2Form.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaParcel2Form.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaParcel2Form.BuildUi;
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
      Caption := '快递驿站 618 爆仓，货堆到门口';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：小区驿站，1400 户、2 个店员，平时一天 800 件，货架和 2 个人最多吃 1500 件/天。' +
        '618 那三天冲到 2600 件，货架满了就往地上堆，取件排队到马路上，丢件、投诉一起上来。' +
        '真问题不是"量太大"，而是"能力是一条直线，需求是一个尖峰" —— 一年只有十几天需要那条高的线。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种做法间切 → ② 【连接服务】 → ③ 【让 laya 判】该不该常年加人';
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
      Caption := '42 天日历热力图（颜色 = 到件 / 处理能力）/ 三种做法 / 结论';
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
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '年成本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '旺季滞留'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '每件成本'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：该不该常年加人'; OnClick := btnAdviceClick;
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

procedure TLayaParcel2Form.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaParcel2Form.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
