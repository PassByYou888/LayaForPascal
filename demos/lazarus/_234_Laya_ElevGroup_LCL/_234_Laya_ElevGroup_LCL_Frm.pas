unit _234_Laya_ElevGroup_LCL_Frm;
// ============================================================================
//  _234_Laya_ElevGroup - office tower lift group control, 3 cars / 18 floors,
//  morning up-peak (Lazarus/LCL port of the Delphi VCL demo).
//
//  Why this demo exists: the lobby queue every morning, and nobody can say what
//  a dispatch rule change actually buys. This runs a one-second-step elevator
//  state machine for one hour of Poisson-ish arrivals, compares three dispatch
//  rules (nearest car / longest wait / fixed zoning), and puts the waiting-time
//  histogram next to the floor-versus-time trace of every car.
//
//  Port notes:
//    * the arrival generator keeps the original 32-bit LCG and the same
//      corner-cutting (per-passenger uniform slot + jitter), so the passenger
//      list is bit-identical to the VCL run;
//    * the FSM is copied operation by operation: 1/1.44 floor per second, six
//      seconds dwell per stop, one extra second per alighting passenger, a
//      capacity of 21, and the same quantisation of the trace (one sample every
//      two seconds);
//    * Generics.Collections is replaced by a small integer list so the queue
//      semantics (append, delete by index, index of) are visible in one place;
//    * UI is a .lfm form; the board is a TBitmap blitted into a TImage.
//
//  Files next to the exe (relative names only):
//      _234_Laya_ElevGroup_LCL_service.json / _run.log / _stats.csv / _screen.png
//
//  Command line: -selftest   run all three rules, snapshot with "nearest", exit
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
  NFLOOR = 18;
  NE = 3;
  SIM_SEC = 3600;
  SPEED: Double = 1 / 1.44;   // floors per second: 3.6 m floor at 2.5 m/s
  DWELL = 6;                  // seconds stopped at a floor
  BOARD_T: Double = 0.9;      // seconds per boarding passenger
  LIFT_CAP = 21;              // passengers per car
  NSAMP = 1800;               // trace samples, one every two seconds
  VIEW_SAMP = 450;            // only the first 15 minutes are drawn

  PH_IDLE = 0;
  PH_LOAD = 1;
  PH_UP = 2;
  PH_DOWN = 3;

type
  // Minimal ordered integer list: the queues only need append, delete by
  // index and index-of, and keeping it here makes the order explicit.
  TIntList = class
  private
    FItems: array of Integer;
    FCount: Integer;
    function GetItem(i: Integer): Integer;
    procedure SetItem(i: Integer; const v: Integer);
  public
    procedure Clear;
    procedure Add(const v: Integer);
    function IndexOf(const v: Integer): Integer;
    procedure Delete(i: Integer);
    property Count: Integer read FCount;
    property Items[i: Integer]: Integer read GetItem write SetItem; default;
  end;

  TLayaElevForm = class(TForm)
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
    lblCap5: TLabel;
    lblV5: TLabel;
    btnNear: TButton;
    btnLwt: TButton;
    btnZone: TButton;
    btnLess: TButton;
    btnMore: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnRuleClick(Sender: TObject);
    procedure btnLessClick(Sender: TObject);
    procedure btnMoreClick(Sender: TObject);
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

    FArrRate: Integer;               // passengers per minute
    FRule: Integer;                  // 0 nearest, 1 longest wait, 2 zoning
    FSel: Integer;                   // selected car, -1 none
    FLayaPick: string;
    FTopProb: Double;

    FPaxT, FPaxF, FPaxLift: array of Integer;
    FPaxWait, FPaxRide: array of Double;
    FPaxBoard, FPaxAlight: array of Double;
    FPaxDone: array of Boolean;

    FPos: array[0..NE - 1] of Double;
    FPhase, FTimerL: array[0..NE - 1] of Integer;
    FQ, FOnb, FStops: array[0..NE - 1] of TIntList;
    FCarried: array[0..NE - 1] of Integer;
    FTraj: array[0..NE - 1, 0..NSAMP - 1] of Byte;

    FMeanWait, FP90, FMeanRide, FBoarded, FStranded: Double;
    FColLift: array[0..NE - 1] of TColor;

    procedure LayoutAll;
    procedure Simulate;
    procedure Render;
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
    function  RuleName: string;
    function  RuleKey: string;
    function  VerdictText: string;
    function  EstLobby(L: Integer): Double;
    function  PickLift(f: Integer): Integer;
    procedure RebuildStops(L: Integer);
  end;

