unit Laya.Stat;
// ============================================================================
//  Laya.Stat - the statistics these demos need, and nothing else.
//
//  The new demos are about the half of an industrial decision a classifier
//  cannot produce: an interval, a p-value, a capability index, a survival curve,
//  a reserve. laya supplies the judgement on free text; the numbers below turn
//  that judgement into something a pharmacist, a quality engineer or an actuary
//  can sign.
//
//  Plain Pascal (SysUtils + Math only) so the unit builds under Delphi and FPC
//  and can be exercised from a console test program.
//
//  Conventions:
//  * dynamic arrays, 0 based;
//  * Cdf/Inv are two-sided for symmetric distributions (T, normal);
//  * a fit that cannot be made returns False instead of raising.
// ============================================================================
{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF FPC}

interface

uses
  SysUtils, Math;

type
  TDoubleArray = array of Double;
  TIntArray = array of Integer;
  TBoolArray = array of Boolean;
  TDoubleMatrix = array of TDoubleArray;

{ ------------------------------------------------------------------ basics - }
function StatSum(const X: TDoubleArray): Double;
function StatMean(const X: TDoubleArray): Double;
function StatVar(const X: TDoubleArray): Double;
function StatSD(const X: TDoubleArray): Double;
function StatMin(const X: TDoubleArray): Double;
function StatMax(const X: TDoubleArray): Double;
function StatSorted(const X: TDoubleArray): TDoubleArray;
function StatMedian(const X: TDoubleArray): Double;
function StatQuantileSorted(const Sorted: TDoubleArray; Q: Double): Double;
function StatQuantile(const X: TDoubleArray; Q: Double): Double;
function StatPearson(const X, Y: TDoubleArray): Double;
function StatSpearman(const X, Y: TDoubleArray): Double;
function StatSafeDiv(A, B: Double): Double;

{ ----------------------------------------------------------- distributions - }
function StatLogGamma(X: Double): Double;
function StatErf(X: Double): Double;
function StatBetaInc(A, B, X: Double): Double;
function StatGammaP(A, X: Double): Double;
function StatNormalCdf(Z: Double): Double;
function StatNormalPdf(Z: Double): Double;
function StatNormalInv(P: Double): Double;
function StatTCdf(T, DF: Double): Double;
function StatTInv(P, DF: Double): Double;
function StatChi2Cdf(X, DF: Double): Double;
function StatChi2Inv(P, DF: Double): Double;
function StatFCdf(F, DF1, DF2: Double): Double;
function StatFInv(P, DF1, DF2: Double): Double;

{ ------------------------------------------------------------ regression --- }
function StatOLS(const Y: TDoubleArray; const Design: TDoubleMatrix;
  out Beta: TDoubleArray; out ResidualDF: Integer; out MSE: Double): Boolean;
function StatOLSCovDiag(const Design: TDoubleMatrix; MSE: Double;
  out CovDiag: TDoubleArray): Boolean;

{ ------------------------------------------------------- normality / SPC --- }
function StatAndersonDarling(const X: TDoubleArray; out A2Star, PValue: Double): Boolean;
function StatBoxCoxLambda(const X: TDoubleArray; out Lambda: Double): Boolean;
procedure StatXbarRConstants(N: Integer; out A2, D3, D4, D2: Double);
function StatCapability(const X: TDoubleArray; LSL, USL: Double;
  out Cp, Cpk, Pp, Ppk, Mean, SDWithin, SDOverall: Double): Boolean;
{ Rule that flagged point i (1..4), 0 = in control. }
function StatWERules(const Z: TDoubleArray): TIntArray;

{ ---------------------------------------------------------------- Weibull - }
function StatWeibullFit(const T: TDoubleArray; const Failed: TBoolArray;
  out Shape, Scale, LogL: Double): Boolean;
function StatWeibullSE(const T: TDoubleArray; const Failed: TBoolArray;
  Shape, Scale: Double; out SEShape, SEScale: Double): Boolean;
function StatWeibullCdf(T, Shape, Scale: Double): Double;
function StatWeibullQuantile(Frac, Shape, Scale: Double): Double;
function StatWeibullLogL(const T: TDoubleArray; const Failed: TBoolArray;
  Shape, Mu: Double): Double;

{ --------------------------------------------------------------- survival - }
function StatKM(const Time: TDoubleArray; const Event: TBoolArray;
  out StepTime, Survival, GreenwoodSE, AtRisk: TDoubleArray): Boolean;
function StatKMMedian(const StepTime, Survival, GreenwoodSE: TDoubleArray;
  out MedianT, LoT, HiT: Double): Boolean;
function StatLogRank(const Time: TDoubleArray; const Event: TBoolArray;
  const Group: TIntArray; out Chi2, PValue, HR, HRLo, HRHi: Double): Boolean;

{ ------------------------------------------------------------ credit risk - }
function StatAUC(const Score: TDoubleArray; const Bad: TBoolArray): Double;
function StatKS(const Score: TDoubleArray; const Bad: TBoolArray): Double;
function StatPSI(const Base, Actual: TDoubleArray; Bins: Integer): Double;
function StatHosmerLemeshow(const PD: TDoubleArray; const Bad: TBoolArray;
  Groups: Integer; out Chi2, PValue: Double): Boolean;

implementation

{ ------------------------------------------------------------------ basics - }

function StatSum(const X: TDoubleArray): Double;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(X) do
    Result := Result + X[i];
end;

function StatMean(const X: TDoubleArray): Double;
begin
  if Length(X) = 0 then
    Result := 0
  else
    Result := StatSum(X) / Length(X);
end;

function StatVar(const X: TDoubleArray): Double;
var
  i, n: Integer;
  m, s: Double;
begin
  n := Length(X);
  if n < 2 then
    Exit(0);
  m := StatMean(X);
  s := 0;
  for i := 0 to n - 1 do
    s := s + Sqr(X[i] - m);
  Result := s / (n - 1);
end;

function StatSD(const X: TDoubleArray): Double;
begin
  Result := Sqrt(Max(0, StatVar(X)));
end;

function StatMin(const X: TDoubleArray): Double;
var
  i: Integer;
