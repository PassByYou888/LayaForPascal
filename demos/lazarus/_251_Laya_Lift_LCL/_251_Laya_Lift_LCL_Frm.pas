unit _251_Laya_Lift_LCL_Frm;
// ============================================================================
//  _251_Laya_Lift - retro-fitting a lift: how do twelve flats split the bill?
//
//  The problem: a six-storey brick block from 1998, two flats per floor, twelve
//  households, no lift. The lift costs 780 thousand CNY, the city subsidises 200
//  thousand, so 580 thousand must be raised. Local rules need 10 of the 12
//  households to sign. How the money is split decides who signs: the ground floor
//  says it will never ride and will not pay, the sixth floor accepts the largest
//  share but cannot carry 120 thousand alone. Four common splits are laid out and
//  every flat has a pain threshold, so the demo works out which split can pass.
//
//  Splits: (1) equal (2) floor factor 0/0.5/1/1.3/1.6/2 (3) climbing effort,
//          i.e. floor index (4) steep ladder 0/0.25/0.75/1.25/2/3
//  Thresholds (thousand CNY): 0.6 / 2 / 4 / 6 / 8 / 10 per floor, +/-15% per flat
//  Rule: 10 signatures needed; among the splits that pass, take the one where the
//  top floor pays least.
//
//  Port notes:
//    * RGB() -> local MakeRGB();
//    * the inner helper of DrawSection used the identifier "signed" for a flag;
//      renamed "isOk" here because it reads like a modifier;
//    * the LCG (seed 20261211) must match bit for bit or the twelve thresholds and
//      therefore every amount change.
//
//  Files next to the exe (relative names only):
//      _251_Laya_Lift_LCL_run.log / _service.json / _stats.csv / _screen.png
//      _251_Laya_Lift_LCL_chart.png
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;

  NFLR  = 6;
  NPER  = 2;
  NHOUSE = NFLR * NPER;
  TOTCOST: Double = 78.0;   // total cost, thousand CNY
  SUBS: array[0..2] of Double = (20.0, 25.0, 30.0);   // three subsidy levels
  NEEDSIGN = 10;            // 10 of 12 flats must sign

  SECX0 = 24; SECX1 = 300;  // building section
  SECBASE = 430;            // ground line y
  SECFH = 62;               // floor height
  SHAFTX = 306;             // lift shaft