var
  LayaElevForm: TLayaElevForm;

implementation

{$R *.lfm}

const
  CL_INK = TColor($002B2B2B);
  CL_MUTE = TColor($00808080);
  CL_ACC = TColor($00A06030);
  CL_GOOD = TColor($00407A3C);
  CL_BAD = TColor($002020C0);

{ ------------------------------------------------------------- int list --- }

function TIntList.GetItem(i: Integer): Integer;
begin
  Result := FItems[i];
end;

procedure TIntList.SetItem(i: Integer; const v: Integer);
begin
  FItems[i] := v;
end;

procedure TIntList.Clear;
begin
  FCount := 0;
end;

procedure TIntList.Add(const v: Integer);
begin
  if FCount >= Length(FItems) then
    SetLength(FItems, FCount + 16 + FCount div 4);
  FItems[FCount] := v;
  Inc(FCount);
end;

function TIntList.IndexOf(const v: Integer): Integer;
var
  i: Integer;
begin
  for i := 0 to FCount - 1 do
    if FItems[i] = v then
      begin
        Result := i;
        Exit;
      end;
  Result := -1;
end;

procedure TIntList.Delete(i: Integer);
var
  k: Integer;
begin
  if (i < 0) or (i >= FCount) then Exit;
  for k := i to FCount - 2 do
    FItems[k] := FItems[k + 1];
  Dec(FCount);
end;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top);
  c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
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
  best := 0;
  bv := 1E9;
  for L := 0 to NE - 1 do
    begin
      if FRule = 0 then v := EstLobby(L)
      else v := FQ[L].Count * 1.0 + (FPos[L] - 1) * 0.15;
      if v < bv then
        begin
          bv := v;
          best := L;
        end;
    end;
  Result := best;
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
  // Insertion sort: an up run only stops in ascending floor order.
  for i := 1 to FStops[L].Count - 1 do
    begin
      tmp := FStops[L][i];
      j := i - 1;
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
  n, i, L, p, t, f, k, got, wcount: Integer;
  rnd: Cardinal;
  waits: array of Double;
  sumW, sumR, r, jitter, step, wmin: Double;
  alightCnt: Integer;
begin
  // Passenger generation: one uniform slot per passenger plus jitter, so the
  // list comes out already ordered in time.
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
      // Skewed destination: more short trips than long ones.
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

  k := 0;   // next passenger still waiting to be queued
  for t := 0 to SIM_SEC - 1 do
    begin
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
                  FPhase[L] := PH_DOWN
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

  // ---- statistics ----
  SetLength(waits, n);
  wcount := 0;
  sumW := 0; sumR := 0; got := 0; FStranded := 0;
  for i := 0 to n - 1 do
    begin
      if FPaxDone[i] and (FPaxBoard[i] >= 0) then
        begin
          FPaxWait[i] := FPaxBoard[i] - FPaxT[i];
          FPaxRide[i] := FPaxAlight[i] - FPaxBoard[i];
          sumW := sumW + FPaxWait[i];
          sumR := sumR + FPaxRide[i];
          waits[wcount] := FPaxWait[i];
          Inc(wcount);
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
  // Ascending insertion sort on the waiting times, then the 90th percentile
  // sample exactly as the original picked it.
  for i := 1 to wcount - 1 do
    begin
      wmin := waits[i];
      k := i - 1;
      while (k >= 0) and (waits[k] > wmin) do
        begin
          waits[k + 1] := waits[k];
          Dec(k);
        end;
      waits[k + 1] := wmin;
    end;
  if wcount > 0 then FP90 := waits[Min(wcount - 1, Round(wcount * 0.9))]
  else FP90 := 999;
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

{ ------------------------------------------------------------------- draw --- }

procedure TLayaElevForm.Render;
var
  c: TCanvas;
  i, L, x, y, y1, x0, x1, bx, bw, hmax, cnt: Integer;
  s, v: Double;
  r: TRect;
  txt: string;
  y0: Integer;
  bins: array[0..4] of Integer;