begin
  if Length(X) = 0 then
    Exit(0);
  Result := X[0];
  for i := 1 to High(X) do
    if X[i] < Result then
      Result := X[i];
end;

function StatMax(const X: TDoubleArray): Double;
var
  i: Integer;
begin
  if Length(X) = 0 then
    Exit(0);
  Result := X[0];
  for i := 1 to High(X) do
    if X[i] > Result then
      Result := X[i];
end;

function StatSorted(const X: TDoubleArray): TDoubleArray;
var
  i, j: Integer;
  v: Double;
begin
  Result := Copy(X);
  for i := 1 to High(Result) do
    begin
      v := Result[i];
      j := i - 1;
      while (j >= 0) and (Result[j] > v) do
        begin
          Result[j + 1] := Result[j];
          Dec(j);
        end;
      Result[j + 1] := v;
    end;
end;

function StatQuantileSorted(const Sorted: TDoubleArray; Q: Double): Double;
var
  Pos: Double;
  Lo, Hi: Integer;
begin
  if Length(Sorted) = 0 then
    Exit(0);
  if Q <= 0 then
    Exit(Sorted[0]);
  if Q >= 1 then
    Exit(Sorted[High(Sorted)]);
  Pos := Q * (Length(Sorted) - 1);
  Lo := Trunc(Pos);
  Hi := Min(Lo + 1, High(Sorted));
  Result := Sorted[Lo] + (Pos - Lo) * (Sorted[Hi] - Sorted[Lo]);
end;

function StatQuantile(const X: TDoubleArray; Q: Double): Double;
begin
  Result := StatQuantileSorted(StatSorted(X), Q);
end;

function StatMedian(const X: TDoubleArray): Double;
begin
  Result := StatQuantile(X, 0.5);
end;

function StatSafeDiv(A, B: Double): Double;
begin
  if Abs(B) < 1.0E-12 then
    Result := 0
  else
    Result := A / B;
end;

function StatPearson(const X, Y: TDoubleArray): Double;
var
  i, n: Integer;
  mx, my, sxy, sxx, syy, dx, dy: Double;
begin
  n := Min(Length(X), Length(Y));
  if n < 2 then
    Exit(0);
  mx := 0;
  my := 0;
  for i := 0 to n - 1 do
    begin
      mx := mx + X[i];
      my := my + Y[i];
    end;
  mx := mx / n;
  my := my / n;
  sxy := 0;
  sxx := 0;
  syy := 0;
  for i := 0 to n - 1 do
    begin
      dx := X[i] - mx;
      dy := Y[i] - my;
      sxy := sxy + dx * dy;
      sxx := sxx + dx * dx;
      syy := syy + dy * dy;
    end;
  if (sxx <= 1.0E-12) or (syy <= 1.0E-12) then
    Exit(0);
  Result := sxy / Sqrt(sxx * syy);
end;

function StatSpearman(const X, Y: TDoubleArray): Double;
var
  n, i, j, k: Integer;
  rx, ry: TDoubleArray;
begin
  n := Min(Length(X), Length(Y));
  if n < 3 then
    Exit(0);
  SetLength(rx, n);
  SetLength(ry, n);
  for i := 0 to n - 1 do
    begin
      k := 0;
      for j := 0 to n - 1 do
        if X[j] < X[i] then
          Inc(k);
      rx[i] := k + 1;
      k := 0;
      for j := 0 to n - 1 do
        if Y[j] < Y[i] then
          Inc(k);
      ry[i] := k + 1;
    end;
  Result := StatPearson(rx, ry);
end;

{ ----------------------------------------------------------- distributions - }

function StatLogGamma(X: Double): Double;
const
  C: array [0 .. 5] of Double = (76.18009172947146, -86.50532032941677,
    24.01409824083091, -1.231739572450155, 0.1208650973866179E-2,
    -0.5395239384953E-5);
var
  Y, Tmp, Ser: Double;
  j: Integer;
begin
  Y := X;
  Tmp := X + 5.5;
  Tmp := Tmp - (X + 0.5) * Ln(Tmp);
  Ser := 1.000000000190015;
  for j := 0 to 5 do
    begin
      Y := Y + 1;
      Ser := Ser + C[j] / Y;
    end;
  Result := -Tmp + Ln(2.5066282746310005 * Ser / X);
end;

function BetaCF(A, B, X: Double): Double;
const
  MAXIT = 300;
  EPS = 3.0E-16;
  FPMIN = 1.0E-300;
var
  Qab, Qap, Qam, C, D, H, AA, Del: Double;
  M, M2: Integer;
begin
  Qab := A + B;
  Qap := A + 1;
  Qam := A - 1;
  C := 1;
  D := 1 - Qab * X / Qap;
  if Abs(D) < FPMIN then
    D := FPMIN;
  D := 1 / D;
  H := D;
  M := 0;
  while M < MAXIT do
    begin
      M := M + 1;
      M2 := 2 * M;
      AA := M * (B - M) * X / ((Qam + M2) * (A + M2));
      D := 1 + AA * D;
      if Abs(D) < FPMIN then
        D := FPMIN;
      C := 1 + AA / C;
      if Abs(C) < FPMIN then
        C := FPMIN;
      D := 1 / D;
      H := H * D * C;
      AA := -(A + M) * (Qab + M) * X / ((A + M2) * (Qap + M2));
      D := 1 + AA * D;
      if Abs(D) < FPMIN then
        D := FPMIN;
      C := 1 + AA / C;
      if Abs(C) < FPMIN then
        C := FPMIN;
      D := 1 / D;
      Del := D * C;
      H := H * Del;
      if Abs(Del - 1) < EPS then
        Break;
    end;
  Result := H;
end;

function StatBetaInc(A, B, X: Double): Double;
var
  Bt: Double;
begin
  if X <= 0 then
    Exit(0);
  if X >= 1 then
    Exit(1);
  Bt := Exp(StatLogGamma(A + B) - StatLogGamma(A) - StatLogGamma(B) +
    A * Ln(X) + B * Ln(1 - X));
  if X < (A + 1) / (A + B + 2) then
    Result := Bt * BetaCF(A, B, X) / A
  else
    Result := 1 - Bt * BetaCF(B, A, 1 - X) / B;
end;

function StatErf(X: Double): Double;
var
  T, Y: Double;
