unit _218_Laya_BlendFormula_LCL_Frm;
// ============================================================================
//  _218_Laya_BlendFormula_LCL - 复配配方 · 三种料怎么配才不苦（Lazarus / LCL）
//
//  Ported from S:\LayaPascal_Demo\_218_Laya_BlendFormula (VCL). Same ternary
//  response surface, same 5-70 % limits, same 19 yuan/kg budget, and the same
//  two solvers (exhaustive grid and Z.Learn.NLOPT COBYLA).
//
//  Why this demo exists: a beverage blend is three numbers fighting each other -
//  too much sweetener turns bitter, too much acid turns harsh, too little solids
//  tastes thin - plus a cost line in yuan per kg. A formulator can only start
//  from the old recipe and try samples. Here the three components are drawn as
//  a ternary map where the colour is the mouthfeel score and the hatched grey
//  area is over budget; dragging the formula dot moves score and cost at once,
//  and COBYLA searches the constrained optimum.
//
//  score = 92 - 0.030(A-38)^2 - 0.055(B-22)^2 - 0.020(C-40)^2 - 0.020(A-38)(B-22)
//  cost  = (18A + 42B + 9C) / 100        (A/B/C in percent)
//
//  Files next to the exe:
//      _218_Laya_BlendFormula_LCL_service.json / _run.log / _stats.csv
//      _218_Laya_BlendFormula_LCL_screen.png / _wide.png / _narrow.png
//
//  Command line: -selftest   grid + COBYLA, draw, capture, save, exit
// ============================================================================
{$IFDEF FPC}
  {$mode objfpc}{$H+}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, Math, Types, StrUtils,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy,
  Z.Learn.Type_LIB, Z.Learn.NLOPT.Types, Z.Learn.NLOPT, Z.Learn.NLOPT.COBYLA;

const
  TW = 640;                 // ternary bitmap
  TH = 470;
  VX = 320; VY = 26;        // apex: sweetener 100 %
  LX = 24;  LY = 430;       // bottom left: acid 100 %
  RX = 616; RY = 430;       // bottom right: solids 100 %
  BW = 640;                 // taste bar bitmap
  BH = 74;
  MIN_PART = 5.0;           // per component, percent
  MAX_PART = 70.0;
  BUDGET = 19.0;            // yuan per kg
  PRICE_A = 18.0; PRICE_B = 42.0; PRICE_C = 9.0;

type
  TBlendCtx = record
    LimitYuan: Double;
  end;
  PBlendCtx = ^TBlendCtx;

  TLayaBlendForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgTri: TImage;
    lblBarCap: TLabel;
    imgBars: TImage;
    pnlRight: TPanel;
    lblCap1: TLabel;
    lblV1: TLabel;
    lblCap2: TLabel;
    lblV2: TLabel;
    lblCap3: TLabel;
    lblV3: TLabel;
    lblCap4: TLabel;
    lblV4: TLabel;
    lblCap5: TLabel;
    lblV5: TLabel;
    btnOpt: TButton;
    btnGrid: TButton;
    btnOld: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
    FA, FB, FC: Double;              // current formula, percent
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
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest,
      FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    procedure LayoutStage;
    function ScoreAt(const A, B, C: Double): Double;
    function CostAt(const A, B, C: Double): Double;
    function BitternessAt(const A, C: Double): Double;
    procedure RenderTri;
    procedure RenderBars;
    procedure UpdateKpi;
    procedure SetMix(const A, B, C: Double);
    procedure GridBest;
    procedure RunCobyla;
    function LocalKey: string;
    function VerdictText: string;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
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

{$R *.lfm}

const
  CL_BG = TColor($00F6F7F9);
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020D0);

var
  GBud: Double = BUDGET;

{ ------------------------------------------------------- response surface --- }

function BlendScore(const A, B, C: Double): Double;
var
  v: Double;
begin
  // Mouthfeel score out of 100; peak at 38/22/40 with a sweet-sour interaction.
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
  Result := (PRICE_A * A + PRICE_B * B + PRICE_C * C) / 100;
end;

function TLayaBlendForm.BitternessAt(const A, C: Double): Double;
begin
  Result := Max(0, Min(100, (A - 30) * 2.6 + Max(0, 30 - C) * 1.4));
end;

{ ------------------------------------------------------------------ NLOPT --- }

