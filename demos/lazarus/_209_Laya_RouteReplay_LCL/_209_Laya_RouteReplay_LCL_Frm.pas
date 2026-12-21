unit _209_Laya_RouteReplay_LCL_Frm;
// ============================================================================
//  Last-mile route replay - LCL port of _209_Laya_RouteReplay.
//
//  A dispatch sheet with 26 stops "looks fine" until somebody drives it. Every
//  improvement is kept as a frame: frame 0 is the printed order, each later
//  frame is one 2-opt swap, and the slider scrubs the history. The last frame
//  is the route you would actually hand to the rider.
//
//  Files next to the exe (relative only, never absolute):
//      <base>_service.json
//      <base>_run.log
//      <base>_stats.csv
//      <base>_screen.png (+ _wide / _narrow from the audit)
//  No data csv: the stop list lives in this unit.
//
//  Command line: -selftest  run to the last frame, snapshot, close
// ============================================================================
{$mode objfpc}{$H+}
{$R *.lfm}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Visual,
  Laya.Lcl.Busy, Laya.Lcl.Bridge,
  Z.Learn.TSP;

type
  TLayaRouteForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    sbMain: TStatusBar;
    pnlBottom: TPanel;
    lblTbCap: TLabel;
    tb: TTrackBar;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlRight: TPanel;
    lblKpiCap1: TLabel;
    lblKpi1: TLabel;
    lblKpiCap2: TLabel;
    lblKpi2: TLabel;
    lblKpiCap3: TLabel;
    lblKpi3: TLabel;
    lblFrameCap: TLabel;
    lblFrame: TLabel;
    lblSwapCap: TLabel;
    lblSwap: TLabel;
    lblStopCap: TLabel;
    lblStop: TLabel;
    btnPlay: TButton;
    btnPrev: TButton;
    btnNext: TButton;
    btnReset: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblRule: TLabel;
    lblAdvice: TLabel;
    pnlStage: TPanel;
    lblMapCap: TLabel;
    imgMap: TImage;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure MapMouseDown(Sender: TObject; Button: TMouseButton;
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone,
      FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    FMapRect: TRect;
    FNodeXY: array of TPoint;
    procedure BuildData;
    procedure BuildFrames;
    procedure AddFrame(const T: TSPTour; L: Double; Kind: Integer);
    procedure SetFrame(K: Integer);
    procedure DrawMap;
    procedure ShowFrameInfo;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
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

const
  NPTS = 27;
  DEPOT = 0;
  SPEED_KMH = 18.0;        // electric scooter average in town
  UNITS_PER_KM = 83.0;     // about 12 km across the 1000 unit district

  CL_BG   = $00F6F7F9;
  CL_INK  = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC  = $00C07020;
  CL_BAD  = $002020D0;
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

function IfStr(ACond: Boolean; const ATrue, AFalse: string): string;
begin
  if ACond then Result := ATrue else Result := AFalse;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaRouteForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FCur := 0;
  FSelStop := -1;
  FAnim := False;
  FUpdating := False;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  BuildData;
  BuildFrames;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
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
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  sbMain.SimpleText := '拖滑杆或点【播放回放】看每一遍 2-opt；点地图上的点看它的到达序号';
end;

procedure TLayaRouteForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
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

procedure TLayaRouteForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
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
  if Length(FFrames) > 0 then DrawMap;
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

  // one improving 2-opt swap per frame, so every frame is a move you can watch
  Guard := 0;
  while Guard < 400 do
    begin
      Inc(Guard);
      BL := 0;
      bI := -1;
      bJ := -1;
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
          k := Tour[i];
          Tour[i] := Tour[j];
          Tour[j] := k;
          Inc(i);
          Dec(j);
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
  W, H, i, j, A, B: Integer;
  ox, oy: Integer;
  mx, my, ux, uy, vx, vy, scale, sl2, dx, dy, px, py: Double;
  Tr: TSPTour;
  chg: Boolean;
  Col: TColor;
  R: TRect;
  k: Integer;
begin
  if imgMap = nil then Exit;
  W := imgMap.ClientWidth;
  H := imgMap.ClientHeight;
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
    scale := Min((W - 2 * mx) / 1000, (H - 2 * my) / 640);
    if scale <= 0 then scale := 0.1;
    ox := Round((W - 1000 * scale) / 2);
    oy := Round((H - 640 * scale) / 2);
    FMapRect := Rect(ox, oy, ox + Round(1000 * scale), oy + Round(640 * scale));

    // street grid
    bmp.Canvas.Pen.Color := $00EDEDED;
    bmp.Canvas.Pen.Width := 1;
    i := 0;
    while i <= 1000 do
      begin
        bmp.Canvas.MoveTo(ox + Round(i * scale), FMapRect.Top);
        bmp.Canvas.LineTo(ox + Round(i * scale), FMapRect.Bottom);
        Inc(i, 100);
      end;
    i := 0;
    while i <= 640 do
      begin
        bmp.Canvas.MoveTo(FMapRect.Left, oy + Round(i * scale));
        bmp.Canvas.LineTo(FMapRect.Right, oy + Round(i * scale));
        Inc(i, 80);
      end;

    // the river
    bmp.Canvas.Pen.Color := $00F0E4D6;
    bmp.Canvas.Pen.Width := 9;
    bmp.Canvas.MoveTo(ox - 10, oy + Round(360 * scale));
    bmp.Canvas.LineTo(ox + Round(260 * scale), oy + Round(300 * scale));
    bmp.Canvas.LineTo(ox + Round(520 * scale), oy + Round(340 * scale));
    bmp.Canvas.LineTo(ox + Round(760 * scale), oy + Round(250 * scale));
    bmp.Canvas.LineTo(ox + Round(1010 * scale), oy + Round(290 * scale));

    SetLength(FNodeXY, NPTS);
    for i := 0 to NPTS - 1 do
      FNodeXY[i] := Point(ox + Round(FPoints[i].X * scale), oy + Round(FPoints[i].Y * scale));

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
          ux := FNodeXY[A].X;
          uy := FNodeXY[A].Y;
          vx := FNodeXY[B].X;
          vy := FNodeXY[B].Y;
          dx := vx - ux;
          dy := vy - uy;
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
    bmp.Canvas.Pen.Color := $00B07040;
    bmp.Canvas.Pen.Width := 3;
    bmp.Canvas.MoveTo(24, 44);
    bmp.Canvas.LineTo(56, 44);
    LVText(bmp.Canvas, 62, 36, '当前帧的巡回', CL_INK, 8);
    bmp.Canvas.Pen.Color := CL_BAD;
    bmp.Canvas.Pen.Width := 4;
    bmp.Canvas.MoveTo(24, 62);
    bmp.Canvas.LineTo(56, 62);
    LVText(bmp.Canvas, 62, 54, '这一遍换掉的边', CL_BAD, 8);
    bmp.Canvas.Pen.Color := $00D8D8D8;
    bmp.Canvas.Pen.Width := 2;
    bmp.Canvas.MoveTo(24, 78);
    bmp.Canvas.LineTo(56, 78);
    LVText(bmp.Canvas, 62, 70, '最终路线（淡影）', CL_MUTE, 8);

    // mileage ribbon bottom-right
    R := Rect(W - 268, H - 78, W - 14, H - 14);
    LVCard(bmp.Canvas, R, $00FFFFFF, LV_LINE);
    LVText(bmp.Canvas, R.Left + 12, R.Top + 8, '这一帧', CL_MUTE, 8);
    LVText(bmp.Canvas, R.Left + 60, R.Top + 6, Format('%.1f km', [TourKm(FCur)]),
      CL_INK, 12, True);
    LVText(bmp.Canvas, R.Left + 12, R.Top + 34, '最优', CL_MUTE, 8);
    LVText(bmp.Canvas, R.Left + 60, R.Top + 32, Format('%.1f km', [KmOf(FLenBest)]),
      CL_GOOD, 12, True);
    // a slim bar comparing this frame against the first lap
    k := Round((1 - FLens[FCur] / Max(FLen0, 1)) * 100);
    bmp.Canvas.Brush.Color := $00EFEFEF;
    bmp.Canvas.FillRect(Rect(R.Left + 150, R.Top + 12, R.Left + 250, R.Top + 22));
    bmp.Canvas.Brush.Color := CL_GOOD;
    bmp.Canvas.FillRect(Rect(R.Left + 150, R.Top + 12, R.Left + 150 + k, R.Top + 22));

    imgMap.Picture.Assign(bmp);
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
  LogLine('reset      : back to the printed sheet order');
end;

{ ----------------------------------------------------------------- timer --- }

procedure TLayaRouteForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ The audit pumps the message queue; one shot only or the timer nests and the
  stack dies (exit code 0xC0000409). }
