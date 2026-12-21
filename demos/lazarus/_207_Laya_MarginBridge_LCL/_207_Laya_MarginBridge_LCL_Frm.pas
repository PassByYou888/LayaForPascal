unit _207_Laya_MarginBridge_LCL_Frm;
// ============================================================================
//  Gross margin bridge + attribution tree - LCL port of _207_Laya_MarginBridge.
//
//  The monthly review always opens with one sentence - "margin fell three
//  points" - and then the room argues about whose fault it is. This window
//  answers with two things at once: a tree that splits the drop into five
//  directions and then into line items, and a bridge chart that walks from last
//  quarter's margin to this quarter's, bar by bar. Click a node and the bridge
//  dims every other branch. laya reads the same splits and names a culprit; the
//  local rule ranks by points, not by eloquence.
//
//  Files next to the exe (relative only, never absolute):
//      <base>_service.json
//      <base>_data.csv   id|parent|level|name|delta|note
//      <base>_run.log
//      <base>_stats.csv
//      <base>_screen.png (+ _wide / _narrow from the audit)
//
//  Command line: -selftest  select the biggest drag, snapshot, close
// ============================================================================
{$mode objfpc}{$H+}
{$R *.lfm}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TBridgeItem = record
    Id, Parent, Name, Note: string;
    Level: Integer;
    Delta: Double;
  end;

  TLayaMarginForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    sbMain: TStatusBar;
    pnlBottom: TPanel;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlLeft: TPanel;
    lblTreeCap: TLabel;
    tvSplit: TTreeView;
    pnlMid: TPanel;
    lblBridgeCap: TLabel;
    imgBridge: TImage;
    lblFoot: TLabel;
    pnlRight: TPanel;
    lblKpiCap1: TLabel;
    lblKpi1: TLabel;
    lblKpiCap2: TLabel;
    lblKpi2: TLabel;
    lblKpiCap3: TLabel;
    lblKpi3: TLabel;
    lblNodeCap: TLabel;
    lblNode: TLabel;
    lblDeltaCap: TLabel;
    lblDelta: TLabel;
    lblShareCap: TLabel;
    lblShare: TLabel;
    lblRankCap: TLabel;
    lblRank: TLabel;
    lblRuleCap: TLabel;
    lblRule: TLabel;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone,
      FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LoadData;
    procedure WriteStarterData(const FileName: string);
    procedure BuildTree;
    procedure Recalc;
    procedure DrawBridge;
    procedure UpdateKpi;
    procedure ShowNode;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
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
    function LocalCulprit: string;
    function LocalCulpritText: string;
    function VerdictText(const A: string): string;
  end;

var
  LayaMarginForm: TLayaMarginForm;

implementation

const
  Y_MAX = 26.0;
  CL_BG   = $00F7F7F7;
  CL_INK  = $00303030;
  CL_MUTE = $00807070;
  CL_AXIS = $00B0A090;
  CL_ACC  = $00B05A00;
  CL_BAD  = $002020D0;
  CL_WARN = $003070E8;
  CL_DIM  = $00D8D8D8;

  // 18 nodes, embedded so the exe runs from any folder. The writer rebuilds the
  // reference CSV byte for byte: UTF-8, no BOM, one trailing line feed.
  STARTER: array [0..18] of string = (
    '# id|parent|level|name|delta|note',
    'root||0|毛利率变动|-3.20|五个方向加起来 3.20 个点，先看谁最重，再看谁最快能收回来。',
    'price|root|1|售价与折扣|0.85|提价 +1.30，折扣加深 -0.45，净贡献正。',
    'material|root|1|原材料|-2.35|铜、树脂、钢板三条主线同时涨，谈价只覆盖了其中一部分。',
    'conv|root|1|制造费用|-0.95|电费单价与良率两头挤，加班把差额补了回来。',
    'mix|root|1|产品结构|-0.55|低毛利机型占比上升，高毛利配件没跟上。',
    'fx|root|1|汇率|-0.20|出口结汇价差，只能靠对冲缓一缓。',
    'cu|material|2|铜材|-0.95|铜价同比涨 18%，锁价只锁了一半的量。',
    'resin|material|2|工程塑料|-0.60|树脂随油价上行，替代料验证还没通过。',
    'steel|material|2|冷轧钢板|-0.35|钢厂季度调价，量小议价弱。',
    'other_mat|material|2|其他辅料涨价|-0.45|供应商年度调价函，逐个谈过，只让回 3%。',
    'power|conv|2|电费单价|-0.40|峰段电价上浮，错峰生产只落实了两条线。',
    'yield|conv|2|良率下降|-0.35|新机型试产爬坡，报废率 3.1%。',
    'ot|conv|2|加班与临时工|-0.20|交付挤压下的补救成本。',
    'lowmix|mix|2|低毛利机型占比|-0.70|大客户把订单结构往入门款挪。',
    'acc|mix|2|高毛利配件|0.15|配件捆绑率提升，抵回一点。',
    'price_up|price|2|提价落地|1.30|两次调价，实际落地 1.30 个点。',
    'disc|price|2|折扣加深|-0.45|竞争单折扣让出去的部分。',
    'fx_settle|fx|2|出口结汇|-0.20|结汇价差，已对冲六成敞口。');

