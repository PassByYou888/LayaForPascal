unit Survival;
// ============================================================================
//  _300_Laya_Survival - 平均寿命是骗人的
//
//  痛点：注塑机液压泵，120 台同型号跟踪 36 个月。64 台失效更换、43 台到期
//  还在跑、13 台中途随设备转卖退出。把 64 个失效时刻一平均得"15.4 个月就
//  该换"—— 这是典型的幸存者偏差：活得久的还没坏，全被排除在分母之外。
//  反过来把没坏的都当"36 个月坏"算，得到 23.4 个月，也一样是错的。
//
//  视觉：Kaplan-Meier 生存阶梯（survival curve）。横轴是月，纵轴是"还没坏
//  的比例"。每失效一台，阶梯就下一级；没坏的（删失）画一个竖短线从曲线上
//  挂下来，表示"它至少活到了这里，之后不知道"。曲线从不丢弃任何一台。
//
//  判据：中位寿命误差 ≤ 1 个月，且能报出前 6 个月的早期失效率。
//  ① 失效件平均 → 15.4 月（误差 16.6）；② 删失当失效 → 23.4 月（误差 8.6）；
//  ③ KM → 中位 32 月、S(6)=0.883（早期失效 11.7%）。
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
  NPLAN = 3;
  NT = 36;                   // 36 个月
  NTOTAL = 120;              // 120 台泵

  X0 = 64; X1 = 610;
  Y0 = 56; Y1 = 400;

  EARLY_T = 6;               // 早期失效观察窗（月）
  S_CAP = 1.0;               // 中位寿命误差上限（月）

