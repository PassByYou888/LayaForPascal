unit Laya_GrainSize_Frm;
// ============================================================================
//  _216_Laya_GrainSize - 金相晶粒度 · 这块料是几级（VCL）
//
//  Why this demo exists: 热处理出炉要判晶粒度（GB/T 6394 截点法）。
//  老师傅在显微镜下数晶界，数三遍三个数，报告上却只能写一个 G。
//  这里把一张金相照片真的"长"出来（Voronoi 晶粒 + 孪晶 + 第二相颗粒），
//  你拿鼠标在照片上划一条测线，划到哪数到哪：交几个晶界、平均截距多少微米、
//  折成 GB/T 6394 的 G 级、够不够图纸上那个"≥6 级"。
//
//  Files next to the exe:
//      _216_Laya_GrainSize_service.json
//      _216_Laya_GrainSize_run.log
//      _216_Laya_GrainSize_stats.csv
//      _216_Laya_GrainSize_screen.png
//
//  Command line: -selftest  自动划三条测线，出图，截图，退出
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
  MW = 620;                 // 金相照片像素宽
  MH = 460;
  UM_PER_PX = 0.4;          // 1 px = 0.4 µm（≈200×）
  SEEDS = 96;               // 晶粒数（96 颗 → 平均截距 ≈ 20 µm → G ≈ 8）
  GRADE_MIN = 1.0;
  GRADE_MAX = 12.0;
  SPEC_GRADE = 6.0;         // 图纸要求 ≥ 6 级
  BAR_W = 620;
  BAR_H = 62;

type
  TLayaGrainForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnClearClick(Sender: TObject);
    procedure btnFieldClick(Sender: TObject);
    procedure btnOverheatClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure StageMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure StageMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure StageMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FCells: array[0..MW * MH - 1] of Byte;
    FGray: array[0..MW * MH - 1] of Byte;
    FSeedX, FSeedY: array[0..SEEDS - 1] of Integer;
    FAng: array[0..SEEDS - 1] of Double;
    FRaw, FBar: TBitmap;
    FSeed, FSeedCount: Integer;
    FDragging: Boolean;
    FX1, FY1, FX2, FY2: Integer;
    FXs, FYs: array of Integer;
    FCross: Integer;
    FLenUm, FMeanUm, FGrade: Double;
    FHistLen: array[0..3] of Double;
    FHistCross: array[0..3] of Integer;
    FHX1, FHY1, FHX2, FHY2: array[0..3] of Integer;
    FHistN: Integer;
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
    lblTitle, lblPurpose, lblPath, lblStageCap, lblBarCap: TLabel;
    imgStage, imgBar: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnAuto, btnClear, btnField, btnOverheat, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutStage;
    procedure GenField(const Seed, Count: Integer);
    function  CellAt(const X, Y: Integer): Integer;
    procedure Measure;
    procedure AutoMeasure;
    procedure ClearLines;
    procedure Render;
    procedure RenderBar;
    procedure UpdateKpi;
    function  GradeOf(const Lum: Double): Double;
    function  MeanInterceptUm: Double;
    function  LocalKey: string;
    function  VerdictText: string;
    procedure DrawOverlay(DC: TCanvas);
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
  LayaGrainForm: TLayaGrainForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020D0;
  CL_WARN = $002080C0;

{ -------------------------------------------------------------- 晶粒场 --- }

procedure TLayaGrainForm.GenField(const Seed, Count: Integer);
var
  i, k, x, y, best, bd, dx, dy, cid, v, cx, cy, r: Integer;
  d, s: Double;
