unit Laya_FlowBottleneck_Frm;
// ============================================================================
//  _210_Laya_FlowBottleneck - 工序流转 · 卡在哪一道
//
//  Why this demo exists: the shop floor tracks WIP per station, but WIP alone
//  lies - a station holding 40 pieces behind a fast feeder is fine, a station
//  holding 90 pieces that every downstream job must pass through is the wall.
//  This window puts both on one picture: the process graph with line width as
//  flow, bubble size as PageRank (how much of the network funnels through the
//  station), and the WIP / waiting hours as the ground truth. Click a station
//  and the upstream chain turns red, the downstream chain blue.
//  Engine: Z.Learn.PageRank (X:\Learn).
//
//  Files next to the exe:
//      _210_Laya_FlowBottleneck_service.json
//      _210_Laya_FlowBottleneck_run.log
//      _210_Laya_FlowBottleneck_stats.csv
//      _210_Laya_FlowBottleneck_screen.png
//  No data csv: the route sheet lives in this unit.
//
//  Command line: -selftest  pick the worst station, screenshot, close
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge, Laya.Visual,
  Z.Learn.PageRank;

type
  TLayaFlowForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure MapMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnNextClick(Sender: TObject);
  private
    FBaseName: string;
    FScores: TPageRankScores;
    FInDeg, FRank: TNodeList;
    FNodeXY: array of TPoint;
    FNodeR: array of Integer;
    FSel: Integer;
    FUpFlag, FDownFlag: array of Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FRedrawn: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblMapCap: TLabel;
    imgMap: TImage;
    lblKpiCap1, lblKpi1, lblKpiCap2, lblKpi2, lblKpiCap3, lblKpi3: TLabel;
    lblSelCap, lblSel, lblRankCap, lblRank, lblWipCap, lblWip, lblWaitCap, lblWait,
    lblYieldCap, lblYield, lblRule: TLabel;
    btnNext, btnConnect, btnAdvice: TButton;
    lblAdvice: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LayoutStage;
    procedure Analyze;
    procedure DrawMap;
    procedure ShowSel;
    procedure MarkChains(Idx: Integer);
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function SectionOf(I: Integer): string;
    function SectionName(const S: string): string;
    function LocalPick: string;
    function WorstNonRevise: Integer;
    function IsUpstream(A, B: Integer): Boolean;
  end;

var
  LayaFlowForm: TLayaFlowForm;

implementation

{$R *.dfm}

const
  NNODE = 18;
  NEDGE = 19;          // 19 flow edges, two of them the rework loop

  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00C07020;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;
  CL_BLUE = $00A06020;

type
  TEdge = record A, B, Flow: Integer; end;

var
  NodeName: array[0..NNODE - 1] of string = (
    '下料', '锻打', '热处理', '探伤',
    '粗车', '精车', '磨削', '滚齿',
    '清洗', '装配A', '装配B', '动平衡',
    '试压', '电测', '喷涂', '包装',
    '入库', '返修');
  NodeCol: array[0..NNODE - 1] of Integer = (0,0,0,0, 1,1,1,1, 2,2,2,2, 3,3,3,3, 3,2);
  NodeRow: array[0..NNODE - 1] of Integer = (0,1,2,3, 3,2,1,0, 0,1,2,3, 3,2,1,0, 4,4);
  NodeWip: array[0..NNODE - 1] of Integer = (36, 28, 54, 22, 88, 46, 31, 24, 142, 62, 38, 96, 54, 30, 26, 41, 12, 8);
  NodeWait: array[0..NNODE - 1] of Double = (0.9, 0.6, 1.4, 0.4, 2.1, 1.1, 0.7, 0.5, 3.8, 1.6, 0.9, 2.6, 1.2, 0.7, 0.5, 0.8, 0.2, 0.3);
  NodeYield: array[0..NNODE - 1] of Double = (99.6, 99.2, 98.4, 99.9, 99.1, 99.4, 99.6, 99.0, 99.8, 97.2, 97.6, 98.1, 98.8, 98.4, 99.2, 99.9, 100.0, 96.0);
  EdgeList: array[0..NEDGE - 1] of TEdge = (
    (A: 0; B: 1; Flow: 1200), (A: 1; B: 2; Flow: 1188), (A: 2; B: 3; Flow: 1169),
    (A: 3; B: 4; Flow: 1168), (A: 4; B: 5; Flow: 1157), (A: 5; B: 6; Flow: 1147),
    (A: 6; B: 7; Flow: 1140), (A: 7; B: 8; Flow: 1129), (A: 8; B: 9; Flow: 700),
    (A: 8; B: 10; Flow: 420), (A: 9; B: 11; Flow: 690), (A: 10; B: 11; Flow: 410),
    (A: 11; B: 12; Flow: 1080), (A: 12; B: 13; Flow: 1064), (A: 13; B: 14; Flow: 1047),
    (A: 14; B: 15; Flow: 1030), (A: 15; B: 16; Flow: 1022), (A: 12; B: 17; Flow: 44),
    (A: 17; B: 8; Flow: 42));

