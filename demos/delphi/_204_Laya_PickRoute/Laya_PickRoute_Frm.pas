unit Laya_PickRoute_Frm;
// ============================================================================
//  _204_Laya_PickRoute - 仓库拣货路线 · 三种走法同一张单
//
//  Why this demo exists: the same pick list costs 90 m or 130 m depending on
//  the order you walk it. Most warehouses still walk it in the order the
//  system printed. This window draws the floor, the picks, and three routes
//  (S-shape, nearest-neighbour, zone batching) side by side on one map, with a
//  little cart running the chosen one. laya reads the three distances and
//  proposes a strategy; the local rule picks the shortest and that stands.
//
//  Files next to the exe:
//      _204_Laya_PickRoute_service.json
//      _204_Laya_PickRoute_data.csv   order|seq|sku|aisle|bay
//      _204_Laya_PickRoute_run.log
//      _204_Laya_PickRoute_stats.csv
//      _204_Laya_PickRoute_screen.png
//
//  Command line: -selftest  pick best route, screenshot, close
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
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

type
  TPick = record
    Order: Integer;
    Sku: string;
    Aisle, Bay: Integer;
  end;

  TLayaPickForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnSClick(Sender: TObject);
    procedure btnNNClick(Sender: TObject);
    procedure btnZoneClick(Sender: TObject);
    procedure btnPlayClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FPicks: array of TPick;
    FSeq: array of Integer;
    FPath: array of TPoint;
    FStrat: Integer;
    FDist: array[0..2] of Double;
    FAnimSeg: Integer;
    FAnimT: Double;
    FPlaying: Boolean;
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
    pnlHeader, pnlLeft, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblMapCap, lblBarsCap, lblNote: TLabel;
    imgMap, imgBars: TImage;
    btnS, btnNN, btnZone, btnPlay: TButton;
    lblPickCap, lblPick, lblCurCap, lblCur, lblBestCap, lblBest: TLabel;
    btnConnect, btnAdvice: TButton;
    lblAdvice: TLabel;
    lstCmp: TListBox;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LoadData;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure BuildRoutes;
    function SeqDistance: Double;
    function DistOf(const Seq: array of Integer): Double;
    procedure BuildS;
    procedure BuildNN;
    procedure BuildZone;
    procedure SetStrategy(k: Integer; Repaint: Boolean);
    procedure BuildPathPixels;
    procedure DrawMap;
    procedure DrawBars;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    function BestStrategy: Integer;
    function StratName(k: Integer): string;
    function XA(a: Integer): Integer;
    function YB(b: Integer): Integer;
  end;

var
  LayaPickForm: TLayaPickForm;

implementation

{$R *.dfm}

const
  AISLE_M = 8.0;
  BAY_M = 4.0;
  CL_BG = $00F7F7F7;
  CL_INK = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_ACC = $00B05A00;   // blue
  CL_RACK = $00D8D8D8;
  CL_GOOD = $00407A3C;
  ORDER_COL: array[0..2] of TColor = ($00505AC8, $00308A3A, $00B07020);

{ ------------------------------------------------------------------ form --- }

procedure TLayaPickForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FPlaying := False;
  FAnimSeg := 0;
  FAnimT := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '仓库拣货路线 · 三种走法同一张单（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  BuildUi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  LoadData;
  BuildRoutes;
  SetStrategy(BestStrategy, True);

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 60;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  LogLine(Format('picks      : %d picks in %d orders', [Length(FPicks), 3]));
  LogLine(Format('routes     : S %.0f m, NN %.0f m, zone %.0f m',
    [FDist[0], FDist[1], FDist[2]]));
end;

procedure TLayaPickForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TArray<string>;
begin
  SetLength(FPicks, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then Exit;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn, TEncoding.UTF8);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        if (line = '') or (line[1] = '#') then Continue;
        f := line.Split(['|']);
        if Length(f) < 5 then Continue;
        if SameText(Trim(f[0]), 'order') then Continue;
        SetLength(FPicks, Length(FPicks) + 1);
        with FPicks[High(FPicks)] do
          begin
            Order := StrToIntDef(Trim(f[0]), 0);
            Sku := Trim(f[2]);
            Aisle := StrToIntDef(Trim(f[3]), 0);
            Bay := StrToIntDef(Trim(f[4]), 0);
          end;
      end;
  finally
    sl.Free;
  end;
