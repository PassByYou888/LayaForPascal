unit Laya_ElevGroup_Frm;
// ============================================================================
//  _234_Laya_ElevGroup - 写字楼电梯群控：早高峰 3 部梯 / 18 层
//
//  行业痛点：早高峰大堂排队，物业只会"再加一部梯"或"改分区"，改完到底快了多少
//  没人算过；开发商交楼前要回答"3 部梯够不够、P90 候梯多久"。
//
//  这台做三件事：
//    1. 用 1 秒步进的电梯状态机跑 1 小时早高峰（泊松到达 + 上行客流）；
//    2. 三种派梯规则（就近 / 最长等待 / 分区固定）逐秒对比；
//    3. 候梯时长分布 + 每部梯的楼层-时间轨迹，P90 一超 60 s 就红字警告。
//
//  laya 只在"该用哪种派梯规则"上给倾向；所有时长由本机仿真算。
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
  NFLOOR = 18;
  NE = 3;
  SIM_SEC = 3600;
  SPEED = 1 / 1.44;          // 层/秒：层高 3.6 m、2.5 m/s
  DWELL = 6;                 // 每站停靠秒
  BOARD_T = 0.9;             // 每人上车秒
  LIFT_CAP = 21;             // 每梯容量
  NSAMP = 1800;              // 轨迹采样（每 2 s 一个点）
  VIEW_SAMP = 450;           // 只画前 15 分钟（一整小时挤在 500 px 里分不清节奏）

  PH_IDLE = 0;
  PH_LOAD = 1;
  PH_UP = 2;
  PH_DOWN = 3;

