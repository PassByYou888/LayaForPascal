unit Laya_WaferDispatch_Frm;
// ============================================================================
//  _230_Laya_WaferDispatch - 晶圆厂三台光刻机的派工台：拖甘特条改派工
//
//  Why this demo exists: 前道派工不是"谁先到谁先做"。12 批货挤 3 台光刻机，
//  批的优先级不同、交期不同、每台机的实际节拍还差 15%。派工规则换一条，
//  在制品、平均周期、拖期批数全变。这台把甘特图做成可拖的：把某批货从一台机
//  拖到另一台、或插到另一批前面，排程和四个 KPI 立刻重算，再和 FIFO/EDD/CR
//  三种规则的解比一比，看得见"手工插单"到底是救火还是添乱。
//
//  Command line: -selftest  按 EDD 排一遍、截图、退出
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes,
  System.StrUtils, System.Math, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Z.Core, Z.PascalStrings, Z.Json,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async, Laya.Vcl.Bridge;

const
  PW = 640; PH = 560;
  NMAX = 12; NMACH = 3;
  GX0 = 92; GX1 = 620; GHMAX = 36.0;      // 甘特横轴 0..36 h
  GTOP = 104; GROWH = 94; GBARH = 30;

type
  TLayaWaferForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnFifoClick(Sender: TObject);
    procedure btnEddClick(Sender: TObject);
    procedure btnCrClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FChart: TBitmap;
    FBase: array[0..NMAX - 1] of Double;    // 标准工时
    FDue: array[0..NMAX - 1] of Double;     // 交期 h
    FW: array[0..NMAX - 1] of Integer;      // 优先级权重
    FHome: array[0..NMAX - 1] of Integer;   // 默认机台
    FEff: array[0..NMACH - 1] of Double;    // 机台效率
    FMachLot: array[0..NMACH - 1, 0..NMAX - 1] of Integer;
    FMachN: array[0..NMACH - 1] of Integer;
    FTmpLot: array[0..NMACH - 1, 0..NMAX - 1] of Integer;
    FTmpN: array[0..NMACH - 1] of Integer;
    FStart, FFin: array[0..NMAX - 1] of Double;
    FMachOf: array[0..NMAX - 1] of Integer;
    FMake, FAvg, FUtil, FWTardy: Double;
    FTardy: Integer;
    FRule: Integer;
    FDragLot, FDragRow, FDropRow, FDropIdx: Integer;
    FDragging: Boolean;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone, FCaptured: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick: string;
    FTopProb: Double;
    FBestRule: Integer;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgBoard: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnFifo, btnEdd, btnCr, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure InitLots;
    procedure BuildSeq(const r: Integer);
    procedure ApplyRule(const r: Integer);
    procedure Reschedule;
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
    function  RuleName(const r: Integer): string;
    function  ColorOf(const lot: Integer): TColor;
    function  HX(const h: Double): Integer;
    function  RowTop(const m: Integer): Integer;
    function  RowAt(const Y: Integer): Integer;
    function  LotAt(const X, Y: Integer): Integer;
    function  IndexAt(const m, X: Integer): Integer;
    function  SimWTardy(const r: Integer): Double;
    function  VerdictText: string;
    procedure MoveLot(const lot, toMach, toIdx: Integer);
  end;

var
  LayaWaferForm: TLayaWaferForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E4E6EA;

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col; c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1); c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

{ ------------------------------------------------------------------ 数据 --- }

procedure TLayaWaferForm.InitLots;
var
  i: Integer;
