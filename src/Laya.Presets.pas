unit Laya.Presets;
// ============================================================================
//  Laya.Presets - the question sets the demo programs ask, built in Pascal.
//
//  laya ships its presets in Python, and the service can hand them out through
//  laya.catalog. A demo still wants a typed, editable copy on this side: it keeps
//  the request visible in the Pascal source the reader is looking at, and a UI
//  can add or rename an option without a round trip.
//
//  Every preset writes its instructions against ONE named state field, in
//  backticks - message, body, post, prompt, request. The service reads that name
//  out of the instructions, so the demo has to put the text under exactly that
//  key: a state object with a single member named like the field.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Json, Z.UnicodeMixedLib,
  Laya.Json;

{ Customer support triage: intent, urgency, frustration, refund, churn.
  State field: message }
function LayaQuestionsTriage: TZ_JsonObject;

{ Inbound email triage: category, spam, phishing, urgency, needs reply.
  State field: body }
function LayaQuestionsEmail: TZ_JsonObject;

{ Content moderation: toxicity, harassment, threat, spam, severity.
  State field: post }
function LayaQuestionsModeration: TZ_JsonObject;

{ Sentiment / escalation for a free message - a compact three-question set
  that is cheap enough to run on every keystroke. State field: message }
function LayaQuestionsSentiment: TZ_JsonObject;

{ Model routing: difficulty, domain, tool need, sensitivity.
  State field: request }
function LayaQuestionsRouter: TZ_JsonObject;

{ Helpers used by the presets and by the demos that build their own set. }
function LayaAddChoice(Q: TZ_JsonObject; const QID, Instructions: TPascalString): TZ_JsonObject;
procedure LayaChoiceOption(const Choice: TZ_JsonObject; const Name, Description: TPascalString);
function LayaAddScore(Q: TZ_JsonObject; const QID, Instructions: TPascalString;
  const Legend: array of TPascalString): TZ_JsonObject;
function LayaAddNoul(Q: TZ_JsonObject; const QID, Instructions: TPascalString): TZ_JsonObject;

{ Wrap a text into the one-field state object the presets expect. }
function LayaStateField(const FieldName, Text: TPascalString): TZ_JsonObject;

implementation

function LayaAddChoice(Q: TZ_JsonObject; const QID, Instructions: TPascalString): TZ_JsonObject;
begin
  Result := Q.O[QID.Text];
  LayaSetS(Result, 'type', 'choice');
  LayaSetS(Result, 'instructions', Instructions);
end;

procedure LayaChoiceOption(const Choice: TZ_JsonObject; const Name, Description: TPascalString);
begin
  if Choice = nil then
    Exit;
  LayaSetS(Choice.O['criteria'], Name.Text, Description);
end;

function LayaAddScore(Q: TZ_JsonObject; const QID, Instructions: TPascalString;
  const Legend: array of TPascalString): TZ_JsonObject;
var
  arr: TZ_JsonArray;
  i: Integer;
begin
  Result := Q.O[QID.Text];
  LayaSetS(Result, 'type', 'score');
  LayaSetS(Result, 'instructions', Instructions);
  arr := Result.A['criteria'];
  for i := Low(Legend) to High(Legend) do
    arr.Add(Legend[i].Text);
end;

function LayaAddNoul(Q: TZ_JsonObject; const QID, Instructions: TPascalString): TZ_JsonObject;
begin
  Result := Q.O[QID.Text];
  LayaSetS(Result, 'type', 'noul');
  LayaSetS(Result, 'instructions', Instructions);
end;

function LayaStateField(const FieldName, Text: TPascalString): TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  LayaSetS(Result, FieldName.Text, Text);
end;

function LayaQuestionsTriage: TZ_JsonObject;
var
  q: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  q := LayaAddChoice(Result, 'intent', 'What does the customer want in `message`?');
  LayaChoiceOption(q, 'refund', 'money returned or a duplicate charge reversed');
  LayaChoiceOption(q, 'technical_help', 'a bug, outage or integration problem');
  LayaChoiceOption(q, 'billing_question', 'a question about an invoice, plan or payment method');
  LayaChoiceOption(q, 'information', 'general information, pricing or how-to');
  LayaChoiceOption(q, 'cancellation', 'wants to cancel or downgrade');
  LayaChoiceOption(q, 'other', 'none of the other options fits');

  LayaAddNoul(Result, 'is_urgent', 'Does `message` communicate time pressure or a deadline?');

  LayaAddScore(Result, 'frustration', 'How frustrated does the customer sound in `message`?',
    ['calm and neutral', 'concerned but civil', 'clearly annoyed', 'very angry or using strong language']);

  LayaAddNoul(Result, 'refund_requested', 'Does the customer ask for money back?');
  LayaAddNoul(Result, 'churn_risk',
    'Does `message` suggest the customer may leave for a competitor or cancel?');