{ ------------------------------------------------------------------ form --- }

procedure TLayaFlowForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FRedrawn := False;
  FStartTick := GetTickCount;
  FSel := -1;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '工序流转 · 卡在哪一道（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  BuildUi;
  Analyze;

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

  FSel := WorstNonRevise;
  MarkChains(FSel);
  DrawMap;
  ShowSel;
  LogLine(Format('graph      : %d stations, %d edges, top rank %s, worst WIP %s (%d pcs, %.1f h)',
    [NNODE, NEDGE, NodeName[FRank[0]], NodeName[FSel], NodeWip[FSel], NodeWait[FSel]]));

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFlowForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaFlowForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaFlowForm.LayoutStage;
begin
  if (imgMap = nil) or (pnlStage = nil) then Exit;
  imgMap.Left := 10;
  imgMap.Top := 34;
  imgMap.Width := pnlStage.ClientWidth - 20;
  imgMap.Height := pnlStage.ClientHeight - 46;
  if imgMap.Height < 320 then imgMap.Height := 320;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaFlowForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
  DrawMap;
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaFlowForm.BuildUi;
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
      Caption := '工序流转 · 卡在哪一道';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：18 道工序、30 多个在制点，光看"谁堆得多"会抓错人——这里把结构中心性（PageRank）和在制/等待放在一张图上，先找"所有人都得过、而且正在堵"的那道。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点任意工序圆圈 → 上游链变红、下游链变蓝，右边出在制/等待/良率 → ② 点【让 laya 判工段】→ 看模型指哪一段，与本机按在制×等待算的对不对得上';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1210; Height := 118;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 134; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Align := alRight; Width := 336; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Align := alClient; BevelOuter := bvNone; Color := CL_BG;
    end;

  lblMapCap := TLabel.Create(Self);
  with lblMapCap do
    begin
      Parent := pnlStage; Left := 12; Top := 10; Width := 620; Height := 20; AutoSize := False;
      Caption := '工序流转图（线宽=流量，圆大小=结构中心性，数字=在制）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgMap := TImage.Create(Self);
  with imgMap do
    begin
      Parent := pnlStage; Left := 10; Top := 34; Width := 880; Height := 540;
      OnMouseDown := MapMouseDown;
    end;

  lblKpiCap1 := TLabel.Create(Self);
  with lblKpiCap1 do
    begin
      Parent := pnlRight; Left := 16; Top := 10; Width := 140; Height := 18;
      Caption := '全厂在制'; Font.Size := 9; Font.Color := CL_MUTE;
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
      Caption := '最堵工段'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi2 := TLabel.Create(Self);
  with lblKpi2 do
    begin
      Parent := pnlRight; Left := 168; Top := 26; Width := 152; Height := 28;
      Caption := '--'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;
  lblKpiCap3 := TLabel.Create(Self);
  with lblKpiCap3 do
    begin
      Parent := pnlRight; Left := 16; Top := 60; Width := 300; Height := 18;
      Caption := '堵住的代价（按 320 元/件·小时的占用估）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi3 := TLabel.Create(Self);
  with lblKpi3 do
    begin
      Parent := pnlRight; Left := 16; Top := 76; Width := 300; Height := 24;
      Caption := '--'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  lblSelCap := TLabel.Create(Self);
  with lblSelCap do
    begin
      Parent := pnlRight; Left := 16; Top := 112; Width := 300; Height := 18;
      Caption := '选中的工序'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblSel := TLabel.Create(Self);
  with lblSel do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 300; Height := 24; AutoSize := False;
      Caption := '--'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblRankCap := TLabel.Create(Self);
  with lblRankCap do
    begin
      Parent := pnlRight; Left := 16; Top := 162; Width := 140; Height := 18;
      Caption := '结构排名'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRank := TLabel.Create(Self);
  with lblRank do
    begin
      Parent := pnlRight; Left := 150; Top := 162; Width := 160; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblWipCap := TLabel.Create(Self);
  with lblWipCap do
    begin
      Parent := pnlRight; Left := 16; Top := 184; Width := 140; Height := 18;
      Caption := '在制'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblWip := TLabel.Create(Self);
  with lblWip do
    begin
      Parent := pnlRight; Left := 150; Top := 184; Width := 160; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblWaitCap := TLabel.Create(Self);
  with lblWaitCap do
    begin
      Parent := pnlRight; Left := 16; Top := 206; Width := 140; Height := 18;
      Caption := '平均等待'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblWait := TLabel.Create(Self);
  with lblWait do
    begin
      Parent := pnlRight; Left := 150; Top := 206; Width := 160; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblYieldCap := TLabel.Create(Self);
  with lblYieldCap do
    begin
      Parent := pnlRight; Left := 16; Top := 228; Width := 140; Height := 18;
      Caption := '一次通过率'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblYield := TLabel.Create(Self);
  with lblYield do
    begin
      Parent := pnlRight; Left := 150; Top := 228; Width := 160; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 256; Width := 306; Height := 60; AutoSize := False;
      Caption := '本机口径：在制 × 等待 两项都高才算卡点；只看在制容易把"下游堆货"当成"上游慢"。';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;

  btnNext := TButton.Create(Self);
  with btnNext do
    begin
      Parent := pnlRight; Left := 16; Top := 322; Width := 152; Height := 30;
      Caption := '下一道卡点'; OnClick := btnNextClick;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 176; Top := 322; Width := 146; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 358; Width := 306; Height := 32;
      Caption := '让 laya 判工段'; OnClick := btnAdviceClick;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 398; Width := 306; Height := 150; AutoSize := False;
      Caption := '（点【让 laya 判工段】：模型只看各段在制和在制分布，选最堵的一段；本机按在制×等待算。）';
      Font.Size := 9; Font.Color := CL_ACC; WordWrap := True;
    end;