begin
  FSeed := Seed;
  FSeedCount := Count;
  RandSeed := Seed;

  for i := 0 to Count - 1 do
    begin
      FSeedX[i] := 10 + Random(MW - 20);
      FSeedY[i] := 10 + Random(MH - 20);
      FAng[i] := Random * Pi;
    end;

  // ① Voronoi 最近种子 = 等轴晶
  for y := 0 to MH - 1 do
    for x := 0 to MW - 1 do
      begin
        best := 0; bd := MaxInt;
        for i := 0 to Count - 1 do
          begin
            dx := x - FSeedX[i]; dy := y - FSeedY[i];
            k := dx * dx + dy * dy;
            if k < bd then
              begin
                bd := k;
                best := i;
              end;
          end;
        FCells[y * MW + x] := best;
      end;

  // ② 灰度：每颗晶粒一个基色 + 腐蚀孪晶 + 细噪声
  for y := 0 to MH - 1 do
    for x := 0 to MW - 1 do
      begin
        cid := FCells[y * MW + x];
        v := 146 + ((cid * 37) mod 44);
        v := v + Random(9) - 4;
        // 部分晶粒里有平行的孪晶带（不锈钢/低碳钢常见）
        if (cid mod 5) = 0 then
          begin
            d := Abs(Cos(FAng[cid]) * (y - FSeedY[cid]) - Sin(FAng[cid]) * (x - FSeedX[cid]));
            if d < 2.4 then v := 218;
          end;
        FGray[y * MW + x] := Byte(Max(60, Min(250, v)));
      end;

  // ③ 晶界：与右侧/下方不同晶粒 → 蚀刻成暗线
  for y := 0 to MH - 1 do
    for x := 0 to MW - 1 do
      begin
        cid := FCells[y * MW + x];
        if ((x < MW - 1) and (FCells[y * MW + x + 1] <> cid)) or
           ((y < MH - 1) and (FCells[(y + 1) * MW + x] <> cid)) then
          FGray[y * MW + x] := 46;
      end;

  // ④ 第二相颗粒（碳化物/夹杂）：散点，深色
  for i := 0 to 460 do
    begin
      cx := Random(MW - 4) + 2;
      cy := Random(MH - 4) + 2;
      r := Random(2);
      for dy := -r to r do
        for dx := -r to r do
          if (dx * dx + dy * dy <= r * r + 1) and (FGray[(cy + dy) * MW + (cx + dx)] > 60) then
            FGray[(cy + dy) * MW + (cx + dx)] := 38;
    end;

  // ⑤ 轻微离焦感：3×3 均值一遍
  for y := 1 to MH - 2 do
    for x := 1 to MW - 2 do
      begin
        s := FGray[(y - 1) * MW + x - 1] + FGray[(y - 1) * MW + x] + FGray[(y - 1) * MW + x + 1] +
             FGray[y * MW + x - 1] + FGray[y * MW + x] + FGray[y * MW + x + 1] +
             FGray[(y + 1) * MW + x - 1] + FGray[(y + 1) * MW + x] + FGray[(y + 1) * MW + x + 1];
        FGray[y * MW + x] := Byte(Round(s / 9));
      end;
end;

function TLayaGrainForm.CellAt(const X, Y: Integer): Integer;
var
  cx, cy: Integer;
begin
  cx := Max(0, Min(MW - 1, X));
  cy := Max(0, Min(MH - 1, Y));
  Result := FCells[cy * MW + cx];
end;

{ ---------------------------------------------------------------- 测量 --- }

function TLayaGrainForm.GradeOf(const Lum: Double): Double;
begin
  // GB/T 6394 / ASTM E112：G = -6.6438·lg(L) − 3.288，L 为平均截距（mm）
  if Lum <= 0 then
    Result := GRADE_MAX
  else
    Result := -6.6438 * Log10(Lum / 1000) - 3.288;
  Result := Max(GRADE_MIN, Min(GRADE_MAX, Result));
end;

function TLayaGrainForm.MeanInterceptUm: Double;
var
  i: Integer;
  totalLen: Double;
  totalCross: Integer;
begin
  totalLen := 0; totalCross := 0;
  if FHistN > 0 then
    for i := 0 to FHistN - 1 do
      begin
        totalLen := totalLen + FHistLen[i];
        totalCross := totalCross + FHistCross[i];
      end
  else
    begin
      totalLen := FLenUm;
      totalCross := FCross;
    end;
  if (totalLen <= 0) or (totalCross <= 0) then
    Result := 0
  else
    Result := totalLen / totalCross;
end;

procedure TLayaGrainForm.Measure;
var
  i, steps, prev, cur, len: Integer;
  t, px, py: Double;