type
  TLayaElevForm = class(TForm)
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
    FBaseName: string;
    FChart: TBitmap;

    FArrRate: Integer;               // 人/分钟
    FRule: Integer;                  // 0 就近 1 最长等待 2 分区
    FSel: Integer;                   // 选中的梯 -1 无
    FLayaPick: string;
    FTopProb: Double;

    FPaxT, FPaxF, FPaxLift: array of Integer;
    FPaxWait, FPaxRide: array of Double;
    FPaxBoard, FPaxAlight: array of Double;
    FPaxDone: array of Boolean;

    FPos: array[0..NE - 1] of Double;
    FPhase, FTimerL: array[0..NE - 1] of Integer;
    FQ, FOnb, FStops: array[0..NE - 1] of TList<Integer>;
    FCarried: array[0..NE - 1] of Integer;
    FTraj: array[0..NE - 1, 0..NSAMP - 1] of Byte;

    FMeanWait, FP90, FMeanRide, FBoarded, FStranded: Double;
    FColLift: array[0..NE - 1] of TColor;

    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnNear, btnLwt, btnZone, btnLess, btnMore, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;

    procedure BuildUi;
    procedure LayoutAll;
    procedure Simulate;
    procedure Render;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure LogLine(const S: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    function  RuleName: string;
    function  RuleKey: string;
    function  VerdictText: string;
    function  EstLobby(L: Integer): Double;
    function  PickLift(f: Integer): Integer;
    procedure DoBoard(L: Integer; p: Integer);
    procedure RebuildStops(L: Integer);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnRuleClick(Sender: TObject);
    procedure btnLessClick(Sender: TObject);
    procedure btnMoreClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
  end;

var
  LayaElevForm: TLayaElevForm;

implementation

{$R *.dfm}

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function TLayaElevForm.RuleName: string;
begin
  case FRule of
    0: Result := '就近派梯';
    1: Result := '最长等待';
  else Result := '分区固定';
  end;
end;

function TLayaElevForm.RuleKey: string;
begin
  case FRule of
    0: Result := 'near';
    1: Result := 'lwt';
  else Result := 'zone';
  end;
end;

function TLayaElevForm.EstLobby(L: Integer): Double;
begin
  Result := (FPos[L] - 1) * 1.44 + FStops[L].Count * DWELL;
  if FPhase[L] = PH_UP then Result := Result + (NFLOOR - FPos[L]) * 1.44;
end;

function TLayaElevForm.PickLift(f: Integer): Integer;
var
  L, best: Integer;
  v, bv: Double;
begin
  if FRule = 2 then
    begin
      if f <= 6 then Result := 0
      else if f <= 12 then Result := 1
      else Result := 2;
      Exit;
    end;
  best := 0; bv := 1E9;
  for L := 0 to NE - 1 do
    begin
      if FRule = 0 then v := EstLobby(L)
      else v := FQ[L].Count * 1.0 + (FPos[L] - 1) * 0.15;
      if v < bv then
        begin
          bv := v; best := L;
        end;
    end;
  Result := best;
end;

procedure TLayaElevForm.DoBoard(L: Integer; p: Integer);
begin
  FPaxBoard[p] := FTimerL[L] * 0;   // 占位，真实时间在主循环里写
  FPaxLift[p] := L;
  FOnb[L].Add(p);
  Inc(FCarried[L]);
end;

procedure TLayaElevForm.RebuildStops(L: Integer);
var
  i, j, f, tmp: Integer;
begin
  FStops[L].Clear;
  for i := 0 to FOnb[L].Count - 1 do
    begin
      f := FPaxF[FOnb[L][i]];
      if FStops[L].IndexOf(f) < 0 then FStops[L].Add(f);
    end;
  // 插入排序，上行只按楼层升序停
  for i := 1 to FStops[L].Count - 1 do
    begin
      tmp := FStops[L][i]; j := i - 1;
      while (j >= 0) and (FStops[L][j] > tmp) do
        begin
          FStops[L][j + 1] := FStops[L][j];
          Dec(j);
        end;
      FStops[L][j + 1] := tmp;
    end;
end;

procedure TLayaElevForm.Simulate;
var
  n, i, L, p, t, f, k, got: Integer;
  rnd: Cardinal;
  waits: TList<Double>;
  sumW, sumR, r, jitter, step: Double;
  alightCnt: Integer;
begin
  // ---- 生成客流：按秒均匀铺开 + 抖动（不必排序，天然有序） ----
  n := Round(FArrRate * 60);
  if n < 10 then n := 10;
  SetLength(FPaxT, n); SetLength(FPaxF, n); SetLength(FPaxLift, n);
  SetLength(FPaxWait, n); SetLength(FPaxRide, n);
  SetLength(FPaxBoard, n); SetLength(FPaxAlight, n); SetLength(FPaxDone, n);
  rnd := 20261209;
  step := SIM_SEC / n;
  for i := 0 to n - 1 do
    begin
      rnd := rnd * 1103515245 + 12345;
      jitter := (rnd and $FFFF) / 65535 - 0.5;
      t := Round(i * step + jitter * step * 0.9);
      if t < 0 then t := 0;
      if t > SIM_SEC - 2 then t := SIM_SEC - 2;
      FPaxT[i] := t;
      rnd := rnd * 1103515245 + 12345;
      r := (rnd and $FFFF) / 65535;
      f := 2 + Round(Power(r, 0.72) * 15.999);
      if f < 2 then f := 2;
      if f > NFLOOR then f := NFLOOR;
      FPaxF[i] := f;
      FPaxBoard[i] := -1; FPaxAlight[i] := -1; FPaxWait[i] := -1; FPaxRide[i] := -1;
      FPaxDone[i] := False;
    end;

  for L := 0 to NE - 1 do
    begin
      FQ[L].Clear; FOnb[L].Clear; FStops[L].Clear;
      FPos[L] := 1; FPhase[L] := PH_IDLE; FTimerL[L] := 0; FCarried[L] := 0;
    end;
  FillChar(FTraj, SizeOf(FTraj), 1);

  k := 0;   // 下一位还没入队的乘客
  for t := 0 to SIM_SEC - 1 do
    begin
      // 到达 → 派梯
      while (k < n) and (FPaxT[k] <= t) do
        begin
          L := PickLift(FPaxF[k]);
          FQ[L].Add(k);
          Inc(k);
        end;

      for L := 0 to NE - 1 do
        begin
          case FPhase[L] of
            PH_IDLE:
              begin
                FPos[L] := 1;
                if FQ[L].Count > 0 then
                  begin
                    FPhase[L] := PH_LOAD;
                    FTimerL[L] := 1;
                  end;
              end;
            PH_LOAD:
              begin
                if FTimerL[L] > 0 then Dec(FTimerL[L])
                else if (FQ[L].Count > 0) and (FOnb[L].Count < LIFT_CAP) then
                  begin
                    p := FQ[L][0];
                    FQ[L].Delete(0);
                    FOnb[L].Add(p);
                    FPaxBoard[p] := t;
                    FPaxLift[p] := L;
                    Inc(FCarried[L]);
                    FTimerL[L] := Round(BOARD_T);
                    if FTimerL[L] < 1 then FTimerL[L] := 1;
                  end
                else
                  begin
                    RebuildStops(L);
                    if FStops[L].Count > 0 then
                      begin
                        FPhase[L] := PH_UP;
                        FTimerL[L] := 0;
                      end
                    else FPhase[L] := PH_IDLE;
                  end;
              end;
            PH_UP:
              begin
                if FTimerL[L] > 0 then Dec(FTimerL[L])
                else if FStops[L].Count = 0 then
                  begin
                    FPhase[L] := PH_DOWN;
                  end
                else
                  begin
                    f := FStops[L][0];
                    FPos[L] := FPos[L] + SPEED;
                    if FPos[L] >= f - 0.001 then
                      begin
                        FPos[L] := f;
                        alightCnt := 0;
                        i := FOnb[L].Count - 1;
                        while i >= 0 do
                          begin
                            p := FOnb[L][i];
                            if FPaxF[p] = f then
                              begin
                                FPaxAlight[p] := t;
                                FPaxDone[p] := True;
                                FOnb[L].Delete(i);
                                Inc(alightCnt);
                              end;
                            Dec(i);
                          end;
                        FStops[L].Delete(0);
                        FTimerL[L] := DWELL + alightCnt;
                      end;
                  end;
              end;
            PH_DOWN:
              begin
                FPos[L] := FPos[L] - SPEED;
                if FPos[L] <= 1.0 then
                  begin
                    FPos[L] := 1;
                    FPhase[L] := PH_IDLE;
                  end;
              end;
          end;
        end;

      if (t mod 2) = 0 then
        for L := 0 to NE - 1 do
          begin
            f := Round(FPos[L]);
            if f < 1 then f := 1;
            if f > NFLOOR then f := NFLOOR;
            FTraj[L, t div 2] := f;
          end;
    end;

  // ---- 统计 ----
  waits := TList<Double>.Create;
  try
    sumW := 0; sumR := 0; got := 0; FStranded := 0;
    for i := 0 to n - 1 do
      begin
        if FPaxDone[i] and (FPaxBoard[i] >= 0) then
          begin
            FPaxWait[i] := FPaxBoard[i] - FPaxT[i];
            FPaxRide[i] := FPaxAlight[i] - FPaxBoard[i];
            sumW := sumW + FPaxWait[i];
            sumR := sumR + FPaxRide[i];
            waits.Add(FPaxWait[i]);
            Inc(got);
          end
        else
          FStranded := FStranded + 1;
      end;
    FBoarded := got;
    if got > 0 then
      begin
        FMeanWait := sumW / got;
        FMeanRide := sumR / got;
      end
    else
      begin
        FMeanWait := 999; FMeanRide := 0;
      end;
    waits.Sort;
    if waits.Count > 0 then FP90 := waits[Min(waits.Count - 1, Round(waits.Count * 0.9))]
    else FP90 := 999;
  finally
    waits.Free;
  end;
end;

function TLayaElevForm.VerdictText: string;
begin
  if FP90 <= 40 then
    Result := Format('P90 %.0f s → 这套派梯够用，早高峰排不上长队', [FP90])
  else if FP90 <= 60 then
    Result := Format('P90 %.0f s → 勉强够（行业常拿 60 s 当线），还能再挤一点', [FP90])
  else if FP90 <= 90 then
    Result := Format('P90 %.0f s → 顶不住，先换派梯规则，再谈加梯或分区', [FP90])
  else
    Result := Format('P90 %.0f s → 明显不够，加一部梯或把低区拆出去', [FP90]);
end;

{ ------------------------------------------------------------------ 画 --- }

procedure TLayaElevForm.Render;
var
  c: TCanvas;
  i, L, x, y, y0, y1, x0, x1, bx, bw, hmax, cnt: Integer;
  s, v, xf, yf: Double;
  r: TRect;
  txt: string;
  bins: array[0..4] of Integer;
begin
  c := FChart.Canvas;
  c.Brush.Color := clWhite;
  c.FillRect(Rect(0, 0, PW, PH));
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 9;
  c.Font.Color := $002B2B2B;

  // 标题
  c.Font.Size := 12; c.Font.Style := [fsBold];
  c.TextOut(16, 8, '电梯群控 —— 3 部梯 / 18 层 / 早高峰 8:00–9:00');
  c.Font.Size := 8; c.Font.Style := [];
  c.Font.Color := $00606060;
  c.TextOut(16, 30, Format('客流 %d 人/分钟，共 %d 人；每站停 %d s，层间 1.44 s，每梯载 %d 人',
    [FArrRate, Round(FArrRate * 60), DWELL, LIFT_CAP]));

  // 轨迹框
  x0 := 64; x1 := 600; y0 := 76; y1 := 286;
  c.Brush.Style := bsClear;
  c.Pen.Color := $00DCDCDC;
  for i := 1 to NFLOOR do
    begin
      if (i = 1) or (i mod 3 = 0) or (i = NFLOOR) then
        begin
          y := y1 - Round((i - 1) / (NFLOOR - 1) * (y1 - y0));
          if i > 1 then
            begin
              c.MoveTo(x0, y); c.LineTo(x1, y);
            end;
          c.Font.Color := $00808080;
          c.TextOut(40, y - 7, IntToStr(i));
        end;
    end;
  for i := 0 to 3 do
    begin
      x := x0 + Round(i / 3 * (x1 - x0));
      c.MoveTo(x, y0); c.LineTo(x, y1);
      c.TextOut(x - 12, y1 + 4, IntToStr(i * 5) + ' min');
    end;
  FramePx(c, Rect(x0, y0, x1, y1), $00C8C8C8, 1);

  // 每部梯轨迹（只画前 15 分钟，一整小时挤在 500 px 里看不清节奏）
  for L := 0 to NE - 1 do
    begin
      c.Pen.Color := FColLift[L];
      c.Pen.Width := 2;
      if FSel = L then c.Pen.Width := 4;
      for i := 0 to VIEW_SAMP - 1 do
        begin
          s := i / (VIEW_SAMP - 1);
          x := x0 + Round(s * (x1 - x0));
          y := y1 - Round((FTraj[L, i] - 1) / (NFLOOR - 1) * (y1 - y0));
          if i = 0 then c.MoveTo(x, y) else c.LineTo(x, y);
        end;
      c.Pen.Width := 1;
    end;
  c.Font.Color := $00404040;
  for L := 0 to NE - 1 do
    begin
      c.Brush.Color := FColLift[L];
      c.FillRect(Rect(x0 + 4 + L * 120, y1 + 18, x0 + 16 + L * 120, y1 + 26));
      c.Brush.Style := bsClear;
      c.TextOut(x0 + 20 + L * 120, y1 + 15, Format('%d号 %d人', [L + 1, FCarried[L]]));
    end;

  // 候梯分布
  for i := 0 to 4 do bins[i] := 0;
  hmax := 1;
  for i := 0 to Length(FPaxWait) - 1 do
    if FPaxWait[i] >= 0 then
      begin
        v := FPaxWait[i];
        if v < 20 then Inc(bins[0])
        else if v < 40 then Inc(bins[1])
        else if v < 60 then Inc(bins[2])
        else if v < 90 then Inc(bins[3])
        else Inc(bins[4]);
      end;
  for i := 0 to 4 do if bins[i] > hmax then hmax := bins[i];

  c.Font.Size := 10; c.Font.Style := [fsBold];
  c.TextOut(16, 330, '候梯时长分布（秒）');
  c.Font.Size := 8; c.Font.Style := [];
  bx := 76; bw := 78;
  for i := 0 to 4 do
    begin
      cnt := bins[i];
      y := 434 - Round(cnt / hmax * 56);
      c.Brush.Color := $00E8E4DA;
      if i >= 3 then c.Brush.Color := $00643CDC;   // 偏红的 BGR
      c.FillRect(Rect(bx + i * (bw + 24), y, bx + i * (bw + 24) + bw, 434));
      c.Brush.Style := bsClear;
      c.Font.Color := $00404040;
      c.TextOut(bx + i * (bw + 24) + 22, y - 14, IntToStr(cnt));
      case i of
        0: txt := '<20';
        1: txt := '20-40';
        2: txt := '40-60';
        3: txt := '60-90';
      else txt := '>90';
      end;
      c.TextOut(bx + i * (bw + 24) + 6, 440, txt);
    end;
  c.Pen.Color := $00A0A0A0;
  c.MoveTo(64, 434); c.LineTo(620, 434);

  // 结论框
  r := Rect(16, 458, 620, 552);
  c.Brush.Color := $00F2F5F8;
  c.FillRect(r);
  FramePx(c, r, $00D0D6DC, 1);
  c.Brush.Style := bsClear;
  c.Font.Size := 10; c.Font.Style := [fsBold];
  c.Font.Color := $002B2B2B;
  c.TextOut(26, 464, VerdictText);
  c.Font.Size := 8; c.Font.Style := [];
  c.Font.Color := $00484848;
  c.TextOut(26, 486, Format('规则 %s：平均候梯 %.1f s，P90 %.0f s，平均乘梯 %.1f s，一小时运 %d 人，滞留 %d 人',
    [RuleName, FMeanWait, FP90, FMeanRide, Round(FBoarded), Round(FStranded)]));
  if FSel >= 0 then
    begin
      case FPhase[FSel] of
        0: txt := '待客';
        1: txt := '上客';
        2: txt := '上行';
      else txt := '回程';
      end;
      c.TextOut(26, 504, Format('选中 %d 号梯：载 %d 人，当前在第 %.0f 层，状态 %s',
        [FSel + 1, FCarried[FSel], FPos[FSel], txt]));
    end
  else
    c.TextOut(26, 504, '点轨迹上任意一点，选中那部梯看它的班次；点右侧按钮换派梯规则。');
  c.TextOut(26, 522, '口径：只有上行客流（大堂→楼层），层高 3.6 m、2.5 m/s、每站 6 s、每人上车 0.9 s、载 21 人；');
  c.TextOut(26, 536, '      派梯规则只影响"谁先接客"，电梯本身的速度与停靠时间都一样。');
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaElevForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f s', [FMeanWait]);
  lblV2.Caption := Format('%.0f s', [FP90]);
  lblV3.Caption := Format('%.1f s', [FMeanRide]);
  lblV4.Caption := Format('%d 人', [Round(FBoarded)]);
  lblV5.Caption := RuleName;
  if FP90 > 60 then lblV2.Font.Color := $002020C0
  else lblV2.Font.Color := $00407A3C;
end;

procedure TLayaElevForm.SaveStatsCsv;
var
  sl: TStringList;
  L: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('arrival_per_min|%d', [FArrRate]));
    sl.Add(Format('rule|%s', [RuleName]));
    sl.Add(Format('mean_wait_s|%.2f', [FMeanWait]));
    sl.Add(Format('p90_wait_s|%.1f', [FP90]));
    sl.Add(Format('mean_ride_s|%.2f', [FMeanRide]));
    sl.Add(Format('boarded|%.0f', [FBoarded]));
    sl.Add(Format('stranded|%.0f', [FStranded]));
    for L := 0 to NE - 1 do
      sl.Add(Format('lift_%d_carried|%d', [L + 1, FCarried[L]]));
    sl.Add('local_pick|' + RuleKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaElevForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaElevForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  L, idx, best: Integer;
  f, bd: Double;
begin
  if Button <> mbLeft then Exit;
  if (X < 64) or (X > 600) or (Y < 76) or (Y > 286) then Exit;
  // 画面只画了前 15 分钟（VIEW_SAMP 个采样点），命中也要落在这一段里；
  idx := Round((X - 64) / (600 - 64) * (VIEW_SAMP - 1));
  f := 1 + (286 - Y) / (286 - 76) * (NFLOOR - 1);
  best := -1; bd := 1E9;
  for L := 0 to NE - 1 do
    if Abs(FTraj[L, idx] - f) < bd then
      begin
        bd := Abs(FTraj[L, idx] - f);
        best := L;
      end;
  FSel := best;
  LogLine(Format('pick       : %d 号梯（第 %d 分钟，约 %.0f 层）', [FSel + 1, idx * 2 div 60, f]));
  Render; UpdateKpi;
end;

procedure TLayaElevForm.btnRuleClick(Sender: TObject);
var
  tag: Integer;
begin
  if FRunner.Busy then Exit;
  tag := (Sender as TButton).Tag;
  FRule := tag;
  FSel := -1;
  Simulate; Render; UpdateKpi;
  LogLine(Format('rule       : %s → 平均 %.1f s，P90 %.0f s，运 %d 人',
    [RuleName, FMeanWait, FP90, Round(FBoarded)]));
  SaveStatsCsv;
end;

procedure TLayaElevForm.btnLessClick(Sender: TObject);
begin
  if FRunner.Busy then Exit;
  FArrRate := Max(6, FArrRate - 4);
  Simulate; Render; UpdateKpi;
  LogLine(Format('flow       : %d 人/分钟 → 平均 %.1f s，P90 %.0f s', [FArrRate, FMeanWait, FP90]));
  SaveStatsCsv;
end;

procedure TLayaElevForm.btnMoreClick(Sender: TObject);
begin
  if FRunner.Busy then Exit;
  FArrRate := Min(48, FArrRate + 4);
  Simulate; Render; UpdateKpi;
  LogLine(Format('flow       : %d 人/分钟 → 平均 %.1f s，P90 %.0f s', [FArrRate, FMeanWait, FP90]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaElevForm.AttachService;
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

procedure TLayaElevForm.AttachWork;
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

procedure TLayaElevForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机仿真照跑）';
      LogLine('attach fail');
    end;
end;

procedure TLayaElevForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaElevForm.btnAdviceClick(Sender: TObject);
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
    'An office tower has 18 floors, 3 lifts, 21 persons per lift, 6 seconds dwell per stop, 1.44 seconds per floor. ' +
    'Morning up-peak arrival rate is %d persons per minute (%d persons in one hour). ' +
    'With the %s rule the simulation gives mean wait %.1f seconds, P90 wait %.0f seconds, mean ride %.1f seconds, ' +
    '%d persons carried, %d stranded. Question: which dispatch rule fits this lobby?',
    [FArrRate, Round(FArrRate * 60), RuleName, FMeanWait, FP90, FMeanRide,
     Round(FBoarded), Round(FStranded)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FState);
  FState := LayaStateField('ask', TPascalString(state));
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'rule',
    'Read the wait figures, not the labels. Nearest-car is fine when the lobby queue is short; ' +
    'longest-wait-levels the queue when P90 runs away; zone is the fix when the top floors dominate.');
  LayaChoiceOption(FQuestions.O['rule'], 'near', 'Nearest car');
  LayaChoiceOption(FQuestions.O['rule'], 'lwt', 'Longest wait first');
  LayaChoiceOption(FQuestions.O['rule'], 'zone', 'Fixed zoning');

  LogLine(Format('advice     : 本机 %s（平均 %.1f s，P90 %.0f s）', [RuleKey, FMeanWait, FP90]));
  lblAdvice.Caption := '（laya 正在看这队人…）';
  TLayaBusy.Show(Self, '正在判规则…', '模型看候梯分布，本机跑仿真');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaElevForm.AdviceWork;
begin
  try
    FRes := FClient.Predict(FState, FQuestions, '', LAYA_TIMEOUT_PREDICT_MS);
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaElevForm.AdviceDone;
var
  a: TLayaAnswer;
  key: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := ''; p := 0;
  if FRes.Ok then
    begin
      a := FRes.Answer('rule');
      key := LowerCase(Trim(string(a.Choice)));
      p := a.ProbOf(key);
      FLayaPick := key;
      FTopProb := p;
    end;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, RuleKey]));
  if key = RuleKey then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + RuleKey + sLineBreak + '一致 → 就按这套派梯。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + RuleKey + sLineBreak + '不一致 → 以本机仿真的 P90 为准。';
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaElevForm.BuildUi;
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
      Caption := '电梯群控 · 早高峰派梯仿真';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := $002B2B2B;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 18; Top := 36; Width := 1020; AutoSize := False;
      Caption := '用途：物业答"3 部梯够不够"、开发商答"P90 候梯多久"。把早高峰客流按秒铺进 18 层，' +
        '三种派梯规则各跑一小时，候梯分布和每部梯的运行轨迹摆在一张图上。';
      Font.Size := 9; Font.Color := $00505050; WordWrap := True;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 18; Top := 62; Width := 726; AutoSize := False;
      Caption := '操作路径：① 点【就近派梯 / 最长等待 / 分区固定】换规则 → ② 点【人流 −/+】加压或减流 → ' +
        '③ 点轨迹上任意一点选中那部梯 → ④ 点【连接服务】再点【让 laya 判】';
      Font.Size := 9; Font.Color := $00707070;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 724; Height := 614;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 6; Top := 2;
      Caption := '楼层-时间轨迹 / 候梯分布 / 结论';
      Font.Size := 9; Font.Color := $00808080;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Proportional := False;
      OnMouseDown := BoardMouseDown;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 8; Caption := '平均候梯'; Font.Size := 9; Font.Color := $00808080; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 160; Top := 8; Caption := 'P90 候梯'; Font.Size := 9; Font.Color := $00808080; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 160; Top := 26; Caption := '—'; Font.Size := 20; Font.Style := [fsBold]; Font.Color := $00407A3C; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 74; Caption := '平均乘梯'; Font.Size := 9; Font.Color := $00808080; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 160; Top := 74; Caption := '一小时运力'; Font.Size := 9; Font.Color := $00808080; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 160; Top := 92; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $002B2B2B; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 132; Caption := '当前规则'; Font.Size := 9; Font.Color := $00808080; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do begin Parent := pnlRight; Left := 16; Top := 150; Caption := '就近派梯'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := $00A06030; end;

  btnNear := TButton.Create(Self);
  with btnNear do begin Parent := pnlRight; Left := 16; Top := 186; Width := 132; Height := 28; Caption := '就近派梯'; Tag := 0; OnClick := btnRuleClick; Font.Size := 9; end;
  btnLwt := TButton.Create(Self);
  with btnLwt do begin Parent := pnlRight; Left := 154; Top := 186; Width := 132; Height := 28; Caption := '最长等待'; Tag := 1; OnClick := btnRuleClick; Font.Size := 9; end;
  btnZone := TButton.Create(Self);
  with btnZone do begin Parent := pnlRight; Left := 16; Top := 220; Width := 132; Height := 28; Caption := '分区固定'; Tag := 2; OnClick := btnRuleClick; Font.Size := 9; end;
  btnLess := TButton.Create(Self);
  with btnLess do begin Parent := pnlRight; Left := 154; Top := 220; Width := 62; Height := 28; Caption := '人流 −'; OnClick := btnLessClick; Font.Size := 9; end;
  btnMore := TButton.Create(Self);
  with btnMore do begin Parent := pnlRight; Left := 224; Top := 220; Width := 62; Height := 28; Caption := '人流 +'; OnClick := btnMoreClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 254; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 254; Width := 132; Height := 28; Caption := '让 laya 判'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 290; Width := 282; Height := 70; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给"该用哪种派梯规则"的倾向；候梯时长由本机仿真算）';
      Font.Size := 9; Font.Color := $00808080;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 370; Width := 282; Height := 236; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := $00808080;
      Caption := '口径：' + sLineBreak +
        '18 层，层高 3.6 m，额定 2.5 m/s（1.44 s/层），每站停靠 6 s，每人上车 0.9 s，' +
        '每梯载 21 人，只有上行客流（大堂→目标层），1 秒步进仿真 1 小时。' + sLineBreak + sLineBreak +
        '三种规则：' + sLineBreak +
        '· 就近派梯：算"这部梯回到大堂还要多久"，取最短；' + sLineBreak +
        '· 最长等待：算排队人数 + 距离的合成分，压住最长队；' + sLineBreak +
        '· 分区固定：2–6 层给 1 号、7–12 层给 2 号、13–18 层给 3 号。' + sLineBreak + sLineBreak +
        '判据：P90 候梯 ≤40 s 宽松，40–60 s 行业常见线，>60 s 就要改规则、加梯或拆低区。' + sLineBreak +
        '运力 = 一小时实际送到楼层的人数，滞留 = 到点还没上梯的人。';
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150;
      BevelOuter := bvNone; Color := $00FAFAFA; ParentBackground := False;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Align := alClient; BorderStyle := bsNone;
      Font.Name := 'Consolas'; Font.Size := 9; Color := $00FAFAFA; ReadOnly := True;
      ScrollBars := ssVertical;
    end;

  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlHeader; Left := 760; Top := 70; Width := 280; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 8; Font.Color := $00808080;
    end;
