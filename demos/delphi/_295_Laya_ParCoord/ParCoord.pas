unit ParCoord;
// ============================================================================
//  _295_Laya_ParCoord - 八个参数各自都合格，组合起来却出废品
//
//  痛点：氧化铝基板烧结，八道工艺参数（升温速率、保温温度、保温时间、降温
//  速率、氧含量、装舟密度、粉体含水、成型压力）。SPC 上一根根控制图都好，
//  每批八个参数全在规格内，可成品不良率还是 8%。原因不是哪个参数超了，
//  是几个参数**一起**超了隐性窗口：升温快 + 装舟密，局部过热翘曲；温度低
//  + 时间短，致密不足；氧含量高 + 降温快，色差。单参数控制图永远看不出来。
//
//  视觉：平行坐标（parallel coordinates）—— 八条竖直轴，一批货一条折线贯穿。
//  合格批是浅灰细线，三类不良分别红/橙/紫加粗。折线在轴与轴之间"打结"
//  的地方，就是交互效应藏身的地方。
//
//  判据：漏判 ≤2 批 且 误拦 ≤6 批。
//  ① 单参数 SPC 全放行 → 漏 14；② 加两两相关 → 漏 3（色差那一族没人看
//  氧×降温）；③ 平行坐标的三条交互窗口 → 漏 0、误拦 2。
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
  NP = 8;              // 八个工艺参数
  NBATCH = 180;

  AXY0 = 66;           // 轴顶
  AXY1 = 404;          // 轴底
  AX0 = 62;            // 第一根轴
  ADX = 76;            // 轴间距

  SKIP_CAP = 2;        // 漏判上限
  FALSE_CAP = 6;       // 误拦上限

  VERD_NAME: array[0..3] of string = ('合格', '翘曲', '致密不足', '色差');

type
  TLayaParCoordForm = class(TForm)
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
    FWalk, FWalkT: Cardinal;
    FChart: TBitmap;

    FName: array[0..NP-1] of string;
    FUnitName: array[0..NP-1] of string;
    FMin, FMax: array[0..NP-1] of Double;
    FVal: array[0..NBATCH-1] of array[0..NP-1] of Double;
    FVerd: array[0..NBATCH-1] of Integer;      // 真值
    FFlag: array[0..NPLAN-1] of array[0..NBATCH-1] of Boolean;  // 各方案判不良
    FSkip, FFalse: array[0..NPLAN-1] of Integer;
    FMarked: array[0..NPLAN-1] of Integer;
    FBadCnt: array[0..3] of Integer;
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
    procedure TimerTick(Sender: TObject);
    procedure LogLine(const S: string);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
  end;

var
  LayaParCoordForm: TLayaParCoordForm;

{$R *.dfm}

implementation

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
    1: Result := RGB(198, 76, 68);     // 翘曲 红
    2: Result := RGB(214, 140, 60);    // 致密不足 橙
    3: Result := RGB(140, 96, 168);    // 色差 紫
  else
    Result := RGB(206, 210, 218);      // 合格 浅灰
  end;
end;

{ TLayaParCoordForm }

procedure TLayaParCoordForm.BuildUi;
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
      Caption := '八个参数各自都合格，组合起来却出废品';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：氧化铝基板烧结，八道工艺参数。SPC 上一根根控制图都好看，180 批货每批八个值全在规格内，' +
        '成品不良率还是 8%——因为出问题的不是哪个参数超了，是几对参数**一起**跑到了隐性窗口外：' +
        '升温快配装舟密会局部过热翘曲，温度低配时间短会致密不足，氧含量高配降温快会色差。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】哪套判法够用 ③【换方案】对比三档的漏判与误拦';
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
      Caption := '平行坐标：八条轴各是一个参数，一批货一条折线，折线打结处就是交互效应';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '漏判'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 120; Top := 8; Caption := '误拦'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 120; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 218; Top := 8; Caption := '判据'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 218; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前判法'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：哪套判法够用'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 88;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 334; Width := 280; Height := 264;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '八道参数与三条隐性窗口：' + sLineBreak +
        '· 升温速率 × 装舟密度 —— 快+密，局部过热翘曲' + sLineBreak +
        '· 保温温度 × 保温时间 —— 低+短，致密不足' + sLineBreak +
        '· 氧含量 × 降温速率 —— 高+快，表面色差' + sLineBreak +
        '单参数控制图只看一列，三条窗口各自要两列同时看，所以永远漏。' + sLineBreak +
        '平行坐标把八列并排、一批一线，两条轴之间的折线斜率和交叉就是组合信息。';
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

procedure TLayaParCoordForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 338;
  pnlStage.Width := pnlRight.Left - 18;
