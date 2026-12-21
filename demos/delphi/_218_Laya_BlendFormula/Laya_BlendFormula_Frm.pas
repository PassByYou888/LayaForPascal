unit Laya_BlendFormula_Frm;
// ============================================================================
//  _218_Laya_BlendFormula - 复配配方 · 三种料怎么配才不苦（VCL）
//
//  Why this demo exists: 饮料/调味复配是三个数在打架——甜味剂多了发苦、
//  酸味剂多了涩、固形物少了寡淡；再加一条成本线（元/kg），配方员只能
//  "先照老配方，再小样试"。这里把三组分画成三元图：颜色就是口感分，
//  灰区是超预算，把配方点在图上拖，分和成本立刻变；再让 COBYLA 在
//  "总和 100% + 每料 5–70% + 成本 ≤ 预算" 的约束下找最高分。
//
//  Files next to the exe:
//      _218_Laya_BlendFormula_service.json
//      _218_Laya_BlendFormula_run.log
//      _218_Laya_BlendFormula_stats.csv
//      _218_Laya_BlendFormula_screen.png
//
//  Command line: -selftest  跑一遍优化、出图、截图、退出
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
  Laya.Async, Laya.Vcl.Bridge,
  Z.Learn.Type_LIB, Z.Learn.NLOPT.Types, Z.Learn.NLOPT, Z.Learn.NLOPT.COBYLA;

const
  TW = 640;                 // 三元图位图
  TH = 470;
  VX = 320; VY = 26;        // 顶点（甜味剂 100%）
  LX = 24;  LY = 430;       // 左下（酸味剂 100%）
  RX = 616; RY = 430;       // 右下（固形物 100%）
  BW = 640;                 // 味觉条位图
  BH = 74;
  MIN_PART = 5.0;           // 每料下限 %
  MAX_PART = 70.0;          // 每料上限 %
  BUDGET = 19.0;            // 元/kg
  PA = 18.0; PB = 42.0; PC = 9.0;

type
  TBlendCtx = record
    Budget: Double;
  end;
  PBlendCtx = ^TBlendCtx;

  TLayaBlendForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnOptClick(Sender: TObject);
    procedure btnGridClick(Sender: TObject);
    procedure btnOldClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure StageMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure StageMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure StageMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FTri, FBars: TBitmap;
    FA, FB, FC: Double;              // 当前配方 %
    FOldA, FOldB, FOldC: Double;
    FOptA, FOptB, FOptC, FOptScore, FOptCost: Double;
    FGridScore, FGridCost: Double;
    FGridEvals: Integer;
    FCobylaOk: Boolean;
    FDragging: Boolean;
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
    imgTri, imgBars: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnOpt, btnGrid, btnOld, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutStage;
    function  ScoreAt(const A, B, C: Double): Double;
    function  CostAt(const A, B, C: Double): Double;
    function  BitternessAt(const A, C: Double): Double;
    procedure RenderTri;
    procedure RenderBars;
    procedure UpdateKpi;
    procedure SetMix(const A, B, C: Double);
    procedure GridBest;
    procedure RunCobyla;
    function  LocalKey: string;
    function  VerdictText: string;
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
  LayaBlendForm: TLayaBlendForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020D0;

var
  GCtx: TBlendCtx;

{ ------------------------------------------------------------- 响应面 --- }

function BlendScore(const A, B, C: Double): Double;
var
  v: Double;
begin
  // 口感分（%）：峰值在 38/22/40，甜与酸有交互（甜多酸少会发苦）
  v := 92
    - 0.030 * Sqr(A - 38)
    - 0.055 * Sqr(B - 22)
    - 0.020 * Sqr(C - 40)
    - 0.020 * (A - 38) * (B - 22);
  Result := Max(0, Min(100, v));
end;

function TLayaBlendForm.ScoreAt(const A, B, C: Double): Double;
begin
  Result := BlendScore(A, B, C);
end;

