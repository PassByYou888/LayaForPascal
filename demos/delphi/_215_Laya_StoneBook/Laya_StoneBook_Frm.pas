unit Laya_StoneBook_Frm;
// ============================================================================
//  _215_Laya_StoneBook - 岩板对花 · 缝对不上差几毫米（VCL）
//
//  Why this demo exists: 岩板 / 大理石大板做"对开拼花"（book match）时，
//  两张板是镜像切开的，纹理要在中缝处接得上。车间里只能靠老师傅眯着眼看，
//  "差一点点"到底是 2 mm 还是 8 mm、要不要重新修边，没人说得清。
//  这里把两张板真的按纹理场渲染出来，拖一下就错位，缝上直接算：
//  横向错位、竖向错位、接缝色差、吻合度，再给"直接拼 / 修边 / 换板"。
//
//  Files next to the exe:
//      _215_Laya_StoneBook_service.json
//      _215_Laya_StoneBook_run.log
//      _215_Laya_StoneBook_stats.csv
//      _215_Laya_StoneBook_screen.png
//
//  Command line: -selftest  按预设错位出一张，自动对花，截图，退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}
{$POINTERMATH ON}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  SLAB_W = 380;
  SLAB_H = 460;
  IMG_W = 760;
  IMG_H = 460;
  CURVE_H = 84;
  FW = 820;
  FH = 620;
  MM_PER_PX = 2.0;

type
  TLayaStoneForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnZeroClick(Sender: TObject);
    procedure btnNewSlabClick(Sender: TObject);
    procedure btnMirrorClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure StageMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure StageMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure StageMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FField: array[0..FW - 1, 0..FH - 1] of Byte;
    FRaw, FCurve: TBitmap;
    FSeed, FDx, FDy: Integer;
    FMirror: Boolean;
    FDragging: Boolean;
    FDragX, FDragY: Integer;
    FSeamCost: Double;          // 0..255 的灰度差
    FShiftPx: Integer;          // 竖向错位（像素）
    FFit: Integer;              // 吻合度 0..100
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblCurveCap: TLabel;
    imgSlab, imgCurve: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnAuto, btnZero, btnNew, btnMirror, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutStage;
    procedure GenField(const Seed: Integer);
    function  SampleField(const X, Y: Integer): Byte;
    function  LeftAt(const X, Y: Integer): Byte;
    function  RightAt(const X, Y: Integer): Byte;
    function  CostAt(const Dx, Dy: Integer): Double;
    procedure Measure;
    procedure Render;
    procedure RenderCurve;
    procedure DrawLoupe(DC: TCanvas);
    procedure UpdateKpi;
    procedure AutoAlign;
    function  LocalKey: string;
    function  VerdictText: string;
    function  SgnMm(const Px: Integer): string;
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
  LayaStoneForm: TLayaStoneForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020D0;

{ ---------------------------------------------------------------- 纹理场 --- }

function HashI(X, Y, Seed: Integer): Double;
var
  h: Integer;
begin
  h := X * 374761393 + Y * 668265263 + Seed * 1442695041;
  h := (h xor (h shr 13)) * 1274126177;
  h := h xor (h shr 16);
  Result := (h and $7FFFFFFF) / $7FFFFFFF;
end;

function ValueNoise(const X, Y: Double; const Seed: Integer): Double;
var
  xi, yi: Integer;
  fx, fy, u, v, a, b, c, d: Double;
begin
  xi := Floor(X); yi := Floor(Y);
  fx := X - xi; fy := Y - yi;
  u := fx * fx * (3 - 2 * fx);
  v := fy * fy * (3 - 2 * fy);
  a := HashI(xi, yi, Seed);
  b := HashI(xi + 1, yi, Seed);
  c := HashI(xi, yi + 1, Seed);
  d := HashI(xi + 1, yi + 1, Seed);
  Result := (a + (b - a) * u) + ((c + (d - c) * u) - (a + (b - a) * u)) * v;
end;

function Fbm(const X, Y: Double; const Seed: Integer): Double;
var
  s, amp, f: Double;
  i: Integer;
