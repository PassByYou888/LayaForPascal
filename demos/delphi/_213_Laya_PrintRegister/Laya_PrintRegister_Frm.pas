unit Laya_PrintRegister_Frm;
// ============================================================================
//  _213_Laya_PrintRegister - 印刷套色 · 四块版差多少（VCL）
//
//  Why this demo exists: 印刷机跑起来，C/M/Y/K 四块版只要有一块偏了 0.1 mm，
//  整批活件的字边就会发虚、颜色发脏，可车间里"差不多就行"和"超差"之间没有刻度。
//  这里把四块版做成真的四层半色调网点：改一个偏移，网点立刻错开，放大镜里看得见，
//  右边同时给"离验收线还差多少毫米"。方向键微调 0.02 mm，Shift+方向 0.10 mm。
//  口径：套印误差 = 各色版相对 K 版的偏移量，≤0.10 mm 为合格（胶印常规验收线）。
//
//  Files next to the exe:
//      _213_Laya_PrintRegister_service.json
//      _213_Laya_PrintRegister_run.log
//      _213_Laya_PrintRegister_stats.csv
//      _213_Laya_PrintRegister_screen.png
//
//  Command line: -selftest  按默认偏差出一张，截图，退出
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
  PAPER_W = 700;
  PAPER_H = 378;
  PX_PER_MM = 7.0;        // 100 mm × 54 mm 的印张
  NPLATE = 4;

type
  TLayaPrintForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnDriftClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure PlateClick(Sender: TObject);
  private
    FBaseName: string;
    FPaper, FMask: TBitmap;
    FCov: array[0..NPLATE - 1] of array of Byte;
    FOffX, FOffY: array[0..NPLATE - 1] of Double;
    FSel: Integer;
    FSin, FCos: array[0..NPLATE - 1] of Double;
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
    imgPrint: TImage;
    lblKpiCap1, lblKpi1, lblKpiCap2, lblKpi2, lblKpiCap3, lblKpi3: TLabel;
    lblPlate: array[0..NPLATE - 1] of TLabel;
    lblPlateVal: array[0..NPLATE - 1] of TLabel;
    btnPlate: array[0..NPLATE - 1] of TButton;
    btnAuto, btnDrift, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure BuildUi;
    procedure LayoutStage;
    procedure BuildMasks;
    procedure RenderPaper;
    procedure DrawLens(DC: TCanvas; const R: TRect);
    procedure UpdateKpi;
    procedure SelectPlate(I: Integer);
    function  MaxDev: Double;
    function  VerdictText: string;
    function  LocalKey: string;
    function  Sgn(V: Double): string;
    function  PlateName(I: Integer): string;
    function  CovAt(I, X, Y: Integer): Byte;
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
  LayaPrintForm: TLayaPrintForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00C07020;
  CL_BAD = $002020D0;
  CL_GOOD = $00407A3C;
  CELLS: array[0..NPLATE - 1] of Double = (5.4, 5.4, 5.8, 6.2);
  ANGLES: array[0..NPLATE - 1] of Double = (15, 75, 0, 45);

{ ------------------------------------------------------------------ form --- }

procedure TLayaPrintForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FStartTick := GetTickCount;
  FSel := 2;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  // 开局：Y 版漂了 0.13 mm，C/M 也各偏一点，K 为基准
  FOffX[0] := 0.030;  FOffY[0] := 0.010;
  FOffX[1] := -0.020; FOffY[1] := 0.025;
  FOffX[2] := 0.130;  FOffY[2] := -0.030;
  FOffX[3] := 0.000;  FOffY[3] := 0.000;

  for i := 0 to NPLATE - 1 do
    begin
      FSin[i] := Sin(ANGLES[i] * Pi / 180);
      FCos[i] := Cos(ANGLES[i] * Pi / 180);
    end;

  Caption := '印刷套色 · 四块版差多少（VCL）';
  ClientWidth := 1240;
  ClientHeight := 880;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;
  KeyPreview := True;
  OnKeyDown := FormKeyDown;

  BuildUi;
  BuildMasks;
  RenderPaper;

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
  LogLine(Format('press      : 四色胶印，Y 版偏 %.2f mm，最大相对偏差 %.2f mm，%s',
    [Sqrt(Sqr(FOffX[2]) + Sqr(FOffY[2])), MaxDev, VerdictText]));

  FRunner := TLayaRunner.Create;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaPrintForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaPrintForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FPaper);
  FreeAndNil(FMask);
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaPrintForm.BuildUi;
var
  i: Integer;
  Capt: array[0..NPLATE - 1] of string;