begin
  SetLength(FXs, 0);
  SetLength(FYs, 0);
  FCross := 0;
  len := Round(Sqrt(Sqr(FX2 - FX1) + Sqr(FY2 - FY1)));
  FLenUm := len * UM_PER_PX;
  if len < 4 then Exit;

  steps := len;
  prev := CellAt(FX1, FY1);
  for i := 1 to steps do
    begin
      t := i / steps;
      px := FX1 + (FX2 - FX1) * t;
      py := FY1 + (FY2 - FY1) * t;
      cur := CellAt(Round(px), Round(py));
      if cur <> prev then
        begin
          Inc(FCross);
          SetLength(FXs, FCross);
          SetLength(FYs, FCross);
          FXs[FCross - 1] := Round(px);
          FYs[FCross - 1] := Round(py);
          prev := cur;
        end;
    end;

  if FCross > 0 then
    FMeanUm := FLenUm / FCross
  else
    FMeanUm := 0;
  FGrade := GradeOf(FMeanUm);
end;

procedure TLayaGrainForm.ClearLines;
begin
  FHistN := 0;
  FCross := 0;
  FLenUm := 0;
  FMeanUm := 0;
  FGrade := 0;
  SetLength(FXs, 0);
  SetLength(FYs, 0);
  UpdateKpi;
  Render;
  RenderBar;
end;

procedure TLayaGrainForm.AutoMeasure;
var
  lines: array[0..2, 0..3] of Integer;
  i: Integer;
begin
  // 按标准惯例：两条横线 + 一条对角线，同一视场
  lines[0, 0] := 18; lines[0, 1] := MH div 4;      lines[0, 2] := MW - 18; lines[0, 3] := MH div 4;
  lines[1, 0] := 18; lines[1, 1] := MH * 3 div 4;  lines[1, 2] := MW - 18; lines[1, 3] := MH * 3 div 4;
  lines[2, 0] := 26; lines[2, 1] := 26;            lines[2, 2] := MW - 26; lines[2, 3] := MH - 26;

  FHistN := 0;
  for i := 0 to 2 do
    begin
      FX1 := lines[i, 0]; FY1 := lines[i, 1];
      FX2 := lines[i, 2]; FY2 := lines[i, 3];
      Measure;
      FHistLen[FHistN] := FLenUm;
      FHistCross[FHistN] := FCross;
      FHX1[FHistN] := FX1; FHY1[FHistN] := FY1;
      FHX2[FHistN] := FX2; FHY2[FHistN] := FY2;
      Inc(FHistN);
    end;
  // 最后一条留在图上，均值按三条合计
  FMeanUm := MeanInterceptUm;
  FGrade := GradeOf(FMeanUm);
end;

{ ---------------------------------------------------------------- 绘图 --- }

procedure TLayaGrainForm.DrawOverlay(DC: TCanvas);
var
  i, mx, my: Integer;
  lbl: string;
begin
  if FCross <= 0 then Exit;

  DC.Pen.Width := 1;
  DC.Pen.Color := $0050A0FF;
  for i := 0 to FHistN - 1 do
    begin
      DC.MoveTo(FHX1[i], FHY1[i]);
      DC.LineTo(FHX2[i], FHY2[i]);
    end;

  for i := 0 to FCross - 1 do
    begin
      DC.Pen.Color := $0030B030;
      mx := FXs[i]; my := FYs[i];
      DC.MoveTo(mx - 4, my - 1);
      DC.LineTo(mx + 4, my + 1);
    end;

  DC.Pen.Color := $003030C8;
  DC.Pen.Width := 2;
  DC.MoveTo(FX1, FY1);
  DC.LineTo(FX2, FY2);

  DC.Font.Name := 'Microsoft YaHei UI';
  DC.Font.Size := 8;
  DC.Brush.Style := bsClear;
  lbl := Format('  本次测线：%d 个晶界 / %.0f µm  ', [FCross, FLenUm]);
  DC.Brush.Style := bsSolid;
  DC.Brush.Color := $00505050;
  DC.FillRect(Rect(0, 0, 214, 20));
  DC.Brush.Style := bsClear;
  DC.Font.Color := $00F0F0F0;
  DC.Font.Size := 9;
  DC.TextOut(2, 2, lbl);
  DC.Font.Size := 8;

  // 比例尺 50 µm = 125 px
  DC.Pen.Width := 2;
  DC.Pen.Color := $00FFFFFF;
  DC.MoveTo(16, MH - 20);
  DC.LineTo(16 + Round(50 / UM_PER_PX), MH - 20);
  DC.Pen.Color := $00202020;
  DC.MoveTo(16, MH - 24);
  DC.LineTo(16, MH - 16);
  DC.MoveTo(16 + Round(50 / UM_PER_PX), MH - 24);
  DC.LineTo(16 + Round(50 / UM_PER_PX), MH - 16);
  DC.Font.Color := $00FFFFFF;
  DC.Font.Size := 9;
  DC.TextOut(16, MH - 40, '50 µm（200×）');

  DC.Font.Color := $00E0E0E0;
  lbl := Format('视场 %d · %d 颗晶粒', [1 + (FSeed mod 7), FSeedCount]);
  DC.TextOut(MW - 160, MH - 22, lbl);
