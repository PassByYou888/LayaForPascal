unit ValueStream;
// ============================================================================
//  _288_Laya_ValueStream - 订单走了 23.7 天，真正在加工的时间只有 4.2 小时
//
//  痛点：客户从下单到收货 23.7 天，老板拍桌子说"加工太慢，上设备提速"。
//  价值流图（VSM）把每个工序拆成"加工时间"和"等待/库存时间"两段画出来，
//  真相是：8 道工序加工加起来 4.2 小时，中间 23.5 天全在等 —— 等评审、
//  等料、等冲压排产、等焊完、等涂装线空出来、等装配齐套、等检验、等车。
//  增值时间占比 0.74%，也就是说图上那条看得见的"下降"几乎全是空的。
//
//  提速 20% 只能省下不到 1 小时，周期动都不动；把两道工序并行也只省 3 天。
//  真正的杠杆是把 4 个中间库存点改成连续流，一次砍掉 14 天。
//
//  结论：先看图再动手。没看清"时间花在哪"，花钱买设备只会买到更快的等待。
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
  NPLAN = 3;
  NSTEP = 8;

  FX0 = 80;        // 时间轴起点
  FSC = 20;        // 1 天 = 20 px
  FY0 = 116;       // 阶梯线起始 y
  FDN = 16;        // 每道工序在阶梯线上下降的高度

  BX0 = 100; BY0 = 288; BWD = 500;   // 周期条形
  CAP_D = 10.0;    // 目标周期（天）

