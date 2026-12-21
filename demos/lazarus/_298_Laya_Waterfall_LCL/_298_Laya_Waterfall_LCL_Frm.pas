unit _298_Laya_Waterfall_LCL_Frm;
// ============================================================================
//  _298_Laya_Waterfall - cost is two million over, and nobody can say who
//
//  A gearbox housing line carries a standard cost of 12.50 million for the year
//  and lands at 14.68 million, an overspend of 2.18 million. The general ledger
//  shows that one number and nothing else. Split into material, labour and
//  overhead, purchasing is charged forty two thousand too much, the shop floor
//  thirty eight thousand too much, and the good news, a new gauge that improved
//  yield by twenty six, disappears entirely. A summary is the easiest number to
//  produce and the least useful one to act on.
//
//  Visual: a horizontal waterfall bridge. One bar is one amount, red to the right
//  is an overspend, green to the left a saving, dark blue the opening and closing
//  balances. The grey dotted treads between bars are the water level, so the money
//  can be followed from one step to the next.
//
//  Criterion: responsibility misallocation at most 10 (ten thousand yuan), the sum
//  over all owners of what they actually carry minus what they should carry.
//  Plan 1 only the total gives 218, plan 2 the three categories gives 136, plan 3
//  the six factor bridge gives 0.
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
  NF = 6;                 // six variance factors
  NROW = NF + 2;          // opening + six factors + closing

  ROW0 = 34;              // top of the first row
  ROWH = 40;              // row height
  BARH = 26;              // bar height
  NAME0 = 8;              // name column left
  NAME1 = 128;            // name column right
  BX0 = 136;              // bar area left
  BX1 = 600;              // bar area right

  VLO = 1180.0;           // value range, ten thousand yuan
  VHI = 1520.0;

  FS0 = 1250.0;           // standard cost
  ERR_CAP = 10.0;         // responsibility misallocation cap

type
  TLayaWaterfallForm = class(TForm)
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

    FName: array[0..NF-1] of string;      // factor name
    FOwner: array[0..NF-1] of string;     // responsible owner
    FAmt: array[0..NF-1] of Double;       // amount, plus is overrun, minus is saving
    FCum: array[0..NF-1] of Double;       // cost after that factor
    FErr: array[0..NPLAN-1] of Double;    // responsibility misallocation
    FCtrl: array[0..NPLAN-1] of Double;   // controllable overspend
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    function ValX(v: Double): Integer;
    procedure BuildModel;
    procedure JudgePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawBars(const cv: TCanvas);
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
  LayaWaterfallForm: TLayaWaterfallForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '只看总额';
    1: Result := '三大科目';
  else
    Result := '六因子桥接';
  end;
end;

function Money(v: Double): string;
begin
  if v > 0.5 then
    Result := '+' + IntToStr(Round(v))
  else if v < -0.5 then
    Result := '-' + IntToStr(Round(-v))
  else
    Result := '0';
end;

{ ------------------------------------------------------------------- model --- }

procedure TLayaWaterfallForm.BuildModel;
var
  i: Integer;
  acc: Double;
begin
  FName[0] := '材料价差'; FOwner[0] := '采购 · 钢材市场'; FAmt[0] := 86;
  FName[1] := '材料量差'; FOwner[1] := '车间 · 超耗';     FAmt[1] := 42;
  FName[2] := '工资率';   FOwner[2] := '人力 · 加班政策'; FAmt[2] := 38;
  FName[3] := '工时效率'; FOwner[3] := '车间 · 排产';     FAmt[3] := 27;
  FName[4] := '制造费用'; FOwner[4] := '设备 · 老化';     FAmt[4] := 51;
  FName[5] := '良率改善'; FOwner[5] := '质量 · 新检具';   FAmt[5] := -26;

  acc := FS0;
  for i := 0 to NF - 1 do
    begin
      acc := acc + FAmt[i];
      FCum[i] := acc;
    end;
