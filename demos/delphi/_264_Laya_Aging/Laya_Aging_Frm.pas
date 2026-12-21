unit Laya_Aging_Frm;
// ============================================================================
//  _264_Laya_Aging - 应收账款账龄，烂账在三层里越堆越厚
//
//  痛点：做工程配件的贸易公司，月销 300 万，账期 60 天。钱收不回来不是
//  "一下子全坏"，是先拖 30 天、再拖 90 天、最后变成 90 天以上收不动的。
//  财务每月看报表，看到的是"总应收 800 万"，看不到下面那一层在烂。
//
//  视觉：河流图（堆叠面积）。三层从下往上摞：0-30 天（还没到期）、
//  31-90 天（该催了）、90+ 天（已经在烂）。顶上那层红的就是烂账，
//  12 个月里它怎么越长越厚，一眼就看见。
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

  NMon = 12;
  RX0 = 76; RSTEP = 38.2;      // 12 个月横坐标
  RY0 = 372; RY1 = 88;         // y=0 与 y=900 万
  RMAX = 900.0;

  CAP_RATE = 0.06;             // 资金年化成本 6%
  BAD_RATE = 0.30;             // 90+ 里 30% 收不回来

type
  TLayaAgingForm = class(TForm)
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

    FA, FB, FC: array[0..NMon-1] of Double;     // 当月 [方案] 的三层（万元）
    FBaseA, FBaseB, FBaseC: array[0..NMon-1] of Double;  // 方案① 基准

    FOver: array[0..2] of Double;      // 90+ 占比
    FBad: array[0..2] of Double;       // 坏账准备
    FTotal: array[0..2] of Double;     // 年末总应收
    FCost2: array[0..2] of Double;     // 催收成本
    FZero: array[0..NMon-1] of Double;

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
    procedure FillPlan(const m: Integer);
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  CostStr(const V: Double): string;
    function  YOf(const V: Double): Integer;
    function  XOf(const I: Integer): Integer;
    procedure Render;
    procedure DrawRiver(const cv: TCanvas);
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
  LayaAgingForm: TLayaAgingForm;

implementation

{$R *.dfm}

procedure TLayaAgingForm.SetupData;
const
  A: array[0..NMon-1] of Double =
    (300, 240, 280, 300, 310, 320, 315, 305, 340, 345, 330, 310);
  B0: array[0..NMon-1] of Double =
    (250, 255, 258, 262, 265, 268, 270, 272, 275, 278, 280, 282);
  C0: array[0..NMon-1] of Double =
    (50, 60, 72, 86, 100, 117, 135, 156, 175, 197, 220, 246);
var
  i: Integer;
begin
  for i := 0 to NMon - 1 do
    begin
      FBaseA[i] := A[i];
      FBaseB[i] := B0[i];
      FBaseC[i] := C0[i];
    end;
end;

procedure TLayaAgingForm.FillPlan(const m: Integer);
var
  i: Integer;
begin
  for i := 0 to NMon - 1 do
    begin
      FA[i] := FBaseA[i];
      case m of
        1: begin
             FB[i] := FBaseB[i] - i * 2.0;
             FC[i] := 55 + 0.5 * Sin(i * 0.9);
           end;
        2: begin
             FB[i] := 250 - i * 5.9;
             FC[i] := 50 - i * 3.8;
             if FC[i] < 6 then FC[i] := 6;
           end;
      else
        begin
          FB[i] := FBaseB[i];
          FC[i] := FBaseC[i];
        end;
      end;
    end;
end;

procedure TLayaAgingForm.Compute;
var
  m, i: Integer;
  tc: Double;
begin
  for m := 0 to 2 do
    begin
      FillPlan(m);
      FTotal[m] := FA[NMon-1] + FB[NMon-1] + FC[NMon-1];
      tc := FC[NMon-1];
      if FTotal[m] > 0 then
        begin
          FOver[m] := tc / FTotal[m] * 100;
          FBad[m] := tc * BAD_RATE;
        end
      else
        begin
          FOver[m] := 0;
          FBad[m] := 0;
        end;
      case m of
        1: FCost2[m] := 10000;
        2: FCost2[m] := 60000;
      else
        FCost2[m] := 0;
      end;
    end;
  FillPlan(FPlan);
  PickLocal;
end;

function TLayaAgingForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FOver[m] <= 8.0 + 0.001) and (FBad[m] <= 30.0 + 0.001);
end;