begin
  if FChart = nil then Exit;
  c := FChart.Canvas;
  c.Brush.Color := clWhite;
  c.FillRect(Rect(0, 0, PW, PH));
  c.Font.Name := 'Microsoft YaHei UI';
  c.Font.Size := 9;
  c.Font.Color := CL_INK;

  c.Font.Size := 12;
  c.Font.Style := [fsBold];
  c.TextOut(16, 8, '电梯群控 —— 3 部梯 / 18 层 / 早高峰 8:00–9:00');
  c.Font.Size := 8;
  c.Font.Style := [];
  c.Font.Color := TColor($00606060);
  c.TextOut(16, 30, Format('客流 %d 人/分钟，共 %d 人；每站停 %d s，层间 1.44 s，每梯载 %d 人',
    [FArrRate, Round(FArrRate * 60), DWELL, LIFT_CAP]));

  // Floor-versus-time frame
  x0 := 64; x1 := 600; y0 := 76; y1 := 286;
  c.Brush.Style := bsClear;
  c.Pen.Color := TColor($00DCDCDC);
  for i := 1 to NFLOOR do
    begin
      if (i = 1) or (i mod 3 = 0) or (i = NFLOOR) then
        begin
          y := y1 - Round((i - 1) / (NFLOOR - 1) * (y1 - y0));
          if i > 1 then
            begin
              c.MoveTo(x0, y);
              c.LineTo(x1, y);
            end;
          c.Font.Color := CL_MUTE;
          c.TextOut(40, y - 7, IntToStr(i));
        end;
    end;
  for i := 0 to 3 do
    begin
      x := x0 + Round(i / 3 * (x1 - x0));
      c.MoveTo(x, y0);
      c.LineTo(x, y1);
      c.TextOut(x - 12, y1 + 4, IntToStr(i * 5) + ' min');
    end;
  FramePx(c, Rect(x0, y0, x1, y1), TColor($00C8C8C8), 1);

  // One trace per car, first 15 minutes only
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
  c.Font.Color := TColor($00404040);
  for L := 0 to NE - 1 do
    begin
      c.Brush.Color := FColLift[L];
      c.FillRect(Rect(x0 + 4 + L * 120, y1 + 18, x0 + 16 + L * 120, y1 + 26));
      c.Brush.Style := bsClear;
      c.TextOut(x0 + 20 + L * 120, y1 + 15, Format('%d号 %d人', [L + 1, FCarried[L]]));
    end;

  // Waiting-time histogram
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

  c.Font.Size := 10;
  c.Font.Style := [fsBold];
  c.TextOut(16, 330, '候梯时长分布（秒）');
  c.Font.Size := 8;
  c.Font.Style := [];
  bx := 76; bw := 78;
  for i := 0 to 4 do
    begin
      cnt := bins[i];
      y := 434 - Round(cnt / hmax * 56);
      c.Brush.Color := TColor($00E8E4DA);
      if i >= 3 then c.Brush.Color := TColor($00643CDC);   // reddish, BGR order
      c.FillRect(Rect(bx + i * (bw + 24), y, bx + i * (bw + 24) + bw, 434));
      c.Brush.Style := bsClear;
      c.Font.Color := TColor($00404040);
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
  c.Pen.Color := TColor($00A0A0A0);
  c.MoveTo(64, 434);
  c.LineTo(620, 434);

  // Verdict box
  r := Rect(16, 458, 620, 552);
  c.Brush.Color := TColor($00F2F5F8);
  c.FillRect(r);
  FramePx(c, r, TColor($00D0D6DC), 1);
  c.Brush.Style := bsClear;
  c.Font.Size := 10;
  c.Font.Style := [fsBold];
  c.Font.Color := CL_INK;
  c.TextOut(26, 464, VerdictText);
  c.Font.Size := 8;
  c.Font.Style := [];
  c.Font.Color := TColor($00484848);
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
  if FP90 > 60 then lblV2.Font.Color := CL_BAD
  else lblV2.Font.Color := CL_GOOD;
end;

{ ------------------------------------------------------------- interaction --- }

procedure TLayaElevForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  L, idx, best: Integer;
  f, bd: Double;
begin
  if Button <> mbLeft then Exit;
  if (X < 64) or (X > 600) or (Y < 76) or (Y > 286) then Exit;
  // Only the first 15 minutes are drawn; hits must land in that window.
  idx := Round((X - 64) / (600 - 64) * (VIEW_SAMP - 1));
  if idx < 0 then idx := 0;
  if idx > VIEW_SAMP - 1 then idx := VIEW_SAMP - 1;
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
  Render;
  UpdateKpi;
