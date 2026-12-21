unit Laya.Service.Manager;
// ============================================================================
//  Laya.Service.Manager - find, start and stop the Python laya service.
//
//  A demo may be launched on a machine where the service is not running yet.
//  The manager gives the demo a two-line ritual:
//
//      Mgr := TLayaServiceManager.Create(Config);
//      if not Mgr.EnsureRunning(Msg) then ShowError(Msg);
//
//  EnsureRunning pings the mesh; when the ping fails it launches
//
//      <python> -m layaservice --endpoint <endpoint>
//
//  with Z.ShellRunner, working directory <root>\py, window hidden, and then
//  polls until the service answers (a cold start also loads torch, so the
//  default budget is 45 s).
//
//  Why a config file and not a compiled-in path: the demo executables live in
//  S:\LayaPascal_Demo\Binary while the support library lives on X:. A path
//  from one drive to another cannot be relative, so the machine-specific pair
//  (python interpreter, library root) is kept in one small JSON file next to
//  the exe - <exe name>_service.json - created on first run and editable by
//  hand. The exe itself still reads nothing but files in its own directory.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Json, Z.UnicodeMixedLib, Z.ListEngine,
  Z.ShellRunner, lingofuse_helper,
  Laya.Types, Laya.Json, Laya.Protocol, Laya.Client;

type
  { Everything needed to launch and reach the service. }
  TLayaServiceConfig = record
    Python: string;         // python.exe that has torch + lingofuse installed
    Root: string;           // the X:\laya support library
    Endpoint: string;       // ipc:laya_service (or 127.0.0.1:9900)
    ExtraArgs: string;      // e.g. --verbose, --device cpu
    StartupTimeoutMs: Integer;
    function PyDir: string;
    function CommandLine: string;
  end;

{ Machine defaults: environment first, then the layout this library was built
  on. Never fails: a wrong guess shows up as a clear message from EnsureRunning. }
function LayaMachineConfig: TLayaServiceConfig;

{ Read <file>; when it is missing, write the defaults there first so the user
  has something concrete to edit. A malformed file falls back to defaults. }
function LayaLoadServiceConfig(const FileName: string): TLayaServiceConfig;
procedure LayaSaveServiceConfig(const FileName: string; const Cfg: TLayaServiceConfig);

type
  TLayaServiceManager = class(TCore_Object)
  private
    FCfg: TLayaServiceConfig;
    FRunner: TShellRunner;
    FStartedByUs: Boolean;
    FLastMessage: TPascalString;
    FLaunchCount: Integer;
    FTrace: TListPascalString;
    function ProbeStandalone: Boolean;
    { The pid file the service writes on start. When it is absent or names a
      dead process there is nothing to ping, and pinging anyway would cost a
      full LingoFuse connect timeout (31 s measured) before we launch. Why
      carries the human-readable reason, so the demo can put it in its hint. }
    function ServicePidAliveState(out Why: string): Boolean;
    function ServicePidAlive: Boolean;
  public
    constructor Create(const Cfg: TLayaServiceConfig); overload;
    { Convenience: config file next to the current exe, named
      <exe base name>_service.json. }
    constructor Create(const ConfigFileName: string); overload;
    destructor Destroy; override;

    { True when the service answered a ping within the configured timeout. }
    function IsAlive: Boolean;
    { Attach to a service the operator started by hand. Unlike EnsureRunning
      this NEVER launches a process: the launcher is laya.cmd / python laya.py
      on the laya side, run by the user before opening a demo. Returns False
      with the reason in Msg when nothing answers. }
    function Attach(out Msg: TPascalString): Boolean;
    { Ping, and when that fails launch the service and wait for it. }
    function EnsureRunning(out Msg: TPascalString): Boolean;
    { Raw launch without waiting; used by EnsureRunning and by a "start" button. }
    function StartProcess: Boolean;
    { Graceful stop through laya.shutdown, then wait for the endpoint to go. }
    function StopService(TimeoutMs: Integer = 12000): Boolean;

    { Timed steps of the last EnsureRunning, for the demo run log. A slow cold
      start has to be explainable, not guessed at. }
    procedure Trace(const S: string);

    property Config_: TLayaServiceConfig read FCfg;
    property StartedByUs: Boolean read FStartedByUs;
    property LastMessage: TPascalString read FLastMessage;
    property LaunchCount: Integer read FLaunchCount;
    property TraceLines: TListPascalString read FTrace;
  end;

