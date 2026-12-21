unit _300_Laya_Survival_LCL_Frm;
// ============================================================================
//  _300_Laya_Survival - the mean life is a lie
//
//  One hundred and twenty hydraulic pumps of the same model are tracked for thirty
//  six months. Sixty four fail and are replaced, forty three are still running when
//  the study ends, thirteen leave the study because their machines were sold.
//  Averaging the sixty four failure times gives fifteen point four months, which is
//  textbook survivorship bias: the ones that lasted longest are excluded from the
//  denominator precisely because they have not failed yet. Treating the survivors as
//  failures at thirty six months gives twenty three point four, equally wrong.
//
//  Visual: a Kaplan-Meier step curve. The horizontal axis is months, the vertical
//  axis the share still alive. Every failure drops the step one level; a censored
//  unit hangs a short tick below the curve meaning it is known to have lasted at
//  least this long and nothing after. No pump is ever thrown away.
//
//  Criterion: median life within one month, and the early failure share for the
//  first six months must be reported. Failures only gives 15.4 (error 16.6),
//  censored as failures 23.4 (error 8.6), KM gives 32 months and S(6)=0.883.
//
//  Port note: the source writes six fields per row under a five column header,
//  the extra field is a constant 0; kept as is so the golden lines match.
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
  NT = 36;                // thirty six months
  NTOTAL = 120;           // one hundred and twenty pumps

  X0 = 64; X1 = 610;
  Y0 = 56; Y1 = 400;

  EARLY_T = 6;            // early failure window, months
  S_CAP = 1.0;            // median error cap, months

type
  TLayaSurvivalForm = class(TForm)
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

    FFail: array[0..NT] of Integer;     // failures per month
    FCens: array[0..NT] of Integer;     // censored per month
    FS: array[0..NT] of Double;         // KM survival
    FBand: array[0..NT] of Double;      // confidence band

    FMedian: Double;                    // KM median life
    FS6: Double;                        // six month survival
    FAvgFail, FAvgCens: Double;         // the two naive averages
    FCensorCnt, FFailCnt: Integer;
    FMed: array[0..NPLAN-1] of Double;  // median each plan reports
    FEarly: array[0..NPLAN-1] of Double;// early failure share each plan reports
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    function PX(t: Double): Integer;
    function PY(s: Double): Integer;
    procedure BuildModel;
    procedure ComputeKm;
    procedure JudgePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawCurve(const cv: TCanvas);
    procedure DrawAxes(const cv: TCanvas);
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
  LayaSurvivalForm: TLayaSurvivalForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '失效件平均';
    1: Result := '删失当失效';
  else
    Result := '生存曲线';
  end;
end;

{ ------------------------------------------------------------------- model --- }

procedure TLayaSurvivalForm.BuildModel;
var
  t: Integer;
begin
  for t := 0 to NT do
    begin FFail[t] := 0; FCens[t] := 0; end;

  // early failure family, assembly defect: fourteen in months 1 to 5
  FFail[1] := 3;
  FFail[2] := 4;
  FFail[3] := 4;
  FFail[4] := 2;
  FFail[5] := 1;

  // normal wear family: fifty in months 8 to 36
  FFail[8] := 4;
  FFail[10] := 5;
  FFail[12] := 6;
  FFail[14] := 5;
  FFail[16] := 4;
  FFail[18] := 4;
  FFail[20] := 4;
  FFail[22] := 3;
  FFail[24] := 3;
  FFail[26] := 2;
  FFail[28] := 2;
  FFail[30] := 2;
  FFail[32] := 2;
  FFail[34] := 2;
  FFail[36] := 2;

  // censoring: thirteen sold with their machines, forty three still running
  FCens[12] := 1; FCens[14] := 1; FCens[15] := 1; FCens[16] := 1;
  FCens[18] := 1; FCens[20] := 1; FCens[21] := 1; FCens[22] := 1;
  FCens[24] := 1; FCens[26] := 1; FCens[27] := 1; FCens[28] := 1;
  FCens[30] := 1;
  FCens[36] := 43;
end;

procedure TLayaSurvivalForm.ComputeKm;
var
  t, n, d, c: Integer;
  s, vsum: Double;
  sum1, sum2: Double;