procedure TLayaAgingForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FCost2[m] < FCost2[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FOver[m] < FOver[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaAgingForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 群发短信催';
    2: Result := '③ 分级催收';
  else
    Result := '① 不催，等它自己回';
  end;
end;

function TLayaAgingForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'sms';
    2: Result := 'tiered';
  else
    Result := 'wait';
  end;
end;

function TLayaAgingForm.CostStr(const V: Double): string;
begin
  if V < 500 then Result := '0 元'
  else if V < 10000 then Result := Format('%.0f 元', [V])
  else Result := Format('%.1f 万', [V / 10000]);
end;

function TLayaAgingForm.YOf(const V: Double): Integer;
var
  t: Double;
begin
  t := V / RMAX;
  if t > 1 then t := 1;
  Result := Round(RY0 - t * (RY0 - RY1));
end;

function TLayaAgingForm.XOf(const I: Integer): Integer;
begin
  Result := Round(RX0 + I * RSTEP);
end;

procedure TLayaAgingForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  年末总应收 %.0f 万  ·  90+ 占 %.1f%%  ·  坏账准备 %.0f 万',
    [PlanName(FPlan), FTotal[FPlan], FOver[FPlan], FBad[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '12 个月河流图：三层从下往上摞 = 0-30 天 / 31-90 天 / 90+ 天。顶上那层红越厚，烂账越多。');

  DrawRiver(cv);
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

procedure TLayaAgingForm.DrawRiver(const cv: TCanvas);
var
  i, j: Integer;
  pts: array[0..2 * NMon - 1] of TPoint;
  tot: array[0..NMon-1] of Double;
  lo1, lo2: array[0..NMon-1] of Double;

  procedure Band(const lo, hi: array of Double; const cl: TColor);
  var
    k: Integer;
  begin
    for k := 0 to NMon - 1 do
      pts[k] := Point(XOf(k), YOf(hi[k]));
    for k := NMon - 1 downto 0 do
      pts[NMon + (NMon - 1 - k)] := Point(XOf(k), YOf(lo[k]));
    cv.Brush.Style := bsSolid;
    cv.Brush.Color := cl;
    cv.Pen.Style := psClear;
    cv.Polygon(Slice(pts, 2 * NMon));
    cv.Pen.Style := psSolid;
  end;

begin
  // 网格
  cv.Pen.Color := RGB(232, 234, 238);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(176, 180, 186);
  cv.Brush.Style := bsClear;
  for j := 0 to 3 do
    begin
      i := YOf(j * 300);
      cv.MoveTo(RX0 - 6, i);
      cv.LineTo(XOf(NMon - 1) + 6, i);
      cv.TextOut(RX0 - 46, i - 7, Format('%d 万', [j * 300]));
    end;

  // 三层
  for i := 0 to NMon - 1 do
    lo1[i] := FA[i];
  for i := 0 to NMon - 1 do
    lo2[i] := FA[i] + FB[i];

  Band(FZero, FA, RGB(150, 198, 172));

  Band(lo1, lo2, RGB(236, 200, 122));

  for i := 0 to NMon - 1 do
    lo1[i] := FA[i] + FB[i];
  for i := 0 to NMon - 1 do
    tot[i] := FA[i] + FB[i] + FC[i];
  Band(lo1, tot, RGB(214, 112, 100));

  // 顶轮廓
  cv.Pen.Color := RGB(150, 60, 52);
  cv.Pen.Width := 2;
  cv.MoveTo(XOf(0), YOf(tot[0]));
  for i := 1 to NMon - 1 do
    cv.LineTo(XOf(i), YOf(tot[i]));
  cv.Pen.Width := 1;

  // 月份
  cv.Font.Size := 8;
  cv.Font.Color := RGB(140, 144, 150);
  cv.Brush.Style := bsClear;
  for i := 0 to NMon - 1 do
    cv.TextOut(XOf(i) - 7, RY0 + 6, Format('%d', [i + 1]));
end;

procedure TLayaAgingForm.DrawLegend(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(508, 92, '三层');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(214, 112, 100);
  cv.FillRect(Rect(508, 114, 524, 124));
  cv.Brush.Color := RGB(236, 200, 122);
  cv.FillRect(Rect(508, 146, 524, 156));
  cv.Brush.Color := RGB(150, 198, 172);
  cv.FillRect(Rect(508, 178, 524, 188));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(150, 60, 52);
  cv.TextOut(530, 112, '90+ 天');
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 110, 50);
  cv.TextOut(530, 144, '31-90 天');
  cv.Font.Color := RGB(50, 116, 80);
  cv.TextOut(530, 176, '0-30 天');
  cv.Font.Size := 7;
  cv.Font.Color := RGB(160, 164, 170);
  cv.TextOut(530, 128, '在烂');
  cv.TextOut(530, 160, '该催');
  cv.TextOut(530, 192, '未到期');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(110, 114, 120);
  cv.TextOut(508, 216, '顶上的红线');
  cv.TextOut(508, 232, '是总应收');
  cv.TextOut(508, 248, '轮廓。');
  cv.TextOut(508, 272, '红层原来很薄，');
  cv.TextOut(508, 288, '12 个月');
  cv.TextOut(508, 304, '越摞越厚 ——');
  cv.TextOut(508, 320, '这就是烂账');
  cv.TextOut(508, 336, '在长出来。');
end;

procedure TLayaAgingForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 400, '三种催法：年末 90+ 占比（条越短越好，红线 8%）');

  for m := 0 to 2 do
    begin
      y0 := 418 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FOver[m] / 35 * 300);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.1f%%   ·   坏账 %.0f 万   ·   催收 %s',
        [FOver[m], FBad[m], CostStr(FCost2[m])]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := Round(180 + 8.0 / 35 * 300);
  cv.MoveTo(y0, 414);
  cv.LineTo(y0, 492);
end;

procedure TLayaAgingForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00686868;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 496, Format('结论：不催，90+ 从 50 万长到 %.0f 万 —— 每 10 块应收里有 %.1f 块已经收不回来了。',
      [FBaseC[NMon-1], FOver[0] / 10]))
  else if FPlan = 1 then
    cv.TextOut(10, 496, Format('结论：群发短信只压住了 31-90 天那一层，90+ 仍停在 %.0f 万 —— 短信到不了真正欠钱的那些人。',
      [FC[NMon-1]]))
  else
    cv.TextOut(10, 496, Format('结论：30 天提醒、60 天电话、90 天上门，90+ 从 50 万压到 %.0f 万，比不催少占 %.0f 万资金。',
      [FC[NMon-1], FTotal[0] - FTotal[2]]));

  cv.TextOut(10, 512, Format('判据：年末 90+ 占比 ≤8%% 且 坏账准备 ≤30 万。① %.1f%% / %.0f 万；② %.1f%% / %.0f 万；③ %.1f%% / %.0f 万 —— 只有 ③ 两条都过。',
    [FOver[0], FBad[0], FOver[1], FBad[1], FOver[2], FBad[2]]));
  cv.TextOut(10, 528, '为什么温和催收没用：欠 90 天以上的那批人，不是"忘了"，是"没钱"或者"不想给"。短信电话对他们等于无；只有合同里的停发货、律师函才动得了。');
  cv.TextOut(10, 544, '为什么该在 31-90 天动手：60 天时一个电话能要回来，拖到 120 天就得打官司 —— 成本差 10 倍，回款率差 40 点。');