begin
  // Numerical Recipes erfc, fractional error < 1.2e-7: enough for tail
  // probabilities quoted to four decimals, and identical on both compilers.
  T := 1 / (1 + 0.5 * Abs(X));
  Y := T * Exp(-X * X - 1.26551223 + T * (1.00002368 + T * (0.37409196 +
    T * (0.09678418 + T * (-0.18628806 + T * (0.27886807 + T * (-1.13520398 +
    T * (1.48851587 + T * (-0.82215223 + T * 0.17087277)))))))));
  if X >= 0 then
    Result := 1 - Y
  else
    Result := Y - 1;
end;

{ Regularised lower incomplete gamma P(a,x); chi-square CDF is P(df/2, x/2). }
function StatGammaP(A, X: Double): Double;
var
  Sum, Del, Ap, B, C, D, H, An: Double;
  N: Integer;
begin
  if X <= 0 then
    Exit(0);
  if X < A + 1 then
    begin
      Ap := A;
      Sum := 1 / A;
      Del := Sum;
      N := 0;
      while N < 500 do
        begin
          N := N + 1;
          Ap := Ap + 1;
          Del := Del * X / Ap;
          Sum := Sum + Del;
          if Abs(Del) < Abs(Sum) * 1.0E-15 then
            Break;
        end;
      Result := Sum * Exp(-X + A * Ln(X) - StatLogGamma(A));
    end
  else
    begin
      // Lentz continued fraction for Q(a,x)
      B := X + 1 - A;
      C := 1 / 1.0E-300;
      D := 1 / B;
      H := D;
      N := 0;
      while N < 500 do
        begin
          N := N + 1;
          An := -N * (N - A);
          B := B + 2;
          D := An * D + B;
          if Abs(D) < 1.0E-300 then
            D := 1.0E-300;
          C := B + An / C;
          if Abs(C) < 1.0E-300 then
            C := 1.0E-300;
          D := 1 / D;
          Del := D * C;
          H := H * Del;
          if Abs(Del - 1) < 1.0E-15 then
            Break;
        end;
      Result := 1 - Exp(-X + A * Ln(X) - StatLogGamma(A)) * H;
    end;
  Result := Min(Max(Result, 0), 1);
end;

function StatNormalCdf(Z: Double): Double;
begin
  Result := 0.5 * (1 + StatErf(Z / Sqrt(2)));
end;

function StatNormalPdf(Z: Double): Double;
begin
  Result := Exp(-0.5 * Z * Z) / Sqrt(2 * Pi);
end;

function StatNormalInv(P: Double): Double;
const
  A: array [0 .. 5] of Double = (-3.969683028665376E+01, 2.209460984245205E+02,
    -2.759285104469687E+02, 1.383577518672690E+02, -3.066479806614716E+01,
    2.506628277459239E+00);
  B: array [0 .. 4] of Double = (-5.447609879822406E+01, 1.615858368580409E+02,
    -1.556989798598866E+02, 6.680131188771972E+01, -1.328068155288572E+01);
  C: array [0 .. 5] of Double = (-7.784894002430293E-03, -3.223964580411365E-01,
    -2.400758277161838E+00, -2.549732539343734E+00, 4.374664141464968E+00,
    2.938163982698783E+00);
  D: array [0 .. 4] of Double = (7.784695709041462E-03, 3.224671290700398E-01,
    2.445134137142996E+00, 3.754408661907416E+00, 0);
var
  Plow, Phigh, Q, R: Double;
begin
  if P <= 0 then
    Exit(-8);
  if P >= 1 then
    Exit(8);
  Plow := 0.02425;
  Phigh := 1 - Plow;
  if P < Plow then
    begin
      Q := Sqrt(-2 * Ln(P));
      Result := (((((C[0] * Q + C[1]) * Q + C[2]) * Q + C[3]) * Q + C[4]) * Q +
        C[5]) / ((((D[0] * Q + D[1]) * Q + D[2]) * Q + D[3]) * Q + 1);
    end
  else if P <= Phigh then
    begin
      Q := P - 0.5;
      R := Q * Q;
      Result := (((((A[0] * R + A[1]) * R + A[2]) * R + A[3]) * R + A[4]) * R +
        A[5]) * Q / (((((B[0] * R + B[1]) * R + B[2]) * R + B[3]) * R + B[4]) *
        R + 1);
    end
  else
    begin
      Q := Sqrt(-2 * Ln(1 - P));
      Result := -(((((C[0] * Q + C[1]) * Q + C[2]) * Q + C[3]) * Q + C[4]) * Q +
        C[5]) / ((((D[0] * Q + D[1]) * Q + D[2]) * Q + D[3]) * Q + 1);
    end;
end;

function StatTCdf(T, DF: Double): Double;
var
  X: Double;
begin
  if DF <= 0 then
    Exit(0);
  X := DF / (DF + T * T);
  if T >= 0 then
    Result := 1 - 0.5 * StatBetaInc(DF / 2, 0.5, X)
  else
    Result := 0.5 * StatBetaInc(DF / 2, 0.5, X);
end;

function StatTInv(P, DF: Double): Double;
var
  Lo, Hi, Mid: Double;
  i: Integer;
begin
  Lo := -100;
  Hi := 100;
  for i := 1 to 120 do
    begin
      Mid := (Lo + Hi) / 2;
      if StatTCdf(Mid, DF) < P then
        Lo := Mid
      else
        Hi := Mid;
    end;
  Result := (Lo + Hi) / 2;
end;

function StatChi2Cdf(X, DF: Double): Double;
begin
  if X <= 0 then
    Exit(0);
  Result := StatGammaP(DF / 2, X / 2);
end;

function StatChi2Inv(P, DF: Double): Double;
var
  Lo, Hi, Mid: Double;
  i: Integer;
begin
  if P <= 0 then
    Exit(0);
  Lo := 0;
  Hi := Max(10, DF * 3 + 30);
  for i := 1 to 120 do
    begin
      Mid := (Lo + Hi) / 2;
      if StatChi2Cdf(Mid, DF) < P then
        Lo := Mid
      else
        Hi := Mid;
    end;
  Result := (Lo + Hi) / 2;
end;