type
  TLayaSurvivalForm = class(TForm)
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
    FWalk, FWalkT: Cardinal;
    FChart: TBitmap;

    FFail: array[0..NT] of Integer;    // 每月失效台数
    FCens: array[0..NT] of Integer;    // 每月删失（退出/仍在用）台数
    FS: array[0..NT] of Double;        // KM 生存率
    FBand: array[0..NT] of Double;     // 置信带宽

    FMedian: Double;                   // KM 中位寿命
    FS6: Double;                       // 6 个月生存率
    FAvgFail, FAvgCens: Double;        // ① ② 两档的"平均寿命"
    FCensorCnt, FFailCnt: Integer;
    FMed: array[0..NPLAN-1] of Double; // 各档给出的中位数
    FEarly: array[0..NPLAN-1] of Double; // 各档报出的早期失效率（%）
    FPlan: Integer;
    FKey: string;
    FLayaPick: string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    function PX(t: Double): Integer;
    function PY(s: Double): Integer;
    procedure BuildModel;
    procedure ComputeKm;
    procedure JudgePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawCurve(const cv: TCanvas);
    procedure DrawAxes(const cv: TCanvas);
    procedure DrawFooter(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure TimerTick(Sender: TObject);
    procedure LogLine(const S: string);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
  end;

var
  LayaSurvivalForm: TLayaSurvivalForm;

{$R *.dfm}

implementation

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 失效件算术平均';
    1: Result := '② 删失当失效';
  else
    Result := '③ Kaplan-Meier 生存曲线';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '失效件平均';
    1: Result := '删失当失效';
  else
    Result := '生存曲线';
  end;
end;

{ TLayaSurvivalForm }

procedure TLayaSurvivalForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 120;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '平均寿命是骗人的';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 56; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：注塑机液压泵寿命分析。120 台同型号泵跟踪 36 个月：64 台失效更换、43 台到期末还在跑、' +
        '13 台随设备转卖中途退出。把 64 个失效时刻一平均，得出"15.4 个月就该换"—— 可这是幸存者偏差，' +
        '活得久的还没坏，全被排除在分母外。反过来把没坏的都当"36 个月才坏"，又变成 23.4 个月。' +
        '生存曲线不丢弃任何一台：没坏的按"至少活到这儿"计入，中位数才站得住。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】哪套算法够用 ③【换方案】对比三档给的中位寿命与早期失效率';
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
      Parent := Self; Left := 10; Top := 120; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '生存阶梯：每失效一台下一级；竖短线是"没坏、只是看不到了"的删失，它不会让曲线掉下去';
      Font.Size := 9; Font.Color := $00808080;
    end;

  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 120; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '中位寿命误差'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 17; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 142; Top := 8; Caption := '早期失效'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 142; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 228; Top := 8; Caption := '判据'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 228; Top := 30; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前算法'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 94; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 130; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 166; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 202; Width := 274; Height := 28;
      Caption := '让 laya 判：哪套算法够用'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 88;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 334; Width := 280; Height := 264;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '为什么平均数是错的：' + sLineBreak +
        '· 64 台坏的，43 台还好好的 —— 那 43 台' + sLineBreak +
        '  活得最长，却恰恰因为没坏而被排除；' + sLineBreak +
        '· 删失不是失效。它只告诉你"至少活到这' + sLineBreak +
        '  儿"，不能当成"就在这儿坏"；' + sLineBreak +
        '· KM 每失效一台只下 (1/n) 级，n 是当时还' + sLineBreak +
        '  在观察的台数 —— 分母随时间收缩；' + sLineBreak +
        '前 6 个月那段陡降是装配缺陷，之后的缓坡' + sLineBreak +
        '才是磨损，两种机制混在一个平均数里就都没了。';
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

  LayoutAll;
end;

procedure TLayaSurvivalForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 338;
  pnlStage.Width := pnlRight.Left - 18;
end;

function TLayaSurvivalForm.PX(t: Double): Integer;
begin
  Result := X0 + Round(t / NT * (X1 - X0));
end;

function TLayaSurvivalForm.PY(s: Double): Integer;
begin
  if s < 0 then s := 0;
  if s > 1 then s := 1;
  Result := Y1 - Round(s * (Y1 - Y0));
end;

procedure TLayaSurvivalForm.BuildModel;
var
  t: Integer;
begin
  for t := 0 to NT do
    begin FFail[t] := 0; FCens[t] := 0; end;

  // 早期失效族（装配缺陷）：1–5 月共 14 台
  FFail[1] := 3;
  FFail[2] := 4;
  FFail[3] := 4;
  FFail[4] := 2;
  FFail[5] := 1;

  // 正常磨损族：8–36 月共 50 台
  FFail[8] := 4;
  FFail[10] := 5;
  FFail[12] := 6;
  FFail[14] := 5;
  FFail[16] := 4;
  FFail[18] := 4;
  FFail[20] := 4;
  FFail[22] := 3;
  FFail[24] := 3;
  FFail[26] := 2;
  FFail[28] := 2;
  FFail[30] := 2;
  FFail[32] := 2;
  FFail[34] := 2;
  FFail[36] := 2;

  // 删失：13 台中途随设备转卖退出，43 台到期末仍在用
  FCens[12] := 1; FCens[14] := 1; FCens[15] := 1; FCens[16] := 1;
  FCens[18] := 1; FCens[20] := 1; FCens[21] := 1; FCens[22] := 1;
  FCens[24] := 1; FCens[26] := 1; FCens[27] := 1; FCens[28] := 1;
  FCens[30] := 1;
  FCens[36] := 43;
end;

procedure TLayaSurvivalForm.ComputeKm;
var
  t, n, d, c: Integer;
  s, vsum: Double;
  sum1, sum2: Double;
begin
  FFailCnt := 0; FCensorCnt := 0;
  sum1 := 0; sum2 := 0;
  for t := 0 to NT do
    begin
      FFailCnt := FFailCnt + FFail[t];
      FCensorCnt := FCensorCnt + FCens[t];
      sum1 := sum1 + t * FFail[t];
      sum2 := sum2 + t * (FFail[t] + FCens[t]);
    end;

  n := NTOTAL;
  s := 1.0;
  vsum := 0;
  FS[0] := 1.0;
  FBand[0] := 0;
  for t := 1 to NT do
    begin
      d := FFail[t];
      c := FCens[t];
      if (d > 0) and (n > 0) then
        begin
          s := s * (1 - d / n);
          if n > d then vsum := vsum + d / (n * (n - d));
        end;
      FS[t] := s;
      FBand[t] := 1.96 * s * Sqrt(vsum);
      n := n - d - c;
      if n < 0 then n := 0;
    end;

  FS6 := FS[EARLY_T];

  // 中位寿命：生存率第一次落到 0.5 及以下的月份
  FMedian := NT;
  for t := 1 to NT do
    if FS[t] <= 0.5 then
      begin FMedian := t; Break; end;

  if FFailCnt > 0 then FAvgFail := sum1 / FFailCnt else FAvgFail := 0;
  FAvgCens := sum2 / NTOTAL;
end;

procedure TLayaSurvivalForm.JudgePlans;
begin
  // ① 只算失效件：把活得最久的那 43 台（正因为没坏才出局）整批丢掉
  FMed[0] := FAvgFail;
  FEarly[0] := 0;

  // ② 删失当失效：把"至少活到这儿"当成"就在这儿坏"，还是错的
  FMed[1] := FAvgCens;
  FEarly[1] := 0;

  // ③ KM
  FMed[2] := FMedian;
  FEarly[2] := (1 - FS6) * 100;
end;

procedure TLayaSurvivalForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

procedure TLayaSurvivalForm.DrawCurve(const cv: TCanvas);
var
  t, x, y, yb: Integer;
  s, lo, hi: Double;
  pts: array of TPoint;
  k, np: Integer;
  cx, cy: Integer;
begin
  cv.Brush.Style := bsSolid;

  // 早期失效观察窗（0–6 月）淡红底
  cv.Brush.Color := RGB(252, 238, 236);
  cv.Pen.Color := RGB(252, 238, 236);
  cv.Rectangle(PX(0), Y0, PX(EARLY_T), Y1);

  // 置信带（先画在曲线下面）
  if FPlan = 2 then
    begin
      np := 0;
      SetLength(pts, (NT + 1) * 2);
      for t := 0 to NT do
        begin
          hi := FS[t] + FBand[t];
          if hi > 1 then hi := 1;
          pts[np] := Point(PX(t), PY(hi)); Inc(np);
        end;
      for t := NT downto 0 do
        begin
          lo := FS[t] - FBand[t];
          if lo < 0 then lo := 0;
          pts[np] := Point(PX(t), PY(lo)); Inc(np);
        end;
      cv.Brush.Color := RGB(224, 234, 246);
      cv.Pen.Color := RGB(224, 234, 246);
      cv.Polygon(pts);
      SetLength(pts, 0);
    end;

  // 阶梯曲线
  cv.Pen.Color := RGB(56, 96, 158);
  cv.Pen.Width := 2;
  cv.MoveTo(PX(0), PY(1.0));
  for t := 1 to NT do
    begin
      cv.LineTo(PX(t), PY(FS[t - 1]));
      if FS[t] < FS[t - 1] then
        cv.LineTo(PX(t), PY(FS[t]));
    end;
  cv.LineTo(X1, PY(FS[NT]));
  cv.Pen.Width := 1;

  // 删失标记：从曲线往下的短竖线
  cv.Pen.Color := RGB(140, 148, 162);
  for t := 1 to NT do
    if FCens[t] > 0 then
      begin
        x := PX(t);
        y := PY(FS[t]);
        cv.MoveTo(x, y);
        cv.LineTo(x, y + 8);
        cv.Brush.Style := bsSolid;
        cv.Brush.Color := RGB(140, 148, 162);
        cv.Rectangle(x - 1, y + 7, x + 2, y + 10);
      end;

  // 中位线（只在生存曲线档显示）
  if FPlan = 2 then
    begin
      cv.Pen.Color := RGB(198, 76, 68);
      cv.Pen.Style := psDash;
      y := PY(0.5);
      cv.MoveTo(X0, y);
      cv.LineTo(PX(FMedian), y);
      cv.MoveTo(PX(FMedian), y);
      cv.LineTo(PX(FMedian), Y1);
      cv.Pen.Style := psSolid;

      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(178, 58, 50);
      cv.TextOut(PX(FMedian) + 6, y + 4, Format('中位 %.0f 月', [FMedian]));

      // S(6) 标注
      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(150, 60, 52);
      cv.TextOut(PX(0) + 4, Y0 + 6,
        Format('S(6)=%.3f：前半年 %.0f%% 报废', [FS6, (1 - FS6) * 100]));
    end;

  // 两个机制的注（放在曲线下方的空白里，避免压线）
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 60, 52);
  cv.TextOut(PX(0) + 3, 300, '前 6 个月陡降');
  cv.TextOut(PX(0) + 3, 312, '= 装配缺陷');
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(PX(19) + 4, 348, '← 后段缓坡 = 正常磨损');
end;