type
  TLayaLiftForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlStage: TPanel;
    lblStageCap: TLabel;
    imgBoard: TImage;
    pnlRight: TPanel;
    lblCap1: TLabel;
    lblV1: TLabel;
    lblCap2: TLabel;
    lblV2: TLabel;
    lblCap3: TLabel;
    lblV3: TLabel;
    lblCap4: TLabel;
    lblV4: TLabel;
    btnPlan: TButton;
    btnSubsidy: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
    procedure btnSubsidyClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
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
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FBaseName: string;
    FChart: TBitmap;

    FSelf: Double;                            // amount to raise
    FSub: Integer;                            // subsidy level 0..2
    FLimit: array[0..NHOUSE - 1] of Double;    // pain threshold per flat
    FAmt: array[0..3, 0..NFLR - 1] of Double;  // amount per floor for each split
    FSign: array[0..3] of Integer;
    FOverCnt: array[0..3] of Integer;
    FWorst: array[0..3] of Double;             // worst overshoot
    FWorstIdx: array[0..3] of Integer;
    FMaxAmt: array[0..3] of Double;
    FPlan: Integer;                            // split on screen 0..3
    FKey: string;                              // avg / floor / benefit / step
    FRnd: Cardinal;

    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    function  Rand01: Double;
    function  CoefOf(const m, f: Integer): Double;
    function  TotalCoef(const m: Integer): Double;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  PlanIdxOfKey(const k: string): Integer;
    procedure Compute;
    procedure PickLocal;
    function  SignOk(const m: Integer): Boolean;
    procedure Render;
    procedure DrawSection(const cv: TCanvas);
    procedure DrawPlans(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    function  VerdictText: string;
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaLiftForm: TLayaLiftForm;

implementation

{$R *.lfm}

const
  COEFT: array[0..3, 0..NFLR - 1] of Double = (
    (1.00, 1.00, 1.00, 1.00, 1.00, 1.00),
    (0.00, 0.50, 1.00, 1.30, 1.60, 2.00),
    (0.00, 1.00, 2.00, 3.00, 4.00, 5.00),
    (0.00, 0.25, 0.75, 1.25, 2.00, 3.00));
  LIMT: array[0..NFLR - 1] of Double = (0.6, 2.0, 4.0, 6.0, 8.0, 10.0);
  MNAME: array[0..3] of string = (
    '① 十二户平均摊',
    '② 按楼层系数（常见做法）',
    '③ 按爬楼受益（谁用得多谁担）',
    '④ 阶梯：低层免');
  SNAME: array[0..3] of string = (
    '① 平均', '② 楼层系数', '③ 爬楼受益', '④ 阶梯');

// Delphi's RGB() is a Windows macro; TColor is 0x00BBGGRR.
function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

function TLayaLiftForm.Rand01: Double;
begin
  FRnd := FRnd * 1103515245 + 12345;
  Result := ((FRnd shr 8) and $FFFFFF) / 16777216.0;
end;

function TLayaLiftForm.CoefOf(const m, f: Integer): Double;
begin
  Result := COEFT[m, f];
end;

function TLayaLiftForm.TotalCoef(const m: Integer): Double;
var
  f: Integer;
begin
  Result := 0;
  for f := 0 to NFLR - 1 do
    Result := Result + CoefOf(m, f) * NPER;
end;

function TLayaLiftForm.PlanName(const m: Integer): string;
begin
  Result := MNAME[m];
end;

function TLayaLiftForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'floor';
    2: Result := 'benefit';
    3: Result := 'step';
  else
    Result := 'avg';
  end;
end;

function TLayaLiftForm.PlanIdxOfKey(const k: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to 3 do
    if KeyOf(i) = k then
      begin
        Result := i;
        Exit;
      end;
end;

procedure TLayaLiftForm.Compute;
var
  m, f, k, idx, cnt: Integer;
  u, tc, over, worst: Double;
begin
  FSelf := TOTCOST - SUBS[FSub];

  FRnd := 20261211;
  for f := 0 to NFLR - 1 do
    for k := 0 to NPER - 1 do
      begin
        u := Rand01;
        FLimit[f * NPER + k] := LIMT[f] * (0.85 + 0.30 * u);
      end;

  for m := 0 to 3 do
    begin
      tc := TotalCoef(m);
      if tc <= 0 then tc := 1;
      for f := 0 to NFLR - 1 do
        FAmt[m, f] := FSelf * CoefOf(m, f) / tc;

      cnt := 0;
      worst := 0;
      for f := 0 to NFLR - 1 do
        for k := 0 to NPER - 1 do
          begin
            idx := f * NPER + k;
            over := FAmt[m, f] - FLimit[idx];
            if over > 0.0001 then
              begin
                Inc(cnt);
                if over > worst then
                  begin
                    worst := over;
                    FWorstIdx[m] := idx;
                  end;
              end;
          end;
      if worst <= 0.0001 then FWorstIdx[m] := -1;
      FOverCnt[m] := cnt;
      FSign[m] := NHOUSE - cnt;
      FWorst[m] := worst;
      FMaxAmt[m] := FAmt[m, NFLR - 1];
    end;

  PickLocal;
end;

procedure TLayaLiftForm.PickLocal;
var
  m, best: Integer;
  bestMax: Double;
  topOk: Boolean;
begin
  best := -1;
  bestMax := 1e9;
  for m := 0 to 3 do
    begin
      // both sixth-floor flats must accept the amount as well
      topOk := (FAmt[m, NFLR - 1] <= FLimit[NHOUSE - 2]) and
               (FAmt[m, NFLR - 1] <= FLimit[NHOUSE - 1]);
      if (FSign[m] >= NEEDSIGN) and topOk then
        if FMaxAmt[m] < bestMax - 0.0001 then
          begin
            bestMax := FMaxAmt[m];
            best := m;
          end;
    end;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 3 do
        if FSign[m] > FSign[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaLiftForm.SignOk(const m: Integer): Boolean;
var
  topLimit: Double;
begin
  topLimit := Min(FLimit[NHOUSE - 2], FLimit[NHOUSE - 1]);
  Result := (FSign[m] >= NEEDSIGN) and (FAmt[m, NFLR - 1] <= topLimit + 0.0001);
end;

function TLayaLiftForm.VerdictText: string;
var
  m: Integer;
  topLimit, short: Double;
begin
  m := FPlan;
  topLimit := Min(FLimit[NHOUSE - 2], FLimit[NHOUSE - 1]);
  short := FAmt[m, NFLR - 1] - topLimit;
  if (FSign[m] >= NEEDSIGN) and (short <= 0.0001) then
    Result := Format('%d 户签字、6 楼两户都点头 —— 可以报建，最高一户出 %.2f 万',
      [FSign[m], FMaxAmt[m]])
  else if FSign[m] >= NEEDSIGN then
    Result := Format('%d 户签字够了，可 6 楼最难受那户还差 %.2f 万 —— 就差这一步',
      [FSign[m], short])
  else
    Result := Format('只 %d 户签字，差 %d 户 —— 这一摊签不下来',
      [FSign[m], NEEDSIGN - FSign[m]]);
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaLiftForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := TColor($002B2B2B);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  自筹 %.0f 万（造价 78 - 补贴 %.0f）', [PlanName(FPlan), FSelf, SUBS[FSub]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 24, Format('12 户里要 %d 户签字；现在这一摊 %d 户签、%d 户觉得贵。绿点=签字，红点=不签。',
    [NEEDSIGN, FSign[FPlan], FOverCnt[FPlan]]));

  FStage := 'section';
  DrawSection(cv);
  FStage := 'plans';
  DrawPlans(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaLiftForm.DrawSection(const cv: TCanvas);
var
  f, k, idx, yb, yt, x0, x1, cw: Integer;
  amt, lim: Double;
  txt: string;
  okFlag: Boolean;

  procedure House(const hx, hy, hw, hh: Integer; const flat: Integer);
  var
    over: Double;
  begin
    over := FAmt[FPlan, flat div NPER] - FLimit[flat];
    okFlag := over <= 0.0001;
    cv.Brush.Style := bsSolid;
    if okFlag then cv.Brush.Color := MakeRGB(248, 251, 249)
    else cv.Brush.Color := MakeRGB(253, 236, 234);
    cv.FillRect(Rect(hx, hy, hx + hw, hy + hh));
    cv.Brush.Style := bsClear;
    cv.Pen.Color := MakeRGB(214, 218, 224);
    cv.Pen.Width := 1;
    cv.Rectangle(hx, hy, hx + hw, hy + hh);

    cv.Font.Size := 7;
    cv.Font.Style := [];
    cv.Font.Color := TColor($00808080);
    cv.Brush.Style := bsClear;
    cv.TextOut(hx + 4, hy + 3, Format('%d-%d', [flat div NPER + 1, flat mod NPER + 1]));

    cv.Font.Size := 11;
    cv.Font.Style := [fsBold];
    if okFlag then cv.Font.Color := MakeRGB(38, 108, 74)
    else cv.Font.Color := MakeRGB(186, 62, 56);
    cv.Brush.Style := bsClear;
    cv.TextOut(hx + 4, hy + 19, Format('%.2f', [FAmt[FPlan, flat div NPER]]));

    cv.Font.Size := 7;
    cv.Font.Style := [];
    cv.Font.Color := TColor($008C8C8C);
    cv.Brush.Style := bsClear;
    cv.TextOut(hx + 4, hy + 42, Format('万 · 上限 %.1f', [FLimit[flat]]));

    cv.Brush.Style := bsSolid;
    if okFlag then cv.Brush.Color := MakeRGB(88, 168, 116)
    else cv.Brush.Color := MakeRGB(206, 84, 76);
    cv.Ellipse(hx + hw - 14, hy + 7, hx + hw - 4, hy + 17);
    cv.Brush.Style := bsClear;
  end;

begin
  // roof
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := MakeRGB(226, 229, 234);
  cv.Polygon([Point(SECX0, 58), Point((SECX0 + SECX1) div 2, 34), Point(SECX1, 58)]);
  cv.Brush.Style := bsClear;

  for f := 0 to NFLR - 1 do
    begin
      yb := SECBASE - f * SECFH;
      yt := yb - SECFH;
      cw := (SECX1 - SECX0 - 4) div 2;

      cv.Brush.Style := bsSolid;
      cv.Brush.Color := MakeRGB(247, 248, 250);
      cv.FillRect(Rect(SECX0, yt, SECX1, yb));
      cv.Brush.Style := bsClear;
      cv.Pen.Color := MakeRGB(200, 204, 212);
      cv.Pen.Width := 1;
      cv.Rectangle(SECX0, yt, SECX1, yb);

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(140, 144, 152);
      cv.Brush.Style := bsClear;
      cv.TextOut(SECX0 - 18, yt + 24, Format('%dF', [f + 1]));

      House(SECX0 + 2, yt + 2, cw, SECFH - 4, f * NPER);
      House(SECX0 + 2 + cw, yt + 2, cw, SECFH - 4, f * NPER + 1);
    end;

  // lift shaft
  cv.Brush.Style := bsSolid;
  if SignOk(FPlan) then cv.Brush.Color := MakeRGB(224, 242, 232)
  else cv.Brush.Color := MakeRGB(240, 241, 244);
  cv.FillRect(Rect(SHAFTX, 58, SHAFTX + 20, SECBASE));
  cv.Brush.Style := bsClear;
  cv.Pen.Color := MakeRGB(150, 170, 158);
  cv.Pen.Width := 1;
  cv.Rectangle(SHAFTX, 58, SHAFTX + 20, SECBASE);

  // landing lines inside the shaft
  cv.Pen.Color := MakeRGB(190, 204, 196);
  for f := 1 to NFLR - 1 do
    begin
      yb := SECBASE - f * SECFH;
      cv.MoveTo(SHAFTX + 1, yb);
      cv.LineTo(SHAFTX + 19, yb);
    end;
  cv.Pen.Color := MakeRGB(214, 218, 224);

  // vertical label in the shaft
  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(90, 110, 96);
  cv.Brush.Style := bsClear;
  if SignOk(FPlan) then
    begin
      cv.TextOut(SHAFTX + 6, 150, '电');
      cv.TextOut(SHAFTX + 6, 170, '梯');
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(120, 150, 128);
      cv.TextOut(SHAFTX + 2, 210, '够');
      cv.TextOut(SHAFTX + 2, 224, '票');
    end
  else
    begin
      cv.Font.Size := 7;
      cv.Font.Color := MakeRGB(160, 160, 166);
      cv.TextOut(SHAFTX + 2, 190, '未');
      cv.TextOut(SHAFTX + 2, 204, '立');
      cv.TextOut(SHAFTX + 2, 218, '项');
    end;
end;

procedure TLayaLiftForm.DrawPlans(const cv: TCanvas);
var
  m, i, x, y, sel: Integer;
  good: Boolean;
  s: string;
begin
  for m := 0 to 3 do
    begin
      y := 44 + m * 96;
      x := 336;
      good := SignOk(m);

      cv.Brush.Style := bsSolid;
      if m = FPlan then cv.Brush.Color := MakeRGB(247, 250, 253)
      else cv.Brush.Color := MakeRGB(251, 251, 252);
      cv.FillRect(Rect(x, y, x + 294, y + 84));
      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := MakeRGB(70, 96, 130);
          cv.Pen.Width := 2;
        end
      else
        begin
          cv.Pen.Color := MakeRGB(228, 231, 236);
          cv.Pen.Width := 1;
        end;
      cv.Rectangle(x, y, x + 294, y + 84);
      cv.Pen.Width := 1;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00484848);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 6, PlanName(m));

      cv.Font.Size := 8;
      cv.Font.Color := TColor($00909090);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 24, '签字');

      cv.Font.Size := 13;
      cv.Font.Style := [fsBold];
      if good then cv.Font.Color := MakeRGB(38, 118, 82)
      else cv.Font.Color := MakeRGB(186, 62, 56);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 42, y + 20, Format('%d/12', [FSign[m]]));

      // twelve dots, one per flat
      for i := 0 to NHOUSE - 1 do
        begin
          sel := i div NPER;
          cv.Brush.Style := bsSolid;
          if FAmt[m, sel] - FLimit[i] > 0.0001 then cv.Brush.Color := MakeRGB(214, 96, 88)
          else cv.Brush.Color := MakeRGB(96, 168, 124);
          cv.FillRect(Rect(x + 100 + i * 15, y + 19, x + 100 + i * 15 + 11, y + 30));
        end;

      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := TColor($006C6C6C);
      cv.Brush.Style := bsClear;
      if good then s := '最高一户 '
      else if FWorstIdx[m] >= 0 then
        s := Format('%d-%d 多 %.2f 万 · ',
          [FWorstIdx[m] div NPER + 1, FWorstIdx[m] mod NPER + 1, FWorst[m]])
      else s := '';
      cv.TextOut(x + 8, y + 40, s + Format('6F %.2f · 2F %.2f 万',
        [FAmt[m, 5], FAmt[m, 1]]));

      // thin per-floor bars
      for i := 0 to NFLR - 1 do
        begin
          cv.Brush.Style := bsSolid;
          if i = NFLR - 1 then cv.Brush.Color := MakeRGB(108, 132, 168)
          else cv.Brush.Color := MakeRGB(170, 186, 208);
          cv.FillRect(Rect(x + 8 + i * 46, y + 58, x + 8 + i * 46 + 40, y + 62));
        end;
      cv.Font.Size := 7;
      cv.Font.Color := TColor($00949494);
      cv.Brush.Style := bsClear;
      cv.TextOut(x + 8, y + 64, Format('每层 %.2f 万', [FAmt[m, 2]]));
    end;