{ ------------------------------------------------------------------ utils --- }

function SplitChar(const S: string; Sep: Char): TStringArray;
var
  i, n, k: Integer;
begin
  SetLength(Result, 0);
  n := 0;
  k := 1;
  for i := 1 to Length(S) do
    if S[i] = Sep then
      begin
        SetLength(Result, n + 1);
        Result[n] := Copy(S, k, i - k);
        Inc(n);
        k := i + 1;
      end;
  SetLength(Result, n + 1);
  Result[n] := Copy(S, k, Length(S) - k + 1);
end;

function IfCol(ACond: Boolean; ATrue, AFalse: TColor): TColor;
begin
  if ACond then Result := ATrue else Result := AFalse;
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaMarginForm.WriteStarterData(const FileName: string);
var
  fs: TFileStream;
  Buf: UTF8String;
  s: string;
  i: Integer;
begin
  s := '';
  for i := 0 to High(STARTER) do
    s := s + STARTER[i] + #10;      // reference uses bare LF, no BOM
  Buf := UTF8String(s);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    if Length(Buf) > 0 then
      fs.WriteBuffer(Buf[1], Length(Buf));
  finally
    fs.Free;
  end;
end;

procedure TLayaMarginForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i: Integer;
  f: TStringArray;
begin
  SetLength(FItems, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    WriteStarterData(fn);
  if not FileExists(fn) then Exit;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        while (Length(line) >= 3) and (line[1] = #$EF) and (line[2] = #$BB) and
          (line[3] = #$BF) do
          begin
            Delete(line, 1, 3);
            line := Trim(line);
          end;
        if (line = '') or (line[1] = '#') then Continue;
        f := SplitChar(line, '|');
        if Length(f) < 6 then Continue;
        if SameText(Trim(f[0]), 'id') then Continue;
        SetLength(FItems, Length(FItems) + 1);
        with FItems[High(FItems)] do
          begin
            Id := Trim(f[0]);
            Parent := Trim(f[1]);
            Level := StrToIntDef(Trim(f[2]), 1);
            Name := Trim(f[3]);
            Delta := StrToFloatDef(StringReplace(Trim(f[4]), ',', '.', [rfReplaceAll]), 0);
            Note := Trim(f[5]);
          end;
      end;
  finally
    sl.Free;
  end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaMarginForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FCurs := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  LoadData;
  Recalc;
  BuildTree;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);
  FLog.Write_(Format('data       : %d nodes', [Length(FItems)]));

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  DrawBridge;
  UpdateKpi;
  ShowNode;
  LogLine(Format('bridge     : %.1f%% -> %.1f%%, delta %.2f pt, worst %s %.2f pt',
    [FBase, FNow, FNow - FBase, FItems[FMaxDragIdx].Name, FItems[FMaxDragIdx].Delta]));
  sbMain.SimpleText := '点左边任一节点：桥只亮这一支；右边出金额、占比与排名';
end;

procedure TLayaMarginForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaMarginForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  if FClient <> nil then FreeAndNil(FClient);
  if FManager <> nil then FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then FreeAndNil(FQuestions);
  if FLog <> nil then FreeAndNil(FLog);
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
  if Length(FItems) > 0 then DrawBridge;
end;

{ ------------------------------------------------------------------ data --- }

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
    for i := 0 to High(FItems) do
      if (FItems[i].Level = 2) and SameText(FItems[i].Parent, FItems[b].Id) then
        Result := Result + FItems[i].Delta;
end;

procedure TLayaMarginForm.Recalc;
var
  i: Integer;
begin
  FBase := 22.4;
  FNow := FBase;
  for i := 0 to High(FItems) do
    if FItems[i].Level = 1 then FNow := FNow + FItems[i].Delta;

  FMaxDrag := 0;
  FMaxDragIdx := 0;
  FMaxLift := 0;
  FMaxLiftIdx := 0;
  for i := 0 to High(FItems) do
    begin
      if FItems[i].Level <> 2 then Continue;
      if FItems[i].Delta < FMaxDrag then
        begin
          FMaxDrag := FItems[i].Delta;
          FMaxDragIdx := i;
        end;
      if FItems[i].Delta > FMaxLift then
        begin
          FMaxLift := FItems[i].Delta;
          FMaxLiftIdx := i;
        end;
    end;
end;

procedure TLayaMarginForm.BuildTree;
var
  i, j: Integer;
  root, br: TTreeNode;
begin
  tvSplit.Items.BeginUpdate;
  try
    tvSplit.Items.Clear;
    root := tvSplit.Items.Add(nil, Format('毛利率 %.1f%% → %.1f%%（%.2f pt）',
      [FBase, FNow, FNow - FBase]));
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
  if (imgBridge = nil) or (imgBridge.ClientWidth < 160) then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgBridge.ClientWidth;
    bmp.Height := imgBridge.ClientHeight;
    w := bmp.Width;
    h := bmp.Height;
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));

    br := BranchOf(FCurs);
    sel := FCurs;

    // ---- series: base, five branches, landing
    n := 0;
    names[n] := '基期';
    vals[n] := FBase;
    Inc(n);
    for i := 0 to High(FItems) do
      if FItems[i].Level = 1 then
        begin
          names[n] := Copy(FItems[i].Name, 1, 4);
          vals[n] := FItems[i].Delta;
          Inc(n);
        end;
    names[n] := '本期';
    vals[n] := FNow;
    Inc(n);

    x0 := 52;
    pw := w - 76;
    ph := h - 92;
    if pw < 200 then Exit;
    if ph < 80 then Exit;

    // ---- grid
    bmp.Canvas.Font.Name := 'Microsoft YaHei UI';
    bmp.Canvas.Font.Size := 8;
    for i := 0 to 5 do
      begin
        yt := YOf(i * 5);
        bmp.Canvas.Pen.Color := IfCol(i = 0, CL_AXIS, $00ECECEC);
        bmp.Canvas.MoveTo(x0, yt);
        bmp.Canvas.LineTo(x0 + pw, yt);
        bmp.Canvas.Font.Color := CL_MUTE;
        bmp.Canvas.TextOut(14, yt - 8, Format('%d', [i * 5]));
      end;
    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, 22);
    bmp.Canvas.LineTo(x0, 22 + ph);

    // ---- geometry
    bw := 56;
    if n * (bw + 14) > pw then bw := pw div n - 14;
    if bw < 12 then bw := 12;
    gap := (pw - n * bw) div (n + 1);
    if gap < 2 then gap := 2;

    // ---- starts and ends
    cum := 0;
    for i := 0 to n - 1 do
      begin
        if (i = 0) or (i = n - 1) then
          begin
            st[i] := 0;
            en[i] := vals[i];
            cum := vals[i];
          end
        else
          begin
            st[i] := cum;
            en[i] := cum + vals[i];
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
            yb := YOf(st[i]);
            yt := yb - 3;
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

        if (i = 0) or (i = n - 1) then
          begin
            bmp.Canvas.Brush.Style := bsClear;
            bmp.Canvas.Font.Color := CL_INK;
            bmp.Canvas.TextOut(bx, yt - 15, Format('%.1f%%', [vals[i]]));
            bmp.Canvas.Brush.Style := bsSolid;
          end;

        bmp.Canvas.Brush.Style := bsClear;
        bmp.Canvas.Font.Color := CL_MUTE;
        bmp.Canvas.TextOut(bx - 4, 22 + ph + 6, names[i]);
        bmp.Canvas.Brush.Style := bsSolid;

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
    if br >= 0 then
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

    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Font.Color := CL_MUTE;
    bmp.Canvas.TextOut(x0 + pw div 2 - 46, h - 20, '毛利率构成与逐项桥');
    bmp.Canvas.Brush.Style := bsSolid;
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
  i, k, rank, total: Integer;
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
      if FItems[k].Level <> FItems[i].Level then Continue;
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

  lblRule.Caption := FItems[i].Note;