function TLayaBlendForm.CostAt(const A, B, C: Double): Double;
begin
  Result := (PA * A + PB * B + PC * C) / 100;
end;

function TLayaBlendForm.BitternessAt(const A, C: Double): Double;
begin
  Result := Max(0, Min(100, (A - 30) * 2.6 + Max(0, 30 - C) * 1.4));
end;

{ ------------------------------------------------------------ NLOPT --- }

function BlendObjF(const N: Integer; const X: PLFloat; const G: PLFloat; const D: Pointer): Double;
var
  a, b, c: Double;
begin
  a := X[0]; b := X[1]; c := 1 - a - b;
  Result := -BlendScore(a * 100, b * 100, c * 100);
end;

function BlendConCost(const N: Integer; const X: PLFloat; const G: PLFloat; const D: Pointer): Double;
var
  a, b, c: Double;
  ctx: PBlendCtx;
begin
  ctx := PBlendCtx(D);
  a := X[0]; b := X[1]; c := 1 - a - b;
  // ≤ 0 才算可行
  Result := (PA * a + PB * b + PC * c) - ctx.Budget;
end;

function BlendConCLo(const N: Integer; const X: PLFloat; const G: PLFloat; const D: Pointer): Double;
var
  c: Double;
begin
  c := 1 - X[0] - X[1];
  Result := (MIN_PART / 100) - c;
end;

function BlendConCHi(const N: Integer; const X: PLFloat; const G: PLFloat; const D: Pointer): Double;
var
  c: Double;
begin
  c := 1 - X[0] - X[1];
  Result := c - (MAX_PART / 100);
end;

procedure TLayaBlendForm.RunCobyla;
var
  opt: TNloptOpt;
  lo, hi: TLVec;
  x: TLVec;
  f: Double;
  r: TNloptResult;
  opts, oa, ob, oc: Double;
begin
  FCobylaOk := False;
  opt := TNloptOpt.Create(nlopt_LN_COBYLA, 2);
  try
    SetLength(lo, 2); SetLength(hi, 2);
    lo[0] := MIN_PART / 100; lo[1] := MIN_PART / 100;
    hi[0] := MAX_PART / 100; hi[1] := MAX_PART / 100;
    opt.Set_Lower_Bounds_Vec(lo);
    opt.Set_Upper_Bounds_Vec(hi);
    opt.Set_Min_Objective(@BlendObjF, nil);
    GCtx.Budget := BUDGET;
    opt.Add_Inequality_Constraint(@BlendConCost, @GCtx, 1E-4);
    opt.Add_Inequality_Constraint(@BlendConCLo, @GCtx, 1E-4);
    opt.Add_Inequality_Constraint(@BlendConCHi, @GCtx, 1E-4);
    opt.Set_Maxeval(900);
    opt.Set_Xtol_Rel(1E-4);

    SetLength(x, 2);
    x[0] := FA / 100; x[1] := FB / 100;
    r := opt.Optimize(x, f);
    if (r = nlopt_SUCCESS) or (r = nlopt_XTOL_REACHED) or (r = nlopt_FTOL_REACHED) then
      begin
        oa := x[0] * 100;
        ob := x[1] * 100;
        oc := 100 - oa - ob;
        if (oa >= MIN_PART - 0.5) and (ob >= MIN_PART - 0.5) and (oc >= MIN_PART - 0.5) then
          begin
            opts := BlendScore(oa, ob, oc);
            FCobylaOk := True;
            FOptA := oa; FOptB := ob; FOptC := oc;
            FOptScore := opts;
            FOptCost := CostAt(oa, ob, oc);
            LogLine(Format('cobyla     : %.1f/%.1f/%.1f → 口感 %.1f，成本 %.2f 元/kg（%d 次评估）',
              [oa, ob, oc, opts, FOptCost, opt.Get_Num_Evals]));
          end;
      end;
    if not FCobylaOk then
      LogLine(Format('cobyla     : 没收敛（%s），改用网格结果', [opt.Get_ErrMsg]));
  finally
    opt.Free;
  end;