end;

procedure TLayaPickForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 96;
      BevelOuter := bvNone; Color := $00F2F4F7; ParentBackground := False;
    end;
  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '拣货路线规划（一单三走法）';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 42; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：同一张拣货单，按系统打印的顺序走 130 米，按货位分区走 95 米。这一屏把三条路线画在同一层楼上，谁短一眼就看出来。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 66; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点三个策略按钮切换路线 → ② 点【跑一趟】看小车走完全程 → ③ 点【让 laya 选策略】，模型读三个距离，本机按最短定论';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 168; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1210; Height := 112;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 126; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlLeft := TPanel.Create(Self);
  with pnlLeft do
    begin
      Parent := Self; Align := alLeft; Width := 880; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Align := alClient; BevelOuter := bvNone; Color := CL_BG;
    end;

  lblMapCap := TLabel.Create(Self);
  with lblMapCap do
    begin
      Parent := pnlLeft; Left := 14; Top := 22; Width := 800; Height := 18; AutoSize := False;
      Caption := '7 条巷道 × 9 个货位（横向 8 米/巷道，纵向 4 米/货位，中间一条横向通道）';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  imgMap := TImage.Create(Self);
  with imgMap do
    begin
      Parent := pnlLeft; Left := 12; Top := 42; Width := 852; Height := 372;
    end;

  btnS := TButton.Create(Self);
  with btnS do
    begin
      Parent := pnlLeft; Left := 12; Top := 420; Width := 150; Height := 30;
      Caption := 'S 型穿越'; OnClick := btnSClick;
    end;
  btnNN := TButton.Create(Self);
  with btnNN do
    begin
      Parent := pnlLeft; Left := 170; Top := 420; Width := 150; Height := 30;
      Caption := '最近邻'; OnClick := btnNNClick;
    end;
  btnZone := TButton.Create(Self);
  with btnZone do
    begin
      Parent := pnlLeft; Left := 328; Top := 420; Width := 150; Height := 30;
      Caption := '分区批拣'; OnClick := btnZoneClick;
    end;
  btnPlay := TButton.Create(Self);
  with btnPlay do
    begin
      Parent := pnlLeft; Left := 486; Top := 420; Width := 120; Height := 30;
      Caption := '跑一趟'; OnClick := btnPlayClick;
    end;

  lblBarsCap := TLabel.Create(Self);
  with lblBarsCap do
    begin
      Parent := pnlLeft; Left := 14; Top := 456; Width := 800; Height := 18; AutoSize := False;
      Caption := '三条路线总里程（米，含返回打包台）';
      Font.Size := 9; Font.Color := CL_INK;
    end;
  imgBars := TImage.Create(Self);
  with imgBars do
    begin
      Parent := pnlLeft; Left := 12; Top := 476; Width := 852; Height := 118;
    end;

  lblPickCap := TLabel.Create(Self);
  with lblPickCap do
    begin
      Parent := pnlRight; Left := 18; Top := 22; Width := 200; Height := 18;
      Caption := '拣货点 / 订单'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPick := TLabel.Create(Self);
  with lblPick do
    begin
      Parent := pnlRight; Left := 18; Top := 38; Width := 300; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblCurCap := TLabel.Create(Self);
  with lblCurCap do
    begin
      Parent := pnlRight; Left := 18; Top := 74; Width := 200; Height := 18;
      Caption := '当前走法'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblCur := TLabel.Create(Self);
  with lblCur do
    begin
      Parent := pnlRight; Left := 18; Top := 90; Width := 300; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;
  lblBestCap := TLabel.Create(Self);
  with lblBestCap do
    begin
      Parent := pnlRight; Left := 18; Top := 126; Width := 200; Height := 18;
      Caption := '本机最优'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblBest := TLabel.Create(Self);
  with lblBest do
    begin
      Parent := pnlRight; Left := 18; Top := 142; Width := 320; Height := 28;
      Caption := '--'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_GOOD;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 18; Top := 186; Width := 150; Height := 32;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 178; Top := 186; Width := 176; Height := 32;
      Caption := '让 laya 选策略'; OnClick := btnAdviceClick;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 18; Top := 228; Width := 330; Height := 100; AutoSize := False;
      Caption := '（点上面按钮：模型读三个距离给候选走法，本机按最短定论）';
      Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
  lstCmp := TListBox.Create(Self);
  with lstCmp do
    begin
      Parent := pnlRight; Left := 18; Top := 340; Width := 336; Height := 130;
      Anchors := [akLeft, akTop, akRight];
      ItemHeight := 20; Font.Name := 'Consolas'; Font.Size := 9; IntegralHeight := False;
    end;
