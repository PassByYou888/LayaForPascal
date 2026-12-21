unit Laya.Diagnostics;
// ============================================================================
//  Laya.Diagnostics - run log and human readable summaries.
//
//  Two jobs that every demo needs and that must not be re-implemented (or
//  re-worded differently) in six places:
//
//    1. TLayaRunLog - one append-only text file next to the exe. A demo writes
//       "what happened" here on every step, so a screenshot plus this file is
//       enough to explain a run afterwards.
//    2. Answer formatting - turning a TLayaAnswer into the one-line summary a
//       status bar shows, and into the probability text a label shows.
//
//  No widget set is referenced: the demos pass plain strings to their controls.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib,
  Laya.Types;

type
  { Append-only UTF-8 log with a wall clock prefix on every line. Writes never
    raise: a demo that cannot open its log must still run. }
  TLayaRunLog = class(TCore_Object)
  private
    FFileName: TPascalString;
    FStream: TFileStream;
    FOpened: Boolean;
    FErrorText: TPascalString;
    FLines: Integer;
  public
    constructor Create(const FileName: string);
    destructor Destroy; override;
    procedure Write_(const Text_: string); overload;
    procedure Write_(const Text_: TPascalString); overload;
    procedure Section(const Title: string);
    property FileName: TPascalString read FFileName;
    property Opened: Boolean read FOpened;
    property ErrorText: TPascalString read FErrorText;
    property Lines: Integer read FLines;
  end;

{ "intent=refund p=0.721 conf=0.984 route=auto" - the shape a status bar wants. }
function LayaAnswerLine(const A: TLayaAnswer): string;

{ "refund 0.721 / billing_question 0.164 / ..." sorted by probability, top N.
  N <= 0 means all entries. }
function LayaProbabilityLine(const A: TLayaAnswer; TopN: Integer): string;

{ "0:rare 1:low 2:medium 3:high" from ScoreLegend when laya supplied it. }
function LayaLegendLine(const A: TLayaAnswer): string;

{ Full dump of one answer: one field per line. Used by the run log. }
function LayaAnswerBlock(const A: TLayaAnswer): string;

{ One line for a whole predict result (count + first failure reason). }
function LayaResultLine(const R: TLayaResult): string;

{ Stable, locale independent float text ("0.721", never "0,721"). }
function LayaNum(V: Double; Decimals: Integer = 3): string;

implementation

function LayaNum(V: Double; Decimals: Integer): string;
var
  fs: TFormatSettings;
begin
  // Locale independent: a run log written on a machine with a comma decimal
  // separator must still be readable by a parser expecting a dot.
  FillChar(fs, SizeOf(fs), 0);
  fs.DecimalSeparator := '.';
  fs.ThousandSeparator := #0;
  Result := FormatFloat('0.' + StringOfChar('0', Decimals), V, fs);
end;

constructor TLayaRunLog.Create(const FileName: string);
begin
  inherited Create;
  FFileName := FileName;
  FOpened := False;
  FLines := 0;
  try
    FStream := TFileStream.Create(FileName, fmCreate);
    FOpened := True;
  except
    on E: Exception do
      begin
        FStream := nil;
        FErrorText := E.Message;
      end;
  end;
end;

destructor TLayaRunLog.Destroy;
begin
  if FStream <> nil then
    begin
      try
        FStream.Free;
      except
        // a closed handle during teardown is not worth reporting
      end;
      FStream := nil;
    end;
  inherited Destroy;
end;

procedure TLayaRunLog.Write_(const Text_: string);
begin
  Write_(TPascalString(Text_));
end;

procedure TLayaRunLog.Write_(const Text_: TPascalString);
var
  line: TPascalString;
  raw: TBytes;
begin
  line := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + ' ' + Text_ + sLineBreak;
  Inc(FLines);
  if FStream = nil then
    Exit;
  raw := line.Bytes;
  try
    if Length(raw) > 0 then
      FStream.WriteBuffer(raw[0], Length(raw));
  except
    on E: Exception do
      FErrorText := E.Message;
  end;
end;

procedure TLayaRunLog.Section(const Title: string);
begin
  Write_('---- ' + Title + ' ----');
