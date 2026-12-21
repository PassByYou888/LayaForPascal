unit Laya.Protocol;
// ============================================================================
//  Laya.Protocol - request builders and response parsers.
//
//  Wire contract (also written down in LAYA_PROTOCOL.md). The samples below
//  spell JSON keys without their surrounding braces on purpose: a brace in a
//  Pascal brace comment would close it, and so would a nested comment marker.
//
//    request :  v:1, seq:N, data: ...
//    success :  ok:true, api:"laya.predict", data: ..., meta: elapsed_ms, uid, ts
//    failure :  ok:false, api:"laya.predict", error: code, message, detail
//
//  Parsing never raises. Every parse function returns a record whose Ok field
//  says whether the envelope was a success, and whose Error* fields carry the
//  server's code and message when it was not. A demo can therefore log and show
//  the failure instead of dying in an exception handler.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Json, Z.UnicodeMixedLib, Z.ListEngine,
  Laya.Types, Laya.Json;

{ Wrap a params object into the standard envelope ("v", "seq", "data"). The
  params object is cloned into the envelope, so the caller keeps ownership of
  its own object. }
function LayaWrapRequest(const Params: TZ_JsonObject; Seq: Integer = 0): TZ_JsonObject;

{ Build the predict envelope: data carries state, questions and the optional
  model. State and questions are cloned; the caller still owns both. }
function LayaBuildPredictRequest(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
  const Model, Task, Lang: string; Seq: Integer = 0): TZ_JsonObject;

function LayaBuildRouteRequest(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
  Explain: Boolean; const Model: string; Seq: Integer = 0): TZ_JsonObject;

function LayaBuildBatchRequest(States: TStrings; const Questions: TZ_JsonObject;
  const Model: string; BatchSize: Integer; Seq: Integer = 0;
  const FieldName: string = 'message'): TZ_JsonObject;

{ Parsers. ElapsedMS is filled by the caller (the client measures the call). }
function LayaParsePredict(root: TZ_JsonObject; ElapsedMS: Double; const RawText: TPascalString): TLayaResult;

{ Parse one data-level answer. A single predict keeps it under the envelope's
  "data"; a batch answer is an array of exactly these objects, so the same code
  parses both and callers never have to re-read raw JSON. }
function LayaParsePredictData(data: TZ_JsonObject; ElapsedMS: Double;
  const RawText: TPascalString): TLayaResult;

function LayaParseBatch(root: TZ_JsonObject; ElapsedMS: Double;
  const RawText: TPascalString): TLayaBatchResult;
function LayaParseRoute(root: TZ_JsonObject): TLayaRouteDecision;
function LayaParseHealth(root: TZ_JsonObject; const RawText: TPascalString): TLayaHealth;
function LayaParseCatalog(root: TZ_JsonObject; const RawText: TPascalString): TLayaCatalog;

