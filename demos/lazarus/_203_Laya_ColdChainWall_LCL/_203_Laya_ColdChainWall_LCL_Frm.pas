unit _203_Laya_ColdChainWall_LCL_Frm;
// ============================================================================
//  Cold-chain monitoring wall - LCL port of _203_Laya_ColdChainWall.
//
//  Why this demo exists: a cold-chain log is a spreadsheet nobody reads until
//  the vaccines are already spoiled. This window turns 24 probes x 96 hours of
//  readings into a wall you can read from across the room: green is in spec,
//  amber is drifting, red is an excursion, blue is a freeze risk. Click a row
//  and that probe unfolds into a 96-hour curve with the 2-8 C band drawn in.
//  laya reads the alarm digest and proposes a dispatch priority; the local rule
//  (peak temperature and consecutive hours) has the final say.
//
//  The original built its window from code; this port keeps the same layout as
//  a designer form (.lfm) because a form is meant to be edited by a human.
//
//  Files next to the exe (all relative to the exe, never absolute):
//      <base>_service.json
//      <base>_data.csv    probe|zone|hour|temp
//      <base>_run.log
//      <base>_stats.csv
//      <base>_screen.png  (+ _wide / _narrow from the audit)
//
//  Command line: -selftest  scan, snapshot, close
// ============================================================================
{$mode objfpc}{$H+}
{$R *.lfm}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, StrUtils,
  Z.Core, Z.PascalStrings, Z.Json, Z.MemoryRaster,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Presets, Laya.Client,
  Laya.Draw, Laya.Diagnostics, Laya.Service.Manager,
  Laya.Async,
  Laya.Lcl.Busy, Laya.Lcl.Bridge;

