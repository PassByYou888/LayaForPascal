unit Laya_RouteReplay_Frm;
// ============================================================================
//  _209_Laya_RouteReplay - 末端配送 · 一条路线是怎么被改短的
//
//  Why this demo exists: a dispatch sheet with 26 stops "looks fine" until
//  somebody drives it. This window keeps every improvement as a frame: the
//  first lap comes from nearest neighbour, each later frame is one 2-opt pass,
//  and the slider lets the dispatcher scrub the whole history. The last frame
//  is the route you would actually hand to the rider.
//
//  Files next to the exe:
//      _209_Laya_RouteReplay_service.json
//      _209_Laya_RouteReplay_run.log
//      _209_Laya_RouteReplay_stats.csv
//      _209_Laya_RouteReplay_screen.png
//  No data csv: the stop list lives in this unit.
//
//  Command line: -selftest  run to the last frame, screenshot, close
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge, Laya.Visual,
  Z.Learn.TSP;

type
  TLayaRouteForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure MapMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure StageMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnPlayClick(Sender: TObject);
    procedure btnPrevClick(Sender: TObject);
    procedure btnNextClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure TrackChange(Sender: TObject);
  private
    FBaseName: string;
    FPoints: TSPPointArray;
    FFrames: array of TSPTour;
    FLens: TSPDoubleArray;
    FKind: array of Integer;
    FCur: Integer;
    FSelStop: Integer;
    FAnim: Boolean;
    FUpdating: Boolean;
    FLen0, FLenNN, FLenNN2, FLenBest: Double;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    FMapRect: TRect;
    FNodeXY: array of TPoint;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblMapCap: TLabel;
    imgMap: TImage;
    lblKpiCap1, lblKpi1, lblKpiCap2, lblKpi2, lblKpiCap3, lblKpi3: TLabel;
    lblFrameCap, lblFrame, lblSwapCap, lblSwap, lblStopCap, lblStop, lblRule: TLabel;
    btnPlay, btnPrev, btnNext, btnReset, btnConnect, btnAdvice: TButton;
    lblAdvice: TLabel;
    tb: TTrackBar;
    lblTbCap: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure BuildData;
    procedure BuildFrames;
    procedure AddFrame(const T: TSPTour; L: Double; Kind: Integer);
    procedure SetFrame(K: Integer);
    procedure DrawMap;
    procedure ShowFrameInfo;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function KmOf(Units: Double): Double;
    function TourKm(K: Integer): Double;
    function EdgeIn(const T: TSPTour; A, B: Integer): Boolean;
    function ChangedCount(K: Integer): Integer;
    function LocalPick: string;
    function StopInfoText(Idx: Integer): string;
  end;

var
  LayaRouteForm: TLayaRouteForm;

implementation

{$R *.dfm}

const
  NPTS = 27;
  DEPOT = 0;
  SPEED_KMH = 18.0;        // 电动车在城市里的均速
  UNITS_PER_KM = 83.0;     // 地图 1000 单位约 12 km

  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00C07020;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;

var
  // x, y in a 1000 x 640 district; index 0 is the depot
  StopX: array[0..NPTS - 1] of Double = (
     500, 120, 250, 390, 300, 460, 620, 740, 860, 700, 540, 900, 960, 820,
     200, 120, 270, 390, 150,  60,  45, 620, 760, 990, 800, 500, 700);
  StopY: array[0..NPTS - 1] of Double = (
     600, 470, 560, 460, 300, 210, 370, 510, 300, 120,  60, 510, 130, 600,
     600, 200, 110,  40,  25, 330, 110, 590, 620, 380,  40, 290, 250);
  StopName: array[0..NPTS - 1] of string = (
     '起点仓', '保利心语', '万科城', '龙湖天街', '锦城花园', '市一医院',
     '实验小学', '软件园B区', '创新中心', '天府三街', '银泰城', '环球中心',
     '桂溪公园', '和平社区', '玉林菜市', '芳草街', '领事馆路', '倪家桥',
     '桐梓林', '神仙树', '紫荆小区', '蓝天小区', '新希望大厦', '交子大道',
     '金融城站', '孵化园', '收件中心');

{ ------------------------------------------------------------------ form --- }