end;

procedure TLayaElevForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaElevForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaElevForm.FormCreate(Sender: TObject);
var
  L: Integer;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);

  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FArrRate := 12; FRule := 0; FSel := -1;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  FColLift[0] := RGB(52, 110, 190);
  FColLift[1] := RGB(206, 126, 42);
  FColLift[2] := RGB(58, 150, 96);

  Caption := '电梯群控 · 早高峰派梯仿真（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := RGB(246, 247, 249);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  for L := 0 to NE - 1 do
    begin
      FQ[L] := TList<Integer>.Create;
      FOnb[L] := TList<Integer>.Create;
      FStops[L] := TList<Integer>.Create;
    end;

  Simulate;
  FLog.Write_('step       : Simulate ok');
  BuildUi;
  FLog.Write_('step       : BuildUi ok');
  Render;
  FLog.Write_('step       : Render ok');
  UpdateKpi;
  FLog.Write_('step       : UpdateKpi ok');
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : %s，%d 人/分钟 → 平均 %.1f s，P90 %.0f s，运 %d 人',
    [RuleName, FArrRate, FMeanWait, FP90, Round(FBoarded)]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaElevForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FRule := 0; Simulate;
        LogLine(Format('selftest   : 就近 → 平均 %.1f s，P90 %.0f s，运 %d 人，滞留 %d 人',
          [FMeanWait, FP90, Round(FBoarded), Round(FStranded)]));
        FRule := 1; Simulate;
        LogLine(Format('selftest   : 最长等待 → 平均 %.1f s，P90 %.0f s', [FMeanWait, FP90]));
        FRule := 2; Simulate;
        LogLine(Format('selftest   : 分区 → 平均 %.1f s，P90 %.0f s', [FMeanWait, FP90]));
        FRule := 0; Simulate; Render; UpdateKpi;
        SaveStatsCsv;
        Update; Application.ProcessMessages; Sleep(120); Update;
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

procedure TLayaElevForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaElevForm.FormDestroy(Sender: TObject);
var
  L: Integer;
begin
  for L := 0 to NE - 1 do
    begin
      FreeAndNil(FQ[L]); FreeAndNil(FOnb[L]); FreeAndNil(FStops[L]);
    end;
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FTimer);
  FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

end.