end;

procedure TLayaWaterfallForm.JudgePlans;
begin
  // 1 one total only, 218, and nobody owns a single yuan of it
  FErr[0] := 218; FCtrl[0] := -1;

  // 2 three categories: material +128 all to purchasing (should be 86, over by 42)
  //                   labour +65 all to the shop floor (should be 69, short 4)
  //                   overhead +25 all to equipment (should be 51, short 26)
  //                   manpower should carry 38 and carries 0 (short 38)
  //                   quality should carry -26 and carries 0 (over by 26)
  FErr[1] := 42 + 4 + 26 + 38 + 26;
  FCtrl[1] := 65;

  // 3 six factors, exact ownership
  FErr[2] := 0;
  FCtrl[2] := 42 + 27;
end;

procedure TLayaWaterfallForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

{ -------------------------------------------------------------------- draw --- }

function TLayaWaterfallForm.ValX(v: Double): Integer;
begin
  Result := BX0 + Round((v - VLO) / (VHI - VLO) * (BX1 - BX0));
end;

procedure TLayaWaterfallForm.DrawBars(const cv: TCanvas);
var
  i, y, x1, x2, t, k: Integer;
  base, v: Double;
  col: TColor;
  n1, n2, s: string;
begin
  cv.Brush.Style := bsSolid;
  cv.Font.Name := 'Microsoft YaHei UI';

  // vertical grid every 100
  cv.Pen.Style := psSolid;
  cv.Pen.Width := 1;
  for k := 12 to 15 do
    begin
      t := ValX(k * 100);
      cv.Pen.Color := MakeRGB(238, 241, 245);
      cv.MoveTo(t, ROW0 - 6);
      cv.LineTo(t, ROW0 + NROW * ROWH - 4);
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.Brush.Style := bsClear;
      cv.TextOut(t - 10, ROW0 + NROW * ROWH + 2, IntToStr(k * 100));
      cv.Brush.Style := bsSolid;
    end;

  // treads, the water level between bars
  cv.Pen.Color := MakeRGB(196, 202, 212);
  cv.Pen.Style := psDot;
  for i := 1 to NROW - 1 do
    begin
      if i = NROW - 1 then v := FCum[NF - 1]
      else v := FCum[i - 1];
      t := ValX(v);
      cv.MoveTo(t, ROW0 + (i - 1) * ROWH + BARH + 7);
      cv.LineTo(t, ROW0 + i * ROWH + 7);
    end;
  cv.Pen.Style := psSolid;

  // the eight bars
  for i := 0 to NROW - 1 do
    begin
      y := ROW0 + i * ROWH;
      if i = 0 then
        begin base := VLO; v := FS0; n1 := '标准成本'; n2 := '年初预算'; col := MakeRGB(58, 80, 112); end
      else if i = NROW - 1 then
        begin base := VLO; v := FCum[NF - 1]; n1 := '实际成本'; n2 := '全年实际'; col := MakeRGB(58, 80, 112); end
      else
        begin
          if i = 1 then base := FS0 else base := FCum[i - 2];
          v := FCum[i - 1];
          n1 := FName[i - 1];
          n2 := FOwner[i - 1];
          if FAmt[i - 1] >= 0 then col := MakeRGB(198, 76, 68)
          else col := MakeRGB(64, 140, 96);
        end;

      x1 := ValX(base);
      x2 := ValX(v);
      if x2 < x1 then begin t := x1; x1 := x2; x2 := t; end;

      cv.Brush.Color := col;
      cv.Pen.Color := col;
      cv.Rectangle(x1, y + 7, x2, y + 7 + BARH);

      // name, two lines, right aligned
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.TextOut(NAME0 + 120 - cv.TextWidth(n1), y + 7, n1);
      cv.Font.Style := [];
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(140, 144, 152);
      cv.TextOut(NAME0 + 120 - cv.TextWidth(n2), y + 23, n2);

      // the amount
      cv.Font.Size := 8;
      if i = 0 then
        begin
          cv.Font.Color := MakeRGB(58, 80, 112);
          s := IntToStr(Round(FS0));
          cv.TextOut(x2 + 6, y + 11, s);
        end
      else if i = NROW - 1 then
        begin
          cv.Font.Color := MakeRGB(58, 80, 112);
          s := IntToStr(Round(FCum[NF - 1]));
          cv.TextOut(x2 + 6, y + 11, s);
        end
      else
        begin
          if FAmt[i - 1] >= 0 then
            begin
              cv.Font.Color := MakeRGB(178, 58, 50);
              s := Money(FAmt[i - 1]);
              cv.TextOut(x2 + 6, y + 11, s);
            end
          else
            begin
              cv.Font.Color := MakeRGB(52, 122, 82);
              s := Money(FAmt[i - 1]);
              cv.TextOut(x1 - 6 - cv.TextWidth(s), y + 11, s);
            end;
        end;
      cv.Brush.Style := bsSolid;
    end;

  // baseline
  cv.Pen.Color := MakeRGB(206, 210, 218);
  cv.MoveTo(BX0, ROW0 + NROW * ROWH - 2);
  cv.LineTo(BX1, ROW0 + NROW * ROWH - 2);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(BX0, ROW0 + NROW * ROWH + 14, '单位：万元');
  cv.Brush.Style := bsSolid;