procedure TLayaRouteForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FCur := 0;
  FSelStop := -1;
  FAnim := False;
  FUpdating := False;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '末端配送 · 一条路线是怎么被改短的（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  BuildUi;
  BuildData;
  BuildFrames;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  tb.Max := High(FFrames);
  if tb.Max < 1 then tb.Max := 1;
  tb.Position := 0;

  if FLenNN2 < FLenBest - 0.05 then
    lblRule.Caption := '口径：最后一遍改善不足 1.5% 就收工。同引擎换最近邻起步能到 ' +
      Format('%.1f km', [KmOf(FLenNN2)]) + '，再省 ' +
      Format('%.1f km', [KmOf(FLenBest) - KmOf(FLenNN2)]) + '，起步顺序也值钱。'
  else
    lblRule.Caption := '口径：最后一遍改善不足 1.5% 就收工。最近邻起步只到 ' +
      Format('%.1f km', [KmOf(FLenNN2)]) + '，比这条多跑 ' +
      Format('%.1f km', [KmOf(FLenNN2) - KmOf(FLenBest)]) + '——同一套换边，起点不同会落进不同的坑。';

  SetFrame(0);
  LogLine(Format('route      : %d stops, nearest neighbour %.1f km, %d frames, best %.1f km (%.1f%% shorter)',
    [NPTS, KmOf(FLen0), Length(FFrames), KmOf(FLenBest),
     (1 - FLenBest / Max(FLen0, 1)) * 100]));

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaRouteForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaRouteForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaRouteForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  if (imgMap <> nil) and (pnlStage <> nil) then
    begin
      imgMap.Left := 10;
      imgMap.Top := 34;
      imgMap.Width := pnlStage.ClientWidth - 20;
      imgMap.Height := pnlStage.ClientHeight - 46;
      if imgMap.Height < 300 then imgMap.Height := 300;
    end;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
  DrawMap;
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaRouteForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 92;
      BevelOuter := bvNone; Color := $00F1F3F6; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 6;
      Caption := '末端配送 · 一条路线是怎么被改短的';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：26 个自提点 + 一个起点仓，调度员手上那张"看着还行"的单子，实际比最优要多跑十几公里——按 18 km/h 折成时间和油电钱。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 拖底部滑杆或点【播放】→ 看每一遍 2-opt 换掉了哪两条边（红线）→ ② 点地图上任一个站点 → 右边出它在当前帧的到达序号 → ③ 点【让 laya 判断还能不能再压】';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 196; BevelOuter := bvNone;
    end;

  lblTbCap := TLabel.Create(Self);
  with lblTbCap do
    begin
      Parent := pnlBottom; Left := 14; Top := 8; Width := 420; Height := 18; AutoSize := False;
      Caption := '回放：最近邻初版 → 每一帧是一遍 2-opt'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  tb := TTrackBar.Create(Self);
  with tb do
    begin
      Parent := pnlBottom; Left := 8; Top := 24; Width := 1200; Height := 32;
      Anchors := [akLeft, akTop, akRight];
      Max := 10; Min := 0; Position := 0; TickStyle := tsNone; PageSize := 1;
      OnChange := TrackChange;
    end;

  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 62; Width := 1210; Height := 104;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 170; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Align := alRight; Width := 332; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Align := alClient; BevelOuter := bvNone; Color := CL_BG;
    end;

  lblMapCap := TLabel.Create(Self);
  with lblMapCap do
    begin
      Parent := pnlStage; Left := 12; Top := 10; Width := 600; Height := 20; AutoSize := False;
      Caption := '片区地图（灰线是街区路网，蓝线是当前这一帧的巡回）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgMap := TImage.Create(Self);
  with imgMap do
    begin
      Parent := pnlStage; Left := 10; Top := 34; Width := 880; Height := 520;
      OnMouseDown := MapMouseDown;
    end;

  lblKpiCap1 := TLabel.Create(Self);
  with lblKpiCap1 do
    begin
      Parent := pnlRight; Left := 16; Top := 10; Width := 140; Height := 18;
      Caption := '当前帧里程'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi1 := TLabel.Create(Self);
  with lblKpi1 do
    begin
      Parent := pnlRight; Left := 16; Top := 26; Width := 150; Height := 28;
      Caption := '--'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblKpiCap2 := TLabel.Create(Self);
  with lblKpiCap2 do
    begin
      Parent := pnlRight; Left := 168; Top := 10; Width := 150; Height := 18;
      Caption := '比接单顺序省'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi2 := TLabel.Create(Self);
  with lblKpi2 do
    begin
      Parent := pnlRight; Left := 168; Top := 26; Width := 150; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_GOOD;
    end;
  lblKpiCap3 := TLabel.Create(Self);
  with lblKpiCap3 do
    begin
      Parent := pnlRight; Left := 16; Top := 60; Width := 300; Height := 18;
      Caption := '折成骑手的时间'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi3 := TLabel.Create(Self);
  with lblKpi3 do
    begin
      Parent := pnlRight; Left := 16; Top := 76; Width := 300; Height := 24;
      Caption := '--'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  lblFrameCap := TLabel.Create(Self);
  with lblFrameCap do
    begin
      Parent := pnlRight; Left := 16; Top := 116; Width := 140; Height := 18;
      Caption := '当前帧'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblFrame := TLabel.Create(Self);
  with lblFrame do
    begin
      Parent := pnlRight; Left := 16; Top := 134; Width := 300; Height := 22; AutoSize := False;
      Caption := '--'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblSwapCap := TLabel.Create(Self);
  with lblSwapCap do
    begin
      Parent := pnlRight; Left := 16; Top := 162; Width := 140; Height := 18;
      Caption := '这一遍换掉的边'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblSwap := TLabel.Create(Self);
  with lblSwap do
    begin
      Parent := pnlRight; Left := 16; Top := 180; Width := 300; Height := 20; AutoSize := False;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;
  lblStopCap := TLabel.Create(Self);
  with lblStopCap do
    begin
      Parent := pnlRight; Left := 16; Top := 208; Width := 300; Height := 18;
      Caption := '选中的站点'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblStop := TLabel.Create(Self);
  with lblStop do
    begin
      Parent := pnlRight; Left := 16; Top := 226; Width := 300; Height := 40; AutoSize := False;
      Caption := '（点地图上的点）'; Font.Size := 10; Font.Color := CL_INK;
    end;

  btnPlay := TButton.Create(Self);
  with btnPlay do
    begin
      Parent := pnlRight; Left := 16; Top := 276; Width := 142; Height := 32;
      Caption := '▶ 播放回放'; OnClick := btnPlayClick;
    end;
  btnPrev := TButton.Create(Self);
  with btnPrev do
    begin
      Parent := pnlRight; Left := 166; Top := 276; Width := 66; Height := 32;
      Caption := '上一帧'; OnClick := btnPrevClick;
    end;
  btnNext := TButton.Create(Self);
  with btnNext do
    begin
      Parent := pnlRight; Left := 238; Top := 276; Width := 66; Height := 32;
      Caption := '下一帧'; OnClick := btnNextClick;
    end;
  btnReset := TButton.Create(Self);
  with btnReset do
    begin
      Parent := pnlRight; Left := 16; Top := 314; Width := 142; Height := 30;
      Caption := '回到初版'; OnClick := btnResetClick;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 166; Top := 314; Width := 138; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 352; Width := 288; Height := 32;
      Caption := '让 laya 判断还能不能再压'; OnClick := btnAdviceClick;
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 392; Width := 300; Height := 52; AutoSize := False;
      Caption := '本机口径（只认里程）：最后一遍改善不足 1.5% 就收工。';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 450; Width := 300; Height := 100; AutoSize := False;
      Caption := '（点【让 laya 判断还能不能再压】：模型看里程曲线，选继续压还是收工；本机按改善幅度定。）';
      Font.Size := 9; Font.Color := CL_ACC; WordWrap := True;
    end;
