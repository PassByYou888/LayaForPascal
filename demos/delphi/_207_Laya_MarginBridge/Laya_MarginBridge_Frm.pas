unit Laya_MarginBridge_Frm;
// ============================================================================
//  _207_Laya_MarginBridge - 毛利率桥 · 归因树（VCL）
//
//  Why this demo exists: the monthly review always starts with one sentence -
//  "毛利掉了三个点" - and then the room argues about whose fault it is.
//  This window answers it with two things on one screen: a tree that splits
//  the drop into five directions and then into line items, and a bridge chart
//  that walks from last quarter's margin to this quarter's, bar by bar.
//  Click a node, the bridge dims everything else and tells you what that node
//  is worth. laya reads the same splits and names a culprit; the local rule
//  ranks by points, not by eloquence.
//
//  Files next to the exe:
//      _207_Laya_MarginBridge_service.json
//      _207_Laya_MarginBridge_data.csv   id|parent|level|name|delta|note
//      _207_Laya_MarginBridge_run.log
//      _207_Laya_MarginBridge_stats.csv
//      _207_Laya_MarginBridge_screen.png
//
//  Command line: -selftest  select the biggest drag, screenshot, close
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
  TBridgeItem = record
    Id, Parent, Name, Note: string;
    Level: Integer;
    Delta: Double;
  end;

  TLayaMarginForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure TreeChanged(Sender: TObject; Node: TTreeNode);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FItems: array of TBridgeItem;
    FCurs: Integer;
    FBase, FNow: Double;
    FMaxDrag, FMaxLift: Double;
    FMaxDragIdx, FMaxLiftIdx: Integer;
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
    pnlHeader, pnlLeft, pnlMid, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblTreeCap, lblBridgeCap, lblFoot: TLabel;
    tvSplit: TTreeView;
    imgBridge: TImage;
    lblKpiCap1, lblKpi1, lblKpiCap2, lblKpi2, lblKpiCap3, lblKpi3: TLabel;
    lblNodeCap, lblNode, lblDeltaCap, lblDelta, lblShareCap, lblShare, lblRankCap, lblRank, lblRuleCap, lblRule: TLabel;
    btnConnect, btnAdvice: TButton;
    lblAdvice: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LoadData;
    procedure BuildTree;
    procedure Recalc;
    procedure DrawBridge;
    procedure UpdateKpi;
    procedure ShowNode;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function IndexOfId(const AId: string): Integer;
    function BranchOf(i: Integer): Integer;
    function BranchDelta(b: Integer): Double;
    function BranchName(b: Integer): string;
    function TotalDrag: Double;
    function LocalCulprit: string;
    function LocalCulpritText: string;
    function VerdictText(const A: string): string;
  end;

var
  LayaMarginForm: TLayaMarginForm;

implementation

{$R *.dfm}

const
  Y_MAX = 26.0;
  CL_BG = $00F7F7F7;
  CL_INK = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_ACC = $00B05A00;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;
  CL_WARN = $003070E8;
  CL_DIM = $00D8D8D8;

{ ------------------------------------------------------------------ form --- }

procedure TLayaMarginForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FCurs := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '毛利率桥 · 归因树（VCL）';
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
  Recalc;
  BuildTree;

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_(Format('data       : %d nodes', [Length(FItems)]));

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;

  DrawBridge;
  UpdateKpi;
  ShowNode;
  LogLine(Format('bridge     : %.1f%% -> %.1f%%, delta %.2f pt, worst %s %.2f pt',
    [FBase, FNow, FNow - FBase, FItems[FMaxDragIdx].Name, FItems[FMaxDragIdx].Delta]));
end;