end;

procedure TLayaWaterfallForm.DrawLegend(const cv: TCanvas);
var
  x, y: Integer;
begin
  y := 10;
  cv.Font.Size := 8;
  cv.Brush.Style := bsSolid;

  x := 342;
  cv.Brush.Color := MakeRGB(58, 80, 112);
  cv.FillRect(Rect(x, y + 2, x + 10, y + 11));
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(x + 15, y, '成本存量');

  x := 406;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(198, 76, 68);
  cv.FillRect(Rect(x, y + 2, x + 10, y + 11));
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(x + 15, y, '超支');

  x := 456;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(64, 140, 96);
  cv.FillRect(Rect(x, y + 2, x + 10, y + 11));
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(x + 15, y, '节约');

  x := 506;
  cv.Pen.Color := MakeRGB(196, 202, 212);
  cv.Pen.Style := psDot;
  cv.MoveTo(x, y + 7);
  cv.LineTo(x + 18, y + 7);
  cv.Pen.Style := psSolid;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(x + 22, y, '水位');
end;

procedure TLayaWaterfallForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, ROW0 + NROW * ROWH + 26, PW - 10, ROW0 + NROW * ROWH + 27));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, ROW0 + NROW * ROWH + 34, '三档分析各自卡在哪：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, ROW0 + NROW * ROWH + 54, '① 只看总额：超支 218 万（17.4%），一句话说完，也一句话追不到人 —— 错配 218 万。');
  cv.TextOut(10, ROW0 + NROW * ROWH + 69, '② 三大科目：材料 +128 全记采购（多背 42）、人工 +65 全记车间、费用 +25 全记设备；');
  cv.TextOut(10, ROW0 + NROW * ROWH + 84, '   加班政策和良率改善都没了着落 —— 错配 136 万。');
  cv.Font.Color := MakeRGB(150, 60, 52);
  cv.TextOut(10, ROW0 + NROW * ROWH + 99, '③ 六因子桥接：采购 86 / 车间 69 / 人力 38 / 设备 51 / 质量 −26，一分钱都不串门 —— 错配 0。');

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, ROW0 + NROW * ROWH + 118, '责任错配额 = Σ|各责任方实际背的 − 应该背的|。它衡量的不是省钱，是这张报表能不能直接开成会议纪要。');
end;

procedure TLayaWaterfallForm.Render;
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
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';
  imgBoard.Picture.Assign(FChart);
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaWaterfallForm.UpdateKpi;
var
  ok: Boolean;
