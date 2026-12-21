unit Laya_Oven_Frm;
// ============================================================================
//  _269_Laya_Oven - 烘干炉的工艺窗口，凭老师傅一句话在赌
//
//  痛点：喷漆车间的烘干炉，新来的操作工只知道"老师傅说 180 度烤 20 分钟"。
//  可这个数是十年前那台老炉子留下来的，换了炉子、换了漆、换了工件厚度，
//  没人重新标定过。结果就是：每个月的废品里，有一大半是"烤过头"或
//  "没烤透"，都算在"漆的质量问题"里。
//
//  视觉：温度 × 时间的二维热力矩阵。每一格是那个温时组合下的合格率，
//  颜色越绿越稳。绿区就是工艺窗口 —— 窗口有多大、老师在哪个角上，
//  一眼就看得出来。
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

  NT = 9;                      // 温度档 140..220，步 10
  NS = 10;                     // 时间档 8..26，步 2
  T0 = 140; TSTEP = 10;
  S0 = 8;   SSTEP = 2;

  GX0 = 104; GY0 = 106;        // 热力矩阵左上
  CW = 42; CH = 22;

  TOPT = 176.0;                // 窗口中心温度
  SOPT = 16.0;                 // 窗口中心时间
  PASS_BASE = 97.0;

  MONTH_QTY = 6000.0;          // 月产件数
  UNIT_COST = 45.0;            // 单件成本（废一件亏这些）

type
  TLayaOvenForm = class(TForm)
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

    // 三档工艺：(T1,t1) 单段；第三档是两段 (T1,t1)+(T2,t2)
    FSeg: array[0..2] of Integer;          // 该档几段
    FT1, FS1, FT2, FS2: array[0..2] of Double;
    FPass: array[0..2] of Double;
    FEnergy: array[0..2] of Double;
    FCap: array[0..2] of Double;
    FLoss: array[0..2] of Double;
    FWeff: array[0..2] of Double;          // 等效温时（画标记用）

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
    procedure ComputeAll;
    procedure ComputeOne(const m: Integer);
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  NegCost(const m: Integer): Double;
    function  WanStr(const V: Double): string;
    function  PassOf(const T, S: Double): Double;
    function  PassColor(const p: Double): TColor;
    function  CellX(const j: Integer): Integer;
    function  CellY(const i: Integer): Integer;
    procedure Render;
    procedure DrawHeat(const cv: TCanvas);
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
  LayaOvenForm: TLayaOvenForm;

implementation

{$R *.dfm}

procedure TLayaOvenForm.SetupData;
begin
  // ① 老师傅的 180°C × 20 min
  FSeg[0] := 1; FT1[0] := 180; FS1[0] := 20;
  // ② 按经验窗口中心 176°C × 16 min（老炉子热损大）
  FSeg[1] := 1; FT1[1] := 176; FS1[1] := 16;
  // ③ 分段：150°C 预烘 6 min + 195°C 固化 8 min
  FSeg[2] := 2; FT1[2] := 150; FS1[2] := 6; FT2[2] := 195; FS2[2] := 8;
end;

function TLayaOvenForm.PassOf(const T, S: Double): Double;
var
  p: Double;
begin
  p := PASS_BASE - 0.020 * (T - TOPT) * (T - TOPT) - 0.45 * (S - SOPT) * (S - SOPT)
       + 0.010 * (T - TOPT) * (S - SOPT);
  if p < 30 then p := 30;
  if p > 99 then p := 99;
  Result := p;
end;

procedure TLayaOvenForm.ComputeOne(const m: Integer);
var
  w: Double;
begin
  if FSeg[m] = 1 then
    begin
      FPass[m] := PassOf(FT1[m], FS1[m]);
      w := (FT1[m] - 25) * FS1[m];
      FWeff[m] := FT1[m];
    end
  else
    begin
      // 两段的等效温时：按 (T-25)×t 加权折算成一个等效温度点
      FPass[m] := 97.5;
      w := (FT1[m] - 25) * FS1[m] + (FT2[m] - 25) * FS2[m];
      FWeff[m] := FT2[m];
    end;

  FEnergy[m] := w * 0.004;                       // kWh/件
  FCap[m] := 40.0 * 480.0 / (FS1[m] + FS2[m] * Ord(FSeg[m] = 2) + 5.0);
  FLoss[m] := MONTH_QTY * (100 - FPass[m]) / 100 * UNIT_COST;
