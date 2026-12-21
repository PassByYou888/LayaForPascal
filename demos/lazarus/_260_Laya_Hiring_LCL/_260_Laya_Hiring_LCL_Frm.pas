unit _260_Laya_Hiring_LCL_Frm;
// ============================================================================
//  _260_Laya_Hiring - what hiring one person really costs
//
//  A 30 person company hires one operations person and runs three channels at
//  once: a job board at 6800, referral bonuses at 6000, a job fair at 2000. The
//  owner's arithmetic is "14800 for 4 hires, not bad". The funnel tells the truth:
//  12000 impressions on the job board bought exactly one hire, 300 referrals
//  bought two who both stayed.
//
//  Visual: three side-by-side funnels, each band is how many people are left at
//  that stage, width compressed with a fourth root so the bottom stays visible.
//  The right-hand column of bars is hires.
//
//  Three plans: (1) all three  (2) drop the fair  (3) referral first, job board
//  downgraded. Rule: <= 4000 CNY per hire AND at least 3 hires a year, cheapest.
//
//  Port notes: RGB() -> MakeRGB(); the trapezoid uses a static array instead of
//  Delphi's inline [Point(...)] constructor, which FPC will not open-array.
// ============================================================================
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types,
  Graphics, Controls, Forms, Dialogs, StdCtrls, ExtCtrls, LCLType,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Lcl.Bridge, Laya.Lcl.Busy;

const
  PW = 640; PH = 560;

  NLEV = 7;
  NCH  = 3;

  FY  = 78;      // top of the funnels
  LBH = 25;      // band height
  FW  = 138;     // widest band

  CHX: array[0..NCH-1] of Integer = (142, 332, 522);   // funnel centres

type
  TLayaHiringForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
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
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnPlanClick(Sender: TObject);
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

    FChName: array[0..NCH-1] of string;
    FVol: array[0..NCH-1, 0..NLEV-1] of Integer;   // people left at each stage
    FCostCh: array[0..NCH-1] of Double;            // what the channel costs a year
    FHire: array[0..NCH-1] of Integer;             // hires

    FUse: array[0..2, 0..NCH-1] of Boolean;        // which channels each plan uses
    FTotal: array[0..2] of Double;
    FTotalHire: array[0..2] of Integer;
    FPerHire: array[0..2] of Double;
    FConv: array[0..2] of Double;                  // hires per 10000 reached

    FPlan: Integer;
    FKey: string;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;
    LName: array[0..NLEV-1] of string;

    procedure LayoutAll;
    procedure SetupData;
    procedure Compute;
    procedure PickLocal;
    function  OkPlan(const m: Integer): Boolean;
    function  PlanName(const m: Integer): string;
    function  KeyOf(const m: Integer): string;
    function  IdxOfKey(const k: string): Integer;
    function  WOf(const ch, lev: Integer): Integer;
    function  ChColor(const ch: Integer): TColor;
    procedure Render;
    procedure DrawFunnels(const cv: TCanvas);
    procedure DrawBars(const cv: TCanvas);
    procedure DrawVerdict(const cv: TCanvas);
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaHiringForm: TLayaHiringForm;

implementation

{$R *.lfm}

function MakeRGB(const r, g, b: Integer): TColor;
begin
  Result := TColor((b and $FF) shl 16 or (g and $FF) shl 8 or (r and $FF));
end;

{ -------------------------------------------------------------------- data --- }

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

  // a year of spend
  FCostCh[0] := 6800;   // 4800 annual fee + 2000 CV credits
  FCostCh[1] := 6000;   // 3000 bonus x 2 hires
  FCostCh[2] := 2000;   // 1500 booth + 500 material

  // plan 1 all three; plan 2 drop the fair; plan 3 drop the fair, downgrade the
  // job board and raise the referral bonus
  FUse[0, 0] := True;  FUse[0, 1] := True;  FUse[0, 2] := True;
  FUse[1, 0] := True;  FUse[1, 1] := True;  FUse[1, 2] := False;
  FUse[2, 0] := True;  FUse[2, 1] := True;  FUse[2, 2] := False;

  FHire[0] := FVol[0, 6];
  FHire[1] := FVol[1, 6];
  FHire[2] := FVol[2, 6];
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
            if (m = 2) and (c = 0) then FTotal[m] := FTotal[m] + 2400     // basic plan
            else if (m = 2) and (c = 1) then FTotal[m] := FTotal[m] + 8000 // bonus up to 4000 x 2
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

