unit _288_Laya_ValueStream_LCL_Frm;
// ============================================================================
//  _288_Laya_ValueStream - the order takes 23.7 days, only 4.2 hours of it is
//                          actual machining
//
//  A customer waits twenty three point seven days from order to delivery and the
//  plant manager wants to buy faster machines. A value stream map splits every
//  step into working time and waiting time, and the picture is blunt: eight steps
//  add up to four point two hours of machining, while twenty three point five
//  days is queue after queue. Value added time is zero point seven four percent,
//  so the visible stair on the map is almost entirely empty.
//
//  Speeding machining up by twenty percent saves less than an hour and does not
//  move the lead time. Running two steps in parallel saves three days. Removing
//  four intermediate stock points and switching to continuous flow cuts fourteen
//  days at once.
//
//  Read the map before moving: if you have not seen where the time goes, money
//  buys faster waiting.
//
//  Port notes: no RNG here, everything is arithmetic, so the CSV is bit exact by
//  construction. RGB() -> MakeRGB(), sLineBreak -> LineEnding, Ui comes from .lfm.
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
  NSTEP = 8;

  FX0 = 80;        // start of the time axis
  FSC = 20;        // one day is 20 px
  FY0 = 116;       // y of the first stair line
  FDN = 16;        // drop per step on the stair line

  BX0 = 100; BY0 = 288; BWD = 500;   // cycle bars
  CAP_D = 10.0;    // target lead time, days

type
  TLayaValueStreamForm = class(TForm)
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

    FW: array[0..NPLAN-1, 0..NSTEP-1] of Double;   // waiting days per plan
    FCycle: array[0..NPLAN-1] of Double;
    FVa: array[0..NPLAN-1] of Double;
    FBase: Double;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    procedure ComputeAll;
    procedure PickLocal;
    function  ProcH(const m, i: Integer): Double;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    procedure Render;
    procedure DrawFlow(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
  LayaValueStreamForm: TLayaValueStreamForm;

implementation

{$R *.lfm}

const
  PROC_NAME: array[0..NSTEP-1] of string =
    ('接单评审', '下料', '冲压', '焊接', '涂装', '装配', '检验', '包装发运');
  ST_PROC_H: array[0..NSTEP-1] of Double =
    (0.5, 0.3, 0.6, 0.8, 0.5, 0.7, 0.4, 0.4);
  WAIT0: array[0..NSTEP-1] of Double =
    (2.0, 3.0, 4.0, 3.0, 4.0, 3.0, 2.0, 2.5);

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ ------------------------------------------------------------------ models --- }

function TLayaValueStreamForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 焊接与涂装并行排队';
    2: Result := '③ 拆中间库，改连续流';
  else
    Result := '① 加工提速 20%';
  end;
end;

function TLayaValueStreamForm.ShortName(const m: Integer): string;
begin
  case m of
    1: Result := '② 两工序并行';
    2: Result := '③ 连续流';
  else
    Result := '① 加工提速';
  end;
end;

function TLayaValueStreamForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'speedup' then Result := 0
  else if k = 'parallel' then Result := 1
  else Result := 2;
end;

function TLayaValueStreamForm.ProcH(const m, i: Integer): Double;
begin
  if m = 0 then Result := ST_PROC_H[i] * 0.8
  else Result := ST_PROC_H[i];
end;

function TLayaValueStreamForm.OkPlan(const m: Integer): Boolean;
begin
  // criterion: whole order lead time at most 10 days
  Result := FCycle[m] <= CAP_D + 1E-6;
end;

procedure TLayaValueStreamForm.ComputeAll;
var
  m, i: Integer;
  t, ph: Double;
begin
  for i := 0 to NSTEP - 1 do
    begin
      FW[0, i] := WAIT0[i];
      FW[1, i] := WAIT0[i];
      FW[2, i] := WAIT0[i];
    end;

  // plan 2 merges the 3 day queue after welding into painting scheduling
  FW[1, 3] := 0.5;

  // plan 3 turns six stock points into continuous flow
  FW[2, 0] := 0.5;
  FW[2, 1] := 0.5;
  FW[2, 2] := 0.5;
  FW[2, 3] := 0.5;
  FW[2, 4] := 0.5;
  FW[2, 5] := 1.5;

  for m := 0 to NPLAN - 1 do
    begin
      t := 0; ph := 0;
      for i := 0 to NSTEP - 1 do
        begin
          t := t + FW[m, i];
          ph := ph + ProcH(m, i);
        end;
      FCycle[m] := t + ph / 24.0;
      if FCycle[m] > 0 then FVa[m] := ph / (FCycle[m] * 24.0) * 100
      else FVa[m] := 0;
    end;

  t := 0; ph := 0;
  for i := 0 to NSTEP - 1 do
    begin
      t := t + WAIT0[i];
      ph := ph + ST_PROC_H[i];
    end;
  FBase := t + ph / 24.0;

  FPlan := 0;