end;

procedure TLayaPickForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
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
  if FSelfTest then
    begin
      Application.Terminate;
      PostQuitMessage(0);
    end;
end;

procedure TLayaPickForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
end;

procedure TLayaPickForm.FormResize(Sender: TObject);
begin
  if Length(FPicks) > 0 then
    begin
      BuildPathPixels;
      DrawMap;
      DrawBars;
    end;
end;

procedure TLayaPickForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ --------------------------------------------------------------- geometry -- }

function TLayaPickForm.XA(a: Integer): Integer;
begin
  Result := 70 + a * (imgMap.Width - 110) div 6;
end;

function TLayaPickForm.YB(b: Integer): Integer;
begin
  Result := 26 + b * (imgMap.Height - 70) div 8;
end;

function TLayaPickForm.StratName(k: Integer): string;
begin
  case k of
    0: Result := 'S 型穿越';
    1: Result := '最近邻';
    2: Result := '分区批拣';
  else
    Result := '?';
  end;
end;

function CrossCost(b1, b2: Integer): Integer;
// bays are reached through a cross aisle at bay 0, 4 or 8; pick the cheapest
var
  c, c0, c1, v, best: Integer;
begin
  best := MaxInt;
  for c in [0, 4, 8] do
    begin
      c0 := b1; c1 := b2;
      v := Abs(c0 - c) + Abs(c1 - c);
      if v < best then best := v;
    end;
  if b1 = b2 then best := 0;
  Result := best;
end;

function BestCross(b1, b2: Integer): Integer;
var
  c, v, best: Integer;
begin
  best := MaxInt; Result := 4;
  for c in [0, 4, 8] do
    begin
      v := Abs(b1 - c) + Abs(b2 - c);
      if v < best then
        begin
          best := v; Result := c;
        end;
    end;
end;

function TLayaPickForm.DistOf(const Seq: array of Integer): Double;
var
  i, a0, b0, a1, b1: Integer;
  s: Double;
begin
  s := 0;
  a0 := 0; b0 := 0;   // depot
  for i := 0 to High(Seq) do
    begin
      a1 := FPicks[Seq[i]].Aisle;
      b1 := FPicks[Seq[i]].Bay;
      s := s + Abs(a1 - a0) * AISLE_M + CrossCost(b0, b1) * BAY_M;
      a0 := a1; b0 := b1;
    end;
  s := s + Abs(a0) * AISLE_M + CrossCost(b0, 0) * BAY_M;
  Result := s;
end;

function TLayaPickForm.SeqDistance: Double;
begin
  Result := DistOf(FSeq);
end;

procedure TLayaPickForm.BuildS;
// walk the aisles in order; inside one aisle sweep bay 0->8, next aisle 8->0
var
  a, b, i, j, v: Integer;
  up: Boolean;
  tmp: array of Integer;
