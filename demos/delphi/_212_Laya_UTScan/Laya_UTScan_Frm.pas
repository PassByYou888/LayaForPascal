unit Laya_UTScan_Frm;
// ============================================================================
//  _212_Laya_UTScan - 超声检测 · 拖探头看波形（VCL）
//
//  Why this demo exists: 无损检测的报告上只有一个"合格/不合格"，可现场的人真正
//  要判断的是——探头挪到哪儿、屏上那道回波是缺陷还是几何反射、比 DAC 高多少。
//  这里把三张图放在一起：工件剖面（探头位置）、A 扫波形（深度-波幅）、
//  B 扫灰度（位置-深度，扫过就留下）。拖鼠标或按【自动扫查】走一遍，判级当场给。
//  口径按 NB/T 47013.3 的直探头母材检测：波高超过 DAC 判超标，需返修复验。
//
//  Files next to the exe:
//      _212_Laya_UTScan_service.json
//      _212_Laya_UTScan_run.log
//      _212_Laya_UTScan_stats.csv
//      _212_Laya_UTScan_screen.png
//
//  Command line: -selftest  自动扫一遍，截图，退出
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
  Laya.Async, Laya.Vcl.Bridge, Laya.Visual, Laya.Canvas2D;

const
  BSCAN_COLS = 190;    // 0..380 mm，2 mm 一列
  BSCAN_ROWS = 64;     // 0..24 mm，0.375 mm 一行
  SCAN_STEP_MM = 2;    // 自动扫查帧距（mm）
  WSAMP = 260;         // A 扫采样点数（0..30 mm）

type
  TLayaUTForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure ScopeMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ScopeMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ScopeMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnScanClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  private
    FBaseName: string;
    FScope: TBitmap;
    FBScan: array[0..BSCAN_COLS - 1, 0..BSCAN_ROWS - 1] of Byte;
    FProbeMm: Double;
    FDragging, FAutoScan, FScanning: Boolean;
    FScanFrom: Double;
    FScanTick: Cardinal;
    FWave: array[0..WSAMP - 1] of Double;
    FPeakPct: Double;
    FPeakDepth: Double;
    FMaxRatio: Double;
    FMaxAtMm: Double;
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
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath: TLabel;
    lblStageCap: TLabel;
    imgScope: TImage;
    lblKpiCap1, lblKpi1, lblKpiCap2, lblKpi2, lblKpiCap3, lblKpi3: TLabel;
    lblSelCap, lblSel, lblPeakCap, lblPeak, lblVerdictCap, lblVerdict: TLabel;
    btnScan, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LayoutStage;
    procedure ClearBScan;
    procedure BuildWave;
    procedure AddBScanColumn;
    procedure DrawAll;
    procedure DrawWorkpiece(DC: TCanvas; const R: TRect);
    procedure DrawAScan(DC: TCanvas; const R: TRect);
    procedure DrawBScan(DC: TCanvas; const R: TRect);
    procedure SetProbe(AMm: Double);
    procedure UpdateKpi;
    function  DefectAmpAt(AMm, ADepth: Double): Double;
    function  DacAt(ADepth: Double): Double;
    function  VerdictText: string;
    function  LocalKey: string;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
  end;

var
  LayaUTForm: TLayaUTForm;

implementation

{$R *.dfm}

const
  PLATE_MM = 24.0;
  SCAN_LEN_MM = 380.0;

  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00C07020;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;
  CL_STEEL = $00C8C2B8;

type
  TUtDefect = record
    Xmm, Depth, Size, Len: Double;
    Kind: Integer;   // 0 气孔 1 夹渣 2 未熔合
  end;

var
  Defs: array[0..2] of TUtDefect = (
    (Xmm: 95;  Depth: 9;  Size: 2.0; Len: 4;  Kind: 0),
    (Xmm: 250; Depth: 15; Size: 4.0; Len: 10; Kind: 1),
    (Xmm: 340; Depth: 5;  Size: 3.0; Len: 22; Kind: 2));