begin
  // 12 批：标准工时、交期、权重、默认机台（4/4/4）
  FBase[0] := 3.0;  FDue[0] := 12;  FW[0] := 3; FHome[0] := 0;
  FBase[1] := 2.2;  FDue[1] := 8;   FW[1] := 2; FHome[1] := 0;
  FBase[2] := 4.5;  FDue[2] := 5;   FW[2] := 1; FHome[2] := 0;
  FBase[3] := 2.8;  FDue[3] := 14;  FW[3] := 1; FHome[3] := 0;
  FBase[4] := 3.6;  FDue[4] := 4.5; FW[4] := 3; FHome[4] := 1;
  FBase[5] := 5.2;  FDue[5] := 9;   FW[5] := 1; FHome[5] := 1;
  FBase[6] := 2.4;  FDue[6] := 8;   FW[6] := 2; FHome[6] := 1;
  FBase[7] := 4.0;  FDue[7] := 20;  FW[7] := 1; FHome[7] := 1;
  FBase[8] := 3.4;  FDue[8] := 6;   FW[8] := 3; FHome[8] := 2;
  FBase[9] := 2.0;  FDue[9] := 3;   FW[9] := 2; FHome[9] := 2;
  FBase[10] := 4.8; FDue[10] := 10; FW[10] := 1; FHome[10] := 2;
  FBase[11] := 3.2; FDue[11] := 9;  FW[11] := 2; FHome[11] := 2;

  FEff[0] := 1.00; FEff[1] := 0.85; FEff[2] := 1.15;
  for i := 0 to NMAX - 1 do FMachOf[i] := FHome[i];
  FRule := 1;
end;

procedure TLayaWaferForm.BuildSeq(const r: Integer);
var
  order: array[0..NMAX - 1] of Integer;
  i, j, t, m: Integer;
  key1, key2: array[0..NMAX - 1] of Double;
begin
  for i := 0 to NMAX - 1 do
    begin
      order[i] := i;
      case r of
        0: begin key1[i] := i; key2[i] := 0; end;                 // FIFO
        1: begin key1[i] := FDue[i]; key2[i] := FW[i]; end;       // EDD
      else
        begin                                                     // CR = (due-now)/proc
          key1[i] := FDue[i] / Max(0.1, FBase[i] / FEff[FHome[i]]);
          key2[i] := FDue[i];
        end;
      end;
    end;
  // 插入排序（12 条，够用且稳定）
  for i := 1 to NMAX - 1 do
    begin
      t := order[i]; j := i - 1;
      while (j >= 0) and ((key1[order[j]] > key1[t]) or
                          ((key1[order[j]] = key1[t]) and (key2[order[j]] > key2[t]))) do
        begin order[j + 1] := order[j]; Dec(j); end;
      order[j + 1] := t;
    end;

  for m := 0 to NMACH - 1 do FTmpN[m] := 0;
  for i := 0 to NMAX - 1 do
    begin
      m := FHome[order[i]];
      FTmpLot[m, FTmpN[m]] := order[i];
      Inc(FTmpN[m]);
    end;
end;

procedure TLayaWaferForm.ApplyRule(const r: Integer);
var
  m, k: Integer;
begin
  BuildSeq(r);
  for m := 0 to NMACH - 1 do
    begin
      FMachN[m] := FTmpN[m];
      for k := 0 to FMachN[m] - 1 do FMachLot[m, k] := FTmpLot[m, k];
    end;
  FRule := r;
  Reschedule;
end;

procedure TLayaWaferForm.Reschedule;
var
  m, k, lot: Integer;
  t, p: Double;
begin
  FMake := 0; FAvg := 0; FTardy := 0; FWTardy := 0; FUtil := 0;
  for m := 0 to NMACH - 1 do
    begin
      t := 0;
      for k := 0 to FMachN[m] - 1 do
        begin
          lot := FMachLot[m, k];
          FMachOf[lot] := m;
          p := FBase[lot] / FEff[m];
          FStart[lot] := t;
          FFin[lot] := t + p;
          t := t + p;
          FUtil := FUtil + p;
          FAvg := FAvg + FFin[lot];
          if FFin[lot] > FDue[lot] + 1E-9 then
            begin
              Inc(FTardy);
              FWTardy := FWTardy + (FFin[lot] - FDue[lot]) * FW[lot];
            end;
        end;
      if t > FMake then FMake := t;
    end;
  FAvg := FAvg / NMAX;
  if FMake > 0.01 then FUtil := FUtil / (NMACH * FMake) else FUtil := 0;