begin
  s := 0; amp := 1; f := 1;
  for i := 0 to 3 do
    begin
      s := s + amp * ValueNoise(X * f, Y * f, Seed + i * 17);
      amp := amp * 0.5;
      f := f * 2.03;
    end;
  Result := s / 1.875;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaStoneForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  FSeed := 20261209;
  // 开局：右板被推了 9 px（18 mm）、往下 6 px（12 mm）—— 典型"看着还行"的错位
  FDx := 9;
  FDy := -6;
  FMirror := True;
  FDragging := False;

  Caption := '岩板对花 · 缝对不上差几毫米（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;
  KeyPreview := True;
  OnKeyDown := FormKeyDown;

  GenField(FSeed);
  Measure;

  BuildUi;
  Render;
  RenderCurve;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  UpdateKpi;
  LogLine(Format('slab       : 两张 760 × 920 mm 岩板对开，镜像拼花；开局错位 dx %.0f mm / dy %.0f mm，吻合度 %d%%',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FFit]));


  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaStoneForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    try
      if not (FSelfTest and FCaptured) then
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
    except
      on E: Exception do LogLine('screen error: ' + E.Message);
    end;
    if FLog <> nil then FLog.Write_('---- shut-down ----');
  finally
    if FTimer <> nil then FTimer.Enabled := False;
  end;
end;

procedure TLayaStoneForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FRaw);
  FreeAndNil(FCurve);
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaStoneForm.BuildUi;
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
      Caption := '岩板对花 · 缝对不上差几毫米';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：岩板/大理石对开拼花，两张镜像切开的板纹理要在中缝接上。差 2 mm 能修边，差 8 mm 只能换板——这里把错位画出来、量出来。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 按住右半边板拖动 = 挪板（方向键 1 px、Shift+方向 5 px、空格归零）→ ② 看缝上放大镜与下方错位曲线 → ③ 点【自动对花】让它自己找最贴合的位置 → ④ 点【让 laya 判能不能拼】';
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

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 100; Width := 900; Height := 600;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 8; Width := 760; Height := 18; AutoSize := False;
      Caption := '拼花预览（1 px = 2 mm）· 左板固定，右板可拖；虚线 = 中缝，圆圈 = 6× 放大镜';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgSlab := TImage.Create(Self);
  with imgSlab do
    begin
      Parent := pnlStage; Left := 10; Top := 30; Width := IMG_W; Height := IMG_H;
      Stretch := False; Proportional := False; Cursor := crSizeAll;
      OnMouseDown := StageMouseDown;
      OnMouseMove := StageMouseMove;
      OnMouseUp := StageMouseUp;
    end;
  lblCurveCap := TLabel.Create(Self);
  with lblCurveCap do
    begin
      Parent := pnlStage; Left := 12; Top := 498; Width := 760; Height := 16; AutoSize := False;
      Caption := '接缝逐行色差（橙线 = 左右板在中缝处的灰度差；越低越接得上，峰值处就是纹理断开的地方）';
      Font.Size := 8; Font.Color := CL_MUTE;
    end;
  imgCurve := TImage.Create(Self);
  with imgCurve do
    begin
      Parent := pnlStage; Left := 10; Top := 516; Width := IMG_W; Height := CURVE_H;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 918; Top := 100; Width := 310; Height := 600;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '接缝错位'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := ''; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 66; Caption := '竖向错位（纹理滞后）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 84; Caption := ''; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 118; Caption := '接缝色差（灰度）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 136; Caption := ''; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 170; Caption := '吻合度'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 188; Caption := ''; Font.Size := 15; Font.Style := [fsBold]; Font.Color := CL_ACC; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 222; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do begin Parent := pnlRight; Left := 16; Top := 240; Width := 280; Height := 24; AutoSize := False; Caption := ''; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC; end;

  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 16; Top := 274; Width := 130; Height := 30;
      Caption := '自动对花'; OnClick := btnAutoClick; Font.Size := 9;
    end;
  btnZero := TButton.Create(Self);
  with btnZero do
    begin
      Parent := pnlRight; Left := 154; Top := 274; Width := 130; Height := 30;
      Caption := '归零'; OnClick := btnZeroClick; Font.Size := 9;
    end;
  btnNew := TButton.Create(Self);
  with btnNew do
    begin
      Parent := pnlRight; Left := 16; Top := 310; Width := 130; Height := 30;
      Caption := '换一块板'; OnClick := btnNewSlabClick; Font.Size := 9;
    end;
  btnMirror := TButton.Create(Self);
  with btnMirror do
    begin
      Parent := pnlRight; Left := 154; Top := 310; Width := 130; Height := 30;
      Caption := '切顺花'; OnClick := btnMirrorClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 346; Width := 130; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 154; Top := 346; Width := 130; Height := 30;
      Caption := '让 laya 判能不能拼'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 386; Width := 282; Height := 62; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，"拼不拼"按缝上的毫米数定）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 452; Width := 282; Height := 108; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := CL_MUTE;
      Caption := '口径：吻合度 = 100 × (1 − 接缝平均灰度差/50)，再按对位误差扣分。' +
        '≥85 直接拼；70–84 修边 1–2 mm 后复对；<70 换板或改排版。' +
        '放大镜里看的是中缝两侧各 12 px（24 mm）的真实纹理，不是示意图。';
    end;