end;

{ ------------------------------------------------------------------ data --- }

procedure TLayaRouteForm.BuildData;
var
  i: Integer;
begin
  SetLength(FPoints, NPTS);
  SetLength(FNodeXY, NPTS);
  for i := 0 to NPTS - 1 do
    begin
      FPoints[i].X := StopX[i];
      FPoints[i].Y := StopY[i];
      FPoints[i].Name := StopName[i];
    end;
end;

procedure TLayaRouteForm.AddFrame(const T: TSPTour; L: Double; Kind: Integer);
begin
  SetLength(FFrames, Length(FFrames) + 1);
  FFrames[High(FFrames)] := Copy(T, 0, Length(T));
  SetLength(FLens, Length(FLens) + 1);
  FLens[High(FLens)] := L;
  SetLength(FKind, Length(FKind) + 1);
  FKind[High(FKind)] := Kind;
end;

procedure TLayaRouteForm.BuildFrames;
var
  Tour: TSPTour;
  Hist: TSPDoubleArray;
  Passes, i, j, k, bI, bJ, Guard: Integer;
  L, BL, delta: Double;
begin
  SetLength(FFrames, 0);
  SetLength(FLens, 0);
  SetLength(FKind, 0);

  // frame 0: the printed sheet order, which is what the dispatcher drives today
  SetLength(Tour, NPTS);
  for i := 0 to NPTS - 1 do Tour[i] := i;
  FLen0 := TourLength(FPoints, Tour);
  AddFrame(Tour, FLen0, 0);

  // the engine's construction step, kept for the comparison line only
  NearestNeighborTour(FPoints, DEPOT, Tour);
  FLenNN := TourLength(FPoints, Tour);

  SetLength(Tour, NPTS);
  for i := 0 to NPTS - 1 do Tour[i] := i;

  // frame 2..: one improving 2-opt swap per frame, so every frame is a move
  Guard := 0;
  while Guard < 400 do
    begin
      Inc(Guard);
      BL := 0; bI := -1; bJ := -1;
      for i := 0 to NPTS - 2 do
        for j := i + 1 to NPTS - 1 do
          begin
            if (i = 0) and (j = NPTS - 1) then Continue;
            delta := Dist(FPoints[Tour[i]], FPoints[Tour[j]]) +
              Dist(FPoints[Tour[(i + 1) mod NPTS]], FPoints[Tour[(j + 1) mod NPTS]]) -
              Dist(FPoints[Tour[i]], FPoints[Tour[(i + 1) mod NPTS]]) -
              Dist(FPoints[Tour[j]], FPoints[Tour[(j + 1) mod NPTS]]);
            if delta < BL - 1.0E-9 then
              begin
                BL := delta;
                bI := i;
                bJ := j;
              end;
          end;
      if bI < 0 then Break;
      i := bI + 1;
      j := bJ;
      while i < j do
        begin
          k := Tour[i]; Tour[i] := Tour[j]; Tour[j] := k;
          Inc(i); Dec(j);
        end;
      L := TourLength(FPoints, Tour);
      AddFrame(Tour, L, 2);
    end;

  // hand the final tour back to the engine to confirm it is 2-opt stable
  L := TwoOptImprove(FPoints, Tour, 50, Passes, Hist);
  if L < FLens[High(FLens)] - 1.0E-6 then
    AddFrame(Tour, L, 3);
  FLenBest := FLens[High(FLens)];
  if not ValidateTour(Tour, NPTS) then
    FLayaWhy := 'tour invalid';

  // same engine, but started from the nearest neighbour lap instead
  NearestNeighborTour(FPoints, DEPOT, Tour);
  FLenNN2 := TwoOptImprove(FPoints, Tour, 50, Passes, Hist);
