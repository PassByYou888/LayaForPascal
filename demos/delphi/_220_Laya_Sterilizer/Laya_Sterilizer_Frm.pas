unit Laya_Sterilizer_Frm;
// ============================================================================
//  _220_Laya_Sterilizer - 消毒供应中心 · 一锅能装几个包（VCL）
//
//  Why this demo exists: 手术器械包灭菌是"锅一开就是 55 分钟"的活。锅腔
//  600×420 mm，一天九个包，尺寸不一样、科室不一样、有的下午就要上台。
//  装锅的人拿纸片在台面上摆，摆不下就再开一锅——多一锅等于整批器械晚一小时。
//  这里把锅腔画成一块地：包可以拖进去、拖出来，重叠放不下、超出锅沿、
//  急用的包没进锅，全都当场看得见；"自动装锅"按急用优先 + 大面积先放给一版。
//
//  Files next to the exe:
//      _220_Laya_Sterilizer_service.json
//      _220_Laya_Sterilizer_run.log
//      _220_Laya_Sterilizer_stats.csv
//      _220_Laya_Sterilizer_screen.png
//
//  Command line: -selftest  自动装一锅、出图、截图、退出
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
  PW = 640; PH = 470;
  POT_W = 600; POT_H = 420;      // 锅腔 mm
  SC = 0.70;                     // mm → px
  PX = 12; PY = 44;              // 锅腔左上（位图坐标）
  PW_PX = 420; PH_PX = 294;      // 锅腔像素尺寸
  TRAY_X = 448; TRAY_Y = 44;
  PACK_N = 9;

  D_ORTHO = 0; D_GS = 1; D_DENT = 2; D_BURN = 3; D_ER = 4; D_EYE = 5; D_OPD = 6; D_OB = 7;

type
  TPack = record
    Name: string;
    W, H: Integer;               // mm
    Dept: Integer;
    Urgent: Boolean;
    X, Y: Integer;               // mm，锅腔坐标系
    InPot: Boolean;
  end;

  TLayaSterilizerForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnAutoClick(Sender: TObject);
    procedure btnClearClick(Sender: TObject);
    procedure btnAdviceClick(Sender: TObject);
    procedure PotMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure PotMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure PotMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FBaseName: string;
    FPot: TBitmap;
    FPacks: array[0..PACK_N - 1] of TPack;
    FDragging: Boolean;
    FDragIdx: Integer;
    FDragDX, FDragDY: Integer;        // 像素
    FRejects: Integer;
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
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    pnlHeader, pnlStage, pnlRight, pnlBottom: TPanel;
    lblTitle, lblPurpose, lblPath, lblStageCap: TLabel;
    imgPot: TImage;
    lblCap1, lblV1, lblCap2, lblV2, lblCap3, lblV3, lblCap4, lblV4, lblCap5, lblV5: TLabel;
    btnAuto, btnClear, btnConnect, btnAdvice: TButton;
    lblAdvice, lblRule, lblService: TLabel;
    mmoLog: TMemo;
    procedure BuildUi;
    procedure LayoutAll;
    procedure LoadPacks;
    procedure AutoLoad;
    procedure ClearPot;
    function  PotCount: Integer;
    function  TrayCount: Integer;
    function  UrgentInPot: Integer;
    function  UrgentTotal: Integer;
    function  AreaUsed: Integer;
    function  UtilPct: Double;
    function  FitsAt(const i, mx, my: Integer): Boolean;
    function  LocalKey: string;
    function  VerdictText: string;
    function  DeptName(const d: Integer): string;
    function  DeptColor(const d: Integer): TColor;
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
  end;

var
  LayaSterilizerForm: TLayaSterilizerForm;

implementation

{$R *.dfm}

const
  CL_BG = $00F6F7F9;
  CL_INK = $002B2B2B;
  CL_MUTE = $00808080;
  CL_ACC = $00A06030;
  CL_GOOD = $00407A3C;
  CL_BAD = $002020C0;
  CL_GRID = $00E2E4E8;

function TLayaSterilizerForm.DeptName(const d: Integer): string;
begin
  case d of
    D_ORTHO: Result := '骨科';
    D_GS:    Result := '普外';
    D_DENT:  Result := '口腔';
    D_BURN:  Result := '烧伤';
    D_ER:    Result := '急诊';
    D_EYE:   Result := '眼科';
    D_OPD:   Result := '门诊';
    D_OB:    Result := '妇产';
  else
    Result := '其他';
  end;