begin
  lblV1.Caption := Format('%.0f 万', [FErr[FPlan]]);
  if FCtrl[FPlan] < 0 then
    lblV2.Caption := '说不清'
  else
    lblV2.Caption := Format('%.0f 万', [FCtrl[FPlan]]);
  lblV3.Caption := '≤10 万';
  ok := FErr[FPlan] <= ERR_CAP;
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else
    lblV4.Caption := ShortName(FPlan) + '（错配过大）';
end;

procedure TLayaWaterfallForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('factor,owner,amount,cumulative');
    for i := 0 to NF - 1 do
      sl.Add(Format('%s,%s,%.0f,%.0f', [FName[i], FOwner[i], FAmt[i], FCum[i]]));
    sl.Add('');
    sl.Add('plan,responsibility_error,controllable_overrun,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%s,%.0f,%.0f,%d',
        [ShortName(m), FErr[m], FCtrl[m], Ord(FErr[m] <= ERR_CAP)]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaWaterfallForm.SaveScreenshot;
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

procedure TLayaWaterfallForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaWaterfallForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaWaterfallForm.AttachService;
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

procedure TLayaWaterfallForm.AttachWork;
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

procedure TLayaWaterfallForm.AttachDone;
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

procedure TLayaWaterfallForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaWaterfallForm.btnAdviceClick(Sender: TObject);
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
    'A gearbox housing line runs at a standard cost of twelve point five million yuan a year. At year end the actual ' +
    'cost is fourteen point six eight million, an overspend of two point one eight million, about seventeen percent. ' +
    'The general ledger shows only that total. The plant controller must choose how to analyse the variance: report the ' +
    'single total overspend, split it into three cost categories of material, labour and overhead, or build a six ' +
    'factor bridge that separates material price plus eighty six, material usage plus forty two, wage rate plus thirty ' +
    'eight, labour efficiency plus twenty seven, manufacturing overhead plus fifty one, and a favourable twenty six ' +
    'from a new gauge that improved yield. Only the bridge assigns every amount to the department that can act on it, ' +
    'and only the bridge shows that the last item is good news rather than another overrun. ' +
    'Question: which analysis should the controller adopt?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the variance analysis.');
  LayaChoiceOption(FQuestions.O['act'], 'sum',
    'Report the single total overspend');
  LayaChoiceOption(FQuestions.O['act'], 'cat',
    'Split it into three cost categories only');
  LayaChoiceOption(FQuestions.O['act'], 'bridge',
    'Build the six factor responsibility bridge');

  LogLine(Format('advice    : 本机 %s → 错配 %.0f 万 / 可控 %.0f 万',
    [FKey, FErr[2], FCtrl[2]]));
  lblAdvice.Caption := '（laya 正在判哪套分析够用…）';
  TLayaBusy.Show(Self, '正在判分析口径…', '六因子 × 三档责任归属');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaWaterfallForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaWaterfallForm.AdviceDone;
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
  if key = 'sum' then mi := 0
  else if key = 'cat' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaWaterfallForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaWaterfallForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 标准 %.0f 万 → 实际 %.0f 万，超支 %.0f 万（%.1f%%）',
          [FS0, FCum[NF - 1], FCum[NF - 1] - FS0,
           (FCum[NF - 1] - FS0) / FS0 * 100]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 错配 %.0f 万 / 可控超支 %.0f / 判定 %d',
            [ShortName(m), FErr[m], FCtrl[m], Ord(FErr[m] <= ERR_CAP)]));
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

procedure TLayaWaterfallForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'bridge';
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
      LogLine(Format('start     : %s → 错配 %.0f 万 / 判定 %d',
        [ShortName(m), FErr[m], Ord(FErr[m] <= ERR_CAP)]));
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

procedure TLayaWaterfallForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaWaterfallForm.FormDestroy(Sender: TObject);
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

procedure TLayaWaterfallForm.LayoutAll;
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

procedure TLayaWaterfallForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