end;
function TLayaRouteForm.KmOf(Units: Double): Double;
begin
  Result := Units / UNITS_PER_KM;
end;

function TLayaRouteForm.TourKm(K: Integer): Double;
begin
  if (K < 0) or (K > High(FLens)) then Result := 0
  else Result := KmOf(FLens[K]);
end;

function TLayaRouteForm.EdgeIn(const T: TSPTour; A, B: Integer): Boolean;
var
  i, j: Integer;
begin
  Result := False;
  for i := 0 to High(T) do
    begin
      j := (i + 1) mod Length(T);
      if ((T[i] = A) and (T[j] = B)) or ((T[i] = B) and (T[j] = A)) then Exit(True);
    end;
end;

function TLayaRouteForm.ChangedCount(K: Integer): Integer;
var
  i, j: Integer;
begin
  Result := 0;
  if K <= 0 then Exit;
  for i := 0 to High(FFrames[K]) do
    begin
      j := (i + 1) mod Length(FFrames[K]);
      if not EdgeIn(FFrames[K - 1], FFrames[K][i], FFrames[K][j]) then Inc(Result);
    end;
end;

{ ------------------------------------------------------------------ draw --- }

procedure TLayaRouteForm.DrawMap;
var
  bmp: TBitmap;
  W, H, sc, i, j, k, A, B: Integer;
  ox, oy: Integer;
  mx, my, ux, uy, vx, vy, sl, sl2, dx, dy, px, py: Double;
  Tr: TSPTour;
  chg: Boolean;
  Col: TColor;
  R: TRect;
