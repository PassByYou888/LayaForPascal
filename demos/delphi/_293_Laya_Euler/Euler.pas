unit Euler;
// ============================================================================
//  _293_Laya_Euler - 三台检测机都报警的，才是真缺陷
//
//  痛点：铸件线上并了三台无损检测机 —— X 光查气孔、超声查夹渣、视觉查缺料。
//  三台机器各报各的，报警件全部送人工复检，复检工位被淹。可破坏性抽检显示：
//  真缺陷只有 96 件，而三家一共报了 160 件，六成是误报。
//
//  视觉：欧拉图（Euler / Venn）—— 三个圆按集合大小定半径，逐行扫描算出
//  每个像素落在几个圆里，叠出七块颜色不同的区域，每块标件数。
//  交集越深，越像真缺陷：三台都报的那 87 件里，87 件全是真缺陷。
//
//  判据：漏检 ≤ 3 件且误报 ≤ 30 件。① 只信视觉单机 → 漏 6 件；
//  ② 三台求并集全复检 → 漏 0 但误报 64 件、复检工位爆掉；
//  ③ 两票制（任意两台都报才送复检）→ 漏 0、误报 27 件。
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

  // 各区域件数
  N_XONLY = 28;
  N_UONLY = 5;
  N_VONLY = 4;
  N_XU    = 17;
  N_XV    = 10;
  N_UV    = 9;
  N_ALL   = 87;

  N_X = 142;      // X 光报警
  N_U = 118;      // 超声报警
  N_V = 110;      // 视觉报警
  N_UNION = 160;
  N_TRUE  = 96;   // 破坏性抽检确认的真缺陷

  // 真缺陷在各区域的分布
  T_ALL = 87;
  T_XU  = 6;
  T_XV  = 2;
  T_UV  = 1;

  MIS_CAP = 3;    // 漏检上限
  FA_CAP  = 30;   // 误报上限

type
  TLayaEulerForm = class(TForm)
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

    FDet, FMiss, FFA: array[0..NPLAN-1] of Integer;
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
    procedure ComputePlans;
    procedure ApplyPlan(m: Integer);
    procedure Render;
    procedure DrawEuler(const cv: TCanvas);
    procedure DrawCards(const cv: TCanvas);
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
  LayaEulerForm: TLayaEulerForm;

{$R *.dfm}

implementation

const
  CX: array[0..2] of Integer = (212, 288, 256);
  CY: array[0..2] of Integer = (192, 220, 282);
  CR: array[0..2] of Integer = (100, 90, 86);

function InCircle(k, x, y: Integer): Boolean;
var
  dx, dy: Integer;
begin
  dx := x - CX[k];
  dy := y - CY[k];
  Result := dx * dx + dy * dy <= CR[k] * CR[k];
end;

function MaskColor(mask: Integer): TColor;
begin
  case mask of
    1: Result := RGB(214, 226, 242);   // 只 X
    2: Result := RGB(212, 238, 218);   // 只 U
    4: Result := RGB(247, 231, 203);   // 只 V
    3: Result := RGB(176, 210, 204);   // X∩U
    5: Result := RGB(219, 203, 226);   // X∩V
    6: Result := RGB(214, 226, 190);   // U∩V
  else
    Result := RGB(158, 126, 176);      // 三交
  end;
end;

function PlanName(m: Integer): string;
begin
  case m of
    0: Result := '① 只信视觉单机';
    1: Result := '② 三台并集，全送复检';
  else
    Result := '③ 两票制（两台都报才送）';
  end;
end;

function ShortName(m: Integer): string;
begin
  case m of
    0: Result := '视觉单机';
    1: Result := '三台并集';
  else
    Result := '两票制';
  end;
end;

{ TLayaEulerForm }

procedure TLayaEulerForm.ComputePlans;
begin
  // ① 视觉单机：V 报的 110 件里，真 = 三交 + XV + UV
  FDet[0] := N_V;
  FMiss[0] := N_TRUE - (T_ALL + T_XV + T_UV);
  FFA[0] := FDet[0] - (T_ALL + T_XV + T_UV);

  // ② 三台并集：160 件全送
  FDet[1] := N_UNION;
  FMiss[1] := N_TRUE - N_TRUE;
  FFA[1] := N_UNION - N_TRUE;

  // ③ 两票制：(X∩U) ∪ (X∩V) ∪ (U∩V) = 104+97+96-2*87 = 123
  FDet[2] := N_XU + N_XV + N_UV + N_ALL;
  FMiss[2] := 0;
  FFA[2] := FDet[2] - N_TRUE;
end;

procedure TLayaEulerForm.ApplyPlan(m: Integer);
begin
  FPlan := m;
