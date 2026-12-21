unit Waterfall;
// ============================================================================
//  _298_Laya_Waterfall - 成本超了两百万，却说不清是谁超的
//
//  痛点：减速箱壳体全年标准成本 1250 万，实际 1468 万，超支 218 万。总账只有
//  一个 218 万，科目表把材料/人工/费用三块一摊 —— 采购背了 42 万本该是车间
//  超耗的钱，车间背了 38 万本该是加班政策的钱，而"新检具让良率改善 26 万"
//  这件好事在三大科目里彻底消失。汇总数最省事，也最没用。
//
//  视觉：横向瀑布桥（waterfall bridge）。左边是成本科目与责任方，右边一根
//  柱子就是一笔钱：红向右是超支，绿向左是节约，深蓝是起止存量。柱子之间的
//  灰色虚线是"水位"，一眼看出钱是从哪一格流到哪一格。
//
//  判据：责任错配额 ≤ 10 万（= Σ|各责任方实际背的 − 应该背的|）。
//  ① 只看总额 → 218；② 三大科目 → 136；③ 六因子桥接 → 0。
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
  NF = 6;                    // 六个方差因子
  NROW = NF + 2;             // 起点 + 六因子 + 终点

  ROW0 = 34;                 // 第一行顶
  ROWH = 40;                 // 行高
  BARH = 26;                 // 柱高
  NAME0 = 8;                 // 名称区左
  NAME1 = 128;               // 名称区右
  BX0 = 136;                 // 柱区左
  BX1 = 600;                 // 柱区右

  VLO = 1180.0;              // 值域下限（万元）
  VHI = 1520.0;              // 值域上限

  FS0 = 1250.0;              // 标准成本
  ERR_CAP = 10.0;            // 责任错配额上限（万元）

type
  TLayaWaterfallForm = class(TForm)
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

    FName: array[0..NF-1] of string;      // 因子名
    FOwner: array[0..NF-1] of string;     // 责任方
    FAmt: array[0..NF-1] of Double;       // 金额（+ 超支 / − 节约）
    FCum: array[0..NF-1] of Double;       // 累计到该因子之后的成本
    FErr: array[0..NPLAN-1] of Double;    // 责任错配额
    FCtrl: array[0..NPLAN-1] of Double;   // 可控超支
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
    function ValX(v: Double): Integer;
    procedure BuildModel;
    procedure JudgePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawBars(const cv: TCanvas);
    procedure DrawLegend(const cv: TCanvas);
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
  LayaWaterfallForm: TLayaWaterfallForm;

{$R *.dfm}

implementation

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 只看总额超支';
    1: Result := '② 三大科目粗分';
  else
    Result := '③ 六因子责任桥接';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '只看总额';
    1: Result := '三大科目';
  else
    Result := '六因子桥接';
  end;
end;

function Money(v: Double): string;
begin
  if v > 0.5 then
    Result := '+' + IntToStr(Round(v))
  else if v < -0.5 then
    Result := '-' + IntToStr(Round(-v))
  else
    Result := '0';
end;

{ TLayaWaterfallForm }

procedure TLayaWaterfallForm.BuildUi;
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
      Caption := '成本超了两百万，却说不清是谁超的';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 56; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：减速箱壳体全年成本分析。标准成本 1250 万，实际 1468 万，超支 218 万。总账只有一个 218 万；' +
        '科目表把材料、人工、费用三块一摊，于是采购背了 42 万本该是车间超耗的钱、车间背了 38 万本该是加班政策的钱，' +
        '而"新检具让良率改善 26 万"这件好事在三大科目里彻底消失。同一笔钱，汇总得越粗，越找不准该找谁。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】哪套分析够用 ③【换方案】对比三档把责任分到谁头上';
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
      Caption := '横向瀑布：一根柱就是一笔钱，红向右是超支、绿向左是节约，虚线把水位一格格接起来';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '责任错配额'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 132; Top := 8; Caption := '可控超支'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 132; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 226; Top := 8; Caption := '判据'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 226; Top := 30; Caption := '—'; Font.Size := 13; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前分析'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：哪套分析够用'; OnClick := btnAdviceClick;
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
        '六个口子，一个好消息：' + sLineBreak +
        '· 材料价差 +86 —— 采购·钢材市场' + sLineBreak +
        '· 材料量差 +42 —— 车间·超耗' + sLineBreak +
        '· 工资率 +38 —— 人力·加班政策' + sLineBreak +
        '· 工时效率 +27 —— 车间·排产' + sLineBreak +
        '· 制造费用 +51 —— 设备·老化' + sLineBreak +
        '· 良率改善 −26 —— 质量·新检具' + sLineBreak +
        '钱不会自己超，总有一个动作让它超。桥接图做的事只有一件：把每一笔钱送回能改它的那个动作。';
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