end;

procedure TLayaBlendForm.GridBest;
var
  a, b, c, best, s: Double;
  ba, bb, bc: Double;
  da, db: Double;
begin
  best := -1; ba := 38; bb := 22; bc := 40;
  FGridEvals := 0;
  // 第一遍 1% 步长
  a := MIN_PART;
  while a <= MAX_PART do
    begin
      b := MIN_PART;
      while b <= MAX_PART do
        begin
          c := 100 - a - b;
          Inc(FGridEvals);
          if (c >= MIN_PART) and (c <= MAX_PART) and (CostAt(a, b, c) <= BUDGET) then
            begin
              s := BlendScore(a, b, c);
              if s > best then
                begin
                  best := s; ba := a; bb := b; bc := c;
                end;
            end;
          b := b + 1;
        end;
      a := a + 1;
    end;
  // 第二遍 ±1% 内 0.1% 加密
  da := -1;
  while da <= 1.0001 do
    begin
      db := -1;
      while db <= 1.0001 do
        begin
          a := ba + da; b := bb + db; c := 100 - a - b;
          if (a >= MIN_PART) and (b >= MIN_PART) and (c >= MIN_PART) and
             (a <= MAX_PART) and (b <= MAX_PART) and (c <= MAX_PART) and
             (CostAt(a, b, c) <= BUDGET) then
            begin
              s := BlendScore(a, b, c);
              if s > best then
                begin
                  best := s; ba := a; bb := b; bc := c;
                end;
            end;
          db := db + 0.1;
        end;
      da := da + 0.1;
    end;
  FGridScore := best;
  FGridCost := CostAt(ba, bb, bc);
  LogLine(Format('grid       : 穷举 %d 个配方，最优 %.1f/%.1f/%.1f → 口感 %.1f，成本 %.2f 元/kg',
    [FGridEvals, ba, bb, bc, best, FGridCost]));
end;

{ ---------------------------------------------------------------- 绘图 --- }

procedure TLayaBlendForm.RenderTri;
var
  c: TCanvas;
  x, y, i: Integer;
  a, rem, u, b, cc, s, cost: Double;
  xl, xr: Double;
  v: Byte;
  r, g, bl: Integer;
  over: Boolean;