procedure TLayaMarginForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaMarginForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaMarginForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  if (imgBridge <> nil) and (pnlMid <> nil) then
    begin
      imgBridge.Left := 8;
      imgBridge.Top := 32;
      imgBridge.Width := pnlMid.ClientWidth - 16;
      imgBridge.Height := pnlMid.ClientHeight - 130;
      if imgBridge.Height < 240 then imgBridge.Height := 240;
      if lblFoot <> nil then
        begin
          lblFoot.Width := imgBridge.Width - 4;
          lblFoot.Top := imgBridge.Top + imgBridge.Height + 6;
        end;
    end;
  DrawBridge;
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaMarginForm.BuildUi;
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
      Caption := '毛利率桥 · 谁把三个点拿走了';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 42; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：月度会上一句"毛利掉了三个点"就够吵一下午。左边树把跌幅拆到明细，右边的桥从 22.4% 走到 19.2%，每一格都是一个人。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 66; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点左边任一节点 → 桥图只亮这一支、右边出金额与排名 → ② 点【让 laya 判主因】，看模型点谁、本机按点数点谁';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1210; Height := 96;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 112; Width := 1200; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlLeft := TPanel.Create(Self);
  with pnlLeft do
    begin
      Parent := Self; Align := alLeft; Width := 336; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Align := alRight; Width := 330; BevelOuter := bvNone; Color := CL_BG;
    end;
  pnlMid := TPanel.Create(Self);
  with pnlMid do
    begin
      Parent := Self; Align := alClient; BevelOuter := bvNone; Color := CL_BG;
    end;

  lblTreeCap := TLabel.Create(Self);
  with lblTreeCap do
    begin
      Parent := pnlLeft; Left := 12; Top := 10; Width := 300; Height := 18; AutoSize := False;
      Caption := '归因树（跌幅 -3.20 pt）'; Font.Size := 9; Font.Color := CL_INK; Font.Style := [fsBold];
    end;
  tvSplit := TTreeView.Create(Self);
  with tvSplit do
    begin
      Parent := pnlLeft; Left := 8; Top := 32; Width := 320; Height := 560;
      Anchors := [akLeft, akTop, akBottom];
      ReadOnly := True; RowSelect := True; HideSelection := False;
      BorderStyle := bsSingle; Font.Size := 10;
      OnChange := TreeChanged;
    end;

  lblBridgeCap := TLabel.Create(Self);
  with lblBridgeCap do
    begin
      Parent := pnlMid; Left := 10; Top := 10; Width := 540; Height := 18; AutoSize := False;
      Caption := '毛利桥（单位：百分点）'; Font.Size := 9; Font.Color := CL_INK; Font.Style := [fsBold];
    end;
  imgBridge := TImage.Create(Self);
  with imgBridge do
    begin
      Parent := pnlMid; Left := 8; Top := 32; Width := 552; Height := 420;
      Anchors := [akLeft, akTop, akRight];
    end;
  lblFoot := TLabel.Create(Self);
  with lblFoot do
    begin
      Parent := pnlMid; Left := 10; Top := 460; Width := 540; Height := 90; AutoSize := False;
      Anchors := [akLeft, akTop, akRight];
      Caption := '';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;

  lblKpiCap1 := TLabel.Create(Self);
  with lblKpiCap1 do
    begin
      Parent := pnlRight; Left := 16; Top := 10; Width := 140; Height := 18;
      Caption := '本期毛利率'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi1 := TLabel.Create(Self);
  with lblKpi1 do
    begin
      Parent := pnlRight; Left := 16; Top := 26; Width := 140; Height := 30;
      Caption := '--'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblKpiCap2 := TLabel.Create(Self);
  with lblKpiCap2 do
    begin
      Parent := pnlRight; Left := 168; Top := 10; Width := 140; Height := 18;
      Caption := '同比变动'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi2 := TLabel.Create(Self);
  with lblKpi2 do
    begin
      Parent := pnlRight; Left := 168; Top := 26; Width := 140; Height := 30;
      Caption := '--'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;
  lblKpiCap3 := TLabel.Create(Self);
  with lblKpiCap3 do
    begin
      Parent := pnlRight; Left := 16; Top := 62; Width := 300; Height := 18;
      Caption := '最大拖累'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi3 := TLabel.Create(Self);
  with lblKpi3 do
    begin
      Parent := pnlRight; Left := 16; Top := 78; Width := 300; Height := 26;
      Caption := '--'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_WARN;
    end;

  lblNodeCap := TLabel.Create(Self);
  with lblNodeCap do
    begin
      Parent := pnlRight; Left := 16; Top := 118; Width := 300; Height := 18;
      Caption := '当前选中'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblNode := TLabel.Create(Self);
  with lblNode do
    begin
      Parent := pnlRight; Left := 16; Top := 136; Width := 300; Height := 22; AutoSize := False;
      Caption := '--'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblDeltaCap := TLabel.Create(Self);
  with lblDeltaCap do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 140; Height := 18;
      Caption := '对毛利率影响'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblDelta := TLabel.Create(Self);
  with lblDelta do
    begin
      Parent := pnlRight; Left := 168; Top := 162; Width := 150; Height := 24;
      Caption := '--'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblShareCap := TLabel.Create(Self);
  with lblShareCap do
    begin
      Parent := pnlRight; Left := 16; Top := 196; Width := 140; Height := 18;
      Caption := '占总变动'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblShare := TLabel.Create(Self);
  with lblShare do
    begin
      Parent := pnlRight; Left := 168; Top := 192; Width := 150; Height := 24;
      Caption := '--'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblRankCap := TLabel.Create(Self);
  with lblRankCap do
    begin
      Parent := pnlRight; Left := 16; Top := 222; Width := 300; Height := 18;
      Caption := '在同类里的排名'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRank := TLabel.Create(Self);
  with lblRank do
    begin
      Parent := pnlRight; Left := 16; Top := 240; Width := 300; Height := 36; AutoSize := False;
      Caption := '--'; Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
  lblRuleCap := TLabel.Create(Self);
  with lblRuleCap do
    begin
      Parent := pnlRight; Left := 16; Top := 266; Width := 300; Height := 18;
      Caption := '本机口径（按点数，不按嗓门）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 284; Width := 300; Height := 68; AutoSize := False;
      Caption := '--'; Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 362; Width := 136; Height := 32;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 160; Top := 362; Width := 160; Height := 32;
      Caption := '让 laya 判主因'; OnClick := btnAdviceClick;
    end;
  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 404; Width := 300; Height := 176; AutoSize := False;
      Caption := '（点【让 laya 判主因】：模型从五支里点一支，本机按点数定论）';
      Font.Size := 9; Font.Color := CL_INK; WordWrap := True;
    end;
