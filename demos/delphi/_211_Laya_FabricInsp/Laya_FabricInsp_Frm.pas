unit Laya_FabricInsp_Frm;
// ============================================================================
//  _211_Laya_FabricInsp - 验布机 · 哪一处该记分（VCL）
//
//  Why this demo exists: 布厂验布工一天看几千米布，真正的争议不是"有没有疵点"，
//  而是"这一处该不该记分"。机器预标往往过度报警，把标准内的轻微起毛、色点也框上，
//  一线工人只好一个个擦掉；擦错一个真疵，整卷就从二等变等外。这里把这件事做成
//  一块布面：橙色虚框是机器预标，按住鼠标划过就擦掉，分数和等级当场跟着变。
//  评分口径按四分制（ASTM D5430）：疵点长度 <7.6cm 记 1 分、<15.2cm 记 2 分、
//  <22.9cm 记 3 分、更长记 4 分；每 100 平方码 ≤20 分为一等品。
//
//  Files next to the exe:
//      _211_Laya_FabricInsp_service.json
//      _211_Laya_FabricInsp_run.log
//      _211_Laya_FabricInsp_stats.csv
//      _211_Laya_FabricInsp_screen.png
//
//  Command line: -selftest  擦掉全部误报，截图，退出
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

type
  TLayaFabricForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure ClothMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ClothMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ClothMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnConnectClick(Sender: TObject);
    procedure btnModeClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
  private
    FBaseName: string;
    FBase, FCloth: TBitmap;
    FMarked: array[0..8] of Boolean;
    FEraseMode: Boolean;
    FBrush: TPoint;
    FBrushOn, FDragging: Boolean;
    FDirty: Integer;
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
    imgCloth: TImage;
    lblKpiCap1, lblKpi1, lblKpiCap2, lblKpi2, lblKpiCap3, lblKpi3, lblKpiCap4, lblKpi4: TLabel;
    lblScoreCap, lblScore, lblGradeCap, lblGrade, lblMissCap, lblMiss: TLabel;
    btnMode, btnReset, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure BuildBase;
    procedure DrawCloth;
    procedure LayoutStage;
    procedure ApplyBrush(X, Y: Integer);
    procedure UpdateKpi;
    procedure ShowDefect(I: Integer; const AText: string);
    function  PanelRect(Panel: Integer): TRect;
    function  DefectPoint(I: Integer): TPoint;
    function  KeptCount: Integer;
    function  MissedCount: Integer;
    function  KeptScore: Integer;
    function  AreaYd2: Double;
    function  ScorePer100: Double;
    function  GradeText: string;
    function  LocalKey: string;
    procedure ResetMarks;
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
  LayaFabricForm: TLayaFabricForm;

implementation

{$R *.dfm}

const
  NDEF = 9;
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00C07020;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;
  CL_CLOTH = $00D8EAF1;

  PANEL_LEN_CM = 250.0;
  ROLL_WIDTH_CM = 150.0;

type
  TDefect = record
    Panel: Integer;
    FX, FY: Double;
    Kind: Integer;      // 0 破洞 1 色条 2 断经 3 稀密路 4 起毛/油污 5 结头
    LenCm: Double;
    Real: Boolean;
    Score: Integer;
    Name: string;
  end;

var
  // 机器预标 9 处，只有 4 处该记分（合计 4 分 → 22.3 分/百平方码，越过一等线 20）
  Defs: array[0..NDEF - 1] of TDefect = (
    (Panel: 0; FX: 0.18; FY: 0.42; Kind: 2; LenCm: 25; Real: True;  Score: 1; Name: '断经 25cm'),
    (Panel: 0; FX: 0.62; FY: 0.20; Kind: 4; LenCm: 0;  Real: False; Score: 0; Name: '轻微起毛'),
    (Panel: 1; FX: 0.30; FY: 0.66; Kind: 1; LenCm: 8;  Real: True;  Score: 1; Name: '色条 8cm'),
    (Panel: 1; FX: 0.74; FY: 0.30; Kind: 4; LenCm: 0;  Real: False; Score: 0; Name: '极小红点'),
    (Panel: 2; FX: 0.22; FY: 0.28; Kind: 3; LenCm: 12; Real: True;  Score: 1; Name: '稀密路 12cm'),
    (Panel: 2; FX: 0.66; FY: 0.62; Kind: 5; LenCm: 0;  Real: False; Score: 0; Name: '正常结头'),
    (Panel: 3; FX: 0.26; FY: 0.70; Kind: 5; LenCm: 0;  Real: True;  Score: 1; Name: '结头超限'),
    (Panel: 3; FX: 0.58; FY: 0.24; Kind: 4; LenCm: 0;  Real: False; Score: 0; Name: '布边卷边'),
    (Panel: 3; FX: 0.82; FY: 0.58; Kind: 4; LenCm: 0;  Real: False; Score: 0; Name: '正常色差'));

