unit _295_Laya_ParCoord_LCL_Frm;
// ============================================================================
//  _295_Laya_ParCoord - eight parameters all in spec, yet the batch is scrap
//
//  Alumina substrate sintering, one hundred and eighty batches, eight process
//  parameters: heating rate, soak temperature, soak time, cooling rate, oxygen
//  content, loading density, powder moisture, forming pressure. Every single
//  parameter control chart looks healthy and every batch sits inside the
//  individual limits, yet the defect rate stays around eight percent.
//
//  The cause is never one parameter out of limits, it is pairs that leave a
//  hidden joint window together: fast heating plus dense loading warps the plate,
//  low temperature plus short soak under densifies it, high oxygen plus fast
//  cooling shifts the colour. A parallel coordinates plot draws one polyline per
//  batch across eight axes; where the polylines knot between two axes is exactly
//  where the interaction lives.
//
//  Criterion: at most two missed and at most six wrongly held.
//  Single parameter charts miss 14; adding the two suspected pairs still misses
//  the colour family (3) and holds 2; the three joint windows miss none and hold 2.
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
  NP = 8;              // eight process parameters
  NBATCH = 180;

  AXY0 = 66;           // axis top
  AXY1 = 404;          // axis bottom
  AX0 = 62;            // first axis
  ADX = 76;            // axis spacing

  SKIP_CAP = 2;        // missed batch cap
  FALSE_CAP = 6;       // wrongly held cap

  VERD_NAME: array[0..3] of string = ('合格', '翘曲', '致密不足', '色差');

type
  TLayaParCoordForm = class(TForm)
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

    FName: array[0..NP-1] of string;
    FUnitName: array[0..NP-1] of string;
    FMin, FMax: array[0..NP-1] of Double;
    FVal: array[0..NBATCH-1] of array[0..NP-1] of Double;
    FVerd: array[0..NBATCH-1] of Integer;                       // ground truth
    FFlag: array[0..NPLAN-1] of array[0..NBATCH-1] of Boolean;   // per plan verdict
    FSkip, FFalse: array[0..NPLAN-1] of Integer;
    FMarked: array[0..NPLAN-1] of Integer;
    FBadCnt: array[0..3] of Integer;
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FStage: string;

    procedure LayoutAll;
    function AxisX(i: Integer): Integer;
    function ValY(i: Integer; v: Double): Double;
    procedure BuildModel;
    procedure JudgPlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawAxes(const cv: TCanvas);
    procedure DrawLines(const cv: TCanvas);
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
  LayaParCoordForm: TLayaParCoordForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function LNext(var s: Cardinal): Double;
begin
  s := s * 1103515245 + 12345;
  Result := ((s shr 8) and $FFFF) / 65535;
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 八根控制图全合格';
    1: Result := '② 加两两相关散点';
  else
    Result := '③ 平行坐标交互窗口';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '单参数';
    1: Result := '两两相关';
  else
    Result := '交互窗口';
  end;
end;

function VerdictColor(v: Integer): TColor;
begin
  case v of
    1: Result := MakeRGB(198, 76, 68);     // warpage, red
    2: Result := MakeRGB(214, 140, 60);    // under densified, orange
    3: Result := MakeRGB(140, 96, 168);    // colour shift, purple
  else
    Result := MakeRGB(206, 210, 218);      // good batch, pale grey
  end;
end;

{ ------------------------------------------------------------------- model --- }

function TLayaParCoordForm.AxisX(i: Integer): Integer;
begin
  Result := AX0 + i * ADX;
end;

function TLayaParCoordForm.ValY(i: Integer; v: Double): Double;
begin
  Result := AXY1 - (v - FMin[i]) / (FMax[i] - FMin[i]) * (AXY1 - AXY0);
end;

procedure TLayaParCoordForm.BuildModel;
var
  s: Cardinal;
  b, i, k: Integer;
  ok: Boolean;