implementation

{$IFDEF MSWINDOWS}
uses
  {$IFDEF FPC}Windows{$ELSE}Winapi.Windows{$ENDIF};
{$ENDIF}

{$IFDEF MSWINDOWS}
// A console demo that auto-starts the service would otherwise leak its own
// stdout/stderr pipe into the child: TShellRunner creates the child with
// bInheritHandles = True, so every inheritable handle of this process - our
// console pipe included - is copied. A launcher shell (cmd.exe, a test
// harness, an IDE run window) then waits forever for EOF on that pipe even
// after the demo has exited. Clearing HANDLE_FLAG_INHERIT for the three
// standard handles around the launch keeps the child from pinning the parent's
// console, and the flags are restored immediately afterwards.
type
  TStdHandleGuard = record
    Handle_: array[0..2] of THandle;
    Flags: array[0..2] of DWORD;
    Had_: array[0..2] of Boolean;
  end;

function StdGuardBegin: TStdHandleGuard;
var
  i: Integer;
  h: THandle;
  flags: DWORD;
begin
  FillChar(Result, SizeOf(Result), 0);
  for i := 0 to 2 do
    begin
      case i of
        0: h := GetStdHandle(STD_INPUT_HANDLE);
        1: h := GetStdHandle(STD_OUTPUT_HANDLE);
      else
        h := GetStdHandle(STD_ERROR_HANDLE);
      end;
      Result.Handle_[i] := h;
      if (h = 0) or (h = INVALID_HANDLE_VALUE) then
        Continue;
      flags := 0;
      if GetHandleInformation(h, flags) then
        begin
          Result.Flags[i] := flags;
          Result.Had_[i] := (flags and HANDLE_FLAG_INHERIT) <> 0;
          if Result.Had_[i] then
            SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0);
        end;
    end;
end;

procedure StdGuardEnd(const G: TStdHandleGuard);
var
  i: Integer;
begin
  for i := 0 to 2 do
    if G.Had_[i] then
      SetHandleInformation(G.Handle_[i], HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
end;
{$ENDIF}

function TLayaServiceConfig.PyDir: string;
begin
  Result := Root;
  if Result <> '' then
    Result := IncludeTrailingPathDelimiter(Result) + 'py';
end;

function TLayaServiceConfig.CommandLine: string;
begin
  // Quoted interpreter (it may live under "Program Files"), then the module.
  Result := '"' + Python + '" -m layaservice --endpoint ' + Endpoint;
  if ExtraArgs <> '' then
    Result := Result + ' ' + ExtraArgs;
end;

function LayaGetEnv(const Name: string): string;
// The call is qualified on purpose. Once Z.ShellRunner pulls the Windows unit
// into the uses clause the three-parameter Win32 GetEnvironmentVariable is also
// visible, and an unqualified call then resolves to it and fails with "wrong
// number of parameters" - on FPC first, but the hazard is the same everywhere.
begin
  Result := SysUtils.GetEnvironmentVariable(Name);
end;

function LayaFindRootNearExe: string;
// Resolves the laya root from the running exe instead of a hard-coded drive,
// so a demo folder that is copied to another machine keeps working. A
// directory qualifies when it holds laya.py next to the models folder; the
// exe directory and up to four parents are inspected.
var
  dir, slashed: string;
  i: Integer;
begin
  Result := '';
  dir := ExcludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0)));
  for i := 0 to 4 do
    begin
      slashed := IncludeTrailingPathDelimiter(dir);
      if FileExists(slashed + 'laya.py') and DirectoryExists(slashed + 'models') then
        Exit(ExcludeTrailingPathDelimiter(dir));
      if Length(ExcludeTrailingPathDelimiter(dir)) <= 2 then
        Break;  // drive root reached, nothing above it
      dir := ExcludeTrailingPathDelimiter(ExtractFileDir(dir));
    end;
end;

function LayaMachineConfig: TLayaServiceConfig;
var
  env: string;