type
  TColdProbe = record
    Id, Zone: string;
    Temps: array of Double;
  end;

  TAlarm = record
    Probe: Integer;
    Kind: string;
    Peak: Double;
    OutHours: Integer;
    RunHours: Integer;
    Mkt: Double;
    Prio: string;
  end;

  TLayaColdForm = class(TForm)
    pnlHeader: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblPath: TLabel;
    sbMain: TStatusBar;
    pnlBottom: TPanel;
    lblLogCaption: TLabel;
    mmoLog: TMemo;
    lblService: TLabel;
    pnlLeft: TPanel;
    lblWallCap: TLabel;
    btnStep: TButton;
    imgWall: TImage;
    lblCurveCap: TLabel;
    imgCurve: TImage;
    pnlRight: TPanel;
    lblCompCap: TLabel;
    lblComp: TLabel;
    lblAlarmCap: TLabel;
    lblAlarmCnt: TLabel;
    lblMktCap: TLabel;
    lblMkt: TLabel;
    lblOutCap: TLabel;
    btnConnect: TButton;
    btnScan: TButton;
    lblAdvice: TLabel;
    lstAlarm: TListBox;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure WallMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure btnScanClick(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure btnStepClick(Sender: TObject);
  private
    FBaseName: string;
    FProbes: array of TColdProbe;
    FHours: Integer;
    FOffset: Integer;
    FWindow: Integer;
    FSel: Integer;
    FAlarms: array of TAlarm;
    FLog: TLayaRunLog;
    FClient: TLayaClient;
    FManager: TLayaServiceManager;
    FConfig: TLayaServiceConfig;
    FRunner: TLayaRunner;
    FTimer: TTimer;
    FServiceReady, FAttachTried, FAttachPending, FClosing, FSelfTest, FSelfDone,
      FScreenSaved: Boolean;
    FStartTick: Cardinal;
    FQuestions: TZ_JsonObject;
    FStates: TStringList;
    FBatch: TLayaBatchResult;
    FLayaPick, FLayaWhy: string;
    FTopProb: Double;
    FCompliance, FWorstMkt: Double;
    FOutCells, FAlarmProbes: Integer;
    procedure LoadData;
    procedure WriteStarterData(const FileName: string);
    procedure TimerTick(Sender: TObject);
    procedure AttachService;
    procedure AttachWork;
    procedure AttachDone;
    procedure AdviceWork;
    procedure AdviceDone;
    procedure DrawWall;
    procedure DrawCurve;
    procedure Scan;
    procedure UpdateKpi;
    procedure SaveStatsCsv;
    procedure SaveScreenshot;
    procedure LogLine(const S: string);
    function ProbeMkt(i: Integer): Double;
    function WorstAlarm: Integer;
    function Sev(const A: TAlarm): Double;
    function PrioFor(const A: TAlarm): string;
    function LocalPriority: string;
    function PrioText(const P: string): string;
  end;

var
  LayaColdForm: TLayaColdForm;

implementation

const
  SPEC_LO = 2.0;
  SPEC_HI = 8.0;
  CL_BG    = $00F7F7F7;
  CL_INK   = $00303030;
  CL_MUTE  = $00807070;
  CL_AXIS  = $00B0A090;
  CL_OK    = $00407A3C;
  CL_WARN  = $003070E8;
  CL_HOT   = $002020D0;
  CL_COLD  = $00C07030;
  CL_ACC   = $00B05A00;

  // 24 probes x 120 hours, one row per probe: id|zone|t0,t1,...,t119
  // Embedded so the exe runs from any folder. The writer below rebuilds the
  // reference CSV byte for byte (plain UTF-8, no BOM, CRLF, trailing CRLF).
  PROBES: array [0..23] of string = (
    'P01|A|4.56,4.31,4.86,4.96,4.83,4.67,5.03,4.84,4.81,4.70,5.44,5.07,4.86,5.02,4.37,4.58,5.04,4.63,4.38,4.80,4.58,4.67,5.12,4.73,5.08,4.41,4.92,4.71,5.05,4.73,4.64,4.59,4.98,4.89,5.10,5.14,4.95,4.79,4.98,5.14,5.17,4.72,4.65,5.21,4.85,4.78,4.80,5.27,4.87,4.50,4.93,5.12,5.08,5.44,4.92,5.22,4.95,5.07,5.26,5.06,5.03,5.04,4.45,5.15,4.76,4.82,5.51,5.19,5.03,5.03,5.31,5.40,5.51,5.02,5.18,4.43,5.25,5.35,4.71,4.43,5.26,4.65,5.27,4.94,4.77,4.80,5.56,5.41,4.96,5.01,4.90,5.01,4.63,5.51,5.11,5.57,4.58,4.69,5.06,5.07,4.53,5.26,4.11,5.02,5.12,5.11,5.43,5.01,5.02,5.64,5.48,5.12,4.65,4.74,5.15,4.95,4.85,5.19,5.01,5.21',
    'P02|A|4.42,4.83,4.78,4.87,5.00,4.43,4.34,4.78,4.50,4.52,4.28,4.64,4.23,4.68,4.43,4.03,4.52,4.05,4.44,3.76,3.82,4.02,4.88,4.00,4.12,4.18,4.19,4.40,4.40,4.32,3.98,4.75,4.44,4.83,4.74,4.57,4.66,4.00,4.58,4.70,4.34,4.38,4.48,4.94,5.36,4.50,4.65,4.48,4.62,4.63,4.99,4.58,4.34,4.70,4.18,4.39,4.07,4.57,4.69,4.97,4.68,4.35,5.00,4.97,5.30,5.28,5.46,4.70,4.86,4.63,4.87,4.68,4.37,4.17,4.77,4.59,3.99,4.17,5.28,4.69,4.84,4.50,4.83,4.66,4.29,4.66,4.92,4.57,4.49,4.74,4.96,4.53,4.72,4.34,4.15,4.23,4.72,4.53,4.08,4.97,4.93,5.01,4.40,4.21,4.50,4.22,4.14,4.52,4.41,4.03,4.50,4.04,4.34,4.21,4.13,4.80,4.46,3.71,4.95,4.16',
    'P03|A|4.74,4.96,5.33,4.38,4.80,4.30,4.67,4.76,4.39,4.56,4.56,4.78,4.57,4.01,4.41,4.61,4.58,4.70,4.68,4.61,4.72,4.26,4.93,4.48,4.71,4.32,4.41,4.39,4.14,4.31,0.80,0.40,1.10,1.70,4.43,4.01,4.81,4.69,4.07,4.51,4.21,4.94,4.76,4.49,4.77,4.95,4.55,4.44,5.09,4.95,5.03,4.75,4.92,4.82,4.54,5.07,5.12,5.27,4.65,4.89,5.43,4.61,4.56,4.65,4.52,4.86,4.74,4.72,4.79,5.32,4.85,4.70,4.48,4.82,4.44,5.26,5.01,5.08,4.17,4.42,4.14,5.05,4.30,4.67,4.12,4.65,4.64,5.10,4.72,4.75,4.65,4.07,4.31,4.46,4.68,4.74,5.24,4.96,4.31,5.30,4.79,4.61,4.70,4.76,4.49,4.62,4.25,5.03,4.35,4.80,5.40,4.47,5.63,5.84,5.36,4.79,4.46,4.57,5.32,5.39',
    'P04|A|4.87,4.72,4.38,4.83,5.29,5.03,4.72,4.64,4.89,5.40,4.81,4.75,4.71,4.44,5.08,4.68,5.34,5.05,5.20,4.89,5.52,5.21,5.47,5.49,4.45,5.17,5.10,5.32,5.29,4.63,4.94,5.31,5.07,4.99,5.32,4.98,5.16,5.45,5.22,5.01,5.44,5.29,5.18,5.29,5.55,5.05,5.45,5.36,4.75,4.76,4.96,5.68,5.22,5.03,4.77,4.81,4.89,5.51,5.88,5.23,5.68,5.32,5.49,5.35,4.99,5.34,5.26,5.68,5.53,5.21,5.39,4.82,4.88,5.25,4.88,5.08,4.94,5.27,5.25,5.13,4.89,4.93,5.02,5.24,5.12,5.12,5.63,5.28,5.18,4.87,4.68,4.69,5.53,5.12,5.42,4.94,4.93,4.52,4.16,5.16,4.75,4.65,4.63,4.68,4.99,4.82,5.07,4.75,4.69,5.13,4.74,4.98,5.09,5.36,4.83,4.98,4.89,4.82,4.96,5.02',
    'P05|A|5.13,4.83,4.69,4.49,4.91,4.43,5.36,4.73,4.73,4.38,4.47,4.77,4.83,4.54,4.36,4.28,4.43,4.81,4.72,4.56,4.39,4.85,4.46,4.89,4.54,4.19,5.06,4.14,4.21,4.13,4.27,3.48,4.51,4.51,4.45,4.61,4.31,3.93,4.36,4.35,3.73,4.54,3.72,4.69,4.17,5.09,4.78,3.99,5.09,4.62,4.86,4.31,5.00,5.00,4.75,4.45,4.71,4.67,4.97,4.72,4.58,4.38,3.82,4.48,4.36,4.29,4.23,4.34,4.06,4.77,4.68,4.72,4.47,4.81,4.14,4.03,4.80,4.60,4.07,3.25,4.05,4.14,4.29,4.48,4.57,4.74,4.35,4.31,4.39,4.40,3.75,4.88,4.47,4.48,4.41,4.53,4.36,3.83,4.29,3.76,3.81,4.48,4.53,3.93,4.17,4.32,4.24,3.84,4.65,4.16,4.16,4.45,4.11,4.41,4.07,4.20,4.54,4.53,4.25,4.50',
    'P06|A|4.34,4.79,5.37,4.90,4.77,4.11,4.66,4.46,4.48,4.91,4.67,4.72,4.53,4.56,4.44,4.47,4.83,4.64,4.42,4.98,4.87,5.36,4.53,5.01,5.08,4.71,4.71,4.91,4.84,4.93,5.63,5.58,4.78,5.18,5.13,5.24,4.96,5.15,5.03,4.59,4.71,4.88,5.10,4.95,4.94,4.50,4.49,4.99,4.85,5.18,5.05,4.87,4.86,4.92,4.82,4.62,4.52,4.88,5.15,4.75,4.77,5.19,4.57,4.83,4.70,4.71,4.51,4.88,3.90,4.57,4.60,5.09,5.11,4.96,5.30,4.94,4.74,5.04,5.20,4.57,4.75,4.75,5.12,5.42,4.76,5.60,4.97,4.42,4.85,5.08,5.11,4.83,5.62,5.64,4.86,4.99,4.67,4.98,4.91,5.43,5.10,5.16,5.07,4.85,4.75,4.50,5.07,4.90,5.18,4.80,4.84,4.96,5.00,4.27,5.28,4.96,4.55,4.79,4.51,5.26',
    'P07|A|4.66,4.72,4.61,4.87,4.74,4.74,4.68,4.39,4.90,4.84,5.39,4.73,4.75,4.69,5.14,4.85,4.85,4.91,4.91,5.07,4.92,5.08,4.95,4.95,5.08,5.10,4.55,5.16,4.48,5.15,5.53,5.12,5.33,5.19,5.21,4.94,4.84,5.57,4.96,4.93,5.18,4.92,4.96,5.19,4.83,4.94,4.77,4.97,4.67,4.95,5.16,5.03,5.51,5.34,4.72,5.36,5.58,5.17,5.64,5.30,5.82,5.34,5.41,4.98,5.46,5.27,5.59,5.52,5.25,5.36,5.15,5.55,5.12,5.22,5.31,5.60,5.58,5.40,5.67,5.48,4.68,5.59,5.02,5.15,11.60,12.80,10.40,5.78,5.46,5.31,5.85,5.55,5.81,5.66,5.55,5.09,5.35,5.33,5.13,5.16,5.79,5.30,5.35,5.24,5.53,5.62,5.74,5.70,5.08,5.47,5.70,5.09,5.85,5.26,5.03,6.02,5.54,5.57,5.45,4.99',
    'P08|A|4.88,5.15,5.10,4.47,5.09,5.21,5.23,4.07,4.38,4.39,5.03,5.05,4.13,4.57,4.77,4.69,4.45,4.88,4.49,4.34,5.05,4.40,4.61,4.67,4.12,4.20,4.41,4.30,4.21,4.48,4.04,4.14,4.00,3.96,4.37,5.01,4.63,4.07,4.55,4.28,4.37,4.41,4.42,4.90,4.67,3.98,4.60,4.32,4.66,4.56,4.11,4.89,4.26,4.50,5.10,4.06,4.42,4.36,4.76,4.81,4.29,4.67,4.73,4.86,4.28,4.05,4.55,4.38,4.06,4.31,4.09,4.27,4.75,4.69,4.60,4.21,4.74,5.01,4.67,4.22,4.40,4.48,4.80,3.76,4.57,4.29,4.64,4.37,4.55,4.29,4.42,3.91,4.72,4.44,4.26,4.36,4.18,4.45,4.29,4.28,4.28,4.11,4.86,4.31,4.36,3.77,4.12,4.36,4.44,4.46,4.25,4.36,4.15,4.54,4.46,3.99,4.16,4.20,4.04,4.51',
    'P09|B|4.59,5.12,4.60,4.84,5.14,5.46,5.36,4.88,4.87,5.23,5.52,5.42,4.86,5.39,5.16,5.13,5.19,4.49,4.95,4.98,5.01,5.08,4.70,4.82,4.78,5.18,4.73,5.03,5.02,5.17,4.65,4.87,4.57,4.92,4.82,4.41,4.77,5.13,4.80,4.57,4.50,5.58,4.42,4.77,4.82,4.73,4.55,4.44,4.16,5.14,4.84,4.66,4.67,4.29,5.22,4.98,4.19,4.39,4.28,5.40,4.70,4.58,4.64,4.68,4.47,4.72,4.43,5.00,4.91,4.93,5.07,4.76,4.72,4.33,4.53,5.56,4.39,4.85,4.82,4.76,4.52,5.64,4.71,4.90,4.82,4.56,4.61,4.40,4.88,4.64,4.60,4.76,4.35,4.83,4.78,4.55,3.96,4.13,4.07,4.67,4.27,3.97,4.35,4.48,4.08,4.29,4.48,3.83,4.30,4.56,4.55,4.74,4.36,3.85,4.83,4.51,4.51,4.72,5.14,4.45',
    'P10|B|4.39,4.60,4.82,4.98,4.18,4.92,4.32,4.50,4.64,4.09,4.61,4.41,4.68,4.36,4.78,4.82,4.39,3.81,4.38,4.43,4.80,4.71,4.79,4.93,4.62,4.60,4.69,4.34,4.71,4.40,4.74,5.07,4.39,4.73,4.45,4.07,4.89,4.78,4.57,4.28,4.44,4.37,4.39,4.92,4.70,4.16,4.20,3.69,4.18,4.11,4.24,3.99,4.72,4.04,4.20,4.31,4.74,4.46,4.29,4.54,4.30,5.19,4.66,4.52,4.67,4.48,4.88,4.77,4.54,4.83,4.14,4.53,4.71,4.54,4.29,4.60,5.26,4.74,5.32,4.85,4.93,4.26,5.15,4.86,4.41,4.91,4.58,4.77,4.37,5.30,4.92,4.87,4.98,4.62,4.44,4.77,4.41,4.27,5.00,4.26,4.36,5.07,4.25,3.99,4.60,4.98,4.45,4.12,4.67,3.97,4.57,3.81,4.48,4.60,4.55,4.04,4.20,4.43,4.29,4.64',
    'P11|B|5.28,5.03,4.83,4.30,4.40,4.86,4.63,4.91,4.86,4.38,4.56,4.84,5.17,4.49,4.34,4.35,3.89,4.83,4.60,4.30,4.48,3.94,4.45,4.69,4.95,4.70,4.46,4.64,4.70,4.16,4.04,5.27,4.33,4.60,4.19,4.21,4.12,4.62,4.41,4.50,4.54,4.97,4.42,3.98,4.53,4.27,4.50,3.98,4.18,5.14,4.06,4.45,4.25,4.14,4.17,4.45,3.74,3.91,4.06,4.32,4.42,4.19,4.58,4.25,4.43,4.22,4.12,4.43,4.78,4.27,4.18,4.87,4.82,4.43,4.46,4.57,4.28,4.83,4.41,4.26,4.29,4.61,4.46,4.85,4.28,3.75,4.65,4.79,4.17,3.84,4.60,3.76,4.19,3.58,4.19,3.99,4.16,4.32,4.31,4.82,3.75,4.41,4.23,4.28,4.48,3.86,4.39,4.13,4.42,4.25,4.15,4.06,4.42,4.54,4.26,4.27,4.52,4.25,4.10,4.23',
    'P12|B|5.01,4.25,4.76,5.12,4.71,4.67,5.22,5.36,4.45,5.18,4.84,4.53,4.32,4.42,4.48,4.33,4.29,4.58,4.58,4.15,4.62,4.93,4.33,4.46,4.99,4.39,4.77,4.35,4.96,4.77,4.43,4.87,4.39,4.52,4.47,5.04,5.08,4.68,4.73,4.65,5.20,4.97,5.04,4.57,5.05,4.54,5.05,4.29,4.45,4.78,4.68,4.41,4.14,5.29,4.60,4.26,4.46,4.15,4.48,4.46,4.24,3.91,4.66,4.58,4.88,4.96,4.86,5.25,5.28,4.85,4.55,5.03,5.06,5.12,5.05,4.84,4.64,4.52,4.76,4.86,4.55,5.09,4.62,4.88,5.13,4.62,5.00,4.78,5.00,4.84,4.42,4.61,4.49,4.33,5.20,4.91,4.77,4.98,4.65,4.67,9.10,9.60,9.20,8.40,5.19,4.86,5.03,4.69,4.81,4.54,5.02,4.94,4.65,4.74,4.49,4.69,4.76,5.01,4.81,4.67',
    'P13|B|4.75,4.63,4.42,4.42,4.25,4.80,5.20,5.08,5.52,4.69,4.93,5.35,4.74,4.92,5.09,4.92,5.03,4.60,5.11,5.05,4.48,5.18,4.72,5.37,4.57,5.01,4.92,5.03,4.74,5.29,5.24,5.10,5.07,4.79,5.23,4.81,4.88,5.70,4.90,5.27,5.07,4.78,5.69,5.51,5.07,5.08,4.87,4.91,5.43,4.74,5.13,5.20,5.28,5.79,5.68,5.33,5.40,5.60,4.96,5.49,5.33,5.58,5.50,5.21,5.00,5.59,5.73,5.34,4.82,5.20,5.16,5.59,5.05,5.14,5.40,5.25,5.29,5.10,5.53,5.25,5.06,5.42,5.19,5.19,5.71,5.13,5.07,4.91,5.09,4.99,5.36,5.79,5.71,5.26,5.42,5.35,5.30,4.93,5.79,5.64,5.08,5.60,5.28,5.89,5.59,5.09,5.22,5.24,4.67,5.03,5.07,4.95,5.29,5.12,4.86,5.87,5.26,5.34,5.54,5.50',
    'P14|B|5.06,4.40,4.83,4.53,4.82,4.66,5.20,4.82,4.48,4.62,4.49,4.08,5.33,4.32,4.81,4.66,5.38,5.03,4.95,4.49,4.59,4.70,5.01,4.62,4.67,4.28,4.96,4.35,4.56,3.66,4.17,4.61,3.76,4.78,4.22,4.48,4.77,4.46,4.65,4.43,4.48,5.08,4.42,4.40,4.57,4.66,4.95,4.54,4.74,4.92,4.75,5.06,4.50,5.03,4.18,4.58,5.11,4.64,4.46,4.60,4.15,4.65,4.31,4.42,4.64,4.92,4.76,4.89,4.98,4.34,4.20,5.02,4.86,5.06,4.82,4.47,4.79,4.53,4.42,4.51,5.00,4.39,4.88,4.88,4.03,4.55,4.84,4.63,3.90,4.31,4.55,4.28,4.51,4.80,4.27,5.11,4.92,4.81,4.52,5.16,4.93,4.64,4.77,4.29,5.00,4.45,4.70,4.40,4.68,4.93,5.03,5.07,5.33,4.74,4.98,4.83,5.17,5.07,4.92,4.72',
    'P15|B|4.70,5.02,4.80,4.95,4.56,4.78,4.79,4.67,4.03,4.74,4.78,4.62,4.80,4.56,4.28,4.67,4.61,4.71,4.76,4.86,5.02,4.51,4.58,4.82,4.83,4.40,4.71,4.75,4.85,4.95,5.12,5.12,4.81,4.67,4.99,5.23,5.23,5.29,4.88,4.94,5.11,4.96,5.29,4.99,5.00,5.61,5.33,4.20,4.70,4.90,4.89,4.64,5.47,4.95,4.82,4.77,5.29,4.86,5.11,5.18,4.86,4.79,4.64,5.19,5.11,5.28,4.71,5.37,4.82,5.47,5.10,4.62,4.86,4.45,4.75,5.11,5.33,5.17,4.64,5.47,5.18,5.47,4.97,5.04,4.93,4.93,5.73,4.98,5.44,4.97,5.47,4.91,4.36,5.70,4.87,5.30,5.29,5.58,5.80,5.34,5.29,5.08,5.12,5.33,5.27,5.22,5.34,5.11,5.37,5.61,5.41,5.38,5.42,5.22,5.12,5.63,5.36,5.24,4.93,4.82',
    'P16|B|4.40,4.99,4.35,4.41,4.31,4.77,4.63,5.13,4.70,4.70,4.47,4.89,4.35,4.52,4.96,4.80,4.84,4.61,4.74,4.86,5.00,4.17,5.22,4.66,4.71,4.83,3.97,4.61,4.87,4.28,4.88,4.73,4.41,4.24,4.67,4.78,5.00,4.18,4.45,4.73,4.70,4.11,4.38,4.48,4.27,3.96,4.44,4.21,4.39,3.61,3.94,3.80,4.16,4.50,4.26,4.18,4.36,4.63,4.58,4.56,4.28,4.07,4.42,4.06,4.25,3.94,4.63,4.25,4.39,3.95,3.97,3.66,4.17,4.68,4.33,4.65,4.11,4.20,4.23,3.80,4.45,4.30,4.30,4.22,3.69,3.92,4.03,3.75,4.32,4.09,4.03,4.61,4.51,4.34,4.10,4.05,3.94,4.43,3.96,4.86,4.39,4.58,4.43,4.68,4.17,4.77,4.42,4.57,4.21,4.31,4.07,4.76,4.56,4.30,4.80,4.13,4.64,4.68,4.66,4.95',
    'P17|C|4.91,5.32,4.85,4.81,4.99,5.02,4.86,4.79,5.25,4.56,4.64,4.71,4.74,5.25,5.09,5.17,5.05,4.51,5.04,4.32,5.00,4.19,4.97,4.94,4.69,5.22,4.37,4.46,4.68,5.16,4.57,4.67,4.34,4.99,4.68,4.63,4.66,5.06,4.95,4.38,4.68,5.12,4.33,5.08,4.76,4.90,4.55,4.21,4.50,4.51,4.52,4.55,4.90,4.53,4.95,4.70,4.01,4.59,4.12,4.79,4.25,4.44,4.80,4.93,4.02,4.51,4.43,4.40,4.49,4.28,4.14,4.72,4.78,4.34,4.96,4.75,4.52,5.31,4.26,4.92,4.55,4.21,4.77,4.39,4.79,4.24,4.59,4.80,4.98,4.57,5.00,4.85,4.84,4.99,4.94,5.50,5.14,4.50,5.58,4.70,5.20,5.17,5.02,5.32,4.89,4.85,4.68,4.47,5.08,5.23,5.16,4.72,5.15,5.23,4.86,4.85,4.85,4.71,4.57,4.34',
    'P18|C|4.96,4.77,5.47,4.76,5.24,5.23,4.33,5.10,4.72,5.06,5.17,4.73,4.60,5.05,4.84,4.73,4.40,4.38,4.86,4.38,4.41,4.84,4.15,4.76,4.50,4.81,4.81,4.64,4.51,4.22,4.75,4.82,4.56,4.64,4.80,4.88,4.55,4.38,4.68,4.74,4.69,4.11,4.84,4.45,4.70,4.67,5.11,4.80,5.26,4.84,4.81,5.08,4.92,4.72,5.03,4.35,4.67,4.60,4.66,4.50,9.40,8.90,4.38,4.72,5.24,4.74,4.52,4.74,4.60,4.07,5.67,4.39,3.97,4.58,4.56,4.18,4.98,5.10,4.47,4.66,4.52,4.37,4.10,4.32,3.94,4.79,4.57,4.09,4.39,4.71,4.51,4.05,4.33,4.11,4.60,4.48,4.62,4.71,4.11,4.88,4.08,4.16,4.47,4.29,3.87,4.32,4.51,4.33,4.56,3.90,4.13,4.63,4.17,3.95,4.08,4.69,4.70,4.56,4.62,4.39',
    'P19|C|4.64,4.80,5.24,4.56,4.88,4.95,4.56,5.25,4.44,4.91,4.86,4.52,5.05,4.59,5.18,4.38,4.44,4.91,4.33,5.19,4.48,3.89,4.05,4.59,4.24,4.74,3.78,4.14,4.45,4.52,4.49,4.36,3.91,4.59,4.44,4.13,4.47,4.41,3.75,4.34,4.95,4.30,4.22,4.15,4.04,4.67,4.72,4.05,4.09,4.73,4.35,4.70,4.46,4.29,4.34,4.56,4.53,4.13,4.37,4.44,4.03,4.60,4.72,4.63,4.56,4.81,4.53,4.26,4.49,4.50,4.65,4.77,4.41,4.30,4.17,4.43,4.70,4.52,4.14,4.47,4.11,4.85,4.56,4.51,4.59,4.47,4.12,4.21,4.99,4.13,4.65,4.78,4.72,4.70,4.20,4.16,4.03,4.63,4.28,4.31,4.52,4.21,4.14,4.69,4.73,4.73,4.58,5.13,4.72,5.12,4.73,4.09,4.74,5.30,4.46,4.34,4.75,4.78,4.45,4.48',
    'P20|C|5.03,5.08,4.71,5.21,4.97,4.76,4.30,4.38,4.73,4.59,4.73,4.65,4.75,4.94,4.44,4.04,4.87,4.64,4.72,4.48,4.75,5.06,4.24,4.63,4.20,4.70,3.94,4.56,4.34,4.23,4.69,4.16,4.59,4.69,4.48,4.42,4.92,4.46,4.64,4.18,3.75,4.02,4.60,4.63,4.21,4.42,4.43,3.77,3.58,4.19,4.25,4.70,4.24,4.39,4.06,4.62,4.32,3.62,4.13,4.25,4.82,4.23,3.98,4.44,4.63,4.86,4.84,4.80,4.75,4.48,4.72,4.64,4.60,4.51,4.61,4.32,4.74,4.83,4.70,4.83,4.23,4.78,5.23,4.81,4.36,4.62,5.08,4.65,4.95,4.98,4.87,4.89,5.37,5.20,4.41,5.57,4.89,4.82,4.84,5.19,5.62,4.95,4.69,5.30,5.49,5.16,4.70,5.21,5.33,5.16,4.63,5.28,5.30,5.52,5.27,5.55,4.92,5.87,5.55,4.96',
    'P21|C|4.80,4.48,4.77,5.32,4.45,4.78,4.79,5.17,4.72,4.50,4.98,4.81,4.27,4.38,4.61,4.65,4.81,5.09,4.45,5.28,4.50,4.85,4.92,4.66,4.79,4.48,4.73,5.14,4.63,4.79,4.52,4.63,4.54,4.95,4.67,4.76,4.74,4.62,4.70,4.35,4.48,5.18,4.96,5.07,5.04,5.04,4.54,4.37,4.75,4.76,4.66,4.55,4.99,4.67,4.72,5.04,4.55,4.21,4.84,4.56,4.73,4.65,5.00,4.81,4.37,4.53,4.36,4.55,4.27,4.10,4.02,4.24,4.18,4.64,4.46,4.97,3.93,4.24,4.23,4.42,4.13,4.45,4.15,4.61,4.49,4.18,3.93,4.41,4.60,3.70,3.88,4.41,4.58,4.68,4.79,4.46,4.41,4.67,4.18,4.03,4.08,3.84,4.86,4.43,3.88,4.53,4.09,4.13,4.19,4.39,3.74,4.24,4.50,4.16,4.79,4.03,4.18,4.03,4.39,4.46',
    'P22|C|5.17,4.37,5.18,4.99,4.53,4.63,4.31,4.95,5.08,4.92,5.19,4.95,4.59,4.64,4.38,4.30,4.24,5.13,4.61,4.97,5.21,5.19,5.15,4.84,4.70,4.57,4.76,5.09,5.16,4.78,4.63,5.15,4.53,4.70,5.34,4.94,5.19,4.72,5.36,4.99,5.03,5.17,5.09,5.54,5.79,4.73,4.72,5.32,4.93,4.56,5.08,5.06,4.99,5.15,5.04,4.81,5.10,4.42,5.03,4.68,5.01,5.27,4.49,5.00,4.27,4.96,4.56,4.89,4.82,4.19,4.61,4.92,4.89,5.00,4.28,4.61,5.13,4.64,4.49,5.44,5.35,4.66,4.97,4.74,4.97,4.69,4.93,4.68,5.10,5.12,4.87,4.47,5.28,5.08,4.67,4.95,4.84,4.87,4.71,4.72,4.98,5.02,4.58,4.21,4.84,4.60,4.67,4.57,4.15,4.92,4.37,4.29,4.95,4.43,4.23,4.20,4.00,4.26,4.92,4.37',
    'P23|C|4.94,5.28,4.43,4.21,4.58,5.06,4.72,5.02,4.95,4.35,4.50,5.04,5.03,4.73,5.07,4.81,5.27,5.34,5.19,4.76,5.08,4.62,5.13,4.79,5.33,4.75,5.02,4.42,5.18,4.77,5.43,5.14,4.66,5.13,4.80,4.36,5.41,4.82,5.10,4.26,5.17,4.50,5.17,5.10,4.73,4.63,4.54,4.93,5.09,4.51,4.64,5.10,4.77,4.61,4.59,4.39,4.80,5.17,4.82,4.80,5.08,4.47,4.66,4.88,4.23,4.95,4.68,4.96,4.46,5.01,4.59,4.51,4.97,4.28,4.80,4.99,4.75,4.62,4.88,4.79,5.26,4.95,4.61,4.50,4.63,4.99,4.45,5.10,5.18,4.54,4.47,4.84,4.54,4.40,5.02,4.74,4.77,4.39,4.80,4.77,4.66,4.69,4.69,4.35,4.48,4.47,5.15,4.58,4.99,4.47,4.40,4.08,4.09,4.57,4.17,4.10,5.25,4.32,4.37,4.03',
    'P24|C|4.84,4.69,4.65,4.42,4.78,4.27,4.71,4.59,4.98,4.35,5.04,4.31,4.85,4.69,4.97,4.53,5.06,4.37,4.81,4.98,5.05,5.31,5.12,4.43,4.73,4.88,4.64,4.65,5.10,5.03,5.28,4.70,4.96,4.82,5.07,4.97,5.25,4.77,4.95,4.49,5.12,4.94,4.31,4.29,4.60,5.06,4.68,4.53,4.65,4.33,4.96,5.83,4.62,4.72,4.97,5.23,4.29,4.46,4.87,4.69,3.97,5.33,5.21,5.39,4.74,4.38,5.04,5.28,4.36,4.73,4.32,4.78,4.08,4.64,4.30,4.73,5.17,5.03,4.92,4.59,4.67,4.68,4.72,4.65,4.68,4.70,4.79,4.19,4.69,4.28,4.86,4.36,4.56,4.77,4.72,4.65,5.02,4.51,4.85,4.78,4.95,4.35,4.36,4.58,4.68,4.13,4.58,5.22,4.66,4.83,4.50,5.03,4.44,4.51,4.69,4.79,4.94,4.47,4.84,4.67');

{ ------------------------------------------------------------------ utils --- }

function SplitChar(const S: string; Sep: Char): TStringArray;
// FPC's TStringHelper.Split is not dependable in objfpc mode, so split here.
var
  i, n, k: Integer;
begin
  SetLength(Result, 0);
  n := 0;
  k := 1;
  for i := 1 to Length(S) do
    if S[i] = Sep then
      begin
        SetLength(Result, n + 1);
        Result[n] := Copy(S, k, i - k);
        Inc(n);
        k := i + 1;
      end;
  SetLength(Result, n + 1);
  Result[n] := Copy(S, k, Length(S) - k + 1);
end;

function TempColor(T: Double): TColor;
begin
  if T > 10 then
    Result := $001818B8
  else if T > SPEC_HI then
    Result := $003060D8
  else if T >= SPEC_LO then
    begin
      // In spec: the closer to an edge, the paler the green.
      if (T > 6.8) or (T < 3.2) then
        Result := $00689A5C
      else
        Result := $00447E3A;
    end
  else if T >= 0 then
    Result := $00C08040
  else
    Result := $00A04820;
end;

{ ------------------------------------------------------------------ files --- }

procedure TLayaColdForm.WriteStarterData(const FileName: string);
var
  fs: TFileStream;
  Buf: UTF8String;
  s: string;
  i, h: Integer;
  f, temps: TStringArray;
begin
  // Reference file: plain UTF-8, no BOM, CRLF line ends, one trailing CRLF.
  s := '# cold chain probe log, 1 row = 1 probe-hour, temp in C' + #13#10;
  s := s + 'probe|zone|hour|temp' + #13#10;
  for i := 0 to High(PROBES) do
    begin
      f := SplitChar(PROBES[i], '|');
      if Length(f) < 3 then
        Continue;
      temps := SplitChar(f[2], ',');
      for h := 0 to High(temps) do
        s := s + f[0] + '|' + f[1] + '|' + IntToStr(h) + '|' + temps[h] + #13#10;
    end;
  Buf := UTF8String(s);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    if Length(Buf) > 0 then
      fs.WriteBuffer(Buf[1], Length(Buf));
  finally
    fs.Free;
  end;
end;

procedure TLayaColdForm.LoadData;
var
  fn, line: string;
  sl: TStringList;
  i, k, h: Integer;
  f, parts: TStringArray;
  j: Integer;
begin
  SetLength(FProbes, 0);
  fn := ExtractFilePath(Application.ExeName) + FBaseName + '_data.csv';
  if not FileExists(fn) then
    WriteStarterData(fn);
  if not FileExists(fn) then
    Exit;
  // 24 fixed rows so the wall never changes shape between runs
  SetLength(FProbes, 24);
  for i := 0 to 23 do
    begin
      FProbes[i].Id := Format('P%.2d', [i + 1]);
      FProbes[i].Zone := 'A';
      SetLength(FProbes[i].Temps, FHours);
      for h := 0 to FHours - 1 do
        FProbes[i].Temps[h] := 4.8;
    end;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(fn);
    for i := 0 to sl.Count - 1 do
      begin
        line := Trim(sl[i]);
        // FPC keeps a UTF-8 BOM in the first line; strip it or the header
        // check below silently turns into a data row.
        while (Length(line) >= 3) and (line[1] = #$EF) and (line[2] = #$BB) and
          (line[3] = #$BF) do
          begin
            Delete(line, 1, 3);
            line := Trim(line);
          end;
        if (line = '') or (line[1] = '#') then
          Continue;
        f := SplitChar(line, '|');
        if Length(f) < 4 then
          Continue;
        if SameText(Trim(f[0]), 'probe') then
          Continue;
        parts := SplitChar(Trim(f[0]), 'P');
        j := 0;
        if Length(parts) > 1 then
          j := StrToIntDef(Trim(parts[1]), 1)
        else
          j := StrToIntDef(Trim(f[0]), 1);
        k := j - 1;
        h := StrToIntDef(Trim(f[2]), -1);
        if (k < 0) or (k > 23) or (h < 0) or (h >= FHours) then
          Continue;
        FProbes[k].Zone := Trim(f[1]);
        FProbes[k].Temps[h] := StrToFloatDef(StringReplace(Trim(f[3]), ',', '.', [rfReplaceAll]), 4.8);
      end;
  finally
    sl.Free;
  end;
end;

{ ------------------------------------------------------------------ form --- }

procedure TLayaColdForm.FormCreate(Sender: TObject);
begin
  FBaseName := ChangeFileExt(ExtractFileName(Application.ExeName), '');
  FServiceReady := False;
  FAttachTried := False;
  FAttachPending := False;
  FClosing := False;
  FSelfDone := False;
  FScreenSaved := False;
  FStartTick := GetTickCount;
  FLayaPick := '';
  FLayaWhy := '';
  FTopProb := 0;
  FHours := 120;
  FWindow := 96;
  FOffset := 24;
  FSel := 6;
  FSelfTest := FindCmdLineSwitch('selftest');

  FLog := TLayaRunLog.Create(ExtractFilePath(Application.ExeName) + FBaseName + '_run.log');
  FLog.Section('start-up');
  FLog.Write_('exe        : ' + Application.ExeName);
  FLog.Write_('selftest   : ' + BoolToStr(FSelfTest, True));

  FRunner := TLayaRunner.Create;
  FClient := nil;
  FManager := nil;
  FStates := TStringList.Create;
  FQuestions := nil;
  mmoLog.Lines.Clear;

  LoadData;
  FLog.Write_(Format('data       : %d probes x %d hours from %s_data.csv',
    [Length(FProbes), FHours, FBaseName]));

  FConfig := LayaLoadServiceConfig(ExtractFilePath(Application.ExeName) + FBaseName + '_service.json');
  lblService.Caption := '服务：尚未连接（' + FConfig.Endpoint + '）';
  FLog.Write_('endpoint   : ' + FConfig.Endpoint);

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 100;
  FTimer.OnTimer := @TimerTick;
  FTimer.Enabled := True;

  Scan;
  LogLine(Format('wall       : %d probes, %d hours, window h%d..h%d',
    [Length(FProbes), FHours, FOffset, FOffset + FWindow - 1]));
  sbMain.SimpleText := Format('窗口 h%d–h%d　烤面包机式巡检：点一行看曲线，点【扫描】派工',
    [FOffset, FOffset + FWindow - 1]);
end;

procedure TLayaColdForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if FClosing then
    Exit;
  FClosing := True;
  try
    try
      SaveScreenshot;
    except
      on E: Exception do
        LogLine('screen error: ' + E.Message);
    end;
    try
      SaveStatsCsv;
    except
      on E: Exception do
        LogLine('stats error: ' + E.Message);
    end;
    if (FClient <> nil) and FClient.Connected then
      FClient.Disconnect;
  except
    on E: Exception do
      LogLine('close error: ' + E.ClassName + ': ' + E.Message);
  end;
  FLog.Write_('log closed, ' + IntToStr(FLog.Lines) + ' lines');
  if FSelfTest then
    Halt(0);
end;

procedure TLayaColdForm.FormDestroy(Sender: TObject);
begin
  if FTimer <> nil then
    FreeAndNil(FTimer);
  if FRunner <> nil then
    FreeAndNil(FRunner);
  if FClient <> nil then
    FreeAndNil(FClient);
  if FManager <> nil then
    FreeAndNil(FManager);
  FreeAndNil(FStates);
  if FQuestions <> nil then
    FreeAndNil(FQuestions);
  if FLog <> nil then
    FreeAndNil(FLog);
end;

procedure TLayaColdForm.FormResize(Sender: TObject);
begin
  if Length(FProbes) > 0 then
    begin
      DrawWall;
      DrawCurve;
    end;
end;

procedure TLayaColdForm.LogLine(const S: string);
begin
  if FLog <> nil then
    FLog.Write_(S);
  if mmoLog <> nil then
    mmoLog.Lines.Add(Copy(FormatDateTime('hh:nn:ss', Now), 1, 8) + ' ' + S);
end;

// The audit pumps the message queue; one shot only or it re-enters itself and
// the timer nests until the stack dies (exit code 0xC0000409).
procedure TLayaColdForm.TimerTick(Sender: TObject);
begin
  if FSelfTest and (not FSelfDone) and (GetTickCount - FStartTick > 1500) then
    begin
      FSelfDone := True;
      FSel := 6;
      Scan;
      DrawWall;
      DrawCurve;
      LogLine(Format('selftest   : compliance %.2f%% alarms %d out %d worst_mkt %.2f',
        [FCompliance * 100, FAlarmProbes, FOutCells, FWorstMkt]));
      if Length(FAlarms) > 0 then
        LogLine(Format('selftest   : worst %s %s peak %.1f run %dh mkt %.2f',
          [FProbes[FAlarms[0].Probe].Id, FAlarms[0].Kind, FAlarms[0].Peak,
           FAlarms[0].RunHours, FAlarms[0].Mkt]));
      LogLine('selftest   : wide + narrow snapshots, then closing');
      LayaAuditLayout(Self, FBaseName, 1100);
      SaveScreenshot;
      SaveStatsCsv;
      Close;
    end;
end;

{ --------------------------------------------------------------- service --- }

procedure TLayaColdForm.AttachService;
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

procedure TLayaColdForm.AttachWork;
var
  msg: TPascalString;
  ok: Boolean;
begin
  msg := '';
  ok := False;
  try
    if FClient.Connect then
      ok := True
    else if FManager <> nil then
      ok := FManager.Attach(msg) and FClient.Connect;
  except
    ok := False;
  end;
  FServiceReady := ok;
  if msg = '' then
    msg := 'no message';
  FLayaWhy := string(msg);
end;

procedure TLayaColdForm.AttachDone;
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

procedure TLayaColdForm.btnConnectClick(Sender: TObject);
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  FAttachPending := True;
  AttachService;
  TLayaBusy.Show(Self, '正在连接…', '只连服务，不阻塞窗口');
  FRunner.Start(@AttachWork, @AttachDone);
end;

{ ----------------------------------------------------------------- maths --- }

function TLayaColdForm.ProbeMkt(i: Integer): Double;
// Mean kinetic temperature: the single constant temperature that would age
// the product as much as the real profile. Arrhenius, dH = 83.144 kJ/mol.
const
  DH = 83144.0;
  R = 8.314;
var
  h, n: Integer;
  s, t: Double;
begin
  Result := 0;
  if (i < 0) or (i > High(FProbes)) then Exit;
  s := 0;
  n := 0;
  for h := FOffset to Min(FHours - 1, FOffset + FWindow - 1) do
    begin
      t := FProbes[i].Temps[h] + 273.15;
      if t < 200 then Continue;
      s := s + Exp(-DH / (R * t));
      Inc(n);
    end;
  if n = 0 then Exit;
  s := s / n;
  if s <= 0 then Exit;
  // MKT = dH / (R * -ln(mean exp(-dH/(R T)))) in Kelvin
  Result := DH / (R * (-Ln(s))) - 273.15;
end;

function TLayaColdForm.WorstAlarm: Integer;
var
  i, best: Integer;
  bestScore, score: Double;
begin
  Result := -1;
  best := -1;
  bestScore := -1;
  for i := 0 to High(FAlarms) do
    begin
      score := (FAlarms[i].Peak - SPEC_HI) * 2 + FAlarms[i].RunHours * 3;
      if score > bestScore then
        begin
          bestScore := score;
          best := i;
        end;
    end;
  Result := best;
end;

function TLayaColdForm.Sev(const A: TAlarm): Double;
begin
  if A.Kind = '' then
    begin
      Result := 0;
      Exit;
    end;
  if A.Kind = '高温' then
    Result := (A.Peak - SPEC_HI) * 2 + A.RunHours * 3
  else
    Result := (SPEC_LO - A.Peak) * 2 + A.RunHours * 3;
end;

function TLayaColdForm.PrioFor(const A: TAlarm): string;
begin
  if A.Kind = '高温' then
    begin
      if (A.Peak >= 10.0) and (A.RunHours >= 2) then
        begin
          Result := 'p1';
          Exit;
        end;
      if (A.Peak >= 10.0) or ((A.Peak >= SPEC_HI) and (A.RunHours >= 2)) then
        begin
          Result := 'p2';
          Exit;
        end;
      Result := 'p3';
      Exit;
    end;
  // Cold side: a near-freeze is treated as hard as a hot excursion.
  if (A.Peak <= 1.0) and (A.RunHours >= 3) then
    begin
      Result := 'p1';
      Exit;
    end;
  if (A.Peak < SPEC_LO) and (A.RunHours >= 2) then
    begin
      Result := 'p2';
      Exit;
    end;
  Result := 'p3';
end;

function TLayaColdForm.LocalPriority: string;
var
  w: Integer;
begin
  Result := 'p3';
  w := WorstAlarm;
  if w < 0 then Exit;
  Result := PrioFor(FAlarms[w]);
end;

function TLayaColdForm.PrioText(const P: string): string;
begin
  if P = 'p1' then
    Result := 'P1 立即隔离并复核'
  else if P = 'p2' then
    Result := 'P2 当班复核'
  else
    Result := 'P3 记录观察';
end;

procedure TLayaColdForm.Scan;
var
  i, h, outH, run, bestRun: Integer;
  t, kHot, kCold, kPeak: Double;
  kKind: string;
  nCells, nOk: Integer;
  kMkt: Double;
  tmp: TAlarm;
  a, b: Integer;
begin
  SetLength(FAlarms, 0);
  nCells := 0;
  nOk := 0;
  FOutCells := 0;
  FAlarmProbes := 0;
  FWorstMkt := 0;
  for i := 0 to High(FProbes) do
    begin
      outH := 0;
      run := 0;
      bestRun := 0;
      kHot := -999;
      kCold := 999;
      kPeak := 0;
      kKind := '';
      for h := FOffset to Min(FHours - 1, FOffset + FWindow - 1) do
        begin
          t := FProbes[i].Temps[h];
          Inc(nCells);
          if (t >= SPEC_LO) and (t <= SPEC_HI) then
            Inc(nOk)
          else
            begin
              Inc(outH);
              Inc(FOutCells);
              if t > kHot then kHot := t;
              if t < kCold then kCold := t;
            end;
          if (t < SPEC_LO) or (t > SPEC_HI) then
            begin
              Inc(run);
              if run > bestRun then bestRun := run;
            end
          else
            run := 0;
        end;
      if outH > 0 then
        begin
          Inc(FAlarmProbes);
          kMkt := ProbeMkt(i);
          if kMkt > FWorstMkt then FWorstMkt := kMkt;
          // Report the side that was actually violated.
          if kHot > SPEC_HI then
            begin
              kKind := '高温';
              kPeak := kHot;
            end
          else
            begin
              kKind := '低温';
              kPeak := kCold;
            end;
          SetLength(FAlarms, Length(FAlarms) + 1);
          with FAlarms[High(FAlarms)] do
            begin
              Probe := i;
              Kind := kKind;
              Peak := kPeak;
              OutHours := outH;
              RunHours := bestRun;
              Mkt := kMkt;
              Prio := '';
            end;
        end;
    end;
  if nCells > 0 then
    FCompliance := nOk / nCells
  else
    FCompliance := 0;

  // Worst first; ties keep probe order so the list is stable between runs.
  for a := 0 to High(FAlarms) - 1 do
    for b := a + 1 to High(FAlarms) do
      if Sev(FAlarms[b]) > Sev(FAlarms[a]) then
        begin
          tmp := FAlarms[a];
          FAlarms[a] := FAlarms[b];
          FAlarms[b] := tmp;
        end;

  for a := 0 to High(FAlarms) do
    FAlarms[a].Prio := PrioFor(FAlarms[a]);

  lstAlarm.Items.BeginUpdate;
  try
    lstAlarm.Items.Clear;
    for a := 0 to High(FAlarms) do
      lstAlarm.Items.Add(Format('%s %s %4.1f°C %dh  MKT%4.1f  %s',
        [FProbes[FAlarms[a].Probe].Id, FAlarms[a].Kind,
         FAlarms[a].Peak, FAlarms[a].RunHours,
         FAlarms[a].Mkt, Copy(PrioText(FAlarms[a].Prio), 1, 2)]));
  finally
    lstAlarm.Items.EndUpdate;
  end;

  UpdateKpi;
  DrawWall;
  DrawCurve;
end;

procedure TLayaColdForm.UpdateKpi;
var
  h: Integer;
  mx: Double;
begin
  mx := -999;
  for h := FOffset to Min(FHours - 1, FOffset + FWindow - 1) do
    if FProbes[FSel].Temps[h] > mx then mx := FProbes[FSel].Temps[h];
  lblComp.Caption := Format('%.2f%%', [FCompliance * 100]);
  if FCompliance > 0.995 then
    lblComp.Font.Color := CL_OK
  else
    lblComp.Font.Color := CL_WARN;
  lblAlarmCnt.Caption := Format('%d 个探头 / %d 小时', [FAlarmProbes, FOutCells]);
  lblMkt.Caption := Format('%.1f °C', [FWorstMkt]);
  if FWorstMkt > SPEC_HI then
    lblMkt.Font.Color := CL_HOT
  else
    lblMkt.Font.Color := CL_OK;
  lblCurveCap.Caption := Format('选中探头 %s（%s 区）· %d 小时曲线   MKT %.1f°C   峰值 %.1f°C',
    [FProbes[FSel].Id, FProbes[FSel].Zone, FWindow, ProbeMkt(FSel), mx]);
end;

{ ----------------------------------------------------------------- charts -- }

procedure TLayaColdForm.DrawWall;
var
  bmp: TBitmap;
  w, h, x0, y0, cw, rh, i, j, px, py: Integer;
  t: Double;
begin
  if (imgWall = nil) or (imgWall.ClientWidth < 100) then Exit;
  if Length(FProbes) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgWall.ClientWidth;
    bmp.Height := imgWall.ClientHeight;
    w := bmp.Width;
    h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 58;
    y0 := 18;
    cw := (w - x0 - 12) div FWindow;
    rh := (h - y0 - 40) div 24;
    if cw < 3 then cw := 3;
    if rh < 6 then rh := 6;

    for i := 0 to 23 do
      for j := 0 to FWindow - 1 do
        begin
          if FOffset + j >= FHours then Continue;
          t := FProbes[i].Temps[FOffset + j];
          px := x0 + j * cw;
          py := y0 + i * rh;
          bmp.Canvas.Brush.Style := bsSolid;
          bmp.Canvas.Brush.Color := TempColor(t);
          bmp.Canvas.FillRect(Rect(px, py, px + cw, py + rh));
        end;
    bmp.Canvas.Brush.Style := bsClear;

    // Every 6 hours a hairline, so the eye can count without labels everywhere.
    bmp.Canvas.Pen.Color := $00E8E8E8;
    for j := 0 to FWindow div 6 do
      begin
        px := x0 + j * 6 * cw;
        bmp.Canvas.MoveTo(px, y0);
        bmp.Canvas.LineTo(px, y0 + 24 * rh);
      end;

    // Selected probe frame.
    bmp.Canvas.Pen.Color := CL_ACC;
    bmp.Canvas.Pen.Width := 2;
    bmp.Canvas.Brush.Style := bsClear;
    bmp.Canvas.Rectangle(x0, y0 + FSel * rh, x0 + FWindow * cw, y0 + (FSel + 1) * rh);
    bmp.Canvas.Pen.Width := 1;

    bmp.Canvas.Font.Name := 'Consolas';
    bmp.Canvas.Font.Size := 7;
    bmp.Canvas.Font.Color := CL_INK;
    for i := 0 to 23 do
      bmp.Canvas.TextOut(6, y0 + i * rh + (rh - 11) div 2, FProbes[i].Id);

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for j := 0 to FWindow div 12 do
      bmp.Canvas.TextOut(x0 + j * 12 * cw + 1, y0 + 24 * rh + 3,
        Format('h%d', [FOffset + j * 12]));

    bmp.Canvas.TextOut(x0, h - 14, '每小格=1 小时；每 6 小时一根细线；橙框=当前选中探头');
    imgWall.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

procedure TLayaColdForm.DrawCurve;
var
  bmp: TBitmap;
  w, h, x0, y0, pw, ph, j, px, py, py2: Integer;
  t, vmin, vmax: Double;
begin
  if (imgCurve = nil) or (imgCurve.ClientWidth < 100) then Exit;
  if Length(FProbes) = 0 then Exit;
  bmp := TBitmap.Create;
  try
    bmp.Width := imgCurve.ClientWidth;
    bmp.Height := imgCurve.ClientHeight;
    w := bmp.Width;
    h := bmp.Height;
    bmp.Canvas.Brush.Color := clWhite;
    bmp.Canvas.FillRect(Rect(0, 0, w, h));
    bmp.Canvas.Brush.Style := bsClear;

    x0 := 48;
    y0 := 14;
    pw := w - 64;
    ph := h - 42;
    vmin := -2;
    vmax := 14;

    // Spec band 2..8 C first, then the out-of-spec shoulders.
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := $00EAF7EC;
    py := y0 + Round((vmax - SPEC_HI) / (vmax - vmin) * ph);
    py2 := y0 + Round((vmax - SPEC_LO) / (vmax - vmin) * ph);
    bmp.Canvas.FillRect(Rect(x0, py, x0 + pw, py2));
    bmp.Canvas.Brush.Color := $00F0F4FB;
    bmp.Canvas.FillRect(Rect(x0, y0, x0 + pw, py));
    bmp.Canvas.Brush.Style := bsClear;

    bmp.Canvas.Pen.Color := CL_AXIS;
    bmp.Canvas.MoveTo(x0, y0);
    bmp.Canvas.LineTo(x0, y0 + ph);
    bmp.Canvas.MoveTo(x0, y0 + ph);
    bmp.Canvas.LineTo(x0 + pw, y0 + ph);

    bmp.Canvas.Font.Name := 'Consolas';
    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for j := 0 to 4 do
      begin
        t := vmin + (vmax - vmin) * j / 4;
        py := y0 + Round((vmax - t) / (vmax - vmin) * ph);
        bmp.Canvas.Pen.Color := $00E0E0E0;
        bmp.Canvas.MoveTo(x0, py);
        bmp.Canvas.LineTo(x0 + pw, py);
        bmp.Canvas.TextOut(4, py - 8, Format('%.0f', [t]));
      end;

    bmp.Canvas.Pen.Color := CL_ACC;
    bmp.Canvas.Pen.Width := 2;
    for j := 0 to FWindow - 1 do
      begin
        if FOffset + j >= FHours then Break;
        t := FProbes[FSel].Temps[FOffset + j];
        px := x0 + j * pw div (FWindow - 1);
        py := y0 + Round((vmax - t) / (vmax - vmin) * ph);
        if j = 0 then
          bmp.Canvas.MoveTo(px, py)
        else
          bmp.Canvas.LineTo(px, py);
      end;
    bmp.Canvas.Pen.Width := 1;

    // Out-of-spec points marked, so a 1-hour spike is not lost inside the line.
    bmp.Canvas.Brush.Style := bsSolid;
    bmp.Canvas.Brush.Color := CL_HOT;
    for j := 0 to FWindow - 1 do
      begin
        if FOffset + j >= FHours then Break;
        t := FProbes[FSel].Temps[FOffset + j];
        if (t < SPEC_LO) or (t > SPEC_HI) then
          begin
            px := x0 + j * pw div (FWindow - 1);
            py := y0 + Round((vmax - t) / (vmax - vmin) * ph);
            bmp.Canvas.Rectangle(px - 2, py - 2, px + 2, py + 2);
          end;
      end;
    bmp.Canvas.Brush.Style := bsClear;

    bmp.Canvas.Font.Size := 8;
    bmp.Canvas.Font.Color := CL_MUTE;
    for j := 0 to 7 do
      bmp.Canvas.TextOut(x0 + j * pw div 8, h - 16, Format('h%d', [FOffset + j * 12]));
    bmp.Canvas.TextOut(x0 + 4, y0 + 2, '绿带 = 2–8°C 合规区；红点 = 超限小时');
    imgCurve.Picture.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

{ ------------------------------------------------------------------ mouse -- }

procedure TLayaColdForm.WallMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  x0, y0, rh, idx: Integer;
begin
  if Length(FProbes) = 0 then Exit;
  x0 := 58;
  y0 := 18;
  rh := (imgWall.ClientHeight - y0 - 40) div 24;
  if rh < 6 then rh := 6;
  if (X < x0) or (Y < y0) then Exit;
  idx := (Y - y0) div rh;
  if (idx < 0) or (idx > 23) then Exit;
  FSel := idx;
  DrawWall;
  UpdateKpi;
  DrawCurve;
  LogLine(Format('select     : %s zone %s, peak %.1f, mkt %.1f',
    [FProbes[FSel].Id, FProbes[FSel].Zone,
     FProbes[FSel].Temps[FOffset], ProbeMkt(FSel)]));
end;

procedure TLayaColdForm.btnStepClick(Sender: TObject);
begin
  if FOffset + 1 + FWindow > FHours then
    FOffset := 0
  else
    Inc(FOffset);
  Scan;
  LogLine(Format('window     : h%d..h%d', [FOffset, FOffset + FWindow - 1]));
  sbMain.SimpleText := Format('窗口 h%d–h%d', [FOffset, FOffset + FWindow - 1]);
end;

{ ------------------------------------------------------------------ laya --- }

procedure TLayaColdForm.btnScanClick(Sender: TObject);
var
  w, i, cnt: Integer;
  state: string;
  id2, kind2: string;
  peak2, mkt2: Double;
  run2, out2: Integer;
begin
  if (FRunner <> nil) and FRunner.Busy then Exit;
  if FAttachPending then Exit;
  Scan;
  if not FServiceReady then
    begin
      lblAdvice.Caption := '服务没连上：先点【连接服务】。墙、曲线、MKT 都是本机算的，' +
        '但处置优先级要模型读摘要。本机规则结论：' + PrioText(LocalPriority);
      Exit;
    end;
  w := WorstAlarm;
  if w < 0 then
    begin
      lblAdvice.Caption := '这个窗口没有超限探头，不需要处置建议。';
      Exit;
    end;

  cnt := 0;
  for i := 0 to High(FAlarms) do
    if FAlarms[i].Prio = 'p1' then Inc(cnt);

  // Second worst probe, described explicitly so the sentence stays readable.
  if Length(FAlarms) > 1 then
    begin
      id2 := FProbes[FAlarms[1].Probe].Id;
      kind2 := FAlarms[1].Kind;
      peak2 := FAlarms[1].Peak;
      run2 := FAlarms[1].RunHours;
      out2 := FAlarms[1].OutHours;
      mkt2 := FAlarms[1].Mkt;
    end
  else
    begin
      id2 := 'none';
      kind2 := 'none';
      peak2 := 0;
      run2 := 0;
      out2 := 0;
      mkt2 := 0;
    end;

  state := Format(
    'Cold-chain monitoring wall, 24 probes, %.0f-%.0f C spec, %d-hour window. ' +
    '%d probes and %d probe-hours are out of spec; compliance %.2f%%. ' +
    'Worst probe %s in zone %s: %s excursion, peak %.1f C, %d consecutive hours out, ' +
    '%d hours out in total, mean kinetic temperature %.1f C. ' +
    'Second worst %s: %s, peak %.1f C, %d consecutive hours out, %d hours out, mkt %.1f C. ' +
    'Dispatch options: p1 isolate the batch and re-inspect immediately, ' +
    'p2 review during the current shift, p3 log it and keep watching. ' +
    'Pick the priority for the worst probe.',
    [SPEC_LO, SPEC_HI, FWindow, FAlarmProbes, FOutCells, FCompliance * 100,
     FProbes[FAlarms[w].Probe].Id, FProbes[FAlarms[w].Probe].Zone,
     FAlarms[w].Kind, FAlarms[w].Peak, FAlarms[w].RunHours, FAlarms[w].OutHours,
     FAlarms[w].Mkt, id2, kind2, peak2, run2, out2, mkt2]);

  FreeAndNil(FStates);
  FStates := TStringList.Create;
  FStates.Add(state);
  FreeAndNil(FQuestions);
  FQuestions := TZ_JsonObject.Create;
  LayaAddChoice(FQuestions, 'policy',
    'Pick the dispatch priority for the worst probe. Weigh peak temperature and ' +
    'consecutive hours, not the tone of the report.');
  LayaChoiceOption(FQuestions.O['policy'], 'p1', 'Isolate the batch and re-inspect now');
  LayaChoiceOption(FQuestions.O['policy'], 'p2', 'Review during the current shift');
  LayaChoiceOption(FQuestions.O['policy'], 'p3', 'Log it and keep watching');

  LogLine(Format('scan       : alarms=%d p1=%d worst=%s peak=%.1f run=%dh mkt=%.1f',
    [FAlarmProbes, cnt, FProbes[FAlarms[w].Probe].Id, FAlarms[w].Peak,
     FAlarms[w].RunHours, FAlarms[w].Mkt]));
  lblAdvice.Caption := '（laya 正在读报警摘要…）';
  TLayaBusy.Show(Self, '正在判优先级…', '模型读报警摘要，给一个候选');
  FRunner.Start(@AdviceWork, @AdviceDone);
end;

procedure TLayaColdForm.AdviceWork;
begin
  try
    FBatch := FClient.PredictBatch(FStates, FQuestions, '', 1, 'ask');
  except
    on E: Exception do
      FLayaWhy := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaColdForm.AdviceDone;
var
  a: TLayaAnswer;
  res: TLayaResult;
  key, local: string;
  p: Double;
begin
  TLayaBusy.Hide(Self);
  key := '';
  p := 0;
  if FBatch.Ok and (FBatch.Count > 0) then
    begin
      res := FBatch.Item(0);
      if res.Ok then
        begin
          a := res.Answer('policy');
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

  local := LocalPriority;
  if key = '' then
    begin
      if Length(FAlarms) > 0 then
        lblAdvice.Caption := '模型没给出结论。本机规则：' + PrioText(local) +
          Format('（最差探头峰值 %.1f°C，连续 %d 小时）',
            [FAlarms[0].Peak, FAlarms[0].RunHours])
      else
        lblAdvice.Caption := '模型没给出结论。本机规则：' + PrioText(local);
      Exit;
    end;
  if key = local then
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + LineEnding +
      '本机规则：%s' + LineEnding +
      '→ 两者一致。按这个优先级派工。',
      [PrioText(key), p * 100, PrioText(local)])
  else
    lblAdvice.Caption := Format(
      'laya 候选：%s %.0f%%' + LineEnding +
      '本机规则：%s' + LineEnding +
      '→ 不吻合（模型只给 %.0f%%）。以规则为准：%s。' + LineEnding +
      '峰值与连续时长是硬指标，措辞不改变货损。',
      [PrioText(key), p * 100, PrioText(local), p * 100, PrioText(local)]);
  LogLine(Format('verdict    : local=%s laya=%s p=%.2f', [local, key, p]));
end;

{ ------------------------------------------------------------------ files -- }

procedure TLayaColdForm.SaveStatsCsv;
var
  sl: TStringList;
  i: Integer;
  fn: string;
begin
  sl := TStringList.Create;
  try
    sl.Add('metric|value');
    sl.Add(Format('probes|%d', [Length(FProbes)]));
    sl.Add(Format('window|h%d-h%d', [FOffset, FOffset + FWindow - 1]));
    sl.Add(Format('compliance_pct|%.2f', [FCompliance * 100]));
    sl.Add(Format('alarm_probes|%d', [FAlarmProbes]));
    sl.Add(Format('out_cells|%d', [FOutCells]));
    sl.Add(Format('worst_mkt|%.2f', [FWorstMkt]));
    sl.Add('probe|zone|kind|peak|out_hours|run_hours|mkt|prio');
    for i := 0 to High(FAlarms) do
      sl.Add(Format('%s|%s|%s|%.1f|%d|%d|%.2f|%s',
        [FProbes[FAlarms[i].Probe].Id, FProbes[FAlarms[i].Probe].Zone, FAlarms[i].Kind,
         FAlarms[i].Peak, FAlarms[i].OutHours, FAlarms[i].RunHours,
         FAlarms[i].Mkt, FAlarms[i].Prio]));
    sl.Add('local_priority|' + LocalPriority);
    sl.Add('laya_pick|' + FLayaPick);
    sl.Add(Format('laya_prob|%.3f', [FTopProb]));
    sl.LineBreak := #13#10;
    fn := ChangeFileExt(Application.ExeName, '') + '_stats.csv';
    LayaWriteUtf8File(fn, sl.Text);
    FLog.Write_('stats.csv  : ' + ExtractFileName(fn));
  finally
    sl.Free;
  end;
end;

procedure TLayaColdForm.SaveScreenshot;
var
  fn: string;
begin
  if FScreenSaved then Exit;
  FScreenSaved := True;
  fn := ChangeFileExt(Application.ExeName, '') + '_screen.png';
  if LayaCaptureForm(Self, fn) then
    FLog.Write_('screenshot : ' + ExtractFileName(fn))
  else
    FLog.Write_('screenshot : FAILED');
end;

end.