begin
  if imgMap = nil then Exit;
  W := imgMap.Width;
  H := imgMap.Height;
  if (W < 80) or (H < 80) then Exit;

  bmp := TBitmap.Create;
  try
    bmp.Width := W;
    bmp.Height := H;
    bmp.Canvas.Brush.Color := $00FCFCFD;
    bmp.Canvas.FillRect(Rect(0, 0, W, H));

    // fit the district into the canvas with a margin
    mx := 24;
    my := 20;
    sl := Min((W - 2 * mx) / 1000, (H - 2 * my) / 640);
    if sl <= 0 then sl := 0.1;
    ox := Round((W - 1000 * sl) / 2);
    oy := Round((H - 640 * sl) / 2);
    FMapRect := Rect(ox, oy, ox + Round(1000 * sl), oy + Round(640 * sl));

    // street grid
    bmp.Canvas.Pen.Color := $00EDEDED;
    bmp.Canvas.Pen.Width := 1;
    i := 0;
    while i <= 1000 do
      begin
        bmp.Canvas.MoveTo(ox + Round(i * sl), FMapRect.Top);
        bmp.Canvas.LineTo(ox + Round(i * sl), FMapRect.Bottom);
        Inc(i, 100);
      end;
    i := 0;
    while i <= 640 do
      begin
        bmp.Canvas.MoveTo(FMapRect.Left, oy + Round(i * sl));
        bmp.Canvas.LineTo(FMapRect.Right, oy + Round(i * sl));
        Inc(i, 80);
      end;

    // the river
    bmp.Canvas.Pen.Color := $00F0E4D6;
    bmp.Canvas.Pen.Width := 9;
    bmp.Canvas.MoveTo(ox - 10, oy + Round(360 * sl));
    bmp.Canvas.LineTo(ox + Round(260 * sl), oy + Round(300 * sl));
    bmp.Canvas.LineTo(ox + Round(520 * sl), oy + Round(340 * sl));
    bmp.Canvas.LineTo(ox + Round(760 * sl), oy + Round(250 * sl));
    bmp.Canvas.LineTo(ox + Round(1010 * sl), oy + Round(290 * sl));

    SetLength(FNodeXY, NPTS);
    for i := 0 to NPTS - 1 do
      FNodeXY[i] := Point(ox + Round(FPoints[i].X * sl), oy + Round(FPoints[i].Y * sl));

    // the best tour as a ghost
    if (Length(FFrames) > 1) and (FCur < High(FFrames)) then
      begin
        bmp.Canvas.Pen.Color := $00D8D8D8;
        bmp.Canvas.Pen.Width := 2;
        Tr := FFrames[High(FFrames)];
        for i := 0 to High(Tr) do
          begin
            j := (i + 1) mod Length(Tr);
            bmp.Canvas.MoveTo(FNodeXY[Tr[i]].X, FNodeXY[Tr[i]].Y);
            bmp.Canvas.LineTo(FNodeXY[Tr[j]].X, FNodeXY[Tr[j]].Y);
          end;
      end;

    // current tour, the changed edges in red
    Tr := FFrames[FCur];
    for i := 0 to High(Tr) do
      begin
        j := (i + 1) mod Length(Tr);
        A := Tr[i];
        B := Tr[j];
        chg := (FCur > 0) and (not EdgeIn(FFrames[FCur - 1], A, B));
        if chg then
          begin
            bmp.Canvas.Pen.Color := CL_BAD;
            bmp.Canvas.Pen.Width := 4;
          end
        else
          begin
            bmp.Canvas.Pen.Color := $00B07040;
            bmp.Canvas.Pen.Width := 3;
          end;
        bmp.Canvas.MoveTo(FNodeXY[A].X, FNodeXY[A].Y);
        bmp.Canvas.LineTo(FNodeXY[B].X, FNodeXY[B].Y);
      end;

    // direction arrows on every fourth leg
    bmp.Canvas.Pen.Width := 1;
    for i := 0 to High(Tr) do
      if (i mod 4) = 2 then
        begin
          j := (i + 1) mod Length(Tr);
          A := Tr[i];
          B := Tr[j];
          ux := FNodeXY[A].X; uy := FNodeXY[A].Y;
          vx := FNodeXY[B].X; vy := FNodeXY[B].Y;
          dx := vx - ux; dy := vy - uy;
          sl2 := Sqrt(dx * dx + dy * dy);
          if sl2 > 40 then
            begin
              px := ux + dx * 0.62;
              py := uy + dy * 0.62;
              LVArrow(bmp.Canvas, Round(px - dx * 0.12), Round(py - dy * 0.12),
                Round(px + dx * 0.12), Round(py + dy * 0.12), CL_MUTE, 1, 6);
            end;
        end;

    // nodes
    for i := 0 to NPTS - 1 do
      begin
        if i = DEPOT then
          begin
            bmp.Canvas.Brush.Color := CL_INK;
            bmp.Canvas.Pen.Color := CL_INK;
            bmp.Canvas.Rectangle(FNodeXY[i].X - 7, FNodeXY[i].Y - 7,
              FNodeXY[i].X + 7, FNodeXY[i].Y + 7);
          end
        else
          begin
            bmp.Canvas.Brush.Color := clWhite;
            if i = FSelStop then bmp.Canvas.Pen.Color := CL_BAD
            else bmp.Canvas.Pen.Color := $00A05A18;
            bmp.Canvas.Pen.Width := 2;
            bmp.Canvas.Ellipse(FNodeXY[i].X - 6, FNodeXY[i].Y - 6,
              FNodeXY[i].X + 6, FNodeXY[i].Y + 6);
            bmp.Canvas.Pen.Width := 1;
          end;
      end;

    // stop labels for a readable handful
    for i := 0 to NPTS - 1 do
      if (i = DEPOT) or (i = FSelStop) or ((i mod 5) = 1) then
        begin
        if i = FSelStop then Col := CL_BAD else Col := CL_INK;
        LVText(bmp.Canvas, FNodeXY[i].X + 9, FNodeXY[i].Y - 6, FPoints[i].Name,
          Col, 8, i = FSelStop);
        end;

    // legend
    LVCard(bmp.Canvas, Rect(12, 12, 268, 92), $00FFFFFF, LV_LINE);
    LVText(bmp.Canvas, 22, 20, '图例', CL_INK, 9, True);
    bmp.Canvas.Pen.Color := $00B07040; bmp.Canvas.Pen.Width := 3;
    bmp.Canvas.MoveTo(24, 44); bmp.Canvas.LineTo(56, 44);
    LVText(bmp.Canvas, 62, 36, '当前帧的巡回', CL_INK, 8);
    bmp.Canvas.Pen.Color := CL_BAD; bmp.Canvas.Pen.Width := 4;
    bmp.Canvas.MoveTo(24, 62); bmp.Canvas.LineTo(56, 62);
    LVText(bmp.Canvas, 62, 54, '这一遍换掉的边', CL_BAD, 8);
    bmp.Canvas.Pen.Color := $00D8D8D8; bmp.Canvas.Pen.Width := 2;
    bmp.Canvas.MoveTo(24, 78); bmp.Canvas.LineTo(56, 78);
    LVText(bmp.Canvas, 62, 70, '最终路线（淡影）', CL_MUTE, 8);

    // mileage ribbon bottom-right
    R := Rect(W - 268, H - 78, W - 14, H - 14);
    LVCard(bmp.Canvas, R, $00FFFFFF, LV_LINE);
    LVText(bmp.Canvas, R.Left + 12, R.Top + 8, '这一帧',
      CL_MUTE, 8);
    LVText(bmp.Canvas, R.Left + 60, R.Top + 6, Format('%.1f km', [TourKm(FCur)]),
      CL_INK, 12, True);
    LVText(bmp.Canvas, R.Left + 12, R.Top + 34, '最优',
      CL_MUTE, 8);
    LVText(bmp.Canvas, R.Left + 60, R.Top + 32, Format('%.1f km', [KmOf(FLenBest)]),
      CL_GOOD, 12, True);
    // a slim bar comparing this frame against the first lap
    k := Round((1 - FLens[FCur] / Max(FLen0, 1)) * 220);
    bmp.Canvas.Brush.Color := $00EFEFEF;
    bmp.Canvas.FillRect(Rect(R.Left + 150, R.Top + 12, R.Left + 250, R.Top + 22));
    bmp.Canvas.Brush.Color := CL_GOOD;
    bmp.Canvas.FillRect(Rect(R.Left + 150, R.Top + 12, R.Left + 150 + k, R.Top + 22));

    imgMap.Picture.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaRouteForm.SetFrame(K: Integer);