{ ------------------------------------------------------------------ form --- }

procedure TLayaFabricForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FEraseMode := True;
  FBrushOn := False;
  FDragging := False;
  FDirty := 0;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '验布机 · 哪一处该记分（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  BuildUi;
  ResetMarks;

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

  UpdateKpi;
  LogLine(Format('cloth      : 4 段 10 m, 机器预标 %d 处, 该记分 %d 处 %d 分, %.1f/百平方码, %s',
    [NDEF, KeptCount, KeptScore, ScorePer100, GradeText]));

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaFabricForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaFabricForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FCloth);
  FreeAndNil(FBase);
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaFabricForm.BuildUi;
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
      Caption := '验布机 · 哪一处该记分';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：机器预标 9 处，真正该记分的只有 4 处——其余是标准内的轻微起毛、色点和正常结头。擦错一个真疵，这卷布就从二等掉到等外。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在布面上按住鼠标划过橙框 → 擦掉误报（默认模式）→ ② 点【切到补标】→ 划过漏掉的真疵可补回来 → ③ 点【让 laya 判等级】→ 看模型给放行/降等/复验，与本机四分制对不对得上';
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
      Caption := '布面（10 m × 150 cm 抽检段；橙虚框=机器预标，绿框=已确认记分）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgCloth := TImage.Create(Self);
  with imgCloth do
    begin
      Parent := pnlStage; Left := 10; Top := 34; Width := 880; Height := 540;
      OnMouseDown := ClothMouseDown;
      OnMouseMove := ClothMouseMove;
      OnMouseUp := ClothMouseUp;
    end;

  lblKpiCap1 := TLabel.Create(Self);
  with lblKpiCap1 do
    begin
      Parent := pnlRight; Left := 16; Top := 10; Width := 140; Height := 18;
      Caption := '机器预标'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi1 := TLabel.Create(Self);
  with lblKpi1 do
    begin
      Parent := pnlRight; Left := 16; Top := 26; Width := 140; Height := 28;
      Caption := '--'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblKpiCap2 := TLabel.Create(Self);
  with lblKpiCap2 do
    begin
      Parent := pnlRight; Left := 168; Top := 10; Width := 150; Height := 18;
      Caption := '确认记分'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi2 := TLabel.Create(Self);
  with lblKpi2 do
    begin
      Parent := pnlRight; Left := 168; Top := 26; Width := 152; Height := 28;
      Caption := '--'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_GOOD;
    end;
  lblKpiCap3 := TLabel.Create(Self);
  with lblKpiCap3 do
    begin
      Parent := pnlRight; Left := 16; Top := 62; Width := 300; Height := 18;
      Caption := '四分制评分（每 100 平方码，≤20 为一等）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi3 := TLabel.Create(Self);
  with lblKpi3 do
    begin
      Parent := pnlRight; Left := 16; Top := 78; Width := 300; Height := 26;
      Caption := '--'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;
  lblKpiCap4 := TLabel.Create(Self);
  with lblKpiCap4 do
    begin
      Parent := pnlRight; Left := 16; Top := 110; Width := 300; Height := 18;
      Caption := '本机定等'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi4 := TLabel.Create(Self);
  with lblKpi4 do
    begin
      Parent := pnlRight; Left := 16; Top := 126; Width := 300; Height := 26;
      Caption := '--'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;

  lblScoreCap := TLabel.Create(Self);
  with lblScoreCap do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 150; Height := 18;
      Caption := '已擦框数'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblScore := TLabel.Create(Self);
  with lblScore do
    begin
      Parent := pnlRight; Left := 150; Top := 166; Width := 160; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblGradeCap := TLabel.Create(Self);
  with lblGradeCap do
    begin
      Parent := pnlRight; Left := 16; Top := 188; Width := 150; Height := 18;
      Caption := '本机建议'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblGrade := TLabel.Create(Self);
  with lblGrade do
    begin
      Parent := pnlRight; Left := 150; Top := 188; Width := 170; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblMissCap := TLabel.Create(Self);
  with lblMissCap do
    begin
      Parent := pnlRight; Left := 16; Top := 210; Width := 150; Height := 18;
      Caption := '漏检'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblMiss := TLabel.Create(Self);
  with lblMiss do
    begin
      Parent := pnlRight; Left := 150; Top := 210; Width := 170; Height := 18;
      Caption := '--'; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;

  btnMode := TButton.Create(Self);
  with btnMode do
    begin
      Parent := pnlRight; Left := 16; Top := 244; Width := 146; Height := 30;
      Caption := '切到补标'; OnClick := btnModeClick;
    end;
  btnReset := TButton.Create(Self);
  with btnReset do
    begin
      Parent := pnlRight; Left := 172; Top := 244; Width := 146; Height := 30;
      Caption := '复位重来'; OnClick := btnResetClick;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 282; Width := 146; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 172; Top := 282; Width := 146; Height := 30;
      Caption := '让 laya 判等级'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 324; Width := 302; Height := 112; AutoSize := False;
      Caption := '（点【让 laya 判等级】后，模型给一等放行 / 降等 / 复验）';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 442; Width := 302; Height := 130; AutoSize := False;
      Caption := '口径：断经 25cm 记 1 分，色条 8cm 记 1 分，稀密路 12cm 记 1 分，' +
        '结头 1 个记 1 分，合计 4 分；抽检面积 10m × 1.5m = 17.94 平方码，' +
        '折 22.3 分/百平方码 → 二等。' + sLineBreak +
        '擦掉误报不改分数（它们本来就 0 分），但漏擦会让分数虚高、白白降等；' +
        '把真疵擦掉会算漏检，比降等更麻烦。';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;