end;

procedure TLayaValueStreamForm.PickLocal;
begin
  FKey := 'flow';
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaValueStreamForm.Render;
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
  cv.TextOut(10, 6, Format('整单 23.7 天里，真正在加工的时间只有 %.1f 小时  ·  %s',
    [ST_PROC_H[0] + ST_PROC_H[1] + ST_PROC_H[2] + ST_PROC_H[3] + ST_PROC_H[4] +
     ST_PROC_H[5] + ST_PROC_H[6] + ST_PROC_H[7],
     ShortName(FPlan)]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(10, 28, '价值流图：方框是工序，横线是"等"，竖线是"做"。横线长度按天数画，竖线只是示意 —— 一屏就能看出时间花在哪。');
  cv.TextOut(10, 42, '看得见的竖线加起来只有 4.2 小时，剩下 23.5 天全在等。增值时间占比不到 1%，这就是"加工越快、周期不动"的原因。');

  FStage := 'flow';
  DrawFlow(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'plantable';
  DrawPlanTable(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaValueStreamForm.DrawFlow(const cv: TCanvas);
var
  i, x, y, x2, cx, ly: Integer;
  w: Double;
  s: string;
begin
  // process boxes, evenly spaced in flow order (position is not time)
  for i := 0 to NSTEP - 1 do
    begin
      cx := 76 + i * 68;
      ly := 56;

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(246, 249, 253);
      cv.Pen.Width := 1;
      cv.Pen.Color := MakeRGB(140, 164, 196);
      cv.Rectangle(cx - 20, ly, cx + 20, ly + 30);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(44, 64, 96);
      s := PROC_NAME[i];
      cv.TextOut(cx - cv.TextWidth(s) div 2, ly + 3, s);

      cv.Font.Size := 6;
      cv.Font.Color := MakeRGB(120, 132, 150);
      s := Format('%.1fh', [ProcH(FPlan, i)]);
      cv.TextOut(cx - cv.TextWidth(s) div 2, ly + 17, s);
    end;

  // start marker
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(206, 210, 218);
  cv.Pen.Style := psDot;
  cv.MoveTo(FX0, 104);
  cv.LineTo(FX0, FY0 + 8 * FDN + 8);
  cv.Pen.Style := psSolid;

  x := FX0;
  y := FY0;

  for i := 0 to NSTEP - 1 do
    begin
      // waiting leg, horizontal, length is the number of days
      w := FW[FPlan, i] * FSC;
      x2 := x + Round(w);
      cv.Pen.Width := 2;
      cv.Pen.Color := MakeRGB(178, 190, 208);
      cv.MoveTo(x, y);
      cv.LineTo(x2, y);

      // label the wait only if the leg is wide enough
      if w >= 18 then
        begin
          s := Format('%.1f', [FW[FPlan, i]]);
          cv.Font.Size := 7;
          cv.Font.Style := [];
          cv.Font.Color := MakeRGB(150, 154, 162);
          cv.TextOut(x + Round(w / 2) - cv.TextWidth(s) div 2, y + 2, s);
        end;

      // working leg, vertical and thick
      cv.Pen.Width := 4;
      cv.Pen.Color := MakeRGB(56, 92, 150);
      cv.MoveTo(x2, y);
      cv.LineTo(x2, y + FDN);

      x := x2;
      y := y + FDN;
    end;

  // end marker
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(206, 210, 218);
  cv.Pen.Style := psDot;
  cv.MoveTo(x, 104);
  cv.LineTo(x, FY0 + 8 * FDN + 8);
  cv.Pen.Style := psSolid;

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(146, 150, 158);
  s := Format('交付 %.1f 天', [FCycle[FPlan]]);
  cv.TextOut(x - cv.TextWidth(s) + 6, 92, s);

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(FX0 - 8, 92, '下单');

  // axis note
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, FY0 + 8 * FDN + 10, '每格 1 天（20 px）');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(56, 92, 150);
  cv.TextOut(140, FY0 + 8 * FDN + 9, Format('加工合计 %.1f 小时 / 等待合计 %.1f 天',
    [ProcH(FPlan, 0) + ProcH(FPlan, 1) + ProcH(FPlan, 2) + ProcH(FPlan, 3) +
     ProcH(FPlan, 4) + ProcH(FPlan, 5) + ProcH(FPlan, 6) + ProcH(FPlan, 7),
     FCycle[FPlan] - (ProcH(FPlan, 0) + ProcH(FPlan, 1) + ProcH(FPlan, 2) + ProcH(FPlan, 3) +
     ProcH(FPlan, 4) + ProcH(FPlan, 5) + ProcH(FPlan, 6) + ProcH(FPlan, 7)) / 24.0]));
end;

procedure TLayaValueStreamForm.DrawBars(const cv: TCanvas);
var
  m, y, w, xc: Integer;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 268, '三种打法下的整单周期（红线 = 10 天目标）');

  // target line
  xc := BX0 + Round(CAP_D / 24.0 * BWD);
  cv.Pen.Width := 1;
  cv.Pen.Color := MakeRGB(196, 72, 64);
  cv.Pen.Style := psDash;
  cv.MoveTo(xc, BY0 - 2);
  cv.LineTo(xc, BY0 + 3 * 24 + 4);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(186, 62, 56);

  for m := 0 to NPLAN - 1 do
    begin
      y := BY0 + m * 24;
      w := Round(FCycle[m] / 24.0 * BWD);
      if w > BWD then w := BWD;

      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(90, 94, 102);
      cv.TextOut(10, y, ShortName(m));

      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(206, 150, 140);
      cv.FillRect(Rect(BX0, y - 1, BX0 + w, y + 13));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(56, 60, 70);
      s := Format('%.1f 天', [FCycle[m]]);
      cv.TextOut(BX0 + w + 5, y + 1, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaValueStreamForm.DrawPlanTable(const cv: TCanvas);
var
  m, y0: Integer;
  ok: Boolean;
  s: string;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 368, '算什么、改哪里、结果（判据：整单周期 ≤ 10 天）');

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(250, 382, '周期');
  cv.TextOut(316, 382, '增值占比');
  cv.TextOut(400, 382, '比不改善少');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 396 + m * 18;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 13));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      cv.Font.Color := MakeRGB(56, 60, 70);
      cv.TextOut(250, y0, Format('%.1f 天', [FCycle[m]]));
      cv.TextOut(316, y0, Format('%.2f%%', [FVa[m]]));
      cv.TextOut(400, y0, Format('%.1f 天', [FBase - FCycle[m]]));

      cv.Font.Style := [fsBold];
      if ok then begin cv.Font.Color := MakeRGB(46, 122, 86); s := '能交付'; end
      else if m = 0 then begin cv.Font.Color := MakeRGB(186, 74, 66); s := '白花钱'; end
      else begin cv.Font.Color := MakeRGB(186, 120, 60); s := '只够半程'; end;
      cv.TextOut(540, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaValueStreamForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 452, Format('① 买设备把加工提速 20%%：4.2 小时变 3.4 小时，整单 %.1f 天只缩到 %.1f 天 —— 省下 0.8 小时还不够一次交接班。', [FBase, FCycle[0]]));
  cv.TextOut(10, 470, Format('② 焊接与涂装并行排队：整单 %.1f → %.1f 天，砍掉 %.1f 天。方向对了，但 8 个库存点只动了 1 个。', [FBase, FCycle[1], FBase - FCycle[1]]));
  cv.TextOut(10, 488, Format('③ 拆掉六个中间库改连续流：整单 %.1f → %.1f 天，一次砍掉 %.1f 天。不用买设备，改的是「货停在哪儿」。', [FBase, FCycle[2], FBase - FCycle[2]]));
  cv.TextOut(10, 506, '看图的顺序永远是先横后竖：先量横线（等），再量竖线（做）。横线长得离谱的时候，竖线再快也没意义。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaValueStreamForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f 天', [FCycle[FPlan]]);
  lblV2.Caption := Format('%.2f%%', [FVa[FPlan]]);
  lblV3.Caption := Format('%.1f 天', [FCycle[0] - FCycle[FPlan]]);
  lblV4.Caption := ShortName(FPlan);

  lblRule.Caption :=
    '价值流图怎么读：' + LineEnding +
    '· 方框 = 一道工序，框里是这道工序的加工时长；' + LineEnding +
    '· 横线 = 货停在那儿等，长度按天数画；' + LineEnding +
    '· 粗竖线 = 真正在加工，只有 4 px；' + LineEnding +
    '· 增值占比 = 加工时间 ÷ 整单周期；' + LineEnding +
    '· 制造业常见 0.5%~5%，低于 1% 说明瓶颈全在库存；' + LineEnding +
    '· 先量横线再量竖线 —— 横线长得离谱时，' + LineEnding +
    '  竖线再快也救不了交付。';