end;

function TLayaSterilizerForm.DeptColor(const d: Integer): TColor;
begin
  case d of
    D_ORTHO: Result := $00C08A40;
    D_GS:    Result := $0090B860;
    D_DENT:  Result := $0060A0C0;
    D_BURN:  Result := $006868C0;
    D_ER:    Result := $00705AC0;
    D_EYE:   Result := $00A0C060;
    D_OPD:   Result := $00909090;
    D_OB:    Result := $00C080B0;
  else
    Result := $00909090;
  end;
end;

function TLayaSterilizerForm.PotCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].InPot then Inc(Result);
end;

function TLayaSterilizerForm.TrayCount: Integer;
begin
  Result := PACK_N - PotCount;
end;

function TLayaSterilizerForm.UrgentTotal: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].Urgent then Inc(Result);
end;

function TLayaSterilizerForm.UrgentInPot: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].Urgent and FPacks[i].InPot then Inc(Result);
end;

function TLayaSterilizerForm.AreaUsed: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to PACK_N - 1 do
    if FPacks[i].InPot then Inc(Result, FPacks[i].W * FPacks[i].H);
end;

function TLayaSterilizerForm.UtilPct: Double;
begin
  Result := AreaUsed / (POT_W * POT_H) * 100;
end;

function TLayaSterilizerForm.LocalKey: string;
begin
  if (UrgentInPot < UrgentTotal) or (UtilPct < 45) or (PotCount = 0) then
    Result := 'split'
  else
    Result := 'load';
end;

function TLayaSterilizerForm.VerdictText: string;
begin
  if PotCount = 0 then
    Result := '锅是空的：一包都没装'
  else if UrgentInPot < UrgentTotal then
    Result := Format('不能进锅：%d 个急用包还在台下', [UrgentTotal - UrgentInPot])
  else if UtilPct < 45 then
    Result := Format('装得太空（%.0f%%）：再塞两包，少开一锅', [UtilPct])
  else
    Result := Format('可以进锅：%d 包、装载率 %.0f%%、急用 %d/%d',
      [PotCount, UtilPct, UrgentInPot, UrgentTotal]);
end;

function TLayaSterilizerForm.FitsAt(const i, mx, my: Integer): Boolean;
var
  j: Integer;
  ax1, ay1, ax2, ay2, bx1, by1, bx2, by2: Integer;
begin
  Result := False;
  if (mx < 0) or (my < 0) then Exit;
  if (mx + FPacks[i].W > POT_W) or (my + FPacks[i].H > POT_H) then Exit;
  ax1 := mx; ay1 := my; ax2 := mx + FPacks[i].W; ay2 := my + FPacks[i].H;
  for j := 0 to PACK_N - 1 do
    if (j <> i) and FPacks[j].InPot then
      begin
        bx1 := FPacks[j].X; by1 := FPacks[j].Y;
        bx2 := bx1 + FPacks[j].W; by2 := by1 + FPacks[j].H;
        if (ax1 < bx2) and (ax2 > bx1) and (ay1 < by2) and (ay2 > by1) then Exit;
      end;
  Result := True;
end;

procedure TLayaSterilizerForm.LoadPacks;
begin
  FPacks[0].Name := '骨穿包';   FPacks[0].W := 300; FPacks[0].H := 200; FPacks[0].Dept := D_ORTHO; FPacks[0].Urgent := True;
  FPacks[1].Name := '敷料包';   FPacks[1].W := 250; FPacks[1].H := 180; FPacks[1].Dept := D_GS;    FPacks[1].Urgent := False;
  FPacks[2].Name := '口腔器械盘'; FPacks[2].W := 280; FPacks[2].H := 160; FPacks[2].Dept := D_DENT; FPacks[2].Urgent := True;
  FPacks[3].Name := '腹腔镜包'; FPacks[3].W := 320; FPacks[3].H := 220; FPacks[3].Dept := D_GS;    FPacks[3].Urgent := False;
  FPacks[4].Name := '烧伤敷料'; FPacks[4].W := 200; FPacks[4].H := 160; FPacks[4].Dept := D_BURN;  FPacks[4].Urgent := False;
  FPacks[5].Name := '缝合包';   FPacks[5].W := 180; FPacks[5].H := 120; FPacks[5].Dept := D_ER;    FPacks[5].Urgent := True;
  FPacks[6].Name := '显微器械'; FPacks[6].W := 220; FPacks[6].H := 140; FPacks[6].Dept := D_EYE;   FPacks[6].Urgent := False;
  FPacks[7].Name := '换药包';   FPacks[7].W := 160; FPacks[7].H := 140; FPacks[7].Dept := D_OPD;   FPacks[7].Urgent := False;
  FPacks[8].Name := '洞巾包';   FPacks[8].W := 240; FPacks[8].H := 200; FPacks[8].Dept := D_OB;    FPacks[8].Urgent := False;