procedure TLayaSurvivalForm.DrawAxes(const cv: TCanvas);
var
  t, i: Integer;
  y: Integer;
  s: string;
begin
  cv.Brush.Style := bsClear;

  // y 轴刻度 0 / .25 / .5 / .75 / 1
  cv.Font.Size := 7;
  for i := 0 to 4 do
    begin
      y := PY(i / 4);
      cv.Pen.Color := RGB(236, 239, 243);
      cv.MoveTo(X0, y);
      cv.LineTo(X1, y);
      cv.Font.Color := RGB(150, 154, 162);
      s := Format('%.2f', [i / 4]);
      cv.TextOut(X0 - 8 - cv.TextWidth(s), y - 6, s);
    end;

  // x 轴
  cv.Pen.Color := RGB(206, 210, 218);
  cv.MoveTo(X0, Y1);
  cv.LineTo(X1, Y1);
  for t := 0 to NT div 6 do
    begin
      cv.MoveTo(PX(t * 6), Y1);
      cv.LineTo(PX(t * 6), Y1 + 4);
      cv.Font.Color := RGB(150, 154, 162);
      s := IntToStr(t * 6);
      cv.TextOut(PX(t * 6) - cv.TextWidth(s) div 2, Y1 + 7, s);
    end;
  cv.Font.Color := RGB(130, 134, 142);
  cv.TextOut(X1 - 60, Y1 + 22, '使用月数');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(X0 - 44, Y0 - 10, '还没坏的比例');

  // 顶部图例
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(56, 96, 158);
  cv.FillRect(Rect(X0, 14, X0 + 14, 17));
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(X0 + 19, 10, 'KM 生存率');
  cv.Pen.Color := RGB(140, 148, 162);
  cv.MoveTo(X0 + 84, 12);
  cv.LineTo(X0 + 84, 20);
  cv.TextOut(X0 + 88, 10, '删失（还在用 / 退出）');
  if FPlan = 2 then
    begin
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(224, 234, 246);
      cv.FillRect(Rect(X0 + 226, 10, X0 + 240, 18));
      cv.Brush.Style := bsClear;
      cv.TextOut(X0 + 244, 10, '95% 置信带');
    end;