end;

function TLayaWaferForm.SimWTardy(const r: Integer): Double;
var
  m, k, lot: Integer;
  t, p, fin, s: Double;
begin
  BuildSeq(r);
  s := 0;
  for m := 0 to NMACH - 1 do
    begin
      t := 0;
      for k := 0 to FTmpN[m] - 1 do
        begin
          lot := FTmpLot[m, k];
          p := FBase[lot] / FEff[m];
          fin := t + p;
          t := fin;
          if fin > FDue[lot] + 1E-9 then s := s + (fin - FDue[lot]) * FW[lot];
        end;
    end;
  Result := s;
end;

function TLayaWaferForm.RuleName(const r: Integer): string;
begin
  case r of
    0: Result := 'FIFO';
    1: Result := 'EDD';
  else
    Result := 'CR';
  end;
end;

function TLayaWaferForm.VerdictText: string;
begin
  if FTardy = 0 then
    Result := Format('0 批拖期，makespan %.1f h → 这版派工可放行（加权拖期 %.1f）', [FMake, FWTardy])
  else
    Result := Format('%d 批拖期，加权拖期 %.1f，makespan %.1f h → 先救高权重（L1/L5/L9）', [FTardy, FWTardy, FMake]);
end;

{ ------------------------------------------------------------------ 画 --- }

function TLayaWaferForm.HX(const h: Double): Integer;
begin
  Result := GX0 + Round(Max(0, Min(GHMAX, h)) / GHMAX * (GX1 - GX0));
end;

function TLayaWaferForm.RowTop(const m: Integer): Integer;
begin
  Result := GTOP + m * GROWH;
end;

function TLayaWaferForm.ColorOf(const lot: Integer): TColor;
begin
  case FW[lot] of
    3: Result := $00B06E34;
    2: Result := $00A09626;
  else
    Result := $00B6A596;
  end;
end;

function TLayaWaferForm.RowAt(const Y: Integer): Integer;
begin
  Result := (Y - GTOP) div GROWH;
  if Result < 0 then Result := 0;
  if Result > NMACH - 1 then Result := NMACH - 1;
end;

function TLayaWaferForm.IndexAt(const m, X: Integer): Integer;
var
  k: Integer;
begin
  Result := FMachN[m];
  for k := 0 to FMachN[m] - 1 do
    if X < HX((FStart[FMachLot[m, k]] + FFin[FMachLot[m, k]]) / 2) then
      begin
        Result := k;
        Exit;
      end;
end;

function TLayaWaferForm.LotAt(const X, Y: Integer): Integer;
var
  m, k, lot: Integer;
begin
  Result := -1;
  m := RowAt(Y);
  for k := 0 to FMachN[m] - 1 do
    begin
      lot := FMachLot[m, k];
      if (X >= HX(FStart[lot])) and (X <= HX(FFin[lot])) and
         (Y >= RowTop(m) + 26) and (Y <= RowTop(m) + 26 + GBARH) then
        begin
          Result := lot;
          Exit;
        end;
    end;
end;

procedure TLayaWaferForm.Render;
var
  m, k, lot, x, y, x2, i: Integer;
  p: Double;