// Two free variables: x[0] = A, x[1] = B, and C follows from the sum to 100 %.
function BlendObjF(const N: Integer; const X: PLFloat; const G: PLFloat;
  const D: Pointer): Double;
var
  a, b, c: Double;
begin
  a := X[0];
  b := X[1];
  c := 1 - a - b;
  Result := -BlendScore(a * 100, b * 100, c * 100);
end;

function BlendConCost(const N: Integer; const X: PLFloat; const G: PLFloat;
  const D: Pointer): Double;
var
  a, b, c: Double;
begin
  a := X[0];
  b := X[1];
  c := 1 - a - b;
  Result := (PRICE_A * a + PRICE_B * b + PRICE_C * c) - GBud;   // <= 0 is feasible
end;

function BlendConCLo(const N: Integer; const X: PLFloat; const G: PLFloat;
  const D: Pointer): Double;
var
  c: Double;
begin
  c := 1 - X[0] - X[1];
  Result := (MIN_PART / 100) - c;
end;

function BlendConCHi(const N: Integer; const X: PLFloat; const G: PLFloat;
  const D: Pointer): Double;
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
    SetLength(lo, 2);
    SetLength(hi, 2);
    lo[0] := MIN_PART / 100; lo[1] := MIN_PART / 100;
    hi[0] := MAX_PART / 100; hi[1] := MAX_PART / 100;
    opt.Set_Lower_Bounds_Vec(lo);
    opt.Set_Upper_Bounds_Vec(hi);
    opt.Set_Min_Objective(@BlendObjF, nil);
    GBud := BUDGET;
    opt.Add_Inequality_Constraint(@BlendConCost, nil, 1E-4);
    opt.Add_Inequality_Constraint(@BlendConCLo, nil, 1E-4);
    opt.Add_Inequality_Constraint(@BlendConCHi, nil, 1E-4);
    opt.Set_Maxeval(900);
    opt.Set_Xtol_Rel(1E-4);

    SetLength(x, 2);
    x[0] := FA / 100;
    x[1] := FB / 100;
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
            FOptA := oa;
            FOptB := ob;
            FOptC := oc;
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
  best := -1;
  ba := 38; bb := 22; bc := 40;
  FGridEvals := 0;
  // Pass 1: one percent steps.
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
                  best := s;
                  ba := a; bb := b; bc := c;
                end;
            end;
          b := b + 1;
        end;
      a := a + 1;
    end;
  // Pass 2: 0.1 percent refinement within +-1 percent of the winner.
  da := -1;
  while da <= 1.0001 do
    begin
      db := -1;
      while db <= 1.0001 do
        begin
          a := ba + da;
          b := bb + db;
          c := 100 - a - b;
          if (a >= MIN_PART) and (b >= MIN_PART) and (c >= MIN_PART) and
             (a <= MAX_PART) and (b <= MAX_PART) and (c <= MAX_PART) and
             (CostAt(a, b, c) <= BUDGET) then
            begin
              s := BlendScore(a, b, c);
              if s > best then
                begin
                  best := s;
                  ba := a; bb := b; bc := c;
                end;
            end;
          db := db + 0.1;
        end;
      da := da + 0.1;
    end;
  FGridScore := best;
  FGridCost := CostAt(ba, bb, bc);
  // Keep the winning mix so the caller can adopt it.
  FOptA := ba; FOptB := bb; FOptC := bc;
  LogLine(Format('grid       : 穷举 %d 个配方，最优 %.1f/%.1f/%.1f → 口感 %.1f，成本 %.2f 元/kg',
    [FGridEvals, ba, bb, bc, best, FGridCost]));
end;