end;

procedure TLayaFabricForm.LayoutStage;
begin
  if (imgCloth = nil) or (pnlStage = nil) then Exit;
  imgCloth.Left := 10;
  imgCloth.Top := 34;
  imgCloth.Width := pnlStage.ClientWidth - 20;
  imgCloth.Height := pnlStage.ClientHeight - 46;
  if imgCloth.Height < 340 then imgCloth.Height := 340;
  BuildBase;
  DrawCloth;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaFabricForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ---------------------------------------------------------------- cloth --- }

function TLayaFabricForm.PanelRect(Panel: Integer): TRect;
var
  W, H, cw, ch, gap, mx, my: Integer;
begin
  if (imgCloth = nil) or (imgCloth.Width < 20) then
    begin
      Result := Rect(0, 0, 1, 1);
      Exit;
    end;
  W := imgCloth.Width;
  H := imgCloth.Height;
  gap := 14;
  mx := 16;
  my := 14;
  cw := (W - mx * 2 - gap) div 2;
  ch := (H - my * 2 - gap - 16) div 2;   // 底部留刻度尺
  Result := Rect(mx + (Panel mod 2) * (cw + gap),
                 my + (Panel div 2) * (ch + gap),
                 mx + (Panel mod 2) * (cw + gap) + cw,
                 my + (Panel div 2) * (ch + gap) + ch);
end;

function TLayaFabricForm.DefectPoint(I: Integer): TPoint;
var
  R: TRect;
begin
  R := PanelRect(Defs[I].Panel);
  Result := Point(R.Left + Round((R.Right - R.Left) * Defs[I].FX),
                  R.Top + Round((R.Bottom - R.Top) * Defs[I].FY));
end;

procedure TLayaFabricForm.BuildBase;
var
  i, j, cx1: Integer;
  R, CR: TRect;