end;

function LayaAnswerLine(const A: TLayaAnswer): string;
var
  s: string;
begin
  s := A.QuestionID.Text + ': ';
  case A.Kind of
    lakChoice:
      s := s + 'choice=' + A.Choice.Text;
    lakScore:
      s := s + 'score=' + LayaNum(A.Score, 2);
    lakNoul:
      s := s + 'noul=' + LayaNum(A.Noul, 3);
  else
    s := s + 'unanswered';
  end;
  s := s + ' p=' + LayaNum(A.TopProbability, 3) +
    ' conf=' + LayaNum(A.Confidence, 3) +
    ' ans_conf=' + LayaNum(A.AnswerConfidence, 3);
  if A.Route <> '' then
    s := s + ' route=' + A.Route.Text;
  if A.Abstain then
    s := s + ' ABSTAIN';
  if A.Unbound then
    s := s + ' UNBOUND';
  Result := s;
end;

function LayaProbabilityLine(const A: TLayaAnswer; TopN: Integer): string;
var
  i, j, n: Integer;
  tmp: TLayaProbArray;
  it: TLayaProbItem;
begin
  n := Length(A.Probabilities);
  if n = 0 then
    begin
      if A.Kind = lakNoul then
        Result := 'yes ' + LayaNum(A.Noul, 3) + ' / no ' + LayaNum(1 - A.Noul, 3)
      else
        Result := '';
      Exit;
    end;

  // Copy and sort descending; the record array is small (<= 8 entries).
  SetLength(tmp, n);
  for i := 0 to n - 1 do
    tmp[i] := A.Probabilities[i];
  for i := 0 to n - 2 do
    for j := i + 1 to n - 1 do
      if tmp[j].Value > tmp[i].Value then
        begin
          it := tmp[i];
          tmp[i] := tmp[j];
          tmp[j] := it;
        end;

  if (TopN > 0) and (TopN < n) then
    n := TopN;

  Result := '';
  for i := 0 to n - 1 do
    begin
      if i > 0 then
        Result := Result + ' / ';
      Result := Result + tmp[i].Name.Text + ' ' + LayaNum(tmp[i].Value, 3);
    end;
end;

function LayaLegendLine(const A: TLayaAnswer): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to Length(A.ScoreLegend) - 1 do
    begin
      if i > 0 then
        Result := Result + ' ';
      Result := Result + A.ScoreLegend[i].Name.Text + ':' + LayaNum(A.ScoreLegend[i].Value, 0);
    end;
end;

function LayaAnswerBlock(const A: TLayaAnswer): string;
var
  nl: string;
begin
  nl := sLineBreak;
  Result :=
    '  question      : ' + A.QuestionID.Text + nl +
    '  kind          : ' + A.KindName.Text + nl +
    '  choice        : ' + A.Choice.Text + nl +
    '  score         : ' + LayaNum(A.Score, 3) + nl +
    '  noul          : ' + LayaNum(A.Noul, 3) + nl +
    '  top p         : ' + LayaNum(A.TopProbability, 3) + nl +
    '  confidence    : ' + LayaNum(A.Confidence, 3) + nl +
    '  answer conf   : ' + LayaNum(A.AnswerConfidence, 3) + nl +
    '  route         : ' + A.Route.Text + nl +
    '  abstain       : ' + BoolToStr(A.Abstain, True) + nl +
    '  unbound       : ' + BoolToStr(A.Unbound, True) + nl +
    '  probabilities : ' + LayaProbabilityLine(A, 0) + nl;
  if Length(A.ScoreLegend) > 0 then
    Result := Result + '  legend        : ' + LayaLegendLine(A) + nl;
end;

function LayaResultLine(const R: TLayaResult): string;
begin
  if not R.Ok then
    begin
      Result := 'FAILED code=' + R.ErrorCode.Text + ' msg=' + R.ErrorMessage.Text;
      Exit;
    end;
  Result := Format('%d answers, model=%s elapsed=%sms', [Length(R.Answers), R.Model.Text, LayaNum(R.ElapsedMS, 0)]);
end;

end.