begin
  Capt[0] := 'C 青'; Capt[1] := 'M 品红'; Capt[2] := 'Y 黄'; Capt[3] := 'K 黑';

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
      Caption := '印刷套色 · 四块版差多少';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1200; Height := 20; AutoSize := False;
      Caption := '用途：四色胶印，四块版只要有一块偏 0.1 mm，字边就发虚、颜色发脏。这里把四块版画成真的四层网点，改一个偏移，网点当场错开。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1200; Height := 20; AutoSize := False;
      Caption := '操作路径：① 点 C/M/Y/K 选一块版 → ② 按方向键每下 0.02 mm（Shift+方向 = 0.10 mm），看印张与右下放大镜 → ③ 点【自动对版】归零 → ④ 点【让 laya 判这批活】';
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
      Caption := '印张（100 × 54 mm，四层网点叠印；右下为 6 倍放大镜）';
      Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  imgPrint := TImage.Create(Self);
  with imgPrint do
    begin
      Parent := pnlStage; Left := 10; Top := 34; Width := 880; Height := 540;
    end;

  lblKpiCap1 := TLabel.Create(Self);
  with lblKpiCap1 do
    begin
      Parent := pnlRight; Left := 16; Top := 10; Width := 150; Height := 18;
      Caption := '最大套印偏差'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi1 := TLabel.Create(Self);
  with lblKpi1 do
    begin
      Parent := pnlRight; Left := 16; Top := 26; Width := 160; Height := 28;
      Caption := '--'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;
  lblKpiCap2 := TLabel.Create(Self);
  with lblKpiCap2 do
    begin
      Parent := pnlRight; Left := 168; Top := 10; Width := 150; Height := 18;
      Caption := '验收线'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi2 := TLabel.Create(Self);
  with lblKpi2 do
    begin
      Parent := pnlRight; Left := 168; Top := 26; Width := 152; Height := 28;
      Caption := '0.10 mm'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblKpiCap3 := TLabel.Create(Self);
  with lblKpiCap3 do
    begin
      Parent := pnlRight; Left := 16; Top := 62; Width := 300; Height := 18;
      Caption := '本机判定'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblKpi3 := TLabel.Create(Self);
  with lblKpi3 do
    begin
      Parent := pnlRight; Left := 16; Top := 78; Width := 300; Height := 24;
      Caption := '--'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_BAD;
    end;

  for i := 0 to NPLATE - 1 do
    begin
      lblPlate[i] := TLabel.Create(Self);
      with lblPlate[i] do
        begin
          Parent := pnlRight; Left := 100; Top := 112 + i * 26; Width := 64; Height := 20;
          Caption := Capt[i]; Font.Size := 10; Font.Style := [fsBold]; Font.Color := CL_INK;
        end;
      lblPlateVal[i] := TLabel.Create(Self);
      with lblPlateVal[i] do
        begin
          Parent := pnlRight; Left := 166; Top := 112 + i * 26; Width := 168; Height := 20;
          Caption := '--'; Font.Size := 10; Font.Color := CL_MUTE;
        end;
      btnPlate[i] := TButton.Create(Self);
      with btnPlate[i] do
        begin
          Parent := pnlRight; Left := 16; Top := 110 + i * 26; Width := 76; Height := 22;
          Caption := '选 ' + Capt[i]; Tag := i; OnClick := PlateClick;
        end;
    end;

  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 16; Top := 224; Width := 146; Height := 30;
      Caption := '自动对版'; OnClick := btnAutoClick;
    end;
  btnDrift := TButton.Create(Self);
  with btnDrift do
    begin
      Parent := pnlRight; Left := 172; Top := 224; Width := 146; Height := 30;
      Caption := '模拟版漂'; OnClick := btnDriftClick;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 262; Width := 146; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 172; Top := 262; Width := 146; Height := 30;
      Caption := '让 laya 判这批活'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 304; Width := 302; Height := 110; AutoSize := False;
      Caption := '（点【让 laya 判这批活】后，模型给可放行 / 重新对版 / 加抽检）';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 422; Width := 302; Height := 140; AutoSize := False;
      Caption := '口径：套印误差取各色版相对 K 版的偏移量，≤0.10 mm 判合格；' +
        '0.10–0.20 mm 加严抽检；超过 0.20 mm 停机对版。' + sLineBreak +
        '方向键每下 0.02 mm，Shift+方向 0.10 mm，空格把当前版归零。' + sLineBreak +
        '放大镜看的是网点错位：青、品红、黄的点子没落在黑版同一个格里，就是偏了。';
      Font.Size := 9; Font.Color := CL_MUTE; WordWrap := True;
    end;