end;

procedure TLayaGrainForm.Render;
var
  x, y: Integer;
  v: Byte;
  line: PRGBQuad;
  c: TCanvas;
begin
  if FRaw = nil then
    begin
      FRaw := TBitmap.Create;
      FRaw.Width := MW;
      FRaw.Height := MH;
      FRaw.PixelFormat := pf32bit;
    end;

  for y := 0 to MH - 1 do
    begin
      line := PRGBQuad(FRaw.ScanLine[y]);
      for x := 0 to MW - 1 do
        begin
          v := FGray[y * MW + x];
          line[x].rgbRed := v;
          line[x].rgbGreen := v;
          line[x].rgbBlue := Min(255, v + 4);
          line[x].rgbReserved := 0;
        end;
    end;

  c := FRaw.Canvas;
  DrawOverlay(c);
  imgStage.Picture.Bitmap := FRaw;
end;

procedure TLayaGrainForm.RenderBar;
var
  i, x0, x1, y0, y1: Integer;
  gstep, gx, gl, gr: Double;
  c: TCanvas;
begin
  if FBar = nil then
    begin
      FBar := TBitmap.Create;
      FBar.Width := BAR_W;
      FBar.Height := BAR_H;
    end;
  c := FBar.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := $00FAFBFC;
  c.FillRect(Rect(0, 0, BAR_W, BAR_H));

  gstep := (BAR_W - 48) / (GRADE_MAX - GRADE_MIN);
  y0 := 26; y1 := 44;

  x0 := 24;
  x1 := 24 + Round((5.0 - GRADE_MIN) * gstep);
  c.Brush.Color := $00C8C0E8;
  c.FillRect(Rect(x0, y0, x1, y1));
  c.Brush.Color := $00B0E0F2;
  x0 := x1;
  x1 := 24 + Round((6.5 - GRADE_MIN) * gstep);
  c.FillRect(Rect(x0, y0, x1, y1));
  c.Brush.Color := $00C8E8CE;
  x0 := x1;
  x1 := BAR_W - 24;
  c.FillRect(Rect(x0, y0, x1, y1));

  c.Pen.Color := $00C0C4CA;
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 8;
  c.Font.Color := $00909090;
  c.Brush.Style := bsClear;
  for i := 1 to 12 do
    begin
      gx := 24 + (i - GRADE_MIN) * gstep;
      c.Pen.Width := 1;
      c.MoveTo(Round(gx), y1);
      c.LineTo(Round(gx), y1 + 5);
      c.TextOut(Round(gx) - 4, y1 + 7, IntToStr(i));
    end;

  gl := 24 + (SPEC_GRADE - GRADE_MIN) * gstep;
  c.Pen.Color := $003030C0;
  c.Pen.Width := 2;
  c.MoveTo(Round(gl), y0 - 8);
  c.LineTo(Round(gl), y1 + 6);
  c.Font.Color := $003030C0;
  c.Font.Size := 8;
  c.TextOut(Round(gl) + 4, 4, '图纸 ≥ 6 级');

  if FGrade > 0 then
    begin
      gr := 24 + (FGrade - GRADE_MIN) * gstep;
      c.Pen.Color := $00202020;
      c.Pen.Width := 2;
      c.Brush.Style := bsSolid;
      c.Brush.Color := $00202020;
      c.Polygon([Point(Round(gr) - 7, y0 - 2), Point(Round(gr) + 7, y0 - 2), Point(Round(gr), y0 + 8)]);
      c.Brush.Style := bsClear;
      c.Font.Size := 10;
      c.Font.Style := [fsBold];
      c.Font.Color := CL_INK;
      c.TextOut(Round(gr) - 14, 4, Format('G %.1f', [FGrade]));
      c.Font.Style := [];
    end;

  imgBar.Picture.Bitmap := FBar;