end;

procedure TLayaEulerForm.LogLine(const S: string);
begin
  mmoLog.Lines.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + S);
  FLog.Write_(S);
end;

procedure TLayaEulerForm.Render;
var
  cv: TCanvas;
begin
  if FChart = nil then Exit;
  cv := FChart.Canvas;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := clWhite;
  cv.FillRect(Rect(0, 0, PW, PH));
  cv.Brush.Style := bsClear;

  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 8;
  cv.Font.Color := RGB(120, 124, 132);
  cv.TextOut(10, 4, '三个检测系统报警集合（欧拉图，面积按件数）：颜色越深 = 落在越多台机器的交集里，越像真缺陷。');

  DrawEuler(cv);
  DrawCards(cv);
  DrawFooter(cv);

  if imgBoard <> nil then
    begin
      imgBoard.Picture.Bitmap.Width := PW;
      imgBoard.Picture.Bitmap.Height := PH;
      imgBoard.Picture.Bitmap.Canvas.Draw(0, 0, FChart);
      imgBoard.Invalidate;
      imgBoard.Update;
    end;
end;

procedure TLayaEulerForm.DrawEuler(const cv: TCanvas);
var
  y, k, j, n, t, xa, xb, cnt, mask, xm: Integer;
  xs: array[0..7] of Integer;
  ymn, ymx: Integer;
  s: string;
begin
  ymn := CY[0] - CR[0];
  for k := 1 to 2 do
    if CY[k] - CR[k] < ymn then ymn := CY[k] - CR[k];
  ymx := CY[0] + CR[0];
  for k := 1 to 2 do
    if CY[k] + CR[k] > ymx then ymx := CY[k] + CR[k];

  cv.Brush.Style := bsSolid;
  for y := ymn to ymx do
    begin
      n := 0;
      for k := 0 to 2 do
        if Abs(y - CY[k]) <= CR[k] then
          begin
            t := CR[k] * CR[k] - Sqr(y - CY[k]);
            xa := CX[k] - Round(Sqrt(t));
            xb := CX[k] + Round(Sqrt(t)) + 1;
            xs[n] := xa; Inc(n);
            xs[n] := xb; Inc(n);
          end;
      if n = 0 then Continue;
      // n <= 6，插入排序
      for j := 1 to n - 1 do
        begin
          t := xs[j];
          k := j - 1;
          while (k >= 0) and (xs[k] > t) do
            begin xs[k + 1] := xs[k]; Dec(k); end;
          xs[k + 1] := t;
        end;
      for j := 0 to n - 2 do
        begin
          if xs[j + 1] <= xs[j] then Continue;
          xm := (xs[j] + xs[j + 1]) div 2;
          mask := 0;
          cnt := 0;
          for k := 0 to 2 do
            if InCircle(k, xm, y) then
              begin
                mask := mask or (1 shl k);
                Inc(cnt);
              end;
          if cnt = 0 then Continue;
          cv.Brush.Color := MaskColor(mask);
          cv.FillRect(Rect(xs[j], y, xs[j + 1], y + 1));
        end;
    end;

  // 圆轮廓
  cv.Pen.Width := 2;
  cv.Pen.Color := RGB(96, 100, 110);
  for k := 0 to 2 do
    begin
      cv.Brush.Style := bsClear;
      cv.Ellipse(CX[k] - CR[k], CY[k] - CR[k], CX[k] + CR[k], CY[k] + CR[k]);
    end;
  cv.Pen.Width := 1;

  // 圆名与总数
  cv.Font.Size := 9;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(46, 50, 58);
  cv.TextOut(CX[0] - CR[0] + 6, CY[0] - CR[0] + 6, 'X 光 ' + IntToStr(N_X));
  cv.TextOut(CX[1] + CR[1] - 78, CY[1] - CR[1] + 6, '超声 ' + IntToStr(N_U));
  cv.TextOut(CX[2] - 76, CY[2] + CR[2] - 18, '视觉 ' + IntToStr(N_V));
  cv.Font.Style := [];

  // 七块区域的件数（位置已按圆几何核对过）
  cv.Font.Size := 10;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(52, 56, 64);

  cv.TextOut(142, 122, IntToStr(N_XONLY));
  cv.TextOut(344, 194, IntToStr(N_UONLY));
  cv.TextOut(252, 344, IntToStr(N_VONLY));
  cv.TextOut(244, 166, IntToStr(N_XU));
  cv.TextOut(178, 262, IntToStr(N_XV));
  cv.TextOut(320, 268, IntToStr(N_UV));

  s := IntToStr(N_ALL);
  cv.Font.Size := 15;
  cv.TextOut(246 - cv.TextWidth(s) div 2, 222, s);
  cv.Font.Style := [];

  // 三交区标注
  cv.Font.Size := 7;
  cv.Font.Color := RGB(60, 50, 70);
  cv.TextOut(228, 244, '三台都报');

  // 图例
  cv.Font.Size := 7;
  cv.Font.Color := RGB(140, 144, 152);
  cv.TextOut(20, 20, '真缺陷 ' + IntToStr(N_TRUE) + ' 件（破坏性抽检）');