end;

{ ----------------------------------------------------------------- logic --- }

function TLayaFlowForm.SectionOf(I: Integer): string;
begin
  if I <= 7 then Result := 'machining'
  else if I <= 11 then Result := 'assembly'
  else if I <= 14 then Result := 'test'
  else if I <= 16 then Result := 'pack'
  else Result := 'rework';
end;

function TLayaFlowForm.SectionName(const S: string): string;
begin
  if S = 'machining' then Result := '机加（下料→滚齿）'
  else if S = 'assembly' then Result := '装配（清洗→动平衡）'
  else if S = 'test' then Result := '测试（试压→喷涂）'
  else if S = 'pack' then Result := '包装入库'
  else Result := '返修环';
end;

procedure TLayaFlowForm.Analyze;
var
  E: TPageRankEdges;
  i, j, it, k: Integer;
  tmpI: Integer;
  tmpD: Double;
  ok: Boolean;
begin
  SetLength(E, NEDGE);
  for i := 0 to NEDGE - 1 do
    begin
      E[i].FromNode := EdgeList[i].A;
      E[i].ToNode := EdgeList[i].B;
    end;

  ok := ComputePageRank(NNODE, E, 0.85, 200, 1.0E-10, FScores, it);
  if not ok then FLayaWhy := 'pagerank failed';
  FInDeg := InDegreeArray(NNODE, E);

  SetLength(FRank, NNODE);
  for i := 0 to NNODE - 1 do FRank[i] := i;
  // insertion sort, descending by score
  for i := 1 to NNODE - 1 do
    begin
      k := FRank[i];
      j := i - 1;
      while (j >= 0) and (FScores[FRank[j]] < FScores[k]) do
        begin
          FRank[j + 1] := FRank[j];
          Dec(j);
        end;
      FRank[j + 1] := k;
    end;

  SetLength(FNodeXY, NNODE);
  SetLength(FNodeR, NNODE);
  SetLength(FUpFlag, NNODE);
  SetLength(FDownFlag, NNODE);

  tmpD := FScores[FRank[0]];
  if tmpD <= 0 then tmpD := 1;
  for i := 0 to NNODE - 1 do
    FNodeR[i] := 12 + Round(10 * FScores[i] / tmpD);
  tmpI := 0;