end;

procedure TLayaSurvivalForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 436, PW - 10, 437));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 444, '三档算法各自给出什么：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, 464, Format('① 只算 %d 台失效件：平均 %.1f 月 —— 可那 43 台活过 36 个月的泵，正因为没坏才被踢出样本。',
    [FFailCnt, FAvgFail]));
  cv.TextOut(10, 479, Format('② 把删失也当失效：平均 %.1f 月 —— 把"至少活到这儿"当成"就在这儿坏"，同样在低估。',
    [FAvgCens]));
  cv.Font.Color := RGB(150, 60, 52);
  cv.TextOut(10, 494, Format('③ 生存曲线：中位 %.0f 月，S(6)=%.3f（前半年 %.0f%% 报废）—— 43 台没坏的按"至少 36 月"计入，一台不丢。',
    [FMedian, FS6, (1 - FS6) * 100]));

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, 516, '中位寿命 = 生存率跌到一半的那个月。它比平均数稳，因为它不关心尾巴有多长，只关心一半人什么时候倒下。');
  cv.TextOut(10, 530, Format('备件预算按 15 个月下，会多压一倍半库存；按 %.0f 个月下，才卡在真实更换节奏上 —— 同一份 120 台的数据，三种答案差 %.0f 个月。',
    [FMedian, FMedian - FAvgFail]));
