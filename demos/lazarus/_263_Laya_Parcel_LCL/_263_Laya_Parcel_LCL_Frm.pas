unit _263_Laya_Parcel_LCL_Frm;
// ============================================================================
//  _263_Laya_Parcel - the parcel station bursts at 618, boxes reach the door
//
//  A neighbourhood parcel station handles about 800 parcels a day with 2 staff.
//  On the three days of the 618 festival the volume jumps to 2600, the shelves
//  fill up, boxes go on the floor, the pickup queue reaches the street, and lost
//  parcels and complaints arrive together. The owner asks: hire and rent space
//  all year, or only for the peak?
//
//  Visual: a 42 day calendar heat map. One cell is one day, colour is parcels
//  arrived divided by what the station can handle. The red cells are the days it
//  burst - a dozen days a year, enough to destroy the reputation.
//
//  Port notes: RGB() -> MakeRGB(); sLineBreak -> LineEnding; UI from the .lfm.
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

  NW = 6;                    // 6 weeks
  ND = 7;                    // 7 days
  NDAY = NW * ND;            // 42 days

  GX0 = 76; GY0 = 96;        // top left of the first cell
  CW = 46; CH = 38;          // cell size
  GAP = 4;

  YEAR_PARCEL = 300000;      // 300 thousand parcels a year

type
  TLayaParcelForm = class(TForm)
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

    FVol: array[0..NDAY-1] of Integer;         // parcels arrived per day
    FCap: array[0..2] of Integer;              // daily capacity per plan
    FPeak: array[0..2] of Integer;
    FRatio: array[0..2] of Double;
    FStay: array[0..2] of Double;              // days of backlog at peak
    FCost: array[0..2] of Double;              // annual cost

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  CostStr(const V: Double): string;
    function  HueColor(const r: Double): TColor;
    procedure Render;
    procedure DrawHeat(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
  LayaParcelForm: TLayaParcelForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

procedure TLayaParcelForm.SetupData;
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

  FCap[0] := 1500;    // today: 2 staff and the current shelves
  FCap[1] := 2600;    // all year: one more person, rent 200 sqm
  FCap[2] := 2800;    // elastic: rent only for the promotions
end;

procedure TLayaParcelForm.Compute;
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
      else if m = 1 then FCost[1] := 84000    // one person 60000 + space 24000
      else FCost[2] := 32000;                  // two promotions at 16000 each
    end;
  PickLocal;
end;

function TLayaParcelForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FRatio[m] <= 1.0 + 0.001) and (FCost[m] <= 40000 + 0.001);
end;

procedure TLayaParcelForm.PickLocal;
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

function TLayaParcelForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 常年加人加场地';
    2: Result := '③ 大促前弹性租';
  else
    Result := '① 不准备，硬扛';
  end;
end;

function TLayaParcelForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'always';
    2: Result := 'elastic';
  else
    Result := 'asis';
  end;
end;

function TLayaParcelForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'always' then Result := 1
  else if k = 'elastic' then Result := 2
  else Result := 0;
end;

function TLayaParcelForm.CostStr(const V: Double): string;
begin
  if V < 500 then Result := '0 元'
  else Result := Format('%.1f 万', [V / 10000]);
end;