end;

procedure TLayaSterilizerForm.ClearPot;
var
  i: Integer;
begin
  FDragging := False;
  for i := 0 to PACK_N - 1 do
    begin
      FPacks[i].InPot := False;
      FPacks[i].X := 0;
      FPacks[i].Y := 0;
    end;
end;

procedure TLayaSterilizerForm.AutoLoad;
var
  order: array[0..PACK_N - 1] of Integer;
  i, j, tmp: Integer;
  cx, cy, rowH: Integer;
begin
  ClearPot;
  for i := 0 to PACK_N - 1 do order[i] := i;
  // 急用优先，然后按面积从大到小
  for i := 1 to PACK_N - 1 do
    begin
      tmp := order[i];
      j := i - 1;
      while (j >= 0) and
            ((Ord(FPacks[order[j]].Urgent) < Ord(FPacks[tmp].Urgent)) or
             ((FPacks[order[j]].Urgent = FPacks[tmp].Urgent) and
              (FPacks[order[j]].W * FPacks[order[j]].H < FPacks[tmp].W * FPacks[tmp].H))) do
        begin
          order[j + 1] := order[j];
          Dec(j);
        end;
      order[j + 1] := tmp;
    end;

  cx := 0; cy := 0; rowH := 0;
  for i := 0 to PACK_N - 1 do
    begin
      j := order[i];
      if cx + FPacks[j].W > POT_W then
        begin
          cx := 0;
          cy := cy + rowH;
          rowH := 0;
        end;
      if cy + FPacks[j].H > POT_H then Continue;   // 这锅放不下，留到第二锅
      FPacks[j].InPot := True;
      FPacks[j].X := cx;
      FPacks[j].Y := cy;
      cx := cx + FPacks[j].W + 10;
      if FPacks[j].H > rowH then rowH := FPacks[j].H;
    end;
end;

{ ------------------------------------------------------------------ 画 --- }

procedure FramePx(c: TCanvas; const r: TRect; col: TColor; w: Integer);
begin
  c.Pen.Color := col;
  c.Pen.Width := w;
  c.MoveTo(r.Left, r.Top); c.LineTo(r.Right - 1, r.Top);
  c.LineTo(r.Right - 1, r.Bottom - 1);
  c.LineTo(r.Left, r.Bottom - 1);
  c.LineTo(r.Left, r.Top);
  c.Pen.Width := 1;
end;

procedure TLayaSterilizerForm.Render;
var
  i, k, cnt, x1, y1, x2, y2: Integer;
  bx: Integer;
  s: string;