begin
  if (imgCloth = nil) or (imgCloth.Width < 20) then Exit;
  FreeAndNil(FBase);
  FBase := TBitmap.Create;
  FBase.Width := imgCloth.Width;
  FBase.Height := imgCloth.Height;

  FBase.Canvas.Brush.Color := CL_BG;
  FBase.Canvas.FillRect(Rect(0, 0, FBase.Width, FBase.Height));

  for i := 0 to 3 do
    begin
      R := PanelRect(i);
      LVCard(FBase.Canvas, R, CL_CLOTH, $00BCCED6, 6);
      CR := Rect(R.Left + 3, R.Top + 3, R.Right - 3, R.Bottom - 3);
      FBase.Canvas.Brush.Color := $00D8EAF1;
      FBase.Canvas.FillRect(CR);
      C2Weave(FBase.Canvas, CR, 6, 1, $00D8EAF1, $00BCD2DC);
      // 纬线：横向淡线，让布面像织物而不是斜纹纸
      FBase.Canvas.Pen.Color := $00C8DCE6;
      j := CR.Top + 3;
      while j < CR.Bottom do
        begin
          FBase.Canvas.MoveTo(CR.Left, j);
          FBase.Canvas.LineTo(CR.Right, j);
          Inc(j, 4);
        end;
      C2Grain(FBase.Canvas, CR, 26, $00A4BCC8, 991 + i);

      FBase.Canvas.Pen.Color := $00AEC5CF;
      FBase.Canvas.Pen.Width := 1;
      FBase.Canvas.MoveTo(R.Left + 10, R.Top + 3);
      FBase.Canvas.LineTo(R.Left + 10, R.Bottom - 3);
      FBase.Canvas.MoveTo(R.Right - 10, R.Top + 3);
      FBase.Canvas.LineTo(R.Right - 10, R.Bottom - 3);

      LVText(FBase.Canvas, R.Left + 16, R.Top + 6,
        Format('第 %d 段  %.1f–%.1f m', [i + 1, i * 2.5, (i + 1) * 2.5]), $008098A0, 8, False);
      LVTextRight(FBase.Canvas, R.Right - 16, R.Top + 6, '门幅 150 cm', $008098A0, 8);

      // 每 50 cm 一条淡米标线，让布面有尺度感
      FBase.Canvas.Pen.Color := $00D8CEC0;
      for j := 1 to 4 do
        begin
          cx1 := R.Left + Round((R.Right - R.Left) * j / 5);
          FBase.Canvas.MoveTo(cx1, R.Top + 20);
          FBase.Canvas.LineTo(cx1, R.Bottom - 16);
        end;
    end;

  LVText(FBase.Canvas, 16, FBase.Height - 17, '0 m', CL_MUTE, 8);
  LVTextRight(FBase.Canvas, FBase.Width - 16, FBase.Height - 17, '10 m（抽检）', CL_MUTE, 8);
end;

procedure TLayaFabricForm.DrawCloth;
var
  i, j, cx, cy, lenPx: Integer;
  R, DR: TRect;
  p: TPoint;