begin
  Result.Python := '';
  Result.Root := '';
  Result.Endpoint := LAYA_DEFAULT_ENDPOINT;
  Result.ExtraArgs := '';
  Result.StartupTimeoutMs := 45000;

  env := LayaGetEnv('LAYA_PYTHON');
  if env <> '' then
    Result.Python := env;
  env := LayaGetEnv('LAYA_ROOT');
  if env <> '' then
    Result.Root := ExcludeTrailingPathDelimiter(env)
  else
    // Prefer the laya root that sits next to this exe chain over any absolute
    // fallback: the demos are copied between machines (D:\CoreLibrary\laya,
    // S:\LayaPascal_Demo, X:\laya) and a fixed drive letter breaks them.
    Result.Root := LayaFindRootNearExe;
  env := LayaGetEnv('LAYA_ENDPOINT');
  if env <> '' then
    Result.Endpoint := env;

  // Fallbacks describe the machine this bridge was developed on. They are the
  // only absolute values in the library and are always overridable by the
  // environment, the exe-relative probe or the config file.
  if Result.Python = '' then
    Result.Python := 'C:\Python314\python.exe';
  if Result.Root = '' then
    Result.Root := 'X:\laya';
end;

function LayaLoadServiceConfig(const FileName: string): TLayaServiceConfig;
var
  root: TZ_JsonObject;
  buff: TBytes;
  fs: TFileStream;
begin
  Result := LayaMachineConfig;
  if not FileExists(FileName) then
    begin
      LayaSaveServiceConfig(FileName, Result);
      Exit;
    end;
  fs := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(buff, fs.Size);
    if Length(buff) > 0 then
      fs.ReadBuffer(buff[0], Length(buff));
  finally
    fs.Free;
  end;
  root := LayaParseBytes(buff);
  if root = nil then
    Exit;
  try
    if LayaGetS(root, 'python') <> '' then
      Result.Python := LayaGetS(root, 'python').Text;
    // The file is the lowest-priority source for root. A copied
    // _service.json may still name the drive of the previous machine, so an
    // explicit LAYA_ROOT or an exe-relative hit wins over it.
    if (LayaGetS(root, 'root') <> '') and (LayaGetEnv('LAYA_ROOT') = '') and
       (LayaFindRootNearExe = '') then
      Result.Root := ExcludeTrailingPathDelimiter(LayaGetS(root, 'root').Text);
    if LayaGetS(root, 'endpoint') <> '' then
      Result.Endpoint := LayaGetS(root, 'endpoint').Text;
    if LayaGetS(root, 'extra_args') <> '' then
      Result.ExtraArgs := LayaGetS(root, 'extra_args').Text;
    if LayaGetI(root, 'startup_timeout_ms', 0) > 0 then
      Result.StartupTimeoutMs := LayaGetI(root, 'startup_timeout_ms', Result.StartupTimeoutMs);
  finally
    root.Free;
  end;
end;

procedure LayaSaveServiceConfig(const FileName: string; const Cfg: TLayaServiceConfig);
var
  root: TZ_JsonObject;
  data: TBytes;
  fs: TFileStream;
  dir: string;
begin
  root := TZ_JsonObject.Create;
  try
    LayaSetS(root, '_comment',
      'Machine-local launcher settings for the laya service. Edit python/root when the library moves.');
    LayaSetS(root, 'python', Cfg.Python);
    LayaSetS(root, 'root', Cfg.Root);
    LayaSetS(root, 'endpoint', Cfg.Endpoint);
    LayaSetS(root, 'extra_args', Cfg.ExtraArgs);
    LayaSetI(root, 'startup_timeout_ms', Cfg.StartupTimeoutMs);
    data := LayaJsonBytes(root);
  finally
    root.Free;
  end;
  dir := ExtractFileDir(FileName);
  if (dir <> '') and (not DirectoryExists(dir)) then
    ForceDirectories(dir);
  fs := TFileStream.Create(FileName, fmCreate);
  try
    if Length(data) > 0 then
      fs.WriteBuffer(data[0], Length(data));
  finally
    fs.Free;
  end;
end;