{ ------------------------------------------------------------------ form --- }

procedure TLayaUTForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FDragging := False;
  FAutoScan := False;
  FScanning := False;
  FProbeMm := 60;
  FScanFrom := 0;
  FPeakPct := 0;
  FPeakDepth := 0;
  FMaxRatio := 0;
  FMaxAtMm := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '超声检测 · 拖探头看波形（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  ClearBScan;
  BuildUi;
  SetProbe(60);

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

  LogLine('plate      : 24 mm 钢板，扫查长度 380 mm，3 处预置缺陷（气孔/夹渣/未熔合）');

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 12;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaUTForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaUTForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FScope);
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaUTForm.BuildUi;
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
      Caption := '超声检测 · 拖探头看波形';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：24 mm 钢板直探头检测。报告上只有一个"合格"，现场要判断的是——探头在哪、这道回波是缺陷还是几何反射、比 DAC 高多少。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在图上按住鼠标左右拖动 = 移探头，A 扫与 B 扫跟着走 → ② 点【自动扫查】→ 让探头从 0 走到 380 mm，B 扫补全 → ③ 点【让 laya 判这道焊缝】→ 看模型给合格/返修/复验';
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

  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 10; Width := 700; Height := 20; AutoSize := False;
      Caption := '工件剖面 + A 扫波形（深度-波幅）+ B 扫灰度（位置-深度）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgScope := TImage.Create(Self);
  with imgScope do
    begin
      Parent := pnlStage; Left := 10; Top := 34; Width := 880; Height := 540;
      OnMouseDown := ScopeMouseDown;
      OnMouseMove := ScopeMouseMove;
      OnMouseUp := ScopeMouseUp;
    end;

  lblKpiCap1 := TLabel.Create(Self);
  with lblKpiCap1 do
    begin
      Parent := pnlRight; Left := 16; Top := 10; Width := 150; Height := 18;
      Caption := '探头位置'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi1 := TLabel.Create(Self);
  with lblKpi1 do
    begin
      Parent := pnlRight; Left := 16; Top := 26; Width := 160; Height := 28;
      Caption := '--'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblKpiCap2 := TLabel.Create(Self);
  with lblKpiCap2 do
    begin
      Parent := pnlRight; Left := 168; Top := 10; Width := 150; Height := 18;
      Caption := '当前波高 / DAC'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi2 := TLabel.Create(Self);
  with lblKpi2 do
    begin
      Parent := pnlRight; Left := 168; Top := 26; Width := 152; Height := 28;
      Caption := '--'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;
  lblKpiCap3 := TLabel.Create(Self);
  with lblKpiCap3 do
    begin
      Parent := pnlRight; Left := 16; Top := 62; Width := 300; Height := 18;
      Caption := '全段最大回波（扫过的范围）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi3 := TLabel.Create(Self);
  with lblKpi3 do
    begin
      Parent := pnlRight; Left := 16; Top := 78; Width := 300; Height := 24;
      Caption := '--'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;

  lblSelCap := TLabel.Create(Self);
  with lblSelCap do
    begin
      Parent := pnlRight; Left := 16; Top := 112; Width := 150; Height := 18;
      Caption := '探头下的缺陷'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblSel := TLabel.Create(Self);
  with lblSel do
    begin
      Parent := pnlRight; Left := 150; Top := 112; Width := 170; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPeakCap := TLabel.Create(Self);
  with lblPeakCap do
    begin
      Parent := pnlRight; Left := 16; Top := 134; Width := 150; Height := 18;
      Caption := '回波当量'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPeak := TLabel.Create(Self);
  with lblPeak do
    begin
      Parent := pnlRight; Left := 150; Top := 134; Width := 170; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblVerdictCap := TLabel.Create(Self);
  with lblVerdictCap do
    begin
      Parent := pnlRight; Left := 16; Top := 156; Width := 150; Height := 18;
      Caption := '本机判级'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblVerdict := TLabel.Create(Self);
  with lblVerdict do
    begin
      Parent := pnlRight; Left := 150; Top := 156; Width := 170; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;

  btnScan := TButton.Create(Self);
  with btnScan do
    begin
      Parent := pnlRight; Left := 16; Top := 192; Width := 146; Height := 30;
      Caption := '自动扫查'; OnClick := btnScanClick;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 172; Top := 192; Width := 146; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 230; Width := 302; Height := 30;
      Caption := '让 laya 判这道焊缝'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 272; Width := 302; Height := 118; AutoSize := False;
      Caption := '（点【让 laya 判这道焊缝】后，模型给合格 / 返修 / 复验）';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 400; Width := 302; Height := 150; AutoSize := False;
      Caption := '口径（NB/T 47013.3 直探头）：缺陷波高 ≤ DAC 记 Ⅰ 级合格；' +
        '高于 DAC 判超标，需返修后复验。DAC 随深度衰减，深 15 mm 的夹渣要 0.7 倍满屏才算超标。' + sLineBreak +
        'B 扫里每列是探头停在那一点时的一条 A 扫，灰度越亮波幅越高；' +
        '斜着拖过去，就能看到缺陷的走向。';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;
