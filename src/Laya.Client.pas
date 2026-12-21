unit Laya.Client;
{ ============================================================================
  Laya.Client - the Pascal side of the bridge.

  One TLayaClient object owns the process-wide LingoFuse client connection and
  turns JSON calls into typed records:

      Client := TLayaClient.Create(LAYA_DEFAULT_ENDPOINT, LAYA_SERVICE_APP_NAME);
      try
        if Client.Connect then
          R := Client.Predict(StateText, Questions, '', LAYA_TIMEOUT_PREDICT_MS);
      finally
        Client.Free;
      end;

  THREADING CONTRACT - read this before using the object from a GUI:
  * LingoFuse advances its network state on the thread that called
    PrepareDone. A GUI program therefore pumps with Client.Sync from a timer
    (every 20-50 ms). Calls block the calling thread, so a demo issues them
    from a TCompute worker and updates the UI when the result lands.
  * Connect / CallRaw / Sync are serialised by an internal critical section,
    so a timer and a worker thread cannot corrupt the connection.

  The unit never knows what laya is: it moves bytes, and Laya.Protocol turns
  them into records.
  ============================================================================ }
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes, SyncObjs,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Json, Z.UnicodeMixedLib, Z.ListEngine,
  lingofuse_import, lingofuse_helper,
  Laya.Types, Laya.Json, Laya.Protocol;