begin
  if (FBase = nil) or (imgCloth = nil) then Exit;
  if FCloth = nil then FCloth := TBitmap.Create;
  FCloth.Width := FBase.Width;
  FCloth.Height := FBase.Height;
  FCloth.Canvas.Draw(0, 0, FBase);
  FCloth.Canvas.Font.Name := 'Microsoft YaHei UI';
  FCloth.Canvas.Font.Size := 8;

  for i := 0 to NDEF - 1 do
    begin
      R := PanelRect(Defs[i].Panel);
      lenPx := Round((R.Right - R.Left) * Defs[i].LenCm / PANEL_LEN_CM);
      if lenPx < 22 then lenPx := 22;
      p := DefectPoint(i);
      DR := Rect(p.X - lenPx div 2, p.Y - 12, p.X + lenPx div 2, p.Y + 12);
      cx := (DR.Left + DR.Right) div 2;
      cy := (DR.Top + DR.Bottom) div 2;

      // 疵点本体
      FCloth.Canvas.Pen.Width := 1;
      case Defs[i].Kind of
        0:
          begin
            FCloth.Canvas.Brush.Color := clWhite;
            FCloth.Canvas.Pen.Color := $00504030;
            FCloth.Canvas.Ellipse(cx - 8, cy - 8, cx + 8, cy + 8);
          end;
        1:
          begin
            FCloth.Canvas.Brush.Color := $00687898;
            FCloth.Canvas.FillRect(Rect(DR.Left, cy - 4, DR.Right, cy + 4));
          end;
        2:
          begin
            FCloth.Canvas.Pen.Color := $00506080;
            FCloth.Canvas.Pen.Width := 2;
            FCloth.Canvas.MoveTo(cx, cy - 16);
            FCloth.Canvas.LineTo(cx, cy + 16);
            FCloth.Canvas.Pen.Color := $008090A8;
            FCloth.Canvas.MoveTo(cx + 4, cy - 12);
            FCloth.Canvas.LineTo(cx + 4, cy + 12);
            FCloth.Canvas.Pen.Width := 1;
          end;
        3:
          begin
            FCloth.Canvas.Pen.Color := $00A89C82;
            j := cy - 8;
            while j < cy + 8 do
              begin
                FCloth.Canvas.MoveTo(DR.Left, j);
                FCloth.Canvas.LineTo(DR.Right, j);
                Inc(j, 3);
              end;
          end;
        4:
          begin
            FCloth.Canvas.Brush.Color := $00C8BEA6;
            FCloth.Canvas.Pen.Color := $00D8CEB8;
            FCloth.Canvas.Ellipse(cx - 10, cy - 7, cx + 10, cy + 7);
          end;
        5:
          begin
            FCloth.Canvas.Brush.Color := $00605848;
            FCloth.Canvas.Pen.Color := $00605848;
            FCloth.Canvas.Ellipse(cx - 4, cy - 4, cx + 4, cy + 4);
            FCloth.Canvas.MoveTo(cx - 7, cy); FCloth.Canvas.LineTo(cx + 7, cy);
            FCloth.Canvas.MoveTo(cx, cy - 7); FCloth.Canvas.LineTo(cx, cy + 7);
          end;
      end;

      if FMarked[i] then
        begin
          FCloth.Canvas.Pen.Color := CL_GOOD;
          FCloth.Canvas.Pen.Width := 2;
          FCloth.Canvas.Brush.Style := bsClear;
          FCloth.Canvas.Rectangle(DR.Left - 5, DR.Top - 5, DR.Right + 5, DR.Bottom + 5);
          FCloth.Canvas.Brush.Style := bsSolid;
          FCloth.Canvas.Pen.Width := 1;
          FCloth.Canvas.MoveTo(DR.Left - 2, DR.Top - 8);
          FCloth.Canvas.LineTo(DR.Left + 3, DR.Top - 3);
          FCloth.Canvas.LineTo(DR.Left + 11, DR.Top - 13);
          LVChip(FCloth.Canvas, DR.Left, DR.Bottom + 6,
            Format('%d 分', [Defs[i].Score]), LVLight(CL_GOOD, 0.84), CL_GOOD, 7);
        end
      else
        begin
          FCloth.Canvas.Pen.Color := $002880E0;
          FCloth.Canvas.Pen.Style := psDot;
          FCloth.Canvas.Brush.Style := bsClear;
          FCloth.Canvas.Rectangle(DR.Left - 5, DR.Top - 5, DR.Right + 5, DR.Bottom + 5);
          FCloth.Canvas.Brush.Style := bsSolid;
          FCloth.Canvas.Pen.Style := psSolid;
          LVChip(FCloth.Canvas, DR.Left, DR.Bottom + 6, '机器预标', $00E8F0FA, $002880E0, 7);
        end;

      if (not FMarked[i]) and Defs[i].Real and ((FDirty and (1 shl i)) <> 0) then
        begin
          FCloth.Canvas.Pen.Color := CL_BAD;
          FCloth.Canvas.Pen.Width := 2;
          FCloth.Canvas.Brush.Style := bsClear;
          FCloth.Canvas.Ellipse(DR.Left - 12, DR.Top - 12, DR.Right + 12, DR.Bottom + 12);
          FCloth.Canvas.Brush.Style := bsSolid;
          FCloth.Canvas.Pen.Width := 1;
          LVText(FCloth.Canvas, DR.Left - 6, DR.Bottom + 26, '漏检！', CL_BAD, 8, True);
        end;
    end;

  if FBrushOn then
    begin
      FCloth.Canvas.Pen.Color := $00707070;
      FCloth.Canvas.Pen.Style := psDot;
      FCloth.Canvas.Brush.Style := bsClear;
      FCloth.Canvas.Ellipse(FBrush.X - 18, FBrush.Y - 18, FBrush.X + 18, FBrush.Y + 18);
      FCloth.Canvas.Brush.Style := bsSolid;
      FCloth.Canvas.Pen.Style := psSolid;
    end;

  imgCloth.Picture.Bitmap.Assign(FCloth);
end;

{ ---------------------------------------------------------------- score --- }

function TLayaFabricForm.KeptCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NDEF - 1 do
    if FMarked[i] then Inc(Result);
end;