begin
  if FPot = nil then Exit;
  with FPot.Canvas do
    begin
      Brush.Color := clWhite; Brush.Style := bsSolid;
      FillRect(Rect(0, 0, PW, PH));
      Font.Name := 'Microsoft YaHei UI';

      // 锅腔
      Brush.Color := $00FBFCFD;
      FillRect(Rect(PX, PY, PX + PW_PX, PY + PH_PX));
      Pen.Color := $009098A0; Pen.Width := 2;
      FrameRect(Rect(PX, PY, PX + PW_PX, PY + PH_PX));
      Pen.Width := 1;

      // 锅沿细刻度（每 100 mm，只画在边上）
      Pen.Color := $00C8CCD2;
      i := 100;
      while i < POT_W do
        begin
          MoveTo(PX + Round(i * SC), PY);
          LineTo(PX + Round(i * SC), PY + 5);
          Inc(i, 100);
        end;

      // 包
      for i := 0 to PACK_N - 1 do
        if FPacks[i].InPot then
          begin
            x1 := PX + Round(FPacks[i].X * SC);
            y1 := PY + Round(FPacks[i].Y * SC);
            x2 := x1 + Round(FPacks[i].W * SC);
            y2 := y1 + Round(FPacks[i].H * SC);
            Brush.Color := DeptColor(FPacks[i].Dept);
            FillRect(Rect(x1, y1, x2, y2));
            FramePx(FPot.Canvas, Rect(x1, y1, x2, y2), clWhite, 2);

            Pen.Color := clWhite; Pen.Width := 1;
            if FPacks[i].Urgent then
              begin
                // 急用：左上角白三角
                Brush.Color := clWhite;
                Pen.Color := clWhite;
                MoveTo(x1 + 2, y1 + 2); LineTo(x1 + 16, y1 + 2); LineTo(x1 + 2, y1 + 16); LineTo(x1 + 2, y1 + 2);
              end;
            Brush.Color := DeptColor(FPacks[i].Dept);
            Font.Size := 8; Font.Color := clWhite;
            TextOut(x1 + 5, y1 + 5, FPacks[i].Name);
            Font.Size := 7;
            TextOut(x1 + 5, y1 + 20, Format('%d×%d', [FPacks[i].W, FPacks[i].H]));
            if FPacks[i].Urgent then
              TextOut(x2 - 16, y2 - 15, '急');
          end;

      // 待装区
      Brush.Color := clWhite;
      Font.Size := 8; Font.Color := CL_MUTE;
      TextOut(TRAY_X, PY - 16, '台下待装（拖进锅）');
      Pen.Color := $00D0D4D8;
      FrameRect(Rect(TRAY_X, PY, PW - 8, PH - 34));

      bx := TRAY_X + 6;
      y1 := PY + 8;
      cnt := 0;
      for k := 0 to PACK_N - 1 do
        if not FPacks[k].InPot then
          begin
            if (cnt > 0) and (cnt mod 2 = 0) then
              begin
                bx := TRAY_X + 6;
                y1 := y1 + 52;
              end;
            Brush.Color := DeptColor(FPacks[k].Dept);
            FillRect(Rect(bx, y1, bx + 84, y1 + 44));
            Brush.Color := DeptColor(FPacks[k].Dept);
            Font.Size := 8; Font.Color := clWhite;
            TextOut(bx + 3, y1 + 3, FPacks[k].Name);
            Font.Size := 7;
            TextOut(bx + 3, y1 + 18, Format('%d×%d', [FPacks[k].W, FPacks[k].H]));
            TextOut(bx + 3, y1 + 30, DeptName(FPacks[k].Dept));
            if FPacks[k].Urgent then
              TextOut(bx + 68, y1 + 3, '急');
            bx := bx + 90;
            Inc(cnt);
          end;

      // 装载率条（贴在锅下方）
      y2 := PY + PH_PX + 14;
      Brush.Color := clWhite; Font.Size := 9; Font.Color := CL_INK;
      TextOut(PX, y2 - 4, Format('装载率 %.0f%%（锅 0.252 m²，已放 %.2f m²）· 锅内 %d 包 / 台下 %d 包',
        [UtilPct, AreaUsed / 1000000, PotCount, TrayCount]));
      Brush.Color := $00E8EAEE;
      FillRect(Rect(PX, y2 + 16, PX + PW_PX, y2 + 30));
      Brush.Color := CL_GOOD;
      FillRect(Rect(PX, y2 + 16, PX + Round(PW_PX * UtilPct / 100), y2 + 30));
      Brush.Color := clWhite;
    end;
  if imgPot <> nil then imgPot.Picture.Assign(FPot);
end;

procedure TLayaSterilizerForm.UpdateKpi;
begin
  lblV1.Caption := Format('%d / %d 包', [PotCount, PACK_N]);
  lblV2.Caption := Format('%.0f %%', [UtilPct]);
  lblV3.Caption := Format('%d / %d 个', [UrgentInPot, UrgentTotal]);
  lblV4.Caption := Format('%d 包', [TrayCount]);
  lblV5.Caption := VerdictText;
  if LocalKey = 'load' then lblV5.Font.Color := CL_GOOD else lblV5.Font.Color := CL_BAD;
end;

{ --------------------------------------------------------------- 拖拽 --- }