end;

procedure TLayaPrintForm.LayoutStage;
begin
  if (imgPrint = nil) or (pnlStage = nil) then Exit;
  imgPrint.Left := 10;
  imgPrint.Top := 34;
  imgPrint.Width := pnlStage.ClientWidth - 20;
  imgPrint.Height := pnlStage.ClientHeight - 46;
  if imgPrint.Height < 380 then imgPrint.Height := 380;
  RenderPaper;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaPrintForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

{ ------------------------------------------------------------------ masks --- }

procedure TLayaPrintForm.BuildMasks;
var
  i, x, y: Integer;
  row: PByteArray;
  v: Integer;
  total: Integer;

  procedure SetCov(I: Integer; AX, AY: Integer; AValue: Byte);
  begin
    FCov[I][AY * PAPER_W + AX] := AValue;
  end;
begin
  // K 版的遮盖：一块黑色标题 + 边框，用 GDI 画到掩膜上再取亮度
  FMask := TBitmap.Create;
  FMask.Width := PAPER_W;
  FMask.Height := PAPER_H;
  FMask.PixelFormat := pf24bit;
  FMask.Canvas.Brush.Color := clWhite;
  FMask.Canvas.FillRect(Rect(0, 0, PAPER_W, PAPER_H));
  FMask.Canvas.Font.Name := 'Microsoft YaHei UI';
  FMask.Canvas.Font.Size := 46;
  FMask.Canvas.Font.Style := [fsBold];
  FMask.Canvas.Font.Color := clBlack;
  FMask.Canvas.TextOut(40, 128, 'LAYA');
  FMask.Canvas.Font.Size := 22;
  FMask.Canvas.TextOut(44, 208, '四色套印 · 验收 0.10 mm');
  FMask.Canvas.Pen.Color := clBlack;
  FMask.Canvas.Pen.Width := 3;
  FMask.Canvas.Brush.Style := bsClear;
  FMask.Canvas.Rectangle(14, 14, PAPER_W - 14, PAPER_H - 14);
  FMask.Canvas.Brush.Style := bsSolid;
  FMask.Canvas.Pen.Width := 1;

  for i := 0 to NPLATE - 1 do
    SetLength(FCov[i], PAPER_W * PAPER_H);

  for y := 0 to PAPER_H - 1 do
    begin
      row := FMask.ScanLine[y];
      for x := 0 to PAPER_W - 1 do
        begin
          // K：取掩膜亮度
          v := 255 - row[x * 3];
          if v < 0 then v := 0;
          if v > 255 then v := 255;
          SetCov(3, x, y, Byte(v));

          // C：左上渐变条
          v := 0;
          if (y > 34) and (y < 112) and (x > 34) and (x < 344) then
            v := Round(255 * (0.12 + 0.62 * (x - 34) / 310));
          SetCov(0, x, y, Byte(Max(0, Min(255, v))));

          // M：中下圆
          v := 0;
          total := Round(Sqrt(Sqr(x - 300.0) + Sqr(y - 250.0)));
          if total < 104 then v := Round(255 * 0.62 * Min(1.0, (104 - total) / 8.0));
          SetCov(1, x, y, Byte(Max(0, Min(255, v))));

          // Y：右侧方块 + 底部条
          v := 0;
          if (x > 380) and (x < 660) and (y > 40) and (y < 120) then v := 150;
          if (y > 300) and (y < 340) and (x > 34) and (x < 660) then v := 175;
          SetCov(2, x, y, Byte(v));
        end;
    end;
end;

{ ----------------------------------------------------------------- paint --- }

function TLayaPrintForm.CovAt(I, X, Y: Integer): Byte;
begin
  if (X < 0) or (Y < 0) or (X >= PAPER_W) or (Y >= PAPER_H) then
    Result := 0
  else
    Result := FCov[I][Y * PAPER_W + X];
end;

procedure TLayaPrintForm.RenderPaper;
var
  x, y, i, idx: Integer;
  row: PByteArray;
  cov: array[0..NPLATE - 1] of Byte;
  c, m, yy, k: Double;
  inkOn: array[0..NPLATE - 1] of Boolean;
  r, g, b: Integer;
  CellPx: Double;