end;

procedure TLayaStoneForm.LayoutStage;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 172;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaStoneForm.FormResize(Sender: TObject);
begin
  LayoutStage;
end;

{ ------------------------------------------------------------------ 纹理 --- }

procedure TLayaStoneForm.GenField(const Seed: Integer);
var
  x, y, k: Integer;
  v, d, yy, amp, w: Double;
  vein: array[0..2] of Double;
begin
  for x := 0 to FW - 1 do
    for y := 0 to FH - 1 do
      begin
        // 底：大块云纹 + 细颗粒
        v := 238 + (Fbm(x / 46, y / 46, Seed) - 0.5) * 34;
        v := v + (Fbm(x / 9, y / 9, Seed + 91) - 0.5) * 13;
        // 云状暗斑（岩板上的"雾"）
        v := v - Max(0, Fbm(x / 130, y / 130, Seed + 11) - 0.54) * 150;
        // 五条主脉：宽窄不一，走向各自摆
        for k := 0 to 4 do
          begin
            case k of
              0: begin yy := 60 + 40 * Sin(x * 0.0031 + 0.4); amp := 86; w := 9.0; end;
              1: begin yy := 170 + 52 * Sin(x * 0.0024 + 2.2); amp := 104; w := 13.0; end;
              2: begin yy := 300 + 66 * Sin(x * 0.0027 + 3.7) + 24 * Sin(x * 0.0091 + 0.9); amp := 96; w := 11.0; end;
              3: begin yy := 420 + 44 * Sin(x * 0.0038 + 5.1); amp := 78; w := 7.5; end;
            else
              begin yy := 520 + 36 * Sin(x * 0.0044 + 1.8) + 20 * Sin(x * 0.0121 + 3.3); amp := 92; w := 10.0; end;
            end;
            yy := yy + (Fbm(x / 65, y / 65, Seed + 7 + k * 13) - 0.5) * 54;
            d := Abs(y - yy);
            vein[k] := Exp(-Sqr(d / w)) * amp;
          end;
        v := v - vein[0] - vein[1] - vein[2] - vein[3] - vein[4];
        // 支脉：细而断续
        v := v - Max(0, Fbm(x / 26, y / 26, Seed + 55) - 0.60) * 120;
        FField[x, y] := Round(Max(96, Min(250, v)));
      end;
end;

function TLayaStoneForm.SampleField(const X, Y: Integer): Byte;
var
  cx, cy: Integer;
begin
  cx := Max(0, Min(FW - 1, X));
  cy := Max(0, Min(FH - 1, Y));
  Result := FField[cx, cy];
end;

function TLayaStoneForm.LeftAt(const X, Y: Integer): Byte;
begin
  Result := SampleField(X, Y);
end;

function TLayaStoneForm.RightAt(const X, Y: Integer): Byte;
var
  fx: Integer;