procedure TLayaSterilizerForm.PotMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, px, py, cnt, trayX, trayY: Integer;
begin
  if Button <> mbLeft then Exit;
  // 先找锅内的
  for i := PACK_N - 1 downto 0 do
    if FPacks[i].InPot then
      begin
        px := PX + Round(FPacks[i].X * SC);
        py := PY + Round(FPacks[i].Y * SC);
        if (X >= px) and (X <= px + Round(FPacks[i].W * SC)) and
           (Y >= py) and (Y <= py + Round(FPacks[i].H * SC)) then
          begin
            FDragIdx := i;
            FDragDX := X - px;
            FDragDY := Y - py;
            FDragging := True;
            Exit;
          end;
      end;
  // 再找台下的（按与绘制一致的网格顺序命中）
  begin
    cnt := 0;
    trayX := TRAY_X + 6;
    trayY := PY + 8;
    for i := 0 to PACK_N - 1 do
      if not FPacks[i].InPot then
        begin
          if (cnt > 0) and (cnt mod 2 = 0) then
            begin
              trayX := TRAY_X + 6;
              trayY := trayY + 52;
            end;
          if (X >= trayX) and (X <= trayX + 84) and (Y >= trayY) and (Y <= trayY + 44) then
            begin
              FDragIdx := i;
              FDragDX := X - trayX;
              FDragDY := Y - trayY;
              FDragging := True;
              Exit;
            end;
          trayX := trayX + 90;
          Inc(cnt);
        end;
  end;
end;

procedure TLayaSterilizerForm.PotMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  i, mx, my: Integer;
begin
  if not FDragging then Exit;
  i := FDragIdx;
  if i < 0 then Exit;
  mx := X - FDragDX - PX;
  my := Y - FDragDY - PY;
  if mx < 0 then mx := 0;
  if my < 0 then my := 0;
  mx := Round(mx / SC / 5) * 5;
  my := Round(my / SC / 5) * 5;
  if not FitsAt(i, mx, my) then
    begin
      if mx + FPacks[i].W > POT_W then mx := POT_W - FPacks[i].W;
      if my + FPacks[i].H > POT_H then my := POT_H - FPacks[i].H;
    end;
  FPacks[i].InPot := True;
  FPacks[i].X := Max(0, mx);
  FPacks[i].Y := Max(0, my);
  Render;
end;

procedure TLayaSterilizerForm.PotMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  i, mx, my: Integer;
  inside: Boolean;
begin
  if not FDragging then Exit;
  FDragging := False;
  i := FDragIdx;
  if i < 0 then Exit;
  inside := (X >= PX) and (X <= PX + PW_PX) and (Y >= PY) and (Y <= PY + PH_PX);
  mx := FPacks[i].X;
  my := FPacks[i].Y;
  if inside and FitsAt(i, mx, my) then
    begin
      LogLine(Format('drop       : %s %d×%d 放进锅内 (%d,%d) mm，装载率 %.0f%%',
        [FPacks[i].Name, FPacks[i].W, FPacks[i].H, mx, my, UtilPct]));
      lblAdvice.Caption := Format('放好了：%s，装载率 %.0f%%。', [FPacks[i].Name, UtilPct]);
    end
  else
    begin
      Inc(FRejects);
      FPacks[i].InPot := False;
      if inside then
        LogLine(Format('drop deny  : %s 放不进 (%d,%d) —— 超锅沿或与别的包重叠', [FPacks[i].Name, mx, my]))
      else
        LogLine(Format('drop back  : %s 拖回台下', [FPacks[i].Name]));
      lblAdvice.Caption := '放不下：超锅沿或压到别的包了，包已回到台下。';
    end;
  Render;
  UpdateKpi;
end;

{ --------------------------------------------------------------- buttons --- }

procedure TLayaSterilizerForm.btnAutoClick(Sender: TObject);
begin
  AutoLoad;
  Render;
  UpdateKpi;
  LogLine(Format('auto load  : 急用优先 + 大面积先放 → 锅内 %d 包、装载率 %.0f%%、急用 %d/%d',
    [PotCount, UtilPct, UrgentInPot, UrgentTotal]));
end;

procedure TLayaSterilizerForm.btnClearClick(Sender: TObject);
begin
  ClearPot;
  Render;
  UpdateKpi;
  LogLine('clear      : 锅清空，所有包回到台下');
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaSterilizerForm.AttachService;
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

procedure TLayaSterilizerForm.AttachWork;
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
  FLayaWhy := string(msg);