begin
  with FChart.Canvas do
    begin
      Brush.Color := clWhite;
      FillRect(Rect(0, 0, PW, PH));

      Brush.Color := clWhite; Font.Style := [fsBold]; Font.Size := 10; Font.Color := CL_INK;
      TextOut(14, 8, '光刻机派工台 —— 拖一根条就是一次插单');
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(14, 26, Format('规则 %s；%d 批货 / %d 台机，机台效率 1.00 / 0.85 / 1.15，条内数字=标准工时', [RuleName(FRule), NMAX, NMACH]));

      // 时间轴
      for i := 0 to 9 do
        begin
          x := HX(i * 4);
          Pen.Color := CL_GRID;
          MoveTo(x, GTOP - 18); LineTo(x, GTOP + NMACH * GROWH - 8);
          Brush.Color := clWhite; Font.Size := 7; Font.Color := CL_MUTE;
          TextOut(x - 10, GTOP - 32, Format('%dh', [i * 4]));
        end;

      // 机台行
      for m := 0 to NMACH - 1 do
        begin
          y := RowTop(m);
          Brush.Color := $00FAFBFC;
          FillRect(Rect(GX0, y, GX1, y + GROWH - 10));
          FramePx(FChart.Canvas, Rect(GX0, y, GX1, y + GROWH - 10), CL_GRID, 1);
          Brush.Color := clWhite; Font.Size := 8; Font.Style := [fsBold]; Font.Color := CL_INK;
          TextOut(18, y + 40, Format('M%d', [m + 1]));
          Font.Style := []; Font.Size := 7; Font.Color := CL_MUTE;
          TextOut(18, y + 56, Format('x%.2f', [FEff[m]]));

          // 批条
          for k := 0 to FMachN[m] - 1 do
            begin
              lot := FMachLot[m, k];
              x := HX(FStart[lot]);
              x2 := HX(FFin[lot]);
              if lot = FDragLot then Continue;
              Brush.Color := ColorOf(lot);
              FillRect(Rect(x, y + 26, x2, y + 26 + GBARH));
              Brush.Color := clWhite; Font.Size := 8; Font.Color := clWhite;
              TextOut(x + 4, y + 30, Format('L%d', [lot + 1]));
              Font.Size := 7;
              TextOut(x + 4, y + 42, Format('%.1fh', [FFin[lot] - FStart[lot]]));
              // 交期标记：行顶三角 + 虚线，避免落在空白处像野线
              Pen.Color := $00D8B0B0;
              MoveTo(HX(FDue[lot]), y + 12); LineTo(HX(FDue[lot]), y + GROWH - 12);
              Pen.Color := CL_BAD;
              Brush.Color := CL_BAD;
              Polygon([Point(HX(FDue[lot]) - 4, y + 8), Point(HX(FDue[lot]) + 4, y + 8), Point(HX(FDue[lot]), y + 14)]);
            end;

          // 拖放插入位
          if FDragging and (FDropRow = m) then
            begin
              x := GX0;
              if FDropIdx < FMachN[m] then
                begin
                  lot := FMachLot[m, FDropIdx];
                  x := HX(FStart[lot]);
                end
              else
                x := HX(FFin[FMachLot[m, FMachN[m] - 1]]);
              Pen.Color := CL_GOOD; Pen.Width := 3;
              MoveTo(x, y + 20); LineTo(x, y + 26 + GBARH + 6);
              Pen.Width := 1;
            end;
        end;

      // 拖影
      if FDragging and (FDragLot >= 0) then
        begin
          y := RowTop(FDropRow);
          x := HX(FStart[FDragLot]);
          x2 := x + 70;
          Brush.Color := $00D0E4D8;
          FillRect(Rect(x, y + 26, x2, y + 26 + GBARH));
          FramePx(FChart.Canvas, Rect(x, y + 26, x2, y + 26 + GBARH), CL_GOOD, 1);
          Brush.Color := clWhite; Font.Size := 8; Font.Color := CL_GOOD;
          TextOut(x + 4, y + 34, Format('L%d', [FDragLot + 1]));
        end;

      // 结论块
      FramePx(FChart.Canvas, Rect(12, 396, PW - 12, PH - 8), CL_GRID, 1);
      Brush.Color := clWhite; Font.Size := 9; Font.Style := [fsBold]; Font.Color := CL_INK;
      TextOut(22, 404, VerdictText);
      Font.Style := []; Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(22, 428, Format('makespan %.1f h，平均周期 %.1f h，拖期 %d 批，加权拖期 %.1f，机台利用率 %.0f%%',
        [FMake, FAvg, FTardy, FWTardy, FUtil * 100]));
      TextOut(22, 448, Format('同口径的三种规则：FIFO 加权拖期 %.1f；EDD %.1f；CR %.1f → 本场景最优 %s',
        [SimWTardy(0), SimWTardy(1), SimWTardy(2), RuleName(FBestRule)]));
      TextOut(22, 470, '怎么玩：按住任意一条拖到别的机台，或插到另一批前面，松手就重排；条右端那条红线是交期。');
      TextOut(22, 486, '拖完对比 KPI：多数"手工插单"会把高权重批救回来，却把另一台的 makespan 顶上去——这就是派工的两难。');
      TextOut(22, 504, '口径：单工序并行机；同机台按列表顺序串行，工时 = 标准工时 / 机台效率；周期从 0 时刻算起，交期为绝对小时。');
      TextOut(22, 522, '红竖线 = 交期；蓝/青/灰 = 权重 3/2/1；同色条越长，插它代价越大。');
    end;
  imgBoard.Picture.Assign(FChart);