function StatFCdf(F, DF1, DF2: Double): Double;
begin
  if F <= 0 then
    Exit(0);
  Result := StatBetaInc(DF1 / 2, DF2 / 2, DF1 * F / (DF1 * F + DF2));
end;

function StatFInv(P, DF1, DF2: Double): Double;
var
  Lo, Hi, Mid: Double;
  i: Integer;
begin
  Lo := 0;
  Hi := 100;
  for i := 1 to 120 do
    begin
      Mid := (Lo + Hi) / 2;
      if StatFCdf(Mid, DF1, DF2) < P then
        Lo := Mid
      else
        Hi := Mid;
    end;
  Result := (Lo + Hi) / 2;
end;

{ ------------------------------------------------------------ regression --- }

function SolveLinear(var A: TDoubleMatrix; var B: TDoubleArray; N: Integer): Boolean;
var
  i, j, k, P: Integer;
  F, Tmp: Double;
begin
  Result := False;
  for i := 0 to N - 1 do
    begin
      P := i;
      for j := i + 1 to N - 1 do
        if Abs(A[j][i]) > Abs(A[P][i]) then
          P := j;
      if Abs(A[P][i]) < 1.0E-12 then
        Exit;
      if P <> i then
        begin
          for k := 0 to N - 1 do
            begin
              Tmp := A[i][k];
              A[i][k] := A[P][k];
              A[P][k] := Tmp;
            end;
          Tmp := B[i];
          B[i] := B[P];
          B[P] := Tmp;
        end;
      for j := i + 1 to N - 1 do
        begin
          F := A[j][i] / A[i][i];
          if F = 0 then
            Continue;
          for k := i to N - 1 do
            A[j][k] := A[j][k] - F * A[i][k];
          B[j] := B[j] - F * B[i];
        end;
    end;
  for i := N - 1 downto 0 do
    begin
      Tmp := B[i];
      for k := i + 1 to N - 1 do
        Tmp := Tmp - A[i][k] * B[k];
      B[i] := Tmp / A[i][i];
    end;
  Result := True;
end;

function CrossProd(const Design: TDoubleMatrix; out XtX: TDoubleMatrix): Boolean;
var
  n, p, i, j, r: Integer;
begin
  Result := False;
  n := Length(Design);
  if n = 0 then
    Exit;
  p := Length(Design[0]);
  SetLength(XtX, p);
  for i := 0 to p - 1 do
    begin
      SetLength(XtX[i], p);
      for j := 0 to p - 1 do
        XtX[i][j] := 0;
    end;
  for r := 0 to n - 1 do
    for i := 0 to p - 1 do
      for j := 0 to p - 1 do
        XtX[i][j] := XtX[i][j] + Design[r][i] * Design[r][j];
  Result := True;
end;

function NormalEquations(const Y: TDoubleArray; const Design: TDoubleMatrix;
  out XtX: TDoubleMatrix; out XtY: TDoubleArray): Boolean;
var
  n, p, i, r: Integer;
begin
  Result := False;
  n := Length(Design);
  if (n = 0) or (Length(Y) <> n) then
    Exit;
  if not CrossProd(Design, XtX) then
    Exit;
  p := Length(Design[0]);
  SetLength(XtY, p);
  for i := 0 to p - 1 do
    XtY[i] := 0;
  for r := 0 to n - 1 do
    for i := 0 to p - 1 do
      XtY[i] := XtY[i] + Design[r][i] * Y[r];
  Result := True;
end;

function StatOLS(const Y: TDoubleArray; const Design: TDoubleMatrix;
  out Beta: TDoubleArray; out ResidualDF: Integer; out MSE: Double): Boolean;
var
  XtX: TDoubleMatrix;
  XtY, B: TDoubleArray;
  n, p, r, i: Integer;
  SS, Fitted: Double;
begin
  Result := False;
  Beta := nil;
  ResidualDF := 0;
  MSE := 0;
  n := Length(Y);
  if (n = 0) or (Length(Design) <> n) then
    Exit;
  p := Length(Design[0]);
  if n <= p then
    Exit;
  if not NormalEquations(Y, Design, XtX, XtY) then
    Exit;
  B := Copy(XtY);
  if not SolveLinear(XtX, B, p) then
    Exit;
  SS := 0;
  for r := 0 to n - 1 do
    begin
      Fitted := 0;
      for i := 0 to p - 1 do
        Fitted := Fitted + B[i] * Design[r][i];
      SS := SS + Sqr(Y[r] - Fitted);
    end;
  Beta := B;
  ResidualDF := n - p;
  if ResidualDF > 0 then
    MSE := SS / ResidualDF;
  Result := True;
end;

function StatOLSCovDiag(const Design: TDoubleMatrix; MSE: Double;
  out CovDiag: TDoubleArray): Boolean;
var
  XtX: TDoubleMatrix;
  E: TDoubleArray;
  p, i, j, r, k: Integer;
  A: TDoubleMatrix;
begin
  Result := False;
  p := Length(Design[0]);
  if not CrossProd(Design, XtX) then
    Exit;
  SetLength(CovDiag, p);
  for j := 0 to p - 1 do
    begin
      SetLength(E, p);
      for i := 0 to p - 1 do
        E[i] := Ord(i = j);
      SetLength(A, p);
      for r := 0 to p - 1 do
        begin
          SetLength(A[r], p);
          for k := 0 to p - 1 do
            A[r][k] := XtX[r][k];
        end;
      if not SolveLinear(A, E, p) then
        Exit;
      CovDiag[j] := E[j] * MSE;
    end;
  Result := True;
end;

{ ------------------------------------------------------- normality / SPC --- }

function StatAndersonDarling(const X: TDoubleArray; out A2Star, PValue: Double): Boolean;
var
  S: TDoubleArray;
  n, i: Integer;
  m, sd, A2, F1, F2, Sum: Double;