end;

procedure TLayaEulerForm.DrawCards(const cv: TCanvas);
var
  m, cy, y0: Integer;
  w: Integer;
begin
  cv.Brush.Style := bsSolid;
  for m := 0 to NPLAN - 1 do
    begin
      cy := 60 + m * 118;
      if m = FPlan then
        cv.Brush.Color := RGB(247, 250, 254)
      else
        cv.Brush.Color := RGB(250, 250, 251);
      cv.FillRect(Rect(436, cy, 630, cy + 108));

      cv.Brush.Style := bsClear;
      if m = FPlan then
        begin
          cv.Pen.Color := RGB(78, 126, 186);
          cv.Pen.Width := 2;
          cv.RoundRect(436, cy, 630, cy + 108, 8, 8);
          cv.Pen.Width := 1;
        end;

      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      cv.Font.Color := RGB(46, 50, 58);
      cv.TextOut(446, cy + 8, PlanName(m));
      cv.Font.Style := [];

      cv.Font.Size := 8;
      cv.Font.Color := RGB(120, 124, 132);
      cv.TextOut(446, cy + 28, '送复检 ' + IntToStr(FDet[m]) + ' 件');

      // 漏检
      cv.Font.Size := 9;
      cv.Font.Style := [fsBold];
      if FMiss[m] <= MIS_CAP then cv.Font.Color := RGB(44, 132, 92)
      else cv.Font.Color := RGB(190, 66, 58);
      cv.TextOut(446, cy + 46, '漏 ' + IntToStr(FMiss[m]));
      w := cv.TextWidth('漏 ' + IntToStr(FMiss[m]));

      // 误报
      if FFA[m] <= FA_CAP then cv.Font.Color := RGB(44, 132, 92)
      else cv.Font.Color := RGB(190, 66, 58);
      cv.TextOut(446 + w + 18, cy + 46, '误报 ' + IntToStr(FFA[m]));
      cv.Font.Style := [];

      // 判据条
      cv.Brush.Style := bsSolid;
      cv.Brush.Color := RGB(232, 235, 240);
      cv.FillRect(Rect(446, cy + 66, 620, cy + 74));
      w := Round(FFA[m] * 174 / 70);
      if w > 174 then w := 174;
      if FFA[m] <= FA_CAP then cv.Brush.Color := RGB(122, 186, 148)
      else cv.Brush.Color := RGB(206, 140, 132);
      cv.FillRect(Rect(446, cy + 66, 446 + w, cy + 74));
      cv.Brush.Style := bsClear;

      cv.Pen.Color := RGB(96, 100, 108);
      cv.MoveTo(446 + Round(FA_CAP * 174 / 70), cy + 62);
      cv.LineTo(446 + Round(FA_CAP * 174 / 70), cy + 78);

      cv.Font.Size := 8;
      if (FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP) then
        begin
          cv.Font.Color := RGB(44, 132, 92);
          cv.TextOut(446, cy + 84, '判定：通过');
        end
      else
        begin
          cv.Font.Color := RGB(190, 66, 58);
          if FMiss[m] > MIS_CAP then
            cv.TextOut(446, cy + 84, '判定：漏检超标')
          else
            cv.TextOut(446, cy + 84, '判定：误报超标（复检工位顶不住）');
        end;
    end;
end;

procedure TLayaEulerForm.DrawFooter(const cv: TCanvas);
begin
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := RGB(226, 230, 236);
  cv.FillRect(Rect(10, 432, PW - 10, 433));
  cv.Brush.Style := bsClear;

  cv.Font.Size := 8;
  cv.Font.Style := [fsBold];
  cv.Font.Color := RGB(70, 74, 82);
  cv.TextOut(10, 440, '为什么两票制刚好：');

  cv.Font.Size := 8;
  cv.Font.Style := [];
  cv.Font.Color := RGB(90, 94, 102);
  cv.TextOut(10, 456, '三台都报的 87 件，全是真缺陷（三交区那块紫色）；只有单台报的 37 件，一件真的都没有。');
  cv.TextOut(10, 470, '所以"三台都报"一定真，"单台报"多半假；要求两台都报，正好把单台的误报全砍掉，又保住了二交区那 9 件真的。');

  cv.Font.Size := 7;
  cv.Font.Color := RGB(150, 154, 162);
  cv.TextOut(10, 490, '注意：单台报警的 37 件里也有 1 件真的（超声独报的夹渣很浅）—— 所以不能对单台报警一律不查，要降级抽检。');
  cv.TextOut(10, 504, '读法：圆面积 ∝ 该台报警件数；区域块的颜色深浅 = 落在几台机器的交集里；块内数字 = 该区域件数。');
  cv.TextOut(10, 518, '误报的代价是复检工时，漏检的代价是客诉；这两条曲线在这里正好交叉在"两票"上。');