begin
  SetLength(FSeq, 0);
  up := True;
  for a := 0 to 6 do
    begin
      SetLength(tmp, 0);
      for i := 0 to High(FPicks) do
        if FPicks[i].Aisle = a then
          begin
            SetLength(tmp, Length(tmp) + 1);
            tmp[High(tmp)] := i;
          end;
      if Length(tmp) > 0 then
        begin
          // insertion sort by bay, direction by pass
          for i := 1 to High(tmp) do
            begin
              v := tmp[i]; j := i - 1;
              while (j >= 0) and (((up) and (FPicks[tmp[j]].Bay > FPicks[v].Bay)) or
                ((not up) and (FPicks[tmp[j]].Bay < FPicks[v].Bay))) do
                begin
                  tmp[j + 1] := tmp[j];
                  Dec(j);
                end;
              tmp[j + 1] := v;
            end;
          for b := 0 to High(tmp) do
            begin
              SetLength(FSeq, Length(FSeq) + 1);
              FSeq[High(FSeq)] := tmp[b];
            end;
          up := not up;
        end;
    end;
end;

procedure TLayaPickForm.BuildNN;
var
  used: array of Boolean;
  i, k, best: Integer;
  ca, cb: Integer;
  d, bd: Double;
begin
  SetLength(FSeq, Length(FPicks));
  SetLength(used, Length(FPicks));
  for i := 0 to High(used) do used[i] := False;
  ca := 0; cb := 0;
  for k := 0 to High(FPicks) do
    begin
      best := -1; bd := 1e9;
      for i := 0 to High(FPicks) do
        if not used[i] then
          begin
            d := Abs(FPicks[i].Aisle - ca) * AISLE_M + Abs(FPicks[i].Bay - cb) * BAY_M;
            if d < bd then
              begin
                bd := d; best := i;
              end;
          end;
      used[best] := True;
      FSeq[k] := best;
      ca := FPicks[best].Aisle; cb := FPicks[best].Bay;
    end;
end;

procedure TLayaPickForm.BuildZone;
// three zones by aisle band: 0-1, 2-3, 4-6; nearest neighbour inside a zone
var
  z, i, k, best: Integer;
  ca, cb, lo, hi: Integer;
  d, bd: Double;
  used: array of Boolean;
  zs, ze: array[0..2] of Integer;
begin
  SetLength(FSeq, 0);
  SetLength(used, Length(FPicks));
  for i := 0 to High(used) do used[i] := False;
  zs[0] := 0; ze[0] := 1;
  zs[1] := 2; ze[1] := 3;
  zs[2] := 4; ze[2] := 6;
  ca := 0; cb := 0;
  for z := 0 to 2 do
    begin
      lo := zs[z]; hi := ze[z];
      for k := 0 to High(FPicks) do
        begin
          best := -1; bd := 1e9;
          for i := 0 to High(FPicks) do
            if (not used[i]) and (FPicks[i].Aisle >= lo) and (FPicks[i].Aisle <= hi) then
              begin
                d := Abs(FPicks[i].Aisle - ca) * AISLE_M + Abs(FPicks[i].Bay - cb) * BAY_M;
                if d < bd then
                  begin
                    bd := d; best := i;
                  end;
              end;
          if best < 0 then Break;
          used[best] := True;
          SetLength(FSeq, Length(FSeq) + 1);
          FSeq[High(FSeq)] := best;
          ca := FPicks[best].Aisle; cb := FPicks[best].Bay;
        end;
    end;
end;

procedure TLayaPickForm.BuildRoutes;
var
  saved: array of Integer;
  i: Integer;
  function Save: TArray<Integer>;
  var
    q: Integer;
  begin
    SetLength(Result, Length(FSeq));
    for q := 0 to High(FSeq) do Result[q] := FSeq[q];
  end;
begin
  BuildS;
  saved := Save; FDist[0] := DistOf(saved);
  BuildNN;
  saved := Save; FDist[1] := DistOf(saved);
  BuildZone;
  saved := Save; FDist[2] := DistOf(saved);
  SetLength(FSeq, Length(saved));
  for i := 0 to High(saved) do FSeq[i] := saved[i];
end;

function TLayaPickForm.BestStrategy: Integer;
var
  k: Integer;
begin
  Result := 0;
  for k := 1 to 2 do
    if FDist[k] < FDist[Result] then Result := k;
end;

{ ------------------------------------------------------------------- path -- }