end;

procedure TLayaLiftForm.DrawVerdict(const cv: TCanvas);
var
  m, idx: Integer;
  s: string;
begin
  m := FPlan;
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  if SignOk(m) then cv.Font.Color := MakeRGB(38, 108, 74)
  else if FSign[m] >= NEEDSIGN then cv.Font.Color := MakeRGB(176, 112, 32)
  else cv.Font.Color := MakeRGB(186, 62, 56);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 436, '结论：' + VerdictText);

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;

  idx := FWorstIdx[m];
  if SignOk(m) then
    begin
      if idx < 0 then
        s := '每一户都在自己的心理价位以内 —— 不用调解，直接表决。'
      else
        s := Format('票够了（%d 户），但 %d-%d 还不情愿：要 %.2f 万、价位 %.2f 万，多 %.2f 万。',
          [FSign[m], idx div NPER + 1, idx mod NPER + 1, FAmt[m, idx div NPER], FLimit[idx], FWorst[m]]);
      cv.TextOut(10, 458, s);
      cv.Font.Size := 8;
      cv.Font.Color := TColor($00646464);
      cv.Brush.Style := bsClear;
      if idx < 0 then
        cv.TextOut(10, 476, '12 户全签，方案直接过；报建、公示、开工按流程走。')
      else
        cv.TextOut(10, 476, Format('想让他也签：6 楼两户各补 %.2f 万，或补贴再争 %.2f 万 —— 票已够，这一步是为了不留后患。',
          [FWorst[m] / 2, FWorst[m]]));
    end
  else
    begin
      if idx < 0 then
        s := '每一户都在自己的心理价位以内，可签字还不够 —— 看看是不是有人压根不想装。'
      else
        s := Format('卡在 %d-%d：要出 %.2f 万，心理价位只有 %.2f 万，多 %.2f 万。',
          [idx div NPER + 1, idx mod NPER + 1, FAmt[m, idx div NPER], FLimit[idx], FWorst[m]]);
      cv.TextOut(10, 458, s);
      cv.Font.Size := 8;
      cv.Font.Color := TColor($00646464);
      cv.Brush.Style := bsClear;
      if idx >= 0 then
        cv.TextOut(10, 476, Format('调解：补贴再争 %.2f 万就够；或 6 楼两户各多担 %.2f 万 —— 后者只要他们点头，不用等文件。',
          [FWorst[m], FWorst[m] / 2]));
    end;

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00707070);
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 498, Format('规则：自筹 %.0f 万 = 78 万造价 - %.0f 万补贴；12 户里 %d 户（1 楼也签字）才够 2/3。',
    [FSelf, SUBS[FSub], NEEDSIGN]));
  cv.TextOut(10, 514, '心理价位按楼层估：1 楼 0.6、2 楼 2、3 楼 4、4 楼 6、5 楼 8、6 楼 10 万，每户上下浮动 15%。');
  cv.TextOut(10, 530, '四种摊法里，只算"最高那户出多少"和"几户觉得贵"，不谈感情 —— 谈感情的事留给业委会。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaLiftForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%d / %d', [FSign[m], NHOUSE]);
  lblV2.Caption := Format('%.2f 万', [FMaxAmt[m]]);
  lblV3.Caption := Format('%d 户', [FOverCnt[m]]);
  lblV4.Caption := Format('%.2f 万', [FWorst[m]]);

  if FSign[m] >= NEEDSIGN then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FSign[m] >= NEEDSIGN then lblV3.Font.Color := MakeRGB(38, 120, 84)
  else lblV3.Font.Color := MakeRGB(186, 62, 56);