end;

procedure TLayaEulerForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d 件', [FDet[FPlan]]);
  lblV2.Caption := Format('%d 件', [FMiss[FPlan]]);
  lblV3.Caption := Format('%d 件', [FFA[FPlan]]);
  if (FMiss[FPlan] <= MIS_CAP) and (FFA[FPlan] <= FA_CAP) then
    lblV4.Caption := ShortName(FPlan) + '（通过）'
  else if FMiss[FPlan] > MIS_CAP then
    lblV4.Caption := ShortName(FPlan) + '（漏检超标）'
  else
    lblV4.Caption := ShortName(FPlan) + '（误报超标）';
end;

procedure TLayaEulerForm.SaveStatsCsv;
var
  sl: TStringList;
  m: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('region,count,true_defect');
    sl.Add(Format('X_only,%d,0', [N_XONLY]));
    sl.Add(Format('U_only,%d,0', [N_UONLY]));
    sl.Add(Format('V_only,%d,1', [N_VONLY]));
    sl.Add(Format('X_and_U,%d,%d', [N_XU, T_XU]));
    sl.Add(Format('X_and_V,%d,%d', [N_XV, T_XV]));
    sl.Add(Format('U_and_V,%d,%d', [N_UV, T_UV]));
    sl.Add(Format('all_three,%d,%d', [N_ALL, T_ALL]));
    sl.Add('');
    sl.Add('plan,sent_to_review,missed,false_alarm,pass');
    for m := 0 to NPLAN - 1 do
      sl.Add(Format('%d,%d,%d,%d,%d',
        [m + 1, FDet[m], FMiss[m], FFA[m],
         Ord((FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP))]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaEulerForm.TimerTick(Sender: TObject);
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
        LogLine(Format('selftest  : X 光 %d / 超声 %d / 视觉 %d，并集 %d，真缺陷 %d',
          [N_X, N_U, N_V, N_UNION, N_TRUE]));
        LogLine(Format('selftest  : 区域 三交 %d / XU %d / XV %d / UV %d / 单台 %d',
          [N_ALL, N_XU, N_XV, N_UV, N_XONLY + N_UONLY + N_VONLY]));
        for m := 0 to NPLAN - 1 do
          LogLine(Format('selftest  : %s → 送检 %d / 漏 %d / 误报 %d / 判定 %d',
            [ShortName(m), FDet[m], FMiss[m], FFA[m],
             Ord((FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP))]));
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

procedure TLayaEulerForm.AttachService;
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

procedure TLayaEulerForm.AttachWork;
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

procedure TLayaEulerForm.AttachDone;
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

procedure TLayaEulerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaEulerForm.btnAdviceClick(Sender: TObject);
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
    'A casting line runs three non destructive testing stations in parallel: X ray for porosity, ' +
    'ultrasonic for slag inclusions, and machine vision for short fills. Each station raises its own alarms and ' +
    'every alarm goes to manual review, which floods the review station. Destructive sampling shows the true ' +
    'defect population is ninety six pieces, while the three stations together raised one hundred and sixty ' +
    'alarms. X ray raised one hundred and forty two, ultrasonic one hundred and eighteen, vision one hundred and ' +
    'ten. Eighty seven pieces were flagged by all three stations and every one of those is a real defect. ' +
    'Pieces flagged by only one station, thirty seven in total, are almost all false alarms, with only one real ' +
    'defect among them. Nine real defects sit in the two station overlaps. Sending only vision alarms to review ' +
    'misses six real defects. Sending the union of all three misses none but floods review with sixty four false ' +
    'alarms. A two vote rule, requiring any two stations to agree, misses none and cuts false alarms to twenty ' +
    'seven. ' +
    'Question: which review rule should be used?';

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'act', 'Pick the review rule.');
  LayaChoiceOption(FQuestions.O['act'], 'vision',
    'Only send vision station alarms to manual review');
  LayaChoiceOption(FQuestions.O['act'], 'union',
    'Send the union of all three stations to manual review');
  LayaChoiceOption(FQuestions.O['act'], 'two',
    'Require any two stations to agree before review');

  LogLine(Format('advice    : 本机 %s → 漏 %d / 误报 %d', [FKey, FMiss[FPlan], FFA[FPlan]]));
  lblAdvice.Caption := '（laya 正在判复检规则…）';
  TLayaBusy.Show(Self, '正在判复检规则…', '三台检测机 × 160 件报警');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaEulerForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaEulerForm.AdviceDone;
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
  if key = 'vision' then mi := 0
  else if key = 'union' then mi := 1;

  if mi = FPlan then
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 和本机一致', [ShortName(mi), p * 100])
  else
    lblAdvice.Caption := Format('laya：%s（%.0f%%）— 本机主张 %s，按规则以本机为准',
      [ShortName(mi), p * 100, ShortName(FPlan)]);
end;

procedure TLayaEulerForm.btnPlanClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ApplyPlan((FPlan + 1) mod NPLAN);
  Render;
  UpdateKpi;
  LogLine('plan      : ' + ShortName(FPlan));
end;

procedure TLayaEulerForm.FormCreate(Sender: TObject);
var
  m: Integer;
begin
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '') + '.log');
  FStartTick := GetTickCount;
  FLayaPick := '';
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FWalk := 0; FWalkT := 0;
  if FindCmdLineSwitch('walk', ['-', '/'], True) then FWalk := 1;
  FKey := 'two';
  FPlan := 0;

  Caption := '三台检测机都报警的，才是真缺陷（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  ComputePlans;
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
    LogLine(Format('start     : %s → 送检 %d / 漏 %d / 误报 %d / 判定 %d',
      [ShortName(m), FDet[m], FMiss[m], FFA[m],
       Ord((FMiss[m] <= MIS_CAP) and (FFA[m] <= FA_CAP))]));
  ApplyPlan(0);
  Render;
  UpdateKpi;

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaEulerForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaEulerForm.FormDestroy(Sender: TObject);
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