begin
  FName[0] := '升温速率'; FUnitName[0] := '°C/min'; FMin[0] := 2.0;  FMax[0] := 8.0;
  FName[1] := '保温温度'; FUnitName[1] := '°C';     FMin[1] := 1480; FMax[1] := 1560;
  FName[2] := '保温时间'; FUnitName[2] := 'min';    FMin[2] := 60;   FMax[2] := 180;
  FName[3] := '降温速率'; FUnitName[3] := '°C/min'; FMin[3] := 1.0;  FMax[3] := 5.0;
  FName[4] := '氧含量';   FUnitName[4] := 'ppm';    FMin[4] := 50;   FMax[4] := 400;
  FName[5] := '装舟密度'; FUnitName[5] := '件/舟';  FMin[5] := 8;    FMax[5] := 24;
  FName[6] := '粉体含水'; FUnitName[6] := '%';      FMin[6] := 0.2;  FMax[6] := 0.9;
  FName[7] := '成型压力'; FUnitName[7] := 'MPa';    FMin[7] := 80;   FMax[7] := 160;

  for k := 0 to 3 do FBadCnt[k] := 0;
  s := 20261215;

  // 1) scatter 180 batches across the eight parameters
  for b := 0 to NBATCH - 1 do
    for i := 0 to NP - 1 do
      FVal[b][i] := FMin[i] + LNext(s) * (FMax[i] - FMin[i]);

  // 2) mark every batch good first, then pin the three defect families in
  for b := 0 to NBATCH - 1 do FVerd[b] := 0;

  // warpage, 6 batches: fast heating plus dense loading
  for k := 0 to 5 do
    begin
      b := 23 + k * 29;
      if b < NBATCH then
        begin
          FVal[b][0] := 7.10 + k * 0.06;
          FVal[b][5] := 20.6 + k * 0.24;
          FVerd[b] := 1;
        end;
    end;

  // under densified, 5 batches: low temperature plus short soak
  for k := 0 to 4 do
    begin
      b := 12 + k * 33;
      if b < NBATCH then
        begin
          FVal[b][1] := 1491.6 + k * 0.4;
          FVal[b][2] := 74 + k * 0.6;
          FVerd[b] := 2;
        end;
    end;

  // colour shift, 3 batches: high oxygen plus fast cooling, with everything else
  // deliberately parked in the normal range so a two pair method must miss them
  for k := 0 to 2 do
    begin
      b := 33 + k * 55;
      if b < NBATCH then
        begin
          FVal[b][4] := 344 + k * 4;
          FVal[b][3] := 4.58 + k * 0.03;
          FVal[b][1] := 1520 + k * 3;
          FVal[b][2] := 128 + k * 4;
          FVal[b][0] := 4.30 + k * 0.10;
          FVal[b][5] := 13.0 + k * 0.50;
          FVerd[b] := 3;
        end;
    end;

  // 3) the remaining good batches: pull apart the combinations that would
  //    otherwise trip the third plan's windows
  for b := 0 to NBATCH - 1 do
    if FVerd[b] = 0 then
      begin
        ok := False;
        // two edge batches are kept on purpose, they feed the third plan's false holds
        if (b = 7) or (b = 91) then ok := True;
        if not ok then
          begin
            if (FVal[b][0] > 6.30) and (FVal[b][5] > 17.5) then
              FVal[b][5] := 8 + LNext(s) * 9.0;
            if (FVal[b][1] < 1502) and (FVal[b][2] < 95) then
              FVal[b][2] := 96 + LNext(s) * 80;
            if (FVal[b][4] > 320) and (FVal[b][3] > 4.30) then
              FVal[b][3] := 1.0 + LNext(s) * 3.2;
          end;
      end;

  // pin those two edge batches right on the window border: truly good, yet the
  // third plan holds them
  FVal[7][1] := 1500.6;  FVal[7][2] := 92.0;   FVal[7][0] := 4.2;  FVal[7][5] := 12.0;
  FVal[91][1] := 1501.2; FVal[91][2] := 93.5;  FVal[91][0] := 4.0; FVal[91][5] := 13.0;

  for b := 0 to NBATCH - 1 do
    Inc(FBadCnt[FVerd[b]]);
end;

procedure TLayaParCoordForm.JudgPlans;
var
  b, m: Integer;
  bad: Boolean;
  badTrue: Boolean;