end;

procedure TLayaLiftForm.SaveStatsCsv;
var
  sl: TStringList;
  i, k: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('subsidy|%.0f', [SUBS[FSub]]));
    sl.Add(Format('self_raise|%.2f', [FSelf]));
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    for i := 0 to 3 do
      begin
        sl.Add(Format('sign_%s|%d', [KeyOf(i), FSign[i]]));
        sl.Add(Format('max_%s|%.3f', [KeyOf(i), FMaxAmt[i]]));
        sl.Add(Format('worst_%s|%.3f', [KeyOf(i), FWorst[i]]));
      end;
    for k := 0 to NHOUSE - 1 do
      sl.Add(Format('limit_%d-%d|%.3f', [k div NPER + 1, k mod NPER + 1, FLimit[k]]));
    for i := 0 to NFLR - 1 do
      sl.Add(Format('amt_now_%dF|%.3f', [i + 1, FAmt[FPlan, i]]));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaLiftForm.SaveScreenshot;
var
  shot: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  shot := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, shot) then
    FLog.Write_('screenshot : ' + ExtractFileName(shot))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaLiftForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaLiftForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

procedure TLayaLiftForm.AttachService;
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

procedure TLayaLiftForm.AttachWork;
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

procedure TLayaLiftForm.AttachDone;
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