constructor TLayaServiceManager.Create(const Cfg: TLayaServiceConfig);
begin
  inherited Create;
  FCfg := Cfg;
  FRunner := nil;
  FStartedByUs := False;
  FLastMessage := '';
  FLaunchCount := 0;
  FTrace := TListPascalString.Create;
end;

procedure TLayaServiceManager.Trace(const S: string);
begin
  FTrace.Add(TPascalString(S));
end;

constructor TLayaServiceManager.Create(const ConfigFileName: string);
begin
  Create(LayaLoadServiceConfig(ConfigFileName));
end;

destructor TLayaServiceManager.Destroy;
begin
  // Deliberate leak: TShellRunner owns the child process, and its destructor
  // calls TerminateProcess on it. The service is designed to outlive every
  // single demo - that is what the idle policy in the service is for - so the
  // launcher object is kept until the OS tears down this process. Disposing a
  // runner whose child has already exited is safe and is done here.
  if FRunner <> nil then
    begin
      if not FRunner.Running then
        DisposeObject(FRunner);
      FRunner := nil;
    end;
  if FTrace <> nil then
    DisposeObject(FTrace);
  inherited Destroy;
end;

function TLayaServiceManager.ProbeStandalone: Boolean;
var
  probe: TLayaClient;
  t0: Cardinal;
begin
  t0 := GetTickCount;
  probe := TLayaClient.Create(FCfg.Endpoint, LAYA_SERVICE_APP_NAME);
  try
    if not probe.Connect then
      begin
        FLastMessage := probe.LastError;
        Trace(Format('probe: connect failed after %d ms (%s)',
          [GetTickCount - t0, probe.LastError.Text]));
        Exit(False);
      end;
    Result := probe.Ping;
    if not Result then
      // Say what actually came back. An empty reply and a reply that could not
      // be parsed are different faults, and the demo log is the only place an
      // operator can see the difference.
      if probe.LastRaw = '' then
        FLastMessage := 'ping: no reply from the service (' + probe.LastError.Text + ')'
      else
        FLastMessage := 'ping: service answered but not with a ping result: ' +
          Copy(probe.LastRaw.Text, 1, 160);
    Trace(Format('probe: alive=%s in %d ms', [BoolToStr(Result, True), GetTickCount - t0]));
    // Do NOT say bye here. The service counts callers and, with its default
    // idle policy, an empty table starts a 5 s shutdown. A probe that says bye
    // and then hands over to the demo's own client is exactly "the last caller
    // left", so the service exits under the demo. Reproduced on
    // D:\CoreLibrary\laya with plain `python laya.py` (no --no-idle-exit):
    // "bye from uid=... (probe finished), 0 caller(s) left" then
    // "no caller left, exiting in 5s". The stale entry is instead aged out
    // after CALLER_TTL_S of silence, by which time the demo holds its own.
    // Keep the mesh up: the demo's own TLayaClient sees LayaMeshPrepared and
    // reuses this connection instead of preparing a second one (one more
    // settle window). Nothing here says bye - see the comment above - and
    // freeing the probe object does not touch LingoFuse.
    // probe.Disconnect;
  finally
    probe.Free;
  end;
end;

function TLayaServiceManager.IsAlive: Boolean;
begin
  // CheckApi only reports what this process has registered, not whether the
  // service is answering: with a prepared mesh it returns False for a perfectly
  // healthy service that has simply not been pumped yet. That false negative
  // used to be masked by the old blocking connect, which happened to settle the
  // link first. Ask the service for real instead - with the mesh already
  // prepared the probe's Connect is a no-op, and its ping carries the warm-up
  // retries.
  if LayaMeshPrepared and LF.CheckApi(LAYA_SERVICE_APP_NAME, LAYA_API_PING) then
    Exit(True);
  Result := ProbeStandalone;
end;