procedure TLayaPickForm.SetStrategy(k: Integer; Repaint: Boolean);
begin
  FStrat := k;
  case k of
    0: BuildS;
    1: BuildNN;
    2: BuildZone;
  end;
  FAnimSeg := 0;
  FAnimT := 0;
  FPlaying := False;
  if Repaint then
    begin
      BuildPathPixels;
      DrawMap;
      DrawBars;
      UpdateKpi;
    end;
end;

procedure TLayaPickForm.BuildPathPixels;
var
  i, pa, pb, cy: Integer;
  x1, y1, x2, y2: Integer;
begin
  SetLength(FPath, 0);
  pa := 0; pb := 0;
  x1 := XA(0); y1 := YB(0);
  SetLength(FPath, 1);
  FPath[0] := Point(x1, y1);
  for i := 0 to High(FSeq) do
    begin
      x2 := XA(FPicks[FSeq[i]].Aisle);
      y2 := YB(FPicks[FSeq[i]].Bay);
      cy := YB(BestCross(pb, FPicks[FSeq[i]].Bay));
      // walk the cross aisle: out of the bay, across, then back in
      SetLength(FPath, Length(FPath) + 1);
      FPath[High(FPath)] := Point(x1, cy);
      SetLength(FPath, Length(FPath) + 1);
      FPath[High(FPath)] := Point(x2, cy);
      SetLength(FPath, Length(FPath) + 1);
      FPath[High(FPath)] := Point(x2, y2);
      x1 := x2; y1 := y2;
      pa := FPicks[FSeq[i]].Aisle; pb := FPicks[FSeq[i]].Bay;
    end;
  // back to the depot
  SetLength(FPath, Length(FPath) + 1);
  FPath[High(FPath)] := Point(x1, YB(0));
  SetLength(FPath, Length(FPath) + 1);
  FPath[High(FPath)] := Point(XA(0), YB(0));
end;

procedure TLayaPickForm.DrawMap;
var
  bmp: TBitmap;
  w, h, a, b, i: Integer;
  x1, y1, x2, y2, cx, cy, cw: Integer;
begin
  if (imgMap = nil) or (imgMap.Width < 100) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgMap.Width;
    bmp.Height := imgMap.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    // aisles as faint corridors
    bmp.Canvas.Pen.Color := $00E6E6E6;
    for a := 0 to 6 do
      begin
        bmp.Canvas.MoveTo(XA(a), YB(0) - 10);
        bmp.Canvas.LineTo(XA(a), YB(8) + 10);
      end;
    // cross aisle at bay 4
    bmp.Canvas.Pen.Color := $00D0D0D0;
    bmp.Canvas.MoveTo(XA(0) - 16, YB(4));
    bmp.Canvas.LineTo(XA(6) + 16, YB(4));

    // racks between aisles, split by the cross aisle
    bmp.Canvas.Brush.Style := bsSolid;
    for a := 0 to 5 do
      begin
        x1 := XA(a) + 18; x2 := XA(a + 1) - 18;
        bmp.Canvas.Brush.Color := CL_RACK;
        bmp.Canvas.Pen.Color := $00C0C0C0;
        bmp.Canvas.Rectangle(x1, YB(0) - 8, x2, YB(4) - 10);
        bmp.Canvas.Rectangle(x1, YB(4) + 10, x2, YB(8) + 8);
      end;
    bmp.Canvas.Brush.Style := bsClear;

    // depot
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := $00404040;
    bmp.Canvas.Rectangle(XA(0) - 12, YB(0) - 12, XA(0) + 12, YB(0) + 12);
    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(XA(0) + 14, YB(0) - 6, '打包台');

    // route
    if Length(FPath) > 1 then
      begin
        bmp.Canvas.Pen.Color := CL_ACC;
        bmp.Canvas.Pen.Width := 2;
        bmp.Canvas.MoveTo(FPath[0].X, FPath[0].Y);
        for i := 1 to High(FPath) do
          bmp.Canvas.LineTo(FPath[i].X, FPath[i].Y);
        bmp.Canvas.Pen.Width := 1;
      end;

    // picks
    for i := 0 to High(FPicks) do
      begin

        cx := XA(FPicks[i].Aisle);
        cy := YB(FPicks[i].Bay);
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := ORDER_COL[FPicks[i].Order mod 3];
        bmp.Canvas.Pen.Color := clWhite;
        bmp.Canvas.Ellipse(cx - 8, cy - 8, cx + 8, cy + 8);
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Font.Size := 7;
        bmp.Canvas.Font.Color := clWhite;
        bmp.Canvas.TextOut(cx - 4, cy - 6, IntToStr(FPicks[i].Order mod 100));
      end;

    // the cart
    if FPlaying and (FAnimSeg < Length(FPath) - 1) then
      begin
        cx := Round(FPath[FAnimSeg].X + (FPath[FAnimSeg + 1].X - FPath[FAnimSeg].X) * FAnimT);
        cy := Round(FPath[FAnimSeg].Y + (FPath[FAnimSeg + 1].Y - FPath[FAnimSeg].Y) * FAnimT);
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Brush.Color := $002020C8;
        bmp.Canvas.Pen.Color := clWhite;
        bmp.Canvas.Ellipse(cx - 9, cy - 9, cx + 9, cy + 9);
        bmp.Canvas.Brush.Style := bsClear;
      end;

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for a := 0 to 6 do
      bmp.Canvas.TextOut(XA(a) - 8, YB(8) + 12, Format('A%d', [a]));
    for b := 0 to 8 do
      bmp.Canvas.TextOut(4, YB(b) - 7, Format('%d', [b]));

    imgMap.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaPickForm.DrawBars;