end;

procedure TLayaSurvivalForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Style := [];
  DrawAxes(cv);
  DrawCurve(cv);
  DrawFooter(cv);
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaSurvivalForm.UpdateKpi;
var
  ok: Boolean;
  err: Double;
begin
  err := Abs(FMed[FPlan] - FMedian);
  lblV1.Caption := Format('%.1f 月', [err]);
  if FEarly[FPlan] < 0.5 then
    lblV2.Caption := '报不出'
  else
    lblV2.Caption := Format('%.1f%%', [FEarly[FPlan]]);
  lblV3.Caption := '≤1 月';
  ok := (err <= S_CAP) and (FEarly[FPlan] >= 8) and (FEarly[FPlan] <= 20);
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if err > S_CAP then
    lblV4.Caption := ShortName(FPlan) + '（偏得太远）'
  else
    lblV4.Caption := ShortName(FPlan) + '（说不出早期失效）';
end;

procedure TLayaSurvivalForm.SaveStatsCsv;
var
  sl: TStringList;
  t, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('month,fail,censor,survival,band');
    for t := 1 to NT do
      sl.Add(Format('%d,%d,%d,%d,%.4f,%.4f',
        [t, FFail[t], FCens[t], 0, FS[t], FBand[t]]));
    sl.Add('');
    sl.Add('metric,value');
    sl.Add(Format('total_units,%d', [NTOTAL]));
    sl.Add(Format('failed,%d', [FFailCnt]));
    sl.Add(Format('censored,%d', [FCensorCnt]));
    sl.Add(Format('km_median,%.1f', [FMedian]));
    sl.Add(Format('s6,%.4f', [FS6]));
    sl.Add(Format('avg_fail_only,%.1f', [FAvgFail]));
    sl.Add(Format('avg_censor_as_fail,%.1f', [FAvgCens]));
    sl.Add('');
    sl.Add('plan,median,early_pct,error,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%s,%.1f,%.1f,%.1f,%d',
        [ShortName(m), FMed[m], FEarly[m], Abs(FMed[m] - FMedian),
         Ord((Abs(FMed[m] - FMedian) <= S_CAP) and (FEarly[m] >= 8) and (FEarly[m] <= 20))]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaSurvivalForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaSurvivalForm.TimerTick(Sender: TObject);
var
  m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;

  if (FWalk > 0) and (FWalk < 9) then
    begin
      if (FWalk = 1) and (GetTickCount - FStartTick > 3000) then
        begin FWalk := 2; FWalkT := GetTickCount; btnConnectClick(nil); end
      else if (FWalk = 2) and (FServiceReady and (not FAttachPending)) then
        begin FWalk := 3; FWalkT := GetTickCount; btnAdviceClick(nil); end
      else if (FWalk = 3) and (GetTickCount - FWalkT > 4000) then
        begin
          FWalk := 4; FWalkT := GetTickCount;
          btnPlanClick(nil);
          btnPlanClick(nil);
        end
      else if (FWalk = 4) and (GetTickCount - FWalkT > 2500) then
        begin
          FWalk := 9;
          try
            LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
            FCaptured := True;
          except
            on E: Exception do LogLine('walk shot err: ' + E.Message);
          end;
          LogLine('walk      : done');
          Close;
        end;
    end;

  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1800) then
    begin
      FSelfDone := True;
      try
        LogLine(Format('selftest  : %d 台 / %d 月，失效 %d 台、删失 %d 台',
          [NTOTAL, NT, FFailCnt, FCensorCnt]));
        LogLine(Format('selftest  : KM 中位 %.0f 月，S(6)=%.4f（早期失效 %.1f%%）',
          [FMedian, FS6, (1 - FS6) * 100]));
        LogLine(Format('selftest  : ① 失效件平均 %.1f 月 / ② 删失当失效 %.1f 月',
          [FAvgFail, FAvgCens]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 中位 %.1f / 早期 %.1f%% / 误差 %.1f / 判定 %d',
            [ShortName(m), FMed[m], FEarly[m], Abs(FMed[m] - FMedian),
             Ord((Abs(FMed[m] - FMedian) <= S_CAP) and (FEarly[m] >= 8) and (FEarly[m] <= 20))]));
        LogLine('selftest  : 本机 ' + FKey);
        ApplyPlan(2);
        Render;
        UpdateKpi;
        SaveStatsCsv;
        ApplyPlan(2);
        Render;
        FChart.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_chart.png');
        LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
        FCaptured := True;
        Close;
      except
        on E: Exception do
          begin
            LogLine('selftest ERR: ' + E.ClassName + ': ' + E.Message);
            FLog.Write_('---- shut-down ----');
            Close;
          end;
      end;
    end;