end;

{ ------------------------------------------------------------------ kpi --- }

function TLayaGrainForm.LocalKey: string;
begin
  if FGrade >= 6.5 then Result := 'accept'
  else if FGrade >= 5.0 then Result := 'retest'
  else Result := 'reject';
end;

function TLayaGrainForm.VerdictText: string;
begin
  if FGrade <= 0 then
    Result := '先在照片上划一条测线'
  else if FGrade >= 6.5 then
    Result := Format('合格放行（G %.1f ≥ 6.5，细晶）', [FGrade])
  else if FGrade >= 5.0 then
    Result := Format('临界 G %.1f（5.0–6.5）：换视场再测三条', [FGrade])
  else
    Result := Format('粗晶 G %.1f < 5.0：不能放行，正火重做', [FGrade]);
end;

procedure TLayaGrainForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f µm（%d 个晶界）', [FLenUm, FCross]);
  lblV2.Caption := Format('%.1f µm', [MeanInterceptUm]);
  lblV3.Caption := Format('G %.1f', [FGrade]);
  lblV4.Caption := Format('%d 条', [FHistN]);
  lblV5.Caption := VerdictText;
  if FGrade >= 6.5 then lblV3.Font.Color := CL_GOOD
  else if FGrade >= 5.0 then lblV3.Font.Color := CL_ACC
  else lblV3.Font.Color := CL_BAD;
  lblV5.Font.Color := lblV3.Font.Color;
  if imgBar <> nil then RenderBar;
end;

{ --------------------------------------------------------------- 交互 --- }

procedure TLayaGrainForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  FDragging := True;
  FX1 := Max(2, Min(MW - 3, X));
  FY1 := Max(2, Min(MH - 3, Y));
  FX2 := FX1; FY2 := FY1;
end;

procedure TLayaGrainForm.StageMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
begin
  if not FDragging then Exit;
  FX2 := Max(2, Min(MW - 3, X));
  FY2 := Max(2, Min(MH - 3, Y));
  Measure;
  Render;
  RenderBar;
  lblV1.Caption := Format('%.0f µm（%d 个晶界）', [FLenUm, FCross]);
  lblV2.Caption := Format('%.1f µm', [FMeanUm]);
  lblV3.Caption := Format('G %.1f', [FGrade]);
end;

procedure TLayaGrainForm.StageMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  Measure;
  if (FLenUm > 20) and (FCross > 0) then
    begin
      if FHistN < 4 then
        begin
          FHistLen[FHistN] := FLenUm;
          FHistCross[FHistN] := FCross;
          FHX1[FHistN] := FX1; FHY1[FHistN] := FY1;
          FHX2[FHistN] := FX2; FHY2[FHistN] := FY2;
          Inc(FHistN);
        end
      else
        begin
          FHistLen[0] := FHistLen[1];
          FHistLen[1] := FHistLen[2];
          FHistLen[2] := FHistLen[3];
          FHistCross[0] := FHistCross[1];
          FHistCross[1] := FHistCross[2];
          FHistCross[2] := FHistCross[3];
          FHX1[0] := FHX1[1]; FHY1[0] := FHY1[1]; FHX2[0] := FHX2[1]; FHY2[0] := FHY2[1];
          FHX1[1] := FHX1[2]; FHY1[1] := FHY1[2]; FHX2[1] := FHX2[2]; FHY2[1] := FHY2[2];
          FHX1[2] := FHX1[3]; FHY1[2] := FHY1[3]; FHX2[2] := FHX2[3]; FHY2[2] := FHY2[3];
          FHistLen[3] := FLenUm;
          FHistCross[3] := FCross;
          FHX1[3] := FX1; FHY1[3] := FY1;
          FHX2[3] := FX2; FHY2[3] := FY2;
        end;
    end;
  UpdateKpi;
  Render;
  LogLine(Format('measure    : 长 %.0f µm，交 %d 个晶界，L %.1f µm，G %.1f，%s',
    [FLenUm, FCross, MeanInterceptUm, FGrade, VerdictText]));