begin
  if Length(FFrames) = 0 then Exit;
  if K < 0 then K := 0;
  if K > High(FFrames) then K := High(FFrames);
  FCur := K;
  FUpdating := True;
  try
    tb.Position := K;
  finally
    FUpdating := False;
  end;
  DrawMap;
  ShowFrameInfo;
end;

procedure TLayaRouteForm.ShowFrameInfo;
var
  pct, saved: Double;
begin
  lblKpi1.Caption := Format('%.1f km', [TourKm(FCur)]);
  saved := KmOf(FLen0) - TourKm(FCur);
  pct := (1 - FLens[FCur] / Max(FLen0, 1)) * 100;
  lblKpi2.Caption := Format('%.1f%%', [pct]);
  lblKpi3.Caption := Format('少跑 %.1f km，省 %.0f 分钟', [saved, saved / SPEED_KMH * 60]);

  case FKind[FCur] of
    0: lblFrame.Caption := Format('初版（按接单顺序）· %.1f km', [TourKm(0)]);
    3: lblFrame.Caption := Format('引擎复核 · %.1f km', [TourKm(FCur)]);
  else
    lblFrame.Caption := Format('第 %d 次交换 · %.1f km', [FCur, TourKm(FCur)]);
  end;
  if FCur = 0 then
    lblSwap.Caption := '—（这是起点，还没有动过）'
  else
    lblSwap.Caption := Format('%d 条边', [ChangedCount(FCur)]);