end;

procedure TLayaWaferForm.UpdateKpi;
begin
  lblV1.Caption := Format('%.1f h', [FMake]);
  lblV2.Caption := Format('%.1f h', [FAvg]);
  lblV3.Caption := Format('%d 批', [FTardy]);
  if FTardy = 0 then lblV3.Font.Color := CL_GOOD else lblV3.Font.Color := CL_BAD;
  lblV4.Caption := Format('%.1f', [FWTardy]);
  lblV5.Caption := Format('%s / 最优 %s', [RuleName(FRule), RuleName(FBestRule)]);
  if FRule = FBestRule then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_ACC;
end;

{ ---------------------------------------------------------------- 交互 --- }

procedure TLayaWaferForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  lot: Integer;
begin
  if Button <> mbLeft then Exit;
  lot := LotAt(X, Y);
  if lot < 0 then Exit;
  FDragLot := lot;
  FDragRow := FMachOf[lot];
  FDropRow := FDragRow;
  FDropIdx := IndexAt(FDragRow, X);
  FDragging := True;
  Render;
end;

procedure TLayaWaferForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
begin
  if not FDragging then Exit;
  if (Y < GTOP - 10) or (Y > GTOP + NMACH * GROWH) then Exit;
  FDropRow := RowAt(Y);
  FDropIdx := IndexAt(FDropRow, X);
  Render;
end;

procedure TLayaWaferForm.BoardMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  lot, toM, toI: Integer;
begin
  if (Button <> mbLeft) or (not FDragging) then Exit;
  FDragging := False;
  lot := FDragLot;
  FDragLot := -1;
  if lot < 0 then
    begin
      Render;
      Exit;
    end;
  if (Y >= GTOP - 10) and (Y <= GTOP + NMACH * GROWH) then
    begin
      toM := RowAt(Y);
      toI := IndexAt(toM, X);
      if (toM <> FMachOf[lot]) or (toI <> IndexAt(FMachOf[lot], X)) then
        MoveLot(lot, toM, toI);
    end;
  Render; UpdateKpi;
end;

procedure TLayaWaferForm.MoveLot(const lot, toMach, toIdx: Integer);
var
  fromM, i, j, idx: Integer;
begin
  fromM := FMachOf[lot];
  // 先在原机台摘掉
  idx := -1;
  for i := 0 to FMachN[fromM] - 1 do
    if FMachLot[fromM, i] = lot then
      begin
        idx := i;
        Break;
      end;
  if idx >= 0 then
    begin
      for j := idx to FMachN[fromM] - 2 do FMachLot[fromM, j] := FMachLot[fromM, j + 1];
      Dec(FMachN[fromM]);
    end;
  // 目标位置修正
  i := toIdx;
  if (fromM = toMach) and (idx >= 0) and (i > idx) then Dec(i);
  if i < 0 then i := 0;
  if i > FMachN[toMach] then i := FMachN[toMach];
  for j := FMachN[toMach] downto i + 1 do FMachLot[toMach, j] := FMachLot[toMach, j - 1];
  FMachLot[toMach, i] := lot;
  Inc(FMachN[toMach]);

  Reschedule;
  LogLine(Format('drag       : L%d → M%d 第 %d 位；makespan %.1f，拖期 %d 批，加权拖期 %.1f',
    [lot + 1, toMach + 1, i + 1, FMake, FTardy, FWTardy]));
  SaveStatsCsv;