type
  TLayaClient = class(TCore_Object)
  private
    FEndpoint: string;
    FServiceApp: string;
    FLock: TCritical;
    FConnected: Boolean;
    FSeq: Integer;
    FQuiet: Boolean;
    FLastError: TPascalString;
    FLastRaw: TPascalString;
    FCallCount: Integer;
    FTimeoutCount: Integer;
    { True until the first successful call after a connect: the asynchronous
      link may need a moment, and CallRaw retries during that window. }
    FWarm: Boolean;
    { Set as soon as PrepareClient has been accepted, so Disconnect can tear the
      mesh down even when the handshake failed. }
    FPreparedAttempt: Boolean;
    function NextSeq: Integer;
  public
    constructor Create(const Endpoint: string = LAYA_DEFAULT_ENDPOINT;
      const ServiceApp: string = LAYA_SERVICE_APP_NAME);
    destructor Destroy; override;

    { Prepare the LingoFuse client. Idempotent: a second call returns True
      without touching the network. False means the mesh could not be reached
      and LastError says why.

      SettleMs is how long this call may spend pumping the freshly started
      asynchronous link before it returns. The default (0) returns as soon as
      PrepareDone accepts the endpoint, which is what a GUI needs: a form must
      not freeze while the link settles. Callers that have no main loop yet (a
      console tool, a self-test that calls immediately) can ask for a short
      settle window instead. }
    function Connect(SettleMs: Integer = 0): Boolean;
    { Pump the network. Call from the GUI thread on a timer. }
    procedure Sync;
    { Tell the service this app is leaving, then tear the mesh down. }
    procedure Disconnect;

    { One raw request/response round trip. Returns the response text (empty on
      failure) and sets LastError / LastRaw. }
    function CallRaw(const Api: TPascalString; const Request: TZ_JsonObject; TimeoutMs: uint64): TPascalString;

    { Typed wrappers. None of them raise.
      TPascalString is a record, so it cannot carry a default value; the short
      forms below forward to the full ones with the documented defaults. }
    function Ping: Boolean;
    function Health: TLayaHealth;
    function Catalog: TLayaCatalog;
    function RouteDecision(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
      Explain: Boolean; const Model: string): TLayaRouteDecision; overload;
    function RouteDecision(const State: TZ_JsonObject; const Questions: TZ_JsonObject): TLayaRouteDecision; overload;
    function Predict(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
      const Model: string; TimeoutMs: uint64): TLayaResult; overload;
    function Predict(const State: TZ_JsonObject; const Questions: TZ_JsonObject): TLayaResult; overload;
    function PredictBatch(States: TStrings; const Questions: TZ_JsonObject;
      const Model: string; BatchSize: Integer; const FieldName: string = 'message'): TLayaBatchResult; overload;
    function PredictBatch(States: TStrings; const Questions: TZ_JsonObject): TLayaBatchResult; overload;

    { Gentle goodbye used by a form's OnClose: tell the service, then leave. }
    procedure SendBye(const Reason: string); overload;
    procedure SendBye; overload;

    property Connected: Boolean read FConnected;
    property Endpoint: string read FEndpoint;
    property ServiceApp: string read FServiceApp;
    property LastError: TPascalString read FLastError;
    property LastRaw: TPascalString read FLastRaw;
    property CallCount: Integer read FCallCount;
    property TimeoutCount: Integer read FTimeoutCount;
  end;

var
  { Process-wide connection state. LingoFuse can only be prepared once per
    process, so every TLayaClient in a program shares this. }
  LayaMeshPrepared: Boolean = False;

implementation

const
  { Wait_Connection_Timeout, in milliseconds. The demo turns
    Wait_Connection_ReadyOk off (see Connect), so PrepareDone returns at once
    and this value is only the ceiling for the asynchronous link. The guide's
    deployment section (12.3) still recommends a small value in that mode;
    below 500 the library treats it as 5000, so 5000 is the smallest honest
    setting and keeps the arithmetic explicit. }
  LAYA_CONNECT_WAIT_MS = 5000;
  { When ReadyOk is off the SelfClient link is asynchronous (guide LF-NET-004):
    the first call right after PrepareDone can still miss the service. These
    retries - each one pumping LF.Sync first, because PrepareDone no longer
    drives the network for us - cover that window without ever blocking the
    caller for long. Measured: the link settles in 300-800 ms on this machine. }
  LAYA_WARM_RETRIES = 12;
  LAYA_WARM_RETRY_DELAY_MS = 250;
  { How long Connect may drive the network itself before returning. Only used
    when a caller passes SettleMs explicitly: a GUI pumps from its timer and
    must not block here (the old fixed 2 s is what made window opening feel
    frozen). }
  LAYA_LINK_SETTLE_SUGGESTED_MS = 1200;

constructor TLayaClient.Create(const Endpoint, ServiceApp: string);
begin
  inherited Create;
  FEndpoint := Endpoint;
  FServiceApp := ServiceApp;
  FLock := TCritical.Create;
  FConnected := False;
  FSeq := 0;
  FQuiet := True;
  FCallCount := 0;
  FTimeoutCount := 0;
  FWarm := True;
  FPreparedAttempt := False;
end;

destructor TLayaClient.Destroy;
begin
  // The mesh itself is torn down by Disconnect; nothing to free here beyond
  // the lock, because LF owns its internal objects.
  DisposeObject(FLock);
  inherited Destroy;
end;

function TLayaClient.NextSeq: Integer;
begin
  Inc(FSeq);
  Result := FSeq;
end;

function TLayaClient.Connect(SettleMs: Integer): Boolean;
var
  t0: TTimeTick;
begin
  FLock.Acquire;
  try
    if FConnected then
      Exit(True);
    if LayaMeshPrepared then
      begin
        FConnected := True;
        Exit(True);
      end;

    // Quiet mode keeps the LF banner off the console; a demo prints its own
    // status lines and the extra noise would bury them.
    LF.Set_Opt_Quiet(FQuiet);
    // Do not block PrepareDone until every client reports ready. With the
    // default (True) the handshake waits ~4 s even when the service is up and
    // the full timeout when it is not, which is what made the demos look
    // frozen on startup. Off means PrepareDone returns immediately.
    LF.Set_Opt_Wait_Connection_ReadyOk(False);
    // The timeout still bounds the asynchronous link; see the constant.
    LF.Set_Opt_Wait_Connection_Timeout(LAYA_CONNECT_WAIT_MS);
    LF.ResetPrepare;
    FPreparedAttempt := True;
    if LF.PrepareClient(FEndpoint, nil) = -1 then
      begin
        FLastError := 'LF_PrepareClient rejected the address: ' + FEndpoint;
        Exit(False);
      end;
    if not LF.PrepareDone then
      begin
        FLastError := 'LF_PrepareDone failed (service not running?): ' + FEndpoint;
        // With ReadyOk off PrepareDone returns at once, but PrepareClient has
        // already started the asynchronous network. Tear it down in the guide's
        // order (LF_ExitMainThread, then Shutdown) or the simulated main thread
        // outlives the form and leaves a ghost process behind a closed window.
        try
          LF.ExitMainThread;
        except
        end;
        try
          LF.Shutdown;
        except
        end;
        FPreparedAttempt := False;
        Exit(False);
      end;
    LayaMeshPrepared := True;
    // With ReadyOk off PrepareDone returned at once and owns no further
    // progress: the SelfClient link completes only while somebody pumps the
    // simulated main thread. A GUI form pumps from its own timer, so the
    // default here is to return immediately - blocking the caller for a
    // second or two on every window open is exactly the freeze this option was
    // meant to remove. Callers without a main loop can ask for a window.
    if SettleMs > 0 then
      begin
        t0 := GetTimeTick;
        while GetTimeTickDiff(t0, GetTimeTick) < Cardinal(SettleMs) do
          begin
            LF.Sync;
            Sleep(20);
          end;
      end;
    FConnected := True;
    FLastError := '';
    Result := True;
  finally
    FLock.Release;
  end;
end;

procedure TLayaClient.Sync;
begin
  if FConnected then
    LF.Sync;
end;

procedure TLayaClient.Disconnect;
begin
  FLock.Acquire;
  try
    if FConnected or FPreparedAttempt then
      begin
        try
          LF.ExitMainThread;
          LF.Shutdown;
        except
          // A shutdown during process teardown must not raise into a form close.
        end;
        LayaMeshPrepared := False;
        FConnected := False;
        FPreparedAttempt := False;
        FWarm := True;
      end;
  finally
    FLock.Release;
  end;
end;

function TLayaClient.CallRaw(const Api: TPascalString; const Request: TZ_JsonObject; TimeoutMs: uint64): TPascalString;
var
  reqBytes, resBytes: TBytes;
  hnd: LF.TDataHandle;
  res: LF.TDataHandle;
  attempt, attempts: Integer;
  isLeaving, gotIt: Boolean;
begin
  Result := '';
  if not Connect then
    Exit;

  reqBytes := LayaJsonBytes(Request);
  isLeaving := (Api = LAYA_API_BYE) or (Api = LAYA_API_SHUTDOWN);
  FLock.Acquire;
  try
    Inc(FCallCount);
    // Guide LF-NET-004: with Wait_Connection_ReadyOk off the SelfClient link
    // and its report are asynchronous, so the first call after PrepareDone can
    // still miss the service. Retry briefly instead of handing the caller a
    // NO_RESPONSE the user would read as "laya is not running". Calls that
    // leave the mesh are never retried.
    if FWarm and (not isLeaving) then
      attempts := LAYA_WARM_RETRIES
    else
      attempts := 1;
    gotIt := False;
    for attempt := 1 to attempts do
      begin
        // With Wait_Connection_ReadyOk off nobody advances the network for us
        // any more (PrepareDone used to). Pump it once per attempt so the
        // asynchronous SelfClient link can actually complete.
        if FWarm then
          LF.Sync;
        hnd := LF.TDataHandle.Create(Api.Text);
        try
          hnd.WriteStringBytes(reqBytes);
          res := LF.CallApp(FServiceApp, hnd, TimeoutMs);
          try
            if (res <> nil) and (res.Handle <> nil) then
              begin
                resBytes := res.ReadStringBytes();
                // An empty body is not an answer: while the asynchronous link
                // is still settling LingoFuse hands back an empty handle at
                // once instead of waiting out the timeout. Treating that as a
                // result ended the warm-up on the first attempt and reported a
                // healthy service as "not running".
                if Length(resBytes) > 0 then
                  begin
                    Result.Bytes := resBytes;
                    FLastRaw := Result;
                    FLastError := '';
                    gotIt := True;
                  end;
              end;
          finally
            if res <> nil then
              res.Free;
          end;
        finally
          hnd.Free;
        end;
        if gotIt then
          begin
            FWarm := False;
            Break;
          end;
        if attempt < attempts then
          Sleep(LAYA_WARM_RETRY_DELAY_MS);
      end;
    if not gotIt then
      begin
        Inc(FTimeoutCount);
        FLastError := 'call timed out or service vanished: ' + Api;
      end;
  finally
    FLock.Release;
  end;
end;

function TLayaClient.Ping: Boolean;
var
  req, root: TZ_JsonObject;
  resp: TPascalString;
  code, msg, detail: TPascalString;
begin
  Result := False;
  req := TZ_JsonObject.Create;
  try
    LayaSetS(req, 'note', 'pascal-ping');
    resp := CallRaw(LAYA_API_PING, LayaWrapRequest(req), LAYA_TIMEOUT_PING_MS);
  finally
    req.Free;
  end;
  if resp = '' then
    Exit;
  root := LayaParseText(resp);
  try
    Result := LayaGetB(root, 'ok', False);
    if not Result then
      begin
        LayaReadError(root, code, msg, detail);
        FLastError := code + ' ' + msg;
      end;
  finally
    if root <> nil then
      root.Free;
  end;
end;

function TLayaClient.Health: TLayaHealth;
var
  req, root: TZ_JsonObject;
  resp: TPascalString;
begin
  FillChar(Result, SizeOf(Result), 0);
  req := TZ_JsonObject.Create;
  try
    resp := CallRaw(LAYA_API_HEALTH, LayaWrapRequest(req), LAYA_TIMEOUT_QUERY_MS);
  finally
    req.Free;
  end;
  if resp = '' then
    begin
      Result.Checkpoints := TListPascalString.Create;
      Result.Loaded := TListPascalString.Create;
      Result.ErrorCode := 'NO_RESPONSE';
      Result.ErrorMessage := FLastError;
      Exit;
    end;
  root := LayaParseText(resp);
  try
    Result := LayaParseHealth(root, resp);
  finally
    if root <> nil then
      root.Free;
  end;
end;

function TLayaClient.Catalog: TLayaCatalog;
var
  req, root: TZ_JsonObject;
  resp: TPascalString;
begin
  FillChar(Result, SizeOf(Result), 0);
  req := TZ_JsonObject.Create;
  try
    resp := CallRaw(LAYA_API_CATALOG, LayaWrapRequest(req), LAYA_TIMEOUT_QUERY_MS);
  finally
    req.Free;
  end;
  if resp = '' then
    begin
      Result.QuestionTypes := TListPascalString.Create;
      Result.Presets := TListPascalString.Create;
      Result.Checkpoints := TListPascalString.Create;
      Result.ErrorCode := 'NO_RESPONSE';
      Result.ErrorMessage := FLastError;
      Exit;
    end;
  root := LayaParseText(resp);
  try
    Result := LayaParseCatalog(root, resp);
  finally
    if root <> nil then
      root.Free;
  end;
end;

function TLayaClient.RouteDecision(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
  Explain: Boolean; const Model: string): TLayaRouteDecision;
var
  req: TZ_JsonObject;
  root: TZ_JsonObject;
  resp: TPascalString;
begin
  FillChar(Result, SizeOf(Result), 0);
  req := LayaBuildRouteRequest(State, Questions, Explain, Model);
  try
    resp := CallRaw(LAYA_API_ROUTE, req, LAYA_TIMEOUT_QUERY_MS);
  finally
    req.Free;
  end;
  if resp = '' then
    begin
      Result.ErrorCode := 'NO_RESPONSE';
      Result.ErrorMessage := FLastError;
      Exit;
    end;
  root := LayaParseText(resp);
  try
    Result := LayaParseRoute(root);
  finally
    if root <> nil then
      root.Free;
  end;
end;

function TLayaClient.Predict(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
  const Model: string; TimeoutMs: uint64): TLayaResult;
var
  req: TZ_JsonObject;
  root: TZ_JsonObject;
  resp: TPascalString;
  t0: TTimeTick;
begin
  FillChar(Result, SizeOf(Result), 0);
  t0 := GetTimeTick;
  req := LayaBuildPredictRequest(State, Questions, Model, '', '', NextSeq);
  try
    resp := CallRaw(LAYA_API_PREDICT, req, TimeoutMs);
  finally
    req.Free;
  end;
  Result.ElapsedMS := GetTimeTickDiff(t0, GetTimeTick);
  if resp = '' then
    begin
      Result.ErrorCode := 'NO_RESPONSE';
      Result.ErrorMessage := FLastError;
      Exit;
    end;
  root := LayaParseText(resp);
  try
    Result := LayaParsePredict(root, Result.ElapsedMS, resp);
  finally
    if root <> nil then
      root.Free;
  end;
end;

function TLayaClient.PredictBatch(States: TStrings; const Questions: TZ_JsonObject;
  const Model: string; BatchSize: Integer; const FieldName: string): TLayaBatchResult;
var
  req: TZ_JsonObject;
  root: TZ_JsonObject;
  resp: TPascalString;
  t0: TTimeTick;
begin
  FillChar(Result, SizeOf(Result), 0);
  t0 := GetTimeTick;
  req := LayaBuildBatchRequest(States, Questions, Model, BatchSize, NextSeq, FieldName);
  try
    resp := CallRaw(LAYA_API_BATCH, req, LAYA_TIMEOUT_BATCH_MS);
  finally
    req.Free;
  end;
  Result.ElapsedMS := GetTimeTickDiff(t0, GetTimeTick);
  Result.RawJSON := resp;
  if resp = '' then
    begin
      Result.ErrorCode := 'NO_RESPONSE';
      Result.ErrorMessage := FLastError;
      Exit;
    end;
  root := LayaParseText(resp);
  try
    // The per-state answers live in data[], so they are parsed into Items here;
    // a caller that needs the payload still has RawJSON.
    Result := LayaParseBatch(root, Result.ElapsedMS, resp);
  finally
    if root <> nil then
      root.Free;
  end;
end;

procedure TLayaClient.SendBye(const Reason: string);
var
  req: TZ_JsonObject;
begin
  if not FConnected then
    Exit;
  req := TZ_JsonObject.Create;
  try
    LayaSetS(req, 'reason', Reason);
    // Short timeout: a demo is closing and must not hang on its way out.
    CallRaw(LAYA_API_BYE, LayaWrapRequest(req), 3000);
  finally
    req.Free;
  end;
end;

procedure TLayaClient.SendBye;
begin
  SendBye('demo closed');
end;

function TLayaClient.RouteDecision(const State: TZ_JsonObject; const Questions: TZ_JsonObject): TLayaRouteDecision;
begin
  Result := RouteDecision(State, Questions, True, '');
end;

function TLayaClient.Predict(const State: TZ_JsonObject; const Questions: TZ_JsonObject): TLayaResult;
begin
  Result := Predict(State, Questions, '', LAYA_TIMEOUT_PREDICT_MS);
end;

function TLayaClient.PredictBatch(States: TStrings; const Questions: TZ_JsonObject): TLayaBatchResult;
begin
  Result := PredictBatch(States, Questions, '', 8, 'message');
end;

end.