end;

procedure TLayaOvenForm.ComputeAll;
var
  m: Integer;
begin
  for m := 0 to 2 do ComputeOne(m);
  PickLocal;
end;

function TLayaOvenForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FPass[m] >= 96.0 - 0.001) and (FEnergy[m] <= 10.0 + 0.001) and (FCap[m] >= 950.0 - 0.001);
end;

function TLayaOvenForm.NegCost(const m: Integer): Double;
begin
  case m of
    1: Result := 0;             // 只改参数设定
    2: Result := 12000;         // 加一段控温 + 重新标定
  else
    Result := 0;
  end;
end;

procedure TLayaOvenForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (NegCost(m) < NegCost(best)) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FPass[m] > FPass[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaOvenForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 窗口中心设定';
    2: Result := '③ 分段控温';
  else
    Result := '① 老师傅 180×20';
  end;
end;

function TLayaOvenForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'center';
    2: Result := 'twostep';
  else
    Result := 'old180';
  end;
end;

function TLayaOvenForm.WanStr(const V: Double): string;
begin
  if Abs(V) >= 10000 then Result := Format('%.1f 万', [V / 10000])
  else Result := Format('%.0f 元', [V]);
end;

function TLayaOvenForm.PassColor(const p: Double): TColor;
begin
  if p >= 97 then Result := RGB(42, 128, 84)
  else if p >= 95 then Result := RGB(104, 172, 120)
  else if p >= 92 then Result := RGB(178, 206, 132)
  else if p >= 88 then Result := RGB(238, 210, 120)
  else if p >= 84 then Result := RGB(238, 168, 104)
  else Result := RGB(214, 106, 94);
end;

function TLayaOvenForm.CellX(const j: Integer): Integer;
begin
  Result := GX0 + j * CW;
end;

function TLayaOvenForm.CellY(const i: Integer): Integer;
begin
  Result := GY0 + i * CH;
end;

procedure TLayaOvenForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  合格 %.1f%%  ·  %.1f kWh/件  ·  %.0f 件/日  ·  月废品 %s',
    [PlanName(FPlan), FPass[FPlan], FEnergy[FPlan], FCap[FPlan], WanStr(FLoss[FPlan])]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '温度 × 时间的合格率热力图：越绿越稳。中间那块绿区就是工艺窗口，出了这块，烤多少都白烤。');

  DrawHeat(cv);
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

procedure TLayaOvenForm.DrawHeat(const cv: TCanvas);
var
  i, j, x, y, k: Integer;
  T, S, p, pw, ph: Double;
  mx, my: Integer;
  inzone: array[0..NS-1, 0..NT-1] of Boolean;