end;

procedure TLayaWaferForm.btnFifoClick(Sender: TObject);
begin
  ApplyRule(0); Render; UpdateKpi;
  LogLine(Format('rule       : FIFO → makespan %.1f，拖期 %d，加权 %.1f', [FMake, FTardy, FWTardy]));
  SaveStatsCsv;
end;

procedure TLayaWaferForm.btnEddClick(Sender: TObject);
begin
  ApplyRule(1); Render; UpdateKpi;
  LogLine(Format('rule       : EDD → makespan %.1f，拖期 %d，加权 %.1f', [FMake, FTardy, FWTardy]));
  SaveStatsCsv;
end;

procedure TLayaWaferForm.btnCrClick(Sender: TObject);
begin
  ApplyRule(2); Render; UpdateKpi;
  LogLine(Format('rule       : CR → makespan %.1f，拖期 %d，加权 %.1f', [FMake, FTardy, FWTardy]));
  SaveStatsCsv;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaWaferForm.AttachService;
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

procedure TLayaWaferForm.AttachWork;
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

procedure TLayaWaferForm.AttachDone;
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
      lblService.Caption := '服务：连接失败（本机排程照算）';
      LogLine('attach fail');
    end;
end;

procedure TLayaWaferForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaWaferForm.btnAdviceClick(Sender: TObject);
var
  i: Integer;
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机结论：' + VerdictText;
      Exit;
    end;

  state := Format(
    'Wafer fab dispatch: 12 lots on 3 parallel litho machines with efficiencies 1.00, 0.85 and 1.15. ' +
    'Standard process hours 2.0 to 5.2, due dates 9 to 30 hours, weights 1 to 3. ' +
    'Current rule %s gives makespan %.1f hours, average cycle %.1f hours, %d tardy lots, weighted tardiness %.1f. ' +
    'Local simulations: FIFO weighted tardiness %.1f, EDD %.1f, CR %.1f. ' +
    'Question: which dispatch rule should the line use?',
    [RuleName(FRule), FMake, FAvg, FTardy, FWTardy, SimWTardy(0), SimWTardy(1), SimWTardy(2)]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'rule', 'Pick the dispatch rule.');
  LayaChoiceOption(FQuestions.O['rule'], 'fifo', 'FIFO, first in first out');
  LayaChoiceOption(FQuestions.O['rule'], 'edd', 'EDD, earliest due date');
  LayaChoiceOption(FQuestions.O['rule'], 'cr', 'CR, critical ratio');

  LogLine(Format('advice     : 本机规则 %s，最优 %s（加权拖期 %.1f）',
    [RuleName(FRule), RuleName(FBestRule), SimWTardy(FBestRule)]));
  lblAdvice.Caption := '（laya 正在看这张排程…）';
  TLayaBusy.Show(Self, '正在判规则…', '模型看交期与权重，本机算排程');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaWaferForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLog.Write_('advice err : ' + E.Message);
  end;
end;