begin
  if FTri = nil then
    begin
      FTri := TBitmap.Create;
      FTri.Width := TW;
      FTri.Height := TH;
      FTri.PixelFormat := pf32bit;
    end;

  // 先把整张刷白，再逐像素填三角内部
  FTri.Canvas.Brush.Color := clWhite;
  FTri.Canvas.FillRect(Rect(0, 0, TW, TH));

  for y := VY to RY do
    begin
      a := (RY - y) / (RY - VY);          // 顶点分量 0..1
      rem := 1 - a;
      xl := VX * a + LX * rem;
      xr := VX * a + RX * rem;
      for x := Round(xl) to Round(xr) do
        begin
          if xr - xl < 0.5 then Continue;
          u := (x - xl) / (xr - xl);
          cc := u * rem;
          b := rem - cc;
          s := BlendScore(a * 100, b * 100, cc * 100);
          cost := (PA * a * 100 + PB * b * 100 + PC * cc * 100) / 100;

          // 5 段色带：70 以下红 → 90 以上绿
          if s < 74 then begin r := 224; g := 150; bl := 130; end
          else if s < 80 then begin r := 240; g := 200; bl := 120; end
          else if s < 85 then begin r := 244; g := 228; bl := 140; end
          else if s < 89 then begin r := 190; g := 226; bl := 160; end
          else begin r := 120; g := 200; bl := 130; end;

          over := cost > BUDGET;
          if over then
            begin
              // 超预算：去饱和 + 斜线
              v := Byte((r * 30 + g * 59 + bl * 11) div 100);
              if ((x + y) mod 7) = 0 then v := Max(0, v - 55);
              r := Round(v * 0.45 + 222 * 0.55);
              g := r; bl := r;
            end;

          FTri.Canvas.Pixels[x, y] := RGB(r, g, bl);
        end;
    end;

  c := FTri.Canvas;
  c.Brush.Style := bsClear;
  c.Font.Name := 'Microsoft YaHei UI';

  // 三角边
  c.Pen.Color := $00606060;
  c.Pen.Width := 2;
  c.MoveTo(VX, VY);
  c.LineTo(LX, LY);
  c.LineTo(RX, RY);
  c.LineTo(VX, VY);

  // 5% 下限线（每料 5%）
  c.Pen.Color := $009080C0;
  c.Pen.Style := psDot;
  c.Pen.Width := 1;
  for i := 0 to 2 do
    begin
      // i=0: a=5%；i=1: b=5%；i=2: c=5%
      if i = 0 then
        begin
          a := 0.05; rem := 0.95;
          c.MoveTo(Round(VX * a + LX * rem), Round(VY * a + LY * rem));
          c.LineTo(Round(VX * a + RX * rem), Round(VY * a + RY * rem));
        end
      else if i = 1 then
        begin
          // b = 5%：(a95,b5,c0) → (a0,b5,c95)
          c.MoveTo(Round(VX * 0.95 + LX * 0.05), Round(VY * 0.95 + LY * 0.05));
          c.LineTo(Round(RX * 0.95 + LX * 0.05), Round(RY * 0.95 + LY * 0.05));
        end
      else
        begin
          // c = 5%：(a95,b0,c5) → (a0,b95,c5)
          c.MoveTo(Round(VX * 0.95 + RX * 0.05), Round(VY * 0.95 + RY * 0.05));
          c.LineTo(Round(LX * 0.95 + RX * 0.05), Round(LY * 0.95 + RY * 0.05));
        end;
    end;

  c.Pen.Style := psSolid;

  // 三个顶点标签
  c.Font.Size := 10;
  c.Font.Style := [fsBold];
  c.Font.Color := $00404040;
  c.TextOut(VX - 46, VY - 22, '甜味剂 A');
  c.TextOut(LX + 40, LY - 40, '酸味剂 B');
  c.TextOut(RX - 120, RY - 40, '固形物 C');

  // 优化点（空心圈）
  if FCobylaOk or (FGridScore > 0) then
    begin
      a := FOptA / 100; b := FOptB / 100; cc := FOptC / 100;
      x := Round(VX * a + LX * b + RX * cc);
      y := Round(VY * a + LY * b + RY * cc);
      c.Pen.Color := $00202020;
      c.Pen.Width := 2;
      c.Brush.Style := bsClear;
      c.Ellipse(x - 7, y - 7, x + 7, y + 7);
      c.Font.Size := 8;
      c.Font.Color := $00202020;
      c.TextOut(x + 9, y - 8, Format('优化 %.1f 分', [FOptScore]));
    end;

  // 当前配方点
  begin
    a := FA / 100; b := FB / 100; cc := FC / 100;
    x := Round(VX * a + LX * b + RX * cc);
    y := Round(VY * a + LY * b + RY * cc);
    c.Brush.Style := bsSolid;
    c.Brush.Color := $002020C8;
    c.Pen.Color := clWhite;
    c.Pen.Width := 2;
    c.Ellipse(x - 6, y - 6, x + 6, y + 6);
    c.Brush.Style := bsClear;
    c.Font.Size := 9;
    c.Font.Color := $002020C8;
    c.TextOut(x + 10, y + 12, Format('当前 %.0f/%.0f/%.0f', [FA, FB, FC]));
  end;

  c.Font.Size := 8;
  c.Font.Color := $00707070;
  c.TextOut(10, TH - 18, '颜色 = 口感分（红低绿高）· 灰斜线 = 成本超预算 · 细线 = 每料 5% 下限');

  imgTri.Picture.Bitmap := FTri;
end;

procedure TLayaBlendForm.RenderBars;
var
  c: TCanvas;
  i, x0, x1, y: Integer;
  vals: array[0..2] of Double;
  names: array[0..2] of string;
  cols: array[0..2] of TColor;
  lab: array[0..2] of string;