end;

procedure TLayaUTForm.LayoutStage;
begin
  if (imgScope = nil) or (pnlStage = nil) then Exit;
  imgScope.Left := 10;
  imgScope.Top := 34;
  imgScope.Width := pnlStage.ClientWidth - 20;
  imgScope.Height := pnlStage.ClientHeight - 46;
  if imgScope.Height < 380 then imgScope.Height := 380;
  DrawAll;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaUTForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ----------------------------------------------------------------- model --- }

function TLayaUTForm.DefectAmpAt(AMm, ADepth: Double): Double;
// 该位置、该深度处的缺陷回波幅度（0..1），未命中返回 0
var
  i: Integer;
  d: TUtDefect;
  dx, halfLen, near, hit: Double;
begin
  Result := 0;
  for i := 0 to High(Defs) do
    begin
      d := Defs[i];
      halfLen := Max(3.0, d.Len / 2);
      dx := Abs(AMm - d.Xmm);
      if dx > halfLen then Continue;
      // 沿长度的包络（中间强、两端弱）
      near := 1 - 0.55 * (dx / halfLen);
      // 深度方向：缺陷在 d.Depth 处，回波是一个窄脉冲
      hit := Exp(-Sqr((ADepth - d.Depth) / 1.2));
      Result := Max(Result, d.Size / 4.0 * near * hit);
    end;
end;

function TLayaUTForm.DacAt(ADepth: Double): Double;
begin
  // DAC 曲线：随深度衰减，24 mm 底波附近仍有 0.55
  Result := 0.92 * Exp(-ADepth / 45.0);
end;

procedure TLayaUTForm.BuildWave;
var
  i: Integer;
  d, amp, t: Double;
  i0: Integer;