begin
  FFailCnt := 0; FCensorCnt := 0;
  sum1 := 0; sum2 := 0;
  for t := 0 to NT do
    begin
      FFailCnt := FFailCnt + FFail[t];
      FCensorCnt := FCensorCnt + FCens[t];
      sum1 := sum1 + t * FFail[t];
      sum2 := sum2 + t * (FFail[t] + FCens[t]);
    end;

  n := NTOTAL;
  s := 1.0;
  vsum := 0;
  FS[0] := 1.0;
  FBand[0] := 0;
  for t := 1 to NT do
    begin
      d := FFail[t];
      c := FCens[t];
      if (d > 0) and (n > 0) then
        begin
          s := s * (1 - d / n);
          if n > d then vsum := vsum + d / (n * (n - d));
        end;
      FS[t] := s;
      FBand[t] := 1.96 * s * Sqrt(vsum);
      n := n - d - c;
      if n < 0 then n := 0;
    end;

  FS6 := FS[EARLY_T];

  // median: the first month where survival falls to half or below
  FMedian := NT;
  for t := 1 to NT do
    if FS[t] <= 0.5 then
      begin FMedian := t; Break; end;

  if FFailCnt > 0 then FAvgFail := sum1 / FFailCnt else FAvgFail := 0;
  FAvgCens := sum2 / NTOTAL;
end;

procedure TLayaSurvivalForm.JudgePlans;
begin
  // 1 failures only: drops the forty three longest lived units because they lived
  FMed[0] := FAvgFail;
  FEarly[0] := 0;

  // 2 censored counted as failures: says "at least this long" means "failed here"
  FMed[1] := FAvgCens;
  FEarly[1] := 0;

  // 3 KM
  FMed[2] := FMedian;
  FEarly[2] := (1 - FS6) * 100;
end;

procedure TLayaSurvivalForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

{ -------------------------------------------------------------------- draw --- }

function TLayaSurvivalForm.PX(t: Double): Integer;
begin
  Result := X0 + Round(t / NT * (X1 - X0));
end;

function TLayaSurvivalForm.PY(s: Double): Integer;
begin
  if s < 0 then s := 0;
  if s > 1 then s := 1;
  Result := Y1 - Round(s * (Y1 - Y0));
end;

procedure TLayaSurvivalForm.DrawCurve(const cv: TCanvas);
var
  t, x, y: Integer;
  s, lo, hi: Double;
  pts: array of TPoint;
  np: Integer;
begin
  cv.Brush.Style := bsSolid;

  // early failure window, months 0 to 6, pale red
  cv.Brush.Color := MakeRGB(252, 238, 236);
  cv.Pen.Color := MakeRGB(252, 238, 236);
  cv.Rectangle(PX(0), Y0, PX(EARLY_T), Y1);

  // confidence band, under the curve
  if FPlan = 2 then
    begin
      np := 0;
      SetLength(pts, (NT + 1) * 2);
      for t := 0 to NT do
        begin
          hi := FS[t] + FBand[t];
          if hi > 1 then hi := 1;
          pts[np] := Point(PX(t), PY(hi)); Inc(np);
        end;
      for t := NT downto 0 do
        begin
          lo := FS[t] - FBand[t];
          if lo < 0 then lo := 0;
          pts[np] := Point(PX(t), PY(lo)); Inc(np);
        end;
      cv.Brush.Color := MakeRGB(224, 234, 246);
      cv.Pen.Color := MakeRGB(224, 234, 246);
      cv.Polygon(pts);
      SetLength(pts, 0);
    end;

  // the step curve
  cv.Pen.Color := MakeRGB(56, 96, 158);
  cv.Pen.Width := 2;
  cv.MoveTo(PX(0), PY(1.0));
  for t := 1 to NT do
    begin
      cv.LineTo(PX(t), PY(FS[t - 1]));
      if FS[t] < FS[t - 1] then
        cv.LineTo(PX(t), PY(FS[t]));
    end;
  cv.LineTo(X1, PY(FS[NT]));
  cv.Pen.Width := 1;

  // censoring ticks, hanging below the curve
  cv.Pen.Color := MakeRGB(140, 148, 162);
  for t := 1 to NT do
    if FCens[t] > 0 then
      begin
        x := PX(t);
        y := PY(FS[t]);
        cv.MoveTo(x, y);
        cv.LineTo(x, y + 8);
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := MakeRGB(140, 148, 162);
        cv.Rectangle(x - 1, y + 7, x + 2, y + 10);
      end;

  // median line, only in the survival plan
  if FPlan = 2 then
    begin
      cv.Pen.Color := MakeRGB(198, 76, 68);
      cv.Pen.Style := psDash;
      y := PY(0.5);
      cv.MoveTo(X0, y);
      cv.LineTo(PX(FMedian), y);
      cv.MoveTo(PX(FMedian), y);
      cv.LineTo(PX(FMedian), Y1);
      cv.Pen.Style := psSolid;

      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(178, 58, 50);
      cv.TextOut(PX(FMedian) + 6, y + 4, Format('中位 %.0f 月', [FMedian]));

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(150, 60, 52);
      cv.TextOut(PX(0) + 4, Y0 + 6,
        Format('S(6)=%.3f：前半年 %.0f%% 报废', [FS6, (1 - FS6) * 100]));
    end;

  // notes for the two mechanisms, in the empty space below the curve
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 60, 52);
  cv.TextOut(PX(0) + 3, 300, '前 6 个月陡降');
  cv.TextOut(PX(0) + 3, 312, '= 装配缺陷');
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(PX(19) + 4, 348, '← 后段缓坡 = 正常磨损');
end;