begin
  Result := False;
  A2Star := 0;
  PValue := 0;
  n := Length(X);
  if n < 8 then
    Exit;
  m := StatMean(X);
  sd := StatSD(X);
  if sd <= 1.0E-12 then
    Exit;
  S := StatSorted(X);
  Sum := 0;
  for i := 0 to n - 1 do
    begin
      F1 := StatNormalCdf((S[i] - m) / sd);
      F2 := StatNormalCdf((S[n - 1 - i] - m) / sd);
      F1 := Min(Max(F1, 1.0E-12), 1 - 1.0E-12);
      F2 := Min(Max(F2, 1.0E-12), 1 - 1.0E-12);
      Sum := Sum + (2 * i + 1) * (Ln(F1) + Ln(1 - F2));
    end;
  A2 := -n - Sum / n;
  A2Star := A2 * (1 + 0.75 / n + 2.25 / (n * n));
  if A2Star < 0.2 then
    PValue := 1 - Exp(-13.436 + 101.14 * A2Star - 223.73 * Sqr(A2Star))
  else if A2Star < 0.34 then
    PValue := 1 - Exp(-8.318 + 42.796 * A2Star - 59.938 * Sqr(A2Star))
  else if A2Star < 0.6 then
    PValue := Exp(0.9177 - 4.279 * A2Star - 1.38 * Sqr(A2Star))
  else
    PValue := Exp(1.2937 - 5.709 * A2Star + 0.0186 * Sqr(A2Star));
  PValue := Min(Max(PValue, 0), 1);
  Result := True;
end;

function StatBoxCoxLambda(const X: TDoubleArray; out Lambda: Double): Boolean;
var
  i, k, n: Integer;
  v, L, Ly, Best, Gm, SDy: Double;
  Y: TDoubleArray;
begin
  Result := False;
  Lambda := 1;
  n := Length(X);
  if n < 3 then
    Exit;
  for i := 0 to n - 1 do
    if X[i] <= 0 then
      Exit;
  Ly := 0;
  for i := 0 to n - 1 do
    Ly := Ly + Ln(X[i]);
  Ly := Ly / n;
  Gm := Exp(Ly);
  Best := -1.0E300;
  SetLength(Y, n);
  for k := -40 to 40 do
    begin
      v := k / 20;
      for i := 0 to n - 1 do
        if Abs(v) < 1.0E-9 then
          Y[i] := Ln(X[i])
        else
          Y[i] := (Power(X[i], v) - 1) / v;
      SDy := StatSD(Y);
      if SDy <= 1.0E-12 then
        Continue;
      // concentrated log-likelihood up to a constant
      L := -n * Ln(SDy) + (v - 1) * n * Ln(Gm);
      if L > Best then
        begin
          Best := L;
          Lambda := v;
        end;
    end;
  Result := True;
end;

procedure StatXbarRConstants(N: Integer; out A2, D3, D4, D2: Double);
begin
  A2 := 0.577; D3 := 0; D4 := 2.114; D2 := 2.326;
  case N of
    2: begin A2 := 1.880; D3 := 0; D4 := 3.267; D2 := 1.128; end;
    3: begin A2 := 1.023; D3 := 0; D4 := 2.574; D2 := 1.693; end;
    4: begin A2 := 0.729; D3 := 0; D4 := 2.282; D2 := 2.059; end;
    5: begin A2 := 0.577; D3 := 0; D4 := 2.114; D2 := 2.326; end;
    6: begin A2 := 0.483; D3 := 0; D4 := 2.004; D2 := 2.534; end;
    7: begin A2 := 0.419; D3 := 0.076; D4 := 1.924; D2 := 2.704; end;
    8: begin A2 := 0.373; D3 := 0.136; D4 := 1.864; D2 := 2.847; end;
    9: begin A2 := 0.337; D3 := 0.184; D4 := 1.816; D2 := 2.970; end;
    10: begin A2 := 0.308; D3 := 0.223; D4 := 1.777; D2 := 3.078; end;
  end;
end;

function StatCapability(const X: TDoubleArray; LSL, USL: Double;
  out Cp, Cpk, Pp, Ppk, Mean, SDWithin, SDOverall: Double): Boolean;
var
  i, n: Integer;
  Sum: Double;
begin
  Result := False;
  Cp := 0; Cpk := 0; Pp := 0; Ppk := 0; Mean := 0; SDWithin := 0; SDOverall := 0;
  n := Length(X);
  if n < 2 then
    Exit;
  Mean := StatMean(X);
  SDOverall := StatSD(X);
  // Within sigma from the average moving range (I-MR estimate), robust to drift.
  Sum := 0;
  for i := 1 to n - 1 do
    Sum := Sum + Abs(X[i] - X[i - 1]);
  SDWithin := StatSafeDiv(Sum / (n - 1), 1.128);
  // Guard: a moving range collapses when the rows happen to be sorted (a
  // report exported by value rather than by production order). When within
  // sigma falls below a fifth of the overall spread the data cannot be in
  // run order, so the overall sigma is the honest estimate.
  if (SDWithin <= 1.0E-12) or (SDWithin < 0.2 * SDOverall) then
    SDWithin := SDOverall;
  if (USL > LSL) and (SDWithin > 1.0E-12) then
    begin
      Cp := (USL - LSL) / (6 * SDWithin);
      Cpk := Min(USL - Mean, Mean - LSL) / (3 * SDWithin);
    end;
  if (USL > LSL) and (SDOverall > 1.0E-12) then
    begin
      Pp := (USL - LSL) / (6 * SDOverall);
      Ppk := Min(USL - Mean, Mean - LSL) / (3 * SDOverall);
    end;
  Result := True;
end;

function StatWERules(const Z: TDoubleArray): TIntArray;
var
  i, k, n, Cnt: Integer;

  function SameSide(A, B: Double): Boolean;
  begin
    Result := ((A > 0) and (B > 0)) or ((A < 0) and (B < 0));
  end;

begin
  n := Length(Z);
  Result := nil;
  SetLength(Result, n);
  for i := 0 to n - 1 do
    Result[i] := 0;
  for i := 0 to n - 1 do
    begin
      if Abs(Z[i]) > 3 then
        Result[i] := 1;
      if i >= 2 then
        begin
          if (Abs(Z[i]) > 2) and (Abs(Z[i - 1]) > 2) and SameSide(Z[i], Z[i - 1]) then
            Result[i] := 2;
          if (Abs(Z[i]) > 2) and (Abs(Z[i - 2]) > 2) and SameSide(Z[i], Z[i - 2]) then
            Result[i] := 2;
        end;
      if i >= 4 then
        begin
          Cnt := 0;
          for k := i - 4 to i do
            if (Abs(Z[k]) > 1) and SameSide(Z[k], Z[i]) then
              Inc(Cnt);
          if Cnt >= 4 then
            Result[i] := 3;
        end;
      if i >= 7 then
        begin
          Cnt := 0;
          for k := i - 7 to i do
            if SameSide(Z[k], Z[i]) then
              Inc(Cnt);
          if Cnt = 8 then
            Result[i] := 4;
        end;
    end;