end;

{ ------------------------------------------------------------------ data --- }

procedure TLayaMarginForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TArray<string>;
begin
  SetLength(FItems, 0);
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
        if Length(f) < 6 then Continue;
        if SameText(Trim(f[0]), 'id') then Continue;
        SetLength(FItems, Length(FItems) + 1);
        with FItems[High(FItems)] do
          begin
            Id := Trim(f[0]);
            Parent := Trim(f[1]);
            Level := StrToIntDef(Trim(f[2]), 1);
            Name := Trim(f[3]);
            Delta := StrToFloatDef(StringReplace(Trim(f[4]), ',', '.', []), 0);
            Note := Trim(f[5]);
          end;
      end;
  finally
    sl.Free;
  end;
end;

function TLayaMarginForm.IndexOfId(const AId: string): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(FItems) do
    if SameText(FItems[i].Id, AId) then Exit(i);
end;

function TLayaMarginForm.BranchOf(i: Integer): Integer;
var
  p: Integer;
begin
  Result := -1;
  if (i < 0) or (i > High(FItems)) then Exit;
  if FItems[i].Level <= 0 then Exit;      // the root owns the whole bridge
  if FItems[i].Level = 1 then Exit(i);
  p := IndexOfId(FItems[i].Parent);
  Result := p;
end;

function TLayaMarginForm.BranchDelta(b: Integer): Double;
var
  i: Integer;
begin
  Result := 0;
  if (b < 0) or (b > High(FItems)) then Exit;
  if FItems[b].Level <= 1 then
    begin
      for i := 0 to High(FItems) do
        if (FItems[i].Level = 2) and SameText(FItems[i].Parent, FItems[b].Id) then
          Result := Result + FItems[i].Delta;
    end;
end;

function TLayaMarginForm.BranchName(b: Integer): string;
begin
  if (b >= 0) and (b <= High(FItems)) then Result := FItems[b].Name else Result := '';
end;

function TLayaMarginForm.TotalDrag: Double;
begin
  Result := FNow - FBase;
end;

procedure TLayaMarginForm.Recalc;
var
  i: Integer;
begin
  FBase := 22.4;
  FNow := FBase;
  for i := 0 to High(FItems) do
    if FItems[i].Level = 1 then FNow := FNow + FItems[i].Delta;

  FMaxDrag := 0; FMaxDragIdx := 0; FMaxLift := 0; FMaxLiftIdx := 0;
  for i := 0 to High(FItems) do
    begin
      if FItems[i].Level <> 2 then Continue;
      if FItems[i].Delta < FMaxDrag then
        begin
          FMaxDrag := FItems[i].Delta; FMaxDragIdx := i;
        end;
      if FItems[i].Delta > FMaxLift then
        begin
          FMaxLift := FItems[i].Delta; FMaxLiftIdx := i;
        end;
    end;
