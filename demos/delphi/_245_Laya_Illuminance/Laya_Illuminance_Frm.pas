unit Laya_Illuminance_Frm;
// ============================================================================
//  _245_Laya_Illuminance - 车间照度：灯该怎么摆
//
//  行业痛点：新车间/仓库布灯，靠电工经验"看着差不多"，验收时拿照度计一测，
//  通道够、工位不够，或者中间亮、角落暗（均匀度不达标），整改就是挪灯位、加回路。
//  国标 GB 50034 对一般加工区要求 300 lx，均匀度 U0（最低/平均）不低于 0.5。
//
//  模型：高天棚灯按点光源近似，轴向光强 I0 = Phi/π，
//        工作面法向照度 E = MF · I0 · h / (d² + h²)^1.5，多灯叠加。
//        灯位可拖，拖完立刻重算整场 —— 所以画面上是一个真正的标量场。
//  画面：车间平面上的照度等值线热力图（蓝→青→绿→黄→红），100/200/300/400/500 lx
//        五条等值线，灯位符号 + 达标面积；右栏平均/最低/均匀度/达标面积。
// ============================================================================

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types, System.Generics.Collections,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;

  ROOM_W = 24.0;            // 车间 24 m
  ROOM_H = 16.0;            // 车间 16 m
  SCALE  = 20.0;            // 20 px / m
  GX0 = 26; GY0 = 62;       // 平面左上角（画布坐标）

  NGX = 48;                 // 网格：48 x 32 格（每格 0.5 m）
  NGY = 32;

  LPHI  = 24000.0;          // 单灯 24000 lm（240 W LED 高天棚）
  LMOUNT = 7.0;             // 安装高
  LWORK  = 0.85;            // 工作面高
  MF     = 0.75;            // 维护系数

  TARGET = 300.0;           // 要求照度 lx
  UMIN   = 0.45;            // 均匀度下限

  MAXL = 12;                // 最多 12 盏