begin
  if FBars = nil then
    begin
      FBars := TBitmap.Create;
      FBars.Width := BW;
      FBars.Height := BH;
    end;
  c := FBars.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := $00FAFBFC;
  c.FillRect(Rect(0, 0, BW, BH));
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 9;

  vals[0] := Min(100, FA * 2.4);
  vals[1] := Min(100, FB * 3.1);
  vals[2] := BitternessAt(FA, FC);
  names[0] := '甜'; names[1] := '酸'; names[2] := '苦';
  cols[0] := $0050A0E8; cols[1] := $0030B0D0; cols[2] := $004050C0;

  for i := 0 to 2 do
    begin
      y := 10 + i * 22;
      c.Brush.Style := bsClear;
      c.Font.Color := $00505050;
      c.TextOut(8, y - 1, names[i]);
      c.Brush.Style := bsSolid;
      c.Brush.Color := $00E4E6EA;
      c.FillRect(Rect(28, y, 428, y + 14));
      c.Brush.Color := cols[i];
      c.FillRect(Rect(28, y, 28 + Round(vals[i] / 100 * 400), y + 14));
      c.Brush.Style := bsClear;
      c.Font.Color := $00606060;
      lab[i] := Format('%.0f', [vals[i]]);
      c.TextOut(436, y - 1, lab[i]);
    end;

  c.Font.Size := 8;
  c.Font.Color := $00808080;
  c.TextOut(480, 12, Format('成本 %.2f 元/kg', [CostAt(FA, FB, FC)]));
  c.TextOut(480, 32, Format('预算 %.2f', [BUDGET]));
  if CostAt(FA, FB, FC) > BUDGET then
    begin
      c.Font.Color := CL_BAD;
      c.TextOut(480, 52, '超预算');
    end
  else
    begin
      c.Font.Color := CL_GOOD;
      c.TextOut(480, 52, '在预算内');
    end;

  imgBars.Picture.Bitmap := FBars;
end;

{ ------------------------------------------------------------------ kpi --- }

function TLayaBlendForm.LocalKey: string;
var
  s, cost: Double;
begin
  s := ScoreAt(FA, FB, FC);
  cost := CostAt(FA, FB, FC);
  if (cost <= BUDGET + 0.05) and (s >= 85) then Result := 'brew'
  else if (s >= 80) or (cost <= BUDGET * 1.05) then Result := 'adjust'
  else Result := 'reject';
end;

function TLayaBlendForm.VerdictText: string;
var
  s, cost: Double;
begin
  s := ScoreAt(FA, FB, FC);
  cost := CostAt(FA, FB, FC);
  if cost > BUDGET + 0.005 then
    Result := Format('超预算 %.2f 元/kg：这个配方报不上去', [cost])
  else if s < 80 then
    Result := Format('口感 %.0f 分偏低：苦味压不住', [s])
  else if s < 85 then
    Result := Format('口感 %.0f 分凑合：小样再试一轮', [s])
  else if cost > BUDGET * 0.97 then
    Result := Format('可试产（踩预算线 %.2f）', [cost])
  else
    Result := Format('可试产：%.0f 分 / %.2f 元/kg', [s, cost]);
end;

procedure TLayaBlendForm.UpdateKpi;
var
  s: Double;
begin
  s := ScoreAt(FA, FB, FC);
  lblV1.Caption := Format('%.0f / %.0f / %.0f', [FA, FB, FC]);
  lblV2.Caption := Format('%.1f 分', [s]);
  lblV3.Caption := Format('%.2f 元/kg（预算 %.0f）', [CostAt(FA, FB, FC), BUDGET]);
  if FCobylaOk then
    lblV4.Caption := Format('%.1f 分 / %.2f（COBYLA）', [FOptScore, FOptCost])
  else if FOptScore > 0 then
    lblV4.Caption := Format('%.1f 分 / %.2f（穷举）', [FOptScore, FOptCost])
  else
    lblV4.Caption := '还没算';
  lblV5.Caption := VerdictText;
  if CostAt(FA, FB, FC) > BUDGET then lblV5.Font.Color := CL_BAD
  else if s < 85 then lblV5.Font.Color := CL_ACC
  else lblV5.Font.Color := CL_GOOD;
  lblV2.Font.Color := lblV5.Font.Color;