function TLayaParcelForm.HueColor(const r: Double): TColor;
begin
  if r <= 0.70 then Result := MakeRGB(152, 196, 172)
  else if r <= 1.00 then Result := MakeRGB(234, 198, 118)
  else Result := MakeRGB(212, 108, 98);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaParcelForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  日处理 %d 件  ·  峰值 %d 件 = %.0f%%  ·  旺季滞留 %.1f 天',
    [PlanName(FPlan), FCap[FPlan], FPeak[FPlan], FRatio[FPlan] * 100, FStay[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '42 天日历，一格一天：颜色 = 当天到件 ÷ 当天能处理的量。绿=轻松，黄=满负荷，红=爆仓（货堆到门口）。');

  FStage := 'heat';
  DrawHeat(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaParcelForm.DrawHeat(const cv: TCanvas);
var
  w, d, i, x, y, v: Integer;
  r: Double;
  names: array[0..6] of string;
begin
  names[0] := '一'; names[1] := '二'; names[2] := '三'; names[3] := '四';
  names[4] := '五'; names[5] := '六'; names[6] := '日';

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(150, 154, 160);
  cv.Brush.Style := bsClear;
  for d := 0 to ND - 1 do
    cv.TextOut(GX0 + d * (CW + GAP) + 14, GY0 - 20, names[d]);

  cv.Font.Size := 8;
  cv.Font.Style := [];
  for w := 0 to NW - 1 do
    if w = 3 then
      begin
        cv.Font.Style := [fsBold];
        cv.Font.Color := MakeRGB(176, 92, 62);
        cv.TextOut(24, GY0 + w * (CH + GAP) + 12, '618');
        cv.Font.Style := [];
        cv.Font.Color := MakeRGB(150, 154, 160);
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
        if r > 1.0 then cv.Font.Color := MakeRGB(255, 250, 248)
        else cv.Font.Color := MakeRGB(58, 62, 70);
        cv.Brush.Style := bsClear;
        if v >= 1000 then
          cv.TextOut(x + 5, y + 11, Format('%.1fk', [v / 1000]))
        else
          cv.TextOut(x + 12, y + 11, Format('%d', [v]));

        // over-capacity cells get a dark corner frame
        if r > 1.0 then
          begin
            cv.Pen.Color := MakeRGB(150, 44, 36);
            cv.Pen.Width := 2;
            cv.Brush.Style := bsClear;
            cv.Rectangle(x + 1, y + 1, x + CW - 1, y + CH - 1);
            cv.Pen.Width := 1;
          end;
      end;
end;

procedure TLayaParcelForm.DrawLegend(const cv: TCanvas);
var
  i, mx, mn: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(436, 96, '颜色怎么读');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(80, 84, 92);
  cv.TextOut(436, 116, '绿 ≤70%  很轻松');
  cv.TextOut(436, 132, '黄 70-100%  满负荷');
  cv.TextOut(436, 148, '红 >100%  爆仓');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(152, 196, 172);
  cv.FillRect(Rect(436, 168, 452, 180));
  cv.Brush.Color := MakeRGB(234, 198, 118);
  cv.FillRect(Rect(436, 184, 452, 196));
  cv.Brush.Color := MakeRGB(212, 108, 98);
  cv.FillRect(Rect(436, 200, 452, 212));
  cv.Brush.Style := bsClear;

  // peak and trough
  mx := 0; mn := 99999;
  for i := 0 to NDAY - 1 do
    begin
      if FVol[i] > mx then mx := FVol[i];
      if FVol[i] < mn then mn := FVol[i];
    end;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(186, 62, 56);
  cv.TextOut(436, 236, Format('峰值 %d 件', [mx]));
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(436, 254, Format('谷值 %d 件，差 %.1f 倍', [mn, mx / mn]));
  cv.TextOut(436, 270, '一年只有 3 天真正爆');

  cv.Font.Color := MakeRGB(150, 96, 60);
  cv.TextOut(436, 296, '这 3 天赔掉的：');
  cv.TextOut(436, 312, '· 丢件赔付 ~2000 元');
  cv.TextOut(436, 328, '· 投诉罚款 + 差评');
  cv.TextOut(436, 344, '· 取件排队排到马路上');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(140, 144, 150);
  cv.TextOut(436, 372, '爆仓不是"量太大"，');
  cv.TextOut(436, 388, '是"能力是一条直线，');
  cv.TextOut(436, 404, '需求是一个尖峰"。');
end;

procedure TLayaParcelForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  mx: Double;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 416, '三种做法：峰值占用（条越短越好，红线 100%）');

  mx := 2.0;
  for m := 0 to 2 do
    begin
      y0 := 434 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FRatio[m] / mx * 262);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(212, 108, 98);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.0f%%   ·   %s   ·   滞留 %.1f 天',
        [FRatio[m] * 100, CostStr(FCost[m]), FStay[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := Round(180 + 1.0 / mx * 262);
  cv.MoveTo(y0, 430);
  cv.LineTo(y0, 508);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(198, 92, 80);
  cv.TextOut(y0 - 12, 416, '100%');
end;

procedure TLayaParcelForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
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

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaParcelForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f%%', [FRatio[m] * 100]);
  lblV2.Caption := CostStr(FCost[m]);
  lblV3.Caption := Format('%.1f 天', [FStay[m]]);
  lblV4.Caption := Format('%.2f 元', [FCost[m] / YEAR_PARCEL]);

  if OkPlan(m) then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FCost[m] <= 40000 then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这个驿站' + LineEnding +
    '· 1400 户，2 个店员' + LineEnding +
    '· 平时 800 件，618 冲 2600' + LineEnding +
    '· 一年 30 万件' + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 峰值占用 ≤100%' + LineEnding +
    '· 年成本 ≤4 万' + LineEnding + LineEnding +
    '弹性怎么算' + LineEnding +
    '· 618 / 双11 各 1.6 万' + LineEnding +
    '· 临场 200 平 × 10 天' + LineEnding +
    '· 临时工 2 人 × 10 天';
end;

procedure TLayaParcelForm.SaveStatsCsv;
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaParcelForm.SaveScreenshot;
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

procedure TLayaParcelForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaParcelForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaParcelForm.AttachService;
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

procedure TLayaParcelForm.AttachWork;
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

procedure TLayaParcelForm.AttachDone;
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

procedure TLayaParcelForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaParcelForm.btnAdviceClick(Sender: TObject);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → %.0f%% / %.1f 万 / 滞留 %.1f 天（达标 %d）',
    [FKey, FRatio[mi] * 100, FCost[mi] / 10000, FStay[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种做法…）';
  TLayaBusy.Show(Self, '正在算 42 天…', '6 周 × 7 天 × 三种做法');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaParcelForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaParcelForm.AdviceDone;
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
      FTopProb := p;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaParcelForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → %.0f%% / %.1f 万', [PlanName(FPlan), FRatio[FPlan] * 100, FCost[FPlan] / 10000]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaParcelForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaParcelForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'elastic';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    SetupData;
    Compute;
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

    LogLine(Format('start     : ①%.0f%% / ②%.0f%% / ③%.0f%%（本机 %s）',
      [FRatio[0] * 100, FRatio[1] * 100, FRatio[2] * 100, FKey]));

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

procedure TLayaParcelForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaParcelForm.FormDestroy(Sender: TObject);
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

procedure TLayaParcelForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaParcelForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
