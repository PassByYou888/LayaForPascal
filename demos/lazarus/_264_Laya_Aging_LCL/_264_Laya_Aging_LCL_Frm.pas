unit _264_Laya_Aging_LCL_Frm;
// ============================================================================
//  _264_Laya_Aging - receivables age in three layers, the bottom one rots
//
//  An engineering fittings trader sells 3 million CNY a month on 60 day terms.
//  Money does not go bad all at once: it slips 30 days, then 90, then it is the
//  part nobody can collect. Finance looks at "8 million total receivable" every
//  month and never sees the layer underneath rotting.
//
//  Visual: a river chart (stacked area). Three bands from the bottom: 0-30 days
//  (not due yet), 31-90 days (should be chased), 90+ days (already rotten). The
//  red band on top is the bad debt, and over 12 months you see it thicken.
//
//  Port notes: RGB() -> MakeRGB(); FPC has no Slice(), so the polygon gets the
//  whole static point array (it is always filled end to end); sLineBreak ->
//  LineEnding.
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

  NMon = 12;
  RX0 = 76; RSTEP = 38.2;      // 12 months along x
  RY0 = 372; RY1 = 88;         // y for 0 and for 9 million
  RMAX = 900.0;

  CAP_RATE = 0.06;             // 6% annual cost of capital
  BAD_RATE = 0.30;             // 30% of the 90+ bucket is never collected

type
  TLayaAgingForm = class(TForm)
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

    FA, FB, FC: array[0..NMon-1] of Double;     // the three layers of the shown plan
    FBaseA, FBaseB, FBaseC: array[0..NMon-1] of Double;  // plan 1 baseline

    FOver: array[0..2] of Double;      // 90+ share, percent
    FBad: array[0..2] of Double;       // bad debt provision
    FTotal: array[0..2] of Double;     // year end receivable
    FCost2: array[0..2] of Double;     // collection cost
    FZero: array[0..NMon-1] of Double;

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure SetupData;
    procedure FillPlan(const m: Integer);
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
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
  LayaAgingForm: TLayaAgingForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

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

function TLayaAgingForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'sms' then Result := 1
  else if k = 'tiered' then Result := 2
  else Result := 0;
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

{ -------------------------------------------------------------------- draw --- }

