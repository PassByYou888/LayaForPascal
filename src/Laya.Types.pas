unit Laya.Types;
{ ============================================================================
  Laya.Types - value types shared by every unit of the X:\laya Pascal bridge.

  The records here are the only things a demo program touches: a prediction
  result (TLayaResult), a routing decision, service health, and the catalog of
  ready-made question sets. Nothing in this unit knows about LingoFuse, JSON or
  a GUI, so it compiles unchanged under Delphi and FPC/Lazarus.

  Text fields are TPascalString rather than the native `string`, because the
  native string is UTF-16 on Delphi and a byte string on FPC. A demo converts
  with .Text for a Delphi VCL/FMX control, or with .Bytes when the consumer
  wants UTF-8 (LCL, a file, a chart label).
  ============================================================================ }
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib, Z.ListEngine;

type
  { Which kind of answer laya produced for one question. The wire carries it in
    the answer's "type" field: choice / score / noul. }
  TLayaAnswerKind = (lakUnknown, lakChoice, lakScore, lakNoul);

  { One probability entry. For a choice question Name is the criterion key;
    for a score question Name is the bucket index as text ("0", "1", ...) and
    the legend lives in TLayaAnswer.ScoreLegend. }
  TLayaProbItem = record
    Name: TPascalString;
    Value: Double;
  end;
  TLayaProbArray = array of TLayaProbItem;

  { One answered question. Only the fields that belong to Kind are meaningful:
      lakChoice -> Choice, Probabilities, PredictionSet
      lakScore  -> Score, ScoreLegend, Probabilities
      lakNoul   -> Noul (probability that the answer is yes)
    Confidence / AnswerConfidence are laya's two calibrated numbers; Route is
    "auto" or "review" and is what a UI should gate on. }
  TLayaAnswer = record
    QuestionID: TPascalString;
    Kind: TLayaAnswerKind;
    Choice: TPascalString;
    Score: Double;
    ScoreLegend: TLayaProbArray;
    Noul: Double;
    Confidence: Double;
    AnswerConfidence: Double;
    Abstain: Boolean;
    Unbound: Boolean;
    Route: TPascalString;
    PredictionSet: array of TPascalString;
    Probabilities: TLayaProbArray;
    { True when the payload actually carried the field, so a UI can show "—"
      instead of a misleading 0.0. }
    HasChoice, HasScore, HasNoul: Boolean;
    function KindName: TPascalString;
    function TopProbability: Double;   // highest entry of Probabilities
    function ProbOf(const OptionName: string): Double;
  end;

  TLayaAnswerArray = array of TLayaAnswer;

  { The whole answer to one predict call, plus the error slot. Parsing never
    raises: a bad payload fills Ok=False and the Error* fields, because a demo
    must always be able to show what went wrong on its status line. }
  TLayaResult = record
    Ok: Boolean;
    Model: TPascalString;
    Answers: TLayaAnswerArray;
    InputTokens: Integer;
    StateTokens: Integer;
    Truncated: Boolean;
    RoutingModel: TPascalString;
    RoutingReason: TPascalString;
    ElapsedMS: Double;              // measured by the client, not by the engine
    UID: TPascalString;             // caller UID as the service saw it, for status lines
    RawJSON: TPascalString;         // the exact payload, for the run log
    ErrorCode: TPascalString;
    ErrorMessage: TPascalString;
    ErrorDetail: TPascalString;
    function AnswerIndex(const QuestionID: string): Integer;   // -1 when absent
    function Answer(const QuestionID: string): TLayaAnswer;    // default when absent
    function Summary: TPascalString;                            // one line for a status bar
  end;

  { A batch answer. The service returns one predict result per state, in the
    order the states were sent; every item has the same shape a single predict
    returns, so the UI code that walks TLayaAnswer works unchanged. }
  TLayaBatchResult = record
    Ok: Boolean;
    Count: Integer;
    Items: array of TLayaResult;
    ElapsedMS: Double;              // wall clock of the whole batch
    RawJSON: TPascalString;
    ErrorCode: TPascalString;
    ErrorMessage: TPascalString;
    ErrorDetail: TPascalString;
    function Item(const Index: Integer): TLayaResult;
    function Succeeded: Integer;    // items whose Ok is true
  end;

  { Route-mode decision: which checkpoint would answer, and why. }
  TLayaRouteDecision = record
    Ok: Boolean;
    Model: TPascalString;
    Repo: TPascalString;
    Reason: TPascalString;
    Language: TPascalString;
    Script: TPascalString;
    ErrorCode: TPascalString;
    ErrorMessage: TPascalString;
  end;

  { Service status. Everything here is cheap to obtain, so a demo can poll it
    on a timer without touching the model. }
  TLayaHealth = record
    Ok: Boolean;
    ServiceName: TPascalString;
    Endpoint: TPascalString;
    LayaVersion: TPascalString;
    TorchVersion: TPascalString;
    Device: TPascalString;
    CudaAvailable: Boolean;
    UptimeSec: Double;
    PredictCount: Integer;
    RouterReady: Boolean;
    Callers: Integer;
    TotalCalls: Integer;
    Checkpoints: TListPascalString;   // checkpoint names present on disk
    Loaded: TListPascalString;        // checkpoint names resident right now
    RawJSON: TPascalString;
    ErrorCode: TPascalString;
    ErrorMessage: TPascalString;
  end;

  { The catalog: which presets the service can build, and which question types
    it accepts. Question text itself stays in the service, so a demo names a
    preset instead of duplicating laya's vocabulary. }
  TLayaCatalog = record
    Ok: Boolean;
    LayaVersion: TPascalString;
    QuestionTypes: TListPascalString;
    Presets: TListPascalString;
    Checkpoints: TListPascalString;
    RawJSON: TPascalString;
    ErrorCode: TPascalString;
    ErrorMessage: TPascalString;
  end;

const
  { API names. Laya.Client.pas uses these; the Python side mirrors them in
    layaservice/config.py. }
  LAYA_API_HEALTH   = 'laya.health';
  LAYA_API_CATALOG  = 'laya.catalog';
  LAYA_API_PREDICT  = 'laya.predict';
  LAYA_API_ROUTE    = 'laya.route';
  LAYA_API_BATCH    = 'laya.batch';
  LAYA_API_ECHO     = 'laya.echo';
  LAYA_API_PING     = 'laya.ping';
  LAYA_API_BYE      = 'laya.bye';
  LAYA_API_SHUTDOWN = 'laya.shutdown';

  { Default mesh address of the service. "ipc:" keeps everything on the local
    machine; swap in "127.0.0.1:9900" to run the service over TCP. }
  LAYA_DEFAULT_ENDPOINT = 'ipc:laya_service';
  LAYA_SERVICE_APP_NAME = 'laya_service';

  { A cold call loads a checkpoint (about 10-13 s on CPU). A warm call is a few
    hundred milliseconds. Timeouts are chosen so a cold call cannot be mistaken
    for a dead service. }
  LAYA_TIMEOUT_PING_MS = 4000;
  LAYA_TIMEOUT_QUERY_MS = 15000;
  LAYA_TIMEOUT_PREDICT_MS = 120000;
  LAYA_TIMEOUT_BATCH_MS = 240000;

function LayaKindName(K: TLayaAnswerKind): TPascalString;
function LayaStrToKind(const S: TPascalString): TLayaAnswerKind;

implementation

function LayaKindName(K: TLayaAnswerKind): TPascalString;
begin
  case K of
    lakChoice: Result := 'choice';
    lakScore: Result := 'score';
    lakNoul: Result := 'noul';
  else
    Result := 'unknown';
  end;
end;

function LayaStrToKind(const S: TPascalString): TLayaAnswerKind;
begin
  // umlSameText is Z's case-insensitive compare; TPascalString has no LowerCase
  // mutator (its ToLower property only returns a native string copy).
  if umlSameText(S, 'choice') then
    Result := lakChoice
  else if umlSameText(S, 'score') then
    Result := lakScore
  else if umlSameText(S, 'noul') then
    Result := lakNoul
  else
    Result := lakUnknown;
end;

function TLayaAnswer.KindName: TPascalString;
begin
  Result := LayaKindName(Kind);
end;

function TLayaAnswer.TopProbability: Double;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to Length(Probabilities) - 1 do
    if Probabilities[i].Value > Result then
      Result := Probabilities[i].Value;
end;

function TLayaAnswer.ProbOf(const OptionName: string): Double;
var
  i: Integer;
  key: TPascalString;
begin
  Result := 0;
  key := OptionName;
  for i := 0 to Length(Probabilities) - 1 do
    if Probabilities[i].Name = key then
      Exit(Probabilities[i].Value);
end;

function TLayaResult.AnswerIndex(const QuestionID: string): Integer;
var
  i: Integer;
  key: TPascalString;
begin
  key := QuestionID;
  for i := 0 to Length(Answers) - 1 do
    if Answers[i].QuestionID = key then
      Exit(i);
  Result := -1;
end;

function TLayaResult.Answer(const QuestionID: string): TLayaAnswer;
var
  i: Integer;
begin
  i := AnswerIndex(QuestionID);
  if i >= 0 then
    Result := Answers[i]
  else
    FillChar(Result, SizeOf(Result), 0);
end;

function TLayaResult.Summary: TPascalString;
var
  i: Integer;
  a: TLayaAnswer;
  part: TPascalString;
begin
  if not Ok then
    Exit('error: ' + ErrorCode + ' ' + ErrorMessage);
  Result := '';
  for i := 0 to Length(Answers) - 1 do
    begin
      a := Answers[i];
      case a.Kind of
        lakChoice: part := a.QuestionID + '=' + a.Choice;
        lakScore: part := a.QuestionID + '=' + umlFloatToStr(a.Score);
        lakNoul: part := a.QuestionID + '=' + umlFloatToStr(a.Noul);
      else
        part := a.QuestionID + '=?';
      end;
      if Result <> '' then
        Result := Result + ', ';
      Result := Result + part;
    end;
end;

function TLayaBatchResult.Item(const Index: Integer): TLayaResult;
begin
  if (Index >= 0) and (Index < Length(Items)) then
    Result := Items[Index]
  else
    FillChar(Result, SizeOf(Result), 0);
end;

function TLayaBatchResult.Succeeded: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to Length(Items) - 1 do
    if Items[i].Ok then
      Inc(Result);
end;

end.
