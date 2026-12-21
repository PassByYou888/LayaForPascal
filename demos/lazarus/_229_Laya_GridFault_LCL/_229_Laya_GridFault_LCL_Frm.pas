unit _229_Laya_GridFault_LCL_Frm;
// ============================================================================
//  _229_Laya_GridFault - single phase to earth on a 10 kV feeder, three sources
//
//  A distribution dispatcher never gets one clean piece of evidence. The substation
//  say only "this feeder is earthed", the fault terminal units know only which
//  switches saw the fault current, and the tail of the feeder often has no FTU at
//  all, while customer calls arrive with a random delay of up to fifteen minutes.
//  Overcurrent alone leaves the fault somewhere downstream of the last switch that
//  reported; calls alone keep missing the quiet laterals. This demo puts the topology
//  of twelve sections, the switch flags and the call counts on one picture as a
//  posterior, lets you point at a section, then reveals the truth.
//
//  Click path: 【只用 FTU】 shows a smeared posterior, 【只用报修】 drops the quiet
//  laterals, 【融合证据】 narrows it down, click a section to make your call, then
//  【揭晓真相】 to check it.
//
//  Criterion: posterior at or above 60 percent can be dispatched directly; below 60
//  with more than three sections tied, split and test.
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
  NSEC = 12;                  // sections S1 .. S12
  SECX0 = 76; SECW = 44;
  BUSY = 168;                 // busbar y

type
  TLayaGridFaultForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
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
    btnFtu: TButton;
    btnCall: TButton;
    btnFuse: TButton;
    btnReveal: TButton;
    btnConnect: TButton;
    btnAdvice: TButton;
    lblAdvice: TLabel;
    lblRule: TLabel;
    pnlBottom: TPanel;
    mmoLog: TMemo;
    lblService: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnModeFtuClick(Sender: TObject);
    procedure btnModeCallClick(Sender: TObject);
    procedure btnModeFuseClick(Sender: TObject);
    procedure btnRevealClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure ChartMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FPost: array[0..NSEC-1] of Double;
    FPrior: array[0..NSEC-1] of Double;
    FFlag: array[0..NSEC-1] of Boolean;      // FTU reported overcurrent
    FAvail: array[0..NSEC-1] of Boolean;     // FTU online, no flag at the tail
    FCalls: array[0..NSEC-1] of Integer;     // calls per section
    FHouses: array[0..NSEC-1] of Integer;    // customers per section
    FMode: Integer;                          // 0 FTU only, 1 calls only, 2 fusion
    FMAP, FUserPick, FTruth: Integer;
    FReveal: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing: Boolean;
    FSelfTest, FSelfDone, FCaptured, FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick: string;
    FTopProb: Double;
    FStage: string;

    procedure LayoutAll;
    procedure InitEvidence;
    procedure CalcPost;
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
    function ModeName: string;
    function SecX(const i: Integer): Integer;
    function SecAt(const X: Integer): Integer;
    function Ambiguous: Integer;
    function VerdictText: string;
    function LocalKey: string;
    procedure AppException(Sender: TObject; E: Exception);
  end;

var
  LayaGridFaultForm: TLayaGridFaultForm;

implementation