end;

procedure TLayaMarginForm.BuildTree;
var
  i, j: Integer;
  root, br, nd: TTreeNode;
begin
  tvSplit.Items.BeginUpdate;
  try
    tvSplit.Items.Clear;
    root := tvSplit.Items.Add(nil, Format('毛利率 %.1f%% → %.1f%%（%.2f pt）', [FBase, FNow, FNow - FBase]));
    root.Data := Pointer(NativeInt(0));
    for i := 0 to High(FItems) do
      begin
        if FItems[i].Level <> 1 then Continue;
        br := tvSplit.Items.AddChild(root, Format('%s  %+.2f pt', [FItems[i].Name, FItems[i].Delta]));
        br.Data := Pointer(NativeInt(i));
        for j := 0 to High(FItems) do
          if (FItems[j].Level = 2) and SameText(FItems[j].Parent, FItems[i].Id) then
            with tvSplit.Items.AddChild(br, Format('%s  %+.2f pt', [FItems[j].Name, FItems[j].Delta])) do
              Data := Pointer(NativeInt(j));
      end;
    root.Expand(False);
  finally
    tvSplit.Items.EndUpdate;
  end;
  FCurs := 0;
  tvSplit.Selected := tvSplit.Items[0];
end;

{ ---------------------------------------------------------------- bridge --- }

procedure TLayaMarginForm.DrawBridge;
var
  bmp: TBitmap;
  w, h, x0, pw, ph, i, n, bw, gap, bx, yt, yb: Integer;
  names: array[0..6] of string;
  vals, st, en: array[0..6] of Double;
  cum: Double;
  sel, br: Integer;

  function YOf(v: Double): Integer;
  begin
    Result := 22 + ph - Round(v / Y_MAX * ph);
  end;