end;

procedure TLayaValueStreamForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('#steps,cap_days');
    sl.Add(Format('%d,%.1f', [NSTEP, CAP_D]));
    sl.Add('#step,name,proc_h');
    for i := 0 to NSTEP - 1 do
      sl.Add(Format('%d,%s,%.2f', [i + 1, PROC_NAME[i], ST_PROC_H[i]]));
    sl.Add('#plan,cycle_days,va_pct,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.3f,%.3f,%d', [m + 1, FCycle[m], FVa[m], Ord(OkPlan(m))]));
    sl.Add('#plan,step,wait_days');
    for m := 0 to NPLAN - 1 do
      for i := 0 to NSTEP - 1 do
        sl.Add(Format('%d,%d,%.2f', [m + 1, i + 1, FW[m, i]]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaValueStreamForm.SaveScreenshot;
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

procedure TLayaValueStreamForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaValueStreamForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaValueStreamForm.AttachService;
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

procedure TLayaValueStreamForm.AttachWork;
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

procedure TLayaValueStreamForm.AttachDone;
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

procedure TLayaValueStreamForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaValueStreamForm.btnAdviceClick(Sender: TObject);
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
    'An order takes twenty three point seven days from customer order to delivery, and the plant ' +
    'manager wants to buy faster machines because he thinks machining is too slow. A value stream ' +
    'map lays out eight process steps as boxes, with every step split into working time and waiting ' +
    'time. The truth: all eight steps together add up to four point two hours of actual machining, ' +
    'while twenty three point five days is spent waiting, in queue after queue, between the steps. ' +
    'Value added time is zero point seven four percent of the total lead time. Speeding up machining ' +
    'by twenty percent saves less than one hour and the lead time does not move at all. Running two ' +
    'steps in parallel saves about two and a half days, which is one of eight inventory points. Only ' +
    'removing the intermediate stock points and switching to continuous flow cuts more than fourteen ' +
    'days. The target is ten days or less. ' +
    'Question: which improvement should be funded?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the improvement to fund.');
  LayaChoiceOption(FQuestions.O['act'], 'speedup',
    'Buy faster machines and raise machining speed by twenty percent');
  LayaChoiceOption(FQuestions.O['act'], 'parallel',
    'Run welding and painting queues in parallel to save two and a half days');
  LayaChoiceOption(FQuestions.O['act'], 'flow',
    'Remove the intermediate stock points and change to continuous flow');

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判该投哪个…）';
  TLayaBusy.Show(Self, '正在判改善方向…', '价值流图 × 三种打法');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaValueStreamForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaValueStreamForm.AdviceDone;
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
      '本机：' + FKey + LineEnding + '不一致 —— 由运营总监最后定';

  FPlan := IdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaValueStreamForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine('plan      : ' + PlanName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaValueStreamForm.TimerTick(Sender: TObject);
var
  m, i: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 道工序 / 目标周期 %.0f 天', [NSTEP, CAP_D]));
        for i := 0 to NSTEP - 1 do
          LogLine(Format('selftest  : 工序 %d %s 加工 %.1fh 等待 %.1f 天',
            [i + 1, PROC_NAME[i], ST_PROC_H[i], WAIT0[i]]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 周期 %.2f 天 / 增值 %.2f%% / 判定 %d',
            [PlanName(m), FCycle[m], FVa[m], Ord(OkPlan(m))]));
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

procedure TLayaValueStreamForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'flow';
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

procedure TLayaValueStreamForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaValueStreamForm.FormDestroy(Sender: TObject);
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

procedure TLayaValueStreamForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 120;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaValueStreamForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
