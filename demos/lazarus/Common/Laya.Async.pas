unit Laya.Async;
// ============================================================================
//  Laya.Async - run one slow job off the GUI thread.
//
//  A laya call is a blocking round trip: 1-2 s for one predict, tens of
//  seconds for a batch. Doing that on the window's thread is what made the
//  demos look frozen while they worked. The pattern every demo uses now is:
//
//      if FRunner.Busy then Exit;         // one job at a time
//      FState := ...;  FQuestions := ...; // cheap input gathering, main thread
//      ShowBusy('正在判定…');
//      FRunner.Start(DoWork, DoDone);     // DoWork: service I/O only
//                                         // DoDone: main thread, paints
//
//  Contracts:
//  * Start is called on the main thread; Work runs on a worker thread and must
//    touch the client and local data only - never a control;
//  * Done runs on the main thread through TThread.Synchronize, with Busy still
//    True, so it may update controls and then the runner clears Busy;
//  * Tick (from the form's timer) releases the thread object after it has
//    terminated. Freeing it from inside Synchronize would deadlock, so the
//    runner keeps the object until the next tick;
//  * WaitIdle pumps the synchronise queue while it waits. It is the only safe
//    way to wait from the main thread: a plain WaitFor would deadlock against
//    a worker that is inside Synchronize.
//
//  The unit is widget-set free so it can live in X:\laya and be shared by VCL,
//  FMX and LCL forms alike.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes;

type
  TLayaAsyncProc = procedure of object;

  TLayaWorker = class(TThread)
  private
    FWork: TLayaAsyncProc;
    FDone: TLayaAsyncProc;
    FError: string;
    FElapsedMS: Cardinal;
    procedure RunWork;
  protected
    procedure Execute; override;
  public
    constructor Create(Work, Done: TLayaAsyncProc);
    property Error: string read FError;
    property ElapsedMS: Cardinal read FElapsedMS;
  end;

  { Owns at most one running worker. A form keeps one of these for its whole
    life.

    A finished worker cannot free itself: its completion callback runs inside
    Synchronize, that is, inside the worker's own Execute. Retired workers are
    therefore parked in a list and released from Tick (the form's timer), and
    Busy is cleared *before* the caller's Done runs so that Done may start the
    next job - the self-tests attach and then immediately run, which is exactly
    that chain. }
  TLayaRunner = class
  private
    FWorker: TLayaWorker;
    FRetired: TList;
    FBusy: Boolean;
    FLastError: string;
    FLastElapsedMS: Cardinal;
    FUserDone: TLayaAsyncProc;
    procedure JobFinished;
  public
    constructor Create;
    destructor Destroy; override;
    { False when a job is already running; the caller should simply ignore the
      click in that case. }
    function Start(Work, Done: TLayaAsyncProc): Boolean;
    { Release finished workers. Call from the form's timer. }
    procedure Tick;
    { Wait for the job, pumping its Synchronize calls. True when idle. }
    function WaitIdle(MaxMs: Integer): Boolean;
    property Busy: Boolean read FBusy;
    property LastError: string read FLastError;
    property LastElapsedMS: Cardinal read FLastElapsedMS;
  end;

implementation

uses
  {$IFDEF MSWINDOWS}Windows{$ELSE}DateUtils{$ENDIF};

function NowTick: Cardinal;
begin
  {$IFDEF MSWINDOWS}
  Result := GetTickCount;
  {$ELSE}
  Result := Cardinal(GetTickCount64);
  {$ENDIF}
end;

constructor TLayaWorker.Create(Work, Done: TLayaAsyncProc);
begin
  // Not FreeOnTerminate: the runner frees it from the main thread in Tick,
  // after Execute has returned, so no Synchronize callback can land in a
  // half-freed object.
  inherited Create(True);
  FreeOnTerminate := False;
  FWork := Work;
  FDone := Done;
  FError := '';
  FElapsedMS := 0;
end;

procedure TLayaWorker.RunWork;
begin
  try
    if Assigned(FWork) then
      FWork();
  except
    // A raise inside a service call must not kill the thread silently: the
    // done handler reads Error and shows it in the status line.
    on E: Exception do
      FError := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLayaWorker.Execute;
var
  t0: Cardinal;
begin
  t0 := NowTick;
  RunWork;
  FElapsedMS := NowTick - t0;
  if (not Terminated) and Assigned(FDone) then
    Synchronize(FDone);
end;

constructor TLayaRunner.Create;
begin
  inherited Create;
  FRetired := TList.Create;
end;

destructor TLayaRunner.Destroy;
var
  i: Integer;
begin
  if FWorker <> nil then
    begin
      // A form closing under a running job: pumping keeps a worker that is
      // already inside Synchronize from deadlocking the teardown.
      WaitIdle(3000);
      if FWorker <> nil then
        begin
          FWorker.Terminate;
          FWorker.Free;
          FWorker := nil;
        end;
    end;
  for i := 0 to FRetired.Count - 1 do
    TLayaWorker(FRetired[i]).Free;
  FRetired.Free;
  inherited Destroy;
end;

procedure TLayaRunner.JobFinished;
var
  finished: TLayaWorker;
begin
  finished := FWorker;
  FWorker := nil;
  if finished <> nil then
    begin
      FLastError := finished.Error;
      FLastElapsedMS := finished.ElapsedMS;
      // Park it: Execute has not returned yet, this callback is running on it.
      FRetired.Add(finished);
    end
  else
    begin
      FLastError := '';
      FLastElapsedMS := 0;
    end;

  // Busy is cleared first on purpose: the done handler may start the next job
  // (attach -> run), and that must not be refused as "one job at a time".
  FBusy := False;
  if Assigned(FUserDone) then
    try
      FUserDone();
    except
      // A raise inside the paint half must not take the worker thread down
      // with an unhandled exception; LastError carries it to the next tick.
      on E: Exception do
        FLastError := E.ClassName + ': ' + E.Message;
    end;
end;

function TLayaRunner.Start(Work, Done: TLayaAsyncProc): Boolean;
begin
  Result := False;
  if FBusy then
    Exit;
  Tick;
  FUserDone := Done;
  FBusy := True;
  FLastError := '';
  FWorker := TLayaWorker.Create(Work, JobFinished);
  FWorker.Start;
  Result := True;
end;

procedure TLayaRunner.Tick;
var
  i: Integer;
begin
  i := 0;
  while i < FRetired.Count do
    if TLayaWorker(FRetired[i]).Finished then
      begin
        TLayaWorker(FRetired[i]).Free;
        FRetired.Delete(i);
      end
    else
      Inc(i);
end;

function TLayaRunner.WaitIdle(MaxMs: Integer): Boolean;
var
  t0: Cardinal;
begin
  t0 := NowTick;
  while (FBusy or (FWorker <> nil)) and (NowTick - t0 < Cardinal(MaxMs)) do
    begin
      CheckSynchronize(20);
      Sleep(5);
    end;
  Tick;
  Result := FWorker = nil;
end;

end.