begin
  // 右板相对屏幕 x（0..SLAB_W-1）：镜像拼花取场里的镜像位置，顺花取连续位置
  if FMirror then
    fx := 2 * SLAB_W - 1 - X + FDx
  else
    fx := SLAB_W + X + FDx;
  Result := SampleField(fx, Y + FDy);
end;

function TLayaStoneForm.CostAt(const Dx, Dy: Integer): Double;
var
  x, y, k, fx: Integer;
  s: Double;
  n: Integer;
begin
  s := 0; n := 0;
  for y := 6 to SLAB_H - 7 do
    for k := 0 to 7 do
      begin
        if FMirror then fx := 2 * SLAB_W - 1 - (SLAB_W + k) + Dx
        else fx := SLAB_W + (SLAB_W + k) + Dx;
        s := s + Abs(SampleField(SLAB_W - 1 - k, y) - SampleField(fx, y + Dy));
        Inc(n);
      end;
  Result := s / Max(1, n);
end;

procedure TLayaStoneForm.Measure;
var
  dx, dy, bestS, s: Integer;
  c, best: Double;
begin
  // 先用当前摆位量接缝差
  FSeamCost := CostAt(FDx, FDy);

  // 竖向错位：在 ±10 px 内找让缝最接得上的一段（纹理滞后量）
  bestS := 0; best := 1E9;
  for s := -10 to 10 do
    begin
      c := CostAt(FDx, FDy + s);
      if c < best then begin best := c; bestS := s; end;
    end;
  // 竖向错位 = 为了让纹理接上需要补偿的像素（正 = 右板还要往上推）
  FShiftPx := -bestS;

  // 吻合度：缝上灰度差 + 对位偏差，两样都算，别让"纹理碰巧接上"骗过
  dx := FDx; dy := FDy;
  FFit := Round(100 - Min(60, FSeamCost * 1.6) - Min(35, (Abs(dx) + Abs(dy)) * 2.5));
  FFit := Max(0, Min(100, FFit));
end;



{ ------------------------------------------------------------------- 画 --- }

procedure TLayaStoneForm.Render;
var
  px, py, v, fx: Integer;
  line: PRGBQuad;
  bmp: TBitmap;
  c: TCanvas;
  mx, my: Integer;
begin
  if FRaw = nil then
    begin
      FRaw := TBitmap.Create;
      FRaw.Width := IMG_W;
      FRaw.Height := IMG_H;
      FRaw.PixelFormat := pf32bit;
    end;
  bmp := FRaw;

  for py := 0 to IMG_H - 1 do
    begin
      line := PRGBQuad(bmp.ScanLine[py]);
      for px := 0 to IMG_W - 1 do
        begin
          if px < SLAB_W then
            v := LeftAt(px, py)
          else
            begin
              if FMirror then fx := 2 * SLAB_W - 1 - px + FDx
              else fx := px + FDx;
              v := SampleField(fx, py + FDy);
            end;
          line[px].rgbRed := v;
          line[px].rgbGreen := Max(0, v - 1);
          line[px].rgbBlue := Max(0, v - 8);
        end;
    end;

  c := bmp.Canvas;
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 8;
  c.Font.Style := [];
  c.Brush.Style := bsClear;

  // 中缝
  c.Pen.Color := $00FFFFFF;
  c.Pen.Width := 1;
  c.Pen.Style := psDash;
  c.MoveTo(SLAB_W, 0);
  c.LineTo(SLAB_W, IMG_H);
  c.Pen.Style := psSolid;

  // 上下左右的板边阴影，强调这是两张板
  c.Pen.Color := $00909090;
  c.Rectangle(0, 0, IMG_W, IMG_H);

  // 标签
  c.Font.Color := $00505050;
  c.TextOut(10, 8, '左板（固定）');
  c.TextOut(SLAB_W + 10, 8, '右板（可拖）' + IfThen(FMirror, ' · 镜像对花', ' · 顺花'));

  DrawLoupe(c);

  imgSlab.Picture.Bitmap := bmp;
end;