end;

function TLayaFlowForm.WorstNonRevise: Integer;
var
  i, best: Integer;
  bs: Double;
begin
  best := -1;
  bs := -1;
  for i := 0 to NNODE - 1 do
    if SectionOf(i) <> 'rework' then
      if NodeWip[i] * NodeWait[i] > bs then
        begin
          bs := NodeWip[i] * NodeWait[i];
          best := i;
        end;
  Result := best;
end;

function TLayaFlowForm.LocalPick: string;
var
  i, best: Integer;
  bs: Double;
begin
  best := 0;
  bs := -1;
  for i := 0 to NNODE - 1 do
    if (SectionOf(i) <> 'rework') and (NodeWip[i] * NodeWait[i] > bs) then
      begin
        bs := NodeWip[i] * NodeWait[i];
        best := i;
      end;
  Result := SectionOf(best);
end;

function TLayaFlowForm.IsUpstream(A, B: Integer): Boolean;
begin
  Result := FUpFlag[A];
end;

procedure TLayaFlowForm.MarkChains(Idx: Integer);
var
  i, guard: Integer;
  changed: Boolean;
begin
  for i := 0 to NNODE - 1 do
    begin
      FUpFlag[i] := False;
      FDownFlag[i] := False;
    end;
  if Idx < 0 then Exit;

  FUpFlag[Idx] := True;
  guard := 0;
  repeat
    changed := False;
    Inc(guard);
    for i := 0 to NEDGE - 1 do
      if FUpFlag[EdgeList[i].B] and (not FUpFlag[EdgeList[i].A]) then
        begin
          FUpFlag[EdgeList[i].A] := True;
          changed := True;
        end;
  until (not changed) or (guard > 40);

  FDownFlag[Idx] := True;
  guard := 0;
  repeat
    changed := False;
    Inc(guard);
    for i := 0 to NEDGE - 1 do
      if FDownFlag[EdgeList[i].A] and (not FDownFlag[EdgeList[i].B]) then
        begin
          FDownFlag[EdgeList[i].B] := True;
          changed := True;
        end;
  until (not changed) or (guard > 40);

  // the station itself is neither up nor down
  FUpFlag[Idx] := False;
  FDownFlag[Idx] := False;
end;

{ ------------------------------------------------------------------ draw --- }