{$R *.lfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;

var
  FLnFact: array[0..16] of Double;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

function MixCol(const c1, c2: TColor; const t: Double): TColor;
var
  r1, g1, b1, r2, g2, b2: Integer;
  k: Double;
begin
  k := Max(0.0, Min(1.0, t));
  r1 := c1 and $FF; g1 := (c1 shr 8) and $FF; b1 := (c1 shr 16) and $FF;
  r2 := c2 and $FF; g2 := (c2 shr 8) and $FF; b2 := (c2 shr 16) and $FF;
  // TColor is $00BBGGRR, build it by hand so the unit needs no colour helper
  Result := TColor(Round(r1 + (r2 - r1) * k) + Round(g1 + (g2 - g1) * k) * 256
    + Round(b1 + (b2 - b1) * k) * 65536);
end;

function LnPois(const c: Integer; lam: Double): Double;
begin
  if lam < 1E-3 then lam := 1E-3;
  if c <= 16 then Result := -lam + c * Ln(lam) - FLnFact[c]
  else Result := -lam + c * Ln(lam) - (c * Ln(c) - c);
end;

{ -------------------------------------------------------------- evidence --- }

procedure TLayaGridFaultForm.InitEvidence;
var
  i: Integer;
begin
  FHouses[0] := 14; FHouses[1] := 10; FHouses[2] := 8;  FHouses[3] := 12;
  FHouses[4] := 6;  FHouses[5] := 9;  FHouses[6] := 7;  FHouses[7] := 5;
  FHouses[8] := 11; FHouses[9] := 6;  FHouses[10] := 4; FHouses[11] := 3;

  // scenario: cable head breakdown in S9, zero based index 8, and the FTUs of
  // S10 to S12 lost communication so the flags stop at S9
  FTruth := 8;
  for i := 0 to NSEC - 1 do
    begin
      FAvail[i] := (i <= 8);
      FFlag[i] := (i <= FTruth);
      FCalls[i] := 0;
      FPrior[i] := FHouses[i] + 2;
    end;
  // calls actually taken in the ten minute window, two of them unrelated questions
  FCalls[1] := 1;
  FCalls[3] := 1;
  FCalls[9] := 2;
  FCalls[10] := 1;
  FUserPick := -1;
  FReveal := False;
end;

procedure TLayaGridFaultForm.CalcPost;
var
  k, i: Integer;
  lw: array[0..NSEC-1] of Double;
  mx, s, lam: Double;
begin
  for k := 0 to NSEC - 1 do
    begin
      lw[k] := Ln(FPrior[k]);
      for i := 0 to NSEC - 1 do
        begin
          if FMode in [0, 2] then
            begin
              if FAvail[i] then
                begin
                  if FFlag[i] = (i <= k) then lw[k] := lw[k] + Ln(0.93)
                  else lw[k] := lw[k] + Ln(0.07);
                end;
            end;
          if FMode in [1, 2] then
            begin
              if i > k then lam := FHouses[i] * 0.16 + 0.28 else lam := 0.25;
              lw[k] := lw[k] + LnPois(FCalls[i], lam);
            end;
        end;
    end;
  mx := lw[0];
  for k := 1 to NSEC - 1 do if lw[k] > mx then mx := lw[k];
  s := 0;
  for k := 0 to NSEC - 1 do
    begin
      FPost[k] := Exp(lw[k] - mx);
      s := s + FPost[k];
    end;
  if s <= 0 then s := 1;
  FMAP := 0;
  for k := 0 to NSEC - 1 do
    begin
      FPost[k] := FPost[k] / s;
      if FPost[k] > FPost[FMAP] then FMAP := k;
    end;
end;

function TLayaGridFaultForm.Ambiguous: Integer;
var
  k: Integer;
begin
  Result := 0;
  for k := 0 to NSEC - 1 do if FPost[k] > 0.10 then Inc(Result);
end;

function TLayaGridFaultForm.ModeName: string;
begin
  case FMode of
    0: Result := '只用 FTU 过流';
    1: Result := '只用用户报修';
  else
    Result := '融合（过流 + 报修）';
  end;
end;

function TLayaGridFaultForm.LocalKey: string;
begin
  if FPost[FMAP] >= 0.60 then Result := 'section_' + IntToStr(FMAP + 1)
  else Result := 'need_more';
end;

function TLayaGridFaultForm.VerdictText: string;
var
  p: Double;
begin
  p := FPost[FMAP];
  if p >= 0.60 then
    Result := Format('判 S%d（后验 %.0f%%）→ 派工单直接去这一段', [(FMAP + 1), p * 100])
  else if Ambiguous > 3 then
    Result := Format('最像 S%d（仅 %.0f%%，%d 段并列）→ 证据不足，先按 S%d–S%d 分段试拉',
      [(FMAP + 1), p * 100, Ambiguous, (FMAP + 1), Min(NSEC, FMAP + 3)])
  else
    Result := Format('最像 S%d（%.0f%%）→ 建议先查这一段，同时遥控分段验证', [(FMAP + 1), p * 100]);
end;

{ -------------------------------------------------------------------- draw --- }

function TLayaGridFaultForm.SecX(const i: Integer): Integer;
begin
  Result := SECX0 + i * SECW;
end;

function TLayaGridFaultForm.SecAt(const X: Integer): Integer;
begin
  Result := (X - SECX0) div SECW;
  if Result < 0 then Result := 0;
  if Result > NSEC - 1 then Result := NSEC - 1;
end;

procedure TLayaGridFaultForm.Render;
var
  i, x0, x1, y, h, n, k, hh: Integer;
  p, mxp: Double;
  s: string;
begin
  if FChart = nil then Exit;
  mxp := 1E-6;
  for k := 0 to NSEC - 1 do if FPost[k] > mxp then mxp := FPost[k];

  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '10 kV 馈线单相接地 —— 12 个区段的三源证据后验');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 24, Format('口径：%s；点在任意区段或下面的概率柱上就是"我判这一段"，再点【揭晓真相】看对不对', [ModeName]));

      // one line diagram
      FramePx(FChart.Canvas, Rect(12, 44, PW - 12, 244), CL_GRID, 1);

      // substation
      Brush.Color := $00E8EDF3;
      FillRect(Rect(22, BUSY - 22, 68, BUSY + 22));
      FramePx(FChart.Canvas, Rect(22, BUSY - 22, 68, BUSY + 22), $0090989F, 1);
      Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_INK;
      TextOut(26, BUSY - 18, '110/10');
      TextOut(26, BUSY - 8, 'kV 站');
      TextOut(26, BUSY + 4, '选线');
      TextOut(26, BUSY + 14, '已动作');

      // section busbars, colour is the posterior
      for i := 0 to NSEC - 1 do
        begin
          x0 := SecX(i);
          x1 := x0 + SECW;
          p := FPost[i] / mxp;
          Pen.Color := MixCol($00C9D2DB, CL_ACC, p);
          Pen.Width := 9;
          MoveTo(x0, BUSY); LineTo(x1, BUSY);
          Pen.Width := 1;

          // the switch, grey when the FTU is offline and there is no flag
          if FAvail[i] then
            begin
              Brush.Color := clWhite;
              FillRect(Rect(x0 - 1, BUSY - 7, x0 + 7, BUSY + 7));
              FramePx(FChart.Canvas, Rect(x0 - 1, BUSY - 7, x0 + 7, BUSY + 7), $00707880, 1);
            end
          else
            begin
              Brush.Color := $00EFEFEF;
              FillRect(Rect(x0 - 1, BUSY - 7, x0 + 7, BUSY + 7));
              FramePx(FChart.Canvas, Rect(x0 - 1, BUSY - 7, x0 + 7, BUSY + 7), $00A8A8A8, 1);
              Brush.Color := clWhite; Font.Size := 6; Font.Color := $00909090;
              TextOut(x0 - 8, BUSY - 26, '掉线');
            end;

          // overcurrent marker
          if FAvail[i] and FFlag[i] then
            begin
              Brush.Color := CL_BAD;
              Polygon([Point(x0 + 18, BUSY - 30), Point(x0 + 26, BUSY - 16), Point(x0 + 10, BUSY - 16)]);
              Brush.Color := clWhite; Font.Size := 6; Font.Color := CL_BAD;
              TextOut(x0 + 14, BUSY - 46, '过流');
            end;

          // section label
          Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
          TextOut(x0 + 12, BUSY + 12, Format('S%d', [i + 1]));

          // customers and calls
          n := FHouses[i];
          if n > 6 then n := 6;
          Brush.Color := $00DDE6EE;
          for hh := 0 to n - 1 do
            FillRect(Rect(x0 + 6 + (hh mod 3) * 8, BUSY + 30 + (hh div 3) * 9,
              x0 + 13 + (hh mod 3) * 8, BUSY + 36 + (hh div 3) * 9));
          if FCalls[i] > 0 then
            begin
              Font.Size := 7; Font.Color := CL_BAD;
              TextOut(x0 + 4, BUSY + 62, Format('报修 %d', [FCalls[i]]));
            end;
        end;

      // the user pick
      if FUserPick >= 0 then
        begin
          Pen.Color := CL_GOOD; Pen.Width := 2;
          x0 := SecX(FUserPick);
          Rectangle(x0 - 3, BUSY - 52, x0 + SECW + 2, BUSY + 68);
          Pen.Width := 1;
          Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_GOOD;
          TextOut(x0 + 6, BUSY + 72, '你的判断');
        end;

      // posterior bars
      Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_INK;
      TextOut(14, 258, '各区段后验概率（同一场景，换口径看差别）');
      FramePx(FChart.Canvas, Rect(12, 274, PW - 12, 396), CL_GRID, 1);
      for i := 0 to NSEC - 1 do
        begin
          x0 := SecX(i) + 4;
          h := Round(FPost[i] * 104);
          if h < 1 then h := 1;
          Brush.Color := MixCol($00E3EAF2, CL_ACC, Min(1.0, FPost[i] * 1.6));
          FillRect(Rect(x0, 388 - h, x0 + SECW - 10, 388));
          if i = FMAP then
            begin
              Pen.Color := CL_BAD; Pen.Width := 1;
              Rectangle(x0 - 1, 386 - h, x0 + SECW - 9, 389);
            end;
          Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_INK;
          TextOut(x0, 390, Format('S%d', [i + 1]));
          TextOut(x0, 374 - h - 10, Format('%.0f', [FPost[i] * 100]));
        end;

      // conclusion block
      FramePx(FChart.Canvas, Rect(12, 406, PW - 12, PH - 8), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_INK; Font.Style := [fsBold];
      TextOut(22, 414, VerdictText);
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      s := Format('本机后验：S%d %.0f%%；后验 >10%% 的区段 %d 个（越多越说明证据不够）。', [FMAP + 1, FPost[FMAP] * 100, Ambiguous]);
      TextOut(22, 436, s);
      if FReveal then
        begin
          Font.Color := CL_BAD;
          TextOut(22, 456, Format('真相：S%d 电缆头击穿。你判 S%d，%s。', [FTruth + 1, FUserPick + 1,
            IfThen(FUserPick = FTruth, '对了', '错了')]));
          Font.Color := CL_MUTE;
        end
      else
        TextOut(22, 456, '真相还没揭晓（点【揭晓真相】）。实际调度里没有真值，只有后验与停电范围。');
      TextOut(22, 476, '为什么只用过流会糊：S10–S12 的 FTU 通信中断，故障在 S9 时下游没有任何开关量，');
      TextOut(22, 492, '后验只能在 S9–S12 之间按先验分摊；报修电话把范围收窄，但报修少的小支线又容易漏。');
      TextOut(22, 510, '融合不是"票数多"，是把两类证据的似然乘起来：过流 0.93/0.07，报修按泊松（每户 0.16 通 + 0.28 底噪）。');
      TextOut(22, 528, '口径：先验 ∝ 区段用户数 + 2；后验归一化取最大；FTU 不在线的区段不参与开关量似然。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaGridFaultForm.UpdateKpi;
begin
  lblV1.Caption := Format('S%d', [FMAP + 1]);
  lblV2.Caption := Format('%.0f%%', [FPost[FMAP] * 100]);
  if FPost[FMAP] >= 0.60 then lblV2.Font.Color := CL_GOOD else lblV2.Font.Color := CL_BAD;
  lblV3.Caption := Format('%d 段', [Ambiguous]);
  if FUserPick >= 0 then lblV4.Caption := Format('S%d', [FUserPick + 1]) else lblV4.Caption := '未选';
  if FReveal then
    begin
      lblV5.Caption := Format('S%d（%s）', [FTruth + 1, IfThen(FUserPick = FTruth, '你对了', '你错了')]);
      if FUserPick = FTruth then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
    end
  else
    begin
      lblV5.Caption := '未揭晓';
      lblV5.Font.Color := CL_MUTE;
    end;
end;

{ ---------------------------------------------------------------- clicks --- }

procedure TLayaGridFaultForm.ChartMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if ((Y >= 120) and (Y <= 250) and (X >= SECX0) and (X <= SecX(NSEC - 1) + SECW)) or
     ((Y >= 274) and (Y <= 396)) then
    begin
      FUserPick := SecAt(X);
      Render; UpdateKpi;
      LogLine(Format('pick       : 你判 S%d（该段后验 %.1f%%，真值 %s）',
        [FUserPick + 1, FPost[FUserPick] * 100, IfThen(FReveal, 'S' + IntToStr(FTruth + 1), '未揭晓')]));
      SaveStatsCsv;
      Exit;
    end;
  // click on blank space clears the pick
  FUserPick := -1;
  Render; UpdateKpi;
  LogLine('pick       : 取消选择');
end;

procedure TLayaGridFaultForm.btnModeFtuClick(Sender: TObject);
begin
  FMode := 0; CalcPost; Render; UpdateKpi;
  LogLine(Format('mode       : 只用 FTU → MAP S%d（%.0f%%），并列 %d 段',
    [FMAP + 1, FPost[FMAP] * 100, Ambiguous]));
  SaveStatsCsv;
end;

procedure TLayaGridFaultForm.btnModeCallClick(Sender: TObject);
begin
  FMode := 1; CalcPost; Render; UpdateKpi;
  LogLine(Format('mode       : 只用报修 → MAP S%d（%.0f%%），并列 %d 段',
    [FMAP + 1, FPost[FMAP] * 100, Ambiguous]));
  SaveStatsCsv;
end;

procedure TLayaGridFaultForm.btnModeFuseClick(Sender: TObject);
begin
  FMode := 2; CalcPost; Render; UpdateKpi;
  LogLine(Format('mode       : 融合 → MAP S%d（%.0f%%），并列 %d 段',
    [FMAP + 1, FPost[FMAP] * 100, Ambiguous]));
  SaveStatsCsv;
end;

procedure TLayaGridFaultForm.btnRevealClick(Sender: TObject);
begin
  FReveal := not FReveal;
  Render; UpdateKpi;
  if FReveal then
    LogLine(Format('reveal     : 真相 S%d；你判 %s；MAP %s',
      [FTruth + 1, IfThen(FUserPick >= 0, 'S' + IntToStr(FUserPick + 1), '空'),
       'S' + IntToStr(FMAP + 1)]))
  else
    LogLine('reveal     : 收起真相');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaGridFaultForm.AttachService;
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

procedure TLayaGridFaultForm.AttachWork;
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
  FLog.Write_('attach msg : ' + string(msg));
end;

procedure TLayaGridFaultForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机后验照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaGridFaultForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

procedure TLayaGridFaultForm.btnAdviceClick(Sender: TObject);
var
  i: Integer;
  state, flagsText, callsText: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机后验：' + VerdictText;
      Exit;
    end;

  flagsText := '';
  callsText := '';
  for i := 0 to NSEC - 1 do
    begin
      if FFlag[i] then flagsText := flagsText + Format('S%d ', [i + 1]);
      callsText := callsText + Format('S%d=%d ', [i + 1, FCalls[i]]);
    end;

  state := Format(
    'Radial 10 kilovolt feeder with %d sections in series. Fault indicators: ' +
    'overcurrent flags upstream and one false flag near the end; customer calls counted per section. ' +
    'Observed flags: %s. Calls per section: %s. ' +
    'Local posterior after fusion puts S%d at %.0f percent, %d sections above 10 percent. ' +
    'Question: which section is the fault in?',
    [NSEC, FlagsText, CallsText, FMAP + 1, FPost[FMAP] * 100, Ambiguous]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'section', 'Pick the faulted section.');
  for i := 0 to NSEC - 1 do
    LayaChoiceOption(FQuestions.O['section'], 'section_' + IntToStr(i + 1), Format('Section S%d', [i + 1]));

  LogLine(Format('advice     : 本机 %s（MAP S%d %.0f%%）', ['case', FMAP + 1, FPost[FMAP] * 100]));
  lblAdvice.Caption := '（laya 正在看这条馈线的证据…）';
  TLayaBusy.Show(Self, '正在判区段…', '模型看过流与报修，本机算后验');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaGridFaultForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaGridFaultForm.AdviceDone;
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
          a := res.Answer('section');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
        end;
    end;
  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机后验：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机后验：' + local + LineEnding + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + LineEnding +
      '本机后验：' + local + LineEnding + '不一致 → 以本机后验与并列段数为准（可解释、可复算）。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaGridFaultForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add('mode|' + ModeName);
    sl.Add(Format('map_section|S%d', [FMAP + 1]));
    sl.Add(Format('map_prob|%.3f', [FPost[FMAP]]));
    sl.Add(Format('ambiguous_sections|%d', [Ambiguous]));
    sl.Add(Format('user_pick|%d', [FUserPick + 1]));
    sl.Add(Format('truth_section|S%d', [FTruth + 1]));
    sl.Add(Format('truth_revealed|%s', [BoolToStr(FReveal, True)]));
    for i := 0 to NSEC - 1 do
      sl.Add(Format('post_S%d|%.4f', [i + 1, FPost[i]]));
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    LayaWriteUtf8File(ExtractFilePath(Application.ExeName) + FBaseName + '_stats.csv', sl.Text);
  finally
    sl.Free;
  end;
end;

procedure TLayaGridFaultForm.SaveScreenshot;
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

procedure TLayaGridFaultForm.LogLine(const S: string);
begin
  // the run log treats its argument as a format string, percents must be doubled
  if FLog <> nil then FLog.Write_(StringReplace(S, '%', '%%', [rfReplaceAll]));
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaGridFaultForm.AppException(Sender: TObject; E: Exception);
begin
  try
    if FLog <> nil then
      FLog.Write_('EXCEPTION  : @' + FStage + ' ' + E.ClassName + ': ' + E.Message);
  except
  end;
end;

procedure TLayaGridFaultForm.TimerTick(Sender: TObject);
begin
  if FRunner <> nil then FRunner.Tick;
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        FMode := 0; CalcPost;
        LogLine(Format('selftest   : FTU-only → S%d %.0f%%，并列 %d', [FMAP + 1, FPost[FMAP] * 100, Ambiguous]));
        FMode := 1; CalcPost;
        LogLine(Format('selftest   : calls-only → S%d %.0f%%，并列 %d', [FMAP + 1, FPost[FMAP] * 100, Ambiguous]));
        FMode := 2; CalcPost;
        FUserPick := FMAP; FReveal := True;
        Render; UpdateKpi;
        LogLine(Format('selftest   : fusion → S%d %.0f%%，并列 %d，真值 S%d，判%s',
          [FMAP + 1, FPost[FMAP] * 100, Ambiguous, FTruth + 1, IfThen(FMAP = FTruth, '对', '错')]));
        SaveStatsCsv;
        Update; Application.ProcessMessages;
        LayaAuditLayout(Self, FBaseName, 1040);
        SaveScreenshot;
        if FChart <> nil then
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaGridFaultForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  for i := 0 to 16 do
    if i = 0 then FLnFact[i] := 0 else FLnFact[i] := FLnFact[i - 1] + Ln(i);

  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False; FCaptured := False; FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest');
  FStage := 'init';

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));
  Application.OnException := @AppException;

  try
    FChart := TBitmap.Create;
    FChart.SetSize(PW, PH);

    InitEvidence;
    FMode := 0;
    CalcPost;
    FLog.Write_('step       : posterior ok');

    LayoutAll;
    Render; UpdateKpi;
    FLog.Write_('step       : ui+render ok');

    FClient := nil; FManager := nil;
    FStates := TStringList.Create;
    FQuestions := nil;
    mmoLog.Lines.Clear;

    FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
    lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
    FLog.Write_('endpoint   : ' + FConfig.Endpoint);

    LogLine(Format('start      : 只用 FTU → MAP S%d %.0f%%，并列 %d 段', [FMAP + 1, FPost[FMAP] * 100, Ambiguous]));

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

procedure TLayaGridFaultForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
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
  FLog.Write_('---- shut-down ----');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaGridFaultForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then FreeAndNil(FTimer);
  if FRunner <> nil then FreeAndNil(FRunner);
  FreeAndNil(FChart);
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FLog);
end;

procedure TLayaGridFaultForm.LayoutAll;
begin
  if (pnlStage = nil) or (pnlRight = nil) then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlRight.Top := 96;
  pnlRight.Height := ClientHeight - 96 - 150 - 2;
  pnlStage.Width := pnlRight.Left - 18;
  if mmoLog <> nil then mmoLog.Width := pnlBottom.ClientWidth - 24;
end;

procedure TLayaGridFaultForm.FormResize(Sender: TObject);
begin
  if FClosing then Exit;
  LayoutAll;
end;

end.