begin
  for i := 0 to WSAMP - 1 do
    FWave[i] := 0;

  FPeakPct := 0;
  FPeakDepth := 0;

  // 始波：d≈0，宽带
  for i := 0 to WSAMP - 1 do
    begin
      d := 30.0 * i / (WSAMP - 1);
      FWave[i] := 1.0 * Exp(-Sqr(d / 0.45));
    end;
  // 底波：24 mm
  for i := 0 to WSAMP - 1 do
    begin
      d := 30.0 * i / (WSAMP - 1);
      FWave[i] := FWave[i] + 0.42 * Exp(-Sqr((d - PLATE_MM) / 0.7));
    end;
  // 缺陷回波
  for i := 0 to WSAMP - 1 do
    begin
      d := 30.0 * i / (WSAMP - 1);
      amp := DefectAmpAt(FProbeMm, d);
      if amp > 0 then
        FWave[i] := FWave[i] + amp * Exp(-Sqr((d - 0) / 0.35)) * 0;  // 占位，下面单独加
    end;
  // 缺陷：按深度重新叠（上面循环只取幅度峰值）
  for i := 0 to WSAMP - 1 do
    begin
      d := 30.0 * i / (WSAMP - 1);
      amp := DefectAmpAt(FProbeMm, d);
      if amp > 0.0001 then
        begin
          FWave[i] := FWave[i] + amp;
          if (d > 1.0) and (amp > FPeakPct) then
            begin
              FPeakPct := amp;
              FPeakDepth := d;
            end;
        end;
    end;

  // 叠加一点噪声，看起来像真实仪器
  RandSeed := 12345;
  for i := 0 to WSAMP - 1 do
    FWave[i] := Max(0, Min(1.05, FWave[i] + (Random - 0.5) * 0.012));

  // 全段最大值按 A 扫峰值算（B 扫的深度采样比波形粗，不能拿它定当量）
  if FPeakPct > 0.05 then
    begin
      d := FPeakPct / Max(0.05, DacAt(FPeakDepth));
      if d > FMaxRatio then
        begin
          FMaxRatio := d;
          FMaxAtMm := FProbeMm;
        end;
    end;
end;

procedure TLayaUTForm.ClearBScan;
var
  c, r: Integer;
begin
  for c := 0 to BSCAN_COLS - 1 do
    for r := 0 to BSCAN_ROWS - 1 do
      FBScan[c, r] := 0;
  FMaxRatio := 0;
  FMaxAtMm := 0;
end;

procedure TLayaUTForm.AddBScanColumn;
var
  c, r: Integer;
  d, amp, ratio: Double;
begin
  c := Round(FProbeMm / (SCAN_LEN_MM / (BSCAN_COLS - 1)));
  if (c < 0) or (c >= BSCAN_COLS) then Exit;
  for r := 0 to BSCAN_ROWS - 1 do
    begin
      d := PLATE_MM * r / (BSCAN_ROWS - 1);
      amp := 0;
      if d > 0.8 then amp := DefectAmpAt(FProbeMm, d);
      FBScan[c, r] := Round(Max(0, Min(1, amp)) * 255);
      if amp > 0 then
        begin
          ratio := amp / Max(0.05, DacAt(d));
          if ratio > FMaxRatio then
            begin
              FMaxRatio := ratio;
              FMaxAtMm := FProbeMm;
            end;
        end;
    end;
end;

procedure TLayaUTForm.SetProbe(AMm: Double);
begin
  if AMm < 0 then AMm := 0;
  if AMm > SCAN_LEN_MM then AMm := SCAN_LEN_MM;
  FProbeMm := AMm;
  BuildWave;
  AddBScanColumn;
  DrawAll;
  UpdateKpi;
end;

{ ----------------------------------------------------------------- paint --- }

procedure TLayaUTForm.DrawWorkpiece(DC: TCanvas; const R: TRect);
var
  i, x, w: Integer;
  tm: Double;
  d: TUtDefect;