procedure TLayaStoneForm.DrawLoupe(DC: TCanvas);
var
  cx, cy, i, j, sx, sy, v, bestV, yy2: Integer;
  r, cell, n: Integer;
  buf: array[0..19, 0..19] of Byte;
  line: PRGBQuad;
  bmp: TBitmap;
begin
  bmp := FRaw;
  cx := SLAB_W;
  // 放大镜放在"缝上最暗的那一段"——那里一定有条脉过缝，错位看得最清楚
  cy := SLAB_H div 2;
  bestV := 999;
  for yy2 := 24 to SLAB_H - 25 do
    if SampleField(SLAB_W, yy2) < bestV then
      begin
        bestV := SampleField(SLAB_W, yy2);
        cy := yy2;
      end;
  cell := 5;
  n := 20;                      // 20 × 20 px 的原图 → 100 × 100 的放大镜
  r := n * cell div 2;



  // 先把 14×14 原像素读进缓冲，再画框、再放大——边画边读会把白框读进去
  for j := 0 to n - 1 do
    for i := 0 to n - 1 do
      begin
        sx := cx - n div 2 + i;
        sy := cy - n div 2 + j;
        if (sx < 0) or (sx >= IMG_W) or (sy < 0) or (sy >= IMG_H) then
          buf[i, j] := 240
        else
          begin
            line := PRGBQuad(bmp.ScanLine[sy]);
            buf[i, j] := line[sx].rgbRed;
          end;
      end;

  DC.Brush.Style := bsSolid;
  DC.Pen.Color := $00404040;
  DC.Pen.Width := 2;
  DC.Brush.Color := $00FFFFFF;
  DC.Rectangle(cx - r - 4, cy - r - 4, cx + r + 4, cy + r + 4);

  for j := 0 to n - 1 do
    for i := 0 to n - 1 do
      begin
        v := buf[i, j];
        DC.Brush.Color := RGB(v, Max(0, v - 1), Max(0, v - 8));
        DC.FillRect(Rect(cx - r + i * cell, cy - r + j * cell,
          cx - r + (i + 1) * cell, cy - r + (j + 1) * cell));
      end;

  // 放大镜里的中缝十字
  DC.Pen.Color := $0060A0FF;
  DC.Pen.Width := 1;
  DC.MoveTo(cx, cy - r);
  DC.LineTo(cx, cy + r);

  DC.Brush.Style := bsClear;
  DC.Font.Size := 8;
  DC.Font.Color := $00404040;
  DC.TextOut(cx + r + 8, cy - 10, '6× 中缝');
end;

procedure TLayaStoneForm.RenderCurve;
var
  x, y, i, n, ly, ry, d, base, fx: Integer;
  bmp: TBitmap;
  c: TCanvas;
  line: PRGBQuad;
  amp: Double;
begin
  if FCurve = nil then
    begin
      FCurve := TBitmap.Create;
      FCurve.Width := IMG_W;
      FCurve.Height := CURVE_H;
      FCurve.PixelFormat := pf32bit;
    end;
  bmp := FCurve;
  bmp.Canvas.Brush.Color := $00FAFBFC;
  bmp.Canvas.FillRect(Rect(0, 0, IMG_W, CURVE_H));

  c := bmp.Canvas;
  c.Pen.Color := $00E0E2E6;
  c.Pen.Width := 1;
  for i := 0 to 3 do
    begin
      y := 6 + i * (CURVE_H - 12) div 3;
      c.MoveTo(0, y);
      c.LineTo(IMG_W, y);
    end;

  base := CURVE_H - 10;
  c.Pen.Width := 2;
  c.Pen.Color := $00C08040;
  n := IMG_W;
  for x := 0 to n - 1 do
    begin
      ry := x * SLAB_H div n;
      if ry >= SLAB_H then ry := SLAB_H - 1;
      ly := LeftAt(SLAB_W - 1, ry);
      if FMirror then fx := 2 * SLAB_W - 1 - SLAB_W + FDx
      else fx := SLAB_W + SLAB_W + FDx;
      d := Abs(ly - SampleField(fx, ry + FDy));
      amp := Min(1.0, d / 60);
      y := base - Round(amp * (CURVE_H - 20));
      if x = 0 then c.MoveTo(x, y) else c.LineTo(x, y);
    end;

  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 8;
  c.Brush.Style := bsClear;
  c.Font.Color := $00909090;

  c.TextOut(IMG_W - 120, 4, Format('平均 %.1f', [FSeamCost]));

  imgCurve.Picture.Bitmap := bmp;