end;

procedure TLayaGrainForm.btnAutoClick(Sender: TObject);
begin
  AutoMeasure;
  UpdateKpi;
  Render;
  LogLine(Format('automeasure: 三条测线，合计 %d 个晶界，L %.1f µm，G %.1f，%s',
    [FHistCross[0] + FHistCross[1] + FHistCross[2], FMeanUm, FGrade, VerdictText]));
end;

procedure TLayaGrainForm.btnClearClick(Sender: TObject);
begin
  ClearLines;
  LogLine('clear      : 清空测线');
end;

procedure TLayaGrainForm.btnFieldClick(Sender: TObject);
begin
  GenField(FSeed + 104729, SEEDS);
  ClearLines;
  Render;
  LogLine(Format('new field  : 换一个视场（seed %d，%d 颗晶粒）', [FSeed, SEEDS]));
end;

procedure TLayaGrainForm.btnOverheatClick(Sender: TObject);
begin
  GenField(FSeed + 7919, 12);
  ClearLines;
  Render;
  LogLine(Format('overheat   : 换一炉过热料（seed %d，只剩 %d 颗晶粒）——晶粒长大了', [FSeed, 12]));
end;

{ --------------------------------------------------------------- 服务 --- }

procedure TLayaGrainForm.AttachService;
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

procedure TLayaGrainForm.AttachWork;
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

procedure TLayaGrainForm.AttachDone;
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