procedure TLayaWaterfallForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 338;
  pnlStage.Width := pnlRight.Left - 18;
end;

function TLayaWaterfallForm.ValX(v: Double): Integer;
begin
  Result := BX0 + Round((v - VLO) / (VHI - VLO) * (BX1 - BX0));
end;

procedure TLayaWaterfallForm.BuildModel;
var
  i: Integer;
  acc: Double;
begin
  FName[0] := '材料价差'; FOwner[0] := '采购 · 钢材市场'; FAmt[0] := 86;
  FName[1] := '材料量差'; FOwner[1] := '车间 · 超耗';     FAmt[1] := 42;
  FName[2] := '工资率';   FOwner[2] := '人力 · 加班政策'; FAmt[2] := 38;
  FName[3] := '工时效率'; FOwner[3] := '车间 · 排产';     FAmt[3] := 27;
  FName[4] := '制造费用'; FOwner[4] := '设备 · 老化';     FAmt[4] := 51;
  FName[5] := '良率改善'; FOwner[5] := '质量 · 新检具';   FAmt[5] := -26;

  acc := FS0;
  for i := 0 to NF - 1 do
    begin
      acc := acc + FAmt[i];
      FCum[i] := acc;
    end;
end;

procedure TLayaWaterfallForm.JudgePlans;
begin
  // ① 只报一个总额 → 218 万谁都不认
  FErr[0] := 218; FCtrl[0] := -1;

  // ② 三大科目：材料 +128 全记采购（应 86，多背 42）
  //            人工 +65 全记车间（应 69，少背 4）
  //            费用 +25 全记设备（应 51，少背 26）
  //            人力应 38 却 0（少背 38）；质量应 −26 却 0（多背 26）
  FErr[1] := 42 + 4 + 26 + 38 + 26;
  FCtrl[1] := 65;

  // ③ 六因子精确归属
  FErr[2] := 0;
  FCtrl[2] := 42 + 27;
end;

procedure TLayaWaterfallForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

procedure TLayaWaterfallForm.DrawBars(const cv: TCanvas);
var
  i, y, x1, x2, t, k: Integer;
  base, v: Double;
  col: TColor;
  n1, n2, s: string;