type
  TLayaValueStreamForm = class(TForm)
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

    FW: array[0..NPLAN-1, 0..NSTEP-1] of Double;   // 各方案的等待天数
    FCycle: array[0..NPLAN-1] of Double;
    FVa: array[0..NPLAN-1] of Double;
    FBase: Double;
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
    function  ProcH(const m, i: Integer): Double;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  ShortName(const m: Integer): string;
    procedure Render;
    procedure DrawFlow(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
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
  LayaValueStreamForm: TLayaValueStreamForm;

implementation

const
  PROC_NAME: array[0..NSTEP-1] of string =
    ('接单评审', '下料', '冲压', '焊接', '涂装', '装配', '检验', '包装发运');
  PROC_H: array[0..NSTEP-1] of Double =
    (0.5, 0.3, 0.6, 0.8, 0.5, 0.7, 0.4, 0.4);
  WAIT0: array[0..NSTEP-1] of Double =
    (2.0, 3.0, 4.0, 3.0, 4.0, 3.0, 2.0, 2.5);

{$R *.dfm}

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

function TLayaValueStreamForm.ProcH(const m, i: Integer): Double;
begin
  if m = 0 then Result := PROC_H[i] * 0.8
  else Result := PROC_H[i];
end;

function TLayaValueStreamForm.OkPlan(const m: Integer): Boolean;
begin
  // 判据：整单交付周期 ≤ 10 天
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

  // ② 焊接后的 3 天排队并进涂装排产，只留 0.5 天衔接
  FW[1, 3] := 0.5;

  // ③ 六个库存点（评审后 / 下料后 / 冲压后 / 焊接后 / 涂装后 / 装配后）改连续流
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
      ph := ph + PROC_H[i];
    end;
  FBase := t + ph / 24.0;

  FPlan := 0;
end;

procedure TLayaValueStreamForm.PickLocal;
begin
  FKey := 'flow';
end;

procedure TLayaValueStreamForm.Render;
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
  cv.TextOut(10, 6, Format('整单 23.7 天里，真正在加工的时间只有 %.1f 小时  ·  %s',
    [PROC_H[0] + PROC_H[1] + PROC_H[2] + PROC_H[3] + PROC_H[4] + PROC_H[5] + PROC_H[6] + PROC_H[7],
     ShortName(FPlan)]));

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(10, 28, '价值流图：方框是工序，横线是"等"，竖线是"做"。横线长度按天数画，竖线只是示意 —— 一屏就能看出时间花在哪。');
  cv.TextOut(10, 42, '看得见的竖线加起来只有 4.2 小时，剩下 23.5 天全在等。增值时间占比不到 1%，这就是"加工越快、周期不动"的原因。');

  DrawFlow(cv);
  DrawBars(cv);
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

procedure TLayaValueStreamForm.DrawFlow(const cv: TCanvas);
var
  i, x, y, x2, cx, ly: Integer;
  w: Double;
  s: string;
begin
  // 工序框：按流程顺序等距排列（位置不代表时间）
  for i := 0 to NSTEP - 1 do
    begin
      cx := 76 + i * 68;
      ly := 56;

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(246, 249, 253);
      cv.Pen.Width := 1;
      cv.Pen.Color := RGB(140, 164, 196);
      cv.Rectangle(cx - 20, ly, cx + 20, ly + 30);
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(44, 64, 96);
      s := PROC_NAME[i];
      cv.TextOut(cx - cv.TextWidth(s) div 2, ly + 3, s);

      cv.Font.Size := 6;
      cv.Font.Color := RGB(120, 132, 150);
      s := Format('%.1fh', [ProcH(FPlan, i)]);
      cv.TextOut(cx - cv.TextWidth(s) div 2, ly + 17, s);
    end;

  // 起止标记
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(206, 210, 218);
  cv.Pen.Style := psDot;
  cv.MoveTo(FX0, 104);
  cv.LineTo(FX0, FY0 + 8 * FDN + 8);
  cv.Pen.Style := psSolid;

  x := FX0;
  y := FY0;

  for i := 0 to NSTEP - 1 do
    begin
      // 等待段（横线，长度 = 天数）
      w := FW[FPlan, i] * FSC;
      x2 := x + Round(w);
      cv.Pen.Width := 2;
      cv.Pen.Color := RGB(178, 190, 208);
      cv.MoveTo(x, y);
      cv.LineTo(x2, y);

      // 等待天数（只有够宽才标）
      if w >= 18 then
        begin
          s := Format('%.1f', [FW[FPlan, i]]);
          cv.Font.Size := 7;
          cv.Font.Style := [];
          cv.Font.Color := RGB(150, 154, 162);
          cv.TextOut(x + Round(w / 2) - cv.TextWidth(s) div 2, y + 2, s);
        end;

      // 加工段（竖线，粗）
      cv.Pen.Width := 4;
      cv.Pen.Color := RGB(56, 92, 150);
      cv.MoveTo(x2, y);
      cv.LineTo(x2, y + FDN);

      x := x2;
      y := y + FDN;
    end;

  // 终点
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(206, 210, 218);
  cv.Pen.Style := psDot;
  cv.MoveTo(x, 104);
  cv.LineTo(x, FY0 + 8 * FDN + 8);
  cv.Pen.Style := psSolid;

  cv.Font.Size := 7;
  cv.Font.Color := RGB(146, 150, 158);
  s := Format('交付 %.1f 天', [FCycle[FPlan]]);
  cv.TextOut(x - cv.TextWidth(s) + 6, 92, s);

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(FX0 - 8, 92, '下单');

  // 轴说明
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, FY0 + 8 * FDN + 10, '每格 1 天（20 px）');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(56, 92, 150);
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
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 268, '三种打法下的整单周期（红线 = 10 天目标）');

  // 目标线
  xc := BX0 + Round(CAP_D / 24.0 * BWD);
  cv.Pen.Width := 1;
  cv.Pen.Color := RGB(196, 72, 64);
  cv.Pen.Style := psDash;
  cv.MoveTo(xc, BY0 - 2);
  cv.LineTo(xc, BY0 + 3 * 24 + 4);
  cv.Pen.Style := psSolid;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(186, 62, 56);

  for m := 0 to NPLAN - 1 do
    begin
      y := BY0 + m * 24;
      w := Round(FCycle[m] / 24.0 * BWD);
      if w > BWD then w := BWD;

      cv.Font.Size := 8;
      cv.Font.Color := RGB(90, 94, 102);
      cv.TextOut(10, y, ShortName(m));

      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(206, 150, 140);
      cv.FillRect(Rect(BX0, y - 1, BX0 + w, y + 13));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 7;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(56, 60, 70);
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
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 368, '算什么、改哪里、结果（判据：整单周期 ≤ 10 天）');

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(250, 382, '周期');
  cv.TextOut(316, 382, '增值占比');
  cv.TextOut(400, 382, '比不改善少');

  for m := 0 to NPLAN - 1 do
    begin
      y0 := 396 + m * 18;
      ok := OkPlan(m);

      cv.Brush.Style := bsSolid;
      if ok then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(10, y0 + 1, 14, y0 + 13));
      cv.Brush.Style := bsClear;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(20, y0, PlanName(m));

      cv.Font.Color := RGB(56, 60, 70);
      cv.TextOut(250, y0, Format('%.1f 天', [FCycle[m]]));
      cv.TextOut(316, y0, Format('%.2f%%', [FVa[m]]));
      cv.TextOut(400, y0, Format('%.1f 天', [FBase - FCycle[m]]));

      cv.Font.Style := [fsBold];
      if ok then begin cv.Font.Color := RGB(46, 122, 86); s := '能交付'; end
      else if m = 0 then begin cv.Font.Color := RGB(186, 74, 66); s := '白花钱'; end
      else begin cv.Font.Color := RGB(186, 120, 60); s := '只够半程'; end;
      cv.TextOut(540, y0, s);
      cv.Font.Style := [];
    end;
end;