procedure TLayaGrainForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaGrainForm.btnAdviceClick(Sender: TObject);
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
    'Metallography, austenitic steel, 200x, field 248 by 184 micrometres. ' +
    'Mean intercept length %.1f micrometres over %d test lines, grain size grade G %.1f ' +
    '(ASTM E112 formula). Drawing calls for G 6.0 minimum; release needs 6.5, ' +
    '5.0 to 6.5 is borderline and should be re-measured on other fields, below 5.0 is coarse grain. ' +
    'Question: accept, retest or reject?',
    [MeanInterceptUm, Max(1, FHistN), FGrade]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide the disposition of this heat treatment batch.');
  LayaChoiceOption(FQuestions.O['disposition'], 'accept', 'Release the batch');
  LayaChoiceOption(FQuestions.O['disposition'], 'retest', 'Measure more fields before deciding');
  LayaChoiceOption(FQuestions.O['disposition'], 'reject', 'Coarse grain, renormalise');

  LogLine(Format('advice     : local=%s (G %.1f)', [LocalKey, FGrade]));
  lblAdvice.Caption := '（laya 正在看截距与级差…）';
  TLayaBusy.Show(Self, '正在判合不合格…', '模型看 G 级与图纸要求');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaGrainForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaGrainForm.AdviceDone;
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
      '一致 → 按这个走，报告上写 G ' + Format('%.1f', [FGrade]) + '、' + IntToStr(Max(1, FHistN)) + ' 条测线。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以照片上数出来的晶界为准（船级社认 GB/T 6394 的数）。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaGrainForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('seeds|%d', [FSeedCount]));
    sl.Add(Format('lines|%d', [Max(1, FHistN)]));
    sl.Add(Format('last_len_um|%.1f', [FLenUm]));
    sl.Add(Format('last_crossings|%d', [FCross]));
    sl.Add(Format('L_um|%.2f', [MeanInterceptUm]));
    sl.Add(Format('grade_G|%.2f', [FGrade]));
    sl.Add(Format('spec_G|%.1f', [SPEC_GRADE]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaGrainForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaGrainForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      AutoMeasure;
      UpdateKpi;
      Render;
      LogLine(Format('selftest   : 三条测线 %d 个晶界，L %.1f µm，G %.1f，%s',
        [FHistCross[0] + FHistCross[1] + FHistCross[2], FMeanUm, FGrade, VerdictText]));
      Update;
      Application.ProcessMessages;
      Sleep(120);
      Update;
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaGrainForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  FDragging := False;
  FHistN := 0;
  FCross := 0;
  FLenUm := 0; FMeanUm := 0; FGrade := 0;

  Caption := '金相晶粒度 · 这块料是几级（VCL）';
  ClientWidth := 1180;
  ClientHeight := 820;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;
  KeyPreview := True;

  GenField(20261209, SEEDS);

  BuildUi;
  Render;
  RenderBar;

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

  LogLine(Format('field      : 200× 金相，%d 颗等轴晶，1 px = %.1f µm，要求 ≥ %.0f 级',
    [SEEDS, UM_PER_PX, SPEC_GRADE]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaGrainForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaGrainForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FRaw);
  FreeAndNil(FBar);
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaGrainForm.BuildUi;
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
      Caption := '金相晶粒度 · 这块料是几级';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1140; Height := 20; AutoSize := False;
      Caption := '用途：热处理出炉判晶粒度（GB/T 6394 截点法）。显微镜下数晶界最费眼，报告却只写一个 G——这里把照片"长"出来，划一条线就数给你看。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1140; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在照片上按住鼠标划一条测线（划到哪数到哪）→ ② 看下方 G 标尺上箭头落在哪 → ③ 点【自动测三条】按标准取 2 横 1 斜 → ④ 点【让 laya 判合不合格】';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1150; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1140; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 100; Width := 660; Height := 578;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 6; Width := 630; Height := 18; AutoSize := False;
      Caption := '金相照片（200×，1 px = 0.4 µm）· 红线 = 本次测线，橙线 = 已记的测线，绿刺 = 穿过的晶界';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgStage := TImage.Create(Self);
  with imgStage do
    begin
      Parent := pnlStage; Left := 10; Top := 28; Width := MW; Height := MH;
      Stretch := False; Proportional := False; Cursor := crCross;
      OnMouseDown := StageMouseDown;
      OnMouseMove := StageMouseMove;
      OnMouseUp := StageMouseUp;
    end;
  lblBarCap := TLabel.Create(Self);
  with lblBarCap do
    begin
      Parent := pnlStage; Left := 12; Top := 494; Width := 630; Height := 16; AutoSize := False;
      Caption := 'GB/T 6394 晶粒度标尺（箭头 = 本视场测得的 G；竖线 = 图纸要求的 6 级）';
      Font.Size := 8; Font.Color := CL_MUTE;
    end;
  imgBar := TImage.Create(Self);
  with imgBar do
    begin
      Parent := pnlStage; Left := 10; Top := 512; Width := BAR_W; Height := BAR_H;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 858; Top := 100; Width := 310; Height := 578;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '本次测线'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 66; Caption := '平均截距 L'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 84; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 120; Caption := '晶粒度 G（GB/T 6394）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 138; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := CL_ACC; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 186; Caption := '已测测线'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 204; Caption := '0 条'; Font.Size := 10; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 238; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do begin Parent := pnlRight; Left := 16; Top := 256; Width := 280; Height := 44; AutoSize := False;
    WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC; end;

  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 16; Top := 310; Width := 130; Height := 30;
      Caption := '自动测三条'; OnClick := btnAutoClick; Font.Size := 9;
    end;
  btnClear := TButton.Create(Self);
  with btnClear do
    begin
      Parent := pnlRight; Left := 154; Top := 310; Width := 130; Height := 30;
      Caption := '清空'; OnClick := btnClearClick; Font.Size := 9;
    end;
  btnField := TButton.Create(Self);
  with btnField do
    begin
      Parent := pnlRight; Left := 16; Top := 346; Width := 130; Height := 30;
      Caption := '换一个视场'; OnClick := btnFieldClick; Font.Size := 9;
    end;
  btnOverheat := TButton.Create(Self);
  with btnOverheat do
    begin
      Parent := pnlRight; Left := 154; Top := 346; Width := 130; Height := 30;
      Caption := '换一炉过热料'; OnClick := btnOverheatClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 382; Width := 130; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 154; Top := 382; Width := 130; Height := 30;
      Caption := '让 laya 判合不合格'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 420; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，"合不合格"按照片上数出来的晶界定）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 498; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：G = −6.6438·lg(L) − 3.288（L = 平均截距 mm，GB/T 6394 / ASTM E112）。' +
        '≥6.5 放行；5.0–6.5 补测；<5.0 判粗晶，正火重做。照片按 Voronoi 晶粒 + 孪晶生成，比例尺 200×。';
    end;
end;

procedure TLayaGrainForm.LayoutStage;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaGrainForm.FormResize(Sender: TObject);
begin
  LayoutStage;
end;

end.