function TLayaFabricForm.MissedCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NDEF - 1 do
    if Defs[i].Real and (not FMarked[i]) and ((FDirty and (1 shl i)) <> 0) then Inc(Result);
end;

function TLayaFabricForm.KeptScore: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to NDEF - 1 do
    if FMarked[i] and Defs[i].Real then Inc(Result, Defs[i].Score);
end;

function TLayaFabricForm.AreaYd2: Double;
begin
  Result := 15.0 * 1.19599;   // 10 m × 1.5 m
end;

function TLayaFabricForm.ScorePer100: Double;
begin
  Result := KeptScore / AreaYd2 * 100.0;
end;

function TLayaFabricForm.GradeText: string;
var
  s: Double;
begin
  s := ScorePer100;
  if MissedCount > 0 then Result := '复验（有漏检）'
  else if s <= 20 then Result := '一等品'
  else if s <= 40 then Result := '二等品'
  else Result := '等外';
end;

function TLayaFabricForm.LocalKey: string;
begin
  if MissedCount > 0 then Result := 'recheck'
  else if ScorePer100 <= 20 then Result := 'release'
  else Result := 'downgrade';
end;

procedure TLayaFabricForm.ResetMarks;
var
  i: Integer;
begin
  for i := 0 to NDEF - 1 do FMarked[i] := True;
  FDirty := 0;
  DrawCloth;
  UpdateKpi;
end;

procedure TLayaFabricForm.UpdateKpi;
var
  cleared: Integer;
begin
  cleared := NDEF - KeptCount;
  lblKpi1.Caption := Format('%d 处', [NDEF]);
  lblKpi2.Caption := Format('%d 处 / %d 分', [KeptCount, KeptScore]);
  lblKpi3.Caption := Format('%.1f 分', [ScorePer100]);
  lblKpi4.Caption := GradeText;
  lblScore.Caption := Format('%d 处', [cleared]);
  if MissedCount > 0 then
    lblMiss.Caption := Format('%d 处真疵被擦掉', [MissedCount])
  else
    lblMiss.Caption := '0 处';
  lblMiss.Font.Color := CL_BAD;
  lblGradeCap.Caption := '离一等线';
  if MissedCount > 0 then
    lblGrade.Caption := '先补真疵'
  else if ScorePer100 <= 20 then
    lblGrade.Caption := Format('余 %.1f 分', [20 - ScorePer100])
  else
    lblGrade.Caption := Format('超 %.1f 分', [ScorePer100 - 20]);
  if ScorePer100 > 20 then lblKpi3.Font.Color := CL_BAD else lblKpi3.Font.Color := CL_GOOD;
  if (ScorePer100 > 20) or (MissedCount > 0) then lblKpi4.Font.Color := CL_BAD
  else lblKpi4.Font.Color := CL_GOOD;
end;

procedure TLayaFabricForm.ShowDefect(I: Integer; const AText: string);
begin
  LogLine(Format('%s : %s（%s）', [AText, Defs[I].Name, IfThen(Defs[I].Real, '真疵', '标准内')]));
end;

{ ---------------------------------------------------------------- mouse --- }

procedure TLayaFabricForm.ApplyBrush(X, Y: Integer);
var
  i, dx, dy: Integer;
  p: TPoint;
  changed: Boolean;
begin
  changed := False;
  for i := 0 to NDEF - 1 do
    begin
      p := DefectPoint(i);
      dx := p.X - X;
      dy := p.Y - Y;
      if dx * dx + dy * dy <= 20 * 20 then
        begin
          if FEraseMode then
            begin
              if FMarked[i] then
                begin
                  FMarked[i] := False;
                  if Defs[i].Real then FDirty := FDirty or (1 shl i);
                  ShowDefect(i, IfThen(Defs[i].Real, 'erase-hit', 'erase'));
                  changed := True;
                end;
            end
          else
            begin
              if not FMarked[i] then
                begin
                  FMarked[i] := True;
                  ShowDefect(i, 'mark');
                  changed := True;
                end;
            end;
        end;
    end;
  if changed then
    begin
      DrawCloth;
      UpdateKpi;
    end;
end;

procedure TLayaFabricForm.ClothMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := True;
  FBrush := Point(X, Y);
  FBrushOn := True;
  ApplyBrush(X, Y);
  DrawCloth;
end;