function TLayaHiringForm.IdxOfKey(const k: string): Integer;
begin
  if k = 'cutfair' then Result := 1
  else if k = 'referral' then Result := 2
  else Result := 0;
end;

function TLayaHiringForm.WOf(const ch, lev: Integer): Integer;
var
  r: Double;
begin
  Result := 6;
  if FVol[ch, 0] <= 0 then Exit;
  r := FVol[ch, lev] / FVol[ch, 0];
  if r < 0 then r := 0;
  Result := Round(FW * Power(r, 0.25));
  if Result < 6 then Result := 6;
end;

function TLayaHiringForm.ChColor(const ch: Integer): TColor;
begin
  case ch of
    1: Result := MakeRGB(108, 158, 138);
    2: Result := MakeRGB(180, 142, 104);
  else
    Result := MakeRGB(104, 122, 152);
  end;
end;

{ -------------------------------------------------------------------- draw --- }

procedure TLayaHiringForm.Render;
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
  cv.TextOut(10, 4, Format('%s  ·  花 %.0f 元，到岗 %d 人，人均 %.0f 元',
    [PlanName(FPlan), FTotal[FPlan], FTotalHire[FPlan], FPerHire[FPlan]]));

  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00606060);
  cv.TextOut(10, 25, '三条漏斗：从曝光一路漏到到岗。每层宽度是该层还剩多少人（按四次方根压缩），形状越陡说明漏得越快。');

  FStage := 'funnels';
  DrawFunnels(cv);
  FStage := 'bars';
  DrawBars(cv);
  FStage := 'verdict';
  DrawVerdict(cv);
  FStage := 'board';

  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaHiringForm.DrawFunnels(const cv: TCanvas);
var
  ch, lev, y0, wTop, wBot, cx: Integer;
  on_: Boolean;
  trap: array[0..3] of TPoint;
begin
  // one shared column of stage names
  cv.Font.Size := 8;
  cv.Font.Style := [];
  for lev := 0 to NLEV - 1 do
    begin
      y0 := FY + lev * LBH;
      cv.Brush.Style := bsClear;
      cv.Font.Color := MakeRGB(110, 114, 122);
      cv.TextOut(6, y0 + 6, LName[lev]);
    end;

  for ch := 0 to NCH - 1 do
    begin
      cx := CHX[ch];
      on_ := FUse[FPlan, ch];

      // channel name plus the size of the top stage
      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      if on_ then cv.Font.Color := ChColor(ch)
      else cv.Font.Color := MakeRGB(190, 192, 198);
      cv.Brush.Style := bsClear;
      cv.TextOut(cx - 42, 52, FChName[ch]);

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(140, 144, 150);
      cv.TextOut(cx - 30, 66, Format('起始 %d', [FVol[ch, 0]]));

      for lev := 0 to NLEV - 1 do
        begin
          y0 := FY + lev * LBH;
          if lev = 0 then wTop := WOf(ch, 0) else wTop := WOf(ch, lev - 1);
          wBot := WOf(ch, lev);

          cv.Brush.Style := bsSolid;
          if on_ then cv.Brush.Color := ChColor(ch)
          else cv.Brush.Color := MakeRGB(226, 228, 234);
          cv.Pen.Style := psClear;
          trap[0] := Point(cx - wTop div 2, y0);
          trap[1] := Point(cx + wTop div 2, y0);
          trap[2] := Point(cx + wBot div 2, y0 + LBH - 2);
          trap[3] := Point(cx - wBot div 2, y0 + LBH - 2);
          cv.Polygon(trap);
          cv.Pen.Style := psSolid;

          // the head count, one readable column to the right of each funnel
          cv.Font.Size := 8;
          cv.Font.Style := [fsBold];
          if on_ then cv.Font.Color := MakeRGB(70, 74, 82)
          else cv.Font.Color := MakeRGB(176, 178, 186);
          cv.Brush.Style := bsClear;
          cv.TextOut(cx + 74, y0 + 5, Format('%d', [FVol[ch, lev]]));
        end;

      // hires
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      if on_ then cv.Font.Color := MakeRGB(38, 108, 74)
      else cv.Font.Color := MakeRGB(190, 192, 198);
      cv.Brush.Style := bsClear;
      cv.TextOut(cx - 34, 262, Format('到岗 %d 人', [FHire[ch]]));

      cv.Font.Size := 7;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(140, 144, 150);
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
  cv.Font.Color := TColor($00404040);
  cv.Brush.Style := bsClear;
  cv.TextOut(24, 306, '三个方案：人均到岗成本（条越短越省钱，红线 4000 元）');

  mx := 5000;
  for m := 0 to 2 do
    begin
      y0 := 324 + m * 26;
      cv.Font.Size := 8;
      cv.Font.Style := [];
      cv.Font.Color := MakeRGB(70, 74, 82);
      cv.Brush.Style := bsClear;
      cv.TextOut(24, y0 + 3, PlanName(m));

      w := Round(FPerHire[m] / mx * 250);
      if w < 2 then w := 2;
      cv.Brush.Style := bsSolid;
      if OkPlan(m) then cv.Brush.Color := MakeRGB(122, 186, 148)
      else cv.Brush.Color := MakeRGB(212, 108, 98);
      cv.FillRect(Rect(180, y0, 180 + w, y0 + 20));

      cv.Font.Size := 8;
      cv.Font.Style := [fsBold];
      cv.Font.Color := TColor($00383838);
      cv.Brush.Style := bsClear;
      cv.TextOut(180 + w + 6, y0 + 3, Format('%.0f 元/人  ·  共花 %.0f  ·  到岗 %d',
        [FPerHire[m], FTotal[m], FTotalHire[m]]));
    end;

  cv.Pen.Color := MakeRGB(214, 108, 96);
  y0 := Round(180 + 4000 / mx * 250);
  cv.MoveTo(y0, 320);
  cv.LineTo(y0, 398);
  cv.Font.Size := 7;
  cv.Brush.Style := bsClear;
  cv.Font.Color := MakeRGB(198, 92, 80);
  cv.TextOut(y0 - 14, 310, '4000');