{ --------------------------------------------------------------- drawing --- }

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

  // White first, then fill the triangle pixel by pixel.
  FTri.Canvas.Brush.Color := clWhite;
  FTri.Canvas.FillRect(Rect(0, 0, TW, TH));

  for y := VY to RY do
    begin
      a := (RY - y) / (RY - VY);          // apex share 0..1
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
          cost := (PRICE_A * a * 100 + PRICE_B * b * 100 + PRICE_C * cc * 100) / 100;

          // Five colour bands: red below 74, green above 89.
          if s < 74 then begin r := 224; g := 150; bl := 130; end
          else if s < 80 then begin r := 240; g := 200; bl := 120; end
          else if s < 85 then begin r := 244; g := 228; bl := 140; end
          else if s < 89 then begin r := 190; g := 226; bl := 160; end
          else begin r := 120; g := 200; bl := 130; end;

          over := cost > BUDGET;
          if over then
            begin
              // Over budget: desaturate and hatch.
              v := Byte((r * 30 + g * 59 + bl * 11) div 100);
              if ((x + y) mod 7) = 0 then v := Max(0, v - 55);
              r := Round(v * 0.45 + 222 * 0.55);
              g := r;
              bl := r;
            end;

          FTri.Canvas.Pixels[x, y] := RGBToColor(r, g, bl);
        end;
    end;

  c := FTri.Canvas;
  c.Brush.Style := bsClear;
  c.Font.Name := 'Microsoft YaHei UI';

  // Triangle edges.
  c.Pen.Color := TColor($00606060);
  c.Pen.Width := 2;
  c.MoveTo(VX, VY);
  c.LineTo(LX, LY);
  c.LineTo(RX, RY);
  c.LineTo(VX, VY);

  // The 5 % lower limit for each component.
  c.Pen.Color := TColor($009080C0);
  c.Pen.Style := psDot;
  c.Pen.Width := 1;
  for i := 0 to 2 do
    begin
      if i = 0 then
        begin
          a := 0.05; rem := 0.95;
          c.MoveTo(Round(VX * a + LX * rem), Round(VY * a + LY * rem));
          c.LineTo(Round(VX * a + RX * rem), Round(VY * a + RY * rem));
        end
      else if i = 1 then
        begin
          // b = 5 %: (a95,b5,c0) to (a0,b5,c95)
          c.MoveTo(Round(VX * 0.95 + LX * 0.05), Round(VY * 0.95 + LY * 0.05));
          c.LineTo(Round(RX * 0.95 + LX * 0.05), Round(RY * 0.95 + LY * 0.05));
        end
      else
        begin
          // c = 5 %: (a95,b0,c5) to (a0,b95,c5)
          c.MoveTo(Round(VX * 0.95 + RX * 0.05), Round(VY * 0.95 + RY * 0.05));
          c.LineTo(Round(LX * 0.95 + RX * 0.05), Round(LY * 0.95 + RY * 0.05));
        end;
    end;

  c.Pen.Style := psSolid;

  // Corner labels.
  c.Font.Size := 10;
  c.Font.Style := [fsBold];
  c.Font.Color := TColor($00404040);
  c.TextOut(VX - 46, VY - 22, '甜味剂 A');
  c.TextOut(LX + 40, LY - 40, '酸味剂 B');
  c.TextOut(RX - 120, RY - 40, '固形物 C');

  // Optimum, hollow ring.
  if FCobylaOk or (FGridScore > 0) then
    begin
      a := FOptA / 100; b := FOptB / 100; cc := FOptC / 100;
      x := Round(VX * a + LX * b + RX * cc);
      y := Round(VY * a + LY * b + RY * cc);
      c.Pen.Color := TColor($00202020);
      c.Pen.Width := 2;
      c.Brush.Style := bsClear;
      c.Ellipse(x - 7, y - 7, x + 7, y + 7);
      c.Font.Size := 8;
      c.Font.Color := TColor($00202020);
      c.TextOut(x + 9, y - 8, Format('优化 %.1f 分', [FOptScore]));
    end;

  // Current formula.
  a := FA / 100;
  b := FB / 100;
  cc := FC / 100;
  x := Round(VX * a + LX * b + RX * cc);
  y := Round(VY * a + LY * b + RY * cc);
  c.Brush.Style := bsSolid;
  c.Brush.Color := TColor($002020C8);
  c.Pen.Color := clWhite;
  c.Pen.Width := 2;
  c.Ellipse(x - 6, y - 6, x + 6, y + 6);
  c.Brush.Style := bsClear;
  c.Font.Size := 9;
  c.Font.Color := TColor($002020C8);
  c.TextOut(x + 10, y + 12, Format('当前 %.0f/%.0f/%.0f', [FA, FB, FC]));

  c.Font.Size := 8;
  c.Font.Color := TColor($00707070);
  c.TextOut(10, TH - 18, '颜色 = 口感分（红低绿高）· 灰斜线 = 成本超预算 · 细线 = 每料 5% 下限');

  imgTri.Picture.Assign(FTri);
end;