procedure TLayaValueStreamForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(70, 74, 82);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 452, Format('① 买设备把加工提速 20%%：4.2 小时变 3.4 小时，整单 %.1f 天只缩到 %.1f 天 —— 省下 0.8 小时还不够一次交接班。', [FBase, FCycle[0]]));
  cv.TextOut(10, 470, Format('② 焊接与涂装并行排队：整单 %.1f → %.1f 天，砍掉 %.1f 天。方向对了，但 8 个库存点只动了 1 个。', [FBase, FCycle[1], FBase - FCycle[1]]));
  cv.TextOut(10, 488, Format('③ 拆掉六个中间库改连续流：整单 %.1f → %.1f 天，一次砍掉 %.1f 天。不用买设备，改的是「货停在哪儿」。', [FBase, FCycle[2], FBase - FCycle[2]]));
  cv.TextOut(10, 506, '看图的顺序永远是先横后竖：先量横线（等），再量竖线（做）。横线长得离谱的时候，竖线再快也没意义。');
end;

procedure TLayaValueStreamForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f 天', [FCycle[FPlan]]);
  lblV2.Caption := Format('%.2f%%', [FVa[FPlan]]);
  lblV3.Caption := Format('%.1f 天', [FCycle[0] - FCycle[FPlan]]);
  lblV4.Caption := ShortName(FPlan);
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
      sl.Add(Format('%d,%s,%.2f', [i + 1, PROC_NAME[i], PROC_H[i]]));
    sl.Add('#plan,cycle_days,va_pct,ok');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%.3f,%.3f,%d', [m + 1, FCycle[m], FVa[m], Ord(OkPlan(m))]));
    sl.Add('#plan,step,wait_days');
    for m := 0 to NPLAN - 1 do
      for i := 0 to NSTEP - 1 do
        sl.Add(Format('%d,%d,%.2f', [m + 1, i + 1, FW[m, i]]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaValueStreamForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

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
            [i + 1, PROC_NAME[i], PROC_H[i], WAIT0[i]]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 周期 %.2f 天 / 增值 %.2f%% / 判定 %d',
            [PlanName(m), FCycle[m], FVa[m], Ord(OkPlan(m))]));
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
  FRunner.Start(AttachWork, AttachDone);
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

  mi := 2;
  if FKey = 'speedup' then mi := 0
  else if FKey = 'parallel' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 判定 %d', [FKey, Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在判该投哪个…）';
  TLayaBusy.Show(Self, '正在判改善方向…', '价值流图 × 三种打法');
  FRunner.Start(AdviceWork, AdviceDone);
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由运营总监最后定';

  mi := 2;
  if FKey = 'speedup' then mi := 0
  else if FKey = 'parallel' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaValueStreamForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod NPLAN;
  Render;
  UpdateKpi;
  LogLine('plan      : ' + PlanName(FPlan));
end;

procedure TLayaValueStreamForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FKey := 'flow';

  Caption := '订单走了 23.7 天，真正在加工的时间只有 4.2 小时（VCL）';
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

procedure TLayaValueStreamForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaValueStreamForm.FormDestroy(Sender: TObject);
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

procedure TLayaValueStreamForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 120;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '订单走了 23.7 天，真正在加工的时间只有 4.2 小时';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：客户下单到收货 23.7 天，老板说"加工太慢，买设备"。价值流图把 8 道工序拆成"加工"与"等待"两段画出来，' +
        '真相是 8 道工序加工加起来只有 4.2 小时，中间 23.5 天全在等 —— 等评审、等料、等排产、等涂装线空出来、等检验、等车。' +
        '增值时间占比 0.74%。图上一眼看出：该改的是"货停在哪儿"，不是"机器转多快"。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】这笔钱该投哪 ③【换方案】看提速 / 并行 / 连续流各自的周期';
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
      Parent := Self; Left := 10; Top := 120; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '价值流图：横线是等待（按天数画）/ 粗竖线是加工（4px，全厂加起来 4.2 小时）';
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
      Parent := Self; Left := 738; Top := 120; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '整单周期'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 130; Top := 8; Caption := '增值占比'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 130; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 218; Top := 8; Caption := '比不改善'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 218; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前打法'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：先改哪'; OnClick := btnAdviceClick;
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
        '价值流图怎么读：' + sLineBreak +
        '· 方框 = 一道工序，框里是这道工序的加工时长；' + sLineBreak +
        '· 横线 = 货停在那儿等，长度按天数画；' + sLineBreak +
        '· 粗竖线 = 真正在加工，只有 4 px；' + sLineBreak +
        '· 增值占比 = 加工时间 ÷ 整单周期；' + sLineBreak +
        '· 制造业常见 0.5%~5%，低于 1% 说明瓶颈全在库存；' + sLineBreak +
        '· 先量横线再量竖线 —— 横线长得离谱时，' + sLineBreak +
        '  竖线再快也救不了交付。';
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

procedure TLayaValueStreamForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaValueStreamForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