end;

{ --------------------------------------------------------------- 交互 --- }

procedure TLayaStoneForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if X < SLAB_W then Exit;
  FDragging := True;
  FDragX := X;
  FDragY := Y;
end;

procedure TLayaStoneForm.StageMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  if not FDragging then Exit;
  FDx := FDx + (X - FDragX);
  FDy := FDy + (Y - FDragY);
  FDx := Max(-60, Min(60, FDx));
  FDy := Max(-60, Min(60, FDy));
  FDragX := X;
  FDragY := Y;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
end;

procedure TLayaStoneForm.StageMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  LogLine(Format('drag       : dx %.0f mm / dy %.0f mm，吻合度 %d%%，%s',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FFit, VerdictText]));
end;

procedure TLayaStoneForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
var
  step: Integer;
begin
  step := 1;
  if ssShift in Shift then step := 5;
  case Key of
    VK_LEFT:  FDx := FDx - step;
    VK_RIGHT: FDx := FDx + step;
    VK_UP:    FDy := FDy - step;
    VK_DOWN:  FDy := FDy + step;
    VK_SPACE:
      begin
        FDx := 0; FDy := 0;
      end;
  else
    Exit;
  end;
  Key := 0;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('nudge      : dx %.0f mm / dy %.0f mm，吻合度 %d%%，%s',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FFit, VerdictText]));
end;

procedure TLayaStoneForm.AutoAlign;
var
  dx, dy, bx, by: Integer;
  c, best, beforeCost: Double;
begin
  beforeCost := FSeamCost;
  best := 1E9; bx := FDx; by := FDy;
  for dx := -16 to 16 do
    for dy := -16 to 16 do
      begin
        c := CostAt(dx, dy);
        if c < best then
          begin
            best := c;
            bx := dx;
            by := dy;
          end;
      end;
  FDx := bx;
  FDy := by;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('autofit    : 找到最贴合位置 dx %.0f mm / dy %.0f mm（缝差 %.1f → %.1f），吻合度 %d%%',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, beforeCost, best, FFit]));
end;

procedure TLayaStoneForm.btnAutoClick(Sender: TObject);
begin
  AutoAlign;
end;

procedure TLayaStoneForm.btnZeroClick(Sender: TObject);
begin
  FDx := 0; FDy := 0;
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('zero       : 两张板按排版零位对齐，吻合度 %d%%，%s',
    [FFit, VerdictText]));
end;

procedure TLayaStoneForm.btnNewSlabClick(Sender: TObject);
begin
  Inc(FSeed, 7919);
  GenField(FSeed);
  FDx := (Random(17) - 8);
  FDy := (Random(13) - 6);
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('new slab   : 换一块板（seed %d），开局错位 %.0f / %.0f mm，吻合度 %d%%',
    [FSeed, FDx * MM_PER_PX, FDy * MM_PER_PX, FFit]));
end;

procedure TLayaStoneForm.btnMirrorClick(Sender: TObject);
begin
  FMirror := not FMirror;
  btnMirror.Caption := IfThen(FMirror, '切顺花', '切镜像');
  Measure;
  Render;
  RenderCurve;
  UpdateKpi;
  LogLine(Format('mode       : 切到%s，吻合度 %d%%，%s',
    [IfThen(FMirror, '镜像对花', '顺花'), FFit, VerdictText]));
end;

{ ------------------------------------------------------------------ kpi --- }

function TLayaStoneForm.LocalKey: string;
begin
  if FFit >= 85 then Result := 'assemble'
  else if FFit >= 70 then Result := 'trim'
  else Result := 'replace';
end;