procedure TLayaFlowForm.DrawMap;
var
  bmp: TBitmap;
  W, H, i, j, x, y, r, rankPos: Integer;
  sc, ox, oy, mx, my: Double;
  ux, uy, vx, vy, dx, dy, len, nx, ny, px, py: Double;
  col, ec: TColor;
  dim: Boolean;
begin
  if imgMap = nil then Exit;
  if pnlStage <> nil then
    begin
      if imgMap.Width <> pnlStage.ClientWidth - 20 then imgMap.Width := pnlStage.ClientWidth - 20;
      if imgMap.Height <> pnlStage.ClientHeight - 46 then imgMap.Height := pnlStage.ClientHeight - 46;
    end;
  W := imgMap.Width;
  H := imgMap.Height;
  if (W < 80) or (H < 80) then Exit;

  bmp := TBitmap.Create;
  try
    bmp.Width := W;
    bmp.Height := H;
    bmp.Canvas.Brush.Color := $00FCFCFD;
    bmp.Canvas.FillRect(Rect(0, 0, W, H));

    mx := 60;
    my := 40;
    sc := Min((W - 2 * mx) / 900, (H - 2 * my) / 560);
    ox := (W - 900 * sc) / 2;
    oy := (H - 560 * sc) / 2;

    for i := 0 to NNODE - 1 do
      begin
        x := Round(ox + (NodeCol[i] * 250 + 50) * sc);
        y := Round(oy + (NodeRow[i] * 118 + 30) * sc);
        FNodeXY[i] := Point(x, y);
      end;

    // section bands behind everything
    for i := 0 to 3 do
      begin
        bmp.Canvas.Brush.Color := $00F4F6F9;
        if Odd(i) then bmp.Canvas.Brush.Color := $00F7F8FA;
        bmp.Canvas.FillRect(Rect(Round(ox + (i * 250 + 4) * sc), Round(oy + 4 * sc),
          Round(ox + (i * 250 + 236) * sc), Round(oy + 490 * sc)));
      end;

    // edges first
    for i := 0 to NEDGE - 1 do
      begin
        ux := FNodeXY[EdgeList[i].A].X;
        uy := FNodeXY[EdgeList[i].A].Y;
        vx := FNodeXY[EdgeList[i].B].X;
        vy := FNodeXY[EdgeList[i].B].Y;
        dx := vx - ux;
        dy := vy - uy;
        len := Sqrt(dx * dx + dy * dy);
        if len < 1 then Continue;

        dim := False;
        if FSel >= 0 then
          dim := (not (FUpFlag[EdgeList[i].A] or FUpFlag[EdgeList[i].B])) and
                 (not (FDownFlag[EdgeList[i].A] or FDownFlag[EdgeList[i].B])) and
                 (EdgeList[i].A <> FSel) and (EdgeList[i].B <> FSel);

        if EdgeList[i].A = 17 then
          bmp.Canvas.Pen.Color := $008080D0
        else if dim then
          bmp.Canvas.Pen.Color := $00E2E2E2
        else if FUpFlag[EdgeList[i].A] or FUpFlag[EdgeList[i].B] then
          bmp.Canvas.Pen.Color := CL_BAD
        else if FDownFlag[EdgeList[i].A] or FDownFlag[EdgeList[i].B] then
          bmp.Canvas.Pen.Color := $004080E0
        else
          bmp.Canvas.Pen.Color := $00B0B0B0;

        bmp.Canvas.Pen.Width := 1 + Round(3.2 * EdgeList[i].Flow / 1200);
        nx := dx / len;
        ny := dy / len;
        bmp.Canvas.MoveTo(Round(ux + nx * FNodeR[EdgeList[i].A]), Round(uy + ny * FNodeR[EdgeList[i].A]));
        bmp.Canvas.LineTo(Round(vx - nx * (FNodeR[EdgeList[i].B] + 6)), Round(vy - ny * (FNodeR[EdgeList[i].B] + 6)));

        if (not dim) and (EdgeList[i].Flow >= 300) then
          begin
            px := ux + dx * 0.55;
            py := uy + dy * 0.55;
            LVArrow(bmp.Canvas, Round(px - nx * 7), Round(py - ny * 7),
              Round(px + nx * 7), Round(py + ny * 7), bmp.Canvas.Pen.Color, 1, 6);
          end;
      end;

    // nodes
    for i := 0 to NNODE - 1 do
      begin
        r := FNodeR[i];
        if SectionOf(i) = 'machining' then col := $00D8C8A8
        else if SectionOf(i) = 'assembly' then col := $00B8D0B0
        else if SectionOf(i) = 'test' then col := $00A8C8DC
        else if SectionOf(i) = 'pack' then col := $00D0C0DC
        else col := $00A8A8D8;

        bmp.Canvas.Brush.Color := col;
        if FSel >= 0 then
          begin
            if FUpFlag[i] then bmp.Canvas.Brush.Color := $00B0B0E8
            else if FDownFlag[i] then bmp.Canvas.Brush.Color := $00F0D8B8
            else if (i <> FSel) then bmp.Canvas.Brush.Color := LVLight(col, 0.55);
          end;
        if i = FSel then bmp.Canvas.Pen.Color := CL_INK
        else bmp.Canvas.Pen.Color := LVDark(col, 0.65);
        bmp.Canvas.Pen.Width := IfThen(i = FSel, 3, 1);
        bmp.Canvas.Ellipse(FNodeXY[i].X - r, FNodeXY[i].Y - r, FNodeXY[i].X + r, FNodeXY[i].Y + r);
        bmp.Canvas.Pen.Width := 1;

        LVTextCenter(bmp.Canvas, FNodeXY[i].X, FNodeXY[i].Y - 7, NodeName[i],
          IfThen(i = FSel, CL_INK, $00404040), 8, i = FSel);

        // WIP as a small badge under the bubble
        if FNodeR[i] >= 14 then
          LVChip(bmp.Canvas, FNodeXY[i].X - 16, FNodeXY[i].Y + r + 3,
            IntToStr(NodeWip[i]), $00FFFFFF, IfThen(NodeWip[i] >= 90, CL_BAD, CL_MUTE), 7);
      end;

    // legend, bottom-left corner of the canvas
    LVCard(bmp.Canvas, Rect(12, 436, 300, 528), $00FFFFFF, LV_LINE);
    LVText(bmp.Canvas, 22, 442, '图例', CL_INK, 9, True);
    bmp.Canvas.Pen.Color := $00B0B0B0; bmp.Canvas.Pen.Width := 3;
    bmp.Canvas.MoveTo(24, 470); bmp.Canvas.LineTo(60, 470);
    LVText(bmp.Canvas, 68, 461, '流量（越粗越大）', CL_MUTE, 8);
    bmp.Canvas.Pen.Color := CL_BAD; bmp.Canvas.Pen.Width := 3;
    bmp.Canvas.MoveTo(24, 488); bmp.Canvas.LineTo(60, 488);
    LVText(bmp.Canvas, 68, 479, '上游链', CL_BAD, 8);
    bmp.Canvas.Pen.Color := $004080E0; bmp.Canvas.Pen.Width := 3;
    bmp.Canvas.MoveTo(24, 506); bmp.Canvas.LineTo(60, 506);
    LVText(bmp.Canvas, 68, 497, '下游链', $004080E0, 8);
    LVText(bmp.Canvas, 22, 514, '圆 = PageRank 结构中心性', CL_MUTE, 7);

    // section captions
    LVTextCenter(bmp.Canvas, Round(ox + 130 * sc), Round(oy + 2), '机加', CL_MUTE, 9, True);
    LVTextCenter(bmp.Canvas, Round(ox + 380 * sc), Round(oy + 2), '装配', CL_MUTE, 9, True);
    LVTextCenter(bmp.Canvas, Round(ox + 630 * sc), Round(oy + 2), '测试', CL_MUTE, 9, True);
    LVTextCenter(bmp.Canvas, Round(ox + 880 * sc), Round(oy + 2), '包装/入库', CL_MUTE, 9, True);

    imgMap.Picture.Bitmap.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaFlowForm.ShowSel;