end;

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
  v: Double;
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

  // 1) 撒 180 批参数
  for b := 0 to NBATCH - 1 do
    for i := 0 to NP - 1 do
      FVal[b][i] := FMin[i] + LNext(s) * (FMax[i] - FMin[i]);

  // 2) 先把每批标成合格，再显式钉入三类不良
  for b := 0 to NBATCH - 1 do FVerd[b] := 0;

  // 翘曲 6 批：升温快 + 装舟密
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

  // 致密不足 5 批：温度低 + 时间短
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

  // 色差 3 批：氧含量高 + 降温快（其余参数刻意放在正常区，让只盯两对的判法必然漏掉）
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

  // 3) 剩下当合格品：把会误触第③档窗口的组合拉开
  for b := 0 to NBATCH - 1 do
    if FVerd[b] = 0 then
      begin
        ok := False;
        // 给两批留成"边缘件"，专供第③档误拦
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

  // 把两批边缘件钉成"刚好卡在窗口边"的值：真值合格，第③档会误拦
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
            0: // ① 单参数 SPC：全在规格内，全放行
              bad := False;
            1: // ② 现场最常怀疑的两对，各画散点
              bad := ((FVal[b][0] > 6.30) and (FVal[b][5] > 17.5)) or
                     ((FVal[b][1] < 1502) and (FVal[b][2] < 95));
          else // ③ 三条交互窗口，各带一点容差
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
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 4, '180 批货 × 8 个工艺参数，每批一条折线；灰线是合格批，彩线是三类不良，折线在哪两根轴之间打结就是哪对参数在惹事。');

  DrawAxes(cv);
  DrawLines(cv);
  DrawLegend(cv);
  DrawFooter(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaParCoordForm.DrawAxes(const cv: TCanvas);
var
  i, x, y: Integer;
  s: string;
begin
  for i := 0 to NP - 1 do
    begin
      x := AxisX(i);
      // 轴线
      cv.Pen.Color := RGB(176, 182, 192);
      cv.Pen.Width := 1;
      cv.MoveTo(x, AXY0);
      cv.LineTo(x, AXY1);

      // 三个刻度
      cv.Font.Size := 7;
      cv.Font.Color := RGB(150, 154, 162);
      s := FormatFloat('0.##', FMin[i]);
      cv.TextOut(x + 3, AXY1 - 6, s);
      s := FormatFloat('0.##', (FMin[i] + FMax[i]) / 2);
      cv.TextOut(x + 3, (AXY0 + AXY1) div 2 - 6, s);
      s := FormatFloat('0.##', FMax[i]);
      cv.TextOut(x + 3, AXY0 - 2, s);

      // 轴名
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(52, 56, 64);
      cv.TextOut(x - 22, AXY0 - 26, FName[i]);
      cv.Font.Style := [];
      cv.Font.Size := 7;
      cv.Font.Color := RGB(150, 154, 162);
      cv.TextOut(x - 18, AXY0 - 14, FUnitName[i]);
    end;

  // 三条交互窗口的提示箭头（放在相关轴之间）
  cv.Font.Size := 7;
  cv.Font.Color := RGB(196, 92, 82);
  cv.TextOut(AxisX(0) - 6, AXY1 + 6, '↔ 与装舟密度联动');
  cv.Font.Color := RGB(200, 128, 48);
  cv.TextOut(AxisX(1) - 6, AXY1 + 20, '↔ 与保温时间联动');
  cv.Font.Color := RGB(126, 88, 154);
  cv.TextOut(AxisX(3) - 6, AXY1 + 34, '↔ 与氧含量联动');
end;

procedure TLayaParCoordForm.DrawLines(const cv: TCanvas);
var
  b, i: Integer;
  pass: Integer;
  col: TColor;
  w: Integer;
begin
  // 两遍：先全部合格线打底，再把不良线压上去
  for pass := 0 to 1 do
    for b := 0 to NBATCH - 1 do
      begin
        if pass = 0 then
          begin
            if FVerd[b] <> 0 then Continue;
            col := RGB(196, 202, 212);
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
  cv.Pen.Color := RGB(206, 210, 218);
  cv.Pen.Width := 2;
  cv.MoveTo(x, y + 5);
  cv.LineTo(x + 22, y + 5);
  cv.Pen.Width := 1;
  cv.Font.Size := 8;
  cv.Font.Color := RGB(110, 114, 122);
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
      cv.Font.Color := RGB(110, 114, 122);
      cv.TextOut(x + 26, y - 2, VERD_NAME[k]);
      x := x + 96;
    end;

  cv.Font.Size := 8;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(400, y - 2, Format('真值：合格 %d 批 / 不良 %d 批；当前判法拦下 %d 批',
    [FBadCnt[0], NBATCH - FBadCnt[0], FMarked[FPlan]]));
end;

procedure TLayaParCoordForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 470, PW - 10, 471));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 478, '怎么在这张图上看交互效应：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, 494, '每根轴只看一列，横向穿过它的折线互不干扰，这是控制图的世界；可一批货是一条折线，它要同时穿过八根轴。');
  cv.TextOut(10, 508, '斜着往上走进高点、下一根轴又落在高点——这两列就"一起"偏了。单看哪一列都不算超，可两列同时偏就是废品。');
  cv.TextOut(10, 522, '红橙紫三族折线各自在同一对轴之间打结，就是那三条隐性窗口；没有折线打结的轴对，说明它们之间没有交互效应。');

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, 540, '注意 y 轴每根都各自缩放（min–max 归一），所以只能看同一根轴上折线的相对高低，不能跨轴比绝对位置。');
end;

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
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaParCoordForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaParCoordForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin
          FWalk := 4; FWalkT := GetTickCount;
          btnPlanClick(nil);
          btnPlanClick(nil);
        end
      else if (FWalk = 4) and (GetTickCount - FWalkT > 2500) then
        begin
          FWalk := 9;
          try
            LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
            FCaptured := True;
          except
            on E: Exception do LogLine('walk shot err: ' + E.Message);
          end;
          LogLine('walk      : done');
          Close;
        end;
    end;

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
        ApplyPlan(2);
        Render;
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
  FRunner.Start(AttachWork, AttachDone);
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
  FRunner.Start(AdviceWork, AdviceDone);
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

procedure TLayaParCoordForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'pcp';
  FPlan := 0;

  Caption := '八个参数各自都合格，组合起来却出废品（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildModel;
  JudgPlans;
  ApplyPlan(0);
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
    LogLine(Format('start     : %s → 漏判 %d / 误拦 %d / 判定 %d',
      [ShortName(m), FSkip[m], FFalse[m],
       Ord((FSkip[m] <= SKIP_CAP) and (FFalse[m] <= FALSE_CAP))]));
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaParCoordForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaParCoordForm.FormDestroy(Sender: TObject);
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

procedure TLayaParCoordForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