begin
  LVText(DC, R.Left, R.Top - 18, '工件剖面（24 mm 钢板，直探头 5 MHz φ14）', CL_MUTE, 8, False);

  // 钢板
  DC.Brush.Color := CL_STEEL;
  DC.Pen.Color := $00908A80;
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
  DC.Brush.Color := $00B8B2A8;
  DC.FillRect(Rect(R.Left + 2, R.Top + 2, R.Right - 2, R.Bottom - 2));

  // 深度刻度
  for i := 0 to 4 do
    begin
      tm := PLATE_MM * i / 4;
      x := R.Top + Round((R.Bottom - R.Top) * i / 4);
      LVDashedH(DC, R.Left, R.Right, x, $00A8A296);
      LVText(DC, R.Left - 0, x - 6, Format('%.0f', [tm]), CL_MUTE, 7);
    end;

  // 缺陷
  for i := 0 to High(Defs) do
    begin
      d := Defs[i];
      x := R.Left + Round((R.Right - R.Left) * d.Xmm / SCAN_LEN_MM);
      w := Round((R.Right - R.Left) * d.Len / SCAN_LEN_MM);
      DC.Brush.Color := $00506088;
      DC.Pen.Color := $00405070;
      DC.Ellipse(x - Max(3, w div 2), R.Top + Round((R.Bottom - R.Top) * (d.Depth - 1.2) / PLATE_MM),
                 x + Max(3, w div 2), R.Top + Round((R.Bottom - R.Top) * (d.Depth + 1.2) / PLATE_MM));
    end;

  // 探头
  x := R.Left + Round((R.Right - R.Left) * FProbeMm / SCAN_LEN_MM);
  DC.Brush.Color := $00E8E4DC;
  DC.Pen.Color := $00686058;
  DC.Rectangle(x - 16, R.Top - 22, x + 16, R.Top - 2);
  DC.Brush.Color := $00C8C0B4;
  DC.FillRect(Rect(x - 14, R.Top - 20, x + 14, R.Top - 4));
  // 声束
  DC.Pen.Color := $0030A0E0;
  DC.Pen.Style := psDot;
  DC.MoveTo(x, R.Top);
  DC.LineTo(x, R.Bottom);
  DC.Pen.Style := psSolid;
  LVTextCenter(DC, x, R.Top - 40, Format('%.0f mm', [FProbeMm]), $002880E0, 8, True);
end;

procedure TLayaUTForm.DrawAScan(DC: TCanvas; const R: TRect);
var
  i, x, y, y0: Integer;
  d, dac: Double;
  pts: array of TPoint;
begin
  LVText(DC, R.Left, R.Top - 18, 'A 扫（横轴深度 0–30 mm，纵轴波幅；虚线 = DAC 判废线）', CL_MUTE, 8, False);
  DC.Brush.Color := $00FAFBF8;
  DC.Pen.Color := $00DADCD4;
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
  C2Grid(DC, R, 40, $00ECEEE6);

  // DAC
  DC.Pen.Color := $00408AE0;
  DC.Pen.Style := psDash;
  DC.MoveTo(R.Left, R.Bottom - Round((R.Bottom - R.Top) * DacAt(0) * 0.9));
  for i := 1 to 60 do
    begin
      d := 30.0 * i / 60;
      x := R.Left + Round((R.Right - R.Left) * i / 60);
      y := R.Bottom - Round((R.Bottom - R.Top) * DacAt(d) * 0.9);
      DC.LineTo(x, y);
    end;
  DC.Pen.Style := psSolid;

  // 波形
  SetLength(pts, WSAMP);
  for i := 0 to WSAMP - 1 do
    begin
      x := R.Left + Round((R.Right - R.Left) * i / (WSAMP - 1));
      y := R.Bottom - Round((R.Bottom - R.Top) * Min(1.0, FWave[i]) * 0.94);
      pts[i] := Point(x, y);
    end;
  DC.Pen.Color := $00206040;
  DC.Pen.Width := 1;
  for i := 1 to WSAMP - 1 do
    begin
      DC.MoveTo(pts[i - 1].X, pts[i - 1].Y);
      DC.LineTo(pts[i].X, pts[i].Y);
    end;

  // 峰值标记
  if FPeakPct > 0.05 then
    begin
      x := R.Left + Round((R.Right - R.Left) * FPeakDepth / 30.0);
      y := R.Bottom - Round((R.Bottom - R.Top) * Min(1.0, FPeakPct) * 0.94);
      DC.Brush.Color := CL_BAD;
      DC.Pen.Color := CL_BAD;
      DC.Ellipse(x - 3, y - 3, x + 3, y + 3);
      LVText(DC, x + 6, y - 14, Format('%.0f%% @%.1f mm', [FPeakPct * 100, FPeakDepth]), CL_BAD, 8, True);
    end;

  // 深度刻度
  for i := 0 to 3 do
    LVText(DC, R.Left + Round((R.Right - R.Left) * i * 10 / 30) - 4, R.Bottom + 4,
      Format('%d', [i * 10]), CL_MUTE, 7);
  LVText(DC, R.Right - 18, R.Bottom + 4, 'mm', CL_MUTE, 7);