begin
  if (imgBridge = nil) or (imgBridge.Width < 160) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgBridge.Width;
    bmp.Height := imgBridge.Height;
    w := bmp.Width; h := bmp.Height;
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));

    br := BranchOf(FCurs);
    sel := FCurs;

    // ---- series: base, five branches, landing
    n := 0;
    names[n] := '基期'; vals[n] := FBase; Inc(n);
    for i := 0 to High(FItems) do
      if FItems[i].Level = 1 then
        begin
          names[n] := Copy(FItems[i].Name, 1, 4);
          vals[n] := FItems[i].Delta;
          Inc(n);
        end;
    names[n] := '本期'; vals[n] := FNow; Inc(n);

    x0 := 52; pw := w - 76; ph := h - 92;
    if pw < 200 then Exit;

    // ---- grid
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    for i := 0 to 5 do
      begin
        yt := YOf(i * 5);
        bmp.Canvas.Pen.Color := IfThen(i = 0, CL_AXIS, $00ECECEC);
        bmp.Canvas.MoveTo(x0, yt); bmp.Canvas.LineTo(x0 + pw, yt);
        bmp.Canvas.Font.Color := CL_MUTE;
        bmp.Canvas.TextOut(14, yt - 8, Format('%d', [i * 5]));
      end;
    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, 22); bmp.Canvas.LineTo(x0, 22 + ph);

    // ---- geometry
    bw := 56;
    if n * (bw + 14) > pw then bw := pw div n - 14;
    if bw < 12 then bw := 12;
    gap := (pw - n * bw) div (n + 1);

    // ---- starts and ends
    cum := 0;
    for i := 0 to n - 1 do
      begin
        if (i = 0) or (i = n - 1) then
          begin
            st[i] := 0; en[i] := vals[i];
            cum := vals[i];
          end
        else
          begin
            st[i] := cum; en[i] := cum + vals[i];
            cum := cum + vals[i];
          end;
      end;

    // ---- columns
    for i := 0 to n - 1 do
      begin
        bx := x0 + gap + i * (bw + gap);
        yt := YOf(Max(st[i], en[i]));
        yb := YOf(Min(st[i], en[i]));
        if yb - yt < 3 then
          begin
            yb := YOf(st[i]); yt := yb - 3;
          end;

        if (i = 0) or (i = n - 1) then
          bmp.Canvas.Brush.Color := $00B4A898
        else if vals[i] >= 0 then
          bmp.Canvas.Brush.Color := $0088B080
        else
          bmp.Canvas.Brush.Color := $008080C8;

        // dim the columns that are not in the selected branch
        if (br >= 0) and (i > 0) and (i < n - 1) and (i <> br) then
          bmp.Canvas.Brush.Color := $00E4E4E4;

        bmp.Canvas.Pen.Color := $00887868;
        bmp.Canvas.FillRect(Rect(bx, yt, bx + bw, yb));
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.FrameRect(Rect(bx, yt, bx + bw, yb));
        bmp.Canvas.Brush.Style := bsSolid;

        // value
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Font.Color := CL_INK;
        if (i = 0) or (i = n - 1) then
          bmp.Canvas.TextOut(bx, yt - 15, Format('%.1f%%', [vals[i]]));
        bmp.Canvas.Brush.Style := bsSolid;

        // name below the baseline
        bmp.Canvas.Font.Color := CL_MUTE;
        bmp.Canvas.TextOut(bx - 4, 22 + ph + 6, names[i]);

        // dotted connector at the level where this bar lands
        if i < n - 1 then
          begin
            bmp.Canvas.Pen.Color := $00B0A8A0;
            bmp.Canvas.Pen.Style := psDot;
            bmp.Canvas.MoveTo(bx + bw, YOf(en[i]));
            bmp.Canvas.LineTo(bx + bw + gap, YOf(en[i]));
            bmp.Canvas.Pen.Style := psSolid;
          end;
      end;

    // ---- delta labels, second pass so nothing paints over them
    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Color := CL_INK;
    for i := 1 to n - 2 do
      begin
        bx := x0 + gap + i * (bw + gap);
        yt := YOf(Max(st[i], en[i]));
        bmp.Canvas.TextOut(bx, yt - 14, FloatToStrF(vals[i], ffFixed, 6, 2));
      end;
    bmp.Canvas.Brush.Style := bsSolid;
    // ---- selection ring on the branch that owns the selected node
    if (br >= 0) then
      begin
        i := br;
        bx := x0 + gap + i * (bw + gap);
        yt := YOf(Max(st[i], en[i])) - 3;
        yb := YOf(Min(st[i], en[i])) + 3;
        bmp.Canvas.Pen.Color := CL_ACC;
        bmp.Canvas.Pen.Width := 2;
        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Rectangle(bx - 3, yt, bx + bw + 3, yb);
        bmp.Canvas.Brush.Style := bsSolid;
        bmp.Canvas.Pen.Width := 1;
        bmp.Canvas.Font.Size := 8;
        bmp.Canvas.Font.Color := CL_ACC;
        bmp.Canvas.TextOut(bx - 2, yt - 32, Copy(names[i], 1, 6));
      end;

    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(x0 + pw div 2 - 46, h - 20, '毛利率构成与逐项桥');
    imgBridge.Picture.Assign(bmp);
    LogLine(Format('chart      : img=%dx%d n=%d bw=%d gap=%d sel=%d br=%d',
      [w, h, n, bw, gap, sel, br]));
  finally
    bmp.Free;
  end;
end;

procedure TLayaMarginForm.UpdateKpi;
begin
  lblKpi1.Caption := Format('%.1f%%', [FNow]);
  lblKpi2.Caption := Format('%.2f pt', [FNow - FBase]);
  lblKpi3.Caption := Format('%s  %.2f pt', [FItems[FMaxDragIdx].Name, FItems[FMaxDragIdx].Delta]);
end;

procedure TLayaMarginForm.ShowNode;
var
  i, b, k, rank, total: Integer;
  v, pct: Double;