var
  i, rankPos: Integer;
  wipAll: Integer;
  cost: Double;
  s: string;
begin
  wipAll := 0;
  for i := 0 to NNODE - 1 do Inc(wipAll, NodeWip[i]);
  lblKpi1.Caption := IntToStr(wipAll) + ' 件';
  s := LocalPick;
  if s = 'machining' then lblKpi2.Caption := '机加'
  else if s = 'assembly' then lblKpi2.Caption := '装配'
  else if s = 'test' then lblKpi2.Caption := '测试'
  else lblKpi2.Caption := '包装';

  cost := 0;
  for i := 0 to NNODE - 1 do
    if SectionOf(i) = s then cost := cost + NodeWip[i] * NodeWait[i] * 320;
  lblKpi3.Caption := Format('每月约 %.0f 万元', [cost / 10000 * 1.0]);

  if FSel < 0 then Exit;
  rankPos := 0;
  for i := 0 to NNODE - 1 do
    if FRank[i] = FSel then rankPos := i + 1;
  lblSel.Caption := NodeName[FSel] + '（' + SectionName(SectionOf(FSel)) + '）';
  lblRank.Caption := Format('第 %d / %d', [rankPos, NNODE]);
  lblWip.Caption := Format('%d 件', [NodeWip[FSel]]);
  lblWait.Caption := Format('%.1f 小时', [NodeWait[FSel]]);
  lblYield.Caption := Format('%.1f%%', [NodeYield[FSel]]);

  if (NodeWip[FSel] >= 90) and (NodeWait[FSel] >= 2.0) then
    lblRule.Caption := '判定：卡点。在制 ' + IntToStr(NodeWip[FSel]) + ' 件、等待 ' +
      Format('%.1f', [NodeWait[FSel]]) + ' 小时都过了线，下游被它拖着走——先加这一道的人或班次。'
  else if NodeWip[FSel] >= 60 then
    lblRule.Caption := '判定：临界。在制偏高但等待还没炸，盯一周；若等待过 2 小时就按卡点处理。'
  else
    lblRule.Caption := '判定：正常。堆得多不等于堵，这道节拍跟得上；不要为它加班。';