end;

procedure TLayaUTForm.DrawBScan(DC: TCanvas; const R: TRect);
var
  c, rr, x0, x1, y0, y1: Integer;
  v: Byte;
  col: TColor;
  row: PByteArray;
  bmp: TBitmap;
begin
  LVText(DC, R.Left, R.Top - 18, 'B 扫（横轴探头位置 0–380 mm，纵轴深度 0–24 mm；亮 = 波幅高）', CL_MUTE, 8, False);
  DC.Brush.Color := $00202020;
  DC.Pen.Color := $00606060;
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);

  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.Width := BSCAN_COLS;
    bmp.Height := BSCAN_ROWS;
    for rr := 0 to BSCAN_ROWS - 1 do
      begin
        row := bmp.ScanLine[rr];
        for c := 0 to BSCAN_COLS - 1 do
          begin
            v := FBScan[c, rr];
            if v = 0 then
              col := $00202020
            else
              col := C2Heat(0.25 + 0.75 * v / 255);
            row[c * 3 + 0] := (ColorToRGB(col) shr 16) and $FF;
            row[c * 3 + 1] := (ColorToRGB(col) shr 8) and $FF;
            row[c * 3 + 2] := ColorToRGB(col) and $FF;
          end;
      end;
    DC.StretchDraw(Rect(R.Left + 1, R.Top + 1, R.Right - 1, R.Bottom - 1), bmp);
  finally
    bmp.Free;
  end;

  DC.Pen.Color := $00606060;
  DC.Brush.Style := bsClear;
  DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
  DC.Brush.Style := bsSolid;

  // 探头位置指示线
  x0 := R.Left + Round((R.Right - R.Left) * FProbeMm / SCAN_LEN_MM);
  DC.Pen.Color := $0030A0E0;
  DC.MoveTo(x0, R.Top);
  DC.LineTo(x0, R.Bottom);

  // 轴标
  LVText(DC, R.Left - 2, R.Bottom + 4, '0', CL_MUTE, 7);
  LVText(DC, R.Left + Round((R.Right - R.Left) * 100 / SCAN_LEN_MM) - 8, R.Bottom + 4, '100', CL_MUTE, 7);
  LVText(DC, R.Left + Round((R.Right - R.Left) * 200 / SCAN_LEN_MM) - 8, R.Bottom + 4, '200', CL_MUTE, 7);
  LVText(DC, R.Left + Round((R.Right - R.Left) * 300 / SCAN_LEN_MM) - 8, R.Bottom + 4, '300', CL_MUTE, 7);
  LVTextRight(DC, R.Right, R.Bottom + 4, '380 mm', CL_MUTE, 7);
  LVText(DC, R.Left - 26, R.Top - 2, '0', CL_MUTE, 7);
  LVText(DC, R.Left - 26, R.Bottom - 10, '24', CL_MUTE, 7);
end;

procedure TLayaUTForm.DrawAll;
var
  W, H: Integer;
  R1, R2, R3: TRect;
begin
  if imgScope = nil then Exit;
  if FScope = nil then FScope := TBitmap.Create;
  W := imgScope.Width;
  H := imgScope.Height;
  FScope.Width := W;
  FScope.Height := H;
  FScope.Canvas.Brush.Color := CL_BG;
  FScope.Canvas.FillRect(Rect(0, 0, W, H));

  R1 := Rect(70, 54, W - 30, 150);
  R2 := Rect(70, 196, W - 30, 330);
  R3 := Rect(70, 388, W - 30, H - 24);

  DrawWorkpiece(FScope.Canvas, R1);
  DrawAScan(FScope.Canvas, R2);
  DrawBScan(FScope.Canvas, R3);

  imgScope.Picture.Bitmap.Assign(FScope);
end;

{ ------------------------------------------------------------------- kpi --- }