begin
  i := FCurs;
  if (i < 0) or (i > High(FItems)) then Exit;
  if FItems[i].Level = 1 then v := BranchDelta(i) else v := FItems[i].Delta;
  if Abs(FNow - FBase) > 0.001 then pct := Abs(v) / Abs(FNow - FBase) * 100 else pct := 0;

  lblBridgeCap.Caption := '毛利桥（百分点）· ' + FItems[i].Name + ' ' +
    FloatToStrF(v, ffFixed, 6, 2);

  if FItems[i].Level = 0 then
    begin
      lblNode.Caption := '整张桥 · 毛利率同比';
      lblDelta.Caption := FloatToStrF(FNow - FBase, ffFixed, 6, 2) + ' pt';
      lblShare.Caption := '100%';
      lblRank.Caption := '拖累 ' + FItems[FMaxDragIdx].Name + ' ' +
        FloatToStrF(FItems[FMaxDragIdx].Delta, ffFixed, 6, 2) + '，最大贡献 +' +
        FloatToStrF(FItems[FMaxLiftIdx].Delta, ffFixed, 6, 2);
      lblRule.Caption := '先看点数的绝对值，再看能不能在三个月内动它。' +
        '价格和结构是会议室里能定的，材料要谈，汇率只能对冲。';
      Exit;
    end;

  lblNode.Caption := FItems[i].Name;
  lblDelta.Caption := FloatToStrF(v, ffFixed, 6, 2) + ' pt';
  lblShare.Caption := IntToStr(Round(pct)) + '%';

  // rank among siblings by drag
  rank := 1;
  total := 0;
  for k := 0 to High(FItems) do
    begin
      if (FItems[k].Level <> FItems[i].Level) then Continue;
      if FItems[i].Level = 2 then
        if not SameText(FItems[k].Parent, FItems[i].Parent) then Continue;
      Inc(total);
      if FItems[i].Level = 1 then
        begin
          if BranchDelta(k) < v then Inc(rank);
        end
      else if FItems[k].Delta < v then Inc(rank);
    end;
  lblRank.Caption := '同类第 ' + IntToStr(rank) + ' 大拖累，共 ' + IntToStr(total) +
    ' 项，占整张桥 ' + IntToStr(Round(pct)) + '%';

  if FItems[i].Level = 2 then b := BranchOf(i) else b := i;
  lblRule.Caption := FItems[i].Note;
end;
function TLayaMarginForm.LocalCulprit: string;
var
  i, b, best: Integer;
  v, bv: Double;
begin
  Result := 'material';
  best := -1; bv := 0;
  for i := 0 to High(FItems) do
    begin
      if FItems[i].Level <> 1 then Continue;
      v := BranchDelta(i);
      if (best < 0) or (v < bv) then
        begin
          bv := v; best := i;
        end;
    end;
  if best < 0 then Exit;
  b := best;
  if SameText(FItems[b].Id, 'price') then Result := 'price'
  else if SameText(FItems[b].Id, 'material') then Result := 'material'
  else if SameText(FItems[b].Id, 'conv') then Result := 'conv'
  else if SameText(FItems[b].Id, 'mix') then Result := 'mix'
  else Result := 'fx';
end;

function TLayaMarginForm.LocalCulpritText: string;
var
  i: Integer;
begin
  i := IndexOfId(LocalCulprit);
  if i < 0 then
    for i := 0 to High(FItems) do
      if FItems[i].Level = 1 then Break;
  Result := FItems[i].Name + ' ' + FloatToStrF(BranchDelta(i), ffFixed, 6, 2) + ' pt（占 ' +
    IntToStr(Round(Abs(BranchDelta(i)) / Abs(FNow - FBase) * 100)) + '%）';
end;

function TLayaMarginForm.VerdictText(const A: string): string;
var
  i: Integer;
begin
  i := IndexOfId(A);
  if i < 0 then
  begin
    Result := A;
    Exit;
  end;
  Result := FItems[i].Name + ' ' + FloatToStrF(BranchDelta(i), ffFixed, 6, 2) + ' pt';
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaMarginForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaMarginForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      FCurs := FMaxDragIdx;
      if tvSplit <> nil then
        begin
          for i := 0 to tvSplit.Items.Count - 1 do
            if Integer(NativeInt(tvSplit.Items[i].Data)) = FCurs then
              begin
                tvSplit.Selected := tvSplit.Items[i];
                Break;
              end;
        end;
      DrawBridge;
      ShowNode;
      Update;
      Application.ProcessMessages;
      Update;
      SaveStatsCsv;
      Close;
    end;
end;

procedure TLayaMarginForm.AttachService;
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

procedure TLayaMarginForm.AttachWork;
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

procedure TLayaMarginForm.AttachDone;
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