begin
  if FPaper = nil then
    begin
      FPaper := TBitmap.Create;
      FPaper.PixelFormat := pf24bit;
      FPaper.Width := PAPER_W;
      FPaper.Height := PAPER_H;
    end;

  for y := 0 to PAPER_H - 1 do
    begin
      row := FPaper.ScanLine[y];
      for x := 0 to PAPER_W - 1 do
        begin
          for i := 0 to NPLATE - 1 do
            begin
              cov[i] := CovAt(i, x, y);
              if cov[i] = 0 then
                inkOn[i] := False
              else
                inkOn[i] := C2InkDotCS(x, y, CELLS[i], FSin[i], FCos[i],
                  cov[i] / 255.0, 0, 0);
            end;
          //  semplice 叠印：网点落在纸上就减掉对应通道
          c := 0; m := 0; yy := 0; k := 0;
          if inkOn[0] then c := 0.92;
          if inkOn[1] then m := 0.90;
          if inkOn[2] then yy := 0.92;
          if inkOn[3] then k := 0.90;
          r := Round(255 * (1 - c) * (1 - k));
          g := Round(255 * (1 - m) * (1 - k));
          b := Round(255 * (1 - yy) * (1 - k));
          idx := x * 3;
          row[idx + 2] := Byte(Max(0, r));
          row[idx + 1] := Byte(Max(0, g));
          row[idx + 0] := Byte(Max(0, b));
        end;
    end;

  // 版面：纸张 + 放大镜
  if imgPrint <> nil then
    begin
      if FPaper = nil then Exit;
      // 直接贴着 Picture 画：先建一张和控件一样大的位图
      if (imgPrint.Picture.Bitmap.Width <> imgPrint.Width) or
         (imgPrint.Picture.Bitmap.Height <> imgPrint.Height) then
        begin
          imgPrint.Picture.Bitmap.Width := imgPrint.Width;
          imgPrint.Picture.Bitmap.Height := imgPrint.Height;
        end;
      with imgPrint.Picture.Bitmap.Canvas do
        begin
          Brush.Color := CL_BG;
          FillRect(Rect(0, 0, imgPrint.Width, imgPrint.Height));
          // 印张阴影
          Brush.Color := $00E0E0E0;
          FillRect(Rect(28, 18, 28 + PAPER_W + 6, 18 + PAPER_H + 6));
          Draw(24, 14, FPaper);
          Pen.Color := $00C0C0C0;
          Brush.Style := bsClear;
          Rectangle(24, 14, 24 + PAPER_W, 14 + PAPER_H);
          Brush.Style := bsSolid;
          LVText(imgPrint.Picture.Bitmap.Canvas, 24, 14 + PAPER_H + 8,
            Format('100 mm × 54 mm，%d%% 网点，四层叠印', [55]), CL_MUTE, 8);
        end;
      DrawLens(imgPrint.Picture.Bitmap.Canvas,
        Rect(imgPrint.Width - 246, imgPrint.Height - 206, imgPrint.Width - 16, imgPrint.Height - 16));
      imgPrint.Invalidate;
    end;
end;

procedure TLayaPrintForm.DrawLens(DC: TCanvas; const R: TRect);
// 6 倍放大镜：看左上角渐变条与红圆交界处的网点
var
  sx, sy, dx, dy, i: Integer;
  z: Integer;
  cov: array[0..NPLATE - 1] of Byte;
  inkOn: array[0..NPLATE - 1] of Boolean;
  c, m, yy, k: Double;
  col: TColor;
  row: PByteArray;
  bmp: TBitmap;