procedure TLayaUTForm.UpdateKpi;
var
  i, best: Integer;
  d: Double;
  hitName: string;
begin
  lblKpi1.Caption := Format('%.0f mm', [FProbeMm]);
  d := DefectAmpAt(FProbeMm, FPeakDepth);
  if d > 0.01 then
    lblKpi2.Caption := Format('%.0f%% / %.0f%%', [FPeakPct * 100, DacAt(FPeakDepth) * 100])
  else
    lblKpi2.Caption := '—';

  if FMaxRatio > 0 then
    lblKpi3.Caption := Format('%.2f × DAC @ %.0f mm', [FMaxRatio, FMaxAtMm])
  else
    lblKpi3.Caption := '还没扫到缺陷';

  // 探头正下方最近的那个
  best := -1;
  for i := 0 to High(Defs) do
    begin
      if Abs(FProbeMm - Defs[i].Xmm) <= Max(3.0, Defs[i].Len / 2) then
        begin
          if (best < 0) or (Defs[i].Size > Defs[best].Size) then best := i;
        end;
    end;
  if best < 0 then
    begin
      lblSel.Caption := '（没有）';
      lblPeak.Caption := '—';
    end
  else
    begin
      case Defs[best].Kind of
        0: hitName := '气孔';
        1: hitName := '夹渣';
      else
        hitName := '未熔合';
      end;
      lblSel.Caption := Format('%s φ%.0f @ %.1f mm', [hitName, Defs[best].Size, Defs[best].Depth]);
      lblPeak.Caption := Format('%.0f%%（DAC %.0f%%）', [DefectAmpAt(FProbeMm, Defs[best].Depth) * 100,
        DacAt(Defs[best].Depth) * 100]);
    end;
  lblVerdict.Caption := VerdictText;
  if FMaxRatio > 1.0 then lblVerdict.Font.Color := CL_BAD
  else lblVerdict.Font.Color := CL_GOOD;
end;

function TLayaUTForm.VerdictText: string;
begin
  if FMaxRatio > 1.0 then
    Result := Format('超标 %.2f×，返修复验', [FMaxRatio])
  else if FMaxRatio > 0.6 then
    Result := Format('接近 DAC（%.2f×），加严复验', [FMaxRatio])
  else if FMaxRatio > 0 then
    Result := Format('低于 DAC（%.2f×），合格', [FMaxRatio])
  else
    Result := '尚未扫到缺陷';
end;

function TLayaUTForm.LocalKey: string;
begin
  if FMaxRatio > 1.0 then Result := 'rework'
  else if FMaxRatio > 0.6 then Result := 'recheck'
  else Result := 'pass';
end;

{ ----------------------------------------------------------------- mouse --- }

procedure TLayaUTForm.ScopeMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := True;
  SetProbe((X - 70) / Max(1, imgScope.Width - 100) * SCAN_LEN_MM);
end;

procedure TLayaUTForm.ScopeMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  if FDragging then
    SetProbe((X - 70) / Max(1, imgScope.Width - 100) * SCAN_LEN_MM);
end;

procedure TLayaUTForm.ScopeMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := False;
  LogLine(Format('probe      : %.0f mm，波高 %.0f%%，最大 %.2f× DAC，%s',
    [FProbeMm, FPeakPct * 100, FMaxRatio, VerdictText]));
end;

procedure TLayaUTForm.btnScanClick(Sender: TObject);
begin
  FAutoScan := True;
  FScanning := True;
  FScanFrom := 0;
  FScanTick := GetTickCount;
  LogLine('scan       : 自动扫查开始（0 → 380 mm）');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaUTForm.AttachService;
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

procedure TLayaUTForm.AttachWork;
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

procedure TLayaUTForm.AttachDone;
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