procedure TLayaBlendForm.RenderBars;
var
  c: TCanvas;
  i, x0: Integer;
  y: Integer;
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
  c.Brush.Color := TColor($00FAFBFC);
  c.FillRect(Rect(0, 0, BW, BH));
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 9;

  vals[0] := Min(100, FA * 2.4);
  vals[1] := Min(100, FB * 3.1);
  vals[2] := BitternessAt(FA, FC);
  names[0] := '甜'; names[1] := '酸'; names[2] := '苦';
  cols[0] := TColor($0050A0E8);
  cols[1] := TColor($0030B0D0);
  cols[2] := TColor($004050C0);

  for i := 0 to 2 do
    begin
      y := 10 + i * 22;
      c.Brush.Style := bsClear;
      c.Font.Color := TColor($00505050);
      c.TextOut(8, y - 1, names[i]);
      c.Brush.Style := bsSolid;
      c.Brush.Color := TColor($00E4E6EA);
      c.FillRect(Rect(28, y, 428, y + 14));
      c.Brush.Color := cols[i];
      c.FillRect(Rect(28, y, 28 + Round(vals[i] / 100 * 400), y + 14));
      c.Brush.Style := bsClear;
      c.Font.Color := TColor($00606060);
      lab[i] := Format('%.0f', [vals[i]]);
      c.TextOut(436, y - 1, lab[i]);
    end;

  c.Font.Size := 8;
  c.Font.Color := TColor($00808080);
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

  imgBars.Picture.Assign(FBars);
end;

{ -------------------------------------------------------------------- kpi --- }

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

{ --------------------------------------------------------------- interact --- }

procedure TLayaBlendForm.StageMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  a, rem, xl, xr, u, cc: Double;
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
  cc := u * rem;
  SetMix(a * 100, (rem - cc) * 100, cc * 100);
  RenderTri;
  RenderBars;
  UpdateKpi;
end;

procedure TLayaBlendForm.StageMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  a, rem, xl, xr, u, cc: Double;
begin
  if not FDragging then Exit;
  a := (RY - Y) / (RY - VY);
  a := Max(0.001, Min(0.999, a));
  rem := 1 - a;
  xl := VX * a + LX * rem;
  xr := VX * a + RX * rem;
  u := (X - xl) / Max(0.001, xr - xl);
  u := Max(0.001, Min(0.999, u));
  cc := u * rem;
  SetMix(a * 100, (rem - cc) * 100, cc * 100);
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
      // COBYLA failed: fall back on the exhaustive result.
      FOptA := FA; FOptB := FB; FOptC := FC;
      FOptScore := FGridScore;
      FOptCost := FGridCost;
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

{ --------------------------------------------------------------- service --- }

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

procedure TLayaBlendForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok  : ' + FLayaWhy);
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
  FRunner.Start(@AttachWork, @AttachDone);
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
  FRunner.Start(@AdviceWork, @AdviceDone);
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
  key := '';
  p := 0;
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '一致 → 按这个配方打小样，先跑 20 L。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + local + LineEnding +
      '不一致 → 以三元图上算出来的分和成本为准。' + LineEnding +
      '试产评审看的是配方单，不是模型的判断。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaBlendForm.SaveStatsCsv;
var
  sl: TStringList;
  fn: string;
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
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaBlendForm.SaveScreenshot;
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

procedure TLayaBlendForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaBlendForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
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
      LayaAuditLayout(Self, FBaseName, 1040);
      SaveScreenshot;
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------- form --- }

procedure TLayaBlendForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FCaptured := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FCobylaOk := False;
  FOptScore := 0;
  FGridScore := 0;

  FOldA := 30; FOldB := 30; FOldC := 40;
  FA := FOldA; FB := FOldB; FC := FOldC;
  FDragging := False;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LayoutStage;
  RenderTri;
  RenderBars;
  UpdateKpi;
  LogLine(Format('blend      : 三组分复配，价格 A %.0f / B %.0f / C %.0f 元/kg，预算 %.0f，每料 %.0f–%.0f%%',
    [PRICE_A, PRICE_B, PRICE_C, BUDGET, MIN_PART, MAX_PART]));
  LogLine(Format('old recipe : 30/30/40 → 口感 %.1f，成本 %.2f，%s',
    [ScoreAt(FA, FB, FC), CostAt(FA, FB, FC), VerdictText]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaBlendForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  if FTimer <> nil then FTimer.Enabled := False;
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

procedure TLayaBlendForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTri);
  FreeAndNil(FBars);
  FreeAndNil(FLog);
end;

procedure TLayaBlendForm.LayoutStage;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaBlendForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutStage;
end;

end.