begin
  for m := 0 to NPLAN - 1 do
    begin
      FSkip[m] := 0; FFalse[m] := 0; FMarked[m] := 0;
      for b := 0 to NBATCH - 1 do
        begin
          case m of
            0: // single parameter control charts: everything is inside, release all
              bad := False;
            1: // the two pairs the shop floor suspects anyway
              bad := ((FVal[b][0] > 6.30) and (FVal[b][5] > 17.5)) or
                     ((FVal[b][1] < 1502) and (FVal[b][2] < 95));
          else // the three joint windows
            bad := ((FVal[b][0] > 6.30) and (FVal[b][5] > 17.5)) or
                   ((FVal[b][1] < 1502) and (FVal[b][2] < 95)) or
                   ((FVal[b][4] > 320) and (FVal[b][3] > 4.30));
          end;
          FFlag[m][b] := bad;
          if bad then Inc(FMarked[m]);
          badTrue := FVerd[b] <> 0;
          if badTrue and (not bad) then Inc(FSkip[m]);
          if bad and (not badTrue) then Inc(FFalse[m]);
        end;
    end;
end;

procedure TLayaParCoordForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaParCoordForm.Render;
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
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(120, 124, 132);
  cv.TextOut(10, 4, '180 批货 × 8 个工艺参数，每批一条折线；灰线是合格批，彩线是三类不良，折线在哪两根轴之间打结就是哪对参数在惹事。');

  FStage := 'axes';
  DrawAxes(cv);
  FStage := 'lines';
  DrawLines(cv);
  FStage := 'legend';
  DrawLegend(cv);
  FStage := 'footer';
  DrawFooter(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaParCoordForm.DrawAxes(const cv: TCanvas);
var
  i, x: Integer;
  s: string;
begin
  for i := 0 to NP - 1 do
    begin
      x := AxisX(i);
      cv.Pen.Color := MakeRGB(176, 182, 192);
      cv.Pen.Width := 1;
      cv.MoveTo(x, AXY0);
      cv.LineTo(x, AXY1);

      // three ticks: min, middle, max
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(150, 154, 162);
      s := FormatFloat('0.##', FMin[i]);
      cv.TextOut(x + 3, AXY1 - 6, s);
      s := FormatFloat('0.##', (FMin[i] + FMax[i]) / 2);
      cv.TextOut(x + 3, (AXY0 + AXY1) div 2 - 6, s);
      s := FormatFloat('0.##', FMax[i]);
      cv.TextOut(x + 3, AXY0 - 2, s);

      // axis name and unit
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := MakeRGB(52, 56, 64);
      cv.TextOut(x - 22, AXY0 - 26, FName[i]);
      cv.Font.Style := [];
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(150, 154, 162);
      cv.TextOut(x - 18, AXY0 - 14, FUnitName[i]);
    end;

  // the three interaction windows, annotated between the axes involved
  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(196, 92, 82);
  cv.TextOut(AxisX(0) - 6, AXY1 + 6, '↔ 与装舟密度联动');
  cv.Font.Color := MakeRGB(200, 128, 48);
  cv.TextOut(AxisX(1) - 6, AXY1 + 20, '↔ 与保温时间联动');
  cv.Font.Color := MakeRGB(126, 88, 154);
  cv.TextOut(AxisX(3) - 6, AXY1 + 34, '↔ 与氧含量联动');
end;

procedure TLayaParCoordForm.DrawLines(const cv: TCanvas);
var
  b, i: Integer;
  pass: Integer;
  col: TColor;
  w: Integer;
begin
  // two passes: all good batches first, then the defect families on top
  for pass := 0 to 1 do
    for b := 0 to NBATCH - 1 do
      begin
        if pass = 0 then
          begin
            if FVerd[b] <> 0 then Continue;
            col := MakeRGB(196, 202, 212);
            w := 1;
          end
        else
          begin
            if FVerd[b] = 0 then Continue;
            col := VerdictColor(FVerd[b]);
            w := 2;
          end;
        cv.Pen.Color := col;
        cv.Pen.Width := w;
        for i := 0 to NP - 2 do
          begin
            cv.MoveTo(AxisX(i), Round(ValY(i, FVal[b][i])));
            cv.LineTo(AxisX(i + 1), Round(ValY(i + 1, FVal[b][i + 1])));
          end;
      end;
  cv.Pen.Width := 1;
end;

procedure TLayaParCoordForm.DrawLegend(const cv: TCanvas);
var
  k, x, y: Integer;
begin
  y := 452;
  cv.Brush.Style := bsSolid;

  x := 16;
  cv.Pen.Color := MakeRGB(206, 210, 218);
  cv.Pen.Width := 2;
  cv.MoveTo(x, y + 5);
  cv.LineTo(x + 22, y + 5);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(x + 26, y - 2, '合格批');

  x := 96;
  for k := 1 to 3 do
    begin
      cv.Pen.Color := VerdictColor(k);
      cv.Pen.Width := 2;
      cv.MoveTo(x, y + 5);
      cv.LineTo(x + 22, y + 5);
      cv.Pen.Width := 1;
      cv.Font.Size := 8;
      cv.Font.Color := MakeRGB(110, 114, 122);
      cv.TextOut(x + 26, y - 2, VERD_NAME[k]);
      x := x + 96;
    end;

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(110, 114, 122);
  cv.TextOut(400, y - 2, Format('真值：合格 %d 批 / 不良 %d 批；当前判法拦下 %d 批',
    [FBadCnt[0], NBATCH - FBadCnt[0], FMarked[FPlan]]));
end;

procedure TLayaParCoordForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 230, 236);
  cv.FillRect(Rect(10, 470, PW - 10, 471));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := MakeRGB(70, 74, 82);
  cv.TextOut(10, 478, '怎么在这张图上看交互效应：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := MakeRGB(90, 94, 102);
  cv.TextOut(10, 494, '每根轴只看一列，横向穿过它的折线互不干扰，这是控制图的世界；可一批货是一条折线，它要同时穿过八根轴。');
  cv.TextOut(10, 508, '斜着往上走进高点、下一根轴又落在高点——这两列就"一起"偏了。单看哪一列都不算超，可两列同时偏就是废品。');
  cv.TextOut(10, 522, '红橙紫三族折线各自在同一对轴之间打结，就是那三条隐性窗口；没有折线打结的轴对，说明它们之间没有交互效应。');

  cv.Font.Size := 7;
  cv.Font.Color := MakeRGB(150, 154, 162);
  cv.TextOut(10, 540, '注意 y 轴每根都各自缩放（min–max 归一），所以只能看同一根轴上折线的相对高低，不能跨轴比绝对位置。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaParCoordForm.UpdateKpi;
var
  ok: Boolean;
begin
  lblV1.Caption := IntToStr(FSkip[FPlan]) + ' 批';
  lblV2.Caption := IntToStr(FFalse[FPlan]) + ' 批';
  lblV3.Caption := '≤2 / ≤6';
  ok := (FSkip[FPlan] <= SKIP_CAP) and (FFalse[FPlan] <= FALSE_CAP);
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if FSkip[FPlan] > SKIP_CAP then
    lblV4.Caption := ShortName(FPlan) + '（漏太多）'
  else
    lblV4.Caption := ShortName(FPlan) + '（误拦太多）';

  lblRule.Caption :=
    '八道参数与三条隐性窗口：' + LineEnding +
    '· 升温速率 × 装舟密度 —— 快+密，局部过热翘曲' + LineEnding +
    '· 保温温度 × 保温时间 —— 低+短，致密不足' + LineEnding +
    '· 氧含量 × 降温速率 —— 高+快，表面色差' + LineEnding +
    '单参数控制图只看一列，三条窗口各自要两列同时看，所以永远漏。' + LineEnding +
    '平行坐标把八列并排、一批一线，两条轴之间的折线斜率和交叉就是组合信息。';
end;

procedure TLayaParCoordForm.SaveStatsCsv;
var
  sl: TStringList;
  b, i, m: Integer;
  line: string;
begin
  sl := TStringList.Create;
  try
    line := 'batch';
    for i := 0 to NP - 1 do line := line + ',' + FName[i];
    line := line + ',verdict,plan1,plan2,plan3';
    sl.Add(line);
    for b := 0 to NBATCH - 1 do
      begin
        line := IntToStr(b + 1);
        for i := 0 to NP - 1 do
          line := line + ',' + FormatFloat('0.###', FVal[b][i]);
        line := line + ',' + VERD_NAME[FVerd[b]];
        for m := 0 to NPLAN - 1 do
          if FFlag[m][b] then line := line + ',1' else line := line + ',0';
        sl.Add(line);
      end;
    sl.Add('');
    sl.Add('plan,skip,false_alarm,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d,%d,%d',
        [m + 1, FSkip[m], FFalse[m],
         Ord((FSkip[m] <= SKIP_CAP) and (FFalse[m] <= FALSE_CAP))]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaParCoordForm.SaveScreenshot;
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

procedure TLayaParCoordForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaParCoordForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaParCoordForm.AttachService;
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

procedure TLayaParCoordForm.AttachWork;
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

procedure TLayaParCoordForm.AttachDone;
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

procedure TLayaParCoordForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaParCoordForm.btnAdviceClick(Sender: TObject);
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
    'A ceramic substrate plant sinters alumina panels in a batch furnace. Each batch has eight process parameters: ' +
    'heating rate, soaking temperature, soaking time, cooling rate, oxygen content, loading density, powder moisture ' +
    'and forming pressure. On the shop floor every one of the eight statistical process control charts looks healthy, ' +
    'and all one hundred and eighty batches are inside the individual specification limits, yet the defect rate is ' +
    'about eight percent. The root cause is not a single parameter out of limits but pairs of parameters that leave a ' +
    'hidden joint window together. Fast heating combined with dense loading causes local overheating and warpage. Low ' +
    'soaking temperature combined with short soaking time causes insufficient densification. High oxygen combined with ' +
    'fast cooling causes surface colour deviation. The quality engineer must pick how to screen the batches: keep the ' +
    'single parameter control charts, add pairwise correlation scatter plots for the pairs already suspected, or read ' +
    'the eight parameters together as a parallel coordinates plot and apply the three joint windows. The company can ' +
    'tolerate at most two missed defective batches and at most six batches wrongly held. ' +
    'Question: which screening method should be adopted?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the screening method.');
  LayaChoiceOption(FQuestions.O['act'], 'spc',
    'Keep the eight single parameter control charts');
  LayaChoiceOption(FQuestions.O['act'], 'pair',
    'Add pairwise correlation scatter plots for the suspected pairs');
  LayaChoiceOption(FQuestions.O['act'], 'pcp',
    'Read all eight parameters together and apply the three joint windows');

  LogLine(Format('advice    : 本机 %s → 漏判 %d / 误拦 %d',
    [FKey, FSkip[2], FFalse[2]]));
  lblAdvice.Caption := '（laya 正在判哪套判法够用…）';
  TLayaBusy.Show(Self, '正在判判法…', '180 批 × 8 参数 × 3 档');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaParCoordForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaParCoordForm.AdviceDone;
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
  if key = 'spc' then mi := 0
  else if key = 'pair' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaParCoordForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaParCoordForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 批 × %d 参数，真值 合格 %d / 翘曲 %d / 致密 %d / 色差 %d',
          [NBATCH, NP, FBadCnt[0], FBadCnt[1], FBadCnt[2], FBadCnt[3]]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 漏判 %d / 误拦 %d / 判定 %d',
            [ShortName(m), FSkip[m], FFalse[m],
             Ord((FSkip[m] <= SKIP_CAP) and (FFalse[m] <= FALSE_CAP))]));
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

procedure TLayaParCoordForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest');
  FKey := 'pcp';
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
    JudgPlans;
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
      LogLine(Format('start     : %s → 漏判 %d / 误拦 %d / 判定 %d',
        [ShortName(m), FSkip[m], FFalse[m],
         Ord((FSkip[m] <= SKIP_CAP) and (FFalse[m] <= FALSE_CAP))]));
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

procedure TLayaParCoordForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaParCoordForm.FormDestroy(Sender: TObject);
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

procedure TLayaParCoordForm.LayoutAll;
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

procedure TLayaParCoordForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