procedure TLayaFabricForm.ClothMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  FBrush := Point(X, Y);
  FBrushOn := True;
  if FDragging then ApplyBrush(X, Y);
  DrawCloth;
end;

procedure TLayaFabricForm.ClothMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  FDragging := False;
  LogLine(Format('state      : 保留 %d 处 %d 分，评分 %.1f/百平方码，定等 %s，漏检 %d',
    [KeptCount, KeptScore, ScorePer100, GradeText, MissedCount]));
end;

procedure TLayaFabricForm.btnModeClick(Sender: TObject);
begin
  FEraseMode := not FEraseMode;
  if FEraseMode then btnMode.Caption := '切到补标'
  else btnMode.Caption := '切到擦除';
  LogLine('mode       : ' + IfThen(FEraseMode, '擦除误报', '补标漏检'));
end;

procedure TLayaFabricForm.btnResetClick(Sender: TObject);
begin
  ResetMarks;
  LogLine('reset      : 回到机器预标原样');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaFabricForm.AttachService;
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

procedure TLayaFabricForm.AttachWork;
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

procedure TLayaFabricForm.AttachDone;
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

procedure TLayaFabricForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaFabricForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按四分制：' +
        Format('%.1f 分/百平方码，%s。', [ScorePer100, GradeText]);
      Exit;
    end;

  state := Format(
    'Inspection of one ten metre fabric sample, 150 cm wide, four point system. ' +
    'Machine pre-marked %d places. After the inspector reviewed them, %d marks remain, ' +
    '%d real defects were erased by mistake and are now missed, ' +
    'and the remaining marks score %d points. Sample area 17.94 square yards, ' +
    'so the score is %.1f points per 100 square yards. First quality allows 20. ' +
    'Question: should this roll be released as first quality, downgraded to second, ' +
    'or sent back for re-inspection? Answer release, downgrade or recheck.',
    [NDEF, KeptCount, MissedCount, KeptScore, ScorePer100]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide the disposition of this fabric roll under the four point system.');
  LayaChoiceOption(FQuestions.O['disposition'], 'release', 'Release as first quality');
  LayaChoiceOption(FQuestions.O['disposition'], 'downgrade', 'Downgrade to second quality');
  LayaChoiceOption(FQuestions.O['disposition'], 'recheck', 'Send back for re-inspection');

  LogLine(Format('advice     : local=%s (kept %d, missed %d, %.1f per 100 yd2)',
    [LocalKey, KeptCount, MissedCount, ScorePer100]));
  lblAdvice.Caption := '（laya 正在看这卷布的分数与漏检…）';
  TLayaBusy.Show(Self, '正在判等级…', '模型看分数、漏检与面积口径');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaFabricForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaFabricForm.AdviceDone;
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
      lblAdvice.Caption := '模型没给出结论。本机按四分制：' + GradeText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '一致 → 按这个处置走，单据上写清分数与漏检数。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以四分制分数为准。' + sLineBreak +
      '客户认的是每百平方码的分数，不是模型的口气。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaFabricForm.SaveStatsCsv;
var
  sl: TStringList;
  i, realCnt: Integer;
begin
  realCnt := 0;
  for i := 0 to NDEF - 1 do
    if Defs[i].Real then Inc(realCnt);
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('defects|%d', [NDEF]));
    sl.Add(Format('real_defects|%d', [realCnt]));
    sl.Add(Format('kept_marks|%d', [KeptCount]));
    sl.Add(Format('cleared_marks|%d', [NDEF - KeptCount]));
    sl.Add(Format('kept_score|%d', [KeptScore]));
    sl.Add(Format('area_yd2|%.2f', [AreaYd2]));
    sl.Add(Format('score_per_100yd2|%.1f', [ScorePer100]));
    sl.Add('grade|' + GradeText);
    sl.Add(Format('missed|%d', [MissedCount]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaFabricForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaFabricForm.TimerTick(Sender: TObject);
var
  i: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      for i := 0 to NDEF - 1 do
        if not Defs[i].Real then FMarked[i] := False;
      DrawCloth;
      UpdateKpi;
      Update;
      Application.ProcessMessages;
      Update;
      LogLine(Format('selftest   : 擦掉误报后保留 %d 处 %d 分，%.1f/百平方码，%s',
        [KeptCount, KeptScore, ScorePer100, GradeText]));
      SaveStatsCsv;
      Close;
    end;
end;

end.