end;

function TLayaMarginForm.LocalCulprit: string;
var
  i, best: Integer;
  v, bv: Double;
begin
  Result := 'material';
  best := -1;
  bv := 0;
  for i := 0 to High(FItems) do
    begin
      if FItems[i].Level <> 1 then Continue;
      v := BranchDelta(i);
      if (best < 0) or (v < bv) then
        begin
          bv := v;
          best := i;
        end;
    end;
  if best < 0 then Exit;
  if SameText(FItems[best].Id, 'price') then Result := 'price'
  else if SameText(FItems[best].Id, 'material') then Result := 'material'
  else if SameText(FItems[best].Id, 'conv') then Result := 'conv'
  else if SameText(FItems[best].Id, 'mix') then Result := 'mix'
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
  if (i < 0) or (i > High(FItems)) then
    begin
      Result := '-';
      Exit;
    end;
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

procedure TLayaMarginForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ The audit pumps the message queue; one shot only or the timer nests and the
  stack dies (exit code 0xC0000409). }
procedure TLayaMarginForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      FCurs := FMaxDragIdx;
      if tvSplit <> nil then
        for i := 0 to tvSplit.Items.Count - 1 do
          if Integer(NativeInt(tvSplit.Items[i].Data)) = FCurs then
            begin
              tvSplit.Selected := tvSplit.Items[i];
              Break;
            end;
      DrawBridge;
      ShowNode;
      UpdateKpi;
      LogLine(Format('selftest   : node=%s delta=%.2f br=%d, wide + narrow snapshots',
        [FItems[FCurs].Name, FItems[FCurs].Delta, BranchOf(FCurs)]));
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaMarginForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  i, ip, im, ic, ix, ifx: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。树和桥都是本机算的，' +
        '本机结论：' + LocalCulpritText;
      Exit;
    end;

  ip := IndexOfId('price');
  im := IndexOfId('material');
  ic := IndexOfId('conv');
  ix := IndexOfId('mix');
  ifx := IndexOfId('fx');
  state := Format(
    'Gross margin bridge. Base margin %.1f%%, current %.1f%%, change %.2f points. ' +
    'Decomposition: price and discount %+.2f, raw material %+.2f, conversion cost %+.2f, ' +
    'product mix %+.2f, currency %+.2f. Line items: copper %+.2f, resin %+.2f, steel %+.2f, ' +
    'other supplier increases %+.2f, electricity %+.2f, yield loss %+.2f, overtime %+.2f, ' +
    'low-margin models %+.2f. Options: price means pricing and discount discipline; ' +
    'material means raw material cost; conv means conversion cost; mix means product mix; ' +
    'fx means currency. Which one is the main reason the margin fell?',
    [FBase, FNow, FNow - FBase,
     BranchDelta(ip), BranchDelta(im), BranchDelta(ic), BranchDelta(ix), BranchDelta(ifx),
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
  key := '';
  p := 0;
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
      'laya 点：%s（%.0f%%）' + LineEnding +
      '本机点：%s' + LineEnding +
      '两边一致 → 就按这一支开会。',
      [VerdictText(key), p * 100, LocalCulpritText])
  else
    lblAdvice.Caption := Format(
      'laya 点：%s（%.0f%%）' + LineEnding +
      '本机点：%s' + LineEnding +
      '不一致 → 以点数排名为准。' + LineEnding +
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
  fn: string;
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
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaMarginForm.SaveScreenshot;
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