end;

procedure TLayaSterilizerForm.AttachDone;
begin
  TLayaBusy.Hide(Self);
  FAttachPending := False;
  if FServiceReady then
    begin
      LogLine('attach ok: ' + FLayaWhy);
      lblService.Caption := '服务：已连接 ' + FConfig.Endpoint;
    end
  else
    begin
      LogLine('attach failed: ' + FLayaWhy);
      lblService.Caption := '服务：连接失败（' + FLayaWhy + '）';
    end;
end;

procedure TLayaSterilizerForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(AttachWork, AttachDone);
end;

procedure TLayaSterilizerForm.btnAdviceClick(Sender: TObject);
var
  state: string;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。本机定论：' + VerdictText;
      Exit;
    end;
  state := Format(
    'Sterile processing load for one autoclave cycle. Chamber 600 by 420 millimetres. ' +
    '%d of %d instrument packs loaded, area fill %.0f percent, %d of %d urgent packs in the chamber, ' +
    '%d packs left on the cart. Urgent packs are needed for afternoon cases. ' +
    'Question: load or split?',
    [PotCount, PACK_N, UtilPct, UrgentInPot, UrgentTotal, TrayCount]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'disposition', 'Decide whether to start this autoclave cycle.');
  LayaChoiceOption(FQuestions.O['disposition'], 'load', 'Run this load now');
  LayaChoiceOption(FQuestions.O['disposition'], 'split', 'Reload or split into two cycles');

  LogLine(Format('advice     : local=%s（%d 包 / %.0f%% / 急用 %d/%d）',
    [LocalKey, PotCount, UtilPct, UrgentInPot, UrgentTotal]));
  lblAdvice.Caption := '（laya 正在看这一锅…）';
  TLayaBusy.Show(Self, '正在判能不能进锅…', '模型看装载与急用包');
  FRunner.Start(AdviceWork, AdviceDone);
end;

procedure TLayaSterilizerForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaSterilizerForm.AdviceDone;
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
          a := res.Answer('disposition');
          key := LowerCase(Trim(string(a.Choice)));
          p := a.ProbOf(key);
          FLayaPick := key;
          FTopProb := p;
          LogLine(Format('laya       : 候选 %s（%.2f）', [key, p]));
        end
      else
        LogLine('laya       : 判定失败 res.Ok=False');
    end
  else
    LogLine('laya       : 判定失败 ' + FLayaWhy);

  local := LocalKey;
  if key = '' then
    begin
      lblAdvice.Caption := '模型没给出结论。本机定论：' + VerdictText;
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak + '一致 → ' + VerdictText
  else
    lblAdvice.Caption := 'laya：' + key + '（' + IntToStr(Round(p * 100)) + '%）' + sLineBreak +
      '本机：' + local + sLineBreak +
      '不一致 → 以锅里的装载率和急用包为准。' + sLineBreak +
      '灭菌记录上写的是锅次和包名，模型只看数字。';
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ----------------------------------------------------------------- files --- }