end;

{ ---------------------------------------------------------------- Weibull - }

function StatWeibullLogL(const T: TDoubleArray; const Failed: TBoolArray;
  Shape, Mu: Double): Double;
var
  i: Integer;
  L, Scale, U: Double;
begin
  Scale := Exp(Mu);
  L := 0;
  for i := 0 to High(T) do
    begin
      if T[i] <= 0 then
        Continue;
      U := Power(T[i] / Scale, Shape);
      if Failed[i] then
        L := L + Ln(Shape) - Mu + (Shape - 1) * (Ln(T[i]) - Mu);
      L := L - U;
    end;
  Result := L;
end;

function ProfileLogL(const T: TDoubleArray; const Failed: TBoolArray;
  Beta: Double; out Scale: Double): Double;
var
  i, r: Integer;
  A: Double;
begin
  A := 0;
  r := 0;
  for i := 0 to High(T) do
    if T[i] > 0 then
      begin
        A := A + Power(T[i], Beta);
        if Failed[i] then
          Inc(r);
      end;
  if (r = 0) or (A <= 0) then
    begin
      Scale := 1;
      Exit(-1.0E300);
    end;
  // For fixed beta the MLE scale is closed form: eta^beta = sum(t^beta)/r.
  Scale := Power(A / r, 1 / Beta);
  Result := StatWeibullLogL(T, Failed, Beta, Ln(Scale));
end;

function StatWeibullFit(const T: TDoubleArray; const Failed: TBoolArray;
  out Shape, Scale, LogL: Double): Boolean;
var
  r, i, Iter: Integer;
  Lo, Hi, M1, M2, L1, L2, S1, S2: Double;
  Best, BestS: Double;
begin
  Result := False;
  Shape := 1;
  Scale := 1;
  LogL := 0;
  if Length(T) < 3 then
    Exit;
  r := 0;
  for i := 0 to High(Failed) do
    if Failed[i] then
      Inc(r);
  if r = 0 then
    Exit;

  // Golden-section search on beta in [0.2, 12]: the profile likelihood is
  // unimodal in practice and this avoids a Newton step that can leave the
  // admissible range on heavy censoring.
  Lo := 0.2;
  Hi := 12;
  for Iter := 1 to 80 do
    begin
      M1 := Lo + 0.382 * (Hi - Lo);
      M2 := Lo + 0.618 * (Hi - Lo);
      L1 := ProfileLogL(T, Failed, M1, S1);
      L2 := ProfileLogL(T, Failed, M2, S2);
      if L1 > L2 then
        Hi := M2
      else
        Lo := M1;
    end;
  Best := (Lo + Hi) / 2;
  LogL := ProfileLogL(T, Failed, Best, BestS);
  Shape := Best;
  Scale := BestS;
  Result := (Shape > 0) and (Scale > 0);
end;

function StatWeibullSE(const T: TDoubleArray; const Failed: TBoolArray;
  Shape, Scale: Double; out SEShape, SEScale: Double): Boolean;
var
  Mu, Step, H00, H11, H01, Det, C00, C11: Double;

  function LL(const B, M: Double): Double;
  begin
    Result := StatWeibullLogL(T, Failed, B, M);
  end;

begin
  Result := False;
  SEShape := 0;
  SEScale := 0;
  Mu := Ln(Scale);
  Step := 1.0E-3;
  H00 := (LL(Shape + Step, Mu) - 2 * LL(Shape, Mu) + LL(Shape - Step, Mu)) / Sqr(Step);
  H11 := (LL(Shape, Mu + Step) - 2 * LL(Shape, Mu) + LL(Shape, Mu - Step)) / Sqr(Step);
  H01 := (LL(Shape + Step, Mu + Step) - LL(Shape + Step, Mu - Step)
    - LL(Shape - Step, Mu + Step) + LL(Shape - Step, Mu - Step)) / (4 * Sqr(Step));
  Det := H00 * H11 - H01 * H01;
  if Abs(Det) < 1.0E-10 then
    Exit;
  // The Hessian of ln L is negative definite at a maximum; the information
  // matrix is its negative, so the covariance diagonal is (-H11, -H00) / det(H).
  C00 := -H11 / Det;
  C11 := -H00 / Det;
  if (C00 <= 0) or (C11 <= 0) then
    Exit;
  SEShape := Sqrt(C00);
  SEScale := Scale * Sqrt(C11);
  Result := True;
end;

function StatWeibullCdf(T, Shape, Scale: Double): Double;
begin
  if (T <= 0) or (Scale <= 0) or (Shape <= 0) then
    Exit(0);
  Result := 1 - Exp(-Power(T / Scale, Shape));
end;

function StatWeibullQuantile(Frac, Shape, Scale: Double): Double;
begin
  if (Frac <= 0) or (Frac >= 1) or (Shape <= 0) or (Scale <= 0) then
    Exit(0);
  Result := Scale * Power(-Ln(1 - Frac), 1 / Shape);
end;

{ --------------------------------------------------------------- survival - }

procedure SortIndexByTime(const Time: TDoubleArray; var Idx: TIntArray);
var
  i, j, k, n: Integer;
begin
  n := Length(Time);
  SetLength(Idx, n);
  for i := 0 to n - 1 do
    Idx[i] := i;
  for i := 1 to n - 1 do
    begin
      j := i - 1;
      k := Idx[i];
      while (j >= 0) and (Time[Idx[j]] > Time[k]) do
        begin
          Idx[j + 1] := Idx[j];
          Dec(j);
        end;
      Idx[j + 1] := k;
    end;
end;

function StatKM(const Time: TDoubleArray; const Event: TBoolArray;
  out StepTime, Survival, GreenwoodSE, AtRisk: TDoubleArray): Boolean;