procedure TLayaLiftForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaLiftForm.btnAdviceClick(Sender: TObject);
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
    'A six-storey walk-up block in Chengdu built in 1998, two flats per floor, twelve ' +
    'households in total, no lift. Adding a lift costs 780 thousand CNY and the government ' +
    'subsidy is %.0f thousand, so the twelve households must raise %.0f thousand themselves. ' +
    'Under the local rule at least 10 of the 12 households must sign. Each household has a ' +
    'pain threshold in thousand CNY, roughly 0.6 on the ground floor, 2.0 on the 2nd, 4.0 on ' +
    'the 3rd, 6.0 on the 4th, 8.0 on the 5th and 10.0 on the 6th, plus or minus 15 percent ' +
    'per flat. ' +
    'Method A: split equally, %.2f thousand per flat, %d of 12 sign. ' +
    'Method B: the common floor factor 0 / 0.5 / 1 / 1.3 / 1.6 / 2, which gives %.2f ' +
    'thousand per flat on the 6th floor and %.2f on the 2nd, %d of 12 sign. ' +
    'Method C: charge in proportion to climbing effort, i.e. floor minus one, which gives ' +
    '%.2f thousand on the 6th floor, %d of 12 sign. ' +
    'Method D: a steep ladder 0 / 0.25 / 0.75 / 1.25 / 2 / 3, which gives %.2f thousand on ' +
    'the 6th floor, %d of 12 sign. ' +
    'Question: which split should the owners committee put to the vote? The one that reaches ' +
    '%d signatures with the lowest burden on the top floor is the best candidate.',
    [SUBS[FSub], FSelf,
     FAmt[0, 2], FSign[0],
     FAmt[1, 5], FAmt[1, 1], FSign[1],
     FAmt[2, 5], FSign[2],
     FAmt[3, 5], FSign[3],
     NEEDSIGN]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act',
    'Pick the cost-sharing method the committee should propose to the twelve households.');
  LayaChoiceOption(FQuestions.O['act'], 'avg',
    'Split equally - only workable when 10 flats accept the same amount');
  LayaChoiceOption(FQuestions.O['act'], 'floor',
    'The common floor factor - the default practice, cheapest for the top floor');
  LayaChoiceOption(FQuestions.O['act'], 'benefit',
    'Charge by climbing effort - correct when the floor-factor version pushes the middle floors over their limit');
  LayaChoiceOption(FQuestions.O['act'], 'step',
    'The steep ladder - use only when the top floor can still carry more than everyone else');

  LogLine('advice    : 本机 ' + FKey + ' → ' + VerdictText);
  lblAdvice.Caption := '（laya 正在看这四种摊法…）';
  TLayaBusy.Show(Self, '正在算怎么摊才签得下来…', '四种摊法 × 12 户心理价位');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaLiftForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaLiftForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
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
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));
  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致 —— 就提这一摊' + LineEnding +
      '（点【换摊法】切到 ' + SNAME[PlanIdxOfKey(FKey)] + '）'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '模型这票不到一半，按规则以本机为准' + LineEnding +
      '（点【换摊法】切到 ' + SNAME[PlanIdxOfKey(FKey)] + '）'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 以业委会最后表决为准' + LineEnding +
      '（点【换摊法】切到 ' + SNAME[PlanIdxOfKey(FKey)] + '）';

  // switch the drawing to the locally recommended split so numbers and verdict agree
  FPlan := PlanIdxOfKey(FKey);
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaLiftForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 4;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 签 %d 户、最高一户 %.2f 万',
    [PlanName(FPlan), FSign[FPlan], FMaxAmt[FPlan]]));