end;

procedure TLayaBlendForm.SetMix(const A, B, C: Double);
begin
  FA := Max(MIN_PART, Min(MAX_PART, A));
  FB := Max(MIN_PART, Min(MAX_PART, B));
  FC := 100 - FA - FB;
  if FC < MIN_PART then
    begin
      FC := MIN_PART;
      FB := 100 - FA - FC;
      if FB < MIN_PART then
        begin
          FB := MIN_PART;
          FA := 100 - FB - FC;
        end;
    end;
  if FC > MAX_PART then FC := MAX_PART;
end;

{ --------------------------------------------------------------- 交互 --- }

procedure TLayaBlendForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  a, rem, xl, xr, u, c: Double;
begin
  if Button <> mbLeft then Exit;
  if (Y < VY) or (Y > RY) then Exit;
  FDragging := True;
  a := (RY - Y) / (RY - VY);
  rem := 1 - a;
  xl := VX * a + LX * rem;
  xr := VX * a + RX * rem;
  if (X < xl) or (X > xr) then Exit;
  u := (X - xl) / Max(0.001, xr - xl);
  c := u * rem;
  SetMix(a * 100, (rem - c) * 100, c * 100);
  RenderTri;
  RenderBars;
  UpdateKpi;
end;

procedure TLayaBlendForm.StageMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  a, rem, xl, xr, u, c: Double;
begin
  if not FDragging then Exit;
  a := (RY - Y) / (RY - VY);
  a := Max(0.001, Min(0.999, a));
  rem := 1 - a;
  xl := VX * a + LX * rem;
  xr := VX * a + RX * rem;
  u := (X - xl) / Max(0.001, xr - xl);
  u := Max(0.001, Min(0.999, u));
  c := u * rem;
  SetMix(a * 100, (rem - c) * 100, c * 100);
  RenderTri;
  RenderBars;
  UpdateKpi;
end;

procedure TLayaBlendForm.StageMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  FDragging := False;
  LogLine(Format('drag       : 配方 %.1f/%.1f/%.1f → 口感 %.1f，成本 %.2f，%s',
    [FA, FB, FC, ScoreAt(FA, FB, FC), CostAt(FA, FB, FC), VerdictText]));
end;

procedure TLayaBlendForm.btnOptClick(Sender: TObject);
begin
  RunCobyla;
  if FCobylaOk then
    begin
      SetMix(FOptA, FOptB, FOptC);
      LogLine(Format('apply      : 采用 COBYLA 配方 %.1f/%.1f/%.1f，口感 %.1f，成本 %.2f',
        [FA, FB, FC, ScoreAt(FA, FB, FC), CostAt(FA, FB, FC)]));
    end
  else if FGridScore > 0 then
    begin
      // COBYLA 不成，退回穷举结果
      FOptA := FA; FOptB := FB; FOptC := FC;
      FOptScore := FGridScore; FOptCost := FGridCost;
    end;
  RenderTri;
  RenderBars;
  UpdateKpi;
end;

procedure TLayaBlendForm.btnGridClick(Sender: TObject);
begin
  GridBest;
  FOptScore := FGridScore;
  FOptCost := FGridCost;
  RenderTri;
  RenderBars;
  UpdateKpi;
end;

procedure TLayaBlendForm.btnOldClick(Sender: TObject);
begin
  SetMix(FOldA, FOldB, FOldC);
  RenderTri;
  RenderBars;
  UpdateKpi;
  LogLine(Format('old recipe : 老师傅配方 30/30/40 → 口感 %.1f，成本 %.2f，%s',
    [ScoreAt(FA, FB, FC), CostAt(FA, FB, FC), VerdictText]));