begin
  z := 6;
  bmp := TBitmap.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.Width := (R.Right - R.Left - 8) div z;
    bmp.Height := (R.Bottom - R.Top - 26) div z;
    // 对着套准十字（左上角）放大
    for dy := 0 to bmp.Height - 1 do
      begin
        row := bmp.ScanLine[dy];
        sy := 226 + dy;
        for dx := 0 to bmp.Width - 1 do
          begin
            sx := 186 + dx;
            for i := 0 to NPLATE - 1 do
              begin
                cov[i] := CovAt(i, sx, sy);
                inkOn[i] := (cov[i] > 0) and
                  C2InkDotCS(sx, sy, CELLS[i], FSin[i], FCos[i], cov[i] / 255.0, 0, 0);
              end;
            c := 0; m := 0; yy := 0; k := 0;
            if inkOn[0] then c := 0.92;
            if inkOn[1] then m := 0.90;
            if inkOn[2] then yy := 0.92;
            if inkOn[3] then k := 0.90;
            col := TColor(Round(255 * (1 - c) * (1 - k)) or
              (Round(255 * (1 - m) * (1 - k)) shl 8) or
              (Round(255 * (1 - yy) * (1 - k)) shl 16));
            row[dx * 3 + 0] := (ColorToRGB(col) shr 16) and $FF;
            row[dx * 3 + 1] := (ColorToRGB(col) shr 8) and $FF;
            row[dx * 3 + 2] := ColorToRGB(col) and $FF;
          end;
      end;

    DC.Brush.Color := clWhite;
    DC.Pen.Color := $00A0A0A0;
    DC.Rectangle(R.Left, R.Top, R.Right, R.Bottom);
    DC.StretchDraw(Rect(R.Left + 4, R.Top + 22, R.Right - 4, R.Bottom - 4), bmp);
    LVText(DC, R.Left + 8, R.Top + 4, '放大 6×：青/品红/黄的点子是否落在黑版格子里', CL_MUTE, 8);
  finally
    bmp.Free;
  end;
end;

{ ------------------------------------------------------------------- kpi --- }

function TLayaPrintForm.Sgn(V: Double): string;
var
  s: string;
begin
  if V < 0 then s := '-' else s := '+';
  Result := s + Format('%.2f', [Abs(V)]);
end;

function TLayaPrintForm.PlateName(I: Integer): string;
begin
  case I of
    0: Result := 'C';
    1: Result := 'M';
    2: Result := 'Y';
  else
    Result := 'K';
  end;
end;

function TLayaPrintForm.MaxDev: Double;
var
  i: Integer;
  d: Double;
begin
  Result := 0;
  for i := 0 to NPLATE - 1 do
    begin
      if i = 3 then Continue;   // K 为基准
      d := Sqrt(Sqr(FOffX[i] - FOffX[3]) + Sqr(FOffY[i] - FOffY[3]));
      if d > Result then Result := d;
    end;
end;

function TLayaPrintForm.VerdictText: string;
var
  d: Double;
begin
  d := MaxDev;
  if d <= 0.10 then Result := Format('合格（%.2f mm，余 %.2f）', [d, 0.10 - d])
  else if d <= 0.20 then Result := Format('加严抽检（%.2f mm）', [d])
  else Result := Format('停机对版（%.2f mm）', [d]);
end;

function TLayaPrintForm.LocalKey: string;
var
  d: Double;
begin
  d := MaxDev;
  if d <= 0.10 then Result := 'release'
  else if d <= 0.20 then Result := 'recheck'
  else Result := 'reregister';
end;

procedure TLayaPrintForm.UpdateKpi;
var
  i: Integer;
begin
  lblKpi1.Caption := Format('%.2f mm', [MaxDev]);
  lblKpi3.Caption := VerdictText;
  if MaxDev > 0.10 then
    begin
      lblKpi1.Font.Color := CL_BAD;
      lblKpi3.Font.Color := CL_BAD;
    end
  else
    begin
      lblKpi1.Font.Color := CL_GOOD;
      lblKpi3.Font.Color := CL_GOOD;
    end;
  for i := 0 to NPLATE - 1 do
    begin
      lblPlateVal[i].Caption := 'dx ' + Sgn(FOffX[i]) + '  dy ' + Sgn(FOffY[i]) + ' mm';
      if i = FSel then
        begin
          lblPlateVal[i].Font.Style := [fsBold];
          lblPlateVal[i].Font.Color := CL_ACC;
        end
      else
        begin
          lblPlateVal[i].Font.Style := [];
          lblPlateVal[i].Font.Color := CL_MUTE;
        end;
    end;
end;

procedure TLayaPrintForm.SelectPlate(I: Integer);
begin
  if (I < 0) or (I > NPLATE - 1) then Exit;
  FSel := I;
  UpdateKpi;
  LogLine('select     : ' + PlateName(I) + ' 版');
end;

procedure TLayaPrintForm.PlateClick(Sender: TObject);
begin
  SelectPlate(TButton(Sender).Tag);
end;

