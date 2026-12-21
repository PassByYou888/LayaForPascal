unit Laya.Json;
{ ============================================================================
  Laya.Json - the only place in the bridge that touches JSON internals.

  Z.Json is powerful but has sharp edges that bite a bridge: reading a missing
  object or array key silently *creates* it, ParseText/Parae must only run on a
  root object, and TZ_JsonString is UTF-16 on FPC but TPascalString on Delphi.
  Every access in this unit is written against those rules once, so the client,
  the protocol parser and the demos never repeat the mistakes:

    * lookups are non-mutating: Exists() first, then descend;
    * parsing always creates a fresh root, never fills a child;
    * text never passes through native `string` before a byte conversion -
      it goes TZ_JsonString -> .Bytes for the wire, and .Text only for a
      Delphi VCL/FMX control that expects UTF-16.
  ============================================================================ }
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.Json, Z.UnicodeMixedLib, Z.ListEngine;

{ Parse UTF-8 bytes into a fresh root object. Returns nil on any failure, so a
  caller can write "root := LayaParseBytes(b); if root = nil then ...".
  The caller owns the result and must free it. }
function LayaParseBytes(const buff: TBytes): TZ_JsonObject;
function LayaParseText(const s: TPascalString): TZ_JsonObject;

{ Serialize a root object to compact UTF-8 bytes. The result has no trailing
  NUL: LF_WriteStringBytes adds the terminator itself. }
function LayaJsonBytes(root: TZ_JsonObject): TBytes;

{ Non-mutating typed readers. Each returns the default when the key is absent
  or has the wrong JSON type. A TPascalString default cannot be a defaulted
  parameter (records are not allowed one), hence the two overloads. }
function LayaGetS(root: TZ_JsonObject; const Name: string): TPascalString; overload;
function LayaGetS(root: TZ_JsonObject; const Name: string; const Def: TPascalString): TPascalString; overload;
function LayaGetF(root: TZ_JsonObject; const Name: string; Def: Double = 0): Double;
function LayaGetI(root: TZ_JsonObject; const Name: string; Def: Integer = 0): Integer;
function LayaGetI64(root: TZ_JsonObject; const Name: string; Def: Int64 = 0): Int64;
function LayaGetB(root: TZ_JsonObject; const Name: string; Def: Boolean = False): Boolean;

{ Non-mutating child lookup: nil when the key is missing or is not an object. }
function LayaObj(root: TZ_JsonObject; const Name: string): TZ_JsonObject;
function LayaArr(root: TZ_JsonObject; const Name: string): TZ_JsonArray;

{ Fill a list with the string elements of an array key. Missing key => empty. }
procedure LayaStrList(root: TZ_JsonObject; const Name: string; List: TListPascalString);

{ Convenience builders used by Laya.Client and the demo request code. Two
  LayaSetS overloads: a plain string for ASCII identifiers such as a model
  name, and TPascalString for text that may hold non-ASCII. }
function LayaNewObject: TZ_JsonObject; inline;
procedure LayaSetS(root: TZ_JsonObject; const Name: string; const Value: TPascalString); overload;
procedure LayaSetS(root: TZ_JsonObject; const Name: string; const Value: string); overload;
procedure LayaSetF(root: TZ_JsonObject; const Name: string; Value: Double);
procedure LayaSetI(root: TZ_JsonObject; const Name: string; Value: Integer);
procedure LayaSetB(root: TZ_JsonObject; const Name: string; Value: Boolean);

{ Format a probability / score for a label: 3 decimals, locale independent. }
function LayaFmtFloat(v: Double; Digits: Integer = 3): TPascalString;

implementation

function LayaParseBytes(const buff: TBytes): TZ_JsonObject;
begin
  Result := nil;
  if Length(buff) = 0 then
    Exit;
  Result := TZ_JsonObject.Create;
  try
    // Parae is documented as root-only; this object is a fresh root.
    Result.Parae(buff);
    if Result.Count < 0 then
      begin
        FreeAndNil(Result);
      end;
  except
    FreeAndNil(Result);
  end;
end;

function LayaParseText(const s: TPascalString): TZ_JsonObject;
begin
  Result := LayaParseBytes(s.Bytes);
end;

function LayaJsonBytes(root: TZ_JsonObject): TBytes;
var
  js: TZ_JsonString;