procedure TLayaUTForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaUTForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按 DAC：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Ultrasonic inspection of a 24 mm carbon steel plate, straight beam probe, ' +
    'scan length 380 mm. Three indications were found: a porosity of size 2 at depth 9 mm, ' +
    'a slag inclusion of size 4 at depth 15 mm, and a lack of fusion of size 3 at depth 5 mm. ' +
    'The highest echo measured %.2f times the DAC reference at %.0f mm probe position. ' +
    'Rule: any echo above the DAC line fails and needs repair. ' +
    'Question: pass this plate, send it to rework, or re-inspect with a stricter setup? ' +
    'pass, rework or recheck.',
    [FMaxRatio, FMaxAtMm]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide the disposition of this plate after ultrasonic inspection.');
  LayaChoiceOption(FQuestions.O['disposition'], 'pass', 'Accept the plate');
  LayaChoiceOption(FQuestions.O['disposition'], 'rework', 'Mark for repair and re-test');
  LayaChoiceOption(FQuestions.O['disposition'], 'recheck', 'Re-inspect with a stricter procedure');

  LogLine(Format('advice     : local=%s (max %.2f x DAC at %.0f mm)',
    [LocalKey, FMaxRatio, FMaxAtMm]));
  lblAdvice.Caption := '（laya 正在看这三处缺陷与 DAC…）';
  TLayaBusy.Show(Self, '正在判板…', '模型看缺陷当量与 DAC 的关系');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaUTForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaUTForm.AdviceDone;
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
          a := res.Answer('disposition');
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

  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机按 DAC：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '一致 → 按这个处置走，报告里写清当量、深度、探头位置。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以 DAC 当量为准。' + sLineBreak +
      '探伤报告是要签字的，签的是波幅，不是语气。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaUTForm.SaveStatsCsv;
var
  sl: TStringList;
  i, over: Integer;
begin
  over := 0;
  for i := 0 to High(Defs) do
    begin
      if DefectAmpAt(Defs[i].Xmm, Defs[i].Depth) > DacAt(Defs[i].Depth) then Inc(over);
    end;
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add('plate_mm|24');
    sl.Add('scan_len_mm|380');
    sl.Add(Format('defects|%d', [Length(Defs)]));
    sl.Add(Format('defects_over_dac|%d', [over]));
    sl.Add(Format('max_ratio|%.2f', [FMaxRatio]));
    sl.Add(Format('max_at_mm|%.0f', [FMaxAtMm]));
    sl.Add(Format('probe_mm|%.0f', [FProbeMm]));
    sl.Add(Format('peak_pct|%.1f', [FPeakPct * 100]));
    sl.Add(Format('peak_depth_mm|%.1f', [FPeakDepth]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaUTForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaUTForm.TimerTick(Sender: TObject);
var
  t: Double;
  done: Boolean;
begin
  done := False;
  if FScanning then
    begin
      // 固定 2 mm 一帧（约 190 帧 ≈ 2.3 s），保证每处缺陷都被采到，
      // 不按时间比例走——否则帧距 6~7 mm，会从 250 mm 的夹渣上跳过去，当量忽大忽小
      if FProbeMm + SCAN_STEP_MM >= SCAN_LEN_MM then
        begin
          SetProbe(SCAN_LEN_MM);
          FScanning := False;
          FAutoScan := False;
          done := True;
        end
      else
        SetProbe(FProbeMm + SCAN_STEP_MM);
      if done then
        LogLine(Format('scan       : 扫完，最大 %.2f× DAC @ %.0f mm，%s',
          [FMaxRatio, FMaxAtMm, VerdictText]));
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      ClearBScan;
      t := 0;
      while t <= SCAN_LEN_MM do
        begin
          FProbeMm := t;
          BuildWave;
          AddBScanColumn;
          t := t + 2;
        end;
      FProbeMm := 250;
      BuildWave;
      DrawAll;
      UpdateKpi;
      Update;
      Application.ProcessMessages;
      Update;
      LogLine(Format('selftest   : 扫完 380 mm，最大 %.2f× DAC @ %.0f mm，%s',
        [FMaxRatio, FMaxAtMm, VerdictText]));
      SaveStatsCsv;
      Close;
    end;
end;

end.