end;

{ ---------------------------------------------------------------- clicks --- }

procedure TLayaRouteForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if imgMap = nil then Exit;
  MapMouseDown(Sender, Button, Shift, X - imgMap.Left, Y - imgMap.Top);
end;

procedure TLayaRouteForm.MapMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, best: Integer;
  d, bd: Double;
begin
  best := -1;
  bd := 1.0E30;
  for i := 0 to High(FNodeXY) do
    begin
      d := Sqrt(Sqr(FNodeXY[i].X - X) + Sqr(FNodeXY[i].Y - Y));
      if d < bd then
        begin
          bd := d;
          best := i;
        end;
    end;
  if (best >= 0) and (bd <= 24) then
    begin
      FSelStop := best;
      DrawMap;
      lblStop.Caption := StopInfoText(best);
      LogLine(Format('pick       : %s (stop %d)', [FPoints[best].Name, best]));
      ShowFrameInfo;
    end;
end;

procedure TLayaRouteForm.TrackChange(Sender: TObject);
begin
  if FUpdating then Exit;
  FAnim := False;
  btnPlay.Caption := '▶ 播放回放';
  SetFrame(tb.Position);
end;

procedure TLayaRouteForm.btnPlayClick(Sender: TObject);
begin
  FAnim := not FAnim;
  if FAnim and (FCur >= High(FFrames)) then SetFrame(0);
  if FAnim then btnPlay.Caption := '❚❚ 暂停' else btnPlay.Caption := '▶ 播放回放';
end;

procedure TLayaRouteForm.btnPrevClick(Sender: TObject);
begin
  FAnim := False;
  btnPlay.Caption := '▶ 播放回放';
  SetFrame(FCur - 1);
end;

procedure TLayaRouteForm.btnNextClick(Sender: TObject);
begin
  FAnim := False;
  btnPlay.Caption := '▶ 播放回放';
  SetFrame(FCur + 1);
end;

procedure TLayaRouteForm.btnResetClick(Sender: TObject);
begin
  FAnim := False;
  btnPlay.Caption := '▶ 播放回放';
  SetFrame(0);
  LogLine('reset      : back to the nearest neighbour lap');
end;

{ ----------------------------------------------------------------- timer --- }

procedure TLayaRouteForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaRouteForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      FAnim := False;
      SetFrame(High(FFrames));
      Update;
      Application.ProcessMessages;
      Update;
      SaveStatsCsv;
      Close;
      Exit;
    end;

  if FAnim and (not FClosing) then
    begin
      if FCur >= High(FFrames) then
        begin
          FAnim := False;
          btnPlay.Caption := '▶ 播放回放';
        end
      else
        SetFrame(FCur + 1);
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaRouteForm.AttachService;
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

procedure TLayaRouteForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaRouteForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaRouteForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

function TLayaRouteForm.StopInfoText(Idx: Integer): string;
var
  Tr: TSPTour;
  i, pos, n: Integer;
  cum: Double;
begin
  if (Idx < 0) or (Length(FFrames) = 0) then Exit('');
  Tr := FFrames[FCur];
  n := Length(Tr);
  pos := -1;
  for i := 0 to n - 1 do
    if Tr[i] = Idx then pos := i;
  cum := 0;
  if pos > 0 then
    for i := 0 to pos - 1 do
      cum := cum + Dist(FPoints[Tr[i]], FPoints[Tr[(i + 1) mod n]]);
  Result := FPoints[Idx].Name + '：第 ' + IntToStr(pos + 1) + ' 站，前面已跑 ' +
    Format('%.1f km', [KmOf(cum)]);
end;

function TLayaRouteForm.LocalPick: string;
var
  gain: Double;
begin
  if Length(FLens) < 2 then Exit('stop');
  gain := (FLens[High(FLens) - 1] - FLens[High(FLens)]) / Max(FLens[High(FLens) - 1], 1) * 100;
  if gain < 1.5 then Result := 'stop' else Result := 'keep';
end;