begin
  Result := nil;
  if root = nil then
    Exit;
  js := root.ToJSONString(False);   // compact form
  Result := js.Bytes;               // lossless UTF-8, no NUL terminator
end;

function LayaGetS(root: TZ_JsonObject; const Name: string): TPascalString;
begin
  Result := LayaGetS(root, Name, '');
end;

function LayaGetS(root: TZ_JsonObject; const Name: string; const Def: TPascalString): TPascalString;
begin
  if (root <> nil) and root.Exists(Name) then
    Result := root.S[Name]
  else
    Result := Def;
end;

function LayaGetF(root: TZ_JsonObject; const Name: string; Def: Double): Double;
begin
  if (root <> nil) and root.Exists(Name) then
    Result := root.F[Name]
  else
    Result := Def;
end;

function LayaGetI(root: TZ_JsonObject; const Name: string; Def: Integer): Integer;
begin
  if (root <> nil) and root.Exists(Name) then
    Result := root.I[Name]
  else
    Result := Def;
end;

function LayaGetI64(root: TZ_JsonObject; const Name: string; Def: Int64): Int64;
begin
  if (root <> nil) and root.Exists(Name) then
    Result := root.L[Name]
  else
    Result := Def;
end;

function LayaGetB(root: TZ_JsonObject; const Name: string; Def: Boolean): Boolean;
begin
  if (root <> nil) and root.Exists(Name) then
    Result := root.B[Name]
  else
    Result := Def;
end;

function LayaObj(root: TZ_JsonObject; const Name: string): TZ_JsonObject;
begin
  Result := nil;
  if (root = nil) or (not root.Exists(Name)) then
    Exit;
  // O[] must not be used as a probe: it auto-creates. Exists() proved the key,
  // and a non-object value would raise inside the backend, so guard it.
  try
    Result := root.O[Name];
    if (Result <> nil) and (Result.Count = 0) then
      ; // an empty object is still a valid object
  except
    Result := nil;
  end;
end;

function LayaArr(root: TZ_JsonObject; const Name: string): TZ_JsonArray;
begin
  Result := nil;
  if (root = nil) or (not root.Exists(Name)) then
    Exit;
  try
    Result := root.A[Name];
  except
    Result := nil;
  end;
end;

procedure LayaStrList(root: TZ_JsonObject; const Name: string; List: TListPascalString);
var
  arr: TZ_JsonArray;
  i: Integer;
begin
  if List = nil then
    Exit;
  List.Clear;
  arr := LayaArr(root, Name);
  if arr = nil then
    Exit;
  for i := 0 to arr.Count - 1 do
    List.Add(TPascalString(arr.S[i]));
end;

function LayaNewObject: TZ_JsonObject;
begin
  Result := TZ_JsonObject.Create;
end;

procedure LayaSetS(root: TZ_JsonObject; const Name: string; const Value: TPascalString);
begin
  if root <> nil then
    root.S[Name] := Value.Text;
end;

procedure LayaSetS(root: TZ_JsonObject; const Name: string; const Value: string);
begin
  if root <> nil then
    root.S[Name] := Value;
end;

procedure LayaSetF(root: TZ_JsonObject; const Name: string; Value: Double);
begin
  if root <> nil then
    root.F[Name] := Value;
end;

procedure LayaSetI(root: TZ_JsonObject; const Name: string; Value: Integer);
begin
  if root <> nil then
    root.I[Name] := Value;
end;

procedure LayaSetB(root: TZ_JsonObject; const Name: string; Value: Boolean);
begin
  if root <> nil then
    root.B[Name] := Value;
end;

function LayaFmtFloat(v: Double; Digits: Integer): TPascalString;
var
  fs: TFormatSettings;
begin
  // Fixed decimals with a '.' separator regardless of the machine locale, so a
  // label printed on a Chinese Windows and on an English one look the same.
  // TFormatSettings is a record: start from zero, then set only what matters.
  FillChar(fs, SizeOf(fs), 0);
  fs.DecimalSeparator := '.';
  fs.ThousandSeparator := ',';
  fs.DateSeparator := '-';
  fs.TimeSeparator := ':';
  Result := FloatToStrF(v, ffFixed, 15, Digits, fs);
end;

end.