var
  bmp: TBitmap;
  w, h, k, bx, bw, by, bh: Integer;
  mx: Double;
begin
  if (imgBars = nil) or (imgBars.Width < 100) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgBars.Width;
    bmp.Height := imgBars.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 9;
    bmp.Canvas.Font.Color := CL_INK;

    mx := Max(FDist[0], Max(FDist[1], FDist[2]));
    if mx < 1 then mx := 1;
    bx := 92; bw := w - 190; bh := 18;
    for k := 0 to 2 do
      begin
        by := 14 + k * 32;
        bmp.Canvas.TextOut(8, by + 2, StratName(k));
        bmp.Canvas.Brush.Style := bsSolid;
        if k = BestStrategy then
          bmp.Canvas.Brush.Color := CL_GOOD
        else if k = FStrat then
          bmp.Canvas.Brush.Color := $0080A0C8
        else
          bmp.Canvas.Brush.Color := $00C8C8C8;
        bmp.Canvas.FillRect(Rect(bx, by, bx + Round(bw * FDist[k] / mx), by + bh));
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Font.Color := CL_INK;
        bmp.Canvas.TextOut(bx + Round(bw * FDist[k] / mx) + 8, by + 2, Format('%.0f m', [FDist[k]]));
      end;
    imgBars.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaPickForm.UpdateKpi;
var
  k: Integer;
begin
  lblPick.Caption := Format('%d 点 / %d 单', [Length(FPicks), 3]);
  lblCur.Caption := Format('%s  %.0f m', [StratName(FStrat), FDist[FStrat]]);
  k := BestStrategy;
  lblBest.Caption := Format('%s  %.0f m', [StratName(k), FDist[k]]);
  lstCmp.Items.BeginUpdate;
  try
    lstCmp.Items.Clear;
    for k := 0 to 2 do
      lstCmp.Items.Add(Format('%-8s %6.0f m   %s',
        [StratName(k), FDist[k], IfThen(k = BestStrategy, '← 最短', '')]));
  finally
    lstCmp.Items.EndUpdate;
  end;
end;

procedure TLayaPickForm.TimerTick(Sender: TObject);
begin
  if FPlaying then
    begin
      FAnimT := FAnimT + 0.14;
      while (FAnimT >= 1) and (FAnimSeg < Length(FPath) - 1) do
        begin
          FAnimT := FAnimT - 1;
          Inc(FAnimSeg);
        end;
      if FAnimSeg >= Length(FPath) - 1 then
        begin
          FPlaying := False;
          DrawMap;
          LogLine('play       : done');
        end
      else
        DrawMap;
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      SetStrategy(BestStrategy, True);
      SaveStatsCsv;
      Close;
    end;
end;