procedure TLayaRouteForm.btnAdviceClick(Sender: TObject);
var
  state, local: string;
  gain: Double;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按里程曲线的判断：' +
        IfThen(LocalPick = 'stop', '可以收工', '还值得再压');
      Exit;
    end;

  gain := 0;
  if Length(FLens) >= 2 then
    gain := (FLens[High(FLens) - 1] - FLens[High(FLens)]) / Max(FLens[High(FLens) - 1], 1) * 100;

  state := Format(
    'Last-mile delivery route, 27 stops, depot at the start. ' +
    'Nearest neighbour first lap %.1f km. After %d two-opt passes the route is %.1f km, ' +
    'which is %.1f percent shorter, saving %.0f minutes at %.0f km per hour. ' +
    'The last pass only gained %.2f percent. ' +
    'Starting the same engine from a nearest neighbour lap instead reaches %.1f km. ' +
    'Question: is it worth running more optimisation passes, or hand this route to the rider now? ' +
    'keep means optimise more, stop means the route is good enough.',
    [KmOf(FLen0), Length(FFrames) - 1, KmOf(FLenBest),
     (1 - FLenBest / Max(FLen0, 1)) * 100,
     (KmOf(FLen0) - KmOf(FLenBest)) / SPEED_KMH * 60, SPEED_KMH, gain, KmOf(FLenNN2)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'decide',
    'Decide whether to run more two-opt passes or hand the route over. Judge by the last gain.');
  LayaChoiceOption(FQuestions.O['decide'], 'keep', 'Keep optimising, the curve is still falling');
  LayaChoiceOption(FQuestions.O['decide'], 'stop', 'Good enough, hand it to the rider');

  local := LocalPick;
  LogLine(Format('advice     : last gain %.2f%%, local=%s', [gain, local]));
  lblAdvice.Caption := '（laya 正在看里程曲线…）';
  TLayaBusy.Show(Self, '正在判断…', '模型读里程曲线，选继续还是收工');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaRouteForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaRouteForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local, keyText, localText: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('decide');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalPick;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' +
        IfThen(local = 'stop', '最后一遍只挪了一点点，收工。', '曲线还在掉，再压一遍。');
      Exit;
    end;

  if key = 'keep' then keyText := '还能再压' else keyText := '可以收工';
  if local = 'stop' then localText := '可以收工' else localText := '还能再压';

  if key = local then
    lblAdvice.Caption := 'laya：' + keyText + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + localText + sLineBreak +
      '一致 → 按这个结论走。'
  else
    lblAdvice.Caption := 'laya：' + keyText + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + localText + sLineBreak +
      '不一致 → 以里程曲线为准，' + localText + '。' + sLineBreak +
      '模型看的是趋势，调度看的是最后那点油钱。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaRouteForm.SaveStatsCsv;
var
  sl: TStringList;
  i, bestIdx: Integer;
begin
  bestIdx := 0;
  for i := 1 to High(FLens) do
    if FLens[i] < FLens[bestIdx] then bestIdx := i;
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('stops|%d', [NPTS]));
    sl.Add(Format('sheet_km|%.2f', [KmOf(FLen0)]));
    sl.Add(Format('nn_km|%.2f', [KmOf(FLenNN)]));
    sl.Add(Format('nn2opt_km|%.2f', [KmOf(FLenNN2)]));
    sl.Add(Format('best_km|%.2f', [KmOf(FLenBest)]));
    sl.Add(Format('saved_km|%.2f', [KmOf(FLen0) - KmOf(FLenBest)]));
    sl.Add(Format('saved_pct|%.2f', [(1 - FLenBest / Max(FLen0, 1)) * 100]));
    sl.Add(Format('saved_min|%.0f', [(KmOf(FLen0) - KmOf(FLenBest)) / SPEED_KMH * 60]));
    sl.Add(Format('frames|%d', [Length(FFrames)]));
    sl.Add(Format('swaps|%d', [Length(FFrames) - 2]));
    sl.Add(Format('last_gain_pct|%.2f',
      [(FLens[High(FLens) - 1] - FLens[High(FLens)]) / Max(FLens[High(FLens) - 1], 1) * 100]));
    sl.Add(Format('frame_shown|%d', [FCur]));
    sl.Add(Format('frame_km|%.2f', [TourKm(FCur)]));
    sl.Add(Format('frame_changed_edges|%d', [ChangedCount(FCur)]));
    if FSelStop >= 0 then sl.Add('picked_stop|' + FPoints[FSelStop].Name)
    else sl.Add('picked_stop|');
    sl.Add('local_pick|' + LocalPick);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.