{ Fill the error slot from the envelope's "error" object. Used by every parser. }
procedure LayaReadError(root: TZ_JsonObject; out Code, Msg, Detail: TPascalString);

implementation

function LayaWrapRequest(const Params: TZ_JsonObject; Seq: Integer): TZ_JsonObject;
var
  inner: TZ_JsonString;
  dataObj: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  Result.I['v'] := 1;
  Result.I['seq'] := Seq;
  if Params = nil then
    Exit;
  // Clone through compact JSON: this is the documented way to move a tree
  // between root objects without sharing child ownership.
  inner := Params.ToJSONString(False);
  dataObj := Result.O['data'];
  dataObj.ParseText(inner, True);
end;

function LayaBuildPredictRequest(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
  const Model, Task, Lang: string; Seq: Integer): TZ_JsonObject;
var
  params, q: TZ_JsonObject;
begin
  params := TZ_JsonObject.Create;
  try
    // The state is cloned through compact JSON so the caller keeps ownership
    // and the service receives exactly the shape the presets expect.
    if State <> nil then
      params.O['state'].ParseText(State.ToJSONString(False), True);
    if Questions <> nil then
      begin
        q := params.O['questions'];
        q.ParseText(Questions.ToJSONString(False), True);
      end;
    if Model <> '' then
      LayaSetS(params, 'model', Model);
    if Task <> '' then
      LayaSetS(params, 'task', Task);
    if Lang <> '' then
      LayaSetS(params, 'lang', Lang);
    Result := LayaWrapRequest(params, Seq);
  finally
    DisposeObject(params);
  end;
end;

function LayaBuildRouteRequest(const State: TZ_JsonObject; const Questions: TZ_JsonObject;
  Explain: Boolean; const Model: string; Seq: Integer): TZ_JsonObject;
var
  params, q: TZ_JsonObject;
begin
  params := TZ_JsonObject.Create;
  try
    if State <> nil then
      params.O['state'].ParseText(State.ToJSONString(False), True);
    LayaSetB(params, 'explain', Explain);
    if Questions <> nil then
      begin
        q := params.O['questions'];
        q.ParseText(Questions.ToJSONString(False), True);
      end;
    if Model <> '' then
      LayaSetS(params, 'model', Model);
    Result := LayaWrapRequest(params, Seq);
  finally
    DisposeObject(params);
  end;
end;

function LayaBuildBatchRequest(States: TStrings; const Questions: TZ_JsonObject;
  const Model: string; BatchSize: Integer; Seq: Integer; const FieldName: string): TZ_JsonObject;
var
  params, q, item: TZ_JsonObject;
  arr: TZ_JsonArray;
  i: Integer;
begin
  params := TZ_JsonObject.Create;
  try
    arr := params.A['states'];
    if States <> nil then
      for i := 0 to States.Count - 1 do
        begin
          // Every state is a field object, not a bare string: the engine
          // validates states[] as {"message": "..."} shaped dicts because the
          // preset names the field (message / post / request / body).
          if Trim(States[i]) = '' then
            Continue;
          item := arr.AddObject;
          LayaSetS(item, FieldName, States[i]);
        end;
    if Questions <> nil then
      begin
        q := params.O['questions'];
        q.ParseText(Questions.ToJSONString(False), True);
      end;
    if Model <> '' then
      LayaSetS(params, 'model', Model);
    if BatchSize > 0 then
      LayaSetI(params, 'batch_size', BatchSize);
    Result := LayaWrapRequest(params, Seq);
  finally
    DisposeObject(params);
  end;
end;

procedure LayaReadError(root: TZ_JsonObject; out Code, Msg, Detail: TPascalString);
var
  e: TZ_JsonObject;
begin
  Code := '';
  Msg := '';
  Detail := '';
  if root = nil then
    Exit;
  e := LayaObj(root, 'error');
  if e = nil then
    Exit;
  Code := LayaGetS(e, 'code', 'UNKNOWN');
  Msg := LayaGetS(e, 'message', '');
  Detail := LayaGetS(e, 'detail', '');
end;

function LayaParseAnswer(const QID: TPascalString; const a: TZ_JsonObject): TLayaAnswer;
var
  po, legend: TZ_JsonObject;
  pa: TZ_JsonArray;
  i: Integer;
  key: TPascalString;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.QuestionID := QID;
  if a = nil then
    Exit;

  Result.Kind := LayaStrToKind(LayaGetS(a, 'type', ''));

  if a.Exists('choice') then
    begin
      Result.Choice := LayaGetS(a, 'choice');
      Result.HasChoice := Result.Choice <> '';
    end;

  if a.Exists('score') then
    begin
      Result.Score := LayaGetF(a, 'score', 0);
      Result.HasScore := True;
    end;

  if a.Exists('noul') then
    begin
      Result.Noul := LayaGetF(a, 'noul', 0);
      Result.HasNoul := True;
    end;

  Result.Confidence := LayaGetF(a, 'confidence', 0);
  Result.AnswerConfidence := LayaGetF(a, 'answer_confidence', Result.Confidence);
  Result.Abstain := LayaGetB(a, 'abstain', False);
  Result.Unbound := LayaGetB(a, 'unbound', False);
  Result.Route := LayaGetS(a, 'route', '');

  // probabilities: order is the model's, keep it as-is so a bar chart and the
  // label list stay aligned.
  po := LayaObj(a, 'probabilities');
  if po <> nil then
    begin
      SetLength(Result.Probabilities, po.Count);
      for i := 0 to po.Count - 1 do
        begin
          key := po.Names[i];
          Result.Probabilities[i].Name := key;
          Result.Probabilities[i].Value := po.F[key];
        end;
    end;

  // legend: score buckets map "0".."n" to a label. The key carries the bucket
  // number and the value carries its text, so both have to be kept: dropping
  // the key (as an earlier version did) made every bucket look like level 0 and
  // left callers unable to name the level an answer landed on.
  legend := LayaObj(a, 'legend');
  if legend <> nil then
    begin
      SetLength(Result.ScoreLegend, legend.Count);
      for i := 0 to legend.Count - 1 do
        begin
          key := legend.Names[i];
          Result.ScoreLegend[i].Value := StrToFloatDef(string(key), 0);
          Result.ScoreLegend[i].Name := TPascalString(legend.S[key]);
        end;
    end;

  pa := LayaArr(a, 'prediction_set');
  if pa <> nil then
    begin
      SetLength(Result.PredictionSet, pa.Count);
      for i := 0 to pa.Count - 1 do
        Result.PredictionSet[i] := pa.S[i];
    end;
end;

function LayaParsePredictData(data: TZ_JsonObject; ElapsedMS: Double;
  const RawText: TPascalString): TLayaResult;
var
  answers, usage, routing, one, det: TZ_JsonObject;
  i: Integer;
  qid: TPascalString;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.ElapsedMS := ElapsedMS;
  Result.RawJSON := RawText;
  if data = nil then
    begin
      Result.ErrorCode := 'NO_DATA';
      Result.ErrorMessage := 'envelope has no data object';
      Exit;
    end;
  Result.Ok := True;

  // A batch element is parsed through this same function, and laya can report a
  // single failed request as {"ok": false, "error": {...}} instead of failing
  // the whole batch. Honour that flag here, otherwise a broken item would look
  // like a success with zero answers and the demo would silently show a blank
  // row.
  if not LayaGetB(data, 'ok', True) then
    begin
      Result.Ok := False;
      LayaReadError(data, Result.ErrorCode, Result.ErrorMessage, Result.ErrorDetail);
      if Result.ErrorMessage = '' then
        begin
          Result.ErrorCode := 'ITEM_FAILED';
          Result.ErrorMessage := LayaGetS(data, 'error_message', 'item failed');
        end;
      Exit;
    end;

  Result.Model := LayaGetS(data, 'model');
  usage := LayaObj(data, 'usage');
  Result.InputTokens := LayaGetI(usage, 'input_tokens', 0);
  Result.StateTokens := LayaGetI(usage, 'state_tokens', 0);
  Result.Truncated := LayaGetB(usage, 'truncated', False);

  routing := LayaObj(data, 'routing');
  Result.RoutingModel := LayaGetS(routing, 'model');
  Result.RoutingReason := LayaGetS(routing, 'reason');
  det := LayaObj(routing, 'detection');
  if det <> nil then
    if Result.RoutingReason = '' then
      Result.RoutingReason := LayaGetS(det, 'language');

  answers := LayaObj(data, 'answers');
  if answers <> nil then
    begin
      SetLength(Result.Answers, answers.Count);
      for i := 0 to answers.Count - 1 do
        begin
          qid := answers.Names[i];
          one := LayaObj(answers, qid.Text);
          Result.Answers[i] := LayaParseAnswer(qid, one);
        end;
    end;
end;

function LayaParsePredict(root: TZ_JsonObject; ElapsedMS: Double; const RawText: TPascalString): TLayaResult;
var
  data: TZ_JsonObject;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.ElapsedMS := ElapsedMS;
  Result.RawJSON := RawText;
  if root = nil then
    begin
      Result.ErrorCode := 'BAD_JSON';
      Result.ErrorMessage := 'the service answer could not be parsed';
      Exit;
    end;

  Result.Ok := LayaGetB(root, 'ok', False);
  Result.UID := LayaGetS(LayaObj(root, 'meta'), 'uid', '');
  if not Result.Ok then
    begin
      LayaReadError(root, Result.ErrorCode, Result.ErrorMessage, Result.ErrorDetail);
      Exit;
    end;

  data := LayaObj(root, 'data');
  Result := LayaParsePredictData(data, ElapsedMS, RawText);
  // The envelope, not the data object, carries ok/uid.
  Result.Ok := True;
  Result.UID := LayaGetS(LayaObj(root, 'meta'), 'uid', '');
end;

function LayaParseBatch(root: TZ_JsonObject; ElapsedMS: Double;
  const RawText: TPascalString): TLayaBatchResult;
var
  arr: TZ_JsonArray;
  i: Integer;
  item: TLayaResult;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.ElapsedMS := ElapsedMS;
  Result.RawJSON := RawText;
  if root = nil then
    begin
      Result.ErrorCode := 'BAD_JSON';
      Result.ErrorMessage := 'the service answer could not be parsed';
      Exit;
    end;

  Result.Ok := LayaGetB(root, 'ok', False);
  if not Result.Ok then
    begin
      LayaReadError(root, Result.ErrorCode, Result.ErrorMessage, Result.ErrorDetail);
      Exit;
    end;

  arr := LayaArr(root, 'data');
  if arr = nil then
    begin
      Result.Ok := False;
      Result.ErrorCode := 'NO_DATA';
      Result.ErrorMessage := 'batch envelope has no data array';
      Exit;
    end;

  Result.Count := arr.Count;
  SetLength(Result.Items, Result.Count);
  for i := 0 to Result.Count - 1 do
    begin
      // GetObject does not type check, so a malformed element must be turned
      // into a per-item error instead of taking the whole batch down.
      try
        item := LayaParsePredictData(arr.GetObject(i), 0, '');
      except
        on E: Exception do
          begin
            FillChar(item, SizeOf(item), 0);
            item.ErrorCode := 'BAD_ITEM';
            item.ErrorMessage := TPascalString(E.Message);
          end;
      end;
      Result.Items[i] := item;
    end;
end;

function LayaParseRoute(root: TZ_JsonObject): TLayaRouteDecision;
var
  data, det: TZ_JsonObject;
  dummy: TPascalString;
begin
  FillChar(Result, SizeOf(Result), 0);
  if root = nil then
    begin
      Result.ErrorCode := 'BAD_JSON';
      Result.ErrorMessage := 'the service answer could not be parsed';
      Exit;
    end;
  Result.Ok := LayaGetB(root, 'ok', False);
  if not Result.Ok then
    begin
      LayaReadError(root, Result.ErrorCode, Result.ErrorMessage, dummy);
      Exit;
    end;
  data := LayaObj(root, 'data');
  Result.Model := LayaGetS(data, 'model');
  Result.Repo := LayaGetS(data, 'repo');
  Result.Reason := LayaGetS(data, 'reason');
  det := LayaObj(data, 'detection');
  if det <> nil then
    begin
      Result.Language := LayaGetS(det, 'language');
      Result.Script := LayaGetS(det, 'script');
    end;
end;

function LayaParseHealth(root: TZ_JsonObject; const RawText: TPascalString): TLayaHealth;
var
  data, policy: TZ_JsonObject;
  dummy: TPascalString;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Checkpoints := TListPascalString.Create;
  Result.Loaded := TListPascalString.Create;
  Result.RawJSON := RawText;
  if root = nil then
    begin
      Result.ErrorCode := 'BAD_JSON';
      Result.ErrorMessage := 'the service answer could not be parsed';
      Exit;
    end;
  Result.Ok := LayaGetB(root, 'ok', False);
  if not Result.Ok then
    begin
      LayaReadError(root, Result.ErrorCode, Result.ErrorMessage, dummy);
      Exit;
    end;
  data := LayaObj(root, 'data');
  Result.ServiceName := LayaGetS(data, 'service');
  Result.Endpoint := LayaGetS(data, 'endpoint');
  Result.LayaVersion := LayaGetS(data, 'laya_version');
  Result.TorchVersion := LayaGetS(data, 'torch_version');
  Result.Device := LayaGetS(data, 'device_requested');
  Result.CudaAvailable := LayaGetB(data, 'cuda_available', False);
  Result.UptimeSec := LayaGetF(data, 'uptime_s', 0);
  Result.PredictCount := LayaGetI(data, 'predict_count', 0);
  Result.RouterReady := LayaGetB(data, 'router_ready', False);
  Result.TotalCalls := LayaGetI(data, 'total_calls', 0);
  LayaStrList(data, 'checkpoints', Result.Checkpoints);
  LayaStrList(data, 'loaded', Result.Loaded);
  // "clients" is an array of caller objects; only the count matters here.
  Result.Callers := 0;
  if LayaArr(data, 'clients') <> nil then
    Result.Callers := LayaArr(data, 'clients').Count;
  policy := LayaObj(data, 'policy');
  if policy <> nil then
    ; // policy constants are informational; a demo may print them
end;

function LayaParseCatalog(root: TZ_JsonObject; const RawText: TPascalString): TLayaCatalog;
var
  data, presets: TZ_JsonObject;
  dummy: TPascalString;
  i: Integer;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.QuestionTypes := TListPascalString.Create;
  Result.Presets := TListPascalString.Create;
  Result.Checkpoints := TListPascalString.Create;
  Result.RawJSON := RawText;
  if root = nil then
    begin
      Result.ErrorCode := 'BAD_JSON';
      Result.ErrorMessage := 'the service answer could not be parsed';
      Exit;
    end;
  Result.Ok := LayaGetB(root, 'ok', False);
  if not Result.Ok then
    begin
      LayaReadError(root, Result.ErrorCode, Result.ErrorMessage, dummy);
      Exit;
    end;
  data := LayaObj(root, 'data');
  Result.LayaVersion := LayaGetS(data, 'laya_version');
  LayaStrList(data, 'question_types', Result.QuestionTypes);
  LayaStrList(data, 'checkpoints', Result.Checkpoints);
  presets := LayaObj(data, 'presets');
  if presets <> nil then
    for i := 0 to presets.Count - 1 do
      Result.Presets.Add(presets.Names[i]);
end;

end.