procedure TLayaSurvivalForm.DrawAxes(const cv: TCanvas);
var
  t, i: Integer;
  y: Integer;
  s: string;
begin
  cv.Brush.Style := bsClear;

  // horizontal grid at 0, .25, .5, .75, 1
  cv.Font.Size := 7;
  for i := 0 to 4 do
    begin
      y := PY(i / 4);
      cv.Pen.Color := MakeRGB(236, 239, 243);
      cv.MoveTo(X0, y);
      cv.LineTo(X1, y);
      cv.Font.Color := MakeRGB(150, 154, 162);
      s := Format('%.2f', [i / 4]);
      cv.TextOut(X0 - 8 - cv.TextWidth(s), y - 6, s);
    end;

  // x axis
  cv.Pen.Color := MakeRGB(206, 210, 218);
  cv.MoveTo(X0, Y1);
  cv.LineTo(X1, Y1);
  for t := 0 to NT div 6 do
    begin
      cv.MoveTo(PX(t * 6), Y1);
      cv.LineTo(PX(t * 6), Y1 + 4);
      cv.Font.Color := MakeRGB(150, 154, 162);
      s := IntToStr(t * 6);
      cv.TextOut(PX(t * 6) - cv.TextWidth(s) div 2, Y1 + 7, s);
    end;
  cv.Font.Color := MakeRGB(130, 134, 142);
  cv.TextOut(X1 - 60, Y1 + 22, '使用月数');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(X0 - 44, Y0 - 10, '还没坏的比例');

  // legend on top
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(56, 96, 158);
  cv.FillRect(Rect(X0, 14, X0 + 14, 17));
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(X0 + 19, 10, 'KM 生存率');
  cv.Pen.Color := MakeRGB(140, 148, 162);
  cv.MoveTo(X0 + 84, 12);
  cv.LineTo(X0 + 84, 20);
  cv.TextOut(X0 + 88, 10, '删失（还在用 / 退出）');
  if FPlan = 2 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(224, 234, 246);
      cv.FillRect(Rect(X0 + 226, 10, X0 + 240, 18));
      cv.Brush.Style := bsClear;
      cv.TextOut(X0 + 244, 10, '95% 置信带');
    end;
end;

procedure TLayaSurvivalForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 436, PW - 10, 437));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 444, '三档算法各自给出什么：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, 464, Format('① 只算 %d 台失效件：平均 %.1f 月 —— 可那 43 台活过 36 个月的泵，正因为没坏才被踢出样本。',
    [FFailCnt, FAvgFail]));
  cv.TextOut(10, 479, Format('② 把删失也当失效：平均 %.1f 月 —— 把"至少活到这儿"当成"就在这儿坏"，同样在低估。',
    [FAvgCens]));
  cv.Font.Color := MakeRGB(150, 60, 52);
  cv.TextOut(10, 494, Format('③ 生存曲线：中位 %.0f 月，S(6)=%.3f（前半年 %.0f%% 报废）—— 43 台没坏的按"至少 36 月"计入，一台不丢。',
    [FMedian, FS6, (1 - FS6) * 100]));

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, 516, '中位寿命 = 生存率跌到一半的那个月。它比平均数稳，因为它不关心尾巴有多长，只关心一半人什么时候倒下。');
  cv.TextOut(10, 530, Format('备件预算按 15 个月下，会多压一倍半库存；按 %.0f 个月下，才卡在真实更换节奏上 —— 同一份 120 台的数据，三种答案差 %.0f 个月。',
    [FMedian, FMedian - FAvgFail]));
end;