type
  TLamp = record
    X, Y: Double;           // 车间坐标（m）
    Phi: Double;
  end;
  TLampArr = array[0..MAXL - 1] of TLamp;

  TLayaIlluminanceForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
  private
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FLog: TLayaRunLog;
    FConfig: TLayaServiceConfig;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FState, FQuestions: TZ_JsonObject;
    FRes: TLayaResult;
    FStates: TStringList;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FChart: TBitmap;

    // 灯位
    FLamps: TLampArr;
    FLampN: Integer;
    FDrag: Integer;
    FScene: Integer;
    FAutoLamps: TLampArr;
    fn, FGridRows, FGridCols: Integer;
    FAutoN: Integer;
    FAutoReady: Boolean;

    // 场
    FF: array[0..NGX, 0..NGY] of Double;
    FAvg, FMin, FU0, FPassPct: Double;
    FPassN: Integer;
    FNodeN: Integer;

    FLayaPick: string;
    FTopProb: Double;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    btnS0, btnS1, btnS2, btnAuto, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    function  FieldAt(const px, py: Double): Double;
    procedure CalcField;
    procedure LoadScene(const N: Integer);
    procedure AutoPlace;
    function  AutoFieldAvg: Double;
    function  ColOf(const E: Double): TColor;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    function  LocalKey: string;
    function  VerdictText: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnS0Click(Sender: TObject);
    procedure btnS1Click(Sender: TObject);
    procedure btnS2Click(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure AutoWork;
    procedure AutoDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaIlluminanceForm: TLayaIlluminanceForm;

implementation

{$R *.dfm}

const
  // 等值线等级
  LVS: array[0..4] of Double = (100, 200, 300, 400, 500);

function LampI0: Double;
begin
  Result := LPHI / Pi;
end;

function LampE(const lx, ly, px, py: Double): Double;
var
  d2, h2, r2: Double;
begin
  h2 := (LMOUNT - LWORK) * (LMOUNT - LWORK);
  d2 := (px - lx) * (px - lx) + (py - ly) * (py - ly);
  r2 := d2 + h2;
  Result := MF * LampI0 * (LMOUNT - LWORK) / (r2 * Sqrt(r2));
end;

{ ------------------------------------------------------------------ 场 --- }

function TLayaIlluminanceForm.FieldAt(const px, py: Double): Double;
var
  i: Integer;
  s: Double;
begin
  s := 0;
  for i := 0 to FLampN - 1 do
    s := s + LampE(FLamps[i].X, FLamps[i].Y, px, py);
  Result := s;
end;

procedure TLayaIlluminanceForm.CalcField;
var
  i, j: Integer;
  x, y, e, s: Double;
begin
  s := 0; FMin := 1e9; FPassN := 0;
  for i := 0 to NGX do
    for j := 0 to NGY do
      begin
        x := ROOM_W * i / NGX;
        y := ROOM_H * j / NGY;
        e := FieldAt(x, y);
        FF[i, j] := e;
        s := s + e;
        if e < FMin then FMin := e;
        if e >= TARGET then Inc(FPassN);
      end;
  FNodeN := (NGX + 1) * (NGY + 1);
  FAvg := s / FNodeN;
  if FAvg > 1e-9 then FU0 := FMin / FAvg else FU0 := 0;
  FPassPct := FPassN * 100.0 / FNodeN;
end;

procedure TLayaIlluminanceForm.LoadScene(const N: Integer);
var
  i: Integer;
begin
  FScene := N;
  if N = 1 then
    begin
      // 撤掉后排两盏：只剩 6 盏
      FLampN := 6;
      for i := 0 to 2 do
        begin
          FLamps[i].X := 3 + i * 6;  FLamps[i].Y := 5;
          FLamps[i].Phi := LPHI;
        end;
      for i := 0 to 2 do
        begin
          FLamps[3 + i].X := 3 + i * 6;  FLamps[3 + i].Y := 11;
          FLamps[3 + i].Phi := LPHI;
        end;
    end
  else if N = 2 then
    begin
      // 原方案再补一排：3 排 x 4 列 = 12 盏（按 16 m 进深分三排）
      FLampN := 12;
      for i := 0 to 3 do
        begin
          FLamps[i].X := 3 + i * 6;      FLamps[i].Y := 2.6;  FLamps[i].Phi := LPHI;
          FLamps[4 + i].X := 3 + i * 6;  FLamps[4 + i].Y := 8.0;  FLamps[4 + i].Phi := LPHI;
          FLamps[8 + i].X := 3 + i * 6;  FLamps[8 + i].Y := 13.4; FLamps[8 + i].Phi := LPHI;
        end;
    end
  else if (N = 3) and FAutoReady then
    begin
      FLampN := FAutoN;
      for i := 0 to FAutoN - 1 do FLamps[i] := FAutoLamps[i];
    end
  else
    begin
      // 原方案：4 x 2 均匀八盏
      FLampN := 8;
      for i := 0 to 3 do
        begin
          FLamps[i].X := 3 + i * 6;     FLamps[i].Y := 5;   FLamps[i].Phi := LPHI;
          FLamps[4 + i].X := 3 + i * 6; FLamps[4 + i].Y := 11;  FLamps[4 + i].Phi := LPHI;
        end;
      FScene := 0;
    end;
  FDrag := -1;
  CalcField;
end;

// 自动布灯：在"规则网格"里挑最好的排法（rows x cols = 灯数），共两种边距
// 真正吃 CPU 的一段，跑在 runner 线程里
procedure TLayaIlluminanceForm.AutoPlace;
var
  rows, cols, k, j2, ci, cj, inset: Integer;
  sx, sy, mgx, mgy, best, obj, e, s, mn, pn, avg, u0: Double;
  tmp: TLampArr;
  tn: Integer;
  bx: TLampArr;
  bn: Integer;
  bRows, bCols: Integer;
begin
  best := -1e9; bn := 0; bRows := 0; bCols := 0;
  fn := FLampN;
  for rows := 2 to 4 do
    begin
      if (fn mod rows) <> 0 then Continue;
      cols := fn div rows;
      if (cols < 2) or (cols > 6) then Continue;
      for inset := 0 to 1 do
        begin
          if inset = 0 then
            begin mgx := 0.5; mgy := 0.5; end
          else
            begin mgx := 0.38; mgy := 0.38; end;
          sx := ROOM_W / cols;
          sy := ROOM_H / rows;
          tn := 0;
          for j2 := 0 to rows - 1 do
            for k := 0 to cols - 1 do
              begin
                tmp[tn].X := sx * (k + mgx);
                tmp[tn].Y := sy * (j2 + mgy);
                tmp[tn].Phi := LPHI;
                Inc(tn);
              end;
          // 粗网格 2 m 评估
          s := 0; mn := 1e9; pn := 0;
          for ci := 0 to 12 do
            for cj := 0 to 8 do
              begin
                e := 0;
                for k := 0 to tn - 1 do
                  e := e + LampE(tmp[k].X, tmp[k].Y, ROOM_W * ci / 12, ROOM_H * cj / 8);
                s := s + e;
                if e < mn then mn := e;
                if e >= TARGET then pn := pn + 1;
              end;
          avg := s / (13 * 9);
          if avg > 1e-9 then u0 := mn / avg else u0 := 0;
          obj := (pn / (13 * 9)) * 100.0 + Min(u0, 0.8) * 15.0;
          if avg < TARGET then obj := obj - (TARGET - avg) * 2.0;
          if obj > best then
            begin
              best := obj; bn := tn; bRows := rows; bCols := cols;
              for k := 0 to tn - 1 do bx[k] := tmp[k];
            end;
        end;
    end;
  if bn > 0 then
    begin
      FLampN := bn;
      for k := 0 to bn - 1 do FLamps[k] := bx[k];
      FGridRows := bRows;
      FGridCols := bCols;
    end;
  FAutoN := FLampN;
  for k := 0 to FLampN - 1 do FAutoLamps[k] := FLamps[k];
  FAutoReady := True;
end;
function TLayaIlluminanceForm.AutoFieldAvg: Double;
begin
  CalcField;
  Result := FAvg;
end;

{ ------------------------------------------------------------------ 画 --- }

function TLayaIlluminanceForm.ColOf(const E: Double): TColor;
const
  LV: array[0..4] of Double = (0, 120, 250, 380, 520);
  CR: array[0..4] of Integer = (26, 34, 58, 236, 228);
  CG: array[0..4] of Integer = (36, 106, 184, 198, 112);
  CB: array[0..4] of Integer = (92, 194, 118, 56, 38);
var
  i: Integer;
  f: Double;
begin
  if E <= LV[0] then begin Result := RGB(CR[0], CG[0], CB[0]); Exit; end;
  for i := 1 to 4 do
    if E <= LV[i] then
      begin
        f := (E - LV[i - 1]) / (LV[i] - LV[i - 1]);
        Result := RGB(Round(CR[i - 1] + (CR[i] - CR[i - 1]) * f),
                      Round(CG[i - 1] + (CG[i] - CG[i - 1]) * f),
                      Round(CB[i - 1] + (CB[i] - CB[i - 1]) * f));
        Exit;
      end;
  Result := RGB(CR[4], CG[4], CB[4]);
end;

procedure TLayaIlluminanceForm.Render;
var
  cv: TCanvas;
  i, j, k, x, y, cw, ch: Integer;
  e: Double;
  lv, t: Double;
  pts: array[0..3] of TPoint;
  np: Integer;
  ax, ay, bx, by, cx2, cy2, dx2, dy2: Integer;
  vi, vj, vk, vl: Integer;

  procedure Edge(var np2: Integer; const x1, y1, v1, x2, y2, v2: Integer; const level: Double);
  begin
    if ((v1 < level) and (v2 >= level)) or ((v2 < level) and (v1 >= level)) then
      if np2 < 4 then
        begin
          if Abs(v2 - v1) < 1e-9 then t := 0.5 else t := (level - v1) / (v2 - v1);
          pts[np2].X := Round(x1 + (x2 - x1) * t);
          pts[np2].Y := Round(y1 + (y2 - y1) * t);
          Inc(np2);
        end;
  end;

begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Color := $002B2B2B;
  cv.Pen.Width := 1;

  cv.Font.Size := 13; cv.Font.Style := [fsBold];
  cv.TextOut(16, 4, '照度 —— 灯摆在哪儿，角落里亮不亮');
  cv.Font.Size := 9; cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(16, 27, Format('%d 盏 %.0f lm 高天棚灯，装高 %.0f m，工作面 %.2f m；要求 %.0f lx、均匀度 ≥ %.1f；可以拖灯',
    [FLampN, LPHI, LMOUNT, LWORK, TARGET, UMIN]));

  cw := Round(ROOM_W * SCALE / NGX);
  ch := Round(ROOM_H * SCALE / NGY);

  // 场地底色
  cv.Brush.Color := $00E8E6E2;
  cv.FillRect(Rect(GX0, GY0, GX0 + Round(ROOM_W * SCALE), GY0 + Round(ROOM_H * SCALE)));

  // 照度热力（每格取四角均值）
  for i := 0 to NGX - 1 do
    for j := 0 to NGY - 1 do
      begin
        e := (FF[i, j] + FF[i + 1, j] + FF[i, j + 1] + FF[i + 1, j + 1]) / 4;
        cv.Brush.Color := ColOf(e);
        x := GX0 + i * cw;
        y := GY0 + j * ch;
        cv.FillRect(Rect(x, y, x + cw + 1, y + ch + 1));
      end;

  // 等值线
  for k := 0 to 4 do
    begin
      lv := LVS[k];
      if lv >= 300 - 1e-6 then
        begin
          cv.Pen.Color := $00FFFFFF;
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Pen.Color := $00606060;
          cv.Pen.Width := 1;
        end;
      for i := 0 to NGX - 1 do
        for j := 0 to NGY - 1 do
          begin
            ax := GX0 + i * cw;      ay := GY0 + j * ch;
            bx := ax + cw;           by := ay;
            cx2 := ax + cw;          cy2 := ay + ch;
            dx2 := ax;               dy2 := ay + ch;
            vi := Round(FF[i, j] * 100);
            vj := Round(FF[i + 1, j] * 100);
            vk := Round(FF[i + 1, j + 1] * 100);
            vl := Round(FF[i, j + 1] * 100);
            np := 0;
            Edge(np, ax, ay, vi, bx, by, vj, lv * 100);
            Edge(np, bx, by, vj, cx2, cy2, vk, lv * 100);
            Edge(np, cx2, cy2, vk, dx2, dy2, vl, lv * 100);
            Edge(np, dx2, dy2, vl, ax, ay, vi, lv * 100);
            if np = 2 then
              begin
                cv.MoveTo(pts[0].X, pts[0].Y);
                cv.LineTo(pts[1].X, pts[1].Y);
              end
            else if np = 4 then
              begin
                cv.MoveTo(pts[0].X, pts[0].Y);
                cv.LineTo(pts[1].X, pts[1].Y);
                cv.MoveTo(pts[2].X, pts[2].Y);
                cv.LineTo(pts[3].X, pts[3].Y);
              end;
          end;
    end;
  cv.Pen.Width := 1;

  // 场地图框
  cv.Brush.Style := bsClear;
  cv.Pen.Color := $00585858;
  cv.Rectangle(GX0, GY0, GX0 + Round(ROOM_W * SCALE), GY0 + Round(ROOM_H * SCALE));

  // 坐标尺
  cv.Font.Size := 8; cv.Font.Color := $00707070;
  for i := 0 to 8 do
    begin
      x := GX0 + Round(i * 3 * SCALE);
      cv.Pen.Color := $00909090;
      cv.MoveTo(x, GY0 + Round(ROOM_H * SCALE));
      cv.LineTo(x, GY0 + Round(ROOM_H * SCALE) + 4);
      cv.TextOut(x - 8, GY0 + Round(ROOM_H * SCALE) + 6, IntToStr(i * 3) + ' m');
    end;

  // 灯位
  for k := 0 to FLampN - 1 do
    begin
      x := GX0 + Round(FLamps[k].X * SCALE);
      y := GY0 + Round(FLamps[k].Y * SCALE);
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := clWhite;
      cv.Pen.Color := $00303030;
      cv.Pen.Width := 2;
      cv.Ellipse(x - 8, y - 8, x + 8, y + 8);
      cv.Pen.Width := 1;
      cv.Pen.Color := $00202020;
      cv.MoveTo(x - 5, y); cv.LineTo(x + 5, y);
      cv.MoveTo(x, y - 5); cv.LineTo(x, y + 5);
      cv.Brush.Style := bsClear;
      cv.Font.Size := 7; cv.Font.Color := $00303030;
      cv.TextOut(x + 9, y - 10, 'L' + IntToStr(k + 1));
    end;

  // 图例色带
  x := GX0;
  y := GY0 + Round(ROOM_H * SCALE) + 24;
  cv.Brush.Style := bsSolid;
  for i := 0 to 99 do
    begin
      e := i * 6.5;
      cv.Brush.Color := ColOf(e);
      cv.FillRect(Rect(x + i * 2, y, x + i * 2 + 2, y + 12));
    end;
  cv.Pen.Color := $00808080;
  cv.Brush.Style := bsClear;
  cv.Rectangle(x, y, x + 200, y + 12);
  cv.Font.Size := 8; cv.Font.Color := $00606060;
  for i := 0 to 4 do
    cv.TextOut(x + Round(i * 100 / 2) - 8, y + 15, IntToStr(i * 150));
  cv.TextOut(x + 210, y + 1, 'lx');

  // 达标判断线说明
  cv.Font.Size := 9; cv.Font.Color := $00505050;
  cv.TextOut(GX0 + 250, y + 14, '白线圈 = ' + IntToStr(Round(TARGET)) + ' lx 达标线');

  // 右栏说明（画布右上留白处画一句结论）
  cv.Font.Size := 10; cv.Font.Style := [fsBold];
  if (FPassPct >= 90) and (FU0 >= UMIN) then
    cv.Font.Color := $00306020
  else
    cv.Font.Color := $002020C0;
  cv.TextOut(GX0, GY0 + Round(ROOM_H * SCALE) + 74, VerdictText);

  imgBoard.Picture.Bitmap.Width := PW;
  imgBoard.Picture.Bitmap.Height := PH;
  imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
end;

procedure TLayaIlluminanceForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.0f', [FAvg]);
  lblV2.Caption := Format('%.0f', [FMin]);
  lblV3.Caption := Format('%.2f', [FU0]);
  lblV4.Caption := Format('%.0f%%', [FPassPct]);
end;

procedure TLayaIlluminanceForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('lamps|%d', [FLampN]));
    sl.Add(Format('avg|%.1f', [FAvg]));
    sl.Add(Format('min|%.1f', [FMin]));
    sl.Add(Format('u0|%.3f', [FU0]));
    sl.Add(Format('pass_pct|%.1f', [FPassPct]));
    sl.Add(Format('target|%.0f', [TARGET]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaIlluminanceForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    begin
      mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
    end;
end;

function TLayaIlluminanceForm.LocalKey: string;
begin
  if (FPassPct >= 90) and (FU0 >= UMIN) then Result := 'accept'
  else if FAvg >= TARGET then Result := 'move_lamp'
  else Result := 'add_lamp';
end;

function TLayaIlluminanceForm.VerdictText: string;
begin
  if (FPassPct >= 90) and (FU0 >= UMIN) then
    Result := Format('达标：平均 %.0f lx、均匀度 %.2f，可以签字验收', [FAvg, FU0])
  else if FAvg >= TARGET then
    Result := Format('平均够了（%.0f lx）但均匀度只有 %.2f：角落是黑的，挪灯位而不是加灯', [FAvg, FU0])
  else
    Result := Format('平均才 %.0f lx：灯总量不够，得加灯或换大功率', [FAvg]);
end;

{ ------------------------------------------------------------------ 交互 --- }

procedure TLayaIlluminanceForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  k, lx, ly: Integer;
begin
  if Button <> mbLeft then Exit;
  FDrag := -1;
  for k := 0 to FLampN - 1 do
    begin
      lx := GX0 + Round(FLamps[k].X * SCALE);
      ly := GY0 + Round(FLamps[k].Y * SCALE);
      if (Abs(X - lx) <= 11) and (Abs(Y - ly) <= 11) then
        begin
          FDrag := k;
          Break;
        end;
    end;
end;

procedure TLayaIlluminanceForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  mx, my: Double;
begin
  if FDrag < 0 then Exit;
  mx := (X - GX0) / SCALE;
  my := (Y - GY0) / SCALE;
  if mx < 0.4 then mx := 0.4;
  if mx > ROOM_W - 0.4 then mx := ROOM_W - 0.4;
  if my < 0.4 then my := 0.4;
  if my > ROOM_H - 0.4 then my := ROOM_H - 0.4;
  FLamps[FDrag].X := Round(mx * 10) / 10;
  FLamps[FDrag].Y := Round(my * 10) / 10;
  CalcField;
  Render;
  UpdateKpi;
end;

procedure TLayaIlluminanceForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if FDrag < 0 then Exit;
  LogLine(Format('drag      : L%d 挪到 %.1f, %.1f m → 平均 %.0f lx，均匀度 %.2f，达标 %.0f%%',
    [FDrag + 1, FLamps[FDrag].X, FLamps[FDrag].Y, FAvg, FU0, FPassPct]));
  FDrag := -1;
end;

procedure TLayaIlluminanceForm.btnS0Click(Sender: TObject);
begin
  LoadScene(0);
  Render; UpdateKpi;
  LogLine(Format('preset    : 原方案 8 盏 → 平均 %.0f lx，最低 %.0f，均匀度 %.2f，达标 %.0f%%',
    [FAvg, FMin, FU0, FPassPct]));
end;

procedure TLayaIlluminanceForm.btnS1Click(Sender: TObject);
begin
  LoadScene(1);
  Render; UpdateKpi;
  LogLine(Format('preset    : 撤掉后排两盏（%d 盏）→ 平均 %.0f lx，最低 %.0f，达标 %.0f%%',
    [FLampN, FAvg, FMin, FPassPct]));
end;

procedure TLayaIlluminanceForm.btnS2Click(Sender: TObject);
begin
  LoadScene(2);
  Render; UpdateKpi;
  LogLine(Format('preset    : 补成三排（%d 盏）→ 平均 %.0f lx，均匀度 %.2f，达标 %.0f%%',
    [FLampN, FAvg, FU0, FPassPct]));
end;

procedure TLayaIlluminanceForm.btnAutoClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  TLayaBusy.Show(Self, '正在重新排灯位…', '8 盏 × 48 个候选位置 × 两轮');
  FRunner.Start(AutoWork, AutoDone);
end;

procedure TLayaIlluminanceForm.AutoWork;
begin
  AutoPlace;
end;

procedure TLayaIlluminanceForm.AutoDone;
begin
  TLayaBusy.Hide(Self);
  CalcField;
  Render; UpdateKpi;
  LogLine(Format('auto      : 排灯完成 → 平均 %.0f lx，最低 %.0f，均匀度 %.2f，达标 %.0f%%',
    [FAvg, FMin, FU0, FPassPct]));
end;

{ ------------------------------------------------------------------ 服务 --- }

procedure TLayaIlluminanceForm.AttachService;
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

procedure TLayaIlluminanceForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := ''; ok := False;
  try
    if FClient.Connect then ok := True
    else if FManager <> nil then ok := FManager.Attach(msg) and FClient.Connect;
    if ok then
      begin
        ok := FClient.Ping;
        if not ok then msg := 'channel opened but ping failed';
      end;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then msg := 'no message';
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaIlluminanceForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
      LogLine('attach ok  : ' + FConfig.Endpoint);
    end
  else
    begin
      lblService.Caption := '服务：连接失败（本机照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaIlluminanceForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaIlluminanceForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'A machine shop floor is 24 by 16 m. It has %d high-bay LED lamps of 24000 lumen each, ' +
    'mounted at 7 m over a work plane at 0.85 m. The lighting code wants 300 lux on the work plane ' +
    'and a uniformity (min/avg) of at least 0.45. Current measurement on a 0.5 m grid: average %.0f lux, ' +
    'minimum %.0f lux, uniformity %.2f, and only %.0f percent of the floor reaches 300 lux. ' +
    'Lamps can be moved freely or more lamps can be bought. ' +
    'Question: accept this layout, move the existing lamps, or add lamps?',
    [FLampN, FAvg, FMin, FU0, FPassPct]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'fix',
    'Decide what to do about the lighting layout, given a fixed code requirement and a fixed lamp count unless more are bought.');
  LayaChoiceOption(FQuestions.O['fix'], 'accept', 'The layout already meets the code, sign it off');
  LayaChoiceOption(FQuestions.O['fix'], 'move_lamp', 'Average is enough but the floor is uneven, move lamps');
  LayaChoiceOption(FQuestions.O['fix'], 'add_lamp', 'Total light is not enough, buy and add lamps');

  LogLine('advice    : 本机 ' + LocalKey + '（' + VerdictText + '）');
  lblAdvice.Caption := '（laya 正在看照度和均匀度…）';
  TLayaBusy.Show(Self, '正在判该挪灯还是加灯…', '模型看数字，本机重算全场');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaIlluminanceForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaIlluminanceForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('fix');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, LocalKey]));
  if key = LocalKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + LocalKey + sLineBreak + '不一致 —— 以现场照度计为准';