end;

procedure TLayaLiftForm.btnSubsidyClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FSub := (FSub + 1) mod 3;
  btnSubsidy.Caption := Format('补贴 %.0f 万', [SUBS[FSub]]);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('subsidy   : 补贴 %.0f 万 → 自筹 %.0f 万；平均 %.2f / 系数 %.2f / 受益 %.2f / 阶梯 %.2f',
    [SUBS[FSub], FSelf, FMaxAmt[0], FMaxAmt[1], FMaxAmt[2], FMaxAmt[3]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaLiftForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : 补贴 %.0f / 自筹 %.0f → 签字 平均%d 系数%d 受益%d 阶梯%d',
          [SUBS[FSub], FSelf, FSign[0], FSign[1], FSign[2], FSign[3]]));
        LogLine(Format('selftest  : 最高一户 平均%.2f 系数%.2f 受益%.2f 阶梯%.2f / 本机 %s',
          [FMaxAmt[0], FMaxAmt[1], FMaxAmt[2], FMaxAmt[3], FKey]));
        LogLine(Format('selftest  : 最差户超支 平均%.2f 系数%.2f 受益%.2f 阶梯%.2f',
          [FWorst[0], FWorst[1], FWorst[2], FWorst[3]]));
        FPlan := 3;
        Render;
        UpdateKpi;
        LogLine(Format('selftest  : ④ 阶梯档 → 签 %d 户、3-1 要 %.2f 万（上限 %.2f）',
          [FSign[3], FAmt[3, 2], FLimit[4]]));
        SaveStatsCsv;
        Update; Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        FChart.SaveToFile(ExtractFilePath(Application.ExeName) + FBaseName + '_chart.png');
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