var
  n, i, j, k, Risk, Events: Integer;
  S, Cum, TmpT: Double;
  Idx: TIntArray;
begin
  Result := False;
  SetLength(StepTime, 0);
  SetLength(Survival, 0);
  SetLength(GreenwoodSE, 0);
  SetLength(AtRisk, 0);
  n := Min(Length(Time), Length(Event));
  if n = 0 then
    Exit;
  SortIndexByTime(Time, Idx);

  S := 1;
  Cum := 0;
  i := 0;
  while i < n do
    begin
      TmpT := Time[Idx[i]];
      Risk := n - i;
      Events := 0;
      j := i;
      while (j < n) and (Abs(Time[Idx[j]] - TmpT) < 1.0E-9) do
        begin
          if Event[Idx[j]] then
            Inc(Events);
          Inc(j);
        end;
      if Events > 0 then
        begin
          S := S * (1 - Events / Risk);
          if Risk > Events then
            Cum := Cum + Events / (Risk * (Risk - Events))
          else
            Cum := Cum + 1.0E4;
          k := Length(StepTime);
          SetLength(StepTime, k + 1);
          SetLength(Survival, k + 1);
          SetLength(GreenwoodSE, k + 1);
          SetLength(AtRisk, k + 1);
          StepTime[k] := TmpT;
          Survival[k] := S;
          GreenwoodSE[k] := S * Sqrt(Cum);
          AtRisk[k] := Risk;
        end;
      i := j;
    end;
  Result := Length(StepTime) > 0;
end;

function KMTimeAt(const StepTime, Survival: TDoubleArray; Target: Double): Double;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Survival) do
    if Survival[i] <= Target then
      begin
        Result := StepTime[i];
        Exit;
      end;
  if Length(StepTime) > 0 then
    Result := StepTime[High(StepTime)];
end;

function StatKMMedian(const StepTime, Survival, GreenwoodSE: TDoubleArray;
  out MedianT, LoT, HiT: Double): Boolean;
var
  i, n: Integer;
  S, SeLogLog, Mid, SHi, SLo: Double;
begin
  Result := False;
  MedianT := 0;
  LoT := 0;
  HiT := 0;
  n := Min(Length(Survival), Min(Length(StepTime), Length(GreenwoodSE)));
  for i := 0 to n - 1 do
    if Survival[i] <= 0.5 then
      begin
        MedianT := StepTime[i];
        S := Min(Max(Survival[i], 1.0E-9), 1 - 1.0E-9);
        // Log-log transformed 95% interval on the survival value, then read the
        // two crossing times back off the curve. The higher survival bound maps
        // to the earlier time, which is why the bounds swap here.
        SeLogLog := StatSafeDiv(GreenwoodSE[i], Abs(Ln(S)) * S);
        Mid := Ln(-Ln(S));
        SHi := Exp(-Exp(Mid - 1.96 * SeLogLog));
        SLo := Exp(-Exp(Mid + 1.96 * SeLogLog));
        LoT := KMTimeAt(StepTime, Survival, SHi);
        HiT := KMTimeAt(StepTime, Survival, SLo);
        if HiT < LoT then
          begin
            S := LoT;
            LoT := HiT;
            HiT := S;
          end;
        Result := True;
        Exit;
      end;
end;

function StatLogRank(const Time: TDoubleArray; const Event: TBoolArray;
  const Group: TIntArray; out Chi2, PValue, HR, HRLo, HRHi: Double): Boolean;
var
  n, i, j, k, Risk, Risk1, D, D1: Integer;
  O1, E1, V, O0, E0, SeLnHR, LnHR: Double;
  Idx, Suf0: TIntArray;
  Tmp: Double;
begin
  Result := False;
  Chi2 := 0;
  PValue := 1;
  HR := 1;
  HRLo := 1;
  HRHi := 1;
  n := Min(Length(Time), Min(Length(Event), Length(Group)));
  if n < 6 then
    Exit;
  SortIndexByTime(Copy(Time, 0, n), Idx);

  // Suffix count of group-0 subjects: Suf0[i] = how many are still at risk at
  // position i. The earlier version counted only within the tied block, which
  // collapsed the risk set to the handful of rows sharing a time and inflated
  // chi-square by two orders of magnitude.
  SetLength(Suf0, n + 1);
  Suf0[n] := 0;
  for k := n - 1 downto 0 do
    begin
      Suf0[k] := Suf0[k + 1];
      if Group[Idx[k]] = 0 then
        Inc(Suf0[k]);
    end;

  O1 := 0;
  E1 := 0;
  V := 0;
  i := 0;
  while i < n do
    begin
      Tmp := Time[Idx[i]];
      Risk := n - i;
      Risk1 := Suf0[i];
      D := 0;
      D1 := 0;
      j := i;
      while (j < n) and (Abs(Time[Idx[j]] - Tmp) < 1.0E-9) do
        begin
          if Event[Idx[j]] then
            begin
              Inc(D);
              if Group[Idx[j]] = 0 then
                Inc(D1);
            end;
          Inc(j);
        end;
      if (D > 0) and (Risk > 1) then
        begin
          O1 := O1 + D1;
          E1 := E1 + D * Risk1 / Risk;
          V := V + D * (Risk1 / Risk) * (1 - Risk1 / Risk) * (Risk - D) / (Risk - 1);
        end;
      i := j;
    end;

  if V <= 1.0E-12 then
    Exit;
  Chi2 := Sqr(O1 - E1) / V;
  PValue := 1 - StatChi2Cdf(Chi2, 1);

  // Hazard ratio for Group=1 relative to Group=0. Convention matters: the demo
  // that prints "A vs B" must get A-over-B, not the reciprocal, so the ratio is
  // built from the group-1 observed/expected pair.
  O0 := 0;
  for k := 0 to n - 1 do
    if Event[k] and (Group[k] = 1) then
      O0 := O0 + 1;      // observed events in group 1
  E0 := 0;
  for k := 0 to n - 1 do
    if Event[k] then
      E0 := E0 + 1;
  E0 := E0 - E1;         // expected events in group 1 (E1 belongs to group 0)

  if (O0 > 0) and (E0 > 0) and (O1 > 0) and (E1 > 0) then
    begin
      LnHR := Ln((O0 / E0) / (O1 / E1));
      SeLnHR := Sqrt(1 / Max(E1, 0.5) + 1 / Max(E0, 0.5));
      HR := Exp(LnHR);
      HRLo := Exp(LnHR - 1.96 * SeLnHR);
      HRHi := Exp(LnHR + 1.96 * SeLnHR);
    end;
  Result := True;