function TLayaStoneForm.VerdictText: string;
begin
  if FFit >= 85 then
    Result := '直接拼（缝上差 ' + IntToStr(Abs(FDx) * Round(MM_PER_PX)) + ' mm 以内）'
  else if FFit >= 70 then
    Result := '修边 1–2 mm 再复对'
  else
    Result := '别拼了：换板或改排版';
end;

function TLayaStoneForm.SgnMm(const Px: Integer): string;
var
  v: Double;
begin
  v := Px * MM_PER_PX;
  if v >= 0 then Result := '+' + Format('%.0f', [v])
  else Result := Format('%.0f', [v]);
end;

procedure TLayaStoneForm.UpdateKpi;
begin
  lblV1.Caption := 'dx ' + SgnMm(FDx) + ' mm / dy ' + SgnMm(FDy) + ' mm';
  lblV2.Caption := Format('%d px（%d mm）', [FShiftPx, Round(FShiftPx * MM_PER_PX)]);
  lblV3.Caption := Format('%.1f / 255', [FSeamCost]);
  lblV4.Caption := IntToStr(FFit) + '%';
  if FFit >= 85 then lblV4.Font.Color := CL_GOOD
  else if FFit >= 70 then lblV4.Font.Color := CL_ACC
  else lblV4.Font.Color := CL_BAD;
  lblV5.Caption := VerdictText;
  lblV5.Font.Color := lblV4.Font.Color;
end;

{ --------------------------------------------------------------- 服务 --- }

procedure TLayaStoneForm.AttachService;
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

procedure TLayaStoneForm.AttachWork;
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

procedure TLayaStoneForm.AttachDone;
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

procedure TLayaStoneForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaStoneForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Two 760 by 920 mm porcelain slabs book matched, grain must meet at the seam. ' +
    'The right slab sits at dx %.0f mm, dy %.0f mm. Seam grey difference is %.1f of 255, ' +
    'vertical grain lag %d px, overall fit %d percent. Fit 85 or more means assemble now, ' +
    '70 to 84 means trim the edge, below 70 means replace the slab. ' +
    'Question: assemble, trim or replace? assemble, trim or replace.',
    [FDx * MM_PER_PX, FDy * MM_PER_PX, FSeamCost, FShiftPx, FFit]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide whether these two slabs can be joined as they are.');
  LayaChoiceOption(FQuestions.O['disposition'], 'assemble', 'Join them now');
  LayaChoiceOption(FQuestions.O['disposition'], 'trim', 'Trim the edge and re-check');
  LayaChoiceOption(FQuestions.O['disposition'], 'replace', 'Reject the pair and pick another slab');

  LogLine(Format('advice     : local=%s (fit %d%%)', [LocalKey, FFit]));
  lblAdvice.Caption := '（laya 正在看缝上的毫米数…）';
  TLayaBusy.Show(Self, '正在判能不能拼…', '模型看错位与吻合度');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaStoneForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaStoneForm.AdviceDone;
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
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '一致 → 按这个走，缝上留 0.5 mm 余量。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以缝上实测为准。' + sLineBreak +
      '客户验收看的是缝，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaStoneForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('dx_mm|%.0f', [FDx * MM_PER_PX]));
    sl.Add(Format('dy_mm|%.0f', [FDy * MM_PER_PX]));
    sl.Add(Format('shift_px|%d', [FShiftPx]));
    sl.Add(Format('seam_cost|%.2f', [FSeamCost]));
    sl.Add(Format('fit_pct|%d', [FFit]));
    sl.Add('mode|' + IfThen(FMirror, 'book', 'running'));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaStoneForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaStoneForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      Measure;
      Render;
      RenderCurve;
      UpdateKpi;
      LogLine(Format('selftest   : 开局吻合度 %d%%（%s）', [FFit, VerdictText]));
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
      FCaptured := True;
      AutoAlign;
      LogLine(Format('selftest   : 自动对花后吻合度 %d%%（%s）', [FFit, VerdictText]));
      Update;
      Application.ProcessMessages;
      SaveStatsCsv;
      Close;
    end;
end;

end.