end;

{ --------------------------------------------------------------- 服务 --- }

procedure TLayaBlendForm.AttachService;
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

procedure TLayaBlendForm.AttachWork;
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

procedure TLayaBlendForm.AttachDone;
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

procedure TLayaBlendForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaBlendForm.btnAdviceClick(Sender: TObject);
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
    'Beverage blend, three components in percent: sweetener A %.0f, acid B %.0f, ' +
    'solids C %.0f. Mouthfeel score %.1f out of 100, bitterness index %.0f, ' +
    'cost %.2f yuan per kg against a budget of %.0f. Each component must stay ' +
    'between 5 and 70 percent. Score 85 plus is acceptable, cost must not exceed budget. ' +
    'Question: brew, adjust or reject?',
    [FA, FB, FC, ScoreAt(FA, FB, FC), BitternessAt(FA, FC), CostAt(FA, FB, FC), BUDGET]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition',
    'Decide what to do with this blend formula.');
  LayaChoiceOption(FQuestions.O['disposition'], 'brew', 'Run a pilot batch with this formula');
  LayaChoiceOption(FQuestions.O['disposition'], 'adjust', 'Tune the formula or the budget first');
  LayaChoiceOption(FQuestions.O['disposition'], 'reject', 'Reject the formula and start over');

  LogLine(Format('advice     : local=%s（%.1f 分 / %.2f 元）',
    [LocalKey, ScoreAt(FA, FB, FC), CostAt(FA, FB, FC)]));
  lblAdvice.Caption := '（laya 正在看口感与成本…）';
  TLayaBusy.Show(Self, '正在判能不能试产…', '模型看口感分与预算');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaBlendForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaBlendForm.AdviceDone;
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
      '一致 → 按这个配方打小样，先跑 20 L。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以三元图上算出来的分和成本为准。' + sLineBreak +
      '试产评审看的是配方单，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaBlendForm.SaveStatsCsv;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('mix|%.1f/%.1f/%.1f', [FA, FB, FC]));
    sl.Add(Format('score|%.1f', [ScoreAt(FA, FB, FC)]));
    sl.Add(Format('cost|%.2f', [CostAt(FA, FB, FC)]));
    sl.Add(Format('budget|%.1f', [BUDGET]));
    sl.Add(Format('bitterness|%.0f', [BitternessAt(FA, FC)]));
    sl.Add(Format('grid_best|%.1f', [FGridScore]));
    sl.Add(Format('cobyla_best|%.1f', [FOptScore]));
    sl.Add(Format('cobyla_ok|%s', [BoolToStr(FCobylaOk, True)]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaBlendForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaBlendForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      GridBest;
      RunCobyla;
      if FCobylaOk then SetMix(FOptA, FOptB, FOptC);
      RenderTri;
      RenderBars;
      UpdateKpi;
      LogLine(Format('selftest   : 配方 %.1f/%.1f/%.1f，口感 %.1f，成本 %.2f，%s',
        [FA, FB, FC, ScoreAt(FA, FB, FC), CostAt(FA, FB, FC), VerdictText]));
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

procedure TLayaBlendForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FCobylaOk := False;
  FOptScore := 0; FGridScore := 0;

  FOldA := 30; FOldB := 30; FOldC := 40;
  FA := FOldA; FB := FOldB; FC := FOldC;
  FDragging := False;

  Caption := '复配配方 · 三种料怎么配才不苦（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;
  KeyPreview := True;

  BuildUi;
  RenderTri;
  RenderBars;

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
  LogLine(Format('blend      : 三组分复配，价格 A %.0f / B %.0f / C %.0f 元/kg，预算 %.0f，每料 %.0f–%.0f%%',
    [PA, PB, PC, BUDGET, MIN_PART, MAX_PART]));
  LogLine(Format('old recipe : 30/30/40 → 口感 %.1f，成本 %.2f，%s',
    [ScoreAt(FA, FB, FC), CostAt(FA, FB, FC), VerdictText]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBlendForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaBlendForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FTri);
  FreeAndNil(FBars);
end;

{ -------------------------------------------------------------------- ui --- }

procedure TLayaBlendForm.BuildUi;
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
      Caption := '复配配方 · 三种料怎么配才不苦';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1020; Height := 20; AutoSize := False;
      Caption := '用途：甜味剂/酸味剂/固形物三组分复配，甜多则苦、酸多则涩、固形物少则寡淡，还要压住成本——配方员只能"先照老配方再试"。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1020; Height := 20; AutoSize := False;
      Caption := '操作路径：① 在三角图里按住鼠标拖 = 改配方（三种料自动归一到 100%）→ ② 看颜色（口感）和灰斜线（超预算）→ ③ 点【COBYLA 优化】让它在约束里找最高分 → ④ 点【老师傅配方】对比';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1030; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1020; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 2; Width := 650; Height := 18; AutoSize := False;
      Caption := '三元配方图（A 甜味剂 % / B 酸味剂 % / C 固形物 %，合计 100%）· 拖动蓝点改配方';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgTri := TImage.Create(Self);
  with imgTri do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := TW; Height := TH;
      Stretch := False; Proportional := False; Cursor := crHandPoint;
      OnMouseDown := StageMouseDown;
      OnMouseMove := StageMouseMove;
      OnMouseUp := StageMouseUp;
    end;
  lblBarCap := TLabel.Create(Self);
  with lblBarCap do
    begin
      Parent := pnlStage; Left := 12; Top := 496; Width := 650; Height := 16; AutoSize := False;
      Caption := '预测味觉（按配方算，不是实测）· 苦味由"甜味剂过量 + 固形物不足"决定';
      Font.Size := 8; Font.Color := CL_MUTE;
    end;
  imgBars := TImage.Create(Self);
  with imgBars do
    begin
      Parent := pnlStage; Left := 10; Top := 514; Width := BW; Height := BH;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '当前配方 A/B/C（%）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := ''; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 68; Caption := '口感分'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 86; Caption := ''; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 124; Caption := '成本（含预算）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 142; Caption := ''; Font.Size := 11; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 174; Caption := '优化结果'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 192; Caption := '还没算'; Font.Size := 11; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 230; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do begin Parent := pnlRight; Left := 16; Top := 248; Width := 282; Height := 48; AutoSize := False;
    WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC; end;

  btnOpt := TButton.Create(Self);
  with btnOpt do
    begin
      Parent := pnlRight; Left := 16; Top := 302; Width := 130; Height := 30;
      Caption := 'COBYLA 优化'; OnClick := btnOptClick; Font.Size := 9;
    end;
  btnGrid := TButton.Create(Self);
  with btnGrid do
    begin
      Parent := pnlRight; Left := 154; Top := 302; Width := 130; Height := 30;
      Caption := '穷举对比'; OnClick := btnGridClick; Font.Size := 9;
    end;
  btnOld := TButton.Create(Self);
  with btnOld do
    begin
      Parent := pnlRight; Left := 16; Top := 338; Width := 130; Height := 30;
      Caption := '老师傅配方'; OnClick := btnOldClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 154; Top := 338; Width := 130; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 374; Width := 268; Height := 30;
      Caption := '让 laya 判能不能试产'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 412; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，"试不试"按三元图上算的分和成本定）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 494; Width := 282; Height := 96; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：口感分 = 92 − 0.030(A−38)² − 0.055(B−22)² − 0.020(C−40)² − 0.020(A−38)(B−22)；' +
        '成本 = 18A + 42B + 9C（元/kg，A/B/C 为百分数）。约束：合计 100%、每料 5–70%、成本 ≤ 19。' +
        'COBYLA 与穷举同时算，取好的那个。';
    end;
end;

procedure TLayaBlendForm.LayoutStage;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaBlendForm.FormResize(Sender: TObject);
begin
  LayoutStage;
end;

end.