procedure TLayaLiftForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FSub := 0;
  FPlan := 0;
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    Compute;
    FLog.Write_('step       : compute ok');

    LayoutAll;
    btnSubsidy.Caption := Format('补贴 %.0f 万', [SUBS[FSub]]);
    Render;
    UpdateKpi;
    FLog.Write_('step       : ui+render ok');

    FClient := nil; FManager := nil;
    FState := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
    lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
    FLog.Write_('endpoint   : ' + FConfig.Endpoint);

    LogLine(Format('start     : 补贴 %.0f / 自筹 %.0f → 签字 平均%d 系数%d 受益%d 阶梯%d（本机 %s）',
      [SUBS[FSub], FSelf, FSign[0], FSign[1], FSign[2], FSign[3], FKey]));

    FRunner := TLayaRunner.Create;
    FTimer := TTimer.Create(Self);
    FTimer.Interval := 120;
    FTimer.OnTimer := @TimerTick;
    FTimer.Enabled := True;
  except
    on E: Exception do
      begin
        FLog.Write_('create ERR : ' + E.ClassName + ': ' + E.Message);
        if FSelfTest then Halt(3);
      end;
  end;
end;

procedure TLayaLiftForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaLiftForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaLiftForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 100 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 100;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaLiftForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