end;

procedure TLayaHiringForm.DrawVerdict(const cv: TCanvas);
begin
  cv.Font.Size := 9;
  cv.Font.Style := [];
  cv.Font.Color := TColor($00484848);
  cv.Brush.Style := bsClear;

  if FPlan = 0 then
    cv.TextOut(10, 416, '结论：三个渠道都上，14800 元招到 4 个人 —— 看着还行，其实是内推一个人把 BOSS 的亏空补上了。')
  else if FPlan = 1 then
    cv.TextOut(10, 416, Format('结论：砍掉招聘会省了 2000，可到岗也少了一个 —— 人均从 %.0f 涨到 %.0f，越省越贵。',
      [FPerHire[0], FPerHire[1]]))
  else
    cv.TextOut(10, 416, Format('结论：内推奖金提到 4000、BOSS 降到基础版、招聘会砍掉 —— 花 %.0f 元到岗 3 人，人均 %.0f。',
      [FTotal[2], FPerHire[2]]));

  cv.Font.Size := 8;
  cv.Font.Color := TColor($00686868);
  cv.TextOut(10, 440, '漏斗里最值钱的一眼：BOSS 12000 次曝光 → 320 投递 → 86 初筛 → 24 面试 → 1 到岗，全程 0.008%；');
  cv.TextOut(10, 456, '内推 300 个人 → 18 投递 → 2 到岗，转化 0.67%，是 BOSS 的 80 倍。招聘会 260 人到 1 人，转化 0.4%。');
  cv.TextOut(10, 478, '为什么内推好：来的人已经知道这活儿多累、钱多少，谈之前就筛过一遍，所以"投递→面试"这一层几乎不掉。');
  cv.TextOut(10, 496, '为什么 BOSS 差：曝光不要钱，但投递全是海投；86 个初筛里 60 个是"投着玩"，面试官的时间才是真成本。');
  cv.TextOut(10, 518, '招人成本不只是"渠道费"：BOSS 上 24 场面试 × 1.5 小时 × 主管时薪 120 元 ≈ 4300 元，这笔钱从来没人算。');

  cv.Font.Size := 8;
  cv.Font.Color := MakeRGB(176, 92, 62);
  cv.TextOut(10, 542, '判据：人均到岗 ≤4000 元 且 一年到岗 ≥3 人。① 3700/4 过；② 4267/3 不过；③ 3467/3 过。');
end;

{ --------------------------------------------------------------------- KPIs --- }

procedure TLayaHiringForm.UpdateKpi;
var
  m: Integer;