procedure TLayaWaferForm.AdviceDone;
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
          a := res.Answer('rule');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
        end;
    end;
  local := LowerCase(RuleName(FBestRule));
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机结论：' + VerdictText;
      LogLine('laya       : 无结论');
      Exit;
    end;
  LogLine(Format('laya       : %s（%.2f）vs 本机 %s', [key, p, local]));
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + '（加权拖期最小）' + sLineBreak + '一致 → 按这条规则发派工单'
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + '（加权拖期最小）' + sLineBreak + '不一致 → 以三种规则的本机仿真结果为准。';
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaWaferForm.SaveStatsCsv;
var
  sl: TStringList;
  m, k, lot: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add('rule|' + RuleName(FRule));
    sl.Add('best_rule|' + RuleName(FBestRule));
    sl.Add(Format('makespan_h|%.2f', [FMake]));
    sl.Add(Format('avg_cycle_h|%.2f', [FAvg]));
    sl.Add(Format('tardy_lots|%d', [FTardy]));
    sl.Add(Format('weighted_tardiness|%.2f', [FWTardy]));
    sl.Add(Format('utilization|%.3f', [FUtil]));
    sl.Add(Format('sim_wt_fifo|%.2f', [SimWTardy(0)]));
    sl.Add(Format('sim_wt_edd|%.2f', [SimWTardy(1)]));
    sl.Add(Format('sim_wt_cr|%.2f', [SimWTardy(2)]));
    for m := 0 to NMACH - 1 do
      begin
        for k := 0 to FMachN[m] - 1 do
          begin
            lot := FMachLot[m, k];
            sl.Add(Format('M%d_seq%d|L%d start %.2f fin %.2f due %.1f', [m + 1, k + 1, lot + 1, FStart[lot], FFin[lot], FDue[lot]]));
          end;
      end;
    sl.Add('local_pick|' + LowerCase(RuleName(FBestRule)));
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaWaferForm.LogLine(const S: string);
begin
  // 日志器把入参当格式串，正文里的 % 必须转义，否则会被截断
  if FLog <> nil then FLog.Write_(StringReplace(S, '%', '%%', [rfReplaceAll]));
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaWaferForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      try
        ApplyRule(1);
        Render; UpdateKpi;
        LogLine(Format('selftest   : EDD → makespan %.1f，平均周期 %.1f，拖期 %d，加权 %.1f，利用率 %.0f%%',
          [FMake, FAvg, FTardy, FWTardy, FUtil * 100]));
        LogLine(Format('selftest   : FIFO %.1f / EDD %.1f / CR %.1f（加权拖期），最优 %s',
          [SimWTardy(0), SimWTardy(1), SimWTardy(2), RuleName(FBestRule)]));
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

{ ------------------------------------------------------------------ form --- }