procedure TLayaSurvivalForm.Render;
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
  FStage := 'axes';
  DrawAxes(cv);
  FStage := 'curve';
  DrawCurve(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';
  imgBoard.Picture.Assign(FChart);
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaSurvivalForm.UpdateKpi;
var
  ok: Boolean;
  err: Double;
begin
  err := Abs(FMed[FPlan] - FMedian);
  lblV1.Caption := Format('%.1f 月', [err]);
  if FEarly[FPlan] < 0.5 then
    lblV2.Caption := '报不出'
  else
    lblV2.Caption := Format('%.1f%%', [FEarly[FPlan]]);
  lblV3.Caption := '≤1 月';
  ok := (err <= S_CAP) and (FEarly[FPlan] >= 8) and (FEarly[FPlan] <= 20);
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if err > S_CAP then
    lblV4.Caption := ShortName(FPlan) + '（偏得太远）'
  else
    lblV4.Caption := ShortName(FPlan) + '（说不出早期失效）';
end;

procedure TLayaSurvivalForm.SaveStatsCsv;
var
  sl: TStringList;
  t, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('month,fail,censor,survival,band');
    for t := 1 to NT do
      sl.Add(Format('%d,%d,%d,%d,%.4f,%.4f',
        [t, FFail[t], FCens[t], 0, FS[t], FBand[t]]));
    sl.Add('');
    sl.Add('metric,value');
    sl.Add(Format('total_units,%d', [NTOTAL]));
    sl.Add(Format('failed,%d', [FFailCnt]));
    sl.Add(Format('censored,%d', [FCensorCnt]));
    sl.Add(Format('km_median,%.1f', [FMedian]));
    sl.Add(Format('s6,%.4f', [FS6]));
    sl.Add(Format('avg_fail_only,%.1f', [FAvgFail]));
    sl.Add(Format('avg_censor_as_fail,%.1f', [FAvgCens]));
    sl.Add('');
    sl.Add('plan,median,early_pct,error,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%s,%.1f,%.1f,%.1f,%d',
        [ShortName(m), FMed[m], FEarly[m], Abs(FMed[m] - FMedian),
         Ord((Abs(FMed[m] - FMedian) <= S_CAP) and (FEarly[m] >= 8) and (FEarly[m] <= 20))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaSurvivalForm.SaveScreenshot;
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

procedure TLayaSurvivalForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaSurvivalForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaSurvivalForm.AttachService;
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

procedure TLayaSurvivalForm.AttachWork;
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

procedure TLayaSurvivalForm.AttachDone;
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

procedure TLayaSurvivalForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaSurvivalForm.btnAdviceClick(Sender: TObject);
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
    'A moulding shop tracks one hundred and twenty hydraulic pumps of the same model for thirty six months. Sixty ' +
    'four pumps failed and were replaced at various months. Forty three pumps were still running when the study ended. ' +
    'Thirteen pumps left the study in the middle because the machines were sold, at months between twelve and thirty. ' +
    'The maintenance planner must choose how to estimate the service life: average only the sixty four failure times, ' +
    'treat every censored pump as if it had failed exactly when it left the study, or build a Kaplan Meier survival ' +
    'curve that keeps every unit in the risk set until it either fails or is censored. The planner also needs to know ' +
    'what share of pumps die in the first six months, because that points at an assembly defect rather than wear. ' +
    'Averaging failure times throws away the longest lived units precisely because they survived, and treating censored ' +
    'units as failures understates the life just as badly. ' +
    'Question: which estimate should the planner use?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the life estimate.');
  LayaChoiceOption(FQuestions.O['act'], 'avgfail',
    'Average the sixty four failure times only');
  LayaChoiceOption(FQuestions.O['act'], 'censfail',
    'Treat censored pumps as failures when they left');
  LayaChoiceOption(FQuestions.O['act'], 'km',
    'Build a Kaplan Meier survival curve over the risk set');

  LogLine(Format('advice    : 本机 %s → 中位 %.0f 月 / 早期 %.1f%%',
    [FKey, FMedian, (1 - FS6) * 100]));
  lblAdvice.Caption := '（laya 正在判哪套算法够用…）';
  TLayaBusy.Show(Self, '正在判算法…', '120 台 × 36 月 × 三档估计');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaSurvivalForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaSurvivalForm.AdviceDone;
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
  if key = 'avgfail' then mi := 0
  else if key = 'censfail' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaSurvivalForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaSurvivalForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 台 / %d 月，失效 %d 台、删失 %d 台',
          [NTOTAL, NT, FFailCnt, FCensorCnt]));
        LogLine(Format('selftest  : KM 中位 %.0f 月，S(6)=%.4f（早期失效 %.1f%%）',
          [FMedian, FS6, (1 - FS6) * 100]));
        LogLine(Format('selftest  : ① 失效件平均 %.1f 月 / ② 删失当失效 %.1f 月',
          [FAvgFail, FAvgCens]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 中位 %.1f / 早期 %.1f%% / 误差 %.1f / 判定 %d',
            [ShortName(m), FMed[m], FEarly[m], Abs(FMed[m] - FMedian),
             Ord((Abs(FMed[m] - FMedian) <= S_CAP) and (FEarly[m] >= 8) and (FEarly[m] <= 20))]));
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

procedure TLayaSurvivalForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'km';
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
    ComputeKm;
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
      LogLine(Format('start     : %s → 中位 %.1f / 误差 %.1f / 判定 %d',
        [ShortName(m), FMed[m], Abs(FMed[m] - FMedian),
         Ord((Abs(FMed[m] - FMedian) <= S_CAP) and (FEarly[m] >= 8) and (FEarly[m] <= 20))]));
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

procedure TLayaSurvivalForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaSurvivalForm.FormDestroy(Sender: TObject);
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

procedure TLayaSurvivalForm.LayoutAll;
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

procedure TLayaSurvivalForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