end;

function LayaQuestionsEmail: TZ_JsonObject;
var
  q: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  q := LayaAddChoice(Result, 'category', 'Which team should handle the email in `body`?');
  LayaChoiceOption(q, 'billing', 'invoices, payments, refunds');
  LayaChoiceOption(q, 'technical', 'bugs, outages, integrations');
  LayaChoiceOption(q, 'sales', 'pricing, demos, new purchases');
  LayaChoiceOption(q, 'security', 'phishing, scams, account compromise');
  LayaChoiceOption(q, 'hr', 'hiring, leave, payroll');
  LayaChoiceOption(q, 'other', 'none of the above');

  LayaAddNoul(Result, 'is_spam', 'Is this email unsolicited spam or bulk marketing?');
  LayaAddNoul(Result, 'is_phishing',
    'Is this email a phishing or scam attempt to steal money, credentials, or personal data?');
  LayaAddScore(Result, 'urgency', 'How urgent is the request in `body`?',
    ['no time pressure', 'needs attention soon', 'blocking issue or hard deadline']);
  LayaAddNoul(Result, 'needs_reply', 'Does the sender expect a reply?');
end;

function LayaQuestionsModeration: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  LayaAddNoul(Result, 'toxic',
    'Is `post` toxic: rude, disrespectful or likely to make someone leave the discussion?');
  LayaAddNoul(Result, 'harassment', 'Does `post` target or harass a specific person?');
  LayaAddNoul(Result, 'threat', 'Does `post` threaten violence, harm or intimidation?');
  LayaAddNoul(Result, 'spam', 'Is `post` spam or advertising?');
  LayaAddScore(Result, 'severity', 'How severe is any rule-breaking in `post`?',
    ['no rule-breaking: ordinary on-topic post',
     'mild: rude tone or off-topic, no target',
     'clear violation: insults, harassment or spam aimed at someone',
     'severe: threats, hate speech or calls for violence']);
end;

function LayaQuestionsSentiment: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  LayaAddScore(Result, 'sentiment', 'How does the writer feel in `message`?',
    ['positive or satisfied', 'neutral or factual', 'negative or unhappy', 'angry or hostile']);
  LayaAddNoul(Result, 'wants_human', 'Does `message` ask for a human being?');
  LayaAddNoul(Result, 'churn_risk', 'Does `message` suggest the writer may cancel or leave?');
end;

function LayaQuestionsRouter: TZ_JsonObject;
var
  q: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
  LayaAddScore(Result, 'difficulty', 'How hard is `request` for a language model?',
    ['trivial: a lookup or one-liner',
     'easy: short answer, no reasoning',
     'moderate: several steps',
     'hard: long multi-step reasoning or specialist knowledge']);
  q := LayaAddChoice(Result, 'domain', 'What domain does `request` belong to?');
  LayaChoiceOption(q, 'code', 'software engineering, programming, refactoring, architecture, debugging');
  LayaChoiceOption(q, 'math_or_logic', 'mathematics, logic puzzles, proofs, complex calculation');
  LayaChoiceOption(q, 'writing', 'creative writing, essays, emails, blog posts, copywriting');
  LayaChoiceOption(q, 'factual_lookup', 'facts, definitions, trivia, history');
  LayaChoiceOption(q, 'data_analysis', 'statistics, SQL, data manipulation, metrics');
  LayaChoiceOption(q, 'chitchat', 'casual conversation, greetings, small talk');
  LayaAddNoul(Result, 'needs_tools',
    'Does answering `request` require external tools, search or private data?');
  LayaAddNoul(Result, 'is_sensitive',
    'Does `request` involve money, legal, medical or safety consequences?');
end;

end.