procedure TLayaAgingForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  年末总应收 %.0f 万  ·  90+ 占 %.1f%%  ·  坏账准备 %.0f 万',
    [PlanName(FPlan), FTotal[FPlan], FOver[FPlan], FBad[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '12 个月河流图：三层从下往上摞 = 0-30 天 / 31-90 天 / 90+ 天。顶上那层红越厚，烂账越多。');

  FStage := 'river';
  DrawRiver(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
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
      pts[2 * NMon - 1 - k] := Point(XOf(k), YOf(lo[k]));
    cv.Brush.Style := bsSolid;
    cv.Brush.Color := cl;
    cv.Pen.Style := psClear;
    cv.Polygon(pts);
    cv.Pen.Style := psSolid;
  end;

begin
  // grid
  cv.Pen.Color := MakeRGB(232, 234, 238);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(176, 180, 186);
  cv.Brush.Style := bsClear;
  for j := 0 to 3 do
    begin
      i := YOf(j * 300);
      cv.MoveTo(RX0 - 6, i);
      cv.LineTo(XOf(NMon - 1) + 6, i);
      cv.TextOut(RX0 - 46, i - 7, Format('%d 万', [j * 300]));
    end;

  // three layers
  for i := 0 to NMon - 1 do
    lo1[i] := FA[i];
  for i := 0 to NMon - 1 do
    lo2[i] := FA[i] + FB[i];

  Band(FZero, FA, MakeRGB(150, 198, 172));

  Band(lo1, lo2, MakeRGB(236, 200, 122));

  for i := 0 to NMon - 1 do
    lo1[i] := FA[i] + FB[i];
  for i := 0 to NMon - 1 do
    tot[i] := FA[i] + FB[i] + FC[i];
  Band(lo1, tot, MakeRGB(214, 112, 100));

  // top outline
  cv.Pen.Color := MakeRGB(150, 60, 52);
  cv.Pen.Width := 2;
  cv.MoveTo(XOf(0), YOf(tot[0]));
  for i := 1 to NMon - 1 do
    cv.LineTo(XOf(i), YOf(tot[i]));
  cv.Pen.Width := 1;

  // months
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(140, 144, 150);
  cv.Brush.Style := bsClear;
  for i := 0 to NMon - 1 do
    cv.TextOut(XOf(i) - 7, RY0 + 6, Format('%d', [i + 1]));
end;

procedure TLayaAgingForm.DrawLegend(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(508, 92, '三层');

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(214, 112, 100);
  cv.FillRect(Rect(508, 114, 524, 124));
  cv.Brush.Color := MakeRGB(236, 200, 122);
  cv.FillRect(Rect(508, 146, 524, 156));
  cv.Brush.Color := MakeRGB(150, 198, 172);
  cv.FillRect(Rect(508, 178, 524, 188));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(150, 60, 52);
  cv.TextOut(530, 112, '90+ 天');
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 110, 50);
  cv.TextOut(530, 144, '31-90 天');
  cv.Font.Color := MakeRGB(50, 116, 80);
  cv.TextOut(530, 176, '0-30 天');
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(160, 164, 170);
  cv.TextOut(530, 128, '在烂');
  cv.TextOut(530, 160, '该催');
  cv.TextOut(530, 192, '未到期');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 120);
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
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 400, '三种催法：年末 90+ 占比（条越短越好，红线 8%）');

  for m := 0 to 2 do
    begin
      y0 := 418 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FOver[m] / 35 * 300);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.1f%%   ·   坏账 %.0f 万   ·   催收 %s',
        [FOver[m], FBad[m], CostStr(FCost2[m])]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := Round(180 + 8.0 / 35 * 300);
  cv.MoveTo(y0, 414);
  cv.LineTo(y0, 492);
end;

procedure TLayaAgingForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00686868);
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

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaAgingForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f%%', [FOver[m]]);
  lblV2.Caption := Format('%.0f 万', [FBad[m]]);
  lblV3.Caption := Format('%.0f 万', [FTotal[m]]);
  lblV4.Caption := CostStr(FCost2[m]);

  if FOver[m] <= 8 then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FBad[m] <= 30 then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '这家公司' + LineEnding +
    '· 工程配件贸易，月销 300 万' + LineEnding +
    '· 账期 60 天，客户 80 家' + LineEnding +
    '· 年初 90+ 欠款 50 万' + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 90+ 占比 ≤8%' + LineEnding +
    '· 坏账准备 ≤30 万' + LineEnding + LineEnding +
    '坏账准备怎么算' + LineEnding +
    '· 90+ 的 30% 提减值' + LineEnding +
    '· 会计口径，不是真赔' + LineEnding +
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaAgingForm.SaveScreenshot;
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

procedure TLayaAgingForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaAgingForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 90+ %.1f%%，坏账 %.0f 万（达标 %d）',
    [FKey, FOver[mi], FBad[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三种催法…）';
  TLayaBusy.Show(Self, '正在算 12 个月…', '三层账龄 × 三种催法');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      '本机：' + FKey + LineEnding + '不一致 —— 由财务总监最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaAgingForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 90+ %.1f%% / %.0f 万', [PlanName(FPlan), FOver[FPlan], FBad[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaAgingForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaAgingForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'tiered';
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

    LogLine(Format('start     : ①%.1f%% / ②%.1f%% / ③%.1f%%（本机 %s）',
      [FOver[0], FOver[1], FOver[2], FKey]));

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

procedure TLayaAgingForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaAgingForm.FormDestroy(Sender: TObject);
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

procedure TLayaAgingForm.LayoutAll;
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

procedure TLayaAgingForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