procedure TLayaPrintForm.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  step: Double;
begin
  step := 0.02;
  if ssShift in Shift then step := 0.10;
  case Key of
    VK_LEFT:  FOffX[FSel] := FOffX[FSel] - step;
    VK_RIGHT: FOffX[FSel] := FOffX[FSel] + step;
    VK_UP:    FOffY[FSel] := FOffY[FSel] - step;
    VK_DOWN:  FOffY[FSel] := FOffY[FSel] + step;
    VK_SPACE:
      begin
        FOffX[FSel] := 0; FOffY[FSel] := 0;
      end;
  else
    Exit;
  end;
  Key := 0;
  RenderPaper;
  UpdateKpi;
  LogLine('nudge      : ' + PlateName(FSel) + ' 版 dx ' + Sgn(FOffX[FSel]) +
    ' dy ' + Sgn(FOffY[FSel]) + ' mm，最大 ' + Format('%.2f', [MaxDev]) + ' mm，' + VerdictText);
end;

procedure TLayaPrintForm.btnAutoClick(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to NPLATE - 1 do
    begin
      FOffX[i] := 0;
      FOffY[i] := 0;
    end;
  RenderPaper;
  UpdateKpi;
  LogLine('auto       : 四块版归零，最大 0.00 mm，' + VerdictText);
end;

procedure TLayaPrintForm.btnDriftClick(Sender: TObject);
begin
  RandSeed := GetTickCount;
  FOffX[2] := (Random - 0.35) * 0.5;
  FOffY[2] := (Random - 0.5) * 0.4;
  FOffX[0] := (Random - 0.5) * 0.2;
  FOffY[0] := (Random - 0.5) * 0.2;
  RenderPaper;
  UpdateKpi;
  LogLine('drift      : 模拟版漂，Y dx ' + Sgn(FOffX[2]) + ' dy ' + Sgn(FOffY[2]) +
    '，最大 ' + Format('%.2f', [MaxDev]) + ' mm，' + VerdictText);
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaPrintForm.AttachService;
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

procedure TLayaPrintForm.AttachWork;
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

procedure TLayaPrintForm.AttachDone;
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

procedure TLayaPrintForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaPrintForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机按套印误差：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Sheet fed offset press, four colour job, 100 by 54 mm label. ' +
    'Register measured against the black plate: cyan dx %.2f dy %.2f mm, ' +
    'magenta dx %.2f dy %.2f mm, yellow dx %.2f dy %.2f mm. ' +
    'The worst deviation is %.2f mm while the acceptance line is 0.10 mm. ' +
    'Question: release the run, re-register the plates, or keep printing and inspect more sheets? ' +
    'release, reregister or recheck.',
    [Abs(FOffX[0]), Abs(FOffY[0]), Abs(FOffX[1]), Abs(FOffY[1]), Abs(FOffX[2]), Abs(FOffY[2]), MaxDev]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide what to do with this print run given the register error.');
  LayaChoiceOption(FQuestions.O['disposition'], 'release', 'Release the run');
  LayaChoiceOption(FQuestions.O['disposition'], 'reregister', 'Stop and re-register the plates');
  LayaChoiceOption(FQuestions.O['disposition'], 'recheck', 'Keep running and inspect more sheets');

  LogLine(Format('advice     : local=%s (max %.2f mm)', [LocalKey, MaxDev]));
  lblAdvice.Caption := '（laya 正在看四块版的偏差…）';
  TLayaBusy.Show(Self, '正在判这批活…', '模型看套印误差与验收线');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaPrintForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaPrintForm.AdviceDone;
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
      lblAdvice.Caption := '模型没给出结论。本机按套印误差：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '一致 → 按这个处置走，首件留样，签字。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以套印误差为准。' + sLineBreak +
      '客户收货看的是放大镜里的网点，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaPrintForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for i := 0 to NPLATE - 1 do
      begin
        sl.Add(Format('plate_%s_dx_mm|%.3f', [PlateName(i), FOffX[i]]));
        sl.Add(Format('plate_%s_dy_mm|%.3f', [PlateName(i), FOffY[i]]));
      end;
    sl.Add(Format('max_dev_mm|%.3f', [MaxDev]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaPrintForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaPrintForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      RenderPaper;
      UpdateKpi;
      Update;
      Application.ProcessMessages;
      Update;
      LogLine(Format('selftest   : 最大套印偏差 %.2f mm，%s', [MaxDev, VerdictText]));
      SaveStatsCsv;
      Close;
    end;
end;

end.