begin
  cv.Brush.Style := bsSolid;
  cv.Font.Name := 'Microsoft YaHei UI';

  // 竖向网格（每 100 万）
  cv.Pen.Style := psSolid;
  cv.Pen.Width := 1;
  for k := 12 to 15 do
    begin
      t := ValX(k * 100);
      cv.Pen.Color := RGB(238, 241, 245);
      cv.MoveTo(t, ROW0 - 6);
      cv.LineTo(t, ROW0 + NROW * ROWH - 4);
      cv.Font.Size := 8;
      cv.Font.Color := RGB(150, 154, 162);
      cv.Brush.Style := bsClear;
      cv.TextOut(t - 10, ROW0 + NROW * ROWH + 2, IntToStr(k * 100));
      cv.Brush.Style := bsSolid;
    end;

  // 连接线（水位）
  cv.Pen.Color := RGB(196, 202, 212);
  cv.Pen.Style := psDot;
  for i := 1 to NROW - 1 do
    begin
      if i = NROW - 1 then v := FCum[NF - 1]
      else v := FCum[i - 1];
      t := ValX(v);
      cv.MoveTo(t, ROW0 + (i - 1) * ROWH + BARH + 7);
      cv.LineTo(t, ROW0 + i * ROWH + 7);
    end;
  cv.Pen.Style := psSolid;

  // 八根柱
  for i := 0 to NROW - 1 do
    begin
      y := ROW0 + i * ROWH;
      if i = 0 then
        begin base := VLO; v := FS0; n1 := '标准成本'; n2 := '年初预算'; col := RGB(58, 80, 112); end
      else if i = NROW - 1 then
        begin base := VLO; v := FCum[NF - 1]; n1 := '实际成本'; n2 := '全年实际'; col := RGB(58, 80, 112); end
      else
        begin
          if i = 1 then base := FS0 else base := FCum[i - 2];
          v := FCum[i - 1];
          n1 := FName[i - 1];
          n2 := FOwner[i - 1];
          if FAmt[i - 1] >= 0 then col := RGB(198, 76, 68)
          else col := RGB(64, 140, 96);
        end;

      x1 := ValX(base);
      x2 := ValX(v);
      if x2 < x1 then begin t := x1; x1 := x2; x2 := t; end;

      cv.Brush.Color := col;
      cv.Pen.Color := col;
      cv.Rectangle(x1, y + 7, x2, y + 7 + BARH);

      // 名称（右对齐两行）
      cv.Brush.Style := bsClear;
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(70, 74, 82);
      cv.TextOut(NAME0 + 120 - cv.TextWidth(n1), y + 7, n1);
      cv.Font.Style := [];
      cv.Font.Size := 7;
      cv.Font.Color := RGB(140, 144, 152);
      cv.TextOut(NAME0 + 120 - cv.TextWidth(n2), y + 23, n2);

      // 数值
      cv.Font.Size := 8;
      if i = 0 then
        begin
          cv.Font.Color := RGB(58, 80, 112);
          s := IntToStr(Round(FS0));
          cv.TextOut(x2 + 6, y + 11, s);
        end
      else if i = NROW - 1 then
        begin
          cv.Font.Color := RGB(58, 80, 112);
          s := IntToStr(Round(FCum[NF - 1]));
          cv.TextOut(x2 + 6, y + 11, s);
        end
      else
        begin
          if FAmt[i - 1] >= 0 then
            begin
              cv.Font.Color := RGB(178, 58, 50);
              s := Money(FAmt[i - 1]);
              cv.TextOut(x2 + 6, y + 11, s);
            end
          else
            begin
              cv.Font.Color := RGB(52, 122, 82);
              s := Money(FAmt[i - 1]);
              cv.TextOut(x1 - 6 - cv.TextWidth(s), y + 11, s);
            end;
        end;
      cv.Brush.Style := bsSolid;
    end;

  // 基线
  cv.Pen.Color := RGB(206, 210, 218);
  cv.MoveTo(BX0, ROW0 + NROW * ROWH - 2);
  cv.LineTo(BX1, ROW0 + NROW * ROWH - 2);
  cv.Brush.Style := bsClear;
  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(BX0, ROW0 + NROW * ROWH + 14, '单位：万元');
  cv.Brush.Style := bsSolid;
end;

procedure TLayaWaterfallForm.DrawLegend(const cv: TCanvas);
var
  x, y: Integer;
begin
  y := 10;
  cv.Font.Size := 8;
  cv.Brush.Style := bsSolid;

  x := 342;
  cv.Brush.Color := RGB(58, 80, 112);
  cv.FillRect(Rect(x, y + 2, x + 10, y + 11));
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(x + 15, y, '成本存量');

  x := 406;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(198, 76, 68);
  cv.FillRect(Rect(x, y + 2, x + 10, y + 11));
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(x + 15, y, '超支');

  x := 456;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(64, 140, 96);
  cv.FillRect(Rect(x, y + 2, x + 10, y + 11));
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(x + 15, y, '节约');

  x := 506;
  cv.Pen.Color := RGB(196, 202, 212);
  cv.Pen.Style := psDot;
  cv.MoveTo(x, y + 7);
  cv.LineTo(x + 18, y + 7);
  cv.Pen.Style := psSolid;
  cv.Font.Color := RGB(110, 114, 122);
  cv.TextOut(x + 22, y, '水位');
end;

procedure TLayaWaterfallForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, ROW0 + NROW * ROWH + 26, PW - 10, ROW0 + NROW * ROWH + 27));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, ROW0 + NROW * ROWH + 34, '三档分析各自卡在哪：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, ROW0 + NROW * ROWH + 54, '① 只看总额：超支 218 万（17.4%），一句话说完，也一句话追不到人 —— 错配 218 万。');
  cv.TextOut(10, ROW0 + NROW * ROWH + 69, '② 三大科目：材料 +128 全记采购（多背 42）、人工 +65 全记车间、费用 +25 全记设备；');
  cv.TextOut(10, ROW0 + NROW * ROWH + 84, '   加班政策和良率改善都没了着落 —— 错配 136 万。');
  cv.Font.Color := RGB(150, 60, 52);
  cv.TextOut(10, ROW0 + NROW * ROWH + 99, '③ 六因子桥接：采购 86 / 车间 69 / 人力 38 / 设备 51 / 质量 −26，一分钱都不串门 —— 错配 0。');

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, ROW0 + NROW * ROWH + 118, '责任错配额 = Σ|各责任方实际背的 − 应该背的|。它衡量的不是省钱，是这张报表能不能直接开成会议纪要。');
end;