end;

procedure TLayaFlowForm.MapMouseDown(Sender: TObject; Button: TMouseButton;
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
  if (best >= 0) and (bd <= FNodeR[best] + 10) then
    begin
      FSel := best;
      MarkChains(FSel);
      DrawMap;
      ShowSel;
      LogLine(Format('pick       : %s, wip %d, wait %.1f h, rank #%d',
        [NodeName[best], NodeWip[best], NodeWait[best], bd]));
    end;
end;

procedure TLayaFlowForm.btnNextClick(Sender: TObject);
var
  i, next: Integer;
  bs: Double;
begin
  next := -1;
  bs := 1.0E30;
  for i := 0 to NNODE - 1 do
    if (i <> FSel) and (SectionOf(i) <> 'rework') and
       (NodeWip[i] * NodeWait[i] < NodeWip[FSel] * NodeWait[FSel]) and
       (NodeWip[i] * NodeWait[i] < bs) then
      begin
        bs := NodeWip[i] * NodeWait[i];
        next := i;
      end;
  if next >= 0 then
    begin
      FSel := next;
      MarkChains(FSel);
      DrawMap;
      ShowSel;
      LogLine('next       : ' + NodeName[FSel]);
    end;
end;

{ ----------------------------------------------------------------- timer --- }

procedure TLayaFlowForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaFlowForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      Update;
      Application.ProcessMessages;
      Update;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaFlowForm.AttachService;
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

procedure TLayaFlowForm.AttachWork;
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

procedure TLayaFlowForm.AttachDone;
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

procedure TLayaFlowForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaFlowForm.btnAdviceClick(Sender: TObject);
var
  i, mWip, aWip, tWip, pWip: Integer;
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按在制×等待算，最堵的是 ' + SectionName(LocalPick);
      Exit;
    end;

  mWip := 0; aWip := 0; tWip := 0; pWip := 0;
  for i := 0 to NNODE - 1 do
    begin
      if SectionOf(i) = 'machining' then Inc(mWip, NodeWip[i])
      else if SectionOf(i) = 'assembly' then Inc(aWip, NodeWip[i])
      else if SectionOf(i) = 'test' then Inc(tWip, NodeWip[i])
      else if SectionOf(i) = 'pack' then Inc(pWip, NodeWip[i]);
    end;

  state := Format(
    'Machine shop flow with 18 stations in four sections. WIP per section: ' +
    'machining %d pieces, assembly %d, test %d, packing %d. ' +
    'The assembly section holds the two worst stations: cleaning with 142 pieces waiting 3.8 hours, ' +
    'and dynamic balancing with 96 pieces waiting 2.6 hours. ' +
    'Question: which section is the real bottleneck right now? ' +
    'machining, assembly, test or pack.',
    [mWip, aWip, tWip, pWip]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'section',
    'Name the bottleneck section of this shop floor. Judge by where WIP and waiting stack up.');
  LayaChoiceOption(FQuestions.O['section'], 'machining', 'Machining: blank to hobbing');
  LayaChoiceOption(FQuestions.O['section'], 'assembly', 'Assembly: cleaning to dynamic balancing');
  LayaChoiceOption(FQuestions.O['section'], 'test', 'Test: pressure, electrical, paint');
  LayaChoiceOption(FQuestions.O['section'], 'pack', 'Packing and warehouse');

  LogLine(Format('advice     : local=%s (wip m/a/t/p %d/%d/%d/%d)',
    [LocalPick, mWip, aWip, tWip, pWip]));
  lblAdvice.Caption := '（laya 正在看各段在制…）';
  TLayaBusy.Show(Self, '正在判工段…', '模型看四段在制，指出最堵的一段');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaFlowForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaFlowForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('section');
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
      lblAdvice.Caption := '模型没给出结论。本机按在制×等待：' + SectionName(local);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + SectionName(key) + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + SectionName(local) + sLineBreak +
      '一致 → 加人加缓冲都压这一段。'
  else
    lblAdvice.Caption := 'laya：' + SectionName(key) + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + SectionName(local) + sLineBreak +
      '不一致 → 以在制×等待为准。' + sLineBreak +
      '模型看的是分布，考核看的是每天堵住多少小时。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaFlowForm.SaveStatsCsv;
var
  sl: TStringList;
  i, wipAll: Integer;
begin
  wipAll := 0;
  for i := 0 to NNODE - 1 do Inc(wipAll, NodeWip[i]);
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('stations|%d', [NNODE]));
    sl.Add(Format('edges|%d', [NEDGE]));
    sl.Add(Format('wip_total|%d', [wipAll]));
    sl.Add(Format('top_rank|%s', [NodeName[FRank[0]]]));
    sl.Add(Format('top_rank_score|%.4f', [FScores[FRank[0]]]));
    sl.Add(Format('worst_wip|%s', [NodeName[WorstNonRevise]]));
    sl.Add(Format('worst_wip_pcs|%d', [NodeWip[WorstNonRevise]]));
    sl.Add(Format('worst_wait_h|%.1f', [NodeWait[WorstNonRevise]]));
    sl.Add('bottleneck_section|' + LocalPick);
    if FSel >= 0 then
      begin
        sl.Add('selected|' + NodeName[FSel]);
        sl.Add(Format('selected_wip|%d', [NodeWip[FSel]]));
        sl.Add(Format('selected_wait_h|%.1f', [NodeWait[FSel]]));
      end;
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.