function TLayaServiceManager.StartProcess: Boolean;
var
  cmd: string;
{$IFDEF MSWINDOWS}
  guard: TStdHandleGuard;
{$ENDIF}
begin
  Result := False;
  cmd := FCfg.CommandLine;
  if FRunner <> nil then
    begin
      if not FRunner.Running then
        DisposeObject(FRunner);
      FRunner := nil;
    end;
  FRunner := TShellRunner.Create(cmd, FCfg.PyDir);
  FRunner.HideWindow := True;
  // The service writes its own log file; keep the console silent so a demo
  // does not show a black window of torch warnings.
  FRunner.AutoShowStdOut := False;
  FRunner.AutoShowStdErr := False;
{$IFDEF MSWINDOWS}
  guard := StdGuardBegin;
  try
    if not FRunner.Start then
      begin
        // Carry Z.ShellRunner's own diagnosis (CreateProcess error code, pipe
        // failure, reader-thread failure) into the message: without it the demo
        // log only says "cannot start" and the real reason is invisible.
        FLastMessage := 'cannot start: ' + cmd + ' (work dir ' + FCfg.PyDir + ')' +
          ' [' + FRunner.LastError + ']';
        Exit(False);
      end;
  finally
    StdGuardEnd(guard);
  end;
{$ELSE}
  if not FRunner.Start then
    begin
      FLastMessage := 'cannot start: ' + cmd + ' (work dir ' + FCfg.PyDir + ')' +
        ' [' + FRunner.LastError + ']';
      Exit(False);
    end;
{$ENDIF}
  Inc(FLaunchCount);
  FStartedByUs := True;
  FLastMessage := 'launched: ' + cmd;
  Result := True;
end;

function TLayaServiceManager.ServicePidAliveState(out Why: string): Boolean;
var
  pidFile: string;
  txt: string;
  pid: Cardinal;
  sl: TStringList;
{$IFDEF MSWINDOWS}
  h: THandle;
  code: Cardinal;
{$ENDIF}
begin
  Result := False;
  pidFile := FCfg.Root + '\logs\laya_service.pid';
  if not FileExists(pidFile) then
    begin
      Why := 'no pid file at ' + pidFile;
      Exit;
    end;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(pidFile);
    if sl.Count = 0 then
      begin
        Why := 'pid file empty';
        Exit;
      end;
    txt := Trim(sl[0]);
  finally
    sl.Free;
  end;
  pid := StrToIntDef(txt, 0);
  if pid = 0 then
    begin
      Why := 'pid file invalid';
      Exit;
    end;
{$IFDEF MSWINDOWS}
  // PROCESS_QUERY_LIMITED_INFORMATION (0x1000) is not exported by every
  // Winapi.Windows revision; the value is fixed by the platform.
  h := OpenProcess($1000, False, pid);
  if h = 0 then
    begin
      Why := 'pid ' + IntToStr(pid) + ' not alive';
      Exit;
    end;
  try
    code := 0;
    Result := GetExitCodeProcess(h, code) and (code = STILL_ACTIVE);
    if Result then
      Why := 'pid ' + IntToStr(pid) + ' alive'
    else
      Why := 'pid ' + IntToStr(pid) + ' not alive';
  finally
    CloseHandle(h);
  end;
{$ELSE}
  Result := True;  // unknown platform: let the probe decide
  Why := 'pid file present (platform check skipped)';
{$ENDIF}
end;

function TLayaServiceManager.ServicePidAlive: Boolean;
var
  why: string;
begin
  Result := ServicePidAliveState(why);
end;

function TLayaServiceManager.Attach(out Msg: TPascalString): Boolean;
var
  t0: TTimeTick;
  pidWhy: string;
  pidAlive: Boolean;
begin
  t0 := GetTimeTick;
  pidAlive := ServicePidAliveState(pidWhy);
  Trace('attach: begin, endpoint=' + FCfg.Endpoint + ', ' + pidWhy);

  // No process is launched here on purpose. A demo that starts python itself
  // needs a machine-specific interpreter path, and a copied demo folder then
  // fails with CreateProcess 267 (bad working directory). The contract is:
  // the operator starts laya first, the demo only attaches.
  //
  // The pid file is only a hint: several laya instances write it and a stale
  // entry would turn a live service into a false "not running". TLayaClient
  // bounds the connect wait instead, so a missing service costs seconds.
  if not pidAlive then
    Trace('attach: pid hint says no live service, probing anyway');

  Result := IsAlive;
  if Result then
    begin
      Msg := 'laya service ready on ' + FCfg.Endpoint;
      FLastMessage := Msg;
      Trace(Format('attach: ready in %d ms', [GetTimeTickDiff(t0, GetTimeTick)]));
    end
  else
    begin
      Msg := 'laya service not running on ' + FCfg.Endpoint + ': ' + FLastMessage;
      FLastMessage := Msg;
      Trace('attach: not running');
    end;