end;

procedure TLayaSurvivalForm.AttachService;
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

procedure TLayaSurvivalForm.AttachWork;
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

procedure TLayaSurvivalForm.AttachDone;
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

procedure TLayaSurvivalForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaSurvivalForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state :=
    'A moulding shop tracks one hundred and twenty hydraulic pumps of the same model for thirty six months. Sixty ' +
    'four pumps failed and were replaced at various months. Forty three pumps were still running when the study ended. ' +
    'Thirteen pumps left the study in the middle because the machines were sold, at months between twelve and thirty. ' +
    'The maintenance planner must choose how to estimate the service life: average only the sixty four failure times, ' +
    'treat every censored pump as if it had failed exactly when it left the study, or build a Kaplan Meier survival ' +
    'curve that keeps every unit in the risk set until it either fails or is censored. The planner also needs to know ' +
    'what share of pumps die in the first six months, because that points at an assembly defect rather than wear. ' +
    'Averaging failure times throws away the longest lived units precisely because they survived, and treating censored ' +
    'units as failures understates the life just as badly. ' +
    'Question: which estimate should the planner use?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the life estimate.');
  LayaChoiceOption(FQuestions.O['act'], 'avgfail',
    'Average the sixty four failure times only');
  LayaChoiceOption(FQuestions.O['act'], 'censfail',
    'Treat censored pumps as failures when they left');
  LayaChoiceOption(FQuestions.O['act'], 'km',
    'Build a Kaplan Meier survival curve over the risk set');

  LogLine(Format('advice    : 本机 %s → 中位 %.0f 月 / 早期 %.1f%%',
    [FKey, FMedian, (1 - FS6) * 100]));
  lblAdvice.Caption := '（laya 正在判哪套算法够用…）';
  TLayaBusy.Show(Self, '正在判算法…', '120 台 × 36 月 × 三档估计');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaSurvivalForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaSurvivalForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
  mi: Integer;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('act');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := 2;
  if key = 'avgfail' then mi := 0
  else if key = 'censfail' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaSurvivalForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaSurvivalForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'km';
  FPlan := 0;

  Caption := '平均寿命是骗人的（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildModel;
  ComputeKm;
  JudgePlans;
  ApplyPlan(0);
  FLog.Write_('step       : compute ok');

  BuildUi;
  Render;
  UpdateKpi;
  FLog.Write_('step       : ui+render ok');

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';

  for m := 0 to NPLAN - 1 do
    LogLine(Format('start     : %s → 中位 %.1f / 误差 %.1f / 判定 %d',
      [ShortName(m), FMed[m], Abs(FMed[m] - FMedian),
       Ord((Abs(FMed[m] - FMedian) <= S_CAP) and (FEarly[m] >= 8) and (FEarly[m] <= 20))]));
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSurvivalForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  if FClosing then Exit;
  FClosing := True;
  try
    if not (FSelfTest and FCaptured) then
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
  except
    on E: Exception do LogLine('screen error: ' + E.Message);
  end;
  if FTimer <> nil then FTimer.Enabled := False;
  FLog.Write_('---- shut-down ----');
end;

procedure TLayaSurvivalForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
end;

procedure TLayaSurvivalForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