procedure TLayaPickForm.btnSClick(Sender: TObject);
begin
  SetStrategy(0, True);
  LogLine(Format('strategy   : S-shape %.0f m', [FDist[0]]));
end;

procedure TLayaPickForm.btnNNClick(Sender: TObject);
begin
  SetStrategy(1, True);
  LogLine(Format('strategy   : nearest neighbour %.0f m', [FDist[1]]));
end;

procedure TLayaPickForm.btnZoneClick(Sender: TObject);
begin
  SetStrategy(2, True);
  LogLine(Format('strategy   : zone batch %.0f m', [FDist[2]]));
end;

procedure TLayaPickForm.btnPlayClick(Sender: TObject);
begin
  BuildPathPixels;
  FAnimSeg := 0;
  FAnimT := 0;
  FPlaying := True;
  LogLine(Format('play       : %s %.0f m', [StratName(FStrat), FDist[FStrat]]));
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaPickForm.AttachService;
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

procedure TLayaPickForm.AttachWork;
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

procedure TLayaPickForm.AttachDone;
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

procedure TLayaPickForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaPickForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  k: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      k := BestStrategy;
      lblAdvice.Caption := '服务没连上：先点【连接服务】。三条路线都是本机算的，' +
        '本机结论：' + StratName(k) + Format(' %.0f m。', [FDist[k]]);
      Exit;
    end;
  state := Format(
    'Warehouse pick list: %d picks across 3 orders, 7 aisles 8 m apart, 9 bays 4 m apart, ' +
    'depot at aisle 0 bay 0, all routes return to the depot. ' +
    'S-shape sweep %.0f m. Nearest neighbour %.0f m. Zone batching %.0f m. ' +
    'The floor is one cross aisle at bay 4. Which routing strategy should the picker walk?',
    [Length(FPicks), FDist[0], FDist[1], FDist[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the routing strategy that minimises walking distance on this floor. ' +
    'Read the three distances, not the names.');
  LayaChoiceOption(FQuestions.O['policy'], 's', 'S-shape aisle sweep');
  LayaChoiceOption(FQuestions.O['policy'], 'nn', 'Nearest neighbour');
  LayaChoiceOption(FQuestions.O['policy'], 'zone', 'Zone batching');

  LogLine(Format('routes     : S=%.0f NN=%.0f zone=%.0f', [FDist[0], FDist[1], FDist[2]]));
  lblAdvice.Caption := '（laya 正在读三条路线…）';
  TLayaBusy.Show(Self, '正在比较…', '模型读三个距离，给一个候选');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaPickForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaPickForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
  k: Integer;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('policy');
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

  k := BestStrategy;
  if k = 0 then local := 's' else if k = 1 then local := 'nn' else local := 'zone';
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机按最短：' + StratName(k) +
        Format(' %.0f m。', [FDist[k]]);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s（%.0f m，最短）' + sLineBreak +
      '→ 两者一致，就按这条走。',
      [StratName(IfThen(key = 's', 0, IfThen(key = 'nn', 1, 2))), p * 100,
       StratName(k), FDist[k]])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + sLineBreak +
      '本机规则：%s（%.0f m，最短）' + sLineBreak +
      '→ 不吻合（模型只给 %.0f%%）。以最短里程为准：%s。' + sLineBreak +
      '路线长度是尺子量出来的，措辞不改变步数。',
      [StratName(IfThen(key = 's', 0, IfThen(key = 'nn', 1, 2))), p * 100,
       StratName(k), FDist[k], p * 100, StratName(k)]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaPickForm.SaveStatsCsv;
var
  sl: TStringList;
  k: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('picks|%d', [Length(FPicks)]));
    sl.Add(Format('orders|%d', [3]));
    for k := 0 to 2 do
      sl.Add(Format('%s_m|%.1f', [StratName(k), FDist[k]]));
    sl.Add(Format('best|%s', [StratName(BestStrategy)]));
    sl.Add(Format('best_m|%.1f', [FDist[BestStrategy]]));
    sl.Add('local_pick|' + IfThen(BestStrategy = 0, 's', IfThen(BestStrategy = 1, 'nn', 'zone')));
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.