end;

procedure TLayaIlluminanceForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        LoadScene(0);
        LogLine(Format('selftest  : 原方案 %d 盏 → 平均 %.0f 最低 %.0f U0 %.2f 达标 %.0f%%（%s）',
          [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));
        LoadScene(1);
        LogLine(Format('selftest  : 撤两盏 %d 盏 → 平均 %.0f 最低 %.0f U0 %.2f 达标 %.0f%%（%s）',
          [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));
        LoadScene(2);
        LogLine(Format('selftest  : 加四盏 %d 盏 → 平均 %.0f 最低 %.0f U0 %.2f 达标 %.0f%%（%s）',
          [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));
        LoadScene(0);
        Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            Halt(2);
          end;
      end;
    end;
end;

{ ------------------------------------------------------------------ 壳 --- }

procedure TLayaIlluminanceForm.FormCreate(Sender: TObject);
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FAutoReady := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0; FDrag := -1;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '照度 · 灯该怎么摆（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  LoadScene(0);
  FLog.Write_('step       : field ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start     : %d 盏，平均 %.0f lx，最低 %.0f，均匀度 %.2f，达标 %.0f%% → %s',
    [FLampN, FAvg, FMin, FU0, FPassPct, LocalKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaIlluminanceForm.FormClose(Sender: TObject; var Action: TCloseAction);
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
    if FTimer <> nil then FTimer.Enabled := False;
    FLog.Write_('---- shut-down ----');
  finally
  end;
end;

procedure TLayaIlluminanceForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaIlluminanceForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 100;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8; Caption := '照度 · 灯该怎么摆';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 34; Width := 700; AutoSize := False;
      Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：新车间布灯，靠"看着差不多"装完，验收一测通道亮、工位暗，挪灯改回路都是钱。' +
        '这台把 24×16 m 场地按 0.5 m 网格算成一张照度场，蓝暗红亮，白圈是 300 lx 达标线。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 700; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption :=
        '操作：① 鼠标按住任一灯（L1…）直接拖到场地上任意位置，松手即重算 → ② 【原方案】' +
        '【撤两盏】【加四盏】切三档 → ③ 【自动布灯】让它自己重排（会遮 UI 算）→ ④ 【让 laya 判】';
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 736; Top := 34; Width := 300; AutoSize := False;
      Font.Size := 9; Font.Color := $00808080; Caption := '服务：尚未连接';
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 100; Width := 716; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3; Caption := '照度场 / 灯位 / 达标面积';
      Font.Size := 9; Font.Color := $00808080;
    end;

  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      OnMouseDown := BoardMouseDown;
      OnMouseMove := BoardMouseMove;
      OnMouseUp := BoardMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 100; Width := 312; Height := 616;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '平均照度 lx'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '最低照度 lx'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 26; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '均匀度 U0（≥0.45）'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '达标面积'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnS0 := TButton.Create(Self);
  with btnS0 do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 86; Height := 28;
      Caption := '原方案'; OnClick := btnS0Click;
    end;
  btnS1 := TButton.Create(Self);
  with btnS1 do
    begin
      Parent := pnlRight; Left := 110; Top := 128; Width := 86; Height := 28;
      Caption := '撤两盏'; OnClick := btnS1Click;
    end;
  btnS2 := TButton.Create(Self);
  with btnS2 do
    begin
      Parent := pnlRight; Left := 204; Top := 128; Width := 86; Height := 28;
      Caption := '加四盏'; OnClick := btnS2Click;
    end;
  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 86; Height := 28;
      Caption := '自动布灯'; OnClick := btnAutoClick;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 110; Top := 164; Width := 86; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 204; Top := 164; Width := 86; Height := 28;
      Caption := '让 laya 判'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 204; Width := 280; Height := 96;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 306; Width := 280; Height := 300;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这台在算什么' + sLineBreak + sLineBreak +
        '· 高天棚灯按点光源：I0 = Φ/π，' + sLineBreak +
        '  E = MF·I0·h / (d²+h²)^1.5，多灯相加。' + sLineBreak + sLineBreak +
        '· 场地按 0.5 m 网格取 49×33 个点，' + sLineBreak +
        '  每格四角取均值上色，100/200/300/' + sLineBreak +
        '  400/500 lx 各画一条等值线。' + sLineBreak + sLineBreak +
        '· 判据：达标面积 ≥ 90% 且 U0 ≥ 0.45 才算过；' + sLineBreak +
        '  平均够但均匀度差 → 挪灯；' + sLineBreak +
        '  平均都不够 → 加灯。' + sLineBreak + sLineBreak +
        '· 【自动布灯】是坐标轮换贪心：每盏在' + sLineBreak +
        '  3 m 网格的 48 个候选位里挑"达标面积' + sLineBreak +
        '  + 均匀度"最好的，跑两轮。它跑在' + sLineBreak +
        '  线程里，算的时候窗口被遮住。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 146;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;
end;

procedure TLayaIlluminanceForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaIlluminanceForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