end;

procedure TLayaElevForm.btnRuleClick(Sender: TObject);
var
  ruleTag: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  ruleTag := (Sender as TButton).Tag;
  FRule := ruleTag;
  FSel := -1;
  Simulate;
  Render;
  UpdateKpi;
  LogLine(Format('rule       : %s → 平均 %.1f s，P90 %.0f s，运 %d 人',
    [RuleName, FMeanWait, FP90, Round(FBoarded)]));
  SaveStatsCsv;
end;

procedure TLayaElevForm.btnLessClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FArrRate := Max(6, FArrRate - 4);
  Simulate;
  Render;
  UpdateKpi;
  LogLine(Format('flow       : %d 人/分钟 → 平均 %.1f s，P90 %.0f s', [FArrRate, FMeanWait, FP90]));
  SaveStatsCsv;
end;

procedure TLayaElevForm.btnMoreClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  FArrRate := Min(48, FArrRate + 4);
  Simulate;
  Render;
  UpdateKpi;
  LogLine(Format('flow       : %d 人/分钟 → 平均 %.1f s，P90 %.0f s', [FArrRate, FMeanWait, FP90]));
  SaveStatsCsv;
end;

{ ---------------------------------------------------------------- service --- }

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
  FRunner.Start(@AttachWork, @AttachDone);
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
    'longest-wait levels the queue when P90 runs away; zone is the fix when the top floors dominate.');
  LayaChoiceOption(FQuestions.O['rule'], 'near', 'Nearest car');
  LayaChoiceOption(FQuestions.O['rule'], 'lwt', 'Longest wait first');
  LayaChoiceOption(FQuestions.O['rule'], 'zone', 'Fixed zoning');

  LogLine(Format('advice     : 本机 %s（平均 %.1f s，P90 %.0f s）', [RuleKey, FMeanWait, FP90]));
  lblAdvice.Caption := '（laya 正在看这队人…）';
  TLayaBusy.Show(Self, '正在判规则…', '模型看候梯分布，本机跑仿真');
  FRunner.Start(@AdviceWork, @AdviceDone);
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
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + RuleKey + LineEnding + '一致 → 就按这套派梯。'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机：' + RuleKey + LineEnding + '不一致 → 以本机仿真的 P90 为准。';
end;

{ ------------------------------------------------------------------ files --- }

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
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
    FLog.Write_('stats.csv  : ' + FBaseName + '_stats.csv');
  finally
    sl.Free;
  end;
end;

procedure TLayaElevForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

procedure TLayaElevForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaElevForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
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
        FRule := 0; Simulate;
        Render;
        UpdateKpi;
        SaveStatsCsv;
        Update;
        Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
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

{ -------------------------------------------------------------------- form --- }

procedure TLayaElevForm.FormCreate(Sender: TObject);
var
  L: Integer;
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
  FLayaPick := ''; FTopProb := 0;
  FArrRate := 12; FRule := 0; FSel := -1;
  FSelfTest := FindCmdLineSwitch('selftest');

  FColLift[0] := RGBToColor(52, 110, 190);
  FColLift[1] := RGBToColor(206, 126, 42);
  FColLift[2] := RGBToColor(58, 150, 96);

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  for L := 0 to NE - 1 do
    begin
      FQ[L] := TIntList.Create;
      FOnb[L] := TIntList.Create;
      FStops[L] := TIntList.Create;
    end;

  Simulate;

  LayoutAll;
  Render;
  UpdateKpi;

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FClient := nil;
  FManager := nil;
  FState := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : %s，%d 人/分钟 → 平均 %.1f s，P90 %.0f s，运 %d 人',
    [RuleName, FArrRate, FMeanWait, FP90, Round(FBoarded)]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaElevForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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

procedure TLayaElevForm.FormDestroy(Sender: TObject);
var
  L: Integer;
begin
  for L := 0 to NE - 1 do
    begin
      FreeAndNil(FQ[L]);
      FreeAndNil(FOnb[L]);
      FreeAndNil(FStops[L]);
    end;
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FState);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FChart);
  FreeAndNil(FLog);
end;

procedure TLayaElevForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := pnlStage.Height;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaElevForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