end;

function TLayaServiceManager.EnsureRunning(out Msg: TPascalString): Boolean;
var
  t0, tProbe: Cardinal;
  waited: Integer;
  hasPid: Boolean;
begin
  Trace('ensure: begin, endpoint=' + FCfg.Endpoint);
  t0 := GetTimeTick;
  hasPid := ServicePidAlive;
  if not hasPid then
    Trace('ensure: no live service pid, skipping the first ping')
  else if IsAlive then
    begin
      Msg := 'service already running on ' + FCfg.Endpoint;
      FLastMessage := Msg;
      Trace(Format('ensure: already up (%d ms)', [GetTimeTickDiff(t0, GetTimeTick)]));
      Exit(True);
    end;

  if not StartProcess then
    begin
      Msg := FLastMessage;
      Trace('ensure: launch failed');
      Exit(False);
    end;
  Trace('ensure: launched, waiting for readiness');

  // Cold start: python + torch + the checkpoint list. Wait a moment before the
  // first probe: asking a socket that is not bound yet costs a full LingoFuse
  // connect timeout, so a short fixed delay is cheaper than an eager poll.
  TThread.Sleep(1500);
  t0 := GetTimeTick;
  repeat
    tProbe := GetTimeTick;
    if IsAlive then
      begin
        waited := GetTimeTickDiff(t0, GetTimeTick);
        Msg := Format('service started in %d ms on %s', [waited, FCfg.Endpoint]);
        FLastMessage := Msg;
        Trace(Format('ensure: ready after %d ms', [waited]));
        Exit(True);
      end;
    if GetTimeTickDiff(t0, GetTimeTick) > Cardinal(FCfg.StartupTimeoutMs) then
      Break;
    TThread.Sleep(500);
  until False;

  Msg := Format('service did not answer within %d ms (%s); check %s',
    [FCfg.StartupTimeoutMs, FCfg.Endpoint, FCfg.Root + '\logs\laya_service.log']);
  FLastMessage := Msg;
  Trace('ensure: timeout');
  Result := False;
end;

function TLayaServiceManager.StopService(TimeoutMs: Integer): Boolean;
var
  client: TLayaClient;
  t0: TTimeTick;
  req: TZ_JsonObject;
  asked: Boolean;
begin
  Result := False;

  // Only talk to the service when this process still owns a prepared mesh.
  // Preparing LingoFuse again after the caller has disconnected is not
  // supported and blocks forever (seen on the FPC side), and a teardown path
  // that can hang is worse than one that gives up.
  asked := False;
  if LayaMeshPrepared then
    begin
      client := TLayaClient.Create(FCfg.Endpoint, LAYA_SERVICE_APP_NAME);
      try
        if client.Connect then
          begin
            req := TZ_JsonObject.Create;
            try
              LayaSetS(req, 'reason', 'manager stop');
              client.CallRaw(LAYA_API_SHUTDOWN, LayaWrapRequest(req), 4000);
              asked := True;
            finally
              req.Free;
            end;
          end;
        // No Disconnect: the mesh belongs to the caller, not to this helper.
      finally
        client.Free;
      end;
    end;

  // Wait on the process itself. Probing through LingoFuse here would rebuild a
  // connection on every poll and, once the service is gone, wait for a connect
  // timeout each round.
  t0 := GetTimeTick;
  repeat
    if not ServicePidAlive then
      begin
        FStartedByUs := False;
        if asked then
          FLastMessage := 'service stopped'
        else
          FLastMessage := 'service gone (nothing was asked; the pid is no longer alive)';
        Exit(True);
      end;
    TThread.Sleep(300);
  until GetTimeTickDiff(t0, GetTimeTick) >= Cardinal(TimeoutMs);

  FLastMessage := 'service still running after ' + IntToStr(TimeoutMs) +
    ' ms (shutdown request ' + BoolToStr(asked, True) + ')';
end;

end.