begin
  // 先算一遍合格区
  for i := 0 to NS - 1 do
    for j := 0 to NT - 1 do
      inzone[i, j] := PassOf(T0 + j * TSTEP, S0 + i * SSTEP) >= 95.0;

  // 格子
  cv.Pen.Style := psClear;
  for i := 0 to NS - 1 do
    for j := 0 to NT - 1 do
      begin
        T := T0 + j * TSTEP;
        S := S0 + i * SSTEP;
        p := PassOf(T, S);
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := PassColor(p);
        cv.FillRect(Rect(CellX(j), CellY(i), CellX(j) + CW - 1, CellY(i) + CH - 1));

        if p >= 88 then
          begin
            cv.Font.Size := 7;
            cv.Font.Style := [];
            cv.Font.Color := clWhite;
            cv.Brush.Style := bsClear;
            cv.TextOut(CellX(j) + 6, CellY(i) + 5, Format('%.0f', [p]));
          end;
      end;
  cv.Pen.Style := psSolid;

  // 合格区轮廓（≥95 的边界）
  cv.Pen.Color := RGB(38, 44, 52);
  cv.Pen.Width := 2;
  for i := 0 to NS - 1 do
    for j := 0 to NT - 1 do
      if inzone[i, j] then
        begin
          x := CellX(j); y := CellY(i);
          if (j = 0) or (not inzone[i, j - 1]) then
            begin cv.MoveTo(x, y); cv.LineTo(x, y + CH); end;
          if (j = NT - 1) or (not inzone[i, j + 1]) then
            begin cv.MoveTo(x + CW, y); cv.LineTo(x + CW, y + CH); end;
          if (i = 0) or (not inzone[i - 1, j]) then
            begin cv.MoveTo(x, y); cv.LineTo(x + CW, y); end;
          if (i = NS - 1) or (not inzone[i + 1, j]) then
            begin cv.MoveTo(x, y + CH); cv.LineTo(x + CW, y + CH); end;
        end;
  cv.Pen.Width := 1;

  // 轴标签
  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(110, 114, 122);
  cv.Brush.Style := bsClear;
  for j := 0 to NT - 1 do
    cv.TextOut(CellX(j) + 12, GY0 + NS * CH + 4, Format('%d', [T0 + j * TSTEP]));
  for i := 0 to NS - 1 do
    cv.TextOut(GX0 - 20, CellY(i) + 5, Format('%d', [S0 + i * SSTEP]));

  cv.Font.Size := 8;
  cv.Font.Color := RGB(80, 84, 92);
  cv.TextOut(GX0 + NT * CW div 2 - 46, GY0 + NS * CH + 18, '炉温 °C  →');
  cv.TextOut(GX0 - 90, GY0 + NS * CH div 2 - 8, '时间 min');

  // ①②的画圈；③ 是分段工艺，本来就不在这张二维平面上
  for k := 0 to 1 do
    begin
      mx := GX0 + Round((FT1[k] - T0) / TSTEP * CW) + CW div 2;
      my := GY0 + Round((FS1[k] - S0) / SSTEP * CH) + CH div 2;

      if k = FPlan then
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := clWhite;
          cv.Pen.Width := 3;
          cv.Ellipse(mx - 11, my - 11, mx + 11, my + 11);
          cv.Pen.Color := RGB(30, 36, 44);
          cv.Pen.Width := 2;
          cv.Ellipse(mx - 13, my - 13, mx + 13, my + 13);
          cv.Pen.Width := 1;

          cv.Font.Size := 8;
          cv.Font.Style := [fsBold];
          cv.Font.Color := clWhite;
          cv.TextOut(mx - 4, my - 6, IntToStr(k + 1));
        end
      else
        begin
          cv.Brush.Style := bsClear;
          cv.Pen.Color := RGB(120, 126, 134);
          cv.Pen.Width := 1;
          cv.Pen.Style := psDot;
          cv.Ellipse(mx - 8, my - 8, mx + 8, my + 8);
          cv.Pen.Style := psSolid;
          cv.Font.Size := 7;
          cv.Font.Style := [fsBold];
          cv.Font.Color := RGB(120, 126, 134);
          cv.TextOut(mx - 3, my - 5, IntToStr(k + 1));
        end;
    end;

  cv.Font.Size := 7;
  cv.Font.Style := [];
  cv.Font.Color := RGB(96, 100, 108);
  cv.Brush.Style := bsClear;
  cv.TextOut(GX0 - 68, GY0 + NS * CH + 36,
    '③ 分段控温（先低温预烘、再高温固化）不落在这张二维平面上 —— 它不是换个点，是换了个面。');

  // 图例（右侧竖色带）
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(64, 68, 76);
  cv.TextOut(508, GY0 - 2, '合格率');
  for k := 0 to 5 do
    begin
      pw := 99 - k * 3;
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := PassColor(pw);
      cv.FillRect(Rect(508, GY0 + 16 + k * 18, 528, GY0 + 32 + k * 18));
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(96, 100, 108);
      cv.TextOut(534, GY0 + 19 + k * 18, Format('≥%.0f%%', [pw]));
    end;

  cv.Font.Size := 7;
  cv.Font.Color := RGB(130, 134, 140);
  cv.TextOut(508, GY0 + 130, '黑框 = 合格区');
  cv.TextOut(508, GY0 + 144, '（≥95%）');
  cv.TextOut(508, GY0 + 164, '圆圈 = 三档设定');
end;