procedure TLayaEulerForm.BuildUi;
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
      Caption := '三台检测机都报警的，才是真缺陷';
      Font.Size := 15; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;

  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 31; Width := 706; Height := 52; AutoSize := False;
      WordWrap := True; Font.Size := 9; Font.Color := $00505050;
      Caption :=
        '用途：铸件线上三台无损检测机（X 光查气孔、超声查夹渣、视觉查缺料）各报各的，160 件报警全送人工复检，' +
        '复检工位被淹。破坏性抽检显示真缺陷只有 96 件。欧拉图把三个报警集合叠起来：三台都报的 87 件全是真缺陷，' +
        '只有单台报的 37 件几乎没有真的。要求两台都报才送复检，复检量从 160 降到 123、漏检还是 0。';
    end;

  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 98; Width := 706; Height := 18; AutoSize := False;
      Font.Size := 9; Font.Color := $006C6C6C;
      Caption := '操作：①【连接服务】 ②【让 laya 判】该用哪条复检规则 ③【换方案】看单机 / 并集 / 两票制的漏检与误报';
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
      Caption := '欧拉图：三台检测机的报警集合，色块越深 = 落在越多台的交集里';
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
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '送复检'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 18; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 110; Top := 8; Caption := '漏检'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 110; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 200; Top := 8; Caption := '误报'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 200; Top := 30; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 76; Caption := '当前规则'; Font.Size := 9; Font.Color := $00808080; end;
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
      Caption := '让 laya 判：哪条规则'; OnClick := btnAdviceClick;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 238; Width := 280; Height := 92;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00303030; Caption := '（还没让 laya 判）';
    end;

  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 338; Width := 280; Height := 260;
      AutoSize := False; WordWrap := True;
      Font.Size := 9; Font.Color := $00707070;
      Caption :=
        '这张图怎么读：' + sLineBreak +
        '· 三个圆 = 三台检测机报的警；' + sLineBreak +
        '· 圆面积按报警件数定，不是随便画；' + sLineBreak +
        '· 色块越深 = 落在越多台的交集里；' + sLineBreak +
        '· 三交区那块紫色 87 件，件件是真缺陷；' + sLineBreak +
        '· 单台独有的浅色块 37 件，几乎没有真的；' + sLineBreak +
        '· 两票制就是把"单台独有"整块扔掉。';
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

procedure TLayaEulerForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 120 - 146;
  pnlRight.Left := ClientWidth - 324;
  pnlRight.Height := ClientHeight - 120 - 146 - 2;
  lblRule.Height := pnlRight.Height - 342;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaEulerForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

end.