procedure TLayaMarginForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaMarginForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  i: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。树和桥都是本机算的，' +
        '本机结论：' + LocalCulpritText;
      Exit;
    end;
  state := Format(
    'Gross margin bridge. Base margin %.1f%%, current %.1f%%, change %.2f points. ' +
    'Decomposition: price and discount %+.2f, raw material %+.2f, conversion cost %+.2f, ' +
    'product mix %+.2f, currency %+.2f. Line items: copper %+.2f, resin %+.2f, steel %+.2f, ' +
    'other supplier increases %+.2f, electricity %+.2f, yield loss %+.2f, overtime %+.2f, ' +
    'low-margin models %+.2f. Options: price means pricing and discount discipline; ' +
    'material means raw material cost; conv means conversion cost; mix means product mix; ' +
    'fx means currency. Which one is the main reason the margin fell?',
    [FBase, FNow, FNow - FBase,
     BranchDelta(IndexOfId('price')), BranchDelta(IndexOfId('material')),
     BranchDelta(IndexOfId('conv')), BranchDelta(IndexOfId('mix')),
     BranchDelta(IndexOfId('fx')),
     FItems[IndexOfId('cu')].Delta, FItems[IndexOfId('resin')].Delta,
     FItems[IndexOfId('steel')].Delta, FItems[IndexOfId('other_mat')].Delta,
     FItems[IndexOfId('power')].Delta, FItems[IndexOfId('yield')].Delta,
     FItems[IndexOfId('ot')].Delta, FItems[IndexOfId('lowmix')].Delta]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'cause',
    'Name the main driver of the margin drop. Use the point values, not the wording.');
  LayaChoiceOption(FQuestions.O['cause'], 'price', 'Price and discount discipline');
  LayaChoiceOption(FQuestions.O['cause'], 'material', 'Raw material cost');
  LayaChoiceOption(FQuestions.O['cause'], 'conv', 'Conversion cost: power, yield, overtime');
  LayaChoiceOption(FQuestions.O['cause'], 'mix', 'Product mix shifted to low-margin models');
  LayaChoiceOption(FQuestions.O['cause'], 'fx', 'Currency');

  i := FCurs;
  if (i < 0) or (i > High(FItems)) then i := 0;
  LogLine(Format('advice     : node=%s, local=%s', [FItems[i].Name, LocalCulprit]));
  lblAdvice.Caption := '（laya 正在读这张桥…）';
  TLayaBusy.Show(Self, '正在判主因…', '模型读五个方向，点一支');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaMarginForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaMarginForm.AdviceDone;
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
          a := res.Answer('cause');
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

  local := LocalCulprit;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机按点数：' + LocalCulpritText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 点：%s（%.0f%%）' + sLineBreak +
      '本机点：%s' + sLineBreak +
      '两边一致 → 就按这一支开会。',
      [VerdictText(key), p * 100, LocalCulpritText])
  else
    lblAdvice.Caption := Format(
      'laya 点：%s（%.0f%%）' + sLineBreak +
      '本机点：%s' + sLineBreak +
      '不一致 → 以点数排名为准。' + sLineBreak +
      '让模型参与讨论可以，但不能让它改账。',
      [VerdictText(key), p * 100, LocalCulpritText]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

procedure TLayaMarginForm.TreeChanged(Sender: TObject; Node: TTreeNode);
var
  i: Integer;
begin
  if Node = nil then Exit;
  i := Integer(NativeInt(Node.Data));
  if (i < 0) or (i > High(FItems)) then Exit;
  FCurs := i;
  DrawBridge;
  ShowNode;
  LogLine(Format('select     : %s level=%d delta=%+.2f', [FItems[i].Name, FItems[i].Level, FItems[i].Delta]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaMarginForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('base_margin|%.1f', [FBase]));
    sl.Add(Format('now_margin|%.1f', [FNow]));
    sl.Add(Format('change_pt|%.2f', [FNow - FBase]));
    sl.Add(Format('nodes|%d', [Length(FItems)]));
    for i := 0 to High(FItems) do
      if FItems[i].Level = 1 then
        sl.Add(Format('branch_%s|%.2f', [FItems[i].Id, BranchDelta(i)]));
    sl.Add('worst_item|' + FItems[FMaxDragIdx].Name);
    sl.Add(Format('worst_delta|%.2f', [FItems[FMaxDragIdx].Delta]));
    sl.Add('best_item|' + FItems[FMaxLiftIdx].Name);
    sl.Add(Format('best_delta|%.2f', [FItems[FMaxLiftIdx].Delta]));
    if (FCurs >= 0) and (FCurs <= High(FItems)) then
      sl.Add('selected|' + FItems[FCurs].Name);
    sl.Add('local_cause|' + LocalCulprit);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.