begin
  m := FPlan;
  lblV1.Caption := Format('%.0f 元', [FPerHire[m]]);
  lblV2.Caption := Format('%d 人', [FTotalHire[m]]);
  lblV3.Caption := Format('%.0f 元', [FTotal[m]]);
  lblV4.Caption := Format('%.1f/万', [FConv[m]]);

  if OkPlan(m) then lblV1.Font.Color := MakeRGB(38, 120, 84)
  else lblV1.Font.Color := MakeRGB(186, 62, 56);
  if FTotalHire[m] >= 3 then lblV2.Font.Color := MakeRGB(38, 120, 84)
  else lblV2.Font.Color := MakeRGB(186, 62, 56);

  lblRule.Caption :=
    '三条漏斗（一层一层漏）' + LineEnding +
    Format('· BOSS %d→%d→%d→%d→%d', [FVol[0,0] div 100, FVol[0,1], FVol[0,2], FVol[0,3], FVol[0,6]]) + LineEnding +
    Format('· 内推 %d→%d→%d→%d→%d', [FVol[1,0], FVol[1,1], FVol[1,2], FVol[1,3], FVol[1,6]]) + LineEnding +
    Format('· 招聘会 %d→%d→%d→%d→%d', [FVol[2,0], FVol[2,1], FVol[2,2], FVol[2,3], FVol[2,6]]) + LineEnding + LineEnding +
    '判据' + LineEnding +
    '· 人均到岗 ≤4000 元' + LineEnding +
    '· 一年到岗 ≥3 人' + LineEnding + LineEnding +
    '三个方案' + LineEnding +
    Format('① 三个都上 %.0f', [FPerHire[0]]) + LineEnding +
    Format('② 砍招聘会 %.0f', [FPerHire[1]]) + LineEnding +
    Format('③ 内推为主 %.0f', [FPerHire[2]]) + LineEnding + LineEnding +
    '图怎么看' + LineEnding +
    '· 每层梯形 = 这一层还剩多少人' + LineEnding +
    '· 宽度按四次方根压缩，不然底层看不见' + LineEnding +
    '· 形状越陡，钱漏得越快' + LineEnding +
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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaHiringForm.SaveScreenshot;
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

procedure TLayaHiringForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
end;

procedure TLayaHiringForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

{ ----------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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

  mi := IdxOfKey(FKey);
  LogLine(Format('advice    : 本机 %s → 花 %.0f / 到岗 %d / 人均 %.0f（达标 %d）',
    [FKey, FTotal[mi], FTotalHire[mi], FPerHire[mi], Ord(OkPlan(mi))]));
  lblAdvice.Caption := '（laya 正在看这三条路…）';
  TLayaBusy.Show(Self, '正在算三个漏斗…', '三条渠道 × 七层');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机：' + FKey;
      LogLine('laya      : 无结论');
      Exit;
    end;
  LogLine(Format('laya      : %s（%.2f）vs 本机 %s', [key, p, FKey]));

  mi := IdxOfKey(key);

  if key = FKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '一致'
  else if p < 0.5 then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%，没拿准）' + LineEnding +
      '本机：' + FKey + LineEnding + '不到一半，按规则以本机为准'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + FKey + LineEnding + '不一致 —— 由老板最后定';

  // after the verdict the view falls back to the plan the local rule adopts
  FPlan := IdxOfKey(FKey);
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
end;

procedure TLayaHiringForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FPlan := (FPlan + 1) mod 3;
  Compute;
  Render;
  UpdateKpi;
  SaveStatsCsv;
  LogLine(Format('plan      : %s → 花 %.0f / 到岗 %d / 人均 %.0f',
    [PlanName(FPlan), FTotal[FPlan], FTotalHire[FPlan], FPerHire[FPlan]]));
end;

{ --------------------------------------------------------------------- form --- }

procedure TLayaHiringForm.TimerTick(Sender: TObject);
var
  ch, m: Integer;
begin
  if FRunner <> nil then FRunner.Tick;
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

procedure TLayaHiringForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FPlan := 0;
  FKey := 'referral';
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    SetupData;
    Compute;
    FLog.Write_('step       : compute ok');

    LayoutAll;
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

    LogLine(Format('start     : ①%.0f / ②%.0f / ③%.0f 人均（本机 %s）',
      [FPerHire[0], FPerHire[1], FPerHire[2], FKey]));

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

procedure TLayaHiringForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaHiringForm.FormDestroy(Sender: TObject);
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

procedure TLayaHiringForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 112 - 146;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 112;
  pnlRight.Height := pnlStage.Height - 2;
  if lblRule <> nil then lblRule.Height := pnlRight.Height - 362;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaHiringForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