end;

{ ------------------------------------------------------------ credit risk - }

function StatAUC(const Score: TDoubleArray; const Bad: TBoolArray): Double;
var
  n, i, j, nBad, nGood: Integer;
  Acc: Double;
begin
  Result := 0.5;
  n := Min(Length(Score), Length(Bad));
  if n = 0 then
    Exit;
  nBad := 0;
  for i := 0 to n - 1 do
    if Bad[i] then
      Inc(nBad);
  nGood := n - nBad;
  if (nBad = 0) or (nGood = 0) then
    Exit;
  Acc := 0;
  for i := 0 to n - 1 do
    if Bad[i] then
      for j := 0 to n - 1 do
        if not Bad[j] then
          begin
            if Score[i] > Score[j] then
              Acc := Acc + 1
            else if Abs(Score[i] - Score[j]) < 1.0E-9 then
              Acc := Acc + 0.5;
          end;
  Result := Acc / (nBad * nGood);
end;

function StatKS(const Score: TDoubleArray; const Bad: TBoolArray): Double;
var
  n, i, j, k, nBad, nGood, CntBad, CntGood: Integer;
  Idx: TIntArray;
  MaxD, F1, F2: Double;
begin
  Result := 0;
  n := Min(Length(Score), Length(Bad));
  if n < 4 then
    Exit;
  SetLength(Idx, n);
  for i := 0 to n - 1 do
    Idx[i] := i;
  for i := 1 to n - 1 do
    begin
      j := i - 1;
      k := Idx[i];
      while (j >= 0) and (Score[Idx[j]] < Score[k]) do
        begin
          Idx[j + 1] := Idx[j];
          Dec(j);
        end;
      Idx[j + 1] := k;
    end;
  nBad := 0;
  for i := 0 to n - 1 do
    if Bad[i] then
      Inc(nBad);
  nGood := n - nBad;
  if (nBad = 0) or (nGood = 0) then
    Exit;
  CntBad := 0;
  CntGood := 0;
  MaxD := 0;
  for i := 0 to n - 1 do
    begin
      if Bad[Idx[i]] then
        Inc(CntBad)
      else
        Inc(CntGood);
      F1 := CntBad / nBad;
      F2 := CntGood / nGood;
      if Abs(F1 - F2) > MaxD then
        MaxD := Abs(F1 - F2);
    end;
  Result := MaxD;
end;

function StatPSI(const Base, Actual: TDoubleArray; Bins: Integer): Double;
var
  i, k, nB, nA: Integer;
  Lo, W, PB, PA: Double;
  CB, CA: TIntArray;
begin
  Result := 0;
  nB := Length(Base);
  nA := Length(Actual);
  if (nB = 0) or (nA = 0) or (Bins < 2) then
    Exit;
  SetLength(CB, Bins);
  SetLength(CA, Bins);
  for k := 0 to Bins - 1 do
    begin
      CB[k] := 0;
      CA[k] := 0;
    end;
  Lo := StatMin(Base) - 1.0E-9;
  W := (StatMax(Base) - Lo + 1.0E-9) / Bins;
  if W <= 1.0E-12 then
    Exit;
  for i := 0 to nB - 1 do
    begin
      k := Trunc((Base[i] - Lo) / W);
      if k < 0 then k := 0;
      if k > Bins - 1 then k := Bins - 1;
      Inc(CB[k]);
    end;
  for i := 0 to nA - 1 do
    begin
      k := Trunc((Actual[i] - Lo) / W);
      if k < 0 then k := 0;
      if k > Bins - 1 then k := Bins - 1;
      Inc(CA[k]);
    end;
  for k := 0 to Bins - 1 do
    begin
      PB := Max(CB[k] / nB, 1.0E-4);
      PA := Max(CA[k] / nA, 1.0E-4);
      Result := Result + (PA - PB) * Ln(PA / PB);
    end;
end;

function StatHosmerLemeshow(const PD: TDoubleArray; const Bad: TBoolArray;
  Groups: Integer; out Chi2, PValue: Double): Boolean;
var
  n, i, j, k, g, Cnt, FromIdx, ToIdx: Integer;
  Idx: TIntArray;
  SumPD, Obs, Exp, Size: Double;
begin
  Result := False;
  Chi2 := 0;
  PValue := 1;
  n := Min(Length(PD), Length(Bad));
  if (n < Groups * 2) or (Groups < 2) then
    Exit;
  SetLength(Idx, n);
  for i := 0 to n - 1 do
    Idx[i] := i;
  for i := 1 to n - 1 do
    begin
      j := i - 1;
      k := Idx[i];
      while (j >= 0) and (PD[Idx[j]] > PD[k]) do
        begin
          Idx[j + 1] := Idx[j];
          Dec(j);
        end;
      Idx[j + 1] := k;
    end;

  Cnt := 0;
  for g := 0 to Groups - 1 do
    begin
      FromIdx := g * n div Groups;
      ToIdx := (g + 1) * n div Groups - 1;
      if ToIdx < FromIdx then
        Continue;
      SumPD := 0;
      Obs := 0;
      for i := FromIdx to ToIdx do
        begin
          SumPD := SumPD + PD[Idx[i]];
          if Bad[Idx[i]] then
            Obs := Obs + 1;
        end;
      Exp := SumPD;
      Size := ToIdx - FromIdx + 1;
      if (Exp > 1.0E-6) and (Exp < Size - 1.0E-6) and (Size > 2) then
        Chi2 := Chi2 + Sqr(Obs - Exp) / (Exp * (1 - Exp / Size));
      Inc(Cnt);
    end;
  if Cnt < 2 then
    Exit;
  PValue := 1 - StatChi2Cdf(Chi2, Cnt - 2);
  Result := True;
end;

end.
