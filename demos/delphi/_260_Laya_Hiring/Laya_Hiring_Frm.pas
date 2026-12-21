unit Laya_Hiring_Frm;
// ============================================================================
//  _260_Laya_Hiring - 招一个人，到底花多少钱
//
//  痛点：一家 30 人的小公司招 1 个运营。三个渠道一起上：
//  BOSS 直聘花了 6800、内推奖金 6000、招聘会 2000。
//  老板的账是"总共 14800 招了 4 个人，还行"。
//  可漏斗一画就露馅：BOSS 上 12000 次曝光换来 1 个到岗，
//  招聘会 260 个人换了 1 个，内推 300 个人换了 2 个还都留着。
//
//  视觉：三条并排漏斗，每层是"到下一层还剩多少人"，宽度按四次方根压缩，
//  形状就是渠道的"漏得快不快"。右边一列柱子 = 到岗人数。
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

  NLEV = 7;
  NCH  = 3;

  FY  = 78;      // 漏斗顶
  LBH = 25;      // 每层高
  FW  = 138;     // 漏斗最大宽

  CHX: array[0..NCH-1] of Integer = (142, 332, 522);   // 三个漏斗中心

type
  TRLev = record
    Name: string;
  end;

  TLayaHiringForm = class(TForm)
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

    FChName: array[0..NCH-1] of string;
    FVol: array[0..NCH-1, 0..NLEV-1] of Integer;   // 每层人数
    FCostCh: array[0..NCH-1] of Double;            // 该渠道一年花的钱
    FHire: array[0..NCH-1] of Integer;             // 到岗

    FUse: array[0..2, 0..NCH-1] of Boolean;        // 各方案用哪些渠道
    FTotal: array[0..2] of Double;
    FTotalHire: array[0..2] of Integer;
    FPerHire: array[0..2] of Double;
    FConv: array[0..2] of Double;      // 万分比：到岗 / 触达

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    LName: array[0..NLEV-1] of string;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap, lblService: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4: TLabel;
    lblAdvice, lblRule: TLabel;
    btnPlan, btnConnect, btnAdvice: TButton;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  WOf(const ch, lev: Integer): Integer;
    function  ChColor(const ch: Integer): TColor;
    procedure Render;
    procedure DrawFunnels(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure btnPlanClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaHiringForm: TLayaHiringForm;

implementation

{$R *.dfm}

procedure TLayaHiringForm.SetupData;
begin
  LName[0] := '曝光';  LName[1] := '投递';  LName[2] := '初筛';
  LName[3] := '面试';  LName[4] := '终面';  LName[5] := 'offer'; LName[6] := '到岗';

  FChName[0] := 'BOSS 直聘';  FChName[1] := '员工内推';  FChName[2] := '线下招聘会';

  FVol[0, 0] := 12000; FVol[0, 1] := 320; FVol[0, 2] := 86;
  FVol[0, 3] := 24;    FVol[0, 4] := 9;   FVol[0, 5] := 2;  FVol[0, 6] := 1;

  FVol[1, 0] := 300;   FVol[1, 1] := 18;  FVol[1, 2] := 9;
  FVol[1, 3] := 6;     FVol[1, 4] := 4;   FVol[1, 5] := 2;  FVol[1, 6] := 2;

  FVol[2, 0] := 260;   FVol[2, 1] := 62;  FVol[2, 2] := 20;
  FVol[2, 3] := 11;    FVol[2, 4] := 5;   FVol[2, 5] := 2;  FVol[2, 6] := 1;

  // 一年花的钱
  FCostCh[0] := 6800;   // 年费 4800 + 简历点 2000
  FCostCh[1] := 6000;   // 内推奖金 3000 × 2 个到岗
  FCostCh[2] := 2000;   // 摊位 1500 + 物料 500

  // ① 三个都用；② 砍招聘会；③ 砍招聘会 + BOSS 降级 + 内推加码
  FUse[0, 0] := True;  FUse[0, 1] := True;  FUse[0, 2] := True;
  FUse[1, 0] := True;  FUse[1, 1] := True;  FUse[1, 2] := False;
  FUse[2, 0] := True;  FUse[2, 1] := True;  FUse[2, 2] := False;
end;

procedure TLayaHiringForm.Compute;
var
  m, c: Integer;
  reach: Int64;
begin
  for m := 0 to 2 do
    begin
      FTotal[m] := 0;
      FTotalHire[m] := 0;
      reach := 0;
      for c := 0 to NCH - 1 do
        if FUse[m, c] then
          begin
            if (m = 2) and (c = 0) then FTotal[m] := FTotal[m] + 2400     // 降级到基础版
            else if (m = 2) and (c = 1) then FTotal[m] := FTotal[m] + 8000 // 奖金提到 4000 × 2
            else FTotal[m] := FTotal[m] + FCostCh[c];
            FTotalHire[m] := FTotalHire[m] + FHire[c];
            reach := reach + FVol[c, 0];
          end;
      if FTotalHire[m] > 0 then FPerHire[m] := FTotal[m] / FTotalHire[m]
      else FPerHire[m] := FTotal[m];
      if reach > 0 then FConv[m] := FTotalHire[m] / reach * 10000 else FConv[m] := 0;
    end;
  PickLocal;
end;

function TLayaHiringForm.OkPlan(const m: Integer): Boolean;
begin
  Result := (FPerHire[m] <= 4000.0 + 0.001) and (FTotalHire[m] >= 3);
end;

procedure TLayaHiringForm.PickLocal;
var
  m, best: Integer;
begin
  best := -1;
  for m := 0 to 2 do
    if OkPlan(m) then
      if (best < 0) or (FPerHire[m] < FPerHire[best]) then best := m;
  if best < 0 then
    begin
      best := 0;
      for m := 1 to 2 do
        if FPerHire[m] < FPerHire[best] then best := m;
    end;
  FKey := KeyOf(best);
end;

function TLayaHiringForm.PlanName(const m: Integer): string;
begin
  case m of
    1: Result := '② 砍掉招聘会';
    2: Result := '③ 内推为主 + BOSS 降级';
  else
    Result := '① 三个渠道都上';
  end;
end;

function TLayaHiringForm.KeyOf(const m: Integer): string;
begin
  case m of
    1: Result := 'cutfair';
    2: Result := 'referral';
  else
    Result := 'allthree';
  end;
end;

function TLayaHiringForm.WOf(const ch, lev: Integer): Integer;
var
  r: Double;
begin
  if FVol[ch, 0] <= 0 then Exit(6);
  r := FVol[ch, lev] / FVol[ch, 0];
  if r < 0 then r := 0;
  Result := Round(FW * Power(r, 0.25));
  if Result < 6 then Result := 6;
end;

function TLayaHiringForm.ChColor(const ch: Integer): TColor;
begin
  case ch of
    1: Result := RGB(108, 158, 138);
    2: Result := RGB(180, 142, 104);
  else
    Result := RGB(104, 122, 152);
  end;
end;

procedure TLayaHiringForm.Render;
var
  cv: TCanvas;
begin
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $002B2B2B;
  cv.Brush.Style := bsClear;
  cv.TextOut(10, 4, Format('%s  ·  花 %.0f 元，到岗 %d 人，人均 %.0f 元',
    [PlanName(FPlan), FTotal[FPlan], FTotalHire[FPlan], FPerHire[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00606060;
  cv.TextOut(10, 25, '三条漏斗：从曝光一路漏到到岗。每层宽度是该层还剩多少人（按四次方根压缩），形状越陡说明漏得越快。');

  DrawFunnels(cv);
  DrawBars(cv);
  DrawVerdict(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaHiringForm.DrawFunnels(const cv: TCanvas);
var
  ch, lev, y0, wTop, wBot, cx: Integer;
  on: Boolean;
begin
  // 统一的一列层名（三个漏斗共用）
  cv.Font.Size := 8;
  cv.Font.Style := [];
  for lev := 0 to NLEV - 1 do
    begin
      y0 := FY + lev * LBH;
      cv.Brush.Style := bsClear;
      cv.Font.Color := RGB(110, 114, 122);
      cv.TextOut(6, y0 + 6, LName[lev]);
    end;

  for ch := 0 to NCH - 1 do
    begin
      cx := CHX[ch];
      on := FUse[FPlan, ch];

      // 渠道名 + 顶层量级
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      if on then cv.Font.Color := ChColor(ch)
      else cv.Font.Color := RGB(190, 192, 198);
      cv.Brush.Style := bsClear;
      cv.TextOut(cx - 42, 52, FChName[ch]);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(140, 144, 150);
      cv.TextOut(cx - 30, 66, Format('起始 %d', [FVol[ch, 0]]));

      for lev := 0 to NLEV - 1 do
        begin
          y0 := FY + lev * LBH;
          if lev = 0 then wTop := WOf(ch, 0) else wTop := WOf(ch, lev - 1);
          wBot := WOf(ch, lev);

          cv.Brush.Style := bsSolid;
          if on then cv.Brush.Color := ChColor(ch)
          else cv.Brush.Color := RGB(226, 228, 234);
          cv.Pen.Style := psClear;
          cv.Polygon([Point(cx - wTop div 2, y0), Point(cx + wTop div 2, y0),
                      Point(cx + wBot div 2, y0 + LBH - 2), Point(cx - wBot div 2, y0 + LBH - 2)]);
          cv.Pen.Style := psSolid;

          // 人数：统一画在漏斗右侧一列，永远可读
          cv.Font.Size := 8;
          cv.Font.Style := [fsBold];
          if on then cv.Font.Color := RGB(70, 74, 82)
          else cv.Font.Color := RGB(176, 178, 186);
          cv.Brush.Style := bsClear;
          cv.TextOut(cx + 74, y0 + 5, Format('%d', [FVol[ch, lev]]));
        end;

      // 到岗
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      if on then cv.Font.Color := RGB(38, 108, 74)
      else cv.Font.Color := RGB(190, 192, 198);
      cv.Brush.Style := bsClear;
      cv.TextOut(cx - 34, 262, Format('到岗 %d 人', [FHire[ch]]));

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := RGB(140, 144, 150);
      cv.TextOut(cx - 30, 278, Format('花 %d 元', [Round(FCostCh[ch])]));
    end;
end;

procedure TLayaHiringForm.DrawBars(const cv: TCanvas);
var
  m, y0, w: Integer;
  mx: Double;
begin
  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := $00404040;
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 306, '三个方案：人均到岗成本（条越短越省钱，红线 4000 元）');

  mx := 5000;
  for m := 0 to 2 do
    begin
      y0 := 324 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := RGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FPerHire[m] / mx * 250);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(212, 108, 98);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := $00383838;
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.0f 元/人  ·  共花 %.0f  ·  到岗 %d',
        [FPerHire[m], FTotal[m], FTotalHire[m]]));
    end;

  cv.Pen.Color := RGB(214, 108, 96);
  y0 := Round(180 + 4000 / mx * 250);
  cv.MoveTo(y0, 320);
  cv.LineTo(y0, 398);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := RGB(198, 92, 80);
  cv.TextOut(y0 - 14, 310, '4000');
end;

procedure TLayaHiringForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := $00484848;
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 416, '结论：三个渠道都上，14800 元招到 4 个人 —— 看着还行，其实是内推一个人把 BOSS 的亏空补上了。')
  else if FPlan = 1 then
    cv.TextOut(10, 416, Format('结论：砍掉招聘会省了 2000，可到岗也少了一个 —— 人均从 %.0f 涨到 %.0f，越省越贵。', [FPerHire[0], FPerHire[1]]))
  else
    cv.TextOut(10, 416, Format('结论：内推奖金提到 4000、BOSS 降到基础版、招聘会砍掉 —— 花 %.0f 元到岗 3 人，人均 %.0f。', [FTotal[2], FPerHire[2]]));

  cv.Font.Size := 8;
  cv.Font.Color := $00686868;
  cv.TextOut(10, 440, '漏斗里最值钱的一眼：BOSS 12000 次曝光 → 320 投递 → 86 初筛 → 24 面试 → 1 到岗，全程 0.008%；');
  cv.TextOut(10, 456, '内推 300 个人 → 18 投递 → 2 到岗，转化 0.67%，是 BOSS 的 80 倍。招聘会 260 人到 1 人，转化 0.4%。');
  cv.TextOut(10, 478, '为什么内推好：来的人已经知道这活儿多累、钱多少，谈之前就筛过一遍，所以"投递→面试"这一层几乎不掉。');
  cv.TextOut(10, 496, '为什么 BOSS 差：曝光不要钱，但投递全是海投；86 个初筛里 60 个是"投着玩"，面试官的时间才是真成本。');
  cv.TextOut(10, 518, '招人成本不只是"渠道费"：BOSS 上 24 场面试 × 1.5 小时 × 主管时薪 120 元 ≈ 4300 元，这笔钱从来没人算。');

  cv.Font.Size := 8;
  cv.Font.Color := RGB(176, 92, 62);
  cv.TextOut(10, 542, '判据：人均到岗 ≤4000 元 且 一年到岗 ≥3 人。① 3700/4 过；② 4267/3 不过；③ 3467/3 过。');
end;

procedure TLayaHiringForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f 元', [FPerHire[m]]);
  lblV2.Caption := Format('%d 人', [FTotalHire[m]]);
  lblV3.Caption := Format('%.0f 元', [FTotal[m]]);
  lblV4.Caption := Format('%.1f/万', [FConv[m]]);

  if OkPlan(m) then lblV1.Font.Color := RGB(38, 120, 84)
  else lblV1.Font.Color := RGB(186, 62, 56);
  if FTotalHire[m] >= 3 then lblV2.Font.Color := RGB(38, 120, 84)
  else lblV2.Font.Color := RGB(186, 62, 56);

  lblRule.Caption :=
    '三条漏斗（一层一层漏）' + sLineBreak +
    Format('· BOSS %d→%d→%d→%d→%d', [FVol[0,0] div 100, FVol[0,1], FVol[0,2], FVol[0,3], FVol[0,6]]) + sLineBreak +
    Format('· 内推 %d→%d→%d→%d→%d', [FVol[1,0], FVol[1,1], FVol[1,2], FVol[1,3], FVol[1,6]]) + sLineBreak +
    Format('· 招聘会 %d→%d→%d→%d→%d', [FVol[2,0], FVol[2,1], FVol[2,2], FVol[2,3], FVol[2,6]]) + sLineBreak + sLineBreak +
    '判据' + sLineBreak +
    '· 人均到岗 ≤4000 元' + sLineBreak +
    '· 一年到岗 ≥3 人' + sLineBreak + sLineBreak +
    '三个方案' + sLineBreak +
    Format('① 三个都上 %.0f', [FPerHire[0]]) + sLineBreak +
    Format('② 砍招聘会 %.0f', [FPerHire[1]]) + sLineBreak +
    Format('③ 内推为主 %.0f', [FPerHire[2]]) + sLineBreak + sLineBreak +
    '图怎么看' + sLineBreak +
    '· 每层梯形 = 这一层还剩多少人' + sLineBreak +
    '· 宽度按四次方根压缩，不然底层看不见' + sLineBreak +
    '· 形状越陡，钱漏得越快' + sLineBreak +
    '· 右边灰柱 = 这个方案没用的渠道';
end;

procedure TLayaHiringForm.SaveStatsCsv;
var
  sl: TStringList;
  ch, lev, m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    for ch := 0 to NCH - 1 do
      begin
        sl.Add(Format('ch_%d|%s', [ch, FChName[ch]]));
        for lev := 0 to NLEV - 1 do
          sl.Add(Format('vol_%d_%d|%d', [ch, lev, FVol[ch, lev]]));
        sl.Add(Format('cost_%d|%.0f', [ch, FCostCh[ch]]));
        sl.Add(Format('hire_%d|%d', [ch, FHire[ch]]));
      end;
    for m := 0 to 2 do
      begin
        sl.Add(Format('total_%s|%.0f', [KeyOf(m), FTotal[m]]));
        sl.Add(Format('hire_%s|%d', [KeyOf(m), FTotalHire[m]]));
        sl.Add(Format('per_%s|%.1f', [KeyOf(m), FPerHire[m]]));
        sl.Add(Format('ok_%s|%d', [KeyOf(m), Ord(OkPlan(m))]));
      end;
    sl.Add(Format('plan|%d', [FPlan]));
    sl.Add('plan_name|' + KeyOf(FPlan));
    sl.Add('local_pick|' + FKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaHiringForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaHiringForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then FLog.Write_('EXCEPTION  : ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaHiringForm.AttachService;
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

procedure TLayaHiringForm.AttachWork;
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

procedure TLayaHiringForm.AttachDone;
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

procedure TLayaHiringForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaHiringForm.btnAdviceClick(Sender: TObject);
var
  state: string;
  mi: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + FKey;
      LogLine('advice skip: service not ready');
      Exit;
    end;

  state := Format(
    'A 30 person company needs to hire one operations person. It used three channels together. ' +
    'Job board: 12000 impressions, 320 applications, 86 screened, 24 interviews, 9 final rounds, ' +
    '2 offers, 1 hire, cost 6800 CNY. Employee referral: 300 people reached, 18 applications, ' +
    '9 screened, 6 interviews, 4 final rounds, 2 offers, 2 hires, cost 6000 CNY for two bonuses. ' +
    'Job fair: 260 visitors, 62 applications, 20 screened, 11 interviews, 5 final rounds, 2 offers, ' +
    '1 hire, cost 2000 CNY. ' +
    'Option allthree: keep all three channels, spend %.0f CNY, %.1f hires on average, %.0f CNY per hire. ' +
    'Option cutfair: drop the job fair, spend %.0f, %.1f hires, %.0f per hire. ' +
    'Option referral: drop the job fair, raise the referral bonus to 4000 CNY each and downgrade the ' +
    'job board to the basic plan, spend %.0f, %.1f hires, %.0f per hire. ' +
    'The owner needs at least 3 hires a year at 4000 CNY or less per hire, and wants the cheapest ' +
    'option that meets both. Question: which option should he choose?',
    [FTotal[0], FTotalHire[0] * 1.0, FPerHire[0], FTotal[1], FTotalHire[1] * 1.0, FPerHire[1],
     FTotal[2], FTotalHire[2] * 1.0, FPerHire[2]]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the hiring mix the owner should choose.');
  LayaChoiceOption(FQuestions.O['act'], 'allthree',
    'Keep all three channels even though the job board alone costs the most per hire');
  LayaChoiceOption(FQuestions.O['act'], 'cutfair',
    'Drop the job fair, which saves money but loses a hire and raises cost per hire');
  LayaChoiceOption(FQuestions.O['act'], 'referral',
    'Go referral first, downgrade the job board and drop the job fair');

  mi := 2;
  if FKey = 'allthree' then mi := 0
  else if FKey = 'cutfair' then mi := 1;
  LogLine(Format('advice    : 本机 %s → 花 %.0f / 到岗 %d / 人均 %.0f（达标 %d）',
    [FKey, FTotal[mi], FTotalHire[mi], FPerHire[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算三个漏斗…', '三条渠道 × 七层');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaHiringForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaHiringForm.AdviceDone;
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

  mi := 0;
  if key = 'cutfair' then mi := 1
  else if key = 'referral' then mi := 2;

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + FKey + sLineBreak + '不一致 —— 由老板最后定';

  // 判完回到"最终采用"的那一档（本机规则）
  mi := 2;
  if FKey = 'allthree' then mi := 0
  else if FKey = 'cutfair' then mi := 1;
  FPlan := mi;
  Compute;
  Render;
  UpdateKpi;
end;

procedure TLayaHiringForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  LogLine(Format('plan      : %s → 花 %.0f / 到岗 %d / 人均 %.0f',
    [PlanName(FPlan), FTotal[FPlan], FTotalHire[FPlan], FPerHire[FPlan]]));
end;

procedure TLayaHiringForm.TimerTick(Sender: TObject);
var
  ch, m: Integer;
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      try
        for ch := 0 to NCH - 1 do
          LogLine(Format('selftest  : %s %d→%d→%d→%d→%d→%d→%d，花 %.0f，到岗 %d',
            [FChName[ch], FVol[ch,0], FVol[ch,1], FVol[ch,2], FVol[ch,3], FVol[ch,4], FVol[ch,5], FVol[ch,6],
             FCostCh[ch], FHire[ch]]));
        for m := 0 to 2 do
          LogLine(Format('selftest  : %s → 花 %.0f，到岗 %d，人均 %.0f（达标 %d）',
            [PlanName(m), FTotal[m], FTotalHire[m], FPerHire[m], Ord(OkPlan(m))]));
        LogLine('selftest  : 本机 ' + FKey);
        FPlan := 0;
        Compute;
        Render;
        UpdateKpi;
        SaveStatsCsv;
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

procedure TLayaHiringForm.FormCreate(Sender: TObject);
begin
  Application.OnException := AppException;
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FPlan := 0;
  FKey := 'referral';

  FHire[0] := FVol[0, 6];
  FHire[1] := FVol[1, 6];
  FHire[2] := FVol[2, 6];

  Caption := '招一个人，到底花多少钱（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  SetupData;
  FHire[0] := FVol[0, 6];
  FHire[1] := FVol[1, 6];
  FHire[2] := FVol[2, 6];
  Compute;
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

  LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 人均（本机 %s）',
    [FPerHire[0], FPerHire[1], FPerHire[2], FKey]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaHiringForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaHiringForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
end;

procedure TLayaHiringForm.BuildUi;
begin
  pnlHeader := TPanel.Create(Self);
  with pnlHeader do
    begin
      Parent := Self; Align := alTop; Height := 112;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblTitle := TLabel.Create(Self);
  with lblTitle do
    begin
      Parent := pnlHeader; Left := 16; Top := 8;
      Caption := '招一个人，到底花多少钱';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 32; Width := 700; Height := 54; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：一家 30 人的小公司招一个运营，三个渠道一起上 —— BOSS 直聘 6800、内推奖金 6000、招聘会 2000。' +
        '老板的账是"14800 招了 4 个人，还行"。可漏斗一画就露馅：BOSS 上 12000 次曝光只换 1 个到岗，' +
        '内推 300 个人换 2 个还都留着。钱花在哪儿漏得最快，一层一层看得见。';
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 90; Width := 700; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：① 【换方案】三种组合间切 → ② 【连接服务】 → ③ 【让 laya 判】该砍哪个';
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
      Parent := Self; Left := 10; Top := 112; Width := 716; Height := 602;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 10; Top := 3;
      Caption := '三条招聘漏斗 / 到岗人数 / 人均成本 / 结论';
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
      Parent := Self; Left := 738; Top := 112; Width := 312; Height := 604;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '人均到岗'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := '到岗'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 30; Caption := '—'; Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '总共花'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '转化率'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  btnPlan := TButton.Create(Self);
  with btnPlan do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 274; Height := 28;
      Caption := '换方案'; OnClick := btnPlanClick;
    end;

  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 164; Width := 274; Height := 28;
      Caption := '连接服务'; OnClick := btnConnectClick;
    end;

  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 200; Width := 274; Height := 28;
      Caption := '让 laya 判：该砍哪个'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 236; Width := 280; Height := 116;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 358; Width := 280; Height := 244;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070; Caption := '';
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

procedure TLayaHiringForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 112 - 146 - 2;
  lblRule.Height := pnlRight.Height - 362;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaHiringForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