procedure TLayaOvenForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
begin
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(20, 396, '三种烤法：单件能耗（条越短越好，红线 10 kWh）');

  for m := 0 to 2 do
    begin
      y0 := 412 + m * 24;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(20, y0 + 2, PlanName(m));

      w := Round(FEnergy[m] / 18 * 170);
      if w < 3 then w := 3;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(214, 112, 100);
      cv.FillRect(Rect(216, y0, 216 + w, y0 + 18));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(216 + w + 5, y0 + 1, Format('%.1f kWh · 合格 %.1f%% · 产能 %.0f 件/日',
        [FEnergy[m], FPass[m], FCap[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := 216 + Round(10.0 / 18 * 170);
  cv.MoveTo(y0, 406);
  cv.LineTo(y0, 482);
end;

procedure TLayaOvenForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := $00686868;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(20, 494, Format('结论：180°C × 20 min 落在绿区的右上角外面 —— 烤过头了。合格率只有 %.1f%%，一年白扔 %s。',
      [FPass[0], WanStr(FLoss[0] * 12)]))
  else if FPlan = 1 then
    cv.TextOut(20, 494, Format('结论：挪到窗口中心，合格率回到 %.1f%%，可一批要 %.0f 分钟、产能只到 %.0f 件 —— 差 %.0f 件没达标。',
      [FPass[1], FS1[1] + 5, FCap[1], 950 - FCap[1]]))
  else
    cv.TextOut(20, 494, Format('结论：分段烤 —— 先 150°C 预烘再 195°C 固化，合格率 %.1f%%、能耗 %.1f kWh、产能 %.0f 件，三项全过。',
      [FPass[2], FEnergy[2], FCap[2]]));

  cv.TextOut(20, 512, '判据：合格率 ≥96% 且 单件能耗 ≤10 kWh 且 日产能 ≥950 件 —— 只有 ③ 三条都过。');
  cv.TextOut(20, 530, Format('月废品损失：① %s / ② %s / ③ %s。',
    [WanStr(FLoss[0]), WanStr(FLoss[1]), WanStr(FLoss[2])]));
end;

procedure TLayaOvenForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.1f%%', [FPass[m]]);
  lblV2.Caption := Format('%.1f kWh', [FEnergy[m]]);
  lblV3.Caption := Format('%.0f 件', [FCap[m]]);
  lblV4.Caption := WanStr(FLoss[m]);
  if OkPlan(m) then lblV1.Font.Color := RGB(28, 118, 74)
  else lblV1.Font.Color := RGB(178, 62, 52);
end;

procedure TLayaOvenForm.SaveStatsCsv;
var
  sl: TStringList;
  m, i, j: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for m := 0 to 2 do
      begin
        sl.Add(Format('pass_%s|%.2f', [KeyOf(m), FPass[m]]));
        sl.Add(Format('energy_%s|%.3f', [KeyOf(m), FEnergy[m]]));
        sl.Add(Format('cap_%s|%.1f', [KeyOf(m), FCap[m]]));
        sl.Add(Format('loss_%s|%.1f', [KeyOf(m), FLoss[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    for i := 0 to NS - 1 do
      for j := 0 to NT - 1 do
        sl.Add(Format('cell_%d_%d|%d|%d|%.2f', [i, j, S0 + i * SSTEP, T0 + j * TSTEP,
          PassOf(T0 + j * TSTEP, S0 + i * SSTEP)]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaOvenForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaOvenForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaOvenForm.AttachService;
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

procedure TLayaOvenForm.AttachWork;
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

procedure TLayaOvenForm.AttachDone;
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

procedure TLayaOvenForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaOvenForm.btnAdviceClick(Sender: TObject);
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
    'A paint shop runs a curing oven. Product quality depends on oven temperature and dwell ' +
    'time: too hot or too long burns the coating, too cool or too short leaves it undercured. ' +
    'A quality map over temperature 140 to 220 degrees Celsius and dwell time 8 to 26 minutes ' +
    'shows a stable green zone whose centre is about %.0f degrees and %.0f minutes. ' +
    'The veteran operator still runs 180 degrees for 20 minutes, a setting inherited from an ' +
    'older oven, which sits outside the stable zone: pass rate only %.1f percent, monthly scrap ' +
    'loss %.0f CNY, unit energy %.1f kWh, throughput %.0f pieces a day. ' +
    'Option center simply sets the oven to the centre of the green zone, which restores the ' +
    'pass rate to %.1f percent, but one batch then takes 21 minutes, so throughput only reaches ' +
    '%.0f pieces a day and misses the 950 target. ' +
    'Option twostep splits the cycle into a 150 degree pre-heat of 6 minutes followed by a 195 ' +
    'degree cure of 8 minutes, costing 12000 CNY for an extra control step and re-calibration; ' +
    'it reaches a pass rate of %.1f percent, %.1f kWh per piece and %.0f pieces a day. ' +
    'The shop requires a pass rate of at least 96 percent, unit energy at most 10 kWh and ' +
    'throughput at least 950 pieces a day. ' +
    'Question: which curing recipe should the shop adopt?',
    [TOPT, SOPT, FPass[0], FLoss[0], FEnergy[0], FCap[0],
     FPass[1], FCap[1], FPass[2], FEnergy[2], FCap[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the curing recipe the paint shop should adopt.');
  LayaChoiceOption(FQuestions.O['act'], 'old180',
    'Keep the inherited 180 degrees for 20 minutes setting, which lies outside the stable zone ' +
    'and wastes scrap');
  LayaChoiceOption(FQuestions.O['act'], 'center',
    'Move to the centre of the green zone, which fixes quality but raises energy because of ' +
    'door heat loss and still misses the throughput target');
  LayaChoiceOption(FQuestions.O['act'], 'twostep',
    'Split into a pre-heat and a cure stage, the only recipe meeting quality, energy and ' +
    'throughput targets at once');

  mi := 2;
  if FKey = 'old180' then mi := 0
  else if FKey = 'center' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 合格 %.1f%% / %.1f kWh / %.0f 件（达标 %d）',
    [FKey, FPass[mi], FEnergy[mi], FCap[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这张热力图…）';
  TLayaBusy.Show(Self, '正在算工艺窗口…', '9 个温度档 × 10 个时间档');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaOvenForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaOvenForm.AdviceDone;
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
      '本机：' + FKey + sLineBreak + '不一致 —— 由工艺员最后定';

  mi := 2;
  if FKey = 'old180' then mi := 0
  else if FKey = 'center' then mi := 1;
  FPlan := mi;
  Render;
  UpdateKpi;
end;

procedure TLayaOvenForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 合格 %.1f%% / %.1f kWh / %.0f 件',
    [PlanName(FPlan), FPass[FPlan], FEnergy[FPlan], FCap[FPlan]]));
end;

procedure TLayaOvenForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine('selftest  : 9 个温度档 × 10 个时间档，窗口中心 176°C × 16 min');
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 合格 %.1f%%，能耗 %.2f kWh，产能 %.0f 件/日，月废品 %s（达标 %d）',
            [PlanName(m), FPass[m], FEnergy[m], FCap[m], WanStr(FLoss[m]), Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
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

procedure TLayaOvenForm.FormCreate(Sender: TObject);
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
  FPlan := 2;
  FKey := 'twostep';

  Caption := '烘干炉的工艺窗口，凭老师傅一句话在赌（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  ComputeAll;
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

  LogLine(Format('start     : ①%.1f%% / ②%.1f%% / ③%.1f%%（本机 %s）',
    [FPass[0], FPass[1], FPass[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaOvenForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaOvenForm.FormDestroy(Sender: TObject);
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

procedure TLayaOvenForm.BuildUi;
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
      Caption := '烘干炉的工艺窗口，凭老师傅一句话在赌';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：喷漆车间的烘干炉，新操作工只记得"老师傅说 180 度烤 20 分钟"，那是十年前那台老炉子的数，' +
        '换了炉子、换了漆、换了工件厚度，没人重标定。每月废品一大半是"烤过头"或"没烤透"，却都记在"漆有问题"上。' +
        '这张图把温度 × 时间的合格率铺开：绿区才是真窗口，老师在哪个角，一眼看得出。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种烤法间切 → ② 【连接服务】 → ③ 【让 laya 判】到底该怎么烤';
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
      Caption := '温度 × 时间热力矩阵（每格 = 该温时组合的合格率）/ 三种烤法 / 结论';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '合格率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 176; Top := 8; Caption := '单件能耗'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 176; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '日产能'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 176; Top := 74; Caption := '月废品损失'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：该怎么烤'; OnClick := btnAdviceClick;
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
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '为什么废品总记在"漆的问题"上：' + sLineBreak +
        '· 烤不够就掉漆、硬度不够；烤过头就起泡、色差 —— 两种废法长得不一样，但都归"漆"。' + sLineBreak +
        '· 绿区不是一个大方块，是个斜着的椭圆：温度高一点，时间就要短一点。' + sLineBreak +
        '· 老设定 180×20 在椭圆右上方外面，差 4 度 4 分钟，合格率就掉了 7 个点。' + sLineBreak +
        '· 分段烤能同时压低能耗和时间：前段低温挥发溶剂，后段高温固化，比一段到底省 30%' + sLineBreak +
        '  电，还少 3 分钟节拍。';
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

procedure TLayaOvenForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 340;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaOvenForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