procedure TLayaWaterfallForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Style := [];
  DrawBars(cv);
  DrawLegend(cv);
  DrawFooter(cv);
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaWaterfallForm.UpdateKpi;
var
  ok: Boolean;
begin
  lblV1.Caption := Format('%.0f 万', [FErr[FPlan]]);
  if FCtrl[FPlan] < 0 then
    lblV2.Caption := '说不清'
  else
    lblV2.Caption := Format('%.0f 万', [FCtrl[FPlan]]);
  lblV3.Caption := '≤10 万';
  ok := FErr[FPlan] <= ERR_CAP;
  if ok then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else
    lblV4.Caption := ShortName(FPlan) + '（错配过大）';
end;

procedure TLayaWaterfallForm.SaveStatsCsv;
var
  sl: TStringList;
  i, m: Integer;
  line: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('factor,owner,amount,cumulative');
    for i := 0 to NF - 1 do
      sl.Add(Format('%s,%s,%.0f,%.0f', [FName[i], FOwner[i], FAmt[i], FCum[i]]));
    sl.Add('');
    sl.Add('plan,responsibility_error,controllable_overrun,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%s,%.0f,%.0f,%d',
        [ShortName(m), FErr[m], FCtrl[m], Ord(FErr[m] <= ERR_CAP)]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaWaterfallForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaWaterfallForm.TimerTick(Sender: TObject);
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
        LogLine(Format('selftest  : 标准 %.0f 万 → 实际 %.0f 万，超支 %.0f 万（%.1f%%）',
          [FS0, FCum[NF - 1], FCum[NF - 1] - FS0,
           (FCum[NF - 1] - FS0) / FS0 * 100]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 错配 %.0f 万 / 可控超支 %.0f / 判定 %d',
            [ShortName(m), FErr[m], FCtrl[m], Ord(FErr[m] <= ERR_CAP)]));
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

procedure TLayaWaterfallForm.AttachService;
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

procedure TLayaWaterfallForm.AttachWork;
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

procedure TLayaWaterfallForm.AttachDone;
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

procedure TLayaWaterfallForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaWaterfallForm.btnAdviceClick(Sender: TObject);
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
    'A gearbox housing line runs at a standard cost of twelve point five million yuan a year. At year end the actual ' +
    'cost is fourteen point six eight million, an overspend of two point one eight million, about seventeen percent. ' +
    'The general ledger shows only that total. The plant controller must choose how to analyse the variance: report the ' +
    'single total overspend, split it into three cost categories of material, labour and overhead, or build a six ' +
    'factor bridge that separates material price plus eighty six, material usage plus forty two, wage rate plus thirty ' +
    'eight, labour efficiency plus twenty seven, manufacturing overhead plus fifty one, and a favourable twenty six ' +
    'from a new gauge that improved yield. Only the bridge assigns every amount to the department that can act on it, ' +
    'and only the bridge shows that the last item is good news rather than another overrun. ' +
    'Question: which analysis should the controller adopt?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the variance analysis.');
  LayaChoiceOption(FQuestions.O['act'], 'sum',
    'Report the single total overspend');
  LayaChoiceOption(FQuestions.O['act'], 'cat',
    'Split it into three cost categories only');
  LayaChoiceOption(FQuestions.O['act'], 'bridge',
    'Build the six factor responsibility bridge');

  LogLine(Format('advice    : 本机 %s → 错配 %.0f 万 / 可控 %.0f 万',
    [FKey, FErr[2], FCtrl[2]]));
  lblAdvice.Caption := '（laya 正在判哪套分析够用…）';
  TLayaBusy.Show(Self, '正在判分析口径…', '六因子 × 三档责任归属');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaWaterfallForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaWaterfallForm.AdviceDone;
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
  if key = 'sum' then mi := 0
  else if key = 'cat' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaWaterfallForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaWaterfallForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'bridge';
  FPlan := 0;

  Caption := '成本超了两百万，却说不清是谁超的（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  BuildModel;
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
    LogLine(Format('start     : %s → 错配 %.0f 万 / 判定 %d',
      [ShortName(m), FErr[m], Ord(FErr[m] <= ERR_CAP)]));
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaWaterfallForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaWaterfallForm.FormDestroy(Sender: TObject);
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

procedure TLayaWaterfallForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