procedure TLayaWaferForm.BuildUi;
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
      Caption := '光刻机派工 · 拖甘特条改插单';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1010; Height := 20; AutoSize := False;
      Caption := '用途：12 批货挤 3 台光刻机，机台节拍还差 15%；计划员每天真正在做的事就是"把哪批插到哪台前面"，这一拖的代价要马上看见。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1010; Height := 20; AutoSize := False;
      Caption := '操作路径：① 按住任意一条拖到别的机台或另一批前面 → ② 看四个 KPI 与交期红线怎么变 → ③ 点【FIFO/EDD/CR】换规则 → ④ 点【让 laya 判】看模型选的规则和本机仿真对不对得上';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlBottom := TPanel.Create(Self);
  with pnlBottom do
    begin
      Parent := Self; Align := alBottom; Height := 150; BevelOuter := bvNone;
    end;
  mmoLog := TMemo.Create(Self);
  with mmoLog do
    begin
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1020; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1010; Height := 22; AutoSize := False;
      Caption := '服务：尚未连接'; Font.Size := 9; Font.Color := CL_MUTE;
    end;

  pnlStage := TPanel.Create(Self);
  with pnlStage do
    begin
      Parent := Self; Left := 10; Top := 96; Width := 680; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;
  lblStageCap := TLabel.Create(Self);
  with lblStageCap do
    begin
      Parent := pnlStage; Left := 12; Top := 2; Width := 650; Height := 18; AutoSize := False;
      Caption := '甘特图（拖放改派工）'; Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgBoard := TImage.Create(Self);
  with imgBoard do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
      OnMouseDown := BoardMouseDown;
      OnMouseMove := BoardMouseMove;
      OnMouseUp := BoardMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 10; Caption := 'makespan'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 150; Top := 10; Caption := '平均周期'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 150; Top := 28; Caption := '—'; Font.Size := 16; Font.Style := [fsBold]; Font.Color := CL_INK; end;
  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '拖期批数'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 150; Top := 62; Caption := '加权拖期'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 150; Top := 80; Caption := '—'; Font.Size := 13; Font.Color := CL_INK; end;
  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 110; Caption := '当前规则 / 本场最优'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 128; Width := 282; Height := 40; AutoSize := False;
      WordWrap := True; Caption := '—'; Font.Size := 12; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnFifo := TButton.Create(Self);
  with btnFifo do begin Parent := pnlRight; Left := 16; Top := 186; Width := 86; Height := 28; Caption := 'FIFO'; OnClick := btnFifoClick; Font.Size := 9; end;
  btnEdd := TButton.Create(Self);
  with btnEdd do begin Parent := pnlRight; Left := 108; Top := 186; Width := 86; Height := 28; Caption := 'EDD'; OnClick := btnEddClick; Font.Size := 9; end;
  btnCr := TButton.Create(Self);
  with btnCr do begin Parent := pnlRight; Left := 200; Top := 186; Width := 86; Height := 28; Caption := 'CR'; OnClick := btnCrClick; Font.Size := 9; end;
  btnConnect := TButton.Create(Self);
  with btnConnect do begin Parent := pnlRight; Left := 16; Top := 220; Width := 132; Height := 28; Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9; end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do begin Parent := pnlRight; Left := 154; Top := 220; Width := 132; Height := 28; Caption := '让 laya 判规则'; OnClick := btnAdviceClick; Font.Size := 9; end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 258; Width := 282; Height := 74; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选规则，排程与 KPI 由本机仿真算）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 344; Width := 282; Height := 224; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：12 批单工序并行机；机台效率 1.00 / 0.85 / 1.15，工时 = 标准工时 ÷ 效率。' +
        '同机台严格串行，派工顺序就是条从左到右的顺序，可拖可插。' +
        'KPI：makespan = 最后一台机收工时刻；平均周期 = 各批完工时刻均值（0 时刻全部到达）；' +
        '拖期 = 完工晚于交期；加权拖期 = Σ max(0, 完工−交期)×权重。' +
        '三种规则由同一批数据重排：FIFO 按批号、EDD 按交期、CR 按 (交期−当前)/工时。' +
        '最优规则 = 加权拖期最小者，平手看拖期批数。';
    end;
end;

procedure TLayaWaferForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaWaferForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaWaferForm.FormCreate(Sender: TObject);
var
  w0, w1, w2: Double;
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FTopProb := 0;
  FDragLot := -1; FDragging := False;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);

  Caption := '晶圆厂派工 · 拖甘特条改插单（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FChart := TBitmap.Create;
  FChart.SetSize(PW, PH);

  InitLots;
  ApplyRule(1);

  w0 := SimWTardy(0); w1 := SimWTardy(1); w2 := SimWTardy(2);
  FBestRule := 1;
  if w0 < SimWTardy(FBestRule) then FBestRule := 0;
  if w2 < SimWTardy(FBestRule) then FBestRule := 2;

  BuildUi;
  Render; UpdateKpi;

  FLog := TLayaRunLog.Create(ChangeFileExt(Application.ExeName, '.log'));
  FLog.Write_('---- start-up ----');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_(Format('selftest   : %s', [BoolToStr(FSelfTest, True)]));

  FClient := nil; FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;

  FConfig := LayaLoadServiceConfig(ChangeFileExt(Application.ExeName, '') + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  LogLine(Format('start      : EDD → makespan %.1f h，拖期 %d 批，加权 %.1f；最优 %s（FIFO %.1f / EDD %.1f / CR %.1f）',
    [FMake, FTardy, FWTardy, RuleName(FBestRule), w0, w1, w2]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaWaferForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaWaferForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FChart);
end;

end.