procedure TLayaSterilizerForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('packs_in_pot|%d', [PotCount]));
    sl.Add(Format('packs_on_cart|%d', [TrayCount]));
    sl.Add(Format('util_pct|%.1f', [UtilPct]));
    sl.Add(Format('area_used_mm2|%d', [AreaUsed]));
    sl.Add(Format('urgent_in_pot|%d', [UrgentInPot]));
    sl.Add(Format('urgent_total|%d', [UrgentTotal]));
    sl.Add(Format('rejects|%d', [FRejects]));
    for i := 0 to PACK_N - 1 do
      sl.Add(Format('pack|%s|%d|%d|%d|%d|%s',
        [FPacks[i].Name, FPacks[i].W, FPacks[i].H, FPacks[i].X, FPacks[i].Y,
         BoolToStr(FPacks[i].InPot, True)]));
    sl.Add('verdict|' + VerdictText);
    sl.Add('local_pick|' + LocalKey);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.SaveToFile(ChangeFileExt(Application.ExeName, '') + '_stats.csv', TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

procedure TLayaSterilizerForm.LogLine(const S: string);
begin
  if FLog <> nil then FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

procedure TLayaSterilizerForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1600) then
    begin
      FSelfDone := True;
      btnAutoClick(nil);
      Render;
      UpdateKpi;
      LogLine(Format('selftest   : 一锅 %d 包、装载率 %.0f%%、急用 %d/%d、台下还剩 %d 包',
        [PotCount, UtilPct, UrgentInPot, UrgentTotal, TrayCount]));
      Update;
      Application.ProcessMessages;
      Sleep(120);
      Update;
      LayaCaptureForm(Self, ChangeFileExt(Application.ExeName, '') + '_screen.png');
      FCaptured := True;
      SaveStatsCsv;
      Close;
    end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaSterilizerForm.BuildUi;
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
      Caption := '消毒供应中心 · 一锅能装几个包';
      Font.Size := 19; Font.Style := [fsBold]; Font.Color := CL_INK;
    end;
  lblPurpose := TLabel.Create(Self);
  with lblPurpose do
    begin
      Parent := pnlHeader; Left := 16; Top := 40; Width := 1020; Height := 20; AutoSize := False;
      Caption := '用途：锅腔 600×420 mm，九个器械包尺寸不一、科室不一、三个下午就要上台——装不下就得再开一锅，整批器械晚一小时。';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblPath := TLabel.Create(Self);
  with lblPath do
    begin
      Parent := pnlHeader; Left := 16; Top := 62; Width := 1020; Height := 20; AutoSize := False;
      Caption := '操作路径：① 从右侧台下把包拖进锅（可再拖动位置，5 mm 一挡）→ ② 超出锅沿或压到别的包，松手退回台下并说明 → ③ 点【自动装锅】看急用优先的一版 → ④ 看急用包是否全在锅里，再点 laya 判';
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
      Parent := pnlBottom; Left := 12; Top := 8; Width := 1030; Height := 100;
      Anchors := [akLeft, akTop, akRight]; ReadOnly := True;
      ScrollBars := ssBoth; WordWrap := False;
      Font.Name := 'Consolas'; Font.Size := 9;
    end;
  lblService := TLabel.Create(Self);
  with lblService do
    begin
      Parent := pnlBottom; Left := 12; Top := 116; Width := 1020; Height := 22; AutoSize := False;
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
      Caption := '锅腔俯视（600 × 420 mm）· 把包拖进锅，重叠/超沿放不下';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  imgPot := TImage.Create(Self);
  with imgPot do
    begin
      Parent := pnlStage; Left := 10; Top := 20; Width := PW; Height := PH;
      Stretch := False; Cursor := crHandPoint;
      OnMouseDown := PotMouseDown;
      OnMouseMove := PotMouseMove;
      OnMouseUp := PotMouseUp;
    end;

  pnlRight := TPanel.Create(Self);
  with pnlRight do
    begin
      Parent := Self; Left := 738; Top := 96; Width := 310; Height := 618;
      BevelOuter := bvNone; Color := clWhite; ParentBackground := False;
    end;

  lblCap1 := TLabel.Create(Self);
  with lblCap1 do begin Parent := pnlRight; Left := 16; Top := 12; Caption := '锅内包数'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV1 := TLabel.Create(Self);
  with lblV1 do begin Parent := pnlRight; Left := 16; Top := 30; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap2 := TLabel.Create(Self);
  with lblCap2 do begin Parent := pnlRight; Left := 16; Top := 62; Caption := '装载率（面积）'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV2 := TLabel.Create(Self);
  with lblV2 do begin Parent := pnlRight; Left := 16; Top := 80; Caption := '—'; Font.Size := 14; Font.Style := [fsBold]; Font.Color := CL_INK; end;

  lblCap3 := TLabel.Create(Self);
  with lblCap3 do begin Parent := pnlRight; Left := 16; Top := 112; Caption := '急用包在锅内'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV3 := TLabel.Create(Self);
  with lblV3 do begin Parent := pnlRight; Left := 16; Top := 130; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap4 := TLabel.Create(Self);
  with lblCap4 do begin Parent := pnlRight; Left := 16; Top := 162; Caption := '台下剩余'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV4 := TLabel.Create(Self);
  with lblV4 do begin Parent := pnlRight; Left := 16; Top := 180; Caption := '—'; Font.Size := 12; Font.Color := CL_INK; end;

  lblCap5 := TLabel.Create(Self);
  with lblCap5 do begin Parent := pnlRight; Left := 16; Top := 216; Caption := '本机定论'; Font.Size := 9; Font.Color := CL_MUTE; end;
  lblV5 := TLabel.Create(Self);
  with lblV5 do
    begin
      Parent := pnlRight; Left := 16; Top := 234; Width := 282; Height := 48; AutoSize := False;
      WordWrap := True; Caption := ''; Font.Size := 11; Font.Style := [fsBold]; Font.Color := CL_ACC;
    end;

  btnAuto := TButton.Create(Self);
  with btnAuto do
    begin
      Parent := pnlRight; Left := 16; Top := 292; Width := 130; Height := 30;
      Caption := '自动装锅'; OnClick := btnAutoClick; Font.Size := 9;
    end;
  btnClear := TButton.Create(Self);
  with btnClear do
    begin
      Parent := pnlRight; Left := 154; Top := 292; Width := 130; Height := 30;
      Caption := '清空锅'; OnClick := btnClearClick; Font.Size := 9;
    end;
  btnConnect := TButton.Create(Self);
  with btnConnect do
    begin
      Parent := pnlRight; Left := 16; Top := 328; Width := 268; Height := 30;
      Caption := '连接服务'; OnClick := btnConnectClick; Font.Size := 9;
    end;
  btnAdvice := TButton.Create(Self);
  with btnAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 364; Width := 268; Height := 30;
      Caption := '让 laya 判能不能进锅'; OnClick := btnAdviceClick; Font.Size := 9;
    end;

  lblAdvice := TLabel.Create(Self);
  with lblAdvice do
    begin
      Parent := pnlRight; Left := 16; Top := 402; Width := 282; Height := 76; AutoSize := False;
      WordWrap := True; Caption := '（laya 只给候选，进不进锅看锅里的装载率和急用包）';
      Font.Size := 9; Font.Color := CL_MUTE;
    end;
  lblRule := TLabel.Create(Self);
  with lblRule do
    begin
      Parent := pnlRight; Left := 16; Top := 486; Width := 282; Height := 110; AutoSize := False;
      WordWrap := True; Font.Size := 8; Font.Color := CL_MUTE;
      Caption := '口径：锅腔 600×420 mm；包与包不得重叠、不得超出锅沿；每包之间留 10 mm 蒸汽通道（自动装锅时）。' +
        '装载率 = 包面积和 ÷ 锅面积。急用包 3 个（骨穿包 / 口腔器械盘 / 缝合包），必须全部进同一锅。' +
        '判定：急用不全在一锅，或装载率 < 45%，本机判"拆两锅/重排"。';
    end;