end;

procedure TLayaAgingForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f%%', [FOver[m]]);
  lblV2.Caption := Format('%.0f 万', [FBad[m]]);
  lblV3.Caption := Format('%.0f 万', [FTotal[m]]);
  lblV4.Caption := CostStr(FCost2[m]);

  if FOver[m] <= 8 then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FBad[m] <= 30 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '这家公司' + sLineBreak +
    '· 工程配件贸易，月销 300 万' + sLineBreak +
    '· 账期 60 天，客户 80 家' + sLineBreak +
    '· 年初 90+ 欠款 50 万' + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 90+ 占比 ≤8%' + sLineBreak +
    '· 坏账准备 ≤30 万' + sLineBreak + sLineBreak +
    '坏账准备怎么算' + sLineBreak +
    '· 90+ 的 30% 提减值' + sLineBreak +
    '· 会计口径，不是真赔' + sLineBreak +
    '· 但利润表上就是亏';
end;

procedure TLayaAgingForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for i := 0 to NMon - 1 do
      sl.Add(Format('m%d|%.0f|%.0f|%.0f', [i + 1, FA[i], FB[i], FC[i]]));
    for m := 0 to 2 do
      begin
        sl.Add(Format('over_%s|%.2f', [KeyOf(m), FOver[m]]));
        sl.Add(Format('bad_%s|%.1f', [KeyOf(m), FBad[m]]));
        sl.Add(Format('cost_%s|%.0f', [KeyOf(m), FCost2[m]]));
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

procedure TLayaAgingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaAgingForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaAgingForm.AttachService;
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

procedure TLayaAgingForm.AttachWork;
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

procedure TLayaAgingForm.AttachDone;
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

