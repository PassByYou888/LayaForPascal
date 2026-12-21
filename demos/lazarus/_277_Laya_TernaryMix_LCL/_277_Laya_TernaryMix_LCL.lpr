program _277_Laya_TernaryMix_LCL;

{$mode objfpc}{$H+}

// A ternary plot of a three-material ceramic body: the three share sum to one
// hundred percent, so only the whole mixing plane can show the firing window.

uses
  Interfaces, Forms,
  _277_Laya_TernaryMix_LCL_Frm;

begin
  Application.Title := 'Laya TernaryMix (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaTernaryMixForm, LayaTernaryMixForm);
  Application.Run;
end.