end;

procedure TLayaSterilizerForm.LayoutAll;
begin
  if pnlStage = nil then Exit;
  pnlStage.Height := ClientHeight - 96 - 150;
  pnlRight.Left := ClientWidth - 322;
  pnlStage.Width := pnlRight.Left - 18;
end;

procedure TLayaSterilizerForm.FormResize(Sender: TObject);
begin
  LayoutAll;
end;

procedure TLayaSterilizerForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False; FAttachTried := False; FAttachPending := False;
  FClosing := False; FSelfDone := False;
  FStartTick := GetTickCount;
  FLayaPick := ''; FLayaWhy := ''; FTopProb := 0;
  FSelfTest := FindCmdLineSwitch('selftest', ['-', '/'], True);
  FDragging := False; FDragIdx := -1; FRejects := 0;

  Caption := '消毒供应中心 · 一锅能装几个包（VCL）';
  ClientWidth := 1060;
  ClientHeight := 860;
  Position := poScreenCenter;
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := CL_BG;

  FPot := TBitmap.Create;
  FPot.SetSize(PW, PH);

  BuildUi;
  LoadPacks;
  Render;
  UpdateKpi;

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

  LogLine('pot        : 600×420 mm、九个器械包、三个急用（骨穿/口腔盘/缝合）');
  LogLine(Format('start      : 锅空，台下 %d 包', [TrayCount]));

  FRunner := TLayaRunner.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 120;
  FTimer.OnTimer := TimerTick;
  FTimer.Enabled := True;
end;

procedure TLayaSterilizerForm.FormClose(Sender: TObject; var Action: TCloseAction);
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

procedure TLayaSterilizerForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQuestions);
  FreeAndNil(FStates);
  FreeAndNil(FClient);
  FreeAndNil(FManager);
  FreeAndNil(FRunner);
  FreeAndNil(FLog);
  FreeAndNil(FPot);
end;

end.