procedure TLayaAgingForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaAgingForm.btnAdviceClick(Sender: TObject);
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
    'A trading company selling engineering fittings has monthly sales of 3 million CNY and ' +
    'gives customers 60-day payment terms. Its accounts receivable are split into three ageing ' +
    'buckets: 0-30 days (not yet due), 31-90 days (should be chased) and over 90 days (money that ' +
    'is going bad). At the start of the year the over-90 bucket is 500000 CNY out of about ' +
    '6 million total. ' +
    'If nobody chases, the over-90 bucket grows every month as customers roll over their debts: ' +
    'by December it reaches 2.46 million CNY, so 29.7 percent of all receivables is more than 90 ' +
    'days old and roughly 30 percent of that is written off, 740000 CNY. ' +
    'If the company blasts reminder SMS every month, the 31-90 bucket is held flat but the over-90 ' +
    'bucket stays around 550000 CNY, because debtors who are 90 days late are not people who ' +
    'forgot, they are people who cannot or will not pay; a text message does nothing to them. ' +
    'This costs 10000 CNY a year, ends at 9.3 percent over-90 and 160000 CNY of bad debt. ' +
    'If the company uses tiered collection: friendly reminder at 30 days, phone call at 60 days, ' +
    'a visit and a lawyer letter at 90 days, plus stopping shipments to chronic debtors, the ' +
    'over-90 bucket falls from 500000 to 60000 CNY within a year, ending at 1.6 percent and ' +
    '24000 CNY of bad debt, at a cost of 60000 CNY a year. ' +
    'The finance director wants the over-90 share at or below 8 percent and bad debt provision at ' +
    'or below 300000 CNY. ' +
    'Question: which collection approach should the company adopt?',
    []);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the collection approach the trading company should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'wait',
    'Do nothing, let customers pay when they feel like it, the over-90 bucket grows to 29.7 ' +
    'percent and 740000 of bad debt');
  LayaChoiceOption(FQuestions.O['act'], 'sms',
    'Blast reminder SMS every month, cheap but useless against debtors who are 90+ days late, ' +
    'ends at 9.3 percent over-90');
  LayaChoiceOption(FQuestions.O['act'], 'tiered',
    'Tiered collection from 30 days to 90 days including phone calls, visits, lawyer letters and ' +
    'stopping shipments, the only approach that brings over-90 below 8 percent');

  mi := 2;
  if FKey = 'wait' then mi := 0
  else if FKey = 'sms' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 90+ %.1f%%，坏账 %.0f 万（达标 %d）',
    [FKey, FOver[mi], FBad[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种催法…）';
  TLayaBusy.Show(Self, '正在算 12 个月…', '三层账龄 × 三种催法');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaAgingForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaAgingForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由财务总监最后定';

  mi := 2;
  if FKey = 'wait' then mi := 0
  else if FKey = 'sms' then mi := 1;
  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaAgingForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 90+ %.1f%% / %.0f 万', [PlanName(FPlan), FOver[FPlan], FBad[FPlan]]));
end;

procedure TLayaAgingForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 12 个月三层账龄');
        for m := 0 to 2 do
          begin
            FPlan := m;
            Compute;
            LogLine(Format('selftest  : %s → 总应收 %.0f 万，90+ %.1f%%，坏账 %.0f 万，成本 %.0f（达标 %d）',
              [PlanName(m), FTotal[m], FOver[m], FBad[m], FCost2[m], Ord(OkPlan(m))]));
          end;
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

procedure TLayaAgingForm.FormCreate(Sender: TObject);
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
  FKey := 'tiered';

  Caption := '应收账款账龄，烂账在三层里越堆越厚（VCL）';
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
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  UpdateKpi;
  LogLine(Format('start     : ①%.1f%% / ②%.1f%% / ③%.1f%%（本机 %s）',
    [FOver[0], FOver[1], FOver[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaAgingForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaAgingForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaAgingForm.BuildUi;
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
      Caption := '应收账款账龄，烂账在三层里越堆越厚';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：工程配件贸易公司，月销 300 万，账期 60 天，客户 80 家。财务每月看报表只看到"总应收 800 万"，' +
        '看不到下面那一层在烂 —— 钱收不回来不是一下子全坏，是先拖 30 天、再拖 90 天、最后变成 90 天以上收不动的。' +
        '这张图把 12 个月的三层摞起来，顶上那层红色就是已经在烂的钱。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种催法间切 → ② 【连接服务】 → ③ 【让 laya 判】该不该上分级催收';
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
      Caption := '12 个月河流图（三层账龄）/ 三种催法 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '年末 90+ 占比'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '坏账准备'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '总应收'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 74; Caption := '催收成本'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 176; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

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
      Caption := '让 laya 判：该不该上分级催收'; OnClick := btnAdviceClick;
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

procedure TLayaAgingForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaAgingForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