procedure TLayaRouteForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      FAnim := False;
      SetFrame(High(FFrames));
      LogLine(Format('selftest   : frame %d of %d, %.2f km, %d changed edges',
        [FCur, High(FFrames), TourKm(FCur), ChangedCount(FCur)]));
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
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
  msg := '';
  ok := False;
  try
    if FClient.Connect then
      ok := True
    else if FManager <> nil then
      ok := FManager.Attach(msg) and FClient.Connect;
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
  FRunner.Start(@AttachWork, @AttachDone);
end;

function TLayaRouteForm.StopInfoText(Idx: Integer): string;
var
  Tr: TSPTour;
  i, pos, n: Integer;
  cum: Double;
begin
  Result := '';
  if (Idx < 0) or (Length(FFrames) = 0) then Exit;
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
  if Length(FLens) < 2 then
    begin
      Result := 'stop';
      Exit;
    end;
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
        IfStr(LocalPick = 'stop', '可以收工', '还值得再压');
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
  key := '';
  p := 0;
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
        IfStr(local = 'stop', '最后一遍只挪了一点点，收工。', '曲线还在掉，再压一遍。');
      Exit;
    end;

  if key = 'keep' then keyText := '还能再压' else keyText := '可以收工';
  if local = 'stop' then localText := '可以收工' else localText := '还能再压';

  if key = local then
    lblAdvice.Caption := 'laya：' + keyText + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + localText + LineEnding +
      '一致 → 按这个结论走。'
  else
    lblAdvice.Caption := 'laya：' + keyText + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + localText + LineEnding +
      '不一致 → 以里程曲线为准，' + localText + '。' + LineEnding +
      '模型看的是趋势，调度看的是最后那点油钱。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaRouteForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
begin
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
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaRouteForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

end.
